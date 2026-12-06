# Pentagon 128 ULA - extends the 128K ULA with Pentagon-specific frame
# timing and the Beta Disk Interface I/O ports. The Beta ports only
# respond while TR-DOS ROM is currently overlaid (the BDI shares its
# chip-select with the ROM enable on real hardware); otherwise the
# Kempston joystick decode wins on the same odd-port range.
#
# Pentagon 128 "classic" timing:
#   - 224 T-states per scanline (same as 48K, not 128K's 228).
#   - 320 scanlines per frame.
#   - 71680 T-states per frame → exactly 50 Hz at 3.584 MHz clock.
#   - First display line starts at T-state 17920 (80 top-border lines
#     × 224 T-states), so the screen sits lower in the frame than on a
#     stock 48K/128K.
#   - No memory or I/O contention (handled in MemoryPentagon).
#
# Beta Disk Interface port map (decoded only while TR-DOS ROM overlay
# is active):
#
#   0x1F - WD1793 Command (write) / Status (read)   [A7=0, A6=0, A5=0]
#   0x3F - WD1793 Track register                    [A7=0, A6=0, A5=1]
#   0x5F - WD1793 Sector register                   [A7=0, A6=1, A5=0]
#   0x7F - WD1793 Data register                     [A7=0, A6=1, A5=1]
#   0xFF - System register: drive/side/MR/HLT       [A7=1]
class Spectrum::ULA::ULAPentagon < Spectrum::ULA::ULA128K
  @memory_pentagon : Spectrum::Memory::MemoryPentagon
  getter fdc : Spectrum::Disk::Beta::BetaFdc

  def initialize(memory : Spectrum::Memory::MemoryPentagon, fdc : Spectrum::Disk::Beta::BetaFdc? = nil,
                 beam_painter : Bool? = nil)
    @memory_pentagon = memory
    @fdc = fdc || Spectrum::Disk::Beta::BetaFdc.new
    super(memory, beam_painter)
    @frame_tstates = 71680
    @line_tstates = 224
    @display_start_tstate = 17920
    @machine_clock_hz = 3_584_000
    @int_pulse_t = 36
    # Pentagon /INT is asserted 64 T-states before the frame boundary
    # (paper line 0 at frame_T = 17920 starts ~17984 T after /INT
    # acceptance). This is within a handful of T-states of the canonical
    # Pentagon /INT-to-paper distance documented by independent
    # references.
    @int_assert_offset_t = 64
    @cell_latch_offset = default_cell_latch_offset unless ENV["CELL_LATCH_OFFSET"]?
    if v = ENV["INT_OFFSET_T"]?
      @int_assert_offset_t = v.to_i
    end
  end

  # Pentagon samples the paper cell-latch at offset 0 (cell-start) - the
  # Pentagon ULA clone isn't covered by Chris Smith's "The ZX Spectrum
  # ULA" book (Sinclair-only) and Pentagon has no memory contention, so
  # the canonical Sinclair "mid-cell" pair-2 sampling doesn't apply.
  # With cell-latch offset 0 the painter samples paper bitmap+attr at
  # the same painter T as the cell display starts, so the two painter
  # alignment constraints (border-color and paper-cell-attribute)
  # collapse to a single `lead_t = int_assert_offset_t - 41` rule -
  # which is what makes the canonical 64T /INT shift visually correct
  # in the four ATE reference scenes (presents / checker / wave /
  # hiphop) and keeps Across-the-Edge's F8500 cell-31 OLD-attr capture
  # intact at the same time.
  protected def default_cell_latch_offset : Int32
    0
  end

  # Pentagon's visible frame: 352 px wide (48 + 256 + 48), 304 px tall
  # (64 + 192 + 48), 176T visible per scanline. `left_border_lead_t`
  # shifts the visible window into each 224T scanline so per-scanline
  # color preloads (writes at T_in ≈ 0..20 of a scanline) fall into the
  # fast-forward region and correctly seed cur_color for the new row.
  def composite_dims : NamedTuple(width: Int32, height: Int32,
    border_x: Int32, border_top: Int32, border_bottom: Int32,
    left_border_lead_t: Int32, visible_window_t: Int32)
    # left_border_lead_t = 23 tracks the 64T /INT shift: the painter's
    # alignment rule `lead_t = int_assert_offset_t - 41` collapses both
    # the border-color and paper-cell-attribute constraints into one
    # value (the -41 baseline absorbed the IM2 IAQ delay ~19T plus the
    # constant offset between cpu.tstates and the frame boundary; +64
    # tracks the /INT shift). With Pentagon's cell-latch offset 0 there
    # is no sample-vs-render asymmetry on paper cells, so the rule has
    # a single optimum.
    {width: 352, height: 304, border_x: 48, border_top: 64, border_bottom: 48,
     left_border_lead_t: 23, visible_window_t: 176}
  end

  def read(port : UInt16) : UInt8
    if @memory_pentagon.trdos_active? && (port & 0x0001) != 0
      @on_io_read.try &.call(port)
      return read_beta_port(port)
    end
    super(port)
  end

  def write(port : UInt16, value : UInt8) : Nil
    if @memory_pentagon.trdos_active? && (port & 0x0001) != 0
      @on_io_write.try &.call(port, value)
      write_beta_port(port, value)
      return
    end
    super(port, value)
  end

  private def read_beta_port(port : UInt16) : UInt8
    case port & 0x00FF
    when 0x1F then @fdc.read_status(@cpu.try(&.tstates) || 0_i64)
    when 0x3F then @fdc.read_track
    when 0x5F then @fdc.read_sector_reg
    when 0x7F then @fdc.read_data(@cpu.try(&.tstates) || 0_i64)
    else           @fdc.read_system(@cpu.try(&.tstates) || 0_i64) # 0xFF and any other odd A7=1 alias
    end
  end

  private def write_beta_port(port : UInt16, value : UInt8) : Nil
    case port & 0x00FF
    when 0x1F then @fdc.write_command(value, @cpu.try(&.tstates) || 0_i64)
    when 0x3F then @fdc.write_track(value)
    when 0x5F then @fdc.write_sector_reg(value)
    when 0x7F then @fdc.write_data(value)
    else           @fdc.write_system(value)
    end
  end

  # One emulator video frame just ended - tick the FDC heatmap fade.
  # The base class handles the actual frame bookkeeping; we just
  # extend it with our Pentagon-specific access-log decay.
  def end_frame : Nil
    super
    @fdc.tick_fade
  end
end
