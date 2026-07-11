require "spec"
require "../../src/spectrum"

private def make_48k : {Z80::CPU, Spectrum::ULA::ULA48K, Spectrum::Memory::Memory48K}
  rom = Bytes.new(0x4000, 0_u8)
  mem = Spectrum::Memory::Memory48K.new(rom)
  ula = Spectrum::ULA::ULA48K.new(mem)
  cpu = Z80::CPU.new(memory: mem, io: ula)
  {cpu, ula, mem}
end

private def make_128k : {Z80::CPU, Spectrum::ULA::ULA128K, Spectrum::Memory::Memory128K, Spectrum::Audio::AY}
  rom0 = Bytes.new(0x4000, 0_u8)
  rom1 = Bytes.new(0x4000, 0_u8)
  mem = Spectrum::Memory::Memory128K.new(rom0, rom1)
  ula = Spectrum::ULA::ULA128K.new(mem)
  cpu = Z80::CPU.new(memory: mem, io: ula)
  {cpu, ula, mem, ula.ay}
end

describe Spectrum::Snapshot::SzxFile do
  describe "48K round-trip" do
    it "preserves CPU registers" do
      cpu1, ula1, mem1 = make_48k

      # Set distinctive register values
      cpu1.pc = 0x1234_u16
      cpu1.sp = 0x5678_u16
      cpu1.af = 0x9ABC_u16
      cpu1.bc = 0xDEF0_u16
      cpu1.de = 0x1111_u16
      cpu1.hl = 0x2222_u16
      cpu1.ix = 0x3333_u16
      cpu1.iy = 0x4444_u16
      cpu1.i = 0x55_u8
      cpu1.r = 0x66_u8
      cpu1.iff1 = true
      cpu1.iff2 = false
      cpu1.im = 2_u8
      cpu1.wz = 0x7777_u16
      cpu1.halted = true

      # Save and load
      tmp = File.tempfile("szx_test", ".szx") { |_| }
      begin
        Spectrum::Snapshot::SzxFile.save(tmp.path, cpu1, ula1, "48k", mem1)
        cpu2, ula2, mem2 = make_48k
        Spectrum::Snapshot::SzxFile.load(tmp.path, cpu2, ula2, mem2)

        # Verify round-trip
        cpu2.pc.should eq(cpu1.pc)
        cpu2.sp.should eq(cpu1.sp)
        cpu2.af.should eq(cpu1.af)
        cpu2.bc.should eq(cpu1.bc)
        cpu2.de.should eq(cpu1.de)
        cpu2.hl.should eq(cpu1.hl)
        cpu2.ix.should eq(cpu1.ix)
        cpu2.iy.should eq(cpu1.iy)
        cpu2.i.should eq(cpu1.i)
        cpu2.r.should eq(cpu1.r)
        cpu2.iff1?.should eq(cpu1.iff1?)
        cpu2.iff2?.should eq(cpu1.iff2?)
        cpu2.im.should eq(cpu1.im)
        cpu2.wz.should eq(cpu1.wz)
        cpu2.halted?.should eq(cpu1.halted?)
      ensure
        tmp.delete
      end
    end

    it "preserves border color" do
      cpu1, ula1, mem1 = make_48k
      ula1.border_color = 3_u8

      tmp = File.tempfile("szx_test", ".szx") { |_| }
      begin
        Spectrum::Snapshot::SzxFile.save(tmp.path, cpu1, ula1, "48k", mem1)
        cpu2, ula2, mem2 = make_48k
        Spectrum::Snapshot::SzxFile.load(tmp.path, cpu2, ula2, mem2)

        ula2.border_color.should eq(3_u8)
      ensure
        tmp.delete
      end
    end

    it "preserves RAM page contents" do
      cpu1, ula1, mem1 = make_48k

      # Write test patterns to RAM pages
      50.times { |i| mem1.write((0x4000 + i).to_u16, i.to_u8) }
      75.times { |i| mem1.write((0x8000 + i).to_u16, (i + 100).to_u8) }
      25.times { |i| mem1.write((0xC000 + i).to_u16, (i + 200).to_u8) }

      tmp = File.tempfile("szx_test", ".szx") { |_| }
      begin
        Spectrum::Snapshot::SzxFile.save(tmp.path, cpu1, ula1, "48k", mem1)
        cpu2, ula2, mem2 = make_48k
        Spectrum::Snapshot::SzxFile.load(tmp.path, cpu2, ula2, mem2)

        # Verify page contents
        50.times { |i| mem2.read((0x4000 + i).to_u16).should eq(i.to_u8) }
        75.times { |i| mem2.read((0x8000 + i).to_u16).should eq((i + 100).to_u8) }
        25.times { |i| mem2.read((0xC000 + i).to_u16).should eq((i + 200).to_u8) }
      ensure
        tmp.delete
      end
    end
  end

  describe "128K round-trip" do
    it "preserves port 7FFD state" do
      cpu1, ula1, mem1, ay1 = make_128k
      mem1.write_port_7ffd(0x10_u8)

      tmp = File.tempfile("szx_test", ".szx") { |_| }
      begin
        Spectrum::Snapshot::SzxFile.save(tmp.path, cpu1, ula1, "128k", nil, mem1, ay1)
        cpu2, ula2, mem2, ay2 = make_128k
        Spectrum::Snapshot::SzxFile.load(tmp.path, cpu2, ula2, nil, mem2, ay2)

        mem2.port_7ffd.should eq(0x10_u8)
      ensure
        tmp.delete
      end
    end

    it "preserves AY register values" do
      cpu1, ula1, mem1, ay1 = make_128k

      # Write distinct values to all AY registers, accounting for bit masks
      # that apply_register uses (regs 1,3,5 -> 0x0F, regs 6,8,9,10 -> 0x1F, reg 13 -> 0x0F, regs 14-15 -> 0xFF)
      test_values = [
        0x50_u8, # reg 0: no mask
        0x5F_u8, # reg 1: masked to 0x0F -> 0x0F
        0x50_u8, # reg 2: no mask
        0x5F_u8, # reg 3: masked to 0x0F -> 0x0F
        0x50_u8, # reg 4: no mask
        0x5F_u8, # reg 5: masked to 0x0F -> 0x0F
        0x5F_u8, # reg 6: masked to 0x1F -> 0x1F
        0x50_u8, # reg 7: no mask
        0x5F_u8, # reg 8: masked to 0x1F -> 0x1F
        0x5F_u8, # reg 9: masked to 0x1F -> 0x1F
        0x5F_u8, # reg 10: masked to 0x1F -> 0x1F
        0x50_u8, # reg 11: no mask
        0x50_u8, # reg 12: no mask
        0x5F_u8, # reg 13: masked to 0x0F -> 0x0F
        0x50_u8, # reg 14: always 0xFF
        0x50_u8, # reg 15: always 0xFF
      ]
      test_values.each_with_index do |val, i|
        ay1.select_register(i.to_u8)
        ay1.write_register(0_i64, val)
      end
      # Process transitions to apply them to readable registers
      buffer = Slice(Float32).new(1)
      ay1.generate(buffer, 1, 0_i64, 44100)

      tmp = File.tempfile("szx_test", ".szx") { |_| }
      begin
        Spectrum::Snapshot::SzxFile.save(tmp.path, cpu1, ula1, "128k", nil, mem1, ay1)
        cpu2, ula2, mem2, ay2 = make_128k
        Spectrum::Snapshot::SzxFile.load(tmp.path, cpu2, ula2, nil, mem2, ay2)

        # Process transitions on loaded AY
        buffer = Slice(Float32).new(1)
        ay2.generate(buffer, 1, 0_i64, 44100)

        # Verify AY registers match expected masked values
        expected_values = [
          0x50_u8, # reg 0: 0x50
          0x0F_u8, # reg 1: 0x5F & 0x0F = 0x0F
          0x50_u8, # reg 2: 0x50
          0x0F_u8, # reg 3: 0x5F & 0x0F = 0x0F
          0x50_u8, # reg 4: 0x50
          0x0F_u8, # reg 5: 0x5F & 0x0F = 0x0F
          0x1F_u8, # reg 6: 0x5F & 0x1F = 0x1F
          0x50_u8, # reg 7: 0x50
          0x1F_u8, # reg 8: 0x5F & 0x1F = 0x1F
          0x1F_u8, # reg 9: 0x5F & 0x1F = 0x1F
          0x1F_u8, # reg 10: 0x5F & 0x1F = 0x1F
          0x50_u8, # reg 11: 0x50
          0x50_u8, # reg 12: 0x50
          0x0F_u8, # reg 13: 0x5F & 0x0F = 0x0F
          0xFF_u8, # reg 14: always 0xFF
          0xFF_u8, # reg 15: always 0xFF
        ]
        expected_values.each_with_index do |expected, i|
          ay2.select_register(i.to_u8)
          ay2.read_register.should eq(expected)
        end
      ensure
        tmp.delete
      end
    end
  end

  describe "error handling" do
    it "rejects too-small files" do
      tmp = File.tempfile("szx_test", ".szx") { |file| file.write(Bytes[1, 2, 3, 4]) }
      begin
        cpu, ula, mem = make_48k
        expect_raises(Exception) do
          Spectrum::Snapshot::SzxFile.load(tmp.path, cpu, ula, mem)
        end
      ensure
        tmp.delete
      end
    end

    it "rejects files with bad magic" do
      tmp = File.tempfile("szx_test", ".szx") do |file|
        file.write(Bytes[0x58, 0x58, 0x58, 0x58, 0, 0, 1, 0])
      end
      begin
        cpu, ula, mem = make_48k
        expect_raises(Exception) do
          Spectrum::Snapshot::SzxFile.load(tmp.path, cpu, ula, mem)
        end
      ensure
        tmp.delete
      end
    end
  end

  describe "real snapshot" do
    it "loads the flower fixture without errors" do
      cpu, ula, mem = make_48k
      Spectrum::Snapshot::SzxFile.load("assets/tests/flower/flower.szx", cpu, ula, mem)

      cpu.pc.should_not eq(0x0000_u16)
    end
  end

  describe "Pentagon round-trip" do
    it "saves with MACHINE_PENTAGON and restores CPU + RAM + paging" do
      rom0 = Bytes.new(0x4000, 0_u8)
      rom1 = Bytes.new(0x4000, 0_u8)
      mem1 = Spectrum::Memory::MemoryPentagon.new(rom0, rom1)
      ula1 = Spectrum::ULA::ULAPentagon.new(mem1)
      cpu1 = Z80::CPU.new(memory: mem1, io: ula1)

      cpu1.pc = 0x9ABC_u16
      cpu1.sp = 0x6000_u16
      mem1.write_port_7ffd(0x06_u8)
      mem1.write_page(6_u8, 0x0030_u16, 0xCD_u8)

      tmp = File.tempfile("szx_pent", ".szx") { |_| }
      begin
        Spectrum::Snapshot::SzxFile.save(tmp.path, cpu1, ula1, "pentagon", nil, mem1, ula1.ay)

        data = File.read(tmp.path).to_slice
        data[6].should eq(Spectrum::Snapshot::SzxFile::MACHINE_PENTAGON)

        mem2 = Spectrum::Memory::MemoryPentagon.new(rom0, rom1)
        ula2 = Spectrum::ULA::ULAPentagon.new(mem2)
        cpu2 = Z80::CPU.new(memory: mem2, io: ula2)
        Spectrum::Snapshot::SzxFile.load(tmp.path, cpu2, ula2, nil, mem2, ula2.ay)

        cpu2.pc.should eq(0x9ABC_u16)
        cpu2.sp.should eq(0x6000_u16)
        mem2.port_7ffd.should eq(0x06_u8)
        mem2.read_page(6_u8, 0x0030_u16).should eq(0xCD_u8)
      ensure
        tmp.delete
      end
    end
  end
end
