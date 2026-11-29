# In-memory representation of a floppy disk image (CPC / ZX Spectrum +3
# DSK or EDSK file). Built by `Spectrum::Disk::Plus3::DskFile.load`, attached to
# `Spectrum::Disk::Plus3::Plus3Fdc` via `fdc.disk=`, and queried during Read ID /
# Read Data µPD765 commands.
#
# Disks are *sector-level* representations: each track is a list of
# sectors with CHRN identifiers and raw byte payloads. Inter-sector
# gaps, CRCs, and bitstream timing are not preserved. See
# `documentation/file_formats/dsk.md` for the on-disk format and the trade-offs this implies.
class Spectrum::Disk::Plus3::Disk
  # A single sector on a track. The CHRN tuple (cyl, head, sector_id, size_code) identifies the
  # sector to a Read ID / Read Data command; the µPD765 matches on the sector_id (R) and reports
  # C/H/N back to the host. ST1/ST2 mirror the per-sector status bytes stored in the EDSK Sector
  # Information Block - they propagate into the result phase of a Read Data command, so loaders that
  # probe for protection markers see them unmodified.
  struct Sector
    property cyl : UInt8
    property head : UInt8
    property sector_id : UInt8
    property size_code : UInt8
    property fdc_st1 : UInt8
    property fdc_st2 : UInt8
    property data : Bytes

    def initialize(@cyl, @head, @sector_id, @size_code,
                   @fdc_st1, @fdc_st2, @data)
    end
  end

  # A single physical track on a disk. Sectors are stored in the order they appear in the DSK
  # image's Sector Information List, which is the logical order on the platter - important for Read
  # ID, which returns sectors in disk order, not sector_id order.
  struct Track
    getter cyl : UInt8
    getter head : UInt8
    getter sector_size_code : UInt8
    getter gap3 : UInt8
    getter filler : UInt8
    getter sectors : Array(Sector)

    def initialize(@cyl, @head, @sector_size_code, @gap3, @filler, @sectors)
    end
  end

  # Original .dsk file basename, displayed in the Disk panel. Set by
  # `Api::TellyPeppr#load_file`; nil for disks built programmatically.
  property file_name : String? = nil

  # Number of cylinders (tracks per side) and heads (sides). The +3's standard CF2 format is 40
  # cylinders / 1 head; protected images may have different shapes.
  getter cylinders : UInt8
  getter heads : UInt8

  # Whether the disk is write-protected. Always true in this build - the FDC reports it via ST3.WP,
  # and Write Data commands are not implemented.
  property? write_protected : Bool

  # Tracks indexed by (cylinder, head). Missing entries (track-size
  # byte = 0 in EDSK) are simply absent from this hash; a Read Data
  # for a missing track returns ST0=0x40 with ST1=0x04 (no data).
  getter tracks : Hash(Tuple(UInt8, UInt8), Track)

  def initialize(@cylinders, @heads, @tracks, @write_protected = true)
  end

  # Look up a sector by physical track and sector ID. Returns nil when the track is absent or the
  # track has no sector with this ID. The FDC turns nil into a no-data error response.
  def find_sector(cyl : UInt8, head : UInt8, sector_id : UInt8) : Sector?
    return unless track = @tracks[{cyl, head}]?
    track.sectors.find { |sector| sector.sector_id == sector_id }
  end

  # Returns the track at (cyl, head), or nil if absent. Used by Read ID
  # to surface the first sector in disk order on the current track.
  def track(cyl : UInt8, head : UInt8) : Track?
    @tracks[{cyl, head}]?
  end

  # Total sector count summed across all tracks. For the disk panel's footer line.
  def total_sectors : Int32
    @tracks.each_value.sum(0, &.sectors.size)
  end
end
