# ZX Spectrum Tape Loader Detection

Reference document for identifying custom tape loaders from TZX/TAP file content.
Useful for tagging filenames, displaying loader info in the UI, or accelerating known loaders.

---

## Background

All ZX Spectrum commercial loaders are mutations of the ROM's `LD-SAMPLE` loop at `$05ED`. The inner edge-detect sequence is:

```asm
INC B          ; 04     - overflow check
RET Z          ; C8     - return if overflow
LD A,$7F       ; 3A 7F  - keyboard row
IN A,($FE)     ; DB FE  - read port
RRA            ; 1F     - EAR bit into carry
RET NC         ; D0     - SPACE aborts load  ← KEY BYTE
XOR C          ; A9     - toggle expected edge
AND $20        ; E6 20  - EAR bit mask
JR Z,...       ; 28 xx  - loop if no edge
```

The byte **immediately after `RRA` (`0x1F`)** is the single most reliable fingerprint. Each loader family substitutes a different instruction here.

---

## Canonical Loader List (ZXDB)

The authoritative reference is the **ZXDB open database**
(`github.com/zxdb/ZXDB`). Its `schemetypes` table defines 48 protection
scheme codes used across all Spectrum releases. Its `downloads` table
maps individual game releases to a `schemetype_id`, allowing game-title
→ loader lookup.

| ZXDB Code   | Loader Name                  |
| ----------- | ---------------------------- |
| `S1`        | SpeedLock 1                  |
| `S2`        | SpeedLock 2                  |
| `S-`        | SpeedLock 2.5                |
| `S3`        | SpeedLock 3                  |
| `S+`        | SpeedLock 3.5                |
| `S4`        | SpeedLock 4                  |
| `S5`        | SpeedLock 5                  |
| `S6`        | SpeedLock 6                  |
| `S7`        | SpeedLock 7                  |
| `BL`        | Firebird BleepLoad           |
| `AL`        | Alkatraz Protection System   |
| `A2`        | Alkatraz 2                   |
| `PO`        | Paul Owens Protection System |
| `DL`        | Dinaload                     |
| `PD`        | Poliload                     |
| `SE`        | Search Loader                |
| `PW`        | Power-Load                   |
| `CY`        | Cyberlode 1.1                |
| `SL`        | SoftLock                     |
| `FL`        | Flash Loader                 |
| `HS`        | Hewson Slowload              |
| `UL`        | Elite Uni-Loader             |
| `EL`        | The Excelerator Loader       |
| `ZY`        | Zydroload                    |
| `IL`        | Injectaload                  |
| `C2`        | Chromoload 2                 |
| `HL`        | Haxpoc-Lock                  |
| `ZL`        | Ramsoft's ZetaLoad           |
| `AC`        | Activision Loader            |
| `DI`        | Digital Integration          |
| `ED`        | ED                           |
| `EG`        | The Edge                     |
| `FT`        | FTL                          |
| `GA`        | Gargoyle                     |
| `H`         | H                            |
| `JL`        | Jet-Load                     |
| `LD`        | LOADER                       |
| `LL`        | Lenslok                      |
| `ML`        | Multiload                    |
| `PL`        | Players                      |
| `SU`        | Sinclair User                |
| `WV`        | WV                           |
| `ZV`        | ZV                           |
| `CL`        | Unspecified custom loader    |
| `--`        | None (standard ROM loader)   |
| `++`        | Undetermined                 |

Additional loaders documented by Alessandro Grussu's Loading Schemes catalog (not all in ZXDB):
Busy Soft, Gremlin (v1 and v2), Hyper-Loading, Jon North, LazerLoad 48, Micromega, Microprose,
Mikro-Gen, Novaload 48, ODEload, Really-quite-fast loader, Richlock, Sentient,
Software Projects, Sprite Novaload, UnilODE/Speedlock Associates.

---

## Detection Strategy

Detection should be applied in layers; first match wins.

### Layer 1 - TZX Archive Info block (Block `0x32`, field type `0x07`)

The TZX format defines field type `0x07` in Block `0x32` (Archive Info)
as **"Protection scheme/loader"**. Well-curated TZX files from World of
Spectrum often have this already populated with a human-readable string
such as `"Speedlock 7"` or `"Alkatraz"`.

**Parsing:**

```text
TZX header: 10 bytes ("ZXTape!\x1a" + major + minor version)
Each block: 1-byte ID, then ID-specific body

Block 0x32 body:
  total_length: u16le
  num_strings:  u8
  for each string:
    type: u8   ← 0x07 = protection scheme
    len:  u8
    text: len bytes (ASCII)
```

Return the text of the field with type `0x07` directly as the loader name.

### Layer 2 - Raw string scan

Read the full file as binary and search case-insensitively for known
ASCII strings. Many loaders embed their name in BASIC autoloaders, text
description blocks (Block `0x30`/`0x31`), or binary code blocks.

Also check Group Start block (`0x21`) names - SpeedLock uses a group named `"Decryption Tone"`.

**Fingerprint table (ordered; first match wins):**

| Detected string(s)                                                     | Loader tag            |
| ---------------------------------------------------------------------- | --------------------- |
| `"speedlock 7"` or `"speed lock 7"`                                    | `SpeedLock 7`         |
| `"speedlock 6"` or `"speed lock 6"`                                    | `SpeedLock 6`         |
| `"speedlock 5"` or `"speed lock 5"`                                    | `SpeedLock 5`         |
| `"speedlock 4"` or `"speed lock 4"`                                    | `SpeedLock 4`         |
| `"speedlock 3.5"` or `"speed lock 3.5"`                                | `SpeedLock 3.5`       |
| `"speedlock 3"` or `"speed lock 3"`                                    | `SpeedLock 3`         |
| `"speedlock 2.5"` or `"speed lock 2.5"`                                | `SpeedLock 2.5`       |
| `"speedlock 2"` or `"speed lock 2"`                                    | `SpeedLock 2`         |
| `"speedlock 1"` or `"speed lock 1"`                                    | `SpeedLock 1`         |
| `"speedlock"`, `"speed lock"`, or group `"Decryption Tone"`            | `SpeedLock`           |
| `"bleepload"`, `"bleep load"`, `"Rewind to"`, or `"BLEEPLOAD TRIGGER"` | `BleepLoad`           |
| `"paul owens"`, `"PROTECTION SYSTEM"`, or `"OCEAN SOFTWARE"`           | `Paul Owens`          |
| `"alkatraz 2"`                                                         | `Alkatraz 2`          |
| `"alkatraz"`                                                           | `Alkatraz`            |
| `"dinaload"` or `"dina load"`                                          | `Dinaload`            |
| `"dinamic"`                                                            | `Dinamic loader`      |
| `"poliload"` or `"poli load"`                                          | `Poliload`            |
| `"search loader"` or `"D.G.COOKE"`                                     | `Search Loader`       |
| `"power-load"` or `"powerload"`                                        | `Power-Load`          |
| `"cyberlode 1.1"`                                                      | `Cyberlode 1.1`       |
| `"cyberlode"`                                                          | `Cyberlode`           |
| `"softlock"` or `"softlok"`                                            | `SoftLock`            |
| `"flash loader"`                                                       | `Flash Loader`        |
| `"slowload"` or `"hewson load"`                                        | `Hewson Slowload`     |
| `"uni-load"`, `"uniload"`, or `"uni load"`                             | `Elite Uni-Loader`    |
| `"excelerator"`                                                        | `Excelerator`         |
| `"zydroload"`                                                          | `Zydroload`           |
| `"injectaload"`                                                        | `Injectaload`         |
| `"chromoload 2"`                                                       | `Chromoload 2`        |
| `"chromoload"`                                                         | `Chromoload`          |
| `"haxpoc"`                                                             | `Haxpoc-Lock`         |
| `"zetaload"` or `"zeta load"`                                          | `ZetaLoad`            |
| `"arnold protection"`                                                  | `ARNOLD Protection`   |
| `"novaload"` or `"nova load"`                                          | `Novaload`            |
| `"multiload"` or `"multi load"`                                        | `Multiload`           |
| `"jet-load"` or `"jetload"`                                            | `Jet-Load`            |
| `"digital integration"`                                                | `Digital Integration` |
| `"ftl loader"`                                                         | `FTL`                 |

### Layer 3 - Z80 byte fingerprinting

Scan the binary payload of Block `0x10` (Standard) and Block `0x11`
(Turbo) data blocks for the `LD-SAMPLE` inner loop. Find the byte
sequence `0x04` (INC B) or `0x05` (DEC B) followed eventually by
`0xDB 0xFE` (IN A,(0xFE)) and `0x1F` (RRA), then inspect the next byte:

| Byte after `0x1F`                     | Loader                                      |
| ------------------------------------- | ------------------------------------------- |
| `0xA9` directly (no intervening byte) | SpeedLock (all versions) - RET NC is absent |
| `0x00` (NOP)                          | BleepLoad                                   |
| `0xC8` (RET Z)                        | Paul Owens Protection                       |
| `0xA7` (AND A)                        | Microsphere                                 |
| `0xD0` (RET NC)                       | Standard ROM or close variant               |

Additional structural fingerprints:

- Loop starts with `0x20 0x03` (JR NZ, +3) → **Alkatraz** family
- Loop starts with `0x05` (DEC B instead of INC B) → **Digital Integration**
- `AND $40` (`0xE6 0x40`) instead of `AND $20` → **Search Loader** family
- `LD A,$FF` (`0x3A 0xFF`) instead of `$7F` → **Dinaload**

---

## Per-Loader Technical Details

### SpeedLock (versions 1-7)

- **Z80 fingerprint:** `RET NC` is absent from the edge-detect loop; `RRA` (`0x1F`) is immediately followed by `XOR C` (`0xA9`).
- **TZX structure:** Long Block `0x12` (Pure Tone) "decryption tone"
  block, often inside a Block `0x21` Group named `"Decryption Tone"`.
  One-byte Block `0x14` (Pure Data) blocks used as single-bit marker
  payloads. Multiple Block `0x11` turbo data blocks with timing:
  pilot ~2165, zero ~564, one ~1129 T-states.
- **String:** ASCII `"SPEEDLOCK"` present in Stage 1 binary code block.
- **Version differentiation:** String `"SPEEDLOCK N"` (N = 1-7) in code; also distinguishable by `LD A,R` / `LD R,A` (`ED 5F` / `ED 4F`) usage (present from v5+).
- **Composite sync pattern (Block `0x13`):** 7-pulse sequence `[2450, 1225, 815, 815, 815, 1225, 2450]` T-states.

### BleepLoad (Firebird)

- **Z80 fingerprint:** `NOP` (`0x00`) replaces `RET NC` after `RRA`.
- **TZX structure:** Series of ~250-byte headerless blocks with very
  short (~250 pulse) or absent pilot tones. The final block includes an
  8-byte **trigger block**: cipher start (2 bytes LE), RAM decrypt
  start (2 bytes LE), RAM decrypt end+1 (2 bytes LE), execution address
  (2 bytes LE).
- **Strings:** `"Loading"`, `"Block ?"`, `"Searching"`, `"Rewind to"` visible in BASIC block.
- **Block count:** Always ~46 blocks before loading screen, ~142 main game data blocks.
- **Swapped sync variant:** Some TZX files have sync1/sync2 swapped: `735/667` instead of `667/735`.

### Paul Owens Protection System (Ocean Software)

- **Z80 fingerprint:** `RET Z` (`0xC8`) replaces `RET NC` after `RRA`. Data blocks use flag byte `0x98` (not the usual `0x00`/`0xFF`).
- **Strings:** `"OCEAN SOFTWARE LIMITED"`, `"PAUL OWENS"`, `"PROTECTION SYSTEM"` in BASIC autoloader (block 2).
- **TZX structure:** Symmetric sync (`sync1 == sync2`), cycling through
  685, 725, 765, 805, 845, 885 T-states. `used_bits = 1` on bulk data
  blocks. 8-byte "key" blocks before each large data block. Block
  `0x2A` (Stop if 48K) mid-stream.
- **Hot PCs:** `$8215` (entry), `$80AA` (inner loop), `$8225` (1s timed delay), `$86DA` (stage-2 edge-detect).

### Alkatraz / Alkatraz 2

- **Z80 fingerprint:** Loop starts with `JR NZ, +3` (`0x20 0x03`) followed by `JP <escape>` (`0xC3 xx xx`). Uses `RET Z` (`0xC8`) instead of `RET NC`.
- **Alkatraz 2:** Uses `RET` instead of `JP` at the escape point.
- **MakeTZX parameters:** `xorbyte=$C1`, `addbyte=$11`.

### Dinaload (Dinamic)

- **Z80 fingerprint:** `LD A,$FF` (`0x3A 0xFF`) instead of `$7F` - masks the full keyboard row rather than just one row.

### Search Loader (Gremlin Graphics / Steve Marsden)

- **Z80 fingerprint:** `LD A,$00` instead of `$7F`; `RRA` removed entirely; tests `AND $40` (`0xE6 0x40`) rather than `$20`.
- **Variant (Lotus/later Gremlin):** Uses `$7F` but still drops `RRA`; uses `RET C` + `NOP` instead of a single return.
- **String:** `"D.G.COOKE"` or `"SEARCH 19"` sometimes visible.

### Digital Integration

- **Z80 fingerprint:** Loop starts with `DEC B` (`0x05`) instead of `INC B` (`0x04`). No `LD A` before `IN A,($FE)`. Uses `JP Z` (`0xCA xx xx`) instead of `JR Z`.

---

## TZX Block Reference (for parsing)

```text
Header: "ZXTape!\x1a" (8 bytes) + major (1) + minor (1) = 10 bytes total

Block IDs:
  0x10  Standard Speed Data: pause_ms(2), len(2), data[len]
  0x11  Turbo Speed Data: pilot_len(2), sync1(2), sync2(2), zero(2), one(2),
                          pilot_count(2), used_bits(1), pause_ms(2), len(3), data[len]
  0x12  Pure Tone: pulse_len(2), count(2)
  0x13  Pulse Sequence: count(1), pulses[count*2]
  0x14  Pure Data: zero(2), one(2), used_bits(1), pause_ms(2), len(3), data[len]
  0x20  Pause/Stop: pause_ms(2)  [0 = stop the tape]
  0x21  Group Start: name_len(1), name[name_len]
  0x22  Group End: (no body)
  0x2A  Stop if 48K: length(4) [always 0]
  0x30  Text Description: text_len(1), text[text_len]
  0x31  Message Block: display_time(1), text_len(1), text[text_len]
  0x32  Archive Info: total_len(2), num_strings(1),
                      then per string: type(1), len(1), text[len]
                      type 0x01 = title, 0x02 = publisher, 0x03 = author,
                      0x04 = year, 0x05 = language, 0x06 = game type,
                      0x07 = protection scheme  ← loader name if present
  0x33  Hardware Type: num(1), entries[num*3]
  0x35  Custom Info: id[16], len(4), data[len]
  0x5A  Glue Block: 9 bytes

  For unknown IDs >= 0x30: 4-byte length prefix, then skip that many bytes.
```

---

## Relevant Tools & References

- [ZXDB](https://github.com/zxdb/ZXDB) - Canonical loader database;
  `schemetypes` + `downloads` tables.
- [Fuse emulator `loader.c`](https://github.com/speccytools/fuse) -
  42-state FSM runtime loader detector; accelerates known loaders.
- [MakeTZX](https://github.com/mincebert/maketzx) - Detects Alkatraz,
  BleepLoad, SoftLock, SpeedLock, ZetaLoad, Paul Owens from WAV.
- [Alessandro Grussu - Loading Schemes](https://www.alessandrogrussu.it/loading/Schemes/schemes.html)
  ([local](external/alessandrogrussu.it%20-%20Loading%20Schemes.html)) -
  Catalog of ~43 loaders with example games.
- [Sinclair Wiki - Loading Routine Cores](https://sinclair.wiki.zxnet.co.uk/wiki/Loading_routine_%22cores%22)
  ([local](external/sinclair.wiki.zxnet.co.uk%20-%20Loading%20routine%20cores.html)) -
  Full Z80 assembly for 11 loader core variants.
- [TZX format spec](https://worldofspectrum.net/TZXformat.html)
  ([local](external/worldofspectrum.net%20-%20TZX%20format.html)) -
  Official block format reference.
- [TZX Vault - BleepLoad list](https://tzxvault.org/bleep.htm) -
  130+ BleepLoad games.
- [BleepLoad deep dive - Luigi Di Fraia](https://luigidifraia.wordpress.com/2017/11/12/some-insight-on-bleepload-trigger/)
  ([local](external/luigidifraia.wordpress.com%20-%20BleepLoad%20trigger.html)) -
  BleepLoad trigger block structure.
- [Craig's Retro Computing - Commercial Protection Systems](https://craigsretrocomputingpage.eu5.org/howtohack/commercialprotectionsys.html)
  ([local](external/craigsretrocomputingpage%20-%20Commercial%20Protection%20Systems.html)) -
  Human-readable loader descriptions.
