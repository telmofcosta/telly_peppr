# .tzx Tape Image Format

TZX is the comprehensive Spectrum tape format. Where TAP records only the
data payload of each block, TZX records the full pulse stream: pilot tone
lengths, custom sync timings, turbo loaders, raw sampled data, pauses,
looping, and extensive metadata. Almost every commercial title released with
copy-protection or a non-ROM loader requires TZX rather than TAP.

The canonical specification lives at
<https://k1.spdns.de/Develop/Projects/zasm/Info/TZX%20format.html> (offline
copy: [`documentation/external/k1.spdns.de - TZX format.html`](../external/k1.spdns.de%20-%20TZX%20format.html)).

## Pulse Model

A "pulse" in TZX is **one half-period of an audio square wave**: an edge
transition followed by holding the new level for a duration measured in Z80
T-states (3,500,000 T-states = 1 second).

```text
  HIGH  ____      ____      ____
       |    |    |    |    |    |
       |    |    |    |    |    |
  LOW       |____|    |____|    |____
       <----><---><---><---><---><--->
        pulse pulse pulse pulse pulse
```

Each pulse:

1. Toggles the EAR line to the opposite level.
2. Holds that level for the pulse duration.

The toggle happens **at the start** of the pulse - that is the edge a loader
detects. Loaders almost always count edges and measure inter-edge intervals;
they very rarely care about the absolute polarity. A correct player produces
the recorded edge immediately on entering a new pulse (matching cassette
physics), not after holding the previous level for one extra pulse-width.

## Initial Level

Per spec §2: when a TZX starts playing, **the current pulse level is LOW**.
The first pulse therefore produces a LOW→HIGH edge and holds HIGH for its
duration. If a TZX file or a block needs to start from a different level
(rare; mostly Direct Recording or some custom protections), the `0x2B Set
Signal Level` block forces it.

## File Header (10 bytes)

| Offset | Size | Field                                        |
| ------ | ---- | -------------------------------------------- |
| 0-7    | 8    | Signature: `ZXTape!` followed by byte 0x1A   |
| 8      | 1    | Major version (not validated)                |
| 9      | 1    | Minor version (not validated)                |

Files with a wrong signature or size < 10 bytes are rejected with an error.
Parsing begins at byte 10.

## Block Types

Each block starts with a 1-byte ID at the current position. The parser
dispatches on the ID, consumes the block body, and advances. If parsing
produces pulses they are appended to the flat pulse array.

- [0x10 - Standard Speed Data Block](#0x10---standard-speed-data-block)
- [0x11 - Turbo Speed Data Block](#0x11---turbo-speed-data-block)
- [0x12 - Pure Tone](#0x12---pure-tone)
- [0x13 - Pulse Sequence](#0x13---pulse-sequence)
- [0x14 - Pure Data Block](#0x14---pure-data-block)
- [0x15 - Direct Recording](#0x15---direct-recording)
- [0x19 - Generalized Data Block](#0x19---generalized-data-block)
- [0x20 - Pause / Stop the Tape](#0x20---pause--stop-the-tape)
- [0x21 - Group Start (metadata)](#0x21---group-start-metadata)
- [0x22 - Group End](#0x22---group-end)
- [0x24 - Loop Start](#0x24---loop-start)
- [0x25 - Loop End](#0x25---loop-end)
- [0x2A - Stop the Tape if in 48K Mode](#0x2a---stop-the-tape-if-in-48k-mode)
- [0x2B - Set Signal Level](#0x2b---set-signal-level)
- [0x30 - Text Description](#metadata-blocks)
- [0x31 - Message Block](#metadata-blocks)
- [0x32 - Archive Info](#metadata-blocks)
- [0x33 - Hardware Type](#metadata-blocks)
- [0x35 - Custom Info](#metadata-blocks)
- [0x5A - Glue Block](#metadata-blocks)
- [Unknown Blocks](#unknown-blocks)

### 0x10 - Standard Speed Data Block

Identical timing to a TAP block. Uses the standard ROM timing constants.

```text
  Offset  Size  Field
  0-1     2     Pause after block (ms). 0 = no pause (not same as stop).
  2-3     2     Data length N
  4+      N     Data bytes
```

Pilot count: 8,063 for `data[0] < 128` (header), 3,223 otherwise (data block).
Pulse sequence: pilot → sync1 → sync2 → data bits → pause (same as TAP).

### 0x11 - Turbo Speed Data Block

Same structure as 0x10 but all timing parameters are customisable.

```text
  Offset  Size  Field
  0x00    2     Pilot pulse T-states
  0x02    2     Sync pulse 1 T-states
  0x04    2     Sync pulse 2 T-states
  0x06    2     Zero-bit half-period T-states
  0x08    2     One-bit half-period T-states
  0x0A    2     Pilot pulse count
  0x0C    1     Used bits in last byte (1-8)
  0x0D    2     Pause after block (ms)
  0x0F    3     Data length N (24-bit little-endian)
  0x12+   N     Data bytes
```

The "used bits in last byte" field means only the top N bits of the final
data byte generate pulses; the remaining (8 − N) bits are discarded. A value
above 8 counts as 8. A value of 0 leaves the last byte without any bits, which
is how libspectrum and ZEsarUX read it; the specification does not define 0.

Notable real-world patterns inside 0x11:

- **Speedlock**: pilots much shorter than ROM (~250 vs 3223), often a separate
  Pure Tone (0x12) prefix that acts as a "decryption tone".
- **Bleepload**: per-block pilots ~250-254, sync sometimes reversed
  (long-then-short, e.g. 735 / 667 instead of 667 / 735) as a protection
  fingerprint.

### 0x12 - Pure Tone

Generates a repeated series of identical pulses (typically used as a
custom pilot tone by turbo loaders).

```text
  Offset  Size  Field
  0-1     2     Pulse length (T-states)
  2-3     2     Number of pulses
```

### 0x13 - Pulse Sequence

A variable-length list of individually specified pulses.

```text
  Offset  Size  Field
  0       1     Number of pulses M (0-255)
  1+      2×M   Pulse lengths (2 bytes each, little-endian)
```

### 0x14 - Pure Data Block

Data bits without any pilot tone or sync pulses. Used after a separate 0x12
or 0x13 block that supplies the pilot/sync.

```text
  Offset  Size  Field
  0x00    2     Zero-bit half-period T-states
  0x02    2     One-bit half-period T-states
  0x04    1     Used bits in last byte (1-8; 0 = 8)
  0x05    2     Pause after block (ms)
  0x07    3     Data length N (24-bit little-endian)
  0x0A+   N     Data bytes
```

### 0x15 - Direct Recording

Raw sampled EAR data at a fixed sample rate. Each bit in the data represents
one sample period.

```text
  Offset  Size  Field
  0x00    2     T-states per sample
  0x02    2     Pause after block (ms)
  0x04    1     Used bits in last byte (1-8; 0 = 8)
  0x05    3     Data length N (24-bit little-endian)
  0x08+   N     Sample data (1 bit per sample, MSB first)
```

Run-length encoding: consecutive samples at the same level are merged into a
single pulse of `run_length × tstates_per_sample` T-states.

### 0x19 - Generalized Data Block

Pilot/sync and data, each played from its own table of symbols. A symbol is
a short list of pulses, so a loader can use any number of pulses per bit and
more than two kinds of bit.

```text
  Offset  Size  Field
  0x00    4     Block length N (without these 4 bytes)
  0x04    2     Pause after block (ms)
  0x06    4     TOTP: symbols in the pilot/sync stream (can be 0)
  0x0A    1     NPP: pulses per pilot/sync symbol (maximum)
  0x0B    1     ASP: symbols in the pilot/sync table (0 = 256)
  0x0C    4     TOTD: symbols in the data stream (can be 0)
  0x10    1     NPD: pulses per data symbol (maximum)
  0x11    1     ASD: symbols in the data table (0 = 256)
  0x12    ...   Pilot/sync table: ASP × SYMDEF of 1 + 2 × NPP bytes  (only if TOTP > 0)
          ...   Pilot/sync stream: TOTP × PRLE of 3 bytes
          ...   Data table: ASD × SYMDEF of 1 + 2 × NPD bytes        (only if TOTD > 0)
          ...   Data stream: DS = ceil(NB × TOTD / 8) bytes
```

- **SYMDEF**: a flags byte, then NPP (or NPD) 16-bit pulse lengths. A
  zero-length pulse after the first one ends the symbol early. Bits 0-1 of
  the flags set the level of the symbol's **first pulse only**:
  `00` makes an edge (the usual case), `01` keeps the current level (no
  edge, the previous pulse goes on), `10` forces low, `11` forces high.
  Every later pulse in the symbol is an edge.
- **PRLE**: a symbol index (1 byte) and a repeat count (16 bits). The
  pilot/sync stream plays each pair in turn.
- **Data stream**: TOTD symbol indexes of NB bits each, where
  NB = ceil(log2(ASD)). A one-symbol table uses 0 bits, so the stream is
  empty; a 256-symbol table uses 8.

The spec does not give the bit order of the data stream. libspectrum
(`tape.c`, `get_generalised_data_bit`) reads it **most significant bit
first**, and so do we.

The emulator checks the block before playing any of it. The fields must fill
the block length exactly, and every symbol index (pilot or data) must be in
its table. Otherwise the block is malformed and ends the tape, and the blocks
before it still play. The spec does not say what an index outside its table
means. Flag bits 2-7 are not defined by the spec and are ignored.

### 0x20 - Pause / Stop the Tape

```text
  Offset  Size  Field
  0-1     2     Pause duration (ms). 0 = stop the tape.
```

A duration of 0 is a **stop marker** - the tape player halts until the user
resumes playback. Non-zero values insert a silence pause using the standard
pause implementation (see below).

### 0x21 - Group Start (metadata)

```text
  Offset  Size  Field
  0       1     Group name length L
  1+      L     Group name (ASCII)
```

Metadata only. The group name is read and stored as a candidate "loader name"
for subsequent blocks (used to populate the GUI tape panel).

### 0x22 - Group End

No body. Closes the most recently opened group. Skipped by the pulse
generator.

### 0x24 - Loop Start

```text
  Offset  Size  Field
  0-1     2     Repetition count (the first pass is included, so count=2
                means "execute the body twice total")
```

Saves the current file position and iteration count. When the matching
Loop End is reached, the parser jumps back if iterations remain.

### 0x25 - Loop End

No body. If the loop counter is > 1, decrements it and jumps back to the
position saved by the corresponding Loop Start. When the counter reaches 1
(or if no Loop Start is active), execution falls through.

**Note:** Nested loops are not supported. A Loop Start inside an active loop
replaces the outer loop's state - this matches the behaviour of common
TZX players and is sufficient for every real-world loop construct encountered.

### 0x2A - Stop the Tape if in 48K Mode

```text
  Offset  Size  Field
  0-3     4     Block body length (always 0)
```

For 48K emulation, treated as a full stop (same as 0x20 with duration 0).
Ignored in 128K mode. The 4-byte length is always 0 but must be consumed.

### 0x2B - Set Signal Level

```text
  Offset  Size  Field
  0-3     4     Block body length (always 1)
  4       1     Signal level (0 = low, 1 = high)
```

Forces the EAR signal to a known level before the next block. Used by some
loaders that rely on a specific starting edge.

### Metadata Blocks

These metadata blocks do not contain any actual tape audio data, pulse timings, or machine code.
They do not affect the physical tape emulation (they do not generate any sound or data for the Z80 CPU to load).

| ID   | Name             | Body layout                                  |
| ---- | ---------------- | -------------------------------------------- |
| 0x30 | Text Description | 1-byte length L + L ASCII bytes              |
| 0x31 | Message Block    | 1-byte display-time + 1-byte length + text   |
| 0x32 | Archive Info     | 2-byte total length + entries (count + data) |
| 0x33 | Hardware Type    | 1-byte entry count + 3 bytes per entry       |
| 0x35 | Custom Info      | 16-byte ID + 4-byte LE length + data         |
| 0x5A | Glue Block       | 9 bytes (repeats TZX signature; skip)        |

Text content from 0x30, 0x31, 0x32, and 0x35 is captured as a candidate
loader name for the GUI tape panel.

### Flow Blocks

Every block's size is read from its own fields, so a block of any kind can be
passed over whatever it does.

| ID   | Name             | Body layout                                              |
| ---- | ---------------- | -------------------------------------------------------- |
| 0x23 | Jump to Block    | 2-byte signed offset, counted in blocks from this block  |
| 0x26 | Call Sequence    | 2-byte count N + N 2-byte signed offsets                 |
| 0x27 | Return           | none                                                     |
| 0x28 | Select Block     | 2-byte length + 1-byte count + (2-byte offset + string)  |

- **Jump** continues at the block `offset` blocks away. An offset of 0 would
  loop forever, so the tape ends there.
- **Call** plays the block at the first offset, and every **Return** moves on
  to the next offset of the sequence. After the last one the tape continues
  with the block after the Call block. A Return with nothing to return to is
  ignored.
- **Select** needs a choice that only a person can make, so the tape plays on
  with the block that follows it.

A tape plays at most 1,000,000 blocks, which ends a Jump or Loop that never
finishes.

### Blocks That Are Framed but Not Played

| ID          | Name                              | Body layout                          |
| ----------- | --------------------------------- | ------------------------------------ |
| 0x16, 0x17  | C64 ROM / turbo data              | 4-byte length + data                 |
| 0x18        | CSW Recording                     | 4-byte length + data                 |
| 0x34        | Emulation Info                    | 8 bytes                              |
| 0x40        | Snapshot                          | 1-byte type + 3-byte length + data   |

Each shows as a "Not played" row in the tape browser and produces no pulses.

### Unknown Blocks

Blocks with ID ≥ 0x20 that are not listed above use the **General Extension
Rule**: the first 4 bytes after the ID form a little-endian 32-bit body
length. That many bytes are skipped. A length that does not fit in 31 bits
ends the tape. This ensures forward-compatibility with future TZX additions.

Blocks with ID < 0x20 that are unknown indicate a malformed or too-new TZX
file and end the tape; the blocks before them still play.

## Current Pulse Level Rules

These rules govern the EAR line across block boundaries. They matter for
level-sensitive loaders (Bleepload-class). Source: TZX spec §2.

| Situation                                        | Resulting "current pulse level" |
| ------------------------------------------------ | ------------------------------- |
| File start / playback resume                     | LOW                             |
| End of `0x10`/`0x11`/`0x12`/`0x13`/`0x14`/`0x19` | Opposite of last pulse played   |
| End of `0x15` or `0x18`                          | Last sample / pulse played      |
| End of `0x20` (non-zero duration)                | LOW                             |
| `0x20` with duration = 0                         | Unchanged (it is a stop)        |
| `0x2B`                                           | Forced to the value in field    |

The "opposite of last pulse played" rule for `0x10` / `0x11` / etc. is what
makes the next pulse produce a real edge instead of extending the current
hold. With toggle-first `add_pulse`, this happens automatically: after the
last pulse of a data block, `@level` equals that pulse's level; the next
`add_pulse` toggles, producing the edge.

The spec also notes:

> "If there is no pause between two data blocks then the second one should
> follow immediately; not even so much as one T-state between them."

So zero-pause inter-block transitions must not introduce dead time.

## Inter-block Pause Encoding

A pause of `P` milliseconds produces two pulses:

1. A 1 ms (3,500 T-states at 3.5 MHz) pulse at the **opposite** of the last
   pulse level. This completes the previous half-cycle so the loader sees
   the trailing edge at the right moment.
2. A `(P − 1)` ms pulse forced to LOW, regardless of where natural
   alternation would have taken the level.

Total duration: `P × 3,500` T-states. The post-pause level is LOW per §2.
A pause shorter than 1 ms is degenerate; in practice every real `.tzx`
uses at least a few ms.

A pause of 0 ms following a data block is **not** a stop. The distinction
between "0 ms pause" (do nothing) and "stop the tape" (block 0x20 with
duration 0) is preserved.

## References

- TZX specification v1.20 (Tomaz Kac / Martijn van der Heide)
  ([upstream](https://k1.spdns.de/Develop/Projects/zasm/Info/TZX%20format.html),
  [local copy](../external/k1.spdns.de%20-%20TZX%20format.html)).
- World of Spectrum mirror of the same spec
  ([local copy](../external/worldofspectrum.net%20-%20TZX%20format.html)).
- FUSE source `libspectrum/tape_block.c` - independent reference
  implementation of pulse semantics.
- `playtzx.c` (Tomaz Kac) - original TZX-to-audio reference player.

## Emulator Notes

Every documented block is framed by its own fields. Blocks that are not
played show as a "Not played" row. Unknown blocks with ID ≥ 0x20 are skipped
via the General Extension Rule; IDs < 0x20 end the tape. Archive Info (0x32) is
read string by string and its length field is not used.

A block that is malformed, or runs past the end of the file, ends the tape and
the blocks before it still play. libspectrum refuses the whole file in that
case.

Block-by-block coverage:

| Block ID                              | Status                             |
| ------------------------------------- | ---------------------------------- |
| 0x10                                  | ✓ Full pilot + sync + data + pause |
| 0x11                                  | ✓ Full custom timing               |
| 0x12                                  | ✓ Repeated pulse generation        |
| 0x13                                  | ✓ Per-pulse array                  |
| 0x14                                  | ✓ No pilot/sync, custom timing     |
| 0x15                                  | ✓ Run-length merged into pulses    |
| 0x19                                  | ✓ Symbol tables, pilot + data      |
| 0x20                                  | ✓ Pause or halt                    |
| 0x21, 0x22                            | ✓ Group name captured for UI       |
| 0x24, 0x25                            | ✓ Single-level loop                |
| 0x2A                                  | ✓ Stop in 48K mode                 |
| 0x2B                                  | ✓ Level forced                     |
| 0x30-0x35                             | ✓ Text captured for UI             |
| 0x5A                                  | ✓ Skipped (glue block)             |
| 0x23, 0x26, 0x27                      | ✓ Jump, Call Sequence, Return      |
| 0x28                                  | ✓ Plays on with the next block     |
| 0x16-0x18, 0x34, 0x40                 | Framed, not played                 |
| others ≥ 0x20                         | Skipped via extension rule         |

Nested loops are not enforced; a Loop Start inside an active loop
replaces the outer loop's state. This matches common players and is
sufficient for every real-world `.tzx` encountered so far.

There is **no ROM trap** for the `LD-BYTES` entry on TZX (unlike TAP),
and **no accelerated-loader** detection. Every byte is delivered through
real-time pulse playback, which makes timing bugs visible immediately but
guarantees that any tape that loads here also loads on a real Spectrum
without special help. Direct Recording (0x15) holds each run at the level of
its samples.

A zero-length pulse in blocks 0x12 and 0x13 is an edge that takes no time: it
toggles the level and stores no pulse, so a pair of them, which is how loaders
use them, leaves the level as it was. An empty Standard Speed block (0x10)
plays the header pilot, the sync pulses and the pause.

Source files: `src/spectrum/tape/tzxfile.cr` (parser),
`src/spectrum/tape/tape.cr` (pulse stream, `add_pulse` /
`add_pulse_at` / `add_stop_marker` / `ear_bit`).

Regression tests in `spec/spectrum/tzxfile_spec.cr` gate the
pause-polarity rule against a synthetic 100 ms pause and against the
Renegade Speedlock-4 tape. `spec/spectrum/tape_spec.cr` covers
toggle-first edge generation.
