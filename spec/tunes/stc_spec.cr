require "spec"
require "../../src/tunes"
require "../../src/tunes/formats/stc"

# A sample of documentation/file_formats/ay_music/stc.md: 32 lines of 3 bytes (missing lines are zero), the loop
# line and the loop length.
private def stc_sample(lines : Array({Int32, Int32, Int32}), loop_line : Int32 = 0,
                       loop_length : Int32 = 0) : Array(Int32)
  bytes = [] of Int32
  32.times do |i|
    line = lines[i]? || {0, 0, 0}
    bytes.push(line[0], line[1], line[2])
  end
  bytes.push(loop_line, loop_length)
end

# Every line: amplitude 15, noise off, tone on, no deviation.
private def plain_sample : Array(Int32)
  stc_sample(Array.new(32) { {0x0F, 0x80, 0x00} })
end

# A compiled STC module laid out as the docs say: the 27-byte header, the samples, the position list,
# the ornaments (ornament 0 first, all zero), an optional 55-byte compiler text, the pattern table
# ending with 0xFF, then the channel streams, each ending with 0xFF. Patterns are numbered from 1 in
# the order given; *positions* holds {pattern number, transposition}.
private def stc_module(patterns : Array(Array(Array(Int32))), positions : Array({Int32, Int32}) = [{1, 0}],
                       delay : Int32 = 1, name : String = "SONG BY ST COMPILE", size_field : Int32? = nil,
                       samples : Hash(Int32, Array(Int32)) = {1 => plain_sample},
                       ornaments : Hash(Int32, Array(Int32)) = {} of Int32 => Array(Int32),
                       id_block : String? = nil) : Bytes
  body = [] of Int32
  samples.each do |number, bytes|
    body << number
    body.concat(bytes)
  end
  positions_at = 0x1B + body.size
  body << positions.size - 1
  positions.each { |entry| body.push(entry[0], entry[1] & 0xFF) }
  ornaments_at = 0x1B + body.size
  body.concat(Array.new(0x21, 0))
  ornaments.each do |number, offsets|
    body << number
    32.times { |i| body << ((offsets[i]? || 0) & 0xFF) }
  end
  if id_block
    55.times { |i| body << (id_block[i]? || ' ').ord }
  end
  table_at = 0x1B + body.size
  streams_at = table_at + patterns.size * 7 + 1
  stream_bytes = [] of Int32
  patterns.each_with_index do |pattern, index|
    body << index + 1
    pattern.each do |stream|
      address = streams_at + stream_bytes.size
      body.push(address & 0xFF, address >> 8)
      stream_bytes.concat(stream)
      stream_bytes << 0xFF
    end
  end
  body << 0xFF
  body.concat(stream_bytes)
  image = Array(Int32).new(0x1B, 0) + body
  image[0] = delay
  image[1], image[2] = positions_at & 0xFF, positions_at >> 8
  image[3], image[4] = ornaments_at & 0xFF, ornaments_at >> 8
  image[5], image[6] = table_at & 0xFF, table_at >> 8
  18.times { |i| image[7 + i] = (name[i]? || ' ').ord }
  size = size_field || image.size
  image[0x19], image[0x1A] = size & 0xFF, size >> 8
  Bytes.new(image.size) { |i| image[i].to_u8 }
end

# Channel A plays *commands*; B and C have empty lines (0x81) for as many interrupts of the delay as A's
# lines take, as the streams of one pattern must (the player only looks for the 0xFF end in channel A).
private def solo(commands : Array(Int32)) : Array(Array(Int32))
  lines = 0
  length = 1
  at = 0
  while at < commands.size
    byte = commands[at]
    case byte
    when 0x00..0x5F, 0x80, 0x81 then lines += length
    when 0xA1..0xE0             then length = byte - 0xA0
    when 0x83..0x8E             then at += 1
    end
    at += 1
  end
  [commands, Array.new(lines, 0x81), Array.new(lines, 0x81)]
end

private def frame_clocks(frames : Int) : Int64
  Tunes::Formats::STC.frame_time(frames.to_i64)
end

private def at_frame(song : Tunes::Song, frame : Int) : Array({Int32, Int32})
  time = frame_clocks(frame)
  song.writes.select { |write| write.time == time }.map { |write| {write.reg.to_i32, write.value.to_i32} }
end

private def info(song : Tunes::Song, label : String) : String?
  song.info.find { |item| item.label == label }.try(&.value)
end

describe Tunes::Formats::STC do
  describe "the note table" do
    it "has the 96 Sound Tracker periods" do
      table = Tunes::Formats::STC::NOTE_TABLE
      table.size.should eq(96)
      {table[0], table[11], table[12], table[48], table[95]}.should eq({0xEF8, 0x7E0, 0x77C, 0x0EF, 0x00F})
    end
  end

  describe "the header" do
    it "reads the delay, the position count and the 18-byte name" do
      data = stc_module([solo([0x61, 0x0C])], positions: [{1, 0}, {1, 0}, {1, 0}], delay: 4,
        name: "ABCDEFGHIJKLMNOPQR")
      data[0].should eq(4)
      song = Tunes::Formats::STC.parse(data)
      info(song, "Delay").should eq("4")
      info(song, "Positions").should eq("3")
      info(song, "Title").should eq("ABCDEFGHIJKLMNOPQR")
      info(song, "Name field").should be_nil
      song.info.find! { |item| item.label == "Chip clock" }.assumed.should be_true
    end

    it "shows no title for a program name, and the program name as such" do
      song = Tunes::Formats::STC.parse(stc_module([solo([0x61, 0x0C])]))
      info(song, "Title").should eq("")
      info(song, "Name field").should eq("SONG BY ST COMPILE")
    end

    it "adds the two bytes of the size field to the title when they are text and not the file size" do
      song = Tunes::Formats::STC.parse(stc_module([solo([0x61, 0x0C])], name: "ABCDEFGHIJKLMNOPQR",
        size_field: 'S'.ord | ('T'.ord << 8)))
      info(song, "Title").should eq("ABCDEFGHIJKLMNOPQRST")
    end

    it "takes the title and author from the compiler text before the pattern table" do
      text = "SOUND TRACKER COMPILATION OF " + "MY TUNE   " + " BY " + "SOMEONE     "
      data = stc_module([solo([0x61, 0x0C])], id_block: text)
      Tunes::Formats::STC.identifier?(data).should be_true
      song = Tunes::Formats::STC.parse(data)
      info(song, "Title").should eq("MY TUNE")
      info(song, "Author").should eq("SOMEONE")
    end

    it "puts the compiler text first when the name field holds a different title" do
      text = "KSA SOFTWARE COMPILATION OF " + "OTHER NAME"
      song = Tunes::Formats::STC.parse(stc_module([solo([0x61, 0x0C])], name: "ABCDEFGHIJKLMNOPQR", id_block: text))
      info(song, "Title").should eq("OTHER NAME (ABCDEFGHIJKLMNOPQR)")
    end
  end

  describe "playing a note" do
    it "writes the period, the mixer and the amplitude, and ends at the end of the last position" do
      song = Tunes::Formats::STC.parse(stc_module([solo([0x61, 0x0C])]))
      # Note 12 is 0x77C. The sample line has b1 bit 7 set: noise A off (R7 bit 3). B and C rest.
      at_frame(song, 0).should eq([{0, 0x7C}, {1, 0x07}, {7, 0x08}, {8, 15}])
      song.length_clocks.should eq(frame_clocks(1))
      song.loop_clocks.should eq(0)
      song.chip_clock_hz.should eq(1_773_400)
      info(song, "Interrupts").should eq("1")
    end

    it "holds each line for its line length times the delay" do
      data = stc_module([solo([0x61, 0xA2, 0x0C, 0x0C])], delay: 3)
      song = Tunes::Formats::STC.parse(data)
      info(song, "Interrupts").should eq("12")
      Tunes::Formats::STC.length_interrupts(Tunes::Formats::STC::ModuleFile.new(data)).should eq(12)
      # The second note restarts the sample at frame 6; nothing else changes.
      (1..11).each { |frame| at_frame(song, frame).should be_empty }
    end

    it "plays sample lines 0 to 30, then is silent when the sample has no loop" do
      lines = Array.new(32) { |i| {i % 15 + 1, 0x80, 0} }
      song = Tunes::Formats::STC.parse(stc_module([solo([0x61, 0x0C])], delay: 40,
        samples: {1 => stc_sample(lines)}))
      at_frame(song, 0).should contain({8, 1})
      at_frame(song, 1).should eq([{8, 2}])
      at_frame(song, 30).should eq([{8, 1}])
      # A silent channel sets no mixer bits, so noise A is on again in R7.
      at_frame(song, 31).should eq([{7, 0}, {8, 0}])
      (32..39).each { |frame| at_frame(song, frame).should be_empty }
    end

    it "loops a sample from the line before its loop line, for loop length + 1 lines" do
      lines = Array.new(32) { |i| {i % 15 + 1, 0x80, 0} }
      song = Tunes::Formats::STC.parse(stc_module([solo([0x61, 0x0C])], delay: 40,
        samples: {1 => stc_sample(lines, loop_line: 4, loop_length: 2)}))
      amplitudes = (31..37).map { |frame| at_frame(song, frame).find! { |write| write[0] == 8 }[1] }
      # Lines 3, 4, 5, 3, 4, 5, 3 (amplitude = line + 1).
      amplitudes.should eq([4, 5, 6, 4, 5, 6, 4])
    end
  end

  describe "sample lines" do
    it "adds the deviation when b1 bit 5 is set and sets the noise when b1 bit 7 is clear" do
      sample = stc_sample([{0x2F, 0x25, 0x10}])
      song = Tunes::Formats::STC.parse(stc_module([solo([0x61, 0x0C])], samples: {1 => sample}))
      # 0x77C + 0x210; tone and noise of A on, so R7 stays 0.
      at_frame(song, 0).should eq([{0, 0x8C}, {1, 0x09}, {6, 5}, {8, 15}])
    end

    it "subtracts the deviation when b1 bit 5 is clear, and b1 bit 6 switches the tone off" do
      sample = stc_sample([{0x2F, 0xC0, 0x10}])
      song = Tunes::Formats::STC.parse(stc_module([solo([0x61, 0x0C])], samples: {1 => sample}))
      at_frame(song, 0).should eq([{0, 0x6C}, {1, 0x05}, {7, 0x09}, {8, 15}])
    end

    it "keeps the noise of the last channel in A, B, C order" do
      a = stc_sample([{0x0F, 0x05, 0}])
      b = stc_sample([{0x0F, 0x07, 0}])
      song = Tunes::Formats::STC.parse(stc_module([[[0x61, 0x0C], [0x62, 0x0C], [0x80]]],
        samples: {1 => a, 2 => b}))
      at_frame(song, 0).should contain({6, 7})
    end
  end

  describe "ornaments and transposition" do
    it "adds the ornament line and the position's transposition to the note with an 8-bit sum" do
      ornament = [0, 12, -1]
      song = Tunes::Formats::STC.parse(stc_module([solo([0x71, 0x61, 0x0C])], positions: [{1, 2}], delay: 3,
        ornaments: {1 => ornament}))
      # 12 + 0 + 2 = 14 (0x6B0), 12 + 12 + 2 = 26 (0x358), 12 + 0xFF + 2 = 13 (0x708).
      at_frame(song, 0).should eq([{0, 0xB0}, {1, 0x06}, {7, 0x08}, {8, 15}])
      at_frame(song, 1).should eq([{0, 0x58}, {1, 0x03}])
      at_frame(song, 2).should eq([{0, 0x08}, {1, 0x07}])
    end

    it "limits the note index to 95" do
      song = Tunes::Formats::STC.parse(stc_module([solo([0x61, 0x5F])], positions: [{1, 2}]))
      at_frame(song, 0).should contain({0, 0x0F})
    end
  end

  describe "the envelope" do
    it "writes R11 and the shape, sets bit 4 of the amplitude, and ornament 0x70 switches it off" do
      song = Tunes::Formats::STC.parse(stc_module([solo([0x61, 0x8A, 0x33, 0x0C, 0x70, 0x0C])], delay: 2))
      at_frame(song, 0).should eq([{0, 0x7C}, {1, 0x07}, {7, 0x08}, {8, 31}, {11, 0x33}, {13, 10}])
      at_frame(song, 1).should be_empty
      at_frame(song, 2).should eq([{8, 15}])
      song.writes.none? { |write| write.reg == 12 }.should be_true
    end

    it "writes the shape again for every envelope command, even an equal one" do
      song = Tunes::Formats::STC.parse(stc_module([solo([0x61, 0x8A, 0x33, 0x0C, 0x8A, 0x33, 0x0C])]))
      at_frame(song, 1).should eq([{13, 10}])
    end
  end

  describe "rests and positions" do
    it "silences a channel on 0x80 and keeps it on 0x81" do
      song = Tunes::Formats::STC.parse(stc_module([solo([0x61, 0x0C, 0x81, 0x80])]))
      at_frame(song, 1).should be_empty
      at_frame(song, 2).should eq([{7, 0}, {8, 0}])
      info(song, "Interrupts").should eq("3")
    end

    it "plays every position, then loops to position 0" do
      data = stc_module([solo([0x61, 0x0C]), solo([0x61, 0x18])], positions: [{1, 0}, {2, 0}, {1, 0}])
      song = Tunes::Formats::STC.parse(data)
      # Note 24 is 0x3BE.
      at_frame(song, 1).should eq([{0, 0xBE}, {1, 0x03}])
      at_frame(song, 2).should eq([{0, 0x7C}, {1, 0x07}])
      song.length_clocks.should eq(frame_clocks(3))
      song.loop_clocks.should eq(0)
    end

    it "finds a pattern by its number byte, not by its place in the table" do
      data = stc_module([solo([0x61, 0x0C]), solo([0x61, 0x18])], positions: [{2, 0}])
      at_frame(Tunes::Formats::STC.parse(data), 0).should contain({0, 0xBE})
    end
  end

  describe "identifier?" do
    it "accepts a module built to the layout" do
      Tunes::Formats::STC.identifier?(stc_module([solo([0x61, 0x0C])])).should be_true
    end

    it "rejects a module whose ornament 0 is not all zero" do
      data = stc_module([solo([0x61, 0x0C])])
      ornaments = data[3].to_i32 | (data[4].to_i32 << 8)
      data[ornaments + 5] = 1_u8
      Tunes::Formats::STC.identifier?(data).should be_false
    end

    it "rejects a 55-byte gap that does not hold a compiler text" do
      data = stc_module([solo([0x61, 0x0C])], id_block: "SOMETHING ELSE")
      Tunes::Formats::STC.identifier?(data).should be_false
    end

    it "rejects a module of 0 interrupts (delay 0)" do
      Tunes::Formats::STC.identifier?(stc_module([solo([0x61, 0x0C])], delay: 0)).should be_false
    end

    it "rejects other formats, short data and random bytes" do
      psg = Bytes.new(32) { |i| i < 4 ? "PSG\x1A".byte_at(i) : 0_u8 }
      pt3 = Bytes.new(400) { |i| i < 13 ? "ProTracker 3.".byte_at(i) : (i % 7).to_u8 }
      ym = Bytes.new(64) { |i| i < 4 ? "YM6!".byte_at(i) : 0_u8 }
      [Bytes.empty, Bytes.new(5, 0_u8), psg, pt3, ym].each do |data|
        Tunes::Formats::STC.identifier?(data).should be_false
      end
      random = Random.new(1234)
      200.times do
        Tunes::Formats::STC.identifier?(random.random_bytes(random.rand(7..4000))).should be_false
      end
    end
  end

  describe "parse errors" do
    it "rejects a TurboSound pair" do
      first = stc_module([solo([0x61, 0x0C])])
      tail = "STC!".bytes + [first.size & 0xFF, first.size >> 8] + "STC!".bytes + [first.size & 0xFF, first.size >> 8] +
             "02TS".bytes
      io = IO::Memory.new
      io.write(first)
      io.write(first)
      io.write(Bytes.new(tail.size) { |i| tail[i].to_u8 })
      expect_raises(Tunes::FormatError, /TurboSound/) { Tunes::Formats::STC.parse(io.to_slice) }
    end

    it "rejects data whose last stream has no 0xFF end" do
      data = stc_module([solo([0x61, 0x0C, 0x0C])])
      expect_raises(Tunes::FormatError, /not a Sound Tracker module/) do
        Tunes::Formats::STC.parse(data[0, data.size - 1])
      end
    end
  end
end

describe Tunes::Loader do
  it "picks STC from the content" do
    song = Tunes::Loader.parse(stc_module([solo([0x61, 0x0C])]), "tune.bin")
    song.info.first.value.should eq("STC (Sound Tracker compiled)")
  end
end
