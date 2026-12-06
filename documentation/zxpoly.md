# ZX-Poly

ZX-Poly is a platform designed by Igor Maznitsa: four ZX Spectrum 128 modules on
one clock. Each module has its own Z80, its own `#7FFD` and its own registers
`R0`-`R3`. The modules share a 512 KB RAM heap, one ROM, one video controller and
one set of peripherals. Each CPU draws its own screen, and the video controller
combines the four screens. CPU0 gives the green bit, CPU1 red, CPU2 blue and
CPU3 bright, so a pixel can take any of the 16 Spectrum colours with no
attribute clash. Programs written for the Spectrum 128 run on all four CPUs in
step. An adapted game differs only in its graphics data, which is different in
each module's memory.

No hardware was built. The platform is defined by its specification and by the
reference emulator:

- Specification: `docs/ZXPOLY.MD` in <https://github.com/raydac/zxpoly>, at
  commit `f97b17c` (2026-11-30). It is written as a hardware specification,
  with formulas for every rule. Section numbers below refer to it.
- Reference emulator: the Java emulator in the same repository. It is used
  only where the specification says nothing, and each such use is named below.

Both are published under the GNU GPL 3.

Run it with `--machine zxpoly`, or load a `.zxp` snapshot, which selects the
machine on its own. See [`.zxp`](file_formats/zxp.md) for the snapshot format.

## The machine

| Part               | Value                                                                                                                                |
| ------------------ | ------------------------------------------------------------------------------------------------------------------------------------ |
| CPUs               | 4 x Z80, one clock                                                                                                                   |
| RAM                | 512 KB heap; each module sees a 128 KB window at `(R0 & 7) x 64 KB`                                                                  |
| ROM                | one 48 KB device: 128 BASIC, 48 BASIC, TR-DOS, each module selecting its own page                                                    |
| Frame              | Spectrum 128 timing: 228 T-states x 311 lines = 70,908 T-states                                                                      |
| Contention         | Spectrum 128 pattern `6,5,4,3,2,1,0,0`, from each CPU's own T-state counter; `4000-7FFF`, and `C000-FFFF` while `#7FFD` bit 0 is set |
| Picture            | 640x480: the 320x240 composite at twice the size, paper scanned as 512x384                                                           |
| Shared peripherals | `#FE` (keyboard, border, beeper, tape), Kempston joystick, AY                                                                        |

The emulator takes 128 BASIC and 48 BASIC from the Sinclair 128 ROMs, and
TR-DOS from the Pentagon ROM set. The reference emulator downloads a different
set, with a TR-DOS-aware 128 ROM.

### Running four CPUs

The four CPUs advance one T-state at a time. The CPU furthest behind always
goes next, and CPU0 goes first on a tie. So the memory and port cycles of the
four CPUs happen in time order, and the cycles of one T-state complete in a
fixed order (section 3, "One T-state"). Each CPU stops at the first instruction
boundary at or after the end of the frame, then takes the frame interrupt if
it may, like the single-CPU machines.

The reference emulator runs each CPU for a whole instruction in turn and
counts time on CPU0 only.

A CPU held by `/WAIT` does not run, but it still counts T-states. If the
frame interrupt arrives while a CPU is held, its pulse is recorded. The CPU
takes it only if it is released before the pulse ends (section 10).

### Picture

The ULA's beam painter decides when each border slice and each paper cell is
painted, with the Spectrum 128 timing. Each paper cell is painted from the four
modules' screen bytes as the mode table of section 14 says:

| Mode | 2x2 block of a source pixel                                                                    |
| ---: | ---------------------------------------------------------------------------------------------- |
|  0-3 | module `mode`'s ink or paper                                                                   |
|    4 | palette index `(CPU3 << 3) \| (CPU0 << 2) \| (CPU1 << 1) \| CPU2`                              |
|    5 | top left module 0, top right 1, bottom left 2, bottom right 3, each with its own ink and paper |
|    6 | module 0's ink when its ink equals its paper, else mode 4                                      |
|    7 | per cell: flash clear as mode 5 in module 0's colours; flash set as mode 6                     |

A CPU write into a screen that is being shown first paints the picture up to
that T-state with the old byte. So do a change of the video mode (`#3D00` bits
4-2), of a module's screen bank (`#7FFD` bit 3) and of a module's heap base
(`R0` bits 2-0), because the specification says the next fetch uses the
new value.

The palette is the specification's: a normal component is `0xBE`, a bright one
`0xFF`. The other machines in this emulator use `0xD7` for normal.

### Control between the modules

These follow sections 2, 4 and 7 to 10:

- **I/O map** (`#3D00` bits 6-5). Every `IN` of CPU0 reads the mapped
  module's paged RAM at the port address, and every `OUT` writes it, except
  `OUT (#3D00)`, and `OUT (#7FFD)` unless CPU0's `R1` bit 5 is set. A read
  sends the module a local INT, a write a local NMI. An `IN` by another CPU
  also reads the mapped module's flat 64 KB (the flat read), ORed with any
  device that answers.
- **Local reset** (`#3D00` bit 1 for all four CPUs, `R0` bit 5 for one). The
  CPU goes through `/RESET` and starts at address 0. Its first three reads
  return `R1`, `R2`, `R3`, which are then cleared. While those bytes are owed,
  CPU1-CPU3 take no maskable interrupt and no CPU compares its stop address.
- **Stop address** (`R2`, `R3`). An M1 at that address puts the CPU in
  `/WAIT`. A waited CPU does not fetch, so only a local reset ends it.
- **Local INT and NMI.** They come from `R0` bits 7 and 6, from the HALT
  notification in `R1`, and from the I/O map. `R1` bit 4 drops a local NMI.
  An NMI is remembered until the CPU can run. A maskable interrupt is a pulse
  and is lost if it ends while the CPU waits.

The Z80 core takes an NMI as Fuse does: 11 T-states, IFF1 cleared and IFF2
kept, a jump to `0x0066`.

The NMI button in the Machine window raises the common NMI of section 10. It
reaches all four CPUs, whatever their `R1` bit 4.

### Beta Disk

One VG93 (WD1793) is shared by the four CPUs (section 15). A CPU sees it only
while it is in TR-DOS, on the exact low bytes `#1F` (command and status),
`#3F` (track), `#5F` (sector), `#7F` (data) and `#FF` (system register); it
then sees none of the other peripherals. `.trd` and `.scl` disks load into it.
The controller is the Pentagon's, read-only.

The 128 BASIC ROM has no TR-DOS menu entry. To start TR-DOS, choose 128
BASIC and enter `RANDOMIZE USR 15616`. Starting it from 48 BASIC also works,
but 48 BASIC locks `#7FFD`, and programs that page 128K memory then fail on
CPU0.

## Not emulated yet

- The Kempston mouse.
- The Pentagon timing the specification allows besides the Spectrum 128 one.
- Saving a `.zxp` snapshot.

These parts of the emulator are off on ZX-Poly because they are built for one
CPU:

- RZX recording and playback, and the rewind that depends on recording.
- Saving `.szx`, `.z80` and `.sna`. Loading them is refused too, because they
  describe another machine.
- The ROM tape trap: it would load one module's memory and leave the other
  three behind. Tapes load at normal speed through the shared EAR input.

The debugger and the register view show CPU0.

## What the specification leaves open

Where the specification does not give a value, the emulator makes a choice,
listed here. Each one is also marked in the code.

| Question                                                       | Choice                                                                                         |
| -------------------------------------------------------------- | ---------------------------------------------------------------------------------------------- |
| Length of the frame interrupt pulse                            | 36 T-states, from the reference emulator's Spectrum 128 timing profile                         |
| Clock rate                                                     | 3,546,900 Hz, the Spectrum 128's, as in the reference emulator. The specification says 3.5 MHz |
| What an `IN` reads when no device answers                      | `0xFF`. The reference emulator can return the floating bus of module 0 instead                 |
| What a CPU reads from a cell outside the heap (`sum[19]` set)  | `0xFF`                                                                                         |
| What the video shows for a module with heap base 7 (no screen) | bitmap and attribute bytes of 0                                                                |
| Contention of internal cycles that hold an address on the bus  | applied, as on the Spectrum 128. The specification lists memory reads and writes only          |
| Frame position after loading a `.zxp`                          | the start of a frame. The format does not store it                                             |
| What `/RESET` does to the registers                            | Fuse's soft reset: AF, AF', SP `0xFFFF`; I, R, PC, IFF, IM 0; the rest kept                    |
| When a local reset reaches the CPU                             | before its next T-state, even while it waits; the instruction in progress is abandoned         |
| When a CPU comes out of a local reset                          | the T-state after the write that requested it, the same for all CPUs that write resets         |
| Whether a local reset ends the stop address's hold             | yes: a waited CPU never fetches, so nothing else could                                         |
| Length of a local INT pulse                                    | 36 T-states, the frame interrupt's, as in the reference emulator                               |
| Whether an `IN` from `#3D00` is a flat read                    | no: section 7 makes it the reader's status byte, with no other device answering                |
