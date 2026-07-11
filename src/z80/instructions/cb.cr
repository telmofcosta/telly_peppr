# CB-prefix instructions: rotates, shifts, BIT, RES, SET.
#
# The CB prefix (4T M1) and sub-opcode (4T M1) are already fetched before
# dispatch_cb is called (8T consumed). The sub-opcode is in @opcode.
#
# Sub-opcode encoding (bits 7-6 / 5-3 / 2-0):
#   group (0=rot/shift, 1=BIT, 2=RES, 3=SET) / op or bit / register
#
# Timing:
#   Register operand:           8T  (two M1 fetches only)
#   BIT n, (HL):               12T  (+ MemRead 3T + Internal 1T)
#   Rotate/shift/RES/SET (HL): 15T  (+ MemRead 3T + Internal 1T + MemWrite 3T)

class Z80::CPU
  private def dispatch_cb : Nil
    group = (@opcode >> 6) & 0x03
    bit = (@opcode >> 3) & 0x07
    reg = @opcode & 0x07

    if reg == 6
      # --- (HL) operand ---
      dispatch_cb_hl(group, bit)
    else
      # --- Register operand: no extra M-cycles ---
      value = read_reg(reg)

      case group
      when 0 # Rotate/shift
        write_reg(reg, rotate_shift(bit, value))
      when 1 # BIT
        bit_test(bit, value, value)
      when 2 # RES
        write_reg(reg, value & ~(1_u8 << bit))
      when 3 # SET
        write_reg(reg, value | (1_u8 << bit))
      end

      finish_instruction
    end
  end

  # (HL) variants require extra M-cycles tracked via @step.
  private def dispatch_cb_hl(group : UInt8, bit : UInt8) : Nil
    if group == 1
      # BIT n, (HL): MemRead(3T) + Internal(1T) = 4T extra
      case @step
      when 0 then start_mem_read(hl)
      when 1
        bit_test(bit, @latch, ((@wz >> 8) & 0xFF).to_u8)
        start_internal(hl)
      else
        finish_instruction
      end
    else
      # Rotate/shift / RES / SET on (HL): MemRead(3T) + Internal(1T) + MemWrite(3T)
      case @step
      when 0 then start_mem_read(hl)
      when 1
        @latch = case group
                 when 0 then rotate_shift(bit, @latch)
                 when 2 then @latch & ~(1_u8 << bit)
                 else        @latch | (1_u8 << bit) # group 3
                 end
        start_internal(hl)
      when 2 then start_mem_write(hl, @latch)
      else
        finish_instruction
      end
    end
  end

  # Sets flags for BIT n, r / BIT n, (HL).
  # yx_source: the register value for register operands, WZ high byte for (HL).
  private def bit_test(bit : UInt8, value : UInt8, yx_source : UInt8) : Nil
    tested = value & (1_u8 << bit)
    yx = yx_source & (Flags::Y | Flags::X)

    @f = (@f & Flags::C) | Flags::H |
         (tested == 0 ? (Flags::Z | Flags::PV) : 0_u8) |
         (bit == 7 && tested != 0 ? Flags::S : 0_u8) | yx
  end
end
