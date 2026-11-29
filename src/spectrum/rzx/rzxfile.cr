# RZX input-recording parser.
#
# RZX is the standard ZX Spectrum input-recording format (Ramsoft, spec v0.13,
# 2 March 2005). An .rzx file is:
#
#   "RZX!" + major(1) + minor(1) + flags(4)
#   <block>*
#
# Each block: { id:u8, length:u32_le, payload[length-5] }. We care about three
# block IDs:
#
#   0x10  Creator info        : 20-byte ASCIIZ name + 2x WORD version + custom data
#   0x30  Snapshot            : flags(4) + ext"Z80\0"|"SZX\0"(4) + USL(4) + data[SL]
#                               flags b0 = External Data (descriptor only), b1 = zlib
#   0x80  Input recording     : NF(4) + reserved(1) + t0(4) + flags(4) + frames
#                               flags b1 = zlib; each frame { IC:u16, IN:u16, bytes[IN] }
#                               IN == 0xFFFF -> repeat previous frame
#
# Security (0x20, 0x21) blocks are parsed-and-skipped; protected (encrypted) input
# blocks are rejected. A recording plays from the Snapshot block that comes
# immediately before its first Input recording block; a file with no such block
# needs an external snapshot and is rejected. The Input recording blocks make up
# the returned RzxRecording. Multi-load games carry further snapshots between
# input blocks; each is surfaced on `intermissions` with the frame it applies to.
#
# Spec: https://worldofspectrum.net/RZXformat.html
# Local mirror: documentation/external/worldofspectrum.net - RZX technical specifications.html

require "compress/zlib"

module Spectrum::Rzx::RzxFile
  MAGIC = Bytes[0x52, 0x5A, 0x58, 0x21] # "RZX!"

  BLOCK_CREATOR       = 0x10_u8
  BLOCK_SECURITY_INFO = 0x20_u8
  BLOCK_SECURITY_SIG  = 0x21_u8
  BLOCK_SNAPSHOT      = 0x30_u8
  BLOCK_INPUT_RECORD  = 0x80_u8

  SNAPSHOT_FLAG_EXTERNAL   = 0x01_u32
  SNAPSHOT_FLAG_COMPRESSED = 0x02_u32

  INPUT_FLAG_PROTECTED  = 0x01_u32
  INPUT_FLAG_COMPRESSED = 0x02_u32

  REPEAT_MARKER = 0xFFFF_u16

  # One frame of recorded I/O: how many M1 fetches until the next INT (`ic`)
  # and the byte sequence the CPU's `IN` instructions are expected to read
  # during that interval (`ins`). Repeat frames are materialised on parse so
  # playback stays branch-free.
  record Frame, ic : UInt16, ins : Bytes

  # Raw embedded snapshot payload. `ext` is the upper-case extension string
  # the producer stamped on the block ("Z80", "SZX", "SNA"); `bytes` is the
  # decompressed image.
  record Snapshot, ext : String, bytes : Bytes

  # A snapshot that opens a later input block of a multi-load recording.
  # `frame` is the index of the first frame of that block, which plays right
  # after the snapshot is loaded; `start_tstates` is that block's own T-state
  # counter field (t0).
  record Intermission, frame : Int32, snapshot : Snapshot, start_tstates : UInt32

  # Fully parsed recording. `snapshot` is the 0x30 block that opens the first
  # input block (the one we boot from); `intermissions` are the later 0x30
  # blocks that open an input block, with the frame index they apply to.
  class Recording
    getter major : UInt8
    getter minor : UInt8
    getter creator : String
    getter creator_version : Tuple(UInt16, UInt16)
    getter snapshot : Snapshot
    getter frames : Array(Frame)
    getter start_tstates : UInt32
    getter intermissions : Array(Intermission)

    def initialize(@major, @minor, @creator, @creator_version,
                   @snapshot, @frames, @start_tstates, @intermissions)
    end

    def frame_count : Int32
      @frames.size
    end
  end

  def self.load(path : String) : Recording
    load_from_bytes(File.read(path).to_slice)
  end

  # ameba:disable Metrics/CyclomaticComplexity
  def self.load_from_bytes(data : Bytes) : Recording
    raise ArgumentError.new("RZX file too small") if data.size < 10
    raise ArgumentError.new("Not an RZX file (bad magic)") unless data[0, 4] == MAGIC

    major = data[4]
    minor = data[5]
    # data[6..9] = global flags. b0 = signed; we ignore signatures entirely.

    creator = "(unknown)"
    creator_version = {0_u16, 0_u16}
    snapshot : Snapshot? = nil
    previous_snapshot : Snapshot? = nil
    intermissions = [] of Intermission
    frames = [] of Frame
    start_tstates = 0_u32
    pos = 10

    while pos < data.size
      raise ArgumentError.new("Truncated RZX block header") if pos + 5 > data.size

      block_id = data[pos]
      block_len = read32(data, pos + 1).to_i32
      raise ArgumentError.new("RZX block #{block_id.to_s(16)} declares length #{block_len}") if block_len < 5
      block_end = pos + block_len
      raise ArgumentError.new("RZX block #{block_id.to_s(16)} runs past EOF") if block_end > data.size

      payload = data[pos + 5, block_len - 5]

      # The snapshot a block follows, if the block before it was one.
      opening_snapshot = previous_snapshot
      previous_snapshot = nil

      case block_id
      when BLOCK_CREATOR
        creator, creator_version = parse_creator(payload)
      when BLOCK_SNAPSHOT
        previous_snapshot = parse_snapshot(payload)
      when BLOCK_INPUT_RECORD
        block_frames, block_t0 = parse_input_recording(payload)
        if frames.empty?
          start_tstates = block_t0
          snapshot = opening_snapshot
        elsif opening_snapshot
          intermissions << Intermission.new(frames.size, opening_snapshot, block_t0)
        end
        frames.concat(block_frames)
      when BLOCK_SECURITY_INFO, BLOCK_SECURITY_SIG
        # Signed/encrypted competition entries: spec says we may ignore the
        # signature and treat the data as authentic. We do.
      else
        # Unknown block - skip via length, matching the spec's
        # forward-compatibility rule.
      end

      pos = block_end
    end

    raise ArgumentError.new("RZX file has no input-recording block") if frames.empty?
    final_snapshot = snapshot
    if final_snapshot.nil?
      raise ArgumentError.new(
        "RZX input recording does not start from an embedded snapshot; " \
        "recordings that need an external snapshot are not supported.")
    end

    Recording.new(major, minor, creator, creator_version,
      final_snapshot, frames, start_tstates, intermissions)
  end

  private def self.parse_creator(payload : Bytes) : Tuple(String, Tuple(UInt16, UInt16))
    raise ArgumentError.new("Creator block too small") if payload.size < 24
    name_bytes = payload[0, 20]
    nul = name_bytes.index(0_u8) || 20
    name = String.new(name_bytes[0, nul])
    vmaj = read16(payload, 20)
    vmin = read16(payload, 22)
    {name, {vmaj, vmin}}
  end

  private def self.parse_snapshot(payload : Bytes) : Snapshot
    raise ArgumentError.new("Snapshot block too small") if payload.size < 12
    flags = read32(payload, 0)
    if (flags & SNAPSHOT_FLAG_EXTERNAL) != 0
      raise ArgumentError.new(
        "RZX snapshot references an external file (descriptor block); " \
        "not supported - convert the recording to embed its snapshot.")
    end

    ext_bytes = payload[4, 4]
    nul = ext_bytes.index(0_u8) || 4
    ext = String.new(ext_bytes[0, nul]).upcase

    usl = read32(payload, 8).to_i32
    raw = payload[12, payload.size - 12]
    bytes =
      if (flags & SNAPSHOT_FLAG_COMPRESSED) != 0
        decompress(raw, usl, "RZX snapshot")
      else
        # Spec: when not compressed, SL == USL. Defensive copy is unnecessary
        # but a slice-of-slice keeps lifetime tied to `payload`'s parent.
        raw
      end

    Snapshot.new(ext, bytes)
  end

  private def self.parse_input_recording(payload : Bytes) : Tuple(Array(Frame), UInt32)
    raise ArgumentError.new("Input recording block too small") if payload.size < 13
    nf = read32(payload, 0).to_i32
    # payload[4] is reserved.
    t0 = read32(payload, 5)
    flags = read32(payload, 9)
    if (flags & INPUT_FLAG_PROTECTED) != 0
      raise ArgumentError.new(
        "RZX input block is encrypted (Protected flag set); " \
        "encrypted competition recordings are not supported.")
    end

    raw_stream = payload[13, payload.size - 13]
    stream =
      if (flags & INPUT_FLAG_COMPRESSED) != 0
        decompress(raw_stream, -1, "RZX input stream")
      else
        raw_stream
      end

    frames = Array(Frame).new(nf)
    pos = 0
    last_ins = Bytes.empty
    nf.times do |i|
      raise ArgumentError.new("RZX input stream truncated at frame #{i}") if pos + 4 > stream.size
      ic = read16(stream, pos)
      in_count = read16(stream, pos + 2)
      pos += 4

      ins =
        if in_count == REPEAT_MARKER
          last_ins
        else
          n = in_count.to_i32
          raise ArgumentError.new("RZX input stream truncated in frame #{i}") if pos + n > stream.size
          slice = stream[pos, n]
          pos += n
          # Decouple from the (possibly transient) decompression buffer by
          # copying. Cheap relative to playback work and keeps lifetimes sane.
          copy = Bytes.new(n)
          copy.copy_from(slice)
          last_ins = copy
          copy
        end

      frames << Frame.new(ic, ins)
    end

    {frames, t0}
  end

  # `expected_size` is a sanity check; pass -1 to skip it (we don't always
  # know the uncompressed size up front for input streams).
  private def self.decompress(data : Bytes, expected_size : Int32, what : String) : Bytes
    io = IO::Memory.new(data)
    out = Compress::Zlib::Reader.open(io, &.gets_to_end.to_slice)
    if expected_size >= 0 && out.size != expected_size
      raise ArgumentError.new(
        "#{what} zlib payload decompressed to #{out.size} bytes, expected #{expected_size}")
    end
    out
  end

  private def self.read16(data : Bytes, offset : Int32) : UInt16
    data[offset].to_u16 | (data[offset + 1].to_u16 << 8)
  end

  private def self.read32(data : Bytes, offset : Int32) : UInt32
    data[offset].to_u32 | (data[offset + 1].to_u32 << 8) |
      (data[offset + 2].to_u32 << 16) | (data[offset + 3].to_u32 << 24)
  end
end
