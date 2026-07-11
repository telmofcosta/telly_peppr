# Drive a 128K boot menu into "Tape Loader" and start the tape.
#
# The 128K menu's first entry already runs LOAD "". Press ENTER to select
# it, then start the tape. The menu finishes drawing around F80, so
# pressing earlier silently drops the key.
#
# Replace the load path with your own .tap or .tzx before running.
# Run headless with:
#   bin/telly-peppr --headless --script assets/escript/examples/tape-load-128k.escript

machine 128k
tape    "Renegade_128K-speedlock3.tzx"

@F100  press ENTER
@F110  tape-play

@F2400 dump-screen /tmp/escript-renegade-128k.png
@F2401 stop
