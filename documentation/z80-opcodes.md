# Z80A Instruction Set Reference

Complete opcode reference for the Z80A CPU as implemented in this emulator.
All documented and undocumented instructions are included
(ZEXALL 67/67, FUSE 1356/1356 pass).

**Flag notation:** `*` = affected by result, `-` = not affected,
`0` = reset, `1` = set, `P` = parity, `V` = overflow

**Operand abbreviations used in the tables:**

| Symbol | Meaning                                      |
|--------|----------------------------------------------|
| r, r'  | Any 8-bit register: A, B, C, D, E, H, L      |
| s      | Any 8-bit source: r, n, (HL), (IX+d), (IY+d) |
| n      | 8-bit immediate value                        |
| nn     | 16-bit immediate value                       |
| d      | 8-bit signed displacement (-128 to +127)     |
| e      | 8-bit signed relative offset (-126 to +129)  |
| b      | Bit number (0-7)                             |
| dd, ss | Register pair: BC, DE, HL, SP                |
| qq     | Register pair (push/pop): BC, DE, HL, AF     |
| pp     | Register pair (IX ops): BC, DE, IX, SP       |
| rr     | Register pair (IY ops): BC, DE, IY, SP       |
| cc     | Condition code: NZ, Z, NC, C, PO, PE, P, M   |
| p      | RST target: 00, 08, 10, 18, 20, 28, 30, 38   |

---

## Table 1 -- 8-Bit Load Instructions

| Mnemonic    | Operation   | S | Z | H | P/V  | N | C | Hex           | Bytes | M | T  | Notes                 |
|-------------|-------------|---|---|---|------|---|---|---------------|-------|---|----|-----------------------|
| LD r,r'     | r <- r'     | - | - | - | -    | - | - | `xx`          | 1     | 1 | 4  | r=000-111, r'=000-111 |
| LD r,n      | r <- n      | - | - | - | -    | - | - | `xx nn`       | 2     | 2 | 7  |                       |
| LD r,(HL)   | r <- (HL)   | - | - | - | -    | - | - | `xx`          | 1     | 2 | 7  |                       |
| LD r,(IX+d) | r <- (IX+d) | - | - | - | -    | - | - | `DD xx dd`    | 3     | 5 | 19 |                       |
| LD r,(IY+d) | r <- (IY+d) | - | - | - | -    | - | - | `FD xx dd`    | 3     | 5 | 19 |                       |
| LD (HL),r   | (HL) <- r   | - | - | - | -    | - | - | `7x`          | 1     | 2 | 7  |                       |
| LD (IX+d),r | (IX+d) <- r | - | - | - | -    | - | - | `DD 7x dd`    | 3     | 5 | 19 |                       |
| LD (IY+d),r | (IY+d) <- r | - | - | - | -    | - | - | `FD 7x dd`    | 3     | 5 | 19 |                       |
| LD (HL),n   | (HL) <- n   | - | - | - | -    | - | - | `36 nn`       | 2     | 3 | 10 |                       |
| LD (IX+d),n | (IX+d) <- n | - | - | - | -    | - | - | `DD 36 dd nn` | 4     | 5 | 19 |                       |
| LD (IY+d),n | (IY+d) <- n | - | - | - | -    | - | - | `FD 36 dd nn` | 4     | 5 | 19 |                       |
| LD A,(BC)   | A <- (BC)   | - | - | - | -    | - | - | `0A`          | 1     | 2 | 7  |                       |
| LD A,(DE)   | A <- (DE)   | - | - | - | -    | - | - | `1A`          | 1     | 2 | 7  |                       |
| LD A,(nn)   | A <- (nn)   | - | - | - | -    | - | - | `3A nn nn`    | 3     | 4 | 13 |                       |
| LD (BC),A   | (BC) <- A   | - | - | - | -    | - | - | `02`          | 1     | 2 | 7  |                       |
| LD (DE),A   | (DE) <- A   | - | - | - | -    | - | - | `12`          | 1     | 2 | 7  |                       |
| LD (nn),A   | (nn) <- A   | - | - | - | -    | - | - | `32 nn nn`    | 3     | 4 | 13 |                       |
| LD A,I      | A <- I      | * | * | 0 | IFF2 | 0 | - | `ED 57`       | 2     | 2 | 9  |                       |
| LD A,R      | A <- R      | * | * | 0 | IFF2 | 0 | - | `ED 5F`       | 2     | 2 | 9  |                       |
| LD I,A      | I <- A      | - | - | - | -    | - | - | `ED 47`       | 2     | 2 | 9  |                       |
| LD R,A      | R <- A      | - | - | - | -    | - | - | `ED 4F`       | 2     | 2 | 9  |                       |

> **Register encoding (r):** B=000, C=001, D=010, E=011, H=100, L=101, (HL)=110, A=111

---

## Table 2 -- 16-Bit Load Instructions

| Mnemonic   | Operation                    | S | Z | H | P/V | N | C | Hex              | Bytes | M | T  | Notes                       |
|------------|------------------------------|---|---|---|-----|---|---|------------------|-------|---|----|-----------------------------|
| LD dd,nn   | dd <- nn                     | - | - | - | -   | - | - | `x1 nn nn`       | 3     | 3 | 10 | dd: 00=BC 01=DE 10=HL 11=SP |
| LD IX,nn   | IX <- nn                     | - | - | - | -   | - | - | `DD 21 nn nn`    | 4     | 4 | 14 |                             |
| LD IY,nn   | IY <- nn                     | - | - | - | -   | - | - | `FD 21 nn nn`    | 4     | 4 | 14 |                             |
| LD HL,(nn) | H <- (nn+1), L <- (nn)       | - | - | - | -   | - | - | `2A nn nn`       | 3     | 5 | 16 |                             |
| LD dd,(nn) | dd <- (nn)                   | - | - | - | -   | - | - | `ED 4B/5B/6B/7B` | 4     | 6 | 20 |                             |
| LD IX,(nn) | IX <- (nn)                   | - | - | - | -   | - | - | `DD 2A nn nn`    | 4     | 6 | 20 |                             |
| LD IY,(nn) | IY <- (nn)                   | - | - | - | -   | - | - | `FD 2A nn nn`    | 4     | 6 | 20 |                             |
| LD (nn),HL | (nn) <- L, (nn+1) <- H       | - | - | - | -   | - | - | `22 nn nn`       | 3     | 5 | 16 |                             |
| LD (nn),dd | (nn) <- dd                   | - | - | - | -   | - | - | `ED 43/53/63/73` | 4     | 6 | 20 |                             |
| LD (nn),IX | (nn) <- IX                   | - | - | - | -   | - | - | `DD 22 nn nn`    | 4     | 6 | 20 |                             |
| LD (nn),IY | (nn) <- IY                   | - | - | - | -   | - | - | `FD 22 nn nn`    | 4     | 6 | 20 |                             |
| LD SP,HL   | SP <- HL                     | - | - | - | -   | - | - | `F9`             | 1     | 1 | 6  |                             |
| LD SP,IX   | SP <- IX                     | - | - | - | -   | - | - | `DD F9`          | 2     | 2 | 10 |                             |
| LD SP,IY   | SP <- IY                     | - | - | - | -   | - | - | `FD F9`          | 2     | 2 | 10 |                             |
| PUSH qq    | (SP-1) <- qqH, (SP-2) <- qqL | - | - | - | -   | - | - | `C5/D5/E5/F5`    | 1     | 3 | 11 | qq: BC DE HL AF             |
| PUSH IX    | (SP-2..SP-1) <- IX           | - | - | - | -   | - | - | `DD E5`          | 2     | 4 | 15 |                             |
| PUSH IY    | (SP-2..SP-1) <- IY           | - | - | - | -   | - | - | `FD E5`          | 2     | 4 | 15 |                             |
| POP qq     | qqL <- (SP), qqH <- (SP+1)   | - | - | - | -   | - | - | `C1/D1/E1/F1`    | 1     | 3 | 10 | qq: BC DE HL AF             |
| POP IX     | IX <- (SP..SP+1)             | - | - | - | -   | - | - | `DD E1`          | 2     | 4 | 14 |                             |
| POP IY     | IY <- (SP..SP+1)             | - | - | - | -   | - | - | `FD E1`          | 2     | 4 | 14 |                             |

---

## Table 3 -- Exchange, Block Transfer, and Block Search

| Mnemonic   | Operation                        | S | Z | H | P/V | N | C | Hex     | Bytes | M   | T     | Notes                            |
|------------|----------------------------------|---|---|---|-----|---|---|---------|-------|-----|-------|----------------------------------|
| EX DE,HL   | DE <-> HL                        | - | - | - | -   | - | - | `EB`    | 1     | 1   | 4     |                                  |
| EX AF,AF'  | AF <-> AF'                       | - | - | - | -   | - | - | `08`    | 1     | 1   | 4     |                                  |
| EXX        | BC,DE,HL <-> BC',DE',HL'         | - | - | - | -   | - | - | `D9`    | 1     | 1   | 4     | Swap main/shadow register groups |
| EX (SP),HL | H <-> (SP+1), L <-> (SP)         | - | - | - | -   | - | - | `E3`    | 1     | 5   | 19    |                                  |
| EX (SP),IX | IXH <-> (SP+1), IXL <-> (SP)     | - | - | - | -   | - | - | `DD E3` | 2     | 6   | 23    |                                  |
| EX (SP),IY | IYH <-> (SP+1), IYL <-> (SP)     | - | - | - | -   | - | - | `FD E3` | 2     | 6   | 23    |                                  |
| LDI        | (DE) <- (HL), DE++, HL++, BC--   | - | - | 0 | *   | 0 | - | `ED A0` | 2     | 4   | 16    | P/V=1 if BC-1!=0                 |
| LDIR       | LDI repeated until BC=0          | - | - | 0 | 0   | 0 | - | `ED B0` | 2     | 5/4 | 21/16 | 21T if BC!=0, 16T if BC=0        |
| LDD        | (DE) <- (HL), DE--, HL--, BC--   | - | - | 0 | *   | 0 | - | `ED A8` | 2     | 4   | 16    | P/V=1 if BC-1!=0                 |
| LDDR       | LDD repeated until BC=0          | - | - | 0 | 0   | 0 | - | `ED B8` | 2     | 5/4 | 21/16 |                                  |
| CPI        | A-(HL), HL++, BC--               | * | * | * | *   | 1 | - | `ED A1` | 2     | 4   | 16    | P/V=1 if BC-1!=0                 |
| CPIR       | CPI repeated until BC=0 or match | * | * | * | *   | 1 | - | `ED B1` | 2     | 5/4 | 21/16 |                                  |
| CPD        | A-(HL), HL--, BC--               | * | * | * | *   | 1 | - | `ED A9` | 2     | 4   | 16    |                                  |
| CPDR       | CPD repeated until BC=0 or match | * | * | * | *   | 1 | - | `ED B9` | 2     | 5/4 | 21/16 |                                  |

---

## Table 4 -- 8-Bit Arithmetic and Logic

| Mnemonic     | Operation                       | S | Z | H | P/V | N | C | Hex        | Bytes | M | T  | Notes                                 |
|--------------|---------------------------------|---|---|---|-----|---|---|------------|-------|---|----|---------------------------------------|
| ADD A,r      | A <- A+r                        | * | * | * | V   | 0 | * | `8x`       | 1     | 1 | 4  | r: B=80 C=81 D=82 E=83 H=84 L=85 A=87 |
| ADD A,n      | A <- A+n                        | * | * | * | V   | 0 | * | `C6 nn`    | 2     | 2 | 7  |                                       |
| ADD A,(HL)   | A <- A+(HL)                     | * | * | * | V   | 0 | * | `86`       | 1     | 2 | 7  |                                       |
| ADD A,(IX+d) | A <- A+(IX+d)                   | * | * | * | V   | 0 | * | `DD 86 dd` | 3     | 5 | 19 |                                       |
| ADD A,(IY+d) | A <- A+(IY+d)                   | * | * | * | V   | 0 | * | `FD 86 dd` | 3     | 5 | 19 |                                       |
| ADC A,r      | A <- A+r+CY                     | * | * | * | V   | 0 | * | `8x`       | 1     | 1 | 4  | r: 88-8F                              |
| ADC A,n      | A <- A+n+CY                     | * | * | * | V   | 0 | * | `CE nn`    | 2     | 2 | 7  |                                       |
| ADC A,(HL)   | A <- A+(HL)+CY                  | * | * | * | V   | 0 | * | `8E`       | 1     | 2 | 7  |                                       |
| ADC A,(IX+d) | A <- A+(IX+d)+CY                | * | * | * | V   | 0 | * | `DD 8E dd` | 3     | 5 | 19 |                                       |
| ADC A,(IY+d) | A <- A+(IY+d)+CY                | * | * | * | V   | 0 | * | `FD 8E dd` | 3     | 5 | 19 |                                       |
| SUB s        | A <- A-s                        | * | * | * | V   | 1 | * | `9x`       | 1     | 1 | 4  | s is any r, n, (HL), (IX+d), (IY+d)   |
| SUB n        | A <- A-n                        | * | * | * | V   | 1 | * | `D6 nn`    | 2     | 2 | 7  |                                       |
| SUB (HL)     | A <- A-(HL)                     | * | * | * | V   | 1 | * | `96`       | 1     | 2 | 7  |                                       |
| SBC A,s      | A <- A-s-CY                     | * | * | * | V   | 1 | * | `9x`       | 1     | 1 | 4  | Same operand forms as SUB             |
| SBC A,n      | A <- A-n-CY                     | * | * | * | V   | 1 | * | `DE nn`    | 2     | 2 | 7  |                                       |
| AND s        | A <- A AND s                    | * | * | 1 | P   | 0 | 0 | `Ax`       | 1     | 1 | 4  |                                       |
| AND n        | A <- A AND n                    | * | * | 1 | P   | 0 | 0 | `E6 nn`    | 2     | 2 | 7  |                                       |
| OR s         | A <- A OR s                     | * | * | 0 | P   | 0 | 0 | `Bx`       | 1     | 1 | 4  |                                       |
| OR n         | A <- A OR n                     | * | * | 0 | P   | 0 | 0 | `F6 nn`    | 2     | 2 | 7  |                                       |
| XOR s        | A <- A XOR s                    | * | * | 0 | P   | 0 | 0 | `Ax`       | 1     | 1 | 4  |                                       |
| XOR n        | A <- A XOR n                    | * | * | 0 | P   | 0 | 0 | `EE nn`    | 2     | 2 | 7  |                                       |
| CP s         | A-s (compare, result discarded) | * | * | * | V   | 1 | * | `Bx`       | 1     | 1 | 4  |                                       |
| CP n         | A-n                             | * | * | * | V   | 1 | * | `FE nn`    | 2     | 2 | 7  |                                       |
| INC r        | r <- r+1                        | * | * | * | V   | 0 | - | `xx`       | 1     | 1 | 4  | B=04 C=0C D=14 E=1C H=24 L=2C A=3C    |
| INC (HL)     | (HL) <- (HL)+1                  | * | * | * | V   | 0 | - | `34`       | 1     | 3 | 11 |                                       |
| INC (IX+d)   | (IX+d) <- (IX+d)+1              | * | * | * | V   | 0 | - | `DD 34 dd` | 3     | 6 | 23 |                                       |
| INC (IY+d)   | (IY+d) <- (IY+d)+1              | * | * | * | V   | 0 | - | `FD 34 dd` | 3     | 6 | 23 |                                       |
| DEC r        | r <- r-1                        | * | * | * | V   | 1 | - | `xx`       | 1     | 1 | 4  | B=05 C=0D D=15 E=1D H=25 L=2D A=3D    |
| DEC (HL)     | (HL) <- (HL)-1                  | * | * | * | V   | 1 | - | `35`       | 1     | 3 | 11 |                                       |
| DEC (IX+d)   | (IX+d) <- (IX+d)-1              | * | * | * | V   | 1 | - | `DD 35 dd` | 3     | 6 | 23 |                                       |
| DEC (IY+d)   | (IY+d) <- (IY+d)-1              | * | * | * | V   | 1 | - | `FD 35 dd` | 3     | 6 | 23 |                                       |

---

## Table 5 -- General-Purpose and CPU Control

| Mnemonic | Operation                  | S | Z | H | P/V | N | C | Hex     | Bytes | M | T | Notes                           |
|----------|----------------------------|---|---|---|-----|---|---|---------|-------|---|---|---------------------------------|
| DAA      | Decimal adjust accumulator | * | * | * | P   | - | * | `27`    | 1     | 1 | 4 | BCD correction after add/sub    |
| CPL      | A <- ~A                    | - | - | 1 | -   | 1 | - | `2F`    | 1     | 1 | 4 | Ones complement                 |
| NEG      | A <- 0-A                   | * | * | * | V   | 1 | * | `ED 44` | 2     | 2 | 8 | Twos complement negate          |
| CCF      | CY <- ~CY                  | - | - | * | -   | 0 | * | `3F`    | 1     | 1 | 4 | Complement carry flag           |
| SCF      | CY <- 1                    | - | - | 0 | -   | 0 | 1 | `37`    | 1     | 1 | 4 | Set carry flag                  |
| NOP      | No operation               | - | - | - | -   | - | - | `00`    | 1     | 1 | 4 |                                 |
| HALT     | CPU halted until interrupt | - | - | - | -   | - | - | `76`    | 1     | 1 | 4 | Executes NOPs at halt address   |
| DI       | IFF1 <- 0, IFF2 <- 0       | - | - | - | -   | - | - | `F3`    | 1     | 1 | 4 | Disable interrupts              |
| EI       | IFF1 <- 1, IFF2 <- 1       | - | - | - | -   | - | - | `FB`    | 1     | 1 | 4 | Enable interrupts               |
| IM 0     | Set interrupt mode 0       | - | - | - | -   | - | - | `ED 46` | 2     | 2 | 8 | Execute instruction on data bus |
| IM 1     | Set interrupt mode 1       | - | - | - | -   | - | - | `ED 56` | 2     | 2 | 8 | Call 0x0038                     |
| IM 2     | Set interrupt mode 2       | - | - | - | -   | - | - | `ED 5E` | 2     | 2 | 8 | Vectored: (I*256+bus)           |

---

## Table 6 -- 16-Bit Arithmetic

| Mnemonic  | Operation      | S | Z | H | P/V | N | C | Hex              | Bytes | M | T  | Notes           |
|-----------|----------------|---|---|---|-----|---|---|------------------|-------|---|----|-----------------|
| ADD HL,ss | HL <- HL+ss    | - | - | * | -   | 0 | * | `09/19/29/39`    | 1     | 3 | 11 | ss: BC DE HL SP |
| ADC HL,ss | HL <- HL+ss+CY | * | * | * | V   | 0 | * | `ED 4A/5A/6A/7A` | 2     | 4 | 15 |                 |
| SBC HL,ss | HL <- HL-ss-CY | * | * | * | V   | 1 | * | `ED 42/52/62/72` | 2     | 4 | 15 |                 |
| ADD IX,pp | IX <- IX+pp    | - | - | * | -   | 0 | * | `DD 09/19/29/39` | 2     | 4 | 15 | pp: BC DE IX SP |
| ADD IY,rr | IY <- IY+rr    | - | - | * | -   | 0 | * | `FD 09/19/29/39` | 2     | 4 | 15 | rr: BC DE IY SP |
| INC ss    | ss <- ss+1     | - | - | - | -   | - | - | `03/13/23/33`    | 1     | 1 | 6  |                 |
| INC IX    | IX <- IX+1     | - | - | - | -   | - | - | `DD 23`          | 2     | 2 | 10 |                 |
| INC IY    | IY <- IY+1     | - | - | - | -   | - | - | `FD 23`          | 2     | 2 | 10 |                 |
| DEC ss    | ss <- ss-1     | - | - | - | -   | - | - | `0B/1B/2B/3B`    | 1     | 1 | 6  |                 |
| DEC IX    | IX <- IX-1     | - | - | - | -   | - | - | `DD 2B`          | 2     | 2 | 10 |                 |
| DEC IY    | IY <- IY-1     | - | - | - | -   | - | - | `FD 2B`          | 2     | 2 | 10 |                 |

---

## Table 7 -- Rotate and Shift

| Mnemonic   | Operation                       | S | Z | H | P/V | N | C | Hex           | Bytes | M | T  | Notes                                             |
|------------|---------------------------------|---|---|---|-----|---|---|---------------|-------|---|----|---------------------------------------------------|
| RLCA       | Rotate A left circular          | - | - | 0 | -   | 0 | * | `07`          | 1     | 1 | 4  | Bit 7 -> CY and bit 0                             |
| RLA        | Rotate A left through carry     | - | - | 0 | -   | 0 | * | `17`          | 1     | 1 | 4  | CY -> bit 0, bit 7 -> CY                          |
| RRCA       | Rotate A right circular         | - | - | 0 | -   | 0 | * | `0F`          | 1     | 1 | 4  | Bit 0 -> CY and bit 7                             |
| RRA        | Rotate A right through carry    | - | - | 0 | -   | 0 | * | `1F`          | 1     | 1 | 4  | CY -> bit 7, bit 0 -> CY                          |
| RLC r      | Rotate r left circular          | * | * | 0 | P   | 0 | * | `CB 0x`       | 2     | 2 | 8  | r: B=00 C=01 D=02 E=03 H=04 L=05 A=07             |
| RLC (HL)   | Rotate (HL) left circular       | * | * | 0 | P   | 0 | * | `CB 06`       | 2     | 4 | 15 |                                                   |
| RLC (IX+d) | Rotate (IX+d) left circular     | * | * | 0 | P   | 0 | * | `DD CB dd 06` | 4     | 6 | 23 |                                                   |
| RLC (IY+d) | Rotate (IY+d) left circular     | * | * | 0 | P   | 0 | * | `FD CB dd 06` | 4     | 6 | 23 |                                                   |
| RL r       | Rotate r left through carry     | * | * | 0 | P   | 0 | * | `CB 1x`       | 2     | 2 | 8  | Same r encoding as RLC                            |
| RL (HL)    | Rotate (HL) left through carry  | * | * | 0 | P   | 0 | * | `CB 16`       | 2     | 4 | 15 |                                                   |
| RRC r      | Rotate r right circular         | * | * | 0 | P   | 0 | * | `CB 0x`       | 2     | 2 | 8  | r: 08-0F                                          |
| RRC (HL)   | Rotate (HL) right circular      | * | * | 0 | P   | 0 | * | `CB 0E`       | 2     | 4 | 15 |                                                   |
| RR r       | Rotate r right through carry    | * | * | 0 | P   | 0 | * | `CB 1x`       | 2     | 2 | 8  | r: 18-1F                                          |
| RR (HL)    | Rotate (HL) right through carry | * | * | 0 | P   | 0 | * | `CB 1E`       | 2     | 4 | 15 |                                                   |
| SLA r      | Shift r left arithmetic         | * | * | 0 | P   | 0 | * | `CB 2x`       | 2     | 2 | 8  | Bit 0 <- 0, bit 7 -> CY                           |
| SLA (HL)   | Shift (HL) left arithmetic      | * | * | 0 | P   | 0 | * | `CB 26`       | 2     | 4 | 15 |                                                   |
| SRA r      | Shift r right arithmetic        | * | * | 0 | P   | 0 | * | `CB 2x`       | 2     | 2 | 8  | Bit 7 unchanged, bit 0 -> CY                      |
| SRA (HL)   | Shift (HL) right arithmetic     | * | * | 0 | P   | 0 | * | `CB 2E`       | 2     | 4 | 15 |                                                   |
| SRL r      | Shift r right logical           | * | * | 0 | P   | 0 | * | `CB 3x`       | 2     | 2 | 8  | Bit 7 <- 0, bit 0 -> CY                           |
| SRL (HL)   | Shift (HL) right logical        | * | * | 0 | P   | 0 | * | `CB 3E`       | 2     | 4 | 15 |                                                   |
| SLS r      | Shift r left, set bit 0         | * | * | 0 | P   | 0 | * | `CB 3x`       | 2     | 2 | 8  | **Undocumented** (SLL)                            |
| RLD        | Rotate left digit (BCD)         | * | * | 0 | P   | 0 | - | `ED 6F`       | 2     | 5 | 18 | (HL) low->high, A low->(HL) low, (HL) high->A low |
| RRD        | Rotate right digit (BCD)        | * | * | 0 | P   | 0 | - | `ED 67`       | 2     | 5 | 18 | Reverse of RLD                                    |

> All CB-prefixed rotate/shift on (IX+d)/(IY+d) use DDCB/FDCB encoding:
> `DD CB dd op` or `FD CB dd op` (displacement before opcode). T-states: 23.

---

## Table 8 -- Bit Manipulation

| Mnemonic     | Operation      | S | Z | H | P/V | N | C | Hex           | Bytes | M | T  | Notes                  |
|--------------|----------------|---|---|---|-----|---|---|---------------|-------|---|----|------------------------|
| BIT b,r      | Z <- ~r_b      | X | * | 1 | X   | 0 | - | `CB xx`       | 2     | 2 | 8  | b=0-7, r=B,C,D,E,H,L,A |
| BIT b,(HL)   | Z <- ~(HL)_b   | X | * | 1 | X   | 0 | - | `CB xx`       | 2     | 3 | 12 |                        |
| BIT b,(IX+d) | Z <- ~(IX+d)_b | X | * | 1 | X   | 0 | - | `DD CB dd xx` | 4     | 5 | 20 |                        |
| BIT b,(IY+d) | Z <- ~(IY+d)_b | X | * | 1 | X   | 0 | - | `FD CB dd xx` | 4     | 5 | 20 |                        |
| SET b,r      | r_b <- 1       | - | - | - | -   | - | - | `CB xx`       | 2     | 2 | 8  |                        |
| SET b,(HL)   | (HL)_b <- 1    | - | - | - | -   | - | - | `CB xx`       | 2     | 4 | 15 |                        |
| SET b,(IX+d) | (IX+d)_b <- 1  | - | - | - | -   | - | - | `DD CB dd xx` | 4     | 6 | 23 |                        |
| SET b,(IY+d) | (IY+d)_b <- 1  | - | - | - | -   | - | - | `FD CB dd xx` | 4     | 6 | 23 |                        |
| RES b,r      | r_b <- 0       | - | - | - | -   | - | - | `CB xx`       | 2     | 2 | 8  |                        |
| RES b,(HL)   | (HL)_b <- 0    | - | - | - | -   | - | - | `CB xx`       | 2     | 4 | 15 |                        |
| RES b,(IX+d) | (IX+d)_b <- 0  | - | - | - | -   | - | - | `DD CB dd xx` | 4     | 6 | 23 |                        |
| RES b,(IY+d) | (IY+d)_b <- 0  | - | - | - | -   | - | - | `FD CB dd xx` | 4     | 6 | 23 |                        |

> **CB opcode encoding:** bits 7-6 = group (00=rotate/shift, 01=BIT,
> 10=RES, 11=SET), bits 5-3 = bit number (BIT/SET/RES) or operation
> (rotate/shift), bits 2-0 = register.
>
> **DDCB/FDCB undocumented behavior:** SET/RES/rotate/shift on
> (IX+d)/(IY+d) also store the result into a register when the register
> field is not 110 (HL). For example, `DD CB dd C0` does
> `SET 0,(IX+d)` and also stores the result into B.

---

## Table 9 -- Jump Instructions

| Mnemonic | Operation                     | S | Z | H | P/V | N | C | Hex        | Bytes | M   | T    | Notes                             |
|----------|-------------------------------|---|---|---|-----|---|---|------------|-------|-----|------|-----------------------------------|
| JP nn    | PC <- nn                      | - | - | - | -   | - | - | `C3 nn nn` | 3     | 3   | 10   |                                   |
| JP cc,nn | If cc true: PC <- nn          | - | - | - | -   | - | - | `xx nn nn` | 3     | 3   | 10   | Always 10T (no branch penalty)    |
| JR e     | PC <- PC+e                    | - | - | - | -   | - | - | `18 ee`    | 2     | 3   | 12   | e is signed offset (-126 to +129) |
| JR C,e   | If C=1: PC <- PC+e            | - | - | - | -   | - | - | `38 ee`    | 2     | 2/3 | 7/12 | 7T if not taken, 12T if taken     |
| JR NC,e  | If C=0: PC <- PC+e            | - | - | - | -   | - | - | `30 ee`    | 2     | 2/3 | 7/12 |                                   |
| JR Z,e   | If Z=1: PC <- PC+e            | - | - | - | -   | - | - | `28 ee`    | 2     | 2/3 | 7/12 |                                   |
| JR NZ,e  | If Z=0: PC <- PC+e            | - | - | - | -   | - | - | `20 ee`    | 2     | 2/3 | 7/12 |                                   |
| JP (HL)  | PC <- HL                      | - | - | - | -   | - | - | `E9`       | 1     | 1   | 4    |                                   |
| JP (IX)  | PC <- IX                      | - | - | - | -   | - | - | `DD E9`    | 2     | 2   | 8    |                                   |
| JP (IY)  | PC <- IY                      | - | - | - | -   | - | - | `FD E9`    | 2     | 2   | 8    |                                   |
| DJNZ e   | B <- B-1; if B!=0: PC <- PC+e | - | - | - | -   | - | - | `10 ee`    | 2     | 2/3 | 8/13 | 8T if B=0, 13T if B!=0            |

> **Condition codes (cc):** NZ=000 (Z=0), Z=001, NC=010 (C=0), C=011,
> PO=100 (P/V=0), PE=101 (P/V=1), P=110 (S=0), M=111 (S=1)

---

## Table 10 -- Call and Return

| Mnemonic   | Operation                              | S | Z | H | P/V | N | C | Hex        | Bytes | M   | T     | Notes                          |
|------------|----------------------------------------|---|---|---|-----|---|---|------------|-------|-----|-------|--------------------------------|
| CALL nn    | (SP-1) <- PCH, (SP-2) <- PCL, PC <- nn | - | - | - | -   | - | - | `CD nn nn` | 3     | 5   | 17    |                                |
| CALL cc,nn | If cc true: CALL nn                    | - | - | - | -   | - | - | `xx nn nn` | 3     | 3/5 | 10/17 | 10T if not taken, 17T if taken |
| RET        | PCL <- (SP), PCH <- (SP+1)             | - | - | - | -   | - | - | `C9`       | 1     | 3   | 10    |                                |
| RET cc     | If cc true: RET                        | - | - | - | -   | - | - | `xx`       | 1     | 1/3 | 5/11  | 5T if not taken, 11T if taken  |
| RETI       | Return from maskable interrupt         | - | - | - | -   | - | - | `ED 4D`    | 2     | 4   | 14    |                                |
| RETN       | Return from NMI, IFF1 <- IFF2          | - | - | - | -   | - | - | `ED 45`    | 2     | 4   | 14    |                                |
| RST p      | (SP-1) <- PCH, (SP-2) <- PCL, PC <- p  | - | - | - | -   | - | - | `C7-FF`    | 1     | 3   | 11    | p: 00,08,10,18,20,28,30,38     |

> **Condition codes:** Same as JP cc,nn.
> CALL cc: C4(NZ) CC(Z) D4(NC) DC(C) E4(PO) EC(PE) F4(P) FC(M).
> RET cc: C0(NZ) C8(Z) D0(NC) D8(C) E0(PO) E8(PE) F0(P) F8(M).

---

## Table 11 -- Input and Output

| Mnemonic  | Operation                  | S | Z | H | P/V | N | C | Hex     | Bytes | M   | T     | Notes                       |
|-----------|----------------------------|---|---|---|-----|---|---|---------|-------|-----|-------|-----------------------------|
| IN A,(n)  | A <- port(n)               | - | - | - | -   | - | - | `DB nn` | 2     | 3   | 11    | Addr bus: A7-A0=n, A15-A8=A |
| IN r,(C)  | r <- port(C)               | * | * | 0 | P   | 0 | - | `ED xx` | 2     | 3   | 12    | Addr bus: full BC on A0-A15 |
| INI       | (HL) <- port(C), B--, HL++ | X | * | X | X   | 1 | X | `ED A2` | 2     | 4   | 16    | Z set if B-1=0              |
| INIR      | INI repeated until B=0     | X | 1 | X | X   | 1 | X | `ED B2` | 2     | 5/4 | 21/16 | 21T if B!=0, 16T if B=0     |
| IND       | (HL) <- port(C), B--, HL-- | X | * | X | X   | 1 | X | `ED AA` | 2     | 4   | 16    |                             |
| INDR      | IND repeated until B=0     | X | 1 | X | X   | 1 | X | `ED BA` | 2     | 5/4 | 21/16 |                             |
| OUT (n),A | port(n) <- A               | - | - | - | -   | - | - | `D3 nn` | 2     | 3   | 11    | Addr bus: A7-A0=n, A15-A8=A |
| OUT (C),r | port(C) <- r               | - | - | - | -   | - | - | `ED xx` | 2     | 3   | 12    | Addr bus: full BC on A0-A15 |
| OUTI      | port(C) <- (HL), B--, HL++ | X | * | X | X   | 1 | X | `ED A3` | 2     | 4   | 16    |                             |
| OTIR      | OUTI repeated until B=0    | X | 1 | X | X   | 1 | X | `ED B3` | 2     | 5/4 | 21/16 |                             |
| OUTD      | port(C) <- (HL), B--, HL-- | X | * | X | X   | 1 | X | `ED AB` | 2     | 4   | 16    |                             |
| OTDR      | OUTD repeated until B=0    | X | 1 | X | X   | 1 | X | `ED BB` | 2     | 5/4 | 21/16 |                             |

> **Block I/O note:** The undocumented flag behavior of INI/OUTI/IND/OUTD
> involves complex interactions between the transferred byte, the B
> register, and the (HL) pointer. Fully verified by the FUSE test suite.

---

## Undocumented Instructions

These instructions are not in the official Zilog documentation but exist in the silicon and are used by some software.

| Mnemonic        | Operation                     | Hex                       | Bytes | T    | Notes                                |
|-----------------|-------------------------------|---------------------------|-------|------|--------------------------------------|
| SLS r / SLL r   | Shift left, set bit 0         | `CB 30-37`                | 2     | 8/15 | Like SLA but sets bit 0 to 1         |
| LD IXH,r        | IXH <- r                      | `DD 6x`                   | 2     | 8    | High byte of IX                      |
| LD IXL,r        | IXL <- r                      | `DD 6x`                   | 2     | 8    | Low byte of IX                       |
| LD r,IXH        | r <- IXH                      | `DD xx`                   | 2     | 8    |                                      |
| LD r,IXL        | r <- IXL                      | `DD xx`                   | 2     | 8    |                                      |
| INC IXH         | IXH <- IXH+1                  | `DD 24`                   | 2     | 8    | Flags as per 8-bit INC               |
| DEC IXH         | IXH <- IXH-1                  | `DD 25`                   | 2     | 8    |                                      |
| INC IXL         | IXL <- IXL+1                  | `DD 2C`                   | 2     | 8    |                                      |
| DEC IXL         | IXL <- IXL-1                  | `DD 2D`                   | 2     | 8    |                                      |
| ADD A,IXH       | A <- A+IXH                    | `DD 84`                   | 2     | 8    | All ALU ops work with IXH/IXL        |
| IN (C)          | Read port, set flags, discard | `ED 70`                   | 2     | 12   | Affects flags but result is lost     |
| OUT (C),0       | Write 0 to port(C)            | `ED 71`                   | 2     | 12   |                                      |
| NEG (mirrors)   | Same as NEG                   | `ED 4C/54/5C/64/6C/74/7C` | 2     | 8    | All mirror ED 44                     |
| RETI (mirrors)  | Same as RETI                  | `ED 5D/6D/7D`             | 2     | 14   | Mirror ED 4D                         |
| RETN (mirrors)  | Same as RETN                  | `ED 55/65/75`             | 2     | 14   | Mirror ED 45                         |
| IM 0 (mirrors)  | Same as IM 0                  | `ED 4E/66/6E`             | 2     | 8    | Mirror ED 46                         |
| DDCB/FDCB store | SET/RES/shift (IX+d) -> r     | `DD CB dd xx`             | 4     | 23   | Result also stored in register field |
| Undefined main  | Behave as NOP                 | various                   | 1     | 4    |                                      |
| Undefined ED    | Behave as NOP                 | `ED 00-3F/80-9F/C0-FF`    | 2     | 8    |                                      |

> **IYH/IYL:** All IXH/IXL instructions have identical IY equivalents with FD prefix instead of DD.

---

## Prefix Summary

| Prefix | Range           | Description                                            |
|--------|-----------------|--------------------------------------------------------|
| (none) | 00-FF           | Main instruction table                                 |
| CB     | CB 00-FF        | Bit operations, rotates, and shifts                    |
| ED     | ED 40-7F, A0-BB | Extended instructions (I/O, block ops, 16-bit ALU)     |
| DD     | DD xx           | IX-indexed versions of main table instructions         |
| FD     | FD xx           | IY-indexed versions of main table instructions         |
| DDCB   | DD CB dd xx     | IX-indexed bit operations (displacement before opcode) |
| FDCB   | FD CB dd xx     | IY-indexed bit operations (displacement before opcode) |
