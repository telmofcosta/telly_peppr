# .pt2: a Pro Tracker 2 module, played by running its patterns once per interrupt
# and recording the AY register writes. Layout, player rules and unknown parts:
# documentation/file_formats/ay_music/pt2.md.
require "./pt3_tables"

module Tunes::Formats::PT2
  # The file does not store the chip clock or the interrupt rate. The 128K Spectrum
  # values are used and shown as assumed.
  DEFAULT_CLOCK_HZ = 1_773_400
  DEFAULT_RATE_HZ  =        50

  # The header is 131 bytes; the position list starts right after it.
  POSITION_LIST = 131
  # The reference reader wants at least 133 bytes (its last index, the size minus one, at least 132).
  MIN_SIZE = 133
  # The pattern data of the first pattern starts this many bytes after the 6-byte entries of the pattern table.
  TABLE_GAP = 2
  # The reference length calculation gives up after this many lines.
  MAX_LENGTH_LINES = 16_384
  # A module that has not ended after this many interrupts (5.5 hours) is rejected.
  MAX_INTERRUPTS = 1_000_000

  # The note table of Pro Tracker 2 is the one PT3 calls table 1 (Sound Tracker).
  NOTE_TABLE = PT3::Tables::SOUND_TRACKER

  # Whether *data* is a PT2 module: the layout checks of the reference detector, then its length
  # calculation must run without error and give more than 0 interrupts.
  def self.identifier?(data : Bytes) : Bool
    length = module_length(data)
    return false unless length
    reference_length(data[0, length])[0] > 0
  rescue Tunes::FormatError
    false
  end

  def self.parse(data : Bytes) : Tunes::Song
    length = module_length(data)
    raise Tunes::FormatError.new("PT2: not a Pro Tracker 2 module") unless length
    file = ModuleFile.new(data[0, length])
    writes, frames, loop_frame = play(Chip.new(file))
    Tunes::Song.new(writes, DEFAULT_CLOCK_HZ, 1, frame_time(frames.to_i64), info_items(file, frames),
      frame_time(loop_frame.to_i64))
  end

  # Chip clock at which interrupt number *frame* starts.
  def self.frame_time(frame : Int64) : Int64
    (frame.to_f64 * DEFAULT_CLOCK_HZ / DEFAULT_RATE_HZ).round.to_i64
  end

  # The amplitude of a sample line of amplitude *amplitude* on a channel of volume *volume*: the
  # reference player's formula, rounded to the nearest integer (no value falls on a half).
  def self.volume(volume : Int32, amplitude : Int32) : Int32
    ((volume * 17 + (volume > 7 ? 1 : 0)) * amplitude * 2 + 256) // 512
  end

  # The checks of the reference detector. Returns the size of the module (the end of its last
  # ornament), or nil when *data* is not laid out as a PT2 module.
  private def self.module_length(data : Bytes) : Int32? # ameba:disable Metrics/CyclomaticComplexity
    last = data.size - 1
    return if last < MIN_SIZE - 1
    word = ->(at : Int32) { data[at].to_i32 | (data[at + 1].to_i32 << 8) }
    patterns = word.call(99)
    return if patterns == 0 || patterns >= last || data[patterns - 1] != 0xFF
    base = word.call(3)
    ornament = word.call(67) - base
    return if ornament < 0 || ornament + 2 > last
    return unless data[ornament] == 1 && data[ornament + 1] == 0 && data[ornament + 2] == 0
    gap = word.call(patterns) - base
    return if gap < 0 || gap > last
    gap -= patterns
    return if gap <= 0 || gap % 6 != TABLE_GAP
    highest = 0
    count = 0
    while count < 256 && count <= last - POSITION_LIST && data[POSITION_LIST + count] < 0x80
      highest = data[POSITION_LIST + count].to_i32 if data[POSITION_LIST + count] > highest
      count += 1
    end
    return unless gap // 6 == highest + 1
    index = 15
    while index > 0 && word.call(67 + index * 2) == base
      index -= 1
    end
    at = word.call(67 + index * 2) - base
    return if at < 0 || at + 2 > last
    length = at + data[at].to_i32 + 2
    return if length > last + 1
    32.times do |i|
      at = word.call(3 + i * 2) - base
      return if at < 0 || at + 2 > last
    end
    16.times do |i|
      at = word.call(67 + i * 2) - base
      return if at < 0 || at + 2 > last
    end
    (0..highest * 3 + 2).each do |i|
      at = patterns + i * 2
      return if at >= last
      at = word.call(at) - base
      return if at < 0 || at > last
    end
    length
  end

  # The reference length calculation (GetTimePT2), which reads the patterns without playing them:
  # the number of interrupts to the end of the position list and the interrupt at which the loop
  # position starts.
  def self.reference_length(data : Bytes) : {Int32, Int32}
    file = ModuleFile.new(data)
    delay = file.delay
    counters = [0, 0, 0]
    lengths = [0, 0, 0]
    total = 0
    loop_point = 0
    lines = MAX_LENGTH_LINES
    file.positions.times do |position|
      loop_point = total if position == file.loop_position
      addresses = (0..2).map { |channel| file.pattern_address(file.position(position), channel) }
      loop do
        counters[0] = s8(counters[0] - 1)
        if counters[0] < 0
          break if file.u8(addresses[0]) == 0
          delay = skip_line(file, addresses, counters, lengths, 0, delay)
        end
        (1..2).each do |channel|
          counters[channel] = s8(counters[channel] - 1)
          delay = skip_line(file, addresses, counters, lengths, channel, delay) if counters[channel] < 0
        end
        total += delay
        lines -= 1
        raise Tunes::FormatError.new("PT2: the patterns do not end") if lines < 0
      end
    end
    {total, loop_point}
  end

  # Moves the stream of *channel* over one line without playing it. Returns the delay.
  private def self.skip_line(file : ModuleFile, addresses : Array(Int32), counters : Array(Int32),
                             lengths : Array(Int32), channel : Int32, delay : Int32) : Int32
    at = addresses[channel]
    loop do
      byte = file.u8(at)
      case byte
      when 0x70, 0x80..0xE0
        counters[channel] = lengths[channel]
        addresses[channel] = at + 1
        return delay
      when 0x71..0x7E then at += 2
      when 0x20..0x5F then lengths[channel] = byte - 0x20
      when 0x0F
        at += 1
        delay = file.u8(at)
      when 0x01..0x0B, 0x0E then at += 1
      when 0x0D             then at += 3
      end
      at += 1
    end
  end

  private def self.s8(value : Int32) : Int32
    value = value & 0xFF
    value >= 0x80 ? value - 0x100 : value
  end

  # Runs the chip one interrupt at a time until it reaches the end of its last position. Returns
  # the writes before that interrupt, the number of interrupts, and the interrupt at which the
  # loop position started.
  private def self.play(chip : Chip) : {Array(Tunes::Write), Int32, Int32}
    writes = Array(Tunes::Write).new
    frame = 0
    loop do
      raise Tunes::FormatError.new("PT2: the music does not end") if frame >= MAX_INTERRUPTS
      chip.interrupt(frame, frame_time(frame.to_i64), writes)
      break if chip.ended?
      frame += 1
    end
    writes.reject! { |write| write.time >= frame_time(frame.to_i64) }
    {writes, frame, chip.loop_frame || 0}
  end

  private def self.info_items(file : ModuleFile, frames : Int32) : Array(Tunes::InfoItem)
    [
      Tunes::InfoItem.new("Format", "PT2 (Pro Tracker 2)"),
      Tunes::InfoItem.new("Title", file.title),
      Tunes::InfoItem.new("Delay", file.delay.to_s),
      Tunes::InfoItem.new("Positions", file.positions.to_s),
      Tunes::InfoItem.new("Loop position", file.loop_position.to_s),
      Tunes::InfoItem.new("Player frequency", "#{DEFAULT_RATE_HZ} Hz", true),
      Tunes::InfoItem.new("Chip clock", "#{DEFAULT_CLOCK_HZ} Hz", true),
      Tunes::InfoItem.new("Interrupts", frames.to_s),
    ]
  end

  # One module: reads of its bytes are checked, so a pointer to somewhere outside it is an error.
  # Every pointer is an address from the module's own base, which is the pointer of sample 0.
  private class ModuleFile
    # Entries of the position list before the first byte of 0x80 or more.
    getter positions : Int32

    def initialize(@data : Bytes)
      raise Tunes::FormatError.new("PT2: the module is too short") if @data.size < MIN_SIZE
      count = 0
      while u8(POSITION_LIST + count) < 0x80
        count += 1
      end
      @positions = count
      raise Tunes::FormatError.new("PT2: the module has no positions") if @positions == 0
      raise Tunes::FormatError.new("PT2: more than 255 positions") if @positions > 255
      if loop_position >= @positions
        raise Tunes::FormatError.new("PT2: the loop position is not a position of the module")
      end
    end

    def u8(at : Int32) : Int32
      raise Tunes::FormatError.new("PT2: offset #{at} is outside the module") if at < 0 || at >= @data.size
      @data[at].to_i32
    end

    def u16(at : Int32) : Int32
      u8(at) | (u8(at + 1) << 8)
    end

    def delay : Int32
      u8(0)
    end

    def loop_position : Int32
      u8(2)
    end

    def base : Int32
      u16(3)
    end

    def sample_pointer(number : Int32) : Int32
      u16(3 + number * 2) - base
    end

    def ornament_pointer(number : Int32) : Int32
      u16(67 + number * 2) - base
    end

    # The stream of *channel* (0-2) of pattern *pattern*.
    def pattern_address(pattern : Int32, channel : Int32) : Int32
      u16(u16(99) + pattern * 6 + channel * 2) - base
    end

    def position(index : Int32) : Int32
      u8(POSITION_LIST + index)
    end

    def title : String
      String.new(@data[101, 30], "ISO-8859-1").rstrip { |char| char == ' ' || char == '\0' }
    end
  end

  # The state of one channel. The integer widths of the reference player are kept by the wrap
  # helpers of Chip.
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
    property ton_sliding = 0
    property ton_delta = 0
    property gliss_type = 0
    property? envelope_enabled = false
    property? enabled = false
    property glissade = 0
    property noise_addition = 0
    property skip_counter = 0
  end

  # The player of one module: PT2_Get_Registers of the reference reader.
  private class Chip
    getter? ended = false
    getter loop_frame : Int32? = nil

    @delay = 0
    @delay_counter = 1
    @position = 0
    @mixer = 0
    @noise = 0
    @envelope_low = 0
    @envelope_high = 0
    @shape : Int32? = nil
    @channels = [Channel.new, Channel.new, Channel.new]
    @registers = Array(Int32).new(13, 0)

    def initialize(@module : ModuleFile)
      @delay = @module.delay
      @loop_frame = 0 if @module.loop_position == 0
      set_pattern_addresses
      first = @channels[0]
      first.sample = @module.sample_pointer(1)
      load_sample(first)
      first.ornament = @module.ornament_pointer(0)
      load_ornament(first)
      @channels[1..].each do |channel|
        channel.sample = first.sample
        channel.sample_length = first.sample_length
        channel.loop_sample = first.loop_sample
        channel.ornament = first.ornament
        channel.loop_ornament = first.loop_ornament
        channel.ornament_length = first.ornament_length
      end
    end

    def interrupt(frame : Int32, time : Int64, writes : Array(Tunes::Write)) : Nil
      @delay_counter = u8(@delay_counter - 1)
      if @delay_counter == 0
        a = @channels[0]
        a.skip_counter = s8(a.skip_counter - 1)
        if a.skip_counter < 0
          next_position(frame) if @module.u8(a.address) == 0
          interpret(a)
        end
        @channels[1..].each do |channel|
          channel.skip_counter = s8(channel.skip_counter - 1)
          interpret(channel) if channel.skip_counter < 0
        end
        @delay_counter = @delay
      end
      @mixer = 0
      @channels.each { |channel| update(channel) }
      emit(time, writes)
    end

    private def next_position(frame : Int32) : Nil
      @position += 1
      if @position == @module.positions
        @ended = true
        @position = @module.loop_position
      end
      @loop_frame ||= frame if @position == @module.loop_position
      set_pattern_addresses
    end

    private def set_pattern_addresses : Nil
      pattern = @module.position(@position)
      3.times { |i| @channels[i].address = @module.pattern_address(pattern, i) }
    end

    # A sample and an ornament start with their length, then their loop line.
    private def load_sample(channel : Channel) : Nil
      channel.sample_length = @module.u8(channel.sample)
      channel.loop_sample = @module.u8(channel.sample + 1)
      channel.sample += 2
    end

    private def load_ornament(channel : Channel) : Nil
      channel.ornament_length = @module.u8(channel.ornament)
      channel.loop_ornament = @module.u8(channel.ornament + 1)
      channel.ornament += 2
    end

    # Reads the next line of *channel*: the commands up to a note, a rest or 0x70.
    private def interpret(channel : Channel) : Nil # ameba:disable Metrics/CyclomaticComplexity
      quit = false
      gliss = false
      until quit
        byte = @module.u8(channel.address)
        case byte
        when 0xE1..0xFF
          channel.sample = @module.sample_pointer(byte - 0xE0)
          load_sample(channel)
        when 0xE0
          channel.sample_position = 0
          channel.ornament_position = 0
          channel.ton_sliding = 0
          channel.gliss_type = 0
          channel.enabled = false
          quit = true
        when 0x80..0xDF
          channel.sample_position = 0
          channel.ornament_position = 0
          channel.ton_sliding = 0
          if gliss
            channel.slide_to_note = byte - 0x80
            channel.note = channel.slide_to_note if channel.gliss_type == 1
          else
            channel.note = byte - 0x80
            channel.gliss_type = 0
          end
          channel.enabled = true
          quit = true
        when 0x7F
          channel.envelope_enabled = false
        when 0x71..0x7E
          channel.envelope_enabled = true
          @shape = byte - 0x70
          channel.address += 1
          @envelope_low = @module.u8(channel.address)
          channel.address += 1
          @envelope_high = @module.u8(channel.address)
        when 0x70
          quit = true
        when 0x60..0x6F
          channel.ornament = @module.ornament_pointer(byte - 0x60)
          load_ornament(channel)
          channel.ornament_position = 0
        when 0x20..0x5F
          channel.notes_to_skip = byte - 0x20
        when 0x10..0x1F
          channel.volume = byte - 0x10
        when 0x0F
          channel.address += 1
          @delay = @module.u8(channel.address)
        when 0x0E
          channel.address += 1
          channel.glissade = s8(@module.u8(channel.address))
          channel.gliss_type = 1
          gliss = true
        when 0x0D
          channel.address += 1
          channel.glissade = s8(s8(@module.u8(channel.address)).abs)
          channel.address += 2
          channel.gliss_type = 2
          gliss = true
        when 0x0C
          channel.gliss_type = 0
        else
          channel.address += 1
          channel.noise_addition = s8(@module.u8(channel.address))
        end
        channel.address += 1
      end
      if gliss && channel.gliss_type == 2
        channel.ton_delta = s16((NOTE_TABLE[channel.slide_to_note] - NOTE_TABLE[channel.note]).abs)
        channel.glissade = s8(-channel.glissade) if channel.slide_to_note > channel.note
      end
      channel.skip_counter = s8(channel.notes_to_skip)
    end

    # One interrupt of one channel: the sample line and the ornament line give the period, the
    # amplitude, the noise and the mixer bits.
    private def update(channel : Channel) : Nil
      if channel.enabled?
        line = channel.sample + channel.sample_position * 3
        b0 = @module.u8(line)
        b1 = @module.u8(line + 1)
        ton = @module.u8(line + 2) + ((b1 & 15) << 8)
        ton = -ton if b0 & 4 == 0
        index = u8(channel.note + @module.u8(channel.ornament + channel.ornament_position))
        index = 0 if index >= 0x80
        index = 95 if index > 95
        channel.ton = (ton + channel.ton_sliding + NOTE_TABLE[index]) & 0xFFF
        step_glissade(channel)
        channel.amplitude = PT2.volume(channel.volume, b1 >> 4)
        channel.amplitude |= 16 if channel.envelope_enabled?
        if b0 & 1 != 0
          @mixer |= 64
        else
          @noise = ((b0 >> 3) + u8(channel.noise_addition)) & 31
        end
        @mixer |= 8 if b0 & 2 != 0
        channel.sample_position = u8(channel.sample_position + 1)
        channel.sample_position = channel.loop_sample if channel.sample_position == channel.sample_length
        channel.ornament_position = u8(channel.ornament_position + 1)
        channel.ornament_position = channel.loop_ornament if channel.ornament_position == channel.ornament_length
      else
        channel.amplitude = 0
      end
      @mixer >>= 1
    end

    private def step_glissade(channel : Channel) : Nil
      if channel.gliss_type == 2
        channel.ton_delta = s16(channel.ton_delta - channel.glissade.abs)
        if channel.ton_delta < 0
          channel.note = channel.slide_to_note
          channel.gliss_type = 0
          channel.ton_sliding = 0
        end
      end
      channel.ton_sliding = s16(channel.ton_sliding + channel.glissade) if channel.gliss_type != 0
    end

    # Writes the registers that changed since the last interrupt, then the envelope shape if a
    # command set one (writing it restarts the envelope, so it goes last).
    private def emit(time : Int64, writes : Array(Tunes::Write)) : Nil
      values = [
        @channels[0].ton & 0xFF, @channels[0].ton >> 8,
        @channels[1].ton & 0xFF, @channels[1].ton >> 8,
        @channels[2].ton & 0xFF, @channels[2].ton >> 8,
        @noise, @mixer,
        @channels[0].amplitude, @channels[1].amplitude, @channels[2].amplitude,
        @envelope_low, @envelope_high,
      ]
      values.each_with_index do |value, register|
        next if @registers[register] == value
        @registers[register] = value
        writes << Tunes::Write.new(time, 0_u8, register.to_u8, value.to_u8)
      end
      if shape = @shape
        writes << Tunes::Write.new(time, 0_u8, 13_u8, shape.to_u8)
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
