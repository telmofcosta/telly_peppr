require "spec"
require "../../src/spectrum"
require "../../src/z80"

# The ULA records each `OUT (#FE)` border-color change in
# `border_transitions` so the GUI / headless painters can place the
# transition at the correct horizontal pixel. The recorded T-state must
# correspond to the moment the painter's coordinate system places at the
# right composite x; empirically this is `cpu.tstates - 2` for the OUT
# call site, which matches the reference border-effect fixtures pixel-
# for-pixel against the reference engine.
#
# A regression here (e.g. dropping back to `-3`) shifts those effects
# 2 pixels left. This spec pins the invariant.
private def make_cpu_ula : {Z80::CPU, Spectrum::ULA::ULA48K}
  rom = Bytes.new(0x4000, 0_u8)
  memory = Spectrum::Memory::Memory48K.new(rom)
  ula = Spectrum::ULA::ULA48K.new(memory)
  cpu = Z80::CPU.new(memory: memory, io: ula)
  ula.cpu = cpu
  memory.cpu = cpu
  {cpu, ula}
end

describe "border transition recording offset" do
  it "records OUT (#FE),A latch at cpu.tstates - 2 of the moment ula.write fires" do
    cpu, ula = make_cpu_ula

    # Place OUT (#FE),A at 0x8000 (RAM, no contention for 48K). Opcode 0xD3, operand 0xFE.
    cpu.memory.write(0x8000_u16, 0xD3_u8)
    cpu.memory.write(0x8001_u16, 0xFE_u8)

    cpu.pc = 0x8000_u16
    cpu.a = 0x02_u8 # bits 0..2 = 2 (red), differs from default 0 (black).

    t_before = cpu.tstates
    consumed = cpu.step
    consumed.should eq(11) # OUT (n),A is 11T

    ula.border_transitions.size.should eq(1)
    recorded_t, recorded_color = ula.border_transitions.first

    # ula.write fires at mcycle_t == 3 of M3 (T3 start). With our tick model (mcycle_t++ before
    # dispatch, tstates++ after), cpu.tstates at the call site equals t_before + 4 (M1) + 3 (M2) + 2
    # (T1+TW of M3 already complete) = t_before + 9. The recording offset is -2, so the stored value
    # must be t_before + 7.
    recorded_t.should eq(t_before + 7)
    recorded_color.should eq(0x02_u8)
  end

  it "does not record a transition if the new border color matches the current one" do
    cpu, ula = make_cpu_ula
    ula.border_color = 0x03_u8
    cpu.memory.write(0x8000_u16, 0xD3_u8)
    cpu.memory.write(0x8001_u16, 0xFE_u8)
    cpu.pc = 0x8000_u16
    cpu.a = 0x03_u8 # same as current border_color

    cpu.step
    ula.border_transitions.size.should eq(0)
  end

  it "records the new color only, masking high bits of the OUT value" do
    cpu, ula = make_cpu_ula
    cpu.memory.write(0x8000_u16, 0xD3_u8)
    cpu.memory.write(0x8001_u16, 0xFE_u8)
    cpu.pc = 0x8000_u16
    # Bits 3+ are non-border (MIC/EAR); only bits 0..2 matter.
    cpu.a = 0xF5_u8 # 1111_0101 -> border = 5 (cyan)

    cpu.step
    ula.border_transitions.size.should eq(1)
    _, recorded_color = ula.border_transitions.first
    recorded_color.should eq(0x05_u8)
  end
end
