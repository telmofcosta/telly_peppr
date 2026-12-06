require "spec"
require "../../src/spectrum"

# The I/O map, local reset, stop address and local notifications of docs/ZXPOLY.MD (sections 2, 4,
# 7, 8, 9, 10 and 13).

private alias Board = Spectrum::ZxPoly::Board

private def make_board : Board
  Board.new(Bytes.new(0x4000, 0xA1_u8), Bytes.new(0x4000, 0xB2_u8), Bytes.new(0x4000, 0xC3_u8))
end

# Puts `code` at 0x8000 (bank 2) of every module's window and points each CPU at it.
private def load_code(board : Board, code : Array(UInt8)) : Nil
  board.modules.each do |mod|
    code.each_with_index { |byte, i| board.heap[mod.cell(2, i)] = byte }
    board.cpu(mod.index).pc = 0x8000_u16
    board.cpu(mod.index).sp = 0xBF00_u16
  end
end

describe "ZX-Poly I/O map (section 8)" do
  it "turns CPU0's OUT into a write of the mapped module's paged RAM, with a local NMI" do
    board = make_board
    board.port_3d00 = 0x20_u8 # map module 1
    t1 = board.modules[1]
    t1.port_7ffd = 0x06_u8
    io = board.modules[0].io
    io.write(0x4001_u16, 0x11_u8)
    io.write(0x0002_u16, 0x22_u8) # bank 0 RAM, though #7FFD bit 6 is clear
    io.write(0x8003_u16, 0x33_u8)
    io.write(0xC004_u16, 0x44_u8) # the target's #7FFD bank
    board.heap[t1.cell(5, 1)].should eq(0x11)
    board.heap[t1.cell(0, 2)].should eq(0x22)
    board.heap[t1.cell(2, 3)].should eq(0x33)
    board.heap[t1.cell(6, 4)].should eq(0x44)
    board.cpu(1).nmi_pending?.should be_true
    board.ula.border_color.should eq(7) # no peripheral sees it
  end

  it "ignores the target's write protect and the #3D00 lock on a bridge write" do
    board = make_board
    board.port_3d00 = 0xC0_u8 # locked, module 2 mapped
    board.modules[2].r0 = 0x0C_u8
    board.modules[0].io.write(0x8000_u16, 0x55_u8)
    board.heap[board.modules[2].cell(2, 0)].should eq(0x55)
  end

  it "drops the NMI of a bridge write when the target's R1 bit 4 is set" do
    board = make_board
    board.port_3d00 = 0x60_u8
    board.modules[3].r1 = 0x10_u8
    board.modules[0].io.write(0x8000_u16, 0x55_u8)
    board.cpu(3).nmi_pending?.should be_false
  end

  it "turns every IN of CPU0 into a read of the mapped module's RAM, with a local INT" do
    board = make_board
    board.port_3d00 = 0x20_u8
    t1 = board.modules[1]
    board.heap[t1.cell(5, 0x1D00)] = 0x77_u8 # port 0x5D00
    board.heap[t1.cell(0, 0x3D00)] = 0x66_u8 # port 0x3D00: bank 0, not the status byte
    board.cpu(1).tstates = 1000_i64
    board.cpu(0).tstates = 1000_i64
    board.modules[0].io.read(0x5D00_u16).should eq(0x77)
    board.modules[0].io.read(0x3D00_u16).should eq(0x66)
    board.cpu(1).int_active?.should be_true
    board.cpu(1).int_expire_t.should eq(1000 + Board::INT_PULSE_T)
    board.ula.key_down(0, 0)
    board.modules[0].io.read(0xFEFE_u16).should eq(board.heap[t1.cell(7 & t1.port_7ffd.to_i32, 0x3EFE)])
  end

  it "keeps OUT (#3D00) as the control port, and OUT (#7FFD) on CPU0 unless its R1 bit 5 is set" do
    board = make_board
    board.port_3d00 = 0x20_u8
    io = board.modules[0].io
    io.write(0x7FFD_u16, 0x03_u8)
    board.modules[0].port_7ffd.should eq(0x03)
    board.modules[0].r1 = 0x20_u8
    io.write(0x7FFD_u16, 0x99_u8)
    board.modules[0].port_7ffd.should eq(0x03)
    board.heap[board.modules[1].cell(5, 0x3FFD)].should eq(0x99)
    io.write(0x3D00_u16, 0x00_u8)
    board.port_3d00.should eq(0)
  end

  it "drops CPU0's bridge writes while its R0 bit 4 disables OUT" do
    board = make_board
    board.port_3d00 = 0x20_u8
    board.modules[0].r0 = 0x10_u8
    board.modules[0].io.write(0x8000_u16, 0x55_u8)
    board.heap.all?(&.zero?).should be_true
  end

  it "reports the mapped module in its own #3D00 status bit 4" do
    board = make_board
    board.port_3d00 = 0x40_u8
    board.modules[2].io.read(0x3D00_u16).should eq(0x02 | 0x10 | (4 << 5))
    board.modules[1].io.read(0x3D00_u16).should eq(0x01 | (2 << 5))
  end
end

describe "ZX-Poly flat read (section 7)" do
  it "gives another CPU's IN the mapped module's byte at heap base + port, with a local INT" do
    board = make_board
    board.port_3d00 = 0x20_u8
    board.heap[2 * 0x10000 + 0x4000] = 0x5A_u8 # bank 1 of module 1, not bank 5
    board.modules[2].io.read(0x4000_u16).should eq(0x5A)
    board.cpu(1).int_active?.should be_true
  end

  it "ORs the flat byte with a peripheral that also answers" do
    board = make_board
    board.port_3d00 = 0x20_u8
    board.heap[2 * 0x10000 + 0x7FFE] = 0x40_u8
    board.ula.key_down(0, 0) # CAPS SHIFT on row 0 (0xFE high byte)
    keyboard = board.modules[3].io.read(0xFEFE_u16)
    board.heap[2 * 0x10000 + 0xFEFE] = 0x01_u8
    (board.modules[3].io.read(0xFEFE_u16)).should eq(keyboard | 0x01)
  end

  it "is not made by the target itself, by a CPU in TR-DOS, nor on #3D00" do
    board = make_board
    board.port_3d00 = 0x20_u8
    board.heap[2 * 0x10000 + 0x1234] = 0x5A_u8
    board.modules[1].io.read(0x1234_u16).should eq(0xFF)
    board.modules[2].dos = true
    board.modules[2].io.read(0x1234_u16).should eq(0xFF)
    board.modules[3].io.read(0x3D00_u16).should eq(0x03 | (6 << 5))
    board.cpu(1).int_active?.should be_false
  end
end

describe "ZX-Poly local reset (sections 2 and 4)" do
  it "restarts the CPU at 0, where its first three reads are R1, R2, R3, then clears them" do
    board = make_board
    board.port_3d00 = 0x01_u8
    load_code(board, [0x3C_u8, 0x18_u8, 0xFD_u8]) # INC A; JR -3 at 0x8000
    board.cpu(1).pc = 0x9000_u16                  # module 1 elsewhere (zeros: NOPs)
    io = board.modules[0].io
    io.write(0x11FF_u16, 0xC3_u8) # R1 = JP
    io.write(0x12FF_u16, 0x00_u8) # R2
    io.write(0x13FF_u16, 0x80_u8) # R3
    io.write(0x10FF_u16, 0x22_u8) # R0 base 2, bit 5: reset
    board.modules[1].feeding?.should be_true
    board.run_frame(0_i64)
    m1 = board.modules[1]
    {m1.r1, m1.r2, m1.r3, m1.owed, m1.feeding?}.should eq({0, 0, 0, 0, false})
    (0x8000..0x8002).should contain(board.cpu(1).pc)
    board.cpu(1).a.should_not eq(0xFF)
  end

  it "resets all four CPUs from #3D00 bit 1" do
    board = make_board
    load_code(board, [0x18_u8, 0xFE_u8])
    board.modules[0].io.write(0x3D00_u16, 0x02_u8)
    board.modules.all?(&.reset_pending?).should be_true
  end

  it "brings the CPUs a #3D00 write resets out of reset on the same T-state" do
    board = make_board
    load_code(board, [0x18_u8, 0xFE_u8]) # JR $
    # CPU0 writes #3D00 = reset + release from its own code; the slaves wait one T-state behind it.
    # LD BC,#3D00; LD A,3; OUT (C),A; JR $
    code = [0x01_u8, 0x00_u8, 0x3D_u8, 0x3E_u8, 0x03_u8, 0xED_u8, 0x79_u8, 0x18_u8, 0xFE_u8]
    code.each_with_index { |byte, i| board.heap[board.modules[0].cell(2, i)] = byte }
    board.modules.each do |mod|
      mod.r1, mod.r2, mod.r3 = 0xC3_u8, 0x00_u8, 0x90_u8 # JP #9000
    end
    board.run_frame(0_i64)
    (0..3).map { |k| board.cpu(k).pc }.uniq!.size.should eq(1)
    (0..3).map { |k| board.cpu(k).tstates }.uniq!.size.should eq(1)
  end

  it "resets a held CPU too, which then waits at address 0 for its bytes" do
    board = make_board
    load_code(board, [0x18_u8, 0xFE_u8])
    board.modules[0].io.write(0x20FF_u16, 0x24_u8)
    board.run_frame(0_i64)
    board.cpu(2).pc.should eq(0)
    board.modules[2].owed.should eq(3)
  end

  it "blocks a slave's INT while it is being fed, not CPU0's" do
    board = make_board
    board.modules[1].reset_pending = true
    board.modules[0].reset_pending = true
    board.int_blocked?(board.modules[1]).should be_true
    board.int_blocked?(board.modules[0]).should be_false
  end

  it "returns the bytes only to reads after the M1 at address 0" do
    board = make_board
    m = board.modules[1]
    m.r1, m.r2, m.r3 = 0x01_u8, 0x02_u8, 0x03_u8
    m.owed = 3
    m.memory.read(0x8000_u16).should eq(0) # RAM: not started yet
    m.memory.on_m1_fetch(0x0000_u16)
    [m.memory.read(0x0000_u16), m.memory.read(0x0001_u16), m.memory.read(0x0002_u16)].should eq([1_u8, 2_u8, 3_u8])
    m.memory.read(0x0003_u16).should eq(0xA1) # ROM again
  end
end

describe "ZX-Poly stop address (sections 4 and 9)" do
  it "holds a CPU whose M1 matches (R3 << 8) | R2, until a local reset" do
    board = make_board
    board.port_3d00 = 0x01_u8
    load_code(board, [0x00_u8, 0x00_u8, 0x00_u8, 0x00_u8, 0x18_u8, 0xFA_u8]) # 4 x NOP; JR -6
    m1 = board.modules[1]
    m1.r2 = 0x03_u8
    m1.r3 = 0x80_u8
    board.run_frame(0_i64)
    m1.stop?.should be_true
    board.held?(m1).should be_true
    board.cpu(1).pc.should eq(0x8004) # the fetch at 0x8003 took its byte, nothing more
    (board.r0_status(m1) & 0x02).should eq(0x02)
    board.cpu(0).pc.should_not eq(0x8004) # the others run on
    board.request_local_reset(m1, board.cpu(0).tstates)
    board.run_frame(Board::FRAME_TSTATES)
    m1.stop?.should be_false
  end

  it "never stops at address 0, nor while #3D00 is locked" do
    board = make_board
    m = board.modules[0]
    m.memory.on_m1_fetch(0x0000_u16)
    m.stop?.should be_false
    m.r2 = 0x34_u8
    m.r3 = 0x12_u8
    board.port_3d00 = 0x80_u8
    m.memory.on_m1_fetch(0x1234_u16)
    m.stop?.should be_false
    board.port_3d00 = 0x00_u8
    m.memory.on_m1_fetch(0x1234_u16)
    m.stop?.should be_true
  end
end

describe "ZX-Poly local INT and NMI (section 10)" do
  it "sends one INT or NMI to the module whose R0 is written with bit 7 or bit 6" do
    board = make_board
    board.modules[0].io.write(0x20FF_u16, 0x84_u8)
    board.cpu(2).int_active?.should be_true
    board.modules[0].io.write(0x30FF_u16, 0x46_u8)
    board.cpu(3).nmi_pending?.should be_true
    board.modules[3].r0.should eq(0x46) # the bit stays in the register
  end

  it "notifies the modules in R1 bits 0-3 when a CPU enters HALT, while #3D00 is unlocked" do
    board = make_board
    board.port_3d00 = 0x01_u8
    load_code(board, [0x76_u8])   # HALT
    board.cpu(0).pc = 0x9000_u16  # CPU0 spins on NOPs
    board.modules[1].r1 = 0x8C_u8 # NMI to CPU2 and CPU3
    board.modules[2].r1 = 0x10_u8 # CPU2 drops a local NMI
    board.modules[3].r1 = 0x00_u8
    board.cpu(1).halted?.should be_false
    board.run_frame(0_i64)
    board.cpu(1).halted?.should be_true
    # CPU3 took the NMI: the address after its own HALT is on its stack. CPU2 dropped it.
    board.cpu(3).sp.should eq(0xBEFE)
    board.modules[3].memory.read16(0xBEFE_u16).should eq(0x8001)
    board.cpu(2).sp.should eq(0xBF00)
    board.cpu(2).nmi_pending?.should be_false
  end

  it "sends no HALT notification while #3D00 is locked" do
    board = make_board
    board.port_3d00 = 0x81_u8
    load_code(board, [0x76_u8])
    board.modules[1].r1 = 0x41_u8 # INT to CPU0
    board.cpu(0).pc = 0x9000_u16
    board.run_frame(0_i64)
    board.cpu(1).halted?.should be_true
    board.cpu(0).int_expire_t.should eq(board.cpu(0).tstates + Board::INT_PULSE_T) # only the frame INT
  end

  it "keeps an NMI for a held CPU until it runs" do
    board = make_board
    load_code(board, [0x18_u8, 0xFE_u8])
    board.local_nmi(1)
    board.run_frame(0_i64)
    board.cpu(1).nmi_pending?.should be_true
    board.cpu(1).pc.should eq(0x8000)
    board.port_3d00 = 0x01_u8
    board.run_frame(Board::FRAME_TSTATES)
    board.cpu(1).nmi_pending?.should be_false
  end
end

describe "ZX-Poly Beta Disk ports (section 15)" do
  it "gives a CPU in TR-DOS the VG93 on the exact low bytes #1F #3F #5F #7F #FF" do
    board = make_board
    m = board.modules[1]
    m.dos = true
    m.io.write(0x003F_u16, 0x05_u8) # track register
    m.io.write(0x005F_u16, 0x09_u8) # sector register
    board.fdc.track.should eq(5)
    board.fdc.sector.should eq(9)
    m.io.read(0x123F_u16).should eq(5) # any high byte
    m.io.read(0x005F_u16).should eq(9)
    m.io.read(0x009F_u16).should eq(0xFF) # not a disk port: nothing answers in TR-DOS
  end

  it "keeps the disk away from a CPU outside TR-DOS, and #FE away from one inside" do
    board = make_board
    board.modules[0].io.write(0x003F_u16, 0x07_u8)
    board.fdc.track.should eq(0)
    board.modules[0].io.read(0x005F_u16).should eq(0xFF)
    board.modules[2].dos = true
    board.modules[2].io.write(0x00FE_u16, 0x02_u8)
    board.ula.border_color.should eq(7)
  end

  it "shares one controller between the CPUs" do
    board = make_board
    board.modules[1].dos = true
    board.modules[3].dos = true
    board.modules[1].io.write(0x003F_u16, 0x11_u8)
    board.modules[3].io.read(0x003F_u16).should eq(0x11)
  end

  it "peeks a register without the side effects of reading it" do
    board = make_board
    m = board.modules[0]
    m.dos = true
    m.io.peek(0x001F_u16).should eq(board.fdc.status)
    m.io.peek(0x00FF_u16).should eq(board.fdc.peek_system)
  end
end
