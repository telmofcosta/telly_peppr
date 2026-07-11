# Boot a .trd disk on Pentagon 128 via TR-DOS.
#
# Pentagon's boot menu has five entries:
#   1. Tape Loader (highlighted by default)
#   2. 128 BASIC
#   3. Calculator
#   4. 48 BASIC
#   5. TR-DOS
#
# To start a disk-based demo we navigate DOWN four times to land on
# TR-DOS, press ENTER to page in the Beta Disk ROM, then type a
# `RUN "FILENAME"` command at the TR-DOS prompt.
#
# Filenames in a TR-DOS catalog are UPPERCASE. The 48K BASIC keyboard
# defaults to lowercase letters after the `RUN` keyword (L cursor), so
# we toggle CAPS LOCK (CAPS+2) before typing the filename. Replace
# `ACROSS` below with the BASIC boot file present in your .trd's
# catalog.
#
# Run headless with:
#   bin/telly-peppr --headless --script assets/escript/examples/trd-load-pentagon.escript

machine pentagon
betadisk "across_the_edge_by_demarche_fix_0.trd"

# Navigate the menu: four DOWN presses land on the TR-DOS entry.
@F150 press CAPS+6 hold=5f
@F170 press CAPS+6 hold=5f
@F190 press CAPS+6 hold=5f
@F210 press CAPS+6 hold=5f
@F250 press ENTER  hold=5f       # enter TR-DOS

# Type: RUN "ACROSS"
@F340 press R        hold=5f      # RUN keyword (K cursor consumes the R)
@F360 press SYMBOL+P hold=5f      # opening "
@F375 press CAPS+2   hold=5f      # CAPS LOCK on (filename is uppercase)
@F395 press A        hold=5f
@F415 press C        hold=5f
@F435 press R        hold=5f
@F455 press O        hold=5f
@F475 press S        hold=5f
@F495 press S        hold=5f
@F515 press SYMBOL+P hold=5f      # closing "
@F535 press ENTER    hold=5f      # run

@F2500 dump-screen /tmp/escript-across-pentagon.png border
@F2501 stop
