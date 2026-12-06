# Emulator Script Format (`.escript`)

A line-oriented script format for driving the emulator over time: load a
file, schedule keypresses, dump memory or screen at known T-states, snapshot
state, and stop the run cleanly. Designed for reproducible debug sessions
that survive in version control alongside the rest of the project.

## Invocation

```bash
# Run a script in the GUI (default).
bin/telly-peppr --script path/to/session.escript

# Run a script headless.
bin/telly-peppr --headless --script path/to/session.escript
```

`--script` is mutually exclusive with the positional file argument. The
`machine` and `load` directives inside the script supply that information
instead.

## File structure

A script is a UTF-8 text file. Each non-blank, non-comment line is exactly
one of:

- A **directive** (no anchor) - applied once at script start, in file order.
- An **event** (has an anchor) - fires when the CPU reaches the anchored
  time.

All directives must precede the first event. Mixing directives between
events is a parse error.

### Lexical rules

| Element     | Rule                                                                                                         |
| ----------- | ------------------------------------------------------------------------------------------------------------ |
| Comments    | `#` to end of line. Allowed on their own line or after any token.                                            |
| Whitespace  | Spaces and tabs separate tokens. No line continuations.                                                      |
| Blank lines | Ignored.                                                                                                     |
| Identifiers | Verbs and named-arg keys: `[a-z][a-z0-9-]*` (kebab-case).                                                    |
| Numbers     | Decimal `2000000`, underscored `2_000_000`, hex `0x4000` or `$4000`. Underscores allowed inside any literal. |
| Strings     | Bare tokens (no spaces, no `#`, no `"`). For paths with spaces, wrap in `"..."`. No escape sequences.        |
| Args        | Positional first, then named (`key=value`). Order within each group is verb-specific.                        |

### Anchors

Events are prefixed with one of:

| Form     | Meaning                                                                                      |
| -------- | -------------------------------------------------------------------------------------------- |
| `@T<n>`  | Absolute T-state. Fires when `cpu.tstates >= n`.                                             |
| `@F<n>`  | Absolute frame. Converted to T-states at parse time using the active machine's frame length. |
| `@+T<n>` | Relative: `n` T-states after the previous anchor.                                            |
| `@+F<n>` | Relative: `n` frames after the previous anchor.                                              |

The number after `@T`, `@F`, `@+T`, `@+F` follows the standard number
syntax (decimal / underscored / hex).

**Ordering rule:** anchored events must be in non-decreasing time order.
Out-of-order anchors are a parse error. Multiple events at the same anchor
fire in file order.

**Frame conversion:** `@F` requires the `machine` directive to have been
parsed first. Frame length is 69888 T-states for `48k`, 70908 for `128k`, `+2`, `+2A`, and `+3`, and 71680 for `pentagon`.

## Directives (header only)

All required unless marked optional. Must appear before the first event.

| Directive  | Args                                                               | Description                                                                                                  |
| ---------- | ------------------------------------------------------------------ | ------------------------------------------------------------------------------------------------------------ |
| `machine`  | `48k` \| `128k` \| `+2` \| `+2A` \| `+3` \| `pentagon` \| `zxpoly` | **Required.** Sets the machine model.                                                                        |
| `snapshot` | `path`                                                             | Optional. Loads a snapshot. Accepted extensions: `.z80`, `.sna`, `.szx`, `.ezx`, `.dux`, `.rzx`, `.zxp`.     |
| `tape`     | `path`                                                             | Optional. Attaches a tape. Accepted extensions: `.tap`, `.tzx`.                                              |
| `floppy`   | `path`                                                             | Optional. Inserts a +3 floppy. Accepted extensions: `.dsk`. Requires `machine +3`.                           |
| `betadisk` | `path`                                                             | Optional. Inserts a Beta Disk. Accepted extensions: `.trd`, `.scl`. Requires `machine pentagon` or `zxpoly`. |

The four file-loading directives may be combined as long as the machine
supports each one (e.g. `snapshot foo.z80` plus `tape bar.tzx` on 48K).
Each may appear at most once.

Example header:

```text
machine 48k
snapshot "Chuckie Egg.z80"
```

## Event verbs

### Input

| Verb       | Args                     | Notes                                                               |
| ---------- | ------------------------ | ------------------------------------------------------------------- |
| `key-down` | `KEY`                    | Presses a key (or compound) and leaves it down.                     |
| `key-up`   | `KEY`                    | Releases a key (or compound).                                       |
| `press`    | `KEY` `[hold=<n>(f\|t)]` | Presses then releases after the hold time. `hold` defaults to `5f`. |
| `joy-down` | `DIR`                    | Holds a joystick direction (`Up`/`Down`/`Left`/`Right`/`Fire`).     |
| `joy-up`   | `DIR`                    | Releases a joystick direction.                                      |

Joystick events drive every interface type currently enabled on the emulator
(Kempston by default). Use `Api::TellyPeppr#joystick_enable` from a host wrapper
to switch which interfaces are active, or just leave Kempston on for the
common case.

`KEY` is either a single Spectrum key name (see
[Appendix: Key names](#appendix-key-names)) or a compound joined with `+`,
e.g. `SYMBOL+P` (which produces `"` in 48K BASIC). Components are pressed
together, held, and released together. Names are case-sensitive.

#### Timing recommendations

The Spectrum ROM scans the keyboard during the 50 Hz interrupt routine.
For reliable input:

- Hold a key down for **at least 2-3 frames** so the IRQ scan catches it.
  The default `hold=5f` is comfortable.
- Leave **at least 1 frame** between consecutive presses of the same key
  so the ROM debouncer sees the up-then-down transition. 5-7 frames is a
  safe gap.
- For compound keys, the modifier (`SYMBOL` / `CAPS`) and the second key
  go down together within the same `press`; the runner handles ordering.
- **Wait for the ROM to settle before the first press.** The 48K BASIC
  editor only accepts keys after the power-on memory test completes
  (~F260). The 128K boot menu finishes drawing around F80. Pressing
  earlier silently drops the keystroke - this is the most common cause
  of "my LOAD script does nothing".

### Tape

| Verb        | Args | Notes            |
| ----------- | ---- | ---------------- |
| `tape-play` | -    | Starts the tape. |
| `tape-stop` | -    | Stops the tape.  |

To drive a tape loader from boot, compose `press` events with `tape-play`
explicitly. See the worked examples below for 48K and 128K patterns.

### Tracing

| Verb         | Args                             | Notes                                                                                         |
| ------------ | -------------------------------- | --------------------------------------------------------------------------------------------- |
| `trace-tape` | `[ear-out=path]` `[pc-out=path]` | Header-only. Enables tape EAR / PC sampling. Without `out=` paths, only a summary is printed. |

### Dumps

| Verb            | Args                                                   | Notes                                                                                                                                                                                                                                                                                                                                                        |
| --------------- | ------------------------------------------------------ | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| `save-snapshot` | `path`                                                 | Writes a JSON snapshot (CPU regs, BASIC sysvars, tape state, paging state).                                                                                                                                                                                                                                                                                  |
| `dump-mem`      | `addr:len` `path`                                      | Writes raw memory bytes.                                                                                                                                                                                                                                                                                                                                     |
| `dump-screen`   | `path` `[scale=<n>]` `[border\|half-border]` `[blend]` | Exports framebuffer as PNG. `scale` defaults to 1. `border` includes the full per-machine border; `half-border` crops to 288x216 (16 px L/R, 12 px T/B - exactly 4:3); omit both for paper-only 256x192. On `zxpoly` every size is doubled (640x480, 576x432, 512x384). Flags are mutually exclusive. `blend` averages with the previous frame (gigascreen). |
| `disasm`        | `addr` `[count=<n>]` `path`                            | Writes `count` disassembled instructions starting at `addr`. `count` defaults to 32.                                                                                                                                                                                                                                                                         |

`addr:len` for `dump-mem` is two numbers separated by a colon (e.g.,
`0x4000:0x1B00` or `16384:6912`).

For `save-snapshot`, `dump-mem`, and `disasm`, the literal path `-` writes to
stdout instead of a file. This is the path used by the golden-file test
runner (`make golden`) and is convenient for piped smoke checks:

```bash
bin/telly-peppr --headless --script my-smoke.escript | jq .pc
```

### Termination

| Verb         | Args                                     | Anchored? | Notes                                                                                                                                                                                                                                                    |
| ------------ | ---------------------------------------- | --------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `stop`       | -                                        | yes       | Unconditional terminator. Headless: exits the run. GUI: pauses the CPU (Resume via F6 or the Debugger panel).                                                                                                                                            |
| `stop-at-pc` | `addr[, addr…]` `[save-snapshot=<path>]` | no        | Conditional early-out. Stops the run when PC first matches any listed address. Headless: exits. GUI: pauses. With `save-snapshot=`, writes a snapshot at the stopping instruction; the extension of the path picks the format: `.z80`, `.sna` or `.szx`. |

## Termination semantics

### Headless mode

A script **must** declare exactly one anchored `stop` event. Without it, the
script could run indefinitely or exit at an undefined moment - both bad.
Missing `stop` is a parse error.

`stop-at-pc` is optional. If both are present, the run terminates at
whichever fires first.

After termination, deferred output (any remaining script-level dumps that
haven't fired yet) is **not** flushed. Schedule explicit dumps before your
`stop` if you want them.

`stop-at-pc` stops at the exact instruction (mid-frame) in headless mode.
Because a hit discards every pending event, a `save-z80` event can never
capture it. Use the `save-snapshot=` argument instead; the extension of the
path picks the format (`.z80`, `.sna` or `.szx`, in any case, and any other
extension is an error):

```text
stop-at-pc 0x7C46 save-snapshot=breakpoint.z80
@F3000 stop
```

`stop-at-pc 0x7C46 save-snapshot=breakpoint.szx` writes an SZX instead. The
argument may be given once. It is not the `save-snapshot` event of the Dumps
table, which writes a JSON state dump, and it replaces the `save-z80=` argument
`stop-at-pc` took before.

The `.sna` is written as everywhere else: the 49,179-byte file on a 48K
machine and the 128K variant on the 128K family, with port 0x1FFD left out on
the +2A and +3 (see [`sna.md`](file_formats/sna.md)). The `.szx` is the one the
Save state menu writes (see [`szx.md`](file_formats/szx.md)).

No file is written if the PC is never reached. In GUI mode the PC is checked
once per frame, so the snapshot is taken at the first frame boundary where PC
matches.

### GUI mode

Both `stop` and `stop-at-pc` are optional.

- Without either: the script's events fire on schedule, then the GUI keeps
  running normally with the user in control.
- With either: when the terminator fires, the CPU is paused (the GUI's
  existing pause mechanism - same as F6). The window stays open for
  inspection. Resume via F6 or the Debugger panel.

### Wall-clock timing

Headless runs as fast as the host CPU can execute. A `@T20_000_000` event
fires in tens of milliseconds.

GUI runs realtime-locked at 50 Hz. The same anchor takes ~5.7 seconds of
wall time to arrive.

### Unreachable events

Any anchored event scheduled after the unconditional `stop` is unreachable.
This is a parse error.

## Error model

### Parse errors

Reported as `<path>:<line>: <message>`. Examples:

```text
session.escript:3: unknown verb 'puts'
session.escript:7: anchor @F50 is before previous anchor @F60
session.escript:12: 'press' missing required arg KEY
session.escript:15: 'machine' directive must appear before any event
session.escript:20: headless script must contain exactly one anchored 'stop' event
session.escript:22: event scheduled after unconditional 'stop' is unreachable
session.escript:25: '@F' anchor requires 'machine' directive earlier in the file
```

### Runtime errors

A script-level error during execution (file not found for `load`, unknown
key for `press`, address out of range for `dump-mem`) prints the offending
line, the underlying error, and exits with status 2.

## Worked examples

### Take a screenshot

```text
machine 48k
snapshot "Chuckie Egg.z80"

@F100 dump-screen out.png
@F101 stop
```

### Drive a 48K tape loader (LOAD "")

In 48K BASIC keyword mode, `LOAD` is a single keypress (`J`), and `"` is
`SYMBOL+P`. The script types `LOAD "" ENTER` and starts the tape:

```text
# bug123: tape loader corrupts attribute area after IRQ handoff
machine 48k
tape    "Renegade.tzx"

@F260  press J                # LOAD keyword (after ROM init settles)
@F270  press SYMBOL+P         # opening "
@F280  press SYMBOL+P         # closing "
@F290  press ENTER
@F300  tape-play

@F500          dump-screen   pre-load.png
@T2_000_000    dump-mem      0x4000:0x1B00 screen-mid.bin
@T3_500_000    save-snapshot state-mid.json

stop-at-pc 0x055A             # ROM LD-BYTES exit - early out if loader finishes
@F2400     stop               # otherwise stop at frame 2400
```

### Drive a 128K tape loader

The 128K boot menu's first entry already runs `LOAD ""`. Just press ENTER
and start the tape:

```text
machine 128k
tape    "MyGame.tzx"
trace-tape pc-out=trace.tsv

@F100  press ENTER            # menu finishes drawing around F80
@F110  tape-play

stop-at-pc 0x80AA             # custom loader entry point
@F2400 stop                   # safety cap if PC never reaches 0x80AA
```

In headless mode, anything scheduled after the unconditional `stop` is
unreachable and rejected at parse time. Keep all dumps before your final
`stop`.

### Boot a .trd disk on Pentagon

The Pentagon boot menu adds a fifth `TR-DOS` entry below the standard
four (Tape Loader / 128 BASIC / Calculator / 48 BASIC). Press DOWN
(`CAPS+6`) four times to land on it, ENTER to page in the Beta Disk
ROM, then issue a `RUN "FILENAME"` command. TR-DOS catalog names are
uppercase, so toggle CAPS LOCK (`CAPS+2`) before typing the filename.
A complete walkthrough lives in
[`assets/escript/examples/trd-load-pentagon.escript`](../assets/escript/examples/trd-load-pentagon.escript).

## Appendix: Key names

All names case-sensitive.

```text
Letters:  A B C D E F G H I J K L M N O P Q R S T U V W X Y Z
Digits:   0 1 2 3 4 5 6 7 8 9
Special:  ENTER  SPACE  CAPS  SYMBOL
```

`CAPS` is Caps Shift; `SYMBOL` is Symbol Shift. Combined keypresses are
written as a `+`-joined compound, e.g. `press SYMBOL+P` for `"` in 48K
BASIC. The runner presses both keys together, holds, then releases both.

## Appendix: Grammar (EBNF)

```ebnf
script     = { line }
line       = WS* (event | directive | comment | blank) NL
event      = anchor WS+ verb { WS+ arg } [ WS+ comment ]
directive  = verb { WS+ arg } [ WS+ comment ]
anchor     = ("@T" | "@F" | "@+T" | "@+F") number
verb       = ident
arg        = positional | named
named      = ident "=" (bare | quoted)
positional = bare | quoted
ident      = [a-z][a-z0-9-]*
number     = dec | hex
dec        = [0-9][0-9_]*
hex        = ("0x" | "$") [0-9a-fA-F_]+
bare       = [^ \t\n\r#"]+
quoted     = '"' [^"]* '"'
comment    = "#" {non-NL}
```
