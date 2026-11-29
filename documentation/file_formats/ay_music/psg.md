# `.psg`

A log of AY-3-8910/8912 register writes, grouped by interrupt (frame). It
holds no code, only the register values to write at each interrupt. Created
by the `x128` ZX Spectrum emulator and the `fMSX` MSX emulator, and by the
`Z80 Stealth` emulator (which Ay_Emul's author recommends, because `x128`
"creates PSG with errors").

**Status of this page: confirmed except where marked.** The header table and
the command bytes come from Ay_Emul's help page and from its source code
(both by the format's best-documented reader, Sergey Bulba), cross-checked
against the RDOSPLAY and X128 excerpts and two other readers. Bytes 6-15 of
the header are documented as unknown by that author.

## Header (16 bytes)

| Offset | Size | Field            | Meaning                                    |
| -----: | ---: | ---------------- | ------------------------------------------ |
|      0 |    3 | identifier       | ASCII `PSG`                                |
|      3 |    1 | marker           | `0x1A` ("End of Text")                     |
|      4 |    1 | version          | Version number                             |
|      5 |    1 | player frequency | Player frequency in Hz, "for versions 10+" |
|      6 |   10 | **unknown**      | "Unknown" in the author's table            |

- The command stream starts at offset 16.
- **Version.** Ay_Emul's reader rejects a version above 10 as unsupported.
  For version 10 it reads byte 5 as the player frequency in Hz (it stores
  the value times 1000, as millihertz). For other versions no frequency is
  read from the file.
- **Older, shorter header.** The RDOSPLAY documentation and "some researching
  of existing PSG-files" describe a header of only the first 4 bytes
  (`PSG` + `0x1A`), with the log starting at offset 4. The `x128` text
  also says old-style files have "no configuration data in the 16 byte
  header". Ay_Emul does not read the 4-byte form; its author says that to
  play or convert such a file one must "add zeros to expand header size to 16
  bytes length", and that you will hear no difference in most cases.
- Nothing is known about what bytes 6-15 may hold.

## Command bytes

After the header, the file is a stream of single bytes and byte pairs:

|          Byte | Following    | Meaning                                                                                                 |
| ------------: | ------------ | ------------------------------------------------------------------------------------------------------- |
| `0x00`-`0x0F` | 1 value byte | AY register number, then the value written to it                                                        |
|        `0xFF` | none         | Marker of the beginning of an interrupt (one frame)                                                     |
|        `0xFE` | 1 byte `n`   | `n * 4` interrupts without any output to the AY. Example: `FE 01 FF` is equivalent to `FF FF FF FF FF`. |
|        `0xFD` | none         | End of music. Introduced in RDOSPLAY, "realized in zxtune123", so Ay_Emul supports it.                  |
| `0x10`-`0xFC` | 1 byte       | "Outing to other MSX devices" (ignored in Ay_Emul): skip the byte and the byte that follows.            |

- The multiplier of `0xFE` is **4**, confirmed by Ay_Emul's code (it skips
  `n * 4` frames) and by its help page. The Ay_Emul timer routine counts
  `0xFF` as one interrupt, `0xFE n` as `n * 4`, and stops at `0xFD`.
- Ay_Emul's reader takes the pair for any byte below `0x10` but acts only on
  registers 0-13; writes to registers 14 and 15 are read and ignored.
- The first frame of a PSG file "commonly has no info about all 14 registers",
  so Ay_Emul resets the chip when it loops, to repeat the sound completely.
- `psgdump.py` has no case for `0xFD` and raises on it; the Python converter
  of SergioFLS stops on it.

### Register value masks applied by Ay_Emul

Ay_Emul keeps only the bits that exist in each register when it applies a
write: register 13 `and 15`; registers 1, 3 and 5 `and 15`; register 6
`and 31`; register 7 `and 63`; registers 8, 9 and 10 `and 31` (bit 4 selects
the envelope). Other registers are stored unmasked. Ay_Emul writes register
13 whenever it appears in a PSG file; the `0xFF` "unchanged" value is a rule
of the `.vtx` and `.ym` register dumps, not described for `.psg`.

## Timing

- The file records order and interrupt boundaries only. Ay_Emul reads the
  player frequency from byte 5 for version 10 and reads none from the file
  otherwise. Neither the chip clock nor the Z80 clock is stored.
- The Python converter of SergioFLS assumes one interrupt = 882 samples, 50 Hz
  at 44100 Hz: an assumption of the converter, not of the format.

## `EPSG` (extended PSG)

A related format created by the `Z80 Stealth` emulator. It adds the time of each
write, so output of digitized samples keeps its Z80 T-state timing. Text from
the Z80 Stealth FAQ, as quoted in Ay_Emul's help:

| Offset | Size | Value                                                                                                          |
| -----: | ---: | -------------------------------------------------------------------------------------------------------------- |
|      0 |    4 | `EPSG`                                                                                                         |
|      4 |    1 | `0x1A` marker                                                                                                  |
|      5 |    1 | Machine type: `0x00` ZX Spectrum 128, `0x01` Pentagon, `0xFF` other machines                                   |
|      6 |    4 | Zero for machine types `0x00` and `0x01`; for other machines, number of Z80 T-states between interrupt markers |
|     10 |    6 | Zeroes                                                                                                         |
|     16 |    1 | AY register number                                                                                             |
|     17 |    1 | Value written to this register                                                                                 |
|     18 |    3 | T-state                                                                                                        |
|    ... |      | More records for the frame                                                                                     |
|     ?? |    5 | `0xFFFFFFFFFF`: interrupt marker                                                                               |

Ay_Emul's code uses 70908 T-states per frame for machine type 0 and 71680 for
type 1, and reads a 4-byte T-state count for type `0xFF`. A record is 5 bytes:
register, value, and a 3-byte T-state.

## `PSG2`

The RDOSPLAY text describes a second format, made from `.psg` by the utility
`PSG2.EXE`: identifier `PSG2` (4 bytes), then records of a 16-bit
`change_map` (bit map of registers changed in this interrupt, `0xFFFF` means
end of music), an 8-bit `map_size` (how many interrupts reuse the same map),
and the changed registers' values, register 0 first. The word's byte order
and the exact bit order of the map are not stated: **unknown**. Ay_Emul does
not support it ("no plans to support it"), and neither does it support the PSG
files of BK (Russian computer) emulators.

## Unknown or not specified

- Bytes 6-15 of the header.
- The meaning of versions other than 10, and the frequency to assume when
  byte 5 is not read.
- The layout of the `PSG2` words.
- Handling of register numbers 14-15 by other readers (Ay_Emul ignores them).

## References

- Sergey Bulba, Ay_Emul 3.0 help page `ay_en_fmt_psg.htm` and source
  (`Players.pas`: `TEPSGRec`, the PSG loader and `PSG_Get_Registers`), in
  <https://github.com/rio-rattenrudel/Ay_Emul> (commit `3d79f4f`, 2025-09-15). Ay_Emul's README says: "You can use this source
  code freely, only do references to author (Sergey Bulba)." Not mirrored in
  [`documentation/external/`](../../external/).
- *Cutted from RDOSPLAY documentation*, `http://sorry.vse.cz/dimension/rdos/rdosplay`
  (as printed in the excerpt), file `RDOSPLAY.txt` in Sergey Bulba's
  `PSGFormat.rar`, <http://bulba.untergrund.net/PSGFormat.rar> (dated
  2001-05-27). Author and licence: none stated.
- *Cutted from x128 Emulator documentation*, file `x128.txt` in the same
  archive. Author and licence: none stated.
- Brinkster page "formats_epsg", archived at
  <https://web.archive.org/web/20010728140044/http://www14.brinkster.com/maxheadroom/ay/formats_epsg.html>
  (read only as a quote inside a gist file).
- SergioFLS, `aypsg2vgm.py`, MIT-style licence,
  <https://gist.github.com/SergioFLS/22cfd7b7fc8d986b8f3164c6d067e305>.
- Fin Tollin, `psgdump.py`, <https://sourceforge.net/p/psgdump/code/ci/master/tree/psgdump.py>
  (no licence stated).
- The AY chip registers are described in
  [`documentation/AY-3-891X.md`](../../AY-3-891X.md) and in the
  [CPCWiki PSG page](../../external/cpcwiki.eu%20-%20PSG.html). That page
  describes the chip, not this file format.

## Emulator Notes

Implemented for playback by Telly Tunes in `src/tunes/formats/psg.cr`
(specs: `spec/tunes/psg_spec.cr`).

| Item                          | What the player does                                                                                                                                       |
| ----------------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Header                        | Requires `PSG` + `0x1A` and 16 bytes. Does not require the version to be 10 or below: a higher version is accepted and shown as "not understood above 10". |
| Player frequency              | Byte 5 for version 10 and above when it is not zero. Otherwise 50 Hz, shown as assumed in the info list.                                                   |
| Chip clock                    | 1773400 Hz (128K Spectrum), always shown as assumed, because the file does not store it.                                                                   |
| Header bytes 6-15             | Not used. When any of them is not zero, the info list says so, as "meaning unknown".                                                                       |
| Time of a write               | The chip clock of the start of its interrupt: `round(frame x clock / rate)`. Writes before an `0xFF` belong to the interrupt that it ends.                 |
| `0xFE n`                      | Adds `n * 4` interrupts; a following `0xFF` adds one more.                                                                                                 |
| End of the music              | At `0xFD`, or at the end of the file. Writes after the last `0xFF` count as one more interrupt.                                                            |
| Registers 14-15, bytes 16-252 | The value byte is skipped and nothing is written. A register byte that ends the file with no value is ignored.                                             |
| Register 13                   | Written whenever it appears. The chip masks the values it stores, as for the emulator.                                                                     |
