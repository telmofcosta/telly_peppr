# Telly Tunes

Telly Tunes is a music player for the AY-3-8910/8912 and YM2149 sound chips,
the chips in the ZX Spectrum 128K, the Amstrad CPC and the Atari ST. It is a
separate program that ships with Telly Peppr, and it plays music on the
emulator's own AY chip.

Telly Tunes picks the format of a file from its content, not from its name.
It turns the file into a list of timed writes to the chip's registers, and
the chip turns those writes into sound. For a tracker module (`.pt3`, `.stc`
and the others), it runs the tracker's player once per interrupt, as the
original Z80 player does. For an `.ay` file, it runs the Z80 code inside the
file on an emulated Spectrum.

![Telly Tunes playing a PSG file: the player with the three channel scopes and the piano roll, and the music details](../assets/screenshots/Telly%20Tunes.png)

## Supported files

| Extension      | Format                                                    | Notes                                                                                             |
| -------------- | --------------------------------------------------------- | ------------------------------------------------------------------------------------------------- |
| `.ay`          | ZXAYEMUL: Z80 code and data from Spectrum games and demos | Files with several songs: choose one with `--song N`. Only the `EMUL` type. Plays the beeper too. |
| `.pt3`         | Pro Tracker 3 / Vortex Tracker II module                  | TurboSound (two chips): two modules in one file, or one module driving two chips.                 |
| `.pt2`         | Pro Tracker 2 module                                      |                                                                                                   |
| `.stc`         | Sound Tracker (compiled) module                           |                                                                                                   |
| `.sqt`         | SQ-Tracker module                                         | TurboSound pairs of two SQ-Tracker modules play on two chips.                                     |
| `.asc`, `.as0` | ASC Sound Master module, versions 1.x/2.x and 0.x         | A module that fails detection is still read when its name ends in `.asc` or `.as0`.               |
| `.psg`         | Register log, one block per interrupt                     |                                                                                                   |
| `.vtx`         | Vortex packed register dump                               | Current and old (no year) headers.                                                                |
| `.ym`          | YM3!, YM3b, YM5!, YM6! register dumps, raw or LHA-packed  | The YM5!/YM6! special effects (SID voice, DigiDrum, Sinus SID, Sync Buzzer) are not played.       |
| `.vgm`, `.vgz` | VGM chip log, plain or gzip-packed                        | Only the AY8910 family (one or two chips); the commands of other chips are skipped.               |

Not supported: TurboSound pairs of STC, PT2 or ASC modules, and pairs that
mix two different formats.

The byte layout of each format, the sources it comes from and what is not
known about it are on its page under
[`file_formats/ay_music/`](file_formats/ay_music/README.md).

## The window

- **Player**: Prev, Play/Pause, Next and Restart buttons, Loop, Volume, and a
  seek bar with the position and length.
- **Scopes**: one per channel of each chip, labelled `1A` to `1C`, and `2A` to
  `2C` for a second chip, when the song writes to the AY; one the full width,
  labelled `Beeper`, when an AY file uses the beeper. The checkbox of a channel
  lets it be heard. The slider puts it between the speakers, in 5 positions of
  left and right level: 100/0, 100/50, 100/100, 50/100 and 0/100. Every
  channel starts heard and at 100/100.
- **Piano roll**: notes fall onto a keyboard, coloured by channel, with a
  lane on the right for noise. Beeper notes are white. The beeper has no pitch
  register, so its notes are worked out from the time between its rising
  edges: a steady period is a note, and a period that moves by more than a
  quarter tone starts the next one. A single period, such as a drum click, is
  not shown. Tunes that fake two or more voices by switching between them
  quickly give short or wrong notes.
- **Music details**: what the file says about itself. Values the file does
  not store, such as the chip clock of a tracker module, are shown in orange
  and marked as assumed.
- **Files**: the files of the current folder that Telly Tunes can play,
  with a search box. Under the list, the file preview shows the details of
  the selected file: click a file or move with the arrow keys.
  When a song ends, the next file in the folder starts.

The **View** menu opens and closes the Files and Music details windows, and
shows or hides the file preview. **View > Text size** follows the display's
scaling setting, or sets the size by hand from 100% to 200%. On macOS the
display's setting is 100%, as the system already draws the window at the
display's scale. You can also drop a file on the window to play it.

Keys: **Space** plays or pauses, **Left** and **Right** move back or forward
5 seconds.

## Command line

```bash
telly-tunes [--song N] [FILE]          # open the window and play FILE
telly-tunes --info FILE                # print what the file says about itself
telly-tunes --render OUT.wav [--seconds N] [--sample-rate HZ] [--song N] FILE
```

`--render` writes the music as a stereo 16-bit WAV file, by default for the
whole length of the music at 44100 Hz. Every channel is at the middle position
(full level in both speakers), as in the window when a song starts. `--song` picks a song, counting from 1,
in a file that holds several (AY files).

## Building

| Target               | Result                                        |
| -------------------- | --------------------------------------------- |
| `make tunes`         | `bin/telly-tunes`                             |
| `make tunes-debug`   | `bin/telly-tunes-debug`, with full debug info |
| `make bundle-tunes`  | `bin/TellyTunes.app` (macOS)                  |
| `make install-tunes` | Installs `TellyTunes.app` in `~/Applications` |

The macOS app opens every extension in the table above from the Finder.

Settings (the open windows, the last folder and the window position) are
kept in `~/.config/telly-tunes/`, or in `$XDG_CONFIG_HOME/telly-tunes/` when
that variable is set.
