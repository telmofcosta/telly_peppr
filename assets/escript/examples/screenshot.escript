# Boot the 48K BASIC ROM, capture a screenshot, exit.
#
# Run with:
#   bin/telly-peppr --headless --script assets/escript/examples/screenshot.escript

machine 48k

@F100 dump-screen /tmp/escript-screenshot.png
@F101 stop
