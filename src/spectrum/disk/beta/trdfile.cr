# Loader for .trd disk images (raw TR-DOS floppy dumps).
#
# A .trd file is the byte-for-byte contents of a Beta-formatted disk -
# 640 KB for a standard double-sided 80-track image. The disk type byte of the
# TR-DOS disk descriptor (sector 9 of track 0, offset 227) gives the geometry:
#
#   0x16  80 cylinders, double-sided
#   0x17  40 cylinders, double-sided
#   0x18  80 cylinders, single-sided
#   0x19  40 cylinders, single-sided
#
# A file shorter than that geometry (e.g. one truncated to the last allocated
# sector) is zero-padded to it. A longer file that fits within the 86-cylinder
# WD1793 maximum is an extended-track image - some real-world dumps carry copy
# protection or scene-demo content on cylinders 80..85 - and keeps all its
# cylinders. A file without the TR-DOS signature byte (0x10 at offset 231 of the
# descriptor) or with another disk type byte is not a TR-DOS disk and is
# rejected, as is anything beyond 86 cylinders.
module Spectrum::Disk::Beta::TrdFile
  MAX_SIZE = Spectrum::Disk::Beta::BetaDisk::MAX_IMAGE_SIZE

  DESCRIPTOR_OFFSET = 8 * Spectrum::Disk::Beta::BetaDisk::SECTOR_SIZE # track 0, sector 9
  TYPE_OFFSET       = DESCRIPTOR_OFFSET + 227
  SIGNATURE_OFFSET  = DESCRIPTOR_OFFSET + 231
  SIGNATURE         = 0x10_u8

  def self.load(path : String) : Spectrum::Disk::Beta::BetaDisk
    raw = File.read(path).to_slice
    if raw.size > MAX_SIZE
      raise ArgumentError.new(
        "#{path}: .trd image too large (#{raw.size} bytes, max #{MAX_SIZE})")
    end
    sides, cylinders = geometry(path, raw)

    # A longer file keeps all its cylinders, rounded up to a whole one.
    cylinder_size = sides * Spectrum::Disk::Beta::BetaDisk::TRACK_SIZE
    cylinders = {cylinders, (raw.size + cylinder_size - 1) // cylinder_size}.max
    image = Bytes.new(cylinders * cylinder_size, 0_u8)
    raw.copy_to(image)
    Spectrum::Disk::Beta::BetaDisk.new(image, write_protected: true, sides: sides)
  end

  # {sides, cylinders} from the disk type byte, after checking the descriptor.
  private def self.geometry(path : String, raw : Bytes) : {Int32, Int32}
    if raw.size < SIGNATURE_OFFSET + 1 || raw[SIGNATURE_OFFSET] != SIGNATURE ||
       raw[TYPE_OFFSET] < 0x16 || raw[TYPE_OFFSET] > 0x19
      raise ArgumentError.new("#{path}: not a TR-DOS disk image (no TR-DOS descriptor)")
    end
    type = raw[TYPE_OFFSET]
    {(type & 0x08) != 0 ? 1 : 2, (type & 0x01) != 0 ? 40 : 80}
  end
end
