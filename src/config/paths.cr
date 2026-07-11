# Central asset-path resolution.
#
# Every runtime asset (ROMs, fonts, machine images) is located via
# `Config::Paths.assets_dir`. The correct layout is selected at
# compile time via Crystal build flags (-D mac_bundle / -D portable):
#
#   -D mac_bundle  →  Contents/Resources/  (fonts/, images/, roms/ as children)
#   -D portable    →  <exe>/../../assets/resources (bin/ + assets/ siblings)
#   (neither)      →  assets/resources  (dev tree / crystal spec)
module Config::Paths
  # Lazily resolved once per process.
  class_getter assets_dir : String { resolve_assets_dir }

  # Convenience joiners for the three asset categories the runtime uses.
  def self.roms_dir : String
    File.join(assets_dir, "roms")
  end

  def self.fonts_dir : String
    File.join(assets_dir, "fonts")
  end

  def self.images_dir : String
    File.join(assets_dir, "images")
  end

  # ------------------------------------------------------------------
  private def self.resolve_assets_dir : String
    {% if flag?(:mac_bundle) %}
      exe_dir = File.dirname(File.realpath(Process.executable_path.not_nil!))
      File.expand_path(File.join(exe_dir, "..", "Resources"))
    {% elsif flag?(:portable) %}
      exe_dir = File.dirname(File.realpath(Process.executable_path.not_nil!))
      File.expand_path(File.join(exe_dir, "..", "assets", "resources"))
    {% else %}
      "assets/resources"
    {% end %}
  end
end
