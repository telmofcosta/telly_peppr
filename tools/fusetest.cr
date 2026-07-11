# Z80 instruction-level test runner.
# Parses tests.in and tests.expected from an external test-vector
# directory, executes each test on our CPU, and compares the final
# CPU state and memory.
#
# Usage: crystal run tools/fusetest.cr -- <path-to-test-vectors-dir>

require "../src/z80"

# Test IO bus: port reads return the high byte of the port address.
class FuseTestIO < Z80::IOBus
  def read(port : UInt16) : UInt8
    ((port >> 8) & 0xFF).to_u8
  end

  def write(port : UInt16, value : UInt8) : Nil
  end
end

if ARGV.empty?
  STDERR.puts "Usage: fusetest <path-to-fuse-z80-tests-dir>"
  exit 1
end

test_dir = ARGV[0]
in_file = File.join(test_dir, "tests.in")
exp_file = File.join(test_dir, "tests.expected")

unless File.exists?(in_file) && File.exists?(exp_file)
  STDERR.puts "Cannot find tests.in and tests.expected in #{test_dir}"
  exit 1
end

def parse_regs(line : String) : NamedTuple(
  af: UInt16, bc: UInt16, de: UInt16, hl: UInt16,
  af_shadow: UInt16, bc_shadow: UInt16, de_shadow: UInt16, hl_shadow: UInt16,
  ix: UInt16, iy: UInt16, sp: UInt16, pc: UInt16, memptr: UInt16)
  parts = line.strip.split
  {
    af: parts[0].to_u16(16), bc: parts[1].to_u16(16),
    de: parts[2].to_u16(16), hl: parts[3].to_u16(16),
    af_shadow: parts[4].to_u16(16), bc_shadow: parts[5].to_u16(16),
    de_shadow: parts[6].to_u16(16), hl_shadow: parts[7].to_u16(16),
    ix: parts[8].to_u16(16), iy: parts[9].to_u16(16),
    sp: parts[10].to_u16(16), pc: parts[11].to_u16(16),
    memptr: parts[12].to_u16(16),
  }
end

def parse_state(line : String) : NamedTuple(
  i: UInt8, r: UInt8, iff1: Bool, iff2: Bool, im: UInt8, halted: Bool, tstates: Int32)
  parts = line.strip.split
  {
    i: parts[0].to_u8(16), r: parts[1].to_u8(16),
    iff1: parts[2] != "0", iff2: parts[3] != "0",
    im: parts[4].to_u8, halted: parts[5] != "0", tstates: parts[6].to_i32,
  }
end

def parse_mem(line : String) : Array({UInt16, UInt8})
  parts = line.strip.split
  return [] of {UInt16, UInt8} if parts.empty? || parts[0] == "-1"
  addr = parts[0].to_u16(16)
  result = [] of {UInt16, UInt8}
  parts[1..].each do |part|
    break if part == "-1"
    result << {addr, part.to_u8(16)}
    addr = addr &+ 1
  end
  result
end

struct TestInput
  property name : String = ""
  property regs : NamedTuple(
    af: UInt16, bc: UInt16, de: UInt16, hl: UInt16,
    af_shadow: UInt16, bc_shadow: UInt16, de_shadow: UInt16, hl_shadow: UInt16,
    ix: UInt16, iy: UInt16, sp: UInt16, pc: UInt16, memptr: UInt16) = {
    af: 0_u16, bc: 0_u16, de: 0_u16, hl: 0_u16,
    af_shadow: 0_u16, bc_shadow: 0_u16, de_shadow: 0_u16, hl_shadow: 0_u16,
    ix: 0_u16, iy: 0_u16, sp: 0_u16, pc: 0_u16, memptr: 0_u16,
  }
  property state : NamedTuple(
    i: UInt8, r: UInt8, iff1: Bool, iff2: Bool, im: UInt8, halted: Bool, tstates: Int32) = {
    i: 0_u8, r: 0_u8, iff1: false, iff2: false, im: 0_u8, halted: false, tstates: 0,
  }
  property mem : Array({UInt16, UInt8}) = [] of {UInt16, UInt8}
end

struct TestExpected
  property name : String = ""
  property regs : NamedTuple(
    af: UInt16, bc: UInt16, de: UInt16, hl: UInt16,
    af_shadow: UInt16, bc_shadow: UInt16, de_shadow: UInt16, hl_shadow: UInt16,
    ix: UInt16, iy: UInt16, sp: UInt16, pc: UInt16, memptr: UInt16) = {
    af: 0_u16, bc: 0_u16, de: 0_u16, hl: 0_u16,
    af_shadow: 0_u16, bc_shadow: 0_u16, de_shadow: 0_u16, hl_shadow: 0_u16,
    ix: 0_u16, iy: 0_u16, sp: 0_u16, pc: 0_u16, memptr: 0_u16,
  }
  property state : NamedTuple(
    i: UInt8, r: UInt8, iff1: Bool, iff2: Bool, im: UInt8, halted: Bool, tstates: Int32) = {
    i: 0_u8, r: 0_u8, iff1: false, iff2: false, im: 0_u8, halted: false, tstates: 0,
  }
  property mem : Array({UInt16, UInt8}) = [] of {UInt16, UInt8}
end

def parse_inputs(path : String) : Array(TestInput)
  tests = [] of TestInput
  lines = File.read_lines(path)
  i = 0
  while i < lines.size
    line = lines[i].strip
    i += 1
    next if line.empty?
    test = TestInput.new
    test.name = line
    test.regs = parse_regs(lines[i]); i += 1
    test.state = parse_state(lines[i]); i += 1
    while i < lines.size
      line = lines[i].strip; i += 1
      break if line == "-1"
      test.mem.concat(parse_mem(line))
    end
    tests << test
  end
  tests
end

def parse_expected(path : String) : Hash(String, TestExpected)
  results = {} of String => TestExpected
  lines = File.read_lines(path)
  i = 0
  while i < lines.size
    line = lines[i].strip
    i += 1
    next if line.empty?
    test = TestExpected.new
    test.name = line
    while i < lines.size && lines[i].starts_with?("  ")
      i += 1
    end
    test.regs = parse_regs(lines[i]); i += 1
    test.state = parse_state(lines[i]); i += 1
    while i < lines.size
      line = lines[i].strip
      break if line.empty?
      i += 1
      test.mem.concat(parse_mem(line)) unless line == "-1"
    end
    results[test.name] = test
  end
  results
end

inputs = parse_inputs(in_file)
expected = parse_expected(exp_file)

passed = 0
failed = 0
skipped = 0
failures = [] of String

inputs.each do |input|
  exp = expected[input.name]?
  unless exp
    skipped += 1
    next
  end

  memory = Z80::FlatMemory.new
  input.mem.each { |addr, byte| memory.write(addr, byte) }

  cpu = Z80::CPU.new(memory: memory, io: FuseTestIO.new)

  cpu.af = input.regs[:af]
  cpu.bc = input.regs[:bc]
  cpu.de = input.regs[:de]
  cpu.hl = input.regs[:hl]
  cpu.af_shadow = input.regs[:af_shadow]
  cpu.b_shadow = (input.regs[:bc_shadow] >> 8).to_u8
  cpu.c_shadow = (input.regs[:bc_shadow] & 0xFF).to_u8
  cpu.d_shadow = (input.regs[:de_shadow] >> 8).to_u8
  cpu.e_shadow = (input.regs[:de_shadow] & 0xFF).to_u8
  cpu.h_shadow = (input.regs[:hl_shadow] >> 8).to_u8
  cpu.l_shadow = (input.regs[:hl_shadow] & 0xFF).to_u8
  cpu.ix = input.regs[:ix]
  cpu.iy = input.regs[:iy]
  cpu.sp = input.regs[:sp]
  cpu.pc = input.regs[:pc]
  cpu.wz = input.regs[:memptr]
  cpu.i = input.state[:i]
  cpu.r = input.state[:r]
  cpu.iff1 = input.state[:iff1]
  cpu.iff2 = input.state[:iff2]
  cpu.im = input.state[:im]
  cpu.halted = input.state[:halted]
  cpu.tstates = 0

  target_tstates = input.state[:tstates]
  while cpu.tstates < target_tstates
    cpu.step
  end

  errors = [] of String

  got_af = cpu.af; exp_af = exp.regs[:af]
  got_bc = cpu.bc; exp_bc = exp.regs[:bc]
  got_de = cpu.de; exp_de = exp.regs[:de]
  got_hl = cpu.hl; exp_hl = exp.regs[:hl]
  got_ix = cpu.ix; exp_ix = exp.regs[:ix]
  got_iy = cpu.iy; exp_iy = exp.regs[:iy]
  got_sp = cpu.sp; exp_sp = exp.regs[:sp]
  got_pc = cpu.pc; exp_pc = exp.regs[:pc]

  errors << "AF: got %04x exp %04x" % {got_af, exp_af} if got_af != exp_af
  errors << "BC: got %04x exp %04x" % {got_bc, exp_bc} if got_bc != exp_bc
  errors << "DE: got %04x exp %04x" % {got_de, exp_de} if got_de != exp_de
  errors << "HL: got %04x exp %04x" % {got_hl, exp_hl} if got_hl != exp_hl
  errors << "IX: got %04x exp %04x" % {got_ix, exp_ix} if got_ix != exp_ix
  errors << "IY: got %04x exp %04x" % {got_iy, exp_iy} if got_iy != exp_iy
  errors << "SP: got %04x exp %04x" % {got_sp, exp_sp} if got_sp != exp_sp
  errors << "PC: got %04x exp %04x" % {got_pc, exp_pc} if got_pc != exp_pc

  got_af_s = cpu.af_shadow; exp_af_s = exp.regs[:af_shadow]
  got_bc_s = (cpu.b_shadow.to_u16 << 8) | cpu.c_shadow.to_u16
  got_de_s = (cpu.d_shadow.to_u16 << 8) | cpu.e_shadow.to_u16
  got_hl_s = (cpu.h_shadow.to_u16 << 8) | cpu.l_shadow.to_u16
  exp_bc_s = exp.regs[:bc_shadow]; exp_de_s = exp.regs[:de_shadow]; exp_hl_s = exp.regs[:hl_shadow]

  errors << "AF': got %04x exp %04x" % {got_af_s, exp_af_s} if got_af_s != exp_af_s
  errors << "BC': got %04x exp %04x" % {got_bc_s, exp_bc_s} if got_bc_s != exp_bc_s
  errors << "DE': got %04x exp %04x" % {got_de_s, exp_de_s} if got_de_s != exp_de_s
  errors << "HL': got %04x exp %04x" % {got_hl_s, exp_hl_s} if got_hl_s != exp_hl_s

  errors << "I: got %02x exp %02x" % {cpu.i, exp.state[:i]} if cpu.i != exp.state[:i]
  errors << "R: got %02x exp %02x" % {cpu.r, exp.state[:r]} if cpu.r != exp.state[:r]
  errors << "IFF1: got #{cpu.iff1?} exp #{exp.state[:iff1]}" if cpu.iff1? != exp.state[:iff1]
  errors << "IFF2: got #{cpu.iff2?} exp #{exp.state[:iff2]}" if cpu.iff2? != exp.state[:iff2]
  errors << "IM: got #{cpu.im} exp #{exp.state[:im]}" if cpu.im != exp.state[:im]
  errors << "halted: got #{cpu.halted?} exp #{exp.state[:halted]}" if cpu.halted? != exp.state[:halted]
  errors << "tstates: got #{cpu.tstates} exp #{exp.state[:tstates]}" if cpu.tstates != exp.state[:tstates]

  exp.mem.each do |addr, byte|
    got = memory.read(addr)
    errors << "mem[%04x]: got %02x exp %02x" % {addr, got, byte} if got != byte
  end

  if errors.empty?
    passed += 1
  else
    failed += 1
    if failures.size < 50
      failures << "FAIL #{input.name}: #{errors.join(", ")}"
    end
  end
end

puts "FUSE Z80 tests: #{passed} passed, #{failed} failed, #{skipped} skipped (#{inputs.size} total)"
puts ""
unless failures.empty?
  puts "First failures:"
  failures.each { |failure| puts "  #{failure}" }
end

exit(failed > 0 ? 1 : 0)
