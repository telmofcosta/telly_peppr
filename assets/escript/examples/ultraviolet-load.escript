# Reproduce "Ultraviolet Gamma 2.4" by Hooy-Program (Forever 2017, 128K).
#
# F6000 (~120 s on the reference recording, tmp/ultraviolet.mp4) shows
# the demo's "interlaced single-line multicolour" outbordering effect:
# horizontal coloured stripes that must span paper + border seamlessly.
# Before the painter-anchor fix on 2026-05-31, paper-attribute live-reads
# were 226T off per scanline on 128K, producing a 3-vertical-band split
# (left border / paper / right border showing three different colours
# on each stripe row).
#
# This is a multi-load tape (BASIC loader + 8 CODE blocks). Headless
# runs default to tape-traps-off; opt back in for the auto-play /
# auto-stop per-block behaviour the demo needs.
#
# Run headless:
#   ESCRIPT_TAPE_TRAPS=1 bin/telly-peppr --headless --script \
#     assets/escript/examples/ultraviolet-load.escript

machine 128k
tape    "tmp/demos/ultraviolet-gamma2.4.tap"

@F100  press ENTER
@F6000 dump-screen /tmp/ultraviolet-f6000.png border
@F6001 stop
