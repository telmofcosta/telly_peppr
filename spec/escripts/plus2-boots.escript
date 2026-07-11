# Golden-file regression: +2 (gray) boots cleanly.
#
# Runs the +2 for 50 frames after power-on and dumps a JSON snapshot to
# stdout. Compared against plus2-boots.expected.json by `make spec-escripts`.
#
# When intentional behaviour changes (new ROM, new contention table, etc.)
# regenerate the expected file with:
#   bin/telly-peppr --headless --script spec/escripts/plus2-boots.escript \
#     > spec/escripts/plus2-boots.expected.json
# Then `git diff` to review what shifted before committing.

machine +2

@F50 save-snapshot -
@F50 stop
