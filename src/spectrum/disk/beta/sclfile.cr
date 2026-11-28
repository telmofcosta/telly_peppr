# Loader for .scl disk archives (Sinclair file collection format).
#
# Unlike .trd (which is a byte-for-byte floppy dump), .scl is a thin
# archive: an 8-byte "SINCLAIR" signature, a file count, N × 14-byte
# directory entries describing each file, then the concatenated file
# data in 256-byte sector chunks, and an optional 4-byte trailing CRC.
# We never see one on a physical drive - TR-DOS only reads .trd-shaped
# media - so the only sensible thing to do with one is convert it to a
# synthetic .trd in memory and hand that to the FDC.
#
# Each directory entry is 14 bytes:
#
#   0..7   filename (Spectrum charset, space-padded)
#   8      file type (e.g. 'B' = BASIC, 'C' = code, 'D' = data)
#   9..10  start address (little-endian)
#   11..12 length         (little-endian, "in BASIC parameter" units)
#   13     sector count   (each sector is 256 bytes)
#
# Layout of the synthesized .trd:
#
#   - Track 0, sectors 1..8 (offsets 0x000..0x7FF) - catalog. Each 16-byte
#     entry is the 14-byte SCL header followed by a 2-byte (start sector
#     within track, starting logical track) pair the SCL format omits.
#   - Track 0, sector 9 (offset 0x800..0x8FF) - disk descriptor sector.
#     The last 32 bytes (0x8E0..0x8FF) carry the volume label and the
#     first-free-sector/track pointers.
#   - Track 1, sector 1 onwards (offset 0x1000+) - file data. Files land
#     contiguously, advancing by their declared sector count. Logical
#     track N maps to physical (cyl = N / 2, side = N & 1), matching the
#     standard .trd ordering.
#
# The 80-track double-sided geometry gives 160 logical tracks × 16
# sectors = 2560 sectors of capacity, minus the 16 reserved on track 0
# = 2544 usable. Sector 9 of track 0 is kept reserved (we never allocate
# into it) to keep the conversion predictable; sectors 10..16 of track 0
# are also left free for tools that scan the descriptor and expand into
# them later.
module Spectrum::Disk::Beta::SclFile
  SIGNATURE          = "SINCLAIR"
  ENTRY_SIZE         =     14
  CATALOG_ENTRY_SIZE =     16
  CATALOG_SECTOR_CNT =      8
  DATA_START_OFFSET  = 0x1000 # track 1 sector 1
  SECTOR_BYTES       = Spectrum::Disk::Beta::BetaDisk::SECTOR_SIZE
  SECTORS_PER_TRACK  = Spectrum::Disk::Beta::BetaDisk::SECTORS_PER_TRK
  TOTAL_SECTORS      = (Spectrum::Disk::Beta::BetaDisk::IMAGE_SIZE - DATA_START_OFFSET) // SECTOR_BYTES

  def self.load(path : String) : Spectrum::Disk::Beta::BetaDisk
    raw = File.read(path).to_slice
    if raw.size < SIGNATURE.bytesize + 1
      raise ArgumentError.new("#{path}: too short to be an .scl file")
    end
    if String.new(raw[0, SIGNATURE.bytesize]) != SIGNATURE
      raise ArgumentError.new("#{path}: missing SINCLAIR signature")
    end
    file_count = raw[SIGNATURE.bytesize].to_i32
    if file_count < 1 || file_count > 128
      raise ArgumentError.new("#{path}: file count #{file_count} is outside 1..128 (TR-DOS catalog limit)")
    end

    header_off = SIGNATURE.bytesize + 1
    data_off = header_off + file_count * ENTRY_SIZE
    raise ArgumentError.new("#{path}: file headers are truncated") if data_off > raw.size
    image = Bytes.new(Spectrum::Disk::Beta::BetaDisk::IMAGE_SIZE, 0_u8)

    used_sectors = 0
    file_count.times do |i|
      entry_src_off = header_off + i * ENTRY_SIZE
      entry = raw[entry_src_off, ENTRY_SIZE]
      sector_count = entry[13].to_i32

      if used_sectors + sector_count > TOTAL_SECTORS
        raise ArgumentError.new(
          "#{path}: file #{i} would overflow disk (#{used_sectors + sector_count} > #{TOTAL_SECTORS} sectors)")
      end

      # Linear data position, counted from the first data sector (track 1
      # sector 0). Convert to (logical_track, sector_within_track).
      # TR-DOS catalogs use 0-based sector indices (0..15); the ROM adds 1
      # before writing to the WD1793 sector register.
      start_track = (used_sectors // SECTORS_PER_TRACK) + 1
      start_sector_in_track = used_sectors % SECTORS_PER_TRACK

      # Catalog entry: 14 SCL bytes + start_sec_in_track + start_track.
      cat_off = i * CATALOG_ENTRY_SIZE
      entry.copy_to(image[cat_off, ENTRY_SIZE])
      image[cat_off + 14] = start_sector_in_track.to_u8
      image[cat_off + 15] = start_track.to_u8

      # File data - sector_count * 256 bytes straight into the image. An archive that ends early
      # leaves the rest of its data as zeros, as libspectrum and ZEsarUX both load it.
      file_bytes = sector_count * SECTOR_BYTES
      available = (raw.size - data_off).clamp(0, file_bytes)
      dst_off = DATA_START_OFFSET + used_sectors * SECTOR_BYTES
      raw[data_off, available].copy_to(image[dst_off, available])

      data_off += file_bytes
      used_sectors += sector_count
    end

    write_disk_descriptor(image, file_count, used_sectors)
    disk = Spectrum::Disk::Beta::BetaDisk.new(image, write_protected: true)
    disk.file_name = File.basename(path)
    disk
  end

  # Populates the disk descriptor sector (track 0 sector 9). The descriptor
  # fields occupy bytes 225..252 of the 256-byte sector (image offset 0x8E1..
  # 0x8FC). Byte 231 (offset 0x8E7) must be 0x10 - the TR-DOS signature that
  # the ROM checks to recognise a valid disk.
  private def self.write_disk_descriptor(image : Bytes, file_count : Int32,
                                         used_sectors : Int32) : Nil
    base = 0x8E1 # start of descriptor fields = sector-9-start (0x800) + 225
    next_track = (used_sectors // SECTORS_PER_TRACK) + 1
    next_sector = used_sectors % SECTORS_PER_TRACK # 0-based (0..15), same as catalog entries
    free = TOTAL_SECTORS - used_sectors

    image[base] = next_sector.to_u8               # byte 225: first free sector (0-based)
    image[base + 1] = next_track.to_u8            # byte 226: first free track
    image[base + 2] = 0x16_u8                     # byte 227: 80-track double-sided
    image[base + 3] = file_count.to_u8            # byte 228: file count
    image[base + 4] = (free & 0xFF).to_u8         # byte 229: free sectors lo
    image[base + 5] = ((free >> 8) & 0xFF).to_u8  # byte 230: free sectors hi
    image[base + 6] = 0x10_u8                     # byte 231: TR-DOS signature
    9.times { |k| image[base + 9 + k] = 0x20_u8 } # bytes 234-242: password (spaces)
    # byte 244: deleted files - zero (already zero-initialised)
    8.times { |k| image[base + 0x14 + k] = 0x20_u8 } # bytes 245-252: volume label (spaces)
  end
end
