require "spec"
require "../../src/spectrum"

# Helper: writes a little-endian 16-bit value.
private def write16(buf : Array(UInt8), value : Int32) : Nil
  buf << (value & 0xFF).to_u8
  buf << ((value >> 8) & 0xFF).to_u8
end

# Helper: creates a TAP file with the given raw bytes, loads it, yields the tape.
private def with_tap(raw_bytes : Array(UInt8), &)
  tmp = File.tempfile("test", ".tap") do |file|
    file.write(Bytes.new(raw_bytes.to_unsafe, raw_bytes.size))
  end
  begin
    tape = Spectrum::Tape::TapFile.load(tmp.path)
    yield tape
  ensure
    tmp.delete
  end
end

describe Spectrum::Tape::TapFile do
  describe "header block" do
    it "generates pilot, sync, and data pulses with header pilot count" do
      # A standard 19-byte header: flag=0x00, type=0 (Program), name="Test      "
      block = Array(UInt8).new
      data = Bytes[0x00, 0x00]                                      # flag=header, type=Program
      data = data + "Test      ".to_slice                           # 10-char name
      data = data + Bytes[0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00] # length, param1, param2, checksum padding
      write16(block, data.size)                                     # block length
      data.each { |byte| block << byte }

      with_tap(block) do |tape|
        # 8063 pilot + 2 sync + 19 bytes * 8 bits * 2 pulses + 2 pause = 8063+2+304+2 = 8371
        tape.pulses.size.should eq(8371)
        tape.pulses[0].should eq(2168)   # pilot
        tape.pulses[8063].should eq(667) # sync1
        tape.pulses[8064].should eq(735) # sync2
      end
    end

    it "extracts header name into segment" do
      block = Array(UInt8).new
      data = Array(UInt8).new
      data << 0x00_u8 # flag=header
      data << 0x03_u8 # type=Bytes
      "MyCode    ".each_byte { |byte| data << byte }
      7.times { data << 0x00_u8 } # padding
      write16(block, data.size)
      data.each { |byte| block << byte }

      with_tap(block) do |tape|
        tape.segments.size.should eq(1)
        tape.segments[0].name.should eq("Bytes: MyCode")
      end
    end
  end

  describe "data block" do
    it "uses data pilot count for flag >= 128" do
      block = Array(UInt8).new
      data = Bytes[0xFF, 0xAA] # flag=0xFF (data), one data byte
      write16(block, data.size)
      data.each { |byte| block << byte }

      with_tap(block) do |tape|
        # 3223 pilot + 2 sync + 2 bytes * 8 bits * 2 pulses + 2 pause = 3223+2+32+2 = 3259
        tape.pulses.size.should eq(3259)
        tape.segments[0].name.should eq("Data (2 bytes)")
      end
    end
  end

  describe "multiple blocks" do
    it "loads consecutive blocks with pauses between them" do
      block = Array(UInt8).new

      # Block 1: 1 byte header.
      data1 = Bytes[0x00] # flag=header
      write16(block, data1.size)
      data1.each { |byte| block << byte }

      # Block 2: 1 byte data.
      data2 = Bytes[0xFF] # flag=data
      write16(block, data2.size)
      data2.each { |byte| block << byte }

      with_tap(block) do |tape|
        tape.segments.size.should eq(2)
        # Both blocks have pulses.
        tape.segments[0].pulse_count.should be > 0
        tape.segments[1].pulse_count.should be > 0
        # Second segment starts after the first.
        tape.segments[1].pulse_start.should eq(
          tape.segments[0].pulse_start + tape.segments[0].pulse_count
        )
      end
    end
  end

  describe "zero-length block" do
    it "plays an empty block with the header pilot and carries on with the next one" do
      raw = Array(UInt8).new
      write16(raw, 0)
      write16(raw, 2)
      raw << 0xFF_u8 << 0xFF_u8

      with_tap(raw) do |tape|
        tape.blocks.size.should eq(2)
        tape.blocks[0].data.size.should eq(0)
        tape.blocks[1].data.size.should eq(2)
        # Empty block: header pilot, 2 sync and the 2 pause pulses.
        tape.pulses[0, 8063].all? { |pulse| pulse == 2168 }.should be_true
        tape.segments.size.should eq(2)
      end
    end
  end

  describe "empty file" do
    it "loads an empty TAP file" do
      with_tap([] of UInt8) do |tape|
        tape.pulses.size.should eq(0)
        tape.segments.size.should eq(0)
      end
    end
  end

  describe "real file" do
    it "loads the flower fixture without errors" do
      tape = Spectrum::Tape::TapFile.load("assets/tests/flower/flower.tap")
      tape.pulses.size.should be > 0
      tape.segments.size.should be > 0
    end
  end
end
