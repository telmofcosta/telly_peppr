# Audio queue management and drift correction.
#
# queue_audio_frame mixes one emulator frame and pushes it to the audio device.
# update_audio_correction implements a slow P controller that nudges the
# effective sample rate to keep the ring buffer near the setpoint, compensating
# for host-clock crystal mismatch without audible pitch shift.

class Gui::App
  private def queue_audio_frame(ula : Spectrum::ULA::ULA48K, frame_tstates : Int64) : Nil
    update_audio_correction
    effective_rate = SAMPLE_RATE + @audio_correction_hz
    samples = @audio_pipeline.queue(ula, frame_tstates, @panels.audio_speed_mode,
      @panels.target_speed_pct, effective_rate)
    capture_rewind_audio(samples) if samples
  end

  # Retain this frame's mixed PCM (keyed by recorded frame index) so rewind
  # can replay it backward. No-op unless recording. The strategy buffer is
  # reused next frame, so we copy. A back index >= this frame's index means
  # the recorder was (re)started - drop the stale session's audio.
  private def capture_rewind_audio(samples : Slice(Float32)) : Nil
    return unless @emu.recording?
    idx = @emu.recording_frame_count - 1
    return if idx < 0
    ring = @rewind_pcm
    ring.clear if !ring.empty? && ring.last[0] >= idx
    ring.push({idx, samples.to_a})
    while ring.size > REWIND_AUDIO_MAX_FRAMES
      ring.shift
    end
  end

  # Play the rewound-to frame's audio reversed. Playing frames in reverse
  # order, each chunk internally reversed, is an exact time-reversal of the
  # forward waveform. Silent for frames with no retained PCM (turbo gaps or
  # older than the ring window).
  private def queue_rewind_audio : Nil
    return unless @audio.available?
    f = @emu.rewind_frame
    ring = @rewind_pcm
    while !ring.empty? && ring.last[0] > f
      ring.pop
    end
    return if ring.empty? || ring.last[0] != f
    reversed = ring.pop[1].reverse
    @audio.push(reversed.to_unsafe, reversed.size)
  end

  # Slow P controller that drives the audio ring buffer toward AUDIO_QUEUE_SETPOINT_SAMPLES by
  # nudging the effective sample rate passed to the mixer. Runs on a fixed 250 ms cadence; the
  # correction is clamped to +/-AUDIO_CORRECTION_MAX_HZ so the resulting pitch shift stays well below
  # perceptual threshold (~0.1% of 44.1 kHz).
  private def update_audio_correction : Nil
    now = Time.instant
    return if (now - @audio_correction_at).total_milliseconds < AUDIO_CORRECTION_INTERVAL_MS
    @audio_correction_at = now

    queued_samples = @audio.available_samples
    deviation = queued_samples - AUDIO_QUEUE_SETPOINT_SAMPLES
    raw = -(deviation * AUDIO_CORRECTION_GAIN).to_i32
    @audio_correction_hz = raw.clamp(-AUDIO_CORRECTION_MAX_HZ, AUDIO_CORRECTION_MAX_HZ)
  end
end
