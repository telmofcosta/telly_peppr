require "spec"
require "../../src/tunes"

# A PT3 module laid out as documentation/file_formats/ay_music/pt3.md says: the header up to 0xC9, the position list
# ending with 0xFF, the pattern table, the pattern data, the samples, then the ornaments (ornament 0 first).
# *patterns* is one entry per pattern, each with the command bytes of channel A, B and C; channel A gets the
# 0x00 end of pattern. A sample is its loop, length and then 4 bytes per line; an ornament its loop, length
# and then one byte per line. Slots that are not given point to sample 1 and to ornament 0.
private def pt3_module(patterns : Array(Array(Array(Int32))), positions : Array(Int32) = [0],
                       loop_position : Int32 = 0, delay : Int32 = 1, version : Char = '5',
                       table : Int32 = 0, turbosound : Int32 = 0x20, title : String = "",
                       author : String = "", samples : Hash(Int32, Array(Int32)) = {} of Int32 => Array(Int32),
                       ornaments : Hash(Int32, Array(Int32)) = {} of Int32 => Array(Int32)) : Bytes
  samples = {1 => [0, 1, 0x00, 0x8F, 0x00, 0x00]}.merge(samples)
  ornaments = {0 => [0, 1, 0]}.merge(ornaments)
  list_at = 0xC9
  table_at = list_at + positions.size + 1
  data_at = table_at + patterns.size * 6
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
  samples.each do |number, bytes|
    sample_at[number] = data_at + body.size
    body.concat(bytes)
  end
  ornament_at = {} of Int32 => Int32
  ornaments.keys.sort!.each do |number|
    ornament_at[number] = data_at + body.size
    body.concat(ornaments[number])
  end
  image = Array(Int32).new(data_at + body.size, 0)
  "ProTracker 3.".each_char_with_index { |char, i| image[i] = char.ord }
  image[13] = version.ord
  " compilation of ".each_char_with_index { |char, i| image[0x0E + i] = char.ord }
  title.each_char_with_index { |char, i| image[0x1E + i] = char.ord }
  " by ".each_char_with_index { |char, i| image[0x3E + i] = char.ord }
  author.each_char_with_index { |char, i| image[0x42 + i] = char.ord }
  image[0x62] = turbosound
  image[0x63] = table
  image[0x64] = delay
  image[0x65] = positions.size
  image[0x66] = loop_position
  image[0x67] = table_at & 0xFF
  image[0x68] = table_at >> 8
  32.times do |i|
    at = sample_at[i]? || sample_at[1]
    image[0x69 + i * 2] = at & 0xFF
    image[0x6A + i * 2] = at >> 8
  end
  16.times do |i|
    at = ornament_at[i]? || ornament_at[0]
    image[0xA9 + i * 2] = at & 0xFF
    image[0xAA + i * 2] = at >> 8
  end
  positions.each_with_index { |pattern, i| image[list_at + i] = pattern * 3 }
  image[list_at + positions.size] = 0xFF
  addresses.each_with_index do |address, i|
    image[table_at + i * 2] = address & 0xFF
    image[table_at + i * 2 + 1] = address >> 8
  end
  body.each_with_index { |byte, i| image[data_at + i] = byte }
  Bytes.new(image.size) { |i| image[i].to_u8 }
end

# Channel A plays *note* (0x50 is note 0) for two lines of one interrupt; B and C rest.
private def two_line_pattern(note : Int32 = 0x50, extra : Array(Int32) = [] of Int32) : Array(Array(Int32))
  [[0xB1, 2, 0xD1, 0xCF] + extra + [note], [0xB1, 2, 0xC0], [0xB1, 2, 0xC0]]
end

# A line that sets the delay to 4 with effect 0x09, whose parameter follows the note.
private def delay_pattern : Array(Array(Int32))
  pattern = two_line_pattern(0x50, [0x09])
  pattern[0] << 4
  pattern
end

private def version_of(song : Tunes::Song) : Tunes::InfoItem?
  song.info.find { |item| item.label == "Pro Tracker version" }
end

private def frame_clocks(frames : Int) : Int64
  Tunes::Formats::PT3.frame_time(frames.to_i64)
end

private def at_frame(song : Tunes::Song, frame : Int, chip : Int32 = 0) : Array({Int32, Int32})
  time = frame_clocks(frame)
  found = song.writes.select { |write| write.time == time && write.chip == chip }
  found.map { |write| {write.reg.to_i32, write.value.to_i32} }
end

private def trailer(first : Bytes, second : Bytes) : Bytes
  tail = "PT3!".bytes + [first.size & 0xFF, first.size >> 8] + "PT3!".bytes + [second.size & 0xFF, second.size >> 8] +
         "02TS".bytes
  io = IO::Memory.new
  io.write(first)
  io.write(second)
  io.write(Bytes.new(tail.size) { |i| tail[i].to_u8 })
  io.to_slice
end

describe Tunes::Formats::PT3 do
  describe "playing a note" do
    it "writes the period of the note, the mixer, the amplitude and nothing the chip already has" do
      song = Tunes::Formats::PT3.parse(pt3_module([two_line_pattern]))
      # Note 0 of table 0 for version 5 is 0x0C22. The sample line (b0 0x00, b1 0x8F) is an envelope line, so
      # the noise of channel A is off in the mixer (bit 3); the amplitude is 15 and the volume 15.
      at_frame(song, 0).should eq([{0, 0x22}, {1, 0x0C}, {7, 0x08}, {8, 15}])
      at_frame(song, 1).should be_empty
      song.chip_count.should eq(1)
      song.chip_clock_hz.should eq(1_773_400)
    end

    it "ends the music when channel A reaches the end of its last pattern, one line of delay each" do
      Tunes::Formats::PT3.parse(pt3_module([two_line_pattern])).length_clocks.should eq(frame_clocks(2))
      Tunes::Formats::PT3.parse(pt3_module([two_line_pattern], delay: 3)).length_clocks.should eq(frame_clocks(6))
    end

    it "does not write anything at or after the end of the music" do
      song = Tunes::Formats::PT3.parse(pt3_module([two_line_pattern]))
      song.writes.all? { |write| write.time < song.length_clocks }.should be_true
    end

    it "takes the delay from the 0x09 effect, whose parameter follows the note" do
      song = Tunes::Formats::PT3.parse(pt3_module([delay_pattern]))
      song.length_clocks.should eq(frame_clocks(8))
    end
  end

  describe "note tables" do
    it "uses the table of the version" do
      # Note 12 is 0x0611 in the table of versions 4 and above and 0x0610 in the older one.
      newer = Tunes::Formats::PT3.parse(pt3_module([two_line_pattern(0x5C)], version: '5'))
      older = Tunes::Formats::PT3.parse(pt3_module([two_line_pattern(0x5C)], version: '3'))
      at_frame(newer, 0).first(2).should eq([{0, 0x11}, {1, 0x06}])
      at_frame(older, 0).first(2).should eq([{0, 0x10}, {1, 0x06}])
    end
  end

  describe "ornaments and samples" do
    it "adds the ornament line to the note, one line per interrupt" do
      song = Tunes::Formats::PT3.parse(pt3_module([two_line_pattern(0x50, [0x41])], ornaments: {1 => [0, 2, 0, 12]}))
      at_frame(song, 0).first(2).should eq([{0, 0x22}, {1, 0x0C}])
      at_frame(song, 1).should eq([{0, 0x11}, {1, 0x06}])
    end

    it "adds the tone of the sample line to the period and accumulates it with bit 6 of the second byte" do
      sample = {1 => [0, 1, 0x00, 0xCF, 0x10, 0x00]}
      song = Tunes::Formats::PT3.parse(pt3_module([two_line_pattern], samples: sample))
      at_frame(song, 0).first(2).should eq([{0, 0x32}, {1, 0x0C}])
      at_frame(song, 1).should eq([{0, 0x42}])
    end

    it "slides the amplitude one step per interrupt and looks it up in the volume table" do
      sample = {1 => [0, 1, 0xC0, 0x80, 0x00, 0x00]}
      pattern = [[0xB1, 4, 0xD1, 0xCF, 0x50], [0xB1, 4, 0xC0], [0xB1, 4, 0xC0]]
      song = Tunes::Formats::PT3.parse(pt3_module([pattern], samples: sample))
      (0..2).map { |frame| at_frame(song, frame).find { |reg, _| reg == 8 }.try(&.last) }.should eq([1, 2, 3])
    end
  end

  describe "effects" do
    it "0x01 grows the tone slide by the step every delay interrupts" do
      # Delay 1, step 0x0010, parameters after the note.
      pattern = [[0xB1, 4, 0xD1, 0xCF, 0x01, 0x50, 1, 0x10, 0x00], [0xB1, 4, 0xC0], [0xB1, 4, 0xC0]]
      song = Tunes::Formats::PT3.parse(pt3_module([pattern]))
      (0..2).map { |frame| at_frame(song, frame).find { |reg, _| reg == 0 }.try(&.last) }.should eq([0x22, 0x32, 0x42])
    end

    it "0x05 switches the channel on and off for the given numbers of interrupts" do
      pattern = [[0xB1, 4, 0xD1, 0xCF, 0x05, 0x50, 1, 1], [0xB1, 4, 0xC0], [0xB1, 4, 0xC0]]
      song = Tunes::Formats::PT3.parse(pt3_module([pattern]))
      (0..3).map { |frame| at_frame(song, frame).find { |reg, _| reg == 8 }.try(&.last) }.should eq([15, 0, 15, 0])
    end

    it "0x03 starts the sample at the given line" do
      sample = {1 => [0, 2, 0x00, 0x85, 0x00, 0x00, 0x00, 0x8A, 0x00, 0x00]}
      pattern = [[0xB1, 2, 0xD1, 0xCF, 0x03, 0x50, 1], [0xB1, 2, 0xC0], [0xB1, 2, 0xC0]]
      song = Tunes::Formats::PT3.parse(pt3_module([pattern], samples: sample))
      (0..1).map { |frame| at_frame(song, frame).find { |reg, _| reg == 8 }.try(&.last) }.should eq([10, 5])
    end
  end

  describe "the envelope" do
    it "sets the shape, the period and the envelope bit of the amplitude, writing the shape last" do
      sample = {1 => [0, 1, 0x00, 0x8F, 0x00, 0x00]}
      song = Tunes::Formats::PT3.parse(pt3_module([two_line_pattern(0x50, [0xB9, 0x01, 0x23])], samples: sample))
      at_frame(song, 0).should eq([{0, 0x22}, {1, 0x0C}, {7, 0x08}, {8, 31}, {11, 0x23}, {12, 0x01}, {13, 8}])
    end
  end

  describe "positions" do
    it "gives the length of all positions and the start of the loop position" do
      song = Tunes::Formats::PT3.parse(pt3_module([two_line_pattern, two_line_pattern(0x5C)], [0, 1], 1))
      song.length_clocks.should eq(frame_clocks(4))
      song.loop_clocks.should eq(frame_clocks(2))
    end

    it "starts the loop at 0 for loop position 0" do
      song = Tunes::Formats::PT3.parse(pt3_module([two_line_pattern]))
      song.loop_clocks.should eq(0_i64)
    end

    it "rejects a loop position outside the position list" do
      expect_raises(Tunes::FormatError, /loop position/) do
        Tunes::Formats::PT3.parse(pt3_module([two_line_pattern], loop_position: 1))
      end
    end
  end

  describe "TurboSound" do
    it "plays two modules in one file, one on each chip" do
      first = pt3_module([two_line_pattern])
      second = pt3_module([two_line_pattern(0x5C)])
      song = Tunes::Formats::PT3.parse(trailer(first, second))
      song.chip_count.should eq(2)
      at_frame(song, 0, 0).first(2).should eq([{0, 0x22}, {1, 0x0C}])
      at_frame(song, 0, 1).first(2).should eq([{0, 0x11}, {1, 0x06}])
    end

    it "plays the mirrored pattern on the second chip of a version 7 module with the byte at 0x62" do
      patterns = [two_line_pattern, two_line_pattern(0x5C)]
      song = Tunes::Formats::PT3.parse(pt3_module(patterns, version: '7', turbosound: 2))
      song.chip_count.should eq(2)
      at_frame(song, 0, 0).first(2).should eq([{0, 0x22}, {1, 0x0C}])
      at_frame(song, 0, 1).first(2).should eq([{0, 0x11}, {1, 0x06}])
    end

    it "ignores the byte at 0x62 below version 7" do
      song = Tunes::Formats::PT3.parse(pt3_module([two_line_pattern], version: '6', turbosound: 2))
      song.chip_count.should eq(1)
    end

    it "takes a file whose trailer sizes do not add up as one module" do
      first = pt3_module([two_line_pattern])
      bytes = trailer(first, first)
      bytes[bytes.size - 12] = 1_u8 # the first size is now wrong
      Tunes::Formats::PT3.parse(bytes).chip_count.should eq(1)
    end
  end

  describe "identification" do
    it "knows a module by its text, and by its layout when the text is missing" do
      bytes = pt3_module([two_line_pattern])
      Tunes::Formats::PT3.identifier?(bytes).should be_true
      13.times { |i| bytes[i] = 0_u8 }
      Tunes::Formats::PT3.identifier?(bytes).should be_true
    end

    it "does not take other data" do
      Tunes::Formats::PT3.identifier?(Bytes.new(500, 0_u8)).should be_false
      Tunes::Formats::PT3.identifier?(Bytes.new(100, 1_u8)).should be_false
      Tunes::Formats::PT3.identifier?(Bytes.new(0)).should be_false
    end

    it "is reached through the loader" do
      Tunes::Loader.parse(pt3_module([two_line_pattern])).chip_count.should eq(1)
      Tunes::Loader::EXTENSIONS.should contain(".pt3")
    end
  end

  describe "errors" do
    it "rejects a module that is too short" do
      expect_raises(Tunes::FormatError) { Tunes::Formats::PT3.parse(Bytes.new(100)) }
    end

    it "rejects a module whose pattern data points outside it" do
      bytes = pt3_module([two_line_pattern])
      table = bytes[0x67].to_i32 | (bytes[0x68].to_i32 << 8)
      bytes[table + 1] = 0xFF_u8 # the address of channel A is now 0xFFxx
      expect_raises(Tunes::FormatError, /outside the module/) { Tunes::Formats::PT3.parse(bytes) }
    end
  end

  describe "information" do
    it "lists the version, title, author and the assumed clock and rate" do
      song = Tunes::Formats::PT3.parse(pt3_module([two_line_pattern], title: "Tune", author: "Me"))
      items = song.info.map { |item| {item.label, item.value, item.assumed} }
      items.should contain({"Format", "PT3 (Pro Tracker 3)", false})
      items.should contain({"Pro Tracker version", "5", false})
      items.should contain({"Title", "Tune", false})
      items.should contain({"Author", "Me", false})
      items.should contain({"Player frequency", "50 Hz", true})
      items.should contain({"Chip clock", "1773400 Hz", true})
    end

    it "takes the version from the digit after ProTracker 3." do
      song = Tunes::Formats::PT3.parse(pt3_module([two_line_pattern], version: '7'))
      version_of(song).should eq(Tunes::InfoItem.new("Pro Tracker version", "7", false))
    end

    it "plays a Vortex Tracker II header as version 6, which is not a guess" do
      bytes = pt3_module([two_line_pattern])
      "Vortex Tracker II 1.0 module: ".each_char_with_index { |char, i| bytes[i] = char.ord.to_u8 }
      song = Tunes::Formats::PT3.parse(bytes)
      expected = Tunes::InfoItem.new("Pro Tracker version", "6 (Vortex Tracker II header)", false)
      version_of(song).should eq(expected)
    end

    it "plays a missing digit after ProTracker 3. as version 6, which is not a guess" do
      bytes = pt3_module([two_line_pattern])
      bytes[13] = ' '.ord.to_u8
      song = Tunes::Formats::PT3.parse(bytes)
      expected = Tunes::InfoItem.new("Pro Tracker version", "6 (no digit after ProTracker 3.)", false)
      version_of(song).should eq(expected)
    end

    it "takes version 6 and says it is assumed when the header text is neither" do
      bytes = pt3_module([two_line_pattern])
      13.times { |i| bytes[i] = 0_u8 }
      bytes[13] = '5'.ord.to_u8 # a digit by chance is not a version without the header
      song = Tunes::Formats::PT3.parse(bytes)
      version_of(song).should eq(Tunes::InfoItem.new("Pro Tracker version", "6", true))
    end
  end
end
