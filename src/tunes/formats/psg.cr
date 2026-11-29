# .psg: a log of AY register writes, grouped by interrupt. Layout and unknown
# parts: documentation/file_formats/ay_music/psg.md.
module Tunes::Formats::PSG
  HEADER_SIZE = 16

  # The file does not store the chip clock. The 128K Spectrum value is used
  # and shown as assumed.
  DEFAULT_CLOCK_HZ = 1_773_400
  # The file stores no rate before version 10 (and none when byte 5 is zero).
  DEFAULT_RATE_HZ = 50

  END_OF_INTERRUPT = 0xFF_u8
  SKIP_INTERRUPTS  = 0xFE_u8
  END_OF_MUSIC     = 0xFD_u8

  private record Header, version : UInt8, rate_hz : Int32, rate_stored : Bool

  def self.parse(data : Bytes) : Tunes::Song
    header = read_header(data)
    writes, frames = read_log(data, header.rate_hz)
    length = frame_time(frames, header.rate_hz)
    Tunes::Song.new(writes, DEFAULT_CLOCK_HZ, 1, length, info_items(data, header, frames))
  end

  private def self.read_header(data : Bytes) : Header
    unless data.size >= HEADER_SIZE && data[0, 4] == "PSG\x1A".to_slice
      raise Tunes::FormatError.new("not a PSG file: missing PSG + 0x1A header")
    end
    version = data[4]
    rate_stored = version >= 10 && data[5] != 0
    Header.new(version, rate_stored ? data[5].to_i32 : DEFAULT_RATE_HZ, rate_stored)
  end

  # Chip clock at which interrupt number *frame* starts.
  private def self.frame_time(frame : Int64, rate_hz : Int32) : Int64
    (frame.to_f64 * DEFAULT_CLOCK_HZ / rate_hz).round.to_i64
  end

  # Returns the writes and the number of interrupts in the log. Writes after
  # the last interrupt marker count as one more interrupt.
  private def self.read_log(data : Bytes, rate_hz : Int32) : {Array(Tunes::Write), Int64}
    writes = Array(Tunes::Write).new
    frame = 0_i64
    pending = false
    pos = HEADER_SIZE
    while pos < data.size
      byte = data[pos]
      pos += 1
      case byte
      when END_OF_INTERRUPT
        frame += 1
        pending = false
      when SKIP_INTERRUPTS
        break if pos >= data.size
        frame += data[pos].to_i64 * 4
        pos += 1
        pending = false
      when END_OF_MUSIC
        break
      else
        break if pos >= data.size
        # Registers 14 and 15 and the bytes 0x10-0xFC (other MSX devices)
        # carry a value byte that is not an AY register write.
        if byte < 14
          writes << Tunes::Write.new(frame_time(frame, rate_hz), 0_u8, byte, data[pos])
          pending = true
        end
        pos += 1
      end
    end
    {writes, pending ? frame + 1 : frame}
  end

  private def self.info_items(data : Bytes, header : Header, frames : Int64) : Array(Tunes::InfoItem)
    items = [Tunes::InfoItem.new("Format", "PSG"), Tunes::InfoItem.new("Version", header.version.to_s)]
    if header.version > 10
      items << Tunes::InfoItem.new("Version meaning", "not understood above 10", true)
    end
    items << Tunes::InfoItem.new("Player frequency", "#{header.rate_hz} Hz", !header.rate_stored)
    items << Tunes::InfoItem.new("Chip clock", "#{DEFAULT_CLOCK_HZ} Hz", true)
    unless data[6, 10].all?(&.zero?)
      items << Tunes::InfoItem.new("Header bytes 6-15", "not zero (meaning unknown)")
    end
    items << Tunes::InfoItem.new("Interrupts", frames.to_s)
  end
end
