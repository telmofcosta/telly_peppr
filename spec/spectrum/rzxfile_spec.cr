require "spec"
require "compress/zlib"
require "../../src/spectrum"

# Helpers to build synthetic RZX files in memory. The parser is tested without
# any on-disk fixtures so the suite stays self-contained.

private def write16(io : IO, value : UInt16) : Nil
  io.write_byte((value & 0xFF).to_u8)
  io.write_byte((value >> 8).to_u8)
end

private def write32(io : IO, value : UInt32) : Nil
  io.write_byte((value & 0xFF).to_u8)
  io.write_byte(((value >> 8) & 0xFF).to_u8)
  io.write_byte(((value >> 16) & 0xFF).to_u8)
  io.write_byte(((value >> 24) & 0xFF).to_u8)
end

private def zlib(data : Bytes) : Bytes
  buf = IO::Memory.new
  Compress::Zlib::Writer.open(buf, &.write(data))
  buf.to_slice
end

private def header : Bytes
  io = IO::Memory.new
  io.write(Bytes[0x52, 0x5A, 0x58, 0x21]) # "RZX!"
  io.write_byte(0_u8)                     # major
  io.write_byte(0x0D_u8)                  # minor
  write32(io, 0_u32)                      # flags
  io.to_slice
end

private def creator_block(name : String = "Test", vmaj : UInt16 = 1_u16, vmin : UInt16 = 0_u16) : Bytes
  payload = IO::Memory.new
  padded = Bytes.new(20, 0_u8)
  name.to_slice.copy_to(padded)
  payload.write(padded)
  write16(payload, vmaj)
  write16(payload, vmin)
  body = payload.to_slice

  io = IO::Memory.new
  io.write_byte(0x10_u8)
  write32(io, (5 + body.size).to_u32)
  io.write(body)
  io.to_slice
end

# Build a 0x30 Snapshot block. `compressed` toggles zlib over `bytes`.
private def snapshot_block(ext : String, bytes : Bytes, compressed : Bool, external : Bool = false) : Bytes
  flags = 0_u32
  flags |= 0x01_u32 if external
  flags |= 0x02_u32 if compressed

  ext_padded = Bytes.new(4, 0_u8)
  ext.to_slice.copy_to(ext_padded)

  body = IO::Memory.new
  write32(body, flags)
  body.write(ext_padded)
  write32(body, bytes.size.to_u32) # USL = uncompressed length
  data = compressed ? zlib(bytes) : bytes
  body.write(data)
  payload = body.to_slice

  io = IO::Memory.new
  io.write_byte(0x30_u8)
  write32(io, (5 + payload.size).to_u32)
  io.write(payload)
  io.to_slice
end

# Build a 0x80 Input Recording block from a list of {ic, ins} pairs. Ins of
# `nil` means "repeat previous frame" (encoded as IN=0xFFFF).
private def input_block(frames : Array(Tuple(UInt16, Bytes?)),
                        compressed : Bool = false,
                        encrypted : Bool = false,
                        t0 : UInt32 = 12345_u32) : Bytes
  stream_io = IO::Memory.new
  frames.each do |(ic, ins)|
    write16(stream_io, ic)
    if ins.nil?
      write16(stream_io, 0xFFFF_u16)
    else
      write16(stream_io, ins.size.to_u16)
      stream_io.write(ins)
    end
  end
  stream = stream_io.to_slice
  encoded = compressed ? zlib(stream) : stream

  flags = 0_u32
  flags |= 0x01_u32 if encrypted
  flags |= 0x02_u32 if compressed

  body = IO::Memory.new
  write32(body, frames.size.to_u32)
  body.write_byte(0_u8) # reserved
  write32(body, t0)     # initial t-states
  write32(body, flags)
  body.write(encoded)
  payload = body.to_slice

  io = IO::Memory.new
  io.write_byte(0x80_u8)
  write32(io, (5 + payload.size).to_u32)
  io.write(payload)
  io.to_slice
end

private def assemble(*parts : Bytes) : Bytes
  total = parts.sum(&.size)
  buf = Bytes.new(total)
  off = 0
  parts.each do |part|
    part.copy_to(buf + off)
    off += part.size
  end
  buf
end

describe Spectrum::Rzx::RzxFile do
  it "rejects files that are too small" do
    expect_raises(ArgumentError, /too small/) do
      Spectrum::Rzx::RzxFile.load_from_bytes(Bytes[0, 1, 2])
    end
  end

  it "rejects files with the wrong magic" do
    bad = Bytes.new(10, 0_u8)
    expect_raises(ArgumentError, /bad magic/) do
      Spectrum::Rzx::RzxFile.load_from_bytes(bad)
    end
  end

  it "parses creator info, snapshot extension, and frame count" do
    snap_bytes = Bytes.new(64) { |i| (i & 0xFF).to_u8 }
    bytes = assemble(
      header,
      creator_block("MyEmu", 2_u16, 5_u16),
      snapshot_block("Z80", snap_bytes, compressed: false),
      input_block([{1000_u16, Bytes[0xAA, 0xBB]}])
    )

    rec = Spectrum::Rzx::RzxFile.load_from_bytes(bytes)
    rec.creator.should eq("MyEmu")
    rec.creator_version.should eq({2_u16, 5_u16})
    rec.snapshot.ext.should eq("Z80")
    rec.snapshot.bytes.size.should eq(64)
    rec.snapshot.bytes[0].should eq(0_u8)
    rec.snapshot.bytes[63].should eq(63_u8)
    rec.frame_count.should eq(1)
    rec.frames[0].ic.should eq(1000_u16)
    rec.frames[0].ins.size.should eq(2)
    rec.frames[0].ins[0].should eq(0xAA_u8)
    rec.frames[0].ins[1].should eq(0xBB_u8)
    rec.start_tstates.should eq(12345_u32)
  end

  it "decompresses zlib-compressed snapshot blocks" do
    snap_bytes = Bytes.new(1024) { |i| (i & 0xFF).to_u8 }
    bytes = assemble(
      header,
      creator_block,
      snapshot_block("SZX", snap_bytes, compressed: true),
      input_block([{500_u16, Bytes[1_u8]}])
    )

    rec = Spectrum::Rzx::RzxFile.load_from_bytes(bytes)
    rec.snapshot.ext.should eq("SZX")
    rec.snapshot.bytes.size.should eq(1024)
    rec.snapshot.bytes[200].should eq(200_u8)
  end

  it "decompresses zlib-compressed input streams" do
    bytes = assemble(
      header,
      creator_block,
      snapshot_block("Z80", Bytes.new(4, 0_u8), compressed: false),
      input_block(
        [{1000_u16, Bytes[0x01_u8, 0x02_u8, 0x03_u8]},
         {1001_u16, Bytes[0x04_u8]}],
        compressed: true)
    )

    rec = Spectrum::Rzx::RzxFile.load_from_bytes(bytes)
    rec.frame_count.should eq(2)
    rec.frames[0].ins[2].should eq(0x03_u8)
    rec.frames[1].ic.should eq(1001_u16)
  end

  it "materialises repeat-frame markers from the previous frame" do
    bytes = assemble(
      header,
      creator_block,
      snapshot_block("Z80", Bytes.new(4, 0_u8), compressed: false),
      input_block([
        {1000_u16, Bytes[0xAA_u8, 0xBB_u8, 0xCC_u8]},
        {1000_u16, nil}, # repeat marker - shares the previous slice
        {1000_u16, Bytes[0xDD_u8]},
      ])
    )

    rec = Spectrum::Rzx::RzxFile.load_from_bytes(bytes)
    rec.frame_count.should eq(3)
    rec.frames[0].ins.size.should eq(3)
    rec.frames[1].ins.size.should eq(3)
    rec.frames[1].ins[1].should eq(0xBB_u8)
    rec.frames[2].ins.size.should eq(1)
    rec.frames[2].ins[0].should eq(0xDD_u8)
  end

  it "skips unknown block IDs via the length field" do
    # Build a fake "comment" block ID 0x55 with an arbitrary payload that
    # the parser must walk past without parsing.
    junk_body = Bytes.new(40) { |i| (i & 0xFF).to_u8 }
    junk_block = IO::Memory.new
    junk_block.write_byte(0x55_u8)
    write32(junk_block, (5 + junk_body.size).to_u32)
    junk_block.write(junk_body)

    bytes = assemble(
      header,
      creator_block,
      junk_block.to_slice,
      snapshot_block("Z80", Bytes.new(4, 0_u8), compressed: false),
      input_block([{1_u16, Bytes[0_u8]}])
    )

    rec = Spectrum::Rzx::RzxFile.load_from_bytes(bytes)
    rec.frame_count.should eq(1)
  end

  it "rejects snapshots that point at an external file" do
    descriptor = Bytes[0, 0, 0, 0, 'a'.ord.to_u8, 0]
    bytes = assemble(
      header,
      creator_block,
      snapshot_block("Z80", descriptor, compressed: false, external: true),
      input_block([{1_u16, Bytes[0_u8]}])
    )

    expect_raises(ArgumentError, /external file/) do
      Spectrum::Rzx::RzxFile.load_from_bytes(bytes)
    end
  end

  it "rejects input blocks with the Protected (encrypted) flag set" do
    bytes = assemble(
      header,
      creator_block,
      snapshot_block("Z80", Bytes.new(4, 0_u8), compressed: false),
      input_block([{1_u16, Bytes[0_u8]}], encrypted: true)
    )

    expect_raises(ArgumentError, /Protected/) do
      Spectrum::Rzx::RzxFile.load_from_bytes(bytes)
    end
  end

  it "fails clearly when a recording has no snapshot block" do
    bytes = assemble(
      header,
      creator_block,
      input_block([{1_u16, Bytes[0_u8]}])
    )
    expect_raises(ArgumentError, /embedded snapshot/) do
      Spectrum::Rzx::RzxFile.load_from_bytes(bytes)
    end
  end

  it "does not boot from a snapshot that comes after the input block" do
    bytes = assemble(
      header,
      creator_block,
      input_block([{1_u16, Bytes[0_u8]}]),
      snapshot_block("Z80", Bytes.new(4, 0_u8), compressed: false)
    )
    expect_raises(ArgumentError, /embedded snapshot/) do
      Spectrum::Rzx::RzxFile.load_from_bytes(bytes)
    end
  end

  it "captures multiple snapshot blocks as intermissions" do
    bytes = assemble(
      header,
      creator_block,
      snapshot_block("Z80", Bytes.new(4, 0_u8), compressed: false),
      input_block([{1_u16, Bytes[0_u8]}, {1_u16, Bytes[1_u8]}]),
      snapshot_block("Z80", Bytes.new(4, 0xFF_u8), compressed: false),
      input_block([{1_u16, Bytes[2_u8]}], t0: 1234_u32)
    )

    rec = Spectrum::Rzx::RzxFile.load_from_bytes(bytes)
    rec.frame_count.should eq(3)
    rec.intermissions.size.should eq(1)
    # Intermission's frame index is the size of `frames` at the moment the
    # second snapshot block was parsed - i.e. after frames 0 and 1.
    rec.intermissions[0].frame.should eq(2)
    rec.intermissions[0].snapshot.bytes.should eq(Bytes.new(4, 0xFF_u8))
    # Each intermission keeps the t0 of the input block it opens.
    rec.intermissions[0].start_tstates.should eq(1234_u32)
  end
end
