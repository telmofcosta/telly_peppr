require "spec"
require "../../src/api"

# The frame a recording starts in, on a machine that has already run. The
# recording embeds a 48K .sna whose program plays a tone on the beeper, so a
# frame that starts at the wrong T-state is heard: the mixer places the beeper
# edges by their distance from the frame start.

private START_TSTATES = 20_000_u32

# One pass takes 864 T-states and 68 opcode fetches.
private PROGRAM = [
  0xEE_u8, 0x10_u8, # 0x8000 loop: XOR 0x10
  0xD3_u8, 0xFE_u8, # 0x8002 OUT (0xFE),A
  0x06_u8, 0x40_u8, # 0x8004 LD B,0x40
  0x10_u8, 0xFE_u8, # 0x8006 wait: DJNZ wait
  0x18_u8, 0xF6_u8, # 0x8008 JR loop
]

# The fetches that bring the first frame from START_TSTATES to the end of the
# frame, and the fetches of a whole frame.
private FIRST_FRAME_IC = 3927_u16
private FRAME_IC       = 5500_u16

private def w16(io : IO, v : UInt16) : Nil
  io.write_bytes(v, IO::ByteFormat::LittleEndian)
end

private def w32(io : IO, v : UInt32) : Nil
  io.write_bytes(v, IO::ByteFormat::LittleEndian)
end

# A 48K .sna that starts PROGRAM with interrupts disabled.
private def program_sna : Bytes
  sna = Bytes.new(Spectrum::Snapshot::SnaFile::SNA_48K_SIZE, 0_u8)
  ram = sna[27, 0xC000]
  PROGRAM.each_with_index { |byte, i| ram[0x8000 - 0x4000 + i] = byte }
  # SP = 0xFF00, where the loader pops PC = 0x8000 from.
  sna[23] = 0x00_u8
  sna[24] = 0xFF_u8
  ram[0xFF00 - 0x4000 + 1] = 0x80_u8
  sna
end

# A recording of `nframes` frames and no IN, starting from `sna` at
# START_TSTATES into a frame.
private def recording(sna : Bytes, nframes : Int32) : Bytes
  body = IO::Memory.new
  body.write(Bytes[0x52, 0x5A, 0x58, 0x21, 0x00, 0x0D])
  w32(body, 0_u32)

  creator = Bytes.new(20, 0_u8)
  "Test".to_slice.copy_to(creator)
  body.write_byte(0x10_u8)
  w32(body, 29_u32)
  body.write(creator)
  w16(body, 1_u16)
  w16(body, 0_u16)

  body.write_byte(0x30_u8)
  w32(body, (17 + sna.size).to_u32)
  w32(body, 0_u32)
  body.write(Bytes[0x53, 0x4E, 0x41, 0x00]) # "SNA"
  w32(body, sna.size.to_u32)
  body.write(sna)

  body.write_byte(0x80_u8)
  w32(body, (18 + nframes * 4).to_u32)
  w32(body, nframes.to_u32)
  body.write_byte(0_u8)
  w32(body, START_TSTATES)
  w32(body, 0_u32)
  nframes.times do |i|
    w16(body, i == 0 ? FIRST_FRAME_IC : FRAME_IC)
    w16(body, 0_u16)
  end
  body.to_slice
end

private def with_recording(nframes : Int32, & : String ->)
  path = File.tempname("rzx_frame_clock", ".rzx")
  File.write(path, recording(program_sna, nframes))
  begin
    yield path
  ensure
    File.delete?(path)
  end
end

# Plays `nframes` frames and returns their sound.
private def play(emu : Api::TellyPeppr, nframes : Int32) : Array(Float32)
  buffer = Slice(Float32).new(2048)
  sound = [] of Float32
  nframes.times do
    emu.run_frame
    sound.concat(buffer[0, emu.generate_audio(buffer)])
  end
  sound
end

private def sign_changes(sound : Array(Float32)) : Int32
  sound.each_cons_pair.count { |a, b| (a < 0) != (b < 0) }
end

describe "Api::TellyPeppr frame start of a recording" do
  it "starts the first frame where the recording's T-state counter says" do
    with_recording(4) do |path|
      emu = Api::TellyPeppr.new("48k")
      emu.run_frames(3)
      emu.load_file(path)
      emu.cpu.tstates.should eq START_TSTATES
      emu.ula_frame_boundary.should eq 0
    end
  end

  it "ends the first frame at the frame boundary" do
    with_recording(4) do |path|
      emu = Api::TellyPeppr.new("48k")
      emu.run_frames(3)
      emu.load_file(path)
      emu.run_frame
      # The last instruction of a frame can run a few T-states past its end.
      (emu.cpu.tstates - emu.ula_frame_boundary).should be_close(0, 30)
    end
  end

  it "sounds the same on a machine that has already run as on a fresh one" do
    with_recording(6) do |path|
      fresh = Api::TellyPeppr.new("48k")
      fresh.load_file(path)
      expected = play(fresh, 5)
      # The program toggles the beeper about 80 times a frame.
      sign_changes(expected).should be > 300

      used = Api::TellyPeppr.new("48k")
      used.run_frames(3)
      used.load_file(path)
      play(used, 5).should eq expected
    end
  end
end
