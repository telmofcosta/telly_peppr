require "spec"
require "../../src/spectrum"

private alias Vram = Spectrum::Ulax::Vram
private alias Dux = Spectrum::Ulax::Dux

private def load(text : String) : {Vram, Dux}
  vram = Vram.new
  dux = Dux.new(vram)
  dux.load(text)
  {vram, dux}
end

describe Dux do
  it "stores point-machine commands from an address" do
    vram, _ = load("108000 0111 0 C888")
    vram.commands[2 * 0x4000].should eq 0x0111
    vram.commands[2 * 0x4000 + 1].should eq 0
    vram.commands[2 * 0x4000 + 2].should eq 0xC888
  end

  it "treats text that is not a number as a comment" do
    vram, _ = load("; sprite\n108000 0111 ; the copy\n108001 0100 sprite 0222")
    vram.commands[2 * 0x4000].should eq 0x0111
    vram.commands[2 * 0x4000 + 1].should eq 0x0100
    vram.commands[2 * 0x4000 + 2].should eq 0
  end

  it "reads a 48K address as page 5, 2 and the C000 page" do
    vram, _ = load("104000 0001\n108000 0002\n10C000 0003")
    vram.commands[5 * 0x4000].should eq 1
    vram.commands[2 * 0x4000].should eq 2
    vram.commands[0].should eq 3
  end

  it "continues across the end of page 2 into the page of the digit" do
    vram, _ = load("16BFFE 0001 0002 0003 0004")
    vram.commands[2 * 0x4000 + 0x3FFE].should eq 1
    vram.commands[2 * 0x4000 + 0x3FFF].should eq 2
    vram.commands[6 * 0x4000].should eq 3
    vram.commands[6 * 0x4000 + 1].should eq 4
  end

  it "copies values with an overlapping forward copy" do
    vram, _ = load("10C850 0111 0\n10C852 10C850 35")
    base = 0x0850
    vram.commands[base].should eq 0x0111
    vram.commands[base + 2].should eq 0x0111
    vram.commands[base + 0x34].should eq 0x0111
    vram.commands[base + 0x35].should eq 0
  end

  it "multiplies a copy count by eight after a minus" do
    vram, _ = load("108000 0001 0002\n108010 108000 -1")
    vram.commands[2 * 0x4000 + 0x10].should eq 1
    vram.commands[2 * 0x4000 + 0x11].should eq 2
    vram.commands[2 * 0x4000 + 0x12].should eq 0
  end

  it "skips values after a minus before a small value" do
    vram, _ = load("108000 -2 0007")
    vram.commands[2 * 0x4000].should eq 0
    vram.commands[2 * 0x4000 + 2].should eq 7
  end

  it "stores one value read from an address after a minus before a six-digit address" do
    vram, _ = load("108000 0005\n108010 -108000")
    vram.commands[2 * 0x4000 + 0x10].should eq 5
  end

  it "expands a five-digit number to the address with a new first digit" do
    vram, _ = load("108000 0111 1C333")
    vram.commands[2 * 0x4000].should eq 0xC333
  end

  it "stores pixels left to right, the left one being bit 7" do
    vram, _ = load("870045 7FE0 03E0")
    vram.raw_pixel(7, 0x45, 7).should eq 0x7FE0
    vram.raw_pixel(7, 0x45, 6).should eq 0x03E0
  end

  it "starts a pixel run inside a byte with a first digit above 8 or a skip" do
    vram, _ = load("D70045 1111\n870046 -5 2222")
    vram.raw_pixel(7, 0x45, 2).should eq 0x1111
    vram.raw_pixel(7, 0x46, 2).should eq 0x2222
  end

  it "turns small pixel values into entries of the 7E translation table" do
    vram, _ = load("7E0000 8000 8001 1234\n820045 0 1 2 5555")
    vram.raw_pixel(2, 0x45, 7).should eq 0x8000
    vram.raw_pixel(2, 0x45, 6).should eq 0x8001
    vram.raw_pixel(2, 0x45, 5).should eq 0x1234
    vram.raw_pixel(2, 0x45, 4).should eq 0x5555
  end

  it "keeps small pixel values as they are until a table is set" do
    vram, _ = load("820045 0 1 2")
    vram.raw_pixel(2, 0x45, 5).should eq 2
  end

  it "stores palette words and copies them" do
    vram, _ = load("709000 1111 2222 3333 4444\n701000 709000 4")
    vram.palette[0x9000].should eq 0x1111
    vram.palette[0x1003].should eq 0x4444
  end

  it "stores reference colours by table and number" do
    vram, _ = load("7A0003 1234 5678\n7A1116 4321\n7B0001 7A0009 1")
    vram.attr_paper[3].should eq 0x1234
    vram.attr_paper[4].should eq 0x5678
    vram.attr_ink[6].should eq 0x4321
    vram.border_ref[1].should eq vram.attr_paper[9]
  end

  it "stores into the dynamic command page" do
    vram, _ = load("7D00CB F0C0")
    vram.dynamic[0xCB].should eq 0xF0C0
  end
end

describe Vram do
  it "writes the eight pixels of a screen byte as attribute imitation indices" do
    vram = Vram.new
    vram.write_byte(5, 0, 0b1000_0001_u8)
    vram.raw_pixel(5, 0, 7).should eq 0xF001
    vram.raw_pixel(5, 0, 6).should eq 0xF000
    vram.raw_pixel(5, 0, 0).should eq 0xF001
    vram.pixel(5, 0, 7).should eq Vram::ZX_INK
  end

  it "keeps ZXPaper and ZXInk unchanged outside the screen rasters" do
    vram = Vram.new
    vram.write_byte(2, 0x10, 0x80_u8)
    vram.raw_pixel(2, 0x10, 7).should eq Vram::ZX_INK
    vram.raw_pixel(2, 0x10, 6).should eq Vram::ZX_PAPER
  end

  it "fills the palette of a cell when an attribute is written" do
    vram = Vram.new
    vram.write_byte(5, 0x1800, 0b0000_1010_u8)
    base = 0x7000
    vram.palette[base + 1].should eq Vram.standard_colour(2)
    vram.palette[base].should eq Vram.standard_colour(1)
  end

  it "uses the bright reference colours when the bright bit is set" do
    vram = Vram.new
    vram.write_byte(5, 0x1801, 0b0100_0010_u8)
    vram.palette[0x7003].should eq Vram.standard_colour(10)
  end

  it "places screen byte 0x0100 one pixel row below byte 0" do
    vram = Vram.new
    vram.raster_index(5, 0x0100, 7).should eq vram.raster_index(5, 0, 7) + Vram::RASTER_W
    vram.raster_index(5, 0x0020, 7).should eq vram.raster_index(5, 0, 7) + 8 * Vram::RASTER_W
  end
end
