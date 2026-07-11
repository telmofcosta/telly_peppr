# ED-prefix instructions: block operations, I/O, 16-bit arithmetic, etc.
#
# The ED prefix (4T M1) and sub-opcode (4T M1) are already fetched before
# dispatch_ed is called (8T consumed). The sub-opcode is in @opcode.

class Z80::CPU
  private def dispatch_ed : Nil # ameba:disable Metrics/CyclomaticComplexity
    case @opcode
    # ---- NEG (0x44 and mirrors: 0x4C,0x54,0x5C,0x64,0x6C,0x74,0x7C) - 8T ----
    when 0x44, 0x4C, 0x54, 0x5C, 0x64, 0x6C, 0x74, 0x7C
      old = @a
      @a = 0_u8 &- old
      @f = Flags::SZ53P[@a] & 0xFB_u8 |
           Flags::N |
           (old == 0x80_u8 ? Flags::PV : 0_u8) |
           ((0 ^ old.to_u32 ^ @a.to_u32) & 0x10 != 0 ? Flags::H : 0_u8) |
           (old != 0 ? Flags::C : 0_u8)
      finish_instruction

      # ---- IM 0 (0x46,0x4E,0x66,0x6E) - 8T ----
    when 0x46, 0x4E, 0x66, 0x6E
      @im = 0_u8
      finish_instruction

      # ---- IM 1 (0x56,0x76) - 8T ----
    when 0x56, 0x76
      @im = 1_u8
      finish_instruction

      # ---- IM 2 (0x5E,0x7E) - 8T ----
    when 0x5E, 0x7E
      @im = 2_u8
      finish_instruction

      # ---- LD I,A (0x47) - 9T ----
    when 0x47
      case @step
      when 0 then start_internal(ir)
      else
        @i = @a
        finish_instruction
      end
      # ---- LD R,A (0x4F) - 9T ----
    when 0x4F
      case @step
      when 0 then start_internal(ir)
      else
        @r = @a
        finish_instruction
      end
      # ---- LD A,I (0x57) - 9T ----
    when 0x57
      case @step
      when 0 then start_internal(ir)
      else
        @a = @i
        @f = (@f & Flags::C) |
             Flags::SZ53P[@a] & 0xFB_u8 |
             (@iff2 ? Flags::PV : 0_u8)
        finish_instruction
      end
      # ---- LD A,R (0x5F) - 9T ----
    when 0x5F
      case @step
      when 0 then start_internal(ir)
      else
        @a = @r
        @f = (@f & Flags::C) |
             Flags::SZ53P[@a] & 0xFB_u8 |
             (@iff2 ? Flags::PV : 0_u8)
        finish_instruction
      end
      # ---- IN r,(C) (0x40,0x48,0x50,0x58,0x60,0x68,0x78) - 12T ----
      # ---- IN (C) (0x70 undocumented) - 12T ----
    when 0x40, 0x48, 0x50, 0x58, 0x60, 0x68, 0x70, 0x78
      r = (@opcode >> 3) & 0x07
      case @step
      when 0
        @wz = bc &+ 1
        start_io_read(bc)
      else
        @f = (@f & Flags::C) | Flags::SZ53P[@latch]
        write_reg(r, @latch) unless r == 6 # 0x70: discard result
        finish_instruction
      end

      # ---- OUT (C),r (0x41,0x49,0x51,0x59,0x61,0x69,0x79) - 12T ----
      # ---- OUT (C),0 (0x71 undocumented) - 12T ----
    when 0x41, 0x49, 0x51, 0x59, 0x61, 0x69, 0x71, 0x79
      r = (@opcode >> 3) & 0x07
      case @step
      when 0
        value = r == 6 ? 0_u8 : read_reg(r)
        @wz = bc &+ 1
        start_io_write(bc, value)
      else
        finish_instruction
      end

      # ---- RETN (0x45,0x55,0x65,0x75) - 14T ----
    when 0x45, 0x55, 0x65, 0x75
      case @step
      when 0 then start_mem_read(@sp)
      when 1
        @sp &+= 1
        @addr_latch = @latch.to_u16
        start_mem_read(@sp)
      else
        @sp &+= 1
        @pc = (@latch.to_u16 << 8) | @addr_latch
        @wz = @pc
        @iff1 = @iff2
        finish_instruction
      end
      # ---- RETI (0x4D,0x5D,0x6D,0x7D) - 14T ----
    when 0x4D, 0x5D, 0x6D, 0x7D
      case @step
      when 0 then start_mem_read(@sp)
      when 1
        @sp &+= 1
        @addr_latch = @latch.to_u16
        start_mem_read(@sp)
      else
        @sp &+= 1
        @pc = (@latch.to_u16 << 8) | @addr_latch
        @wz = @pc
        @iff1 = @iff2
        finish_instruction
      end
      # ---- SBC HL,rr (0x42,0x52,0x62,0x72) - 15T ----
    when 0x42, 0x52, 0x62, 0x72
      rp = (@opcode >> 4) & 0x03
      if @step < 7
        start_internal(ir)
      else
        @wz = hl &+ 1
        c = flag?(Flags::C) ? 1_u32 : 0_u32
        hl_val = hl.to_u32
        rp_val = read_rp(rp).to_u32
        result = hl_val &- rp_val &- c
        r16 = (result & 0xFFFF).to_u16
        self.hl = r16
        hi = ((r16 >> 8) & 0xFF).to_u8
        @f = (hi & Flags::S) | (r16 == 0 ? Flags::Z : 0_u8) |
             (hi & (Flags::Y | Flags::X)) | Flags::N |
             ((((hl_val ^ rp_val) & (hl_val ^ result)) & 0x8000) != 0 ? Flags::PV : 0_u8) |
             (((hl_val ^ rp_val ^ result) & 0x1000) != 0 ? Flags::H : 0_u8) |
             (hl_val < rp_val + c ? Flags::C : 0_u8)
        finish_instruction
      end

      # ---- ADC HL,rr (0x4A,0x5A,0x6A,0x7A) - 15T ----
    when 0x4A, 0x5A, 0x6A, 0x7A
      rp = (@opcode >> 4) & 0x03
      if @step < 7
        start_internal(ir)
      else
        @wz = hl &+ 1
        c = flag?(Flags::C) ? 1_u32 : 0_u32
        hl_val = hl.to_u32
        rp_val = read_rp(rp).to_u32
        result = hl_val &+ rp_val &+ c
        r16 = (result & 0xFFFF).to_u16
        self.hl = r16
        hi = ((r16 >> 8) & 0xFF).to_u8
        @f = (hi & Flags::S) | (r16 == 0 ? Flags::Z : 0_u8) |
             (hi & (Flags::Y | Flags::X)) |
             (((~(hl_val ^ rp_val) & (hl_val ^ result)) & 0x8000) != 0 ? Flags::PV : 0_u8) |
             (((hl_val ^ rp_val ^ result) & 0x1000) != 0 ? Flags::H : 0_u8) |
             (result > 0xFFFF ? Flags::C : 0_u8)
        finish_instruction
      end

      # ---- RRD (0x67) - 18T ----
    when 0x67
      case @step
      when 0          then start_mem_read(hl)
      when 1, 2, 3, 4 then start_internal(hl)
      when 5
        mem = @latch
        new_mem = ((@a & 0x0F) << 4) | (mem >> 4)
        @a = (@a & 0xF0) | (mem & 0x0F)
        @f = (@f & Flags::C) | Flags::SZ53P[@a]
        start_mem_write(hl, new_mem)
      else
        finish_instruction
      end
      # ---- RLD (0x6F) - 18T ----
    when 0x6F
      case @step
      when 0          then start_mem_read(hl)
      when 1, 2, 3, 4 then start_internal(hl)
      when 5
        mem = @latch
        new_mem = ((mem & 0x0F) << 4) | (@a & 0x0F)
        @a = (@a & 0xF0) | (mem >> 4)
        @f = (@f & Flags::C) | Flags::SZ53P[@a]
        start_mem_write(hl, new_mem)
      else
        finish_instruction
      end
      # ---- LD (nn),rr (0x43,0x53,0x63,0x73) - 20T ----
    when 0x43, 0x53, 0x63, 0x73
      rp = (@opcode >> 4) & 0x03
      case @step
      when 0 then fetch_operand
      when 1
        @addr_latch = @latch.to_u16
        fetch_operand
      when 2
        @addr_latch |= @latch.to_u16 << 8
        @wz = @addr_latch &+ 1
        value = read_rp(rp)
        start_mem_write(@addr_latch, (value & 0xFF).to_u8)
      when 3
        value = read_rp(rp)
        start_mem_write(@addr_latch &+ 1, (value >> 8).to_u8)
      else
        finish_instruction
      end

      # ---- LD rr,(nn) (0x4B,0x5B,0x6B,0x7B) - 20T ----
    when 0x4B, 0x5B, 0x6B, 0x7B
      rp = (@opcode >> 4) & 0x03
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
        write_rp(rp, (@latch.to_u16 << 8) | @latch_hi.to_u16)
        finish_instruction
      end

      # ---- LDI (0xA0) - 16T ----
    when 0xA0
      ed_ldi_ldd(inc: true, repeat: false)
      # ---- LDD (0xA8) - 16T ----
    when 0xA8
      ed_ldi_ldd(inc: false, repeat: false)
      # ---- LDIR (0xB0) - 21T/16T ----
    when 0xB0
      ed_ldi_ldd(inc: true, repeat: true)
      # ---- LDDR (0xB8) - 21T/16T ----
    when 0xB8
      ed_ldi_ldd(inc: false, repeat: true)
      # ---- CPI (0xA1) - 16T ----
    when 0xA1
      ed_cpi_cpd(inc: true, repeat: false)
      # ---- CPD (0xA9) - 16T ----
    when 0xA9
      ed_cpi_cpd(inc: false, repeat: false)
      # ---- CPIR (0xB1) - 21T/16T ----
    when 0xB1
      ed_cpi_cpd(inc: true, repeat: true)
      # ---- CPDR (0xB9) - 21T/16T ----
    when 0xB9
      ed_cpi_cpd(inc: false, repeat: true)
      # ---- INI (0xA2) - 16T ----
    when 0xA2
      ed_ini_ind(inc: true, repeat: false)
      # ---- IND (0xAA) - 16T ----
    when 0xAA
      ed_ini_ind(inc: false, repeat: false)
      # ---- INIR (0xB2) - 21T/16T ----
    when 0xB2
      ed_ini_ind(inc: true, repeat: true)
      # ---- INDR (0xBA) - 21T/16T ----
    when 0xBA
      ed_ini_ind(inc: false, repeat: true)
      # ---- OUTI (0xA3) - 16T ----
    when 0xA3
      ed_outi_outd(inc: true, repeat: false)
      # ---- OUTD (0xAB) - 16T ----
    when 0xAB
      ed_outi_outd(inc: false, repeat: false)
      # ---- OTIR (0xB3) - 21T/16T ----
    when 0xB3
      ed_outi_outd(inc: true, repeat: true)
      # ---- OTDR (0xBB) - 21T/16T ----
    when 0xBB
      ed_outi_outd(inc: false, repeat: true)
      # ---- Undefined ED opcodes - NOP (8T) ----
    else
      finish_instruction
    end
  end

  # --- Block operation helpers ---

  # LDI/LDD/LDIR/LDDR
  private def ed_ldi_ldd(inc : Bool, repeat : Bool) : Nil # ameba:disable Metrics/CyclomaticComplexity
    case @step
    when 0 then start_mem_read(hl)
    when 1
      @addr_latch = de # capture DE before modification for contention
      start_mem_write(de, @latch)
    when 2 then start_internal(@addr_latch)
    when 3 then start_internal(@addr_latch)
    when 4
      transferred = @latch
      if inc
        self.hl = hl &+ 1
        self.de = de &+ 1
      else
        self.hl = hl &- 1
        self.de = de &- 1
      end
      self.bc = bc &- 1

      n = @a &+ transferred
      @f = (@f & (Flags::S | Flags::Z | Flags::C)) |
           (n & Flags::X) |
           (n & 0x02 != 0 ? Flags::Y : 0_u8) |
           (bc != 0 ? Flags::PV : 0_u8)

      if repeat && bc != 0
        @wz = @pc &- 1
        start_internal(@addr_latch)
      else
        finish_instruction
      end
    when 5, 6, 7, 8 then start_internal(@addr_latch)
    else # step 9
      @pc &-= 2
      finish_instruction
    end
  end

  # CPI/CPD/CPIR/CPDR
  private def ed_cpi_cpd(inc : Bool, repeat : Bool) : Nil # ameba:disable Metrics/CyclomaticComplexity
    case @step
    when 0             then start_mem_read(hl)
    when 1, 2, 3, 4, 5 then start_internal(hl)
    when 6
      value = @latch
      result = @a &- value
      hf = (@a ^ value ^ result) & 0x10 != 0 ? Flags::H : 0_u8
      n = result &- (hf != 0 ? 1_u8 : 0_u8)

      if inc
        self.hl = hl &+ 1
      else
        self.hl = hl &- 1
      end
      self.bc = bc &- 1

      @f = (@f & Flags::C) | (result & Flags::S) |
           (result == 0 ? Flags::Z : 0_u8) | hf | Flags::N |
           (n & Flags::X) | (n & 0x02 != 0 ? Flags::Y : 0_u8) |
           (bc != 0 ? Flags::PV : 0_u8)

      if repeat && bc != 0 && result != 0
        @wz = @pc &- 1
        start_internal(hl)
      else
        # Non-repeat or final iteration: WZ += 1 (CPI) or WZ -= 1 (CPD)
        @wz = inc ? @wz &+ 1 : @wz &- 1
        finish_instruction
      end
    when 7, 8, 9, 10 then start_internal(hl)
    else # step 11
      @pc &-= 2
      finish_instruction
    end
  end

  # INI/IND/INIR/INDR
  private def ed_ini_ind(inc : Bool, repeat : Bool) : Nil
    case @step
    when 0 then start_internal(ir)
    when 1 then start_io_read(bc)
    when 2 then start_mem_write(hl, @latch)
    when 3
      transferred = @latch
      @b = @b &- 1

      if inc
        self.hl = hl &+ 1
        @wz = bc &+ 1
        block_io_flags(transferred, @c &+ 1)
      else
        self.hl = hl &- 1
        @wz = bc &- 1
        block_io_flags(transferred, @c &- 1)
      end

      if repeat && @b != 0
        @wz = @pc &- 1
        start_internal(hl)
      else
        finish_instruction
      end
    when 4, 5, 6, 7 then start_internal(hl)
    else # step 8
      @pc &-= 2
      finish_instruction
    end
  end

  # OUTI/OUTD/OTIR/OTDR
  private def ed_outi_outd(inc : Bool, repeat : Bool) : Nil
    case @step
    when 0 then start_internal(ir)
    when 1 then start_mem_read(hl)
    when 2
      @b = @b &- 1
      start_io_write(bc, @latch)
    when 3
      transferred = @latch

      if inc
        self.hl = hl &+ 1
        @wz = bc &+ 1
      else
        self.hl = hl &- 1
        @wz = bc &- 1
      end

      block_io_flags(transferred, @l)

      if repeat && @b != 0
        @wz = @pc &- 1
        start_internal(hl)
      else
        finish_instruction
      end
    when 4, 5, 6, 7 then start_internal(hl)
    else # step 8
      @pc &-= 2
      finish_instruction
    end
  end

  # Flag computation shared by INI/IND/OUTI/OUTD and their repeat variants.
  private def block_io_flags(transferred : UInt8, port_reg : UInt8) : Nil
    temp2 = transferred.to_u16 &+ port_reg.to_u16
    overflow = temp2 > 0xFF
    @f = (transferred & 0x80 != 0 ? Flags::N : 0_u8) |
         (overflow ? Flags::H | Flags::C : 0_u8) |
         (Flags::SZ53P[((temp2 & 0x07).to_u8 ^ @b)] & Flags::PV) |
         (Flags::SZ53P[@b] & 0xFB_u8)
  end
end
