require "spec"
require "../../src/api"

# Program at 0x8000: copies the bytes at 0xA000-0xA0FF, round and round, into
# 0xA100, so the pixels of 0xA100 change all the time.
private PROGRAM = [
  0x21_u8, 0x00_u8, 0xA0_u8, # LD HL,0xA000
  0x7E_u8,                   # loop: LD A,(HL)
  0x32_u8, 0x00_u8, 0xA1_u8, # LD (0xA100),A
  0x2C_u8,                   # INC L
  0x18_u8, 0xF9_u8,          # JR loop
]

private def booted_machine(model : String = "48k") : Api::TellyPeppr
  emu = Api::TellyPeppr.new(model)
  PROGRAM.each_with_index { |byte, i| emu.cpu.memory.write((0x8000 + i).to_u16, byte) }
  256.times { |i| emu.cpu.memory.write((0xA000 + i).to_u16, ((i * 37 + 11) & 0xFF).to_u8) }
  emu.cpu.pc = 0x8000_u16
  emu.cpu.sp = 0xF000_u16
  emu
end

private def attach(emu : Api::TellyPeppr) : Nil
  memory = emu.cpu.memory.as(Spectrum::Memory::RamMapped)
  emu.ulax = Spectrum::Ulax::State.from_dux("", memory)
end

# The eight pixels of 0xA100 (page 2, offset 0x2100 on the 48K machine).
private def pixels_of_a100(emu : Api::TellyPeppr) : Array(UInt16)
  vram = emu.ulax.not_nil!.vram
  Array(UInt16).new(8) { |bit| vram.raw_pixel(2, 0x2100, bit) }
end

describe "ULAX and rewind" do
  it "restores the video memory when stepping back" do
    emu = booted_machine
    attach(emu)
    emu.start_recording

    history = [pixels_of_a100(emu)]
    5.times do
      emu.run_frame
      history << pixels_of_a100(emu)
    end
    history.uniq.size.should be > 2

    emu.enter_rewind
    (history.size - 2).downto(0) do |frame|
      emu.rewind_step.should be_true
      pixels_of_a100(emu).should eq history[frame]
    end
  end

  it "keeps rewind working when ULAX appears while recording" do
    emu = booted_machine
    emu.start_recording
    emu.run_frames(2)

    attach(emu)
    history = [pixels_of_a100(emu)]
    3.times do
      emu.run_frame
      history << pixels_of_a100(emu)
    end

    emu.enter_rewind
    (history.size - 2).downto(0) do |frame|
      emu.rewind_step.should be_true
      pixels_of_a100(emu).should eq history[frame]
    end
  end

  it "drops the ULAX state on reset" do
    emu = booted_machine
    attach(emu)
    emu.start_recording
    emu.run_frames(2)

    emu.reset
    emu.ulax.should be_nil
    emu.run_frames(2)
    emu.enter_rewind
    emu.rewind_step.should be_true
  end
end
