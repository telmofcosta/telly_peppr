# ZX Spectrum ULA memory contention tables (48K and 128K).
#
# The ULA and CPU share RAM on the contended bus. During active screen
# drawing, the ULA accesses this RAM in a fixed 8-T-state cycle to read pixel
# and attribute bytes. When the CPU tries to access the same memory region
# while the ULA is reading it, the CPU's clock is halted until the ULA
# finishes - this is "contention."
#
# The contention delay depends on where in the ULA's 8-T-state cycle the
# CPU access falls:
#
#   Offset in cycle:  0  1  2  3  4  5  6  7
#   Delay (T-states): 6  5  4  3  2  1  0  0
#
# Contention only occurs during the active display area (192 scanlines),
# and only during the first 128 T-states of each scanline (the ULA reads
# 32 character columns × 4 T-states = 128 T-states, then the remaining
# T-states are horizontal border/blanking with no memory contention).
#
# The 48K and 128K have different frame timing:
#
#   48K:  224 T-states/line, 312 lines/frame = 69,888 T-states/frame
#   128K: 228 T-states/line, 311 lines/frame = 70,908 T-states/frame
#
# Both use the same 8-T-state contention pattern and 128 contended
# T-states per scanline. The first contended T-state differs:
#   48K:  14335 (display pixel at 14336)
#   128K: 14361 (display pixel at 14362)
#
# References:
#   - "The ZX Spectrum ULA: How to Design a Microcomputer" by Chris Smith
#   - worldofspectrum.org/faq/reference/48kreference.htm
#     (local: documentation/external/worldofspectrum.org - 48K reference.html)
#   - worldofspectrum.org/faq/reference/128kreference.htm
#     (local: documentation/external/worldofspectrum.org - 128K reference.html)
module Spectrum::Memory::Contention
  # Number of display scanlines with active ULA memory reads.
  DISPLAY_LINES = 192

  # Number of contended T-states per display scanline (32 columns × 4 T-states).
  CONTENDED_TSTATES_PER_LINE = 128

  # The delay pattern within an 8-T-state ULA cycle.
  # Index = offset into the cycle, value = number of T-states the CPU must wait.
  DELAY_PATTERN = StaticArray[6_u8, 5_u8, 4_u8, 3_u8, 2_u8, 1_u8, 0_u8, 0_u8]

  # --- 48K timing ---

  # T-states per frame for the 48K (312 scanlines × 224 T-states).
  FRAME_TSTATES_48K = 69888

  # T-states per scanline for the 48K.
  TSTATES_PER_LINE_48K = 224

  # First contended T-state in the 48K frame. 64 border lines × 224 T-states/line - 1 = 14335.
  FIRST_CONTENDED_TSTATE_48K = 14335

  # --- 128K timing ---

  # T-states per frame for the 128K (311 scanlines × 228 T-states).
  FRAME_TSTATES_128K = 70908

  # T-states per scanline for the 128K.
  TSTATES_PER_LINE_128K = 228

  # First contended T-state in the 128K frame.
  # Display pixel at 14362, contention starts 1 T-state earlier.
  FIRST_CONTENDED_TSTATE_128K = 14361

  # --- +3 (and +2A) timing ---

  # T-states per frame for the +3 (same as 128K).
  FRAME_TSTATES_PLUS3 = 70908

  # T-states per scanline for the +3 (same as 128K).
  TSTATES_PER_LINE_PLUS3 = 228

  # First contended T-state in the +3 frame. The +3 ULA shifts the
  # contention pattern by one T-state - display pixel at 14362, but
  # contention starts at 14362 itself rather than one earlier.
  # Reference: worldofspectrum.org/faq/reference/+3reference.htm
  # (URL no longer reachable; cross-check with the CPCWiki 765 FDC page
  # mirrored under documentation/external/ and Chris Smith's ULA book.)
  FIRST_CONTENDED_TSTATE_PLUS3 = 14362

  # Builds a contention table for the given frame timing parameters. Returns a Bytes table indexed
  # by frame T-state, where each entry gives the contention delay at that point.
  private def self.build_table(frame_tstates : Int32,
                               tstates_per_line : Int32,
                               first_contended : Int32) : Bytes
    t = Bytes.new(frame_tstates, 0_u8)

    DISPLAY_LINES.times do |line|
      line_start = first_contended + line * tstates_per_line

      CONTENDED_TSTATES_PER_LINE.times do |offset|
        idx = line_start + offset
        t[idx] = DELAY_PATTERN[offset % 8] if idx >= 0 && idx < frame_tstates
      end
    end

    t
  end

  # Pre-computed 48K contention table (69888 entries).
  class_getter table_48k : Bytes = build_table(
    FRAME_TSTATES_48K, TSTATES_PER_LINE_48K, FIRST_CONTENDED_TSTATE_48K)

  # Pre-computed 128K contention table (70908 entries).
  class_getter table_128k : Bytes = build_table(
    FRAME_TSTATES_128K, TSTATES_PER_LINE_128K, FIRST_CONTENDED_TSTATE_128K)

  # Pre-computed +3 contention table (70908 entries).
  class_getter table_plus3 : Bytes = build_table(
    FRAME_TSTATES_PLUS3, TSTATES_PER_LINE_PLUS3, FIRST_CONTENDED_TSTATE_PLUS3)

  # Legacy aliases for backward compatibility.
  FRAME_TSTATES    = FRAME_TSTATES_48K
  TSTATES_PER_LINE = TSTATES_PER_LINE_48K

  # Legacy 48K table alias.
  def self.table : Bytes
    table_48k
  end

  # Returns the 48K contention delay for a given absolute T-state count.
  @[AlwaysInline]
  def self.delay(tstates : Int64) : UInt8
    table_48k.unsafe_fetch(tstates % FRAME_TSTATES_48K)
  end

  # Returns the 128K contention delay for a given absolute T-state count.
  @[AlwaysInline]
  def self.delay_128k(tstates : Int64) : UInt8
    table_128k.unsafe_fetch(tstates % FRAME_TSTATES_128K)
  end

  # Returns the +3 contention delay for a given absolute T-state count. Same frame length as 128K,
  # but the contention pattern is shifted one T-state later in the frame.
  @[AlwaysInline]
  def self.delay_plus3(tstates : Int64) : UInt8
    table_plus3.unsafe_fetch(tstates % FRAME_TSTATES_PLUS3)
  end
end
