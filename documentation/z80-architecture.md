# Z80A CPU Architecture

## Registers

The Z80 has two banks of general-purpose registers (main and shadow), plus
special-purpose registers. Shadow registers are swapped in/out via EX and EXX.

### Main Registers

```text
  15          8  7           0
  +-----+------+------+-----+
  |     A      |     F       |   Accumulator + Flags
  +-----+------+------+-----+
  |     B      |     C       |
  +-----+------+------+-----+
  |     D      |     E       |
  +-----+------+------+-----+
  |     H      |     L       |
  +-----+------+------+-----+
```

Register pairs (AF, BC, DE, HL) are accessed as 16-bit values. HL is the
primary memory pointer. A is the accumulator for arithmetic/logic. F holds
the CPU flags.

### Shadow Registers

```text
  AF'  BC'  DE'  HL'
```

Identical in structure to the main set. Swapped atomically:

- `EX AF,AF'` swaps AF with AF'
- `EXX` swaps BC, DE, HL with BC', DE', HL' simultaneously

### Special Registers

| Register | Bits | Purpose                                            |
|----------|------|----------------------------------------------------|
| PC       | 16   | Program Counter                                    |
| SP       | 16   | Stack Pointer (grows downward)                     |
| IX       | 16   | Index Register X (base + displacement addressing)  |
| IY       | 16   | Index Register Y (base + displacement addressing)  |
| I        | 8    | Interrupt Vector (high byte for IM 2 vector table) |
| R        | 8    | Memory Refresh Counter (low 7 bits auto-increment) |

### Power-On State

| Register | Value  | Notes                      |
|----------|--------|----------------------------|
| AF       | 0xFFFF |                            |
| BC       | 0x0000 |                            |
| DE       | 0x0000 |                            |
| HL       | 0x0000 |                            |
| SP       | 0xFFFF |                            |
| PC       | 0x0000 | Execution starts at 0x0000 |
| IX, IY   | 0x0000 |                            |
| I, R     | 0x00   |                            |
| IFF1/2   | false  | Interrupts disabled        |
| IM       | 0      |                            |

---

## Flags Register (F)

```text
  Bit:   7    6    5    4    3    2    1    0
         S    Z    Y    H    X   P/V   N    C
```

| Bit | Name | Purpose                                                    |
|-----|------|------------------------------------------------------------|
| 7   | S    | Sign flag: set if result bit 7 is set (negative in signed) |
| 6   | Z    | Zero flag: set if result is zero                           |
| 5   | Y    | Undocumented: copy of result bit 5                         |
| 4   | H    | Half-carry: carry from bit 3 to bit 4 (used by DAA)        |
| 3   | X    | Undocumented: copy of result bit 3                         |
| 2   | P/V  | Parity/Overflow: parity for logic ops, overflow for arith  |
| 1   | N    | Subtract: set if last operation was subtraction (for DAA)  |
| 0   | C    | Carry: carry out of bit 7 (or borrow for subtraction)      |

### SZ53P Lookup Table

For most logic/shift operations, flags S, Z, bits 5/3 (Y/X), and parity can
be precomputed in a 256-entry lookup table indexed by the result byte:

```text
SZ53P[i] = (i & 0x80)          // S: bit 7
         | (i == 0 ? 0x40 : 0) // Z: zero check
         | (i & 0x28)          // Y+X: bits 5 and 3
         | parity(i)           // P: even parity -> bit 2 set
```

Where `parity(i)` is `0x04` if the number of set bits in `i` is even, `0x00`
if odd. This table eliminates per-instruction flag computation for the common
case.

### Undocumented Flag Behavior

**Bits 5 and 3 (Y and X):** These bits are copied from the result for most
instructions. Exceptions:

- `BIT b,(HL)`: bits 5,3 come from the high byte of the WZ (MEMPTR)
  register, not from the tested byte.
- `BIT b,(IX+d)` / `BIT b,(IY+d)`: bits 5,3 come from the high byte of
  the computed address (IX+d or IY+d).
- `SCF` / `CCF`: bits 5,3 are `(A | F) & 0x28` if Q was not set by the
  previous instruction, otherwise `A & 0x28`. This is the Q register
  behavior (see below).

---

## R Register (Memory Refresh)

The R register is a 7-bit counter that increments after each instruction
fetch. Bit 7 is preserved (set only by `LD R,A`).

```text
R = (R + 1) & 0x7F | (R & 0x80)
```

This increment happens once per instruction, including during HALT (which
repeatedly executes NOPs). For prefixed instructions (CB, ED, DD, FD), R
increments once for the prefix fetch and once for the opcode fetch (twice
total), except for DDCB/FDCB which increment twice (DD/FD + CB, not the
final opcode byte).

---

## Internal Registers (Undocumented)

### WZ / MEMPTR

An internal 16-bit register not accessible to programs. It affects the
undocumented bits 5,3 of the F register in `BIT b,(HL)` instructions and
is updated by many instructions that compute memory addresses.

Key update rules:

| Instruction          | WZ update                                |
|----------------------|------------------------------------------|
| `LD A,(nn)`          | WZ = nn + 1                              |
| `LD (nn),A`          | WZ_low = (nn + 1) & 0xFF, WZ_high = A    |
| `LD A,(BC)/(DE)`     | WZ = BC/DE + 1                           |
| `LD (BC)/(DE),A`     | WZ_low = (BC/DE + 1) & 0xFF, WZ_high = A |
| `LD dd,(nn)`         | WZ = nn + 1                              |
| `LD (nn),dd`         | WZ = nn + 1                              |
| `ADD/ADC/SBC HL,ss`  | WZ = HL_before + 1                       |
| `JP nn` / `CALL nn`  | WZ = nn                                  |
| `JR e` (taken)       | WZ = PC + e (after PC incremented)       |
| `JP (HL)`            | WZ not changed                           |
| `RST p`              | WZ = p                                   |
| `RET` / `RETI`       | WZ = return address                      |
| `IN A,(n)`           | WZ = (A << 8) + n + 1                    |
| `OUT (n),A`          | WZ_low = (n + 1) & 0xFF, WZ_high = A     |
| `IN r,(C)`           | WZ = BC + 1                              |
| `OUT (C),r`          | WZ = BC + 1                              |
| `LDI` / `LDD`        | WZ not changed                           |
| `LDIR` / `LDDR`      | WZ = PC + 1 (if repeated)                |
| `CPI` / `CPD`        | WZ = WZ +/- 1                            |
| `CPIR` / `CPDR`      | WZ = PC + 1 (if repeated)                |
| `EX (SP),HL/IX/IY`   | WZ = value read from (SP)                |
| Block I/O (INI etc.) | WZ = BC +/- 1 (after B decrement)        |

### Q Register

An internal flag that tracks whether the previous instruction modified the
F register. Used by `SCF` and `CCF` to determine the undocumented bits 5,3.

- Before each instruction: `last_q = q; q = 0`
- After each instruction: if F was modified, `q = F`
- `SCF`/`CCF` use `last_q` to decide bits 5,3:
  - If `last_q != 0`: bits 5,3 come from `A & 0x28`
  - If `last_q == 0`: bits 5,3 come from `(A | F) & 0x28`

---

## Interrupts

### Maskable Interrupts (INT)

Controlled by IFF1 (Interrupt Flip-Flop 1). When IFF1=1 and an INT signal
arrives at the end of an instruction:

1. If the CPU is halted, advance PC past the HALT instruction
2. Disable interrupts: IFF1 = IFF2 = false
3. Push PC onto the stack
4. Jump to the handler based on interrupt mode:

| Mode | Handler                          | T-states |
|------|----------------------------------|----------|
| IM 0 | Execute data bus byte as RST     | 13       |
| IM 1 | Call 0x0038                      | 13       |
| IM 2 | Read vector from (I * 256 + bus) | 19       |

The ZX Spectrum uses IM 1. The ULA places 0xFF on the data bus during
interrupt acknowledge.

### Non-Maskable Interrupts (NMI)

Cannot be disabled. When NMI arrives:

1. IFF1 is copied to IFF2 (so it can be restored by RETN)
2. IFF1 = false
3. Push PC, jump to 0x0066

/NMI is edge-triggered: the CPU remembers the edge and takes it at the next
instruction boundary, ahead of a maskable interrupt (11 T-states). It is not
taken on the boundary directly after `DI` or `EI`: "Directly after an EI or DI
instruction, interrupts aren't accepted" (*The Undocumented Z80 Documented*,
section 5.5). MAME and Fuse take an NMI there; this core follows the document.

After PC is pushed the CPU calls `MemoryBus#on_nmi`, so a machine can page a
ROM in before the jump; the Pentagon pages TR-DOS in there.

### IFF1 and IFF2

- `DI` clears both IFF1 and IFF2
- `EI` sets both IFF1 and IFF2 (but not effective until after the next
  instruction -- allows `EI; RET` without an interrupt between them)
- `RETN` copies IFF2 back to IFF1

### HALT Behavior

HALT stops instruction execution. The CPU repeatedly executes NOP (4 T-states
each, R increments, but PC stays at the HALT address). The CPU exits HALT
when an interrupt arrives, at which point PC is advanced past the HALT before
the interrupt handler pushes it.

---

## Timing (T-States)

Every Z80 operation is measured in T-states (clock cycles). At 3.5 MHz (the
Spectrum's clock), one T-state = ~286 ns.

- The `step` function executes one instruction and returns the T-states consumed
- T-states are added directly to a 64-bit counter during execution
- Conditional instructions have different T-state counts for taken vs not-taken
- The emulation loop runs instructions until the T-state counter reaches the
  frame boundary (69,888 T-states per frame)

### Prefix T-state Costs

| Prefix    | Extra T-states | Notes                               |
|-----------|----------------|-------------------------------------|
| CB        | 0              | Included in per-opcode counts       |
| ED        | 0              | Included in per-opcode counts       |
| DD / FD   | 4              | Added for unrecognized opcodes only |
| DDCB/FDCB | 0              | Full cost in per-opcode count       |

When a DD/FD prefix is followed by an opcode that doesn't have an IX/IY
variant (e.g., `DD 00`), the prefix is consumed (4 T-states) and the base
opcode executes normally.

---

## Memory and I/O Bus

### Memory Bus

- 16-bit address space: 0x0000 - 0xFFFF (64 KB)
- All multi-byte values are little-endian (low byte first)
- `read(address : UInt16) : UInt8`
- `write(address : UInt16, value : UInt8)`
- 16-bit reads/writes are two consecutive 8-bit operations:
  `read16(addr) = read(addr) | (read(addr+1) << 8)`

### I/O Bus

- 16-bit port address: the Z80 puts the full 16-bit address on the bus
  during I/O operations (unlike some CPUs that only use 8 bits)
- `IN A,(n)`: address bus = `(A << 8) | n`
- `IN r,(C)`: address bus = BC (full 16-bit)
- `OUT (n),A`: address bus = `(A << 8) | n`
- `OUT (C),r`: address bus = BC (full 16-bit)

This matters for the Spectrum's keyboard scanning (the high byte selects
the half-row) and for peripherals that decode the full address.

---

## Instruction Encoding

### Main Table (No Prefix)

The opcode byte encodes the instruction. Many patterns are regular:

```text
  Bits 7-6: group
  Bits 5-3: destination register or operation
  Bits 2-0: source register
```

**Register encoding (3 bits):**

| Code | Register |
|------|----------|
| 000  | B        |
| 001  | C        |
| 010  | D        |
| 011  | E        |
| 100  | H        |
| 101  | L        |
| 110  | (HL)     |
| 111  | A        |

**Register pair encoding (2 bits):**

| Code | dd (stack) | qq (push/pop) |
|------|------------|---------------|
| 00   | BC         | BC            |
| 01   | DE         | DE            |
| 10   | HL         | HL            |
| 11   | SP         | AF            |

### CB Prefix (Bit Operations)

```text
  CB opcode byte:
  Bits 7-6: 00=rotate/shift  01=BIT  10=RES  11=SET
  Bits 5-3: bit number (BIT/SET/RES) or operation (rotate/shift)
  Bits 2-0: register (same encoding as main table)
```

Rotate/shift operations (bits 5-3 when group=00):

| Code | Operation |
|------|-----------|
| 000  | RLC       |
| 001  | RRC       |
| 010  | RL        |
| 011  | RR        |
| 100  | SLA       |
| 101  | SRA       |
| 110  | SLS/SLL   |
| 111  | SRL       |

### DDCB / FDCB (Indexed Bit Operations)

Encoding: `DD CB dd op` or `FD CB dd op`

The displacement byte `dd` comes BEFORE the opcode byte -- this is unusual
and a common source of emulator bugs. The opcode `op` uses the same encoding
as CB opcodes, but register field 110 means (IX+d)/(IY+d) instead of (HL).

**Undocumented store behavior:** When the register field is NOT 110, the
result is both written to (IX+d)/(IY+d) AND stored in the specified register.
For example, `DD CB 05 C0` performs `SET 0,(IX+5)` and also stores the result
into B.

### ED Prefix

ED-prefixed opcodes occupy 0x40-0x7F and 0xA0-0xBB. All other ED opcodes
(0x00-0x3F, 0x80-0x9F, 0xC0-0xFF) are NOPs consuming 8 T-states.

Many ED opcodes have mirror encodings (e.g., NEG at ED 44, 4C, 54, 5C, 64,
6C, 74, 7C). All mirrors behave identically.

### DD / FD Prefix

DD replaces HL with IX; FD replaces HL with IY. This applies to:

- 16-bit loads and arithmetic involving HL
- (HL) memory access becomes (IX+d) / (IY+d) with a displacement byte
- H and L individually become IXH/IXL or IYH/IYL (undocumented)

Opcodes not affected by DD/FD execute normally with a 4 T-state penalty for
the consumed prefix byte.

---

## DAA Algorithm

DAA (Decimal Adjust Accumulator) corrects A after a BCD addition or
subtraction. The correction depends on the N flag (add vs subtract), the H
flag (half-carry), the C flag (carry), and the value of A.

```text
if N = 0 (after addition):
    if (A & 0x0F) > 9 or H = 1:  A += 0x06
    if A > 0x99 or C = 1:         A += 0x60, C = 1

if N = 1 (after subtraction):
    if H = 1:  A -= 0x06
    if C = 1:  A -= 0x60
```

After adjustment: S, Z, P (parity) are set from the result. H is set from
bit 4 carry of the correction. C is set if the upper correction was applied.
N is preserved from the previous operation.
