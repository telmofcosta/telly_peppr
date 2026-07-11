# Tape-loader debugging telemetry.
#
# Collects what the Z80 sees on port 0xFE (the EAR signal a custom loader
# decodes) and what it writes to it (border colour stripes most loaders
# draw to indicate progress). Lets you reconstruct the loader's view of
# the tape from outside, diff against a known-good reference, and pin down
# *which* T-state the loader gave up at when a tape fails to load.
#
# The trace is intentionally simple: append-only arrays of samples capped
# at `max_samples` so a long-running session can't blow the heap. Disabled
# by default - enable explicitly via `Api::TapeTrace#enabled = true` (or
# the `trace-tape` directive in a .escript) before the load you want to
# inspect.
#
# Wired up in `Api::TellyPeppr#install_debugger_hooks`: every port-0xFE read
# pushes an `EarSample`; every port-0xFE write pushes a `BorderEvent`. PC
# heat-mapping derives from the EAR samples (they're where the loader
# actually spins, so they're a good proxy for where it spends time).
class Api::TapeTrace
  # One observation of port 0xFE bit 6 by the CPU. `pulse_index` and `pulse_elapsed` are taken at
  # the moment of the IN: comparing them across samples shows whether the loader's edge-detect loop
  # is reading *during* a pulse or *across* a boundary.
  record EarSample,
    tstates : Int64,        # CPU T-state when IN A,(0xFE) executed
    ear_high : Bool,        # bit 6 of the returned byte (true = 0x40 set)
    pulse_index : Int32,    # current tape pulse cursor
    pulse_total : Int32,    # total pulses in the tape
    pulse_duration : Int64, # duration of the pulse the cursor is in
    pulse_elapsed : Int64,  # T-states into that pulse
    pc : UInt16             # CPU PC of the IN instruction

  # One write to a ULA port. Captures border colour, MIC (bit 3) and EAR
  # output (bit 4). Stripes are visible in the border-colour field.
  record BorderEvent,
    tstates : Int64,
    color : UInt8,  # bits 0-2 (border)
    mic : Bool,     # bit 3
    ear_out : Bool, # bit 4
    pc : UInt16

  # A periodic PC sample - captures where the CPU is at a fixed memory-read interval, even when the
  # loader has dropped out of its EAR-polling loop. Lets us reconstruct what code runs during a
  # stall gap (decryption routines, anti-tamper checks, frame-locked delays).
  record PcSample,
    tstates : Int64,
    pc : UInt16

  property? enabled : Bool = false

  # Capacity guard. EAR samples can land at >100k/sec when a loader is in
  # its tight edge-detect loop; cap to keep memory bounded.
  property max_samples : Int32 = 5_000_000

  getter ear_samples : Array(EarSample) = [] of EarSample
  getter border_events : Array(BorderEvent) = [] of BorderEvent
  getter pc_samples : Array(PcSample) = [] of PcSample

  # Memory-read counter; PC samples every `pc_sample_modulo` reads. The default (~512) gives ~6
  # samples per scanline at typical Z80 throughput, enough to follow control flow but cheap. Set to
  # 0 to disable PC sampling entirely.
  property pc_sample_modulo : UInt32 = 512_u32
  @pc_sample_counter : UInt32 = 0_u32

  # Last T-state at which an EAR read happened. The stall watchdog uses this to detect "loader hung"
  # - a real loader pings EAR continuously, so a long gap means something's gone wrong.
  getter last_ear_tstates : Int64 = 0_i64

  def reset : Nil
    @ear_samples.clear
    @border_events.clear
    @pc_samples.clear
    @last_ear_tstates = 0_i64
    @pc_sample_counter = 0_u32
  end

  # Called on every memory read while tracing is enabled. Records a PC
  # sample once per `pc_sample_modulo` reads. Hot, so the body is kept
  # tight: counter increment + modulo + push.
  def maybe_sample_pc(tstates : Int64, pc : UInt16) : Nil
    return if @pc_sample_modulo == 0_u32
    @pc_sample_counter &+= 1_u32
    return unless @pc_sample_counter % @pc_sample_modulo == 0_u32
    return if @pc_samples.size >= @max_samples
    @pc_samples << PcSample.new(tstates, pc)
  end

  # Append an EAR sample, respecting the capacity cap and updating the stall-watchdog timestamp.
  def record_ear_read(sample : EarSample) : Nil
    @last_ear_tstates = sample.tstates
    return if @ear_samples.size >= @max_samples
    @ear_samples << sample
  end

  def record_border_event(event : BorderEvent) : Nil
    return if @border_events.size >= @max_samples
    @border_events << event
  end

  # True when no EAR read has happened in the last `threshold_tstates`.
  # Default ~100ms (350k T-states) - well past any normal edge-detect
  # gap. Returns false if no samples have been recorded yet.
  def stalled?(now : Int64, threshold_tstates : Int64 = 350_000_i64) : Bool
    return false if @last_ear_tstates == 0_i64
    (now - @last_ear_tstates) > threshold_tstates
  end

  # PC frequency table built from EAR samples. The hottest PCs are the loader's edge-detect loop;
  # less-hot ones are surrounding scaffolding (timeout counters, sync detection, byte-assembly).
  def pc_histogram : Hash(UInt16, Int64)
    h = Hash(UInt16, Int64).new(0_i64)
    @ear_samples.each { |sample| h[sample.pc] += 1 }
    h
  end

  def hottest_pcs(n : Int32 = 16) : Array({UInt16, Int64})
    pc_histogram.to_a.sort_by { |entry| -entry[1] }.first(n)
  end

  # PC samples inside a T-state window. Use to inspect what code ran during a specific stall gap.
  def pc_samples_in(from_t : Int64, to_t : Int64) : Array(PcSample)
    @pc_samples.select { |sample| sample.tstates >= from_t && sample.tstates < to_t }
  end

  # PC histogram derived from periodic samples (covers the whole run, not
  # just EAR-polling spans like `pc_histogram`).
  def pc_sample_histogram : Hash(UInt16, Int64)
    h = Hash(UInt16, Int64).new(0_i64)
    @pc_samples.each { |sample| h[sample.pc] += 1 }
    h
  end

  # Border colour histogram - useful for confirming the loader is drawing
  # the loading stripes pattern you'd expect.
  def border_color_histogram : Hash(UInt8, Int64)
    h = Hash(UInt8, Int64).new(0_i64)
    @border_events.each { |event| h[event.color] += 1 }
    h
  end

  # Time gaps between consecutive EAR reads larger than `threshold_tstates`. Each entry is
  # `{from_tstates, to_tstates, gap_tstates, pc_at_resume}`. A real loader produces tight, regular
  # gaps; outliers reveal where the loader paused (typically a per-byte computation or a per-block
  # checksum).
  def stall_gaps(threshold_tstates : Int64 = 50_000_i64) : Array({Int64, Int64, Int64, UInt16})
    gaps = [] of {Int64, Int64, Int64, UInt16}
    return gaps if @ear_samples.size < 2
    prev = @ear_samples.first
    @ear_samples.each_with_index do |sample, i|
      next if i == 0
      gap = sample.tstates - prev.tstates
      gaps << {prev.tstates, sample.tstates, gap, sample.pc} if gap > threshold_tstates
      prev = sample
    end
    gaps
  end

  # Compact text summary suitable for stderr / log dump on shutdown.
  def summary : String
    String.build do |io|
      io << "TapeTrace: " << @ear_samples.size << " EAR reads, "
      io << @border_events.size << " border writes\n"
      if !@ear_samples.empty?
        first = @ear_samples.first
        last = @ear_samples.last
        io << "  EAR span: T=" << first.tstates << " .. " << last.tstates
        io << " (" << (last.tstates - first.tstates) << " T-states)\n"
      end
      hot = hottest_pcs(8)
      unless hot.empty?
        io << "  Hottest PCs:\n"
        hot.each do |addr, count|
          io << "    "
          io << "$" << addr.to_s(16).rjust(4, '0').upcase
          io << " - " << count << " hits\n"
        end
      end
      gaps = stall_gaps(200_000_i64)
      unless gaps.empty?
        io << "  Stall gaps (>57ms): " << gaps.size << " total\n"
        gaps.first(5).each do |from_t, to_t, gap, addr|
          io << "    T=" << from_t << " → " << to_t
          io << " (" << gap << " T-states, resumed at PC=$"
          io << addr.to_s(16).rjust(4, '0').upcase << ")\n"
          # Top PCs running during the gap.
          gap_pcs = pc_samples_in(from_t, to_t)
          unless gap_pcs.empty?
            gap_hist = Hash(UInt16, Int64).new(0_i64)
            gap_pcs.each { |sample| gap_hist[sample.pc] += 1 }
            top = gap_hist.to_a.sort_by { |entry| -entry[1] }.first(5)
            io << "      During gap, PCs:"
            top.each do |addr2, count|
              io << " $" << addr2.to_s(16).rjust(4, '0').upcase
              io << "×" << count
            end
            io << "\n"
          end
        end
      end
      bh = border_color_histogram
      unless bh.empty?
        io << "  Border colours seen: "
        bh.to_a.sort_by { |entry| entry[0] }.each do |color, count|
          io << color << "×" << count << " "
        end
        io << "\n"
      end
    end
  end
end
