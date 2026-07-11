require "../spec_helper"

describe Z80::CPU do
  describe "#tick" do
    it "advances tstates by exactly 1" do
      cpu = make_cpu([0x00_u8]) # NOP
      before = cpu.tstates
      cpu.tick
      cpu.tstates.should eq(before + 1)
    end

    it "NOP takes exactly 4 T-states" do
      cpu = make_cpu([0x00_u8, 0x00_u8])
      t = cpu.step
      t.should eq(4)
    end
  end

  describe "#step" do
    it "executes a complete instruction and returns T-states" do
      cpu = make_cpu([0x00_u8]) # NOP
      t = cpu.step
      t.should eq(4)
      cpu.tstates.should eq(4)
    end

    it "executes multiple instructions sequentially" do
      cpu = make_cpu([0x00_u8, 0x00_u8, 0x00_u8]) # 3x NOP
      cpu.step.should eq(4)
      cpu.step.should eq(4)
      cpu.step.should eq(4)
      cpu.tstates.should eq(12)
    end
  end

  describe "HALT" do
    it "sets halted flag" do
      cpu = make_cpu([0x76_u8]) # HALT
      cpu.step
      cpu.halted?.should be_true
    end

    it "keeps PC at HALT instruction" do
      cpu = make_cpu([0x76_u8])
      cpu.step
      cpu.pc.should eq(0_u16)
    end

    it "takes 4 T-states per cycle when halted" do
      cpu = make_cpu([0x76_u8])
      cpu.step # execute HALT
      before = cpu.tstates
      cpu.step # one halted NOP cycle
      (cpu.tstates - before).should eq(4)
    end

    # Regression: while halted the CPU must keep PC pinned at the HALT
    # address. Previously T2 advanced PC each halt-loop fetch without a
    # corresponding rollback, so PC walked forward through memory and
    # interrupts returned to the wrong place - visible as Speedlock-class
    # loaders hanging after their first wait-for-interrupt.
    it "keeps PC at HALT instruction across many halted cycles" do
      cpu = make_cpu([0x76_u8])
      cpu.step # execute HALT
      cpu.pc.should eq(0_u16)
      100.times { cpu.step }
      cpu.pc.should eq(0_u16)
      cpu.halted?.should be_true
    end
  end

  describe "registers" do
    it "initializes with default values" do
      cpu = make_cpu
      cpu.a.should eq(0xFF_u8)
      cpu.f.should eq(0xFF_u8)
      cpu.b.should eq(0x00_u8)
      cpu.sp.should eq(0xFFFF_u16)
      cpu.pc.should eq(0x0000_u16)
    end

    it "resets to initial state" do
      cpu = make_cpu([0x00_u8])
      cpu.step
      cpu.reset
      cpu.tstates.should eq(0)
      cpu.a.should eq(0xFF_u8)
      cpu.pc.should eq(0x0000_u16)
      cpu.halted?.should be_false
    end
  end

  describe "interrupt" do
    it "returns 0 when interrupts are disabled" do
      cpu = make_cpu
      cpu.iff1 = false
      cpu.interrupt.should eq(0)
    end

    it "IM 1 jumps to 0x0038" do
      cpu = make_cpu
      cpu.iff1 = true
      cpu.im = 1_u8
      cpu.pc = 0x1000_u16
      cpu.interrupt
      cpu.pc.should eq(0x0038_u16)
      cpu.iff1?.should be_false
    end

    it "IM 1 takes 13 T-states" do
      cpu = make_cpu
      cpu.iff1 = true
      cpu.im = 1_u8
      cpu.interrupt.should eq(13)
    end

    it "exits HALT state on interrupt" do
      cpu = make_cpu([0x76_u8])
      cpu.step # HALT
      cpu.halted?.should be_true
      cpu.iff1 = true
      cpu.im = 1_u8
      cpu.interrupt
      cpu.halted?.should be_false
    end
  end
end
