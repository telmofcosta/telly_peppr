# Debugger facade - breakpoints, run-control, trace, state diff.
#
# Owned by `Api::TellyPeppr`. Single object, drives both ImGui panels and
# the (future) MCP server. All hot-path access goes through Procs installed
# on the memory and IO bus, so when the debugger is idle (no breaks set)
# the cost is one nil-check per memory/IO access.
#
#   dbg = emu.debugger
#   dbg.add_pc_break(0x056C)
#   stop = dbg.run_until_break(emu, max_tstates: 5_000_000_i64)
#   stop.reason   # => :pc_break
#   stop.pc       # => 0x056C

class Api::Debugger
  enum StopReason
    PCBreak
    MemRead
    MemWrite
    IORead
    IOWrite
    MaxTStates
    Manual
    Halt
  end

  record StopInfo,
    reason : StopReason,
    pc : UInt16,
    addr : UInt16? = nil,
    value : UInt8? = nil

  record TraceEntry,
    tstates : Int64,
    pc : UInt16,
    opcode : UInt8

  # ---- Breakpoint records ----

  class PCBreak
    property id : Int32
    property addr : UInt16
    property? enabled : Bool = true
    property hits : Int64 = 0_i64

    def initialize(@id, @addr)
    end
  end

  enum WatchKind
    Read
    Write
    ReadWrite
  end

  class MemWatch
    property id : Int32
    property addr_lo : UInt16
    property addr_hi : UInt16
    property kind : WatchKind
    property? enabled : Bool = true
    property hits : Int64 = 0_i64

    def initialize(@id, @addr_lo, @addr_hi, @kind)
    end

    def matches?(addr : UInt16) : Bool
      addr >= @addr_lo && addr <= @addr_hi
    end
  end

  class IOBreak
    property id : Int32
    property port_match : UInt16
    property port_mask : UInt16
    property kind : WatchKind
    property? enabled : Bool = true
    property hits : Int64 = 0_i64

    def initialize(@id, @port_match, @port_mask, @kind)
    end

    def matches?(port : UInt16) : Bool
      (port & @port_mask) == (@port_match & @port_mask)
    end
  end

  getter pc_breaks : Array(PCBreak) = [] of PCBreak
  getter mem_watches : Array(MemWatch) = [] of MemWatch
  getter io_breaks : Array(IOBreak) = [] of IOBreak

  # ---- Trace ring ----

  property? trace_enabled : Bool = false
  getter trace : Deque(TraceEntry) = Deque(TraceEntry).new
  property trace_capacity : Int32 = 1024

  # ---- Pending stop signal (set by hooks during a run) ----

  @pending : StopInfo? = nil

  @next_id : Int32 = 1

  # ---- Breakpoint management ----

  def add_pc_break(addr : UInt16) : Int32
    bp = PCBreak.new(@next_id, addr)
    @next_id += 1
    @pc_breaks << bp
    bp.id
  end

  def add_mem_watch(addr : UInt16, kind : WatchKind = WatchKind::ReadWrite) : Int32
    add_mem_watch(addr, addr, kind)
  end

  def add_mem_watch(addr_lo : UInt16, addr_hi : UInt16, kind : WatchKind) : Int32
    w = MemWatch.new(@next_id, addr_lo, addr_hi, kind)
    @next_id += 1
    @mem_watches << w
    w.id
  end

  def add_io_break(port_match : UInt16, port_mask : UInt16 = 0xFFFF_u16,
                   kind : WatchKind = WatchKind::ReadWrite) : Int32
    b = IOBreak.new(@next_id, port_match, port_mask, kind)
    @next_id += 1
    @io_breaks << b
    b.id
  end

  def remove(id : Int32) : Bool
    before = @pc_breaks.size + @mem_watches.size + @io_breaks.size
    @pc_breaks.reject! { |breakpoint| breakpoint.id == id }
    @mem_watches.reject! { |watch| watch.id == id }
    @io_breaks.reject! { |breakpoint| breakpoint.id == id }
    after = @pc_breaks.size + @mem_watches.size + @io_breaks.size
    after < before
  end

  def clear_all : Nil
    @pc_breaks.clear
    @mem_watches.clear
    @io_breaks.clear
    @pending = nil
  end

  # ---- Hot-path hooks (installed on memory/IO bus by Api::TellyPeppr) ----

  def on_mem_read(addr : UInt16) : Nil
    return if @mem_watches.empty?
    @mem_watches.each do |watch|
      next unless watch.enabled?
      next if watch.kind == WatchKind::Write
      if watch.matches?(addr)
        watch.hits += 1
        @pending ||= StopInfo.new(StopReason::MemRead, addr, addr)
      end
    end
  end

  def on_mem_write(addr : UInt16, value : UInt8) : Nil
    return if @mem_watches.empty?
    @mem_watches.each do |watch|
      next unless watch.enabled?
      next if watch.kind == WatchKind::Read
      if watch.matches?(addr)
        watch.hits += 1
        @pending ||= StopInfo.new(StopReason::MemWrite, addr, addr, value)
      end
    end
  end

  def on_io_read(port : UInt16) : Nil
    return if @io_breaks.empty?
    @io_breaks.each do |breakpoint|
      next unless breakpoint.enabled?
      next if breakpoint.kind == WatchKind::Write
      if breakpoint.matches?(port)
        breakpoint.hits += 1
        @pending ||= StopInfo.new(StopReason::IORead, port, port)
      end
    end
  end

  def on_io_write(port : UInt16, value : UInt8) : Nil
    return if @io_breaks.empty?
    @io_breaks.each do |breakpoint|
      next unless breakpoint.enabled?
      next if breakpoint.kind == WatchKind::Read
      if breakpoint.matches?(port)
        breakpoint.hits += 1
        @pending ||= StopInfo.new(StopReason::IOWrite, port, port, value)
      end
    end
  end

  # ---- Run control ----

  # Runs until any break hits, *max_tstates* T-states elapse, or the CPU
  # halts (when *stop_on_halt* is true). Returns the stop reason.
  def run_until_break(emu : Api::TellyPeppr,
                      max_tstates : Int64 = 1_000_000_i64,
                      stop_on_halt : Bool = false) : StopInfo
    @pending = nil
    start_t = emu.tstates

    loop do
      pc = emu.cpu.pc

      # PC breakpoint check (instruction boundary).
      if bp = pc_break_at?(pc)
        bp.hits += 1
        return StopInfo.new(StopReason::PCBreak, pc)
      end

      # Tape EAR feed must continue advancing the frame; we still call run_frame
      # implicitly via the caller. Here we just step instructions.
      opcode = emu.cpu.memory.read(pc)
      emu.cpu.step
      record_trace(start_t + (emu.tstates - start_t), pc, opcode) if @trace_enabled

      # A hook may have set @pending during the instruction.
      if p = @pending
        @pending = nil
        return p
      end

      if stop_on_halt && emu.cpu.halted?
        return StopInfo.new(StopReason::Halt, emu.cpu.pc)
      end

      if emu.tstates - start_t >= max_tstates
        return StopInfo.new(StopReason::MaxTStates, emu.cpu.pc)
      end
    end
  end

  # Runs one instruction, recording trace if enabled. Returns the StopInfo
  # describing the instruction that just ran.
  def step_instruction(emu : Api::TellyPeppr) : StopInfo
    @pending = nil
    pc = emu.cpu.pc
    opcode = emu.cpu.memory.read(pc)
    emu.cpu.step
    record_trace(emu.tstates, pc, opcode) if @trace_enabled
    if p = @pending
      @pending = nil
      return p
    end
    StopInfo.new(StopReason::Manual, emu.cpu.pc)
  end

  # Step over: if the current instruction is a CALL, set a temporary PC break at the return address
  # (PC + instruction length) and run until it hits. Otherwise behaves as a single-step.
  def step_over(emu : Api::TellyPeppr, max_tstates : Int64 = 5_000_000_i64) : StopInfo
    pc = emu.cpu.pc
    decoded = Z80::Disasm.at(emu.cpu.memory, pc)
    op = decoded.bytes[0]

    # Treat all CALL forms (0xCD, 0xC4..0xFC step 8) and DJNZ as "step over"
    # candidates - they push a return address.
    is_call = op == 0xCD ||
              {0xC4_u8, 0xCC_u8, 0xD4_u8, 0xDC_u8, 0xE4_u8, 0xEC_u8, 0xF4_u8, 0xFC_u8}.includes?(op) ||
              op == 0x10 ||                                                                             # DJNZ
              {0xC7_u8, 0xCF_u8, 0xD7_u8, 0xDF_u8, 0xE7_u8, 0xEF_u8, 0xF7_u8, 0xFF_u8}.includes?(op) || # RST
    # ED B0/B8/B1/B9/B2/BA/B3/BB - block ops that loop on themselves
              (op == 0xED && (decoded.bytes[1]? || 0_u8) >= 0xB0_u8 && (decoded.bytes[1]? || 0_u8) <= 0xBB_u8)

    if is_call
      ret_addr = (pc &+ decoded.length).to_u16
      tmp_id = add_pc_break(ret_addr)
      info = run_until_break(emu, max_tstates)
      remove(tmp_id)
      info
    else
      step_instruction(emu)
    end
  end

  # Step out: read the return address from the top of stack, set a temporary
  # PC break there, and run until it hits.
  def step_out(emu : Api::TellyPeppr, max_tstates : Int64 = 5_000_000_i64) : StopInfo
    sp = emu.cpu.sp
    lo = emu.cpu.memory.read(sp).to_u16
    hi = emu.cpu.memory.read((sp &+ 1).to_u16).to_u16
    ret_addr = ((hi << 8) | lo).to_u16
    tmp_id = add_pc_break(ret_addr)
    info = run_until_break(emu, max_tstates)
    remove(tmp_id)
    info
  end

  def request_stop : Nil
    @pending = StopInfo.new(StopReason::Manual, 0_u16)
  end

  # ---- Trace ----

  private def record_trace(tstates : Int64, pc : UInt16, opcode : UInt8) : Nil
    @trace.shift if @trace.size >= @trace_capacity
    @trace.push(TraceEntry.new(tstates, pc, opcode))
  end

  def clear_trace : Nil
    @trace.clear
  end

  def recent_trace(n : Int32) : Array(TraceEntry)
    return @trace.to_a if n >= @trace.size
    @trace.to_a[@trace.size - n, n]
  end

  # ---- Lookup helpers ----

  def pc_break_at?(addr : UInt16) : PCBreak?
    @pc_breaks.find { |breakpoint| breakpoint.enabled? && breakpoint.addr == addr }
  end

  # Returns true when at least one breakpoint of any kind is active. The
  # ImGui panels can use this to render a "armed" indicator.
  def armed? : Bool
    @pc_breaks.any?(&.enabled?) || @mem_watches.any?(&.enabled?) || @io_breaks.any?(&.enabled?)
  end
end
