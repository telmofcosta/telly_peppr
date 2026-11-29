# Z80A Opcode Encoding

Binary-level encoding for every Z80A instruction. Shows the bit fields
that make up each opcode byte, so you can construct or decode any
instruction by hand.

## Register Codes

```text
  8-bit register (3-bit code, used in r/r'/DDD/SSS fields):

    000 = B       010 = D       100 = H       110 = (HL)
    001 = C       011 = E       101 = L       111 = A

  Register pair (2-bit code, used in dd/ss fields):

    00 = BC       01 = DE       10 = HL       11 = SP

  Register pair for PUSH/POP (2-bit code, used in qq field):

    00 = BC       01 = DE       10 = HL       11 = AF

  Condition codes (3-bit, used in cc field):

    000 = NZ      010 = NC      100 = PO      110 = P
    001 = Z       011 = C       101 = PE      111 = M
```

## Notation

```text
  DDD    = 3-bit destination register code
  SSS    = 3-bit source register code
  dd/ss  = 2-bit register pair code
  qq     = 2-bit register pair code (PUSH/POP variant)
  cc     = 3-bit condition code
  bbb    = 3-bit bit number (0-7)
  n      = 8-bit immediate value
  nn     = 16-bit immediate (low byte first)
  d      = 8-bit signed displacement
  e      = 8-bit signed relative offset
```

---

## 8-Bit Load Instructions

```text
  LD r,r'            01 DDD SSS                          1 byte    4T
                        |    |
                        |    +-- source register
                        +-- destination register

  LD r,n             00 DDD 110                          2 bytes   7T
                     nn nnn nnn
                        |
                        +-- immediate value

  LD r,(HL)          01 DDD 110                          1 byte    7T
                        |
                        +-- destination register

  LD (HL),r          01 110 SSS                          1 byte    7T
                              |
                              +-- source register

  LD (HL),n          00 110 110                          2 bytes  10T
                     nn nnn nnn    (= 0x36)

  LD r,(IX+d)        11 011 101    DD prefix             3 bytes  19T
                     01 DDD 110
                     dd ddd ddd    signed displacement

  LD r,(IY+d)        11 111 101    FD prefix             3 bytes  19T
                     01 DDD 110
                     dd ddd ddd

  LD (IX+d),r        11 011 101    DD prefix             3 bytes  19T
                     01 110 SSS
                     dd ddd ddd

  LD (IY+d),r        11 111 101    FD prefix             3 bytes  19T
                     01 110 SSS
                     dd ddd ddd

  LD (IX+d),n        11 011 101    DD prefix             4 bytes  19T
                     00 110 110
                     dd ddd ddd    displacement
                     nn nnn nnn    immediate value

  LD (IY+d),n        11 111 101    FD prefix             4 bytes  19T
                     00 110 110
                     dd ddd ddd
                     nn nnn nnn

  LD A,(BC)          00 001 010    (= 0x0A)              1 byte    7T
  LD A,(DE)          00 011 010    (= 0x1A)              1 byte    7T
  LD (BC),A          00 000 010    (= 0x02)              1 byte    7T
  LD (DE),A          00 010 010    (= 0x12)              1 byte    7T

  LD A,(nn)          00 111 010    (= 0x3A)              3 bytes  13T
                     nn nnn nnn    low byte of address
                     nn nnn nnn    high byte of address

  LD (nn),A          00 110 010    (= 0x32)              3 bytes  13T
                     nn nnn nnn    low byte
                     nn nnn nnn    high byte

  LD A,I             11 101 101    ED prefix              2 bytes   9T
                     01 010 111    (= ED 57)
                     Flags: S,Z from I; H=0; P/V=IFF2; N=0

  LD A,R             11 101 101    ED prefix              2 bytes   9T
                     01 011 111    (= ED 5F)
                     Flags: S,Z from R; H=0; P/V=IFF2; N=0

  LD I,A             11 101 101    ED prefix              2 bytes   9T
                     01 000 111    (= ED 47)

  LD R,A             11 101 101    ED prefix              2 bytes   9T
                     01 001 111    (= ED 4F)
```

---

## 16-Bit Load Instructions

```text
  LD dd,nn           00 dd0 001                          3 bytes  10T
                     nn nnn nnn    low byte               dd = pair
                     nn nnn nnn    high byte

  LD IX,nn           11 011 101    DD prefix             4 bytes  14T
                     00 100 001    (= DD 21)
                     nn nnn nnn    low byte
                     nn nnn nnn    high byte

  LD IY,nn           11 111 101    FD prefix             4 bytes  14T
                     00 100 001    (= FD 21)
                     nn nnn nnn
                     nn nnn nnn

  LD HL,(nn)         00 101 010    (= 0x2A)              3 bytes  16T
                     nn nnn nnn    low byte of address
                     nn nnn nnn    high byte of address

  LD (nn),HL         00 100 010    (= 0x22)              3 bytes  16T
                     nn nnn nnn
                     nn nnn nnn

  LD dd,(nn)         11 101 101    ED prefix             4 bytes  20T
                     01 dd1 011
                     nn nnn nnn
                     nn nnn nnn

  LD (nn),dd         11 101 101    ED prefix             4 bytes  20T
                     01 dd0 011
                     nn nnn nnn
                     nn nnn nnn

  LD IX,(nn)         11 011 101    DD prefix             4 bytes  20T
                     00 101 010    (= DD 2A)
                     nn nnn nnn
                     nn nnn nnn

  LD (nn),IX         11 011 101    DD prefix             4 bytes  20T
                     00 100 010    (= DD 22)
                     nn nnn nnn
                     nn nnn nnn

  LD IY,(nn)         11 111 101    FD prefix             4 bytes  20T
                     00 101 010    (= FD 2A)
                     nn nnn nnn
                     nn nnn nnn

  LD (nn),IY         11 111 101    FD prefix             4 bytes  20T
                     00 100 010    (= FD 22)
                     nn nnn nnn
                     nn nnn nnn

  LD SP,HL           11 111 001    (= 0xF9)              1 byte    6T
  LD SP,IX           11 011 101  11 111 001  (= DD F9)   2 bytes  10T
  LD SP,IY           11 111 101  11 111 001  (= FD F9)   2 bytes  10T

  PUSH qq            11 qq0 101                          1 byte   11T
  POP  qq            11 qq0 001                          1 byte   10T

  PUSH IX            11 011 101  11 100 101  (= DD E5)   2 bytes  15T
  PUSH IY            11 111 101  11 100 101  (= FD E5)   2 bytes  15T
  POP  IX            11 011 101  11 100 001  (= DD E1)   2 bytes  14T
  POP  IY            11 111 101  11 100 001  (= FD E1)   2 bytes  14T
```

---

## Exchange, Block Transfer, and Block Search

```text
  EX DE,HL           11 101 011    (= 0xEB)              1 byte    4T
  EX AF,AF'          00 001 000    (= 0x08)              1 byte    4T
  EXX                11 011 001    (= 0xD9)              1 byte    4T

  EX (SP),HL         11 100 011    (= 0xE3)              1 byte   19T
  EX (SP),IX         11 011 101  11 100 011  (= DD E3)   2 bytes  23T
  EX (SP),IY         11 111 101  11 100 011  (= FD E3)   2 bytes  23T

  LDI                11 101 101  10 100 000  (= ED A0)   2 bytes  16T
  LDIR               11 101 101  10 110 000  (= ED B0)   2 bytes  21/16T
  LDD                11 101 101  10 101 000  (= ED A8)   2 bytes  16T
  LDDR               11 101 101  10 111 000  (= ED B8)   2 bytes  21/16T

  CPI                11 101 101  10 100 001  (= ED A1)   2 bytes  16T
  CPIR               11 101 101  10 110 001  (= ED B1)   2 bytes  21/16T
  CPD                11 101 101  10 101 001  (= ED A9)   2 bytes  16T
  CPDR               11 101 101  10 111 001  (= ED B9)   2 bytes  21/16T
```

---

## 8-Bit Arithmetic and Logic

```text
  The ALU operations all share the same encoding pattern.
  Bits 5-3 select the operation:

    000 = ADD A,    010 = SUB      100 = AND      110 = OR
    001 = ADC A,    011 = SBC A,   101 = XOR      111 = CP

  ALU r              10 OOO SSS                          1 byte    4T
                        |    |
                        |    +-- source register
                        +-- operation (see above)

  ALU n              11 OOO 110                          2 bytes   7T
                     nn nnn nnn
                        |
                        +-- operation

  ALU (HL)           10 OOO 110                          1 byte    7T

  ALU (IX+d)         11 011 101    DD prefix             3 bytes  19T
                     10 OOO 110
                     dd ddd ddd

  ALU (IY+d)         11 111 101    FD prefix             3 bytes  19T
                     10 OOO 110
                     dd ddd ddd

  Example: SUB (IX+5) = DD 96 05
           SUB = 010, so byte 2 = 10 010 110 = 0x96

  Hex for ALU n:  ADD=C6  ADC=CE  SUB=D6  SBC=DE
                  AND=E6  XOR=EE  OR=F6   CP=FE

  ---------------------------------------------------------------

  INC r              00 DDD 100                          1 byte    4T
  DEC r              00 DDD 101                          1 byte    4T

  INC (HL)           00 110 100    (= 0x34)              1 byte   11T
  DEC (HL)           00 110 101    (= 0x35)              1 byte   11T

  INC (IX+d)         11 011 101  00 110 100  dd          3 bytes  23T
                     (= DD 34 dd)
  DEC (IX+d)         11 011 101  00 110 101  dd          3 bytes  23T
                     (= DD 35 dd)

  INC (IY+d)         11 111 101  00 110 100  dd          3 bytes  23T
  DEC (IY+d)         11 111 101  00 110 101  dd          3 bytes  23T
```

---

## General-Purpose and CPU Control

```text
  DAA                00 100 111    (= 0x27)              1 byte    4T
  CPL                00 101 111    (= 0x2F)              1 byte    4T
  NEG                11 101 101  01 000 100  (= ED 44)   2 bytes   8T
  CCF                00 111 111    (= 0x3F)              1 byte    4T
  SCF                00 110 111    (= 0x37)              1 byte    4T
  NOP                00 000 000    (= 0x00)              1 byte    4T
  HALT               01 110 110    (= 0x76)              1 byte    4T
  DI                 11 110 011    (= 0xF3)              1 byte    4T
  EI                 11 111 011    (= 0xFB)              1 byte    4T
  IM 0               11 101 101  01 000 110  (= ED 46)   2 bytes   8T
  IM 1               11 101 101  01 010 110  (= ED 56)   2 bytes   8T
  IM 2               11 101 101  01 011 110  (= ED 5E)   2 bytes   8T
```

---

## 16-Bit Arithmetic

```text
  ADD HL,ss          00 ss1 001                          1 byte   11T
  ADC HL,ss          11 101 101  01 ss1 010  (ED)        2 bytes  15T
  SBC HL,ss          11 101 101  01 ss0 010  (ED)        2 bytes  15T

  ADD IX,pp          11 011 101  00 pp1 001  (DD)        2 bytes  15T
  ADD IY,rr          11 111 101  00 rr1 001  (FD)        2 bytes  15T

  Note: in ADD IX,pp the pp field uses IX where HL would be (pp=10).
        in ADD IY,rr the rr field uses IY where HL would be (rr=10).

  INC ss             00 ss0 011                          1 byte    6T
  DEC ss             00 ss1 011                          1 byte    6T

  INC IX             11 011 101  00 100 011  (= DD 23)   2 bytes  10T
  DEC IX             11 011 101  00 101 011  (= DD 2B)   2 bytes  10T
  INC IY             11 111 101  00 100 011  (= FD 23)   2 bytes  10T
  DEC IY             11 111 101  00 101 011  (= FD 2B)   2 bytes  10T
```

---

## Rotate and Shift

```text
  Accumulator rotates (no prefix, affect C/H/N flags only):

  RLCA               00 000 111    (= 0x07)              1 byte    4T
  RRCA               00 001 111    (= 0x0F)              1 byte    4T
  RLA                00 010 111    (= 0x17)              1 byte    4T
  RRA                00 011 111    (= 0x1F)              1 byte    4T

  ---------------------------------------------------------------

  CB-prefixed rotate/shift (affect all flags including S,Z,P):

  Bits 5-3 select the operation:

    000 = RLC     010 = RL      100 = SLA     110 = SLS*
    001 = RRC     011 = RR      101 = SRA     111 = SRL

    * SLS (also called SLL) is undocumented.

  OP r               11 001 011  00 OOO SSS  (CB)        2 bytes   8T
                                    |    |
                                    |    +-- register
                                    +-- operation

  OP (HL)            11 001 011  00 OOO 110  (CB)        2 bytes  15T

  OP (IX+d)          11 011 101                          4 bytes  23T
                     11 001 011    DD CB prefix
                     dd ddd ddd    displacement BEFORE opcode
                     00 OOO 110    opcode byte (register = 110)

  OP (IY+d)          11 111 101                          4 bytes  23T
                     11 001 011    FD CB prefix
                     dd ddd ddd    displacement BEFORE opcode
                     00 OOO 110

  Note: DDCB/FDCB is unusual -- the displacement byte comes
  BEFORE the opcode byte. This is a common source of emulator bugs.

  Example: RL (IX+3) = DD CB 03 16
           RL = 010, (HL) slot = 110, so opcode = 00 010 110 = 0x16

  ---------------------------------------------------------------

  BCD digit rotate:

  RLD                11 101 101  01 101 111  (= ED 6F)   2 bytes  18T
  RRD                11 101 101  01 100 111  (= ED 67)   2 bytes  18T
```

---

## Bit Manipulation

```text
  BIT, SET, and RES share the same encoding. Bits 7-6 select the group:

    01 = BIT (test bit)
    10 = RES (reset/clear bit)
    11 = SET (set bit)

  BIT bbb,r          11 001 011  01 bbb SSS  (CB)        2 bytes   8T
  RES bbb,r          11 001 011  10 bbb SSS  (CB)        2 bytes   8T
  SET bbb,r          11 001 011  11 bbb SSS  (CB)        2 bytes   8T
                                    |    |
                                    |    +-- register
                                    +-- bit number (0-7)

  BIT bbb,(HL)       11 001 011  01 bbb 110  (CB)        2 bytes  12T
  RES bbb,(HL)       11 001 011  10 bbb 110  (CB)        2 bytes  15T
  SET bbb,(HL)       11 001 011  11 bbb 110  (CB)        2 bytes  15T

  BIT bbb,(IX+d)     11 011 101                          4 bytes  20T
                     11 001 011    DD CB prefix
                     dd ddd ddd    displacement
                     01 bbb 110    opcode

  SET bbb,(IX+d)     DD CB dd  11 bbb 110                4 bytes  23T
  RES bbb,(IX+d)     DD CB dd  10 bbb 110                4 bytes  23T

  (IY+d) variants use FD prefix instead of DD.)

  Example: SET 3,(IX+2) = DD CB 02 DE
           SET=11, bit 3=011, (HL)=110, so opcode = 11 011 110 = 0xDE

  ---------------------------------------------------------------

  DDCB/FDCB undocumented store behavior:

  When the register field is NOT 110 (the (HL) slot), the result is
  both written to memory AND stored in the named register:

    DD CB 05 C0 = SET 0,(IX+5) -> B    (register field 000 = B)
    DD CB 05 C1 = SET 0,(IX+5) -> C    (register field 001 = C)
    DD CB 05 C6 = SET 0,(IX+5)         (register field 110 = normal)

  This applies to all SET, RES, and rotate/shift DDCB/FDCB opcodes.
```

---

## Jump Instructions

```text
  JP nn              11 000 011    (= 0xC3)              3 bytes  10T
                     nn nnn nnn    low byte
                     nn nnn nnn    high byte

  JP cc,nn           11 ccc 010                          3 bytes  10T
                     nn nnn nnn       cc = condition
                     nn nnn nnn       (always 10T, no branch penalty)

  JR e               00 011 000    (= 0x18)              2 bytes  12T
                     ee eee eee    signed offset

  JR cc,e            00 ccc 000                          2 bytes  7/12T
                     ee eee eee    7T not taken, 12T taken
                        |
                        +-- cc: 100=NZ  101=Z  110=NC  111=C
                            (only 4 conditions, not all 8)

  JP (HL)            11 101 001    (= 0xE9)              1 byte    4T
  JP (IX)            11 011 101  11 101 001  (= DD E9)   2 bytes   8T
  JP (IY)            11 111 101  11 101 001  (= FD E9)   2 bytes   8T

  DJNZ e             00 010 000    (= 0x10)              2 bytes  8/13T
                     ee eee eee    8T if B=0, 13T if B!=0
```

---

## Call and Return

```text
  CALL nn            11 001 101    (= 0xCD)              3 bytes  17T
                     nn nnn nnn
                     nn nnn nnn

  CALL cc,nn         11 ccc 100                          3 bytes  10/17T
                     nn nnn nnn    10T not taken, 17T taken
                     nn nnn nnn

  RET                11 001 001    (= 0xC9)              1 byte   10T

  RET cc             11 ccc 000                          1 byte   5/11T
                                   5T not taken, 11T taken

  RETI               11 101 101  01 001 101  (= ED 4D)   2 bytes  14T
  RETN               11 101 101  01 000 101  (= ED 45)   2 bytes  14T

  RST p              11 ttt 111                          1 byte   11T
                        |
                        +-- restart address:
                            000=00  001=08  010=10  011=18
                            100=20  101=28  110=30  111=38
```

---

## Input and Output

```text
  IN A,(n)           11 011 011    (= 0xDB)              2 bytes  11T
                     nn nnn nnn
                     Address bus: A15-A8 = A, A7-A0 = n

  IN r,(C)           11 101 101  01 DDD 000  (ED)        2 bytes  12T
                                    |
                                    +-- destination register
                     Address bus: full 16-bit BC

  OUT (n),A          11 010 011    (= 0xD3)              2 bytes  11T
                     nn nnn nnn
                     Address bus: A15-A8 = A, A7-A0 = n

  OUT (C),r          11 101 101  01 SSS 001  (ED)        2 bytes  12T
                                    |
                                    +-- source register
                     Address bus: full 16-bit BC

  ---------------------------------------------------------------

  Block I/O:

  INI                ED A2    (HL)<-port(C), B--, HL++   2 bytes  16T
  INIR               ED B2    INI repeated until B=0     2 bytes  21/16T
  IND                ED AA    (HL)<-port(C), B--, HL--   2 bytes  16T
  INDR               ED BA    IND repeated until B=0     2 bytes  21/16T

  OUTI               ED A3    port(C)<-(HL), B--, HL++   2 bytes  16T
  OTIR               ED B3    OUTI repeated until B=0    2 bytes  21/16T
  OUTD               ED AB    port(C)<-(HL), B--, HL--   2 bytes  16T
  OTDR               ED BB    OUTD repeated until B=0    2 bytes  21/16T
```

---

## Undocumented Instructions

```text
  SLS r (SLL)        CB  00 110 SSS                      2 bytes   8T
                     Like SLA but sets bit 0 to 1 instead of 0.

  IXH/IXL registers (DD prefix replaces H/L with IXH/IXL):

  LD IXH,n           DD 26 nn                            3 bytes   8T
  LD IXL,n           DD 2E nn                            3 bytes   8T
  INC IXH            DD 24                               2 bytes   8T
  DEC IXH            DD 25                               2 bytes   8T
  INC IXL            DD 2C                               2 bytes   8T
  DEC IXL            DD 2D                               2 bytes   8T
  LD r,IXH           DD  01 DDD 100                      2 bytes   8T
  LD r,IXL           DD  01 DDD 101                      2 bytes   8T
  LD IXH,r           DD  01 100 SSS                      2 bytes   8T
  LD IXL,r           DD  01 101 SSS                      2 bytes   8T
  ALU IXH            DD  10 OOO 100                      2 bytes   8T
  ALU IXL            DD  10 OOO 101                      2 bytes   8T

  All IXH/IXL instructions have IYH/IYL equivalents with FD prefix.

  IN (C)             ED 70    Read port, set flags, discard result
  OUT (C),0          ED 71    Write 0 to port(C)

  NEG mirrors:       ED 4C/54/5C/64/6C/74/7C  (all = NEG)
  RETN mirrors:      ED 55/65/75              (all = RETN)
  RETI mirrors:      ED 5D/6D/7D              (all = RETI)
  IM 0 mirrors:      ED 4E/66/6E              (all = IM 0)

  Undefined main:    Execute as NOP (4T)
  Undefined ED:      Execute as NOP (8T)  [ranges 00-3F, 80-9F, C0-FF]
  Undefined DD/FD:   Execute base opcode + 4T prefix penalty
```

---

## Prefix Byte Summary

```text
  CB  (0xCB)    Bit operations, rotates, and shifts
  ED  (0xED)    Extended: block ops, 16-bit ALU, I/O, IM, NEG
  DD  (0xDD)    IX-indexed: replaces HL with IX, H/L with IXH/IXL
  FD  (0xFD)    IY-indexed: replaces HL with IY, H/L with IYH/IYL

  DDCB / FDCB:  Indexed bit operations
                 Encoding: DD CB dd op  (displacement BEFORE opcode)
                 4 bytes total. R increments twice (prefix + CB).
```
