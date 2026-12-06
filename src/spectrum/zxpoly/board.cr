# ZX-Poly: four ZX Spectrum 128 modules on one clock, sharing a 512 KB RAM heap, one ROM, one video
# controller and one set of peripherals. CPU0 is the master and the only writer of #3D00.
#
# Specification: docs/ZXPOLY.MD of https://github.com/raydac/zxpoly (section numbers in the
# comments refer to it). See documentation/zxpoly.md for what is emulated and what is not yet.
#
# Timing is the Spectrum 128's (section 3, "Contention"): 70908 T-states a frame and the 128
# contention pattern. The four CPUs advance one T-state at a time, the CPU furthest behind first
# and CPU0 first on a tie, so their memory and port cycles happen in time order (section 3, "One
# T-state": the four cycles of one T-state complete in a fixed order).
class Spectrum::ZxPoly::Board
  HEAP_SIZE = 512 * 1024
  BANK_SIZE = 0x4000

  ROM_PAGE_128   = 0
  ROM_PAGE_48    = 1
  ROM_PAGE_TRDOS = 2

  FRAME_TSTATES = 70908_i64

  # The Spectrum 128 clock, as in the reference emulator. The specification says 3.5 MHz.
  CLOCK_HZ = 3_546_900

  # Length of the frame interrupt pulse. The specification does not give it; 36 T-states is the
  # Spectrum 128 timing profile of the reference emulator (TimingProfile.SPECTRUM128).
  INT_PULSE_T = 36

  # A CPU read of a cell outside the heap (sum[19] set, section 3) selects no RAM. The
  # specification does not say what the CPU then reads.
  NO_RAM_BYTE = 0xFF_u8

  # A module with heap base 7 has no screen (section 3, "Video port"). The specification does not
  # say what the video controller then shows; we use bitmap and attribute bytes of 0.
  NO_SCREEN_BYTE = 0x00_u8

  getter heap : Bytes
  getter rom : Bytes
  getter modules : Array(Spectrum::ZxPoly::Module)
  getter port_3d00 : UInt8 = 0_u8
  getter! ula : Spectrum::ULA::ULAZxPoly

  # The one VG93 (WD1793) of the Beta Disk interface, shared by the four CPUs (section 15).
  getter fdc : Spectrum::Disk::Beta::BetaFdc = Spectrum::Disk::Beta::BetaFdc.new(CLOCK_HZ)

  @cpus : Array(Z80::CPU) = [] of Z80::CPU

  # The cell for `bank` + `offset` in the 128 KB window of heap base `r0 & 7` (section 3,
  # "Physical heap"), or -1 when the sum sets bit 19: those cells are not in the heap, and the sum
  # is not truncated.
  @[AlwaysInline]
  def self.cell(r0 : UInt8, bank : Int32, offset : Int32) : Int32
    sum = ((r0 & 7).to_i32 << 16) + (bank << 14) + offset
    sum < HEAP_SIZE ? sum : -1
  end

  def self.from_roms(rom128_path : String, rom48_path : String, trdos_path : String) : self
    new(File.read(rom128_path).to_slice, File.read(rom48_path).to_slice, File.read(trdos_path).to_slice)
  end

  # The three ROM pages, in the order the CPU sees them: 128 BASIC, 48 BASIC, TR-DOS.
  def initialize(rom128 : Bytes, rom48 : Bytes, trdos : Bytes)
    @rom = Bytes.new(3 * BANK_SIZE)
    {rom128, rom48, trdos}.each_with_index do |page, i|
      unless page.size == BANK_SIZE
        raise ArgumentError.new("ROM page #{i} must be #{BANK_SIZE} bytes, got #{page.size}")
      end
      page.copy_to(@rom[i * BANK_SIZE, BANK_SIZE])
    end
    @heap = Bytes.new(HEAP_SIZE, 0_u8)
    @modules = Array.new(4) { |i| Spectrum::ZxPoly::Module.new(i) }
    @modules.each do |mod|
      memory = Spectrum::ZxPoly::ModuleMemory.new(self, mod)
      io = Spectrum::ZxPoly::ModuleIO.new(self, mod)
      cpu = Z80::CPU.new(memory: memory, io: io)
      memory.cpu = cpu
      io.cpu = cpu
      mod.memory = memory
      mod.io = io
      mod.cpu = cpu
      @cpus << cpu
    end
    @ula = Spectrum::ULA::ULAZxPoly.new(self)
  end

  def cpu(index : Int32) : Z80::CPU
    @cpus[index]
  end

  # --- #3D00 (section 12) ---

  def locked? : Bool
    (@port_3d00 & 0x80) != 0
  end

  def video_mode : Int32
    ((@port_3d00 >> 2) & 7).to_i32
  end

  # 0 when CPU0 uses the real ports, else the module whose RAM is mapped onto them.
  def map_target : Int32
    ((@port_3d00 >> 5) & 3).to_i32
  end

  # Sets #3D00 without the write rules, for a snapshot load.
  def port_3d00=(value : UInt8) : Nil
    @port_3d00 = value
  end

  # An OUT to #3D00 from CPU0 at T-state `t`. Ignored once bit 7 has locked the port. Bit 1 starts
  # a local reset of all four CPUs.
  def write_3d00(value : UInt8, t : Int64) : Nil
    return if locked?
    # Bits 4-2 select the video mode at once.
    ula.render_up_to_tstates(t) if ((value ^ @port_3d00) & 0x1C) != 0
    @port_3d00 = value
    @modules.each { |mod| request_local_reset(mod, t) } if (value & 0x02) != 0
  end

  # The byte an IN from #3D00 returns to module `m` (section 12, "Read").
  def status_3d00(m : Spectrum::ZxPoly::Module) : UInt8
    value = m.index.to_u8
    value |= 0x04_u8 if m.out_disabled?
    value |= 0x08_u8 if m.write_protected?
    value |= 0x10_u8 if map_target != 0 && map_target == m.index
    value | ((m.r0 & 7) << 5)
  end

  # --- #7FFD (section 11) ---

  # An OUT to #7FFD by module `m` at T-state `t`; the caller has checked the lock.
  def write_7ffd(m : Spectrum::ZxPoly::Module, value : UInt8, t : Int64) : Nil
    # Bit 3 is live for the video controller: the next fetch uses the bank selected now.
    ula.render_up_to_tstates(t) if ((value ^ m.port_7ffd) & 0x08) != 0
    m.port_7ffd = value
  end

  # --- Module registers (section 13) ---

  # A write of register `reg` (0-3) of module `target` at T-state `t`; the caller has checked the
  # write rules.
  def write_register(target : Int32, reg : Int32, value : UInt8, t : Int64) : Nil
    m = @modules[target]
    case reg
    when 0
      # Bits 2-0 move the module's screen in the heap.
      ula.render_up_to_tstates(t) if ((value ^ m.r0) & 0x07) != 0
      m.r0 = value
      # Bits 5, 6 and 7 stay in the register; each write with one set makes one request.
      request_local_reset(m, t) if (value & 0x20) != 0
      local_nmi(target) if (value & 0x40) != 0
      local_int(target, t) if (value & 0x80) != 0
    when 1 then m.r1 = value
    when 2 then m.r2 = value
    else        m.r3 = value
    end
  end

  # The byte an IN from #m0FF returns for module `m` (section 13, "R0 read").
  def r0_status(m : Spectrum::ZxPoly::Module) : UInt8
    a = m.last_m1
    value = 0_u8
    value |= 0x01_u8 if m.cpu.halted?
    value |= 0x02_u8 if held?(m)
    value |= 0x04_u8 if (a & 0x0002) != 0
    value |= 0x08_u8 if (a & 0x0004) != 0
    value |= 0x10_u8 if (a & 0x0080) != 0
    value |= 0x20_u8 if (a & 0x0800) != 0
    value |= 0xC0_u8 if (a & 0x4000) != 0
    value
  end

  # --- Wait and interrupts (sections 9 and 10) ---

  # WAIT = (slave and not 3D00.0) or STOP.
  def held?(m : Spectrum::ZxPoly::Module) : Bool
    m.stop? || (!m.master? && (@port_3d00 & 0x01) == 0)
  end

  # Whether module `m` is sent the frame interrupt (section 10): CPU0 always, CPU1-CPU3 only while
  # #3D00 is locked.
  def takes_frame_int?(m : Spectrum::ZxPoly::Module) : Bool
    m.master? || locked?
  end

  # Whether module `m`'s /INT is gated off now (section 10): on CPU0 by #7FFD bit 7 while both
  # #3D00 and #7FFD are unlocked; on CPU1-CPU3 while a local reset is feeding them its bytes.
  #   mask7  = not 3D00.7 and not 7FFD.5 and 7FFD.7
  #   INT(0) = (FRAME or LINT(0)) and not mask7
  #   INT(k) = not FEED and ((3D00.7 and FRAME) or LINT(k))
  def int_blocked?(m : Spectrum::ZxPoly::Module) : Bool
    if m.master?
      !locked? && !m.paging_locked? && (m.port_7ffd & 0x80) != 0
    else
      m.feeding?
    end
  end

  # A local INT to module `k`, requested at T-state `t`. It is a pulse like the frame interrupt
  # (the reference emulator gives it the same length); a request while one is pending is the same
  # request.
  def local_int(k : Int32, t : Int64) : Nil
    cpu = @cpus[k]
    expire = t + INT_PULSE_T
    cpu.int_expire_t = cpu.int_active? ? {cpu.int_expire_t, expire}.max : expire
    cpu.int_active = true
  end

  # A local NMI to module `k`: discarded while its R1 bit 4 is set, otherwise remembered until the
  # CPU can take it.
  def local_nmi(k : Int32) : Nil
    return if (@modules[k].r1 & 0x10) != 0
    @cpus[k].nmi_pending = true
  end

  # The common NMI (section 10): it reaches every CPU, whatever its R1 bit 4. A CPU that waits
  # takes it when it can run.
  def common_nmi : Nil
    @cpus.each(&.nmi_pending=(true))
  end

  # Starts a local reset of module `m` (section 2), requested by a write at T-state `t`. FEED is
  # true from now on. The CPU is reset before its next T-state, even while held: the instruction in
  # progress is abandoned. It comes out of reset at T-state `t + 1`, the same for every CPU the
  # write resets: they share the clock and the reset line, so they leave it in step.
  def request_local_reset(m : Spectrum::ZxPoly::Module, t : Int64) : Nil
    m.reset_pending = true
    m.reset_at = t + 1
  end

  # The CPU of module `m` goes through /RESET: it starts from address 0, where its first three reads
  # return R1, R2 and R3. The reset ends the stop latch's hold; the specification does not say, but
  # a held CPU never fetches, so nothing else could.
  private def apply_local_reset(m : Spectrum::ZxPoly::Module, cpu : Z80::CPU) : Nil
    m.reset_pending = false
    cpu.tstates = m.reset_at if cpu.tstates < m.reset_at
    m.stop = false
    m.owed = 3
    m.injecting = false
    m.was_halted = false
    cpu.soft_reset
  end

  # Called when module `m`'s CPU has just entered HALT (section 10): while #3D00 is unlocked, its R1
  # bits 0-3 pick the modules to notify, bit 6 sends them an INT and bit 7 an NMI.
  private def halt_entered(m : Spectrum::ZxPoly::Module, t : Int64) : Nil
    return if locked?
    r1 = m.r1
    4.times do |k|
      next if (r1 & (1 << k)) == 0
      local_int(k, t) if (r1 & 0x40) != 0
      local_nmi(k) if (r1 & 0x80) != 0
    end
  end

  # --- The Beta Disk (section 15) ---

  # An IN from a VG93 port by a CPU in TR-DOS at T-state `t`: #1F status, #3F track, #5F sector,
  # #7F data, #FF system register. The caller has checked the port.
  def disk_read(port : UInt16, t : Int64) : UInt8
    case port & 0xFF
    when 0x1F then @fdc.read_status(t)
    when 0x3F then @fdc.read_track
    when 0x5F then @fdc.read_sector_reg
    when 0x7F then @fdc.read_data(t)
    else           @fdc.read_system(t)
    end
  end

  # The same register without the side effects of reading it.
  def disk_peek(port : UInt16) : UInt8
    case port & 0xFF
    when 0x1F then @fdc.status
    when 0x3F then @fdc.track
    when 0x5F then @fdc.sector
    when 0x7F then @fdc.data
    else           @fdc.peek_system
    end
  end

  # An OUT to a VG93 port by a CPU in TR-DOS at T-state `t`: #1F command, #3F track, #5F sector,
  # #7F data, #FF system register.
  def disk_write(port : UInt16, value : UInt8, t : Int64) : Nil
    case port & 0xFF
    when 0x1F then @fdc.write_command(value, t)
    when 0x3F then @fdc.write_track(value)
    when 0x5F then @fdc.write_sector_reg(value)
    when 0x7F then @fdc.write_data(value)
    else           @fdc.write_system(value)
    end
  end

  # --- The I/O map (sections 3 and 8) ---

  # The heap cell a bridge cycle of module `target` uses for `port`: the target's adder with the
  # port in place of the CPU address; 0000-3FFF is bank 0 RAM even with #7FFD bit 6 clear.
  private def bridge_cell(target : Int32, port : UInt16) : Int32
    m = @modules[target]
    m.cell(m.bank_at(port), (port & 0x3FFF).to_i32)
  end

  # The byte CPU0's IN reads from module `target`'s RAM.
  def bridge_read(target : Int32, port : UInt16) : UInt8
    cell = bridge_cell(target, port)
    cell < 0 ? NO_RAM_BYTE : @heap[cell]
  end

  # CPU0's OUT at T-state `t` stores into module `target`'s RAM and sends it a local NMI. Neither
  # the target's write protect nor #3D00 bit 7 blocks it.
  def bridge_write(target : Int32, port : UInt16, value : UInt8, t : Int64) : Nil
    cell = bridge_cell(target, port)
    if cell >= 0
      before_heap_write(cell, t + 2)
      @heap[cell] = value
    end
    local_nmi(target)
  end

  # The flat read of section 7: the byte at module `target`'s heap base + port, not paged.
  def flat_read(target : Int32, port : UInt16) : UInt8
    @heap[((@modules[target].r0 & 7).to_i32 << 16) + port.to_i32]
  end

  # --- Video ---

  # Byte `offset` (0x0000-0x1AFF) of module `n`'s current screen, as the video controller reads it
  # (section 3, "Video port").
  @[AlwaysInline]
  def screen_byte(n : Int32, offset : Int32) : UInt8
    m = @modules[n]
    cell = Board.cell(m.r0, m.screen_bank, offset)
    cell < 0 ? NO_SCREEN_BYTE : @heap[cell]
  end

  # Called before a CPU stores into heap `cell` at T-state `t`: when the cell is part of a screen
  # the video controller shows, the picture is painted up to `t` with the old byte first.
  def before_heap_write(cell : Int32, t : Int64) : Nil
    @modules.each do |mod|
      base = Board.cell(mod.r0, mod.screen_bank, 0)
      next if base < 0
      if cell >= base && cell < base + 0x1B00
        ula.render_up_to_tstates(t)
        return
      end
    end
  end

  # --- Running ---

  # System reset (section 2). The heap is not touched.
  def reset : Nil
    @port_3d00 = 0_u8
    @modules.each(&.reset)
    @cpus.each(&.reset)
  end

  # Sets every CPU's T-state counter, so all four count from the same frame origin.
  def tstates=(t : Int64) : Nil
    @cpus.each(&.tstates=(t))
  end

  # Runs one frame that starts at T-state `frame_start`. Each CPU stops at the first instruction
  # boundary at or after the frame end, then takes the frame interrupt if it may, as the single-CPU
  # machines do. A held CPU keeps counting T-states without running.
  #
  # `break_at` is asked with CPU0's PC before each CPU0 instruction; when it answers true the frame
  # stops there and `run_frame` returns false. It returns true when the frame ran to its end.
  def run_frame(frame_start : Int64, break_at : Proc(UInt16, Bool)? = nil) : Bool
    ula = self.ula
    ula.begin_frame(frame_start)
    frame_end = frame_start + FRAME_TSTATES
    cpus = @cpus
    loop do
      k = next_cpu(frame_end)
      break if k < 0
      cpu = cpus[k]
      mod = @modules[k]
      apply_local_reset(mod, cpu) if mod.reset_pending?
      if held?(mod)
        cpu.tstates += 1
        next
      end
      if cpu.instruction_boundary?
        if k == 0 && break_at && break_at.call(cpu.pc)
          ula.render_up_to_tstates(earliest_tstates)
          return false
        end
        cpu.instruction_hook.try &.call
      end
      cpu.tick
      if cpu.instruction_boundary?
        halt_entered(mod, cpu.tstates) if cpu.halted? && !mod.was_halted?
        cpu.int_blocked = int_blocked?(mod)
        cpu.end_instruction
        mod.was_halted = cpu.halted?
        ula.render_up_to_tstates(earliest_tstates) if k == 0
      end
    end

    send_frame_interrupt
    ula.end_frame
    @fdc.tick_fade
    ula.render_screen
    true
  end

  # The frame interrupt at the end of a frame, to each module that takes it.
  private def send_frame_interrupt : Nil
    @modules.each_with_index do |mod, k|
      next unless takes_frame_int?(mod)
      cpu = @cpus[k]
      cpu.int_blocked = int_blocked?(mod)
      if held?(mod)
        # A held CPU does not sample /INT; the pulse ends unseen unless it is released in time.
        cpu.int_active = true
        cpu.int_expire_t = cpu.tstates + INT_PULSE_T
      else
        cpu.assert_int(INT_PULSE_T)
      end
    end
  end

  # The CPU to advance next: the one with the smallest T-state count (CPU0 first on a tie) that
  # is still inside the frame, or is running and in the middle of an instruction. -1 when none.
  private def next_cpu(frame_end : Int64) : Int32
    best = -1
    best_t = Int64::MAX
    4.times do |i|
      cpu = @cpus[i]
      t = cpu.tstates
      inside = t < frame_end || (!held?(@modules[i]) && !cpu.instruction_boundary?)
      if inside && t < best_t
        best = i
        best_t = t
      end
    end
    best
  end

  private def earliest_tstates : Int64
    @cpus.min_of(&.tstates)
  end
end
