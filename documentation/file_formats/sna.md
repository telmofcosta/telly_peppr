# .sna Snapshot Format

The SNA format is one of the oldest and simplest Spectrum snapshot formats.
It is a fixed-size binary file - exactly **49,179 bytes** - consisting of a
27-byte CPU register header followed by a raw 48 KB RAM dump. There is no
magic number or version field.

A 128K SNA variant exists: it appends a second header (PC, port 0x7FFD, TR-DOS
flag) and seven additional 16 KB banked-RAM dumps after the standard 48 KB
payload, totalling 131,103 or 147,487 bytes depending on which page is paged
in. It was produced by the +3 BIOS and a handful of tools but never became
widely adopted.

## File Structure

```text
  Bytes 0-26     27-byte header (CPU registers, interrupt mode, border)
  Bytes 27-49178 48 KB RAM dump (addresses 0x4000-0xFFFF, sequential)
```

Total: 27 + 49152 = **49,179 bytes** exactly. Files of any other size are
rejected with an error.

## Header Layout (27 bytes)

All 16-bit values are **little-endian** (low byte first).

| Offset | Size | Field                                              |
| ------ | ---- | -------------------------------------------------- |
| 0      | 1    | I register                                         |
| 1-2    | 2    | HL′ (shadow; little-endian: L′ at 1, H′ at 2)      |
| 3-4    | 2    | DE′ (shadow)                                       |
| 5-6    | 2    | BC′ (shadow)                                       |
| 7-8    | 2    | AF′ (shadow; little-endian: F′ at 7, A′ at 8)      |
| 9-10   | 2    | HL                                                 |
| 11-12  | 2    | DE                                                 |
| 13-14  | 2    | BC                                                 |
| 15-16  | 2    | IY                                                 |
| 17-18  | 2    | IX                                                 |
| 19     | 1    | IFF2 - bit 2: 0 = interrupts disabled, 1 = enabled |
| 20     | 1    | R register                                         |
| 21-22  | 2    | AF (little-endian: F at 21, A at 22)               |
| 23-24  | 2    | SP                                                 |
| 25     | 1    | Interrupt mode (0, 1, or 2)                        |
| 26     | 1    | Border colour (0-7)                                |

Note: IFF1 is **not** stored directly. It is derived from IFF2 on load (see
PC Recovery below).

## RAM Dump

Bytes 27 through 49,178 contain the full 48 KB of RAM from address 0x4000
through 0xFFFF, stored in linear ascending order. The ROM at 0x0000-0x3FFF is
not included (it is fixed in hardware).

## PC Recovery

The SNA format does not store PC. Instead, it is assumed that the snapshot
was triggered by an NMI routine that pushed PC onto the stack before saving.
The loader must reconstruct PC and fix the stack:

1. Read a 16-bit little-endian value from the address SP points to in RAM.
2. Increment SP by 2 (undo the NMI push).
3. Set PC to the recovered value.
4. Set IFF1 = IFF2 (since the NMI routine disabled IFF1).

This mirrors what the Z80 `RETN` instruction (return from NMI) does.

**Prerequisite:** The stack must have had room for at least two bytes of RAM at
the time the snapshot was taken. A 48K file whose SP is below 0x4000 or equal
to 0xFFFF is corrupt: the pop would read ROM or wrap past the end of memory.

## References

- World of Spectrum FAQ - .sna format
  ([local copy](../external/worldofspectrum.org%20-%2048K%20reference.html)).

## Emulator Notes

The emulator loads and saves both variants:

- **48K** (49,179 bytes): all 48K models. PC recovery via stack pop;
  IFF1 = IFF2 on load.
- **128K** (131,103 or 147,487 bytes): 128K, +2, Pentagon, +2A, +3.
  PC stored explicitly in the 4-byte trailer; port 0x7FFD restored.

For Pentagon, the trailer's TR-DOS flag is round-tripped (the loader
re-activates the overlay if set, the saver writes the current
`trdos_active?` value).

For +2A and +3, port 0x1FFD cannot be represented in the SNA format and
is dropped on save and assumed `0x00` on load. Round-trip those machines
via `.z80` (v3X / ext_len = 55) or `.szx` to preserve the second paging
port.

The 48K loader restores IFF1 = IFF2 (the format only stores IFF2;
`RETN`-style recovery means IFF1 inherits IFF2's value). Border colour,
the R register, and PC-from-stack recovery all work as described above.
The loader rejects a 48K file whose SP is below 0x4000 or equal to 0xFFFF,
and the saver refuses to write one when SP is below 0x4002, because the PC
would not fit in RAM below SP. The interrupt mode is masked to 0-3 and the
border colour to 0-7 on load. The format stores neither HALT nor an `EI`
that has just run, so both are cleared on load.
The stack-dependency caveat in the spec (PC popped from `[SP]`) applies:
if a 48K file was produced by a non-NMI tool that did not push PC, the
restored PC will be wrong - this is a property of the format, not a
loader bug.

Loader: `src/spectrum/snapshot/snafile.cr`.
