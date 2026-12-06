# Runtime driver for an RZX recording. Holds the parse result plus the
# pointers needed during playback: which frame is next, how far into that
# frame's IN byte array we've read, and which array to read from for repeat
# frames.
#
# The frame loop reads `next_ic` once per frame to decide how many M1 fetches
# to run before raising the next INT. The IO shim reads `next_in_byte` on
# every CPU IN instruction. When `frame_index` walks off the end, the player
# is exhausted and the surrounding emulator detaches it.

module Spectrum::Rzx
  class RzxPlayer
    getter recording : RzxFile::Recording
    getter frame_index : Int32 = 0
    getter in_index : Int32 = 0
    @last_ic : UInt16 = 0_u16

    # Sticky flag set by `RzxIOShim` the first time the CPU's IN reads
    # exceed what the recording logged for the current frame - i.e. the
    # CPU diverged from the recorder. The emulator's frame loop checks
    # this at the next frame boundary and calls `detach_rzx_player`, so
    # playback ends gracefully and live emulation resumes from whatever
    # state the divergence left us in (matching Fuse's behaviour, see
    # `~/mywork/external/fuse-1.7.0/periph.c:320-337`).
    @desync : Bool = false

    def initialize(@recording : RzxFile::Recording)
    end

    def desync? : Bool
      @desync
    end

    # The snapshot the recording loads just before it plays frame `idx`, if it
    # has one.
    def intermission_at(idx : Int32) : RzxFile::Snapshot?
      @recording.intermissions.find(&.frame.==(idx)).try(&.snapshot)
    end

    def mark_desync : Nil
      @desync = true
    end

    # M1-fetch budget for the *next* frame to play. Reading does not advance
    # the player; call `advance_frame` after the frame is done.
    def next_ic : UInt16
      ensure_in_bounds
      @recording.frames[@frame_index].ic
    end

    # The next byte the CPU's IN instruction should see. Bumps the in-frame
    # cursor. Raises if the recording is exhausted or if the frame's IN
    # array is shorter than the running CPU has actually requested - which
    # is the right behaviour: divergent CPU emulation should fail loudly at
    # the point of divergence rather than silently desyncing.
    def next_in_byte : UInt8
      ensure_in_bounds
      frame = @recording.frames[@frame_index]
      if @in_index >= frame.ins.size
        raise IndexError.new(
          "RZX playback desync: frame #{@frame_index} only logged " \
          "#{frame.ins.size} IN reads, CPU requested a #{@in_index + 1}th. " \
          "Frame IC = #{frame.ic}. " \
          "This typically means our CPU diverged from the recorder's - " \
          "an undocumented Z80 flag, a contention difference around INT, " \
          "or a peripheral side effect the recorder modelled and we don't.")
      end
      byte = frame.ins[@in_index]
      @in_index += 1
      byte
    end

    # Advance to the next frame. Returns true if there is more to play, false
    # when the recording is exhausted. The emulator's RZX-aware frame loop
    # calls this at the end of every frame and detaches the player on false.
    def advance_frame : Bool
      @frame_index += 1
      @in_index = 0
      @frame_index < @recording.frames.size
    end

    def exhausted? : Bool
      @frame_index >= @recording.frames.size
    end

    # Seek the player to the start of `idx`-th frame. The caller is
    # responsible for restoring the matching CPU/ULA/memory state
    # *before* invoking this; otherwise the next `IN` read will desync
    # against the recording. `Api::TellyPeppr#seek_rzx_to_frame` is the
    # supported path.
    def rewind_to_frame(idx : Int32) : Nil
      if idx < 0 || idx > @recording.frames.size
        raise IndexError.new(
          "RZX seek target #{idx} outside [0, #{@recording.frames.size}]")
      end
      @frame_index = idx
      @in_index = 0
    end

    private def ensure_in_bounds : Nil
      raise IndexError.new("RZX player exhausted") if exhausted?
    end
  end

  # IOBus shim wrapping the real ULA. On reads, returns recorded bytes from
  # the player and bypasses the underlying hardware - this is precisely what
  # makes RZX immune to floating-bus / unemulated-peripheral differences.
  # Writes pass through unchanged because the spec only records the values
  # the CPU read, not those it wrote.
  class RzxIOShim < Z80::IOBus
    getter wrapped : Z80::IOBus
    getter player : RzxPlayer
    # Optional CPU reference. Only used to enrich the IndexError raised
    # by the player on desync with PC / register / memory context, which
    # makes the divergence point traceable in field reports. Default nil
    # keeps existing call sites (tests, headless callers without a CPU
    # at construction time) working unchanged.
    @cpu : Z80::CPU? = nil

    def initialize(@wrapped : Z80::IOBus, @player : RzxPlayer, @cpu : Z80::CPU? = nil)
    end

    def read(port : UInt16) : UInt8
      @on_io_read.try &.call(port)
      @wrapped.on_io_read.try &.call(port)
      @player.next_in_byte
    rescue ex : IndexError
      # The CPU diverged from the recorder - it's about to do an `IN`
      # the recording didn't log. Match Fuse / libspectrum: stop driving
      # the recording, fall back to the live IO bus for this read, and
      # let the emulator detach the player at the next frame boundary
      # (see `Api::TellyPeppr#run_rzx_frame`). The recording ends early
      # but the session survives.
      unless @player.desync?
        # Log the rich diagnostic exactly once. Subsequent reads in the
        # same frame would also have raised; they now go straight to
        # the wrapped bus without log spam.
        dump_desync_diagnostic(port, ex)
        @player.mark_desync
      end
      @wrapped.read(port)
    end

    private def dump_desync_diagnostic(port : UInt16, ex : Exception) : Nil
      cpu = @cpu
      return unless cpu
      STDERR.puts "[RZX desync] port=#{"0x%04x" % port} #{ex.message}"
      STDERR.puts "  PC=#{"0x%04x" % cpu.pc} SP=#{"0x%04x" % cpu.sp} " \
                  "I=#{"0x%02x" % cpu.i} R=#{"0x%02x" % cpu.r}"
      STDERR.puts "  AF=#{"0x%04x" % cpu.af} BC=#{"0x%04x" % cpu.bc} " \
                  "DE=#{"0x%04x" % cpu.de} HL=#{"0x%04x" % cpu.hl}"
      STDERR.puts "  IX=#{"0x%04x" % cpu.ix} IY=#{"0x%04x" % cpu.iy} " \
                  "IM=#{cpu.im} IFF1=#{cpu.iff1?} IFF2=#{cpu.iff2?}"
      bytes = ((cpu.pc &- 8_u16)..(cpu.pc &+ 15_u16))
        .map { |addr| "%02x" % cpu.memory.read(addr.to_u16) }
        .join(" ")
      STDERR.puts "  bytes at PC-8..PC+15: #{bytes}"
    end

    def write(port : UInt16, value : UInt8) : Nil
      @on_io_write.try &.call(port, value)
      @wrapped.write(port, value)
    end
  end
end
