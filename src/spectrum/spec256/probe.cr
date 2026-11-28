# A copy of the real CPU that runs the next instruction against read-only
# memory, to learn which addresses the instruction touches. The Spec256 shadow
# CPUs then repeat those accesses on colour planes (see Shadow).

# One instruction's memory and IO accesses, in order.
class Spectrum::Spec256::AccessLog
  CAPACITY = 16

  getter count : Int32 = 0
  getter io_count : Int32 = 0

  # Whether the 48K BASIC ROM was the ROM at 0x0000 for this instruction.
  property? basic_rom : Bool = false

  # The last byte read in an M1 cycle: the opcode, or the one after a CB or ED
  # prefix (0xCB for DD CB d xx, whose opcode byte is not read in an M1 cycle).
  getter opcode : UInt8 = 0_u8

  # The address of that last M1 read.
  getter opcode_address : UInt16 = 0_u16

  def initialize
    @write = StaticArray(Bool, CAPACITY).new(false)
    @fetch = StaticArray(Bool, CAPACITY).new(false)
    @m1 = StaticArray(Bool, CAPACITY).new(false)
    @addr = StaticArray(UInt16, CAPACITY).new(0_u16)
    @ram = StaticArray(Int32, CAPACITY).new(-1)
    @value = StaticArray(UInt8, CAPACITY).new(0_u8)
    @io = StaticArray(UInt8, CAPACITY).new(0_u8)
  end

  def clear : Nil
    @count = 0
    @io_count = 0
    @opcode = 0_u8
    @opcode_address = 0_u16
  end

  def add_read(addr : UInt16, value : UInt8, fetch : Bool, ram : Int32, m1 : Bool = false) : Nil
    if m1
      @opcode = value
      @opcode_address = addr
    end
    @m1[@count] = m1 if @count < CAPACITY
    add(false, fetch, addr, value, ram)
  end

  def add_write(addr : UInt16, value : UInt8, ram : Int32) : Nil
    @m1[@count] = false if @count < CAPACITY
    add(true, false, addr, value, ram)
  end

  def add_io(value : UInt8) : Nil
    return if @io_count >= CAPACITY
    @io[@io_count] = value
    @io_count += 1
  end

  def write?(index : Int32) : Bool
    @write[index]
  end

  # True for opcode and operand bytes, as opposed to data reads.
  def fetch?(index : Int32) : Bool
    @fetch[index]
  end

  # True for an opcode byte fetched in an M1 cycle.
  def m1?(index : Int32) : Bool
    @m1[index]
  end

  def addr(index : Int32) : UInt16
    @addr[index]
  end

  def value(index : Int32) : UInt8
    @value[index]
  end

  # Where the access landed in RAM (see ColourMemory), or -1 for ROM.
  def ram(index : Int32) : Int32
    @ram[index]
  end

  def io_value(index : Int32) : UInt8
    @io[index]
  end

  private def add(write : Bool, fetch : Bool, addr : UInt16, value : UInt8, ram : Int32) : Nil
    return if @count >= CAPACITY
    @write[@count] = write
    @fetch[@count] = fetch
    @addr[@count] = addr
    @value[@count] = value
    @ram[@count] = ram
    @count += 1
  end
end

# Tells opcode and operand fetches apart from data reads: an operand fetch
# is a memory read started by `fetch_operand`, a data read by any other
# `start_mem_read`. (Opcode fetches are flagged by the bus in `on_m1_fetch`.)
class Spectrum::Spec256::ProbeCPU < Z80::CPU
  getter? operand_fetch : Bool = false

  private def start_mem_read(addr : UInt16) : Nil
    @operand_fetch = false
    super
  end

  private def fetch_operand : Nil
    super
    @operand_fetch = true
  end
end

# Reads the real memory without side effects and drops writes, logging both.
class Spectrum::Spec256::ProbeBus < Z80::MemoryBus
  property cpu : ProbeCPU? = nil

  def initialize(@memory : Spectrum::Memory::RamMapped,
                 @log : AccessLog)
    @m1 = false
  end

  def on_m1_fetch(address : UInt16) : Nil
    @m1 = true
  end

  def read(address : UInt16) : UInt8
    value = @memory.peek(address)
    m1 = @m1
    fetch = m1 || (@cpu.try(&.operand_fetch?) || false)
    @m1 = false
    @log.add_read(address, value, fetch, @memory.ram_offset(address), m1)
    value
  end

  def write(address : UInt16, value : UInt8) : Nil
    @log.add_write(address, value, @memory.ram_offset(address))
  end
end

# Port reads give the value the real machine would return; writes are dropped.
class Spectrum::Spec256::ProbeIO < Z80::IOBus
  def initialize(@peek : Proc(UInt16, UInt8), @log : AccessLog)
  end

  def read(port : UInt16) : UInt8
    value = @peek.call(port)
    @log.add_io(value)
    value
  end

  def write(port : UInt16, value : UInt8) : Nil
  end
end
