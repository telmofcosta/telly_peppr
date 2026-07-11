# Golden-file regression: +2A (black, +3 architecture) boots cleanly.
#
# Runs the +2A for 50 frames after power-on and dumps a JSON snapshot to
# stdout. Compared against plus2a-boots.expected.json by `make golden`.
#
# When intentional behaviour changes (new ROM, new contention table, etc.)
# regenerate the expected file with:
#   bin/telly-peppr --headless --script spec/escripts/plus2a-boots.escript \
#     > spec/escripts/plus2a-boots.expected.json
# Then `git diff` to review what shifted before committing.

# +2A boot is slower than 128K-class machines because it walks the RAM
# test through all 8 pages plus runs DOS init before reaching the menu.
# Sampling at F1000 gives a stable post-menu state rather than catching
# the snapshot mid-RAM-test.
machine +2A

@F1000 save-snapshot -
@F1000 stop
