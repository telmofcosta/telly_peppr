require "spec"
require "../src/lha"

# Builds a header level 0 entry followed by its data, as in the layout of
# documentation/file_formats/ay_music/lha.md of the Telly Peppr repository.
private def entry_bytes(method : String, name : String, packed : Bytes, original_size : Int32,
                        crc : UInt16, time : UInt32 = 0_u32) : Bytes
  io = IO::Memory.new
  body = IO::Memory.new
  body.write(method.to_slice)
  body.write_bytes(packed.size.to_u32, IO::ByteFormat::LittleEndian)
  body.write_bytes(original_size.to_u32, IO::ByteFormat::LittleEndian)
  body.write_bytes(time, IO::ByteFormat::LittleEndian)
  body.write_byte(0x20_u8) # attribute
  body.write_byte(0_u8)    # header level
  body.write_byte(name.bytesize.to_u8)
  body.write(name.to_slice)
  body.write_bytes(crc, IO::ByteFormat::LittleEndian)
  header = body.to_slice
  io.write_byte(header.size.to_u8)
  io.write_byte((header.sum(0) & 0xFF).to_u8)
  io.write(header)
  io.write(packed)
  io.to_slice.dup
end

private def stored(name : String, text : String, time : UInt32 = 0_u32) : Bytes
  entry_bytes("-lh0-", name, text.to_slice, text.bytesize, LHA.crc16(text.to_slice), time)
end

# -lh5- streams assembled bit by bit from the description of the method
# (blocks of a command count and three code tables), and what they must decode to.
# a b copy(3, distance 0) a
LH5_ABBBBA = Bytes[0x00, 0x04, 0x28, 0x04, 0x4a, 0x02, 0x26, 0xf9, 0x13, 0x00, 0x5a]
# a b copy(3, distance 1) b
LH5_ABABAB = Bytes[0x00, 0x04, 0x28, 0x04, 0x4a, 0x02, 0x26, 0xf9, 0x13, 0x11, 0x36, 0xe0]
# three literals, every table one symbol
LH5_AAA = Bytes[0x00, 0x03, 0x00, 0x00, 0x04, 0x10, 0x00]
# a b c d copy(3, distance 3)
LH5_ABCDABC = Bytes[0x00, 0x05, 0x30, 0x04, 0x41, 0x40, 0x44, 0xdf, 0xf2, 0x1e, 0x34, 0x8c, 0xbb, 0x90]
# a b c copy(3, distance 2)
LH5_ABCABC = Bytes[0x00, 0x04, 0x30, 0x04, 0x41, 0x40, 0x44, 0xdf, 0xf2, 0x1e, 0x34, 0x8c, 0xb8, 0x00]

describe LHA do
  describe ".crc16" do
    it "gives the CRC-16/ARC check value of 123456789" do
      LHA.crc16("123456789".to_slice).should eq(0xBB3D_u16)
    end

    it "continues over several chunks" do
      part = LHA.crc16("1234".to_slice)
      LHA.crc16("56789".to_slice, part).should eq(0xBB3D_u16)
    end
  end

  describe ".archive?" do
    it "recognises a header" do
      LHA.archive?(stored("a.txt", "hello")).should be_true
    end

    it "rejects other data" do
      LHA.archive?("YM6!LeOnArD! and some more bytes".to_slice).should be_false
      LHA.archive?(Bytes.new(10)).should be_false
    end
  end

  describe ".entries" do
    it "reads the fields of a header level 0 entry" do
      time = ((2001_u32 - 1980) << 25) | (5_u32 << 21) | (27_u32 << 16) | (12_u32 << 11) | (34_u32 << 5) | 28_u32
      entries = LHA.entries(stored("tune.bin", "hello", time))
      entries.size.should eq(1)
      entry = entries.first
      entry.method.should eq("-lh0-")
      entry.name.should eq("tune.bin")
      entry.compressed_size.should eq(5)
      entry.original_size.should eq(5)
      entry.crc16.should eq(LHA.crc16("hello".to_slice))
      entry.time.should eq(Time.utc(2001, 5, 27, 12, 34, 56))
      entry.data_offset.should eq(24 + "tune.bin".bytesize)
    end

    it "reads several entries and stops at the zero byte" do
      archive = stored("a", "first") + stored("b", "second") + Bytes[0]
      LHA.entries(archive).map(&.name).should eq(["a", "b"])
    end

    it "gives no time for a date that does not exist" do
      LHA.entries(stored("a", "x", 0_u32)).first.time.should be_nil
    end

    it "accepts an empty name" do
      LHA.entries(stored("", "x")).first.name.should eq("")
    end

    it "raises FormatError when the header checksum is wrong" do
      archive = stored("a", "x")
      archive[1] = archive[1] &+ 1
      expect_raises(LHA::FormatError, /checksum/) { LHA.entries(archive) }
    end

    it "raises FormatError when the header is cut short" do
      expect_raises(LHA::FormatError) { LHA.entries(stored("a", "x")[0, 15]) }
    end

    it "raises FormatError when the data is cut short" do
      archive = stored("a", "hello")
      expect_raises(LHA::FormatError, /cut short/) { LHA.entries(archive[0, archive.size - 2]) }
    end

    it "raises UnsupportedError for a header level other than 0" do
      archive = stored("a", "x")
      archive[20] = 1_u8
      archive[1] = (archive[2, archive[0].to_i32].sum(0) & 0xFF).to_u8
      expect_raises(LHA::UnsupportedError, /level 1/) { LHA.entries(archive) }
    end
  end

  describe ".extract" do
    it "returns stored data" do
      archive = stored("a", "hello")
      LHA.extract(archive, LHA.entries(archive).first).should eq("hello".to_slice)
    end

    it "checks the CRC-16" do
      archive = stored("a", "hello")
      archive[archive.size - 1] = 'X'.ord.to_u8
      entry = LHA.entries(archive).first
      expect_raises(LHA::DataError, /CRC-16/) { LHA.extract(archive, entry) }
      LHA.extract(archive, entry, verify_crc: false).should eq("hellX".to_slice)
    end

    it "extracts the first entry" do
      archive = stored("a", "first") + stored("b", "second")
      LHA.extract_first(archive).should eq("first".to_slice)
    end

    it "raises FormatError for an archive with no entries" do
      expect_raises(LHA::FormatError) { LHA.extract_first(Bytes[0]) }
    end

    it "raises UnsupportedError for a method it does not implement" do
      archive = entry_bytes("-lh7-", "a", Bytes[1, 2, 3], 3, 0_u16)
      expect_raises(LHA::UnsupportedError, /-lh7-/) { LHA.extract(archive, LHA.entries(archive).first) }
    end

    it "extracts a -lh5- entry" do
      expected = "abbbba".to_slice
      archive = entry_bytes("-lh5-", "a", LH5_ABBBBA, 6, LHA.crc16(expected))
      LHA.extract_first(archive).should eq(expected)
    end
  end

  describe ".decode with -lh5-" do
    it "copies from the history: distance 0 repeats the last byte" do
      LHA.decode("-lh5-", LH5_ABBBBA, 6).should eq("abbbba".to_slice)
    end

    it "copies from the history: distance 1 can overlap its own output" do
      LHA.decode("-lh5-", LH5_ABABAB, 6).should eq("ababab".to_slice)
    end

    it "reads a distance of 2 or more as a 1 and the extra bits that follow" do
      LHA.decode("-lh5-", LH5_ABCDABC, 7).should eq("abcdabc".to_slice) # distance 3: code 2, extra bit 1
      LHA.decode("-lh5-", LH5_ABCABC, 6).should eq("abcabc".to_slice)   # distance 2: code 2, extra bit 0
    end

    it "reads tables of one symbol, which take no bits" do
      LHA.decode("-lh5-", LH5_AAA, 3).should eq("AAA".to_slice)
    end

    it "stops at the original size, even in the middle of a block" do
      LHA.decode("-lh5-", LH5_AAA, 2).should eq("AA".to_slice)
    end

    it "gives the same output with a smaller history window when no copy reaches back that far" do
      LHA::LH5.decode(LH5_ABABAB, 6, 8).should eq("ababab".to_slice)
    end

    it "raises DataError when the stream ends early" do
      expect_raises(LHA::DataError) { LHA.decode("-lh5-", LH5_ABBBBA[0, 6], 6) }
      expect_raises(LHA::DataError) { LHA.decode("-lh5-", LH5_AAA, 4) }
    end

    it "decodes nothing for size 0" do
      LHA.decode("-lh5-", Bytes.empty, 0).should eq(Bytes.empty)
    end
  end

  describe ".decode with -lh0-" do
    it "raises DataError when stored data is short" do
      expect_raises(LHA::DataError) { LHA.decode("-lh0-", Bytes[1, 2], 3) }
    end
  end
end
