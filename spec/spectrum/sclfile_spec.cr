require "spec"
require "../../src/spectrum"

# Build a minimal .scl archive in memory with one file. Returns the
# temp-file path and the file's data slice so tests can verify round-trip.
private def make_scl(filename : String, type : Char, data : Bytes) : String
  sector_count = ((data.size + 255) // 256).to_u8
  padded = Bytes.new(sector_count.to_i32 * 256, 0_u8)
  data.copy_to(padded)

  io = IO::Memory.new
  io.write("SINCLAIR".to_slice)
  io.write_byte(1_u8) # file count
  # 8-byte name, padded with spaces.
  name_bytes = filename.ljust(8)[0, 8].to_slice
  io.write(name_bytes)
  io.write_byte(type.ord.to_u8)
  io.write_bytes(0_u16, IO::ByteFormat::LittleEndian) # start
  io.write_bytes(data.size.to_u16, IO::ByteFormat::LittleEndian)
  io.write_byte(sector_count)
  io.write(padded)

  path = File.tempname("test", ".scl")
  File.write(path, io.to_slice)
  path
end

describe Spectrum::Disk::Beta::SclFile do
  it "rejects files without the SINCLAIR signature" do
    path = File.tempname("bad", ".scl")
    File.write(path, "NOTASCLFI".to_slice)
    begin
      expect_raises(ArgumentError, /SINCLAIR signature/) do
        Spectrum::Disk::Beta::SclFile.load(path)
      end
    ensure
      File.delete(path)
    end
  end

  it "converts a single-file archive into a mountable .trd image" do
    payload = Bytes.new(300, 0_u8)
    payload[0] = 'H'.ord.to_u8
    payload[1] = 'I'.ord.to_u8
    path = make_scl("HELLO   ", 'C', payload)
    begin
      disk = Spectrum::Disk::Beta::SclFile.load(path)
      disk.image.size.should eq(Spectrum::Disk::Beta::BetaDisk::IMAGE_SIZE)

      # Catalog entry 0 starts at image[0..15].
      String.new(disk.image[0, 8]).should eq("HELLO   ")
      disk.image[8].should eq('C'.ord) # type
      disk.image[13].should eq(2)      # sector count (300B → 2 sectors)
      disk.image[14].should eq(0)      # starting sector within track (0-based: TR-DOS adds 1)
      disk.image[15].should eq(1)      # starting logical track

      # Data sits at offset 0x1000 (track 1, sector 0 in catalog = WD1793 sector 1).
      disk.image[0x1000].should eq('H'.ord)
      disk.image[0x1001].should eq('I'.ord)

      # Disk descriptor: fields start at byte 225 of sector 9 (image offset 0x8E1).
      disk.image[0x8E1].should eq(2)    # byte 225: next free sector (0-based, after 2 sectors)
      disk.image[0x8E2].should eq(1)    # byte 226: next free track
      disk.image[0x8E4].should eq(1)    # byte 228: file count
      disk.image[0x8E7].should eq(0x10) # byte 231: TR-DOS signature
    ensure
      File.delete(path)
    end
  end

  it "rejects archives whose file count exceeds 128" do
    path = File.tempname("toomany", ".scl")
    File.write(path, ("SINCLAIR".to_slice + Bytes[200_u8]))
    begin
      expect_raises(ArgumentError, /outside 1..128/) do
        Spectrum::Disk::Beta::SclFile.load(path)
      end
    ensure
      File.delete(path)
    end
  end

  it "rejects archives with no files" do
    path = File.tempname("nofiles", ".scl")
    File.write(path, ("SINCLAIR".to_slice + Bytes[0_u8]))
    begin
      expect_raises(ArgumentError, /outside 1..128/) do
        Spectrum::Disk::Beta::SclFile.load(path)
      end
    ensure
      File.delete(path)
    end
  end

  it "loads an archive whose data section is truncated, leaving the rest zero" do
    # Header says 1 file of 4 sectors (1024 bytes) but only ship 100 bytes.
    io = IO::Memory.new
    io.write("SINCLAIR".to_slice)
    io.write_byte(1_u8)
    io.write("TRUNC   ".to_slice)
    io.write_byte('C'.ord.to_u8)
    io.write_bytes(0_u16, IO::ByteFormat::LittleEndian)
    io.write_bytes(1024_u16, IO::ByteFormat::LittleEndian)
    io.write_byte(4_u8)
    io.write(Bytes.new(100, 0x77_u8))

    path = File.tempname("trunc", ".scl")
    File.write(path, io.to_slice)
    begin
      disk = Spectrum::Disk::Beta::SclFile.load(path)
      disk.image[0x1000 + 99].should eq(0x77_u8)
      disk.image[0x1000 + 100].should eq(0_u8)
      disk.image[0x8E4].should eq(1_u8) # the catalog still lists the file
    ensure
      File.delete(path)
    end
  end

  it "rejects an archive whose file headers are truncated" do
    path = File.tempname("shorthdr", ".scl")
    File.write(path, "SINCLAIR".to_slice + Bytes[2_u8] + Bytes.new(20, 0_u8))
    begin
      expect_raises(ArgumentError, /headers are truncated/) do
        Spectrum::Disk::Beta::SclFile.load(path)
      end
    ensure
      File.delete(path)
    end
  end
end
