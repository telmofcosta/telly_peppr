# Spec256 Colour Formats (.gfx / .ezx / .256)

Spec256 is a 256-colour overlay for ZX Spectrum games. A normal snapshot
(`.sna` or `.z80`) is paired with a colour file that gives **every pixel of
every RAM byte its own palette index**, so the game plays unchanged but
without attribute clash. Nothing about the Spectrum program is altered; the
colour travels alongside the data.

The original DOS emulator (Spec256, 1999) never published the format. What
follows is reconstructed from the community converters that read it and from
sample files, and is marked where it is inference.

## File Set

A game is a group of files sharing a base name. The snapshot and `.gfx` names must match
(`ManicMiner.sna` with `ManicMiner.GFX`); case is not significant.

| Extension     | Size (bytes)   | Contents                                                              |
| ------------- | -------------- | --------------------------------------------------------------------- |
| `.sna`        | 49,179/131,103 | Plain Spectrum snapshot (48K or 128K), not supplied with the colours  |
| `.gfx`        | 393,216        | Colour memory for the 48K RAM at 0x4000-0xFFFF                        |
| `.GF0`-`.GF7` | 131,072        | Colour memory for 128K bank *n* (16,384 addresses x 8 bytes)          |
| `.B00`-`.B99` | 64,000         | 320 x 200 background picture, one palette index per pixel             |
| `.CFG`        | ~220-360       | Text `Key=Value` lines: colour mixing and rendering options           |
| `.GFB`/`.GFA` | 131,072+       | Colour memory for the 16K ROM (coloured character set)                |
| `ROM0.GFX`    | 131,072+       | Same as `.GFB`, under the name EmuZWin writes                         |
| `.ezx`        | variable       | EmuZWin package: snapshot, colour and CFG in one file                 |

The original programs accept `.sna` and `.z80` snapshots only; the converters
in the references read `.sna`. 128K-only banks that the `.gfx` cannot reach (it only covers the
48K visible when the snapshot was taken) get their own `.GFn` files; a bank
with no file, or one containing only flat data, is simply uncoloured.

## .gfx Colour Memory

`.gfx` is 49,152 x 8 = 393,216 bytes: **eight bytes per RAM byte**, in
address order from 0x4000.

```text
offset = (address - 0x4000) * 8 + k       k = 0..7
```

Byte `k` is the palette index (0-255) of pixel bit `k` of that RAM byte, where
bit 0 is the **rightmost** pixel. The bytes are therefore stored
right-to-left relative to the screen. Every RAM byte carries colour, not just
the bitmap at 0x4000-0x57FF: any byte the game later copies into the bitmap
carries its colour with it, which is what makes the overlay work for sprites.

Checked against `Chuckie Egg/CHUCKIE.gfx` + `CHUCKIE.sna`: the first group
`00 ff ff ff ff ff 00 00` read right-to-left is `00 00 ff ff ff ff ff 00`, the
pattern of snapshot byte 0x3E at 0x4000. About 96% of addresses have a
non-zero-index mask equal to the RAM byte; the rest are bytes whose clear
(paper) bits are coloured, or that the snapshot changed.

The indices are literal. A byte with no colour of its own is stored as 0xFF
where its bit is set and 0 where it is clear, and a solid-colour byte is eight
equal indices (the title letters of `Chuckie Egg/CHUCKIE.gfx` are solid index
27). The MiSTer `sna_gfx_to_256.py` converter drops groups of eight equal
indices when building a `.256` from `.sna` + `.gfx` for EmuZWin games, keeping
the plain byte instead, so solid colour is lost on that path; its `.ezx` path
and its DOS-classics path keep it (the DOS path drops a group only when its
value equals the byte).

### ROM colour files

`.GFB`, `.GFA` and `ROM0.GFX` hold 16,384 x 8 = 131,072 bytes for the 16K ROM,
in the same layout. Only the character set at 0x3D00-0x3FFF is used for
colouring text. Files may carry a trailer after the 131,072 bytes (3,600 bytes
in `ROM0.GFX`, 134,672 in total); its contents are not documented. In
`Chuckie Egg/ROM0.GFX` the first 131,072 bytes contain only 0x00 and 0xFF
(the monochrome ROM) and the trailer begins `2e 00 00 00 98 66 40 00`.

## .Bnn Backgrounds

64,000 bytes = 320 x 200, one palette index per pixel, row-major. The
visible Spectrum area (256 x 192) is the centre crop at x = 32, y = 4. Index 0
is "no background". A background shows where the Spectrum pixel's index is 0.

Games with several backgrounds (`.B00`, `.B01`, ...) switch between them by
rules keyed to memory values. The original program does this in per-game
code; the `.CFG` of EmuZWin games does it with probe lines (see below).

## .CFG Settings

Plain text, `Key=Value`, one per line, Latin-1. Unknown keys are ignored.
Lines containing `:` are background probes and are not key/value settings.

| Key                  | Default | Meaning                                                           |
| -------------------- | ------- | ----------------------------------------------------------------- |
| `UpColorsMixed`      | 64      | Count of palette entries at the top (192-255) mixed with the cell |
| `DownColorsMixed`    | 0       | Same, at the bottom of the palette                                |
| `UseBrightInMix`     | 0       | Take the attribute's BRIGHT bit into account when mixing          |
| `UpMixPaper`         | 0       | Top range mixes with PAPER instead of INK                         |
| `DownMixPaper`       | 0       | Bottom range mixes with PAPER instead of INK                      |
| `BkOverFF`           | 0       | Background covers index FF, except where ink is 7                 |
| `GFXReader`          | normal  | Reader family (see below)                                         |
| `GFXPrivateBCDE`     | 0       | Give `LD A,(BC)` / `LD A,(DE)` in RAM their own address per lane  |
| `GFXHoldDI`          | 0       | Keep the plane data at the end of a memory read                   |

Keys that appear in `.CFG` files but are zero/off in every known game:
`GFXLeveledXOR`, `GFXLeveledOR`, `GFXLeveledAND`, `GFXScreenXORbuffered`,
`DownMixChgBright`, `AndMaskCF`. `UpMixChgBright` is set to 50 in eight games;
the MiSTer core ignores it. Other keys seen: `OrderPaletteSigned`, `UpMixPaper`,
`BkMixed`, `BkMixBkAttr`.

`GFXReader` selects a per-game quirk set: `Normal`, `Underwurlde` (also Sabre
Wulf), `Exolon`, `KnightLore`, `Renegade`, `EverybodysAWally`,
`ThreeWeeksInParadise`.

### Palette mixing

Indices 0-191 are fixed 8-bit colours. Indices in the mixed range (by default
192-255) are not absolute: they are a shade that is combined with the INK (or
PAPER, per `UpMixPaper`) of the Spectrum attribute cell the pixel sits in. The
result is the average of the palette colour and the ink at level 0xBF (0xFF
for a BRIGHT cell when `UseBrightInMix` is set).

Index FF, the value of an uncoloured set pixel, is in the mixed range by
default, so it is white averaged with the ink: white ink gives (223, 223, 223)
and yellow ink gives (223, 223, 127). EmuZWin draws it that way (compare
`Chuckie Egg/ChuckieEgg256-title.PNG`, whose "001000" digits are 223 grey, not
the plain Spectrum white). The MiSTer core instead shows FF as the plain
Spectrum pixel. Where FF is outside the mixed ranges (`UpColorsMixed` small or
0), the plain Spectrum pixel is the natural reading; no sample file exercises
it.

## Execution Model

The format only makes sense because of how the original emulator runs it:

- A **master** Z80 executes the game on the real, uncoloured RAM. It makes
  every control-flow decision and every address, so it must see true bytes.
- Eight more Z80s ("planes"), one per colour bit, execute the **same
  instructions** over the 64-bit-wide colour memory, so loads, stores,
  rotates and masks move colour bits exactly as they move pixel bits.
- On a store to the bitmap, the eight planes' bytes go to the eight colour
  planes and the master's byte goes to the Spectrum RAM.

The MiSTer core reproduces this with nine Z80 instances. Games that look up
bit-rearranging tables with a colour-carrying index need per-plane read
windows to keep working (see `RUL1` and "Read windows" below).

### Read windows

A game mirrors or masks a sprite by looking each byte up in a 256-byte table,
`LD A,(HL)` with `L` holding the pixel byte. With the real CPU's address every
plane would read the table entry of the *plain* byte, and the sprite would lose
its colour. Instead, for the reads a rule names, plane p reads the table with
the address its own registers give: plane p of `L` is plane p of the pixel
bytes, so the table rearranges the pixels of every plane exactly as it does
the byte, and the colour is kept (a mirrored sprite stays coloured).

A rule is a range of pages (A15..A8 of the address) and an opcode test
`((opcode ^ op) & mask) == 0`, optionally negated, where the opcode is the last
byte read in an M1 cycle (`xx` for `CB xx` and `ED xx`, `CB` for `DD CB d xx`).
Where the rules come from:

- **Tables found in RAM** (EmuZWin games): every page from 0x40 to 0xFF whose
  256 bytes are a bit-rearranging table (each output bit is an input bit, its
  negation or a constant, and the page is not one constant byte) and has no
  colour of its own (up to 16 stray coloured bytes are tolerated; Mad Mix 2's
  table has six), joining pages one apart, as an any-opcode rule. The colour
  of the tolerated bytes is dropped when the game loads, so a lookup of one of
  them rearranges the pixels without adding a colour.
- **The reader of the game**, from the `GFXReader` key of the `.CFG` or, failing
  that, a name in the file name: Underwurlde/Sabre Wulf (pages F0-FF, opcode
  0A), Exolon (page 64, 1A), Knight Lore (F1, 0A and F2-FF, AE), Renegade (BE,
  B6), Everybody's a Wally (7B, A0), Three Weeks in Paradise (6B, A0), each with
  mask FF.
- **`GFXPrivateBCDE=1`**: pages 40-FF, opcode 0A under mask EF (`LD A,(BC)`,
  `LD A,(DE)`).

## .ezx EmuZWin Package

Header `EZX`, then one or more compressed blocks:

```text
"EZX"
repeat:  u32 LE packed_length, then packed_length bytes of UCL NRV2E-8 stream
```

Each block expands to at most 512 KiB; concatenating all blocks gives the
unpacked image, which starts with the ASCII `Emuz` (an image that is already
unpacked may be stored as is). The image is:

| Offset         | Size             | Contents                                          |
| -------------- | ---------------- | ------------------------------------------------- |
| 0              | 4                | `Emuz`                                            |
| 4              | 2 x 16,384       | ROM banks                                         |
| 32,772         | 8 x 16,384       | RAM banks 0-7 (the real, uncoloured bytes)        |
| 163,844        | 1                | 128K paging lock (non-zero = locked)              |
| 163,845        | 43               | CPU state, see below                              |
| 163,888        | 51               | Sound state (not used)                            |
| 163,939        | chunks to EOF    | Chunks: tag(4), u32 LE size, data                 |

CPU state (starting at 163,845): twelve little-endian words AF, BC, DE, HL,
IX, IY, AF', BC', DE', HL', PC, SP; byte 24 = I; 25 = R; 27 = IFF1; 28 = IFF2;
30 = IM (low 2 bits); 36 = bank at 0xC000; 37 = video bank (bit 0); 38 =
border; 39 = ROM paged at 0x0000 (bit 0; 1 = 48K BASIC). That byte 39 is the
ROM select is inferred from Bruce Lee, whose `.sna` has port 0x7FFD = 0x10
and whose package has 1 there.

The paging lock tells the machine apart in every sample: set for the 48K games
(banks 5, 2 and the one at 0xC000 hold the RAM; Cybernoid II and Gun Runner
have bank 7 there), clear for the 128K ones (Bruce Lee, Head Over Heels).

Chunks:

| Tag    | Size        | Contents                                                             |
| ------ | ----------- | -------------------------------------------------------------------- |
| `GFXM` | 1 + 131,072 | Bank number, then that bank's colour memory as in `.GFn`             |
| `GFXC` | text        | A `.CFG` embedded as text, probe lines included                      |
| `GFXB` | 6 + 64,000  | A background: u16 number, u16 width (320), u16 height (200), picture |

`GFXM` banks 0-7 are RAM banks; bank 17 is the coloured 48K ROM (as `.GFB`).
Other chunks seen and not used: `KEYS`, `COLR`, `LDIR`, `MULT`, `AYST` (AY
state, 71 bytes), `GFXR` (184 bytes), `NAME`, `POKS`, `ASMZ`, `MAP`, `TAPE`,
`JOY` (the 4-character tags of the last two are padded with a space); banks 16 and 19 also occur in `GFXM`.

Unlike `.sna` + `.gfx`, the package carries the real RAM beside the colour,
and the backgrounds and configuration too, so one file is a complete game.

## .256 Container (MiSTer core)

The MiSTer core loads a single file, `.256`: the 128K memory with its eight
colour planes plus CPU state, 1,383,117 bytes (1,383,373 with `OPT1`). It is a
derived format, built from the files above.

| Offset    | Size                | Contents                                                           |
| --------- | ------------------- | ------------------------------------------------------------------ |
| 0         | 131,072 x 9         | Per address: 8 plane bytes (plane 0 first) then the master byte    |
| 1,179,648 | 28                  | Z80 registers                                                      |
| 1,179,676 | 1                   | Port 0x7FFD (bit 5 lock); bits 6-7: per-game options               |
| 1,179,677 | 3                   | CFG: up, down, flags (see below)                                   |
| 1,179,680 | 49,152              | 256 x 192 background (0 = none)                                    |
| 1,228,832 | 8 + 3 x 49,152 + 512| `BGX1`: three more backgrounds, up to eight scene rules            |
| 1,376,808 | 4 + 768 x 8         | `GRX1`: coloured character set 0x3D00-0x3FFF                       |
| 1,382,956 | 72                  | `RUL1`: renderer flags, read windows, master-opcode rules          |
| 1,383,028 | 21                  | `AYS1`: AY registers                                               |
| 1,383,049 | 68                  | `CRD1`: two 32-character credit lines                              |
| 1,383,117 | 256                 | `OPT1`: reserved, level in byte 4                                  |

Planes: the eight bytes of an address are the *transposed* `.gfx` group.
Plane `v` byte, bit `w` = bit `v` of `.gfx` byte `w`. The Z80 register block
is, in order: AF, AF', I, R, SP, PC, BC, DE, HL, IX, BC', DE', HL', IY,
interrupt/mode byte (bit 3 IFF2, bit 2 IFF1, bits 0-1 IM), border.

CFG flags byte: bit 0 UseBrightInMix, 1 UpMixPaper, 2 DownMixPaper, 3
BkOverFF, 4-6 legacy reader profile, 7 "CFG present". `BGX1`/`RUL1` layouts
are in the headers of `spec256_bg_rules.py` and `spec256_rules.py` in the
core's repository.

## Known Unknowns

- The trailing bytes of `ROM0.GFX`/`.GFB` files.
- How the original emulator's per-game start-up, reader and background
  routines (a table of 12 games inside `SPEC256.EXE` v1.2) are encoded
  outside that executable.
- The exact meaning of the probe lines in EmuZWin `.CFG` files.

## References

- Alberto Conde, *SPEC256_MISTER*, <https://github.com/albconde/SPEC256_MISTER>,
  `tools/README.md`, `tools/sna_gfx_to_256.py`, `tools/cfg_to_256.py`,
  `tools/ezx_to_256.py`.
- Andy Karpov, *karabas-go-core-spec256*,
  <https://github.com/andykarpov/karabas-go-core-spec256>.
- Spec256 colour games: <https://github.com/mvvproject/Spec256-Games>.

## Emulator Notes

Work in progress. Implemented so far:

| Part                   | Where                                   | Status                                                           |
| ---------------------- | --------------------------------------- | ---------------------------------------------------------------- |
| `.gfx` loader          | `src/spectrum/snapshot/gfxfile.cr`      | Loads and indexes the colour of 0x4000-0xFFFF                    |
| `.CFG` mixing settings | `src/spectrum/spec256/config.cr`        | Up/Down mix counts, bright, paper flags only                     |
| 256-colour palette     | `src/spectrum/spec256/palette.cr`       | From the MiSTer core's `palette256.vhd`                          |
| Plane words            | `src/spectrum/spec256/plane.cr`         | 64-bit colour word per byte, 8 planes                            |
| Colour memory          | `src/spectrum/spec256/colour_memory.cr` | Plane word per RAM byte; `.gfx` and `.GFn` laid over RAM         |
| Memory mapping         | `src/spectrum/memory/ram_mapped.cr`     | Address to RAM-page offset (paging-aware), side-effect-free read |
| Shadow engine          | `src/spectrum/spec256/shadow.cr`        | Probe CPU + 8 plane CPUs carry colour per step                   |
| Read windows           | `src/spectrum/spec256/read_rules.cr`    | Tables found in RAM, reader profiles, `GFXPrivateBCDE`           |
| Backgrounds            | `src/spectrum/spec256/backgrounds.cr`   | `.Bnn` files, `.CFG` probes that choose between them             |
| Per-game quirks        | `src/spectrum/spec256/quirks.cr`        | Table keyed by file name (from the MiSTer game table)            |
| Screen renderer        | `src/spectrum/spec256/renderer.cr`      | Screen bytes + colour to RGB24, flash off                        |
| Loading and display    | `src/spectrum/spec256/state.cr`         | `.GFX`/`.CFG`/`.GFn` beside a 48K, 128K or +2 snapshot or `.rzx` |

Supported machines: the 48K, the 128K and the +2. Not the +2A/+3 (special
all-RAM paging) or the Pentagon (disk ports); loading a snapshot there leaves
Spec256 off.

While a game runs, the shadow engine updates the colour memory before every
instruction: a probe copy of the CPU logs the instruction's memory accesses
(each as a RAM-page offset, so the current paging decides which bank), and
eight plane CPUs (registers holding plane p of every register) repeat the
instruction, reading and writing plane p of the colour at the real addresses.
Emulation runs about 4.6x real time with it on, against about 27x without.
When the real CPU accepts an interrupt, the two pushed return-address bytes
become plain data (settled at the next instruction). Not tracked: ROM colour
(ROM reads give plain data).

Rewind restores the colour: the colour memory is stored as extra 32 KiB pages
in the rewind ring, and the plane CPUs' registers go into the per-frame
machine state. A reset, or loading a file that has no `.GFX` beside it, drops
the colour; the colour keeps being tracked while the View menu toggle is off,
so turning it back on shows the right picture. On a 128K machine the screen is
the page the ULA shows (5, or 7 with the shadow screen).

The colour files beside an `.rzx` recording of the same name are loaded as
they are beside a snapshot, over the snapshot the recording starts from, and
jumping to another frame of the recording restores the colour. The recording
must start from the state the files were made for; see [rzx.md](rzx.md).

Backgrounds follow the rules of EmuZWin games: where the background has a
colour (non-zero) it replaces index 0, and index FF too when `BkOverFF` is set
and the cell's ink is not white (7), drawn unmixed. A game with several
backgrounds picks one with its `.CFG` probes (first matching line wins, the
previous one stays when none matches; a probe for a background with no file
shows none); the first background is `B00` or the lowest-numbered file.

The coloured ROM (`NAME.GFB`, else `ROM0.GFX`) colours only the 48K ROM's
character set (0x3D00-0x3FFF), and only while the 48K ROM is the one paged in
(always on the 48K, ROM 1 on a 128K). A file whose character set is all zeros
carries no colour and is ignored (Renegade's `.GFB`).

The only per-game quirk implemented is `transparent_paper` for Bruce Lee
(`brucelee256`): index 7 on paper pixels, in RAM and in the ROM font, becomes
0 so that the background shows. It is copied from the MiSTer core's game
table. The game's own files do not say so, and it is not known what rule
EmuZWin uses.

The `.ezx` loader unpacks the package (NRV2E-8 decompressor in Crystal), puts its
registers, border, RAM and paging in the machine, and builds the colour state
from its own chunks. The machine is chosen from the paging lock (48K, or 128K /
+2). The AY state (`AYST`) is not applied, so a 128K game starts with the AY
silent until it programs it.

Read windows are applied for every game, by the rules above; they matter for
Renegade, whose right-facing sprites came out black without them. Not
implemented: `.256`, the XOR a rule may apply to the plane data, the backgrounds
chosen by routines of the original Spec256 for its classics (only EmuZWin-style
`.CFG` probes), and ROM colour outside the character set. The renderer follows
the MiSTer core's non-DOS pixel rules; the DOS-style render used by the
original Spec256 classics is not applied.
