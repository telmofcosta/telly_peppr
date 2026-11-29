# `.sqt`

A compiled module of SQ-Tracker, a music editor for the AY-3-8910/8912 on the
ZX Spectrum 128 written by George K. (Jiří Koudelka) and published by Proxima
in 1993. The tool set is SQ-Editor (which saves editable song data), SQ-Compiler
(which turns that data into a module with its player) and SQ-Linker. A `.sqt`
file is the compiled module without the player. Like `.pt3` it is not a log of
register values: it holds positions, patterns, samples and ornaments, and a
player has to run them once per interrupt (frame) to produce the register
writes. Three channels, one chip.

**Status of this page: confirmed from one reference implementation and
cross-checked against a second, with the differences listed.** There is no
official text of the compiled layout. The behaviour below is what Sergey
Bulba's SQT player does in Ay_Emul (source of version 3.0, `Players.pas`:
`SQT_Get_Registers` with its inner `PatternInterpreter` and `GetRegisters`,
`GetTimeSQT`, `FoundSQT`, `LoadTrackerModule`, `PrepareItem`; and `AY.pas`:
`SetEnvelopeRegister`, `SetMixerRegister`, `SetAmplA`). The second source is
ZXTune by Vitamin/CAIG (LGPL v3), commit
`736bf6006bb86993b3b256ac7fd47a572f8def19`: the reader
`src/formats/chiptune/aym/sqtracker_compiled.cpp` and the player
`src/module/players/aym/sqtracker.cpp`. The SQ-Tracker manual (Czech, 1993,
no redistribution notice, so not mirrored here) gives the editor's limits.
Nothing here is written from memory. Where the sources differ the difference
is stated in [Differences between the sources](#differences-between-the-sources).

## Header

All 16-bit values are little-endian. There is no identifying text, title or
author.

| Offset | Size | Field          | Meaning                                                                 |
| ------ | ---: | -------------- | ----------------------------------------------------------------------- |
| 0x00   |    2 | size           | Size of the module in bytes (not read by either player)                 |
| 0x02   |    2 | sample table   | Address of the sample table                                             |
| 0x04   |    2 | ornament table | Address of the ornament table                                           |
| 0x06   |    2 | pattern table  | Address of the pattern table                                            |
| 0x08   |    2 | position list  | Address of the first position                                           |
| 0x0A   |    2 | loop position  | Address of the position playing restarts from after the end of the list |

## Addresses and relocation

The five pointers of the header and every entry of the three tables are
**Spectrum addresses** of the place the module was compiled for, not offsets
in the file. The sample table always starts at file offset 0x0A, so the load
address is `sample table - 10`.

Ay_Emul moves the module to address 0 before playing: it subtracts the load
address from every 16-bit word from offset 0x02 up to the end of the pattern
table (the last entry used, see below), and rejects the module if one of
those words is below the load address. ZXTune subtracts the load address at
each use instead. The result is the same.

## Tables and layout

Each table is a list of 16-bit addresses. Entry `n` of a table is at
`table + n * 2`; numbers start at 1, so the entry at `table + 0` belongs to
something else:

- Entry 0 of the sample table is the loop position word at offset 0x0A.
- Entry 0 of the ornament table is the last entry of the sample table.
- Entry 0 of the pattern table is the last entry of the ornament table.

The number of samples is `(ornament table - sample table) / 2`, the number of
ornaments `(pattern table - ornament table) / 2` (it may be 0) and the number
of patterns is the highest pattern number in the position list. The parts of
a module compiled by SQ-Compiler follow each other without gaps:

| Part           | Size                      |
| -------------- | ------------------------- |
| header         | 10 bytes                  |
| sample table   | 2 bytes per sample        |
| ornament table | 2 bytes per ornament      |
| pattern table  | 2 bytes per pattern       |
| samples        | 0x62 (98) bytes each      |
| ornaments      | 0x22 (34) bytes each      |
| patterns       | the pattern data          |
| position list  | 7 bytes per position, a 0 |

The manual gives the limits of the editor: 26 samples, 26 ornaments, 99
patterns of different lengths and 120 positions.

## Position list

Each position is 7 bytes, for channels C, B and A in that order:

| Offset | Meaning                                                       |
| ------ | ------------------------------------------------------------- |
| 0      | channel C: pattern number (bits 0-6) and command flag (bit 7) |
| 1      | channel C: volume (bits 0-3) and transposition (bits 4-7)     |
| 2      | channel B: pattern number and command flag                    |
| 3      | channel B: volume and transposition                           |
| 4      | channel A: pattern number and command flag                    |
| 5      | channel A: volume and transposition                           |
| 6      | delay: interrupts per pattern line                            |

- **Command flag.** Commands 1-6 (volume and delay, below) of that channel's
  pattern take effect only when bit 7 is set. The manual says the same
  ("A-F can be switched off, G-O always work").
- **Volume.** Subtracted from the sample's amplitude.
- **Transposition.** A value `t` below 9 adds `t` to every note; 9 and above
  subtract `t - 8` (9 is -1, 15 is -7).
- **End.** A 0 byte where channel C's pattern byte would be ends the list.
  Playing goes on from the loop position address.

## Patterns

A pattern table entry is the address of a pattern: one byte with its number
of lines, then the lines of one channel. The line count of a position is the
first byte of **channel C's** pattern. Channels B and A skip the first byte of
their patterns and read as many lines as channel C has.

Each line starts with one byte:

| Byte          | Bytes after it | Meaning                                                                         |
| ------------- | -------------- | ------------------------------------------------------------------------------- |
| `0x00`-`0x5F` | 1, 2 or 3      | note 0-95, then a note byte (below)                                             |
| `0x60`-`0x6E` | 1              | command `byte - 0x60` with its parameter                                        |
| `0x6F`        | 0              | rest: the channel is off                                                        |
| `0x70`-`0x7F` | 1              | rest, then command `byte - 0x6F` with its parameter                             |
| `0x80`-`0x8F` | 0              | the last note goes up by `byte & 15`, and the last note line is played again    |
| `0x90`-`0x9F` | 0              | the last note goes down by `byte & 15`, and the last note line is played again  |
| `0xA0`-`0xAF` | 0              | this line and the next `byte & 15` lines of this channel are empty              |
| `0xB0`-`0xBF` | 0              | as `0xA0`-`0xAF`, and the last note line is played again on each of those lines |
| `0xC0`-`0xFF` | 0              | sample `byte & 31` starts, with no note change                                  |

**Note byte.** The byte after a note is either:

- `0x00`-`0x7F`: a command (its number is the byte) with its parameter in the
  next byte;
- `0x80`-`0xFF`: bits 1-5 are a sample number (0 means no new sample). If bit
  6 is set, one more byte follows: its high nibble, with bit 0 of the first
  byte as bit 4, is an ornament number (0 means no new ornament), and its low
  nibble is a command number (0 means none) whose parameter is the byte after.
  The sample is started first, then the ornament, then the command. `0x80`
  alone plays the note with the running sample and ornament.

**The last note line** (what `0x80`-`0xBF` play again) is the address of the
last note byte or the last `0xC0`-`0xFF` sample byte of the channel. Playing a
note line again does not set the note: it starts its sample, ornament and
command again. Playing a `0xC0`-`0xFF` byte again starts the sample again.

## Commands

A command number `n` with parameter `p`:

| `n`            | Meaning                                                                                      |
| -------------- | -------------------------------------------------------------------------------------------- |
| 1              | channel volume = `p & 15` (only with the command flag)                                       |
| 2              | channel volume = `(volume + p) & 15` (only with the command flag)                            |
| 3              | volume of all three channels = `p`, all 8 bits (only with the command flag)                  |
| 4              | volume of each channel = `(volume + p) & 15` (only with the command flag)                    |
| 5              | delay = `p & 31`, where 0 means 32 (only with the command flag)                              |
| 6              | delay = `(delay + p) & 31`, where 0 means 32 (only with the command flag)                    |
| 7              | glissando down: tone slide 0, step `-p`                                                      |
| 8              | glissando up: tone slide 0, step `+p`                                                        |
| 9-15, 0 and 16 | envelope on for the channel: shape `(n - 1) & 15` written to R13 (restarting it), `p` to R11 |

A delay command takes effect on the line that holds it. The manual calls the
commands A to O; I to O are "hardware envelopes".

## Samples

A sample is 98 bytes:

| Offset | Size | Meaning                                                                       |
| ------ | ---: | ----------------------------------------------------------------------------- |
| 0      |    1 | loop start: the line to go to after the loop's last line; 32 means no loop    |
| 1      |    1 | loop length: the number of lines played from the loop start before going back |
| 2      |   96 | 32 lines of 3 bytes                                                           |

A line is three bytes `b0`, `b1`, `b2`:

| Byte | Bits     | Meaning                                                           |
| ---- | -------- | ----------------------------------------------------------------- |
| b0   | bits 4-7 | noise period divided by 2                                         |
| b0   | bits 0-3 | amplitude 0-15                                                    |
| b1   | bit 7    | adds 1 to the noise period                                        |
| b1   | bit 6    | tone on                                                           |
| b1   | bit 5    | noise on                                                          |
| b1   | bit 4    | tone offset sign: 1 adds the offset to the period, 0 subtracts it |
| b1   | bits 0-3 | tone offset, high 4 bits                                          |
| b2   | all      | tone offset, low 8 bits                                           |

A new sample plays its 32 lines from line 0, one per interrupt. After the
32nd line it goes to the loop start and plays `loop length` lines, again and
again. With a loop start of 32 the channel is switched off (and its ornament)
after the 32nd line.

## Ornaments

An ornament is 34 bytes: a loop start, a loop length and 32 note offsets, one
per interrupt, used like a sample's lines. An ornament whose loop start is 32
loops with the loop start and length **of the channel's sample** instead.

## Playback

One call of the player is one interrupt (frame). **Unknown:** the interrupt
frequency and the chip clock the editor assumes; they are not stored.

### Start

The delay counter, the delay and the line counter are 1 and the position
pointer is the first position. Every channel field is 0: off, no sample, no
ornament, no envelope, no glissando, and the tone and noise of every channel
off in the mixer.

### Each interrupt

1. Decrement the delay counter (8 bits). When it reaches 0, reload it from the
   delay and decrement the line counter (8 bits). When the line counter
   reaches 0, read the next position:
   1. For channels C, B and A in that order: if the byte at the position
      pointer is 0, the pointer goes to the loop position. Then the channel
      gets its command flag, its pattern address (plus 1 for the line count
      byte), its volume and transposition, and its count of lines to skip is
      cleared. Channel C's pattern also gives the line counter.
   2. The delay and the delay counter are set from the position's delay byte.
2. If the delay counter was reloaded in step 1, read one line of channels C,
   B and A in that order (below).
3. Update channels C, B and A in that order (below) and set the registers.

A delay byte of 0 makes the 8-bit delay counter count 256 interrupts per line,
and a line count of 0 makes 256 lines.

### Reading a line

If the channel still has lines to skip, one is used up; if the line that
started the skip was a `0xB0`-`0xBF`, the last note line is played again.
Otherwise the channel reads a line as in [Patterns](#patterns). Starting a
sample switches the channel on, turns its tone and noise on in the mixer,
switches its ornament, envelope and glissando off and starts at line 0.
Starting an ornament starts it at line 0. A rest switches the channel off and
its tone and noise off in the mixer.

### Updating a channel

For a channel that is on, with the current sample line `b0 b1 b2`:

- **Amplitude.** `b0 & 15`. If it is not 0, the channel volume is subtracted
  (8 bits) and a result that is negative as a signed byte becomes 0. If it is
  0 and the channel has an envelope, the amplitude is 16 (envelope mode).
- **Noise.** If b1 bit 5 is set, the chip's noise period becomes
  `(b0 & 0xF0) >> 3`, plus 1 if b1 bit 7 is set. Otherwise it keeps its last
  value, so the last of C, B, A with noise on sets it.
- **Note.** The note, plus the current ornament line if the channel has an
  ornament, plus the transposition, as an 8-bit sum; above 95 it is 95.
- **Period.** `table[note]` minus or plus the tone offset (by b1 bit 4), then
  plus the glissando's current slide if it is on, as a 16-bit sum. After it is
  taken, the slide grows by the step. The period is limited to 12 bits.
- The sample and ornament go to their next line.

A channel that is off has amplitude 0.

### Registers

| Register            | Value                                                                                                                                                                                             |
| ------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| R0-R1, R2-R3, R4-R5 | period of channel A, B, C                                                                                                                                                                         |
| R6                  | the noise period above, kept between interrupts                                                                                                                                                   |
| R7                  | bit 0-2 tone off for A, B, C and bit 3-5 noise off: a bit is clear only when the channel is on and its sample line turns that sound on, and set whenever a rest has turned it off. Bits 6-7 are 0 |
| R8-R10              | amplitude of channel A, B, C                                                                                                                                                                      |
| R11                 | the parameter of the last envelope command                                                                                                                                                        |
| R12                 | never written by Ay_Emul's player; ZXTune writes 0 with every envelope command                                                                                                                    |
| R13                 | the envelope shape, written only by an envelope command; writing it restarts the envelope                                                                                                         |

## Length and loop

The music ends when channel C reads a 0 at the start of a position. Its
length is the sum, over the positions, of the lines of channel C's pattern
times the delay in effect for each line. The loop starts at the position
whose address is the loop position.

Ay_Emul works out this length without playing (`GetTimeSQT`): it walks the
lines and the delay commands the same way, but counts a delay of 0 as 0
interrupts and a line count of 0 as no lines, where the player takes 256.

## Detection

There is no identifying text. Ay_Emul's detector (`FoundSQT`) takes a file as
SQT when, with `last` = file size - 1 and `base` = sample table - 10:

1. The file has at least 18 bytes.
2. sample table ≥ 10; ornament table > sample table + 1; pattern table ≥
   ornament table; position list > pattern table; loop position ≥ position
   list.
3. `loop position - base ≤ last - 12`.
4. The first position's channel C byte is not 0.
5. Walking the positions 7 bytes at a time until a channel C byte is 0, each
   position starts more than 11 bytes before `last`.
6. Entry 1 of the sample table minus the pattern table minus 2 is twice the
   highest pattern number (`& 0x7F`) of channels C, B and A in the list: the
   samples start right after the last pattern table entry.
7. From entry 1 of the sample table on, each of the next `(ornament table -
   sample table) / 2` words is 0x62 more than the one before, and each of the
   `(pattern table - ornament table) / 2` words after those is 0x22 more than
   the one before.
8. The module can be relocated (above) and its length worked out by
   `GetTimeSQT` on the module up to 7 bytes after the 0 that ends the
   position list is more than 0.

A module whose last sample or ornament is shorter than 0x62 or 0x22 bytes
fails rule 7. ZXTune's detector differs, see below.

## TurboSound

Two modules for two chips can be stored in one file followed by a 16-byte
trailer, as for `.pt3`: `SQT!`, the size of the first module (2 bytes), `SQT!`,
the size of the second module, then `02TS`. The two sizes add up to the size
of the file without the trailer. Each module is a complete SQT module played
on its own chip. Neither the SQ-Tracker manual nor the two sources describe
anything SQT-specific for TurboSound.

## Differences between the sources

Read side by side, ZXTune's player and Ay_Emul's follow the same rules except
in the cases below; for modules that avoid them they give the same register
values, interrupt by interrupt. They differ in these cases:

| Case                                              | Ay_Emul                                                                  | ZXTune                                                                                                           |
| ------------------------------------------------- | ------------------------------------------------------------------------ | ---------------------------------------------------------------------------------------------------------------- |
| End of the position list                          | a 0 byte at channel C; a 0 at B or A sends only that channel to the loop | pattern number 0 (`& 0x7F`) at any of C, B, A                                                                    |
| Delay byte 0 of a position                        | 256 interrupts per line (length count: 0)                                | 32                                                                                                               |
| Line count 0                                      | 256 lines (length count: no lines)                                       | rejected; a line count must be 11-64                                                                             |
| Note + ornament + transposition below 0           | wraps to above 95, so note 95                                            | note 0                                                                                                           |
| Amplitude when the volume is above 15 (command 3) | 8-bit subtraction, can wrap to a positive value                          | limited to 0-15                                                                                                  |
| Loop start + loop length above 32                 | reads the lines after the sample or ornament                             | limited to 32                                                                                                    |
| R12                                               | never written                                                            | written as 0 with each envelope command                                                                          |
| `0x80`-`0x9F` before any note in the pattern      | plays the last note line of the channel, wherever it was                 | rejected                                                                                                         |
| Sample, ornament and pattern numbers              | up to 31, 31 and 127                                                     | 1-26, 1-26 and 1-99; 0 or more is rejected                                                                       |
| Detection                                         | rules above                                                              | a byte signature of the first 16 bytes, at least 256 bytes, no 0x62/0x22 spacing rule, at most 0x3600 bytes read |
| Length                                            | `GetTimeSQT` as above                                                    | plays the order list; a delay of 0 is 32                                                                         |
| Loop position not at the start of a position      | loop at 0                                                                | loop at position 0                                                                                               |

The manual says a volume that goes past 15 or below 0 gives silence; this
matches neither player exactly for command 3. It also says that a note with no
sample byte (`0x80`) cancels commands G-O of the previous note; neither player
does that.

## Not known

- The interrupt frequency and chip clock the editor assumed.
- What the size word at offset 0 is used for; neither player reads it.
- What the reference reader finds when a module reads past its own end: it
  works on a 64 KiB memory image filled with zeros beyond the module.
- Which of the two players matches the Z80 player SQ-Compiler attaches in the
  cases of the table above; that player's code was not available.
- For a TurboSound pair whose modules do not end at the same interrupt, which
  one decides the end.

## Appendix: note table

The 96 periods of notes 0-95, the same in both sources:

```text
0D5D 0C9C 0BE7 0B3C 0A9B 0A02 0973 08EB 086B 07F2 0780 0714
06AE 064E 05F4 059E 054F 0501 04B9 0475 0435 03F9 03C0 038A
0357 0327 02FA 02CF 02A7 0281 025D 023B 021B 01FC 01E0 01C5
01AC 0194 017D 0168 0153 0140 012E 011D 010D 00FE 00F0 00E2
00D6 00CA 00BE 00B4 00AA 00A0 0097 008F 0087 007F 0078 0071
006B 0065 005F 005A 0055 0050 004C 0047 0043 0040 003C 0039
0035 0032 0030 002D 002A 0028 0026 0024 0022 0020 001E 001C
001B 0019 0018 0016 0015 0014 0013 0012 0011 0010 000F 000E
```

## References

- Sergey Bulba, Ay_Emul 3.0, `Players.pas` and `AY.pas`.
- Vitamin/CAIG, ZXTune,
  <https://github.com/vitamin-caig/zxtune/blob/736bf6006bb86993b3b256ac7fd47a572f8def19/src/formats/chiptune/aym/sqtracker_compiled.cpp>
  and
  <https://github.com/vitamin-caig/zxtune/blob/736bf6006bb86993b3b256ac7fd47a572f8def19/src/module/players/aym/sqtracker.cpp>.
- George K., *SQ-Tracker* manual (Czech), Proxima, 1993,
  <https://spectrumcomputing.co.uk/entry/21753>.

## Emulator Notes

- A file with an `02TS` trailer whose two types are not both `SQT!` is not
  taken as SQT. For a TurboSound pair the music ends when either chip ends,
  and the loop is the first module's.
- The length is the player's (256 for a delay or line count of 0), not
  `GetTimeSQT`'s; the detector still uses `GetTimeSQT` for rule 8.
- A module that reads outside its file is rejected instead of reading zeros.
- When the loop position is not the start of a position, the song is given
  no loop point (Ay_Emul's length count gives 0).
- 50 Hz and 1 773 400 Hz are assumed and shown as assumed.
