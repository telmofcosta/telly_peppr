# .szx Save State Format (Spectaculator)

SZX is the modern Spectrum save-state format introduced by Spectaculator. It
uses a chunk-based structure similar to IFF/RIFF: a fixed 8-byte file header
followed by an arbitrary sequence of typed chunks. Unknown chunks are skipped,
making the format forward-compatible. SZX handles all machine variants
cleanly and supports optional zlib compression on RAM pages.

## File Header (8 bytes)

| Offset | Size | Field                                     |
| ------ | ---- | ----------------------------------------- |
| 0-3    | 4    | Magic: `ZXST` (bytes 0x5A 0x58 0x53 0x54) |
| 4      | 1    | Major version (currently 1)               |
| 5      | 1    | Minor version (currently 4)               |
| 6      | 1    | Machine ID (see table below)              |
| 7      | 1    | Flags (bit 0: 1 = external SZX)           |

### Machine IDs

The full ZXST machine ID range:

| Value | Machine                       |
| ----- | ----------------------------- |
| 0     | Spectrum 16K                  |
| 1     | Spectrum 48K                  |
| 2     | Spectrum 128K                 |
| 3     | +2 (grey) - same as 128K      |
| 4     | +2A (black, +3 architecture)  |
| 5     | +3                            |
| 6     | +3e (homebrew/expanded +3)    |
| 7     | Pentagon 128                  |
| 8     | Timex TC2048                  |
| 9     | Timex TC2068                  |
| 10    | Scorpion ZS-256               |
| 11    | Spectrum SE                   |
| 12    | Timex TS2068                  |
| 13    | Pentagon 512                  |
| 14    | Pentagon 1024                 |
| 15    | Spectrum 48K NTSC             |
| 16    | Spectrum 128KE (Spanish 128K) |

## Chunk Structure

Each chunk immediately follows the previous one. There is no alignment padding
between chunks.

| Offset | Size | Field                                              |
| ------ | ---- | -------------------------------------------------- |
| 0-3    | 4    | Chunk ID (4 ASCII characters, e.g. `Z80R`, `RAMP`) |
| 4-7    | 4    | Data length N (32-bit little-endian)               |
| 8+     | N    | Chunk data                                         |

Chunks may appear in any order. Unknown chunk IDs are silently skipped by
advancing `N` bytes past the header.

## Z80R Chunk - CPU Registers

Contains the full Z80 register state at the moment the snapshot was taken.

| Offset | Size | Field                                                 |
| ------ | ---- | ----------------------------------------------------- |
| 0      | 1    | F register                                            |
| 1      | 1    | A register                                            |
| 2-3    | 2    | BC (little-endian)                                    |
| 4-5    | 2    | DE                                                    |
| 6-7    | 2    | HL                                                    |
| 8      | 1    | F′ (shadow)                                           |
| 9      | 1    | A′ (shadow)                                           |
| 10-11  | 2    | BC′ (shadow)                                          |
| 12-13  | 2    | DE′ (shadow)                                          |
| 14-15  | 2    | HL′ (shadow)                                          |
| 16-17  | 2    | IX                                                    |
| 18-19  | 2    | IY                                                    |
| 20-21  | 2    | SP                                                    |
| 22-23  | 2    | PC                                                    |
| 24     | 1    | I register                                            |
| 25     | 1    | R register                                            |
| 26     | 1    | IFF1 (0 = disabled)                                   |
| 27     | 1    | IFF2                                                  |
| 28     | 1    | Interrupt mode (0, 1, or 2)                           |
| 29-32  | 4    | T-state counter (UInt32, little-endian)               |
| 33     | 1    | T-states left for a held interrupt request (0 = none) |
| 34     | 1    | Flags (bit 0: last opcode was EI, bit 1: HALTED)      |
| 35-36  | 2    | WZ / MEMPTR register                                  |

The chunk is 37 bytes long.

The T-state counter records the position within the current frame when the
snapshot was taken, enabling mid-frame resume.

## SPCR Chunk - Spectrum State

Holds the ULA and memory paging state.

| Offset | Size | Field                                                    |
| ------ | ---- | -------------------------------------------------------- |
| 0      | 1    | Border colour (0-7)                                      |
| 1      | 1    | Last value written to port 0x7FFD (128K paging; 48K = 0) |
| 2      | 1    | Last value written to port 0x1FFD (+2A/+3 extra paging)  |
| 3      | 1    | Last value written to port 0xFE (bits 3-7 used)          |
| 4-7    | 4    | Reserved (zero)                                          |

The chunk is 8 bytes long. For 48K machines, bytes 1-2 are zero. Saving
writes 0 in byte 3.

## RAMP Chunk - RAM Page

One RAMP chunk per 16 KB RAM page.

| Offset | Size | Field                                           |
| ------ | ---- | ----------------------------------------------- |
| 0-1    | 2    | Flags (bit 0: 1 = page data is zlib compressed) |
| 2      | 1    | Page number (see mapping tables below)          |
| 3+     | N    | Page data (raw 16384 bytes, or zlib stream)     |

If the compressed flag is set, bytes starting at offset 3 are a zlib-compressed
stream that inflates to exactly 16384 bytes. If uncompressed, exactly 16384
raw bytes follow.

### 48K Page Mapping

| Page | Address range |
| ---- | ------------- |
| 5    | 0x4000-0x7FFF |
| 2    | 0x8000-0xBFFF |
| 0    | 0xC000-0xFFFF |

A complete 48K SZX includes exactly these three RAMP chunks.

### 128K Page Mapping

Pages 0-7 map directly to the eight 16 KB RAM banks. All eight pages must be
present in a complete 128K SZX. The currently paged configuration is stored
in the SPCR chunk (port 0x7FFD byte).

## AY Chunk - AY-3-8912 Sound Chip (128K machines)

The chunk ID is the four bytes `41 59 00 00` ("AY" followed by two NULs).

| Offset | Size | Field                                              |
| ------ | ---- | -------------------------------------------------- |
| 0      | 1    | Flags (bit 0: Fuller Box, bit 1: Melodik on a 48K) |
| 1      | 1    | Currently selected register index                  |
| 2-17   | 16   | Register values R0-R15                             |

The chunk is 18 bytes long. It is present in 128K, +2, +2A, +3 and Pentagon
SZX files and absent in 48K files. Saving writes 0 in the flags byte.

## References

- Spectaculator SZX specification v1.4 - the canonical source for chunk
  definitions. Obtainable from the Spectaculator homepage.
- Chunk lengths, field offsets and machine IDs cross-checked against
  libspectrum's `szx.c` (SZX 1.5).

## Emulator Notes

This emulator supports both **loading and saving** `.szx` files for the 48K,
128K, +2 (grey), +2A (black), +3, and Pentagon 128 machines - machine IDs
1, 2, 3, 4, 5, and 7 in the table above. Other IDs (16K, +3e, Pentagon
512/1024, Timex, Scorpion, SE, NTSC, 128KE) are not loaded.

A chunk header or chunk body that runs past the end of the file is an error,
and so is a Z80R chunk that is not 37 bytes, an SPCR chunk that is not 8
bytes or an AY chunk that is not 18 bytes. RAMP pages 8 and above, which only
machines with more than 128 KB of RAM use, are ignored.

Chunk support matrix:

| Chunk                     | Load    | Save                   |
| ------------------------- | ------- | ---------------------- |
| Z80R                      | ✓       | ✓                      |
| SPCR                      | ✓       | ✓                      |
| RAMP (uncompressed)       | ✓       | ✓                      |
| RAMP (zlib)               | ✓       | ✓                      |
| AY                        | ✓       | ✓                      |
| Unknown chunks            | skipped | not written            |

The EI and HALTED flags (Z80R byte 34, bits 0 and 1) are read from version 1.1
on, and WZ / MEMPTR (bytes 35-36) from version 1.4 on. Saving writes them from
the CPU state, as version 1.4. The
EI flag keeps the one-instruction delay before an interrupt is accepted after
`EI`. Saving writes 0 for the held-interrupt counter. Flags bit 2, which some
emulators set for "last instruction changed F", is neither read nor written.

Loader / saver: `src/spectrum/snapshot/szxfile.cr`.
