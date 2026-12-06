require "../spec_helper"

# NMI, /RESET on a running CPU, and the /INT gate. NMI and reset follow Fuse 1.7.0
# (z80/z80.c: z80_nmi, z80_reset with hard_reset = 0).

describe Z80::CPU do
  describe "#nmi" do
    it "pushes PC, jumps to 0x0066, clears IFF1, keeps IFF2, increments R and takes 11 T-states" do
      cpu = make_cpu
      cpu.pc = 0x1234_u16
      cpu.sp = 0x8000_u16
      cpu.iff1 = true
      cpu.iff2 = true
      cpu.r = 0x7F_u8
      cpu.tstates = 100_i64
      cpu.nmi.should eq(11)
      cpu.pc.should eq(0x0066)
      cpu.sp.should eq(0x7FFE)
      cpu.memory.read16(0x7FFE_u16).should eq(0x1234)
      cpu.iff1?.should be_false
      cpu.iff2?.should be_true
      cpu.r.should eq(0x00) # bit 7 kept, low 7 bits wrap
      cpu.tstates.should eq(111)
    end

    it "leaves HALT and returns past it" do
      cpu = make_cpu([0x76_u8], 0x9000_u16) # HALT
      cpu.sp = 0x8000_u16
      cpu.step
      cpu.halted?.should be_true
      cpu.nmi
      cpu.halted?.should be_false
      cpu.memory.read16(0x7FFE_u16).should eq(0x9001)
    end

    it "is taken at the next instruction boundary, ahead of a maskable interrupt" do
      cpu = make_cpu([0x00_u8, 0x00_u8], 0x9000_u16) # NOP; NOP
      cpu.sp = 0x8000_u16
      cpu.iff1 = cpu.iff2 = true
      cpu.im = 1_u8
      cpu.int_active = true
      cpu.int_expire_t = 100_i64
      cpu.nmi_pending = true
      cpu.step
      cpu.pc.should eq(0x0066)
      cpu.nmi_pending?.should be_false
      cpu.int_active?.should be_true # the INT waits; IFF1 is now clear
    end

    # The Undocumented Z80 Documented, section 5.5: "Directly after an EI or DI instruction,
    # interrupts aren't accepted."
    {0xFB_u8 => "EI", 0xF3_u8 => "DI"}.each do |opcode, name|
      it "is not taken directly after #{name}, but after the instruction that follows it" do
        cpu = make_cpu([opcode, 0x00_u8, 0x00_u8], 0x9000_u16) # EI or DI; NOP; NOP
        cpu.sp = 0x8000_u16
        cpu.nmi_pending = true
        cpu.step
        cpu.pc.should eq(0x9001)
        cpu.nmi_pending?.should be_true
        cpu.step
        cpu.pc.should eq(0x0066)
        cpu.memory.read16(0x7FFE_u16).should eq(0x9002)
      end
    end

    it "waits through a run of EI instructions" do
      cpu = make_cpu([0xFB_u8, 0xFB_u8, 0xFB_u8, 0x00_u8], 0x9000_u16)
      cpu.sp = 0x8000_u16
      cpu.nmi_pending = true
      3.times { cpu.step }
      cpu.pc.should eq(0x9003)
      cpu.step
      cpu.pc.should eq(0x0066)
    end

    it "returns with RETN, which restores IFF1 from IFF2" do
      cpu = make_cpu
      cpu.memory.write(0x0066_u16, 0xED_u8)
      cpu.memory.write(0x0067_u16, 0x45_u8) # RETN
      cpu.pc = 0x1234_u16
      cpu.sp = 0x8000_u16
      cpu.iff1 = true
      cpu.iff2 = true
      cpu.nmi
      cpu.step
      cpu.pc.should eq(0x1234)
      cpu.iff1?.should be_true
    end
  end

  describe "#soft_reset" do
    it "sets AF, AF' and SP to 0xFFFF, I, R, PC, IFF and IM to 0, and keeps the other registers" do
      cpu = make_cpu
      cpu.af = 0x1234_u16
      cpu.af_shadow = 0x5678_u16
      cpu.bc = 0x1111_u16
      cpu.hl = 0x2222_u16
      cpu.ix = 0x3333_u16
      cpu.sp = 0x4444_u16
      cpu.pc = 0x5555_u16
      cpu.i = 0x66_u8
      cpu.r = 0x77_u8
      cpu.iff1 = cpu.iff2 = true
      cpu.im = 2_u8
      cpu.tstates = 500_i64
      cpu.nmi_pending = true
      cpu.soft_reset
      {cpu.af, cpu.af_shadow, cpu.sp, cpu.pc}.should eq({0xFFFF, 0xFFFF, 0xFFFF, 0})
      {cpu.i, cpu.r, cpu.im, cpu.iff1?, cpu.iff2?}.should eq({0, 0, 0, false, false})
      {cpu.bc, cpu.hl, cpu.ix}.should eq({0x1111, 0x2222, 0x3333})
      cpu.tstates.should eq(500)
      cpu.nmi_pending?.should be_true
      cpu.instruction_boundary?.should be_true
    end
  end

  describe "#int_blocked" do
    it "holds off a maskable interrupt but lets its pulse expire" do
      cpu = make_cpu([0x00_u8, 0x00_u8, 0x00_u8], 0x9000_u16)
      cpu.iff1 = true
      cpu.im = 1_u8
      cpu.int_blocked = true
      cpu.assert_int(5)
      cpu.int_active?.should be_true
      cpu.step
      cpu.step
      cpu.pc.should eq(0x9002)
      cpu.int_active?.should be_false
    end
  end
end
