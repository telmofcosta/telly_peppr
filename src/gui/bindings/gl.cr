# Bare-bones OpenGL 3.2 core FFI for the spike. Texture upload, FBO,
# shader, and VAO/VBO calls - only what tools/spike_glfw.cr exercises.
{% if flag?(:darwin) %}
  @[Link(framework: "OpenGL")]
{% elsif flag?(:windows) %}
  # glloader (vendor/gl_loader_win.c) defines the functions newer than
  # OpenGL 1.1 and uses wglGetProcAddress from opengl32, so it comes first.
  @[Link(ldflags: "-lglloader -lopengl32")]
{% else %}
  @[Link("GL")]
{% end %}
lib LibGL
  # --- Constants ---GLenum values are UInt32; the few used as GLint params (NEAREST, LINEAR,
  # CLAMP_TO_EDGE, RGBA8 as internal_format) are Int32.
  COLOR_BUFFER_BIT = 0x00004000_u32
  DEPTH_BUFFER_BIT = 0x00000100_u32

  TEXTURE_2D         = 0x0DE1_u32
  TEXTURE_MAG_FILTER = 0x2800_u32
  TEXTURE_MIN_FILTER = 0x2801_u32
  TEXTURE_WRAP_S     = 0x2802_u32
  TEXTURE_WRAP_T     = 0x2803_u32
  NEAREST            =     0x2600
  LINEAR             =     0x2601
  CLAMP_TO_EDGE      =     0x812F

  RGB           = 0x1907_u32
  RGB8          =     0x8051
  RGBA          = 0x1908_u32
  RGBA8         =     0x8058
  UNSIGNED_BYTE = 0x1401_u32
  FLOAT         = 0x1406_u32

  TEXTURE0 = 0x84C0_u32

  ARRAY_BUFFER = 0x8892_u32
  STATIC_DRAW  = 0x88E4_u32

  TRIANGLES      = 0x0004_u32
  TRIANGLE_STRIP = 0x0005_u32

  VERTEX_SHADER   = 0x8B31_u32
  FRAGMENT_SHADER = 0x8B30_u32
  COMPILE_STATUS  = 0x8B81_u32
  LINK_STATUS     = 0x8B82_u32
  INFO_LOG_LENGTH = 0x8B84_u32

  FRAMEBUFFER          = 0x8D40_u32
  FRAMEBUFFER_COMPLETE = 0x8CD5_u32
  COLOR_ATTACHMENT0    = 0x8CE0_u32

  SCISSOR_TEST = 0x0C11_u32
  BLEND        = 0x0BE2_u32
  CULL_FACE    = 0x0B44_u32

  FALSE = 0_u8
  TRUE  = 1_u8

  # --- Core --------------------------------------------------------
  fun clear = glClear(mask : UInt32) : Void
  fun clear_color = glClearColor(r : Float32, g : Float32, b : Float32, a : Float32) : Void
  fun viewport = glViewport(x : Int32, y : Int32, w : Int32, h : Int32) : Void
  fun scissor = glScissor(x : Int32, y : Int32, w : Int32, h : Int32) : Void
  fun draw_arrays = glDrawArrays(mode : UInt32, first : Int32, count : Int32) : Void
  fun enable = glEnable(cap : UInt32) : Void
  fun disable = glDisable(cap : UInt32) : Void
  fun pixel_storei = glPixelStorei(pname : UInt32, param : Int32) : Void

  UNPACK_ALIGNMENT = 0x0CF5_u32

  # --- Textures ----------------------------------------------------
  fun gen_textures = glGenTextures(n : Int32, textures : UInt32*) : Void
  fun delete_textures = glDeleteTextures(n : Int32, textures : UInt32*) : Void
  fun bind_texture = glBindTexture(target : UInt32, texture : UInt32) : Void
  fun active_texture = glActiveTexture(texture : UInt32) : Void
  fun tex_parameteri = glTexParameteri(target : UInt32, pname : UInt32, param : Int32) : Void
  fun bind_sampler = glBindSampler(unit : UInt32, sampler : UInt32) : Void
  fun tex_image_2d = glTexImage2D(target : UInt32, level : Int32, internal_format : Int32,
                                  width : Int32, height : Int32, border : Int32,
                                  format : UInt32, type : UInt32, pixels : Void*) : Void
  fun tex_sub_image_2d = glTexSubImage2D(target : UInt32, level : Int32,
                                         xoff : Int32, yoff : Int32, width : Int32, height : Int32,
                                         format : UInt32, type : UInt32, pixels : Void*) : Void

  # --- Framebuffers ------------------------------------------------
  fun gen_framebuffers = glGenFramebuffers(n : Int32, framebuffers : UInt32*) : Void
  fun delete_framebuffers = glDeleteFramebuffers(n : Int32, framebuffers : UInt32*) : Void
  fun bind_framebuffer = glBindFramebuffer(target : UInt32, framebuffer : UInt32) : Void
  fun framebuffer_texture_2d = glFramebufferTexture2D(target : UInt32, attachment : UInt32,
                                                      textarget : UInt32, texture : UInt32, level : Int32) : Void
  fun check_framebuffer_status = glCheckFramebufferStatus(target : UInt32) : UInt32

  # --- VAO/VBO -----------------------------------------------------
  fun gen_vertex_arrays = glGenVertexArrays(n : Int32, arrays : UInt32*) : Void
  fun delete_vertex_arrays = glDeleteVertexArrays(n : Int32, arrays : UInt32*) : Void
  fun bind_vertex_array = glBindVertexArray(array : UInt32) : Void
  fun gen_buffers = glGenBuffers(n : Int32, buffers : UInt32*) : Void
  fun delete_buffers = glDeleteBuffers(n : Int32, buffers : UInt32*) : Void
  fun bind_buffer = glBindBuffer(target : UInt32, buffer : UInt32) : Void
  fun buffer_data = glBufferData(target : UInt32, size : Int64, data : Void*, usage : UInt32) : Void
  fun vertex_attrib_pointer = glVertexAttribPointer(index : UInt32, size : Int32, type : UInt32,
                                                    normalized : UInt8, stride : Int32, ptr : Void*) : Void
  fun enable_vertex_attrib_array = glEnableVertexAttribArray(index : UInt32) : Void

  # --- Shaders -----------------------------------------------------
  fun create_shader = glCreateShader(shader_type : UInt32) : UInt32
  fun delete_shader = glDeleteShader(shader : UInt32) : Void
  fun shader_source = glShaderSource(shader : UInt32, count : Int32, sources : UInt8**, lengths : Int32*) : Void
  fun compile_shader = glCompileShader(shader : UInt32) : Void
  fun get_shaderiv = glGetShaderiv(shader : UInt32, pname : UInt32, params : Int32*) : Void
  fun get_shader_info_log = glGetShaderInfoLog(shader : UInt32, max_length : Int32,
                                               length : Int32*, log : UInt8*) : Void
  fun create_program = glCreateProgram : UInt32
  fun delete_program = glDeleteProgram(program : UInt32) : Void
  fun attach_shader = glAttachShader(program : UInt32, shader : UInt32) : Void
  fun bind_attrib_location = glBindAttribLocation(program : UInt32, index : UInt32, name : UInt8*) : Void
  fun link_program = glLinkProgram(program : UInt32) : Void
  fun get_programiv = glGetProgramiv(program : UInt32, pname : UInt32, params : Int32*) : Void
  fun get_program_info_log = glGetProgramInfoLog(program : UInt32, max_length : Int32,
                                                 length : Int32*, log : UInt8*) : Void
  fun use_program = glUseProgram(program : UInt32) : Void
  fun get_uniform_location = glGetUniformLocation(program : UInt32, name : UInt8*) : Int32
  fun uniform1i = glUniform1i(location : Int32, v0 : Int32) : Void
end
