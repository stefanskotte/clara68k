# Integer instructions, part 2: DBcc to PEA

File tag `I2`. Source: Programmer's Reference Manual (PRM), section 4,
printed pages 4-90 to 4-159 (PDF pages 194 to 263). Everything here is
restated in this project's own words and notation; see `docs/SPEC.md` for
the notation (`ENC:` lines, effective-address tokens, flag symbols).

## Rules common to every entry in this file

- None of the instructions in this file is privileged. (The 68020's
  `MOVE from SR` is privileged and is specified with the other
  privileged instructions; see the cross-reference entry below.)
- Unless an entry says otherwise, an instruction can raise only the
  exceptions that any instruction can raise: a bus error on one of its
  memory accesses, a trace exception after it, and an interrupt after
  it. These are specified in the exceptions part and are not repeated.
- An opcode whose EA field holds a mode that the entry does not list
  under `Allowed EA` is not that instruction. Several such patterns are
  other instructions (the entries point these out); the rest are illegal
  instructions (vector 4). The opcode-map part is the authority on what
  each such pattern decodes to.
- Extension words follow the opcode word in this order: first any word
  that belongs to the instruction itself (immediate data, register mask,
  the multiply/divide extension word, displacement), then the extension
  words of the effective address. `MOVE` is the one instruction here
  with two effective addresses: the source's extension words come before
  the destination's. (This order is the general instruction format of
  PRM section 2; it is specified in the addressing part.)
- Immediate data of byte size occupies the low byte (bits 7-0) of one
  extension word; of word size, one whole extension word; of long size,
  two extension words with the high-order word first.
- Byte operations on a data register change bits 7-0 only, word
  operations bits 15-0 only; the other bits of the register keep their
  value. Flags N and Z are always taken from the result at the operation
  size ("negative" means the most significant bit of the result at that
  size is 1).
- Condition names and their 4-bit codes (`cccc`) are defined once, in the
  model part (condition tests table).

---

### DBcc: test condition, decrement counter, branch

- Forms: `DBcc Dn,<label>` (`DBRA` is a common assembler alias of `DBF`).
- Sizes: the counter is a word (low 16 bits of Dn); the displacement is
  16 bits.
- Operation:

      if condition cccc is true:
          do nothing; continue with the next instruction
      else:
          Dn[15:0] := Dn[15:0] - 1          ; bits 31-16 of Dn unchanged
          if Dn[15:0] == $FFFF (-1):
              continue with the next instruction
          else:
              PC := (address of the DBcc opcode word + 2) + sign_extend(d16)

  The condition is tested first. When it is true the counter is not
  touched. The branch base is the address of the displacement word
  itself (opcode address + 2).
- Encoding:

      ENC: `0101 cccc 1100 1rrr`   c = condition code, r = counter register Dn
      EXT1: `dddd dddd dddd dddd`  d = 16-bit two's-complement displacement, in bytes

  All 16 condition codes are valid, including T (never loops, never
  decrements) and F (pure counted loop).
- Allowed EA: none (no EA field).
- Flags: X `-` N `-` Z `-` V `-` C `-`.
- Privilege and exceptions: not privileged. A taken branch to an odd
  address gives an address error (see the exceptions part) `[GK]`: the
  DBcc pages do not mention it.
- Notes:
  - A counter of 0 on entry decrements to $FFFF and falls through, so a
    loop closed by DBF with initial count n runs n+1 times.
  - Only the low word of Dn takes part and only the low word is written.

---

### DIVS, DIVSL: signed divide

- Forms:

  | form | meaning |
  | --- | --- |
  | `DIVS.W <ea>,Dn` | 32-bit dividend / 16-bit divisor, giving 16-bit quotient and 16-bit remainder |
  | `DIVS.L <ea>,Dq` | 32 / 32, giving 32-bit quotient; remainder discarded |
  | `DIVS.L <ea>,Dr:Dq` | 64 / 32, giving 32-bit quotient and 32-bit remainder |
  | `DIVSL.L <ea>,Dr:Dq` | 32 / 32, giving 32-bit quotient and 32-bit remainder |

- Sizes: word form (source operand is a word) and long form (source
  operand is a long).
- Operation (all values signed, two's complement):

      WORD FORM
          divisor  := 16-bit source operand
          dividend := Dn[31:0]
          if divisor == 0: take the divide-by-zero trap
          q := dividend / divisor, truncated toward zero
          r := dividend - q * divisor      ; r has the sign of the dividend
          if q does not fit in 16 signed bits (-32768..32767):
              V := 1; Dn is left unchanged
          else:
              Dn[15:0] := q ; Dn[31:16] := r

      LONG FORM (extension word fields: Dq, Dr, size bit z)
          divisor := 32-bit source operand
          if z == 0: dividend := Dq[31:0]                    (32 bits)
          if z == 1: dividend := Dr[31:0] : Dq[31:0]         (64 bits, Dr is the high half)
          if divisor == 0: take the divide-by-zero trap
          q := dividend / divisor, truncated toward zero
          r := dividend - q * divisor
          if q does not fit in 32 signed bits:
              V := 1; Dq and Dr are left unchanged
          else:
              Dr := r
              Dq := q          ; if Dr and Dq are the same register, only q is kept

  The three long forms are one encoding: `DIVS.L <ea>,Dq` is z = 0 with
  Dr = Dq; `DIVSL.L <ea>,Dr:Dq` is z = 0 with Dr different from Dq;
  `DIVS.L <ea>,Dr:Dq` is z = 1.
- Encoding, word form:

      ENC: `1000 ddd1 11mm mrrr`   d = Dn (dividend and result), mmm/rrr = source EA

- Encoding, long form (shared with DIVU/DIVUL and distinguished from
  MULS.L/MULU.L by bit 6 of the opcode word):

      ENC: `0100 1100 01mm mrrr`   mmm/rrr = source EA
      EXT1: `0qqq 1z00 0000 0hhh`

  | field | bits | meaning |
  | --- | --- | --- |
  | (fixed) | 15 | 0 |
  | q | 14-12 | Dq: low 32 bits of the dividend; receives the quotient |
  | (sign) | 11 | 1 = signed (DIVS/DIVSL); 0 = unsigned (DIVU/DIVUL) |
  | z | 10 | 0 = 32-bit dividend in Dq; 1 = 64-bit dividend in Dr:Dq |
  | (fixed) | 9-3 | shown as 0 by the manual; behaviour when not 0 is not stated `[UNDEF]` (U-I2-1) |
  | h | 2-0 | Dr: receives the remainder; when z = 1 it also supplies the high 32 bits of the dividend |

- Allowed EA (source): `Dn (An) (An)+ -(An) d16An idxAn absW absL d16PC
  idxPC imm` (data modes; everything except `An`). `[ERRATUM?]` The text
  of both DIVS format pages calls these "data alterable" modes, but the
  mode tables printed on the same pages allow `d16PC`, `idxPC` and `imm`,
  as do the DIVU pages and their text. The tables are taken as correct
  (U-I2-2). The immediate operand is one word in the word form and two
  words in the long form.
- Flags:

  | case | X | N | Z | V | C |
  | --- | --- | --- | --- | --- | --- |
  | normal completion | `-` | `*` quotient negative | `*` quotient zero | `0` | `0` |
  | overflow | `-` | `U` `[UNDEF]` | `U` `[UNDEF]` | `1` | `0` |
  | divide by zero | `-` | `U` `[UNDEF]` | `U` `[UNDEF]` | `U` `[UNDEF]` | `0` |

  N and Z look at the quotient at its own size (16 bits in the word form,
  32 bits in the long form). C is cleared in every case. (U-I2-3, U-I2-4)
- Privilege and exceptions: not privileged. Divisor zero: integer
  divide-by-zero exception, vector 5 (the exceptions part gives the
  stack frame and the saved PC). The trap is taken instead of storing
  any result.
- Notes:
  - The manual states the sign rule for the remainder (same sign as the
    dividend) in the word-form paragraph only. This spec applies it to
    the long forms too, since it is the only rule consistent with a
    quotient truncated toward zero (U-I2-5).
  - "Overflow may be detected and set before the instruction completes":
    on overflow the destination register(s) keep their old values. The
    manual does not say exactly which operand values are detected as
    overflow other than "quotient larger than a 16-bit (32-bit) signed
    integer"; in particular the case of the most negative dividend
    divided by -1 ($80000000 / -1 in the 32-bit forms) produces a
    quotient that does not fit and is therefore an overflow by that rule.
  - With z = 1 and Dr = Dq the same register would be both halves of the
    dividend; the manual does not address this `[UNDEF]` (U-I2-6).
  - With z = 0 and Dr different from Dq, the old contents of Dr are not
    used as input; Dr is simply overwritten with the remainder.
  - When the source EA is `Dn` and that register is also Dq or Dr, the
    divisor is the value before the instruction (operands are read
    before results are written; the manual does not discuss this case).

---

### DIVU, DIVUL: unsigned divide

- Forms: `DIVU.W <ea>,Dn` (32/16 giving 16r:16q), `DIVU.L <ea>,Dq`
  (32/32 giving 32q), `DIVU.L <ea>,Dr:Dq` (64/32 giving 32r and 32q),
  `DIVUL.L <ea>,Dr:Dq` (32/32 giving 32r and 32q).
- Sizes: word form and long form, as DIVS.
- Operation: exactly as DIVS/DIVSL, with all values unsigned:
  `q := floor(dividend / divisor)`, `r := dividend - q * divisor`.
  Overflow is: q greater than $FFFF (word form) or greater than
  $FFFFFFFF (long form). Result placement, the "operands unchanged on
  overflow" rule, the Dr = Dq rule and the divide-by-zero trap are the
  same as for DIVS.
- Encoding, word form:

      ENC: `1000 ddd0 11mm mrrr`   d = Dn (dividend and result), mmm/rrr = source EA

- Encoding, long form:

      ENC: `0100 1100 01mm mrrr`
      EXT1: `0qqq 0z00 0000 0hhh`   fields as in the DIVS table; bit 11 = 0 selects unsigned

- Allowed EA (source): `Dn (An) (An)+ -(An) d16An idxAn absW absL d16PC
  idxPC imm` (data modes).
- Flags: the same table as DIVS. In the normal case N is the most
  significant bit of the quotient (bit 15 in the word form, bit 31 in the
  long form), Z is set for a zero quotient, V = 0, C = 0, X unchanged.
  On overflow V = 1, N and Z undefined `[UNDEF]`, C = 0. On divide by
  zero N, Z and V are undefined `[UNDEF]`, C = 0.
- Privilege and exceptions: not privileged. Divisor zero: vector 5.
- Notes:
  - `[ERRATUM?]` The note on the DIVU word-format page (printed 4-97)
    says overflow is a quotient larger than a 16-bit *signed* integer.
    The matching note for the long form (4-99) says 32-bit *unsigned*.
    For an unsigned divide the word-form limit is taken to be the 16-bit
    unsigned range, i.e. overflow when q > $FFFF (U-I2-7).
  - In the word form, overflow is equivalent to
    `Dn[31:16] >= divisor` (a consequence of the arithmetic, not a
    manual statement); in the 64/32 form, to `Dr >= divisor`.
  - Unused extension-word bits, Dr = Dq with z = 1, and register overlap
    with the source: as for DIVS (U-I2-1, U-I2-6).

---

### EOR: exclusive OR, data register to destination

- Forms: `EOR Dn,<ea>`.
- Sizes: byte, word, long.
- Operation: `dest := dest XOR Dn` at the operation size. The source is
  always a data register; there is no memory-to-register form.
- Encoding:

      ENC: `1011 ddd1 ssmm mrrr`   d = source Dn, s = size, mmm/rrr = destination EA

  | s (bits 7-6) | size |
  | --- | --- |
  | 00 | byte |
  | 01 | word |
  | 10 | long |

  (The manual gives this as a 3-bit opmode in bits 8-6: 100 byte, 101
  word, 110 long. Opmode 111 is CMPA.L, not EOR. EA mode 001 with these
  opmodes is CMPM, not EOR.)
- Allowed EA (destination): `Dn (An) (An)+ -(An) d16An idxAn absW absL`
  (data alterable).
- Flags: X `-`; N `*` most significant bit of the result; Z `*` result
  is zero; V `0`; C `0`.
- Privilege and exceptions: none specific.
- Notes: assemblers turn an EOR with an immediate source into EORI.

---

### EORI: exclusive OR immediate

- Forms: `EORI #<data>,<ea>`.
- Sizes: byte, word, long. The immediate has the operation size.
- Operation: `dest := dest XOR immediate`.
- Encoding:

      ENC: `0000 1010 ssmm mrrr`   s = size (00 byte, 01 word, 10 long), mmm/rrr = destination EA
      EXT1: `---- ---- iiii iiii`  byte: data in bits 7-0 of one extension word
      EXT1: `iiii iiii iiii iiii`  word: one extension word
      EXT1/EXT2:                   long: two extension words, high-order word first

  Size 11 is not EORI. The pattern `0000 1010 0011 1100` ($0A3C) is
  EORI to CCR and `0000 1010 0111 1100` ($0A7C) is EORI to SR (privileged
  part).
- Allowed EA (destination): `Dn (An) (An)+ -(An) d16An idxAn absW absL`
  (data alterable).
- Flags: X `-`; N `*` most significant bit of the result; Z `*` result
  is zero; V `0`; C `0`.
- Privilege and exceptions: none specific.
- Notes: for the byte size the manual defines only the low byte of the
  immediate word; the upper byte's value is not stated to matter
  `[UNDEF]` (U-I2-8). The immediate words come before the destination's
  EA extension words.

---

### EORI to CCR: exclusive OR immediate to the condition codes

- Forms: `EORI #<data>,CCR`.
- Sizes: byte.
- Operation: `CCR := CCR XOR immediate[7:0]`. Only the implemented CCR
  bits (X N Z V C, bits 4-0) exist; bits 7-5 of the CCR stay zero. The
  system byte of the SR is not touched.
- Encoding:

      ENC: `0000 1010 0011 1100`   ($0A3C)
      EXT1: `0000 0000 iiii iiii`  i = 8-bit immediate

- Allowed EA: none.
- Flags: X `*` inverted if immediate bit 4 is 1, else unchanged; N `*`
  same with bit 3; Z `*` bit 2; V `*` bit 1; C `*` bit 0.
- Privilege and exceptions: not privileged.
- Notes: the manual draws bits 15-8 of the extension word as zeros and
  does not say what happens if they are not `[UNDEF]` (U-I2-8).

---

### EXG: exchange two registers

- Forms: `EXG Dx,Dy`; `EXG Ax,Ay`; `EXG Dx,Ay`.
- Sizes: long (all 32 bits of both registers are swapped).
- Operation: `Rx <-> Ry`.
- Encoding (the manual's 5-bit opmode is bits 7-3):

      ENC: `1100 xxx1 0100 0yyy`   opmode 01000: x = Dx, y = Dy
      ENC: `1100 xxx1 0100 1yyy`   opmode 01001: x = Ax, y = Ay
      ENC: `1100 xxx1 1000 1yyy`   opmode 10001: x = Dx (always the data register), y = Ay (always the address register)

  No other opmode value is EXG. (The neighbouring patterns in line $C
  with bit 8 set are ABCD, MULS and AND; see the opcode map.)
- Allowed EA: none.
- Flags: X `-` N `-` Z `-` V `-` C `-`.
- Privilege and exceptions: none specific.
- Notes: exchanging a register with itself leaves it unchanged. `Ay` may
  be A7, meaning the active stack pointer.

---

### EXT, EXTB: sign-extend a data register

- Forms: `EXT.W Dn` (byte to word), `EXT.L Dn` (word to long),
  `EXTB.L Dn` (byte to long).
- Sizes: word result or long result.
- Operation:

  | form | effect |
  | --- | --- |
  | EXT.W | Dn[15:8] := eight copies of Dn[7]; Dn[31:16] unchanged |
  | EXT.L | Dn[31:16] := sixteen copies of Dn[15] |
  | EXTB.L | Dn[31:8] := twenty-four copies of Dn[7] |

- Encoding (opmode in bits 8-6):

      ENC: `0100 1000 1000 0rrr`   opmode 010: EXT.W
      ENC: `0100 1000 1100 0rrr`   opmode 011: EXT.L
      ENC: `0100 1001 1100 0rrr`   opmode 111: EXTB.L

  r = Dn. These are the MOVEM register-to-memory patterns (and, for
  opmode 111, the LEA pattern position) with EA mode 000; other EA modes
  belong to those instructions.
- Allowed EA: none (data register only).
- Flags: X `-`; N `*` result negative; Z `*` result zero; V `0`; C `0`.
  The result is the word for EXT.W and the long word for EXT.L and
  EXTB.L.
- Privilege and exceptions: none specific.

---

### ILLEGAL: take the illegal-instruction exception

- Forms: `ILLEGAL`.
- Sizes: none.
- Operation: starts illegal-instruction exception processing, vector 4:
  the stacked frame holds, pushed in this order, the format/vector-offset
  word, the PC (long) and the SR (word), on the supervisor stack; the PC
  is then loaded from the vector. The exceptions part defines the frame
  and which PC value is saved.
- Encoding:

      ENC: `0100 1010 1111 1100`   ($4AFC)

- Allowed EA: none.
- Flags: X `-` N `-` Z `-` V `-` C `-` (the saved SR holds the flags
  unchanged).
- Privilege and exceptions: not privileged; always raises vector 4.
- Notes: $4AFC is the one pattern guaranteed to remain an illegal
  instruction. (It sits in the TAS position with an EA of mode 111,
  register 100, which TAS does not allow.) Every other unassigned
  pattern also takes vector 4 today but is reserved by Motorola.

---

### JMP: jump

- Forms: `JMP <ea>`.
- Sizes: none.
- Operation: `PC := effective address` (the address itself, not the
  memory contents at it).
- Encoding:

      ENC: `0100 1110 11mm mrrr`

- Allowed EA: `(An) d16An idxAn absW absL d16PC idxPC` (control).
- Flags: X `-` N `-` Z `-` V `-` C `-`.
- Privilege and exceptions: not privileged. An odd target address gives
  an address error (see the exceptions part) `[GK]`: not stated on the
  JMP page.

---

### JSR: jump to subroutine

- Forms: `JSR <ea>`.
- Sizes: none.
- Operation:

      SP := SP - 4
      long at (SP) := address of the instruction that follows the JSR
                      (i.e. after the opcode word and all its EA extension words)
      PC := effective address

  SP is the active stack pointer (A7).
- Encoding:

      ENC: `0100 1110 10mm mrrr`

- Allowed EA: `(An) d16An idxAn absW absL d16PC idxPC` (control).
- Flags: X `-` N `-` Z `-` V `-` C `-`.
- Privilege and exceptions: not privileged. Odd target address: address
  error `[GK]`, as JMP.
- Notes: when the EA is based on A7 (for example `JSR (A7)` or
  `JSR (d16,A7)`), the manual does not say whether the address is
  formed from A7 before or after the push `[UNDEF]` (U-I2-9).

---

### LEA: load effective address

- Forms: `LEA <ea>,An`.
- Sizes: long.
- Operation: `An := effective address` (all 32 bits written; no memory
  access to the operand itself, although a memory-indirect EA reads its
  pointer).
- Encoding:

      ENC: `0100 aaa1 11mm mrrr`   a = destination An

- Allowed EA: `(An) d16An idxAn absW absL d16PC idxPC` (control).
- Flags: X `-` N `-` Z `-` V `-` C `-`.
- Privilege and exceptions: none specific.
- Notes: with EA mode 000 and a = 100 the pattern is EXTB.L, not LEA.

---

### LINK: link and allocate

- Forms: `LINK An,#<displacement>` (word or long displacement).
- Sizes: word displacement (sign-extended to 32 bits) or long
  displacement.
- Operation, in this order:

      SP := SP - 4
      long at (SP) := An
      An := SP
      SP := SP + displacement

  The displacement is a signed two's-complement number; a negative value
  allocates stack space.
- Encoding:

      ENC: `0100 1110 0101 0rrr`   word form, r = An
      EXT1: `dddd dddd dddd dddd`  16-bit displacement

      ENC: `0100 1000 0000 1rrr`   long form, r = An
      EXT1: high-order word of the 32-bit displacement
      EXT2: low-order word of the 32-bit displacement

  (The long form occupies the NBCD pattern with EA mode 001.)
- Allowed EA: none.
- Flags: X `-` N `-` Z `-` V `-` C `-`.
- Privilege and exceptions: none specific.
- Notes:
  - `LINK A7`: the manual gives no special rule. Applying the stated
    order literally, the value pushed is the already-decremented stack
    pointer (old SP - 4), and the final SP is (old SP - 4) +
    displacement `[UNDEF]` (U-I2-10).
  - A displacement that is odd leaves SP odd; the instruction itself
    does not check.

---

### LSL, LSR: logical shift

- Forms: `LSd Dx,Dy` (count in a register); `LSd #<data>,Dy` (count 1 to
  8 in the opcode); `LSd <ea>` (memory, one bit); d = `L` or `R`.
- Sizes: byte, word, long for a register destination; word only for
  memory.
- Operation: shift the operand by `count` positions.
  - LSL: each step moves every bit one place toward the most significant
    end; the bit leaving the top goes to both C and X; a 0 enters at
    bit 0.
  - LSR: each step moves every bit one place toward bit 0; the bit
    leaving bit 0 goes to both C and X; a 0 enters at the top.
  - Count sources: immediate form 1 to 8; register form `Dx mod 64`
    (0 to 63, taken from bits 5-0 of Dx); memory form always 1.
- Encoding, register destination:

      ENC: `1110 cccd ssi0 1rrr`

  | field | bits | meaning |
  | --- | --- | --- |
  | c | 11-9 | i = 0: shift count, 001-111 = 1-7 and 000 = 8. i = 1: number of the data register holding the count |
  | d | 8 | direction: 0 = right (LSR), 1 = left (LSL) |
  | s | 7-6 | size: 00 byte, 01 word, 10 long (11 selects the memory form) |
  | i | 5 | 0 = immediate count, 1 = count in register |
  | (fixed) | 4-3 | 01 = logical shift (other values are ASx, ROXx, ROx) |
  | r | 2-0 | data register that is shifted |

- Encoding, memory destination:

      ENC: `1110 001d 11mm mrrr`   d = direction (0 right, 1 left)

- Allowed EA (memory form): `(An) (An)+ -(An) d16An idxAn absW absL`
  (memory alterable).
- Flags:

  | flag | count not zero | count zero (register form only) |
  | --- | --- | --- |
  | X | `*` last bit shifted out | `-` |
  | N | `*` result negative | `*` operand negative |
  | Z | `*` result zero | `*` operand zero |
  | V | `0` | `0` |
  | C | `*` last bit shifted out | `0` |

- Privilege and exceptions: none specific.
- Notes:
  - The count comes from Dx modulo 64, so it can exceed the operand
    width. By the bit-by-bit definition: with count equal to the operand
    width the result is 0 and C = X = the last bit out (old bit 0 for
    LSL, old most significant bit for LSR); with a larger count the
    result is 0 and C = X = 0. (Derived from the manual's definition; the
    manual does not list these cases.)
  - A zero count leaves the operand and X unchanged but still sets N and
    Z from the operand and clears V and C.
  - The register holding the count is not modified (unless it is also
    the register being shifted, in which case the count is the value
    before the shift).

---

### MOVE: move data

- Forms: `MOVE <ea>,<ea>`.
- Sizes: byte, word, long.
- Operation: `dest := source` at the operation size; flags are set from
  the value moved.
- Encoding:

      ENC: `00ss RRRM MMmm mrrr`

  | field | bits | meaning |
  | --- | --- | --- |
  | s | 13-12 | size: **01 = byte, 11 = word, 10 = long** (this coding is used only by MOVE and MOVEA; 00 is not a MOVE) |
  | R | 11-9 | destination EA **register** field |
  | M | 8-6 | destination EA **mode** field |
  | m | 5-3 | source EA mode |
  | r | 2-0 | source EA register |

  Note that the destination's two fields are in the opposite order
  (register, then mode) to the source's (mode, then register). A
  destination of mode 111 uses R = 000 for `absW` and R = 001 for `absL`.
- Extension words: all source EA extension words (including immediate
  data) first, then all destination EA extension words.
- Allowed EA, source: all modes: `Dn An (An) (An)+ -(An) d16An idxAn absW
  absL d16PC idxPC imm`; but `An` is not allowed as the source of a
  byte-size MOVE.
- Allowed EA, destination: `Dn (An) (An)+ -(An) d16An idxAn absW absL`
  (data alterable). Destination mode 001 (`An`) is MOVEA, below.
- Flags: X `-`; N `*` value moved is negative; Z `*` value moved is zero;
  V `0`; C `0`.
- Privilege and exceptions: none specific.
- Notes:
  - The manual does not state the relative order of evaluating the
    source and destination addresses when both use the same address
    register with post-increment or pre-decrement (for example
    `MOVE (A0)+,(A0)+` or `MOVE -(A0),(A0)`). `[UNDEF]` (U-I2-11).
  - Word and long sources in `An` read the register's low word or whole
    long.

---

### MOVEA: move to an address register

- Forms: `MOVEA <ea>,An`.
- Sizes: word, long.
- Operation: word: `An := sign_extend(16-bit source)`; long:
  `An := source`. All 32 bits of An are always written.
- Encoding:

      ENC: `00ss aaa0 01mm mrrr`   s = size (11 word, 10 long), a = destination An

  This is MOVE with destination mode 001. Size 01 (byte) with
  destination mode 001 is not a valid instruction.
- Allowed EA (source): all modes: `Dn An (An) (An)+ -(An) d16An idxAn
  absW absL d16PC idxPC imm`.
- Flags: X `-` N `-` Z `-` V `-` C `-`.
- Privilege and exceptions: none specific.
- Notes: the destination may be A7 (the active stack pointer); the
  instruction does not force it even.

---

### MOVE from CCR: store the condition codes

- Forms: `MOVE CCR,<ea>`.
- Sizes: word.
- Operation: `dest (word) := $00 : CCR`, i.e. bits 15-8 are zero, bits
  7-5 (unimplemented CCR bits) are zero, bits 4-0 are X N Z V C.
- Encoding:

      ENC: `0100 0010 11mm mrrr`

  (This is the CLR pattern with size field 11.)
- Allowed EA (destination): `Dn (An) (An)+ -(An) d16An idxAn absW absL`
  (data alterable).
- Flags: X `-` N `-` Z `-` V `-` C `-`.
- Privilege and exceptions: not privileged.
- Notes: with a `Dn` destination only bits 15-0 of the register are
  written (word operation).

---

### MOVE to CCR: load the condition codes

- Forms: `MOVE <ea>,CCR`.
- Sizes: word (a whole word is fetched from the source).
- Operation: `CCR := source[7:0]` (only bits 4-0 exist). Bits 15-8 of
  the source are ignored; the system byte of the SR is not changed.
- Encoding:

      ENC: `0100 0100 11mm mrrr`

  (This is the NEG pattern with size field 11.)
- Allowed EA (source): `Dn (An) (An)+ -(An) d16An idxAn absW absL d16PC
  idxPC imm` (data). The immediate is one extension word.
- Flags: X `*` source bit 4; N `*` source bit 3; Z `*` source bit 2;
  V `*` source bit 1; C `*` source bit 0.
- Privilege and exceptions: not privileged.
- Notes: because the operand is a word, `(An)+` and `-(An)` step by 2
  and a memory source is a word read.

---

### MOVE from SR, MOVE to SR: cross-reference only

The page for `MOVE from SR` inside this page range (printed 4-125) is
the MC68000/MC68008 version, which is not privileged. It does not apply
to the 68020. On the 68020, `MOVE SR,<ea>` (`0100 0000 11mm mrrr`, the
NEGX pattern with size 11) is a privileged instruction, and so is
`MOVE <ea>,SR` (`0100 0110 11mm mrrr`, the NOT pattern with size 11).
Both are specified in the privileged-instructions part.

---

### MOVE16: 16-byte block move (MC68040 only; not a 68020 instruction)

- Forms (68040): `MOVE16 (Ax)+,(Ay)+`; `MOVE16 (xxx).L,(An)`;
  `MOVE16 (xxx).L,(An)+`; `MOVE16 (An),(xxx).L`; `MOVE16 (An)+,(xxx).L`.
- Encoding, for recognition only:

      ENC: `1111 0110 0010 0xxx`   post-increment form, x = Ax
      EXT1: `1yyy 0000 0000 0000`  y = Ay

      ENC: `1111 0110 000o oyyy`   absolute form, o = opmode, y = Ay
      EXT1/EXT2: 32-bit absolute address, high word first

- 68020 behaviour: the 68020 does not implement MOVE16. Both opcode
  words have bits 15-12 = 1111, so on the 68020 they are line-F opcodes
  and take the line-F path defined in the exceptions and opcode-map
  parts (in this project: the F-line exception, vector 11). No extension
  word is examined.

---

### MOVEM: move multiple registers

- Forms: `MOVEM <list>,<ea>` (registers to memory); `MOVEM <ea>,<list>`
  (memory to registers).
- Sizes: word, long.
- Operation: the 16-bit mask selects registers; each selected register
  is transferred to or from consecutive memory locations, one operand
  (2 or 4 bytes) per register. A register is selected when its mask bit
  is 1.

  **Registers to memory, control modes** (`(An) d16An idxAn absW absL`):

      addr := effective address
      for each selected register in the order D0..D7, A0..A7:
          store the register's low word (word size) or whole long at addr
          addr := addr + size
      (no register is modified)

  **Registers to memory, `-(An)`**:

      addr := An
      for each selected register in the order A7..A0, D7..D0:
          addr := addr - size
          store the register's low word or whole long at addr
      An := addr        ; the address of the last operand stored

  So the lowest-numbered register still ends at the lowest address, the
  same memory image as the control-mode form. If An itself is in the
  list, the value stored for it is its initial value minus the operation
  size (2 or 4), i.e. `An_initial - size`. (This is the 68020 rule; the
  manual notes the 68000/68010 store the undecremented value.)

  **Memory to registers, control modes** (`(An) d16An idxAn absW absL
  d16PC idxPC`):

      addr := effective address
      for each selected register in the order D0..D7, A0..A7:
          load the register from addr (word size: sign-extend to 32 bits)
          addr := addr + size
      (the register used in the EA is not updated, unless it is in the
       list, in which case it is simply loaded like any other)

  **Memory to registers, `(An)+`**:

      addr := An
      for each selected register in the order D0..D7, A0..A7:
          load the register from addr (word size: sign-extend to 32 bits)
          addr := addr + size
      An := addr        ; last operand address + size

  If An itself is in the list, the value read from memory for it is
  discarded and An ends holding the final incremented address.

  For word size, every loaded register, **data registers as well as
  address registers**, receives the word sign-extended to 32 bits, so all
  32 bits of each loaded register are written.
- Encoding:

      ENC: `0100 1d00 1smm mrrr`
      EXT1: `MMMM MMMM MMMM MMMM`  register list mask

  | field | bits | meaning |
  | --- | --- | --- |
  | d | 10 | direction: 0 = registers to memory, 1 = memory to registers |
  | s | 6 | size: 0 = word, 1 = long |
  | mmm/rrr | 5-0 | effective address |

  Mask layout: bit 0 is always the first register transferred and bit 15
  the last.

  | EA mode | bit 15 ... bit 8 | bit 7 ... bit 0 |
  | --- | --- | --- |
  | control modes and `(An)+` | A7 A6 A5 A4 A3 A2 A1 A0 | D7 D6 D5 D4 D3 D2 D1 D0 |
  | `-(An)` | D0 D1 D2 D3 D4 D5 D6 D7 | A0 A1 A2 A3 A4 A5 A6 A7 |

  (The patterns with d = 0 and EA mode 000 are EXT.W/EXT.L, not MOVEM.)
- Allowed EA, registers to memory (d = 0): `(An) -(An) d16An idxAn absW
  absL` (control alterable, plus predecrement).
- Allowed EA, memory to registers (d = 1): `(An) (An)+ d16An idxAn absW
  absL d16PC idxPC` (control, plus postincrement).
- Flags: X `-` N `-` Z `-` V `-` C `-`.
- Privilege and exceptions: none specific.
- Notes:
  - The mask word comes before the EA extension words.
  - A mask of zero is not discussed by the manual `[UNDEF]` (U-I2-12).
  - A7 in the list is the active stack pointer.
  - What the registers and the `-(An)`/`(An)+` base register hold if a
    bus error interrupts the sequence part-way is not defined on these
    pages `[UNDEF]` (U-I2-13).

---

### MOVEP: move peripheral data

- Forms: `MOVEP Dx,(d16,Ay)` (register to memory); `MOVEP (d16,Ay),Dx`
  (memory to register).
- Sizes: word (2 bytes), long (4 bytes).
- Operation: the bytes of the register are transferred to or from
  **every second byte address**, starting at `EA = Ay + sign_extend(d16)`
  and stepping by 2. The most significant byte of the operand goes first
  (lowest address), the least significant last. Each transfer is a
  single-byte access; the bytes in between are not accessed.

  | size | address EA | EA+2 | EA+4 | EA+6 |
  | --- | --- | --- | --- | --- |
  | long | Dx[31:24] | Dx[23:16] | Dx[15:8] | Dx[7:0] |
  | word | Dx[15:8] | Dx[7:0] | not used | not used |

  EA may be even or odd. Ay is not modified.
- Encoding (the manual's opmode is bits 8-6 = 1ts):

      ENC: `0000 ddd1 ts00 1aaa`
      EXT1: `dddd dddd dddd dddd`  16-bit displacement, sign-extended

  | field | bits | meaning |
  | --- | --- | --- |
  | d | 11-9 | data register Dx |
  | t | 7 | 0 = memory to register, 1 = register to memory |
  | s | 6 | 0 = word, 1 = long |
  | a | 2-0 | address register Ay |

  That is: opmode 100 = word, memory to register; 101 = long, memory to
  register; 110 = word, register to memory; 111 = long, register to
  memory. (These are the patterns of the dynamic bit instructions
  BTST/BCHG/BCLR/BSET with EA mode 001.)
- Allowed EA: none (the addressing is fixed as displacement from Ay).
- Flags: X `-` N `-` Z `-` V `-` C `-`.
- Privilege and exceptions: none specific.
- Notes: for the word memory-to-register form the manual does not say
  what happens to bits 31-16 of Dx `[UNDEF]` (U-I2-14).

---

### MOVEQ: move quick

- Forms: `MOVEQ #<data>,Dn`.
- Sizes: long.
- Operation: `Dn := sign_extend(8-bit data)` (all 32 bits written).
- Encoding:

      ENC: `0111 ddd0 iiii iiii`   d = Dn, i = 8-bit data

  Bit 8 must be 0; line $7 with bit 8 = 1 is not MOVEQ.
- Allowed EA: none.
- Flags: X `-`; N `*` data bit 7; Z `*` data is zero; V `0`; C `0`.
- Privilege and exceptions: none specific.

---

### MULS: signed multiply

- Forms: `MULS.W <ea>,Dn` (16 x 16 giving 32); `MULS.L <ea>,Dl`
  (32 x 32 giving the low 32 bits); `MULS.L <ea>,Dh:Dl` (32 x 32 giving
  64).
- Sizes: word, long.
- Operation (signed):

      WORD FORM
          Dn[31:0] := sign_extend(source word) * sign_extend(Dn[15:0])
          (the old upper word of Dn is ignored; all 32 bits are written)

      LONG FORM (extension word fields: Dl, Dh, size bit z)
          product (64 bits) := source long * Dl
          if z == 0: Dl := product[31:0]; product[63:32] is discarded
          if z == 1: Dh := product[63:32]; Dl := product[31:0]

- Encoding, word form:

      ENC: `1100 ddd1 11mm mrrr`   d = Dn (multiplicand and result)

- Encoding, long form (shared with MULU.L; bit 6 of the opcode word = 0
  distinguishes multiply from divide):

      ENC: `0100 1100 00mm mrrr`
      EXT1: `0lll 1z00 0000 0hhh`

  | field | bits | meaning |
  | --- | --- | --- |
  | (fixed) | 15 | 0 |
  | l | 14-12 | Dl: 32-bit multiplicand; receives the low 32 bits of the product |
  | (sign) | 11 | 1 = signed (MULS); 0 = unsigned (MULU) |
  | z | 10 | 0 = 32-bit product into Dl; 1 = 64-bit product into Dh:Dl |
  | (fixed) | 9-3 | shown as 0 by the manual; behaviour when not 0 is not stated `[UNDEF]` (U-I2-1) |
  | h | 2-0 | Dh: receives the high 32 bits when z = 1; unused when z = 0 |

- Allowed EA (source): `Dn (An) (An)+ -(An) d16An idxAn absW absL d16PC
  idxPC imm` (data). `[ERRATUM?]` The MULS word-format page's text says
  "data alterable" while its own table allows `d16PC`, `idxPC` and
  `imm`; the table, the long-form page and the MULU pages all agree on
  data modes, which is taken as correct (U-I2-2).
- Flags:

  | form | X | N | Z | V | C |
  | --- | --- | --- | --- | --- | --- |
  | word (32-bit result) | `-` | `*` result negative (bit 31) | `*` result zero | `0` | `0` |
  | long, z = 0 | `-` | `*` result negative | `*` result zero | `*` set if product[63:32] is not the sign extension of product[31] (all 32 bits equal to bit 31); else cleared | `0` |
  | long, z = 1 (64-bit result) | `-` | `*` result negative (bit 63) | `*` 64-bit result zero | `0` | `0` |

  The manual says overflow can happen only in the 32 x 32 giving 32
  form. For that form it does not say whether N and Z, when V is set,
  describe the stored 32 bits or the full product `[UNDEF]` (U-I2-15).
- Privilege and exceptions: none specific.
- Notes:
  - z = 1 with Dh and Dl the same register: the manual declares the
    result undefined `[UNDEF]` (U-I2-16).
  - With z = 0 the h field is ignored.
  - The source may be the same register as Dl or Dh (operands are read
    before results are written).

---

### MULU: unsigned multiply

- Forms: `MULU.W <ea>,Dn` (16 x 16 giving 32); `MULU.L <ea>,Dl`
  (32 x 32 giving the low 32 bits); `MULU.L <ea>,Dh:Dl` (32 x 32 giving
  64).
- Sizes: word, long.
- Operation: as MULS with unsigned (zero-extended) operands. Word form:
  `Dn[31:0] := source word * Dn[15:0]`.
- Encoding, word form:

      ENC: `1100 ddd0 11mm mrrr`   d = Dn

- Encoding, long form:

      ENC: `0100 1100 00mm mrrr`
      EXT1: `0lll 0z00 0000 0hhh`   fields as in the MULS table; bit 11 = 0 selects unsigned

- Allowed EA (source): `Dn (An) (An)+ -(An) d16An idxAn absW absL d16PC
  idxPC imm` (data).
- Flags:

  | form | X | N | Z | V | C |
  | --- | --- | --- | --- | --- | --- |
  | word | `-` | `*` bit 31 of the result | `*` result zero | `0` | `0` |
  | long, z = 0 | `-` | `*` bit 31 of the result | `*` result zero | `*` set if product[63:32] is not zero; else cleared | `0` |
  | long, z = 1 | `-` | `*` bit 63 of the result | `*` 64-bit result zero | `0` | `0` |

  N/Z when V is set in the z = 0 form: as MULS `[UNDEF]` (U-I2-15).
- Privilege and exceptions: none specific.
- Notes: Dh = Dl with z = 1 is undefined `[UNDEF]` (U-I2-16); unused
  extension bits as MULS (U-I2-1).

---

### NBCD: negate decimal with extend

- Forms: `NBCD <ea>`.
- Sizes: byte.
- Operation: `dest := 0 - dest - X`, computed in packed BCD (two decimal
  digits in one byte). For an operand holding valid BCD digits, with
  decimal value v (0 to 99):

      if v + X == 0: result := 00, no borrow
      else:          result := 100 - v - X (as two BCD digits), borrow

  So the result is the ten's complement of the operand when X = 0 and
  the nine's complement when X = 1.
- Encoding:

      ENC: `0100 1000 00mm mrrr`

  (EA mode 001 in this pattern is LINK long, not NBCD.)
- Allowed EA: `Dn (An) (An)+ -(An) d16An idxAn absW absL` (data
  alterable).
- Flags: X `*` same as C; N `U` `[UNDEF]`; Z `*` cleared if the result
  is not zero, otherwise unchanged (never set); V `U` `[UNDEF]`; C `*`
  set if a decimal borrow occurred, otherwise cleared.
- Privilege and exceptions: none specific.
- Notes:
  - The result for an operand whose nibbles are not valid decimal digits
    ($A to $F) is not defined by the manual `[UNDEF]` (U-I2-17).
  - N and V are undefined (U-I2-18).
  - The sticky Z lets a multi-byte decimal negate report zero only if
    every byte was zero (the program sets Z beforehand).

---

### NEG: negate

- Forms: `NEG <ea>`.
- Sizes: byte, word, long.
- Operation: `dest := 0 - dest` (two's complement).
- Encoding:

      ENC: `0100 0100 ssmm mrrr`   s = size: 00 byte, 01 word, 10 long

  (Size 11 is MOVE to CCR.)
- Allowed EA: `Dn (An) (An)+ -(An) d16An idxAn absW absL` (data
  alterable).
- Flags: X `*` same as C; N `*` result negative; Z `*` result zero;
  V `*` set on signed overflow, which happens exactly when the operand
  is the most negative value of the size ($80, $8000, $80000000), the
  result then being the same value; C `*` cleared if the result is zero,
  set otherwise.
- Privilege and exceptions: none specific.

---

### NEGX: negate with extend

- Forms: `NEGX <ea>`.
- Sizes: byte, word, long.
- Operation: `dest := 0 - dest - X`.
- Encoding:

      ENC: `0100 0000 ssmm mrrr`   s = size: 00 byte, 01 word, 10 long

  (Size 11 is MOVE from SR.)
- Allowed EA: `Dn (An) (An)+ -(An) d16An idxAn absW absL` (data
  alterable).
- Flags, with D = most significant bit of the operand and R = most
  significant bit of the result:
  - X `*` same as C.
  - N `*` result negative (R).
  - Z `*` cleared if the result is not zero, otherwise unchanged (never
    set).
  - V `*` set on signed overflow of the subtraction, i.e. `D AND R`.
  - C `*` set if a borrow is generated, i.e. `D OR R` (equivalently:
    set unless operand = 0 and X = 0).

  (The V and C formulas are the standard two's-complement meaning of the
  manual's "overflow" and "borrow" for 0 - dest - X.)
- Privilege and exceptions: none specific.

---

### NOP: no operation

- Forms: `NOP`.
- Sizes: none.
- Operation: nothing, except that the PC advances past the opcode.
- Encoding:

      ENC: `0100 1110 0111 0001`   ($4E71)

- Allowed EA: none.
- Flags: X `-` N `-` Z `-` V `-` C `-`.
- Privilege and exceptions: not privileged.
- Notes: the manual gives NOP a synchronising role: it does not start
  executing until every pending bus cycle (for example a write still
  outstanding from the previous instruction) has finished. A core that
  overlaps the end of one instruction with the start of the next must
  honour this: after NOP, all earlier bus activity, and any bus error it
  could raise, has been seen.

---

### NOT: logical complement

- Forms: `NOT <ea>`.
- Sizes: byte, word, long.
- Operation: `dest := one's complement of dest` (every bit inverted).
- Encoding:

      ENC: `0100 0110 ssmm mrrr`   s = size: 00 byte, 01 word, 10 long

  (Size 11 is MOVE to SR.)
- Allowed EA: `Dn (An) (An)+ -(An) d16An idxAn absW absL` (data
  alterable).
- Flags: X `-`; N `*` result negative; Z `*` result zero; V `0`; C `0`.
- Privilege and exceptions: none specific.

---

### OR: inclusive OR

- Forms: `OR <ea>,Dn`; `OR Dn,<ea>`.
- Sizes: byte, word, long.
- Operation: `dest := source OR dest`.
- Encoding:

      ENC: `1000 ddd0 ssmm mrrr`   <ea> OR Dn -> Dn   (s = 00 byte, 01 word, 10 long)
      ENC: `1000 ddd1 ssmm mrrr`   Dn OR <ea> -> <ea> (s = 00 byte, 01 word, 10 long)

  d = Dn. In the manual's terms bits 8-6 are an opmode: 000/001/010 =
  byte/word/long to the register; 100/101/110 = byte/word/long to the
  EA. Opmode 011 is DIVU.W and 111 is DIVS.W.
- Allowed EA, form `OR <ea>,Dn` (EA is the source): `Dn (An) (An)+ -(An)
  d16An idxAn absW absL d16PC idxPC imm` (data).
- Allowed EA, form `OR Dn,<ea>` (EA is the destination): `(An) (An)+
  -(An) d16An idxAn absW absL` (memory alterable). With bit 8 = 1, EA
  modes 000 and 001 are other instructions: SBCD (s = 00), PACK
  (s = 01), UNPK (s = 10).
- Flags: X `-`; N `*` most significant bit of the result; Z `*` result
  zero; V `0`; C `0`.
- Privilege and exceptions: none specific.
- Notes: a data-register destination must use the first form. Address
  registers cannot be operands. Assemblers use ORI for an immediate
  source with a non-register destination.

---

### ORI: inclusive OR immediate

- Forms: `ORI #<data>,<ea>`.
- Sizes: byte, word, long. The immediate has the operation size.
- Operation: `dest := dest OR immediate`.
- Encoding:

      ENC: `0000 0000 ssmm mrrr`   s = size: 00 byte, 01 word, 10 long
      EXT1: `---- ---- iiii iiii`  byte: data in bits 7-0 of one extension word
      EXT1: `iiii iiii iiii iiii`  word
      EXT1/EXT2:                   long, high-order word first

  Size 11 is not ORI. `0000 0000 0011 1100` ($003C) is ORI to CCR and
  `0000 0000 0111 1100` ($007C) is ORI to SR (privileged part).
- Allowed EA (destination): `Dn (An) (An)+ -(An) d16An idxAn absW absL`
  (data alterable).
- Flags: X `-`; N `*` most significant bit of the result; Z `*` result
  zero; V `0`; C `0`.
- Privilege and exceptions: none specific.
- Notes: upper byte of a byte immediate: `[UNDEF]` (U-I2-8). Note that
  the all-zero word $0000 is `ORI.B #imm,D0`.

---

### ORI to CCR: inclusive OR immediate to the condition codes

- Forms: `ORI #<data>,CCR`.
- Sizes: byte.
- Operation: `CCR := CCR OR immediate[7:0]` (bits 4-0 only exist). The
  system byte of the SR is not touched.
- Encoding:

      ENC: `0000 0000 0011 1100`   ($003C)
      EXT1: `0000 0000 iiii iiii`  i = 8-bit immediate

- Allowed EA: none.
- Flags: X `*` set if immediate bit 4 is 1, else unchanged; N `*` same
  with bit 3; Z `*` bit 2; V `*` bit 1; C `*` bit 0.
- Privilege and exceptions: not privileged.
- Notes: bits 15-8 of the extension word are drawn as zeros; other
  values `[UNDEF]` (U-I2-8).

---

### PACK: pack two unpacked BCD digits into one byte

- Forms: `PACK -(Ax),-(Ay),#<adjustment>`; `PACK Dx,Dy,#<adjustment>`.
- Sizes: none (a 16-bit source value becomes an 8-bit result).
- Operation:

      REGISTER FORM
          t := (Dx[15:0] + adjustment) mod $10000
          Dy[7:0] := t[11:8] : t[3:0]
          (Dy[31:8] unchanged; Dx unchanged unless it is Dy)

      MEMORY FORM
          fetch one byte through -(Ax), then a second byte through -(Ax)
          w := the two bytes joined into a 16-bit word
          t := (w + adjustment) mod $10000
          write the byte t[11:8] : t[3:0] through -(Ay)

  In words: add the adjustment word to the 16-bit source, then keep the
  low nibble of each of the two bytes of the sum; the nibble from the
  high byte becomes the high nibble of the result.
- Encoding:

      ENC: `1000 yyy1 0100 0xxx`   register form: y = Dy (destination), x = Dx (source)
      ENC: `1000 yyy1 0100 1xxx`   memory form: y = Ay (destination), x = Ax (source), both predecrement
      EXT1: `aaaa aaaa aaaa aaaa`  16-bit adjustment

  Bit 3 is the manual's R/M field (0 = data registers, 1 = memory).
- Allowed EA: none (fixed forms).
- Flags: X `-` N `-` Z `-` V `-` C `-`.
- Privilege and exceptions: none specific.
- Notes:
  - The adjustment is $0000 when packing ASCII or EBCDIC digits.
  - Memory form: Ax ends 2 lower and Ay 1 lower. The manual's figure
    shows two source bytes forming the word but does not say which of
    the two addresses supplies the high byte `[UNDEF]` (U-I2-19).
  - The manual does not discuss Ax = Ay, or A7 as either register
    (whether the byte steps of A7 are forced to 2) `[UNDEF]` (U-I2-20).

---

### PEA: push effective address

- Forms: `PEA <ea>`.
- Sizes: long.
- Operation: `SP := SP - 4; long at (SP) := effective address` (the
  32-bit address itself).
- Encoding:

      ENC: `0100 1000 01mm mrrr`

  (EA mode 000 in this pattern is SWAP and mode 001 is BKPT.)
- Allowed EA: `(An) d16An idxAn absW absL d16PC idxPC` (control).
- Flags: X `-` N `-` Z `-` V `-` C `-`.
- Privilege and exceptions: none specific.
- Notes: for an EA based on A7 the manual does not say whether the
  address is formed before or after SP is decremented `[UNDEF]`
  (U-I2-9).

---

## Undefined or unclear points

1. **U-I2-1** Long multiply and divide extension word (PRM 4-94, 4-98,
   4-137, 4-140): bits 9-3 and bit 15 are drawn as zero; the manual does
   not say what the processor does if they are not zero. Suggestion:
   decide together with the opcode-map part; either ignore them or treat
   a non-zero bit 15 or bits 9-3 as an illegal instruction, and compare
   with the oracles in S2.
2. **U-I2-2** `[ERRATUM?]` DIVS (word and long pages, 4-93, 4-94) and
   MULS word (4-136): the text says the source must be "data alterable",
   but the tables on the same pages allow PC-relative and immediate
   sources, and DIVU/MULU text says "data". Reading A: data alterable (no
   `d16PC`, `idxPC`, `imm`). Reading B: data. B is taken: it matches the
   tables, the unsigned twins, and the long-form MULS text.
3. **U-I2-3** DIVS/DIVU on overflow (4-92, 4-96): N and Z are undefined
   (V = 1, C = 0, X unchanged, operands unchanged). Suggestion: pick the
   values the oracles produce, in S2.
4. **U-I2-4** DIVS/DIVU on divide by zero (4-92, 4-96): N, Z and V are
   undefined in the SR that is stacked by the trap; C is cleared.
   Suggestion: as U-I2-3.
5. **U-I2-5** Sign of the remainder in the long divide forms (4-92): the
   rule "same sign as the dividend" is written only in the word-form
   paragraph. Suggestion: apply it to all signed forms (truncating
   division).
6. **U-I2-6** Long divide with size bit = 1 (64-bit dividend) and
   Dr = Dq (4-95, 4-99): the manual only says that with Dr = Dq "only
   the quotient is returned"; it does not say what the 64-bit dividend
   is when both halves name one register. Suggestion: dividend = that
   register's value in both halves, quotient stored.
7. **U-I2-7** `[ERRATUM?]` DIVU word form overflow note (4-97) says
   "16-bit signed integer". Reading A: overflow when q > $7FFF. Reading
   B: overflow when q > $FFFF. B is taken: the instruction is unsigned
   and the long-form note (4-99) says "unsigned".
8. **U-I2-8** Byte immediates (EORI 4-103, ORI 4-154, EORI to CCR 4-104,
   ORI to CCR 4-155): only the low byte of the extension word is defined
   as data; the upper byte is drawn as zero for the CCR forms and not
   described for the general forms. Suggestion: ignore the upper byte.
9. **U-I2-9** JSR and PEA with an EA that uses A7 (4-109, 4-159): order
   of forming the address relative to the stack-pointer decrement is not
   stated. Suggestion: form the effective address first, from the A7
   value before the push.
10. **U-I2-10** `LINK A7` (4-111): not discussed. Suggestion: follow the
    stated operation order literally (push old SP - 4).
11. **U-I2-11** MOVE with the same address register in a post-increment
    or pre-decrement source and destination (4-116 to 4-118): evaluation
    order not stated on these pages. Suggestion: complete the source
    operand (including its register update) before forming the
    destination address; check against the addressing part and the
    oracles.
12. **U-I2-12** MOVEM with an all-zero mask (4-128 to 4-130): not
    discussed. Suggestion: no transfers; for `-(An)` and `(An)+` the
    address register is written back unchanged.
13. **U-I2-13** MOVEM interrupted by a bus error (4-128): the state of
    already-loaded registers and of the `-(An)`/`(An)+` base register is
    not defined here. See the exceptions part.
14. **U-I2-14** MOVEP word, memory to register (4-131 to 4-133): fate of
    Dx bits 31-16 not stated. Suggestion: unchanged, as for every other
    word operation on a data register.
15. **U-I2-15** MULS.L/MULU.L with a 32-bit result (4-135, 4-138): when
    V is set, the manual does not say whether N and Z reflect the stored
    low 32 bits or the 64-bit product. Suggestion: the stored 32 bits.
16. **U-I2-16** MULS.L/MULU.L 64-bit form with Dh = Dl (4-137, 4-140):
    the manual declares the result undefined. Suggestion: choose one
    write order (for example Dh written last) and document it.
17. **U-I2-17** NBCD with non-decimal nibbles (4-141): result not
    defined. Suggestion: define by the binary-subtract-then-correct
    algorithm chosen for ABCD/SBCD, verified against the oracles.
18. **U-I2-18** NBCD flags N and V (4-141): undefined.
19. **U-I2-19** PACK memory form (4-156, 4-157): which source byte is the
    high byte of the 16-bit word is shown only by the figure's top-to-
    bottom order. Suggestion `[GK]`: the first byte fetched (at the
    higher address, old Ax - 1) is the low byte and the second (old
    Ax - 2) the high byte, so the word is the big-endian word at old
    Ax - 2.
20. **U-I2-20** PACK memory form with Ax = Ay or with A7 (4-156): not
    discussed. Suggestion: perform the two source predecrements, then
    the destination predecrement, on the same register in sequence; for
    A7 follow whatever rule the addressing part gives for byte
    predecrement of the stack pointer.
