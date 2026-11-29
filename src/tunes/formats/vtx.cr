# .vtx (Vortex): AY/YM register dumps in a text header and a packed payload.
# Layout, the old form and unknown parts: documentation/file_formats/ay_music/vtx.md.
module Tunes::Formats::VTX
  REGISTERS = 14

  # Larger register data is taken as a damaged header: an hour of music at 50 Hz is 2.5 MB.
  MAX_UNPACKED_SIZE = 64 * 1024 * 1024

  STEREO_MODES = ["Mono", "ABC", "ACB", "BAC", "BCA", "CAB", "CBA"]

  # What the header holds, before the strings.
  private record Header, old : Bool, chip : String, mode : UInt8, loop_frame : Int32,
    chip_clock_hz : Int32, rate_hz : Int32, year : Int32, size : Int32, strings_at : Int32

  def self.parse(data : Bytes) : Tunes::Song
    header = read_header(data)
    strings, payload_at = read_strings(data, header)
    registers = unpack(data[payload_at..], header.size)
    frames = header.size // REGISTERS
    writes = frame_writes(registers, frames, header)
    length = frame_time(frames.to_i64, header)
    loop_at = header.loop_frame < frames ? frame_time(header.loop_frame.to_i64, header) : nil
    Tunes::Song.new(writes, header.chip_clock_hz, 1, length, info_items(header, strings, frames), loop_at)
  end

  # Whether the first two bytes are a VTX identifier: `ay` or `ym`, and the
  # upper-case `AY` and `YM` of the old form.
  def self.identifier?(data : Bytes) : Bool
    return false if data.size < 2
    ["ay", "ym", "AY", "YM"].any? { |id| data[0] == id[0].ord && data[1] == id[1].ord }
  end

  private def self.read_header(data : Bytes) : Header
    unless identifier?(data) && data.size >= 14
      raise Tunes::FormatError.new("not a VTX file: missing ay, ym, AY or YM identifier")
    end
    old = data[0] < 'a'.ord
    chip = (data[0] == 'a'.ord || data[0] == 'A'.ord) ? "AY" : "YM"
    raise Tunes::FormatError.new("VTX header is cut short") if data.size < (old ? 14 : 16)
    clock = u32(data, 5)
    rate = data[9].to_i32
    size = u32(data, old ? 10 : 12)
    check_numbers(clock, rate, size)
    if old
      Header.new(true, chip, data[2], u16(data, 3), clock.to_i32, rate, 0, size.to_i32, 14)
    else
      Header.new(false, chip, data[2], u16(data, 3), clock.to_i32, rate, u16(data, 10), size.to_i32, 16)
    end
  end

  private def self.check_numbers(clock : UInt32, rate : Int32, size : UInt32) : Nil
    if clock == 0 || clock > Int32::MAX || rate == 0
      raise Tunes::FormatError.new("VTX header has a chip clock or player frequency of 0")
    end
    raise Tunes::FormatError.new("VTX unpacked size of #{size} bytes is too large") if size > MAX_UNPACKED_SIZE
  end

  # Zero-terminated strings: title and author, then (current form only) the
  # source program, the editor and a comment. Returns them and where the
  # packed data starts.
  private def self.read_strings(data : Bytes, header : Header) : {Array(String), Int32}
    strings = Array(String).new
    pos = header.strings_at
    (header.old ? 2 : 5).times do
      stop = data.index(0_u8, pos) || raise Tunes::FormatError.new("VTX text is not zero-terminated")
      strings << String.new(data[pos, stop - pos], "ISO-8859-1")
      pos = stop + 1
    end
    {strings, pos}
  end

  private def self.unpack(packed : Bytes, size : Int32) : Bytes
    LHA.decode("-lh5-", packed, size)
  rescue ex : LHA::Error
    raise Tunes::FormatError.new("VTX register data cannot be unpacked: #{ex.message}")
  end

  private def self.frame_time(frame : Int64, header : Header) : Int64
    (frame.to_f64 * header.chip_clock_hz / header.rate_hz).round.to_i64
  end

  # The data is stored register by register: all frames of register 0, then of
  # register 1, and so on. A value of 255 in register 13 means no write.
  private def self.frame_writes(registers : Bytes, frames : Int32, header : Header) : Array(Tunes::Write)
    writes = Array(Tunes::Write).new(frames * REGISTERS)
    frames.times do |frame|
      time = frame_time(frame.to_i64, header)
      REGISTERS.times do |reg|
        value = registers[reg * frames + frame]
        next if reg == 13 && value == 0xFF
        writes << Tunes::Write.new(time, 0_u8, reg.to_u8, value)
      end
    end
    writes
  end

  private def self.info_items(header : Header, strings : Array(String), frames : Int32) : Array(Tunes::InfoItem)
    items = [Tunes::InfoItem.new("Format", "VTX"),
             Tunes::InfoItem.new("Header", header.old ? "old form (Vortex before 2.00)" : "current form"),
             Tunes::InfoItem.new("Chip", header.chip)]
    mode = header.mode & 7
    items << Tunes::InfoItem.new("Stereo layout", STEREO_MODES[mode]? || "#{mode} (unknown)")
    items << Tunes::InfoItem.new("Mode bits 3-7", "not zero (meaning unknown)") unless header.mode >> 3 == 0
    items << Tunes::InfoItem.new("Chip clock", "#{header.chip_clock_hz} Hz")
    items << Tunes::InfoItem.new("Player frequency", "#{header.rate_hz} Hz")
    items << Tunes::InfoItem.new("Loop frame", header.loop_frame.to_s)
    items << Tunes::InfoItem.new("Year", header.year.to_s) unless header.year == 0
    labels = header.old ? ["Title", "Author"] : ["Title", "Author", "Source program", "Editor", "Comment"]
    labels.each_with_index do |label, i|
      items << Tunes::InfoItem.new(label, strings[i]) unless strings[i].empty?
    end
    items << Tunes::InfoItem.new("Frames", frames.to_s)
  end

  private def self.u16(data : Bytes, pos : Int32) : Int32
    data[pos].to_i32 | (data[pos + 1].to_i32 << 8)
  end

  private def self.u32(data : Bytes, pos : Int32) : UInt32
    data[pos].to_u32 | (data[pos + 1].to_u32 << 8) | (data[pos + 2].to_u32 << 16) | (data[pos + 3].to_u32 << 24)
  end
end
