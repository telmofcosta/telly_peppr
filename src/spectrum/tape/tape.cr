# A segment represents one logical block on the tape (e.g. a program header,
# a data block, a tone). Stores metadata for the UI and the pulse range.
struct Spectrum::Tape::Segment
  getter name : String
  getter block_type : UInt8
  getter pulse_start : Int32
  getter pulse_count : Int32
  getter data_size : Int32
  getter loader_name : String?

  def initialize(@name, @block_type, @pulse_start, @pulse_count, @data_size,
                 @loader_name : String? = nil)
  end
end

# Raw data block from a tape file, stored alongside pulse data to support speed loading (ROM trap).
# Each block corresponds to one segment and contains the full block bytes (flag byte + payload +
# checksum) as they would be read by the ROM's LD-BYTES routine.
struct Spectrum::Tape::Block
  # Raw block data: [flag_byte, payload_bytes..., checksum_byte].
  getter data : Bytes

  # Index of the segment this block belongs to.
  getter segment_index : Int32

  def initialize(@data : Bytes, @segment_index : Int32)
  end
end

# A Tape::Event is one row in the tape browser UI. Every TZX block produces at least one event.
# Data-bearing blocks also have a matching Tape::Segment; `segment_index` links the two (or is -1 for
# structural events like Group Start, Pure Tone, Pause, etc.).
struct Spectrum::Tape::Event
  enum Kind
    StandardData
    TurboData
    PureTone
    PulseSequence
    PureData
    DirectRecording
    Pause
    GroupStart
    GroupEnd
    LoopStart
    LoopEnd
    StopIf48K
    SignalLevel
    TextDescription
    MessageBlock
    ArchiveInfo
    HardwareType
    CustomInfo
    Jump
    Call
    Return
    Select
    Unsupported
  end

  getter kind : Kind
  getter label : String
  getter detail : String
  getter pulse_start : Int32
  getter pulse_count : Int32
  getter segment_index : Int32
  getter loader_name : String?

  def initialize(@kind, @label, @detail, @pulse_start, @pulse_count = 0,
                 @segment_index = -1, @loader_name = nil)
  end

  def data_event? : Bool
    @segment_index >= 0
  end

  # Visual category for the tape browser, used to tint rows by role.
  # Exhaustive `case` so adding a new Kind forces a category decision.
  enum Category
    Data
    Turbo
    Timing
    Flow
    Meta
  end

  def category : Category
    case @kind
    in .standard_data?, .pure_data?, .direct_recording? then Category::Data
    in .turbo_data?                                     then Category::Turbo
    in .pure_tone?, .pulse_sequence?, .pause?, .signal_level?
      Category::Timing
    in .group_start?, .group_end?, .loop_start?, .loop_end?, .stop_if48_k?,
       .jump?, .call?, .return?, .select?
      Category::Flow
    in .text_description?, .message_block?, .archive_info?,
       .hardware_type?, .custom_info?, .unsupported?
      Category::Meta
    end
  end
end

# Tape player for ZX Spectrum tape emulation.
#
# Converts a sequence of pulse durations (in T-states) into a real-time
# EAR signal that the ULA feeds back to the CPU on port 0xFE bit 6.
#
# A "pulse" is a half-period: the signal stays at the current level for
# the pulse's duration, then flips. The player tracks elapsed T-states
# and advances through pulses accordingly.
#
# Usage:
#   tape = Spectrum::Tape::Cassette.new
#   tape.add_pulse(2168)   # add individual pulses
#   tape.playing = true    # start playback
#   level = tape.ear_bit(cpu.tstates)  # read current EAR state
#
class Spectrum::Tape::Cassette
  # Current signal level (false = low, true = high). Dual-purpose:
  #   * Parse time: alternation tracker - `add_pulse` toggles it, then
  #     emits a pulse at the new level. `add_pulse_at` and `level=` force
  #     it without toggling. The initial value (low) represents tape
  #     silence, so the first `add_pulse` produces an immediate LOW→HIGH
  #     edge, matching real cassette behaviour.
  #   * Run time: the level returned to the CPU on the most recent
  #     `ear_bit` call. Updated to `pulse_levels[pulse_index]` as pulses
  #     are consumed.
  property? level : Bool = false

  # Index of the current pulse in the pulse array.
  getter pulse_index : Int32 = 0

  # T-state at which the current pulse started playing. Exposed for
  # debugger diagnostics so callers can compute time-into-current-pulse.
  getter pulse_start_tstates : Int64 = 0

  # Whether the tape is currently playing.
  property? playing : Bool = false

  # True if the most recent transition from stopped to playing was driven by
  # the ROM tape trap, not by an explicit user action (UI Play, escript
  # `tape-play`, `Api::TellyPeppr#tape_play`). Tracked so the trap can stop the
  # tape again after consuming a block - mirroring Fuse's `tape_autoplay`
  # behaviour where auto-started tapes auto-stop at block boundaries while
  # manually-played tapes keep running. Cleared by `play` and `resume`
  # (manual entry points); set by the trap right after it calls `resume`.
  property? autostarted_by_trap : Bool = false

  # The pulse durations array. Each entry is a duration in T-states for one half-period of the
  # signal. Int64 to accommodate long pauses (e.g. 65535ms ≈ 229M T-states).
  getter pulses : Array(Int64) = Array(Int64).new

  # Per-pulse line level - `pulse_levels[i]` is the EAR signal held during `pulses[i]`. Filled in
  # lock-step with `pulses` by `add_pulse` / `add_pulse_at`. Without this array we couldn't
  # represent forced-LOW pauses correctly: pure alternation makes a pause's two pulses toggle twice
  # and end at the wrong polarity for the bulk of its duration.
  getter pulse_levels : Array(Bool) = Array(Bool).new

  # Tape segments - logical blocks with metadata for the UI.
  getter segments : Array(Segment) = Array(Segment).new

  # Tape events - one row per TZX block (data and structural). Populated by
  # `TzxFile.load`; `TapFile.load` only emits data events.
  getter events : Array(Event) = Array(Event).new

  # Source file basename, set by Api::TellyPeppr#load_file. Displayed in
  # the Tape panel; nil for tapes built programmatically (e.g. tests).
  property file_name : String? = nil

  # Raw data blocks for speed loading (ROM trap). Each entry maps a segment index to its raw bytes
  # (flag + payload + checksum). Only standard-speed blocks (TAP, TZX 0x10) populate this -
  # turbo/custom blocks are absent and will fall back to real-time pulse playback.
  getter blocks : Array(Block) = Array(Block).new

  # Optional debug log of EAR transitions (one entry per actual edge - consecutive same-level pulses
  # don't produce duplicate entries). Use `enable_transition_log` to start recording from the next
  # playback step. Useful for diffing the EAR signal against a reference emulator when debugging
  # speedlock-class loaders.
  getter transition_log : Array({Int64, Bool})? = nil

  # Adds an alternating pulse: `@level` toggles, then the line is held at
  # the new `@level` for `duration` T-states. Each pulse is one half-cycle
  # of the recorded audio waveform - an edge transition followed by holding
  # the new level. Used for pilot tones, sync pulses, and bit-encoded data -
  # anything that follows the natural alternation pattern of TZX/TAP
  # encoding. Toggle-before-hold matches real cassette physics: the first
  # pulse after silence produces an immediate edge, not silence-extended.
  #
  # A duration of 0 is an edge that takes no time: the level toggles and no
  # pulse is stored, as libspectrum and ZEsarUX both play it. Zero-duration
  # pulses sometimes appear as padding in TZX `0x13` Pulse Sequence blocks
  # (e.g. SpeedLock 2.5's decryption-tone pairs always carry 12 slots, of
  # which only the leading 6 are non-zero). Storing none keeps them from
  # colliding with the stop-marker sentinel used by `add_stop_marker`.
  def add_pulse(duration : Int64) : Nil
    if duration <= 0
      @level = !@level
      return
    end
    @level = !@level
    @pulses << duration
    @pulse_levels << @level
  end

  # :ditto:
  def add_pulse(duration : Int32) : Nil
    add_pulse(duration.to_i64)
  end

  # Adds *count* identical pulses of the given duration.
  def add_pulses(duration : Int32, count : Int32) : Nil
    count.times { add_pulse(duration) }
  end

  # Adds a forced-level pulse: the line is held at `level` for `duration` T-states, and `@level` is
  # set to that value (no auto-toggle). Used for the silent portion of post-block pauses (TZX spec:
  # pause holds line LOW for its full duration), TZX 0x2B Set Signal Level, and similar cases where
  # the next pulse should not alternate from the previous one.
  def add_pulse_at(duration : Int64, level : Bool) : Nil
    @pulses << duration
    @pulse_levels << level
    @level = level
  end

  # :ditto:
  def add_pulse_at(duration : Int32, level : Bool) : Nil
    add_pulse_at(duration.to_i64, level)
  end

  # Adds a stop marker - a zero-duration sentinel that halts playback when reached. Used by TZX
  # block 0x20 (pause=0), and by 0x2A only when the host machine is a 48K Spectrum. The sentinel is
  # *consumed* on stop (pulse_index advances past it) so that a subsequent `resume` starts on the
  # next block rather than re-hitting the same marker.
  def add_stop_marker : Nil
    @pulses << 0_i64
    @pulse_levels << @level # never consumed; kept in sync for indexing
  end

  # Starts capturing EAR transitions to `transition_log`. Each transition is recorded as
  # `{tstate_when_pulse_started, new_level}`. Call once before `play` to capture the full session,
  # or mid-session to capture a window. Stop with `disable_transition_log`.
  def enable_transition_log : Nil
    @transition_log = Array({Int64, Bool}).new
  end

  def disable_transition_log : Nil
    @transition_log = nil
  end

  # Records a segment with metadata for the UI.
  def add_segment(segment : Segment) : Nil
    @segments << segment
  end

  # Records a UI event.
  def add_event(event : Event) : Nil
    @events << event
  end

  # Returns the index of the first data segment at or after pulse_start,
  # or -1 if none exists. Used by the UI to map clicks on structural events
  # (Group Start, Pure Tone, etc.) to the next loadable block.
  def segment_at_or_after(pulse_start : Int32) : Int32
    @segments.each_with_index do |seg, i|
      return i if seg.pulse_start >= pulse_start
    end
    -1
  end

  # Wall-clock seconds spanned by pulses[from, count]. Stop markers are zero-duration sentinels so
  # they contribute nothing. Uses the Spectrum's 3.5 MHz clock to convert T-states to seconds.
  CLOCK_HZ = 3_500_000.0

  def pulse_range_seconds(from : Int32, count : Int32) : Float64
    return 0.0 if count <= 0 || from < 0 || from >= @pulses.size
    last = {from + count, @pulses.size}.min
    total : Int64 = 0
    (from...last).each do |i|
      total += @pulses[i]
    end
    total / CLOCK_HZ
  end

  # Stores a raw data block for speed loading, associated with the most recently added segment.
  def add_block(data : Bytes) : Nil
    @blocks << Block.new(data, @segments.size - 1)
  end

  # Returns the raw data block for the given segment index, or nil if
  # no block data is available (e.g. turbo/custom blocks).
  def block_for_segment(segment_index : Int32) : Block?
    @blocks.find { |block| block.segment_index == segment_index }
  end

  # Returns the segment index and raw block of the standard-speed block
  # the tape is currently sitting on (or about to enter, if between
  # segments), or nil if there is none. Used by the ROM tape trap to
  # decide whether to intercept a `LD-BYTES` call. Does not mutate tape
  # state - the caller decides whether to consume after applying the
  # block.
  #
  # Note we can't reuse `segment_at_or_after`: that one finds segments
  # whose *start* is at-or-after the cursor, which skips the segment the
  # cursor is already inside. After the ROM RETs from a trapped header
  # read, the tape drifts forward a few pilot pulses (the ROM reads $FE
  # while doing its book-keeping) before calling `LD-BYTES` again for
  # the data block - without this distinction the trap would skip past
  # the very segment it just entered.
  def next_standard_block_at_or_after_position : {Int32, Block}?
    seg_idx = -1
    @segments.each_with_index do |seg, i|
      if @pulse_index < seg.pulse_start + seg.pulse_count
        seg_idx = i
        break
      end
    end
    return if seg_idx < 0
    block = block_for_segment(seg_idx)
    return if block.nil?
    {seg_idx, block}
  end

  # Advances the pulse cursor past the end of the given segment and keeps playback running if pulses
  # remain. Used by the ROM tape trap after it has handed a block's bytes to the CPU - the tape is
  # conceptually "still spinning" between trap calls, so the next standard block is ready to be
  # picked up by the next trap. Distinct from `seek_to_segment`, which is a user-driven track skip
  # and halts the motor.
  def consume_segment(segment_index : Int32, tstates : Int64) : Nil
    return if segment_index < 0 || segment_index >= @segments.size
    seg = @segments[segment_index]
    end_pulse = seg.pulse_start + seg.pulse_count
    @pulse_index = end_pulse
    @pulse_start_tstates = tstates
    @level = @pulse_levels[@pulse_index]? || false
    @playing = @pulse_index < @pulses.size
  end

  # Starts playback from the beginning at the given T-state.
  def play(tstates : Int64) : Nil
    @pulse_index = 0
    @pulse_start_tstates = tstates
    @level = @pulse_levels.first? || false
    @playing = true
    @autostarted_by_trap = false
    if log = @transition_log
      log << {tstates, @level}
    end
  end

  # Returns the current EAR bit value (0x40 or 0x00) for port 0xFE bit 6,
  # advancing through pulses as needed based on the current T-state count.
  #
  # When the tape is not playing or has finished, returns 0x40 (high / no signal).
  def ear_bit(tstates : Int64) : UInt8
    return 0x40_u8 unless @playing
    return stop_and_high unless @pulse_index < @pulses.size

    # Advance through completed pulses.
    elapsed = tstates - @pulse_start_tstates
    while @pulse_index < @pulses.size
      duration = @pulses[@pulse_index]
      # Zero-duration pulse is a stop marker - halt playback and consume the sentinel so the next
      # `resume` starts on the following block instead of re-stopping on this same marker.
      return consume_stop_marker_and_high(tstates) if duration == 0
      break if elapsed < duration
      elapsed -= duration
      @pulse_start_tstates += duration
      @pulse_index += 1
      if @pulse_index < @pulse_levels.size
        new_level = @pulse_levels[@pulse_index]
        if new_level != @level
          @level = new_level
          if log = @transition_log
            log << {@pulse_start_tstates, new_level}
          end
        end
      end
    end

    # If all pulses consumed, tape has finished.
    return stop_and_high unless @pulse_index < @pulses.size

    @level ? 0x40_u8 : 0x00_u8
  end

  # Returns true if the tape has reached the end of all pulses.
  def finished? : Bool
    @pulse_index >= @pulses.size
  end

  # Resets the tape to the beginning (stopped).
  def rewind : Nil
    @pulse_index = 0
    @pulse_start_tstates = 0
    @level = @pulse_levels.first? || false
    @playing = false
  end

  # Returns the index of the segment containing the current pulse position,
  # or -1 if no segments exist or the position is past all segments.
  def current_segment_index : Int32
    @segments.each_with_index do |seg, i|
      if @pulse_index >= seg.pulse_start && @pulse_index < seg.pulse_start + seg.pulse_count
        return i
      end
    end
    @segments.size > 0 && @pulse_index >= @segments.last.pulse_start ? @segments.size - 1 : -1
  end

  # Seeks the tape to the start of the given segment. Stops playback - changing tracks always halts
  # the motor on a real cassette deck, and the user must press Play to start the new track.
  def seek_to_segment(index : Int32, tstates : Int64) : Nil
    return if index < 0 || index >= @segments.size
    seg = @segments[index]
    @pulse_index = seg.pulse_start
    @pulse_start_tstates = tstates
    @level = @pulse_levels[@pulse_index]? || false
    @playing = false
  end

  # Advances the tape past the current segment to the start of the next one.
  # Stops playback - `seek_to_segment` already enforces that on the in-range
  # branch; the past-last-segment branch sets it explicitly.
  def advance_to_next_segment(tstates : Int64) : Nil
    cur = current_segment_index
    next_idx = cur + 1
    if next_idx < @segments.size
      seek_to_segment(next_idx, tstates)
    else
      @pulse_index = @pulses.size
      @playing = false
    end
  end

  # Resumes playback from the current position at the given T-state.
  def resume(tstates : Int64) : Nil
    @pulse_start_tstates = tstates
    @playing = true
    @autostarted_by_trap = false
  end

  # Stops playback and returns the "no signal" EAR value.
  private def stop_and_high : UInt8
    @playing = false
    0x40_u8
  end

  # Stops playback after consuming a stop-marker sentinel: advances past the zero-duration pulse so
  # a subsequent `resume` plays the next block. `pulse_start_tstates` is rebased so the resumed run
  # measures elapsed time from the resume point, not from before the stop.
  private def consume_stop_marker_and_high(tstates : Int64) : UInt8
    @pulse_index += 1
    @pulse_start_tstates = tstates
    if @pulse_index < @pulse_levels.size
      @level = @pulse_levels[@pulse_index]
    end
    stop_and_high
  end
end
