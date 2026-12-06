# Rendering: composite framebuffer painting, border-strip rendering, and
# the ImGui + OpenGL draw pipeline.
#
# render_if_needed is the main entry point from the run loop; it calls
# render_spectrum_to_composite (border + inner display) then draws the ImGui
# frame (status bar, dockspace, all panels, GL swap).

class Gui::App
  # Unbinds ImGui 1.92's global sampler so per-texture GL_NEAREST/LINEAR is honored.
  SAMPLER_RESET_CB = ->(_draw_list : Void*, _cmd : Void*) { LibGL.bind_sampler(0_u32, 0_u32) }

  # Run one emulated frame, rendering as the beam advances. Returns the
  # updated ULA frame boundary (T-state at which the next frame begins).
  private def run_emulation_frame(cpu : Z80::CPU, ula : Spectrum::ULA::ULA48K,
                                  ula_frame_boundary : Int64, frame_tstates : Int64) : Int64
    # A snapshot load resets cpu.tstates to a small in-frame value while our
    # boundary still tracks total uptime; resync so we emulate one frame, not
    # the whole session in a single synchronous burst (a multi-second freeze).
    # Normally cpu.tstates ~= ula_frame_boundary at frame start, so this is a
    # no-op until a restore happens.
    ula_frame_boundary = cpu.tstates if cpu.tstates < ula_frame_boundary
    # Anchor frame_start at the canonical boundary so the painter row_start is deterministic (no 1T
    # jitter from instruction-crossing-boundary). See `Api::TellyPeppr#run_frame` for the rationale.
    ula.begin_frame(ula_frame_boundary)
    next_frame_at = ula_frame_boundary + frame_tstates
    int_at = next_frame_at - ula.int_assert_offset_t
    while cpu.tstates < int_at
      cpu.step
      ula.render_up_to_tstates(cpu.tstates)
    end
    cpu.assert_int(ula.int_pulse_t)
    @emu.commit_recording_interrupt
    while cpu.tstates < next_frame_at
      cpu.step
      ula.render_up_to_tstates(cpu.tstates)
    end
    # Background RZX capture. This path (not Api::TellyPeppr#run_frame) is what
    # drives live GUI emulation, so the rewind capture must hook in here too.
    @emu.capture_recording_frame
    ula_frame_boundary + frame_tstates
  end

  # Renders the full Spectrum frame (border + inner) into the composite
  # FBO at native 320x240 resolution. ImGui::Image scales it later to
  # fit the Display window's content area, with integer-snap.
  private def render_spectrum_to_composite(ula : Spectrum::ULA::ULA48K, frame_start_ts : Int64) : Nil
    @emu.spec256_enabled = @panels.spec256_colour?
    @panels.spec256_available = !@emu.spec256.nil?
    @emu.ulax_enabled = @panels.ulax_colour?
    @panels.ulax_available = !@emu.ulax.nil?
    picture = @emu.ulax_picture
    if (picture != nil) != @ulax_display
      @ulax_display = !picture.nil?
      @renderer.cleanup
      @renderer = build_renderer_for(ula)
    end
    if picture
      @renderer.upload_composite(picture.to_unsafe)
      return
    end
    if picture = @emu.zxpoly_picture
      @renderer.upload_composite(picture.to_unsafe)
      return
    end
    paper = @emu.spec256_paper
    if comp = ula.composite_framebuffer
      comp = apply_gigascreen(ula, comp)
      comp = Api::Framebuffer.overlay_paper(ula, comp, paper) if paper
      @renderer.upload_composite(comp.to_unsafe)
      return
    end
    @renderer.upload_inner((paper || ula.framebuffer).to_unsafe)
    @renderer.render_composite do
      paint_border_strips(ula, frame_start_ts)
    end
  end

  # Returns the buffer to upload for the active gigascreen mode. Falls back to the raw
  # composite whenever the required history isn't available yet (warm-up frames) or sizes
  # don't match. See Config::GigascreenMode for what each mode does.
  private def apply_gigascreen(ula : Spectrum::ULA::ULA48K, comp : Bytes) : Bytes
    case @panels.gigascreen_mode
    in Config::GigascreenMode::Off       then comp
    in Config::GigascreenMode::Sliding   then gigascreen_sliding(ula, comp)
    in Config::GigascreenMode::Pair      then gigascreen_pair(ula, comp)
    in Config::GigascreenMode::Interlace then gigascreen_interlace(ula, comp)
    end
  end

  private def gigascreen_sliding(ula : Spectrum::ULA::ULA48K, comp : Bytes) : Bytes
    p1 = ula.previous_composite_framebuffer
    return comp unless p1 && p1.size == comp.size
    dst = ensure_blend_buf(comp.size)
    Api::Framebuffer.blend_into(comp, p1, dst)
    dst
  end

  # Disjoint pairs: on even frames blend (N, N-1); on odd frames repeat the
  # same pair via (N-1, N-2) so the result is held for two frames and each
  # frame feeds exactly one blend (no ghosting; motion updates at 25 Hz).
  private def gigascreen_pair(ula : Spectrum::ULA::ULA48K, comp : Bytes) : Bytes
    p1 = ula.previous_composite_framebuffer
    return comp unless p1 && p1.size == comp.size
    dst = ensure_blend_buf(comp.size)
    if ula.frame_parity == 0
      Api::Framebuffer.blend_into(comp, p1, dst)
    else
      p2 = ula.composite_history_2
      return comp unless p2 && p2.size == comp.size
      Api::Framebuffer.blend_into(p1, p2, dst)
    end
    dst
  end

  # Show one gigascreen phase on even composite rows and the other on odd
  # rows. Even rows always carry the same phase (swapped by frame_parity)
  # so the result is temporally stable -> no flicker, no ghost. Applied at
  # native composite resolution, so it stays aligned at every integer zoom.
  private def gigascreen_interlace(ula : Spectrum::ULA::ULA48K, comp : Bytes) : Bytes
    p1 = ula.previous_composite_framebuffer
    return comp unless p1 && p1.size == comp.size
    row_bytes = ula.composite_dims[:width] * 3
    even_src, odd_src = ula.frame_parity == 0 ? {comp, p1} : {p1, comp}
    dst = ensure_blend_buf(comp.size)
    Api::Framebuffer.interlace_into(even_src, odd_src, dst, row_bytes)
    dst
  end

  private def ensure_blend_buf(size : Int32) : Bytes
    buf = @blend_buf
    if buf.nil? || buf.size != size
      buf = Bytes.new(size)
      @blend_buf = buf
    end
    buf
  end

  # Walks the ULA's T-state-precise border transitions and paints
  # byte-cell-resolution rectangles into the composite FBO so race-the-
  # beam border tricks (multicolour bars, mid-scanline patterns) render
  # correctly.
  #
  # Layout per visible scanline (160 T-states, 320 pixels at 2 px /
  # T-state on 48K/Pentagon, with paper at the centre):
  #
  #   For Pentagon (24T/24T borders):
  #     T-offset   0..23   -> x   0..47   left border (24 T, 48 px)
  #     T-offset  24..151  -> x  48..303  paper area  (128 T, 256 px)
  #     T-offset 152..175  -> x 304..351  right border (24 T, 48 px)
  #   For 48K (16T/16T borders):
  #     T-offset   0..15   -> x   0..31   left border (16 T, 32 px)
  #     T-offset  16..143  -> x  32..287  paper area  (128 T, 256 px)
  #     T-offset 144..159  -> x 288..319  right border (16 T, 32 px)
  #
  # `base_ts` is shifted left_border_lead_t behind the paper-start of
  # the row because real ULA timing scans the left-border pixels at
  # the *end* of the previous scanline counter - but for rendering
  # purposes those pixels belong to the current visible row. The
  # remaining T-states of the 224-T-state line are horizontal retrace
  # + blanking; transitions that fall in that window update the
  # running colour but emit no rectangles (no pixels scanned out).
  #
  # `border_transitions` is populated by out_port_fe and contains
  # `(absolute_tstate, colour)` pairs. The output rectangles are 1 px
  # tall - vertical batching is left to the GPU / future optimisation
  # passes.
  private def paint_border_strips(ula : Spectrum::ULA::ULA48K, frame_start_ts : Int64) : Nil
    dims = ula.composite_dims
    composite_w = dims[:width]
    composite_h = dims[:height]
    border_top = dims[:border_top]
    left_border_lead_t = dims[:left_border_lead_t].to_i64
    visible_window_t = dims[:visible_window_t].to_i64
    line_t = ula.line_tstates.to_i64
    first_row_line = ula.display_start_tstate.to_i64 // line_t - border_top
    base_ts = frame_start_ts + first_row_line * line_t - left_border_lead_t

    transitions = ula.border_transitions
    t_idx = 0
    cur_color = ula.frame_border_start

    # Fast-forward past transitions before the first visible pixel - they
    # only shift cur_color, no rectangles to emit.
    while t_idx < transitions.size && transitions[t_idx][0] < base_ts
      cur_color = transitions[t_idx][1]
      t_idx += 1
    end

    composite_h.times do |y|
      row_start = base_ts + y * line_t
      row_visible_end = row_start + visible_window_t
      next_row_start = row_start + line_t
      segment_x = 0
      # Color held by the beam at the end of the visible window. The painter uses this for the
      # trailing fill, while `cur_color` continues to absorb non-visible transitions (HSYNC area) so
      # the NEXT row's carry-over is correct.
      trailing_color = cur_color

      while t_idx < transitions.size && transitions[t_idx][0] < next_row_start
        t, new_color = transitions[t_idx]
        if t < row_visible_end
          next_x = ((t - row_start).to_i32) * 2
          next_x = 0 if next_x < 0
          next_x = composite_w if next_x > composite_w
          if next_x > segment_x
            rgb = Spectrum::ULA::ULA48K::PALETTE[cur_color]
            @renderer.draw_border_rect(segment_x, y, next_x - segment_x, 1,
              rgb[0], rgb[1], rgb[2])
            segment_x = next_x
          end
          trailing_color = new_color
        end
        cur_color = new_color
        t_idx += 1
      end

      if segment_x < composite_w
        rgb = Spectrum::ULA::ULA48K::PALETTE[trailing_color]
        @renderer.draw_border_rect(segment_x, y, composite_w - segment_x, 1,
          rgb[0], rgb[1], rgb[2])
      end
    end
  end

  # Re-render at the new window size while a live resize drag is in progress.
  # The GLFW refresh callback fires inside the OS modal loop; forces a redraw
  # (bypassing the wall-clock throttle) without advancing the CPU.
  def render_during_resize : Nil
    ula = @emu.ula
    render_if_needed(ula, ula.frame_tstates.to_i64, @emu.ula_frame_boundary,
      @panels.paused?, force: true)
  end

  private def render_if_needed(ula : Spectrum::ULA::ULA48K, frame_tstates : Int64,
                               ula_frame_boundary : Int64, paused : Bool,
                               force : Bool = false) : Nil
    now = Time.instant
    return if !force && (now - @last_render_at) < RENDER_WALL_INTERVAL
    @last_render_at = now

    ula.render_screen unless paused

    # 1. Render the full Spectrum frame (border + inner) into the
    #    composite FBO. ImGui::Image inside the Display window samples
    #    its color attachment next.
    #
    # frame_start_tstates is the canonical frame boundary (set in
    # `run_emulation_frame` via `begin_frame(ula_frame_boundary)`).
    # The painter's base_ts derivation uses left_border_lead_t to
    # compensate for IAQ time, so border transitions and painter rows
    # line up deterministically frame-to-frame.
    render_spectrum_to_composite(ula, ula.frame_start_tstates)

    # 2. ImGui frame: status bar, dockspace, all dockable windows.
    Gui::UiScale.update(@window, @panels.text_size)
    LibImGui.impl_opengl3_new_frame
    LibImGui.impl_glfw_new_frame
    LibImGui.new_frame

    # Brighten tooltip/popup background so text isn't black-on-near-black
    # against the emulator viewport. Default dark style PopupBg is (.08,.08,.08).
    popup_bg = LibImGui::ImVec4.new(x: 0.22_f32, y: 0.22_f32, z: 0.24_f32, w: 0.98_f32)
    LibImGui.push_style_color(LibImGui::ImGuiCol_PopupBg, popup_bg)

    viewport = LibImGui.get_main_viewport
    LibImGui.draw_list_add_callback(LibImGui.get_background_draw_list(viewport),
      SAMPLER_RESET_CB, Pointer(Void).null, LibC::SizeT.new(0))
    @panels.draw_main_menu_bar(@emu)
    @panels.draw_status_bar(@emu, viewport, Gui::UiScale.px(STATUS_BAR_PX_H.to_f32)) unless @panels.full_display?
    dockspace_id = LibImGui.get_id("MainDockSpace".to_unsafe)
    dock_flags = LibImGui::ImGuiDockNodeFlags_PassthruCentralNode
    dock_flags |= LibImGui::ImGuiDockNodeFlags_NoTabBar if @panels.full_display?
    LibImGui.dock_space_over_viewport(dockspace_id, viewport,
      dock_flags, Pointer(Void).null)

    @panels.draw_display_window(@emu, @renderer.comp_tex, dockspace_id, display_dims(@emu.ula))
    @panels.draw_settings_window(@emu, dockspace_id)
    @panels.draw_machine_window(@emu, dockspace_id)
    @panels.draw_storage_window(@emu, dockspace_id)
    @panels.draw_speed_window(@emu, dockspace_id)
    @panels.draw_joystick_window(@emu, dockspace_id)
    @panels.draw_recording_window(@emu, dockspace_id)
    @panels.draw_browser_window
    @panels.draw_machine_mismatch_popup
    @panels.draw_about_window(dockspace_id)
    @panels.draw_help_window(dockspace_id)
    @panels.clear_fit_focused_pending
    @panels.mark_layout_restored

    LibImGui.pop_style_color(1)

    LibImGui.render

    # 3. Clear the GLFW backbuffer at the framebuffer's *physical*
    #    size and let ImGui draw over it.
    fb_w = 0
    fb_h = 0
    LibGLFW.get_framebuffer_size(@window, pointerof(fb_w), pointerof(fb_h))
    LibGL.viewport(0, 0, fb_w, fb_h)
    LibGL.clear_color(0.0_f32, 0.0_f32, 0.0_f32, 1.0_f32)
    LibGL.clear(LibGL::COLOR_BUFFER_BIT)

    LibImGui.impl_opengl3_render_draw_data(LibImGui.get_draw_data)
    LibGLFW.swap_buffers(@window)
  end
end
