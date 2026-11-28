require "spec"
require "../../src/spectrum"

private alias Spec256 = Spectrum::Spec256

private def blank_screen : Bytes
  Bytes.new(Spectrum::ULA::ScreenRenderer::TOTAL_SIZE, 0_u8)
end

# A colour memory where the RAM byte at each offset has the given pixel
# indices (group[b] for pixel bit b); everything else is uncoloured.
private def gfx_with(groups : Hash(Int32, Array(UInt8))) : Spectrum::Spec256::ColourMemory
  colour = Spectrum::Spec256::ColourMemory.uncoloured([Bytes.new(0xC000, 0_u8)])
  groups.each do |offset, group|
    colour.write(offset, Spectrum::Spec256::Plane.from_group(Bytes.new(8) { |i| group[i] }))
  end
  colour
end

private def pixel(rgb : Bytes, x : Int32, y : Int32) : {UInt8, UInt8, UInt8}
  o = (y * 256 + x) * 3
  {rgb[o], rgb[o + 1], rgb[o + 2]}
end

describe Spec256::Config do
  it "defaults to the top 64 indices mixed with ink" do
    c = Spec256::Config.new
    c.up_colors_mixed.should eq 64
    c.down_colors_mixed.should eq 0
    c.use_bright_in_mix?.should be_false
  end

  it "parses Key=Value lines and ignores probes and unknown keys" do
    c = Spec256::Config.parse("UpColorsMixed=32\nDownColorsMixed=8\nUseBrightInMix=1\n" \
                              "UpMixPaper=1\nSomething=9\nBk:0,1=5\n")
    c.up_colors_mixed.should eq 32
    c.down_colors_mixed.should eq 8
    c.use_bright_in_mix?.should be_true
    c.up_mix_paper?.should be_true
    c.down_mix_paper?.should be_false
  end
end

describe Spec256::Renderer do
  it "returns nil unless the screen is 6912 bytes" do
    gfx = gfx_with({} of Int32 => Array(UInt8))
    Spec256::Renderer.render(Bytes.new(10), gfx).should be_nil
  end

  it "draws an unmixed index as its palette colour, rightmost pixel first in the group" do
    # First byte of the screen; group index k is pixel bit k, so bit 7 (the
    # leftmost pixel) is group[7].
    gfx = gfx_with({0 => [0_u8, 0_u8, 0_u8, 0_u8, 0_u8, 0_u8, 0_u8, 0x30_u8]})
    rgb = Spec256::Renderer.render(blank_screen, gfx).not_nil!

    pixel(rgb, 0, 0).should eq Spec256::Palette.rgb(0x30_u8)
    pixel(rgb, 1, 0).should eq Spec256::Palette.rgb(0_u8)
  end

  it "shows the Spectrum pixel for index 0xFF when it is not in a mixed range" do
    screen = blank_screen
    screen[0] = 0b1000_0000_u8     # leftmost pixel set
    screen[6144] = 0b01_010_001_u8 # bright, paper red, ink blue
    gfx = gfx_with({0 => Array.new(8) { 0xFF_u8 }})
    cfg = Spec256::Config.new(up_colors_mixed: 0)
    rgb = Spec256::Renderer.render(screen, gfx, cfg).not_nil!

    pixel(rgb, 0, 0).should eq Spectrum::ULA::ULA48K::PALETTE[9]  # bright blue ink
    pixel(rgb, 1, 0).should eq Spectrum::ULA::ULA48K::PALETTE[10] # bright red paper
  end

  it "mixes index 0xFF with the ink under the default settings, as EmuZWin does" do
    screen = blank_screen
    screen[0] = 0b1000_0000_u8     # leftmost pixel set
    screen[6144] = 0b00_000_110_u8 # ink yellow
    gfx = gfx_with({0 => Array.new(8) { 0xFF_u8 }})
    rgb = Spec256::Renderer.render(screen, gfx).not_nil!

    # White (255) averaged with yellow at level 0xBF: (255+191)/2 = 223.
    pixel(rgb, 0, 0).should eq({223_u8, 223_u8, 127_u8})
  end

  it "averages a mixed index with the attribute ink at 0xBF" do
    screen = blank_screen
    screen[6144] = 0b00_000_010_u8 # ink red
    gfx = gfx_with({0 => Array.new(8) { 0xC8_u8 }})
    rgb = Spec256::Renderer.render(screen, gfx).not_nil!

    pr, pg, pb = Spec256::Palette.rgb(0xC8_u8)
    pixel(rgb, 0, 0).should eq({((pr.to_u16 + 0xBF) >> 1).to_u8, (pg >> 1), (pb >> 1)})
  end

  it "mixes with paper when UpMixPaper is set, and with bright ink when allowed" do
    screen = blank_screen
    screen[6144] = 0b01_100_001_u8 # bright, paper green, ink blue
    gfx = gfx_with({0 => Array.new(8) { 0xC8_u8 }})
    cfg = Spec256::Config.new(up_mix_paper: true, use_bright_in_mix: true)
    rgb = Spec256::Renderer.render(screen, gfx, cfg).not_nil!

    pr, pg, pb = Spec256::Palette.rgb(0xC8_u8)
    pixel(rgb, 0, 0).should eq({(pr >> 1), ((pg.to_u16 + 0xFF) >> 1).to_u8, (pb >> 1)})
  end

  it "mixes the bottom of the palette with DownColorsMixed" do
    screen = blank_screen
    screen[6144] = 0b00_000_100_u8 # ink green
    gfx = gfx_with({0 => Array.new(8) { 0x05_u8 }})
    cfg = Spec256::Config.new(up_colors_mixed: 0, down_colors_mixed: 8)
    rgb = Spec256::Renderer.render(screen, gfx, cfg).not_nil!

    pr, pg, pb = Spec256::Palette.rgb(0x05_u8)
    pixel(rgb, 0, 0).should eq({(pr >> 1), ((pg.to_u16 + 0xBF) >> 1).to_u8, (pb >> 1)})
  end
end
