# When a game reads a table with an index that carries colour, the colour is
# kept by letting each plane read with the address ITS OWN registers give,
# instead of the real CPU's address. Plane p of the index then looks up
# table[plane p of the index], which rearranges the pixels of that plane the
# way the table rearranges the pixels of the byte. Without it, a sprite that a
# game mirrors through a table comes out with its colour lost.
#
# A rule says which reads are done that way: data reads whose address is in a
# range of pages (A15..A8) by an instruction whose opcode matches. The opcode
# is the last byte read in an M1 cycle: `xx` for `CB xx` and `ED xx`, `CB` for
# `DD CB d xx`. It is the MiSTer core's RUL1 read windows; see
# documentation/file_formats/spec256.md.
class Spectrum::Spec256::ReadRules
  # Matches when `((opcode ^ opcode_value) & mask) == 0`, inverted if `negate`.
  # A mask of 0 matches any opcode.
  record Rule, first_page : Int32, last_page : Int32, opcode : UInt8 = 0_u8, mask : UInt8 = 0_u8,
    negate : Bool = false

  # Rules of the games whose reader the .CFG names with GFXReader, or whose
  # files' name gives them away (from the MiSTer core's `LEGACY_PROFILES`).
  PROFILES = {
    1 => [Rule.new(0xF0, 0xFF, 0x0A_u8, 0xFF_u8)],
    2 => [Rule.new(0x64, 0x64, 0x1A_u8, 0xFF_u8)],
    3 => [Rule.new(0xF1, 0xF1, 0x0A_u8, 0xFF_u8), Rule.new(0xF2, 0xFF, 0xAE_u8, 0xFF_u8)],
    4 => [Rule.new(0xBE, 0xBE, 0xB6_u8, 0xFF_u8)],
    5 => [Rule.new(0x7B, 0x7B, 0xA0_u8, 0xFF_u8)],
    6 => [Rule.new(0x6B, 0x6B, 0xA0_u8, 0xFF_u8)],
  }

  # GFXPrivateBCDE=1: LD A,(BC) and LD A,(DE) in RAM.
  PRIVATE_BCDE = Rule.new(0x40, 0xFF, 0x0A_u8, 0xEF_u8)

  # The profile a GFXReader value, or failing that a file name, stands for.
  READER_NAMES = {
    "underw" => 1, "underwurlde" => 1, "sabrew" => 1, "sabrewulf" => 1,
    "exolon" => 2, "knlore" => 3, "knightlore" => 3,
    "rene" => 4, "renegade" => 4,
    "wally" => 5, "eawally" => 5, "everybodysawally" => 5,
    "threeweeks" => 6, "threeweeksinparadise" => 6,
  }

  getter rules : Array(Rule)

  def initialize(@rules : Array(Rule) = [] of Rule)
  end

  # True when a data read at `address` by an instruction with `opcode` is done
  # with each plane's own address.
  def hit?(address : UInt16, opcode : UInt8) : Bool
    page = (address >> 8).to_i
    @rules.any? do |rule|
      page >= rule.first_page && page <= rule.last_page &&
        ((((opcode ^ rule.opcode) & rule.mask) == 0) != rule.negate)
    end
  end

  # The rules for a game just loaded into `memory`: the profile of its reader,
  # GFXPrivateBCDE, and the bit-rearranging tables found in its RAM.
  def self.for(memory : Spectrum::Memory::RamMapped, colour : ColourMemory, config : Config,
               stem : String) : ReadRules
    rules = [] of Rule
    profile = reader_profile(config.gfx_reader, stem)
    rules.concat(PROFILES[profile]) if profile
    rules << PRIVATE_BCDE if config.gfx_private_bcde?
    pages = table_pages(memory, colour)
    make_plain(memory, colour, pages)
    rules.concat(runs(pages))
    new(rules)
  end

  def self.reader_profile(gfx_reader : String?, stem : String) : Int32?
    if gfx_reader
      return READER_NAMES[compact(gfx_reader)]?
    end
    compact_stem = compact(stem)
    READER_NAMES.each { |name, profile| return profile if compact_stem.includes?(name) }
    nil
  end

  private def self.compact(text : String) : String
    text.downcase.gsub(/[^a-z0-9]/, "")
  end

  # One rule (any opcode) per run of pages that hold a bit-rearranging table
  # with no colour of its own, joining runs that are one page apart.
  def self.table_rules(memory : Spectrum::Memory::RamMapped, colour : ColourMemory) : Array(Rule)
    runs(table_pages(memory, colour))
  end

  def self.table_pages(memory : Spectrum::Memory::RamMapped, colour : ColourMemory) : Array(Int32)
    (0x40..0xFF).select { |page| table?(memory, page) && !coloured?(memory, colour, page) }
  end

  private def self.runs(pages : Array(Int32)) : Array(Rule)
    runs = [] of Rule
    pages.each do |page|
      last = runs.last?
      if last && page - last.last_page <= 2
        runs[-1] = Rule.new(last.first_page, page)
      else
        runs << Rule.new(page, page)
      end
    end
    runs
  end

  # A table only rearranges pixels, so the colour a converter left on a few of
  # its bytes is dropped: each plane then reads the plain byte.
  private def self.make_plain(memory : Spectrum::Memory::RamMapped, colour : ColourMemory, pages : Array(Int32)) : Nil
    pages.each do |page|
      256.times do |low|
        address = ((page << 8) | low).to_u16
        offset = memory.ram_offset(address)
        colour.write(offset, Plane.replicate(memory.peek(address))) if offset >= 0
      end
    end
  end

  # True when every output bit of the 256 bytes at `page` is an input bit, its
  # negation or a constant, and the page is not one constant byte: then it
  # only rearranges pixels.
  private def self.table?(memory : Spectrum::Memory::RamMapped, page : Int32) : Bool
    table = Array(UInt8).new(256) { |low| memory.peek(((page << 8) | low).to_u16) }
    return false if table.uniq.size < 2
    8.times do |output|
      column = table.map { |entry| (entry >> output) & 1 }
      next if column.uniq.size == 1
      return false unless (0...8).any? do |input|
                            source = (0...256).map { |index| (index >> input) & 1 }
                            column == source || column == source.map { |bit| 1 - bit }
                          end
    end
    true
  end

  # Bytes of a table page that may carry colour without the page counting as
  # coloured: converters leave a few stray ones behind (Mad Mix 2's page 0x5B
  # has six).
  STRAY_COLOURED_BYTES = 16

  # True when more than a few bytes of the page have colour of its own (a plane
  # that differs).
  private def self.coloured?(memory : Spectrum::Memory::RamMapped, colour : ColourMemory, page : Int32) : Bool
    strays = 256.times.count do |low|
      address = ((page << 8) | low).to_u16
      offset = memory.ram_offset(address)
      offset >= 0 && colour.read(offset) != Plane.replicate(memory.peek(address))
    end
    strays > STRAY_COLOURED_BYTES
  end
end
