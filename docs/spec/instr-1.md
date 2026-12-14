# Instructions, part 1: ABCD to CMP2, and the coprocessor (F-line) group

File tag: `I1`. Part of the 68020 specification (`docs/SPEC.md`).

Source: M68000 Family Programmer's Reference Manual (PRM), section 4,
printed pages 4-1 to 4-89, with a few look-ups elsewhere that are named
where they are used. Everything is restated in this project's own words
and notation. The notation (`ENC:` lines, EA tokens, flag symbols,
`[UNDEF]`, `[ERRATUM?]`, `[GK]`) is the one defined in `docs/SPEC.md`.

## 0. Rules shared by the entries in this file

These are stated once here and apply to every entry below unless the
entry says otherwise.

**Sizes and data registers.** A byte or word operation on a data register
reads and writes only the low 8 or 16 bits; the rest of the register is
unchanged (PRM 1-25). "MSB of the result" means bit 7, 15 or 31 for
byte, word or long.

**Size field `ss`** (the two-bit field used by most entries):
`00` byte, `01` word, `10` long. `11` is never a size: those bit patterns
belong to other instructions (see the opcode map). CAS and CHK use their
own size codes, given in their entries.

**Immediate operands** follow the opcode word (and any instruction-specific
extension word) and precede the destination EA's extension words:

| operation size | immediate words | where the data is |
| --- | --- | --- |
| byte | 1 | low byte (bits 7-0) of the word |
| word | 1 | the whole word |
| long | 2 | high-order word first, then low-order word |

The manual does not say what the high byte of a byte-sized immediate word
must be, nor what happens if it is not zero. `[UNDEF]` (U-I1-1).

**Flag rules for add, subtract and compare.** With S = source, D =
destination, R = result, all truncated to the operation size, and the
subscript m meaning the MSB of that size:

| name used below | N | Z | V | C |
| --- | --- | --- | --- | --- |
| add flags (R = D + S [+ X]) | Rm | R = 0 | Sm and Dm equal and Rm differs from them | carry out of the MSB |
| subtract / compare flags (R = D - S [- X]) | Rm | R = 0 | Sm and Dm differ and Rm differs from Dm | borrow out of the MSB (S [+ X] is greater than D, unsigned) |

The manual gives these in words on each page ("overflow", "carry",
"borrow"); the bit-level formulas are in PRM Table 3-18 (model part of
this spec). The table above is the standard two's-complement meaning of
those words.

**Logic flags** (AND, ANDI and the like): X unchanged, N = MSB of the
result, Z = result is zero, V = 0, C = 0.

**Condition codes for Bcc** (PRM Table 3-19, printed 3-19):

| cccc | name | true when |
| --- | --- | --- |
| `0010` | HI | C = 0 and Z = 0 |
| `0011` | LS | C = 1 or Z = 1 |
| `0100` | CC (HS) | C = 0 |
| `0101` | CS (LO) | C = 1 |
| `0110` | NE | Z = 0 |
| `0111` | EQ | Z = 1 |
| `1000` | VC | V = 0 |
| `1001` | VS | V = 1 |
| `1010` | PL | N = 0 |
| `1011` | MI | N = 1 |
| `1100` | GE | N = V |
| `1101` | LT | N differs from V |
| `1110` | GT | Z = 0 and N = V |
| `1111` | LE | Z = 1 or N differs from V |

`0000` (true) and `0001` (false) are not conditions of Bcc: in the Bcc
opcode space they are BRA and BSR.

**Effective addresses.** How each mode is calculated, how many extension
words it has, and the rule that byte-sized `(An)+` and `-(An)` on A7
change A7 by 2, are in the addressing part of the spec. An EA mode that
is not in an entry's "Allowed EA" list is not that instruction: the
pattern is either another instruction or an illegal instruction, as the
opcode map says.

**Exceptions common to all entries.** Any instruction can take a bus
error on any of its memory accesses and an address error if its opcode
or extension words are fetched from an odd address; these are not
repeated per entry. No instruction in this file is privileged.
Misaligned data operands are legal on the 68020 (no address error for
data).

**Order of operations.** Unless an entry gives an order, the manual does
not state the order in which two memory operands are read or two
registers are updated. Where it matters (the same register named twice)
this is flagged in the entry.

---

## 1. Arithmetic and logic

### ABCD: add packed BCD bytes with extend

- Forms: `ABCD Dy,Dx` ; `ABCD -(Ay),-(Ax)`
- Sizes: byte only.
- Operation: destination = source + destination + X, as two-digit packed
  decimal numbers (high digit in bits 7-4, low digit in bits 3-0; PRM
  1-25). Register form: low bytes of Dy (source) and Dx (destination);
  bits 31-8 of Dx are unchanged. Memory form: each address register is
  decremented by 1 (by 2 if it is A7), then source byte = (Ay),
  destination byte = (Ax), and the result is written to (Ax).
- Encoding:

      ENC: `1100 xxx1 0000 myyy`   x = Rx (destination), y = Ry (source), m = R/M

  m = 0: Rx, Ry are data registers. m = 1: Rx, Ry are address registers
  used with predecrement.
- Allowed EA: none (the operands are fixed by `m`).
- Flags: X `*` = C. N `U`. Z `*` cleared if the result byte is not zero,
  otherwise unchanged (never set by this instruction). V `U`. C `*` set if
  a decimal carry out of the high digit occurred (decimal result above
  99), otherwise cleared. `[UNDEF]` for N and V (U-I1-2).
- Exceptions: none of its own.
- Notes:
  - The "Z only cleared" rule lets a multi-byte decimal add leave Z set
    only if every byte was zero; software sets Z before the first byte.
  - The manual does not define the result or flags when an operand
    contains a digit above 9. `[UNDEF]` (U-I1-3).
  - The manual does not say which of Ay and Ax is decremented and read
    first, nor what happens when Ax and Ay are the same register.
    `[UNDEF]` (U-I1-4).

### ADD: binary add

- Forms: `ADD <ea>,Dn` ; `ADD Dn,<ea>`
- Sizes: byte, word, long.
- Operation: destination = source + destination.
- Encoding:

      ENC: `1101 dddo oomm mrrr`   d = Dn, o = opmode, mmm rrr = EA

  | opmode | size | direction |
  | --- | --- | --- |
  | `000` | byte | Dn = Dn + EA |
  | `001` | word | Dn = Dn + EA |
  | `010` | long | Dn = Dn + EA |
  | `100` | byte | EA = EA + Dn |
  | `101` | word | EA = EA + Dn |
  | `110` | long | EA = EA + Dn |

  Opmodes `011` and `111` are ADDA.
- Allowed EA:
  - EA as source (opmode 0xx): all modes: `Dn An (An) (An)+ -(An) d16An
    idxAn absW absL d16PC idxPC imm`; `An` only for word and long.
  - EA as destination (opmode 1xx): memory alterable: `(An) (An)+ -(An)
    d16An idxAn absW absL`. (Mode bits 000 and 001 with opmode 1xx are
    ADDX, not ADD.)
- Flags: X `*` = C. N Z V C `*` add flags (section 0).
- Exceptions: none of its own.
- Notes: a data-register destination always uses the `<ea>,Dn` form.
  With a byte operation, `An` as source is not valid (the manual lists it
  for word and long only); what the 68020 does with that pattern is in
  the opcode map.

### ADDA: add to address register

- Forms: `ADDA <ea>,An`
- Sizes: word, long.
- Operation: An = An + source. A word source is sign-extended to 32 bits
  first. All 32 bits of An are always used and written.
- Encoding:

      ENC: `1101 aaas 11mm mrrr`   a = An (destination), s = size

  s = 0 word (opmode `011`), s = 1 long (opmode `111`).
- Allowed EA (source): all modes: `Dn An (An) (An)+ -(An) d16An idxAn
  absW absL d16PC idxPC imm`.
- Flags: X N Z V C all `-`.
- Exceptions: none of its own.
- Notes: with a word immediate source the single immediate word is
  sign-extended.

### ADDI: add immediate

- Forms: `ADDI #<data>,<ea>`
- Sizes: byte, word, long. The immediate has the size of the operation.
- Operation: destination = immediate + destination.
- Encoding:

      ENC: `0000 0110 ssmm mrrr`   s = size (00 byte, 01 word, 10 long)

  followed by the immediate (1 word for byte and word, 2 words for long;
  section 0), then the EA extension words.
- Allowed EA (destination): data alterable: `Dn (An) (An)+ -(An) d16An
  idxAn absW absL`.
- Flags: X `*` = C. N Z V C `*` add flags.
- Exceptions: none of its own.
- Notes: `ss = 11` in this pattern is CALLM (EA modes) or RTM (mode bits
  000/001), not ADDI.

### ADDQ: add quick (1 to 8)

- Forms: `ADDQ #<data>,<ea>`
- Sizes: byte, word, long; word and long only when the destination is an
  address register.
- Operation: destination = destination + q, where q is 1 to 8.
- Encoding:

      ENC: `0101 qqq0 ssmm mrrr`   q = data, s = size (00 byte, 01 word, 10 long)

  `qqq` = `001` to `111` mean 1 to 7; `000` means 8.
- Allowed EA (destination): alterable: `Dn An (An) (An)+ -(An) d16An
  idxAn absW absL`; `An` only with word or long size.
- Flags, destination not an address register: X `*` = C. N Z V C `*` add
  flags.
  Flags, destination an address register: all `-`.
- Exceptions: none of its own.
- Notes:
  - With an address register destination the whole 32-bit register is
    used and written whatever the size field says (word and long behave
    the same), and no flag changes.
  - Byte size with `An` is not a valid form (opcode map).
  - `ss = 11` is Scc / DBcc / TRAPcc.

### ADDX: add with extend

- Forms: `ADDX Dy,Dx` ; `ADDX -(Ay),-(Ax)`
- Sizes: byte, word, long.
- Operation: destination = source + destination + X. Register form: Dy is
  the source, Dx the destination. Memory form: both address registers are
  predecremented by the operand size (A7 by 2 for a byte), then source =
  (Ay), destination = (Ax), result written to (Ax).
- Encoding:

      ENC: `1101 xxx1 ss00 myyy`   x = Rx (destination), s = size, m = R/M, y = Ry (source)

  s: 00 byte, 01 word, 10 long. m = 0 data registers, m = 1 address
  registers with predecrement.
- Allowed EA: none (fixed by `m`).
- Flags: X `*` = C. N `*` = MSB of result. Z `*` cleared if the result is
  not zero, otherwise unchanged. V `*` and C `*` by the add flags with the
  X bit included in the sum.
- Exceptions: none of its own.
- Notes: as for ABCD, the order of the two predecrements and reads, and
  the case Ax = Ay, are not stated. `[UNDEF]` (U-I1-4).

### AND: logical AND

- Forms: `AND <ea>,Dn` ; `AND Dn,<ea>`
- Sizes: byte, word, long.
- Operation: destination = source AND destination (bitwise).
- Encoding:

      ENC: `1100 dddo oomm mrrr`   d = Dn, o = opmode

  Opmode `000`/`001`/`010`: byte/word/long, Dn = EA AND Dn.
  Opmode `100`/`101`/`110`: byte/word/long, EA = Dn AND EA.
  (Opmodes `011` and `111` are MULU and MULS.)
- Allowed EA:
  - EA as source: data: `Dn (An) (An)+ -(An) d16An idxAn absW absL d16PC
    idxPC imm`. An address register cannot be an operand.
  - EA as destination: memory alterable: `(An) (An)+ -(An) d16An idxAn
    absW absL`. (Mode bits 000/001 with opmode 1xx are ABCD and EXG.)
- Flags: X `-`. N `*` MSB of result. Z `*` result zero. V `0`. C `0`.
- Exceptions: none of its own.

### ANDI: AND immediate

- Forms: `ANDI #<data>,<ea>`
- Sizes: byte, word, long; the immediate has the operation size.
- Operation: destination = immediate AND destination.
- Encoding:

      ENC: `0000 0010 ssmm mrrr`   s = size (00 byte, 01 word, 10 long)

  followed by the immediate (section 0), then the EA extension words.
- Allowed EA (destination): data alterable: `Dn (An) (An)+ -(An) d16An
  idxAn absW absL`.
- Flags: X `-`. N `*` MSB of result. Z `*` result zero. V `0`. C `0`.
- Exceptions: none of its own.
- Notes: the patterns with mode/reg 111/100 and size byte or word are
  ANDI to CCR and ANDI to SR (below, and the privileged part).

### ANDI to CCR: AND immediate into the condition codes

- Forms: `ANDI #<data>,CCR`
- Sizes: byte.
- Operation: CCR = CCR AND immediate byte. Only the low byte of the
  status register is affected.
- Encoding:

      ENC:  `0000 0010 0011 1100`
      EXT1: `0000 0000 iiii iiii`   i = 8-bit mask

- Allowed EA: none.
- Flags: X is cleared if mask bit 4 is 0, N if bit 3 is 0, Z if bit 2 is
  0, V if bit 1 is 0, C if bit 0 is 0; a flag whose mask bit is 1 is
  unchanged.
- Privilege and exceptions: not privileged. None of its own.
- Notes: mask bits 7-5 correspond to CCR bits that are not implemented
  (they read as zero; see the programmer's model), so they have no
  effect. The manual draws the high byte of the extension word as zero
  and does not say what a non-zero high byte does. `[UNDEF]` (U-I1-1).

### CLR: clear an operand

- Forms: `CLR <ea>`
- Sizes: byte, word, long.
- Operation: destination = 0.
- Encoding:

      ENC: `0100 0010 ssmm mrrr`   s = size (00 byte, 01 word, 10 long)

- Allowed EA: data alterable: `Dn (An) (An)+ -(An) d16An idxAn absW
  absL`.
- Flags: X `-`. N `0`. Z `1`. V `0`. C `0`.
- Exceptions: none of its own.
- Notes: the manual says the 68000 and 68008 read the memory location
  before clearing it, which implies the 68020 does not: on the 68020 a
  memory CLR is a write only. (`ss = 11` is MOVE from CCR.)

---

## 2. Compare

All compares compute destination - source, set N Z V C by the
subtract/compare flags of section 0, leave X unchanged, and store
nothing.

### CMP: compare with a data register

- Forms: `CMP <ea>,Dn`
- Sizes: byte, word, long.
- Operation: flags from Dn - source.
- Encoding:

      ENC: `1011 ddd0 ssmm mrrr`   d = Dn, s = size (00 byte, 01 word, 10 long)

  (bits 8-6 are the opmode `000`/`001`/`010`).
- Allowed EA (source): all modes: `Dn An (An) (An)+ -(An) d16An idxAn
  absW absL d16PC idxPC imm`; `An` only for word and long.
- Flags: X `-`. N Z V C `*` compare flags.
- Exceptions: none of its own.

### CMPA: compare with an address register

- Forms: `CMPA <ea>,An`
- Sizes: word, long.
- Operation: flags from An - source, using all 32 bits of An. A word
  source is sign-extended to 32 bits first.
- Encoding:

      ENC: `1011 aaas 11mm mrrr`   a = An, s = size (0 word, 1 long)

- Allowed EA (source): all modes: `Dn An (An) (An)+ -(An) d16An idxAn
  absW absL d16PC idxPC imm`.
- Flags: X `-`. N Z V C `*` compare flags on the 32-bit subtraction.
- Exceptions: none of its own.

### CMPI: compare with immediate

- Forms: `CMPI #<data>,<ea>`
- Sizes: byte, word, long; the immediate has the operation size.
- Operation: flags from destination - immediate.
- Encoding:

      ENC: `0000 1100 ssmm mrrr`   s = size (00 byte, 01 word, 10 long)

  followed by the immediate (section 0), then the EA extension words.
- Allowed EA (destination): data, except immediate: `Dn (An) (An)+ -(An)
  d16An idxAn absW absL d16PC idxPC`. The two PC-relative modes are valid
  on the 68020 (they are not on the 68000/008/010).
- Flags: X `-`. N Z V C `*` compare flags.
- Exceptions: none of its own.

### CMPM: compare memory with memory

- Forms: `CMPM (Ay)+,(Ax)+`
- Sizes: byte, word, long.
- Operation: flags from (Ax) - (Ay); then each address register is
  increased by the operand size (A7 by 2 for a byte), as the
  postincrement mode defines.
- Encoding:

      ENC: `1011 xxx1 ss00 1yyy`   x = Ax (destination), s = size, y = Ay (source)

  s: 00 byte, 01 word, 10 long.
- Allowed EA: none (fixed).
- Flags: X `-`. N Z V C `*` compare flags.
- Exceptions: none of its own.
- Notes: the manual does not state the order of the two reads, nor the
  result when Ax = Ay (one register named twice). `[UNDEF]` (U-I1-4).
  (The same line-B patterns with mode bits other than 001 are EOR.)

### CHK: check a data register against 0 and an upper bound

- Forms: `CHK <ea>,Dn`
- Sizes: word, long.
- Operation: compare Dn (low word for word size) as a signed number with
  0 and with the source operand, which is a signed upper bound. If
  Dn < 0 or Dn > bound, take the CHK exception, vector number 6.
  Otherwise continue with the next instruction.
- Encoding:

      ENC: `0100 ddd1 s0mm mrrr`   d = Dn, s = size

  s (bit 7): 1 = word (bits 8-7 = `11`), 0 = long (bits 8-7 = `10`).
  Bit 6 is 0. (Bits 8-6 = `111` is LEA; `101` is not CHK.)
- Allowed EA (the bound): data: `Dn (An) (An)+ -(An) d16An idxAn absW
  absL d16PC idxPC imm`.
- Flags: X `-`. N `*`: set if Dn < 0; cleared if Dn > bound; otherwise
  `U`. Z `U`. V `U`. C `U`. `[UNDEF]` (U-I1-5).
- Privilege and exceptions: CHK exception (vector 6) under the condition
  above. The stack frame and saved PC for vector 6 are given in the
  exceptions part.
- Notes: the manual does not say which N value results when both
  conditions hold (Dn negative and also greater than a more negative
  bound). `[UNDEF]` (U-I1-5).

### CHK2: check a register against a pair of bounds, trap if outside

- Forms: `CHK2 <ea>,Rn`
- Sizes: byte, word, long.
- Operation: the EA addresses a pair of bounds in memory: the lower bound
  at the EA, the upper bound immediately after it (EA + 1, + 2 or + 4 for
  byte, word, long). Rn is compared with both.
  - Rn a data register: only the low byte/word/long of Dn takes part.
  - Rn an address register: for byte and word sizes each bound is
    sign-extended to 32 bits and compared with all 32 bits of An.
  - Out of bounds means Rn < lower or Rn > upper. If out of bounds, take
    the CHK exception, vector number 6.
  - If lower = upper the valid range is that one value.
- Encoding:

      ENC:  `0000 0ss0 11mm mrrr`   s = size (00 byte, 01 word, 10 long)
      EXT1: `annn 1000 0000 0000`   a = 0 data register, 1 address register; n = register number

  Bit 11 of the extension word = 1 selects CHK2 (0 is CMP2).
- Allowed EA (the bounds): control: `(An) d16An idxAn absW absL d16PC
  idxPC`.
- Flags: X `-`. N `U`. Z `*` set if Rn equals either bound, else cleared.
  V `U`. C `*` set if Rn is out of bounds, else cleared. `[UNDEF]` for N
  and V (U-I1-6).
- Privilege and exceptions: CHK exception (vector 6) when out of bounds.
- Notes:
  - Signed or unsigned: the manual does not give one comparison rule. It
    says that for a signed check the bounds must be ordered with the
    arithmetically smaller one first, and for an unsigned check with the
    logically smaller one first. So one instruction serves both, and the
    comparison must give the right answer for either reading whenever the
    bounds are correctly ordered for that reading. A rule that does so:
    with all values taken at the comparison width (8, 16 or 32 bits; 32
    for an address register) and arithmetic modulo that width, Rn is in
    bounds exactly when (Rn - lower) <= (upper - lower) as unsigned
    numbers. `[GK]` (this formulation is ours; it satisfies both of the
    manual's statements). What the flags and the trap do when the bounds
    are in the wrong order for both readings is not stated. `[UNDEF]`
    (U-I1-6).
  - Bits 10-0 of the extension word are drawn as zero; the effect of
    non-zero bits is not stated. `[UNDEF]` (U-I1-7).
  - Size `11` in the opcode word with this pattern is CAS (when bit 11 of
    the opcode is 1) or CALLM/RTM (`0000 0110 11..`), not CHK2.

### CMP2: compare a register against a pair of bounds

- Forms: `CMP2 <ea>,Rn`
- Sizes: byte, word, long.
- Operation: exactly as CHK2 (same bounds layout, same treatment of data
  and address registers, same flags), but no exception is taken.
- Encoding:

      ENC:  `0000 0ss0 11mm mrrr`   s = size (00 byte, 01 word, 10 long)
      EXT1: `annn 0000 0000 0000`   a = 0 data register, 1 address register; n = register number

- Allowed EA: control: `(An) d16An idxAn absW absL d16PC idxPC`.
- Flags: X `-`. N `U`. Z `*` set if Rn equals either bound. V `U`. C `*`
  set if Rn is out of bounds. `[UNDEF]` for N and V (U-I1-6).
- Exceptions: none of its own.
- Notes: as CHK2.

---

## 3. Shifts (arithmetic)

### ASL, ASR: arithmetic shift left / right

- Forms: `ASd Dx,Dy` (count in a register) ; `ASd #<data>,Dy` (count 1
  to 8) ; `ASd <ea>` (memory, one bit) ; d = L or R.
- Sizes: byte, word, long for the register forms; word only for the
  memory form.
- Operation: the operand is shifted by the count, one bit position per
  step:
  - ASL step: C and X = old MSB; every bit moves up one place; bit 0 = 0.
  - ASR step: C and X = old bit 0; every bit moves down one place; the
    MSB keeps its value (sign fill).
  - Count: immediate form 1 to 8; register form = the count register's
    value modulo 64 (its low 6 bits), so 0 to 63; memory form always 1.
  - Register forms shift the low byte/word/long of Dy and leave the rest
    of Dy unchanged.
- Encoding, register forms:

      ENC: `1110 cccd ssi0 0rrr`   c = count or count register, d = direction, s = size, i = i/r, r = Dy (operand)

  d: 0 right, 1 left. s: 00 byte, 01 word, 10 long. i = 0: `ccc` is an
  immediate count, `001`-`111` = 1-7 and `000` = 8. i = 1: `ccc` is the
  number of the data register holding the count. Bits 4-3 = `00` select
  the arithmetic shift (other values are LSd, ROXd, ROd).

  Encoding, memory form:

      ENC: `1110 000d 11mm mrrr`   d = direction (0 right, 1 left)

- Allowed EA (memory form): memory alterable: `(An) (An)+ -(An) d16An
  idxAn absW absL`.
- Flags:

  | flag | count not zero | count zero (register-count form only) |
  | --- | --- | --- |
  | X | `*` last bit shifted out | `-` |
  | N | `*` MSB of result | `*` MSB of the (unchanged) operand |
  | Z | `*` result is zero | `*` operand is zero |
  | V | `*` set if the MSB changed value at any step of the shift, else cleared | `0` |
  | C | `*` last bit shifted out | `0` |

  For ASR the MSB never changes, so V is always 0. For ASL, V = 1 exactly
  when the bits shifted out together with the final MSB are not all
  equal to the original MSB.
- Exceptions: none of its own.
- Notes:
  - Counts larger than the operand size follow from the step rule: ASL
    by n >= size gives 0, with C = X = original bit 0 when n = size and
    0 when n > size; ASR by n >= size gives all bits equal to the
    original sign, and C = X = that sign bit.
  - The count register and the operand register may be the same; the
    count is taken from the register's value before the shift (the
    manual does not discuss this case; it follows from the operation
    having one input value). `[GK]`

---

## 4. Branches

### Bcc: branch on condition

- Forms: `Bcc <label>`
- Sizes: byte, word or long displacement.
- Operation: if the condition is true, PC = (address of the opcode word
  + 2) + displacement; otherwise execution continues after the
  instruction (after the displacement word or words, if present). The
  displacement is a two's-complement byte count, sign-extended to 32
  bits.
- Encoding:

      ENC:  `0110 cccc dddd dddd`   c = condition (0010-1111, section 0), d = 8-bit displacement

  | 8-bit field | displacement used | instruction length |
  | --- | --- | --- |
  | `$01`-`$FE` | the 8-bit field | 1 word |
  | `$00` | 16-bit word following the opcode | 2 words |
  | `$FF` | 32-bit long word following the opcode (high word first) | 3 words |

- Allowed EA: none.
- Flags: all `-`.
- Exceptions: none of its own. A taken branch to an odd address leads to
  an address error (exceptions part); the instruction pages do not
  discuss it.
- Notes: the base of the displacement is always opcode address + 2, for
  all three lengths. An 8-bit displacement of 0 cannot be expressed (it
  selects the 16-bit form) and -1 cannot be expressed (it selects the
  32-bit form).

### BRA: branch always

- Forms: `BRA <label>`
- Sizes: byte, word or long displacement.
- Operation: PC = (opcode address + 2) + displacement.
- Encoding:

      ENC: `0110 0000 dddd dddd`

  with the same `$00` / `$FF` rules and displacement words as Bcc.
- Flags: all `-`.
- Exceptions: as Bcc.

### BSR: branch to subroutine

- Forms: `BSR <label>`
- Sizes: byte, word or long displacement.
- Operation: SP = SP - 4; write the 32-bit address of the instruction
  that follows the BSR (after its displacement words) to (SP); then PC =
  (opcode address + 2) + displacement. SP is the active stack pointer
  (A7).
- Encoding:

      ENC: `0110 0001 dddd dddd`

  with the same `$00` / `$FF` rules and displacement words as Bcc.
- Flags: all `-`.
- Exceptions: as Bcc.

---

## 5. Single-bit instructions

Common to BTST, BCHG, BCLR, BSET:

- Sizes: long when the destination is a data register, byte when it is
  in memory (or immediate, for BTST). There is no size field.
- Bit number: from a data register (dynamic form) or from an extension
  word (static form). With a data-register destination the bit number is
  taken modulo 32 (bits 0-31 of the register). With a memory destination
  it is taken modulo 8 (bits 0-7 of the one byte addressed). Bit 0 is
  the least significant bit.
- Z is set if the tested bit was 0 and cleared if it was 1, using the
  bit's value before any change. No other flag changes.
- Encodings:

      ENC:  `0000 ddd1 ttmm mrrr`   dynamic: d = data register holding the bit number, t = operation
      ENC:  `0000 1000 ttmm mrrr`   static: bit number in EXT1
      EXT1: `0000 0000 nnnn nnnn`   n = bit number

  t: `00` BTST, `01` BCHG, `10` BCLR, `11` BSET.
  The static extension word comes directly after the opcode word, before
  the EA extension words.
- The dynamic pattern with EA mode bits `001` is MOVEP, not a bit
  instruction.
- The 8-bit `n` field is reduced modulo 32 or 8 like a register bit
  number. The manual draws the high byte of EXT1 as zero and does not
  say what non-zero bits there do. `[UNDEF]` (U-I1-1).
- `[ERRATUM?]` The PRM drawing of the BSET static extension word (printed
  4-58) shows seven fixed zero bits instead of eight, leaving the field
  one column short. The other three instructions and the format summary
  show eight zeros and an 8-bit field; that reading is used here
  (U-I1-8).

### BTST: test a bit

- Forms: `BTST Dn,<ea>` ; `BTST #<data>,<ea>`
- Operation: Z = NOT (the selected bit of the destination). Nothing is
  written.
- Encoding: t = `00` (above).
- Allowed EA:
  - dynamic form: data: `Dn (An) (An)+ -(An) d16An idxAn absW absL d16PC
    idxPC imm`.
  - static form: data except immediate: `Dn (An) (An)+ -(An) d16An idxAn
    absW absL d16PC idxPC`.
- Flags: X `-`. N `-`. Z `*` (above). V `-`. C `-`.
- Exceptions: none of its own.
- Notes: with the immediate EA (dynamic form only) the operand is a
  byte-sized immediate: the low byte of one extension word, bit number
  modulo 8.

### BCHG: test a bit and invert it

- Forms: `BCHG Dn,<ea>` ; `BCHG #<data>,<ea>`
- Operation: Z = NOT (selected bit); then the selected bit is inverted
  and the destination written back.
- Encoding: t = `01`.
- Allowed EA (both forms): data alterable: `Dn (An) (An)+ -(An) d16An
  idxAn absW absL`.
- Flags: X `-`. N `-`. Z `*`. V `-`. C `-`.
- Exceptions: none of its own.

### BCLR: test a bit and clear it

- Forms: `BCLR Dn,<ea>` ; `BCLR #<data>,<ea>`
- Operation: Z = NOT (selected bit); then the selected bit is set to 0.
- Encoding: t = `10`.
- Allowed EA (both forms): data alterable: `Dn (An) (An)+ -(An) d16An
  idxAn absW absL`.
- Flags: X `-`. N `-`. Z `*`. V `-`. C `-`.
- Exceptions: none of its own.

### BSET: test a bit and set it

- Forms: `BSET Dn,<ea>` ; `BSET #<data>,<ea>`
- Operation: Z = NOT (selected bit); then the selected bit is set to 1.
- Encoding: t = `11`.
- Allowed EA (both forms): data alterable: `Dn (An) (An)+ -(An) d16An
  idxAn absW absL`.
- Flags: X `-`. N `-`. Z `*`. V `-`. C `-`.
- Exceptions: none of its own.

Notes for all four: in the dynamic form the bit-number register and a
data-register destination may be the same register; the bit number is
the value before the change. A memory destination is one byte, read and
(except BTST) written back; the manual does not ask for a locked
(read-modify-write) bus sequence for these instructions.

---

## 6. Bit-field instructions

### 6.1 Common definition

All eight bit-field instructions have one opcode word, one extension
word that defines the field, then the EA extension words.

    ENC:  `1110 1ttt 11mm mrrr`   t = operation
    EXT1: `0ggg Dooo ooWw wwww`   g = data register operand (or 000), D = Do, o = offset field, W = Dw, w = width field

| ttt | instruction | `ggg` in EXT1 |
| --- | --- | --- |
| `000` | BFTST | must be `000` |
| `001` | BFEXTU | destination Dn |
| `010` | BFCHG | must be `000` |
| `011` | BFEXTS | destination Dn |
| `100` | BFCLR | must be `000` |
| `101` | BFFFO | destination Dn |
| `110` | BFSET | must be `000` |
| `111` | BFINS | source Dn |

Extension word fields:

| field | bits | meaning |
| --- | --- | --- |
| (fixed) | 15 | 0 |
| register | 14-12 | data register for BFEXTU, BFEXTS, BFFFO, BFINS; zero for the others |
| Do | 11 | 0: offset is the immediate value in bits 10-6 (0 to 31). 1: offset is in a data register whose number is in bits 8-6; bits 10-9 are zero |
| offset | 10-6 | as selected by Do |
| Dw | 5 | 0: width is the immediate value in bits 4-0. 1: width is in a data register whose number is in bits 2-0; bits 4-3 are zero |
| width | 4-0 | as selected by Dw |

**Width.** The width value is taken modulo 32 (for a register, its low 5
bits); 1 to 31 mean 1 to 31 bits and 0 means 32 bits. A field is always
1 to 32 bits wide.

**Offset.** An immediate offset is 0 to 31. A register offset is the full
32-bit register value read as a signed number, -2^31 to 2^31 - 1.

**Field in a data register (EA = Dn).** Bit-field numbering is the
reverse of ordinary bit numbering: field offset 0 is bit 31 of the
register, and offset k is bit 31 - k. The field starts at the offset and
extends towards bit 0. If offset + width exceeds 32, the field wraps
round from bit 0 to bit 31 of the same register (PRM 1-25). The offset
is therefore used modulo 32; the instruction pages do not say this in
words for a register-supplied offset outside 0-31. `[UNDEF]` (U-I1-9;
suggested: use the low 5 bits).

**Field in memory.** The EA gives the address of the base byte. Offset 0
is bit 7 (the MSB) of the base byte, offset 7 is bit 0 of the base byte,
offset 8 is bit 7 of the next higher byte, and offset -1 is bit 0 of the
byte before the base byte (PRM 1-28). So, with a signed offset:

- first byte of the field = base address + floor(offset / 8) (rounding
  towards minus infinity);
- first bit within that byte = offset modulo 8 (0 to 7, counted from the
  byte's MSB);
- the field runs from there towards higher addresses for `width` bits.

A field covers 1 to 5 bytes: ceil(((offset modulo 8) + width) / 8). The
68020 accesses only the bytes that contain part of the field: a byte, a
word, three bytes, a long word, or a long word plus a byte (PRM 4-33
note). Bits of those bytes outside the field are preserved by the
instructions that write.

**Field value.** The field read as an unsigned number, first (leftmost)
bit most significant.

**Flags** for all eight instructions: X `-`. N `*` = the most significant
(first) bit of the field. Z `*` = set if every bit of the field is 0.
V `0`. C `0`. For the instructions that change the field (BFCHG, BFCLR,
BFSET) N and Z describe the field before the change. For BFINS they
describe the value inserted.

**Allowed EA**, two groups:

- read-only instructions (BFTST, BFEXTU, BFEXTS, BFFFO): data register
  direct or control: `Dn (An) d16An idxAn absW absL d16PC idxPC`.
- writing instructions (BFCHG, BFCLR, BFSET, BFINS): data register direct
  or control alterable: `Dn (An) d16An idxAn absW absL`.

`An`, `(An)+`, `-(An)` and `imm` are never allowed.

**Not stated by the manual** (all `[UNDEF]`, U-I1-10):

- the effect of non-zero bits where EXT1 is drawn as zero (bit 15; bits
  14-12 for BFTST/BFCHG/BFCLR/BFSET; bits 10-9 when Do = 1; bits 4-3 when
  Dw = 1);
- whether the memory update of BFCHG/BFCLR/BFSET/BFINS is a locked
  (read-modify-write) sequence. Nothing in the manual asks for one;
- the order of accesses within a multi-byte field.

`[ERRATUM?]` The PRM text for Dw = 1 says "bits 3-4 are zero" in two
entries and "bits 4-3" in the others; same meaning (U-I1-8).

### BFTST: test a bit field

- Forms: `BFTST <ea>{offset:width}`
- Sizes: unsized.
- Operation: set the flags from the field; nothing is written.
- Encoding: ttt = `000`; EXT1 register field zero.

      ENC:  `1110 1000 11mm mrrr`
      EXT1: `0000 Dooo ooWw wwww`

- Allowed EA: `Dn (An) d16An idxAn absW absL d16PC idxPC`.
- Flags: X `-`. N `*`. Z `*`. V `0`. C `0` (6.1).
- Exceptions: none of its own.

### BFCHG: test a bit field and invert it

- Forms: `BFCHG <ea>{offset:width}`
- Sizes: unsized.
- Operation: set the flags from the field, then invert every bit of the
  field.
- Encoding: ttt = `010`.

      ENC:  `1110 1010 11mm mrrr`
      EXT1: `0000 Dooo ooWw wwww`

- Allowed EA: `Dn (An) d16An idxAn absW absL`.
- Flags: X `-`. N `*`. Z `*`. V `0`. C `0`, from the field before the
  change.
- Exceptions: none of its own.

### BFCLR: test a bit field and clear it

- Forms: `BFCLR <ea>{offset:width}`
- Sizes: unsized.
- Operation: set the flags from the field, then set every bit of the
  field to 0.
- Encoding: ttt = `100`.

      ENC:  `1110 1100 11mm mrrr`
      EXT1: `0000 Dooo ooWw wwww`

- Allowed EA: `Dn (An) d16An idxAn absW absL`.
- Flags: X `-`. N `*`. Z `*`. V `0`. C `0`, from the field before the
  change.
- Exceptions: none of its own.

### BFSET: test a bit field and set it

- Forms: `BFSET <ea>{offset:width}`
- Sizes: unsized.
- Operation: set the flags from the field, then set every bit of the
  field to 1.
- Encoding: ttt = `110`.

      ENC:  `1110 1110 11mm mrrr`
      EXT1: `0000 Dooo ooWw wwww`

- Allowed EA: `Dn (An) d16An idxAn absW absL`.
- Flags: X `-`. N `*`. Z `*`. V `0`. C `0`, from the field before the
  change.
- Exceptions: none of its own.

### BFEXTU: extract a bit field, unsigned

- Forms: `BFEXTU <ea>{offset:width},Dn`
- Sizes: unsized.
- Operation: Dn = the field value, zero-extended to 32 bits (all 32 bits
  of Dn are written).
- Encoding: ttt = `001`.

      ENC:  `1110 1001 11mm mrrr`
      EXT1: `0ggg Dooo ooWw wwww`   g = destination Dn

- Allowed EA: `Dn (An) d16An idxAn absW absL d16PC idxPC`.
- Flags: X `-`. N `*` MSB of the field (not of the 32-bit result). Z `*`.
  V `0`. C `0`.
- Exceptions: none of its own.

### BFEXTS: extract a bit field, signed

- Forms: `BFEXTS <ea>{offset:width},Dn`
- Sizes: unsized.
- Operation: Dn = the field value, sign-extended from the field's most
  significant bit to 32 bits.
- Encoding: ttt = `011`.

      ENC:  `1110 1011 11mm mrrr`
      EXT1: `0ggg Dooo ooWw wwww`   g = destination Dn

- Allowed EA: `Dn (An) d16An idxAn absW absL d16PC idxPC`.
- Flags: X `-`. N `*`. Z `*`. V `0`. C `0`.
- Exceptions: none of its own.

### BFFFO: find the first one in a bit field

- Forms: `BFFFO <ea>{offset:width},Dn`
- Sizes: unsized.
- Operation: scan the field from its most significant (first) bit for a
  bit that is 1. Dn = field offset + the position of that bit within the
  field (0 for the first bit). If no bit of the field is 1, Dn = field
  offset + field width. All 32 bits of Dn are written. Nothing else is
  changed.
- Encoding: ttt = `101`.

      ENC:  `1110 1101 11mm mrrr`
      EXT1: `0ggg Dooo ooWw wwww`   g = destination Dn

- Allowed EA: `Dn (An) d16An idxAn absW absL d16PC idxPC`.
- Flags: X `-`. N `*`. Z `*`. V `0`. C `0`, from the field.
- Exceptions: none of its own.
- Notes:
  - "Field offset" in the result is the offset operand as given: the
    immediate 0-31, or the register's value. The manual does not say
    whether, for a data-register EA with a register offset outside 0-31,
    the result uses the full offset value or the offset modulo 32.
    `[UNDEF]` (U-I1-9).
  - `[ERRATUM?]` The BFFFO page (printed 4-43) draws the opcode word with
    the bit pattern of BFEXTU (`1110 1001 11..`). The PRM format summary
    (printed 8-21) gives `1110 1101 11..`, which is the only pattern that
    keeps the eight instructions distinct. `1110 1101 11` is used here
    (U-I1-8).

### BFINS: insert a bit field

- Forms: `BFINS Dn,<ea>{offset:width}`
- Sizes: unsized.
- Operation: the low `width` bits of Dn are written into the field (bit
  width-1 of Dn becomes the field's first bit, bit 0 of Dn its last).
  Dn itself is not changed.
- Encoding: ttt = `111`.

      ENC:  `1110 1111 11mm mrrr`
      EXT1: `0ggg Dooo ooWw wwww`   g = source Dn

- Allowed EA: `Dn (An) d16An idxAn absW absL`.
- Flags: X `-`. N `*` MSB of the inserted value (bit width-1 of Dn). Z `*`
  set if the inserted value is zero. V `0`. C `0`.
- Exceptions: none of its own.
- Notes: the source register, the offset register, the width register
  and a data-register destination may coincide in any combination; all
  inputs are the values before the instruction.

---

## 7. Compare and swap

### CAS: compare and swap

- Forms: `CAS Dc,Du,<ea>`
- Sizes: byte, word, long.
- Operation:
  1. Read the memory operand at the EA.
  2. Compute memory operand - Dc at the operation size and set N Z V C
     as for CMP.
  3. If they are equal (Z = 1): write Du (low byte/word/long) to the
     memory operand.
     If not equal: copy the memory operand into Dc.
  The read and the write form one locked read-modify-write sequence on
  the bus (the memory interface's RMW indication), so that no other bus
  master can get between them.
- Encoding:

      ENC:  `0000 1ss0 11mm mrrr`   s = size (01 byte, 10 word, 11 long)
      EXT1: `0000 000u uu00 0ccc`   u = Du (update), c = Dc (compare)

  `ss = 00` with this pattern is the static BSET, not CAS.
- Allowed EA: memory alterable: `(An) (An)+ -(An) d16An idxAn absW absL`.
- Flags: X `-`. N Z V C `*` compare flags of (memory operand - Dc).
- Privilege and exceptions: none of its own.
- Notes:
  - On a failed compare the manual only says the memory operand is
    written to Dc. For byte and word sizes the general register rule
    (PRM 1-25) applies: only the low 8 or 16 bits of Dc change.
  - The manual states that the 68040, unlike the others, writes the
    memory operand back when the compare fails. So on the 68020 a failed
    compare performs no write.
  - Du and Dc may be the same register.
  - Bits 15-9 and 5-3 of EXT1 are drawn as zero; the effect of non-zero
    bits is not stated. `[UNDEF]` (U-I1-7).

### CAS2: compare and swap, two operands

- Forms: `CAS2 Dc1:Dc2,Du1:Du2,(Rn1):(Rn2)`
- Sizes: word, long (no byte form).
- Operation: the two memory operands are at the addresses held in Rn1
  and Rn2 (each may be a data or an address register; the register value
  is used as the address and is not changed).
  1. Compare memory operand 1 with Dc1 (operand 1 - Dc1), setting the
     flags.
  2. If equal, compare memory operand 2 with Dc2 (operand 2 - Dc2),
     setting the flags.
  3. If both were equal: write Du1 to memory operand 1 and Du2 to memory
     operand 2.
     If either was not equal: copy memory operand 1 into Dc1 and memory
     operand 2 into Dc2 (both, whichever compare failed).
  The whole sequence is one locked read-modify-write sequence.
- Encoding:

      ENC:  `0000 1ss0 1111 1100`   s = size (10 word, 11 long)
      EXT1: `annn 000u uu00 0ccc`   a/n = Rn1 (a: 0 data, 1 address register), u = Du1, c = Dc1
      EXT2: `annn 000u uu00 0ccc`   a/n = Rn2, u = Du2, c = Dc2

- Allowed EA: none (the addresses are in Rn1 and Rn2).
- Flags: X `-`. N Z V C `*` compare flags of the last comparison made:
  the first if it failed, otherwise the second.
- Exceptions: none of its own.
- Notes:
  - If Dc1 and Dc2 are the same register and the comparison fails, the
    register receives memory operand 1.
  - If the two memory operands overlap, the result of any memory update
    is undefined. `[UNDEF]` (U-I1-11).
  - For word size, the low 16 bits of the Dc registers are loaded on
    failure (general register rule, PRM 1-25).
  - As for CAS, no write on failure on the 68020 (the manual attributes
    a write-back only to the 68040).
  - The opcode pattern with `ss = 01` (`0000 1010 1111 1100`) is not
    CAS2 (no byte form) and is not CAS either (immediate is not an
    allowed EA); see the opcode map.
  - Zero-drawn bits of EXT1/EXT2 (11-9, 5-3): effect when non-zero not
    stated. `[UNDEF]` (U-I1-7).
  - The manual does not state the order of the two writes or reads
    beyond the compare order above.

---

## 8. Breakpoint and module call

### BKPT: breakpoint

- Forms: `BKPT #<data>` (data 0 to 7)
- Sizes: unsized.
- Encoding:

      ENC: `0100 1000 0100 1vvv`   v = breakpoint number

- Operation on the 68020 (PRM 4-53/4-54 and UM 5.4.2, printed 5-50):
  1. The processor runs a breakpoint acknowledge bus cycle: a word-sized
     read in CPU space (function code 7), CPU-space type 0 (address bits
     19-16 = 0), with the breakpoint number on address bits 4-2 and all
     other address bits 0.
  2. If the cycle ends normally, the word returned on the data bus is
     treated as an opcode word: it replaces the BKPT opcode in the
     instruction stream and is executed in its place.
  3. If the cycle ends with a bus error, the processor takes an illegal
     instruction exception (vector 4) for the BKPT instruction.
- Allowed EA: none.
- Flags: all `-` (by the BKPT itself).
- Privilege and exceptions: not privileged. Illegal instruction
  exception as described.
- Notes: this needs a decision in the memory interface: either the core
  offers the breakpoint acknowledge cycle to the adapter (which can
  answer "bus error" always), or the core always behaves as if the cycle
  ended with a bus error and goes straight to the illegal instruction
  exception. The second is what a system without breakpoint hardware
  shows. Recorded as U-I1-12 for the specification's decision list.

### CALLM: call module (not implemented by this project)

- Forms: `CALLM #<data>,<ea>`
- Encoding:

      ENC:  `0000 0110 11mm mrrr`
      EXT1: `0000 0000 cccc cccc`   c = argument byte count, 0-255

- Allowed EA: control: `(An) d16An idxAn absW absL d16PC idxPC`.
- What the manual says: CALLM is a valid MC68020 instruction (and only
  the MC68020 has it). The EA addresses a module descriptor; the
  instruction builds a module call frame on the stack holding the
  current module state, takes the argument byte count from EXT1, and
  loads a new module state from the descriptor. Condition codes are not
  affected. The same count is later removed from the stack by RTM.
- What this core does: the owner's requirements put CALLM and RTM out of
  scope. The opcode is recognised by the pattern above and trapped
  instead of executed. The manual, treating CALLM as implemented, does
  not name a trap for it; the choice of exception (illegal instruction,
  vector 4, is the natural one for an opcode the processor does not
  implement) belongs to the specification's decision list (U-I1-13).
- Notes: the same opcode pattern with EA mode bits `000` or `001`
  (`0000 0110 1100 drrr`) is RTM. Other EA modes not in the list above
  are not CALLM.

---

## 9. Coprocessor instructions (F-line): recognised, never executed

The core has no coprocessor interface. This section records the opcode
patterns so that the opcode map is complete, and what must happen.

All coprocessor instructions have bits 15-12 = `1111`. Bits 11-9 are the
coprocessor ID `iii` (0 to 7) and bits 8-6 the instruction type:

| type (bits 8-6) | instruction | opcode word | words that follow |
| --- | --- | --- | --- |
| `000` | cpGEN (general) | `1111 iii0 00mm mrrr` | a command word, then EA or coprocessor-defined words |
| `001` | cpScc (set byte on condition) | `1111 iii0 01mm mrrr`, EA data alterable | a condition word (`0000 0000 00pp pppp`, p = coprocessor condition), then EA words |
| `001` | cpDBcc (decrement and branch) | `1111 iii0 0100 1rrr`, r = Dn counter | condition word, then a 16-bit displacement |
| `001` | cpTRAPcc (trap on condition) | `1111 iii0 0111 1ooo` | condition word, then 0, 1 or 2 operand words: o = `100` none, `010` one word, `011` two words |
| `01s` | cpBcc (branch on condition) | `1111 iii0 1spp pppp`, s = 0 16-bit / 1 32-bit displacement, p = condition | displacement word(s) |
| `100` | cpSAVE | `1111 iii1 00mm mrrr` | (privileged; see the supervisor instruction part) |
| `101` | cpRESTORE | `1111 iii1 01mm mrrr` | (privileged; see the supervisor instruction part) |

    ENC: `1111 iii0 00mm mrrr`   cpGEN
    ENC: `1111 iii0 01mm mrrr`   cpScc
    ENC: `1111 iii0 0100 1rrr`   cpDBcc
    ENC: `1111 iii0 0111 1ooo`   cpTRAPcc
    ENC: `1111 iii0 1spp pppp`   cpBcc

What the manual says the 68020 does: for a line-F opcode it starts a
coprocessor communication bus cycle in CPU space addressed to
coprocessor `iii`. If no such coprocessor exists and that cycle ends
with a bus error, the processor takes the unimplemented-instruction
(F-line) exception, vector number 11 (UM 6.1.5, printed 6-7). The stack
frame and the saved PC (the address of the F-line opcode) are in the
exceptions part.

What this core does: every opcode word with bits 15-12 = `1111` takes
the F-line exception (vector 11) without any bus cycle, exactly as a
68020 system with no coprocessor fitted would. The words after the
opcode are not fetched or interpreted, the EA is not evaluated, no
register or flag changes, and none of the coprocessor instructions'
described operations (below, for reference only) takes place.

Reference only (operations the manual gives, performed by a 68020 with
a coprocessor): cpBcc branches relative to the address of its first
displacement word when the coprocessor reports the condition true;
cpDBcc decrements the low word of Dn when the condition is false and
branches unless the result is -1; cpScc writes `$FF` or `$00` to a byte;
cpTRAPcc takes vector 7 when the condition is true; cpGEN passes its
command word to the coprocessor. None of this is implemented.

Notes:

- The instruction pages say a coprocessor ID of 000 gives an F-line
  exception on the MC68030 (where ID 0 is the on-chip MMU). The same
  section of the UM (printed 6-7) has a paragraph about opcodes with
  bits 11-9 = `000` being memory-management instructions that take a
  privilege violation in user mode; whether that paragraph applies to
  the MC68020, which has no on-chip MMU, is for the exceptions part to
  settle. For this file's purpose: all `1111 ....` opcodes take vector
  11. `[UNDEF]` (U-I1-14).
- Privilege: the user-mode coprocessor instructions above are not
  privileged. cpSAVE and cpRESTORE are privileged on a real 68020; which
  exception a user-mode cpSAVE/cpRESTORE takes on a system with no
  coprocessor (privilege violation or F-line) is covered in the
  supervisor instruction part.

---

## Undefined or unclear points

1. **U-I1-1** High byte of byte-sized immediate and "byte in a word"
   extension fields (byte immediates of ADDI/ANDI/CMPI and similar;
   ANDI to CCR mask word; static bit-number word). The manual draws
   these bits as zero or leaves them unlabelled and does not say what a
   non-zero value does (PRM 4-9, 4-18, 4-20, 4-29, 4-79). Suggestion:
   ignore the high byte (use bits 7-0 only), no exception.
2. **U-I1-2** ABCD: N and V are undefined after the instruction (PRM
   4-2). Suggestion: pick the cheapest deterministic rule and let the
   test harness mask N and V for ABCD, or match the oracle if it is
   free to do so.
3. **U-I1-3** ABCD with a digit above 9 in either operand: result and
   flags not defined (PRM 4-2 only describes valid packed BCD).
   Suggestion: define the result by the usual binary-add-then-correct
   procedure and document it in the architecture notes; the harness
   should treat invalid-digit cases as "compare with oracle, not with
   manual".
4. **U-I1-4** Instructions with two implicit memory operands (ABCD and
   ADDX memory forms, CMPM): the order of the two register updates and
   the two reads is not given, and neither is the behaviour when both
   fields name the same address register (PRM 4-2, 4-13, 4-81).
   Suggestion: treat the source operand first, completely (update Ay,
   read), then the destination (update Ax, read, write); with the same
   register this gives two successive updates.
5. **U-I1-5** CHK: Z, V, C undefined; N undefined when the value is in
   bounds, and not stated when both out-of-bounds conditions hold (PRM
   4-69). Suggestion: N = 1 if Dn < 0, else N = 0 if Dn > bound, else N
   unchanged or 0; harness masks the undefined flags.
6. **U-I1-6** CHK2 / CMP2: N and V undefined (PRM 4-71, 4-82). The
   comparison rule is given only through the "order the bounds for
   signed or unsigned use" guidance; behaviour with bounds ordered
   wrongly for both readings is not stated. Suggestion: the modular rule
   in the CHK2 entry; Z from equality with either bound at the
   comparison width.
7. **U-I1-7** Zero-drawn bits in the extension words of CHK2/CMP2 (bits
   10-0), CAS (15-9, 5-3) and CAS2 (11-9, 5-3 of both words): effect of
   non-zero bits not stated (PRM 4-67, 4-68, 4-72, 4-83). Suggestion:
   ignore them (do not decode them), unless the opcode map part finds a
   statement that they make the instruction illegal.
8. **U-I1-8** `[ERRATUM?]` items in the PRM pages read:
   (a) BFFFO opcode word printed with BFEXTU's pattern on printed 4-43;
   the format summary (printed 8-21) gives `1110 1101 11`, used here.
   (b) BSET static extension word drawn one bit short on printed 4-58;
   read as eight zeros plus an 8-bit number, like its three siblings.
   (c) "bits 3-4" vs "bits 4-3" in bit-field Dw text; same meaning.
   (d) The Bcc page's condition list prints "CC(HI)" and "CS(LO)"; HI is
   a separate condition (`0010`), the alternative name of CC is HS.
   Encodings are unaffected.
9. **U-I1-9** Bit field in a data register with a register-supplied
   offset outside 0-31: PRM 1-25 says the field wraps within the
   register, the field description says a register offset ranges over
   the full signed 32 bits, and nothing says the offset is reduced
   modulo 32 for a register destination, nor which offset value BFFFO
   adds into its result in that case (PRM 4-34, 4-43). Suggestion: field
   position uses offset modulo 32; decide BFFFO's result (full offset or
   offset modulo 32, plus bit position) against the oracle and record
   it.
10. **U-I1-10** Bit-field instructions: effect of non-zero "must be
    zero" bits in the extension word; whether memory updates are locked
    sequences (nothing requires it); order of byte accesses in a field
    spanning several bytes; behaviour if only part of a multi-byte field
    access faults (PRM 4-33 to 4-52). Suggestion: ignore the reserved
    bits; no lock; read all bytes, then write all bytes.
11. **U-I1-11** CAS2 with overlapping memory operands: memory result
    explicitly undefined (PRM 4-68). Suggestion: no special handling.
12. **U-I1-12** BKPT: the manual defines a breakpoint acknowledge cycle
    whose normal termination supplies a replacement opcode. Whether the
    core's memory interface carries this cycle, or the core always takes
    the illegal instruction exception, is an interface decision (PRM
    4-53; UM printed 5-50). Suggestion: always take the illegal
    instruction exception (vector 4) unless the interface document
    chooses to expose CPU-space cycles.
13. **U-I1-13** CALLM (and RTM): valid on a real MC68020, out of scope
    here by the owner's requirements; the manual names no trap for it.
    Suggestion: illegal instruction exception, vector 4, with the saved
    PC pointing at the CALLM opcode; nothing fetched beyond the opcode
    word.
14. **U-I1-14** F-line opcodes with coprocessor ID 000 and user-mode
    execution: the UM's paragraph about bits 11-9 = `000` (memory
    management instructions, privilege violation in user mode) reads as
    text for a processor with an MMU, and the PRM instruction pages
    mention ID 000 only for the MC68030. Suggestion: on this core every
    F-line opcode takes vector 11 in both privilege levels (subject to
    what the supervisor part decides for cpSAVE/cpRESTORE).
