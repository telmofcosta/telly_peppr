require "spec"
require "../../src/spectrum"

private def blank_gfx : Bytes
  Bytes.new(Spectrum::Snapshot::GfxFile::FILE_SIZE, 0_u8)
end

describe Spectrum::Snapshot::GfxFile do
  it "rejects a file of the wrong size" do
    expect_raises(ArgumentError, /393216/) do
      Spectrum::Snapshot::GfxFile.new(Bytes.new(100))
    end
  end

  it "reads the group of 8 indices of an address, bit 0 first" do
    data = blank_gfx
    # 0x4001 is the second group: bytes 8..15.
    8.times { |k| data[8 + k] = (0x10 + k).to_u8 }
    gfx = Spectrum::Snapshot::GfxFile.new(data)

    gfx.group(0x4001_u16).to_a.should eq (0x10..0x17).map(&.to_u8).to_a
    gfx.index(0x4001_u16, 0).should eq 0x10_u8
    gfx.index(0x4001_u16, 7).should eq 0x17_u8
  end

  it "addresses the last RAM byte at the end of the file" do
    data = blank_gfx
    data[Spectrum::Snapshot::GfxFile::FILE_SIZE - 1] = 0xAB_u8
    gfx = Spectrum::Snapshot::GfxFile.new(data)

    gfx.index(0xFFFF_u16, 7).should eq 0xAB_u8
  end

  it "reports an address as coloured only when its indices differ" do
    data = blank_gfx
    8.times { |k| data[k] = 0xFF_u8 }
    data[8 + 3] = 0x07_u8
    gfx = Spectrum::Snapshot::GfxFile.new(data)

    gfx.coloured?(0x4000_u16).should be_false
    gfx.coloured?(0x4001_u16).should be_true
  end

  it "rejects addresses below 0x4000 and bit numbers above 7" do
    gfx = Spectrum::Snapshot::GfxFile.new(blank_gfx)

    expect_raises(ArgumentError) { gfx.group(0x3FFF_u16) }
    expect_raises(ArgumentError) { gfx.index(0x4000_u16, 8) }
  end

  it "loads a file from disk" do
    tmp = File.tempfile("gfx_test", ".gfx", &.write(blank_gfx))
    begin
      Spectrum::Snapshot::GfxFile.load(tmp.path).data.size.should eq Spectrum::Snapshot::GfxFile::FILE_SIZE
    ensure
      tmp.delete
    end
  end
end
