# `.pt3`

A module of the Pro Tracker 3 / Vortex Tracker II music editors for the
AY-3-8910/8912 (and YM2149) on the ZX Spectrum. Unlike `.psg`, `.vtx` or `.ym`
it is not a log of register values: it holds patterns, samples and ornaments,
and a player has to run them once per interrupt (frame) to produce the
register writes. Three channels, one chip. A version 7 module may also drive
a second chip (TurboSound), see below.

**Status of this page: confirmed from one reference implementation, with the
gaps listed at the end.** There is no official specification text. The
behaviour below is what Sergey Bulba's PT3 player does in Ay_Emul (source of
version 3.0, `Players.pas`: `PT3_Get_Registers` with its inner
`PatternInterpreter` and `ChangeRegisters`, `GetTimePT3`, `FoundPT3`,
`LoadTrackerModule`, `PrepareItem`; and `AY.pas`: `SetEnvelopeRegister`,
`SetMixerRegister`, `SetAmplA`). An informal forum post by an anonymous
author, who marks parts of it with "(?)", agrees with the header offsets and
the pattern command ranges and was used only as a cross-check. Where the two
differ the difference is stated. Nothing here is written from memory.

## Header

All 16-bit values are little-endian. The module is addressed by offsets from
the start of the file.

| Offset | Size | Field           | Meaning                                                                         |
| ------ | ---: | --------------- | ------------------------------------------------------------------------------- |
| 0x00   |   13 | identifier      | ASCII `ProTracker 3.`, or the start of the Vortex Tracker II header, see below  |
| 0x0D   |    1 | version         | ASCII digit after `ProTracker 3.`, see Version                                  |
| 0x0E   |   16 | text            | ASCII ` compilation of ` (not read by the player; the forum post gives it)      |
| 0x1E   |   32 | title           | Name of the module                                                              |
| 0x3E   |    4 | text            | ASCII ` by ` (not read by the player)                                           |
| 0x42   |   32 | author          | Author of the module                                                            |
| 0x62   |    1 | TurboSound byte | Read for versions 7 and above only, see TurboSound. `0x20` (a space) means none |
| 0x63   |    1 | note table id   | Selects the note table, see Note tables                                         |
| 0x64   |    1 | delay           | Interrupts per pattern line at the start (the "speed")                          |
| 0x65   |    1 | positions       | Number of entries of the position list, not counting the `0xFF` terminator      |
| 0x66   |    1 | loop position   | Index in the position list where playing restarts after the end                 |
| 0x67   |    2 | pattern table   | Offset of the table of pattern channel addresses                                |
| 0x69   |   64 | sample table    | 32 offsets (2 bytes each) of the samples, sample 0 first                        |
| 0xA9   |   32 | ornament table  | 16 offsets (2 bytes each) of the ornaments, ornament 0 first                    |
| 0xC9   |    n | position list   | One byte per position, ending with `0xFF`                                       |

- Offsets 0x00 to 0x62 are one text area of 99 bytes in Ay_Emul's structure
  (`PT3_MusicName`); the title and author are read at 0x1E and 0x42, 32 bytes
  each.
- The title and author fields are 32 bytes without a terminator. Padding is
  not described by the reader. **Unknown:** the padding byte and the
  character set.
- **Positions.** The forum post calls offset 0x65 the "number of patterns".
  Ay_Emul's detector counts the position list entries up to the `0xFF`
  terminator and stores that count in this field, and its player uses it as
  the number of positions, so this page follows it.
- All offsets in the header (pattern table, samples, ornaments, patterns) are
  offsets from the start of the module. A module cut out of a snapshot may
  have them as absolute Spectrum addresses; Ay_Emul then subtracts the
  load address, which it finds from the first sample offset (a module of a
  `.pt3` file needs no such change).

## Header text

Offsets 0x00 to 0x1D are 30 bytes of text in one of two forms. Vortex Tracker II's writer (`VTM2PT3`)
produces both:

- `ProTracker 3.6 compilation of` and a space, with the `6` replaced by `5` or `7` for modules of those versions.
- `Vortex Tracker II 1.0 module:` and a space, written only for a module of feature level 1 (below). Byte 0x0D is then the
  `r` of "Tracker", so no version digit is stored.

The title follows at 0x1E, then ` by ` at 0x3E and the author at 0x42, for both forms. Ay_Emul also lists both texts
as the identifier of a PT3 file.

## Version

Vortex Tracker II keeps a "feature level" for a module, and its source says what each value is: 0 for PT 3.5 and
older, 1 for Vortex Tracker II and PT 3.6, 2 for PT 3.7. Its loader (`PT32VTM`) decides it from the header text:

| Header text                                | Feature level |
| ------------------------------------------ | ------------- |
| `ProTracker 3.` and a digit `0` to `5`     | 0             |
| `ProTracker 3.` and a digit `7` to `9`     | 2             |
| `ProTracker 3.` and `6`, or any other byte | 1             |
| `Vortex Tracker II` (the first 17 bytes)   | 1             |
| any other text                             | 0             |

Bulba's documentation of his PT3 player says the same of the new header: "New header Vortex Tracker II modules played as
PT 3.6 modules."

So a module with the Vortex Tracker II header, or with something other than a digit after `ProTracker 3.`, is played
as version 6. That is what the sources say, not a guess. For a module with neither text (one that is only recognised
by its layout) Vortex Tracker II's loader gives level 0, while Ay_Emul's player takes 6: the sources disagree, so the
version is **unknown** there.

Ay_Emul's player works with the digit itself, 0 to 9, and these are the values that change the behaviour:

| Version     | What changes                                                                                                                  |
| ----------- | ----------------------------------------------------------------------------------------------------------------------------- |
| 3 and below | The older note tables for table ids 0, 2 and 3                                                                                |
| 4 and below | The older volume table (versions 5 and above use the other one)                                                               |
| 6 and above | Tone portamento (command `0x02`) starts from the slide that was running before                                                |
| 7 and above | Tone slide (command `0x01`) with delay 0 applies its step once (below 7 it applies none); the TurboSound byte at 0x62 is read |

The note tables change at version 3/4 and the volume table at version 4/5, as the table headings in the appendix say.

Sources for this section: the source of Vortex Tracker II (`trfuncs.pas`, `PT32VTM` and `VTM2PT3`, by S.V. Bulba, version 2.0
and later by Ivan Pirog, repository `z00m128/vortextracker25`) and "Universal PT2 and PT3 Turbo Sound player for ZX
Spectrum", release 0, by S.V. Bulba (2007). Neither carries a licence text, so neither is copied into this repository.

## Position list and patterns

- The position list starts at 0xC9. Each byte is a pattern number multiplied
  by 3. The list ends with `0xFF`, which is also the byte just before the
  pattern table (Ay_Emul's detector requires that).
- The pattern table (at the offset in 0x67) has 6 bytes per pattern: the
  offsets of the data of channel A, B and C. The position list value is the
  index in this table in units of 2 bytes, so the entry of a pattern is at
  `pattern table + value * 2`.
- Each channel's data is a stream of commands (below). A pattern ends when
  channel A's stream has a `0x00` byte where a new line would start.

## Samples

A sample table entry points to a sample:

| Offset |       Size | Meaning                                                   |
| ------ | ---------: | --------------------------------------------------------- |
| 0      |          1 | loop: index of the line to go back to after the last line |
| 1      |          1 | length: number of lines                                   |
| 2      | 4 per line | the lines, in order                                       |

A line is 4 bytes, named `b0`, `b1` and a little-endian word `tone` here:

| Byte | Bits           | Meaning                                                                                                                  |
| ---- | -------------- | ------------------------------------------------------------------------------------------------------------------------ |
| b0   | bit 7 (`0x80`) | amplitude slide on. With bit 6 set the slide counts up, otherwise down                                                   |
| b0   | bit 6 (`0x40`) | direction of the amplitude slide (1 = up)                                                                                |
| b0   | bit 5 (`0x20`) | noise lines: top bit of the 5-bit noise value. Envelope lines: sign extension of the slide value                         |
| b0   | bits 4-1       | noise lines: low 4 bits of the noise value. Envelope lines: the slide value                                              |
| b0   | bit 0          | 1 = envelope off for this line, 0 = envelope on when the channel has one                                                 |
| b1   | bit 7 (`0x80`) | 1 = envelope line (b0 slides the envelope), 0 = noise line (b0 sets the noise); also switches the noise off in the mixer |
| b1   | bit 6 (`0x40`) | accumulate the tone: keep the result as the base for the next line                                                       |
| b1   | bit 5 (`0x20`) | accumulate the noise or envelope slide value                                                                             |
| b1   | bit 4 (`0x10`) | switches the tone off in the mixer                                                                                       |
| b1   | bits 3-0       | amplitude 0-15                                                                                                           |
| tone | 16 bits        | tone slide added to the period (a negative slide is stored as 65536 minus its size)                                      |

The exact use of every bit is in Playback. The forum post marks the meaning
of bits in b0 and b1 with "(?)"; the table above is read from the player code.

## Ornaments

An ornament table entry points to an ornament: a loop byte, a length byte and
then one byte per line, a note offset added to the channel's note (an 8-bit
sum that is limited to 0-95, see Playback). The player's detector requires
ornament 0 to be exactly the three bytes `00 01 00` (loop 0, length 1,
offset 0).

## Pattern commands

Each channel's stream is read one line at a time. A line is zero or more
command bytes, ending with a note, a rest, or `0xD0`. The first byte of a line
decides its meaning:

| Byte                          | Bytes after it | Meaning                                                                                                     |
| ----------------------------- | -------------- | ----------------------------------------------------------------------------------------------------------- |
| `0xF0`-`0xFF`                 | 1              | ornament `byte - 0xF0`; the next byte is a sample number multiplied by 2; envelope off; ornament position 0 |
| `0xD1`-`0xEF`                 | 0              | sample `byte - 0xD0`                                                                                        |
| `0xD0`                        | 0              | ends the line with no note change                                                                           |
| `0xC1`-`0xCF`                 | 0              | channel volume `byte - 0xC0`                                                                                |
| `0xC0`                        | 0              | ends the line, channel off (all running slides reset)                                                       |
| `0xB2`-`0xBF`                 | 2              | envelope on with shape `byte - 0xB1` (1-14), then the envelope period as high byte, low byte                |
| `0xB1`                        | 1              | the following byte is the number of lines to skip before the next line of this channel                      |
| `0xB0`                        | 0              | envelope off; ornament position 0                                                                           |
| `0x50`-`0xAF`                 | 0              | note `byte - 0x50` (0-95), channel on, ends the line                                                        |
| `0x40`-`0x4F`                 | 0              | ornament `byte - 0x40`                                                                                      |
| `0x20`-`0x3F`                 | 0              | noise base `byte - 0x20` (one value for the whole chip)                                                     |
| `0x11`-`0x1F`                 | 3              | as `0xB2`-`0xBF` with shape `byte - 0x10`, then a sample number multiplied by 2                             |
| `0x10`                        | 1              | envelope off, then a sample number multiplied by 2                                                          |
| `0x01`-`0x05`, `0x08`, `0x09` | after the line | an effect, below                                                                                            |
| other                         | 0              | no effect; the byte is skipped                                                                              |

**Effects.** An effect byte takes its parameter bytes after the byte that ends
the line (the note, rest or `0xD0`), not directly after itself. When a line has
several effects, the last effect in the stream has its parameters first.

| Byte   | Parameters                          | Meaning                                                                                |
| ------ | ----------------------------------- | -------------------------------------------------------------------------------------- |
| `0x01` | delay (1), step (2)                 | tone slide: every `delay` interrupts the slide grows by `step` (a signed 16-bit value) |
| `0x02` | delay (1), 2 bytes unused, step (2) | tone portamento to the new note: the sign of the step is chosen from the direction     |
| `0x03` | position (1)                        | start the sample at this line                                                          |
| `0x04` | position (1)                        | start the ornament at this line                                                        |
| `0x05` | on (1), off (1)                     | the channel is on for `on` interrupts and off for `off` interrupts, repeating          |
| `0x08` | delay (1), step (2)                 | envelope slide: every `delay` interrupts the envelope period grows by `step`           |
| `0x09` | delay (1)                           | new pattern delay (interrupts per line)                                                |

The forum post describes `0x01` twice (decreasing and increasing, as the same
byte) and `0x0A` as a decreasing envelope slide. Ay_Emul's player has no
case for `0x0A`: it is one of the "other" bytes and takes no parameters. The
sizes above are the ones that player uses to skip over a line, in the module
length calculation too.

## Playback

One call of the player is one interrupt (frame). The timing of the interrupt
(its frequency) is not stored in the file. **Unknown:** the frequency and the
chip clock that the editor assumes; Ay_Emul takes them from its own settings.

### Start

- The first position is read: pattern number `position list[0]`, giving the
  stream address of channels A, B and C.
- The delay counter is 1, the delay is the header delay.
- Every channel has volume 15, off, ornament 0 and sample 1 loaded, note 0,
  skip counter 1, line length 0 and every slide at 0. The noise base, envelope base and
  envelope slide are 0.

### Each interrupt

1. Decrement the delay counter. When it reaches 0:
   1. Channel A: decrement its skip counter. At 0, if the byte at A's
      address is `0x00` the pattern is over: go to the next position (back to
      the loop position when the position count is reached), set A, B and C
      to the new pattern's addresses and clear the noise base. Then read A's
      next line.
   2. Channels B and C: decrement the skip counter, and at 0 read the next
      line.
   3. The delay counter is set to the delay.
2. Run the channel update below for A, B and C in that order, collecting the
   mixer bits, the noise and the envelope increment.
3. The chip registers are set (next section).
4. If the envelope slide delay counter is above 0, decrement it; at 0 reload
   it from the slide delay and add the slide step to the envelope slide.

After a line is read, the channel's skip counter is loaded with the line
length given by the last `0xB1` command of that channel; this value is kept
for the following lines. Its initial value is 0. **Unknown:** what a module
that reads a note before any `0xB1` command is meant to do (the editors write
a `0xB1` first; in Ay_Emul's code the counter would count down through
negative values).

### Channel update

For a channel that is on:

- **Tone.** `tone` = the sample line's word + the tone accumulator (16-bit
  sum). If b1 bit 6 is set the result is stored as the new accumulator.
- **Note.** `j` = the note + the ornament line (8-bit sum). If `j` is
  negative as a signed byte it becomes 0, above 95 it becomes 95. The
  period is `table[j]` (see Note tables).
- **Period.** `(tone + current slide + table[j])` limited to 12 bits.
- **Slide.** If the slide counter is above 0 it is decremented. When it
  reaches 0 the current slide grows by the step and the counter is reloaded
  with the delay; for portamento, when the slide has reached the target
  difference the note becomes the target note and the slide stops.
- **Amplitude.** `b1 & 15`; if b0 bit 7 is set, the amplitude slide moves one
  step up (b0 bit 6 set, at most 15) or down (at least -15) and is added; the
  result is limited to 0-15. Then the volume table is used: row = channel
  volume, column = this amplitude (the older table for versions 4 and below).
  If b0 bit 0 is 0 and the channel has an envelope, bit 4 (value 16) is
  added: the amplitude register is then in envelope mode.
- **Envelope or noise.** If b1 bit 7 is set: `j` = `(b0 >> 1) | 0xF0` when
  b0 bit 5 is set, otherwise `(b0 >> 1) & 0x0F`, plus the envelope slide
  accumulator; if b1 bit 5 is set the accumulator becomes `j`; `j` is added to
  the chip's envelope increment. If b1 bit 7 is clear: the noise increment is
  `(b0 >> 1)` plus the noise accumulator, and if b1 bit 5 is set that
  becomes the accumulator.
- **Mixer.** `(b1 >> 1) & 0x48` is ORed into the channel's mixer bits, so b1
  bit 4 switches the tone off and b1 bit 7 switches the noise off.
- The sample position and the ornament position go to the next line, or to
  their loop line after the last one.

A channel that is off has amplitude 0 and adds no mixer bits. The on/off
effect (`0x05`) counts down for both states.

### Registers

After the three channels:

| Register            | Value                                                                                                                    |
| ------------------- | ------------------------------------------------------------------------------------------------------------------------ |
| R0-R1, R2-R3, R4-R5 | period of channel A, B, C (the 12-bit value above)                                                                       |
| R6                  | (noise base + noise increment) & 31                                                                                      |
| R7                  | the three channels mixer bits, laid out as the chips mixer register (bit 0 tone A off ... bit 5 noise C off)             |
| R8-R10              | amplitude of channel A, B, C, with bit 4 for the envelope                                                                |
| R11-R12             | envelope base + envelope increment + envelope slide (16-bit)                                                             |
| R13                 | the envelope shape, written only when a `0xB2`-`0xBF` or `0x11`-`0x1F` command sets it; writing it restarts the envelope |

The noise increment keeps its last value between interrupts and is changed by
whichever channel last had a noise line, so it is not reset each frame.

## Length and loop

The length in interrupts is found by reading the module line by line without
playing: for every position, the lines of channel A (and of the second chip's
channel A in TurboSound mode) are counted until channel A reaches the `0x00`
end of the pattern, adding the current delay for each line (effect `0x09`
changes it). The loop point is the count at the start of the loop position.
The limit is 65536 lines in all (a module with more is rejected).

## Note tables

The note table id (offset 0x63) 0 uses the Pro Tracker table, 1 the Sound
Tracker table, 2 the ASM table, 3 and every larger value the "real" table.
Each is 96 periods (8 octaves of 12 notes); versions 3 and below use a slightly
different table for ids 0, 2 and 3 than versions 4 and above, and id 1 is the
same in all versions. The forum post says the id is "from 1 to 4"; Ay_Emul
reads 0 to 3. The tables are in the appendix.

## TurboSound

Two ways to have a second chip:

- **One module, version 7 or above.** If the byte at offset 0x62 is not `0x20`
  it is read as a number `TS`, and a second chip plays the same module with
  the pattern of each position mirrored: for the position list value `v` it
  uses pattern entry `TS * 3 - 3 - v`. The delay, and effect `0x09`, apply to
  both chips together. **Unknown:** what the editor stores in this byte and
  why the pattern is mirrored like this; only the player's use is known.
- **Two modules in one file.** The file ends with a 16-byte trailer: the type
  of the first module as 4 characters (for a PT3 module `PT3!`), its size as
  a 16-bit value, the type of the second module and its size, then the 4
  characters `02TS`. The two sizes must add up to the file size minus 16. The
  first module is the first chip and the second module is the second chip.

## Appendix: tables

**Table 0, versions 3 and below ("Pro Tracker 3.3x - 3.4r")** (note 0 to 95, twelve per row):

```text
0C21 0B73 0ACE 0A33 09A0 0916 0893 0818 07A4 0736 06CE 066D
0610 05B9 0567 0519 04D0 048B 0449 040C 03D2 039B 0367 0336
0308 02DC 02B3 028C 0268 0245 0224 0206 01E9 01CD 01B3 019B
0184 016E 0159 0146 0134 0122 0112 0103 00F4 00E6 00D9 00CD
00C2 00B7 00AC 00A3 009A 0091 0089 0081 007A 0073 006C 0066
0061 005B 0056 0051 004D 0048 0044 0040 003D 0039 0036 0033
0030 002D 002B 0028 0026 0024 0022 0020 001E 001C 001B 0019
0018 0016 0015 0014 0013 0012 0011 0010 000F 000E 000D 000C
```

**Table 0, versions 4 and above ("Pro Tracker 3.4x - 3.5x")** (note 0 to 95, twelve per row):

```text
0C22 0B73 0ACF 0A33 09A1 0917 0894 0819 07A4 0737 06CF 066D
0611 05BA 0567 051A 04D0 048B 044A 040C 03D2 039B 0367 0337
0308 02DD 02B4 028D 0268 0246 0225 0206 01E9 01CE 01B4 019B
0184 016E 015A 0146 0134 0123 0112 0103 00F5 00E7 00DA 00CE
00C2 00B7 00AD 00A3 009A 0091 0089 0082 007A 0073 006D 0067
0061 005C 0056 0052 004D 0049 0045 0041 003D 003A 0036 0033
0031 002E 002B 0029 0027 0024 0022 0020 001F 001D 001B 001A
0018 0017 0016 0014 0013 0012 0011 0010 000F 000E 000D 000C
```

**Table 1, every version ("Pro Tracker 3.3x - 3.5x", Sound Tracker)** (note 0 to 95, twelve per row):

```text
0EF8 0E10 0D60 0C80 0BD8 0B28 0A88 09F0 0960 08E0 0858 07E0
077C 0708 06B0 0640 05EC 0594 0544 04F8 04B0 0470 042C 03FD
03BE 0384 0358 0320 02F6 02CA 02A2 027C 0258 0238 0216 01F8
01DF 01C2 01AC 0190 017B 0165 0151 013E 012C 011C 010A 00FC
00EF 00E1 00D6 00C8 00BD 00B2 00A8 009F 0096 008E 0085 007E
0077 0070 006B 0064 005E 0059 0054 004F 004B 0047 0042 003F
003B 0038 0035 0032 002F 002C 002A 0027 0025 0023 0021 001F
001D 001C 001A 0019 0017 0016 0015 0013 0012 0011 0010 000F
```

**Table 2, versions 3 and below** (note 0 to 95, twelve per row):

```text
0D3E 0C80 0BCC 0B22 0A82 09EC 095C 08D6 0858 07E0 076E 0704
069F 0640 05E6 0591 0541 04F6 04AE 046B 042C 03F0 03B7 0382
034F 0320 02F3 02C8 02A1 027B 0257 0236 0216 01F8 01DC 01C1
01A8 0190 0179 0164 0150 013D 012C 011B 010B 00FC 00EE 00E0
00D4 00C8 00BD 00B2 00A8 009F 0096 008D 0085 007E 0077 0070
006A 0064 005E 0059 0054 0050 004B 0047 0043 003F 003C 0038
0035 0032 002F 002D 002A 0028 0026 0024 0022 0020 001E 001D
001B 001A 0019 0018 0015 0014 0013 0012 0011 0010 000F 000E
```

**Table 2, versions 4 and above** (note 0 to 95, twelve per row):

```text
0D10 0C55 0BA4 0AFC 0A5F 09CA 093D 08B8 083B 07C5 0755 06EC
0688 062A 05D2 057E 052F 04E5 049E 045C 041D 03E2 03AB 0376
0344 0315 02E9 02BF 0298 0272 024F 022E 020F 01F1 01D5 01BB
01A2 018B 0174 0160 014C 0139 0128 0117 0107 00F9 00EB 00DD
00D1 00C5 00BA 00B0 00A6 009D 0094 008C 0084 007C 0075 006F
0069 0063 005D 0058 0053 004E 004A 0046 0042 003E 003B 0037
0034 0031 002F 002C 0029 0027 0025 0023 0021 001F 001D 001C
001A 0019 0017 0016 0015 0014 0012 0011 0010 000F 000E 000D
```

**Table 3 and above, versions 3 and below** (note 0 to 95, twelve per row):

```text
0CDA 0C22 0B73 0ACF 0A33 09A1 0917 0894 0819 07A4 0737 06CF
066D 0611 05BA 0567 051A 04D0 048B 044A 040C 03D2 039B 0367
0337 0308 02DD 02B4 028D 0268 0246 0225 0206 01E9 01CE 01B4
019B 0184 016E 015A 0146 0134 0123 0113 0103 00F5 00E7 00DA
00CE 00C2 00B7 00AD 00A3 009A 0091 0089 0082 007A 0073 006D
0067 0061 005C 0056 0052 004D 0049 0045 0041 003D 003A 0036
0033 0031 002E 002B 0029 0027 0024 0022 0020 001F 001D 001B
001A 0018 0017 0016 0014 0013 0012 0011 0010 000F 000E 000D
```

**Table 3 and above, versions 4 and above** (note 0 to 95, twelve per row):

```text
0CDA 0C22 0B73 0ACF 0A33 09A1 0917 0894 0819 07A4 0737 06CF
066D 0611 05BA 0567 051A 04D0 048B 044A 040C 03D2 039B 0367
0337 0308 02DD 02B4 028D 0268 0246 0225 0206 01E9 01CE 01B4
019B 0184 016E 015A 0146 0134 0123 0112 0103 00F5 00E7 00DA
00CE 00C2 00B7 00AD 00A3 009A 0091 0089 0082 007A 0073 006D
0067 0061 005C 0056 0052 004D 0049 0045 0041 003D 003A 0036
0033 0031 002E 002B 0029 0027 0024 0022 0020 001F 001D 001B
001A 0018 0017 0016 0014 0013 0012 0011 0010 000F 000E 000D
```

### Volume tables

**Versions 4 and below** (row = channel volume 0-15, column = sample amplitude 0-15):

```text
00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00
00 00 00 00 00 00 00 00 01 01 01 01 01 01 01 01
00 00 00 00 00 00 01 01 01 01 01 02 02 02 02 02
00 00 00 00 01 01 01 01 02 02 02 02 03 03 03 03
00 00 00 00 01 01 01 02 02 02 03 03 03 04 04 04
00 00 00 01 01 01 02 02 03 03 03 04 04 04 05 05
00 00 00 01 01 02 02 03 03 03 04 04 05 05 06 06
00 00 01 01 02 02 03 03 04 04 05 05 06 06 07 07
00 00 01 01 02 02 03 03 04 05 05 06 06 07 07 08
00 00 01 01 02 03 03 04 05 05 06 06 07 08 08 09
00 00 01 02 02 03 04 04 05 06 06 07 08 08 09 0A
00 00 01 02 03 03 04 05 06 06 07 08 09 09 0A 0B
00 00 01 02 03 04 04 05 06 07 08 08 09 0A 0B 0C
00 00 01 02 03 04 05 06 07 07 08 09 0A 0B 0C 0D
00 00 01 02 03 04 05 06 07 08 09 0A 0B 0C 0D 0E
00 01 02 03 04 05 06 07 08 09 0A 0B 0C 0D 0E 0F
```

**Versions 5 and above** (row = channel volume 0-15, column = sample amplitude 0-15):

```text
00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00
00 00 00 00 00 00 00 00 01 01 01 01 01 01 01 01
00 00 00 00 01 01 01 01 01 01 01 01 02 02 02 02
00 00 00 01 01 01 01 01 02 02 02 02 02 03 03 03
00 00 01 01 01 01 02 02 02 02 03 03 03 03 04 04
00 00 01 01 01 02 02 02 03 03 03 04 04 04 05 05
00 00 01 01 02 02 02 03 03 04 04 04 05 05 06 06
00 00 01 01 02 02 03 03 04 04 05 05 06 06 07 07
00 01 01 02 02 03 03 04 04 05 05 06 06 07 07 08
00 01 01 02 02 03 04 04 05 05 06 07 07 08 08 09
00 01 01 02 03 03 04 05 05 06 07 07 08 09 09 0A
00 01 01 02 03 04 04 05 06 07 07 08 09 0A 0A 0B
00 01 02 02 03 04 05 06 06 07 08 09 0A 0A 0B 0C
00 01 02 03 03 04 05 06 07 08 09 0A 0A 0B 0C 0D
00 01 02 03 04 05 06 07 07 08 09 0A 0B 0C 0D 0E
00 01 02 03 04 05 06 07 08 09 0A 0B 0C 0D 0E 0F
```

## Not known

- The interrupt frequency and chip clock the editor assumed.
- The padding and character set of the title and author fields.
- What the TurboSound byte at 0x62 means for the editor.
- Whether bytes of effects not listed (`0x06`, `0x07`, `0x0A`-`0x0F`) were
  ever used by an editor; the player ignores them as one-byte no-ops.
- What the reference reader finds when a module reads past its own end: it
  works on a 64 KiB memory image, and what lies beyond the module in that
  image is not known. Some modules in the wild do read past their end.
- Behaviour of the player for other modules that break the rules above
  (offsets outside the module, sample numbers above 31): the reference reader
  rejects or stops on them in ways not fully traced here.
- For a TurboSound module whose two chips do not reach the end of their
  position lists at the same interrupt, which chip decides the end. The
  reference reader's length calculation stops at the first one that ends.
