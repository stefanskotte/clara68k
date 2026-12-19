# FPU instructions: what each MC68882 instruction does

File tag: `FI`. This file owns the operation of every MC68882
instruction, its results for special operands, its effect on the FPSR, and
the constant ROM. The other parts of the FPU specification are:

- `fpu-model.md`: registers, data formats (packed decimal and the k-factor
  included), conversions, rounding, condition codes, the 32 predicates,
  NAN rules, accuracy;
- `fpu-encoding.md`: the decode map, illegal and reserved command words,
  the dialogues with the CPU;
- `fpu-exceptions.md`: vectors, priorities, when exceptions are reported,
  default results, state frames, context switching.

Sources: FPUM sections 4.1, 4.2, 4.3, 4.5 and 4.6 (printed 4-1 to 4-7 and
4-12 to 4-119), FPUM 2.2 to 2.4 and 6.1 for the conditions of the
exception bits, PRM section 5 (printed 5-1 to 5-152) and PRM section 6
(printed 6-11 to 6-16). Every operation table and every instruction format
box of FPUM 4.6 was checked on its page image; the PRM pages were compared
as text. The MC68882 is meant throughout. The instruction set and the
results are those of the MC68881 too.

## 1. Common rules

### 1.1 Notation

| symbol | meaning |
| --- | --- |
| `iii` | coprocessor ID; 001 for this FPU |
| `mmm rrr` | EA mode and register of the first word |
| FPn, FPm | destination and source floating-point data register |
| `ddd` | number of FPn (bits 9 to 7 of the second word), unless an entry says otherwise |
| `sss` | source: the format code if bit 14 is 1, the number of FPm if bit 14 is 0 |
| in range | any finite non-zero number: normalized, denormalized, unnormalized, or converted from an integer or decimal |
| NAN, OPERR | the default non-signalling NAN is the result and OPERR is set |
| RN, RZ, RM, RP | the FPCR rounding modes: nearest, zero, minus infinity, plus infinity |
| common post-processing | section 1.4 |

"Cleared" for an EXC bit means the instruction writes 0 to it. "Not
affected" means the old value stays.

### 1.2 General arithmetic form

All instructions of sections 2 to 4, except the moves of section 5, have
the same two forms. They differ only in the 7-bit extension (bits 6 to 0
of the second word).

- `<ea>` to FPn:

  `ENC: 1111 iii0 00mm mrrr`
  `EXT1: 010s ssdd dxxx xxxx`

- FPm to FPn (always extended; the EA field is unused and should be zero):

  `ENC: 1111 iii0 0000 0000`
  `EXT1: 000s ssdd dxxx xxxx`

| `sss` with bit 14 = 1 | format | bytes in memory | An step for (An)+ and -(An) | Dn allowed |
| --- | --- | --- | --- | --- |
| 000 | L, long integer | 4 | 4 | yes |
| 001 | S, single | 4 | 4 | yes |
| 010 | X, extended | 12 | 12 | no |
| 011 | P, packed decimal | 12 | 12 | no |
| 100 | W, word integer | 2 | 2 | yes |
| 101 | D, double | 8 | 8 | no |
| 110 | B, byte integer | 1 | 1 (2 if An is A7) | yes |
| 111 | not a format: FMOVECR | | | |

EA modes of the source operand, for every instruction of sections 2 to 4
and for FMOVE to FPn:

| format | EA modes allowed |
| --- | --- |
| B, W, L, S | Dn, (An), (An)+, -(An), d16An, idxAn, absW, absL, d16PC, idxPC, imm |
| D, X, P | (An), (An)+, -(An), d16An, idxAn, absW, absL, d16PC, idxPC, imm |

An is never allowed. idxAn and idxPC include the full-format and
memory-indirect modes. What happens with a mode that is not allowed is in
`fpu-encoding.md`.

### 1.3 Operands and NANs

The source is converted to extended precision first. The conversion is
exact for every format but P; an inexact decimal conversion is rounded to
extended precision in the FPCR mode and sets INEX1.

NAN operands are not in the tables below. They are handled the same way by
every instruction that has a floating-point operand (FPUM 4-13;
`fpu-model.md` has the rules): a non-signalling NAN operand is the result;
with two, the destination's is; a signalling NAN sets SNAN, is made
non-signalling, and then follows the same rules. A NAN operand comes before
everything in the table, so it never sets OPERR or DZ in an instruction
that writes FPn.

### 1.4 Common post-processing

An instruction that writes FPn ends with these steps unless its entry says
otherwise (FPUM 4-14, 4-15):

1. General underflow condition: UNFL is set if the non-zero result, before
   rounding, is below the normalized range of the FPCR precision. The
   result is then denormalized.
2. The mantissa is rounded to the FPCR precision (24, 53 or 64 bits) in
   the FPCR mode. General inexact condition: INEX2 is set if this, or the
   denormalization, changes the value.
3. General overflow condition: OVFL is set if the rounded result is above
   the range of the FPCR precision. The default result (infinity or the
   largest number) depends on the mode.
4. FPCC is set from the result: N is its sign (also for zero, infinity and
   NAN), Z is set for a zero, I for an infinity, NAN for a NAN.

The default results, and what an enabled trap changes, are in
`fpu-exceptions.md`. In short: with SNAN, OPERR or DZ enabled and set, FPn
is not written; with OVFL, UNFL, INEX2 or INEX1 enabled, it is.

### 1.5 FPSR rules that hold for every entry

| field | rule |
| --- | --- |
| FPCC | set as in step 4 by every instruction that writes one FPn, and by FCMP and FTST. Not affected by FMOVE to an EA, FMOVEM, FMOVE of control registers, the conditional instructions, FNOP and FSAVE |
| Quotient byte | written only by FMOD and FREM; otherwise it keeps its value (until software writes the FPSR, or a reset or NULL FRESTORE clears it) |
| EXC, sections 2 to 5.3 | all eight bits are written: first cleared, then set by the conditions of the entry. BSUN is always cleared |
| SNAN | set if an operand is a signalling NAN |
| INEX1 | set if the source format is P and its conversion to extended is not exact. Cleared for every other format and for FPm |
| EXC, conditional instructions | only BSUN can be set; the other seven bits are not affected |
| EXC, FMOVEM and control register moves | not affected, unless FPSR is a destination: then all 32 bits take the moved value (unimplemented bits read 0) |
| AEXC | ORed from EXC at the end of every instruction that writes EXC: IOP from BSUN, SNAN, OPERR; OVFL from OVFL; UNFL from UNFL and INEX2 together; DZ from DZ; INEX from INEX1, INEX2, OVFL |

The entries do not repeat the AEXC rule.

---

# 2. Monadic instructions

One operand, from an EA or FPm. The result goes to FPn; the old FPn is not used.

## 2.1 Arithmetic and exact operations

### FABS: absolute value

FPUM 4-16; PRM 5-4.

- Syntax: `FABS.<fmt> <ea>,FPn`; `FABS.X FPm,FPn`; `FABS.X FPn` (FPm = FPn). `<fmt>` is B, W, L, S, D, X or P.
- Monadic. Operation: FPn := |source|. The sign bit is cleared.
- Encoding, `<ea>` to FPn:

  `ENC: 1111 iii0 00mm mrrr`
  `EXT1: 010s ssdd d001 1000`

- Encoding, FPm to FPn:

  `ENC: 1111 iii0 0000 0000`
  `EXT1: 000s ssdd d001 1000`

| source | + in range | - in range | +0 | -0 | +inf | -inf |
| --- | --- | --- | --- | --- | --- | --- |
| result | +x | +x | +0.0 | +0.0 | +inf | +inf |

- EXC bits (BSUN cleared; SNAN and INEX1 by the common rules):

| bit | set when |
| --- | --- |
| OPERR | never (cleared) |
| OVFL | general overflow condition [ERRATUM?] (E-FI-1) |
| UNFL | general underflow condition [ERRATUM?] (E-FI-1) |
| DZ | never (cleared) |
| INEX2 | general inexact condition [ERRATUM?] (E-FI-1) |

- Rounded to the FPCR precision and mode like FMOVE to FPn. A register-to-register FABS can therefore change the value when the precision is single or double.

### FNEG: negate

FPUM 4-80; PRM 5-98.

- Syntax: `FNEG.<fmt> <ea>,FPn`; `FNEG.X FPm,FPn`; `FNEG.X FPn` (FPm = FPn). `<fmt>` is B, W, L, S, D, X or P.
- Monadic. Operation: FPn := -source. The sign bit is inverted.
- Encoding, `<ea>` to FPn:

  `ENC: 1111 iii0 00mm mrrr`
  `EXT1: 010s ssdd d001 1010`

- Encoding, FPm to FPn:

  `ENC: 1111 iii0 0000 0000`
  `EXT1: 000s ssdd d001 1010`

| source | + in range | - in range | +0 | -0 | +inf | -inf |
| --- | --- | --- | --- | --- | --- | --- |
| result | -x | +x | -0.0 | +0.0 | -inf | +inf |

- EXC bits (BSUN cleared; SNAN and INEX1 by the common rules):

| bit | set when |
| --- | --- |
| OPERR | never (cleared) |
| OVFL | general overflow condition [ERRATUM?] (E-FI-1) |
| UNFL | general underflow condition [ERRATUM?] (E-FI-1) |
| DZ | never (cleared) |
| INEX2 | general inexact condition [ERRATUM?] (E-FI-1) |

- Rounded like FABS. The sign is inverted before rounding, so RM and RP act on the negated value.

### FSQRT: square root

FPUM 4-104; PRM 5-128.

- Syntax: `FSQRT.<fmt> <ea>,FPn`; `FSQRT.X FPm,FPn`; `FSQRT.X FPn` (FPm = FPn). `<fmt>` is B, W, L, S, D, X or P.
- Monadic. Operation: FPn := square root of the source.
- Encoding, `<ea>` to FPn:

  `ENC: 1111 iii0 00mm mrrr`
  `EXT1: 010s ssdd d000 0100`

- Encoding, FPm to FPn:

  `ENC: 1111 iii0 0000 0000`
  `EXT1: 000s ssdd d000 0100`

| source | + in range | - in range | +0 | -0 | +inf | -inf |
| --- | --- | --- | --- | --- | --- | --- |
| result | square root | NAN, OPERR | +0.0 | -0.0 | +inf | NAN, OPERR |

- EXC bits (BSUN cleared; SNAN and INEX1 by the common rules):

| bit | set when |
| --- | --- |
| OPERR | source negative and not zero (-inf included) |
| OVFL | never at extended precision; otherwise general overflow condition [UNDEF] (U-FI-2) |
| UNFL | never at extended precision; otherwise general underflow condition [UNDEF] (U-FI-2) |
| DZ | never (cleared) |
| INEX2 | general inexact condition |

- IEEE operation: correctly rounded to the FPCR precision.

### FINT: integer part

FPUM 4-48; PRM 5-52.

- Syntax: `FINT.<fmt> <ea>,FPn`; `FINT.X FPm,FPn`; `FINT.X FPn` (FPm = FPn). `<fmt>` is B, W, L, S, D, X or P.
- Monadic. Operation: FPn := source rounded to an integer in the FPCR rounding mode. The result is a floating-point number.
- Encoding, `<ea>` to FPn:

  `ENC: 1111 iii0 00mm mrrr`
  `EXT1: 010s ssdd d000 0001`

- Encoding, FPm to FPn:

  `ENC: 1111 iii0 0000 0000`
  `EXT1: 000s ssdd d000 0001`

| source | + in range | - in range | +0 | -0 | +inf | -inf |
| --- | --- | --- | --- | --- | --- | --- |
| result | integer | integer | +0.0 | -0.0 | +inf | -inf |

- EXC bits (BSUN cleared; SNAN and INEX1 by the common rules):

| bit | set when |
| --- | --- |
| OPERR | never (cleared) |
| OVFL | never at extended precision; otherwise general overflow condition [UNDEF] (U-FI-2) |
| UNFL | never (cleared) |
| DZ | never (cleared) |
| INEX2 | the source is not an integer, or the later rounding to the FPCR precision is inexact [UNDEF] (U-FI-1) |

- Examples: 137.57 gives 137.0 in RZ and RM, 138.0 in RN and RP. Ties in RN go to the even integer.
- A result that rounds to zero keeps the sign of the source [GK, IEEE 754].

### FINTRZ: integer part, rounded to zero

FPUM 4-50; PRM 5-55.

- Syntax: `FINTRZ.<fmt> <ea>,FPn`; `FINTRZ.X FPm,FPn`; `FINTRZ.X FPn` (FPm = FPn). `<fmt>` is B, W, L, S, D, X or P.
- Monadic. Operation: FPn := source with its fraction removed (RZ), whatever the FPCR mode.
- Encoding, `<ea>` to FPn:

  `ENC: 1111 iii0 00mm mrrr`
  `EXT1: 010s ssdd d000 0011`

- Encoding, FPm to FPn:

  `ENC: 1111 iii0 0000 0000`
  `EXT1: 000s ssdd d000 0011`

| source | + in range | - in range | +0 | -0 | +inf | -inf |
| --- | --- | --- | --- | --- | --- | --- |
| result | integer | integer | +0.0 | -0.0 | +inf | -inf |

- EXC bits (BSUN cleared; SNAN and INEX1 by the common rules):

| bit | set when |
| --- | --- |
| OPERR | never (cleared) |
| OVFL | never at extended precision; otherwise general overflow condition [UNDEF] (U-FI-2) |
| UNFL | never (cleared) |
| DZ | never (cleared) |
| INEX2 | the source is not an integer, or the later rounding to the FPCR precision is inexact [UNDEF] (U-FI-1) |

- Examples: 137.57 gives 137.0; -0.5 gives -0.0.

### FGETEXP: get exponent

FPUM 4-44; PRM 5-46.

- Syntax: `FGETEXP.<fmt> <ea>,FPn`; `FGETEXP.X FPm,FPn`; `FGETEXP.X FPn` (FPm = FPn). `<fmt>` is B, W, L, S, D, X or P.
- Monadic. Operation: FPn := the unbiased exponent of the source, as a floating-point integer.
- Encoding, `<ea>` to FPn:

  `ENC: 1111 iii0 00mm mrrr`
  `EXT1: 010s ssdd d001 1110`

- Encoding, FPm to FPn:

  `ENC: 1111 iii0 0000 0000`
  `EXT1: 000s ssdd d001 1110`

| source | + in range | - in range | +0 | -0 | +inf | -inf |
| --- | --- | --- | --- | --- | --- | --- |
| result | exponent | exponent | +0.0 | -0.0 | NAN, OPERR | NAN, OPERR |

- EXC bits (BSUN cleared; SNAN and INEX1 by the common rules):

| bit | set when |
| --- | --- |
| OPERR | source is an infinity |
| OVFL | never (cleared) |
| UNFL | never (cleared) |
| DZ | never (cleared) |
| INEX2 | never (cleared) |

- The sign of the source has no effect for an in-range source: the result is negative only if |source| < 1.
- A source in [1.0, 2.0) gives +0.0 [GK].
- Denormalized source: [UNDEF] (U-FI-5). The result always fits in 24 bits, so no precision setting rounds it.

### FGETMAN: get mantissa

FPUM 4-46; PRM 5-49.

- Syntax: `FGETMAN.<fmt> <ea>,FPn`; `FGETMAN.X FPm,FPn`; `FGETMAN.X FPn` (FPm = FPn). `<fmt>` is B, W, L, S, D, X or P.
- Monadic. Operation: FPn := the mantissa of the source, as a number in [1.0, 2.0) with the sign of the source.
- Encoding, `<ea>` to FPn:

  `ENC: 1111 iii0 00mm mrrr`
  `EXT1: 010s ssdd d001 1111`

- Encoding, FPm to FPn:

  `ENC: 1111 iii0 0000 0000`
  `EXT1: 000s ssdd d001 1111`

| source | + in range | - in range | +0 | -0 | +inf | -inf |
| --- | --- | --- | --- | --- | --- | --- |
| result | mantissa | - mantissa | +0.0 | -0.0 | NAN, OPERR | NAN, OPERR |

- EXC bits (BSUN cleared; SNAN and INEX1 by the common rules):

| bit | set when |
| --- | --- |
| OPERR | source is an infinity |
| OVFL | never (cleared) |
| UNFL | never (cleared) |
| DZ | never (cleared) |
| INEX2 | never at extended precision; at single or double, if rounding loses bits [UNDEF] (U-FI-4) |

- For an in-range x: x = FGETMAN(x) times 2 to the power FGETEXP(x).
- Denormalized source: [UNDEF] (U-FI-5).

### FTST: test

FPUM 4-116; PRM 5-147.

- Syntax: `FTST.<fmt> <ea>`; `FTST.X FPm`.
- Monadic. Operation: set FPCC from the source. No register is written.

- Encoding, `<ea>`:

  `ENC: 1111 iii0 00mm mrrr`
  `EXT1: 010s ssdd d011 1010`

- Encoding, FPm:

  `ENC: 1111 iii0 0000 0000`
  `EXT1: 000s ssdd d011 1010`

| source | + in range | - in range | +0 | -0 | +inf | -inf | NAN |
| --- | --- | --- | --- | --- | --- | --- | --- |
| FPCC bits set | none | N | Z | NZ | I | NI | NAN, and N if its sign is 1 |

- EXC bits (BSUN cleared; SNAN and INEX1 by the common rules):

| bit | set when |
| --- | --- |
| OPERR | never (cleared) |
| OVFL | never (cleared) |
| UNFL | never (cleared) |
| DZ | never (cleared) |
| INEX2 | never (cleared) |

- The `ddd` field should be 0. Any other value is accepted and has no effect; it is not illegal (FPUM 4-117).
- The source is not rounded to the FPCR precision. A signalling NAN sets SNAN, and FPCC shows NAN.

## 2.2 Transcendental functions

These hold for every entry in this section, FSINCOS included:

- The result is computed at extended precision and goes through the common
  post-processing: the FPCR precision and mode apply.
- Accuracy is bounded, not exact: see FPUM 4-7 and [UNDEF] (U-FI-7). Only the
  special cases in the tables are exact. An integer argument need not give
  an exact result (10 to the power 1 need not be exactly 10.0).
- Trigonometric arguments and results are in radians.
- "May be set" conditions for the results in the table's special columns:
  a result of pi/2 is inexact [UNDEF] (U-FI-10); zeros, ones and infinities are exact.

### 2.2.1 Trigonometric

### FSIN: sine

FPUM 4-98; PRM 5-118.

- Syntax: `FSIN.<fmt> <ea>,FPn`; `FSIN.X FPm,FPn`; `FSIN.X FPn` (FPm = FPn). `<fmt>` is B, W, L, S, D, X or P.
- Monadic. Operation: FPn := sine of the source.
- Encoding, `<ea>` to FPn:

  `ENC: 1111 iii0 00mm mrrr`
  `EXT1: 010s ssdd d000 1110`

- Encoding, FPm to FPn:

  `ENC: 1111 iii0 0000 0000`
  `EXT1: 000s ssdd d000 1110`

| source | + in range | - in range | +0 | -0 | +inf | -inf |
| --- | --- | --- | --- | --- | --- | --- |
| result | sine | sine | +0.0 | -0.0 | NAN, OPERR | NAN, OPERR |

- EXC bits (BSUN cleared; SNAN and INEX1 by the common rules):

| bit | set when |
| --- | --- |
| OPERR | source is an infinity |
| OVFL | never (cleared) |
| UNFL | general underflow condition (a very small source) |
| DZ | never (cleared) |
| INEX2 | general inexact condition; may also be set for an exact result [UNDEF] (U-FI-8) |

- Result in [-1, +1]. OVFL cannot occur.
- Arguments outside [-2pi, 2pi] are first reduced into that interval. Accuracy falls as the argument grows; above about 10^20 nothing is left of it [UNDEF] (U-FI-9).

### FCOS: cosine

FPUM 4-32; PRM 5-28.

- Syntax: `FCOS.<fmt> <ea>,FPn`; `FCOS.X FPm,FPn`; `FCOS.X FPn` (FPm = FPn). `<fmt>` is B, W, L, S, D, X or P.
- Monadic. Operation: FPn := cosine of the source.
- Encoding, `<ea>` to FPn:

  `ENC: 1111 iii0 00mm mrrr`
  `EXT1: 010s ssdd d001 1101`

- Encoding, FPm to FPn:

  `ENC: 1111 iii0 0000 0000`
  `EXT1: 000s ssdd d001 1101`

| source | + in range | - in range | +0 | -0 | +inf | -inf |
| --- | --- | --- | --- | --- | --- | --- |
| result | cosine | cosine | +1.0 | +1.0 | NAN, OPERR | NAN, OPERR |

- EXC bits (BSUN cleared; SNAN and INEX1 by the common rules):

| bit | set when |
| --- | --- |
| OPERR | source is an infinity |
| OVFL | never (cleared) |
| UNFL | never (cleared) |
| DZ | never (cleared) |
| INEX2 | general inexact condition; may also be set for an exact result [UNDEF] (U-FI-8) |

- Result in [-1, +1].
- Arguments outside [-2pi, 2pi] are first reduced into that interval. Accuracy falls as the argument grows; above about 10^20 nothing is left of it [UNDEF] (U-FI-9).

### FSINCOS: sine and cosine together

FPUM 4-100; PRM 5-121.

- Syntax: `FSINCOS.<fmt> <ea>,FPc:FPs`; `FSINCOS.X FPm,FPc:FPs`.
- Monadic with two results. Operation: FPc := cosine of the source; FPs := sine of the source.
- `ddd` (bits 9 to 7) is the number of FPs; `ccc` (bits 2 to 0) is the number of FPc.

- Encoding, `<ea>` to FPc:FPs:

  `ENC: 1111 iii0 00mm mrrr`
  `EXT1: 010s ssdd d011 0ccc`

- Encoding, FPm to FPc:FPs:

  `ENC: 1111 iii0 0000 0000`
  `EXT1: 000s ssdd d011 0ccc`

| source | + in range | - in range | +0 | -0 | +inf | -inf |
| --- | --- | --- | --- | --- | --- | --- |
| FPs (sine) | sine | sine | +0.0 | -0.0 | NAN, OPERR | NAN, OPERR |
| FPc (cosine) | cosine | cosine | +1.0 [ERRATUM?] (E-FI-5) | +1.0 [ERRATUM?] (E-FI-5) | NAN, OPERR | NAN, OPERR |

- EXC bits (BSUN cleared; SNAN and INEX1 by the common rules):

| bit | set when |
| --- | --- |
| OPERR | source is an infinity |
| OVFL | never (cleared) |
| UNFL | the sine underflows (general underflow condition); the cosine is then 1.0 and cannot underflow |
| DZ | never (cleared) |
| INEX2 | general inexact condition; may also be set for an exact result [UNDEF] (U-FI-8), for either result [UNDEF] (U-FI-17) |

- FPCC is set from the sine.
- The source is read before either result is written, so FPm may be FPs or FPc.
- If FPc = FPs, the cosine is written first and the sine over it: the register ends with the sine.
- Arguments outside [-2pi, 2pi] are first reduced into that interval. Accuracy falls as the argument grows; above about 10^20 nothing is left of it [UNDEF] (U-FI-9).
- A NAN source is returned in both registers [GK].

### FTAN: tangent

FPUM 4-108; PRM 5-136.

- Syntax: `FTAN.<fmt> <ea>,FPn`; `FTAN.X FPm,FPn`; `FTAN.X FPn` (FPm = FPn). `<fmt>` is B, W, L, S, D, X or P.
- Monadic. Operation: FPn := tangent of the source.
- Encoding, `<ea>` to FPn:

  `ENC: 1111 iii0 00mm mrrr`
  `EXT1: 010s ssdd d000 1111`

- Encoding, FPm to FPn:

  `ENC: 1111 iii0 0000 0000`
  `EXT1: 000s ssdd d000 1111`

| source | + in range | - in range | +0 | -0 | +inf | -inf |
| --- | --- | --- | --- | --- | --- | --- |
| result | tangent | tangent | +0.0 | -0.0 | NAN, OPERR | NAN, OPERR |

- EXC bits (BSUN cleared; SNAN and INEX1 by the common rules):

| bit | set when |
| --- | --- |
| OPERR | source is an infinity |
| OVFL | general overflow condition (next to an odd multiple of pi/2) |
| UNFL | general underflow condition (a very small source) |
| DZ | never (cleared) |
| INEX2 | general inexact condition; may also be set for an exact result [UNDEF] (U-FI-8) |

- Arguments outside [-pi/2, pi/2] are first reduced into that interval. Accuracy falls as the argument grows; above about 10^20 nothing is left of it [UNDEF] (U-FI-9).
- No representable argument is exactly an odd multiple of pi/2, so DZ is never set.

### FASIN: arc sine

FPUM 4-22; PRM 5-14.

- Syntax: `FASIN.<fmt> <ea>,FPn`; `FASIN.X FPm,FPn`; `FASIN.X FPn` (FPm = FPn). `<fmt>` is B, W, L, S, D, X or P.
- Monadic. Operation: FPn := arc sine of the source, defined for [-1, +1].
- Encoding, `<ea>` to FPn:

  `ENC: 1111 iii0 00mm mrrr`
  `EXT1: 010s ssdd d000 1100`

- Encoding, FPm to FPn:

  `ENC: 1111 iii0 0000 0000`
  `EXT1: 000s ssdd d000 1100`

| source | + in range | - in range | +0 | -0 | +inf | -inf |
| --- | --- | --- | --- | --- | --- | --- |
| result | arc sine; NAN, OPERR if > 1 | arc sine; NAN, OPERR if < -1 | +0.0 | -0.0 | NAN, OPERR | NAN, OPERR |

- EXC bits (BSUN cleared; SNAN and INEX1 by the common rules):

| bit | set when |
| --- | --- |
| OPERR | source above +1 or below -1 (infinities included) |
| OVFL | never (cleared) |
| UNFL | general underflow condition [ERRATUM?] (E-FI-2) |
| DZ | never (cleared) |
| INEX2 | general inexact condition; may also be set for an exact result [UNDEF] (U-FI-8) |

- Result in [-pi/2, +pi/2].

### FACOS: arc cosine

FPUM 4-18; PRM 5-8.

- Syntax: `FACOS.<fmt> <ea>,FPn`; `FACOS.X FPm,FPn`; `FACOS.X FPn` (FPm = FPn). `<fmt>` is B, W, L, S, D, X or P.
- Monadic. Operation: FPn := arc cosine of the source, defined for [-1, +1].
- Encoding, `<ea>` to FPn:

  `ENC: 1111 iii0 00mm mrrr`
  `EXT1: 010s ssdd d001 1100`

- Encoding, FPm to FPn:

  `ENC: 1111 iii0 0000 0000`
  `EXT1: 000s ssdd d001 1100`

| source | + in range | - in range | +0 | -0 | +inf | -inf |
| --- | --- | --- | --- | --- | --- | --- |
| result | arc cosine; NAN, OPERR if > 1 | arc cosine; NAN, OPERR if < -1 | +pi/2 | +pi/2 | NAN, OPERR | NAN, OPERR |

- EXC bits (BSUN cleared; SNAN and INEX1 by the common rules):

| bit | set when |
| --- | --- |
| OPERR | source above +1 or below -1 (infinities included) |
| OVFL | never (cleared) |
| UNFL | never (cleared) |
| DZ | never (cleared) |
| INEX2 | general inexact condition; may also be set for an exact result [UNDEF] (U-FI-8) |

- Result in [0, pi]. A source of +1 gives +0.0 [UNDEF] (U-FI-20); -1 gives pi, rounded.

### FATAN: arc tangent

FPUM 4-24; PRM 5-17.

- Syntax: `FATAN.<fmt> <ea>,FPn`; `FATAN.X FPm,FPn`; `FATAN.X FPn` (FPm = FPn). `<fmt>` is B, W, L, S, D, X or P.
- Monadic. Operation: FPn := arc tangent of the source.
- Encoding, `<ea>` to FPn:

  `ENC: 1111 iii0 00mm mrrr`
  `EXT1: 010s ssdd d000 1010`

- Encoding, FPm to FPn:

  `ENC: 1111 iii0 0000 0000`
  `EXT1: 000s ssdd d000 1010`

| source | + in range | - in range | +0 | -0 | +inf | -inf |
| --- | --- | --- | --- | --- | --- | --- |
| result | arc tangent | arc tangent | +0.0 | -0.0 | +pi/2 | -pi/2 |

- EXC bits (BSUN cleared; SNAN and INEX1 by the common rules):

| bit | set when |
| --- | --- |
| OPERR | never (cleared) |
| OVFL | never (cleared) |
| UNFL | general underflow condition (a very small source) |
| DZ | never (cleared) |
| INEX2 | general inexact condition; may also be set for an exact result [UNDEF] (U-FI-8) |

- Result in [-pi/2, +pi/2]. Every non-NAN source is valid.
- The PRM second word is wrong [ERRATUM?] (E-FI-13).

### 2.2.2 Hyperbolic

### FSINH: hyperbolic sine

FPUM 4-102; PRM 5-125.

- Syntax: `FSINH.<fmt> <ea>,FPn`; `FSINH.X FPm,FPn`; `FSINH.X FPn` (FPm = FPn). `<fmt>` is B, W, L, S, D, X or P.
- Monadic. Operation: FPn := hyperbolic sine of the source.
- Encoding, `<ea>` to FPn:

  `ENC: 1111 iii0 00mm mrrr`
  `EXT1: 010s ssdd d000 0010`

- Encoding, FPm to FPn:

  `ENC: 1111 iii0 0000 0000`
  `EXT1: 000s ssdd d000 0010`

| source | + in range | - in range | +0 | -0 | +inf | -inf |
| --- | --- | --- | --- | --- | --- | --- |
| result | sinh | sinh | +0.0 | -0.0 | +inf | -inf |

- EXC bits (BSUN cleared; SNAN and INEX1 by the common rules):

| bit | set when |
| --- | --- |
| OPERR | never (cleared) |
| OVFL | general overflow condition |
| UNFL | general underflow condition (a very small source) |
| DZ | never (cleared) |
| INEX2 | general inexact condition; may also be set for an exact result [UNDEF] (U-FI-8) |

- At extended precision it overflows for |source| above about 11 357.2 (own arithmetic: 16 385 times ln 2).

### FCOSH: hyperbolic cosine

FPUM 4-34; PRM 5-31.

- Syntax: `FCOSH.<fmt> <ea>,FPn`; `FCOSH.X FPm,FPn`; `FCOSH.X FPn` (FPm = FPn). `<fmt>` is B, W, L, S, D, X or P.
- Monadic. Operation: FPn := hyperbolic cosine of the source.
- Encoding, `<ea>` to FPn:

  `ENC: 1111 iii0 00mm mrrr`
  `EXT1: 010s ssdd d001 1001`

- Encoding, FPm to FPn:

  `ENC: 1111 iii0 0000 0000`
  `EXT1: 000s ssdd d001 1001`

| source | + in range | - in range | +0 | -0 | +inf | -inf |
| --- | --- | --- | --- | --- | --- | --- |
| result | cosh | cosh | +1.0 | +1.0 | +inf | +inf |

- EXC bits (BSUN cleared; SNAN and INEX1 by the common rules):

| bit | set when |
| --- | --- |
| OPERR | never (cleared) |
| OVFL | general overflow condition |
| UNFL | never (cleared) |
| DZ | never (cleared) |
| INEX2 | general inexact condition; may also be set for an exact result [UNDEF] (U-FI-8) |

- Overflows at the same magnitude as FSINH. The PRM second word is wrong [ERRATUM?] (E-FI-13).

### FTANH: hyperbolic tangent

FPUM 4-110; PRM 5-139.

- Syntax: `FTANH.<fmt> <ea>,FPn`; `FTANH.X FPm,FPn`; `FTANH.X FPn` (FPm = FPn). `<fmt>` is B, W, L, S, D, X or P.
- Monadic. Operation: FPn := hyperbolic tangent of the source.
- Encoding, `<ea>` to FPn:

  `ENC: 1111 iii0 00mm mrrr`
  `EXT1: 010s ssdd d000 1001`

- Encoding, FPm to FPn:

  `ENC: 1111 iii0 0000 0000`
  `EXT1: 000s ssdd d000 1001`

| source | + in range | - in range | +0 | -0 | +inf | -inf |
| --- | --- | --- | --- | --- | --- | --- |
| result | tanh | tanh | +0.0 | -0.0 | +1.0 | -1.0 |

- EXC bits (BSUN cleared; SNAN and INEX1 by the common rules):

| bit | set when |
| --- | --- |
| OPERR | never (cleared) |
| OVFL | never (cleared) |
| UNFL | general underflow condition (a very small source) |
| DZ | never (cleared) |
| INEX2 | general inexact condition; may also be set for an exact result [UNDEF] (U-FI-8) |

- Result in [-1, +1]. A large finite source gives a value that rounds to 1.0 (or to the next value below it in RZ and the directed modes), with INEX2 set [GK].

### FATANH: hyperbolic arc tangent

FPUM 4-26; PRM 5-20.

- Syntax: `FATANH.<fmt> <ea>,FPn`; `FATANH.X FPm,FPn`; `FATANH.X FPn` (FPm = FPn). `<fmt>` is B, W, L, S, D, X or P.
- Monadic. Operation: FPn := hyperbolic arc tangent of the source, defined for (-1, +1).
- Encoding, `<ea>` to FPn:

  `ENC: 1111 iii0 00mm mrrr`
  `EXT1: 010s ssdd d000 1101`

- Encoding, FPm to FPn:

  `ENC: 1111 iii0 0000 0000`
  `EXT1: 000s ssdd d000 1101`

| source | + in range | - in range | +0 | -0 | +inf | -inf |
| --- | --- | --- | --- | --- | --- | --- |
| result | atanh; see below for 1 and above | atanh; see below for -1 and below | +0.0 | -0.0 | NAN, OPERR | NAN, OPERR |

- EXC bits (BSUN cleared; SNAN and INEX1 by the common rules):

| bit | set when |
| --- | --- |
| OPERR | source above +1 or below -1 (infinities included) |
| OVFL | never (cleared) |
| UNFL | general underflow condition (a very small source) |
| DZ | source is exactly +1 or -1 |
| INEX2 | general inexact condition; may also be set for an exact result [UNDEF] (U-FI-8) |

- Source +1: +inf with DZ. Source -1: -inf with DZ. The manuals print the opposite signs [ERRATUM?] (E-FI-3).

### 2.2.3 Exponential

Overflow and underflow limits at extended precision, own arithmetic (the
manuals give none; largest finite number just under 2^16384, smallest
normalized number 2^-16383 as `fpu-model.md` defines it [GK]):

| instruction | overflows for a source above about | underflows for a source below about |
| --- | --- | --- |
| FETOX | +11 356.5 | -11 355.8 |
| FTWOTOX | +16 384 | -16 383 |
| FTENTOX | +4 932.08 | -4 931.77 |
| FETOXM1 | +11 356.5 | tends to -1.0; underflows only for a tiny source |

At single and double precision the limits follow from those formats.

### FETOX: e to the power x

FPUM 4-40; PRM 5-40.

- Syntax: `FETOX.<fmt> <ea>,FPn`; `FETOX.X FPm,FPn`; `FETOX.X FPn` (FPm = FPn). `<fmt>` is B, W, L, S, D, X or P.
- Monadic. Operation: FPn := e to the power of the source.
- Encoding, `<ea>` to FPn:

  `ENC: 1111 iii0 00mm mrrr`
  `EXT1: 010s ssdd d001 0000`

- Encoding, FPm to FPn:

  `ENC: 1111 iii0 0000 0000`
  `EXT1: 000s ssdd d001 0000`

| source | + in range | - in range | +0 | -0 | +inf | -inf |
| --- | --- | --- | --- | --- | --- | --- |
| result | power | power | +1.0 | +1.0 | +inf | +0.0 |

- EXC bits (BSUN cleared; SNAN and INEX1 by the common rules):

| bit | set when |
| --- | --- |
| OPERR | never (cleared) |
| OVFL | general overflow condition |
| UNFL | general underflow condition |
| DZ | never (cleared) |
| INEX2 | general inexact condition; may also be set for an exact result [UNDEF] (U-FI-8) |

- The PRM second word is wrong [ERRATUM?] (E-FI-13).

### FETOXM1: e to the power x, minus 1

FPUM 4-42; PRM 5-43.

- Syntax: `FETOXM1.<fmt> <ea>,FPn`; `FETOXM1.X FPm,FPn`; `FETOXM1.X FPn` (FPm = FPn). `<fmt>` is B, W, L, S, D, X or P.
- Monadic. Operation: FPn := (e to the power of the source) - 1, accurate for a small source.
- Encoding, `<ea>` to FPn:

  `ENC: 1111 iii0 00mm mrrr`
  `EXT1: 010s ssdd d000 1000`

- Encoding, FPm to FPn:

  `ENC: 1111 iii0 0000 0000`
  `EXT1: 000s ssdd d000 1000`

| source | + in range | - in range | +0 | -0 | +inf | -inf |
| --- | --- | --- | --- | --- | --- | --- |
| result | power - 1 | power - 1 | +0.0 | -0.0 | +inf | -1.0 |

- EXC bits (BSUN cleared; SNAN and INEX1 by the common rules):

| bit | set when |
| --- | --- |
| OPERR | never (cleared) |
| OVFL | general overflow condition |
| UNFL | general underflow condition (a very small source) |
| DZ | never (cleared) |
| INEX2 | general inexact condition; may also be set for an exact result [UNDEF] (U-FI-8) |

- The PRM second word is wrong [ERRATUM?] (E-FI-13).

### FTWOTOX: 2 to the power x

FPUM 4-118; PRM 5-150.

- Syntax: `FTWOTOX.<fmt> <ea>,FPn`; `FTWOTOX.X FPm,FPn`; `FTWOTOX.X FPn` (FPm = FPn). `<fmt>` is B, W, L, S, D, X or P.
- Monadic. Operation: FPn := 2 to the power of the source.
- Encoding, `<ea>` to FPn:

  `ENC: 1111 iii0 00mm mrrr`
  `EXT1: 010s ssdd d001 0001`

- Encoding, FPm to FPn:

  `ENC: 1111 iii0 0000 0000`
  `EXT1: 000s ssdd d001 0001`

| source | + in range | - in range | +0 | -0 | +inf | -inf |
| --- | --- | --- | --- | --- | --- | --- |
| result | power | power | +1.0 | +1.0 | +inf | +0.0 |

- EXC bits (BSUN cleared; SNAN and INEX1 by the common rules):

| bit | set when |
| --- | --- |
| OPERR | never (cleared) |
| OVFL | general overflow condition |
| UNFL | general underflow condition |
| DZ | never (cleared) |
| INEX2 | general inexact condition; may also be set for an exact result [UNDEF] (U-FI-8) |

- For an integer power FSCALE is exact and faster.

### FTENTOX: 10 to the power x

FPUM 4-112; PRM 5-142.

- Syntax: `FTENTOX.<fmt> <ea>,FPn`; `FTENTOX.X FPm,FPn`; `FTENTOX.X FPn` (FPm = FPn). `<fmt>` is B, W, L, S, D, X or P.
- Monadic. Operation: FPn := 10 to the power of the source.
- Encoding, `<ea>` to FPn:

  `ENC: 1111 iii0 00mm mrrr`
  `EXT1: 010s ssdd d001 0010`

- Encoding, FPm to FPn:

  `ENC: 1111 iii0 0000 0000`
  `EXT1: 000s ssdd d001 0010`

| source | + in range | - in range | +0 | -0 | +inf | -inf |
| --- | --- | --- | --- | --- | --- | --- |
| result | power | power | +1.0 | +1.0 | +inf | +0.0 |

- EXC bits (BSUN cleared; SNAN and INEX1 by the common rules):

| bit | set when |
| --- | --- |
| OPERR | never (cleared) |
| OVFL | general overflow condition |
| UNFL | general underflow condition |
| DZ | never (cleared) |
| INEX2 | general inexact condition; may also be set for an exact result [UNDEF] (U-FI-8) |

- For the powers in the constant ROM, FMOVECR gives the correctly rounded value.

### 2.2.4 Logarithms

### FLOGN: natural logarithm

FPUM 4-56; PRM 5-64.

- Syntax: `FLOGN.<fmt> <ea>,FPn`; `FLOGN.X FPm,FPn`; `FLOGN.X FPn` (FPm = FPn). `<fmt>` is B, W, L, S, D, X or P.
- Monadic. Operation: FPn := logarithm of the source, base e.
- Encoding, `<ea>` to FPn:

  `ENC: 1111 iii0 00mm mrrr`
  `EXT1: 010s ssdd d001 0100`

- Encoding, FPm to FPn:

  `ENC: 1111 iii0 0000 0000`
  `EXT1: 000s ssdd d001 0100`

| source | + in range | - in range | +0 | -0 | +inf | -inf |
| --- | --- | --- | --- | --- | --- | --- |
| result | logarithm | NAN, OPERR | -inf, DZ | -inf, DZ | +inf | NAN, OPERR |

- EXC bits (BSUN cleared; SNAN and INEX1 by the common rules):

| bit | set when |
| --- | --- |
| OPERR | source negative and not zero (-inf included) |
| OVFL | never (cleared) |
| UNFL | never (cleared) |
| DZ | source is +0 or -0 |
| INEX2 | general inexact condition; may also be set for an exact result [UNDEF] (U-FI-8) |

- A source of +1 gives +0.0 [UNDEF] (U-FI-20).
- OVFL and UNFL cannot occur: the result for a non-zero source is at most 16 446 and, unless zero, at least about 2^-66 in magnitude (own arithmetic).

### FLOG10: logarithm to base 10

FPUM 4-52; PRM 5-58.

- Syntax: `FLOG10.<fmt> <ea>,FPn`; `FLOG10.X FPm,FPn`; `FLOG10.X FPn` (FPm = FPn). `<fmt>` is B, W, L, S, D, X or P.
- Monadic. Operation: FPn := logarithm of the source, base 10.
- Encoding, `<ea>` to FPn:

  `ENC: 1111 iii0 00mm mrrr`
  `EXT1: 010s ssdd d001 0101`

- Encoding, FPm to FPn:

  `ENC: 1111 iii0 0000 0000`
  `EXT1: 000s ssdd d001 0101`

| source | + in range | - in range | +0 | -0 | +inf | -inf |
| --- | --- | --- | --- | --- | --- | --- |
| result | logarithm | NAN, OPERR | -inf, DZ | -inf, DZ | +inf | NAN, OPERR |

- EXC bits (BSUN cleared; SNAN and INEX1 by the common rules):

| bit | set when |
| --- | --- |
| OPERR | source negative and not zero (-inf included) |
| OVFL | never (cleared) |
| UNFL | never (cleared) |
| DZ | source is +0 or -0 |
| INEX2 | general inexact condition; may also be set for an exact result [UNDEF] (U-FI-8) |

- A source of +1 gives +0.0 [UNDEF] (U-FI-20).
- OVFL and UNFL cannot occur: the result for a non-zero source is at most 16 446 and, unless zero, at least about 2^-66 in magnitude (own arithmetic).

### FLOG2: logarithm to base 2

FPUM 4-54; PRM 5-61.

- Syntax: `FLOG2.<fmt> <ea>,FPn`; `FLOG2.X FPm,FPn`; `FLOG2.X FPn` (FPm = FPn). `<fmt>` is B, W, L, S, D, X or P.
- Monadic. Operation: FPn := logarithm of the source, base 2.
- Encoding, `<ea>` to FPn:

  `ENC: 1111 iii0 00mm mrrr`
  `EXT1: 010s ssdd d001 0110`

- Encoding, FPm to FPn:

  `ENC: 1111 iii0 0000 0000`
  `EXT1: 000s ssdd d001 0110`

| source | + in range | - in range | +0 | -0 | +inf | -inf |
| --- | --- | --- | --- | --- | --- | --- |
| result | logarithm | NAN, OPERR | -inf, DZ | -inf, DZ | +inf | NAN, OPERR |

- EXC bits (BSUN cleared; SNAN and INEX1 by the common rules):

| bit | set when |
| --- | --- |
| OPERR | source negative and not zero (-inf included) |
| OVFL | never (cleared) |
| UNFL | never (cleared) |
| DZ | source is +0 or -0 |
| INEX2 | general inexact condition; may also be set for an exact result [UNDEF] (U-FI-8) |

- A source of +1 gives +0.0 [UNDEF] (U-FI-20).
- OVFL and UNFL cannot occur: the result for a non-zero source is at most 16 446 and, unless zero, at least about 2^-66 in magnitude (own arithmetic).

### FLOGNP1: natural logarithm of x + 1

FPUM 4-58; PRM 5-67.

- Syntax: `FLOGNP1.<fmt> <ea>,FPn`; `FLOGNP1.X FPm,FPn`; `FLOGNP1.X FPn` (FPm = FPn). `<fmt>` is B, W, L, S, D, X or P.
- Monadic. Operation: FPn := natural logarithm of (source + 1), accurate for a small source.
- Encoding, `<ea>` to FPn:

  `ENC: 1111 iii0 00mm mrrr`
  `EXT1: 010s ssdd d000 0110`

- Encoding, FPm to FPn:

  `ENC: 1111 iii0 0000 0000`
  `EXT1: 000s ssdd d000 0110`

| source | + in range | - in range | +0 | -0 | +inf | -inf |
| --- | --- | --- | --- | --- | --- | --- |
| result | logarithm | logarithm; see below for -1 and below | +0.0 | -0.0 | +inf | NAN, OPERR |

- EXC bits (BSUN cleared; SNAN and INEX1 by the common rules):

| bit | set when |
| --- | --- |
| OPERR | source < -1 (-inf included) |
| OVFL | never (cleared) |
| UNFL | general underflow condition (a very small source) |
| DZ | source is exactly -1 |
| INEX2 | general inexact condition; may also be set for an exact result [UNDEF] (U-FI-8) |

- Source -1: -inf with DZ [ERRATUM?] (E-FI-4). Source below -1: NAN with OPERR.

---

# 3. Dyadic instructions

Two operands: the destination FPn (read first, then overwritten) and the
source. Order matters: the operation is always "FPn op source". In the
tables the row is FPn, the column the source. If either operand is a NAN
see 1.3.

### FADD: add

FPUM 4-20; PRM 5-11.

- Syntax: `FADD.<fmt> <ea>,FPn`; `FADD.X FPm,FPn`. `<fmt>` is B, W, L, S, D, X or P.
- Dyadic. Operation: FPn := FPn + source.
- Encoding, `<ea>` to FPn:

  `ENC: 1111 iii0 00mm mrrr`
  `EXT1: 010s ssdd d010 0010`

- Encoding, FPm to FPn:

  `ENC: 1111 iii0 0000 0000`
  `EXT1: 000s ssdd d010 0010`

| FPn \ source | + in range | - in range | +0 | -0 | +inf | -inf |
| --- | --- | --- | --- | --- | --- | --- |
| **+ in range** | sum | sum | sum | sum | +inf | -inf |
| **- in range** | sum | sum | sum | sum | +inf | -inf |
| **+0** | sum | sum | +0.0 | 0.0 (1) | +inf | -inf |
| **-0** | sum | sum | 0.0 (1) | -0.0 | +inf | -inf |
| **+inf** | +inf | +inf | +inf | +inf | +inf | NAN, OPERR |
| **-inf** | -inf | -inf | -inf | -inf | NAN, OPERR | -inf |

- EXC bits (BSUN cleared; SNAN and INEX1 by the common rules):

| bit | set when |
| --- | --- |
| OPERR | both operands are infinities of opposite sign |
| OVFL | general overflow condition |
| UNFL | general underflow condition |
| DZ | never (cleared) |
| INEX2 | general inexact condition |

- (1) +0.0 in RN, RZ and RP; -0.0 in RM. The same holds when an in-range sum or difference is exactly zero [GK, IEEE 754].

### FSUB: subtract

FPUM 4-106; PRM 5-132.

- Syntax: `FSUB.<fmt> <ea>,FPn`; `FSUB.X FPm,FPn`. `<fmt>` is B, W, L, S, D, X or P.
- Dyadic. Operation: FPn := FPn - source.
- Encoding, `<ea>` to FPn:

  `ENC: 1111 iii0 00mm mrrr`
  `EXT1: 010s ssdd d010 1000`

- Encoding, FPm to FPn:

  `ENC: 1111 iii0 0000 0000`
  `EXT1: 000s ssdd d010 1000`

| FPn \ source | + in range | - in range | +0 | -0 | +inf | -inf |
| --- | --- | --- | --- | --- | --- | --- |
| **+ in range** | difference | difference | difference | difference | -inf | +inf |
| **- in range** | difference | difference | difference | difference | -inf | +inf |
| **+0** | difference | difference | 0.0 (1) | +0.0 | -inf | +inf |
| **-0** | difference | difference | -0.0 | 0.0 (1) | -inf | +inf |
| **+inf** | +inf | +inf | +inf | +inf | NAN, OPERR | +inf |
| **-inf** | -inf | -inf | -inf | -inf | -inf | NAN, OPERR |

- EXC bits (BSUN cleared; SNAN and INEX1 by the common rules):

| bit | set when |
| --- | --- |
| OPERR | both operands are infinities of the same sign |
| OVFL | general overflow condition |
| UNFL | general underflow condition |
| DZ | never (cleared) |
| INEX2 | general inexact condition |

- (1) +0.0 in RN, RZ and RP; -0.0 in RM. The same holds when an in-range sum or difference is exactly zero [GK, IEEE 754].
- The two cells with zeros of unlike sign are misprinted in both manuals, in different ways [ERRATUM?] (E-FI-6).

### FMUL: multiply

FPUM 4-78; PRM 5-94.

- Syntax: `FMUL.<fmt> <ea>,FPn`; `FMUL.X FPm,FPn`. `<fmt>` is B, W, L, S, D, X or P.
- Dyadic. Operation: FPn := FPn times source. The sign is the exclusive OR of the signs.
- Encoding, `<ea>` to FPn:

  `ENC: 1111 iii0 00mm mrrr`
  `EXT1: 010s ssdd d010 0011`

- Encoding, FPm to FPn:

  `ENC: 1111 iii0 0000 0000`
  `EXT1: 000s ssdd d010 0011`

| FPn \ source | + in range | - in range | +0 | -0 | +inf | -inf |
| --- | --- | --- | --- | --- | --- | --- |
| **+ in range** | product | product | +0.0 | -0.0 | +inf | -inf |
| **- in range** | product | product | -0.0 | +0.0 | -inf | +inf |
| **+0** | +0.0 | -0.0 | +0.0 | -0.0 | NAN, OPERR | NAN, OPERR |
| **-0** | -0.0 | +0.0 | -0.0 | +0.0 | NAN, OPERR | NAN, OPERR |
| **+inf** | +inf | -inf | NAN, OPERR | NAN, OPERR | +inf | -inf |
| **-inf** | -inf | +inf | NAN, OPERR | NAN, OPERR | -inf | +inf |

- EXC bits (BSUN cleared; SNAN and INEX1 by the common rules):

| bit | set when |
| --- | --- |
| OPERR | one operand is zero and the other an infinity |
| OVFL | general overflow condition |
| UNFL | general underflow condition |
| DZ | never (cleared) |
| INEX2 | general inexact condition |

### FDIV: divide

FPUM 4-38; PRM 5-36.

- Syntax: `FDIV.<fmt> <ea>,FPn`; `FDIV.X FPm,FPn`. `<fmt>` is B, W, L, S, D, X or P.
- Dyadic. Operation: FPn := FPn / source. The sign is the exclusive OR of the signs.
- Encoding, `<ea>` to FPn:

  `ENC: 1111 iii0 00mm mrrr`
  `EXT1: 010s ssdd d010 0000`

- Encoding, FPm to FPn:

  `ENC: 1111 iii0 0000 0000`
  `EXT1: 000s ssdd d010 0000`

| FPn \ source | + in range | - in range | +0 | -0 | +inf | -inf |
| --- | --- | --- | --- | --- | --- | --- |
| **+ in range** | quotient | quotient | +inf, DZ | -inf, DZ | +0.0 | -0.0 |
| **- in range** | quotient | quotient | -inf, DZ | +inf, DZ | -0.0 | +0.0 |
| **+0** | +0.0 | -0.0 | NAN, OPERR | NAN, OPERR | +0.0 | -0.0 |
| **-0** | -0.0 | +0.0 | NAN, OPERR | NAN, OPERR | -0.0 | +0.0 |
| **+inf** | +inf | -inf | +inf | -inf | NAN, OPERR | NAN, OPERR |
| **-inf** | -inf | +inf | -inf | +inf | NAN, OPERR | NAN, OPERR |

- EXC bits (BSUN cleared; SNAN and INEX1 by the common rules):

| bit | set when |
| --- | --- |
| OPERR | 0 / 0 or infinity / infinity |
| OVFL | general overflow condition |
| UNFL | general underflow condition |
| DZ | source is zero and FPn is in range (non-zero, finite) |
| INEX2 | general inexact condition |

- Infinity divided by zero is an infinity without DZ.
- The cell (+0) / (- in range) is misprinted in both manuals [ERRATUM?] (E-FI-7).

### FSGLMUL: single precision multiply

FPUM 4-96; PRM 5-115.

- Syntax: `FSGLMUL.<fmt> <ea>,FPn`; `FSGLMUL.X FPm,FPn`. `<fmt>` is B, W, L, S, D, X or P.
- Dyadic. Operation: FPn := FPn times source, with a single precision mantissa.
- Encoding, `<ea>` to FPn:

  `ENC: 1111 iii0 00mm mrrr`
  `EXT1: 010s ssdd d010 0111`

- Encoding, FPm to FPn:

  `ENC: 1111 iii0 0000 0000`
  `EXT1: 000s ssdd d010 0111`

| FPn \ source | + in range | - in range | +0 | -0 | +inf | -inf |
| --- | --- | --- | --- | --- | --- | --- |
| **+ in range** | product | product | +0.0 | -0.0 | +inf | -inf |
| **- in range** | product | product | -0.0 | +0.0 | -inf | +inf |
| **+0** | +0.0 | -0.0 | +0.0 | -0.0 | NAN, OPERR | NAN, OPERR |
| **-0** | -0.0 | +0.0 | -0.0 | +0.0 | NAN, OPERR | NAN, OPERR |
| **+inf** | +inf | -inf | NAN, OPERR | NAN, OPERR | +inf | -inf |
| **-inf** | -inf | +inf | NAN, OPERR | NAN, OPERR | -inf | +inf |

- EXC bits (BSUN cleared; SNAN and INEX1 by the common rules):

| bit | set when |
| --- | --- |
| OPERR | one operand is zero and the other an infinity |
| OVFL | general overflow condition, extended range |
| UNFL | general underflow condition, extended range |
| DZ | never (cleared) |
| INEX2 | the product of the cut operands does not fit the 24-bit result |

- The FPCR precision is ignored; the FPCR mode is used.
- Each operand mantissa is first cut (not rounded) to 24 bits; its exponent is used at full extended range [ERRATUM?] (E-FI-9). With operands that are exact in single precision nothing is lost; with others the manual does not guarantee the accuracy.
- The result mantissa is rounded to 24 bits and stored in extended format. The exponent range, and with it the OVFL and UNFL thresholds, is that of extended precision, so the result can be outside the single range.
- Order (FPUM 4-15): underflow test against the extended range, round to 24 bits, denormalize if needed, overflow test against the extended range. The default results on OVFL and UNFL are those of extended precision, with a full 64-bit mantissa.

### FSGLDIV: single precision divide

FPUM 4-94; PRM 5-112.

- Syntax: `FSGLDIV.<fmt> <ea>,FPn`; `FSGLDIV.X FPm,FPn`. `<fmt>` is B, W, L, S, D, X or P.
- Dyadic. Operation: FPn := FPn / source, with a single precision mantissa.
- Encoding, `<ea>` to FPn:

  `ENC: 1111 iii0 00mm mrrr`
  `EXT1: 010s ssdd d010 0100`

- Encoding, FPm to FPn:

  `ENC: 1111 iii0 0000 0000`
  `EXT1: 000s ssdd d010 0100`

| FPn \ source | + in range | - in range | +0 | -0 | +inf | -inf |
| --- | --- | --- | --- | --- | --- | --- |
| **+ in range** | quotient | quotient | +inf, DZ | -inf, DZ | +0.0 | -0.0 |
| **- in range** | quotient | quotient | -inf, DZ | +inf, DZ | -0.0 | +0.0 |
| **+0** | +0.0 | -0.0 | NAN, OPERR | NAN, OPERR | +0.0 | -0.0 |
| **-0** | -0.0 | +0.0 | NAN, OPERR | NAN, OPERR | -0.0 | +0.0 |
| **+inf** | +inf | -inf | +inf | -inf | NAN, OPERR | NAN, OPERR |
| **-inf** | -inf | +inf | -inf | +inf | NAN, OPERR | NAN, OPERR |

- EXC bits (BSUN cleared; SNAN and INEX1 by the common rules):

| bit | set when |
| --- | --- |
| OPERR | 0 / 0 or infinity / infinity |
| OVFL | general overflow condition, extended range |
| UNFL | general underflow condition, extended range |
| DZ | source is zero and FPn is in range (non-zero, finite) |
| INEX2 | the quotient of the cut operands does not fit the 24-bit result |

- The FPCR precision is ignored; the FPCR mode is used.
- Each operand mantissa is first cut (not rounded) to 24 bits; its exponent is used at full extended range [ERRATUM?] (E-FI-9). With operands that are exact in single precision nothing is lost; with others the manual does not guarantee the accuracy.
- The result mantissa is rounded to 24 bits and stored in extended format. The exponent range, and with it the OVFL and UNFL thresholds, is that of extended precision, so the result can be outside the single range.
- Order (FPUM 4-15): underflow test against the extended range, round to 24 bits, denormalize if needed, overflow test against the extended range. The default results on OVFL and UNFL are those of extended precision, with a full 64-bit mantissa.
- The PRM page has a sentence that contradicts this [ERRATUM?] (E-FI-10).

### FMOD: modulo remainder

FPUM 4-60; PRM 5-70.

- Syntax: `FMOD.<fmt> <ea>,FPn`; `FMOD.X FPm,FPn`. `<fmt>` is B, W, L, S, D, X or P.
- Dyadic. Operation: FPn := FPn - (source times N), where N = FPn / source rounded to an integer in RZ. The FPCR mode does not affect N.
- Encoding, `<ea>` to FPn:

  `ENC: 1111 iii0 00mm mrrr`
  `EXT1: 010s ssdd d010 0001`

- Encoding, FPm to FPn:

  `ENC: 1111 iii0 0000 0000`
  `EXT1: 000s ssdd d010 0001`

| FPn \ source | + in range | - in range | +0 | -0 | +inf | -inf |
| --- | --- | --- | --- | --- | --- | --- |
| **+ in range** | remainder | remainder | NAN, OPERR | NAN, OPERR | FPn (1) | FPn (1) |
| **- in range** | remainder | remainder | NAN, OPERR | NAN, OPERR | FPn (1) | FPn (1) |
| **+0** | +0.0 | +0.0 | NAN, OPERR | NAN, OPERR | +0.0 | +0.0 |
| **-0** | -0.0 | -0.0 | NAN, OPERR | NAN, OPERR | -0.0 | -0.0 |
| **+inf** | NAN, OPERR | NAN, OPERR | NAN, OPERR | NAN, OPERR | NAN, OPERR | NAN, OPERR |
| **-inf** | NAN, OPERR | NAN, OPERR | NAN, OPERR | NAN, OPERR | NAN, OPERR | NAN, OPERR |

- EXC bits (BSUN cleared; SNAN and INEX1 by the common rules):

| bit | set when |
| --- | --- |
| OPERR | source is zero, or FPn is an infinity |
| OVFL | never at extended precision; otherwise general overflow condition |
| UNFL | general underflow condition |
| DZ | never (cleared) |
| INEX2 | never at extended precision; otherwise general inexact condition |

- The result has the sign of FPn and a magnitude below |source|.
- (1) FPn is returned unchanged in value, but goes through the common post-processing at the FPCR precision, so it can be rounded.
- Quotient byte: bit 23 is the sign of N, the exclusive OR of the operand signs; bits 22 to 16 are the seven least significant bits of |N|. N can be very large; only its low seven bits are kept, but they must be exact. Special operands: [UNDEF] (U-FI-6).
- The remainder is always exact before post-processing. A zero remainder: [UNDEF] (U-FI-19).
- The notes and the bit lists of the manuals disagree [ERRATUM?] (E-FI-8).
- The PRM second word is wrong [ERRATUM?] (E-FI-13).

### FREM: IEEE remainder

FPUM 4-84; PRM 5-104.

- Syntax: `FREM.<fmt> <ea>,FPn`; `FREM.X FPm,FPn`. `<fmt>` is B, W, L, S, D, X or P.
- Dyadic. Operation: FPn := FPn - (source times N), where N = FPn / source rounded to the nearest integer, ties to even. The FPCR mode does not affect N.
- Encoding, `<ea>` to FPn:

  `ENC: 1111 iii0 00mm mrrr`
  `EXT1: 010s ssdd d010 0101`

- Encoding, FPm to FPn:

  `ENC: 1111 iii0 0000 0000`
  `EXT1: 000s ssdd d010 0101`

| FPn \ source | + in range | - in range | +0 | -0 | +inf | -inf |
| --- | --- | --- | --- | --- | --- | --- |
| **+ in range** | remainder | remainder | NAN, OPERR | NAN, OPERR | FPn (1) | FPn (1) |
| **- in range** | remainder | remainder | NAN, OPERR | NAN, OPERR | FPn (1) | FPn (1) |
| **+0** | +0.0 | +0.0 | NAN, OPERR | NAN, OPERR | +0.0 | +0.0 |
| **-0** | -0.0 | -0.0 | NAN, OPERR | NAN, OPERR | -0.0 | -0.0 |
| **+inf** | NAN, OPERR | NAN, OPERR | NAN, OPERR | NAN, OPERR | NAN, OPERR | NAN, OPERR |
| **-inf** | NAN, OPERR | NAN, OPERR | NAN, OPERR | NAN, OPERR | NAN, OPERR | NAN, OPERR |

- EXC bits (BSUN cleared; SNAN and INEX1 by the common rules):

| bit | set when |
| --- | --- |
| OPERR | source is zero, or FPn is an infinity |
| OVFL | never at extended precision; otherwise general overflow condition |
| UNFL | general underflow condition |
| DZ | never (cleared) |
| INEX2 | never at extended precision; otherwise general inexact condition |

- The magnitude of the result is at most half of |source|; its sign can differ from that of FPn.
- (1) FPn is returned unchanged in value, but goes through the common post-processing at the FPCR precision, so it can be rounded.
- Quotient byte: bit 23 is the sign of N, the exclusive OR of the operand signs; bits 22 to 16 are the seven least significant bits of |N|. N can be very large; only its low seven bits are kept, but they must be exact. Special operands: [UNDEF] (U-FI-6).
- The remainder is always exact before post-processing. A zero remainder: [UNDEF] (U-FI-19).
- The notes and the bit lists of the manuals disagree [ERRATUM?] (E-FI-8).
- Example: 11 and source 4: FMOD gives 3 with N = 2; FREM gives -1 with N = 3.

### FSCALE: scale exponent

FPUM 4-90; PRM 5-107.

- Syntax: `FSCALE.<fmt> <ea>,FPn`; `FSCALE.X FPm,FPn`. `<fmt>` is B, W, L, S, D, X or P.
- Dyadic. Operation: FPn := FPn times 2 to the power INT(source), where INT removes the fraction (RZ), whatever the FPCR mode.
- Encoding, `<ea>` to FPn:

  `ENC: 1111 iii0 00mm mrrr`
  `EXT1: 010s ssdd d010 0110`

- Encoding, FPm to FPn:

  `ENC: 1111 iii0 0000 0000`
  `EXT1: 000s ssdd d010 0110`

| FPn \ source | + in range | - in range | +0 | -0 | +inf | -inf |
| --- | --- | --- | --- | --- | --- | --- |
| **+ in range** | scaled | scaled | FPn (1) | FPn (1) | NAN, OPERR | NAN, OPERR |
| **- in range** | scaled | scaled | FPn (1) | FPn (1) | NAN, OPERR | NAN, OPERR |
| **+0** | +0.0 | +0.0 | +0.0 | +0.0 | NAN, OPERR | NAN, OPERR |
| **-0** | -0.0 | -0.0 | -0.0 | -0.0 | NAN, OPERR | NAN, OPERR |
| **+inf** | +inf | +inf | +inf | +inf | NAN, OPERR | NAN, OPERR |
| **-inf** | -inf | -inf | -inf | -inf | NAN, OPERR | NAN, OPERR |

- EXC bits (BSUN cleared; SNAN and INEX1 by the common rules):

| bit | set when |
| --- | --- |
| OPERR | source is an infinity (and FPn is not a NAN) |
| OVFL | general overflow condition |
| UNFL | general underflow condition |
| DZ | never (cleared) |
| INEX2 | general inexact condition [ERRATUM?] (E-FI-8) |

- (1) FPn is returned unchanged in value but goes through the common post-processing. This also holds for a source with |source| < 1.
- |source| >= 2^14 always overflows or underflows [UNDEF] (U-FI-15).
- A fraction in the source is dropped without setting INEX2.

### FCMP: compare

FPUM 4-30; PRM 5-25.

- Syntax: `FCMP.<fmt> <ea>,FPn`; `FCMP.X FPm,FPn`. `<fmt>` is B, W, L, S, D, X or P.
- Dyadic. Operation: set FPCC from FPn compared with the source. No register is written.
- Encoding, `<ea>` to FPn:

  `ENC: 1111 iii0 00mm mrrr`
  `EXT1: 010s ssdd d011 1000`

- Encoding, FPm to FPn:

  `ENC: 1111 iii0 0000 0000`
  `EXT1: 000s ssdd d011 1000`

| FPn \ source | + in range | - in range | +0 | -0 | +inf | -inf |
| --- | --- | --- | --- | --- | --- | --- |
| **+ in range** | {N} none {Z} (1) | none | none | none | N | none |
| **- in range** | N | {N} none {NZ} (1) | N | N | N | none |
| **+0** | N | none | Z | Z | N | none |
| **-0** | N | none | NZ | NZ | N | none |
| **+inf** | none | none | none | none | Z | none |
| **-inf** | N | N | N | N | N | NZ |

- EXC bits (BSUN cleared; SNAN and INEX1 by the common rules):

| bit | set when |
| --- | --- |
| OPERR | never (cleared) |
| OVFL | never (cleared) |
| UNFL | never (cleared) |
| DZ | never (cleared) |
| INEX2 | never (cleared) |

- The cells show the FPCC bits that are set; the others are cleared. (1) N if FPn < source, none if FPn > source, the third entry if they are equal.
- Rule: if FPn < source, N. If equal, Z, and N as well if FPn is negative (so (-0) compared with (+0) gives NZ, and -inf with -inf gives NZ). If FPn > source, none.
- I is always cleared, even for infinities. Two like infinities compare equal; there is no OPERR.
- If either operand is a NAN, only NAN is set, with N as the sign of the NAN that the rules of 1.3 select.
- The comparison is exact, on the full extended values. The FPCR precision and mode have no effect, and neither operand is rounded. It is not a subtraction: overflow and underflow cannot occur.
- The PRM second word is wrong [ERRATUM?] (E-FI-13).

---

# 4. Constant ROM

### FMOVECR: move constant to register

FPUM 4-70, 4-71; PRM 5-83, 5-84.

- Syntax: `FMOVECR.X #offset,FPn`.
- Operation: FPn := constant at the 7-bit offset, rounded to the FPCR precision and mode.
- Encoding (`ooooooo` is the offset; the EA field is unused and should be zero):

  `ENC: 1111 iii0 0000 0000`
  `EXT1: 0101 11dd dooo oooo`

- EXC bits (BSUN cleared; SNAN and INEX1 by the common rules):

| bit | set when |
| --- | --- |
| OPERR | never (cleared) |
| OVFL | never at extended precision; otherwise general overflow condition [UNDEF] (U-FI-2) |
| UNFL | never (cleared) |
| DZ | never (cleared) |
| INEX2 | the constant is not exact at the FPCR precision [UNDEF] (U-FI-12) |

- SNAN and INEX1 are always cleared as well. OVFL is listed as cleared; the
  powers of ten from 10^64 at single precision, and from 10^512 at double,
  are outside the range of the format. The common post-processing then
  applies and sets OVFL [UNDEF] (U-FI-2).
- FPCC is set from the result.

The manuals name the constants but print no patterns [UNDEF] (U-FI-11). The patterns
below were computed for this file with exact integer and rational
arithmetic: series for pi, e, ln 2 and ln 10 to 400 bits, then rounding to
64 bits. "To nearest" is the value for RN at extended precision. The
"rounding" column gives the directed modes at extended precision: where the nearest
value was rounded up, RZ and RM give the mantissa one lower and RP gives
the one shown; where it was rounded down, RP gives one higher and RZ and
RM the one shown.

| offset | constant | 96-bit extended pattern, to nearest | rounding | exact in D | exact in S |
| --- | --- | --- | --- | --- | --- |
| `$00` | pi | `$4000 0000 C90F DAA2 2168 C235` | up | no | no |
| `$0B` | log10(2) | `$3FFD 0000 9A20 9A84 FBCF F799` | up | no | no |
| `$0C` | e | `$4000 0000 ADF8 5458 A2BB 4A9B` | up | no | no |
| `$0D` | log2(e) | `$3FFF 0000 B8AA 3B29 5C17 F0BC` | up | no | no |
| `$0E` | log10(e) | `$3FFD 0000 DE5B D8A9 3728 7195` | down | no | no |
| `$0F` | 0.0 | `$0000 0000 0000 0000 0000 0000` | exact | yes | yes |
| `$30` | ln 2 | `$3FFE 0000 B172 17F7 D1CF 79AC` | up | no | no |
| `$31` | ln 10 | `$4000 0000 935D 8DDD AAA8 AC17` | up | no | no |
| `$32` | 10^0 | `$3FFF 0000 8000 0000 0000 0000` | exact | yes | yes |
| `$33` | 10^1 | `$4002 0000 A000 0000 0000 0000` | exact | yes | yes |
| `$34` | 10^2 | `$4005 0000 C800 0000 0000 0000` | exact | yes | yes |
| `$35` | 10^4 | `$400C 0000 9C40 0000 0000 0000` | exact | yes | yes |
| `$36` | 10^8 | `$4019 0000 BEBC 2000 0000 0000` | exact | yes | yes |
| `$37` | 10^16 | `$4034 0000 8E1B C9BF 0400 0000` | exact | yes | no |
| `$38` | 10^32 | `$4069 0000 9DC5 ADA8 2B70 B59E` | up | no | no |
| `$39` | 10^64 | `$40D3 0000 C278 1F49 FFCF A6D5` | down | no | out of range |
| `$3A` | 10^128 | `$41A8 0000 93BA 47C9 80E9 8CE0` | up | no | out of range |
| `$3B` | 10^256 | `$4351 0000 AA7E EBFB 9DF9 DE8E` | up | no | out of range |
| `$3C` | 10^512 | `$46A3 0000 E319 A0AE A60E 91C7` | up | out of range | out of range |
| `$3D` | 10^1024 | `$4D48 0000 C976 7586 8175 0C17` | down | out of range | out of range |
| `$3E` | 10^2048 | `$5A92 0000 9E8B 3B5D C53D 5DE5` | up | out of range | out of range |
| `$3F` | 10^4096 | `$7525 0000 C460 5202 8A20 979B` | up | out of range | out of range |

- All other offsets are reserved. The real ROM holds constants for its own
  microcode there, and they differ between mask sets [UNDEF] (U-FI-13).
- Powers 10^0 to 10^16 are exact at extended precision; 10^32 and above are
  not.

---

# 5. Moves

### FMOVE to FPn: move and convert

FPUM 4-62 to 4-64; PRM 5-73 to 5-76.

- Syntax: `FMOVE.<fmt> <ea>,FPn`; `FMOVE.X FPm,FPn`. `<fmt>` is B, W, L, S, D, X or P.
- Monadic, arithmetic. Operation: FPn := source, rounded to the FPCR precision and mode.
- Encoding, `<ea>` to FPn:

  `ENC: 1111 iii0 00mm mrrr`
  `EXT1: 010s ssdd d000 0000`

- Encoding, FPm to FPn:

  `ENC: 1111 iii0 0000 0000`
  `EXT1: 000s ssdd d000 0000`

| source | + in range | - in range | +0 | -0 | +inf | -inf |
| --- | --- | --- | --- | --- | --- | --- |
| result | +x | -x | +0.0 | -0.0 | +inf | -inf |

- EXC bits (BSUN cleared; SNAN and INEX1 by the common rules):

| bit | set when |
| --- | --- |
| OPERR | never (cleared) |
| OVFL | general overflow condition [ERRATUM?] (E-FI-1) |
| UNFL | general underflow condition [ERRATUM?] (E-FI-1) |
| DZ | never (cleared) |
| INEX2 | general inexact condition [ERRATUM?] (E-FI-1) |

- The register-to-register form is rounded too. To copy a register bit for bit, use FMOVEM.X or select extended precision.
- Source formats for which the move can be inexact (FPUM 4-62, checked on the page image):

| FPCR precision | B | W | L | S | D | X | P |
| --- | --- | --- | --- | --- | --- | --- | --- |
| single | no | no | yes | no | yes | yes | yes |
| double | no | no | no | no | no | yes | yes |
| extended | no | no | no | no | no | no | yes |

- An inexact P source sets INEX1 for the decimal conversion. INEX2 is set if the second rounding, to single or double, loses bits.

### FMOVE to an EA: convert and store

FPUM 4-64 to 4-67; PRM 5-77 to 5-79.

- Syntax: `FMOVE.<fmt> FPm,<ea>`; for P also `FMOVE.P FPm,<ea>{#k}` and `FMOVE.P FPm,<ea>{Dn}`.
- Operation: `<ea>` := FPm, rounded to the destination format in the FPCR mode. The FPCR precision is ignored.
- `fff` is the destination format, with the codes of 1.2; `sss` is FPm.

- Encoding, B, W, L, S, D, X (`fff` is not 011 or 111):

  `ENC: 1111 iii0 00mm mrrr`
  `EXT1: 011f ffss s000 0000`

- Encoding, P with a static k-factor (`kkkkkkk`, two's complement):

  `ENC: 1111 iii0 00mm mrrr`
  `EXT1: 0110 11ss skkk kkkk`

- Encoding, P with a dynamic k-factor (`nnn` is the Dn that holds it in bits 6 to 0; its other bits are ignored):

  `ENC: 1111 iii0 00mm mrrr`
  `EXT1: 0111 11ss snnn 0000`

| format | EA modes allowed |
| --- | --- |
| B, W, L, S | Dn, (An), (An)+, -(An), d16An, idxAn, absW, absL |
| D, X, P | (An), (An)+, -(An), d16An, idxAn, absW, absL |

- B and W to Dn: [UNDEF] (U-FI-16).
- FPCC and the quotient byte are not affected. EXC is written (BSUN and INEX1 cleared):

| bit | B, W, L | S, D, X | P |
| --- | --- | --- | --- |
| SNAN | FPm is a signalling NAN | same | same |
| OPERR | FPm is an infinity or a non-signalling NAN [ERRATUM?] (E-FI-14) (a signalling NAN sets SNAN only), or the rounded integer does not fit | never [ERRATUM?] (E-FI-15) | k > +17, or the decimal exponent needs more than 3 digits |
| OVFL | never | above the range of the destination format; never for X | never |
| UNFL | never | below the normalized range of the destination format; X: [UNDEF] (U-FI-18) | never |
| DZ | never | never | never |
| INEX2 | FPm is not an integer, and no OPERR [UNDEF] (U-FI-3) | rounding loses bits; never for X | the decimal string is not exact [UNDEF] (U-FI-3) |

What is stored:

| FPm | B, W, L | S, D, X | P |
| --- | --- | --- | --- |
| in range | the integer, two's complement | the rounded number, or the OVFL or UNFL default | the decimal string |
| +0, -0 | 0 | +0.0, -0.0 | zero with that sign |
| +inf, or integer too large | largest positive ($7F, $7FFF, $7FFFFFFF) | +inf | infinity pattern |
| -inf, or integer too small | largest negative ($80, $8000, $80000000) | -inf | infinity pattern with sign |
| NAN | the top 8, 16 or 32 bits of the 64-bit mantissa | NAN, with its mantissa cut to the format | NAN pattern |

- A signalling NAN is made non-signalling before it is stored.
- The memory operand is written in every case, also when the exception is enabled. The exception is reported after the store (`fpu-exceptions.md`).

k-factor (`fpu-model.md` defines the decimal format and the conversion):

| k | meaning |
| --- | --- |
| -64 to 0 | -k digits to the right of the decimal point, as in fixed-point output |
| +1 to +17 | k significant digits |
| +18 to +63 | OPERR; the string is made as for +17 |

Results for 12345.678765 (the value used in the FPUM example):

| k | digits and exponent stored |
| --- | --- |
| -5 | 1.234567877 E+4 |
| -3 | 1.2345679 E+4 |
| -1 | 1.23457 E+4 |
| 0 | 1.2346 E+4 |
| +1 | 1. E+4 |
| +3 | 1.23 E+4 |
| +5 | 1.2346 E+4 |

### FMOVE and FMOVEM of control registers

FPUM 4-68, 4-69, 4-76, 4-77; PRM 5-80 to 5-82, 5-91 to 5-93.

- Syntax: `FMOVE.L <ea>,FPcr`; `FMOVE.L FPcr,<ea>`; `FMOVEM.L <ea>,<list>`; `FMOVEM.L <list>,<ea>`. FPcr is FPCR, FPSR or FPIAR.
- FMOVE.L is FMOVEM.L with one register: the same encoding.
- Operation: each selected register is moved as 32 bits, with no conversion.

- Encoding, `<ea>` to control registers (`ppp` selects the registers):

  `ENC: 1111 iii0 00mm mrrr`
  `EXT1: 100p pp00 0000 0000`

- Encoding, control registers to `<ea>`:

  `ENC: 1111 iii0 00mm mrrr`
  `EXT1: 101p pp00 0000 0000`

The format box on FPUM 4-76 has a misprint in bits 15 and 14 [ERRATUM?] (E-FI-11).

| bit of `ppp` | register | order in memory, whatever the EA mode |
| --- | --- | --- |
| bit 12 | FPCR | first (lowest address) |
| bit 11 | FPSR | second |
| bit 10 | FPIAR | third |

| direction | EA modes allowed |
| --- | --- |
| to control registers | (An), (An)+, -(An), d16An, idxAn, absW, absL, d16PC, idxPC, imm; Dn if exactly one register is selected; An if FPIAR alone is selected |
| from control registers | (An), (An)+, -(An), d16An, idxAn, absW, absL; Dn if exactly one register is selected; An if FPIAR alone is selected |

- The PRM sentences are narrower than the tables [ERRATUM?] (E-FI-12).
- With -(An), An is first decremented by 4 times the number of registers, then the registers go up from there. With (An)+, An is incremented by the same amount afterwards.
- With imm and more than one register, the long words follow in the order of the table.
- Empty list: [UNDEF] (U-FI-14).
- FPSR: changes only if it is a destination, and then in all its implemented bits, EXC and AEXC included. EXC is otherwise not affected.
- Writing exception enable bits or EXC bits never causes an exception by itself, even if an enabled bit becomes set.
- Unimplemented bits read as 0 and are ignored on a write.
- FPIAR is not updated by this instruction, unless it is a destination.
- These instructions set no exception bit. Pending exceptions: [ERRATUM?] (E-FI-16).

### FMOVEM of data registers

FPUM 4-72 to 4-75; PRM 5-85 to 5-90.

- Syntax: `FMOVEM.X <list>,<ea>`; `FMOVEM.X Dn,<ea>`; `FMOVEM.X <ea>,<list>`; `FMOVEM.X <ea>,Dn`.
- Operation: each selected register is moved as 12 bytes in extended format. There is no conversion, no rounding and no NAN handling: signalling NANs, denormalized and unnormalized numbers pass unchanged.
- `LLLLLLLL` is the static list. `nnn` is the Dn that holds a dynamic list in bits 7 to 0; its other bits are ignored.

- Encoding, `<ea>` to registers, static list, control modes or (An)+:

  `ENC: 1111 iii0 00mm mrrr`
  `EXT1: 1101 0000 LLLL LLLL`

- Encoding, `<ea>` to registers, dynamic list, control modes or (An)+:

  `ENC: 1111 iii0 00mm mrrr`
  `EXT1: 1101 1000 0nnn 0000`

- Encoding, registers to -(An), static list:

  `ENC: 1111 iii0 00mm mrrr`
  `EXT1: 1110 0000 LLLL LLLL`

- Encoding, registers to -(An), dynamic list:

  `ENC: 1111 iii0 00mm mrrr`
  `EXT1: 1110 1000 0nnn 0000`

- Encoding, registers to `<ea>`, static list, control modes:

  `ENC: 1111 iii0 00mm mrrr`
  `EXT1: 1111 0000 LLLL LLLL`

- Encoding, registers to `<ea>`, dynamic list, control modes:

  `ENC: 1111 iii0 00mm mrrr`
  `EXT1: 1111 1000 0nnn 0000`

| direction | EA modes allowed |
| --- | --- |
| to registers | (An), (An)+, d16An, idxAn, absW, absL, d16PC, idxPC |
| from registers | (An), -(An), d16An, idxAn, absW, absL |

Bit order of the list, static and dynamic alike. It depends on bit 12 of
the second word (0 for -(An), 1 for the rest):

| list bit | 7 | 6 | 5 | 4 | 3 | 2 | 1 | 0 |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| -(An) | FP7 | FP6 | FP5 | FP4 | FP3 | FP2 | FP1 | FP0 |
| (An)+ and control modes | FP0 | FP1 | FP2 | FP3 | FP4 | FP5 | FP6 | FP7 |

| mode | order of transfer | addresses |
| --- | --- | --- |
| control modes | FP0 first, FP7 last | from the EA upwards, 12 bytes each |
| (An)+ | FP0 first, FP7 last | from An upwards; An ends just after the last register |
| -(An) | FP7 first, FP0 last | An is decremented by 12 before each register; An ends at the last one stored |

- In both bit orders the list is scanned from bit 7 to bit 0. In memory the lowest-numbered register is always at the lowest address, so a block stored with -(An) can be loaded with (An)+.
- Empty list: [UNDEF] (U-FI-14).
- FPSR: not affected at all. FPIAR: not affected. No exception bit is set. Pending exceptions: [ERRATUM?] (E-FI-16).
- This is the only instruction that loads or stores a signalling NAN without setting SNAN.

---

# 6. Conditional instructions and FNOP

`cccccc` is the predicate. The 32 predicates and their equations are in
`fpu-model.md`; codes with the top bit set are outside the 32 and belong to
`fpu-encoding.md`.

All four conditional instructions treat the FPSR the same way:

- BSUN is set if the predicate is one of the sixteen that are not IEEE
  aware (predicate bit 4 is 1: SF, SEQ, GT, GE, LT, LE, GL, GLE, NGLE, NGL,
  NLE, NLT, NGE, NGT, SNE, ST) and the NAN bit of FPCC is 1. IOP in AEXC is
  then set too. FPUM 6-5 names only three of the four [ERRATUM?] (E-FI-17).
- BSUN is not cleared otherwise by them, and no other EXC bit is affected.
  FPCC and the quotient byte are not affected.
- If BSUN is set and enabled, the CPU takes the BSUN exception before the
  instruction does anything: no branch, no write, no decrement. The
  instruction is executed again after RTE (`fpu-exceptions.md`).

### FBcc: branch on condition

FPUM 4-28, 4-29; PRM 5-23, 5-24.

- Syntax: `FBcc.W <label>`; `FBcc.L <label>`.
- Operation: if the predicate is true, PC := address of the instruction + 2 + displacement. Otherwise execution goes on after the displacement.
- Encoding, 16-bit displacement (sign-extended):

  `ENC: 1111 iii0 10cc cccc`
  `EXT1: dddd dddd dddd dddd`

- Encoding, 32-bit displacement (`EXT1` is the high word):

  `ENC: 1111 iii0 11cc cccc`
  `EXT1: dddd dddd dddd dddd`
  `EXT2: dddd dddd dddd dddd`

### FDBcc: test, decrement and branch

FPUM 4-36, 4-37; PRM 5-34, 5-35.

- Syntax: `FDBcc Dn,<label>`.
- Operation: if the predicate is true, nothing more happens and execution goes on after the instruction. If it is false, the low 16 bits of Dn are decremented by 1; if the result is not -1 ($FFFF), PC := address of the displacement word + sign-extended displacement. Bits 31 to 16 of Dn do not change.
- Encoding (`rrr` is Dn):

  `ENC: 1111 iii0 0100 1rrr`
  `EXT1: 0000 0000 00cc cccc`
  `EXT2: dddd dddd dddd dddd`

- Base of the displacement: instruction + 4 [ERRATUM?] (E-FI-18).

### FScc: set on condition

FPUM 4-92, 4-93; PRM 5-110, 5-111.

- Syntax: `FScc <ea>`. Size: byte.
- Operation: `<ea>` := $FF if the predicate is true, $00 if it is false.
- Encoding:

  `ENC: 1111 iii0 01mm mrrr`
  `EXT1: 0000 0000 00cc cccc`

- EA modes allowed: Dn, (An), (An)+, -(An), d16An, idxAn, absW, absL. Dn: [UNDEF] (U-FI-16).
- `mmm` = 001 is FDBcc; `mmm rrr` = 111 010, 111 011 and 111 100 are FTRAPcc.

### FTRAPcc: trap on condition

FPUM 4-114, 4-115; PRM 5-145, 5-146.

- Syntax: `FTRAPcc`; `FTRAPcc.W #data`; `FTRAPcc.L #data`.
- Operation: if the predicate is true, the CPU takes the TRAPcc exception (vector 7). The stacked PC is the address of the next instruction. If it is false, execution goes on after the operand.

- Encoding, word operand:

  `ENC: 1111 iii0 0111 1010`
  `EXT1: 0000 0000 00cc cccc`
  `EXT2: dddd dddd dddd dddd`

- Encoding, long operand (`EXT2` is the high word):

  `ENC: 1111 iii0 0111 1011`
  `EXT1: 0000 0000 00cc cccc`
  `EXT2: dddd dddd dddd dddd`
  `EXT3: dddd dddd dddd dddd`

- Encoding, no operand:

  `ENC: 1111 iii0 0111 1100`
  `EXT1: 0000 0000 00cc cccc`

- The operand is for the trap handler: [UNDEF] (U-FI-21).

### FNOP: no operation

FPUM 4-82, 4-83; PRM 5-102, 5-103.

- Syntax: `FNOP`.
- Operation: the CPU waits until the FPU has finished its earlier instructions and any pending exception has been reported. Nothing else happens.
- Encoding: FBcc.W with predicate F and displacement 0.

  `ENC: 1111 iii0 1000 0000`
  `EXT1: 0000 0000 0000 0000`

- FPSR and FPIAR: not affected. FNOP raises no exception of its own.

---

# 7. Privileged instructions

With S=0 both take a privilege violation (vector 8) and the FPU is not
accessed. State frames, format words and the dialogues belong to
`fpu-exceptions.md`.

### FSAVE: save the internal state

FPUM 4-88, 4-89; PRM 6-14 to 6-16.

- Syntax: `FSAVE <ea>`.
- Operation: suspend the instruction in progress and write the state frame to `<ea>`. Afterwards the FPU is idle, with no exception pending: a pending exception is in the frame.
- Encoding:

  `ENC: 1111 iii1 00mm mrrr`

- EA modes allowed: (An), -(An), d16An, idxAn, absW, absL.
- FPSR, FPCR, FPIAR and FP0 to FP7 are not affected, and not saved. Save them with FMOVEM after the FSAVE.

| frame | MC68882 size in bytes | meaning |
| --- | --- | --- |
| NULL | 4 | nothing has been done since the last reset or NULL FRESTORE; the registers are in the reset state [ERRATUM?] (E-FI-19) |
| IDLE | 60 ($3C) | no instruction in progress |
| BUSY | 216 ($D8) | an instruction was suspended |

The MC68881 sizes are 28 ($1C) and 184 ($B8).

### FRESTORE: restore the internal state

FPUM 4-86, 4-87; PRM 6-11 to 6-13.

- Syntax: `FRESTORE <ea>`.
- Operation: abandon any instruction in progress and load the state frame at `<ea>`, starting with its format word and going up.
- Encoding:

  `ENC: 1111 iii1 01mm mrrr`

- EA modes allowed: (An), (An)+, d16An, idxAn, absW, absL, d16PC, idxPC.

| frame | effect |
| --- | --- |
| NULL | same as a hardware reset: FP0 to FP7 become non-signalling NANs; FPCR, FPSR and FPIAR become 0 |
| IDLE | FPU idle. The programmer's registers are not affected |
| BUSY | the suspended instruction goes on. The registers are not affected by the load itself, but the completion of that instruction can change them |
| size or revision not recognised | format exception (vector 14); the FPU is left idle |

- Exceptions that were pending when the frame was saved are pending again.
- Load the registers with FMOVEM before the FRESTORE, not after it.

---

# 8. Summary

"Extension" is bits 6 to 0 of the second word. Exceptions are the EXC bits
the instruction can set. Every instruction that writes EXC can also change
AEXC.

| instruction | extension | kind | exceptions possible | FPCC | quotient byte |
| --- | --- | --- | --- | --- | --- |
| FABS | $18 | monadic | SNAN, OVFL, UNFL, INEX2, INEX1 | yes | no |
| FACOS | $1C | monadic | SNAN, OPERR, INEX2, INEX1 | yes | no |
| FADD | $22 | dyadic | SNAN, OPERR, OVFL, UNFL, INEX2, INEX1 | yes | no |
| FASIN | $0C | monadic | SNAN, OPERR, UNFL, INEX2, INEX1 | yes | no |
| FATAN | $0A | monadic | SNAN, UNFL, INEX2, INEX1 | yes | no |
| FATANH | $0D | monadic | SNAN, OPERR, UNFL, DZ, INEX2, INEX1 | yes | no |
| FBcc | none | conditional | BSUN | no | no |
| FCMP | $38 | dyadic, no result | SNAN, INEX1 | yes | no |
| FCOS | $1D | monadic | SNAN, OPERR, INEX2, INEX1 | yes | no |
| FCOSH | $19 | monadic | SNAN, OVFL, INEX2, INEX1 | yes | no |
| FDBcc | none | conditional | BSUN | no | no |
| FDIV | $20 | dyadic | SNAN, OPERR, OVFL, UNFL, DZ, INEX2, INEX1 | yes | no |
| FETOX | $10 | monadic | SNAN, OVFL, UNFL, INEX2, INEX1 | yes | no |
| FETOXM1 | $08 | monadic | SNAN, OVFL, UNFL, INEX2, INEX1 | yes | no |
| FGETEXP | $1E | monadic | SNAN, OPERR, INEX1 | yes | no |
| FGETMAN | $1F | monadic | SNAN, OPERR, INEX2, INEX1 | yes | no |
| FINT | $01 | monadic | SNAN, OVFL, INEX2, INEX1 | yes | no |
| FINTRZ | $03 | monadic | SNAN, OVFL, INEX2, INEX1 | yes | no |
| FLOG10 | $15 | monadic | SNAN, OPERR, DZ, INEX2, INEX1 | yes | no |
| FLOG2 | $16 | monadic | SNAN, OPERR, DZ, INEX2, INEX1 | yes | no |
| FLOGN | $14 | monadic | SNAN, OPERR, DZ, INEX2, INEX1 | yes | no |
| FLOGNP1 | $06 | monadic | SNAN, OPERR, UNFL, DZ, INEX2, INEX1 | yes | no |
| FMOD | $21 | dyadic | SNAN, OPERR, OVFL, UNFL, INEX2, INEX1 | yes | yes |
| FMOVE to EA, B/W/L | none (opclass 011) | monadic | SNAN, OPERR, INEX2 | no | no |
| FMOVE to EA, P | none (opclass 011) | monadic, k-factor | SNAN, OPERR, INEX2 | no | no |
| FMOVE to EA, S/D/X | none (opclass 011) | monadic | SNAN, OVFL, UNFL, INEX2 | no | no |
| FMOVE to FPn | $00 | monadic | SNAN, OVFL, UNFL, INEX2, INEX1 | yes | no |
| FMOVE/FMOVEM control | none (opclass 10x) | move | none | no (all bits if FPSR is written) | no (see left) |
| FMOVECR | none (offset) | no operand | OVFL, INEX2 | yes | no |
| FMOVEM data | none (opclass 11x) | move | none | no | no |
| FMUL | $23 | dyadic | SNAN, OPERR, OVFL, UNFL, INEX2, INEX1 | yes | no |
| FNEG | $1A | monadic | SNAN, OVFL, UNFL, INEX2, INEX1 | yes | no |
| FNOP | none | none | none | no | no |
| FREM | $25 | dyadic | SNAN, OPERR, OVFL, UNFL, INEX2, INEX1 | yes | yes |
| FRESTORE | none | privileged | none | 0 if NULL | 0 if NULL |
| FSAVE | none | privileged | none | no | no |
| FSCALE | $26 | dyadic | SNAN, OPERR, OVFL, UNFL, INEX2, INEX1 | yes | no |
| FSGLDIV | $24 | dyadic | SNAN, OPERR, OVFL, UNFL, DZ, INEX2, INEX1 | yes | no |
| FSGLMUL | $27 | dyadic | SNAN, OPERR, OVFL, UNFL, INEX2, INEX1 | yes | no |
| FSIN | $0E | monadic | SNAN, OPERR, UNFL, INEX2, INEX1 | yes | no |
| FSINCOS | $30-$37 | monadic, two results | SNAN, OPERR, UNFL, INEX2, INEX1 | yes, from the sine | no |
| FSINH | $02 | monadic | SNAN, OVFL, UNFL, INEX2, INEX1 | yes | no |
| FSQRT | $04 | monadic | SNAN, OPERR, OVFL, UNFL, INEX2, INEX1 | yes | no |
| FSUB | $28 | dyadic | SNAN, OPERR, OVFL, UNFL, INEX2, INEX1 | yes | no |
| FScc | none | conditional | BSUN | no | no |
| FTAN | $0F | monadic | SNAN, OPERR, OVFL, UNFL, INEX2, INEX1 | yes | no |
| FTANH | $09 | monadic | SNAN, UNFL, INEX2, INEX1 | yes | no |
| FTENTOX | $12 | monadic | SNAN, OVFL, UNFL, INEX2, INEX1 | yes | no |
| FTRAPcc | none | conditional | BSUN | no | no |
| FTST | $3A | monadic, no result | SNAN, INEX1 | yes | no |
| FTWOTOX | $11 | monadic | SNAN, OVFL, UNFL, INEX2, INEX1 | yes | no |

Extensions not in this table, with bits 15 to 13 = 000 or 010, are reserved:
see `fpu-encoding.md`. FSINCOS uses all eight codes $30 to $37.

---

# 9. Marks

Status: *fixed* means the sources or IEEE 754 leave one sensible reading;
*provisional* means a decision was made that a real MC68882 could disprove;
*design* means software cannot rely on it and the designer may choose.

## 9.1 Undefined or unclear

**Since 18 December 2026 a real MC68882 has answered most of these** (the probe, two runs). The entries below are kept as they were written, with their suggestions; what holds now is in `FPU_SPEC.md` section 4, which names the entries in its last column, and in [`fpu-chip.md`](fpu-chip.md), which names the cases. Where the text of this part says otherwise, those two win.

| id | what | suggested decision | status |
| --- | --- | --- | --- |
| U-FI-1 | FINT and FINTRZ: the pages do not say whether the integer is then rounded to the FPCR precision, though the general rule (FPUM 4-14) covers every instruction that does not opt out. At single or double precision an integer wider than 24 or 53 bits differs. | Round to an integer first (by the FPCR mode for FINT, RZ for FINTRZ), then apply the common post-processing at the FPCR precision (FPCR mode in both cases). INEX2 is set if either step loses bits; OVFL can be set at single and double precision. | provisional |
| U-FI-2 | FSQRT, FINT, FINTRZ and FMOVECR: the pages list OVFL (and for FSQRT UNFL) as cleared. That is true at extended precision only: the square root of 2^300, the integer 10^50 or the constant 10^64 is outside the single precision range. | Apply the common range check to every instruction that writes FPn, so OVFL and UNFL can be set when the FPCR precision is single or double. | provisional |
| U-FI-3 | FMOVE to an EA in B, W, L or P with OPERR: FPUM 6.1.9 says OPERR and INEX2 can occur together, without saying when. | P: INEX2 as if there were no OPERR. B, W, L: INEX2 clear when OPERR is set. | provisional |
| U-FI-4 | FGETMAN: the page lists INEX2 as cleared and does not mention the FPCR precision. | Apply the common post-processing: at single or double precision the mantissa is rounded, INEX2 is set if that loses bits, and 2.0 is a possible result (the PRM prints the interval closed at 2.0). At extended precision the result is always exact and the page is right as it stands. | provisional |
| U-FI-5 | FGETEXP and FGETMAN of a denormalized or unnormalized number: not stated on the pages. | Normalize first (PRM 3-23 says an external denormalized operand is normalized before the operation): FGETEXP returns the exponent of the normalized value, FGETMAN a mantissa in [1.0, 2.0). | fixed |
| U-FI-6 | Quotient byte of FMOD and FREM when the quotient is not a number (OPERR or a NAN operand): not stated. | For OPERR and NAN operands leave the quotient byte unchanged. For a zero destination or an infinite source the quotient is zero: write the seven bits as 0 and the sign as the exclusive OR of the operand signs. | provisional |
| U-FI-7 | Transcendental results: the manual gives only error bounds (worst case 1 unit in the last place of double precision, typical 64 units in the last place of extended precision, FPUM 4-7), so the bits of a real chip cannot be specified from it. | Meet at least the worst-case bound. Do not claim bit equality with a real chip. Give exact results for the special operands in the tables. | design |
| U-FI-8 | Transcendental instructions: INEX2 may be set even when the delivered result is exact (FPUM 4-7). | Set INEX2 for every in-range, non-zero operand whose result comes from an approximation; clear it for the results in the special-operand columns that are exact. | design |
| U-FI-9 | FSIN, FCOS, FTAN, FSINCOS: the manual says accuracy falls for large arguments and is all lost above about 10^20, without a value to return. | Any result within [-1, 1] (FSIN, FCOS) is acceptable there, with INEX2 set and OPERR clear. A reduction with a fixed-length pi is enough. | design |
| U-FI-10 | Inverse trigonometric results of pi and pi/2 for special operands: not stated to be rounded. | Round them to the FPCR precision and mode and set INEX2. | provisional |
| U-FI-11 | FMOVECR: neither manual prints the bit patterns of the constants. | Use the patterns in the table in this file: the exact value rounded to nearest at 64 bits. | provisional |
| U-FI-12 | FMOVECR: the pages do not say from how many stored bits the constant is rounded, nor exactly when INEX2 is set. | Round the infinitely precise constant once, to the FPCR precision and mode, and set INEX2 if the delivered value differs from it. A ROM that holds 64 bits plus guard, round and sticky gives this. | provisional |
| U-FI-13 | FMOVECR offsets outside the table: reserved, contents differ between mask sets (FPUM 4-71). The PRM says the MC68040 support software returns 0.0. | Return +0.0 with Z set and no exception bit. The instruction does not trap. | design |
| U-FI-14 | FMOVEM with an empty register list (static or dynamic, data or control): the PRM says at least one control register must be specified; nothing is said for data registers. | Transfer nothing and leave An unchanged for data registers. For the control form see `fpu-encoding.md`; if it is not decoded as illegal, transfer nothing. | design |
| U-FI-15 | FSCALE with a source magnitude of 2^14 or more: the manual says overflow or underflow always results, though a denormalized destination scaled by 2^14 would mathematically be in range. | Follow the manual: source >= +2^14 gives the overflow result, source <= -2^14 the underflow result, for every non-zero finite destination. Zero and infinite destinations are returned unchanged. | provisional |
| U-FI-16 | FMOVE.B or FMOVE.W to Dn, and FScc to Dn: the FPU pages do not say what happens to the upper bits of Dn. | Only the low byte or word changes, as for every MC68020 byte or word write to Dn [GK]. | fixed |
| U-FI-17 | FSINCOS: the pages do not say how INEX2 is formed from two results, nor what is written when an enabled trap suppresses the destination. | INEX2 is the OR of both roundings. If SNAN or OPERR is enabled and occurs, neither register is written. | provisional |
| U-FI-18 | FMOVE.X to memory: the page refers to the underflow and overflow rules, but the destination has the same precision and range as the register. | OVFL and INEX2 are never set. UNFL is set when the value stored is a denormalized number, as the general rule tests before rounding; the stored value is exact. | provisional |
| U-FI-19 | FMOD and FREM with a result of exactly zero from non-zero operands: the sign is not stated. | The zero has the sign of the destination operand [GK, IEEE 754]. | fixed |
| U-FI-20 | FACOS of +1 and the logarithms of +1: the sign of the exact zero result is not stated. | Return +0.0, exact, INEX2 clear. | fixed |
| U-FI-21 | FTRAPcc.W and .L: the operand is not read by the FPU; the pages do not say whether the CPU must fetch it. | Skip it; it has no effect on the result. The handler can find it through the stacked address of the instruction. | fixed |

## 9.2 Misprints and disagreements between the sources

| id | what | suggested decision | status |
| --- | --- | --- | --- |
| E-FI-1 | FMOVE to FPn, FABS, FNEG: the pages list OVFL as cleared (FPUM 4-16, 4-63, 4-80), UNFL only for a denormalized extended source, and for FABS and FNEG INEX2 as cleared. FPUM 4-14 and 4-15 say every arithmetic instruction rounds to the FPCR precision and checks the range, FPUM 4-62 says FMOVE rounds, and the PRM (5-4, 5-73, 5-98) says the same of all three. | Use the common post-processing for all three: round to the FPCR precision and mode, with OVFL, UNFL and INEX2 set by the general conditions. With extended precision selected this agrees with the pages except that a denormalized extended source sets UNFL, as they say. | provisional |
| E-FI-2 | FASIN, UNFL: FPUM 4-22 says cleared, PRM 5-15 says it can be set. | Follow the PRM: UNFL by the general condition. asin(x) is about x for a small x, so the result can be below the normalized range. | fixed |
| E-FI-3 | FATANH of +1 and -1: FPUM 4-26, FPUM 6-13 and PRM 5-20 all give minus infinity for +1 and plus infinity for -1, the opposite of the mathematical limits. | Return the mathematical sign: +1 gives plus infinity, -1 gives minus infinity [GK]. DZ is set either way. This goes against three printed statements, so the owner should confirm it. | provisional |
| E-FI-4 | FLOGNP1 of -1: FPUM 4-58 and PRM 5-67 say a NAN is returned (with DZ), FPUM 6-13 says the logarithm instructions return minus infinity for DZ. | Minus infinity with DZ set. | provisional |
| E-FI-5 | FSINCOS of zero: FPUM 4-100 prints the cosine as +0.0, PRM 5-121 as +1.0. | +1.0. | fixed |
| E-FI-6 | FSUB of zeros of unlike sign: FPUM 4-106 prints -0.0 for both (+0) - (-0) and (-0) - (+0); PRM 5-132 prints +0.0 for both. | (+0) - (-0) = +0.0 and (-0) - (+0) = -0.0, by IEEE 754 and by the FADD table with the source sign inverted. | fixed |
| E-FI-7 | FDIV, (+0) / (negative in range): FPUM 4-38 and PRM 5-36 print +0.0; the FSGLDIV tables print -0.0. | -0.0, the exclusive OR of the signs. | fixed |
| E-FI-8 | FMOD, FREM, FSCALE: the notes about returning FPn unchanged and the bit lists disagree. FMOD (FPUM 4-60) and both PRM pages say "overflow and/or inexact" where OVFL is listed as cleared; FREM (FPUM 4-84) says "underflow and/or inexact" where INEX2 is listed as cleared; FSCALE (FPUM 4-90) the same. | Common post-processing for every finite result of the three: OVFL, UNFL and INEX2 by the general conditions. At extended precision the remainder is always exact, so INEX2 stays clear as the lists say. | provisional |
| E-FI-9 | FSGLMUL and FSGLDIV operands: FPUM 4-15 says each mantissa is cut to 23 bits, the instruction pages speak of 24 bits of mantissa. | Keep 24 significant bits: the integer bit and 23 fraction bits. Discarded operand bits do not set INEX2. | provisional |
| E-FI-10 | FSGLDIV: the PRM page (5-112) also carries a sentence that the accuracy of the result does not depend on the number of mantissa bits of the operands, against its own text and the FPUM. | Operands are cut as above. | provisional |
| E-FI-11 | FMOVEM control registers: the format box of FPUM 4-76 prints bits 15 and 14 of the second word as 11; FPUM 4-68 (the single-register FMOVE, said to be the same opcode) and PRM 5-92 print 10. | 10. The value 11 is FMOVEM of data registers. | fixed |
| E-FI-12 | FMOVEM control registers: the PRM sentences (5-92, 5-93) allow only control and postincrement modes in, control alterable and predecrement out; the tables under them and in the FPUM allow more. | The tables are right; the modes are listed with the instruction in section 5. | fixed |
| E-FI-13 | PRM second-word errors: FATAN (5-18), FCMP (5-26), FETOX (5-41) and FETOXM1 (5-44) print extension 000 1100; FCOSH (5-32) prints 001 1101; FMOD (5-71) prints 010 1101. | The FPUM values: FATAN $0A, FCMP $38, FETOX $10, FETOXM1 $08, FCOSH $19, FMOD $21. | fixed |
| E-FI-14 | FMOVE.B/.W/.L to an EA with a non-signalling NAN: FPUM 4-64 does not name it as an OPERR case, the operand error table in FPUM 6.1.3 does. | OPERR is set. | fixed |
| E-FI-15 | PRM 5-77 leaves out the OPERR line for FMOVE.S/.D/.X to an EA; FPUM 4-65 says cleared. | Cleared. | fixed |
| E-FI-16 | FMOVEM and FMOVE of control registers: the FPUM says they do not report pending exceptions; the PRM limits that to the MC68881. | See `fpu-exceptions.md`, which owns the decision. The FPUM is written for both parts. | provisional |
| E-FI-17 | BSUN: FPUM 6-5 names FBcc, FDBcc and FTRAPcc only; the FScc page (FPUM 4-92) sets it too. | All four set it. | fixed |
| E-FI-18 | FDBcc displacement: the operation text adds it to the address of the displacement word (instruction + 4); the field description (FPUM 4-37, PRM 5-35) says instruction + 2. | Instruction + 4, the address of the displacement word itself. | fixed |
| E-FI-19 | NULL state frame: the FSAVE page (FPUM 4-88) shows the format word as $0018, the FRESTORE page (FPUM 4-86) as $0000. | See `fpu-exceptions.md`. | provisional |
