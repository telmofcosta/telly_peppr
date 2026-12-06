# The I/O bus of one ZX-Poly CPU (ZXPOLY.MD sections 6, 7, 8, 13 and 15).
#
# An IN or OUT is handled by the CPU that executes it. The peripherals are shared: the ULA port
# #FE (keyboard, border, beeper, tape), the Kempston joystick and the AY live on the board's ULA.
#
# While #3D00 bits 6-5 name a module (the I/O map), CPU0's IN and OUT are RAM cycles of that
# module (the bridge, section 8), and an IN by another CPU also reads the module's flat 64 KB
# (section 7).
#
# A CPU in TR-DOS sees the Beta Disk's VG93 on the exact low bytes #1F, #3F, #5F, #7F and #FF
# (section 15), and none of the other peripherals.
#
# Not emulated yet: the Kempston mouse.
class Spectrum::ZxPoly::ModuleIO < Z80::IOBus
  # No device answers: the specification does not say what the bus then reads. 0xFF, as on a
  # Spectrum with nothing driving the bus outside the screen fetch.
  UNANSWERED = 0xFF_u8

  # Section 15: the VG93 ports, decoded on the low byte, only from TR-DOS.
  DISK_PORTS = {0x1F_u8, 0x3F_u8, 0x5F_u8, 0x7F_u8, 0xFF_u8}

  @board : Spectrum::ZxPoly::Board
  @module : Spectrum::ZxPoly::Module
  @cpu : Z80::CPU? = nil

  def initialize(@board : Spectrum::ZxPoly::Board, @module : Spectrum::ZxPoly::Module)
  end

  def cpu=(@cpu : Z80::CPU)
  end

  # Section 7, with its side effects: a bridge read or a flat read sends the mapped module one
  # local INT, and a VG93 register read moves the controller on.
  def read(port : UInt16) : UInt8
    @on_io_read.try &.call(port)
    t = @cpu.try(&.tstates) || 0_i64
    if bridge?
      value = peek(port)
      @board.local_int(@board.map_target, t)
      return value
    end
    return @board.disk_read(port, t) if disk_port?(port)
    value = peek(port)
    @board.local_int(@board.map_target, t) if flat_read?(port)
    value
  end

  # The byte an IN returns (section 7), without its side effects.
  #   1. CPU0 with the I/O map on: the mapped module's paged RAM at the port address.
  #   2. #3D00: this module's status byte; no peripheral answers.
  #   3. Otherwise the OR of every device that answers, 0xFF when none does.
  def peek(port : UInt16) : UInt8
    m = @module
    return @board.bridge_read(@board.map_target, port) if bridge?
    return @board.status_3d00(m) if port == 0x3D00
    return @board.disk_peek(port) if disk_port?(port)

    answered, result = m.dos? ? {false, 0_u8} : peripherals(port)
    if flat_read?(port)
      result |= @board.flat_read(@board.map_target, port)
      answered = true
    end
    answered ? result : UNANSWERED
  end

  # Whether any device outside TR-DOS answers an IN from `port`, and the OR of what they answer:
  # #FE, the Kempston joystick, the AY, and a module's R0.
  private def peripherals(port : UInt16) : {Bool, UInt8}
    answered = false
    result = 0_u8
    if (port & 0xFF) == 0xFE
      if cpu = @cpu
        result |= @board.ula.read_from(cpu, port)
        answered = true
      end
    end
    if (port & 0xFF) == 0x1F && @board.ula.kempston_enabled?
      result |= @board.ula.kempston_state & 0x1F_u8
      answered = true
    end
    if (port & 0xC002) == 0xC000
      result |= @board.ula.ay.read_register
      answered = true
    end
    if register_port?(port) && register_of(port) == 0
      target = @board.modules[module_of(port)]
      unless target.dos?
        result |= @board.r0_status(target)
        answered = true
      end
    end
    {answered, result}
  end

  # Section 6.
  #   dropOut = R0.4 and port != 7FFD
  #   bridgeW = cpu0 and MAP and not dropOut and (port != 3D00) and (port != 7FFD or R1.5)
  #   own7FFD = not dropOut and port = 7FFD and not (cpu0 and MAP and R1.5) and not 7FFD.5
  # ameba:disable Metrics/CyclomaticComplexity
  def write(port : UInt16, value : UInt8) : Nil
    @on_io_write.try &.call(port, value)
    m = @module
    cpu = @cpu
    return unless cpu
    return if m.out_disabled? && port != 0x7FFD

    if port == 0x7FFD
      if bridge? && (m.r1 & 0x20) != 0
        @board.bridge_write(@board.map_target, port, value, cpu.tstates)
      elsif !m.paging_locked?
        @board.write_7ffd(m, value, cpu.tstates)
      end
      return
    end

    if m.master?
      if port == 0x3D00
        @board.write_3d00(value, cpu.tstates)
        return
      end
      if bridge?
        @board.bridge_write(@board.map_target, port, value, cpu.tstates)
        return
      end
    end

    if disk_port?(port)
      @board.disk_write(port, value, cpu.tstates)
    elsif !m.dos?
      @board.ula.write_from(cpu, port, value) if (port & 0xFF) == 0xFE
      case port & 0xC002
      when 0xC000 then @board.ula.ay.select_register(value)
      when 0x8000 then @board.ula.ay.write_register(cpu.tstates, value)
      end
    end

    # Section 13: #3D00 unlocked, the writer not in TR-DOS, writer index <= target index.
    if register_port?(port) && !@board.locked? && !m.dos?
      target = module_of(port)
      @board.write_register(target, register_of(port), value, cpu.tstates) if m.index <= target
    end
  end

  # A VG93 port, for a CPU in TR-DOS.
  @[AlwaysInline]
  private def disk_port?(port : UInt16) : Bool
    @module.dos? && DISK_PORTS.includes?((port & 0xFF).to_u8)
  end

  # CPU0 with the I/O map on: its IN and OUT are cycles of the mapped module's RAM.
  @[AlwaysInline]
  private def bridge? : Bool
    @module.master? && @board.map_target != 0
  end

  # flatR = MAP and not cpu0 and not DOS and reader != target. #3D00 always returns the reader's
  # status byte (section 7, step 2), so it is not a flat read.
  @[AlwaysInline]
  private def flat_read?(port : UInt16) : Bool
    m = @module
    target = @board.map_target
    target != 0 && !m.master? && !m.dos? && m.index != target && port != 0x3D00
  end

  # A module register port is `(module << 12) | (register << 8) | 0xFF`, module and register 0-3.
  @[AlwaysInline]
  private def register_port?(port : UInt16) : Bool
    (port & 0xCCFF) == 0x00FF
  end

  @[AlwaysInline]
  private def module_of(port : UInt16) : Int32
    ((port >> 12) & 3).to_i32
  end

  @[AlwaysInline]
  private def register_of(port : UInt16) : Int32
    ((port >> 8) & 3).to_i32
  end
end
