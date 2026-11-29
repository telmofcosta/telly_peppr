# .rzx Input Recording Format (Ramsoft)

RZX is the standard ZX Spectrum input-recording format published by Ramsoft.
A `.rzx` file does **not** record keystrokes - it records the values the
CPU's `IN` instruction read on every port access, together with the exact
number of M1 (opcode) fetches that elapsed between successive maskable
interrupts. Replaying the file on a different emulator therefore reproduces
the *exact* CPU instruction stream of the original session, regardless of
that emulator's contention model, floating-bus behaviour, or peripheral
support.

A typical file contains:

1. A required global header.
2. A required Creator block describing the producing tool.
3. Zero or more optional Security blocks (signed competition entries).
4. One or more Snapshot blocks (`.z80` or `.szx` images embedded by value
   or by external reference).
5. One or more Input recording blocks - the actual per-frame I/O log.

Multi-load games can chain additional Snapshot + Input recording block
pairs after the initial recording, so a single `.rzx` may span several
loader stages. A recording plays from the Snapshot block that comes
immediately before its first Input recording block. When an Input recording
block comes first, the recording needs a snapshot supplied from outside.

The canonical spec is revision 0.13, dated 2 March 2005.

## File Header (10 bytes)

| Offset | Size | Field                                                           |
| ------ | ---- | --------------------------------------------------------------- |
| 0-3    | 4    | Magic: `RZX!` (bytes 0x52 0x5A 0x58 0x21)                       |
| 4      | 1    | Major version (currently 0)                                     |
| 5      | 1    | Minor version (currently 13)                                    |
| 6-9    | 4    | Flags (bit 0: data through Security Signature block is signed)  |

Multi-byte values are little-endian. All reserved or undefined bits must be
zero.

## Block Structure

Every block immediately follows the previous one. A block has a one-byte
ID, a 32-bit length, and a payload whose layout depends on the ID. The
length field counts the ID and length fields themselves, so payload size
is `length - 5`.

| Offset | Size | Field                                       |
| ------ | ---- | ------------------------------------------- |
| 0      | 1    | Block ID                                    |
| 1-4    | 4    | Block length (includes ID and length bytes) |
| 5+     | N-5  | Block payload                               |

Unknown block IDs are skipped by advancing `length` bytes past the start
of the block.

### Block IDs

| ID    | Name                       | Status   |
| ----- | -------------------------- | -------- |
| 0x10  | Creator information        | Required |
| 0x20  | Security information       | Optional |
| 0x21  | Security signature         | Optional |
| 0x30  | Snapshot                   | Optional |
| 0x80  | Input recording            | Required |

The spec also reserves space for a Session Information block and a Comment
block, but does not define their byte layout in revision 0.13.

## 0x10 Creator Information Block

Required. Identifies the program that wrote the file.

| Offset | Size | Field                                           |
| ------ | ---- | ----------------------------------------------- |
| 0      | 1    | Block ID = 0x10                                 |
| 1-4    | 4    | Block length (`29 + N`)                         |
| 5-24   | 20   | ASCIIZ creator ID, zero-padded to 20 bytes      |
| 25-26  | 2    | Creator major version                           |
| 27-28  | 2    | Creator minor version                           |
| 29+    | N    | Creator-defined custom data (may be zero bytes) |

The identification string is freely chosen by the emulator's author
(e.g. `"RealSpectrum"`, `"Fuse"`, `"Spectaculator"`).

## 0x20 Security Information Block

Optional. Carries DSA key identification for protected (signed)
recordings.

| Offset | Size | Field                                                       |
| ------ | ---- | ----------------------------------------------------------- |
| 0      | 1    | Block ID = 0x20                                             |
| 1-4    | 4    | Block length = 13                                           |
| 5-8    | 4    | Key ID (lower 32 bits of the DSA public key `y`)            |
| 9-12   | 4    | Week code (for tournament tracking)                         |

Data following the Security Information block is encrypted *after*
compression.

## 0x21 Security Signature Block

Optional. Carries the DSA signature of the data covered by the
Security Information block.

| Offset    | Size | Field                                             |
| --------- | ---- | ------------------------------------------------- |
| 0         | 1    | Block ID = 0x21                                   |
| 1-4       | 4    | Block length = `5 + LR + LS`                      |
| 5         | LR   | DSA `r` (OpenPGP MPI form per RFC 2440 §3.2)      |
| 5+LR      | LS   | DSA `s` (OpenPGP MPI form per RFC 2440 §3.2)      |

## 0x30 Snapshot Block

Optional. Carries either an embedded snapshot image or a descriptor
pointing at an external snapshot file. A file may contain more than one
Snapshot block - the second and subsequent blocks correspond to
"intermissions" inside a multi-load recording, where the emulator state
must be reseated between recording segments.

| Offset | Size | Field                                                                |
| ------ | ---- | -------------------------------------------------------------------- |
| 0      | 1    | Block ID = 0x30                                                      |
| 1-4    | 4    | Block length (`17 + SL`)                                             |
| 5-8    | 4    | Flags                                                                |
| 9-12   | 4    | Snapshot filename extension, ASCIIZ, zero-padded (e.g. `"Z80"`)      |
| 13-16  | 4    | Uncompressed snapshot length (USL); equals SL if not compressed      |
| 17+    | SL   | Snapshot data, OR snapshot descriptor when the External Data bit set |

Flag bits:

| Bit | Meaning                                                                |
| --- | ---------------------------------------------------------------------- |
| 0   | External Data: the payload is a Snapshot Descriptor, not a raw image   |
| 1   | Compressed: the payload is zlib-deflated                               |

### Snapshot Descriptor (payload when External Data is set)

| Offset | Size | Field                                              |
| ------ | ---- | -------------------------------------------------- |
| 0-3    | 4    | Checksum (0 = ignore)                              |
| 4+     | N    | ASCIIZ snapshot filename, length determined by SL  |

The extension string is the canonical sniff key: `"Z80"` for `.z80`,
`"SZX"` for `.szx`, `"SNA"` for `.sna`, etc.

## 0x80 Input Recording Block

Required. Holds the per-frame I/O log that drives playback.

| Offset | Size | Field                                                                  |
| ------ | ---- | ---------------------------------------------------------------------- |
| 0      | 1    | Block ID = 0x80                                                        |
| 1-4    | 4    | Block length (includes the compressed frame stream)                    |
| 5-8    | 4    | NF = Number of frames in this block                                    |
| 9      | 1    | Reserved (must be 0)                                                   |
| 10-13  | 4    | Initial T-states counter (CPU T-state count at the start of the block) |
| 14-17  | 4    | Flags                                                                  |
| 18+    | ?    | Sequence of `NF` I/O Recording Frames (zlib-deflated when bit 1 set)   |

Flag bits:

| Bit | Meaning                                                |
| --- | ------------------------------------------------------ |
| 0   | Protected: frames are encrypted with the session x-key |
| 1   | Compressed: frame stream is zlib-deflated              |

### I/O Recording Frame

After (optional) zlib decompression, the frame stream is `NF` consecutive
frames laid out as:

| Offset | Size | Field                                                                  |
| ------ | ---- | ---------------------------------------------------------------------- |
| 0-1    | 2    | IC = fetch counter to the next interrupt (R increments, INTA excluded) |
| 2-3    | 2    | IN = number of port reads in this frame                                |
| 4+     | IN   | Bytes returned by those port reads, in order                           |

A frame consumes `4 + IN` bytes, except for the special "repeat" case
below.

### Repeated frames

When `IN == 0xFFFF` the byte array is omitted and the frame consumes only
**4 bytes** total. The IN count and byte values for that frame are
identical to the previous frame's. This was introduced in revision 0.12 -
prior drafts used `IN == 0` for the same purpose, but no surviving
recordings use the older marker.

### INT-retriggered frames

Some interrupt handlers (`EI - RET`) will be re-entered before the next
frame boundary. The spec recommends emitting an additional frame entry for
each retrigger so the playback engine sees the exact instruction sequence.
Emulators can recognise these by an unusually small `IC` (the spec
suggests `IC <= 4` for Spectrum machines).

## Playback algorithm

At the start of every frame the playback engine reads the frame header:

1. Set a target of `cpu.m1_fetches + IC` fetches. Run the CPU until the
   counter reaches the target. *Contention and exact T-state durations
   are intentionally not modelled by RZX* - only the fetch count matters.
2. While the CPU runs, every `IN` instruction returns the next byte from
   the frame's byte array instead of querying real hardware. The
   in-frame byte index resets to 0 at the start of each frame.
3. When the fetch target is reached, assert `INT` exactly as the
   emulator normally would. The INT acknowledge cycle is **not** counted
   against `IC`.
4. Advance to the next frame.

Recording is the inverse: at every `IN` the value seen is appended to
the current frame's byte array; when the next `INT` is asserted, the
emulator emits the frame with the M1-fetch count accumulated since the
previous `INT`. A frame therefore ends at the instant `INT` is raised, even
on a machine such as the Pentagon that raises it before its frame boundary.

## References

- Canonical spec: <https://worldofspectrum.net/RZXformat.html> (revision
  0.13, March 2005). Local mirror under
  [`../external/worldofspectrum.net - RZX technical specifications.html`](../external/worldofspectrum.net%20-%20RZX%20technical%20specifications.html).
- Reference implementations: libspectrum 1.6.0 (`rzx.c`) and Fuse 1.7.0
  (`rzx.c`, `rzx.h`) for byte-level cross-check of the snapshot and input
  block layouts.

## Emulator Notes

This emulator plays and records `.rzx` files. Signing and editing are not
implemented.

Block support matrix:

| Block                                     | Load                                              |
| ----------------------------------------- | ------------------------------------------------- |
| 0x10 Creator information                  | parsed (informational)                            |
| 0x20 Security information                 | skipped (file still loads)                        |
| 0x21 Security signature                   | skipped (file still loads)                        |
| 0x30 Snapshot (embedded `.z80`)           | yes - via the Z80File loader                      |
| 0x30 Snapshot (embedded `.szx`)           | yes - via the SzxFile loader                      |
| 0x30 Snapshot (embedded `.sna`)           | yes - via the SnaFile loader                      |
| 0x30 Snapshot (External Data flag)        | rejected with a clear error                       |
| 0x30 Snapshot (other extensions)          | rejected                                          |
| 0x30 Snapshot, compressed (zlib)          | yes                                               |
| 0x30 Snapshot before a later input block  | loaded when playback reaches that block's frames  |
| 0x80 Input recording (uncompressed)       | yes                                               |
| 0x80 Input recording (zlib)               | yes                                               |
| 0x80 Input recording (Protected)          | rejected (encrypted)                              |
| Input block with no snapshot before it    | rejected: it needs a snapshot from outside        |
| Unknown block IDs                         | skipped via the length field                      |

Playback starts the first frame at the T-state counter stored in the input
block.

A recording holds no colour information, as a snapshot holds none. When a
`.rzx` is opened, the emulator looks beside it for the Spec256 files or the
ULAX `.dux` of the same name, by the rules it uses for a snapshot (see
[spec256.md](spec256.md) and [ulax.md](ulax.md)), and lays them over the
embedded snapshot. The colour then follows the playback instruction by
instruction. To jump to another frame the player keeps copies of the machine
in memory, taken at regular frames while it plays; each copy also holds the
Spec256 colour memory or the ULAX video memory, and the registers that go
with it, so the colour is right after a jump. Nothing about colour is read
from or written to a recording.

Colour files describe one state of the machine. When a recording starts from
another state than the snapshot the files were made for, the colour is wrong
wherever the memory differs, until the game draws those places again.

Recordings are written with the embedded snapshot as an SZX image, the input
block zlib-compressed and the current frame position as its initial T-state
counter. An SZX image carries the halted and `EI` state that a `.z80` image
cannot, which a replay that matches the recording instruction for instruction
needs. Other players may accept only some of these: ZEsarUX, for one, reads
`.z80` snapshots only.

Taking control of a played recording can start a new recording that branches
it (the Recording window's "On taking control of a recording" option). The
new recording continues the played one: it keeps the played recording's
embedded snapshot as it was, with its extension, its first input block's
initial T-state counter, its frames up to the frame where control was taken,
and the snapshots of later input blocks among those frames. Then the live
frames follow. Each such later snapshot is written again as a snapshot block
followed by its own input block, with that block's initial T-state counter.
Input blocks that had no snapshot between them are joined into one block.
Snapshots are written uncompressed. Playback stops at an interrupt, where a
recorded frame ends, so the first live frame starts where the last played
frame ended.

The CPU's `IN` reads are intercepted by `Spectrum::Rzx::RzxIOShim`, a
`Z80::IOBus` adapter that returns the next recorded byte and ignores the
underlying hardware - this is what makes RZX immune to floating-bus and
peripheral-emulation differences. `IN` byte counts are validated per
frame: a recording that asks for more bytes than the frame supplies
raises a clear error so divergent CPU emulation is caught at the point
of failure rather than producing garbled output.

The fetch counter that drives `IC` is `Z80::CPU#m1_fetches`, a monotonic
UInt64 incremented at every M1 opcode fetch (including DD/FD prefix M1
fetches that also bump the R register). The interrupt-acknowledge M1
read is deliberately excluded, matching the spec.

`Spectrum::RzxFile` is the parser (returns a `RzxRecording` value
object); `Spectrum::Rzx::RzxPlayer` is the runtime driver attached to the
emulator. Both live under `src/spectrum/rzx/`. From escript, `.rzx`
files load via the standard `load` directive; the player detaches
automatically when the recording is exhausted, after which the normal
frame loop resumes. Time downstream events with `@F<N>` where N is the
frame count printed by the loader (or measured from a prior run).
