require "spec"
require "../../src/spectrum"

private def make_memory_pentagon
  rom0 = Bytes.new(0x4000, 0xAA_u8)
  rom1 = Bytes.new(0x4000, 0xBB_u8)
  Spectrum::Memory::MemoryPentagon.new(rom0, rom1)
end

describe Spectrum::Memory::MemoryPentagon do
  it "behaves like 128K for ROM selection and paging" do
    mem = make_memory_pentagon
    mem.read(0x0000_u16).should eq(0xAA)
    mem.write_port_7ffd(0x10_u8)
    mem.read(0x0000_u16).should eq(0xBB)
  end

  it "applies no memory contention" do
    rom0 = Bytes.new(0x4000, 0_u8)
    rom1 = Bytes.new(0x4000, 0_u8)
    mem = Spectrum::Memory::MemoryPentagon.new(rom0, rom1)
    cpu = Z80::CPU.new(memory: mem, io: Spectrum::ULA::ULAPentagon.new(mem))
    mem.cpu = cpu

    # Slot 1 (page 5) would be contended on a stock 128K; Pentagon must
    # add zero T-states regardless of the current frame position.
    cpu.tstates = 14_500_i64 # well inside the display area
    before = cpu.tstates
    mem.contend(0x4000_u16)
    (cpu.tstates - before).should eq(0)
  end

  it "applies no I/O contention" do
    rom0 = Bytes.new(0x4000, 0_u8)
    rom1 = Bytes.new(0x4000, 0_u8)
    mem = Spectrum::Memory::MemoryPentagon.new(rom0, rom1)
    cpu = Z80::CPU.new(memory: mem, io: Spectrum::ULA::ULAPentagon.new(mem))
    mem.cpu = cpu

    cpu.tstates = 14_500_i64
    before = cpu.tstates
    mem.io_contend(0xFE_u16) # ULA port, contended on 48K/128K
    (cpu.tstates - before).should eq(0)
  end
end

# ROM 0 = 0xAA, ROM 1 = 0xBB, TR-DOS = 0xCC. Easy to tell which is mapped.
private def make_with_trdos
  Spectrum::Memory::MemoryPentagon.new(
    Bytes.new(0x4000, 0xAA_u8),
    Bytes.new(0x4000, 0xBB_u8),
    Bytes.new(0x4000, 0xCC_u8))
end

describe "MemoryPentagon TR-DOS auto-paging" do
  it "does nothing when ROM 0 is selected and PC enters 0x3Dxx" do
    mem = make_with_trdos
    mem.write_port_7ffd(0x00_u8) # ROM 0 selected
    mem.on_m1_fetch(0x3D00_u16)
    mem.trdos_active?.should be_false
    mem.read(0x0000_u16).should eq(0xAA)
  end

  it "pages TR-DOS in when ROM 1 is selected and PC enters 0x3Dxx" do
    mem = make_with_trdos
    mem.write_port_7ffd(0x10_u8) # ROM 1 selected
    mem.read(0x0000_u16).should eq(0xBB)
    mem.on_m1_fetch(0x3D03_u16)
    mem.trdos_active?.should be_true
    mem.read(0x0000_u16).should eq(0xCC) # TR-DOS now mapped
  end

  it "keeps TR-DOS mapped on M1 fetches that stay inside ROM" do
    mem = make_with_trdos
    mem.write_port_7ffd(0x10_u8)
    mem.on_m1_fetch(0x3D03_u16)
    mem.on_m1_fetch(0x0123_u16) # still inside ROM area
    mem.trdos_active?.should be_true
    mem.read(0x0000_u16).should eq(0xCC)
  end

  it "pages TR-DOS out on M1 fetch from RAM (>= 0x4000)" do
    mem = make_with_trdos
    mem.write_port_7ffd(0x10_u8)
    mem.on_m1_fetch(0x3D03_u16)
    mem.on_m1_fetch(0x4000_u16)
    mem.trdos_active?.should be_false
    mem.read(0x0000_u16).should eq(0xBB) # back to ROM 1
  end

  it "drops TR-DOS overlay when 0x7FFD switches to ROM 0" do
    mem = make_with_trdos
    mem.write_port_7ffd(0x10_u8)
    mem.on_m1_fetch(0x3D03_u16)
    mem.trdos_active?.should be_true
    mem.write_port_7ffd(0x00_u8) # ROM 0
    mem.trdos_active?.should be_false
    mem.read(0x0000_u16).should eq(0xAA)
  end

  it "suppresses tape trap while TR-DOS ROM is overlaid" do
    mem = make_with_trdos
    mem.write_port_7ffd(0x10_u8)
    mem.trap_rom_active?.should be_true # ROM 1 = BASIC, trap allowed
    mem.on_m1_fetch(0x3D03_u16)
    mem.trap_rom_active?.should be_false # TR-DOS ROM, trap blocked
  end

  it "is a no-op when no TR-DOS ROM is fitted" do
    mem = Spectrum::Memory::MemoryPentagon.new(
      Bytes.new(0x4000, 0xAA_u8),
      Bytes.new(0x4000, 0xBB_u8))
    mem.write_port_7ffd(0x10_u8)
    mem.on_m1_fetch(0x3D03_u16)
    mem.trdos_active?.should be_false
    mem.read(0x0000_u16).should eq(0xBB)
  end
end

describe "MemoryPentagon NMI" do
  {0x10_u8 => "ROM 1", 0x00_u8 => "ROM 0"}.each do |port, name|
    it "pages TR-DOS in when the CPU takes an NMI with #{name} selected" do
      mem = make_with_trdos
      mem.write_port_7ffd(port)
      cpu = Z80::CPU.new(memory: mem, io: Spectrum::ULA::ULAPentagon.new(mem))
      mem.cpu = cpu
      cpu.pc = 0x8000_u16
      cpu.sp = 0xC000_u16
      cpu.nmi
      cpu.pc.should eq(0x0066)
      mem.read16(0xBFFE_u16).should eq(0x8000)
      mem.trdos_active?.should be_true
      mem.read(0x0066_u16).should eq(0xCC)
    end
  end

  it "leaves the ROM alone on an NMI when no TR-DOS ROM is fitted" do
    mem = make_memory_pentagon
    mem.write_port_7ffd(0x10_u8)
    mem.on_nmi
    mem.trdos_active?.should be_false
    mem.read(0x0066_u16).should eq(0xBB)
  end
end

describe Spectrum::ULA::ULAPentagon do
  it "uses Pentagon frame timing (224 × 320 = 71680 T-states)" do
    rom0 = Bytes.new(0x4000, 0_u8)
    rom1 = Bytes.new(0x4000, 0_u8)
    mem = Spectrum::Memory::MemoryPentagon.new(rom0, rom1)
    ula = Spectrum::ULA::ULAPentagon.new(mem)
    ula.frame_tstates.should eq(71680)
    ula.line_tstates.should eq(224)
    ula.display_start_tstate.should eq(17920)
  end
end
