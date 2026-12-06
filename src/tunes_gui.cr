# Telly Tunes window: GLFW + OpenGL + Dear ImGui on top of the Tunes core.
#
# Kept apart from src/tunes.cr so the core (and its specs) never needs the GUI
# libraries.
require "./tunes"
require "./gui/bindings/glfw"
require "./gui/bindings/gl"
require "./gui/bindings/imgui"
require "./gui/bindings/mac_open"
require "./gui/core/audio"
require "./gui/core/monitors"
require "./gui/core/ui_scale"
require "./gui/widgets/file_list"
require "./config/paths"

module TunesGui
end

require "./tunes_gui/settings"
require "./tunes_gui/info_table"
require "./tunes_gui/spin_lock"
require "./tunes_gui/latest_worker"
require "./tunes_gui/song_cache"
require "./tunes_gui/file_preview_panel"
require "./tunes_gui/piano_roll"
require "./tunes_gui/song_loader"
require "./tunes_gui/scopes"
require "./tunes_gui/audio_feeder"
require "./tunes_gui/gl_context"
require "./tunes_gui/app"
