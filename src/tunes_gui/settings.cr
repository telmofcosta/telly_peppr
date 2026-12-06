require "json"
require "./window_geometry"

# What Telly Tunes remembers between runs: the window layout is kept by ImGui in
# its own ini file; this file holds the rest.
class TunesGui::Settings
  include JSON::Serializable

  property? files_open : Bool = true
  property? details_open : Bool = true
  # The details of the selected file, under the list of the Files window.
  property? preview_open : Bool = true
  # The size of the interface in percent, or nil to follow the display (Gui::UiScale).
  property text_size : Int32? = nil
  # The directory the file list showed last, if it still exists.
  property dir : String? = nil
  # Where the window was when it was closed, for each monitor it was on, and the last monitor.
  property last_monitor : String = ""
  property monitors : Hash(String, TunesGui::WindowGeometry::Rect) = {} of String => TunesGui::WindowGeometry::Rect

  def initialize
  end

  def self.dir : String
    File.join(ENV.fetch("XDG_CONFIG_HOME", File.join(Path.home, ".config")), "telly-tunes")
  end

  def self.path : String
    File.join(dir, "settings.json")
  end

  def self.ini_path : String
    File.join(dir, "imgui.ini")
  end

  # Missing or damaged settings give the defaults.
  def self.load : self
    from_json(File.read(path))
  rescue File::Error | JSON::ParseException
    new
  end

  def save : Nil
    Dir.mkdir_p(self.class.dir)
    File.write(self.class.path, to_pretty_json)
  end
end
