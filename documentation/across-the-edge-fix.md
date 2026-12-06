# Across the Edge by Demarche - rendering fixes

A post-mortem of the rendering bugs that "Across the Edge by Demarche"
(Pentagon demo, .trd image) exposed in this emulator and the fixes that
landed on the `bugfix/int-timing` branch (merged into main as `47eadbf`
on 2026-05-22).

The demo is a useful stress test because it crams several distinct
border/paper alignment tricks into the same .trd:

| Frame | Scene           | What must render right                                           |
| ----- | --------------- | ---------------------------------------------------------------- |
| F2200 | "presents" text | Rainbow text fully visible, paper/border seam at composite x=176 |
| F2400 | Checkerboard    | Clean cell edges at x=16, 48, 80, ..., 304, 336                  |
| F3500 | Red wave        | Smooth right-edge transition; no 2-px gray stripe at x=304-305   |
| F4900 | HIP HOP KING    | Horizontal rainbow stripes aligned across paper/border seam      |

The reproducer escript lives at
[`assets/escript/examples/across_edge_repro.escript`](../assets/escript/examples/across_edge_repro.escript).
The `.trd` image is `across_the_edge_by_demarche_fix_0.trd` (committed
in `5dc5d9e`).

---

## Bug 1 - F3500 wave: 2-pixel gray stripe at x=304-305

### Symptom

Every other row of the red wave showed two stray gray pixels at the
paper/right-border seam (composite x=304-305). The OUT (#FE) that
sets the right-border color landed 2 pixels too far right on alternating
rows.

### Root cause

`begin_frame` set the painter's `frame_start_tstates` from
`@cpu.tstates` directly. That value carries a 0..3T overshoot
relative to the theoretical frame boundary, depending on whether the
previous frame's last instruction crossed the boundary.

Across frames the overshoot drifts: F2199 / F2399 / F4899 begin at
`boundary + 20T`; F3499 begins at `boundary + 19T`. That single-T
difference shifted painter `row_start` by 1T (= 2 px) and dropped the
wave's second OUT at `line_off = 153` (x=306) instead of `152` (x=304).

ZEsarUX paints from a deterministic frame boundary, so its renders
were clean - this was a "painter sources its anchor from drifting CPU
state" bug, not a CPU bug.

### Fix - commit `35094f1`

`src/api/emulator.cr` `begin_frame` now anchors `frame_start_tstates`
at `@ula_frame_boundary` (the deterministic boundary) instead of
`@cpu.tstates`. To preserve the visible-x mapping that depended on the
old anchor, Pentagon's `left_border_lead_t` shifts from `-21` to `-41`
in `src/spectrum/ula/ulapentagon.cr`. The 20T difference folds the
IAQ T-offset that used to be baked into `cpu.tstates` into a constant.

The GUI path (`src/gui/app.cr`) was updated to mirror the same anchor.

Result: F2200 seam, F2400 checker edges, and F4900 hip-hop frame are
pixel-identical to before; the F3500 stripe is gone on every affected
row.

---

## Bug 2 - F4900 HIP HOP KING: paper 1 row above border

### Bug 2 symptom

Horizontal rainbow stripes that span paper + border showed a 1-pixel
vertical step at the paper/border seam: the paper portion sat one
scanline above the border continuation of the same stripe. The same
OUT that colored the border was being painted on the wrong scanline
of paper attributes.

### Bug 2 root cause

The legacy scanline painter
(`src/spectrum/ula/ula48k.cr#render_scanline_columns`) sampled all 32
attribute bytes of a scanline in a single batch, at the T-state where
the beam crossed into the next line. The demo writes mid-scanline
attribute changes; those landed *between* the legacy painter's batch
samples, so the new attribute didn't show up until the next row.

Per-cell diff against ZEsarUX
(`core_spectrum_store_rainbow_current_atributes` samples at every
opcode boundary) showed 949 paper cells with divergent attribute bytes
and per-cell sample deltas of 100-230T - exactly the window where the
demo's writes fell through the cracks.

### Fix - commit `d599387`

The beam-following painter (originally behind `BEAM_PAINTER=1`,
landed earlier on `feature/beam-following-painter`) samples paper +
attributes per-T inside `paint_paper_pair`, so mid-scanline writes
appear in the right cell. Commit `d599387` promotes it to the default
and inverts the env switch: `LEGACY_PAINTER=1` is now the opt-out for
parity comparison.

Specs gained a beam-painter mirror of the existing `render_screen`
suite (ink/paper/bright/flash/interleave/MSB-first) reading from the
composite framebuffer; ULA constructors gained a `beam_painter:`
kwarg so specs can lock a known painter regardless of env.

A separate renderer change in the same commit:
`upload_composite` now uploads rows bottom-up to match the FBO path's
v-flip convention (ImGui samples with flipped UVs). Without it, the
new beam path rendered upside-down.

---

## Things that were investigated and ruled out

These came up during the hunt and are documented here so future
investigations can skip them:

- **OUT (#FE) recording offset within M3.** We record at
  `cpu.tstates - 2` (commit `ff64615`). Moving to `-3` shifted F2200
  *out* of alignment while improving F3500 - this was an
  effect-dependent symptom of Bug 1, not the root cause. The current
  `-2` plus the Bug 1 fix is correct on every effect.
- **Per-instruction T-counts in F3500's per-scanline routine
  (0x8173 / 0x81B0).** Walked instruction by instruction against the
  Z80 spec; sum to 224T exactly (one Pentagon scanline). Prefixed
  variants (`FD 2D`, `DD 2D`, `FD 2B`, `DD 2B`) also match. Not the
  source.
- **Pentagon `/INT` pulse duration.** Tested `int_pulse_t = 32` vs
  `36`: the demo HALTs every frame, so the next 4T HALT-release
  boundary lands inside either pulse and the result is identical.
  Not the source.
- **Mid-frame /INT (`MID_FRAME_INT=1`).** Real Pentagon asserts /INT
  at scanline 319 T_in 160 (`t_estados = 71616`), 64T before the
  frame boundary. ZEsarUX uses that timing. Our default still
  asserts at the boundary because turning the mid-frame /INT on
  shifts every OUT by ~64T relative to the boundary and would
  invalidate F2200/F2400 goldens. The env-gated path stays in
  `src/spectrum/ula/ula48k.cr` + `src/api/emulator.cr` (commit
  `06e0cc8`) for future verification work; it was not needed to fix
  any of the visible artifacts.

---

## Cross-emulator verification

`~/mywork/external/zesarux/src` carries a small uncommitted patch that prints
per-instruction CPU state plus BORDER OUT and paper PAINT/READ
samples, activated by `ZE_TRACE_FRAMES=N` (optionally with
`ZE_TRACE_SKIP=M`). Used to confirm our Z80 core executes
byte-for-byte identically to ZEsarUX for full Pentagon frames
(10921 matching instructions for F3499, modulo two cosmetic ZE
trace artifacts in R-bit-7 and HALT PC). Do not reset that working
tree - it is the cross-reference baseline.

---

## Sequel - Ultraviolet Gamma 2.4 (128K, 2026-05-31)

A different demo, "Ultraviolet" by Hooy-Program (Forever 2017, 128K),
exposed the same family of bug on 128K: at F6000 (video t ≈ 120s) the
demo's "interlaced single-line multicolour" outbordering effect
rendered with a **3-vertical-band split** on each stripe row - left
border / paper / right border picking up three different colours
instead of the uniform stripe shown by the reference recording.

### Sequel root cause

In `src/spectrum/ula/ula48k.cr#begin_frame`, the beam painter's
`@anchor_t` was derived as:

```crystal
first_row_line = @display_start_tstate.to_i64 // line_t - dims[:border_top].to_i64
@anchor_t = first_row_line * line_t - dims[:left_border_lead_t].to_i64
```

For 48K (`display_start = 14336 = 64 * 224`) and Pentagon
(`display_start = 17920 = 80 * 224`) the integer division is exact.
For **128K** (`display_start = 14362`, `line_t = 228`), `14362 / 228`
truncates to 62, dropping the 226-T remainder. The painter then
believed paper line 0 started at frame_T `14136` while the ULA actually
starts paper at `14362` - a 226-T per-scanline offset.

For Ultraviolet's "race the beam" attribute writes (the demo overwrites
the attribute byte for each cell just before the ULA fetches it), the
painter's 226-T-too-early `read_attr_byte` call landed before the demo's
write for cells in the left half of each paper row and after the
write for cells in the right half. Plus the side borders read
`@border_color` at the painter's (wrong) T-state. Three different
sample moments per scanline produced the three-band split.

### Fix

Derive `@anchor_t` directly from `display_start_tstate` without
truncating:

```crystal
@anchor_t = @display_start_tstate.to_i64 -
            dims[:border_top].to_i64 * line_t -
            dims[:left_border_lead_t].to_i64
```

Mathematically a no-op when `display_start` is an exact multiple of
`line_t` (48K, Pentagon), so the Pentagon Across-the-Edge frames are
byte-identical before and after. Fixes 128K Ultraviolet F6000 stripes:
they now span paper + border seamlessly.

Reproduce with `assets/escript/examples/ultraviolet-load.escript`
(requires `ESCRIPT_TAPE_TRAPS=1`, since the demo loads in 8 CODE
blocks and headless runs default tape-traps off).

## Files of record

| File                                                | Role                                                                          |
| --------------------------------------------------- | ----------------------------------------------------------------------------- |
| `src/api/emulator.cr`                               | `begin_frame` anchors painter at `@ula_frame_boundary`                        |
| `src/spectrum/ula/ulapentagon.cr`                   | `left_border_lead_t = -41` to fold the IAQ offset                             |
| `src/spectrum/ula/ula48k.cr`                        | Beam painter default; `@anchor_t` derived from `display_start_tstate` exactly |
| `src/gui/app.cr`                                    | GUI mirrors the same boundary anchor                                          |
| `assets/escript/examples/across_edge_repro.escript` | Reproduces all four Pentagon frames headless                                  |
| `assets/escript/examples/ultraviolet-load.escript`  | Reproduces the 128K Ultraviolet F6000 outbordering frame                      |

If a future bug in a different demo looks like it might regress
Across the Edge or Ultraviolet, the cheapest check is to re-run those
escripts and diff the PNGs against the known-good copies.
