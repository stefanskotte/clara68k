# MC68020 opcode map (decode view)

Part of the S1 specification. File tag for undefined points: `O`.

This file answers one question for the decoder designer: given the first
16-bit word of an instruction (the operation word), which MC68020
instruction is it, how many further words belong to it, and if it is not
an instruction, which exception does it raise. What each instruction
*does* is in the instruction files; the full format of the
effective-address extension words is in `addressing.md`; exception
processing is in `exceptions.md`.

Sources: PRM section 8 (the binary format summary) and appendix A (which
processor has which instruction and addressing mode), PRM table 3-19
(condition encodings), UM 6.1.5-6.1.6 and UM 7.1.3, 7.2.3, 7.5.2 (illegal,
A-line and F-line words, privileged coprocessor instructions). PRM section
8 gives no addressing-mode restrictions and few field values, so those
were taken from the individual PRM section 4 and section 6 instruction
pages (listed in the session log).

Every table row below was entered as data in a scratch program that
enumerated all 65,536 first words: with the listed constraints applied,
no first word is claimed by two rows. Section 6 gives the resulting
counts, which a decoder implementation can be checked against.

## 1. The sixteen lines

Bits 15-12 of the first word select a "line".

| line | bits 15-12 | holds on the MC68020 |
| --- | --- | --- |
| $0 | 0000 | immediate-operand arithmetic and logic (ORI, ANDI, SUBI, ADDI, EORI, CMPI), the bit instructions (BTST, BCHG, BCLR, BSET), MOVEP, MOVES, CMP2, CHK2, CAS, CAS2, CALLM, RTM |
| $1 | 0001 | MOVE, byte |
| $2 | 0010 | MOVE and MOVEA, long |
| $3 | 0011 | MOVE and MOVEA, word |
| $4 | 0100 | miscellaneous: single-operand instructions, SR/CCR moves, MOVEM, LEA, PEA, CHK, EXT, SWAP, LINK, UNLK, JMP, JSR, the returns, TRAP, system control, long multiply and divide |
| $5 | 0101 | ADDQ, SUBQ, Scc, DBcc, TRAPcc |
| $6 | 0110 | BRA, BSR, Bcc |
| $7 | 0111 | MOVEQ |
| $8 | 1000 | OR, DIVU and DIVS (word), SBCD, PACK, UNPK |
| $9 | 1001 | SUB, SUBA, SUBX |
| $A | 1010 | nothing: every word is an "A-line" unimplemented instruction |
| $B | 1011 | CMP, CMPA, CMPM, EOR |
| $C | 1100 | AND, MULU and MULS (word), ABCD, EXG |
| $D | 1101 | ADD, ADDA, ADDX |
| $E | 1110 | shifts, rotates, bit-field instructions |
| $F | 1111 | coprocessor instructions ("F-line"); other family members also put MMU, cache, MOVE16 and CPU32 instructions here |

## 2. Fields used throughout

### 2.1 The effective-address field

Unless a row says otherwise, bits 5-3 (`mmm`) are the mode and bits 2-0
(`rrr`) the register of an effective address (EA).

| token | `mmm` | `rrr` | EA extension words that follow |
| --- | --- | --- | --- |
| `Dn` | 000 | n | none |
| `An` | 001 | n | none |
| `(An)` | 010 | n | none |
| `(An)+` | 011 | n | none |
| `-(An)` | 100 | n | none |
| `d16An` | 101 | n | 1 |
| `idxAn` | 110 | n | 1 to 5 (brief format 1; full format 1 plus 0, 1 or 2 words of base displacement plus 0, 1 or 2 words of outer displacement) |
| `absW` | 111 | 000 | 1 |
| `absL` | 111 | 001 | 2 |
| `d16PC` | 111 | 010 | 1 |
| `idxPC` | 111 | 011 | 1 to 5, as `idxAn` |
| `imm` | 111 | 100 | 1 for byte and word operands (a byte sits in the low half of the word), 2 for long |
| (none) | 111 | 101, 110, 111 | these three combinations are not addressing modes; no instruction accepts them |

Named sets of modes used in the "allowed EA" column:

| name | tokens |
| --- | --- |
| all | `Dn An (An) (An)+ -(An) d16An idxAn absW absL d16PC idxPC imm` |
| data | all except `An` |
| memory | all except `Dn An` |
| control | `(An) d16An idxAn absW absL d16PC idxPC` |
| alterable | `Dn An (An) (An)+ -(An) d16An idxAn absW absL` |
| data alterable | `Dn (An) (An)+ -(An) d16An idxAn absW absL` |
| memory alterable | `(An) (An)+ -(An) d16An idxAn absW absL` |
| control alterable | `(An) d16An idxAn absW absL` |

An EA field holding a mode outside the row's allowed set does **not**
select that row. Unless another row claims the word, it is an illegal
instruction (section 3 states the leftovers line by line).

### 2.2 Size fields

| field | where | values |
| --- | --- | --- |
| standard `ss` | bits 7-6 of most instructions | 00 byte, 01 word, 10 long; 11 never means a size, it always selects a different instruction or nothing |
| MOVE/MOVEA `ss` | bits 13-12 | 01 byte, 11 word, 10 long (00 is line $0) |
| CMP2/CHK2 `ss` | bits 10-9 | 00 byte, 01 word, 10 long (11 is CALLM/RTM) |
| CAS/CAS2 `ss` | bits 10-9 | 01 byte, 10 word, 11 long (00 is BSET #n); CAS2 has no byte form |
| CHK `s` | bit 7 (with bit 6 = 0) | 1 word, 0 long. The manual states it as the two-bit field bits 8-7: 11 word, 10 long |
| one-bit `s` | bit 6 of MOVEM, MOVEP; bit 8 of ADDA, SUBA, CMPA | 0 word, 1 long |
| EXT | bits 8-6 | 010 byte to word, 011 word to long, 111 byte to long (EXTB) |

### 2.3 Condition field `cccc`

Used in bits 11-8 by Bcc, DBcc, Scc and TRAPcc.

| cccc | name | cccc | name | cccc | name | cccc | name |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 0000 | T (true) | 0100 | CC (HS) | 1000 | VC | 1100 | GE |
| 0001 | F (false) | 0101 | CS (LO) | 1001 | VS | 1101 | LT |
| 0010 | HI | 0110 | NE | 1010 | PL | 1110 | GT |
| 0011 | LS | 0111 | EQ | 1011 | MI | 1111 | LE |

In line $6 the codes 0000 and 0001 are not conditions: they are BRA and
BSR. The tests themselves are specified with the condition codes in
`model.md`. `[ERRATUM?]` The PRM's condition lists (table 3-19 and the
Bcc, DBcc, Scc and TRAPcc pages) give the alternative names of CC and CS
as "CC(HI)" and "CS(LO)". Carry-clear is "higher or same", so "HI" there
is a misprint for "HS": HI is a different condition (0010).

## 3. Decode tables

How to read a table:

- One row per instruction form. The first-word pattern is in the `ENC:`
  notation of the specification (bit 15 first, groups of four, a letter
  per variable field). `mmm`/`rrr` are the EA field; other letters are
  explained in the notes column or are obvious register numbers (`ddd` a
  data register, `aaa` an address register, `xxx`/`yyy` the two registers
  of a two-register form).
- Rows are ordered with the more specific patterns first: a fixed word
  before the pattern family it is carved out of, a register-only form
  before the EA form whose "missing" mode it occupies. A decoder may
  therefore take the first row that matches. The constraints and allowed
  EA columns are nevertheless complete, so the rows are also mutually
  exclusive as written.
- "extension words" counts only the words that belong to the instruction
  itself; EA extension words (section 2.1) come in addition. Where both
  exist, the instruction's own extension words come first, immediately
  after the first word, and the EA extension words follow. For MOVE the
  source EA's extension words precede the destination's. `[GK]` (This
  ordering was not re-read in the manual for this file; `addressing.md`
  is the authority.)
- "priv." marks instructions that take the privilege violation exception
  (vector 8) when executed with the S bit clear.

### 3.0 Line $0: bit, MOVEP, immediate

| instruction | first word | constraints | allowed EA | extension words | priv. | notes |
| --- | --- | --- | --- | --- | --- | --- |
| ORI to CCR | ENC: `0000 0000 0011 1100` | - | - | 1 word, data in low byte | - | - |
| ORI to SR | ENC: `0000 0000 0111 1100` | - | - | 1 word | yes | - |
| ANDI to CCR | ENC: `0000 0010 0011 1100` | - | - | 1 word, data in low byte | - | - |
| ANDI to SR | ENC: `0000 0010 0111 1100` | - | - | 1 word | yes | - |
| EORI to CCR | ENC: `0000 1010 0011 1100` | - | - | 1 word, data in low byte | - | - |
| EORI to SR | ENC: `0000 1010 0111 1100` | - | - | 1 word | yes | - |
| RTM | ENC: `0000 0110 1100 arrr` | - | - | - | - | 68020 only (out of scope, see 4.3) |
| CALLM | ENC: `0000 0110 11mm mrrr` | - | control | 1 word (argument count) | - | 68020 only (out of scope, see 4.3) |
| CMP2 / CHK2 | ENC: `0000 0ss0 11mm mrrr` | ss != 11 | control | 1 word; its bit 11 selects CMP2 (0) or CHK2 (1) | - | - |
| CAS2 | ENC: `0000 1ss0 1111 1100` | ss = 10 or 11 | - | 2 words | - | - |
| CAS | ENC: `0000 1ss0 11mm mrrr` | ss != 00 | memory alterable | 1 word | - | - |
| ORI | ENC: `0000 0000 ssmm mrrr` | ss != 11 | data alterable | 1 word (byte, word) or 2 words (long) of immediate data | - | - |
| ANDI | ENC: `0000 0010 ssmm mrrr` | ss != 11 | data alterable | 1 word (byte, word) or 2 words (long) of immediate data | - | - |
| SUBI | ENC: `0000 0100 ssmm mrrr` | ss != 11 | data alterable | 1 word (byte, word) or 2 words (long) of immediate data | - | - |
| ADDI | ENC: `0000 0110 ssmm mrrr` | ss != 11 | data alterable | 1 word (byte, word) or 2 words (long) of immediate data | - | - |
| EORI | ENC: `0000 1010 ssmm mrrr` | ss != 11 | data alterable | 1 word (byte, word) or 2 words (long) of immediate data | - | - |
| CMPI | ENC: `0000 1100 ssmm mrrr` | ss != 11 | data alterable + d16PC idxPC | 1 word (byte, word) or 2 words (long) of immediate data | - | - |
| BTST #n | ENC: `0000 1000 00mm mrrr` | - | data alterable + d16PC idxPC | 1 word (bit number) | - | - |
| BCHG #n | ENC: `0000 1000 01mm mrrr` | - | data alterable | 1 word (bit number) | - | - |
| BCLR #n | ENC: `0000 1000 10mm mrrr` | - | data alterable | 1 word (bit number) | - | - |
| BSET #n | ENC: `0000 1000 11mm mrrr` | - | data alterable | 1 word (bit number) | - | - |
| MOVES | ENC: `0000 1110 ssmm mrrr` | ss != 11 | memory alterable | 1 word | yes | - |
| MOVEP | ENC: `0000 ddd1 ts00 1aaa` | - | - | 1 word (d16) | - | t: 0 memory to register, 1 register to memory; s: 0 word, 1 long |
| BTST Dn | ENC: `0000 ddd1 00mm mrrr` | - | data | - | - | - |
| BCHG Dn | ENC: `0000 ddd1 01mm mrrr` | - | data alterable | - | - | - |
| BCLR Dn | ENC: `0000 ddd1 10mm mrrr` | - | data alterable | - | - | - |
| BSET Dn | ENC: `0000 ddd1 11mm mrrr` | - | data alterable | - | - | - |

Notes for line $0:

- Bit 8 splits the line. With bit 8 = 1 the word is a register-numbered
  bit instruction (bits 7-6: 00 BTST, 01 BCHG, 10 BCLR, 11 BSET) unless
  the EA mode is 001, in which case it is MOVEP. With bit 8 = 0, bits 11-9
  select the group: 000 ORI, 001 ANDI, 010 SUBI, 011 ADDI, 100 bit
  instruction with the bit number in an extension word, 101 EORI, 110
  CMPI, 111 MOVES; and within each group size value 11 selects something
  else (CMP2/CHK2 for groups 000-010, CALLM/RTM for 011, BSET #n for 100,
  CAS/CAS2 for 101-111).
- CMP2 and CHK2 share every first word; the extension word tells them
  apart. The same holds for nothing else in this line.
- CAS2 occupies the two words $0CFC and $0EFC, which are the "immediate"
  EA of CAS word and CAS long. $0AFC (the same for CAS byte) is illegal.
- The CCR/SR forms occupy the "immediate" EA of the byte and word sizes of
  ORI, ANDI and EORI. The long-size equivalents ($00BC, $02BC, $0ABC) are
  illegal, as is every immediate-EA form of SUBI, ADDI and CMPI.
- For a bit instruction, a `Dn` destination means a 32-bit operand and any
  memory destination an 8-bit operand; the first word does not otherwise
  encode a size.
- `[ERRATUM?]` PRM section 8 prints the ANDI first word with bits 11-8 =
  0000, which is ORI. The ANDI page in section 4 and the ANDI to CCR/SR
  entries have 0010, which is used here.
- `[ERRATUM?]` The PRM table for the immediate form of BTST omits `imm`
  and includes the PC-relative modes; the register form includes all
  three. This file follows the tables (a constant tested against a
  constant bit number is pointless but is what the register-form table
  allows).

What remains in line $0 (all illegal instruction, vector 4):

- any EA field of 111/101, 111/110 or 111/111;
- ORI, ANDI, EORI: EA `An`, `d16PC`, `idxPC`; `imm` with size long;
- SUBI, ADDI: EA `An`, `d16PC`, `idxPC`, `imm`;
- CMPI: EA `An`, `imm`;
- BTST #n: EA `An`, `imm`; BCHG/BCLR/BSET #n: EA `An`, `d16PC`, `idxPC`,
  `imm`;
- BCHG/BCLR/BSET Dn: EA `d16PC`, `idxPC`, `imm` (mode 001 is MOVEP, so
  there is no `An` leftover with bit 8 = 1);
- MOVES: EA `Dn`, `An`, `d16PC`, `idxPC`, `imm`;
- CMP2/CHK2 and CALLM: EA `Dn` (except that with size 11, modes 000 and
  001 are RTM), `An`, `(An)+`, `-(An)`, `imm`;
- CAS: EA `Dn`, `An`, `d16PC`, `idxPC`, and `imm` for the byte size.

### 3.1 Lines $1, $2, $3: MOVE and MOVEA

| instruction | first word | constraints | allowed EA | extension words | priv. | notes |
| --- | --- | --- | --- | --- | --- | --- |
| MOVEA | ENC: `00ss ddd0 01mm mrrr` | ss = 11 (word) or 10 (long) | source `mmm`/`rrr`: all | - | - | `ddd` = destination address register |
| MOVE | ENC: `00ss ddde eemm mrrr` | ss = 01 (byte), 11 (word), 10 (long); `eee` != 001 | source `mmm`/`rrr`: all, but `An` only for word and long. Destination: data alterable | - | - | destination EA is written with the register first: `ddd` (bits 11-9) is its register field and `eee` (bits 8-6) its mode field |

The destination EA uses the same mode/register codes as section 2.1, with
its two halves swapped in position. Destination mode 111 therefore exists
only with `ddd` = 000 (`absW`) and 001 (`absL`).

What remains in lines $1-$3 (illegal instruction):

- source EA field 111/101, 111/110, 111/111;
- destination mode 111 with destination register 010 to 111 (PC-relative
  and immediate destinations, and the three non-modes);
- in line $1 only: destination mode 001 (there is no byte MOVEA), and
  source `An`.

### 3.2 Line $4: miscellaneous

| instruction | first word | constraints | allowed EA | extension words | priv. | notes |
| --- | --- | --- | --- | --- | --- | --- |
| MOVE from SR | ENC: `0100 0000 11mm mrrr` | - | data alterable | - | yes | - |
| MOVE from CCR | ENC: `0100 0010 11mm mrrr` | - | data alterable | - | - | - |
| MOVE to CCR | ENC: `0100 0100 11mm mrrr` | - | data | - | - | - |
| MOVE to SR | ENC: `0100 0110 11mm mrrr` | - | data | - | yes | - |
| NEGX | ENC: `0100 0000 ssmm mrrr` | ss != 11 | data alterable | - | - | - |
| CLR | ENC: `0100 0010 ssmm mrrr` | ss != 11 | data alterable | - | - | - |
| NEG | ENC: `0100 0100 ssmm mrrr` | ss != 11 | data alterable | - | - | - |
| NOT | ENC: `0100 0110 ssmm mrrr` | ss != 11 | data alterable | - | - | - |
| LINK (long) | ENC: `0100 1000 0000 1aaa` | - | - | 2 words (32-bit displacement) | - | - |
| NBCD | ENC: `0100 1000 00mm mrrr` | - | data alterable | - | - | - |
| SWAP | ENC: `0100 1000 0100 0ddd` | - | - | - | - | - |
| BKPT | ENC: `0100 1000 0100 1vvv` | - | - | - | - | - |
| PEA | ENC: `0100 1000 01mm mrrr` | - | control | - | - | - |
| EXT (byte to word) | ENC: `0100 1000 1000 0ddd` | - | - | - | - | - |
| EXT (word to long) | ENC: `0100 1000 1100 0ddd` | - | - | - | - | - |
| EXTB (byte to long) | ENC: `0100 1001 1100 0ddd` | - | - | - | - | - |
| MOVEM registers to memory | ENC: `0100 1000 1smm mrrr` | - | control alterable + -(An) | 1 word (register mask) | - | s: 0 word, 1 long |
| ILLEGAL | ENC: `0100 1010 1111 1100` | - | - | - | - | defined to take vector 4 |
| TAS | ENC: `0100 1010 11mm mrrr` | - | data alterable | - | - | - |
| TST | ENC: `0100 1010 ssmm mrrr` | ss != 11; An only when ss = 01 or 10 | all | - | - | - |
| MULU / MULS (long) | ENC: `0100 1100 00mm mrrr` | - | data | 1 word; its bit 11 selects MULU (0) or MULS (1) | - | - |
| DIVU(L) / DIVS(L) (long) | ENC: `0100 1100 01mm mrrr` | - | data | 1 word; its bit 11 selects unsigned (0) or signed (1) | - | - |
| MOVEM memory to registers | ENC: `0100 1100 1smm mrrr` | - | control + (An)+ | 1 word (register mask) | - | s: 0 word, 1 long |
| TRAP | ENC: `0100 1110 0100 vvvv` | - | - | - | - | - |
| LINK (word) | ENC: `0100 1110 0101 0aaa` | - | - | 1 word (16-bit displacement) | - | - |
| UNLK | ENC: `0100 1110 0101 1aaa` | - | - | - | - | - |
| MOVE USP | ENC: `0100 1110 0110 daaa` | - | - | - | yes | d: 0 An to USP, 1 USP to An |
| RESET | ENC: `0100 1110 0111 0000` | - | - | - | yes | - |
| NOP | ENC: `0100 1110 0111 0001` | - | - | - | - | - |
| STOP | ENC: `0100 1110 0111 0010` | - | - | 1 word (new SR) | yes | - |
| RTE | ENC: `0100 1110 0111 0011` | - | - | - | yes | - |
| RTD | ENC: `0100 1110 0111 0100` | - | - | 1 word (16-bit displacement) | - | - |
| RTS | ENC: `0100 1110 0111 0101` | - | - | - | - | - |
| TRAPV | ENC: `0100 1110 0111 0110` | - | - | - | - | - |
| RTR | ENC: `0100 1110 0111 0111` | - | - | - | - | - |
| MOVEC | ENC: `0100 1110 0111 101d` | - | - | 1 word | yes | d: 0 control register to Rn, 1 Rn to control register |
| JSR | ENC: `0100 1110 10mm mrrr` | - | control | - | - | - |
| JMP | ENC: `0100 1110 11mm mrrr` | - | control | - | - | - |
| CHK | ENC: `0100 ddd1 s0mm mrrr` | - | data | - | - | s: 1 word, 0 long |
| LEA | ENC: `0100 aaa1 11mm mrrr` | - | control | - | - | - |

Notes for line $4:

- Bit 8 = 1 is CHK or LEA only (bits 7-6: 11 LEA, 10 CHK word, 00 CHK
  long, 01 nothing), except the eight EXTB words, which sit in LEA's
  unused mode 000 with register field 100.
- Bit 8 = 0: bits 11-9 select the group. 000 NEGX / MOVE from SR, 001 CLR
  / MOVE from CCR, 010 NEG / MOVE to CCR, 011 NOT / MOVE to SR (the second
  of each pair at size 11); 100 NBCD, PEA, MOVEM to memory and the
  register-only forms in their unused modes (LINK long in NBCD mode 001,
  SWAP in PEA mode 000, BKPT in PEA mode 001, EXT in MOVEM mode 000); 101
  TST / TAS / ILLEGAL; 110 long multiply, long divide, MOVEM to registers;
  111 the $4E00-$4EFF block.
- $4E00-$4EFF by bits 7-6: 00 nothing; 01 the fixed and register-only
  instructions ($4E40-$4E7F); 10 JSR; 11 JMP.
- The long multiply and the long divide each pair an unsigned and a signed
  instruction on one first word; bit 11 of the extension word selects.
  DIVUL/DIVSL (the forms that return a 32-bit remainder of a 32-bit
  dividend) are not separate opcodes either: they are the same first word
  and are told apart from the 64-bit-dividend form by the extension word
  (section 5).
- MOVE from SR is privileged on the MC68020. MOVE from CCR is not.
- `[ERRATUM?]` PRM section 8 prints the long DIVU/DIVUL first word with
  bits 7-6 = 00, the same as MULU. The DIVU page in section 4 and the
  DIVS entry in section 8 have 01, which is used here.
- `[ERRATUM?]` The text on the word-form MULS and both DIVS pages says
  "data alterable" for the source, but the tables beside the text (and the
  MULU, DIVU pages) allow every data mode including immediate and
  PC-relative. The tables are followed.
- TST: the PRM table allows, for the MC68020, `An` (word and long only),
  the PC-relative modes and `imm` in addition to the data alterable modes,
  that is every mode. Byte TST of an address register is illegal.

What remains in line $4 (illegal instruction):

- any EA field of 111/101, 111/110 or 111/111;
- bits 8-6 = 101 with any other bits (the words `0100 xxx1 01xx xxxx`);
- CHK: EA `An`. LEA: EA `Dn` (except the EXTB words), `An`, `(An)+`,
  `-(An)`, `imm`;
- NEGX, CLR, NEG, NOT, MOVE from SR, MOVE from CCR, NBCD, TAS: EA `An`
  (NBCD's is LINK long), `d16PC`, `idxPC`, `imm`. Exception: TAS's `imm`
  word is $4AFC, the ILLEGAL instruction, which is illegal by definition;
- MOVE to CCR, MOVE to SR: EA `An`;
- PEA, JSR, JMP: `(An)+`, `-(An)`, `imm`, and for JSR and JMP also `Dn`
  and `An` (PEA's are SWAP and BKPT);
- MOVEM to memory: `An`, `(An)+`, `d16PC`, `idxPC`, `imm`. MOVEM to
  registers: `Dn`, `An`, `-(An)`, `imm`. (No EXT-like instruction sits in
  the `Dn` slot of MOVEM to registers on the MC68020.)
- TST byte: EA `An`. $4AFA and $4AFB (TAS with a PC-relative EA);
- long multiply and divide: EA `An`;
- $4E00-$4E3F; $4E78, $4E79, $4E7C-$4E7F.

### 3.3 Line $5: ADDQ, SUBQ, Scc, DBcc, TRAPcc

| instruction | first word | constraints | allowed EA | extension words | priv. | notes |
| --- | --- | --- | --- | --- | --- | --- |
| DBcc | ENC: `0101 cccc 1100 1ddd` | - | - | 1 word (16-bit displacement) | - | - |
| TRAPcc | ENC: `0101 cccc 1111 1ooo` | ooo = 010, 011 or 100 | - | ooo = 010: 1 word; 011: 2 words; 100: none | - | - |
| Scc | ENC: `0101 cccc 11mm mrrr` | - | data alterable | - | - | - |
| ADDQ | ENC: `0101 qqq0 ssmm mrrr` | ss != 11; An only when ss = 01 or 10 | alterable | - | - | - |
| SUBQ | ENC: `0101 qqq1 ssmm mrrr` | ss != 11; An only when ss = 01 or 10 | alterable | - | - | - |

Notes: size 11 turns ADDQ/SUBQ into the condition family, and bits 11-8
become the condition. Within it, mode 001 is DBcc, mode 111 with register
010, 011 or 100 is TRAPcc, everything else is Scc. In ADDQ/SUBQ, `qqq` is
the immediate value 1-7, with 000 meaning 8.

What remains (illegal instruction): ADDQ/SUBQ with EA `d16PC`, `idxPC`,
`imm` or a non-mode, or with EA `An` at byte size; size-11 words with EA
field 111/101, 111/110, 111/111.

### 3.4 Line $6: branches

| instruction | first word | constraints | allowed EA | extension words | priv. | notes |
| --- | --- | --- | --- | --- | --- | --- |
| BRA | ENC: `0110 0000 dddd dddd` | - | - | 8-bit field = $00: 1 word; = $FF: 2 words; otherwise none | - | - |
| BSR | ENC: `0110 0001 dddd dddd` | - | - | 8-bit field = $00: 1 word; = $FF: 2 words; otherwise none | - | - |
| Bcc | ENC: `0110 cccc dddd dddd` | cccc != 0000, 0001 | - | 8-bit field = $00: 1 word; = $FF: 2 words; otherwise none | - | - |

Every one of the 4,096 words is legal. The low byte is the displacement,
except that $00 means a 16-bit displacement follows and, on the MC68020,
$FF means a 32-bit displacement follows. (An odd displacement is not a
decode matter: it leads to an address error when the target is used, see
`exceptions.md`.)

### 3.5 Line $7: MOVEQ

| instruction | first word | constraints | allowed EA | extension words | priv. | notes |
| --- | --- | --- | --- | --- | --- | --- |
| MOVEQ | ENC: `0111 ddd0 qqqq qqqq` | - | - | - | - | - |

What remains: every word with bit 8 = 1 (2,048 words) is an illegal
instruction.

### 3.6 Line $8: OR, divide, SBCD, PACK, UNPK

| instruction | first word | constraints | allowed EA | extension words | priv. | notes |
| --- | --- | --- | --- | --- | --- | --- |
| DIVU (word) | ENC: `1000 ddd0 11mm mrrr` | - | data | - | - | - |
| DIVS (word) | ENC: `1000 ddd1 11mm mrrr` | - | data | - | - | - |
| SBCD | ENC: `1000 xxx1 0000 tyyy` | - | - | - | - | t: 0 Dy,Dx; 1 -(Ay),-(Ax) |
| PACK | ENC: `1000 xxx1 0100 tyyy` | - | - | 1 word (adjustment) | - | t: 0 Dy,Dx; 1 -(Ay),-(Ax) |
| UNPK | ENC: `1000 xxx1 1000 tyyy` | - | - | 1 word (adjustment) | - | t: 0 Dy,Dx; 1 -(Ay),-(Ax) |
| OR <ea>,Dn | ENC: `1000 ddd0 ssmm mrrr` | ss != 11 | data | - | - | - |
| OR Dn,<ea> | ENC: `1000 ddd1 ssmm mrrr` | ss != 11 | memory alterable | - | - | - |

Notes: bits 8-6 are an "opmode": 000, 001, 010 OR to a register (byte,
word, long); 011 DIVU; 100, 101, 110 OR to memory, or with EA mode 000 or
001 respectively SBCD, PACK, UNPK; 111 DIVS. In SBCD, PACK and UNPK `yyy`
(bits 2-0) is the source and `xxx` (bits 11-9) the destination register.
`[ERRATUM?]` The PRM labels these two fields inconsistently between
instructions (Rx/Ry on the ABCD and ADDX pages, Dy/Ay and Dx/Ax on the
SBCD, SUBX, PACK and UNPK pages, with x and y exchanged); in every case
the field descriptions make bits 11-9 the destination and bits 2-0 the
source.

What remains (illegal instruction): OR to register, DIVU, DIVS with EA
`An`; OR to memory with EA `d16PC`, `idxPC`, `imm`; non-modes.

### 3.7 Line $9: SUB, SUBA, SUBX

| instruction | first word | constraints | allowed EA | extension words | priv. | notes |
| --- | --- | --- | --- | --- | --- | --- |
| SUBX | ENC: `1001 xxx1 ss00 tyyy` | ss != 11 | - | - | - | t: 0 Dy,Dx; 1 -(Ay),-(Ax) |
| SUBA | ENC: `1001 aaas 11mm mrrr` | - | all | - | - | s (bit 8): 0 word, 1 long |
| SUB <ea>,Dn | ENC: `1001 ddd0 ssmm mrrr` | ss != 11; An only when ss = 01 or 10 | all | - | - | - |
| SUB Dn,<ea> | ENC: `1001 ddd1 ssmm mrrr` | ss != 11 | memory alterable | - | - | - |

Notes: opmode (bits 8-6) 000-010 SUB to a register; 011 SUBA word; 100-110
SUB to memory, or SUBX with EA mode 000 (registers) or 001 (predecrement);
111 SUBA long.

What remains (illegal instruction): SUB to register at byte size with EA
`An`; SUB to memory with EA `d16PC`, `idxPC`, `imm`; non-modes.

### 3.8 Line $A

No instruction. Every word is an unimplemented instruction with an A-line
opcode and takes vector 10, in both privilege states. The saved PC is the
address of the A-line word.

### 3.9 Line $B: CMP, CMPA, CMPM, EOR

| instruction | first word | constraints | allowed EA | extension words | priv. | notes |
| --- | --- | --- | --- | --- | --- | --- |
| CMPM | ENC: `1011 xxx1 ss00 1yyy` | ss != 11 | - | - | - | (Ay)+,(Ax)+ |
| CMPA | ENC: `1011 aaas 11mm mrrr` | - | all | - | - | s (bit 8): 0 word, 1 long |
| CMP | ENC: `1011 ddd0 ssmm mrrr` | ss != 11; An only when ss = 01 or 10 | all | - | - | - |
| EOR | ENC: `1011 ddd1 ssmm mrrr` | ss != 11 | data alterable | - | - | - |

Notes: opmode 000-010 CMP; 011 CMPA word; 100-110 EOR, or CMPM with EA
mode 001; 111 CMPA long. EOR to a data register is legal (unlike OR, AND,
ADD and SUB, whose register-source forms exclude a `Dn` destination).

What remains (illegal instruction): CMP at byte size with EA `An`; EOR
with EA `d16PC`, `idxPC`, `imm`; non-modes.

### 3.10 Line $C: AND, multiply, ABCD, EXG

| instruction | first word | constraints | allowed EA | extension words | priv. | notes |
| --- | --- | --- | --- | --- | --- | --- |
| MULU (word) | ENC: `1100 ddd0 11mm mrrr` | - | data | - | - | - |
| MULS (word) | ENC: `1100 ddd1 11mm mrrr` | - | data | - | - | - |
| ABCD | ENC: `1100 xxx1 0000 tyyy` | - | - | - | - | t: 0 Dy,Dx; 1 -(Ay),-(Ax) |
| EXG Dx,Dy | ENC: `1100 xxx1 0100 0yyy` | - | - | - | - | - |
| EXG Ax,Ay | ENC: `1100 xxx1 0100 1yyy` | - | - | - | - | - |
| EXG Dx,Ay | ENC: `1100 xxx1 1000 1yyy` | - | - | - | - | - |
| AND <ea>,Dn | ENC: `1100 ddd0 ssmm mrrr` | ss != 11 | data | - | - | - |
| AND Dn,<ea> | ENC: `1100 ddd1 ssmm mrrr` | ss != 11 | memory alterable | - | - | - |

Notes: opmode 000-010 AND to a register; 011 MULU word; 100-110 AND to
memory, except that EA modes 000 and 001 are taken by ABCD (opmode 100,
both modes), EXG of two data registers (101, mode 000), EXG of two address
registers (101, mode 001) and EXG of a data and an address register (110,
mode 001); 111 MULS word. In EXG Dx,Ay bits 11-9 are the data register and
bits 2-0 the address register.

What remains (illegal instruction): AND to register, MULU, MULS with EA
`An`; AND to memory with EA `d16PC`, `idxPC`, `imm`; the eight-by-eight
words `1100 xxx1 1000 0yyy` (opmode 110 with mode 000); non-modes.

### 3.11 Line $D: ADD, ADDA, ADDX

| instruction | first word | constraints | allowed EA | extension words | priv. | notes |
| --- | --- | --- | --- | --- | --- | --- |
| ADDX | ENC: `1101 xxx1 ss00 tyyy` | ss != 11 | - | - | - | t: 0 Dy,Dx; 1 -(Ay),-(Ax) |
| ADDA | ENC: `1101 aaas 11mm mrrr` | - | all | - | - | s (bit 8): 0 word, 1 long |
| ADD <ea>,Dn | ENC: `1101 ddd0 ssmm mrrr` | ss != 11; An only when ss = 01 or 10 | all | - | - | - |
| ADD Dn,<ea> | ENC: `1101 ddd1 ssmm mrrr` | ss != 11 | memory alterable | - | - | - |

Same structure as line $9.

What remains (illegal instruction): ADD to register at byte size with EA
`An`; ADD to memory with EA `d16PC`, `idxPC`, `imm`; non-modes.

### 3.12 Line $E: shifts, rotates, bit fields

| instruction | first word | constraints | allowed EA | extension words | priv. | notes |
| --- | --- | --- | --- | --- | --- | --- |
| ASL/ASR memory | ENC: `1110 000d 11mm mrrr` | - | memory alterable | - | - | d: 0 right, 1 left; shifts by one, word only |
| LSL/LSR memory | ENC: `1110 001d 11mm mrrr` | - | memory alterable | - | - | d: 0 right, 1 left; shifts by one, word only |
| ROXL/ROXR memory | ENC: `1110 010d 11mm mrrr` | - | memory alterable | - | - | d: 0 right, 1 left; shifts by one, word only |
| ROL/ROR memory | ENC: `1110 011d 11mm mrrr` | - | memory alterable | - | - | d: 0 right, 1 left; shifts by one, word only |
| BFTST | ENC: `1110 1000 11mm mrrr` | - | Dn + control | 1 word | - | - |
| BFEXTU | ENC: `1110 1001 11mm mrrr` | - | Dn + control | 1 word | - | - |
| BFCHG | ENC: `1110 1010 11mm mrrr` | - | Dn + control alterable | 1 word | - | - |
| BFEXTS | ENC: `1110 1011 11mm mrrr` | - | Dn + control | 1 word | - | - |
| BFCLR | ENC: `1110 1100 11mm mrrr` | - | Dn + control alterable | 1 word | - | - |
| BFFFO | ENC: `1110 1101 11mm mrrr` | - | Dn + control | 1 word | - | - |
| BFSET | ENC: `1110 1110 11mm mrrr` | - | Dn + control alterable | 1 word | - | - |
| BFINS | ENC: `1110 1111 11mm mrrr` | - | Dn + control alterable | 1 word | - | - |
| ASL/ASR register | ENC: `1110 cccd ssi0 0rrr` | ss != 11 | - | - | - | d: 0 right, 1 left; i: 0 count ccc (000 = 8), 1 count in Dccc |
| LSL/LSR register | ENC: `1110 cccd ssi0 1rrr` | ss != 11 | - | - | - | d: 0 right, 1 left; i: 0 count ccc (000 = 8), 1 count in Dccc |
| ROXL/ROXR register | ENC: `1110 cccd ssi1 0rrr` | ss != 11 | - | - | - | d: 0 right, 1 left; i: 0 count ccc (000 = 8), 1 count in Dccc |
| ROL/ROR register | ENC: `1110 cccd ssi1 1rrr` | ss != 11 | - | - | - | d: 0 right, 1 left; i: 0 count ccc (000 = 8), 1 count in Dccc |

Notes: size 11 (bits 7-6) selects the memory and bit-field forms, and
then bit 11 separates the memory shifts (0; bits 10-9 give the kind, bit
8 the direction) from the bit fields (1; bits 10-8 give the instruction).
Otherwise the word is a register shift: bits 4-3 give the kind (00
arithmetic, 01 logical, 10 rotate through X, 11 rotate), bit 8 the
direction, bit 5 whether bits 11-9 are a count or a data register holding
the count.

What remains (illegal instruction): memory shifts with EA `Dn`, `An`,
`d16PC`, `idxPC`, `imm`; bit fields with EA `An`, `(An)+`, `-(An)`, `imm`,
and for BFCHG, BFCLR, BFSET, BFINS also `d16PC`, `idxPC`; non-modes.

### 3.13 Line $F

Every word of line $F is, in this core, an unimplemented instruction with
an F-line opcode: vector 11, saved PC = address of the F-line word, no
extension words consumed. The one qualification is the privileged
coprocessor save/restore pair in user state, described below.

What the manual says the MC68020 does with an F-line word, with bits 11-9
called CpID (coprocessor number) and bits 8-6 the type:

| type (bits 8-6) | bits 5-0 | coprocessor instruction | MC68020 action |
| --- | --- | --- | --- |
| 000 | any | cpGEN (one command word follows, then anything the coprocessor asks for) | starts a dialogue with coprocessor CpID |
| 001 | EA mode 001 | cpDBcc (condition word, then 16-bit displacement) | starts a dialogue |
| 001 | 111/010, 111/011, 111/100 | cpTRAPcc (condition word, then 1, 2 or 0 operand words) | starts a dialogue |
| 001 | data alterable EA | cpScc (condition word) | starts a dialogue |
| 001 | anything else | none | F-line exception, no coprocessor access |
| 010 | condition in bits 5-0 | cpBcc with a 16-bit displacement | starts a dialogue |
| 011 | condition in bits 5-0 | cpBcc with a 32-bit displacement | starts a dialogue |
| 100 | control alterable EA or `-(An)` | cpSAVE (privileged) | user state: privilege violation (vector 8) with no coprocessor access. Supervisor state: starts a dialogue |
| 101 | control EA or `(An)+` | cpRESTORE (privileged) | as cpSAVE |
| 100, 101 | any other EA | none | F-line exception, no coprocessor access |
| 110, 111 | any | none | F-line exception, no coprocessor access |

"Starts a dialogue" means a bus access to the coprocessor's interface
registers in CPU space. The manual states that when that first access
ends in a bus error the processor concludes that no coprocessor is
present and takes the F-line exception (vector 11, four-word frame, saved
PC = the F-line word). This core has no coprocessor interface, which is
the same situation for every CpID: all dialogue cases become the F-line
exception directly, without any bus access.

Consequences and open points:

- With no coprocessor, the only F-line words that do not end in vector 11
  are cpSAVE and cpRESTORE (bits 8-6 = 100 or 101, a valid EA, CpID not
  000) executed in user state: the manual has the privilege check come
  first, giving vector 8. Both exceptions use the same frame and the same
  saved PC, so only the vector differs. `[UNDEF]` (U-O-1) whether this
  core reproduces that or sends every F-line word to vector 11.
- `[ERRATUM?]` (U-O-2) CpID = 000. UM 7.1.3 says the MC68020 never treats
  a word with CpID 000 as a coprocessor instruction and never runs a
  coprocessor bus cycle for it, and that CpID 000 with a non-zero type
  field is an unimplemented instruction; it does not say what CpID 000
  with type 000 ($F000-$F03F) does. UM 6.1.5 has a different sentence,
  about "PMMU instructions": words with bits 11-9 = 000 and undefined
  following words are F-line unimplemented instructions in supervisor
  state but give a *privilege violation* in user state. That sentence
  reads as carried over from a processor with an on-chip MMU. The PRM
  cp-instruction pages say "CpID 000 gives an F-line exception" only for
  the MC68030. Believed reading for this core: every CpID-000 word takes
  vector 11 in both states.
- `[ERRATUM?]` The PRM's cpRESTORE table shows `imm` (111/100) as an
  allowed mode although the text says "postincrement or control modes".
  The text is followed in the table above. It makes no difference to a
  core without a coprocessor interface unless U-O-1 is implemented, where
  it decides between vector 8 and vector 11 for $F17C-type words in user
  state.

## 4. Encodings of other family members

"Applicability" below is PRM table A-1.

### 4.1 Instructions the MC68020 has that older members lack

For orientation only (they are all in the tables above): the bit-field
instructions, CAS, CAS2, CHK2, CMP2, CALLM, RTM, the cp instructions,
DIVSL, DIVUL and the long forms of MULS, MULU, DIVS, DIVU, EXTB, PACK,
UNPK, TRAPcc, long LINK, long CHK, 32-bit branch displacements; and from
the MC68010: BKPT, MOVE from CCR, MOVEC, MOVES, RTD. TST and CMPI gained
addressing modes (section 3).

### 4.2 Encodings belonging to other members

| instruction (owner) | where it sits | what an MC68020 does with the word |
| --- | --- | --- |
| BGND (CPU32) | $4AFA | illegal instruction, vector 4 (it is TAS with a PC-relative EA, which TAS does not allow) |
| LPSTOP (CPU32) | $F800 then $01C0 then data | F-line: CpID 100, type 000. Vector 11 |
| TBLU, TBLUN, TBLS, TBLSN (CPU32) | `1111 1000 00mm mrrr` plus one word | F-line: CpID 100, type 000. Vector 11 |
| MOVE16 (MC68040) | `1111 0110 000x xrrr` and `1111 0110 0010 0rrr` | F-line: CpID 011, type 000. Vector 11 |
| CINV, CPUSH (MC68040) | `1111 0100 cc0s srrr` (CINV), `1111 0100 cc1s srrr` (CPUSH) | F-line: CpID 010. Vector 11 |
| PFLUSH, PTEST (MC68040) | `1111 0101 000x xrrr`, `1111 0101 01x0 1rrr` | F-line: CpID 010. Vector 11 |
| PMOVE, PFLUSH, PFLUSHA, PLOAD, PTEST (MC68030) and the MC68851 set (also PVALID, PFLUSHR, PFLUSHS, PScc, PDBcc, PTRAPcc, PBcc, PSAVE, PRESTORE) | CpID 000: `1111 000t ttmm mrrr` with the usual cp types | F-line. Vector 11 (see U-O-2 for the user-state doubt) |
| the floating-point instructions (MC68881/2, MC68040) | CpID 001 by convention | F-line. Vector 11 (FSAVE/FRESTORE are cpSAVE/cpRESTORE: see U-O-1) |
| MOVEC with control registers of the MC68040 (codes $003-$007, $805-$807) | extension word of $4E7A/$4E7B | illegal instruction, vector 4 (section 5.2) |

No other member's instruction occupies a non-F-line word that is free on
the MC68020; in particular nothing of line $A is used by any member.

### 4.3 MC68020 instructions outside this core's scope

CALLM and RTM are real MC68020 instructions (and only MC68020: PRM table
A-1 gives them to no other member, so on every other member the same
words are illegal instructions). The project requirements put them out of
scope and ask for "the illegal or unimplemented trap the manual gives".
The manual gives no trap for them on an MC68020, because there they
execute. `[UNDEF]` (U-O-3) Suggested choice: treat the 44 first words
(`0000 0110 1100 arrr` and `0000 0110 11mm mrrr` with a control EA) as
illegal instructions, vector 4, saved PC = the instruction's first word,
no extension words consumed. That is what the manual's own rule produces
on the members that lack them.

The coprocessor instructions are covered by section 3.13.

## 5. Extension words and their validity

In every layout below, a `0` is a bit the manual's format shows as zero.
For none of them does either manual say what the processor does when such
a bit is one; UM 6.1.5 defines an illegal instruction by the first word
alone, with the single exception of the MOVEC control-register field.
Each is therefore `[UNDEF]` and collected as U-O-4.

### 5.1 Layouts

CMP2, CHK2 (one word):

    EXT1: `annn c000 0000 0000`   a = 0 data / 1 address register, n = register,
                                  c = 0 CMP2 / 1 CHK2

CAS (one word):

    EXT1: `0000 000u uu00 0ccc`   u = Du (update value), c = Dc (compare value)

CAS2 (two words, one per memory operand):

    EXT1: `annn 000u uu00 0ccc`   a, n = register holding the address of operand 1,
                                  u = Du1, c = Dc1
    EXT2: `annn 000u uu00 0ccc`   the same for operand 2

MOVES (one word):

    EXT1: `annn d000 0000 0000`   a, n = general register; d = 0 memory to register,
                                  1 register to memory

MOVEC (one word):

    EXT1: `annn cccc cccc cccc`   a, n = general register; c = control register code

CALLM (one word):

    EXT1: `0000 0000 cccc cccc`   c = argument byte count

Bit instructions with an immediate bit number (one word):

    EXT1: `0000 0000 bbbb bbbb`   b = bit number

The bit number is used modulo 32 for a `Dn` destination and modulo 8 for
memory, so only the low 5 or 3 bits matter. `[ERRATUM?]` The PRM draws the
BSET word with seven fixed zero bits where BTST, BCHG and BCLR have
eight; taken as a drawing slip.

ORI/ANDI/EORI to CCR (one word):

    EXT1: `0000 0000 dddd dddd`   d = byte of immediate data

Every byte-size immediate operand has this shape: the byte is the low
half of one extension word. The manual shows the high half as zero for
the CCR forms; `addressing.md` covers the general case.

Long multiply (one word):

    EXT1: `0lll us00 0000 0hhh`   l = Dl (multiplicand, and low 32 bits of result),
                                  u = 0 MULU / 1 MULS,
                                  s = 0 32-bit product in Dl / 1 64-bit product in Dh:Dl,
                                  h = Dh (used only when s = 1)

Long divide (one word):

    EXT1: `0qqq us00 0000 0rrr`   q = Dq (dividend low 32 bits, then quotient),
                                  u = 0 unsigned / 1 signed,
                                  s = 0 32-bit dividend (Dq) / 1 64-bit dividend (Dr:Dq),
                                  r = Dr (remainder; with s = 1 also dividend high 32 bits)

With s = 0 and r different from q this is the "DIVUL/DIVSL Dr:Dq" form;
with r = q only the quotient is kept.

Bit-field instructions (one word):

    EXT1: `0rrr aooo oobw wwww`   r = data register operand (BFEXTU, BFEXTS, BFFFO:
                                  destination; BFINS: source); shown as 000 for
                                  BFTST, BFCHG, BFCLR, BFSET
                                  a = 0: ooooo is the offset 0-31
                                  a = 1: low three bits of ooooo name the data register
                                         holding the offset, upper two are 00
                                  b = 0: wwwww is the width, 1-31, with 00000 meaning 32
                                  b = 1: low three bits of wwwww name the data register
                                         holding the width, upper two are 00

MOVEM (one word): a 16-bit register mask, every value valid including
zero. For the control and postincrement modes bit 0 is D0, bits 1-7 are
D1-D7, bit 8 is A0 and bit 15 is A7. For the predecrement mode the mask
is reversed: bit 0 is A7, bit 7 is A0, bit 8 is D7, bit 15 is D0.

MOVEP, DBcc, LINK word, RTD: one word of signed 16-bit displacement.
LINK long: two words, high half first. STOP: one word, the new SR. PACK,
UNPK: one word, the 16-bit adjustment. TRAPcc: zero, one or two operand
words that the processor skips and does not otherwise use. Bcc/BRA/BSR:
zero, one or two displacement words as in section 3.4.

Coprocessor conditional instructions (cpScc, cpDBcc, cpTRAPcc; one word):

    EXT1: `0000 0000 00cc cccc`   c = coprocessor condition

This core never reads it (section 3.13).

### 5.2 MOVEC control-register codes

| code | register | on the MC68020 |
| --- | --- | --- |
| $000 | SFC | valid |
| $001 | DFC | valid |
| $002 | CACR | valid |
| $800 | USP | valid |
| $801 | VBR | valid |
| $802 | CAAR | valid |
| $803 | MSP | valid |
| $804 | ISP | valid |
| $003-$007, $805-$807 | MC68040 registers | illegal instruction |
| every other value | none | illegal instruction |

This is the one extension-word check the manual defines: a MOVEC whose
control-register field is not one the processor has takes the illegal
instruction exception (vector 4). `[UNDEF]` (U-O-5) The manual does not
say which comes first when such a MOVEC is executed in user state, the
privilege violation or the illegal instruction.

### 5.3 Effective-address extension words

The brief format word (bit 8 = 0) has no reserved bits on the MC68020:
bits 10-9 are the index scale. The full format word (bit 8 = 1) has a
reserved bit (bit 3, shown as zero) and reserved values in its base
displacement size field and in its index/indirect selection field.
`addressing.md` lists them and what, if anything, the manual says about
using them. Nothing in the first word tells brief from full format, so
the first-word decoder treats all of `idxAn` and `idxPC` alike.

## 6. Counts, for checking a decoder

Number of first words claimed by a row of section 3, per line, obtained by
enumerating all 65,536 words against the tables of this file:

| line | legal first words | illegal first words |
| --- | --- | --- |
| $0 | 3376 | 720 |
| $1 | 2650 | 1446 |
| $2 | 3538 | 558 |
| $3 | 3538 | 558 |
| $4 | 2590 | 1506 |
| $5 | 3632 | 464 |
| $6 | 4096 | 0 |
| $7 | 2048 | 2048 |
| $8 | 3512 | 584 |
| $9 | 3768 | 328 |
| $A | 0 (all 4096 trap, vector 10) | - |
| $B | 3768 | 328 |
| $C | 3448 | 648 |
| $D | 3768 | 328 |
| $E | 3688 | 408 |
| $F | 0 (all 4096 trap, vector 11) | - |
| total $0-$9, $B-$E | 47420 | 9924 |

These counts include the 44 CALLM and RTM words in line $0 as legal (28
CALLM, 16 RTM). With the suggested choice U-O-3 line $0 has 3,332 legal
and 764 illegal words, and the total is 47,376 legal and 9,968 illegal.
The single word $4AFC (ILLEGAL) is counted as legal, since it is a
defined instruction, although its effect is the vector 4 exception.

Selected row counts from the same enumeration: MOVE 8,750 (line $1 2,650,
lines $2 and $3 3,050 each); MOVEA 976; ADDQ and SUBQ 1,328 each; Scc 800;
DBcc 128; TRAPcc 48; TST 175; CMPI 156; ORI, ANDI, SUBI, ADDI, EORI 150
each; MOVES 126; CAS 126; CMP2/CHK2 84; LEA 224; CHK 848; MOVEM to memory
68, to registers 72; each register shift kind 768; each memory shift kind
84; BFTST, BFEXTU, BFEXTS, BFFFO 36 each; BFCHG, BFCLR, BFSET, BFINS 34
each.

## 7. Index of MC68020 instructions

First-word patterns, alphabetical. Constraints are in section 3.

| mnemonic | line | first word |
| --- | --- | --- |
| ABCD | $C | `1100 xxx1 0000 tyyy` |
| ADD <ea>,Dn | $D | `1101 ddd0 ssmm mrrr` |
| ADD Dn,<ea> | $D | `1101 ddd1 ssmm mrrr` |
| ADDA | $D | `1101 aaas 11mm mrrr` |
| ADDI | $0 | `0000 0110 ssmm mrrr` |
| ADDQ | $5 | `0101 qqq0 ssmm mrrr` |
| ADDX | $D | `1101 xxx1 ss00 tyyy` |
| AND <ea>,Dn | $C | `1100 ddd0 ssmm mrrr` |
| AND Dn,<ea> | $C | `1100 ddd1 ssmm mrrr` |
| ANDI | $0 | `0000 0010 ssmm mrrr` |
| ANDI to CCR | $0 | `0000 0010 0011 1100` |
| ANDI to SR | $0 | `0000 0010 0111 1100` |
| ASL/ASR memory | $E | `1110 000d 11mm mrrr` |
| ASL/ASR register | $E | `1110 cccd ssi0 0rrr` |
| Bcc | $6 | `0110 cccc dddd dddd` |
| BCHG #n | $0 | `0000 1000 01mm mrrr` |
| BCHG Dn | $0 | `0000 ddd1 01mm mrrr` |
| BCLR #n | $0 | `0000 1000 10mm mrrr` |
| BCLR Dn | $0 | `0000 ddd1 10mm mrrr` |
| BFCHG | $E | `1110 1010 11mm mrrr` |
| BFCLR | $E | `1110 1100 11mm mrrr` |
| BFEXTS | $E | `1110 1011 11mm mrrr` |
| BFEXTU | $E | `1110 1001 11mm mrrr` |
| BFFFO | $E | `1110 1101 11mm mrrr` |
| BFINS | $E | `1110 1111 11mm mrrr` |
| BFSET | $E | `1110 1110 11mm mrrr` |
| BFTST | $E | `1110 1000 11mm mrrr` |
| BKPT | $4 | `0100 1000 0100 1vvv` |
| BRA | $6 | `0110 0000 dddd dddd` |
| BSET #n | $0 | `0000 1000 11mm mrrr` |
| BSET Dn | $0 | `0000 ddd1 11mm mrrr` |
| BSR | $6 | `0110 0001 dddd dddd` |
| BTST #n | $0 | `0000 1000 00mm mrrr` |
| BTST Dn | $0 | `0000 ddd1 00mm mrrr` |
| CALLM | $0 | `0000 0110 11mm mrrr` |
| CAS | $0 | `0000 1ss0 11mm mrrr` |
| CAS2 | $0 | `0000 1ss0 1111 1100` |
| CHK | $4 | `0100 ddd1 s0mm mrrr` |
| CLR | $4 | `0100 0010 ssmm mrrr` |
| CMP | $B | `1011 ddd0 ssmm mrrr` |
| CMP2 / CHK2 | $0 | `0000 0ss0 11mm mrrr` |
| CMPA | $B | `1011 aaas 11mm mrrr` |
| CMPI | $0 | `0000 1100 ssmm mrrr` |
| CMPM | $B | `1011 xxx1 ss00 1yyy` |
| DBcc | $5 | `0101 cccc 1100 1ddd` |
| DIVS (word) | $8 | `1000 ddd1 11mm mrrr` |
| DIVU (word) | $8 | `1000 ddd0 11mm mrrr` |
| DIVU(L) / DIVS(L) (long) | $4 | `0100 1100 01mm mrrr` |
| EOR | $B | `1011 ddd1 ssmm mrrr` |
| EORI | $0 | `0000 1010 ssmm mrrr` |
| EORI to CCR | $0 | `0000 1010 0011 1100` |
| EORI to SR | $0 | `0000 1010 0111 1100` |
| EXG Ax,Ay | $C | `1100 xxx1 0100 1yyy` |
| EXG Dx,Ay | $C | `1100 xxx1 1000 1yyy` |
| EXG Dx,Dy | $C | `1100 xxx1 0100 0yyy` |
| EXT (byte to word) | $4 | `0100 1000 1000 0ddd` |
| EXT (word to long) | $4 | `0100 1000 1100 0ddd` |
| EXTB (byte to long) | $4 | `0100 1001 1100 0ddd` |
| ILLEGAL | $4 | `0100 1010 1111 1100` |
| JMP | $4 | `0100 1110 11mm mrrr` |
| JSR | $4 | `0100 1110 10mm mrrr` |
| LEA | $4 | `0100 aaa1 11mm mrrr` |
| LINK (long) | $4 | `0100 1000 0000 1aaa` |
| LINK (word) | $4 | `0100 1110 0101 0aaa` |
| LSL/LSR memory | $E | `1110 001d 11mm mrrr` |
| LSL/LSR register | $E | `1110 cccd ssi0 1rrr` |
| MOVE | $1-$3 | `00ss ddde eemm mrrr` |
| MOVE from CCR | $4 | `0100 0010 11mm mrrr` |
| MOVE from SR | $4 | `0100 0000 11mm mrrr` |
| MOVE to CCR | $4 | `0100 0100 11mm mrrr` |
| MOVE to SR | $4 | `0100 0110 11mm mrrr` |
| MOVE USP | $4 | `0100 1110 0110 daaa` |
| MOVEA | $1-$3 | `00ss ddd0 01mm mrrr` |
| MOVEC | $4 | `0100 1110 0111 101d` |
| MOVEM memory to registers | $4 | `0100 1100 1smm mrrr` |
| MOVEM registers to memory | $4 | `0100 1000 1smm mrrr` |
| MOVEP | $0 | `0000 ddd1 ts00 1aaa` |
| MOVEQ | $7 | `0111 ddd0 qqqq qqqq` |
| MOVES | $0 | `0000 1110 ssmm mrrr` |
| MULS (word) | $C | `1100 ddd1 11mm mrrr` |
| MULU (word) | $C | `1100 ddd0 11mm mrrr` |
| MULU / MULS (long) | $4 | `0100 1100 00mm mrrr` |
| NBCD | $4 | `0100 1000 00mm mrrr` |
| NEG | $4 | `0100 0100 ssmm mrrr` |
| NEGX | $4 | `0100 0000 ssmm mrrr` |
| NOP | $4 | `0100 1110 0111 0001` |
| NOT | $4 | `0100 0110 ssmm mrrr` |
| OR <ea>,Dn | $8 | `1000 ddd0 ssmm mrrr` |
| OR Dn,<ea> | $8 | `1000 ddd1 ssmm mrrr` |
| ORI | $0 | `0000 0000 ssmm mrrr` |
| ORI to CCR | $0 | `0000 0000 0011 1100` |
| ORI to SR | $0 | `0000 0000 0111 1100` |
| PACK | $8 | `1000 xxx1 0100 tyyy` |
| PEA | $4 | `0100 1000 01mm mrrr` |
| RESET | $4 | `0100 1110 0111 0000` |
| ROL/ROR memory | $E | `1110 011d 11mm mrrr` |
| ROL/ROR register | $E | `1110 cccd ssi1 1rrr` |
| ROXL/ROXR memory | $E | `1110 010d 11mm mrrr` |
| ROXL/ROXR register | $E | `1110 cccd ssi1 0rrr` |
| RTD | $4 | `0100 1110 0111 0100` |
| RTE | $4 | `0100 1110 0111 0011` |
| RTM | $0 | `0000 0110 1100 arrr` |
| RTR | $4 | `0100 1110 0111 0111` |
| RTS | $4 | `0100 1110 0111 0101` |
| SBCD | $8 | `1000 xxx1 0000 tyyy` |
| Scc | $5 | `0101 cccc 11mm mrrr` |
| STOP | $4 | `0100 1110 0111 0010` |
| SUB <ea>,Dn | $9 | `1001 ddd0 ssmm mrrr` |
| SUB Dn,<ea> | $9 | `1001 ddd1 ssmm mrrr` |
| SUBA | $9 | `1001 aaas 11mm mrrr` |
| SUBI | $0 | `0000 0100 ssmm mrrr` |
| SUBQ | $5 | `0101 qqq1 ssmm mrrr` |
| SUBX | $9 | `1001 xxx1 ss00 tyyy` |
| SWAP | $4 | `0100 1000 0100 0ddd` |
| TAS | $4 | `0100 1010 11mm mrrr` |
| TRAP | $4 | `0100 1110 0100 vvvv` |
| TRAPcc | $5 | `0101 cccc 1111 1ooo` |
| TRAPV | $4 | `0100 1110 0111 0110` |
| TST | $4 | `0100 1010 ssmm mrrr` |
| UNLK | $4 | `0100 1110 0101 1aaa` |
| UNPK | $8 | `1000 xxx1 1000 tyyy` |

Line $F: cpGEN `1111 iii0 00xx xxxx`, cpScc/cpDBcc/cpTRAPcc
`1111 iii0 01xx xxxx`, cpBcc `1111 iii0 1sxx xxxx`, cpSAVE
`1111 iii1 00mm mrrr`, cpRESTORE `1111 iii1 01mm mrrr` (i = CpID); none
is executed by this core (section 3.13).

## Undefined or unclear points

1. **U-O-1** cpSAVE/cpRESTORE in user state with no coprocessor. The
   manual (UM 7.2.3.3, 7.2.3.4, 7.5.2.3; printed pages 7-23, 7-25, 7-56)
   has the MC68020 take the privilege violation (vector 8) before any
   coprocessor access; every other F-line word takes vector 11. The
   project statement "F-line instructions take the F-line trap" does not
   say whether this case is kept. Suggestion: keep it (vector 8 for
   `1111 iii1 0tmm mrrr` with a valid EA and CpID not 000, when S = 0),
   because it is what the real chip does without a coprocessor and costs
   one decode term; otherwise document the deviation.
2. **U-O-2** `[ERRATUM?]` F-line words with CpID 000. UM 7.1.3 (printed
   7-3, 7-4) and UM 6.1.5 (printed 6-7) disagree, as described in section
   3.13; and neither says what $F000-$F03F (CpID 000, type 000) does.
   Believed and suggested: vector 11 for every CpID-000 word in both
   privilege states.
3. **U-O-3** CALLM and RTM are out of the project's scope but are valid on
   the MC68020, so the manual assigns them no trap (PRM printed 4-64,
   4-167; table A-1). Suggestion: illegal instruction, vector 4.
4. **U-O-4** Reserved (zero) bits in instruction extension words: the
   layouts in section 5.1 for CMP2/CHK2, CAS, CAS2, MOVES, CALLM, the
   immediate bit number, the CCR immediates, long multiply and divide, the
   bit-field word (bit 15, and the two upper bits of a register-specified
   offset or width). The manuals only show them as zero (PRM section 8 and
   the section 4 and 6 pages); UM 6.1.5 confines "illegal instruction" to
   the first word. Suggestion: ignore them (do not trap), and record the
   choice; the test oracle comparison in S2 may refine it.
5. **U-O-5** MOVEC with an unimplemented control-register code executed in
   user state: privilege violation or illegal instruction first (UM 6.1.5,
   6.1.6, printed 6-7, 6-8; PRM printed 6-23). Suggestion: privilege
   violation first, since the privilege check needs only the first word.
6. **U-O-6** Privileged instructions with an invalid EA field in user
   state (for example MOVE to SR with EA `An`, MOVES with EA `Dn`). By the
   UM 6.1.5 definition such a first word is not an instruction at all, so
   this file makes it an illegal instruction in both states; the manual
   does not address the case explicitly.
7. **U-O-7** `[ERRATUM?]` Misprints in PRM section 8 corrected from the
   section 4 pages: the ANDI first word (printed 8-5, against 4-18); the
   long DIVU first word (printed 8-12, against 4-98). Also the "CC(HI)" /
   "CS(LO)" names in table 3-19 (section 2.3 of this file), the "data
   alterable" wording on the MULS and DIVS pages (printed 4-93, 4-94,
   4-136), the `imm` entry in the cpRESTORE mode table (printed 6-6), the
   seven-zero drawing of the BSET bit-number word (printed 4-58, 8-8) and
   the inconsistent Rx/Ry naming of the two-register forms (section 3.6).
8. **U-O-8** BTST with an immediate bit number: the PRM table (printed
   4-63) allows PC-relative destinations but not `imm`; the register form
   (printed 4-62) allows `imm` too. Followed as printed; flagged because
   the asymmetry is not explained.
9. **U-O-9** TST with EA `imm` (and CMPI with PC-relative EA): the PRM
   tables (printed 4-193, 4-80) mark these as available on the MC68020.
   Followed as printed. For TST byte with `imm` the operand is one
   extension word like any byte immediate.
