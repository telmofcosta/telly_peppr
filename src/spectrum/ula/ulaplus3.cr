# ZX Spectrum +3 architecture ULA - shared by +2A and +3 hardware.
#
# Two deltas vs the 128K ULA:
#
#   - Port 0x1FFD (decoded as `(port & 0xF002) == 0x1000`) writes are
#     forwarded to MemoryPlus3#write_port_1ffd (paging, ROM-high bit,
#     special all-RAM mode).
#   - Reads from odd ports return 0xFF. The +3 hardware does not
#     expose the ULA's pixel-fetch byte on the bus during contention
#     - the floating-bus trick that works on 48K/128K is unavailable.
#     Software that relies on it is known to behave differently on +3
#     hardware.
#
# The μPD765 floppy disk controller is an *optional peripheral* - the
# only piece of hardware that distinguishes the +2A from the +3 from
# the firmware's point of view. When a `Plus3Fdc` is supplied at
# construction, ports 0x2FFD (main-status, read-only) and 0x3FFD
# (data, read/write) are routed to it; otherwise those ports return
# 0xFF on read and ignore writes (the "+2A" presentation, where no
# drive is wired up). The +3 ROM probes these ports at boot to decide
# whether to render the menu title as "128 +3" or "128 +2A".
#
# Everything else (AY-3-8912, port 0x7FFD paging, screen rendering,
# keyboard/border/beeper on port 0xFE, frame timing) is inherited
# unchanged from ULA128K.
class Spectrum::ULA::ULAPlus3 < Spectrum::ULA::ULA128K
  # Typed reference to the +3 memory for routing port 0x1FFD writes.
  @memoryplus3 : Spectrum::Memory::MemoryPlus3

  getter fdc : Spectrum::Disk::Plus3::Plus3Fdc?

  def initialize(@memoryplus3 : Spectrum::Memory::MemoryPlus3,
                 @fdc : Spectrum::Disk::Plus3::Plus3Fdc? = nil)
    super(@memoryplus3)
  end

  # Writes to an I/O port. Adds port 0x1FFD (paging) and, if a floppy drive is attached, port 0x3FFD
  # (FDC data). 0x2FFD is read-only on real hardware and writes are silently ignored.
  def write(port : UInt16, value : UInt8) : Nil
    if (port & 0xF002) == 0x1000
      @memoryplus3.write_port_1ffd(value)
      # Bit 3 of 0x1FFD drives the disk-drive motor signal. Forward to the FDC so it can gate READY
      # in ST3 and abort any in-flight sector transfer when the motor stops.
      @fdc.try &.motor=(@memoryplus3.motor_on?)
    elsif (port & 0xF002) == 0x3000
      if fdc = @fdc
        fdc.write_data(value)
      end
      return
    end
    super(port, value)
  end

  # +3 hardware decodes 0x7FFD strictly: A15=0, A14=1, A1=0. The 128K's lax decode (A15=0, A1=0)
  # would also match 0x1FFD, scrambling paging on every 1FFD write.
  protected def port_7ffd_decode_match?(port : UInt16) : Bool
    (port & 0xC002) == 0x4000
  end

  # One emulator video frame just ended - tick the FDC heatmap fade.
  # The base class handles the actual frame bookkeeping; we just
  # extend it with our +3-specific access-log decay.
  def end_frame : Nil
    super
    @fdc.try &.tick_fade
  end

  # Reads from an I/O port. AY register reads go through the parent's path. FDC ports 0x2FFD/0x3FFD
  # are routed to the optional Plus3Fdc; without one (the +2A configuration), reads return 0xFF -
  # matching a real +2A's bus floating high on the unconnected drive lines.
  def read(port : UInt16) : UInt8
    if (port & 0xC002) == 0xC000
      @on_io_read.try &.call(port)
      return @ay.read_register
    end
    if (port & 0xF002) == 0x2000
      @on_io_read.try &.call(port)
      return (fdc = @fdc) ? fdc.read_status : 0xFF_u8
    end
    if (port & 0xF002) == 0x3000
      @on_io_read.try &.call(port)
      return (fdc = @fdc) ? fdc.read_data : 0xFF_u8
    end
    if (port & 0x01) != 0
      @on_io_read.try &.call(port)
      # Kempston (A0=1, A5=0) responds even on +2A/+3 - it's an external
      # interface, not part of the machine's odd-port-floats-high rule.
      if kempston_enabled? && (port & 0x0020) == 0
        return kempston_state & 0x1F_u8
      end
      return 0xFF_u8
    end
    super(port)
  end
end
