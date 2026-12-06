require "spec"
require "../../src/spectrum"

private alias Zxp = Spectrum::Snapshot::ZxpFile

# Builds a .zxp byte by byte from the layout in zxpfile.cr. CPU k's register n (AF=0 ... IR=10) is
# 0x1000 * (n + 1) + k. CPU 0 carries page 2 filled with 0x55 and page 5 filled with 0x66; the
# others carry no pages.
private def sample_zxp(port_3d00 : UInt8 = 0x91_u8, r0 : Array(UInt8) = [0x00_u8, 0x12_u8, 0x14_u8, 0x16_u8],
                       cpu0_pages : Array(Int32) = [2, 5]) : Bytes
  io = IO::Memory.new
  io.write_bytes(0xC0BA0100_u32, IO::ByteFormat::BigEndian)
  io.write_bytes(0x00000007_u32, IO::ByteFormat::BigEndian) # flags
  io.write_byte(port_3d00)
  io.write_byte(0xF5_u8) # #FE: border 5
  4.times do |k|
    io.write_byte((0x10 + k).to_u8) # #7FFD
    io.write_byte(r0[k])
    io.write_byte((0x20 + k).to_u8) # R1
    io.write_byte((0x30 + k).to_u8) # R2
    io.write_byte((0x40 + k).to_u8) # R3
  end
  11.times do |reg|
    4.times { |k| io.write_bytes((0x1000 * (reg + 1) + k).to_u16, IO::ByteFormat::BigEndian) }
  end
  io.write(Bytes[1, 2, 0, 1])                                                    # IM
  io.write(Bytes[1, 0, 1, 0])                                                    # IFF1
  io.write(Bytes[0, 1, 0, 1])                                                    # IFF2
  4.times { |k| io.write_bytes((0x8000 + k).to_u16, IO::ByteFormat::BigEndian) } # PC
  4.times { |k| io.write_bytes((0xF000 + k).to_u16, IO::ByteFormat::BigEndian) } # SP
  io.pos.should eq(Zxp::HEADER_SIZE)
  4.times do |k|
    pages = k == 0 ? cpu0_pages : [] of Int32
    io.write_byte(pages.size.to_u8)
    pages.each do |index|
      io.write_byte(index.to_u8)
      io.write(Bytes.new(Zxp::PAGE_SIZE, index == 2 ? 0x55_u8 : 0x66_u8))
    end
  end
  io.to_slice
end

private def make_board : Spectrum::ZxPoly::Board
  Spectrum::ZxPoly::Board.new(Bytes.new(0x4000), Bytes.new(0x4000), Bytes.new(0x4000))
end

describe Spectrum::Snapshot::ZxpFile do
  it "reads the header fields at their offsets" do
    image = Zxp.parse(sample_zxp)
    image.flags.should eq(7)
    image.port_3d00.should eq(0x91)
    image.port_fe.should eq(0xF5)
    c = image.cpus[2]
    c.port_7ffd.should eq(0x12)
    c.r.to_a.should eq([0x14_u8, 0x22_u8, 0x32_u8, 0x42_u8])
    {c.af, c.af_alt, c.bc, c.bc_alt, c.de, c.de_alt, c.hl, c.hl_alt, c.ix, c.iy, c.ir}.to_a
      .should eq((0...11).map { |reg| (0x1000 * (reg + 1) + 2).to_u16 })
    c.im.should eq(0)
    c.iff1?.should be_true
    c.iff2?.should be_false
    c.pc.should eq(0x8002)
    c.sp.should eq(0xF002)
    image.cpus[0].pages.map(&.[0]).should eq([2, 5])
    image.cpus[1].pages.should be_empty
  end

  it "puts the machine in the snapshot's state" do
    board = make_board
    Zxp.apply(Zxp.parse(sample_zxp), board)
    board.port_3d00.should eq(0x91)
    board.ula.border_color.should eq(5)
    m = board.modules[1]
    {m.port_7ffd, m.r0, m.r1, m.r2, m.r3}.should eq({0x11, 0x12, 0x21, 0x31, 0x41})
    cpu = board.cpu(1)
    {cpu.af, cpu.af_shadow, cpu.bc, cpu.de, cpu.hl, cpu.ix, cpu.iy}
      .should eq({0x1001, 0x2001, 0x3001, 0x5001, 0x7001, 0x9001, 0xA001})
    {cpu.b_shadow, cpu.c_shadow, cpu.d_shadow, cpu.e_shadow, cpu.h_shadow, cpu.l_shadow}
      .should eq({0x40, 0x01, 0x60, 0x01, 0x80, 0x01})
    {cpu.i, cpu.r}.should eq({0xB0, 0x01})
    {cpu.im, cpu.iff1?, cpu.iff2?, cpu.pc, cpu.sp}.should eq({2, false, true, 0x8001, 0xF001})
  end

  it "stores page i at the module's heap base + i x 16 KB" do
    board = make_board
    Zxp.apply(Zxp.parse(sample_zxp(r0: [0x03_u8, 0x12_u8, 0x14_u8, 0x16_u8])), board)
    board.heap[3 * 0x10000 + 2 * 0x4000].should eq(0x55)
    board.heap[3 * 0x10000 + 5 * 0x4000 + 0x3FFF].should eq(0x66)
    board.heap[0].should eq(0)
  end

  it "rejects a page that lies outside the 512 KB heap" do
    board = make_board
    expect_raises(ArgumentError, /outside the 512 KB heap/) do
      Zxp.apply(Zxp.parse(sample_zxp(r0: [0x07_u8, 0x12_u8, 0x14_u8, 0x16_u8])), board)
    end
  end

  it "rejects a wrong magic, a page index above 7, a short file and trailing bytes" do
    data = sample_zxp
    data[0] = 0_u8
    expect_raises(ArgumentError, /not a .zxp/) { Zxp.parse(data) }
    expect_raises(ArgumentError, /not a bank 0-7/) { Zxp.parse(sample_zxp(cpu0_pages: [8])) }
    expect_raises(ArgumentError, /ends inside a page/) { Zxp.parse(sample_zxp[0, Zxp::HEADER_SIZE + 100]) }
    longer = Bytes.new(sample_zxp.size + 1)
    sample_zxp.copy_to(longer)
    expect_raises(ArgumentError, /after the last page/) { Zxp.parse(longer) }
  end
end
