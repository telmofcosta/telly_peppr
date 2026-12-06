# Machine switching: replace @emu with a fresh emulator of the given model.
#
# Also builds a new renderer (composite FBO geometry is per-machine) and
# applies speed changes when the user adjusts the target percentage.

class Gui::App
  # Replace @emu with a fresh emulator of the given model. Caller is responsible for re-deriving
  # cached locals (cpu, ula, frame_tstates, ula_frame_boundary) and resetting frame pacing.
  # Breakpoints and other emu-owned state are dropped - the user picked a different machine, which
  # is a full reset. The currently inserted tape is carried over so the user doesn't have to reload
  # it.
  private def switch_machine(model : String) : Nil
    tape = @emu.tape
    @emu = Api::TellyPeppr.new(model, @emu.roms_dir)
    @emu.ula.tape = tape
    LibGLFW.set_window_title(@window, Gui::Strings::Machine.display_name(@emu.model).to_unsafe)
    # The composite framebuffer geometry (top/bottom border line counts)
    # is per-machine - see Spectrum::ULA::ULA48K#composite_dims - so the FBO
    # and inner-quad VBO have to be rebuilt whenever the machine changes.
    @renderer.cleanup
    @renderer = build_renderer_for(@emu.ula)
  end

  # Auto-start background recording on a trigger event, if that trigger is
  # enabled and nothing is recording yet. `:start` fires once at launch;
  # `:reset` fires after a fresh emulator from a machine change / hard reset.
  # (The tape-end trigger uses restart_recording directly.) No-op during
  # rewind or RZX playback.
  private def autostart_recording(trigger : Symbol) : Nil
    return if @emu.rewinding? || @emu.recording? || @emu.rzx_player
    enabled = case trigger
              when :start then @panels.record_on_start?
              when :reset then @panels.record_on_reset?
              else             false
              end
    @emu.start_recording if enabled
  end

  # Apply a manual recording transport request from the Recording window.
  # Skipped mid-rewind so we never swap the IO bus out from under a scrub.
  private def service_recording_transport : Nil
    action = @panels.consume_recording_action
    return if action.nil? || @emu.rewinding?
    case action
    when :start   then @emu.start_recording
    when :stop    then @emu.stop_recording
    when :restart then @emu.restart_recording
    end
  end

  # Fire the record-on-tape-end trigger: when a tape falls from playing to
  # stopped *and* has reached its end, (re)start a fresh recording so the
  # capture begins at the gameplay, not the load.
  private def maybe_record_on_tape_end : Nil
    tape = @emu.tape
    playing = tape.try(&.playing?) || false
    if @rec_tape_was_playing && !playing && tape && tape.finished? &&
       @panels.record_on_tape_end? && !@emu.rewinding?
      @emu.restart_recording
    end
    @rec_tape_was_playing = playing
  end

  # The composite geometry on screen: the machine's own, the 640x480 ZX-Poly
  # picture, or the 352x256 ULAX raster (border included) while a ULAX picture
  # is shown.
  private def display_dims(ula : Spectrum::ULA::ULA48K)
    dims = ula.composite_dims
    if ula.is_a?(Spectrum::ULA::ULAZxPoly)
      k = Spectrum::ULA::ULAZxPoly::SCALE
      return dims.merge(width: dims[:width] * k, height: dims[:height] * k,
        border_x: dims[:border_x] * k, border_top: dims[:border_top] * k,
        border_bottom: dims[:border_bottom] * k)
    end
    return dims unless @ulax_display
    dims.merge(width: Spectrum::Ulax::Vram::RASTER_W, height: Spectrum::Ulax::Vram::RASTER_H,
      border_x: Spectrum::Ulax::Vram::PAPER_X, border_top: Spectrum::Ulax::Vram::PAPER_Y,
      border_bottom: Spectrum::Ulax::Vram::PAPER_Y)
  end

  private def build_renderer_for(ula : Spectrum::ULA::ULA48K) : Gui::Renderer
    dims = display_dims(ula)
    Gui::Renderer.new(INNER_W, INNER_H,
      dims[:width], dims[:height], dims[:border_x], dims[:border_top])
  end

  private def apply_speed_change(target_pct : Float32) : Nil
    return if target_pct == @applied_target_pct
    @applied_target_pct = target_pct
    @frame_period = compute_frame_period(@base_ns_per_frame, target_pct)
    # Snap the schedule fresh so a slower target doesn't make pace_frame
    # race against the old, sooner deadline and skip its sleep.
    @next_frame_at = Time.instant + @frame_period
  end
end
