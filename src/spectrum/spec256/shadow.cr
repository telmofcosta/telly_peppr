# The Spec256 colour engine. Before the real CPU runs an instruction, a probe
# copy of it runs the instruction to log its memory accesses. Eight "plane"
# CPUs, whose registers hold plane p of every register, then run the same
# instruction. Their opcode and operand bytes are the real ones, but every data
# read or write goes to plane p of the ColourMemory at the address the real
# CPU used. Control flow and addresses therefore follow the real CPU, while
# colour moves through loads, stores, ALU operations, rotates, exchanges,
# stack operations and block copies exactly as the data does.
#
# ROM is plain data (every plane equal to the byte), except the character set
# of the 48K ROM when a coloured ROM font was loaded. An interrupt the real CPU
# accepts between two instructions pushes the return address; the colour of
# those two stack bytes becomes plain data too.

# Plane p of the ColourMemory, as the memory of one plane CPU. The k-th access
# of the plane CPU is matched with the k-th access of the probe.
class Spectrum::Spec256::PlaneBus < Z80::MemoryBus
  property cursor : Int32 = 0

  def initialize(@plane : Int32, @colour : ColourMemory, @log : AccessLog,
                 @memory : Spectrum::Memory::RamMapped, @rules : ReadRules)
  end

  def read(address : UInt16) : UInt8
    k = @cursor
    @cursor += 1
    return 0xFF_u8 if k >= @log.count || @log.write?(k)
    return @log.value(k) if @log.fetch?(k)
    # A table read: this plane reads where its own registers point.
    return own_address_byte(address) if @rules.hit?(@log.addr(k), @log.opcode)

    ram = @log.ram(k)
    if ram < 0
      # ROM: plain data, except the coloured character set of the 48K ROM.
      if @log.basic_rom? && (word = @colour.rom_font_word(@log.addr(k)))
        return Plane.extract(word, @plane)
      end
      return @log.value(k)
    end
    Plane.extract(@colour.read(ram), @plane)
  end

  # Plane p of the byte at `address`, in RAM or in the ROM.
  private def own_address_byte(address : UInt16) : UInt8
    ram = @memory.ram_offset(address)
    if ram >= 0
      Plane.extract(@colour.read(ram), @plane)
    elsif @log.basic_rom? && (word = @colour.rom_font_word(address))
      Plane.extract(word, @plane)
    else
      @memory.peek(address)
    end
  end

  def write(address : UInt16, value : UInt8) : Nil
    k = @cursor
    @cursor += 1
    return unless k < @log.count && @log.write?(k)

    ram = @log.ram(k)
    return if ram < 0
    shift = 8 * @plane
    word = @colour.read(ram) & ~(0xFF_u64 << shift)
    @colour.write(ram, word | (value.to_u64 << shift))
  end
end

# Port reads give the plane CPU the value the real machine read, for every
# plane; writes are dropped.
class Spectrum::Spec256::PlaneIO < Z80::IOBus
  property cursor : Int32 = 0

  def initialize(@log : AccessLog)
  end

  def read(port : UInt16) : UInt8
    k = @cursor
    @cursor += 1
    k < @log.io_count ? @log.io_value(k) : 0xFF_u8
  end

  def write(port : UInt16, value : UInt8) : Nil
  end
end

# The registers of one plane CPU, for rewind.
record Spectrum::Spec256::PlaneState,
  a : UInt8, f : UInt8, b : UInt8, c : UInt8, d : UInt8, e : UInt8, h : UInt8, l : UInt8,
  a_alt : UInt8, f_alt : UInt8, b_alt : UInt8, c_alt : UInt8, d_alt : UInt8, e_alt : UInt8,
  h_alt : UInt8, l_alt : UInt8, ix : UInt16, iy : UInt16

class Spectrum::Spec256::Shadow
  getter planes : Array(Z80::CPU)

  def initialize(@colour : ColourMemory, @master : Z80::CPU,
                 @memory : Spectrum::Memory::RamMapped,
                 ula : Spectrum::ULA::ULA48K, rules : ReadRules = ReadRules.new)
    @predicted_sp = nil
    @log = AccessLog.new
    probe_bus = ProbeBus.new(@memory, @log)
    @probe = ProbeCPU.new(memory: probe_bus,
      io: ProbeIO.new(->(port : UInt16) { ula.peek(port) }, @log))
    probe_bus.cpu = @probe

    @buses = Array(PlaneBus).new(Plane::PLANES) { |plane| PlaneBus.new(plane, @colour, @log, @memory, rules) }
    @ios = Array(PlaneIO).new(Plane::PLANES) { PlaneIO.new(@log) }
    @planes = Array(Z80::CPU).new(Plane::PLANES) do |plane|
      Z80::CPU.new(memory: @buses[plane], io: @ios[plane]).as(Z80::CPU)
    end
    sync
  end

  # Gives every plane the registers of the real CPU, as if uncoloured.
  def sync : Nil
    @planes.each { |cpu| Shadow.copy_registers(@master, cpu) }
    @predicted_sp = nil
  end

  def registers : Array(PlaneState)
    @planes.map do |cpu|
      PlaneState.new(cpu.a, cpu.f, cpu.b, cpu.c, cpu.d, cpu.e, cpu.h, cpu.l,
        cpu.a_shadow, cpu.f_shadow, cpu.b_shadow, cpu.c_shadow, cpu.d_shadow, cpu.e_shadow,
        cpu.h_shadow, cpu.l_shadow, cpu.ix, cpu.iy)
    end
  end

  def registers=(states : Array(PlaneState))
    @predicted_sp = nil
    @planes.each_with_index do |cpu, plane|
      s = states[plane]
      cpu.a, cpu.f, cpu.b, cpu.c, cpu.d, cpu.e, cpu.h, cpu.l = s.a, s.f, s.b, s.c, s.d, s.e, s.h, s.l
      cpu.a_shadow, cpu.f_shadow, cpu.b_shadow, cpu.c_shadow = s.a_alt, s.f_alt, s.b_alt, s.c_alt
      cpu.d_shadow, cpu.e_shadow, cpu.h_shadow, cpu.l_shadow = s.d_alt, s.e_alt, s.h_alt, s.l_alt
      cpu.ix, cpu.iy = s.ix, s.iy
    end
  end

  # Applies the instruction the real CPU is about to run to the colour.
  # Call it just before `@master.step`.
  def run_instruction : Nil
    account_for_interrupt
    Shadow.copy_registers(@master, @probe)
    @log.clear
    @log.basic_rom = @memory.basic_rom_active?
    @probe.step
    @predicted_sp = @probe.sp

    @planes.each_with_index do |cpu, plane|
      @buses[plane].cursor = 0
      @ios[plane].cursor = 0
      cpu.pc = @master.pc
      cpu.sp = @master.sp
      cpu.i = @master.i
      cpu.r = @master.r
      cpu.halted = @master.halted?
      cpu.step
    end
  end

  # If the real CPU's SP is exactly 2 below where the last instruction left it,
  # it accepted an interrupt, which pushed the return address.
  private def account_for_interrupt : Nil
    expected = @predicted_sp
    return unless expected && @master.sp == expected &- 2
    2.times do |i|
      addr = @master.sp &+ i
      offset = @memory.ram_offset(addr)
      @colour.write(offset, Plane.replicate(@memory.peek(addr))) if offset >= 0
    end
  end

  def self.copy_registers(from : Z80::CPU, to : Z80::CPU) : Nil
    to.a = from.a
    to.f = from.f
    to.b = from.b
    to.c = from.c
    to.d = from.d
    to.e = from.e
    to.h = from.h
    to.l = from.l
    to.a_shadow = from.a_shadow
    to.f_shadow = from.f_shadow
    to.b_shadow = from.b_shadow
    to.c_shadow = from.c_shadow
    to.d_shadow = from.d_shadow
    to.e_shadow = from.e_shadow
    to.h_shadow = from.h_shadow
    to.l_shadow = from.l_shadow
    to.sp = from.sp
    to.pc = from.pc
    to.ix = from.ix
    to.iy = from.iy
    to.i = from.i
    to.r = from.r
    to.iff1 = from.iff1?
    to.iff2 = from.iff2?
    to.im = from.im
    to.halted = from.halted?
  end
end
