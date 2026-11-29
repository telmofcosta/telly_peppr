require "compress/gzip"

# .vgm and .vgz: a log of chip writes with waits, for many chips. Plays the
# AY8910 (command 0xA0, one or two chips) and skips the commands of every other
# chip. Layout, command sizes and unknown parts: documentation/file_formats/ay_music/vgm.md.
module Tunes::Formats::VGM
  # Waits are counted in samples of this rate.
  SAMPLE_RATE = 44100

  # Larger data is taken as damaged (a .vgz can expand a lot).
  MAX_SIZE = 64 * 1024 * 1024

  AY_CHIP_ID = 0x12

  CHIP_TYPES = {
    0x00 => "AY8910", 0x01 => "AY8912", 0x02 => "AY8913", 0x03 => "AY8930", 0x04 => "AY8914",
    0x10 => "YM2149", 0x11 => "YM3439", 0x12 => "YMZ284", 0x13 => "YMZ294",
  }

  # Operand bytes of the commands that are skipped (everything but the AY write
  # and the waits). A data block (0x67) is handled apart.
  private def self.operand_size(command : UInt8) : Int32?
    case command
    when 0x30..0x3F, 0x4F, 0x50, 0x94                   then 1
    when 0x40..0x4E, 0x51..0x5F, 0xA1..0xAF, 0xB0..0xBF then 2
    when 0x90, 0x91, 0x95, 0xE0..0xFF                   then 4
    when 0x92                                           then 5
    when 0x93                                           then 10
    when 0x68                                           then 11
    when 0xC0..0xDF                                     then 3
    end
  end

  # The samples a wait command waits, or nil for any other command.
  private def self.wait_of(command : UInt8) : Int64?
    case command
    when 0x62       then 735_i64
    when 0x63       then 882_i64
    when 0x70..0x7F then (command & 0x0F).to_i64 + 1
    when 0x80..0x8F then (command & 0x0F).to_i64
    end
  end

  # What the header says that playing needs.
  private record Header, version : UInt32, data_at : Int32, clock_hz : Int32, chips : Int32, chip_type : UInt8,
    flags : UInt8, rate : UInt32, loop_at : Int32?, gd3_at : Int32?, extra_at : Int32?

  def self.parse(data : Bytes) : Tunes::Song
    data = gunzip(data) if gzip?(data)
    header = read_header(data)
    check_second_clock(data, header)
    writes, samples, loop_sample, stop = read_commands(data, header)
    loop_clocks = loop_sample ? chip_time(loop_sample, header) : nil
    items = info_items(data, header, samples, loop_sample, stop)
    Tunes::Song.new(writes, header.clock_hz, header.chips, chip_time(samples, header), items, loop_clocks)
  end

  # Chip clocks at which *samples* of the file's 44100 Hz have passed.
  private def self.chip_time(samples : Int64, header : Header) : Int64
    (samples * header.clock_hz + SAMPLE_RATE // 2) // SAMPLE_RATE
  end

  # Whether the data starts with the VGM identifier or a gzip header.
  def self.identifier?(data : Bytes) : Bool
    (data.size >= 4 && data[0, 4] == "Vgm ".to_slice) || gzip?(data)
  end

  private def self.gzip?(data : Bytes) : Bool
    data.size >= 2 && data[0] == 0x1F && data[1] == 0x8B
  end

  private def self.gunzip(data : Bytes) : Bytes
    io = IO::Memory.new
    Compress::Gzip::Reader.open(IO::Memory.new(data)) do |gzip|
      IO.copy(gzip, io, MAX_SIZE + 1)
    end
    raise Tunes::FormatError.new("VGM data is larger than #{MAX_SIZE} bytes unpacked") if io.size > MAX_SIZE
    io.to_slice.dup
  rescue ex : Compress::Gzip::Error | Compress::Deflate::Error | IO::Error
    raise Tunes::FormatError.new("VGM gzip data is damaged: #{ex.message}")
  end

  # A header field, or 0 when it lies beyond the header: the data may start
  # inside the 256 byte header, and the bytes it overlaps count as zero.
  private def self.field(data : Bytes, data_at : Int32, offset : Int32) : UInt32
    return 0_u32 if offset + 4 > data_at || offset + 4 > data.size
    little_endian(data, offset)
  end

  private def self.little_endian(data : Bytes, offset : Int32) : UInt32
    data[offset].to_u32 | (data[offset + 1].to_u32 << 8) | (data[offset + 2].to_u32 << 16) |
      (data[offset + 3].to_u32 << 24)
  end

  private def self.byte_field(data : Bytes, data_at : Int32, offset : Int32) : UInt8
    offset < data_at && offset < data.size ? data[offset] : 0_u8
  end

  private def self.read_header(data : Bytes) : Header
    unless data.size >= 0x40 && data[0, 4] == "Vgm ".to_slice
      raise Tunes::FormatError.new("not a VGM file: missing Vgm identifier or header")
    end
    version = field(data, data.size, 0x08)
    data_at = data_start(data, version)
    raw = field(data, data_at, 0x74)
    clock = (raw & 0x3FFFFFFF).to_i32
    raise Tunes::FormatError.new("this VGM file has no AY8910 or YM2149 to play (its AY8910 clock is 0)") if clock == 0
    relative = ->(offset : Int32) {
      value = field(data, data_at, offset)
      value == 0 ? nil : offset + value.to_i32
    }
    Header.new(version, data_at, clock, (raw & 0x40000000) != 0 ? 2 : 1, byte_field(data, data_at, 0x78),
      byte_field(data, data_at, 0x79), field(data, data_at, 0x24), relative.call(0x1C), relative.call(0x14),
      version >= 0x170 ? relative.call(0xBC) : nil)
  end

  # Version 1.50 and later give the start of the data, relative to its field;
  # before that it is at 0x40.
  private def self.data_start(data : Bytes, version : UInt32) : Int32
    return 0x40 if version < 0x150
    offset = field(data, data.size, 0x34)
    start = offset == 0 ? 0x40_u32 : 0x34_u32 + offset
    unless start >= 0x40 && start <= data.size
      raise Tunes::FormatError.new("VGM data offset #{start} is outside the file")
    end
    start.to_i32
  end

  # The extra header may give the clock of the second chip. Only one clock is
  # played, so a different one is refused.
  private def self.check_second_clock(data : Bytes, header : Header) : Nil
    extra = header.extra_at
    return unless extra && header.chips == 2
    return if extra + 8 > data.size
    size = field(data, data.size, extra)
    return if size < 8
    list = extra + 4 + field(data, data.size, extra + 4).to_i32
    return if list >= data.size
    data[list].to_i32.times do |index|
      entry = list + 1 + index * 5
      break if entry + 5 > data.size
      next unless data[entry] == AY_CHIP_ID
      second = little_endian(data, entry + 1) & 0x3FFFFFFF
      if second != header.clock_hz
        raise Tunes::FormatError.new("the second AY8910 has a clock of #{second} Hz, not #{header.clock_hz} Hz: " \
                                     "not supported")
      end
    end
  end

  # Returns the AY writes (timed in chip clocks), the length in samples, the sample
  # of the loop point, and the text of why reading stopped early, if it did.
  private def self.read_commands(data : Bytes, header : Header) : {Array(Tunes::Write), Int64, Int64?, String?}
    writes = Array(Tunes::Write).new
    samples = 0_i64
    loop_sample = nil
    pos = header.data_at
    stop = nil
    while pos < data.size
      loop_sample = samples if header.loop_at == pos
      command = data[pos]
      pos += 1
      case command
      when 0xA0
        break unless pos + 2 <= data.size
        add_write(writes, samples, header, data[pos], data[pos + 1])
        pos += 2
      when 0x61
        break unless pos + 2 <= data.size
        samples += data[pos].to_i64 | (data[pos + 1].to_i64 << 8)
        pos += 2
      when 0x66 then break
      when 0x67
        break unless pos + 6 <= data.size
        pos += 6 + field(data, data.size, pos + 2).to_i32.clamp(0, data.size)
      else
        if wait = wait_of(command)
          samples += wait
        elsif size = operand_size(command)
          pos += size
        else
          stop = "unknown command 0x#{command.to_s(16).rjust(2, '0')} at offset #{pos - 1}"
          break
        end
      end
    end
    {writes, samples, loop_sample, stop}
  end

  # Register numbers above 13 (the I/O ports) are not written. A write for a
  # second chip in a file that has one chip is dropped.
  private def self.add_write(writes : Array(Tunes::Write), samples : Int64, header : Header, address : UInt8,
                             value : UInt8) : Nil
    chip = address >> 7
    reg = address & 0x7F
    return if reg > 13 || chip >= header.chips
    writes << Tunes::Write.new(chip_time(samples, header), chip, reg, value)
  end

  private def self.info_items(data : Bytes, header : Header, samples : Int64, loop_sample : Int64?,
                              stop : String?) : Array(Tunes::InfoItem)
    version = "#{((header.version >> 8) & 0xFF).to_s(16)}.#{(header.version & 0xFF).to_s(16).rjust(2, '0')}"
    items = [Tunes::InfoItem.new("Format", "VGM"), Tunes::InfoItem.new("Version", version)]
    items.concat(gd3_items(data, header.gd3_at))
    type = CHIP_TYPES[header.chip_type]? || "0x#{header.chip_type.to_s(16).rjust(2, '0')} (unknown)"
    items << Tunes::InfoItem.new("Chip", type)
    items << Tunes::InfoItem.new("Chip clock", "#{header.clock_hz} Hz")
    items << Tunes::InfoItem.new("Chips", header.chips.to_s)
    items << Tunes::InfoItem.new("AY flags", "0x#{header.flags.to_s(16).rjust(2, '0')}")
    items << Tunes::InfoItem.new("Recording rate", "#{header.rate} Hz") unless header.rate == 0
    items << Tunes::InfoItem.new("Loop", loop_sample ? "from sample #{loop_sample}" : "none")
    items << Tunes::InfoItem.new("Samples", samples.to_s)
    items << Tunes::InfoItem.new("Stopped early", stop) if stop
    items
  end

  GD3_LABELS = [{"Title", 0}, {"Game", 2}, {"System", 4}, {"Author", 6}]

  # The GD3 tag: eleven zero-terminated UTF-16 strings, in pairs of English and
  # Japanese for the first eight. A damaged tag is left out.
  private def self.gd3_items(data : Bytes, at : Int32?) : Array(Tunes::InfoItem)
    items = Array(Tunes::InfoItem).new
    return items unless at && at + 12 <= data.size && data[at, 4] == "Gd3 ".to_slice
    length = field(data, data.size, at + 8).to_i32
    body = data[at + 12, {length, data.size - at - 12}.min]
    strings = Array(String).new
    pos = 0
    while pos + 1 < body.size && strings.size < 11
      stop = pos
      while stop + 1 < body.size && !(body[stop] == 0 && body[stop + 1] == 0)
        stop += 2
      end
      strings << String.new(body[pos, stop - pos], "UTF-16LE")
      pos = stop + 2
    end
    return items if strings.size < 11
    GD3_LABELS.each do |label, index|
      texts = [strings[index], strings[index + 1]]
      texts.reject!(&.empty?)
      texts.uniq!
      text = texts.join(" / ")
      items << Tunes::InfoItem.new(label, text) unless text.empty?
    end
    {"Release date" => 8, "Converted by" => 9, "Notes" => 10}.each do |label, index|
      items << Tunes::InfoItem.new(label, strings[index]) unless strings[index].empty?
    end
    items
  end
end
