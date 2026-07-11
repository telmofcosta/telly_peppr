require "spec"
require "../src/z80"

# Creates a CPU with the given bytes loaded at origin. Returns the CPU ready to execute from origin.
def make_cpu(bytes : Array(UInt8) = [] of UInt8, origin : UInt16 = 0_u16) : Z80::CPU
  memory = Z80::FlatMemory.new
  bytes.each_with_index do |byte, i|
    memory.write((origin &+ i).to_u16, byte)
  end
  cpu = Z80::CPU.new(memory: memory, io: Z80::NullIO.new)
  cpu.pc = origin
  cpu
end
