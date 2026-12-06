# Telly Peppr -- Technical Manual

A complete reference for building a cycle-accurate ZX Spectrum emulator
(48K, 128K, +2, +2A, +3, Pentagon 128, and the four-CPU ZX-Poly) with Z80A CPU. Covers the
CPU architecture, instruction set, Spectrum hardware, snapshot/tape/disk
file formats, and the Beta Disk Interface + TR-DOS.

## Contents

- [Z80A CPU Architecture](z80-architecture.md) -- Registers, flags, interrupts,
  timing, and undocumented behavior (WZ/MEMPTR, Q register).
- [Z80A Instruction Set](z80-opcodes.md) -- Opcode tables for all
  documented and undocumented instructions with flags and timing.
- [Z80A Opcode Encoding](z80-encoding.md) -- Binary-level bit field
  layout for every instruction, register codes, and worked examples.
- [ZX Spectrum Hardware](spectrum-hardware.md) -- 48K and 128K hardware: memory
  map, ULA (display, keyboard, border, beeper), memory and I/O contention,
  frame timing, color palette, 128K bank switching (port 0x7FFD), shadow
  screen, and AY-3-8912 sound chip.
- [The ZX Spectrum ULA](ula.md) -- In-depth companion to the ULA section
  in spectrum-hardware.md. ULA variants, internal counters, the
  double-buffered display pipeline, per-cell byte fetch, RAS/CAS timing,
  border generation, and Pentagon clone differences.
- [File Formats](file-formats.md) -- Index of all supported formats, each with
  a link to its dedicated reference page under `documentation/file_formats/`:
  `.z80`, `.sna`, `.szx`, `.tap`, `.tzx`, `.dux`, `.dsk`, `.trd`, `.scl`, `.zxp`.
- [Custom Tape Loaders](custom-loaders.md) -- Notebook of custom loaders we've
  encountered (Bleepload, Speedlock, Paul Owens / POk), their pulse-stream
  fingerprints, and the current emulator state for each.
- [Telly Tunes](telly-tunes.md) -- The AY/YM music player that comes with
  the emulator: what it does, the files it plays, the window, the command
  line and how to build it.
- [AY-3-891X PSG (chip reference)](AY-3-891X.md) -- Self-contained,
  implementation-oriented reference for the General Instrument
  AY-3-8910 family. Variants, machines, pinout, bus protocol, full
  register map, tone / noise / envelope / DAC algorithms, programming
  idioms, and notes for emulator authors. Not specific to this
  emulator.
- [Pentagon 128 + TR-DOS](pentagon.md) -- Pentagon variant: 71680 T/frame
  contention-free timing, Beta Disk Interface, WD1793 floppy controller,
  TR-DOS ROM auto-paging via the M1 fetch trap, and `.trd` / `.scl` disk
  image formats.
- [ZX-Poly](zxpoly.md) -- Four Spectrum 128 modules on one clock, combined
  into a 16-colour picture: what is emulated, what is not yet, and the
  choices made where the specification is silent.
- [Across the Edge - rendering fixes](across-the-edge-fix.md) -- Post-mortem
  of the F3500 stripe and F4900 HIP HOP KING misalignment bugs and the
  fixes (deterministic painter anchor + beam-following painter default).

## External references

Offline reference copies of primary sources cited above live under
`documentation/external/`. They are static and not maintained - follow the
upstream link if you need fresh data. Formatting rules for files added
to this directory are documented in `LLM.md`.

### Tape & loader formats

- [TZX format v1.20](external/k1.spdns.de%20-%20TZX%20format.html) - Tomaz
  Kac / Martijn van der Heide, 19 Dec 2006. Canonical TZX 1.20
  specification (mirror of <https://k1.spdns.de/Develop/Projects/zasm/Info/TZX%20format.html>).
- [TZX format v1.20 - WoS mirror](external/worldofspectrum.net%20-%20TZX%20format.html) -
  same spec republished by World of Spectrum.
- [Sinclair Wiki - Loading routine "cores"](external/sinclair.wiki.zxnet.co.uk%20-%20Loading%20routine%20cores.html) -
  Z80 assembly for the canonical loader cores (Bleepload, Speedlock, etc.).
- [Alessandro Grussu - Loading Schemes catalog](external/alessandrogrussu.it%20-%20Loading%20Schemes.html) -
  catalog of ~43 loading schemes and the titles that ship each.
- [Luigi Di Fraia - Some insight on Bleepload trigger](external/luigidifraia.wordpress.com%20-%20BleepLoad%20trigger.html) -
  deep dive on the Bleepload pulse-stream trigger.
- [Craig's Retro Computing Page - Commercial Protection Systems](external/craigsretrocomputingpage%20-%20Commercial%20Protection%20Systems.html) -
  walkthrough of commercial Spectrum tape-protection schemes.

### ZX Spectrum hardware

- [Sinclair Wiki - ROM images](external/Sinclair%20Wiki%20-%20ROM_images.html) -
  canonical SHA-1 / MD5 / FCS32 identification table for ZX Spectrum and
  clone ROM dumps.
- [The Complete Spectrum ROM Disassembly](external/skoolkid.github.io%20-%20Spectrum%20ROM%20Disassembly.html) -
  Logan & O'Hara's 1983 disassembly, rebuilt with SkoolKit and maintained
  by Richard Dymond (release 20260409). The full 16K ROM annotated line
  by line: routine entry points (e.g. `LD-BYTES` at $0556, `SA-BYTES` at
  $04C2, `BEEPER` at $03B5), every system variable, every error/message
  table, and the full set of cross-references. Mirror of
  <https://skoolkid.github.io/rom/>, flattened into a single self-contained
  HTML file (413 source pages merged, all cross-page links rewritten to
  in-page anchors, the decimal mirror omitted).
- [comp.sys.sinclair FAQ - 48K reference](external/worldofspectrum.org%20-%2048K%20reference.html) -
  channels & streams, Port 0xFE, ULA timing, contended memory, per-opcode
  timing breakdown.
- [comp.sys.sinclair FAQ - 128K reference](external/worldofspectrum.org%20-%20128K%20reference.html) -
  128K bank-switching (port 0x7FFD), AY-3-8912, shadow screen.
- *The Undocumented Z80 Documented v0.91* (Sean Young, 2005) -
  [PDF](external/The%20Undocumented%20Z80%20Documented%20v0.91%20%282005%29.pdf).
  Z80A undocumented opcodes, flags and timing.

### Disk hardware (WD1793, +3 / µPD765, Beta Disk, TR-DOS)

- *FD179X-02 Floppy Disk Formatter/Controller Family Data Sheet*
  (Western Digital, May 1980) -
  [PDF](external/FD179X-02_Data_Sheet_May1980.pdf). Primary source for
  the WD1793 emulation in `src/spectrum/disk/beta/betafdc.cr`; cited
  extensively from [pentagon.md](pentagon.md).
- *FD179X-01 Floppy Disk Formatter/Controller Family Data Sheet*
  (Western Digital, Oct 1979) -
  [PDF](external/FD179X-01_Data_Sheet_Oct1979.pdf). Earlier revision of
  the same family - useful for cross-checking pre-1980 errata.
- *FD179X Floppy Disk Controller Family Application Notes*
  (Western Digital, Jun 1980) -
  [PDF](external/FD179X_Application_Notes_Jun1980.pdf). Companion
  app-note bundle covering format, head-load timing, write-precompensation
  and other interfacing concerns.
- *µPD765A Single/Double Density Floppy Disk Controller* (NEC Electronics
  U.S.A. Inc.) -
  [PDF](external/NEC%20-%20uPD765A%20Data%20Sheet.pdf). Primary source for
  the +3 floppy controller in `src/spectrum/disk/plus3/plus3fdc.cr`: command
  set, Status Register 0-3 bits, Sense Interrupt Status (Table 5). Cited
  from [dsk.md](file_formats/dsk.md). Source:
  <https://www.shot.org/mirrors/misc/mindcandydvd.com/pub/drivers/NEC/765.pdf>,
  a scan with some OCR errors.
- *µPD765 Data Sheet* (NEC, December 1978) -
  [PDF](external/NEC%20-%20uPD765%20Data%20Sheet%20Dec1978.pdf). Earlier
  revision of the same chip, with the same Seek, Recalibrate and Table 5
  text. Source:
  <https://bitsavers.mirrorservice.org/components/nec/_dataSheets/uPD765_Data_Sheet_Dec78.pdf>.
- *Beta Disk Interface User Manual* (Technology Research, 1984) -
  [PDF](external/Technology%20Research%20-%20Beta%20Disk%20Interface%20User%20Manual%20%281984%29.pdf).
  Port map, system register, ROM auto-paging, drive selection.
- *Beta Disk Interface Manual V4* (Technology Research) -
  [PDF](external/Technology%20Research%20-%20Beta%20Disk%20Interface%20Manual%20V4.pdf).
  TR-DOS v4 command list (pre-Pentagon TR-DOS 5.x).
- *TR-DOS Technical Manual* -
  [PDF](external/TR-DOS%20Technical%20Manual.pdf). Entry points,
  catalog layout, error codes, RAM footprint.
- [CPCWiki - Format: DSK disk image file format](external/cpcwiki.eu%20-%20DSK%20disk%20image%20file%20format.html) -
  Standard and Extended DSK image layouts for +3 / Amstrad CPC floppies.
- [CPCWiki - 765 FDC](external/cpcwiki.eu%20-%20765%20FDC.html) -
  µPD765 floppy controller commands and register semantics.

### Sound chip (AY-3-8910 / AY-3-8912 PSG)

- [CPCWiki - PSG](external/cpcwiki.eu%20-%20PSG.html) - register-level
  reference for the General Instrument AY-3-8912 Programmable Sound
  Generator used in 128K / +2 / +2A / +3 / Pentagon Spectrums: PPI
  I/O access protocol, all 16 registers, the envelope step algorithm
  (Python pseudocode for register 0Dh), noise LFSR algorithm with the
  AY-8930 datasheet block diagram (and a documented MAME-vs-datasheet
  disagreement on the feedback tap), envelope shapes table, D/A volume
  table (Arkos Tracker measurements + Gasman ZX Spectrum measurements),
  block diagram, and chip-variant notes (AY-3-8910 vs -8912 vs -8913,
  YM2149F SSG, AY-3-8930 EPSG). Cited from the
  [AY-3-8912 Sound Chip](spectrum-hardware.md#ay-3-8912-sound-chip)
  section of the hardware reference.
- *AY-3-8910/8912 Programmable Sound Generator Data Manual*
  (General Instrument) -
  [PDF](external/AY-3-8910-8912-Programmable-Sound-Generator-Data-Manual.pdf).
  Full GI data manual: pinouts, register map, envelope shapes, mixer
  truth table, electrical characteristics.
- *AY-3-8910 Data Sheet* (General Instrument) -
  [PDF](external/generalinstrument_ay-3-8910.pdf). Short-form variant
  of the data manual, useful as a quicker cross-reference.

### AY / YM music formats

- [VGM Specification](external/vgmrips.net%20-%20VGM%20Specification.html) -
  vgmrips wiki, revision 6200 (28 Aug 2026), CC BY-NC-SA 3.0. Official VGM
  format specification including the 1.72 beta additions. Upstream:
  <https://vgmrips.net/wiki/VGM_Specification>. Cited from
  [vgm.md](file_formats/ay_music/vgm.md).
- [YM File format (ST-Sound)](external/leonard.oxg.free.fr%20-%20YM%20File%20format.html) -
  Arnaud Carré (Leonard), YM6 format description. Upstream:
  <http://leonard.oxg.free.fr/ymformat.html>. Cited from
  [ym.md](file_formats/ay_music/ym.md).
