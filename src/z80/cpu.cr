# Z80 CPU - T-state accurate state machine.
#
# The CPU advances exactly one T-state per tick() call. Instructions are
# decomposed into M-cycles (M1 fetch, memory read/write, I/O, internal),
# each taking a fixed number of T-states:
#
#   M1 Fetch:     4T  (T1: PC→bus, T2: read+PC++, T3: refresh, T4: decode)
#   Memory Read:  3T  (T1: addr→bus, T2: read, T3: latch)
#   Memory Write: 3T  (T1: addr→bus, T2: data→bus, T3: write)
#   I/O Read:     4T  (T1: port→bus, T2: IORQ, T3: read, T4: complete)
#   I/O Write:    4T  (T1: port→bus, T2: IORQ, T3: write, T4: complete)
#   Internal:     1T  (no bus activity)
#
# After each M-cycle completes, the instruction handler is called to set
# up the next M-cycle or signal instruction completion. The handler tracks
# progress via @step (incremented after each M-cycle).

class Z80::CPU
  # --- Registers ---

  property a : UInt8 = 0xFF_u8
  property f : UInt8 = 0xFF_u8
  property b : UInt8 = 0x00_u8
  property c : UInt8 = 0x00_u8
  property d : UInt8 = 0x00_u8
  property e : UInt8 = 0x00_u8
  property h : UInt8 = 0x00_u8
  property l : UInt8 = 0x00_u8

  property a_shadow : UInt8 = 0xFF_u8
  property f_shadow : UInt8 = 0xFF_u8
  property b_shadow : UInt8 = 0x00_u8
  property c_shadow : UInt8 = 0x00_u8
  property d_shadow : UInt8 = 0x00_u8
  property e_shadow : UInt8 = 0x00_u8
  property h_shadow : UInt8 = 0x00_u8
  property l_shadow : UInt8 = 0x00_u8

  property sp : UInt16 = 0xFFFF_u16
  property pc : UInt16 = 0x0000_u16
  property ix : UInt16 = 0x0000_u16
  property iy : UInt16 = 0x0000_u16

  property i : UInt8 = 0x00_u8
  property r : UInt8 = 0x00_u8

  # --- CPU state ---

  property tstates : Int64 = 0_i64
  # Monotonic count of M1 opcode fetches since the last `reset`. Bumps once per
  # regular M1 cycle (so DD/FD-prefixed instructions count as 2), and explicitly
  # excludes the interrupt-acknowledge M1. This is exactly the "R-increment, INTA
  # excluded" counter that RZX uses as its per-frame IC target.
  property m1_fetches : UInt64 = 0_u64
  property? halted : Bool = false
  property? iff1 : Bool = false
  property? iff2 : Bool = false
  property im : UInt8 = 0_u8

  # Undocumented internal registers.
  # Q: tracks whether previous instruction modified flags (for SCF/CCF).
  # WZ (MEMPTR): internal register used for undocumented flag behavior.
  property q : UInt8 = 0_u8
  property last_q : UInt8 = 0_u8
  property wz : UInt16 = 0_u16

  # --- Bus interfaces ---

  getter memory : MemoryBus
  # The IO bus is writable so RZX playback can wrap it with `Spectrum::Rzx::RzxIOShim`
  # for the duration of a recording, then restore the original on exhaustion.
  property io : IOBus

  # --- M-cycle state machine ---

  enum MCycle
    M1Fetch
    MemRead
    MemWrite
    IORead
    IOWrite
    Internal
  end

  @mcycle : MCycle = MCycle::M1Fetch
  @mcycle_t : Int32 = 0 # T-state within current M-cycle (0 before first tick)

  # Bus state visible during M-cycles.
  getter bus_addr : UInt16 = 0
  getter bus_data : UInt8 = 0

  # --- Instruction state ---

  @opcode : UInt8 = 0
  @prefix : UInt8 = 0 # 0 = unprefixed, 0xCB/0xDD/0xED/0xFD
  @step : Int32 = 0   # instruction step (0 = just decoded, increments after each M-cycle)

  # Scratch registers for passing data between M-cycles within an instruction.
  @latch : UInt8 = 0       # last byte read from memory/IO
  @latch_hi : UInt8 = 0    # second byte for 16-bit reads
  @addr_latch : UInt16 = 0 # computed address

  # True when the instruction has just been decoded (Q tracking).
  @just_decoded : Bool = false

  # Set by EI to suppress maskable-INT acceptance for exactly one
  # instruction. Real Z80 disables INT sampling on the M1 fetch of the
  # instruction following EI; we model the equivalent by rejecting any
  # `interrupt()` call between EI's completion and the next non-EI
  # instruction's completion. Cleared by `finish_instruction` of any
  # non-EI opcode.
  # Exposed as a property so RZX rewind snapshots can save/restore it.
  # SZX does not carry this field but a snapshot taken between EI and
  # the following instruction must round-trip it for an exact replay.
  property? ei_pending : Bool = false

  # Maskable-INT line state. Real Z80 has a level-sensitive /INT pin that the source holds active
  # for some number of T-states; the CPU samples it at the end of each instruction's last M-cycle
  # and accepts if `iff1` is set. `assert_int(duration_t)` raises the line at the current tstates
  # for `duration_t` T-states; `step` clears it on acceptance or pulse expiry.
  property? int_active : Bool = false
  # Exposed for RZX rewind snapshots (paired with `int_active`).
  property int_expire_t : Int64 = 0_i64

  # While set, an active /INT is not accepted, but its pulse still expires on time. A machine
  # whose interrupt line is gated by a level of its own (the ZX-Poly's #7FFD bit 7, or a module
  # being fed its reset bytes) sets this before each instruction boundary.
  property? int_blocked : Bool = false

  # A non-maskable interrupt request. /NMI is edge-triggered: the edge is remembered until the
  # CPU takes it at an instruction boundary, ahead of a maskable interrupt.
  property? nmi_pending : Bool = false

  # True at the boundary right after DI or EI. "Directly after an EI or DI instruction,
  # interrupts aren't accepted" (The Undocumented Z80 Documented, section 5.5): an NMI waits for
  # the next boundary too. MAME and Fuse accept an NMI there; this core follows the document.
  getter? after_ei_di : Bool = false
  @ei_di_done : Bool = false

  # Pre-instruction callback fired at the top of `step`, before any tick. Used by the Spectrum layer
  # to install a `LD-BYTES` tape trap that short-circuits ROM loading by reading the next standard
  # block out of `Spectrum::Tape::Cassette` and `RET`ing to the caller. The hook may mutate any CPU state (PC,
  # SP, registers, flags); execution then resumes from whatever PC the hook left behind.
  property instruction_hook : Proc(Nil)? = nil

  def initialize(@memory : MemoryBus, @io : IOBus)
  end

  # --- Register pair accessors ---

  def af : UInt16
    (@a.to_u16 << 8) | @f.to_u16
  end

  def af=(value : UInt16)
    @a = (value >> 8).to_u8
    @f = (value & 0xFF).to_u8
  end

  def bc : UInt16
    (@b.to_u16 << 8) | @c.to_u16
  end

  def bc=(value : UInt16)
    @b = (value >> 8).to_u8
    @c = (value & 0xFF).to_u8
  end

  def de : UInt16
    (@d.to_u16 << 8) | @e.to_u16
  end

  def de=(value : UInt16)
    @d = (value >> 8).to_u8
    @e = (value & 0xFF).to_u8
  end

  def hl : UInt16
    (@h.to_u16 << 8) | @l.to_u16
  end

  def hl=(value : UInt16)
    @h = (value >> 8).to_u8
    @l = (value & 0xFF).to_u8
  end

  def af_shadow : UInt16
    (@a_shadow.to_u16 << 8) | @f_shadow.to_u16
  end

  def af_shadow=(value : UInt16)
    @a_shadow = (value >> 8).to_u8
    @f_shadow = (value & 0xFF).to_u8
  end

  # --- Register index helpers (register only, no memory access) ---

  def read_reg(index : UInt8) : UInt8
    case index
    when 0 then @b
    when 1 then @c
    when 2 then @d
    when 3 then @e
    when 4 then @h
    when 5 then @l
    when 7 then @a
    else        0_u8
    end
  end

  def write_reg(index : UInt8, value : UInt8) : Nil
    case index
    when 0 then @b = value
    when 1 then @c = value
    when 2 then @d = value
    when 3 then @e = value
    when 4 then @h = value
    when 5 then @l = value
    when 7 then @a = value
    end
  end

  # Register pair read/write: 0=BC, 1=DE, 2=HL, 3=SP
  def read_rp(index : UInt8) : UInt16
    case index
    when 0 then bc
    when 1 then de
    when 2 then hl
    when 3 then @sp
    else        0_u16
    end
  end

  def write_rp(index : UInt8, value : UInt16) : Nil
    case index
    when 0 then self.bc = value
    when 1 then self.de = value
    when 2 then self.hl = value
    when 3 then @sp = value
    end
  end

  # Register pair for PUSH/POP: 0=BC, 1=DE, 2=HL, 3=AF
  def read_rp_af(index : UInt8) : UInt16
    case index
    when 0 then bc
    when 1 then de
    when 2 then hl
    when 3 then af
    else        0_u16
    end
  end

  def write_rp_af(index : UInt8, value : UInt16) : Nil
    case index
    when 0 then self.bc = value
    when 1 then self.de = value
    when 2 then self.hl = value
    when 3 then self.af = value
    end
  end

  # --- Flag helpers ---

  def flag?(mask : UInt8) : Bool
    (@f & mask) != 0
  end

  # IR register pair (I high, R low) - placed on address bus during refresh.
  @[AlwaysInline]
  private def ir : UInt16
    (@i.to_u16 << 8) | @r.to_u16
  end

  # --- Core: tick ---

  # Advances the CPU by exactly 1 T-state. tstates is incremented AFTER M-cycle processing so that
  # contention checks see the correct frame position (start of the T-state).
  def tick : Nil
    @mcycle_t += 1

    case @mcycle
    when .m1_fetch?  then tick_m1
    when .mem_read?  then tick_mem_read
    when .mem_write? then tick_mem_write
    when .io_read?   then tick_io_read
    when .io_write?  then tick_io_write
    when .internal?  then tick_internal
    end

    @tstates += 1
  end

  # Convenience: run ticks until the current instruction completes.
  # Returns the number of T-states consumed.
  def step : Int32
    if hook = @instruction_hook
      hook.call
    end
    before = @tstates
    tick # at least one tick
    # Continue until we're back at M1 T-state 0 (ready for next instruction)
    until @mcycle.m1_fetch? && @mcycle_t == 0 && @prefix == 0
      tick
    end
    # Instruction boundary - sample /INT and accept if asserted.
    sample_int
    (@tstates - before).to_i32
  end

  # True between instructions: the next tick starts an opcode fetch. A driver that calls `tick`
  # itself (several CPUs advanced one T-state at a time) uses this to find the boundaries `step`
  # stops at.
  def instruction_boundary? : Bool
    @mcycle.m1_fetch? && @mcycle_t == 0 && @prefix == 0
  end

  # What `step` does at the end of an instruction: sample /INT. For drivers that call `tick`
  # themselves; call it once each time `instruction_boundary?` turns true.
  def end_instruction : Nil
    sample_int
  end

  # Sample the /INT line at an instruction boundary. If the pulse has expired, clear it silently.
  # Otherwise, if iff1 is set and EI's one-instruction suppression isn't active, accept the
  # interrupt (synchronously via `interrupt`). Called from `step`.
  private def sample_int : Nil
    if @nmi_pending && !@after_ei_di
      @nmi_pending = false
      nmi
      return
    end
    return unless @int_active
    if @tstates >= @int_expire_t
      @int_active = false
    elsif @iff1 && !@ei_pending && !@int_blocked
      @int_active = false
      interrupt
    end
  end

  # Convenience: run tick() n times.
  def run_tstates(n : Int64) : Nil
    n.times { tick }
  end

  def reset : Nil
    @a = 0xFF_u8
    @f = 0xFF_u8
    @b = @c = @d = @e = @h = @l = 0x00_u8
    @a_shadow = 0xFF_u8
    @f_shadow = 0xFF_u8
    @b_shadow = @c_shadow = @d_shadow = @e_shadow = @h_shadow = @l_shadow = 0x00_u8
    @sp = 0xFFFF_u16
    @pc = 0x0000_u16
    @ix = @iy = 0x0000_u16
    @i = @r = 0x00_u8
    @tstates = 0_i64
    @m1_fetches = 0_u64
    @halted = false
    @iff1 = @iff2 = false
    @im = 0_u8
    @q = @last_q = 0_u8
    @wz = 0_u16
    @mcycle = MCycle::M1Fetch
    @mcycle_t = 0
    @prefix = 0_u8
    @step = 0
    @ei_pending = false
    @int_active = false
    @int_expire_t = 0_i64
    @int_blocked = false
    @nmi_pending = false
    @after_ei_di = @ei_di_done = false
  end

  # The /RESET signal on a running machine: what Fuse's `z80_reset` does on a soft reset
  # (fuse-1.7.0/z80/z80.c). AF, AF' and SP become 0xFFFF; I, R and PC 0; IFF1, IFF2 and IM 0; HALT
  # ends. BC, DE, HL, their shadows, IX and IY keep their values. The instruction in progress is
  # abandoned and the next tick starts an opcode fetch at 0. The T-state counter and a pending NMI
  # edge are kept.
  def soft_reset : Nil
    @a = @f = @a_shadow = @f_shadow = 0xFF_u8
    @sp = 0xFFFF_u16
    @pc = 0x0000_u16
    @i = @r = 0x00_u8
    @iff1 = @iff2 = false
    @im = 0_u8
    @halted = false
    @q = @last_q = 0_u8
    @mcycle = MCycle::M1Fetch
    @mcycle_t = 0
    @prefix = 0_u8
    @step = 0
    @ei_pending = false
    @after_ei_di = @ei_di_done = false
  end

  # Takes a non-maskable interrupt, as Fuse's `z80_nmi` does: leaves HALT, clears IFF1 (IFF2 keeps
  # the old IFF1 for RETN), increments R, spends 5 T-states, pushes PC (3 + 3), lets the memory page
  # a ROM in (`MemoryBus#on_nmi`) and jumps to 0x0066.
  # Returns the 11 T-states consumed.
  def nmi : Int32
    if @halted
      @halted = false
      @pc &+= 1
    end
    @iff1 = false
    @r = (@r &+ 1) & 0x7F | (@r & 0x80)
    @tstates += 5
    push_word(@pc)
    @memory.on_nmi
    @q = 0_u8
    @pc = 0x0066_u16
    @mcycle = MCycle::M1Fetch
    @mcycle_t = 0
    @prefix = 0_u8
    11
  end

  # --- Interrupt ---

  # Raises the maskable /INT line for `duration_t` T-states (counting
  # from the current `tstates`). The CPU samples /INT at instruction
  # boundaries inside `step`; it accepts on the first boundary where
  # `iff1` is true and EI's one-instruction suppression isn't active,
  # else lets the pulse expire silently. Call this from the host loop
  # at the T-state where the source asserts /INT (e.g. ULA's
  # frame-start interrupt for the Spectrum at frame_tstates, or for
  # Pentagon at 71616T).
  #
  # If conditions allow (iff1 set, no EI suppression), accepts the INT
  # synchronously - matching the OLD `cpu.interrupt` call site
  # semantics so per-frame timing doesn't slip by the 4T HALT sampling
  # latency.
  def assert_int(duration_t : Int32) : Nil
    @int_active = true
    @int_expire_t = @tstates + duration_t.to_i64
    sample_int
  end

  # Triggers a maskable interrupt (INT). Returns the T-states consumed, or 0 if interrupts were
  # disabled, or 0 if EI's one-instruction suppression is still in effect. The interrupt is
  # processed by running tick() internally.
  def interrupt(data_bus : UInt8 = 0xFF_u8) : Int32
    return 0 unless @iff1
    # EI just executed; INT acceptance is suppressed until the NEXT instruction completes. Don't
    # clear @ei_pending here - the following instruction's finish_instruction will clear it.
    return 0 if @ei_pending

    if @halted
      @halted = false
      @pc &+= 1
    end

    @iff1 = false
    @iff2 = false

    # The interrupt-acknowledge cycle is an M1 (with 2 extra wait states), so R increments once just
    # like any other M1 fetch. The high bit is preserved per the Z80 spec; only the low 7 bits wrap.
    @r = (@r &+ 1) & 0x7F | (@r & 0x80)

    case @im
    when 0_u8
      # IM 0: data bus byte treated as RST instruction. 13 T-states.
      @tstates += 7
      push_word(@pc)
      @pc = (data_bus & 0x38).to_u16
      # Reset state machine for next instruction
      @mcycle = MCycle::M1Fetch
      @mcycle_t = 0
      @prefix = 0_u8
      13
    when 1_u8
      # IM 1: unconditional call to 0x0038. 13 T-states.
      @tstates += 7
      push_word(@pc)
      @pc = 0x0038_u16
      @mcycle = MCycle::M1Fetch
      @mcycle_t = 0
      @prefix = 0_u8
      13
    when 2_u8
      # IM 2: vectored - read handler from (I*256 + data_bus). 19 T-states.
      @tstates += 7
      push_word(@pc)
      vector_addr = (@i.to_u16 << 8) | data_bus.to_u16
      lo = @memory.read(vector_addr).to_u16
      @tstates += 3
      hi = @memory.read(vector_addr &+ 1).to_u16
      @tstates += 3
      @pc = (hi << 8) | lo
      @mcycle = MCycle::M1Fetch
      @mcycle_t = 0
      @prefix = 0_u8
      19
    else
      0
    end
  end

  # --- M-cycle processors ---

  private def tick_m1 : Nil
    case @mcycle_t
    when 1
      # T1: PC on address bus, MREQ active
      @bus_addr = @pc
      @memory.contend(@pc)
    when 2
      # T2: Read opcode, increment PC. The on_m1_fetch hook gives memory systems with address-driven
      # ROM paging (Pentagon's TR-DOS trap) a chance to swap the ROM before this read sees it.
      @memory.on_m1_fetch(@pc)
      @bus_data = @memory.read(@pc)
      @pc &+= 1
    when 3
      # T3: Refresh - IR on address bus, R incremented
      @r = (@r &+ 1) & 0x7F | (@r & 0x80)
      @m1_fetches &+= 1
      @bus_addr = ir
      @memory.contend(ir)
    when 4
      # T4: Decode complete
      if @halted
        # HALT re-fetches NOP each cycle. T2 advanced PC; roll it back so PC stays pinned at the
        # HALT address. Without this, PC walks forward through memory while halted and the interrupt
        # return ends up at a garbage address.
        @pc &-= 1
        @mcycle_t = 0
        return
      end

      @opcode = @bus_data

      # Q register tracking for SCF/CCF undocumented behavior
      @last_q = @q
      @q = 0_u8
      @just_decoded = true

      @step = 0
      dispatch
    end
  end

  private def tick_mem_read : Nil
    case @mcycle_t
    when 1
      # T1: Address on bus
      @memory.contend(@bus_addr)
    when 2
      # T2: Data read
      @latch = @memory.read(@bus_addr)
    when 3
      # T3: Data latched, M-cycle complete
      @step += 1
      dispatch
    end
  end

  private def tick_mem_write : Nil
    case @mcycle_t
    when 1
      # T1: Address on bus
      @memory.contend(@bus_addr)
    when 2
      # T2: Data on bus
      nil
    when 3
      # T3: Write complete
      @memory.write(@bus_addr, @bus_data)
      @step += 1
      dispatch
    end
  end

  private def tick_io_read : Nil
    case @mcycle_t
    when 1
      # T1: Port address on bus
      @memory.io_contend(@bus_addr)
    when 2
      # T2: IORQ active
      nil
    when 3
      # T3: Data read
      @latch = @io.read(@bus_addr)
    when 4
      # T4: Complete
      @step += 1
      dispatch
    end
  end

  private def tick_io_write : Nil
    case @mcycle_t
    when 1
      # T1: Port address on bus
      @memory.io_contend(@bus_addr)
    when 2
      # T2: IORQ active
      nil
    when 3
      # T3: Data written
      @io.write(@bus_addr, @bus_data)
    when 4
      # T4: Complete
      @step += 1
      dispatch
    end
  end

  private def tick_internal : Nil
    # 1T of internal processing, no bus activity.
    # Bus address may hold IR, HL, SP etc. for contention purposes.
    @memory.contend(@bus_addr)
    @step += 1
    dispatch
  end

  # --- M-cycle setup helpers ---

  # Start a memory read M-cycle at the given address.
  private def start_mem_read(addr : UInt16) : Nil
    @mcycle = MCycle::MemRead
    @mcycle_t = 0
    @bus_addr = addr
  end

  # Start a memory read from PC (operand fetch), incrementing PC.
  private def fetch_operand : Nil
    start_mem_read(@pc)
    @pc &+= 1
  end

  # Start a memory write M-cycle.
  private def start_mem_write(addr : UInt16, data : UInt8) : Nil
    @mcycle = MCycle::MemWrite
    @mcycle_t = 0
    @bus_addr = addr
    @bus_data = data
  end

  # Start an I/O read M-cycle.
  private def start_io_read(port : UInt16) : Nil
    @mcycle = MCycle::IORead
    @mcycle_t = 0
    @bus_addr = port
  end

  # Start an I/O write M-cycle.
  private def start_io_write(port : UInt16, data : UInt8) : Nil
    @mcycle = MCycle::IOWrite
    @mcycle_t = 0
    @bus_addr = port
    @bus_data = data
  end

  # Start an internal processing T-state.
  # addr: address held on bus during this T-state (for contention).
  private def start_internal(addr : UInt16) : Nil
    @mcycle = MCycle::Internal
    @mcycle_t = 0
    @bus_addr = addr
  end

  # Finish the current instruction and start the next M1 fetch.
  private def finish_instruction : Nil
    # Track flag modifications for Q register
    if @just_decoded
      @q = @f if @f != @last_q # simplified: if F changed, record it
      @just_decoded = false
    end

    # EI's one-instruction INT suppression expires after the NEXT non-EI instruction completes.
    # (Back-to-back EIs each re-arm it, so the suppression extends until the first non-EI follows.)
    @ei_pending = false if @ei_pending && @opcode != 0xFB
    @after_ei_di = @ei_di_done
    @ei_di_done = false

    @mcycle = MCycle::M1Fetch
    @mcycle_t = 0
    @prefix = 0_u8
  end

  # Synchronous push (used by interrupt handler only - not tick-based).
  private def push_word(value : UInt16) : Nil
    @sp &-= 1
    @memory.write(@sp, (value >> 8).to_u8)
    @tstates += 3
    @sp &-= 1
    @memory.write(@sp, (value & 0xFF).to_u8)
    @tstates += 3
  end

  # --- Instruction dispatch ---

  private def dispatch : Nil
    if @prefix == 0
      dispatch_unprefixed
    elsif @prefix == 0xCB
      dispatch_cb
    elsif @prefix == 0xDD
      dispatch_dd
    elsif @prefix == 0xED
      dispatch_ed
    elsif @prefix == 0xFD
      dispatch_fd
    end
  end

  # --- Unprefixed opcode dispatch ---Each opcode handler uses @step to track progress through
  # M-cycles. Step 0: just after M1 decode. Steps increment after each M-cycle.

  private def dispatch_unprefixed : Nil # ameba:disable Metrics/CyclomaticComplexity
    case @opcode
    # ---- NOP (0x00) - 4T ----
    when 0x00
      finish_instruction
      # ---- HALT (0x76) - 4T ----
    when 0x76
      @halted = true
      @pc &-= 1
      finish_instruction

      # ---- LD r, r' (0x40-0x7F except 0x76) ----Register-to-register: 4T. Involving (HL): 7T.
    when 0x40..0x75, 0x77..0x7F
      dst = (@opcode >> 3) & 0x07
      src = @opcode & 0x07
      if src == 6 # LD r, (HL)
        case @step
        when 0 then start_mem_read(hl)
        else
          write_reg(dst, @latch)
          finish_instruction
        end
      elsif dst == 6 # LD (HL), r
        case @step
        when 0 then start_mem_write(hl, read_reg(src))
        else        finish_instruction
        end
      else # LD r, r'
        write_reg(dst, read_reg(src))
        finish_instruction
      end

      # ---- LD r, n (0x06,0x0E,0x16,0x1E,0x26,0x2E,0x3E) - 7T -------- LD (HL), n (0x36) - 10T ----
    when 0x06, 0x0E, 0x16, 0x1E, 0x26, 0x2E, 0x36, 0x3E
      dst = (@opcode >> 3) & 0x07
      if dst == 6 # LD (HL), n
        case @step
        when 0 then fetch_operand
        when 1 then start_mem_write(hl, @latch)
        else        finish_instruction
        end
      else # LD r, n
        case @step
        when 0 then fetch_operand
        else
          write_reg(dst, @latch)
          finish_instruction
        end
      end

      # ---- LD rr, nn (0x01,0x11,0x21,0x31) - 10T ----
    when 0x01, 0x11, 0x21, 0x31
      rp = (@opcode >> 4) & 0x03
      case @step
      when 0 then fetch_operand # low byte
      when 1
        @latch_hi = @latch
        fetch_operand # high byte
      else
        write_rp(rp, (@latch.to_u16 << 8) | @latch_hi.to_u16)
        finish_instruction
      end

      # ---- LD (BC), A (0x02) - 7T ----
    when 0x02
      case @step
      when 0
        @wz = (@a.to_u16 << 8) | ((bc &+ 1) & 0xFF)
        start_mem_write(bc, @a)
      else finish_instruction
      end
      # ---- LD A, (BC) (0x0A) - 7T ----
    when 0x0A
      case @step
      when 0
        @wz = bc &+ 1
        start_mem_read(bc)
      else
        @a = @latch
        finish_instruction
      end
      # ---- LD (DE), A (0x12) - 7T ----
    when 0x12
      case @step
      when 0
        @wz = (@a.to_u16 << 8) | ((de &+ 1) & 0xFF)
        start_mem_write(de, @a)
      else finish_instruction
      end
      # ---- LD A, (DE) (0x1A) - 7T ----
    when 0x1A
      case @step
      when 0
        @wz = de &+ 1
        start_mem_read(de)
      else
        @a = @latch
        finish_instruction
      end
      # ---- LD (nn), HL (0x22) - 16T ----
    when 0x22
      case @step
      when 0 then fetch_operand # low byte of address
      when 1
        @addr_latch = @latch.to_u16
        fetch_operand # high byte of address
      when 2
        @addr_latch |= @latch.to_u16 << 8
        @wz = @addr_latch &+ 1
        start_mem_write(@addr_latch, @l)
      when 3 then start_mem_write(@addr_latch &+ 1, @h)
      else        finish_instruction
      end
      # ---- LD HL, (nn) (0x2A) - 16T ----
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
        @l = @latch
        start_mem_read(@addr_latch &+ 1)
      else
        @h = @latch
        finish_instruction
      end
      # ---- LD (nn), A (0x32) - 13T ----
    when 0x32
      case @step
      when 0 then fetch_operand
      when 1
        @addr_latch = @latch.to_u16
        fetch_operand
      when 2
        @addr_latch |= @latch.to_u16 << 8
        @wz = (@a.to_u16 << 8) | ((@addr_latch &+ 1) & 0xFF)
        start_mem_write(@addr_latch, @a)
      else finish_instruction
      end
      # ---- LD A, (nn) (0x3A) - 13T ----
    when 0x3A
      case @step
      when 0 then fetch_operand
      when 1
        @addr_latch = @latch.to_u16
        fetch_operand
      when 2
        @addr_latch |= @latch.to_u16 << 8
        @wz = @addr_latch &+ 1
        start_mem_read(@addr_latch)
      else
        @a = @latch
        finish_instruction
      end
      # ---- LD SP, HL (0xF9) - 6T ----
    when 0xF9
      case @step
      when 0 then start_internal(ir)
      when 1 then start_internal(ir)
      else
        @sp = hl
        finish_instruction
      end
      # ---- INC rr (0x03,0x13,0x23,0x33) - 6T ----
    when 0x03, 0x13, 0x23, 0x33
      rp = (@opcode >> 4) & 0x03
      case @step
      when 0 then start_internal(ir)
      when 1 then start_internal(ir)
      else
        write_rp(rp, read_rp(rp) &+ 1)
        finish_instruction
      end

      # ---- DEC rr (0x0B,0x1B,0x2B,0x3B) - 6T ----
    when 0x0B, 0x1B, 0x2B, 0x3B
      rp = (@opcode >> 4) & 0x03
      case @step
      when 0 then start_internal(ir)
      when 1 then start_internal(ir)
      else
        write_rp(rp, read_rp(rp) &- 1)
        finish_instruction
      end

      # ---- INC r / INC (HL) ----
      # Register: 4T. (HL): 11T (read + internal + write).
    when 0x04, 0x0C, 0x14, 0x1C, 0x24, 0x2C, 0x34, 0x3C
      r = (@opcode >> 3) & 0x07
      if r == 6 # INC (HL)
        case @step
        when 0 then start_mem_read(hl)
        when 1 then start_internal(hl) # 1T internal between read and write
        when 2 then start_mem_write(hl, inc8(@latch))
        else        finish_instruction
        end
      else
        write_reg(r, inc8(read_reg(r)))
        finish_instruction
      end

      # ---- DEC r / DEC (HL) ----
    when 0x05, 0x0D, 0x15, 0x1D, 0x25, 0x2D, 0x35, 0x3D
      r = (@opcode >> 3) & 0x07
      if r == 6 # DEC (HL)
        case @step
        when 0 then start_mem_read(hl)
        when 1 then start_internal(hl)
        when 2 then start_mem_write(hl, dec8(@latch))
        else        finish_instruction
        end
      else
        write_reg(r, dec8(read_reg(r)))
        finish_instruction
      end

      # ---- ALU A, r (0x80-0xBF) ----
    when 0x80..0xBF
      op = (@opcode >> 3) & 0x07
      src = @opcode & 0x07
      if src == 6 # ALU A, (HL)
        case @step
        when 0 then start_mem_read(hl)
        else
          alu(op, @latch)
          finish_instruction
        end
      else
        alu(op, read_reg(src))
        finish_instruction
      end

      # ---- ALU A, n (0xC6,0xCE,0xD6,0xDE,0xE6,0xEE,0xF6,0xFE) ----
    when 0xC6, 0xCE, 0xD6, 0xDE, 0xE6, 0xEE, 0xF6, 0xFE
      op = (@opcode >> 3) & 0x07
      case @step
      when 0 then fetch_operand
      else
        alu(op, @latch)
        finish_instruction
      end

      # ---- ADD HL, rr (0x09,0x19,0x29,0x39) - 11T ----
    when 0x09, 0x19, 0x29, 0x39
      rp = (@opcode >> 4) & 0x03
      if @step < 7
        start_internal(ir)
      else
        @wz = hl &+ 1
        hl_val = hl.to_u32
        rp_val = read_rp(rp).to_u32
        result = hl_val &+ rp_val
        self.hl = (result & 0xFFFF).to_u16
        hi = ((result >> 8) & 0xFF_u32).to_u8
        @f = (@f & (Flags::S | Flags::Z | Flags::PV)) |
             (hi & (Flags::Y | Flags::X)) |
             (((hl_val ^ rp_val ^ result) & 0x1000_u32) != 0 ? Flags::H : 0_u8) |
             (result > 0xFFFF_u32 ? Flags::C : 0_u8)
        finish_instruction
      end

      # ---- RLCA (0x07) - 4T ----
    when 0x07
      carry = (@a >> 7) & 0x01
      @a = (@a << 1) | carry
      @f = (@f & (Flags::S | Flags::Z | Flags::PV)) |
           (@a & (Flags::Y | Flags::X)) |
           (carry != 0 ? Flags::C : 0_u8)
      finish_instruction

      # ---- RRCA (0x0F) - 4T ----
    when 0x0F
      carry = @a & 0x01
      @a = (@a >> 1) | (carry << 7)
      @f = (@f & (Flags::S | Flags::Z | Flags::PV)) |
           (@a & (Flags::Y | Flags::X)) |
           (carry != 0 ? Flags::C : 0_u8)
      finish_instruction

      # ---- RLA (0x17) - 4T ----
    when 0x17
      old_carry = flag?(Flags::C) ? 1_u8 : 0_u8
      new_carry = (@a >> 7) & 0x01
      @a = (@a << 1) | old_carry
      @f = (@f & (Flags::S | Flags::Z | Flags::PV)) |
           (@a & (Flags::Y | Flags::X)) |
           (new_carry != 0 ? Flags::C : 0_u8)
      finish_instruction

      # ---- RRA (0x1F) - 4T ----
    when 0x1F
      old_carry = flag?(Flags::C) ? 0x80_u8 : 0_u8
      new_carry = @a & 0x01
      @a = (@a >> 1) | old_carry
      @f = (@f & (Flags::S | Flags::Z | Flags::PV)) |
           (@a & (Flags::Y | Flags::X)) |
           (new_carry != 0 ? Flags::C : 0_u8)
      finish_instruction

      # ---- EX AF, AF' (0x08) - 4T ----
    when 0x08
      @a, @a_shadow = @a_shadow, @a
      @f, @f_shadow = @f_shadow, @f
      finish_instruction

      # ---- EXX (0xD9) - 4T ----
    when 0xD9
      @b, @b_shadow = @b_shadow, @b
      @c, @c_shadow = @c_shadow, @c
      @d, @d_shadow = @d_shadow, @d
      @e, @e_shadow = @e_shadow, @e
      @h, @h_shadow = @h_shadow, @h
      @l, @l_shadow = @l_shadow, @l
      finish_instruction

      # ---- EX DE, HL (0xEB) - 4T ----
    when 0xEB
      @d, @h = @h, @d
      @e, @l = @l, @e
      finish_instruction

      # ---- EX (SP), HL (0xE3) - 19T ----
    when 0xE3
      case @step
      when 0 then start_mem_read(@sp) # read low from (SP)
      when 1
        @latch_hi = @latch                      # save low byte before next read overwrites it
        start_mem_read(@sp &+ 1)                # read high from (SP+1)
      when 2 then start_internal(@sp &+ 1)      # 1T internal, @latch now has high byte
      when 3 then start_mem_write(@sp &+ 1, @h) # write H to (SP+1)
      when 4 then start_mem_write(@sp, @l)      # write L to (SP)
      when 5 then start_internal(@sp)           # 2T internal (1 of 2)
      when 6 then start_internal(@sp)           # 2T internal (2 of 2)
      else
        @l = @latch_hi # low byte saved at step 1
        @h = @latch    # high byte from step 1's read
        @wz = hl       # WZ = HL post-exchange
        finish_instruction
      end
      # ---- JP nn (0xC3) - 10T ----
    when 0xC3
      case @step
      when 0 then fetch_operand
      when 1
        @addr_latch = @latch.to_u16
        fetch_operand
      else
        @pc = (@latch.to_u16 << 8) | @addr_latch
        @wz = @pc
        finish_instruction
      end
      # ---- JP cc, nn (0xC2,0xCA,0xD2,0xDA,0xE2,0xEA,0xF2,0xFA) - 10T ----
    when 0xC2, 0xCA, 0xD2, 0xDA, 0xE2, 0xEA, 0xF2, 0xFA
      case @step
      when 0 then fetch_operand
      when 1
        @addr_latch = @latch.to_u16
        fetch_operand
      else
        addr = (@latch.to_u16 << 8) | @addr_latch
        @wz = addr
        @pc = addr if condition?((@opcode >> 3) & 0x07)
        finish_instruction
      end
      # ---- JR d (0x18) - 12T ----
    when 0x18
      case @step
      when 0 then fetch_operand
      when 1..5
        start_internal(@pc &- 1) # displacement address on bus
      else
        d = @latch.unsafe_as(Int8)
        @pc = @pc &+ d.to_i16.unsafe_as(UInt16)
        @wz = @pc
        finish_instruction
      end
      # ---- JR cc, d (0x20,0x28,0x30,0x38) - 12T taken, 7T not taken ----
    when 0x20, 0x28, 0x30, 0x38
      cond = (@opcode >> 3) & 0x03
      taken = case cond
              when 0 then !flag?(Flags::Z)
              when 1 then flag?(Flags::Z)
              when 2 then !flag?(Flags::C)
              when 3 then flag?(Flags::C)
              else        false
              end
      case @step
      when 0 then fetch_operand
      else
        if taken && @step <= 5
          start_internal(@pc &- 1)
        else
          if taken
            d = @latch.unsafe_as(Int8)
            @pc = @pc &+ d.to_i16.unsafe_as(UInt16)
            @wz = @pc
          end
          finish_instruction
        end
      end

      # ---- DJNZ d (0x10) - 13T taken, 8T not taken ----
    when 0x10
      case @step
      when 0 then start_internal(ir) # 1T internal before operand read
      when 1 then fetch_operand
      when 2
        @b = @b &- 1
        if @b != 0
          start_internal(@pc &- 1) # first of 5 internal T-states
        else
          finish_instruction # not taken: 4+1+3 = 8T
        end
      when 3, 4, 5, 6 # remaining 4 of 5 internal T-states
        start_internal(@pc &- 1)
      else
        d = @latch.unsafe_as(Int8)
        @pc = @pc &+ d.to_i16.unsafe_as(UInt16)
        @wz = @pc
        finish_instruction # taken: 4+1+3+5 = 13T
      end
      # ---- JP (HL) (0xE9) - 4T ----
    when 0xE9
      @pc = hl
      finish_instruction

      # ---- CALL nn (0xCD) - 17T ----
    when 0xCD
      case @step
      when 0 then fetch_operand
      when 1
        @addr_latch = @latch.to_u16
        fetch_operand
      when 2
        @addr_latch |= @latch.to_u16 << 8
        start_internal(@pc &- 1) # 1T internal
      when 3
        @sp &-= 1
        start_mem_write(@sp, (@pc >> 8).to_u8) # push PCH
      when 4
        @sp &-= 1
        start_mem_write(@sp, (@pc & 0xFF).to_u8) # push PCL
      else
        @pc = @addr_latch
        @wz = @pc
        finish_instruction
      end
      # ---- CALL cc, nn - 17T taken, 10T not taken ----
    when 0xC4, 0xCC, 0xD4, 0xDC, 0xE4, 0xEC, 0xF4, 0xFC
      case @step
      when 0 then fetch_operand
      when 1
        @addr_latch = @latch.to_u16
        fetch_operand
      else
        if condition?((@opcode >> 3) & 0x07)
          @addr_latch |= @latch.to_u16 << 8 if @step == 2
          case @step
          when 2 then start_internal(@pc &- 1)
          when 3
            @sp &-= 1
            start_mem_write(@sp, (@pc >> 8).to_u8)
          when 4
            @sp &-= 1
            start_mem_write(@sp, (@pc & 0xFF).to_u8)
          else
            @pc = @addr_latch
            @wz = @pc
            finish_instruction
          end
        else
          @addr_latch |= @latch.to_u16 << 8
          @wz = @addr_latch # WZ updated even when not taken
          finish_instruction
        end
      end
      # ---- RET (0xC9) - 10T ----
    when 0xC9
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
        finish_instruction
      end
      # ---- RET cc - 11T taken, 5T not taken ----
    when 0xC0, 0xC8, 0xD0, 0xD8, 0xE0, 0xE8, 0xF0, 0xF8
      case @step
      when 0 then start_internal(ir) # 1T internal
      else
        if condition?((@opcode >> 3) & 0x07)
          case @step
          when 1 then start_mem_read(@sp)
          when 2
            @sp &+= 1
            @addr_latch = @latch.to_u16
            start_mem_read(@sp)
          else
            @sp &+= 1
            @pc = (@latch.to_u16 << 8) | @addr_latch
            @wz = @pc
            finish_instruction
          end
        else
          finish_instruction
        end
      end
      # ---- RST p (0xC7,0xCF,0xD7,0xDF,0xE7,0xEF,0xF7,0xFF) - 11T ----
    when 0xC7, 0xCF, 0xD7, 0xDF, 0xE7, 0xEF, 0xF7, 0xFF
      case @step
      when 0 then start_internal(ir)
      when 1
        @sp &-= 1
        start_mem_write(@sp, (@pc >> 8).to_u8)
      when 2
        @sp &-= 1
        start_mem_write(@sp, (@pc & 0xFF).to_u8)
      else
        @pc = (@opcode & 0x38).to_u16
        @wz = @pc
        finish_instruction
      end
      # ---- PUSH rr (0xC5,0xD5,0xE5,0xF5) - 11T ----
    when 0xC5, 0xD5, 0xE5, 0xF5
      rp = (@opcode >> 4) & 0x03
      case @step
      when 0 then start_internal(ir)
      when 1
        value = read_rp_af(rp)
        @sp &-= 1
        start_mem_write(@sp, (value >> 8).to_u8)
      when 2
        @sp &-= 1
        start_mem_write(@sp, (read_rp_af(rp) & 0xFF).to_u8)
      else finish_instruction
      end

      # ---- POP rr (0xC1,0xD1,0xE1,0xF1) - 10T ----
    when 0xC1, 0xD1, 0xE1, 0xF1
      rp = (@opcode >> 4) & 0x03
      case @step
      when 0 then start_mem_read(@sp)
      when 1
        @sp &+= 1
        @addr_latch = @latch.to_u16
        start_mem_read(@sp)
      else
        @sp &+= 1
        write_rp_af(rp, (@latch.to_u16 << 8) | @addr_latch)
        finish_instruction
      end

      # ---- SCF (0x37) - 4T ----
    when 0x37
      @f = (@f & (Flags::S | Flags::Z | Flags::PV)) |
           (((@last_q ^ @f) | @a) & (Flags::Y | Flags::X)) |
           Flags::C
      finish_instruction

      # ---- CCF (0x3F) - 4T ----
    when 0x3F
      old_c = flag?(Flags::C) ? Flags::H : 0_u8
      @f = (@f & (Flags::S | Flags::Z | Flags::PV)) |
           (((@last_q ^ @f) | @a) & (Flags::Y | Flags::X)) |
           old_c |
           (flag?(Flags::C) ? 0_u8 : Flags::C)
      finish_instruction

      # ---- CPL (0x2F) - 4T ----
    when 0x2F
      @a = ~@a
      @f = (@f & (Flags::S | Flags::Z | Flags::PV | Flags::C)) |
           (@a & (Flags::Y | Flags::X)) |
           Flags::H | Flags::N
      finish_instruction

      # ---- DAA (0x27) - 4T ----
    when 0x27
      lo = @a & 0x0F
      correction = 0_u8
      correction |= 0x06 if flag?(Flags::H) || lo > 9
      new_c = flag?(Flags::C) || @a > 0x99
      correction |= 0x60 if new_c
      h_flag = if flag?(Flags::N)
                 flag?(Flags::H) && lo < 6 ? Flags::H : 0_u8
               else
                 lo > 9 ? Flags::H : 0_u8
               end
      if flag?(Flags::N)
        @a = @a &- correction
      else
        @a = @a &+ correction
      end
      @f = Flags::SZ53P[@a] | (@f & Flags::N) |
           (new_c ? Flags::C : 0_u8) | h_flag
      finish_instruction

      # ---- DI (0xF3) - 4T ----
    when 0xF3
      @iff1 = false
      @iff2 = false
      @ei_di_done = true
      finish_instruction

      # ---- EI (0xFB) - 4T ----Enables maskable interrupts but suppresses INT acceptance until the
      # NEXT instruction completes - see `@ei_pending`.
    when 0xFB
      @iff1 = true
      @iff2 = true
      @ei_pending = true
      @ei_di_done = true
      finish_instruction

      # ---- OUT (n), A (0xD3) - 11T ----
    when 0xD3
      case @step
      when 0 then fetch_operand
      when 1
        port = (@a.to_u16 << 8) | @latch.to_u16
        @wz = (@a.to_u16 << 8) | ((@latch &+ 1) & 0xFF).to_u16
        start_io_write(port, @a)
      else finish_instruction
      end
      # ---- IN A, (n) (0xDB) - 11T ----
    when 0xDB
      case @step
      when 0 then fetch_operand
      when 1
        port = (@a.to_u16 << 8) | @latch.to_u16
        @wz = port &+ 1
        start_io_read(port)
      else
        @a = @latch
        finish_instruction
      end
      # ---- Prefix opcodes ----
    when 0xCB
      @prefix = 0xCB_u8
      # Next M1 fetch will read the CB sub-opcode
      @mcycle = MCycle::M1Fetch
      @mcycle_t = 0
    when 0xDD
      @prefix = 0xDD_u8
      @mcycle = MCycle::M1Fetch
      @mcycle_t = 0
    when 0xED
      @prefix = 0xED_u8
      @mcycle = MCycle::M1Fetch
      @mcycle_t = 0
    when 0xFD
      @prefix = 0xFD_u8
      @mcycle = MCycle::M1Fetch
      @mcycle_t = 0

      # ---- Undefined opcodes behave as NOP ----
    else
      finish_instruction
    end
  end
end
