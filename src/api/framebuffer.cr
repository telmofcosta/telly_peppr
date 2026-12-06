# PNG export for the ZX Spectrum framebuffer.
#
# Supports integer scale multipliers and three border-rendering modes
# (Full / Half / None - see Config::BorderMode).

require "stumpy_png"
require "../config/settings"

module Api::Framebuffer
  SCREEN_W = 256
  SCREEN_H = 192

  # Half-mode border thickness around the 256x192 paper - 288x216 output
  # which is exactly 4:3 in square-pixel space.
  HALF_BORDER_X = 16
  HALF_BORDER_Y = 12
  HALF_W        = SCREEN_W + 2 * HALF_BORDER_X # 288
  HALF_H        = SCREEN_H + 2 * HALF_BORDER_Y # 216

  # Visible scanline geometry (T-state ranges, lead, window) is machine-
  # specific - see Spectrum::ULA::ULA48K#composite_dims and the Pentagon
  # override. 48K: 160T visible (16+128+16), Pentagon: 176T (24+128+24).

  # Export the ULA framebuffer to a PNG file. `border_mode`:
  # - Full: full per-machine composite (320x240 / 352x304). Border is
  #   painted at byte-cell (2 T-state) horizontal granularity so
  #   race-the-beam tricks (multicolour bars, mid-scanline patterns) show
  #   up correctly - matches the live GUI renderer.
  # - Half: 288x216 crop centred on the paper - 16 px L/R, 12 px T/B
  #   border. Output is 4:3 in square pixels regardless of machine.
  # - None: 256x192 paper only.
  # With `blend: true`, the composite is averaged 50/50 against the
  # previous frame's composite - mirrors the GUI's gigascreen blend so
  # interlaced multicolour demos (e.g. Ultraviolet) export the same way
  # they display. No-op on the very first frame.
  def self.export(ula : Spectrum::ULA::ULA48K, path : String,
                  scale : Int32 = 1,
                  border_mode : Config::BorderMode = Config::BorderMode::None,
                  blend : Bool = false, paper : Bytes? = nil) : Nil
    fb = paper || ula.framebuffer

    case border_mode
    in Config::BorderMode::Full
      dims = ula.composite_dims
      composite_w = dims[:width]
      composite_h = dims[:height]
      border_h = dims[:border_x]
      border_top = dims[:border_top]

      w = composite_w * scale
      h = composite_h * scale
      canvas = StumpyPNG::Canvas.new(w, h)

      if comp = ula.composite_framebuffer
        # Beam-painter mode: composite already painted, copy direct.
        source = composite_for_export(ula, comp, blend, paper)
        composite_h.times do |y|
          composite_w.times do |x|
            o = (y * composite_w + x) * 3
            rgba = StumpyPNG::RGBA.from_rgb8(source[o], source[o + 1], source[o + 2])
            scale.times do |delta_y|
              scale.times do |delta_x|
                canvas[x * scale + delta_x, y * scale + delta_y] = rgba
              end
            end
          end
        end
      else
        paint_border_into_canvas(canvas, ula, scale)

        # Draw screen pixels
        SCREEN_H.times do |screen_y|
          SCREEN_W.times do |screen_x|
            offset = (screen_y * SCREEN_W + screen_x) * 3
            rgba = StumpyPNG::RGBA.from_rgb8(fb[offset], fb[offset + 1], fb[offset + 2])
            scale.times do |delta_y|
              scale.times do |delta_x|
                canvas[(border_h + screen_x) * scale + delta_x, (border_top + screen_y) * scale + delta_y] = rgba
              end
            end
          end
        end
      end
    in Config::BorderMode::Half
      dims = ula.composite_dims
      composite_w = dims[:width]
      bx = dims[:border_x]
      by = dims[:border_top]

      w = HALF_W * scale
      h = HALF_H * scale
      canvas = StumpyPNG::Canvas.new(w, h)

      if comp = ula.composite_framebuffer
        source = composite_for_export(ula, comp, blend, paper)
        src_x0 = bx - HALF_BORDER_X
        src_y0 = by - HALF_BORDER_Y
        HALF_H.times do |y|
          HALF_W.times do |x|
            o = ((src_y0 + y) * composite_w + (src_x0 + x)) * 3
            rgba = StumpyPNG::RGBA.from_rgb8(source[o], source[o + 1], source[o + 2])
            scale.times do |delta_y|
              scale.times do |delta_x|
                canvas[x * scale + delta_x, y * scale + delta_y] = rgba
              end
            end
          end
        end
      else
        # Frame-based fallback: no composite buffer. Paint the half-mode
        # border with the current ULA border colour, then overlay paper.
        rgb = Spectrum::ULA::ULA48K::PALETTE[ula.border_color]
        rgba = StumpyPNG::RGBA.from_rgb8(rgb[0], rgb[1], rgb[2])
        (HALF_H * scale).times do |y|
          (HALF_W * scale).times do |x|
            canvas[x, y] = rgba
          end
        end
        SCREEN_H.times do |screen_y|
          SCREEN_W.times do |screen_x|
            offset = (screen_y * SCREEN_W + screen_x) * 3
            paper = StumpyPNG::RGBA.from_rgb8(fb[offset], fb[offset + 1], fb[offset + 2])
            scale.times do |delta_y|
              scale.times do |delta_x|
                canvas[(HALF_BORDER_X + screen_x) * scale + delta_x,
                  (HALF_BORDER_Y + screen_y) * scale + delta_y] = paper
              end
            end
          end
        end
      end
    in Config::BorderMode::None
      w = SCREEN_W * scale
      h = SCREEN_H * scale
      canvas = StumpyPNG::Canvas.new(w, h)

      if comp = ula.composite_framebuffer
        # Beam-painter mode: extract paper subregion from the composite.
        dims = ula.composite_dims
        composite_w = dims[:width]
        bx = dims[:border_x]
        by = dims[:border_top]
        source = composite_for_export(ula, comp, blend, paper)
        SCREEN_H.times do |screen_y|
          SCREEN_W.times do |screen_x|
            o = ((by + screen_y) * composite_w + (bx + screen_x)) * 3
            rgba = StumpyPNG::RGBA.from_rgb8(source[o], source[o + 1], source[o + 2])
            scale.times do |delta_y|
              scale.times do |delta_x|
                canvas[screen_x * scale + delta_x, screen_y * scale + delta_y] = rgba
              end
            end
          end
        end
      else
        SCREEN_H.times do |screen_y|
          SCREEN_W.times do |screen_x|
            offset = (screen_y * SCREEN_W + screen_x) * 3
            rgba = StumpyPNG::RGBA.from_rgb8(fb[offset], fb[offset + 1], fb[offset + 2])
            scale.times do |delta_y|
              scale.times do |delta_x|
                canvas[screen_x * scale + delta_x, screen_y * scale + delta_y] = rgba
              end
            end
          end
        end
      end
    end

    StumpyPNG.write(canvas, path)
  end

  # Per-byte 50/50 average of two equal-length RGB byte slices into `dst`. Linear RGB average,
  # no gamma correction (matching how gigascreen demos are conventionally rendered).
  # `dst` must already be sized to match `cur` and `prev`.
  def self.blend_into(cur : Bytes, prev : Bytes, dst : Bytes) : Nil
    raise "blend_into: size mismatch" unless cur.size == prev.size && dst.size == cur.size
    i = 0
    while i < cur.size
      dst[i] = ((cur[i].to_u16 + prev[i].to_u16) >> 1).to_u8
      i += 1
    end
  end

  # Spatial gigascreen interlace: copy whole rows of `row_bytes` bytes from `even_src`
  # into even-numbered rows of `dst` and from `odd_src` into odd rows. The caller assigns
  # the two gigascreen phases to `even_src`/`odd_src` so that a given phase always lands on
  # the same row parity (temporally stable -> no flicker). The two phases are merged
  # spatially by the eye instead of temporally, so animated giga has no ghost and no
  # flicker, at the cost of half the vertical resolution. All three slices must share the
  # same size, which must be a whole number of rows.
  def self.interlace_into(even_src : Bytes, odd_src : Bytes, dst : Bytes, row_bytes : Int32) : Nil
    raise "interlace_into: size mismatch" unless even_src.size == odd_src.size && dst.size == even_src.size
    raise "interlace_into: ragged rows" unless row_bytes > 0 && dst.size % row_bytes == 0
    rows = dst.size // row_bytes
    rows.times do |row|
      src = row.even? ? even_src : odd_src
      off = row * row_bytes
      src[off, row_bytes].copy_to(dst[off, row_bytes])
    end
  end

  # Writes an RGB24 picture of `width` x `height`, each pixel `scale` times.
  # Export the 640x480 ZX-Poly picture. It is the 320x240 composite at twice the size, so the
  # border modes crop the same areas at twice the size: Full 640x480, Half 576x432, None the
  # 512x384 paper.
  def self.export_zxpoly(picture : Bytes, path : String, scale : Int32,
                         border_mode : Config::BorderMode) : Nil
    k = Spectrum::ULA::ULAZxPoly::SCALE
    w = Spectrum::ULA::ULAZxPoly::PICTURE_W
    paper = Spectrum::ULA::ULAZxPoly::PICTURE_PAPER
    x0, y0, cw, ch = case border_mode
                     in Config::BorderMode::Full then {0, 0, w, Spectrum::ULA::ULAZxPoly::PICTURE_H}
                     in Config::BorderMode::Half
                       {paper[:x] - HALF_BORDER_X * k, paper[:y] - HALF_BORDER_Y * k, HALF_W * k, HALF_H * k}
                     in Config::BorderMode::None then {paper[:x], paper[:y], SCREEN_W * k, SCREEN_H * k}
                     end
    crop = Bytes.new(cw * ch * 3)
    ch.times do |y|
      picture[((y0 + y) * w + x0) * 3, cw * 3].copy_to(crop[y * cw * 3, cw * 3])
    end
    export_rgb(crop, cw, ch, path, scale)
  end

  def self.export_rgb(rgb : Bytes, width : Int32, height : Int32, path : String, scale : Int32 = 1) : Nil
    canvas = StumpyPNG::Canvas.new(width * scale, height * scale)
    height.times do |y|
      width.times do |x|
        o = (y * width + x) * 3
        rgba = StumpyPNG::RGBA.from_rgb8(rgb[o], rgb[o + 1], rgb[o + 2])
        scale.times do |delta_y|
          scale.times { |delta_x| canvas[x * scale + delta_x, y * scale + delta_y] = rgba }
        end
      end
    end
    StumpyPNG.write(canvas, path)
  end

  # If `blend` is true and the ULA has a previous composite of matching size, return a
  # freshly allocated blend; otherwise return `cur` unchanged. The allocation is sized to
  # the active composite, so per-machine geometry just works.
  private def self.composite_for_export(ula : Spectrum::ULA::ULA48K, cur : Bytes, blend : Bool,
                                        paper : Bytes? = nil) : Bytes
    result = cur
    if blend && (prev = ula.previous_composite_framebuffer) && prev.size == cur.size
      result = Bytes.new(cur.size)
      blend_into(cur, prev, result)
    end
    paper ? overlay_paper(ula, result, paper) : result
  end

  # Copy of the composite `comp` with its 256x192 paper area replaced by
  # `paper` (RGB24), keeping the border.
  def self.overlay_paper(ula : Spectrum::ULA::ULA48K, comp : Bytes, paper : Bytes) : Bytes
    dims = ula.composite_dims
    out = comp.dup
    SCREEN_H.times do |y|
      dst = ((dims[:border_top] + y) * dims[:width] + dims[:border_x]) * 3
      out[dst, SCREEN_W * 3].copy_from(paper[y * SCREEN_W * 3, SCREEN_W * 3])
    end
    out
  end

  # Rasterise the ULA's per-T-state border transitions into a canvas rectangle at byte-cell
  # horizontal precision. Mirrors the GUI renderer's algorithm in src/gui/app.cr#paint_border_strips
  # so headless screenshots reflect what the live emulator displays.
  private def self.paint_border_into_canvas(canvas : StumpyPNG::Canvas,
                                            ula : Spectrum::ULA::ULA48K,
                                            scale : Int32) : Nil
    dims = ula.composite_dims
    composite_w = dims[:width]
    composite_h = dims[:height]
    border_top = dims[:border_top]
    left_border_lead_t = dims[:left_border_lead_t].to_i64
    visible_window_t = dims[:visible_window_t].to_i64
    line_t = ula.line_tstates.to_i64
    first_row_line = ula.display_start_tstate.to_i64 // line_t - border_top
    base_ts = ula.frame_start_tstates + first_row_line * line_t - left_border_lead_t

    transitions = ula.border_transitions
    t_idx = 0
    cur_color = ula.frame_border_start

    # Apply transitions before the visible window.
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
            fill_canvas_rect(canvas, segment_x, y, next_x - segment_x, 1,
              cur_color, scale)
            segment_x = next_x
          end
          trailing_color = new_color
        end
        cur_color = new_color
        t_idx += 1
      end

      if segment_x < composite_w
        fill_canvas_rect(canvas, segment_x, y, composite_w - segment_x, 1,
          trailing_color, scale)
      end
    end
  end

  private def self.fill_canvas_rect(canvas : StumpyPNG::Canvas,
                                    x : Int32, y_top : Int32,
                                    width : Int32, height : Int32,
                                    color_index : UInt8, scale : Int32) : Nil
    rgb = Spectrum::ULA::ULA48K::PALETTE[color_index]
    rgba = StumpyPNG::RGBA.from_rgb8(rgb[0], rgb[1], rgb[2])
    height.times do |delta_y|
      width.times do |delta_x|
        scale.times do |scale_y|
          scale.times do |scale_x|
            canvas[(x + delta_x) * scale + scale_x,
              (y_top + delta_y) * scale + scale_y] = rgba
          end
        end
      end
    end
  end
end
