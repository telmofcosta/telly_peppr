# Drive the demo to F3498 and save a Pentagon Z80 v3 snapshot.
# When loaded into ZE with ZE_TRACE_SKIP=1 ZE_TRACE_FRAMES=1, ZE traces
# its frame 2 which corresponds to our F3500 (snap at F3498 end →
# frame 1 = F3499 → frame 2 = F3500).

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

@F3498 save-z80 /tmp/f3498.z80
@F3499 stop
