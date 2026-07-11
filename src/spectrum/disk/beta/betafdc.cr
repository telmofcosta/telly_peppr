# WD1793 floppy disk controller - read-only emulation for the Pentagon's
# Beta Disk Interface. The model is simplified to what TR-DOS needs:
#
#   - Type I commands (Restore, Seek, Step, Step-in, Step-out) complete
#     instantly, updating the track register and Track-0 status bit.
#   - Read Sector (Type II) primes a 256-byte buffer from the disk, then
#     hands bytes to the host through the Data register one at a time,
#     pulsing DRQ until exhausted.
#   - Read Address (Type III) returns a synthetic 6-byte ID field
#     (Cyl/Head/Sec/N/CRC1/CRC2) for the current sector pointer - enough
#     for TR-DOS's verify path.
#   - Force Interrupt (Type IV) terminates whatever is in flight.
#   - Write Sector / Write Track / Format are not implemented; the write-
#     protect bit in the status register is held high so TR-DOS treats
#     every disk as read-only and the user-facing UI doesn't promise
#     more than the controller delivers.
#
# Bit timing is approximate. Real WD1793 commands take milliseconds; we
# complete in zero CPU T-states. TR-DOS's loaders don't poll for index
# pulses, so this is invisible to all sane software. Software that does
# poll for index pulses is out of scope for Phase 3.
#
# Port routing (decoded in `Spectrum::ULA::ULAPentagon`):
#
#   0x1F - Command (write) / Status (read)
#   0x3F - Track register
#   0x5F - Sector register
#   0x7F - Data register
#   0xFF - System register (drive select, side select, master reset, HLT,
#          density) / IRQ+DRQ status mirror on read
class Spectrum::Disk::Beta::BetaFdc
  # Type I status bits.
  STATUS_BUSY       = 0x01_u8
  STATUS_INDEX      = 0x02_u8 # Type I only
  STATUS_TRACK0     = 0x04_u8 # Type I only
  STATUS_CRC_ERROR  = 0x08_u8
  STATUS_SEEK_ERROR = 0x10_u8 # Type I only
  STATUS_HEAD_LOAD  = 0x20_u8 # Type I only

  # Type II / III status bits (alternative meanings for the same bits).
  STATUS_DRQ      = 0x02_u8
  STATUS_LOST     = 0x04_u8
  STATUS_RNF      = 0x10_u8 # Record Not Found
  STATUS_WP       = 0x40_u8 # Write Protected
  STATUS_NOTREADY = 0x80_u8

  # System register (port 0xFF) write bits.
  SYS_DRIVE_MASK = 0x03_u8 # bits 0-1: drive 0..3 (only A: implemented)
  SYS_MR_RESET   = 0x04_u8 # bit 2: 0 = master reset (active low)
  SYS_HLT        = 0x08_u8 # bit 3: head load timing
  SYS_DENSITY    = 0x20_u8 # bit 5: 0 = double density (TR-DOS default)
  SYS_SIDE       = 0x10_u8 # bit 4: 0 = side B, 1 = side A
  #                          Beta convention is inverted vs. logical "head 0".

  # System register read bits.
  SYS_READ_DRQ   = 0x40_u8 # mirrors DRQ
  SYS_READ_INTRQ = 0x80_u8 # mirrors INTRQ

  enum Phase
    Idle # No command in flight; status reflects last completed command.
    Data # Type II execution: streaming bytes via Data register.
  end

  # The disk currently inserted in drive A:, or nil for an empty drive.
  # The setter also resets the per-sector access log so the heatmap
  # tracks the lifetime of the *currently inserted* image, not all disks
  # the user has cycled through.
  getter disk : Spectrum::Disk::Beta::BetaDisk?

  def disk=(value : Spectrum::Disk::Beta::BetaDisk?) : Nil
    @disk = value
    @accessed.clear
  end

  # Current heatmap opacity per sector. 255 immediately after a Read
  # Sector; `tick_fade` decrements active cells once per emulator
  # video frame, floored at 64 (~25%). Cleared on every disk
  # insert/eject and on `reset`. Read Address is intentionally not
  # tracked: it returns a synthetic CHRN only, no payload bytes, so
  # it'd light cells without delivering data.
  HEATMAP_OPACITY_FLOOR = 64_u8
  @accessed = Hash(Tuple(UInt8, UInt8, UInt8), UInt8).new

  # True when the given sector has been served by Read Sector since this disk was inserted.
  def accessed?(cyl : UInt8, side : UInt8, sector_id : UInt8) : Bool
    @accessed.has_key?({cyl, side, sector_id})
  end

  # Current heatmap opacity (0..255) for the given CHS. 0 means the
  # sector has never been read since insertion; cells light up to 255
  # on Read Sector and decay back to HEATMAP_OPACITY_FLOOR over time.
  def opacity(cyl : UInt8, side : UInt8, sector_id : UInt8) : UInt8
    @accessed[{cyl, side, sector_id}]? || 0_u8
  end

  # Number of distinct sectors read since insertion. Drives the
  # "n sectors read" footer line under the heatmap.
  def access_count : Int32
    @accessed.size
  end

  # Per-frame fade tick. ULAPentagon calls this from its `end_frame`
  # override so the decay rate is tied to the emulated video frame
  # (pause halts run_frame → no tick → no decay).
  def tick_fade : Nil
    @accessed.each do |key, op|
      @accessed[key] = op - 1 if op > HEATMAP_OPACITY_FLOOR
    end
  end

  # Clears the access log without touching the disk - used by the
  # storage panel's "Clear access map" button so the user can rebaseline
  # the heatmap (e.g. after the boot sequence to watch a loader).
  def clear_access_log : Nil
    @accessed.clear
  end

  # WD1793 register file as seen by the CPU.
  getter status : UInt8 = 0_u8
  getter track : UInt8 = 0_u8
  getter sector : UInt8 = 1_u8
  getter data : UInt8 = 0_u8
  getter phase : Phase = Phase::Idle

  # Side select (from system register bit 4). Beta convention: bit set
  # selects side A (head 0); bit clear selects side B (head 1).
  getter side : UInt8 = 0_u8

  # Drive number from system register bits 0-1. Only drive 0 (A:) is
  # implemented; commands targeting other drives complete with NOT READY.
  getter drive : UInt8 = 0_u8

  # Last command byte written to port 0x1F. The high nibble selects the command type; the low nibble
  # carries flags. Force Interrupt is a special case - it terminates whatever else was running.
  @last_command : UInt8 = 0_u8

  # Whether the last command was a Type I (true) or Type II/III (false).
  # Determines which interpretation of the status bits we surface.
  @type_i_command : Bool = true

  # Sector buffer for the in-flight Read Sector command, and current
  # offset within it. When `@buf_pos == @buf_len`, the transfer is done.
  @buffer : Bytes = Bytes.empty
  @buf_pos : Int32 = 0
  @buf_len : Int32 = 0

  # INTRQ latch. Set when a command completes; cleared when status is
  # read or a new command is issued.
  @intrq : Bool = false

  # INDEX pulse timing. FD179X-02 Pin 35 (IP) reflects the drive's
  # physical index hole sensor; Table 6 (datasheet p23) defines S1 of
  # Type I status as "an inverted copy of the IP input". A 5.25"/3.5"
  # floppy spins at 300 RPM = 200 ms per rotation. We model a 10 ms
  # high / 190 ms low pulse; 10 ms is ~1000× the datasheet's TIP
  # minimum (10 µs, p22) and is what real drives emit. Pentagon clock
  # is 3,584,000 Hz, so:
  #   200 ms = 716,800 T-states (one full rotation)
  #    10 ms =  35,840 T-states (pulse high window)
  INDEX_ROTATION_TSTATES = 716_800_i64
  INDEX_PULSE_TSTATES    =  35_840_i64

  # --- Register reads -----------------------------------------------------

  # `now` is the current CPU T-state count; used to compute the INDEX pulse phase. Defaults to 0 so
  # unit tests that exercise BetaFdc in isolation don't need to fake a clock. ULAPentagon threads
  # `@cpu.tstates` through on real reads.
  def read_status(now : Int64 = 0_i64) : UInt8
    @intrq = false
    out = @status
    # Type I idle: bit 1 reflects the drive's INDEX line. Synthesize a 10 ms / 200 ms pulse driven
    # by wall-clock T-states so software that counts index edges (datasheet p10-p16: Restore "5
    # index holes", Type II "5 index pulses", Read Address "6 index holes", Read/Write Track
    # edge-gated) sees a realistic rotating disk. Pentagon TR-DOS 5.03's boot probe relies on this.
    # Type II/III: bit 1 is DRQ, set directly by @status.
    if @type_i_command && @phase == Phase::Idle && !@disk.nil?
      out |= STATUS_INDEX if (now % INDEX_ROTATION_TSTATES) < INDEX_PULSE_TSTATES
    end
    out
  end

  def read_track : UInt8
    @track
  end

  def read_sector_reg : UInt8
    @sector
  end

  def read_data : UInt8
    case @phase
    when Phase::Data
      if @buf_pos < @buf_len
        byte = @buffer.unsafe_fetch(@buf_pos)
        @buf_pos += 1
        @data = byte
        if @buf_pos >= @buf_len
          finish_data_phase
        end
        byte
      else
        finish_data_phase
        @data
      end
    else
      @data
    end
  end

  def read_system : UInt8
    flags = 0_u8
    flags |= SYS_READ_INTRQ if @intrq
    flags |= SYS_READ_DRQ if (@status & STATUS_DRQ) != 0 && @phase == Phase::Data
    flags
  end

  # --- Register writes ----------------------------------------------------

  # ameba:disable Metrics/CyclomaticComplexity
  def write_command(value : UInt8) : Nil
    @last_command = value
    @intrq = false
    if (value & 0xF0) == 0xD0
      # Force Interrupt - terminates any in-flight command. The Beta
      # bootstrap issues this aggressively when probing.
      force_interrupt(value)
      return
    end
    case value >> 4
    when 0x0 then cmd_restore
    when 0x1 then cmd_seek(value)
    when 0x2, 0x3
      cmd_step(value, delta: step_direction_for_step)
    when 0x4, 0x5 then cmd_step(value, delta: 1)
    when 0x6, 0x7 then cmd_step(value, delta: -1)
    when 0x8, 0x9 then cmd_read_sector(value)
    when 0xA, 0xB then cmd_write_sector_rejected
    when 0xC      then cmd_read_address
    when 0xE      then cmd_read_track_rejected
    when 0xF      then cmd_write_track_rejected
    else
      complete_type_i_idle # safe fallback
    end
  end

  def write_track(value : UInt8) : Nil
    @track = value
  end

  def write_sector_reg(value : UInt8) : Nil
    @sector = value
  end

  def write_data(value : UInt8) : Nil
    @data = value
    # In a read-only build, Write Sector / Write Track aren't implemented,
    # so an incoming Data write has nowhere to land. Just latch it.
  end

  def write_system(value : UInt8) : Nil
    @drive = value & SYS_DRIVE_MASK
    # Beta side bit is inverted: bit 4 set => side A (head 0).
    @side = (value & SYS_SIDE) != 0 ? 0_u8 : 1_u8
    # Master reset is active-low (bit 2 cleared => reset).
    if (value & SYS_MR_RESET) == 0
      reset
    end
  end

  # --- Command implementations -------------------------------------------

  private def cmd_restore : Nil
    @track = 0_u8
    complete_type_i_idle
  end

  private def cmd_seek(_cmd : UInt8) : Nil
    @track = @data
    complete_type_i_idle
  end

  private def cmd_step(_cmd : UInt8, delta : Int32) : Nil
    new_track = @track.to_i32 + delta
    new_track = 0 if new_track < 0
    new_track = 255 if new_track > 255
    @track = new_track.to_u8
    complete_type_i_idle
  end

  # Step direction with no explicit sense (commands 0x2X/0x3X) reuses the
  # last in/out direction. We track it via @last_step_in.
  @last_step_in : Bool = true

  private def step_direction_for_step : Int32
    @last_step_in ? 1 : -1
  end

  private def cmd_read_sector(_cmd : UInt8) : Nil
    @type_i_command = false
    disk = @disk
    if disk.nil? || @drive != 0
      @status = STATUS_NOTREADY
      @intrq = true
      @phase = Phase::Idle
      return
    end
    cyl = @track.to_i32
    sec = @sector.to_i32
    if cyl < 0 || cyl >= disk.cylinders ||
       sec < 1 || sec > Spectrum::Disk::Beta::BetaDisk::SECTORS_PER_TRK
      @status = STATUS_RNF
      @intrq = true
      @phase = Phase::Idle
      return
    end
    @buffer = disk.read_sector(cyl, @side.to_i32, sec)
    @buf_pos = 0
    @buf_len = @buffer.size
    @status = STATUS_BUSY | STATUS_DRQ
    @phase = Phase::Data
    @accessed[{@track, @side, @sector}] = 255_u8
  end

  private def cmd_read_address : Nil
    @type_i_command = false
    disk = @disk
    if disk.nil? || @drive != 0
      @status = STATUS_NOTREADY
      @intrq = true
      @phase = Phase::Idle
      return
    end
    # Synthesize CHRN+CRC for the current sector pointer. The host reads
    # six bytes from the data register: Cyl, Head, Sec, N(=1 for 256B), CRC1, CRC2.
    @buffer = Bytes[
      @track,
      @side,
      @sector,
      0x01_u8,          # N=1 → 256 bytes
      0x00_u8, 0x00_u8, # CRC bytes (not validated by TR-DOS)
    ]
    @buf_pos = 0
    @buf_len = @buffer.size
    @status = STATUS_BUSY | STATUS_DRQ
    @phase = Phase::Data
  end

  private def cmd_write_sector_rejected : Nil
    # Read-only: report write-protect, no data phase.
    @type_i_command = false
    @status = STATUS_WP
    @intrq = true
    @phase = Phase::Idle
  end

  private def cmd_read_track_rejected : Nil
    # Type III Read Track is unused by TR-DOS for normal access; leave it
    # as a no-op completion so probing software doesn't hang.
    @type_i_command = false
    @status = 0_u8
    @intrq = true
    @phase = Phase::Idle
  end

  private def cmd_write_track_rejected : Nil
    @type_i_command = false
    @status = STATUS_WP
    @intrq = true
    @phase = Phase::Idle
  end

  private def force_interrupt(cmd : UInt8) : Nil
    @phase = Phase::Idle
    @buf_pos = @buf_len
    # If any condition bit (0-3) is set, INTRQ is generated; otherwise the
    # command just clears BUSY. TR-DOS always uses 0xD0 (no condition).
    @intrq = (cmd & 0x0F) != 0
    @type_i_command = true
    @status = @track == 0 ? STATUS_TRACK0 : 0_u8
  end

  private def complete_type_i_idle : Nil
    @type_i_command = true
    @intrq = true
    @phase = Phase::Idle
    bits = 0_u8
    bits |= STATUS_TRACK0 if @track == 0
    bits |= STATUS_HEAD_LOAD # head is always "loaded" in this model
    @status = bits
    # Track step-direction memory for the bare Step command.
    case @last_command >> 4
    when 0x4, 0x5 then @last_step_in = true
    when 0x6, 0x7 then @last_step_in = false
    end
  end

  private def finish_data_phase : Nil
    # Read Sector is a Type II command - bit 2 of the status register is LOST DATA, NOT Track 0 (the
    # latter is Type I only). A clean transfer must leave LOST = 0; otherwise TR-DOS sees every
    # sector as corrupt and the catalog renders as empty.
    @phase = Phase::Idle
    @status = 0_u8
    @intrq = true
  end

  def reset : Nil
    @phase = Phase::Idle
    @status = STATUS_TRACK0
    @track = 0_u8
    @sector = 1_u8
    @data = 0_u8
    @intrq = false
    @buf_pos = 0
    @buf_len = 0
    @type_i_command = true
    @accessed.clear
  end
end
