# .ym: register dumps of the YM2149 (Atari ST), packed with LHA or not.
# Layout, versions and unknown parts: documentation/file_formats/ay_music/ym.md.
#
# Plays YM3!, YM3b, YM5! and YM6! as plain register dumps. The special effects
# of YM5! and YM6! (SID voice, DigiDrum, Sinus SID, Sync Buzzer) need writes
# inside a frame and are not played; the info list says when a file uses them.
module Tunes::Formats::YM
  # The YM3 formats store no clock and no rate: the Atari ST values are used
  # and shown as assumed.
  DEFAULT_CLOCK_HZ = 2_000_000
  DEFAULT_RATE_HZ  =        50

  # Larger data is taken as a damaged header.
  MAX_UNPACKED_SIZE = 64 * 1024 * 1024

  ID_YM3  = "YM3!"
  ID_YM3B = "YM3b"
  ID_YM5  = "YM5!"
  ID_YM6  = "YM6!"
  CHECK   = "LeOnArD!"

  # Identifiers of the versions, packed or raw, that exist in the wild.
  KNOWN_IDS = ["YM2!", ID_YM3, ID_YM3B, "YM4!", ID_YM5, ID_YM6, "MIX1", "YMT1", "YMT2"]

  # A damaged archive header known from the wild: the header
  # length, checksum and compressed size are overwritten with "xx".
  DAMAGED_MARKER = "xx-lh5-xx\0\0"

  # What a version's header gives. Frames are `frames` long, with
  # `registers` bytes each (14 for YM3, 16 for YM5/6), in the layout of
  # `interleaved`; the data starts at `data_at`.
  private record Layout, id : String, frames : Int32, registers : Int32, interleaved : Bool, data_at : Int32,
    clock_hz : Int32, rate_hz : Int32, assumed : Bool, loop_frame : Int32, items : Array(Tunes::InfoItem)

  def self.parse(data : Bytes) : Tunes::Song
    raw = unpack(data)
    layout = read_layout(raw)
    writes, missing = frame_writes(raw, layout)
    info = layout.items.dup
    info << Tunes::InfoItem.new("Frames", layout.frames.to_s)
    unless missing == 0
      note = "#{missing} bytes shorter than the frame count says; missing values read as 0"
      info << Tunes::InfoItem.new("Frame data", note)
    end
    length = frame_time(layout.frames.to_i64, layout)
    looping = layout.loop_frame > 0 && layout.loop_frame < layout.frames
    loop_at = looping ? frame_time(layout.loop_frame.to_i64, layout) : nil
    Tunes::Song.new(writes, layout.clock_hz, 1, length, info, loop_at)
  end

  # Whether the first four bytes are the identifier of a YM version.
  def self.identifier?(data : Bytes) : Bool
    data.size >= 4 && KNOWN_IDS.includes?(String.new(data[0, 4], "ISO-8859-1"))
  end

  # The data of the file: unpacked when it is an LHA archive.
  private def self.unpack(data : Bytes) : Bytes
    return data if identifier?(data)
    if data.size >= DAMAGED_MARKER.bytesize && data[0, DAMAGED_MARKER.bytesize] == DAMAGED_MARKER.to_slice
      return unpack_damaged(data)
    end
    raise Tunes::FormatError.new("not a YM file: no known identifier and not an LHA archive") unless LHA.archive?(data)
    LHA.extract_first(data)
  rescue ex : LHA::Error
    raise Tunes::FormatError.new("YM file cannot be unpacked: #{ex.message}")
  end

  # The archive header is a level 0 header with its first two bytes and its
  # compressed size overwritten. The unpacked size, the name and the CRC-16
  # are intact, and the compressed data runs up to the zero byte that ends the
  # archive.
  private def self.unpack_damaged(data : Bytes) : Bytes
    name_length = data[21].to_i32
    start = 24 + name_length
    raise Tunes::FormatError.new("YM archive header is cut short") if data.size < start + 2
    original = u32le(data, 11)
    raise Tunes::FormatError.new("YM unpacked size is too large") if original > MAX_UNPACKED_SIZE
    crc = data[22 + name_length].to_u16 | (data[23 + name_length].to_u16 << 8)
    packed = data[start, data.size - start - 1]
    contents = LHA.decode("-lh5-", packed, original.to_i32)
    raise Tunes::FormatError.new("YM archive with a damaged header: CRC-16 mismatch") unless LHA.crc16(contents) == crc
    contents
  end

  private def self.read_layout(raw : Bytes) : Layout
    raise Tunes::FormatError.new("YM file is too short") if raw.size < 4
    id = String.new(raw[0, 4], "ISO-8859-1")
    case id
    when ID_YM3, ID_YM3B then read_ym3(raw, id)
    when ID_YM5, ID_YM6  then read_ym5(raw, id)
    else
      raise Tunes::FormatError.new("YM version #{id} is not supported")
    end
  end

  # YM3!: the identifier, then 14 registers per frame, all frames of register
  # 0 first. YM3b adds a 32-bit loop frame at the end of the file.
  private def self.read_ym3(raw : Bytes, id : String) : Layout
    tail = id == ID_YM3B ? 4 : 0
    frames = (raw.size - 4 - tail) // 14
    loop_frame = tail == 4 && raw.size >= 8 ? u32le(raw, raw.size - 4).to_i32 : 0
    items = [Tunes::InfoItem.new("Format", "YM (#{id})"),
             Tunes::InfoItem.new("Player frequency", "#{DEFAULT_RATE_HZ} Hz", true),
             Tunes::InfoItem.new("Chip clock", "#{DEFAULT_CLOCK_HZ} Hz", true)]
    items << Tunes::InfoItem.new("Loop frame", loop_frame.to_s) if tail == 4
    Layout.new(id, frames, 14, true, 4, DEFAULT_CLOCK_HZ, DEFAULT_RATE_HZ, true, loop_frame, items)
  end

  # YM5! and YM6!: a header of big-endian fields, digidrum samples, three
  # strings, then 16 bytes per frame.
  private def self.read_ym5(raw : Bytes, id : String) : Layout
    raise Tunes::FormatError.new("#{id} header is cut short") if raw.size < 34
    unless String.new(raw[4, 8], "ISO-8859-1") == CHECK
      raise Tunes::FormatError.new("#{id} header has no LeOnArD! check string")
    end
    frames = u32be(raw, 12)
    attributes = u32be(raw, 16)
    drums = u16be(raw, 20)
    clock = u32be(raw, 22)
    rate = u16be(raw, 26)
    loop_frame = u32be(raw, 28)
    extra = u16be(raw, 32)
    if clock == 0 || clock > Int32::MAX || rate == 0 || frames * 16 > MAX_UNPACKED_SIZE
      raise Tunes::FormatError.new("#{id} header has a chip clock, player rate or frame count that cannot be right")
    end
    pos = 34 + extra
    drums.times do
      raise Tunes::FormatError.new("#{id} digidrum samples are cut short") if pos + 4 > raw.size
      pos += 4 + u32be(raw, pos).to_i32
    end
    strings = Array(String).new
    3.times do
      stop = pos <= raw.size ? raw.index(0_u8, pos) : nil
      raise Tunes::FormatError.new("#{id} text is not zero-terminated") unless stop
      strings << String.new(raw[pos, stop - pos], "ISO-8859-1")
      pos = stop + 1
    end
    items = ym5_items(id, strings, clock, rate, loop_frame, attributes, drums)
    interleaved = (attributes & 1) != 0
    Layout.new(id, frames.to_i32, 16, interleaved, pos, clock.to_i32, rate.to_i32, false, loop_frame.to_i32, items)
  end

  private def self.ym5_items(id : String, strings : Array(String), clock : UInt32, rate : Int32, loop_frame : UInt32,
                             attributes : UInt32, drums : Int32) : Array(Tunes::InfoItem)
    items = [Tunes::InfoItem.new("Format", "YM (#{id})")]
    {"Title" => strings[0], "Author" => strings[1], "Comment" => strings[2]}.each do |label, text|
      items << Tunes::InfoItem.new(label, text) unless text.empty?
    end
    items << Tunes::InfoItem.new("Chip clock", "#{clock} Hz")
    items << Tunes::InfoItem.new("Player frequency", "#{rate} Hz")
    items << Tunes::InfoItem.new("Loop frame", loop_frame.to_s)
    items << Tunes::InfoItem.new("Interleaved", (attributes & 1) != 0 ? "yes" : "no")
    items << Tunes::InfoItem.new("Attribute bits 3 and up", "set (meaning unknown)") unless attributes >> 3 == 0
    items << Tunes::InfoItem.new("DigiDrum samples", "#{drums} (not played)") unless drums == 0
    items
  end

  private def self.frame_time(frame : Int64, layout : Layout) : Int64
    (frame.to_f64 * layout.clock_hz / layout.rate_hz).round.to_i64
  end

  # Writes of registers 0 to 13 for every frame, and how many bytes of frame
  # data the file lacks. A value of 255 in register 13 means no write. A frame
  # count beyond the data reads the missing bytes as 0.
  private def self.frame_writes(raw : Bytes, layout : Layout) : {Array(Tunes::Write), Int32}
    writes = Array(Tunes::Write).new(layout.frames * 14)
    needed = layout.frames * layout.registers
    layout.frames.times do |frame|
      time = frame_time(frame.to_i64, layout)
      14.times do |reg|
        index = layout.interleaved ? reg * layout.frames + frame : frame * layout.registers + reg
        value = raw[layout.data_at + index]? || 0_u8
        next if reg == 13 && value == 0xFF
        writes << Tunes::Write.new(time, 0_u8, reg.to_u8, value)
      end
    end
    available = {raw.size - layout.data_at, 0}.max
    {writes, {needed - available, 0}.max}
  end

  private def self.u16be(data : Bytes, pos : Int32) : Int32
    (data[pos].to_i32 << 8) | data[pos + 1]
  end

  private def self.u32be(data : Bytes, pos : Int32) : UInt32
    (data[pos].to_u32 << 24) | (data[pos + 1].to_u32 << 16) | (data[pos + 2].to_u32 << 8) | data[pos + 3]
  end

  private def self.u32le(data : Bytes, pos : Int32) : UInt32
    data[pos].to_u32 | (data[pos + 1].to_u32 << 8) | (data[pos + 2].to_u32 << 16) | (data[pos + 3].to_u32 << 24)
  end
end
