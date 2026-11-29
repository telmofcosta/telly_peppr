# ZX Spectrum Hardware

## System Overview

| Parameter      | Value                 |
|----------------|-----------------------|
| CPU            | Z80A @ 3.5 MHz        |
| RAM            | 48 KB (0x4000-0xFFFF) |
| ROM            | 16 KB (0x0000-0x3FFF) |
| Display        | 256x192, 15 colors    |
| Refresh rate   | 50 Hz (PAL)           |
| T-states/frame | 69,888                |
| Custom chip    | ULA (Ferranti)        |

---

## Memory Map

```text
  0x0000 +--------------------+
         |     16 KB ROM      |  Read-only. Contains BASIC interpreter
         |                    |  and system routines. Writes are ignored.
  0x4000 +--------------------+
         |   Display File     |  6,144 bytes. Pixel bitmap (interleaved).
         |  (0x4000-0x57FF)   |  Read by ULA for screen rendering.
  0x5800 +--------------------+
         |  Attribute File    |  768 bytes. Color data (32x24 grid).
         |  (0x5800-0x5AFF)   |  One byte per 8x8 pixel cell.
  0x5B00 +--------------------+
         |  Contended RAM     |  ~9 KB. General-purpose RAM, but shared
         |  (0x5B00-0x7FFF)   |  bus with ULA causes wait states.
  0x8000 +--------------------+
         |                    |
         |  Uncontended RAM   |  32 KB. General-purpose RAM with no
         |                    |  ULA bus contention.
  0xFFFF +--------------------+
```

The entire 0x4000-0xFFFF range is contiguous RAM. The display and attribute
regions are ordinary RAM that the ULA reads during screen refresh. The 16 KB
at 0x4000-0x7FFF shares a bus with the ULA and is subject to contention
(see below). The upper 32 KB at 0x8000-0xFFFF has no bus contention.

---

## Memory Contention

The 16 KB at 0x4000-0x7FFF shares a single data bus with the ULA. During
active screen rendering, the ULA reads pixel and attribute bytes in a fixed
8-T-state cycle. When the CPU tries to access the same memory region while
the ULA is reading, the CPU's clock is halted until the ULA finishes. This
is "contention."

### Contention Window

Contention only occurs during the 192 active display scanlines (lines 64-255),
and only during the first 128 T-states of each scanline (32 character columns
x 4 T-states). The remaining 96 T-states per line (horizontal border and
blanking) are contention-free.

| Parameter               | Value  |
|-------------------------|--------|
| First contended T-state | 14,335 |
| Display lines           | 192    |
| Contended T/line        | 128    |
| Contention-free T/line  | 96     |

The first contended T-state is 14,335 (64 border lines x 224 T/line - 1).
The -1 accounts for the ULA locking the bus one cycle before its first pixel
data read.

### Delay Pattern

The delay depends on where in the ULA's 8-T-state cycle the CPU access falls:

```text
  Offset in ULA cycle:  0  1  2  3  4  5  6  7
  CPU wait (T-states):  6  5  4  3  2  1  0  0
```

This pattern repeats 16 times across the 128 contended T-states per scanline.

### What Gets Contended

Contention applies whenever the address bus carries a value in 0x4000-0x7FFF,
regardless of the type of bus activity:

- **Memory reads/writes** - the most common case.
- **Internal processing cycles** - the CPU keeps the last address on the bus
  during internal computation (e.g., the 7 internal cycles of ADD HL,rr hold
  the IR register; the 5 repeat cycles of LDIR hold HL).
- **I/O cycles** - see I/O contention below.

### Implementation

A pre-computed lookup table of 69,888 entries (one per frame T-state) maps
each position to its contention delay. For non-contended T-states the entry
is 0. The CPU calls `memory.contend(address)` at each point where an address
appears on the bus, and the delay is added to the T-state counter before the
bus cycle proceeds.

---

## I/O Contention

I/O operations are also subject to contention, with patterns that depend on
the port address. Two factors determine the pattern:

1. **Port high byte** - whether the upper 8 bits of the port address fall in
   the contended range (0x40-0x7F).
2. **ULA port** - whether bit 0 of the port address is 0 (the ULA responds
   to any even-numbered port).

### I/O Contention Patterns

The notation `C:N` means: apply a contention check (C) or skip it (N), then
advance N T-states. The total base time is always 4T; contention adds extra
wait states.

| High byte | Bit 0 | Pattern            | Description              |
|-----------|-------|--------------------|--------------------------|
| 0x40-0x7F | 0     | C:1, C:3           | Contended + ULA port     |
| 0x40-0x7F | 1     | C:1, C:1, C:1, C:1 | Contended + non-ULA port |
| Outside   | 0     | N:1, C:3           | Uncontended + ULA port   |
| Outside   | 1     | N:4                | No contention            |

For example, reading port 0x40FE (high byte 0x40, bit 0 = 0) applies two
contention checks: one at the start of the I/O cycle and one 1 T-state later.
Reading port 0xFEFF (high byte 0xFE, bit 0 = 1) has no contention at all.

---

## Display File (0x4000-0x57FF)

The Spectrum's display memory uses an interleaved layout. The screen is
divided into three blocks of 64 lines each, and within each block the scan
lines are ordered by scan line first, then character row:

```text
  Address bits: 010 BB SSS RRR CCCCC

  BB    = block number (0-2, each block is 64 pixel lines)
  SSS   = scan line within character cell (0-7)
  RRR   = character row within block (0-7)
  CCCCC = column byte (0-31, each byte is 8 horizontal pixels)
```

### Address Calculation

For screen coordinates (x=0..255, y=0..191):

```text
  column = x / 8                    (0-31)
  address = 0x4000
          | ((y & 0xC0) << 5)       BB:  bits 7-6 of y -> bits 12-11
          | ((y & 0x07) << 8)       SSS: bits 2-0 of y -> bits 10-8
          | ((y & 0x38) << 2)       RRR: bits 5-3 of y -> bits 7-5
          | column                   CCCCC: bits 4-0
```

### Pixel Encoding

Each byte represents 8 horizontal pixels, MSB = leftmost:

```text
  Bit:  7  6  5  4  3  2  1  0
        ^                    ^
        leftmost       rightmost

  1 = ink color, 0 = paper color (from attribute byte)
```

---

## Attribute File (0x5800-0x5AFF)

One byte per 8x8 pixel cell (32 columns x 24 rows = 768 bytes):

```text
  Bit:   7      6     5  4  3    2  1  0
         FLASH  BRIGHT  PAPER     INK
```

| Field  | Bits | Values                                         |
|--------|------|------------------------------------------------|
| INK    | 2-0  | Foreground color (0-7)                         |
| PAPER  | 5-3  | Background color (0-7)                         |
| BRIGHT | 6    | 0 = normal colors, 1 = bright colors           |
| FLASH  | 7    | 0 = normal, 1 = ink/paper swap every 16 frames |

### Attribute Address

For screen coordinates (x=0..255, y=0..191):

```text
  attr_address = 0x5800 + (y / 8) * 32 + (x / 8)
```

---

## Color Palette

16 colors: 8 normal + 8 bright. The BRIGHT attribute bit selects the palette
half. Bright black is the same as normal black.

| Index | Color   | Normal (RGB) | Bright (RGB) |
|-------|---------|--------------|--------------|
| 0     | Black   | #000000      | #000000      |
| 1     | Blue    | #0000D7      | #0000FF      |
| 2     | Red     | #D70000      | #FF0000      |
| 3     | Magenta | #D700D7      | #FF00FF      |
| 4     | Green   | #00D700      | #00FF00      |
| 5     | Cyan    | #00D7D7      | #00FFFF      |
| 6     | Yellow  | #D7D700      | #FFFF00      |
| 7     | White   | #D7D7D7      | #FFFFFF      |

The palette index used for rendering is: `color_code | (bright ? 8 : 0)`

---

## ULA (Uncommitted Logic Array)

The ULA is the Spectrum's custom chip. It handles all I/O through port 0xFE.
For the display pipeline (per-cell byte fetch, double-buffered latches,
RAS/CAS timing, border generation, Pentagon differences) see the
dedicated [ULA reference](ula.md).

### Port 0xFE -- Write (Output)

Any even-numbered port address (bit 0 = 0) addresses the ULA.

```text
  Bit:  7  6  5  4    3     2  1  0
        -  -  -  EAR  MIC   BORDER
```

| Field  | Bits | Purpose                                          |
|--------|------|--------------------------------------------------|
| BORDER | 2-0  | Border color (0-7, same codes as INK/PAPER)      |
| MIC    | 3    | MIC output (cassette save, active high)          |
| EAR    | 4    | Speaker output (beeper, directly drives speaker) |

### Port 0xFE -- Read (Input)

```text
  Bit:  7  6    5  4  3  2  1  0
        -  EAR  -  K4 K3 K2 K1 K0
```

| Field | Bits | Purpose                                   |
|-------|------|-------------------------------------------|
| K0-K4 | 0-4  | Keyboard state (0 = pressed, active low)  |
| EAR   | 6    | Tape input (from EAR socket, active high) |
| 5,7   | 5,7  | Unused (typically read as 1)              |

The high byte of the port address (A8-A15) selects which keyboard half-row(s)
to read. A cleared bit selects that row. Multiple rows can be read
simultaneously (results are ANDed).

---

## Keyboard Matrix

8 half-rows of 5 keys each, active low (0 = pressed):

| Port (hex) | Bit 8 | Bit 0      | Bit 1    | Bit 2 | Bit 3 | Bit 4 |
|------------|-------|------------|----------|-------|-------|-------|
| 0xFEFE     | A8=0  | CAPS SHIFT | Z        | X     | C     | V     |
| 0xFDFE     | A9=0  | A          | S        | D     | F     | G     |
| 0xFBFE     | A10=0 | Q          | W        | E     | R     | T     |
| 0xF7FE     | A11=0 | 1          | 2        | 3     | 4     | 5     |
| 0xEFFE     | A12=0 | 0          | 9        | 8     | 7     | 6     |
| 0xDFFE     | A13=0 | P          | O        | I     | U     | Y     |
| 0xBFFE     | A14=0 | ENTER      | L        | K     | J     | H     |
| 0x7FFE     | A15=0 | SPACE      | SYM SHFT | M     | N     | B     |

To read a specific half-row, set the corresponding address bit to 0 and all
others to 1 in the high byte. For example, reading port 0xFEFE scans the
CAPS SHIFT row. Reading port 0x00FE scans all rows simultaneously.

---

## Beeper (Audio)

The Spectrum has a 1-bit speaker driven by bit 4 of port 0xFE. Sound is
produced by toggling this bit at the desired frequency. The speaker also
receives the tape input signal through the analog circuit (EAR socket
connected to speaker via resistor), which is why loading sounds are audible
even without software echoing.

Audio emulation approach:

1. Record beeper transitions as `{tstates, level}` during CPU execution
2. At end of frame, convert transitions to audio samples at the target rate
   (e.g., 44,100 Hz), placing each sample at its exact T-state position
3. Apply a DC-blocking high-pass filter to remove the constant offset
   (idle beeper produces silence, not a DC level)
4. Mix tape EAR signal into the audio by walking the tape pulse list with
   a separate audio cursor

### Sample Timing

At 3.5 MHz and 44,100 Hz, each audio sample spans ~79.37 T-states. A
persistent fractional sample clock avoids drift:

```text
  tstates_per_sample = 3,500,000 / 44,100 = 79.365...
  samples_per_frame  = 69,888 / 79.365    = 880.59... (alternates 880/881)
```

---

## Frame Timing

| Parameter           | Value        | Notes                                                            |
|---------------------|--------------|------------------------------------------------------------------|
| Clock speed         | 3,500,000 Hz | Nominal; ULA derives it by dividing the 14 MHz master crystal /4 |
| T-states per frame  | 69,888       | = 312 scanlines x 224 T/line                                     |
| Frame rate          | 50.08 Hz     | = 3,500,000 / 69,888                                             |
| Scanlines per frame | 312          | 56 top border + 192 display + 56 bottom border + 8 sync period   |
| T-states per line   | 224          |                                                                  |
| Frame interrupt     | At T=0       | Start of vertical sync pulse                                     |
| Interrupt duration  | 32 T-states  | /INT held low for exactly 32 T-states                            |
| INT to first pixel  | 14,336 T     | = 64 non-display lines x 224 (8 sync + 56 top border)            |

The ULA generates the maskable interrupt (/INT) by combining the vertical
sync signal with horizontal counter bits, producing a pulse exactly 32 T-states
long at the start of each frame. The interrupt fires 64 scan lines (14,336 T-states)
before the first display pixel. The ULA does not place a value on the data bus
during interrupt acknowledge - the bus floats to 0xFF via pull-up resistors.
This is relevant for IM 2: the vector table low byte is always 0xFF.

The ZX Spectrum's vertical sync pulse departs from the PAL specification
in the interest of simplicity: where PAL's interlaced standard expects
a 5-pulse pre-equalising / 5-pulse sync / 5-pulse post-equalising
sequence spanning eight lines, the Spectrum emits a single 256 µs
VSync pulse spanning four scan lines and skips the rest of the
sequence (Smith, *The ZX Spectrum ULA*, p.102). Old CRT sets lock to
this without complaint; modern digital sync separators in HDMI
upscalers and LCD frame-stores often refuse to recognise it. For an
emulator producing a faked composite output, this distinction matters.

### Emulation Loop

```text
  loop:
    begin_frame(cpu.tstates)
    while cpu.tstates < next_frame_boundary:
        cpu.step()
    cpu.interrupt()          -- fire frame INT
    generate_audio()         -- convert beeper/tape transitions to samples
    render_screen()          -- decode display file to framebuffer
    present_display()        -- blit composite to host window
    next_frame_boundary += 69,888
```

### Border Stripes

During tape loading, the ROM changes the border color rapidly (once per tape
edge). To reproduce the iconic loading stripes, track border color transitions
within the frame and render each screen row with the color that was active at
that row's T-state position.

```text
  row_tstates = row * (69,888 / screen_height)
```

---

## Known Hardware Artifacts

Several artifacts arise from the ULA's internal circuit design and bus-sharing
architecture. These are documented in Chapter 23 of Chris Smith's ULA book.

### The Snow Effect

When the CPU reads from contended memory (0x4000-0x7FFF) at the exact
T-state the ULA is latching a display byte, a data bus collision occurs. The
byte read by the CPU corrupts the byte being latched by the ULA's display
shift register, causing a single incorrect character cell to appear on screen
for one frame. This is visible as brief "snow" or sparkle on the display.

The effect is most noticeable with instructions like `PUSH`/`POP` or `LD`
when the stack or operand addresses are in the display file. Some games
deliberately avoid placing the stack in contended memory for this reason.

This emulator does not reproduce the snow effect - doing so cycle-accurately
would require modeling the ULA's display latch and shift register
(Chris Smith, *The ZX Spectrum ULA*, ch. 12). Our renderer reads the
display file at end-of-frame from the final memory state, so the visual
artifact is absent. The snow effect doesn't exist on +2A/+3 (different
bus topology) or Pentagon (no shared bus).

### Dark Flash Edges

Flashing character cells exhibit thin dark vertical lines at their left and
right boundaries. This is caused by propagation delay in the flash XNOR gate
and foreground/background colour multiplexer - the colour output briefly
shows black during the transition between flash and non-flash cells.

### ULA Versions

The contention behavior differs across ULA revisions:

| Issue | ULA Chip | I/O Contention                                                                                                                                      |
|-------|----------|-----------------------------------------------------------------------------------------------------------------------------------------------------|
| 1     | 5C102    | Buggy: released clock wait too early (data bus collisions). Fixed with "dead cockroach" mod on PCB.                                                 |
| 2     | 5C112    | Incorporated the cockroach fix internally. All I/O ports contended (including non-ULA). Fixed with "spider" transistor OR-gating A0 + /IORQ on PCB. |
| 3+    | 6C001    | Removed dedicated I/O handler; memory handler covers both. Same PCB fix for A0 filtering.                                                           |

Our emulator targets the issue 3+ behavior (with the PCB A0 fix), which is
the most common configuration and matches the four I/O contention patterns
documented in the contention section above.

#### +2A and +3 contention differs from 48K/128K

The Amstrad-era +2A and +3 replaced the Ferranti ULA with a custom ASIC
that interfaces to the Z80 via the **/WAIT** control pin, where the
original 48K, 128K, and grey +2 generate wait states by gating the Z80
clock directly (Chris Smith, *The ZX Spectrum ULA*, p.207 footnote 1).
The two mechanisms produce subtly different contention shapes:

- 48K/128K/+2: clock-stopping, "C:1, C:3" pattern.
- +2A/+3: /WAIT-based, contention applied during a different window
  within the M-cycle.

The +2A/+3 also use a **different contended-page mask** for the 128K
paging scheme: pages **4, 5, 6, 7** are contended (instead of the odd
pages 1, 3, 5, 7 on the 128K). Software that runs identically on a
real 128K and +2A is therefore rare; tests like Patrik Rak's
`testpaging` distinguish them by exercising contention at known
T-state positions.

This emulator implements both - see `src/spectrum/memoryplus3.cr` -
but a from-scratch implementer should know that the 48K contention
delay table is *not* reusable on +2A/+3 even though the macro pattern
"C:1, C:3" looks the same.

#### Pentagon is contention-free

The Soviet Pentagon 128 clone takes a third path: no contention at all.
The clock is fixed at 3.584 MHz, every memory page is uncontended, every
I/O port adds zero wait states. See [pentagon.md](pentagon.md) for the
full timing model and consequences.

---

## ROM Character Set

The 48K ROM contains a bitmap font at offset 0x3D00: 96 characters (ASCII
32-127), 8 bytes per character, 1 bit per pixel, MSB = leftmost. This is
the same font used by the Spectrum's PRINT routine and can be extracted for
emulator UI text rendering.

```text
  Character 'A' (ASCII 65) is at ROM offset: 0x3D00 + (65 - 32) * 8 = 0x3E08
  Each character: 8 rows of 8 pixels = 8 bytes
```

---

## ZX Spectrum 128K Additions

The ZX Spectrum 128K extends the 48K with bank-switched memory, a second ROM,
and an AY-3-8912 sound chip. The ULA, display format, frame timing, and
contention mechanism are identical to the 48K.

## 128K System Overview

| Parameter      | Value                          |
|----------------|--------------------------------|
| CPU            | Z80A @ 3.5 MHz (same as 48K)   |
| RAM            | 128 KB (8 pages x 16 KB)       |
| ROM            | 32 KB (2 x 16 KB, switchable)  |
| Sound          | Beeper + AY-3-8912 (3-channel) |
| T-states/frame | 69,888 (same as 48K)           |
| Paging port    | 0x7FFD                         |

---

## 128K Memory Map

The 64 KB address space is divided into four 16 KB slots. Slot 1 and slot 2
have fixed page assignments. Slot 0 (ROM) and slot 3 (RAM) are switchable
via port 0x7FFD.

```text
  0x0000 +--------------------+
         |     Slot 0          |  ROM: switchable between ROM 0 (128K editor)
         |  (0x0000-0x3FFF)    |  and ROM 1 (48K BASIC). Writes ignored.
  0x4000 +--------------------+
         |     Slot 1          |  RAM page 5 (always). Contended.
         |  (0x4000-0x7FFF)    |  Contains display file + attributes.
  0x8000 +--------------------+
         |     Slot 2          |  RAM page 2 (always). Uncontended.
         |  (0x8000-0xBFFF)    |
  0xC000 +--------------------+
         |     Slot 3          |  RAM page 0-7 (switchable via port 0x7FFD).
         |  (0xC000-0xFFFF)    |  Contended when an odd-numbered page is selected.
  0xFFFF +--------------------+
```

### RAM Pages

| Page | Slot        | Contended | Notes                                           |
|------|-------------|-----------|-------------------------------------------------|
| 0    | Slot 3 only | No        | Default page at startup                         |
| 1    | Slot 3 only | Yes       |                                                 |
| 2    | Slot 2      | No        | Always mapped at 0x8000-0xBFFF                  |
| 3    | Slot 3 only | Yes       |                                                 |
| 4    | Slot 3 only | No        |                                                 |
| 5    | Slot 1      | Yes       | Always mapped at 0x4000-0x7FFF (normal display) |
| 6    | Slot 3 only | No        |                                                 |
| 7    | Slot 3 only | Yes       | Shadow screen (when selected)                   |

Odd-numbered pages (1, 3, 5, 7) share the bus with the ULA and are contended
during active display, just like the 0x4000-0x7FFF region on the 48K. The
contention delay pattern is identical (same ULA timing).

### ROM Banks

| ROM | Contents                   | Selected when |
|-----|----------------------------|---------------|
| 0   | 128K editor / menu         | Bit 4 = 0     |
| 1   | 48K BASIC (same as 48.rom) | Bit 4 = 1     |

---

## Port 0x7FFD - Paging Control

The paging register is at port 0x7FFD. It is decoded when A15 = 0 and A1 = 0,
meaning any port address matching the pattern `0xxxxxxxxxxxxxxx0x` in binary.
The standard test is `(port & 0x8002) == 0`.

```text
  Bit:  7  6  5     4      3       2  1  0
        -  -  LOCK  ROM    SCREEN  RAM PAGE
```

| Field    | Bits | Purpose                                                                                                                |
|----------|------|------------------------------------------------------------------------------------------------------------------------|
| RAM PAGE | 0-2  | RAM page number (0-7) mapped into slot 3 (0xC000)                                                                      |
| SCREEN   | 3    | Display page: 0 = page 5 (normal), 1 = page 7 (shadow)                                                                 |
| ROM      | 4    | ROM select: 0 = ROM 0 (128K), 1 = ROM 1 (48K)                                                                          |
| LOCK     | 5    | Paging lock: once set, all further writes to 0x7FFD are ignored until hardware reset. Used for 48K compatibility mode. |
| 6-7      | 6-7  | Unused                                                                                                                 |

### Paging Lock

When bit 5 is written as 1, the paging register latches and cannot be changed
until the machine is reset. The 128K ROM's "48 BASIC" menu option uses this
to switch to ROM 1 (48K BASIC), map page 0 into slot 3, and lock the
configuration - making the machine behave identically to a 48K.

### Initial State (after reset)

| Field    | Value | Effect                 |
|----------|-------|------------------------|
| RAM PAGE | 0     | Page 0 in slot 3       |
| SCREEN   | 0     | Normal screen (page 5) |
| ROM      | 0     | ROM 0 (128K editor)    |
| LOCK     | 0     | Paging unlocked        |

---

## Shadow Screen

The 128K has two screen areas. The normal screen is always in RAM page 5
(at 0x4000-0x5AFF when viewed through slot 1). The shadow screen occupies
the same offsets within RAM page 7.

When bit 3 of port 0x7FFD is set, the ULA reads display data from page 7
instead of page 5. The CPU can write to the shadow screen by mapping page 7
into slot 3 (writing 0x07 to bits 0-2 of 0x7FFD) and accessing 0xC000-0xDAFF.

Both screens use the same interleaved display file format and attribute layout
as the 48K - the only difference is which RAM page the ULA reads from.

---

## 128K Contention

The contention mechanism is identical to the 48K (same ULA, same clock
interruption technique, same delay pattern). The difference is which addresses
are contended:

- **Slot 1 (0x4000-0x7FFF)**: Always contended (page 5 is odd).
- **Slot 2 (0x8000-0xBFFF)**: Never contended (page 2 is even).
- **Slot 3 (0xC000-0xFFFF)**: Contended only when an odd-numbered page
  (1, 3, 5, or 7) is selected.
- **Slot 0 (0x0000-0x3FFF)**: Never contended (ROM).

I/O contention follows the same four-pattern model as the 48K, but the
"contended high byte" test must also consider slot 3: a port address in
0xC000-0xFFFF is contended when an odd page is mapped there.

---

## AY-3-8912 Sound Chip

The 128K includes a General Instrument AY-3-8912 Programmable Sound Generator
(PSG), providing three square-wave tone channels and a noise generator. It is
accessed through two I/O ports:

| Port   | Direction | Purpose                            |
|--------|-----------|------------------------------------|
| 0xFFFD | Write     | Select AY register (0-13)          |
| 0xFFFD | Read      | Read selected AY register          |
| 0xBFFD | Write     | Write data to selected AY register |

### AY Registers

| Register | Purpose                                                   |
|----------|-----------------------------------------------------------|
| 0-1      | Channel A tone period (12-bit)                            |
| 2-3      | Channel B tone period (12-bit)                            |
| 4-5      | Channel C tone period (12-bit)                            |
| 6        | Noise period (5-bit)                                      |
| 7        | Mixer: enable/disable tone+noise per channel (active low) |
| 8        | Channel A amplitude (4-bit) or envelope mode (bit 4)      |
| 9        | Channel B amplitude                                       |
| 10       | Channel C amplitude                                       |
| 11-12    | Envelope period (16-bit)                                  |
| 13       | Envelope shape (4-bit)                                    |

The AY clock is 1.7734 MHz (half the CPU clock). Tone frequency is calculated
as: `AY_clock / (16 * tone_period)`. The envelope generator provides automatic
amplitude modulation across several waveform shapes (sawtooth, triangle, etc.).

Port 0xFFFD is decoded when A15 = 1 and A1 = 0. Port 0xBFFD is decoded when
A15 = 1, A14 = 0, and A1 = 0.

For the full register-level reference (envelope shapes, noise LFSR algorithm,
non-linear D/A volume table, mixer semantics, chip variants), see the local
mirror of [CPCWiki - PSG](external/cpcwiki.eu%20-%20PSG.html). Note the AY
clock differs across machines: 1.7734 MHz on the Spectrum, 1.75 MHz on the
Pentagon (the CPCWiki page lists both values).

---

## Pentagon 128

The Pentagon is a Soviet 128K clone with three CPU-visible differences
from the original: a different frame timing (71680 T-states at 50 Hz
exact, 3.584 MHz clock), no memory or I/O contention, and the Beta Disk
Interface (a WD1793 floppy controller plus a third ROM that pages in
automatically via an M1 fetch trap at `0x3D00..0x3DFF`). Everything
else - paging, AY, keyboard, beeper, screen - is bit-identical to the
128K.

See [pentagon.md](pentagon.md) for the full reference: timing constants,
TR-DOS ROM auto-paging rules, BDI port map, WD1793 status-bit
semantics, and the `.trd` / `.scl` disk image formats.
