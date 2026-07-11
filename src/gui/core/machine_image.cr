require "stumpy_png"
require "../bindings/gl"
require "../../config/paths"

# Loads and caches the per-machine illustration PNGs under `assets/resources/images/machines/` as GL textures,
# keyed by the `Api::TellyPeppr#model` string. Each PNG is decoded + uploaded at most once per
# process.
module Gui::MachineImage
  ASSETS_DIR = File.join(Config::Paths.images_dir, "machines")

  record Texture, id : UInt32, width : Int32, height : Int32

  # Keyed by the file stem (lowercased model string).
  @@cache = {} of String => Texture
  # Models whose PNG was missing or failed to decode - remembered so we don't retry every frame.
  @@missing = Set(String).new

  # Returns the cached `Texture` for `model`, loading on first request. Returns nil when no PNG
  # exists for the model or the PNG failed to decode.
  def self.texture_for(model : String) : Texture?
    key = model.downcase
    return @@cache[key]? if @@cache.has_key?(key)
    return nil if @@missing.includes?(key)

    path = File.join(ASSETS_DIR, "#{key}.png")
    unless File.exists?(path)
      @@missing << key
      return nil
    end

    canvas = begin
      StumpyPNG.read(path)
    rescue ex
      STDERR.puts "MachineImage: failed to decode #{path}: #{ex.message}"
      @@missing << key
      return nil
    end

    tex = upload(canvas)
    @@cache[key] = tex
    tex
  end

  # Cached application-logo texture (assets/resources/images/telly_peppr_logo.png),
  # shown in the About dialog. Loaded at most once; nil if the PNG is missing or
  # fails to decode.
  LOGO_PATH = File.join(Config::Paths.images_dir, "telly_peppr_logo.png")
  @@logo : Texture? = nil
  @@logo_loaded = false

  def self.logo_texture : Texture?
    return @@logo if @@logo_loaded
    @@logo_loaded = true
    return nil unless File.exists?(LOGO_PATH)

    canvas = begin
      StumpyPNG.read(LOGO_PATH)
    rescue ex
      STDERR.puts "MachineImage: failed to decode #{LOGO_PATH}: #{ex.message}"
      return nil
    end

    @@logo = upload(canvas)
  end

  # Decode the StumpyCore::Canvas's 16-bit-per-channel RGBA pixels into a contiguous 8-bit RGBA
  # buffer, then upload to a new GL texture with linear filtering (illustrations are downscaled for
  # display, so nearest-neighbour would look chunky).
  private def self.upload(canvas) : Texture
    w = canvas.width
    h = canvas.height
    bytes = Bytes.new(w * h * 4)
    i = 0
    canvas.pixels.each do |pixel|
      bytes[i + 0] = (pixel.r >> 8).to_u8
      bytes[i + 1] = (pixel.g >> 8).to_u8
      bytes[i + 2] = (pixel.b >> 8).to_u8
      bytes[i + 3] = (pixel.a >> 8).to_u8
      i += 4
    end

    tex = 0_u32
    LibGL.gen_textures(1, pointerof(tex))
    LibGL.bind_texture(LibGL::TEXTURE_2D, tex)
    LibGL.tex_parameteri(LibGL::TEXTURE_2D, LibGL::TEXTURE_MIN_FILTER, LibGL::LINEAR)
    LibGL.tex_parameteri(LibGL::TEXTURE_2D, LibGL::TEXTURE_MAG_FILTER, LibGL::LINEAR)
    LibGL.tex_parameteri(LibGL::TEXTURE_2D, LibGL::TEXTURE_WRAP_S, LibGL::CLAMP_TO_EDGE)
    LibGL.tex_parameteri(LibGL::TEXTURE_2D, LibGL::TEXTURE_WRAP_T, LibGL::CLAMP_TO_EDGE)
    LibGL.tex_image_2d(LibGL::TEXTURE_2D, 0, LibGL::RGBA8, w, h, 0,
      LibGL::RGBA, LibGL::UNSIGNED_BYTE, bytes.to_unsafe.as(Void*))
    Texture.new(tex, w, h)
  end
end
