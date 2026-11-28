# AY music formats

Reference pages for the AY-3-8910/8912 (and YM2149) music file formats that a
music player has to read. Each page follows the rules in
[`../README.md`](../README.md): the body documents the format only, anything
not known is marked **unknown**, and every claim names its source.

| Page             | Format                                | State of the specification                                                                                            |
| ---------------- | ------------------------------------- | --------------------------------------------------------------------------------------------------------------------- |
| [ay.md](ay.md)   | `.ay` (ZXAYEMUL), Z80 code + data     | Complete byte layout from the original AYMakeR readme. Environment timing from two players' code.                     |
| [psg.md](psg.md) | `.psg`, register log per interrupt    | Confirmed from Ay_Emul's help and source. Header bytes 6-15 unknown (the author says so). `EPSG` and `PSG2` outlined. |
| [vtx.md](vtx.md) | `.vtx` (Vortex), packed register dump | Layout confirmed in code. An old form without a year exists. Bits 3-7 of the mode byte unused.                        |
| [ym.md](ym.md)   | `.ym` (YM3 to YM6, MIX1, YMT)         | YM6 confirmed by Leonard's original page. YM3 to YM5 from a mirror and the ST-Sound code. Sinus SID bits unknown.     |
| [vgm.md](vgm.md) | `.vgm` / `.vgz`                       | Confirmed from the official vgmrips page (rev 6200, incl. 1.72 beta); copy in `docs/external/`.                       |
| [pt3.md](pt3.md) | `.pt3` (Pro Tracker 3 module)         | From Ay_Emul's PT3 player (no official text); gaps are listed on the page.                                            |
| [pt2.md](pt2.md) | `.pt2` (Pro Tracker 2 module)         | From Ay_Emul's PT2 player, cross-checked with ZXTune (no format text found); differences listed on the page.          |
| [stc.md](stc.md) | `.stc` (Sound Tracker compiled)       | From Ay_Emul's STC player, cross-checked with ZXTune and the RAMSoft 1993 reference; differences listed.              |
| [sqt.md](sqt.md) | `.sqt` (SQ-Tracker module)            | From Ay_Emul's SQT player, cross-checked with ZXTune and its register dumps; editor limits from the manual.           |
| [asc.md](asc.md) | `.asc` / `.as0` (ASC Sound Master)    | From Ay_Emul's ASC player and help pages, cross-checked with ZXTune; differences listed.                              |
| [lha.md](lha.md) | LHA container and `-lh5-`             | From the lhasa source.                                                                                                |

The chip itself is described in [`../../AY-3-891X.md`](../../AY-3-891X.md).
