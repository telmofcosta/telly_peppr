# Owns the per-frame audio reconciliation pipeline: mix one emulator frame's worth of samples
# from the ULA, run it through the DSP appropriate for the active Spectrum::Audio::SpeedMode, and
# push the result into the device ring. Mode-specific behaviour (and the buffers it needs)
# lives in Spectrum::Audio::SpeedStrategy subclasses; this class is the only piece that touches
# the GUI's audio device. It holds a { mode -> strategy } map and dispatches per frame - the
# dispatch is data, not code. Adding a new mode means adding one enum variant and one strategy
# class, plus the matching branch in the `case ... in` below; the exhaustive match makes the
# compiler refuse to build until that branch exists, so the map can never go out of sync with
# the enum.
class Gui::AudioPipeline
  # @applied_mode tracks the mode that produced the current DSP state so a mode switch resets
  # stale buffers cleanly instead of bleeding across modes (e.g. previous WSOLA tail emitted
  # under drop_frames).
  @applied_mode : Spectrum::Audio::SpeedMode

  @audio : Gui::Audio
  @strategies : Hash(Spectrum::Audio::SpeedMode, Spectrum::Audio::SpeedStrategy)

  # *max_samples_per_frame* sizes the per-strategy mix buffer for one emulator frame at the
  # slowest emulated clock. *skip_fill_samples* is the ring-fill threshold above which the
  # DropFrames strategy skips mixing entirely (so we don't pay the mix cost when the device
  # already has plenty queued).
  def initialize(@audio : Gui::Audio, max_samples_per_frame : Int32, skip_fill_samples : Int32)
    @strategies = Spectrum::Audio::SpeedMode.values.to_h do |mode|
      strategy : Spectrum::Audio::SpeedStrategy = case mode
      in .drop_frames?     then Spectrum::Audio::SpeedStrategy::DropFrames.new(max_samples_per_frame, skip_fill_samples)
      in .rate_compress?   then Spectrum::Audio::SpeedStrategy::RateCompress.new(max_samples_per_frame)
      in .resample_linear? then Spectrum::Audio::SpeedStrategy::ResampleLinear.new(max_samples_per_frame)
      in .wsola?           then Spectrum::Audio::SpeedStrategy::Wsola.new(max_samples_per_frame)
      end
      {mode, strategy}
    end
    @applied_mode = Spectrum::Audio::SpeedMode::DropFrames
  end

  # Mix one emulator frame's audio and push to the device ring. *effective_rate* is the device
  # sample rate with the drift corrector's adjustment already folded in. *speed_pct* is the
  # current user target speed (100.0 = real time). Returns the mixed samples that were pushed
  # (so the caller can retain them for reversed rewind playback), or nil when the frame produced
  # none. The returned slice is a strategy-owned buffer reused next frame - copy it to keep it.
  def queue(ula : Spectrum::ULA::ULA48K, frame_tstates : Int64,
            mode : Spectrum::Audio::SpeedMode, speed_pct : Float32,
            effective_rate : Int32) : Slice(Float32)?
    return nil unless @audio.available?

    if mode != @applied_mode
      @applied_mode = mode
      @strategies.each_value(&.reset)
    end

    ctx = Spectrum::Audio::FrameContext.new(ula, frame_tstates, speed_pct, effective_rate,
      @audio.available_samples)
    if samples = @strategies[mode].process(ctx)
      @audio.push(samples.to_unsafe, samples.size)
      return samples
    end
    nil
  end
end
