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
(offline copy: [`documentation/external/cpcwiki.eu - DSK disk image file format.html`](../external/cpcwiki.eu%20-%20DSK%20disk%20image%20file%20format.html)).

## Scope

DSK images encode disks at the **sector level**, not the bitstream level. Each
track is a list of sectors with CHRN identifiers plus raw sector bytes. This
is enough to satisfy a Read ID or Read Data command from the µPD765 floppy
disk controller, but does **not** preserve track inter-sector gaps, CRC
checksums, or pre-index gaps. A pure bitstream format (HFE, IPF) is required
for that level of detail; DSK trades fidelity for tractability.

## Two Flavors

| Flavor       | Header signature                           | Track sizes               |
| ------------ | ------------------------------------------ | ------------------------- |
| Standard DSK | `"MV - CPCEMU Disk-File\r\nDisk-Info\r\n"` | Fixed (one value for all) |
| Extended DSK | `"EXTENDED CPC DSK File\r\nDisk-Info\r\n"` | Per-track table           |

The flavor is told apart by the first 8 bytes of the signature, `MV - CPC` or
`EXTENDED`; the rest of the signature is not checked, because images exist
whose signature text varies after those bytes.

Extended DSK is required for copy-protected disks (weak sectors, mismatched
sector sizes, IBM System 34 format violations).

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

| Offset | Size | Field                                                        |
| ------ | ---- | ------------------------------------------------------------ |
| 0x00   | 12   | Signature: `"Track-Info"` + 2 more bytes (usually CR LF)     |
| 0x0C   | 4    | Unused                                                       |
| 0x10   | 1    | Cylinder (physical track number, 0-based)                    |
| 0x11   | 1    | Head (physical side: 0 or 1)                                 |
| 0x12   | 1    | Data rate (John Elliott's extension; 0 in older images)      |
| 0x13   | 1    | Recording mode (John Elliott's extension; 0 in older images) |
| 0x14   | 1    | Sector size code N (`128 << N` bytes per sector)             |
| 0x15   | 1    | Number of sectors on this track                              |
| 0x16   | 1    | GAP3 length (relevant for Format Track; not used read-only)  |
| 0x17   | 1    | Filler byte (for Format Track; not used read-only)           |
| 0x18   | 8×N  | Sector Information List: one 8-byte entry per sector         |

The signature is checked on its first 10 bytes, `Track-Info`; the two bytes
after it are not checked, because images exist whose track signature ends in
spaces. The data rate and recording mode bytes are not read: every track is
read as MFM.

### Tracks of more than 29 sectors

The Sector Information List starts at 0x18 and the block holds 256 bytes, so
the original format has room for 29 sectors. A track of more sectors extends
its header: the header is `24 + 8 × sectors` bytes, rounded up to a multiple of
256, and the sector data follows it. A 32-sector track has a 512-byte header,
for instance. A header of up to 29 sectors stays 256 bytes. The extension is
Simon Owen's, "Further EDSK extensions" (2009), and Fuse reads it. The CPCWiki
specification does not define it.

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

The sector ID is whatever the image records, and the loader accepts any value.
Read Data finds a sector by matching its ID; Read ID returns the IDs in the
order the track lists them.

## Sector Status Bytes (ST1 / ST2)

These bytes are baked into the image at creation time and mirror what the
physical FDC reported when the disk was originally read. The µPD765 returns
them in the result phase of a Read Data command. Copy-protection loaders
inspect them to distinguish genuine protected sectors from clean copies.

### ST1 - Status Register 1

| Bit | Name | Meaning                                                  |
| --- | ---- | -------------------------------------------------------- |
| 7   | EN   | End of cylinder (reading past the last sector, EOT)      |
| 6   | -    | Not used, always 0                                       |
| 5   | DE   | Data error (CRC error in the ID field or the data field) |
| 4   | OR   | Overrun (host too slow)                                  |
| 3   | -    | Not used, always 0                                       |
| 2   | ND   | No data - sector ID not found                            |
| 1   | NW   | Not writable (write-protected disk)                      |
| 0   | MA   | Missing address mark in ID field                         |

### ST2 - Status Register 2

| Bit | Name | Meaning                                               |
| --- | ---- | ----------------------------------------------------- |
| 7   | -    | Not used, always 0                                    |
| 6   | CM   | Control mark - deleted data address mark              |
| 5   | DD   | Data error in data field                              |
| 4   | WC   | Wrong cylinder (C in ID differs from the C requested) |
| 3   | SH   | Scan equal hit                                        |
| 2   | SN   | Scan not satisfied                                    |
| 1   | BC   | Bad cylinder (C in the ID is 0xFF and differs from C) |
| 0   | MD   | Missing address mark in data field                    |

## ZX Spectrum +3 Disk Specifics

The +3's standard "CF2" floppy format:

- 3-inch double-density media (40 tracks per side, single-sided as sold;
  the drive hardware supports two-sided media but the DOS does not use it).
- 9 sectors per track, 512 bytes each (size code N = 2).
- 250 kbps MFM encoding.
- Raw capacity: 40 tracks × 9 sectors × 512 bytes = 184,320 bytes (180 KB).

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

| Op code     | Name                   | Command bytes | Result bytes | What it does                            |
| ----------- | ---------------------- | ------------- | ------------ | --------------------------------------- |
| 0x02 / 0x42 | Read Track             | 9             | 7            | Reads the whole track from the index    |
| 0x03        | Specify                | 3             | 0            | Stepping rate / head-load timings       |
| 0x04        | Sense Drive Status     | 2             | 1 (ST3)      | Returns ST3 (motor / media / WP / TRK0) |
| 0x05 / 0x45 | Write Data             | 9             | 7            | Writes one or more sectors              |
| 0x06 / 0x46 | Read Data              | 9             | 7            | Streams sectors R..EOT                  |
| 0x07        | Recalibrate            | 2             | 0            | Seeks to track 0                        |
| 0x08        | Sense Interrupt Status | 1             | 2 (ST0, PCN) | Returns the latched ST0 + PCN           |
| 0x09 / 0x49 | Write Deleted Data     | 9             | 7            | Write with deleted-DAM mark             |
| 0x0A / 0x4A | Read ID                | 2             | 7            | Returns next sector's CHRN              |
| 0x0C / 0x4C | Read Deleted Data      | 9             | 7            | Read with deleted-DAM mark              |
| 0x0D        | Format Track           | 6             | 7            | Formats one full track                  |
| 0x0F        | Seek                   | 3             | 0            | Steps to the cylinder in the data byte  |
| 0x11 / 0x51 | Scan Equal             | 9             | 7            | Sector data == host data                |
| 0x19 / 0x59 | Scan Low or Equal      | 9             | 7            | Sector data ≤ host data                 |
| 0x1D / 0x5D | Scan High or Equal     | 9             | 7            | Sector data ≥ host data                 |

The byte counts are from the µPD765 data sheet. An op code the controller does
not know returns the single byte ST0 = 0x80 (interrupt code 10, invalid
command).

### Main Status Register

The host reads the Main Status Register before every byte it sends or
receives in the command and result phases. It need not read it in the
execution phase.

| Bit | Name | Meaning                                                       |
| --- | ---- | ------------------------------------------------------------- |
| 7   | RQM  | Request for master: the data register is ready for a transfer |
| 6   | DIO  | Direction: 1 = controller to host, 0 = host to controller     |
| 5   | NDM  | Non-DMA mode (set while data is handed over byte by byte)     |
| 4   | CB   | Controller busy: a command is being processed                 |
| 3-0 | DnB  | Drive 3 to 0 is seeking                                       |

Before a command byte is written, RQM is 1 and DIO is 0. Before each result
byte is read, RQM and DIO are both 1. The controller does not accept a new
command until every result byte has been read.

### Status Register 0

Returned by Sense Interrupt Status and as the first result byte of the read,
write, scan and format commands.

| Bit | Name | Meaning                                                                                                   |
| --- | ---- | --------------------------------------------------------------------------------------------------------- |
| 7-6 | IC   | Interrupt code, see below                                                                                 |
| 5   | SE   | Seek end: Seek or Recalibrate completed                                                                   |
| 4   | EC   | Equipment check: drive fault, or track 0 not found after 77 steps                                         |
| 3   | NR   | Not ready: the drive is not ready when a command is issued, or side 1 of a single-sided drive is selected |
| 2   | HD   | Head address                                                                                              |
| 1-0 | US   | Unit select                                                                                               |

Interrupt code:

| IC (bit 7, bit 6) | Meaning                                                      |
| ----------------- | ------------------------------------------------------------ |
| 00                | Normal termination                                           |
| 01                | Abnormal termination: the command started and did not finish |
| 10                | Invalid command                                              |
| 11                | The drive's ready line changed state during the command      |

### Status Register 3

Returned by Sense Drive Status.

| Bit | Name | Meaning                     |
| --- | ---- | --------------------------- |
| 7   | FT   | Fault signal from the drive |
| 6   | WP   | Write protected             |
| 5   | RY   | Ready                       |
| 4   | T0   | Track 0                     |
| 3   | TS   | Two-sided drive             |
| 2   | HD   | Head address                |
| 1-0 | US   | Unit select                 |

### Seek, Recalibrate and Sense Interrupt Status

Seek and Recalibrate have no result phase. The host ends them with Sense
Interrupt Status, which returns ST0 and the present cylinder number (PCN), and
the data sheet requires it: a command sent after a Seek or Recalibrate
interrupt without it is taken as an invalid command. Sense Interrupt Status
also tells the other interrupt causes apart (a ready-line change, or the end of
a seek) with SE and IC in ST0:

| SE  | IC  | Cause                                       |
| --- | --- | ------------------------------------------- |
| 0   | 11  | Ready line changed state, either polarity   |
| 1   | 00  | Normal termination of Seek or Recalibrate   |
| 1   | 01  | Abnormal termination of Seek or Recalibrate |

Recalibrate steps the head until the track 0 signal comes up, at most 77
steps; if it does not, SE and EC are both set and IC is 01.

In a Read Data execution phase, the host reads bytes from the data register
until exhausted, then collects seven result bytes: ST0, ST1, ST2, C, H, R, N.
The track read is the one under the head (the cylinder the last Seek or
Recalibrate left it on), and the sector is the one whose ID matches the
command's R, H and N. An ID with the right R and H on another cylinder is not
a match: the search goes on and, when nothing matches, ST2.WC is set (and ST2.BC
when that cylinder is 0xFF). A missing sector ends the command abnormally with
ST1.ND; an absent track adds ST1.MA.

Of the ST1 and ST2 bytes stored with a sector, three conditions are acted on:

- ST1.DE with ST2.DD is a CRC error in the data field: the data is delivered,
  the command ends and both bits are reported.
- ST1.DE without ST2.DD is a CRC error in the ID field: the sector is never
  found, as with a missing sector (ST1.DE and ST1.ND).
- ST2.CM marks a deleted data address mark. Read Data stops after such a
  sector, and Read Deleted Data does so after a sector without the mark, in
  both cases with ST2.CM set. With SK set the sector is passed over instead.

All other stored bits are ignored. The +3 never raises the terminal-count line,
so a read that runs through EOT ends with ST0.IC=01 and ST1.EN, and R is left
at the last sector read. With MT set, a read that ends at EOT on side 0 goes on
with sector 1 of side 1. N=0 with a DTL below 128 reads only DTL bytes.

## References

- CPCWiki - Standard and Extended DSK format
  ([upstream](https://www.cpcwiki.eu/index.php/Format:DSK_disk_image_file_format),
  [local copy](../external/cpcwiki.eu%20-%20DSK%20disk%20image%20file%20format.html)).
- CPCWiki - 765 FDC
  ([upstream](https://www.cpcwiki.eu/index.php/765_FDC),
  [local copy](../external/cpcwiki.eu%20-%20765%20FDC.html)) - every µPD765
  command in detail.
- NEC µPD765A datasheet - definitive for MSR state machine and result-byte
  ordering
  ([local copy](../external/NEC%20-%20uPD765A%20Data%20Sheet.pdf)), and the
  December 1978 µPD765 data sheet
  ([local copy](../external/NEC%20-%20uPD765%20Data%20Sheet%20Dec1978.pdf)).
  Both give the same text for the Seek and Recalibrate commands, for Table 5
  (Sense Interrupt Status) and for the Status Register 0 bit definitions.
- The +3 Disk Format on the comp.sys.sinclair FAQ was once at
  <https://worldofspectrum.org/faq/reference/plus3reference.htm>; the page is
  no longer reachable on the rebuilt WoS site and was not archived on the
  Wayback Machine, so the practical references for +3 disk geometry are the
  two CPCWiki links above plus the µPD765 datasheet.

## Emulator Notes

A file that ends inside a track keeps the tracks before it; the disk then has
as many cylinders as the file holds, not as many as the header claims. A sector
size code above 8 counts as 8. The recording mode and data rate bytes of a
track (0x12 and 0x13) are not read, so every track is read as MFM.

The loader rejects a file, with an error, in these cases:

| Condition                                                     | Error                     |
| ------------------------------------------------------------- | ------------------------- |
| Fewer than 256 bytes                                          | file too small            |
| Signature does not start with `MV - CPC` or `EXTENDED`        | unknown signature         |
| Number of sides is not 1 or 2                                 | invalid head count        |
| Extended DSK whose track size table does not fit in the file  | track table truncated     |
| A track does not start with `Track-Info`                      | missing signature         |
| A track header with its sector list does not fit in the track | header extends past track |
| A sector whose data runs past the end of its track            | sector extends past track |
| No complete track in the file                                 | no track data             |

DSK support is **read-only** on the +3. The FDC services Specify, Sense
Drive Status, Recalibrate, Sense Interrupt Status, Read ID, Seek, Read Data
and Read Deleted Data - enough for the +3 BIOS boot path, disk-loader scans,
and game-data reads. Write Data, Write Deleted Data and Format Track take
their whole command and end with ST1.NW (ST1.ND with no disk), so saves (e.g.
Football Director II) fail. Read Track and Scan Equal / Low or Equal / High or
Equal take their whole command and end with ST1.ND; they are not implemented.
Any other opcode returns the single byte ST0=0x80.

Sense Interrupt Status with no interrupt pending returns only ST0=0x80. Sense
Drive Status reports write-protect always, including for an empty drive, and
never reports the two-sided bit, which on the +3 shares its wire with
write-protect.

The drive is ready when the motor is on and a disk is inserted. Seek and
Recalibrate on a drive that is not ready set NR and end abnormally, as the data
sheet describes for a drive that is not ready at the start of the command: the
Sense Interrupt Status that follows returns ST0 = 0x68 (IC=01, SE, NR). The
interrupt code 11, "ready line changed state", is not produced, because the
drive never changes state during a command.

Other deferred details:

- **Save-back-on-eject** - even if writes were accepted in RAM, they would
  not be written back to the `.dsk` file.
- **Weak sectors** - an EDSK sector that stores several copies of its data
  delivers the first copy every time; real hardware returns a different copy,
  or different bytes, on each read. A sector that stores fewer bytes than its
  size is padded with zeros, and what a real controller reads after such a
  sector is not modelled.
- **Track-read timing** - bytes are delivered as fast as the host polls
  MSR, with no inter-byte delay. Real hardware has fixed timing driven by
  the 250 kbps MFM clock; some loaders depend on this.
- **True rotational position** - Read ID rotates through the SIB list in
  disk order rather than by current head position.
- **Step rate, head load and overrun** - Specify is accepted and ignored,
  Seek and Recalibrate complete at once and no transfer overruns.

The Disk drive panel in the GUI surfaces a live **sector access heatmap**:
every sector serviced by Read Data lights up in a cylinder × sector grid
so you can watch the loader's I/O pattern in real time. The map resets on
insert / eject and a Clear button rebaselines it without ejecting (useful
for separating boot reads from in-game reads).

Source files: `src/spectrum/disk/plus3/dskfile.cr` (parser),
`src/spectrum/disk/plus3/disk.cr` (in-memory model),
`src/spectrum/disk/plus3/plus3fdc.cr` (FDC emulation).
