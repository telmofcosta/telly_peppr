require "spec"
require "../../src/spectrum"

# Helper: creates a MemoryPlus3 with four 16KB ROMs filled with marker
# bytes - 0xA0, 0xA1, 0xA2, 0xA3 - so each ROM is identifiable by its
# first byte. Mirrors the make_memory128k pattern from memory128k_spec.
private def make_memory_plus3
  rom0 = Bytes.new(0x4000, 0xA0_u8)
  rom1 = Bytes.new(0x4000, 0xA1_u8)
  rom2 = Bytes.new(0x4000, 0xA2_u8)
  rom3 = Bytes.new(0x4000, 0xA3_u8)
  Spectrum::Memory::MemoryPlus3.new(rom0, rom1, rom2, rom3)
end

# Helper: writes a marker byte to offset 0 of every RAM page (0..7) via
# write_page (bypasses paging). Lets a slot read in any paging mode
# disambiguate which RAM page is currently mapped.
private def stamp_pages(mem : Spectrum::Memory::MemoryPlus3) : Nil
  8.times { |page| mem.write_page(page.to_u8, 0x0000_u16, (0xB0_u8 + page).to_u8) }
end

describe Spectrum::Memory::MemoryPlus3 do
  describe "ROM selection (combined 7FFD bit 4 + 1FFD bit 2)" do
    it "selects ROM 0 by default (both bits clear)" do
      mem = make_memory_plus3
      mem.read(0x0000_u16).should eq(0xA0)
    end

    it "selects ROM 1 with 7FFD bit 4 set" do
      mem = make_memory_plus3
      mem.write_port_7ffd(0x10_u8) # bit 4
      mem.read(0x0000_u16).should eq(0xA1)
    end

    it "selects ROM 2 with 1FFD bit 2 set" do
      mem = make_memory_plus3
      mem.write_port_1ffd(0x04_u8) # bit 2
      mem.read(0x0000_u16).should eq(0xA2)
    end

    it "selects ROM 3 with both 7FFD bit 4 and 1FFD bit 2 set" do
      mem = make_memory_plus3
      mem.write_port_7ffd(0x10_u8)
      mem.write_port_1ffd(0x04_u8)
      mem.read(0x0000_u16).should eq(0xA3)
    end

    it "ignores ROM writes (slot 0 is read-only in normal mode)" do
      mem = make_memory_plus3
      mem.write(0x0000_u16, 0xFF_u8)
      mem.read(0x0000_u16).should eq(0xA0)
    end
  end

  describe "slot 3 paging (regression for 128K behaviour)" do
    it "maps page N when 7FFD bits 0-2 = N (in normal mode)" do
      mem = make_memory_plus3
      stamp_pages(mem)
      8.times do |page|
        mem.write_port_7ffd(page.to_u8)
        mem.read(0xC000_u16).should eq(0xB0_u8 + page)
      end
    end
  end

  describe "special all-RAM paging (1FFD bit 0 = 1)" do
    it "mode 0 maps pages 0,1,2,3 across slots 0-3" do
      mem = make_memory_plus3
      stamp_pages(mem)
      mem.write_port_1ffd(0x01_u8)         # bit 0 = special, mode = 0
      mem.read(0x0000_u16).should eq(0xB0) # page 0
      mem.read(0x4000_u16).should eq(0xB1) # page 1
      mem.read(0x8000_u16).should eq(0xB2) # page 2
      mem.read(0xC000_u16).should eq(0xB3) # page 3
    end

    it "mode 1 maps pages 4,5,6,7" do
      mem = make_memory_plus3
      stamp_pages(mem)
      mem.write_port_1ffd(0x03_u8) # bits 0,1
      mem.read(0x0000_u16).should eq(0xB4)
      mem.read(0x4000_u16).should eq(0xB5)
      mem.read(0x8000_u16).should eq(0xB6)
      mem.read(0xC000_u16).should eq(0xB7)
    end

    it "mode 2 maps pages 4,5,6,3" do
      mem = make_memory_plus3
      stamp_pages(mem)
      mem.write_port_1ffd(0x05_u8) # bits 0,2
      mem.read(0x0000_u16).should eq(0xB4)
      mem.read(0x4000_u16).should eq(0xB5)
      mem.read(0x8000_u16).should eq(0xB6)
      mem.read(0xC000_u16).should eq(0xB3)
    end

    it "mode 3 maps pages 4,7,6,3" do
      mem = make_memory_plus3
      stamp_pages(mem)
      mem.write_port_1ffd(0x07_u8) # bits 0,1,2
      mem.read(0x0000_u16).should eq(0xB4)
      mem.read(0x4000_u16).should eq(0xB7)
      mem.read(0x8000_u16).should eq(0xB6)
      mem.read(0xC000_u16).should eq(0xB3)
    end

    it "allows writes to slot 0 (now RAM, not ROM)" do
      mem = make_memory_plus3
      mem.write_port_1ffd(0x01_u8) # mode 0 - slot 0 = page 0
      mem.write(0x0000_u16, 0x99_u8)
      mem.read_page(0_u8, 0x0000_u16).should eq(0x99)
    end

    it "restores ROM at slot 0 when leaving special mode" do
      mem = make_memory_plus3
      mem.write_port_1ffd(0x01_u8) # special mode
      mem.read(0x0000_u16).should_not eq(0xA0)
      mem.write_port_1ffd(0x00_u8) # back to normal
      mem.read(0x0000_u16).should eq(0xA0)
    end

    it "restores page 5 in slot 1 when leaving special mode" do
      mem = make_memory_plus3
      stamp_pages(mem)
      mem.write_port_1ffd(0x01_u8) # mode 0 - slot 1 = page 1
      mem.read(0x4000_u16).should eq(0xB1)
      mem.write_port_1ffd(0x00_u8) # back to normal - slot 1 should be page 5
      mem.read(0x4000_u16).should eq(0xB5)
    end
  end

  describe "+3 contention mask {4,5,6,7}" do
    # The +3 hardware contends pages 4-7 (vs the 128K's odd pages 1,3,5,7).
    # This is observed indirectly via slot 3 paging - the contended flag
    # the memory caches drives both contend() and io_contend().
    it "marks slot 3 contended when page 4 is mapped" do
      mem = make_memory_plus3
      mem.write_port_7ffd(4_u8)
      # page 4 is contended on +3 but NOT on 128K - this catches accidental reuse of the 128K mask.
      cpu = Z80::CPU.new(memory: mem, io: dummy_io_bus)
      mem.cpu = cpu
      cpu.tstates = 14362_i64 # first contended T-state on +3
      mem.contend(0xC000_u16)
      cpu.tstates.should be > 14362_i64
    end

    it "leaves slot 3 uncontended when page 1 is mapped" do
      mem = make_memory_plus3
      mem.write_port_7ffd(1_u8)
      cpu = Z80::CPU.new(memory: mem, io: dummy_io_bus)
      mem.cpu = cpu
      cpu.tstates = 14362_i64
      mem.contend(0xC000_u16)
      # Page 1 is NOT contended on +3 - tstates must stay put.
      cpu.tstates.should eq(14362_i64)
    end
  end

  describe "paging lock (combined 7FFD/1FFD freeze)" do
    it "freezes 0x7FFD writes once bit 5 is set" do
      mem = make_memory_plus3
      mem.write_port_7ffd(0x20_u8)         # bit 5 - lock
      mem.write_port_7ffd(0x10_u8)         # would select ROM 1 - must be ignored
      mem.read(0x0000_u16).should eq(0xA0) # still ROM 0
    end

    it "freezes 0x1FFD writes once 7FFD bit 5 is set" do
      mem = make_memory_plus3
      mem.write_port_7ffd(0x20_u8) # lock
      mem.write_port_1ffd(0x04_u8) # would switch to ROM 2 - must be ignored
      mem.read(0x0000_u16).should eq(0xA0)
    end

    it "is cleared by reset_paging" do
      mem = make_memory_plus3
      mem.write_port_7ffd(0x20_u8)
      mem.reset_paging
      mem.write_port_7ffd(0x10_u8) # should now take effect
      mem.read(0x0000_u16).should eq(0xA1)
    end
  end
end

# Minimal IOBus for CPU instantiation in contention tests - none of the
# contention assertions actually exercise I/O.
private def dummy_io_bus : Z80::IOBus
  DummyIOBus.new
end

private class DummyIOBus < Z80::IOBus
  def read(port : UInt16) : UInt8
    0xFF_u8
  end

  def write(port : UInt16, value : UInt8) : Nil
  end
end
