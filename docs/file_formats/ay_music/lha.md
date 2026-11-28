# LHA (`.lzh`) container and the `-lh5-` method

`.ym` files are LHA archives, and `.vtx` files carry a bare `-lh5-` stream.
This page describes what both need: the archive header and the `-lh5-`
decompressor. It is not a complete LHA reference; compression methods other
than `-lh5-` are only named.

**Sources.** Header layouts and the decompressor follow the code of
**lhasa** (Simon Howard, ISC licence), read from
`lib/lha_file_header.c`, `lib/lh_new_decoder.c`, `lib/tree_decode.c`,
`lib/bit_stream_reader.c`, `lib/lh5_decoder.c`, `lib/ext_header.c`,
`lib/crc16.c`. The older text *LhA V1.32 Application Info* (Stefan Boberg,
1991-92, an early and, as it says, incomplete document) and the Kaitai Struct
`lzh` description (CC0-1.0) cross-check the level 0 and 2 headers.

## Byte order

All multi-byte fields are **little-endian** ("Intel format").

## Archive layout

A sequence of records, each a header followed by the compressed data. The
archive ends with a single zero byte after the last data byte (Boberg).
lhasa reads the first 22 bytes of a record and takes the header level from
byte 20.

### Fields shared by all levels

| Offset | Size | Field                                                                |
| -----: | ---: | -------------------------------------------------------------------- |
|      2 |    5 | Method, e.g. `-lh5-`                                                 |
|      7 |    4 | Compressed size                                                      |
|     11 |    4 | Uncompressed size                                                    |
|     15 |    4 | Timestamp: MS-DOS date/time (levels 0, 1) or Unix time (levels 2, 3) |
|     19 |    1 | File attribute (Boberg, level 0 and 1; lhasa does not read it)       |
|     20 |    1 | Header level                                                         |

MS-DOS timestamp bits (Boberg): 31-25 year minus 1980, 24-21 month, 20-16
day, 15-11 hour, 10-5 minute, 4-0 seconds divided by 2.

### Level 0

| Offset | Size | Field                                                                                |
| -----: | ---: | ------------------------------------------------------------------------------------ |
|      0 |    1 | Header length (bytes after this field and the checksum; total header = value + 2)    |
|      1 |    1 | Header checksum: sum of the bytes from offset 2 to the end of the header, modulo 256 |
|  2..20 |      | Shared fields above                                                                  |
|     21 |    1 | Filename length `L`                                                                  |
|     22 |  `L` | Filename (`\` converted to `/` by lhasa)                                             |
| 22+`L` |    2 | CRC-16 of the uncompressed data                                                      |

Bytes after the CRC may hold OS-specific data (Unix, OS-9/68k); lhasa reads
them only for those OS types. The OS is unknown at level 0.

### Level 1

As level 0, then after the CRC: 1 byte host OS type (at `24 + L`), then a
chain of extended headers. The compressed-size field includes the length of
all extended headers (lhasa subtracts them). Each extended header's last two
bytes give the size of the next one; zero ends the chain.

### Level 2

| Offset | Size | Field                                  |
| -----: | ---: | -------------------------------------- |
|      0 |    2 | Total header length (at least 26)      |
|  2..18 |      | Method, sizes, Unix timestamp          |
|     21 |    2 | CRC-16 of the uncompressed data        |
|     23 |    1 | OS type                                |
|     24 |      | Extended headers, 16-bit length fields |

lhasa notes that LHA for OS-9/68k writes the length of the remainder of the
header here instead of the total length.

### Level 3

| Offset | Size | Field                                  |
| -----: | ---: | -------------------------------------- |
|      0 |    2 | Word size, must be 4                   |
|  2..18 |      | Method, sizes, Unix timestamp          |
|     21 |    2 | CRC-16                                 |
|     23 |    1 | OS type                                |
|     24 |    4 | Total header length (at most 1 MiB)    |
|     28 |      | Extended headers, 32-bit length fields |

### Extended headers

Each is: length (2 bytes; 4 bytes at level 3; the length includes itself),
type (1 byte), data. Length zero ends the chain.

|   Type | Content                                                                  |
| -----: | ------------------------------------------------------------------------ |
| `0x00` | Common: 16-bit CRC of the whole header (computed with this field zeroed) |
| `0x01` | Filename                                                                 |
| `0x02` | Directory path; `0xFF` is the separator                                  |
| `0x39` | Multi-disc (no description in lhasa)                                     |
| `0x3F` | Comment (no description in lhasa)                                        |
| `0x41` | Three 64-bit Windows FILETIME values: creation, modification, access     |
| `0x42` | Two 64-bit values: compressed size, uncompressed size                    |
| `0x50` | Unix permissions (16 bits)                                               |
| `0x51` | Unix gid then uid (16 bits each)                                         |
| `0x52` | Unix group name                                                          |
| `0x53` | Unix user name                                                           |
| `0x54` | Unix modification time (32 bits)                                         |
| `0xCC` | OS-9 (permissions at data offset 7; the rest is not understood)          |

### Methods named

`-lh0-` stored; `-lh1-` (an older method, not described here);
`-lh4-`/`-lh5-`/`-lh6-`/`-lh7-` (the "new-style" family of this page); also `-lz4-`, `-lz5-`, `-lzs-`, `-lhx-`, `-lk7-`,
`-pm0-`, `-pm1-`, `-pm2-` in lhasa. Only `-lh5-` is described below.

### CRC-16

Table-driven, reflected, initial value 0, no final XOR:
`crc = (crc >> 8) ^ table[(crc ^ byte) & 0xFF]`. Boberg names the table
polynomial `0xA001`; the first lhasa table entries (`0x0000, 0xC0C1, 0xC181,
0x0140`) agree with that.

## `-lh5-` decompression

LZ77 with block-wise static Huffman codes. History (ring buffer) size is
**2^14 = 16384 bytes** (lhasa `HISTORY_BITS` 14). Boberg's early text says
"8192 bytes window", and libayemu's decoder (derived from Okumura's code)
defines `DICBIT` as 13, which is 8192; this **conflicts** with lhasa. No
source states whether the difference changes the decoded output. In `.vtx`
data no offset needs more than 13 bits, so both window sizes give the same
output for it. The ring buffer starts filled with
spaces (`0x20`), and the position starts at 0.

### Bit reading

**MSB first.** The next bit is the top bit of the current byte. Reads past the
end of the stream fail.

### Stream structure

The stream is a series of blocks. A block starts with:

1. 16 bits: number of commands in the block.
2. The temporary code table (below).
3. The literal/length code table (below).
4. The offset code table (below).
5. The commands.

### `read_length_value`

Used for all code length lists: read 3 bits `len`. If `len == 7`, keep reading
single bits, adding 1 to `len` for each `1`, until a `0`.

### Temporary table

- `n` = 5 bits. If `n == 0`: read 5 bits `c`; the table decodes to the single
  symbol `c` (no bits consumed per use).
- Otherwise (`n` clamped to 31): read `n` code lengths with `read_length_value`.
  After the **third** length (index 2), read 2 bits `k` and set the next `k`
  lengths to 0. lhasa says "Not sure of the reason for this".

### Literal/length table (510 symbols)

- `n` = 9 bits. If `n == 0`: read 9 bits `c`; single symbol `c`.
- Otherwise (`n` clamped to 510): fill lengths by decoding symbols `t` with the
  temporary table, in a loop until `n` entries are set:
  - `t == 0`: skip 1 entry (length 0).
  - `t == 1`: read 4 bits, skip that value + 3 entries.
  - `t == 2`: read 9 bits, skip that value + 20 entries.
  - `t > 2`: the entry's length is `t - 2`.

### Offset table

`OFFSET_BITS` is 4 for `-lh5-`.

- `n` = `OFFSET_BITS` bits. If `n == 0`: read `OFFSET_BITS` bits `c`; single
  symbol `c`.
- Otherwise (`n` clamped to 15): read `n` lengths with `read_length_value`
  (no skip codes).

### Building a code from lengths

Lengths of 0 mean "unused". Codes are assigned **shortest first**, and within
one length in **increasing symbol order** (a canonical assignment). lhasa
builds a binary tree level by level: for length 1, 2, 3, ..., each pending slot
is expanded to two children, then every symbol with exactly that length takes
the next free slot, in index order. Decoding walks from the root, reading one
bit per step: `0` takes the first child, `1` the second, until a leaf. The
loop stops when no symbol has a length above the current one. The sources give
no maximum length; the array size bounds the depth.

### Commands

For each command: decode one symbol `s` from the literal/length table.

- `s < 256`: output the byte `s` and store it in the history.
- `s >= 256`: copy length = `s - 256 + 3` (3..258 with 510 symbols). Decode an
  offset symbol `b` from the offset table:
  - `b == 0`: offset 0
  - `b == 1`: offset 1
  - otherwise: offset = `(1 << (b - 1))` + the next `b - 1` bits.
  Copy `length` bytes starting `offset + 1` bytes back in the history; each
  copied byte is output and stored (so a copy may overlap its own output).

Decoding stops after the uncompressed size from the header is reached.

## Unknown or not specified

- No LHA header level 3 description in Boberg or Kaitai (lhasa only).
- The meaning of extended header types `0x39` and `0x3F`.
- The maximum Huffman code length.
- The purpose of the 2-bit skip field in the temporary table (as lhasa).
- `-lh1-` and `-lh0-` details beyond their names.

## References

- lhasa, <https://github.com/fragglet/lhasa> (ISC licence, Copyright (c) 2011,
  2012 Simon Howard; `COPYING.md` 2011-2025).
- Stefan Boberg, *LhA V1.32 Application Info*, 1991-92,
  <https://discmaster.textfiles.com/view/180/Amiga%20Tools%202.iso/tools/packer/lha/appinfo>
  (no licence statement; early, incomplete document).
- Kaitai Struct `lzh` format, <https://formats.kaitai.io/lzh> (CC0-1.0). Covers
  levels 0 and 2 only, not level 1 extensions or level 3.

## Emulator Notes

Not implemented yet.
