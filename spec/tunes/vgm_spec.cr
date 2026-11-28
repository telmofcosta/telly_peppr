require "spec"
require "../../src/tunes"
require "./support/builders"

AY_CLOCK = 1_789_772_i64

# Chip clocks at which *samples* of 44100 Hz have passed, rounded to the nearest.
private def clocks(samples : Int, clock : Int64 = AY_CLOCK) : Int64
  (samples.to_i64 * clock + 22050) // 44100
end

private def vgm(*bytes : Int, **options) : Bytes
  TunesSpec.vgm(Bytes.new(bytes.size) { |i| bytes[i].to_u8 }, **options)
end

private def info(song : Tunes::Song, label : String) : Tunes::InfoItem?
  song.info.find { |item| item.label == label }
end

private def triples(song : Tunes::Song) : Array({Int64, UInt8, UInt8, UInt8})
  song.writes.map { |write| {write.time, write.chip, write.reg, write.value} }
end

describe Tunes::Formats::VGM do
  describe "AY8910 writes and waits" do
    it "writes at the time of the samples waited so far" do
      song = Tunes::Formats::VGM.parse(vgm(0xA0, 0x00, 0x10, 0xA0, 0x08, 0x0F, 0x62, 0xA0, 0x08, 0x00, 0x66))
      triples(song).should eq([
        {0_i64, 0_u8, 0_u8, 0x10_u8},
        {0_i64, 0_u8, 8_u8, 0x0F_u8},
        {clocks(735), 0_u8, 8_u8, 0x00_u8},
      ])
      song.chip_clock_hz.should eq(1_789_772)
      song.length_clocks.should eq(clocks(735))
      song.chip_count.should eq(1)
    end

    it "counts every kind of wait" do
      # 0x61: 1000, 0x63: 882, 0x70: 1, 0x7F: 16, 0x80: 0, 0x8F: 15
      song = Tunes::Formats::VGM.parse(vgm(0x61, 0xE8, 0x03, 0x63, 0x70, 0x7F, 0x80, 0x8F, 0xA0, 0x01, 0x02, 0x66))
      triples(song).should eq([{clocks(1000 + 882 + 1 + 16 + 0 + 15), 0_u8, 1_u8, 2_u8}])
    end

    it "does not write registers above 13" do
      song = Tunes::Formats::VGM.parse(vgm(0xA0, 0x0E, 0x01, 0xA0, 0x0F, 0x02, 0xA0, 0x0D, 0x03, 0x66))
      triples(song).map { |write| write[2] }.should eq([13_u8])
    end

    it "stops at the end command, and ignores what follows" do
      song = Tunes::Formats::VGM.parse(vgm(0xA0, 0x00, 0x01, 0x66, 0xA0, 0x00, 0x02))
      song.writes.size.should eq(1)
    end

    it "reads data without an end command to its end" do
      Tunes::Formats::VGM.parse(vgm(0xA0, 0x00, 0x01, 0x62)).length_clocks.should eq(clocks(735))
    end

    it "stops without error when the last command is cut short" do
      song = Tunes::Formats::VGM.parse(vgm(0xA0, 0x00, 0x01, 0xA0, 0x01))
      song.writes.size.should eq(1)
    end
  end

  describe "commands of other chips" do
    it "skips them by their operand size and keeps the AY writes aligned" do
      commands = [
        0x30, 0x01, 0x31, 0x01, 0x3F, 0x01, # one operand: 0x30-0x3F
        0x40, 0x01, 0x02, 0x41, 0x01, 0x02, # two operands
        0x4F, 0x01, 0x50, 0x01,             # one operand
        0x51, 0x01, 0x02, 0x5F, 0x01, 0x02, # two operands
        0xA1, 0x01, 0x02, 0xB0, 0x01, 0x02, 0xBF, 0x01, 0x02,
        0xC0, 0x01, 0x02, 0x03, 0xC9, 0x01, 0x02, 0x03, 0xD0, 0x01, 0x02, 0x03, 0xDF, 0x01, 0x02, 0x03, # three
        0xE0, 0x01, 0x02, 0x03, 0x04, 0xE1, 0x01, 0x02, 0x03, 0x04, 0xFF, 0x01, 0x02, 0x03, 0x04,       # four
        0x90, 1, 2, 3, 4, 0x91, 1, 2, 3, 4, 0x92, 1, 2, 3, 4, 5, 0x93, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10,   # streams
        0x94, 1, 0x95, 1, 2, 3, 4,
        0x68, 0x66, 1, 1, 2, 3, 4, 5, 6, 7, 8, 9, # PCM RAM write: 11 bytes after the command
        0xA0, 0x05, 0x77, 0x66,
      ]
      song = Tunes::Formats::VGM.parse(TunesSpec.vgm(Bytes.new(commands.size) { |i| commands[i].to_u8 }))
      triples(song).should eq([{0_i64, 0_u8, 5_u8, 0x77_u8}])
      info(song, "Stopped early").should be_nil
    end

    it "skips a data block by its size" do
      # type 0, 3 bytes of data that look like an AY write and an end command
      block = [0x67, 0x66, 0x00, 0x03, 0x00, 0x00, 0x00, 0xA0, 0x66, 0xA0]
      commands = block + [0xA0, 0x02, 0x09, 0x66]
      song = Tunes::Formats::VGM.parse(TunesSpec.vgm(Bytes.new(commands.size) { |i| commands[i].to_u8 }))
      triples(song).should eq([{0_i64, 0_u8, 2_u8, 9_u8}])
    end

    it "keeps what it read and says so when it meets a command whose size is unknown" do
      song = Tunes::Formats::VGM.parse(vgm(0xA0, 0x00, 0x01, 0x62, 0x01, 0xA0, 0x00, 0x02, 0x66))
      triples(song).should eq([{0_i64, 0_u8, 0_u8, 1_u8}])
      info(song, "Stopped early").not_nil!.value.should contain("0x01")
      song.length_clocks.should eq(clocks(735))
    end
  end

  describe "two chips" do
    it "plays a second chip when the clock has bit 30 set; bit 7 of the register byte selects it" do
      song = Tunes::Formats::VGM.parse(vgm(0xA0, 0x00, 0x11, 0xA0, 0x80, 0x22, 0xA0, 0x88, 0x33, 0x66,
        ay_clock: 0x40000000_u32 | 1_789_772_u32))
      song.chip_count.should eq(2)
      song.chip_clock_hz.should eq(1_789_772)
      triples(song).should eq([
        {0_i64, 0_u8, 0_u8, 0x11_u8}, {0_i64, 1_u8, 0_u8, 0x22_u8}, {0_i64, 1_u8, 8_u8, 0x33_u8},
      ])
      info(song, "Chips").not_nil!.value.should eq("2")
    end

    it "drops writes for a second chip in a file with one" do
      song = Tunes::Formats::VGM.parse(vgm(0xA0, 0x00, 0x11, 0xA0, 0x80, 0x22, 0x66))
      triples(song).should eq([{0_i64, 0_u8, 0_u8, 0x11_u8}])
    end

    it "accepts an extra header that gives the same clock for the second chip" do
      data = vgm(0xA0, 0x80, 0x22, 0x66, ay_clock: 0x40000000_u32 | 1_789_772_u32, second_clock: 1_789_772_u32)
      Tunes::Formats::VGM.parse(data).chip_count.should eq(2)
    end

    it "refuses a second chip with another clock" do
      data = vgm(0xA0, 0x80, 0x22, 0x66, ay_clock: 0x40000000_u32 | 1_789_772_u32, second_clock: 1_000_000_u32)
      expect_raises(Tunes::FormatError, /second AY8910.*1000000/) { Tunes::Formats::VGM.parse(data) }
    end
  end

  describe "loop" do
    it "turns the loop offset into the time of that point" do
      song = Tunes::Formats::VGM.parse(vgm(0xA0, 0x00, 0x01, 0x62, 0xA0, 0x00, 0x02, 0x62, 0x66, loop_at: 4))
      song.loop_clocks.should eq(clocks(735))
      song.length_clocks.should eq(clocks(1470))
      info(song, "Loop").not_nil!.value.should eq("from sample 735")
    end

    it "has no loop when the offset is zero or points into a command" do
      Tunes::Formats::VGM.parse(vgm(0xA0, 0x00, 0x01, 0x66)).loop_clocks.should be_nil
      Tunes::Formats::VGM.parse(vgm(0xA0, 0x00, 0x01, 0x66, loop_at: 1)).loop_clocks.should be_nil
      info(Tunes::Formats::VGM.parse(vgm(0xA0, 0x00, 0x01, 0x66)), "Loop").not_nil!.value.should eq("none")
    end
  end

  describe "info" do
    it "shows the version, chip, clock, flags and recording rate" do
      song = Tunes::Formats::VGM.parse(vgm(0xA0, 0x00, 0x01, 0x66, version: 0x171_u32, chip_type: 0x10_u8,
        flags: 0x01_u8, rate: 50_u32))
      info(song, "Format").not_nil!.value.should eq("VGM")
      info(song, "Version").not_nil!.value.should eq("1.71")
      info(song, "Chip").not_nil!.value.should eq("YM2149")
      info(song, "Chip clock").not_nil!.value.should eq("1789772 Hz")
      info(song, "AY flags").not_nil!.value.should eq("0x01")
      info(song, "Recording rate").not_nil!.value.should eq("50 Hz")
      song.info.none?(&.assumed).should be_true
    end

    it "names the chip types and flags a value it does not know" do
      names = [0x00, 0x01, 0x02, 0x03, 0x04, 0x10, 0x11, 0x12, 0x13].map do |type|
        info(Tunes::Formats::VGM.parse(vgm(0x66, chip_type: type.to_u8)), "Chip").not_nil!.value
      end
      names.should eq(["AY8910", "AY8912", "AY8913", "AY8930", "AY8914", "YM2149", "YM3439", "YMZ284", "YMZ294"])
      info(Tunes::Formats::VGM.parse(vgm(0x66, chip_type: 0x77_u8)), "Chip").not_nil!.value.should contain("unknown")
    end

    it "leaves the recording rate out when it is 0" do
      info(Tunes::Formats::VGM.parse(vgm(0x66)), "Recording rate").should be_nil
    end

    it "reads the GD3 tag: English text first, with the Japanese after a slash when it differs" do
      tag = ["Track", "トラック", "Game", "Game", "Sega Master System", "", "Composer", "",
             "1989/05/27", "Someone", "Line one\nline two"]
      song = Tunes::Formats::VGM.parse(vgm(0x66, gd3: tag))
      info(song, "Title").not_nil!.value.should eq("Track / トラック")
      info(song, "Game").not_nil!.value.should eq("Game")
      info(song, "System").not_nil!.value.should eq("Sega Master System")
      info(song, "Author").not_nil!.value.should eq("Composer")
      info(song, "Release date").not_nil!.value.should eq("1989/05/27")
      info(song, "Converted by").not_nil!.value.should eq("Someone")
      info(song, "Notes").not_nil!.value.should eq("Line one\nline two")
    end

    it "shows no GD3 lines for a tag with only empty strings, and none for a damaged tag" do
      empty = Tunes::Formats::VGM.parse(vgm(0x66, gd3: Array.new(11, "")))
      {"Title", "Game", "System", "Author", "Release date", "Converted by", "Notes"}.each do |label|
        info(empty, label).should be_nil
      end
      short = Tunes::Formats::VGM.parse(vgm(0x66, gd3: ["only", "three", "strings"]))
      info(short, "Title").should be_nil
    end
  end

  describe "header" do
    it "rejects a file without the Vgm identifier, or shorter than the base header" do
      expect_raises(Tunes::FormatError, /not a VGM/) { Tunes::Formats::VGM.parse(Bytes.new(0x100)) }
      expect_raises(Tunes::FormatError, /not a VGM/) { Tunes::Formats::VGM.parse("Vgm ".to_slice) }
    end

    it "refuses a file with no AY8910 and says why" do
      expect_raises(Tunes::FormatError, /no AY8910/) { Tunes::Formats::VGM.parse(vgm(0x66, ay_clock: 0_u32)) }
    end

    it "has no AY8910 before version 1.51: the data starts at 0x40 and the field is not in the header" do
      expect_raises(Tunes::FormatError, /no AY8910/) { Tunes::Formats::VGM.parse(vgm(0x66, version: 0x100_u32)) }
    end

    it "treats header bytes that the data overlaps as zero" do
      data = TunesSpec.vgm(Bytes[0xA0, 0x00, 0x01, 0x66])
      # Move the start of the data into the header: the field 0x34 says 0x0C, so the data is at 0x40.
      data[0x34] = 0x0C_u8
      data[0x35] = 0_u8
      expect_raises(Tunes::FormatError, /no AY8910/) { Tunes::Formats::VGM.parse(data) }
    end

    it "rejects a data offset outside the file" do
      data = TunesSpec.vgm(Bytes[0x66])
      data[0x34] = 0xFF_u8
      data[0x35] = 0xFF_u8
      expect_raises(Tunes::FormatError, /outside the file/) { Tunes::Formats::VGM.parse(data) }
    end

    it "masks the dual-chip bit out of the clock" do
      song = Tunes::Formats::VGM.parse(vgm(0x66, ay_clock: 0x40000000_u32 | 2_000_000_u32))
      song.chip_clock_hz.should eq(2_000_000)
    end
  end

  describe "gzip (.vgz)" do
    it "reads a gzip-compressed file the same as a plain one" do
      plain = vgm(0xA0, 0x00, 0x01, 0x62, 0x66)
      packed = Tunes::Formats::VGM.parse(TunesSpec.gzip(plain))
      triples(packed).should eq(triples(Tunes::Formats::VGM.parse(plain)))
    end

    it "recognises a gzip header and the Vgm identifier, nothing else" do
      Tunes::Formats::VGM.identifier?(Bytes[0x1F, 0x8B, 0, 0]).should be_true
      Tunes::Formats::VGM.identifier?("Vgm ".to_slice).should be_true
      Tunes::Formats::VGM.identifier?("Vgm".to_slice).should be_false
    end

    it "rejects damaged gzip data" do
      packed = TunesSpec.gzip(vgm(0xA0, 0x00, 0x01, 0x66))
      expect_raises(Tunes::FormatError, /gzip/) { Tunes::Formats::VGM.parse(packed[0, packed.size // 2]) }
    end

    it "rejects data that unpacks to more than the limit" do
      expect_raises(Tunes::FormatError, /larger/) do
        Tunes::Formats::VGM.parse(TunesSpec.gzip(Bytes.new(Tunes::Formats::VGM::MAX_SIZE + 1)))
      end
    end
  end
end
