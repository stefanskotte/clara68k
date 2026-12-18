# FPU part FE: instruction encoding and the coprocessor interface

Part of the specification for row A10 of `docs/PLAN.md`. It describes
the MC68882 as the MC68020 drives it. Other parts own their subjects and
are referred to, not repeated: `fpu-model.md` (FM: registers, formats,
k-factor, the 32 predicates), `fpu-instr.md` (FI: what each operation
does, the constant ROM), `fpu-exceptions.md` (FX: the exception model,
priorities, recovery, state frames).

Sources, by printed page: **FPUM** = MC68881/MC68882 User's Manual,
first edition; **UM** = MC68020 User's Manual; **PRM** = Family
Programmer's Reference Manual. The encodings in part A come from FPUM
4-120 to 4-144 only, so that they can be compared with the instruction
pages, which another part reads.

Marks: `[UNDEF]` the manuals are silent, `[ERRATUM?]` they disagree or
misprint, `[GK]` general knowledge. Each has a number, U-FE-n or E-FE-n,
listed in section D with a suggested decision. "The MPU" is the MC68020.

Pattern letters: `iii` coprocessor number (001 for this FPU), `mmm`
`rrr` EA mode and register, `sss` source FP register, `nnn` destination
FP register, `ccc` second destination (cosine), `fff` data format,
`p` predicate, `k` k-factor, `l` register list, `d` direction, `o`
constant ROM offset, `x` displacement or operand. Zeros that the hardware
ignores are drawn as 0 and named in A.5, A.6 and A.8.

# Part A: the decode map

## A.1 First word

Bits 15-12 are `1111`, bits 11-9 the coprocessor number, bits 8-6 the
type. With number 001 the words are `$F200` to `$F3FF` (FPUM 4-120,
7-8; UM 7-3 to 7-22).

| bits 8-6 | bits 5-0 | instruction | words | privileged |
| --- | --- | --- | --- | --- |
| 000 | any | general: a command word follows (A.2) | 64 | no |
| 001 | `001rrr` | FDBcc | 8 | no |
| 001 | `111010` | FTRAPcc.W | 1 | no |
| 001 | `111011` | FTRAPcc.L | 1 | no |
| 001 | `111100` | FTRAPcc, no operand | 1 | no |
| 001 | data alterable EA | FScc | 50 | no |
| 001 | `111101`, `111110`, `111111` | none: F-line | 3 | |
| 010 | predicate | FBcc.W (FNOP is `$F280`, displacement 0) | 64 | no |
| 011 | predicate | FBcc.L | 64 | no |
| 100 | control alterable EA or -(An) | FSAVE | 34 | yes |
| 100 | any other | none: F-line | 30 | |
| 101 | control EA or (An)+ | FRESTORE | 36 | yes |
| 101 | any other | none: F-line | 28 | |
| 110, 111 | any | none: F-line | 128 | |

Of the 512 words **323 are legal** and **189 take the F-line exception**
in the MPU alone, without any access to the FPU (counted by script).

FPUM 4-129 marks FScc with absolute short and long as reserved with an
F-line trap; the table above allows them: E-FE-1.

Encodings outside the general type:

```
FScc.B <ea>
ENC:  1111 iii0 01mm mrrr
EXT1: 0000 0000 00pp pppp
FDBcc Dn,<label>
ENC:  1111 iii0 0100 1rrr
EXT1: 0000 0000 00pp pppp
EXT2: xxxx xxxx xxxx xxxx
FTRAPcc
ENC:  1111 iii0 0111 1100
EXT1: 0000 0000 00pp pppp
FTRAPcc.W #<data>
ENC:  1111 iii0 0111 1010
EXT1: 0000 0000 00pp pppp
EXT2: xxxx xxxx xxxx xxxx
FTRAPcc.L #<data>
ENC:  1111 iii0 0111 1011
EXT1: 0000 0000 00pp pppp
EXT2: xxxx xxxx xxxx xxxx
EXT3: xxxx xxxx xxxx xxxx
FBcc.W <label>
ENC:  1111 iii0 10pp pppp
EXT1: xxxx xxxx xxxx xxxx
FBcc.L <label>
ENC:  1111 iii0 11pp pppp
EXT1: xxxx xxxx xxxx xxxx
EXT2: xxxx xxxx xxxx xxxx
FNOP
ENC:  1111 iii0 1000 0000
EXT1: 0000 0000 0000 0000
FSAVE <ea>
ENC:  1111 iii1 00mm mrrr
FRESTORE <ea>
ENC:  1111 iii1 01mm mrrr
```

FNOP has no code of its own: it is FBcc.W with predicate F (never true)
and displacement 0. It synchronises and reports pending exceptions
because every conditional instruction does.

## A.2 Command word, by opclass

Bits 15-13 are the opclass, bits 12-10 (RX) and 9-7 (RY) depend on it,
bits 6-0 are the extension (FPUM 4-120, 4-121).

| opclass | bits 12-10 | bits 9-7 | bits 6-0 | instruction |
| --- | --- | --- | --- | --- |
| 000 | source FPm | destination FPn | operation (A.4) | register to register |
| 001 | any | any | any | **undefined: F-line from the FPU** |
| 010 | source format 000-110 | destination FPn | operation (A.4) | `<ea>` to FPn |
| 010 | 111 | destination FPn | ROM offset | FMOVECR |
| 011 | destination format 000-111 | source FPm | k-factor (A.5) | FMOVE FPm to `<ea>` |
| 100 | FPCR, FPSR, FPIAR select | 000 | zero | `<ea>` to control registers |
| 101 | FPCR, FPSR, FPIAR select | 000 | zero | control registers to `<ea>` |
| 110 | mode (2 bits), 0 | 00, 0 | list | memory to FP registers |
| 111 | mode (2 bits), 0 | 00, 0 | list | FP registers to memory |

In opclasses 110 and 111 the list is 8 bits wide (bits 7-0), so it takes
the lowest bit of the RY field.

Format field:

| code | format | bytes | `<ea>` to FPn | FPm to `<ea>` |
| --- | --- | --- | --- | --- |
| 000 | L, long integer | 4 | data | data alterable |
| 001 | S, single | 4 | data | data alterable |
| 010 | X, extended | 12 | memory | memory alterable |
| 011 | P, packed decimal (out: static k) | 12 | memory | memory alterable |
| 100 | W, word integer | 2 | data | data alterable |
| 101 | D, double | 8 | memory | memory alterable |
| 110 | B, byte integer | 1 | data | data alterable |
| 111 | in: FMOVECR; out: P with dynamic k | -, 12 | (none) | memory alterable |

The memory class includes the immediate and both PC-relative modes: a
12-byte immediate is legal as a source. FMOVECR accepts every offset;
those without a documented constant are U-FE-12.

Encodings other than the arithmetic ones:

```
FMOVECR #<offset>,FPn
ENC:  1111 iii0 0000 0000
EXT1: 0101 11nn nooo oooo
FMOVE.<B,W,L,S,D,X> FPm,<ea>
ENC:  1111 iii0 00mm mrrr
EXT1: 011f ffss s000 0000
FMOVE.P FPm,<ea>{#k}
ENC:  1111 iii0 00mm mrrr
EXT1: 0110 11ss skkk kkkk
FMOVE.P FPm,<ea>{Dk}
ENC:  1111 iii0 00mm mrrr
EXT1: 0111 11ss skkk 0000
FMOVE.L / FMOVEM.L <ea>,<FPCR,FPSR,FPIAR>
ENC:  1111 iii0 00mm mrrr
EXT1: 100l ll00 0000 0000
FMOVE.L / FMOVEM.L <FPCR,FPSR,FPIAR>,<ea>
ENC:  1111 iii0 00mm mrrr
EXT1: 101l ll00 0000 0000
FMOVEM.X <ea>,<list>            (control or (An)+)
ENC:  1111 iii0 00mm mrrr
EXT1: 1101 0000 llll llll
FMOVEM.X <ea>,Dk                (control or (An)+)
ENC:  1111 iii0 00mm mrrr
EXT1: 1101 1000 0kkk 0000
FMOVEM.X <list>,-(An)
ENC:  1111 iii0 0010 0rrr
EXT1: 1110 0000 llll llll
FMOVEM.X Dk,-(An)
ENC:  1111 iii0 0010 0rrr
EXT1: 1110 1000 0kkk 0000
FMOVEM.X <list>,<ea>            (control alterable)
ENC:  1111 iii0 00mm mrrr
EXT1: 1111 0000 llll llll
FMOVEM.X Dk,<ea>                (control alterable)
ENC:  1111 iii0 00mm mrrr
EXT1: 1111 1000 0kkk 0000
```

Here `kkk` followed by `0000` is the number of the data register that
holds the k-factor or the list.

## A.3 Arithmetic instructions

One register form and one `<ea>` form each, 38 instructions. Register
forms write the EA field as zero; the hardware does not look at it
(FPUM 4-121). FTST writes no register; its `nnn` is ignored and should
be zero.

```
FMOVE FPm,FPn
ENC:  1111 iii0 0000 0000
EXT1: 000s ssnn n000 0000
FMOVE <ea>,FPn
ENC:  1111 iii0 00mm mrrr
EXT1: 010f ffnn n000 0000
FINT FPm,FPn
ENC:  1111 iii0 0000 0000
EXT1: 000s ssnn n000 0001
FINT <ea>,FPn
ENC:  1111 iii0 00mm mrrr
EXT1: 010f ffnn n000 0001
FSINH FPm,FPn
ENC:  1111 iii0 0000 0000
EXT1: 000s ssnn n000 0010
FSINH <ea>,FPn
ENC:  1111 iii0 00mm mrrr
EXT1: 010f ffnn n000 0010
FINTRZ FPm,FPn
ENC:  1111 iii0 0000 0000
EXT1: 000s ssnn n000 0011
FINTRZ <ea>,FPn
ENC:  1111 iii0 00mm mrrr
EXT1: 010f ffnn n000 0011
FSQRT FPm,FPn
ENC:  1111 iii0 0000 0000
EXT1: 000s ssnn n000 0100
FSQRT <ea>,FPn
ENC:  1111 iii0 00mm mrrr
EXT1: 010f ffnn n000 0100
FLOGNP1 FPm,FPn
ENC:  1111 iii0 0000 0000
EXT1: 000s ssnn n000 0110
FLOGNP1 <ea>,FPn
ENC:  1111 iii0 00mm mrrr
EXT1: 010f ffnn n000 0110
FETOXM1 FPm,FPn
ENC:  1111 iii0 0000 0000
EXT1: 000s ssnn n000 1000
FETOXM1 <ea>,FPn
ENC:  1111 iii0 00mm mrrr
EXT1: 010f ffnn n000 1000
FTANH FPm,FPn
ENC:  1111 iii0 0000 0000
EXT1: 000s ssnn n000 1001
FTANH <ea>,FPn
ENC:  1111 iii0 00mm mrrr
EXT1: 010f ffnn n000 1001
FATAN FPm,FPn
ENC:  1111 iii0 0000 0000
EXT1: 000s ssnn n000 1010
FATAN <ea>,FPn
ENC:  1111 iii0 00mm mrrr
EXT1: 010f ffnn n000 1010
FASIN FPm,FPn
ENC:  1111 iii0 0000 0000
EXT1: 000s ssnn n000 1100
FASIN <ea>,FPn
ENC:  1111 iii0 00mm mrrr
EXT1: 010f ffnn n000 1100
FATANH FPm,FPn
ENC:  1111 iii0 0000 0000
EXT1: 000s ssnn n000 1101
FATANH <ea>,FPn
ENC:  1111 iii0 00mm mrrr
EXT1: 010f ffnn n000 1101
FSIN FPm,FPn
ENC:  1111 iii0 0000 0000
EXT1: 000s ssnn n000 1110
FSIN <ea>,FPn
ENC:  1111 iii0 00mm mrrr
EXT1: 010f ffnn n000 1110
FTAN FPm,FPn
ENC:  1111 iii0 0000 0000
EXT1: 000s ssnn n000 1111
FTAN <ea>,FPn
ENC:  1111 iii0 00mm mrrr
EXT1: 010f ffnn n000 1111
FETOX FPm,FPn
ENC:  1111 iii0 0000 0000
EXT1: 000s ssnn n001 0000
FETOX <ea>,FPn
ENC:  1111 iii0 00mm mrrr
EXT1: 010f ffnn n001 0000
FTWOTOX FPm,FPn
ENC:  1111 iii0 0000 0000
EXT1: 000s ssnn n001 0001
FTWOTOX <ea>,FPn
ENC:  1111 iii0 00mm mrrr
EXT1: 010f ffnn n001 0001
FTENTOX FPm,FPn
ENC:  1111 iii0 0000 0000
EXT1: 000s ssnn n001 0010
FTENTOX <ea>,FPn
ENC:  1111 iii0 00mm mrrr
EXT1: 010f ffnn n001 0010
FLOGN FPm,FPn
ENC:  1111 iii0 0000 0000
EXT1: 000s ssnn n001 0100
FLOGN <ea>,FPn
ENC:  1111 iii0 00mm mrrr
EXT1: 010f ffnn n001 0100
FLOG10 FPm,FPn
ENC:  1111 iii0 0000 0000
EXT1: 000s ssnn n001 0101
FLOG10 <ea>,FPn
ENC:  1111 iii0 00mm mrrr
EXT1: 010f ffnn n001 0101
FLOG2 FPm,FPn
ENC:  1111 iii0 0000 0000
EXT1: 000s ssnn n001 0110
FLOG2 <ea>,FPn
ENC:  1111 iii0 00mm mrrr
EXT1: 010f ffnn n001 0110
FABS FPm,FPn
ENC:  1111 iii0 0000 0000
EXT1: 000s ssnn n001 1000
FABS <ea>,FPn
ENC:  1111 iii0 00mm mrrr
EXT1: 010f ffnn n001 1000
FCOSH FPm,FPn
ENC:  1111 iii0 0000 0000
EXT1: 000s ssnn n001 1001
FCOSH <ea>,FPn
ENC:  1111 iii0 00mm mrrr
EXT1: 010f ffnn n001 1001
FNEG FPm,FPn
ENC:  1111 iii0 0000 0000
EXT1: 000s ssnn n001 1010
FNEG <ea>,FPn
ENC:  1111 iii0 00mm mrrr
EXT1: 010f ffnn n001 1010
FACOS FPm,FPn
ENC:  1111 iii0 0000 0000
EXT1: 000s ssnn n001 1100
FACOS <ea>,FPn
ENC:  1111 iii0 00mm mrrr
EXT1: 010f ffnn n001 1100
FCOS FPm,FPn
ENC:  1111 iii0 0000 0000
EXT1: 000s ssnn n001 1101
FCOS <ea>,FPn
ENC:  1111 iii0 00mm mrrr
EXT1: 010f ffnn n001 1101
FGETEXP FPm,FPn
ENC:  1111 iii0 0000 0000
EXT1: 000s ssnn n001 1110
FGETEXP <ea>,FPn
ENC:  1111 iii0 00mm mrrr
EXT1: 010f ffnn n001 1110
FGETMAN FPm,FPn
ENC:  1111 iii0 0000 0000
EXT1: 000s ssnn n001 1111
FGETMAN <ea>,FPn
ENC:  1111 iii0 00mm mrrr
EXT1: 010f ffnn n001 1111
FDIV FPm,FPn
ENC:  1111 iii0 0000 0000
EXT1: 000s ssnn n010 0000
FDIV <ea>,FPn
ENC:  1111 iii0 00mm mrrr
EXT1: 010f ffnn n010 0000
FMOD FPm,FPn
ENC:  1111 iii0 0000 0000
EXT1: 000s ssnn n010 0001
FMOD <ea>,FPn
ENC:  1111 iii0 00mm mrrr
EXT1: 010f ffnn n010 0001
FADD FPm,FPn
ENC:  1111 iii0 0000 0000
EXT1: 000s ssnn n010 0010
FADD <ea>,FPn
ENC:  1111 iii0 00mm mrrr
EXT1: 010f ffnn n010 0010
FMUL FPm,FPn
ENC:  1111 iii0 0000 0000
EXT1: 000s ssnn n010 0011
FMUL <ea>,FPn
ENC:  1111 iii0 00mm mrrr
EXT1: 010f ffnn n010 0011
FSGLDIV FPm,FPn
ENC:  1111 iii0 0000 0000
EXT1: 000s ssnn n010 0100
FSGLDIV <ea>,FPn
ENC:  1111 iii0 00mm mrrr
EXT1: 010f ffnn n010 0100
FREM FPm,FPn
ENC:  1111 iii0 0000 0000
EXT1: 000s ssnn n010 0101
FREM <ea>,FPn
ENC:  1111 iii0 00mm mrrr
EXT1: 010f ffnn n010 0101
FSCALE FPm,FPn
ENC:  1111 iii0 0000 0000
EXT1: 000s ssnn n010 0110
FSCALE <ea>,FPn
ENC:  1111 iii0 00mm mrrr
EXT1: 010f ffnn n010 0110
FSGLMUL FPm,FPn
ENC:  1111 iii0 0000 0000
EXT1: 000s ssnn n010 0111
FSGLMUL <ea>,FPn
ENC:  1111 iii0 00mm mrrr
EXT1: 010f ffnn n010 0111
FSUB FPm,FPn
ENC:  1111 iii0 0000 0000
EXT1: 000s ssnn n010 1000
FSUB <ea>,FPn
ENC:  1111 iii0 00mm mrrr
EXT1: 010f ffnn n010 1000
FSINCOS FPm,FPc:FPn
ENC:  1111 iii0 0000 0000
EXT1: 000s ssnn n011 0ccc
FSINCOS <ea>,FPc:FPn
ENC:  1111 iii0 00mm mrrr
EXT1: 010f ffnn n011 0ccc
FCMP FPm,FPn
ENC:  1111 iii0 0000 0000
EXT1: 000s ssnn n011 1000
FCMP <ea>,FPn
ENC:  1111 iii0 00mm mrrr
EXT1: 010f ffnn n011 1000
FTST FPm
ENC:  1111 iii0 0000 0000
EXT1: 000s ssnn n011 1010
FTST <ea>
ENC:  1111 iii0 00mm mrrr
EXT1: 010f ffnn n011 1010
```

## A.4 The extension field, all 128 codes

Applies to opclass 000, and to opclass 010 with formats 000 to 110.
From FPUM Table 4-13 (4-123) and the diagrams on 4-134 to 4-144; the two
agree for every instruction.

- **defined**: 45 codes (37 single codes and the 8 of FSINCOS).
- **redundant**: 19 codes. The manual calls them reserved, says that they
  repeat valid instructions and that they cause **no** F-line exception.
  It does **not** say which instruction each repeats: `[UNDEF]` U-FE-1.
  The last column is a *suggestion* of this document, not a fact from a
  manual: ignore bit 0, or bits 2-0 above `$28`, or bit 2 above `$3B`.
- **undefined**: 64 codes, all with bit 6 set. The FPU answers with the
  F-line exception (A.7).

| code | bits | status | instruction | suggested alias |
| --- | --- | --- | --- | --- |
| `$00` | `0000000` | defined | FMOVE | - |
| `$01` | `0000001` | defined | FINT | - |
| `$02` | `0000010` | defined | FSINH | - |
| `$03` | `0000011` | defined | FINTRZ | - |
| `$04` | `0000100` | defined | FSQRT | - |
| `$05` | `0000101` | redundant | reserved; runs some valid operation, no trap | $04 FSQRT |
| `$06` | `0000110` | defined | FLOGNP1 | - |
| `$07` | `0000111` | redundant | reserved; runs some valid operation, no trap | $06 FLOGNP1 |
| `$08` | `0001000` | defined | FETOXM1 | - |
| `$09` | `0001001` | defined | FTANH | - |
| `$0A` | `0001010` | defined | FATAN | - |
| `$0B` | `0001011` | redundant | reserved; runs some valid operation, no trap | $0A FATAN |
| `$0C` | `0001100` | defined | FASIN | - |
| `$0D` | `0001101` | defined | FATANH | - |
| `$0E` | `0001110` | defined | FSIN | - |
| `$0F` | `0001111` | defined | FTAN | - |
| `$10` | `0010000` | defined | FETOX | - |
| `$11` | `0010001` | defined | FTWOTOX | - |
| `$12` | `0010010` | defined | FTENTOX | - |
| `$13` | `0010011` | redundant | reserved; runs some valid operation, no trap | $12 FTENTOX |
| `$14` | `0010100` | defined | FLOGN | - |
| `$15` | `0010101` | defined | FLOG10 | - |
| `$16` | `0010110` | defined | FLOG2 | - |
| `$17` | `0010111` | redundant | reserved; runs some valid operation, no trap | $16 FLOG2 |
| `$18` | `0011000` | defined | FABS | - |
| `$19` | `0011001` | defined | FCOSH | - |
| `$1A` | `0011010` | defined | FNEG | - |
| `$1B` | `0011011` | redundant | reserved; runs some valid operation, no trap | $1A FNEG |
| `$1C` | `0011100` | defined | FACOS | - |
| `$1D` | `0011101` | defined | FCOS | - |
| `$1E` | `0011110` | defined | FGETEXP | - |
| `$1F` | `0011111` | defined | FGETMAN | - |
| `$20` | `0100000` | defined | FDIV | - |
| `$21` | `0100001` | defined | FMOD | - |
| `$22` | `0100010` | defined | FADD | - |
| `$23` | `0100011` | defined | FMUL | - |
| `$24` | `0100100` | defined | FSGLDIV | - |
| `$25` | `0100101` | defined | FREM | - |
| `$26` | `0100110` | defined | FSCALE | - |
| `$27` | `0100111` | defined | FSGLMUL | - |
| `$28` | `0101000` | defined | FSUB | - |
| `$29` | `0101001` | redundant | reserved; runs some valid operation, no trap | $28 FSUB |
| `$2A` | `0101010` | redundant | reserved; runs some valid operation, no trap | $28 FSUB |
| `$2B` | `0101011` | redundant | reserved; runs some valid operation, no trap | $28 FSUB |
| `$2C` | `0101100` | redundant | reserved; runs some valid operation, no trap | $28 FSUB |
| `$2D` | `0101101` | redundant | reserved; runs some valid operation, no trap | $28 FSUB |
| `$2E` | `0101110` | redundant | reserved; runs some valid operation, no trap | $28 FSUB |
| `$2F` | `0101111` | redundant | reserved; runs some valid operation, no trap | $28 FSUB |
| `$30` | `0110000` | defined | FSINCOS, FPc = FP0 | - |
| `$31` | `0110001` | defined | FSINCOS, FPc = FP1 | - |
| `$32` | `0110010` | defined | FSINCOS, FPc = FP2 | - |
| `$33` | `0110011` | defined | FSINCOS, FPc = FP3 | - |
| `$34` | `0110100` | defined | FSINCOS, FPc = FP4 | - |
| `$35` | `0110101` | defined | FSINCOS, FPc = FP5 | - |
| `$36` | `0110110` | defined | FSINCOS, FPc = FP6 | - |
| `$37` | `0110111` | defined | FSINCOS, FPc = FP7 | - |
| `$38` | `0111000` | defined | FCMP | - |
| `$39` | `0111001` | redundant | reserved; runs some valid operation, no trap | $38 FCMP |
| `$3A` | `0111010` | defined | FTST | - |
| `$3B` | `0111011` | redundant | reserved; runs some valid operation, no trap | $3A FTST |
| `$3C` | `0111100` | redundant | reserved; runs some valid operation, no trap | $38 FCMP |
| `$3D` | `0111101` | redundant | reserved; runs some valid operation, no trap | $38 FCMP |
| `$3E` | `0111110` | redundant | reserved; runs some valid operation, no trap | $3A FTST |
| `$3F` | `0111111` | redundant | reserved; runs some valid operation, no trap | $3A FTST |
| `$40` | `1000000` | undefined | F-line exception from the FPU | - |
| `$41` | `1000001` | undefined | F-line exception from the FPU | - |
| `$42` | `1000010` | undefined | F-line exception from the FPU | - |
| `$43` | `1000011` | undefined | F-line exception from the FPU | - |
| `$44` | `1000100` | undefined | F-line exception from the FPU | - |
| `$45` | `1000101` | undefined | F-line exception from the FPU | - |
| `$46` | `1000110` | undefined | F-line exception from the FPU | - |
| `$47` | `1000111` | undefined | F-line exception from the FPU | - |
| `$48` | `1001000` | undefined | F-line exception from the FPU | - |
| `$49` | `1001001` | undefined | F-line exception from the FPU | - |
| `$4A` | `1001010` | undefined | F-line exception from the FPU | - |
| `$4B` | `1001011` | undefined | F-line exception from the FPU | - |
| `$4C` | `1001100` | undefined | F-line exception from the FPU | - |
| `$4D` | `1001101` | undefined | F-line exception from the FPU | - |
| `$4E` | `1001110` | undefined | F-line exception from the FPU | - |
| `$4F` | `1001111` | undefined | F-line exception from the FPU | - |
| `$50` | `1010000` | undefined | F-line exception from the FPU | - |
| `$51` | `1010001` | undefined | F-line exception from the FPU | - |
| `$52` | `1010010` | undefined | F-line exception from the FPU | - |
| `$53` | `1010011` | undefined | F-line exception from the FPU | - |
| `$54` | `1010100` | undefined | F-line exception from the FPU | - |
| `$55` | `1010101` | undefined | F-line exception from the FPU | - |
| `$56` | `1010110` | undefined | F-line exception from the FPU | - |
| `$57` | `1010111` | undefined | F-line exception from the FPU | - |
| `$58` | `1011000` | undefined | F-line exception from the FPU | - |
| `$59` | `1011001` | undefined | F-line exception from the FPU | - |
| `$5A` | `1011010` | undefined | F-line exception from the FPU | - |
| `$5B` | `1011011` | undefined | F-line exception from the FPU | - |
| `$5C` | `1011100` | undefined | F-line exception from the FPU | - |
| `$5D` | `1011101` | undefined | F-line exception from the FPU | - |
| `$5E` | `1011110` | undefined | F-line exception from the FPU | - |
| `$5F` | `1011111` | undefined | F-line exception from the FPU | - |
| `$60` | `1100000` | undefined | F-line exception from the FPU | - |
| `$61` | `1100001` | undefined | F-line exception from the FPU | - |
| `$62` | `1100010` | undefined | F-line exception from the FPU | - |
| `$63` | `1100011` | undefined | F-line exception from the FPU | - |
| `$64` | `1100100` | undefined | F-line exception from the FPU | - |
| `$65` | `1100101` | undefined | F-line exception from the FPU | - |
| `$66` | `1100110` | undefined | F-line exception from the FPU | - |
| `$67` | `1100111` | undefined | F-line exception from the FPU | - |
| `$68` | `1101000` | undefined | F-line exception from the FPU | - |
| `$69` | `1101001` | undefined | F-line exception from the FPU | - |
| `$6A` | `1101010` | undefined | F-line exception from the FPU | - |
| `$6B` | `1101011` | undefined | F-line exception from the FPU | - |
| `$6C` | `1101100` | undefined | F-line exception from the FPU | - |
| `$6D` | `1101101` | undefined | F-line exception from the FPU | - |
| `$6E` | `1101110` | undefined | F-line exception from the FPU | - |
| `$6F` | `1101111` | undefined | F-line exception from the FPU | - |
| `$70` | `1110000` | undefined | F-line exception from the FPU | - |
| `$71` | `1110001` | undefined | F-line exception from the FPU | - |
| `$72` | `1110010` | undefined | F-line exception from the FPU | - |
| `$73` | `1110011` | undefined | F-line exception from the FPU | - |
| `$74` | `1110100` | undefined | F-line exception from the FPU | - |
| `$75` | `1110101` | undefined | F-line exception from the FPU | - |
| `$76` | `1110110` | undefined | F-line exception from the FPU | - |
| `$77` | `1110111` | undefined | F-line exception from the FPU | - |
| `$78` | `1111000` | undefined | F-line exception from the FPU | - |
| `$79` | `1111001` | undefined | F-line exception from the FPU | - |
| `$7A` | `1111010` | undefined | F-line exception from the FPU | - |
| `$7B` | `1111011` | undefined | F-line exception from the FPU | - |
| `$7C` | `1111100` | undefined | F-line exception from the FPU | - |
| `$7D` | `1111101` | undefined | F-line exception from the FPU | - |
| `$7E` | `1111110` | undefined | F-line exception from the FPU | - |
| `$7F` | `1111111` | undefined | F-line exception from the FPU | - |

## A.5 FMOVE to `<ea>`: the extension field

| format | bits 6-0 | effect of other values |
| --- | --- | --- |
| L, S, X, W, D, B | zero | ignored, no exception (FPUM 4-126) |
| P static (011) | k, twos complement, -64 to +63 | all 128 are legal; k above 17 is an operand error (FM) |
| P dynamic (111) | bits 6-4 = Dn, bits 3-0 zero | bits 3-0 ignored, no exception |

With the dynamic form only bits 6-0 of Dn count.

## A.6 System control registers and FMOVEM

**Control registers** (opclass 100, 101; FPUM 4-125):

| bits 12-10 | registers, in transfer order | `<ea>` to register | register to `<ea>` |
| --- | --- | --- | --- |
| 000 | reserved; behaves as 001 at present | any | alterable |
| 001 | FPIAR | any, An and immediate included | alterable, An included |
| 010 | FPSR | data | data alterable |
| 100 | FPCR | data | data alterable |
| 011, 101, 110, 111 | FPCR, then FPSR, then FPIAR | memory | memory alterable |

The order is the same for every mode, -(An) included: the first register
is at the lowest address, and An moves once by 4 times the number of
registers. Bits 9-0 that are not zero are ignored without an exception.
List 000: U-FE-2. FPUM 4-142 prints bits 15-14 as `11`: E-FE-2.

**FMOVEM of data registers** (opclass 110, 111; FPUM 4-126 to 4-128):

| bits 12-11 | list | transfer order | meant for |
| --- | --- | --- | --- |
| 00 | static, bits 7-0 | FP7 first, FP0 last | -(An) |
| 01 | dynamic, Dn in bits 6-4 | FP7 first, FP0 last | -(An) |
| 10 | static | FP0 first, FP7 last | control, (An)+ |
| 11 | dynamic | FP0 first, FP7 last | control, (An)+ |

List bits are scanned from bit 7 down. So in modes 00 and 01 bit 7 is FP7
and bit 0 is FP0; in modes 10 and 11 bit 7 is FP0 and bit 0 is FP7. A
dynamic list is the low byte of Dn, in the same layout. Both layouts
leave FP0 at the lowest address. (Fig. 7-12 draws otherwise: E-FE-3.)
An empty list transfers nothing and is no error (FPUM 7-25).

Combinations that the assembler never makes:

| case | what the manual says |
| --- | --- |
| `dr` = 0 with mode 00 or 01 | called invalid, but no exception is named: U-FE-3 |
| mode disagrees with the EA, EA itself legal for `dr` | no exception; the registers may move in the reverse order; the system stays intact (4-126, 4-128): U-FE-3 |
| EA not legal for `dr` | F-line, found by the MPU (A.7) |
| bits 10-8 not zero | silent: U-FE-4 |
| dynamic, bit 7 or bits 3-0 not zero | silent: U-FE-4 |

## A.7 Illegal encodings: who finds them, and when

| what is wrong | found by | when | result |
| --- | --- | --- | --- |
| first word illegal (A.1) | MPU | before any access to the FPU | vector 11, frame `$0` |
| FSAVE, FRESTORE in user state | MPU | before any access to the FPU | vector 8, frame `$0` |
| command word undefined: opclass 001, or extension `$40`-`$7F` | FPU | in answer to the command word, before the EA is looked at | vector 11, frame `$0` |
| EA class wrong for a legal command word | MPU | on reading the transfer request, before it evaluates the EA | MPU aborts the dialogue (control CIR), vector 11, frame `$0` |

In all four cases the stacked PC is the address of the first word, An is
unchanged, no operand is read or written, and no FP data register or
FPSR bit changes (FPUM 6-18, 6-19, 6-23; UM 7-12, 7-49, 7-52).

Details that a decoder can get wrong:

1. **A pending arithmetic exception goes first.** An undefined *command
   word* reports the pending exception of the earlier instruction before
   its own F-line exception; after that handler returns, the instruction
   is run again and then takes vector 11 (FPUM 6-19). For a wrong *EA
   class* the same follows from the dialogue: the pending exception is
   the answer to the command word, so the MPU never gets to check the EA.
   An illegal *first word* never reaches the FPU: vector 11 at once, and
   the pending exception stays pending. FMOVEM, FMOVE of control
   registers, FSAVE and FRESTORE do not report pending exceptions at all.
2. Extension words of the EA are not read before the checks. A decoder
   that fetches ahead must not let a fault on them come first.
3. FMOVEM with a dynamic list reads Dn before the EA check. That is not
   visible.
4. Whether FPIAR changes on these exceptions: U-FE-5.
5. Privilege or illegal EA first for FSAVE and FRESTORE: an illegal EA is
   not one of these instructions at all, so vector 11 in both states.
   This is decision D-2 as built.

## A.8 Predicates

Six bits: in the first word for FBcc, in the second word for the rest.
Codes `000000` to `011111` are in FM. Codes 32 to 63 (`1xxxxx`) are
reserved, act as the code with bit 5 cleared, and cause no F-line
exception (FPUM 4-130). Bits 15-6 of the second word are ignored, also
without an exception (4-129, 4-130). Codes `$10` to `$1F`, and so also
`$30` to `$3F`, set BSUN when the NAN condition code is set.

## A.9 Counts for checking a decoder

Command words, 65,536 in all (counted by script from A.2 and A.4):

| opclass | accepted | F-line from the FPU |
| --- | --- | --- |
| 000 | 4,096 (2,880 defined, 1,216 redundant) | 4,096 |
| 001 | 0 | 8,192 |
| 010, formats 000-110 | 3,584 (2,520 defined, 1,064 redundant) | 3,584 |
| 010, format 111 (FMOVECR) | 1,024 | 0 |
| 011, 100, 101, 110, 111 | 8,192 each | 0 |
| **all** | **49,664** | **15,872** |

Pairs of first word (64 EA values of `$F200` to `$F23F`) and command
word, 4,194,304 in all:

| opclass | runs | F-line, EA class (MPU) | F-line, command word (FPU) |
| --- | --- | --- | --- |
| 000 | 262,144 | 0 | 262,144 |
| 001 | 0 | 0 | 524,288 |
| 010 | 243,200 | 51,712 | 229,376 |
| 011 | 376,832 | 147,456 | 0 |
| 100 | 417,792 | 106,496 | 0 |
| 101 | 393,216 | 131,072 | 0 |
| 110 | 294,912 | 229,376 | 0 |
| 111 | 278,528 | 245,760 | 0 |
| **all** | **2,266,624** | **911,872** | **1,015,808** |

These count what the hardware accepts, with ignored bits ignored and
control register list 000 taken as 001.

EA values per class: any 61, data 53, memory 45, control 28, control or
(An)+ 36, alterable 58, data alterable 50, memory alterable 42, control
alterable 26, control alterable or -(An) 34.

## A.10 The order in which the MPU does things

**PC values.** The stacked PC of a pre-instruction exception is the first
word. The MPU also keeps a *scan PC*: after the command word for the
general type, at the displacement for FBcc, after the predicate word for
FScc, FDBcc and FTRAPcc. It moves on as extension words are used, and it
is what a mid-instruction frame stores as its PC.

| instruction | order |
| --- | --- |
| general, with operand | command word to the FPU; pending exception or illegal command reported; EA class checked; EA extension words read and the EA evaluated; -(An) lowered by the operand size; operand moved, bytes ascending; (An)+ raised |
| FMOVEM data registers | as above; Dn (dynamic list) read first; An moves by 12 per register; -(An): lowered before each register |
| FBcc | predicate evaluated, exceptions reported, then the branch. Base = first word + 2, for both sizes |
| FDBcc | predicate first. True: next instruction. False: Dn.W - 1; if the result is -1 next instruction, else branch. Base = first word + 4 (the displacement word) |
| FScc | predicate evaluated and answered **first**; then the EA is evaluated, An changed, and `$FF` or `$00` written (UM 7-15). E-FE-4 |
| FTRAPcc | predicate first. True: vector 7, frame `$2`, PC = next instruction, instruction address = the FTRAPcc. The operand words are skipped, never used |
| FSAVE | privilege; FPU asked to save (interrupts may be taken while it is not ready, frame `$0`, and the instruction starts again); EA evaluated; format word written at the lowest address; then the rest of the frame, from its highest long word down |
| FRESTORE | privilege; EA evaluated; format word read and given to the FPU; if refused, vector 14, frame `$0`, PC = the FRESTORE (An: U-FE-13); otherwise the rest is read, ascending |

A byte operand with -(A7) or (A7)+ moves A7 by 2. An immediate byte is
the low byte of one extension word. Odd branch targets: decision D-28.

Consequence: a pre-instruction exception, BSUN included, always leaves
An, Dn and memory as they were, so that RTE can run the instruction
again.

# Part B: the interface as an MC68020 and an MC68882 show it

This part is for understanding the real pair, and for a build with a
separate FPU on a bus. Nothing in it is needed inside a built-in FPU
except where part C says so.

## B.1 Coprocessor interface registers (CIRs)

CPU space (FC = 7), A19-A16 = `0010`, A15-A13 = coprocessor number,
A12-A5 = 0, A4-A0 = register. Number 001 gives `$00022000` to
`$0002201F` (FPUM 7-1 to 7-8, UM 7-6, 7-7).

| address | register | size | access | notes |
| --- | --- | --- | --- | --- |
| `$00022000` | response | 16 | read | primitives; reading it moves the dialogue on |
| `$00022002` | control | 16 | write | bit 1 exception acknowledge, bit 0 abort |
| `$00022004` | save | 16 | read | starts FSAVE, returns the format word |
| `$00022006` | restore | 16 | read, write | starts FRESTORE, returns the verdict |
| `$00022008` | operation word | 16 | - | not implemented: reads ones, writes ignored |
| `$0002200A` | command | 16 | write | starts a general instruction |
| `$0002200C` | reserved | 16 | - | reads ones |
| `$0002200E` | condition | 16 | write | starts a conditional instruction |
| `$00022010` | operand | 32 | read, write | operands shorter than 4 bytes sit at the top |
| `$00022014` | register select | 16 | read | FMOVEM mask in the upper byte |
| `$00022016` | reserved | 16 | - | reads ones |
| `$00022018` | instruction address | 32 | write | goes to FPIAR |
| `$0002201C` | operand address | 32 | - | not implemented: reads ones, writes ignored |

Reading a write-only register gives ones. A write to a read-only register
is ignored; for register select the manual contradicts itself (E-FE-5).
The MC68881 treats every write to the control register as an abort; the
MC68882 tells abort from acknowledge.

## B.2 Primitives the FPU returns

CA = come again (read the response again after the service), PC = pass
the instruction's address first, DR = direction (1 = FPU to MPU). The FPU
uses 6 of the MPU's 18 primitives (FPUM 7-9 to 7-17).

| primitive | bits 15-0 | used for |
| --- | --- | --- |
| null | `CP00 100I 0000 00FT` | wait, release, condition answer. I = interrupts allowed, F = FPU finished, T = condition true |
| evaluate EA and transfer data | `CPD1 0vvv llll llll` | operands. v = EA class, l = length in bytes |
| transfer single main register | `CPD0 1100 0000 Arrr` | Dn with a dynamic k-factor or list |
| transfer multiple coprocessor registers | `CPD0 0001 llll llll` | FMOVEM, l = 12 |
| take pre-instruction exception | `0P01 1100 vvvv vvvv` | v = vector number |
| take mid-instruction exception | `0P01 1101 vvvv vvvv` | v = vector number |

The post-instruction exception primitive is never used.

EA class `vvv`: 000 control alterable, 001 data alterable, 010 memory
alterable, 011 alterable, 100 control, 101 data, 110 memory, 111 any. The
MPU makes the check, with the class that the FPU sends.

Every value that can appear (FPUM Table 7-7, checked on the page image;
misprinted remarks there: E-FE-6):

| value | meaning |
| --- | --- |
| `$0800`, `$0801` | condition false, true (MPU released) |
| `$0802` | FPU idle, MPU released |
| `$0900`, `$4900` | MPU released while the FPU works; `$4900` asks for the PC |
| `$8900`, `$C900` | wait and read again, interrupts allowed; `$C900` asks for the PC |
| `$1504`, `$1608`, `$160C` | read S, D, X operand, then released (CA = 0, MC68882 only); with PC: `$5504`, `$5608`, `$560C` |
| `$9501`, `$9502`, `$9504` | read B, W, L or S operand, CA = 1; with PC: `$D501`, `$D502`, `$D504` |
| `$9608`, `$960C` | read D, X or P operand, CA = 1; with PC: `$D608`, `$D60C`. `$9608` and `$960C` also load 2 and 3 control registers |
| `$9704` | read FPIAR |
| `$3104`, `$3208`, `$320C` | write S, D, X operand, then released (MC68882 only) |
| `$B101`, `$B102`, `$B104`, `$B208`, `$B20C` | write operand or control registers, CA = 1 |
| `$B304` | write FPIAR |
| `$810C`, `$A10C` | FMOVEM in, out |
| `$8C00`-`$8C07`, `$CC00`-`$CC07` | send Dn; the second set asks for the PC |
| `$1C0B` | undefined command word, vector 11 (E-FE-7) |
| `$1C31`-`$1C36` | pending exception before the new instruction, vectors 49-54 |
| `$5C30` | BSUN, vector 48, passes the PC |
| `$1D0D` | protocol violation, vector 13 (E-FE-8) |
| `$1D31`-`$1D36` | exception in mid-instruction, vectors 49-54 |

**What the MPU does with a null** (UM 7-31 to 7-33): CA = 1: service an
interrupt first if I = 1, then read again. CA = 0 in a general
instruction: end of the dialogue, go on with the next instruction, except
when a trace is pending: then keep reading until F = 1, taking
interrupts in between if I = 1. In a conditional instruction T is the
answer and F does not matter.

## B.3 The dialogues

"Release" = null with CA = 0. "PC" means: the primitive asks for the PC
if any exception other than BSUN is enabled in FPCR. If the FPU cannot
begin at once, every general (opclass 000, 010, 011) and conditional
dialogue starts with `$8900` answers until it can; a pending exception is
then answered with `$1C3x`, and the dialogue is over.

| class | sequence |
| --- | --- |
| register to register, FMOVECR | command; release (+PC) `$0900` or `$4900`; the FPU computes alone |
| `<ea>` to FPn, formats B, W, L, P | command; transfer request with CA = 1 (+PC); EA and operand; response again: `$0900` |
| `<ea>` to FPn, formats S, D, X | command; transfer request with CA = 0 (+PC); EA and operand; no further read |
| FPm to `<ea>` | command; null (+PC) `$8900`/`$C900`, or the request for Dn (+PC) with a dynamic k; nulls `$8900` while converting; transfer request; EA and operand; then `$0802`, or `$1D3x` if the conversion raised an enabled exception. S, D and X on the MC68882 can use CA = 0 and skip the last read, except for a NAN, unnormalised or denormalised source, an S or D result that overflows or underflows, or INEX2 enabled with S or D |
| control registers, both ways | command; one transfer request of 4, 8 or 12 bytes, CA = 1, no PC; `$0802` |
| FMOVEM data registers, both ways | command; request for Dn if dynamic, no PC; transfer-multiple request; MPU reads register select; 12 bytes per register; `$0802` |
| conditional | condition word; nulls while the FPU is busy; pending exceptions one at a time, each ends the instruction; then `$0800`/`$0801`, or `$5C30` |
| FSAVE | MPU reads save: `$01xx` = come again (interrupts allowed), else the format word; then long words through the operand register |
| FRESTORE | MPU writes the format word to restore and reads it back: `$02xx` = refused; else long words through the operand register |

State frame sizes are in FX. FPUM Figures 7-19 and 7-20 have their
drawings exchanged (E-FE-9).

## B.4 Frames the MPU makes

| event | frame | stacked PC | RTE |
| --- | --- | --- | --- |
| pre-instruction exception (pending exception, BSUN, F-line) | `$0`, 8 bytes | first word | runs the instruction again from the start |
| FTRAPcc taken, trace | `$2`, 12 bytes | next instruction | next instruction |
| mid-instruction exception | `$9`, 20 bytes | scan PC | reads the response again and goes on |
| interrupt during a null with CA = 1, or while a trace waits for the FPU | `$9`, the interrupt's vector | scan PC | as above |
| interrupt while FSAVE waits | `$0` | the FSAVE | runs FSAVE again |
| refused format word (FRESTORE) | `$0`, vector 14 | the FRESTORE | runs it again (E-FE-10) |
| protocol violation found by the MPU | `$9`, vector 13 | scan PC | the dialogue is dead |
| bus error on the first access of a dialogue | `$0`, vector 11 | first word | runs the instruction again |
| bus error on a later access | bus error frame | | |

Frame `$9`: `+$00` SR, `+$02` scan PC, `+$06` `$9` and vector offset,
`+$08` address of the first word, `+$0C` internal word, `+$0E` the first
word itself, `+$10` evaluated effective address (UM 6-27, 7-51; FPUM
6-35). The last field means something only if an EA was evaluated
(U-FE-6). This completes the "processor-internal" entry in
`exceptions.md` 5.4.

With M = 1 an interrupt also leaves the throwaway frame, as usual.

## B.5 Protocol violations

All are vector 13. On the MC68882 they are the highest priority, cancel
pending exceptions on acknowledge, and cannot be recovered from.

| found by | cause |
| --- | --- |
| FPU (6-20) | access to command, condition, operand, register select or instruction address when the dialogue does not expect it; PC not passed although asked for |
| FPU (6-20) | operand register read before the FPU is ready: worse, the access is never acknowledged and only an external watchdog ends it |
| FPU (7-20, 10-14) | response read too soon after the last operand write (relevant only to clock ratios) |
| MPU (UM 7-49 to 7-52) | primitive not recognised; EA request in a conditional instruction; a register direct EA with a length other than 1, 2 or 4; an odd immediate longer than 1 byte; a write to an EA that cannot be written; an odd length in a multiple transfer; a service request with CA = 0 in a conditional instruction |

An MC68020 running ordinary instructions with an MC68882 produces none of
these. Only MOVES to CPU space, broken hardware or a damaged state frame
can.

# Part C: what a program can see

The question: the FPU is inside the core, and no CIR access exists. What
must still look the same?

## C.1 Must be reproduced

| no. | effect | why it is visible |
| --- | --- | --- |
| 1 | F-line exceptions exactly as in A.7: vector, frame `$0`, PC at the first word, An unchanged; and *no* exception for the redundant codes, ignored bits and predicates 32-63 | emulators and detection code depend on it |
| 2 | Vector 8 for FSAVE and FRESTORE in user state | operating systems |
| 3 | An arithmetic exception is reported not by the instruction that caused it but by the **next** arithmetic (opclass 000, 010, 011) or conditional instruction, FNOP included: frame `$0`, PC = that next instruction | the stacked PC does not point at the culprit; handlers use FPIAR |
| 4 | FMOVEM, FMOVE of control registers, FSAVE and FRESTORE run with an exception pending and do not report it | every handler begins with them |
| 5 | Exception of FMOVE FPm,`<ea>`: reported in mid-instruction, after the operand is stored and An changed: frame `$9`, PC = next instruction, `+$08` = the FMOVE, `+$0E` = its first word, `+$10` = the destination address | handlers rewrite the stored operand through `+$10` |
| 6 | RTE of such a frame goes on with the next instruction. Today the core gives a format error (D-30): **must change** | every handler for it ends so |
| 7 | BSUN: frame `$0`, PC = the conditional instruction, FPIAR = the same; RTE evaluates the condition again | handlers must change the state or loop |
| 8 | FPIAR is loaded only by opclass 000, 010, 011 **when an exception other than BSUN is enabled**, and by a BSUN exception. Otherwise it keeps its old value. FMOVEM, control moves, FSAVE and FRESTORE never load it | `FMOVE FPIAR,<ea>` |
| 9 | Order of side effects in A.10: nothing changed before a pre-instruction exception; FScc changes An only after the condition is known | restarted instructions |
| 10 | On the MC68882 an exception stays pending until the handler uses FSAVE, sets the flag bit in the frame and uses FRESTORE (or restores a null frame): a handler that only does RTE comes back for ever. The MC68881 forgot it at the acknowledge | handlers; FX has the rules |
| 11 | FSAVE and FRESTORE frames: format word, sizes, memory order, vector 14 for a refused format word | context switches, MC68881/MC68882 detection |
| 12 | Trace (T1): the trace exception waits until the FPU has finished the traced instruction. An exception that it raised is **not** taken before the trace; it stays pending for the next FP instruction. The trace handler sees an idle FPU | debuggers |
| 13 | Trace on change of flow (T0): FBcc and FDBcc count when they branch; FTRAPcc when it traps; general instructions never | debuggers |
| 14 | FTRAPcc: vector 7, frame `$2`; odd branch targets as for Bcc and DBcc (D-28) | |
| 15 | An operand access that faults leaves the instruction able to finish correctly after RTE | virtual memory, probing code |

On 15: the real pair continues at the fault (UM 7-58). This core restarts
the instruction (D-29). A restarted FP instruction must therefore find
the FP registers, FPSR, pending exceptions and An as they were before it
started, and must not report or lose anything twice: U-FE-7.

## C.2 Visible on the real pair, but not dependable

| effect | why a program cannot rely on it | choice open to us |
| --- | --- | --- |
| A pending exception can also arrive in mid-instruction of the *next* instruction (MC68882, when the next one was already accepted and waiting): frame `$9`, An perhaps changed | it depends on timing, and UM 6-26 tells software not to link an exception to one frame type | always report before the next instruction: U-FE-8 |
| Interrupts inside a long FP instruction, with frame `$9` | same | take interrupts at instruction boundaries; costs latency: U-FE-9 |
| Interrupt while a trace waits for the FPU | same | interrupt after the instruction, trace kept as for other instructions |
| Interrupt while FSAVE waits, then FSAVE runs again | only latency | none needed |
| Busy state frames (212 bytes and the format long word, 216 in all) | FSAVE gives one only when it catches the FPU at work | always give idle or null frames: FX decides |
| Concurrency: integer instructions run while the FPU computes | speed only; results, flags and FPIAR are the same | design |

If the FPU runs alongside the integer unit, rows 3, 8, 10 and 12 of C.1
must still hold. If the core waits for each FP instruction, the exception
must nevertheless be *held* for the next FP instruction, not taken at
once.

## C.3 Disappears

- All of B.1 to B.3: the registers, primitives, CA, PF and DR bits.
- Nulls: waiting becomes an internal stall.
- Protocol violations, vector 13: no cause is left. The vector stays
  reserved for them.
- "No coprocessor present", found by a bus error on the first access.
- Response timing and clock ratio rules, operand register alignment.
- The MC68882's CA = 0 shortcut: only speed.

## C.4 Can software reach the CIRs?

Yes, on an MC68020. MOVES with SFC or DFC = 7 and an address from
`$00022000` runs the same CPU space cycles. It is a supervisor
instruction, so user programs cannot.

Uses that the manuals document:

| use | where | needed with a built-in FPU? |
| --- | --- | --- |
| Read the response register in a protocol violation handler, to see what went wrong | FPUM 6-21, with an example; UM 7-55 | no: no such violation |
| Read the save register, without harm, to find out whether an FSAVE or FRESTORE is suspended, before a nested FSAVE that would destroy it | FPUM 7-38 | no: an FSAVE cut short by a fault is simply run again (D-29) |
| Write abort to the control register | FPUM 7-4 | no |
| Warning: an interrupt handler must not read the response register; use FSAVE | FPUM 7-33 | |
| Peripheral use: an MC68000, MC68008 or MC68010 without a coprocessor interface drives the registers with MOVE, chip select decoded in **data** space, usually from an F-line handler | FPUM 7.1, 11-5 | not with an MC68020: it has the interface |
| FPU detection | FPUM 5-14, 5-15 | **uses no CIR**: an FP instruction with an F-line handler that notes the exception, then FSAVE and the size byte of the frame |

So the documented detection methods work with a built-in FPU. What a
program using MOVES to `$00022000` would see is for the owner to fix:
U-FE-10. On the real pair without an FPU it is a bus error.

## C.5 Built in, or separate on an internal bus: the facts

| | built into the core | separate unit with CIRs |
| --- | --- | --- |
| ordinary FP programs | same results possible | same |
| exception handlers as documented | same, if C.1 is met | same |
| frame `$9` | needed for one case only (C.1 row 5) | needed for all cases, RTE must resume a dialogue |
| MOVES to the CIRs | not there, unless added | there |
| protocol violation handlers | never run | can run |
| Coprocessor numbers other than 001 | vector 11, as now | CPU space cycles, then vector 11 |
| cost of a register to register operation | nothing extra | command write and response read |
| cost of a double operand from memory | the memory reads | in addition command, response, and the data again through the operand register |
| extra hardware in the core | decoding, EA checks, exception hold | the MPU side of the interface: 18 primitives, or at least the 6 used |

Nothing that the manuals tell software to do in normal operation,
detection, context switching or exception handling needs the CIRs. The
only documented use by an MC68020 program is diagnosis after a protocol
violation and the test for a suspended FSAVE or FRESTORE, both of which have
no cause in a built-in FPU. The owner decides.

## C.6 Other points

- **RESET instruction:** it asserts the reset line. UM 7-59 advises that
  a coprocessor be reset by the external reset only, not by the
  instruction: U-FE-11.
- **Other coprocessor numbers:** unchanged, decision D-2.
- **Existing decisions that A10 changes:** D-2 (number 001 leaves the
  blanket rule), D-30 (RTE of frame `$9`), and the scope row in
  section 4 of `SPEC.md`. Those that now cover FP instructions too: D-14,
  D-15, D-27, D-28, D-29, D-31, D-32.

# Part D: marks

E-FE-11 to E-FE-19 are disagreements met on the way that the text above
already resolves; they are only listed here.

## D.1 The manuals are silent

**Since 18 December 2026 a real MC68882 has answered most of these** (the probe, two runs). The entries below are kept as they were written, with their suggestions; what holds now is in `FPU_SPEC.md` section 4, which names the entries in its last column, and in [`fpu-chip.md`](fpu-chip.md), which names the cases. Where the text of this part says otherwise, those two win.

| id | question | suggested decision | status |
| --- | --- | --- | --- |
| U-FE-1 | Which operation do the 19 redundant extension codes perform? | No exception (the manual is explicit); the operation as in the last column of A.4. Nothing legitimate uses them, so the cheapest decoder may choose differently. | design |
| U-FE-2 | Control register list 000: "at present as FPIAR" | Do the same, EA class included. | provisional |
| U-FE-3 | FMOVEM with a mode that does not fit the direction or EA | The mode alone gives the order and the list layout; the EA alone gives the addresses; no exception. | provisional |
| U-FE-4 | FMOVEM with bits 10-8 set, or with spare bits set in a dynamic list | Ignore them. | provisional |
| U-FE-5 | FPIAR after an F-line exception on a command word or EA | Unchanged. For a wrong EA class FPUM 6-23 says that no visible FPU register changes, although the transfer request may also ask for the PC; for an undefined command word it follows from `$1C0B` (E-FE-7). | provisional |
| U-FE-6 | Frame `$9`, EA field, when no EA was evaluated | Cannot arise if frame `$9` is used only for FMOVE to `<ea>`. For Dn as destination write zero. | design |
| U-FE-7 | Restart of an FP instruction after a bus error | Commit nothing to the FPU, and put An back, until the last operand access has succeeded. For FMOVEM to registers a partial load followed by a full repeat gives the same end result, unless the EA uses the list register's value: it is not changed, so this is safe. | design |
| U-FE-8 | Pending exception before or inside the next instruction | Always before it: frame `$0`. | design |
| U-FE-9 | Interrupts inside an FP instruction | Only at instruction boundaries; state the worst latency in the design. | design |
| U-FE-10 | MOVES with function code 7 to `$00022000`-`$0002201F` | As any other CPU space address without a responder: bus error. Owner may prefer reads of ones. | design |
| U-FE-11 | Does the RESET instruction reset the FPU? | No; only the external reset does. | provisional |
| U-FE-12 | FMOVECR with an offset that the manual does not list | No exception; value per FI. | provisional |
| U-FE-13 | An after a refused format word in FRESTORE (An)+ | Unchanged, because the stacked PC invites a restart. | provisional |

## D.2 The manuals disagree or misprint

| id | readings | adopted | status |
| --- | --- | --- | --- |
| E-FE-1 | FPUM 4-129: FScc with absolute short and long is reserved, F-line. PRM 4-88 and UM 7-14: data alterable, so both allowed. | allowed: the MPU makes this check, and its manual is the authority | fixed |
| E-FE-2 | FPUM 4-142 and the instruction page 4-76: FMOVEM of control registers starts with `11`. FPUM 4-125 and PRM 8-36: `10`. | `10`; `11` would be FMOVEM of data registers | fixed |
| E-FE-3 | FPUM Fig. 7-12 puts FP0 at the highest address for -(An); Table 4-18's order puts it at the lowest. | lowest, otherwise (An)+ could not reload the registers | fixed |
| E-FE-4 | FPUM 4-129 note 1 can be read as EA first for FScc; UM 7-15 has the condition first. | condition first | fixed |
| E-FE-5 | Writing register select: ignored (FPUM 7-3) or a protocol violation (6-20). | no effect on a built-in FPU | open, not needed |
| E-FE-6 | Remarks in FPUM Table 7-7 that contradict the value beside them: `$0801` (T), `$3104`, `$3208`, `$320C` (PC), `$5C30` (PC). | the values | fixed |
| E-FE-7 | Undefined command word: `$1C0B`, no PC (Table 7-7), or with PC (text of 7.4.2.5). Decides whether FPIAR changes. | `$1C0B`, FPIAR unchanged, see U-FE-5 | provisional |
| E-FE-8 | Protocol violation as pre-instruction (text of 7.4.2.5) or mid-instruction (6.1.12, Table 7-7, UM 7-51). | mid-instruction; not needed | fixed |
| E-FE-9 | Drawings of FPUM Figures 7-19 and 7-20 exchanged. | by content | fixed |
| E-FE-10 | Format error frame: "short bus fault" (UM 6-10) or four words (UM 7-53). | `$0`, decision D-27 | fixed |
| E-FE-11 | FPUM 7.4.2.3: the Dn request serves only FMOVEM and never asks for the PC. Table 4-16 and 7.5.1.3: also the dynamic k-factor, with the PC. | the second: FMOVE.P with a dynamic k loads FPIAR like the static form | fixed |
| E-FE-12 | FRESTORE EA: UM 7-24's wording would admit the immediate mode. FPUM 4-132: control or (An)+. | FPUM | fixed |
| E-FE-13 | FMOVECR's null with CA = 1 (FPUM 4-124) or CA = 0 (`$4900`, 7.5). | CA = 0; not visible | fixed |
| E-FE-14 | FPUM 6-5 leaves FScc out of the instructions that can set BSUN; 7.5.2 includes it. | FScc can | fixed |
| E-FE-15 | FPUM 7.5.4.4 names SNAN where BSUN is meant; 7-24 puts the INEX2 enable in FPSR. | BSUN; FPCR | fixed |
| E-FE-16 | PRM opmodes: FETOXM1 page 5-44 `$0C`, FMOD page 5-71 `$2D`. FPUM, and the PRM's own summary (8-30, 8-33): `$08`, `$21`. | `$08`, `$21` | fixed |
| E-FE-17 | Length of an FP instruction: two to eight words (FPUM 4-120) or one to eight (7-8). | one to eight: FSAVE (An) is one word | fixed |
| E-FE-18 | While an FMOVE out converts, the null has CA = 0, I = 0 (5-13) or CA = 1, I = 1 (6-2, 7-11). | the second; not visible | fixed |
| E-FE-19 | UM Table 7-6 lists the EA classes of the multiple transfer the wrong way round against UM 7-44. | 7-44, which agrees with FPUM 4-126 | fixed |
