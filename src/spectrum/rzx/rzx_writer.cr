# RZX input-recording writer - the inverse of `RzxFile.load_from_bytes`.
#
# Emits the minimal three-block RZX the parser round-trips: a creator
# block (0x10), one embedded snapshot block (0x30), and one input
# recording block (0x80) holding every frame's fetch count + IN bytes.
# The output is uncompressed - input streams are a few bytes per frame
# and the embedded SZX already zlib-compresses its RAM pages, so a second
# container-level pass buys little. Periodic keyframe (intermission)
# snapshots are a later addition; this writer produces a single-snapshot
# recording that boots from frame 0.
#
# Spec: https://worldofspectrum.net/RZXformat.html

require "./rzxfile"

module Spectrum::Rzx::RzxFile
  # Serialise a recording to RZX bytes. `snapshot` is the embedded machine
  # image, `snapshot_ext` its producer tag ("SZX"). `start_tstates` is the
  # T-state offset stamped on the input block (cosmetic for our fetch-count
  # driven playback). `creator` is truncated/padded to the 20-byte field.
  def self.write_to_bytes(snapshot : Bytes, snapshot_ext : String,
                          frames : Array(Frame), start_tstates : UInt32,
                          creator : String,
                          creator_version : Tuple(UInt16, UInt16)) : Bytes
    io = IO::Memory.new

    io.write(MAGIC)
    io.write_byte(0_u8)    # major
    io.write_byte(0x0D_u8) # minor (spec v0.13)
    write32(io, 0_u32)     # global flags: unsigned

    write_creator(io, creator, creator_version)
    write_snapshot(io, snapshot, snapshot_ext)
    write_input_recording(io, frames, start_tstates)

    io.to_slice
  end

  private def self.write_creator(io : IO, name : String,
                                 version : Tuple(UInt16, UInt16)) : Nil
    payload = IO::Memory.new
    name_field = Bytes.new(20, 0_u8)
    src = name.to_slice
    src[0, Math.min(src.size, 20)].copy_to(name_field)
    payload.write(name_field)
    write16(payload, version[0])
    write16(payload, version[1])
    write_block(io, BLOCK_CREATOR, payload.to_slice)
  end

  private def self.write_snapshot(io : IO, snapshot : Bytes, ext : String) : Nil
    payload = IO::Memory.new
    write32(payload, 0_u32) # flags: embedded, uncompressed
    ext_field = Bytes.new(4, 0_u8)
    ext.to_slice[0, Math.min(ext.bytesize, 4)].copy_to(ext_field)
    payload.write(ext_field)
    write32(payload, snapshot.size.to_u32) # USL == SL (uncompressed)
    payload.write(snapshot)
    write_block(io, BLOCK_SNAPSHOT, payload.to_slice)
  end

  private def self.write_input_recording(io : IO, frames : Array(Frame),
                                         start_tstates : UInt32) : Nil
    payload = IO::Memory.new
    write32(payload, frames.size.to_u32) # NF
    payload.write_byte(0_u8)             # reserved
    write32(payload, start_tstates)      # t0
    write32(payload, 0_u32)              # flags: unprotected, uncompressed
    frames.each do |frame|
      write16(payload, frame.ic)
      write16(payload, frame.ins.size.to_u16)
      payload.write(frame.ins)
    end
    write_block(io, BLOCK_INPUT_RECORD, payload.to_slice)
  end

  # A block is { id:u8, length:u32_le, payload } where length counts the
  # 5-byte header itself - matching `load_from_bytes`'s `block_len`.
  private def self.write_block(io : IO, id : UInt8, payload : Bytes) : Nil
    io.write_byte(id)
    write32(io, (5 + payload.size).to_u32)
    io.write(payload)
  end

  private def self.write16(io : IO, value : UInt16) : Nil
    io.write_byte((value & 0xFF).to_u8)
    io.write_byte((value >> 8).to_u8)
  end

  private def self.write32(io : IO, value : UInt32) : Nil
    io.write_byte((value & 0xFF).to_u8)
    io.write_byte(((value >> 8) & 0xFF).to_u8)
    io.write_byte(((value >> 16) & 0xFF).to_u8)
    io.write_byte(((value >> 24) & 0xFF).to_u8)
  end
end
