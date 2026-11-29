# .sqt: an SQ-Tracker module, played by running its patterns once per interrupt and recording the AY
# register writes. Layout, player rules and unknown parts: documentation/file_formats/ay_music/sqt.md.
module Tunes::Formats::SQT
  # The file does not store the chip clock or the interrupt rate. The 128K Spectrum values are used
  # and shown as assumed.
  DEFAULT_CLOCK_HZ = 1_773_400
  DEFAULT_RATE_HZ  =        50

  # The reference reader works on a 64 KiB memory image and takes at most that much of a file.
  MAX_IMAGE = 65_536
  # The smallest module the reference detector looks at.
  MIN_SIZE = 18
  # Header offset of the sample table and the loop pointer (sample 0 of the table).
  TABLE_START = 10
  # Distances between the first bytes of consecutive samples and of consecutive ornaments.
  SAMPLE_SIZE   = 0x62
  ORNAMENT_SIZE = 0x22
  POSITION_SIZE =    7
  # A loop byte of a sample or ornament that means "do not loop".
  NO_LOOP = 32

  TRAILER_SIZE = 16
  TRAILER_ID   = "02TS"
  MODULE_TYPE  = "SQT!"
  # A module that has not ended after this many interrupts (5.5 hours) is rejected.
  MAX_INTERRUPTS = 1_000_000

  # The 96 tone periods of the player, note 0 first.
  NOTE_TABLE = [
    0xD5D, 0xC9C, 0xBE7, 0xB3C, 0xA9B, 0xA02, 0x973, 0x8EB, 0x86B, 0x7F2, 0x780, 0x714,
    0x6AE, 0x64E, 0x5F4, 0x59E, 0x54F, 0x501, 0x4B9, 0x475, 0x435, 0x3F9, 0x3C0, 0x38A,
    0x357, 0x327, 0x2FA, 0x2CF, 0x2A7, 0x281, 0x25D, 0x23B, 0x21B, 0x1FC, 0x1E0, 0x1C5,
    0x1AC, 0x194, 0x17D, 0x168, 0x153, 0x140, 0x12E, 0x11D, 0x10D, 0x0FE, 0x0F0, 0x0E2,
    0x0D6, 0x0CA, 0x0BE, 0x0B4, 0x0AA, 0x0A0, 0x097, 0x08F, 0x087, 0x07F, 0x078, 0x071,
    0x06B, 0x065, 0x05F, 0x05A, 0x055, 0x050, 0x04C, 0x047, 0x043, 0x040, 0x03C, 0x039,
    0x035, 0x032, 0x030, 0x02D, 0x02A, 0x028, 0x026, 0x024, 0x022, 0x020, 0x01E, 0x01C,
    0x01B, 0x019, 0x018, 0x016, 0x015, 0x014, 0x013, 0x012, 0x011, 0x010, 0x00F, 0x00E,
  ]

  # Whether *data* is an SQT module, or two of them with a TurboSound trailer.
  def self.identifier?(data : Bytes) : Bool
    pieces = split(data)
    return false unless pieces
    pieces.all? { |piece| module?(piece) }
  end

  def self.parse(data : Bytes) : Tunes::Song
    pieces = split(data)
    unless pieces && pieces.all? { |piece| module?(piece) }
      raise Tunes::FormatError.new("SQT: not an SQ-Tracker module")
    end
    images = pieces.map { |piece| Image.new(piece) }
    chips = images.map_with_index { |image, index| Chip.new(image, index) }
    writes, frames = play(chips)
    loop_frame = chips[0].loop_frame
    loop_clocks = loop_frame ? frame_time(loop_frame.to_i64) : nil
    length = frame_time(frames.to_i64)
    Tunes::Song.new(writes, DEFAULT_CLOCK_HZ, chips.size, length, info_items(images, frames), loop_clocks)
  end

  # Chip clock at which interrupt number *frame* starts.
  def self.frame_time(frame : Int64) : Int64
    (frame.to_f64 * DEFAULT_CLOCK_HZ / DEFAULT_RATE_HZ).round.to_i64
  end

  # The module, or the two modules of a TurboSound file: a 16-byte trailer with the type and size
  # of each, then `02TS`, where the sizes add up to the rest of the file. Nil for a TurboSound
  # file that is not a pair of SQT modules.
  private def self.split(data : Bytes) : Array(Bytes)?
    return [data] unless data.size > TRAILER_SIZE
    trailer = data[data.size - TRAILER_SIZE, TRAILER_SIZE]
    return [data] unless String.new(trailer[12, 4], "ISO-8859-1") == TRAILER_ID
    first = trailer[4].to_i32 | (trailer[5].to_i32 << 8)
    second = trailer[10].to_i32 | (trailer[11].to_i32 << 8)
    return [data] unless first + second == data.size - TRAILER_SIZE
    types = {String.new(trailer[0, 4], "ISO-8859-1"), String.new(trailer[6, 4], "ISO-8859-1")}
    return unless types == {MODULE_TYPE, MODULE_TYPE}
    [data[0, first], data[first, second]]
  end

  # The checks of the reference detector: the order of the five header pointers, the position list,
  # the sample and ornament tables against the sizes of a sample and an ornament, and a module that
  # loads and has a length.
  private def self.module?(data : Bytes) : Bool # ameba:disable Metrics/CyclomaticComplexity
    return false if data.size < MIN_SIZE
    word = ->(at : Int32) { data[at].to_i32 | (data[at + 1].to_i32 << 8) }
    samples, ornaments, patterns = word.call(2), word.call(4), word.call(6)
    positions, loop_pointer = word.call(8), word.call(10)
    return false if samples < TABLE_START || ornaments <= samples + 1 || patterns < ornaments
    return false if positions <= patterns || loop_pointer < positions
    base = samples - TABLE_START
    last = data.size - 1
    return false if loop_pointer - base > last - 12
    at = positions - base
    return false if data[at] == 0
    highest = 0
    loop do
      return false if at + 11 >= last
      highest = {highest, data[at] & 0x7F, data[at + 2] & 0x7F, data[at + 4] & 0x7F}.max.to_i32
      at += POSITION_SIZE
      break if data[at] == 0
    end
    terminator = at
    return false unless word.call(TABLE_START + 2) - patterns - 2 == highest * 2
    previous = word.call(TABLE_START + 2)
    at = TABLE_START + 2
    { {(ornaments - samples) // 2, SAMPLE_SIZE}, {(patterns - ornaments) // 2, ORNAMENT_SIZE} }.each do |count, size|
      count.times do
        at += 2
        current = word.call(at)
        return false unless current - previous == size
        previous = current
      end
    end
    # The reference loads only up to 7 bytes after the end of the position list for this check.
    TimeScan.new(Image.new(data[0, {terminator + POSITION_SIZE, data.size}.min])).length > 0
  rescue Tunes::FormatError
    false
  end

  # Runs every chip one interrupt at a time until one of them reaches the end of its position list.
  # Returns the writes before that interrupt and the number of interrupts.
  private def self.play(chips : Array(Chip)) : {Array(Tunes::Write), Int32}
    writes = Array(Tunes::Write).new
    frame = 0
    loop do
      raise Tunes::FormatError.new("SQT: the music does not end") if frame >= MAX_INTERRUPTS
      time = frame_time(frame.to_i64)
      chips.each(&.interrupt(frame, time, writes))
      break if chips.any?(&.ended?)
      frame += 1
    end
    writes.reject! { |write| write.time >= frame_time(frame.to_i64) }
    {writes, frame}
  end

  private def self.info_items(images : Array(Image), frames : Int32) : Array(Tunes::InfoItem)
    first = images[0]
    items = [Tunes::InfoItem.new("Format", "SQT (SQ-Tracker)")]
    items << Tunes::InfoItem.new("Positions", first.position_count.to_s)
    items << Tunes::InfoItem.new("Loop position", first.loop_position.try(&.to_s) || "not at the start of a position")
    items << Tunes::InfoItem.new("Patterns", first.highest_pattern.to_s)
    items << Tunes::InfoItem.new("Samples", first.sample_count.to_s)
    items << Tunes::InfoItem.new("Ornaments", first.ornament_count.to_s)
    items << Tunes::InfoItem.new("TurboSound", "two modules") if images.size == 2
    items << Tunes::InfoItem.new("Player frequency", "#{DEFAULT_RATE_HZ} Hz", true)
    items << Tunes::InfoItem.new("Chip clock", "#{DEFAULT_CLOCK_HZ} Hz", true)
    items << Tunes::InfoItem.new("Interrupts", frames.to_s)
  end

  # The module after the reference loader has moved it to address 0: every word from offset 2 to
  # the end of the pattern table is a Spectrum address, and the base address (the sample table
  # address minus 10) is taken off each. Reads are checked, so a pointer outside the module is an
  # error.
  private class Image
    getter samples_pointer : Int32
    getter ornaments_pointer : Int32
    getter patterns_pointer : Int32
    getter positions_pointer : Int32
    getter loop_pointer : Int32
    getter highest_pattern = 0

    def initialize(data : Bytes)
      @data = Bytes.new({data.size, MAX_IMAGE}.min)
      @data.copy_from(data[0, @data.size])
      base = u16(2) - TABLE_START
      raise Tunes::FormatError.new("SQT: the sample table is below its base") if base < 0
      at = u16(8) - base
      raise Tunes::FormatError.new("SQT: the position list is below the base") if at < 0
      until u8(at) == 0
        raise Tunes::FormatError.new("SQT: the position list runs past 64 KiB") if at > MAX_IMAGE - 8
        @highest_pattern = {@highest_pattern, u8(at) & 0x7F, u8(at + 2) & 0x7F, u8(at + 4) & 0x7F}.max
        at += POSITION_SIZE
      end
      words = (u16(6) - base + @highest_pattern * 2) // 2
      if words < 1 || words >= (MAX_IMAGE - 2) // 2
        raise Tunes::FormatError.new("SQT: the pattern table is out of range")
      end
      words.times do |i|
        address = u16(2 + i * 2)
        raise Tunes::FormatError.new("SQT: a pointer is below the base address") if address < base
        write16(2 + i * 2, address - base)
      end
      @samples_pointer = u16(2)
      @ornaments_pointer = u16(4)
      @patterns_pointer = u16(6)
      @positions_pointer = u16(8)
      @loop_pointer = u16(10)
    end

    def u8(at : Int32) : Int32
      raise Tunes::FormatError.new("SQT: offset #{at} is outside the module") if at < 0 || at >= @data.size
      @data[at].to_i32
    end

    def u16(at : Int32) : Int32
      u8(at) | (u8(at + 1) << 8)
    end

    # The address of the first line of pattern *number*'s channel data (the line count byte for
    # the first channel of a position).
    def pattern(number : Int32) : Int32
      u16(((number * 2) & 0xFF) + @patterns_pointer)
    end

    def sample(number : Int32) : Int32
      u16(number * 2 + @samples_pointer)
    end

    def ornament(number : Int32) : Int32
      u16(number * 2 + @ornaments_pointer)
    end

    def position_count : Int32
      (positions_end - @positions_pointer) // POSITION_SIZE
    end

    # Index of the position the loop pointer starts, or nil when it is not the start of one.
    def loop_position : Int32?
      offset = @loop_pointer - @positions_pointer
      return unless offset % POSITION_SIZE == 0 && @loop_pointer < positions_end
      offset // POSITION_SIZE
    end

    def sample_count : Int32
      (@ornaments_pointer - @samples_pointer) // 2
    end

    def ornament_count : Int32
      (@patterns_pointer - @ornaments_pointer) // 2
    end

    private def positions_end : Int32
      at = @positions_pointer
      until u8(at) == 0
        at += POSITION_SIZE
      end
      at
    end

    private def write16(at : Int32, value : Int32) : Nil
      @data[at] = (value & 0xFF).to_u8
      @data[at + 1] = (value >> 8).to_u8
    end
  end

  # The length calculation of the reference reader (GetTimeSQT): it walks the patterns without
  # playing them and adds the delay of each line. It differs from the player for a delay of 0 and
  # a pattern of 0 lines, which it counts as nothing; the detector uses it only to reject a module
  # whose length is 0.
  private class TimeScan
    getter length = 0
    getter loop_frame = 0

    # Per channel (C, B, A): the address of the next line, whether the volume and delay commands
    # apply, the lines left to skip, whether skipped lines repeat the saved line, and that line.
    @next = [0, 0, 0]
    @commands = [false, false, false]
    @skip = [0, 0, 0]
    @repeat = [false, false, false]
    @saved = [0, 0, 0]
    @delay = 0

    def initialize(@image : Image)
      at = @image.positions_pointer
      until @image.u8(at) == 0
        @loop_frame = @length if at == @image.loop_pointer
        3.times do |channel|
          byte = @image.u8(at)
          @commands[channel] = byte & 0x80 != 0
          @next[channel] = @image.pattern(byte) + 1
          at += 2
        end
        @delay = @image.u8(at)
        at += 1
        @skip = [0, 0, 0]
        @image.u8(@next[0] - 1).times do
          3.times { |channel| line(channel) }
          @length += @delay
        end
      end
    end

    private def line(channel : Int32) : Nil
      if @skip[channel] != 0
        @skip[channel] -= 1
        rescan(channel) if @repeat[channel]
        return
      end
      at = @next[channel]
      @repeat[channel] = false
      byte = @image.u8(at)
      case byte
      when 0x00..0x5F
        @saved[channel] = at
        @next[channel] = after_note(channel, at + 1)
      when 0x60..0x6E
        @next[channel] = at + 2
        command(channel, byte - 0x60, at + 1)
      when 0x6F..0x7F
        @next[channel] = byte == 0x6F ? at + 1 : at + 2
        command(channel, byte - 0x6F, at + 1) unless byte == 0x6F
      when 0x80..0xBF
        @next[channel] = at + 1
        if byte >= 0xA0
          @skip[channel] = byte & 15
          return if byte & 16 == 0
          @repeat[channel] = true if @skip[channel] != 0
        end
        rescan(channel)
      else
        @next[channel] = at + 1
        @saved[channel] = at
      end
    end

    # The bytes after a note (at *at*): a command and its parameter, or a sample byte, maybe an
    # ornament byte and a command. Returns the address of the next line.
    private def after_note(channel : Int32, at : Int32) : Int32
      byte = @image.u8(at)
      if byte < 0x80
        command(channel, byte, at + 1)
        return at + 2
      end
      if byte & 64 != 0
        at += 1
        if @image.u8(at) & 15 != 0
          command(channel, @image.u8(at) & 15, at + 1)
          return at + 2
        end
      end
      at + 1
    end

    private def rescan(channel : Int32) : Nil
      at = @saved[channel]
      after_note(channel, at + 1) if @image.u8(at) < 0x80
    end

    # Only commands 5 (set the delay) and 6 (add to it) change the length.
    private def command(channel : Int32, number : Int32, at : Int32) : Nil
      return unless @commands[channel]
      case number
      when 5 then @delay = @image.u8(at) & 31
      when 6 then @delay = (@delay + @image.u8(at)) & 31
      else        return
      end
      @delay = 32 if @delay == 0
    end
  end

  # The state of one channel. The integer widths of the reference player are kept by the wrap
  # helpers of Chip.
  private class Channel
    property address = 0
    property sample_pointer = 0
    property sample_line = 0
    property ornament_pointer = 0
    property ornament_line = 0
    property ton = 0
    # Address of the last note or sample byte, which a repeat plays again.
    property saved_line = 0
    property volume = 0
    property amplitude = 0
    property note = 0
    # Lines left to skip.
    property skip = 0
    property ton_slide_step = 0
    property ton_sliding = 0
    property sample_counter = 0
    property ornament_counter = 0
    property transposition = 0
    property? enabled = false
    property? envelope_enabled = false
    property? ornament_enabled = false
    property? gliss = false
    property? mix_noise = false
    property? mix_ton = false
    # Whether the volume and delay commands apply: bit 7 of the pattern byte of the position.
    property? commands = false
    # True until a command or note sets the address of the next line.
    property? new_line = false
    # Whether the skipped lines play the saved line again.
    property? repeat = false
  end

  # The player of one module for one chip: SQT_Get_Registers of the reference reader.
  private class Chip
    getter? ended = false
    getter loop_frame : Int32? = nil

    @delay = 1
    @delay_counter = 1
    @lines_counter = 1
    @position = 0
    @pointer = 0
    @mixer = 0
    @noise = 0
    @envelope_low = 0
    @shape : Int32? = nil
    @channels = [Channel.new, Channel.new, Channel.new]
    @registers = Array(Int32).new(13, 0)

    def initialize(@image : Image, @index : Int32)
      @position = @image.positions_pointer
    end

    def interrupt(frame : Int32, time : Int64, writes : Array(Tunes::Write)) : Nil
      @delay_counter = u8(@delay_counter - 1)
      if @delay_counter == 0
        @delay_counter = @delay
        @lines_counter = u8(@lines_counter - 1)
        next_position(frame) if @lines_counter == 0
        @channels.reverse_each { |channel| interpret(channel) }
      end
      @mixer = 0
      @channels.reverse_each { |channel| update(channel) }
      emit(time, writes)
    end

    # Reads the next position for channels C, B and A, then the delay. A 0 where a channel's
    # pattern byte should be is the end of the list, and that channel goes on from the loop pointer.
    private def next_position(frame : Int32) : Nil
      @loop_frame ||= frame if @position == @image.loop_pointer && @image.u8(@position) != 0
      @channels.reverse_each.with_index do |channel, i|
        if @image.u8(@position) == 0
          @ended = true if i == 0
          @position = @image.loop_pointer
        end
        byte = @image.u8(@position)
        channel.commands = byte & 0x80 != 0
        channel.address = @image.pattern(byte)
        if i == 0
          @lines_counter = @image.u8(channel.address)
        end
        channel.address = u16(channel.address + 1)
        @position = u16(@position + 1)
        mix = @image.u8(@position)
        channel.volume = mix & 15
        high = mix >> 4
        channel.transposition = high < 9 ? high : -(high - 9) - 1
        @position = u16(@position + 1)
        channel.skip = 0
      end
      @delay = @image.u8(@position)
      @delay_counter = @delay
      @position = u16(@position + 1)
    end

    # PatternInterpreter: one line of *channel*.
    private def interpret(channel : Channel) : Nil # ameba:disable Metrics/CyclomaticComplexity
      if channel.skip != 0
        channel.skip = u8(channel.skip - 1)
        repeat_line(channel) if channel.repeat?
        return
      end
      at = channel.address
      channel.new_line = true
      channel.repeat = false
      byte = @image.u8(at)
      case byte
      when 0x00..0x5F
        channel.note = byte
        channel.saved_line = at
        at = after_note(channel, u16(at + 1))
        channel.address = at if channel.new_line?
      when 0x60..0x6E
        command(channel, byte - 0x60, at)
      when 0x6F..0x7F
        channel.mix_noise = false
        channel.mix_ton = false
        channel.enabled = false
        if byte != 0x6F
          command(channel, byte - 0x6F, at)
        else
          channel.address = u16(at + 1)
        end
      when 0x80..0xBF
        channel.address = u16(at + 1)
        if byte <= 0x9F
          relative = byte & 15
          channel.note = u8(byte & 16 == 0 ? channel.note + relative : channel.note - relative)
        else
          channel.skip = byte & 15
          return if byte & 16 == 0
          channel.repeat = true if channel.skip != 0
        end
        repeat_line(channel)
      else
        channel.address = u16(at + 1)
        channel.saved_line = at
        set_sample(channel, byte & 31)
      end
    end

    # Call_LC283: the byte at *at*, after a note. A command and its parameter, or a sample byte
    # (bits 1-5 the sample, bit 6 an ornament byte follows, bit 0 bit 4 of the ornament) whose next
    # byte holds the ornament in its high nibble and a command in its low one. Returns the address
    # after what it read.
    private def after_note(channel : Channel, at : Int32) : Int32
      byte = @image.u8(at)
      if byte < 0x80
        at = command(channel, byte, at)
      else
        sample = (byte >> 1) & 31
        set_sample(channel, sample) if sample != 0
        if byte & 64 != 0
          ornament = @image.u8(at + 1) >> 4
          ornament |= 16 if byte & 1 != 0
          set_ornament(channel, ornament) if ornament != 0
          at = u16(at + 1)
          number = @image.u8(at) & 15
          at = command(channel, number, at) if number != 0
        end
      end
      u16(at + 1)
    end

    # Call_LC191: plays the saved note line or sample byte again.
    private def repeat_line(channel : Channel) : Nil
      at = channel.saved_line
      channel.new_line = false
      byte = @image.u8(at)
      if byte < 0x80
        after_note(channel, u16(at + 1))
      else
        set_sample(channel, byte & 31)
      end
    end

    # Call_LC1D1: command *number* whose byte is at *at* and parameter after it. Returns the
    # address of the parameter.
    # ameba:disable Metrics/CyclomaticComplexity
    private def command(channel : Channel, number : Int32, at : Int32) : Int32
      at = u16(at + 1)
      if channel.new_line?
        channel.address = u16(at + 1)
        channel.new_line = false
      end
      value = @image.u8(at)
      case number - 1
      when 0 then channel.volume = value & 15 if channel.commands?
      when 1 then add_volume(channel, value) if channel.commands?
      when 2 then @channels.each(&.volume=(value)) if channel.commands?
      when 3 then @channels.each { |other| add_volume(other, value) } if channel.commands?
      when 4 then set_delay(value & 31) if channel.commands?
      when 5 then set_delay((@delay_counter + value) & 31) if channel.commands?
      when 6, 7
        channel.ton_sliding = 0
        channel.gliss = true
        channel.ton_slide_step = number - 1 == 6 ? -value : value
      else
        channel.envelope_enabled = true
        @shape = (number - 1) & 15
        @envelope_low = value
      end
      at
    end

    private def add_volume(channel : Channel, value : Int32) : Nil
      channel.volume = (channel.volume + value) & 15
    end

    private def set_delay(value : Int32) : Nil
      @delay_counter = value == 0 ? 32 : value
      @delay = @delay_counter
    end

    # Call_LC2A8: starts sample *number* and switches the ornament, envelope and glissando off.
    private def set_sample(channel : Channel, number : Int32) : Nil
      channel.envelope_enabled = false
      channel.ornament_enabled = false
      channel.gliss = false
      channel.enabled = true
      channel.sample_pointer = @image.sample(number)
      channel.sample_line = u16(channel.sample_pointer + 2)
      channel.sample_counter = 32
      channel.mix_noise = true
      channel.mix_ton = true
    end

    # Call_LC2D9.
    private def set_ornament(channel : Channel, number : Int32) : Nil
      channel.ornament_pointer = @image.ornament(number)
      channel.ornament_line = u16(channel.ornament_pointer + 2)
      channel.ornament_counter = 32
      channel.ornament_enabled = true
    end

    # GetRegisters: one interrupt of one channel. The sample line gives the amplitude, the noise
    # period, the mixer bits and a tone offset; the ornament line adds to the note.
    private def update(channel : Channel) : Nil # ameba:disable Metrics/CyclomaticComplexity
      @mixer = u8(@mixer << 1)
      unless channel.enabled?
        channel.amplitude = 0
        return
      end
      line = channel.sample_line
      b0 = @image.u8(line)
      amplitude = b0 & 15
      if amplitude != 0
        amplitude = u8(amplitude - channel.volume)
        amplitude = 0 if amplitude >= 0x80
      elsif channel.envelope_enabled?
        amplitude = 16
      end
      channel.amplitude = amplitude
      b1 = @image.u8(line + 1)
      if b1 & 32 != 0
        @mixer |= 8
        @noise = (b0 & 0xF0) >> 3
        @noise = u8(@noise + 1) if b1 & 0x80 != 0
      end
      @mixer |= 1 if b1 & 64 != 0
      note = channel.note
      note = u8(note + @image.u8(channel.ornament_line)) if channel.ornament_enabled?
      step_ornament(channel) if channel.ornament_enabled?
      note = u8(note + channel.transposition)
      note = 0x5F if note > 0x5F
      offset = ((b1 & 15) << 8) + @image.u8(line + 2)
      ton = u16(b1 & 16 == 0 ? NOTE_TABLE[note] - offset : NOTE_TABLE[note] + offset)
      step_sample(channel)
      if channel.gliss?
        ton = u16(ton + channel.ton_sliding)
        channel.ton_sliding = s16(channel.ton_sliding + channel.ton_slide_step)
      end
      channel.ton = ton & 0xFFF
    end

    # After the last line of its loop an ornament goes back to its loop start. An ornament whose
    # loop byte is 32 takes the loop start and length of the channel's sample instead.
    private def step_ornament(channel : Channel) : Nil
      channel.ornament_counter = s8(channel.ornament_counter - 1)
      if channel.ornament_counter == 0
        header = @image.u8(channel.ornament_pointer) != NO_LOOP ? channel.ornament_pointer : channel.sample_pointer
        channel.ornament_counter = s8(@image.u8(header + 1))
        channel.ornament_line = u16(channel.ornament_pointer + 2 + @image.u8(header))
      else
        channel.ornament_line = u16(channel.ornament_line + 1)
      end
    end

    # After the last line of its loop a sample goes back to its loop start; a sample whose loop
    # byte is 32 switches the channel off.
    private def step_sample(channel : Channel) : Nil
      channel.sample_counter = s8(channel.sample_counter - 1)
      if channel.sample_counter == 0
        loop_start = @image.u8(channel.sample_pointer)
        channel.sample_counter = s8(@image.u8(channel.sample_pointer + 1))
        if loop_start == NO_LOOP
          channel.enabled = false
          channel.ornament_enabled = false
        end
        channel.sample_line = u16(channel.sample_pointer + 2 + loop_start * 3)
      else
        channel.sample_line = u16(channel.sample_line + 3)
      end
    end

    # Writes the registers that changed since the last interrupt, then the envelope shape if a
    # command set one (writing it restarts the envelope, so it goes last). Register 12 is never
    # written by the player.
    private def emit(time : Int64, writes : Array(Tunes::Write)) : Nil
      mixer = (~@mixer) & 0x3F
      a, b, c = @channels
      mixer |= 8 unless a.mix_noise?
      mixer |= 1 unless a.mix_ton?
      mixer |= 16 unless b.mix_noise?
      mixer |= 2 unless b.mix_ton?
      mixer |= 32 unless c.mix_noise?
      mixer |= 4 unless c.mix_ton?
      values = [
        a.ton & 0xFF, a.ton >> 8, b.ton & 0xFF, b.ton >> 8, c.ton & 0xFF, c.ton >> 8,
        @noise, mixer, a.amplitude, b.amplitude, c.amplitude, @envelope_low,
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

    private def u16(value : Int32) : Int32
      value & 0xFFFF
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
