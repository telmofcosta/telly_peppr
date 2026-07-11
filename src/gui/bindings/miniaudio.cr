# Crystal FFI for the miniaudio glue (vendor/ma_glue.c). Opaque-pointer
# API - all struct layouts stay on the C side, which means the binding
# is robust to miniaudio version bumps.
#
# `available_read` reports the ring-buffer fill in *frames* (not bytes
# or samples). The drift corrector reads that as its queue-depth signal
# and nudges the mixer's effective sample rate toward a setpoint.
@[Link(ldflags: "-lminiaudio")]
lib LibMA
  type Glue = Void

  fun init = ma_glue_init(sample_rate : UInt32, channels : UInt32, rb_frames : UInt32) : Glue*
  fun uninit = ma_glue_uninit(g : Glue*) : Void
  fun start = ma_glue_start(g : Glue*) : Int32
  fun stop = ma_glue_stop(g : Glue*) : Int32
  fun push = ma_glue_push(g : Glue*, samples : Float32*, frames : UInt32) : UInt32
  fun available_read = ma_glue_available_read(g : Glue*) : UInt32
  fun available_write = ma_glue_available_write(g : Glue*) : UInt32
end
