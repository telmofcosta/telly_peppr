# `.asc`

A compiled module of ASC Sound Master (also called Advanced Sound Master, ASM), the music editor by
Andrey Sendetsky (ASC) for the AY-3-8910/8912 on the ZX Spectrum. Like `.pt3` it is not a log of
register values: it holds patterns, samples and ornaments, and a player has to run them once per
interrupt (frame) to produce the register writes. Three channels, one chip.

There are two versions of the layout:

- **Version 1** (ASC Sound Master 1.xx and 2.x): the layout below. Extension `.asc`.
- **Version 0** (ASC Sound Master 0.xx, the sources name 0.12): the same layout without the loop
  position byte at offset 1. Extension `.as0` in newer collections; older tools convert it to
  version 1 (see Version 0) and store it as `.asc`.

**Status of this page: confirmed from one reference implementation and cross-checked with a second
one, with the differences and gaps listed.** There is no official specification text. The
behaviour below is what Sergey Bulba's player in Ay_Emul does (source of version 3.0,
`Players.pas`: `ASC_Get_Registers` with its inner `PatternInterpreter` and `GetRegisters`,
`GetTimeASC`, `FoundASC1`, `FoundASC0`, `LoadTrackerModule`, `PrepareItem`, `InsertTitleASC`; and
`AY.pas`: `SetEnvelopeRegister`, `SetMixerRegister`, `SetAmplA`), together with the format pages of
Ay_Emul's own help (`ASC` and `AS0`). The second implementation is ZXTune by Vitamin
(`src/formats/chiptune/aym/ascsoundmaster.cpp` and `src/module/players/aym/ascsoundmaster.cpp`).
Where they differ the difference is stated under Differences between the sources. Nothing here is
written from memory.

## Header (version 1)

All 16-bit values are little-endian. The module is addressed by offsets from the start of the file.

| Offset | Size | Field           | Meaning                                                           |
| ------ | ---: | --------------- | ----------------------------------------------------------------- |
| 0x00   |    1 | delay           | Interrupts per pattern line at the start (the "speed")            |
| 0x01   |    1 | loop position   | Index in the position list where playing restarts after the end   |
| 0x02   |    2 | pattern table   | Offset of the pattern table from the start of the module          |
| 0x04   |    2 | sample table    | Offset of the sample table from the start of the module           |
| 0x06   |    2 | ornament table  | Offset of the ornament table from the start of the module         |
| 0x08   |    1 | positions       | Number of entries of the position list                            |
| 0x09   |    n | position list   | One pattern number per position, in playing order (no terminator) |
| 0x09+n |   63 | text (optional) | `ASM COMPILATION OF <title> BY <author>`, see Title and author    |

Every structure stores its inner offsets from its own start, not from the start of the module, so
the structures can be moved without changing them:

- **Pattern table**: 6 bytes per pattern, the offsets of the data of channel A, B and C, each
  counted from the start of the pattern table. The pattern of a position is at
  `pattern table + 6 * pattern number`.
- **Sample table**: 32 offsets (64 bytes) of samples 0 to 31, counted from the start of the sample
  table. The samples follow.
- **Ornament table**: 32 offsets (64 bytes) of ornaments 0 to 31, counted from the start of the
  ornament table. The ornaments follow.

The usual order in the file is header, position list, optional text, pattern table, pattern data,
sample table, samples, ornament table, ornaments. Ay_Emul's help describes the editor's limits:
tempo (delay) at least 3, and pattern line counts up to 64 (ZXTune: "according to manual").

## Version 0

A version 0 module has no loop position byte: the pointers are at offsets 0x01, 0x03 and 0x05,
the position count at 0x07 and the position list from 0x08. Playing always loops to position 0.
Everything else (patterns, samples, ornaments) is the same as version 1. To turn it into version 1,
Ay_Emul moves the bytes from offset 1 one byte up, writes a loop position of 0 at offset 1 and adds
1 to each of the three pointers.

## Title and author

The editor puts the title and author in the player code, not in the module, as a 63-byte text:
`ASM COMPILATION OF` and a space (19 bytes), the title (20 bytes), a space, `BY` and a space (4 bytes),
the author (20 bytes).
The way to keep it, proposed by Ilya Kudryavtsev (author of the Pusher player) and used by Ay_Emul,
is to insert this text right after the position list: the bytes after the list move 63 bytes up and the three pointers grow by 63. Such a
module has `pattern table - positions = 72` (version 1) or `71` (version 0). Ay_Emul then reads the
title from `pattern table - 44` and the author from `pattern table - 20`, 20 bytes each, without
checking the text. **Unknown:** the padding byte and the character set (spaces are seen).

## Detection

There is no identifier text. Ay_Emul's finder accepts a version 1 module when (version 0 with its
own offsets):

1. The data has at least 9 bytes (version 0: 8).
2. `pattern table - positions` is 9 or 72 (version 0: 8 or 71).
3. The pattern, sample and ornament table offsets are not past the end of the data.
4. The first offset of the sample table and of the ornament table are both 0x40 (sample 0 and
   ornament 0 follow their table).
5. The first offset of the pattern table is `(highest pattern number in the position list + 1) * 6`
   (the pattern data follows the table).
6. Ornament 31 ends inside the data: from its start, the first byte of each 2-byte line is read
   until one has bit 6 (`0x40`) set, and that byte must be before the end of the data (and below
   65535). The module ends 2 bytes after it.
7. With its integrity check on (the default), the length calculation (below) must give more than 0
   interrupts and must not fail.

The version 1 rules are tried before the version 0 rules. A file opened by its extension (`.asc`,
`.as0`) is played without these checks; modules cut short at their end (missing the last unused
ornaments) are only playable that way.

ZXTune checks: delay 3 to 0x32, loop position 0 to 0x63, positions 1 to 0x64, every position below
32, pattern table offset 0x09 to 0xAB (version 0) or 0x0A to 0xAC (version 1) with a high byte of 0,
a limit on the high byte of the sample table offset (0x21 or 0x35) and of the ornament table offset
(0x22 or 0x37), the first position below 32, the sample and ornament tables in this order after the pattern table, the first sample offset 0x40,
the first ornament offset at least 0x40, at least 255 (version 0) or 256 (version 1) bytes.

## Pattern commands

A channel's data is a stream of bytes, ending with `0xFF`. A line is zero or more command bytes,
ending with a note, `0x56`-`0x5D`, `0x5E` or `0x5F`. Bytes not listed are skipped without effect.

| Byte          | Bytes after it | Meaning                                                                                                                                           |
| ------------- | -------------- | ------------------------------------------------------------------------------------------------------------------------------------------------- |
| `0x00`-`0x55` | 0 or 1         | note; starts the sample and ornament (unless forbidden); with the envelope on, a byte follows: the low byte of the envelope period. Ends the line |
| `0x56`-`0x5D` | 0              | ends the line, nothing changes                                                                                                                    |
| `0x5E`        | 0              | break the sample loop: play to the end of the loop, then the part after it. Ends the line                                                         |
| `0x5F`        | 0              | sound off. Ends the line                                                                                                                          |
| `0x60`-`0x9F` | 0              | from now on, `byte - 0x60` lines (0-63) are skipped after each line of this channel (0 at start)                                                  |
| `0xA0`-`0xBF` | 0              | sample `byte - 0xA0` (0-31), used by the next note                                                                                                |
| `0xC0`-`0xDF` | 0              | ornament `byte - 0xC0` (0-31), used by the next note                                                                                              |
| `0xE0`        | 0              | channel volume 15, envelope on                                                                                                                    |
| `0xE1`-`0xEF` | 0              | channel volume `byte - 0xE0` (1-15), envelope off                                                                                                 |
| `0xF0`        | 1              | noise base of this channel                                                                                                                        |
| `0xF1`        | 0              | the note of this line does not restart the sample                                                                                                 |
| `0xF2`        | 0              | the note of this line does not restart the ornament                                                                                               |
| `0xF3`        | 0              | both `0xF1` and `0xF2`                                                                                                                            |
| `0xF4`        | 1              | new delay (interrupts per line), for the whole module                                                                                             |
| `0xF5`        | 1              | tone slide: the slide changes by `-(signed byte) * 16` every interrupt                                                                            |
| `0xF6`        | 1              | tone slide: the slide changes by `(signed byte) * 16` every interrupt                                                                             |
| `0xF7`        | 1              | portamento in `(signed byte)` interrupts from the previous note, counting the running slide in; the sample is not restarted. The note must follow |
| `0xF8`        | 0              | envelope shape 8                                                                                                                                  |
| `0xF9`        | 1              | as `0xF7`, without the running slide, and the sample restarts                                                                                     |
| `0xFA`        | 0              | envelope shape 10                                                                                                                                 |
| `0xFB`        | 1              | amplitude slide, see Amplitude slide                                                                                                              |
| `0xFC`        | 0              | envelope shape 12                                                                                                                                 |
| `0xFE`        | 0              | envelope shape 14                                                                                                                                 |

`0xFD` and `0xFF` inside a line (channels B and C) have no case in the reference player and are
skipped. A pattern ends when channel A's stream has `0xFF` where a new line would start; channels B
and C are not checked for it.

## Samples

A sample has no length or loop bytes: it is a run of 3-byte lines with flags in them.

| Byte | Bits           | Meaning                                                                                          |
| ---- | -------------- | ------------------------------------------------------------------------------------------------ |
| 0    | bit 7 (`0x80`) | this line is the loop start                                                                      |
| 0    | bit 6 (`0x40`) | this line is the last line of the loop                                                           |
| 0    | bit 5 (`0x20`) | this line is the last line of the sample                                                         |
| 0    | bits 4-0       | signed (-16 to 15): added to the envelope period low byte on an envelope line, else to the noise |
| 1    | 8 bits         | signed: added to the tone deviation (accumulated)                                                |
| 2    | bits 7-4       | amplitude 0-15                                                                                   |
| 2    | bit 3          | 1 = noise off for this channel                                                                   |
| 2    | bits 2-1       | 1: envelope allowed on this line; 2: amplitude change -1; 3: amplitude change +1; 0: none        |
| 2    | bit 0          | 1 = tone off for this channel                                                                    |

The help: "If the last tick of the loop body is not marked in the sample, then the sample is
considered not looped, it will play to the last tick and will mute." The amplitude change is kept
in -15 to +15.

## Ornaments

An ornament is a run of 2-byte lines:

| Byte | Bits           | Meaning                                                     |
| ---- | -------------- | ----------------------------------------------------------- |
| 0    | bit 7 (`0x80`) | this line is the loop start                                 |
| 0    | bit 6 (`0x40`) | this line is the last line; the ornament goes to its loop   |
| 0    | bits 4-0       | signed (-16 to 15): added to the noise (accumulated)        |
| 1    | 8 bits         | signed: added to the note offset in semitones (accumulated) |

## Playback

One call of the player is one interrupt. **Unknown:** the interrupt frequency and the chip clock
the editor assumes; Ay_Emul takes them from its own settings.

### Start

- The delay is the header delay, the delay counter 1, the position 0.
- Channels A, B and C start at the data of the pattern of position 0.
- Every other value of every channel is 0: volume 0, sound off, envelope off, no skip, sample and
  ornament start at offset 0 of the module (no sample or ornament chosen yet), all slides 0.
- The envelope period low byte (R11) is whatever the chip holds; the player never writes R12.

### Each interrupt

1. Decrement the delay counter (8 bits). At 0:
   1. Channel A: decrement its skip counter (signed 8 bits). Below 0: if the byte at A's address is
      `0xFF`, go to the next position (back to the loop position after the last one), set A, B and
      C to the new pattern's data, and set the noise base of all three channels to 0. Then read A's
      next line.
   2. Channels B and C: decrement the skip counter, below 0 read the next line.
   3. The delay counter is set to the delay.
2. Run the channel update below for A, B and C in that order, collecting the mixer bits.
3. Set the registers (next section).

Reading a line first stops the channel's tone slide and amplitude slide (their counters become 0),
then runs the commands. After the line the skip counter is the number set by the last
`0x60`-`0x9F` command of the channel.

When a note is read: the note is stored, the channel's noise becomes its noise base, the slide is
cleared unless a `0xF7`/`0xF9` command of this line set a positive counter; unless `0xF1`/`0xF3`
(or `0xF7`) forbids it, the amplitude change and tone deviation become 0, the sample restarts, the
sound is on and the sample loop is not broken; unless `0xF2`/`0xF3` forbids it, the ornament restarts
and the note offset becomes 0; with the envelope on, the next byte is written to R11.

**Portamento (`0xF7`, `0xF9`).** With `t` the signed parameter and `n` the note after it: if `n` is
a note (0x00-0x55), `d = table[current note] - table[n]` (`0xF7` adds `slide / 16`, truncated);
otherwise `d = slide / 16`. Then `d = d * 16` (16-bit), the step is `-(d / t)` and the slide becomes
`d - (d mod t)` (both truncated toward 0), and the slide counter is `t`. A parameter of 0 is a
division by zero in the reference.

### Channel update

A channel whose sound is off or whose sample is finished has amplitude 0, adds no mixer bits, and
keeps its tone. Otherwise, with `b0`, `b1`, `b2` the sample line:

1. **Amplitude slide** (if its counter is not 0): see Amplitude slide.
2. If `b0` bit 7: this line is the sample loop start. If `b0 & 0x60 = 0x20`: the sample is finished
   after this line.
3. Tone deviation += signed `b1` (16 bits).
4. `(b2 & 9) << 3` is ORed into the mixer collector (tone off to bit 3, noise off to bit 6).
5. `b2` bits 2-1: 1 allows the envelope; 2 lowers the amplitude change by 1 (not below -15); 3 raises
   it (not above 15).
6. Amplitude = amplitude change + `b2 >> 4`, limited to 0-15, then `(amplitude * (volume + 1)) >> 4`.
7. If the envelope is allowed on this line and the noise is off: R11 += signed bits 4-0 of `b0`
   (8 bits). Otherwise the channel's noise += signed bits 4-0 of `b0`.
8. Next sample line (+3). If `b0` bit 6: back to the loop start, unless the loop is broken
   (`0x5E`); a broken loop with `b0` bit 5 set finishes the sample.
9. Ornament line `o0`, `o1`: bit 7 of `o0` marks the loop start; note offset += `o1`; noise +=
   signed bits 4-0 of `o0`; next line (+2), or back to the loop start if `o0` bit 6.
10. If the noise of this channel is on: R6 = `(((slide >> 8) & 0xFF) + noise) & 31`.
11. Note = note + note offset (signed 8 bits), limited to 0-0x55. Period =
    `(table[note] + tone deviation + slide / 16) & 0xFFF`.
12. If the slide counter is not 0: it is decremented when positive as a signed byte (`0xF5`/`0xF6`
    set 255, which runs until the next line), and the step is added to the slide (16 bits).
13. If the envelope is on for the channel and allowed on this line, bit 4 (16) is added to the
    amplitude.

After each channel the mixer collector moves right by one bit, so after the three channels it holds
the tone-off bits of A, B, C in bits 0-2 and the noise-off bits in bits 3-5.

### Amplitude slide

Command `0xFB` with parameter `p` sets a delay value `D` and the counter to `D`:

- `p` bit 5 clear: `D = (p << 3) & 0xFF`.
- `p` bit 5 set: `D = (((p << 3) xor 0xF8) + 9) & 0xFF`.

Bits 7-3 of `D` count interrupts and bit 0 gives the direction. Each interrupt with a counter that
is not 0: a counter of 16 or more loses 8; a smaller counter changes the amplitude change by -1
(bit 0 set, not below -15) or +1 (bit 0 clear, not above 15) and is reloaded with `D`. So with bit 5
clear the amplitude rises every `p & 31` interrupts (never for 0); with bit 5 set it falls every `32 - (p & 31)`
interrupts (every interrupt for `p & 31 = 0`), which reads `p` as a 6-bit signed number.

### Registers

| Register            | Value                                                                       |
| ------------------- | --------------------------------------------------------------------------- |
| R0-R1, R2-R3, R4-R5 | period of channel A, B, C                                                   |
| R6                  | written by each channel whose noise is on (step 10); the last one wins      |
| R7                  | the mixer collector                                                         |
| R8-R10              | amplitude of channel A, B, C, with bit 4 for the envelope                   |
| R11                 | set by a note with the envelope on, changed by envelope sample lines        |
| R12                 | never written                                                               |
| R13                 | written by `0xF8`, `0xFA`, `0xFC`, `0xFE`; writing it restarts the envelope |

## Length and loop

The length in interrupts is found by reading the module without playing it: for every position the
lines of the three channels are read as the player reads them (skip counters, the envelope flag
that adds a byte after a note, and the parameter sizes of `0xF0`, `0xF4`-`0xF7`, `0xF9`, `0xFB`),
until channel A reaches its `0xFF`, adding the current delay for each line. The loop point is the
count at the start of the loop position (0 if the loop position is not in the list). More than
16385 lines in all is an error. This count equals the interrupt at which the player leaves the
last position.

## Note table

86 periods, notes 0x00 to 0x55 (twelve per row):

```text
0EDC 0E07 0D3E 0C80 0BCC 0B22 0A82 09EC 095C 08D6 0858 07E0
076E 0704 069F 0640 05E6 0591 0541 04F6 04AE 046B 042C 03F0
03B7 0382 034F 0320 02F3 02C8 02A1 027B 0257 0236 0216 01F8
01DC 01C1 01A8 0190 0179 0164 0150 013D 012C 011B 010B 00FC
00EE 00E0 00D4 00C8 00BD 00B2 00A8 009F 0096 008D 0085 007E
0077 0070 006A 0064 005E 0059 0054 0050 004B 0047 0043 003F
003C 0038 0035 0032 002F 002D 002A 0028 0026 0024 0022 0020
001E 001C
```

## Differences between the sources

- **Amplitude slide with bit 5 set.** Ay_Emul's help and ZXTune say bits 0-4 are the period and
  bit 5 the direction, so the period would be `p & 31`. Ay_Emul's player code (with the comment
  "bit 0 is the sign, bits 7-3 the magnitude") falls every `32 - (p & 31)` interrupts. In modules
  seen in the wild, parameters with bit 5 set cluster near 0x3F, which fits a 6-bit signed value
  (small magnitudes) better than a 5-bit period. This page follows the player code.
- **Amplitude slide counting.** ZXTune changes the amplitude every `p` interrupts with a counter of
  its own; for bit 5 clear the result is the same as Ay_Emul's.
- **Noise from the slide.** Both add the slide to the noise: Ay_Emul adds `(slide >> 8) & 0xFF`
  (rounding down), ZXTune adds `slide / 256` (rounding toward 0). They differ by 1 for negative
  slides that are not a multiple of 256.
- **Sample end.** ZXTune reads a sample up to its finished line or 150 lines and stops the channel
  after the last line of a broken loop's release; Ay_Emul reads the lines from memory as the flags
  lead, including past a release that has no finished flag.
- **Title without `BY`.** ZXTune checks the `ASM COMPILATION OF` text and, when the four bytes
  after the title are not `BY`, takes all 44 bytes as the title. Ay_Emul splits at fixed offsets
  without checking.
- **Ornament bit 5.** ZXTune reads bit 5 of an ornament line's first byte as "finished" and stops
  reading the ornament there; Ay_Emul's player does not look at it.
- **Detection.** The two use different checks, see Detection.

## Not known

- The interrupt frequency and chip clock the editor assumed.
- The padding and character set of the title and author.
- What the player finds when a module reads past its own end (sample or ornament 0 used before one
  is chosen reads the header, a release without a finished flag reads on); the reference works on
  a 64 KiB memory image.
- Whether bytes `0xFD`, `0xFF` (in channels B and C) and `0x56`-`0x5D` had other meanings in the
  editor.
- The meaning of a loop position outside the position list.
- Which of the two readings of the `0xFB` parameter with bit 5 set the original player uses.
- What a portamento of 0 interrupts does in the original player.
- A predecessor of version 0 with a different pattern byte layout is described in Ay_Emul's help
  (three known modules); its exact behaviour is not covered here.

## References

- Sergey Bulba, Ay_Emul 3.0 source code, `Players.pas` and `AY.pas`, and the help pages
  "ASC" and "AS0" (`HELP/html/ay_en_fmt_asc.htm`, `ay_en_fmt_as0.htm`). Home page
  <http://ay.strangled.net/>; source mirror <https://github.com/rio-rattenrudel/Ay_Emul> (commit
  `3d79f4fd06a17e8c765d27974d831216a37df8de`). The source says "You can use this source code
  freely, only do references to author (Sergey Bulba)"; it does not state that the help may be
  redistributed, so no copy is kept here.
- Vitamin (vitamin.caig), ZXTune, `src/formats/chiptune/aym/ascsoundmaster.cpp` and
  `src/module/players/aym/ascsoundmaster.cpp`, <https://github.com/vitamin-caig/zxtune> (commit
  `c94a1d16da4386457a3a6a39a7c3e021669b1c1e`, retrieved 2026-11-26).

## Emulator Notes

- Code: `src/tunes/formats/asc.cr`; tests: `spec/tunes/asc_spec.cr`.
- Detection follows the Ay_Emul finder rules above, including the integrity check (the length count
  must give more than 0 interrupts). `parse` also takes the version (1 or 0) to skip detection.
  `Tunes::Loader` uses it when no format's detection matches: a name ending in `.asc` is read as
  version 1 and one ending in `.as0` as version 0, as Ay_Emul does for a file of that type.
- The song ends at the interrupt where channel A leaves the last position; the loop point is the
  interrupt at which the loop position starts. Reads outside the file are errors.
- The chip clock (1 773 400 Hz) and the 50 Hz interrupt are assumed and shown as assumed.
- A portamento of 0 interrupts is an error.
- TurboSound files (two modules with a `02TS` trailer, type `ASC!`) are not supported.
