require "spec"
require "../../src/spectrum"

# Command-by-command specs for the point machine, written from the tables in
# the ULAX documents (ppu_pixel_ops.txt, ppu_special_ops.txt, mmu_dpu_ppu.txt,
# dux_z80_to_ppu.txt). Every example runs one Z80 instruction's worth of
# memory accesses through `PointMachine#run`.

private alias Vram = Spectrum::Ulax::Vram
private alias PointMachine = Spectrum::Ulax::PointMachine
private alias Octa = Spectrum::Ulax::Octa

private PAPER = Vram::ZX_PAPER
private INK   = Vram::ZX_INK
private TRANS = Vram::TRANSPARENT

# Eight distinct direct colours, 0x0101 to 0x0108, leftmost first.
private def colours(base : Int32 = 0x0100) : Array(UInt16)
  Array(UInt16).new(8) { |i| (base + i + 1).to_u16 }
end

private class Harness
  getter vram : Vram
  getter machine : PointMachine

  def initialize
    @vram = Vram.new
    @machine = PointMachine.new(@vram)
    @machine.full = true
  end

  private def locate : Proc(UInt16, {Int32, Int32}?)
    ->(address : UInt16) : {Int32, Int32}? { {2, address.to_i & 0x3FFF} }
  end

  def command_at(address : Int, command : Int) : Nil
    @vram.commands[2 * Vram::PAGE_BYTES + (address & 0x3FFF)] = command.to_u16
  end

  def pixels_at(address : Int, words) : Nil
    words.each_with_index { |word, k| @vram.set_raw_pixel(2, address & 0x3FFF, 7 - k, word.to_u16) }
  end

  def pixels(address : Int) : Array(UInt16)
    Array(UInt16).new(8) { |k| @vram.raw_pixel(2, address & 0x3FFF, 7 - k) }
  end

  # Runs `command` as the instruction at 0x8000 with the given read bytes
  # (address, value) and write bytes. `prefix` is a command at a prefix byte.
  def run(command : Int, reads : Array({Int32, Int32}) = [] of {Int32, Int32},
          writes : Array({Int32, Int32}) = [] of {Int32, Int32}, prefix : Int32? = nil) : Nil
    log = Spectrum::Spec256::AccessLog.new
    address = 0x8000
    if prefix
      command_at(address, prefix)
      log.add_read(address.to_u16, 0xED_u8, true, 0, true)
      address += 1
    end
    command_at(address, command)
    log.add_read(address.to_u16, 0_u8, true, 0, true)
    reads.each { |(where, value)| log.add_read(where.to_u16, value.to_u8, false, 0, false) }
    writes.each { |(where, value)| log.add_write(where.to_u16, value.to_u8, 0) }
    @machine.run(log, locate)
  end

  # Puts `words` in register `n` (n >= 2) with `put n,M`.
  def load(n : Int, words) : Nil
    pixels_at(0x9000, words)
    run(0x0100 | (n << 4) | 1, [{0x9000, 0}])
  end

  # The pixels of register `n`, read back with `put W,n` into 0xA000.
  def reg(n : Int) : Array(UInt16)
    pixels_at(0xA000, Array(UInt16).new(8, 0x7777_u16))
    run(0x0110 | n, writes: [{0xA000, 0}])
    pixels(0xA000)
  end
end

describe "PointMachine mix operations (smix)" do
  it "puts M, Z and X into a register" do
    h = Harness.new
    h.pixels_at(0x9000, colours)
    h.run(0x0131, [{0x9000, 0}])
    h.reg(3).should eq colours
    h.run(0x0140, [{0x9001, 0b1010_0000}])
    h.reg(4).should eq [INK, PAPER, INK, PAPER, PAPER, PAPER, PAPER, PAPER]
    h.run(0x0105, writes: [{0xA000, 0b0000_0001}])
    h.reg(5).should eq [PAPER, PAPER, PAPER, PAPER, PAPER, PAPER, PAPER, INK]
  end

  it "writes W for put W,reg and for put W,X" do
    h = Harness.new
    h.load(3, colours)
    h.run(0x0113, writes: [{0xA100, 0}])
    h.pixels(0xA100).should eq colours
    h.run(0x0100, writes: [{0xA101, 0b1100_0000}])
    h.pixels(0xA101).should eq [INK, INK, PAPER, PAPER, PAPER, PAPER, PAPER, PAPER]
  end

  it "does not write when the destination is a register" do
    h = Harness.new
    h.pixels_at(0xA200, colours)
    h.pixels_at(0x9000, colours(0x0200))
    h.run(0x0133, [{0x9000, 0}], [{0xA200, 0}])
    h.pixels(0xA200).should eq colours
  end

  it "skips transparent source pixels when t is 0 and copies them when t is 1" do
    h = Harness.new
    source = colours
    source[2] = TRANS
    h.pixels_at(0x9000, source)
    h.pixels_at(0xA300, colours(0x0300))
    h.run(0x0011, [{0x9000, 0}], [{0xA300, 0}])
    h.pixels(0xA300)[2].should eq 0x0303
    h.pixels(0xA300)[1].should eq 0x0102
    h.pixels_at(0xA301, colours(0x0300))
    h.run(0x0111, [{0x9000, 0}], [{0xA301, 0}])
    h.pixels(0xA301)[2].should eq TRANS
  end

  # ppu_pixel_ops.txt: rows are destination (p, i, d) by source (p, i, s).
  tables = {
    1 => "pisiiidis", # imask
    2 => "ppppispds", # pmask
    3 => "pisipsdds", # xmask
    4 => "pisipsddd", # xback
  }
  names = {1 => "imask", 2 => "pmask", 3 => "xmask", 4 => "xback"}
  tables.each do |operation, table|
    it "follows the #{names[operation]} table for every destination and source class" do
      dest_values = {'p' => PAPER, 'i' => INK, 'd' => 0x0111_u16}
      source_values = {'p' => PAPER, 'i' => INK, 's' => 0x0222_u16}
      row = 0
      {'p', 'i', 'd'}.each do |dest_class|
        {'p', 'i', 's'}.each do |source_class|
          h = Harness.new
          h.load(3, Array(UInt16).new(8, dest_values[dest_class]))
          h.pixels_at(0x9100, Array(UInt16).new(8, source_values[source_class]))
          h.run(0x0131 | (operation << 9), [{0x9100, 0}])
          expected = case table[row]
                     when 'p' then PAPER
                     when 'i' then INK
                     when 's' then source_values[source_class]
                     else          dest_values[dest_class]
                     end
          where = "#{names[operation]} dest #{dest_class} source #{source_class}"
          h.reg(3).should eq(Array(UInt16).new(8, expected)), where
          row += 1
        end
      end
    end
  end

  it "does bitwise or, and, xor on the low 15 bits of direct colours" do
    {5 => 0x1F3F, 6 => 0x0204, 7 => 0x1D3B}.each do |operation, expected|
      h = Harness.new
      h.load(3, Array(UInt16).new(8, 0x1234_u16))
      h.pixels_at(0x9100, Array(UInt16).new(8, 0x0F0F_u16))
      h.run(0x0131 | (operation << 9), [{0x9100, 0}])
      (h.reg(3)[0] & 0x7FFF).should eq expected.to_u16
    end
  end

  it "skips transparent source pixels in a mix when t is 0" do
    h = Harness.new
    h.load(3, colours)
    source = Array(UInt16).new(8, 0x0900_u16)
    source[4] = TRANS
    h.pixels_at(0x9100, source)
    h.run(0x0031, [{0x9100, 0}])
    h.reg(3)[4].should eq 0x0105
    h.reg(3)[3].should eq 0x0900
  end

  it "starts W transparent so an imask with t=0 writes only the source pixels it keeps" do
    h = Harness.new
    h.load(3, [PAPER, INK, 0x0222_u16, PAPER, INK, 0x0222_u16, PAPER, INK])
    h.pixels_at(0xA400, colours(0x0400))
    h.run(0x0213, writes: [{0xA400, 0}])
    h.pixels(0xA400).should eq [0x0401_u16, INK, 0x0222_u16, 0x0404_u16, INK, 0x0222_u16, 0x0407_u16, INK]
  end
end

describe "PointMachine pair operations (dmix)" do
  it "fills a register pair from Zz after two reads, the first read being the low register" do
    h = Harness.new
    h.pixels_at(0x9000, colours(0x0100))
    h.pixels_at(0x9001, colours(0x0200))
    h.run(0xC088)
    h.run(0x2140, [{0x9000, 0}, {0x9001, 0}])
    h.reg(4).should eq colours(0x0100)
    h.reg(5).should eq colours(0x0200)
  end

  it "fills a register pair from Mm" do
    h = Harness.new
    h.pixels_at(0x9000, colours(0x0100))
    h.pixels_at(0x9001, colours(0x0200))
    h.run(0x2141, [{0x9000, 0}, {0x9001, 0}])
    h.reg(4).should eq colours(0x0100)
    h.reg(5).should eq colours(0x0200)
  end

  it "copies a register pair to another with the high register to the high register" do
    h = Harness.new
    h.load(6, colours(0x0100))
    h.load(7, colours(0x0200))
    h.run(0x2146)
    h.reg(4).should eq colours(0x0100)
    h.reg(5).should eq colours(0x0200)
  end

  it "writes a pair to W high register first for an odd source number" do
    h = Harness.new
    h.load(4, colours(0x0100))
    h.load(5, colours(0x0200))
    h.run(0x2115, writes: [{0xA500, 0}, {0xA501, 0}])
    h.pixels(0xA500).should eq colours(0x0200)
    h.pixels(0xA501).should eq colours(0x0100)
  end

  it "writes a pair to W low register first for an even source number" do
    h = Harness.new
    h.load(4, colours(0x0100))
    h.load(5, colours(0x0200))
    h.run(0x2114, writes: [{0xA500, 0}, {0xA501, 0}])
    h.pixels(0xA500).should eq colours(0x0100)
    h.pixels(0xA501).should eq colours(0x0200)
  end

  it "fills an alternative pair when the destination number is odd" do
    h = Harness.new
    h.load(4, colours(0x0100))
    h.load(5, colours(0x0200))
    h.pixels_at(0x9000, colours(0x0300))
    h.pixels_at(0x9001, colours(0x0400))
    h.run(0xC088)
    h.run(0x2150, [{0x9000, 0}, {0x9001, 0}])
    h.reg(4).should eq colours(0x0100)
    h.run(0x5722) # exchange the alternative pair 5:4 with the main one
    h.reg(4).should eq colours(0x0300)
    h.reg(5).should eq colours(0x0400)
  end

  it "puts X in both halves of a pair when the source is X" do
    h = Harness.new
    h.run(0x2104, writes: [{0xA600, 0b1000_0000}])
    h.reg(4)[0].should eq INK
    h.reg(5)[0].should eq INK
  end
end

describe "PointMachine shifts and rotates (shrot)" do
  it "shifts a register left or right with each incoming pixel" do
    {
      1 => INK, 2 => PAPER, 3 => TRANS,
    }.each do |code, expected|
      h = Harness.new
      h.load(3, colours)
      h.run(0x5000 | code << 8 | 0x33)
      h.reg(3).should eq(colours[1..] + [expected])
    end
    h = Harness.new
    h.load(3, colours)
    h.run(0x5800 | 0x0100 | 0x33)
    h.reg(3).should eq([INK] + colours[0...7])
  end

  it "rotates left with the pixel that left" do
    h = Harness.new
    h.load(3, colours)
    h.run(0x5533)
    h.reg(3).should eq(colours[1..] + [colours[0]])
  end

  it "rotates right with the pixel that left" do
    h = Harness.new
    h.load(3, colours)
    h.run(0x5E33)
    h.reg(3).should eq([colours[7]] + colours[0...7])
  end

  it "shifts right arithmetically with the leftmost pixel" do
    h = Harness.new
    h.load(3, colours)
    h.run(0x5D33)
    h.reg(3).should eq([colours[0]] + colours[0...7])
  end

  it "shifts in the carry, which is the rightmost pixel of register 2" do
    h = Harness.new
    h.load(3, colours)
    h.load(2, Array(UInt16).new(8, 0x0AAA_u16))
    h.run(0x5433)
    h.reg(3).should eq(colours[1..] + [0x0AAA_u16])
  end

  it "sets the carry to the pixel a shift pushes out, and the next shift uses it" do
    h = Harness.new
    h.load(3, colours)
    h.load(4, colours(0x0200))
    h.run(0x5C33) # rr 3 with the old carry
    h.reg(2)[7].should eq colours[7]
    h.run(0x5C44) # rr 4 takes the carry the previous shift left
    h.reg(4)[0].should eq colours[7]
  end

  it "uses the old carry when a register shifts through the carry in place" do
    h = Harness.new
    h.load(2, Array(UInt16).new(8, 0x0BBB_u16))
    h.load(3, colours)
    h.run(0x5C33)
    h.reg(3)[0].should eq 0x0BBB
  end

  it "shifts memory into W from M, Z and X" do
    h = Harness.new
    h.pixels_at(0x9000, colours)
    h.run(0x5A11, [{0x9000, 0}], [{0xA700, 0}])
    h.pixels(0xA700).should eq([PAPER] + colours[0...7])
    h.run(0x5A10, [{0x9000, 0}], [{0xA701, 0}])
    h.pixels(0xA701).should eq Array(UInt16).new(8, PAPER)
  end

  it "copies the shifted value to a register as well when one is named" do
    h = Harness.new
    h.pixels_at(0x9000, colours)
    h.run(0x5A71, [{0x9000, 0}], [{0xA700, 0}])
    h.reg(7).should eq([PAPER] + colours[0...7])
  end

  it "shifts a register pair as one sixteen-pixel value" do
    h = Harness.new
    h.load(4, colours(0x0100))
    h.load(5, colours(0x0200))
    h.run(0x5254) # sla, high register 5 and low register 4: left
    h.reg(5).should eq(colours(0x0200)[1..] + [colours(0x0100)[0]])
    h.reg(4).should eq(colours(0x0100)[1..] + [PAPER])
    h.reg(2)[7].should eq colours(0x0200)[0]
  end

  it "shifts a pair right from the high register into the low one" do
    h = Harness.new
    h.load(4, colours(0x0100))
    h.load(5, colours(0x0200))
    h.run(0x5A54)
    h.reg(5).should eq([PAPER] + colours(0x0200)[0...7])
    h.reg(4).should eq([colours(0x0200)[7]] + colours(0x0100)[0...7])
  end
end

describe "PointMachine rld and rrd" do
  it "rotates four pixels left through a carry register, as rld" do
    h = Harness.new
    h.load(3, colours(0x0100))
    h.pixels_at(0x9000, colours(0x0200))
    h.run(0x5031, [{0x9000, 0}], [{0xA800, 0}])
    h.pixels(0xA800).should eq(colours(0x0200)[4..] + colours(0x0100)[4..])
    h.reg(3).should eq(colours(0x0100)[0...4] + colours(0x0200)[0...4])
  end

  it "rotates four pixels right through a carry register, as rrd" do
    h = Harness.new
    h.load(3, colours(0x0100))
    h.pixels_at(0x9000, colours(0x0200))
    h.run(0x5831, [{0x9000, 0}], [{0xA800, 0}])
    h.pixels(0xA800).should eq(colours(0x0100)[4..] + colours(0x0200)[0...4])
    h.reg(3).should eq(colours(0x0100)[0...4] + colours(0x0200)[4..])
  end

  it "swaps the halves of the operand when the carry register is the operand itself" do
    h = Harness.new
    h.load(3, colours)
    h.run(0x5833)
    h.reg(3).should eq(colours[4..] + colours[0...4])
  end
end

describe "PointMachine exchanges (ex)" do
  it "swaps the pairs the mask names with their alternative pairs" do
    h = Harness.new
    h.load(4, colours(0x0100))
    h.load(5, colours(0x0200))
    h.run(0x5722)
    h.reg(4).should_not eq colours(0x0100)
    h.run(0x5722)
    h.reg(4).should eq colours(0x0100)
    h.reg(5).should eq colours(0x0200)
  end

  it "swaps two single registers" do
    h = Harness.new
    h.load(4, colours(0x0100))
    h.load(6, colours(0x0200))
    h.run(0x5764)
    h.reg(4).should eq colours(0x0200)
    h.reg(6).should eq colours(0x0100)
  end

  it "swaps two register pairs" do
    h = Harness.new
    h.load(4, colours(0x0100))
    h.load(5, colours(0x0200))
    h.load(8, colours(0x0300))
    h.load(9, colours(0x0400))
    h.run(0x5748)
    h.reg(4).should eq colours(0x0300)
    h.reg(5).should eq colours(0x0400)
    h.reg(8).should eq colours(0x0100)
    h.reg(9).should eq colours(0x0200)
  end

  it "exchanges a register with the pixels read from memory, as ex (sp),hl does" do
    h = Harness.new
    h.load(8, colours(0x0100))
    h.load(9, colours(0x0200))
    h.pixels_at(0x9000, colours(0x0300))
    h.pixels_at(0x9001, colours(0x0400))
    h.run(0x5791, [{0x9000, 0}, {0x9001, 0}], [{0xA900, 0}, {0xA901, 0}])
    h.pixels(0xA900).should eq colours(0x0200)
    h.pixels(0xA901).should eq colours(0x0100)
    h.reg(9).should eq colours(0x0400)
    h.reg(8).should eq colours(0x0300)
  end
end

describe "PointMachine single-operand modifications (som)" do
  it "mirrors a register with rev" do
    h = Harness.new
    h.load(3, colours)
    h.run(0x5FC3)
    h.reg(3).should eq colours.reverse
  end

  it "mirrors a memory source into W with rev" do
    h = Harness.new
    h.pixels_at(0x9000, colours)
    h.run(0x5FC1, [{0x9000, 0}], [{0xAA00, 0}])
    h.pixels(0xAA00).should eq colours.reverse
  end

  it "swaps ink and paper with swip and replaces the others as the nibble says" do
    h = Harness.new
    h.load(3, [PAPER, INK, 0x0222_u16, PAPER, INK, 0x0222_u16, PAPER, INK])
    h.run(0x5F33) # swip with both swaps, others unchanged (PI=00, p=1, i=1)
    h.reg(3).should eq [INK, PAPER, 0x0222_u16, INK, PAPER, 0x0222_u16, INK, PAPER]
  end

  it "swaps only paper to ink with the i bit and only ink to paper with the p bit" do
    h = Harness.new
    h.load(3, [PAPER, INK, PAPER, INK, PAPER, INK, PAPER, INK])
    h.run(0x5F13)
    h.reg(3).should eq [INK, INK, INK, INK, INK, INK, INK, INK]
    h.load(3, [PAPER, INK, PAPER, INK, PAPER, INK, PAPER, INK])
    h.run(0x5F23)
    h.reg(3).should eq [PAPER, PAPER, PAPER, PAPER, PAPER, PAPER, PAPER, PAPER]
  end

  it "replaces the other pixels by SetInk with swip PI=01" do
    h = Harness.new
    h.load(3, [PAPER, INK, 0x0222_u16, PAPER, INK, 0x0222_u16, PAPER, INK])
    h.run(0x5F43) # PI=01 alone: the other pixels become SetInk, paper and ink stay
    h.reg(3)[2].should eq INK
    h.reg(3)[0].should eq PAPER
    h.reg(3)[1].should eq INK
  end

  it "loads the translation register with stras and reads it back through FFF0 to FFF7" do
    h = Harness.new
    h.load(3, colours)
    h.run(0x5FF3)
    h.pixels_at(0x9200, [0xFFF0_u16, 0xFFF1_u16, 0xFFF7_u16, PAPER, INK, PAPER, INK, PAPER])
    h.run(0xC088) # tags on
    h.run(0x0130, [{0x9200, 0}])
    h.reg(3).should eq [colours[7], colours[6], colours[0], PAPER, INK, PAPER, INK, PAPER]
  end

  it "fills a register with SetInk and SetPaper pixels with rip" do
    h = Harness.new
    h.run(0x5F03)
    h.reg(3).all? { |word| word == INK || word == PAPER }.should be_true
  end
end

describe "PointMachine pixel setting (set)" do
  it "sets all of W to paper or ink" do
    h = Harness.new
    {0x6000 => PAPER, 0x6800 => INK}.each do |command, expected|
      h.run(command, writes: [{0xAC00, 0}])
      h.pixels(0xAC00).should eq Array(UInt16).new(8, expected)
    end
  end

  it "writes nothing when W is set to transparent" do
    h = Harness.new
    h.pixels_at(0xAC00, colours)
    h.run(0x7800, writes: [{0xAC00, 0}])
    h.pixels(0xAC00).should eq colours
  end

  it "sets one pixel of a register with set# and writes it to W with the others transparent" do
    h = Harness.new
    h.load(3, colours)
    h.pixels_at(0xAC01, colours(0x0500))
    h.run(0x6A13, writes: [{0xAC01, 0}]) # pixel 2 = ink, in register 3 and W
    h.reg(3)[5].should eq INK
    h.reg(3)[0].should eq colours[0]
    pixels = h.pixels(0xAC01)
    pixels[5].should eq INK
    pixels[0].should eq 0x0501
  end

  it "sets every pixel of the operand register and copies it to the other" do
    h = Harness.new
    h.run(0x6834)
    h.reg(3).should eq Array(UInt16).new(8, INK)
    h.reg(4).should eq Array(UInt16).new(8, INK)
  end

  it "sets the carry pixel from the carry value" do
    h = Harness.new
    h.load(2, colours)
    h.run(0x7033)
    h.reg(3).should eq Array(UInt16).new(8, colours[7])
  end

  it "sets one pixel of a source register and writes it to W" do
    h = Harness.new
    h.pixels_at(0x9000, colours)
    h.run(0x6C11, [{0x9000, 0}], [{0xAC02, 0}])
    h.pixels(0xAC02)[3].should eq INK
    h.pixels(0xAC02)[0].should eq colours[0]
  end
end

describe "PointMachine reading with tags (DPU)" do
  it "makes M the pixels and Z the data byte in the active colours with tags disabled" do
    h = Harness.new
    h.pixels_at(0x9000, colours)
    h.run(0x0131, [{0x9000, 0b1000_0001}])
    h.reg(3).should eq colours
    h.run(0x0130, [{0x9000, 0b1000_0001}])
    h.reg(3).should eq [INK, PAPER, PAPER, PAPER, PAPER, PAPER, PAPER, INK]
  end

  it "reads through a leftmost tag: ink is pixel 6, paper pixel 5" do
    h = Harness.new
    h.pixels_at(0x9000, [0xFFFD_u16, 0x7FE0_u16, 0x03E0_u16, 0, 0, 0, 0, 0])
    h.run(0xC088)
    h.run(0x0130, [{0x9000, 0b1010_0000}])
    h.reg(3).should eq [0x7FE0_u16, 0x03E0_u16, 0x7FE0_u16, 0x03E0_u16, 0x03E0_u16, 0x03E0_u16, 0x03E0_u16, 0x03E0_u16]
  end

  it "reads through a rightmost tag: ink is pixel 1, paper pixel 2" do
    h = Harness.new
    h.pixels_at(0x9000, [0, 0, 0, 0, 0, 0x03E0_u16, 0x7FE0_u16, 0xFFFD_u16])
    h.run(0xC088)
    h.run(0x0130, [{0x9000, 0b1000_0000}])
    h.reg(3)[0].should eq 0x7FE0
    h.reg(3)[1].should eq 0x03E0
  end

  it "gives the leftmost tag priority" do
    h = Harness.new
    h.pixels_at(0x9000, [0xFFFD_u16, 0x1111_u16, 0x2222_u16, 0, 0, 0x3333_u16, 0x4444_u16, 0xFFFD_u16])
    h.run(0xC088)
    h.run(0x0130, [{0x9000, 0xFF}])
    h.reg(3)[0].should eq 0x1111
  end

  it "makes the colours of a permanent tag active and those of a temporary tag only for the read" do
    h = Harness.new
    h.pixels_at(0x9000, [0xFFFC_u16, 0x1111_u16, 0x2222_u16, 0, 0, 0, 0, 0])
    h.pixels_at(0x9100, [0xFFFD_u16, 0x5555_u16, 0x6666_u16, 0, 0, 0, 0, 0])
    h.run(0xC088)
    h.run(0x0130, [{0x9000, 0xFF}])
    h.machine.set_ink.should eq 0x1111
    h.run(0x0130, [{0x9100, 0xFF}])
    h.reg(3)[0].should eq 0x5555
    h.machine.set_ink.should eq 0x1111
  end

  it "reads the pixels unchanged into M when a tag is found with tags enabled, as the data byte in the tag colours" do
    h = Harness.new
    h.pixels_at(0x9000, [0xFFFD_u16, 0x1111_u16, 0x2222_u16, 0, 0, 0, 0, 0])
    h.run(0xC088)
    h.run(0x0131, [{0x9000, 0x80}])
    h.reg(3)[0].should eq 0x1111
    h.reg(3)[1].should eq 0x2222
  end

  it "replaces ZXPaper and ZXInk by SetPaper and SetInk in Z when tags are enabled and no tag is found" do
    h = Harness.new
    h.pixels_at(0x9000, [PAPER, INK, PAPER, INK, 0x0777_u16, PAPER, INK, PAPER])
    h.run(0xC02A)
    h.run(0x0130, [{0x9000, 0}])
    h.reg(3)[0].should eq Vram.standard_colour(2)
    h.reg(3)[1].should eq Vram.standard_colour(10)
    h.reg(3)[4].should eq 0x0777
  end

  it "substitutes FFF8 and FFF9 by SetPaper and SetInk inside a tag" do
    h = Harness.new
    h.pixels_at(0x9000, [0xFFFC_u16, 0xFFF9_u16, 0xFFF8_u16, 0, 0, 0, 0, 0])
    h.run(0xC02A)
    h.run(0x0130, [{0x9000, 0x80}])
    h.reg(3)[0].should eq Vram.standard_colour(10)
  end
end

describe "PointMachine service commands" do
  it "loads the reference paper and ink as the active colours" do
    h = Harness.new
    h.run(0xC02A)
    h.machine.set_paper.should eq Vram.standard_colour(2)
    h.machine.set_ink.should eq Vram.standard_colour(10)
  end

  it "returns to ZXPaper and ZXInk with C888" do
    h = Harness.new
    h.run(0xC02A)
    h.run(0xC888)
    h.machine.set_paper.should eq PAPER
    h.machine.set_ink.should eq INK
  end

  it "loads only the paper with 1100 tt11 10dd pppp and only the ink with 01dd iiii" do
    h = Harness.new
    h.run(0xC383)
    h.machine.set_paper.should eq Vram.standard_colour(3)
    h.machine.set_ink.should eq INK
    h.run(0xC345)
    h.machine.set_ink.should eq Vram.standard_colour(5)
  end

  it "moves the colour ring pointer and keeps a separate pair per element" do
    h = Harness.new
    h.run(0xC12A) # pointer up, then load
    h.run(0xC7EE) # pointer down, no load: back to the first element
    h.machine.set_paper.should eq PAPER
    h.machine.set_ink.should eq INK
    h.run(0xC7DE) # up again: the element loaded before
    h.machine.set_paper.should eq Vram.standard_colour(2)
    h.machine.set_ink.should eq Vram.standard_colour(10)
  end

  it "loads the active colours from a register: a tag, or an attribute spelt in pixels" do
    h = Harness.new
    h.load(15, [0xFFFD_u16, 0x1111_u16, 0x2222_u16, 0, 0, 0, 0, 0])
    h.run(0xC30F)
    h.machine.set_ink.should eq 0x1111
    h.machine.set_paper.should eq 0x2222
    attr = [PAPER, INK, PAPER, PAPER, INK, PAPER, PAPER, PAPER] # bits 01001000 = paper 1, ink 0
    h.load(14, attr)
    h.run(0xC30E)
    h.machine.set_paper.should eq Vram.standard_colour(9) # bit 6 is bright
    h.machine.set_ink.should eq INK                       # reference number 8 is the special ZXInk
  end

  it "disables and enables tags with the tt bits" do
    h = Harness.new
    h.pixels_at(0x9000, [0xFFFC_u16, 0x1111_u16, 0x2222_u16, 0, 0, 0, 0, 0])
    h.run(0xC888)
    h.run(0x0130, [{0x9000, 0x80}])
    h.reg(3)[0].should eq INK
    h.run(0xC088)
    h.run(0x0130, [{0x9000, 0x80}])
    h.reg(3)[0].should eq 0x1111
  end

  it "loads palette entries from the reference colours when tt is 11" do
    h = Harness.new
    h.run(0xCC2A)
    h.vram.palette[0x7E00].should eq Vram.standard_colour(2)
    h.vram.palette[0x7E01].should eq Vram.standard_colour(10)
  end

  it "loads palette entries from the tag a register holds" do
    h = Harness.new
    h.load(14, [0xFFFD_u16, 0x7FE0_u16, 0x03E0_u16, 0, 0, 0, 0, 0])
    h.run(0xCF0E)
    h.vram.palette[0x7E00].should eq 0x03E0
    h.vram.palette[0x7E01].should eq 0x7FE0
  end

  it "moves the palette pointer after loading, not before" do
    h = Harness.new
    h.run(0xCD2A) # load, then pointer up
    h.run(0xCC3B)
    h.vram.palette[0x7E00].should eq Vram.standard_colour(2)
    h.vram.palette[0x7E02].should eq Vram.standard_colour(3)
  end

  it "does not load indirect colours into the palette" do
    h = Harness.new
    h.run(0xCC88)
    h.vram.palette[0x7E00].should eq 0
  end

  it "makes the palette ring words reachable through FFFA and FFFB" do
    h = Harness.new
    h.pixels_at(0x9000, [0xFFFC_u16, 0xFFFB_u16, 0xFFFA_u16, 0, 0, 0, 0, 0])
    h.run(0xC088)
    h.run(0x0130, [{0x9000, 0x80}])
    h.reg(3)[0].should eq 0xFE01
  end

  it "loads two indices from the palette pointer with C3CA" do
    h = Harness.new
    h.run(0xC3CA)
    h.machine.set_paper.should eq 0xFE00
    h.machine.set_ink.should eq 0xFE01
  end
end

describe "PointMachine mode, table commands and protection" do
  it "switches to auto mode with C330 and back to FULL with CFFm" do
    h = Harness.new
    h.run(0xC330)
    h.machine.full?.should be_false
    h.run(0xCFF3)
    h.machine.full?.should be_true
  end

  it "runs the auto command when not in FULL mode" do
    h = Harness.new
    h.machine.full = false
    h.pixels_at(0xA000, Array(UInt16).new(8, 0x0555_u16))
    h.run(0x0133, writes: [{0xA000, 0x80}])
    h.pixels(0xA000)[0].should eq INK
  end

  it "looks a table command up in the dynamic page by the Z80 opcode byte" do
    h = Harness.new
    h.vram.dynamic[0x0100 | 0x00] = 0x0113
    h.load(3, colours)
    h.run(0xF010, writes: [{0xB000, 0}])
    h.pixels(0xB000).should eq colours
  end

  it "does not write a pixel group a protection mark covers while the general mask matches" do
    h = Harness.new
    h.machine.protect_mask = 3
    h.pixels_at(0xA000, colours)
    h.command_at(0xA000, 0xC333)
    h.run(0x0100, writes: [{0xA000, 0x80}])
    h.pixels(0xA000).should eq colours
    h.machine.protect_mask = 0
    h.run(0x0100, writes: [{0xA000, 0x80}])
    h.pixels(0xA000)[0].should eq INK
  end

  it "runs the command at a prefix byte before the command of the next byte" do
    h = Harness.new
    h.load(3, colours)
    h.run(0x0113, writes: [{0xB100, 0}], prefix: 0x5FC3)
    h.pixels(0xB100).should eq colours.reverse
  end
end
