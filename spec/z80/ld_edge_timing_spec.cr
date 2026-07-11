# Timing-regression spec for the 48K ROM's `LD-EDGE-1` routine ($05E7).
#
# `LD-EDGE-1` is the per-half-pulse measurement loop the ROM uses to
# read tape data. Each iteration costs exactly 59 T-states on a real
# Z80 (uncontended); the iteration count it returns for a controlled
# half-period thus reflects the cumulative accuracy of our CPU + IO
# instruction timing. If any of the constituent instructions (INC, RET,
# LD, IN, RRA, XOR, AND, JR) drifts by even 1 T-state, the iteration
# count will diverge.
#
# Loop body (uncontended): 59T per iteration.
#   INC B (4) + RET Z fall-through (5) + LD A,$7F (7) + IN A,($FE) (11)
#   + RRA (4) + RET NC fall-through (5) + XOR C (4) + AND $20 (7)
#   + JR Z taken (12) = 59T.
#
# Pre-loop fixed cost: 358T.
#   LD A,$16 (7) + 21×16 + 1×11 (DEC/JR loop down to A=0) + AND A (4)
#   = 7 + 336 + 11 + 4 = 358T.
#
# Exit iteration cost: 54T (JR Z falls through, costs 7 instead of 12).
#
# Adding contention regenerates the same numbers ±1 depending on frame
# phase - that's the canary for our contention table being correct.
require "spec"
require "../../src/spectrum"

# Test memory: 48K BASIC ROM at 0x0000, RAM elsewhere. Contention is togglable so we can measure
# pure CPU+IO base timing then layer 128K ULA contention on top.
private class TestMemory < Z80::MemoryBus
  property? contention_enabled : Bool = false
  @cpu : Z80::CPU? = nil
  @data : Bytes

  def initialize(rom_path : String)
    @data = Bytes.new(0x10000, 0_u8)
    File.read(rom_path).to_slice.copy_to(@data)
  end

  def cpu=(@cpu : Z80::CPU)
  end

  def read(address : UInt16) : UInt8
    @data[address]
  end

  def write(address : UInt16, value : UInt8) : Nil
    @data[address] = value if address >= 0x4000
  end

  def contend(address : UInt16) : Nil
    # No-op - only IO contention matters for `LD-EDGE-1`.
  end

  def io_contend(port : UInt16) : Nil
    return unless contention_enabled?
    cpu = @cpu
    return unless cpu

    contended_high = port >= 0x4000_u16 && port < 0x8000_u16
    ula_port = (port & 0x0001_u16) == 0_u16

    if contended_high && ula_port
      d1 = Spectrum::Memory::Contention.delay_128k(cpu.tstates).to_i64
      cpu.tstates += d1 + 1
      d2 = Spectrum::Memory::Contention.delay_128k(cpu.tstates).to_i64
      cpu.tstates += d2 - 1
    elsif ula_port
      cpu.tstates += 1
      d = Spectrum::Memory::Contention.delay_128k(cpu.tstates).to_i64
      cpu.tstates += d - 1
    end
  end
end

# Square-wave IO bus: returns the EAR signal as a square wave with a user-controlled half-period in
# T-states. The keyboard "BREAK" bit is always held HIGH so the loop exits via the EAR-change path,
# not the break-key path.
private class SquareWaveIO < Z80::IOBus
  property half_period_tstates : Int64 = 1166_i64
  property t0 : Int64 = 0_i64
  @cpu : Z80::CPU? = nil

  def cpu=(@cpu : Z80::CPU)
  end

  def read(port : UInt16) : UInt8
    cpu = @cpu
    return 0xFF_u8 unless cpu
    return 0xFF_u8 unless (port & 0x01_u16) == 0_u16
    full = @half_period_tstates * 2
    elapsed = (cpu.tstates - @t0) % full
    bit6 = elapsed >= @half_period_tstates ? 0x40_u8 : 0x00_u8
    0xBF_u8 | bit6 | 0x01_u8
  end

  def write(port : UInt16, value : UInt8) : Nil
  end
end

private record EdgeResult, iterations : Int32, tstates : Int64, success : Bool

private def run_ld_edge(cpu : Z80::CPU, io : SquareWaveIO, mem : TestMemory,
                        half_period : Int64, start_tstates : Int64 = 0_i64) : EdgeResult
  io.half_period_tstates = half_period
  cpu.reset
  cpu.tstates = start_tstates
  io.t0 = cpu.tstates

  cpu.b = 0_u8
  cpu.c = 0_u8
  cpu.a = 0_u8
  cpu.f = 0_u8
  cpu.iff1 = false
  cpu.iff2 = false
  cpu.sp = 0xFF00_u16

  # Push a sentinel return address (0xFFFF) so we can detect when LD-EDGE-1 returns.
  cpu.sp = (cpu.sp - 1).to_u16
  mem.write(cpu.sp, 0xFF_u8)
  cpu.sp = (cpu.sp - 1).to_u16
  mem.write(cpu.sp, 0xFF_u8)

  cpu.pc = 0x05E7_u16

  start_t = cpu.tstates
  steps = 0
  while cpu.pc != 0xFFFF_u16 && steps < 50_000
    cpu.step
    steps += 1
  end

  EdgeResult.new(
    iterations: cpu.b.to_i32,
    tstates: cpu.tstates - start_t,
    success: (cpu.f & 0x01_u8) != 0)
end

private def make_test
  mem = TestMemory.new("assets/resources/roms/spectrum/48.rom")
  io = SquareWaveIO.new
  cpu = Z80::CPU.new(memory: mem, io: io)
  mem.cpu = cpu
  io.cpu = cpu
  {cpu, io, mem}
end

describe "48K ROM LD-EDGE-1 timing ($05E7)" do
  describe "uncontended (pure CPU+IO base timing)" do
    # iteration count = ceil((half_period - 358 - 26) / 59) + 1 where 26T is the offset of IN
    # A,(FE)'s sample point inside an iteration and 358T is the pre-loop fixed cost.
    {
       583_i64 => 5,  # speedlock 4 bit-0 half
       855_i64 => 9,  # ROM bit-0 half
      1129_i64 => 14, # speedlock 4 0x14-block bit-1 half
      1166_i64 => 15, # speedlock 4 0x11-block bit-1 half
      1710_i64 => 24, # ROM bit-1 half
    }.each do |half_period, expected|
      it "returns #{expected} iterations for a #{half_period}T half-pulse" do
        cpu, io, mem = make_test
        mem.contention_enabled = false
        r = run_ld_edge(cpu, io, mem, half_period)
        r.success.should be_true
        r.iterations.should eq(expected)
      end
    end

    it "takes exactly 59 T-states per loop iteration" do
      # Two pulse durations differing by exactly one iteration's worth should produce iteration
      # counts differing by 1 and total T-state counts differing by exactly 59.
      cpu, io, mem = make_test
      mem.contention_enabled = false
      r1 = run_ld_edge(cpu, io, mem, 1166_i64)
      r2 = run_ld_edge(cpu, io, mem, 1166_i64 + 59_i64)
      (r2.iterations - r1.iterations).should eq(1)
      (r2.tstates - r1.tstates).should eq(59)
    end
  end

  describe "with 128K ULA contention" do
    # Contention adds 0 to ~6 T-states per IO access depending on frame
    # phase, so iteration count for a given half-period should land in
    # a narrow band centered on the uncontended count or just below it.
    it "produces a 14- or 15-iteration result for 1166T (speedlock 4 bit-1)" do
      cpu, io, mem = make_test
      mem.contention_enabled = true
      iters_seen = Set(Int32).new
      frame_t = Spectrum::Memory::Contention::FRAME_TSTATES_128K.to_i64
      32.times do |i|
        r = run_ld_edge(cpu, io, mem, 1166_i64, (i * frame_t // 32))
        r.success.should be_true
        iters_seen << r.iterations
      end
      iters_seen.subset_of?(Set{14, 15}).should be_true
    end

    it "always returns 5 iterations for 583T (speedlock 4 bit-0)" do
      cpu, io, mem = make_test
      mem.contention_enabled = true
      frame_t = Spectrum::Memory::Contention::FRAME_TSTATES_128K.to_i64
      32.times do |i|
        r = run_ld_edge(cpu, io, mem, 583_i64, (i * frame_t // 32))
        r.success.should be_true
        r.iterations.should eq(5)
      end
    end
  end
end
