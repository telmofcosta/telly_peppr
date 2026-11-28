require "spec"
require "file_utils"
require "../../src/api"

# Spec256 colour and ULAX on a played recording. The recording embeds a 48K
# .sna whose program keeps moving the 256 bytes at 0xA000 down by one address,
# so their colour depends on how long the program has run.

private RING = 0xA000

private PROGRAM = [
  0x21_u8, 0x00_u8, 0xA0_u8, # 0x8000 LD HL,0xA000
  0x2C_u8,                   # 0x8003 loop: INC L
  0x7E_u8,                   # 0x8004 LD A,(HL)
  0x2D_u8,                   # 0x8005 DEC L
  0x77_u8,                   # 0x8006 LD (HL),A
  0x2C_u8,                   # 0x8007 INC L
  0x18_u8, 0xF9_u8,          # 0x8008 JR loop
]

private def w16(io : IO, v : UInt16) : Nil
  io.write_bytes(v, IO::ByteFormat::LittleEndian)
end

private def w32(io : IO, v : UInt32) : Nil
  io.write_bytes(v, IO::ByteFormat::LittleEndian)
end

# A 48K .sna that starts PROGRAM with interrupts disabled.
private def program_sna : Bytes
  sna = Bytes.new(Spectrum::Snapshot::SnaFile::SNA_48K_SIZE, 0_u8)
  ram = sna[27, 0xC000]
  PROGRAM.each_with_index { |byte, i| ram[0x8000 - 0x4000 + i] = byte }
  256.times { |i| ram[RING - 0x4000 + i] = ((i * 37 + 11) & 0xFF).to_u8 }
  # SP = 0xFF00, where the loader pops PC = 0x8000 from.
  sna[23] = 0x00_u8
  sna[24] = 0xFF_u8
  ram[0xFF00 - 0x4000 + 1] = 0x80_u8
  sna
end

# A recording of `nframes` frames of `ic` instructions and no IN, starting
# from `sna`.
private def recording(sna : Bytes, nframes : Int32, ic : UInt16) : Bytes
  body = IO::Memory.new
  body.write(Bytes[0x52, 0x5A, 0x58, 0x21, 0x00, 0x0D])
  w32(body, 0_u32)

  creator = Bytes.new(20, 0_u8)
  "Test".to_slice.copy_to(creator)
  body.write_byte(0x10_u8)
  w32(body, 29_u32)
  body.write(creator)
  w16(body, 1_u16)
  w16(body, 0_u16)

  body.write_byte(0x30_u8)
  w32(body, (17 + sna.size).to_u32)
  w32(body, 0_u32)
  body.write(Bytes[0x53, 0x4E, 0x41, 0x00]) # "SNA"
  w32(body, sna.size.to_u32)
  body.write(sna)

  body.write_byte(0x80_u8)
  w32(body, (18 + nframes * 4).to_u32)
  w32(body, nframes.to_u32)
  body.write_byte(0_u8)
  w32(body, 0_u32)
  w32(body, 0_u32)
  nframes.times do
    w16(body, ic)
    w16(body, 0_u16)
  end
  body.to_slice
end

# A .gfx that gives every pixel of the 256 bytes at 0xA000 its own colour.
private def ring_gfx : Bytes
  gfx = Bytes.new(Spectrum::Snapshot::GfxFile::FILE_SIZE, 0_u8)
  256.times do |i|
    8.times { |pixel| gfx[(RING - 0x4000 + i) * 8 + pixel] = ((i * 7 + pixel * 13 + 1) & 0xFF).to_u8 }
  end
  gfx
end

# A .dux that gives every pixel of the 256 bytes at 0xA000 its own colour and
# makes the program's two loads carry the pixels along.
private def ring_dux : String
  String.build do |dux|
    dux << "108004 0131\n" # LD A,(HL): pixels of the address into register 3
    dux << "108006 0113\n" # LD (HL),A: register 3 into the pixels of the address
    256.times do |i|
      dux << "80%04X" % (RING + i)
      8.times { |pixel| dux << " %04X" % (0x0100 + i * 8 + pixel) }
      dux << '\n'
    end
  end
end

# Runs the block in a folder holding `game.rzx` and the given files beside it.
private def with_game(nframes : Int32, beside : Hash(String, Bytes | String), & : Api::TellyPeppr, String ->)
  dir = File.tempname("rzx_colour")
  Dir.mkdir(dir)
  begin
    path = File.join(dir, "game.rzx")
    File.write(path, recording(program_sna, nframes, 100_u16))
    beside.each { |name, content| File.write(File.join(dir, name), content) }
    yield Api::TellyPeppr.new("48k"), path
  ensure
    FileUtils.rm_rf(dir)
  end
end

private def spec256_ring(emu : Api::TellyPeppr) : Array(UInt64)
  colour = emu.spec256.not_nil!.colour
  memory = emu.cpu.memory.as(Spectrum::Memory::RamMapped)
  Array(UInt64).new(256) { |i| colour.read(memory.ram_offset((RING + i).to_u16)) }
end

# 0xA000 is offset 0x2000 of page 2 on the 48K machine.
private def ulax_ring(emu : Api::TellyPeppr) : Array(UInt16)
  vram = emu.ulax.not_nil!.vram
  Array(UInt16).new(256 * 8) { |k| vram.raw_pixel(2, 0x2000 + k // 8, k % 8) }
end

describe "Api::TellyPeppr colour on a recording" do
  it "loads the Spec256 colour beside the recording, over the embedded snapshot" do
    with_game(10, {"Game.GFX" => ring_gfx}) do |emu, path|
      emu.load_file(path)
      emu.rzx_player.should_not be_nil
      emu.ulax.should be_nil
      expected = Spectrum::Spec256::Plane.from_group(ring_gfx[(RING - 0x4000) * 8, 8])
      spec256_ring(emu)[0].should eq expected
    end
  end

  it "loads the .dux beside the recording, over the embedded snapshot, and leaves Spec256 off" do
    with_game(10, {"game.gfx" => ring_gfx, "Game.DUX" => ring_dux}) do |emu, path|
      emu.load_file(path)
      emu.rzx_player.should_not be_nil
      emu.spec256.should be_nil
      # The .dux lists the pixels of a byte from the left: bit 7 first.
      ulax_ring(emu)[7].should eq 0x0100
      ulax_ring(emu)[0].should eq 0x0107
      # A byte the .dux does not mention shows as a plain Spectrum byte: the
      # high byte of the return address, 0x80, at 0xFF01 (page 0).
      vram = emu.ulax.not_nil!.vram
      vram.raw_pixel(0, 0x3F01, 7).should eq Spectrum::Ulax::Vram::ZX_INK
      vram.raw_pixel(0, 0x3F01, 6).should eq Spectrum::Ulax::Vram::ZX_PAPER
    end
  end

  it "plays a recording with no colour files beside it without colour" do
    with_game(10, {} of String => Bytes | String) do |emu, path|
      emu.load_file(path)
      emu.rzx_player.should_not be_nil
      emu.spec256.should be_nil
      emu.ulax.should be_nil
    end
  end

  it "brings the Spec256 colour back when seeking to an earlier frame" do
    n = Api::TellyPeppr::RZX_SNAPSHOT_EVERY_N_FRAMES
    with_game(n * 2, {"game.gfx" => ring_gfx}) do |emu, path|
      emu.load_file(path)
      emu.seek_rzx_to_frame(n + 20)
      marker = spec256_ring(emu)

      emu.seek_rzx_to_frame(n + 120)
      spec256_ring(emu).should_not eq marker

      emu.seek_rzx_to_frame(n + 20)
      spec256_ring(emu).should eq marker
    end
  end

  it "leaves the colour alone at a seek point taken with other colour loaded" do
    n = Api::TellyPeppr::RZX_SNAPSHOT_EVERY_N_FRAMES
    with_game(n * 2, {"game.gfx" => ring_gfx}) do |emu, path|
      emu.load_file(path)
      emu.seek_rzx_to_frame(n + 20)
      memory = emu.cpu.memory.as(Spectrum::Memory::RamMapped)
      emu.ulax = Spectrum::Ulax::State.from_dux(ring_dux, memory)
      emu.spec256 = nil
      before = ulax_ring(emu)

      # Frame n is a seek point with Spec256 colour and no ULAX.
      emu.seek_rzx_to_frame(n)
      emu.rzx_player.not_nil!.frame_index.should eq n
      ulax_ring(emu).should eq before
    end
  end

  it "brings the ULAX video memory back when seeking to an earlier frame" do
    n = Api::TellyPeppr::RZX_SNAPSHOT_EVERY_N_FRAMES
    with_game(n * 2, {"game.dux" => ring_dux}) do |emu, path|
      emu.load_file(path)
      emu.seek_rzx_to_frame(n + 20)
      marker = ulax_ring(emu)

      emu.seek_rzx_to_frame(n + 120)
      ulax_ring(emu).should_not eq marker

      emu.seek_rzx_to_frame(n + 20)
      ulax_ring(emu).should eq marker
    end
  end
end
