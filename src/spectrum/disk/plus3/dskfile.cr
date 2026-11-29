# Parses CPC / ZX Spectrum +3 DSK and EDSK floppy disk image files
# into `Spectrum::Disk::Plus3::Disk` values. See `documentation/file_formats/dsk.md` for the on-disk
# format reference. The parser supports both flavors - Standard DSK
# with a fixed track length and Extended DSK with a per-track size
# table - distinguished by the start of the header signature.
#
# Usage:
#   disk = Spectrum::Disk::Plus3::DskFile.load("game.dsk")
#   fdc.disk = disk
class Spectrum::Disk::Plus3::DskFile
  # Only the start of each signature is checked: images exist whose signature
  # text varies after it, and whose track signature ends in spaces, not CR LF.
  STANDARD_SIGNATURE = "MV - CPC"
  EXTENDED_SIGNATURE = "EXTENDED"
  TRACK_SIGNATURE    = "Track-Info"

  DISK_INFO_BLOCK_SIZE  =  256
  TRACK_INFO_BLOCK_SIZE =  256
  SECTOR_INFO_SIZE      =    8
  TRACK_SIZE_TABLE_OFF  = 0x34
  TRACK_SIZE_GRANULE    =  256

  class FormatError < Exception
  end

  def self.load(path : String) : Spectrum::Disk::Plus3::Disk
    new(File.read(path).to_slice).parse
  end

  def initialize(@bytes : Bytes)
    @extended = false
    @cut_at_track = nil.as(Int32?)
  end

  def parse : Spectrum::Disk::Plus3::Disk
    if @bytes.size < DISK_INFO_BLOCK_SIZE
      raise FormatError.new("file too small (#{@bytes.size} bytes, need >= #{DISK_INFO_BLOCK_SIZE})")
    end

    @extended = detect_format

    cylinders = @bytes[0x30]
    heads = @bytes[0x31]
    raise FormatError.new("invalid head count #{heads} (must be 1 or 2)") if heads < 1 || heads > 2

    track_sizes = read_track_sizes(cylinders, heads)
    tracks = parse_tracks(cylinders, heads, track_sizes)
    raise FormatError.new("no track data in file") if tracks.empty?

    # A file that ends early holds fewer cylinders than its header claims.
    if cut = @cut_at_track
      cylinders = ((cut + heads - 1) // heads).to_u8
    end
    Spectrum::Disk::Plus3::Disk.new(cylinders, heads, tracks, write_protected: true)
  end

  # Distinguishes Standard from Extended by signature. Standard parsers
  # accept the same DIB layout for the first 0x30 bytes, so a Standard
  # file fed through the EDSK path would misread its track-size table.
  private def detect_format : Bool
    sig = String.new(@bytes[0, EXTENDED_SIGNATURE.bytesize])
    return true if sig == EXTENDED_SIGNATURE
    sig_std = String.new(@bytes[0, STANDARD_SIGNATURE.bytesize])
    return false if sig_std == STANDARD_SIGNATURE
    raise FormatError.new("unknown signature; not a DSK or EDSK file")
  end

  # For Standard: a single uint16 LE at 0x32 gives every track's size. For EDSK: a byte-per-track
  # table at 0x34 gives each track's size in 256-byte units (size = byte * 256). A 0 byte means the
  # track is absent (e.g. a sparse image with unformatted tracks).
  private def read_track_sizes(cylinders : UInt8, heads : UInt8) : Array(Int32)
    count = cylinders.to_i32 * heads.to_i32
    sizes = Array(Int32).new(count)
    if @extended
      if @bytes.size < TRACK_SIZE_TABLE_OFF + count
        raise FormatError.new("EDSK track table truncated (need #{count} bytes)")
      end
      count.times do |i|
        sizes << @bytes[TRACK_SIZE_TABLE_OFF + i].to_i32 * TRACK_SIZE_GRANULE
      end
    else
      raise FormatError.new("Standard DSK truncated") if @bytes.size < 0x34
      track_size = read_le16(0x32)
      count.times { sizes << track_size }
    end
    sizes
  end

  # Walks the on-disk track stream once, allocating a Track per nonzero-sized entry. Tracks with
  # size 0 (EDSK absent tracks) are skipped without consuming any bytes - the next track's data
  # follows immediately.
  private def parse_tracks(cylinders : UInt8, heads : UInt8,
                           track_sizes : Array(Int32)) : Hash(Tuple(UInt8, UInt8), Spectrum::Disk::Plus3::Disk::Track)
    tracks = {} of Tuple(UInt8, UInt8) => Spectrum::Disk::Plus3::Disk::Track
    offset = DISK_INFO_BLOCK_SIZE
    expected_cyl = 0_u8
    expected_head = 0_u8

    track_sizes.each_with_index do |size, i|
      if size == 0
        # Absent track in EDSK; advance the (cyl, head) pointer without consuming bytes.
        expected_cyl, expected_head = next_track(expected_cyl, expected_head, heads)
        next
      end
      # The file ends inside this track: it and the tracks after it are missing.
      if offset + size > @bytes.size
        @cut_at_track = i
        break
      end

      track = parse_track(offset, size)
      tracks[{track.cyl, track.head}] = track
      offset += size
      expected_cyl, expected_head = next_track(expected_cyl, expected_head, heads)
    end
    tracks
  end

  private def next_track(cyl : UInt8, head : UInt8, heads : UInt8) : Tuple(UInt8, UInt8)
    new_head = head + 1
    return {cyl, new_head.to_u8} if new_head < heads
    {(cyl + 1).to_u8, 0_u8}
  end

  # Parses a single 256-byte Track Information Block plus the sector data that follows it. The block
  # describes physical track location (cyl/head), the typical sector size code, GAP3/filler hints,
  # and a Sector Information List of up to 29 entries.
  private def parse_track(offset : Int32, total_size : Int32) : Spectrum::Disk::Plus3::Disk::Track
    sig = String.new(@bytes[offset, TRACK_SIGNATURE.bytesize])
    raise FormatError.new("missing Track-Info signature at offset #{offset}") unless sig == TRACK_SIGNATURE

    cyl = @bytes[offset + 0x10]
    head = @bytes[offset + 0x11]
    sector_size_code = @bytes[offset + 0x14]
    sector_count = @bytes[offset + 0x15]
    gap3 = @bytes[offset + 0x16]
    filler = @bytes[offset + 0x17]

    # SIBs sit in the back half of the 256-byte track header.
    sib_base = offset + 0x18

    # Sector data begins right after the track header, which grows by whole 256-byte blocks
    # when it lists more than 29 sectors. EDSK reads each sector's `actual_length` from its SIB;
    # Standard DSK always uses `128 << size_code`.
    header_size = track_header_size(sector_count.to_i32)
    if header_size > total_size
      raise FormatError.new(
        "track #{cyl}/#{head} header extends past track (#{sector_count} sectors need #{header_size} bytes, " \
        "track is #{total_size})")
    end
    data_offset = offset + header_size

    sectors = Array(Spectrum::Disk::Plus3::Disk::Sector).new(sector_count.to_i32)
    sector_count.to_i32.times do |i|
      sib = sib_base + i * SECTOR_INFO_SIZE
      sec_cyl = @bytes[sib]
      sec_head = @bytes[sib + 1]
      sec_id = @bytes[sib + 2]
      sec_size_code = @bytes[sib + 3]
      st1 = @bytes[sib + 4]
      st2 = @bytes[sib + 5]
      length = if @extended
                 read_le16(sib + 6)
               else
                 128 << {sec_size_code.to_i32, 8}.min
               end
      if data_offset + length > offset + total_size
        raise FormatError.new(
          "sector #{i} on track #{cyl}/#{head} extends past track " \
          "(data_offset #{data_offset}, length #{length}, track end #{offset + total_size})")
      end

      data = Bytes.new(length)
      @bytes[data_offset, length].copy_to(data)
      sectors << Spectrum::Disk::Plus3::Disk::Sector.new(sec_cyl, sec_head, sec_id, sec_size_code, st1, st2, data)
      data_offset += length
    end

    Spectrum::Disk::Plus3::Disk::Track.new(cyl, head, sector_size_code, gap3, filler, sectors)
  end

  # 24 bytes of track information plus 8 per sector, rounded up to a multiple of 256: 256 bytes
  # for up to 29 sectors.
  private def track_header_size(sector_count : Int32) : Int32
    {TRACK_INFO_BLOCK_SIZE, (24 + sector_count * SECTOR_INFO_SIZE + 255) // 256 * 256}.max
  end

  private def read_le16(offset : Int32) : Int32
    @bytes[offset].to_i32 | (@bytes[offset + 1].to_i32 << 8)
  end
end
