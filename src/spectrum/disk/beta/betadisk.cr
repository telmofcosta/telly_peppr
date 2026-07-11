# In-memory representation of a TR-DOS floppy (Pentagon / Beta Disk).
#
# Standard Beta-formatted floppies are 80 cylinders × 2 sides × 16 sectors
# × 256 bytes = 640 KB, but real-world .trd dumps sometimes carry extended
# tracks beyond cylinder 79 (copy protection, depackers, scene
# productions). The WD1793 can step out to track 86 on ED media, so we
# accept any 80..86 cylinder image and let the controller see whatever
# the dump actually contains. The image is a flat byte array indexed by
# `(cyl, side, sector_1based)`; sector IDs run 1..16, matching what the
# WD1793 sees on the bus.
#
# Read-only for now (write/format is Phase 4+ work).
class Spectrum::Disk::Beta::BetaDisk
  CYLINDERS       =  80
  MAX_CYLINDERS   =  86
  SIDES           =   2
  SECTORS_PER_TRK =  16
  SECTOR_SIZE     = 256
  TRACK_SIZE      = SECTORS_PER_TRK * SECTOR_SIZE      #   4 KB
  SIDE_SIZE       = CYLINDERS * TRACK_SIZE             # 320 KB
  IMAGE_SIZE      = SIDES * SIDE_SIZE                  # 640 KB
  MAX_IMAGE_SIZE  = MAX_CYLINDERS * SIDES * TRACK_SIZE # 688 KB

  # Original .trd / .scl file basename; nil for disks built programmatically.
  property file_name : String? = nil

  property? write_protected : Bool = true

  getter image : Bytes

  # Actual cylinder count of this image - `CYLINDERS` for a standard 640 KB
  # dump, up to `MAX_CYLINDERS` for an extended one. Derived from the image
  # size in the constructor.
  getter cylinders : Int32

  def initialize(@image : Bytes, @write_protected = true)
    track_pair = SIDES * TRACK_SIZE
    if @image.size % track_pair != 0
      raise ArgumentError.new(
        "TR-DOS image size must be a multiple of #{track_pair} (one cylinder), got #{@image.size}")
    end
    @cylinders = @image.size // track_pair
    if @cylinders < CYLINDERS || @cylinders > MAX_CYLINDERS
      raise ArgumentError.new(
        "TR-DOS image must be #{CYLINDERS}..#{MAX_CYLINDERS} cylinders, got #{@cylinders}")
    end
  end

  # Linear byte offset for (cyl, side, sector_1based).
  @[AlwaysInline]
  def self.offset(cyl : Int, side : Int, sector_1based : Int) : Int32
    # Standard .trd ordering: all 32 sectors of cyl 0 (head 0 then head 1) come before cyl 1, etc.
    ((cyl * SIDES + side) * SECTORS_PER_TRK + (sector_1based - 1)) * SECTOR_SIZE
  end

  # Reads a single 256-byte sector. Returns a freshly allocated `Bytes`. Out-of-range coordinates
  # raise - the FDC is expected to clamp before calling.
  def read_sector(cyl : Int, side : Int, sector_1based : Int) : Bytes
    if cyl < 0 || cyl >= @cylinders || side < 0 || side >= SIDES ||
       sector_1based < 1 || sector_1based > SECTORS_PER_TRK
      raise ArgumentError.new(
        "out-of-range CHS (#{cyl},#{side},#{sector_1based})")
    end
    off = BetaDisk.offset(cyl, side, sector_1based)
    @image[off, SECTOR_SIZE].dup
  end
end
