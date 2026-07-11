require "spec"
require "../../src/spectrum"

# Helper: creates a Memory128K with two dummy 16KB ROMs.
# ROM 0 is filled with 0xAA, ROM 1 is filled with 0xBB.
private def make_memory128k
  rom0 = Bytes.new(0x4000, 0xAA_u8)
  rom1 = Bytes.new(0x4000, 0xBB_u8)
  Spectrum::Memory::Memory128K.new(rom0, rom1)
end

describe Spectrum::Memory::Memory128K do
  describe "initial state" do
    it "has ROM 0 selected at startup" do
      mem = make_memory128k
      mem.read(0x0000_u16).should eq(0xAA) # ROM 0 data
    end

    it "has page 0 in slot 3 at startup" do
      mem = make_memory128k
      mem.write(0xC000_u16, 0x42_u8) # write to slot 3
      mem.read(0xC000_u16).should eq(0x42)
      mem.read_page(0_u8, 0x0000_u16).should eq(0x42) # confirm it's page 0
    end

    it "has normal screen (page 5) at startup" do
      mem = make_memory128k
      mem.screen_page.should eq(5)
    end

    it "has paging unlocked at startup" do
      mem = make_memory128k
      mem.port_7ffd.should eq(0)
    end
  end

  describe "slot 0 (ROM)" do
    it "reads ROM 0 by default" do
      mem = make_memory128k
      mem.read(0x0000_u16).should eq(0xAA)
      mem.read(0x3FFF_u16).should eq(0xAA)
    end

    it "switches to ROM 1 when bit 4 is set" do
      mem = make_memory128k
      mem.write_port_7ffd(0x10_u8) # bit 4 = 1 → ROM 1
      mem.read(0x0000_u16).should eq(0xBB)
    end

    it "switches back to ROM 0 when bit 4 is cleared" do
      mem = make_memory128k
      mem.write_port_7ffd(0x10_u8) # ROM 1
      mem.write_port_7ffd(0x00_u8) # ROM 0
      mem.read(0x0000_u16).should eq(0xAA)
    end

    it "silently ignores writes to ROM region" do
      mem = make_memory128k
      mem.write(0x0000_u16, 0xFF_u8)
      mem.read(0x0000_u16).should eq(0xAA) # unchanged
    end
  end

  describe "slot 1 (always page 5)" do
    it "reads and writes page 5" do
      mem = make_memory128k
      mem.write(0x4000_u16, 0x42_u8)
      mem.read(0x4000_u16).should eq(0x42)
      mem.read_page(5_u8, 0x0000_u16).should eq(0x42)
    end

    it "is not affected by paging changes" do
      mem = make_memory128k
      mem.write(0x4000_u16, 0x42_u8)
      mem.write_port_7ffd(0x05_u8)         # page 5 in slot 3 too
      mem.read(0x4000_u16).should eq(0x42) # still page 5 via slot 1
    end

    it "spans the full 16KB range" do
      mem = make_memory128k
      mem.write(0x7FFF_u16, 0xEE_u8)
      mem.read(0x7FFF_u16).should eq(0xEE)
      mem.read_page(5_u8, 0x3FFF_u16).should eq(0xEE)
    end
  end

  describe "slot 2 (always page 2)" do
    it "reads and writes page 2" do
      mem = make_memory128k
      mem.write(0x8000_u16, 0x77_u8)
      mem.read(0x8000_u16).should eq(0x77)
      mem.read_page(2_u8, 0x0000_u16).should eq(0x77)
    end

    it "is not affected by paging changes" do
      mem = make_memory128k
      mem.write(0x8000_u16, 0x77_u8)
      mem.write_port_7ffd(0x02_u8)         # page 2 in slot 3
      mem.read(0x8000_u16).should eq(0x77) # still page 2 via slot 2
    end
  end

  describe "slot 3 (switchable)" do
    it "defaults to page 0" do
      mem = make_memory128k
      mem.write_page(0_u8, 0x0000_u16, 0x11_u8)
      mem.read(0xC000_u16).should eq(0x11)
    end

    it "switches to the page specified by bits 0-2" do
      mem = make_memory128k
      # Write distinct values to pages 0-7
      8.times do |page|
        mem.write_page(page.to_u8, 0x0000_u16, (0x10 + page).to_u8)
      end

      8.times do |page|
        mem.write_port_7ffd(page.to_u8)
        mem.read(0xC000_u16).should eq((0x10 + page).to_u8)
      end
    end

    it "preserves data across page switches" do
      mem = make_memory128k
      mem.write_port_7ffd(0x03_u8) # page 3
      mem.write(0xC000_u16, 0xAA_u8)
      mem.write_port_7ffd(0x04_u8) # page 4
      mem.write(0xC000_u16, 0xBB_u8)
      mem.write_port_7ffd(0x03_u8)         # back to page 3
      mem.read(0xC000_u16).should eq(0xAA) # page 3 data preserved
    end

    it "spans the full 16KB range" do
      mem = make_memory128k
      mem.write_port_7ffd(0x01_u8) # page 1
      mem.write(0xFFFF_u16, 0xDD_u8)
      mem.read(0xFFFF_u16).should eq(0xDD)
      mem.read_page(1_u8, 0x3FFF_u16).should eq(0xDD)
    end
  end

  describe "page 5 accessible through both slot 1 and slot 3" do
    it "sees the same data from both slots" do
      mem = make_memory128k
      mem.write_port_7ffd(0x05_u8)         # page 5 in slot 3
      mem.write(0x4000_u16, 0x42_u8)       # write via slot 1
      mem.read(0xC000_u16).should eq(0x42) # read via slot 3
    end
  end

  describe "screen page select" do
    it "returns page 5 when bit 3 is clear" do
      mem = make_memory128k
      mem.write_port_7ffd(0x00_u8)
      mem.screen_page.should eq(5)
    end

    it "returns page 7 when bit 3 is set" do
      mem = make_memory128k
      mem.write_port_7ffd(0x08_u8)
      mem.screen_page.should eq(7)
    end
  end

  describe "paging lock" do
    it "ignores writes after bit 5 is set" do
      mem = make_memory128k
      mem.write_port_7ffd(0x23_u8)  # bit 5 = 1, page 3 in slot 3
      mem.write_port_7ffd(0x04_u8)  # try to switch to page 4
      mem.port_7ffd.should eq(0x23) # unchanged - locked
    end

    it "can be unlocked by reset_paging" do
      mem = make_memory128k
      mem.write_port_7ffd(0x23_u8) # lock
      mem.reset_paging
      mem.port_7ffd.should eq(0)   # reset to initial state
      mem.write_port_7ffd(0x04_u8) # should work now
      mem.port_7ffd.should eq(0x04)
    end
  end

  describe "direct page access" do
    it "read_page reads from the specified page" do
      mem = make_memory128k
      mem.write_page(3_u8, 0x100_u16, 0xEE_u8)
      mem.read_page(3_u8, 0x100_u16).should eq(0xEE)
    end

    it "write_page writes to the specified page regardless of paging state" do
      mem = make_memory128k
      mem.write_port_7ffd(0x00_u8)              # page 0 in slot 3
      mem.write_page(7_u8, 0x0000_u16, 0xFF_u8) # write directly to page 7
      mem.read_page(7_u8, 0x0000_u16).should eq(0xFF)
      # Page 7 not mapped, so slot 3 still reads page 0
      mem.read(0xC000_u16).should eq(0x00)
    end
  end

  describe "contention" do
    # `contend(addr)` is the contention API. CPU tick handlers call it at
    # T1 of each M-cycle; memory read/write themselves don't apply
    # contention (otherwise the CPU's call would double-count). Tests
    # exercise `contend` directly to verify per-page contention masks.
    it "contends slot 1 (always page 5, odd)" do
      rom0 = Bytes.new(0x4000, 0_u8)
      rom1 = Bytes.new(0x4000, 0_u8)
      mem = Spectrum::Memory::Memory128K.new(rom0, rom1)
      cpu = Z80::CPU.new(memory: mem, io: Z80::NullIO.new)
      mem.cpu = cpu

      # Position at first contended T-state (128K: 14361, not 48K's 14335)
      cpu.tstates = 14361
      mem.contend(0x4000_u16)
      # Should have added 6 T-states of contention
      cpu.tstates.should eq(14361 + 6)
    end

    it "contends slot 3 when an odd page is selected" do
      rom0 = Bytes.new(0x4000, 0_u8)
      rom1 = Bytes.new(0x4000, 0_u8)
      mem = Spectrum::Memory::Memory128K.new(rom0, rom1)
      cpu = Z80::CPU.new(memory: mem, io: Z80::NullIO.new)
      mem.cpu = cpu

      mem.write_port_7ffd(0x01_u8) # page 1 (odd → contended)
      cpu.tstates = 14361
      mem.contend(0xC000_u16)
      cpu.tstates.should eq(14361 + 6)
    end

    it "does not contend slot 3 when an even page is selected" do
      rom0 = Bytes.new(0x4000, 0_u8)
      rom1 = Bytes.new(0x4000, 0_u8)
      mem = Spectrum::Memory::Memory128K.new(rom0, rom1)
      cpu = Z80::CPU.new(memory: mem, io: Z80::NullIO.new)
      mem.cpu = cpu

      mem.write_port_7ffd(0x04_u8) # page 4 (even → not contended)
      cpu.tstates = 14335
      mem.contend(0xC000_u16)
      cpu.tstates.should eq(14335) # no contention
    end

    it "does not contend slot 2 (page 2, even)" do
      rom0 = Bytes.new(0x4000, 0_u8)
      rom1 = Bytes.new(0x4000, 0_u8)
      mem = Spectrum::Memory::Memory128K.new(rom0, rom1)
      cpu = Z80::CPU.new(memory: mem, io: Z80::NullIO.new)
      mem.cpu = cpu

      cpu.tstates = 14335
      mem.contend(0x8000_u16)
      cpu.tstates.should eq(14335) # no contention
    end

    it "does not contend slot 0 (ROM)" do
      rom0 = Bytes.new(0x4000, 0_u8)
      rom1 = Bytes.new(0x4000, 0_u8)
      mem = Spectrum::Memory::Memory128K.new(rom0, rom1)
      cpu = Z80::CPU.new(memory: mem, io: Z80::NullIO.new)
      mem.cpu = cpu

      cpu.tstates = 14335
      mem.contend(0x0000_u16)
      cpu.tstates.should eq(14335) # no contention
    end

    it "does not contend when CPU is not connected" do
      mem = make_memory128k
      mem.contend(0x4000_u16) # should not crash
    end
  end

  describe "constructor validation" do
    it "raises on wrong ROM 0 size" do
      expect_raises(ArgumentError) do
        Spectrum::Memory::Memory128K.new(Bytes.new(100), Bytes.new(0x4000))
      end
    end

    it "raises on wrong ROM 1 size" do
      expect_raises(ArgumentError) do
        Spectrum::Memory::Memory128K.new(Bytes.new(0x4000), Bytes.new(100))
      end
    end
  end
end
