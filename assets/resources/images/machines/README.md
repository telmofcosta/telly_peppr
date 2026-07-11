# Machine illustration PNGs

This directory contains 1024px-wide PNG illustrations of the ZX
Spectrum machine variants (48K, 128K, +2, +2A, +3, Pentagon 128).
The emulator's "Machine" window loads them at runtime to identify
the active hardware.

File names match the `Api::TellyPeppr#model` string exactly (lower-
case), so the loader picks the right file with a single lookup:

| File           | Model string |
|----------------|--------------|
| `48k.png`      | `"48k"`      |
| `128k.png`     | `"128k"`     |
| `+2.png`       | `"+2"`       |
| `+2a.png`      | `"+2A"`      |
| `+3.png`       | `"+3"`       |
| `pentagon.png` | `"pentagon"` |

## Copyright and attribution

### Langford renders (Sinclair models)

The PNGs `48k.png`, `128k.png`, `+2.png`, `+2a.png`, `+3.png` are
rasterized from SVG illustrations created by **Lee Langford** and
sourced from <https://www.langfordproductions.com/computers.html>.

All artwork remains the copyright of its original author. The
rasterized PNGs are **included here without explicit authorization
from the author**. They are used in good faith for non-commercial,
illustrative purposes within this hobby emulator project, with full
attribution above.

If you are the rights holder and would like the files removed,
modified, or relicensed, please open an issue on this repository
and we will comply promptly.

### Pentagon 128 (original schematic)

`pentagon.png` is rasterized from an **original, hand-authored
schematic SVG** produced for this project. It is not a derivative
of the Langford set and is not based on any specific photograph.
It depicts a generic Pentagon-style Soviet ZX Spectrum clone for
UI illustration purposes.

This file is contributed under the same license as the rest of the
project's source code.

## Not redistributed under the project license

The project's own source code license does **not** extend to the
Sinclair PNGs in this directory. Anyone forking or redistributing
this project should either:

- obtain permission from the original author, or
- remove the affected files before redistribution.

