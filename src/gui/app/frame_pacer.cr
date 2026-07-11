# Frame pacing: wall-clock sleep-based scheduling for the emulation loop.
#
# Two modes:
#   - Normal (pace_frame): sleep to a per-frame deadline derived from the machine's CPU clock
#     and the user's target speed percentage. Cumulative error is bounded by snap-forward.
#   - Turbo (pace_to_gui_deadline): keep the outer loop at ~60 Hz wall clock so the GUI stays
#     responsive while the emulator runs flat-out in inner bursts.

class Gui::App
  private def compute_frame_period(base_ns : Int64, target_pct : Float32) : Time::Span
    pct = target_pct.clamp(1.0_f32, 10_000.0_f32)
    ns = (base_ns.to_f64 * 100.0 / pct.to_f64).to_i64
    Time::Span.new(nanoseconds: ns)
  end

  # `@speed_frames` is bumped at the per-emulator-frame call sites in the
  # burst loop, so this just samples the running count once per
  # `SPEED_SAMPLE_WINDOW` and turns it into a multiplier.
  private def update_speed_multiplier : Nil
    elapsed = Time.instant - @speed_sample_at
    return if elapsed < SPEED_SAMPLE_WINDOW
    fps = @speed_frames.to_f32 * 1_000_000_000_f32 / elapsed.total_nanoseconds.to_f32
    @panels.speed_multiplier = fps / 50_f32
    @speed_frames = 0
    @speed_sample_at = Time.instant
  end

  # Frame pacing driven by the emulated machine's CPU clock. Sleeps until
  # the wall-clock instant this frame is *due* (`@next_frame_at`), then
  # advances the schedule by exactly one frame period - so cumulative
  # error doesn't drift even when individual sleeps overshoot.
  #
  # If the host falls more than CATCH_UP_LIMIT_FRAMES behind (turbo
  # ending, a long pause, GC, host hitch), the schedule snaps to "now"
  # so we don't burn through queued frames trying to catch up.
  private def pace_frame : Nil
    now = Time.instant
    behind = now - @next_frame_at
    if behind > @frame_period * CATCH_UP_LIMIT_FRAMES
      @next_frame_at = now + @frame_period
      return
    end

    if now < @next_frame_at
      remaining = @next_frame_at - now
      # Coarse sleep for the bulk; busy-wait the final sub-millisecond because Crystal's sleep is
      # only ~1 ms accurate - too coarse for the audio queue setpoint at 50 Hz frames.
      coarse_ms = remaining.total_milliseconds.to_i64 - 1
      sleep(Time::Span.new(nanoseconds: coarse_ms * 1_000_000_i64)) if coarse_ms > 0
      while Time.instant < @next_frame_at
        # Spin the final sub-millisecond.
      end
    end

    @next_frame_at += @frame_period
  end

  # Wall-clock pacing for turbo (and any future burst-mode caller). Sleeps to
  # `@next_gui_at` so the outer loop iterates at ~60 Hz wall regardless of how
  # fast the emulator is running inside the burst. Snaps the deadline forward
  # if we've fallen behind by more than one period, matching `pace_frame`'s
  # catch-up behaviour.
  private def pace_to_gui_deadline : Nil
    now = Time.instant
    if (now - @next_gui_at) > TURBO_GUI_PERIOD
      @next_gui_at = now + TURBO_GUI_PERIOD
      return
    end

    if now < @next_gui_at
      remaining = @next_gui_at - now
      coarse_ms = remaining.total_milliseconds.to_i64 - 1
      sleep(Time::Span.new(nanoseconds: coarse_ms * 1_000_000_i64)) if coarse_ms > 0
      while Time.instant < @next_gui_at
        # Spin the final sub-millisecond.
      end
    end

    @next_gui_at += TURBO_GUI_PERIOD
  end
end
