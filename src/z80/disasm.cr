# Z80 disassembler.
#
# Decodes a single instruction at a given address into a textual mnemonic
# and reports its length in bytes. Intended for the debugger UI and MCP
# tools; not used on the hot CPU path.
#
#   d = Z80::Disasm.at(memory, 0x056C)
#   d.mnemonic    # => "LD A,(HL)"
#   d.length      # => 1
#
# Format placeholders in the tables below are expanded by `format`:
#   n   - 8-bit immediate                read at addr+offset
#   nn  - 16-bit immediate (little-end)  read at addr+offset, addr+offset+1
#   d   - signed displacement (Int8) printed as +N/-N
#   e   - relative jump target (PC+2+d)  printed as absolute address
#
# IX/IY substitution: DD/FD prefixes reuse the unprefixed table and rewrite
# H, L, (HL), HL → IXH, IXL, (IX+d), IX (or IY).

module Z80::Disasm
  record Decoded,
    addr : UInt16,
    length : Int32,
    mnemonic : String,
    bytes : Bytes

  R   = ["B", "C", "D", "E", "H", "L", "(HL)", "A"]
  RP  = ["BC", "DE", "HL", "SP"]
  RP2 = ["BC", "DE", "HL", "AF"]
  CC  = ["NZ", "Z", "NC", "C", "PO", "PE", "P", "M"]
  ALU = ["ADD A,", "ADC A,", "SUB ", "SBC A,", "AND ", "XOR ", "OR ", "CP "]
  ROT = ["RLC", "RRC", "RL", "RR", "SLA", "SRA", "SLL", "SRL"]

  # Decode the instruction at *addr*. Reads up to 4 bytes from *memory*.
  def self.at(memory : MemoryBus, addr : UInt16) : Decoded
    op = memory.read(addr)
    case op
    when 0xCB
      decode_cb(memory, addr, memory.read(addr &+ 1))
    when 0xED
      decode_ed(memory, addr, memory.read(addr &+ 1))
    when 0xDD
      decode_xy(memory, addr, "IX", "IXH", "IXL")
    when 0xFD
      decode_xy(memory, addr, "IY", "IYH", "IYL")
    else
      decode_unprefixed(memory, addr, op)
    end
  end

  private def self.decoded(addr : UInt16, length : Int32, mnemonic : String, memory : MemoryBus) : Decoded
    bytes = Bytes.new(length)
    length.times { |i| bytes[i] = memory.read(addr &+ i) }
    Decoded.new(addr, length, mnemonic, bytes)
  end

  private def self.imm8(memory : MemoryBus, addr : UInt16) : UInt8
    memory.read(addr)
  end

  private def self.imm16(memory : MemoryBus, addr : UInt16) : UInt16
    lo = memory.read(addr).to_u16
    hi = memory.read(addr &+ 1).to_u16
    (hi << 8) | lo
  end

  private def self.disp(memory : MemoryBus, addr : UInt16) : Int32
    memory.read(addr).unsafe_as(Int8).to_i32
  end

  private def self.hex8(v : UInt8) : String
    "$%02X" % v
  end

  private def self.hex16(v : UInt16) : String
    "$%04X" % v
  end

  private def self.signed_disp(d : Int32) : String
    d >= 0 ? "+%d" % d : "-%d" % -d
  end

  # ---------- Unprefixed ----------

  # ameba:disable Metrics/CyclomaticComplexity
  private def self.decode_unprefixed(memory : MemoryBus, addr : UInt16, op : UInt8) : Decoded
    x = (op >> 6) & 0x03
    y = (op >> 3) & 0x07
    z = op & 0x07
    p = (y >> 1) & 0x03
    q = y & 0x01

    case x
    when 0
      case z
      when 0
        case y
        when 0 then decoded(addr, 1, "NOP", memory)
        when 1 then decoded(addr, 1, "EX AF,AF'", memory)
        when 2
          d = disp(memory, addr &+ 1)
          target = (addr &+ 2) &+ d.to_i16.unsafe_as(UInt16)
          decoded(addr, 2, "DJNZ #{hex16(target)}", memory)
        when 3
          d = disp(memory, addr &+ 1)
          target = (addr &+ 2) &+ d.to_i16.unsafe_as(UInt16)
          decoded(addr, 2, "JR #{hex16(target)}", memory)
        else
          d = disp(memory, addr &+ 1)
          target = (addr &+ 2) &+ d.to_i16.unsafe_as(UInt16)
          decoded(addr, 2, "JR #{CC[y - 4]},#{hex16(target)}", memory)
        end
      when 1
        if q == 0
          decoded(addr, 3, "LD #{RP[p]},#{hex16(imm16(memory, addr &+ 1))}", memory)
        else
          decoded(addr, 1, "ADD HL,#{RP[p]}", memory)
        end
      when 2
        case y
        when 0 then decoded(addr, 1, "LD (BC),A", memory)
        when 1 then decoded(addr, 1, "LD A,(BC)", memory)
        when 2 then decoded(addr, 1, "LD (DE),A", memory)
        when 3 then decoded(addr, 1, "LD A,(DE)", memory)
        when 4 then decoded(addr, 3, "LD (#{hex16(imm16(memory, addr &+ 1))}),HL", memory)
        when 5 then decoded(addr, 3, "LD HL,(#{hex16(imm16(memory, addr &+ 1))})", memory)
        when 6 then decoded(addr, 3, "LD (#{hex16(imm16(memory, addr &+ 1))}),A", memory)
        else        decoded(addr, 3, "LD A,(#{hex16(imm16(memory, addr &+ 1))})", memory)
        end
      when 3
        decoded(addr, 1, q == 0 ? "INC #{RP[p]}" : "DEC #{RP[p]}", memory)
      when 4
        decoded(addr, 1, "INC #{R[y]}", memory)
      when 5
        decoded(addr, 1, "DEC #{R[y]}", memory)
      when 6
        decoded(addr, 2, "LD #{R[y]},#{hex8(imm8(memory, addr &+ 1))}", memory)
      else
        m = ["RLCA", "RRCA", "RLA", "RRA", "DAA", "CPL", "SCF", "CCF"][y]
        decoded(addr, 1, m, memory)
      end
    when 1
      if y == 6 && z == 6
        decoded(addr, 1, "HALT", memory)
      else
        decoded(addr, 1, "LD #{R[y]},#{R[z]}", memory)
      end
    when 2
      decoded(addr, 1, "#{ALU[y]}#{R[z]}", memory)
    else # x == 3
      case z
      when 0 then decoded(addr, 1, "RET #{CC[y]}", memory)
      when 1
        if q == 0
          decoded(addr, 1, "POP #{RP2[p]}", memory)
        else
          case p
          when 0 then decoded(addr, 1, "RET", memory)
          when 1 then decoded(addr, 1, "EXX", memory)
          when 2 then decoded(addr, 1, "JP (HL)", memory)
          else        decoded(addr, 1, "LD SP,HL", memory)
          end
        end
      when 2
        decoded(addr, 3, "JP #{CC[y]},#{hex16(imm16(memory, addr &+ 1))}", memory)
      when 3
        case y
        when 0 then decoded(addr, 3, "JP #{hex16(imm16(memory, addr &+ 1))}", memory)
        when 1 then decoded(addr, 1, "CB-prefix", memory) # handled earlier
        when 2 then decoded(addr, 2, "OUT (#{hex8(imm8(memory, addr &+ 1))}),A", memory)
        when 3 then decoded(addr, 2, "IN A,(#{hex8(imm8(memory, addr &+ 1))})", memory)
        when 4 then decoded(addr, 1, "EX (SP),HL", memory)
        when 5 then decoded(addr, 1, "EX DE,HL", memory)
        when 6 then decoded(addr, 1, "DI", memory)
        else        decoded(addr, 1, "EI", memory)
        end
      when 4
        decoded(addr, 3, "CALL #{CC[y]},#{hex16(imm16(memory, addr &+ 1))}", memory)
      when 5
        if q == 0
          decoded(addr, 1, "PUSH #{RP2[p]}", memory)
        else
          case p
          when 0 then decoded(addr, 3, "CALL #{hex16(imm16(memory, addr &+ 1))}", memory)
          else        decoded(addr, 1, "DB #{hex8(op)} ; prefix", memory)
          end
        end
      when 6
        decoded(addr, 2, "#{ALU[y]}#{hex8(imm8(memory, addr &+ 1))}", memory)
      else # 7 - RST
        decoded(addr, 1, "RST #{hex8((y * 8).to_u8)}", memory)
      end
    end
  end

  # ---------- CB ----------

  private def self.decode_cb(memory : MemoryBus, addr : UInt16, sub : UInt8) : Decoded
    x = (sub >> 6) & 0x03
    y = (sub >> 3) & 0x07
    z = sub & 0x07
    case x
    when 0 then decoded(addr, 2, "#{ROT[y]} #{R[z]}", memory)
    when 1 then decoded(addr, 2, "BIT #{y},#{R[z]}", memory)
    when 2 then decoded(addr, 2, "RES #{y},#{R[z]}", memory)
    else        decoded(addr, 2, "SET #{y},#{R[z]}", memory)
    end
  end

  # ---------- ED ----------

  ED_BLOCK = {
    0xA0_u8 => "LDI", 0xA1_u8 => "CPI", 0xA2_u8 => "INI", 0xA3_u8 => "OUTI",
    0xA8_u8 => "LDD", 0xA9_u8 => "CPD", 0xAA_u8 => "IND", 0xAB_u8 => "OUTD",
    0xB0_u8 => "LDIR", 0xB1_u8 => "CPIR", 0xB2_u8 => "INIR", 0xB3_u8 => "OTIR",
    0xB8_u8 => "LDDR", 0xB9_u8 => "CPDR", 0xBA_u8 => "INDR", 0xBB_u8 => "OTDR",
  }

  # ameba:disable Metrics/CyclomaticComplexity
  private def self.decode_ed(memory : MemoryBus, addr : UInt16, sub : UInt8) : Decoded
    if m = ED_BLOCK[sub]?
      return decoded(addr, 2, m, memory)
    end

    x = (sub >> 6) & 0x03
    y = (sub >> 3) & 0x07
    z = sub & 0x07
    p = (y >> 1) & 0x03
    q = y & 0x01

    if x == 1
      case z
      when 0
        decoded(addr, 2, y == 6 ? "IN (C)" : "IN #{R[y]},(C)", memory)
      when 1
        decoded(addr, 2, y == 6 ? "OUT (C),0" : "OUT (C),#{R[y]}", memory)
      when 2
        decoded(addr, 2, q == 0 ? "SBC HL,#{RP[p]}" : "ADC HL,#{RP[p]}", memory)
      when 3
        nn = hex16(imm16(memory, addr &+ 2))
        decoded(addr, 4, q == 0 ? "LD (#{nn}),#{RP[p]}" : "LD #{RP[p]},(#{nn})", memory)
      when 4
        decoded(addr, 2, "NEG", memory)
      when 5
        decoded(addr, 2, y == 1 ? "RETI" : "RETN", memory)
      when 6
        m = ["IM 0", "IM 0/1", "IM 1", "IM 2", "IM 0", "IM 0/1", "IM 1", "IM 2"][y]
        decoded(addr, 2, m, memory)
      else # z == 7
        m = ["LD I,A", "LD R,A", "LD A,I", "LD A,R", "RRD", "RLD", "NOP", "NOP"][y]
        decoded(addr, 2, m, memory)
      end
    else
      decoded(addr, 2, "DB $ED,#{hex8(sub)}", memory)
    end
  end

  # ---------- DD / FD ----------

  private def self.decode_xy(memory : MemoryBus, addr : UInt16, ix : String, ixh : String, ixl : String) : Decoded
    sub = memory.read(addr &+ 1)

    # DDCB / FDCB: prefix DD/FD CB d op
    if sub == 0xCB
      d = disp(memory, addr &+ 2)
      op = memory.read(addr &+ 3)
      return decode_xycb(addr, ix, d, op, memory)
    end

    # Re-decode as if unprefixed but starting at addr+1, then rewrite operands.
    inner = decode_unprefixed(memory, addr &+ 1, sub)

    # Most DD/FD ops that don't touch HL/H/L are documented as the same
    # instruction with a slight T-state penalty. We still rewrite the operands.
    mnemonic, extra_len = rewrite_xy(memory, addr &+ 1, inner.mnemonic, sub, ix, ixh, ixl)
    decoded(addr, inner.length + 1 + extra_len, mnemonic, memory)
  end

  # Rewrites HL/H/L mentions according to IX/IY rules, and inserts the
  # displacement byte where (HL) becomes (IX+d). Returns {mnemonic, extra_bytes}
  # where extra_bytes is 1 if a displacement was consumed, else 0.
  private def self.rewrite_xy(memory : MemoryBus, sub_addr : UInt16, mnemonic : String, sub : UInt8,
                              ix : String, ixh : String, ixl : String) : Tuple(String, Int32)
    # The displacement byte sits at sub_addr+1 for ops referencing (HL).
    if mnemonic.includes?("(HL)")
      d = disp(memory, sub_addr &+ 1)
      replaced = mnemonic.gsub("(HL)", "(#{ix}#{signed_disp(d)})")
      # Need to also shift any trailing immediate one byte further; the decode_unprefixed already
      # returned the right length for the non-disp case, so we add 1 below for the displacement
      # byte. Trailing immediates for LD (HL),n need re-reading.
      if sub == 0x36 # LD (HL),n  →  LD (IX+d),n
        n = imm8(memory, sub_addr &+ 2)
        return {"LD (#{ix}#{signed_disp(d)}),#{hex8(n)}", 1}
      end
      return {replaced, 1}
    end

    {mnemonic
      .gsub("HL", ix)
      .gsub(/\bH\b/, ixh)
      .gsub(/\bL\b/, ixl), 0}
  end

  # DDCB / FDCB: BIT/RES/SET/rot on (IX+d), optionally also storing to a
  # register (the undocumented "copy" variant for non-BIT ops where z != 6).
  private def self.decode_xycb(addr : UInt16, ix : String, d : Int32, op : UInt8, memory : MemoryBus) : Decoded
    x = (op >> 6) & 0x03
    y = (op >> 3) & 0x07
    z = op & 0x07
    target = "(#{ix}#{signed_disp(d)})"
    text = case x
           when 0
             z == 6 ? "#{ROT[y]} #{target}" : "#{ROT[y]} #{target},#{R[z]}"
           when 1 then "BIT #{y},#{target}"
           when 2
             z == 6 ? "RES #{y},#{target}" : "RES #{y},#{target},#{R[z]}"
           else
             z == 6 ? "SET #{y},#{target}" : "SET #{y},#{target},#{R[z]}"
           end
    decoded(addr, 4, text, memory)
  end

  # Convenience: disassemble *count* sequential instructions starting at addr.
  def self.range(memory : MemoryBus, addr : UInt16, count : Int32) : Array(Decoded)
    result = Array(Decoded).new(count)
    cursor = addr
    count.times do
      d = at(memory, cursor)
      result << d
      cursor = (cursor &+ d.length).to_u16
    end
    result
  end
end
