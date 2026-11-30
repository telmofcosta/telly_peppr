# The notes of a song, for the piano roll: what each channel of each chip
# sounds, as stretches of time with a pitch.
#
# A note ends, and the next one starts, when the sound source or its period
# changes. A change of volume inside a note only raises the note's volume to the
# loudest it reached. Fast arpeggios therefore give many short notes; the
# display decides how long to show them.
#
# The beeper has no pitch register: a tune makes a pitch by timing its changes.
# Its notes are worked out from those times (`beeper_notes`), so they are an
# estimate.
module Tunes::Notes
  enum Kind
    # The tone generator of the channel.
    Tone
    # The envelope generator used as the sound: a repeating shape at an audible
    # rate, with the channel's tone and noise both off.
    Buzzer
    # The noise generator.
    Noise
    # The Spectrum beeper (chip 0, channel 0), with the pitch worked out from the time between
    # its rising edges.
    Beeper
  end

  class Note
    getter chip : Int32
    getter channel : Int32
    getter kind : Kind
    # Chip clocks since the start of the song.
    getter start : Int64
    property stop : Int64
    # Divisor of the chip clock that gives the frequency: 16·TP for a tone,
    # 16·NP for noise, 4096·EP (sawtooth) or 8192·EP (triangle) for a buzzer,
    # the average period in chip clocks for the beeper.
    getter divisor : Int64
    # 0.0 to 1.0, from the AY volume table; 1.0 under an envelope.
    property volume : Float32
    getter frequency : Float64

    def initialize(@chip : Int32, @channel : Int32, @kind : Kind, @start : Int64, @stop : Int64, @divisor : Int64,
                   @volume : Float32, clock_hz : Int32)
      @frequency = clock_hz.to_f64 / @divisor
    end

    # Where the note ends once it is drawn at least *hold* long, so a very short note (one frame of
    # an arpeggio) can still be seen.
    def shown_stop(hold : Int64) : Int64
      {@stop, @start + hold}.max
    end

    # MIDI note number as a fraction (69 is A at 440 Hz). Noise has no pitch,
    # but its frequency is placed on the same scale so noises can be ordered.
    def midi : Float64
      69.0 + 12.0 * Math.log2(@frequency / 440.0)
    end
  end

  # An envelope slower than this is a volume sweep, not a sound of its own:
  # 20 Hz is the usual lower edge of hearing. A display choice, not a chip fact.
  MIN_BUZZER_HZ = 20.0

  # Envelope shapes that repeat (continue set, hold clear), with the number of
  # envelope steps in one audible cycle: 16 for a sawtooth, 32 for a triangle.
  # (Datasheet: step rate clock/(256·EP).)
  private def self.buzzer_divisor(shape : UInt8, envelope_period : Int64) : Int64?
    case shape
    when 8, 12  then 4096_i64 * envelope_period
    when 10, 14 then 8192_i64 * envelope_period
    end
  end

  # A beeper period within a quarter tone of a note's first period belongs to the note. A choice
  # for the display.
  BEEPER_TOLERANCE = 2.0 ** (1.0 / 24) - 1.0

  # Periods a run of rising edges needs to be shown as a note: one period alone is a click, as in
  # the drums of beeper tunes. A choice for the display.
  MIN_BEEPER_PERIODS = 2

  private record Source, kind : Kind, divisor : Int64, volume : Float32

  def self.extract(song : Tunes::Song) : Array(Note)
    registers = Array.new(song.chip_count) { Array(UInt8).new(Spectrum::Audio::AY::NUM_REGISTERS, 0_u8) }
    notes = Array(Note).new
    open = Hash({Int32, Int32, Kind}, Note).new
    writes = song.writes
    index = 0
    while index < writes.size
      time = writes[index].time
      while index < writes.size && writes[index].time == time
        write = writes[index]
        store(registers[write.chip], write.reg, write.value) if write.chip < song.chip_count
        index += 1
      end
      update(song, registers, open, notes, {time, song.length_clocks}.min)
    end
    notes.concat(beeper_notes(song))
    notes.reject! { |note| note.stop <= note.start }
    notes.sort_by!(&.start)
  end

  # Notes of the beeper: runs of rising edges at a steady period. The period from one rising edge to
  # the next is the pitch of one voice whatever its pulse width. Tunes that fake two or more voices
  # by switching between them quickly do not have one steady period, and give short or wrong notes.
  # A period slower than MIN_BUZZER_HZ ends a note.
  def self.beeper_notes(song : Tunes::Song) : Array(Note)
    rises = song.beeper.compact_map { |time, high| time if high && time < song.length_clocks }
    longest = (song.chip_clock_hz / MIN_BUZZER_HZ).to_i64
    notes = Array(Note).new
    first = 0 # the rising edge the current run starts at
    (1...rises.size).each do |index|
      period = rises[index] - rises[index - 1]
      reference = rises[first + 1] - rises[first] # the first period of the run
      if period > longest
        add_beeper_note(notes, rises, first, index - 1, song.chip_clock_hz)
        first = index
      elsif (period - reference).abs > reference * BEEPER_TOLERANCE
        add_beeper_note(notes, rises, first, index - 1, song.chip_clock_hz)
        first = index - 1
      end
    end
    add_beeper_note(notes, rises, first, rises.size - 1, song.chip_clock_hz) unless rises.empty?
    notes
  end

  # A note from rising edge *first* to rising edge *last*, if it has enough periods.
  private def self.add_beeper_note(notes : Array(Note), rises : Array(Int64), first : Int32, last : Int32,
                                   clock_hz : Int32) : Nil
    periods = last - first
    return if periods < MIN_BEEPER_PERIODS
    notes << Note.new(0, 0, Kind::Beeper, rises[first], rises[last], (rises[last] - rises[first]) // periods, 1.0_f32,
      clock_hz)
  end

  # Keeps the bits the chip keeps.
  private def self.store(chip_registers : Array(UInt8), reg : UInt8, value : UInt8) : Nil
    return if reg > 13
    chip_registers[reg] = case reg
                          when 1, 3, 5, 13 then value & 0x0F
                          when 6, 8, 9, 10 then value & 0x1F
                          else                  value
                          end
  end

  private def self.update(song : Tunes::Song, registers : Array(Array(UInt8)), open : Hash({Int32, Int32, Kind}, Note),
                          notes : Array(Note), time : Int64) : Nil
    registers.each_with_index do |chip_registers, chip|
      3.times do |channel|
        sources = sources_of(chip_registers, channel, song.chip_clock_hz)
        Kind.each do |kind|
          key = {chip, channel, kind}
          source = sources.find { |candidate| candidate.kind == kind }
          current = open[key]?
          if source && current && current.divisor == source.divisor
            current.volume = {current.volume, source.volume}.max
            next
          end
          if current
            current.stop = time
            open.delete(key)
          end
          next unless source
          note = Note.new(chip, channel, kind, time, song.length_clocks, source.divisor, source.volume,
            song.chip_clock_hz)
          open[key] = note
          notes << note
        end
      end
    end
  end

  # What a channel sounds with the registers as they are.
  private def self.sources_of(regs : Array(UInt8), channel : Int32, clock_hz : Int32) : Array(Source)
    sources = Array(Source).new
    amplitude = regs[8 + channel]
    under_envelope = (amplitude & 0x10) != 0
    level = amplitude & 0x0F
    volume = under_envelope ? 1.0_f32 : Spectrum::Audio::AY::DAC_TABLE[level]
    return sources if volume == 0.0_f32
    tone_on = (regs[7] >> channel) & 1 == 0
    noise_on = (regs[7] >> (channel + 3)) & 1 == 0
    if tone_on
      period = (regs[channel * 2 + 1].to_i64 << 8) | regs[channel * 2].to_i64
      sources << Source.new(Kind::Tone, 16_i64 * {period, 1_i64}.max, volume)
    end
    if noise_on
      sources << Source.new(Kind::Noise, 16_i64 * {regs[6].to_i64, 1_i64}.max, volume)
    end
    if under_envelope && !tone_on && !noise_on
      period = (regs[12].to_i64 << 8) | regs[11].to_i64
      divisor = buzzer_divisor(regs[13], {period, 1_i64}.max)
      if divisor && clock_hz.to_f64 / divisor >= MIN_BUZZER_HZ
        sources << Source.new(Kind::Buzzer, divisor, volume)
      end
    end
    sources
  end

  # Finds the notes to draw for a stretch of time without going through all of them.
  class Index
    @notes : Array(Note)
    @hold : Int64
    # The latest shown stop of the notes up to and including each one: it never goes down, so the
    # first note that can still be on screen is found by bisection.
    @latest_stop : Array(Int64)

    # *notes* must be in the order of start that `Notes.extract` gives.
    def initialize(@notes : Array(Note), @hold : Int64 = 0_i64)
      latest = Int64::MIN
      @latest_stop = @notes.map do |note|
        latest = {latest, note.shown_stop(@hold)}.max
      end
    end

    # Yields, in order of start, each note shown at some point from *from* (inclusive) to *to*
    # (exclusive) chip clocks.
    def each_between(from : Int64, to : Int64, & : Note ->) : Nil
      position = @latest_stop.bsearch_index { |stop| stop > from } || @notes.size
      while position < @notes.size && @notes[position].start < to
        note = @notes[position]
        yield note if note.shown_stop(@hold) > from
        position += 1
      end
    end
  end
end
