require "spec"
require "../../src/api"

private def le32(value : Int32) : Bytes
  Bytes[(value & 0xFF).to_u8, ((value >> 8) & 0xFF).to_u8, ((value >> 16) & 0xFF).to_u8, ((value >> 24) & 0xFF).to_u8]
end

private def le16(value : Int32) : Bytes
  Bytes[(value & 0xFF).to_u8, ((value >> 8) & 0xFF).to_u8]
end

private def block(id : UInt8, payload : Bytes) : Bytes
  io = IO::Memory.new
  io.write_byte(id)
  io.write(le32(5 + payload.size))
  io.write(payload)
  io.to_slice
end

private def snapshot_block(snapshot : Bytes, ext : String = "SZX") : Bytes
  szx = snapshot
  payload = IO::Memory.new
  payload.write(le32(0))
  extension = Bytes.new(4, 0_u8)
  ext.to_slice.copy_to(extension)
  payload.write(extension)
  payload.write(le32(szx.size))
  payload.write(szx)
  block(0x30_u8, payload.to_slice)
end

# An uncompressed input block of frames that each run `ic` fetches and read no input.
private def input_block(frame_count : Int32, ic : Int32, t0 : Int32 = 0) : Bytes
  payload = IO::Memory.new
  payload.write(le32(frame_count))
  payload.write_byte(0_u8)
  payload.write(le32(t0))
  payload.write(le32(0))
  frame_count.times do
    payload.write(le16(ic))
    payload.write(le16(0))
  end
  block(0x80_u8, payload.to_slice)
end

private def szx_at(pc : UInt16) : Bytes
  emu = Api::TellyPeppr.new("48k")
  emu.cpu.pc = pc
  Spectrum::Snapshot::SzxFile.save_to_bytes(emu.cpu, emu.ula, "48k",
    memory48k: emu.cpu.memory.as(Spectrum::Memory::Memory48K))
end

private def play(rzx : Bytes, frames : Int32) : Api::TellyPeppr
  path = File.tempname("telly-rzx", ".rzx")
  File.write(path, rzx)
  begin
    emu = Api::TellyPeppr.new("48k")
    emu.load_file(path)
    emu.run_frames(frames)
    emu
  ensure
    File.delete(path) if File.exists?(path)
  end
end

private def header : Bytes
  Bytes['R'.ord.to_u8, 'Z'.ord.to_u8, 'X'.ord.to_u8, '!'.ord.to_u8, 0_u8, 13_u8, 0_u8, 0_u8, 0_u8, 0_u8]
end

describe "RZX playback" do
  it "loads the snapshot that opens a later input block" do
    rzx = IO::Memory.new
    rzx.write(header)
    rzx.write(snapshot_block(szx_at(0x8000_u16)))
    rzx.write(input_block(2, 10))
    rzx.write(snapshot_block(szx_at(0xA000_u16)))
    rzx.write(input_block(1, 5))

    play(rzx.to_slice, 2).cpu.pc.should eq(0x8000_u16 + 20)
    play(rzx.to_slice, 3).cpu.pc.should eq(0xA000_u16 + 5)
  end

  it "boots from an embedded SNA snapshot" do
    emu = Api::TellyPeppr.new("48k")
    emu.cpu.pc = 0x8000_u16
    emu.cpu.sp = 0xF000_u16
    tmp = File.tempfile("rzx_sna", ".sna") { |_| }
    begin
      Spectrum::Snapshot::SnaFile.save(tmp.path, emu.cpu, emu.cpu.memory.as(Spectrum::Memory::Memory48K), 0_u8)
      rzx = IO::Memory.new
      rzx.write(header)
      rzx.write(snapshot_block(File.read(tmp.path).to_slice, "SNA"))
      rzx.write(input_block(1, 7))

      play(rzx.to_slice, 1).cpu.pc.should eq(0x8000_u16 + 7)
    ensure
      tmp.delete
    end
  end

  it "starts the first frame at the T-state counter of the input block" do
    rzx = IO::Memory.new
    rzx.write(header)
    rzx.write(snapshot_block(szx_at(0x8000_u16)))
    rzx.write(input_block(1, 1, t0: 1234))

    emu = Api::TellyPeppr.new("48k")
    path = File.tempname("telly-rzx", ".rzx")
    File.write(path, rzx.to_slice)
    begin
      emu.load_file(path)
      emu.cpu.tstates.should eq(1234_i64)
    ensure
      File.delete(path) if File.exists?(path)
    end
  end
end
