require "spec"
require "../../src/tunes"
require "../../src/tunes/formats/asc"

# Default sample 0: one line that is its own loop (b0 0xC0: loop start and loop end), no tone change,
# b2 0xF8: amplitude 15, noise off, tone on, no envelope.
ASC_SAMPLE = [0xC0, 0x00, 0xF8]
# Default ornament 0: one line that is its own loop, no noise or note change.
ASC_ORNAMENT = [0xC0, 0x00]

# An ASC Sound Master 1.x module laid out as documentation/file_formats/ay_music/asc.md says: the 9-byte header,
# the position list, the optional 63-byte text, the pattern table, the pattern data, the sample table
# with the samples, then the ornament table with the ornaments. *patterns* is one entry per pattern,
# each with the command bytes of channel A, B and C; every channel gets the 0xFF end. Sample and
# ornament slots that are not given point to number 0.
private def asc_module(patterns : Array(Array(Array(Int32))), positions : Array(Int32) = [0],
                       loop_position : Int32 = 0, delay : Int32 = 1, text : String? = nil,
                       samples : Hash(Int32, Array(Int32)) = {} of Int32 => Array(Int32),
                       ornaments : Hash(Int32, Array(Int32)) = {} of Int32 => Array(Int32)) : Bytes
  samples = {0 => ASC_SAMPLE}.merge(samples)
  ornaments = {0 => ASC_ORNAMENT}.merge(ornaments)
  image = [delay, loop_position, 0, 0, 0, 0, 0, 0, positions.size] + positions
  image.concat(text.ljust(63).chars.map(&.ord)) if text
  patterns_at = image.size
  table = [] of Int32
  body = [] of Int32
  patterns.each do |pattern|
    pattern.each do |stream|
      table << patterns.size * 6 + body.size
      body.concat(stream + [0xFF])
    end
  end
  table.each { |offset| image.concat([offset & 0xFF, offset >> 8]) }
  image.concat(body)
  samples_at = image.size
  image.concat(pointer_table(samples))
  ornaments_at = image.size
  image.concat(pointer_table(ornaments))
  {patterns_at => 2, samples_at => 4, ornaments_at => 6}.each do |value, offset|
    image[offset] = value & 0xFF
    image[offset + 1] = value >> 8
  end
  Bytes.new(image.size) { |i| image[i].to_u8 }
end

# 32 offsets from the start of the table, then the items in number order.
private def pointer_table(items : Hash(Int32, Array(Int32))) : Array(Int32)
  offsets = {} of Int32 => Int32
  data = [] of Int32
  items.keys.sort!.each do |number|
    offsets[number] = 64 + data.size
    data.concat(items[number])
  end
  table = (0...32).flat_map do |number|
    offset = offsets[number]? || offsets[0]
    [offset & 0xFF, offset >> 8]
  end
  table + data
end

# The same module as ASC Sound Master 0.x stores it: no loop byte, and the three pointers one lower.
private def version0(bytes : Bytes) : Bytes
  older = Bytes.new(bytes.size - 1)
  older[0] = bytes[0]
  bytes[2..].copy_to(older[1, bytes.size - 2])
  3.times do |i|
    at = 1 + i * 2
    value = (older[at].to_i32 | (older[at + 1].to_i32 << 8)) - 1
    older[at] = (value & 0xFF).to_u8
    older[at + 1] = (value >> 8).to_u8
  end
  older
end

# Channel A plays *lines*; B and C are off (0x5F) for as many lines. Each line is one interrupt.
private def channel_a(lines : Array(Array(Int32))) : Array(Array(Int32))
  rests = Array.new(lines.size, 0x5F)
  [lines.flatten, rests, rests.dup]
end

# Sample 0, ornament 0, volume 15 without envelope, then *extra* and *note*.
private def note_line(note : Int32 = 0x00, extra : Array(Int32) = [] of Int32) : Array(Int32)
  [0xA0, 0xC0, 0xEF] + extra + [note]
end

private def frame_clocks(frames : Int) : Int64
  Tunes::Formats::ASC.frame_time(frames.to_i64)
end

private def at_frame(song : Tunes::Song, frame : Int) : Array({Int32, Int32})
  time = frame_clocks(frame)
  song.writes.select { |write| write.time == time }.map { |write| {write.reg.to_i32, write.value.to_i32} }
end

private def register(song : Tunes::Song, frames : Range, reg : Int32) : Array(Int32?)
  frames.map { |frame| at_frame(song, frame).find { |written, _| written == reg }.try(&.last) }
end

# The period of channel A after interrupt *frame*, or nil when neither R0 nor R1 was written then.
private def period(song : Tunes::Song, frame : Int) : Int32?
  return unless at_frame(song, frame).any? { |reg, _| reg <= 1 }
  time = frame_clocks(frame)
  low = song.writes.reverse_each.find! { |write| write.time <= time && write.reg == 0 }.value.to_i32
  high = song.writes.reverse_each.find! { |write| write.time <= time && write.reg == 1 }.value.to_i32
  low | (high << 8)
end

describe Tunes::Formats::ASC do
  describe "playing a note" do
    it "writes the period, the mixer and the amplitude, and nothing the chip already has" do
      song = Tunes::Formats::ASC.parse(asc_module([channel_a([note_line, [0x56]])]))
      # Note 0 of the ASM table is 0xEDC. Sample b2 0xF8 switches the noise of channel A off (R7 bit 3);
      # amplitude 15 at volume 15 is (15 * 16) >> 4 = 15.
      at_frame(song, 0).should eq([{0, 0xDC}, {1, 0x0E}, {7, 0x08}, {8, 15}])
      at_frame(song, 1).should be_empty
      song.chip_count.should eq(1)
      song.chip_clock_hz.should eq(1_773_400)
    end

    it "ends when channel A reaches the 0xFF of the last position, delay interrupts per line" do
      Tunes::Formats::ASC.parse(asc_module([channel_a([note_line, [0x56]])])).length_clocks.should eq(frame_clocks(2))
      song = Tunes::Formats::ASC.parse(asc_module([channel_a([note_line, [0x56]])], delay: 3))
      song.length_clocks.should eq(frame_clocks(6))
      song.writes.all? { |write| write.time < song.length_clocks }.should be_true
    end

    it "takes a new delay from 0xF4, for the line that sets it" do
      song = Tunes::Formats::ASC.parse(asc_module([channel_a([note_line, [0xF4, 3, 0x56], [0x56]])]))
      song.length_clocks.should eq(frame_clocks(1 + 3 + 3))
    end

    it "keeps a line for the number of lines set by 0x60-0x9F plus one" do
      pattern = [[0x62] + note_line + [0x56], [0x62, 0x5F, 0x5F], [0x62, 0x5F, 0x5F]]
      Tunes::Formats::ASC.parse(asc_module([pattern])).length_clocks.should eq(frame_clocks(6))
    end

    it "scales the amplitude by the channel volume, (amplitude * (volume + 1)) >> 4" do
      song = Tunes::Formats::ASC.parse(asc_module([channel_a([[0xA0, 0xC0, 0xE7, 0x00]])]))
      register(song, 0..0, 8).should eq([(15 * 8) >> 4])
    end
  end

  describe "the note table" do
    it "has the 86 periods of the ASM table" do
      table = Tunes::Formats::ASC::NOTE_TABLE
      table.size.should eq(0x56)
      {table[0], table[12], table[0x55]}.should eq({0xEDC, 0x76E, 0x01C})
      song = Tunes::Formats::ASC.parse(asc_module([channel_a([note_line(0x0C)])]))
      period(song, 0).should eq(0x76E)
    end
  end

  describe "samples and ornaments" do
    it "accumulates the tone change of every sample line" do
      sample = {0 => [0xC0, 0x02, 0xF8]}
      song = Tunes::Formats::ASC.parse(asc_module([channel_a([note_line, [0x56], [0x56]])], samples: sample))
      (0..2).map { |frame| period(song, frame) }.should eq([0xEDE, 0xEE0, 0xEE2])
    end

    it "accumulates the note change of every ornament line, looping at the loop line" do
      ornament = {1 => [0x80, 12, 0x40, 0xF4]}
      lines = [[0xA0, 0xC1, 0xEF, 0x00], [0x56], [0x56]]
      song = Tunes::Formats::ASC.parse(asc_module([channel_a(lines)], ornaments: ornament))
      (0..2).map { |frame| period(song, frame) }.should eq([0x76E, 0xEDC, 0x76E])
    end

    it "sets the noise from the 0xF0 base plus the sample's noise change while the noise is on" do
      sample = {0 => [0xC3, 0x00, 0xF0]}
      lines = [[0xA0, 0xC0, 0xEF, 0xF0, 5, 0x00], [0x56]]
      song = Tunes::Formats::ASC.parse(asc_module([channel_a(lines)], samples: sample))
      register(song, 0..1, 6).should eq([8, 11])
    end

    it "plays the line after the loop once 0x5E breaks the loop, then is silent after the last line" do
      sample = {0 => [0xC0, 0x00, 0xF8, 0x20, 0x00, 0x58]}
      song = Tunes::Formats::ASC.parse(asc_module([channel_a([note_line, [0x5E], [0x56], [0x56]])], samples: sample))
      register(song, 0..3, 8).should eq([15, nil, 5, 0])
      register(song, 3..3, 7).should eq([0])
    end

    it "keeps the sample running when 0xF1 forbids its start" do
      sample = {0 => [0xC0, 0x01, 0xF8]}
      lines = [note_line, [0xF1, 0x00]]
      song = Tunes::Formats::ASC.parse(asc_module([channel_a(lines)], samples: sample))
      (0..1).map { |frame| period(song, frame) }.should eq([0xEDD, 0xEDE])
    end
  end

  describe "amplitude slide (0xFB)" do
    it "with bit 5 clear raises the amplitude by 1 every period interrupts" do
      sample = {0 => [0xC0, 0x00, 0x88]}
      pattern = [[0x63] + note_line(0x00, [0xFB, 0x02]), [0x63, 0x5F], [0x63, 0x5F]]
      song = Tunes::Formats::ASC.parse(asc_module([pattern], samples: sample))
      register(song, 0..3, 8).should eq([8, 9, nil, 10])
    end

    it "with bit 5 set lowers it with the period counted as the reference player does" do
      # 0x3F gives the counter value 0x09: a fall every interrupt.
      sample = {0 => [0xC0, 0x00, 0x88]}
      pattern = [[0x63] + note_line(0x00, [0xFB, 0x3F]), [0x63, 0x5F], [0x63, 0x5F]]
      song = Tunes::Formats::ASC.parse(asc_module([pattern], samples: sample))
      register(song, 0..3, 8).should eq([7, 6, 5, 4])
    end
  end

  describe "the envelope" do
    it "takes the low byte of its period after the note, changes it by the sample and sets the shape" do
      # 0xE0: volume 15, envelope on. Sample b2 0xFA: noise off, envelope allowed; b0 0xC1: +1 to R11.
      sample = {0 => [0xC1, 0x00, 0xFA]}
      lines = [[0xA0, 0xC0, 0xE0, 0xF8, 0x00, 0x40], [0x56]]
      song = Tunes::Formats::ASC.parse(asc_module([channel_a(lines)], samples: sample))
      at_frame(song, 0).should eq([{0, 0xDC}, {1, 0x0E}, {7, 0x08}, {8, 31}, {11, 0x41}, {13, 8}])
      at_frame(song, 1).should eq([{11, 0x42}])
    end

    it "sets shapes 10, 12 and 14 with 0xFA, 0xFC and 0xFE" do
      [{0xFA, 10}, {0xFC, 12}, {0xFE, 14}].each do |command, shape|
        song = Tunes::Formats::ASC.parse(asc_module([channel_a([note_line(0x00, [command])])]))
        register(song, 0..0, 13).should eq([shape])
      end
    end
  end

  describe "tone slides" do
    it "0xF6 n adds n * 16 to the slide every interrupt; the period moves by the slide / 16" do
      pattern = [[0x62] + note_line(0x00, [0xF6, 16]), [0x62, 0x5F], [0x62, 0x5F]]
      song = Tunes::Formats::ASC.parse(asc_module([pattern]))
      (0..2).map { |frame| period(song, frame) }.should eq([0xEDC, 0xEEC, 0xEFC])
    end

    it "0xF5 slides the other way" do
      pattern = [[0x61] + note_line(0x00, [0xF5, 16]), [0x61, 0x5F], [0x61, 0x5F]]
      song = Tunes::Formats::ASC.parse(asc_module([pattern]))
      (0..1).map { |frame| period(song, frame) }.should eq([0xEDC, 0xECC])
    end

    it "stops the slide, keeping what it reached, when the channel reads its next line" do
      lines = [note_line(0x00, [0xF6, 16]), [0x56], [0x56]]
      song = Tunes::Formats::ASC.parse(asc_module([channel_a(lines)]))
      (0..2).map { |frame| period(song, frame) }.should eq([0xEDC, 0xEEC, nil])
    end

    it "0xF9 glides from the previous note to the new one in the given number of interrupts" do
      pattern = [note_line(0x0C) + [0x64, 0xF9, 4, 0x00], [0x5F, 0x64, 0x5F], [0x5F, 0x64, 0x5F]]
      song = Tunes::Formats::ASC.parse(asc_module([pattern]))
      # 0x76E - 0xEDC = -1902, times 16 = -30432, a step of 7608 per interrupt.
      (1..5).map { |frame| period(song, frame) }.should eq([nil, 0x94A, 0xB25, 0xD01, 0xEDC])
    end

    it "0xF7 counts the running slide in and does not restart the sample" do
      sample = {0 => [0xC0, 0x01, 0xF8]}
      pattern = [[0x61] + note_line(0x0C, [0xF6, 16]) + [0x63, 0xF7, 2, 0x00],
                 [0x61, 0x5F, 0x63, 0x5F], [0x61, 0x5F, 0x63, 0x5F]]
      song = Tunes::Formats::ASC.parse(asc_module([pattern], samples: sample))
      # Frames 0-1: note 0x0C (0x76E), tone change +1 per interrupt, slide 0 then 256 (16 periods).
      # Frame 2: the slide is 512 (32 periods), so the glide covers 0x76E + 32 - 0xEDC = -1870, times 16
      # = -29920, in 2 steps of 14960, starting from -29920; the sample goes on (+3, +4, +5, +6).
      (0..5).map { |frame| period(song, frame) }.should eq([0x76F, 0x780, 0x791, 0xB39, 0xEE1, 0xEE2])
    end
  end

  describe "positions" do
    it "gives the length of all positions and the start of the loop position" do
      patterns = [channel_a([note_line, [0x56]]), channel_a([note_line(0x0C)])]
      song = Tunes::Formats::ASC.parse(asc_module(patterns, [0, 1], 1))
      song.length_clocks.should eq(frame_clocks(3))
      song.loop_clocks.should eq(frame_clocks(2))
      period(song, 2).should eq(0x76E)
    end

    it "starts the loop at 0 for loop position 0" do
      Tunes::Formats::ASC.parse(asc_module([channel_a([note_line])])).loop_clocks.should eq(0_i64)
    end

    it "counts the same length without playing as the player plays" do
      lines = [[0x61] + note_line, [0xF4, 2, 0x56], [0x56]]
      patterns = [channel_a(lines), channel_a([note_line(0x0C), [0xF4, 5, 0x56]])]
      bytes = asc_module(patterns, [0, 1, 0], 1)
      song = Tunes::Formats::ASC.parse(bytes)
      frames, loop_frame = Tunes::Formats::ASC.length(bytes)
      frame_clocks(frames).should eq(song.length_clocks)
      frame_clocks(loop_frame).should eq(song.loop_clocks)
    end
  end

  describe "versions" do
    it "plays an ASC Sound Master 0.x module, which has no loop byte, the same way" do
      bytes = asc_module([channel_a([note_line, [0x56]])])
      newer = Tunes::Formats::ASC.parse(bytes)
      older = Tunes::Formats::ASC.parse(version0(bytes))
      triples = ->(song : Tunes::Song) { song.writes.map { |write| {write.time, write.reg, write.value} } }
      triples.call(older).should eq(triples.call(newer))
      version = ->(song : Tunes::Song) { song.info.find! { |item| item.label == "Sound Master version" }.value }
      version.call(older).should eq("0.x (no loop position byte)")
      version.call(newer).should eq("1.x or 2.x (loop position byte)")
    end

    it "plays a module given its version even when the end of it is cut off" do
      bytes = asc_module([channel_a([note_line])], ornaments: {31 => [0xC0, 0x00]})
      cut = bytes[0, bytes.size - 2]
      Tunes::Formats::ASC.identifier?(cut).should be_false
      Tunes::Formats::ASC.parse(cut, 1).length_clocks.should eq(frame_clocks(1))
    end
  end

  describe "identification" do
    it "knows both versions by their layout" do
      bytes = asc_module([channel_a([note_line])])
      Tunes::Formats::ASC.identifier?(bytes).should be_true
      Tunes::Formats::ASC.identifier?(version0(bytes)).should be_true
      Tunes::Formats::ASC.identifier?(asc_module([channel_a([note_line])], text: "ASM COMPILATION OF X")).should be_true
    end

    it "does not take a module whose length counts to 0 interrupts" do
      bytes = asc_module([channel_a([[] of Int32])])
      Tunes::Formats::ASC.identifier?(bytes).should be_false
    end

    it "does not take a module whose first sample does not follow the sample table" do
      bytes = asc_module([channel_a([note_line])])
      samples = bytes[4].to_i32 | (bytes[5].to_i32 << 8)
      bytes[samples] = 0x42_u8
      Tunes::Formats::ASC.identifier?(bytes).should be_false
    end

    it "does not take other data" do
      Tunes::Formats::ASC.identifier?(Bytes.new(0)).should be_false
      Tunes::Formats::ASC.identifier?(Bytes.new(500, 0_u8)).should be_false
      Tunes::Formats::ASC.identifier?(Bytes.new(500, 0xFF_u8)).should be_false
      random = Random.new(42)
      200.times { Tunes::Formats::ASC.identifier?(random.random_bytes(2000)).should be_false }
    end

    it "does not take the headers of the other formats" do
      headers = ["PSG\x1A", "ZXAYEMUL", "Vgm ", "YM5!LeOnArD!", "ay", "ym", "ProTracker 3.5 compilation of "]
      headers.each do |header|
        bytes = Bytes.new(600, 0_u8)
        header.to_slice.copy_to(bytes)
        Tunes::Formats::ASC.identifier?(bytes).should be_false
      end
    end
  end

  describe "errors" do
    it "rejects data that is not a module" do
      expect_raises(Tunes::FormatError, /not an ASC/) { Tunes::Formats::ASC.parse(Bytes.new(100)) }
    end

    it "rejects a module whose pattern data points outside it" do
      bytes = asc_module([channel_a([note_line])])
      table = bytes[2].to_i32 | (bytes[3].to_i32 << 8)
      bytes[table + 1] = 0xF0_u8
      expect_raises(Tunes::FormatError, /outside the module/) { Tunes::Formats::ASC.parse(bytes, 1) }
    end

    it "rejects a portamento of 0 interrupts" do
      bytes = asc_module([channel_a([note_line(0x00, [0xF9, 0])])])
      expect_raises(Tunes::FormatError, /portamento/) { Tunes::Formats::ASC.parse(bytes, 1) }
    end
  end

  describe "information" do
    it "lists the title and author of the text block and the assumed clock and rate" do
      text = "ASM COMPILATION OF " + "Tune".ljust(20) + " BY " + "Me"
      song = Tunes::Formats::ASC.parse(asc_module([channel_a([note_line])], delay: 3, text: text))
      items = song.info.map { |item| {item.label, item.value, item.assumed} }
      items.should contain({"Format", "ASC (ASC Sound Master)", false})
      items.should contain({"Title", "Tune", false})
      items.should contain({"Author", "Me", false})
      items.should contain({"Delay", "3", false})
      items.should contain({"Player frequency", "50 Hz", true})
      items.should contain({"Chip clock", "1773400 Hz", true})
    end

    it "has no title or author without the text block" do
      song = Tunes::Formats::ASC.parse(asc_module([channel_a([note_line])]))
      song.info.map(&.label).should_not contain("Title")
    end
  end
end

describe Tunes::Loader do
  it "picks ASC from the content" do
    song = Tunes::Loader.parse(asc_module([channel_a([note_line])]), "tune.bin")
    song.info.first.value.should eq("ASC (ASC Sound Master)")
  end

  it "reads a module the ASC finder rejects by its name: .asc as version 1, .as0 as version 0" do
    bytes = asc_module([channel_a([note_line])], ornaments: {31 => [0xC0, 0x00]})
    cut = bytes[0, bytes.size - 2]
    version = ->(song : Tunes::Song) { song.info.find! { |item| item.label == "Sound Master version" }.value }
    version.call(Tunes::Loader.parse(cut, "TUNE.ASC")).should eq("1.x or 2.x (loop position byte)")
    older = version0(bytes)
    version.call(Tunes::Loader.parse(older[0, older.size - 2], "tune.as0")).should eq("0.x (no loop position byte)")
    expect_raises(Tunes::FormatError, /tune.bin: not a supported music file/) do
      Tunes::Loader.parse(cut, "tune.bin")
    end
  end
end
