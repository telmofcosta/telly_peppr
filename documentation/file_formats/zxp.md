# `.zxp` - ZX-Poly snapshot

A `.zxp` file holds the state of a [ZX-Poly](../zxpoly.md): the shared ports,
and for each of the four CPUs its ports, registers and RAM pages. It is the
snapshot format of the ZX-Poly reference emulator
(<https://github.com/raydac/zxpoly>). Its sprite editor also writes it.

There is no written specification of the format. The layout below is taken
from the reference implementation:

- `zxpoly-emul/src/jbbp/snapshots/zxp/com.igormaznitsa.zxpoly.formats.ZXPParser.jbbp`,
  the JBBP description of the bytes;
- `FormatZXP.java` and `ZxPolyModule.java`, for what each field means.

## Layout

All multi-byte fields are big-endian, the JBBP default. A boolean is one
byte, 0 for false.

### Header (146 bytes)

| Offset | Size       | Field                                                         |
| -----: | ---------- | ------------------------------------------------------------- |
|      0 | 4          | magic `C0 BA 01 00`                                           |
|      4 | 4          | flags. The reference loader does not read it; meaning unknown |
|      8 | 1          | `#3D00`                                                       |
|      9 | 1          | `#FE`                                                         |
|     10 | 4 x 5      | per CPU 0-3, five bytes: `#7FFD`, `R0`, `R1`, `R2`, `R3`      |
|     30 | 11 x 4 x 2 | registers, see below                                          |
|    118 | 4 x 1      | `IM` of CPU 0-3                                               |
|    122 | 4 x 1      | `IFF1` of CPU 0-3 (boolean)                                   |
|    126 | 4 x 1      | `IFF2` of CPU 0-3 (boolean)                                   |
|    130 | 4 x 2      | `PC` of CPU 0-3                                               |
|    138 | 4 x 2      | `SP` of CPU 0-3                                               |

The registers at offset 30 are eleven arrays of four 16-bit words, one word
per CPU in the order CPU 0, 1, 2, 3:

| Offset | Register |
| -----: | -------- |
|     30 | `AF`     |
|     38 | `AF'`    |
|     46 | `BC`     |
|     54 | `BC'`    |
|     62 | `DE`     |
|     70 | `DE'`    |
|     78 | `HL`     |
|     86 | `HL'`    |
|     94 | `IX`     |
|    102 | `IY`     |
|    110 | `IR`     |

`IR` holds `I` in the high byte and `R` in the low byte.

### Pages

After the header, for each CPU 0-3 in turn:

| Size        | Field                                       |
| ----------- | ------------------------------------------- |
| 1           | number of pages *n*                         |
| *n* x 16385 | *n* pages: index (1 byte), then 16384 bytes |

Page index *i* is the 16 KB at the module's heap base plus *i* x 16 KB, which
is RAM bank *i* of that module. The heap base is `(R0 & 7) x 64 KB`, from the
`R0` byte of the header, so the pages are placed after the ports are set.
Files written by the reference emulator hold either banks 5, 2, 0 (a 48K
program) or banks 0-7. The file ends with the last page.

## Loading

The reference loader:

1. puts the board in ZX-Poly mode;
2. for each CPU, sets the registers, then `#7FFD` and `R0`-`R3`, then writes
   the pages into the heap;
3. sets `#3D00`, and the border from bits 2-0 of `#FE`.

The format does not store a frame position, the T-state counters, the HALT
state, the AY registers, or the TR-DOS state of each CPU.

A page whose cells lie outside the 512 KB heap (bank 4-7 of heap base 7) has no
place to go; Telly Peppr refuses such a file.
