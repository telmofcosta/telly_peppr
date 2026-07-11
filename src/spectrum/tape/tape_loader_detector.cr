# Tape loader detection - implements layers 2 and 3 from tape-loader-detection.md.
#
# Layer 2: raw string scan for known ASCII fingerprints in block data.
# Layer 3: Z80 byte fingerprinting of the LD-SAMPLE inner loop.
module Spectrum::Tape::LoaderDetector
  # Returns a loader name if the raw block bytes contain a known fingerprint.
  def self.detect(data : Bytes) : String?
    detect_by_string(data) || detect_by_z80(data)
  end

  # Returns a loader name if the given text (e.g. Group Start name, Archive
  # Info field, Text Description) contains a known string fingerprint.
  def self.detect_from_text(text : String) : String?
    return nil if text.empty?
    match_loader_string(text.downcase)
  end

  private def self.detect_by_string(data : Bytes) : String?
    return nil if data.empty?
    match_loader_string(String.new(data).downcase)
  end

  # ameba:disable Metrics/CyclomaticComplexity
  private def self.match_loader_string(s : String) : String?
    case
    when s.includes?("speedlock 7") || s.includes?("speed lock 7")
      "SpeedLock 7"
    when s.includes?("speedlock 6") || s.includes?("speed lock 6")
      "SpeedLock 6"
    when s.includes?("speedlock 5") || s.includes?("speed lock 5")
      "SpeedLock 5"
    when s.includes?("speedlock 4") || s.includes?("speed lock 4")
      "SpeedLock 4"
    when s.includes?("speedlock 3.5")
      "SpeedLock 3.5"
    when s.includes?("speedlock 3") || s.includes?("speed lock 3")
      "SpeedLock 3"
    when s.includes?("speedlock 2.5")
      "SpeedLock 2.5"
    when s.includes?("speedlock 2") || s.includes?("speed lock 2")
      "SpeedLock 2"
    when s.includes?("speedlock 1") || s.includes?("speed lock 1")
      "SpeedLock 1"
    when s.includes?("speedlock") || s.includes?("speed lock")
      "SpeedLock"
    when s.includes?("bleepload") || s.includes?("bleep load") ||
      s.includes?("rewind to") || s.includes?("bleepload trigger")
      "BleepLoad"
    when s.includes?("arnold")
      "ARNOLD Protection System"
    when s.includes?("paul owens") ||
      (s.includes?("protection system") && s.includes?("ocean")) ||
      s.includes?("ocean software")
      "Paul Owens"
    when s.includes?("alkatraz 2")
      "Alkatraz 2"
    when s.includes?("alkatraz")
      "Alkatraz"
    when s.includes?("dinaload") || s.includes?("dina load")
      "Dinaload"
    when s.includes?("dinamic")
      "Dinamic"
    when s.includes?("poliload") || s.includes?("poli load")
      "Poliload"
    when s.includes?("search loader") || s.includes?("d.g.cooke")
      "Search Loader"
    when s.includes?("power-load") || s.includes?("powerload")
      "Power-Load"
    when s.includes?("cyberlode 1.1")
      "Cyberlode 1.1"
    when s.includes?("cyberlode")
      "Cyberlode"
    when s.includes?("softlock") || s.includes?("softlok")
      "SoftLock"
    when s.includes?("flash loader") || s.includes?("flashload") ||
      s.includes?("flash load")
      "Flash Loader"
    when s.includes?("slowload") || s.includes?("hewson load")
      "Hewson Slowload"
    when s.includes?("uni-load") || s.includes?("uniload") ||
      s.includes?("uni load")
      "Elite Uni-Loader"
    when s.includes?("excelerator")
      "Excelerator"
    when s.includes?("zydroload")
      "Zydroload"
    when s.includes?("injectaload")
      "Injectaload"
    when s.includes?("chromoload 2")
      "Chromoload 2"
    when s.includes?("chromoload")
      "Chromoload"
    when s.includes?("haxpoc")
      "Haxpoc-Lock"
    when s.includes?("zetaload") || s.includes?("zeta load")
      "ZetaLoad"
    when s.includes?("novaload") || s.includes?("nova load")
      "Novaload"
    when s.includes?("multiload") || s.includes?("multi load")
      "Multiload"
    when s.includes?("jet-load") || s.includes?("jetload")
      "Jet-Load"
    when s.includes?("digital integration")
      "Digital Integration"
    when s.includes?("ftl loader")
      "FTL"
    end
  end

  # ameba:disable Metrics/CyclomaticComplexity
  private def self.detect_by_z80(data : Bytes) : String?
    return nil if data.size < 4

    i = 0
    while i < data.size - 3
      if data[i] == 0xDB_u8 && data[i + 1] == 0xFE_u8 && data[i + 2] == 0x1F_u8
        case data[i + 3]
        when 0xA9_u8 then return "SpeedLock"
        when 0x00_u8 then return "BleepLoad"
        when 0xC8_u8 then return "Paul Owens"
        when 0xA7_u8 then return "Microsphere"
        end
      end

      if data[i] == 0x05_u8 && i + 3 < data.size &&
         data[i + 1] == 0xDB_u8 && data[i + 2] == 0xFE_u8
        return "Digital Integration"
      end

      i += 1
    end
    nil
  end
end
