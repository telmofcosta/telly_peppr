# ULAX Colour Driver (.dux)

ULAX is a planned FPGA video extension for the ZX Spectrum by the forum user
Lethargeek. It keeps a 16-bit colour word for every pixel of a 352 x 256
raster (border included), and a small second processor, the "point machine"
(Russian *tochkomat*), runs beside the Z80 and copies, masks and shifts those
pixel words the way the Z80 moves the data. A game therefore plays unchanged
while its sprites and background get independent colours without attribute
clash.

A `.dux` file is the "driver" for one game: a text file that puts point-machine
commands (and some pixel and palette data) into ULAX memory. The format has no
official specification in English. This page is written from the author's
documents (Russian, translated for this project) and from the sample game
pack, and is marked where it is inference.

Sources: the forum thread
<https://spectrumcomputing.co.uk/forums/viewtopic.php?t=2098>, and the
documents `ulax_overview.txt`, `mmu_dpu_ppu.txt`, `ppu_pixel_ops.txt`,
`ppu_special_ops.txt`, `interface.txt`, `dux_file_format.txt`,
`dux_z80_to_ppu.txt` and `dux_tutorial_1.txt` that come with the author's
emulator "emuL". They are not redistributed here (no licence is stated).

## File Set

| File     | Contents                                                      |
| -------- | ------------------------------------------------------------- |
| snapshot | Plain Spectrum snapshot (`.sna`, `.z80`, `.szx`), 48K or 128K |
| `.dux`   | The ULAX driver for that snapshot                             |

The emulator looks beside a loaded snapshot for a file of the same name with
the extension `.dux`, ignoring case. A `.dux` can also be loaded on its own
after a snapshot (the author's emulator takes files in any order). A dux made
for one version of a game (tape, disk, RZX recording) only fits that version's
memory layout.

## Memory Model

ULAX memory has these areas (sizes from `ulax_overview.txt`):

| Area         | Size                | Contents                                                  |
| ------------ | ------------------- | --------------------------------------------------------- |
| rasters      | 2 x 352 x 256 words | The pictures of the two ZX-128 screens, what is displayed |
| pixel area   | 10 x 16K x 8 words  | One word per bit of the 8 RAM and 2 ROM pages of a ZX-128 |
| command area | 10 x 16K words      | One point-machine command per byte of those pages         |
| dynamic page | 16K words           | Command tables for self-modifying code                    |
| palette      | 65,536 words        | Colours for indirect pixels; the top address bit is flash |

Pages 0-7 are the ZX-128 RAM banks, 8 and 9 the two ROMs. On a 48K machine the
RAM at 0x4000, 0x8000 and 0xC000 is pages 5, 2 and 0.

### Pixel word

| Bits               | Meaning                                                                  |
| ------------------ | ------------------------------------------------------------------------ |
| `0GGGGGRRRRRBBBBB` | Direct colour, GRB555                                                    |
| `1nnnnnnnnnnnnnnn` | Indirect colour: index *n* into the palette (which holds direct colours) |

Special words:

| Word          | Meaning                                                              |
| ------------- | -------------------------------------------------------------------- |
| `FFFF`        | Transparent (also what the raster holds as the border colour)        |
| `FFFE`        | Forced transparent: written as `FFFF` when writing with transparency |
| `8000`/`8001` | ZXPaper and ZXInk: the Spectrum's attribute colours                  |
| `FFF0-FFF7`   | Pixels of the translation register T                                 |
| `FFF8/FFF9`   | ZXPaper / ZXInk (SetPaper / SetInk inside a tag)                     |
| `FFFA/FFFB`   | The palette-ring pointer and the next index                          |
| `FFFC/FFFD`   | Permanent / temporary colour tag                                     |

### Screen layout

The physical raster layout is the hardware's business. This emulator puts the
256 x 192 Spectrum paper at x = 48, y = 32 of the 352 x 256 raster, so the
rest is border. A write to a screen pixel byte (page 5 or 7, offsets
0x0000-0x17FF) lands in the raster of that page; every other byte lands in the
pixel area. Pixel 7 of a byte (the high bit) is the leftmost.

### Attribute imitation

When a raster pixel is written as ZXPaper or ZXInk, the stored word is the
palette index of its 8 x 8 cell: `0xF000 + 2 * cell` for screen 0 (page 5),
`0xE000 + 2 * cell` for screen 1 (page 7), plus 1 for ink. A read cycle turns
those indices back into ZXPaper/ZXInk by parity.

When the Spectrum writes an attribute byte (0x5800-0x5AFF), the byte spelt out
in eight pixels goes to the pixel area and four palette words are written for
the cell: ink, flash-ink, paper and flash-paper, taken from the reference
colours by the attribute's colour number and bright bit. If the active colours
are still ZXPaper and ZXInk, direct-colour pixels 1-4 of the written octapixel
replace those reference colours (the "extended attribute").

## Execution Model

The point machine works in step with Z80 machine cycles.

1. In the M1 cycle of an instruction, ULAX reads a 16-bit command from the
   command area at the address of the **last** M1 of the instruction (for
   `ED B0` that is the `B0`; for `DD CB d op` the `CB`). In auto mode the
   command is always `0000`.
2. Each read cycle (including operand reads) fills the octapixel registers M
   and Z with the pixels at the address (the previous values move to m and z).
3. Each write cycle fills X with the eight pixels of the data byte, runs the
   command, and writes W to the pixels at the write address, when the command
   made W its destination. A command that does not write W stops the write
   (`0133` "put 3,3" is the usual blocker).
4. An instruction with no write cycle runs the command once, at the next M1.
5. A prefix byte (`ED`, `CB`, `DD`, `FD`) has its own M1, so the command at the prefix
   address also runs, at the start of the next M1 and before the command of the
   following byte. The game `3wip48` uses this: `5FC3` (mirror register 3) at the
   `ED` of an `ldi` and `0113` at its `A0`.

Auto mode (`0000`) copies X to W, skipping transparent pixels. X is the data
byte turned into pixels: a set bit is SetInk, a clear bit SetPaper. After reset
SetPaper and SetInk are ZXPaper and ZXInk, so an unmodified game looks like a
plain Spectrum.

### Reading: M and Z

* With tags disabled: M is the pixels at the address, Z the data byte in the
  active colours.
* With tags enabled and no tag in the pixels: M as above; Z is the pixels with
  ZXPaper and ZXInk replaced by SetPaper and SetInk, `FFF0-FFF7` by T, and
  `FFFA/FFFB` by the palette-ring words.
* With a tag: `FFFC` or `FFFD` in the leftmost pixel (priority) or rightmost
  pixel. The next two pixels give ink and paper (pixels 6 and 5 for a leftmost
  tag, 1 and 2 for a rightmost one). Z and M become the data byte in those
  colours. A permanent tag (`FFFC`) also makes them the active colours.

### Commands

Commands are 16 bits. The high byte picks the operation, the low byte holds the
operands (register nibbles: 0 = Z or X, 1 = M or W, 2-15 general registers).

| High byte  | Operation | Notes                                                              |
| ---------- | --------- | ------------------------------------------------------------------ |
| `0000ooot` | smix      | single-register mix: put, imask, pmask, xmask, xback, or, and, xor |
| `0010ooot` | dmix      | the same on register pairs                                         |
| `0101d000` | rrld      | rotate by four pixels through a carry register                     |
| `0101dfff` | shrot     | shift/rotate one pixel; `fff` is the incoming pixel                |
| `01010111` | ex        | exchange registers, pairs, alternative pairs or with memory        |
| `01011111` | som       | swip, rip, rev, stras                                              |
| `011ppbbb` | set       | set one or all pixels (paper, ink, carry, transparent)             |
| `1100....` | service   | active colours, palette ring, protection, mode                     |
| `1111....` | table     | look the command up in the dynamic page (first level only)         |

`t` (the low bit of an smix/dmix high byte) set means "do not skip
transparent pixels". The mix operations `imask`, `pmask`, `xmask` and `xback`
are per-pixel versions of the Spectrum's or, and, xor in a three-way logic of
SetPaper, SetInk and other colours (table in `ppu_pixel_ops.txt`). `or`, `and`
and `xor` are bitwise on the 15 colour bits.

The cheat sheet `dux_z80_to_ppu.txt` maps each Z80 instruction to the command
that does the same to pixels; for example `ld r,(hl)` is `0131`-style,
`ldi` is `0111`, `cpl` is `5F33`.

Service commands (`C...`): `1100 ttdd pppp iiii` loads the reference paper and
ink *pppp*/*iiii* as the active colours. `tt` is 00 enable tags, 01 keep, 10
disable; with `tt = 11` the colours go to the palette ring instead. `dd` moves
the ring pointer (01 up, 10 down). `C888` returns to the standard colours with
tags disabled. The `11dd` forms load a single colour, colours from a register
(`C301`: from M, `C30F`: from register F), or the palette pointer. `C33m` marks
an address as write-protected, `CFFm` sets the general protection mask
(non-zero also switches auto mode to FULL), `C330` switches to auto mode.
A loaded driver starts with the general mask 3, which is what the `C333` marks
in the sample dux files need. The documents do not say what emuL starts with,
so this is inference.

## .dux File Syntax

The file is ASCII text of hexadecimal numbers separated by white space. Any
word that is not a number starts a comment that runs to the end of the line
(use `;`). Beware of words made only of the letters A-F.

A number's meaning follows from its digits, not counting leading zeros:

| Digits | Meaning                                                          |
| ------ | ---------------------------------------------------------------- |
| 1-4    | A value                                                          |
| 5      | An abbreviation: first digit plus a four-digit value (see below) |
| 6      | An address                                                       |

* `AAAAAA V1 V2 V3`: store the values from address AAAAAA on, the offset
  growing after each.
* `AAAAAA BBBBBB NN`: copy NN values from BBBBBB to AAAAAA (a forward copy that
  may overlap, like `ldir`).
* `-` before a copy count multiplies it by 8. `-N` before a value skips N
  places. `-BBBBBB` stores one value read from BBBBBB.
* A five-digit number `DVVVV` stores value VVVV at the previous address with
  its first digit replaced by D (used to put a protection mark `C333` on a
  pixel address).

The first digit of an address is the memory type:

| Type    | Area                                                                                           |
| ------- | ---------------------------------------------------------------------------------------------- |
| `1`     | Command area, one address per command                                                          |
| `5`,`6` | Debug layouts of the raster (ignored)                                                          |
| `7`     | Palette and registers (below)                                                                  |
| `8-F`   | Pixel area, one address per eight pixels; the low three bits of the digit are a starting pixel |

The second digit is a page (0-9). With the last four digits below 0x4000 they
are an offset in that page and the run continues into the next page. With
0x4000 or more they are a Spectrum address: 0x4000-0x7FFF is page 5,
0x8000-0xBFFF page 2, 0xC000-0xFFFF the page of the second digit, and beyond
0xFFFF page 8. So `10C850` is the 48K address 0xC850, and `100850` the same
byte seen in RAM bank 0 of a 128K machine.

Type 7, by the second digit:

| Address  | Meaning                                                                                                                                                                                                               |
| -------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `70XXXX` | Palette word at XXXX (the top bit is the flash half)                                                                                                                                                                  |
| `7AXXXX` | Reference colours of Spectrum attributes: low digit is the colour number 0-15; XXXX below 0x0010 is the paper table, otherwise the ink table                                                                          |
| `7B???X` | Border and signal colours                                                                                                                                                                                             |
| `7CXXXX` | Reference colours for the active-colour commands, same layout as `7A`                                                                                                                                                 |
| `7DXXXX` | The dynamic command page                                                                                                                                                                                              |
| `7EXXXX` | Pixel translation table: a pixel value of 0x00FF or less in a later pixel run is replaced by the table entry (identity until set). Inferred from the sample dux files (`7E0000 8000 8001`, then pixel data of 0 to 5) |
| `7FXXXX` | Point-machine registers (ignored)                                                                                                                                                                                     |

## Emulator Notes

Implemented:

| Part                | Where                                | Status                                                             |
| ------------------- | ------------------------------------ | ------------------------------------------------------------------ |
| `.dux` loader       | `src/spectrum/ulax/dux.cr`           | All syntax above; types 5, 6 and `7F` ignored                      |
| Video memory        | `src/spectrum/ulax/vram.cr`          | Rasters, pixel area, commands, palette, references                 |
| Point machine       | `src/spectrum/ulax/point_machine.cr` | smix, dmix, shrot, rrld, ex, som, set, service, first-level tables |
| Renderer            | `src/spectrum/ulax/renderer.cr`      | 352 x 256 RGB24, flash phase, border colour                        |
| Loading and driving | `src/spectrum/ulax/state.cr`         | Probe CPU gives each instruction's accesses                        |

Supported machines: 48K, 128K and +2 (as for Spec256). Loading ULAX switches
Spec256 off. When ULAX is on the picture is the whole 352 x 256 raster, not
the Spectrum composite. The View menu has a ULAX colour toggle, and the status
bar shows "(ULAX)" after the machine name. Rewind keeps the video memory and
the point-machine registers in step.

A `.dux` beside an `.rzx` recording of the same name is loaded as it is beside
a snapshot, over the snapshot the recording starts from, and jumping to
another frame of the recording keeps the video memory and the point-machine
registers in step. The recording must start from the state the `.dux` was made
for; see [rzx.md](rzx.md).

Not implemented: the `$CCC7` control port and its register window, the data
and address mappers of the test snapshots `mappertest1/2`, multi-level table
commands, memory-protection marks written by the Z80 loader window, solid-tile
concealment, breakpoint and logging commands, the second set of attribute
reference colours, `.xna` state files, the +2A/+3 and Pentagon machines. The
interrupt-acknowledge M1 and bytes the emulator writes to RAM itself (fast tape
loading) are not seen by ULAX.

## Known Unknowns

* The author calls the register map and parts of the opcode set provisional
  ("may be changed"). The documents were written for emuL beta builds up to 38.
* Two files that the documents refer to (`ppu_opcode_reference.txt`,
  `dpu.txt`) were not published. Behaviour of rare commands is inferred.
* How commands that both fill a register and write W behave across the two
  write cycles of one instruction is not spelled out; this emulator runs the
  command once and writes its result in each write cycle.
* The carry (lowest pixel of register 2) is changed only by shifts, as the
  documents warn.
* The pixel-to-address formula of the full-screen and low-resolution mappers
  is not documented.
