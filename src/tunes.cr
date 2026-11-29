# Telly Tunes: AY/YM music player core. No GUI dependencies.
#
# Every music file is turned into a Song: a list of timestamped chip register
# writes plus what the file says about itself. The Player feeds the writes to
# the emulator's AY chip. See documentation/file_formats/ay_music/ for the formats.
module Tunes
end

require "lha"
require "./spectrum"
require "./tunes/write"
require "./tunes/song"
require "./tunes/formats/psg"
require "./tunes/formats/pt3"
require "./tunes/formats/stc"
require "./tunes/formats/pt2"
require "./tunes/formats/sqt"
require "./tunes/formats/asc"
require "./tunes/formats/ay"
require "./tunes/formats/vgm"
require "./tunes/formats/vtx"
require "./tunes/formats/ym"
require "./tunes/loader"
require "./tunes/notes"
require "./tunes/file_preview"
require "./tunes/player"
require "./tunes/scope_history"
require "./tunes/wav"
