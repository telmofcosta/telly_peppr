abstract class Z80::MemoryBus
  abstract def read(address : UInt16) : UInt8
  abstract def write(address : UInt16, value : UInt8) : Nil

  # Optional debugger hooks. When set, concrete subclasses invoke them at
  # the top of read/write. Default nil - overhead is one nil-check per access.
  property on_read : Proc(UInt16, Nil)? = nil
  property on_write : Proc(UInt16, UInt8, Nil)? = nil

  # Called by the CPU at T2 of every M1 (opcode fetch) cycle with the address about to be fetched,
  # before the actual read. Machines with address-driven ROM paging (notably the Beta Disk Interface
  # on Pentagon, where TR-DOS ROM pages in on M1 fetch from 0x3D00-0x3DFF and out on M1 fetch from
  # >= 0x4000) hook here. The default no-op keeps the hot path branch-free on every other machine.
  def on_m1_fetch(address : UInt16) : Nil
  end

  # Called by the CPU when it takes an NMI, after PC is pushed and before the jump to 0x0066. The
  # Beta Disk Interface on the Pentagon pages TR-DOS in here, as Fuse's `z80_nmi` does with
  # `beta_page`. The default does nothing.
  def on_nmi : Nil
  end

  # Applies contention for an address on the bus without any data transfer. Called by the CPU during
  # internal processing cycles where the address bus holds a register value (IR, HL, SP, etc.) and
  # the ULA may stall the clock. Override in machine-specific subclasses; defaults to no-op.
  def contend(address : UInt16) : Nil
  end

  # Applies I/O contention for a port access. Override in machine-specific
  # subclasses; defaults to no-op.
  def io_contend(port : UInt16) : Nil
  end

  # True when the ROM containing the 48K BASIC `LD-BYTES` routine is paged in at $0000. The Spectrum
  # tape trap consults this before firing so it doesn't intercept unrelated code that happens to
  # live at $0556 in some other ROM page (128K editor, +3DOS). Default false; overridden by each
  # machine-specific memory class.
  def trap_rom_active? : Bool
    false
  end

  def read16(address : UInt16) : UInt16
    lo = read(address).to_u16
    hi = read(address &+ 1).to_u16
    (hi << 8) | lo
  end

  def write16(address : UInt16, value : UInt16) : Nil
    write(address, (value & 0xFF).to_u8)
    write(address &+ 1, (value >> 8).to_u8)
  end
end

class Z80::FlatMemory < Z80::MemoryBus
  def initialize
    @data = Bytes.new(0x10000, 0_u8)
  end

  def read(address : UInt16) : UInt8
    @on_read.try &.call(address)
    @data[address]
  end

  def write(address : UInt16, value : UInt8) : Nil
    @on_write.try &.call(address, value)
    @data[address] = value
  end
end
