require "spec"
require "../../src/spectrum"

private def make_recording(frames : Array(Spectrum::Rzx::RzxFile::Frame)) : Spectrum::Rzx::RzxFile::Recording
  snapshot = Spectrum::Rzx::RzxFile::Snapshot.new("Z80", Bytes.new(4, 0_u8))
  Spectrum::Rzx::RzxFile::Recording.new(
    0_u8, 0x0D_u8, "TestEmu", {1_u16, 0_u16},
    snapshot, frames, 0_u32, [] of Tuple(Int32, Spectrum::Rzx::RzxFile::Snapshot))
end

describe Spectrum::Rzx::RzxPlayer do
  it "returns the IC and IN bytes for each frame in order" do
    frames = [
      Spectrum::Rzx::RzxFile::Frame.new(100_u16, Bytes[0xAA_u8, 0xBB_u8]),
      Spectrum::Rzx::RzxFile::Frame.new(200_u16, Bytes[0xCC_u8]),
    ]
    player = Spectrum::Rzx::RzxPlayer.new(make_recording(frames))

    player.next_ic.should eq(100_u16)
    player.next_in_byte.should eq(0xAA_u8)
    player.next_in_byte.should eq(0xBB_u8)
    player.advance_frame.should be_true

    player.next_ic.should eq(200_u16)
    player.next_in_byte.should eq(0xCC_u8)
    player.advance_frame.should be_false

    player.exhausted?.should be_true
  end

  it "raises IndexError when the CPU asks for more IN bytes than the frame logged" do
    frames = [Spectrum::Rzx::RzxFile::Frame.new(50_u16, Bytes[0xAA_u8])]
    player = Spectrum::Rzx::RzxPlayer.new(make_recording(frames))

    player.next_in_byte.should eq(0xAA_u8)
    expect_raises(IndexError, /desync/) { player.next_in_byte }
  end

  it "raises IndexError when reading past the end of the recording" do
    player = Spectrum::Rzx::RzxPlayer.new(make_recording([] of Spectrum::Rzx::RzxFile::Frame))
    expect_raises(IndexError, /exhausted/) { player.next_ic }
  end
end

describe Spectrum::Rzx::RzxIOShim do
  it "returns recorded bytes on read and delegates writes to the wrapped IO" do
    frames = [Spectrum::Rzx::RzxFile::Frame.new(10_u16, Bytes[0x42_u8, 0x99_u8])]
    player = Spectrum::Rzx::RzxPlayer.new(make_recording(frames))

    seen_writes = [] of Tuple(UInt16, UInt8)
    wrapped = Z80::NullIO.new
    wrapped.on_io_write = ->(port : UInt16, value : UInt8) {
      seen_writes << {port, value}
      nil
    }

    shim = Spectrum::Rzx::RzxIOShim.new(wrapped, player)
    shim.read(0xFE_u16).should eq(0x42_u8)
    shim.read(0xFE_u16).should eq(0x99_u8)

    shim.write(0xFE_u16, 0x07_u8)
    seen_writes.should eq([{0xFE_u16, 0x07_u8}])
  end
end
