require "spec"
require "../../src/spectrum"

private alias Backgrounds = Spectrum::Spec256::Backgrounds
private alias ColourMemory = Spectrum::Spec256::ColourMemory
private alias Plane = Spectrum::Spec256::Plane
private alias Spec256 = Spectrum::Spec256

private def memory48k : Spectrum::Memory::Memory48K
  Spectrum::Memory::Memory48K.new(Bytes.new(0x4000, 0_u8))
end

private def picture(fill : UInt8) : Bytes
  Bytes.new(Backgrounds::PAPER_SIZE, fill)
end

describe Backgrounds do
  it "crops the middle 256x192 of a 320x200 file" do
    file = Bytes.new(Backgrounds::FILE_SIZE, 0_u8)
    file[4 * 320 + 32] = 1_u8    # top-left of the middle
    file[195 * 320 + 287] = 2_u8 # bottom-right of the middle
    file[0] = 9_u8               # outside the crop
    paper = Backgrounds.crop(file)

    paper.size.should eq 256 * 192
    paper[0].should eq 1_u8
    paper[191 * 256 + 255].should eq 2_u8
    paper.count(9_u8).should eq 0
    expect_raises(ArgumentError) { Backgrounds.crop(Bytes.new(10)) }
  end

  describe ".parse_probes" do
    it "reads decimal and hexadecimal numbers, masks and several tests" do
      probes = Backgrounds.parse_probes([
        "GFXLeveledXOR=0",
        "00: 32027=19h",
        "01: 100 & 0Fh = 3; 200=4h",
        "02: 100 = 1, 2",
        "not a probe: 5=6",
      ].join("\n"))

      probes.map(&.background).should eq [0, 1, 2]
      probes[0].tests.first.address.should eq 32027
      probes[0].tests.first.values.should eq [0x19]
      probes[1].tests.size.should eq 2
      probes[1].tests[0].masks.should eq [0x0F]
      probes[1].tests[1].values.should eq [4]
      probes[2].tests.first.values.should eq [1, 2]
      probes[2].tests.first.masks.should eq [0xFF, 0xFF]
    end
  end

  describe "#update" do
    it "starts on the lowest background, follows the first matching probe, and holds when none matches" do
      mem = memory48k
      probes = Backgrounds.parse_probes("01: 20000=5\n00: 20000=6\n02: 20000=7\n")
      bg = Backgrounds.new({0 => picture(10_u8), 1 => picture(11_u8)}, probes)
      bg.selected.should eq 0

      mem.write(20000_u16, 5_u8)
      bg.update(mem)
      bg.selected.should eq 1
      bg.current.not_nil![0].should eq 11_u8

      mem.write(20000_u16, 99_u8) # no probe matches
      bg.update(mem)
      bg.selected.should eq 1

      mem.write(20000_u16, 6_u8)
      bg.update(mem)
      bg.selected.should eq 0

      mem.write(20000_u16, 7_u8) # a probe for a background with no file: none shows
      bg.update(mem)
      bg.selected.should eq 2
      bg.current.should be_nil
    end

    it "applies masks and needs every test of a line to match" do
      mem = memory48k
      probes = Backgrounds.parse_probes("03: 20000 & 0Fh = 3; 20001 = 4\n")
      bg = Backgrounds.new({3 => picture(1_u8), 0 => picture(2_u8)}, probes)
      bg.update(mem)
      bg.selected.should eq 0 # nothing written yet

      mem.write(20000_u16, 0xA3_u8) # low nibble 3
      bg.update(mem)
      bg.selected.should eq 0 # second test still fails

      mem.write(20001_u16, 4_u8)
      bg.update(mem)
      bg.selected.should eq 3
    end
  end
end

describe Spec256::Config do
  it "reads BkOverFF" do
    Spec256::Config.parse("BkOverFF=1\n").bk_over_ff?.should be_true
    Spec256::Config.parse("BkOverFF=0\n").bk_over_ff?.should be_false
    Spec256::Config.new.bk_over_ff?.should be_false
  end
end

# Renders the first pixel row of a screen whose first byte is `pixels` (bit 7
# = leftmost), ink `ink`, paper 0, with the colour memory `colour`.
private def render_first_pixels(colour : ColourMemory, background : Bytes?, config : Spec256::Config,
                                pixels : UInt8 = 0_u8, ink : UInt8 = 1_u8) : Bytes
  screen = Bytes.new(Spectrum::ULA::ScreenRenderer::TOTAL_SIZE, 0_u8)
  screen[0] = pixels
  screen[6144] = ink
  Spec256::Renderer.render(screen, colour, config, 0, background).not_nil!
end

private def first_pixel(rgb : Bytes, x : Int32 = 0) : {UInt8, UInt8, UInt8}
  {rgb[x * 3], rgb[x * 3 + 1], rgb[x * 3 + 2]}
end

describe Spec256::Renderer do
  describe "with a background" do
    it "shows it where the index is 0 and the background has a colour, unmixed" do
      colour = ColourMemory.uncoloured([Bytes.new(0xC000, 0_u8)])
      background = picture(0_u8)
      background[0] = 0x30_u8

      rgb = render_first_pixels(colour, background, Spec256::Config.new)

      first_pixel(rgb, 0).should eq Spec256::Palette.rgb(0x30_u8)
      first_pixel(rgb, 1).should eq Spec256::Palette.rgb(0_u8) # background 0: nothing to show
    end

    it "shows it over index 0xFF only with BkOverFF, and not in a cell whose ink is white" do
      # The byte's pixels are uncoloured: index 0xFF for set bits.
      colour = ColourMemory.uncoloured([Bytes.new(0xC000, 0_u8)])
      colour.write(0, Plane.replicate(0b1000_0000_u8))
      background = picture(0x30_u8)
      with_bk = Spec256::Config.new(bk_over_ff: true)

      background_colour = Spec256::Palette.rgb(0x30_u8)
      over_black = render_first_pixels(colour, background, with_bk, 0x80_u8, ink: 3_u8)
      over_white = render_first_pixels(colour, background, with_bk, 0x80_u8, ink: 7_u8)
      without = render_first_pixels(colour, background, Spec256::Config.new, 0x80_u8, ink: 3_u8)

      first_pixel(over_black).should eq background_colour
      first_pixel(over_white).should_not eq background_colour
      first_pixel(without).should_not eq background_colour
    end

    it "leaves coloured pixels alone" do
      colour = ColourMemory.uncoloured([Bytes.new(0xC000, 0_u8)])
      colour.write(0, Plane.from_group(Bytes[0, 0, 0, 0, 0, 0, 0, 0x40]))
      background = picture(0x30_u8)

      rgb = render_first_pixels(colour, background, Spec256::Config.new(up_colors_mixed: 0, bk_over_ff: true))

      first_pixel(rgb, 0).should eq Spec256::Palette.rgb(0x40_u8)
    end
  end
end

# A coloured ROM file whose byte 0x3D10 has `font_index` on every pixel.
private def rom_file(font_index : UInt8, trailer = 0) : Bytes
  raw = Bytes.new(0x4000 * 8 + trailer, 0_u8)
  8.times { |bit| raw[0x3D10 * 8 + bit] = font_index }
  raw
end

describe ColourMemory do
  it "clears the listed indices on paper pixels only" do
    page = Bytes[0b1000_0000]
    colour = ColourMemory.uncoloured([page])
    # Both pixel 7 (set) and pixel 6 (clear) carry index 7; pixel 5 carries 9.
    colour.write(0, Plane.from_group(Bytes[0, 0, 0, 0, 0, 9, 7, 7]))

    colour.clear_paper([7_u8], [page])

    colour.index(0, 7).should eq 7_u8 # set pixel: kept
    colour.index(0, 6).should eq 0_u8 # paper pixel: cleared
    colour.index(0, 5).should eq 9_u8 # other index: kept
  end

  describe "#load_rom_font" do
    it "colours the character set and ignores a trailer" do
      colour = ColourMemory.uncoloured([Bytes.new(16)])
      colour.load_rom_font(rom_file(0xF6_u8, trailer: 3600), Bytes.new(0x4000, 0xFF_u8))

      word = colour.rom_font_word(0x3D10_u16).not_nil!
      8.times { |bit| Plane.index(word, bit).should eq 0xF6_u8 }
      colour.rom_font_word(0x3CFF_u16).should be_nil # below the character set
      colour.rom_font_word(0x3D11_u16).not_nil!.should eq 0_u64
    end

    it "does nothing for a character set with no colour at all" do
      colour = ColourMemory.uncoloured([Bytes.new(16)])
      colour.load_rom_font(Bytes.new(0x4000 * 8), Bytes.new(0x4000, 0xFF_u8))

      colour.rom_font_word(0x3D10_u16).should be_nil
    end

    it "makes transparent paper indices 0 where the ROM bit is clear" do
      rom = Bytes.new(0x4000, 0_u8)
      rom[0x3D10] = 0b1000_0000_u8 # leftmost pixel set, the rest paper
      colour = ColourMemory.uncoloured([Bytes.new(16)])
      colour.load_rom_font(rom_file(0x07_u8), rom, [0x07_u8])

      word = colour.rom_font_word(0x3D10_u16).not_nil!
      Plane.index(word, 7).should eq 0x07_u8 # set pixel kept
      Plane.index(word, 3).should eq 0_u8    # paper pixel cleared
    end
  end
end
