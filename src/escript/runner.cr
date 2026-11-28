# Drives `Api::TellyPeppr` from a parsed `Script`. Owns:
#
# - Header application (machine, snapshot/tape/floppy/betadisk,
#   trace-tape, stop-at-pc).
# - The event firing loop (compares cpu.tstates against the next event's
#   anchor and fires when due).
# - Pending key releases for `press` events (queued at firing time and
#   drained on subsequent ticks).
#
# Two entry points:
#
# - `run_headless(script)` builds the emulator, drives it to completion,
#   writes trace files, returns an exit code.
# - `Runner.new(script, emu).tick_until_idle` is meant for the GUI run
#   loop: call after each emulated frame; returns a `Status` so the GUI
#   knows when to flip `panels.paused = true`.

require "json"

module Escript
  class Runner
    enum Status
      Running     # at least one event still pending
      Stopped     # explicit `stop` event fired
      StoppedAtPc # `stop-at-pc` matched
      Done        # all events fired, no `stop` (GUI mode only)
    end

    getter status : Status = Status::Running
    getter triggered_pc : UInt16? = nil

    @event_idx : Int32 = 0
    @pending_releases : Array({Int64, Array(String)}) = [] of {Int64, Array(String)}
    # Latched joystick host state. Each joy-down/joy-up flips one direction; we drive the subsystem
    # with the current snapshot so multiple directions can be held simultaneously.
    @joy_state : Spectrum::Input::Joystick::HostInput = Spectrum::Input::Joystick::HostInput.new
    # Sink for output verbs that target "-" (stdout). Defaults to the
    # process STDOUT; headless callers and tests can override.
    @stdout : IO = STDOUT

    def initialize(@script : Script, @emu : Api::TellyPeppr)
    end

    # Build a fresh emulator from a script's header (machine, plus any
    # snapshot/tape/floppy/betadisk paths), apply trace-tape, and return
    # the emulator. Caller may then construct a Runner to drive events.
    def self.build_emulator(script : Script) : Api::TellyPeppr
      emu = Api::TellyPeppr.new(script.machine)
      if path = script.snapshot_path
        emu.load_file(path)
      end
      if path = script.tape_path
        emu.load_file(path)
      end
      if path = script.floppy_path
        emu.load_file(path)
      end
      if path = script.betadisk_path
        emu.load_file(path)
      end
      if script.trace_tape?
        emu.tape_trace.enabled = true
      end
      emu
    end

    # Drive the script to completion in headless mode. Returns 0 on success,
    # non-zero on failure. Writes trace files at the end if requested.
    def self.run_headless(script : Script, stderr : IO = STDERR, stdout : IO = STDOUT) : Int32
      emu = build_emulator(script)
      # Preserve real-time pulse playback in headless runs so timing-sensitive
      # specs and traces can't be silently masked by the ROM trap. Multi-load
      # demos that need the trap's auto-play/auto-stop policy can opt in with
      # ESCRIPT_TAPE_TRAPS=1.
      emu.tape_traps_enabled = ENV["ESCRIPT_TAPE_TRAPS"]? == "1"
      runner = new(script, emu)
      runner.stdout = stdout
      runner.run_headless_loop(stderr)
    end

    protected setter stdout : IO

    protected def run_headless_loop(stderr : IO) : Int32
      frame_tstates = @script.frame_tstates
      stop_at_pcs = @script.stop_at_pcs
      loop do
        tick_due_events
        case @status
        when .stopped?, .stopped_at_pc?, .done?
          break
        end
        # Determine how far to advance.
        target_tstates = next_target_tstates
        delta = target_tstates - @emu.cpu.tstates
        if delta <= 0
          # Already at or past target - loop again to fire it.
          next
        end
        frames_to_run = (delta // frame_tstates).to_i32 + 1
        if !stop_at_pcs.empty?
          hit = @emu.run_frames_until_pc(frames_to_run, stop_at_pcs)
          if hit
            stop_at_pc(hit)
            break
          end
        else
          frames_to_run.times { @emu.run_frame }
        end
      end
      write_trace_outputs(stderr)
      report_termination(stderr)
      0
    rescue ex : ParseError
      stderr.puts ex.message
      2
    rescue ex : Exception
      stderr.puts "escript: #{ex.message}"
      2
    end

    # Computes the T-state at which the next pending action (event or
    # release) is due. Used to decide how many frames to advance.
    private def next_target_tstates : Int64
      candidates = [] of Int64
      if @event_idx < @script.events.size
        candidates << @script.events[@event_idx].tstates
      end
      if !@pending_releases.empty?
        candidates << @pending_releases[0][0]
      end
      raise "next_target_tstates with nothing pending" if candidates.empty?
      candidates.min
    end

    # GUI integration: call once per emulated frame after the frame runs. Fires any due events /
    # releases and returns the new status. Caller should pause the CPU when status leaves `Running`.
    def tick_due_events : Status
      drain_pending_releases
      while @event_idx < @script.events.size && @emu.cpu.tstates >= @script.events[@event_idx].tstates
        ev = @script.events[@event_idx]
        @event_idx += 1
        fire(ev)
        if ev.kind == Event::Kind::Stop
          @status = Status::Stopped
          return @status
        end
      end
      drain_pending_releases
      if @status == Status::Running && @event_idx >= @script.events.size && @pending_releases.empty?
        # No more pending actions. In headless this is an error if there
        # was no Stop, but the parser prevents that. In GUI it's `Done`.
        @status = Status::Done unless @script.has_unconditional_stop?
      end
      # GUI-mode stop-at-pc check (frame-boundary granularity).
      if @status == Status::Running && !@script.stop_at_pcs.empty? && @script.stop_at_pcs.includes?(@emu.cpu.pc)
        stop_at_pc(@emu.cpu.pc)
      end
      @status
    end

    # Records the `stop-at-pc` hit and writes the optional `save-snapshot=` snapshot at this exact
    # instruction. Remaining timetable events never fire after a hit, so the save cannot be a
    # regular event.
    private def stop_at_pc(pc : UInt16) : Nil
      @triggered_pc = pc
      @status = Status::StoppedAtPc
      if path = @script.stop_at_pc_save_snapshot
        write_stop_snapshot(path)
      end
    end

    # The parser only lets .z80, .sna and .szx through, so the extension picks the format.
    private def write_stop_snapshot(path : String) : Nil
      case File.extname(path).downcase
      when ".z80" then write_save_z80(path)
      when ".sna" then @emu.save_sna(path)
      when ".szx" then @emu.save_state(path)
      end
    end

    private def drain_pending_releases : Nil
      while !@pending_releases.empty? && @pending_releases[0][0] <= @emu.cpu.tstates
        _, keys = @pending_releases.shift
        keys.each { |k| @emu.release_key(k) }
      end
    end

    # ameba:disable Metrics/CyclomaticComplexity
    private def fire(ev : Event) : Nil
      case ev.kind
      when Event::Kind::KeyDown      then ev.keys!.each { |k| @emu.press_key(k) }
      when Event::Kind::KeyUp        then ev.keys!.each { |k| @emu.release_key(k) }
      when Event::Kind::Press        then fire_press(ev)
      when Event::Kind::TapePlay     then @emu.tape_play
      when Event::Kind::TapeStop     then @emu.tape_stop
      when Event::Kind::SaveSnapshot then write_snapshot(ev.path!)
      when Event::Kind::SaveZ80      then write_save_z80(ev.path!)
      when Event::Kind::DumpMem      then write_dump_mem(ev.addr!, ev.length!, ev.path!)
      when Event::Kind::DumpScreen   then write_dump_screen(ev)
      when Event::Kind::Disasm       then write_disasm(ev.addr!, ev.count!, ev.path!)
      when Event::Kind::Stop         then nil # handled by caller
      when Event::Kind::JoyDown      then fire_joy(ev.joy_direction!, true)
      when Event::Kind::JoyUp        then fire_joy(ev.joy_direction!, false)
      end
    end

    private def fire_joy(dir : Event::JoyDirection, held : Bool) : Nil
      case dir
      when .up?    then @joy_state.up = held
      when .down?  then @joy_state.down = held
      when .left?  then @joy_state.left = held
      when .right? then @joy_state.right = held
      when .fire?  then @joy_state.fire = held
      end
      @emu.joystick.update(@joy_state)
    end

    private def fire_press(ev : Event) : Nil
      keys = ev.keys!
      keys.each { |k| @emu.press_key(k) }
      release_at = @emu.cpu.tstates + ev.hold_tstates!
      insert_release(release_at, keys)
    end

    private def insert_release(at : Int64, keys : Array(String)) : Nil
      idx = @pending_releases.bsearch_index { |entry, _| entry[0] >= at } || @pending_releases.size
      @pending_releases.insert(idx, {at, keys})
    end

    # Opens *path* for writing and yields the IO. The literal path "-" routes output to STDOUT
    # instead of opening a file - this lets escripts be used as piped smoke tests / golden-file
    # inputs without leaving temp files behind. STDOUT is intentionally not closed.
    private def with_output(path : String, & : IO -> _) : Nil
      if path == "-"
        yield @stdout
        @stdout.flush
      else
        File.open(path, "w") { |io| yield io }
      end
    end

    private def write_snapshot(path : String) : Nil
      with_output(path) { |io| Runner.snapshot_to_json(@emu, io) }
    end

    # Save the current state as a .z80 snapshot for cross-emulator
    # comparison. Dispatches by emulator model: 48K, 128K, +2, +2A, +3,
    # Pentagon all supported.
    private def write_save_z80(path : String) : Nil
      ula = @emu.ula
      mem = @emu.cpu.memory
      ay = ula.responds_to?(:ay) ? ula.ay : nil
      Spectrum::Snapshot::Z80File.save(path, @emu.cpu, ula.border_color, @emu.model,
        memory48k: mem.as?(Spectrum::Memory::Memory48K),
        memory128k: mem.as?(Spectrum::Memory::Memory128K),
        ay: ay)
    end

    private def write_dump_mem(addr : UInt16, length : Int32, path : String) : Nil
      bytes = @emu.read_memory_bytes(addr, length)
      with_output(path, &.write(bytes))
    end

    private def write_dump_screen(ev : Event) : Nil
      @emu.export_png(ev.path!, scale: ev.scale || 1,
        border_mode: ev.border_mode, blend: ev.blend?)
    end

    private def write_disasm(addr : UInt16, count : Int32, path : String) : Nil
      with_output(path) do |io|
        addr16 = addr
        count.times do
          decoded = Z80::Disasm.at(@emu.cpu.memory, addr16)
          bytes_hex = decoded.bytes.map(&.to_s(16).rjust(2, '0')).join(' ')
          io.printf("$%04X  %-12s  %s\n", addr16, bytes_hex, decoded.mnemonic)
          addr16 = (addr16.to_i32 + decoded.length).to_u16
        end
      end
    end

    # Serializes Api::TellyPeppr#snapshot to JSON. Mirrors the format the old --snapshot-out flag
    # produced so existing consumers (tools_dev/dev/snap_diff.cr) keep working without changes.
    def self.snapshot_to_json(emu : Api::TellyPeppr, io : IO) : Nil
      snap = emu.snapshot
      io.puts "{"
      io.puts %(  "model": #{snap[:model].to_json},)
      io.puts %(  "tstates": #{snap[:tstates]},)
      cpu = snap[:cpu]
      io.puts %(  "cpu": {)
      io.puts %(    "pc": #{cpu[:pc]}, "sp": #{cpu[:sp]}, "ix": #{cpu[:ix]}, "iy": #{cpu[:iy]},)
      io.puts %(    "af": #{cpu[:af]}, "bc": #{cpu[:bc]}, "de": #{cpu[:de]}, "hl": #{cpu[:hl]},)
      io.puts %(    "af_": #{cpu[:af_]}, "bc_": #{cpu[:bc_]}, "de_": #{cpu[:de_]}, "hl_": #{cpu[:hl_]},)
      io.puts %(    "i": #{cpu[:i]}, "r": #{cpu[:r]},)
      io.puts %(    "iff1": #{cpu[:iff1]}, "iff2": #{cpu[:iff2]}, "im": #{cpu[:im]}, "halted": #{cpu[:halted]})
      io.puts %(  },)
      io.puts %(  "sysvars": [)
      snap[:sysvars].each_with_index do |entry, idx|
        name, addr, value, comment = entry
        sep = idx == snap[:sysvars].size - 1 ? "" : ","
        io.print %(    {"name": #{name.to_json}, "addr": #{addr}, )
        io.puts %("value": #{value}, "comment": #{comment.to_json}}#{sep})
      end
      io.puts %(  ],)
      if t = snap[:tape]
        io.print %(  "tape": {"playing": #{t[:playing]}, "pulse_index": #{t[:pulse_index]}, )
        io.print %("pulse_count": #{t[:pulse_count]}, "segment_index": #{t[:segment_index]}, )
        io.puts %("segment_name": #{t[:segment_name].to_json}},)
      else
        io.puts %(  "tape": null,)
      end
      if p = snap[:paging]
        io.print %(  "paging": {"port_7ffd": #{p[:port_7ffd]}, "port_1ffd": #{p[:port_1ffd]}, )
        io.puts %("locked": #{p[:locked]}, "screen_page": #{p[:screen_page]}})
      else
        io.puts %(  "paging": null)
      end
      io.puts "}"
    end

    private def write_trace_outputs(stderr : IO) : Nil
      return unless @script.trace_tape?
      stderr.puts @emu.tape_trace.summary
      if path = @script.trace_tape_ear_out
        File.open(path, "w") do |io|
          io.puts "tstates\tear_high\tpulse_index\tpulse_total\tpulse_duration\tpulse_elapsed\tpc"
          @emu.tape_trace.ear_samples.each do |sample|
            io.print "#{sample.tstates}\t#{sample.ear_high ? 1 : 0}\t"
            io.print "#{sample.pulse_index}\t#{sample.pulse_total}\t"
            io.puts "#{sample.pulse_duration}\t#{sample.pulse_elapsed}\t#{sample.pc}"
          end
        end
        stderr.puts "Wrote EAR trace: #{path} (#{@emu.tape_trace.ear_samples.size} samples)"
      end
      if path = @script.trace_tape_pc_out
        File.open(path, "w") do |io|
          io.puts "tstates\tpc"
          @emu.tape_trace.pc_samples.each do |sample|
            io.puts "#{sample.tstates}\t#{sample.pc}"
          end
        end
        stderr.puts "Wrote PC trace: #{path} (#{@emu.tape_trace.pc_samples.size} samples)"
      end
    end

    private def report_termination(stderr : IO) : Nil
      case @status
      when Status::Stopped
        stderr.puts "Stopped at T=#{@emu.cpu.tstates} (script 'stop')."
      when Status::StoppedAtPc
        pc = @triggered_pc
        if pc
          stderr.puts "Stopped at PC=$#{pc.to_s(16).rjust(4, '0').upcase} T=#{@emu.cpu.tstates} (stop-at-pc)."
        end
      when Status::Done
        stderr.puts "Done at T=#{@emu.cpu.tstates}."
      end
    end
  end
end
