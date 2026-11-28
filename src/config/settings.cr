# Persistent emulator settings.
#
# Saved as JSON to a platform-specific config directory. Loaded on
# startup; saved on clean shutdown. Missing or malformed files yield a
# fresh defaults instance - load never raises.
#
# Window geometry is keyed per monitor so a user with a laptop screen
# and an external display gets sensible defaults on each.

require "json"

# How much border to show around the 256x192 paper area.
#
# - Full: full per-machine composite (320x240 on Spectrums; 352x304 on
#   Pentagon).
# - Half: trimmed to 288x216 regardless of machine - 16px L/R, 12px T/B
#   border around the paper. The 288:216 ratio is exactly 4:3, so the
#   image fills a square-pixel 4:3 viewport without aspect correction.
# - None: paper-only crop, 256x192.
enum Config::BorderMode
  Full
  Half
  None

  def self.from_json(parser : JSON::PullParser) : self
    parse(parser.read_string)
  rescue ArgumentError
    Full
  end

  def to_json(json : JSON::Builder) : Nil
    json.string(to_s.downcase)
  end
end

# How the last few composite frames are combined before display, to tame
# gigascreen / interlaced multicolour demos that alternate attribute sets
# per frame (e.g. Ultraviolet by Hooy-Program) and strobe on instant-
# response LCDs.
#
# - Off: no blending, raw frames (full flicker).
# - Sliding: 50/50 average of the current frame and the previous one,
#   recomputed every frame. Smooth static giga, but ghosts moving content
#   because each frame is shown across two consecutive displays.
# - Pair: 50/50 average of disjoint frame pairs (ZEsarUX-style) - each
#   frame used in exactly one blend. No ghosting, but motion updates at
#   25 Hz.
# - Interlace: show one gigascreen phase on even composite rows and the
#   other on odd rows (UnrealSpeccy AltNoFlic-style). The two phases are
#   merged spatially by the eye instead of temporally, so animated /
#   scrolling giga has no ghost and no flicker, at the cost of half the
#   vertical resolution. Applied at native composite resolution so it is
#   correct at every integer zoom.
enum Config::GigascreenMode
  Off
  Sliding
  Pair
  Interlace

  def self.from_json(parser : JSON::PullParser) : self
    parse(parser.read_string)
  rescue ArgumentError
    Off
  end

  def to_json(json : JSON::Builder) : Nil
    json.string(to_s.downcase)
  end
end

class Config::Settings
  class MonitorGeom
    include JSON::Serializable

    property x : Int32 = 0
    property y : Int32 = 0
    property w : Int32 = 1100
    property h : Int32 = 800

    def initialize
    end

    def initialize(@x : Int32, @y : Int32, @w : Int32, @h : Int32)
    end
  end

  include JSON::Serializable

  property machine : String = "48k"
  property volume : Int32 = 100
  property target_speed_pct : Float32 = 100.0_f32
  property border_mode : Config::BorderMode = Config::BorderMode::Full
  # How composite frames are combined to tame gigascreen / interlaced
  # multicolour flicker. See Config::GigascreenMode. Off by default;
  # selectable under View.
  property gigascreen_mode : Config::GigascreenMode = Config::GigascreenMode::Off

  # How audio is reconciled when target_speed_pct != 100. Persisted as Spectrum::Audio::SpeedMode's
  # `persisted_name` token (the enum is the authoritative source of variants, labels, and
  # tooltips). Kept as a String here so the JSON format is decoupled from the enum definition and
  # unknown tokens fall back to drop_frames at load time rather than raising.
  property audio_speed_mode : String = "drop_frames"

  property last_directory : String = ""
  property? fullscreen : Bool = false

  # Identity of the monitor the window was on at last exit. The key format is "<name> <mm_w>x<mm_h>"
  # - name alone collides on multi-identical-monitor setups; physical size disambiguates without
  # depending on connector order. Empty string = no preference.
  property last_monitor : String = ""

  # Per-monitor windowed geometry. When the user moves the window to a different monitor and resizes
  # it, we remember the geometry for that monitor specifically, so each screen has its own defaults.
  property monitors : Hash(String, MonitorGeom) = {} of String => MonitorGeom

  # Most-recently-opened media paths (snapshots, tapes, disks). Newest first.
  # Capped to RECENT_FILES_MAX entries. Surfaces under File -> Open recent in the GUI.
  property recent_files : Array(String) = [] of String

  RECENT_FILES_MAX = 10

  # User-preferred default snapshot save format. One of "szx" / "z80" / "sna".
  # SZX is the most complete and the default for new installs.
  property save_format : String = "szx"

  # When true, loading a snapshot for an incompatible machine model
  # silently switches the emulator instead of opening the confirm popup.
  # Off by default so first-time users see the explanation; flipped on
  # in Settings once they understand it.
  property? auto_switch_machine : Bool = false

  # Show Spec256 colour when a snapshot loads with a .GFX beside it.
  property? spec256_colour : Bool = true

  # Show the ULAX picture when a .dux was loaded.
  property? ulax_colour : Bool = true

  # Auto-start triggers for background recording (which enables rewind and
  # saving). Recording is otherwise driven manually via the Recording window's
  # Start/Stop/Restart. Defaults preserve the old always-record-from-launch
  # behavior. `record_on_tape_end` (re)starts a fresh recording when a tape
  # reaches its end - handy for capturing gameplay without the load.
  # `record_on_take_control` branches a played RZX recording when the user
  # takes control: the new recording keeps the played frames and continues live.
  property? record_on_start : Bool = true
  property? record_on_reset : Bool = true
  property? record_on_tape_end : Bool = false
  property? record_on_take_control : Bool = false

  # GLFW keycode for hold-to-rewind. Default 96 = GLFW_KEY_GRAVE_ACCENT (`),
  # which sits next to Esc and isn't part of the Spectrum keyboard matrix.
  property rewind_key : Int32 = 96

  # GLFW keycode for hold-to-rewind. Default 96 = GLFW_KEY_GRAVE_ACCENT (`),
  # which sits next to Esc and isn't part of the Spectrum keyboard matrix.
  property rewind_key : Int32 = 96

  # Absolute path of the last media (tape / disk / snapshot) the user loaded.
  # On a GUI launch with no CLI media override, it's reopened fresh so the
  # user can just press play. Empty when nothing has been loaded.
  property last_media : String = ""

  def initialize
  end

  def self.config_dir : String
    File.join(ENV.fetch("XDG_CONFIG_HOME", File.join(Path.home, ".config")), "telly-peppr")
  end

  def self.config_path : String
    File.join(config_dir, "settings.json")
  end

  def self.ini_path : String
    File.join(config_dir, "imgui-docking.ini")
  end

  # User-data directory for emulator-managed files that aren't part of
  # the config blob: screenshots, etc. Distinct from config_dir so a
  # wiped config doesn't take saves with it.
  def self.data_dir : String
    {% if flag?(:darwin) %}
      File.join(Path.home, "Library", "Application Support", "telly-peppr")
    {% else %}
      File.join(ENV.fetch("XDG_DATA_HOME", File.join(Path.home, ".local", "share")), "telly-peppr")
    {% end %}
  end

  # Push `path` to the front of recent_files, deduplicating and capping
  # the list at RECENT_FILES_MAX. Absolute path expected; relative paths
  # are stored as-is.
  def push_recent(path : String) : Nil
    @recent_files.delete(path)
    @recent_files.unshift(path)
    @recent_files = @recent_files[0, RECENT_FILES_MAX] if @recent_files.size > RECENT_FILES_MAX
  end

  def self.load : self
    path = config_path
    if File.exists?(path)
      from_json(File.read(path))
    else
      new
    end
  rescue
    new
  end

  def save : Nil
    dir = self.class.config_dir
    Dir.mkdir_p(dir) unless Dir.exists?(dir)
    File.write(self.class.config_path, to_pretty_json)
  end
end
