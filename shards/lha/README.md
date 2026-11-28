# lha

A reader for LHA (`.lzh`) archives, written in Crystal with no dependencies.

It supports **header level 0** and the methods **`-lh0-`** (stored) and
**`-lh5-`**. Everything else raises `LHA::UnsupportedError`; see
[Limits](#limits).

It was written for Telly Peppr (it unpacks `.ym` music files and the packed
register data of `.vtx` files) and kept separate from it, so it can become a
shard of its own.

## Installation

In your `shard.yml`:

```yaml
dependencies:
  lha:
    path: shards/lha   # or a git: URL once it is published
```

## Usage

```crystal
require "lha"

data = File.open("tune.lzh", &.getb_to_end)

# The usual case: an archive that wraps a single file.
contents = LHA.extract_first(data)

# Several files, or the details of the headers.
LHA.entries(data).each do |entry|
  puts "#{entry.name} #{entry.method} #{entry.original_size} bytes #{entry.time}"
  contents = LHA.extract(data, entry)
end

# A compressed stream with no archive header, for example inside another format.
bytes = LHA.decode("-lh5-", packed, original_size)
```

## API

| Call                                          | Does                                                                              |
| --------------------------------------------- | --------------------------------------------------------------------------------- |
| `LHA.archive?(data)`                          | Whether the bytes start like an archive header                                    |
| `LHA.entries(data)`                           | The `LHA::Entry` list; reads headers only                                         |
| `LHA.extract(data, entry, verify_crc = true)` | The uncompressed bytes of one entry, checked against its CRC-16                   |
| `LHA.extract_first(data, verify_crc = true)`  | The contents of the first entry                                                   |
| `LHA.decode(method, packed, original_size)`   | Decodes a bare stream; `method` is `"-lh0-"` or `"-lh5-"`                         |
| `LHA.crc16(data, crc = 0)`                    | The CRC-16 LHA stores (reflected polynomial `0xA001`, start 0, no final XOR)      |

`LHA::Entry` has `method`, `name`, `compressed_size`, `original_size`, `crc16`,
`time` (the stored MS-DOS date and time, which has no time zone, returned as
UTC; `nil` when it is not a valid date) and `data_offset`.

Errors, all under `LHA::Error`:

| Error                    | Raised when                                                                    |
| ------------------------ | ------------------------------------------------------------------------------ |
| `LHA::FormatError`       | A header is cut short or its checksum is wrong, or the data is cut short       |
| `LHA::UnsupportedError`  | A header level or a method that is not implemented                             |
| `LHA::DataError`         | The compressed data is damaged, or its CRC-16 differs from the header's        |

The library is strict. It does not repair damaged archives; the bare
`LHA.decode` and `LHA.crc16` calls let a caller do that for a known kind of
damage.

## Limits

- Header levels 1, 2 and 3 are not implemented. The format of their extended
  headers is not documented anywhere the author could check, and no sample
  archives were available to test them against.
- Methods other than `-lh0-` and `-lh5-` are not implemented.
- The whole archive is read from memory (`Bytes`); there is no streaming.

## Tests

```console
crystal spec
```

The specs build archives and `-lh5-` streams byte by byte from the description
of the format. Each stream is small enough to check by hand, and together they
cover literals, copies, overlapping copies, the three code tables and their
one-symbol forms.

## Sources and licence

The method is described by the source code of lhasa (Simon Howard, ISC
licence) and of libayemu's decoder (derived from code by Haruhiko Okumura), and
by the older text *LhA V1.32 Application Info* (Stefan Boberg). This library is
separate code written from that description.

MIT licence.
