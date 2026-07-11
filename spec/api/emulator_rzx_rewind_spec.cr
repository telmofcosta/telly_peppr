require "spec"
require "../../src/api"

# Live rewind engine (per-frame delta ring): record a session, step back
# frame-by-frame to an earlier frame, and verify the machine lands on the
# exact state it had there - then that exiting rewind branches (truncates
# the abandoned future) and resumes recording forward.

private def regs(emu : Api::TellyPeppr)
  c = emu.cpu
  {c.af, c.bc, c.de, c.hl, c.sp, c.pc, c.tstates, c.m1_fetches}
end

private def step_back(emu : Api::TellyPeppr, n : Int32)
  n.times { break unless emu.rewind_step }
end

describe "live RZX rewind (delta ring)" do
  it "rewinds to the exact machine state of an earlier frame" do
    emu = Api::TellyPeppr.new("48k")
    emu.start_recording

    emu.run_frames(400)
    ref400 = regs(emu)
    fb400 = emu.framebuffer.dup

    emu.run_frames(50)
    ref450 = regs(emu)

    emu.run_frames(150) # head at frame 600
    emu.recording_frame_count.should eq(600)

    # Hold-rewind back 200 frames -> frame 400.
    emu.enter_rewind
    emu.rewinding?.should be_true
    step_back(emu, 200)
    emu.rewind_frame.should eq(400)
    regs(emu).should eq(ref400)
    emu.framebuffer.should eq(fb400)

    # Release: branch at 400, discard 400..600, resume recording.
    emu.exit_rewind
    emu.rewinding?.should be_false
    emu.recording_frame_count.should eq(400)

    # Resuming reproduces the original timeline (pure ROM execution), so
    # frame 450's state matches what it was before the rewind.
    emu.run_frames(50)
    emu.recording_frame_count.should eq(450)
    regs(emu).should eq(ref450)
  end

  it "clamps rewind at frame 0 and stays replayable" do
    emu = Api::TellyPeppr.new("48k")
    emu.start_recording
    emu.run_frames(120)

    emu.enter_rewind
    step_back(emu, 10_000) # way past the start
    emu.rewind_frame.should eq(0)
    emu.rewind_step.should be_false # nothing left to step back to
    emu.exit_rewind
    emu.recording_frame_count.should eq(0)

    # A fresh forward run still records cleanly from the branch point.
    emu.run_frames(30)
    emu.recording_frame_count.should eq(30)
  end

  it "keeps the delta buffer small relative to full snapshots" do
    emu = Api::TellyPeppr.new("48k")
    emu.start_recording
    emu.run_frames(600)
    # 600 full 48K snapshots would be ~29 MB; deltas must be far smaller.
    ring = emu.rewind_ring.not_nil!
    ring.byte_size.should be < (5_i64 * 1024 * 1024)
  end

  it "keeps history before a branch rewindable after release" do
    emu = Api::TellyPeppr.new("48k")
    emu.start_recording
    emu.run_frames(200)
    ref200 = regs(emu)  # ground truth for frame 200
    emu.run_frames(300) # head at 500

    # Rewind to 300 and release (branch there). Frame 200 is now BEFORE the
    # branch point. The old bug cleared the whole ring on release, so 200
    # became unreachable; a later rewind would clamp at 300.
    emu.enter_rewind
    step_back(emu, 200) # 500 -> 300
    emu.exit_rewind
    emu.recording_frame_count.should eq(300)

    # A few more short press/release cycles for good measure.
    emu.run_frames(40) # head 340
    3.times do
      emu.enter_rewind
      step_back(emu, 5)
      emu.exit_rewind
      emu.run_frames(5) # head back to 340
    end

    # Frame 200 (before the branch) must still be rewindable and exact.
    emu.recording_frame_count.should eq(340)
    emu.enter_rewind
    emu.rewinding?.should be_true
    step_back(emu, 140) # 340 -> 200
    emu.rewind_frame.should eq(200)
    regs(emu).should eq(ref200)
  end

  it "does not enter rewind when not recording" do
    emu = Api::TellyPeppr.new("48k")
    emu.enter_rewind
    emu.rewinding?.should be_false
  end
end
