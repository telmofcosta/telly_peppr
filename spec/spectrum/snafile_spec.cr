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

private def make_pentagon : {Z80::CPU, Spectrum::ULA::ULAPentagon, Spectrum::Memory::MemoryPentagon}
  rom0 = Bytes.new(0x4000, 0_u8)
  rom1 = Bytes.new(0x4000, 0_u8)
  trdos = Bytes.new(0x4000, 0xCC_u8)
  mem = Spectrum::Memory::MemoryPentagon.new(rom0, rom1, trdos)
  ula = Spectrum::ULA::ULAPentagon.new(mem)
  cpu = Z80::CPU.new(memory: mem, io: ula)
  {cpu, ula, mem}
end

describe Spectrum::Snapshot::SnaFile do
  describe "round-trip" do
    it "preserves CPU registers" do
      cpu1, _, mem1 = make_48k

      cpu1.pc = 0x1234_u16
      cpu1.sp = 0xFFF0_u16 # SNA pushes PC, so SP must be in RAM with headroom
      cpu1.af = 0x9ABC_u16
      cpu1.bc = 0xDEF0_u16
      cpu1.de = 0x1111_u16
      cpu1.hl = 0x2222_u16
      cpu1.ix = 0x3333_u16
      cpu1.iy = 0x4444_u16
      cpu1.i = 0x55_u8
      cpu1.r = 0x66_u8
      cpu1.iff1 = true
      cpu1.iff2 = true
      cpu1.im = 2_u8

      tmp = File.tempfile("sna_test", ".sna") { |_| }
      begin
        Spectrum::Snapshot::SnaFile.save(tmp.path, cpu1, mem1, 0_u8)
        cpu2, _, mem2 = make_48k
        Spectrum::Snapshot::SnaFile.load(tmp.path, cpu2, mem2)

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
        cpu2.iff2?.should eq(cpu1.iff2?)
        cpu2.iff1?.should eq(cpu1.iff2?) # SNA stores only IFF2; loader mirrors to IFF1
        cpu2.im.should eq(cpu1.im)
      ensure
        tmp.delete
      end
    end

    it "preserves shadow registers" do
      cpu1, _, mem1 = make_48k
      cpu1.sp = 0xFFF0_u16
      cpu1.a_shadow = 0x11_u8
      cpu1.f_shadow = 0x22_u8
      cpu1.b_shadow = 0x33_u8
      cpu1.c_shadow = 0x44_u8
      cpu1.d_shadow = 0x55_u8
      cpu1.e_shadow = 0x66_u8
      cpu1.h_shadow = 0x77_u8
      cpu1.l_shadow = 0x88_u8

      tmp = File.tempfile("sna_test", ".sna") { |_| }
      begin
        Spectrum::Snapshot::SnaFile.save(tmp.path, cpu1, mem1, 0_u8)
        cpu2, _, mem2 = make_48k
        Spectrum::Snapshot::SnaFile.load(tmp.path, cpu2, mem2)

        cpu2.a_shadow.should eq(0x11_u8)
        cpu2.f_shadow.should eq(0x22_u8)
        cpu2.b_shadow.should eq(0x33_u8)
        cpu2.c_shadow.should eq(0x44_u8)
        cpu2.d_shadow.should eq(0x55_u8)
        cpu2.e_shadow.should eq(0x66_u8)
        cpu2.h_shadow.should eq(0x77_u8)
        cpu2.l_shadow.should eq(0x88_u8)
      ensure
        tmp.delete
      end
    end

    it "preserves RAM contents in all three pages" do
      cpu1, _, mem1 = make_48k
      cpu1.sp = 0xFFF0_u16

      50.times { |i| mem1.write((0x4000 + i).to_u16, i.to_u8) }
      75.times { |i| mem1.write((0x8000 + i).to_u16, (i + 100).to_u8) }
      25.times { |i| mem1.write((0xC000 + i).to_u16, (i + 200).to_u8) }

      tmp = File.tempfile("sna_test", ".sna") { |_| }
      begin
        Spectrum::Snapshot::SnaFile.save(tmp.path, cpu1, mem1, 0_u8)
        cpu2, _, mem2 = make_48k
        Spectrum::Snapshot::SnaFile.load(tmp.path, cpu2, mem2)

        50.times { |i| mem2.read((0x4000 + i).to_u16).should eq(i.to_u8) }
        75.times { |i| mem2.read((0x8000 + i).to_u16).should eq((i + 100).to_u8) }
        25.times { |i| mem2.read((0xC000 + i).to_u16).should eq((i + 200).to_u8) }
      ensure
        tmp.delete
      end
    end

    it "preserves border color" do
      cpu1, _, mem1 = make_48k
      cpu1.sp = 0xFFF0_u16

      tmp = File.tempfile("sna_test", ".sna") { |_| }
      begin
        Spectrum::Snapshot::SnaFile.save(tmp.path, cpu1, mem1, 5_u8)
        cpu2, _, mem2 = make_48k
        border = Spectrum::Snapshot::SnaFile.load(tmp.path, cpu2, mem2)

        border.should eq(5_u8)
      ensure
        tmp.delete
      end
    end

    it "produces a 49179-byte file" do
      cpu1, _, mem1 = make_48k
      cpu1.sp = 0xFFF0_u16

      tmp = File.tempfile("sna_test", ".sna") { |_| }
      begin
        Spectrum::Snapshot::SnaFile.save(tmp.path, cpu1, mem1, 0_u8)
        File.size(tmp.path).should eq(Spectrum::Snapshot::SnaFile::SNA_48K_SIZE)
      ensure
        tmp.delete
      end
    end
  end

  describe "real snapshot" do
    it "loads the flower fixture without errors" do
      cpu, _, mem = make_48k
      Spectrum::Snapshot::SnaFile.load("assets/tests/flower/flower.sna", cpu, mem)

      cpu.pc.should_not eq(0x0000_u16)
      cpu.sp.should_not eq(0xFFFF_u16)
    end
  end

  describe "128K round-trip" do
    it "preserves CPU registers, RAM in mapped pages, paging, and PC" do
      cpu1, _, mem1, _ = make_128k
      cpu1.pc = 0xABCD_u16
      cpu1.sp = 0x7000_u16
      cpu1.af = 0x1122_u16
      cpu1.bc = 0x3344_u16
      cpu1.de = 0x5566_u16
      cpu1.hl = 0x7788_u16
      cpu1.ix = 0x99AA_u16
      cpu1.iy = 0xBBCC_u16
      cpu1.i = 0xEE_u8
      cpu1.r = 0xFF_u8
      cpu1.iff1 = true
      cpu1.iff2 = true
      cpu1.im = 2_u8

      # Page in RAM page 3 at 0xC000 and write a distinctive byte.
      mem1.write_port_7ffd(0x03_u8)
      mem1.write_page(5_u8, 0x0123_u16, 0x55_u8) # at 0x4000 + 0x0123
      mem1.write_page(2_u8, 0x0456_u16, 0x66_u8) # at 0x8000 + 0x0456
      mem1.write_page(3_u8, 0x0789_u16, 0x77_u8) # at 0xC000 + 0x0789
      # Also test a non-resident page is preserved.
      mem1.write_page(7_u8, 0x0ABC_u16, 0x88_u8)

      tmp = File.tempfile("sna_128k", ".sna") { |_| }
      begin
        Spectrum::Snapshot::SnaFile.save_128k(tmp.path, cpu1, mem1, 0_u8)
        File.size(tmp.path).should eq(Spectrum::Snapshot::SnaFile::SNA_128K_SIZE_5)

        cpu2, _, mem2, _ = make_128k
        Spectrum::Snapshot::SnaFile.load_128k(tmp.path, cpu2, mem2)

        cpu2.pc.should eq(0xABCD_u16)
        cpu2.sp.should eq(0x7000_u16)
        cpu2.af.should eq(0x1122_u16)
        cpu2.bc.should eq(0x3344_u16)
        cpu2.de.should eq(0x5566_u16)
        cpu2.hl.should eq(0x7788_u16)
        cpu2.ix.should eq(0x99AA_u16)
        cpu2.iy.should eq(0xBBCC_u16)
        cpu2.i.should eq(0xEE_u8)
        cpu2.r.should eq(0xFF_u8)
        cpu2.im.should eq(2_u8)

        mem2.port_7ffd.should eq(0x03_u8)
        mem2.read_page(5_u8, 0x0123_u16).should eq(0x55_u8)
        mem2.read_page(2_u8, 0x0456_u16).should eq(0x66_u8)
        mem2.read_page(3_u8, 0x0789_u16).should eq(0x77_u8)
        mem2.read_page(7_u8, 0x0ABC_u16).should eq(0x88_u8)
      ensure
        tmp.delete
      end
    end

    it "preserves border color" do
      cpu1, _, mem1, _ = make_128k
      cpu1.sp = 0x7000_u16

      tmp = File.tempfile("sna_128k", ".sna") { |_| }
      begin
        Spectrum::Snapshot::SnaFile.save_128k(tmp.path, cpu1, mem1, 4_u8)
        cpu2, _, mem2, _ = make_128k
        border = Spectrum::Snapshot::SnaFile.load_128k(tmp.path, cpu2, mem2)
        border.should eq(4_u8)
      ensure
        tmp.delete
      end
    end

    it "round-trips when the page mapped at 0xC000 is 5 (aliased)" do
      cpu1, _, mem1, _ = make_128k
      cpu1.sp = 0x7000_u16
      mem1.write_port_7ffd(0x05_u8) # page 5 at 0xC000 - aliases the dump
      mem1.write_page(5_u8, 0x0010_u16, 0xAA_u8)
      mem1.write_page(7_u8, 0x0020_u16, 0xBB_u8)

      tmp = File.tempfile("sna_128k", ".sna") { |_| }
      begin
        Spectrum::Snapshot::SnaFile.save_128k(tmp.path, cpu1, mem1, 0_u8)
        cpu2, _, mem2, _ = make_128k
        Spectrum::Snapshot::SnaFile.load_128k(tmp.path, cpu2, mem2)
        mem2.port_7ffd.should eq(0x05_u8)
        mem2.read_page(5_u8, 0x0010_u16).should eq(0xAA_u8)
        mem2.read_page(7_u8, 0x0020_u16).should eq(0xBB_u8)
      ensure
        tmp.delete
      end
    end

    it "rejects files with the wrong size" do
      tmp = File.tempfile("sna_bad", ".sna") { |_| }
      begin
        File.write(tmp.path, Bytes.new(100_000, 0_u8))
        cpu, _, mem, _ = make_128k
        expect_raises(ArgumentError, /128K SNA/) do
          Spectrum::Snapshot::SnaFile.load_128k(tmp.path, cpu, mem)
        end
      ensure
        tmp.delete
      end
    end
  end

  describe "Pentagon 128K SNA" do
    it "preserves the TR-DOS overlay flag" do
      cpu1, _, mem1 = make_pentagon
      cpu1.sp = 0x7000_u16
      mem1.restore_trdos_state(true)
      mem1.trdos_active?.should be_true

      tmp = File.tempfile("sna_pentagon", ".sna") { |_| }
      begin
        Spectrum::Snapshot::SnaFile.save_128k(tmp.path, cpu1, mem1, 0_u8)

        cpu2, _, mem2 = make_pentagon
        mem2.trdos_active?.should be_false
        Spectrum::Snapshot::SnaFile.load_128k(tmp.path, cpu2, mem2)
        mem2.trdos_active?.should be_true
      ensure
        tmp.delete
      end
    end
  end

  describe "48K stack pointer" do
    it "refuses to save when there is no RAM below SP to stack the PC" do
      cpu, _, mem = make_48k
      cpu.sp = 0x4001_u16
      tmp = File.tempfile("sna_sp", ".sna") { |_| }
      begin
        expect_raises(ArgumentError, /too low/) do
          Spectrum::Snapshot::SnaFile.save(tmp.path, cpu, mem, 0_u8)
        end
      ensure
        tmp.delete
      end
    end

    it "refuses to load a stack pointer in ROM or at 0xFFFF" do
      cpu, _, mem = make_48k
      cpu.sp = 0x8000_u16
      tmp = File.tempfile("sna_sp", ".sna") { |_| }
      begin
        Spectrum::Snapshot::SnaFile.save(tmp.path, cpu, mem, 0_u8)
        bytes = File.read(tmp.path).to_slice.dup
        {0x3FFF_u16, 0xFFFF_u16}.each do |bad_sp|
          bytes[23] = (bad_sp & 0xFF).to_u8
          bytes[24] = (bad_sp >> 8).to_u8
          File.write(tmp.path, bytes)
          cpu2, _, mem2 = make_48k
          expect_raises(ArgumentError, /stack pointer/) do
            Spectrum::Snapshot::SnaFile.load(tmp.path, cpu2, mem2)
          end
        end
      ensure
        tmp.delete
      end
    end

    it "masks the interrupt mode and the border colour" do
      cpu, _, mem = make_48k
      cpu.sp = 0x8000_u16
      tmp = File.tempfile("sna_mask", ".sna") { |_| }
      begin
        Spectrum::Snapshot::SnaFile.save(tmp.path, cpu, mem, 0_u8)
        bytes = File.read(tmp.path).to_slice.dup
        bytes[25] = 0xFE_u8
        bytes[26] = 0xFD_u8
        File.write(tmp.path, bytes)
        cpu2, _, mem2 = make_48k
        border = Spectrum::Snapshot::SnaFile.load(tmp.path, cpu2, mem2)
        cpu2.im.should eq(2_u8)
        border.should eq(5_u8)
      ensure
        tmp.delete
      end
    end
  end
end
