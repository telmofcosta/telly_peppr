require "../spec_helper"

# Verify per-instruction T-state counts match Z80 documentation.
describe "Z80 instruction timing" do
  # --- 4T instructions ---

  it "NOP: 4T" do
    make_cpu([0x00_u8]).step.should eq(4)
  end

  it "HALT: 4T" do
    make_cpu([0x76_u8]).step.should eq(4)
  end

  it "LD r, r': 4T" do
    # LD B, A = 0x47
    cpu = make_cpu([0x47_u8])
    cpu.a = 0x42_u8
    cpu.step.should eq(4)
    cpu.b.should eq(0x42_u8)
  end

  it "RLCA: 4T" do
    make_cpu([0x07_u8]).step.should eq(4)
  end

  it "RRCA: 4T" do
    make_cpu([0x0F_u8]).step.should eq(4)
  end

  it "RLA: 4T" do
    make_cpu([0x17_u8]).step.should eq(4)
  end

  it "RRA: 4T" do
    make_cpu([0x1F_u8]).step.should eq(4)
  end

  it "EX AF, AF': 4T" do
    make_cpu([0x08_u8]).step.should eq(4)
  end

  it "EXX: 4T" do
    make_cpu([0xD9_u8]).step.should eq(4)
  end

  it "EX DE, HL: 4T" do
    make_cpu([0xEB_u8]).step.should eq(4)
  end

  it "SCF: 4T" do
    make_cpu([0x37_u8]).step.should eq(4)
  end

  it "CCF: 4T" do
    make_cpu([0x3F_u8]).step.should eq(4)
  end

  it "CPL: 4T" do
    make_cpu([0x2F_u8]).step.should eq(4)
  end

  it "DAA: 4T" do
    make_cpu([0x27_u8]).step.should eq(4)
  end

  it "DI: 4T" do
    make_cpu([0xF3_u8]).step.should eq(4)
  end

  it "EI: 4T" do
    make_cpu([0xFB_u8]).step.should eq(4)
  end

  it "JP (HL): 4T" do
    make_cpu([0xE9_u8]).step.should eq(4)
  end

  # --- 6T instructions ---

  it "INC rr: 6T" do
    make_cpu([0x03_u8]).step.should eq(6) # INC BC
  end

  it "DEC rr: 6T" do
    make_cpu([0x0B_u8]).step.should eq(6) # DEC BC
  end

  it "LD SP, HL: 6T" do
    make_cpu([0xF9_u8]).step.should eq(6)
  end

  # --- 7T instructions ---

  it "LD r, n: 7T" do
    make_cpu([0x3E_u8, 0x42_u8]).step.should eq(7) # LD A, 0x42
  end

  it "LD r, (HL): 7T" do
    cpu = make_cpu([0x7E_u8]) # LD A, (HL)
    cpu.h = 0x00; cpu.l = 0x10
    cpu.memory.write(0x0010_u16, 0x42_u8)
    cpu.step.should eq(7)
    cpu.a.should eq(0x42_u8)
  end

  it "LD (HL), r: 7T" do
    cpu = make_cpu([0x70_u8]) # LD (HL), B
    cpu.h = 0x00; cpu.l = 0x10
    cpu.b = 0x42_u8
    cpu.step.should eq(7)
    cpu.memory.read(0x0010_u16).should eq(0x42_u8)
  end

  it "LD (BC), A: 7T" do
    make_cpu([0x02_u8]).step.should eq(7)
  end

  it "LD A, (BC): 7T" do
    make_cpu([0x0A_u8]).step.should eq(7)
  end

  it "LD (DE), A: 7T" do
    make_cpu([0x12_u8]).step.should eq(7)
  end

  it "LD A, (DE): 7T" do
    make_cpu([0x1A_u8]).step.should eq(7)
  end

  it "ALU A, r: 4T" do
    make_cpu([0x80_u8]).step.should eq(4) # ADD A, B
  end

  it "ALU A, (HL): 7T" do
    cpu = make_cpu([0x86_u8]) # ADD A, (HL)
    cpu.h = 0x00; cpu.l = 0x10
    cpu.step.should eq(7)
  end

  it "ALU A, n: 7T" do
    make_cpu([0xC6_u8, 0x01_u8]).step.should eq(7) # ADD A, 1
  end

  it "INC r: 4T" do
    make_cpu([0x04_u8]).step.should eq(4) # INC B
  end

  it "DEC r: 4T" do
    make_cpu([0x05_u8]).step.should eq(4) # DEC B
  end

  # --- 10T instructions ---

  it "LD rr, nn: 10T" do
    make_cpu([0x01_u8, 0x34_u8, 0x12_u8]).step.should eq(10) # LD BC, 0x1234
  end

  it "LD (HL), n: 10T" do
    cpu = make_cpu([0x36_u8, 0x42_u8]) # LD (HL), 0x42
    cpu.h = 0x00; cpu.l = 0x10
    cpu.step.should eq(10)
    cpu.memory.read(0x0010_u16).should eq(0x42_u8)
  end

  it "JP nn: 10T" do
    make_cpu([0xC3_u8, 0x00_u8, 0x10_u8]).step.should eq(10)
  end

  it "JP cc, nn (not taken): 10T" do
    cpu = make_cpu([0xC2_u8, 0x00_u8, 0x10_u8]) # JP NZ, 0x1000
    cpu.f = Z80::Flags::Z                       # zero flag set → NZ not met
    cpu.step.should eq(10)
  end

  it "RET: 10T" do
    cpu = make_cpu([0xC9_u8])
    cpu.sp = 0xFFFE_u16
    cpu.memory.write(0xFFFE_u16, 0x00_u8)
    cpu.memory.write(0xFFFF_u16, 0x10_u8)
    cpu.step.should eq(10)
  end

  it "POP rr: 10T" do
    cpu = make_cpu([0xC1_u8]) # POP BC
    cpu.sp = 0xFFFE_u16
    cpu.memory.write(0xFFFE_u16, 0x34_u8)
    cpu.memory.write(0xFFFF_u16, 0x12_u8)
    cpu.step.should eq(10)
  end

  # --- 11T instructions ---

  it "ADD HL, rr: 11T" do
    make_cpu([0x09_u8]).step.should eq(11) # ADD HL, BC
  end

  it "PUSH rr: 11T" do
    cpu = make_cpu([0xC5_u8]) # PUSH BC
    cpu.sp = 0xFFFE_u16
    cpu.step.should eq(11)
  end

  it "RST 00: 11T" do
    cpu = make_cpu([0xC7_u8])
    cpu.sp = 0xFFFE_u16
    cpu.step.should eq(11)
  end

  it "OUT (n), A: 11T" do
    make_cpu([0xD3_u8, 0xFE_u8]).step.should eq(11)
  end

  it "IN A, (n): 11T" do
    make_cpu([0xDB_u8, 0xFE_u8]).step.should eq(11)
  end

  it "RET cc (not taken): 5T" do
    cpu = make_cpu([0xC0_u8]) # RET NZ
    cpu.f = Z80::Flags::Z     # zero set → NZ not met
    cpu.step.should eq(5)
  end

  it "RET cc (taken): 11T" do
    cpu = make_cpu([0xC0_u8]) # RET NZ
    cpu.f = 0_u8              # zero clear → NZ met
    cpu.sp = 0xFFFE_u16
    cpu.memory.write(0xFFFE_u16, 0x00_u8)
    cpu.memory.write(0xFFFF_u16, 0x10_u8)
    cpu.step.should eq(11)
  end

  # --- 12T / 7T (conditional) ---

  it "JR d: 12T" do
    make_cpu([0x18_u8, 0x05_u8]).step.should eq(12)
  end

  it "JR cc, d (taken): 12T" do
    cpu = make_cpu([0x20_u8, 0x05_u8]) # JR NZ, +5
    cpu.f = 0_u8                       # zero clear → NZ met
    cpu.step.should eq(12)
  end

  it "JR cc, d (not taken): 7T" do
    cpu = make_cpu([0x20_u8, 0x05_u8]) # JR NZ, +5
    cpu.f = Z80::Flags::Z              # zero set → NZ not met
    cpu.step.should eq(7)
  end

  # --- 13T / 8T (DJNZ) ---

  it "DJNZ (taken): 13T" do
    cpu = make_cpu([0x10_u8, 0x05_u8])
    cpu.b = 2_u8 # B will become 1 → taken
    cpu.step.should eq(13)
  end

  it "DJNZ (not taken): 8T" do
    cpu = make_cpu([0x10_u8, 0x05_u8])
    cpu.b = 1_u8 # B will become 0 → not taken
    cpu.step.should eq(8)
  end

  # --- 13T instructions ---

  it "LD (nn), A: 13T" do
    make_cpu([0x32_u8, 0x00_u8, 0x10_u8]).step.should eq(13)
  end

  it "LD A, (nn): 13T" do
    make_cpu([0x3A_u8, 0x00_u8, 0x10_u8]).step.should eq(13)
  end

  # --- 16T instructions ---

  it "LD (nn), HL: 16T" do
    make_cpu([0x22_u8, 0x00_u8, 0x10_u8]).step.should eq(16)
  end

  it "LD HL, (nn): 16T" do
    make_cpu([0x2A_u8, 0x00_u8, 0x10_u8]).step.should eq(16)
  end

  # --- 17T / 10T (CALL) ---

  it "CALL nn: 17T" do
    cpu = make_cpu([0xCD_u8, 0x00_u8, 0x10_u8])
    cpu.sp = 0xFFFE_u16
    cpu.step.should eq(17)
  end

  it "CALL cc (taken): 17T" do
    cpu = make_cpu([0xC4_u8, 0x00_u8, 0x10_u8]) # CALL NZ
    cpu.f = 0_u8                                # NZ met
    cpu.sp = 0xFFFE_u16
    cpu.step.should eq(17)
  end

  it "CALL cc (not taken): 10T" do
    cpu = make_cpu([0xC4_u8, 0x00_u8, 0x10_u8]) # CALL NZ
    cpu.f = Z80::Flags::Z                       # NZ not met
    cpu.step.should eq(10)
  end

  # --- 19T ---

  it "EX (SP), HL: 19T" do
    cpu = make_cpu([0xE3_u8])
    cpu.sp = 0xFFFE_u16
    cpu.memory.write(0xFFFE_u16, 0x34_u8)
    cpu.memory.write(0xFFFF_u16, 0x12_u8)
    cpu.step.should eq(19)
  end

  # --- 11T (INC/DEC (HL)) ---

  it "INC (HL): 11T" do
    cpu = make_cpu([0x34_u8])
    cpu.h = 0x00; cpu.l = 0x10
    cpu.step.should eq(11)
  end

  it "DEC (HL): 11T" do
    cpu = make_cpu([0x35_u8])
    cpu.h = 0x00; cpu.l = 0x10
    cpu.step.should eq(11)
  end
end
