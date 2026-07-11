# .trd Disk Image Format (Pentagon / Beta Disk)

A `.trd` file is the **byte-for-byte contents** of a Beta-formatted floppy
disk as seen by the WD1793 controller. It is the native disk format for
the Pentagon 128 and all other Soviet Spectrum clones that use the Beta Disk
Interface (BDI). The format is simple: a flat array of 256-byte sectors
ordered by physical track position.

## Disk Geometry

### Standard image (640 KB)

```text
  80 cylinders × 2 sides × 16 sectors × 256 bytes = 655,360 bytes (640 KB)
```

This is the geometry of a standard double-sided 80-track 5.25" or 3.5"
floppy used with the BDI. It is the most common `.trd` size.

### Extended image (up to 688 KB)

The WD1793 can step to cylinder 86 on extra-density media. Some real-world
`.trd` dumps from copy-protected software or scene productions carry data
on cylinders 80-85 (tracks 160-171). The emulator accepts images from 80
through 86 cylinders inclusive:

```text
  81 cylinders → 661,504 bytes
  82 cylinders → 671,744 bytes
  ...
  86 cylinders → 712,704 bytes (688 KB)
```

Images must be an exact multiple of one cylinder-pair (8,192 bytes). Images
larger than 86 cylinders are rejected.

## Sector Ordering

Sectors are stored in **physical track order**:

```text
  cyl 0, side 0, sectors 1-16   (offsets 0x00000-0x00FFF)
  cyl 0, side 1, sectors 1-16   (offsets 0x01000-0x01FFF)
  cyl 1, side 0, sectors 1-16   (offsets 0x02000-0x02FFF)
  cyl 1, side 1, sectors 1-16   (offsets 0x03000-0x03FFF)
  ...
  cyl 79, side 1, sectors 1-16  (offsets 0x9F000-0x9FFFF)
  (extended only:)
  cyl 80, side 0, sectors 1-16  (offsets 0xA0000-0xA0FFF)
  ...
```

Offset formula for `(cyl, side, sector_1based)`:

```text
  ((cyl × 2 + side) × 16 + (sector − 1)) × 256
```

Sector IDs are **1-based** (1-16), matching what the WD1793 sector register
holds during a Read Sector command.

## TR-DOS On-Disk Layout

Track 0 is reserved entirely for the file system. Data files start at track 1.

```text
  Track 0, sectors 1-8   (offsets 0x000-0x7FF)  - catalog (up to 128 entries)
  Track 0, sector 9      (offsets 0x800-0x8FF)  - disk descriptor
  Track 0, sectors 10-16 (offsets 0x900-0xFFF)  - unused / scratch
  Track 1 onwards                               - file data
```

### Catalog (track 0, sectors 1-8)

Each catalog entry is **16 bytes**. Sectors 1-8 give 8 × 16 = 128 entries per
sector × ... wait: each 256-byte sector holds 16 entries of 16 bytes, giving
8 × 16 = 128 entries maximum.

| Offset | Size | Field                                                                                                         |
| ------ | ---- | ------------------------------------------------------------------------------------------------------------- |
| 0-7    | 8    | Filename (Spectrum charset, space-padded)                                                                     |
| 8      | 1    | File type: `'B'`=BASIC, `'C'`=code, `'D'`=data, `'#'`=num array, `'$'`=char array                             |
| 9-10   | 2    | Param 1 LE: for BASIC = autostart line (0x8000 = no autostart); for CODE = load address                       |
| 11-12  | 2    | Param 2 LE: for BASIC = BASIC program length; for CODE = 0                                                    |
| 13     | 1    | Sector count - number of 256-byte sectors the file occupies                                                   |
| 14     | 1    | Starting sector within track (**0-based**, 0-15). TR-DOS adds 1 before writing to the WD1793 sector register. |
| 15     | 1    | Starting logical track (1-based, 1-159 on 80T DS)                                                             |

**Deleted files** have byte 0 of the filename set to `0x01`.  
**Empty slots** have byte 0 set to `0x00`.

File data is stored contiguously. A file that spans a track boundary
continues at sector 0 of the next logical track (no fragmentation).

### Disk Descriptor (track 0, sector 9)

The disk descriptor occupies bytes **225-252** of the 256-byte sector (absolute
image offset `0x8E1-0x8FC`). Bytes 0-224 are unused and must be zero; byte 0
is checked by TR-DOS to validate the sector.

| Byte within sector 9 | Image offset | Size | Field                                                                                  |
| -------------------- | ------------ | ---- | -------------------------------------------------------------------------------------- |
| 225                  | 0x8E1        | 1    | First free sector within current track (**0-based**, 0-15)                             |
| 226                  | 0x8E2        | 1    | First free logical track (1-based, 1-159 on 80T DS)                                    |
| 227                  | 0x8E3        | 1    | Disk type: 0x16 = 80T DS, 0x17 = 80T SS, 0x18 = 40T DS, 0x19 = 40T SS                  |
| 228                  | 0x8E4        | 1    | File count (1-128)                                                                     |
| 229-230              | 0x8E5-0x8E6  | 2    | Free sector count (little-endian)                                                      |
| 231                  | 0x8E7        | 1    | **TR-DOS signature byte: must be 0x10.** TR-DOS checks this to recognise a valid disk. |
| 232-233              | 0x8E8-0x8E9  | 2    | Reserved (zero)                                                                        |
| 234-242              | 0x8EA-0x8F2  | 9    | Password / padding (typically 0x20 spaces)                                             |
| 243                  | 0x8F3        | 1    | Reserved (zero)                                                                        |
| 244                  | 0x8F4        | 1    | Number of deleted files                                                                |
| 245-252              | 0x8F5-0x8FC  | 8    | Volume label (Spectrum charset, space-padded)                                          |
| 253-255              | 0x8FD-0x8FF  | 3    | Reserved (zero)                                                                        |

### Free Sector Arithmetic

For a standard 80T DS disk, track 0 is fully reserved and the 159 remaining
tracks each provide 16 sectors:

```text
  Total usable sectors = 159 × 16 = 2,544
```

The free-sector count at bytes 229-230 is `2544 − allocated_sectors`.

The first-free-sector and first-free-track pair uses the same 0-based sector
indexing as the catalog. If the last allocated sector is sector S (0-based)
of track T (1-based), the next free sector is:

```text
  first_free_sector = (S + 1) % 16        (0-based, within the track)
  first_free_track  = T + (S + 1) / 16    (1-based)
```

## WD1793 Commands

The WD1793 services the following Type I and Type II commands. Op codes
encode modifier bits in the low nibble (verify, head-load, multi-sector,
etc.):

| Command         | Op code   | Type | Notes                                       |
| --------------- | --------- | ---- | ------------------------------------------- |
| Restore         | 0x0X      | I    | Seeks to track 0; sets Track Register = 0   |
| Seek            | 0x1X      | I    | Sets Track Register = Data Register         |
| Step            | 0x2X/0x3X | I    | Steps in last direction                     |
| Step-In         | 0x4X/0x5X | I    | Steps toward higher cylinder                |
| Step-Out        | 0x6X/0x7X | I    | Steps toward lower cylinder                 |
| Read Sector     | 0x8X/0x9X | II   | Streams sector bytes via Data Register      |
| Write Sector    | 0xAX/0xBX | II   | Writes sector bytes from Data Register      |
| Read Address    | 0xCX      | III  | Returns the next ID field (CHRN + CRC)      |
| Read Track      | 0xEX      | III  | Reads an entire track raw                   |
| Write Track     | 0xFX      | III  | Formats / writes an entire track            |
| Force Interrupt | 0xDX      | IV   | Terminates in-flight command                |

## References

- Pentagon 128 hardware and TR-DOS reference: [`docs/pentagon.md`](../pentagon.md)
- TR-DOS Technical Manual
  ([local copy](../external/TR-DOS%20Technical%20Manual.pdf)).
- WD1793 data sheet
  ([local copy](../external/FD179X-02_Data_Sheet_May1980.pdf)).

## Emulator Notes

Mounting is **read-only** on Pentagon. The WD1793 emulation services
Restore, Seek, Step, Step-In, Step-Out, Read Sector, Read Address, and
Force Interrupt. Write Sector, Write Track, and Format Track are not
implemented; the write-protect bit in the status register is held high so
TR-DOS treats every mounted image as read-only.

Loader behaviour by file size:

| Condition                                       | Action                                    |
| ----------------------------------------------- | ----------------------------------------- |
| File size < 640 KB (standard)                   | Zero-padded to 640 KB (80-cylinder image) |
| File size = 640 KB                              | Loaded as-is                              |
| 640 KB < size ≤ 688 KB, exact cylinder multiple | Loaded as extended-track image            |
| File size > 688 KB (86 cylinders)               | Rejected with an error                    |
| Size not a multiple of 8,192 bytes              | Rejected (partial cylinder)               |

Source files: `src/spectrum/disk/beta/trdfile.cr` (loader),
`src/spectrum/disk/beta/betadisk.cr` (disk model),
`src/spectrum/disk/beta/betafdc.cr` (WD1793 emulation).
