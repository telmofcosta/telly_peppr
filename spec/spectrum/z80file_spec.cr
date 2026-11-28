require "spec"
require "../../src/spectrum"

# Helper: creates a CPU + ULA backed by a zeroed ROM.
private def make_spectrum : {Z80::CPU, Spectrum::ULA::ULA48K, Spectrum::Memory::Memory48K}
  rom = Bytes.new(0x4000, 0_u8)
  memory = Spectrum::Memory::Memory48K.new(rom)
  ula = Spectrum::ULA::ULA48K.new(memory)
  cpu = Z80::CPU.new(memory: memory, io: ula)
  {cpu, ula, memory}
end

# Helper: saves a machine of the given 128K-class model and returns the file bytes.
private def saved_128k_class_bytes(model : String) : Bytes
  rom = Bytes.new(0x4000, 0_u8)
  mem = if model == "+2A" || model == "+3"
          Spectrum::Memory::MemoryPlus3.new(rom, rom, rom, rom)
        else
          Spectrum::Memory::Memory128K.new(rom, rom)
        end
  ula = Spectrum::ULA::ULA128K.new(mem)
  cpu = Z80::CPU.new(memory: mem, io: ula)
  tmp = File.tempfile("z80_hw", ".z80") { |_| }
  begin
    Spectrum::Snapshot::Z80File.save(tmp.path, cpu, 0_u8, model, memory128k: mem, ay: ula.ay)
    File.read(tmp.path).to_slice
  ensure
    tmp.delete
  end
end

# Helper: writes a little-endian 16-bit value into a buffer.
private def write16(buf : Bytes, offset : Int32, value : UInt16) : Nil
  buf[offset] = (value & 0xFF).to_u8
  buf[offset + 1] = (value >> 8).to_u8
end

# Helper: builds a v1 snapshot (30-byte header + memory) and writes it to a temp file.
# Yields the 30-byte header for customization. Memory data is appended after.
private def with_v1_snapshot(memory_data : Bytes, &) : Nil
  header = Bytes.new(30, 0_u8)
  write16(header, 6, 0x0001_u16) # PC != 0 → v1
  yield header
  tmp = File.tempfile("test", ".z80") { |file| file.write(header); file.write(memory_data) }
  begin
    yield tmp.path, header
  ensure
    tmp.delete
  end
end

# Helper: builds a v2/v3 snapshot with an extended header and paged blocks.
# Returns a temp file path. Caller must delete.
private def make_v23_file(ext_len : UInt16, hw_mode : UInt8, pc : UInt16,
                          blocks : IO::Memory, header : Bytes? = nil) : File
  hdr = header || Bytes.new(30, 0_u8)
  write16(hdr, 6, 0x0000_u16) # PC=0 → v2/v3

  ext = Bytes.new(2 + ext_len, 0_u8)
  write16(ext, 0, ext_len)
  write16(ext, 2, pc)
  ext[4] = hw_mode

  File.tempfile("test", ".z80") do |file|
    file.write(hdr)
    file.write(ext)
    file.write(blocks.to_slice)
  end
end

# Helper: creates an uncompressed v2/v3 page block.
private def uncompressed_block(page : UInt8, fill : UInt8) : Bytes
  buf = IO::Memory.new
  buf.write_byte(0xFF_u8) # length = 0xFFFF (uncompressed)
  buf.write_byte(0xFF_u8)
  buf.write_byte(page)
  buf.write(Bytes.new(0x4000, fill))
  buf.to_slice
end

# Helper: creates a compressed v2/v3 page block.
private def compressed_block(page : UInt8, compressed_data : Bytes) : Bytes
  buf = IO::Memory.new
  write_buf = Bytes.new(2, 0_u8)
  write16(write_buf, 0, compressed_data.size.to_u16)
  buf.write(write_buf)
  buf.write_byte(page)
  buf.write(compressed_data)
  buf.to_slice
end

describe Spectrum::Snapshot::Z80File do
  # -------------------------------------------------------------------Version detection & header
  # parsing -------------------------------------------------------------------

  describe "version detection" do
    it "detects v1 when PC at offset 6-7 is non-zero" do
      cpu, ula, _ = make_spectrum
      raw = Bytes.new(30 + 0xC000, 0_u8)
      write16(raw, 6, 0x1234_u16)
      raw[12] = 0x00_u8

      tmp = File.tempfile("test", ".z80", &.write(raw))
      begin
        Spectrum::Snapshot::Z80File.load(tmp.path, cpu, ula)
        cpu.pc.should eq(0x1234_u16)
      ensure
        tmp.delete
      end
    end

    it "detects v2 when ext header length is 23" do
      cpu, ula, _ = make_spectrum
      blocks = IO::Memory.new
      tmp = make_v23_file(23_u16, 0_u8, 0xABCD_u16, blocks)
      begin
        Spectrum::Snapshot::Z80File.load(tmp.path, cpu, ula)
        cpu.pc.should eq(0xABCD_u16)
      ensure
        tmp.delete
      end
    end

    it "detects v3 when ext header length is 54" do
      cpu, ula, _ = make_spectrum
      blocks = IO::Memory.new
      tmp = make_v23_file(54_u16, 0_u8, 0x9999_u16, blocks)
      begin
        Spectrum::Snapshot::Z80File.load(tmp.path, cpu, ula)
        cpu.pc.should eq(0x9999_u16)
      ensure
        tmp.delete
      end
    end

    it "detects v3 when ext header length is 55" do
      cpu, ula, _ = make_spectrum
      blocks = IO::Memory.new
      tmp = make_v23_file(55_u16, 0_u8, 0x8888_u16, blocks)
      begin
        Spectrum::Snapshot::Z80File.load(tmp.path, cpu, ula)
        cpu.pc.should eq(0x8888_u16)
      ensure
        tmp.delete
      end
    end
  end

  # -------------------------------------------------------------------Register loading
  # -------------------------------------------------------------------

  describe "register loading" do
    it "loads all main and shadow registers" do
      cpu, ula, _ = make_spectrum
      raw = Bytes.new(30 + 0xC000, 0_u8)
      raw[0] = 0x12_u8             # A
      raw[1] = 0x34_u8             # F
      write16(raw, 2, 0xBCBC_u16)  # BC
      write16(raw, 4, 0x1234_u16)  # HL
      write16(raw, 6, 0x5678_u16)  # PC
      write16(raw, 8, 0xFFF0_u16)  # SP
      raw[10] = 0x3F_u8            # I
      raw[11] = 0x42_u8            # R (low 7 bits)
      raw[12] = 0x01_u8            # bit0=1 (R bit7), border=0, uncompressed
      write16(raw, 13, 0xDEDE_u16) # DE
      write16(raw, 15, 0x1111_u16) # BC'
      write16(raw, 17, 0x2222_u16) # DE'
      write16(raw, 19, 0x3333_u16) # HL'
      raw[21] = 0xAA_u8            # A'
      raw[22] = 0xBB_u8            # F'
      write16(raw, 23, 0x4444_u16) # IY
      write16(raw, 25, 0x5555_u16) # IX
      raw[27] = 1_u8               # IFF1 = enabled
      raw[28] = 1_u8               # IFF2 = enabled
      raw[29] = 0x01_u8            # IM 1

      tmp = File.tempfile("test", ".z80", &.write(raw))
      begin
        Spectrum::Snapshot::Z80File.load(tmp.path, cpu, ula)
        cpu.a.should eq(0x12_u8)
        cpu.f.should eq(0x34_u8)
        cpu.bc.should eq(0xBCBC_u16)
        cpu.hl.should eq(0x1234_u16)
        cpu.pc.should eq(0x5678_u16)
        cpu.sp.should eq(0xFFF0_u16)
        cpu.i.should eq(0x3F_u8)
        cpu.r.should eq(0xC2_u8) # low 7 = 0x42, bit 7 = 1
        cpu.de.should eq(0xDEDE_u16)
        cpu.ix.should eq(0x5555_u16)
        cpu.iy.should eq(0x4444_u16)
        cpu.iff1?.should be_true
        cpu.iff2?.should be_true
        cpu.im.should eq(1_u8)
        cpu.a_shadow.should eq(0xAA_u8)
        cpu.f_shadow.should eq(0xBB_u8)
        cpu.b_shadow.should eq(0x11_u8)
        cpu.c_shadow.should eq(0x11_u8)
        cpu.d_shadow.should eq(0x22_u8)
        cpu.e_shadow.should eq(0x22_u8)
        cpu.h_shadow.should eq(0x33_u8)
        cpu.l_shadow.should eq(0x33_u8)
      ensure
        tmp.delete
      end
    end

    it "sets R bit 7 to 0 when byte12 bit 0 is clear" do
      cpu, ula, _ = make_spectrum
      raw = Bytes.new(30 + 0xC000, 0_u8)
      write16(raw, 6, 0x0001_u16)
      raw[11] = 0xFF_u8 # R low 7 bits = 0x7F
      raw[12] = 0x00_u8 # bit 0 = 0 → R bit 7 = 0

      tmp = File.tempfile("test", ".z80", &.write(raw))
      begin
        Spectrum::Snapshot::Z80File.load(tmp.path, cpu, ula)
        cpu.r.should eq(0x7F_u8) # bit 7 clear
      ensure
        tmp.delete
      end
    end

    it "sets IFF1/IFF2 to false when bytes 27-28 are zero" do
      cpu, ula, _ = make_spectrum
      raw = Bytes.new(30 + 0xC000, 0_u8)
      write16(raw, 6, 0x0001_u16)
      raw[27] = 0_u8
      raw[28] = 0_u8

      tmp = File.tempfile("test", ".z80", &.write(raw))
      begin
        Spectrum::Snapshot::Z80File.load(tmp.path, cpu, ula)
        cpu.iff1?.should be_false
        cpu.iff2?.should be_false
      ensure
        tmp.delete
      end
    end

    it "reads IM 0 and IM 2 from byte 29 bits 0-1" do
      cpu, ula, _ = make_spectrum

      # IM 0
      raw = Bytes.new(30 + 0xC000, 0_u8)
      write16(raw, 6, 0x0001_u16)
      raw[29] = 0x00_u8
      tmp = File.tempfile("test", ".z80", &.write(raw))
      begin
        Spectrum::Snapshot::Z80File.load(tmp.path, cpu, ula)
        cpu.im.should eq(0_u8)
      ensure
        tmp.delete
      end

      # IM 2
      raw[29] = 0x02_u8
      tmp = File.tempfile("test", ".z80", &.write(raw))
      begin
        Spectrum::Snapshot::Z80File.load(tmp.path, cpu, ula)
        cpu.im.should eq(2_u8)
      ensure
        tmp.delete
      end
    end

    it "masks IM to bits 0-1 only (ignores upper bits)" do
      cpu, ula, _ = make_spectrum
      raw = Bytes.new(30 + 0xC000, 0_u8)
      write16(raw, 6, 0x0001_u16)
      raw[29] = 0xFD_u8 # bits 0-1 = 01 → IM 1, upper bits are flags

      tmp = File.tempfile("test", ".z80", &.write(raw))
      begin
        Spectrum::Snapshot::Z80File.load(tmp.path, cpu, ula)
        cpu.im.should eq(1_u8)
      ensure
        tmp.delete
      end
    end
  end

  # -------------------------------------------------------------------Byte 12 special cases
  # -------------------------------------------------------------------

  describe "byte 12 handling" do
    it "reads byte 12 = 255 as it stands: R bit 7, border 7 and compressed" do
      cpu, ula, _ = make_spectrum
      raw = Bytes.new(30 + 0xC000, 0_u8)
      write16(raw, 6, 0x0001_u16)
      raw[11] = 0x00_u8 # R low 7 = 0
      raw[12] = 0xFF_u8 # bit0=1 (R bit7), border=7, compressed

      tmp = File.tempfile("test", ".z80", &.write(raw))
      begin
        Spectrum::Snapshot::Z80File.load(tmp.path, cpu, ula)
        cpu.r.should eq(0x80_u8)         # bit 7 set (from bit 0)
        ula.border_color.should eq(7_u8) # bits 1-3
      ensure
        tmp.delete
      end
    end

    it "extracts border color from byte 12 bits 1-3" do
      cpu, ula, _ = make_spectrum
      raw = Bytes.new(30 + 0xC000, 0_u8)
      write16(raw, 6, 0x0001_u16)
      raw[12] = 0x0E_u8 # bits 1-3 = 111 → border = 7

      tmp = File.tempfile("test", ".z80", &.write(raw))
      begin
        Spectrum::Snapshot::Z80File.load(tmp.path, cpu, ula)
        ula.border_color.should eq(7_u8)
      ensure
        tmp.delete
      end
    end
  end

  # -------------------------------------------------------------------v1 memory loading
  # -------------------------------------------------------------------

  describe "v1 uncompressed memory" do
    it "loads 48KB into 0x4000-0xFFFF" do
      cpu, ula, mem = make_spectrum
      raw = Bytes.new(30 + 0xC000, 0_u8)
      write16(raw, 6, 0x0001_u16)
      raw[12] = 0x00_u8
      raw[30] = 0xAB_u8              # → 0x4000
      raw[30 + 0xC000 - 1] = 0xCD_u8 # → 0xFFFF

      tmp = File.tempfile("test", ".z80", &.write(raw))
      begin
        Spectrum::Snapshot::Z80File.load(tmp.path, cpu, ula)
        mem.read(0x4000_u16).should eq(0xAB_u8)
        mem.read(0xFFFF_u16).should eq(0xCD_u8)
      ensure
        tmp.delete
      end
    end
  end

  describe "v1 compressed memory" do
    it "decompresses ED ED repeat sequences" do
      cpu, ula, mem = make_spectrum
      header = Bytes.new(30, 0_u8)
      write16(header, 6, 0x0001_u16)
      header[12] = 0x20_u8 # compressed

      compressed = Bytes[
        0xED, 0xED, 5, 0xAA,    # repeat 0xAA five times
        0x42,                   # literal byte
        0x00, 0xED, 0xED, 0x00, # end marker
      ]

      tmp = File.tempfile("test", ".z80") { |file| file.write(header); file.write(compressed) }
      begin
        Spectrum::Snapshot::Z80File.load(tmp.path, cpu, ula)
        5.times { |i| mem.read((0x4000 + i).to_u16).should eq(0xAA_u8) }
        mem.read(0x4005_u16).should eq(0x42_u8)
      ensure
        tmp.delete
      end
    end

    it "handles literal ED followed by non-ED byte" do
      cpu, ula, mem = make_spectrum
      header = Bytes.new(30, 0_u8)
      write16(header, 6, 0x0001_u16)
      header[12] = 0x20_u8

      compressed = Bytes[
        0xED, 0x00,             # literal: ED then 00
        0x00, 0xED, 0xED, 0x00, # end marker
      ]

      tmp = File.tempfile("test", ".z80") { |file| file.write(header); file.write(compressed) }
      begin
        Spectrum::Snapshot::Z80File.load(tmp.path, cpu, ula)
        mem.read(0x4000_u16).should eq(0xED_u8)
        mem.read(0x4001_u16).should eq(0x00_u8)
      ensure
        tmp.delete
      end
    end

    it "handles mixed literals and repeat sequences" do
      cpu, ula, mem = make_spectrum
      header = Bytes.new(30, 0_u8)
      write16(header, 6, 0x0001_u16)
      header[12] = 0x20_u8

      compressed = Bytes[
        0x41,                   # literal 'A'
        0x42,                   # literal 'B'
        0xED, 0xED, 3, 0xCC,    # repeat 0xCC three times
        0x43,                   # literal 'C'
        0xED, 0x44,             # literal ED then 0x44
        0x00, 0xED, 0xED, 0x00, # end marker
      ]

      tmp = File.tempfile("test", ".z80") { |file| file.write(header); file.write(compressed) }
      begin
        Spectrum::Snapshot::Z80File.load(tmp.path, cpu, ula)
        mem.read(0x4000_u16).should eq(0x41_u8) # A
        mem.read(0x4001_u16).should eq(0x42_u8) # B
        mem.read(0x4002_u16).should eq(0xCC_u8) # repeat
        mem.read(0x4003_u16).should eq(0xCC_u8)
        mem.read(0x4004_u16).should eq(0xCC_u8)
        mem.read(0x4005_u16).should eq(0x43_u8) # C
        mem.read(0x4006_u16).should eq(0xED_u8) # literal ED
        mem.read(0x4007_u16).should eq(0x44_u8) # literal 0x44
        mem.read(0x4008_u16).should eq(0x00_u8) # nothing written past this
      ensure
        tmp.delete
      end
    end

    it "stops at end marker (00 ED ED 00)" do
      cpu, ula, mem = make_spectrum
      header = Bytes.new(30, 0_u8)
      write16(header, 6, 0x0001_u16)
      header[12] = 0x20_u8

      compressed = Bytes[
        0xED, 0xED, 2, 0xFF,    # repeat 0xFF twice
        0x00, 0xED, 0xED, 0x00, # end marker
        0xBB,                   # should NOT be written
      ]

      tmp = File.tempfile("test", ".z80") { |file| file.write(header); file.write(compressed) }
      begin
        Spectrum::Snapshot::Z80File.load(tmp.path, cpu, ula)
        mem.read(0x4000_u16).should eq(0xFF_u8)
        mem.read(0x4001_u16).should eq(0xFF_u8)
        mem.read(0x4002_u16).should eq(0x00_u8) # not 0xBB
      ensure
        tmp.delete
      end
    end
  end

  # -------------------------------------------------------------------v2/v3 paged memory blocks
  # -------------------------------------------------------------------

  describe "v2/v3 paged blocks" do
    it "maps page 8→0x4000, page 4→0x8000, page 5→0xC000" do
      cpu, ula, mem = make_spectrum
      blocks = IO::Memory.new
      blocks.write(uncompressed_block(8_u8, 0x11_u8))
      blocks.write(uncompressed_block(4_u8, 0x22_u8))
      blocks.write(uncompressed_block(5_u8, 0x33_u8))

      tmp = make_v23_file(23_u16, 0_u8, 0x1234_u16, blocks)
      begin
        Spectrum::Snapshot::Z80File.load(tmp.path, cpu, ula)
        mem.read(0x4000_u16).should eq(0x11_u8)
        mem.read(0x7FFF_u16).should eq(0x11_u8)
        mem.read(0x8000_u16).should eq(0x22_u8)
        mem.read(0xBFFF_u16).should eq(0x22_u8)
        mem.read(0xC000_u16).should eq(0x33_u8)
        mem.read(0xFFFF_u16).should eq(0x33_u8)
      ensure
        tmp.delete
      end
    end

    it "decompresses paged blocks" do
      cpu, ula, mem = make_spectrum
      blocks = IO::Memory.new
      blocks.write(compressed_block(8_u8, Bytes[0xED, 0xED, 10, 0xFF]))

      tmp = make_v23_file(23_u16, 0_u8, 0x0100_u16, blocks)
      begin
        Spectrum::Snapshot::Z80File.load(tmp.path, cpu, ula)
        10.times { |i| mem.read((0x4000 + i).to_u16).should eq(0xFF_u8) }
        mem.read(0x400A_u16).should eq(0x00_u8)
      ensure
        tmp.delete
      end
    end

    it "handles ED literal inside a compressed paged block" do
      cpu, ula, mem = make_spectrum
      blocks = IO::Memory.new
      blocks.write(compressed_block(8_u8, Bytes[0xED, 0x40, 0xAA]))

      tmp = make_v23_file(23_u16, 0_u8, 0x0100_u16, blocks)
      begin
        Spectrum::Snapshot::Z80File.load(tmp.path, cpu, ula)
        mem.read(0x4000_u16).should eq(0xED_u8)
        mem.read(0x4001_u16).should eq(0x40_u8)
        mem.read(0x4002_u16).should eq(0xAA_u8)
      ensure
        tmp.delete
      end
    end

    it "skips unknown page numbers" do
      cpu, ula, mem = make_spectrum
      blocks = IO::Memory.new
      blocks.write(uncompressed_block(0_u8, 0xEE_u8)) # ROM - skipped
      blocks.write(uncompressed_block(8_u8, 0x77_u8)) # page 8 → 0x4000

      tmp = make_v23_file(23_u16, 0_u8, 0x0100_u16, blocks)
      begin
        Spectrum::Snapshot::Z80File.load(tmp.path, cpu, ula)
        mem.read(0x4000_u16).should eq(0x77_u8)
        mem.read(0x0000_u16).should eq(0x00_u8) # ROM untouched
      ensure
        tmp.delete
      end
    end

    it "skips compressed unknown pages without corrupting position" do
      cpu, ula, mem = make_spectrum
      blocks = IO::Memory.new
      # Compressed ROM page (page 0) - must be skipped by length, not decompressed.
      blocks.write(compressed_block(0_u8, Bytes[0xED, 0xED, 100, 0xDD]))
      # Real page after it.
      blocks.write(uncompressed_block(8_u8, 0x55_u8))

      tmp = make_v23_file(23_u16, 0_u8, 0x0100_u16, blocks)
      begin
        Spectrum::Snapshot::Z80File.load(tmp.path, cpu, ula)
        mem.read(0x4000_u16).should eq(0x55_u8) # page 8 loaded correctly
      ensure
        tmp.delete
      end
    end
  end

  # -------------------------------------------------------------------Hardware mode validation
  # -------------------------------------------------------------------

  describe "hardware mode validation" do
    it "accepts v2 hw_mode 0 (48K)" do
      cpu, ula, _ = make_spectrum
      tmp = make_v23_file(23_u16, 0_u8, 0x0100_u16, IO::Memory.new)
      begin
        Spectrum::Snapshot::Z80File.load(tmp.path, cpu, ula) # should not raise
      ensure
        tmp.delete
      end
    end

    it "accepts v2 hw_mode 1 (48K + IF1)" do
      cpu, ula, _ = make_spectrum
      tmp = make_v23_file(23_u16, 1_u8, 0x0100_u16, IO::Memory.new)
      begin
        Spectrum::Snapshot::Z80File.load(tmp.path, cpu, ula)
      ensure
        tmp.delete
      end
    end

    it "rejects v2 hw_mode 3 (128K)" do
      cpu, ula, _ = make_spectrum
      tmp = make_v23_file(23_u16, 3_u8, 0x0100_u16, IO::Memory.new)
      begin
        expect_raises(ArgumentError, /128K/) do
          Spectrum::Snapshot::Z80File.load(tmp.path, cpu, ula)
        end
      ensure
        tmp.delete
      end
    end

    it "accepts v3 hw_mode 3 (48K + MGT)" do
      cpu, ula, _ = make_spectrum
      tmp = make_v23_file(54_u16, 3_u8, 0x0100_u16, IO::Memory.new)
      begin
        Spectrum::Snapshot::Z80File.load(tmp.path, cpu, ula) # should not raise
      ensure
        tmp.delete
      end
    end

    it "rejects v3 hw_mode 4 (128K)" do
      cpu, ula, _ = make_spectrum
      tmp = make_v23_file(54_u16, 4_u8, 0x0100_u16, IO::Memory.new)
      begin
        expect_raises(ArgumentError, /128K/) do
          Spectrum::Snapshot::Z80File.load(tmp.path, cpu, ula)
        end
      ensure
        tmp.delete
      end
    end

    it "rejects v3 hw_mode 7 (Spectrum +3) when no MemoryPlus3 is provided" do
      # +3-class snapshots need a +2A/+3 emulator (MemoryPlus3). Loading one without that backing
      # memory is an error directing the user to the correct --machine flag.
      cpu, ula, _ = make_spectrum
      tmp = make_v23_file(54_u16, 7_u8, 0x0100_u16, IO::Memory.new)
      begin
        expect_raises(ArgumentError, /\+2A/) do
          Spectrum::Snapshot::Z80File.load(tmp.path, cpu, ula)
        end
      ensure
        tmp.delete
      end
    end
  end

  # -------------------------------------------------------------------Error handling
  # -------------------------------------------------------------------

  describe "error handling" do
    it "raises on file smaller than 30 bytes" do
      tmp = File.tempfile("test", ".z80") { |file| file.write(Bytes.new(10, 0_u8)) }
      begin
        cpu, ula, _ = make_spectrum
        expect_raises(ArgumentError, /too small/) do
          Spectrum::Snapshot::Z80File.load(tmp.path, cpu, ula)
        end
      ensure
        tmp.delete
      end
    end

    it "raises on v2/v3 file too small for extended header" do
      # 30-byte header with PC=0 but no extended header bytes.
      raw = Bytes.new(30, 0_u8)
      write16(raw, 6, 0x0000_u16)
      tmp = File.tempfile("test", ".z80", &.write(raw))
      begin
        cpu, ula, _ = make_spectrum
        expect_raises(ArgumentError, /too small/) do
          Spectrum::Snapshot::Z80File.load(tmp.path, cpu, ula)
        end
      ensure
        tmp.delete
      end
    end
  end

  # -------------------------------------------------------------------
  # Integration: load a real .z80 file
  # -------------------------------------------------------------------

  describe "real snapshot" do
    it "loads the flower fixture without errors" do
      cpu, ula, mem = make_spectrum
      Spectrum::Snapshot::Z80File.load("assets/tests/flower/flower.z80", cpu, ula)

      cpu.pc.should_not eq(0x0000_u16)
      cpu.sp.should_not eq(0xFFFF_u16)

      # RAM should not be all zeros - the snapshot data is loaded.
      all_zero = true
      [0x4000_u16, 0x8000_u16, 0xC000_u16].each do |addr|
        all_zero = false if mem.read(addr) != 0
      end
      all_zero.should be_false
    end
  end

  # -------------------------------------------------------------------
  # Save round-trips for each supported machine
  # -------------------------------------------------------------------

  describe "save round-trips" do
    it "round-trips 128K via save_128k" do
      rom0 = Bytes.new(0x4000, 0_u8)
      rom1 = Bytes.new(0x4000, 0_u8)
      mem1 = Spectrum::Memory::Memory128K.new(rom0, rom1)
      ula1 = Spectrum::ULA::ULA128K.new(mem1)
      cpu1 = Z80::CPU.new(memory: mem1, io: ula1)

      cpu1.pc = 0xABCD_u16
      cpu1.sp = 0x7000_u16
      mem1.write_port_7ffd(0x06_u8)
      mem1.write_page(3_u8, 0x0042_u16, 0x55_u8)

      tmp = File.tempfile("z80_128k", ".z80") { |_| }
      begin
        Spectrum::Snapshot::Z80File.save_128k(tmp.path, cpu1, mem1, ula1.ay, 2_u8)

        mem2 = Spectrum::Memory::Memory128K.new(Bytes.new(0x4000, 0_u8), Bytes.new(0x4000, 0_u8))
        ula2 = Spectrum::ULA::ULA128K.new(mem2)
        cpu2 = Z80::CPU.new(memory: mem2, io: ula2)
        Spectrum::Snapshot::Z80File.load(tmp.path, cpu2, ula2, memory128k: mem2, ay: ula2.ay)

        cpu2.pc.should eq(0xABCD_u16)
        cpu2.sp.should eq(0x7000_u16)
        mem2.port_7ffd.should eq(0x06_u8)
        mem2.read_page(3_u8, 0x0042_u16).should eq(0x55_u8)
      ensure
        tmp.delete
      end
    end

    it "round-trips +3 via save_plus3, preserving port 1FFD" do
      rom0 = Bytes.new(0x4000, 0_u8)
      rom1 = Bytes.new(0x4000, 0_u8)
      rom2 = Bytes.new(0x4000, 0_u8)
      rom3 = Bytes.new(0x4000, 0_u8)
      mem1 = Spectrum::Memory::MemoryPlus3.new(rom0, rom1, rom2, rom3)
      ula1 = Spectrum::ULA::ULAPlus3.new(mem1)
      cpu1 = Z80::CPU.new(memory: mem1, io: ula1)

      cpu1.pc = 0x4321_u16
      mem1.write_port_7ffd(0x02_u8)
      mem1.write_port_1ffd(0x05_u8) # special paging mode
      mem1.write_page(4_u8, 0x0100_u16, 0x99_u8)

      tmp = File.tempfile("z80_plus3", ".z80") { |_| }
      begin
        Spectrum::Snapshot::Z80File.save_plus3(tmp.path, cpu1, mem1, ula1.ay, 1_u8)

        mem2 = Spectrum::Memory::MemoryPlus3.new(rom0, rom1, rom2, rom3)
        ula2 = Spectrum::ULA::ULAPlus3.new(mem2)
        cpu2 = Z80::CPU.new(memory: mem2, io: ula2)
        Spectrum::Snapshot::Z80File.load(tmp.path, cpu2, ula2, memory128k: mem2, ay: ula2.ay)

        cpu2.pc.should eq(0x4321_u16)
        mem2.port_7ffd.should eq(0x02_u8)
        mem2.port_1ffd.should eq(0x05_u8)
        mem2.read_page(4_u8, 0x0100_u16).should eq(0x99_u8)
      ensure
        tmp.delete
      end
    end

    it "round-trips Pentagon via save_pentagon" do
      rom0 = Bytes.new(0x4000, 0_u8)
      rom1 = Bytes.new(0x4000, 0_u8)
      mem1 = Spectrum::Memory::MemoryPentagon.new(rom0, rom1)
      ula1 = Spectrum::ULA::ULAPentagon.new(mem1)
      cpu1 = Z80::CPU.new(memory: mem1, io: ula1)

      cpu1.pc = 0x8800_u16
      mem1.write_port_7ffd(0x04_u8)
      mem1.write_page(6_u8, 0x0200_u16, 0xAB_u8)

      tmp = File.tempfile("z80_pentagon", ".z80") { |_| }
      begin
        Spectrum::Snapshot::Z80File.save_pentagon(tmp.path, cpu1, mem1, ula1.ay, 3_u8)

        mem2 = Spectrum::Memory::MemoryPentagon.new(rom0, rom1)
        ula2 = Spectrum::ULA::ULAPentagon.new(mem2)
        cpu2 = Z80::CPU.new(memory: mem2, io: ula2)
        Spectrum::Snapshot::Z80File.load(tmp.path, cpu2, ula2, memory128k: mem2, ay: ula2.ay)

        cpu2.pc.should eq(0x8800_u16)
        mem2.port_7ffd.should eq(0x04_u8)
        mem2.read_page(6_u8, 0x0200_u16).should eq(0xAB_u8)
      ensure
        tmp.delete
      end
    end

    it "dispatcher Z80File.save picks the right saver per model" do
      rom0 = Bytes.new(0x4000, 0_u8)
      rom1 = Bytes.new(0x4000, 0_u8)
      mem = Spectrum::Memory::Memory128K.new(rom0, rom1)
      ula = Spectrum::ULA::ULA128K.new(mem)
      cpu = Z80::CPU.new(memory: mem, io: ula)
      mem.write_port_7ffd(0x02_u8)

      tmp = File.tempfile("z80_dispatch", ".z80") { |_| }
      begin
        Spectrum::Snapshot::Z80File.save(tmp.path, cpu, 0_u8, "128k",
          memory128k: mem, ay: ula.ay)
        # hw_mode byte lives at offset 34. ext_len at 30-31 should be 54.
        data = File.read(tmp.path).to_slice
        data[34].should eq(4_u8) # 128K hw_mode
        (data[30].to_u16 | (data[31].to_u16 << 8)).should eq(54_u16)
      ensure
        tmp.delete
      end
    end
  end

  # -------------------------------------------------------------------
  # Pentagon load (hw_mode 9)
  # -------------------------------------------------------------------

  describe "Pentagon load" do
    it "loads a Pentagon snapshot into MemoryPentagon" do
      rom0 = Bytes.new(0x4000, 0_u8)
      rom1 = Bytes.new(0x4000, 0_u8)
      mem1 = Spectrum::Memory::MemoryPentagon.new(rom0, rom1)
      ula1 = Spectrum::ULA::ULAPentagon.new(mem1)
      cpu1 = Z80::CPU.new(memory: mem1, io: ula1)

      cpu1.pc = 0x1234_u16
      mem1.write_port_7ffd(0x07_u8)
      mem1.write_page(7_u8, 0x0001_u16, 0xDE_u8)

      tmp = File.tempfile("z80_pent_load", ".z80") { |_| }
      begin
        Spectrum::Snapshot::Z80File.save_pentagon(tmp.path, cpu1, mem1, ula1.ay, 0_u8)

        mem2 = Spectrum::Memory::MemoryPentagon.new(rom0, rom1)
        ula2 = Spectrum::ULA::ULAPentagon.new(mem2)
        cpu2 = Z80::CPU.new(memory: mem2, io: ula2)
        Spectrum::Snapshot::Z80File.load(tmp.path, cpu2, ula2, memory128k: mem2, ay: ula2.ay)

        cpu2.pc.should eq(0x1234_u16)
        mem2.port_7ffd.should eq(0x07_u8)
        mem2.read_page(7_u8, 0x0001_u16).should eq(0xDE_u8)
      ensure
        tmp.delete
      end
    end

    it "raises when hw_mode 9 is loaded without a Pentagon memory" do
      rom0 = Bytes.new(0x4000, 0_u8)
      rom1 = Bytes.new(0x4000, 0_u8)
      mem_pent = Spectrum::Memory::MemoryPentagon.new(rom0, rom1)
      ula_pent = Spectrum::ULA::ULAPentagon.new(mem_pent)
      cpu_pent = Z80::CPU.new(memory: mem_pent, io: ula_pent)

      tmp = File.tempfile("z80_pent_mismatch", ".z80") { |_| }
      begin
        Spectrum::Snapshot::Z80File.save_pentagon(tmp.path, cpu_pent, mem_pent, ula_pent.ay, 0_u8)

        # Try to load as plain 128K (not MemoryPentagon).
        mem128 = Spectrum::Memory::Memory128K.new(rom0, rom1)
        ula128 = Spectrum::ULA::ULA128K.new(mem128)
        cpu = Z80::CPU.new(memory: mem128, io: ula128)
        expect_raises(ArgumentError, /pentagon/) do
          Spectrum::Snapshot::Z80File.load(tmp.path, cpu, ula128, memory128k: mem128, ay: ula128.ay)
        end
      ensure
        tmp.delete
      end
    end
  end

  describe "byte layout" do
    it "keeps the frame lengths equal to the ULA frame lengths" do
      rom = Bytes.new(0x4000, 0_u8)
      Spectrum::ULA::ULA48K.new(Spectrum::Memory::Memory48K.new(rom)).frame_tstates
        .should eq(Spectrum::Snapshot::Z80File::FRAME_TSTATES_48K)
      Spectrum::ULA::ULA128K.new(Spectrum::Memory::Memory128K.new(rom, rom)).frame_tstates
        .should eq(Spectrum::Snapshot::Z80File::FRAME_TSTATES_128K)
      Spectrum::ULA::ULAPentagon.new(Spectrum::Memory::MemoryPentagon.new(rom, rom)).frame_tstates
        .should eq(Spectrum::Snapshot::Z80File::FRAME_TSTATES_PENTAGON)
    end

    it "writes the hardware ids of the 128K, +2, +2A and +3 and no Melodik flag" do
      {"128k" => 4_u8, "+2" => 12_u8, "+2A" => 13_u8, "+3" => 7_u8}.each do |model, hardware_id|
        bytes = saved_128k_class_bytes(model)
        bytes[34].should eq(hardware_id)
        bytes[37].should eq(0_u8)
      end
    end

    it "stores the frame position in bytes 55-57 and restores it" do
      mem = Spectrum::Memory::Memory128K.new(Bytes.new(0x4000, 0_u8), Bytes.new(0x4000, 0_u8))
      ula = Spectrum::ULA::ULA128K.new(mem)
      cpu = Z80::CPU.new(memory: mem, io: ula)
      quarter = Spectrum::Snapshot::Z80File::FRAME_TSTATES_128K // 4
      cpu.tstates = (2 * quarter + 100).to_i64

      tmp = File.tempfile("z80_tstates", ".z80") { |_| }
      begin
        Spectrum::Snapshot::Z80File.save(tmp.path, cpu, 0_u8, "128k", memory128k: mem, ay: ula.ay)
        bytes = File.read(tmp.path).to_slice
        (bytes[55].to_i | (bytes[56].to_i << 8)).should eq(quarter - 100 - 1)
        bytes[57].should eq(1_u8) # quarter 2, numbered from the third

        cpu2 = Z80::CPU.new(memory: mem, io: ula)
        Spectrum::Snapshot::Z80File.load(tmp.path, cpu2, ula, memory128k: mem, ay: ula.ay)
        cpu2.tstates.should eq(2 * quarter + 100)
      ensure
        tmp.delete
      end
    end

    it "restores the AY selected register from byte 38" do
      mem = Spectrum::Memory::Memory128K.new(Bytes.new(0x4000, 0_u8), Bytes.new(0x4000, 0_u8))
      ula = Spectrum::ULA::ULA128K.new(mem)
      cpu = Z80::CPU.new(memory: mem, io: ula)
      ula.ay.select_register(7_u8)

      tmp = File.tempfile("z80_ay", ".z80") { |_| }
      begin
        Spectrum::Snapshot::Z80File.save(tmp.path, cpu, 0_u8, "128k", memory128k: mem, ay: ula.ay)
        ula.ay.select_register(2_u8)
        Spectrum::Snapshot::Z80File.load(tmp.path, cpu, ula, memory128k: mem, ay: ula.ay)
        ula.ay.selected_register.should eq(7_u8)
      ensure
        tmp.delete
      end
    end

    it "decodes a compressed block whose last byte is a lone ED" do
      data = Bytes[0x01, 0xED]
      Spectrum::Snapshot::Z80File.decompress(data, 0, data.size, 2).should eq(Bytes[0x01, 0xED])
    end

    it "rejects an extended header length other than 23, 54 or 55" do
      cpu, ula, _ = make_spectrum
      data = Bytes.new(32 + 40, 0_u8)
      write16(data, 30, 31_u16)
      expect_raises(ArgumentError, /extended header length 31/) do
        Spectrum::Snapshot::Z80File.load_from_bytes(data, cpu, ula)
      end
    end

    it "loads a v2 header that carries a v3 hardware id" do
      Spectrum::Snapshot::Z80File.classify_z80_hw_mode(23_u16, 9_u8).should eq(:machine_pentagon)
      Spectrum::Snapshot::Z80File.classify_z80_hw_mode(23_u16, 8_u8).should eq(:machine_plus3)
    end
  end
end
