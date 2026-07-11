require "spec"
require "../../src/api"

# Forward / backward seek against a synthetic RZX. The recording loops
# the CPU through NOPs (no IN reads), which lets us verify the seek
# bookkeeping without depending on real game code.

private def w16(io : IO, v : UInt16) : Nil
  io.write_byte((v & 0xFF).to_u8)
  io.write_byte((v >> 8).to_u8)
end

private def w32(io : IO, v : UInt32) : Nil
  io.write_byte((v & 0xFF).to_u8)
  io.write_byte(((v >> 8) & 0xFF).to_u8)
  io.write_byte(((v >> 16) & 0xFF).to_u8)
  io.write_byte(((v >> 24) & 0xFF).to_u8)
end

private def tiny_z80(pc : UInt16) : Bytes
  io = IO::Memory.new
  io.write_byte(0x11_u8)                   # A
  io.write_byte(0x22_u8)                   # F
  w16(io, 0_u16); w16(io, 0_u16)           # BC, HL
  w16(io, pc)                              # PC (non-zero -> v1)
  w16(io, 0xC000_u16)                      # SP
  io.write_byte(0_u8); io.write_byte(0_u8) # I, R
  io.write_byte(0x20_u8)                   # byte 12: compressed
  w16(io, 0_u16); w16(io, 0_u16); w16(io, 0_u16); w16(io, 0_u16)
  io.write_byte(0_u8); io.write_byte(0_u8)
  w16(io, 0_u16); w16(io, 0_u16)
  io.write_byte(0_u8); io.write_byte(0_u8)
  io.write_byte(1_u8)
  io.write(Bytes[0x00_u8, 0xED_u8, 0xED_u8, 0x00_u8])
  io.to_slice
end

# Build a recording with `nframes` frames of `ic` fetches and zero
# IN bytes per frame. Plenty of headroom for fast-forwarding without
# tripping desync.
private def build_rzx(nframes : Int32, ic : UInt16) : Bytes
  body = IO::Memory.new
  body.write(Bytes[0x52, 0x5A, 0x58, 0x21])
  body.write_byte(0_u8); body.write_byte(0x0D_u8); w32(body, 0_u32)

  cb = IO::Memory.new
  pad = Bytes.new(20, 0_u8); "Test".to_slice.copy_to(pad); cb.write(pad)
  w16(cb, 1_u16); w16(cb, 0_u16)
  body.write_byte(0x10_u8); w32(body, (5 + cb.size).to_u32); body.write(cb.to_slice)

  z80 = tiny_z80(0x8000_u16)
  sb = IO::Memory.new
  w32(sb, 0_u32)
  ext_pad = Bytes.new(4, 0_u8); "Z80".to_slice.copy_to(ext_pad); sb.write(ext_pad)
  w32(sb, z80.size.to_u32); sb.write(z80)
  body.write_byte(0x30_u8); w32(body, (5 + sb.size).to_u32); body.write(sb.to_slice)

  ib = IO::Memory.new
  w32(ib, nframes.to_u32); ib.write_byte(0_u8); w32(ib, 0_u32); w32(ib, 0_u32)
  nframes.times do
    w16(ib, ic); w16(ib, 0_u16) # ic + zero IN reads
  end
  body.write_byte(0x80_u8); w32(body, (5 + ib.size).to_u32); body.write(ib.to_slice)

  body.to_slice
end

private def have_48k_rom? : Bool
  File.exists?("assets/resources/roms/spectrum/48.rom")
end

private def with_rzx(nframes : Int32, ic : UInt16, & : Api::TellyPeppr, String ->)
  rzx_bytes = build_rzx(nframes, ic)
  tmp = File.tempfile("rzx_seek", ".rzx")
  begin
    File.write(tmp.path, rzx_bytes)
    emu = Api::TellyPeppr.new("48k")
    # Fill memory at PC with NOPs so the CPU loops harmlessly.
    1024.times { |i| emu.cpu.memory.write((0x8000_u16 &+ i).to_u16, 0x00_u8) }
    yield emu, tmp.path
  ensure
    tmp.delete
  end
end

describe "Api::TellyPeppr RZX seek" do
  it "fast-forwards by running frames in a tight loop" do
    pending! "48K ROM not available" unless have_48k_rom?
    with_rzx(nframes: 50, ic: 100_u16) do |emu, path|
      emu.load_file(path)
      emu.seek_rzx_to_frame(30)
      player = emu.rzx_player.not_nil!
      player.frame_index.should eq(30)
      emu.rzx_rewind.not_nil!.size.should be > 0
    end
  end

  it "captures snapshots every RZX_SNAPSHOT_EVERY_N_FRAMES" do
    pending! "48K ROM not available" unless have_48k_rom?
    # Run > 2*N frames so we observe multiple captures.
    n = Api::TellyPeppr::RZX_SNAPSHOT_EVERY_N_FRAMES
    with_rzx(nframes: n * 2 + 10, ic: 80_u16) do |emu, path|
      emu.load_file(path)
      emu.seek_rzx_to_frame(n * 2 + 5)
      buf = emu.rzx_rewind.not_nil!
      # Expect snapshots at 0, N, 2N (3 captures).
      buf.size.should eq(3)
      buf.snapshots.map(&.frame_index).should eq([0, n, n * 2])
    end
  end

  it "rewinds to an earlier frame via the nearest snapshot" do
    pending! "48K ROM not available" unless have_48k_rom?
    n = Api::TellyPeppr::RZX_SNAPSHOT_EVERY_N_FRAMES
    with_rzx(nframes: n * 2 + 20, ic: 80_u16) do |emu, path|
      emu.load_file(path)
      emu.seek_rzx_to_frame(n + 50)
      pc_at_marker = emu.cpu.pc
      tstates_at_marker = emu.cpu.tstates

      emu.seek_rzx_to_frame(n + 200) # advance further
      emu.rzx_player.not_nil!.frame_index.should eq(n + 200)

      emu.seek_rzx_to_frame(n + 50) # backward
      emu.rzx_player.not_nil!.frame_index.should eq(n + 50)
      emu.cpu.pc.should eq(pc_at_marker)
      emu.cpu.tstates.should eq(tstates_at_marker)
    end
  end

  it "rewinds all the way to frame 0" do
    pending! "48K ROM not available" unless have_48k_rom?
    with_rzx(nframes: 600, ic: 80_u16) do |emu, path|
      emu.load_file(path)
      pc0 = emu.cpu.pc
      tstates0 = emu.cpu.tstates
      m1_0 = emu.cpu.m1_fetches

      emu.seek_rzx_to_frame(500)
      emu.seek_rzx_to_frame(0)

      emu.rzx_player.not_nil!.frame_index.should eq(0)
      emu.cpu.pc.should eq(pc0)
      emu.cpu.tstates.should eq(tstates0)
      emu.cpu.m1_fetches.should eq(m1_0)
    end
  end

  it "jumps via the nearest snapshot on a forward seek across played territory" do
    pending! "48K ROM not available" unless have_48k_rom?
    n = Api::TellyPeppr::RZX_SNAPSHOT_EVERY_N_FRAMES
    with_rzx(nframes: n * 4, ic: 80_u16) do |emu, path|
      emu.load_file(path)
      # First pass: play forward across capture points 0..3n.
      emu.seek_rzx_to_frame(n * 3 + 100)
      pc_far = emu.cpu.pc
      tstates_far = emu.cpu.tstates
      m1_far = emu.cpu.m1_fetches

      # Rewind to the very start.
      emu.seek_rzx_to_frame(0)

      # Forward-seek to the same far frame. Should reach an
      # identical CPU state via the snapshot at frame 3n + at most
      # 99 fast-forward frames - no re-execution of 0..3n.
      emu.seek_rzx_to_frame(n * 3 + 100)
      emu.cpu.pc.should eq(pc_far)
      emu.cpu.tstates.should eq(tstates_far)
      emu.cpu.m1_fetches.should eq(m1_far)
      emu.rzx_player.not_nil!.frame_index.should eq(n * 3 + 100)
    end
  end

  it "does not re-capture snapshots when forward-playing after a rewind" do
    pending! "48K ROM not available" unless have_48k_rom?
    n = Api::TellyPeppr::RZX_SNAPSHOT_EVERY_N_FRAMES
    with_rzx(nframes: n * 4, ic: 80_u16) do |emu, path|
      emu.load_file(path)
      # Play forward across capture points 0, n, 2n, 3n.
      emu.seek_rzx_to_frame(n * 3 + 100)
      buf = emu.rzx_rewind.not_nil!
      original_frames = buf.snapshots.map(&.frame_index)
      original_frames.should eq([0, n, n * 2, n * 3])

      # Rewind well before capture point n and replay forward across it.
      emu.seek_rzx_to_frame(n - 10)
      emu.seek_rzx_to_frame(n * 3 + 100)

      # No duplicate appends; frame_index list stays sorted and unchanged.
      buf.snapshots.map(&.frame_index).should eq(original_frames)
    end
  end

  it "raises on out-of-range targets" do
    pending! "48K ROM not available" unless have_48k_rom?
    with_rzx(nframes: 10, ic: 80_u16) do |emu, path|
      emu.load_file(path)
      expect_raises(ArgumentError, /outside/) { emu.seek_rzx_to_frame(-1) }
      expect_raises(ArgumentError, /outside/) { emu.seek_rzx_to_frame(99999) }
    end
  end

  it "start_rzx_seek leaves the seek in flight for the GUI loop to drain" do
    pending! "48K ROM not available" unless have_48k_rom?
    n = Api::TellyPeppr::RZX_SNAPSHOT_EVERY_N_FRAMES
    with_rzx(nframes: n * 4, ic: 80_u16) do |emu, path|
      emu.load_file(path)
      # Far forward target with no usable snapshot ahead of frame 0:
      # the cheap snapshot jump in start_rzx_seek leaves us at frame 0
      # (no snap strictly > 0 yet), so all the work is residual.
      target = n * 3 + 50
      emu.start_rzx_seek(target)
      emu.rzx_seeking?.should be_true
      emu.rzx_seek_target.should eq(target)
      emu.rzx_player.not_nil!.frame_index.should be < target

      # Drain via small ticks; each tick advances by at most the budget.
      ticks = 0
      while emu.rzx_seeking? && ticks < 100
        emu.tick_rzx_seek(200)
        ticks += 1
      end
      emu.rzx_seeking?.should be_false
      emu.rzx_player.not_nil!.frame_index.should eq(target)
    end
  end

  it "retargeting an in-flight seek replaces the destination" do
    pending! "48K ROM not available" unless have_48k_rom?
    n = Api::TellyPeppr::RZX_SNAPSHOT_EVERY_N_FRAMES
    with_rzx(nframes: n * 4, ic: 80_u16) do |emu, path|
      emu.load_file(path)
      emu.start_rzx_seek(n * 3 + 50)
      # Mid-flight: do a few ticks but not enough to finish.
      3.times { emu.tick_rzx_seek(50) }
      mid_frame = emu.rzx_player.not_nil!.frame_index
      mid_frame.should be < n * 3 + 50

      # Retarget to a nearer frame. The new target replaces the old.
      new_target = mid_frame + 25
      emu.start_rzx_seek(new_target)
      emu.rzx_seek_target.should eq(new_target)
      while emu.rzx_seeking?
        emu.tick_rzx_seek(200)
      end
      emu.rzx_player.not_nil!.frame_index.should eq(new_target)
    end
  end

  it "raises when no player is attached" do
    pending! "48K ROM not available" unless have_48k_rom?
    emu = Api::TellyPeppr.new("48k")
    expect_raises(ArgumentError, /no RZX player/) { emu.seek_rzx_to_frame(0) }
  end
end
