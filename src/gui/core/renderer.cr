require "../bindings/gl"

# OpenGL render pipeline for the Spectrum display: streaming RGB24 inner-display texture (256×192)
# drawn into an FBO-backed composite texture (320×240, border + inner), with border rectangles
# written via glScissor + glClear. Border is rendered at byte-cell (2 T-state) horizontal
# granularity per scanline so race-the-beam port-0xFE tricks render correctly. The composite
# texture's GL name is exposed for ImGui::Image to sample.
class Gui::Renderer
  VS_SRC = <<-GLSL
    #version 150 core
    in vec2 a_pos;
    in vec2 a_uv;
    out vec2 v_uv;
    void main() {
      v_uv = a_uv;
      gl_Position = vec4(a_pos, 0.0, 1.0);
    }
    GLSL

  FS_SRC = <<-GLSL
    #version 150 core
    in vec2 v_uv;
    uniform sampler2D u_tex;
    out vec4 frag;
    void main() {
      frag = texture(u_tex, v_uv);
    }
    GLSL

  @inner_w : Int32
  @inner_h : Int32
  @comp_w : Int32
  @comp_h : Int32
  @border_x : Int32
  @border_y : Int32

  @inner_tex : UInt32 = 0_u32
  @comp_tex : UInt32 = 0_u32
  @fbo : UInt32 = 0_u32
  @prog : UInt32 = 0_u32
  @vao : UInt32 = 0_u32
  @vbo : UInt32 = 0_u32
  @composite_flip_buf : Bytes? = nil

  getter comp_tex : UInt32

  def initialize(@inner_w, @inner_h, @comp_w, @comp_h, @border_x, @border_y)
    LibGL.pixel_storei(LibGL::UNPACK_ALIGNMENT, 1)

    @inner_tex = create_streaming_texture(@inner_w, @inner_h)
    @comp_tex = create_streaming_texture(@comp_w, @comp_h)

    fbo = 0_u32
    LibGL.gen_framebuffers(1, pointerof(fbo))
    LibGL.bind_framebuffer(LibGL::FRAMEBUFFER, fbo)
    LibGL.framebuffer_texture_2d(LibGL::FRAMEBUFFER, LibGL::COLOR_ATTACHMENT0,
      LibGL::TEXTURE_2D, @comp_tex, 0)
    status = LibGL.check_framebuffer_status(LibGL::FRAMEBUFFER)
    abort "FBO incomplete: 0x#{status.to_s(16)}" unless status == LibGL::FRAMEBUFFER_COMPLETE
    LibGL.bind_framebuffer(LibGL::FRAMEBUFFER, 0)
    @fbo = fbo

    @prog = build_program(VS_SRC, FS_SRC)
    @vao, @vbo = build_inner_quad_vao(@inner_w, @inner_h, @comp_w, @comp_h,
      @border_x, @border_y)
  end

  # Upload a fresh RGB24 inner-display frame.
  def upload_inner(rgb24 : Pointer(UInt8)) : Nil
    LibGL.bind_texture(LibGL::TEXTURE_2D, @inner_tex)
    LibGL.tex_sub_image_2d(LibGL::TEXTURE_2D, 0, 0, 0, @inner_w, @inner_h,
      LibGL::RGB, LibGL::UNSIGNED_BYTE, rgb24.as(Void*))
  end

  # Upload a fresh RGB24 composite (border+paper) frame directly to the
  # composite texture, bypassing the FBO compositing pipeline. Used by
  # the beam-following painter, which already produces a complete
  # composite image per frame.
  #
  # The FBO rendering path (`render_composite`) writes to `comp_tex`
  # with OpenGL's bottom-up convention - visual top ends up at v=1.
  # ImGui samples `comp_tex` with v-flipped UVs (see
  # `Gui::Panels#display_uv_rect`) assuming that orientation. A direct
  # top-down `glTexSubImage2D` would place visual top at v=0 and
  # display upside-down, so we upload the rows in reverse to keep the
  # texture orientation consistent with the FBO path.
  def upload_composite(rgb24 : Pointer(UInt8)) : Nil
    row_bytes = @comp_w * 3
    needed = row_bytes * @comp_h
    if (buf = @composite_flip_buf).nil? || buf.size != needed
      buf = Bytes.new(needed)
      @composite_flip_buf = buf
    end
    @comp_h.times do |y|
      src_off = y * row_bytes
      dst_off = (@comp_h - 1 - y) * row_bytes
      row_bytes.times do |i|
        buf[dst_off + i] = rgb24[src_off + i]
      end
    end
    LibGL.bind_texture(LibGL::TEXTURE_2D, @comp_tex)
    LibGL.tex_sub_image_2d(LibGL::TEXTURE_2D, 0, 0, 0, @comp_w, @comp_h,
      LibGL::RGB, LibGL::UNSIGNED_BYTE, buf.to_unsafe.as(Void*))
  end

  # Render the composite into the FBO. The block is invoked with scissor-test enabled and is
  # expected to call `draw_border_strip` once per constant-colour vertical strip; after the block
  # returns, the inner-display quad is drawn over the painted border.
  def render_composite(&) : Nil
    LibGL.bind_framebuffer(LibGL::FRAMEBUFFER, @fbo)
    LibGL.viewport(0, 0, @comp_w, @comp_h)
    # Reset state that ImGui's OpenGL3 backend leaves enabled - without this the next render is
    # clipped to ImGui's stale clip rect and the composite ends up blank in everything but a corner.
    LibGL.disable(LibGL::BLEND)
    LibGL.disable(LibGL::CULL_FACE)

    LibGL.enable(LibGL::SCISSOR_TEST)
    yield
    LibGL.disable(LibGL::SCISSOR_TEST)

    LibGL.use_program(@prog)
    LibGL.active_texture(LibGL::TEXTURE0)
    LibGL.bind_texture(LibGL::TEXTURE_2D, @inner_tex)
    LibGL.bind_vertex_array(@vao)
    LibGL.draw_arrays(LibGL::TRIANGLES, 0, 6)
    LibGL.bind_vertex_array(0)

    LibGL.bind_framebuffer(LibGL::FRAMEBUFFER, 0)
  end

  # Paint a constant-colour rectangle into the composite. `x` / `y_top` and `width` / `height` are
  # in logical (top-down) pixel coords; the bottom-left scissor origin is handled here. Used for
  # byte-cell-granularity race-the-beam border subdivision - many small rects per scanline, each
  # spanning the x-range during which a single port-0xFE write held. Must be called inside the
  # `render_composite` block.
  def draw_border_rect(x : Int32, y_top : Int32, width : Int32, height : Int32,
                       r : UInt8, g : UInt8, b : UInt8) : Nil
    gl_y = @comp_h - y_top - height
    LibGL.scissor(x, gl_y, width, height)
    LibGL.clear_color(r / 255.0_f32, g / 255.0_f32, b / 255.0_f32, 1.0_f32)
    LibGL.clear(LibGL::COLOR_BUFFER_BIT)
  end

  def cleanup : Nil
    LibGL.delete_vertex_arrays(1, pointerof(@vao)) if @vao != 0
    LibGL.delete_buffers(1, pointerof(@vbo)) if @vbo != 0
    LibGL.delete_program(@prog) if @prog != 0
    LibGL.delete_framebuffers(1, pointerof(@fbo)) if @fbo != 0
    LibGL.delete_textures(1, pointerof(@comp_tex)) if @comp_tex != 0
    LibGL.delete_textures(1, pointerof(@inner_tex)) if @inner_tex != 0
  end

  private def create_streaming_texture(w : Int32, h : Int32) : UInt32
    tex = 0_u32
    LibGL.gen_textures(1, pointerof(tex))
    LibGL.bind_texture(LibGL::TEXTURE_2D, tex)
    # NEAREST so per-texel pixel art doesn't get bilinearly smoothed.
    LibGL.tex_parameteri(LibGL::TEXTURE_2D, LibGL::TEXTURE_MIN_FILTER, LibGL::NEAREST)
    LibGL.tex_parameteri(LibGL::TEXTURE_2D, LibGL::TEXTURE_MAG_FILTER, LibGL::NEAREST)
    LibGL.tex_parameteri(LibGL::TEXTURE_2D, LibGL::TEXTURE_WRAP_S, LibGL::CLAMP_TO_EDGE)
    LibGL.tex_parameteri(LibGL::TEXTURE_2D, LibGL::TEXTURE_WRAP_T, LibGL::CLAMP_TO_EDGE)
    LibGL.tex_image_2d(LibGL::TEXTURE_2D, 0, LibGL::RGBA8, w, h, 0,
      LibGL::RGBA, LibGL::UNSIGNED_BYTE, Pointer(Void).null)
    tex
  end

  private def compile_shader(type : UInt32, src : String) : UInt32
    sh = LibGL.create_shader(type)
    src_ptr = src.to_unsafe
    LibGL.shader_source(sh, 1, pointerof(src_ptr), nil)
    LibGL.compile_shader(sh)
    status = 0
    LibGL.get_shaderiv(sh, LibGL::COMPILE_STATUS, pointerof(status))
    if status == 0
      log = Bytes.new(2048)
      LibGL.get_shader_info_log(sh, log.size, nil, log.to_unsafe)
      abort "shader compile failed: #{String.new(log.to_unsafe)}"
    end
    sh
  end

  private def build_program(vs_src : String, fs_src : String) : UInt32
    vs = compile_shader(LibGL::VERTEX_SHADER, vs_src)
    fs = compile_shader(LibGL::FRAGMENT_SHADER, fs_src)
    prog = LibGL.create_program
    LibGL.attach_shader(prog, vs)
    LibGL.attach_shader(prog, fs)
    # GLSL 150 has no layout qualifier, so explicitly bind locations before linking - otherwise
    # a_pos and a_uv could end up swapped with the linker's choice and the inner quad lands in the
    # wrong NDC quadrant.
    LibGL.bind_attrib_location(prog, 0_u32, "a_pos".to_unsafe)
    LibGL.bind_attrib_location(prog, 1_u32, "a_uv".to_unsafe)
    LibGL.link_program(prog)
    status = 0
    LibGL.get_programiv(prog, LibGL::LINK_STATUS, pointerof(status))
    if status == 0
      log = Bytes.new(2048)
      LibGL.get_program_info_log(prog, log.size, nil, log.to_unsafe)
      abort "program link failed: #{String.new(log.to_unsafe)}"
    end
    LibGL.delete_shader(vs)
    LibGL.delete_shader(fs)
    prog
  end

  private def build_inner_quad_vao(inner_w : Int32, inner_h : Int32,
                                   comp_w : Int32, comp_h : Int32,
                                   border_x : Int32, border_y : Int32) : Tuple(UInt32, UInt32)
    # NDC bounds for the inner quad inside the composite. Pixel rect is
    # (border_x, border_y, inner_w, inner_h); convert to clip space.
    left = (border_x.to_f32 / comp_w * 2.0_f32) - 1.0_f32
    right = ((border_x + inner_w).to_f32 / comp_w * 2.0_f32) - 1.0_f32
    top = 1.0_f32 - (border_y.to_f32 / comp_h * 2.0_f32)
    bottom = 1.0_f32 - ((border_y + inner_h).to_f32 / comp_h * 2.0_f32)

    # Each vertex: px, py, u, v. UVs run (0,1)..(1,0) so the texture's row 0 (top of the
    # framebuffer) lands at the top of the quad in the FBO - i.e. the inner display reads "right
    # side up" when ImGui::Image samples the FBO with a vertical flip.
    verts = StaticArray[
      left, bottom, 0.0_f32, 1.0_f32,
      right, bottom, 1.0_f32, 1.0_f32,
      right, top, 1.0_f32, 0.0_f32,
      left, bottom, 0.0_f32, 1.0_f32,
      right, top, 1.0_f32, 0.0_f32,
      left, top, 0.0_f32, 0.0_f32,
    ]

    vao = 0_u32
    vbo = 0_u32
    LibGL.gen_vertex_arrays(1, pointerof(vao))
    LibGL.gen_buffers(1, pointerof(vbo))
    LibGL.bind_vertex_array(vao)
    LibGL.bind_buffer(LibGL::ARRAY_BUFFER, vbo)
    LibGL.buffer_data(LibGL::ARRAY_BUFFER, verts.size * sizeof(Float32),
      verts.to_unsafe.as(Void*), LibGL::STATIC_DRAW)
    stride = 4 * sizeof(Float32)
    LibGL.enable_vertex_attrib_array(0)
    LibGL.vertex_attrib_pointer(0, 2, LibGL::FLOAT, LibGL::FALSE, stride, Pointer(Void).null)
    LibGL.enable_vertex_attrib_array(1)
    LibGL.vertex_attrib_pointer(1, 2, LibGL::FLOAT, LibGL::FALSE, stride,
      Pointer(Void).new((2 * sizeof(Float32)).to_u64))
    LibGL.bind_vertex_array(0)
    {vao, vbo}
  end
end
