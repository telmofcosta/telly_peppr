require "spec"
require "../../src/spectrum"

private alias ReadRules = Spectrum::Spec256::ReadRules
private alias Rule = Spectrum::Spec256::ReadRules::Rule
private alias ColourMemory = Spectrum::Spec256::ColourMemory
private alias Plane = Spectrum::Spec256::Plane

private def memory48k : Spectrum::Memory::Memory48K
  Spectrum::Memory::Memory48K.new(Bytes.new(0x4000, 0_u8))
end

# Writes `bytes` at the 256 addresses of `page`.
private def fill_page(memory : Spectrum::Memory::Memory48K, page : Int32, &) : Nil
  256.times { |low| memory.write(((page << 8) | low).to_u16, yield(low).to_u8!) }
end

private def mirror(low : Int32) : Int32
  (0...8).sum { |bit| ((low >> bit) & 1) << (7 - bit) }
end

describe ReadRules do
  describe "#hit?" do
    it "matches a page range and an opcode under a mask" do
      rules = ReadRules.new([Rule.new(0xBE, 0xBE, 0xB6_u8, 0xFF_u8)])

      rules.hit?(0xBE10_u16, 0xB6_u8).should be_true
      rules.hit?(0xBE10_u16, 0x7E_u8).should be_false # another opcode
      rules.hit?(0xBD10_u16, 0xB6_u8).should be_false # another page
    end

    it "matches any opcode with a mask of 0, and inverts with negate" do
      ReadRules.new([Rule.new(0x90, 0x92)]).hit?(0x9100_u16, 0x12_u8).should be_true
      ReadRules.new([Rule.new(0x90, 0x92)]).hit?(0x9300_u16, 0x12_u8).should be_false

      negated = ReadRules.new([Rule.new(0x40, 0xFF, 0x0A_u8, 0xEF_u8, true)])
      negated.hit?(0x8000_u16, 0x0A_u8).should be_false
      negated.hit?(0x8000_u16, 0x1A_u8).should be_false # 0x1A matches 0x0A under mask 0xEF
      negated.hit?(0x8000_u16, 0x7E_u8).should be_true
    end
  end

  describe ".reader_profile" do
    it "reads GFXReader, or else the name of the files" do
      ReadRules.reader_profile("Exolon", "anything").should eq 2
      ReadRules.reader_profile("Normal", "rene256").should be_nil # an explicit reader wins
      ReadRules.reader_profile(nil, "Rene256").should eq 4
      ReadRules.reader_profile(nil, "ThreeWeeks128k").should eq 6
      ReadRules.reader_profile(nil, "brucelee256").should be_nil
    end
  end

  describe ".table_rules" do
    it "finds the pages that only rearrange bits and have no colour of their own" do
      mem = memory48k
      fill_page(mem, 0x90) { |low| mirror(low) }      # a mirror table
      fill_page(mem, 0x93) { |low| ~low & 0xFF }      # a complement table
      fill_page(mem, 0x96) { |low| (low * 3) & 0xFF } # not a rearrangement
      fill_page(mem, 0x97) { |_| 0x55 }               # constant
      colour = ColourMemory.uncoloured(mem.ram_pages)

      rules = ReadRules.table_rules(mem, colour)

      # 0x90 and 0x93 are 3 pages apart: two runs. 0x96 and 0x97 are not tables.
      rules.map { |rule| {rule.first_page, rule.last_page} }.should eq [{0x90, 0x90}, {0x93, 0x93}]
      rules.all? { |rule| rule.mask == 0 }.should be_true
    end

    it "joins tables that are one page apart" do
      mem = memory48k
      fill_page(mem, 0x90) { |low| mirror(low) }
      fill_page(mem, 0x92) { |low| mirror(low) }
      colour = ColourMemory.uncoloured(mem.ram_pages)

      ReadRules.table_rules(mem, colour).map { |rule| {rule.first_page, rule.last_page} }.should eq [{0x90, 0x92}]
    end

    it "leaves out a page where many bytes have colour" do
      mem = memory48k
      fill_page(mem, 0x90) { |low| mirror(low) }
      colour = ColourMemory.uncoloured(mem.ram_pages)
      32.times do |low|
        colour.write(mem.ram_offset((0x9000 + low).to_u16), Plane.from_group(Bytes[1, 2, 3, 4, 5, 6, 7, 8]))
      end

      ReadRules.table_rules(mem, colour).should be_empty
    end

    it "keeps a page where only a few stray bytes have colour" do
      mem = memory48k
      fill_page(mem, 0x90) { |low| mirror(low) }
      colour = ColourMemory.uncoloured(mem.ram_pages)
      colour.write(mem.ram_offset(0x9010_u16), Plane.from_group(Bytes[1, 2, 3, 4, 5, 6, 7, 8]))

      ReadRules.table_rules(mem, colour).map { |rule| {rule.first_page, rule.last_page} }.should eq [{0x90, 0x90}]
    end
  end

  describe ".for" do
    it "joins the reader profile, GFXPrivateBCDE and the tables" do
      mem = memory48k
      fill_page(mem, 0x90) { |low| mirror(low) }
      colour = ColourMemory.uncoloured(mem.ram_pages)
      config = Spectrum::Spec256::Config.parse("GFXPrivateBCDE=1\nGFXReader=Renegade\n")

      pages = ReadRules.for(mem, colour, config, "whatever").rules.map { |rule| {rule.first_page, rule.last_page} }

      pages.should eq [{0xBE, 0xBE}, {0x40, 0xFF}, {0x90, 0x90}]
    end

    it "drops the stray colour of a table so each plane reads the plain byte" do
      mem = memory48k
      fill_page(mem, 0x90) { |low| mirror(low) }
      colour = ColourMemory.uncoloured(mem.ram_pages)
      offset = mem.ram_offset(0x9010_u16)
      colour.write(offset, Plane.from_group(Bytes[1, 2, 3, 4, 5, 6, 7, 8]))

      ReadRules.for(mem, colour, Spectrum::Spec256::Config.new, "whatever")

      colour.read(offset).should eq Plane.replicate(mem.peek(0x9010_u16))
    end
  end
end

describe Spectrum::Spec256::Config do
  it "reads GFXReader and GFXPrivateBCDE" do
    config = Spectrum::Spec256::Config.parse("GFXReader=Underwurlde\nGFXPrivateBCDE=1\n")
    config.gfx_reader.should eq "Underwurlde"
    config.gfx_private_bcde?.should be_true

    plain = Spectrum::Spec256::Config.parse("GFXPrivateBCDE=0\n")
    plain.gfx_reader.should be_nil
    plain.gfx_private_bcde?.should be_false
  end
end
