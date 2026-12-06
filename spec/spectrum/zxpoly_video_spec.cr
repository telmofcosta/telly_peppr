require "spec"
require "../../src/spectrum"

# Section 14 of docs/ZXPOLY.MD: the video combiner.

private alias Board = Spectrum::ZxPoly::Board
private alias ULA = Spectrum::ULA::ULAZxPoly

private N = 0xBE # a normal component
private B = 0xFF # a bright component

private def make_board : Board
  Board.new(Bytes.new(0x4000), Bytes.new(0x4000), Bytes.new(0x4000))
end

# Sets the first bitmap byte (top-left 8 pixels) and the first attribute of module `n`'s screen.
private def screen(board : Board, n : Int32, bitmap : UInt8, attr : UInt8) : Nil
  m = board.modules[n]
  board.heap[m.cell(m.screen_bank, 0)] = bitmap
  board.heap[m.cell(m.screen_bank, 0x1800)] = attr
end

# Paints a whole frame and returns the colours of the 2x2 block of source pixel (x, 0):
# A top left, B top right, C bottom left, D bottom right.
private def block(board : Board, x : Int32 = 0) : Array({Int32, Int32, Int32})
  ula = board.ula
  ula.begin_frame(0_i64)
  ula.render_screen
  px = ULA::PICTURE_PAPER[:x] + x * 2
  py = ULA::PICTURE_PAPER[:y]
  { {px, py}, {px + 1, py}, {px, py + 1}, {px + 1, py + 1} }.to_a.map do |(bx, by)|
    o = (by * ULA::PICTURE_W + bx) * 3
    {ula.picture[o].to_i32, ula.picture[o + 1].to_i32, ula.picture[o + 2].to_i32}
  end
end

private def all(rgb : {Int32, Int32, Int32}) : Array({Int32, Int32, Int32})
  [rgb, rgb, rgb, rgb]
end

private def mode(board : Board, n : Int32) : Nil
  board.port_3d00 = (n << 2).to_u8
end

describe Spectrum::ULA::ULAZxPoly do
  it "uses the specification's palette: 0xBE normal, 0xFF bright, bright black is black" do
    ULA::PALETTE_ZXPOLY[0].should eq({0_u8, 0_u8, 0_u8})
    ULA::PALETTE_ZXPOLY[1].should eq({0_u8, 0_u8, 0xBE_u8})
    ULA::PALETTE_ZXPOLY[2].should eq({0xBE_u8, 0_u8, 0_u8})
    ULA::PALETTE_ZXPOLY[4].should eq({0_u8, 0xBE_u8, 0_u8})
    ULA::PALETTE_ZXPOLY[7].should eq({0xBE_u8, 0xBE_u8, 0xBE_u8})
    ULA::PALETTE_ZXPOLY[8].should eq({0_u8, 0_u8, 0_u8})
    ULA::PALETTE_ZXPOLY[14].should eq({0xFF_u8, 0xFF_u8, 0_u8})
  end

  it "paints the border with the #FE colour around every mode" do
    board = make_board
    mode(board, 4)
    board.ula.border_color = 1_u8
    block(board)
    board.ula.picture[0, 3].to_a.should eq([0_u8, 0_u8, 0xBE_u8])
  end

  describe "mode 4" do
    it "forms (CPU3 << 3) | (CPU0 << 2) | (CPU1 << 1) | CPU2: a lone CPU1 pixel is red" do
      board = make_board
      mode(board, 4)
      screen(board, 1, 0x80_u8, 0x38_u8)
      block(board).should eq(all({N, 0, 0}))
    end

    it "makes CPU0 green, CPU2 blue, and CPU3 bright" do
      board = make_board
      mode(board, 4)
      screen(board, 0, 0x80_u8, 0_u8)
      screen(board, 3, 0x80_u8, 0_u8)
      block(board).should eq(all({0, B, 0}))
      screen(board, 0, 0x00_u8, 0_u8)
      screen(board, 2, 0x80_u8, 0_u8)
      block(board).should eq(all({0, 0, B}))
    end

    it "does not read the attributes" do
      board = make_board
      mode(board, 4)
      4.times { |plane| screen(board, plane, 0x00_u8, 0x7F_u8) }
      block(board).should eq(all({0, 0, 0}))
    end
  end

  it "shows one module's ink or paper in modes 0-3" do
    board = make_board
    screen(board, 0, 0x80_u8, 0x04_u8)        # ink green
    screen(board, 2, 0x80_u8, 0x01_u8 | 0x30) # ink blue, paper yellow
    screen(board, 3, 0x00_u8, 0x48_u8)        # bright, paper blue
    mode(board, 0)
    block(board).should eq(all({0, N, 0}))
    mode(board, 2)
    block(board).should eq(all({0, 0, N}))
    mode(board, 3)
    block(board).should eq(all({0, 0, B}))
  end

  it "puts module 0, 1, 2, 3 in the A, B, C, D corners in mode 5, each with its own colours" do
    board = make_board
    mode(board, 5)
    screen(board, 0, 0x80_u8, 0x04_u8) # set, ink green
    screen(board, 1, 0x00_u8, 0x10_u8) # clear, paper red
    screen(board, 2, 0x80_u8, 0x01_u8) # set, ink blue
    screen(board, 3, 0x00_u8, 0x38_u8) # clear, paper white
    block(board).should eq([{0, N, 0}, {N, 0, 0}, {0, 0, N}, {N, N, N}])
  end

  describe "mode 6" do
    it "fills the block with module 0's ink when its ink and paper are the same" do
      board = make_board
      mode(board, 6)
      screen(board, 0, 0x00_u8, 0x1B_u8) # ink 3 = paper 3
      screen(board, 1, 0x80_u8, 0x00_u8)
      block(board).should eq(all({N, 0, N}))
    end

    it "is mode 4 otherwise" do
      board = make_board
      mode(board, 6)
      screen(board, 0, 0x00_u8, 0x38_u8)
      screen(board, 1, 0x80_u8, 0x00_u8)
      block(board).should eq(all({N, 0, 0}))
    end
  end

  describe "mode 7" do
    it "with module 0's flash bit clear, places the four bitmaps as in mode 5 in module 0's colours" do
      board = make_board
      mode(board, 7)
      screen(board, 0, 0x80_u8, 0x2A_u8) # ink red, paper cyan
      screen(board, 1, 0x00_u8, 0x00_u8)
      screen(board, 2, 0x80_u8, 0x00_u8)
      screen(board, 3, 0x00_u8, 0x00_u8)
      red = {N, 0, 0}
      cyan = {0, N, N}
      block(board).should eq([red, cyan, red, cyan])
    end

    it "with the flash bit set, fills with the ink when ink and paper match, else is mode 4" do
      board = make_board
      mode(board, 7)
      screen(board, 0, 0x80_u8, 0x80_u8 | 0x24_u8) # flash, ink 4 = paper 4
      block(board).should eq(all({0, N, 0}))
      screen(board, 0, 0x00_u8, 0x80_u8 | 0x38_u8) # flash, ink 0, paper 7
      screen(board, 1, 0x80_u8, 0x00_u8)
      block(board).should eq(all({N, 0, 0}))
    end
  end

  it "shows the screen in the bank #7FFD bit 3 selects, for each module on its own" do
    board = make_board
    mode(board, 4)
    m = board.modules[1]
    board.heap[m.cell(7, 0)] = 0x80_u8
    block(board).should eq(all({0, 0, 0}))
    m.port_7ffd = 0x08_u8
    block(board).should eq(all({N, 0, 0}))
  end

  it "reads a module's screen at its own heap base" do
    board = make_board
    mode(board, 4)
    board.modules[2].r0 = 0_u8 # module 2 now shows module 0's screen
    screen(board, 0, 0x80_u8, 0_u8)
    block(board).should eq(all({0, N, N}))
  end
end
