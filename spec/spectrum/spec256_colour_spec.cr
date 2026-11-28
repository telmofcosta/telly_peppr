require "spec"
require "../../src/spectrum"

private alias Plane = Spectrum::Spec256::Plane
private alias ColourMemory = Spectrum::Spec256::ColourMemory

private def gfx_with(groups : Hash(Int32, Array(UInt8))) : Spectrum::Snapshot::GfxFile
  data = Bytes.new(Spectrum::Snapshot::GfxFile::FILE_SIZE, 0_u8)
  groups.each do |offset, group|
    group.each_with_index { |v, k| data[offset * 8 + k] = v }
  end
  Spectrum::Snapshot::GfxFile.new(data)
end

private def memory48k : Spectrum::Memory::Memory48K
  Spectrum::Memory::Memory48K.new(Bytes.new(0x4000, 0_u8))
end

private def memory128k : Spectrum::Memory::Memory128K
  Spectrum::Memory::Memory128K.new(Bytes.new(0x4000, 0_u8), Bytes.new(0x4000, 0_u8))
end

describe Plane do
  it "replicates a byte into every plane" do
    word = Plane.replicate(0xA5_u8)
    word.should eq 0xA5A5A5A5A5A5A5A5_u64
    Plane.extract(word, 0).should eq 0xA5_u8
    Plane.extract(word, 7).should eq 0xA5_u8
  end

  it "gives index 0xFF to set pixels and 0 to clear ones of a replicated byte" do
    word = Plane.replicate(0b1000_0001_u8)
    Plane.index(word, 7).should eq 0xFF_u8
    Plane.index(word, 0).should eq 0xFF_u8
    Plane.index(word, 3).should eq 0_u8
  end

  it "turns a group of pixel indices into planes and back" do
    group = Bytes[0x12, 0x34, 0x56, 0x78, 0x9A, 0xBC, 0xDE, 0xF0]
    word = Plane.from_group(group)

    8.times { |bit| Plane.index(word, bit).should eq group[bit] }
    # Plane 0 collects bit 0 of each index: 0,0,0,0,0,0,0,0 -> 0x00; bit 1
    # of each: 1,0,1,0,1,0,1,0 -> pixel bits 0,2,4,6 set.
    Plane.extract(word, 1).should eq 0b0101_0101_u8
  end
end

describe ColourMemory do
  it "starts uncoloured: every plane of a byte equals the byte" do
    page = Bytes[0x3C, 0xFF, 0x00]
    colour = ColourMemory.uncoloured([page])

    colour.read(0).should eq Plane.replicate(0x3C_u8)
    colour.index(0, 5).should eq 0xFF_u8
    colour.index(0, 0).should eq 0_u8
  end

  it "lays a .GFX over RAM verbatim, uniform groups included" do
    mem = memory48k
    colour = ColourMemory.uncoloured(mem.ram_pages)
    colour.load_gfx(gfx_with({
      1 => [0x1B_u8] * 8,
      2 => [1_u8, 2_u8, 3_u8, 4_u8, 5_u8, 6_u8, 7_u8, 8_u8],
    }), mem)

    # 0x4001 is offset 1 on the 48K.
    8.times { |bit| colour.index(1, bit).should eq 0x1B_u8 }
    8.times { |bit| colour.index(2, bit).should eq (bit + 1).to_u8 }
  end

  it "lays a .GFX over the banks a 128K snapshot has mapped" do
    mem = memory128k
    mem.write_port_7ffd(3_u8) # bank 3 at 0xC000
    colour = ColourMemory.uncoloured(mem.ram_pages)
    gfx = gfx_with({
           0 => [0x10_u8] * 7 + [0x11_u8], # 0x4000: bank 5, offset 0
      0x4000 => [0x20_u8] * 7 + [0x21_u8], # 0x8000: bank 2, offset 0
      0x8000 => [0x30_u8] * 7 + [0x31_u8], # 0xC000: bank 3, offset 0
    })
    colour.load_gfx(gfx, mem)

    colour.index(5 * 0x4000, 7).should eq 0x11_u8
    colour.index(2 * 0x4000, 7).should eq 0x21_u8
    colour.index(3 * 0x4000, 7).should eq 0x31_u8
    colour.index(0, 7).should eq 0_u8 # bank 0 is not mapped: still uncoloured
  end

  it "lays a .GFn over a bank" do
    mem = memory128k
    colour = ColourMemory.uncoloured(mem.ram_pages)
    data = Bytes.new(0x4000 * 8, 0_u8)
    data[8 + 3] = 0x55_u8 # byte 1 of the bank, pixel bit 3
    colour.load_bank(6, data)

    colour.index(6 * 0x4000 + 1, 3).should eq 0x55_u8
    expect_raises(ArgumentError) { colour.load_bank(6, Bytes.new(10)) }
  end

  it "reads and writes whole words" do
    colour = ColourMemory.uncoloured([Bytes.new(16)])
    colour.write(15, 0x0102030405060708_u64)
    colour.read(15).should eq 0x0102030405060708_u64
  end

  it "exposes the colour as pages that alias it" do
    mem = memory48k
    colour = ColourMemory.uncoloured(mem.ram_pages)
    pages = colour.pages

    pages.size.should eq(0xC000 * 8 // ColourMemory::PAGE_BYTES)
    colour.write(0, 0x0807060504030201_u64)
    pages[0][0].should eq 0x01_u8 # the live memory is shared, little-endian
    pages[0][7].should eq 0x08_u8
  end
end

describe Spectrum::Memory::Memory128K do
  it "maps an address to the RAM page paged there, and ROM to -1" do
    mem = memory128k
    mem.ram_offset(0x0000_u16).should eq(-1)
    mem.ram_offset(0x4005_u16).should eq 5 * 0x4000 + 5
    mem.ram_offset(0x8010_u16).should eq 2 * 0x4000 + 0x10
    mem.ram_offset(0xC000_u16).should eq 0

    mem.write_port_7ffd(6_u8)
    mem.ram_offset(0xC123_u16).should eq 6 * 0x4000 + 0x123
  end

  it "peeks without firing the debugger hook" do
    mem = memory128k
    fired = false
    mem.on_read = ->(_address : UInt16) { fired = true; nil }
    mem.write(0x8000_u16, 0x42_u8)

    mem.peek(0x8000_u16).should eq 0x42_u8
    fired.should be_false
  end
end
