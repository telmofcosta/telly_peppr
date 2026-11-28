# RZX input-recording writer - the inverse of `RzxFile.load_from_bytes`.
#
# Emits a creator block (0x10), then an embedded snapshot block (0x30)
# followed by an input recording block (0x80) holding the frames' fetch
# counts + IN bytes. Each intermission (the snapshot of a multi-load
# recording) adds one more snapshot block + input block pair, starting at
# the intermission's frame. Input blocks are zlib-compressed, as other RZX
# players expect. Snapshots are stored uncompressed, as given: an embedded
# SZX already zlib-compresses its RAM pages.
#
# Spec: https://worldofspectrum.net/RZXformat.html

require "compress/zlib"
require "./rzxfile"

module Spectrum::Rzx::RzxFile
  # Serialise a recording to RZX bytes. `snapshot` is the embedded machine
  # image, `snapshot_ext` its producer tag ("SZX"). `start_tstates` is the
  # T-state counter at the start of the first frame, stamped on the input block.
  # `creator` is truncated/padded to the 20-byte field. `intermissions` must
  # be in frame order, each at a frame in (0, frames.size).
  def self.write_to_bytes(snapshot : Bytes, snapshot_ext : String,
                          frames : Array(Frame), start_tstates : UInt32,
                          creator : String,
                          creator_version : Tuple(UInt16, UInt16),
                          intermissions : Array(Intermission) = [] of Intermission) : Bytes
    io = IO::Memory.new

    io.write(MAGIC)
    io.write_byte(0_u8)    # major
    io.write_byte(0x0D_u8) # minor (spec v0.13)
    write32(io, 0_u32)     # global flags: unsigned

    write_creator(io, creator, creator_version)
    write_snapshot(io, snapshot, snapshot_ext)
    first = 0
    t0 = start_tstates
    intermissions.each do |intermission|
      unless first < intermission.frame && intermission.frame < frames.size
        raise ArgumentError.new("RZX intermission at frame #{intermission.frame} " \
                                "is not inside (#{first}, #{frames.size})")
      end
      write_input_recording(io, frames[first...intermission.frame], t0)
      write_snapshot(io, intermission.snapshot.bytes, intermission.snapshot.ext)
      first = intermission.frame
      t0 = intermission.start_tstates
    end
    write_input_recording(io, frames[first..], t0)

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
    stream = IO::Memory.new
    frames.each do |frame|
      write16(stream, frame.ic)
      write16(stream, frame.ins.size.to_u16)
      stream.write(frame.ins)
    end
    compressed = IO::Memory.new
    Compress::Zlib::Writer.open(compressed, &.write(stream.to_slice))

    payload = IO::Memory.new
    write32(payload, frames.size.to_u32)    # NF
    payload.write_byte(0_u8)                # reserved
    write32(payload, start_tstates)         # t0
    write32(payload, INPUT_FLAG_COMPRESSED) # flags: unprotected, compressed
    payload.write(compressed.to_slice)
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
