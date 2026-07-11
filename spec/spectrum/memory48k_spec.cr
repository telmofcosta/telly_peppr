require "spec"
require "../../src/spectrum"

# Helper: creates a 16KB ROM with known byte values for testing.
private def test_rom : Bytes
  rom = Bytes.new(0x4000, 0_u8)
  rom[0] = 0xF3_u8      # DI - first byte of the real Spectrum ROM
  rom[0x3FFF] = 0xAA_u8 # marker at the last ROM byte
  rom
end

describe Spectrum::Memory::Memory48K do
  describe "#read" do
    it "reads from ROM in 0x0000-0x3FFF range" do
      mem = Spectrum::Memory::Memory48K.new(test_rom)
      mem.read(0x0000_u16).should eq(0xF3_u8)
      mem.read(0x3FFF_u16).should eq(0xAA_u8)
    end

    it "reads zeroed RAM initially" do
      mem = Spectrum::Memory::Memory48K.new(test_rom)
      mem.read(0x4000_u16).should eq(0x00_u8)
      mem.read(0xFFFF_u16).should eq(0x00_u8)
    end
  end

  describe "#write" do
    it "silently ignores writes to ROM region" do
      mem = Spectrum::Memory::Memory48K.new(test_rom)
      mem.write(0x0000_u16, 0x42_u8)
      mem.read(0x0000_u16).should eq(0xF3_u8) # unchanged
    end

    it "stores writes to RAM region" do
      mem = Spectrum::Memory::Memory48K.new(test_rom)
      mem.write(0x4000_u16, 0x42_u8)
      mem.read(0x4000_u16).should eq(0x42_u8)
    end

    it "writes to last RAM address" do
      mem = Spectrum::Memory::Memory48K.new(test_rom)
      mem.write(0xFFFF_u16, 0xBB_u8)
      mem.read(0xFFFF_u16).should eq(0xBB_u8)
    end
  end

  describe "#read16 / #write16" do
    it "reads and writes 16-bit values in RAM" do
      mem = Spectrum::Memory::Memory48K.new(test_rom)
      mem.write16(0x8000_u16, 0x1234_u16)
      mem.read16(0x8000_u16).should eq(0x1234_u16)
      # Little-endian: low byte first
      mem.read(0x8000_u16).should eq(0x34_u8)
      mem.read(0x8001_u16).should eq(0x12_u8)
    end
  end

  describe "#initialize" do
    it "raises on wrong ROM size" do
      expect_raises(ArgumentError) do
        Spectrum::Memory::Memory48K.new(Bytes.new(100))
      end
    end

    it "does not alias the source ROM buffer" do
      rom = Bytes.new(0x4000, 0x11_u8)
      mem = Spectrum::Memory::Memory48K.new(rom)
      rom[0] = 0x22_u8                        # mutate original
      mem.read(0x0000_u16).should eq(0x11_u8) # memory unaffected
    end
  end

  describe ".from_rom" do
    it "loads the 48K ROM from disk" do
      mem = Spectrum::Memory::Memory48K.from_rom("assets/resources/roms/spectrum/48.rom")
      mem.read(0x0000_u16).should eq(0xF3_u8) # DI
      mem.read(0x0001_u16).should eq(0xAF_u8) # XOR A
    end
  end
end
