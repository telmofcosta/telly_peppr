# A loaded Spec256 game: the live colour of its RAM and the settings that sat
# beside the snapshot.
class Spectrum::Spec256::State
  getter colour : ColourMemory
  getter config : Config
  getter shadow : Shadow?
  getter backgrounds : Backgrounds?
  getter rules : ReadRules

  def initialize(@colour : ColourMemory, @config = Config.new, @backgrounds : Backgrounds? = nil,
                 @rules : ReadRules = ReadRules.new)
    @shadow = nil
  end

  # Starts tracking colour through the instructions `cpu` runs, from its
  # current registers. `run_instruction` must then be called before each step.
  def attach(cpu : Z80::CPU, memory : Spectrum::Memory::RamMapped,
             ula : Spectrum::ULA::ULA48K) : Nil
    @shadow = Shadow.new(@colour, cpu, memory, ula, @rules)
  end

  def run_instruction : Nil
    @shadow.try &.run_instruction
  end

  # Looks for `NAME.GFX` (and `NAME.CFG`, and on a 128K machine `NAME.GF0` to
  # `NAME.GF7`) next to the snapshot at `path`, ignoring case. `memory` holds
  # the snapshot just loaded. Returns nil when there is no .GFX of the 48K size.
  def self.load_beside(path : String,
                       memory : Spectrum::Memory::RamMapped) : State?
    dir = File.dirname(path)
    stem = File.basename(path, File.extname(path)).downcase
    names = Dir.children(dir)
    beside = ->(extension : String) { names.find { |name| name.downcase == "#{stem}.#{extension}" } }

    gfx_name = beside.call("gfx")
    return unless gfx_name
    gfx_path = File.join(dir, gfx_name)
    return unless File.size(gfx_path) == Spectrum::Snapshot::GfxFile::FILE_SIZE

    colour = ColourMemory.uncoloured(memory.ram_pages)
    colour.load_gfx(Spectrum::Snapshot::GfxFile.load(gfx_path), memory)
    if memory.is_a?(Spectrum::Memory::Memory128K)
      8.times do |bank|
        name = beside.call("gf#{bank}")
        next unless name
        data = File.read(File.join(dir, name)).to_slice
        colour.load_bank(bank, data) if data.size == ColourMemory::BANK_SIZE * 8
      end
    end

    transparent = Quirks.transparent_paper(stem)
    colour.clear_paper(transparent, memory.ram_pages)
    rom_font_file(dir, names, stem).try do |rom_path|
      colour.load_rom_font(File.read(rom_path).to_slice, memory.basic_rom, transparent)
    end

    cfg_name = beside.call("cfg")
    config = Config.new
    probes = [] of Backgrounds::Probe
    if cfg_name
      cfg_path = File.join(dir, cfg_name)
      config = Config.load(cfg_path)
      probes = Backgrounds.parse_probes(File.read(cfg_path, encoding: "ISO-8859-1"))
    end
    new(colour, config, load_backgrounds(dir, names, stem, probes),
      ReadRules.for(memory, colour, config, stem))
  end

  # The colour state of an .ezx package already loaded into `memory`. `stem` is
  # the lower-case name of the file, for the per-game quirks.
  def self.from_ezx(image : Ezx::Image, memory : Spectrum::Memory::RamMapped, stem : String) : State
    colour = ColourMemory.uncoloured(memory.ram_pages)
    # Which RAM bank each 16 KB of the machine's RAM holds: the 48K has banks 5,
    # 2 and the one at 0xC000; the 128K has all eight.
    layout = memory.ram_pages.size == 1 ? [5, 2, image.bank_c000.to_i] : (0...Ezx::RAM_BANKS).to_a
    layout.each_with_index do |bank, position|
      data = image.colour_banks[bank]?
      colour.load_at(position * ColourMemory::BANK_SIZE, data) if data
    end

    transparent = Quirks.transparent_paper(stem)
    colour.clear_paper(transparent, memory.ram_pages)
    image.colour_banks[Ezx::ROM_COLOUR_BANK]?.try do |rom|
      colour.load_rom_font(rom, memory.basic_rom, transparent)
    end

    images = {} of Int32 => Bytes
    image.backgrounds.each { |number, file| images[number] = Backgrounds.crop(file) }
    probes = Backgrounds.parse_probes(image.config_text)
    backgrounds = images.empty? ? nil : Backgrounds.new(images, probes)
    config = Config.parse(image.config_text)
    new(colour, config, backgrounds, ReadRules.for(memory, colour, config, stem))
  end

  # The coloured ROM beside the snapshot: `NAME.GFB`, or else `ROM0.GFX`. The
  # first one holding a full 16 KB ROM (131072 bytes, maybe a trailer).
  private def self.rom_font_file(dir : String, names : Array(String), stem : String) : String?
    ["#{stem}.gfb", "rom0.gfx"].each do |wanted|
      name = names.find { |candidate| candidate.downcase == wanted }
      next unless name
      path = File.join(dir, name)
      return path if File.size(path) >= 0x4000 * 8
    end
    nil
  end

  # Every `NAME.B00` to `NAME.B99` beside the snapshot, or nil when there is none.
  private def self.load_backgrounds(dir : String, names : Array(String), stem : String,
                                    probes : Array(Backgrounds::Probe)) : Backgrounds?
    images = {} of Int32 => Bytes
    100.times do |number|
      suffix = ".b#{number.to_s.rjust(2, '0')}"
      name = names.find { |candidate| candidate.downcase == "#{stem}#{suffix}" }
      next unless name
      path = File.join(dir, name)
      images[number] = Backgrounds.crop(File.read(path).to_slice) if File.size(path) == Backgrounds::FILE_SIZE
    end
    images.empty? ? nil : Backgrounds.new(images, probes)
  end

  # Chooses the background the game's memory calls for (see Backgrounds).
  def update_background(memory : Spectrum::Memory::RamMapped) : Nil
    @backgrounds.try &.update(memory)
  end

  # 256x192x3 RGB24 of the screen bytes `screen` (6912 bytes), in colour.
  # `base` is the screen's offset in the colour memory.
  def render(screen : Bytes, base : Int32 = 0) : Bytes?
    Renderer.render(screen, @colour, @config, base, @backgrounds.try(&.current))
  end
end
