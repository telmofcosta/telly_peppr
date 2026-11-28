require "spec"
require "../../src/api"

# Program at 0x8000: copies the coloured bytes at 0xA000-0xA0FF, round and
# round, into 0xA100, so the colour of 0xA100 changes all the time.
private PROGRAM = [
  0x21_u8, 0x00_u8, 0xA0_u8, # LD HL,0xA000
  0x7E_u8,                   # loop: LD A,(HL)
  0x32_u8, 0x00_u8, 0xA1_u8, # LD (0xA100),A
  0x2C_u8,                   # INC L (wraps within 0xA000-0xA0FF)
  0x18_u8, 0xF9_u8,          # JR loop
]

private def memory_of(emu : Api::TellyPeppr) : Spectrum::Memory::RamMapped
  emu.cpu.memory.as(Spectrum::Memory::RamMapped)
end

# Colour for 0xA000-0xA0FF (a different index for every pixel); the rest of
# RAM uncoloured.
private def coloured_state(emu : Api::TellyPeppr) : Spectrum::Spec256::State
  memory = memory_of(emu)
  colour = Spectrum::Spec256::ColourMemory.uncoloured(memory.ram_pages)
  256.times do |offset|
    group = Bytes.new(8) { |bit| ((offset * 8 + bit) % 251 + 1).to_u8 }
    colour.write(memory.ram_offset((0xA000 + offset).to_u16), Spectrum::Spec256::Plane.from_group(group))
  end
  Spectrum::Spec256::State.new(colour)
end

private def booted_machine(model : String = "48k") : Api::TellyPeppr
  emu = Api::TellyPeppr.new(model)
  PROGRAM.each_with_index { |byte, i| emu.cpu.memory.write((0x8000 + i).to_u16, byte) }
  emu.cpu.pc = 0x8000_u16
  emu.cpu.sp = 0xF000_u16
  emu
end

# {colour of 0xA100, colour of plane 3's A register} - what rewind must restore.
private def colour_state(emu : Api::TellyPeppr) : {UInt64, UInt8}
  state = emu.spec256.not_nil!
  {state.colour.read(memory_of(emu).ram_offset(0xA100_u16)), state.shadow.not_nil!.planes[3].a}
end

describe "Spec256 colour and rewind" do
  it "restores the colour memory and plane registers when stepping back" do
    emu = booted_machine
    emu.spec256 = coloured_state(emu)
    emu.start_recording

    history = [colour_state(emu)]
    5.times do
      emu.run_frame
      history << colour_state(emu)
    end
    history.uniq.size.should be > 3 # the colour really changes frame to frame

    emu.enter_rewind
    (history.size - 2).downto(0) do |frame|
      emu.rewind_step.should be_true
      colour_state(emu).should eq history[frame]
    end
  end

  it "keeps rewind working when Spec256 colour appears while recording" do
    emu = booted_machine
    emu.start_recording
    emu.run_frames(2)

    emu.spec256 = coloured_state(emu)
    history = [colour_state(emu)]
    3.times do
      emu.run_frame
      history << colour_state(emu)
    end

    emu.enter_rewind
    (history.size - 2).downto(0) do |frame|
      emu.rewind_step.should be_true
      colour_state(emu).should eq history[frame]
    end
  end

  it "keeps rewind working when Spec256 colour is dropped by a reset" do
    emu = booted_machine
    emu.spec256 = coloured_state(emu)
    emu.start_recording
    emu.run_frames(2)

    emu.reset
    emu.spec256.should be_nil
    emu.run_frames(2)

    emu.enter_rewind
    emu.rewind_step.should be_true
  end

  it "restores the colour on a 128K machine too" do
    emu = booted_machine("128k")
    emu.spec256 = coloured_state(emu)
    emu.start_recording

    history = [colour_state(emu)]
    4.times do
      emu.run_frame
      history << colour_state(emu)
    end
    history.uniq.size.should be > 3

    emu.enter_rewind
    (history.size - 2).downto(0) do |frame|
      emu.rewind_step.should be_true
      colour_state(emu).should eq history[frame]
    end
  end
end
