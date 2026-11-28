require "spec"
require "../../src/api"

# Taking control of a played RZX recording, with and without a branch. A
# branch is a new recording that keeps the played recording's snapshot,
# frames and intermissions up to the take-over frame, then records live.

private def cpu_state(emu : Api::TellyPeppr)
  c = emu.cpu
  {c.af, c.bc, c.de, c.hl, c.sp, c.pc, c.tstates, c.m1_fetches}
end

private def with_rzx_file(rzx : Bytes, &)
  path = File.tempname("telly-branch", ".rzx")
  File.write(path, rzx)
  begin
    yield path
  ensure
    File.delete(path) if File.exists?(path)
  end
end

private def play(model : String, rzx : Bytes, frames : Int32) : Api::TellyPeppr
  emu = Api::TellyPeppr.new(model)
  with_rzx_file(rzx) { |path| emu.load_file(path) }
  emu.run_frames(frames)
  emu
end

# Record `frames` live frames from boot.
private def live_rzx(model : String, frames : Int32) : Bytes
  emu = Api::TellyPeppr.new(model)
  emu.start_recording
  emu.run_frames(frames)
  emu.stop_recording.not_nil!
end

private def szx_at(pc : UInt16) : Bytes
  emu = Api::TellyPeppr.new("48k")
  emu.cpu.pc = pc
  Spectrum::Snapshot::SzxFile.save_to_bytes(emu.cpu, emu.ula, "48k",
    memory48k: emu.cpu.memory.as(Spectrum::Memory::Memory48K))
end

# Frames that each run `ic` fetches and read no input.
private def no_input_frames(count : Int32, ic : Int32) : Array(Spectrum::Rzx::RzxFile::Frame)
  Array.new(count) { Spectrum::Rzx::RzxFile::Frame.new(ic.to_u16, Bytes.empty) }
end

# A two-segment recording: 3 frames from a snapshot at 0x8000, then an
# intermission at frame 3 that loads a snapshot at 0xA000 and plays 3 more.
private def multiload_rzx : Bytes
  intermission = Spectrum::Rzx::RzxFile::Intermission.new(3,
    Spectrum::Rzx::RzxFile::Snapshot.new("SZX", szx_at(0xA000_u16)), 4321_u32)
  Spectrum::Rzx::RzxFile.write_to_bytes(szx_at(0x8000_u16), "SZX",
    no_input_frames(6, 10), 1234_u32, "test", {0_u16, 0_u16}, [intermission])
end

describe "RZX take control" do
  it "stops playback without recording when not branching" do
    emu = play("48k", live_rzx("48k", 20), 5)
    emu.take_rzx_control
    emu.rzx_player.should be_nil
    emu.recording?.should be_false
  end

  it "is a no-op without a player" do
    emu = Api::TellyPeppr.new("48k")
    emu.take_rzx_control(branch: true)
    emu.recording?.should be_false
  end

  {"48k", "128k", "pentagon"}.each do |model|
    it "branches a #{model} recording that replays to the live state" do
      original = live_rzx(model, 100)

      emu = play(model, original, 40)
      emu.take_rzx_control(branch: true)
      emu.rzx_player.should be_nil
      emu.recording_frame_count.should eq(40)
      emu.run_frames(30)
      live_state = cpu_state(emu)
      branch = emu.stop_recording.not_nil!

      played = Spectrum::Rzx::RzxFile.load_from_bytes(original)
      branched = Spectrum::Rzx::RzxFile.load_from_bytes(branch)
      branched.frame_count.should eq(70)
      branched.frames[0, 40].should eq(played.frames[0, 40])
      branched.snapshot.should eq(played.snapshot)
      branched.start_tstates.should eq(played.start_tstates)

      replay = play(model, branch, 70)
      # A recorded frame ends where /INT is raised; the live run went on to
      # the frame boundary on a machine that raises it earlier.
      if replay.cpu.tstates < live_state[6]
        replay.run_tstates(live_state[6] - replay.cpu.tstates)
      end
      cpu_state(replay).should eq(live_state)
    end
  end

  it "keeps the intermissions before the take-over frame" do
    emu = play("48k", multiload_rzx, 4)
    emu.take_rzx_control(branch: true)
    emu.run_frames(2)
    branched = Spectrum::Rzx::RzxFile.load_from_bytes(emu.stop_recording.not_nil!)

    branched.frame_count.should eq(6)
    branched.start_tstates.should eq(1234_u32)
    branched.intermissions.size.should eq(1)
    intermission = branched.intermissions[0]
    intermission.frame.should eq(3)
    intermission.start_tstates.should eq(4321_u32)
    intermission.snapshot.bytes.should eq(szx_at(0xA000_u16))
  end

  it "drops an intermission the playback had not reached" do
    emu = play("48k", multiload_rzx, 3)
    emu.take_rzx_control(branch: true)
    emu.run_frames(2)
    branched = Spectrum::Rzx::RzxFile.load_from_bytes(emu.stop_recording.not_nil!)

    branched.frame_count.should eq(5)
    branched.intermissions.should be_empty
  end

  it "drops intermissions when rewind truncates before them" do
    recorder = Spectrum::Rzx::RzxRecorder.new(Bytes[1_u8], "SZX",
      frames: no_input_frames(6, 10),
      intermissions: [Spectrum::Rzx::RzxFile::Intermission.new(3,
        Spectrum::Rzx::RzxFile::Snapshot.new("SZX", Bytes[2_u8]), 0_u32)])
    recorder.truncate(3)
    recording = Spectrum::Rzx::RzxFile.load_from_bytes(recorder.to_rzx_bytes)
    recording.frame_count.should eq(3)
    recording.intermissions.should be_empty
  end
end

describe "RZX writer" do
  it "writes each intermission as a snapshot block and its own input block" do
    rzx = multiload_rzx
    # Header (10) + creator (29), then snapshot, input, snapshot, input.
    pos = 10 + 29
    ids = [] of UInt8
    input_fields = [] of Tuple(UInt32, UInt32)
    while pos < rzx.size
      id = rzx[pos]
      length = IO::ByteFormat::LittleEndian.decode(UInt32, rzx[pos + 1, 4]).to_i32
      ids << id
      if id == 0x80_u8
        nf = IO::ByteFormat::LittleEndian.decode(UInt32, rzx[pos + 5, 4])
        reserved = rzx[pos + 9]
        reserved.should eq(0_u8)
        t0 = IO::ByteFormat::LittleEndian.decode(UInt32, rzx[pos + 10, 4])
        input_fields << {nf, t0}
      end
      pos += length
    end
    pos.should eq(rzx.size)
    rzx[10].should eq(0x10_u8)
    ids.should eq([0x30_u8, 0x80_u8, 0x30_u8, 0x80_u8])
    input_fields.should eq([{3_u32, 1234_u32}, {3_u32, 4321_u32}])
  end

  it "plays the intermission snapshot it wrote" do
    play("48k", multiload_rzx, 2).cpu.pc.should eq(0x8000_u16 + 20)
    play("48k", multiload_rzx, 4).cpu.pc.should eq(0xA000_u16 + 10)
  end

  it "rejects an intermission outside the frames" do
    bad = Spectrum::Rzx::RzxFile::Intermission.new(6,
      Spectrum::Rzx::RzxFile::Snapshot.new("SZX", Bytes[0_u8]), 0_u32)
    expect_raises(ArgumentError, /intermission/) do
      Spectrum::Rzx::RzxFile.write_to_bytes(Bytes[0_u8], "SZX",
        no_input_frames(6, 10), 0_u32, "test", {0_u16, 0_u16}, [bad])
    end
  end
end
