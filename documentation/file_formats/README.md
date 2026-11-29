# File Format References

Per-format reference pages for every file type this emulator can load or
save. The pages aim to document the **format itself**, not this emulator's
handling of it, so they remain useful even when read in isolation from the
rest of the project.

## File naming

One file per format, named after the extension in lowercase without a dot:

```text
documentation/file_formats/<extension>.md
```

For example: `dsk.md`, `tzx.md`, `z80.md`. If a format has more than one
common extension that designates the same on-disk structure, pick the most
widely used one and mention the aliases in the body.

## What belongs in these files

**Spec content** is the body. That means:

- The full byte-level binary layout (headers, blocks, chunks, fields).
- Field semantics (what each byte means, endianness, valid ranges).
- Every defined value of every enum (block IDs, machine IDs, status bits,
  flags, etc.), regardless of whether this emulator handles them.
- Pulse-level or signal-level rules where the format defines them.
- Cross-references to the canonical spec and any mirrored copies under
  [`documentation/external/`](../external/).

The body must read as a format reference for any reader, not as an emulator
manual. A reader who has never seen this codebase should be able to use a
file_formats page to write their own parser.

## What does NOT belong in the body

The body of every page is a reference for the *format*, not a changelog
of how this emulator happens to implement it today. Code must conform
to the doc; the doc must not drift to match the code. The following
content belongs in the trailing **Emulator Notes** section (see below),
NOT in the body:

- Which values, blocks, or commands this emulator supports or skips.
- Source-code file paths (`src/...`) and class / method names.
- Crystal code snippets.
- UI behavior (panels, heatmaps, status bars, scrubbers).
- Implementation gotchas, regression-test names, and historical bugs.
- Statements like "we treat 0 as 8" or "this emulator stops the tape on
  block 0x2A".

## How to add emulator content

There is exactly one mechanism: a single trailing `## Emulator Notes`
section at the bottom of the file, after `## References`. Everything
above that heading must read as a format reference for any reader,
emulator-agnostic.

Use `## Emulator Notes` for structured implementation content: support
/ skip tables, code maps, gotchas, regression-test pointers,
source-file links, UI features. If something would take more than a
sentence or two, put it here. If a short aside still feels
implementation-specific, it goes here too - the body stays clean.

## References section

The References section cites the **format spec** and primary sources only:

- The canonical spec URL plus, where applicable, the mirrored copy under
  [`documentation/external/`](../external/).
- Hardware datasheets where the format is defined by a chip (µPD765,
  WD1793, AY-3-8912).
- Other independent format references (CPCWiki, World of Spectrum FAQ,
  Sinclair Wiki).

Source files (`src/...`) and emulator-internal docs do **not** belong in
References. They go in Emulator Notes.

## Mirrored copies

Primary-source files mirrored locally live under
[`documentation/external/`](../external/). The rules for adding files there (license
check, self-contained HTML, provenance header) are documented in the
top-level [`LLM.md`](../../LLM.md). A file_formats page that cites a
mirrored source should link both the upstream URL and the local copy so the
reader can verify offline.

## Subfolders

- [`ay_music/`](ay_music/README.md): AY/YM music formats (`.ay`, `.psg`, `.vtx`, `.ym`, `.vgm`, `.pt3`, `.pt2`,
  `.stc`, `.sqt`, `.asc`, LHA).
