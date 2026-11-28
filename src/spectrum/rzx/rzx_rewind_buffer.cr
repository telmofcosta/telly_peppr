# In-memory snapshot ring for RZX playback. Captures the full emulator
# state at periodic frame intervals so the GUI scrubber (or any other
# seek-backwards caller) can restore + fast-forward to land at an
# arbitrary frame.
#
# A snapshot here is the SZX byte buffer for the cpu/ula/memory/ay
# (which already round-trips losslessly for the machines we support),
# plus two pieces SZX does not carry: `ula_frame_boundary`, the absolute
# T-state of the current ULA frame's start, and `m1_fetches`, the CPU's
# monotonic M1-fetch counter. The RZX run-loop drives interrupt timing
# off `m1_fetches`, so restoring it keeps the IC target arithmetic
# consistent with what the snapshot was captured at.

module Spectrum::Rzx
  class RzxRewindBuffer
    # Extra CPU state SZX does not carry but RZX rewind needs for an
    # exact round-trip: the Q-flag tracking pair, EI's one-instruction
    # INT-acceptance suppression flag, and the /INT line latch.
    record CpuExtras,
      q : UInt8,
      last_q : UInt8,
      ei_pending : Bool,
      int_active : Bool,
      int_expire_t : Int64

    # The Spec256 or ULAX state at a capture, which no snapshot format
    # carries. `spec256` and `ulax` are the loaded colour the capture belongs
    # to. `memory` is their colour memory and video memory, deflated; `planes`
    # and `machine` are the registers that go with them.
    record Colour,
      spec256 : Spectrum::Spec256::State?,
      ulax : Spectrum::Ulax::State?,
      memory : Bytes,
      planes : Array(Spectrum::Spec256::PlaneState)?,
      machine : Spectrum::Ulax::PointMachine::Saved?

    record Snapshot,
      frame_index : Int32,
      szx_bytes : Bytes,
      ula_frame_boundary : Int64,
      cpu_tstates : Int64,
      m1_fetches : UInt64,
      cpu_extras : CpuExtras,
      colour : Colour? = nil

    getter snapshots : Array(Snapshot)

    # `initial_capacity` is the expected number of snapshots, used to
    # pre-size the backing array so push() doesn't need to reallocate
    # during normal forward playback. The caller computes it from the
    # recording's frame count: `(frame_count / STEP) + 1`. A value of 0
    # (the default) gives an unsized array.
    def initialize(initial_capacity : Int32 = 0)
      @snapshots = Array(Snapshot).new(initial_capacity)
    end

    # Append a snapshot. The caller is responsible for ensuring snapshots
    # are pushed in increasing frame_index order; the binary-search
    # contract of `nearest_at_or_before` depends on it.
    def push(snapshot : Snapshot) : Nil
      @snapshots << snapshot
    end

    # Returns the latest snapshot whose `frame_index` is <= `target`, or
    # nil when no such snapshot exists (target is before the first capture).
    def nearest_at_or_before(target : Int32) : Snapshot?
      return if @snapshots.empty?
      # Binary search: rightmost snapshot with frame_index <= target.
      lo = 0
      hi = @snapshots.size - 1
      best : Snapshot? = nil
      while lo <= hi
        mid = (lo + hi) // 2
        snap = @snapshots[mid]
        if snap.frame_index <= target
          best = snap
          lo = mid + 1
        else
          hi = mid - 1
        end
      end
      best
    end

    def clear : Nil
      @snapshots.clear
    end

    def size : Int32
      @snapshots.size
    end
  end
end
