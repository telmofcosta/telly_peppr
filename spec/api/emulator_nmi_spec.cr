require "spec"
require "../../src/api"

describe "Api::TellyPeppr#nmi" do
  it "makes the CPU jump to 0x0066 at its next instruction boundary" do
    emu = Api::TellyPeppr.new("48k")
    emu.run_frames(5)
    pc = emu.cpu.pc
    emu.nmi
    emu.cpu.nmi_pending?.should be_true
    emu.step
    emu.cpu.pc.should eq(0x0066)
    emu.cpu.pc.should_not eq(pc)
  end

  it "on the ZX-Poly raises the common NMI on all four CPUs, whatever their R1 bit 4" do
    emu = Api::TellyPeppr.new("zxpoly")
    board = emu.board.not_nil!
    board.modules[2].r1 = 0x10_u8
    emu.nmi
    (0..3).all? { |k| board.cpu(k).nmi_pending? }.should be_true
  end

  it "restarts a recording once the NMI has been taken" do
    emu = Api::TellyPeppr.new("48k")
    emu.start_recording
    emu.run_frames(20)
    emu.recording_frame_count.should eq(20)
    emu.nmi
    emu.run_frames(3)
    emu.recording?.should be_true
    emu.recording_frame_count.should eq(2)
  end
end
