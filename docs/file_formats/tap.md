# .tap Tape Format

TAP is the simplest Spectrum tape format. A TAP file is a flat concatenation
of **data blocks**, each preceded by a 2-byte little-endian length field. There
is no file-level header or magic number. The format is identical to the byte
stream a physical ZX Spectrum tape loader would produce if you captured only
the data pulses, discarding the pilot tone and synchronisation.

Each block is converted to a pulse sequence using the standard ROM timing
constants - the same timing defined by the Spectrum ROM cassette interface
routines and also used by TZX block type 0x10.

## Block Structure

```text
  Offset  Size  Field
  0-1     2     Data length N (little-endian). Includes the flag byte
                and checksum byte; does not include these 2 length bytes.
  2       1     Flag byte (see below)
  3 to    N-2   Payload bytes
  2+N-1   1     XOR checksum (XOR of bytes 2 through 2+N-2 inclusive)
```

Blocks repeat sequentially until end of file. A block with `N = 0` is a block
like any other: it plays the header pilot, the sync pulses and the pause, and
the tape goes on. A truncated block (where `pos + N > file_size`) is treated as
end-of-tape.

## Flag Byte Convention

The first byte of each block (the flag byte) determines the pilot tone length:

| Flag value | Block type   | Pilot pulses |
| ---------- | ------------ | ------------ |
| 0-127      | Header block | 8,063        |
| 128-255    | Data block   | 3,223        |

A block with no flag byte (`N = 0`) uses the header pilot.

### Standard Header Layout (flag = 0x00, N = 19 bytes)

| Offset | Size | Field                                                          |
| ------ | ---- | -------------------------------------------------------------- |
| 0      | 1    | Flag byte (0x00)                                               |
| 1      | 1    | Block type (see below)                                         |
| 2-11   | 10   | Filename (printable ASCII, space-padded)                       |
| 12-13  | 2    | Data length (LE) - length of the subsequent data block payload |
| 14-15  | 2    | Parameter 1 (type-dependent; see below)                        |
| 16-17  | 2    | Parameter 2 (type-dependent; see below)                        |
| 18     | 1    | XOR checksum                                                   |

#### Header Block Types

| Type | Meaning         | Parameter 1    | Parameter 2          |
| ---- | --------------- | -------------- | -------------------- |
| 0    | BASIC program   | Autostart line | BASIC program length |
| 1    | Number array    | Variable name  | -                    |
| 2    | Character array | Variable name  | -                    |
| 3    | Bytes (code)    | Load address   | -                    |

An autostart line of 0x8000 (32768) means "no autostart" for BASIC programs.

## Standard ROM Timing

All blocks use these fixed T-state constants (at 3.5 MHz clock):

| Parameter            | T-states  | Duration at 3.5 MHz |
| -------------------- | --------- | ------------------- |
| Pilot pulse          | 2,168     | ~619 µs             |
| Sync pulse 1         | 667       | ~191 µs             |
| Sync pulse 2         | 735       | ~210 µs             |
| Zero-bit half-period | 855       | ~244 µs             |
| One-bit half-period  | 1,710     | ~489 µs             |
| Inter-block pause    | 3,500,000 | 1 second            |

## Pulse Sequence for One Block

```text
  1. Pilot tone
       N pulses, each 2,168 T-states
       N = 8,063 for header blocks (flag < 128)
       N = 3,223 for data blocks (flag >= 128)

  2. Sync
       1 pulse of 667 T-states
       1 pulse of 735 T-states

  3. Data bits (MSB first, for every byte in the block)
       For each bit:
         bit = 0 → two pulses of 855 T-states each
         bit = 1 → two pulses of 1,710 T-states each

  4. Inter-block pause
       1 pulse of 3,500 T-states   (1 ms edge-completion - terminates
                                    the trailing data half-period cleanly)
       1 pulse of 3,496,500 T-states (remaining ~999 ms silence)
```

A "pulse" is a half-period - the EAR signal holds its current level for the
pulse duration, then flips. The tape starts at low (0). Each pilot pulse, sync
pulse, and data half-period toggles the level.

## References

- *BASin documentation - TZX and TAP file formats* (BASin IDE project).
