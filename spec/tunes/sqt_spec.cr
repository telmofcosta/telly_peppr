require "spec"
require "../../src/tunes"
require "../../src/tunes/formats/sqt"

# An SQT module laid out as documentation/file_formats/ay_music/sqt.md says, loaded at *base*: the 12-byte header, the
# sample, ornament and pattern tables (slots from 1), the samples (98 bytes), the ornaments (34 bytes), the
# patterns (line count first), the positions (7 bytes each), the 0 that ends them and 6 bytes of padding.
# A sample is its loop start, loop length and up to 32 lines of {b0, b1, b2}; missing lines are 0. An ornament
# is its loop start, loop length and up to 32 note offsets.
private def sqt_module(patterns : Array(Array(Int32)), positions : Array(Array(Int32)),
                       samples : Array(Array(Int32)) = [default_sample],
                       ornaments : Array(Array(Int32)) = [] of Array(Int32),
                       loop_index : Int32 = 0, base : Int32 = 0xC000) : Bytes
  table_end = 12 + samples.size * 2 + ornaments.size * 2 + patterns.size * 2
  samples_at = table_end
  ornaments_at = samples_at + samples.size * 0x62
  patterns_at = ornaments_at + ornaments.size * 0x22
  body = [] of Int32
  pattern_at = [] of Int32
  patterns.each do |pattern|
    pattern_at << patterns_at + body.size
    body.concat(pattern)
  end
  positions_at = patterns_at + body.size
  image = Array(Int32).new(positions_at + positions.size * 7 + 7, 0)
  word = ->(at : Int32, value : Int32) { image[at] = value & 0xFF; image[at + 1] = (value >> 8) & 0xFF }
  word.call(0, image.size)
  word.call(2, base + 10)
  word.call(4, base + 10 + samples.size * 2)
  word.call(6, base + 10 + samples.size * 2 + ornaments.size * 2)
  word.call(8, base + positions_at)
  word.call(10, base + positions_at + loop_index * 7)
  samples.each_with_index do |sample, i|
    word.call(12 + i * 2, base + samples_at + i * 0x62)
    sample.each_with_index { |byte, j| image[samples_at + i * 0x62 + j] = byte }
  end
  ornaments.each_with_index do |ornament, i|
    word.call(12 + samples.size * 2 + i * 2, base + ornaments_at + i * 0x22)
    ornament.each_with_index { |byte, j| image[ornaments_at + i * 0x22 + j] = byte }
  end
  pattern_at.each_with_index do |address, i|
    word.call(12 + samples.size * 2 + ornaments.size * 2 + i * 2, base + address)
  end
  body.each_with_index { |byte, i| image[patterns_at + i] = byte }
  positions.flatten.each_with_index { |byte, i| image[positions_at + i] = byte }
  Bytes.new(image.size) { |i| image[i].to_u8 }
end

# Sample 1 of most tests: every line amplitude 15, tone on, no noise, no offset; it loops on its last line.
private def default_sample : Array(Int32)
  [31, 1] + [0x0F, 0x40, 0x00] * 32
end

# A pattern of *lines* lines whose first line is *bytes* and whose other lines are skipped with 0xA0 + n.
private def pattern(lines : Int32, bytes : Array(Int32)) : Array(Int32)
  rest = lines - 1
  skips = [] of Int32
  while rest > 0
    count = {rest - 1, 15}.min
    skips << (0xA0 | count)
    rest -= count + 1
  end
  [lines] + bytes + skips
end

# The rest pattern (0x6F, channel off) of *lines* lines.
private def rest(lines : Int32) : Array(Int32)
  pattern(lines, [0x6F])
end

# A position: pattern numbers and volume/transposition bytes of channels C, B and A, then the delay.
private def position(c : Int32, b : Int32 = 2, a : Int32 = 2, delay : Int32 = 1, c_mix : Int32 = 0) : Array(Int32)
  [c, c_mix, b, 0, a, 0, delay]
end

# Channel C plays *bytes* for *lines* lines; B and A rest.
private def c_module(bytes : Array(Int32), lines : Int32 = 2, delay : Int32 = 1, c_mix : Int32 = 0, flag : Int32 = 0,
                     samples : Array(Array(Int32)) = [default_sample],
                     ornaments : Array(Array(Int32)) = [] of Array(Int32)) : Bytes
  sqt_module([pattern(lines, bytes), rest(lines)], [position(1 | flag, delay: delay, c_mix: c_mix)],
    samples, ornaments)
end

private def frame_clocks(frames : Int) : Int64
  Tunes::Formats::SQT.frame_time(frames.to_i64)
end

private def at_frame(song : Tunes::Song, frame : Int, chip : Int32 = 0) : Array({Int32, Int32})
  time = frame_clocks(frame)
  found = song.writes.select { |write| write.time == time && write.chip == chip }
  found.map { |write| {write.reg.to_i32, write.value.to_i32} }
end

private def register(song : Tunes::Song, frame : Int, reg : Int32) : Int32?
  at_frame(song, frame).find { |number, _| number == reg }.try(&.last)
end

private def trailer(first : Bytes, second : Bytes, type : String = "SQT!") : Bytes
  tail = type.bytes + [first.size & 0xFF, first.size >> 8] + type.bytes + [second.size & 0xFF, second.size >> 8] +
         "02TS".bytes
  io = IO::Memory.new
  io.write(first)
  io.write(second)
  io.write(Bytes.new(tail.size) { |i| tail[i].to_u8 })
  io.to_slice
end

private def parse(bytes : Bytes) : Tunes::Song
  Tunes::Formats::SQT.parse(bytes)
end

describe Tunes::Formats::SQT do
  describe "the note table" do
    it "has the 96 periods of the player" do
      table = Tunes::Formats::SQT::NOTE_TABLE
      table.size.should eq(96)
      table.first(12).should eq([0xD5D, 0xC9C, 0xBE7, 0xB3C, 0xA9B, 0xA02, 0x973, 0x8EB, 0x86B, 0x7F2, 0x780, 0x714])
      table[12].should eq(0x6AE)
      table[48].should eq(0x0D6)
      table.last(4).should eq([0x011, 0x010, 0x00F, 0x00E])
    end
  end

  describe "playing a note" do
    it "writes the period, the mixer and the amplitude of channel C, and nothing the chip already has" do
      song = parse(c_module([0x00, 0x82]))
      # Note 0 is 0x0D5D. Only the tone of C is on in the mixer; B and A are off (0x6F), so both their bits
      # are set. The amplitude is 15 minus volume 0.
      at_frame(song, 0).should eq([{4, 0x5D}, {5, 0x0D}, {7, 0x3B}, {10, 15}])
      at_frame(song, 1).should be_empty
      song.chip_count.should eq(1)
      song.chip_clock_hz.should eq(1_773_400)
    end

    it "lasts the line count of channel C's pattern times the delay of the position" do
      parse(c_module([0x00, 0x82])).length_clocks.should eq(frame_clocks(2))
      parse(c_module([0x00, 0x82], lines: 5, delay: 3)).length_clocks.should eq(frame_clocks(15))
    end

    it "does not write anything at or after the end of the music" do
      song = parse(c_module([0x00, 0x82], lines: 3))
      song.writes.all? { |write| write.time < song.length_clocks }.should be_true
    end

    it "takes the volume (subtracted from the amplitude) and the transposition from the position" do
      # Volume 3, transposition 1: note 1 (0x0C9C) at amplitude 12.
      song = parse(c_module([0x00, 0x82], c_mix: 0x13))
      at_frame(song, 0).should eq([{4, 0x9C}, {5, 0x0C}, {7, 0x3B}, {10, 12}])
      # A high nibble of 9 and above transposes down: 0xA is -2, so note 5 plays as note 3 (0x0B3C).
      song = parse(c_module([0x05, 0x82], c_mix: 0xA0))
      at_frame(song, 0).first(2).should eq([{4, 0x3C}, {5, 0x0B}])
    end

    it "adds or subtracts the tone offset of the sample line" do
      plus = [31, 1, 0x0F, 0x51, 0x10] + [0] * 93
      minus = [31, 1, 0x0F, 0x41, 0x10] + [0] * 93
      at_frame(parse(c_module([0x00, 0x82], samples: [plus])), 0).first(2).should eq([{4, 0x6D}, {5, 0x0E}])
      at_frame(parse(c_module([0x00, 0x82], samples: [minus])), 0).first(2).should eq([{4, 0x4D}, {5, 0x0C}])
    end

    it "plays the noise of the sample line, plus one with bit 7 of the second byte" do
      noisy = [31, 1] + [0x5F, 0xA0, 0x00] * 32
      song = parse(c_module([0x00, 0x82], samples: [noisy]))
      # Noise (0x50 >> 3) + 1 = 11; C has noise on and tone off.
      at_frame(song, 0).should eq([{4, 0x5D}, {5, 0x0D}, {6, 11}, {7, 0x1F}, {10, 15}])
    end
  end

  describe "samples" do
    it "plays one line per interrupt for 32 interrupts, then the loop" do
      lines = [0x0F, 0x40, 0x00] * 32
      lines[2 * 3] = 0x09  # line 2: amplitude 9
      lines[31 * 3] = 0x07 # line 31: amplitude 7
      sample = [2, 1] + lines
      song = parse(c_module([0x00, 0x82], lines: 36, samples: [sample]))
      [0, 1, 2, 3, 31, 32, 33].map { |frame| register(song, frame, 10) }.should eq([15, nil, 9, 15, 7, 9, nil])
    end

    it "switches the channel off after the last line when the loop start is 32" do
      sample = [32, 1] + [0x0F, 0x40, 0x00] * 32
      song = parse(c_module([0x00, 0x82], lines: 34, samples: [sample]))
      register(song, 31, 10).should be_nil
      at_frame(song, 32).should eq([{7, 0x3F}, {10, 0}])
    end
  end

  describe "ornaments" do
    it "adds the ornament line to the note, one line per interrupt" do
      ornament = [0, 2, 0, 12]
      # 0xC2: sample 1 and an ornament byte follows; 0x10: ornament 1, no command.
      song = parse(c_module([0x00, 0xC2, 0x10], lines: 4, ornaments: [ornament]))
      [0, 1].map { |frame| at_frame(song, frame).select { |number, _| number == 4 || number == 5 } }
        .should eq([[{4, 0x5D}, {5, 0x0D}], [{4, 0xAE}, {5, 0x06}]])
    end
  end

  describe "commands" do
    it "sets the envelope shape (command - 1) and period low byte, and the amplitude 16 for a line of amplitude 0" do
      quiet = [31, 1] + [0x00, 0x40, 0x00] * 32
      song = parse(c_module([0x00, 0xC2, 0x09, 0x34], samples: [quiet]))
      at_frame(song, 0).should eq([{4, 0x5D}, {5, 0x0D}, {7, 0x3B}, {10, 16}, {11, 0x34}, {13, 8}])
    end

    it "changes the delay with command 5 only when bit 7 of the position's pattern byte is set" do
      parse(c_module([0x00, 0xC2, 0x05, 3], flag: 0x80)).length_clocks.should eq(frame_clocks(6))
      parse(c_module([0x00, 0xC2, 0x05, 3])).length_clocks.should eq(frame_clocks(2))
    end

    it "takes a delay of 0 in command 5 as 32" do
      parse(c_module([0x00, 0xC2, 0x05, 0], flag: 0x80)).length_clocks.should eq(frame_clocks(64))
    end

    it "sets the volume with command 1 only when bit 7 of the position's pattern byte is set" do
      register(parse(c_module([0x00, 0xC2, 0x01, 5], flag: 0x80)), 0, 10).should eq(10)
      register(parse(c_module([0x00, 0xC2, 0x01, 5])), 0, 10).should eq(15)
    end

    it "slides the tone by the step of command 8 from the next interrupt" do
      song = parse(c_module([0x00, 0xC2, 0x08, 0x10], lines: 3))
      [0, 1, 2].map { |frame| register(song, frame, 4) }.should eq([0x5D, 0x6D, 0x7D])
    end

    it "slides the tone down with command 7" do
      song = parse(c_module([0x00, 0xC2, 0x07, 0x10], lines: 3))
      [0, 1, 2].map { |frame| register(song, frame, 4) }.should eq([0x5D, 0x4D, 0x3D])
    end
  end

  describe "pattern lines" do
    it "plays the last note again on each line skipped by 0xB0 + n" do
      # Sample line 0 has amplitude 15 and line 1 amplitude 14: each new start writes 15 again.
      sample = [31, 1, 0x0F, 0x40, 0x00, 0x0E, 0x40, 0x00] + [0x0F, 0x40, 0x00] * 30
      song = parse(sqt_module([[3, 0x00, 0x82, 0xB1], rest(3)], [position(1)], [sample]))
      [0, 1, 2].map { |frame| register(song, frame, 10) }.should eq([15, nil, nil])
      song = parse(sqt_module([[4, 0x00, 0x82, 0xA1, 0x6F], rest(4)], [position(1)], [sample]))
      [0, 1, 2, 3].map { |frame| register(song, frame, 10) }.should eq([15, 14, 15, 0])
    end

    it "moves the last note up or down with 0x80 + n and 0x90 + n and plays it again" do
      song = parse(sqt_module([[3, 0x00, 0x82, 0x82, 0x91], rest(3)], [position(1)]))
      [0, 1, 2].map { |frame| at_frame(song, frame).select { |number, _| number == 4 || number == 5 } }
        .should eq([[{4, 0x5D}, {5, 0x0D}], [{4, 0xE7}, {5, 0x0B}], [{4, 0x9C}, {5, 0x0C}]])
    end
  end

  describe "positions" do
    it "gives the length of all positions and the start of the loop position" do
      bytes = sqt_module([pattern(2, [0x00, 0x82]), rest(2), pattern(3, [0x0C, 0x82]), rest(3)],
        [position(1), position(3, 4, 4, delay: 2)], loop_index: 1)
      song = parse(bytes)
      song.length_clocks.should eq(frame_clocks(8))
      song.loop_clocks.should eq(frame_clocks(2))
      register(song, 2, 4).should eq(0xAE)
    end

    it "starts the loop at 0 when the loop pointer is the first position" do
      parse(c_module([0x00, 0x82])).loop_clocks.should eq(0_i64)
    end

    it "plays a position delay of 0 as 256 interrupts per line" do
      bytes = sqt_module([pattern(1, [0x00, 0x82]), rest(1)], [position(1, delay: 0), position(1)])
      parse(bytes).length_clocks.should eq(frame_clocks(257))
    end
  end

  describe "relocation" do
    it "plays the same module at any load address" do
      low = sqt_module([pattern(2, [0x00, 0x82]), rest(2)], [position(1)], base: 0)
      high = sqt_module([pattern(2, [0x00, 0x82]), rest(2)], [position(1)], base: 0xF000)
      writes = ->(song : Tunes::Song) { song.writes.map { |write| {write.time, write.reg, write.value} } }
      writes.call(parse(low)).should eq(writes.call(parse(high)))
      writes.call(parse(low)).should_not be_empty
    end
  end

  describe "TurboSound" do
    it "plays two modules in one file, one on each chip" do
      first = c_module([0x00, 0x82])
      second = c_module([0x0C, 0x82])
      song = parse(trailer(first, second))
      song.chip_count.should eq(2)
      at_frame(song, 0, 0).first(2).should eq([{4, 0x5D}, {5, 0x0D}])
      at_frame(song, 0, 1).first(2).should eq([{4, 0xAE}, {5, 0x06}])
    end

    it "does not take a TurboSound pair of other types" do
      module_bytes = c_module([0x00, 0x82])
      Tunes::Formats::SQT.identifier?(trailer(module_bytes, module_bytes, "PT3!")).should be_false
    end
  end

  describe "identification" do
    it "knows a module by its layout" do
      Tunes::Formats::SQT.identifier?(c_module([0x00, 0x82])).should be_true
    end

    it "rejects a sample table whose samples are not 0x62 bytes apart" do
      bytes = sqt_module([pattern(2, [0x00, 0x82]), rest(2)], [position(1)], [default_sample, default_sample])
      bytes[14] = bytes[14] &+ 1
      Tunes::Formats::SQT.identifier?(bytes).should be_false
    end

    it "rejects a module whose highest pattern number does not end the pattern table" do
      bytes = sqt_module([pattern(2, [0x00, 0x82]), rest(2), rest(2)], [position(1)])
      Tunes::Formats::SQT.identifier?(bytes).should be_false
    end

    it "rejects a module whose length is 0 by the reference's count, which takes a delay of 0 as nothing" do
      Tunes::Formats::SQT.identifier?(c_module([0x00, 0x82], delay: 0)).should be_false
    end

    it "does not take other data" do
      Tunes::Formats::SQT.identifier?(Bytes.new(0)).should be_false
      Tunes::Formats::SQT.identifier?(Bytes.new(500, 0_u8)).should be_false
      Tunes::Formats::SQT.identifier?(Bytes.new(500, 0xFF_u8)).should be_false
      random = Random.new(1)
      200.times { Tunes::Formats::SQT.identifier?(random.random_bytes(2000)).should be_false }
    end

    it "does not take the headers of the other formats" do
      ["PSG\x1A\x00\x00\x00\x00", "ZXAYEMUL", "Vgm \x00\x00\x00\x00", "YM5!LeOnArD!", "ay\x00\x00\x00\x00\x00\x00",
       "ProTracker 3.5 compilation of "].each do |text|
        bytes = Bytes.new(600, 0_u8)
        text.to_slice.copy_to(bytes)
        Tunes::Formats::SQT.identifier?(bytes).should be_false
      end
    end
  end

  describe "errors" do
    it "rejects data that is not a module" do
      expect_raises(Tunes::FormatError, /not an SQ-Tracker module/) { parse(Bytes.new(100)) }
    end
  end

  describe "information" do
    it "lists the positions, the loop, the tables and the assumed clock and rate" do
      song = parse(c_module([0x00, 0x82]))
      items = song.info.map { |item| {item.label, item.value, item.assumed} }
      items.should eq([
        {"Format", "SQT (SQ-Tracker)", false},
        {"Positions", "1", false},
        {"Loop position", "0", false},
        {"Patterns", "2", false},
        {"Samples", "1", false},
        {"Ornaments", "0", false},
        {"Player frequency", "50 Hz", true},
        {"Chip clock", "1773400 Hz", true},
        {"Interrupts", "2", false},
      ])
    end
  end
end

describe Tunes::Loader do
  it "picks SQT from the content" do
    song = Tunes::Loader.parse(c_module([0x00, 0x82]), "tune.bin")
    song.info.first.value.should eq("SQT (SQ-Tracker)")
  end
end
