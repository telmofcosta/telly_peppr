# .asc: a compiled module of ASC Sound Master (ASM), played by running its patterns once per
# interrupt and recording the AY register writes. Layout, player rules and unknown parts:
# documentation/file_formats/ay_music/asc.md.
module Tunes::Formats::ASC
  # The file does not store the chip clock or the interrupt rate. The 128K Spectrum
  # values are used and shown as assumed.
  DEFAULT_CLOCK_HZ = 1_773_400
  DEFAULT_RATE_HZ  =        50

  # A module that has not ended after this many interrupts (5.5 hours) is rejected.
  MAX_INTERRUPTS = 1_000_000
  # The reference length calculation rejects a module with more pattern lines than this.
  MAX_LINES = 16_384
  # Size of the text block "ASM COMPILATION OF <title> BY <author>" that may follow the position list.
  ID_SIZE     =   63
  END_OF_CHAN = 0xFF
  LAST_NOTE   = 0x55

  # The ASM note table (documentation/file_formats/ay_music/asc.md, Note table): periods of notes 0x00-0x55.
  NOTE_TABLE = [
    0xEDC, 0xE07, 0xD3E, 0xC80, 0xBCC, 0xB22, 0xA82, 0x9EC, 0x95C, 0x8D6, 0x858, 0x7E0,
    0x76E, 0x704, 0x69F, 0x640, 0x5E6, 0x591, 0x541, 0x4F6, 0x4AE, 0x46B, 0x42C, 0x3F0,
    0x3B7, 0x382, 0x34F, 0x320, 0x2F3, 0x2C8, 0x2A1, 0x27B, 0x257, 0x236, 0x216, 0x1F8,
    0x1DC, 0x1C1, 0x1A8, 0x190, 0x179, 0x164, 0x150, 0x13D, 0x12C, 0x11B, 0x10B, 0x0FC,
    0x0EE, 0x0E0, 0x0D4, 0x0C8, 0x0BD, 0x0B2, 0x0A8, 0x09F, 0x096, 0x08D, 0x085, 0x07E,
    0x077, 0x070, 0x06A, 0x064, 0x05E, 0x059, 0x054, 0x050, 0x04B, 0x047, 0x043, 0x03F,
    0x03C, 0x038, 0x035, 0x032, 0x02F, 0x02D, 0x02A, 0x028, 0x026, 0x024, 0x022, 0x020,
    0x01E, 0x01C,
  ]

  # Whether *data* is an ASC module of version 1 (with a loop byte) or 0 (without): its layout passes
  # the reference finder's checks and its length calculation gives more than 0 interrupts.
  def self.identifier?(data : Bytes) : Bool
    !playable_version(data).nil?
  end

  # *version* (1 or 0) skips the detection, as the reference does for a file opened by its name
  # (`.asc` is version 1, `.as0` version 0): modules cut short at their end are played that way.
  def self.parse(data : Bytes, version : Int32? = nil) : Tunes::Song
    mod = ModuleFile.new(data, version_for(data, version))
    writes, frames, loop_frame = Player.new(mod).play
    Tunes::Song.new(writes, DEFAULT_CLOCK_HZ, 1, frame_time(frames.to_i64), info_items(mod, frames),
      frame_time(loop_frame.to_i64))
  end

  # Chip clock at which interrupt number *frame* starts.
  def self.frame_time(frame : Int64) : Int64
    (frame.to_f64 * DEFAULT_CLOCK_HZ / DEFAULT_RATE_HZ).round.to_i64
  end

  # The length and loop start in interrupts, counted from the pattern data without playing it
  # (the reference GetTimeASC). Raises Tunes::FormatError for a module it cannot count.
  def self.length(data : Bytes, version : Int32? = nil) : {Int32, Int32}
    count(ModuleFile.new(data, version_for(data, version)))
  end

  private def self.version_for(data : Bytes, version : Int32?) : Int32
    version ||= playable_version(data) || layout_versions(data).first?
    raise Tunes::FormatError.new("ASC: not an ASC Sound Master module") unless version
    raise Tunes::FormatError.new("ASC: version #{version} is not 0 or 1") unless {0, 1}.includes?(version)
    raise Tunes::FormatError.new("ASC: the module is too short") if data.size < (version == 1 ? 9 : 8)
    version
  end

  # Version 1 is tried first, as the reference finder does.
  private def self.playable_version(data : Bytes) : Int32?
    layout_versions(data).find do |version|
      count(ModuleFile.new(data, version))[0] > 0
    rescue Tunes::FormatError
      false
    end
  end

  private def self.layout_versions(data : Bytes) : Array(Int32)
    [1, 0].select { |version| layout?(data, version) }
  end

  # The checks of the reference finder (FoundASC1, FoundASC0) on the bytes as stored.
  private def self.layout?(data : Bytes, version : Int32) : Bool # ameba:disable Metrics/CyclomaticComplexity
    list = version == 1 ? 9 : 8
    return false if data.size < list
    base = list - 7
    word = ->(at : Int32) { at + 1 < data.size ? data[at].to_i32 | (data[at + 1].to_i32 << 8) : -1 }
    patterns = word.call(base)
    samples = word.call(base + 2)
    ornaments = word.call(base + 4)
    count = data[base + 6].to_i32
    return false unless {list, list + ID_SIZE}.includes?(patterns - count)
    return false if patterns > data.size || samples > data.size || ornaments > data.size
    return false unless word.call(samples) == 0x40 && word.call(ornaments) == 0x40
    highest = (0...count).max_of? { |i| data[list + i].to_i32 } || 0
    return false unless word.call(patterns) == (highest + 1) * 6
    last = word.call(ornaments + 0x40 - 2)
    return false if last < 0
    at = last + ornaments
    while at < data.size && at < 65535 && data[at] & 0x40 == 0
      at += 2
    end
    at <= 65534 && at < data.size
  end

  # GetTimeASC of the reference: every position is read line by line on all three channels until
  # channel A reaches the 0xFF end of its pattern, adding the delay for each line. The skip counts,
  # envelope flags and line counters carry over from one position to the next.
  private def self.count(mod : ModuleFile) : {Int32, Int32}
    delay = mod.delay
    frames = 0
    loop_frame = 0
    lines = MAX_LINES
    skips = [0, 0, 0]
    counters = [0, 0, 0]
    envelope = [false, false, false]
    mod.positions.times do |position|
      loop_frame = frames if mod.loop_position == position
      addresses = (0..2).map { |chan| mod.channel_address(position, chan) }
      loop do
        counters[0] = s8(counters[0] - 1)
        if counters[0] < 0
          break if mod.u8(addresses[0]) == END_OF_CHAN
          addresses[0] = count_line(mod, addresses[0], 0, skips, counters, envelope) { |value| delay = value }
        end
        (1..2).each do |chan|
          counters[chan] = s8(counters[chan] - 1)
          next unless counters[chan] < 0
          addresses[chan] = count_line(mod, addresses[chan], chan, skips, counters, envelope) { |value| delay = value }
        end
        frames += delay
        lines -= 1
        raise Tunes::FormatError.new("ASC: more than #{MAX_LINES + 1} lines") if lines < 0
      end
    end
    {frames, loop_frame}
  end

  # Reads one line of *chan* for the length calculation and returns the address after it.
  private def self.count_line(mod : ModuleFile, at : Int32, chan : Int32, skips : Array(Int32),
                              counters : Array(Int32), envelope : Array(Bool), & : Int32 ->) : Int32
    loop do
      byte = mod.u8(at)
      case byte
      when 0x00..LAST_NOTE
        counters[chan] = skips[chan]
        at = count_step(at)
        at = count_step(at) if envelope[chan]
        return at
      when 0x56..0x5F
        counters[chan] = skips[chan]
        return count_step(at)
      when 0x60..0x9F then skips[chan] = byte - 0x60
      when 0xE0       then envelope[chan] = true
      when 0xE1..0xEF then envelope[chan] = false
      when 0xF0, 0xF5, 0xF6, 0xF7, 0xF9, 0xFB
        at += 1
      when 0xF4
        at = count_step(at)
        yield mod.u8(at)
      end
      at = count_step(at)
    end
  end

  private def self.count_step(at : Int32) : Int32
    at += 1
    raise Tunes::FormatError.new("ASC: the pattern data runs past 64 KiB") if at >= 65536
    at
  end

  private def self.s8(value : Int32) : Int32
    value = value & 0xFF
    value >= 0x80 ? value - 0x100 : value
  end

  private def self.info_items(mod : ModuleFile, frames : Int32) : Array(Tunes::InfoItem)
    items = [Tunes::InfoItem.new("Format", "ASC (ASC Sound Master)")]
    version = mod.version == 1 ? "1.x or 2.x (loop position byte)" : "0.x (no loop position byte)"
    items << Tunes::InfoItem.new("Sound Master version", version)
    if names = mod.names
      items << Tunes::InfoItem.new("Title", names[0])
      items << Tunes::InfoItem.new("Author", names[1])
    end
    items << Tunes::InfoItem.new("Delay", mod.delay.to_s)
    items << Tunes::InfoItem.new("Positions", mod.positions.to_s)
    items << Tunes::InfoItem.new("Loop position", mod.loop_position.to_s)
    items << Tunes::InfoItem.new("Player frequency", "#{DEFAULT_RATE_HZ} Hz", true)
    items << Tunes::InfoItem.new("Chip clock", "#{DEFAULT_CLOCK_HZ} Hz", true)
    items << Tunes::InfoItem.new("Interrupts", frames.to_s)
  end

  # One module in the version 1 layout: a version 0 module gets a loop byte of 0 inserted at offset 1
  # and its three header pointers moved up by one, as the reference loader does. Reads of its bytes
  # are checked, so a pointer to somewhere outside it is an error.
  private class ModuleFile
    getter version : Int32

    def initialize(data : Bytes, @version : Int32)
      if @version == 0
        @data = Bytes.new(data.size + 1)
        @data[0] = data[0]
        data[1..].copy_to(@data[2, data.size - 1])
        3.times do |i|
          at = 2 + i * 2
          value = (u16(at) + 1) & 0xFFFF
          @data[at] = (value & 0xFF).to_u8
          @data[at + 1] = (value >> 8).to_u8
        end
      else
        @data = data
      end
      raise Tunes::FormatError.new("ASC: the module has no positions") if positions == 0
    end

    def u8(at : Int32) : Int32
      raise Tunes::FormatError.new("ASC: offset #{at} is outside the module") if at < 0 || at >= @data.size
      @data[at].to_i32
    end

    def u16(at : Int32) : Int32
      u8(at) | (u8(at + 1) << 8)
    end

    def delay : Int32
      u8(0)
    end

    def loop_position : Int32
      u8(1)
    end

    def patterns_pointer : Int32
      u16(2)
    end

    def samples_pointer : Int32
      u16(4)
    end

    def ornaments_pointer : Int32
      u16(6)
    end

    def positions : Int32
      u8(8)
    end

    def position(index : Int32) : Int32
      u8(9 + index)
    end

    # Start of the data of channel *chan* (0-2) of the pattern at *index* in the position list.
    # The pattern table holds offsets from the table itself.
    def channel_address(index : Int32, chan : Int32) : Int32
      (u16(patterns_pointer + 6 * position(index) + chan * 2) + patterns_pointer) & 0xFFFF
    end

    # The sample and ornament tables hold offsets from the table itself.
    def sample_address(number : Int32) : Int32
      (u16(number * 2 + samples_pointer) + samples_pointer) & 0xFFFF
    end

    def ornament_address(number : Int32) : Int32
      (u16(number * 2 + ornaments_pointer) + ornaments_pointer) & 0xFFFF
    end

    # Title and author, 20 bytes each, when the 63-byte text block sits between the position list
    # and the pattern table. The reference reads them from there without checking the text.
    def names : {String, String}?
      return unless patterns_pointer - positions == 9 + ID_SIZE
      {text(patterns_pointer - 44), text(patterns_pointer - 20)}
    end

    private def text(at : Int32) : String
      String.new(@data[at, 20], "ISO-8859-1").rstrip { |char| char == ' ' || char == '\0' }
    end
  end

  # The state of one channel. The integer widths of the reference player are kept by the wrap
  # helpers of Player.
  private class Channel
    property initial_point_in_sample = 0
    property point_in_sample = 0
    property loop_point_in_sample = 0
    property initial_point_in_ornament = 0
    property point_in_ornament = 0
    property loop_point_in_ornament = 0
    property address = 0
    property ton = 0
    property ton_deviation = 0
    property note = 0
    property addition_to_note = 0
    property notes_to_skip = 0
    property initial_noise = 0
    property current_noise = 0
    property volume = 0
    property ton_sliding_counter = 0
    property amplitude = 0
    property amplitude_delay = 0
    property amplitude_delay_counter = 0
    property current_ton_sliding = 0
    property ton_slide_step = 0
    property skip_counter = 0
    property addition_to_amplitude = 0
    property? envelope_enabled = false
    property? sound_enabled = false
    property? sample_finished = false
    property? break_sample_loop = false
  end

  # ASC_Get_Registers of the reference player.
  private class Player
    @delay : Int32
    @delay_counter = 1
    @position = 0
    @loop_frame : Int32? = nil
    @ended = false
    @envelope_low = 0
    @noise = 0
    @shape : Int32? = nil
    @mixer = 0
    @channels = [Channel.new, Channel.new, Channel.new]
    @registers = Array(Int32).new(12, 0)

    def initialize(@module : ModuleFile)
      @delay = @module.delay
      @loop_frame = 0 if @module.loop_position == 0
      set_pattern_addresses
    end

    # Runs one interrupt at a time until channel A reaches the end of the last position. Returns the
    # writes before that interrupt, the number of interrupts, and the interrupt at which the loop
    # position started (0 when the loop position is never reached).
    def play : {Array(Tunes::Write), Int32, Int32}
      writes = Array(Tunes::Write).new
      frame = 0
      loop do
        raise Tunes::FormatError.new("ASC: the music does not end") if frame >= MAX_INTERRUPTS
        interrupt(frame, Tunes::Formats::ASC.frame_time(frame.to_i64), writes)
        break if @ended
        frame += 1
      end
      end_time = Tunes::Formats::ASC.frame_time(frame.to_i64)
      writes.reject! { |write| write.time >= end_time }
      {writes, frame, @loop_frame || 0}
    end

    private def interrupt(frame : Int32, time : Int64, writes : Array(Tunes::Write)) : Nil
      @delay_counter = u8(@delay_counter - 1)
      if @delay_counter == 0
        a = @channels[0]
        a.skip_counter = s8(a.skip_counter - 1)
        if a.skip_counter < 0
          if @module.u8(a.address) == END_OF_CHAN
            next_position(frame)
            return if @ended
          end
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
      @position = u8(@position + 1)
      if @position >= @module.positions
        @ended = true
        return
      end
      @loop_frame ||= frame if @position == @module.loop_position
      set_pattern_addresses
      @channels.each(&.initial_noise=(0))
    end

    private def set_pattern_addresses : Nil
      3.times { |chan| @channels[chan].address = @module.channel_address(@position, chan) }
    end

    private def advance(channel : Channel) : Nil
      channel.address = (channel.address + 1) & 0xFFFF
    end

    # Reads the next line of *channel*: commands up to the byte that ends the line.
    private def interpret(channel : Channel) : Nil # ameba:disable Metrics/CyclomaticComplexity
      init_sample = true
      init_ornament = true
      channel.ton_sliding_counter = 0
      channel.amplitude_delay_counter = 0
      loop do
        byte = @module.u8(channel.address)
        case byte
        when 0x00..LAST_NOTE
          start_note(channel, byte, init_sample, init_ornament)
          break
        when 0x56..0x5D
          advance(channel)
          break
        when 0x5E
          channel.break_sample_loop = true
          advance(channel)
          break
        when 0x5F
          channel.sound_enabled = false
          advance(channel)
          break
        when 0x60..0x9F
          channel.notes_to_skip = byte - 0x60
        when 0xA0..0xBF
          channel.initial_point_in_sample = @module.sample_address(byte - 0xA0)
        when 0xC0..0xDF
          channel.initial_point_in_ornament = @module.ornament_address(byte - 0xC0)
        when 0xE0
          channel.volume = 15
          channel.envelope_enabled = true
        when 0xE1..0xEF
          channel.volume = byte - 0xE0
          channel.envelope_enabled = false
        when 0xF0
          advance(channel)
          channel.initial_noise = @module.u8(channel.address)
        when 0xF1
          init_sample = false
        when 0xF2
          init_ornament = false
        when 0xF3
          init_sample = false
          init_ornament = false
        when 0xF4
          advance(channel)
          @delay = @module.u8(channel.address)
        when 0xF5, 0xF6
          advance(channel)
          step = s8(@module.u8(channel.address)) * 16
          channel.ton_slide_step = s16(byte == 0xF5 ? -step : step)
          channel.ton_sliding_counter = 255
        when 0xF7, 0xF9
          advance(channel)
          init_sample = false if byte == 0xF7
          portamento(channel, byte == 0xF7)
        when 0xF8, 0xFA, 0xFC, 0xFE
          @shape = byte - 0xF0
        when 0xFB
          advance(channel)
          amplitude_slide(channel, @module.u8(channel.address))
        end
        advance(channel)
      end
      channel.skip_counter = channel.notes_to_skip
    end

    private def start_note(channel : Channel, note : Int32, init_sample : Bool, init_ornament : Bool) : Nil
      channel.note = note
      advance(channel)
      channel.current_noise = channel.initial_noise
      channel.current_ton_sliding = 0 if s8(channel.ton_sliding_counter) <= 0
      if init_sample
        channel.addition_to_amplitude = 0
        channel.ton_deviation = 0
        channel.point_in_sample = channel.initial_point_in_sample
        channel.sound_enabled = true
        channel.sample_finished = false
        channel.break_sample_loop = false
      end
      if init_ornament
        channel.point_in_ornament = channel.initial_point_in_ornament
        channel.addition_to_note = 0
      end
      if channel.envelope_enabled?
        @envelope_low = @module.u8(channel.address)
        advance(channel)
      end
    end

    # Commands 0xF7 (with *with_slide*: the running slide is counted in) and 0xF9: a glide from the
    # current note to the note that follows the parameter, in the given number of interrupts.
    private def portamento(channel : Channel, with_slide : Bool) : Nil
      ticks = s8(@module.u8(channel.address))
      target = @module.u8(channel.address + 1)
      delta = if target <= LAST_NOTE
                slide = with_slide ? channel.current_ton_sliding.tdiv(16) : 0
                NOTE_TABLE[channel.note] + slide - NOTE_TABLE[target]
              else
                channel.current_ton_sliding.tdiv(16)
              end
      delta = s16(s16(delta) << 4)
      raise Tunes::FormatError.new("ASC: a portamento of 0 interrupts") if ticks == 0
      channel.ton_slide_step = s16(-delta.tdiv(ticks))
      channel.current_ton_sliding = s16(delta - delta.remainder(ticks))
      channel.ton_sliding_counter = u8(ticks)
    end

    # Command 0xFB. Bit 5 clear: the amplitude rises; the counter holds the period in bits 7-3.
    # Bit 5 set: it falls, and the reference player stores the period as below (bit 0 is the sign).
    private def amplitude_slide(channel : Channel, value : Int32) : Nil
      channel.amplitude_delay = if value & 0x20 == 0
                                  u8(value << 3)
                                else
                                  u8(((value << 3) ^ 0xF8) + 9)
                                end
      channel.amplitude_delay_counter = channel.amplitude_delay
    end

    # One interrupt of one channel: the sample line and ornament line give the period, amplitude,
    # noise or envelope change and the mixer bits.
    private def update(channel : Channel) : Nil # ameba:disable Metrics/CyclomaticComplexity
      if channel.sample_finished? || !channel.sound_enabled?
        channel.amplitude = 0
      else
        step_amplitude_delay(channel)
        line = channel.point_in_sample
        b0 = @module.u8(line)
        b2 = @module.u8(line + 2)
        channel.loop_point_in_sample = line if b0 & 0x80 != 0
        channel.sample_finished = true if b0 & 0x60 == 0x20
        channel.ton_deviation = (channel.ton_deviation + s8(@module.u8(line + 1))) & 0xFFFF
        @mixer = ((b2 & 9) << 3) | @mixer
        envelope_line = b2 & 6 == 2
        if b2 & 6 == 4
          channel.addition_to_amplitude -= 1 if channel.addition_to_amplitude > -15
        elsif b2 & 6 == 6
          channel.addition_to_amplitude += 1 if channel.addition_to_amplitude < 15
        end
        amplitude = u8(u8(channel.addition_to_amplitude) + (b2 >> 4))
        amplitude = s8(amplitude) < 0 ? 0 : {amplitude, 15}.min
        amplitude = (amplitude * (channel.volume + 1)) >> 4
        change = s8(b0 << 3).tdiv(8)
        if envelope_line && @mixer & 64 != 0
          @envelope_low = u8(@envelope_low + change)
        else
          channel.current_noise = u8(channel.current_noise + change)
        end
        channel.point_in_sample = (line + 3) & 0xFFFF
        if b0 & 0x40 != 0
          if !channel.break_sample_loop?
            channel.point_in_sample = channel.loop_point_in_sample
          elsif b0 & 0x20 != 0
            channel.sample_finished = true
          end
        end
        step_ornament(channel)
        @noise = (u8(channel.current_ton_sliding >> 8) + channel.current_noise) & 0x1F if @mixer & 64 == 0
        note = s8(channel.note + channel.addition_to_note).clamp(0, LAST_NOTE)
        slide = channel.current_ton_sliding.tdiv(16) & 0xFFFF
        channel.ton = (NOTE_TABLE[note] + channel.ton_deviation + slide) & 0xFFF
        step_tone_slide(channel)
        amplitude |= 0x10 if channel.envelope_enabled? && envelope_line
        channel.amplitude = amplitude
      end
      @mixer >>= 1
    end

    private def step_amplitude_delay(channel : Channel) : Nil
      counter = channel.amplitude_delay_counter
      return if counter == 0
      if counter >= 16
        channel.amplitude_delay_counter = counter - 8
        if channel.addition_to_amplitude < -15
          channel.addition_to_amplitude += 1
        elsif channel.addition_to_amplitude > 15
          channel.addition_to_amplitude -= 1
        end
      else
        if counter & 1 != 0
          channel.addition_to_amplitude -= 1 if channel.addition_to_amplitude > -15
        elsif channel.addition_to_amplitude < 15
          channel.addition_to_amplitude += 1
        end
        channel.amplitude_delay_counter = channel.amplitude_delay
      end
    end

    private def step_ornament(channel : Channel) : Nil
      line = channel.point_in_ornament
      o0 = @module.u8(line)
      channel.loop_point_in_ornament = line if o0 & 0x80 != 0
      channel.addition_to_note = u8(channel.addition_to_note + @module.u8(line + 1))
      channel.current_noise = u8(channel.current_noise + ((-(o0 & 0x10)) | o0))
      channel.point_in_ornament = (line + 2) & 0xFFFF
      channel.point_in_ornament = channel.loop_point_in_ornament if o0 & 0x40 != 0
    end

    private def step_tone_slide(channel : Channel) : Nil
      return if channel.ton_sliding_counter == 0
      channel.ton_sliding_counter -= 1 if s8(channel.ton_sliding_counter) > 0
      channel.current_ton_sliding = s16(channel.current_ton_sliding + channel.ton_slide_step)
    end

    # Writes the registers that changed since the last interrupt, then the envelope shape if a
    # command set one (writing it restarts the envelope, so it goes last). The player never sets R12.
    private def emit(time : Int64, writes : Array(Tunes::Write)) : Nil
      values = [
        @channels[0].ton & 0xFF, @channels[0].ton >> 8,
        @channels[1].ton & 0xFF, @channels[1].ton >> 8,
        @channels[2].ton & 0xFF, @channels[2].ton >> 8,
        @noise, @mixer,
        @channels[0].amplitude, @channels[1].amplitude, @channels[2].amplitude,
        @envelope_low,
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
