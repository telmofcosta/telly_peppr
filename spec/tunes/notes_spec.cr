require "spec"
require "../../src/tunes"

private def write(time : Int64, reg : Int32, value : Int32, chip : Int32 = 0) : Tunes::Write
  Tunes::Write.new(time, chip.to_u8, reg.to_u8, value.to_u8)
end

private def notes_of(writes : Array(Tunes::Write), length : Int64 = 1000_i64, chips : Int32 = 1)
  Tunes::Notes.extract(Tunes::Song.new(writes, Spectrum::Audio::AY::CLOCK_HZ, chips, length, [] of Tunes::InfoItem))
end

# Channel A tone of period 100, full volume.
private def tone_a(time : Int64 = 0_i64, chip : Int32 = 0) : Array(Tunes::Write)
  [write(time, 0, 100, chip), write(time, 1, 0, chip), write(time, 8, 15, chip), write(time, 7, 0x3E, chip)]
end

# Volume 0x10 is "under envelope"; mixer 0x3F has tone and noise off.
private def buzzer(shape : Int32, period : Int32)
  notes_of([write(0_i64, 11, period & 0xFF), write(0_i64, 12, period >> 8), write(0_i64, 13, shape),
            write(0_i64, 8, 0x10), write(0_i64, 7, 0x3F)])
end

describe Tunes::Notes do
  it "makes a tone note from the period, with the pitch of clock/(16*TP)" do
    notes = notes_of(tone_a, 5000_i64)
    notes.size.should eq(1)
    note = notes[0]
    note.kind.should eq(Tunes::Notes::Kind::Tone)
    {note.chip, note.channel, note.start, note.stop}.should eq({0, 0, 0_i64, 5000_i64})
    note.divisor.should eq(1600)
    note.frequency.should be_close(Spectrum::Audio::AY::CLOCK_HZ / 1600.0, 1e-9)
    note.midi.should be_close(85.0, 0.01) # 1108.4 Hz is C#6
    note.volume.should eq(1.0_f32)
  end

  it "takes the volume from the AY volume table" do
    notes = notes_of([write(0_i64, 0, 100), write(0_i64, 8, 8), write(0_i64, 7, 0x3E)])
    notes[0].volume.should eq(Spectrum::Audio::AY::DAC_TABLE[8])
  end

  it "makes no note for volume 0 or for a channel switched off in the mixer" do
    notes_of([write(0_i64, 0, 100), write(0_i64, 8, 0), write(0_i64, 7, 0x3E)]).should be_empty
    notes_of([write(0_i64, 0, 100), write(0_i64, 8, 15), write(0_i64, 7, 0x3F)]).should be_empty
  end

  it "ends the note when the volume goes to 0 and starts another when it returns" do
    notes = notes_of(tone_a + [write(100_i64, 8, 0), write(300_i64, 8, 15)])
    notes.map { |note| {note.start, note.stop} }.should eq([{0_i64, 100_i64}, {300_i64, 1000_i64}])
  end

  it "starts a new note when the period changes" do
    notes = notes_of(tone_a + [write(200_i64, 0, 50)])
    notes.map { |note| {note.start, note.stop, note.divisor} }.should eq(
      [{0_i64, 200_i64, 1600_i64}, {200_i64, 1000_i64, 800_i64}])
  end

  it "keeps one note when only the volume changes, at the loudest it reached" do
    notes = notes_of([write(0_i64, 0, 100), write(0_i64, 8, 8), write(0_i64, 7, 0x3E), write(100_i64, 8, 15),
                      write(200_i64, 8, 4)])
    notes.size.should eq(1)
    notes[0].volume.should eq(1.0_f32)
    notes[0].stop.should eq(1000_i64)
  end

  it "reads the period from 12 bits and the register values the chip keeps" do
    notes = notes_of([write(0_i64, 0, 0x34), write(0_i64, 1, 0xF1), write(0_i64, 8, 0xF), write(0_i64, 7, 0x3E)])
    notes[0].divisor.should eq(16 * 0x134)
  end

  it "counts period 0 as period 1, as the chip does" do
    notes_of([write(0_i64, 8, 15), write(0_i64, 7, 0x3E)])[0].divisor.should eq(16)
  end

  it "makes no note for writes that are overwritten at the same time" do
    notes_of(tone_a + [write(0_i64, 8, 0)]).should be_empty
  end

  it "uses the last of several writes at one time" do
    notes_of(tone_a + [write(100_i64, 8, 0), write(100_i64, 8, 15)]).size.should eq(1)
  end

  it "makes a noise note from the noise period" do
    # Mixer 0x37: tone of A off, noise of A on.
    notes = notes_of([write(0_i64, 6, 4), write(0_i64, 8, 15), write(0_i64, 7, 0x37)])
    notes.size.should eq(1)
    notes[0].kind.should eq(Tunes::Notes::Kind::Noise)
    notes[0].divisor.should eq(64)
    notes[0].frequency.should be_close(Spectrum::Audio::AY::CLOCK_HZ / 64.0, 1e-9)
  end

  it "makes both a tone and a noise note when a channel has both on" do
    notes = notes_of([write(0_i64, 0, 100), write(0_i64, 6, 4), write(0_i64, 8, 15), write(0_i64, 7, 0x36)])
    notes.map(&.kind).sort!.should eq([Tunes::Notes::Kind::Tone, Tunes::Notes::Kind::Noise])
  end

  it "takes the sawtooth buzzer pitch from clock/(4096*EP)" do
    [8, 12].each do |shape|
      notes = buzzer(shape, 2)
      notes.size.should eq(1)
      notes[0].kind.should eq(Tunes::Notes::Kind::Buzzer)
      notes[0].divisor.should eq(8192)
      notes[0].frequency.should be_close(Spectrum::Audio::AY::CLOCK_HZ / 8192.0, 1e-9)
      notes[0].volume.should eq(1.0_f32)
    end
  end

  it "takes the triangle buzzer pitch from clock/(8192*EP)" do
    [10, 14].each { |shape| buzzer(shape, 2)[0].divisor.should eq(16384) }
  end

  it "makes no buzzer note for a shape that does not repeat" do
    [0, 4, 7, 9, 11, 13, 15].each { |shape| buzzer(shape, 2).should be_empty }
  end

  it "makes no buzzer note when the envelope is slower than hearing" do
    buzzer(12, 100).should be_empty # 4.3 Hz
  end

  it "makes a tone note, not a buzzer, when the tone of the channel is on" do
    notes = notes_of([write(0_i64, 0, 100), write(0_i64, 11, 2), write(0_i64, 13, 12), write(0_i64, 8, 0x10),
                      write(0_i64, 7, 0x3E)])
    notes.map(&.kind).should eq([Tunes::Notes::Kind::Tone])
  end

  it "keeps the notes of each chip and channel apart" do
    writes = tone_a + tone_a(0_i64, 1) + [write(0_i64, 2, 20, 1), write(0_i64, 9, 15, 1), write(0_i64, 7, 0x3C, 1)]
    notes = notes_of(writes, 1000_i64, 2)
    notes.map { |note| {note.chip, note.channel} }.sort!.should eq([{0, 0}, {1, 0}, {1, 1}])
  end

  it "ends every note at the end of the music and drops writes after it" do
    notes = notes_of(tone_a + [write(2000_i64, 8, 0), write(3000_i64, 8, 15)], 1500_i64)
    notes.map { |note| {note.start, note.stop} }.should eq([{0_i64, 1500_i64}])
  end

  it "gives no notes for a silent song" do
    notes_of([] of Tunes::Write).should be_empty
  end

  describe "beeper" do
    it "makes one note from rising edges at a steady period, with the pitch of clock/period" do
      notes = beeper_notes(pulses([1000] * 5, high: 300))
      notes.size.should eq(1)
      note = notes[0]
      {note.kind, note.chip, note.channel}.should eq({Tunes::Notes::Kind::Beeper, 0, 0})
      {note.start, note.stop, note.divisor}.should eq({0_i64, 5000_i64, 1000_i64})
      note.frequency.should eq(Spectrum::Audio::AY::CLOCK_HZ / 1000.0)
    end

    it "keeps one note when only the pulse width changes" do
      changes = [0, 200, 1000, 1500, 2000, 2800, 3000, 3100].map_with_index { |time, i| {time.to_i64, i.even?} }
      beeper_notes(changes).map { |note| {note.start, note.stop} }.should eq([{0_i64, 3000_i64}])
    end

    it "starts a new note, at the shared edge, when the period moves more than a quarter tone" do
      notes = beeper_notes(pulses([1000, 1000, 1000, 1100, 1100, 1100]))
      notes.map { |note| {note.start, note.stop, note.divisor} }.should eq([{0_i64, 3000_i64, 1000_i64},
                                                                            {3000_i64, 6300_i64, 1100_i64}])
    end

    it "keeps one note for a period within a quarter tone" do
      beeper_notes(pulses([1000, 1000, 1025, 1000])).size.should eq(1)
    end

    it "makes no note for a single period, such as a drum click" do
      beeper_notes(pulses([555])).should be_empty
    end

    it "ends a note at a gap slower than hearing" do
      gap = (Spectrum::Audio::AY::CLOCK_HZ / Tunes::Notes::MIN_BUZZER_HZ).to_i + 1
      notes = beeper_notes(pulses([1000, 1000, gap, 1000, 1000]))
      notes.map { |note| {note.start, note.stop} }.should eq([{0_i64, 2000_i64}, {2000_i64 + gap, 4000_i64 + gap}])
    end

    it "leaves out the edges after the end of the music" do
      beeper_notes(pulses([1000] * 5), length: 3500_i64).map(&.stop).should eq([3000_i64])
    end

    it "puts the beeper notes among the AY notes in order of start" do
      song = Tunes::Song.new(tone_a(2500_i64), Spectrum::Audio::AY::CLOCK_HZ, 1, 10_000_i64, [] of Tunes::InfoItem,
        beeper: pulses([1000] * 5))
      Tunes::Notes.extract(song).map { |note| {note.kind, note.start} }.should eq(
        [{Tunes::Notes::Kind::Beeper, 0_i64}, {Tunes::Notes::Kind::Tone, 2500_i64}])
    end
  end
end

# Beeper changes: high at 0 and after each of *periods*, low *high* chip clocks after each rise.
private def pulses(periods : Array(Int32), high : Int32 = 100) : Array({Int64, Bool})
  rise = 0_i64
  changes = [{0_i64, true}, {high.to_i64, false}]
  periods.each do |period|
    rise += period
    changes << {rise, true} << {rise + high, false}
  end
  changes
end

private def beeper_notes(changes : Array({Int64, Bool}), length : Int64 = 1_000_000_i64) : Array(Tunes::Notes::Note)
  song = Tunes::Song.new(Array(Tunes::Write).new, Spectrum::Audio::AY::CLOCK_HZ, 1, length, [] of Tunes::InfoItem,
    beeper: changes)
  Tunes::Notes.extract(song)
end

private def note(start : Int64, stop : Int64, period : Int32 = 100) : Tunes::Notes::Note
  Tunes::Notes::Note.new(0, 0, Tunes::Notes::Kind::Tone, start, stop, 16_i64 * period, 1.0_f32,
    Spectrum::Audio::AY::CLOCK_HZ)
end

private def starts(index : Tunes::Notes::Index, from : Int64, to : Int64) : Array(Int64)
  found = Array(Int64).new
  index.each_between(from, to) { |item| found << item.start }
  found
end

describe Tunes::Notes::Index do
  it "gives the notes shown in the stretch, including one that started before it" do
    notes = [note(0_i64, 1000_i64), note(100_i64, 150_i64), note(200_i64, 250_i64), note(300_i64, 350_i64)]
    index = Tunes::Notes::Index.new(notes)
    starts(index, 160_i64, 210_i64).should eq([0_i64, 200_i64])
    starts(index, 120_i64, 210_i64).should eq([0_i64, 100_i64, 200_i64])
    starts(index, 0_i64, 1_i64).should eq([0_i64])
  end

  it "leaves out notes that ended before the stretch and starts at or after its end" do
    notes = [note(0_i64, 50_i64), note(100_i64, 150_i64), note(200_i64, 250_i64)]
    index = Tunes::Notes::Index.new(notes)
    starts(index, 150_i64, 200_i64).should be_empty # the stop is exclusive and so is the end
    starts(index, 150_i64, 201_i64).should eq([200_i64])
  end

  it "counts the hold as part of a note" do
    notes = [note(0_i64, 10_i64), note(500_i64, 510_i64)]
    starts(Tunes::Notes::Index.new(notes), 50_i64, 60_i64).should be_empty
    starts(Tunes::Notes::Index.new(notes, 100_i64), 50_i64, 60_i64).should eq([0_i64])
  end

  it "gives the same notes as looking at all of them" do
    notes = (0...200).map { |i| note(i * 37_i64, i * 37_i64 + (i % 7) * 90_i64 + 5) }
    index = Tunes::Notes::Index.new(notes, 30_i64)
    [{0_i64, 500_i64}, {1000_i64, 1300_i64}, {7000_i64, 9000_i64}, {7400_i64, 7401_i64}].each do |first, last|
      wanted = notes.select { |item| item.start < last && item.shown_stop(30_i64) > first }.map(&.start)
      starts(index, first, last).should eq(wanted)
    end
  end

  it "gives nothing for no notes" do
    starts(Tunes::Notes::Index.new([] of Tunes::Notes::Note), 0_i64, 100_i64).should be_empty
  end
end

describe Tunes::Notes::Note do
  it "ends at the hold when the note is shorter, and at its own stop when longer" do
    short = Tunes::Notes::Note.new(0, 0, Tunes::Notes::Kind::Tone, 100_i64, 110_i64, 1600_i64, 1.0_f32, 1_773_400)
    short.shown_stop(50_i64).should eq(150_i64)
    short.shown_stop(5_i64).should eq(110_i64)
  end
end
