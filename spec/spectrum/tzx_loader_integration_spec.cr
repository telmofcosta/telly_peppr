require "spec"
require "../../src/spectrum"

describe "TZX loader detection integration" do
  # End-to-end wiring: a TZX block whose payload contains the BleepLoad Z80
  # fingerprint (DB FE 1F 00 - IN A,($FE) / RRA / NOP) should be detected by
  # the TZX parser and surfaced on the resulting TapeSegment. This test
  # constructs the smallest TZX that triggers detection; loader-rule
  # correctness in isolation is covered by loader_detector_spec.cr.
  it "surfaces detected loader on a segment" do
    # Standard-Speed Data block (ID 0x10) carrying the BleepLoad signature.
    payload = Bytes[0xFF_u8, 0xDB_u8, 0xFE_u8, 0x1F_u8, 0x00_u8, 0x24_u8] # flag, IN A,(FE), RRA, NOP, checksum
    tzx_bytes = IO::Memory.new
    tzx_bytes.write("ZXTape!\x1A".to_slice)
    tzx_bytes.write_byte(1_u8)
    tzx_bytes.write_byte(20_u8)
    tzx_bytes.write_byte(0x10_u8)                                        # block ID
    tzx_bytes.write_byte(0xE8_u8); tzx_bytes.write_byte(0x03_u8)         # 1000ms pause
    tzx_bytes.write_byte(payload.size.to_u8); tzx_bytes.write_byte(0_u8) # length LE
    tzx_bytes.write(payload)

    tmp = File.tempfile("bleep_test", ".tzx") { |file| file.write(tzx_bytes.to_slice) }
    begin
      tape = Spectrum::Tape::TzxFile.load(tmp.path)
      tape.segments.compact_map(&.loader_name).should contain("BleepLoad")
    ensure
      tmp.delete
    end
  end

  it "segment structure includes loader_name field" do
    seg = Spectrum::Tape::Segment.new("Test", 0x10_u8, 0, 100, 256, "SpeedLock 7")
    seg.loader_name.should eq("SpeedLock 7")

    seg_no_loader = Spectrum::Tape::Segment.new("Test", 0x10_u8, 0, 100, 256)
    seg_no_loader.loader_name.should be_nil
  end
end
