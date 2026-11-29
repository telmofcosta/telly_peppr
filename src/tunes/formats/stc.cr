# .stc: a compiled Sound Tracker module, played by running its patterns once per interrupt and recording
# the AY register writes. Layout, player rules and unknown parts: documentation/file_formats/ay_music/stc.md.
module Tunes::Formats::STC
  # The file does not store the chip clock or the interrupt rate. The 128K Spectrum values are used and
  # shown as assumed.
  DEFAULT_CLOCK_HZ = 1_773_400
  DEFAULT_RATE_HZ  =        50

  HEADER_SIZE   = 0x1B
  SAMPLE_SIZE   = 0x63
  ORNAMENT_SIZE = 0x21
  PATTERN_SIZE  =    7
  # The text block that some compilers put just before the pattern table.
  ID_BLOCK_SIZE = 55
  STC_ID        = "SOUND TRACKER COMPILATION OF "
  KSA_ID        = "KSA SOFTWARE COMPILATION OF "
  # The 18-byte name field at offset 7 holds one of these when it names the program, not the song.
  PROGRAM_NAMES = [
    "SONG BY ST COMPILE", "SONG BY MB COMPILE", "SONG BY ST-COMPILE", "SOUND TRACKER v1.1",
    "S.T.FULL EDITION  ", "SOUND TRACKER v1.3", " STU SONG COMPILER", "(C) KLAV \"S_SONIC\"",
  ]
  TRAILER_SIZE = 16
  TRAILER_ID   = "02TS"
  # The reference reader works on a 64 KiB memory image.
  ADDRESS_LIMIT = 65536
  # A module that has not ended after this many interrupts (5.5 hours) is rejected.
  MAX_INTERRUPTS = 1_000_000

  # Periods of notes 0 to 95.
  NOTE_TABLE = [
    0xEF8, 0xE10, 0xD60, 0xC80, 0xBD8, 0xB28, 0xA88, 0x9F0, 0x960, 0x8E0, 0x858, 0x7E0,
    0x77C, 0x708, 0x6B0, 0x640, 0x5EC, 0x594, 0x544, 0x4F8, 0x4B0, 0x470, 0x42C, 0x3F0,
    0x3BE, 0x384, 0x358, 0x320, 0x2F6, 0x2CA, 0x2A2, 0x27C, 0x258, 0x238, 0x216, 0x1F8,
    0x1DF, 0x1C2, 0x1AC, 0x190, 0x17B, 0x165, 0x151, 0x13E, 0x12C, 0x11C, 0x10B, 0x0FC,
    0x0EF, 0x0E1, 0x0D6, 0x0C8, 0x0BD, 0x0B2, 0x0A8, 0x09F, 0x096, 0x08E, 0x085, 0x07E,
    0x077, 0x070, 0x06B, 0x064, 0x05E, 0x059, 0x054, 0x04F, 0x04B, 0x047, 0x042, 0x03F,
    0x03B, 0x038, 0x035, 0x032, 0x02F, 0x02C, 0x02A, 0x027, 0x025, 0x023, 0x021, 0x01F,
    0x01D, 0x01C, 0x01A, 0x019, 0x017, 0x016, 0x015, 0x013, 0x012, 0x011, 0x010, 0x00F,
  ]

  # Whether *data* is an STC module: the layout checks of the reference reader, then its length
  # calculation must succeed and give more than 0 interrupts.
  def self.identifier?(data : Bytes) : Bool
    return false unless layout?(data)
    length_interrupts(ModuleFile.new(data)) > 0
  rescue Tunes::FormatError
    false
  end

  def self.parse(data : Bytes) : Tunes::Song
    if pair?(data)
      raise Tunes::FormatError.new("STC: a TurboSound pair of two modules (02TS) is not supported")
    end
    raise Tunes::FormatError.new("STC: not a Sound Tracker module") unless layout?(data)
    file = ModuleFile.new(data)
    chip = Chip.new(file)
    writes = Array(Tunes::Write).new
    frame = 0
    loop do
      raise Tunes::FormatError.new("STC: the music does not end") if frame >= MAX_INTERRUPTS
      chip.interrupt(frame_time(frame.to_i64), writes)
      break if chip.ended?
      frame += 1
    end
    writes.reject! { |write| write.time >= frame_time(frame.to_i64) }
    Tunes::Song.new(writes, DEFAULT_CLOCK_HZ, 1, frame_time(frame.to_i64), info_items(file, frame), 0_i64)
  end

  # Chip clock at which interrupt number *frame* starts.
  def self.frame_time(frame : Int64) : Int64
    (frame.to_f64 * DEFAULT_CLOCK_HZ / DEFAULT_RATE_HZ).round.to_i64
  end

  # The length in interrupts by the reference reader's calculation (GetTimeSTC): for every position,
  # the lines of channel A of its pattern are counted, each line counting its line length (1 at the
  # start of every pattern), and the sum is multiplied by the delay.
  def self.length_interrupts(file : ModuleFile) : Int32
    lines = 0
    (0..file.last_position).each do |position|
      address = file.pattern_entry(file.u8(file.positions_pointer + 1 + position * 2)) + 1
      address = file.u16(address)
      length = 1
      while (byte = file.u8(address)) != 0xFF
        case byte
        when 0x00..0x5F, 0x80, 0x81 then lines += length
        when 0xA1..0xE0             then length = byte - 0xA0
        when 0x83..0x8E             then address += 1
        end
        address += 1
        raise Tunes::FormatError.new("STC: a pattern runs past 64 KiB") if address >= ADDRESS_LIMIT
      end
    end
    lines * file.delay
  end

  # The 16-byte trailer of two modules in one file, as the PT3 page describes it, with sizes that add
  # up to the rest of the file.
  private def self.pair?(data : Bytes) : Bool
    return false unless data.size > TRAILER_SIZE
    trailer = data[data.size - TRAILER_SIZE, TRAILER_SIZE]
    return false unless String.new(trailer[12, 4], "ISO-8859-1") == TRAILER_ID
    first = trailer[4].to_i32 | (trailer[5].to_i32 << 8)
    second = trailer[10].to_i32 | (trailer[11].to_i32 << 8)
    first + second == data.size - TRAILER_SIZE
  end

  # The structural checks of the reference reader (FoundSTC): where the position list, the ornaments
  # and the pattern table lie relative to each other, ornament 0 all zero, a 0xFF after the pattern
  # table, a 0xFF before the last channel stream and a 0xFF that ends it. A 55-byte gap before the
  # pattern table must hold one of the two compiler texts.
  private def self.layout?(data : Bytes) : Bool # ameba:disable Metrics/CyclomaticComplexity
    file = ModuleFile.new(data)
    size = data.size
    return false if size < 6
    positions = file.positions_pointer
    ornaments = file.ornaments_pointer
    patterns = file.patterns_pointer
    return false if positions > size
    ornaments_to_patterns = patterns - ornaments
    return false if ornaments_to_patterns <= 0
    positions_from_ornaments = positions - ornaments
    return false if positions_from_ornaments == 0
    with_id = false
    if positions_from_ornaments > 0
      return false unless positions_from_ornaments % ORNAMENT_SIZE == 0
    elsif ornaments_to_patterns % ORNAMENT_SIZE != 0
      return false if ornaments_to_patterns < ID_BLOCK_SIZE
      return false unless (ornaments_to_patterns - ID_BLOCK_SIZE) % ORNAMENT_SIZE == 0
      with_id = true
    end
    list_size = file.u8(positions) * 2 + 3
    if positions_from_ornaments < 0
      return false unless list_size + positions_from_ornaments == 0
    elsif list_size + positions - patterns != 0
      return false if patterns < ID_BLOCK_SIZE + 27 || list_size + positions - patterns + ID_BLOCK_SIZE != 0
      with_id = true
    end
    return false if ornaments + ORNAMENT_SIZE > size
    return false unless (0...ORNAMENT_SIZE).all? { |i| file.u8(ornaments + i) == 0 }
    return false if patterns > size
    at = patterns
    highest = 0
    while at + 6 <= size && file.u8(at) != 0xFF
      3.times { |i| highest = {highest, file.u16(at + 1 + i * 2)}.max }
      at += PATTERN_SIZE
    end
    return false unless file.u8(at) == 0xFF
    return false if highest > size || file.u8(highest - 1) != 0xFF
    loop do
      highest += 1 if (0x83..0x8E).includes?(file.u8(highest))
      highest += 1
      return false if highest > size
      break if file.u8(highest) == 0xFF
    end
    return true unless with_id
    file.text?(patterns - ID_BLOCK_SIZE, STC_ID) || file.text?(patterns - ID_BLOCK_SIZE, KSA_ID)
  rescue Tunes::FormatError
    false
  end

  private def self.info_items(file : ModuleFile, frames : Int32) : Array(Tunes::InfoItem)
    title, author = file.title_and_author
    items = [Tunes::InfoItem.new("Format", "STC (Sound Tracker compiled)")]
    items << Tunes::InfoItem.new("Title", title)
    items << Tunes::InfoItem.new("Author", author) if author
    items << Tunes::InfoItem.new("Name field", file.name) if PROGRAM_NAMES.includes?(file.name)
    items << Tunes::InfoItem.new("Delay", file.delay.to_s)
    items << Tunes::InfoItem.new("Positions", (file.last_position + 1).to_s)
    items << Tunes::InfoItem.new("Loop position", "0")
    items << Tunes::InfoItem.new("Player frequency", "#{DEFAULT_RATE_HZ} Hz", true)
    items << Tunes::InfoItem.new("Chip clock", "#{DEFAULT_CLOCK_HZ} Hz", true)
    items << Tunes::InfoItem.new("Interrupts", frames.to_s)
  end

  # One module: reads of its bytes are checked, so a pointer to somewhere outside it is an error.
  class ModuleFile
    def initialize(@data : Bytes)
    end

    def u8(at : Int32) : Int32
      raise Tunes::FormatError.new("STC: offset #{at} is outside the module") if at < 0 || at >= @data.size
      @data[at].to_i32
    end

    def u16(at : Int32) : Int32
      u8(at) | (u8(at + 1) << 8)
    end

    def delay : Int32
      u8(0)
    end

    def positions_pointer : Int32
      u16(1)
    end

    def ornaments_pointer : Int32
      u16(3)
    end

    def patterns_pointer : Int32
      u16(5)
    end

    # The position list's first byte: the index of the last position.
    def last_position : Int32
      u8(positions_pointer)
    end

    # The 18-byte name field at offset 7.
    def name : String
      String.new(@data[7, 18], "ISO-8859-1")
    end

    def text?(at : Int32, text : String) : Bool
      at >= 0 && at + text.size <= @data.size && String.new(@data[at, text.size], "ISO-8859-1") == text
    end

    # The title and author as the reference reader shows them: the name field unless it is a program
    # name, with the two bytes of the size field added when that field does not hold the file size and
    # they are printable; and the texts of the compiler block before the pattern table.
    def title_and_author : {String, String?}
      title = PROGRAM_NAMES.includes?(name) ? "" : name
      unless title.empty? || u16(0x19) == @data.size
        first, second = u8(0x19), u8(0x1A)
        if printable?(first)
          title += first.chr
          title += second.chr if printable?(second)
        end
      end
      author = nil
      block = ""
      if patterns_pointer >= ID_BLOCK_SIZE + 27
        at = patterns_pointer - ID_BLOCK_SIZE
        if text?(at, STC_ID)
          author = String.new(@data[at + 43, 12], "ISO-8859-1").strip
          block = String.new(@data[at + 29, 10], "ISO-8859-1").strip
        elsif text?(at, KSA_ID)
          block = String.new(@data[at + 28, 27], "ISO-8859-1").strip
        end
      end
      title = title.strip
      unless block.empty?
        title = title.empty? ? block : (title == block ? title : "#{block} (#{title})")
      end
      {title, author}
    end

    # Address of the pattern table entry of pattern *number*: the first 7-byte entry whose number byte
    # matches, searched without a limit as the reference player does.
    def pattern_entry(number : Int32) : Int32
      at = patterns_pointer
      until u8(at) == number
        at += PATTERN_SIZE
        raise Tunes::FormatError.new("STC: pattern #{number} is not in the module") if at >= ADDRESS_LIMIT - 1
      end
      at
    end

    # Address of the 96 data bytes of sample *number*.
    def sample(number : Int32) : Int32
      at = HEADER_SIZE
      until u8(at) == number
        at += SAMPLE_SIZE
      end
      at + 1
    end

    # Address of the 32 offsets of ornament *number*.
    def ornament(number : Int32) : Int32
      at = ornaments_pointer
      until u8(at) == number
        at += ORNAMENT_SIZE
      end
      at + 1
    end

    private def printable?(byte : Int32) : Bool
      byte >= 0x20 && byte <= 0x7F
    end
  end

  # The state of one channel. The integer widths of the reference player are kept by the wrap helpers.
  private class Channel
    property address = 0
    property sample = 0
    property ornament = 0
    property ton = 0
    property amplitude = 0
    property note = 0
    property sample_position = 0
    property notes_to_skip = 0
    property sample_ticks = -1
    property skip_counter = 0
    property? envelope_enabled = false
  end

  # The player: STC_Get_Registers of the reference reader.
  private class Chip
    getter? ended = false

    @delay_counter = 1
    @position = 0
    @transposition = 0
    @noise = 0
    @envelope_low = 0
    @shape : Int32? = nil
    @mixer = 0
    @channels = [Channel.new, Channel.new, Channel.new]
    @registers = Array(Int32).new(12, 0)

    def initialize(@module : ModuleFile)
      ornament = @module.ornaments_pointer + 1
      @channels.each(&.ornament=(ornament))
      start_position
    end

    def interrupt(time : Int64, writes : Array(Tunes::Write)) : Nil
      @delay_counter = u8(@delay_counter - 1)
      if @delay_counter == 0
        @delay_counter = @module.delay
        a = @channels[0]
        a.skip_counter = s8(a.skip_counter - 1)
        if a.skip_counter < 0
          next_position if @module.u8(a.address) == 0xFF
          interpret(a)
        end
        @channels[1..].each do |channel|
          channel.skip_counter = s8(channel.skip_counter - 1)
          interpret(channel) if channel.skip_counter < 0
        end
      end
      @mixer = 0
      @channels.each { |channel| update(channel) }
      emit(time, writes)
    end

    private def next_position : Nil
      if @position == @module.last_position
        @position = 0
        @ended = true
      else
        @position += 1
      end
      start_position
    end

    private def start_position : Nil
      list = @module.positions_pointer + 1 + @position * 2
      @transposition = @module.u8(list + 1)
      entry = @module.pattern_entry(@module.u8(list))
      3.times { |i| @channels[i].address = @module.u16(entry + 1 + i * 2) }
    end

    # Reads the commands of *channel* up to its note, rest (0x80) or empty line (0x81).
    private def interpret(channel : Channel) : Nil
      loop do
        byte = @module.u8(channel.address)
        case byte
        when 0x00..0x5F
          channel.note = byte
          channel.sample_ticks = 32
          channel.sample_position = 0
          channel.address += 1
          break
        when 0x60..0x6F
          channel.sample = @module.sample(byte - 0x60)
        when 0x70..0x7F
          channel.ornament = @module.ornament(byte - 0x70)
          channel.envelope_enabled = false
        when 0x80
          channel.sample_ticks = -1
          channel.address += 1
          break
        when 0x81
          channel.address += 1
          break
        when 0x82
          channel.ornament = @module.ornament(0)
          channel.envelope_enabled = false
        when 0x83..0x8E
          @shape = byte - 0x80
          channel.address += 1
          @envelope_low = @module.u8(channel.address)
          channel.envelope_enabled = true
          channel.ornament = @module.ornament(0)
        else
          channel.notes_to_skip = u8(byte - 0xA1)
        end
        channel.address += 1
      end
      channel.skip_counter = s8(channel.notes_to_skip)
    end

    # One interrupt of one channel: the next sample line gives the amplitude, noise, mixer bits and the
    # deviation of the period of the note plus ornament plus transposition.
    private def update(channel : Channel) : Nil
      if channel.sample_ticks >= 0
        channel.sample_ticks = s8(channel.sample_ticks - 1)
        channel.sample_position = (channel.sample_position + 1) & 0x1F
        if channel.sample_ticks == 0
          loop_line = @module.u8(channel.sample + 0x60)
          if loop_line != 0
            channel.sample_position = loop_line & 0x1F
            channel.sample_ticks = s8(@module.u8(channel.sample + 0x61) + 1)
          else
            channel.sample_ticks = -1
          end
        end
      end
      if channel.sample_ticks >= 0
        line = channel.sample + ((channel.sample_position - 1) & 0x1F) * 3
        b0 = @module.u8(line)
        b1 = @module.u8(line + 1)
        if b1 & 0x80 != 0
          @mixer |= 64
        else
          @noise = b1 & 0x1F
        end
        @mixer |= 8 if b1 & 0x40 != 0
        channel.amplitude = b0 & 15
        offset = @module.u8(channel.ornament + ((channel.sample_position - 1) & 0x1F))
        index = u8(channel.note + offset + @transposition)
        index = 95 if index > 95
        deviation = @module.u8(line + 2) + ((b0 & 0xF0) << 4)
        channel.ton = (b1 & 0x20 != 0 ? NOTE_TABLE[index] + deviation : NOTE_TABLE[index] - deviation) & 0xFFF
        channel.amplitude |= 16 if channel.envelope_enabled?
      else
        channel.amplitude = 0
      end
      @mixer >>= 1
    end

    # Writes the registers that changed since the last interrupt, then the envelope shape if a command
    # set one (writing it restarts the envelope, so it goes last). R12 is never written by this player.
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
  end
end
