# `.vgm` / `.vgz` (Video Game Music)

A log of sound-chip writes with sample-based waits, for many chips. This page
covers what an AY-3-8910/8912 player needs. `.vgz` is a `.vgm` compressed
with gzip: "files can also be GZip compressed into .vgz files. However, a VGM
player should attempt to support compressed and uncompressed files with either
extension." The libvgm loader detects gzip by the content bytes `0x1F 0x8B`,
not by the file extension.

**Status of this page: confirmed.** The text follows the official page,
<https://vgmrips.net/wiki/VGM_Specification> (revision 6200, last edited 28
August 2026, which includes the VGM 1.72 beta additions), A copy is kept in
[`documentation/external/`](../../external/vgmrips.net%20-%20VGM%20Specification.html).
The page is licensed CC BY-NC-SA 3.0. Earlier, `vgmspec171.txt` (VGM Spec
v1.71 beta, in the vgmplay repository) was used; the official page differs
from it in the points listed under [Differences from the 1.71 beta
text](#differences-from-the-171-beta-text). The `VGMFile.h` of vgmplay, the
code of libvgm and the GD3 v1.00 spec were used as cross-checks.

## Byte order and offsets

- All integers are unsigned and **little-endian**.
- Unused header space "is reserved for future expansion, and must be zero".
- Offsets are **relative to their own position in the file**: the GD3 offset
  at 0x14 is the file position of the GD3 tag minus 0x14.

## Header (256 bytes)

Versions are BCD: "Version 1.71 is stored as 0x00000171".

|    Offset | Size | Field                                                                         | Since     |
| --------: | ---: | ----------------------------------------------------------------------------- | --------- |
|      0x00 |    4 | `Vgm` plus a space: `0x56 0x67 0x6D 0x20`                                     |           |
|      0x04 |    4 | End-of-file offset (file length minus 4)                                      |           |
|      0x08 |    4 | Version                                                                       |           |
|      0x0C |    4 | SN76489 clock                                                                 |           |
|      0x10 |    4 | YM2413 clock                                                                  |           |
|      0x14 |    4 | GD3 offset (0 = none; "usually stored immediately after the VGM data")        |           |
|      0x18 |    4 | Total samples ("total of all wait values in the file")                        |           |
|      0x1C |    4 | Loop offset (0 = no loop)                                                     |           |
|      0x20 |    4 | Loop samples (0 = no loop; total of the waits from the loop point to the end) |           |
|      0x24 |    4 | Rate (see below)                                                              | 1.01      |
|      0x28 |    2 | SN76489 feedback                                                              | 1.10      |
|      0x2A |    1 | SN76489 shift register width                                                  | 1.10      |
|      0x2B |    1 | SN76489 flags                                                                 | 1.51      |
|      0x2C |    4 | YM2612/YM3438 clock                                                           | 1.10      |
|      0x30 |    4 | YM2151/YM2164 clock                                                           | 1.10      |
|      0x34 |    4 | VGM data offset                                                               | 1.50      |
|      0x38 |    4 | Sega PCM clock                                                                | 1.51      |
|      0x3C |    4 | Sega PCM interface register                                                   | 1.51      |
|      0x40 |    4 | RF5C68 clock                                                                  | 1.51      |
|      0x44 |    4 | YM2203 clock                                                                  | 1.51      |
|      0x48 |    4 | YM2608 clock                                                                  | 1.51      |
|      0x4C |    4 | YM2610/YM2610B clock                                                          | 1.51      |
|      0x50 |    4 | YM3812 clock                                                                  | 1.51      |
|      0x54 |    4 | YM3526 clock                                                                  | 1.51      |
|      0x58 |    4 | Y8950 clock                                                                   | 1.51      |
|      0x5C |    4 | YMF262 clock                                                                  | 1.51      |
|      0x60 |    4 | YMF278B clock                                                                 | 1.51      |
|      0x64 |    4 | YMF271 clock                                                                  | 1.51      |
|      0x68 |    4 | YMZ280B clock                                                                 | 1.51      |
|      0x6C |    4 | RF5C164 clock                                                                 | 1.51      |
|      0x70 |    4 | PWM clock                                                                     | 1.51      |
|  **0x74** |    4 | **AY8910 clock**                                                              | 1.51      |
|  **0x78** |    1 | **AY8910 chip type**                                                          | 1.51      |
|  **0x79** |    1 | **AY8910 flags**                                                              | 1.51      |
|      0x7A |    1 | YM2203/AY8910 flags                                                           | 1.51      |
|      0x7B |    1 | YM2608/AY8910 flags                                                           | 1.51      |
|      0x7C |    1 | Volume modifier                                                               | 1.60      |
|      0x7D |    1 | reserved                                                                      |           |
|      0x7E |    1 | Loop base                                                                     | 1.60      |
|      0x7F |    1 | Loop modifier                                                                 | 1.51      |
|      0x80 |    4 | GameBoy DMG clock                                                             | 1.61      |
|      0x84 |    4 | NES APU clock                                                                 | 1.61      |
|      0x88 |    4 | MultiPCM clock                                                                | 1.61      |
|      0x8C |    4 | uPD7759 clock                                                                 | 1.61      |
|      0x90 |    4 | OKIM6258 clock                                                                | 1.61      |
|      0x94 |    1 | OKIM6258 flags                                                                | 1.61      |
|      0x95 |    1 | K054539 flags                                                                 | 1.61      |
|      0x96 |    1 | C140 chip type                                                                | 1.61      |
|      0x97 |    1 | reserved                                                                      |           |
|      0x98 |    4 | OKIM6295 clock                                                                | 1.61      |
|      0x9C |    4 | K051649/K052539 clock                                                         | 1.61      |
|      0xA0 |    4 | K054539 clock                                                                 | 1.61      |
|      0xA4 |    4 | HuC6280 clock                                                                 | 1.61      |
|      0xA8 |    4 | C140 clock                                                                    | 1.61      |
|      0xAC |    4 | K053260 clock                                                                 | 1.61      |
|      0xB0 |    4 | Pokey clock                                                                   | 1.61      |
|      0xB4 |    4 | QSound clock                                                                  | 1.61      |
|      0xB8 |    4 | SCSP clock                                                                    | 1.71      |
|      0xBC |    4 | Extra header offset                                                           | 1.70      |
|      0xC0 |    4 | WonderSwan clock                                                              | 1.71      |
|      0xC4 |    4 | Virtual Boy VSU clock                                                         | 1.71      |
|      0xC8 |    4 | SAA1099 clock                                                                 | 1.71      |
|      0xCC |    4 | ES5503 clock                                                                  | 1.71      |
|      0xD0 |    4 | ES5505/ES5506 clock                                                           | 1.71      |
|      0xD4 |    1 | ES5503 channels                                                               | 1.71      |
|      0xD5 |    1 | ES5505/6 channels                                                             | 1.71      |
|      0xD6 |    1 | C352 clock divider                                                            | 1.71      |
|      0xD7 |    1 | reserved                                                                      |           |
|      0xD8 |    4 | Seta X1-010 clock                                                             | 1.71      |
|      0xDC |    4 | Namco C352 clock                                                              | 1.71      |
|      0xE0 |    4 | Irem GA20 clock                                                               | 1.71      |
|      0xE4 |    4 | Mikey (Atari Lynx) clock                                                      | 1.72 beta |
| 0xE8-0xFF |      | Reserved, must be 0                                                           |           |

**Rate (0x24).** "Rate of recording in Hz, used for rate scaling on playback.
It is typically 50 for PAL systems and 60 for NTSC systems. It should be set
to zero if rate scaling is not appropriate - for example, if the game
adjusts its music engine for the system's speed." VGM 1.00 files have 0.

- **Data start.** For version 1.50 and later, the VGM data offset at 0x34 is
  relative ("If the VGM data starts at absolute offset 0x40, this will contain
  value 0x0000000C"). Before 1.50 it "should be 0 and the VGM data must start
  at offset 0x40".
- If the data starts below 0x100, "all overlapping header bytes have to be
  handled as they were zero".
- **Loop base / modifier.** `NumLoops = NumLoopsModified - LoopBase`;
  `NumLoops = ProgramNumLoops * LoopModifier / 0x10` (modifier default 0
  equals 0x10).

### AY8910 fields

- **0x74 clock**: "Input clock rate in Hz for the AY8910 chip. A typical
  value is 1789772. It should be 0 if there is no AY8910 chip used."
- **Dual chip**: "Dual chip support is activated by setting bit 30
  (0x40000000) in the chip's clock value." AY8910 is on the list of chips
  that support it.
- **0x78 chip type**: 0x00 AY8910, 0x01 AY8912, 0x02 AY8913, 0x03 AY8930,
  0x04 AY8914, 0x10 YM2149, 0x11 YM3439, 0x12 YMZ284, 0x13 YMZ294. "If the
  AY8910 is not used then this may be omitted (left at zero)."
- **0x79 flags** (default 0x01): bit 0 legacy output, bit 1 single output,
  bit 2 discrete output, bit 3 raw output, bit 4 "YMxxxx pin 26 (clock
  divider) low", bits 5-7 reserved (must be zero). "For additional
  description see ay8910.h in MAME source code": that file was not read, so
  the exact effect of bits 0-3 is **unknown** here. libvgm passes bytes 0x78
  and 0x79 to its AY8910 device as chip type and chip flags. The field "may
  be omitted (left at zero)" if no AY8910 is used.
- **0x7A / 0x7B**: "Misc flags for the AY8910", specific to the AY8910
  "connected with/part of" the YM2203 and the YM2608. No bit list is given.

## Command stream

The stream starts at the data offset and ends at `0x66`.

|       Command | Operands                             | Meaning                                                                                                                                                                                                              |
| ------------: | ------------------------------------ | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
|        `0x00` |                                      | No-op; players should skip it                                                                                                                                                                                        |
|        `0x31` | `dd`                                 | AY8910 stereo mask, `dd` = bits `i y r3 l3 r2 l2 r1 l1` (bit 7 down to bit 0): `i` chip instance (0 or 1), `y` 1 = YM2203 SSG / 0 = AY8910, `l1`-`l3` enable channel 1-3 on the left speaker, `r1`-`r3` on the right |
| `0x30`-`0x3F` | 1 byte                               | Reserved for future use, apart from the uses listed in the page (`0x30` second SN76489, `0x31` above, `0x3F` Game Gear stereo of the second chip)                                                                    |
|        `0x40` | `aa dd`                              | Mikey (Atari Lynx): write `dd` to register `aa` (VGM 1.72 beta)                                                                                                                                                      |
| `0x41`-`0x4E` | 2 bytes                              | Reserved for future use (one byte before 1.60)                                                                                                                                                                       |
|        `0x61` | `nn nn`                              | Wait `n` samples (0-65535)                                                                                                                                                                                           |
|        `0x62` |                                      | Wait 735 samples (60 Hz)                                                                                                                                                                                             |
|        `0x63` |                                      | Wait 882 samples (50 Hz)                                                                                                                                                                                             |
|        `0x66` |                                      | End of sound data                                                                                                                                                                                                    |
|        `0x67` | `0x66 tt ss ss ss ss data`           | Data block of type `tt`, 32-bit size. Unknown types must be skipped.                                                                                                                                                 |
|        `0x68` | `0x66 cc oo oo oo dd dd dd ss ss ss` | PCM RAM write (a size of 0 means 0x01000000 bytes)                                                                                                                                                                   |
| `0x70`-`0x7F` |                                      | Wait `n+1` samples (`n` = 0-15)                                                                                                                                                                                      |
| `0x80`-`0x8F` |                                      | YM2612 write then wait `n` samples (not `n+1`)                                                                                                                                                                       |
|    **`0xA0`** | `aa dd`                              | **AY8910: write `dd` to register `aa`**                                                                                                                                                                              |
| `0xA1`-`0xAF` |                                      | Not rows of the command table. The dual-chip note says chips of the YM family that use `0x5n` use `0xAn` for the second chip. This is not the AY rule below.                                                         |
| `0xC9`-`0xCF` | 3 bytes                              | Reserved                                                                                                                                                                                                             |
| `0xD7`-`0xDF` | 3 bytes                              | Reserved                                                                                                                                                                                                             |
| `0xE2`-`0xFF` | 4 bytes                              | Reserved                                                                                                                                                                                                             |

- **Second AY chip**: "All other chips use bit 7 (0x80) of the first
  parameter byte to distinguish between the 1st and 2nd chip (0x00-7F = Chip
  1, 0x80-0xFF = chip 2)". This applies to `0xA0`. (The YM-family second-chip
  rule `0x5n` to `0xAn` is a different rule and does not apply to the AY.)
- Reserved commands: "On encountering these, the correct number of bytes
  should be skipped." (The v1.71 beta text added: "When encountering
  undefined commands, the processing of the file should be stopped
  instantly." The official page has no such sentence.)
- "VGMs run with a rate of 44100 samples per second. All sample values use
  this unit." The 735 and 882 shortcuts are 44100 / 60 and 44100 / 50 (libvgm
  comments say the same).

### Operand bytes of every command

A player that plays one chip still has to skip the commands of the others, so
it needs the size of every command. From the official page, as the bytes that
follow the command byte:

|       Command | Operand bytes | Meaning                                                                                                                                                       |
| ------------: | ------------: | ------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `0x30`-`0x3F` |             1 | `0x30` second SN76489, `0x31` AY8910 stereo mask, `0x3F` second Game Gear stereo; the rest reserved                                                           |
|        `0x40` |             2 | Mikey write (`aa dd`)                                                                                                                                         |
| `0x41`-`0x4E` |             2 | Reserved                                                                                                                                                      |
|        `0x4F` |             1 | Game Gear PSG stereo                                                                                                                                          |
|        `0x50` |             1 | SN76489 write                                                                                                                                                 |
| `0x51`-`0x5F` |             2 | Writes of YM2413, YM2612 (2), YM2151, YM2203, YM2608 (2), YM2610 (2), YM3812, YM3526, Y8950, YMZ280B, YMF262 (2)                                              |
|        `0x61` |             2 | Wait `nn nn` samples                                                                                                                                          |
| `0x62`/`0x63` |             0 | Wait 735 or 882 samples                                                                                                                                       |
|        `0x66` |             0 | End of sound data                                                                                                                                             |
|        `0x67` |     see below | Data block: `0x66 tt ss ss ss ss`, then `ss` bytes of data                                                                                                    |
|        `0x68` |            11 | PCM RAM write: `0x66 cc oo oo oo dd dd dd ss ss ss`                                                                                                           |
| `0x70`-`0x7F` |             0 | Wait `n+1` samples                                                                                                                                            |
| `0x80`-`0x8F` |             0 | YM2612 data bank write, then wait `n` samples                                                                                                                 |
|        `0x90` |             4 | DAC stream setup: `ss tt pp cc`                                                                                                                               |
|        `0x91` |             4 | DAC stream data: `ss dd ll bb`                                                                                                                                |
|        `0x92` |             5 | DAC stream frequency: `ss ff ff ff ff`                                                                                                                        |
|        `0x93` |            10 | DAC stream start: `ss aa aa aa aa mm ll ll ll ll`                                                                                                             |
|        `0x94` |             1 | DAC stream stop: `ss`                                                                                                                                         |
|        `0x95` |             4 | DAC stream fast start: `ss bb bb ff`                                                                                                                          |
|        `0xA0` |             2 | AY8910 write `aa dd`                                                                                                                                          |
| `0xA1`-`0xAF` |             2 | Second-chip writes of the YM family (see the dual-chip note)                                                                                                  |
| `0xB0`-`0xBF` |             2 | Writes of RF5C68, RF5C164, PWM, GameBoy DMG, NES APU, MultiPCM, uPD7759, MSM6258, MSM6295, HuC6280, K053260, Pokey, WonderSwan, SAA1099, ES5506 (8-bit), GA20 |
| `0xC0`-`0xC8` |             3 | Memory and register writes of Sega PCM, RF5C68, RF5C164, MultiPCM, QSound, SCSP, WonderSwan, VSU, X1-010                                                      |
| `0xC9`-`0xCF` |             3 | Reserved                                                                                                                                                      |
| `0xD0`-`0xD6` |             3 | Writes with a port: YMF278B, YMF271, SCC1, K054539, C140, ES5503, ES5506 (16-bit)                                                                             |
| `0xD7`-`0xDF` |             3 | Reserved                                                                                                                                                      |
|        `0xE0` |             4 | Seek in the YM2612 data bank                                                                                                                                  |
|        `0xE1` |             4 | C352 write                                                                                                                                                    |
| `0xE2`-`0xFF` |             4 | Reserved                                                                                                                                                      |

Not in the official page: `0x00` (a no-op in the 1.71 beta text), `0x01`-`0x2F`,
`0x60`, `0x64`, `0x65`, `0x69`-`0x6F` and `0x96`-`0x9F`. Their sizes are
**unknown**, so a player cannot skip them.

## Extra header

Pointed to by the offset at 0xBC (0 = none). Offsets inside it are relative to
their own position, like the main header. It holds user-adjustable data for
second chips and volumes.

| Offset | Size | Field                                                                             |
| -----: | ---: | --------------------------------------------------------------------------------- |
|      0 |    4 | Header size, including this field, "4 or larger, depending on the needed offsets" |
|      4 |    4 | Chip-clock list offset (present if the size is 8 or more)                         |
|      8 |    4 | Chip-volume list offset (present if the size is 12 or more)                       |

The official page shows this as a table with the fields at byte offsets 0, 4
and 8; the widths follow `VGMFile.h` (`VGM_HDR_EXTRA`: three 32-bit fields)
and the libvgm reader. The page says the extra header "has to be placed
between the usual header and the actual VGM data".

**Chip-clock list** (clocks of second chips): 1 byte entry count, then
5-byte entries: chip ID (1 byte, "chip order follows the header") and the
clock of the second chip (4 bytes, little-endian). In libvgm this list is
used only if bit 30 (`0x40000000`) of the chip's main clock is set.

**Chip-volume list**: 1 byte entry count, then 4-byte entries:

| Offset | Size | Field                                                                                                                                  |
| -----: | ---: | -------------------------------------------------------------------------------------------------------------------------------------- |
|      0 |    1 | Chip ID ("chip order follows the header"). If bit 7 is set, it is the volume of a paired chip (for example the AY part of the YM2203). |
|      1 |    1 | Flags. If bit 0 is set, it is the volume of the second chip.                                                                           |
|      2 |    2 | Volume. If bit 15 is 0 it is absolute. If bit 15 is 1 it is relative: the chip volume is multiplied by `(value & 0x7FFF) / 0x0100`.    |

The chip ID order is the order of the chips in the header (libvgm's index for
the AY8910 is 0x12, whose clock is at 0x74).

## GD3 tag

Found at the GD3 offset (header 0x14). All values little-endian.

| Offset | Size | Field                                                        |
| -----: | ---: | ------------------------------------------------------------ |
|      0 |    4 | `Gd3` plus a space (`0x20`)                                  |
|      4 |    4 | Version (`0x00 0x01 0x00 0x00`, i.e. 0x00000100)             |
|      8 |    4 | Length of the following data in bytes                        |
|     12 |      | Eleven strings, each 16-bit characters ending in `0x00 0x00` |

String order:

1. Track name (English)
2. Track name (Japanese)
3. Game name (English)
4. Game name (Japanese)
5. System name (English)
6. System name (Japanese)
7. Original track author (English)
8. Original track author (Japanese)
9. Release date: `yyyy/mm/dd`, or `yyyy/mm` or `yyyy` if not known
10. Name of the person who converted it to VGM
11. Notes

"Two bytes are used to store every character, even English characters"; the
example shows 16-bit little-endian units. New lines appear only in the notes
field, as `0x00 0x0A`. An unknown field is an empty string (two zero bytes).

## Differences from the 1.71 beta text

Points where the official page (revision 6200) differs from `vgmspec171.txt`:

- AY8910 typical clock: 1789772 (beta: 1789773).
- AY8910 chip type 0x04 AY8914 added.
- AY8910 flags: bit 4 reads "YMxxxx pin 26 (clock divider) low", and bits 5-7
  are reserved. The beta described bit 4 as "YM2149 Pin 26 (additional /2
  clock divider)", reserved bits 5-6, and bit 7 as ZX-Spectrum-like pan
  (left-centre-right). Bit 7 is no longer defined.
- Command `0x31` bit layout: the beta gave bits 0-1 channel A, 2-3 channel B,
  4-5 channel C with 2-bit values (off, left, right, centre), bit 6 chip
  type, bit 7 chip number. The official page gives `i y r3 l3 r2 l2 r1 l1`.
  The two layouts cannot both be right; the official page is followed.
- Reserved command range 0x30-0x3F (one operand), not 0x32-0x3E.
- Command `0x40` is Mikey, and the reserved two-operand range is 0x41-0x4E.
- Header offset 0xE4 is the Mikey clock (1.72 beta).
- The extra header size includes the size field itself.

## What files contain

- Files of version 1.51 whose data starts at offset 0x80 occur, so the header
  fields from 0x80 on, including the extra header offset at 0xBC, lie inside
  the data and count as zero.
- The AY8910 clock is the one the file was recorded with, and it differs
  between platforms: 1789773 Hz (also 1789772) for the ZX Spectrum and the
  MSX, 1000000 Hz for the Amstrad CPC, and 2005311 Hz for the YM2149 of the
  Atari ST. A ZX Spectrum file does not give half the Z80 clock (1773450 Hz).
- Files of systems without an AY8910, such as the Atari System 1 or the NES,
  have an AY8910 clock of 0.
- The tags have English and Japanese text (title, game, system, author,
  release date, converter).
- The length that the waits add up to equals the length that the packages
  state for the tune, and the loop points are found by their offsets.

## Unknown or not specified

- The meaning of the AY8910 output flag bits 0-3 (deferred by the spec to
  MAME's `ay8910.h`, not read) and the effect of bit 4 beyond its name (no
  divider code was found in the parts of libvgm that were read).
- The cross-check in libvgm and `VGMFile.h` was made against the 1.71 layout;
  the 1.72 additions were not compared with code.
- This page was compared with the official page only where it concerns the
  AY8910 and the header; the other chips' sections of the official page were
  not compared line by line.

## References

- *VGM Specification*, vgmrips wiki, revision 6200, last edited 28 August 2026,
  <https://vgmrips.net/wiki/VGM_Specification>. CC BY-NC-SA 3.0. Local copy:
  [`documentation/external/vgmrips.net - VGM Specification.html`](../../external/vgmrips.net%20-%20VGM%20Specification.html).
- *VGM Spec v1.71 beta*, `VGMPlay/vgmspec171.txt` in
  <https://github.com/vgmrips/vgmplay> (served as vgmplay-legacy), and a copy at
  <https://modland.scenesat.com/pub/documents/format_documentation/Video%20Game%20Music%20v1.0-1.71%20(.vgm).txt>.
  No licence statement; not mirrored. Superseded by the page above where they
  differ.
- `VGMPlay/VGMFile.h` (vgmplay) and `player/vgmplayer.hpp`,
  `vgmplayer_cmdhandler.cpp`, `vgmplayer.cpp`, `utils/FileLoader.c` in
  <https://github.com/ValleyBell/libvgm>: header struct names, the extra
  header reader, the AY command handler, `.vgz` detection. None carries a
  licence header; no LICENSE file was read.
- *GD3 v1.00 tag spec*, <https://www.smspower.org/uploads/Music/gd3spec100.txt>.
  No author, date or licence.

## Emulator Notes

Implemented for playback by Telly Tunes in `src/tunes/formats/vgm.cr`
(specs: `spec/tunes/vgm_spec.cr`). The specs build files byte by byte from this
page.

| Item                | What the player does                                                                                                                                                                 |
| ------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| Chips               | Plays the AY8910 only (command `0xA0`). A file whose AY8910 clock is 0, or older than 1.51, is refused with "no AY8910". Other chips' commands are skipped by the sizes above.       |
| Dual chip           | Bit 30 of the clock gives two chips; bit 7 of the register byte selects the chip. Writes for a second chip in a one-chip file are dropped.                                           |
| Second chip clock   | Taken from the first. The extra header may give another clock, which is refused, because one clock is played.                                                                        |
| Registers above 13  | Not written (the I/O ports).                                                                                                                                                         |
| Time                | Samples of 44100 Hz counted from the waits, converted to chip clocks with rounding to the nearest. Length = the waits up to the end command or the end of the data.                  |
| Header fields       | The total sample count, the loop sample count and the recording rate are not used for playback; the rate is shown. The loop point is found by its offset while reading the commands. |
| Unknown commands    | Reading stops there, what was read is played, and the info list says "Stopped early" with the command and its offset.                                                                |
| Cut short           | A command that runs past the end of the data ends the reading without an error.                                                                                                      |
| Data block          | Skipped by its size field.                                                                                                                                                           |
| GD3 tag             | English and Japanese text shown together when they differ. A damaged tag is left out.                                                                                                |
| `.vgz`              | Detected by the gzip bytes, not the extension. More than 64 MiB unpacked is refused as damaged.                                                                                      |
| AY flags, chip type | Shown only. The emulator's AY chip does not model the flag bits or the chip variants.                                                                                                |
