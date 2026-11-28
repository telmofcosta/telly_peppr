# Spec256 screen renderer.
#
# Takes the 6912 bytes of a Spectrum screen (0x4000-0x5AFF) and the game's
# colour (the live ColourMemory, with the screen's RAM offset in it), and returns
# a 256x192x3 RGB24 bitmap. Same input shape and output as `Spectrum::ULA::ScreenRenderer`, with
# flash always off.
#
# Each pixel's palette index comes from the colour:
#
# - Indices in the mixed ranges (top `up_colors_mixed`, bottom
#   `down_colors_mixed` of the palette) are averaged with the attribute's ink
#   (or paper) at level 0xBF, or 0xFF when BRIGHT counts. With the default
#   top 64, index 0xFF (an uncoloured set pixel) is the white palette entry
#   averaged with the ink, as EmuZWin draws it.
# - Where a background has a colour (non-zero), it replaces index 0, and index
#   0xFF too when `bk_over_ff` is set and the cell's ink is not white. It is
#   drawn as is, not mixed.
# - Index 0xFF outside the mixed ranges shows the ordinary Spectrum pixel
#   (ink or paper of the attribute, with BRIGHT).
# - Every other index is the Spec256 palette colour as is.
#
# Coloured ROM text and the per-game reader quirks are not applied.
module Spectrum::Spec256::Renderer
  WIDTH  = 256
  HEIGHT = 192

  PASS_THROUGH = 0xFF_u8

  # Returns a 256x192x3 RGB24 buffer, or nil when `screen` is not exactly
  # 6912 bytes. `base` is the screen's offset in the colour memory (the RAM
  # page it lives in times 16384). `background` is a 256x192 picture of palette
  # indices (0 = none), if the game has one showing.
  def self.render(screen : Bytes, colour : ColourMemory, config : Config = Config.new,
                  base : Int32 = 0, background : Bytes? = nil) : Bytes?
    return unless screen.size == Spectrum::ULA::ScreenRenderer::TOTAL_SIZE

    rgb = Bytes.new(WIDTH * HEIGHT * 3, 0_u8)

    HEIGHT.times do |y|
      line = ((y & 0xC0) << 5) | ((y & 0x07) << 8) | ((y & 0x38) << 2)
      attr_row = (y >> 3) * 32

      32.times do |col|
        pixels = screen[line + col]
        attr = screen[Spectrum::ULA::ScreenRenderer::ATTR_OFFSET + attr_row + col]
        colour_offset = base + line + col

        8.times do |x|
          bit = 7 - x
          index = colour.index(colour_offset, bit)
          shown = background ? background[y * WIDTH + col * 8 + x] : 0_u8
          if shown != 0 && (index == 0 || (index == PASS_THROUGH && config.bk_over_ff? && (attr & 0x07) != 7))
            r, g, b = Spectrum::Spec256::Palette.rgb(shown)
          else
            r, g, b = pixel_rgb(index, (pixels >> bit) & 1 == 1, attr, config)
          end
          offset = (y * WIDTH + col * 8 + x) * 3
          rgb[offset] = r
          rgb[offset + 1] = g
          rgb[offset + 2] = b
        end
      end
    end
    rgb
  end

  private def self.pixel_rgb(index : UInt8, set : Bool, attr : UInt8,
                             config : Config) : {UInt8, UInt8, UInt8}
    bright = (attr & 0x40) >> 3
    ink = (attr & 0x07) | bright
    paper = ((attr >> 3) & 0x07) | bright

    pal = Spectrum::Spec256::Palette.rgb(index)

    if index.to_i >= 256 - config.up_colors_mixed
      mix(pal, attr, config.up_mix_paper?, config)
    elsif index.to_i < config.down_colors_mixed
      mix(pal, attr, config.down_mix_paper?, config)
    elsif index == PASS_THROUGH
      Spectrum::ULA::ULA48K::PALETTE[set ? ink : paper]
    else
      pal
    end
  end

  # Average of `pal` and the attribute's ink or paper, as a non-bright (0xBF)
  # or bright (0xFF) primary colour.
  private def self.mix(pal : {UInt8, UInt8, UInt8}, attr : UInt8, use_paper : Bool,
                       config : Config) : {UInt8, UInt8, UInt8}
    colour = use_paper ? (attr >> 3) & 0x07 : attr & 0x07
    level = config.use_bright_in_mix? && (attr & 0x40) != 0 ? 0xFF_u16 : 0xBF_u16

    # Spectrum colour bits: 1 = blue, 2 = red, 4 = green.
    r = (colour & 2) != 0 ? level : 0_u16
    g = (colour & 4) != 0 ? level : 0_u16
    b = (colour & 1) != 0 ? level : 0_u16

    {((pal[0].to_u16 + r) >> 1).to_u8, ((pal[1].to_u16 + g) >> 1).to_u8, ((pal[2].to_u16 + b) >> 1).to_u8}
  end
end
