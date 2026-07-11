require "spec"
require "../../src/spectrum"

describe Spectrum::Disk::Plus3::Plus3Fdc do
  describe "initial state" do
    it "starts in idle phase with MSR=0x80" do
      fdc = Spectrum::Disk::Plus3::Plus3Fdc.new
      fdc.msr.should eq(0x80)
      fdc.phase.should eq(Spectrum::Disk::Plus3::Plus3Fdc::Phase::Idle)
    end

    it "returns 0xFF when reading data with no result pending" do
      Spectrum::Disk::Plus3::Plus3Fdc.new.read_data.should eq(0xFF)
    end
  end

  describe "Sense Interrupt Status (0x08)" do
    it "returns ST0=0x80 (invalid) and PCN=0x00 with no pending seek" do
      fdc = Spectrum::Disk::Plus3::Plus3Fdc.new
      fdc.write_data(0x08_u8)
      fdc.msr.should eq(0xD0) # result phase
      fdc.read_data.should eq(0x80)
      fdc.read_data.should eq(0x00)
      fdc.msr.should eq(0x80) # back to idle
      fdc.phase.should eq(Spectrum::Disk::Plus3::Plus3Fdc::Phase::Idle)
    end
  end

  describe "Recalibrate (0x07)" do
    it "consumes 2 bytes, no result phase, queues abnormal ST0 with no media" do
      fdc = Spectrum::Disk::Plus3::Plus3Fdc.new
      fdc.write_data(0x07_u8) # opcode
      fdc.msr.should eq(0x90) # command phase, expecting drive byte
      fdc.write_data(0x00_u8) # drive 0
      fdc.msr.should eq(0x80) # back to idle, no result

      # No disk + motor off → not ready → ST0 = 0x68 (IC=01 abnormal, SE=1 seek end, NR=1 not ready,
      # drive 0). NR is what the +3 boot ROM checks to detect "no disk in drive" and fall through to
      # the tape loader.
      fdc.write_data(0x08_u8)
      fdc.read_data.should eq(0x68)
      fdc.read_data.should eq(0x00)
      fdc.msr.should eq(0x80)

      # The pending ST0 should have been consumed - a second Sense
      # Interrupt Status returns 0x80 (invalid) again.
      fdc.write_data(0x08_u8)
      fdc.read_data.should eq(0x80)
      fdc.read_data.should eq(0x00)
    end
  end

  describe "Sense Drive Status (0x04)" do
    it "returns ST3 with TRK0 set when at cylinder 0, no media" do
      fdc = Spectrum::Disk::Plus3::Plus3Fdc.new
      fdc.write_data(0x04_u8)
      fdc.msr.should eq(0x90)
      fdc.write_data(0x00_u8) # drive 0, head 0
      fdc.msr.should eq(0xD0)
      # Drive 0 + head 0 + TRK0 (cyl=0) = 0x10. No READY (no media,
      # motor off), no WP (no disk → bit not set), no two-sided.
      fdc.read_data.should eq(0x10)
      fdc.msr.should eq(0x80)
    end

    it "reports READY + WP when media is inserted with motor on" do
      fdc = make_fdc_with_disk
      fdc.motor = true
      fdc.write_data(0x04_u8)
      fdc.write_data(0x00_u8)
      st3 = fdc.read_data
      # READY (0x20) + WP (0x40) + TRK0 (0x10) = 0x70
      st3.should eq(0x70)
    end
  end

  describe "Specify (0x03)" do
    it "consumes 3 bytes total, no result phase" do
      fdc = Spectrum::Disk::Plus3::Plus3Fdc.new
      fdc.write_data(0x03_u8); fdc.msr.should eq(0x90)
      fdc.write_data(0xAF_u8); fdc.msr.should eq(0x90)
      fdc.write_data(0x02_u8); fdc.msr.should eq(0x80)
      fdc.phase.should eq(Spectrum::Disk::Plus3::Plus3Fdc::Phase::Idle)
    end
  end

  describe "unknown opcode" do
    it "replies with single-byte ST0=0x80 and returns to idle" do
      fdc = Spectrum::Disk::Plus3::Plus3Fdc.new
      fdc.write_data(0x1F_u8) # not a real command
      fdc.msr.should eq(0xD0)
      fdc.read_data.should eq(0x80)
      fdc.msr.should eq(0x80)
    end
  end

  describe "reset" do
    it "clears any in-flight command or pending result" do
      fdc = Spectrum::Disk::Plus3::Plus3Fdc.new
      fdc.write_data(0x08_u8) # leaves result-phase bytes pending
      fdc.msr.should eq(0xD0)
      fdc.reset
      fdc.msr.should eq(0x80)
      fdc.phase.should eq(Spectrum::Disk::Plus3::Plus3Fdc::Phase::Idle)
      fdc.read_data.should eq(0xFF)
    end
  end

  describe "MT/MF/SK opcode bits" do
    it "ignores the upper 3 bits when matching commands" do
      fdc = Spectrum::Disk::Plus3::Plus3Fdc.new
      # 0x48 = 0100_1000: MT=0, MF=1, SK=0, opcode=0x08 (Sense Int).
      fdc.write_data(0x48_u8)
      fdc.read_data.should eq(0x80)
      fdc.read_data.should eq(0x00)
    end
  end

  describe "Read ID (0x0A)" do
    it "returns the first sector's CHRN on the current track" do
      fdc = make_fdc_with_disk
      fdc.motor = true
      # 0x0A + HUS byte (head 0, drive 0)
      fdc.write_data(0x0A_u8)
      fdc.write_data(0x00_u8)
      fdc.msr.should eq(0xD0)
      st0 = fdc.read_data
      st0.should eq(0x00)           # IC=00 normal, head=0, drive=0
      fdc.read_data.should eq(0x00) # ST1
      fdc.read_data.should eq(0x00) # ST2
      fdc.read_data.should eq(0x00) # C
      fdc.read_data.should eq(0x00) # H
      fdc.read_data.should eq(0x01) # R (first sector_id)
      fdc.read_data.should eq(0x02) # N (size code, 512 bytes)
      fdc.msr.should eq(0x80)
    end

    it "returns abnormal when no disk is inserted" do
      fdc = Spectrum::Disk::Plus3::Plus3Fdc.new
      fdc.write_data(0x0A_u8)
      fdc.write_data(0x00_u8)
      fdc.read_data.should eq(0x40) # IC=01 abnormal
      fdc.read_data.should eq(0x04) # ST1.ND no data
    end
  end

  describe "Read Data (0x06)" do
    it "streams a single sector and terminates with EN at EOT" do
      fdc = make_fdc_with_disk
      fdc.motor = true
      # Read R=2 EOT=2 - single-sector read.
      [0x06_u8, 0x00_u8, 0x00_u8, 0x00_u8, 0x02_u8,
       0x02_u8, 0x02_u8, 0x2A_u8, 0xFF_u8].each { |byte| fdc.write_data(byte) }
      fdc.msr.should eq(0xF0) # execution phase

      # Sector 2 was filled with byte value 0x22 (see fixture below).
      512.times do |i|
        fdc.read_data.should eq(0x22)
        fdc.msr.should eq(i == 511 ? 0xD0 : 0xF0)
      end

      # Result phase: ST1.EN set because we ran into the end of the cylinder (delivered through
      # EOT). R reported is the next would-be sector ID (3).
      fdc.read_data.should eq(0x00) # ST0 (normal)
      fdc.read_data.should eq(0x80) # ST1 (EN)
      fdc.read_data.should eq(0x00) # ST2
      fdc.read_data.should eq(0x00) # C
      fdc.read_data.should eq(0x00) # H
      fdc.read_data.should eq(0x03) # R = next sector after EOT
      fdc.read_data.should eq(0x02) # N
      fdc.msr.should eq(0x80)
    end

    it "auto-advances through R..EOT in a single command" do
      fdc = make_fdc_with_disk
      fdc.motor = true
      # Read R=1 EOT=2 - must deliver sector 1 (filled 0x11) AND
      # sector 2 (filled 0x22) in one execution phase.
      [0x06_u8, 0x00_u8, 0x00_u8, 0x00_u8, 0x01_u8,
       0x02_u8, 0x02_u8, 0x2A_u8, 0xFF_u8].each { |byte| fdc.write_data(byte) }

      # First sector - 512 bytes of 0x11.
      512.times { fdc.read_data.should eq(0x11) }
      # Crucially, still in execution phase: the FDC advanced to
      # the next sector instead of dropping into result phase.
      fdc.msr.should eq(0xF0)
      # Second sector - 512 bytes of 0x22.
      512.times { fdc.read_data.should eq(0x22) }
      fdc.msr.should eq(0xD0) # now in result phase

      # Drain result; ST1.EN signals normal end-of-cylinder.
      st0 = fdc.read_data
      st1 = fdc.read_data
      st0.should eq(0x00)
      st1.should eq(0x80)
    end

    it "errors when motor is off" do
      fdc = make_fdc_with_disk
      # Don't turn motor on.
      [0x06_u8, 0x00_u8, 0x00_u8, 0x00_u8, 0x02_u8,
       0x02_u8, 0x02_u8, 0x2A_u8, 0xFF_u8].each { |byte| fdc.write_data(byte) }
      fdc.read_data.should eq(0x40) # ST0 abnormal
      fdc.read_data.should eq(0x04) # ST1 no data
    end

    it "errors when sector ID isn't on the track" do
      fdc = make_fdc_with_disk
      fdc.motor = true
      [0x06_u8, 0x00_u8, 0x00_u8, 0x00_u8, 0x99_u8,
       0x02_u8, 0x99_u8, 0x2A_u8, 0xFF_u8].each { |byte| fdc.write_data(byte) }
      fdc.read_data.should eq(0x40) # abnormal
      fdc.read_data.should eq(0x04) # no data
    end
  end

  describe "Seek (0x0F)" do
    it "updates current cylinder, abnormal ST0 when not ready" do
      fdc = Spectrum::Disk::Plus3::Plus3Fdc.new
      fdc.write_data(0x0F_u8); fdc.write_data(0x00_u8); fdc.write_data(0x05_u8)
      fdc.cyl.should eq(5)
      # Sense Interrupt Status - abnormal + NR because no media.
      fdc.write_data(0x08_u8)
      fdc.read_data.should eq(0x68) # IC=abnormal | SE | NR
      fdc.read_data.should eq(0x05) # PCN
    end

    it "is normal-termination when media is ready" do
      fdc = make_fdc_with_disk
      fdc.motor = true
      fdc.write_data(0x0F_u8); fdc.write_data(0x00_u8); fdc.write_data(0x03_u8)
      fdc.write_data(0x08_u8)
      fdc.read_data.should eq(0x20) # IC=normal | SE only
      fdc.read_data.should eq(0x03)
    end
  end

  describe "motor control" do
    it "aborts in-flight execution when motor turns off" do
      fdc = make_fdc_with_disk
      fdc.motor = true
      [0x06_u8, 0x00_u8, 0x00_u8, 0x00_u8, 0x01_u8,
       0x02_u8, 0x01_u8, 0x2A_u8, 0xFF_u8].each { |byte| fdc.write_data(byte) }
      fdc.msr.should eq(0xF0)
      fdc.motor = false
      # Execution phase aborted; FDC ships the result bytes immediately.
      fdc.msr.should eq(0xD0)
    end
  end

  describe "access tracking" do
    it "marks a sector accessed only after a successful Read Data" do
      fdc = make_fdc_with_disk
      fdc.motor = true
      fdc.accessed?(0_u8, 0_u8, 1_u8).should be_false
      fdc.access_count.should eq(0)

      [0x06_u8, 0x00_u8, 0x00_u8, 0x00_u8, 0x01_u8,
       0x02_u8, 0x01_u8, 0x2A_u8, 0xFF_u8].each { |byte| fdc.write_data(byte) }
      512.times { fdc.read_data }
      7.times { fdc.read_data }

      fdc.accessed?(0_u8, 0_u8, 1_u8).should be_true
      fdc.access_count.should eq(1)
    end

    it "does not track Read ID" do
      fdc = make_fdc_with_disk
      fdc.motor = true
      fdc.write_data(0x0A_u8)
      fdc.write_data(0x00_u8)
      7.times { fdc.read_data }
      fdc.access_count.should eq(0)
    end

    it "clears the access log on disk eject" do
      fdc = make_fdc_with_disk
      fdc.motor = true
      [0x06_u8, 0x00_u8, 0x00_u8, 0x00_u8, 0x01_u8,
       0x02_u8, 0x01_u8, 0x2A_u8, 0xFF_u8].each { |byte| fdc.write_data(byte) }
      512.times { fdc.read_data }
      7.times { fdc.read_data }
      fdc.access_count.should eq(1)

      fdc.disk = nil
      fdc.access_count.should eq(0)
      fdc.accessed?(0_u8, 0_u8, 1_u8).should be_false
    end

    it "clear_access_log resets without ejecting the disk" do
      fdc = make_fdc_with_disk
      fdc.motor = true
      [0x06_u8, 0x00_u8, 0x00_u8, 0x00_u8, 0x01_u8,
       0x02_u8, 0x01_u8, 0x2A_u8, 0xFF_u8].each { |byte| fdc.write_data(byte) }
      512.times { fdc.read_data }
      7.times { fdc.read_data }

      fdc.clear_access_log
      fdc.access_count.should eq(0)
      fdc.disk.should_not be_nil
    end
  end
end

# Builds a 1-cyl 1-head 2-sector disk where sector 1 is filled with 0x11 and sector 2 with 0x22, so
# tests can assert sector lookup returns the right buffer without ambiguity.
private def make_fdc_with_disk : Spectrum::Disk::Plus3::Plus3Fdc
  sector1 = Spectrum::Disk::Plus3::Disk::Sector.new(0_u8, 0_u8, 1_u8, 2_u8, 0_u8, 0_u8, Bytes.new(512, 0x11_u8))
  sector2 = Spectrum::Disk::Plus3::Disk::Sector.new(0_u8, 0_u8, 2_u8, 2_u8, 0_u8, 0_u8, Bytes.new(512, 0x22_u8))
  track = Spectrum::Disk::Plus3::Disk::Track.new(0_u8, 0_u8, 2_u8, 0x4E_u8, 0xE5_u8, [sector1, sector2])
  tracks = {} of Tuple(UInt8, UInt8) => Spectrum::Disk::Plus3::Disk::Track
  tracks[{0_u8, 0_u8}] = track
  disk = Spectrum::Disk::Plus3::Disk.new(1_u8, 1_u8, tracks, write_protected: true)
  fdc = Spectrum::Disk::Plus3::Plus3Fdc.new
  fdc.disk = disk
  fdc
end
