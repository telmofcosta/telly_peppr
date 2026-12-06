# Inspects a snapshot file just enough to identify which Spectrum machine
# it was taken on. Used by the CLI to auto-pick a machine when --machine is
# omitted, and by the runtime loader to refuse loading a snapshot into the
# wrong machine.
#
# Different formats carry different precision:
#
#   .sna 49179 bytes        - 48K exactly.
#   .sna 131103/147487 bytes - 128K family (cannot distinguish 128k/+2/+2A/+3/Pentagon).
#   .z80 v1 (PC != 0)        - 48K exactly.
#   .z80 v2/v3               - hardware mode byte identifies the machine.
#   .szx                     - machine_id byte identifies the machine.
#   .ezx                     - paging locked: 48K; otherwise 128K / +2.
#   .dsk                     - +3 / +2A class.
#   .trd / .scl              - Pentagon (default) or ZX-Poly.
#   .zxp                     - ZX-Poly.
#   .tap / .tzx              - no machine info (any machine accepted).
#
# Hardware-identical pairs (128K & +2; +2A & +3) are treated as
# interchangeable in the compatibility check - either machine can load the
# other's snapshots since the RAM/registers / ULA are identical and only
# the ROM differs.
module Spectrum::Snapshot::Detect
  # Result of inspecting a snapshot file. `accepted` is every machine model
  # string that can correctly load the file; `default` is the model used
  # when --machine is omitted.
  struct MachineMatch
    getter accepted : Array(String)
    getter default : String

    def initialize(@accepted : Array(String), @default : String)
    end

    def compatible?(model : String) : Bool
      @accepted.includes?(model)
    end
  end

  # 128K and +2 share identical hardware. Snapshots from one load fine on
  # the other - only the ROM differs.
  MATCH_128K_FAMILY = ["128k", "+2"]

  # +2A and +3 also share identical hardware (the only difference is the
  # FDC: present on +3, stubbed on +2A).
  MATCH_PLUS3_FAMILY = ["+2A", "+3"]

  # Machines with a Beta Disk interface, for .trd and .scl.
  MATCH_BETA_DISK = ["pentagon", "zxpoly"]

  # The 131103/147487-byte .sna variant cannot identify which 128K-family
  # machine it was taken on - all five accept it.
  MATCH_128K_AMBIGUOUS = ["128k", "+2", "+2A", "+3", "pentagon"]

  # Returns the machine match for the given file path, or nil if the file
  # carries no machine information (tape, unknown extension, missing file).
  def self.detect(path : String) : MachineMatch?
    ext = path.downcase
    case
    when ext.ends_with?(".sna") then detect_sna(path)
    when ext.ends_with?(".z80") then detect_z80(path)
    when ext.ends_with?(".szx") then detect_szx(path)
    when ext.ends_with?(".ezx") then detect_ezx(path)
    when ext.ends_with?(".rzx") then detect_rzx(path)
    when ext.ends_with?(".dsk") then MachineMatch.new(MATCH_PLUS3_FAMILY, "+3")
    when ext.ends_with?(".trd") then MachineMatch.new(MATCH_BETA_DISK, "pentagon")
    when ext.ends_with?(".scl") then MachineMatch.new(MATCH_BETA_DISK, "pentagon")
    when ext.ends_with?(".zxp") then MachineMatch.new(["zxpoly"], "zxpoly")
    end # .tap, .tzx or an unknown extension: nil
  rescue File::NotFoundError
    nil
  end

  # Returns the machine model to boot, given an explicit --machine flag (or
  # nil if omitted), the persisted-config default, and an optional snapshot
  # path. Implements the four cases described in the user-facing docs:
  #
  #   1. No flag, no snapshot         - use config_default.
  #   2. Flag only                    - use the flag.
  #   3. Snapshot only                - infer from snapshot (fall back to
  #                                     config_default if the snapshot
  #                                     carries no machine info).
  #   4. Both flag and snapshot       - if compatible, use the flag;
  #                                     otherwise raise.
  def self.resolve_machine(flag : String?,
                           config_default : String,
                           snapshot_path : String?) : String
    detected = snapshot_path ? detect(snapshot_path) : nil

    if flag && detected && !detected.compatible?(flag)
      raise ArgumentError.new(
        "snapshot machine #{format_accepted(detected)} is incompatible with " \
        "--machine #{flag}. Omit --machine to auto-detect, or pass one of " \
        "#{detected.accepted.join(", ")}.")
    end

    flag || detected.try(&.default) || config_default
  end

  private def self.format_accepted(m : MachineMatch) : String
    m.accepted.size == 1 ? m.accepted[0] : "#{m.accepted.first} (accepts #{m.accepted.join(", ")})"
  end

  # --- Format-specific detection ---

  private def self.detect_sna(path : String) : MachineMatch?
    size = File.size(path)
    case size
    when Spectrum::Snapshot::SnaFile::SNA_48K_SIZE
      MachineMatch.new(["48k"], "48k")
    when Spectrum::Snapshot::SnaFile::SNA_128K_SIZE_5, Spectrum::Snapshot::SnaFile::SNA_128K_SIZE_6
      MachineMatch.new(MATCH_128K_AMBIGUOUS, "128k")
    end
  end

  # An EmuZWin package keeps the 128K paging-lock flag: set for the 48K
  # games, clear for the 128K ones. Nil when the file is not a valid package.
  private def self.detect_ezx(path : String) : MachineMatch?
    image = Spectrum::Spec256::Ezx.unpack(File.read(path).to_slice)
    return if image.size < Spectrum::Spec256::Ezx::FIXED_SIZE
    if image[Spectrum::Spec256::Ezx::LOCK_AT] != 0
      MachineMatch.new(["48k"], "48k")
    else
      MachineMatch.new(MATCH_128K_FAMILY, "128k")
    end
  rescue ArgumentError
    nil
  end

  private def self.detect_z80(path : String) : MachineMatch?
    File.open(path) do |io|
      header = Bytes.new(35)
      n = io.read(header)
      detect_z80_bytes(header[0, n])
    end
  end

  # Same as `detect_z80` but operates on an in-memory header. Used when the
  # .z80 snapshot is embedded inside another container (e.g. RZX).
  def self.detect_z80_bytes(bytes : Bytes) : MachineMatch?
    return if bytes.size < 30

    # v1: PC at offset 6-7 is non-zero.
    pc = bytes[6].to_u16 | (bytes[7].to_u16 << 8)
    return MachineMatch.new(["48k"], "48k") if pc != 0

    return if bytes.size < 35
    ext_len = bytes[30].to_u16 | (bytes[31].to_u16 << 8)
    classify_z80(ext_len, bytes[34])
  end

  private def self.classify_z80(ext_len : UInt16, hw_mode : UInt8) : MachineMatch?
    if ext_len == 23 # v2
      case hw_mode
      when 0, 1, 2 then MachineMatch.new(["48k"], "48k")
      when 3, 4    then MachineMatch.new(MATCH_128K_FAMILY, "128k")
      end
    else # v3+
      case hw_mode
      when 0, 1, 2, 3 then MachineMatch.new(["48k"], "48k")
      when 4, 5, 6    then MachineMatch.new(MATCH_128K_FAMILY, "128k")
      when 12         then MachineMatch.new(MATCH_128K_FAMILY, "+2")
      when 7          then MachineMatch.new(MATCH_PLUS3_FAMILY, "+3")
      when 13         then MachineMatch.new(MATCH_PLUS3_FAMILY, "+2A")
      when 9          then MachineMatch.new(["pentagon"], "pentagon")
      end
    end
  end

  private def self.detect_szx(path : String) : MachineMatch?
    File.open(path) do |io|
      header = Bytes.new(8)
      return if io.read(header) != 8
      detect_szx_bytes(header)
    end
  end

  # Same as `detect_szx` but operates on an in-memory header. Used when the
  # .szx snapshot is embedded inside another container (e.g. RZX).
  def self.detect_szx_bytes(bytes : Bytes) : MachineMatch?
    return if bytes.size < 8
    return unless bytes[0, 4] == Spectrum::Snapshot::SzxFile::MAGIC

    case bytes[6]
    when Spectrum::Snapshot::SzxFile::MACHINE_48K
      MachineMatch.new(["48k"], "48k")
    when Spectrum::Snapshot::SzxFile::MACHINE_128K
      MachineMatch.new(MATCH_128K_FAMILY, "128k")
    when Spectrum::Snapshot::SzxFile::MACHINE_PLUS2
      MachineMatch.new(MATCH_128K_FAMILY, "+2")
    when Spectrum::Snapshot::SzxFile::MACHINE_PLUS2A
      MachineMatch.new(MATCH_PLUS3_FAMILY, "+2A")
    when Spectrum::Snapshot::SzxFile::MACHINE_PLUS3
      MachineMatch.new(MATCH_PLUS3_FAMILY, "+3")
    when Spectrum::Snapshot::SzxFile::MACHINE_PENTAGON
      MachineMatch.new(["pentagon"], "pentagon")
    end
  end

  # Inspects the embedded snapshot in a .rzx file. Returns the machine match
  # for that snapshot's extension - or nil if the file has no decodable
  # snapshot block (e.g. external-data references, malformed RZX).
  private def self.detect_rzx(path : String) : MachineMatch?
    recording = Spectrum::Rzx::RzxFile.load(path)
    snapshot = recording.snapshot
    case snapshot.ext
    when "Z80" then detect_z80_bytes(snapshot.bytes)
    when "SZX" then detect_szx_bytes(snapshot.bytes)
    end
  rescue ArgumentError
    nil
  end
end
