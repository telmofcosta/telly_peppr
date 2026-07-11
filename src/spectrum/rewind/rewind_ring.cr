# Per-frame rewind buffer with reverse-delta RAM compression.
#
# Live rewind captures the full machine state every emulated frame so that
# stepping back one frame is a direct restore of the previous entry - no
# keyframe + replay (that's for scrubbing a *recorded* RZX stream; live
# rewind must be frame-precise and instant).
#
# Storing full RAM every frame would cost ~131 KB/frame on 128K (~6 MB/s).
# Instead each entry keeps the small non-RAM state (`T`, provided by the
# caller) in full plus a *reverse delta* for RAM: the bytes needed to turn
# THIS frame's RAM back into the PREVIOUS frame's RAM. Games dirty only a
# few KB of RAM per frame (screen + vars), so ~30 s fits in a few MB.
#
# Indexing: entry `i` holds the state at the start of frame `i` and the
# delta that reverts frame `i`'s RAM to frame `i-1`'s. `capture` is called
# once per forward frame; `step_back` walks newest-first, mutating the live
# RAM in place and returning the state to restore. Bounded by a byte budget
# (oldest entries dropped); `truncate` + `rebaseline` handle branch-on-exit.
#
# `T` is the caller's opaque small-state type (see Api::TellyPeppr's
# MachineState) - the ring never inspects it.

module Spectrum::Rewind
  # Each captured frame is a tuple {state, ram_delta, delta_bytes}: the small
  # state plus the packed reverse delta (and its length) that reverts this
  # frame's RAM to the previous frame's.
  class RewindRing(T)
    getter depth : Int32 = 0
    getter byte_size : Int64 = 0_i64
    @baseline : Array(Bytes)

    # `pages` is the machine's live RAM as an array of page slices (48K: one
    # 48 KB slice; 128K: 8x16 KB). `budget_bytes` caps total stored delta +
    # baseline; oldest entries are dropped past it.
    def initialize(pages : Array(Bytes), @budget_bytes : Int64 = 256_i64 * 1024 * 1024)
      @entries = Deque(Tuple(T, Bytes, Int32)).new
      @baseline = pages.map(&.dup)
    end

    # Record the current frame. `state` is the small state at the start of
    # the NEXT frame (i.e. end of the frame just executed); `pages` is the
    # live RAM now. Computes the reverse delta against the baseline, stores
    # it, and advances the baseline.
    def capture(state : T, pages : Array(Bytes)) : Nil
      delta = encode_reverse_delta(pages)
      @entries.push({state, delta, delta.size})
      @depth += 1
      @byte_size += delta.size
      evict_oldest
    end

    # Seed the very first entry (frame 0 / branch point): no delta is ever
    # applied to it (we never step below it), so it carries an empty delta.
    def seed(state : T) : Nil
      @entries.push({state, Bytes.empty, 0})
      @depth += 1
    end

    # Step back one frame: revert the live RAM to the previous frame using
    # the newest entry's delta, drop that entry, and return the previous
    # entry's state to restore. Returns nil at the tail (can't go earlier).
    def step_back(pages : Array(Bytes)) : T?
      return nil if @entries.size <= 1
      cur = @entries.pop
      @depth -= 1
      @byte_size -= cur[2]
      apply_reverse_delta(pages, cur[1])
      @entries.last[0]
    end

    # True while at least one earlier frame remains to step back to.
    def can_step_back? : Bool
      @entries.size > 1
    end

    # Reset the diff baseline to the current RAM WITHOUT dropping history.
    # Used on rewind exit (branch): step_back already popped the abandoned
    # future, so the ring holds exactly the retained past - we only need the
    # baseline to match the reverted live RAM so the next forward capture
    # diffs against the right frame. The past stays rewindable.
    def reset_baseline(pages : Array(Bytes)) : Nil
      @baseline = pages.map(&.dup)
    end

    def clear : Nil
      @entries.clear
      @depth = 0
      @byte_size = 0_i64
    end

    # --- delta codec ---
    # Packed format, one run per contiguous changed span:
    #   page:u8, offset:u16, len:u16, old_bytes[len]
    # `old_bytes` are the BASELINE (previous-frame) values, so applying the
    # run writes the past back over the present.

    private def encode_reverse_delta(pages : Array(Bytes)) : Bytes
      io = IO::Memory.new
      pages.each_with_index do |page, page_idx|
        base = @baseline[page_idx]
        i = 0
        n = page.size
        while i < n
          if page.unsafe_fetch(i) != base.unsafe_fetch(i)
            run_start = i
            while i < n && page.unsafe_fetch(i) != base.unsafe_fetch(i)
              i += 1
            end
            len = i - run_start
            io.write_byte(page_idx.to_u8)
            write16(io, run_start.to_u16)
            write16(io, len.to_u16)
            io.write(base[run_start, len])                       # old bytes
            base[run_start, len].copy_from(page[run_start, len]) # advance baseline
          else
            i += 1
          end
        end
      end
      io.to_slice
    end

    private def apply_reverse_delta(pages : Array(Bytes), delta : Bytes) : Nil
      pos = 0
      while pos < delta.size
        pi = delta[pos]; pos += 1
        off = read16(delta, pos); pos += 2
        len = read16(delta, pos); pos += 2
        delta[pos, len].copy_to(pages[pi][off, len])
        pos += len
      end
    end

    private def evict_oldest : Nil
      while @byte_size > @budget_bytes && @entries.size > 1
        dropped = @entries.shift
        @depth -= 1
        @byte_size -= dropped[2]
      end
    end

    private def write16(io : IO, v : UInt16) : Nil
      io.write_byte((v & 0xFF).to_u8)
      io.write_byte((v >> 8).to_u8)
    end

    private def read16(data : Bytes, offset : Int32) : UInt16
      data[offset].to_u16 | (data[offset + 1].to_u16 << 8)
    end
  end
end
