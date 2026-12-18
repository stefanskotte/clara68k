# FPU programming model, data formats, rounding and conditions (tag FM)

The MC68882 as a program sees it: registers, operand formats, how every
format becomes an internal number and back, rounding, range control, the
accuracy promised, and the 32 conditional tests. What each instruction
computes is in `fpu-instr.md` (FI), encodings and the coprocessor
dialogue in `fpu-encoding.md` (FE), traps and state frames in
`fpu-exceptions.md` (FX).

Sources: the MC68881/MC68882 User's Manual (FPUM), the Technical Summary
(BR509), the Programmer's Reference Manual (PRM; only what it says of
the 68881/68882). Page numbers are printed ones. The worked examples
were computed for this file with exact rational arithmetic, not taken
from a manual or an implementation, except the seven k-factor examples
named in 8.6. Notation is that of `SPEC.md` section 3. `[inferred]`
marks a conclusion that follows from the stated rules but which no page
states; a conclusion that needs a decision has an id in section 11.

## 1. Registers

| register | size | contents | after reset or a null-state FRESTORE |
| --- | --- | --- | --- |
| FP0-FP7 | 80 bits each | one extended-precision value: sign (bit 79), biased exponent (78-64), mantissa with explicit integer bit (63-0) | positive non-signalling NAN (FPUM 2-1); pattern `$7FFF` / `$FFFFFFFF FFFFFFFF` (U-FM-1) |
| FPCR | 32 bits, 12 implemented | trap enables, rounding precision, rounding mode | `$00000000` (FPUM 2-2) |
| FPSR | 32 bits, 25 implemented | condition codes, quotient, exception status, accrued exceptions | `$00000000` (FPUM 2-4) |
| FPIAR | 32 bits | address of the last instruction that passed its PC (1.5) | `$00000000` (FPUM 2-7) |

The programming model is the same on the 68881 and the 68882 (FPUM 2-1).
FPCR = 0 is the IEEE default: round to nearest, extended precision, no
traps. An idle or busy FRESTORE does not change these registers
directly (FPUM 4-86); FX has the details.

### 1.1 FPCR

| bits | name | meaning |
| --- | --- | --- |
| 31-16 | reserved | read 0, writes ignored (FPUM 2-2) |
| 15 | BSUN | enable: branch or set on unordered |
| 14 | SNAN | enable: signalling NAN |
| 13 | OPERR | enable: operand error |
| 12 | OVFL | enable: overflow |
| 11 | UNFL | enable: underflow |
| 10 | DZ | enable: divide by zero |
| 9 | INEX2 | enable: inexact operation |
| 8 | INEX1 | enable: inexact decimal input |
| 7-6 | PREC | rounding precision: `00` extended, `01` single, `10` double, `11` undefined and reserved (U-FM-2) |
| 5-4 | RND | rounding mode: `00` RN nearest, `01` RZ toward zero, `10` RM toward minus infinity, `11` RP toward plus infinity |
| 3-0 | reserved | 0; read 0, writes ignored (FPUM 2-3, 4-68) |

Enable bits are in order of trap priority, highest at the left. Enabling
a class after an exception of that class has happened does not cause a
trap for it, whatever EXC holds (FPUM 2-2).

### 1.2 FPSR

| bits | byte | name | meaning |
| --- | --- | --- | --- |
| 31-28 | FPCC | - | 0 (U-FM-3) |
| 27 | FPCC | N | result is negative (sign bit, also for zero, infinity and NAN) |
| 26 | FPCC | Z | result is zero |
| 25 | FPCC | I | result is infinity |
| 24 | FPCC | NAN | result is a NAN, or the comparison was unordered |
| 23 | quotient | S | sign of the quotient |
| 22-16 | quotient | Q | seven least significant bits of the quotient's magnitude |
| 15 | EXC | BSUN | as FPCR bit 15 |
| 14 | EXC | SNAN | |
| 13 | EXC | OPERR | |
| 12 | EXC | OVFL | |
| 11 | EXC | UNFL | |
| 10 | EXC | DZ | |
| 9 | EXC | INEX2 | |
| 8 | EXC | INEX1 | |
| 7 | AEXC | IOP | invalid operation |
| 6 | AEXC | OVFL | overflow |
| 5 | AEXC | UNFL | underflow with loss of accuracy |
| 4 | AEXC | DZ | divide by zero |
| 3 | AEXC | INEX | inexact |
| 2-0 | AEXC | - | 0 (U-FM-3) |

All fields were checked on the page images of FPUM 1-4, 2-2 to 2-7 and
BR509 pages 3 and 4; the three agree.

Writing FPSR replaces every implemented bit. It does not accrue EXC into
AEXC `[inferred]` and never causes a trap, whatever is written to EXC
and whatever ENABLE holds (FPUM 2-6, 4-68).

### 1.3 Which instruction changes which byte

| instruction class | FPCC | quotient | EXC | AEXC | FPIAR |
| --- | --- | --- | --- | --- | --- |
| Arithmetic and transcendental to FPn, FMOVE to FPn, FMOVECR | set from the result | - | cleared at the start, then set | ORed (1.4) | loaded if 1.5 says so |
| FMOD, FREM | set | **loaded** | same | same | same |
| FCMP, FTST | set (no result is stored) | - | same | same | same |
| FMOVE FPm to memory or Dn | **not changed** | - | same | same | same |
| FBcc, FScc, FDBcc, FTRAPcc (and FNOP, which is FBF) | - | - | only BSUN can be set; **the other bits keep their old values** | only IOP can be set | only when the BSUN trap is taken |
| FMOVEM of data registers | - | - | - | - | - |
| FMOVE/FMOVEM of control registers | only if FPSR is the destination: all bytes replaced | same | same | same | only if FPIAR is the destination |
| FSAVE; FRESTORE idle or busy | - | - | - | - | - |
| FRESTORE null; hardware reset | 0 | 0 | 0 | 0 | 0 |

(FPUM 2-4 to 2-7, 4-28, 4-60, 4-64, 4-68, 4-72, 4-76, 4-84.)

- The EXC byte therefore describes the most recent operation that can
  raise an arithmetic exception, plus BSUN. No page says a conditional
  instruction clears BSUN when it does not raise it (U-FM-4).
- The quotient byte stays until FPSR is written, until reset, or until
  the next FMOD or FREM (FPUM 2-5; E-FM-1). Its sign is the exclusive OR
  of the operand signs. Its value after an invalid FMOD or FREM, or one
  with a NAN operand, is not given (U-FM-5).

### 1.4 From EXC to AEXC

At the end of each operation that affects AEXC, with the EXC bits that
operation has left (FPUM 2-7, 6-19, checked on the image):

| AEXC bit | is ORed with |
| --- | --- |
| IOP | BSUN or SNAN or OPERR |
| OVFL | OVFL |
| UNFL | UNFL **and** INEX2 |
| DZ | DZ |
| INEX | INEX1 or INEX2 or **OVFL** |

The bits are sticky: only a write to FPSR, reset or a null restore
clears them. They neither cause nor prevent a trap. Consequences:

- A tiny but exact result sets EXC.UNFL and leaves AEXC.UNFL alone. The
  trap looks at EXC.UNFL, so it is taken for exact tiny results too.
- An overflow whose mantissa needed no rounding leaves EXC.INEX2 clear
  but sets AEXC.INEX. The inexact trap rule for this case is FX's.
- PRM 1-7 omits BSUN from the IOP equation (E-FM-2).

### 1.5 FPIAR

- It is loaded with the logical address of the first word of a
  floating-point instruction, before that instruction executes. The
  instructions are those that can raise an arithmetic exception:
  everything to FPn, FMOVECR, FCMP, FTST, FMOVE FPm to memory or Dn.
- It is loaded **only if at least one of the enables SNAN, OPERR, OVFL,
  UNFL, DZ, INEX2, INEX1 (FPCR bits 14-8) is set** at that time (FPUM
  2-7, 4-123, 4-124, 7-10). With all seven clear it keeps its old value;
  BSUN alone does not count. A program can see this (U-FM-6). PRM 1-8
  leaves the condition out.
- A conditional instruction loads it only when it takes the BSUN trap
  (FPUM 7-7, 7-10).
- FMOVE and FMOVEM of control or data registers do not load it, so a
  handler can read it first (FPUM 2-7).
- The 68882 has a register per pipeline stage, and FPIAR is that of the
  arithmetic stage (FPUM 7-7). What matters to software: when an
  exception is reported, FPIAR is the address of the instruction that
  caused it, not of a later one already accepted.

## 2. Integer formats B, W, L

Two's complement, 8, 16 and 32 bits, most significant byte at the lowest
address (FPUM 3-1). In a data register the operand is in the low byte,
word or the whole register.

| format | range |
| --- | --- |
| B | -128 to +127 |
| W | -32,768 to +32,767 |
| L | -2,147,483,648 to +2,147,483,647 |

Input to extended is always exact. Integer zero becomes +0. Examples:

| integer | extended (memory image) |
| --- | --- |
| B `$64` = 100 | `$4005 0000 C8000000 00000000` |
| B `$FF` = -1 | `$BFFF 0000 80000000 00000000` |
| L `$80000000` = -2^31 | `$C01E 0000 80000000 00000000` |

Output is in section 7.1.

## 3. Binary real formats S, D, X

### 3.1 Layout

Most significant byte at the lowest address.

| | S | D | X |
| --- | --- | --- | --- |
| size in memory | 4 bytes | 8 bytes | 12 bytes |
| sign s | 31 | 63 | 95 |
| biased exponent e | 30-23 (8) | 62-52 (11) | 94-80 (15) |
| unused | none | none | 79-64: **ignored on input, zero on output** |
| integer bit j | implied | implied | 63, explicit |
| fraction f | 22-0 (23) | 51-0 (52) | 62-0 (63) |
| bias | 127 (`$7F`) | 1023 (`$3FF`) | 16383 (`$3FFF`) |
| maximum exponent | `$FF` | `$7FF` | `$7FFF` |
| precision in bits | 24 | 53 | 64 |

X in memory by bytes: bytes 0-1 sign and exponent, bytes 2-3 unused,
bytes 4-11 mantissa. A data register holds the same without bytes 2-3.
X needs memory; so do D and P. Only B, W, L and S can use a data
register (encodings: FE).

### 3.2 Values

S and D (FPUM 3-9, 3-10):

| e | f | type | value |
| --- | --- | --- | --- |
| 0 | 0 | zero | signed 0 |
| 0 | not 0 | denormalized | S: (-1)^s x 2^-126 x 0.f; D: (-1)^s x 2^-1022 x 0.f |
| between | any | normalized | (-1)^s x 2^(e-bias) x 1.f |
| maximum | 0 | infinity | signed |
| maximum | not 0 | NAN | quiet if the top bit of f is 1, signalling if 0 |

X (FPUM 3-3 to 3-5, 3-11):

| e | j | f | type | value and treatment |
| --- | --- | --- | --- | --- |
| 0 | 0 | 0 | zero | signed 0 |
| 0 | 0 | not 0 | denormalized | (-1)^s x **2^-16383** x 0.f |
| 0 | 1 | any | **normalized** | (-1)^s x 2^-16383 x 1.f. An ordinary number, the smallest exponent |
| 1 to `$7FFE` | 1 | any | normalized | (-1)^s x 2^(e-16383) x 1.f |
| 1 to `$7FFE` | 0 | not 0 | unnormalized | (-1)^s x 2^(e-16383) x 0.f; see 3.4 |
| 1 to `$7FFE` | 0 | 0 | unnormalized zero | signed 0; see 3.4 |
| `$7FFF` | either | 0 | infinity | j is a don't care |
| `$7FFF` | either | not 0 | NAN | j is a don't care; quiet if bit 62 is 1, signalling if 0 |

**Trap for the designer and the tester.** The weight of the mantissa at
e = 0 is 2^-16383, the same formula as for other exponents. The 80-bit
format of the x87 family uses 2^-16382 at e = 0 `[GK]`, so the same bits
mean half as much here, the smallest normalized number is half as big,
and a reference model made for x87 is wrong at the bottom of the range.

### 3.3 Ranges

| | pattern | exact | about |
| --- | --- | --- | --- |
| S largest | `$7F7FFFFF` | (2 - 2^-23) x 2^127 | 3.4028235E+38 |
| S smallest normalized | `$00800000` | 2^-126 | 1.1754944E-38 |
| S largest denormalized | `$007FFFFF` | (1 - 2^-23) x 2^-126 | 1.1754942E-38 |
| S smallest denormalized | `$00000001` | 2^-149 | 1.4012985E-45 |
| D largest | `$7FEFFFFF FFFFFFFF` | (2 - 2^-52) x 2^1023 | 1.7976931E+308 |
| D smallest normalized | `$00100000 00000000` | 2^-1022 | 2.2250739E-308 |
| D smallest denormalized | `$00000000 00000001` | 2^-1074 | 4.9406565E-324 |
| X largest | `$7FFE 0000 FFFFFFFF FFFFFFFF` | (2 - 2^-63) x 2^16383 | 1.1897315E+4932 |
| X smallest normalized | `$0000 0000 80000000 00000000` | 2^-16383 | 1.6810516E-4932 |
| X largest denormalized | `$0000 0000 7FFFFFFF FFFFFFFF` | (1 - 2^-63) x 2^-16383 | 1.6810516E-4932 |
| X smallest denormalized | `$0000 0000 00000000 00000001` | 2^-16446 | 1.8225998E-4951 |

Several approximate ranges printed in the manuals are wrong (E-FM-3,
E-FM-4). The table is computed from the formats.

Examples, round to nearest:

| value | S | D | X |
| --- | --- | --- | --- |
| 1 | `$3F800000` | `$3FF00000 00000000` | `$3FFF 0000 80000000 00000000` |
| -2 | `$C0000000` | `$C0000000 00000000` | `$C000 0000 80000000 00000000` |
| -0.75 | `$BF400000` | `$BFE80000 00000000` | `$BFFE 0000 C0000000 00000000` |
| 100 | `$42C80000` | `$40590000 00000000` | `$4005 0000 C8000000 00000000` |
| 0.1 | `$3DCCCCCD` | `$3FB99999 9999999A` | `$3FFB 0000 CCCCCCCC CCCCCCCD` |
| pi | `$40490FDB` | `$400921FB 54442D18` | `$4000 0000 C90FDAA2 2168C235` |

### 3.4 Input: every operand becomes extended first

| source | becomes | exact |
| --- | --- | --- |
| B, W, L, S, D | extended, normalized; an S or D denormalized number is an ordinary normalized number in extended | always |
| X normalized | itself | yes |
| X denormalized | normalized internally (exponent below the format's minimum, the 17-bit exponent holds it); denormalized again when stored | yes |
| X unnormalized, not zero | shifted left until j = 1; if the exponent would fall below 0 it ends as a denormalized number | yes |
| X unnormalized zero | true zero, e = 0; the sign is kept (U-FM-7) | yes |
| infinity | infinity; on a store to FPn the mantissa is written as zero (U-FM-8) | yes |
| NAN | section 4 | S and D widen without loss |
| P | section 8; rounded to extended | not always, INEX1 |

- The rule covers memory operands and FP register sources alike. The
  only way to have an unnormalized number or a signalling NAN in a
  register is FMOVEM, which copies 80 bits untouched in both directions
  (FPUM 1-12, 4-72, 6-7). FMOVEM out writes bits 79-64 as zero.
- No operation ever produces an unnormalized number (FPUM 3-4, 3-8).

| X operand | value | as stored by FMOVE.X to FPn, extended precision |
| --- | --- | --- |
| `$4005 0000 19000000 00000000` (unnormalized) | 12.5 | `$4002` / `$C8000000 00000000` |
| `$0001 0000 20000000 00000000` (unnormalized) | 2^-16384 | `$0000` / `$40000000 00000000`, EXC.UNFL set, INEX2 clear |
| `$4005 1234 80000000 00000000` | 64 | `$4005` / `$80000000 00000000` (bits 79-64 ignored) |

## 4. NANs

### 4.1 Kinds and patterns

| | S | D | X |
| --- | --- | --- | --- |
| quiet/signalling bit (1 = quiet) | 22 | 51 | 62 |
| NAN the FPU creates (magnitude) | `$7FFFFFFF` | `$7FFFFFFF FFFFFFFF` | `$7FFF 0000 FFFFFFFF FFFFFFFF` |

The FPU creates a NAN only for an operand error with an FPn destination
(list: FI). All its mantissa bits are ones, j included (FPUM 3-6, 3-11,
6-8). The sign is not given (U-FM-9). It never creates a signalling NAN.

### 4.2 Which NAN comes out

For an operation to FPn with the SNAN trap disabled (FPUM 4-13, 4-14,
PRM 3-22). "Quieted" means bit 62 set to 1 and nothing else changed.

| source | destination FPn (two-operand instructions) | result | EXC.SNAN |
| --- | --- | --- | --- |
| quiet | not a NAN, or one-operand instruction | source NAN | 0 |
| signalling | not a NAN, or one-operand instruction | source NAN quieted | 1 |
| not a NAN | quiet | destination NAN | 0 |
| not a NAN | signalling | destination NAN quieted | 1 |
| quiet | quiet | **destination** NAN | 0 |
| signalling | quiet | destination NAN | 1 |
| quiet | signalling | destination NAN quieted | 1 |
| signalling | signalling | destination NAN quieted | 1 |

- A NAN operand settles the result before any other special case: no
  OPERR or DZ is raised for the same instruction. INEX1 can accompany it
  when the other operand is an inexact packed number.
- FPCC becomes NAN = 1, Z = I = 0, N = sign of the NAN delivered.
- With the SNAN trap enabled and an FPn destination, FPn is not
  modified. With a memory or Dn destination the result is written first
  and then the trap is taken (FPUM 6-7). FX has the rest.
- Whether a NAN that passes through is cut to 24 or 53 mantissa bits
  under single or double rounding precision is not stated (U-FM-10).

### 4.3 Widening and narrowing

| conversion | rule |
| --- | --- |
| S to X | s; e = `$7FFF`; f (23 bits) to bits 62-40; bits 39-0 zero; j = 1 (U-FM-11) |
| D to X | s; e = `$7FFF`; f (52 bits) to bits 62-11; bits 10-0 zero; j = 1 (U-FM-11) |
| P to X | 64 fraction bits copied to the mantissa unchanged (8.3) |
| X to S | quieted; s; e = `$FF`; f = bits 62-40, the rest cut off |
| X to D | quieted; s; e = `$7FF`; f = bits 62-11, the rest cut off |
| X to X (FMOVE out) | quieted, all other bits kept |
| X to P | quieted; `SE` = `YY` = ones, exponent `$FFF`, mantissa copied to the 64 fraction bits |
| X to B, W, L | quieted; the top 8, 16 or 32 bits of the mantissa, j first |

Cutting a NAN is not rounding: it does not set INEX2 `[inferred]`. A
narrowed NAN cannot turn into an infinity because its quiet bit is 1.

| register or operand | operation | result |
| --- | --- | --- |
| `$7FFF` / `$81234567 89ABCDEF` (signalling) | FMOVE.X to memory | `$7FFF 0000 C1234567 89ABCDEF`, SNAN |
| same | FMOVE.S to memory | `$7FC12345`, SNAN |
| same | FMOVE.D to memory | `$7FF82468 ACF13579`, SNAN |
| same | FMOVE.W to memory | `$C123`, SNAN |
| S operand `$7F812345` (signalling) | FMOVE.S to FPn | `$7FFF` / `$C1234500 00000000`, SNAN |
| `$7FFF` / `$FFFFFFFF FFFFFFFF` | FMOVE.B to memory | `$FF`, OPERR |

## 5. Intermediate result and rounding

### 5.1 Intermediate format

Checked on FPUM 3-7 and 6-15.

| field | width | note |
| --- | --- | --- |
| sign | 1 | |
| exponent | 17 bits, two's complement, unbiased | no product or quotient of two extended numbers can exceed it |
| overflow bit | 1 | catches the carry out of rounding; not counted in the "67-bit mantissa" |
| integer bit | 1 | |
| fraction | 63 | |
| guard, round | 1 + 1 | exact |
| sticky | 1 | OR of every bit of the infinitely precise result to the right of round |

The result behaves as if it had been computed to infinite precision and
then rounded once. FPUM 4-6, 6-15: this holds for all the arithmetic
operations, not for the transcendental ones.

### 5.2 Where rounding happens

| destination | precision used | mode used |
| --- | --- | --- |
| FPn | FPCR PREC | FPCR RND |
| FPn, FSGLMUL and FSGLDIV | single mantissa, extended exponent range; PREC ignored | FPCR RND |
| memory or Dn, S / D / X | the destination format; PREC ignored | FPCR RND |
| memory or Dn, B / W / L | integer boundary | FPCR RND |
| memory, P | the decimal digit the k-factor selects | FPCR RND |
| P source, conversion to extended | always extended; PREC ignored (FPUM 6-17) | FPCR RND |

Bit positions in the mantissa, j = bit 63:

| precision | last bit kept (L) | guard | round | sticky is the OR of |
| --- | --- | --- | --- | --- |
| extended | 0 | G | R | S |
| double | 11 | 10 | 9 | 8-0, G, R, S |
| single | 40 | 39 | 38 | 37-0, G, R, S |

Mantissa bits below L are zero in the stored result.

### 5.3 The four modes

"Inexact" is guard or round or sticky = 1. It sets INEX2 in every mode
(INEX1 instead for the conversion of a P source). If exact, nothing
changes. If inexact (FPUM 6-14 to 6-16):

| mode | add 1 to L when |
| --- | --- |
| RN | guard = 1 and (round or sticky or L) = 1; so a tie goes to even |
| RZ | never |
| RM | the result is negative |
| RP | the result is positive |

If the addition carries out of the integer bit, the mantissa is shifted
right by one and the exponent goes up by one.

Example: 1/10 and -1/10 delivered to FPn (biased exponent `$3FFB` or
`$BFFB` in each case; mantissas only, INEX2 set in all):

| PREC | RN | RZ | +0.1 RM | +0.1 RP | -0.1 RM | -0.1 RP |
| --- | --- | --- | --- | --- | --- | --- |
| S | `CCCCCD00 00000000` | `CCCCCC00 00000000` | `CCCCCC00 ...` | `CCCCCD00 ...` | `CCCCCD00 ...` | `CCCCCC00 ...` |
| D | `CCCCCCCC CCCCD000` | `CCCCCCCC CCCCC800` | `...C800` | `...D000` | `...D000` | `...C800` |
| X | `CCCCCCCC CCCCCCCD` | `CCCCCCCC CCCCCCCC` | `...CCCC` | `...CCCD` | `...CCCD` | `...CCCC` |

### 5.4 Double rounding

- An arithmetic result going to FPn is rounded once, straight from the
  intermediate result to PREC. With PREC = single or double the result
  is what a machine with only that format would give (FPUM 2-4).
- Computing with PREC = extended and then storing to S or D rounds
  twice, and can differ (FPUM 2-4; PRM 3-23 says otherwise, E-FM-5).
  Example: 1 + 2^-24 + 2^-70, RN. Directly to single: `$3F800001`.
  Through extended: `$3FFF` / `$80000080 00000000`, then a tie to even,
  `$3F800000`.
- A P source is rounded to extended (INEX1) and the operation's result
  is rounded again to PREC (INEX2). With FMOVE.P and PREC below extended
  that is a true double rounding. See also U-FM-12.
- A denormalized result is shifted first, keeping the sticky bit, and
  rounded once at the denormalized position (FPUM 6-11).

## 6. Range control

### 6.1 Order of the checks and thresholds

At the end of an operation (FPUM 4-14, 4-15, 6-9 to 6-11): (1) underflow
check on the unrounded intermediate result, (2) denormalize if needed,
(3) round, (4) overflow check on the rounded result. Let E be the
unbiased exponent of the normalized intermediate result.

| range in force | UNFL when, before rounding | OVFL when, after rounding | grid of denormalized results |
| --- | --- | --- | --- |
| single | E <= -127 | E >= 128 | multiples of 2^-149 |
| double | E <= -1023 | E >= 1024 | multiples of 2^-1074 |
| extended | **E <= -16384** | E >= 16384 | multiples of 2^-16446 |

- The general text says "less than or equal to the minimum exponent
  value", which is biased exponent 0. For S and D that is right. For X a
  footnote on FPUM 6-11 excepts biased exponent 0, because `$0000` with
  j = 1 is a normalized number (U-FM-13).
- The range in force is that of PREC for FPn destinations, extended for
  FSGLMUL and FSGLDIV, and the destination format for stores.
- Tininess is detected **before** rounding: a result just under 2^-126
  that rounds up to 2^-126 still sets UNFL.
- Zero, infinity and NAN results never set UNFL or OVFL.

### 6.2 Underflow results

EXC.UNFL is set whenever the result is tiny, exact or not. The delivered
value is the denormalized value rounded in the current mode. When every
significant bit has been shifted out (FPUM 6-11):

| mode | positive | negative |
| --- | --- | --- |
| RN, RZ | +0 | -0 |
| RM | +0 | smallest denormalized, negative |
| RP | smallest denormalized, positive | -0 |

(RN gives zero here because the value is then below half of the smallest
denormalized number; nearer ones round by 5.3.) INEX2 is set if bits
were lost.

A register has only extended patterns. A result denormalized for single
or double range is an ordinary extended number; it is stored normalized
(U-FM-14).

| value, RN unless said | destination | delivered | UNFL | INEX2 | AEXC.UNFL |
| --- | --- | --- | --- | --- | --- |
| 2^-130 | S in memory | `$00080000` | 1 | 0 | - |
| 2^-130 | FPn, PREC = S | `$3F7D` / `$80000000 00000000` | 1 | 0 | - |
| 2^-126 x (1 - 2^-30) | S in memory | `$00800000` | 1 | 1 | set |
| same, RZ | S in memory | `$007FFFFF` | 1 | 1 | set |
| 3 x 2^-151 | S in memory | `$00000001` | 1 | 1 | set |
| 2^-16384 | FPn, PREC = X | `$0000` / `$40000000 00000000` | 1 | 0 | - |
| 1.5 x 2^-16383 | FPn, PREC = X | `$0000` / `$C0000000 00000000` | 0 | 0 | - |

Smallest denormalized magnitude as stored in a register: single `$3F6A`
/ `$80000000 00000000`, double `$3BCD` / `$80000000 00000000`, extended
`$0000` / `$00000000 00000001`.

### 6.3 Overflow results

| mode | positive | negative |
| --- | --- | --- |
| RN | +infinity | -infinity |
| RZ | +largest | -largest |
| RM | +largest | -infinity |
| RP | +infinity | -largest |

"Largest" is the largest number of the range in force:

| range | in a register | in memory |
| --- | --- | --- |
| single | `$407E` / `$FFFFFF00 00000000` | `$7F7FFFFF` |
| double | `$43FE` / `$FFFFFFFF FFFFF800` | `$7FEFFFFF FFFFFFFF` |
| extended, also FSGLMUL and FSGLDIV (FPUM 4-15) | `$7FFE` / `$FFFFFFFF FFFFFFFF` | - |

Infinity in a register is `$7FFF` / `$00000000 00000000`, in every
precision. INEX2 is set only if the rounding lost bits: 2^200 under
single precision gives OVFL without INEX2, and AEXC gets both OVFL and
INEX. The same result is stored whether or not a trap is enabled (FPUM
6-9, 6-12). FPUM 6-16 prints a wrong exponent for the largest single
number (E-FM-6).

Example: 2^128 - 2^103, halfway between the largest single and 2^128,
stored as S: RN `$7F800000`, OVFL and INEX2; RZ `$7F7FFFFF`, INEX2 only.

### 6.4 FSGLMUL and FSGLDIV

Mantissa rounded to 24 bits (the manual says 23 in one place, E-FM-7),
exponent range extended, PREC ignored, RND used. On overflow or
underflow the delivered number has a full extended mantissa (FPUM 4-15):
"largest" is all 64 ones. How a partly denormalized result is rounded is
not stated (U-FM-15). Operand treatment: FI.

### 6.5 Intermediate exponent kept for a trap handler

FX owns the state frame. The exponent arithmetic belongs here. For an
FPn destination the exceptional operand's 15-bit exponent is the low 15
bits of:

| case | field | range given | special |
| --- | --- | --- | --- |
| overflow | E + `$3FFF` - `$6000` | `$1FFF` (E = `$4000`) to `$7FFF` (E = `$A000`) | `$0000` if E > `$A000` |
| underflow | E + `$3FFF` + `$6000` | `$5FFF` (E = -`$4000`) down to `$0000` | `$0000` if E <= `$16001` as a 17-bit number (-40,959) |

(FPUM 6-10, 6-12, checked on the images.) The manual's recipe for
getting E back (sign-extend the field, subtract the bias) does not work
over the whole range (E-FM-8).

## 7. Output conversions

FMOVE FPm to memory or Dn. The source is normalized first. FPCC is not
changed.

### 7.1 To B, W, L

| source | result | EXC |
| --- | --- | --- |
| in range after rounding to an integer in mode RND | the integer | INEX2 if a fraction was lost |
| out of range after rounding | largest positive or most negative integer of the size | OPERR; INEX2: U-FM-16 |
| infinity | the same limits, by sign | OPERR |
| zero of either sign | 0 | - |
| quiet NAN | top 8, 16 or 32 mantissa bits | OPERR (E-FM-9) |
| signalling NAN | same, after setting bit 62 | SNAN |

The range test comes after rounding (FPUM 4-64). A magnitude below 1
never sets UNFL; it gives 0, or 1 / -1 in the directed modes (E-FM-10).

Byte examples, integer stored:

| value | RN | RZ | RM | RP |
| --- | --- | --- | --- | --- |
| 2.5 | 2 | 2 | 2 | 3 |
| 3.5 | 4 | 3 | 3 | 4 |
| -2.5 | -2 | -2 | -3 | -2 |
| 0.1 | 0 | 0 | 0 | 1 |
| -0.1 | 0 | 0 | -1 | 0 |
| 127.5 | `$7F` + OPERR | 127 | 127 | `$7F` + OPERR |
| 127.49 | 127 | 127 | 127 | `$7F` + OPERR |
| -128.5 | -128 | -128 | `$80` + OPERR | -128 |
| -128.51 | `$80` + OPERR | -128 | `$80` + OPERR | -128 |

### 7.2 To S, D, X

| source | result | EXC |
| --- | --- | --- |
| number | rounded to the format (5.2), with the format's range control (section 6) | INEX2, UNFL, OVFL as they apply |
| zero, infinity | same type, same sign | - |
| NAN | 4.3 | SNAN if it was signalling |

OPERR never occurs. A store to X is exact and cannot overflow; a
denormalized register stored as X sets UNFL by the rule of 6.1
(U-FM-17). Infinity stored as X has a zero mantissa.

### 7.3 FMOVE to FPn: what can be inexact

A dot marks source formats whose conversion plus rounding to PREC can be
inexact (FPUM 4-62, image; PRM 5-74 agrees in number of dots per row):

| PREC | B | W | L | S | D | X | P |
| --- | --- | --- | --- | --- | --- | --- | --- |
| single | | | o | | o | o | o |
| double | | | | | | o | o |
| extended | | | | | | | o |

Example: L `$7FFFFFFF` under PREC = single, RN: `$401E` / `$80000000
00000000`, INEX2. Overflow and underflow of such moves: U-FM-12.

## 8. Packed decimal real (P)

### 8.1 Layout

Twelve bytes, memory only, most significant byte first (image of FPUM
3-12). Value: (-1)^SM x d16.d15 d14 ... d0 x 10^(+/- exponent).

| bits | byte | field |
| --- | --- | --- |
| 95 | 0 | SM, sign of the mantissa |
| 94 | 0 | SE, sign of the exponent, 1 = negative |
| 93-92 | 0 | YY: both 1 only for infinity and NAN; written 0 and ignored otherwise |
| 91-88 | 0 | EXP2, hundreds |
| 87-84 | 1 | EXP1, tens |
| 83-80 | 1 | EXP0, units |
| 79-76 | 2 | EXP3, thousands: written by some output conversions, ignored on input |
| 75-68 | 2-3 | unused: written 0, ignored on input |
| 67-64 | 3 | d16, the integer digit; the decimal point follows it |
| 63-0 | 4-11 | d15 (bits 63-60) to d0 (bits 3-0), the fraction |

PRM 1-16 draws the same format with wrong labels (E-FM-11).

### 8.2 Data types

| type | bits 94-80 | d16 | d15-d0 |
| --- | --- | --- | --- |
| infinity | all ones (`SE` 1, `YY` 11, exponent `$FFF`) | ignored | zero |
| NAN | all ones | ignored | not zero; bit 62 = 1 quiet, 0 signalling; bit 63 is a don't care |
| zero | anything else; the exponent may hold any digits | 0 | zero |
| number | anything else | all 17 digits not all zero | |

Infinity and NAN are recognised by all 15 bits 94-80 being ones; any
other pattern is decimal (U-FM-18). There are no denormalized packed
numbers. For number and zero, SE and the digits are used, YY is not.

### 8.3 Input

- Zero: true zero with sign SM, whatever the exponent digits are.
- NAN: sign SM, exponent `$7FFF`, mantissa = bits 63-0 as they are; no
  conversion. Then 4.2 applies. A fraction with only bit 63 set has no
  fraction bits left as an extended value (U-FM-19).
- Number: converted and rounded **to extended** in mode RND. INEX1 is
  set if that is not exact. It can neither overflow nor underflow, and
  always gives a normalized number (FPUM 3-12).
- Digits `$A` to `$F` are not detected. They count as 10 to 15 at their
  decimal place (U-FM-18). The result is repeatable.

Examples (RN):

| packed | decimal | extended | INEX1 |
| --- | --- | --- | --- |
| `$00000001 00000000 00000000` | 1 | `$3FFF 0000 80000000 00000000` | 0 |
| `$00000001 50000000 00000000` | 1.5 | `$3FFF 0000 C0000000 00000000` | 0 |
| `$40010007 00000000 00000000` | 7E-1 | `$3FFE 0000 B3333333 33333333` | 1 |
| `$80240006 02300000 00000000` | -6.023E+24 | `$C051 0000 9F6D6F7E ED4B18CC` | 0 |
| `$00270001 00000000 00000000` | 1E+27 | `$4058 0000 CECB8F27 F4200F3A` | 0 |
| `$00280001 00000000 00000000` | 1E+28 | `$405C 0000 813F3978 F8940984` | 1 |
| `$09990009 99999999 99999999` | largest | `$4CF8 0000 F38DB1F9 DD3DAB56` | 1 |
| `$49990001 00000000 00000000` | 1E-999 | `$3308 0000 A82D35EA D2C59981` | 1 |
| `$0000000A 00000000 00000000` | digit `$A` | `$4002 0000 A0000000 00000000` (10) | 0 |
| `$0FFF0001 00000000 00000000` | exponent digits `$FFF` = 1665 | `$559A 0000 80EA4726 CF1AFD39` | 1 |
| `$7FFF0000 00000000 00000000` | +infinity | `$7FFF 0000 00000000 00000000` | 0 |

The values are the correctly rounded ones. Whether a real chip gives the
last bit the same way outside the range of 9.3 is not known (U-FM-20).

### 8.4 The k-factor

A 7-bit two's complement number that chooses the number of digits of an
output conversion (FPUM 4-64 to 4-67, 4-124, 4-141).

| k | meaning |
| --- | --- |
| -64 to 0 | -k digits to the right of the decimal point **of the number written without exponent** (FORTRAN F) |
| +1 to +17 | k significant digits in all (FORTRAN E) |
| +18 to +63 | OPERR is set and the conversion is done as for k = +17 |

| form | destination format code | extension field, 7 bits |
| --- | --- | --- |
| static | `011` | k itself |
| dynamic | `111` | `rrr0000`, rrr = data register; k is the low 7 bits of Dn, bits 31-7 are ignored |

The two forms give the same string for the same k.

### 8.5 Output

| source | string | EXC |
| --- | --- | --- |
| zero | SM = sign, everything else 0 | - (U-FM-21) |
| infinity | SM, bits 94-80 ones, the rest 0 | - |
| NAN | SM, bits 94-80 ones, bits 79-64 zero, bits 63-0 = mantissa with bit 62 set | SNAN if it was signalling |
| number | below | INEX2, OPERR |

For infinity and NAN k has no effect on the string; whether k > 17 sets
OPERR there is not said (U-FM-22).

For a number x with decimal exponent t, 10^t <= |x| < 10^(t+1):

1. Digits wanted: n = k if k > 0, else n = t + 1 - k.
2. n is held between 1 and 17 (U-FM-23, U-FM-24).
3. |x| is rounded to n significant digits in mode RND, the sign counting
   for RM and RP. If it rounds up to 10^(t+1), the digits become
   1000... and t goes up by 1.
4. Digits go to d16, d15, ... from the left; the rest are 0. d16 is never
   0 for a nonzero number.
5. SE and EXP2-EXP0 give t. If |t| > 999 after rounding, OPERR is set,
   EXP2-EXP0 hold the three low digits and EXP3 the thousands digit;
   otherwise EXP3 is 0.
6. INEX2 is set if the string is not exactly x.

OVFL and UNFL are never set, INEX1 is cleared. Both a too-large and a
too-small number are OPERR when the exponent needs four digits (FPUM
6-8, 6-11). An OPERR string is complete and correct, but **reading it
back loses EXP3**: 1E+1234 comes back as 1E+234.

### 8.6 Examples

x = 12345.678765 held as `$400C` / `$C0E6B70E 2C12AD82` (the nearest
extended number, above the decimal value by 2.8E-16), RN. The rows
k = -5, -3, -1, 0, 1, 3, 5 use the operand and the values of the table on
FPUM 4-67; the strings were recomputed and agree. INEX2 is set in all.

| k | n | packed string | reads as | OPERR |
| --- | --- | --- | --- | --- |
| -64 | 69, held at 17 | `$00040001 23456787 65000000` | 1.2345678765000000E+4 | 0 |
| -13 | 18, held at 17 | same | same | 0 |
| -12 | 17 | same | same | 0 |
| -5 | 10 | `$00040001 23456787 70000000` | 1.234567877E+4 | 0 |
| -3 | 8 | `$00040001 23456790 00000000` | 1.2345679E+4 | 0 |
| -1 | 6 | `$00040001 23457000 00000000` | 1.23457E+4 | 0 |
| 0 | 5 | `$00040001 23460000 00000000` | 1.2346E+4 | 0 |
| 1 | 1 | `$00040001 00000000 00000000` | 1E+4 | 0 |
| 3 | 3 | `$00040001 23000000 00000000` | 1.23E+4 | 0 |
| 5 | 5 | `$00040001 23460000 00000000` | 1.2346E+4 | 0 |
| 17 | 17 | `$00040001 23456787 65000000` | 1.2345678765000000E+4 | 0 |
| 18 to 63 | 17 | same | same | **1** |

k = 3 in the four modes: +x gives 1.23 in RN, RZ, RM and 1.24 in RP; -x
gives -1.23 in RN, RZ, RP and -1.24 in RM (`$80040001 24000000
00000000`).

Other cases, RN, the operand being the extended number nearest to the
decimal shown:

| value | k | string | notes |
| --- | --- | --- | --- |
| 1 | 17 | `$00000001 00000000 00000000` | exact |
| 0.1 | 17 | `$40010001 00000000 00000000` | INEX2: the binary value is not 1/10 |
| -6.023E+24 | 5 | `$80240006 02300000 00000000` | exact |
| 9.996 | 3 | `$00010001 00000000 00000000` | rounds up to 1.00E+1 |
| 999.5 | 0 | `$00030001 00000000 00000000` | tie to even, 1000 |
| 0.00123456 | -4 | `$40030001 20000000 00000000` | 0.0012, n = 2 |
| 0.00123456 | 0 | `$40030001 00000000 00000000` | n = -2, held at 1 (U-FM-23) |
| 0.5 | 0 | `$40010005 00000000 00000000` | n = 0, held at 1; exact (U-FM-23) |
| 1E+1000 | 1 | `$00001001 00000000 00000000` | OPERR; EXP3 = 1 |
| 9.99E+999 | 2 | `$00001001 00000000 00000000` | OPERR because rounding gives 1.0E+1000 |
| 1.5E-1234 | 2 | `$42341001 50000000 00000000` | OPERR; EXP3 = 1 |
| largest X | 17 | `$09324001 18973149 53572318` | OPERR; 1.1897...E+4932 |
| smallest X | 17 | `$49514001 82259976 59412373` | OPERR; 1.8225...E-4951 |

## 9. Accuracy promised

### 9.1 Arithmetic

Add, subtract, multiply, divide, remainder, square root, integer part,
compare, conversions between binary formats, absolute value, negate, get
exponent, get mantissa, modulo, scale, test (FPUM 4-6, PRM 3-23): the
result is the infinitely precise one rounded once.

| mode | error bound, in units of the last place of the precision in force |
| --- | --- |
| RN | 1/2 |
| RZ, RM, RP | less than 1 |

For extended the last place is 2^(E-63). These results are predictable
to the bit, so a correct implementation must match exactly. Exceptions:
FSGLMUL and FSGLDIV promise single precision only (FI).

### 9.2 Transcendental

Trigonometric, hyperbolic, logarithmic, exponential (FPUM 4-7):

| | bound |
| --- | --- |
| worst case | one unit in the last place of **double** precision (2^-52 of the leading bit's weight), which is 2048 units of extended; the manual says 4096 (E-FM-12) |
| typical | about 64 units in the last place of extended precision (2^-57) |

- The functions test few special inputs. An exact argument need not give
  an exact result: FTENTOX of 1 is not exactly 10 on the real chip, and
  INEX2 may be set even when the result is exact.
- Large arguments of the trigonometric functions lose accuracy in the
  reduction, and above about 10^20 all of it (FPUM 4-32); FI.
- No page gives the algorithms. Bit-identical results cannot be derived
  from the documentation (U-FM-25).

### 9.3 Decimal conversion

FPUM 4-7, 4-8. Bounds, in units of the last digit (or bit) of the
destination precision:

| mode | bound |
| --- | --- |
| RN | 0.97 |
| RZ, RM, RP | 1.47 |

- They hold for values in the range of the **double** format. For
  extended values outside it the error is larger, by an amount not
  given; the manual leaves exact conversion there to software.
- Conversions that only need exactly held powers of ten are exact in
  many cases.
- INEX1 reports an inexact input conversion, INEX2 an inexact output.
- Background `[GK]`: the 1985 IEEE standard requires correct rounding
  for mantissas up to 10^17 - 1 with powers of ten up to 10^27 (double)
  and allows 0.47 unit more beyond; the two numbers are 0.5 + 0.47 and
  1 + 0.47.

## 10. Condition codes and conditional tests

### 10.1 Setting FPCC

Set from the delivered result, always the same way (FPUM 2-4, 4-14). I
and NAN come from the type, N from the sign bit.

| result | N | Z | I | NAN |
| --- | --- | --- | --- | --- |
| + number, normalized or denormalized | 0 | 0 | 0 | 0 |
| - number | 1 | 0 | 0 | 0 |
| +0 | 0 | 1 | 0 | 0 |
| -0 | 1 | 1 | 0 | 0 |
| +infinity | 0 | 0 | 1 | 0 |
| -infinity | 1 | 0 | 1 | 0 |
| +NAN | 0 | 0 | 0 | 1 |
| -NAN | 1 | 0 | 0 | 1 |

FCMP sets them from the comparison and never sets I (table in FI). The
other eight combinations arise only from a write to FPSR; the equations
below still apply to them literally.

The four IEEE relations: EQ = Z; GT = not (NAN or Z or N); LT = N and
not (NAN or Z); UN = NAN. No test uses I.

### 10.2 The 32 predicates

`|` is OR, `&` AND, `!` NOT. Predicate bits 5-0; bit 5 is ignored, so
`1xxxxx` acts as `0xxxxx` without a trap (FPUM 4-130). BSUN: set if
NAN = 1 when the test is made.

| code | mnemonic | true when | equation | BSUN |
| --- | --- | --- | --- | --- |
| `000000` | F | never | 0 | no |
| `000001` | EQ | equal | Z | no |
| `000010` | OGT | ordered, greater | !(NAN \| Z \| N) | no |
| `000011` | OGE | ordered, greater or equal | Z \| !(NAN \| N) | no |
| `000100` | OLT | ordered, less | N & !(NAN \| Z) | no |
| `000101` | OLE | ordered, less or equal | Z \| (N & !NAN) | no |
| `000110` | OGL | ordered, not equal | !(NAN \| Z) | no |
| `000111` | OR | ordered | !NAN | no |
| `001000` | UN | unordered | NAN | no |
| `001001` | UEQ | unordered or equal | NAN \| Z | no |
| `001010` | UGT | unordered or greater | NAN \| !(N \| Z) | no |
| `001011` | UGE | unordered, greater or equal | NAN \| Z \| !N (E-FM-13) | no |
| `001100` | ULT | unordered or less | NAN \| (N & !Z) | no |
| `001101` | ULE | unordered, less or equal | NAN \| Z \| N | no |
| `001110` | NE | not equal (true if unordered) | !Z | no |
| `001111` | T | always | 1 | no |
| `010000` | SF | never | 0 | yes |
| `010001` | SEQ | equal | Z | yes |
| `010010` | GT | greater | !(NAN \| Z \| N) | yes |
| `010011` | GE | greater or equal | Z \| !(NAN \| N) | yes |
| `010100` | LT | less | N & !(NAN \| Z) | yes |
| `010101` | LE | less or equal | Z \| (N & !NAN) | yes |
| `010110` | GL | greater or less | !(NAN \| Z) | yes |
| `010111` | GLE | greater, less or equal | !NAN | yes |
| `011000` | NGLE | not GLE | NAN | yes |
| `011001` | NGL | not GL | NAN \| Z | yes |
| `011010` | NLE | not LE | NAN \| !(N \| Z) | yes |
| `011011` | NLT | not LT | NAN \| Z \| !N | yes |
| `011100` | NGE | not GE | NAN \| (N & !Z) | yes |
| `011101` | NGT | not GT | NAN \| Z \| N | yes |
| `011110` | SNE | not equal | !Z | yes |
| `011111` | ST | always | 1 | yes |

Structure: bits 3-0 choose the equation, bit 4 only adds BSUN. Code c
and code 15 - c (of the low four bits) are complements for every result
the FPU can generate.

Checked: codes and equations on the images of FPUM 4-9 and 4-10 at 200
dpi; codes and the BSUN groups on FPUM 4-130, PRM 3-31 and BR509 page 10.
All codes, mnemonics and BSUN entries agree. Bars are missing in some
equations (E-FM-13, E-FM-14).

Outcome for each generated combination (1 = true). Infinity behaves as a
number of its sign.

| low 4 bits | tests | + | - | +0 | -0 | +/-NAN |
| --- | --- | --- | --- | --- | --- | --- |
| 0 | F, SF | 0 | 0 | 0 | 0 | 0 |
| 1 | EQ, SEQ | 0 | 0 | 1 | 1 | 0 |
| 2 | OGT, GT | 1 | 0 | 0 | 0 | 0 |
| 3 | OGE, GE | 1 | 0 | 1 | 1 | 0 |
| 4 | OLT, LT | 0 | 1 | 0 | 0 | 0 |
| 5 | OLE, LE | 0 | 1 | 1 | 1 | 0 |
| 6 | OGL, GL | 1 | 1 | 0 | 0 | 0 |
| 7 | OR, GLE | 1 | 1 | 1 | 1 | 0 |
| 8 | UN, NGLE | 0 | 0 | 0 | 0 | 1 |
| 9 | UEQ, NGL | 0 | 0 | 1 | 1 | 1 |
| 10 | UGT, NLE | 1 | 0 | 0 | 0 | 1 |
| 11 | UGE, NLT | 1 | 0 | 1 | 1 | 1 |
| 12 | ULT, NGE | 0 | 1 | 0 | 0 | 1 |
| 13 | ULE, NGT | 0 | 1 | 1 | 1 | 1 |
| 14 | NE, SNE | 1 | 1 | 0 | 0 | 1 |
| 15 | T, ST | 1 | 1 | 1 | 1 | 1 |

For a combination written by software with Z = NAN = 1, codes 3 and 12,
and 5 and 10, are both true and no longer complements.

### 10.3 BSUN

With bit 4 of the predicate set and FPCC.NAN = 1, EXC.BSUN and AEXC.IOP
are set. If the BSUN trap is disabled the test then gives its normal
answer; if enabled, the trap is taken instead and the instruction is
executed again on return (FX). The rule is the same for FBcc, FScc,
FDBcc and FTRAPcc (E-FM-15).

## 11. Marks

Statuses as in `SPEC.md` section 5.

### 11.1 Undefined or unclear

**Since 18 December 2026 a real MC68882 has answered most of these** (the probe, two runs). The entries below are kept as they were written, with their suggestions; what holds now is in `FPU_SPEC.md` section 4, which names the entries in its last column, and in [`fpu-chip.md`](fpu-chip.md), which names the cases. Where the text of this part says otherwise, those two win.

| id | question | suggested decision | status |
| --- | --- | --- | --- |
| U-FM-1 | Exact pattern in FP0-FP7 after reset: "positive non-signalling NAN" | `$7FFF` / all ones, the pattern of every NAN the FPU creates | provisional |
| U-FM-2 | PREC = `11` | store and read back as written; round as double | design |
| U-FM-3 | FPSR bits 31-28 and 2-0: FPUM 2-4 says all bits can be written, the figures show 0, 4-68 says unimplemented bits read 0 | not implemented, read 0 | provisional |
| U-FM-4 | Is EXC.BSUN cleared by a conditional instruction that does not raise it? | no; EXC is left as it is. IOP then follows the BSUN bit, which changes nothing unless software cleared IOP alone | provisional |
| U-FM-5 | Quotient byte after an invalid FMOD/FREM or a NAN operand | leave unchanged; mask it in tests | design |
| U-FM-6 | FPIAR with all arithmetic traps disabled | not loaded, as FPUM 2-7 and 4-123 say; the enables count as they are when the instruction starts | provisional |
| U-FM-7 | Sign of an unnormalized zero | kept | fixed |
| U-FM-8 | Infinity operand with j = 1: is j stored? | FPn gets mantissa 0, as for infinities the FPU makes (FPUM 6-16). FMOVEM keeps j | provisional |
| U-FM-9 | Sign of a created NAN | positive | provisional |
| U-FM-10 | Is a passing NAN cut to PREC? | no; FPUM 6-6 says only the SNAN bit changes, with cutting named only for the destination format | provisional |
| U-FM-11 | j of a NAN widened from S or D | 1, the implied bit made explicit `[GK]` | provisional |
| U-FM-12 | FMOVE to FPn (also FABS, FNEG) under PREC = single or double with a value outside that range: the instruction page says OVFL cleared, UNFL only for an extended denormalized source, INEX2 cleared for P (FPUM 4-63, PRM 5-74). FPUM 1-12 says moves are checked for overflow and underflow, and 2-3 says the exponent is always in range | apply section 6 and set the bits by the general rule for every such instruction; FI decides per instruction | provisional |
| U-FM-13 | The footnote that excepts biased exponent 0 in extended is attached to stores only | apply it to FPn destinations as well; the reason given holds for both | fixed |
| U-FM-14 | Form of a single or double denormalized result in a register | normalized extended number (FPUM 3-4: no operation makes an unnormalized number) | fixed |
| U-FM-15 | FSGLMUL/FSGLDIV result that is denormalized in extended range | shift to exponent 0, then round at mantissa bit 40; if nothing is left, the smallest extended denormalized number in the directed modes | design |
| U-FM-16 | INEX2 together with OPERR on integer overflow | do not set INEX2; FPUM 2-2 only says the pair can occur | provisional |
| U-FM-17 | UNFL when a denormalized register is stored as X | set, INEX2 clear | provisional |
| U-FM-18 | Packed operands with non-decimal digits, or with some but not all of bits 94-80 set | infinity and NAN need all 15 bits; everything else is converted with digit values 0-15 and YY ignored | provisional |
| U-FM-19 | Packed NAN whose fraction is `$80000000 00000000` | the mantissa is copied, so it is an infinity from then on | design |
| U-FM-20 | Last bit or digit of a decimal conversion | convert with correct rounding always; that meets 9.3. Tests against a real chip must allow the bounds of 9.3 | provisional |
| U-FM-21 | Packed string for zero: exponent digits and SE | all 0 | provisional |
| U-FM-22 | k > 17 with a zero, infinity or NAN source | OPERR set; FPUM 4-65 states the condition without exception | provisional |
| U-FM-23 | k <= 0 with n < 1 (number smaller than the last place asked for) | one digit, as the format has no way to show fewer. The alternative is to round at the place asked for, which gives 0 or 10^k. `[GK]` the clamp agrees with the general recollection of the family's behaviour; no source was consulted | provisional |
| U-FM-24 | k <= 0 with n > 17 | 17 digits, no OPERR; OPERR is tied to k > 17 only | provisional |
| U-FM-25 | Values of the transcendental functions | any algorithm within one unit of double precision; aim at 64 units of extended. Compare with a tolerance | design |

### 11.2 Misprints and disagreements

| id | place | readings | adopted |
| --- | --- | --- | --- |
| E-FM-1 | PRM 1-6 / FPUM 2-5 | quotient bits stay until the user clears them / or until the next FMOD or FREM | FPUM; fixed |
| E-FM-2 | PRM 1-7 / FPUM 2-7, 6-19 | IOP = SNAN or OPERR / BSUN as well | FPUM; PRM 5-23 itself has BSUN set IOP; fixed |
| E-FM-3 | FPUM 3-9, 3-10, PRM 1-22 | S minimum "10^s-38"; D maximum 18 x 10^307 (value right, form odd) / 18 x 10^308 in the PRM | section 3.3; fixed |
| E-FM-4 | FPUM 3-11, PRM 1-24 | X: FPUM 6E4931, 8E-4933, 9E+4952; PRM 1.2E4932, 1.7E-4932, 3.7E+4951. The two denormalized minima lack the minus sign. The PRM's first two are right; its third is twice the true value | section 3.3, from the formulas both manuals give; fixed |
| E-FM-5 | PRM 3-23 / FPUM 2-4 | computing in extended and storing in S or D gives the same result as S or D rounding / may not | FPUM; the example in 5.4 proves it; fixed |
| E-FM-6 | FPUM 6-16, PRM 3-25 | largest single number in a register has "unbiased exponent `$00FF`" | biased `$407E` (unbiased 127), from the format; `$FF` is the code of infinity; fixed |
| E-FM-7 | FPUM 4-15 / 2-3 | FSGLMUL/FSGLDIV "accurate to 23 bits" / single is a 24-bit boundary | 24 bits with the integer bit; operand truncation is FI's; fixed |
| E-FM-8 | FPUM 6-10, 6-12 | E = sign-extended field minus the bias | gives a wrong E for overflow with E > `$6000`, and for every ordinary underflow (field `$5FFF`, E = -`$4000`, comes out as -`$C000`). True rule: E equals field - `$3FFF` +/- `$6000` modulo `$8000`, and the handler must choose the multiple that fits PREC. Only the stored field concerns the hardware; FX; fixed |
| E-FM-9 | FPUM 4-64, PRM 5-77 / 6-7, 6-8 | OPERR on an integer store for infinity and overflow only / also for a quiet NAN | also for a quiet NAN: the table of operand errors is the specific one; provisional |
| E-FM-10 | FPUM 6-11 / 6-14 | a small number stored as an integer "underflows to zero" / rounding modes apply | rounding modes apply, so RP and RM can give 1 or -1; provisional |
| E-FM-11 | PRM 1-16 | exponent digits labelled EXP 0, EXP 1, EXP 0; corner bits 96, 65, 32 | EXP2, EXP1, EXP0; bits 95, 64, 31 (FPUM 3-12); fixed |
| E-FM-12 | FPUM 4-7 | one unit of double = 4096 units of extended; and 2^-57 is "26 times" the last bit | 2^(63-52) = 2048; the second is 2^6 = 64 with the raised 6 lost, as the next sentence shows; fixed |
| E-FM-13 | FPUM 4-10, PRM 3-31 | UGE = NAN or Z or N, no bar on N, the same as ULE | NAN or Z or not N: the complement of OLT and the same as NLT, whose bar is printed; fixed |
| E-FM-14 | PRM 3-31 | no bar for NE, SNE, GLE, OR | not Z, not NAN (FPUM 4-9, 4-10); fixed |
| E-FM-15 | FPUM 6-5 / PRM 5-series, FPUM 4-92 | BSUN listed for FBcc, FDBcc, FTRAPcc / the FScc page has it too | all four; fixed |
| E-FM-16 | FPUM 3-12 | Table 3-4 labels the +zero row with both signs, and its in-range rows exclude a zero fraction, so 1.0 would have no type | +zero; a number is any string whose 17 digits are not all zero; fixed |
| E-FM-17 | FPUM 6-16, 6-17, PRM 3-24 | rounding precision "in the FPSR" | FPCR; fixed |
| E-FM-18 | FPUM 7-33 | the BSUN trap dialogue depends on the "SNAN enable bit" | BSUN enable (FPUM 4-130, 6-6); FX; fixed |
| E-FM-19 | PRM 1-24 | packed NAN has a "16-bit" fraction | 16 digits, 64 bits (FPUM 3-12); fixed |
