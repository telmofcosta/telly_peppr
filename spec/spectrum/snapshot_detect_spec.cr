require "spec"
require "../../src/spectrum"

# Helpers to build a minimal v2/v3 .z80 header so detect doesn't need to load
# a full snapshot. The detector only reads the first 35 bytes.
private def write_z80_header(file : File, ext_len : UInt16, hw_mode : UInt8) : Nil
  hdr = Bytes.new(30, 0_u8)
  # PC = 0 marks v2/v3 (offsets 6-7).
  file.write(hdr)
  ext = Bytes.new(5, 0_u8)
  ext[0] = (ext_len & 0xFF).to_u8
  ext[1] = ((ext_len >> 8) & 0xFF).to_u8
  # ext[2-3] = PC; ext[4] = hw_mode
  ext[4] = hw_mode
  file.write(ext)
end

private def write_szx_header(file : File, machine_id : UInt8) : Nil
  hdr = Bytes[
    0x5A_u8, 0x58_u8, 0x53_u8, 0x54_u8, # "ZXST"
    1_u8, 4_u8, machine_id, 0_u8,
  ]
  file.write(hdr)
end

describe Spectrum::Snapshot::Detect do
  describe "detect(.sna)" do
    it "identifies 49179-byte file as 48K" do
      tmp = File.tempfile("d", ".sna") { |file| file.write(Bytes.new(Spectrum::Snapshot::SnaFile::SNA_48K_SIZE, 0_u8)) }
      begin
        m = Spectrum::Snapshot::Detect.detect(tmp.path).not_nil!
        m.accepted.should eq(["48k"])
        m.default.should eq("48k")
      ensure
        tmp.delete
      end
    end

    it "identifies 131103-byte file as 128K-family (ambiguous)" do
      tmp = File.tempfile("d", ".sna") do |file|
        file.write(Bytes.new(Spectrum::Snapshot::SnaFile::SNA_128K_SIZE_5, 0_u8))
      end
      begin
        m = Spectrum::Snapshot::Detect.detect(tmp.path).not_nil!
        m.accepted.should eq(Spectrum::Snapshot::Detect::MATCH_128K_AMBIGUOUS)
        m.default.should eq("128k")
      ensure
        tmp.delete
      end
    end

    it "returns nil for wrong-size .sna" do
      tmp = File.tempfile("d", ".sna") { |file| file.write(Bytes.new(1000, 0_u8)) }
      begin
        Spectrum::Snapshot::Detect.detect(tmp.path).should be_nil
      ensure
        tmp.delete
      end
    end
  end

  describe "detect(.z80)" do
    it "v1 (PC != 0) -> 48K" do
      tmp = File.tempfile("d", ".z80") do |file|
        hdr = Bytes.new(30, 0_u8)
        hdr[6] = 0x01_u8 # PC low != 0 -> v1
        file.write(hdr)
      end
      begin
        Spectrum::Snapshot::Detect.detect(tmp.path).not_nil!.default.should eq("48k")
      ensure
        tmp.delete
      end
    end

    it "v3 hw_mode 4 -> 128K family" do
      tmp = File.tempfile("d", ".z80") { |file| write_z80_header(file, 54_u16, 4_u8) }
      begin
        m = Spectrum::Snapshot::Detect.detect(tmp.path).not_nil!
        m.accepted.should eq(Spectrum::Snapshot::Detect::MATCH_128K_FAMILY)
        m.default.should eq("128k")
      ensure
        tmp.delete
      end
    end

    it "v3 hw_mode 12 -> +2" do
      tmp = File.tempfile("d", ".z80") { |file| write_z80_header(file, 54_u16, 12_u8) }
      begin
        Spectrum::Snapshot::Detect.detect(tmp.path).not_nil!.default.should eq("+2")
      ensure
        tmp.delete
      end
    end

    it "v3 hw_mode 7 -> +3 family" do
      tmp = File.tempfile("d", ".z80") { |file| write_z80_header(file, 54_u16, 7_u8) }
      begin
        m = Spectrum::Snapshot::Detect.detect(tmp.path).not_nil!
        m.accepted.should eq(Spectrum::Snapshot::Detect::MATCH_PLUS3_FAMILY)
        m.default.should eq("+3")
      ensure
        tmp.delete
      end
    end

    it "v3 hw_mode 9 -> Pentagon" do
      tmp = File.tempfile("d", ".z80") { |file| write_z80_header(file, 54_u16, 9_u8) }
      begin
        Spectrum::Snapshot::Detect.detect(tmp.path).not_nil!.default.should eq("pentagon")
      ensure
        tmp.delete
      end
    end
  end

  describe "detect(.szx)" do
    it "machine_id 1 -> 48K" do
      tmp = File.tempfile("d", ".szx") { |file| write_szx_header(file, Spectrum::Snapshot::SzxFile::MACHINE_48K) }
      begin
        Spectrum::Snapshot::Detect.detect(tmp.path).not_nil!.default.should eq("48k")
      ensure
        tmp.delete
      end
    end

    it "machine_id 4 -> +2A family" do
      tmp = File.tempfile("d", ".szx") { |file| write_szx_header(file, Spectrum::Snapshot::SzxFile::MACHINE_PLUS2A) }
      begin
        m = Spectrum::Snapshot::Detect.detect(tmp.path).not_nil!
        m.accepted.should eq(Spectrum::Snapshot::Detect::MATCH_PLUS3_FAMILY)
        m.default.should eq("+2A")
      ensure
        tmp.delete
      end
    end

    it "machine_id 7 -> Pentagon" do
      tmp = File.tempfile("d", ".szx") { |file| write_szx_header(file, Spectrum::Snapshot::SzxFile::MACHINE_PENTAGON) }
      begin
        Spectrum::Snapshot::Detect.detect(tmp.path).not_nil!.default.should eq("pentagon")
      ensure
        tmp.delete
      end
    end
  end

  describe "detect by extension" do
    it ".dsk -> +3 family" do
      tmp = File.tempfile("d", ".dsk") { |_| }
      begin
        m = Spectrum::Snapshot::Detect.detect(tmp.path).not_nil!
        m.accepted.should eq(Spectrum::Snapshot::Detect::MATCH_PLUS3_FAMILY)
        m.default.should eq("+3")
      ensure
        tmp.delete
      end
    end

    it ".trd -> Pentagon" do
      tmp = File.tempfile("d", ".trd") { |_| }
      begin
        Spectrum::Snapshot::Detect.detect(tmp.path).not_nil!.default.should eq("pentagon")
      ensure
        tmp.delete
      end
    end

    it ".scl -> Pentagon" do
      tmp = File.tempfile("d", ".scl") { |_| }
      begin
        Spectrum::Snapshot::Detect.detect(tmp.path).not_nil!.default.should eq("pentagon")
      ensure
        tmp.delete
      end
    end

    it ".tap -> nil (no machine info)" do
      tmp = File.tempfile("d", ".tap") { |_| }
      begin
        Spectrum::Snapshot::Detect.detect(tmp.path).should be_nil
      ensure
        tmp.delete
      end
    end
  end

  describe "resolve_machine" do
    it "case 1: no flag, no snapshot -> config default" do
      Spectrum::Snapshot::Detect.resolve_machine(nil, "+2A", nil).should eq("+2A")
    end

    it "case 2: only flag -> flag" do
      Spectrum::Snapshot::Detect.resolve_machine("pentagon", "48k", nil).should eq("pentagon")
    end

    it "case 3: only snapshot -> snapshot default" do
      tmp = File.tempfile("d", ".szx") { |file| write_szx_header(file, Spectrum::Snapshot::SzxFile::MACHINE_PENTAGON) }
      begin
        Spectrum::Snapshot::Detect.resolve_machine(nil, "48k", tmp.path).should eq("pentagon")
      ensure
        tmp.delete
      end
    end

    it "case 3 with unknown-info file: falls back to config" do
      tmp = File.tempfile("d", ".tap") { |_| }
      begin
        Spectrum::Snapshot::Detect.resolve_machine(nil, "128k", tmp.path).should eq("128k")
      ensure
        tmp.delete
      end
    end

    it "case 4 compatible: returns the flag" do
      tmp = File.tempfile("d", ".sna") do |file|
        file.write(Bytes.new(Spectrum::Snapshot::SnaFile::SNA_128K_SIZE_5, 0_u8))
      end
      begin
        # 128K SNA is family-ambiguous; pentagon is in the accepted set.
        Spectrum::Snapshot::Detect.resolve_machine("pentagon", "48k", tmp.path).should eq("pentagon")
      ensure
        tmp.delete
      end
    end

    it "case 4 incompatible: raises" do
      tmp = File.tempfile("d", ".szx") { |file| write_szx_header(file, Spectrum::Snapshot::SzxFile::MACHINE_48K) }
      begin
        expect_raises(ArgumentError, /incompatible/) do
          Spectrum::Snapshot::Detect.resolve_machine("pentagon", "48k", tmp.path)
        end
      ensure
        tmp.delete
      end
    end
  end
end
