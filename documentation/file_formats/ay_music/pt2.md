# `.pt2`

A module of the Pro Tracker 2.x music editor for the AY-3-8910/8912 (and
YM2149) on the ZX Spectrum. Like `.pt3`, and unlike `.psg`, `.vtx` or `.ym`, it
is not a log of register values: it holds patterns, samples and ornaments, and
a player has to run them once per interrupt (frame) to produce the register
writes. Three channels, one chip.

**Status of this page: confirmed from one reference implementation and
cross-checked against a second, independent one, with the differences and gaps
listed.** There is no official specification text. The behaviour below is what
Sergey Bulba's PT2 player does in Ay_Emul (source of version 3.0,
`Players.pas`: `PT2_Get_Registers` with its inner `PatternInterpreter` and
`GetRegisters`, `GetTimePT2`, `FoundPT2`, `LoadTrackerModule`, `PrepareItem`;
and `AY.pas`: `SetMixerRegister`, `SetEnvelopeRegister`, `SetAmplA`). The
cross-checks are Bulba's Z80 "Universal PT2'n'PT3 Turbo Sound player"
(`PTSPlay.asm`, release 0, 2007), which its author describes as "fully
compatible with Ay_Emul PT3 and PT2 players codes" and so is not independent,
and ZXTune by Vitamin (`src/formats/chiptune/aym/protracker2.cpp` and
`src/module/players/aym/protracker2.cpp`), which is. Where they differ the
difference is stated in [Differences between the sources](#differences-between-the-sources).
Nothing here is written from memory.

## Header

All 16-bit values are little-endian. The header is 131 bytes and the position
list follows it.

| Offset | Size | Field          | Meaning                                                                         |
| ------ | ---: | -------------- | ------------------------------------------------------------------------------- |
| 0x00   |    1 | delay          | Interrupts per pattern row at the start (the "speed", "tempo")                  |
| 0x01   |    1 | length         | Number of positions, see Position list                                          |
| 0x02   |    1 | loop position  | Index in the position list where playing restarts after the end                 |
| 0x03   |   64 | sample table   | 32 pointers (2 bytes each), sample 0 first; the pointer of sample 0 is the base |
| 0x43   |   32 | ornament table | 16 pointers (2 bytes each), ornament 0 first                                    |
| 0x63   |    2 | pattern table  | Offset of the pattern table from the start of the module (not a pointer)        |
| 0x65   |   30 | title          | Name of the module                                                              |
| 0x83   |    n | position list  | One byte per position, ending with `0xFF`                                       |

- **Pointers and the base.** The sample pointers, the ornament pointers and
  the entries of the pattern table are addresses. Subtracting the pointer of
  sample 0 (offset 0x03) gives the offset in the module. Both of Bulba's
  players do this (the Z80 player sets its module address to the load address
  minus this word; Ay_Emul's detector subtracts it). Sample 0 is never played
  (`0xE0` is a rest, see Pattern commands), so its slot holds the address the
  module was compiled for, 0 in a module saved on its own.
- **The pattern table offset** at 0x63 is an offset from the start of the
  module in both players, without the base.
- **Slots of unused samples and ornaments.** A slot may hold the base, which
  points at the start of the module. Ay_Emul's detector skips ornament slots
  holding the base when it looks for the last ornament. **Unknown:** whether
  the editor always writes the base in an unused slot; sample 1 is one of the
  slots that may hold it.
- **Title.** 30 bytes without a terminator. **Unknown:** the padding byte and
  the character set.

## Position list

- The list starts at 0x83. Each byte is a pattern number (not multiplied).
  The list ends with `0xFF`.
- The byte just before the pattern table is this `0xFF`: the pattern table
  starts right after the list. Ay_Emul's detector and ZXTune both require it.
- **Length.** The sources do not use the header byte at 0x01 in the same way.
  Ay_Emul's player takes it only for a file whose name ends in `.pt2`; for a
  module found by its detector it counts the entries before the first byte of
  `0x80` or more instead, and its length calculation always stops at that
  byte. The Z80 player stops at `0xFF` ("PT2 position list must be end by #FF
  marker only"). ZXTune stops at `0xFF`, takes at most 255 entries and
  ignores the header byte. In a well-formed module the header byte equals the
  number of entries before `0xFF` and the list holds no other byte of `0x80`
  or more, so all of them agree.
- **Loop position.** The index of the position played after the last one.

## Pattern table

At the offset in 0x63: 6 bytes per pattern, the pointers of the data of
channel A, B and C. The entry of pattern `p` is at `pattern table + p * 6`.
Ay_Emul's detector requires the data of channel A of the first entry (pattern
0) to start exactly `6 * (highest pattern number in the list + 1) + 2` bytes
after the table: the table holds every pattern up to the highest one used,
then 2 more bytes. **Unknown:** the meaning of those 2 bytes (modules hold `00
00` there).

## Samples

A sample pointer points to:

| Offset |       Size | Meaning                                                  |
| ------ | ---------: | -------------------------------------------------------- |
| 0      |          1 | length: number of lines                                  |
| 1      |          1 | loop: index of the line to go back to after the last one |
| 2      | 3 per line | the lines, in order                                      |

The order is length first, then loop (PT3 has them the other way round). A
line is 3 bytes:

| Byte | Bits           | Meaning                                                        |
| ---- | -------------- | -------------------------------------------------------------- |
| b0   | bits 7-3       | noise value 0-31                                               |
| b0   | bit 2 (`0x04`) | sign of the tone offset: 1 = added, 0 = subtracted             |
| b0   | bit 1 (`0x02`) | 1 = tone off in the mixer                                      |
| b0   | bit 0 (`0x01`) | 1 = noise off in the mixer (and the noise register is not set) |
| b1   | bits 7-4       | amplitude 0-15                                                 |
| b1   | bits 3-0       | bits 11-8 of the tone offset                                   |
| b2   | bits 7-0       | bits 7-0 of the tone offset                                    |

ZXTune names the same bits in its comment (`nnnnnsTN`, `aaaaHHHH`,
`LLLLLLLL`).

## Ornaments

An ornament pointer points to a length byte, a loop byte and then one byte per
line: a note offset added to the channel's note (an 8-bit sum that is limited
to 0-95, see Playback). Ay_Emul's detector requires ornament 0 to be exactly
the three bytes `01 00 00` (length 1, loop 0, offset 0), and the Z80 player
uses its own `1,0,0` sequence for it.

## Pattern commands

Each channel's stream is read one line at a time. A line is zero or more
command bytes ending with a note, a rest or `0x70`. Parameters follow their
command directly (in PT3 they follow the end of the line).

| Byte          | Bytes after it | Meaning                                                                                       |
| ------------- | -------------- | --------------------------------------------------------------------------------------------- |
| `0xE1`-`0xFF` | 0              | sample `byte - 0xE0` (1-31)                                                                   |
| `0xE0`        | 0              | rest: ends the line, channel off; sample and ornament position 0, glissando off               |
| `0x80`-`0xDF` | 0              | note `byte - 0x80` (0-95), channel on, ends the line; sample and ornament position 0          |
| `0x7F`        | 0              | envelope off for the channel                                                                  |
| `0x71`-`0x7E` | 2              | envelope on for the channel, shape `byte - 0x70` (1-14), then the period: low byte, high byte |
| `0x70`        | 0              | ends the line with no note change                                                             |
| `0x60`-`0x6F` | 0              | ornament `byte - 0x60`, ornament position 0                                                   |
| `0x20`-`0x5F` | 0              | the following lines of this channel last `byte - 0x20 + 1` rows                               |
| `0x10`-`0x1F` | 0              | channel volume `byte - 0x10`                                                                  |
| `0x0F`        | 1              | new delay (interrupts per row) for the whole module                                           |
| `0x0E`        | 1              | glissando: the signed byte is added to the slide every interrupt                              |
| `0x0D`        | 3              | portamento to the note of this line: speed (signed byte, its size is used), then 2 bytes      |
| `0x0C`        | 0              | glissando or portamento off                                                                   |
| `0x01`-`0x0B` | 1              | the signed byte is added to the noise value of every sample line (noise addition)             |
| `0x00`        | see below      | the end of the pattern when it starts a line of channel A                                     |

- A pattern ends when channel A's stream has `0x00` where a new line would
  start. Channels B and C are not checked.
- **`0x00` anywhere else.** Ay_Emul's player handles it as `0x01`-`0x0B` (it
  takes the next byte as the noise addition), and so does the Z80 player.
  Ay_Emul's length calculation and ZXTune skip it as one byte with no
  parameter. A module whose stream of channel B or C runs past its own data
  into a `0x00` is played differently by the two groups (see Length and loop).
- **`0x0D`.** The two bytes after the speed are not read by either of Bulba's
  players; the commented-out code of Ay_Emul reads them as a precalculated
  "Ton_Delta", and a comment says the delta is recalculated instead "to avoid
  error with first note of pattern". ZXTune reads them as a "limit" that it
  does not use either.
- **Line length.** The value of the last `0x20`-`0x5F` command is kept for the
  following lines of that channel, also across patterns. Its initial value is
  0 (one row).

## Playback

One call of the player is one interrupt (frame). The interrupt frequency is
not stored in the file. **Unknown:** the frequency and the chip clock that
the editor assumes.

### Start

- The first position is read: pattern `position list[0]` gives the stream
  addresses of channels A, B and C.
- The delay counter is 1, the delay is the header delay, the current position
  is 0.
- Every channel has volume 15, off, envelope off, ornament 0, note 0,
  glissando off, slide 0, noise addition 0, line length 0 and a skip counter
  of 0. Ay_Emul also loads sample 1 into every channel, with the comment
  "extra code ... pt2 has no default sample anyway".

### Each interrupt

1. Decrement the delay counter (8-bit). When it reaches 0:
   1. Channel A: decrement its skip counter (signed 8-bit). When it is below
      0: if the byte at A's address is `0x00` the pattern is over: go to the
      next position (to the loop position when the number of positions is
      reached) and set A, B and C to the new pattern's addresses. Then read
      A's next line.
   2. Channels B and C: decrement the skip counter, and when it is below 0
      read the next line.
   3. The delay counter is set to the delay.
2. Run the channel update below for A, B and C in that order, collecting the
   mixer bits.
3. The chip registers are set (next section).

After a line is read, the channel's skip counter is loaded with its line
length, so a line lasts `length + 1` rows of `delay` interrupts each. A delay
of 0 makes the 8-bit counter run through 256 interrupts per row in Ay_Emul's
player, while its length calculation counts 0 interrupts for such a row;
ZXTune rejects a header delay below 2.

### Reading a line with a slide

When the line has `0x0E` or `0x0D`:

- `0x0E` sets the glissando step to its signed byte and the glissando type to
  1. A note in the line becomes the note at once.
- `0x0D` sets the step to the size of its signed byte (stored back into a
  signed byte, so `0x80` stays -128) and the type to 2. A note in the line
  becomes the target; the playing note is kept. After the line, the distance
  is `|table[target] - table[note]|` and the step is negated when the target
  is higher than the note (a higher note has a smaller period).
- A note without `0x0E` or `0x0D` in its line sets the type to 0. A note or a
  rest sets the slide to 0.

### Channel update

For a channel that is on:

- **Tone offset.** `t = b2 + (b1 & 0x0F) * 256`, negated (16-bit) when b0
  bit 2 is 0.
- **Note.** `j` = the note + the ornament line (8-bit sum). If `j` is negative
  as a signed byte it becomes 0, above 95 it becomes 95.
- **Period.** `(t + slide + table[j]) & 0xFFF`.
- **Slide.** If the type is 2: the distance is reduced by the size of the
  step; when it goes below 0, the note becomes the target, the type 0 and the
  slide 0. Then, if the type is not 0, the step is added to the slide (signed
  16-bit). The new slide is used from the next interrupt.
- **Amplitude.** `round((volume * 17 + (1 if volume > 7)) * (b1 >> 4) / 256)`,
  plus 16 (envelope mode) when the channel's envelope is on. No value falls
  on a half; the results form the table in the appendix.
- **Noise.** If b0 bit 0 is 0, the noise register becomes
  `((b0 >> 3) + noise addition) & 31` (8-bit sum). If it is 1, the noise of
  the channel is off in the mixer and the register is left as it is.
- **Mixer.** b0 bit 0 switches the noise of the channel off and b0 bit 1 its
  tone.
- The sample position and the ornament position go to the next line; when
  the new position equals the length, it becomes the loop line (8-bit
  positions, compared for equality).

A channel that is off has amplitude 0 and adds no mixer bits, so its tone and
noise are on in the mixer at amplitude 0. Its period register keeps its last
value.

### Registers

| Register            | Value                                                                                                   |
| ------------------- | ------------------------------------------------------------------------------------------------------- |
| R0-R1, R2-R3, R4-R5 | period of channel A, B, C (the 12-bit value above)                                                      |
| R6                  | set by the last channel with a noise line in this interrupt; otherwise unchanged                        |
| R7                  | bit 0-2 tone off A-C, bit 3-5 noise off A-C                                                             |
| R8-R10              | amplitude of channel A, B, C, with bit 4 for the envelope                                               |
| R11-R12             | the envelope period of the last `0x71`-`0x7E` command; unchanged otherwise                              |
| R13                 | the envelope shape, written only when a `0x71`-`0x7E` command is read; writing it restarts the envelope |

## Length and loop

Ay_Emul finds the length in interrupts by reading the module line by line
without playing: for every position up to the first list byte of `0x80` or
more, the rows of channels A, B and C are stepped together until channel A
reaches the `0x00` end of its pattern, adding the current delay for each row
(`0x0F` changes it, in any channel). The loop point is the count at the start
of the loop position. It gives up after 16384 rows. While reading it skips
the parameters of `0x71`-`0x7E` (2), `0x01`-`0x0B` and `0x0E` (1), `0x0F` (1)
and `0x0D` (3), and nothing for `0x00`. This count equals the number of
interrupts the player takes to reach the end of its last position, except for
the `0x00` difference above.

## Note table

One table of 96 periods (8 octaves of 12 notes). It is the same table as PT3's
table 1 ("Sound Tracker"); Ay_Emul's PT2 player uses that table
(`PT3NoteTable_ST`), and ZXTune's `TABLE_PROTRACKER2` has the same 96 values:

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

## Volume table

The amplitude formula of Playback gives this table (row = channel volume
0-15, column = sample amplitude 0-15). It is the same as PT3's table for
versions 5 and above, and the Z80 player sets version 5 for a PT2 module to
build its table.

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

## Recognising a module

The file has no identifying text. Ay_Emul's detector (`FoundPT2`) accepts
data of `n` bytes (`last = n - 1`) when all of these hold, with `base` the
word at 0x03 and every pointer below taken minus `base`:

1. `last >= 132`.
2. The pattern table offset `pp` (word at 0x63) is not 0, `pp < last`, and
   the byte at `pp - 1` is `0xFF`.
3. Ornament 0 is at an offset `o` with `0 <= o` and `o + 2 <= last`, and its
   bytes are `01 00 00`.
4. The first word of the pattern table, minus `base` and then minus `pp`, is
   between 1 and `last - pp`, leaves 2 when divided by 6, and divided by 6
   equals the highest pattern number of the position list plus 1. The list is
   read while its bytes are below `0x80`, for at most 256 entries and not past
   the data.
5. The last ornament (the highest-numbered slot that does not hold `base`, or
   ornament 0) is at an offset `a` with `0 <= a`, `a + 2 <= last`, and
   `a + its length byte + 2`, the size of the module, is at most `n`.
6. Every one of the 32 sample and 16 ornament offsets `x` has `0 <= x` and
   `x + 2 <= last`.
7. Every pattern table word for patterns 0 to the highest one (`highest * 3 +
   3` words) lies before `last`, and its offset `x` has `0 <= x <= last`.
8. The module (the first "size" bytes, copied to a zero-filled 64 KiB image)
   goes through the length calculation without error and lasts more than 0
   interrupts.

ZXTune's detector checks other things: delay at least 2, a position list of
1 to 255 pattern numbers below 32 ending with `0xFF`, the pattern table
starting right after it, every sample and ornament pointer below `0x3700`,
a pattern table offset below `0x200`, and pattern data that parses.

## Differences between the sources

| Subject                                | Ay_Emul (and the Z80 player where it is said)                                                                                                                | ZXTune                                                                                                |
| -------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------ | ----------------------------------------------------------------------------------------------------- |
| End of the position list               | header byte 0x01 for a file named `.pt2`, otherwise the first byte `>= 0x80`; Z80 player: `0xFF`                                                             | `0xFF`, at most 255 entries                                                                           |
| Pointers                               | minus the word at 0x03 (both of Bulba's players); a file named `.pt2` is loaded without that subtraction in Ay_Emul                                          | taken as offsets from the start of the module                                                         |
| Amplitude                              | `round(... / 256)` (the table above)                                                                                                                         | the same formula with the division rounded down, which gives a lower value in 105 of the 256 cells    |
| `0x00` inside a line                   | player: noise addition with one parameter byte; length calculation: no parameter                                                                             | skipped, no parameter                                                                                 |
| Portamento `0x0D`                      | step size from the byte, sign from the direction; ends when the summed steps pass `\|table[target] - table[note]\|`, then the target note plays with slide 0 | step as signed byte; ends when the slide plus the step reaches the period difference of the two notes |
| Sample or ornament position at the end | equal to the length goes to the loop line                                                                                                                    | equal or above the length goes to the loop line (loop limited to the length)                          |
| Sample change `0xE1`-`0xFF`            | keeps the sample position                                                                                                                                    | sets the sample position to 0                                                                         |
| Header delay                           | any value; 0 gives 256 interrupts per row in the player                                                                                                      | at least 2                                                                                            |

## Not known

- The interrupt frequency and chip clock the editor assumed.
- The padding and character set of the title.
- The meaning of the 2 bytes after the pattern table.
- What the editor writes in unused sample and ornament slots, and why sample
  1 is loaded at the start when it may be such a slot.
- What the Z80 player reads when a module reads past its own end: it works on
  memory, and what lies after the module is not known. Ay_Emul reads zeros
  there (its 64 KiB image is zero-filled).
- Which of the two `0x00` behaviours the editor's own player has.
- The meaning of the header byte 0x01 for the editor when it differs from the
  list.

## References

- Sergey Bulba, Ay_Emul 3.0 source, `Players.pas` and `AY.pas`
  (<https://bulba.untergrund.net/>).
- S.V. Bulba, "Universal PT2'n'PT3 Turbo Sound player for ZX Spectrum",
  release 0, 2007, `PTSPlay.asm`, as kept in the Vortex Tracker II source
  repository
  (<https://github.com/z00m128/vortextracker25/blob/master/ZXAYHOBETA/PTSPlay.asm>).
- Vitamin (Vladimir Volkov), ZXTune source:
  `src/formats/chiptune/aym/protracker2.cpp`,
  `src/module/players/aym/protracker2.cpp` and
  `src/module/players/aym/freq_tables.cpp`
  (<https://github.com/vitamin-caig/zxtune>).

None of these is copied into `documentation/external/`: the files carry no
redistribution notice of their own.

## Emulator Notes

- Code: `src/tunes/formats/pt2.cr`; tests: `spec/tunes/pt2_spec.cr`. The note
  table is shared with the PT3 reader (`PT3::Tables::SOUND_TRACKER`).
- The reader follows Ay_Emul: the detector checks above (`identifier?`), the
  pointers taken minus the word at 0x03 for every file, the positions counted
  up to the first list byte of `0x80` or more (the header byte is not used),
  and Ay_Emul's player for the register values.
- The music ends at the interrupt where channel A reads the end of the last
  position, from the player, not from the length calculation. The two differ
  only for the `0x00` case above; the length calculation is kept as
  `PT2.reference_length` and used by the detector.
- Reads outside the module (the first "size" bytes) raise a format error
  instead of reading zeros.
- A loop position outside the position list, an empty list and more than 255
  positions are rejected.
- The chip starts with all registers 0 and only changed registers are
  written; R13 is written last in its interrupt.
- 50 Hz and 1 773 400 Hz are assumed and shown as assumed.
- TurboSound: a file of two PT2 modules with a `02TS` trailer (`PT2!` types)
  is not read; Ay_Emul and the Z80 player support it.
