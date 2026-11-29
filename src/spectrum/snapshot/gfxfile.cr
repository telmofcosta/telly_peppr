# Spec256 .GFX colour-memory loader.
#
# A .GFX file is 49152 * 8 = 393216 bytes: eight bytes per RAM byte of
# 0x4000-0xFFFF, in address order. Byte k of an address's group is the
# palette index (0-255) of pixel bit k of that RAM byte, so bit 0 (the
# rightmost pixel) comes first. See documentation/file_formats/spec256.md.
#
# An address whose eight indices are all equal has no per-pixel colour; the
# converters treat it as uncoloured.

class Spectrum::Snapshot::GfxFile
  RAM_BASE   = 0x4000
  RAM_SIZE   = 0xC000
  GROUP_SIZE =      8
  FILE_SIZE  = RAM_SIZE * GROUP_SIZE

  getter data : Bytes

  def initialize(@data : Bytes)
    unless @data.size == FILE_SIZE
      raise ArgumentError.new("GFX file must be #{FILE_SIZE} bytes, got #{@data.size}")
    end
  end

  def self.load(path : String) : GfxFile
    new(File.read(path).to_slice)
  end

  # Palette index of pixel bit `bit` (0 = rightmost) of the RAM byte at `addr`.
  def index(addr : UInt16, bit : Int) : UInt8
    raise ArgumentError.new("bit must be 0..7, got #{bit}") unless 0 <= bit < GROUP_SIZE
    @data[group_offset(addr) + bit]
  end

  # The eight palette indices of the RAM byte at `addr`, bit 0 first.
  def group(addr : UInt16) : Bytes
    @data[group_offset(addr), GROUP_SIZE]
  end

  # True when the eight indices of `addr` are not all equal.
  def coloured?(addr : UInt16) : Bool
    g = group(addr)
    g.each { |v| return true unless v == g[0] }
    false
  end

  private def group_offset(addr : UInt16) : Int32
    raise ArgumentError.new("address 0x#{addr.to_s(16)} is below 0x4000") if addr < RAM_BASE
    (addr.to_i - RAM_BASE) * GROUP_SIZE
  end
end
