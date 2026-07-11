require "spec"
require "../../src/spectrum"

# Helper: creates a ULA wired to a Spectrum memory with a zeroed ROM.
# Legacy painter - populates `ula.framebuffer` from `render_screen`.
private def make_ula : {Spectrum::ULA::ULA48K, Spectrum::Memory::Memory48K}
  rom = Bytes.new(0x4000, 0_u8)
  memory = Spectrum::Memory::Memory48K.new(rom)
  ula = Spectrum::ULA::ULA48K.new(memory, beam_painter: false)
  {ula, memory}
end

# Helper: creates a ULA in beam-painter mode. Composite framebuffer is
# populated by `render_screen` (which flushes the beam to end-of-frame).
private def make_beam_ula : {Spectrum::ULA::ULA48K, Spectrum::Memory::Memory48K}
  rom = Bytes.new(0x4000, 0_u8)
  memory = Spectrum::Memory::Memory48K.new(rom)
  ula = Spectrum::ULA::ULA48K.new(memory, beam_painter: true)
  ula.begin_frame(0_i64)
  {ula, memory}
end

# Read a single RGB pixel from the beam-painter's composite framebuffer
# at inner-display coordinates (sx, sy) in 0..255 / 0..191.
private def beam_pixel(ula : Spectrum::ULA::ULA48K, sx : Int32, sy : Int32) : Tuple(UInt8, UInt8, UInt8)
  fb = ula.composite_framebuffer.not_nil!
  dims = ula.composite_dims
  x = dims[:border_x] + sx
  y = dims[:border_top] + sy
  off = (y * dims[:width] + x) * 3
  {fb[off], fb[off + 1], fb[off + 2]}
end

describe Spectrum::ULA::ULA48K do
  describe "#read (keyboard)" do
    it "returns 0xFF when no keys are pressed" do
      ula, _ = make_ula
      ula.read(0xFEFE_u16).should eq(0xFF_u8)
    end

    it "reads a single half-row" do
      ula, _ = make_ula
      ula.key_down(0, 0) # press bit 0 of row 0
      # Row 0 selected when bit 8 is clear: port 0xFEFE
      ula.read(0xFEFE_u16).should eq(0xFE_u8)
    end

    it "combines multiple selected rows with AND" do
      ula, _ = make_ula
      ula.key_down(0, 0) # row 0, bit 0
      ula.key_down(1, 1) # row 1, bit 1
      # Select rows 0 and 1: clear bits 8-9 → port 0xFCFE
      ula.read(0xFCFE_u16).should eq(0xFC_u8)
    end

    it "returns 0xFF for non-ULA ports (odd address)" do
      ula, _ = make_ula
      ula.key_down(0, 0)
      ula.read(0xFEFF_u16).should eq(0xFF_u8)
    end
  end

  describe "#write (border)" do
    it "defaults to white border" do
      ula, _ = make_ula
      ula.border_color.should eq(7_u8)
    end

    it "sets border color from bits 0-2" do
      ula, _ = make_ula
      ula.write(0xFE_u16, 0x02_u8)
      ula.border_color.should eq(2_u8)
    end

    it "masks to 3 bits" do
      ula, _ = make_ula
      ula.write(0xFE_u16, 0xFF_u8)
      ula.border_color.should eq(7_u8)
    end

    it "ignores writes to odd ports" do
      ula, _ = make_ula
      ula.write(0xFF_u16, 0x02_u8)
      ula.border_color.should eq(7_u8) # unchanged
    end
  end

  describe "EAR-input self-test (Issue 2/3)" do
    # Speedlock 4 and similar protections do `OUT (FE),x; IN A,(FE)` and
    # expect bit 6 of the read to follow bit 4 (Issue 3) or bits 3|4
    # (Issue 2) of the write. Without this, the loader refuses to run.
    it "Issue 3: bit 6 follows bit 4 of last port-FE write" do
      ula, _ = make_ula
      ula.issue.should eq(3) # default

      ula.write(0xFE_u16, 0x10_u8) # bit 4 = 1
      (ula.read(0xFEFE_u16) & 0x40_u8).should eq(0x40_u8)

      ula.write(0xFE_u16, 0x00_u8) # bit 4 = 0
      (ula.read(0xFEFE_u16) & 0x40_u8).should eq(0x00_u8)
    end

    it "Issue 3: bit 3 alone does NOT raise bit 6" do
      ula, _ = make_ula
      ula.write(0xFE_u16, 0x08_u8) # bit 3 = 1, bit 4 = 0
      (ula.read(0xFEFE_u16) & 0x40_u8).should eq(0x00_u8)
    end

    it "Issue 2: bit 6 follows bits 3 OR 4" do
      ula, _ = make_ula
      ula.issue = 2

      ula.write(0xFE_u16, 0x08_u8) # bit 3 only
      (ula.read(0xFEFE_u16) & 0x40_u8).should eq(0x40_u8)

      ula.write(0xFE_u16, 0x10_u8) # bit 4 only
      (ula.read(0xFEFE_u16) & 0x40_u8).should eq(0x40_u8)

      ula.write(0xFE_u16, 0x00_u8) # neither
      (ula.read(0xFEFE_u16) & 0x40_u8).should eq(0x00_u8)
    end
  end

  describe "#key_down / #key_up" do
    it "presses and releases a key" do
      ula, _ = make_ula
      ula.key_down(0, 2)
      ula.read(0xFEFE_u16).should eq(0xFB_u8) # bit 2 cleared
      ula.key_up(0, 2)
      ula.read(0xFEFE_u16).should eq(0xFF_u8) # restored
    end
  end

  describe "#end_frame" do
    it "toggles flash state every 16 frames" do
      ula, _ = make_ula
      ula.flash_state?.should be_false
      16.times { ula.end_frame }
      ula.flash_state?.should be_true
      16.times { ula.end_frame }
      ula.flash_state?.should be_false
    end
  end

  describe "#render_screen" do
    it "renders ink pixels with the ink color" do
      ula, mem = make_ula
      # Top-left byte: all pixels set (ink)
      mem.write(0x4000_u16, 0xFF_u8)
      # Attribute: ink=1 (blue), paper=7 (white), no bright/flash
      # F B PPP III = 0 0 111 001 = 0x39
      mem.write(0x5800_u16, 0x39_u8)

      ula.render_screen
      fb = ula.framebuffer
      # First pixel: blue (normal)
      fb[0].should eq(0x00_u8) # R
      fb[1].should eq(0x00_u8) # G
      fb[2].should eq(0xD7_u8) # B
    end

    it "renders paper pixels with the paper color" do
      ula, mem = make_ula
      # Top-left byte: all pixels clear (paper)
      mem.write(0x4000_u16, 0x00_u8)
      # Attribute: ink=1, paper=2 (red)
      # F B PPP III = 0 0 010 001 = 0x11
      mem.write(0x5800_u16, 0x11_u8)

      ula.render_screen
      fb = ula.framebuffer
      # First pixel: red (normal)
      fb[0].should eq(0xD7_u8) # R
      fb[1].should eq(0x00_u8) # G
      fb[2].should eq(0x00_u8) # B
    end

    it "applies bright attribute" do
      ula, mem = make_ula
      mem.write(0x4000_u16, 0xFF_u8) # all ink
      # Attribute: ink=1, paper=0, bright=1
      # F B PPP III = 0 1 000 001 = 0x41
      mem.write(0x5800_u16, 0x41_u8)

      ula.render_screen
      fb = ula.framebuffer
      # Bright blue
      fb[0].should eq(0x00_u8)
      fb[1].should eq(0x00_u8)
      fb[2].should eq(0xFF_u8)
    end

    it "swaps ink and paper when flash is active" do
      ula, mem = make_ula
      mem.write(0x4000_u16, 0xFF_u8) # all ink
      # Attribute: ink=1 (blue), paper=2 (red), flash=1
      # F B PPP III = 1 0 010 001 = 0x91
      mem.write(0x5800_u16, 0x91_u8)

      # Flash state off - ink is blue
      ula.render_screen
      fb = ula.framebuffer
      fb[0].should eq(0x00_u8)
      fb[2].should eq(0xD7_u8)

      # Toggle flash on - ink pixels now show paper color (red)
      16.times { ula.end_frame }
      ula.render_screen
      fb = ula.framebuffer
      fb[0].should eq(0xD7_u8) # R (red)
      fb[1].should eq(0x00_u8) # G
      fb[2].should eq(0x00_u8) # B
    end

    it "handles interleaved display file addressing" do
      ula, mem = make_ula
      # y=0 at 0x4000, y=1 at 0x4100 (not 0x4020 - lines are interleaved)
      mem.write(0x4000_u16, 0x80_u8) # y=0, col=0: leftmost pixel set
      mem.write(0x4100_u16, 0x80_u8) # y=1, col=0: leftmost pixel set
      # Attribute: ink=7 (white), paper=0 (black)
      mem.write(0x5800_u16, 0x07_u8)

      ula.render_screen
      fb = ula.framebuffer

      # y=0, x=0: white (ink)
      fb[0].should eq(0xD7_u8)
      fb[1].should eq(0xD7_u8)
      fb[2].should eq(0xD7_u8)
      # y=0, x=1: black (paper)
      fb[3].should eq(0x00_u8)
      # y=1, x=0: white (ink) - same attribute cell covers y=0..7
      y1_offset = 256 * 3
      fb[y1_offset].should eq(0xD7_u8)
      fb[y1_offset + 1].should eq(0xD7_u8)
      fb[y1_offset + 2].should eq(0xD7_u8)
    end

    it "expands pixel bits MSB-first" do
      ula, mem = make_ula
      mem.write(0x4000_u16, 0xA5_u8) # 10100101 - alternating pattern
      # Attribute: ink=7 (white), paper=0 (black)
      mem.write(0x5800_u16, 0x07_u8)

      ula.render_screen
      fb = ula.framebuffer

      # Pixel pattern: 1 0 1 0 0 1 0 1
      8.times do |i|
        offset = i * 3
        expected = (0xA5_u8 & (0x80_u8 >> i)) != 0
        if expected
          fb[offset].should eq(0xD7_u8) # white ink
        else
          fb[offset].should eq(0x00_u8) # black paper
        end
      end
    end
  end

  # Mirror specs for the beam-following painter (default in production). render_screen here triggers
  # a final flush_paint_to(frame_tstates) that walks the beam across the entire visible frame,
  # painting each pixel-pair live from screen memory. We read the composite framebuffer via the
  # `beam_pixel` helper at inner-display coordinates (sx, sy).
  describe "#render_screen (beam painter)" do
    it "renders ink pixels with the ink color" do
      ula, mem = make_beam_ula
      mem.write(0x4000_u16, 0xFF_u8) # all ink
      mem.write(0x5800_u16, 0x39_u8) # ink=1 (blue), paper=7 (white)

      ula.render_screen
      r, g, b = beam_pixel(ula, 0, 0)
      r.should eq(0x00_u8)
      g.should eq(0x00_u8)
      b.should eq(0xD7_u8)
    end

    it "renders paper pixels with the paper color" do
      ula, mem = make_beam_ula
      mem.write(0x4000_u16, 0x00_u8) # all paper
      mem.write(0x5800_u16, 0x11_u8) # ink=1, paper=2 (red)

      ula.render_screen
      r, g, b = beam_pixel(ula, 0, 0)
      r.should eq(0xD7_u8)
      g.should eq(0x00_u8)
      b.should eq(0x00_u8)
    end

    it "applies bright attribute" do
      ula, mem = make_beam_ula
      mem.write(0x4000_u16, 0xFF_u8) # all ink
      mem.write(0x5800_u16, 0x41_u8) # ink=1, paper=0, bright=1

      ula.render_screen
      r, g, b = beam_pixel(ula, 0, 0)
      r.should eq(0x00_u8)
      g.should eq(0x00_u8)
      b.should eq(0xFF_u8) # bright blue
    end

    it "swaps ink and paper when flash is active" do
      ula, mem = make_beam_ula
      mem.write(0x4000_u16, 0xFF_u8) # all ink
      mem.write(0x5800_u16, 0x91_u8) # ink=1 (blue), paper=2 (red), flash=1

      ula.render_screen
      r, _, b = beam_pixel(ula, 0, 0)
      r.should eq(0x00_u8)
      b.should eq(0xD7_u8) # blue ink, flash off

      # Toggle flash on. end_frame advances frame_counter, so we also need
      # to begin_frame again to reset the beam cursor for the next render.
      16.times { ula.end_frame }
      ula.begin_frame(0_i64)
      ula.render_screen
      r, g, b = beam_pixel(ula, 0, 0)
      r.should eq(0xD7_u8) # red (was paper)
      g.should eq(0x00_u8)
      b.should eq(0x00_u8)
    end

    it "handles interleaved display file addressing" do
      ula, mem = make_beam_ula
      mem.write(0x4000_u16, 0x80_u8) # y=0 col=0: leftmost pixel set
      mem.write(0x4100_u16, 0x80_u8) # y=1 col=0: leftmost pixel set
      mem.write(0x5800_u16, 0x07_u8) # ink=7 (white), paper=0 (black)

      ula.render_screen
      r0, g0, b0 = beam_pixel(ula, 0, 0)
      r0.should eq(0xD7_u8); g0.should eq(0xD7_u8); b0.should eq(0xD7_u8)
      r1, _, _ = beam_pixel(ula, 1, 0)
      r1.should eq(0x00_u8) # paper
      ry, gy, by = beam_pixel(ula, 0, 1)
      ry.should eq(0xD7_u8); gy.should eq(0xD7_u8); by.should eq(0xD7_u8)
    end

    it "expands pixel bits MSB-first" do
      ula, mem = make_beam_ula
      mem.write(0x4000_u16, 0xA5_u8) # 10100101
      mem.write(0x5800_u16, 0x07_u8)

      ula.render_screen
      8.times do |i|
        expected_ink = (0xA5_u8 & (0x80_u8 >> i)) != 0
        r, _, _ = beam_pixel(ula, i, 0)
        if expected_ink
          r.should eq(0xD7_u8)
        else
          r.should eq(0x00_u8)
        end
      end
    end
  end

  describe "#render_up_to_tstates" do
    # Regression: the memory-write catchup invokes render_up_to_tstates
    # with `cpu.tstates + 2`, then the main loop's post-step call arrives
    # with `cpu.tstates` (slightly smaller). When the catchup crosses a
    # scanline boundary, the post-step call lands in the previous line -
    # the renderer previously treated that as a frame wrap, reset its
    # tracking to -1, and re-rendered earlier lines from current memory.
    # That overwrote per-T-state captures with stale state, producing the
    # Marauder +2A box-area flicker.
    it "does not re-render earlier lines when a catchup crosses a scanline" do
      ula, mem = make_ula

      # Pixel byte for (y=10, col=5) lives at the interleaved display
      # address 0x4225, and its attribute at 0x5825.
      pix_addr = 0x4225_u16
      attr_addr = 0x5825_u16

      mem.write(pix_addr, 0xFF_u8)  # all ink
      mem.write(attr_addr, 0x07_u8) # white ink, black paper

      ula.begin_frame(0_i64)

      # Render line 10 fully: T=14336 + 10*224 + 32*4 = 16704.
      ula.render_up_to_tstates(16704_i64)

      # Simulate the catchup-ahead arrival from a memory-write hook -
      # crosses into line 11 (T=14336 + 11*224 + 2 = 16802).
      ula.render_up_to_tstates(16802_i64)

      # CPU follows up by writing a different byte to the same display
      # address (the value the original write committed).
      mem.write(pix_addr, 0x00_u8)

      # Now the main loop fires `render_up_to_tstates(cpu.tstates)` with the smaller value (T=16798
      # - still in line 10 from the main loop's perspective). Pre-fix this reset tracking and
      # re-rendered line 10 with the post-write byte, blanking the ink pixels.
      ula.render_up_to_tstates(16798_i64)

      # Pixel at (y=10, x=40) should still be white ink from the original
      # render, not black paper from the post-write byte.
      offset = (10 * 256 + 40) * 3
      fb = ula.framebuffer
      fb[offset].should eq(0xD7_u8)
      fb[offset + 1].should eq(0xD7_u8)
      fb[offset + 2].should eq(0xD7_u8)
    end
  end
end
