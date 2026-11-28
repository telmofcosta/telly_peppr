require "spec"
require "../../src/tunes"
require "./support/builders"

CHIP_CLOCK = 1_773_400
FRAME      = CHIP_CLOCK // 50 # 35468 chip clocks at 50 Hz

# Three frames of 14 registers. Register 13 is 255 (no write) in frames 0 and 2.
private def frames : Array(Array(Int32))
  [
    [0x10, 0x01, 0x20, 0x02, 0x30, 0x03, 0x04, 0x38, 0x0F, 0x0E, 0x0D, 0x05, 0x06, 0xFF],
    [0x11, 0x01, 0x21, 0x02, 0x31, 0x03, 0x04, 0x38, 0x0F, 0x0E, 0x0D, 0x05, 0x06, 0x0A],
    [0x12, 0x01, 0x22, 0x02, 0x32, 0x03, 0x04, 0x38, 0x0F, 0x0E, 0x0D, 0x05, 0x06, 0xFF],
  ]
end

private def info(song : Tunes::Song, label : String) : Tunes::InfoItem?
  song.info.find { |item| item.label == label }
end

describe Tunes::Formats::VTX do
  describe "register data" do
    it "writes registers 0 to 13 of each frame at the start of that frame" do
      song = Tunes::Formats::VTX.parse(TunesSpec.vtx(frames))
      song.writes.size.should eq(14 * 3 - 2) # register 13 = 255 is not a write
      first = song.writes.select { |write| write.time == 0 }
      first.map { |write| {write.reg, write.value} }.should eq((0..12).map { |reg| {reg.to_u8, frames[0][reg].to_u8} })
      second = song.writes.select { |write| write.time == FRAME }
      second.map { |write| {write.reg, write.value} }.last.should eq({13_u8, 0x0A_u8})
      song.writes.count { |write| write.time == 2 * FRAME }.should eq(13)
    end

    it "uses the chip clock and player frequency of the file" do
      song = Tunes::Formats::VTX.parse(TunesSpec.vtx(frames, clock: 2_000_000, rate: 60))
      song.chip_clock_hz.should eq(2_000_000)
      song.writes.map(&.time).uniq!.should eq([0_i64, 33_333_i64, 66_667_i64]) # 2000000 / 60, rounded
      song.length_clocks.should eq(100_000)
    end

    it "ends the music after the last frame" do
      Tunes::Formats::VTX.parse(TunesSpec.vtx(frames)).length_clocks.should eq(3_i64 * FRAME)
    end

    it "reads whole frames when the size is not a multiple of 14" do
      data = TunesSpec.vtx(frames, size: 14 * 3 + 5, packed: TunesSpec.lh5(Bytes.new(14 * 3 + 5)))
      Tunes::Formats::VTX.parse(data).length_clocks.should eq(3_i64 * FRAME)
    end
  end

  describe "loop" do
    it "turns the loop frame into a time" do
      Tunes::Formats::VTX.parse(TunesSpec.vtx(frames, loop_frame: 1)).loop_clocks.should eq(FRAME.to_i64)
    end

    it "has no loop when the loop frame is outside the music" do
      Tunes::Formats::VTX.parse(TunesSpec.vtx(frames, loop_frame: 3)).loop_clocks.should be_nil
    end

    it "loops to the start for frame 0" do
      Tunes::Formats::VTX.parse(TunesSpec.vtx(frames, loop_frame: 0)).loop_clocks.should eq(0_i64)
    end
  end

  describe "info" do
    it "lists what the header and the text say" do
      song = Tunes::Formats::VTX.parse(TunesSpec.vtx(frames, id: "ym", mode: 2, year: 1994))
      info(song, "Format").not_nil!.value.should eq("VTX")
      info(song, "Header").not_nil!.value.should eq("current form")
      info(song, "Chip").not_nil!.value.should eq("YM")
      info(song, "Stereo layout").not_nil!.value.should eq("ACB")
      info(song, "Chip clock").not_nil!.value.should eq("1773400 Hz")
      info(song, "Player frequency").not_nil!.value.should eq("50 Hz")
      info(song, "Year").not_nil!.value.should eq("1994")
      {"Title" => "Title", "Author" => "Author", "Source program" => "Program", "Editor" => "Editor",
       "Comment" => "Comment"}.each do |label, text|
        info(song, label).not_nil!.value.should eq(text)
      end
      info(song, "Frames").not_nil!.value.should eq("3")
      song.info.none?(&.assumed).should be_true
    end

    it "names the stereo layouts 0 to 6 and flags a larger value" do
      names = (0..6).map do |mode|
        info(Tunes::Formats::VTX.parse(TunesSpec.vtx(frames, mode: mode)), "Stereo layout").not_nil!.value
      end
      names.should eq(["Mono", "ABC", "ACB", "BAC", "BCA", "CAB", "CBA"])
      seven = Tunes::Formats::VTX.parse(TunesSpec.vtx(frames, mode: 7))
      info(seven, "Stereo layout").not_nil!.value.should contain("unknown")
    end

    it "leaves out empty text and a zero year" do
      song = Tunes::Formats::VTX.parse(TunesSpec.vtx(frames, year: 0, strings: ["", "", "", "", ""]))
      {"Title", "Author", "Source program", "Editor", "Comment", "Year"}.each do |label|
        info(song, label).should be_nil
      end
    end

    it "reports mode bits 3 to 7 as unknown" do
      high = Tunes::Formats::VTX.parse(TunesSpec.vtx(frames, mode: 0x09))
      info(high, "Mode bits 3-7").not_nil!.value.should contain("unknown")
      low = Tunes::Formats::VTX.parse(TunesSpec.vtx(frames, mode: 0x01))
      info(low, "Mode bits 3-7").should be_nil
    end

    it "shows text bytes above 127 as ISO-8859-1 characters" do
      title = String.new(Bytes[0x43, 0x61, 0x66, 0xE9]) # "Caf" and the byte 0xE9
      song = Tunes::Formats::VTX.parse(TunesSpec.vtx(frames, strings: [title, "A", "B", "C", "D"]))
      info(song, "Title").not_nil!.value.should eq("Caf\u00E9")
    end
  end

  describe "the old form (upper-case AY or YM)" do
    it "has no year and only a title and an author" do
      data = TunesSpec.vtx(frames, id: "AY", old: true, strings: ["Old title", "Old author"])
      song = Tunes::Formats::VTX.parse(data)
      info(song, "Header").not_nil!.value.should contain("old form")
      info(song, "Chip").not_nil!.value.should eq("AY")
      info(song, "Title").not_nil!.value.should eq("Old title")
      info(song, "Author").not_nil!.value.should eq("Old author")
      info(song, "Year").should be_nil
      info(song, "Source program").should be_nil
      song.writes.size.should eq(14 * 3 - 2)
      song.length_clocks.should eq(3_i64 * FRAME)
    end

    it "reads the YM chip type from an upper-case YM" do
      data = TunesSpec.vtx(frames, id: "YM", old: true, strings: ["t", "a"])
      info(Tunes::Formats::VTX.parse(data), "Chip").not_nil!.value.should eq("YM")
    end
  end

  describe "identifier?" do
    it "accepts ay, ym, AY and YM and nothing else" do
      {"ay", "ym", "AY", "YM"}.each { |id| Tunes::Formats::VTX.identifier?(id.to_slice).should be_true }
      {"Ay", "ab", "PS"}.each { |id| Tunes::Formats::VTX.identifier?(id.to_slice).should be_false }
      Tunes::Formats::VTX.identifier?(Bytes[0x61]).should be_false
    end
  end

  describe "errors" do
    it "rejects a file without a VTX identifier" do
      expect_raises(Tunes::FormatError, /not a VTX file/) { Tunes::Formats::VTX.parse(Bytes.new(40)) }
    end

    it "rejects a header that is cut short" do
      expect_raises(Tunes::FormatError) { Tunes::Formats::VTX.parse(TunesSpec.vtx(frames)[0, 12]) }
      expect_raises(Tunes::FormatError, /cut short/) { Tunes::Formats::VTX.parse(TunesSpec.vtx(frames)[0, 15]) }
    end

    it "rejects a chip clock or a player frequency of 0" do
      expect_raises(Tunes::FormatError, /0/) { Tunes::Formats::VTX.parse(TunesSpec.vtx(frames, clock: 0)) }
      expect_raises(Tunes::FormatError, /0/) { Tunes::Formats::VTX.parse(TunesSpec.vtx(frames, rate: 0)) }
    end

    it "rejects text that is not zero-terminated" do
      data = TunesSpec.vtx(frames, strings: ["a", "b", "c", "d", "e"])[0, 16 + 9]
      expect_raises(Tunes::FormatError, /zero-terminated/) { Tunes::Formats::VTX.parse(data) }
    end

    it "rejects an unpacked size that is too large" do
      data = TunesSpec.vtx(frames)
      data[12] = 0xFF_u8
      data[13] = 0xFF_u8
      data[14] = 0xFF_u8
      data[15] = 0xFF_u8
      expect_raises(Tunes::FormatError, /too large/) { Tunes::Formats::VTX.parse(data) }
    end

    it "rejects register data that cannot be unpacked" do
      data = TunesSpec.vtx(frames)
      expect_raises(Tunes::FormatError, /unpacked/) { Tunes::Formats::VTX.parse(data[0, data.size - 20]) }
    end
  end
end
