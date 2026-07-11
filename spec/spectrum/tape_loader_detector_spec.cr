require "spec"
require "../../src/spectrum"

describe Spectrum::Tape::LoaderDetector do
  describe "#detect" do
    it "detects SpeedLock by Z80 fingerprint" do
      # RRA (0x1F) followed by XOR C (0xA9) = SpeedLock
      data = Bytes[0xDB, 0xFE, 0x1F, 0xA9, 0x00]
      Spectrum::Tape::LoaderDetector.detect(data).should eq("SpeedLock")
    end

    it "detects BleepLoad by Z80 fingerprint" do
      # RRA (0x1F) followed by NOP (0x00) = BleepLoad
      data = Bytes[0xDB, 0xFE, 0x1F, 0x00, 0xC8]
      Spectrum::Tape::LoaderDetector.detect(data).should eq("BleepLoad")
    end

    it "detects Paul Owens by Z80 fingerprint" do
      # RRA (0x1F) followed by RET Z (0xC8) = Paul Owens
      data = Bytes[0xDB, 0xFE, 0x1F, 0xC8, 0x00]
      Spectrum::Tape::LoaderDetector.detect(data).should eq("Paul Owens")
    end

    it "detects Digital Integration by DEC B pattern" do
      # DEC B (0x05) + IN A,(0xFE) = Digital Integration
      data = Bytes[0x05, 0xDB, 0xFE, 0x00, 0x00]
      Spectrum::Tape::LoaderDetector.detect(data).should eq("Digital Integration")
    end

    it "detects SpeedLock 7 by string scan" do
      data = "SpeedLock 7".to_slice + Bytes[0x00, 0x00]
      Spectrum::Tape::LoaderDetector.detect(data).should eq("SpeedLock 7")
    end

    it "detects BleepLoad by string scan" do
      data = "Rewind to start".to_slice
      Spectrum::Tape::LoaderDetector.detect(data).should eq("BleepLoad")
    end

    it "returns nil for unrecognized data" do
      data = Bytes[0x00, 0x00, 0x00, 0x00]
      Spectrum::Tape::LoaderDetector.detect(data).should be_nil
    end

    it "returns nil for empty data" do
      data = Bytes[]
      Spectrum::Tape::LoaderDetector.detect(data).should be_nil
    end
  end

  describe "#detect_from_text" do
    it "detects SpeedLock 4 from a Group Start name" do
      Spectrum::Tape::LoaderDetector.detect_from_text("SpeedLock 4 Block 1").should eq("SpeedLock 4")
    end

    it "detects ARNOLD from text" do
      Spectrum::Tape::LoaderDetector.detect_from_text("ARNOLD Protection System")
        .should eq("ARNOLD Protection System")
    end

    it "does not match ARNOLD on generic 'protection system'" do
      # 'Protection System' alone is too generic - must contain 'arnold' or
      # 'paul owens'/'ocean' for the legacy Paul Owens fallback.
      Spectrum::Tape::LoaderDetector.detect_from_text("Some Protection System").should be_nil
    end

    it "detects Flash Loader from 'Flashload'" do
      Spectrum::Tape::LoaderDetector.detect_from_text("Flashload").should eq("Flash Loader")
    end

    it "returns nil for empty text" do
      Spectrum::Tape::LoaderDetector.detect_from_text("").should be_nil
    end

    it "returns nil for unrecognised text" do
      Spectrum::Tape::LoaderDetector.detect_from_text("Just a publisher").should be_nil
    end
  end
end
