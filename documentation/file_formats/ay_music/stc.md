# `.stc`

A compiled module of Sound Tracker (versions 1.1 to 1.3 and its compilers) for
the AY-3-8910/8912 (and YM2149) on the ZX Spectrum. Like `.pt3` it is not a
log of register values: it holds patterns, samples and ornaments, and a
player has to run them once per interrupt (frame) to produce the register
writes. Three channels, one chip. Ay_Emul also lists the extension `.zxs`
for the same format.

**Status of this page: confirmed from one reference implementation and
cross-checked against two independent sources, with the gaps listed at the
end.** There is no official specification text from the authors of Sound
Tracker. The behaviour below is what Sergey Bulba's STC player does in
Ay_Emul (source of version 3.0, `Players.pas`: `STC_Get_Registers` with its
inner `PatternInterpreter` and `GetRegisters`, `GetTimeSTC`, `FoundSTC`,
`FoundSTC_PlayerTags`, the STC branch of `PrepareItem`'s initialisation and of
`AddTrackerModule`; `Ay_Emul.fmt`: the `[format+ STC]` entry; and `AY.pas`:
`SetEnvelopeRegister`, `SetMixerRegister`, `SetAmplA`). The cross-checks are
the RAMSoft "Soundtracker technical reference" (revision 1.0, 30/07/93) and
ZXTune by Vitamin (`soundtracker_compiled.cpp`, `soundtracker.cpp`, the
player `module/players/aym/soundtracker.cpp` and the frequency table in
`freq_tables.cpp`, revision `c94a1d16`). Every difference between them is in
[Differences between the sources](#differences-between-the-sources). Nothing
here is written from memory.

## Layout

All 16-bit values are little-endian. Every offset in the module is an offset
from the start of the file (RAMSoft: "every offset must be added to 'Start'
address"; Ay_Emul loads the module at address 0 of a 64 KiB image).

### Header

| Offset | Size | Field             | Meaning                                                               |
| ------ | ---: | ----------------- | --------------------------------------------------------------------- |
| 0x00   |    1 | delay             | Interrupts per pattern line (the "speed")                             |
| 0x01   |    2 | positions pointer | Offset of the position list                                           |
| 0x03   |    2 | ornaments pointer | Offset of the ornaments                                               |
| 0x05   |    2 | patterns pointer  | Offset of the pattern table                                           |
| 0x07   |   18 | name              | A title, or the name of the program that wrote the module (see below) |
| 0x19   |    2 | size              | Ay_Emul calls it the size; see below                                  |
| 0x1B   |    n | samples           | The samples, 99 bytes each, one after the other                       |

RAMSoft gives offsets 0x00 to 0x05 and the samples at 0x1B. ZXTune gives the
same fields, names 0x07 "Identifier" (18 bytes) and 0x19 "Size".

**Name field.** Ay_Emul treats these 18-byte values as the program's name, not
a title: `SONG BY ST COMPILE`, `SONG BY MB COMPILE`, `SONG BY ST-COMPILE`,
`SOUND TRACKER v1.1`, `S.T.FULL EDITION` followed by two spaces,
`SOUND TRACKER v1.3`, `STU SONG COMPILER` after one space, and
`(C) KLAV "S_SONIC"`. Its list also holds `S.T.FULL EDITION` with one
trailing space, which cannot equal an 18-byte field. Any other value is the
title. When the 16-bit value at 0x19 is not the size of the file and its first
byte is a character from 0x20 to 0x7F, Ay_Emul appends that byte to the title,
and the second byte too if it is also in that range: some modules carry a
20-character title over both fields.

### Samples

A sample is 99 (0x63) bytes; the first one starts at 0x1B and the next ones
follow without gaps:

| Offset |   Size | Meaning                 |
| ------ | -----: | ----------------------- |
| 0x00   |      1 | sample number (0 to 15) |
| 0x01   | 32 x 3 | 32 lines of 3 bytes     |
| 0x61   |      1 | loop line (0 = no loop) |
| 0x62   |      1 | loop length             |

A sample is found by its number byte: the player looks at offsets
`0x1B + 0x63 * k` for k = 0, 1, 2, ... until the byte equals the number. No
end of the search is defined: a missing number makes it read on through the
rest of the module.

A line is three bytes, `b0`, `b1`, `b2`:

| Byte | Bits           | Meaning                                                              |
| ---- | -------------- | -------------------------------------------------------------------- |
| b0   | bits 3-0       | amplitude (volume) 0-15                                              |
| b0   | bits 7-4       | bits 11-8 of the tone deviation                                      |
| b1   | bits 4-0       | noise period                                                         |
| b1   | bit 5 (`0x20`) | sign of the tone deviation: 1 = added to the period, 0 = subtracted  |
| b1   | bit 6 (`0x40`) | 1 = tone off for this line (mixer)                                   |
| b1   | bit 7 (`0x80`) | 1 = noise off for this line (mixer); 0 = the noise period is written |
| b2   | bits 7-0       | bits 7-0 of the tone deviation                                       |

### Position list

At the positions pointer:

| Offset | Size | Meaning                                                      |
| ------ | ---: | ------------------------------------------------------------ |
| 0      |    1 | index of the last position (the number of positions minus 1) |
| 1      |    1 | position 0: pattern number                                   |
| 2      |    1 | position 0: transposition in semitones, added to every note  |
| ...    |    2 | the next positions, pattern number then transposition        |

The list is `2 * (last index + 1) + 1` bytes. RAMSoft calls the first byte the
"song's length in patterns"; both Ay_Emul's player and its length
calculation play positions 0 to that value inclusive, so it is the last index.
The transposition byte is added as an 8-bit value (see Channel update).

### Ornaments

At the ornaments pointer, 33 (0x21) bytes each:

| Offset | Size | Meaning                                              |
| ------ | ---: | ---------------------------------------------------- |
| 0      |    1 | ornament number (0 to 15)                            |
| 1      |   32 | one semitone offset per sample line, as 8-bit values |

An ornament is found by its number byte like a sample, searching from the
ornaments pointer in steps of 0x21 with no end. The first ornament is
ornament 0 and is all zero (number and offsets); Ay_Emul's detector requires
that.

### Compiler text

Some compilers put a 55-byte text just before the pattern table (that is, at
`patterns pointer - 55`):

| Text start                                 | Layout of the 55 bytes                                              |
| ------------------------------------------ | ------------------------------------------------------------------- |
| `SOUND TRACKER COMPILATION OF` and a space | these 29 bytes, a 10-byte title, 4 bytes (` BY `), a 12-byte author |
| `KSA SOFTWARE COMPILATION OF` and a space  | these 28 bytes, then a 27-byte title                                |

Ay_Emul reads it only when the patterns pointer is at least 82 (55 + 27). It
trims spaces from the title and, when the name field gave a different title,
shows `text title (name title)`.

### Pattern table and channel streams

At the patterns pointer, 7-byte entries end with a `0xFF` byte:

| Offset | Size | Meaning                           |
| ------ | ---: | --------------------------------- |
| 0      |    1 | pattern number                    |
| 1      |    2 | offset of the stream of channel A |
| 3      |    2 | offset of the stream of channel B |
| 5      |    2 | offset of the stream of channel C |

A pattern is found by its number byte, searching from the patterns pointer in
steps of 7 with no end (the `0xFF` does not stop the player's search). Each
stream is a sequence of the commands below. Channel A's stream ends with
`0xFF`; the player checks for it only at the start of channel A's next line.

### Order of the parts

The usual order is header, samples, position list, ornaments, (compiler
text), pattern table, streams. Ay_Emul's detector also accepts the ornaments
before the position list (its source says this layout is S_SONIC's): then the
position list is followed by the pattern table, or by the 55-byte text and
then the pattern table.

## Pattern commands

One line of a channel is read by taking bytes until a byte that ends the line:

| Byte        | Meaning                                                                                                                      |
| ----------- | ---------------------------------------------------------------------------------------------------------------------------- |
| 0x00-0x5F   | Note 0-95 (note 0 is the C of the lowest octave). Restarts the sample: sample counter 32, sample position 0. Ends the line   |
| 0x60-0x6F   | Select sample 0-15                                                                                                           |
| 0x70-0x7F   | Select ornament 0-15, envelope off                                                                                           |
| 0x80        | Rest: the channel is silent (sample counter -1). Ends the line                                                               |
| 0x81        | Empty line: nothing changes. Ends the line                                                                                   |
| 0x82        | Select ornament 0, envelope off                                                                                              |
| 0x83-0x8E   | Envelope: shape = byte - 0x80 (3 to 14) is written to R13, the next byte is written to R11, envelope on, ornament 0 selected |
| other bytes | Line length: `(byte - 0xA1)` as an 8-bit value is stored as the number of extra lines the channel waits after each line      |

The line length is kept by the channel until another line-length byte. The
editors write 0xA1 to 0xE0 (lengths 1 to 64); RAMSoft lists 161 (0xA1) to 224
(0xE0) as "the number of empty locations after the subsequent code". For the
player every byte not listed above is a line length, including 0x8F-0xA0 and
0xE1-0xFF: the skip counter is a signed byte, so 0x8F-0xA0 give a negative
count and the channel reads a new line every time it is called, the same as
0xA1. In channel B and C, and in channel A anywhere but at the start of a
line, `0xFF` is read as a line length (0x5E) and the stream continues past it.

## Playback

One call of the player is one interrupt (frame). **Unknown:** the interrupt
frequency and the chip clock that the editor assumes; neither is in the file.

### Start

- Position 0 is selected: its transposition is read and the pattern with its
  number gives the stream addresses of channels A, B and C.
- The delay counter is 1.
- Every channel has sample counter -1 (silent), sample position 0, ornament 0
  (the ornament at the ornaments pointer), note 0, line length 0, skip
  counter 0, envelope off, period 0. Its sample address is 0, so a note read
  before any sample command plays bytes of the header as a sample.

### Each interrupt

1. Decrement the delay counter (8-bit). When it reaches 0, set it to the
   header delay, then:
   1. Channel A: decrement its skip counter (signed 8-bit). If it is below 0:
      if the byte at A's stream is `0xFF`, go to the next position (to
      position 0 after the last one), read its transposition and set the
      streams of A, B and C to the new pattern. Then read A's next line.
   2. Channel B, then C: decrement the skip counter, and if it is below 0
      read the next line.
2. Run the channel update below for A, B and C in that order.
3. Set the chip registers (Registers).

After a line is read, the skip counter is loaded with the line length.

### Channel update

If the sample counter is 0 or more:

1. Decrement the sample counter and advance the sample position by 1,
   wrapping at 32.
2. If the counter is now 0: if the sample's loop line byte is not 0, the
   position becomes `loop line & 0x1F` and the counter `loop length + 1`
   (stored as a signed byte); otherwise the counter becomes -1.

If the sample counter is still 0 or more, line `(position - 1) & 0x1F` of the
sample is played:

- **Mixer.** b1 bit 7 sets the noise-off bit of the channel and b1 bit 6 the
  tone-off bit.
- **Noise.** If b1 bit 7 is clear, `b1 & 0x1F` is written as the noise period.
  The noise period is one value for the chip, so the last channel (in A, B, C
  order) with such a line sets it, and it keeps its value otherwise.
- **Amplitude.** `b0 & 15`, with bit 4 (value 16) added when the channel's
  envelope is on.
- **Note.** `j` = note + ornament offset `[(position - 1) & 0x1F]` +
  transposition, as an 8-bit sum; above 95 it becomes 95.
- **Period.** With `d = b2 + (b0 & 0xF0) * 16`: `table[j] + d` when b1 bit 5
  is set, otherwise `table[j] - d`, limited to 12 bits (`& 0xFFF`).

Otherwise the amplitude is 0 and the channel adds no mixer bits. The
period of a silent channel keeps its last value.

So a sample that is not looped plays its lines 0 to 30 (31 interrupts) and is
then silent; line 31 is played only as part of a loop. A loop with loop line
`L` and length `n` plays lines `L - 1` to `L + n - 1` again and again.

### Registers

| Register            | Value                                                                                        |
| ------------------- | -------------------------------------------------------------------------------------------- |
| R0-R1, R2-R3, R4-R5 | period of channel A, B, C                                                                    |
| R6                  | the noise period (above)                                                                     |
| R7                  | bit 0/1/2 tone off for A/B/C, bit 3/4/5 noise off for A/B/C, bits 6-7 0                      |
| R8-R10              | amplitude of channel A, B, C                                                                 |
| R11                 | written by an envelope command (0x83-0x8E) only                                              |
| R12                 | never written by the player                                                                  |
| R13                 | written by an envelope command only, each time one is read; writing it restarts the envelope |

## Length and loop

The player has no end: after the last position it goes back to position 0,
so the loop point is the start. A play-through ends at the interrupt where
channel A finds the `0xFF` of the last position's pattern.

Ay_Emul does not take its length from the player but from a calculation
(`GetTimeSTC`): for every position, the lines of channel A are counted
until `0xFF`, each line counting as the current line length, where the line
length starts at 1 at the start of every pattern and only bytes 0xA1 to 0xE0
change it; the sum is multiplied by the delay. This agrees with the player for
modules where channel A's patterns each start with a line-length byte and end
with a note, rest or empty line right before `0xFF`. It differs when they do
not: a pattern whose channel A ends with a command byte (for example an
ornament command) right before `0xFF` makes the player read the `0xFF` as a
line length and run on into the bytes that follow, while the calculation
stops at the `0xFF`; and the player keeps the line length from one pattern to
the next.

## Detection

The file has no signature. Ay_Emul's module finder (`FoundSTC`) accepts a
module when all of these hold, where `pos`, `orn` and `pat` are the three
pointers and `size` the number of bytes:

1. `pos` is not beyond `size`.
2. `pat - orn` is above 0, and `pos - orn` is not 0.
3. If `pos > orn` (ornaments first), `pos - orn` is a multiple of 0x21.
   Otherwise, if `pat - orn` is not a multiple of 0x21, it is 55 plus a
   multiple of 0x21 and the module has a compiler text.
4. With `n = 2 * byte[pos] + 3` (the size of the position list): if
   `pos < orn`, `orn = pos + n`. Otherwise either `pat = pos + n`, or
   `pat >= 82` and `pat = pos + n + 55` and the module has a compiler text.
5. The 33 bytes at `orn` are within the file and all 0.
6. `pat` is not beyond `size`. The 7-byte entries from `pat` are read while
   their 7 bytes are within the file and the number byte is not `0xFF`,
   keeping the highest of their stream offsets; the byte after them is `0xFF`.
7. That highest offset is within the file and the byte before it is `0xFF`.
8. From that offset, the stream (skipping the parameter byte of 0x83-0x8E)
   reaches a `0xFF` within the file.
9. With a compiler text, the 55 bytes before `pat` start with one of the two
   texts above.
10. The length calculation above does not fail (every pattern number of the
    position list is found and every channel A stream ends) and gives more
    than 0 interrupts.

Ay_Emul skips rule 10 when its "integrity check" option is off (on by
default). A file opened by its `.stc` extension is not passed through these
rules by Ay_Emul; they are its rules for finding a module in other data.

## Player in front of a module

Some modules are kept with the Sound Tracker player code in front of them.
Ay_Emul recognises that player by a byte mask at its start (`STCMask`): the
bytes `0B 00 0E 00 7E 80 81 80 80 10 1F 18 4C 00 18 4F 00 18 39 00`, then
`SOUND TRACKER COMPILATION OF` and a space, 10 bytes of title, ` BY `, 12 bytes of author; it reads the title and author from
there and takes the player as 0x4A8 (1192) bytes long. The module itself is
then found by its own rules at a later offset in the data.

## TurboSound

Two modules can be put in one file with the 16-byte trailer described on the
[PT3 page](pt3.md#turbosound): the type of each module as 4 characters
(`STC!` for this format), its 16-bit size, and `02TS` at the end. Ay_Emul
plays the first module on the first chip and the second on the second.

## Differences between the sources

| Subject                            | Ay_Emul                                                              | RAMSoft (1993)              | ZXTune                                                                                                |
| ---------------------------------- | -------------------------------------------------------------------- | --------------------------- | ----------------------------------------------------------------------------------------------------- |
| First byte of the position list    | index of the last position                                           | "song's lenght in patterns" | `Length`, positions = Length + 1 (as Ay_Emul)                                                         |
| b1 bit 6                           | tone off in the mixer                                                | "envelope mask setting"     | named `EnvelopeMask`, used to switch the tone off (as Ay_Emul)                                        |
| Note + ornament + transposition    | 8-bit sum, above 95 becomes 95 (so a negative sum becomes 95)        | not described               | signed sum, limited to 0-95 (a negative sum becomes 0)                                                |
| Line length across patterns        | the player keeps it; the length calculation starts each pattern at 1 | not described               | starts at 0 extra lines for every pattern                                                             |
| Envelope shape write               | R13 written once, at the interrupt the command is read               | "selects effect"            | written at that interrupt, and again at the next ones while the channel's sample is not playing       |
| Bytes 0x8F-0xA0, 0xE1-0xFE         | line lengths (as signed 8-bit)                                       | lists only 0xA1-0xE0        | line lengths, `(byte - 0xA1) & 0xFF`                                                                  |
| Pattern / sample / ornament search | by number byte, without a limit                                      | entries hold their number   | by number byte, at most 32 patterns and 16 samples or ornaments                                       |
| Detection                          | the rules above                                                      | none                        | different rules: delay 1-0x20, pointers below 0x800/0x900, first sample number 0-15, area size checks |
| Program names in the name field    | the eight listed above                                               | none                        | nine prefixes, listed below the table                                                                 |

ZXTune's program-name prefixes are `SONG BY ST COMPIL`, `SONG BY MB COMPIL`,
`SONG BY ST-COMPIL`, `SONG BY S.T.COMP`, `SONG ST BY COMPILE`,
`SOUND TRACKER`, `S.T.FULL EDITION`, `S.W.COMPILE V2.0` and
`STU SONG COMPILER`.

The sample loop (from line `L - 1`, `n + 1` lines), the 31 lines of a sample
without a loop, the deviation sign and the note table are the same in Ay_Emul
and ZXTune. RAMSoft's text gives b2 as "bits 0-8"; it is one byte.

## Appendix: note table

Periods of notes 0 to 95, twelve per row (Ay_Emul's `ST_Table`; ZXTune's
`TABLE_SOUNDTRACKER` holds the same values):

```text
0EF8 0E10 0D60 0C80 0BD8 0B28 0A88 09F0 0960 08E0 0858 07E0
077C 0708 06B0 0640 05EC 0594 0544 04F8 04B0 0470 042C 03F0
03BE 0384 0358 0320 02F6 02CA 02A2 027C 0258 0238 0216 01F8
01DF 01C2 01AC 0190 017B 0165 0151 013E 012C 011C 010B 00FC
00EF 00E1 00D6 00C8 00BD 00B2 00A8 009F 0096 008E 0085 007E
0077 0070 006B 0064 005E 0059 0054 004F 004B 0047 0042 003F
003B 0038 0035 0032 002F 002C 002A 0027 0025 0023 0021 001F
001D 001C 001A 0019 0017 0016 0015 0013 0012 0011 0010 000F
```

## Not known

- The interrupt frequency and chip clock the editor assumed.
- The character set of the name field and the compiler text.
- What the 16-bit field at 0x19 holds in general: Ay_Emul calls it the size
  and compares it with the file size, and some modules use it for two more
  title characters.
- What a module that reads past its own end is meant to play: the reference
  reader works on a 64 KiB image filled with 0 beyond the module, so the
  player then reads 0 bytes (note 0); the length calculation fails only when
  a search or a stream reaches the end of that image.
- Which of the two length rules (the player's own end, or Ay_Emul's
  calculation) the original editor shows, for the modules where they differ.
- Whether the original Z80 player limits the note index to 95 like Ay_Emul or
  to 0-95 like ZXTune; neither source quotes the Z80 code.
- The meaning of line-length bytes outside 0xA1-0xE0 for the editor; only the
  player's handling is known.

## References

- Sergey Bulba, Ay_Emul 3.0 source code, `Players.pas`, `AY.pas`,
  `Ay_Emul.fmt`. <https://bulba.untergrund.net/emulator_e.htm>
- RAMSoft, "Soundtracker technical reference", document revision 1.0
  (30/07/93). Copy at
  <https://k1.spdns.de/Develop/Projects/zxsp/Info/File%20Formats/ramsoft%20sound%20tracker%20file%20format%20st11fmt.txt>.
  The text has no redistribution notice, so it is not copied here.
- Vitamin, ZXTune, revision
  `c94a1d16da4386457a3a6a39a7c3e021669b1c1e`:
  `src/formats/chiptune/aym/soundtracker_compiled.cpp`,
  `src/formats/chiptune/aym/soundtracker.cpp`,
  `src/module/players/aym/soundtracker.cpp`,
  `src/module/players/aym/freq_tables.cpp`.
  <https://github.com/vitamin-caig/zxtune>

## Emulator Notes

- `src/tunes/formats/stc.cr` follows Ay_Emul's player and its detection
  rules 1 to 10. The length of a song is the player's own end (the interrupt
  where channel A finds the `0xFF` of the last position), and the loop point
  is interrupt 0; `length_interrupts` is Ay_Emul's calculation, used for
  rule 10.
- A read outside the file raises a format error instead of reading the zero
  bytes of a 64 KiB image.
- Not supported: a TurboSound pair (`02TS` trailer), which raises a format
  error; a module with a player in front (not detected); converting `.st1`,
  `.st3` or `.stf` files, which Ay_Emul plays through this player after
  converting them.
- The chip clock (1 773 400 Hz) and the 50 Hz interrupt are shown as
  assumed values.
- Tests: `spec/tunes/stc_spec.cr`.
