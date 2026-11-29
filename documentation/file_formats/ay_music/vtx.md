# `.vtx` (Vortex)

AY-3-8910/8912 or YM2149 music stored as register values, one set per
interrupt, with the song information in a text header. Designed by Roman
Scherbakov (V_Soft). The register data is compressed with LHA method 5
(see [lha.md](lha.md)).

**Sources.** The header table comes from `vtx_format.txt` in the libayemu
repository. The byte order, the string reading, the data layout and the
register 13 rule come from the libayemu code (`vtxfile.c`, `ay8912.c`), and
are cross-checked against the Rust `vtx` crate and Ay_Emul's help and code. Where
the sources differ this page says so.

## Header

| Offset |   Size | Type  | Field                                                                 |
| -----: | -----: | ----- | --------------------------------------------------------------------- |
|      0 |      2 | word  | Identifier. ASCII `ay` (`0x7961` as a word) = AY chip, `ym` = YM chip |
|      2 |      1 | byte  | Playing mode. Bits 0-2 = stereo mode (below)                          |
|      3 |      2 | word  | Loop VBL number (0 = start of the song)                               |
|      5 |      4 | dword | AY chip frequency in Hz                                               |
|      9 |      1 | byte  | Player frequency (VBL per second). Standard value 50                  |
|     10 |      2 | word  | Year of composition                                                   |
|     12 |      4 | dword | Size of the unpacked data                                             |
|     16 | 1..255 | str   | Melody name                                                           |
|     ?? | 1..255 | str   | Author name                                                           |
|     ?? | 1..255 | str   | Source program name                                                   |
|     ?? | 1..255 | str   | Musical editor name                                                   |
|     ?? | 1..255 | str   | Comment                                                               |
|     ?? |     ?? | data  | LHA-5 compressed data                                                 |

Offsets are decimal, as printed in the libayemu table.

- The libayemu text states **no byte order**. The libayemu code reads every
  multi-byte field **little-endian** (the first byte read is the low byte),
  and so does the Rust crate.
- libayemu compares the two identifier bytes after lower-casing them, so `AY`
  and `YM` are accepted too. The Rust crate accepts only lower case.
- Strings are zero-terminated. The table says 1..255 bytes and the note below
  it says 1...254 characters. libayemu's string reader holds at most 255
  characters and stops without consuming a terminator if a string is 255 bytes
  or longer.

### Stereo mode (bits 0-2 of byte 2)

| Value | Layout |
| ----: | ------ |
|     0 | Mono   |
|     1 | ABC    |
|     2 | ACB    |
|     3 | BAC    |
|     4 | BCA    |
|     5 | CAB    |
|     6 | CBA    |

The libayemu text defines only bits 0-2. Its code stores the **whole byte
unmasked**, and uses it as an index into a 7-entry name table when printing.
The libayemu player ignores the stored value and always plays ACB. The Rust
crate decodes the whole byte as one of these values. The meaning of bits 3-7
is **unknown**.

### Standard chip frequencies listed

| Platform    |      Hz |
| ----------- | ------: |
| ZX Spectrum | 1773400 |
| Atari       | 2000000 |
| Amstrad CPC | 1000000 |

(libayemu gives them also in hex: `0x001B0F58`, `0x001E8480`, `0x000F4240`.)

## String block and payload

- Five strings in the order above. In libayemu, the compressed data starts
  **immediately after the zero that ends the comment string**: no further
  byte is skipped, and the reader takes every byte to the end of the file as
  the compressed data.
- The Rust crate reads one more byte after the five strings and requires it to
  be `0x00` ("Missing strings block terminator"). Files confirm libayemu: the stream
  starts **immediately after the comment's terminator**, and the extra byte of
  the Rust crate is not present.
- libayemu does not strip any LHA header. `vtx_format.txt` says: "Data
  compressed with LHA type 5. May to pack with LHA.EXE (as YM files), but
  needed to cut header and last zero byte of compressed file. Header of
  LHA-archive file is found at start of file. Its length is value of first
  byte of header plus 2." So the file creator removes the archive header and
  the final zero byte, and the reader gets the bare stream.
- libayemu's decoder uses a history window of `2^13` (its `DICBIT` is 13,
  with the comment "12(-lh4-) or 13(-lh5-)"). See [lha.md](lha.md) for the
  differing window sizes quoted by other sources. In `.vtx` data the
  offset codes are at most 13, so distances stay below 8192 and a decoder with
  a `2^14` window gives the same output.
- After unpacking, "the data block is equivalent to YM3 data block"
  (libayemu text). See [ym.md](ym.md) for YM3.
- **Layout (confirmed in code).** 14 registers per frame, stored
  register-major: register `n` of frame `f` is at offset `n * frames + f`,
  where `frames = unpacked size / 14` (integer division). libayemu does not
  check that the size is a multiple of 14 or that the decoder produced exactly
  that many bytes. The Rust crate does require a multiple of 14.
- **Register 13.** The value `0xFF` means "continue current envelope": the
  libayemu player then leaves the envelope shape and the envelope position
  unchanged. Any other value sets the shape (low 4 bits) and restarts the
  envelope position. The Rust crate documents the same `0xFF` rule.
- Registers 14 and 15 are not part of the data.

## Old VTX files

Ay_Emul's help page says: "Also can be found old version of VTX-files (of
Vortex plug-in older than 2.00 version). Ay_Emul can to play it too." Its
source (`Players.pas`, VTX loader) distinguishes them by the identifier: the
upper-case words `AY` (`0x5941`) and `YM` (`0x4D59`) mark the old form, the
lower-case `ay` and `ym` the current one. For the old form it reads:

| Offset | Size | Field                                       |
| -----: | ---: | ------------------------------------------- |
|      0 |    2 | Identifier `AY` or `YM` (upper case)        |
|      2 |    1 | Mode (stereo, as above)                     |
|      3 |    2 | Loop VBL number                             |
|      5 |    4 | Chip frequency                              |
|      9 |    1 | Player frequency                            |
|     10 |    4 | Size of unpacked data                       |
|     14 |    ? | Title, author (two zero-terminated strings) |
|     ?? |    ? | Compressed data                             |

The old form has no year, no "source program", no "musical editor" and no
comment. Ay_Emul reads the 8 bytes Mode, Loop, ChipFrq and InterFrq, then the
4-byte unpacked size, and skips the year field of the current form.

## Limits stated by Ay_Emul's author

The player frequency is one byte, so values above 255 Hz cannot be stored, and
non-standard rates such as the Pentagon's (about 48.828 Hz) are rounded: "after
rounding, the playback speed will differ slightly from the original". For music
that needs it, the author recommends the YM6 format.

## What files contain

- **Byte order** is little-endian: read that way, the year, the unpacked size
  (a multiple of 14) and the loop frame all make sense.
- **Identifier:** `ay` and `ym` are common. The upper-case `AY` and `YM`
  occur only in the old form.
- **Playing mode:** bits 3-7 are always zero. Stereo mode values 0 to 3 occur
  and none above 3.
- **Chip frequency:** the standard values above are the most common, but
  others occur, for example 1774400, 1750000, 1769658 and 750000.
- **Player frequency:** 50 mostly; 49 and 150 also occur.
- **Start of the compressed data:** immediately after the zero byte of the
  fifth string. Starting one byte later fails.
- **Window:** offset codes of at most 13 are used, so distances stay below
  8192.
- **Old form:** the 4 bytes at offset 10 are the unpacked size (a multiple of
  14), the year word is absent, and only **two** zero-terminated strings
  (title, author) follow, starting at offset 14, before the compressed data.
  This is the "old version of VTX-files (of Vortex plug-in older than 2.00
  version)" that Ay_Emul's help mentions, and Ay_Emul's reader recognises it
  by the upper-case identifier (see [Old VTX files](#old-vtx-files)); libayemu
  would read such files wrongly.
- **Files that do not unpack:** some files made for the BK0011M have a normal
  header and sizes, but their data cannot be unpacked. The cause is unknown.

## Unknown or not specified

- Bits 3-7 of the playing-mode byte (always zero in the files seen, so no
  meaning is known).
- A version field, checksum or length of the compressed data: none exists in
  the table.
- Dates of the libayemu files.

## References

- `vtx_format.txt`, libayemu, <https://github.com/gasman/libayemu>. It names
  Roman Scherbakov (V_Soft) as the designer. No licence or date in the file.
- libayemu code: `src/vtxfile.c`, `src/player.c`, `src/ay8912.c`,
  `src/lh5dec.c` ("extracting lh5 module (c) Haruhiko Okumura (m) Roman
  Scherbakov"), `include/ayemu.h`. The repository is licensed GPL-2.0
  (`COPYING`); `ayemu.h` carries "Copyright (C) 2003-2004 Sashnov Alexander"
  under the GNU Library General Public License, version 2 or later; most
  source files have no licence header. The SourceForge project page lists
  GPLv2 and LGPLv2 (<http://sourceforge.net/projects/libayemu/>).
- Sergey Bulba, Ay_Emul 3.0, help page `ay_en_fmt_vtx.htm` and `Players.pas`,
  <https://github.com/rio-rattenrudel/Ay_Emul> (commit `3d79f4f`). "You can
  use this source code freely, only do references to author (Sergey
  Bulba)." The help page quotes the same field table as libayemu (from the
  Russian `README.TXT` of the format) and adds the old-version note above.
- `vtx` crate 0.16.0, <https://docs.rs/vtx/latest/src/vtx/lib.rs.html>, MIT,
  repository <https://github.com/rustzx/rustzx>.
- Forum thread "Read VTX or AFX or other Raw AY-3-8910?",
  <https://chipmusic.org/forums/post/238797/>: confirms that the header is
  documented and the data layout is not clearly described.

## Emulator Notes

Implemented for playback by Telly Tunes in `src/tunes/formats/vtx.cr`
(specs: `spec/tunes/vtx_spec.cr`).

| Item                     | What the player does                                                                                                                       |
| ------------------------ | ------------------------------------------------------------------------------------------------------------------------------------------ |
| Identifier               | `ay`, `ym`, `AY` and `YM` are accepted. Upper case selects the old form (the rule of Ay_Emul). Mixed case such as `Ay` is refused.         |
| Header checks            | A chip clock or a player frequency of 0, and an unpacked size above 64 MiB, are refused as a damaged header.                               |
| Text                     | Shown as ISO-8859-1, because the file does not state a character set. Empty text is left out, and so is a year of 0.                       |
| Frames                   | `unpacked size / 14` whole frames; a partial frame at the end is ignored.                                                                  |
| Writes                   | Registers 0 to 13 in order at the start of each frame, at `round(frame x clock / rate)` chip clocks. A 255 in register 13 is not written.  |
| Loop                     | The loop frame becomes a time when it is inside the music, and is no loop otherwise.                                                       |
| Chip type, stereo layout | Shown in the info list only. Playback uses the AY chip of the emulator in mono, so the YM2149 differences and the layout are not modelled. |
| Mode bits 3-7            | Not used; the info list says when they are set.                                                                                            |
| Register data that fails | Refused with "cannot be unpacked". Some files made for the BK0011M end up here; the reason is unknown.                                     |
