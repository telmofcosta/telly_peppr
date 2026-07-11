require "spec"
require "../../src/spectrum"

describe Spectrum::Memory::Contention do
  describe "TABLE" do
    it "has correct size" do
      Spectrum::Memory::Contention.table.size.should eq(69888)
    end

    it "has zero delay before the first contended T-state" do
      # T-states 0 through 14334 are top border - no contention.
      Spectrum::Memory::Contention.delay(0_i64).should eq(0)
      Spectrum::Memory::Contention.delay(14334_i64).should eq(0)
    end

    it "has the correct 8-T-state delay pattern at the first contended line" do
      # First contended T-state is 14335. The pattern repeats every 8 T-states:
      # offsets 0-7 → delays 6, 5, 4, 3, 2, 1, 0, 0.
      base = 14335_i64
      Spectrum::Memory::Contention.delay(base + 0).should eq(6)
      Spectrum::Memory::Contention.delay(base + 1).should eq(5)
      Spectrum::Memory::Contention.delay(base + 2).should eq(4)
      Spectrum::Memory::Contention.delay(base + 3).should eq(3)
      Spectrum::Memory::Contention.delay(base + 4).should eq(2)
      Spectrum::Memory::Contention.delay(base + 5).should eq(1)
      Spectrum::Memory::Contention.delay(base + 6).should eq(0)
      Spectrum::Memory::Contention.delay(base + 7).should eq(0)
    end

    it "repeats the pattern across the contended portion of a scanline" do
      base = 14335_i64
      # Second cycle starts at offset 8.
      Spectrum::Memory::Contention.delay(base + 8).should eq(6)
      Spectrum::Memory::Contention.delay(base + 9).should eq(5)
      # 16th cycle (offset 120-127) is the last contended group.
      Spectrum::Memory::Contention.delay(base + 120).should eq(6)
      Spectrum::Memory::Contention.delay(base + 127).should eq(0)
    end

    it "has zero delay in the horizontal blank portion of a display scanline" do
      # Each scanline is 224 T-states. The first 128 are contended, the
      # remaining 96 (offsets 128-223) are horizontal blank - no contention.
      base = 14335_i64
      Spectrum::Memory::Contention.delay(base + 128).should eq(0)
      Spectrum::Memory::Contention.delay(base + 200).should eq(0)
      Spectrum::Memory::Contention.delay(base + 223).should eq(0)
    end

    it "has contention on the second display scanline" do
      # Second line starts 224 T-states after the first.
      base = 14335_i64 + 224
      Spectrum::Memory::Contention.delay(base + 0).should eq(6)
      Spectrum::Memory::Contention.delay(base + 5).should eq(1)
    end

    it "has contention on the last display scanline (line 191)" do
      base = 14335_i64 + 191 * 224
      Spectrum::Memory::Contention.delay(base + 0).should eq(6)
      Spectrum::Memory::Contention.delay(base + 127).should eq(0)
    end

    it "has zero delay after the last display scanline" do
      # Bottom border starts after 192 display lines.
      bottom_border_start = 14335_i64 + 192 * 224
      Spectrum::Memory::Contention.delay(bottom_border_start).should eq(0)
      Spectrum::Memory::Contention.delay(bottom_border_start + 100).should eq(0)
    end

    it "wraps around the frame boundary" do
      # T-state 69888 is the same as T-state 0 (start of next frame).
      Spectrum::Memory::Contention.delay(69888_i64).should eq(0)
      # T-state 69888 + 14335 = first contended T-state of the next frame.
      Spectrum::Memory::Contention.delay(69888_i64 + 14335).should eq(6)
    end
  end

  describe "delay" do
    it "handles large T-state values correctly" do
      # Verify modular arithmetic works for multi-frame T-state counts.
      frames = 1000_i64
      Spectrum::Memory::Contention.delay(frames * 69888 + 14335).should eq(6)
      Spectrum::Memory::Contention.delay(frames * 69888 + 14340).should eq(1)
    end
  end
end

# Integration test: contended memory applies delay to CPU T-states.
describe "Contended memory timing" do
  # In the tick-based model, contention is applied by CPU tick handlers via memory.contend(), not by
  # memory.read/write. These tests verify the contend() method directly.
  it "adds contention delay when contend() called on contended address during display" do
    rom = Bytes.new(0x4000, 0_u8)
    memory = Spectrum::Memory::Memory48K.new(rom)
    cpu = Z80::CPU.new(memory: memory, io: Z80::NullIO.new)
    memory.cpu = cpu

    cpu.tstates = 14335
    memory.contend(0x4000_u16)
    # Should have added 6 T-states of contention.
    cpu.tstates.should eq(14335 + 6)
  end

  it "does not add contention for uncontended addresses" do
    rom = Bytes.new(0x4000, 0_u8)
    memory = Spectrum::Memory::Memory48K.new(rom)
    cpu = Z80::CPU.new(memory: memory, io: Z80::NullIO.new)
    memory.cpu = cpu

    cpu.tstates = 14335
    memory.contend(0x8000_u16)
    cpu.tstates.should eq(14335)
  end

  it "does not add contention for ROM addresses" do
    rom = Bytes.new(0x4000, 0_u8)
    memory = Spectrum::Memory::Memory48K.new(rom)
    cpu = Z80::CPU.new(memory: memory, io: Z80::NullIO.new)
    memory.cpu = cpu

    cpu.tstates = 14335
    memory.contend(0x0000_u16)
    cpu.tstates.should eq(14335)
  end

  it "does not add contention during vertical blank" do
    rom = Bytes.new(0x4000, 0_u8)
    memory = Spectrum::Memory::Memory48K.new(rom)
    cpu = Z80::CPU.new(memory: memory, io: Z80::NullIO.new)
    memory.cpu = cpu

    cpu.tstates = 0 # top border - no contention
    memory.contend(0x4000_u16)
    cpu.tstates.should eq(0)
  end

  it "does not add contention when CPU is not connected" do
    rom = Bytes.new(0x4000, 0_u8)
    memory = Spectrum::Memory::Memory48K.new(rom)
    # No memory.cpu = cpu call - contention is disabled.
    memory.contend(0x4000_u16)
    # No crash, no contention. (Can't check T-states - no CPU reference.)
  end

  it "applies contention to LD A,(HL) when HL is in contended region during display" do
    # Opcode 0x7E = LD A,(HL) at address 0x0000 (ROM - uncontended).
    rom = Bytes.new(0x4000, 0_u8)
    rom[0] = 0x7E_u8
    memory = Spectrum::Memory::Memory48K.new(rom)
    cpu = Z80::CPU.new(memory: memory, io: Z80::NullIO.new)
    memory.cpu = cpu
    cpu.pc = 0x0000_u16

    # Point HL to contended memory.
    cpu.h = 0x40_u8
    cpu.l = 0x00_u8

    # Position so that the (HL) read hits the first contended T-state. M1 fetch is from 0x0000 (ROM,
    # uncontended), takes 4T. Then the read from 0x4000 happens at T+4. For that read to be
    # contended, we need T+4 = 14335, so start at T = 14331.
    cpu.tstates = 14331

    tstates = cpu.step

    # Without contention: 7 T-states (4 M1 + 3 read).
    # With contention: the read at T+4 = 14335 adds 6 T-states.
    # Total: 7 + 6 = 13.
    tstates.should eq(13)
  end
end
