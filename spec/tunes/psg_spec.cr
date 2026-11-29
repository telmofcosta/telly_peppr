require "spec"
require "../../src/tunes"

# Builds a PSG file: the 16-byte header of documentation/file_formats/ay_music/psg.md
# (`PSG`, 0x1A, version, player frequency, 10 bytes) followed by *body*.
private def psg_bytes(body : Array(Int32), version : Int32 = 0, rate : Int32 = 0) : Bytes
  header = [0x50, 0x53, 0x47, 0x1A, version, rate] + Array.new(10, 0)
  Bytes.new(header.size + body.size) { |i| (i < 16 ? header[i] : body[i - 16]).to_u8 }
end

private def info(song : Tunes::Song, label : String) : Tunes::InfoItem?
  song.info.find { |item| item.label == label }
end

describe Tunes::Formats::PSG do
  describe "commands" do
    it "puts register writes at the frame they belong to" do
      # R0=0x10 R1=0x02 | frame | R8=0x0F | frame | end of music
      song = Tunes::Formats::PSG.parse(psg_bytes([0, 0x10, 1, 0x02, 0xFF, 8, 0x0F, 0xFF, 0xFD]))
      per_frame = Tunes::Formats::PSG::DEFAULT_CLOCK_HZ // 50
      song.writes.map { |write| {write.time, write.chip, write.reg, write.value} }.should eq([
        {0_i64, 0_u8, 0_u8, 0x10_u8},
        {0_i64, 0_u8, 1_u8, 0x02_u8},
        {per_frame.to_i64, 0_u8, 8_u8, 0x0F_u8},
      ])
      song.length_clocks.should eq(2_i64 * per_frame)
    end

    it "FE n skips n * 4 frames: FE 01 FF equals FF FF FF FF FF" do
      with_skip = Tunes::Formats::PSG.parse(psg_bytes([0, 1, 0xFE, 1, 0xFF, 0, 2, 0xFD]))
      with_ffs = Tunes::Formats::PSG.parse(psg_bytes([0, 1, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0, 2, 0xFD]))
      with_skip.writes.should eq(with_ffs.writes)
      with_skip.length_clocks.should eq(with_ffs.length_clocks)
    end

    it "stops at FD and ignores the bytes after it" do
      song = Tunes::Formats::PSG.parse(psg_bytes([0, 1, 0xFF, 0xFD, 0, 9, 0xFF]))
      song.writes.size.should eq(1)
    end

    it "reads a file without FD to its end" do
      song = Tunes::Formats::PSG.parse(psg_bytes([0, 1, 0xFF, 0, 2, 0xFF]))
      song.writes.size.should eq(2)
      song.length_clocks.should eq(2_i64 * (Tunes::Formats::PSG::DEFAULT_CLOCK_HZ // 50))
    end

    it "counts writes after the last FF as one more frame" do
      song = Tunes::Formats::PSG.parse(psg_bytes([0, 1, 0xFF, 0, 2, 0xFD]))
      song.length_clocks.should eq(2_i64 * (Tunes::Formats::PSG::DEFAULT_CLOCK_HZ // 50))
    end

    it "skips the value of registers above 13 and of 0x10-0xFC bytes" do
      # R14, an MSX device byte 0x20, then a real write
      song = Tunes::Formats::PSG.parse(psg_bytes([14, 0x55, 0x20, 0x66, 8, 0x0F, 0xFD]))
      song.writes.map { |write| {write.reg, write.value} }.should eq([{8_u8, 0x0F_u8}])
    end

    it "ignores a register byte at the end of the file with no value" do
      song = Tunes::Formats::PSG.parse(psg_bytes([8, 0x0F, 0xFF, 9]))
      song.writes.size.should eq(1)
    end
  end

  describe "header" do
    it "rejects a file without PSG and 0x1A" do
      bad = psg_bytes([0xFD])
      bad[3] = 0x00_u8
      expect_raises(Tunes::FormatError) { Tunes::Formats::PSG.parse(bad) }
    end

    it "rejects a file shorter than the 16-byte header" do
      expect_raises(Tunes::FormatError) { Tunes::Formats::PSG.parse(Bytes[0x50, 0x53, 0x47, 0x1A, 0, 0]) }
    end

    it "reads the player frequency from byte 5 for version 10" do
      song = Tunes::Formats::PSG.parse(psg_bytes([0, 1, 0xFF, 0xFD], version: 10, rate: 60))
      song.writes.size.should eq(1)
      # 1773400 / 60 = 29556.67, rounded to the nearest chip clock
      song.length_clocks.should eq(29557)
      item = info(song, "Player frequency").not_nil!
      item.value.should eq("60 Hz")
      item.assumed.should be_false
    end

    it "does not read byte 5 for other versions and says the rate is assumed" do
      song = Tunes::Formats::PSG.parse(psg_bytes([0, 1, 0xFF, 0xFD], version: 0, rate: 60))
      song.length_clocks.should eq(Tunes::Formats::PSG::DEFAULT_CLOCK_HZ // 50)
      item = info(song, "Player frequency").not_nil!
      item.value.should eq("50 Hz")
      item.assumed.should be_true
    end

    it "says the chip clock is assumed, because the file does not store it" do
      song = Tunes::Formats::PSG.parse(psg_bytes([0xFD]))
      song.chip_clock_hz.should eq(Tunes::Formats::PSG::DEFAULT_CLOCK_HZ)
      item = info(song, "Chip clock").not_nil!
      item.assumed.should be_true
    end

    it "reports non-zero header bytes 6-15 as unknown" do
      bytes = psg_bytes([0xFD])
      bytes[10] = 0x07_u8
      info(Tunes::Formats::PSG.parse(bytes), "Header bytes 6-15").not_nil!.value.should contain("unknown")
      info(Tunes::Formats::PSG.parse(psg_bytes([0xFD])), "Header bytes 6-15").should be_nil
    end
  end
end
