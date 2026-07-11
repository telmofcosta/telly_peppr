# .dsk Disk Image Format (+3 only)

CPC/Spectrum +3 floppy-disk image format. Each track is described as a list of
sectors with CHRN (Cylinder / Head / Record / N=size-code) identifiers and raw
payload bytes - sector-level granularity, no bitstream timing. Both Standard
DSK and Extended DSK (EDSK, with per-track size tables for protected images)
are supported, read-only.

DSK was introduced by Marco Vieth's CPCEMU in 1991 and has been the de facto
image format for every CPC and +3 emulator since. Almost every protected +3
release uses the Extended variant because the protection schemes need
per-track sizing.

The canonical specification lives at
<https://www.cpcwiki.eu/index.php/Format:DSK_disk_image_file_format>
(offline copy: [`docs/external/cpcwiki.eu - DSK disk image file format.html`](../external/cpcwiki.eu%20-%20DSK%20disk%20image%20file%20format.html)).

## Scope

DSK images encode disks at the **sector level**, not the bitstream level. Each
track is a list of sectors with CHRN identifiers plus raw sector bytes. This
is enough to satisfy a Read ID or Read Data command from the µPD765 floppy
disk controller, but does **not** preserve track inter-sector gaps, CRC
checksums, or pre-index gaps. A pure bitstream format (HFE, IPF) is required
for that level of detail; DSK trades fidelity for tractability.

## Two Flavors

| Flavor       | Header signature (first 34 bytes)          | Track sizes               |
| ------------ | ------------------------------------------ | ------------------------- |
| Standard DSK | `"MV - CPCEMU Disk-File\r\nDisk-Info\r\n"` | Fixed (one value for all) |
| Extended DSK | `"EXTENDED CPC DSK File\r\nDisk-Info\r\n"` | Per-track table           |

Extended DSK is required for copy-protected disks (weak sectors, mismatched
sector sizes, IBM System 34 format violations). Both bundled +3 game assets use
EDSK.

## File Layout

```text
+-------------------------------+  byte 0
|   Disk Information Block      |  256 bytes
+-------------------------------+
|   Track 0 Information Block   |  256 bytes
|   Track 0 sector data         |  variable (per-track size)
+-------------------------------+
|   Track 1 Information Block   |  256 bytes
|   Track 1 sector data         |
+-------------------------------+
|              ...              |
+-------------------------------+
```

For two-sided disks, tracks alternate by physical order:
`(cyl=0, head=0)`, `(cyl=0, head=1)`, `(cyl=1, head=0)`, `(cyl=1, head=1)`, …

The +3 is always single-sided, so two-sided ordering only matters for the
parser's track table indexing.

## Disk Information Block (256 bytes)

| Offset | Size | Field                                                                                       |
| ------ | ---- | ------------------------------------------------------------------------------------------- |
| 0x00   | 34   | Signature (Standard or Extended - see "Two flavors" above)                                  |
| 0x22   | 14   | Creator name (ASCII, e.g. `"CPDRead v3.24"`)                                                |
| 0x30   | 1    | Number of tracks (cylinders)                                                                |
| 0x31   | 1    | Number of sides (heads): 1 or 2                                                             |
| 0x32   | 2    | **Standard DSK only** - track size LE (sector data + 256-byte TIB)                          |
| 0x34   | 204  | **Extended DSK only** - per-track size table: one byte per track (`size / 256`), 0 = absent |

For EDSK with 40 cylinders × 1 head, only the first 40 bytes of the size table
matter; the rest are zero. A 0 entry means that track has no on-disk representation
and must be skipped.

The track-size byte includes the 256-byte Track Information Block, so the
actual sector data area for a given track is `size_byte × 256 − 256` bytes.

## Track Information Block (256 bytes)

| Offset | Size | Field                                                       |
| ------ | ---- | ----------------------------------------------------------- |
| 0x00   | 12   | Signature: `"Track-Info\r\n"` + padding zeros to 12 bytes   |
| 0x10   | 1    | Cylinder (physical track number, 0-based)                   |
| 0x11   | 1    | Head (physical side: 0 or 1)                                |
| 0x12   | 2    | Reserved (zero)                                             |
| 0x14   | 1    | Sector size code N (`128 << N` bytes per sector)            |
| 0x15   | 1    | Number of sectors on this track                             |
| 0x16   | 1    | GAP3 length (relevant for Format Track; not used read-only) |
| 0x17   | 1    | Filler byte (for Format Track; not used read-only)          |
| 0x18   | 232  | Sector Information List: up to 29 entries × 8 bytes each    |

The size code at 0x14 is a *typical* value for the track. In EDSK, individual
sectors can override it via the SIB's `actual_length` field (the "mismatched
sector sizes" protection technique).

## Sector Information Block (8 bytes per sector)

Each entry in the Sector Information List immediately inside the TIB:

| Offset | Size | Field                                                             |
| ------ | ---- | ----------------------------------------------------------------- |
| 0      | 1    | Cylinder address (C in CHRN) - used for Read ID matching          |
| 1      | 1    | Head address (H)                                                  |
| 2      | 1    | Sector ID (R) - what the host passes to Read Data                 |
| 3      | 1    | Size code (N) - `128 << N`                                        |
| 4      | 1    | ST1 - FDC Status Register 1 (error flags from original disk read) |
| 5      | 1    | ST2 - FDC Status Register 2                                       |
| 6-7    | 2    | **EDSK only** - actual on-disk byte count (little-endian)         |

Sector data follows the TIB in the order the SIBs list them. SIB[0]'s data
occupies the first `actual_length` (EDSK) or `128 << N` (Standard) bytes
after TIB offset 0x100; SIB[1] follows immediately; and so on.

## Sector Status Bytes (ST1 / ST2)

These bytes are baked into the image at creation time and mirror what the
physical FDC reported when the disk was originally read. The µPD765 returns
them in the result phase of a Read Data command. Copy-protection loaders
inspect them to distinguish genuine protected sectors from clean copies.

### ST1 - Status Register 1

| Bit | Name | Meaning                              |
| --- | ---- | ------------------------------------ |
| 7   | EN   | End of cylinder (reading past EOT)   |
| 5   | DE   | Data error (CRC error in data field) |
| 4   | OR   | Overrun (host too slow)              |
| 2   | ND   | No data - sector ID not found        |
| 1   | NW   | Not writable (write-protected disk)  |
| 0   | MA   | Missing address mark in ID field     |

### ST2 - Status Register 2

| Bit | Name | Meaning                                    |
| --- | ---- | ------------------------------------------ |
| 6   | CM   | Control mark - deleted data address mark   |
| 5   | DD   | Data error in data field                   |
| 4   | WC   | Wrong cylinder (C in ID didn't match seek) |
| 1   | BC   | Bad cylinder                               |
| 0   | MD   | Missing address mark in data field         |

## ZX Spectrum +3 Disk Specifics

The +3's standard "CF2" floppy format:

- 3-inch double-density media (40 tracks per side, single-sided as sold;
  the drive hardware supports two-sided media but the DOS does not use it).
- 9 sectors per track, 512 bytes each (size code N = 2).
- Sector IDs numbered **0xC1 - 0xC9** (not 0x01 - 0x09).
- 250 kbps MFM encoding.
- Total user capacity: 720 KB raw; ~173 KB accessible after boot sector and
  directory reservation.

Hardware ports:

- `0x2FFD` decoded as `(port & 0xF002) == 0x2000` - Main Status Register
  (read-only).
- `0x3FFD` decoded as `(port & 0xF002) == 0x3000` - Data Register
  (read/write).
- `0x1FFD` bit 3 - drive motor on/off.

## µPD765 Commands

The µPD765 FDC accepts a wide command set; the ones relevant for reading a
DSK image are summarised below. Op codes that have a "MT/MF/SK" variant
encode those modifier bits in the high nibble.

| Op code     | Name                   | Phase                                   |
| ----------- | ---------------------- | --------------------------------------- |
| 0x03        | Specify                | Stepping rate / head-load timings       |
| 0x04        | Sense Drive Status     | Returns ST3 (motor / media / WP / TRK0) |
| 0x05 / 0x45 | Write Data             | Writes one or more sectors              |
| 0x06 / 0x46 | Read Data              | Streams sectors R..EOT                  |
| 0x07        | Recalibrate            | Seeks to track 0                        |
| 0x08        | Sense Interrupt Status | Returns last latched ST0 + PCN          |
| 0x09 / 0x49 | Write Deleted Data     | Write with deleted-DAM mark             |
| 0x0A / 0x4A | Read ID                | Returns next sector's CHRN              |
| 0x0C / 0x4C | Read Deleted Data      | Read with deleted-DAM mark              |
| 0x0D        | Format Track           | Formats one full track                  |
| 0x0F        | Seek                   | Steps to the cylinder in the data byte  |
| 0x11 / 0x51 | Scan Equal             | Sector data == host data                |
| 0x19 / 0x59 | Scan Low or Equal      | Sector data ≤ host data                 |
| 0x1D / 0x5D | Scan High or Equal     | Sector data ≥ host data                 |

In a Read Data execution phase, the host reads bytes from the data register
until exhausted, then collects seven result bytes: ST0, ST1, ST2, C, H, R, N.
Per-sector ST1/ST2 from the SIBs propagate into the result phase: in a
multi-sector read, the flags are typically OR-folded across all sectors
served, so loaders see the union of error markers. On a missing sector, the
command terminates abnormally with ST1.ND set on the same byte.

## References

- CPCWiki - Standard and Extended DSK format
  ([upstream](https://www.cpcwiki.eu/index.php/Format:DSK_disk_image_file_format),
  [local copy](../external/cpcwiki.eu%20-%20DSK%20disk%20image%20file%20format.html)).
- CPCWiki - 765 FDC
  ([upstream](https://www.cpcwiki.eu/index.php/765_FDC),
  [local copy](../external/cpcwiki.eu%20-%20765%20FDC.html)) - every µPD765
  command in detail.
- NEC µPD765A datasheet - definitive for MSR state machine and result-byte
  ordering.
- The +3 Disk Format on the comp.sys.sinclair FAQ was once at
  <https://worldofspectrum.org/faq/reference/plus3reference.htm>; the page is
  no longer reachable on the rebuilt WoS site and was not archived on the
  Wayback Machine, so the practical references for +3 disk geometry are the
  two CPCWiki links above plus the µPD765 datasheet.

## Emulator Notes

DSK support is **read-only** on the +3. The FDC services Specify, Sense
Drive Status, Recalibrate, Sense Interrupt Status, Read ID, Seek, and Read
Data - enough for the +3 BIOS boot path, disk-loader scans, and game-data
reads. Write Data, Write Deleted Data, and Format Track are stubbed: writes
are dropped and ST3 reports write-protect, so saves (e.g. Football Director
II) silently fail. Scan Equal / Low or Equal / High or Equal are not
implemented; in practice these are rare in +3 software.

Other deferred details:

- **Save-back-on-eject** - even if writes were accepted in RAM, they would
  not be written back to the `.dsk` file.
- **Weak sector randomization** - sectors with ST1.DE or ST2.DD set return
  the same bytes every read; real hardware returns slightly different bytes
  each time.
- **Track-read timing** - bytes are delivered as fast as the host polls
  MSR, with no inter-byte delay. Real hardware has fixed timing driven by
  the 250 kbps MFM clock; some loaders depend on this.
- **True rotational position** - Read ID rotates through the SIB list in
  disk order rather than by current head position.
- **MT (multi-track) head crossing** - the MT bit is parsed and ignored.
  The +3 is single-sided so MT never fires.

The Disk drive panel in the GUI surfaces a live **sector access heatmap**:
every sector serviced by Read Data lights up in a cylinder × sector grid
so you can watch the loader's I/O pattern in real time. The map resets on
insert / eject and a Clear button rebaselines it without ejecting (useful
for separating boot reads from in-game reads).

Source files: `src/spectrum/disk/plus3/dskfile.cr` (parser),
`src/spectrum/disk/plus3/disk.cr` (in-memory model),
`src/spectrum/disk/plus3/plus3fdc.cr` (FDC emulation).
