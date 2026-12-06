# Windows 7 timer resolution. Compiled only into the Windows 7 build (`-D win7`, `make
# bundle-windows WIN7=1`).
#
# On Windows 7 Crystal's event loop has no high-resolution waitable timer (the
# NtCreateWaitCompletionPacket functions are missing), so `sleep` waits with a millisecond
# timeout that Windows rounds to its timer tick, ~15.6 ms by default. The frame pacer
# (src/gui/app/frame_pacer.cr) and Telly Tunes' audio feeder (5 ms) expect ~1 ms. timeBeginPeriod(1)
# asks Windows for a 1 ms tick while the program runs; timeEndPeriod(1) gives it back.
# Not yet measured on a real Windows 7.

{% if flag?(:win7) %}
  @[Link("winmm")]
  lib LibWinMM
    fun timeBeginPeriod(u_period : UInt32) : UInt32
    fun timeEndPeriod(u_period : UInt32) : UInt32
  end

  LibWinMM.timeBeginPeriod(1)
  at_exit { LibWinMM.timeEndPeriod(1) }
{% end %}
