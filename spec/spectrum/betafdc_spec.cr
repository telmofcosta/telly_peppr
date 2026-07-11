require "spec"
require "../../src/spectrum"

# Build a 640 KB image with each byte set to a function of its sector
# coordinates so we can check that reads pull from the right place.
# Byte 0 of each sector = cyl, byte 1 = side, byte 2 = sector_1based.
private def make_test_disk : Spectrum::Disk::Beta::BetaDisk
  image = Bytes.new(Spectrum::Disk::Beta::BetaDisk::IMAGE_SIZE, 0_u8)
  Spectrum::Disk::Beta::BetaDisk::CYLINDERS.times do |cyl|
    Spectrum::Disk::Beta::BetaDisk::SIDES.times do |side|
      Spectrum::Disk::Beta::BetaDisk::SECTORS_PER_TRK.times do |i|
        sec = i + 1
        off = Spectrum::Disk::Beta::BetaDisk.offset(cyl, side, sec)
        image[off] = cyl.to_u8
        image[off + 1] = side.to_u8
        image[off + 2] = sec.to_u8
      end
    end
  end
  Spectrum::Disk::Beta::BetaDisk.new(image)
end

describe Spectrum::Disk::Beta::BetaFdc do
  it "reports Track 0 status after Restore" do
    fdc = Spectrum::Disk::Beta::BetaFdc.new
    fdc.write_command(0x00_u8) # Restore
    (fdc.read_status & Spectrum::Disk::Beta::BetaFdc::STATUS_TRACK0).should_not eq(0)
    fdc.track.should eq(0)
  end

  it "Seek loads the track register from the data register" do
    fdc = Spectrum::Disk::Beta::BetaFdc.new
    fdc.write_data(40_u8)
    fdc.write_command(0x10_u8) # Seek
    fdc.track.should eq(40)
    (fdc.read_status & Spectrum::Disk::Beta::BetaFdc::STATUS_TRACK0).should eq(0)
  end

  it "Step-in increments and Step-out decrements the track" do
    fdc = Spectrum::Disk::Beta::BetaFdc.new
    fdc.write_command(0x40_u8) # Step-in
    fdc.write_command(0x40_u8)
    fdc.track.should eq(2)
    fdc.write_command(0x60_u8) # Step-out
    fdc.track.should eq(1)
  end

  it "Read Sector with no disk reports NOT READY" do
    fdc = Spectrum::Disk::Beta::BetaFdc.new
    fdc.write_command(0x80_u8) # Read Sector
    (fdc.read_status & Spectrum::Disk::Beta::BetaFdc::STATUS_NOTREADY).should_not eq(0)
  end

  it "Read Sector streams the sector through the data register" do
    fdc = Spectrum::Disk::Beta::BetaFdc.new
    fdc.disk = make_test_disk
    # Side A (bit 4 set in Beta convention => head 0).
    fdc.write_system(Spectrum::Disk::Beta::BetaFdc::SYS_SIDE | Spectrum::Disk::Beta::BetaFdc::SYS_MR_RESET)
    fdc.write_data(5_u8)
    fdc.write_command(0x10_u8) # Seek to track 5
    fdc.write_sector_reg(3_u8) # sector 3
    fdc.write_command(0x80_u8) # Read Sector

    fdc.phase.should eq(Spectrum::Disk::Beta::BetaFdc::Phase::Data)
    fdc.read_data.should eq(5) # cyl
    fdc.read_data.should eq(0) # side A => head 0
    fdc.read_data.should eq(3) # sector
    # Drain the remaining 253 bytes; the last read should clear BUSY/DRQ.
    253.times { fdc.read_data }
    fdc.phase.should eq(Spectrum::Disk::Beta::BetaFdc::Phase::Idle)
    (fdc.read_status & Spectrum::Disk::Beta::BetaFdc::STATUS_BUSY).should eq(0)
  end

  it "Force Interrupt aborts an in-flight transfer" do
    fdc = Spectrum::Disk::Beta::BetaFdc.new
    fdc.disk = make_test_disk
    fdc.write_system(Spectrum::Disk::Beta::BetaFdc::SYS_SIDE | Spectrum::Disk::Beta::BetaFdc::SYS_MR_RESET)
    fdc.write_command(0x80_u8) # Read Sector
    fdc.phase.should eq(Spectrum::Disk::Beta::BetaFdc::Phase::Data)
    fdc.write_command(0xD0_u8) # Force Interrupt
    fdc.phase.should eq(Spectrum::Disk::Beta::BetaFdc::Phase::Idle)
  end

  it "Write Sector reports write-protect without a data phase" do
    fdc = Spectrum::Disk::Beta::BetaFdc.new
    fdc.disk = make_test_disk
    fdc.write_system(Spectrum::Disk::Beta::BetaFdc::SYS_SIDE | Spectrum::Disk::Beta::BetaFdc::SYS_MR_RESET)
    fdc.write_command(0xA0_u8) # Write Sector
    (fdc.read_status & Spectrum::Disk::Beta::BetaFdc::STATUS_WP).should_not eq(0)
    fdc.phase.should eq(Spectrum::Disk::Beta::BetaFdc::Phase::Idle)
  end

  it "Type I INDEX bit pulses high for the first 10 ms of each rotation" do
    fdc = Spectrum::Disk::Beta::BetaFdc.new
    fdc.disk = make_test_disk
    fdc.write_command(0x00_u8) # Restore -> Type I idle, disk loaded

    rot = Spectrum::Disk::Beta::BetaFdc::INDEX_ROTATION_TSTATES
    pulse = Spectrum::Disk::Beta::BetaFdc::INDEX_PULSE_TSTATES
    idx = Spectrum::Disk::Beta::BetaFdc::STATUS_INDEX

    # Start of rotation: pulse high.
    (fdc.read_status(0_i64) & idx).should_not eq(0)
    # Just before the pulse falls.
    (fdc.read_status(pulse - 1) & idx).should_not eq(0)
    # Just after the pulse falls.
    (fdc.read_status(pulse) & idx).should eq(0)
    # Deep in the low window.
    (fdc.read_status(rot - 1) & idx).should eq(0)
    # Next rotation: pulse high again.
    (fdc.read_status(rot) & idx).should_not eq(0)
    # Mid-pulse of the third rotation, to prove modular wrap.
    (fdc.read_status(2 * rot + pulse // 2) & idx).should_not eq(0)
  end

  it "Read Sector sets opacity to 255; tick_fade decays it to the floor" do
    fdc = Spectrum::Disk::Beta::BetaFdc.new
    fdc.disk = make_test_disk
    fdc.write_system(Spectrum::Disk::Beta::BetaFdc::SYS_SIDE | Spectrum::Disk::Beta::BetaFdc::SYS_MR_RESET)
    fdc.access_count.should eq(0)
    fdc.accessed?(5_u8, 0_u8, 3_u8).should be_false
    fdc.opacity(5_u8, 0_u8, 3_u8).should eq(0_u8)

    # Read (cyl=5, side=0, sector=3) → opacity snaps to 255.
    fdc.write_data(5_u8)
    fdc.write_command(0x10_u8) # Seek
    fdc.write_sector_reg(3_u8)
    fdc.write_command(0x80_u8) # Read Sector
    fdc.write_command(0xD0_u8) # Force Interrupt
    fdc.opacity(5_u8, 0_u8, 3_u8).should eq(255_u8)
    fdc.accessed?(5_u8, 0_u8, 3_u8).should be_true

    # Single tick → opacity drops by 1.
    fdc.tick_fade
    fdc.opacity(5_u8, 0_u8, 3_u8).should eq(254_u8)

    # Read (cyl=5, side=0, sector=7) → second distinct cell at full opacity.
    fdc.write_sector_reg(7_u8)
    fdc.write_command(0x80_u8)
    fdc.write_command(0xD0_u8)
    fdc.opacity(5_u8, 0_u8, 7_u8).should eq(255_u8)
    fdc.access_count.should eq(2)

    # Many ticks → both cells floor at HEATMAP_OPACITY_FLOOR (64).
    1000.times { fdc.tick_fade }
    fdc.opacity(5_u8, 0_u8, 3_u8).should eq(Spectrum::Disk::Beta::BetaFdc::HEATMAP_OPACITY_FLOOR)
    fdc.opacity(5_u8, 0_u8, 7_u8).should eq(Spectrum::Disk::Beta::BetaFdc::HEATMAP_OPACITY_FLOOR)

    # Re-reading a faded cell snaps it back to 255.
    fdc.write_sector_reg(3_u8)
    fdc.write_command(0x80_u8)
    fdc.write_command(0xD0_u8)
    fdc.opacity(5_u8, 0_u8, 3_u8).should eq(255_u8)

    # Untouched cell stays at 0.
    fdc.opacity(5_u8, 0_u8, 4_u8).should eq(0_u8)
  end

  it "Read Address does not increment the access log" do
    fdc = Spectrum::Disk::Beta::BetaFdc.new
    fdc.disk = make_test_disk
    fdc.write_system(Spectrum::Disk::Beta::BetaFdc::SYS_SIDE | Spectrum::Disk::Beta::BetaFdc::SYS_MR_RESET)
    fdc.write_sector_reg(3_u8)
    fdc.write_command(0xC0_u8) # Read Address
    fdc.access_count.should eq(0)
  end

  it "Inserting a new disk clears the access log" do
    fdc = Spectrum::Disk::Beta::BetaFdc.new
    fdc.disk = make_test_disk
    fdc.write_system(Spectrum::Disk::Beta::BetaFdc::SYS_SIDE | Spectrum::Disk::Beta::BetaFdc::SYS_MR_RESET)
    fdc.write_sector_reg(1_u8)
    fdc.write_command(0x80_u8)
    fdc.write_command(0xD0_u8)
    fdc.access_count.should eq(1)

    fdc.disk = make_test_disk
    fdc.access_count.should eq(0)
  end

  it "clear_access_log resets the counter without touching the disk" do
    fdc = Spectrum::Disk::Beta::BetaFdc.new
    fdc.disk = make_test_disk
    fdc.write_system(Spectrum::Disk::Beta::BetaFdc::SYS_SIDE | Spectrum::Disk::Beta::BetaFdc::SYS_MR_RESET)
    fdc.write_sector_reg(2_u8)
    fdc.write_command(0x80_u8)
    fdc.write_command(0xD0_u8)
    fdc.access_count.should eq(1)

    fdc.clear_access_log
    fdc.access_count.should eq(0)
    fdc.disk.should_not be_nil
  end

  it "Type I INDEX bit stays low when no disk is inserted" do
    fdc = Spectrum::Disk::Beta::BetaFdc.new
    fdc.write_command(0x00_u8) # Restore -> Type I idle, no disk
    idx = Spectrum::Disk::Beta::BetaFdc::STATUS_INDEX
    (fdc.read_status(0_i64) & idx).should eq(0)
    (fdc.read_status(Spectrum::Disk::Beta::BetaFdc::INDEX_PULSE_TSTATES // 2) & idx).should eq(0)
    (fdc.read_status(Spectrum::Disk::Beta::BetaFdc::INDEX_ROTATION_TSTATES) & idx).should eq(0)
  end
end

describe Spectrum::Disk::Beta::BetaDisk do
  it "computes sector offsets in canonical .trd order" do
    Spectrum::Disk::Beta::BetaDisk.offset(0, 0, 1).should eq(0)
    Spectrum::Disk::Beta::BetaDisk.offset(0, 0, 16).should eq(15 * 256)
    Spectrum::Disk::Beta::BetaDisk.offset(0, 1, 1).should eq(16 * 256)
    Spectrum::Disk::Beta::BetaDisk.offset(1, 0, 1).should eq(32 * 256)
  end

  it "reports cylinders = 80 for a standard 640 KB image" do
    disk = Spectrum::Disk::Beta::BetaDisk.new(Bytes.new(Spectrum::Disk::Beta::BetaDisk::IMAGE_SIZE, 0_u8))
    disk.cylinders.should eq(80)
  end

  it "accepts extended-track images up to MAX_CYLINDERS" do
    size = 86 * Spectrum::Disk::Beta::BetaDisk::SIDES * Spectrum::Disk::Beta::BetaDisk::TRACK_SIZE
    disk = Spectrum::Disk::Beta::BetaDisk.new(Bytes.new(size, 0_u8))
    disk.cylinders.should eq(86)
  end

  it "rejects images that aren't a whole-cylinder multiple" do
    expect_raises(ArgumentError, /multiple of/) do
      Spectrum::Disk::Beta::BetaDisk.new(Bytes.new(Spectrum::Disk::Beta::BetaDisk::IMAGE_SIZE + 1, 0_u8))
    end
  end

  it "rejects images beyond MAX_CYLINDERS" do
    size = 87 * Spectrum::Disk::Beta::BetaDisk::SIDES * Spectrum::Disk::Beta::BetaDisk::TRACK_SIZE
    expect_raises(ArgumentError, /cylinders/) do
      Spectrum::Disk::Beta::BetaDisk.new(Bytes.new(size, 0_u8))
    end
  end
end

describe Spectrum::Disk::Beta::TrdFile do
  it "loads a short .trd and zero-pads to 640 KB" do
    path = File.tempname("disk", ".trd")
    File.write(path, Bytes.new(1024, 0xAB_u8))
    begin
      disk = Spectrum::Disk::Beta::TrdFile.load(path)
      disk.image.size.should eq(Spectrum::Disk::Beta::BetaDisk::IMAGE_SIZE)
      disk.cylinders.should eq(80)
      disk.image[0].should eq(0xAB)
      disk.image[1023].should eq(0xAB)
      disk.image[1024].should eq(0x00)
    ensure
      File.delete(path)
    end
  end

  it "loads an 81-cylinder .trd without truncating the extra track" do
    track_pair = Spectrum::Disk::Beta::BetaDisk::SIDES * Spectrum::Disk::Beta::BetaDisk::TRACK_SIZE
    raw = Bytes.new(81 * track_pair, 0_u8)
    # Plant a marker in cylinder 80 (the extra cyl) sector 1 side 0.
    raw[Spectrum::Disk::Beta::BetaDisk.offset(80, 0, 1)] = 0xC5_u8
    raw[Spectrum::Disk::Beta::BetaDisk.offset(80, 0, 1) + 1] = 0xA7_u8

    path = File.tempname("disk", ".trd")
    File.write(path, raw)
    begin
      disk = Spectrum::Disk::Beta::TrdFile.load(path)
      disk.cylinders.should eq(81)
      disk.image.size.should eq(81 * track_pair)
      sector = disk.read_sector(80, 0, 1)
      sector[0].should eq(0xC5)
      sector[1].should eq(0xA7)
    ensure
      File.delete(path)
    end
  end

  it "rejects .trd files larger than MAX_IMAGE_SIZE" do
    path = File.tempname("disk", ".trd")
    File.write(path, Bytes.new(Spectrum::Disk::Beta::BetaDisk::MAX_IMAGE_SIZE + 1, 0_u8))
    begin
      expect_raises(ArgumentError, /too large/) { Spectrum::Disk::Beta::TrdFile.load(path) }
    ensure
      File.delete(path)
    end
  end
end

describe Spectrum::ULA::ULAPentagon do
  it "routes Beta ports to the FDC only while TR-DOS ROM is active" do
    mem = Spectrum::Memory::MemoryPentagon.new(
      Bytes.new(0x4000, 0xAA_u8),
      Bytes.new(0x4000, 0xBB_u8),
      Bytes.new(0x4000, 0xCC_u8))
    ula = Spectrum::ULA::ULAPentagon.new(mem)
    # TR-DOS overlay not active yet: reads from 0x1F return floating bus
    # or 0xFF, not the FDC status register.
    ula.read(0x001F_u16).should_not eq(ula.fdc.status)

    # Activate TR-DOS overlay and verify port 0x1F now returns the FDC status.
    mem.write_port_7ffd(0x10_u8)
    mem.on_m1_fetch(0x3D03_u16)
    mem.trdos_active?.should be_true
    ula.fdc.write_command(0x00_u8) # Restore -> sets STATUS_TRACK0
    ula.read(0x001F_u16).should eq(ula.fdc.status)
  end
end
