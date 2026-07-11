# ALU (Arithmetic Logic Unit) operations for the Z80 CPU.
#
# Pure register/flag math extracted from the prior attempt's opcode handlers.
# These methods modify @a and @f directly. They contain no timing or memory
# access logic - that's handled by the CPU state machine.

class Z80::CPU
  # Dispatches one of the 8 ALU operations on A.
  # op: 0=ADD, 1=ADC, 2=SUB, 3=SBC, 4=AND, 5=XOR, 6=OR, 7=CP
  def alu(op : UInt8, value : UInt8) : Nil
    case op
    when 0 then add_a(value)
    when 1 then adc_a(value)
    when 2 then sub_a(value)
    when 3 then sbc_a(value)
    when 4 then and_a(value)
    when 5 then xor_a(value)
    when 6 then or_a(value)
    when 7 then cp_a(value)
    end
  end

  # ADD A, value
  # Flags: S Z H PV N C (all affected)
  def add_a(value : UInt8) : Nil
    a = @a.to_u32
    v = value.to_u32
    result = a + v
    r8 = (result & 0xFF).to_u8
    @f = Flags::SZ53P[r8] & 0xFB_u8 |
         ((a ^ v ^ result) & 0x10 != 0 ? Flags::H : 0_u8) |
         (((~(a ^ v) & (a ^ result)) & 0x80) != 0 ? Flags::PV : 0_u8) |
         (result > 0xFF ? Flags::C : 0_u8)
    @a = r8
  end

  # ADC A, value - Adds value + carry to A.
  def adc_a(value : UInt8) : Nil
    c = flag?(Flags::C) ? 1_u32 : 0_u32
    a = @a.to_u32
    v = value.to_u32
    result = a + v + c
    r8 = (result & 0xFF).to_u8
    @f = Flags::SZ53P[r8] & 0xFB_u8 |
         ((a ^ v ^ result) & 0x10 != 0 ? Flags::H : 0_u8) |
         (((~(a ^ v) & (a ^ result)) & 0x80) != 0 ? Flags::PV : 0_u8) |
         (result > 0xFF ? Flags::C : 0_u8)
    @a = r8
  end

  # SUB value - Subtracts value from A.
  def sub_a(value : UInt8) : Nil
    a = @a.to_u32
    v = value.to_u32
    result = a &- v
    r8 = (result & 0xFF).to_u8
    @f = Flags::SZ53P[r8] & 0xFB_u8 |
         Flags::N |
         ((a ^ v ^ result) & 0x10 != 0 ? Flags::H : 0_u8) |
         ((((a ^ v) & (a ^ result)) & 0x80) != 0 ? Flags::PV : 0_u8) |
         (a < v ? Flags::C : 0_u8)
    @a = r8
  end

  # SBC A, value - Subtracts value + carry from A.
  def sbc_a(value : UInt8) : Nil
    c = flag?(Flags::C) ? 1_u32 : 0_u32
    a = @a.to_u32
    v = value.to_u32
    result = a &- v &- c
    r8 = (result & 0xFF).to_u8
    @f = Flags::SZ53P[r8] & 0xFB_u8 |
         Flags::N |
         ((a ^ v ^ result) & 0x10 != 0 ? Flags::H : 0_u8) |
         ((((a ^ v) & (a ^ result)) & 0x80) != 0 ? Flags::PV : 0_u8) |
         (a < v + c ? Flags::C : 0_u8)
    @a = r8
  end

  # AND value - Bitwise AND with A.
  # Flags: S, Z from result. H = 1, N = 0, C = 0. PV = parity.
  def and_a(value : UInt8) : Nil
    @a &= value
    @f = Flags::SZ53P[@a] | Flags::H
  end

  # XOR value - Bitwise XOR with A.
  # Flags: S, Z from result. H = 0, N = 0, C = 0. PV = parity.
  def xor_a(value : UInt8) : Nil
    @a ^= value
    @f = Flags::SZ53P[@a]
  end

  # OR value - Bitwise OR with A.
  # Flags: S, Z from result. H = 0, N = 0, C = 0. PV = parity.
  def or_a(value : UInt8) : Nil
    @a |= value
    @f = Flags::SZ53P[@a]
  end

  # CP value - Compare: subtracts value from A but discards result.
  # A is unchanged. Flags set as for SUB.
  # Undocumented: bits 3, 5 come from the OPERAND, not the result.
  def cp_a(value : UInt8) : Nil
    a = @a.to_u32
    v = value.to_u32
    result = a &- v
    r8 = (result & 0xFF).to_u8
    @f = (Flags::SZ53P[r8] & 0xD3_u8) |
         (value & (Flags::Y | Flags::X)) |
         Flags::N |
         ((a ^ v ^ result) & 0x10 != 0 ? Flags::H : 0_u8) |
         ((((a ^ v) & (a ^ result)) & 0x80) != 0 ? Flags::PV : 0_u8) |
         (a < v ? Flags::C : 0_u8)
  end

  # INC 8-bit value - returns result, sets flags. Preserves carry flag.
  def inc8(value : UInt8) : UInt8
    result = value &+ 1
    @f = (@f & Flags::C) |
         (Flags::SZ53P[result] & 0xFB_u8) |
         (result == 0x80_u8 ? Flags::PV : 0_u8) |
         ((value & 0x0F) == 0x0F ? Flags::H : 0_u8)
    result
  end

  # DEC 8-bit value - returns result, sets flags. Preserves carry flag.
  def dec8(value : UInt8) : UInt8
    result = value &- 1
    @f = (@f & Flags::C) |
         (Flags::SZ53P[result] & 0xFB_u8) |
         Flags::N |
         (value == 0x80_u8 ? Flags::PV : 0_u8) |
         ((value & 0x0F) == 0x00 ? Flags::H : 0_u8)
    result
  end

  # --- CB rotate/shift operations ---
  # Each returns the result and sets flags: S,Z,PV=parity, H=0, N=0, C=shifted bit.

  # Dispatch rotate/shift by sub-opcode (0-7)
  def rotate_shift(op : UInt8, value : UInt8) : UInt8
    case op
    when 0 then rlc(value)
    when 1 then rrc(value)
    when 2 then rl(value)
    when 3 then rr(value)
    when 4 then sla(value)
    when 5 then sra(value)
    when 6 then sls(value)
    when 7 then srl(value)
    else        value
    end
  end

  def rlc(value : UInt8) : UInt8
    carry = (value >> 7) & 0x01
    result = (value << 1) | carry
    @f = Flags::SZ53P[result] | (carry != 0 ? Flags::C : 0_u8)
    result
  end

  def rrc(value : UInt8) : UInt8
    carry = value & 0x01
    result = (value >> 1) | (carry << 7)
    @f = Flags::SZ53P[result] | (carry != 0 ? Flags::C : 0_u8)
    result
  end

  def rl(value : UInt8) : UInt8
    old_carry = flag?(Flags::C) ? 1_u8 : 0_u8
    new_carry = (value >> 7) & 0x01
    result = (value << 1) | old_carry
    @f = Flags::SZ53P[result] | (new_carry != 0 ? Flags::C : 0_u8)
    result
  end

  def rr(value : UInt8) : UInt8
    old_carry = flag?(Flags::C) ? 0x80_u8 : 0_u8
    new_carry = value & 0x01
    result = (value >> 1) | old_carry
    @f = Flags::SZ53P[result] | (new_carry != 0 ? Flags::C : 0_u8)
    result
  end

  def sla(value : UInt8) : UInt8
    carry = (value >> 7) & 0x01
    result = value << 1
    @f = Flags::SZ53P[result] | (carry != 0 ? Flags::C : 0_u8)
    result
  end

  def sra(value : UInt8) : UInt8
    carry = value & 0x01
    result = (value >> 1) | (value & 0x80)
    @f = Flags::SZ53P[result] | (carry != 0 ? Flags::C : 0_u8)
    result
  end

  # SLS/SLL - undocumented: shift left, set bit 0
  def sls(value : UInt8) : UInt8
    carry = (value >> 7) & 0x01
    result = (value << 1) | 0x01_u8
    @f = Flags::SZ53P[result] | (carry != 0 ? Flags::C : 0_u8)
    result
  end

  def srl(value : UInt8) : UInt8
    carry = value & 0x01
    result = value >> 1
    @f = Flags::SZ53P[result] | (carry != 0 ? Flags::C : 0_u8)
    result
  end

  # Condition code evaluation for JP cc / CALL cc / RET cc.
  # 0=NZ, 1=Z, 2=NC, 3=C, 4=PO, 5=PE, 6=P, 7=M
  def condition?(code : UInt8) : Bool
    case code
    when 0 then !flag?(Flags::Z)
    when 1 then flag?(Flags::Z)
    when 2 then !flag?(Flags::C)
    when 3 then flag?(Flags::C)
    when 4 then !flag?(Flags::PV)
    when 5 then flag?(Flags::PV)
    when 6 then !flag?(Flags::S)
    when 7 then flag?(Flags::S)
    else        false
    end
  end
end
