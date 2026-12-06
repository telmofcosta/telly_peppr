# Programmatic API for the ZX Spectrum emulator.
#
# Wraps machine creation, tick control, file loading, and framebuffer access
# into a clean interface. No GUI dependency - usable from headless mode,
# tests, and external tools.
#
#   emu = Api::TellyPeppr.new("48k")
#   emu.load_file("snapshot.z80")
#   emu.run_frames(100)
#   emu.export_png("screenshot.png")
#
# ROMs are loaded from `<roms_dir>/<family>/<filename>`. `roms_dir`
# defaults to `Config::Paths.roms_dir`; `family` is derived from the
# model (see `Api::TellyPeppr.family_for`).

require "compress/deflate"
require "../spectrum"
require "../config/settings"
require "../config/paths"

class Api::TellyPeppr
  FRAME_TSTATES_48K      = 69888_i64
  FRAME_TSTATES_128K     = 70908_i64
  FRAME_TSTATES_PENTAGON = 71680_i64
  SAMPLE_RATE            =     44100

  getter cpu : Z80::CPU
  getter ula : Spectrum::ULA::ULA48K
  getter model : String
  getter roms_dir : String
  getter debugger : Api::Debugger
  getter tape_trace : Api::TapeTrace = Api::TapeTrace.new
  getter joystick : Spectrum::Input::Joystick { Spectrum::Input::Joystick.new(@ula) }

  # Absolute path of the most recently loaded file (tape, disk, snapshot).
  # Used by the GUI to suggest a default location/name for "Save state".
  # Set on every successful load_file; nil if nothing has been loaded.
  getter last_loaded_path : String? = nil

  # Spec256 colour for the loaded 48K snapshot, when a .GFX sat beside it.
  getter spec256 : Spectrum::Spec256::State? = nil

  # Sets the Spec256 colour and starts tracking it through the CPU (48K only).
  def spec256=(state : Spectrum::Spec256::State?)
    had_colour = !@spec256.nil?
    @spec256 = state
    memory = spec256_memory
    ula = @ula.as?(Spectrum::ULA::ULA48K)
    state.attach(@cpu, memory, ula) if state && memory && ula
    # The colour memory is a rewind page, so the ring's pages change with it.
    reseed_rewind_ring if @rewind_ring && (had_colour || state)
  end

  # Whether the loaded Spec256 colour is shown (the View menu toggle).
  property? spec256_enabled : Bool = true

  # ULAX video memory for the loaded game, when a .dux was loaded for it.
  getter ulax : Spectrum::Ulax::State? = nil

  # Sets the ULAX state and starts tracking the CPU with it.
  def ulax=(state : Spectrum::Ulax::State?)
    had_ulax = !@ulax.nil?
    @ulax = state
    memory = spec256_memory
    ula = @ula.as?(Spectrum::ULA::ULA48K)
    state.attach(@cpu, memory, ula) if state && memory && ula
    reseed_rewind_ring if @rewind_ring && (had_ulax || state)
  end

  # Whether the loaded ULAX picture is shown (the View menu toggle).
  property? ulax_enabled : Bool = true

  # Set while an RZX recording is being played back. While non-nil, the CPU's
  # IO bus is replaced by an `Spectrum::Rzx::RzxIOShim` and `run_frame` drives the
  # CPU by recorded fetch counts instead of canonical frame T-states.
  # When the recording exhausts the player stays attached so the rewind
  # buffer survives and the user can scrub back; `detach_rzx_player` is
  # only called explicitly (via the GUI's "Take Control" button) or as a
  # fallback on the next `run_frame` call from a caller that did not
  # honour the end-of-playback pause (e.g. headless escripts).
  getter rzx_player : Spectrum::Rzx::RzxPlayer? = nil
  @rzx_saved_io : Z80::IOBus? = nil

  # Live RZX recorder. Non-nil while a session is being captured: the CPU's
  # IO bus is wrapped by an `RzxRecordTap` that observes every `IN`, and
  # `run_frame` commits one frame per live frame. Mutually exclusive with
  # playback (`@rzx_player`) - you record live emulation, not a replay.
  getter rzx_recorder : Spectrum::Rzx::RzxRecorder? = nil
  @rzx_rec_saved_io : Z80::IOBus? = nil
  @rzx_last_int_m1 : UInt64 = 0_u64
  @rzx_intermission_frame : Int32 = -1
  @rewind_pending_ins : Bytes = Bytes.empty

  # Compact non-RAM machine state the rewind ring stores per frame. `szx` is
  # an SZX image with the RAM pages omitted (CPU / border / paging / AY
  # registers - cheap, no per-frame compression); RAM travels as the ring's
  # reverse delta. The remaining fields are what SZX does not carry: the
  # absolute timing counters and the CPU interrupt-latch / Q-flag extras,
  # plus the ULA display/input state (`RewindState`).
  record MachineState,
    szx : Bytes,
    tstates : Int64,
    m1_fetches : UInt64,
    ula_frame_boundary : Int64,
    q : UInt8,
    last_q : UInt8,
    ei_pending : Bool,
    int_active : Bool,
    int_expire_t : Int64,
    rzx_last_int_m1 : UInt64,
    rzx_pending_ins : Bytes,
    ula : Spectrum::ULA::ULA48K::RewindState,
    spec256 : Array(Spectrum::Spec256::PlaneState)? = nil,
    ulax : Spectrum::Ulax::PointMachine::Saved? = nil

  # Per-frame rewind buffer (delta-compressed). Captures machine state every
  # frame while recording so live rewind steps back one frame instantly by
  # direct restore - no keyframe + replay. Rebuilt on start_recording.
  getter rewind_ring : Spectrum::Rewind::RewindRing(MachineState)? = nil

  # Frame index the rewind cursor currently sits on, tracked while holding
  # rewind so exit can truncate the RZX recording to the branch point.
  @rewind_pos : Int32 = 0

  # True while the user is holding rewind (scrubbing backward through the
  # rewind ring). No CPU execution happens; each step is a direct restore.
  getter? rewinding : Bool = false

  # In-memory snapshot ring for RZX playback. Populated lazily during
  # `run_rzx_frame` every `RZX_SNAPSHOT_EVERY_N_FRAMES` frames so the GUI
  # scrubber can seek backwards in O(log N) + one fast-forward.
  getter rzx_rewind : Spectrum::Rzx::RzxRewindBuffer? = nil

  # Snapshot cadence: ~5 s of recorded time at 50 Hz. At 128K the wall
  # clock is ~50.08 Hz so the gap stays within 5 s.
  RZX_SNAPSHOT_EVERY_N_FRAMES = 250

  # Frames the async seek consumes per GUI tick. With ULA painting
  # suppressed (`render: false`), the inner CPU loop is fast enough that
  # ~1000 frames lands in well under a 60 Hz frame budget on the dev
  # machine, so the GUI stays responsive while the buffered strip
  # animates. Tune by feel.
  RZX_SEEK_FRAMES_PER_TICK = 1000

  # In-flight async-seek target. Non-nil while the GUI is chipping
  # away at a long scrub; nil otherwise. `start_rzx_seek` sets it,
  # `tick_rzx_seek` clears it on arrival.
  getter rzx_seek_target : Int32? = nil

  # True while an async seek is being processed. Both the GUI loop
  # (to dispatch to `tick_rzx_seek`) and the slider widget (to pin the
  # thumb to the target) consult this.
  def rzx_seeking? : Bool
    !@rzx_seek_target.nil?
  end

  # True while a player is attached and its frame cursor has walked off
  # the end of the recording. Computed from the player so scrubbing back
  # clears it for free. The GUI consults this to auto-pause at end-of-
  # playback and to refuse unpause until the user either scrubs back or
  # detaches the player explicitly.
  def rzx_at_end? : Bool
    if p = @rzx_player
      p.exhausted?
    else
      false
    end
  end

  # Set to true for one frame when the RZX player exhausts and detaches.
  # Used by the escript runner to fire the `@RZX_END` anchor.
  getter? rzx_just_finished : Bool = false

  # When true, the ROM `LD-BYTES` trap intercepts standard-speed tape loads. Default true so
  # interactive GUI sessions get instant `LOAD ""`. Headless escripts flip this off to preserve the
  # "pure pulse playback is the most portable test" property - see `documentation/file_formats/tzx.md`.
  property? tape_traps_enabled : Bool = true

  # Family of related machine models that share a ROM directory. ROMs resolve under
  # `<roms_dir>/<family>/`. Add a new family here when introducing a model lineage with a distinct
  # ROM set (e.g. Timex). Models sharing hardware/ROMs (48k/128k/+2/+2A/+3 are all Sinclair-family
  # `spectrum`) stay together.
  def self.family_for(model : String) : String
    case model
    when "48k", "128k", "+2", "+2A", "+3" then "spectrum"
    when "pentagon"                       then "pentagon"
    when "zxpoly"                         then "zxpoly"
    else
      raise ArgumentError.new("Unknown machine model: #{model}. " \
                              "Use 48k, 128k, +2, +2A, +3, pentagon, or zxpoly.")
    end
  end

  def family : String
    self.class.family_for(@model)
  end

  @memory : Spectrum::Memory::Memory48K | Spectrum::Memory::Memory128K | Spectrum::ZxPoly::ModuleMemory
  @mem128k : Spectrum::Memory::Memory128K?
  @ay : Spectrum::Audio::AY?
  @frame_tstates : Int64

  # The four-CPU board on the ZX-Poly model; nil on every other model. `cpu`, `ula` and the
  # debugger hooks are CPU0's.
  getter board : Spectrum::ZxPoly::Board? = nil
  # The T-state at which the current ULA frame started. Owned by the outer driver loop (GUI app or
  # escript runner) when it drives frames itself; #run_frame / #run_frames_until_pc maintain it
  # internally. ula_state subtracts this from cpu.tstates to get frame offset, so it MUST stay
  # current - a stale value eventually overflows Int32.
  property ula_frame_boundary : Int64 = 0_i64

  def initialize(@model : String = "48k", @roms_dir : String = Config::Paths.roms_dir)
    family_dir = File.join(@roms_dir, self.class.family_for(@model))
    case @model
    when "48k"
      rom_path = File.join(family_dir, "48.rom")
      memory = Spectrum::Memory::Memory48K.from_rom(rom_path)
      @memory = memory
      @ula = Spectrum::ULA::ULA48K.new(memory)
      @cpu = Z80::CPU.new(memory: memory, io: @ula)
      @ula.cpu = @cpu
      memory.cpu = @cpu
      memory.ula = @ula
      @frame_tstates = FRAME_TSTATES_48K
    when "128k", "+2"
      # +2 (gray) is hardware-identical to 128K; only the ROM differs.
      rom0, rom1 = @model == "+2" ? {"plus2-0.rom", "plus2-1.rom"} : {"128-0.rom", "128-1.rom"}
      mem128k = Spectrum::Memory::Memory128K.from_roms(
        File.join(family_dir, rom0),
        File.join(family_dir, rom1))
      @mem128k = mem128k
      @memory = mem128k
      ula128k = Spectrum::ULA::ULA128K.new(mem128k)
      @ula = ula128k
      @cpu = Z80::CPU.new(memory: mem128k, io: ula128k)
      @ula.cpu = @cpu
      mem128k.cpu = @cpu
      mem128k.ula = @ula
      @ay = ula128k.ay
      @frame_tstates = FRAME_TSTATES_128K
    when "pentagon"
      # Pentagon 128 is hardware-compatible with the 128K from the CPU's perspective (same paging
      # port, AY, two ROM banks), but with no contention and different frame timing. TR-DOS ROM is
      # paged in by the M1 trap at 0x3D00-0x3DFF (Beta Disk Interface behavior); the WD1793 floppy
      # controller itself lands in the next phase, so disk access from TR-DOS will still fail until
      # then.
      mempentagon = Spectrum::Memory::MemoryPentagon.from_roms(
        File.join(family_dir, "128p-0.rom"),
        File.join(family_dir, "128p-1.rom"),
        File.join(family_dir, "trdos.rom"))
      @mem128k = mempentagon
      @memory = mempentagon
      ulapentagon = Spectrum::ULA::ULAPentagon.new(mempentagon)
      @ula = ulapentagon
      @cpu = Z80::CPU.new(memory: mempentagon, io: ulapentagon)
      @ula.cpu = @cpu
      mempentagon.cpu = @cpu
      mempentagon.ula = @ula
      @ay = ulapentagon.ay
      @frame_tstates = FRAME_TSTATES_PENTAGON
    when "+2A", "+3"
      # +2A and +3 share memory, ROMs, contention timing, and ULA. The only model-visible difference
      # is the floppy drive: only the +3 has one. We attach a Plus3Fdc stub (canned no-media
      # responses) for +3 so the boot probe succeeds and the ROM renders "128 +3"; +2A gets no FDC
      # and the ports float - the ROM falls back to the "128 +2A" presentation. Disk-image (.dsk)
      # loading is not yet implemented.
      memplus3 = Spectrum::Memory::MemoryPlus3.from_roms(
        File.join(family_dir, "plus3-0.rom"),
        File.join(family_dir, "plus3-1.rom"),
        File.join(family_dir, "plus3-2.rom"),
        File.join(family_dir, "plus3-3.rom"))
      @mem128k = memplus3
      @memory = memplus3
      fdc = @model == "+3" ? Spectrum::Disk::Plus3::Plus3Fdc.new : nil
      ulaplus3 = Spectrum::ULA::ULAPlus3.new(memplus3, fdc: fdc)
      @ula = ulaplus3
      @cpu = Z80::CPU.new(memory: memplus3, io: ulaplus3)
      @ula.cpu = @cpu
      memplus3.cpu = @cpu
      memplus3.ula = @ula
      @ay = ulaplus3.ay
      @frame_tstates = FRAME_TSTATES_128K
    when "zxpoly"
      # Four Spectrum 128 modules (see Spectrum::ZxPoly::Board). The ROM device holds 128 BASIC,
      # 48 BASIC and TR-DOS: the Sinclair 128 ROMs and the Pentagon set's TR-DOS ROM.
      board = Spectrum::ZxPoly::Board.from_roms(
        File.join(@roms_dir, "spectrum", "128-0.rom"),
        File.join(@roms_dir, "spectrum", "128-1.rom"),
        File.join(@roms_dir, "pentagon", "trdos.rom"))
      @board = board
      @memory = board.modules[0].memory
      @ula = board.ula
      @cpu = board.cpu(0)
      @ay = board.ula.ay
      @frame_tstates = Spectrum::ZxPoly::Board::FRAME_TSTATES
    else
      raise ArgumentError.new("Unknown machine model: #{@model}. Use 48k, 128k, +2, +2A, +3, pentagon, or zxpoly.")
    end
    @ula_frame_boundary = @cpu.tstates

    @debugger = Api::Debugger.new
    install_debugger_hooks
    install_tape_trap_hook
  end

  # Installs the pre-instruction CPU hook that intercepts the 48K ROM
  # `LD-BYTES` routine. The hook is always installed; activation is gated
  # at run-time by `tape_traps_enabled?` and the per-machine ROM page
  # check. See `Spectrum::Tape::Trap`.
  #
  # When the TRACE_FRAME=N env var is set, the same hook also logs
  # "T=<frame_rel> PC=<hex>" for every instruction whose cpu.tstates
  # falls in [N*frame_tstates, (N+1)*frame_tstates). Output matches
  # ZE's `core_spectrum_ciclo_fetch` trace line-for-line so the two
  # streams can be diffed directly.
  @trace_frame : Int32 = (ENV["TRACE_FRAME"]? || "-1").to_i
  @trace_frame_start_t : Int64 = 0_i64
  @trace_frame_end_t : Int64 = 0_i64

  private def install_tape_trap_hook : Nil
    if @trace_frame >= 0
      @trace_frame_start_t = @trace_frame.to_i64 * @frame_tstates
      @trace_frame_end_t = @trace_frame_start_t + @frame_tstates
    end
    @cpu.instruction_hook = -> do
      maybe_fire_tape_trap
      maybe_trace_instruction
      @spec256.try &.run_instruction
      @ulax.try &.run_instruction
    end
  end

  private def maybe_trace_instruction : Nil
    return if @trace_frame < 0
    t = @cpu.tstates
    return if t < @trace_frame_start_t || t >= @trace_frame_end_t
    frame_rel = t - @trace_frame_start_t
    op = @cpu.memory.read(@cpu.pc)
    op2 = @cpu.memory.read(@cpu.pc &+ 1_u16)
    STDERR.puts "T=#{frame_rel} PC=#{@cpu.pc.to_s(16).rjust(4, '0')} " \
                "OP=#{op.to_s(16).rjust(2, '0')}#{op2.to_s(16).rjust(2, '0')} " \
                "AF=#{(@cpu.a.to_u16 << 8 | @cpu.f.to_u16).to_s(16).rjust(4, '0')} " \
                "HL=#{@cpu.hl.to_s(16).rjust(4, '0')} " \
                "DE=#{@cpu.de.to_s(16).rjust(4, '0')} " \
                "BC=#{@cpu.bc.to_s(16).rjust(4, '0')} " \
                "R=#{@cpu.r.to_s(16).rjust(2, '0')}"
  end

  private def maybe_fire_tape_trap : Nil
    return unless tape_traps_enabled?
    return unless @cpu.pc == Spectrum::Tape::Trap::TRAP_ADDR
    return unless @memory.trap_rom_active?
    tape = @ula.tape
    return if tape.nil?
    Spectrum::Tape::Trap.try_load_bytes(@cpu, @memory, tape)
    nil
  end

  # Wires the debugger's hot-path hooks to the memory and IO buses. Each hook is a one-line proc
  # forwarding to the debugger; cost when no breaks are armed is one nil-check per access
  # (`@on_read.try`). The IO hooks also feed `tape_trace` when it's enabled, so a single call sites
  # both debug breaks and tape telemetry.
  private def install_debugger_hooks : Nil
    dbg = @debugger
    trace = @tape_trace
    @memory.on_read = ->(addr : UInt16) {
      dbg.on_mem_read(addr)
      trace.maybe_sample_pc(@cpu.tstates, @cpu.pc) if trace.enabled?
      nil
    }
    @memory.on_write = ->(addr : UInt16, value : UInt8) { dbg.on_mem_write(addr, value); nil }
    io_bus = @board ? @cpu.io : @ula
    io_bus.on_io_read = ->(port : UInt16) {
      dbg.on_io_read(port)
      record_tape_ear_read(port, trace) if trace.enabled?
      nil
    }
    io_bus.on_io_write = ->(port : UInt16, value : UInt8) {
      dbg.on_io_write(port, value)
      record_tape_border_write(port, value, trace) if trace.enabled?
      nil
    }
  end

  # Captures one EAR sample. Only ULA-bus reads matter (even ports). When the tape is playing we
  # read its current pulse cursor; when it's not, we still record (the loader may probe EAR before
  # starting playback, and that's useful to see).
  private def record_tape_ear_read(port : UInt16, trace : Api::TapeTrace) : Nil
    return if (port & 0x01) != 0 # non-ULA odd port
    tape = @ula.tape
    pulse_index = 0
    pulse_total = 0
    pulse_duration = 0_i64
    pulse_elapsed = 0_i64
    ear_high = true
    if tape
      pulse_index = tape.pulse_index
      pulses = tape.pulses
      pulse_total = pulses.size
      if tape.playing? && pulse_index < pulse_total
        pulse_duration = pulses[pulse_index]
        pulse_elapsed = @cpu.tstates - tape.pulse_start_tstates
        ear_high = tape.level?
      end
    end
    trace.record_ear_read(Api::TapeTrace::EarSample.new(
      @cpu.tstates, ear_high, pulse_index, pulse_total,
      pulse_duration, pulse_elapsed, @cpu.pc))
  end

  # Captures one border / EAR-out write. Border colour is bits 0-2;
  # bit 3 is MIC (tape save), bit 4 is EAR output (beeper).
  private def record_tape_border_write(port : UInt16, value : UInt8, trace : Api::TapeTrace) : Nil
    return if (port & 0x01) != 0
    trace.record_border_event(Api::TapeTrace::BorderEvent.new(
      @cpu.tstates, value & 0x07, (value & 0x08) != 0, (value & 0x10) != 0, @cpu.pc))
  end

  # --- Execution control ---

  # Advance the CPU by exactly 1 T-state.
  def tick : Nil
    @cpu.tick
  end

  # Execute one complete instruction. Returns T-states consumed.
  def step : Int32
    @cpu.step
  end

  # Execute exactly n T-states.
  def run_tstates(n : Int64) : Nil
    @cpu.run_tstates(n)
  end

  # Execute one complete frame (69888 T-states for 48k, 70908 for 128k)
  # including ULA rendering and interrupt. Returns T-states consumed.
  def run_frame : Int64
    # Fallback for callers that don't honour the end-of-playback pause
    # (headless escripts, tests): if we entered with the player already
    # exhausted, detach now and fall through to the live frame loop.
    # The GUI never trips this path because it auto-pauses on
    # `rzx_at_end?` before reaching the next `run_frame` call.
    detach_rzx_player if rzx_at_end?
    if player = @rzx_player
      return run_rzx_frame(player)
    end
    before = @cpu.tstates
    if board = @board
      board.run_frame(@ula_frame_boundary)
      @ula_frame_boundary += @frame_tstates
      return @cpu.tstates - before
    end
    # Anchor the ULA's frame-start at the canonical boundary, not at `cpu.tstates`. The latter
    # varies by ±1T frame-to-frame depending on whether the last instruction of the previous frame
    # straddled the boundary; that 1T jitter shifts the painter's row_start by 1T and can land
    # race-the-beam OUT writes a couple of pixels past the right paper edge on some frames. The
    # Pentagon left_border_lead_t value compensates for the IAQ-time offset deterministically.
    @ula.begin_frame(@ula_frame_boundary)

    next_frame_at = @ula_frame_boundary + @frame_tstates
    int_at = next_frame_at - @ula.int_assert_offset_t
    while @cpu.tstates < int_at
      @cpu.step
      @ula.render_up_to_tstates(@cpu.tstates)
    end
    # Assert /INT (real Pentagon: 64T before boundary; 48K/128K: at the boundary). The CPU samples
    # and accepts on the next instruction boundary (within ~4T for HALT). With offset > 0 we then
    # keep running until the actual boundary so frame T-state accounting stays whole.
    @cpu.assert_int(@ula.int_pulse_t)
    commit_recording_interrupt
    while @cpu.tstates < next_frame_at
      @cpu.step
      @ula.render_up_to_tstates(@cpu.tstates)
    end

    @ula_frame_boundary += @frame_tstates
    @ula.end_frame
    @ula.render_screen

    capture_recording_frame

    @cpu.tstates - before
  end

  # Execute n complete frames.
  def run_frames(n : Int32) : Nil
    n.times { run_frame }
  end

  # Like `run_frames`, but stops as soon as a PC matches one of `addrs`. Returns the address that
  # triggered the stop, or nil if all frames ran without hitting any. The check happens between
  # instruction boundaries via the debugger's `pc_break_at?`, so the cost when no addresses are
  # supplied is one early-return.
  def run_frames_until_pc(n : Int32, addrs : Array(UInt16)) : UInt16?
    return (run_frames(n); nil) if addrs.empty?
    ids = addrs.map { |addr| @debugger.add_pc_break(addr) }
    begin
      n.times do
        if player = @rzx_player
          hit = run_rzx_frame_until_pc(player)
          return hit if hit
        elsif board = @board
          hit = nil
          finished = board.run_frame(@ula_frame_boundary, ->(pc : UInt16) {
            if bp = @debugger.pc_break_at?(pc)
              bp.hits += 1
              hit = bp.addr
              true
            else
              false
            end
          })
          return hit unless finished
          @ula_frame_boundary += @frame_tstates
        else
          next_frame_at = @ula_frame_boundary + @frame_tstates
          int_at = next_frame_at - @ula.int_assert_offset_t
          @ula.begin_frame(@ula_frame_boundary)
          while @cpu.tstates < int_at
            if bp = @debugger.pc_break_at?(@cpu.pc)
              bp.hits += 1
              @ula.render_up_to_tstates(@cpu.tstates)
              return bp.addr
            end
            @cpu.step
            @ula.render_up_to_tstates(@cpu.tstates)
          end
          @cpu.assert_int(@ula.int_pulse_t)
          while @cpu.tstates < next_frame_at
            if bp = @debugger.pc_break_at?(@cpu.pc)
              bp.hits += 1
              @ula.render_up_to_tstates(@cpu.tstates)
              return bp.addr
            end
            @cpu.step
            @ula.render_up_to_tstates(@cpu.tstates)
          end
          @ula_frame_boundary += @frame_tstates
          @ula.end_frame
          @ula.render_screen
        end
      end
      nil
    ensure
      ids.each { |id| @debugger.remove(id) }
    end
  end

  # RZX playback variant of `run_frame`. Drives the CPU by the recorded
  # M1-fetch count instead of canonical frame T-states, then asserts INT
  # and advances the player. When the recording is exhausted the player
  # stays attached - the rewind buffer is preserved so the user can
  # scrub back, and `rzx_at_end?` becomes true. The GUI auto-pauses on
  # that signal; non-GUI callers detach via the `run_frame` entry guard.
  # `render: false` suppresses ULA painting (beam rasterisation per
  # T-state, and the per-frame screen flush). Used by the async seek
  # loop to fast-forward without redrawing the framebuffer. The ULA's
  # bookkeeping calls (`begin_frame`, `end_frame`) still run so flash
  # counters and frame boundaries advance normally.
  private def run_rzx_frame(player : Spectrum::Rzx::RzxPlayer, render : Bool = true) : Int64
    apply_rzx_intermission(player)
    maybe_capture_rzx_snapshot(player)
    before = @cpu.tstates

    @ula.begin_frame(@ula_frame_boundary)
    target = @cpu.m1_fetches &+ player.next_ic.to_u64
    while @cpu.m1_fetches < target
      @cpu.step
      @ula.render_up_to_tstates(@cpu.tstates) if render
    end
    @cpu.assert_int(@ula.int_pulse_t)

    @ula_frame_boundary += @frame_tstates
    @ula.end_frame
    @ula.render_screen if render

    player.advance_frame

    # If `RzxIOShim` flagged a CPU/recorder divergence during this
    # frame, end playback gracefully now instead of carrying on with a
    # recording we know we can't follow. `detach_rzx_player` flips the
    # `@rzx_just_finished` one-tick edge so the GUI / escript pick up
    # the end-of-playback signal exactly as for a natural exhaustion.
    detach_rzx_player if player.desync?

    @cpu.tstates - before
  end

  private def run_rzx_frame_until_pc(player : Spectrum::Rzx::RzxPlayer) : UInt16?
    apply_rzx_intermission(player)
    maybe_capture_rzx_snapshot(player)
    @ula.begin_frame(@ula_frame_boundary)
    target = @cpu.m1_fetches &+ player.next_ic.to_u64
    while @cpu.m1_fetches < target
      if bp = @debugger.pc_break_at?(@cpu.pc)
        bp.hits += 1
        @ula.render_up_to_tstates(@cpu.tstates)
        return bp.addr
      end
      @cpu.step
      @ula.render_up_to_tstates(@cpu.tstates)
    end
    @cpu.assert_int(@ula.int_pulse_t)

    @ula_frame_boundary += @frame_tstates
    @ula.end_frame
    @ula.render_screen

    player.advance_frame

    detach_rzx_player if player.desync?

    nil
  end

  # True while a live session is being recorded to RZX.
  def recording? : Bool
    !@rzx_recorder.nil?
  end

  # Number of frames captured so far in the active recording (0 if not
  # recording). At 50 Hz this divided by 50 is the recorded wall-time.
  def recording_frame_count : Int32
    if rec = @rzx_recorder
      rec.frame_count
    else
      0
    end
  end

  # Write the current recording to `path` as an RZX file without stopping
  # capture - the session keeps recording afterwards. No-op returning false
  # when not recording.
  def save_recording(path : String) : Bool
    rec = @rzx_recorder
    return false unless rec
    File.write(path, rec.to_rzx_bytes)
    true
  end

  # Begin recording the live session. Captures the current machine state
  # as the recording's boot snapshot, then wraps the CPU's IO bus with a
  # tap that observes every `IN`. For a faithful replay this should be
  # called at a clean CPU state (fresh boot / hard reset); see
  # `RzxRecorder`. No-op while an RZX player is attached (you record live
  # emulation, not a replay) or when already recording.
  def start_recording : Nil
    return if @rzx_player || @rzx_recorder
    # RZX holds one CPU's input and an SZX snapshot of one machine; neither fits the ZX-Poly.
    return if @board
    mem48k = @memory.as?(Spectrum::Memory::Memory48K)
    snapshot = Spectrum::Snapshot::SzxFile.save_to_bytes(@cpu, @ula, @model,
      memory48k: mem48k, memory128k: @mem128k, ay: @ay)
    begin_recording(Spectrum::Rzx::RzxRecorder.new(snapshot,
      start_tstates: (@cpu.tstates % @frame_tstates).to_u32))
  end

  # Stop playing the attached RZX recording and run live from here (the
  # GUI's "Take Control" button). With *branch*, a new recording starts
  # that continues the played one: it keeps the played recording's
  # snapshot, its frames up to the current one and the intermissions among
  # them, and the live frames follow. Playback stops at an interrupt, where
  # a recorded frame ends, so the next live frame is the next recorded one.
  # The branch replaces a recording already running. No-op without a player.
  def take_rzx_control(branch : Bool = false) : Nil
    player = @rzx_player
    return unless player
    played = player.recording
    n = player.frame_index
    detach_rzx_player
    return unless branch
    stop_recording
    begin_recording(Spectrum::Rzx::RzxRecorder.new(played.snapshot.bytes, played.snapshot.ext,
      start_tstates: played.start_tstates,
      frames: played.frames[0, n],
      intermissions: played.intermissions.select(&.frame.<(n))))
  end

  # Make *recorder* the live recorder: the next frame it commits starts at
  # the current instruction.
  private def begin_recording(recorder : Spectrum::Rzx::RzxRecorder) : Nil
    @rzx_last_int_m1 = @cpu.m1_fetches
    @rzx_rec_saved_io = @cpu.io
    @cpu.io = Spectrum::Rzx::RzxRecordTap.new(@cpu.io, recorder)
    @rzx_recorder = recorder
    reseed_rewind_ring
  end

  # Seed the per-frame rewind ring with the current (frame-0) state.
  private def reseed_rewind_ring : Nil
    ring = Spectrum::Rewind::RewindRing(MachineState).new(ram_pages)
    ring.seed(capture_machine_state)
    @rewind_ring = ring
  end

  # Live RAM as page slices, for the rewind ring to diff/patch in place. With
  # Spec256 colour, the colour memory follows as one more page.
  private def ram_pages : Array(Bytes)
    pages = if mem = @mem128k
              mem.ram_pages
            elsif mem48 = @memory.as?(Spectrum::Memory::Memory48K)
              mem48.ram_pages
            else
              [] of Bytes
            end
    pages + colour_pages
  end

  # The Spec256 colour memory and the ULAX video memory as page slices
  # aliasing the live memory; empty without colour.
  private def colour_pages : Array(Bytes)
    pages = [] of Bytes
    if state = @spec256
      pages += state.colour.pages
    end
    if state = @ulax
      pages += state.vram.pages
    end
    pages
  end

  # Snapshot the compact non-RAM machine state (see MachineState). Cheap:
  # SZX without RAM (no compression) plus a few direct field reads.
  private def capture_machine_state : MachineState
    mem48k = @memory.as?(Spectrum::Memory::Memory48K)
    szx = Spectrum::Snapshot::SzxFile.save_to_bytes(@cpu, @ula, @model,
      memory48k: mem48k, memory128k: @mem128k, ay: @ay, skip_ram: true)
    MachineState.new(
      szx: szx,
      tstates: @cpu.tstates,
      m1_fetches: @cpu.m1_fetches,
      ula_frame_boundary: @ula_frame_boundary,
      q: @cpu.q,
      last_q: @cpu.last_q,
      ei_pending: @cpu.ei_pending?,
      int_active: @cpu.int_active?,
      int_expire_t: @cpu.int_expire_t,
      rzx_last_int_m1: @rzx_last_int_m1,
      rzx_pending_ins: @rzx_recorder.try(&.pending_ins) || Bytes.empty,
      ula: @ula.capture_rewind_state,
      spec256: @spec256.try(&.shadow).try(&.registers),
      ulax: @ulax.try(&.machine.saved))
  end

  # Restore a MachineState (RAM must already have been reverted by the ring).
  # Applies the SZX non-RAM state, the SZX-omitted extras, the ULA display
  # state, then repaints the composite from the now-restored RAM.
  private def restore_machine_state(s : MachineState) : Nil
    mem48k = @memory.as?(Spectrum::Memory::Memory48K)
    Spectrum::Snapshot::SzxFile.load_from_bytes(s.szx, @cpu, @ula,
      memory48k: mem48k, memory128k: @mem128k, ay: @ay)
    @cpu.tstates = s.tstates
    @cpu.m1_fetches = s.m1_fetches
    @ula_frame_boundary = s.ula_frame_boundary
    @cpu.q = s.q
    @cpu.last_q = s.last_q
    @cpu.ei_pending = s.ei_pending
    @cpu.int_active = s.int_active
    @cpu.int_expire_t = s.int_expire_t
    @rzx_last_int_m1 = s.rzx_last_int_m1
    @rewind_pending_ins = s.rzx_pending_ins
    @ula.restore_rewind_state(s.ula)
    if (planes = s.spec256) && (shadow = @spec256.try(&.shadow))
      shadow.registers = planes
    end
    if (saved = s.ulax) && (state = @ulax)
      state.machine.saved = saved
    end
    # Repaint the whole frame from the restored RAM (begin_frame resets the
    # beam cursor; render_screen flushes a full static frame).
    @ula.begin_frame(@ula_frame_boundary)
    @ula.render_screen
  end

  # Enter rewind: park the cursor at the recording head. No CPU execution or
  # IO-bus swap - steps are direct restores from the ring. No-op unless
  # recording with at least one earlier frame available (and not already
  # rewinding / playing back a loaded RZX).
  def enter_rewind : Nil
    return if @rewinding || @rzx_player
    rec = @rzx_recorder
    ring = @rewind_ring
    return unless rec && ring && ring.can_step_back?
    @rewind_pos = rec.frame_count
    @rewind_pending_ins = rec.pending_ins
    @rewinding = true
  end

  # Step back exactly one frame: revert RAM via the ring's reverse delta and
  # restore the previous frame's state. Returns false (and stays put) at the
  # tail or when not rewinding.
  def rewind_step : Bool
    return false unless @rewinding
    ring = @rewind_ring
    return false unless ring
    state = ring.step_back(ram_pages)
    return false unless state
    restore_machine_state(state)
    @rewind_pos -= 1
    true
  end

  # Frame the rewind cursor is parked on (0 if not rewinding).
  def rewind_frame : Int32
    @rewind_pos
  end

  # Leave rewind and branch: discard the frames after the rewound-to point
  # from the RZX recording, and resume live recording from here. The rewind
  # ring already dropped the abandoned future (step_back pops as it goes), so
  # the retained past stays rewindable - we only realign its diff baseline to
  # the reverted RAM. No-op unless rewinding.
  def exit_rewind : Nil
    return unless @rewinding
    @rewinding = false
    @rzx_recorder.try(&.truncate(@rewind_pos, @rewind_pending_ins))
    @rewind_ring.try(&.reset_baseline(ram_pages))
  end

  # Close the current recording frame at the instant /INT is raised, if
  # recording. A recorded frame is the run of instructions between two
  # interrupts, so its IC is the CPU's `m1_fetches` count since the previous
  # one. Called by every frame driver (the API `run_frame` and the GUI's
  # `run_emulation_frame`) so recording works regardless of which loop
  # advances the machine. The IN bytes were accumulated by the tap since the
  # previous interrupt.
  def commit_recording_interrupt : Nil
    rec = @rzx_recorder
    return unless rec
    rec.commit_frame((@cpu.m1_fetches - @rzx_last_int_m1).to_u16)
    @rzx_last_int_m1 = @cpu.m1_fetches
  end

  # Capture the machine state at the end of a live frame into the rewind ring
  # (delta-compressed), so rewind can step back to it directly.
  def capture_recording_frame : Nil
    return unless @rzx_recorder
    if @restart_recording_after_nmi && !@cpu.nmi_pending?
      # RZX cannot hold an NMI: once the CPU has taken it, record on from here.
      @restart_recording_after_nmi = false
      restart_recording
      return
    end
    @rewind_ring.try(&.capture(capture_machine_state, ram_pages))
  end

  @restart_recording_after_nmi = false

  # Whether `nmi` can act now: not while an RZX recording is played back, which holds only
  # recorded input.
  def nmi_available? : Bool
    @rzx_player.nil?
  end

  # The NMI button: one edge on /NMI, which the CPU takes at its next instruction boundary. On
  # the ZX-Poly it is the common NMI, which reaches all four CPUs. During a recording, the
  # recording restarts once the NMI has been taken, because RZX cannot store it.
  def nmi : Nil
    return unless nmi_available?
    if board = @board
      board.common_nmi
    else
      @cpu.nmi_pending = true
    end
    @restart_recording_after_nmi = true if recording?
  end

  # Stop recording and return the serialised RZX bytes, or nil if not
  # recording. Restores the original (untapped) IO bus.
  def stop_recording : Bytes?
    recorder = @rzx_recorder
    return unless recorder
    saved = @rzx_rec_saved_io
    @cpu.io = saved if saved
    @rzx_rec_saved_io = nil
    @rzx_recorder = nil
    @rewind_ring = nil
    recorder.to_rzx_bytes
  end

  # Stop any current recording and immediately begin a fresh one from the
  # current state. Drives the transport Restart button and the tape-end
  # trigger ("capture the gameplay from here, dropping the load").
  def restart_recording : Nil
    stop_recording
    start_recording
  end

  # Attach an RZX recording. The CPU's IO bus is replaced by a shim that
  # returns recorded bytes on every `IN`; `run_frame` then drives the CPU
  # by per-frame fetch counts. Apply the recording's embedded snapshot
  # *before* calling this.
  def attach_rzx_player(player : Spectrum::Rzx::RzxPlayer) : Nil
    detach_rzx_player if @rzx_player
    @rzx_saved_io = @cpu.io
    @cpu.io = Spectrum::Rzx::RzxIOShim.new(@cpu.io, player, @cpu)
    @rzx_player = player
    # Pre-size the rewind buffer to the exact number of capture points
    # the recording will produce so push() avoids array doublings during
    # forward playback.
    expected_snapshots =
      (player.recording.frame_count // RZX_SNAPSHOT_EVERY_N_FRAMES) + 1
    @rzx_rewind = Spectrum::Rzx::RzxRewindBuffer.new(expected_snapshots)
    @rzx_just_finished = false
  end

  # Restore the original IO bus and clear the player. Called from the
  # GUI's "Take Control" button, and from the `run_frame` entry guard
  # for non-GUI callers (headless escripts) that reach the next frame
  # after the recording exhausted. The GUI / escript anchor `@RZX_END`
  # consults `rzx_just_finished?` on the *next* call to detect this
  # edge.
  def detach_rzx_player : Nil
    return unless @rzx_player
    saved = @rzx_saved_io
    @cpu.io = saved if saved
    @rzx_saved_io = nil
    @rzx_player = nil
    @rzx_rewind = nil
    @rzx_seek_target = nil
    @rzx_just_finished = true
  end

  # Capture the current emulator state as an SZX byte buffer wrapped with
  # the extra `ula_frame_boundary` and `m1_fetches` fields that SZX does
  # not carry. Used by the RZX rewind buffer at periodic capture points
  # and on `attach_rzx_player` to seed the buffer with frame 0.
  private def build_rzx_snapshot(frame_index : Int32) : Spectrum::Rzx::RzxRewindBuffer::Snapshot
    mem48k = @memory.as?(Spectrum::Memory::Memory48K)
    bytes = Spectrum::Snapshot::SzxFile.save_to_bytes(@cpu, @ula, @model,
      memory48k: mem48k, memory128k: @mem128k, ay: @ay)
    extras = Spectrum::Rzx::RzxRewindBuffer::CpuExtras.new(
      q: @cpu.q,
      last_q: @cpu.last_q,
      ei_pending: @cpu.ei_pending?,
      int_active: @cpu.int_active?,
      int_expire_t: @cpu.int_expire_t)
    Spectrum::Rzx::RzxRewindBuffer::Snapshot.new(
      frame_index: frame_index,
      szx_bytes: bytes,
      ula_frame_boundary: @ula_frame_boundary,
      cpu_tstates: @cpu.tstates,
      m1_fetches: @cpu.m1_fetches,
      cpu_extras: extras,
      colour: capture_rzx_colour)
  end

  # The Spec256 / ULAX state for an RZX seek point; nil without colour. The
  # memory is deflated: it is up to a few megabytes and mostly repeats.
  private def capture_rzx_colour : Spectrum::Rzx::RzxRewindBuffer::Colour?
    pages = colour_pages
    return if pages.empty?
    io = IO::Memory.new
    Compress::Deflate::Writer.open(io, Compress::Deflate::BEST_SPEED) do |deflate|
      pages.each { |page| deflate.write(page) }
    end
    Spectrum::Rzx::RzxRewindBuffer::Colour.new(
      spec256: @spec256,
      ulax: @ulax,
      memory: io.to_slice,
      planes: @spec256.try(&.shadow).try(&.registers),
      machine: @ulax.try(&.machine.saved))
  end

  # Brings the colour back to a seek point. A seek point taken with other
  # colour files loaded (or none) does not fit: the colour then stays as it is.
  private def restore_rzx_colour(colour : Spectrum::Rzx::RzxRewindBuffer::Colour) : Nil
    return unless colour.spec256.same?(@spec256) && colour.ulax.same?(@ulax)
    Compress::Deflate::Reader.open(IO::Memory.new(colour.memory)) do |inflate|
      colour_pages.each { |page| inflate.read_fully(page) }
    end
    if (planes = colour.planes) && (shadow = @spec256.try(&.shadow))
      shadow.registers = planes
    end
    if (saved = colour.machine) && (state = @ulax)
      state.machine.saved = saved
    end
  end

  # Seek the attached RZX player to `target_frame`. Synchronous: runs
  # the entire seek-to-completion in one call. Used by escripts, specs,
  # and other programmatic callers that want a one-shot API. The GUI
  # uses the `start_rzx_seek` + `tick_rzx_seek` pair instead so a long
  # seek doesn't block the UI thread.
  def seek_rzx_to_frame(target_frame : Int32) : Nil
    start_rzx_seek(target_frame)
    while rzx_seeking?
      tick_rzx_seek(RZX_SEEK_FRAMES_PER_TICK)
    end
  end

  # Begin an async seek. Does the cheap "jump via snapshot" portion
  # synchronously (forward jump if a snapshot is strictly ahead;
  # backward restore otherwise), then stores the residual target on
  # `@rzx_seek_target` for `tick_rzx_seek` to chip away at.
  #
  # Calling this while a seek is already in flight retargets it -
  # the new target replaces the old one cheaply. This is what
  # makes "drag the slider again" work as a cancel/retarget.
  #
  # Raises if no player is attached or target_frame is out of range.
  def start_rzx_seek(target_frame : Int32) : Nil
    player = @rzx_player
    raise ArgumentError.new("no RZX player attached") if player.nil?
    total = player.recording.frame_count
    if target_frame < 0 || target_frame > total
      raise ArgumentError.new(
        "RZX seek target #{target_frame} outside [0, #{total}]")
    end

    buffer = @rzx_rewind
    if buffer
      snap = buffer.nearest_at_or_before(target_frame)
      # Jump iff the snapshot would save us work in this direction:
      #   - forward seek: snapshot is strictly ahead of current frame, OR
      #   - backward seek: any snapshot is mandatory (we can't run
      #     `run_rzx_frame` backwards).
      jump_forward = snap && snap.frame_index > player.frame_index
      must_rewind = target_frame < player.frame_index
      if snap && (jump_forward || must_rewind)
        # Restore silently - no paint. The async chase below runs
        # `run_rzx_frame(render: false)` for every intermediate frame,
        # and `tick_rzx_seek` only paints the last frame of the chase.
        # Net effect: during a fast-forward (or scrub) the display
        # stays on its pre-scrub frame until the player actually
        # reaches the destination, at which point one fresh paint
        # lands. No flicker through intermediate states.
        restore_rzx_from_snapshot(player, snap)
      elsif must_rewind
        # Backward seek with no usable snapshot. The embedded snapshot
        # is captured at attach time, so this should not happen.
        raise ArgumentError.new(
          "RZX rewind buffer has no snapshot at or before frame " \
          "#{target_frame}; the embedded snapshot is captured on " \
          "attach, so this should not happen")
      end
    end

    if player.frame_index >= target_frame
      # Either we landed exactly via snapshot, or there's no work left.
      @rzx_seek_target = nil
    else
      @rzx_seek_target = target_frame
    end
  end

  # Run up to `max_frames` frames toward the in-flight seek target with
  # ULA painting suppressed. Clears `@rzx_seek_target` when the player
  # reaches it (or when the recording exhausts and the player detaches).
  # No-op when no seek is in progress.
  def tick_rzx_seek(max_frames : Int32) : Nil
    target = @rzx_seek_target
    return if target.nil?
    player = @rzx_player
    if player.nil?
      @rzx_seek_target = nil
      return
    end

    remaining = max_frames
    while remaining > 0 && player.frame_index < target && @rzx_player
      # Render the frame that lands the player on the target so the
      # composite paints the destination - cheaper than running an extra
      # frame after the chase, since rendering only adds work on the
      # final iteration. All preceding chase frames stay `render: false`.
      is_last = (player.frame_index + 1) >= target
      run_rzx_frame(player, render: is_last)
      remaining -= 1
    end

    if @rzx_player.nil? || (player.frame_index >= target)
      @rzx_seek_target = nil
    end
  end

  # Capture a snapshot every `RZX_SNAPSHOT_EVERY_N_FRAMES` frames at the
  # top of the frame, when `in_index == 0`. The buffer is keyed on
  # frame_index, and any subsequent `push` at the same key would only
  # happen on a fresh attach (the buffer is recreated then), so we
  # don't need de-duplication. Frame 0 is captured here on the very
  # first call, which seeds the buffer with the post-attach state -
  # exactly what a "rewind to start" needs.
  private def maybe_capture_rzx_snapshot(player : Spectrum::Rzx::RzxPlayer) : Nil
    buffer = @rzx_rewind
    return if buffer.nil?
    return unless player.in_index == 0
    return unless (player.frame_index % RZX_SNAPSHOT_EVERY_N_FRAMES) == 0
    # Skip if a snapshot at this exact frame is already in the buffer.
    # This matters after a backward seek: when forward playback replays
    # frames whose snapshots we already captured on the first pass, we
    # must NOT append duplicates - that would break sort order (the
    # `nearest_at_or_before` binary search assumes strictly increasing
    # frame_index). `nearest_at_or_before` returns the snapshot at this
    # frame if one exists, since the search is "<= target".
    existing = buffer.nearest_at_or_before(player.frame_index)
    return if existing && existing.frame_index == player.frame_index
    buffer.push(build_rzx_snapshot(player.frame_index))
  end

  # Restore CPU/ULA/memory/AY state from the given snapshot and reset
  # the player's frame cursor to match. The caller is responsible for
  # picking the snapshot (`RzxRewindBuffer#nearest_at_or_before`); the
  # subsequent fast-forward loop in `seek_rzx_to_frame` lands on the
  # exact target frame.
  private def restore_rzx_from_snapshot(player : Spectrum::Rzx::RzxPlayer,
                                        snap : Spectrum::Rzx::RzxRewindBuffer::Snapshot) : Nil
    mem48k = @memory.as?(Spectrum::Memory::Memory48K)
    Spectrum::Snapshot::SzxFile.load_from_bytes(snap.szx_bytes, @cpu, @ula,
      memory48k: mem48k, memory128k: @mem128k, ay: @ay)
    # SZX only carries the T-state offset within the frame; restore the
    # absolute counter and the matching ULA frame boundary explicitly so
    # the next `run_rzx_frame` resumes at the same wall-clock position.
    @cpu.tstates = snap.cpu_tstates
    @ula_frame_boundary = snap.ula_frame_boundary
    @cpu.m1_fetches = snap.m1_fetches
    extras = snap.cpu_extras
    @cpu.q = extras.q
    @cpu.last_q = extras.last_q
    @cpu.ei_pending = extras.ei_pending
    @cpu.int_active = extras.int_active
    @cpu.int_expire_t = extras.int_expire_t
    snap.colour.try { |colour| restore_rzx_colour(colour) }
    @rzx_intermission_frame = -1
    player.rewind_to_frame(snap.frame_index)
  end

  # Clears the one-shot "RZX recording just finished" flag. Called by the
  # escript runner after firing the `@RZX_END` anchor.
  def clear_rzx_just_finished : Nil
    @rzx_just_finished = false
  end

  # Captures CPU registers, BASIC sysvars, tape position, and (on 128K)
  # paging state in a structured form. Use `snapshot_to_json` to serialize.
  def snapshot : NamedTuple(
    model: String,
    tstates: Int64,
    cpu: NamedTuple(pc: UInt16, sp: UInt16, ix: UInt16, iy: UInt16,
      af: UInt16, bc: UInt16, de: UInt16, hl: UInt16,
      af_: UInt16, bc_: UInt16, de_: UInt16, hl_: UInt16,
      i: UInt8, r: UInt8, iff1: Bool, iff2: Bool, im: UInt8, halted: Bool),
    sysvars: Array({String, UInt16, UInt32, String}),
    tape: NamedTuple(playing: Bool, pulse_index: Int32, pulse_count: Int32,
      segment_index: Int32, segment_name: String)?,
    paging: NamedTuple(port_7ffd: UInt8, port_1ffd: UInt8, locked: Bool, screen_page: UInt8)?)
    cpu = @cpu
    tape_state = @ula.tape.try do |tape|
      seg_idx = tape.current_segment_index
      seg_name = seg_idx >= 0 && seg_idx < tape.segments.size ? tape.segments[seg_idx].name : ""
      {playing: tape.playing?, pulse_index: tape.pulse_index, pulse_count: tape.pulses.size,
       segment_index: seg_idx, segment_name: seg_name}
    end
    paging = @mem128k.try do |mem|
      port_1ffd = mem.as?(Spectrum::Memory::MemoryPlus3).try(&.port_1ffd) || 0_u8
      {port_7ffd: mem.port_7ffd, port_1ffd: port_1ffd,
       locked: (mem.port_7ffd & 0x20) != 0, screen_page: mem.screen_page}
    end
    {
      model:   @model,
      tstates: cpu.tstates,
      cpu:     {
        pc: cpu.pc, sp: cpu.sp, ix: cpu.ix, iy: cpu.iy,
        af: ((cpu.a.to_u16 << 8) | cpu.f.to_u16),
        bc: ((cpu.b.to_u16 << 8) | cpu.c.to_u16),
        de: ((cpu.d.to_u16 << 8) | cpu.e.to_u16),
        hl: ((cpu.h.to_u16 << 8) | cpu.l.to_u16),
        af_: ((cpu.a_shadow.to_u16 << 8) | cpu.f_shadow.to_u16),
        bc_: ((cpu.b_shadow.to_u16 << 8) | cpu.c_shadow.to_u16),
        de_: ((cpu.d_shadow.to_u16 << 8) | cpu.e_shadow.to_u16),
        hl_: ((cpu.h_shadow.to_u16 << 8) | cpu.l_shadow.to_u16),
        i: cpu.i, r: cpu.r,
        iff1: cpu.iff1?, iff2: cpu.iff2?, im: cpu.im, halted: cpu.halted?,
      },
      sysvars: Spectrum::Sysvars.snapshot(@memory),
      tape:    tape_state,
      paging:  paging,
    }
  end

  # Reads `count` bytes starting at `addr`. Bounds-safe at the 64K wrap.
  def read_memory_bytes(addr : UInt16, count : Int32) : Bytes
    buf = Bytes.new(count)
    count.times do |i|
      buf[i] = @memory.read(((addr.to_i32 + i) & 0xFFFF).to_u16)
    end
    buf
  end

  # --- File loading ---

  # ameba:disable Metrics/CyclomaticComplexity
  def load_file(path : String) : Nil
    ext = path.downcase
    # Refuse loading a snapshot whose recorded machine is incompatible with
    # the running emulator. Tape and unknown-extension files return nil from
    # detect and bypass the check.
    if detected = Spectrum::Snapshot::Detect.detect(path)
      unless detected.compatible?(@model)
        raise ArgumentError.new(
          "snapshot is for #{detected.accepted.join("/")} but emulator is " \
          "running as #{@model}; restart with --machine #{detected.default}")
      end
    end
    if ext.ends_with?(".z80")
      Spectrum::Snapshot::Z80File.load(path, @cpu, @ula, memory128k: @mem128k, ay: @ay)
    elsif ext.ends_with?(".sna")
      if mem48k = @memory.as?(Spectrum::Memory::Memory48K)
        Spectrum::Snapshot::SnaFile.load(path, @cpu, mem48k)
      elsif mem128k = @mem128k
        Spectrum::Snapshot::SnaFile.load_128k(path, @cpu, mem128k, @ay)
      else
        raise "SNA loading not supported for this model"
      end
    elsif ext.ends_with?(".tzx")
      tape = Spectrum::Tape::TzxFile.load(path, is_48k: @model == "48k")
      tape.file_name = File.basename(path)
      @ula.tape = tape
    elsif ext.ends_with?(".tap")
      tape = Spectrum::Tape::TapFile.load(path)
      tape.file_name = File.basename(path)
      @ula.tape = tape
    elsif ext.ends_with?(".szx")
      mem48k = @memory.as?(Spectrum::Memory::Memory48K)
      Spectrum::Snapshot::SzxFile.load(path, @cpu, @ula,
        memory48k: mem48k, memory128k: @mem128k, ay: @ay)
    elsif ext.ends_with?(".zxp")
      board = @board
      raise ArgumentError.new(".zxp files require the zxpoly model (current: #{@model})") unless board
      Spectrum::Snapshot::ZxpFile.load(path, board)
      # The format stores no frame position: start the CPUs at the frame boundary.
      board.tstates = @ula_frame_boundary
    elsif ext.ends_with?(".ezx")
      ezx_state = load_ezx(path)
    elsif ext.ends_with?(".dux")
      dux_state = load_dux(path)
    elsif ext.ends_with?(".rzx")
      load_rzx(path)
    elsif ext.ends_with?(".dsk")
      drive = fdc
      raise ArgumentError.new("DSK files require the +3 model (current: #{@model})") if drive.nil?
      disk = Spectrum::Disk::Plus3::DskFile.load(path)
      disk.file_name = File.basename(path)
      drive.disk = disk
    elsif ext.ends_with?(".trd") || ext.ends_with?(".scl")
      beta = beta_fdc
      if beta.nil?
        raise ArgumentError.new("#{File.extname(path)} files require the pentagon or zxpoly model (current: #{@model})")
      end
      disk = if ext.ends_with?(".scl")
               Spectrum::Disk::Beta::SclFile.load(path)
             else
               Spectrum::Disk::Beta::TrdFile.load(path)
             end
      disk.file_name = File.basename(path)
      beta.disk = disk
    else
      raise ArgumentError.new("Unknown file format: #{path}")
    end
    self.spec256 = ext.ends_with?(".ezx") ? ezx_state : snapshot_spec256(path)
    ulax_state = dux_state || snapshot_ulax(path)
    self.ulax = ulax_state
    self.spec256 = nil if ulax_state
    @last_loaded_path = path
  end

  # Loads an EmuZWin package into the running machine and returns its Spec256
  # colour (nil on a machine Spec256 does not support).
  private def load_ezx(path : String) : Spectrum::Spec256::State?
    memory = spec256_memory
    ula = @ula.as?(Spectrum::ULA::ULA48K)
    raise ArgumentError.new("EZX files need the 48K, 128K or +2 (current: #{@model})") unless memory && ula

    image = Spectrum::Spec256::Ezx.load(path)
    Spectrum::Snapshot::EzxFile.apply(image, @cpu, ula, memory)
    Spectrum::Spec256::State.from_ezx(image, memory, File.basename(path, File.extname(path)).downcase)
  end

  # Builds the ULAX state from a .dux file for the machine as it is now.
  private def load_dux(path : String) : Spectrum::Ulax::State
    memory = spec256_memory
    raise ArgumentError.new(".dux files need the 48K, 128K or +2 (current: #{@model})") unless memory
    Spectrum::Ulax::State.load(path, memory)
  end

  # The files a colour file can sit beside: a snapshot, or a recording (which
  # starts from a snapshot and, like one, says nothing about colour).
  COLOUR_HOSTS = {".sna", ".z80", ".szx", ".rzx"}

  # ULAX state from the .dux beside a just-loaded snapshot or recording,
  # matched by name ignoring case; nil for anything else.
  private def snapshot_ulax(path : String) : Spectrum::Ulax::State?
    return unless COLOUR_HOSTS.includes?(File.extname(path).downcase)
    memory = spec256_memory
    return unless memory
    dir = File.dirname(path)
    wanted = "#{File.basename(path, File.extname(path)).downcase}.dux"
    name = Dir.children(dir).find { |child| child.downcase == wanted }
    name ? Spectrum::Ulax::State.load(File.join(dir, name), memory) : nil
  end

  # The 640x480x3 ZX-Poly picture (border and 512x384 paper) on the zxpoly model, else nil.
  def zxpoly_picture : Bytes?
    @board.try(&.ula.picture)
  end

  # The 352x256x3 ULAX picture (paper and border) when ULAX is on, else nil.
  def ulax_picture : Bytes?
    state = @ulax
    return unless state && @ulax_enabled
    memory = spec256_memory
    ula = @ula.as?(Spectrum::ULA::ULA48K)
    return unless memory && ula
    page = memory.is_a?(Spectrum::Memory::Memory128K) ? memory.screen_page.to_i : 5
    border = Spectrum::ULA::ULA48K::PALETTE[ula.border_color & 7]
    state.render(page == 7 ? 7 : 5, ula.flash_state?, border)
  end

  # The memory Spec256 colour can follow: the 48K machine's, or the 128K / +2's.
  # Not the +2A/+3 (special paging) or the Pentagon (disk ports).
  private def spec256_memory : Spectrum::Memory::RamMapped?
    memory = @memory
    case memory
    when Spectrum::Memory::Memory48K
      memory.as(Spectrum::Memory::RamMapped)
    when Spectrum::Memory::Memory128K
      memory.class == Spectrum::Memory::Memory128K ? memory.as(Spectrum::Memory::RamMapped) : nil
    end
  end

  # Spec256 colour from the .GFX beside a just-loaded snapshot or recording;
  # nil for anything else (tapes, disks, other machines, no .GFX).
  private def snapshot_spec256(path : String) : Spectrum::Spec256::State?
    return unless COLOUR_HOSTS.includes?(File.extname(path).downcase)
    memory = spec256_memory
    return unless memory
    Spectrum::Spec256::State.load_beside(path, memory)
  end

  # The 256x192x3 colour picture of the screen in RAM when Spec256 colour is
  # on, else nil.
  def spec256_paper : Bytes?
    state = @spec256
    return unless state && @spec256_enabled
    memory = spec256_memory
    return unless memory
    # The page the ULA shows: 0 on the 48K, 5 or 7 on a 128K.
    page = memory.is_a?(Spectrum::Memory::Memory128K) ? memory.screen_page.to_i : 0
    screen = memory.ram_pages[page][0, Spectrum::ULA::ScreenRenderer::TOTAL_SIZE]
    state.update_background(memory)
    state.render(screen, page * Spectrum::Spec256::ColourMemory::BANK_SIZE)
  end

  # Parse the RZX file, apply its embedded snapshot to CPU/ULA/memory, and
  # attach the player. Machine-compatibility for the embedded snapshot has
  # already been validated by `SnapshotDetect.detect` at the top of
  # `load_file`. After this call returns, `run_frame` is driven by the
  # recording until exhaustion.
  private def load_rzx(path : String) : Nil
    recording = Spectrum::Rzx::RzxFile.load(path)
    apply_rzx_snapshot(recording.snapshot)
    # The input block states the T-state counter its first frame starts at.
    # The counter runs from the start of the frame, so that frame starts at 0.
    @cpu.tstates = recording.start_tstates.to_i64
    @ula_frame_boundary = 0_i64
    @rzx_intermission_frame = -1
    attach_rzx_player(Spectrum::Rzx::RzxPlayer.new(recording))
  end

  # Applies a snapshot embedded in an RZX file to the running machine.
  private def apply_rzx_snapshot(snapshot : Spectrum::Rzx::RzxFile::Snapshot) : Nil
    mem48k = @memory.as?(Spectrum::Memory::Memory48K)
    case snapshot.ext
    when "Z80"
      Spectrum::Snapshot::Z80File.load_from_bytes(snapshot.bytes, @cpu, @ula,
        memory128k: @mem128k, ay: @ay)
    when "SZX"
      Spectrum::Snapshot::SzxFile.load_from_bytes(snapshot.bytes, @cpu, @ula,
        memory48k: mem48k, memory128k: @mem128k, ay: @ay)
    when "SNA"
      if mem48k
        Spectrum::Snapshot::SnaFile.load_from_bytes(snapshot.bytes, @cpu, mem48k)
      elsif mem128k = @mem128k
        Spectrum::Snapshot::SnaFile.load_128k_from_bytes(snapshot.bytes, @cpu, mem128k, @ay)
      else
        raise ArgumentError.new("RZX embeds an SNA snapshot, which this model cannot load.")
      end
    else
      raise ArgumentError.new(
        "RZX embeds a snapshot with extension #{snapshot.ext.inspect}; " \
        "only Z80, SZX and SNA are supported.")
    end
  end

  # Loads the snapshot that opens the frame the player is about to play, once
  # per frame. The snapshot holds the machine as the recorder had it at that
  # interrupt, so the frame counter restarts with it.
  private def apply_rzx_intermission(player : Spectrum::Rzx::RzxPlayer) : Nil
    return if @rzx_intermission_frame == player.frame_index
    snapshot = player.intermission_at(player.frame_index)
    return unless snapshot
    apply_rzx_snapshot(snapshot)
    @ula_frame_boundary = 0_i64
    @rzx_intermission_frame = player.frame_index
  end

  # Save emulator state to SZX file.
  def save_state(path : String) : Nil
    refuse_save_on_zxpoly
    mem48k = @memory.as?(Spectrum::Memory::Memory48K)
    Spectrum::Snapshot::SzxFile.save(path, @cpu, @ula, @model,
      memory48k: mem48k, memory128k: @mem128k, ay: @ay)
  end

  # Save emulator state to .z80 file. Dispatches by model.
  def save_z80(path : String) : Nil
    refuse_save_on_zxpoly
    Spectrum::Snapshot::Z80File.save(path, @cpu, @ula.border_color, @model,
      memory48k: @memory.as?(Spectrum::Memory::Memory48K),
      memory128k: @mem128k,
      ay: @ay)
  end

  # Save emulator state to .sna file. 48K models use the original 49179-byte
  # variant; 128K-family models (128k/+2/+2A/+3/Pentagon) use the 128K SNA
  # variant. Port 0x1FFD on +2A/+3 cannot be represented and is silently
  # dropped (round-trip with assumed 1FFD = 0 on reload).
  def save_sna(path : String) : Nil
    refuse_save_on_zxpoly
    if mem48k = @memory.as?(Spectrum::Memory::Memory48K)
      Spectrum::Snapshot::SnaFile.save(path, @cpu, mem48k, @ula.border_color)
    elsif mem128k = @mem128k
      Spectrum::Snapshot::SnaFile.save_128k(path, @cpu, mem128k, @ula.border_color)
    else
      raise "save_sna: no compatible memory for model=#{@model}"
    end
  end

  private def refuse_save_on_zxpoly : Nil
    raise ArgumentError.new("saving a ZX-Poly snapshot is not supported yet") if @board
  end

  # Load emulator state from SZX file.
  def load_state(path : String) : Nil
    load_file(path)
  end

  # --- Display ---

  # Raw RGB24 framebuffer (256x192x3 bytes).
  def framebuffer : Bytes
    @ula.framebuffer
  end

  # Current border color (0-7).
  def border_color : UInt8
    @ula.border_color
  end

  # Export framebuffer to PNG file. When `blend` is true, the composite is 50/50 averaged
  # against the previous frame so gigascreen / interlaced multicolour captures look like
  # the GUI's blended display.
  def export_png(path : String, scale : Int32 = 1,
                 border_mode : Config::BorderMode = Config::BorderMode::None,
                 blend : Bool = false) : Nil
    if picture = zxpoly_picture
      return Api::Framebuffer.export_zxpoly(picture, path, scale, border_mode)
    end
    if picture = ulax_picture
      return Api::Framebuffer.export_rgb(picture, Spectrum::Ulax::Vram::RASTER_W,
        Spectrum::Ulax::Vram::RASTER_H, path, scale)
    end
    Api::Framebuffer.export(@ula, path, scale: scale, border_mode: border_mode, blend: blend,
      paper: spec256_paper)
  end

  # --- State inspection ---

  def registers : NamedTuple(
    a: UInt8, f: UInt8, b: UInt8, c: UInt8, d: UInt8, e: UInt8, h: UInt8, l: UInt8,
    sp: UInt16, pc: UInt16, ix: UInt16, iy: UInt16, i: UInt8, r: UInt8,
    iff1: Bool, iff2: Bool, im: UInt8)
    {
      a: @cpu.a, f: @cpu.f, b: @cpu.b, c: @cpu.c,
      d: @cpu.d, e: @cpu.e, h: @cpu.h, l: @cpu.l,
      sp: @cpu.sp, pc: @cpu.pc, ix: @cpu.ix, iy: @cpu.iy,
      i: @cpu.i, r: @cpu.r, iff1: @cpu.iff1?, iff2: @cpu.iff2?, im: @cpu.im,
    }
  end

  def tstates : Int64
    @cpu.tstates
  end

  def halted? : Bool
    @cpu.halted?
  end

  # --- Audio ---

  def generate_audio(buffer : Slice(Float32), sample_rate : Int32 = SAMPLE_RATE) : Int32
    @ula.generate_audio(buffer, sample_rate)
  end

  # --- Disk drive (+3 only) ---

  # Returns the disk currently inserted in the +3's drive A:, or nil if no disk is inserted (or the
  # model has no FDC). Returns the +3's DSK image or the Pentagon's Beta (TR-DOS) image, depending
  # on the model.
  def disk : Spectrum::Disk::Plus3::Disk | Spectrum::Disk::Beta::BetaDisk?
    fdc.try(&.disk) || beta_fdc.try(&.disk)
  end

  # Removes the inserted disk. No-op when no disk is inserted or the
  # model has no FDC. The FDC's per-drive cylinder is preserved.
  def disk_eject : Nil
    fdc.try(&.disk=(nil))
    beta_fdc.try(&.disk=(nil))
  end

  # Snapshot of FDC-visible state for the disk panel and status icon. Nil when the model has no FDC
  # at all (48k, 128k, +2, +2A). The motor flag drives the status icon's color; current_cyl is shown
  # in the panel. Pentagon's WD1793 doesn't expose a motor concept, so `motor` is always false
  # there.
  def fdc_state : NamedTuple(motor: Bool, current_cyl: UInt8,
    write_protected: Bool, file_name: String?)?
    if drive = fdc
      disk = drive.disk
      {
        motor:           drive.motor_on?,
        current_cyl:     drive.cyl,
        write_protected: disk.try(&.write_protected?) || true,
        file_name:       disk.try(&.file_name),
      }
    elsif beta = beta_fdc
      disk = beta.disk
      {
        motor:           false,
        current_cyl:     beta.track,
        write_protected: disk.try(&.write_protected?) || true,
        file_name:       disk.try(&.file_name),
      }
    end
  end

  # The +3's floppy disk controller, or nil when the model has none (every model except +3). Exposed
  # so the disk panel can query per-sector access state for its heatmap; lighter-weight callers
  # should prefer `fdc_state` for the snapshot it already builds.
  def fdc : Spectrum::Disk::Plus3::Plus3Fdc?
    if ula = @ula.as?(Spectrum::ULA::ULAPlus3)
      ula.fdc
    end
  end

  # The Pentagon's Beta Disk floppy controller, or nil when the model isn't Pentagon. Disk-image
  # loading and the disk-status icon both go through this accessor.
  def beta_fdc : Spectrum::Disk::Beta::BetaFdc?
    if ula = @ula.as?(Spectrum::ULA::ULAPentagon)
      ula.fdc
    else
      @board.try(&.fdc)
    end
  end

  # --- Tape ---

  def tape : Spectrum::Tape::Cassette?
    @ula.tape
  end

  def tape_play : Nil
    @ula.tape.try(&.play(@cpu.tstates))
  end

  def tape_stop : Nil
    @ula.tape.try(&.playing=(false))
  end

  # Reads `count` bytes from CPU-visible memory starting at `addr`. Routes through the bus so
  # contention/paging behave exactly like the CPU sees. Useful for headless tools that want to
  # inspect a custom loader after it has unpacked itself into RAM.
  def read_memory(addr : UInt16, count : Int32) : Bytes
    bytes = Bytes.new(count)
    count.times do |i|
      bytes[i] = @memory.read((addr.to_i32 + i).to_u16)
    end
    bytes
  end

  # Returns the next *count* pulses ahead of the current tape cursor as
  # `(duration_tstates, level)` pairs. Useful when comparing what the
  # loader is about to see against the spec for pilot/sync/data timing.
  def tape_pulses_ahead(count : Int32) : Array({Int64, Bool})
    result = [] of {Int64, Bool}
    return result unless tape = @ula.tape
    pulses = tape.pulses
    levels = tape.pulse_levels
    base = tape.pulse_index
    count.times do |i|
      idx = base + i
      break if idx >= pulses.size
      result << {pulses[idx], levels[idx]}
    end
    result
  end

  # Drives the ROM to `LOAD ""` and starts the tape playing. Single
  # entry point for headless tape tests so we don't litter every test
  # script with bespoke keyboard sequences.
  #
  # 48K: types the keyword `LOAD` (J), the two `"` symbols (SymShift+P
  # twice), then ENTER. 128K: presses ENTER on the boot menu (default
  # selection is "Tape Loader"), which boots into 48K BASIC and runs
  # `LOAD ""`.
  #
  # The caller is responsible for `load_file`-ing the tape first; this
  # method assumes a tape is already attached.
  def auto_load_tape(boot_frames : Int32 = 280, hold_frames : Int32 = 4, gap_frames : Int32 = 12) : Nil
    run_frames(boot_frames)
    if @model == "48k"
      type_key("J", hold_frames, gap_frames)
      type_chord(["SYMBOL", "P"], hold_frames, gap_frames)
      type_chord(["SYMBOL", "P"], hold_frames, gap_frames)
      tape_play
      type_key("ENTER", hold_frames, gap_frames)
    else
      tape_play
      type_key("ENTER", hold_frames, gap_frames)
    end
  end

  # Press → hold → release → settle. The settle phase is what makes the
  # ROM key-debounce code release the previous key before the next one.
  private def type_key(name : String, hold_frames : Int32, gap_frames : Int32) : Nil
    press_key(name)
    run_frames(hold_frames)
    release_key(name)
    run_frames(gap_frames)
  end

  # Presses two or more keys simultaneously (e.g. SYMBOL+P for a quote)
  # and releases them together. Same hold/settle pattern as `type_key`.
  private def type_chord(names : Array(String), hold_frames : Int32, gap_frames : Int32) : Nil
    names.each { |key| press_key(key) }
    run_frames(hold_frames)
    names.each { |key| release_key(key) }
    run_frames(gap_frames)
  end

  # --- Keyboard ---

  # Presses a Spectrum key by name (e.g. "ENTER", "SPACE", "A", "1", "CAPS", "SYMBOL"). Names are
  # case-insensitive. Raises `ArgumentError` for unknown names. Used by headless / scripted runs
  # that need to navigate menus or trigger loader prompts.
  def press_key(name : String) : Nil
    coord = Spectrum::Input::Keys.lookup(name)
    raise ArgumentError.new("Unknown Spectrum key: #{name.inspect}") unless coord
    @ula.key_down(coord[0], coord[1])
  end

  def release_key(name : String) : Nil
    coord = Spectrum::Input::Keys.lookup(name)
    raise ArgumentError.new("Unknown Spectrum key: #{name.inspect}") unless coord
    @ula.key_up(coord[0], coord[1])
  end

  # --- Joystick ---

  # Sets the host-side joystick state and refreshes every enabled interface type. Used by escript
  # ('joy-down' / 'joy-up') and by tests so headless callers don't need a GLFW window. `enable` lets
  # the caller flip on a specific interface (e.g., Kempston-only) without going through the GUI
  # panel.
  def joystick_set(*, up : Bool = false, down : Bool = false,
                   left : Bool = false, right : Bool = false,
                   fire : Bool = false) : Nil
    joystick.update(Spectrum::Input::Joystick::HostInput.new(
      up: up, down: down, left: left, right: right, fire: fire))
  end

  def joystick_enable(*types : Spectrum::Input::Joystick::Type) : Nil
    joystick.enabled = types.to_a
  end

  # --- Reset ---

  def reset : Nil
    self.spec256 = nil
    self.ulax = nil
    if board = @board
      board.reset
    else
      @cpu.reset
    end
    @ula_frame_boundary = 0_i64
    @rzx_last_int_m1 = 0_u64
  end

  # --- Diagnostics ---

  # Tape state useful for debugging loaders (Speedlock & friends). Returns nil when no tape is
  # attached. `tape_trace_stalled` is true when the CPU has not read port 0xFE for >100ms while the
  # tape is playing - a near-certain sign the loader has crashed or jumped to an error path.
  def tape_state : NamedTuple(
    playing: Bool,
    pulse_index: Int32,
    pulse_count: Int32,
    level: Bool,
    finished: Bool,
    segment_index: Int32,
    segment_name: String,
    block_type: UInt8,
    current_pulse_duration: Int64,
    tstates_into_pulse: Int64,
    recent_pulses: Array(Int64),
    tape_trace_stalled: Bool)?
    t = @ula.tape
    return unless t

    pi = t.pulse_index
    pulses = t.pulses
    cur_dur = pi < pulses.size ? pulses[pi] : 0_i64
    into = @cpu.tstates - t.pulse_start_tstates

    seg_idx = t.current_segment_index
    seg_name = ""
    block_type = 0_u8
    if seg_idx >= 0 && seg_idx < t.segments.size
      seg = t.segments[seg_idx]
      seg_name = seg.name
      block_type = seg.block_type
    end

    # Last 16 pulse durations leading up to the cursor - pilot tones, sync,
    # data bits all show up clearly here.
    lo = (pi - 15).clamp(0, pulses.size)
    hi = (pi + 1).clamp(0, pulses.size)
    recent = pulses[lo, hi - lo].to_a

    {
      playing:                t.playing?,
      pulse_index:            pi,
      pulse_count:            pulses.size,
      level:                  t.level?,
      finished:               t.finished?,
      segment_index:          seg_idx,
      segment_name:           seg_name,
      block_type:             block_type,
      current_pulse_duration: cur_dur,
      tstates_into_pulse:     into,
      recent_pulses:          recent,
      tape_trace_stalled:     @tape_trace.enabled? && t.playing? && @tape_trace.stalled?(@cpu.tstates),
    }
  end

  # ULA state - beam position, border, beeper, current frame T-state.
  def ula_state : NamedTuple(
    border_color: UInt8,
    beeper_level: UInt8,
    frame_tstate: Int32,
    scanline: Int32,
    scanline_col: Int32,
    in_display_area: Bool,
    flash_state: Bool)
    line_t = @ula.line_tstates
    display_start = @ula.display_start_tstate
    rel = (@cpu.tstates - @ula_frame_boundary).to_i32
    rel = 0 if rel < 0
    scanline = rel // line_t
    col = rel % line_t
    in_display = rel >= display_start && scanline < (display_start // line_t + 192)

    {
      border_color:    @ula.border_color,
      beeper_level:    @ula.beeper_level,
      frame_tstate:    rel,
      scanline:        scanline,
      scanline_col:    col,
      in_display_area: in_display,
      flash_state:     @ula.flash_state?,
    }
  end

  # 128K paging state - nil for 48K models. Derived from the 0x7FFD register.
  def paging_state : NamedTuple(
    rom_bank: UInt8,
    slot3_page: UInt8,
    screen_page: UInt8,
    paging_locked: Bool,
    port_7ffd: UInt8)?
    return unless m128 = @mem128k
    p = m128.port_7ffd
    {
      rom_bank:      (p & 0x10) != 0 ? 1_u8 : 0_u8,
      slot3_page:    p & 0x07,
      screen_page:   m128.screen_page,
      paging_locked: (p & 0x20) != 0,
      port_7ffd:     p,
    }
  end
end
