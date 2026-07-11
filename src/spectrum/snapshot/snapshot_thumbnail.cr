# Extracts the SCREEN$ (6912 bytes) from a snapshot for preview thumbnails
# (Snapshots panel, file browser), without instantiating an emulator.
#
# The screen is the first 6912 bytes of the RAM page mapped at 0x4000: page 5
# for 48K and for 128K-family machines in their normal mode, or page 7 when
# the 128K shadow screen is selected (port 0x7FFD bit 3).
#
# Byte-format parsing is delegated to the loaders so the format knowledge
# lives in one place:
# - SZX: `SzxFile.each_chunk` / `SzxFile.decode_ramp`.
# - Z80 (v1/v2/v3): `Z80File.compressed?` / `classify_z80_hw_mode` /
#   `decompress`; this file only locates the screen page.
#
# Mirrors `Spectrum::Tape::Thumbnail` (.tap/.tzx).

require "./szxfile"
require "./z80file"
require "../ula/screen_renderer"

module Spectrum::Snapshot::Thumbnail
  SCREEN_SIZE        = 6912
  NORMAL_SCREEN_PAGE = 5_u8
  SHADOW_SCREEN_PAGE = 7_u8

  # Returns a 256x192x3 RGB24 buffer decoded from the snapshot's screen, or
  # nil for an unsupported/malformed file or any I/O error.
  def self.extract_screen(path : String) : Bytes?
    return nil unless File.exists?(path)
    data = File.read(path).to_slice
    case File.extname(path).downcase
    when ".szx" then extract_szx(data)
    when ".z80" then extract_z80(data)
    else             nil
    end
  rescue
    nil
  end

  # --- SZX ---

  def self.extract_szx(data : Bytes) : Bytes?
    return nil if data.size < 8
    return nil unless data[0, 4] == SzxFile::MAGIC

    screen_page, raw_pages = scan_chunks(data)
    chunk = raw_pages[screen_page]? || raw_pages[NORMAL_SCREEN_PAGE]?
    return nil unless chunk

    decoded = SzxFile.decode_ramp(chunk)
    return nil unless decoded && decoded[1].size >= SCREEN_SIZE

    Spectrum::ULA::ScreenRenderer.render(decoded[1][0, SCREEN_SIZE])
  end

  # Walks the chunk list, returning the on-screen page number (5, or 7 when
  # the 128K shadow screen is selected) and a map of page_num => raw (still
  # zlib-compressed) RAMP payload. Only the chosen page is inflated later.
  private def self.scan_chunks(data : Bytes) : {UInt8, Hash(UInt8, Bytes)}
    screen_page = NORMAL_SCREEN_PAGE
    raw_pages = {} of UInt8 => Bytes

    SzxFile.each_chunk(data) do |id, chunk_data|
      case id
      when "SPCR"
        # Byte 1 is port 0x7FFD; bit 3 selects the shadow screen (page 7).
        screen_page = SHADOW_SCREEN_PAGE if chunk_data.size > 1 && (chunk_data[1] & 0x08) != 0
      when "RAMP"
        raw_pages[chunk_data[2]] = chunk_data if chunk_data.size >= 3
      end
    end

    {screen_page, raw_pages}
  end

  # --- Z80 ---

  # .z80 page numbering for the screen RAM bank: RAM5 = page 8, RAM7 = page 10.
  Z80_SCREEN_PAGE        =  8_u8
  Z80_SHADOW_SCREEN_PAGE = 10_u8

  def self.extract_z80(data : Bytes) : Bytes?
    return nil if data.size < 30
    compressed = Z80File.compressed?(data)

    screen =
      if read16(data, 6) != 0
        # v1: 48K, screen at the start of the 48KB block after the 30-byte header.
        z80_screen(data, 30, data.size, compressed)
      else
        return nil if data.size < 36
        ext_len = read16(data, 30)
        block_start = 32 + ext_len.to_i32
        # Only 128K-class machines have a shadow screen (page 7 / .z80 page 10).
        shadow = Z80File.classify_z80_hw_mode(ext_len, data[34]) != :machine_48k &&
                 (data[35] & 0x08) != 0
        page = shadow ? Z80_SHADOW_SCREEN_PAGE : Z80_SCREEN_PAGE
        z80_screen_from_blocks(data, block_start, page)
      end

    screen ? Spectrum::ULA::ScreenRenderer.render(screen) : nil
  end

  # Walks v2/v3 memory blocks for the one holding *page*, returning its screen
  # (first 6912 bytes). Each block is a 2-byte length + 1-byte page, then the
  # data (0xFFFF length = 16KB uncompressed, else ED-ED compressed).
  private def self.z80_screen_from_blocks(data : Bytes, offset : Int32, page : UInt8) : Bytes?
    pos = offset
    while pos + 3 <= data.size
      block_len = read16(data, pos)
      block_page = data[pos + 2]
      pos += 3
      raw_len = block_len == 0xFFFF_u16 ? 0x4000 : block_len.to_i32
      return z80_screen(data, pos, pos + raw_len, block_len != 0xFFFF_u16) if block_page == page
      pos += raw_len
    end
    nil
  end

  # 6912 screen bytes from data[pos...limit]: a raw slice, or the ED-ED scheme
  # decoded via Z80File when *compressed*. Returns nil if a raw screen would
  # run past the end of the file.
  private def self.z80_screen(data : Bytes, pos : Int32, limit : Int32, compressed : Bool) : Bytes?
    if compressed
      Z80File.decompress(data, pos, limit, SCREEN_SIZE)
    elsif pos + SCREEN_SIZE <= data.size
      data[pos, SCREEN_SIZE]
    else
      nil
    end
  end

  private def self.read16(data : Bytes, offset : Int32) : UInt16
    data[offset].to_u16 | (data[offset + 1].to_u16 << 8)
  end
end
