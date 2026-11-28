require "spec"
require "../../src/spectrum"

# Two synthetic EDSK fixtures exercise the parser's two trickier corners. `edsk_interleaved.dsk`
# declares 42 cylinders but only 40 are present (sparse track table) and uses a non-sequential
# sector-ID layout (1, 6, 2, 7, 3, 8, 4, 9, 5) on track 0. `edsk_sequential.dsk` uses a 40-cyl
# layout with sequential sector IDs starting at 193 on track 0. Both are built by
# tools_dev/dev/gen_synthetic_fixtures.cr.
private INTERLEAVED_DSK = "assets/tests/synthetic/edsk_interleaved.dsk"
private SEQUENTIAL_DSK  = "assets/tests/synthetic/edsk_sequential.dsk"

describe Spectrum::Disk::Plus3::DskFile do
  describe "Extended DSK" do
    it "parses geometry with sparse track table" do
      disk = Spectrum::Disk::Plus3::DskFile.load(INTERLEAVED_DSK)
      disk.cylinders.should eq(42)
      disk.heads.should eq(1)
      disk.tracks.size.should eq(40) # 2 absent tracks (size byte = 0)
      disk.write_protected?.should be_true
    end

    it "parses interleaved sector layout on track 0" do
      disk = Spectrum::Disk::Plus3::DskFile.load(INTERLEAVED_DSK)
      track = disk.track(0_u8, 0_u8).not_nil!
      track.sector_size_code.should eq(2) # 512 bytes
      track.sectors.size.should eq(9)
      track.sectors.map(&.sector_id).should eq([1, 6, 2, 7, 3, 8, 4, 9, 5].map(&.to_u8))
      track.sectors.each do |sector|
        sector.data.size.should eq(512)
        sector.size_code.should eq(2)
      end
    end

    it "parses sequential sector IDs" do
      disk = Spectrum::Disk::Plus3::DskFile.load(SEQUENTIAL_DSK)
      disk.cylinders.should eq(40)
      disk.heads.should eq(1)
      track = disk.track(0_u8, 0_u8).not_nil!
      sector_ids = track.sectors.map(&.sector_id)
      sector_ids.size.should eq(9)
      sector_ids.each_with_index do |id, i|
        id.should eq(sector_ids[i - 1] + 1) if i > 0
      end
    end

    it "looks up sectors by sector_id, not array position" do
      disk = Spectrum::Disk::Plus3::DskFile.load(INTERLEAVED_DSK)
      sector = disk.find_sector(0_u8, 0_u8, 6_u8).not_nil!
      sector.sector_id.should eq(6)
      sector.cyl.should eq(0)
      sector.head.should eq(0)
    end

    it "returns nil for missing sectors and tracks" do
      disk = Spectrum::Disk::Plus3::DskFile.load(INTERLEAVED_DSK)
      disk.find_sector(0_u8, 0_u8, 99_u8).should be_nil # nonexistent ID
      disk.track(255_u8, 0_u8).should be_nil            # nonexistent cyl
    end
  end

  describe "Standard DSK" do
    it "parses a synthetic single-track image" do
      # Minimal Standard DSK: 1 cylinder, 1 head, 1 sector @ 512 bytes.
      bytes = Array(UInt8).new(256, 0_u8)
      sig = "MV - CPCEMU Disk-File\r\nDisk-Info\r\n".bytes
      sig.each_with_index { |byte, i| bytes[i] = byte.to_u8 }
      bytes[0x30] = 1_u8 # cylinders
      bytes[0x31] = 1_u8 # heads
      # Track size is in bytes (not 256-byte units like EDSK):
      # 256-byte TIB + 512-byte sector = 768 bytes = 0x0300.
      bytes[0x32] = 0x00_u8 # track_size LE low
      bytes[0x33] = 0x03_u8 # track_size LE high

      # Track Information Block.
      tib = Array(UInt8).new(256, 0_u8)
      "Track-Info\r\n".bytes.each_with_index { |byte, i| tib[i] = byte.to_u8 }
      tib[0x10] = 0_u8 # cyl
      tib[0x11] = 0_u8 # head
      tib[0x14] = 2_u8 # size code 2 = 512 bytes
      tib[0x15] = 1_u8 # 1 sector
      tib[0x16] = 0x4E_u8
      tib[0x17] = 0xE5_u8
      # SIB: C=0, H=0, R=1, N=2.
      tib[0x18] = 0_u8
      tib[0x19] = 0_u8
      tib[0x1A] = 1_u8
      tib[0x1B] = 2_u8

      # Sector data (512 bytes of 0xAA for distinctiveness).
      data = Array(UInt8).new(512, 0xAA_u8)

      tmp = File.tempfile("test", ".dsk") do |file|
        file.write(Bytes.new(bytes.to_unsafe, bytes.size))
        file.write(Bytes.new(tib.to_unsafe, tib.size))
        file.write(Bytes.new(data.to_unsafe, data.size))
      end
      begin
        disk = Spectrum::Disk::Plus3::DskFile.load(tmp.path)
        disk.cylinders.should eq(1)
        disk.heads.should eq(1)
        track = disk.track(0_u8, 0_u8).not_nil!
        track.sectors.size.should eq(1)
        sector = track.sectors[0]
        sector.sector_id.should eq(1)
        sector.data.size.should eq(512)
        sector.data[0].should eq(0xAA)
        sector.data[511].should eq(0xAA)
      ensure
        tmp.delete
      end
    end
  end

  describe "errors" do
    it "raises on unknown signature" do
      tmp = File.tempfile("bogus", ".dsk") do |file|
        file.write(Bytes.new(256, 0_u8))
      end
      begin
        expect_raises(Spectrum::Disk::Plus3::DskFile::FormatError, /unknown signature/) do
          Spectrum::Disk::Plus3::DskFile.load(tmp.path)
        end
      ensure
        tmp.delete
      end
    end

    it "raises on truncated file" do
      tmp = File.tempfile("short", ".dsk") do |file|
        file.write(Bytes.new(64, 0_u8))
      end
      begin
        expect_raises(Spectrum::Disk::Plus3::DskFile::FormatError, /file too small/) do
          Spectrum::Disk::Plus3::DskFile.load(tmp.path)
        end
      ensure
        tmp.delete
      end
    end
  end

  describe "Standard DSK in memory" do
    # A one-head Standard DSK of `tracks` present tracks of one 128-byte sector, whose header
    # claims `claimed` cylinders, with the given disk and track signatures.
    dsk = ->(claimed : Int32, tracks : Int32, disk_signature : String, track_signature : String) do
      track_size = 256 + 128
      bytes = Bytes.new(256 + tracks * track_size, 0_u8)
      disk_signature.to_slice.copy_to(bytes)
      bytes[0x30] = claimed.to_u8
      bytes[0x31] = 1_u8
      bytes[0x32] = (track_size & 0xFF).to_u8
      bytes[0x33] = (track_size >> 8).to_u8
      tracks.times do |cyl|
        base = 256 + cyl * track_size
        track_signature.to_slice.copy_to(bytes[base, track_signature.bytesize])
        bytes[base + 0x10] = cyl.to_u8
        bytes[base + 0x15] = 1_u8
        bytes[base + 0x18] = cyl.to_u8 # sector C
        bytes[base + 0x1A] = 1_u8      # sector R
        bytes[base + 0x1B] = 0_u8      # N = 0: 128 bytes
      end
      bytes
    end
    sig = "MV - CPCEMU Disk-File\r\nDisk-Info\r\n"

    it "reads a disk whose signatures differ after their start" do
      bytes = dsk.call(1, 1, "MV - CPC format Disk Image (DU54)", "Track-Info  ")
      disk = Spectrum::Disk::Plus3::DskFile.new(bytes).parse
      disk.cylinders.should eq(1)
      disk.track(0_u8, 0_u8).should_not be_nil
    end

    it "keeps the tracks of a file that ends early and counts only the cylinders it holds" do
      bytes = dsk.call(5, 2, sig, "Track-Info\r\n")
      disk = Spectrum::Disk::Plus3::DskFile.new(bytes[0, bytes.size - 10]).parse
      disk.cylinders.should eq(1)
      disk.tracks.size.should eq(1)
    end

    it "rejects a file with no track data at all" do
      bytes = dsk.call(5, 1, sig, "Track-Info\r\n")
      expect_raises(Spectrum::Disk::Plus3::DskFile::FormatError, /no track data/) do
        Spectrum::Disk::Plus3::DskFile.new(bytes[0, 256 + 100]).parse
      end
    end

    it "reads a track of more than 29 sectors, whose header grows to a multiple of 256 bytes" do
      # 32 sectors of 128 bytes: the header holds 24 + 32 * 8 = 280 bytes, which rounds up to 512.
      header = 512
      track_size = header + 32 * 128
      bytes = Bytes.new(256 + track_size, 0_u8)
      sig.to_slice.copy_to(bytes)
      bytes[0x30] = 1_u8
      bytes[0x31] = 1_u8
      bytes[0x32] = (track_size & 0xFF).to_u8
      bytes[0x33] = (track_size >> 8).to_u8
      base = 256
      "Track-Info\r\n".to_slice.copy_to(bytes[base, 12])
      bytes[base + 0x15] = 32_u8
      32.times do |i|
        bytes[base + 0x18 + i * 8 + 2] = (i + 1).to_u8 # sector R
        bytes[base + 0x18 + i * 8 + 3] = 0_u8          # N = 0: 128 bytes
        bytes[base + header + i * 128] = (0xA0 + i).to_u8
      end
      disk = Spectrum::Disk::Plus3::DskFile.new(bytes).parse
      track = disk.track(0_u8, 0_u8).not_nil!
      track.sectors.size.should eq(32)
      disk.find_sector(0_u8, 0_u8, 1_u8).not_nil!.data[0].should eq(0xA0)
      disk.find_sector(0_u8, 0_u8, 32_u8).not_nil!.data[0].should eq(0xBF)
    end

    it "rejects a track whose sector list does not fit in the track" do
      bytes = dsk.call(1, 1, sig, "Track-Info\r\n")
      bytes[256 + 0x15] = 200_u8
      expect_raises(Spectrum::Disk::Plus3::DskFile::FormatError, /header extends past track/) do
        Spectrum::Disk::Plus3::DskFile.new(bytes).parse
      end
    end

    it "rejects a track without the Track-Info signature" do
      bytes = dsk.call(1, 1, sig, "Track-Xnfo\r\n")
      expect_raises(Spectrum::Disk::Plus3::DskFile::FormatError, /missing Track-Info signature/) do
        Spectrum::Disk::Plus3::DskFile.new(bytes).parse
      end
    end

    it "rejects a head count other than 1 or 2" do
      bytes = dsk.call(1, 1, sig, "Track-Info\r\n")
      bytes[0x31] = 3_u8
      expect_raises(Spectrum::Disk::Plus3::DskFile::FormatError, /invalid head count 3/) do
        Spectrum::Disk::Plus3::DskFile.new(bytes).parse
      end
    end

    it "rejects an Extended DSK whose track size table does not fit in the file" do
      bytes = Bytes.new(256, 0_u8)
      "EXTENDED CPC DSK File\r\nDisk-Info\r\n".to_slice.copy_to(bytes)
      bytes[0x30] = 255_u8
      bytes[0x31] = 2_u8
      expect_raises(Spectrum::Disk::Plus3::DskFile::FormatError, /track table truncated/) do
        Spectrum::Disk::Plus3::DskFile.new(bytes).parse
      end
    end

    it "clamps a sector size code above 8" do
      bytes = dsk.call(1, 1, sig, "Track-Info\r\n")
      bytes[256 + 0x1B] = 12_u8
      expect_raises(Spectrum::Disk::Plus3::DskFile::FormatError, /extends past track/) do
        Spectrum::Disk::Plus3::DskFile.new(bytes).parse
      end
    end
  end
end
