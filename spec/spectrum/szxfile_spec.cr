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
      cpu1.ei_pending = true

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
        cpu2.ei_pending?.should be_true
      ensure
        tmp.delete
      end
    end

    it "writes a 37-byte Z80R chunk with the EI and HALTED flags at 34 and WZ at 35" do
      cpu, ula, mem = make_48k
      cpu.wz = 0xA1B2_u16
      cpu.halted = true
      cpu.ei_pending = true

      tmp = File.tempfile("szx_test", ".szx") { |_| }
      begin
        Spectrum::Snapshot::SzxFile.save(tmp.path, cpu, ula, "48k", mem)
        bytes = File.read(tmp.path).to_slice
        String.new(bytes[8, 4]).should eq("Z80R")
        IO::ByteFormat::LittleEndian.decode(UInt32, bytes[12, 4]).should eq(37_u32)
        z80r = bytes[16, 37]
        z80r[34].should eq(0x03_u8)
        IO::ByteFormat::LittleEndian.decode(UInt16, z80r[35, 2]).should eq(0xA1B2_u16)
      ensure
        tmp.delete
      end
    end

    it "names the AY chunk with two NUL bytes and saves the +2 with machine id 3" do
      cpu, ula, mem, ay = make_128k

      tmp = File.tempfile("szx_test", ".szx") { |_| }
      begin
        Spectrum::Snapshot::SzxFile.save(tmp.path, cpu, ula, "+2", memory128k: mem, ay: ay)
        bytes = File.read(tmp.path).to_slice
        bytes[6].should eq(3_u8)
        pos = 8
        ids = [] of Bytes
        while pos < bytes.size
          ids << bytes[pos, 4]
          pos += 8 + IO::ByteFormat::LittleEndian.decode(UInt32, bytes[pos + 4, 4])
        end
        ids.should contain(Bytes[0x41, 0x59, 0x00, 0x00])
      ensure
        tmp.delete
      end
    end

    it "ignores RAM pages above 7" do
      cpu, ula, mem, ay = make_128k
      tmp = File.tempfile("szx_test", ".szx") { |_| }
      begin
        Spectrum::Snapshot::SzxFile.save(tmp.path, cpu, ula, "128k", memory128k: mem, ay: ay)
        bytes = File.read(tmp.path).to_slice
        page = IO::Memory.new
        page.write_bytes(1_u16, IO::ByteFormat::LittleEndian)
        page.write_byte(9_u8)
        Compress::Zlib::Writer.open(page, &.write(Bytes.new(0x4000, 1_u8)))
        extra = IO::Memory.new
        extra.write("RAMP".to_slice)
        extra.write_bytes(page.size.to_u32, IO::ByteFormat::LittleEndian)
        extra.write(page.to_slice)
        File.write(tmp.path, bytes + extra.to_slice)

        cpu2, ula2, mem2, ay2 = make_128k
        Spectrum::Snapshot::SzxFile.load(tmp.path, cpu2, ula2, memory128k: mem2, ay: ay2)
      ensure
        tmp.delete
      end
    end

    it "rejects chunks of the wrong length and truncated files" do
      cpu, ula, mem = make_48k
      tmp = File.tempfile("szx_test", ".szx") { |_| }
      begin
        Spectrum::Snapshot::SzxFile.save(tmp.path, cpu, ula, "48k", mem)
        good = File.read(tmp.path).to_slice

        # A Z80R chunk one byte too short, followed by the rest of the file.
        short_z80r = IO::Memory.new
        short_z80r.write(good[0, 8])
        short_z80r.write("Z80R".to_slice)
        short_z80r.write_bytes(36_u32, IO::ByteFormat::LittleEndian)
        short_z80r.write(Bytes.new(36))
        short_z80r.write(good[16 + 37, good.size - 16 - 37])
        c2, u2, m2 = make_48k
        expect_raises(Exception, /Z80R/) do
          Spectrum::Snapshot::SzxFile.load_from_bytes(short_z80r.to_slice, c2, u2, memory48k: m2)
        end

        c3, u3, m3 = make_48k
        expect_raises(Exception, /runs past/) do
          Spectrum::Snapshot::SzxFile.load_from_bytes(good[0, good.size - 1], c3, u3, memory48k: m3)
        end
      ensure
        tmp.delete
      end
    end

    it "reads WZ and the flags only from the versions that define them" do
      cpu, ula, mem = make_48k
      cpu.wz = 0x1234_u16
      cpu.halted = true
      tmp = File.tempfile("szx_test", ".szx") { |_| }
      begin
        Spectrum::Snapshot::SzxFile.save(tmp.path, cpu, ula, "48k", mem)
        old = File.read(tmp.path).to_slice.dup
        old[5] = 0_u8 # version 1.0: bytes 33-36 are reserved

        c2, u2, m2 = make_48k
        c2.wz = 0x4321_u16
        Spectrum::Snapshot::SzxFile.load_from_bytes(old, c2, u2, memory48k: m2)
        c2.wz.should eq(0x4321_u16)
        c2.halted?.should be_false
      ensure
        tmp.delete
      end
    end

    it "writes an 8-byte SPCR chunk" do
      cpu, ula, mem = make_48k

      tmp = File.tempfile("szx_test", ".szx") { |_| }
      begin
        Spectrum::Snapshot::SzxFile.save(tmp.path, cpu, ula, "48k", mem)
        bytes = File.read(tmp.path).to_slice
        spcr = 8 + 8 + 37
        String.new(bytes[spcr, 4]).should eq("SPCR")
        IO::ByteFormat::LittleEndian.decode(UInt32, bytes[spcr + 4, 4]).should eq(8_u32)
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
