require "spec"
require "file_utils"
require "../../src/api"

# A minimal valid 48K .sna: zeroed registers except SP, which points into
# RAM (the loader pops PC from it).
private def blank_sna : Bytes
  sna = Bytes.new(Spectrum::Snapshot::SnaFile::SNA_48K_SIZE, 0_u8)
  sna[23] = 0x00_u8 # SP = 0xFF00
  sna[24] = 0xFF_u8
  sna
end

private def with_tmpdir(&)
  dir = File.tempname("spec256")
  Dir.mkdir(dir)
  begin
    yield dir
  ensure
    FileUtils.rm_rf(dir)
  end
end

private def blank_memory : Spectrum::Memory::Memory48K
  Spectrum::Memory::Memory48K.new(Bytes.new(0x4000, 0_u8))
end

private def blank_gfx : Bytes
  Bytes.new(Spectrum::Snapshot::GfxFile::FILE_SIZE, 0_u8)
end

describe Spectrum::Spec256::State do
  it "finds a .GFX and .CFG beside the snapshot, ignoring case" do
    with_tmpdir do |dir|
      File.write(File.join(dir, "Game.sna"), blank_sna)
      File.write(File.join(dir, "GAME.GFX"), blank_gfx)
      File.write(File.join(dir, "game.cfg"), "UpColorsMixed=32\n")

      state = Spectrum::Spec256::State.load_beside(File.join(dir, "Game.sna"), blank_memory).not_nil!
      state.config.up_colors_mixed.should eq 32
    end
  end

  it "returns nil with no .GFX, or one of the wrong size" do
    with_tmpdir do |dir|
      File.write(File.join(dir, "game.sna"), blank_sna)
      Spectrum::Spec256::State.load_beside(File.join(dir, "game.sna"), blank_memory).should be_nil

      File.write(File.join(dir, "game.gfx"), Bytes.new(100))
      Spectrum::Spec256::State.load_beside(File.join(dir, "game.sna"), blank_memory).should be_nil
    end
  end
end

describe Spectrum::Spec256::State do
  it "loads the background, the probes and the coloured ROM font beside the snapshot" do
    with_tmpdir do |dir|
      File.write(File.join(dir, "game.sna"), blank_sna)
      File.write(File.join(dir, "game.gfx"), blank_gfx)
      File.write(File.join(dir, "game.CFG"), "BkOverFF=1\n01: 20000=5\n")
      background = Bytes.new(64000, 0_u8)
      background[4 * 320 + 32] = 0x30_u8 # top-left of the paper area
      File.write(File.join(dir, "GAME.B00"), background)
      File.write(File.join(dir, "game.B01"), Bytes.new(64000, 1_u8))
      rom = Bytes.new(0x4000 * 8, 0_u8)
      8.times { |bit| rom[0x3D10 * 8 + bit] = 0xF6_u8 }
      File.write(File.join(dir, "game.GFB"), rom)

      state = Spectrum::Spec256::State.load_beside(File.join(dir, "game.sna"), blank_memory).not_nil!

      state.config.bk_over_ff?.should be_true
      backgrounds = state.backgrounds.not_nil!
      backgrounds.selected.should eq 0
      backgrounds.current.not_nil![0].should eq 0x30_u8
      mem = blank_memory
      mem.write(20000_u16, 5_u8)
      backgrounds.update(mem)
      backgrounds.selected.should eq 1
      state.colour.rom_font_word(0x3D10_u16).should_not be_nil
    end
  end

  it "ignores a coloured ROM with no colour in its character set" do
    with_tmpdir do |dir|
      File.write(File.join(dir, "game.sna"), blank_sna)
      File.write(File.join(dir, "game.gfx"), blank_gfx)
      File.write(File.join(dir, "game.GFB"), Bytes.new(0x4000 * 8, 0_u8))

      state = Spectrum::Spec256::State.load_beside(File.join(dir, "game.sna"), blank_memory).not_nil!

      state.colour.rom_font_word(0x3D10_u16).should be_nil
    end
  end

  it "applies Bruce Lee's transparent paper quirk, by the name of its files" do
    with_tmpdir do |dir|
      gfx = blank_gfx
      gfx[2] = 0x07_u8 # 0x4000: pixel bit 2 (paper, the RAM is zero) has index 7
      %w[brucelee256 other].each do |stem|
        File.write(File.join(dir, "#{stem}.sna"), blank_sna)
        File.write(File.join(dir, "#{stem}.gfx"), gfx)
      end

      bruce = Spectrum::Spec256::State.load_beside(File.join(dir, "brucelee256.sna"), blank_memory).not_nil!
      other = Spectrum::Spec256::State.load_beside(File.join(dir, "other.sna"), blank_memory).not_nil!

      bruce.colour.index(0, 2).should eq 0_u8
      other.colour.index(0, 2).should eq 7_u8
    end
  end
end

describe "Api::TellyPeppr Spec256 colour" do
  it "turns on for a 48K snapshot with a .GFX, and off after reset" do
    with_tmpdir do |dir|
      File.write(File.join(dir, "game.sna"), blank_sna)
      gfx = blank_gfx
      gfx[7] = 0x30_u8 # 0x4000: leftmost pixel palette index 0x30, the rest 0
      File.write(File.join(dir, "game.gfx"), gfx)

      emu = Api::TellyPeppr.new("48k")
      emu.spec256_paper.should be_nil

      emu.load_file(File.join(dir, "game.sna"))
      paper = emu.spec256_paper.not_nil!
      paper.size.should eq 256 * 192 * 3
      # The first byte of the screen is 0, but index 0x30 is not 0xFF, so
      # the leftmost pixel is the Spec256 palette colour.
      {paper[0], paper[1], paper[2]}.should eq Spectrum::Spec256::Palette.rgb(0x30_u8)

      emu.spec256_enabled = false
      emu.spec256_paper.should be_nil

      emu.spec256_enabled = true
      emu.reset
      emu.spec256.should be_nil
    end
  end

  it "stays off for a snapshot without a .GFX" do
    with_tmpdir do |dir|
      File.write(File.join(dir, "plain.sna"), blank_sna)
      emu = Api::TellyPeppr.new("48k")
      emu.load_file(File.join(dir, "plain.sna"))
      emu.spec256.should be_nil
    end
  end
end

describe Api::Framebuffer do
  it "overlays the paper area of a composite and keeps the border" do
    emu = Api::TellyPeppr.new("48k")
    ula = emu.ula
    dims = ula.composite_dims
    comp = Bytes.new(dims[:width] * dims[:height] * 3, 7_u8)
    paper = Bytes.new(256 * 192 * 3, 9_u8)

    out = Api::Framebuffer.overlay_paper(ula, comp, paper)

    o = ((dims[:border_top]) * dims[:width] + dims[:border_x]) * 3
    out[o].should eq 9_u8
    out[0].should eq 7_u8
    comp[o].should eq 7_u8 # the input is not modified
  end
end
