# Custom Tape Loaders

A working notebook of custom tape loaders we've encountered, their pulse-stream
fingerprints, and the current emulator state for each. Useful both as a
"what's expected" reference when debugging a new loader and as a record of
what works / what doesn't so we know where to focus future tape-engine work.

For the underlying TZX format and the emulator's pulse model, see
[`file_formats/tzx.md`](file_formats/tzx.md). For the debug tooling used to trace these
loaders (`trace-tape`, `disasm`, `dump-screen`, etc.) the canonical
mechanism is the `.escript` format - see [`escript.md`](escript.md) and
the API in `src/api/tape_trace.cr`.

## Fingerprinting checklist

When a tape fails to load, write a script (`fingerprint.escript`) that
boots, drives `LOAD ""`, and traces the tape:

```text
machine 128k
load    /path/to/game.tzx
trace-tape pc-out=/tmp/pc.tsv

@F60   press ENTER
@F80   tape-play

@F6000 dump-screen /tmp/load.png
@F6001 stop
```

Run it: `bin/telly-peppr --headless --script fingerprint.escript`.

The trace summary on stderr shows the hottest CPU PCs. Then for each
suspicious PC, add a `disasm` event before the `stop`:

```text
@F2200 disasm 0x80AA count=24 /tmp/inner-loop.txt
```

A custom loader's edge-detect routine almost always lives in upper RAM
(`$8000+`) and shows up as the dominant PC on the histogram. The
disassembly will quickly show whether you're looking at:

- A tight `IN A,(0xFE) / RRA / XOR C / JR Z, ...` polling loop (most
  loaders).
- A `DJNZ` / `DEC HL` nested delay (timed pause, often used to skip
  pilot-tone leadin).
- A `HALT` loop (frame-locked delay; rarer but present in some loaders).

## Loader catalogue

### Standard ROM (`LD-BYTES` at `$0556`)

The baseline. Plain `.tap` files and TZX `0x10` blocks use this. Reads
`667 / 735` sync, expects `2168` T-state pilots, samples bit 6 of port
`$FE` in a tight loop at `$05F3` (`LD-EDGE-1`). Edge-counting only -
polarity-agnostic.

**Status**: works.

### Bleepload (Firebird, e.g. *Bubble Bobble*)

Custom loader with `"OCEAN SOFTWARE LIMITED" / "PAUL OWENS" / "PROTECTION SYSTEM"` ?
No - that's POk. Bleepload's loader strings are `"Loading"`, `"Block ?"`,
`"Searching"`, `"Rewind to"` (visible inside the BASIC autoloader's code
block). Per-block pilots ~250 pulses (much shorter than ROM's 3223),
sometimes a long `0x12 PureTone` preamble (~4664 pulses) before the first
turbo block.

Some Bleepload TZX files have **swapped sync** (`735 / 667` instead of
`667 / 735`) as a fingerprint. With our toggle-first `add_pulse`, both
sync orderings work.

**Status**: works (`Bubble_Bobble-BleepLoad.tzx` and `BubbleBobble.tzx`
both load on 48K and 128K).

### Speedlock (5 / 6 / 7)

Multi-stage encrypted loader by David Aubrey-Jones. Distinctive features:

- A long `0x12 Pure Tone` block early on as a "decryption tone" (often
  inside a `0x21 Group "Decryption Tone"`).
- One-byte `0x14 PureData` blocks (single-bit "marker" payloads).
- Multiple turbo blocks (`0x11`) with custom timings - pilot ~2165,
  zero ~564, one ~1129. Sync usually `667 / 735` but varies between
  variants.

**Status**: works for the variants we have on disk
(`BubbleBobble-SpeedLock5.tzx`,
`Target - Renegade [SpeedLock 7].tzx`,
`The Fury [SpeedLock 6].tzx`).

### Paul Owens Protection System (POk / POPS)

Bespoke Ocean loader. Famous for being one of the strictest tests of
emulator timing accuracy. Identifiable by:

- The strings `"OCEAN SOFTWARE LIMITED" / "PAUL OWENS" / "PROTECTION SYSTEM"`
  inside the BASIC autoloader (block 2 of the TZX).
- **Symmetric sync** on every turbo block (`sync1 == sync2`). Real sync
  values cycle through 685, 725, 765, 805, 845, 885 in pseudorandom order.
- **Per-block timing jitter**: pilot length walks 2196 → 2208, zero/one
  pulses jitter ±5 T-states across blocks. Anti-piracy fingerprint.
- `used_bits = 1` on the bulk data blocks (loader packs at 1 bit per
  "byte slot" so it can vary edge timing freely).
- 8-byte "key" blocks immediately before each large data block.
- Flag byte `0x98` (rather than `0xFF`) on data blocks.
- A `0x2A StopIf48K` mid-stream and `0x20 Pause 0` between sides (Ocean
  multiload).

#### Loader anatomy (`Rainbow Islands`)

Block 2 of the TZX is a 3,872-byte std-speed block that ROM loads as
"BASIC". It's actually a stage-1 decoder embedded in REM strings plus a
`CHEBICHEV` polynomial table (visible with `strings`). It unpacks the
real loader into upper RAM (`$8000+`).

After ROM has read blocks 1 & 2, BASIC `RANDOMIZE USR`s into the unpacked
loader. Hot PCs we've identified:

| PC      | Role                                                             |
|---------|------------------------------------------------------------------|
| `$8215` | Stage-1 entry (init: stash key bits, set up pulse comparator)    |
| `$80AA` | Inner edge-detect loop (`IN A,($FE) / RRA / XOR C / AND $20`)    |
| `$809E` | Edge-detect entry (`LD A,$16` priming + INC B counter)           |
| `$8225` | Timed delay loop - `DJNZ $8225` × `DEC HL`, ~3.5M T-states (~1s) |
| `$8238` | Pulse-width verify (`LD A,$C6 / CP B / JR NC, fail`)             |
| `$86DA` | Stage-2 edge-detect (used after the first checkpoint on 48K)     |

The `$8225` delay is `LD HL,$0415; DJNZ $8225; DEC HL; LD A,H; OR L; JR NZ`
- pure counter-based. Math: `1045 outer × (256 inner × 13 + 26) ≈ 3,504,000`
T-states. That's exactly 1 second at 3.5 MHz, regardless of frame rate.
The loader uses this delay to *skip pilot lead-in* before measuring the
remaining pilot for sync detection.

#### Status

- **48K (`--machine 48k`)**: loads through the first stage and reaches
  the multi-load `STOP TAPE AND PRESS ANY KEY` checkpoint on screen.
- **128K (`--machine 128k`)**: loads to the title screen.

Both modes now progress through stage-1 (`$80AA`) into stage-2
(`$86DA`) exactly as a real Spectrum would.

#### Root cause of the original 128K stall

The bug was **double contention** in `Memory128K`. The CPU tick
handlers call `memory.contend()` at T1 of each M-cycle (the canonical
contention application point - see the comment in `Memory48K#read`).
But `Memory128K#read` and `#write` *also* called `contend()` at T2 of
the read/write, so every contended access on 128K paid contention
twice.

For POk specifically:

- The visible `$8225` delay loop lives in slot 2 (uncontended), so it
  was unaffected.
- But every IRQ-driven `PUSH AF / PUSH HL` to the system-stack in slot
  1 (`$5C00+`) hit double contention. Over thousands of stack pushes
  during loading, this accumulated to ~200k T-states of phantom delay
  per gap on 128K - enough that POk's pulse-width verify (`CP $C6;
  JR NC, fail`) rejected every read after the timed delay.
- The same overrun appeared in ROM-only inter-block gaps too, because
  ROM's BASIC interpreter also stacks frequently to slot 1.

After fixing `Memory128K` to defer contention to the CPU (matching
`Memory48K`'s design), the 128K loop in `tools_dev/dev/loop_bench.cr` runs in
~4,407,000 T-states (was ~4,545,000) - within ~24k of 48K's
~4,431,000, with the small remaining delta a real frame-phase
difference between the two contention tables.

#### Workarounds

- Use `--machine 48k` for now; the loader gets through the first stage.
- For full multi-section loading, the multi-load checkpoint needs a
  keypress - schedule a `press` event in your script or wire a future
  `tape_resume` API.

## Where the trace falls short

For loaders this strict, the EAR-sample log and PC histogram aren't
enough on their own. Useful extensions if we keep chasing 128K POk:

- **Per-instruction T-state count vs reference.** Drift accumulates over
  millions of cycles; a single mistimed instruction (e.g. a contended
  `INI` or a wrong `OUT` cost) is enough.
- **Border-stripe waveform comparison against FUSE.** POk's loading
  stripes are a direct visual signature of timing. Diff our stripes
  against a known-good capture to localise the drift.
- **Memory-bus contention probe.** On 128K with bank N in slot 3, count
  the contention cycles applied vs the spec for each scanline.

## Adding a new loader to the catalogue

When you encounter a tape that fails:

1. Identify the loader (strings inside the BASIC block, distinctive sync
   pattern, known game/publisher pairing).
2. Add an entry under "Loader catalogue" with: identification fingerprint,
   loader anatomy (hot PCs after disassembly), current status.
3. If it works, that's it. If it doesn't, capture the failure mode (which
   stage it gets to, what the screen shows, the trace summary) so future
   debugging starts from a known baseline.
