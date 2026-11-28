require "spec"
require "../../src/tunes"
require "./support/builders"

private def one_frame : Array(Array(Int32))
  [[0x10, 0x01, 0x20, 0x02, 0x30, 0x03, 0x04, 0x38, 0x0F, 0x0E, 0x0D, 0x05, 0x06, 0xFF, 0, 0]]
end

describe Tunes::Loader do
  it "picks the format from the content: PSG" do
    psg = Bytes.new(17) { |i| i < 4 ? "PSG\x1A".to_slice[i] : 0_u8 }
    psg[16] = 0xFD_u8
    Tunes::Loader.parse(psg).info.first.value.should eq("PSG")
  end

  it "picks the format from the content: YM, raw and in an archive" do
    raw = TunesSpec.ym5(one_frame)
    Tunes::Loader.parse(raw).info.first.value.should eq("YM (YM6!)")
    Tunes::Loader.parse(TunesSpec.lzh("a.ym", raw)).info.first.value.should eq("YM (YM6!)")
    Tunes::Loader.parse(TunesSpec.lzh("a.ym", raw, damaged: true)).info.first.value.should eq("YM (YM6!)")
  end

  it "picks the format from the content: VTX, current and old form" do
    frames = one_frame.map(&.first(14))
    Tunes::Loader.parse(TunesSpec.vtx(frames)).info.first.value.should eq("VTX")
    old = TunesSpec.vtx(frames, id: "AY", old: true, strings: ["a", "b"])
    Tunes::Loader.parse(old).info.first.value.should eq("VTX")
  end

  it "does not take an old VTX file for a YM file: YM and an ascii identifier are told apart by the next bytes" do
    frames = one_frame.map(&.first(14))
    song = Tunes::Loader.parse(TunesSpec.vtx(frames, id: "YM", mode: 1, old: true, strings: ["a", "b"]))
    song.info.first.value.should eq("VTX")
  end

  it "does not look at the file name" do
    raw = TunesSpec.ym5(one_frame)
    Tunes::Loader.parse(raw, "tune.vtx").info.first.value.should eq("YM (YM6!)")
  end

  it "names the file in the error for data it does not know" do
    expect_raises(Tunes::FormatError, /readme.txt: not a supported music file/) do
      Tunes::Loader.parse("just some text, not music".to_slice, "readme.txt")
    end
  end

  it "loads a file from disk" do
    path = File.tempname("telly-tunes", ".ym")
    begin
      File.write(path, TunesSpec.ym5(one_frame))
      Tunes::Loader.load(path).chip_clock_hz.should eq(2_000_000)
    ensure
      File.delete(path) if File.exists?(path)
    end
  end
end
