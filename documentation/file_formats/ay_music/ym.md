# `.ym`

Register-dump music format for the YM2149 (Atari ST) created by Arnaud Carré
("Leonard") for his ST-Sound player. A file is normally an LHA archive
holding one file; the data inside starts with a four-character identifier
that selects the version. Versions: `YM2!`, `YM3!`, `YM3b`, `YM4!`, `YM5!`,
`YM6!`, plus the related `MIX1`, `YMT1` and `YMT2`.

**Sources.** The YM6 layout, the byte order, the timer table and the effect
descriptions are confirmed by Leonard's own page
(`leonard.oxg.free.fr/ymformat.html`, the title of the page is the site's template name, "Modele de page"). That page documents YM6
only and says YM3 to YM5 are "now old format, so if you want information about
it, just write me". The older layouts come from a mirror of the earlier
version of the document (`lynn3686.com/YM3456.htm`, YM3 to YM6), an older
copy (`ymformat.txt`, YM3 and YM4 only), the ST-Sound source code
(`Ymload.cpp`, `YmMusic.cpp`), and, for `MIX1`/`YMT*`, only the OpenCP reader
and ST-Sound. Statements are marked with their source when the sources
differ.

## Outer wrapper

- The file is an LHA archive with **header level 0** around one file (see
  [lha.md](lha.md)). Leonard: "ALWAYS USE THE HEADER TYPE 0 when compressing
  (-h0)", with `LHA a -h0 TEST.LHA TEST.BIN`, after which "TEST.LHA is
  created, which is DIRECTLY a valid YM file". The official page repeats it:
  "The ST-Sound player only support LZH file with header 0, so don't forget
  to use the '-h0' flag when packing a YM file you just create". Another page
  says the tunes are made with `lha a -0` (option letters differ; the
  official page says `-h0`). Unpacked, the file "can be stored on your hard
  disk in two ways: without or with packing", and an unpacked file is also
  valid.
- The OpenCP reader accepts an uncompressed file when the archive header is
  absent, is not method `-lh5-`, or has a header level above 1.
- **Damaged archive header.** Ay_Emul's source comments on "damaged" files
  whose header begins with the 11 bytes `xx-lh5-xx` and two zero bytes (the
  header length, the checksum and the first two bytes of the compressed size
  are overwritten by `xx`). It reads such a file with the data starting after
  the name and the CRC-16, at offset `24 + name length`, and running to the
  end of the file except the final zero byte of the archive. The unpacked size
  (offset 11), the name and the CRC-16 (at `22 + name length`) are intact. The CRC-16 of the result matches the stored one.
- The identifier is therefore found after the unpacking.

## Byte order

All DWORD and WORD fields of YM4/YM5/YM6 are **Motorola order** (high byte
first): "WARNING: All DWORD or WORD are stored in MOTOROLA order in the file
(INTEL reverse)". The mirror states this in the YM4 section and the YM5 and
YM6 layouts reuse it; the ST-Sound loader reads them big-endian. The official
page confirms it for YM6: "WORD unsigned 16 bits integer (Big Endian
format)", "LWORD unsigned 32 bits integer (Big Endian format)".

## YM2

"Some old and specific music starts with header 'YM2!', don't use this ID."
Ay_Emul's help says its structure is "like YM3, but information about
samples can be added", and that all YM2 samples are fixed and stored in the
player (they are the samples of Mad Max's music, taken from ST-Sound's
`digidrum.cpp`). Which byte of the data selects a sample is not described in
the sources read. The OpenCP reader labels the type "MADMAX specific" and does
not parse it.

## YM3

| Offset | Size | Field                                           |
| -----: | ---: | ----------------------------------------------- |
|      0 |    4 | `YM3!`                                          |
|      4 |      | Register data, 14 registers per frame (R0..R13) |

- Frame count = `(file size - 4) / 14` (for `YM3b`, see below).
- **Interleaved**: all frames of R0, then all frames of R1, and so on.
- Register 13: if the original player did not write R13 in a frame, the
  file holds `0xFF`.
- The data was generated "by the original play-routine for each 50th
  seconds". The file has no clock, loop or text fields.
- ST-Sound assumes a master clock of 2000000 Hz and a player rate of 50 Hz
  for YM2!, YM3! and YM3b. That is the player's choice; the format text
  states neither.

## YM3b

As `YM3!` with the identifier `YM3b`, plus one 32-bit value at the **end of
the file**: the frame number where the loop restarts. Example from the
text: 5600 frames and loop at 432 = `YM3b`, 5600 x 14 bytes, then 432.
The byte order of that value is not stated in the text. ST-Sound reads it
little-endian (`ReadLittleEndian32`), unlike the big-endian header fields of
the later versions. Files agree.

## YM4! (obsolete)

| Offset | Size | Field                                       |
| -----: | ---: | ------------------------------------------- |
|      0 |    4 | `YM4!`                                      |
|      4 |    8 | Check string `LeOnArD!`                     |
|     12 |    4 | Number of frames                            |
|     16 |    4 | Song attributes                             |
|     20 |    4 | Number of digidrum samples (0 allowed)      |
|     24 |    4 | Loop frame (generally 0)                    |
|     28 |  ... | Digidrum samples, then strings, then frames |

The older copy (`ymformat.txt`) differs: offset 20 is a 2-byte WORD and the
loop field is absent. Both texts say the format changed and that "YM4! is
obsolete" (replaced by YM5!). ST-Sound answers "No more YM4! support."

## YM5! and YM6

Same header for both. `YM6!` adds two special effects per frame.

| Offset | Size | Field                                                                                                                                 |
| -----: | ---: | ------------------------------------------------------------------------------------------------------------------------------------- |
|      0 |    4 | `YM5!` or `YM6!`                                                                                                                      |
|      4 |    8 | Check string `LeOnArD!`                                                                                                               |
|     12 |    4 | Number of frames                                                                                                                      |
|     16 |    4 | Song attributes                                                                                                                       |
|     20 |    2 | Number of digidrum samples (0 allowed)                                                                                                |
|     22 |    4 | YM2149 master clock in Hz (2000000 for Atari ST; 1773400 for ZX Spectrum on the official page; 1000000 for Amstrad CPC on the mirror) |
|     26 |    2 | Player frequency in Hz (50 for almost every player)                                                                                   |
|     28 |    4 | Frame to loop to (0 is default)                                                                                                       |
|     32 |    2 | Size in bytes of additional data ("must be 0 for the moment")                                                                         |
|     34 |    n | Additional data (n from offset 32), skipped by ST-Sound                                                                               |

Then, in order:

1. For each digidrum: a 4-byte sample size, then that many bytes of 8-bit
   sample data.
2. Three NUL-terminated strings: song name, author name, comment (the
   texts call the comment "Name of the YM converter" in the mirror and just
   "Comments" in the older copy).
3. The register frames: **16 bytes per frame**, R0 to R15.
4. A 4-byte end check `End!`.

Character set of the strings: not stated. ST-Sound reads them as 8-bit
`char` bytes up to the NUL, with no conversion.

### Song attributes (DWORD)

|  Bit | Meaning                                                                  |
| ---: | ------------------------------------------------------------------------ |
|    0 | Set if the data block is interleaved                                     |
|    1 | Set if the digidrum samples are signed                                   |
|    2 | Set if the digidrum samples are already in ST 4-bit format (mirror only) |
| 3-31 | "Not used yet, MUST BE 0"                                                |

ST-Sound's header also defines bit 3 as `A_TIMECONTROL` and bit 4 as
`A_LOOPMODE`. Neither is described in the format texts. In the code:
`A_TIMECONTROL` makes a song seekable, and the loader sets it itself for every
version (YM2!/YM3!/YM3b with the interleaved flag, YM5/YM6 as the file's
attributes OR 8, `MIX1` and `YMT*` too), so a file does not need to carry it.
`A_LOOPMODE` appears only in the constant list; the code reads and writes
looping through a separate member. Treat both bits as unspecified in the
format.

### Frame layout

- **Interleaved** (bit 0 set): all frames of R0, then all frames of R1, up to
  R15.
- **Not interleaved**: frame 0 R0..R15, then frame 1 R0..R15, and so on.

Register 13: `0xFF` means do not restart the envelope waveform.

## Frame register detail (YM6, official page)

Each 16-byte frame holds the YM2149 registers R0-R13 in the first 14 bytes
and "extended information" in the last two. To use only classic YM2149
features, fill the used bits with the register value and "set all other bits
to 0". As printed on the page:

| Register | Bits used | Label on the page      |
| -------: | --------- | ---------------------- |
|       r0 | 8         | Period voice A         |
|       r1 | 4 (b3-b0) | "Fine period voice A"  |
|       r2 | 8         | Period voice B         |
|       r3 | 4         | "Fine period voice B"  |
|       r4 | 8         | Period voice C         |
|       r5 | 4         | "Fine Period voice C"  |
|       r6 | 5         | Noise period           |
|       r7 | 6         | Mixer control          |
|   r8-r10 | 5         | Volume control A, B, C |
|      r11 | 8         | "Envelope high period" |
|      r12 | 8         | "Envelope low period"  |
|      r13 | 4         | Envelope shape         |
|  r14-r15 |           | Extended data          |

The page's labels for r1/r3/r5 ("fine") and r11/r12 ("high"/"low") are the
reverse of the AY-3-8910 register map, where R1/R3/R5 hold the high 4 bits of
the tone period and R11 is the low byte of the envelope period (see
[`AY-3-891X.md`](../../AY-3-891X.md)). The bit widths agree; treat the labels
as the page's wording, not as register semantics.

## Special effects

The effects need register writes inside a frame, timed by an MFP timer. The MFP
runs at **2457600 Hz**. Each effect gives a timer predivisor (3 bits) and a
timer count (8 bits).

### Predivisor values (3 bits)

| Value |    Predivisor |
| ----: | ------------: |
|     0 | timer stopped |
|     1 |             4 |
|     2 |            10 |
|     3 |            16 |
|     4 |            50 |
|     5 |            64 |
|     6 |           100 |
|     7 |           200 |

Timer frequency = `2457600 / (predivisor x count)`. Examples: the mirror
gives predivisor 4, count 150 = 327 Hz. The official page gives predivisor
code 1 (divide by 4) and count 28 = "21492 Hz ((2457600/4)/28)"; that
arithmetic gives 21942.86 Hz, so the printed 21492 is a digit transposition
(the mirror prints 21942). ST-Sound does not start an effect when
the product is 0.

### YM5 (and YM4) encoding

Two effects share the 14 standard registers, using bits left free.

- Tone synthesis (TS, "SID"): voice in R1 bits 5-4 (00 none, 01 A, 10 B,
  11 C); R1 bit 6 restarts the timer; predivisor in R6 bits 7-5; count in R14;
  4-bit volume (vmax) in R5 bits 7-4.
- DigiDrum (DD): voice in R3 bits 5-4 (same values); the sample number in the
  low 5 bits of the voice's volume register ("32 digiDrum max"; the older copy
  says 8 bits); predivisor in R8 bits 7-5; count in R15.

### YM6 encoding

Two effect slots. Slot 1 uses R1, R6, R14; slot 2 uses R3, R8, R15.

| Field                                       | Slot 1 | Slot 2 |
| ------------------------------------------- | ------ | ------ |
| Voice (bits 5-4: 00 none, 01 A, 10 B, 11 C) | R1     | R3     |
| Type (bits 7-6)                             | R1     | R3     |
| Timer predivisor (bits 7-5)                 | R6     | R8     |
| Timer count (bits 7-0)                      | R14    | R15    |

Type values: 00 = SID voice, 01 = DigiDrum, 10 = Sinus SID, 11 = Sync Buzzer.
The effect data is in the volume register of the chosen voice (R8, R9 or
R10):

- SID: VMAX in bits 3-0.
- DigiDrum: sample number in bits 4-0.
- Sync Buzzer: envelope shape in bits 3-0; writing R13 from the timer routine
  restarts the shape.
- Sinus SID: described as "a TAO specific trick to produce sinus waves"
  using a table of 8 volume values per volume level (built with
  `amp = (int)(32767.0*sin(a)*SIDSINPOWER)`, `a = pos*2.0*PI/8.0`, then
  `amp = (amp*vol)/16`). The text does not say which bits carry the volume.
  ST-Sound's decoder passes the low 4 bits of the voice's volume register
  (R8, R9 or R10), the timer frequency and the voice to its Sinus SID start
  routine, which is an empty `TODO` there, so no synthesis of it exists in
  that source. `SIDSINPOWER` is 0.7 in ST-Sound and unused. **Ay_Emul does
  implement it** (see [How Ay_Emul plays the effects](#how-ay_emul-plays-the-effects)).

DigiDrum sample rate: timer frequency as above. If attribute bit 2 is set,
ST-Sound converts each sample byte through its 4-bit volume table when
loading.

## How Ay_Emul plays the effects

Ay_Emul (Sergey Bulba) plays all four YM6 effects through the chip's volume
register of the chosen voice. Per timer tick of the effect (period =
`predivisor x count / 2457600`, in the code's own units), it does the
following, with the effect parameter taken from the voice's volume register
(`la`, `lb` or `lc` = R8, R9, R10):

| Type | Name        | Parameter         | Action on each timer tick                                                   |
| ---: | ----------- | ----------------- | --------------------------------------------------------------------------- |
|    0 | SID voice   | register `and 15` | Toggle the voice's amplitude between the parameter and 0                    |
|    1 | DigiDrum    | register `and 31` | Write the next sample value to the voice's amplitude, until the sample ends |
|    2 | Sinus SID   | register `and 15` | Write `table[parameter][position]` to the amplitude; position cycles 0 to 7 |
|    3 | Sync Buzzer | register `and 15` | Write the parameter to the envelope shape register (restarts the envelope)  |

The Sinus SID table is built as `round(sin(j * 2 * pi / 8) * i / 2 + i / 2)`
for `i` = 0 to 15 (the parameter) and `j` = 0 to 7 (the position), so each
row is an 8-step sine wave of peak-to-peak amplitude `i`, centred at `i / 2`.
For Sync Buzzer the envelope-enable bit of the voice's amplitude register
(bit 4) is kept. A digidrum sample number beyond the number of samples in the
file stops the effect. A DigiDrum that is running also stops when the mixer
register no longer has both the tone and the noise of its voice disabled
(Ay_Emul tests `mixer and 9` for voice A and `mixer and 18` for voice B).

Ay_Emul's author also says that 8-bit samples are converted to 4 bits so they
can be played "only through a sound chip", and that "some of the tricks are
still being used", so its output is not a reference for exact timing.

## `MIX1`, `YMT1`, `YMT2`

Not in Leonard's texts. The OpenCP reader and the ST-Sound loader describe
them. Fields are big-endian.

- `MIX1` ("Atari Remix digit format"): ID(4), `LeOnArD!`(8), attribute,
  sample size, number of mix blocks (each a DWORD); per block: sample start
  (DWORD), sample length (DWORD), repeat count (WORD), replay frequency
  (WORD); then name, author, comment strings, then the sample data.
- `YMT1`/`YMT2`: ID(4), `LeOnArD!`(8), voices (WORD), player rate (WORD),
  music length (DWORD), music loop (DWORD), digidrums (WORD), flags (DWORD);
  then name, author, comment strings, then digidrum data. The loader's own
  comment names the flags "Interlace, signed, 8 bits, etc...". The frame data
  holds, per voice, four bytes: note on, volume, frequency high, frequency
  low; a note-on value of `0xFF` means no note; in the volume byte, bits 0-5
  are the volume and bit 6 is the loop flag. `YMT2` adds, per digidrum, a
  repeat-length WORD and a flag WORD after the size WORD; the top 4 bits of
  the attribute DWORD hold a frequency shift. The exact bit layout of the
  flags is **not given** in any text read.
- `MIX1` per ST-Sound: after the check string, at offset 12: flags (bit 0 =
  signed samples), sample size, number of mix blocks; blocks as above;
  unsigned samples are XORed with `0x80` when loaded.

## What files contain

- **Container.** Packed files are LHA archives of header level 0 with method
  `-lh5-`, whose unpacked data matches the stored CRC-16. Raw (unpacked)
  files exist. So do files with the damaged header described above; unpacked
  by that rule their data also matches the stored CRC-16.
- **Versions.** `YM5!` and `YM6!` are the common ones, `YM3!` and `YM3b` less
  so; `YM2!`, `MIX1`, `YMT1` and `YMT2` are rare. `YM4!` was not met.
- **`YM3b` loop value.** The size is `(unpacked size - 8) / 14` frames. The
  last 4 bytes read as little-endian are below the frame count; read as
  big-endian they are not. So the loop value is **little-endian**.
- **Attribute bits (YM5/YM6).** The values `0x01`, `0x05` and `0x03` occur.
  Bits 3 and above are never set.
- **Additional data size** (offset 32) is always 0.
- **Master clock (YM5/YM6):** 2000000 is the most common, then 1000000;
  1789772 and 1773400 also occur.
- **Player frequency:** 50 mostly; 300, 200, 60 and 56 also occur.
- **After the frame data:** the 4 bytes `End!` almost always follow. In some
  files the marker is missing or cut short (0, 2, 3, 5 or 6 bytes follow), and
  a few have hundreds of bytes of other data after the frames. A reader should
  not require `End!`. No file has less frame data than 16 bytes per frame.
- **YM6 effect types.** All four types occur in YM6 files, Sinus SID
  included; the SID voice (type 0) is by far the most common.

## Unknown or not specified

- Attribute bit meanings: the official page says only "Song attributes".
  The bits come from the mirror and ST-Sound. Bits 3 and above are never set
  in the files seen, and ST-Sound's names for bits 3 and 4 are described
  above.
- YM3 to YM5 in the official source: Leonard's page documents YM6 only.
- Exact timing of Sinus SID (unimplemented in ST-Sound; Ay_Emul's version is
  described above, but its author says some of its choices are simplified).
  The official page describes the effect only as "a little 4bits sample
  producing a sinus wave" and gives no bits; the bits come from the code of
  ST-Sound and Ay_Emul.
- Master clock for YM2!/YM3!/YM3b inside the file (none stored). Ay_Emul's
  help says: "Don't forget to set chip frequency to 2 000 000 Hz for Atari ST
  and to 1 000 000 Hz for Amstrad while listening YM2, YM3 and YM3b files ...
  (these subtypes are not contain data about the frequency)". ST-Sound sets
  2000000 Hz for them, with the code comment "YM at 2Mhz on ATARI ST".
- String character set (none stated).
- Which data selects the fixed sample in `YM2!`; the exact flag bits of
  `YMT*`.

## References

- Arnaud Carré, *YM File format* (YM6), <http://leonard.oxg.free.fr/ymformat.html>,
  Its "Legal notes":
  "YM file format was created for ST-Sound by Arnaud Carré. The file format is
  freeware, so everybody can use, read or produce YM file." That covers use of
  the format, not a licence for the page text; the copy is kept with the
  project owner's approval. Local copy:
  [`documentation/external/leonard.oxg.free.fr - YM File format.html`](../../external/leonard.oxg.free.fr%20-%20YM%20File%20format.html).
- Sergey Bulba, Ay_Emul 3.0, help page `ay_en_fmt_ym.htm` and `Players.pas`,
  <https://github.com/rio-rattenrudel/Ay_Emul> (commit `3d79f4f`): confirms the
  YM2/YM3/YM3b/YM5/YM6 layouts, the `-h0` LHA wrapper, and plays the effects as
  above. "You can use this source code freely, only do references to author
  (Sergey Bulba)." Its help also says YM2 samples are fixed in the player
  (the Mad Max samples), and that unpacked files can be read.
- Mirror of the earlier version (YM3 to YM6), <https://lynn3686.com/YM3456.htm>
  and <https://lynn3686.com/ymformat.html>. "Written by Arnaud Carre". No
  licence statement.
- `ymformat.txt` (Arnaud Carré, YM3/YM4 only, 1996-10-08), copies at
  <https://discmaster.textfiles.com/> (Scene 96 disc) and
  <https://github.com/nguillaumin/ymtool> `documentation/ymformat.txt`. No licence
  statement.
- ST-Sound, <https://github.com/arnaud-carre/StSound>: `Ymload.cpp`,
  `YmMusic.cpp`, `YmMusic.h`, `Ym2149Ex.h`. Licence statements conflict
  (MIT `LICENSE` file, "public domain" in the README, BSD in source
  headers).
- OpenCP `ymtype.cpp` (GPL-2.0-or-later, Stian Skjelstad),
  <https://sources.debian.org/src/ocp/1%3A3.0.1%2Bds-1/playym/ymtype.cpp>:
  used only for `MIX1`/`YMT*` and the LHA fallback.
- VGMPF wiki, <https://www.vgmpf.com/Wiki/index.php?title=YM> (GFDL 1.2):
  confirms the LHA wrapper.

## Emulator Notes

Implemented for playback by Telly Tunes in `src/tunes/formats/ym.cr`
(specs: `spec/tunes/ym_spec.cr`, `spec/tunes/loader_spec.cr`).

| Item                     | What the player does                                                                                                                                                                                                                                                                                                               |
| ------------------------ | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Versions                 | `YM3!`, `YM3b`, `YM5!` and `YM6!`. `YM2!`, `YM4!`, `MIX1`, `YMT1` and `YMT2` are refused with a message that names the version.                                                                                                                                                                                                    |
| Container                | The identifier is looked for first; otherwise an LHA archive is unpacked with the `lha` shard. The format is taken from the content, not the name.                                                                                                                                                                                 |
| Damaged archive header   | The 11 bytes `xx-lh5-xx` and two zeros are read by the rule above (data from `24 + name length` to before the last byte), and the CRC-16 is checked.                                                                                                                                                                               |
| YM3, YM3b clock and rate | 2000000 Hz and 50 Hz, shown as assumed. The file stores neither.                                                                                                                                                                                                                                                                   |
| YM3b loop                | The last four bytes, little-endian, as a frame number.                                                                                                                                                                                                                                                                             |
| YM5, YM6 header          | The `LeOnArD!` check string is required. A chip clock, a player frequency or a frame count that cannot be right is refused.                                                                                                                                                                                                        |
| Frame data               | 16 bytes per frame, interleaved or not. Registers 14 and 15 are not written. A 255 in register 13 is not written.                                                                                                                                                                                                                  |
| Short data               | Bytes the frame count asks for and the file lacks read as 0, and the info list says how many. A missing or cut `End!` is not an error.                                                                                                                                                                                             |
| Loop                     | A loop frame of 0 is no loop; so is one beyond the music.                                                                                                                                                                                                                                                                          |
| Special effects          | Not played. The registers are written as plain values, so effect bits are masked off by the chip, and a voice's volume bits that hold an effect parameter play as a volume. The DigiDrum count is shown. DigiDrum is not played because the conversion of its 8-bit samples to a chip volume is not described in the sources read. |
| Text                     | Shown as ISO-8859-1. Empty text is left out.                                                                                                                                                                                                                                                                                       |
