# Reproduce 4 key frames from "Across the Edge" by Demarche (Pentagon).
#
# Case 1 - F2200 (~25 s demo): rainbow "presents" text - must show full word
# Case 2 - F2400 (~28 s demo): blue/black checkerboard - must be clean cells
# Case 3 - F3500 (~50 s demo): red wave - must have smooth right-border edge
# Case 4 - F4900 (HIP HOP KING scene): horizontal rainbow stripes spanning
#          paper + border - stripes must align across the paper/border seams
#          (no 1-pixel vertical step). With our default /INT-at-boundary
#          timing the border is 1 row below the paper; MID_FRAME_INT=1
#          (Pentagon /INT 64T before boundary) restores alignment.
#
# Run headless:
#   bin/telly-peppr --headless --script assets/escript/examples/across_edge_repro.escript

machine pentagon
betadisk "across_the_edge_by_demarche_fix_0.trd"

# Pentagon boot menu -> TR-DOS entry (4 x DOWN, then ENTER).
@F150 press CAPS+6 hold=5f
@F170 press CAPS+6 hold=5f
@F190 press CAPS+6 hold=5f
@F210 press CAPS+6 hold=5f
@F250 press ENTER  hold=5f

# RUN "ACROSS"  (CAPS LOCK toggled because filenames are uppercase).
@F340 press R        hold=5f
@F360 press SYMBOL+P hold=5f
@F375 press CAPS+2   hold=5f
@F395 press A        hold=5f
@F415 press C        hold=5f
@F435 press R        hold=5f
@F455 press O        hold=5f
@F475 press S        hold=5f
@F495 press S        hold=5f
@F515 press SYMBOL+P hold=5f
@F535 press ENTER    hold=5f

@F2200 dump-screen /tmp/across-presents.png border
@F2400 dump-screen /tmp/across-checker.png border
@F3500 dump-screen /tmp/across-wave.png border
@F4900 dump-screen /tmp/across-hiphop.png border
@F4901 stop
