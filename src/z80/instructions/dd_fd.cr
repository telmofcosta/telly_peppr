# DD/FD-prefix instructions: IX/IY-indexed operations.
#
# DD selects IX, FD selects IY - the logic is identical except for the
# register used. @prefix (0xDD or 0xFD) determines which register is active.
#
# After the DD/FD prefix M1 (4T) and the sub-opcode M1 (4T), 8T are already
# consumed when dispatch_dd/dispatch_fd is called. @opcode holds the sub-opcode.

class Z80::CPU
  # --- IX/IY helper methods ---

  private def ixy_val : UInt16
    @prefix == 0xDD ? @ix : @iy
  end

  private def set_ixy(value : UInt16) : Nil
    if @prefix == 0xDD
      @ix = value
    else
      @iy = value
    end
  end

  private def ixy_h : UInt8
    (ixy_val >> 8).to_u8
  end

  private def ixy_l : UInt8
    (ixy_val & 0xFF).to_u8
  end

  private def set_ixy_h(value : UInt8) : Nil
    set_ixy((value.to_u16 << 8) | ixy_l.to_u16)
  end

  private def set_ixy_l(value : UInt8) : Nil
    set_ixy((ixy_h.to_u16 << 8) | value.to_u16)
  end

  # Like read_reg but index 4 -> IXH/IYH, 5 -> IXL/IYL.
  private def read_reg_ixy(index : UInt8) : UInt8
    case index
    when 4 then ixy_h
    when 5 then ixy_l
    else        read_reg(index)
    end
  end

  # Like write_reg but index 4 -> IXH/IYH, 5 -> IXL/IYL.
  private def write_reg_ixy(index : UInt8, value : UInt8) : Nil
    case index
    when 4 then set_ixy_h(value)
    when 5 then set_ixy_l(value)
    else        write_reg(index, value)
    end
  end

  # --- Dispatch entry points ---

  private def dispatch_dd : Nil
    dispatch_ixy
  end

  private def dispatch_fd : Nil
    dispatch_ixy
  end

  # --- Shared DD/FD instruction dispatch ---

  private def dispatch_ixy : Nil # ameba:disable Metrics/CyclomaticComplexity
    case @opcode
    # ---- JP (IX/IY) (0xE9) - 8T ----
    when 0xE9
      @pc = ixy_val
      finish_instruction

      # ---- INC IXH/IYH (0x24) - 8T (undocumented) ----
    when 0x24
      set_ixy_h(inc8(ixy_h))
      finish_instruction

      # ---- DEC IXH/IYH (0x25) - 8T (undocumented) ----
    when 0x25
      set_ixy_h(dec8(ixy_h))
      finish_instruction

      # ---- INC IXL/IYL (0x2C) - 8T (undocumented) ----
    when 0x2C
      set_ixy_l(inc8(ixy_l))
      finish_instruction

      # ---- DEC IXL/IYL (0x2D) - 8T (undocumented) ----
    when 0x2D
      set_ixy_l(dec8(ixy_l))
      finish_instruction

      # ---- LD r,r' with IXH/IXL mapping (0x40-0x7F except 0x76) ----
      # When neither src nor dst is 6, use IXH/IXL substitution.
      # When src or dst is 6, that's (IX+d) - handled separately below.
      # 0x76 = HALT falls through to main table.
    when 0x40..0x75, 0x77..0x7F
      dst = (@opcode >> 3) & 0x07
      src = @opcode & 0x07

      if src == 6 || dst == 6
        # (IX+d) load - uses real H,L registers, not IXH/IXL
        if src == 6 && dst == 6
          # LD (IX+d),(IX+d) is not valid - falls through to unprefixed
          @prefix = 0_u8
          dispatch_unprefixed
        elsif dst == 6
          # LD (IX+d), r - 19T
          dispatch_ixy_ld_ixy_d_r(src)
        else
          # LD r, (IX+d) - 19T
          dispatch_ixy_ld_r_ixy_d(dst)
        end
      else
        # Register-to-register with IXH/IXL substitution - 8T
        write_reg_ixy(dst, read_reg_ixy(src))
        finish_instruction
      end

      # ---- ALU A, IXH/IXL (0x80-0xBF, undocumented) ----
      # When src is 6, that's ALU A,(IX+d) - handled separately.
    when 0x80..0xBF
      op = (@opcode >> 3) & 0x07
      src = @opcode & 0x07

      if src == 6
        # ALU A, (IX+d) - 19T
        dispatch_ixy_alu_ixy_d(op)
      else
        # ALU A, IXH/IXL (undocumented) - 8T
        alu(op, read_reg_ixy(src))
        finish_instruction
      end

      # ---- INC IX/IY (0x23) - 10T ----
    when 0x23
      case @step
      when 0 then start_internal(ir)
      when 1 then start_internal(ir)
      else
        set_ixy(ixy_val &+ 1)
        finish_instruction
      end
      # ---- DEC IX/IY (0x2B) - 10T ----
    when 0x2B
      case @step
      when 0 then start_internal(ir)
      when 1 then start_internal(ir)
      else
        set_ixy(ixy_val &- 1)
        finish_instruction
      end
      # ---- LD SP, IX/IY (0xF9) - 10T ----
    when 0xF9
      case @step
      when 0 then start_internal(ir)
      when 1 then start_internal(ir)
      else
        @sp = ixy_val
        finish_instruction
      end
      # ---- LD IXH/IYH, n (0x26) - 11T (undocumented) ----
    when 0x26
      case @step
      when 0 then fetch_operand
      else
        set_ixy_h(@latch)
        finish_instruction
      end
      # ---- LD IXL/IYL, n (0x2E) - 11T (undocumented) ----
    when 0x2E
      case @step
      when 0 then fetch_operand
      else
        set_ixy_l(@latch)
        finish_instruction
      end
      # ---- LD IX/IY, nn (0x21) - 14T ----
    when 0x21
      case @step
      when 0 then fetch_operand
      when 1
        @latch_hi = @latch
        fetch_operand
      else
        set_ixy((@latch.to_u16 << 8) | @latch_hi.to_u16)
        finish_instruction
      end
      # ---- POP IX/IY (0xE1) - 14T ----
    when 0xE1
      case @step
      when 0 then start_mem_read(@sp)
      when 1
        @sp &+= 1
        @addr_latch = @latch.to_u16
        start_mem_read(@sp)
      else
        @sp &+= 1
        set_ixy((@latch.to_u16 << 8) | @addr_latch)
        finish_instruction
      end
      # ---- ADD IX/IY, rr (0x09,0x19,0x29,0x39) - 15T ----
    when 0x09, 0x19, 0x29, 0x39
      rp = (@opcode >> 4) & 0x03
      if @step < 7
        start_internal(ir)
      else
        @wz = ixy_val &+ 1
        ixy = ixy_val.to_u32
        # rp=2 means IX/IY itself, not HL
        rp_val = (rp == 2 ? ixy_val : read_rp(rp)).to_u32
        result = ixy &+ rp_val
        set_ixy((result & 0xFFFF).to_u16)
        hi = ((result >> 8) & 0xFF_u32).to_u8
        @f = (@f & (Flags::S | Flags::Z | Flags::PV)) |
             (hi & (Flags::Y | Flags::X)) |
             (((ixy ^ rp_val ^ result) & 0x1000_u32) != 0 ? Flags::H : 0_u8) |
             (result > 0xFFFF_u32 ? Flags::C : 0_u8)
        finish_instruction
      end

      # ---- PUSH IX/IY (0xE5) - 15T ----
    when 0xE5
      case @step
      when 0 then start_internal(ir)
      when 1
        @sp &-= 1
        start_mem_write(@sp, ixy_h)
      when 2
        @sp &-= 1
        start_mem_write(@sp, ixy_l)
      else finish_instruction
      end
      # ---- LD (IX+d), n (0x36) - 19T ----
    when 0x36
      case @step
      when 0 then fetch_operand # displacement d
      when 1
        @latch_hi = @latch # save d
        fetch_operand      # immediate n
      when 2
        d = @latch_hi.unsafe_as(Int8)
        @addr_latch = ixy_val &+ d.to_i16.unsafe_as(UInt16)
        @wz = @addr_latch
        start_internal(@pc &- 1)
      when 3 then start_internal(@pc &- 1)
      when 4 then start_mem_write(@addr_latch, @latch)
      else        finish_instruction
      end
      # ---- INC (IX+d) (0x34) - 23T ----
    when 0x34
      dispatch_ixy_inc_dec_ixy_d(true)
      # ---- DEC (IX+d) (0x35) - 23T ----
    when 0x35
      dispatch_ixy_inc_dec_ixy_d(false)
      # ---- LD (nn), IX/IY (0x22) - 20T ----
    when 0x22
      case @step
      when 0 then fetch_operand
      when 1
        @addr_latch = @latch.to_u16
        fetch_operand
      when 2
        @addr_latch |= @latch.to_u16 << 8
        @wz = @addr_latch &+ 1
        start_mem_write(@addr_latch, ixy_l)
      when 3 then start_mem_write(@addr_latch &+ 1, ixy_h)
      else        finish_instruction
      end
      # ---- LD IX/IY, (nn) (0x2A) - 20T ----
    when 0x2A
      case @step
      when 0 then fetch_operand
      when 1
        @addr_latch = @latch.to_u16
        fetch_operand
      when 2
        @addr_latch |= @latch.to_u16 << 8
        @wz = @addr_latch &+ 1
        start_mem_read(@addr_latch)
      when 3
        @latch_hi = @latch
        start_mem_read(@addr_latch &+ 1)
      else
        set_ixy((@latch.to_u16 << 8) | @latch_hi.to_u16)
        finish_instruction
      end
      # ---- EX (SP), IX/IY (0xE3) - 23T ----
    when 0xE3
      case @step
      when 0 then start_mem_read(@sp) # read low from (SP)
      when 1
        @addr_latch = @latch.to_u16 # save low byte before next read overwrites @latch
        start_mem_read(@sp &+ 1)    # read high from (SP+1)
      when 2
        @latch_hi = @latch # save high byte
        start_internal(@sp &+ 1)
      when 3 then start_mem_write(@sp &+ 1, ixy_h)
      when 4 then start_mem_write(@sp, ixy_l)
      when 5 then start_internal(@sp)
      when 6 then start_internal(@sp)
      else
        set_ixy((@latch_hi.to_u16 << 8) | @addr_latch)
        @wz = ixy_val # WZ = IX/IY post-exchange
        finish_instruction
      end
      # ---- DDCB/FDCB prefix (0xCB) ----
    when 0xCB
      dispatch_ixy_cb
      # ---- Fallthrough: opcode has no IX/IY meaning ----
    else
      @prefix = 0_u8
      dispatch_unprefixed
    end
  end

  # --- LD r, (IX+d) - 19T ---
  # step 0: fetch d, step 1-5: 5x Internal(@pc-1), step 6: mem_read(IX+d), step 7: write reg, finish
  private def dispatch_ixy_ld_r_ixy_d(dst : UInt8) : Nil
    case @step
    when 0 then fetch_operand
    when 1, 2, 3, 4, 5
      if @step == 1
        d = @latch.unsafe_as(Int8)
        @addr_latch = ixy_val &+ d.to_i16.unsafe_as(UInt16)
        @wz = @addr_latch
      end
      start_internal(@pc &- 1)
    when 6 then start_mem_read(@addr_latch)
    else
      write_reg(dst, @latch) # real H,L - not IXH/IXL
      finish_instruction
    end
  end

  # --- LD (IX+d), r - 19T ---
  # step 0: fetch d, step 1-5: 5x Internal(@pc-1), step 6: mem_write(IX+d, reg), step 7: finish
  private def dispatch_ixy_ld_ixy_d_r(src : UInt8) : Nil
    case @step
    when 0 then fetch_operand
    when 1, 2, 3, 4, 5
      if @step == 1
        d = @latch.unsafe_as(Int8)
        @addr_latch = ixy_val &+ d.to_i16.unsafe_as(UInt16)
        @wz = @addr_latch
      end
      start_internal(@pc &- 1)
    when 6 then start_mem_write(@addr_latch, read_reg(src)) # real H,L
    else        finish_instruction
    end
  end

  # --- ALU A, (IX+d) - 19T ---
  # step 0: fetch d, step 1-5: 5x Internal(@pc-1), step 6: mem_read(IX+d), step 7: alu, finish
  private def dispatch_ixy_alu_ixy_d(op : UInt8) : Nil
    case @step
    when 0 then fetch_operand
    when 1, 2, 3, 4, 5
      if @step == 1
        d = @latch.unsafe_as(Int8)
        @addr_latch = ixy_val &+ d.to_i16.unsafe_as(UInt16)
        @wz = @addr_latch
      end
      start_internal(@pc &- 1)
    when 6 then start_mem_read(@addr_latch)
    else
      alu(op, @latch)
      finish_instruction
    end
  end

  # --- INC/DEC (IX+d) - 23T ---step 0: fetch d, step 1-5: 5x Internal(@pc-1), step 6:
  # mem_read(IX+d), step 7: Internal(IX+d), step 8: mem_write(IX+d, result), step 9: finish
  private def dispatch_ixy_inc_dec_ixy_d(is_inc : Bool) : Nil
    case @step
    when 0 then fetch_operand
    when 1, 2, 3, 4, 5
      if @step == 1
        d = @latch.unsafe_as(Int8)
        @addr_latch = ixy_val &+ d.to_i16.unsafe_as(UInt16)
        @wz = @addr_latch
      end
      start_internal(@pc &- 1)
    when 6 then start_mem_read(@addr_latch)
    when 7
      @latch = is_inc ? inc8(@latch) : dec8(@latch)
      start_internal(@addr_latch)
    when 8 then start_mem_write(@addr_latch, @latch)
    else        finish_instruction
    end
  end

  # --- DDCB/FDCB prefix handler ---
  # After DD/FD (4T M1) + CB (4T M1) = 8T already consumed.
  # step 0: fetch displacement (3T)
  # step 1: fetch CB sub-opcode (3T)
  # step 2-3: 2x Internal(@pc-1)
  # step 4: mem_read(IX+d)
  # step 5: Internal(IX+d)
  # BIT: step 6 = set flags, finish (20T total)
  # Others: step 6 = mem_write(IX+d, result), step 7 = leak + finish (23T total)
  private def dispatch_ixy_cb : Nil # ameba:disable Metrics/CyclomaticComplexity
    case @step
    when 0 then fetch_operand # displacement d
    when 1
      @latch_hi = @latch # save displacement
      fetch_operand      # CB sub-opcode
    when 2
      # @latch now holds the CB sub-opcode, save it and compute address
      d = @latch_hi.unsafe_as(Int8)
      @addr_latch = ixy_val &+ d.to_i16.unsafe_as(UInt16)
      @wz = @addr_latch  # WZ = IX+d for DDCB/FDCB
      @latch_hi = @latch # reuse latch_hi for the CB opcode
      start_internal(@pc &- 1)
    when 3 then start_internal(@pc &- 1)
    when 4 then start_mem_read(@addr_latch)
    when 5 then start_internal(@addr_latch)
    else
      cb_opcode = @latch_hi
      group = (cb_opcode >> 6) & 0x03
      bit = (cb_opcode >> 3) & 0x07
      reg = cb_opcode & 0x07

      if group == 1
        # BIT n, (IX+d) - step 6: set flags, finish
        if @step == 6
          bit_test(bit, @latch, (@addr_latch >> 8).to_u8)
          finish_instruction
        end
      else
        # Rotate/shift/RES/SET (IX+d)
        if @step == 6
          result = case group
                   when 0 then rotate_shift(bit, @latch)
                   when 2 then @latch & ~(1_u8 << bit)
                   else        @latch | (1_u8 << bit) # group 3
                   end
          @latch = result
          start_mem_write(@addr_latch, result)
        else
          # step 7: undocumented register leak + finish
          write_reg(reg, @latch) if reg != 6
          finish_instruction
        end
      end
    end
  end
end
