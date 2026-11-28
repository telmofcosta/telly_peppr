# Files macOS opens with the app (vendor/mac_open.m). Only built on macOS.
{% if flag?(:darwin) %}
  @[Link(ldflags: "-lmacopen")]
  lib LibMacOpen
    fun take = mac_open_take : UInt8*
  end
{% end %}
