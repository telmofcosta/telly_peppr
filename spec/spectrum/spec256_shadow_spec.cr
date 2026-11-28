require "spec"
require "file_utils"
require "../../src/api"

private alias Plane = Spectrum::Spec256::Plane
private alias ColourMemory = Spectrum::Spec256::ColourMemory

private def memory_of(emu : Api::TellyPeppr) : Spectrum::Memory::RamMapped
  emu.cpu.memory.as(Spectrum::Memory::RamMapped)
end

# Boots `model`, loads `program` at 0x8000 with PC there and a stack at
# 0xF000, and attaches Spec256 colour that starts uncoloured. The block may
# colour bytes (see `colour_byte`) before it is attached.
private def machine_with(model : String, program : Array(UInt8), data = {} of Int32 => UInt8,
                         tables : Bool = false, &) : {Api::TellyPeppr, Spectrum::Spec256::State}
  emu = Api::TellyPeppr.new(model)
  memory = memory_of(emu)
  program.each_with_index { |byte, i| emu.cpu.memory.write((0x8000 + i).to_u16, byte) }
  data.each { |address, byte| emu.cpu.memory.write(address.to_u16, byte) }
  emu.cpu.pc = 0x8000_u16
  emu.cpu.sp = 0xF000_u16
  colour = ColourMemory.uncoloured(memory.ram_pages)
  yield colour, memory
  found = tables ? Spectrum::Spec256::ReadRules.table_rules(memory, colour) : [] of Spectrum::Spec256::ReadRules::Rule
  rules = Spectrum::Spec256::ReadRules.new(found)
  state = Spectrum::Spec256::State.new(colour, Spectrum::Spec256::Config.new, nil, rules)
  emu.spec256 = state
  {emu, state}
end

# Gives the byte at CPU address `addr` the palette indices `group` (pixel bit
# b = group[b]), as the machine maps it now.
private def colour_byte(colour : ColourMemory, memory : Spectrum::Memory::RamMapped,
                        addr : Int32, group : Array(UInt8)) : Nil
  colour.write(memory.ram_offset(addr.to_u16), Plane.from_group(Bytes.new(8) { |i| group[i] }))
end

private def colour_at(state : Spectrum::Spec256::State, memory : Spectrum::Memory::RamMapped, addr : Int32) : UInt64
  state.colour.read(memory.ram_offset(addr.to_u16))
end

private def assert_colour_equals_ram(state : Spectrum::Spec256::State, memory : Spectrum::Memory::RamMapped) : Nil
  base = 0
  memory.ram_pages.each do |page|
    page.each_with_index do |byte, offset|
      where = "colour of RAM offset 0x#{(base + offset).to_s(16)}"
      state.colour.read(base + offset).should eq(Plane.replicate(byte)), where
    end
    base += page.size
  end
end

describe Spectrum::Spec256::Shadow do
  describe "with uncoloured data (every plane equals the real byte)" do
    # Frames from power-on that change RAM: the 128K ROM takes about 50 frames
    # to start writing to it.
    {"48k" => 6, "128k" => 150}.each do |model, frames|
      it "keeps colour memory and registers equal to the real ones through the #{model} ROM boot" do
        emu = Api::TellyPeppr.new(model)
        memory = memory_of(emu)
        state = Spectrum::Spec256::State.new(ColourMemory.uncoloured(memory.ram_pages))
        untracked = ColourMemory.uncoloured(memory.ram_pages)
        emu.spec256 = state

        emu.run_frames(frames)

        # The boot really changed RAM: a copy that nothing tracked is now wrong.
        changed = 0
        base = 0
        memory.ram_pages.each do |page|
          page.each_with_index { |byte, offset| changed += 1 if untracked.read(base + offset) != Plane.replicate(byte) }
          base += page.size
        end
        changed.should be > 100

        assert_colour_equals_ram(state, memory)
        state.shadow.not_nil!.planes.each_with_index do |cpu, plane|
          {cpu.a, cpu.b, cpu.c, cpu.d, cpu.e, cpu.h, cpu.l, cpu.ix, cpu.iy}.should eq(
            {emu.cpu.a, emu.cpu.b, emu.cpu.c, emu.cpu.d, emu.cpu.e, emu.cpu.h, emu.cpu.l,
             emu.cpu.ix, emu.cpu.iy}), "plane #{plane}"
        end
      end
    end
  end

  describe "with coloured data" do
    it "copies colour with LD A,(nn) and LD (nn),A" do
      src = [1_u8, 2_u8, 3_u8, 4_u8, 5_u8, 6_u8, 7_u8, 8_u8]
      emu, state = machine_with("48k", [
        0x3A_u8, 0x00_u8, 0xA0_u8, # LD A,(0xA000)
        0x32_u8, 0x00_u8, 0xA1_u8, # LD (0xA100),A
      ]) do |colour, memory|
        colour_byte(colour, memory, 0xA000, src)
      end

      2.times { emu.cpu.step }

      memory = memory_of(emu)
      8.times { |bit| state.colour.index(memory.ram_offset(0xA100_u16), bit).should eq src[bit] }
    end

    it "copies colour along a LDIR" do
      src = [0x11_u8, 0x12_u8, 0x13_u8, 0x14_u8, 0x15_u8, 0x16_u8, 0x17_u8, 0x18_u8]
      emu, state = machine_with("48k", [
        0x21_u8, 0x00_u8, 0xA0_u8, # LD HL,0xA000
        0x11_u8, 0x00_u8, 0xA2_u8, # LD DE,0xA200
        0x01_u8, 0x02_u8, 0x00_u8, # LD BC,2
        0xED_u8, 0xB0_u8,          # LDIR
      ]) do |colour, memory|
        colour_byte(colour, memory, 0xA000, src)
        colour_byte(colour, memory, 0xA001, src.reverse)
      end

      3.times { emu.cpu.step } # the three loads
      2.times { emu.cpu.step } # two LDIR iterations

      memory = memory_of(emu)
      8.times { |bit| state.colour.index(memory.ram_offset(0xA200_u16), bit).should eq src[bit] }
      8.times { |bit| state.colour.index(memory.ram_offset(0xA201_u16), bit).should eq src.reverse[bit] }
    end

    it "applies AND to every plane" do
      src = [0xFF_u8, 0xFF_u8, 0xFF_u8, 0xFF_u8, 0x07_u8, 0x07_u8, 0x07_u8, 0x07_u8]
      emu, state = machine_with("48k", [
        0x3A_u8, 0x00_u8, 0xA0_u8, # LD A,(0xA000)
        0xE6_u8, 0x0F_u8,          # AND 0x0F
        0x32_u8, 0x00_u8, 0xA1_u8, # LD (0xA100),A
      ]) do |colour, memory|
        colour_byte(colour, memory, 0xA000, src)
      end

      3.times { emu.cpu.step }

      # AND 0x0F keeps the low nibble of each plane byte.
      word = colour_at(state, memory_of(emu), 0xA100)
      src_word = Plane.from_group(Bytes.new(8) { |i| src[i] })
      8.times { |plane| Plane.extract(word, plane).should eq(Plane.extract(src_word, plane) & 0x0F_u8) }
    end

    it "carries colour through PUSH, POP and EX DE,HL" do
      src = [0x21_u8, 0x22_u8, 0x23_u8, 0x24_u8, 0x25_u8, 0x26_u8, 0x27_u8, 0x28_u8]
      emu, state = machine_with("48k", [
        0x3A_u8, 0x00_u8, 0xA0_u8, # LD A,(0xA000)
        0x67_u8,                   # LD H,A
        0xE5_u8,                   # PUSH HL
        0xD1_u8,                   # POP DE
        0xEB_u8,                   # EX DE,HL  (H takes D's colour, D takes H's)
        0x7C_u8,                   # LD A,H
        0x32_u8, 0x00_u8, 0xA1_u8, # LD (0xA100),A
      ]) do |colour, memory|
        colour_byte(colour, memory, 0xA000, src)
      end

      7.times { emu.cpu.step }

      memory = memory_of(emu)
      8.times { |bit| state.colour.index(memory.ram_offset(0xA100_u16), bit).should eq src[bit] }
    end
  end

  describe "with an interrupt" do
    it "makes the pushed return address plain data" do
      coloured = [0x51_u8, 0x52_u8, 0x53_u8, 0x54_u8, 0x55_u8, 0x56_u8, 0x57_u8, 0x58_u8]
      emu, state = machine_with("48k", [
        0xFB_u8,          # EI
        0x18_u8, 0xFE_u8, # JR -2  (wait for the interrupt)
      ]) do |colour, memory|
        # The two stack bytes the interrupt will push to, below SP = 0xF000.
        colour_byte(colour, memory, 0xEFFE, coloured)
        colour_byte(colour, memory, 0xEFFF, coloured)
      end
      emu.cpu.im = 1_u8

      emu.run_frame
      emu.cpu.step # the colour of the pushed bytes is settled at the next instruction

      memory = memory_of(emu)
      {0xEFFE, 0xEFFF}.each do |addr|
        byte = memory.peek(addr.to_u16)
        colour_at(state, memory, addr).should eq(Plane.replicate(byte)), "colour of 0x#{addr.to_s(16)}"
      end
      # The return address really was pushed there (PC was in the JR loop).
      (memory.peek(0xEFFF_u16).to_u16 << 8 | memory.peek(0xEFFE_u16)).should be >= 0x8000_u16
    end
  end

  describe "with a table lookup" do
    # LD A,(0xA000); LD L,A; LD H,0x90; LD A,(HL); LD (0xA100),A: the byte at
    # 0xA000 is looked up in a mirror table at 0x9000.
    program = [
      0x3A_u8, 0x00_u8, 0xA0_u8, 0x6F_u8, 0x26_u8, 0x90_u8, 0x7E_u8, 0x32_u8, 0x00_u8, 0xA1_u8,
    ]
    source = [1_u8, 2_u8, 3_u8, 4_u8, 5_u8, 6_u8, 7_u8, 8_u8]
    tables = (0...256).to_h { |low| {0x9000 + low, (0...8).sum { |bit| ((low >> bit) & 1) << (7 - bit) }.to_u8} }
    data = tables.merge({0xA000 => 0b1011_0001_u8})

    it "keeps the colour, mirrored, when the planes read the table with their own address" do
      emu, state = machine_with("48k", program, data, tables: true) do |colour, memory|
        colour_byte(colour, memory, 0xA000, source)
      end

      5.times { emu.cpu.step }

      # Pixel b of the result is pixel 7 - b of the source.
      memory = memory_of(emu)
      8.times { |bit| state.colour.index(memory.ram_offset(0xA100_u16), bit).should eq source[7 - bit] }
    end

    it "loses the colour when the planes read the table where the real CPU did" do
      emu, state = machine_with("48k", program, data, tables: false) do |colour, memory|
        colour_byte(colour, memory, 0xA000, source)
      end

      5.times { emu.cpu.step }

      memory = memory_of(emu)
      indices = (0...8).map { |bit| state.colour.index(memory.ram_offset(0xA100_u16), bit) }
      indices.all? { |index| index == 0_u8 || index == 0xFF_u8 }.should be_true # plain pixels
    end
  end

  describe "with a coloured ROM character set" do
    # Byte 0x3D10 of the ROM: pixel bit b has index group[b].
    font_group = [0x61_u8, 0x62_u8, 0x63_u8, 0x64_u8, 0x65_u8, 0x66_u8, 0x67_u8, 0x68_u8]
    rom_file = Bytes.new(0x4000 * 8, 0_u8)
    font_group.each_with_index { |index, bit| rom_file[0x3D10 * 8 + bit] = index }
    program = [
      0x3A_u8, 0x10_u8, 0x3D_u8, # LD A,(0x3D10)
      0x32_u8, 0x00_u8, 0xA1_u8, # LD (0xA100),A
    ]

    it "gives the colour to a read of the 48K ROM font" do
      emu, state = machine_with("48k", program) do |colour, memory|
        colour.load_rom_font(rom_file, memory.basic_rom)
      end

      2.times { emu.cpu.step }

      memory = memory_of(emu)
      8.times { |bit| state.colour.index(memory.ram_offset(0xA100_u16), bit).should eq font_group[bit] }
    end

    it "uses it on a 128K only while the 48K BASIC ROM is paged in" do
      # ROM 0 (the editor) is paged at power-on: its bytes are plain data.
      emu, state = machine_with("128k", program) do |colour, memory|
        colour.load_rom_font(rom_file, memory.basic_rom)
      end
      2.times { emu.cpu.step }
      memory = memory_of(emu)
      rom0_byte = memory.peek(0x3D10_u16)
      colour_at(state, memory, 0xA100).should eq Plane.replicate(rom0_byte)

      # ROM 1 (48K BASIC) paged in: the font is coloured.
      emu, state = machine_with("128k", program) do |colour, rom1|
        colour.load_rom_font(rom_file, rom1.basic_rom)
        rom1.as(Spectrum::Memory::Memory128K).write_port_7ffd(0x10_u8)
      end
      2.times { emu.cpu.step }
      8.times { |bit| state.colour.index(memory_of(emu).ram_offset(0xA100_u16), bit).should eq font_group[bit] }
    end
  end

  describe "on a 128K machine" do
    it "follows the paging: colour read from a paged-in bank lands in the right bank" do
      src = [0x41_u8, 0x42_u8, 0x43_u8, 0x44_u8, 0x45_u8, 0x46_u8, 0x47_u8, 0x48_u8]
      emu, state = machine_with("128k", [
        0x3E_u8, 0x01_u8,          # LD A,1
        0x01_u8, 0xFD_u8, 0x7F_u8, # LD BC,0x7FFD
        0xED_u8, 0x79_u8,          # OUT (C),A      page bank 1 at 0xC000
        0x3A_u8, 0x00_u8, 0xC0_u8, # LD A,(0xC000)  reads bank 1
        0x32_u8, 0x00_u8, 0xA1_u8, # LD (0xA100),A  writes bank 2
      ]) do |colour, _|
        # The colour of bank 1, byte 0, which is not mapped yet.
        colour.write(1 * 0x4000, Plane.from_group(Bytes.new(8) { |i| src[i] }))
      end

      5.times { emu.cpu.step }

      memory = memory_of(emu)
      memory.ram_offset(0xA100_u16).should eq 2 * 0x4000 + 0x2100
      8.times { |bit| state.colour.index(2 * 0x4000 + 0x2100, bit).should eq src[bit] }
    end

    it "shows the colour of the shadow screen (bank 7) when it is selected" do
      emu, _ = machine_with("128k", [0x00_u8]) do |colour, _|
        # Pixel bit 7 (leftmost) of the first byte of bank 7 has index 0x30.
        colour.write(7 * 0x4000, Plane.from_group(Bytes[0, 0, 0, 0, 0, 0, 0, 0x30]))
      end

      paper = emu.spec256_paper.not_nil!
      {paper[0], paper[1], paper[2]}.should_not eq Spectrum::Spec256::Palette.rgb(0x30_u8) # bank 5 shown

      emu.cpu.memory.as(Spectrum::Memory::Memory128K).write_port_7ffd(0x08_u8) # shadow screen
      paper = emu.spec256_paper.not_nil!
      {paper[0], paper[1], paper[2]}.should eq Spectrum::Spec256::Palette.rgb(0x30_u8)
    end

    it "loads the .GFX and the .GFn files beside a 128K snapshot" do
      dir = File.tempname("spec256_128k")
      Dir.mkdir(dir)
      begin
        source = Api::TellyPeppr.new("128k")
        source.save_sna(File.join(dir, "game.sna"))

        gfx = Bytes.new(Spectrum::Snapshot::GfxFile::FILE_SIZE, 0_u8)
        gfx[7] = 0x30_u8 # 0x4000 (bank 5, offset 0): leftmost pixel index 0x30
        File.write(File.join(dir, "GAME.GFX"), gfx)
        bank = Bytes.new(0x4000 * 8, 0_u8)
        bank[7] = 0x55_u8 # bank 1, offset 0: leftmost pixel index 0x55
        File.write(File.join(dir, "game.GF1"), bank)

        emu = Api::TellyPeppr.new("128k")
        emu.load_file(File.join(dir, "game.sna"))

        state = emu.spec256.not_nil!
        state.colour.index(5 * 0x4000, 7).should eq 0x30_u8
        state.colour.index(1 * 0x4000, 7).should eq 0x55_u8
      ensure
        FileUtils.rm_rf(dir)
      end
    end

    it "stays off for the +3 and the Pentagon, even with a .GFX beside the snapshot" do
      {"+3", "pentagon"}.each do |model|
        dir = File.tempname("spec256_other")
        Dir.mkdir(dir)
        begin
          Api::TellyPeppr.new(model).save_state(File.join(dir, "game.szx"))
          File.write(File.join(dir, "game.gfx"), Bytes.new(Spectrum::Snapshot::GfxFile::FILE_SIZE, 0_u8))

          emu = Api::TellyPeppr.new(model)
          emu.load_file(File.join(dir, "game.szx"))
          emu.spec256.should be_nil
        ensure
          FileUtils.rm_rf(dir)
        end
      end
    end
  end
end
