# Loader for .trd disk images (raw TR-DOS floppy dumps).
#
# A .trd file is the byte-for-byte contents of a Beta-formatted disk -
# 640 KB for a standard double-sided 80-track image. Shorter files (e.g.
# 320 KB single-sided dumps, or images truncated to the last allocated
# sector) are accepted and zero-padded out to 640 KB. Longer files that
# fit within the 86-cylinder WD1793 maximum are accepted as extended-track
# images - some real-world dumps carry copy protection or scene-demo
# content on cylinders 80..85. Anything beyond that is rejected.
module Spectrum::Disk::Beta::TrdFile
  MIN_SIZE = Spectrum::Disk::Beta::BetaDisk::IMAGE_SIZE
  MAX_SIZE = Spectrum::Disk::Beta::BetaDisk::MAX_IMAGE_SIZE

  def self.load(path : String) : Spectrum::Disk::Beta::BetaDisk
    raw = File.read(path).to_slice
    if raw.size > MAX_SIZE
      raise ArgumentError.new(
        "#{path}: .trd image too large (#{raw.size} bytes, max #{MAX_SIZE})")
    end
    # Round up to a whole double-sided cylinder, but never below the
    # standard 80-cyl image - short dumps stay at 640 KB so loaders that
    # blindly seek to track 79 don't trip on a synthesised disk.
    track_pair = Spectrum::Disk::Beta::BetaDisk::SIDES * Spectrum::Disk::Beta::BetaDisk::TRACK_SIZE
    cyls = {Spectrum::Disk::Beta::BetaDisk::CYLINDERS, (raw.size + track_pair - 1) // track_pair}.max
    size = cyls * track_pair
    image = Bytes.new(size, 0_u8)
    raw.copy_to(image)
    Spectrum::Disk::Beta::BetaDisk.new(image, write_protected: true)
  end
end
