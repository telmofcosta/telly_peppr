# The memory bus of one ZX-Poly CPU (ZXPOLY.MD sections 3, 4 and 5).
#
# Every access uses the module that executes it: its R0 base into the 512 KB heap, its #7FFD, and
# its TR-DOS flag. Contention is the Spectrum 128 pattern taken from this CPU's own T-state
# counter; all four counters start at the same frame origin, so this is the one shared frame
# counter of section 3.
class Spectrum::ZxPoly::ModuleMemory < Z80::MemoryBus
  @board : Spectrum::ZxPoly::Board
  @module : Spectrum::ZxPoly::Module
  @cpu : Z80::CPU? = nil

  def initialize(@board : Spectrum::ZxPoly::Board, @module : Spectrum::ZxPoly::Module)
  end

  def cpu=(@cpu : Z80::CPU)
  end

  # Section 4, an M1 before its byte is chosen: store the address for R0; update the TR-DOS flag;
  # sample the stop address; and start returning the local-reset bytes on an M1 at address 0.
  #   DOS'   = DOS and A[15:8] < 0x40, or not DOS and 7FFD.4 and A[15:8] = 0x3D
  #   sample = not 3D00.7 and not FEED
  #   STOP'  = sample ? (A != 0 and A = (R3 << 8) | R2) : STOP
  def on_m1_fetch(address : UInt16) : Nil
    m = @module
    m.last_m1 = address
    high = address >> 8
    m.dos = m.dos? ? high < 0x40 : ((m.port_7ffd & 0x10) != 0 && high == 0x3D)
    if !@board.locked? && !m.feeding?
      m.stop = address != 0 && address == m.stop_address
    end
    m.injecting = true if m.owed > 0 && !m.injecting? && address == 0
  end

  # While a local reset is returning its bytes, a read returns R1, then R2, then R3 and touches no
  # RAM or ROM (section 4, byte order 1).
  def read(address : UInt16) : UInt8
    @on_read.try &.call(address)
    m = @module
    return m.take_owed_byte if m.injecting?
    peek(address)
  end

  # The byte a read returns from RAM or ROM (section 4, byte order 2-5), without the debugger hook
  # and without taking a local-reset byte.
  def peek(address : UInt16) : UInt8
    m = @module
    if address < 0x4000
      if (m.port_7ffd & 0x40) != 0
        @board.heap[m.cell(0, address.to_i32)]
      else
        page = m.dos? ? Board::ROM_PAGE_TRDOS : ((m.port_7ffd & 0x10) != 0 ? Board::ROM_PAGE_48 : Board::ROM_PAGE_128)
        @board.rom[page * Board::BANK_SIZE + address.to_i32]
      end
    else
      cell = m.cell(m.bank_at(address), (address & 0x3FFF).to_i32)
      # A cycle with sum[19] set selects no RAM. What the CPU then reads is not specified.
      cell < 0 ? Board::NO_RAM_BYTE : @board.heap[cell]
    end
  end

  # Section 5: writeEn = not R0.3 and (not LO or (7FFD.6 and not 3D00.7)), and the cell is in the
  # heap. A discarded write leaves the cell unchanged.
  def write(address : UInt16, value : UInt8) : Nil
    @on_write.try &.call(address, value)
    m = @module
    return if m.write_protected?
    if address < 0x4000
      return if (m.port_7ffd & 0x40) == 0 || @board.locked?
    end
    cell = m.cell(m.bank_at(address), (address & 0x3FFF).to_i32)
    return if cell < 0
    if cpu = @cpu
      # The byte commits at the end of T3; see Memory48K#write for the +2.
      @board.before_heap_write(cell, cpu.tstates + 2)
    end
    @board.heap[cell] = value
  end

  # Section 3, "Contention": cont = (A[15:14] = 01) or (A[15:14] = 11 and 7FFD.0), with the
  # Spectrum 128 delay at this CPU's T-state. The specification lists memory reads and writes;
  # the CPU also calls this for the internal cycles that hold an address on the bus, as on the
  # Spectrum 128 the timing is taken from.
  @[AlwaysInline]
  def contend(address : UInt16) : Nil
    return unless contended?(address)
    if cpu = @cpu
      delay = Spectrum::Memory::Contention.delay_128k(cpu.tstates)
      cpu.tstates += delay if delay > 0
    end
  end

  @[AlwaysInline]
  private def contended?(address : UInt16) : Bool
    case address >> 14
    when 1 then true
    when 3 then (@module.port_7ffd & 0x01) != 0
    else        false
    end
  end

  # Section 3: a port in `cont` adds the pattern at the access T-state; a ULA port (A0 low) then
  # adds the pattern one T-state later; any other contended port adds three further samples, each
  # one T-state after the delay just inserted. A port outside `cont` that is not a ULA port adds
  # nothing. This adds only the delays; the CPU adds the 4 T-states of the cycle.
  def io_contend(port : UInt16) : Nil
    cpu = @cpu
    return unless cpu
    ula_port = (port & 0x0001) == 0
    if contended?(port)
      if ula_port
        d1 = Spectrum::Memory::Contention.delay_128k(cpu.tstates).to_i64
        cpu.tstates += d1 + 1
        d2 = Spectrum::Memory::Contention.delay_128k(cpu.tstates).to_i64
        cpu.tstates += d2 - 1
      else
        d1 = Spectrum::Memory::Contention.delay_128k(cpu.tstates).to_i64
        cpu.tstates += d1 + 1
        d2 = Spectrum::Memory::Contention.delay_128k(cpu.tstates).to_i64
        cpu.tstates += d2 + 1
        d3 = Spectrum::Memory::Contention.delay_128k(cpu.tstates).to_i64
        cpu.tstates += d3 + 1
        d4 = Spectrum::Memory::Contention.delay_128k(cpu.tstates).to_i64
        cpu.tstates += d4 - 3
      end
    elsif ula_port
      cpu.tstates += 1
      d = Spectrum::Memory::Contention.delay_128k(cpu.tstates).to_i64
      cpu.tstates += d - 1
    end
  end

  # The ROM tape trap would load one module's memory and leave the other three behind, so it never
  # fires on ZX-Poly. Tapes load through the shared EAR input instead.
  def trap_rom_active? : Bool
    false
  end
end
