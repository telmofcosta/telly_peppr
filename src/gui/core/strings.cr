# Centralized GUI strings.
#
# Every user-facing string the emulator renders lives here, grouped by area.
# Two reasons it exists:
#
# 1. Future i18n. A locale layer can swap the constants module wholesale
#    (most likely a generated src/gui/strings/<locale>.cr selected at
#    compile time). No translation framework is built now.
# 2. Future font subsetting. A makefile-driven tool reads this file
#    lexically to compute the exact set of glyphs the UI ever renders,
#    and uses that as input to pyftsubset against the upstream
#    JetBrainsMono Nerd Font + PromptFont. One auxiliary input (named,
#    not whole-tree-scan): a fixed fallback range covering digits /
#    printable ASCII.
#
# Caveat for the i18n PR: ImGui window titles double as imgui.ini
# persistence keys. Translating them invalidates saved window layouts.
# When i18n lands, each begin_window should grow a stable "##id" suffix
# decoupled from the display label.
#
# Format-string constants are suffixed _FMT and consumed by Crystal's
# String#% at the call site. The subsetter rewrites format placeholders
# to the digit/sign fallback set.

module Gui::Strings
  # PUA glyph constants. Non-text icons that live here so the font
  # subsetter has one canonical source file alongside translatable text.
  # Codepoints from JetBrainsMono Nerd Font (Material Design Icons).
  module Icons
    # Status-bar icons (drawn in draw_window_toggles)
    MONITOR  = "\u{f0379}" # nf-md-monitor
    SETTINGS = "\u{f0493}" # nf-md-cog
    MACHINE  = "\u{f061a}" # nf-md-chip
    STORAGE  = "\u{f09d4}" # nf-md-cassette
    SPEED    = "\u{f04c5}" # nf-md-speedometer
    JOYSTICK = "\u{1F579}" # pf-device-joy-stick
    HELP     = "\u{f0625}" # nf-md-help_circle_outline
    # Recording toggle dot; red while recording.
    RECORDING = "\u{f044a}" # nf-md-record

    # Tape transport buttons (drawn in draw_tape_transport)
    TRANSPORT_SKIP_PREV = "\u{f04ae}" # md-skip_previous
    TRANSPORT_STEP_BACK = "\u{f04d5}" # md-step_backward
    TRANSPORT_STOP      = "\u{f04db}" # md-stop
    TRANSPORT_PLAY      = "\u{f040a}" # md-play
    TRANSPORT_STEP_FWD  = "\u{f04d7}" # md-step_forward
    TRANSPORT_EJECT     = "\u{f01ea}" # md-eject

    # File browser entries
    BROWSER_FOLDER = "\u{f024b}" # md-folder
    BROWSER_FILE   = "\u{f0214}" # md-file

    # Tape playhead marker shown on the row(s) at the current playback
    # position. U+25CF Black Circle.
    PLAYHEAD = "\u{25CF}"
  end

  # ImGui window titles. These double as imgui.ini persistence keys -
  # see file header caveat.
  module Windows
    ABOUT            = "About"
    DISPLAY          = "Display"
    HELP             = "Help"
    MACHINE          = "Machine"
    MACHINE_MISMATCH = "Machine mismatch"
    SETTINGS         = "Settings"
    SPEED            = "Speed"
    STORAGE          = "Storage"
    JOYSTICKS        = "Joysticks"
    OPEN_FILE        = "Open file"
    SAVE_STATE       = "Save state"
    SAVE_RECORDING   = "Save recording"
    RECORDING        = "Recording"
  end

  # Menu bar entries. Top-level menu names share strings with the View
  # menu's window toggles; that's intentional - the toggle entries
  # mirror the corresponding window title.
  module Menus
    # Top-level
    FILE    = "File"
    MACHINE = "Machine"
    VIEW    = "View"
    HELP    = "Help"
    ABOUT   = "About"

    # View > Text size (Gui::UiScale)
    TEXT_SIZE      = "Text size"
    FOLLOW_DISPLAY = "Follow display"
    BORDER         = "Border"

    # File
    OPEN_DOT       = "Open..."
    OPEN_RECENT    = "Open recent"
    CLEAR_RECENT   = "Clear recent"
    SAVE_STATE_DOT = "Save state..."
    EJECT_TAPE     = "Eject tape"
    EJECT_DISK     = "Eject disk"
    QUIT           = "Quit"

    # Recent files annotation (appended to a basename when the file is
    # missing on disk).
    MISSING_SUFFIX = "  (missing)"

    # View (window toggles repeat window titles by design)
    SETTINGS_TOGGLE  = "Settings"
    MACHINE_TOGGLE   = "Machine"
    STORAGE_TOGGLE   = "Storage"
    SPEED_TOGGLE     = "Speed"
    JOYSTICKS_TOGGLE = "Joysticks"
    RECORDING_TOGGLE = "Recording"

    # Border submenu
    BORDER_FULL = "Full"
    BORDER_HALF = "Half"
    BORDER_NONE = "None"

    # Gigascreen submenu
    GIGASCREEN           = "Gigascreen"
    GIGASCREEN_OFF       = "Off"
    GIGASCREEN_SLIDING   = "Sliding window"
    GIGASCREEN_PAIR      = "Odd/even pair"
    GIGASCREEN_INTERLACE = "Scanline interlace"

    # View, leaf items
    FULL_DISPLAY   = "Full display"
    SPEC256_COLOUR = "Spec256 colour"
    ULAX_COLOUR    = "ULAX colour"

    # Machine
    HARD_RESET = "Hard reset"

    # Per-window right-click context menu
    FIT_TO_CONTENT = "Fit to content"
  end

  # Button labels. Format strings suffixed _FMT.
  module Buttons
    # Modal action buttons
    SAVE        = "Save"
    CANCEL      = "Cancel"
    CLOSE       = "Close"
    OVERWRITE   = "Overwrite"
    SWITCH_LOAD = "Switch & Load"

    # Machine panel
    HARD_RESET = "Hard Reset"
    NMI        = "NMI"

    # Recording panel
    SAVE_RECORDING = "Save Recording..."

    # RZX scrubber: detaches the player and resumes live emulation
    # from the current frame. Available throughout playback so the
    # user can abandon a recording at any time.
    RZX_TAKE_CONTROL = "Take Control"
  end

  # Checkbox labels.
  module Checkboxes
    # Settings panel
    USE_TAPE_TRAPS      = "Use tape traps"
    FAST_TAPE_LOADING   = "Fast tape loading"
    AUTO_SWITCH_MACHINE = "Auto-switch machine on snapshot load"

    # Speed panel
    PAUSED = "Paused (F6)"
    TURBO  = "Turbo (F2)"

    # Joystick panel
    KEYBOARD_FALLBACK = "Use keyboard when no gamepad (arrows + Right Ctrl)"

    # Tape browser
    SHOW_METADATA = "Show metadata"
    FOLLOW        = "Follow"
  end

  # Table column headers.
  module Tables
    # Help-shortcuts table
    HELP_KEY    = "Key"
    HELP_ACTION = "Action"

    # Tape browser
    TAPE_NUMBER  = "#"
    TAPE_CONTENT = "Content"
    TAPE_SIZE    = "Size"
    TAPE_LENGTH  = "Length"
  end

  # Multi-line tooltips. Each constant is a single \n-delimited string;
  # callers use the ig_text_multiline helper (added in the
  # imgui_panels.cr migration commit) to emit one ig_text per line.
  module Tooltips
    GIGASCREEN = "Tames gigascreen / interlaced multicolour flicker (Ultraviolet,\n" \
                 "Shock Megademo, ...) on instant-response LCDs.\n" \
                 "Off: raw frames.\n" \
                 "Sliding window: average current + previous frame (ghosts motion).\n" \
                 "Odd/even pair: blend disjoint pairs (no ghost, motion at 25 Hz).\n" \
                 "Scanline interlace: phases on alternate rows (no ghost, no\n" \
                 "flicker even on animation; half vertical resolution)."

    USE_TAPE_TRAPS = "Intercept ROM LD-BYTES and load standard tape blocks instantly."

    FAST_TAPE_LOADING = "Automatically enable Turbo (F2) while a tape is playing."

    AUTO_SWITCH_MACHINE = "When off, a snapshot for the wrong machine opens a confirm popup.\n" \
                          "When on, the emulator switches machines silently before loading."
  end

  # Status-bar icon tooltips. Keyed by the corresponding Icons:: glyph
  # at the call site.
  module IconTooltips
    MONITOR   = "Full display (F5)"
    HELP      = "Help (F1)"
    SETTINGS  = "Settings"
    MACHINE   = "Machine"
    SPEED     = "Speed"
    JOYSTICK  = "Joystick"
    STORAGE   = "Storage"
    RECORDING = "Recording"
  end

  # Storage panel: tape and disk labels.
  module Storage
    # Tab headers
    TAB_TAPE     = "Tape"
    TAB_FLOPPY   = "3\" Floppy"
    TAB_BETADISK = "Betadisk"

    # Tape transport state (right of buttons)
    TAPE_PLAYING  = "Playing"
    TAPE_FINISHED = "Finished"
    TAPE_STOPPED  = "Stopped"

    # Empty states
    NO_TAPE = "No tape"
    NO_DISK = "No disk"

    # Tape segments header (one or the other, depending on whether the
    # tape has a parsed event list)
    SEGMENTS_FMT = "Segments: %d"
    BLOCKS_FMT   = "Blocks: %d"

    # Default group-event label when the tape event has no detail of
    # its own.
    GROUP_FALLBACK = "Group"

    # Disk status block
    MOTOR_ON        = "Motor on"
    IDLE            = "Idle"
    NO_DISK_BODY    = "(no disk inserted)"
    DRIVE_A         = "Drive A:"
    HEAD_FMT        = "Head at cylinder %d"
    WRITE_PROTECTED = "Write-protected (read-only build)"

    # Disk geometry lines (cyl × head/side, sectors / sectors-per-track).
    # The × is U+00D7 (multiplication sign), matching the original strings -
    # not a dash variant, so the LLM.local.md ASCII-dash rule doesn't apply.
    PLUS3_GEOMETRY_FMT    = "Geometry: %d cyl × %d head, %d sectors"
    BETADISK_GEOMETRY_FMT = "Geometry: %d cyl × %d side, %d sectors/track"

    # Beta Disk heatmap legend
    SIDE_0 = "Side 0"
    SIDE_1 = "Side 1"

    # Heatmap access counter (shared by +3 and Beta panels)
    SECTORS_READ_FMT = "%d sectors read"
  end

  # Status bar (the strip at the bottom of the main viewport).
  module Status
    # "arch   N.NN MHz" - consumed by String#% with (display_name, mhz).
    CLOCK_FMT         = "%s   %.2f MHz"
    CLOCK_SPEC256_FMT = "%s (Spec256)   %.2f MHz"
    CLOCK_ULAX_FMT    = "%s (ULAX)   %.2f MHz"
    # Shown in the status bar when a file can't be opened. Consumed by
    # String#% with (basename, error_message).
    LOAD_FAILED_FMT = "Couldn't load %s: %s"
  end

  # Recording window (background RZX capture / rewind).
  module Recording
    DOT              = "\u{25CF}" # status dot, drawn red while recording
    STATUS_RECORDING = "Recording"
    STATUS_IDLE      = "Not recording"
    STATUS_PLAYBACK  = "Playing back an RZX"
    # Consumed by String#% with (frames, seconds).
    CAPTURED_FMT = "%d frames / %.1f s"
    # Capability caption: recording is what enables rewind + save. ON takes
    # the rewind key label via String#%.
    CAPABILITY_ON_FMT = "Rewind (hold %s) and Save enabled"
    CAPABILITY_OFF    = "Start recording to rewind or save"

    # Transport buttons.
    SAVE_RZX = "Save RZX"
    START    = "Start"
    STOP     = "Stop"
    RESTART  = "Restart"

    # Auto-start trigger section.
    AUTOSTART       = "Auto-start"
    ON_START        = "On emulator start"
    ON_RESET        = "On hard reset / machine change"
    ON_TAPE_END     = "On tape end"
    ON_TAKE_CONTROL = "On taking control of a recording"

    # Controls section (rewind key rebind).
    CONTROLS         = "Controls"
    REWIND_KEY_FMT   = "Rewind key: %s"
    REWIND_CAPTURING = "Press a key... (Esc cancels)"
    SET_KEY          = "Set"
  end

  # Modal-dialog body text.
  module Modals
    FILE_EXISTS_OVERWRITE = "File already exists. Overwrite?"
    SNAPSHOT_FOR_FMT      = "This snapshot is for %s."
    SWITCH_PROMPT         = "Switch the emulator and load it?"
  end

  # About-dialog text. VERSION_FMT is filled with TellyPeppr::VERSION.
  module About
    NAME        = "Telly Peppr"
    VERSION_FMT = "version %s"
    AUTHOR      = "Telmo Costa"
    GITHUB_URL  = "https://github.com/telmofcosta/telly_peppr"
  end

  # Keyboard-shortcuts cheat sheet (the floating Help window).
  module Help
    # Header above the shortcut table
    HOTKEYS = "Emulator hotkeys"

    # Shortcut rows {key, action}. Order is presentation order.
    SHORTCUTS = [
      {"F1", "Show help"},
      {"F2", "Toggle Turbo (uncapped speed)"},
      {"F4", "Fit window to focused panel"},
      {"F5", "Full display window (toggle)"},
      {"Esc", "Exit full display window"},
      {"F6", "Toggle pause"},
      {"F7", "Save snapshot (SZX) to disk"},
      {"F11", "Toggle fullscreen"},
    ]
  end

  # Joystick window labels and per-interface descriptions.
  module Joystick
    # Section headers
    EMULATED_INTERFACES = "Emulated interfaces"
    HOST_GAMEPAD        = "Host gamepad"
    INPUT               = "Input"

    # Empty / fallback strings
    NO_GAMEPADS = "No gamepads detected."

    # Slider
    DEADZONE = "Deadzone"

    # Type checkboxes
    TYPE_KEMPSTON   = "Kempston"
    TYPE_SINCLAIR_1 = "Sinclair 1"
    TYPE_SINCLAIR_2 = "Sinclair 2"
    TYPE_CURSOR     = "Cursor"

    # Per-type description (rendered next to the checkbox, dim color).
    # Keyed by the same labels above so the call site can look them up
    # directly from the checkbox label.
    TYPE_DESCRIPTIONS = {
      TYPE_KEMPSTON   => "Most common 8-bit interface. Port 0x1F. Try this first.",
      TYPE_SINCLAIR_1 => "Two-player Sinclair Interface 2. Keys 6/7/9/8/0.",
      TYPE_SINCLAIR_2 => "Player 1 on Sinclair Interface 2. Keys 1/2/4/3/5.",
      TYPE_CURSOR     => "Protek / AGF - keys 5/8/7/6/0 (and Caps Shift).",
    }

    # L/R/U/D/F status indicator glyphs (drawn below the gamepad combo).
    STATUS_GLYPHS = ["L", "R", "U", "D", "F"]

    # Gamepad combo entries
    GAMEPAD_AUTO        = "Auto (first available)"
    GAMEPAD_UNNAMED_FMT = "Gamepad %d"
    GAMEPAD_LABEL_FMT   = "%d: %s"
  end

  # Loose inline labels that don't fit any panel-specific module (slider
  # captions, single-word section heads within a panel).
  module Labels
    VOLUME     = "Volume"
    BORDER     = "Border"
    MACHINE    = "Machine"
    GIGASCREEN = "Gigascreen"
  end

  # Speed panel labels and format strings.
  module Speed
    TARGET_FMT  = "Target: %d%%"
    ACTUAL_FMT  = "Actual: %d%%"
    CPU_MHZ_FMT = "CPU: %.2f MHz"

    # Preset button labels (50%, 100%, ...)
    PRESET_FMT = "%d%%"

    # ImGui slider format string (the slider widget formats the value
    # itself with this printf-style spec).
    SLIDER_PCT_FMT = "%.0f%%"

    # Subsection header above the audio-speed-mode radios.
    AUDIO_HEADER = "Audio at non-100% speed"
  end

  # File browser strings (save-format combo + parent-dir entry).
  module Browser
    PARENT_DIR = ".." # rendered after the folder icon

    SEARCH_HINT = "Search..." # placeholder shown in the empty search box
    NO_MATCHES  = "No matches"

    # Save-format combo labels (the third element in SAVE_FORMATS)
    SAVE_FORMAT_SZX = "SZX"
    SAVE_FORMAT_Z80 = "Z80"
    SAVE_FORMAT_SNA = "SNA"
  end

  # Keyboard panel: PC->Spectrum mapping legend + joystick fallback note.
  # The 40-key Spectrum keycap 2D array stays inline in imgui_panels.cr
  # (hardware depiction, not UI copy; the font subsetter scans it as a
  # named auxiliary input).
  module Keyboard
    MAPPING_HEADER = "PC Keyboard Mapping:"
    SHIFT_LINE     = "Shift = CAPS SHIFT"
    CTRL_LINE      = "Ctrl  = SYMBOL SHIFT"
    ENTER_LINE     = "Enter = ENTER"
    SPACE_LINE     = "Space = SPACE"

    # Joystick-fallback note shown when the keyboard-fallback path is
    # currently active. Three lines, dim color.
    JOYSTICK_FALLBACK_1 = "(Joystick keyboard fallback active:"
    JOYSTICK_FALLBACK_2 = "  arrow keys + Right Ctrl drive the joystick;"
    JOYSTICK_FALLBACK_3 = "  Left Ctrl still works for SYMBOL SHIFT.)"
  end

  # Machine display names, menu entries, and combo strings.
  module Machine
    # Human-readable label for a model key. Used in window titles, the
    # status-bar arch label, the Machine menu, and the machine-mismatch
    # modal. Falls back to a generic "ZX Spectrum" for unknown keys -
    # callers should be passing one of the registered models, but the
    # default avoids a runtime crash on an unexpected value.
    def self.display_name(model : String) : String
      case model
      when "48k"      then "ZX Spectrum 48K"
      when "128k"     then "ZX Spectrum 128K"
      when "+2"       then "ZX Spectrum +2"
      when "+2A"      then "ZX Spectrum +2A"
      when "+3"       then "ZX Spectrum +3"
      when "pentagon" then "Pentagon 128"
      when "zxpoly"   then "ZX-Poly"
      else                 "ZX Spectrum"
      end
    end

    # Machine menu entries: (model key, display label).
    MENU_ITEMS = [
      {"48k", "ZX Spectrum 48K"},
      {"128k", "ZX Spectrum 128K"},
      {"+2", "ZX Spectrum +2"},
      {"+2A", "ZX Spectrum +2A"},
      {"+3", "ZX Spectrum +3"},
      {"pentagon", "Pentagon 128"},
      {"zxpoly", "ZX-Poly"},
    ]

    # Machine-panel combo (igCombo_Str takes null-separated items).
    # NB: \0 followed by digits would be parsed as Crystal octal escape;
    # use \u{0} as the separator.
    PANEL_COMBO = "48K\u{0}128K\u{0}+2\u{0}+2A\u{0}+3\u{0}Pentagon 128\u{0}ZX-Poly\u{0}"

    # Border-mode combo (Settings panel).
    BORDER_COMBO     = "Full\u{0}Half (4:3)\u{0}None\u{0}"
    GIGASCREEN_COMBO = "Off\u{0}Sliding window\u{0}Odd/even pair\u{0}Scanline interlace\u{0}"
  end

  # Audio speed mode label + tooltip. The `case ... in` form gives
  # compile-time exhaustiveness: adding a variant to the enum without a
  # branch here fails the build. Absorbs the old Gui::AudioSpeedModeText
  # module wholesale.
  module AudioSpeed
    def self.label(mode : Spectrum::Audio::SpeedMode) : String
      case mode
      in .drop_frames?     then "Drop frames (default)"
      in .rate_compress?   then "Compress source rate"
      in .resample_linear? then "Linear resample"
      in .wsola?           then "Time-stretch (WSOLA)"
      end
    end

    def self.tooltip(mode : Spectrum::Audio::SpeedMode) : String
      case mode
      in .drop_frames?
        "Pitch is preserved; entire emulator frames of audio are dropped when running fast, " \
        "and silence gaps appear when running slow. Best for casual fast-load."
      in .rate_compress?
        "Pitch shifts with speed (faster = higher). Mixer is driven with a scaled clock so " \
        "every frame contributes audio. No dropouts. Fuse-style."
      in .resample_linear?
        "Pitch shifts with speed. Mixer runs at normal rate, output is linearly resampled. " \
        "Simple and continuous. MAME-style."
      in .wsola?
        "Pitch preserved at any speed. Higher CPU; transient sounds (beeper SFX) may smear. " \
        "Best for AY music demos at slow or fast speed."
      end
    end
  end
end
