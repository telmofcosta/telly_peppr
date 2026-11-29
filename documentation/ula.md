# The ZX Spectrum ULA

The ULA (Uncommitted Logic Array) is the single-chip custom controller at the
heart of every Sinclair Spectrum. It owns the entire video pipeline, the
keyboard scanning matrix, the beeper / EAR / MIC tape interface, border
generation, frame interrupts, and the timing relationship between the Z80 and
the lower-16K dynamic RAM. On the +2A/+3 the role is taken by an Amstrad ASIC
that implements an equivalent but mechanically different design; on Pentagon
clones it is a Soviet redesign that drops contention entirely. This document
is the in-depth engineering reference for the display, timing, and I/O
behaviour of the ULA family across every machine the emulator targets.

This is the deep-dive companion to the short ULA section in
[spectrum-hardware.md](spectrum-hardware.md). Where the overview gives the
shape, this document gives the wave-forms.

## Variants at a glance

| Issue   | Chip               | Machines                  |   Frame T-states |   Line T-states |     Lines |   /INT pulse | /INT phase               | Memory contention   | I/O contention   | Floating bus   | Snow        |
| ------- | ------------------ | ------------------------- | ---------------: | --------------: | --------: | -----------: | ------------------------ | ------------------- | ---------------- | -------------- | ----------- |
| 1       | Ferranti 5C102     | 48K (issue 1)             |            69888 |             224 |       312 |         32 T | at frame boundary        | yes (early)         | yes (buggy)      | yes            | yes         |
| 2       | Ferranti 5C112     | 48K (issue 2)             |            69888 |             224 |       312 |         32 T | at frame boundary        | yes                 | yes (buggy)      | yes            | yes         |
| 3-5     | Ferranti 6C001 E-6 | 48K (issue 3, 4, 4S, 5)   |            69888 |             224 |       312 |         32 T | at frame boundary        | yes                 | yes (fixed)      | yes            | yes         |
| 6       | Ferranti 6C001 E-7 | 48K (issue 6), 128K, +2   |    69888 / 70908 |       224 / 228 | 312 / 311 |         32 T | at frame boundary        | yes                 | yes (fixed)      | yes            | none (128K) |
| -       | Ferranti 6C011     | NTSC TS1500/2000          |           (NTSC) |             224 |       264 |         32 T | at frame boundary        | yes                 | yes              | yes            | yes         |
| -       | Amstrad ASIC       | +2A / +3                  |            70908 |             228 |       311 |         32 T | at frame boundary        | yes (/WAIT-based)   | yes              | no             | no          |
| -       | Pentagon ULA       | Pentagon 128              |            71680 |             224 |       320 |         36 T | 64 T before boundary     | none                | none             | no             | no          |

The behavioural targets relevant to contemporary emulation are:

- **Issue 3+ behaviour** for 48K / 128K / +2.
- **Amstrad ASIC behaviour** for +2A / +3, using `/WAIT`-based
  contention and the contended-page mask 4-7.
- **Pentagon**, with the canonical 64-T pre-boundary /INT shift and
  Pentagon-specific cell-latch semantics.

## Clock domain

Everything inside the Spectrum derives from a single PAL crystal oscillator at
**14 MHz** (NTSC variants use 14.318181 MHz; the 6C011 used in TS1500/2000
re-derives a different sub-carrier and vertical sync but the display logic
is identical). Two cascaded divide-by-two stages feed the rest of the
machine:

```text
   14 MHz crystal
        |
        +---/2---> 7 MHz pixel clock (Pclk)  ----> ULA shift register, RAS/CAS
        |
        +---/4---> 3.5 MHz CPU clock (Tclk)  ----> Z80 clock input
```

Two pixels are emitted per CPU T-state. The pixel clock is "edged" - the
shift register latches on the rising edge, fetches and SLoad pulses are
aligned to the falling edge.

The CPU clock is *gated* during memory contention: instead of stalling the
Z80 with `/WAIT`, the original Sinclair ULA stretches its T-state by stalling
the CPU clock itself, asymmetrically extending the low or high phase as
required. The Amstrad ASIC on +2A/+3 takes the conventional `/WAIT` route.

## Master counter and internal signals

All Sinclair ULA timing derives from a single master counter clocked by the
7 MHz pixel clock (Smith Ch.10). The counter produces:

- **`C0`-`C8`** - nine horizontal bits. `C0` toggles every pixel clock
  (~142 ns), each higher bit halves the rate. The line wraps when the
  counter reaches the end of the visible line + horizontal blanking
  interval.
- **`V0`-`V8`** - nine vertical bits, advanced once per scan-line. `V7..V0`
  give the absolute scan-line within the frame.

Two horizontal sub-signals matter for the rest of the pipeline:

- **`C3`** - high during the second half of each 8-T-state "chunk."
  Memory fetches happen while `C3` is high (Smith Ch.13, p.135). This is
  what defines the "ULA fetch window" inside every 8-T period.
- **`C8`** - high during the 256-pixel paper area, low during the
  left/right border. Combined with the vertical paper window, `C8` (and the
  vertical equivalent) defines the `/Border` signal.

`/Border` is low only when *both* `C8` is low (inside the 256-pixel paper
strip) *and* the current scan-line is inside the 192-line paper window. When
`/Border` is low the ULA fetches display data; when high it drives the
border colour through the output multiplexer (see *Border generation*
below).

## Frame geometry

The line length, line count, paper-line offset, and /INT timing differ
per machine.

| Parameter                         |         48K |    128K / +2 |    +2A / +3 |                            Pentagon |
| --------------------------------- | ----------: | -----------: | ----------: | ----------------------------------: |
| T-states / line                   |         224 |          228 |         228 |                                 224 |
| Lines / frame                     |         312 |          311 |         311 |                                 320 |
| T-states / frame                  |       69888 |        70908 |       70908 |                               71680 |
| Refresh rate (Hz)                 |      50.080 |       50.020 |      50.020 |                              50.000 |
| Top blanking lines (VBlank)       |          16 |           15 |          15 |                                  16 |
| Top border lines                  |          48 |           48 |          48 |                                  64 |
| Paper lines                       |         192 |          192 |         192 |                                 192 |
| Bottom border lines               |          56 |           56 |          56 |                                  48 |
| Lines from /INT to paper line 0   |          64 |           63 |          63 |                                  80 |
| T-states from /INT to paper start |       14336 |        14362 |       14362 | 17984 (with 64-T pre-boundary /INT) |
| HBlank T (per line)               |          32 |           32 |          32 |                                  32 |
| HBlank-start T (from line start)  |         144 |          144 |         144 |                                 144 |
| /INT pulse width (T)              |          32 |           32 |          32 |                                  36 |
| /INT assert phase                 | at boundary |  at boundary | at boundary |                -64 T (pre-boundary) |

For 48K/128K/+2A/+3 the standard convention places frame T=0 at the moment
of /INT assertion. Pentagon asserts /INT 64 T-states *before* the frame
counter wraps, so for Pentagon the more useful reference is "T-states from
/INT acceptance to the start of paper line 0" which is 17984 with the 64-T
pre-boundary shift.

The "paper start" T-state above is the canonical World-of-Spectrum-style
value, with paper line 0 beginning at the left edge of the visible
window.

## Memory addressing

The display file (`0x4000-0x57FF`) and attribute file (`0x5800-0x5AFF`) are
addressed by combining horizontal and vertical counter bits, with a
deliberate non-linear scrambling that makes a single Z80 instruction step
from one scan-line to the next within an 8-line "char row." The bit-level
address formulas live in
[spectrum-hardware.md - Display File](spectrum-hardware.md#display-file-0x4000-0x57ff)
and [spectrum-hardware.md - Attribute File](spectrum-hardware.md#attribute-file-0x5800-0x5aff).

The non-linear layout exists because the ULA outputs DRAM row and column
addresses from a fixed set of counter bits and Sinclair chose the option
that made vertical stepping cheap for software (Smith Ch.15, p.146). The
chosen mapping also enables the page-mode fetch described in *RAS/CAS
timing* below: bitmap and attribute for the same cell live one row apart in
memory, sharing a single RAS / two CAS pulses.

## Display generation pipeline

The headline fact, and the one with the most consequences for emulators, is
that the ULA does **one bitmap byte fetch and one attribute byte fetch per
character cell** - once every 4 T-states - via a double-buffered latch
path. Each cell's 8 pixels are then shifted out of an 8-bit shift register
at the 7 MHz pixel clock, with the output multiplexer fed by a single
attribute byte for the entire cell.

### Double-buffered fetch

Smith Ch.12 (p.106-108) describes a two-stage buffer for both bytes:

```text
                    /DataLatch        SLoad + pixel-clock falling edge
RAM -----+----[ data latch ]--+--[ shift register (8-bit) ]----> serial pixel stream
         |                    |
         |    /AttrLatch      |   /AOLatch + pixel-clock falling edge
         +----[ attr latch ]--+--[ attribute output latch (8-bit) ]----> colour MUX
```

The **data latches** are loaded from the RAM data bus by `/DataLatch` and
`/AttrLatch` strobes. The **output latches** (a parallel-load shift register
for the bitmap, a wide latch for the attribute) are reloaded together every
8 pixel clocks - exactly every 4 T-states - by simultaneous `SLoad` and
`/AOLatch` pulses.

The purpose of the second stage is timing isolation: the RAM access can
happen anywhere in a roughly 1.14 us window (the time to shift out 8
pixels), as long as the data latch holds a stable value when the next
output-load pulse arrives. This is what gives the design its tolerance to
DRAM timing variation and what lets the bus be shared with the CPU during
the second half of each 8-T chunk.

### Per-cell-pair sequence (8 T-states)

The ULA does its memory work in groups of two cells at a time, using DRAM
page-mode reads (one `/RAS` followed by two `/CAS` per fetch pair). Per
Smith Ch.14 (Fig.14-1), the sequence inside an 8-T chunk is:

```text
T-state:      0          1          2          3          4          5          6          7
C3:        ----low--- ----low--- ----low--- ----low--- ---high--- ---high--- ---high--- ---high---
Bus owner: -----------CPU window (contention 0)-------- ------------ULA fetch window-----------
/RAS:      ----------------- high -----------------+________________________________________
                                                   |  /RAS asserted, row address valid
/CAS A:    ____________________________________________ +___+ ________________________________
                                                   /CAS for D1, then for A1
/CAS B:    ____________________________________________________________ +___+ ____________
                                                                   /CAS for D2, then for A2
/DataLatch:                                              !! (D1 -> data latch)
/AttrLatch:                                                   !! (A1 -> attr latch)
SLoad:                                                                !! (shift reg loaded with cell 0 bits)
/AOLatch:                                                             !! (attr output latch loaded)
[cell 0 starts displaying at this edge]
/DataLatch:                                                                  !! (D2 -> data latch)
/AttrLatch:                                                                       !! (A2)
SLoad / /AOLatch:                                                                       !! [cell 1 starts]
```

Concretely:

1. **`D1`** - first bitmap byte fetched into the data latch.
2. **`A1`** - first attribute byte fetched into the attr latch.
3. **Output Load 1** - `SLoad` and `/AOLatch` strobe together at the next
   pixel-clock falling edge. The shift register accepts the bitmap byte
   from the data latch; the output latch accepts the attribute byte.
   *Cell 0 of the pair starts displaying.*
4. **`D2`** - second bitmap fetched into the (now empty) data latch.
5. **`A2`** - second attribute fetched.
6. **Output Load 2** - 8 pixel clocks (4 T-states) after Output Load 1.
   *Cell 1 of the pair starts displaying.*

Smith's Figure 14-1 plots these signals against the master counter bits.
The crucial property for emulators: **once the output latch is loaded, the
cell's value is fixed for the next 8 pixels.** Writes to RAM that happen
after the data latch has already been loaded for cell N cannot affect cell
N's appearance; they will affect cell N+1 or later, depending on when the
next `/DataLatch` / `/AttrLatch` fires.

### Per-cell vs per-pixel: implications for "race the beam" demos

Several demos exploit the per-cell latching to produce per-scan-line
multicolour effects (Nirvana, "Across the Edge," "Ultraviolet Gamma"): the
CPU rewrites attribute bytes mid-scanline, timed so that the new value
lands in the data latch *before* the next `/AttrLatch` fires for that cell.
On real hardware the result is a clean attribute change across a row, with
no within-cell tearing.

A naive per-pixel emulator that re-reads RAM for each pair of pixels would
see the CPU write commit mid-cell and split a single cell into "old colour
pixels" + "new colour pixels" - a 2-pixel jog at the cell boundary where
the write lands. The fix is to model the real
**latched-once-per-cell** behaviour.

A faithful emulator samples the cell's bitmap and attribute at a
machine-specific point inside the cell display window. On Sinclair ULAs
this falls at pair 2 (mid-cell), which matches the way Sinclair's
contention pushes race-the-beam writes to land late in the cycle. On
Pentagon - which has no memory contention - sampling at pair 0
(cell-start) is sufficient: writes commit instantly, so a cell-start
snapshot already includes everything the CPU wrote before the cell
began displaying.

See [across-the-edge-fix.md](across-the-edge-fix.md) for the original
post-mortem that brought "Across the Edge" up to spec.

### Pixel and attribute path

The data latch feeds an 8-bit shift register (Smith Fig.12-7). The register
shifts MSB-first on each falling edge of the 7 MHz pixel clock, so bit 7 of
the bitmap byte is the leftmost pixel of the cell.

The serial pixel stream drives a 2-to-1 multiplexer (Smith Fig.12-4) that
selects between the ink and paper colours encoded in the attribute byte.
See [spectrum-hardware.md - Attribute File](spectrum-hardware.md#attribute-file-0x5800-0x5aff)
for the attribute bit layout and the bright / flash semantics.

The `bright` bit promotes both ink and paper to the bright half of the
palette; the `flash` bit selects between the normal pixel stream and the
inverted one, switching every 16 frames (Smith Ch.14 "Flash Generation").
The flash counter is driven by `V8` of the frame counter and a 4-bit
sub-counter, so the toggle period is `2^4 = 16 frames = 0.32 s` on PAL.

### Border generation

When `/Border` is high the pixel display is inactive, but the output latch
keeps driving the colour multiplexer. Sinclair routed the 3-bit border
colour register through the **paper** input of the output multiplexer
(Smith Fig.12-6) so changing the border doesn't need a special data path -
it just looks like a paper colour with no pixel ever set.

The catch: the output latch is only reloaded once every 8 pixels
(4 T-states) by `/AOLatch`. A border colour change written to port 0xFE
therefore cannot take effect until the next `/AOLatch` pulse, which means
**border changes round down to the nearest character-cell boundary** (every
4 T-states). Carefully timed `OUT (FE),A` instructions can place horizontal
stripes at cell-aligned positions only, which is the basis for
multicolour-border demos.

On Pentagon the round-down still applies but the "next cell boundary" is
shifted by the 64-T pre-boundary /INT, so race-the-beam routines that work
on Sinclair need different per-row timing on Pentagon.

## RAS / CAS timing

The 4116 (MK4116-style 16k×1) DRAM datasheet (page mode) sets the absolute
floor on how fast the ULA can fetch a pair of bytes. From Smith Ch.13
(Table 13-1):

| Parameter                          | Symbol    |     Min | Use                                                |
| ---------------------------------- | --------- | ------: | -------------------------------------------------- |
| RAS pulse width                    | `tRAS`    |  150 ns | RAS asserted long enough for row addressing.       |
| RAS precharge                      | `tRP`     |  100 ns | Idle time between successive RAS pulses.           |
| RAS-to-CAS delay                   | `tRCD`    |   20 ns | Min time between RAS asserted and CAS asserted.    |
| CAS pulse width                    | `tCAS`    |  100 ns | Time for data to settle on bus.                    |
| CAS precharge                      | `tCP`     |   60 ns | Recovery between CAS pulses (page-mode).           |
| Row address setup (to RAS low)     | `tASR`    |    0 ns | Row address must be valid as RAS falls.            |
| Row address hold (from RAS low)    | `tRAH`    |   20 ns | Row address held after RAS goes low.               |
| Column address setup (to CAS low)  | `tASC`    |    0 ns | Column address valid as CAS falls.                 |
| Column address hold (from CAS)     | `tCAH`    |   45 ns | Column address held after CAS low.                 |
| Data-out hold from CAS high        | `tDH`     |    0 ns | Data driven until CAS releases.                    |

Sinclair's implementation runs CAS pulses at ~216 ns each, gives ~78 ns of
RAS-to-CAS delay, and squeezes a four-byte fetch (two cells worth) into a
single ~8 T-state window. The page-mode read is the reason bitmap and
attribute bytes for the same cell live one row apart in memory: it allows a
single RAS for the row + two CASs for the two column addresses, halving
the per-fetch setup cost.

## Memory contention

The contention mechanism is the CPU-visible side of the ULA sharing the
lower-16K RAM bus with its own display fetches. When the CPU initiates a
memory cycle that lands inside the ULA's fetch window (the second half of
each 8-T chunk), the ULA delays the CPU by stretching the CPU clock until
the bus is free.

### When contention applies

Contention applies only when *all* of these are true on the
issue-3-and-later Sinclair ULAs:

1. The current scan-line is inside the **paper window** (vertical
   coordinates V7..V0 = 0..191 + a small fetch-prefetch range, see below).
2. The horizontal position is inside the **ULA fetch window** of the
   current 8-T chunk (the second half).
3. The CPU's memory access targets **contended memory**, which on the 48K
   is `0x4000-0x7FFF` (the lower 16K), and on 128K-class machines is also
   the upper-16K bank if it is currently paged to an odd page number
   (1, 3, 5, 7).
4. The CPU is in an opcode-fetch (`M1`) or memory-access M-cycle - the
   actual address pin assertion must collide with the ULA window.

### Contention pattern - 48K

The classic 48K pattern (Sinclair issue 3+) is a per-T-state lookup table
of *additional T-states the CPU pays if its access lands in this slot of
the 8-T chunk*:

```text
slot in 8-T chunk:  0   1   2   3   4   5   6   7
contention added:   6   5   4   3   2   1   0   0
```

A CPU memory access on slot 0 of an 8-T chunk waits 6 T-states until the
ULA finishes both its bitmap+attribute fetch and one cell-pair of bus
ownership; an access on slot 6 or 7 is free because the ULA has already
released the bus.

The "fetch window" of the next chunk starts at slot 0 - the pattern is
shifted left by one slot relative to the canonical "first /RAS goes low
while C3 is high" definition (Smith Ch.15, p.146).

### Contention pattern - 128K / +2

The 128K Sinclair ULA (Ferranti 6C001 E-7 with 228-T line) has the same
`6,5,4,3,2,1,0,0` shape but the chunk boundary is offset to align with the
longer scan-line. The contended pages are RAM banks 1, 3, 5, and 7 (the
odd-numbered banks share the lower-16K DRAM's contended bus). When bank 0
is paged at `0xC000-0xFFFF`, the upper 16K is *not* contended even though
it is logically the same physical memory chip.

The page-mask difference matters for `LD (HL),A` style operations into
upper-16K addresses: the same instruction has different cycle counts
depending on the currently-paged RAM bank.

### Contention pattern - +2A / +3 (/WAIT-based)

The Amstrad ASIC on +2A and +3 takes a different mechanical route: instead
of stretching the CPU clock, it asserts the Z80's `/WAIT` line. The
CPU-visible effect is similar (additional T-states inserted into a memory
cycle) but the timing pattern and per-T-state table differ.

The contended-page mask is also different: on +2A/+3, **banks 4-7** are
contended (the high half of the 8-bank address space). This is a
consequence of the ASIC's reorganised DRAM mapping: the contended bus
hosts banks 4-7 instead of the odd-numbered banks.

The /WAIT mechanism means the CPU sees integer-T-state delays only (no
sub-T-state phase shift), and the +2A/+3 contention pattern is more like
`1,0,7,6,5,4,3,2` (one T-state earlier in the chunk relative to the
6C001 pattern), reflecting the ASIC's slightly different fetch alignment.

### No contention - Pentagon

The Pentagon ULA does not contend memory at all. The CPU always sees
constant-cycle access to every address. Race-the-beam demos on Pentagon
rely on the deterministic CPU cycle count rather than on contention
quantisation, which is why Pentagon-targeted code often has different
inner-loop padding than the same code re-targeted for a Sinclair machine.

### The ULA fetch window itself

The fetch window starts when "the first /RAS goes low while C3 is high"
(Smith Ch.15, p.146) - i.e. fetches happen in the second half of each
8-T chunk, aligned to the bus-idle window from the previous chunk's
contention cycle. The window spans:

- 4 T-states (= 8 pixel clocks)
- During which two cells' worth of bitmap+attr are fetched (4 bytes total)
- Sharing a single `/RAS` and using page-mode column-only re-addressing

The fetch window is *only* active during paper lines (V7..V0 inside the
192-line paper range) and during the 128-pixel-wide active section of each
scan-line that contains paper cells. Border-only scan-lines and the left/
right border pixels within a paper scan-line do not trigger a fetch -
during those periods the ULA bus is idle and the CPU is uncontended.

## I/O contention

Contention also applies to port I/O instructions because they drive the
external bus. The pattern depends on:

- Whether the I/O port's address is on **contended memory** (i.e. its
  high byte points to a contended page).
- Whether the port's **low bit (A0)** is 0 - which on the Spectrum means
  "this is the ULA port" (port `0xFE` and its many aliases).

The standard Sinclair I/O contention table is:

| Port type / location                | Wait pattern (T-states added)          |
| ----------------------------------- | -------------------------------------- |
| Low-bit 0, contended high half      | `C:1, C:3` (= 1 + 3 = 4 T total)       |
| Low-bit 0, uncontended high half    | `N:1, C:3` (= 0 + 3 = 3 T)             |
| Low-bit 1, contended high half      | `C:1, C:1, C:1, C:1` (4 × 1T)          |
| Low-bit 1, uncontended high half    | `N:4` (no contention)                  |

`C:n` means "wait until next clear ULA window, then n T-states." `N:n`
means "no contention added." The patterns are different from memory
contention because port I/O has the CPU asserting `/IORQ` at a specific
T-state inside the M-cycle.

### Issue-1 / Issue-2 I/O contention bugs

Early Sinclair ULAs had two distinct I/O contention bugs:

**Issue 1 - the "dead cockroach" fix.** The issue 1 ULA failed to gate
its contention logic with `/IORQ`, so memory contention patterns were
sometimes applied to I/O cycles that shouldn't have been contended at all,
and vice versa. Sinclair shipped a wire-mod fix on issue 1 boards: a
DIP-package-shaped chip with its legs splayed outward (giving it the look
of a dead cockroach) was wired between the ULA and the bus to correct the
gating. Issue 2 ULAs (Ferranti 5C112) had this fix baked in.

**Issue 2 - the "spider" fix.** Issue 2 ULAs still had a subtler bug
involving the `A0` line and `/IORQ` timing for certain port reads. The
"spider" fix was another small daughter board (with many short wires
emerging from a small chip, hence the nickname) that corrected the issue.
Issue 3+ (Ferranti 6C001) had both fixes integrated and is the canonical
"Sinclair I/O contention" pattern that most documentation and tests target.

The emulator targets issue-3+ behaviour and does not model the earlier
bugs.

## Floating bus

When the CPU does an `IN A,(port)` from a port that no peripheral
decodes (i.e. nothing on the bus drives the data lines), the bus floats.
On the **48K and 128K** Sinclair ULAs, the floating value is what the
ULA happens to be reading at that moment - i.e. the current display
fetch's bitmap or attribute byte. This behaviour is exploited by a
small number of games (Cobra, Arkanoid, Sidewize, Short Circuit) to
synchronise to the electron beam without a vsync interrupt.

The canonical test is **`IN A,(0xFF)`** (port `0xFF` is not decoded by
any standard peripheral). The returned byte is:

- The current cell's **bitmap byte** if the read lands during a `D1` or
  `D2` slot of the fetch sequence.
- The current cell's **attribute byte** if it lands during `A1` or `A2`.
- `0xFF` if the read lands during the border, vertical retrace, or any
  other non-fetch period.

On the +2A/+3 the Amstrad ASIC drives the bus with `0xFF` for all
undecoded port reads, so floating bus is *not* available. On Pentagon
the ULA also returns `0xFF` for undecoded ports.

## The snow effect

The classic "snow" artefact on 48K Spectrums is caused by the Z80's
M1 refresh cycle and the ULA's row-address generation contending for the
DRAM address bus at the same time.

Mechanism:

1. The Z80 puts `I:R` on the address bus during the second half of each
   M1 fetch (the refresh phase). Bits 0-6 are the R-register; bit 7..15
   come from the I-register.
2. The ULA wants to drive its own row address during its fetch window.
3. The two address sources are wire-OR'd onto the multiplexed DRAM
   address pins. If the M1 refresh phase overlaps the ULA's `/RAS`
   pulse, the row address that actually latches into the DRAM is the
   bit-wise OR of the two values.
4. The corrupted row address causes the ULA to fetch the *wrong* bitmap
   byte for that cell, producing a 1-cell-wide artefact ("snow") visible
   on screen.

The artefact only appears when:

- The CPU is executing from contended memory (`0x4000-0x7FFF` on 48K).
- The I register contains a value that puts the corrupted address inside
  the screen file area.
- The R-register, as it counts up across M1 cycles, hits the specific
  bit patterns that flip the OR'd address into screen memory.

Setting `I` to a value outside `0x40-0x57` (e.g. ROM area or 0xFE)
prevents snow regardless of R, because the corrupted row will be outside
the screen file.

128K-class machines fixed the bus contention (the ULA owns the address
bus during its fetch and the Z80 refresh is multiplexed onto a different
phase), so snow does not occur on issue-7 ULAs. The Amstrad ASIC on
+2A/+3 also does not exhibit snow. Pentagon has no contention at all and
no snow.

This emulator does not model snow; the painter reads display memory in
its final state at the end of each cell-display window, which sidesteps
both snow and the per-cell latch race - except where it matters for
"race the beam" effects, which the cell-latch painter handles.

## Frame interrupt (/INT)

The maskable Z80 interrupt is asserted by the ULA at a fixed point in
every frame. Two parameters characterise it:

- **Pulse width** - how many T-states the `/INT` line is held low. The
  CPU samples `/INT` at the start of every M-cycle (M1 fetch), so a
  pulse needs to last at least one full M-cycle to be reliably accepted
  by short instruction sequences.
- **Phase** - the T-state offset *within the frame* at which the pulse
  is asserted.

On 48K / 128K / +2 the pulse is **32 T-states** long and asserted at the
frame boundary (T=0). On Pentagon the pulse is **36 T-states** long and
asserted 64 T-states *before* the frame boundary (i.e. in the last
scan-line of the previous frame, at the position that on real hardware
corresponds to "line 319, T-in-line 160").

The pre-boundary Pentagon /INT means that the CPU has 64 T-states more
to do work between /INT acceptance and the start of paper line 0 than
the naïve "/INT at boundary" model would suggest. This buys race-the-beam
routines on Pentagon a small but visible amount of extra setup time.
See [pentagon.md](pentagon.md) for the historical-canonical-references
context.

Summary table:

| Machine       |   /INT pulse width (T) |   /INT phase (T before frame boundary) |
| ------------- | ---------------------: | -------------------------------------: |
| 48K           |                     32 |                                      0 |
| 128K / +2     |                     32 |                                      0 |
| +2A / +3      |                     32 |                                      0 |
| Pentagon      |                     36 |                                     64 |

## Keyboard scanning

The Spectrum keyboard is a passive 8×5 matrix wired between the address
bus and the data bus through diodes. The 8 rows correspond to address
lines `A8-A15`; the 5 columns correspond to data lines `D0-D4`.

To scan a row, the CPU executes `IN A,(0xFE)` with the *high* byte of
the BC register set to a value that has the desired row's address bit
*low* (active-low scan). For example, `BC = 0xFEFE` scans row 0 (caps
shift, Z, X, C, V); `BC = 0x7FFE` scans row 7 (space, sym shift, M, N,
B). Multiple rows can be scanned simultaneously by zeroing multiple bits
of the high byte.

The 8 rows, in order from `A8`-low to `A15`-low:

|   Row | Address bit low   | Keys (D0 ... D4)              |
| ----: | ----------------- | ----------------------------- |
|     0 | A8                | CAPS SHIFT, Z, X, C, V        |
|     1 | A9                | A, S, D, F, G                 |
|     2 | A10               | Q, W, E, R, T                 |
|     3 | A11               | 1, 2, 3, 4, 5                 |
|     4 | A12               | 0, 9, 8, 7, 6                 |
|     5 | A13               | P, O, I, U, Y                 |
|     6 | A14               | ENTER, L, K, J, H             |
|     7 | A15               | SPACE, SYM SHIFT, M, N, B     |

The returned byte on D0..D4 is `0` for keys that are pressed in the
scanned row, `1` otherwise (the matrix is open-collector / pull-up).

The high bits of the returned byte are:

- **D5** - unused (returned high, except on some clones).
- **D6** - **EAR input** (tape input). The CPU samples this bit in tight
  timing loops to decode tape pulses. The exact electrical level depends
  on the ULA revision: issue-2 (5C112) returns the inverted EAR signal;
  issue-3+ returns the EAR signal directly. The emulator implements the
  issue-3+ convention.
- **D7** - unused (returned high).

## EAR / MIC and the beeper

The OUT side of port 0xFE writes:

- **D0-D2** - 3-bit border colour register. Written to the output latch
  on the next `/AOLatch` pulse.
- **D3** - **MIC output** (tape save). Drives the tape jack output line.
- **D4** - **EAR output** (also drives the internal speaker). Toggled in
  pairs by beeper code to produce square waves.

The combination of D3 and D4 drives the speaker amplifier. On **issue 2
ULAs** (5C112) the amplifier is symmetric: D4=0 and D4=1 produce equal
and opposite voltage levels. On **issue 3+ ULAs** (6C001) the amplifier
is asymmetric: setting D3 high (MIC active) raises the speaker baseline
voltage by ~0.3 V, so writing `D3=1,D4=1` is slightly louder than
`D3=0,D4=1`. Some games (Cobra in particular) exploit this asymmetry to
get a louder beeper output on issue 3 machines.

The emulator's audio mixer treats D3+D4 as a 2-bit DAC and uses the
issue-3 levels.

### EAR sampling

The CPU samples the EAR input via `IN A,(0xFE)` reads. The ULA does not
synchronise the EAR signal to its own clock - the level is sampled
combinationally as soon as `/IORQ` and the port-decode go active.

For tape loading, the ROM (and most fast loaders) execute a tight loop
that counts T-states between EAR transitions. Pulse widths in the ROM
loader vary from ~600 T-states (pilot tone) to ~2400 T-states (data 1
bit), and the loader allows a tolerance of about ±100 T-states. The
emulator's tape decoder emits EAR transitions at the exact T-states
specified in the TAP/TZX file; see
[tape-loader-detection.md](tape-loader-detection.md) for the loader-
specific decoders that we recognise.

## Other ULA artefacts

### Dark flash edges

When a cell's `flash` bit toggles between frames, the colour MUX output
changes mid-frame. On a CRT the colour-burst takes a few microseconds to
re-lock to the new chroma, producing a faint dark vertical edge on the
left side of cells with `flash` set. Emulators do not normally model
this.

### Border-coloured screen edges

The first and last visible scan-lines of the paper window often show one
extra row of border-colour pixels because the ULA's `/Border` signal
transitions slightly off from the "192 paper lines exact" boundary. The
emulator's per-machine `border_top` / `border_bottom` constants encode
the visible-row counts that match the standard reference (48K: 48 top
borders, 56 bottom).

### ULA revision-specific T-state quirks

Issue 2 (5C112) is 1 T-state out of phase with issue 3+ (6C001) for
certain memory contention scenarios. The W-of-S contention reference
tables target issue 3+; the emulator does the same.

## +2A / +3 ASIC differences

The Amstrad ASIC keeps the same overall display geometry as the 128K
(228 T-states per line, 311 lines per frame) and is also a 4-T cell
fetch with a double-buffered latch path. The differences are:

| Aspect                          | 128K (6C001 E-7)                | +2A / +3 (Amstrad ASIC)         |
| ------------------------------- | ------------------------------- | ------------------------------- |
| Contention mechanism            | CPU clock stretching            | `/WAIT` line asserted           |
| Contended-page mask             | banks 1, 3, 5, 7                | banks 4, 5, 6, 7                |
| Floating bus                    | yes (display fetch byte)        | no (`0xFF` for undecoded)       |
| Snow effect                     | no                              | no                              |
| Port `0x7FFD` paging            | always writable                 | gated by `0x1FFD` bit 0         |
| Disc controller                 | external                        | internal (765 FDC, +3 only)     |
| Memory paging address space     | 0x7FFD only                     | 0x7FFD + 0x1FFD                 |

The `0x1FFD` port on +2A/+3 adds an extended paging mode that disables
the normal 0x7FFD paging and substitutes one of four special "all RAM"
layouts (page 0+1+2+3, 4+5+6+7, 4+5+6+3, or 4+7+6+3). This is used by
the +3 ROM to run CP/M and is not relevant to the display pipeline.

## Pentagon clone notes

The Pentagon 128 ULA is a Soviet redesign and is not covered by Smith's
book. What is known from the canonical Russian Pentagon community
documentation, confirmed against reference video captured from real
hardware:

- **71680 T-states per frame**, 320 lines, 224 T-states per line. The
  extra 16 lines (vs 48K) go into a taller top border (80 lines instead
  of 48).
- **No memory contention** - the ULA never stalls the CPU. Race-the-beam
  code relies on deterministic CPU cycle counts.
- **No I/O contention** - same reason. The Beta Disk Interface ports
  decode at the same odd-port range as Kempston, gated by TR-DOS ROM
  overlay state.
- **/INT pulse is 36 T-states** wide (vs 32 on Sinclair).
- **/INT is asserted 64 T-states before the frame boundary**, i.e. at
  the position that corresponds to "scan-line 319, T-state-in-line 160."
  The start of paper line 0 is then **17984 T-states after /INT
  acceptance**, which is within a handful of T-states of the canonical
  Pentagon distance documented by community references.
- **Cell-latch sample at cell-start (pair 0).** With no contention,
  CPU writes commit instantly, so a snapshot at the start of the cell
  display window already includes everything the CPU wrote before the
  cell began displaying. There is no sample-vs-render asymmetry on
  Pentagon - the asymmetry only appears for non-zero cell-latch
  offsets on contended machines.
- **No floating bus.** Undecoded port reads return `0xFF`.

See [pentagon.md](pentagon.md) for Pentagon-specific machine layout,
TR-DOS overlay, and Beta Disk Interface details.

## ULA+ and Timex extensions

Two community / clone extensions widen the colour palette and the
display modes:

### ULA+ (palette extension)

ULA+ adds a 64-entry programmable palette accessed via ports `0xBF3B`
(register select) and `0xFF3B` (data). Each palette entry is a packed
`GGGRRRBB` 8-bit value. The original 8-colour `ink/paper/bright/flash`
attribute mapping is replaced by a 4-bit-ink + 2-bit-clut + flash
indexing scheme.

ULA+ is implemented in firmware on most modern clones and is supported
by some emulators but is not part of original Sinclair hardware.

### Timex video modes

The Timex Sinclair TC2048 / TS2068 added two video modes accessed via
port `0xFF`:

- **Mode 1** - standard Spectrum 256×192 (default).
- **Mode 2** - hi-color: still 256×192 pixels but with attribute
  resolution of 8×1 (one attribute per pixel-row of one cell, rather
  than 8×8).
- **Mode 6** - hi-res: 512×192 monochrome with the foreground/background
  colour chosen from one of 8 fixed pairs.

The screen file layout in Timex modes differs from the standard
Spectrum: the bitmap and attribute regions are interleaved across a
larger address space.

## Cross-references in this repo

- [spectrum-hardware.md](spectrum-hardware.md) - Overview-level machine
  description: memory map, display file / attribute file address
  formulas, per-machine memory layouts, and a short ULA summary.
- [pentagon.md](pentagon.md) - Pentagon-specific notes: frame layout,
  TR-DOS overlay, Beta Disk Interface ports.
- [across-the-edge-fix.md](across-the-edge-fix.md) - Post-mortem of the
  painter-anchor and contention fixes that brought "Across the Edge"
  to spec, including the cell-latch insight.
- [AY-3-891X.md](AY-3-891X.md) - The 128K+ programmable sound chip.
- [tape-loader-detection.md](tape-loader-detection.md) - EAR-sampling
  patterns and the loader-specific decoders used for tape support.
- [z80-architecture.md](z80-architecture.md) - Z80 CPU model: M-cycle
  decomposition, contention hook-up, IM2 interrupt acceptance.

## References

This document was assembled by reconciling the following sources. Where
the same fact appears in multiple sources, Smith's circuit-level
analysis was treated as authoritative for Sinclair ULAs and the
World-of-Spectrum FAQ / Phil Kendall's notes for behavioural specifics.

### Primary - Sinclair ULAs

- Chris Smith and Andrew Owen, *The ZX Spectrum ULA: How to Design a
  Microcomputer*, ZX Design and Media, 2010. The only circuit-level
  reference for the Sinclair 5C102 / 5C112 / 6C001 family. Chapters 10
  (Counter), 12 (Pixel and Attribute Path), 13 (RAM Interface), 14
  (Sequence Generation), and 15 (Address Generation) cover the display
  pipeline in full.

- Sinclair Research, *Spectrum 48K Service Manual*, 1983. Schematics
  for the issue 1, 2, and 3 boards including the dead-cockroach and
  spider PCB-level fixes.

- Amstrad plc, *Spectrum +2A / +3 Service Manual*, 1987. Schematics
  and timing notes for the Amstrad ASIC, the 765 FDC integration (+3),
  and the 0x1FFD extended-paging port.

### Primary - DRAM and bus timings

- Mostek MK4116-2/3/4 *16384 × 1-bit Dynamic RAM* datasheet, Mostek
  Corporation, 1979. AC/DC characteristics, including the `tRAS`,
  `tRP`, `tRCD`, `tCAS`, `tCP`, `tASR`, `tRAH`, `tASC`, `tCAH`, `tDH`
  parameters cited above. The MK4116 is the part Sinclair fitted in
  the lower-16K of all issues.

- Texas Instruments TMS4116 datasheet, TI, 1980. Equivalent part with
  identical pin-out and slightly tighter timing margins; used as the
  alternate-source DRAM on some 48K boards.

- Zilog Z80 CPU User Manual, Zilog Inc., 1976 and later revisions. M1
  refresh cycle timing, address-bus behaviour during refresh, /WAIT
  semantics. Relevant to the snow-effect mechanism and the +2A/+3
  /WAIT-based contention.

### Behavioural / timing references

- Philip Kendall, *Spectrum Memory Contention Patterns*, World of
  Spectrum reference series. Documents the 6,5,4,3,2,1,0,0 pattern for
  48K, the offset 128K pattern, and the per-T-state I/O contention
  table.

- World of Spectrum FAQ (worldofspectrum.org). The "48K Reference
  Manual" and "128K Reference Manual" sub-pages enumerate the frame
  T-states, /INT timing, and contention behaviour relied on by most
  contemporary emulators.

- Ian Collier, *Z80 Spectrum Emulator Notes* (1994-1997). The classic
  Spectrum emulator-author reference for /INT timing, contention
  patterns, and the floating-bus behaviour. Predates Smith's circuit
  analysis but agrees with it in every CPU-visible detail.

- Phil Kendall's FUSE emulator documentation, in particular the
  `libspectrum` per-machine timing tables. FUSE is the de-facto
  reference implementation for Spectrum emulation; its per-instruction
  test suite (`tests/in.t`, `tests/expected.t`) is the closest thing
  to a CPU-visible specification of the ULA family.

- Z80 timing tests by Mark Woodmass, including the ZEXDOC and ZEXALL
  validation suites. Originally developed for emulator-author use, now
  the standard cross-emulator Z80 compliance tests.

### Pentagon and Eastern-Bloc clones

- Pentagon 128 reference materials, various Russian-language community
  authors (NedoPC forum, ZX-PK.RU, Speccy.info). The 71680-T frame,
  64-T pre-boundary /INT, and TR-DOS / Beta Disk Interface integration
  details are documented across these sources; none is canonical alone
  but the consensus is consistent.

- TR-DOS technical reference, Technology Research Ltd (UK) and later
  Soviet adaptations. The Beta Disk Interface port range, system
  register layout, and WD1793 integration are covered here.

### ULA-clone extensions

- ULA+ specification, Andrew Owen, 2009. Defines the 64-entry palette
  extension via ports 0xBF3B / 0xFF3B; supported by clones and several
  emulators.

- Timex Sinclair TC2048 / TS2068 reference manuals, Timex of Portugal,
  1984-1985. Documents the additional video modes (mode 1, 2, 6),
  the port 0xFF interface, and the interleaved bitmap/attribute layout
  for hi-color mode 2.

### Game-specific floating-bus exploits

- Andrew Owen and others, *Spectrum floating bus reference*. Catalogues
  the games known to use port 0xFF reads to synchronise to the
  electron beam (Cobra, Arkanoid, Sidewize, Short Circuit, Cobra's
  Arc, and a small number of demos).

### Demo-scene race-the-beam techniques

- Various Nirvana, Multicolor, Gigascreen, and BorderTrix demo-scene
  productions. The per-cell-latched behaviour described in Smith
  Ch.12-14 is what enables these techniques; the demos themselves are
  the empirical proof that emulators have to model the latch correctly
  to reproduce them.

- "Across The Edge" by deMarche, code TmK, music n1k-o, direction zeebr
  (2016). The race-the-beam routines in scenes F2200 (presents),
  F2400 (checker), F3500 (wave), F4900 (hiphop), and F8500 (balls)
  collectively exercise nearly every ULA-emulation edge case relevant
  to Pentagon: pre-boundary /INT, cell-latch sampling, border-colour
  multicolour, attribute mid-cell rewrites, and the asymmetric
  top/bottom border layout.

- "Ultraviolet" by Hooy-Program, music by Gasman (2017). The F8557
  city-scroll scene on 128K / +2 was the original driver for the
  per-cell-latch implementation: it rewrites cell-10 attribute mid-row
  and on a naive per-pixel painter shows a 2-pixel jog at the cell
  boundary. The F6000 multicolour scene is its regression test - it
  exercises the cell-latch on a wide spread of paper-attribute writes
  per scan-line and breaks visibly if either the sample offset or the
  painter anchor is mis-calibrated. Together the two scenes pin the
  Sinclair side of the cell-latch model the same way "Across the Edge"
  pins the Pentagon side.
