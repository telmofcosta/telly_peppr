require "spec"
require "../../src/tunes"
require "../../src/tunes/formats/pt2"

# A PT2 module laid out as documentation/file_formats/ay_music/pt2.md says: the 131-byte header, the position list
# ending with 0xFF, the pattern table (6 bytes per pattern, then 2 zero bytes), the pattern data, the samples,
# then the ornaments (ornament 0 first). *patterns* is one entry per pattern, each with the command bytes of
# channel A, B and C; channel A gets the 0x00 end of pattern. A sample is its length, loop and then 3 bytes
# per line; an ornament its length, loop and then one byte per line. Every pointer except the pattern table
# offset is *base* plus the offset in the module, and the slots that are not given hold *base* (offset 0).
private def pt2_module(patterns : Array(Array(Array(Int32))), positions : Array(Int32) = [0],
                       loop_position : Int32 = 0, delay : Int32 = 3, title : String = "", base : Int32 = 0,
                       samples : Hash(Int32, Array(Int32)) = {} of Int32 => Array(Int32),
                       ornaments : Hash(Int32, Array(Int32)) = {} of Int32 => Array(Int32)) : Bytes
  samples = {1 => [1, 0, 0x05, 0xF0, 0x00]}.merge(samples)
  ornaments = {0 => [1, 0, 0]}.merge(ornaments)
  table_at = 131 + positions.size + 1
  data_at = table_at + patterns.size * 6 + 2
  body = [] of Int32
  addresses = [] of Int32
  patterns.each do |pattern|
    pattern.each_with_index do |stream, channel|
      addresses << data_at + body.size
      body.concat(stream)
      body << 0 if channel == 0
    end
  end
  sample_at = {} of Int32 => Int32
  samples.keys.sort!.each do |number|
    sample_at[number] = data_at + body.size
    body.concat(samples[number])
  end
  ornament_at = {} of Int32 => Int32
  ornaments.keys.sort!.each do |number|
    ornament_at[number] = data_at + body.size
    body.concat(ornaments[number])
  end
  image = Array(Int32).new(data_at + body.size, 0)
  put = ->(at : Int32, value : Int32) { image[at] = value & 0xFF; image[at + 1] = (value >> 8) & 0xFF }
  image[0] = delay
  image[1] = positions.size
  image[2] = loop_position
  32.times { |i| put.call(3 + i * 2, base + (sample_at[i]? || 0)) }
  16.times { |i| put.call(67 + i * 2, base + (ornament_at[i]? || 0)) }
  put.call(99, table_at)
  title.each_char_with_index { |char, i| image[101 + i] = char.ord }
  positions.each_with_index { |pattern, i| image[131 + i] = pattern }
  image[131 + positions.size] = 0xFF
  addresses.each_with_index { |address, i| put.call(table_at + i * 2, base + address) }
  body.each_with_index { |byte, i| image[data_at + i] = byte }
  Bytes.new(image.size) { |i| image[i].to_u8 }
end

# Two rows: channel A plays *note* (0x80 is note 0) after the *extra* commands, then an empty line; B and C
# rest. Every line is one row (0x20).
private def two_rows(note : Int32 = 0x80, extra : Array(Int32) = [] of Int32) : Array(Array(Int32))
  [[0x20] + extra + [note, 0x70], [0x20, 0xE0, 0x70], [0x20, 0xE0, 0x70]]
end

private def parse(bytes : Bytes) : Tunes::Song
  Tunes::Formats::PT2.parse(bytes)
end

private def frame_clocks(frames : Int) : Int64
  Tunes::Formats::PT2.frame_time(frames.to_i64)
end

private def at_frame(song : Tunes::Song, frame : Int) : Array({Int32, Int32})
  time = frame_clocks(frame)
  song.writes.select { |write| write.time == time }.map { |write| {write.reg.to_i32, write.value.to_i32} }
end

# The value of *register* after the writes of interrupt *frame* (0 before any write).
private def register_at(song : Tunes::Song, frame : Int, register : Int32) : Int32
  time = frame_clocks(frame)
  last = song.writes.reverse_each.find { |write| write.time <= time && write.reg == register }
  last ? last.value.to_i32 : 0
end

private def period_at(song : Tunes::Song, frame : Int) : Int32
  register_at(song, frame, 0) | (register_at(song, frame, 1) << 8)
end

describe Tunes::Formats::PT2 do
  describe "playing a note" do
    it "writes the period of the note, the mixer, the amplitude and nothing the chip already has" do
      song = parse(pt2_module([two_rows]))
      # Note 0 is 0x0EF8. The sample line (b0 0x05, b1 0xF0, b2 0x00) has the noise off (bit 0 of b0), so the
      # mixer has bit 3 for channel A; B and C are off and add no mixer bits. Amplitude 15, volume 15.
      at_frame(song, 0).should eq([{0, 0xF8}, {1, 0x0E}, {7, 0x08}, {8, 15}])
      at_frame(song, 1).should be_empty
      song.chip_count.should eq(1)
      song.chip_clock_hz.should eq(1_773_400)
    end

    it "ends when channel A reaches the 0x00 at the end of its last pattern, the delay for each row" do
      parse(pt2_module([two_rows])).length_clocks.should eq(frame_clocks(6))
      parse(pt2_module([two_rows], delay: 5)).length_clocks.should eq(frame_clocks(10))
    end

    it "keeps a line for the number of rows after the last 0x20-0x5F command plus one" do
      pattern = [[0x21, 0x80, 0x70], [0x21, 0xE0, 0x70], [0x21, 0xE0, 0x70]]
      parse(pt2_module([pattern])).length_clocks.should eq(frame_clocks(12))
    end

    it "does not write anything at or after the end of the music" do
      song = parse(pt2_module([two_rows]))
      song.writes.all? { |write| write.time < song.length_clocks }.should be_true
    end

    it "takes a new delay from 0x0F and its next byte, from the row it is in" do
      song = parse(pt2_module([two_rows(0x80, [0x0F, 1])]))
      song.length_clocks.should eq(frame_clocks(2))
    end
  end

  describe "the note table" do
    it "is the Sound Tracker table of PT3" do
      table = Tunes::Formats::PT2::NOTE_TABLE
      {table.size, table[0], table[12], table[47], table[95]}.should eq({96, 0x0EF8, 0x077C, 0x00FC, 0x000F})
      period_at(parse(pt2_module([two_rows(0x80 + 12)])), 0).should eq(0x077C)
      period_at(parse(pt2_module([two_rows(0x80 + 95)])), 0).should eq(0x000F)
    end
  end

  describe "volume" do
    it "is round((volume * 17 + (1 if volume > 7)) * amplitude / 256), the PT3 table of versions 5 and above" do
      Tunes::Formats::PT2.volume(15, 15).should eq(15)
      Tunes::Formats::PT2.volume(8, 1).should eq(1)
      Tunes::Formats::PT2.volume(1, 7).should eq(0)
      Tunes::Formats::PT2.volume(1, 8).should eq(1)
      Tunes::Formats::PT2.volume(7, 15).should eq(7)
      16.times do |volume|
        16.times do |amplitude|
          expected = Tunes::Formats::PT3::Tables::VOLUME[volume][amplitude]
          Tunes::Formats::PT2.volume(volume, amplitude).should eq(expected)
        end
      end
    end

    it "takes the channel volume from 0x10-0x1F" do
      register_at(parse(pt2_module([two_rows(0x80, [0x18])])), 0, 8).should eq(8)
    end
  end

  describe "samples" do
    it "adds the tone of the line to the period, negative unless bit 2 of b0 is set" do
      up = {1 => [1, 0, 0x05, 0xF1, 0x10]}
      down = {1 => [1, 0, 0x01, 0xF1, 0x10]}
      period_at(parse(pt2_module([two_rows(0x8C)], samples: up)), 0).should eq(0x077C + 0x110)
      period_at(parse(pt2_module([two_rows(0x8C)], samples: down)), 0).should eq(0x077C - 0x110)
    end

    it "keeps 12 bits of the period" do
      up = {1 => [1, 0, 0x05, 0xF1, 0x10]}
      period_at(parse(pt2_module([two_rows], samples: up)), 0).should eq((0x0EF8 + 0x110) & 0xFFF)
    end

    it "plays one line per interrupt and goes back to the loop line after the last line" do
      sample = {2 => [3, 1, 0x05, 0xF0, 0x00, 0x05, 0x80, 0x00, 0x05, 0x40, 0x00]}
      song = parse(pt2_module([two_rows(0x80, [0xE2])], delay: 6, samples: sample))
      (0..5).map { |frame| register_at(song, frame, 8) }.should eq([15, 8, 4, 8, 4, 8])
    end

    it "sets the noise from b0 plus the noise addition of a 0x01-0x0B command and switches it on" do
      # b0 0x2C: noise 5, tone sign positive, noise on (bit 0 clear), tone on (bit 1 clear).
      sample = {1 => [1, 0, 0x2C, 0xF0, 0x00]}
      song = parse(pt2_module([two_rows(0x80, [0x01, 3])], samples: sample))
      at_frame(song, 0).should eq([{0, 0xF8}, {1, 0x0E}, {6, 8}, {8, 15}])
    end

    it "switches the tone off with bit 1 of b0" do
      sample = {1 => [1, 0, 0x07, 0xF0, 0x00]}
      register_at(parse(pt2_module([two_rows], samples: sample)), 0, 7).should eq(0x09)
    end
  end

  describe "ornaments" do
    it "adds the ornament line to the note, one line per interrupt, from the loop line again" do
      ornament = {1 => [2, 0, 0, 12]}
      song = parse(pt2_module([two_rows(0x80, [0x61])], ornaments: ornament))
      (0..3).map { |frame| period_at(song, frame) }.should eq([0x0EF8, 0x077C, 0x0EF8, 0x077C])
    end
  end

  describe "the envelope" do
    it "0x71-0x7E sets the shape and the period (low byte first) and the envelope bit of the amplitude" do
      song = parse(pt2_module([two_rows(0x80, [0x7A, 0x34, 0x12])]))
      at_frame(song, 0).should eq([{0, 0xF8}, {1, 0x0E}, {7, 0x08}, {8, 31}, {11, 0x34}, {12, 0x12}, {13, 10}])
    end

    it "0x7F switches it off for the channel" do
      pattern = [[0x20, 0x7A, 0x34, 0x12, 0x80, 0x7F, 0x70], [0x20, 0xE0, 0x70], [0x20, 0xE0, 0x70]]
      song = parse(pt2_module([pattern]))
      register_at(song, 2, 8).should eq(31)
      at_frame(song, 3).should eq([{8, 15}])
    end
  end

  describe "glissando" do
    it "0x0E adds its signed step to the period every interrupt, from the interrupt after the note" do
      song = parse(pt2_module([two_rows(0x80, [0x0E, 0x10])]))
      (0..4).map { |frame| period_at(song, frame) }.should eq([0x0EF8, 0x0F08, 0x0F18, 0x0F28, 0x0F38])
      down = parse(pt2_module([two_rows(0x80, [0x0E, 0xF0])]))
      (0..2).map { |frame| period_at(down, frame) }.should eq([0x0EF8, 0x0EE8, 0x0ED8])
    end

    it "0x0D slides from the last note to the new one and then plays the new note" do
      # Note 0 (0x0EF8), then a slide of 64 per interrupt to note 1 (0x0E10, 232 below).
      pattern = [[0x20, 0x80, 0x0D, 0x40, 0x00, 0x00, 0x81], [0x20, 0xE0, 0x70], [0x20, 0xE0, 0x70]]
      song = parse(pt2_module([pattern], delay: 6))
      (6..11).map { |frame| period_at(song, frame) }.should eq([0x0EF8, 0x0EB8, 0x0E78, 0x0E38, 0x0E10, 0x0E10])
    end

    it "0x0C stops the slide" do
      pattern = [[0x20, 0x0E, 0x10, 0x80, 0x0C, 0x70], [0x20, 0xE0, 0x70], [0x20, 0xE0, 0x70]]
      song = parse(pt2_module([pattern]))
      (2..5).map { |frame| period_at(song, frame) }.should eq([0x0F18, 0x0F28, 0x0F28, 0x0F28])
    end
  end

  describe "rests" do
    it "0xE0 switches the channel off: amplitude 0" do
      pattern = [[0x20, 0x80, 0xE0], [0x20, 0xE0, 0x70], [0x20, 0xE0, 0x70]]
      song = parse(pt2_module([pattern]))
      at_frame(song, 3).should eq([{7, 0x00}, {8, 0}])
    end
  end

  describe "positions" do
    it "plays the position list and gives the start of the loop position" do
      song = parse(pt2_module([two_rows, two_rows(0x8C)], [0, 1], 1))
      song.length_clocks.should eq(frame_clocks(12))
      song.loop_clocks.should eq(frame_clocks(6))
      period_at(song, 6).should eq(0x077C)
    end

    it "starts the loop at 0 for loop position 0" do
      parse(pt2_module([two_rows])).loop_clocks.should eq(0_i64)
    end

    it "rejects a loop position outside the position list" do
      expect_raises(Tunes::FormatError, /loop position/) { parse(pt2_module([two_rows], loop_position: 1)) }
    end

    it "takes every pointer but the pattern table offset from the base in the pointer of sample 0" do
      plain = parse(pt2_module([two_rows(0x80, [0x61])], ornaments: {1 => [2, 0, 0, 12]}))
      moved = parse(pt2_module([two_rows(0x80, [0x61])], ornaments: {1 => [2, 0, 0, 12]}, base: 0x8000))
      moved.writes.map { |write| {write.time, write.reg, write.value} }
        .should eq(plain.writes.map { |write| {write.time, write.reg, write.value} })
    end
  end

  describe "the reference length calculation" do
    it "gives the same interrupts and loop as playing" do
      modules = [
        pt2_module([two_rows]),
        pt2_module([two_rows(0x80, [0x0F, 1])]),
        pt2_module([[[0x21, 0x80, 0x70], [0x20, 0xE0, 0x70, 0xE0, 0x70], [0x23, 0xE0]]]),
        pt2_module([two_rows, two_rows(0x8C)], [0, 1, 0], 1, delay: 4),
      ]
      modules.each do |bytes|
        song = parse(bytes)
        frames, loop_frame = Tunes::Formats::PT2.reference_length(bytes)
        frame_clocks(frames).should eq(song.length_clocks)
        frame_clocks(loop_frame).should eq(song.loop_clocks)
      end
    end
  end

  describe "identification" do
    it "knows a module by its layout" do
      Tunes::Formats::PT2.identifier?(pt2_module([two_rows])).should be_true
      Tunes::Formats::PT2.identifier?(pt2_module([two_rows], base: 0xC000)).should be_true
    end

    it "wants 0xFF just before the pattern table and the 2 bytes after it" do
      bytes = pt2_module([two_rows])
      bytes[131 + 1] = 0xFE_u8
      Tunes::Formats::PT2.identifier?(bytes).should be_false
      bytes = pt2_module([two_rows])
      bytes[99] = (bytes[99] - 2).to_u8 # the pattern table now starts 2 bytes early
      Tunes::Formats::PT2.identifier?(bytes).should be_false
    end

    it "wants ornament 0 to be 01 00 00" do
      bytes = pt2_module([two_rows])
      ornament = bytes[67].to_i32 | (bytes[68].to_i32 << 8)
      bytes[ornament + 2] = 1_u8
      Tunes::Formats::PT2.identifier?(bytes).should be_false
    end

    it "rejects a module whose patterns last no interrupt" do
      Tunes::Formats::PT2.identifier?(pt2_module([two_rows], delay: 0)).should be_false
    end

    it "does not take other data" do
      Tunes::Formats::PT2.identifier?(Bytes.new(500, 0_u8)).should be_false
      Tunes::Formats::PT2.identifier?(Bytes.new(500, 0xFF_u8)).should be_false
      Tunes::Formats::PT2.identifier?(Bytes.new(0)).should be_false
      random = Random.new(2)
      200.times { Tunes::Formats::PT2.identifier?(random.random_bytes(2000)).should be_false }
    end

    it "does not take the headers of the other formats" do
      headers = ["PSG\x1A", "ZXAYEMUL", "Vgm ", "YM5!LeOnArD!", "ay", "ProTracker 3.5 compilation of ",
                 "Vortex Tracker II 1.0 module: "]
      headers.each do |text|
        bytes = Bytes.new(1000, 0_u8)
        text.each_char_with_index { |char, i| bytes[i] = char.ord.to_u8 }
        Tunes::Formats::PT2.identifier?(bytes).should be_false
      end
    end
  end

  describe "errors" do
    it "rejects data that is not a module" do
      expect_raises(Tunes::FormatError) { parse(Bytes.new(100)) }
    end

    it "rejects a module whose pattern data reads outside it" do
      pattern = [[0x20, 0x80], [0x20, 0xE0, 0x70], [0x20, 0xE0, 0x70]]
      bytes = pt2_module([pattern])
      # Channel A ends without a 0x00, so its next line starts in channel B's stream: 0x20, 0xE0. Make the
      # pattern table point channel A at the last byte of the module instead.
      table = bytes[99].to_i32 | (bytes[100].to_i32 << 8)
      last = bytes.size - 1
      bytes[table] = (last & 0xFF).to_u8
      bytes[table + 1] = (last >> 8).to_u8
      expect_raises(Tunes::FormatError) { parse(bytes) }
    end
  end

  describe "information" do
    it "lists the title, the header values and the assumed clock and rate" do
      song = parse(pt2_module([two_rows], title: "Tune", delay: 4))
      items = song.info.map { |item| {item.label, item.value, item.assumed} }
      items.should contain({"Format", "PT2 (Pro Tracker 2)", false})
      items.should contain({"Title", "Tune", false})
      items.should contain({"Delay", "4", false})
      items.should contain({"Positions", "1", false})
      items.should contain({"Loop position", "0", false})
      items.should contain({"Player frequency", "50 Hz", true})
      items.should contain({"Chip clock", "1773400 Hz", true})
      items.should contain({"Interrupts", "8", false})
    end
  end
end

describe Tunes::Loader do
  it "picks PT2 from the content" do
    song = Tunes::Loader.parse(pt2_module([two_rows]), "tune.bin")
    song.info.first.value.should eq("PT2 (Pro Tracker 2)")
  end
end
