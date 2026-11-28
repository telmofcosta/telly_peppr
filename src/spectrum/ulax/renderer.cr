# Turns a ULAX raster into RGB24.
#
# A direct word (top bit 0) is a GRB555 colour. An indirect word is a palette
# index; the palette is twice the index range, the upper half holding the
# colours of the flash phase. Words from FFFE up are the border colour.
module Spectrum::Ulax::Renderer
  WIDTH  = Vram::RASTER_W
  HEIGHT = Vram::RASTER_H

  # `raster` is 0 or 1; `flash` picks the flash half of the palette; `border`
  # is the RGB of the border colour.
  def self.render(vram : Vram, raster : Int32, flash : Bool, border : {UInt8, UInt8, UInt8}) : Bytes
    pixels = vram.rasters[raster]
    palette = vram.palette
    out = Bytes.new(WIDTH * HEIGHT * 3)
    flash_bit = flash ? 0x8000 : 0
    pixels.each_with_index do |word, index|
      r, g, b = colour(word, palette, flash_bit, border)
      out[index * 3] = r
      out[index * 3 + 1] = g
      out[index * 3 + 2] = b
    end
    out
  end

  private def self.colour(word : UInt16, palette : Slice(UInt16), flash_bit : Int32,
                          border : {UInt8, UInt8, UInt8}) : {UInt8, UInt8, UInt8}
    return Vram.rgb(word) if word & 0x8000_u16 == 0
    return border if word >= 0xFFFE_u16
    entry = palette[(word.to_i & 0x7FFF) | flash_bit]
    entry & 0x8000_u16 == 0 ? Vram.rgb(entry) : {0_u8, 0_u8, 0_u8}
  end
end
