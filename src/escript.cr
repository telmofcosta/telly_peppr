# Emulator Script Format (`.escript`).
#
# A line-oriented script that drives Api::TellyPeppr over time: load a file,
# schedule keypresses and dumps at known T-states or frames, terminate
# cleanly. See documentation/escript.md for the full syntax reference.
module Escript
end

require "./api"
require "./escript/lexer"
require "./escript/parser"
require "./escript/runner"
