# File Formats

This page is an index. Each supported format has a dedicated reference in
[`documentation/file_formats/`](file_formats/):

| Format                         | Description                                            | Machines               | Access           |
| ------------------------------ | ------------------------------------------------------ | ---------------------- | ---------------- |
| [`.z80`](file_formats/z80.md)  | Snapshot - CPU + memory state                          | 48K, 128K, +2, +2A, +3 | load             |
| [`.sna`](file_formats/sna.md)  | Snapshot - fixed 49,179-byte image                     | 48K only               | load             |
| [`.szx`](file_formats/szx.md)  | Save state - chunk-based (Spectaculator)               | 48K, 128K, +2, +2A, +3 | load + save      |
| [`.tap`](file_formats/tap.md)  | Tape - flat block sequence, ROM timing                 | all                    | load             |
| [`.tzx`](file_formats/tzx.md)  | Tape - full pulse stream, turbo loaders                | all                    | load             |
| [`.dux`](file_formats/ulax.md) | ULAX driver - per-pixel colour commands for a snapshot | 48K, 128K, +2          | load             |
| [`.dsk`](file_formats/dsk.md)  | Disk image - CPC/+3 EDSK/Standard DSK                  | +3 only                | load (read-only) |
| [`.trd`](file_formats/trd.md)  | Disk image - raw TR-DOS Beta floppy                    | Pentagon, ZX-Poly      | load (read-only) |
| [`.scl`](file_formats/scl.md)  | Disk archive - Sinclair file collection                | Pentagon, ZX-Poly      | load (read-only) |
| [`.zxp`](file_formats/zxp.md)  | Snapshot - four CPUs, their ports and RAM pages        | ZX-Poly only           | load             |

The individual format pages cover the binary layout in full, what the emulator
loads, and known limitations.

For broader hardware context beyond a single format, see
[`documentation/pentagon.md`](pentagon.md) (Beta Disk Interface, WD1793, TR-DOS ROM
auto-paging, boot walkthrough).
