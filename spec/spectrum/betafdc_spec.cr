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

# Where the data field of sector `s` starts in the first rotation: (s - 1) / 16 of it.
private def slot(fdc : Spectrum::Disk::Beta::BetaFdc, s : Int32) : Int64
  (s - 1).to_i64 * fdc.rotation_tstates // 16
end

# `n` byte times (32 us each) in T-states.
private def byte_t(fdc : Spectrum::Disk::Beta::BetaFdc, n : Int32) : Int64
  n.to_i64 * fdc.clock_hz * 32 // 1_000_000
end

# Reads `n` bytes of the field that starts at `t0`, each as soon as it arrives.
private def read_field(fdc : Spectrum::Disk::Beta::BetaFdc, t0 : Int64, n : Int32) : Array(UInt8)
  Array(UInt8).new(n) { |i| fdc.read_data(t0 + byte_t(fdc, i) + 1) }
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

  it "Step-in increments and Step-out decrements the track when the update flag is set" do
    fdc = Spectrum::Disk::Beta::BetaFdc.new
    fdc.write_command(0x50_u8) # Step-in, update
    fdc.write_command(0x50_u8)
    fdc.track.should eq(2)
    fdc.write_command(0x70_u8) # Step-out, update
    fdc.track.should eq(1)
    fdc.head_cylinder.should eq(1)
  end

  it "moves only the head, not the track register, on a step without the update flag" do
    fdc = Spectrum::Disk::Beta::BetaFdc.new
    fdc.write_command(0x40_u8) # Step-in
    fdc.write_command(0x20_u8) # Step (same direction)
    fdc.track.should eq(0)
    fdc.head_cylinder.should eq(2)
    # Track 0 status follows the head, not the register.
    (fdc.read_status & Spectrum::Disk::Beta::BetaFdc::STATUS_TRACK0).should eq(0)
  end

  it "ignores every command but Force Interrupt while a transfer is in flight" do
    fdc = Spectrum::Disk::Beta::BetaFdc.new
    fdc.disk = make_test_disk
    fdc.write_system(Spectrum::Disk::Beta::BetaFdc::SYS_SIDE | Spectrum::Disk::Beta::BetaFdc::SYS_MR_RESET)
    fdc.write_command(0x80_u8, 0_i64)  # Read Sector 1: its data field starts at the index pulse
    fdc.write_command(0x00_u8, 10_i64) # Restore: ignored
    fdc.phase.should eq(Spectrum::Disk::Beta::BetaFdc::Phase::Data)
    fdc.read_data(10_i64).should eq(0) # the first byte of the sector
    fdc.write_command(0xD0_u8, 20_i64)
    fdc.phase.should eq(Spectrum::Disk::Beta::BetaFdc::Phase::Idle)
  end

  it "fails to find a sector when the track register is not the cylinder under the head" do
    fdc = Spectrum::Disk::Beta::BetaFdc.new
    fdc.disk = make_test_disk
    fdc.write_system(Spectrum::Disk::Beta::BetaFdc::SYS_SIDE | Spectrum::Disk::Beta::BetaFdc::SYS_MR_RESET)
    fdc.write_command(0x40_u8) # Step-in without update: head on 1, register 0
    fdc.write_command(0x80_u8, 0_i64)
    rnf_at = 5 * fdc.rotation_tstates # the fifth index pulse
    (fdc.read_status(rnf_at - 1) & Spectrum::Disk::Beta::BetaFdc::STATUS_BUSY).should_not eq(0)
    (fdc.read_status(rnf_at) & Spectrum::Disk::Beta::BetaFdc::STATUS_RNF).should_not eq(0)
    fdc.phase.should eq(Spectrum::Disk::Beta::BetaFdc::Phase::Idle)
  end

  it "reports a seek error when the verify flag finds no ID on the cylinder" do
    fdc = Spectrum::Disk::Beta::BetaFdc.new
    fdc.disk = make_test_disk
    fdc.write_data(100_u8)
    fdc.write_command(0x14_u8) # Seek with verify to cylinder 100
    (fdc.read_status & Spectrum::Disk::Beta::BetaFdc::STATUS_SEEK_ERROR).should_not eq(0)
    fdc.write_data(10_u8)
    fdc.write_command(0x14_u8)
    (fdc.read_status & Spectrum::Disk::Beta::BetaFdc::STATUS_SEEK_ERROR).should eq(0)
  end

  describe "multiple-sector Read Sector" do
    it "goes on with the next sectors and ends with record not found past sector 16" do
      fdc = Spectrum::Disk::Beta::BetaFdc.new
      fdc.disk = make_test_disk
      fdc.write_system(Spectrum::Disk::Beta::BetaFdc::SYS_SIDE | Spectrum::Disk::Beta::BetaFdc::SYS_MR_RESET)
      fdc.write_sector_reg(15_u8)
      fdc.write_command(0x90_u8, 0_i64) # Read Sector, m = 1
      t15 = slot(fdc, 15)
      read_field(fdc, t15, 256)[0, 3].should eq([0_u8, 0_u8, 15_u8])
      fdc.read_status(t15 + byte_t(fdc, 256))                           # past the end of sector 15
      fdc.phase.should eq(Spectrum::Disk::Beta::BetaFdc::Phase::Search) # on to sector 16
      t16 = slot(fdc, 16)
      read_field(fdc, t16, 256)[0, 3].should eq([0_u8, 0_u8, 16_u8])
      fdc.sector.should eq(16)
      end16 = t16 + byte_t(fdc, 256)
      (fdc.read_status(end16) & Spectrum::Disk::Beta::BetaFdc::STATUS_BUSY).should_not eq(0)
      fdc.sector.should eq(17)
      # Sector 17 is not on the track: record not found at the fifth index pulse.
      (fdc.read_status(5 * fdc.rotation_tstates) & Spectrum::Disk::Beta::BetaFdc::STATUS_RNF).should_not eq(0)
      fdc.phase.should eq(Spectrum::Disk::Beta::BetaFdc::Phase::Idle)
    end
  end

  describe "Read Sector timing" do
    it "waits for the sector to come round: sector s starts (s - 1) / 16 of a rotation after the index" do
      fdc = Spectrum::Disk::Beta::BetaFdc.new
      fdc.disk = make_test_disk
      fdc.write_system(Spectrum::Disk::Beta::BetaFdc::SYS_SIDE | Spectrum::Disk::Beta::BetaFdc::SYS_MR_RESET)
      fdc.write_sector_reg(5_u8)
      now = slot(fdc, 7) # just past sector 5: wait for the next rotation
      fdc.write_command(0x80_u8, now)
      t0 = fdc.rotation_tstates + slot(fdc, 5)
      (fdc.read_system(t0 - 1) & 0x40).should eq(0) # no DRQ yet
      fdc.phase.should eq(Spectrum::Disk::Beta::BetaFdc::Phase::Search)
      (fdc.read_system(t0) & 0x40).should_not eq(0)
    end

    it "raises DRQ once per byte time (32 us) and clears it when the byte is read" do
      fdc = Spectrum::Disk::Beta::BetaFdc.new
      fdc.disk = make_test_disk
      fdc.write_system(Spectrum::Disk::Beta::BetaFdc::SYS_SIDE | Spectrum::Disk::Beta::BetaFdc::SYS_MR_RESET)
      fdc.write_command(0x80_u8, 0_i64)
      byte_t(fdc, 1).should eq(114) # 32 us at 3,584,000 Hz
      fdc.read_data(0_i64)
      (fdc.read_system(1_i64) & 0x40).should eq(0)
      (fdc.read_system(byte_t(fdc, 1) - 1) & 0x40).should eq(0)
      (fdc.read_system(byte_t(fdc, 1) + 1) & 0x40).should_not eq(0)
    end

    it "sets Lost Data when a byte is not read before the next one arrives, and goes on" do
      fdc = Spectrum::Disk::Beta::BetaFdc.new
      fdc.disk = make_test_disk
      fdc.write_system(Spectrum::Disk::Beta::BetaFdc::SYS_SIDE | Spectrum::Disk::Beta::BetaFdc::SYS_MR_RESET)
      fdc.write_sector_reg(4_u8)
      fdc.write_command(0x80_u8, 0_i64)
      t0 = slot(fdc, 4)
      fdc.read_data(t0).should eq(0)                      # byte 0 (cylinder)
      fdc.read_data(t0 + byte_t(fdc, 2) + 1).should eq(4) # byte 1 was missed; byte 2 is the sector
      lost = Spectrum::Disk::Beta::BetaFdc::STATUS_LOST
      (fdc.read_status(t0 + byte_t(fdc, 2) + 2) & lost).should_not eq(0)
      done = fdc.read_status(t0 + byte_t(fdc, 256))
      (done & Spectrum::Disk::Beta::BetaFdc::STATUS_BUSY).should eq(0)
      (done & lost).should_not eq(0)
    end

    it "ends one byte time after the last byte, clean when every byte was read" do
      fdc = Spectrum::Disk::Beta::BetaFdc.new
      fdc.disk = make_test_disk
      fdc.write_system(Spectrum::Disk::Beta::BetaFdc::SYS_SIDE | Spectrum::Disk::Beta::BetaFdc::SYS_MR_RESET)
      fdc.write_command(0x80_u8, 0_i64)
      read_field(fdc, 0_i64, 256)
      t_end = byte_t(fdc, 256)
      (fdc.read_system(t_end - 1) & 0x80).should eq(0)
      fdc.read_system(t_end).should eq(0x80) # INTRQ, no DRQ
      fdc.read_status(t_end).should eq(0)
    end

    it "takes its rotation and byte timing from the CPU clock it is given" do
      fdc = Spectrum::Disk::Beta::BetaFdc.new(3_546_900)
      fdc.rotation_tstates.should eq(709_380)
      fdc.index_pulse_tstates.should eq(35_469)
      byte_t(fdc, 1).should eq(113)
    end
  end

  describe "Read Address" do
    it "returns the ID of each sector in turn with its CRC and copies the track to the sector register" do
      fdc = Spectrum::Disk::Beta::BetaFdc.new
      fdc.disk = make_test_disk
      fdc.write_system(Spectrum::Disk::Beta::BetaFdc::SYS_SIDE | Spectrum::Disk::Beta::BetaFdc::SYS_MR_RESET)
      fdc.write_data(7_u8)
      fdc.write_command(0x10_u8) # Seek to 7
      ids = [] of Array(UInt8)
      2.times do |pass|
        t = pass.to_i64 * 10_000
        fdc.write_command(0xC0_u8, t)
        ids << read_field(fdc, t, 6)
      end
      ids[0][0, 4].should eq([7_u8, 0_u8, 1_u8, 1_u8])
      ids[1][0, 4].should eq([7_u8, 0_u8, 2_u8, 1_u8])
      fdc.sector.should eq(7)
      # CRC-16/CCITT over A1 A1 A1 FE 07 00 01 01.
      crc = 0xFFFF_u16
      {0xA1_u8, 0xA1_u8, 0xA1_u8, 0xFE_u8, 7_u8, 0_u8, 1_u8, 1_u8}.each do |byte|
        crc ^= byte.to_u16 << 8
        8.times { crc = (crc & 0x8000) != 0 ? (crc << 1) ^ 0x1021_u16 : crc << 1 }
      end
      ids[0][4, 2].should eq([(crc >> 8).to_u8, (crc & 0xFF).to_u8])
    end

    it "reports record not found beyond the last cylinder of the disk" do
      fdc = Spectrum::Disk::Beta::BetaFdc.new
      fdc.disk = make_test_disk
      fdc.write_data(100_u8)
      fdc.write_command(0x10_u8)
      fdc.write_command(0xC0_u8)
      (fdc.read_status & Spectrum::Disk::Beta::BetaFdc::STATUS_RNF).should_not eq(0)
    end
  end

  describe "Force Interrupt conditions" do
    it "raises INTRQ at once only for the immediate condition" do
      fdc = Spectrum::Disk::Beta::BetaFdc.new
      fdc.write_command(0xD1_u8)
      (fdc.read_system & 0x80).should eq(0)
      fdc.write_command(0xD8_u8)
      (fdc.read_system & 0x80).should_not eq(0)
    end

    it "raises INTRQ at the next index pulse for the index condition" do
      fdc = Spectrum::Disk::Beta::BetaFdc.new
      rot = fdc.rotation_tstates
      pulse = fdc.index_pulse_tstates
      fdc.write_command(0xD4_u8)
      (fdc.read_system(pulse + 10).to_i & 0x80).should eq(0)
      (fdc.read_system(rot + 1).to_i & 0x80).should_not eq(0)
    end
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
    fdc.write_command(0x10_u8)        # Seek to track 5
    fdc.write_sector_reg(3_u8)        # sector 3
    fdc.write_command(0x80_u8, 0_i64) # Read Sector
    t0 = slot(fdc, 3)
    bytes = read_field(fdc, t0, 256)
    bytes[0, 3].should eq([5_u8, 0_u8, 3_u8]) # cyl, side A => head 0, sector
    status = fdc.read_status(t0 + byte_t(fdc, 256))
    fdc.phase.should eq(Spectrum::Disk::Beta::BetaFdc::Phase::Idle)
    (status & Spectrum::Disk::Beta::BetaFdc::STATUS_BUSY).should eq(0)
  end

  it "Force Interrupt aborts an in-flight transfer" do
    fdc = Spectrum::Disk::Beta::BetaFdc.new
    fdc.disk = make_test_disk
    fdc.write_system(Spectrum::Disk::Beta::BetaFdc::SYS_SIDE | Spectrum::Disk::Beta::BetaFdc::SYS_MR_RESET)
    fdc.write_command(0x80_u8, 0_i64) # Read Sector
    fdc.read_data(10_i64)
    fdc.phase.should eq(Spectrum::Disk::Beta::BetaFdc::Phase::Data)
    fdc.write_command(0xD0_u8, 20_i64) # Force Interrupt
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

    rot = fdc.rotation_tstates
    pulse = fdc.index_pulse_tstates
    rot.should eq(716_800)  # 200 ms at the Pentagon clock
    pulse.should eq(35_840) # 10 ms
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
    (fdc.read_status(fdc.index_pulse_tstates // 2) & idx).should eq(0)
    (fdc.read_status(fdc.rotation_tstates) & idx).should eq(0)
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

# A TRD image of `size` bytes with a TR-DOS descriptor of the given disk type.
private def trd_bytes(size : Int32, type : UInt8 = 0x16_u8) : Bytes
  raw = Bytes.new(size, 0_u8)
  raw[0x8E3] = type
  raw[0x8E7] = 0x10_u8
  raw
end

describe Spectrum::Disk::Beta::TrdFile do
  it "loads a short .trd and zero-pads to 640 KB" do
    path = File.tempname("disk", ".trd")
    raw = trd_bytes(3000)
    raw[0] = 0xAB_u8
    raw[2999] = 0xCD_u8
    File.write(path, raw)
    begin
      disk = Spectrum::Disk::Beta::TrdFile.load(path)
      disk.image.size.should eq(Spectrum::Disk::Beta::BetaDisk::IMAGE_SIZE)
      disk.cylinders.should eq(80)
      disk.image[0].should eq(0xAB)
      disk.image[2999].should eq(0xCD)
      disk.image[3000].should eq(0x00)
    ensure
      File.delete(path)
    end
  end

  it "reads the geometry from the disk type byte" do
    {0x16_u8 => {2, 80}, 0x17_u8 => {2, 40}, 0x18_u8 => {1, 80}, 0x19_u8 => {1, 40}}.each do |type, geometry|
      path = File.tempname("disk", ".trd")
      File.write(path, trd_bytes(4096, type))
      begin
        disk = Spectrum::Disk::Beta::TrdFile.load(path)
        {disk.sides, disk.cylinders}.should eq(geometry)
        disk.image.size.should eq(geometry[0] * geometry[1] * 4096)
      ensure
        File.delete(path)
      end
    end
  end

  it "lays the tracks of a single-sided image one after the other" do
    raw = trd_bytes(80 * 4096, 0x18_u8)
    raw[4096 * 3 + 256 * 4] = 0x5A_u8 # cylinder 3, sector 5
    path = File.tempname("disk", ".trd")
    File.write(path, raw)
    begin
      disk = Spectrum::Disk::Beta::TrdFile.load(path)
      disk.read_sector(3, 0, 5)[0].should eq(0x5A_u8)
      expect_raises(ArgumentError, /out-of-range/) { disk.read_sector(3, 1, 5) }
    ensure
      File.delete(path)
    end
  end

  it "rejects a file that is not a TR-DOS disk" do
    {Bytes.new(640 * 1024, 0_u8), trd_bytes(640 * 1024, 0x15_u8), Bytes.new(1024, 0xAB_u8)}.each do |raw|
      path = File.tempname("disk", ".trd")
      File.write(path, raw)
      begin
        expect_raises(ArgumentError, /not a TR-DOS disk/) { Spectrum::Disk::Beta::TrdFile.load(path) }
      ensure
        File.delete(path)
      end
    end
  end

  it "loads an 81-cylinder .trd without truncating the extra track" do
    track_pair = Spectrum::Disk::Beta::BetaDisk::SIDES * Spectrum::Disk::Beta::BetaDisk::TRACK_SIZE
    raw = trd_bytes(81 * track_pair)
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
    File.write(path, trd_bytes(Spectrum::Disk::Beta::BetaDisk::MAX_IMAGE_SIZE + 1))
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
