# Standalone Spectrum SCREEN$ data → RGB24 renderer.
#
# Takes a 6912-byte dump of addresses 0x4000-0x5AFF (the exact bytes a
# SCREEN$ SAVE produces) and returns a 256×192×3 RGB24 bitmap. Operates
# entirely on byte arrays - no memory bus, no emulator state - so it can
# be used for tape thumbnails, snapshot previews, and disk-file screen
# previews without an emulator instance.
#
# Replicates the ULA's pixel/attribute decode from
# `ULA48K#render_scanline_columns` but with flash always OFF (static
# thumbnails never toggle ink/paper).
module Spectrum::ULA::ScreenRenderer
  WIDTH  = 256
  HEIGHT = 192

  # 6912 bytes: 6144 bytes display file (0x4000-0x57FF) +
  #              768 bytes attribute file (0x5800-0x5AFF).
  DISPLAY_SIZE = 6144
  ATTR_SIZE    =  768
  TOTAL_SIZE   = DISPLAY_SIZE + ATTR_SIZE
  ATTR_OFFSET  = DISPLAY_SIZE

  # Display file base address on the 48K memory map.
  DISPLAY_START = 0x4000

  # Returns a 256×192×3 RGB24 buffer, or nil when `data` is not exactly
  # 6912 bytes.
  def self.render(data : Bytes) : Bytes?
    return nil unless data.size == TOTAL_SIZE

    rgb = Bytes.new(WIDTH * HEIGHT * 3, 0_u8)

    HEIGHT.times do |y|
      # ULA nonlinear scanline address.
      line_addr = (DISPLAY_START |
                   ((y & 0xC0) << 5) |
                   ((y & 0x07) << 8) |
                   ((y & 0x38) << 2))

      # Attribute base for this character row.
      attr_row = (y >> 3) * 32

      32.times do |col|
        pixels = data[line_addr - DISPLAY_START + col]
        attr = data[ATTR_OFFSET + attr_row + col]

        # Decode attribute: F B PPP III (flash is always off).
        bright = (attr & 0x40) >> 3 # 0 or 8
        paper = ((attr >> 3) & 0x07) | bright
        ink = (attr & 0x07) | bright

        ink_rgb = Spectrum::ULA::ULA48K::PALETTE[ink]
        paper_rgb = Spectrum::ULA::ULA48K::PALETTE[paper]

        # Expand 8 pixels, MSB = leftmost.
        fb_offset = (y * WIDTH + col * 8) * 3
        8.times do |bit|
          color = (pixels & (0x80_u8 >> bit)) != 0 ? ink_rgb : paper_rgb
          rgb[fb_offset] = color[0]
          rgb[fb_offset + 1] = color[1]
          rgb[fb_offset + 2] = color[2]
          fb_offset += 3
        end
      end
    end
    rgb
  end
end
