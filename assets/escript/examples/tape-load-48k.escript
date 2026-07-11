# Drive the 48K BASIC ROM into LOAD "" and start the tape.
#
# In 48K BASIC keyword mode, LOAD is a single keypress (J), and " is
# SYMBOL+P. The boot sequence is therefore J, SYMBOL+P, SYMBOL+P, ENTER,
# tape-play.
#
# 48K ROM init runs through a memory test before the BASIC editor is
# ready to accept keys; pressing earlier than ~F250 silently drops the
# keystroke. F260 is a safe first-press anchor.
#
# Replace the load path with your own .tap or .tzx before running.
# Run headless with:
#   bin/telly-peppr --headless --script assets/escript/examples/tape-load-48k.escript

machine 48k
tape    "Chuckie_Egg.tap"

# Wait for BASIC to settle, then type LOAD "" ENTER.
@F260  press J
@F270  press SYMBOL+P
@F280  press SYMBOL+P
@F290  press ENTER
@F300  tape-play

@F2400 dump-screen /tmp/escript-chuckie-egg.png
@F2401 stop
