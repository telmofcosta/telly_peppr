require "spec"
require "../../src/spectrum"

# TZX file signature: "ZXTape!" + 0x1A + version 1.20.
private TZX_HEADER = Bytes[
  0x5A, 0x58, 0x54, 0x61, 0x70, 0x65, 0x21, 0x1A, # "ZXTape!" + EOF
  0x01, 0x14,                                     # version 1.20
]

# Helper: writes a little-endian 16-bit value into a buffer at offset.
private def write16(buf : Array(UInt8), value : Int32) : Nil
  buf << (value & 0xFF).to_u8
  buf << ((value >> 8) & 0xFF).to_u8
end

# Helper: writes a little-endian 24-bit value.
private def write24(buf : Array(UInt8), value : Int32) : Nil
  buf << (value & 0xFF).to_u8
  buf << ((value >> 8) & 0xFF).to_u8
  buf << ((value >> 16) & 0xFF).to_u8
end

# Helper: writes a little-endian 32-bit value.
private def write32(buf : Array(UInt8), value : Int32) : Nil
  buf << (value & 0xFF).to_u8
  buf << ((value >> 8) & 0xFF).to_u8
  buf << ((value >> 16) & 0xFF).to_u8
  buf << ((value >> 24) & 0xFF).to_u8
end

# Helper: creates a TZX file with the given block bytes, writes to a temp
# file, loads it, and yields the resulting tape.
private def with_tzx(block_bytes : Array(UInt8), &)
  data = Array(UInt8).new
  TZX_HEADER.each { |byte| data << byte }
  block_bytes.each { |byte| data << byte }
  tmp = File.tempfile("test", ".tzx") { |file| file.write(Bytes.new(data.to_unsafe, data.size)) }
  begin
    tape = Spectrum::Tape::TzxFile.load(tmp.path)
    yield tape
  ensure
    tmp.delete
  end
end

# Helper: a Generalized Data block (0x19). Each symbol is {flags, [pulse lengths]}, padded with zeros
# to the table's pulse count; *stream* is the data stream bytes as stored.
private def gdb_block(pause : Int32, pilot_defs : Array({Int32, Array(Int32)}), npp : Int32,
                      pilot : Array({Int32, Int32}), data_defs : Array({Int32, Array(Int32)}), npd : Int32,
                      totd : Int32, stream : Array(UInt8), asp : Int32? = nil, asd : Int32? = nil) : Array(UInt8)
  body = Array(UInt8).new
  write16(body, pause)
  write32(body, pilot.size)
  body << npp.to_u8 << (asp || pilot_defs.size).to_u8
  write32(body, totd)
  body << npd.to_u8 << (asd || data_defs.size).to_u8
  table = ->(defs : Array({Int32, Array(Int32)}), width : Int32) do
    defs.each do |(flags, lengths)|
      body << flags.to_u8
      width.times { |i| write16(body, lengths[i]? || 0) }
    end
  end
  unless pilot.empty?
    table.call(pilot_defs, npp)
    pilot.each do |(symbol, repeats)|
      body << symbol.to_u8
      write16(body, repeats)
    end
  end
  table.call(data_defs, npd) if totd > 0
  body.concat(stream)
  block = [0x19_u8]
  write32(block, body.size)
  block.concat(body)
end

# Helper: a Generalized Data block with no pilot/sync and no pause.
private def gdb_data(defs : Array({Int32, Array(Int32)}), npd : Int32, totd : Int32, stream : Array(UInt8),
                     asd : Int32? = nil) : Array(UInt8)
  gdb_block(0, [] of {Int32, Array(Int32)}, 0, [] of {Int32, Int32}, defs, npd, totd, stream, asd: asd)
end

describe Spectrum::Tape::TzxFile do
  describe "header validation" do
    it "raises on file too small" do
      tmp = File.tempfile("test", ".tzx", &.write(Bytes[0, 1]))
      begin
        expect_raises(ArgumentError, /too small/) { Spectrum::Tape::TzxFile.load(tmp.path) }
      ensure
        tmp.delete
      end
    end

    it "raises on invalid signature" do
      bad = Bytes[0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x01, 0x14]
      tmp = File.tempfile("test", ".tzx", &.write(bad))
      begin
        expect_raises(ArgumentError, /signature/) { Spectrum::Tape::TzxFile.load(tmp.path) }
      ensure
        tmp.delete
      end
    end

    it "loads an empty TZX file (header only)" do
      with_tzx([] of UInt8) do |tape|
        tape.pulses.size.should eq(0)
      end
    end
  end

  describe "ID 0x10 - Standard Speed Data Block" do
    it "generates pilot, sync, and data pulses for a header block" do
      block = Array(UInt8).new
      block << 0x10_u8  # block ID
      write16(block, 0) # pause = 0ms (no pause pulses)
      write16(block, 2) # data length = 2 bytes
      block << 0x00_u8  # flag byte < 128 → header (8063 pilot pulses)
      block << 0xFF_u8  # data byte (all 1-bits)

      with_tzx(block) do |tape|
        # 8063 pilot pulses + 2 sync + 2 bytes * 8 bits * 2 pulses/bit = 8063 + 2 + 32 = 8097
        tape.pulses.size.should eq(8097)

        # First pulse should be pilot length (2168).
        tape.pulses[0].should eq(2168)

        # Sync pulses at index 8063, 8064.
        tape.pulses[8063].should eq(667)
        tape.pulses[8064].should eq(735)

        # Flag byte 0x00 → all zero bits → zero pulse length (855).
        tape.pulses[8065].should eq(855)
        tape.pulses[8066].should eq(855)

        # Data byte 0xFF → all one bits → one pulse length (1710).
        tape.pulses[8081].should eq(1710)
        tape.pulses[8082].should eq(1710)
      end
    end

    it "uses 3223 pilot pulses for data blocks (flag >= 128)" do
      block = Array(UInt8).new
      block << 0x10_u8
      write16(block, 0) # no pause
      write16(block, 1) # 1 byte
      block << 0xFF_u8  # flag >= 128 → data block

      with_tzx(block) do |tape|
        # 3223 pilot + 2 sync + 1 byte * 8 bits * 2 = 3223 + 2 + 16 = 3241
        tape.pulses.size.should eq(3241)
      end
    end

    # Regression: a header block whose 10-char filename holds high bytes
    # (ZX charset, not valid UTF-8) must not yield an invalid-encoding detail
    # string - running a regex over it (as the storage panel does) otherwise
    # crashes with a PCRE2 UTF-8 error.
    it "scrubs non-UTF-8 header filenames" do
      block = Array(UInt8).new
      block << 0x10_u8   # block ID
      write16(block, 0)  # no pause
      write16(block, 19) # standard 19-byte header
      block << 0x00_u8   # flag < 128 → header
      block << 0x00_u8   # type 0 → Program
      # 10-char name: "CASTLE" + invalid UTF-8 bytes.
      [0x43, 0x41, 0x53, 0x54, 0x4C, 0x45, 0xFF, 0xFE, 0x80, 0x90].each { |byte| block << byte.to_u8 }
      7.times { block << 0x00_u8 } # params + checksum

      with_tzx(block) do |tape|
        evt = tape.events.find!(&.data_event?)
        evt.detail.valid_encoding?.should be_true
        # The exact operation that crashed the render loop must now be safe.
        evt.detail.sub(/\s*\(\d+ bytes\)\z/, "")
      end
    end
  end

  describe "ID 0x12 - Pure Tone" do
    it "generates repeated pulses" do
      block = Array(UInt8).new
      block << 0x12_u8
      write16(block, 1000) # pulse length
      write16(block, 5)    # 5 pulses

      with_tzx(block) do |tape|
        tape.pulses.size.should eq(5)
        tape.pulses.all? { |pulse| pulse == 1000 }.should be_true
      end
    end
  end

  describe "ID 0x13 - Pulse Sequence" do
    it "generates pulses with individual lengths" do
      block = Array(UInt8).new
      block << 0x13_u8
      block << 3_u8 # 3 pulses
      write16(block, 100)
      write16(block, 200)
      write16(block, 300)

      with_tzx(block) do |tape|
        tape.pulses.should eq([100, 200, 300])
      end
    end
  end

  describe "ID 0x14 - Pure Data Block" do
    it "generates data pulses without pilot or sync" do
      block = Array(UInt8).new
      block << 0x14_u8
      write16(block, 855)  # zero pulse
      write16(block, 1710) # one pulse
      block << 8_u8        # used bits in last byte
      write16(block, 0)    # no pause
      write24(block, 1)    # 1 byte of data
      block << 0xA5_u8     # 10100101 → 4 ones, 4 zeros

      with_tzx(block) do |tape|
        # 8 bits * 2 pulses = 16
        tape.pulses.size.should eq(16)
        # Bit 7 = 1 → one pulse
        tape.pulses[0].should eq(1710)
        tape.pulses[1].should eq(1710)
        # Bit 6 = 0 → zero pulse
        tape.pulses[2].should eq(855)
        tape.pulses[3].should eq(855)
      end
    end
  end

  describe "ID 0x19 - Generalized Data Block" do
    # The spec's own example: a standard ROM header written as a Generalized Data block. It must
    # play exactly like the same 19 bytes in a 0x10 block.
    it "plays the spec's standard header example like a 0x10 block" do
      header = [0x00_u8, 0x00_u8] + "ESCAPE    ".bytes + [0x10_u8, 0x00_u8, 0x0A_u8, 0x00_u8, 0x10_u8, 0x00_u8]
      header << header.reduce(0_u8) { |acc, byte| acc ^ byte }
      gdb = gdb_block(1000, [{0, [2168]}, {0, [667, 735]}], 2, [{0, 8063}, {1, 1}],
        [{0, [855, 855]}, {0, [1710, 1710]}], 2, 152, header)
      gdb.size.should eq(1 + 4 + 59) # the spec's example block length is 59

      standard = [0x10_u8]
      write16(standard, 1000)
      write16(standard, header.size)
      standard.concat(header)

      with_tzx(gdb) do |generalized|
        with_tzx(standard) do |reference|
          generalized.pulses.should eq(reference.pulses)
          generalized.pulse_levels.should eq(reference.pulse_levels)
        end
        generalized.segments.size.should eq(1)
        generalized.segments[0].data_size.should eq(19)
        generalized.events[0].label.should eq("Generalized Data")
      end
    end

    it "reads data symbols most significant bit first, NB bits each" do
      # Four symbols, so NB = 2: 0b00_01_10_11 is symbols 0, 1, 2, 3.
      defs = [{0, [100]}, {0, [200]}, {0, [300]}, {0, [400]}]
      with_tzx(gdb_data(defs, 1, 4, [0b00011011_u8])) do |tape|
        tape.pulses.should eq([100_i64, 200_i64, 300_i64, 400_i64])
        tape.pulse_levels.should eq([true, false, true, false])
      end
    end

    it "ends a symbol at its first zero-length pulse after the first" do
      with_tzx(gdb_data([{0, [500, 600]}, {0, [700]}], 3, 2, [0b01000000_u8])) do |tape|
        tape.pulses.should eq([500_i64, 600_i64, 700_i64])
      end
    end

    it "sets the first pulse's level from the symbol's polarity bits" do
      # Symbols: 0 edge, 1 no edge, 2 force low, 3 force high. Stream: 0, 1, 2, 3, 3.
      defs = [{0, [100]}, {1, [200]}, {2, [300, 310]}, {3, [400]}]
      with_tzx(gdb_data(defs, 2, 5, [0b00011011_u8, 0b11000000_u8])) do |tape|
        tape.pulses.should eq([100_i64, 200_i64, 300_i64, 310_i64, 400_i64, 400_i64])
        # edge → high; no edge → stays high; forced low, then its second pulse toggles to high;
        # forced high; forced high again (no edge).
        tape.pulse_levels.should eq([true, true, false, true, true, true])
      end
    end

    it "plays a pilot made of (symbol, repeats) pairs" do
      block = gdb_block(0, [{0, [1000]}, {0, [300, 400]}], 2, [{0, 3}, {1, 1}], [{0, [50]}], 1, 0, [] of UInt8)
      with_tzx(block) do |tape|
        tape.pulses.should eq([1000_i64, 1000_i64, 1000_i64, 300_i64, 400_i64])
      end
    end

    it "uses no stream bytes for a one-symbol data table" do
      with_tzx(gdb_data([{0, [123]}], 1, 3, [] of UInt8)) do |tape|
        tape.pulses.should eq([123_i64, 123_i64, 123_i64])
      end
    end

    it "reads a table size of 0 as 256 symbols, 8 bits each" do
      defs = Array({Int32, Array(Int32)}).new(256) { |i| {0, [1000 + i]} }
      with_tzx(gdb_data(defs, 1, 2, [0xFF_u8, 0x02_u8], asd: 0)) do |tape|
        tape.pulses.should eq([1255_i64, 1002_i64])
      end
    end

    it "ends the tape at a block whose length does not match its fields, keeping earlier blocks" do
      tone = [0x12_u8]
      write16(tone, 700)
      write16(tone, 1)
      bad = gdb_data([{0, [100]}, {0, [200]}], 1, 8, [0xAA_u8])
      bad << 0x00_u8 # one byte too many for the fields
      bad[1] = (bad[1] + 1).to_u8
      with_tzx(tone + bad + tone) do |tape|
        tape.pulses.should eq([700_i64])
      end
    end

    it "ends the tape at a data symbol outside its table, adding none of the block's pulses" do
      # Three symbols, NB = 2, so the stream can name symbol 3, which does not exist.
      defs = [{0, [100]}, {0, [200]}, {0, [300]}]
      with_tzx(gdb_data(defs, 1, 4, [0b00011011_u8])) do |tape|
        tape.pulses.should be_empty
      end
    end
  end

  describe "ID 0x20 - Pause" do
    it "generates pause pulses" do
      block = Array(UInt8).new
      block << 0x20_u8
      write16(block, 100) # 100ms pause

      with_tzx(block) do |tape|
        # Pause generates a 1ms edge pulse + remaining silence pulse.
        tape.pulses.size.should eq(2)
        tape.pulses[0].should eq(3500) # 1ms at 3.5MHz
        total = tape.pulses.sum
        total.should eq(350000) # 100ms * 3500 T-states/ms
      end
    end

    # Regression: TZX spec requires the EAR signal to be LOW for the entire
    # pause duration. Speedlock-class loaders fail when the bulk of a pause
    # is held HIGH due to naive pulse alternation.
    it "holds the line LOW for the bulk of the pause" do
      # A standard data block followed by a 100ms pause.
      block = Array(UInt8).new
      block << 0x10_u8    # standard speed data block
      write16(block, 100) # 100ms pause
      write16(block, 1)   # 1 byte of data
      block << 0xFF_u8    # data byte (flag=0xFF → data block)

      with_tzx(block) do |tape|
        # Last two pulse_levels entries are the pause's 1ms edge and remainder.
        last_two = tape.pulse_levels.last(2)
        last_two[1].should be_false # remainder must be LOW
        # The remainder pulse is the long one (~99ms).
        tape.pulses.last.should be > tape.pulses[-2]
      end
    end
  end

  describe "metadata blocks" do
    it "skips Group Start (0x21), Group End (0x22), Text Description (0x30)" do
      block = Array(UInt8).new

      # Group Start with 4-char name.
      block << 0x21_u8
      block << 4_u8
      "Test".each_byte { |byte| block << byte }

      # Group End (no body).
      block << 0x22_u8

      # Text Description with 5-char text.
      block << 0x30_u8
      block << 5_u8
      "Hello".each_byte { |byte| block << byte }

      with_tzx(block) do |tape|
        tape.pulses.size.should eq(0) # all metadata, no pulses
      end
    end
  end

  describe "ID 0x24/0x25 - Loop" do
    it "repeats blocks inside a loop" do
      block = Array(UInt8).new

      # Loop Start: repeat 3 times.
      block << 0x24_u8
      write16(block, 3)

      # Pure Tone: 2 pulses of 500 T-states.
      block << 0x12_u8
      write16(block, 500)
      write16(block, 2)

      # Loop End.
      block << 0x25_u8

      with_tzx(block) do |tape|
        # 3 iterations * 2 pulses = 6 pulses.
        tape.pulses.size.should eq(6)
        tape.pulses.all? { |pulse| pulse == 500 }.should be_true
      end
    end
  end

  describe "unknown blocks" do
    it "skips unknown blocks with ID >= 0x20 using General Extension Rule" do
      block = Array(UInt8).new
      block << 0x50_u8  # unknown block ID >= 0x20
      write32(block, 3) # block length = 3 bytes
      block << 0xAA_u8  # 3 bytes of body
      block << 0xBB_u8
      block << 0xCC_u8

      with_tzx(block) do |tape|
        tape.pulses.size.should eq(0) # skipped, no pulses
      end
    end
  end

  describe "block framing and flow" do
    # Block builders: a Pure Tone of one pulse, and a general 4-byte-length block.
    tone = ->(length : Int32) do
      block = [0x12_u8]
      write16(block, length)
      write16(block, 1)
      block
    end

    it "frames Jump, Call, Return, Select, Emulation Info and Snapshot by their own fields" do
      block = Array(UInt8).new
      block << 0x34_u8
      8.times { block << 0_u8 }
      block << 0x40_u8 # Snapshot: type byte, 3-byte length, data
      block << 0_u8
      write24(block, 2)
      block << 0xAA_u8 << 0xBB_u8
      block << 0x28_u8 # Select: 2-byte length, count, then entries
      write16(block, 4)
      block << 1_u8
      write16(block, 0)
      block << 0_u8
      block.concat(tone.call(700))

      with_tzx(block) do |tape|
        tape.pulses.should eq([700_i64])
      end
    end

    it "frames the blocks with a 4-byte length that are not played" do
      block = Array(UInt8).new
      {0x16_u8, 0x17_u8, 0x18_u8}.each do |id|
        block << id
        write32(block, 2)
        block << 0xAA_u8 << 0xBB_u8
      end
      block.concat(tone.call(710))

      with_tzx(block) do |tape|
        tape.pulses.should eq([710_i64])
        tape.events.count(&.kind.unsupported?).should eq(3)
      end
    end

    it "follows a Jump over the blocks it skips" do
      block = Array(UInt8).new
      block << 0x23_u8
      write16(block, 3)
      block.concat(tone.call(100)) # skipped
      block.concat(tone.call(200)) # skipped
      block.concat(tone.call(300))

      with_tzx(block) do |tape|
        tape.pulses.should eq([300_i64])
      end
    end

    it "follows a backward Jump and stops after the blocks it may play" do
      block = Array(UInt8).new
      block << 0x23_u8
      write16(block, 0) # Jump 0 never ends: the tape stops here
      block.concat(tone.call(100))

      with_tzx(block) do |tape|
        tape.pulses.size.should eq(0)
      end
    end

    it "plays a Call Sequence and returns to the block after the call" do
      block = Array(UInt8).new
      block << 0x26_u8 # Call, one sequence, 3 blocks on
      write16(block, 1)
      write16(block, 3)
      block.concat(tone.call(100)) # played after the sequence returns
      block << 0x23_u8             # then jump past the sequence
      write16(block, 3)
      block.concat(tone.call(200)) # the called sequence
      block << 0x27_u8             # Return
      block.concat(tone.call(300))

      with_tzx(block) do |tape|
        tape.pulses.should eq([200_i64, 100_i64, 300_i64])
      end
    end

    it "plays on with the next block after a Select" do
      block = Array(UInt8).new
      block << 0x28_u8
      write16(block, 9)
      block << 2_u8
      write16(block, 0)
      block << 1_u8 << 'A'.ord.to_u8
      write16(block, 1)
      block << 1_u8 << 'B'.ord.to_u8
      block.concat(tone.call(400))

      with_tzx(block) do |tape|
        tape.pulses.should eq([400_i64])
      end
    end

    it "plays an empty Standard Speed block with the header pilot and goes on" do
      block = [0x10_u8]
      write16(block, 0)
      write16(block, 0)
      block.concat(tone.call(500))

      with_tzx(block) do |tape|
        tape.pulses.size.should eq(8063 + 2 + 1)
        tape.pulses.last.should eq(500_i64)
      end
    end

    it "reads used bits of 0 as no bits in the last byte and values above 8 as 8" do
      {0 => 0, 9 => 16, 8 => 16}.each do |used_bits, expected_pulses|
        block = [0x14_u8]
        write16(block, 800)
        write16(block, 1600)
        block << used_bits.to_u8
        write16(block, 0)
        write24(block, 1)
        block << 0xFF_u8

        with_tzx(block) do |tape|
          tape.pulses.size.should eq(expected_pulses)
        end
      end
    end

    it "gives a Direct Recording run the level of its samples" do
      block = [0x15_u8]
      write16(block, 100)
      write16(block, 0)
      block << 8_u8
      write24(block, 1)
      block << 0b0011_1100_u8

      with_tzx(block) do |tape|
        tape.pulses.should eq([200_i64, 400_i64, 200_i64])
        tape.pulse_levels.should eq([false, true, false])
      end
    end

    it "walks the Archive Info strings, not its length field" do
      block = [0x32_u8]
      write16(block, 0x7FFF) # wrong length
      block << 1_u8
      block << 0x00_u8 << 2_u8 << 'H'.ord.to_u8 << 'i'.ord.to_u8
      block.concat(tone.call(600))

      with_tzx(block) do |tape|
        tape.pulses.should eq([600_i64])
        tape.events.any?(&.kind.archive_info?).should be_true
      end
    end

    it "stops at a block length that does not fit instead of moving backwards" do
      block = tone.call(100)
      block << 0x50_u8
      write32(block, -1)
      block.concat(tone.call(200))

      with_tzx(block) do |tape|
        tape.pulses.should eq([100_i64])
      end
    end
  end

  describe "real file" do
    it "loads the flower fixture without errors" do
      tape = Spectrum::Tape::TzxFile.load("assets/tests/flower/flower.tzx")
      tape.pulses.size.should be > 0
      tape.segments.size.should be > 0
    end

    # The TZX spec requires the pulse level at the end of any pause block to be LOW. SpeedLock-style
    # loaders probe EAR during/after long inter-block pauses; the wrong polarity breaks pilot
    # detection (a regression we hit before). The fixture has two blocks separated by 2000 ms pauses
    # (well above the 1 s threshold) so the parser's "remaining pause as LOW" path gets exercised.
    it "holds long pauses LOW" do
      tape = Spectrum::Tape::TzxFile.load("assets/tests/synthetic/long_pause_polarity.tzx")

      long_pauses = [] of Int32
      tape.pulses.each_with_index do |duration, i|
        long_pauses << i if duration >= 3_500_000_i64
      end

      long_pauses.size.should be > 0
      long_pauses.each do |i|
        tape.pulse_levels[i].should be_false
      end
    end
  end
end
