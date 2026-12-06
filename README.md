# Telly Peppr

The world doesn't need another ZX Spectrum emulator. But I do.

![Telly Peppr overview — the display with ImGui panels docked around it](assets/screenshots/Overview.png)

Let's get real on this: only people around their 50's or 60's (we are in 2026) still care about the Spectrum.
And there are plenty of good spectrum emulators out there. to name a few, with no prejudice to others, there's Fuse, ZEsarUX,
Spectaculator, Retro Virtual Machine. Even MAME and Retroarch have ZX Spectrum emulators.

## Why this, why now?

I am a software engineer. My love with computers and programming languages started with a ZX Spectrum 48K. Over the years, I've
been working in many different programming languages but the language that touched me the most is Ruby. Every time I jump into
another language, I feel pulled to it over and over again. It has a couple of problems, though. I am pretty sure I am not the only
one feeling this way. And I am also oretty sure that, because of those same reasons, some clever people in the past decided to
create the Crystal language. It's compiled, statically typed. It has grown now, went its own way. It is "Fast as C, Slick as Ruby".
But it still tastes of Ruby and I wanted to try a full meal of it.

The ZX Spectrum is a very basic machine, even when compared to the machines of its time (MSX, Amstrad CPC, Commodore 64, ...).
Even though, some parts of if don't come easy to me: tape loading, sound generation (AY-3-8912 on the 128K, my second machine).
Now we have AI. I don't want to make this an AI project, I want it to still be my own, learn in the process, get it done, get
it right and get it fun.

## What is this called again?

The name is a love letter to those countless hours spent in front of the telly playing games on this iconic 8bit machine
and a cheeky acronym for "Telmo's little pet project".

## Screenshots

### Full‑screen display mode

![Full‑screen display mode](assets/screenshots/Full%20Screen.png)

### Tape browser

![Tape browser with category‑coloured event rows and per‑segment loader tags](assets/screenshots/Tape%20browser.png)

### Speed & audio processing

![Speed panel with the audio processing algorithm selector](assets/screenshots/Speed%20and%20Audio.png)

### RZX scrubber

![RZX playback scrubber over the display](assets/screenshots/RZX%20Scrubber.png)

### Rewind & save RZX

![Rewind and save an RZX recording](assets/screenshots/Rewind%20and%20Save%20RZX.png)

## Features

- **T‑state accurate Z80 CPU**
  - Full instruction set with all documented and undocumented opcodes, decomposed into M‑cycles per T‑state
- **Machine support**
  - ZX Spectrum 48K
  - 128K, +2 (gray)
  - +2A/+3 (black)
  - Pentagon 128 (Beta Disk / TR‑DOS)
- **File formats**
  - snapshots (read and write):
    - `.z80` (v1/v2/v3)
    - `.sna` (48K)
    - `.szx`
  - tape (read-only):
    - `.tap`
    - `.tzx`
  - disk (read-only):
    - `.dsk` (+3)
    - `.trd` (Pentagon)
  - play `.rzx` input recordings
- **Sound**
  - Beeper
  - AY‑3‑8912 (128K/+2/+2A/+3/Pentagon)
  - four audio speed modes:
    - **DropFrames** (rate‑matching with gaps/drops)
    - **RateCompress** (Fuse‑style - pitch shifts)
    - **ResampleLinear** (MAME‑style, linear resampling - pitch shifts)
    - **WSOLA** (time‑stretch - pitch preserved)
  - mixed via miniaudio
- **Display**
  - OpenGL 3 renderer with GLFW windowing
  - pixel‑perfect or integer‑scale modes
- **Dear ImGui panels**
  - **Display** — pixel‑perfect or integer‑scale output with configurable border mode
  - **Storage** — tape transport controls (play, pause, stop, rewind, advance),
    tape browser table with category‑coloured event rows, group/loop nesting,
    per‑segment loader tags, metadata toggle, auto‑scroll during playback;
    floppy disk insert/eject for +3 `.dsk` and Pentagon `.trd`/`.scl`
  - **Settings** — audio speed mode dropdown, tape trap toggle, turbo
    loading mode, machine selection, border mode, render options
  - **Machine** — model illustration, hardware summary
  - **Speed** — emulation speed gauge with target % and current %,
    with audio processing algorythm selector
  - **Joystick** — Kempston / Sinclair mapping configuration
  - **Help / About** — build info, key shortcuts, links
  - **Text size** — View > Text size follows the display's scaling setting, or is
    set by hand from 100% to 200%; the text, the spacing and the panels grow together
- **Headless mode**
  - Run via `.escript` scripts for automated testing, screenshots, and batch processing
- **Contention model**
  - Accurate ULA contention with pre‑computed delay tables per machine variant
- **Tape**
  - **File formats:** `.tap` and `.tzx` (v1.x, all common block types)
  - **Block coverage:** Standard Speed, Turbo Speed, Pure Tone, Pulse Sequence, Pure Data,
    Direct Recording, Pause/Stop, Group Start/End, Loop Start/End, Stop if 48K,
    Set Signal Level, plus full metadata support (Text, Message, Archive Info, Hardware
    Type, Custom Info)
  - **Loader detection** via three-layer fingerprinting:
    - Archive Info field 0x07 (protection scheme), group names, and text metadata
    - Raw string scan for 30+ known loader names
    - Z80 byte‑level fingerprinting of the `LD‑SAMPLE` inner loop
  - **Detected loaders:** SpeedLock (1‑7), BleepLoad, and many others
  - **ROM speed‑loading trap** intercepts `LD‑BYTES` for instant standard‑speed
    block delivery; auto‑starts and auto‑stops on block boundaries
  - **Real‑time pulse playback** for all custom/turbo loaders — toggle‑first
    edge generation, per‑block pause‑polarity rules, Direct Recording run‑length
    encoding, and level‑sensitive transitions

  - **Tape browser UI** with event table, category‑coloured rows, loop/group
    nesting, per‑segment loader tags, play/pause/stop/rewind/advance transport,
    and auto‑scroll during playback

- **FUSE test suite**
  - 1356/1356 instruction tests passing
  - ZEXDOC/ZEXALL documented and all‑flags tests also at 67/67
- **Built with Crystal**
  - Compiled, statically typed, Ruby‑like syntax

## ULAX & Spec256

Telly Peppr supports both **ULAX** and **Spec256** colour overlays on the 48K, 128K and +2 machines.
Games run their original Z80 code unchanged while replacing 8x8 attribute-cell colour with per-pixel
colour, eliminating attribute clash. Both modes can be toggled live from the **View** menu.

### ULAX

ULAX (`.dux`) keeps a 16-bit colour word for every pixel of a 352 x 256 raster (border included),
updated alongside the Z80 by a secondary "point machine" processor. Pair a `.sna`, `.z80`, `.szx`
snapshot (or `.rzx` recording) with a matching `.dux` driver file of the same base name, or load a
`.dux` on its own after a snapshot. See [documentation/file_formats/ulax.md](documentation/file_formats/ulax.md).

![Chuckie Egg running with ULAX 16-bit per-pixel colour](assets/screenshots/chuckieegg.ulax.png)

### Spec256

Spec256 gives every pixel of Spectrum RAM its own 8-bit palette index across 8 parallel bitplanes.
Load an `.ezx` package directly, or pair a `.sna`, `.z80`, `.szx` snapshot (or `.rzx` recording)
with a matching `.gfx` file (plus optional `.GF0`-`.GF7` 128K bank files, `.CFG` mixing options,
`.B00`-`.B99` backgrounds and `.GFB`/`ROM0.GFX` ROM font colour). See
[documentation/file_formats/spec256.md](documentation/file_formats/spec256.md).

![Exolon running in Spec256 256-colour mode](assets/screenshots/exolon.spec256.png)

![Pac-Mania running in Spec256 256-colour mode](assets/screenshots/pacmania.spec256.png)

## Telly Tunes

Telly Tunes is a separate music player for the AY and YM chips that comes with Telly Peppr. It plays
`.ay`, `.pt3`, `.pt2`, `.stc`, `.sqt`, `.asc`, `.psg`, `.vtx`, `.ym` and `.vgm` files on the emulator's AY chip.
See [documentation/telly-tunes.md](documentation/telly-tunes.md).

## How do I get it running?

Read the [HOWTO.md](HOWTO.md) file.
