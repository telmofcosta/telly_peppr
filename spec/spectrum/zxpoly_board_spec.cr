require "spec"
require "../../src/spectrum"

# Section numbers refer to docs/ZXPOLY.MD of raydac/zxpoly.

private alias Board = Spectrum::ZxPoly::Board

# ROM pages filled with a marker byte each: 128 BASIC 0xA1, 48 BASIC 0xB2, TR-DOS 0xC3.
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

describe Spectrum::ZxPoly::Board do
  describe "heap address (section 3, Physical heap)" do
    it "is base x 64 KB + bank x 16 KB + offset" do
      Board.cell(0_u8, 0, 0).should eq(0)
      Board.cell(2_u8, 5, 0x123).should eq(2 * 0x10000 + 5 * 0x4000 + 0x123)
      Board.cell(0x1E_u8, 2, 0).should eq(6 * 0x10000 + 2 * 0x4000) # only R0 bits 2-0
    end

    it "gives banks 4-7 of base 7 no cell, without truncating them onto base 0" do
      Board.cell(7_u8, 3, 0x3FFF).should eq(7 * 0x10000 + 3 * 0x4000 + 0x3FFF)
      Board.cell(7_u8, 4, 0).should eq(-1)
      Board.cell(7_u8, 5, 0).should eq(-1)
      Board.cell(7_u8, 7, 0x3FFF).should eq(-1)
    end

    it "shares the upper slot of base s with base s+1" do
      Board.cell(0_u8, 5, 0x10).should eq(Board.cell(1_u8, 1, 0x10))
      Board.cell(0_u8, 4, 0x10).should eq(Board.cell(1_u8, 0, 0x10))
      Board.cell(0_u8, 7, 0x10).should eq(Board.cell(1_u8, 3, 0x10))
    end
  end

  describe "system reset (section 2)" do
    it "sets R0 to index x 2, clears #7FFD, R1-R3 and #3D00, and holds CPU1-CPU3" do
      board = make_board
      board.modules.each do |mod|
        mod.r0 = 0xFF_u8; mod.r1 = 1_u8; mod.r2 = 2_u8; mod.r3 = 3_u8; mod.port_7ffd = 0x3F_u8; mod.dos = true
      end
      board.port_3d00 = 0x91_u8
      board.reset
      board.modules.map(&.r0).should eq([0_u8, 2_u8, 4_u8, 6_u8])
      board.modules.all? { |mod| {mod.r1, mod.r2, mod.r3, mod.port_7ffd} == {0, 0, 0, 0} && !mod.dos? }
        .should be_true
      board.port_3d00.should eq(0)
      board.held?(board.modules[0]).should be_false
      board.modules[1..].all? { |mod| board.held?(mod) }.should be_true
    end
  end

  describe "memory read (section 4)" do
    it "selects 128 BASIC or 48 BASIC from #7FFD bit 4" do
      board = make_board
      mem = board.modules[0].memory
      mem.read(0x0000_u16).should eq(0xA1)
      board.modules[0].port_7ffd = 0x10_u8
      mem.read(0x3FFF_u16).should eq(0xB2)
    end

    it "enters TR-DOS on an M1 at 3Dxx with 48 BASIC selected, and leaves it on an M1 at 4000 or above" do
      board = make_board
      m = board.modules[0]
      m.port_7ffd = 0x10_u8
      m.memory.on_m1_fetch(0x3D2F_u16)
      m.dos?.should be_true
      m.memory.read(0x0000_u16).should eq(0xC3)
      m.memory.on_m1_fetch(0x3FFF_u16)
      m.dos?.should be_true
      m.memory.on_m1_fetch(0x4000_u16)
      m.dos?.should be_false
      m.memory.read(0x0000_u16).should eq(0xB2)
    end

    it "does not enter TR-DOS from 128 BASIC" do
      board = make_board
      m = board.modules[0]
      m.memory.on_m1_fetch(0x3D00_u16)
      m.dos?.should be_false
    end

    it "keeps the last M1 address for R0" do
      board = make_board
      board.modules[2].memory.on_m1_fetch(0x4882_u16)
      board.modules[2].last_m1.should eq(0x4882)
    end

    it "reads bank 0 RAM at 0000-3FFF when #7FFD bit 6 is set, even in TR-DOS" do
      board = make_board
      m = board.modules[1]
      board.heap[m.cell(0, 5)] = 0x77_u8
      m.port_7ffd = 0x50_u8
      m.dos = true
      m.memory.read(0x0005_u16).should eq(0x77)
    end

    it "reads each module's own window" do
      board = make_board
      board.modules.each { |mod| board.heap[mod.cell(2, 0)] = (0x10 + mod.index).to_u8 }
      board.modules.map(&.memory.read(0x8000_u16)).should eq([0x10_u8, 0x11_u8, 0x12_u8, 0x13_u8])
    end

    it "pages the bank in #7FFD bits 2-0 at C000" do
      board = make_board
      m = board.modules[3]
      board.heap[m.cell(6, 1)] = 0x66_u8
      m.port_7ffd = 0x06_u8
      m.memory.read(0xC001_u16).should eq(0x66)
    end

    it "selects no RAM for a cell outside the heap" do
      board = make_board
      m = board.modules[0]
      m.r0 = 7_u8
      m.port_7ffd = 0x05_u8
      board.heap[0x04000] = 0x99_u8 # where a truncated sum would land
      m.memory.read(0xC000_u16).should eq(Board::NO_RAM_BYTE)
      m.memory.read(0x4000_u16).should eq(Board::NO_RAM_BYTE)
    end
  end

  describe "memory write (section 5)" do
    it "never writes ROM" do
      board = make_board
      board.modules[0].memory.write(0x0010_u16, 0x55_u8)
      board.heap.all?(&.zero?).should be_true
      board.modules[0].memory.read(0x0010_u16).should eq(0xA1)
    end

    it "writes bank 0 below 4000 when #7FFD bit 6 is set and #3D00 is unlocked" do
      board = make_board
      m = board.modules[2]
      m.port_7ffd = 0x40_u8
      m.memory.write(0x0010_u16, 0x55_u8)
      board.heap[m.cell(0, 0x10)].should eq(0x55)
    end

    it "discards a bank-0 write below 4000 while #3D00 is locked, but not one above" do
      board = make_board
      m = board.modules[0]
      m.port_7ffd = 0x40_u8
      board.port_3d00 = 0x80_u8
      m.memory.write(0x0010_u16, 0x55_u8)
      m.memory.write(0x8000_u16, 0x66_u8)
      board.heap[m.cell(0, 0x10)].should eq(0)
      board.heap[m.cell(2, 0)].should eq(0x66)
    end

    it "discards every write while R0 bit 3 is set" do
      board = make_board
      m = board.modules[1]
      m.r0 = 0x0A_u8
      m.memory.write(0x8000_u16, 0x66_u8)
      m.memory.write(0x4000_u16, 0x66_u8)
      board.heap.all?(&.zero?).should be_true
    end

    it "discards a write to a cell outside the heap" do
      board = make_board
      m = board.modules[0]
      m.r0 = 7_u8
      m.port_7ffd = 0x05_u8
      m.memory.write(0xC000_u16, 0x66_u8)
      board.heap.all?(&.zero?).should be_true
    end
  end

  describe "contention (section 3)" do
    # 14361 is the first contended T-state of the Spectrum 128 frame (delay 6).
    it "contends 4000-7FFF, and C000-FFFF only when #7FFD bit 0 is set" do
      board = make_board
      m = board.modules[0]
      cpu = board.cpu(0)
      {
        {0x4000_u16, 0x00_u8, 6},
        {0x8000_u16, 0x00_u8, 0},
        {0x0000_u16, 0x40_u8, 0},
        {0xC000_u16, 0x01_u8, 6},
        {0xC000_u16, 0x07_u8, 6},
        {0xC000_u16, 0x02_u8, 0},
      }.each do |(address, port_7ffd, delay)|
        m.port_7ffd = port_7ffd
        cpu.tstates = 14361_i64
        m.memory.contend(address)
        (cpu.tstates - 14361).should eq(delay)
      end
    end

    it "takes the delay from each CPU's own T-state counter" do
      board = make_board
      board.cpu(0).tstates = 14361_i64
      board.cpu(1).tstates = 14367_i64
      board.modules[0].memory.contend(0x4000_u16)
      board.modules[1].memory.contend(0x4000_u16)
      board.cpu(0).tstates.should eq(14361 + 6)
      board.cpu(1).tstates.should eq(14367 + 0)
    end

    it "adds the port delays of section 3" do
      board = make_board
      m = board.modules[0]
      cpu = board.cpu(0)
      # port, added T-states (the CPU adds the 4 of the cycle itself)
      {
        {0x40FE_u16, 6},  # contended ULA port: 6 at 14361, then 0 at 14368
        {0x40FF_u16, 12}, # contended other port: 6, 0, 6, 0
        {0x80FE_u16, 5},  # uncontended ULA port: one T-state later, at 14362
        {0x80FF_u16, 0},  # uncontended other port
      }.each do |(port, added)|
        cpu.tstates = 14361_i64
        m.memory.io_contend(port)
        (cpu.tstates - 14361).should eq(added)
      end
    end
  end

  describe "ports (sections 6, 7, 11, 12, 13)" do
    it "returns the module's own status from #3D00" do
      board = make_board
      board.modules[2].r0 = 0x1C_u8 # base 4, write protect, OUT disable
      board.modules[2].io.read(0x3D00_u16).should eq(0x02 | 0x04 | 0x08 | (4 << 5))
      board.modules[0].io.read(0x3D00_u16).should eq(0x00)
      board.modules[3].io.read(0x3D00_u16).should eq(0x03 | (6 << 5))
    end

    it "returns R0 status at #m0FF: HALT, WAIT, and A1 A2 A7 A11 A14 A14 of the last M1" do
      board = make_board
      board.modules[1].last_m1 = 0x4882_u16 # A1, A7, A11, A14 set; A2 clear
      board.modules[0].io.read(0x10FF_u16).should eq(0x02 | 0x04 | 0x10 | 0x20 | 0xC0)
      board.port_3d00 = 0x01_u8 # releases the slaves
      board.modules[0].io.read(0x10FF_u16).should eq(0x04 | 0x10 | 0x20 | 0xC0)
    end

    it "does not answer R0 to a reader in TR-DOS, nor for a module in TR-DOS" do
      board = make_board
      board.modules[0].dos = true
      # In TR-DOS the low byte #FF is the Beta Disk's system register (section 15).
      board.modules[0].io.read(0x10FF_u16).should eq(board.fdc.peek_system)
      board.modules[0].dos = false
      board.modules[1].dos = true
      board.modules[0].io.read(0x10FF_u16).should eq(0xFF)
    end

    it "reads 0xFF where nothing answers" do
      board = make_board
      board.modules[0].io.read(0x00FD_u16).should eq(0xFF)
      board.modules[0].io.read(0x11FF_u16).should eq(0xFF) # R1 has no read port
    end

    it "accepts a register write from a module of lower or equal index only" do
      board = make_board
      board.modules[0].io.write(0x20FF_u16, 0x05_u8)
      board.modules[2].r0.should eq(0x05)
      board.modules[2].io.write(0x10FF_u16, 0x07_u8)
      board.modules[1].r0.should eq(0x02)
      board.modules[1].io.write(0x11FF_u16, 0x10_u8)
      board.modules[1].r1.should eq(0x10)
      board.modules[3].io.write(0x33FF_u16, 0x12_u8)
      board.modules[3].r3.should eq(0x12)
    end

    it "rejects register writes while #3D00 is locked or from TR-DOS" do
      board = make_board
      board.port_3d00 = 0x80_u8
      board.modules[0].io.write(0x21FF_u16, 0x10_u8)
      board.modules[2].r1.should eq(0)
      board.port_3d00 = 0x00_u8
      board.modules[0].dos = true
      board.modules[0].io.write(0x21FF_u16, 0x10_u8)
      board.modules[2].r1.should eq(0)
    end

    it "decodes #7FFD at the exact address and honours its lock" do
      board = make_board
      m = board.modules[1]
      m.io.write(0x7EFD_u16, 0x03_u8)
      m.port_7ffd.should eq(0)
      m.io.write(0x7FFD_u16, 0x23_u8)
      m.port_7ffd.should eq(0x23)
      m.io.write(0x7FFD_u16, 0x04_u8)
      m.port_7ffd.should eq(0x23)
      board.modules[0].port_7ffd.should eq(0) # each module has its own
    end

    it "drops every OUT but #7FFD while R0 bit 4 is set" do
      board = make_board
      m = board.modules[1]
      m.r0 = 0x12_u8
      m.io.write(0x11FF_u16, 0x10_u8)
      m.r1.should eq(0)
      m.io.write(0x00FE_u16, 0x02_u8)
      board.ula.border_color.should eq(7)
      m.io.write(0x7FFD_u16, 0x10_u8)
      m.port_7ffd.should eq(0x10)
    end

    it "lets only CPU0 write #3D00, until bit 7 locks it" do
      board = make_board
      board.modules[1].io.write(0x3D00_u16, 0x01_u8)
      board.port_3d00.should eq(0)
      board.modules[0].io.write(0x3D00_u16, 0x91_u8)
      board.port_3d00.should eq(0x91)
      board.modules[0].io.write(0x3D00_u16, 0x00_u8)
      board.port_3d00.should eq(0x91)
    end

    it "shares the border, keyboard and AY, and keeps a CPU in TR-DOS off them" do
      board = make_board
      board.modules[2].io.write(0x00FE_u16, 0x02_u8)
      board.ula.border_color.should eq(2)
      board.modules[3].dos = true
      board.modules[3].io.write(0x00FE_u16, 0x05_u8)
      board.ula.border_color.should eq(2)

      board.ula.key_down(0, 0) # CAPS SHIFT
      (board.modules[1].io.read(0xFEFE_u16) & 0x01).should eq(0)
      board.modules[3].io.read(0xFEFE_u16).should eq(0xFF)

      board.modules[0].io.write(0xFFFD_u16, 0x07_u8)
      board.modules[0].io.write(0xBFFD_u16, 0x3F_u8)
      board.modules[2].io.read(0xFFFD_u16).should eq(0x3F)
    end
  end

  describe "running (sections 9 and 10)" do
    # EI; JR $ (spin with interrupts on)
    spin = [0xFB_u8, 0x18_u8, 0xFE_u8]

    it "holds CPU1-CPU3 while #3D00 bit 0 is clear" do
      board = make_board
      load_code(board, [0x3C_u8, 0x18_u8, 0xFD_u8]) # INC A; JR -3
      board.run_frame(0_i64).should be_true
      board.cpu(0).a.should_not eq(0xFF)
      (1..3).each do |k|
        board.cpu(k).pc.should eq(0x8000)
        board.cpu(k).a.should eq(0xFF)
        board.cpu(k).tstates.should eq(Board::FRAME_TSTATES)
      end
    end

    it "runs four CPUs with the same code in lockstep" do
      board = make_board
      board.port_3d00 = 0x01_u8
      load_code(board, [0x3C_u8, 0x77_u8, 0x23_u8, 0x18_u8, 0xFB_u8]) # INC A; LD (HL),A; INC HL; JR -5
      4.times { |k| board.cpu(k).hl = 0x4000_u16 }
      3.times { |frame| board.run_frame(frame * Board::FRAME_TSTATES) }
      states = (0..3).map { |k| {board.cpu(k).pc, board.cpu(k).a, board.cpu(k).hl, board.cpu(k).tstates} }
      states.uniq.size.should eq(1)
    end

    it "gives CPU0 the frame interrupt unless #7FFD bit 7 masks it while both ports are unlocked" do
      {
        {0x00_u8, 0x00_u8, true},
        {0x80_u8, 0x00_u8, false},
        {0xA0_u8, 0x00_u8, true}, # #7FFD locked
        {0x80_u8, 0x80_u8, true}, # #3D00 locked
      }.each do |(port_7ffd, port_3d00, taken)|
        board = make_board
        load_code(board, spin)
        board.modules[0].port_7ffd = port_7ffd
        board.port_3d00 = port_3d00
        board.cpu(0).im = 1_u8
        board.run_frame(0_i64)
        board.cpu(0).pc.should eq(taken ? 0x0038 : 0x8001)
      end
    end

    it "gives CPU1-CPU3 the frame interrupt only while #3D00 is locked" do
      {0x01_u8 => false, 0x81_u8 => true}.each do |port_3d00, taken|
        board = make_board
        load_code(board, spin)
        board.port_3d00 = port_3d00
        (1..3).each { |k| board.cpu(k).im = 1_u8 }
        board.run_frame(0_i64)
        (1..3).each { |k| board.cpu(k).pc.should eq(taken ? 0x0038 : 0x8001) }
      end
    end

    it "lets the frame interrupt pulse end unseen on a held CPU" do
      board = make_board
      load_code(board, spin)
      board.port_3d00 = 0x80_u8 # locked, slaves held
      board.cpu(1).iff1 = true
      board.cpu(1).im = 1_u8
      board.run_frame(0_i64)
      board.cpu(1).pc.should eq(0x8000)
      board.cpu(1).int_active?.should be_true
      board.cpu(1).int_expire_t.should eq(Board::FRAME_TSTATES + Board::INT_PULSE_T)
    end

    it "stops before a CPU0 instruction when the break check answers true" do
      board = make_board
      load_code(board, [0x00_u8, 0x00_u8, 0x18_u8, 0xFC_u8]) # NOP; NOP; JR -4
      board.run_frame(0_i64, ->(pc : UInt16) { pc == 0x8002_u16 }).should be_false
      board.cpu(0).pc.should eq(0x8002)
    end
  end
end
