# Drive the demo to F3499 and save a Pentagon Z80 v3 snapshot.
# Used for cross-emulator comparison (load into ZEsarUX for trace diff).

machine pentagon
betadisk "across_the_edge_by_demarche_fix_0.trd"

@F150 press CAPS+6 hold=5f
@F170 press CAPS+6 hold=5f
@F190 press CAPS+6 hold=5f
@F210 press CAPS+6 hold=5f
@F250 press ENTER  hold=5f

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

@F3499 save-z80 /tmp/f3499.z80
@F3500 stop
