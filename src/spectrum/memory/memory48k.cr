# ZX Spectrum 48K memory map.
#
# Address space layout:
#   0x0000-0x3FFF (16KB) - ROM, read-only. Contains the BASIC interpreter and
#                          system routines. Writes to this region are silently
#                          ignored, matching real hardware behavior.
#   0x4000-0x57FF ( 6KB) - Display file (pixel bitmap, used by ULA for rendering).
#   0x5800-0x5AFF (768B) - Attribute file (color data: ink, paper, bright, flash).
#   0x5B00-0x7FFF (~9KB) - General-purpose RAM (contended by ULA).
#   0x8000-0xFFFF (32KB) - General-purpose RAM (uncontended).
#
# The full 0x4000-0xFFFF range (48KB) is contiguous RAM - the display/attribute
# regions are just regular RAM that the ULA reads for screen output.
#
# Memory contention: the 16KB at 0x4000-0x7FFF shares a bus with the ULA.
# During active screen drawing, the ULA periodically locks the CPU out of
# this memory, adding wait states. When the `cpu` property is set,
# read/write calls to contended addresses automatically apply the
# appropriate delay from the contention table.
class Spectrum::Memory::Memory48K < Z80::MemoryBus
  include Spectrum::Memory::RamMapped

  # Size of the ROM region in bytes (16KB).
  ROM_SIZE = 0x4000_u16

  # Total addressable memory (64KB).
  MEMORY_SIZE = 0x10000

  # Start of contended memory region (shared with ULA).
  CONTENDED_START = 0x4000_u16

  # End of contended memory region (exclusive).
  CONTENDED_END = 0x8000_u16

  @rom : Bytes
  @ram : Bytes

  # CPU reference for contention timing. When set, memory accesses to the contended region
  # (0x4000-0x7FFF) add ULA contention delays to the CPU's T-state counter. Set via `cpu=` after
  # both Memory and CPU are created, since they have a circular dependency.
  @cpu : Z80::CPU? = nil

  # ULA reference for mid-instruction rendering catch-up. When set,
  # writes to the display/attribute area will force the ULA to render
  # up to the current T-state *before* the write is applied to memory.
  @ula : Spectrum::ULA::ULA48K? = nil

  # Loads a Spectrum memory map from a ROM file on disk.
  #
  # Raises `ArgumentError` if the file is not exactly 16,384 bytes.
  def self.from_rom(path : String) : self
    new(File.read(path).to_slice)
  end

  # Creates a new Spectrum memory map with the given ROM data.
  #
  # The ROM bytes are copied, so the caller's buffer is not aliased.
  # RAM is initialized to zero.
  #
  # Raises `ArgumentError` if `rom` is not exactly 16,384 bytes.
  def initialize(rom : Bytes)
    if rom.size != ROM_SIZE
      raise ArgumentError.new("ROM must be exactly #{ROM_SIZE} bytes, got #{rom.size}")
    end
    @rom = rom.dup
    @ram = Bytes.new(MEMORY_SIZE - ROM_SIZE, 0_u8)
  end

  # Connects the CPU for contention timing. Must be called after both Memory and CPU are created.
  def cpu=(@cpu : Z80::CPU)
  end

  # 48K has only the 48K BASIC ROM, always paged at $0000.
  def trap_rom_active? : Bool
    true
  end

  # Connects the ULA for rendering catch-up on memory writes.
  def ula=(@ula : Spectrum::ULA::ULA48K)
  end

  # Reads a byte from the given 16-bit address.
  #
  # Addresses 0x0000-0x3FFF read from ROM; 0x4000-0xFFFF read from RAM.
  # Live RAM (the 48 KB at 0x4000-0xFFFF) as a single-element page array, for
  # the rewind ring to diff and patch directly. The slice aliases actual RAM.
  # ROM is excluded - it never changes.
  def ram_pages : Array(Bytes)
    [@ram]
  end

  # Reads a byte without firing the debugger read hook.
  def peek(address : UInt16) : UInt8
    address < ROM_SIZE ? @rom[address] : @ram[address &- ROM_SIZE]
  end

  def basic_rom : Bytes
    @rom
  end

  def basic_rom_active? : Bool
    true
  end

  # Where `address` falls in the RAM pages laid end to end (`ram_pages`), or -1
  # for ROM.
  def ram_offset(address : UInt16) : Int32
    address < ROM_SIZE ? -1 : (address &- ROM_SIZE).to_i
  end

  # Contention is NOT applied here - the CPU tick handlers own contention
  # timing and call contend() at the correct T-state (T1 of each M-cycle).
  def read(address : UInt16) : UInt8
    @on_read.try &.call(address)
    if address < ROM_SIZE
      @rom[address]
    else
      @ram[address &- ROM_SIZE]
    end
  end

  # Writes a byte to the given 16-bit address.
  #
  # Writes to the ROM region (0x0000-0x3FFF) are silently ignored.
  # Writes to RAM (0x4000-0xFFFF) are stored normally.
  # Contention is handled by CPU tick handlers, not here.
  def write(address : UInt16, value : UInt8) : Nil
    @on_write.try &.call(address, value)
    return if address < ROM_SIZE

    # Intercept writes to the display/attribute area (0x4000 - 0x5AFF).
    # Force the ULA to catch up its rendering to the current beam position
    # *before* the memory is updated, so columns already passed by the ULA
    # are rendered with their pre-write values.
    #
    # We pass `cpu.tstates + 2` instead of plain `cpu.tstates`. memory.write
    # is invoked at T3 of the MemWrite M-cycle, when cpu.tstates is still
    # the value from the end of T2 - i.e. M_start + 2. The real Z80 only
    # commits the byte at the end of T3 (M_start + 3), and the ULA's attr
    # fetch for column C samples at line_offset C*4 + 2. The first column
    # whose attr fetch can see the new byte is therefore
    # ceil((commit - line_start - 2) / 4) = floor((cpu.tstates + 2 - line_start) / 4),
    # which is what `render_up_to_tstates(cpu.tstates + 2)` computes as
    # beam_col. Without the +2 the renderer would lock in the new byte one
    # column too early on writes that land mid-attr-fetch, producing the
    # classic diagonal-mosaic symptom instead of clean stripes.
    if address >= 0x4000_u16 && address < 0x5B00_u16
      if ula = @ula
        if cpu = @cpu
          ula.render_up_to_tstates(cpu.tstates + 2)
        end
      end
    end

    @ram[address &- ROM_SIZE] = value
  end

  # Applies ULA contention delay for accesses to the contended memory region. If the address is in
  # 0x4000-0x7FFF and the CPU is connected, looks up the delay from the pre-computed contention
  # table and adds it to the CPU's T-state counter. Called both internally (from read/write for bus
  # cycle contention) and externally (from the CPU for internal cycle contention where an address
  # sits on the bus without a data transfer).
  @[AlwaysInline]
  def contend(address : UInt16) : Nil
    if address >= CONTENDED_START && address < CONTENDED_END
      if cpu = @cpu
        delay = Spectrum::Memory::Contention.delay(cpu.tstates)
        cpu.tstates += delay if delay > 0
      end
    end
  end

  # Applies I/O contention for a port access. The pattern depends on two
  # factors: whether the port's high byte is in the contended range
  # (0x40-0x7F), and whether the port is a ULA port (bit 0 = 0).
  #
  # Four patterns (from "The ZX Spectrum ULA" by Chris Smith):
  #   High contended + ULA port:     C:1, C:3
  #   High contended + non-ULA port: C:1, C:1, C:1, C:1
  #   High uncontended + ULA port:   N:1, C:3
  #   High uncontended + non-ULA:    N:4 (no contention)
  #
  # C = contention check at current T-state, N = no check.
  # The digits after the colon are timing advances within the 4T I/O cycle.
  # This method adds ONLY the contention delays. It temporarily advances
  # tstates to position each contention check correctly, then adjusts back
  # so the caller's subsequent +4T produces the correct total.
  def io_contend(port : UInt16) : Nil
    cpu = @cpu
    return unless cpu

    contended_high = port >= CONTENDED_START && port < CONTENDED_END
    ula_port = (port & 0x0001) == 0

    if contended_high
      if ula_port
        # C:1, C:3 - contend, advance 1T for correct second check, contend.
        d1 = Spectrum::Memory::Contention.delay(cpu.tstates).to_i64
        cpu.tstates += d1 + 1
        d2 = Spectrum::Memory::Contention.delay(cpu.tstates).to_i64
        cpu.tstates += d2 - 1 # net: d1 + d2 (caller adds 4T)
      else
        # C:1, C:1, C:1, C:1
        d1 = Spectrum::Memory::Contention.delay(cpu.tstates).to_i64
        cpu.tstates += d1 + 1
        d2 = Spectrum::Memory::Contention.delay(cpu.tstates).to_i64
        cpu.tstates += d2 + 1
        d3 = Spectrum::Memory::Contention.delay(cpu.tstates).to_i64
        cpu.tstates += d3 + 1
        d4 = Spectrum::Memory::Contention.delay(cpu.tstates).to_i64
        cpu.tstates += d4 - 3 # net: d1+d2+d3+d4 (caller adds 4T)
      end
    elsif ula_port
      # N:1, C:3 - no contention on first check, advance 1T, contend.
      cpu.tstates += 1
      d = Spectrum::Memory::Contention.delay(cpu.tstates).to_i64
      cpu.tstates += d - 1 # net: d (caller adds 4T)
    end
    # N:4 - no contention at all, nothing to add.
  end
end
