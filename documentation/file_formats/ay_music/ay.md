# `.ay` (ZXAYEMUL)

Music file holding Z80 code and data that is run on an emulated Z80 with an
AY-3-8910/8912 attached. It originated on the Amiga (DeliTracker, DeliAY
plug-in) and was designed by Patrik Rak. Used for ZX Spectrum and Amstrad CPC
music. One file can hold several songs.

The layouts below come from the format description in the `ReadMe.txt` of
AYMakeR (which Sergey Bulba copied from the readme of *Micro Speccy*) and are
confirmed by the description in Ay_Emul's help. The two types other than
`EMUL` and the environment values come from the sources named in each
section. Anything not stated is marked **unknown**.

## Byte order and pointers

- All 16-bit and 32-bit values are stored **Motorola order** (high byte
  first), because of the Amiga origin.
- All pointers are **signed 16-bit** values, **relative to the position of the
  pointer itself** in the file (not to the start of the file).
- The word values should always be aligned at 2-byte offsets (a 68000
  limitation of DeliAY).

## File header

| Offset | Size | Field             | Meaning                                                                                                                                              |
| -----: | ---: | ----------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------- |
|      0 |    4 | `FileID`          | ASCII `ZXAY`                                                                                                                                         |
|      4 |    4 | `TypeID`          | ASCII `EMUL` (Z80 code); `AMAD`, `ST11` exist, see below                                                                                             |
|      8 |    1 | `FileVersion`     | Release version of the song file. AYMakeR accepts 0-255.                                                                                             |
|      9 |    1 | `PlayerVersion`   | Required player version (below)                                                                                                                      |
|     10 |    2 | `PSpecialPlayer`  | Relative pointer, for tunes with a "custom player" in m68k assembly. Only one AY file of this kind is known to exist, so it "can be simply ignored". |
|     12 |    2 | `PAuthor`         | Relative pointer to the Author string                                                                                                                |
|     14 |    2 | `PMisc`           | Relative pointer to the Misc string                                                                                                                  |
|     16 |    1 | `NumOfSongs`      | Number of songs, **decreased by 1**                                                                                                                  |
|     17 |    1 | `FirstSong`       | First song to play, **decreased by 1**                                                                                                               |
|     18 |    2 | `PSongsStructure` | Relative pointer to the song structure array                                                                                                         |

`Author` and `Misc` are NT strings (NUL-terminated). There is one `Author`
and one `Misc` string for the whole file. The AYMakeR readme also describes
a `Ripper` text that is "simply put" into the file; it names no field for it
and says it is visible only in a text or hex viewer: **where it is stored is
unknown**.

### `PlayerVersion` values

| Value | Description                                                                     |
| ----: | ------------------------------------------------------------------------------- |
|     0 | Use zero if you do not know which player version you need                       |
|     1 | Initial player version                                                          |
|     2 | The first 256 bytes are filled with `0xC9` (`RET`), not just the last init byte |
|     3 | PC rewrite, different Z80 init routine, full Z80 emulation, supports 48K tunes  |

The source says "all other player versions" are described by this list and
gives no meaning to values above 3: **unknown**.

## Song structure array

Repeated `NumOfSongs + 1` times, starting at `PSongsStructure`:

| Offset | Size | Field       | Meaning                                       |
| -----: | ---: | ----------- | --------------------------------------------- |
|      0 |    2 | `PSongName` | Relative pointer to the song name (NT string) |
|      2 |    2 | `PSongData` | Relative pointer to the song data             |

## Song data (`TypeID` = `EMUL`)

| Offset | Size | Field        | Meaning                                                   |
| -----: | ---: | ------------ | --------------------------------------------------------- |
|      0 |    1 | `AChan`      | Amiga channel playing AY channel A                        |
|      1 |    1 | `BChan`      | Amiga channel playing AY channel B                        |
|      2 |    1 | `CChan`      | Amiga channel playing AY channel C                        |
|      3 |    1 | `Noise`      | Amiga channel playing noise                               |
|      4 |    2 | `SongLength` | Duration in 1/50 s. **Zero = length unknown (infinite).** |
|      6 |    2 | `FadeLength` | Duration of the volume fade after the end, in 1/50 s      |
|      8 |    1 | `HiReg`      | High byte of the common registers                         |
|      9 |    1 | `LoReg`      | Low byte of the common registers                          |
|     10 |    2 | `PPoints`    | Relative pointer to the points data                       |
|     12 |    2 | `PAddresses` | Relative pointer to the blocks data                       |

- The four channel bytes are "any permutation of 0,1,2,3"; the most common is
  `0,1,2,3`. They are about Amiga output only.
- `HiReg` and `LoReg` apply to all of `AF`, `AF'`, `HL`, `HL'`, `DE`, `DE'`,
  `BC`, `BC'`, `IX` and `IY`.

### Points data

| Offset | Size | Field   | Meaning                                                                                |
| -----: | ---: | ------- | -------------------------------------------------------------------------------------- |
|      0 |    2 | `Stack` | Value for `SP`                                                                         |
|      2 |    2 | `Init`  | Address of the initialization routine. 0 = the first block's load address (see below). |
|      4 |    2 | `Inter` | Address of the interrupt routine. 0 = none.                                            |

### Blocks data

A sequence of 6-byte records, ended by a zero word:

| Offset | Size | Field     | Meaning                                                                      |
| -----: | ---: | --------- | ---------------------------------------------------------------------------- |
|      0 |    2 | `Address` | Load address in Z80 memory. Zero ends the list, so a block cannot load at 0. |
|      2 |    2 | `Length`  | Block length                                                                 |
|      4 |    2 | `Offset`  | Signed offset, relative to this field's position, to the block data          |
|    ... |      |           | next record                                                                  |
|    end |    2 | `0x0000`  | End of blocks data                                                           |

Size clamping, as stated in the source:

- If `Address + Length > 65536`, DeliAY reduces the length to make it exactly
  65536.
- If `position of the offset field + Offset + Length > file size`, Micro
  Speccy and AYPlay reduce the length to the end of the file. The source calls
  such a file broken, and says there are "many" of them.

## How a version-3 player starts a song

As written in the source (Micro Speccy readme):

1. Fill `0x0000-0x00FF` with `0xC9`.
2. Fill `0x0100-0x3FFF` with `0xFF`.
3. Fill `0x4000-0xFFFF` with `0x00`.
4. Put `0xFB` (`EI`) at `0x0038`.
5. If `Init` is 0, use the address of the first `CALL` instruction of the
   first block in its place (steps 6 and 7).
6. If `Inter` is 0, put this player at address 0:

   ```text
          DI
          CALL INIT
   LOOP:  IM 2
          EI
          HALT
          JR LOOP
   ```

7. If `Inter` is not 0, put this player at address 0:

   ```text
          DI
          CALL INIT
   LOOP:  IM 1
          EI
          HALT
          CALL INTERRUPT
          JR LOOP
   ```

8. Load all blocks of the song.
9. Load all common low registers (including `AF`) with `LoReg`.
10. Load all common high registers with `HiReg`.
11. Load `I` with 3 (the player version).
12. Load `SP` with `Stack`.
13. Load `PC` with 0.
14. Disable interrupts and set interrupt mode 0.
15. Emulate a reset of the AY chip.
16. Start Z80 emulation.

A block may overwrite this standard player, so a tune can ship its own
player at `Init` or at address 1.

## Environment as emulated by reference players

None of this is in the format text. It is read from the source code of two
players, and where they differ both values are given.

| Item                                  | Game_Music_Emu (`Ay_Emu.cpp`) | aylet 0.5 (`main.c`, `z80.c`) |
| ------------------------------------- | ----------------------------- | ----------------------------- |
| ZX Spectrum Z80 clock                 | 3546900 Hz                    | `3546900/50` states per frame |
| CPC Z80 clock                         | 2000000 Hz                    | `4000000/50` states per frame |
| Interrupt rate                        | 50 Hz                         | 50 Hz                         |
| T-states per frame (ZX)               | 70938 (computed)              | 70938                         |
| Interrupt pulse length                | none: instant                 | none                          |
| Pending interrupt while `IFF1` is off | dropped                       | held until `IFF1` is on       |

- **AY clock.** Neither source read has an AY clock constant. In
  Game_Music_Emu the tone period is the register value times 16 on the
  emulated clock, so the AY runs at the machine clock with the /16 divider
  built in. This is inferred from the code, not stated. aylet's `sound.c` sets
  `AY_CLOCK` to 1773400 Hz for the ZX Spectrum and `AY_CLOCK_CPC` to 1000000 Hz.
- **ZX ports.** Game_Music_Emu matches the address with bit 8 ignored: select
  at `0xFFFD`, write at `0xBFFD`. aylet matches those exact ports first and
  falls back to a mask on the high byte (`(h & 0xC0) == 0xC0` select,
  `== 0x80` write), with a comment that "unlike a real speccy" exact matches
  are needed.
- **CPC ports.** Latch at a port whose high byte is `0xF4`; control at
  `0xF6`: data bits `0xC0` select register `latch & 15`, `0x80` write the
  latch to the selected register. Both players check only the high byte.
- **Reads.** All ports read `0xFF` in both players, including `0xFFFD`.
  Game_Music_Emu notes other values "break some beeper tunes".
- **Beeper.** Port `0xFE` bit 4 drives a beeper in both players, with no
  check of `PlayerVersion`. Game_Music_Emu ignores it in CPC mode.
- **Beeper level.** The two players disagree. Game_Music_Emu swings the beeper
  by `amp_range * 0.65` against a full-volume AY channel of `amp_range`, so the
  beeper is 0.65 of one channel. aylet's `sound.c` swings it between
  `-40*256` and `40*256` against a full-volume channel of `28*256`, so the
  beeper is about 2.86 times one channel, with the comment "maybe not - that
  makes beeper stuff annoyingly loud".
- **ZX or CPC.** Neither player reads `PlayerVersion` or the addresses. Both
  decide from port use: the first `0xFFFD`/`0xBFFD`/`0xFE` access selects ZX,
  the first `0xF4`/`0xF6` access (before any ZX access) selects CPC.
- **Start-up.** Both fill memory as listed in the previous section (`0xC9`,
  `0xFF`, `0x00`, `EI` at `0x38`), take `Init` = 0 to mean the first block's
  address, set `SP` from `Stack`, set `A,B,D,H` = `HiReg` and
  `F,C,E,L` = `LoReg`, and copy them to the alternate set; `IX` and `IY`
  take the `HL` value. Both put the same start code at address 0.
- **Block size.** Game_Music_Emu clamps to 64 KiB first, then to the end of
  the file; aylet clamps to the end of the file first, then to 64 KiB, and
  skips a block whose offset is outside the file.
- **`SongLength` and `FadeLength`.** Game_Music_Emu converts `SongLength` to
  milliseconds (frames x 20) and does not read `FadeLength`; length 0 gets
  no special case. aylet does not use the file's two fields: it stops
  after a fixed 180 s by default, with a 10 s fade, both set by options.

## Other `TypeID` values (Ay_Emul's help)

Ay_Emul's help page lists three types for the 4 bytes at offset 4: `EMUL` (Z80
CPU emulation), `AMAD` ("analog of FXM") and `ST11` ("ST1 container"). It says
the header size is 20 bytes, that the order of records is not fixed but "first
record must be header", and that all types may hold several tunes.

`AMAD` song data (offsets from the start of the song data record):

| Offset | Size | Field        | Meaning                                                                                            |
| -----: | ---: | ------------ | -------------------------------------------------------------------------------------------------- |
|      0 |    2 | AllocAddress | Allocation address of the data block in Spectrum memory                                            |
|      2 |    1 | Andsix       | Must be 31 or 15; corrects the noise value (some players use 5 bits of the noise register, some 4) |
|      3 |    1 | Loops        | Number of loops                                                                                    |
|      4 |    2 | LoopLen      | Length of one loop in interrupts                                                                   |
|      6 |    2 | FadeOffset   | Precise fade specification (unused in Ay_Emul)                                                     |
|      8 |    2 | FadeLen      | How long to fade (unused in Ay_Emul)                                                               |
|     10 |    1 | AChan        | As for `EMUL`                                                                                      |
|     11 |    1 | BChan        | As for `EMUL`                                                                                      |
|     12 |    1 | CChan        | As for `EMUL`                                                                                      |
|     13 |    1 | Noise        | As for `EMUL`                                                                                      |
|     14 |    ? | ZXData       | Original data block of a ZX Spectrum program, see the FXM format                                   |

`ST11` song data: the four channel bytes as for `EMUL`, then 4 bytes
"Unknown" (usually `0,0,0,50`, but `0,0,0,255` in one file), then `ZXData`,
the original data block of a ZX Spectrum program (see the ST1 format). The
help gives no more detail; the FXM and ST1 layouts are not covered here.

## Environment as chosen by Ay_Emul

The same help page says that the specification "standardizes no one" of the
timing parameters, and that Ay_Emul uses a Z80 frequency of **3494400 Hz** and
**69888 T-states between interrupts** (69888 / 3494400 = 1/50 s). It reads
a zero `SongLength` ("infinite") as 15000 interrupts, and plays version 3. The
help also lists "flaws" of the format: the vague "1/50 of second", no way to
load a block at address 0, and only a 48K memory model.

## What files contain

- The special player pointer is always 0.
- The four channel bytes are always a permutation of 0, 1, 2 and 3.
- Player versions 0 to 3 occur, and no higher value. File versions above 2
  are rare.
- Files of several songs are common. A `SongLength` of 0, an `Init` of 0 and
  an `Interrupt` of 0 all occur.
- Some files have a block whose data runs past the end of the file, so the
  clamping rules are needed. No block runs past 64 KiB.
- Pointers lie inside the file and block lists end with the zero word, as the
  layout says.

## Unknown or not specified

- The format text states no interrupt timing beyond "1/50 s" units for
  `SongLength` and `FadeLength`. The Z80 clock, the interrupt period, the
  length of the interrupt pulse, and the AY chip's ports and clock are
  **not stated** by it. Reference players give them; see the two
  "Environment" sections above.
- The `AMAD` and `ST11` types are documented only in outline (see above).
- Behaviour of `Init` pointing outside the loaded blocks: not described.
- Character set of the strings: not stated.
- How the Amstrad CPC variant differs from the ZX Spectrum one (the project
  site says files come from both): not described in the source read.

## References

- Game_Music_Emu `gme/Ay_Emu.cpp`, `Ay_Apu.cpp`, Shay Green, 2006, LGPL 2.1 or
  later, <https://github.com/libgme/game-music-emu>.
- Sergey Bulba, Ay_Emul 3.0, help page `ay_en_fmt_ay.htm`,
  <https://github.com/rio-rattenrudel/Ay_Emul> (commit `3d79f4f`). It agrees with
  the AYMakeR text on the header, song, points and blocks layouts, the
  integrity rules and the start-up steps, and adds the types and the
  environment values above. "You can use this source code freely, only do
  references to author (Sergey Bulba)."
- aylet 0.5, Russell Marks and Ian Collier, GPL 2 or later,
  <https://sources.debian.org/src/aylet/0.5-3/> (`main.c`, `z80.c`,
  `sound.c`, `README`).
- Sergey Bulba, *AYMakeR* `ReadMe.txt`, 2 September 2001, in
  [AYMakeR.zip](https://worldofspectrum.org/projectay/downloads/AYMakeR.zip)
  (linked from <https://worldofspectrum.org/projectay/tech.htm>). Contains the
  "AY-file specifications" section quoted above. The readme says the specs
  are "text from readme.txt of Micro Speccy" and thanks Patrik Rak. No
  redistribution statement covers the text itself, so it is not mirrored in
  [`documentation/external/`](../../external/).
- James McKay, *AYPLAY V0.2*, 14/08/1998, `AYPLAY.TXT`: confirms that
  `ZXAYEMUL` are the first 8 bytes of the file and credits Patrik Rak as
  author of the format.
- The AY-3-8910/8912 chip is described in
  [`documentation/AY-3-891X.md`](../../AY-3-891X.md).
- Not reached (HTTP 403): `documentation.help/AY-3-8910.12-ZX-Spectrum`
  (the AY_Emul author's documentation).

## Emulator Notes

Implemented for playback by Telly Tunes in `src/tunes/formats/ay.cr`
(specs: `spec/tunes/ay_spec.cr`). The AY file is run on the emulator's own Z80
with a flat 64 KiB of RAM and no ROM, and the writes it makes to the AY chip are
recorded with their T-states.

| Item                       | What the player does                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                 |
| -------------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Type                       | Only `EMUL`. `AMAD` and `ST11` are refused with a message that names the type.                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                       |
| Start-up                   | The 16 steps above: memory fill, EI at 0x38, the player at 0, blocks loaded (a block may overwrite the player), `HiReg`/`LoReg`, `I` = 3, `SP`, `PC` = 0, interrupts off, IM 0.                                                                                                                                                                                                                                                                                                                                                                                                                                      |
| Block clamping             | A length is cut to the 64 KiB of memory and to the end of the file; a block whose data starts outside the file is skipped.                                                                                                                                                                                                                                                                                                                                                                                                                                                                                           |
| Init of 0                  | The address of the first block.                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                      |
| Interrupts                 | One per frame, at the end of each frame, raised for 32 T-states (the time of the ULA signal). A maskable interrupt that arrives while interrupts are disabled is lost. The data bus value is 0xFF, so IM 2 jumps through the vector at `I * 256 + 0xFF`.                                                                                                                                                                                                                                                                                                                                                             |
| Time of a halted CPU       | A halted CPU waits for the next interrupt, so the clock jumps to it.                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                 |
| Machine                    | A ZX Spectrum, unless the first AY port used is a CPC one (`0xF4xx` or `0xF6xx`). The song is then run again with CPC timing from the start. The info list shows the machine as assumed.                                                                                                                                                                                                                                                                                                                                                                                                                             |
| Clocks (not in the format) | ZX: Z80 3546900 Hz, AY 1773450 Hz (half), 70938 T-states per frame. CPC: Z80 4 MHz, AY 1 MHz, 80000 T-states per frame. The values of the reference players; shown as assumed.                                                                                                                                                                                                                                                                                                                                                                                                                                       |
| ZX ports                   | Low byte `0xFD`; high byte with its top two bits `11` select a register, `10` write it. Port `0xFE` marks the machine, and the changes of its bit 4 drive the beeper.                                                                                                                                                                                                                                                                                                                                                                                                                                                |
| CPC ports                  | High byte `0xF4` sets the latch; `0xF6` with data bits `11` selects register `latch & 15`, with `10` writes the latch to it.                                                                                                                                                                                                                                                                                                                                                                                                                                                                                         |
| Registers 14 and 15        | Not recorded.                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                        |
| Reads                      | Every port reads 0xFF.                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                               |
| Length                     | `SongLength` frames of 1/50 s. A length of 0 (unknown) is cut after 3 minutes and shown as assumed. The fade is shown and not played.                                                                                                                                                                                                                                                                                                                                                                                                                                                                                |
| Beeper                     | Played. Each change of bit 4 is kept at its T-state, rounded to the chip clock. The level is the emulator's (±0.3, where one AY channel at full volume is 0.15): the reference players disagree, so how loud the beeper is next to the AY is unknown. Each sample is the level averaged over its time, then the emulator's high-pass filter removes the constant part. No memory contention: the flat 64 KiB has no ULA. The beeper has its own scope, with mute and solo; the info list counts the changes, and the piano roll shows notes worked out from their timing ([`telly-tunes.md`](../../telly-tunes.md)). |
| Songs                      | The first song the file names, or the one asked for (`telly-tunes --song N`, from 1).                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                |
| Speed                      | The song is run to its end when loaded. A tune that keeps the CPU busy (a beeper tune) takes seconds.                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                |
