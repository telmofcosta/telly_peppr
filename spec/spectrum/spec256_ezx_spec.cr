require "spec"
require "file_utils"
require "../../src/api"

private alias Ezx = Spectrum::Spec256::Ezx

# --- A minimal NRV2E-8 encoder: literals and the end marker only -----------

private class NrvWriter
  getter bytes = [] of UInt8
  @control_at = -1
  @bits_left = 0

  def bit(value : Int) : Nil
    if @bits_left == 0
      @control_at = @bytes.size
      @bytes << 0_u8
      @bits_left = 8
    end
    @bits_left -= 1
    @bytes[@control_at] |= (value.to_u8 << @bits_left)
  end

  def byte(value : Int) : Nil
    @bytes << value.to_u8
  end

  # The bits that make the decoder's offset loop end on `target`: it starts at
  # 1, and each round does `o = 2o + b`, then stops on bit 1 or does
  # `o = 2(o - 1) + d`. Returns [b, c, d?, ...] triples in reading order.
  def self.offset_bits(target : Int64) : Array(Int32)
    final_b = (target & 1).to_i
    o = (target - final_b) // 2
    rounds = [] of Array(Int32) # {b, c=0, d}, last to first
    while o != 1
      raise "cannot encode offset" if o < 1
      d = (o & 1).to_i
      t = (o - d) // 2
      b = ((t + 1) & 1).to_i
      rounds << [b, 0, d]
      o = (t + 1 - b) // 2
    end
    bits = rounds.reverse.flatten
    bits + [final_b, 1]
  end
end

private def nrv2e_literals(data : Bytes) : Bytes
  writer = NrvWriter.new
  data.each do |byte|
    writer.bit(1)
    writer.byte(byte)
  end
  writer.bit(0) # no more literals: an offset follows
  NrvWriter.offset_bits(0x1000002_i64).each { |value| writer.bit(value) }
  writer.byte(0xFF) # (offset - 3) * 256 + 0xFF = 0xFFFFFFFF, the end marker
  Bytes.new(writer.bytes.size) { |i| writer.bytes[i] }
end

# --- A synthetic unpacked package ------------------------------------------

private def put16(image : Bytes, at : Int32, value : Int) : Nil
  image[at] = (value & 0xFF).to_u8
  image[at + 1] = ((value >> 8) & 0xFF).to_u8
end

private def chunk(tag : String, data : Bytes) : Bytes
  out = IO::Memory.new
  out.write(tag.to_slice)
  out.write_bytes(data.size.to_u32, IO::ByteFormat::LittleEndian)
  out.write(data)
  out.to_slice
end

# A package: RAM bank n filled with 0x10 + n, PC 0x8000, SP 0xF000, border 4.
private def package(locked : Bool, bank_c000 : Int = 0, rom_select : Int = 0, chunks = [] of Bytes) : Bytes
  image = Bytes.new(Ezx::FIXED_SIZE, 0_u8)
  "Emuz".to_slice.copy_to(image)
  8.times { |bank| image[Ezx::RAM_AT + bank * Ezx::BANK_SIZE, Ezx::BANK_SIZE].fill((0x10 + bank).to_u8) }
  image[Ezx::LOCK_AT] = locked ? 1_u8 : 0_u8
  state = Ezx::STATE_AT
  put16(image, state + 0, 0x1234)  # AF
  put16(image, state + 20, 0x8000) # PC
  put16(image, state + 22, 0xF000) # SP
  image[state + 30] = 1_u8         # IM 1
  image[state + 36] = bank_c000.to_u8
  image[state + 38] = 4_u8 # border
  image[state + 39] = rom_select.to_u8
  io = IO::Memory.new
  io.write(image)
  chunks.each { |part| io.write(part) }
  io.to_slice
end

private def colour_bank_chunk(bank : Int, indices : Bytes) : Bytes
  data = Bytes.new(1 + Ezx::BANK_SIZE * 8, 0_u8)
  data[0] = bank.to_u8
  indices.copy_to(data[1, indices.size])
  chunk("GFXM", data)
end

private def with_tmpdir(&)
  dir = File.tempname("spec256_ezx")
  Dir.mkdir(dir)
  begin
    yield dir
  ensure
    FileUtils.rm_rf(dir)
  end
end

describe Ezx do
  describe ".decompress" do
    it "decodes literals up to the end marker" do
      data = Bytes.new(40) { |i| (i * 7 + 3).to_u8! }

      Ezx.decompress(nrv2e_literals(data)).should eq data
    end

    it "rejects a stream cut short" do
      stream = nrv2e_literals(Bytes[1, 2, 3])
      expect_raises(ArgumentError) { Ezx.decompress(stream[0, stream.size - 4]) }
    end
  end

  describe ".unpack" do
    it "returns an image that is already unpacked, and decompresses EZX blocks" do
      image = package(locked: true)
      Ezx.unpack(image).should eq image

      block = nrv2e_literals(image[0, 200])
      packed = IO::Memory.new
      packed.write("EZX".to_slice)
      packed.write_bytes(block.size.to_u32, IO::ByteFormat::LittleEndian)
      packed.write(block)
      # The first 200 bytes are not a whole package, but they do start with Emuz.
      Ezx.unpack(packed.to_slice).should eq image[0, 200]
    end

    it "rejects anything else" do
      expect_raises(ArgumentError) { Ezx.unpack(Bytes.new(64, 1_u8)) }
    end
  end

  describe ".parse" do
    it "reads the registers, RAM banks and chunks" do
      indices = Bytes.new(8) { |i| (i + 1).to_u8 }
      background = Bytes.new(6 + 64000, 0_u8)
      put16(background, 0, 1)
      put16(background, 2, 320)
      put16(background, 4, 200)
      background[6 + 4 * 320 + 32] = 9_u8
      image = Ezx.parse(package(false, bank_c000: 3, rom_select: 1, chunks: [
        colour_bank_chunk(5, indices),
        chunk("GFXC", "UpColorsMixed=0\n".to_slice),
        chunk("GFXB", background),
        chunk("AYST", Bytes.new(71)), # a chunk we do not use
      ]))

      image.locked?.should be_false
      {image.af, image.pc, image.sp, image.im, image.border}.should eq({0x1234_u16, 0x8000_u16, 0xF000_u16, 1_u8, 4_u8})
      {image.bank_c000, image.rom_select}.should eq({3_u8, 1_u8})
      image.ram[5][0].should eq 0x15_u8
      image.colour_banks[5][0, 8].should eq indices
      image.config_text.should eq "UpColorsMixed=0\n"
      image.backgrounds[1][4 * 320 + 32].should eq 9_u8
    end
  end

  describe "loading a package into a machine" do
    it "puts a 48K game's banks 5, 2 and the one at 0xC000 in RAM, with its colour" do
      with_tmpdir do |dir|
        path = File.join(dir, "game.ezx")
        File.write(path, package(true, bank_c000: 7, chunks: [
          colour_bank_chunk(5, Bytes[0, 0, 0, 0, 0, 0, 0, 0x31]),
          colour_bank_chunk(7, Bytes[0, 0, 0, 0, 0, 0, 0, 0x37]),
          chunk("GFXC", "UpColorsMixed=0\nBkOverFF=1\n".to_slice),
        ]))
        Spectrum::Snapshot::Detect.detect(path).not_nil!.accepted.should eq ["48k"]

        emu = Api::TellyPeppr.new("48k")
        emu.load_file(path)

        memory = emu.cpu.memory.as(Spectrum::Memory::RamMapped)
        top_of_each = {memory.peek(0x4000_u16), memory.peek(0x8000_u16), memory.peek(0xC000_u16)}
        top_of_each.should eq({0x15_u8, 0x12_u8, 0x17_u8})
        {emu.cpu.pc, emu.cpu.sp, emu.cpu.af, emu.ula.border_color}.should eq({0x8000_u16, 0xF000_u16, 0x1234_u16, 4_u8})
        state = emu.spec256.not_nil!
        state.colour.index(0, 7).should eq 0x31_u8          # bank 5 is the first 16 KB
        state.colour.index(2 * 0x4000, 7).should eq 0x37_u8 # bank 7 sits at 0xC000
        state.config.up_colors_mixed.should eq 0
        state.config.bk_over_ff?.should be_true
      end
    end

    it "loads a 128K game's eight banks, paging and colour" do
      with_tmpdir do |dir|
        path = File.join(dir, "game.ezx")
        File.write(path, package(false, bank_c000: 3, rom_select: 1, chunks: [
          colour_bank_chunk(6, Bytes[0, 0, 0, 0, 0, 0, 0, 0x66]),
        ]))
        Spectrum::Snapshot::Detect.detect(path).not_nil!.accepted.should eq ["128k", "+2"]

        emu = Api::TellyPeppr.new("128k")
        emu.load_file(path)

        memory = emu.cpu.memory.as(Spectrum::Memory::Memory128K)
        memory.ram_pages.each_with_index { |page, bank| page[0].should eq((0x10 + bank).to_u8) }
        memory.port_7ffd.should eq 0x13_u8 # bank 3 at 0xC000, ROM 1
        memory.peek(0xC000_u16).should eq 0x13_u8
        emu.spec256.not_nil!.colour.index(6 * 0x4000, 7).should eq 0x66_u8
      end
    end

    it "refuses a 48K package on a 128K machine, and loads nothing on a +3" do
      with_tmpdir do |dir|
        path = File.join(dir, "game.ezx")
        File.write(path, package(true))

        expect_raises(ArgumentError, /48k/) { Api::TellyPeppr.new("128k").load_file(path) }
        expect_raises(ArgumentError) { Api::TellyPeppr.new("+3").load_file(path) }
      end
    end
  end
end
