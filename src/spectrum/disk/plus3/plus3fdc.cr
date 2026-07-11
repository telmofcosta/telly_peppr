# μPD765A floppy disk controller - read-only emulation for the
# ZX Spectrum +3 disk drive. See `docs/file_formats/dsk.md` for the surrounding
# format and command reference.
#
# Hardware model (from the +3's perspective):
#
#   - Main Status Register (port 0x2FFD, read-only) reflects phase and
#     advertises whether the host should write a command byte, read a
#     result byte, or transfer execution-phase data.
#   - Data Register (port 0x3FFD, read/write) carries command bytes
#     in, result bytes out, and execution-phase sector data either
#     way.
#   - Drive motor on/off is driven externally by port 0x1FFD bit 3
#     and forwarded to `motor=`. With the motor off the drive is not
#     ready and any in-flight transfer aborts.
#
# Phases (and the MSR bits they expose):
#
#   :idle       - MSR = 0x80                        (RQM)
#   :command    - MSR = 0x90                        (RQM | CB)
#   :execution  - MSR = 0xF0  for FDC→host transfers (RQM | DIO | EXM | CB)
#   :result     - MSR = 0xD0                        (RQM | DIO | CB)
#
# Commands implemented (low 5 bits of opcode; upper MT/MF/SK bits
# masked when matching, retained when interpreting MT for Read Data):
#
#   0x03 Specify
#   0x04 Sense Drive Status
#   0x07 Recalibrate
#   0x08 Sense Interrupt Status
#   0x0A Read ID
#   0x0F Seek
#   0x06 Read Data
#
# Anything else returns single-byte ST0=0x80 (invalid command). Write
# Data, Format Track, and the Scan family are deferred - Football
# Director II's save-to-disk feature silently fails as a result.
class Spectrum::Disk::Plus3::Plus3Fdc
  # MSR bit layout (μPD765A datasheet).
  MSR_RQM = 0x80_u8 # Request for Master: host can transfer a byte
  MSR_DIO = 0x40_u8 # Data I/O: 1 = FDC→host, 0 = host→FDC
  MSR_EXM = 0x20_u8 # Execution mode: in execution phase
  MSR_CB  = 0x10_u8 # Controller Busy

  IDLE_MSR      = MSR_RQM                              # 0x80
  COMMAND_MSR   = MSR_RQM | MSR_CB                     # 0x90
  EXECUTION_MSR = MSR_RQM | MSR_DIO | MSR_EXM | MSR_CB # 0xF0
  RESULT_MSR    = MSR_RQM | MSR_DIO | MSR_CB           # 0xD0

  # ST0 result bits.
  ST0_IC_NORMAL   = 0x00_u8
  ST0_IC_ABNORMAL = 0x40_u8
  ST0_IC_INVALID  = 0x80_u8
  ST0_SE          = 0x20_u8 # Seek End
  ST0_NR          = 0x08_u8 # Not Ready (drive not ready / no disk)

  # ST1 result bits we surface.
  ST1_NO_DATA         = 0x04_u8 # sector ID not found
  ST1_END_OF_CYLINDER = 0x80_u8 # ran past EOT during a multi-sector read

  # ST3 bits.
  ST3_TWO_SIDED     = 0x08_u8
  ST3_TRACK_0       = 0x10_u8
  ST3_READY         = 0x20_u8
  ST3_WRITE_PROTECT = 0x40_u8

  # Total command-phase byte count keyed by low-5-bit opcode. Commands
  # not in the table get treated as 1-byte and reply with ST0=0x80.
  CMD_LENGTH = {
    0x03_u8 => 3, # Specify
    0x04_u8 => 2, # Sense Drive Status
    0x06_u8 => 9, # Read Data
    0x07_u8 => 2, # Recalibrate
    0x08_u8 => 1, # Sense Interrupt Status
    0x0A_u8 => 2, # Read ID
    0x0F_u8 => 3, # Seek
  }

  enum Phase
    Idle
    Command
    Execution
    Result
  end

  getter msr : UInt8
  getter phase : Phase
  getter cyl : UInt8
  getter? motor_on : Bool
  getter disk : Spectrum::Disk::Plus3::Disk?

  @cmd_buf : Array(UInt8)
  @cmd_remaining : Int32
  @result_buf : Array(UInt8)
  @result_pos : Int32
  @exec_buf : Bytes
  @exec_pos : Int32

  # Sectors served by Read Data since the current disk was inserted,
  # mapped to a per-cell opacity. 255 immediately after a Read Data;
  # `tick_fade` decrements active cells once per emulator video frame,
  # floored at HEATMAP_OPACITY_FLOOR (~25%). Cleared on every disk
  # insert/eject and on `reset`. Surfaced by the disk panel as a 2D
  # access heatmap with recency fade. Read ID is intentionally not
  # tracked: the head doesn't transfer payload bytes, so it'd light
  # cells without delivering any actual sector data.
  HEATMAP_OPACITY_FLOOR = 64_u8
  @accessed : Hash(Tuple(UInt8, UInt8, UInt8), UInt8)

  # ST0 latched by the most recent Recalibrate / Seek for the next Sense Interrupt Status to read
  # out. 0x80 (IC=10 invalid command) is returned when no seek is pending - matches real μPD765 idle
  # behaviour.
  @pending_st0 : UInt8

  # Active Read Data state. The µPD765 streams sectors R, R+1, … up through EOT in a single command,
  # advancing without re-entering the command phase. When @exec_buf runs out we either advance to
  # the next sector (still in execution phase) or terminate (result phase). ST1/ST2 from each
  # sector's EDSK SIB are OR'd into the accumulators so loaders see the union of error flags across
  # the whole read.
  @read_cyl : UInt8 = 0_u8
  @read_head : UInt8 = 0_u8
  @read_sector : UInt8 = 0_u8
  @read_eot : UInt8 = 0_u8
  @read_n : UInt8 = 0_u8
  @read_st1_acc : UInt8 = 0_u8
  @read_st2_acc : UInt8 = 0_u8
  @read_abnormal : Bool = false

  # Rolling index into the current track's sector list, used by Read ID to simulate rotational head
  # position. Without this, Read ID would always return the first sector, hanging loaders that scan
  # the track by issuing Read ID in a loop. Reset on Seek / Recalibrate / motor change so the head
  # appears to "park" between operations.
  @read_id_pos : Int32 = 0

  def initialize
    @msr = IDLE_MSR
    @phase = Phase::Idle
    @cmd_buf = [] of UInt8
    @cmd_remaining = 0
    @result_buf = [] of UInt8
    @result_pos = 0
    @exec_buf = Bytes.empty
    @exec_pos = 0
    @pending_st0 = ST0_IC_INVALID
    @cyl = 0_u8
    @motor_on = false
    @disk = nil
    @accessed = Hash(Tuple(UInt8, UInt8, UInt8), UInt8).new
  end

  def reset : Nil
    @msr = IDLE_MSR
    @phase = Phase::Idle
    @cmd_buf.clear
    @cmd_remaining = 0
    @result_buf.clear
    @result_pos = 0
    @exec_buf = Bytes.empty
    @exec_pos = 0
    @pending_st0 = ST0_IC_INVALID
    @cyl = 0_u8
    @read_id_pos = 0
    @accessed.clear
  end

  # Insert / eject. Both reset the per-sector access log so the disk panel's heatmap reflects the
  # lifetime of the *currently inserted* image, not all disks the user has ever cycled through.
  def disk=(value : Spectrum::Disk::Plus3::Disk?) : Nil
    @disk = value
    @read_id_pos = 0
    @accessed.clear
  end

  # True when the given sector has been served by Read Data since this disk was inserted.
  def accessed?(cyl : UInt8, head : UInt8, sector_id : UInt8) : Bool
    @accessed.has_key?({cyl, head, sector_id})
  end

  # Current heatmap opacity (0..255) for the given CHS. 0 means the
  # sector has never been read since insertion; cells light up to 255
  # on Read Data and decay back to HEATMAP_OPACITY_FLOOR over time.
  def opacity(cyl : UInt8, head : UInt8, sector_id : UInt8) : UInt8
    @accessed[{cyl, head, sector_id}]? || 0_u8
  end

  # Number of distinct sectors read since insertion. Drives the
  # "n sectors read" footer line under the heatmap.
  def access_count : Int32
    @accessed.size
  end

  # Per-frame fade tick. ULAPlus3 calls this from its `end_frame`
  # override so the decay rate is tied to the emulated video frame
  # (pause halts run_frame → no tick → no decay).
  def tick_fade : Nil
    @accessed.each do |key, op|
      @accessed[key] = op - 1 if op > HEATMAP_OPACITY_FLOOR
    end
  end

  # Clears the access log without touching the disk - used to
  # rebaseline the heatmap (e.g. after the boot sequence to watch the
  # loader).
  def clear_access_log : Nil
    @accessed.clear
  end

  # Current Read Data CHS - what sector the µPD765 is streaming right
  # now, or last streamed if idle. Surfaced by the disk panel as the
  # head-position label below the heatmap.
  def read_cyl : UInt8
    @read_cyl
  end

  def read_head : UInt8
    @read_head
  end

  def read_sector : UInt8
    @read_sector
  end

  # Drive ready ↔ motor on AND disk inserted. Used both by ST3 and by Recalibrate / Seek / Read
  # commands to decide between normal and abnormal terminations. (The +3 ROM tolerates not-ready -
  # it just falls through to "Drive not ready" and waits.)
  def ready? : Bool
    @motor_on && !@disk.nil?
  end

  # Called by ULAPlus3 each time port 0x1FFD is written: bit 3 controls
  # the drive motor. Turning the motor off mid-transfer aborts the
  # execution phase - real hardware would underrun and trigger ST1.OR.
  def motor=(on : Bool) : Nil
    @motor_on = on
    abort_execution unless on
  end

  def read_status : UInt8
    @msr
  end

  def read_data : UInt8
    case @phase
    in Phase::Execution
      byte = @exec_buf[@exec_pos]
      @exec_pos += 1
      finish_execution if @exec_pos >= @exec_buf.size
      byte
    in Phase::Result
      byte = @result_buf[@result_pos]
      @result_pos += 1
      if @result_pos >= @result_buf.size
        @phase = Phase::Idle
        @msr = IDLE_MSR
        @result_buf.clear
        @result_pos = 0
      end
      byte
    in Phase::Idle, Phase::Command
      0xFF_u8
    end
  end

  def write_data(value : UInt8) : Nil
    case @phase
    in Phase::Idle
      opcode = value & 0x1F
      length = CMD_LENGTH[opcode]? || 1
      @cmd_buf.clear
      @cmd_buf << value
      if length == 1
        dispatch
      else
        @cmd_remaining = length - 1
        @phase = Phase::Command
        @msr = COMMAND_MSR
      end
    in Phase::Command
      @cmd_buf << value
      @cmd_remaining -= 1
      dispatch if @cmd_remaining == 0
    in Phase::Execution, Phase::Result
      # Real hardware would error; ignore - host should not write to
      # the data register while it has bytes pending to read.
    end
  end

  private def dispatch : Nil
    opcode = @cmd_buf[0] & 0x1F
    case opcode
    when 0x03_u8 # Specify
      finish_no_result
    when 0x04_u8 # Sense Drive Status - return ST3
      finish_with_result([build_st3])
    when 0x06_u8 # Read Data
      handle_read_data
    when 0x07_u8 # Recalibrate
      handle_recalibrate
    when 0x08_u8 # Sense Interrupt Status - return (ST0, PCN)
      st0 = @pending_st0
      @pending_st0 = ST0_IC_INVALID
      finish_with_result([st0, @cyl])
    when 0x0A_u8 # Read ID
      handle_read_id
    when 0x0F_u8 # Seek
      handle_seek
    else
      finish_with_result([ST0_IC_INVALID])
    end
  end

  # ST3 mirrors the live drive state: READY when motor + disk, TRK0 when the head is at cylinder 0,
  # two-sided when the disk reports two heads, write-protected always (read-only build). Drive
  # number comes from the second command byte on Sense Drive Status.
  private def build_st3 : UInt8
    drive_select = @cmd_buf.size >= 2 ? @cmd_buf[1] & 0x03 : 0_u8
    head = @cmd_buf.size >= 2 ? (@cmd_buf[1] >> 2) & 0x01 : 0_u8
    st3 = drive_select | (head << 2)
    if disk = @disk
      st3 |= ST3_TWO_SIDED if disk.heads >= 2
      st3 |= ST3_WRITE_PROTECT if disk.write_protected?
    end
    st3 |= ST3_TRACK_0 if @cyl == 0
    st3 |= ST3_READY if ready?
    st3
  end

  private def handle_recalibrate : Nil
    @cyl = 0_u8
    @read_id_pos = 0
    # NR (Not Ready) when no disk / motor off - the +3 boot ROM uses this bit to detect "no disk in
    # drive" and fall through to the tape loader. Without it the ROM treats a not-ready response as
    # a transient seek failure and retries indefinitely.
    @pending_st0 = ready? ? (ST0_IC_NORMAL | ST0_SE) : (ST0_IC_ABNORMAL | ST0_SE | ST0_NR)
    finish_no_result
  end

  private def handle_seek : Nil
    target = @cmd_buf[2]
    @cyl = target
    @read_id_pos = 0
    @pending_st0 = ready? ? (ST0_IC_NORMAL | ST0_SE) : (ST0_IC_ABNORMAL | ST0_SE | ST0_NR)
    finish_no_result
  end

  # Read ID returns the CHRN of the next sector under the head. We
  # advance through the track's sector list on each call, wrapping
  # around - this simulates rotational position well enough for
  # loaders that scan a track via repeated Read ID (some +3 protected
  # disks do this).
  private def handle_read_id : Nil
    head = (@cmd_buf[1] >> 2) & 0x01
    if disk = @disk
      if track = disk.track(@cyl, head)
        sectors = track.sectors
        unless sectors.empty?
          @read_id_pos = 0 if @read_id_pos >= sectors.size
          sector = sectors[@read_id_pos]
          @read_id_pos = (@read_id_pos + 1) % sectors.size
          finish_with_result([
            ST0_IC_NORMAL | (head << 2),
            0_u8, 0_u8, # ST1, ST2
            sector.cyl, sector.head, sector.sector_id, sector.size_code,
          ])
          return
        end
      end
    end
    # No media or no sector found.
    finish_with_result([
      ST0_IC_ABNORMAL | (head << 2),
      ST1_NO_DATA, 0_u8,
      @cyl, head, 0_u8, 0_u8,
    ])
  end

  # Read Data: 9-byte command (cmd, HUS, C, H, R, N, EOT, GPL, DTL).
  # The µPD765 streams sectors R, R+1, … through EOT in a single
  # command - the +3 BIOS uses this to read whole tracks at once, so
  # cutting it short at one sector breaks every disk loader. Each
  # sector is delivered through the execution phase; when one
  # exhausts, we look up the next ID on the same track and continue
  # without leaving execution. After EOT we terminate with ST1.EN set
  # (normal end-of-cylinder); on an abnormal sector we terminate with
  # IC=01 and the per-sector ST1/ST2 from the EDSK SIB.
  private def handle_read_data : Nil
    @read_head = (@cmd_buf[1] >> 2) & 0x01
    @read_cyl = @cmd_buf[2]
    @read_sector = @cmd_buf[4]
    @read_n = @cmd_buf[5]
    @read_eot = @cmd_buf[6]
    @read_st1_acc = 0_u8
    @read_st2_acc = 0_u8
    @read_abnormal = false

    if @disk.nil? || !@motor_on
      @read_st1_acc = ST1_NO_DATA
      @read_abnormal = true
      finish_read
      return
    end

    if load_current_read_sector
      @phase = Phase::Execution
      @msr = EXECUTION_MSR
      @cmd_buf.clear
      @cmd_remaining = 0
    else
      @read_st1_acc = ST1_NO_DATA
      @read_abnormal = true
      finish_read
    end
  end

  # Looks up the sector with the active CHRN, points @exec_buf at its data, and folds its per-sector
  # ST1/ST2 into the accumulators. If the sector has any flag bits set we also flip @read_abnormal
  # so the read terminates after this sector. Returns true on success.
  private def load_current_read_sector : Bool
    disk = @disk
    return false if disk.nil?
    sector = disk.find_sector(@read_cyl, @read_head, @read_sector)
    return false if sector.nil?
    @accessed[{sector.cyl, sector.head, sector.sector_id}] = 255_u8
    @exec_buf = sector.data
    @exec_pos = 0
    @read_st1_acc |= sector.fdc_st1
    @read_st2_acc |= sector.fdc_st2
    @read_abnormal = true if sector.fdc_st1 != 0 || sector.fdc_st2 != 0
    true
  end

  # Called when the host has consumed every byte of @exec_buf. Either advance to the next sector
  # (R+1, still in execution phase) or terminate the command (result phase).
  private def finish_execution : Nil
    if !@read_abnormal && @read_sector < @read_eot
      @read_sector = (@read_sector + 1).to_u8
      if load_current_read_sector
        # Still in execution phase with the next sector loaded.
        return
      end
      # Couldn't find the next sector - abnormal termination with ND.
      @read_st1_acc |= ST1_NO_DATA
      @read_abnormal = true
    elsif !@read_abnormal
      # Normal termination after delivering the EOT sector. EN bit
      # signals "ran into the end of the cylinder."
      @read_st1_acc |= ST1_END_OF_CYLINDER
    end
    finish_read
  end

  # Builds the 7-byte result tuple per the µPD765 spec and ships it. R reported is one past the last
  # sector served, matching what real hardware does after a multi-sector read.
  private def finish_read : Nil
    st0 = (@read_head << 2)
    st0 |= ST0_IC_ABNORMAL if @read_abnormal
    next_r = (@read_sector + 1).to_u8!
    finish_with_result([
      st0,
      @read_st1_acc,
      @read_st2_acc,
      @read_cyl,
      @read_head,
      next_r,
      @read_n,
    ])
    @exec_buf = Bytes.empty
    @exec_pos = 0
  end

  private def abort_execution : Nil
    return unless @phase == Phase::Execution
    # Motor stopped mid-read. Real hardware sets ST1.OR (overrun);
    # mark abnormal so the host doesn't think the read completed.
    @read_abnormal = true
    finish_read
  end

  private def finish_no_result : Nil
    @phase = Phase::Idle
    @msr = IDLE_MSR
    @cmd_buf.clear
    @cmd_remaining = 0
  end

  private def finish_with_result(bytes : Array(UInt8)) : Nil
    @result_buf = bytes.dup
    @result_pos = 0
    @phase = Phase::Result
    @msr = RESULT_MSR
    @cmd_buf.clear
    @cmd_remaining = 0
  end
end
