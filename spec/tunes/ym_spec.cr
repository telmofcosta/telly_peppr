require "spec"
require "../../src/tunes"
require "./support/builders"

# Atari ST values, used for the YM3 formats, which store neither clock nor rate.
ST_CLOCK = 2_000_000
ST_FRAME = ST_CLOCK // 50 # 40000 chip clocks at 50 Hz

# Three frames of 16 register values. Register 13 is 255 (no write) in frames 0 and 2.
private def frames : Array(Array(Int32))
  [
    [0x10, 0x01, 0x20, 0x02, 0x30, 0x03, 0x04, 0x38, 0x0F, 0x0E, 0x0D, 0x05, 0x06, 0xFF, 0xAA, 0xBB],
    [0x11, 0x01, 0x21, 0x02, 0x31, 0x03, 0x04, 0x38, 0x0F, 0x0E, 0x0D, 0x05, 0x06, 0x0A, 0xAA, 0xBB],
    [0x12, 0x01, 0x22, 0x02, 0x32, 0x03, 0x04, 0x38, 0x0F, 0x0E, 0x0D, 0x05, 0x06, 0xFF, 0xAA, 0xBB],
  ]
end

private def frames14 : Array(Array(Int32))
  frames.map(&.first(14))
end

private def info(song : Tunes::Song, label : String) : Tunes::InfoItem?
  song.info.find { |item| item.label == label }
end

private def triples(song : Tunes::Song) : Array({Int64, UInt8, UInt8})
  song.writes.map { |write| {write.time, write.reg, write.value} }
end

describe Tunes::Formats::YM do
  describe "YM3!" do
    it "writes registers 0 to 13 of each frame, all frames of a register being stored together" do
      song = Tunes::Formats::YM.parse(TunesSpec.ym3(frames14))
      song.writes.size.should eq(14 * 3 - 2)
      triples(song).first(13).should eq((0..12).map { |reg| {0_i64, reg.to_u8, frames14[0][reg].to_u8} })
      triples(song).should contain({ST_FRAME.to_i64, 13_u8, 0x0A_u8})
      song.length_clocks.should eq(3_i64 * ST_FRAME)
    end

    it "assumes the Atari ST clock and 50 Hz, and says so" do
      song = Tunes::Formats::YM.parse(TunesSpec.ym3(frames14))
      song.chip_clock_hz.should eq(ST_CLOCK)
      info(song, "Chip clock").not_nil!.assumed.should be_true
      info(song, "Player frequency").not_nil!.assumed.should be_true
      info(song, "Format").not_nil!.value.should eq("YM (YM3!)")
      song.loop_clocks.should be_nil
    end
  end

  describe "YM3b" do
    it "reads the loop frame from the last four bytes, little-endian" do
      song = Tunes::Formats::YM.parse(TunesSpec.ym3(frames14, loop_frame: 2))
      song.loop_clocks.should eq(2_i64 * ST_FRAME)
      song.length_clocks.should eq(3_i64 * ST_FRAME)
      info(song, "Loop frame").not_nil!.value.should eq("2")
    end

    it "does not read the loop frame as big-endian" do
      data = TunesSpec.ym3(frames14, loop_frame: 2)
      data[data.size - 4, 4].copy_from(Bytes[0, 0, 0, 2]) # 2 as big-endian is 0x02000000 little-endian
      Tunes::Formats::YM.parse(data).loop_clocks.should be_nil
    end

    it "keeps the frames before the loop value" do
      Tunes::Formats::YM.parse(TunesSpec.ym3(frames14, loop_frame: 1)).writes.size.should eq(14 * 3 - 2)
    end
  end

  describe "YM5! and YM6!" do
    it "reads interleaved frame data" do
      song = Tunes::Formats::YM.parse(TunesSpec.ym5(frames))
      song.writes.size.should eq(14 * 3 - 2)
      triples(song).first(13).should eq((0..12).map { |reg| {0_i64, reg.to_u8, frames[0][reg].to_u8} })
    end

    it "reads data that is not interleaved the same way" do
      packed = Tunes::Formats::YM.parse(TunesSpec.ym5(frames, interleaved: true))
      plain = Tunes::Formats::YM.parse(TunesSpec.ym5(frames, interleaved: false))
      triples(plain).should eq(triples(packed))
      info(plain, "Interleaved").not_nil!.value.should eq("no")
      info(packed, "Interleaved").not_nil!.value.should eq("yes")
    end

    it "does not write registers 14 and 15" do
      Tunes::Formats::YM.parse(TunesSpec.ym5(frames)).writes.none? { |write| write.reg > 13 }.should be_true
    end

    it "takes the clock, the rate and the loop frame from the header" do
      song = Tunes::Formats::YM.parse(TunesSpec.ym5(frames, clock: 1_000_000, rate: 60, loop_frame: 1))
      song.chip_clock_hz.should eq(1_000_000)
      song.length_clocks.should eq(50_000) # 3 frames of 1000000 / 60
      song.loop_clocks.should eq(16_667)
      song.info.none?(&.assumed).should be_true
    end

    it "has no loop for frame 0 (the default)" do
      Tunes::Formats::YM.parse(TunesSpec.ym5(frames, loop_frame: 0)).loop_clocks.should be_nil
    end

    it "skips additional data and digidrum samples to reach the text" do
      song = Tunes::Formats::YM.parse(TunesSpec.ym5(frames, extra: Bytes[1, 2, 3], drums: [Bytes[9, 9], Bytes[7]]))
      info(song, "Title").not_nil!.value.should eq("Song")
      info(song, "Author").not_nil!.value.should eq("Author")
      info(song, "Comment").not_nil!.value.should eq("Comment")
      info(song, "DigiDrum samples").not_nil!.value.should contain("2")
      triples(song).first.should eq({0_i64, 0_u8, 0x10_u8})
    end

    it "reports attribute bits 3 and up as unknown" do
      song = Tunes::Formats::YM.parse(TunesSpec.ym5(frames, attributes: 0x09))
      info(song, "Attribute bits 3 and up").not_nil!.value.should contain("unknown")
      info(Tunes::Formats::YM.parse(TunesSpec.ym5(frames)), "Attribute bits 3 and up").should be_nil
    end

    it "does not need the End! marker" do
      song = Tunes::Formats::YM.parse(TunesSpec.ym5(frames, end_marker: ""))
      song.writes.size.should eq(14 * 3 - 2)
      Tunes::Formats::YM.parse(TunesSpec.ym5(frames, end_marker: "En")).writes.size.should eq(14 * 3 - 2)
    end

    it "reads missing frame data as 0 and says so" do
      # The last byte of the last register is not in the file.
      song = Tunes::Formats::YM.parse(TunesSpec.ym5(frames, cut: 2, end_marker: ""))
      info(song, "Frame data").not_nil!.value.should contain("2 bytes")
      song.writes.size.should eq(14 * 3 - 2)
    end

    it "does not play the special effects and does not mention them when the file has none" do
      info(Tunes::Formats::YM.parse(TunesSpec.ym5(frames)), "DigiDrum samples").should be_nil
    end

    it "shows text bytes above 127 as ISO-8859-1 characters" do
      author = String.new(Bytes[0x4A, 0x6F, 0xE3, 0x6F]) # "Jo", 0xE3, "o"
      song = Tunes::Formats::YM.parse(TunesSpec.ym5(frames, strings: ["S", author, ""]))
      info(song, "Author").not_nil!.value.should eq("João")
      info(song, "Comment").should be_nil
    end
  end

  describe "LHA archives" do
    it "unpacks an archive of a YM file" do
      raw = TunesSpec.ym5(frames)
      packed = Tunes::Formats::YM.parse(TunesSpec.lzh("song.ym", raw))
      triples(packed).should eq(triples(Tunes::Formats::YM.parse(raw)))
    end

    it "reads an archive with the damaged header of the YM archive" do
      raw = TunesSpec.ym5(frames)
      song = Tunes::Formats::YM.parse(TunesSpec.lzh("WB1.YM", raw, damaged: true))
      triples(song).should eq(triples(Tunes::Formats::YM.parse(raw)))
    end

    it "rejects a damaged-header archive whose data does not match its CRC-16" do
      archive = TunesSpec.lzh("WB1.YM", TunesSpec.ym5(frames), damaged: true)
      archive[archive.size - 6] = archive[archive.size - 6] ^ 0xFF_u8
      expect_raises(Tunes::FormatError, /CRC-16/) { Tunes::Formats::YM.parse(archive) }
    end

    it "rejects an archive that cannot be unpacked" do
      archive = TunesSpec.lzh("a.ym", TunesSpec.ym5(frames))
      expect_raises(Tunes::FormatError, /unpacked/) { Tunes::Formats::YM.parse(archive[0, archive.size - 30]) }
    end
  end

  describe "errors" do
    it "rejects versions it does not play, naming the version" do
      {"YM2!", "YM4!", "MIX1", "YMT1", "YMT2"}.each do |id|
        data = Bytes.new(64)
        data[0, 4].copy_from(id.to_slice)
        expect_raises(Tunes::FormatError, /#{id}/) { Tunes::Formats::YM.parse(data) }
      end
    end

    it "rejects data that is neither a YM file nor an archive" do
      expect_raises(Tunes::FormatError, /not a YM file/) { Tunes::Formats::YM.parse(Bytes.new(60, 7_u8)) }
    end

    it "rejects a YM5 header without the LeOnArD! check string" do
      data = TunesSpec.ym5(frames)
      data[4] = 'X'.ord.to_u8
      expect_raises(Tunes::FormatError, /LeOnArD/) { Tunes::Formats::YM.parse(data) }
    end

    it "rejects a header that is cut short" do
      expect_raises(Tunes::FormatError, /cut short/) { Tunes::Formats::YM.parse(TunesSpec.ym5(frames)[0, 20]) }
    end

    it "rejects a chip clock or a player frequency of 0" do
      expect_raises(Tunes::FormatError) { Tunes::Formats::YM.parse(TunesSpec.ym5(frames, clock: 0)) }
      expect_raises(Tunes::FormatError) { Tunes::Formats::YM.parse(TunesSpec.ym5(frames, rate: 0)) }
    end

    it "rejects text that is not zero-terminated" do
      data = TunesSpec.ym5(frames, strings: ["a", "b", "c"])
      expect_raises(Tunes::FormatError, /zero-terminated/) { Tunes::Formats::YM.parse(data[0, 34 + 5]) }
    end

    it "rejects digidrum samples that are cut short" do
      data = TunesSpec.ym5(frames, drums: [Bytes.new(100)])
      expect_raises(Tunes::FormatError) { Tunes::Formats::YM.parse(data[0, 34 + 2]) }
    end
  end

  describe "identifier?" do
    it "knows the identifiers of every version" do
      {"YM2!", "YM3!", "YM3b", "YM4!", "YM5!", "YM6!", "MIX1", "YMT1", "YMT2"}.each do |id|
        Tunes::Formats::YM.identifier?(id.to_slice).should be_true
      end
      Tunes::Formats::YM.identifier?("YM9!".to_slice).should be_false
      Tunes::Formats::YM.identifier?("YM".to_slice).should be_false
    end
  end
end
