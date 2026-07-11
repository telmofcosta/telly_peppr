require "../spec_helper"

private def disasm(bytes : Array(UInt8)) : Z80::Disasm::Decoded
  mem = Z80::FlatMemory.new
  bytes.each_with_index { |byte, i| mem.write(i.to_u16, byte) }
  Z80::Disasm.at(mem, 0_u16)
end

describe Z80::Disasm do
  describe "unprefixed" do
    it "decodes NOP" do
      d = disasm([0x00_u8])
      d.mnemonic.should eq("NOP")
      d.length.should eq(1)
    end

    it "decodes LD r,n" do
      disasm([0x06_u8, 0x42_u8]).mnemonic.should eq("LD B,$42")
      disasm([0x3E_u8, 0xFF_u8]).mnemonic.should eq("LD A,$FF")
    end

    it "decodes LD rr,nn" do
      disasm([0x21_u8, 0x34_u8, 0x12_u8]).mnemonic.should eq("LD HL,$1234")
      disasm([0x31_u8, 0xFF_u8, 0xFF_u8]).mnemonic.should eq("LD SP,$FFFF")
    end

    it "decodes JP nn" do
      d = disasm([0xC3_u8, 0x34_u8, 0x12_u8])
      d.mnemonic.should eq("JP $1234")
      d.length.should eq(3)
    end

    it "decodes JR with absolute target" do
      # JR -2 from PC=0 means target = 0+2-2 = 0
      disasm([0x18_u8, 0xFE_u8]).mnemonic.should eq("JR $0000")
      # JR +2 → target = 0+2+2 = 4
      disasm([0x18_u8, 0x02_u8]).mnemonic.should eq("JR $0004")
    end

    it "decodes ALU ops" do
      disasm([0x80_u8]).mnemonic.should eq("ADD A,B")
      disasm([0xA7_u8]).mnemonic.should eq("AND A")
      disasm([0xBF_u8]).mnemonic.should eq("CP A")
    end

    it "decodes CALL/RET/RST" do
      disasm([0xCD_u8, 0xCB_u8, 0x05_u8]).mnemonic.should eq("CALL $05CB")
      disasm([0xC9_u8]).mnemonic.should eq("RET")
      disasm([0xFF_u8]).mnemonic.should eq("RST $38")
    end
  end

  describe "CB prefix" do
    it "decodes BIT/RES/SET" do
      disasm([0xCB_u8, 0x47_u8]).mnemonic.should eq("BIT 0,A")
      disasm([0xCB_u8, 0x86_u8]).mnemonic.should eq("RES 0,(HL)")
      disasm([0xCB_u8, 0xFF_u8]).mnemonic.should eq("SET 7,A")
    end

    it "decodes rotate/shift" do
      disasm([0xCB_u8, 0x00_u8]).mnemonic.should eq("RLC B")
      disasm([0xCB_u8, 0x3F_u8]).mnemonic.should eq("SRL A")
    end
  end

  describe "ED prefix" do
    it "decodes block ops" do
      disasm([0xED_u8, 0xB0_u8]).mnemonic.should eq("LDIR")
      disasm([0xED_u8, 0xA0_u8]).mnemonic.should eq("LDI")
    end

    it "decodes LD (nn),rr" do
      disasm([0xED_u8, 0x53_u8, 0x00_u8, 0x80_u8]).mnemonic.should eq("LD ($8000),DE")
    end

    it "decodes IM" do
      disasm([0xED_u8, 0x56_u8]).mnemonic.should eq("IM 1")
    end
  end

  describe "DD/FD prefix" do
    it "decodes IX/IY register loads" do
      disasm([0xDD_u8, 0x21_u8, 0x34_u8, 0x12_u8]).mnemonic.should eq("LD IX,$1234")
      disasm([0xFD_u8, 0x21_u8, 0xCD_u8, 0xAB_u8]).mnemonic.should eq("LD IY,$ABCD")
    end

    it "decodes (IX+d) / (IY+d) operands" do
      disasm([0xDD_u8, 0x7E_u8, 0x05_u8]).mnemonic.should eq("LD A,(IX+5)")
      disasm([0xDD_u8, 0x7E_u8, 0xFB_u8]).mnemonic.should eq("LD A,(IX-5)")
      disasm([0xFD_u8, 0x36_u8, 0x03_u8, 0x77_u8]).mnemonic.should eq("LD (IY+3),$77")
    end
  end

  describe "DDCB / FDCB" do
    it "decodes BIT/RES/SET on (IX+d)" do
      disasm([0xDD_u8, 0xCB_u8, 0x02_u8, 0x46_u8]).mnemonic.should eq("BIT 0,(IX+2)")
      disasm([0xFD_u8, 0xCB_u8, 0xFE_u8, 0x46_u8]).mnemonic.should eq("BIT 0,(IY-2)")
    end
  end

  describe ".range" do
    it "decodes consecutive instructions" do
      mem = Z80::FlatMemory.new
      [0x00_u8, 0x06_u8, 0x42_u8, 0xC3_u8, 0x34_u8, 0x12_u8].each_with_index do |byte, i|
        mem.write(i.to_u16, byte)
      end
      result = Z80::Disasm.range(mem, 0_u16, 3)
      result.size.should eq(3)
      result[0].mnemonic.should eq("NOP")
      result[1].mnemonic.should eq("LD B,$42")
      result[2].mnemonic.should eq("JP $1234")
    end
  end
end
