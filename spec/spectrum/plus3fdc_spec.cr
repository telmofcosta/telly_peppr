require "spec"
require "../../src/spectrum"

private alias Fdc = Spectrum::Disk::Plus3::Plus3Fdc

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
    it "returns only ST0=0x80 (invalid) with no pending seek" do
      fdc = Spectrum::Disk::Plus3::Plus3Fdc.new
      fdc.write_data(0x08_u8)
      fdc.msr.should eq(0xD0) # result phase
      fdc.read_data.should eq(0x80)
      fdc.msr.should eq(0x80) # back to idle, no PCN byte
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
      # Interrupt Status returns 0x80 (invalid) again, with no PCN.
      fdc.write_data(0x08_u8)
      fdc.read_data.should eq(0x80)
      fdc.msr.should eq(0x80)
    end
  end

  describe "Sense Drive Status (0x04)" do
    it "returns ST3 with TRK0 and WP set when at cylinder 0, no media" do
      fdc = Spectrum::Disk::Plus3::Plus3Fdc.new
      fdc.write_data(0x04_u8)
      fdc.msr.should eq(0x90)
      fdc.write_data(0x00_u8) # drive 0, head 0
      fdc.msr.should eq(0xD0)
      # Drive 0 + head 0 + TRK0 (cyl=0) + WP (an empty drive reads as protected) = 0x50. No READY (no
      # media, motor off). The two-sided bit is never set: on the +3 it shares its wire with WP.
      fdc.read_data.should eq(0x50)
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
      fdc.msr.should eq(0x80)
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

      # Result phase: the +3 never raises the terminal-count line, so a read through EOT ends with
      # IC=01 and ST1.EN. R stays at the last sector read.
      fdc.read_data.should eq(0x40) # ST0 (IC=01)
      fdc.read_data.should eq(0x80) # ST1 (EN)
      fdc.read_data.should eq(0x00) # ST2
      fdc.read_data.should eq(0x00) # C
      fdc.read_data.should eq(0x00) # H
      fdc.read_data.should eq(0x02) # R = last sector read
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
      st0.should eq(0x40)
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

  describe "Read Data details" do
    # Command bytes: opcode, HUS, C, H, R, N, EOT, GPL, DTL.
    read = ->(fdc : Fdc, opcode : UInt8, c : UInt8, h : UInt8, r : UInt8, n : UInt8, eot : UInt8, dtl : UInt8) do
      [opcode, 0x00_u8, c, h, r, n, eot, 0x2A_u8, dtl].each { |byte| fdc.write_data(byte) }
    end
    drain = ->(fdc : Fdc) do
      result = [] of UInt8
      while fdc.msr == 0xF0 || fdc.msr == 0xD0
        result << fdc.read_data
      end
      result
    end

    it "reads the track under the head, not the one the command names, and reports a wrong cylinder" do
      fdc = make_fdc_with_disk
      fdc.motor = true
      read.call(fdc, 0x06_u8, 5_u8, 0_u8, 1_u8, 2_u8, 1_u8, 0xFF_u8) # C=5 asked, ID says 0
      result = drain.call(fdc)
      result.should eq([0x40_u8, 0x04_u8, 0x10_u8, 5_u8, 0_u8, 1_u8, 2_u8]) # ND, WC
    end

    it "reports a bad cylinder when the ID says 0xFF" do
      sector = Spectrum::Disk::Plus3::Disk::Sector.new(0xFF_u8, 0_u8, 1_u8, 2_u8, 0_u8, 0_u8, Bytes.new(512, 1_u8))
      fdc = fdc_with([sector])
      read.call(fdc, 0x06_u8, 0_u8, 0_u8, 1_u8, 2_u8, 1_u8, 0xFF_u8)
      drain.call(fdc)[2].should eq(0x12_u8) # WC | BC
    end

    it "does not find a sector whose size code differs from N" do
      fdc = make_fdc_with_disk
      fdc.motor = true
      read.call(fdc, 0x06_u8, 0_u8, 0_u8, 1_u8, 1_u8, 1_u8, 0xFF_u8)
      drain.call(fdc)[1].should eq(0x04_u8)
    end

    it "reports no data and a missing address mark on an absent track" do
      fdc = make_fdc_with_disk
      fdc.motor = true
      fdc.write_data(0x0F_u8); fdc.write_data(0x00_u8); fdc.write_data(0x07_u8) # seek to cylinder 7
      read.call(fdc, 0x06_u8, 7_u8, 0_u8, 1_u8, 2_u8, 1_u8, 0xFF_u8)
      drain.call(fdc)[1].should eq(0x05_u8)
    end

    it "reads a deleted sector with a control mark and ends, when SK is clear" do
      deleted = Spectrum::Disk::Plus3::Disk::Sector.new(0_u8, 0_u8, 1_u8, 2_u8, 0_u8, 0x40_u8, Bytes.new(512, 7_u8))
      normal = Spectrum::Disk::Plus3::Disk::Sector.new(0_u8, 0_u8, 2_u8, 2_u8, 0_u8, 0_u8, Bytes.new(512, 8_u8))
      fdc = fdc_with([deleted, normal])
      read.call(fdc, 0x06_u8, 0_u8, 0_u8, 1_u8, 2_u8, 2_u8, 0xFF_u8)
      result = drain.call(fdc)
      result.size.should eq(512 + 7) # the deleted sector only, then the result
      result[512, 7].should eq([0x40_u8, 0x00_u8, 0x40_u8, 0_u8, 0_u8, 1_u8, 2_u8])
    end

    it "skips a deleted sector when SK is set" do
      deleted = Spectrum::Disk::Plus3::Disk::Sector.new(0_u8, 0_u8, 1_u8, 2_u8, 0_u8, 0x40_u8, Bytes.new(512, 7_u8))
      normal = Spectrum::Disk::Plus3::Disk::Sector.new(0_u8, 0_u8, 2_u8, 2_u8, 0_u8, 0_u8, Bytes.new(512, 8_u8))
      fdc = fdc_with([deleted, normal])
      read.call(fdc, 0x26_u8, 0_u8, 0_u8, 1_u8, 2_u8, 2_u8, 0xFF_u8) # Read Data + SK
      result = drain.call(fdc)
      result[0, 512].all?(8_u8).should be_true
      result[512 + 2].should eq(0x40_u8) # ST2 control mark
    end

    it "reads a deleted sector with Read Deleted Data" do
      deleted = Spectrum::Disk::Plus3::Disk::Sector.new(0_u8, 0_u8, 1_u8, 2_u8, 0_u8, 0x40_u8, Bytes.new(512, 7_u8))
      fdc = fdc_with([deleted])
      read.call(fdc, 0x0C_u8, 0_u8, 0_u8, 1_u8, 2_u8, 1_u8, 0xFF_u8)
      result = drain.call(fdc)
      result[0, 512].all?(7_u8).should be_true
      result[512, 3].should eq([0x40_u8, 0x80_u8, 0x00_u8]) # EN, no control mark
    end

    it "ends a read of an ID whose CRC is wrong as a sector not found" do
      bad = Spectrum::Disk::Plus3::Disk::Sector.new(0_u8, 0_u8, 1_u8, 2_u8, 0x20_u8, 0_u8, Bytes.new(512, 7_u8))
      fdc = fdc_with([bad])
      read.call(fdc, 0x06_u8, 0_u8, 0_u8, 1_u8, 2_u8, 1_u8, 0xFF_u8)
      drain.call(fdc)[1].should eq(0x24_u8) # DE | ND
    end

    it "delivers the data of a data CRC error and reports it" do
      bad = Spectrum::Disk::Plus3::Disk::Sector.new(0_u8, 0_u8, 1_u8, 2_u8, 0x20_u8, 0x20_u8, Bytes.new(512, 7_u8))
      fdc = fdc_with([bad])
      read.call(fdc, 0x06_u8, 0_u8, 0_u8, 1_u8, 2_u8, 1_u8, 0xFF_u8)
      result = drain.call(fdc)
      result.size.should eq(512 + 7)
      result[512, 3].should eq([0x40_u8, 0x20_u8, 0x20_u8])
    end

    it "ignores the other bits of a sector's stored ST1 and ST2" do
      odd = Spectrum::Disk::Plus3::Disk::Sector.new(0_u8, 0_u8, 1_u8, 2_u8, 0x80_u8, 0x01_u8, Bytes.new(512, 7_u8))
      fdc = fdc_with([odd])
      read.call(fdc, 0x06_u8, 0_u8, 0_u8, 1_u8, 2_u8, 1_u8, 0xFF_u8)
      drain.call(fdc)[512, 3].should eq([0x40_u8, 0x80_u8, 0x00_u8]) # only EN
    end

    it "ends at once on a sector with no data" do
      empty = Spectrum::Disk::Plus3::Disk::Sector.new(0_u8, 0_u8, 1_u8, 2_u8, 0_u8, 0_u8, Bytes.empty)
      fdc = fdc_with([empty])
      read.call(fdc, 0x06_u8, 0_u8, 0_u8, 1_u8, 2_u8, 1_u8, 0xFF_u8)
      fdc.msr.should eq(0xD0)
      drain.call(fdc)[0].should eq(0x40_u8)
    end

    it "delivers one copy of a sector that holds several" do
      copies = Spectrum::Disk::Plus3::Disk::Sector.new(0_u8, 0_u8, 1_u8, 2_u8, 0_u8, 0_u8,
        Bytes.new(512, 1_u8) + Bytes.new(512, 2_u8))
      fdc = fdc_with([copies])
      read.call(fdc, 0x06_u8, 0_u8, 0_u8, 1_u8, 2_u8, 1_u8, 0xFF_u8)
      result = drain.call(fdc)
      result.size.should eq(512 + 7)
      result[0, 512].all?(1_u8).should be_true
    end

    it "pads a sector that holds fewer bytes than its size" do
      short = Spectrum::Disk::Plus3::Disk::Sector.new(0_u8, 0_u8, 1_u8, 2_u8, 0_u8, 0_u8, Bytes.new(100, 9_u8))
      fdc = fdc_with([short])
      read.call(fdc, 0x06_u8, 0_u8, 0_u8, 1_u8, 2_u8, 1_u8, 0xFF_u8)
      result = drain.call(fdc)
      result.size.should eq(512 + 7)
      result[99].should eq(9_u8)
      result[100].should eq(0_u8)
    end

    it "reads only DTL bytes when N is 0 and DTL is below 128" do
      sector = Spectrum::Disk::Plus3::Disk::Sector.new(0_u8, 0_u8, 1_u8, 0_u8, 0_u8, 0_u8, Bytes.new(128, 3_u8))
      fdc = fdc_with([sector])
      read.call(fdc, 0x06_u8, 0_u8, 0_u8, 1_u8, 0_u8, 1_u8, 16_u8)
      drain.call(fdc).size.should eq(16 + 7)
    end

    it "goes on with side 1 at EOT when MT is set" do
      side0 = Spectrum::Disk::Plus3::Disk::Sector.new(0_u8, 0_u8, 1_u8, 2_u8, 0_u8, 0_u8, Bytes.new(512, 1_u8))
      side1 = Spectrum::Disk::Plus3::Disk::Sector.new(0_u8, 1_u8, 1_u8, 2_u8, 0_u8, 0_u8, Bytes.new(512, 2_u8))
      tracks = {} of Tuple(UInt8, UInt8) => Spectrum::Disk::Plus3::Disk::Track
      tracks[{0_u8, 0_u8}] = Spectrum::Disk::Plus3::Disk::Track.new(0_u8, 0_u8, 2_u8, 0x4E_u8, 0xE5_u8, [side0])
      tracks[{0_u8, 1_u8}] = Spectrum::Disk::Plus3::Disk::Track.new(0_u8, 1_u8, 2_u8, 0x4E_u8, 0xE5_u8, [side1])
      fdc = Spectrum::Disk::Plus3::Plus3Fdc.new
      fdc.disk = Spectrum::Disk::Plus3::Disk.new(1_u8, 2_u8, tracks, write_protected: true)
      fdc.motor = true
      read.call(fdc, 0x86_u8, 0_u8, 0_u8, 1_u8, 2_u8, 1_u8, 0xFF_u8) # Read Data + MT
      result = drain.call(fdc)
      result[0, 512].all?(1_u8).should be_true
      result[512, 512].all?(2_u8).should be_true
      result[1024, 7].should eq([0x44_u8, 0x80_u8, 0x00_u8, 0_u8, 1_u8, 1_u8, 2_u8])
    end
  end

  describe "commands that do not transfer" do
    it "refuses Write Data as not writable and takes all nine bytes" do
      fdc = make_fdc_with_disk
      fdc.motor = true
      [0x05_u8, 0x00_u8, 0_u8, 0_u8, 1_u8, 2_u8, 1_u8, 0x2A_u8, 0xFF_u8].each { |byte| fdc.write_data(byte) }
      fdc.msr.should eq(0xD0)
      Array.new(7) { fdc.read_data }.should eq([0x40_u8, 0x02_u8, 0_u8, 0_u8, 0_u8, 1_u8, 2_u8])
      fdc.msr.should eq(0x80)
    end

    it "refuses Format Track as not writable and takes all six bytes" do
      fdc = make_fdc_with_disk
      fdc.motor = true
      [0x4D_u8, 0x00_u8, 2_u8, 9_u8, 0x2A_u8, 0xE5_u8].each { |byte| fdc.write_data(byte) }
      fdc.msr.should eq(0xD0)
      Array.new(7) { fdc.read_data }.should eq([0x40_u8, 0x02_u8, 0_u8, 0_u8, 0_u8, 0_u8, 2_u8])
    end

    it "takes the whole Read Track and Scan commands and ends them with no data" do
      {0x02_u8, 0x11_u8, 0x19_u8, 0x1D_u8}.each do |opcode|
        fdc = make_fdc_with_disk
        fdc.motor = true
        [opcode, 0x00_u8, 0_u8, 0_u8, 1_u8, 2_u8, 1_u8, 0x2A_u8, 0xFF_u8].each { |byte| fdc.write_data(byte) }
        fdc.msr.should eq(0xD0)
        fdc.read_data.should eq(0x40_u8)
        fdc.read_data.should eq(0x04_u8)
      end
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

# Builds a 1-cyl 1-head disk with the given sectors on track 0, motor not yet on.
private def fdc_with(sectors : Array(Spectrum::Disk::Plus3::Disk::Sector)) : Spectrum::Disk::Plus3::Plus3Fdc
  track = Spectrum::Disk::Plus3::Disk::Track.new(0_u8, 0_u8, 2_u8, 0x4E_u8, 0xE5_u8, sectors)
  tracks = {} of Tuple(UInt8, UInt8) => Spectrum::Disk::Plus3::Disk::Track
  tracks[{0_u8, 0_u8}] = track
  fdc = Spectrum::Disk::Plus3::Plus3Fdc.new
  fdc.disk = Spectrum::Disk::Plus3::Disk.new(1_u8, 1_u8, tracks, write_protected: true)
  fdc.motor = true
  fdc
end
