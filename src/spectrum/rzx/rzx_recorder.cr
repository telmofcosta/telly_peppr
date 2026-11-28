# Live RZX recorder - the write-side mirror of `RzxPlayer` / `RzxIOShim`.
#
# Where playback *feeds* the CPU recorded `IN` bytes and drives it by a
# per-frame fetch count, the recorder *observes* a live session: it tees
# every `IN` the CPU reads (via `RzxRecordTap`) and, each time /INT is
# raised, packages the accumulated bytes with the M1-fetch count since the
# previous interrupt into an `RzxFile::Frame`. The emulator captures an SZX
# image at `start` (the frame-0 boot state) and calls `commit_frame` once per
# live frame; `to_rzx_bytes` then serialises a complete, replayable recording.
#
# For a faithful round-trip the session must start from a clean CPU state
# (fresh boot / hard reset), because the RZX container can only carry the
# SZX-representable machine state - not the transient flags (Q, EI-pending,
# /INT latch) the in-memory rewind buffer keeps out of band.
#
# A recorder can also start with frames already in it: a branch of a played
# recording keeps that recording's snapshot, frames and intermissions up to
# the frame where the user took control, and the live frames follow them.

require "./rzxfile"
require "./rzx_writer"

module Spectrum::Rzx
  class RzxRecorder
    getter frames : Array(RzxFile::Frame)

    def initialize(@snapshot : Bytes, @snapshot_ext : String = "SZX",
                   @creator : String = "Telly Peppr",
                   @creator_version : Tuple(UInt16, UInt16) = {0_u16, 0_u16},
                   @start_tstates : UInt32 = 0_u32,
                   frames : Array(RzxFile::Frame) = [] of RzxFile::Frame,
                   @intermissions : Array(RzxFile::Intermission) = [] of RzxFile::Intermission)
      @frames = frames.dup
      @current_ins = [] of UInt8
    end

    # Append one byte the CPU's `IN` just read. Called by `RzxRecordTap`
    # for every IO read during the current frame.
    def record_in(byte : UInt8) : Nil
      @current_ins << byte
    end

    # Close the current frame: pair the bytes read since the last commit
    # with `ic` (the M1 fetches since the previous interrupt) and start a
    # fresh frame. The emulator's live `run_frame` supplies `ic`.
    def commit_frame(ic : UInt16) : Nil
      @frames << RzxFile::Frame.new(ic, Bytes.new(@current_ins.size) { |i| @current_ins[i] })
      @current_ins.clear
    end

    def frame_count : Int32
      @frames.size
    end

    # The bytes read since the last commit: the start of the frame in progress.
    def pending_ins : Bytes
      Bytes.new(@current_ins.size) { |i| @current_ins[i] }
    end

    # Drop every frame at or after index `n`, keeping frames [0, n). Used
    # by rewind's truncate-and-branch: after the user rewinds to frame `n`
    # and resumes, the frames they rewound away from are discarded so the
    # recording follows the new timeline. The frame in progress restarts with
    # *pending*, the bytes already read since the interrupt that opened it.
    def truncate(n : Int32, pending : Bytes = Bytes.empty) : Nil
      n = n.clamp(0, @frames.size)
      @frames = @frames[0, n]
      @intermissions = @intermissions.select(&.frame.<(n))
      @current_ins.clear
      pending.each { |byte| @current_ins << byte }
    end

    def to_rzx_bytes : Bytes
      RzxFile.write_to_bytes(@snapshot, @snapshot_ext, @frames,
        @start_tstates, @creator, @creator_version, @intermissions)
    end
  end

  # IOBus decorator that records the value of every read while passing the
  # call straight through to the real bus. Unlike `RzxIOShim` (which
  # bypasses the hardware and synthesises reads from the recording), this
  # keeps the live hardware authoritative and only observes - so the
  # wrapped bus still fires its own `on_io_read` debugger hook. Writes are
  # untouched: RZX records only the values the CPU read.
  class RzxRecordTap < Z80::IOBus
    getter wrapped : Z80::IOBus

    def initialize(@wrapped : Z80::IOBus, @recorder : RzxRecorder)
    end

    def read(port : UInt16) : UInt8
      value = @wrapped.read(port)
      @recorder.record_in(value)
      value
    end

    def write(port : UInt16, value : UInt8) : Nil
      @wrapped.write(port, value)
    end
  end
end
