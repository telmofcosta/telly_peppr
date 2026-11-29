# .scl Disk Archive Format (Pentagon / Beta Disk)

An `.scl` (Sinclair file collection) file is **not** a disk image - it is a
thin archive that bundles TR-DOS files without the disk-level structure. The
format was designed to be more compact than a full `.trd` dump: instead of a
640 KB flat image, an SCL carries only the headers and data of the files it
contains, discarding all free space and the physical track layout.

To mount an `.scl`, a host must synthesise a `.trd` image in memory (filling
the catalog, disk descriptor, and file data at the correct offsets) and hand
the result to the disk controller. The conversion rules below are part of
the format definition: every loader has to do this, regardless of platform.

## Archive Structure

| Offset     | Size     | Field                                                                |
| ---------- | -------- | -------------------------------------------------------------------- |
| 0          | 8        | Signature: "SINCLAIR" (ASCII, no null)                               |
| 8          | 1        | File count N (1-128)                                                 |
| 9          | N × 14   | Per-file headers (see below)                                         |
| 9 + N × 14 | variable | Concatenated file data (each file padded to a multiple of 256 bytes) |
| end        | 4        | Optional CRC32 checksum (big-endian, usually unchecked)              |

Files with a file count of 0 or > 128 are rejected, and so are files that end
inside the headers. A file that ends inside the file data is still loaded: the
data that is missing stays zero and the catalog lists every file, as
libspectrum and ZEsarUX both load it.

## Per-File Header (14 bytes)

The header layout mirrors the first 14 bytes of a TR-DOS catalog entry,
so it can be copied directly into the synthesised catalog with only a
2-byte (start_sector, start_track) suffix appended.

| Offset | Size | Field                                                                        |
| ------ | ---- | ---------------------------------------------------------------------------- |
| 0      | 8    | Filename (Spectrum charset, space-padded)                                    |
| 8      | 1    | File type: `'B'`=BASIC, `'C'`=code, `'D'`=data, etc.                         |
| 9      | 2    | Param 1 (little-endian): for BASIC = autostart line; for code = load address |
| 11     | 2    | Param 2 (little-endian): for BASIC = program length                          |
| 13     | 1    | Sector count: number of 256-byte sectors occupied by this file               |

The file data for each entry is stored at `9 + N × 14 + sum(previous sector_counts) × 256`,
i.e. files are concatenated in header order with no gaps.

## Optional CRC32

The 4-byte CRC at the end of the file is big-endian and covers the archive
(signature, count, headers, and all file data). Its presence is detected by
checking whether `file_size − expected_content_size == 4`. Many tools do not
verify it.

## Conversion to .trd

The loader produces a standard 640 KB (80-cylinder) `.trd` image in memory:

### 1. Catalog (track 0, sectors 1-8; image offsets 0x000-0x7FF)

For each file *i* (starting at 0), a 16-byte catalog entry is written at
image offset `i × 16`:

- Bytes 0-13: copied verbatim from the 14-byte SCL header.
- Byte 14: **starting sector within track** (0-based, 0-15).
  TR-DOS adds 1 before issuing the WD1793 sector register write.
- Byte 15: **starting logical track** (1-based).

The starting position is derived from the running total of allocated sectors
`used` (counting from 0, starting at logical track 1):

```text
  start_sector = used % 16          (0-based, 0-15)
  start_track  = used / 16 + 1      (1-based, starting at track 1)
  used        += sector_count        (advance for next file)
```

### 2. Disk Descriptor (track 0, sector 9; image offset 0x800-0x8FF)

The descriptor fields occupy bytes **225-252** of the sector. Byte 0 of the
sector is checked by TR-DOS for validity and must be zero (it is, because the
image is zero-initialised).

| Byte within sector 9 | Image offset | Value                                           |
| -------------------- | ------------ | ----------------------------------------------- |
| 225                  | 0x8E1        | Next free sector (0-based): `used % 16`         |
| 226                  | 0x8E2        | Next free track (1-based): `used / 16 + 1`      |
| 227                  | 0x8E3        | Disk type: 0x16 (80-track double-sided)         |
| 228                  | 0x8E4        | File count N                                    |
| 229-230              | 0x8E5-0x8E6  | Free sectors (LE): `2544 − used`                |
| 231                  | 0x8E7        | **TR-DOS signature: 0x10** (required for mount) |
| 234-242              | 0x8EA-0x8F2  | Password: 9 × 0x20 (spaces)                     |
| 245-252              | 0x8F5-0x8FC  | Volume label: 8 × 0x20 (spaces)                 |

### 3. File Data (track 1 onwards; image offsets 0x1000+)

File data is laid out contiguously starting at image offset `0x1000`
(cyl 0, side 1, sector 1), advancing by each file's sector count:

```text
  data_offset = 0x1000 + file_index_accumulated_sectors × 256
```

File data spans logical tracks naturally - a file too large for one track
continues at sector 0 of the next track without any gap.

### 4. Tracks 0 Sectors 10-16

Left empty (zero). TR-DOS never writes there during normal operation; some
tools expand into this area later, which is why the conversion keeps it free.

## Format Limits

- Maximum 128 files (TR-DOS catalog limit, since the catalog itself occupies
  track 0 sectors 1-8 = 128 × 16-byte entries).
- Maximum 2,544 allocated sectors for the file data (159 free tracks × 16
  sectors per track on a standard 80T DS image).
- An SCL with overlapping or out-of-range sector allocations in its headers
  will produce a corrupt synthesised `.trd`; the archive carries no
  redundant data to detect this beyond bounds checking and the optional
  CRC32.

## References

- Sinclair Wiki - SCL format:
  <https://sinclair.wiki.zxnet.co.uk/wiki/SCL_format>
- TR-DOS catalog and descriptor: [`trd.md`](trd.md).
- Full Pentagon / Beta Disk context: [`documentation/pentagon.md`](../pentagon.md).

## Emulator Notes

`.scl` mounting is **read-only** on Pentagon. The loader reads the archive,
validates the signature and file count, zero-initialises a 640 KB byte
buffer, writes catalog entries and file data per the conversion rules
above, writes the disk descriptor at byte 225 of sector 9 (image offset
0x8E1), and hands the buffer to the WD1793 emulation as a `BetaDisk`. The
synthesised disk has the write-protect bit always asserted. The CRC32 is
not verified.

Loader: `src/spectrum/disk/beta/sclfile.cr`.
