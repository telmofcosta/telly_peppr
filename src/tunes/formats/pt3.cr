# .pt3: a Pro Tracker 3 module, played by running its patterns once per interrupt
# and recording the AY register writes. Layout, player rules and unknown parts:
# documentation/file_formats/ay_music/pt3.md.
require "./pt3_tables"

module Tunes::Formats::PT3
  # The file does not store the chip clock or the interrupt rate. The 128K Spectrum
  # values are used and shown as assumed.
  DEFAULT_CLOCK_HZ = 1_773_400
  DEFAULT_RATE_HZ  =        50

  MAGIC        = "ProTracker 3."
  MIN_SIZE     = 202
  TRAILER_SIZE =  16
  TRAILER_ID   = "02TS"
  MODULE_TYPE  = "PT3!"
  # Offset 0x62 holds a space when there is no second chip (version 7 and above).
  NO_TURBOSOUND = 0x20
  # The header text of a module saved by Vortex Tracker II without a PT 3.x version; Vortex Tracker II checks
  # its first 17 characters. Such a module is played as PT 3.6 (documentation/file_formats/ay_music/pt3.md, Version).
  VORTEX_HEADER = "Vortex Tracker II"
  # The version of a module that says nothing, and of one that is played as PT 3.6.
  DEFAULT_VERSION = 6
  # A module that has not ended after this many interrupts (5.5 hours) is rejected.
  MAX_INTERRUPTS = 1_000_000

  TABLE_NAMES = ["Pro Tracker", "Sound Tracker", "ASM", "real"]

  # Whether *data* is a PT3 module, or two of them with a TurboSound trailer.
  def self.identifier?(data : Bytes) : Bool
    if sizes = trailer_sizes(data)
      return module?(data[0, sizes[0]]) && module?(data[sizes[0], sizes[1]])
    end
    module?(data)
  end

  def self.parse(data : Bytes) : Tunes::Song
    pieces = split(data)
    modules = pieces.map { |piece| ModuleFile.new(piece) }
    chips = [] of Chip
    two_modules = modules.size == 2
    turbosound = !two_modules && modules[0].turbosound != NO_TURBOSOUND
    chips << Chip.new(modules[0], 0, NO_TURBOSOUND, chips, turbosound)
    if two_modules
      chips << Chip.new(modules[1], 1, NO_TURBOSOUND, chips, false)
    elsif turbosound
      chips << Chip.new(modules[0], 1, modules[0].turbosound, chips, true)
    end
    writes, frames, loop_frame = play(chips)
    length = frame_time(frames.to_i64)
    loop_clocks = frame_time(loop_frame.to_i64)
    Tunes::Song.new(writes, DEFAULT_CLOCK_HZ, chips.size, length, info_items(modules, turbosound, frames), loop_clocks)
  end

  # Chip clock at which interrupt number *frame* starts.
  def self.frame_time(frame : Int64) : Int64
    (frame.to_f64 * DEFAULT_CLOCK_HZ / DEFAULT_RATE_HZ).round.to_i64
  end

  # The 16-byte trailer of two modules in one file: the type and size of each, then `02TS`. The
  # sizes of the two modules must add up to the rest of the file. Returns the two sizes.
  private def self.trailer_sizes(data : Bytes) : {Int32, Int32}?
    return unless data.size > TRAILER_SIZE
    trailer = data[data.size - TRAILER_SIZE, TRAILER_SIZE]
    return unless String.new(trailer[12, 4], "ISO-8859-1") == TRAILER_ID
    first = trailer[4].to_i32 | (trailer[5].to_i32 << 8)
    second = trailer[10].to_i32 | (trailer[11].to_i32 << 8)
    return unless first + second == data.size - TRAILER_SIZE
    types = {String.new(trailer[0, 4], "ISO-8859-1"), String.new(trailer[6, 4], "ISO-8859-1")}
    # A pair without a PT3 module is another tracker's (STC, SQT, ...); its own loader decides.
    return unless types.includes?(MODULE_TYPE)
    unless types == {MODULE_TYPE, MODULE_TYPE}
      raise Tunes::FormatError.new("PT3: a TurboSound pair of #{types[0]} and #{types[1]} is not supported")
    end
    {first, second}
  end

  private def self.split(data : Bytes) : Array(Bytes)
    if sizes = trailer_sizes(data)
      [data[0, sizes[0]], data[sizes[0], sizes[1]]]
    else
      [data]
    end
  end

  # The text a PT3 starts with, or the layout the reference reader checks: the position list ends
  # with 0xFF just before the pattern table, ornament 0 is `00 01 00`, and the pattern data starts
  # right after the pattern table.
  private def self.module?(data : Bytes) : Bool # ameba:disable Metrics/CyclomaticComplexity
    return false if data.size < MIN_SIZE
    return true if String.new(data[0, MAGIC.size], "ISO-8859-1") == MAGIC
    word = ->(at : Int32) { data[at].to_i32 | (data[at + 1].to_i32 << 8) }
    patterns = word.call(0x67)
    return false if patterns < MIN_SIZE || patterns > data.size || data[patterns - 1] != 0xFF
    ornament = word.call(0xA9)
    return false if ornament < MIN_SIZE || ornament + 3 > data.size
    return false unless data[ornament] == 0 && data[ornament + 1] == 1 && data[ornament + 2] == 0
    highest = 0
    count = 0
    while count < 256
      return false if 0xC9 + count >= data.size
      value = data[0xC9 + count].to_i32
      break if value == 0xFF
      return false unless value % 3 == 0
      highest = value if value > highest
      count += 1
    end
    return false if count == 256
    lowest = 65535
    (0..highest + 2).each do |i|
      return false if patterns + i * 2 + 1 >= data.size
      address = word.call(patterns + i * 2)
      return false if address < MIN_SIZE || address > data.size
      lowest = address if address < lowest
    end
    lowest -= patterns
    lowest > 0 && lowest % 6 == 0 && lowest // 6 == highest // 3 + 1
  end

  # Runs every chip one interrupt at a time until one of them reaches the end of its last position.
  # Returns the writes before that interrupt, the number of interrupts, and the interrupt at
  # which the first chip started its loop position.
  private def self.play(chips : Array(Chip)) : {Array(Tunes::Write), Int32, Int32}
    writes = Array(Tunes::Write).new
    frame = 0
    loop do
      raise Tunes::FormatError.new("PT3: the music does not end") if frame >= MAX_INTERRUPTS
      time = frame_time(frame.to_i64)
      chips.each(&.interrupt(frame, time, writes))
      break if chips.any?(&.ended?)
      frame += 1
    end
    writes.reject! { |write| write.time >= frame_time(frame.to_i64) }
    {writes, frame, chips[0].loop_frame || 0}
  end

  private def self.info_items(modules : Array(ModuleFile), turbosound : Bool, frames : Int32) : Array(Tunes::InfoItem)
    first = modules[0]
    items = [Tunes::InfoItem.new("Format", "PT3 (Pro Tracker 3)")]
    items << Tunes::InfoItem.new("Pro Tracker version", first.version_text, first.version_assumed?)
    items << Tunes::InfoItem.new("Title", first.title)
    items << Tunes::InfoItem.new("Author", first.author)
    items << Tunes::InfoItem.new("Note table", "#{TABLE_NAMES[{first.table_id, 3}.min]} (#{first.table_id})")
    items << Tunes::InfoItem.new("Delay", first.delay.to_s)
    items << Tunes::InfoItem.new("Positions", first.positions.to_s)
    items << Tunes::InfoItem.new("Loop position", first.loop_position.to_s)
    if modules.size == 2
      items << Tunes::InfoItem.new("TurboSound", "two modules")
      second = modules[1]
      items << Tunes::InfoItem.new("Second title", second.title)
      items << Tunes::InfoItem.new("Second author", second.author)
    elsif turbosound
      items << Tunes::InfoItem.new("TurboSound", "second chip, pattern number #{first.turbosound}")
    end
    items << Tunes::InfoItem.new("Player frequency", "#{DEFAULT_RATE_HZ} Hz", true)
    items << Tunes::InfoItem.new("Chip clock", "#{DEFAULT_CLOCK_HZ} Hz", true)
    items << Tunes::InfoItem.new("Interrupts", frames.to_s)
  end

  # One module: reads of its bytes are checked, so a pointer to somewhere outside it is an error.
  private class ModuleFile
    getter version : Int32
    # Why the version is not the digit of the file, if it is not: the header says how it is played.
    getter version_note : String?
    # True when nothing in the file gives the version, so the default is a guess.
    getter? version_assumed : Bool

    def initialize(@data : Bytes)
      raise Tunes::FormatError.new("PT3: the module is too short") if @data.size < MIN_SIZE
      @version = DEFAULT_VERSION
      @version_assumed = false
      digit = @data[13].to_i32 - '0'.ord
      if text?(MAGIC) && (0..9).includes?(digit)
        @version = digit
      elsif text?(VORTEX_HEADER)
        @version_note = "Vortex Tracker II header"
      elsif text?(MAGIC)
        @version_note = "no digit after #{MAGIC}"
      else
        @version_assumed = true
      end
      if loop_position >= positions
        raise Tunes::FormatError.new("PT3: the loop position is not a position of the module")
      end
      raise Tunes::FormatError.new("PT3: the module has no positions") if positions == 0
    end

    def version_text : String
      version_note ? "#{version} (#{version_note})" : version.to_s
    end

    def u8(at : Int32) : Int32
      raise Tunes::FormatError.new("PT3: offset #{at} is outside the module") if at < 0 || at >= @data.size
      @data[at].to_i32
    end

    def u16(at : Int32) : Int32
      u8(at) | (u8(at + 1) << 8)
    end

    def title : String
      text(0x1E)
    end

    def author : String
      text(0x42)
    end

    def turbosound : Int32
      @version >= 7 ? u8(0x62) : NO_TURBOSOUND
    end

    def table_id : Int32
      u8(0x63)
    end

    def delay : Int32
      u8(0x64)
    end

    def positions : Int32
      u8(0x65)
    end

    def loop_position : Int32
      u8(0x66)
    end

    def patterns_pointer : Int32
      u16(0x67)
    end

    def sample_pointer(number : Int32) : Int32
      u16(0x69 + number * 2)
    end

    def ornament_pointer(number : Int32) : Int32
      u16(0xA9 + number * 2)
    end

    def position(index : Int32) : Int32
      u8(0xC9 + index)
    end

    # The period of *note* (0-95) in the note table the module selects.
    def period(note : Int32) : Int32
      table = case table_id
              when 0 then @version <= 3 ? Tables::PRO_TRACKER_OLD : Tables::PRO_TRACKER
              when 1 then Tables::SOUND_TRACKER
              when 2 then @version <= 3 ? Tables::ASM_OLD : Tables::ASM
              else        @version <= 3 ? Tables::REAL_OLD : Tables::REAL
              end
      table[note]
    end

    def volume(volume : Int32, amplitude : Int32) : Int32
      (@version <= 4 ? Tables::VOLUME_OLD : Tables::VOLUME)[volume][amplitude]
    end

    private def text?(prefix : String) : Bool
      String.new(@data[0, prefix.size], "ISO-8859-1") == prefix
    end

    private def text(at : Int32) : String
      String.new(@data[at, 32], "ISO-8859-1").rstrip { |char| char == ' ' || char == '\0' }
    end
  end

  # The state of one channel of one chip. The integer widths of the reference player are kept
  # by the wrap helpers of Chip.
  private class Channel
    property address = 0
    property ornament = 0
    property sample = 0
    property ton = 0
    property loop_ornament = 0
    property ornament_length = 0
    property ornament_position = 0
    property loop_sample = 0
    property sample_length = 0
    property sample_position = 0
    property volume = 15
    property notes_to_skip = 0
    property note = 0
    property slide_to_note = 0
    property amplitude = 0
    property? envelope_enabled = false
    property? enabled = false
    property? simple_gliss = false
    property amplitude_sliding = 0
    property ton_slide_count = 0
    property on_off = 0
    property on_delay = 0
    property off_delay = 0
    property ton_slide_delay = 0
    property ton_sliding = 0
    property ton_accumulator = 0
    property ton_slide_step = 0
    property ton_delta = 0
    property skip_counter = 1
    property noise_sliding = 0
    property envelope_sliding = 0
  end

  # The player of one module for one chip: PT3_Get_Registers of the reference reader.
  private class Chip
    getter? ended = false
    getter loop_frame : Int32? = nil
    property delay = 0
    property delay_counter = 1

    @position = 0
    @noise_base = 0
    @add_to_noise = 0
    @envelope_base = 0
    @envelope_slide = 0
    @envelope_slide_add = 0
    @envelope_delay_counter = 0
    @envelope_delay = 0
    @shape : Int32? = nil
    @mixer = 0
    @add_to_envelope = 0
    @channels = [Channel.new, Channel.new, Channel.new]
    @registers = Array(Int32).new(13, 0)

    # *turbosound* is true for the chips of one module that drive two chips: they share the delay.
    # *ts* is the pattern-number mirror of the second chip, or NO_TURBOSOUND.
    def initialize(@module : ModuleFile, @index : Int32, @ts : Int32, @group : Array(Chip), @turbosound : Bool)
      @delay = @module.delay
      @loop_frame = 0 if @module.loop_position == 0
      set_pattern_addresses
      first = @channels[0]
      first.ornament = @module.ornament_pointer(0)
      load_ornament(first)
      first.sample = @module.sample_pointer(1)
      load_sample(first)
      @channels[1..].each do |channel|
        channel.ornament = first.ornament
        channel.loop_ornament = first.loop_ornament
        channel.ornament_length = first.ornament_length
        channel.sample = first.sample
        channel.loop_sample = first.loop_sample
        channel.sample_length = first.sample_length
      end
    end

    def interrupt(frame : Int32, time : Int64, writes : Array(Tunes::Write)) : Nil
      @delay_counter = u8(@delay_counter - 1)
      if @delay_counter == 0
        a = @channels[0]
        a.skip_counter = s8(a.skip_counter - 1)
        if a.skip_counter == 0
          next_position(frame) if @module.u8(a.address) == 0
          interpret(a)
        end
        @channels[1..].each do |channel|
          channel.skip_counter = s8(channel.skip_counter - 1)
          interpret(channel) if channel.skip_counter == 0
        end
        @delay_counter = @delay
      end
      @add_to_envelope = 0
      @mixer = 0
      @channels.each { |channel| update(channel) }
      emit(time, writes)
      step_envelope_slide
    end

    private def next_position(frame : Int32) : Nil
      @position += 1
      @loop_frame ||= frame if @position == @module.loop_position
      if @position == @module.positions
        @ended = true
        @position = @module.loop_position
      end
      set_pattern_addresses
      @noise_base = 0
    end

    private def set_pattern_addresses : Nil
      number = @module.position(@position)
      number = @ts * 3 - 3 - number if @ts != NO_TURBOSOUND
      table = @module.patterns_pointer + number * 2
      3.times { |i| @channels[i].address = @module.u16(table + i * 2) }
    end

    private def load_ornament(channel : Channel) : Nil
      channel.loop_ornament = @module.u8(channel.ornament)
      channel.ornament_length = @module.u8(channel.ornament + 1)
      channel.ornament += 2
    end

    private def load_sample(channel : Channel) : Nil
      channel.loop_sample = @module.u8(channel.sample)
      channel.sample_length = @module.u8(channel.sample + 1)
      channel.sample += 2
    end

    private def reset_note(channel : Channel) : Nil
      channel.sample_position = 0
      channel.amplitude_sliding = 0
      channel.noise_sliding = 0
      channel.envelope_sliding = 0
      channel.ornament_position = 0
      channel.ton_slide_count = 0
      channel.ton_sliding = 0
      channel.ton_accumulator = 0
      channel.on_off = 0
    end

    private def set_envelope(channel : Channel, shape : Int32) : Nil
      @shape = shape
      channel.address += 1
      high = @module.u8(channel.address)
      channel.address += 1
      @envelope_base = s16((high << 8) | @module.u8(channel.address))
    end

    # Reads the next line of *channel*: the commands up to the note, rest or 0xD0, then the
    # parameters of the effects that were in the line.
    private def interpret(channel : Channel) : Nil # ameba:disable Metrics/CyclomaticComplexity
      previous_note = channel.note
      previous_sliding = channel.ton_sliding
      quit = false
      counter = 0
      flags = Hash(Int32, Int32).new(0)
      until quit
        byte = @module.u8(channel.address)
        case byte
        when 0xF0..0xFF
          channel.ornament = @module.ornament_pointer(byte - 0xF0)
          load_ornament(channel)
          channel.address += 1
          channel.sample = @module.sample_pointer(@module.u8(channel.address) // 2)
          load_sample(channel)
          channel.envelope_enabled = false
          channel.ornament_position = 0
        when 0xD1..0xEF
          channel.sample = @module.sample_pointer(byte - 0xD0)
          load_sample(channel)
        when 0xD0
          quit = true
        when 0xC1..0xCF
          channel.volume = byte - 0xC0
        when 0xC0
          reset_note(channel)
          channel.enabled = false
          quit = true
        when 0xB2..0xBF
          channel.envelope_enabled = true
          set_envelope(channel, byte - 0xB1)
          channel.ornament_position = 0
          @envelope_slide = 0
          @envelope_delay_counter = 0
        when 0xB1
          channel.address += 1
          channel.notes_to_skip = @module.u8(channel.address)
        when 0xB0
          channel.envelope_enabled = false
          channel.ornament_position = 0
        when 0x50..0xAF
          channel.note = byte - 0x50
          reset_note(channel)
          channel.enabled = true
          quit = true
        when 0x40..0x4F
          channel.ornament = @module.ornament_pointer(byte - 0x40)
          load_ornament(channel)
          channel.ornament_position = 0
        when 0x20..0x3F
          @noise_base = byte - 0x20
        when 0x10..0x1F
          if byte == 0x10
            channel.envelope_enabled = false
          else
            set_envelope(channel, byte - 0x10)
            channel.envelope_enabled = true
            @envelope_slide = 0
            @envelope_delay_counter = 0
          end
          channel.address += 1
          channel.sample = @module.sample_pointer(@module.u8(channel.address) // 2)
          load_sample(channel)
          channel.ornament_position = 0
        when 1, 2, 3, 4, 5, 8, 9
          counter += 1
          flags[byte] = counter
        end
        channel.address += 1
      end
      while counter > 0
        effect = flags.key_for?(counter)
        read_effect(channel, effect, previous_note, previous_sliding) if effect
        counter -= 1
      end
      channel.skip_counter = s8(channel.notes_to_skip)
    end

    # Effects 1 (tone slide) and 2 (tone portamento).
    private def read_tone_slide(channel : Channel, effect : Int32, last_note : Int32, last_sliding : Int32) : Nil
      case effect
      when 1
        channel.ton_slide_delay = @module.u8(channel.address)
        channel.ton_slide_count = channel.ton_slide_delay
        channel.address += 1
        channel.ton_slide_step = s16(@module.u16(channel.address))
        channel.address += 2
        channel.simple_gliss = true
        channel.on_off = 0
        channel.ton_slide_count += 1 if channel.ton_slide_count == 0 && @module.version >= 7
      else
        channel.simple_gliss = false
        channel.on_off = 0
        channel.ton_slide_delay = @module.u8(channel.address)
        channel.ton_slide_count = channel.ton_slide_delay
        channel.address += 3
        channel.ton_slide_step = s16(s16(@module.u16(channel.address)).abs)
        channel.address += 2
        channel.ton_delta = @module.period(channel.note) - @module.period(last_note)
        channel.slide_to_note = channel.note
        channel.note = last_note
        channel.ton_sliding = last_sliding if @module.version >= 6
        channel.ton_slide_step = s16(-channel.ton_slide_step) if channel.ton_delta - channel.ton_sliding < 0
      end
    end

    private def read_effect(channel : Channel, effect : Int32, previous_note : Int32, previous_sliding : Int32) : Nil
      case effect
      when 1, 2
        read_tone_slide(channel, effect, previous_note, previous_sliding)
      when 3
        channel.sample_position = @module.u8(channel.address)
        channel.address += 1
      when 4
        channel.ornament_position = @module.u8(channel.address)
        channel.address += 1
      when 5
        channel.on_delay = @module.u8(channel.address)
        channel.address += 1
        channel.off_delay = @module.u8(channel.address)
        channel.on_off = channel.on_delay
        channel.address += 1
        channel.ton_slide_count = 0
        channel.ton_sliding = 0
      when 8
        @envelope_delay = s8(@module.u8(channel.address))
        @envelope_delay_counter = @envelope_delay
        channel.address += 1
        @envelope_slide_add = s16(@module.u16(channel.address))
        channel.address += 2
      when 9
        new_delay = @module.u8(channel.address)
        @delay = new_delay
        if @turbosound
          @group[0].delay = new_delay
          @group[0].delay_counter = new_delay
          @group[1].delay = new_delay
        end
        channel.address += 1
      end
    end

    # One interrupt of one channel: the sample line and ornament line give the period, amplitude,
    # noise or envelope slide and the mixer bits.
    private def update(channel : Channel) : Nil
      if channel.enabled?
        line = channel.sample + channel.sample_position * 4
        ton = (@module.u16(line + 2) + channel.ton_accumulator) & 0xFFFF
        b0 = @module.u8(line)
        b1 = @module.u8(line + 1)
        channel.ton_accumulator = s16(ton) if b1 & 0x40 != 0
        index = u8(channel.note + @module.u8(channel.ornament + channel.ornament_position))
        index = 0 if index >= 0x80
        index = 95 if index > 95
        ton = (ton + channel.ton_sliding + @module.period(index)) & 0xFFF
        step_tone_slide(channel)
        channel.ton = ton
        channel.amplitude = amplitude_of(channel, b0, b1)
        if b1 & 0x80 != 0
          value = b0 & 0x20 != 0 ? u8((b0 >> 1) | 0xF0) : (b0 >> 1) & 0x0F
          value = u8(value + channel.envelope_sliding)
          channel.envelope_sliding = value if b1 & 0x20 != 0
          @add_to_envelope = s8(@add_to_envelope + value)
        else
          @add_to_noise = u8((b0 >> 1) + channel.noise_sliding)
          channel.noise_sliding = @add_to_noise if b1 & 0x20 != 0
        end
        @mixer = u8(((b1 >> 1) & 0x48) | @mixer)
        channel.sample_position += 1
        channel.sample_position = channel.loop_sample if channel.sample_position >= channel.sample_length
        channel.ornament_position += 1
        channel.ornament_position = channel.loop_ornament if channel.ornament_position >= channel.ornament_length
      else
        channel.amplitude = 0
      end
      @mixer >>= 1
      step_on_off(channel)
    end

    private def step_tone_slide(channel : Channel) : Nil
      return unless channel.ton_slide_count > 0
      channel.ton_slide_count -= 1
      return unless channel.ton_slide_count == 0
      channel.ton_sliding = s16(channel.ton_sliding + channel.ton_slide_step)
      channel.ton_slide_count = channel.ton_slide_delay
      return if channel.simple_gliss?
      step = channel.ton_slide_step
      delta = channel.ton_delta
      if (step < 0 && channel.ton_sliding <= delta) || (step >= 0 && channel.ton_sliding >= delta)
        channel.note = channel.slide_to_note
        channel.ton_slide_count = 0
        channel.ton_sliding = 0
      end
    end

    private def amplitude_of(channel : Channel, b0 : Int32, b1 : Int32) : Int32
      amplitude = b1 & 0x0F
      if b0 & 0x80 != 0
        if b0 & 0x40 != 0
          channel.amplitude_sliding += 1 if channel.amplitude_sliding < 15
        elsif channel.amplitude_sliding > -15
          channel.amplitude_sliding -= 1
        end
      end
      amplitude = u8(amplitude + channel.amplitude_sliding)
      amplitude = 0 if amplitude >= 0x80
      amplitude = 15 if amplitude > 15
      amplitude = @module.volume(channel.volume, amplitude)
      amplitude |= 16 if b0 & 1 == 0 && channel.envelope_enabled?
      amplitude
    end

    private def step_on_off(channel : Channel) : Nil
      return unless channel.on_off > 0
      channel.on_off -= 1
      return unless channel.on_off == 0
      channel.enabled = !channel.enabled?
      channel.on_off = channel.enabled? ? channel.on_delay : channel.off_delay
    end

    private def step_envelope_slide : Nil
      return unless @envelope_delay_counter > 0
      @envelope_delay_counter -= 1
      return unless @envelope_delay_counter == 0
      @envelope_delay_counter = @envelope_delay
      @envelope_slide = s16(@envelope_slide + @envelope_slide_add)
    end

    # Writes the registers that changed since the last interrupt, then the envelope shape if a
    # command set one (writing it restarts the envelope, so it goes last).
    private def emit(time : Int64, writes : Array(Tunes::Write)) : Nil
      envelope = (@envelope_base + s8(@add_to_envelope) + @envelope_slide) & 0xFFFF
      values = [
        @channels[0].ton & 0xFF, (@channels[0].ton >> 8) & 0x0F,
        @channels[1].ton & 0xFF, (@channels[1].ton >> 8) & 0x0F,
        @channels[2].ton & 0xFF, (@channels[2].ton >> 8) & 0x0F,
        (@noise_base + @add_to_noise) & 31, @mixer,
        @channels[0].amplitude, @channels[1].amplitude, @channels[2].amplitude,
        envelope & 0xFF, envelope >> 8,
      ]
      values.each_with_index do |value, register|
        next if @registers[register] == value
        @registers[register] = value
        writes << Tunes::Write.new(time, @index.to_u8, register.to_u8, value.to_u8)
      end
      if shape = @shape
        writes << Tunes::Write.new(time, @index.to_u8, 13_u8, shape.to_u8)
        @shape = nil
      end
    end

    private def u8(value : Int32) : Int32
      value & 0xFF
    end

    private def s8(value : Int32) : Int32
      value = value & 0xFF
      value >= 0x80 ? value - 0x100 : value
    end

    private def s16(value : Int32) : Int32
      value = value & 0xFFFF
      value >= 0x8000 ? value - 0x10000 : value
    end
  end
end
