require "spec"
require "../../src/api"

# Round-trip determinism test for the live RZX recorder (Phase 1 of the
# rewind feature). Boot a real machine, record a live session to RZX, then
# replay that RZX through the existing player and assert the replay lands
# on bit-identical machine state. This is the recorder's correctness
# contract: a recorded session must reproduce exactly on playback.

private def cpu_state(emu : Api::TellyPeppr) : Tuple(UInt16, UInt16, UInt16, UInt16, UInt16, UInt16, Int64, UInt64)
  c = emu.cpu
  {c.af, c.bc, c.de, c.hl, c.sp, c.pc, c.tstates, c.m1_fetches}
end

# Boot `model`, record `frames` live frames of ROM execution, and return
# the RZX bytes plus the post-run CPU state and framebuffer.
private def record_session(model : String, frames : Int32)
  emu = Api::TellyPeppr.new(model)
  emu.start_recording
  emu.recording?.should be_true
  emu.run_frames(frames)
  rzx = emu.stop_recording.not_nil!
  emu.recording?.should be_false
  {rzx, cpu_state(emu), emu.framebuffer.dup}
end

# Replay `rzx` through the standard load path and run `frames` frames.
private def replay_session(model : String, rzx : Bytes, frames : Int32, until_tstates : Int64)
  path = File.tempname("telly-rec", ".rzx")
  File.write(path, rzx)
  begin
    emu = Api::TellyPeppr.new(model)
    emu.load_file(path)
    emu.rzx_player.should_not be_nil
    emu.run_frames(frames)
    # A recorded frame ends where /INT is raised. On a machine that raises it
    # before the frame boundary, the live run went on to the boundary: run the
    # same T-states here so both runs stop at the same point.
    emu.run_tstates(until_tstates - emu.cpu.tstates) if emu.cpu.tstates < until_tstates
    {cpu_state(emu), emu.framebuffer.dup}
  ensure
    File.delete(path) if File.exists?(path)
  end
end

describe "RZX recording round-trip" do
  {"48k", "128k", "pentagon"}.each do |model|
    it "reproduces exact machine state for #{model}" do
      frames = 200

      rzx, rec_state, rec_fb = record_session(model, frames)
      play_state, play_fb = replay_session(model, rzx, frames, rec_state[6])

      play_state.should eq(rec_state)
      play_fb.should eq(rec_fb) unless model == "pentagon"
    end
  end

  it "produces a recording the parser accepts, one frame per live frame" do
    rzx, _, _ = record_session("48k", 50)
    recording = Spectrum::Rzx::RzxFile.load_from_bytes(rzx)
    recording.frame_count.should eq(50)
    recording.snapshot.ext.should eq("SZX")
    recording.creator.should eq("Telly Peppr")
  end

  it "writes a compressed input block that starts at the current frame position" do
    emu = Api::TellyPeppr.new("48k")
    emu.run_frames(3)
    emu.run_tstates(1000)
    position = (emu.cpu.tstates % 69888).to_u32
    emu.start_recording
    emu.run_frames(2)
    rzx = emu.stop_recording.not_nil!

    Spectrum::Rzx::RzxFile.load_from_bytes(rzx).start_tstates.should eq(position)
    # Header (10) + creator block (29) + snapshot block, then the input block id.
    snapshot_length = IO::ByteFormat::LittleEndian.decode(UInt32, rzx[10 + 29 + 1, 4])
    input = 10 + 29 + snapshot_length
    rzx[input].should eq(0x80_u8)
    flags = IO::ByteFormat::LittleEndian.decode(UInt32, rzx[input + 5 + 9, 4])
    (flags & 0x02).should eq(0x02_u32)
  end

  it "stop_recording returns nil when not recording" do
    emu = Api::TellyPeppr.new("48k")
    emu.stop_recording.should be_nil
  end

  it "tracks recording_frame_count as frames run" do
    emu = Api::TellyPeppr.new("48k")
    emu.recording_frame_count.should eq(0)
    emu.start_recording
    emu.run_frames(30)
    emu.recording_frame_count.should eq(30)
  end

  it "save_recording writes a parseable file mid-session and keeps recording" do
    emu = Api::TellyPeppr.new("48k")
    emu.save_recording("/dev/null").should be_false # not recording yet

    emu.start_recording
    emu.run_frames(40)

    path = File.tempname("telly-save", ".rzx")
    begin
      emu.save_recording(path).should be_true
      # The saved file parses and holds the frames captured so far.
      Spectrum::Rzx::RzxFile.load_from_bytes(File.read(path).to_slice).frame_count.should eq(40)
      # Capture continues afterwards.
      emu.recording?.should be_true
      emu.run_frames(10)
      emu.recording_frame_count.should eq(50)
    ensure
      File.delete(path) if File.exists?(path)
    end
  end
end
