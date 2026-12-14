# Instructions, part 3: ROL to UNPK, and the privileged instructions

File tag: `I3`. This file follows the shared conventions of the spec
(opcode notation `ENC:`, EA tokens, flag symbols). Sources: PRM section 4
(printed pages 4-160 to 4-198), PRM section 6 (selected pages), PRM
table 3-18/3-19 (printed 3-19), and UM 6.1.4 to 6.1.6 (printed 6-6 to
6-8) for the exception facts quoted here. Exception stack frames, vector
numbers and exception processing as a whole are specified in
`exceptions.md`; the programmer's model (SR layout, stack pointers,
control registers) is in `model.md`; the EA modes and extension words are
in `addressing.md`.

Common terms used below:

- "SP" is the active A7: USP when S=0, ISP when S=1 and M=0, MSP when
  S=1 and M=1.
- "Push long x": SP := SP - 4; write long x at (SP). "Pull long":
  read long at (SP); SP := SP + 4. Words likewise with 2.
- "msb" is the top bit of the operand at the operation size (bit 7, 15
  or 31).
- "Privileged": if S=0 when the instruction is about to execute, the
  instruction is not executed at all (no operand is read, no register
  changes) and a privilege violation exception is taken: vector 8, and
  the stacked PC is the address of the first word of the privileged
  instruction (UM 6.1.6).
- Any instruction that reads or writes memory can also take a bus error;
  any instruction whose next instruction address is odd takes an address
  error. These are not repeated in every entry (see `exceptions.md`).

## Condition tests (used by Scc and TRAPcc)

The 4-bit condition field `cccc` selects one of sixteen tests on the
flags (PRM table 3-19). `!` is NOT, `&` AND, `|` OR, `^` XOR.

| cccc | name | true when |
| --- | --- | --- |
| 0000 | T | always |
| 0001 | F | never |
| 0010 | HI | !C & !Z |
| 0011 | LS | C \| Z |
| 0100 | CC (alias HS [GK]; the PRM prints the alias as "HI", an evident misprint [ERRATUM?]) | !C |
| 0101 | CS (alias LO) | C |
| 0110 | NE | !Z |
| 0111 | EQ | Z |
| 1000 | VC | !V |
| 1001 | VS | V |
| 1010 | PL | !N |
| 1011 | MI | N |
| 1100 | GE | !(N ^ V) |
| 1101 | LT | N ^ V |
| 1110 | GT | !Z & !(N ^ V) |
| 1111 | LE | Z \| (N ^ V) |

All sixteen codes, including T and F, are valid for Scc and TRAPcc.

---

# Group A: integer instructions

### ROL, ROR: rotate left or right, without the X flag

- Forms:
  - `ROL Dx,Dy` / `ROR Dx,Dy` (count in a data register)
  - `ROL #n,Dy` / `ROR #n,Dy` (count 1 to 8 in the opcode)
  - `ROL <ea>` / `ROR <ea>` (memory, word, count is 1)
- Sizes: byte, word, long for the register forms; word only for the
  memory form.
- Operation: the operand (the low 8, 16 or 32 bits of Dy, or the memory
  word) is rotated by `count` positions within its own width. Left: each
  step moves every bit one place up and the old msb into bit 0. Right:
  each step moves every bit one place down and the old bit 0 into the
  msb. X does not take part. For a register destination only the low
  8/16/32 bits of Dy are replaced; the upper bits of Dy are unchanged.
  - Register count: count = Dx (the whole register value) modulo 64,
    so 0 to 63. Counts larger than the operand width keep rotating
    (the result equals a rotate by count modulo width, but the C rule
    below still uses the true last step).
  - Immediate count: field 1..7 means 1..7, field 0 means 8.
  - Memory form: count is 1.
- Encoding, register forms:

      ENC: `1110 cccd ssi1 1rrr`

  | field | meaning |
  | --- | --- |
  | `ccc` | if `i`=0: immediate count (000 = 8, 001..111 = 1..7); if `i`=1: number of data register Dx holding the count |
  | `d` | direction: 0 = right (ROR), 1 = left (ROL) |
  | `ss` | size: 00 byte, 01 word, 10 long (11 is not this form: it selects the memory forms below) |
  | `i` | 0 = immediate count, 1 = count in register |
  | `rrr` | data register Dy to rotate |

- Encoding, memory form:

      ENC: `1110 011d 11mm mrrr`     d: 0 = ROR, 1 = ROL

- Allowed EA (memory form): `(An)` `(An)+` `-(An)` `d16An` `idxAn`
  `absW` `absL` (memory alterable).
- Flags:

  | X | N | Z | V | C |
  | --- | --- | --- | --- | --- |
  | - | * | * | 0 | * |

  - N: msb of the result. Z: result (at operation size) is zero.
  - C: the last bit rotated out of the operand: for ROL that is the
    final value of bit 0 of the result; for ROR it is the final value of
    the msb of the result. When the count is zero (only possible with a
    register count), C is cleared, the operand is unchanged, and N and Z
    are still set from the (unchanged) operand.
- Privilege and exceptions: none of its own.
- Notes: `Dx` and `Dy` may be the same register; the count is taken
  before the rotate. The Dx register is never modified (unless it is
  also Dy).

### ROXL, ROXR: rotate left or right through the X flag

- Forms: `ROXL Dx,Dy` / `ROXR Dx,Dy`; `ROXL #n,Dy` / `ROXR #n,Dy`;
  `ROXL <ea>` / `ROXR <ea>`.
- Sizes: byte, word, long for register forms; word only for memory.
- Operation: X and the operand form one ring of width+1 bits (9, 17 or
  33). Left, each step: new X := old msb; operand shifts up one place;
  new bit 0 := old X. Right, each step: new X := old bit 0; operand
  shifts down one place; new msb := old X. Count sources are exactly as
  for ROL/ROR: register value modulo 64; immediate 1..8 (field 0 = 8);
  memory count 1. Because the ring has width+1 bits, a count of
  width+1 restores the operand and X (the count is not reduced modulo
  the width; a designer may reduce it modulo width+1 after the modulo
  64).
- Encoding, register forms:

      ENC: `1110 cccd ssi1 0rrr`

  Fields `ccc`, `d`, `ss`, `i`, `rrr` exactly as for ROL/ROR
  (`d`: 0 = ROXR, 1 = ROXL; `ss`: 00 byte, 01 word, 10 long).

- Encoding, memory form:

      ENC: `1110 010d 11mm mrrr`     d: 0 = ROXR, 1 = ROXL

- Allowed EA (memory form): `(An)` `(An)+` `-(An)` `d16An` `idxAn`
  `absW` `absL` (memory alterable).
- Flags:

  | X | N | Z | V | C |
  | --- | --- | --- | --- | --- |
  | * | * | * | 0 | * |

  - X: the last bit rotated out of the operand; unchanged when the
    count is zero.
  - C: the same value as the new X; when the count is zero, C is set to
    the (unchanged) value of X.
  - N: msb of the result. Z: result is zero. With a zero count these
    are set from the unchanged operand.
- Privilege and exceptions: none of its own.
- Notes: zero count is only possible in the register-count form.

### RTD: return and deallocate

- Forms: `RTD #<displacement>`
- Sizes: unsized; the displacement is 16 bits, sign-extended to 32.
- Operation: PC := long at (SP); SP := SP + 4 + sign-extended
  displacement. The stack pointer after the instruction is the value
  before it plus 4 plus the displacement.
- Encoding:

      ENC:  `0100 1110 0111 0100`    ($4E74)
      EXT1: `dddd dddd dddd dddd`    d = 16-bit two's-complement displacement

- Flags: X N Z V C all `-`.
- Privilege and exceptions: not privileged. Address error if the pulled
  PC is odd (see `exceptions.md`).
- Notes: the displacement may be negative. [UNDEF] The manual does not
  say what state SP has if the return address is odd (address error) or
  if the stack read takes a bus error; see U-I3-1.

### RTM: return from module (not implemented by this project)

- Forms: `RTM Rn`
- Sizes: unsized.
- Operation (as the manual describes it, for the record only): reloads
  a module state previously saved by CALLM from the top of the stack,
  then adds the saved argument count to the caller's stack pointer; the
  named register receives the saved module data area pointer (if it is
  A7, the stack-pointer result wins and the saved pointer is lost); the
  condition codes are loaded from the saved word.
- Encoding:

      ENC: `0000 0110 1100 arrr`     a: 0 = Dn, 1 = An; rrr = register number

- Flags (real MC68020): all five loaded from the stacked word.
- Project note: CALLM/RTM are out of scope by the owner's requirements;
  this core must take a trap for these opcodes. The PRM lists RTM as a
  valid MC68020 instruction and does not describe any trap for it, so
  which trap to take is a project decision recorded in `SPEC.md` and
  the opcode map (U-I3-2). The pattern is `$06C0` to `$06CF`.

### RTR: return and restore condition codes

- Forms: `RTR`
- Sizes: unsized.
- Operation: pull a word from the stack; its low 5 bits (bits 4..0)
  become X N Z V C; SP := SP + 2; then PC := long at (SP);
  SP := SP + 4. The upper byte of SR (T1, T0, S, M, interrupt mask) is
  not changed, whatever the pulled word contains.
- Encoding:

      ENC: `0100 1110 0111 0111`    ($4E77)

- Flags: X N Z V C `*`: each takes the matching bit (4, 3, 2, 1, 0) of
  the word pulled from the stack.
- Privilege and exceptions: not privileged. Address error if the pulled
  PC is odd.
- Notes: bits 15..5 of the pulled word are ignored.

### RTS: return from subroutine

- Forms: `RTS`
- Sizes: unsized.
- Operation: PC := long at (SP); SP := SP + 4.
- Encoding:

      ENC: `0100 1110 0111 0101`    ($4E75)

- Flags: X N Z V C all `-`.
- Privilege and exceptions: not privileged. Address error if the pulled
  PC is odd.

### SBCD: subtract decimal with extend

- Forms: `SBCD Dx,Dy`; `SBCD -(Ax),-(Ay)`
- Sizes: byte only.
- Operation: destination := destination - source - X, as packed BCD
  (two decimal digits per byte, high digit in bits 7..4).
  - Register form: source is the low byte of Dx, destination the low
    byte of Dy; bits 31..8 of Dy are unchanged.
  - Memory form: Ax := Ax - 1 (minus 2 if Ax is A7, see Notes), read
    source byte at (Ax); Ay := Ay - 1 (same A7 rule), read destination
    byte at (Ay); write the result byte at (Ay).
- Encoding:

      ENC: `1000 yyy1 0000 mxxx`

  | field | meaning |
  | --- | --- |
  | `yyy` | destination register number (Dy or Ay) |
  | `m` | 0 = data register form, 1 = predecrement memory form |
  | `xxx` | source register number (Dx or Ax) |

- Flags:

  | X | N | Z | V | C |
  | --- | --- | --- | --- | --- |
  | * | U | * | U | * |

  - C: set if a decimal borrow out of the top digit occurs (the BCD
    destination is smaller than source + X), otherwise cleared.
  - X: same as C.
  - Z: cleared if the result byte is non-zero; unchanged if it is zero
    (so a multi-byte subtract leaves Z set only if every byte was
    zero and Z was set beforehand).
  - N and V: undefined [UNDEF] (U-I3-3).
- Privilege and exceptions: none of its own.
- Notes:
  - [UNDEF] The manual defines the result only for valid BCD digits
    (each nibble 0..9). The result and flags for a nibble of $A..$F are
    not stated (U-I3-4).
  - Byte predecrement on A7 changes it by 2 to keep the stack pointer
    even (rule from `addressing.md`).
  - The order of the two predecrements and reads given above is source
    first, then destination. The manual's SBCD page does not state the
    order; it matters when Ax = Ay (the same register is decremented
    twice and the two operands are the two successive bytes) [UNDEF]
    (U-I3-5).

### Scc: set byte according to condition

- Forms: `Scc <ea>` (cc is one of the sixteen condition names)
- Sizes: byte only.
- Operation: if the condition `cccc` (table at the top of this file) is
  true, the destination byte := $FF; otherwise the destination byte :=
  $00. For a data register only bits 7..0 change.
- Encoding:

      ENC: `0101 cccc 11mm mrrr`     c = condition code

- Allowed EA: `Dn` `(An)` `(An)+` `-(An)` `d16An` `idxAn` `absW` `absL`
  (data alterable). Mode 001 (`An`) with this pattern is DBcc, and mode
  111 with register 010, 011, 100 is TRAPcc (below); these are not Scc.
- Flags: X N Z V C all `-`.
- Privilege and exceptions: none of its own.
- Notes: the manual says the MC68000 and MC68008 read a memory
  destination before writing it. That statement names only those two
  processors, so the MC68020 is taken to write without a preceding
  read. A bus-visible read is therefore not required here. [UNDEF]
  The manual does not say this outright for the MC68020 (U-I3-6).

### SUB: subtract binary

- Forms: `SUB <ea>,Dn`; `SUB Dn,<ea>`
- Sizes: byte, word, long.
- Operation: destination := destination - source, at the operation
  size. For `SUB <ea>,Dn` only the low 8/16/32 bits of Dn are replaced.
- Encoding:

      ENC: `1001 ddd0 ssmm mrrr`     <ea> - into Dn:  Dn := Dn - <ea>
      ENC: `1001 ddd1 ssmm mrrr`     Dn into <ea>:    <ea> := <ea> - Dn

  | field | meaning |
  | --- | --- |
  | `ddd` | data register Dn |
  | `ss` | size: 00 byte, 01 word, 10 long (11 is SUBA, below) |
  | bit 8 | 0 = Dn is the destination, 1 = <ea> is the destination |

- Allowed EA:
  - Source form (`SUB <ea>,Dn`): `Dn` `An` `(An)` `(An)+` `-(An)`
    `d16An` `idxAn` `absW` `absL` `d16PC` `idxPC` `imm` (all modes),
    except that `An` is not allowed for byte size.
  - Destination form (`SUB Dn,<ea>`): `(An)` `(An)+` `-(An)` `d16An`
    `idxAn` `absW` `absL` (memory alterable). With bit 8 = 1, mode 000
    and 001 are not SUB: they are SUBX (below).
- Flags (D = destination before, S = source, R = result, all at the
  operation size; subscript m = msb):

  | X | N | Z | V | C |
  | --- | --- | --- | --- | --- |
  | * | * | * | * | * |

  - N = Rm. Z = (R is zero).
  - V = signed overflow = (!Sm & Dm & !Rm) | (Sm & !Dm & Rm).
  - C = borrow = (Sm & !Dm) | (Rm & !Dm) | (Sm & Rm), i.e. unsigned
    S > unsigned D.
  - X = C.

  (V and C formulas are the manual's condition-code table 3-18 rules
  for subtraction, restated.)
- Privilege and exceptions: none of its own.
- Notes: a subtract whose destination is a data register must use the
  first encoding. `SUB.B An,Dn` (byte with mode 001) is not a valid
  encoding [UNDEF: the manual only says "not allowed"; the opcode map
  decides the trap, expected illegal instruction] (U-I3-7).

### SUBA: subtract from address register

- Forms: `SUBA <ea>,An`
- Sizes: word, long.
- Operation: An := An - source, always on all 32 bits. A word source is
  sign-extended to 32 bits first.
- Encoding:

      ENC: `1001 aaas 11mm mrrr`     a = destination An; s: 0 = word, 1 = long

- Allowed EA (source): `Dn` `An` `(An)` `(An)+` `-(An)` `d16An` `idxAn`
  `absW` `absL` `d16PC` `idxPC` `imm` (all modes).
- Flags: X N Z V C all `-`.
- Privilege and exceptions: none of its own.
- Notes: the destination may be A7 (the active stack pointer).

### SUBI: subtract immediate

- Forms: `SUBI #<data>,<ea>`
- Sizes: byte, word, long.
- Operation: destination := destination - immediate.
- Encoding:

      ENC: `0000 0100 ssmm mrrr`     s: 00 byte, 01 word, 10 long

  The immediate follows the opcode word, before any EA extension
  words: byte size, one word whose low 8 bits are the data (upper 8
  bits ignored); word size, one word; long size, two words, high word
  first.
- Allowed EA (destination): `Dn` `(An)` `(An)+` `-(An)` `d16An` `idxAn`
  `absW` `absL` (data alterable).
- Flags: exactly as SUB (X N Z V C all `*`, same rules, S = immediate).
- Privilege and exceptions: none of its own.
- Notes: `ss` = 11 is not SUBI. On the MC68020 the patterns
  `0000 0100 11mm mrrr` belong to CHK2/CMP2 (long), described in
  another part.

### SUBQ: subtract quick

- Forms: `SUBQ #<data>,<ea>` with data 1..8.
- Sizes: byte, word, long (word and long only when the destination is
  an address register).
- Operation: destination := destination - data.
  - Destination `An`: the whole 32-bit register is used whether the
    size field says word or long; flags are not changed.
- Encoding:

      ENC: `0101 ddd1 ssmm mrrr`

  | field | meaning |
  | --- | --- |
  | `ddd` | data: 000 = 8, 001..111 = 1..7 |
  | `ss` | size: 00 byte, 01 word, 10 long (11 selects Scc/DBcc/TRAPcc) |

- Allowed EA: `Dn` `An` `(An)` `(An)+` `-(An)` `d16An` `idxAn` `absW`
  `absL` (alterable); `An` not for byte size.
- Flags: as SUB (all five `*`, S = the data value 1..8), except that
  with an `An` destination all five are `-`.
- Privilege and exceptions: none of its own.
- Notes: byte size with mode 001 (`0101 ddd1 0000 1rrr`) is not valid
  [UNDEF as for SUB.B with An: expected illegal instruction] (U-I3-7).

### SUBX: subtract with extend

- Forms: `SUBX Dx,Dy`; `SUBX -(Ax),-(Ay)`
- Sizes: byte, word, long.
- Operation: destination := destination - source - X.
  - Register form: source Dx, destination Dy, low 8/16/32 bits.
  - Memory form: Ax := Ax - size, read source at (Ax); Ay := Ay - size,
    read destination at (Ay); write the result at (Ay). (Byte size with
    A7 steps by 2.)
- Encoding:

      ENC: `1001 yyy1 ss00 mxxx`

  | field | meaning |
  | --- | --- |
  | `yyy` | destination register (Dy or Ay) |
  | `ss` | size: 00 byte, 01 word, 10 long |
  | `m` | 0 = data registers, 1 = predecrement memory |
  | `xxx` | source register (Dx or Ax) |

- Flags:

  | X | N | Z | V | C |
  | --- | --- | --- | --- | --- |
  | * | * | * | * | * |

  - N, V, C: as SUB, with R = D - S - X.
  - X = C.
  - Z: cleared if the result is non-zero; unchanged if it is zero.
- Privilege and exceptions: none of its own.
- Notes: the order of the two predecrements when Ax = Ay is not stated
  on the SUBX page [UNDEF] (U-I3-5).

### SWAP: exchange the halves of a data register

- Forms: `SWAP Dn`
- Sizes: word halves of a long register.
- Operation: Dn := (Dn[15:0] << 16) | Dn[31:16].
- Encoding:

      ENC: `0100 1000 0100 0rrr`

- Flags: X `-`; N = bit 31 of the 32-bit result; Z = (32-bit result is
  zero); V 0; C 0.
- Privilege and exceptions: none.

### TAS: test and set a byte

- Forms: `TAS <ea>`
- Sizes: byte only.
- Operation: read the byte; set N and Z from the value read; write
  back the value read with bit 7 forced to 1. For a memory operand the
  read and the write form one indivisible read-modify-write sequence on
  the bus: the core's memory interface must mark the read and the
  write as one locked pair (see `docs/INTERFACE.md` requirement "RMW
  indication"). For `Dn`, bit 7 of the register is set and bits 31..8
  are unchanged.
- Encoding:

      ENC: `0100 1010 11mm mrrr`

- Allowed EA: `Dn` `(An)` `(An)+` `-(An)` `d16An` `idxAn` `absW` `absL`
  (data alterable).
- Flags: X `-`; N = bit 7 of the value read (before the set);
  Z = (value read is zero); V 0; C 0.
- Privilege and exceptions: none of its own.
- Notes: mode 111 with register 100 under this pattern is `$4AFC`,
  the ILLEGAL instruction; the other mode-111 codes 010, 011 (and 101
  to 111) are not TAS. [UNDEF] The manual does not say whether the
  write happens if the read is terminated by a bus error (expected:
  no write, bus error exception) (U-I3-8).

### TRAP: trap always

- Forms: `TRAP #<vector>` with vector 0..15.
- Sizes: unsized.
- Operation: starts exception processing with vector number
  32 + vector (so vectors 32..47, table offsets $080..$0BC). The
  sequence is the standard one in `exceptions.md`: copy SR; set S,
  clear T1 and T0; on the supervisor stack push the format/vector-
  offset word, the PC and the copied SR; load PC from the vector. The
  stacked PC is the address of the instruction after the TRAP (opcode
  address + 2). The frame is the normal four-word frame (format $0)
  (see `exceptions.md`; UM 6.1.4 says only TRAP, among the instruction
  traps, does not also save a pointer to the trapping instruction).
- Encoding:

      ENC: `0100 1110 0100 vvvv`     v = vector 0..15

- Flags: X N Z V C all `-` (the stacked SR holds the flags as they were).
- Privilege and exceptions: not privileged; always raises the trap.
- Notes: if the TRAP instruction itself was being traced, the trace
  exception is taken after the trap handler returns with RTE, and the
  handler is not traced (UM 6.1.4); see `exceptions.md`.

### TRAPcc: trap on condition

- Forms: `TRAPcc`; `TRAPcc.W #<data>`; `TRAPcc.L #<data>`
- Sizes: unsized (the immediate is 0, 1 or 2 words that the processor
  only skips).
- Operation: if condition `cccc` is true, take the TRAPcc exception,
  vector 7. If false, do nothing and continue with the next
  instruction, which begins after the operand words. The processor
  never uses the value of the operand word(s); they are there for the
  handler to read. The stacked PC is the address of the next
  instruction (after any operand words). The frame also holds the
  address of the TRAPcc instruction itself (six-word frame, format $2;
  see `exceptions.md`).
- Encoding:

      ENC:  `0101 cccc 1111 1ooo`
      EXT1: `iiii iiii iiii iiii`    present when ooo = 010 or 011
      EXT2: `iiii iiii iiii iiii`    present when ooo = 011

  | field | meaning |
  | --- | --- |
  | `cccc` | condition (table at the top; all 16 valid) |
  | `ooo` | 010 = one operand word follows; 011 = two operand words (a long) follow; 100 = no operand |

  Other `ooo` values are not TRAPcc: 000 and 001 are Scc with `absW`
  and `absL`; 101, 110, 111 are not valid instructions.
- Flags: X N Z V C all `-`.
- Privilege and exceptions: not privileged. TRAPcc exception (vector
  7) when the condition is true.
- Notes: `TRAPT` (cccc = 0000) always traps; `TRAPF` (0001) never
  traps and acts as a 2-, 4- or 6-byte no-operation.

### TRAPV: trap on overflow

- Forms: `TRAPV`
- Sizes: unsized.
- Operation: if V = 1, take the TRAPV exception, vector 7; otherwise
  continue with the next instruction. Stacked PC: address of the next
  instruction; the frame also holds the address of the TRAPV
  instruction (format $2, as TRAPcc; see `exceptions.md`).
- Encoding:

      ENC: `0100 1110 0111 0110`    ($4E76)

- Flags: X N Z V C all `-`.
- Privilege and exceptions: not privileged. Vector 7 when V = 1.

### TST: test an operand

- Forms: `TST <ea>`
- Sizes: byte, word, long.
- Operation: read the operand and set the flags from it, as if
  comparing it with zero. Nothing is written.
- Encoding:

      ENC: `0100 1010 ssmm mrrr`     s: 00 byte, 01 word, 10 long

  (`ss` = 11 is TAS or ILLEGAL.)
- Allowed EA on the MC68020: `Dn` `An` `(An)` `(An)+` `-(An)` `d16An`
  `idxAn` `absW` `absL` `d16PC` `idxPC` `imm` (all twelve), with one
  restriction: `An` only for word and long size. (The manual marks
  `An`, the PC-relative modes and `imm` as additions over the
  MC68000; on the MC68020 all are valid.)
- Flags: X `-`; N = msb of the operand; Z = (operand is zero); V 0;
  C 0.
- Privilege and exceptions: none of its own.
- Notes: `TST.W An` tests the low 16 bits of An; `TST.L An` all 32.
  `TST.B An` (`0100 1010 0000 1rrr`) is not valid [UNDEF: expected
  illegal instruction] (U-I3-7). An immediate operand is one word for
  byte (low 8 bits used) and word size, two words for long.

### UNLK: unlink

- Forms: `UNLK An`
- Sizes: unsized.
- Operation: SP := An; then An := long at (SP); SP := SP + 4.
- Encoding:

      ENC: `0100 1110 0101 1rrr`

- Flags: X N Z V C all `-`.
- Privilege and exceptions: none of its own.
- Notes: [UNDEF] `UNLK A7`: following the stated order literally,
  SP := A7 (no change), then A7 := long at (SP), then SP := SP + 4;
  whether the final A7 is the loaded value or the loaded value plus 4
  is not stated (U-I3-9).

### UNPK: unpack BCD

- Forms: `UNPK Dx,Dy,#<adjustment>`; `UNPK -(Ax),-(Ay),#<adjustment>`
- Sizes: unsized (byte source, word result).
- Operation: let s = the source byte, s = hhhh llll (two BCD digits).
  Form the 16-bit value t = `0000 hhhh 0000 llll`
  (t = ((s << 4) & $0F00) | (s & $000F)). r = (t + adjustment)
  modulo $10000, a plain 16-bit binary addition (carries propagate
  across all 16 bits).
  - Register form: s = Dx[7:0] (bits 15..8 of Dx are ignored);
    Dy[15:0] := r; Dy[31:16] unchanged.
  - Memory form: Ax := Ax - 1; s = byte at (Ax). Then two bytes are
    written through Ay by predecrement: the result occupies the two
    bytes at the final Ay and Ay + 1, with r[15:8] (the high-digit
    byte) at the lower address and r[7:0] at the higher address;
    Ay ends 2 lower than it began.
- Encoding:

      ENC:  `1000 yyy1 1000 mxxx`
      EXT1: `aaaa aaaa aaaa aaaa`    a = 16-bit adjustment

  | field | meaning |
  | --- | --- |
  | `yyy` | destination register (Dy or Ay) |
  | `m` | 0 = data registers, 1 = predecrement memory |
  | `xxx` | source register (Dx or Ax) |

- Flags: X N Z V C all `-`.
- Privilege and exceptions: none of its own.
- Notes:
  - No digit validation is done; any source byte is accepted. Typical
    adjustments are $3030 (ASCII) and $F0F0 (EBCDIC).
  - [UNDEF] The manual does not state whether the two destination
    bytes are written as one word access at Ay - 2 or as two byte
    predecrement writes, nor the order, nor the A7 special case for
    the byte-sized source predecrement (U-I3-10). The memory image
    above (high byte at lower address) follows the manual's picture.
  - [ERRATUM?] The manual's syntax line spells the memory form
    "UNPACK"; the mnemonic is UNPK.

---

# Group B: privileged instructions of the MC68020

The MC68020's privileged instructions (UM 6.1.6): ANDI to SR, EORI to
SR, ORI to SR, MOVE from SR, MOVE to SR, MOVE USP, MOVEC, MOVES, RESET,
RTE, STOP, and the coprocessor instructions cpSAVE and cpRESTORE.

Effects of writing SR (applies to ANDI/EORI/ORI to SR, MOVE to SR,
STOP, RTE). SR layout (see `model.md`): bit 15 T1, bit 14 T0, bit 13 S,
bit 12 M, bits 10..8 interrupt mask I2..I0, bits 4..0 X N Z V C; bits
11, 7, 6, 5 are not implemented, read as zero, and writes to them are
ignored.

- All implemented bits are written, so one instruction can change the
  trace bits, S, M, the interrupt mask and the flags together.
- A7 after the instruction is the stack pointer selected by the new S
  and M: S=0 selects USP; S=1, M=0 selects ISP; S=1, M=1 selects MSP.
  The value of the previously active stack pointer is kept in its own
  register. Clearing S makes the following instructions run in user
  mode, including the fetch function code (see `exceptions.md` and
  `docs/INTERFACE.md`).
- Lowering the interrupt mask can make a pending interrupt acceptable
  at the next instruction boundary.
- [UNDEF] Whether a trace exception is taken after an instruction that
  itself changes T1/T0 depends on the value of the trace bits "at the
  beginning of execution of the instruction" per the UM trace section
  (see `exceptions.md`); the PRM pages for these instructions say
  nothing more (U-I3-11).

### ANDI to SR

- Forms: `ANDI #<data>,SR`
- Sizes: word.
- Operation: if S = 0: privilege violation. Otherwise SR := SR AND
  data (all implemented bits).
- Encoding:

      ENC:  `0000 0010 0111 1100`    ($027C)
      EXT1: `iiii iiii iiii iiii`    16-bit immediate

- Flags: X, N, Z, V, C `*`: each is ANDed with bit 4, 3, 2, 1, 0 of
  the immediate (cleared where the immediate bit is 0, else unchanged).
- Privilege and exceptions: privileged; privilege violation (vector 8)
  when S = 0.
- Notes: can clear S, M, T1, T0 and lower the interrupt mask; see the
  SR-write effects above.

### EORI to SR

- Forms: `EORI #<data>,SR`
- Sizes: word.
- Operation: if S = 0: privilege violation. Otherwise SR := SR XOR
  data (all implemented bits).
- Encoding:

      ENC:  `0000 1010 0111 1100`    ($0A7C)
      EXT1: `iiii iiii iiii iiii`

- Flags: X, N, Z, V, C `*`: each is inverted where bit 4, 3, 2, 1, 0
  of the immediate is 1, else unchanged.
- Privilege and exceptions: privileged; vector 8 when S = 0.

### ORI to SR

- Forms: `ORI #<data>,SR`
- Sizes: word.
- Operation: if S = 0: privilege violation. Otherwise SR := SR OR data
  (all implemented bits).
- Encoding:

      ENC:  `0000 0000 0111 1100`    ($007C)
      EXT1: `iiii iiii iiii iiii`

- Flags: X, N, Z, V, C `*`: each is set where bit 4, 3, 2, 1, 0 of the
  immediate is 1, else unchanged.
- Privilege and exceptions: privileged; vector 8 when S = 0.

### MOVE from SR

- Forms: `MOVE SR,<ea>`
- Sizes: word.
- Operation: if S = 0: privilege violation. Otherwise destination word
  := SR, with unimplemented bits read as 0. For `Dn` only bits 15..0
  change.
- Encoding:

      ENC: `0100 0000 11mm mrrr`

- Allowed EA: `Dn` `(An)` `(An)+` `-(An)` `d16An` `idxAn` `absW` `absL`
  (data alterable).
- Flags: X N Z V C all `-`.
- Privilege and exceptions: privileged on the MC68020 (unlike the
  MC68000); vector 8 when S = 0. User code reads the flags with MOVE
  from CCR.
- Notes: [UNDEF] the manual does not say whether a memory destination
  is read before being written on the MC68020 (expected: write only)
  (U-I3-6).

### MOVE to SR

- Forms: `MOVE <ea>,SR`
- Sizes: word.
- Operation: if S = 0: privilege violation. Otherwise SR := source
  word (all implemented bits).
- Encoding:

      ENC: `0100 0110 11mm mrrr`

- Allowed EA (source): `Dn` `(An)` `(An)+` `-(An)` `d16An` `idxAn`
  `absW` `absL` `d16PC` `idxPC` `imm` (data: everything except `An`).
- Flags: X N Z V C `*`: bits 4..0 of the source word.
- Privilege and exceptions: privileged; vector 8 when S = 0.
- Notes: the source operand is fetched, and any `(An)+` / `-(An)`
  update of the source register is done, with the stack pointer that
  was active before the write; if the source uses A7 and the write
  changes S or M, the update belongs to the old stack pointer.
  [UNDEF] the manual does not spell this out (U-I3-12).

### MOVE USP

- Forms: `MOVE An,USP`; `MOVE USP,An`
- Sizes: long.
- Operation: if S = 0: privilege violation. Otherwise USP := An, or
  An := USP.
- Encoding:

      ENC: `0100 1110 0110 drrr`     d: 0 = An to USP, 1 = USP to An

- Flags: X N Z V C all `-`.
- Privilege and exceptions: privileged; vector 8 when S = 0.
- Notes: since the instruction only runs with S = 1, A7 here is ISP or
  MSP, never USP; `MOVE A7,USP` copies the active supervisor stack
  pointer to USP and `MOVE USP,A7` loads it from USP.

### MOVEC: move to or from a control register

- Forms: `MOVEC Rc,Rn`; `MOVEC Rn,Rc`
- Sizes: long (always a 32-bit transfer).
- Operation: if S = 0: privilege violation. Otherwise Rn := Rc
  (zero-filled in bits the control register does not implement), or
  Rc := Rn (bits the control register does not implement are
  discarded).
- Encoding:

      ENC:  `0100 1110 0111 101d`    ($4E7A / $4E7B)
      EXT1: `annn cccc cccc cccc`

  | field | meaning |
  | --- | --- |
  | `d` | 0 = control register to general register; 1 = general register to control register |
  | `a` | 0 = Rn is a data register, 1 = Rn is an address register |
  | `nnn` | register number of Rn |
  | `cccc cccc cccc` | 12-bit control register code |

  Control register codes implemented by the MC68020:

  | code | register | implemented width |
  | --- | --- | --- |
  | `$000` | SFC, source function code | 3 bits (2..0); bits 31..3 read as 0 |
  | `$001` | DFC, destination function code | 3 bits (2..0); bits 31..3 read as 0 |
  | `$002` | CACR, cache control register | see `model.md`; unimplemented bits read as 0 |
  | `$800` | USP, user stack pointer | 32 |
  | `$801` | VBR, vector base register | 32 |
  | `$802` | CAAR, cache address register | see `model.md` |
  | `$803` | MSP, master stack pointer | 32 |
  | `$804` | ISP, interrupt stack pointer | 32 |

  Codes the manual assigns to other processors, which are NOT MC68020
  registers: `$003` (TC), `$004` (ITT0 / IACR0), `$005` (ITT1 / IACR1),
  `$006` (DTT0 / DACR0), `$007` (DTT1 / DACR1), `$805` (MMUSR),
  `$806` (URP), `$807` (SRP), all MC68040-family only.

  Any code other than the eight implemented ones (including the
  MC68040 codes above) causes an illegal instruction exception
  (vector 4) on the MC68020 (PRM note under the code table; UM 6.1.5).
- Flags: X N Z V C all `-`.
- Privilege and exceptions: privileged; vector 8 when S = 0. Illegal
  instruction (vector 4) for an unimplemented control register code.
- Notes:
  - `MOVEC Rn,MSP` / `ISP` / `USP` write the named register directly;
    if it is the currently active stack pointer, A7 changes. With
    Rn = A7, the source is the active stack pointer. `MOVEC ISP,A7`
    etc. likewise load the active A7.
  - [UNDEF] Order of the two checks when S = 0 and the register code
    is unimplemented: privilege violation or illegal instruction
    (U-I3-13). The manual says the privilege check is made before the
    instruction executes and that the bad code makes the instruction
    illegal; it does not rank them. Suggestion: privilege violation
    first, since that needs only the first word.
  - [UNDEF] Writing SFC/DFC with a value whose bits 31..3 are non-zero:
    only bits 2..0 are kept (follows from "unimplemented bits read as
    zeros"); the manual gives no other effect.
  - CACR write-only/self-clearing bits and CAAR are specified in
    `model.md`.

### MOVES: move to or from an alternate address space

- Forms: `MOVES Rn,<ea>`; `MOVES <ea>,Rn`
- Sizes: byte, word, long.
- Operation: if S = 0: privilege violation. Otherwise:
  - `MOVES <ea>,Rn` (to register): the operand is read from memory at
    the EA using the function code in SFC (instead of the normal
    supervisor-data code). If Rn is a data register, only its low
    8/16/32 bits are replaced. If Rn is an address register, the
    operand is sign-extended to 32 bits and replaces the whole
    register.
  - `MOVES Rn,<ea>` (to memory): the low 8/16/32 bits of Rn are
    written to memory at the EA using the function code in DFC.
  - Only the operand access itself uses SFC/DFC. [UNDEF] The manual
    does not say which function code is used for the intermediate
    pointer read of a memory-indirect EA (U-I3-14); expected: normal
    supervisor data space.
- Encoding:

      ENC:  `0000 1110 ssmm mrrr`    s: 00 byte, 01 word, 10 long
      EXT1: `annn d000 0000 0000`

  | field | meaning |
  | --- | --- |
  | `a` | 0 = Rn is a data register, 1 = an address register |
  | `nnn` | register number of Rn |
  | `d` | 0 = from <ea> to Rn; 1 = from Rn to <ea> |
  | bits 10..0 | zero in the manual's format |

  EA extension words follow EXT1.
- Allowed EA: `(An)` `(An)+` `-(An)` `d16An` `idxAn` `absW` `absL`
  (memory alterable), for both directions.
- Flags: X N Z V C all `-`.
- Privilege and exceptions: privileged; vector 8 when S = 0.
- Notes:
  - [UNDEF] When the general register is an address register that is
    also the EA's base register in `(An)+` or `-(An)` mode (for
    example `MOVES.L A0,(A0)+` or `MOVES.L A0,-(A0)`), the manual
    declares the stored value undefined, and adds that existing
    MC68020 parts store the already incremented or decremented value
    of An (U-I3-15). Suggestion: store the updated value, matching the
    stated behaviour of the real part.
  - [UNDEF] Non-zero bits 10..0 of EXT1: not addressed by the manual
    (U-I3-16). Suggestion: ignore them.
  - [UNDEF] `ss` = 11 under this pattern (`0000 1110 11mm mrrr`) is
    CAS (byte) on the MC68020, described in another part; mode 000,
    001 and the PC/immediate modes with `ss` 00..10 are not valid
    MOVES encodings (expected: illegal instruction; and whether the
    privilege check or the illegal EA wins in user mode is not stated)
    (U-I3-17).
  - Byte accesses through A7 with `(An)+`/`-(An)` step by 2 as usual.

### RESET: reset external devices

- Forms: `RESET`
- Sizes: unsized.
- Operation: if S = 0: privilege violation. Otherwise the processor's
  reset output is asserted for 512 clock periods, then negated, and
  execution continues with the next instruction. No register, no flag
  and no SR bit changes; only the PC advances.
- Encoding:

      ENC: `0100 1110 0111 0000`    ($4E70)

- Flags: X N Z V C all `-`.
- Privilege and exceptions: privileged; vector 8 when S = 0.
- Notes: the processor itself is not reset. The 512-clock length is the
  real chip's; the project treats exact timing as out of scope, so the
  pulse length of this core's reset output is a design choice to be
  recorded in `docs/INTERFACE.md`. [UNDEF] Whether interrupts are
  recognised while the output is asserted is not stated on this page
  (U-I3-18).

### RTE: return from exception

- Forms: `RTE`
- Sizes: unsized.
- Operation: if S = 0: privilege violation. Otherwise, using the
  active supervisor stack pointer:
  1. Read the frame at SP: word at SP+0 is the saved SR, long at SP+2
     the saved PC, word at SP+6 the format/vector-offset word, whose
     bits 15..12 are the frame format code and bits 11..0 the vector
     offset (bits 11..10 zero).
  2. The format code decides how many further words the frame holds
     and what else is restored; an unsupported format code causes a
     format error exception (vector 14). The valid formats, their
     sizes, the validation steps, the special two-step behaviour of the
     throwaway frame (format $1) and the bus-fault frames are specified
     in `exceptions.md`.
  3. For a valid frame: SP := SP + frame size; SR := saved SR (all
     implemented bits, so S, M, T1, T0, the mask and the flags); PC :=
     saved PC. The frame is removed from the stack that was active
     before SR was loaded; afterwards A7 is whichever stack pointer the
     new S and M select.
- Encoding:

      ENC: `0100 1110 0111 0011`    ($4E73)

- Flags: X N Z V C `*`: bits 4..0 of the SR word restored from the
  frame.
- Privilege and exceptions: privileged; vector 8 when S = 0. Format
  error (vector 14) for a bad frame; address error if the restored PC
  is odd; see `exceptions.md`.

### STOP: load status register and stop

- Forms: `STOP #<data>`
- Sizes: unsized; 16-bit immediate.
- Operation: if S = 0 (the S bit before the instruction, not the one
  in the immediate): privilege violation. Otherwise SR := immediate
  (all implemented bits, both bytes); PC := address of the next
  instruction; the processor then stops fetching and executing
  instructions and stays stopped until one of:
  - a trace exception: taken if tracing was enabled when STOP began
    executing (see the note below); the processor then does not stay
    stopped;
  - an interrupt whose level is higher than the interrupt mask in the
    new SR (the level-7 special case is in `exceptions.md`):
    the interrupt exception is taken, with the stacked PC pointing to
    the instruction after STOP; lower or equal levels are ignored and
    the processor stays stopped;
  - an external reset, which always starts reset exception processing.
- Encoding:

      ENC:  `0100 1110 0111 0010`    ($4E72)
      EXT1: `iiii iiii iiii iiii`    value loaded into SR

- Flags: X N Z V C `*`: bits 4..0 of the immediate.
- Privilege and exceptions: privileged; vector 8 when S = 0.
- Notes:
  - [UNDEF] If the immediate has bit 13 = 0, the processor enters the
    stopped state in user mode. The PRM does not single this case out
    (some other family members do); treat it as an ordinary SR load
    (U-I3-19).
  - [ERRATUM?] The PRM's STOP page gives the trace condition as
    "T0 = 1, T1 = 0". In the MC68020's SR, T1 = 1 with T0 = 0 means
    trace on every instruction and T0 = 1 with T1 = 0 means trace on
    change of flow (see `model.md` / `exceptions.md`). STOP is not a
    change-of-flow instruction, so the page's bit names look swapped;
    the believed reading is: a trace exception follows STOP when
    trace-on-any-instruction was enabled (T1 = 1, T0 = 0) in the SR
    as it was when STOP began. Listed as U-I3-20 for cross-checking
    against the UM trace section.
  - The stopped state should be visible to the outside (the core's
    interface may offer a "stopped" status; design choice).

### cpSAVE and cpRESTORE (privileged coprocessor instructions)

These exist in the MC68020's instruction set but belong to the
coprocessor interface, which is out of scope for this project: all
coprocessor (F-line) instructions take the F-line trap (vector 11).

- cpSAVE:

      ENC: `1111 iii1 00mm mrrr`     i = coprocessor id

  Allowed EA on a real MC68020: `(An)` `-(An)` `d16An` `idxAn` `absW`
  `absL` (control alterable plus predecrement).
- cpRESTORE:

      ENC: `1111 iii1 01mm mrrr`

  Allowed EA on a real MC68020: `(An)` `(An)+` `d16An` `idxAn` `absW`
  `absL` `d16PC` `idxPC` (control plus postincrement). [ERRATUM?] The
  manual's mode table for cpRESTORE also shows mode/register bits for
  `#<data>` (111/100), which contradicts its own sentence "only
  postincrement or control modes"; believed a misprint, immediate is
  not valid.
- Both are privileged: at the user level a real MC68020 takes a
  privilege violation (vector 8) (UM 6.1.6 lists both). FSAVE and
  FRESTORE are these same two patterns with coprocessor id 001.
- [UNDEF] With no coprocessor present, which exception a user-mode
  cpSAVE/cpRESTORE takes (privilege violation, vector 8, or F-line,
  vector 11) is not stated by the PRM pages read here; the UM states
  the privilege violation for user-mode F-line words only for the
  coprocessor-id-000 (PMMU) group with undefined extension words
  (U-I3-21). Suggestion: privilege violation (vector 8) for user-mode
  `1111 iii1 0xmm mrrr`, because the real part checks privilege from
  the first word before it addresses the coprocessor; F-line (vector
  11) in supervisor mode. The exceptions part and the opcode map must
  agree on this.

## Other instructions listed in PRM section 6 (not MC68020 integer-core instructions)

None of these is implemented. All have first word `1111 ....` (F-line)
and so fall under the F-line rules of the opcode map: on a real
MC68020, bits 11..9 give the coprocessor id; this core has no
coprocessor interface and takes the F-line trap (vector 11), with the
privilege question of U-I3-21 for user mode. UM 6.1.5 adds: F-line
words with id 000 whose following words are not a defined PMMU pattern
give vector 11 at supervisor level and a privilege violation (vector
8) at user level.

| instruction | processor it belongs to | first word | cp id (bits 11..9) |
| --- | --- | --- | --- |
| CINV | MC68040 | `1111 0100 cc0s srrr` (cc = cache, ss = scope) | 010 |
| CPUSH | MC68040 | `1111 0100 cc1s srrr` | 010 |
| cpSAVE | MC68020/030 coprocessor | `1111 iii1 00mm mrrr` | iii |
| cpRESTORE | MC68020/030 coprocessor | `1111 iii1 01mm mrrr` | iii |
| FSAVE | MC68881/882/040 | `1111 0011 00mm mrrr` | 001 |
| FRESTORE | MC68881/882/040 | `1111 0011 01mm mrrr` | 001 |
| PBcc | MC68851 | `1111 0000 1scc cccc` (s = displacement size) | 000 |
| PDBcc | MC68851 | `1111 0000 0100 1rrr` + condition word | 000 |
| PScc | MC68851 | `1111 0000 01mm mrrr` + condition word | 000 |
| PTRAPcc | MC68851 | `1111 0000 0111 1ooo` + condition word | 000 |
| PSAVE | MC68851 | `1111 0001 00mm mrrr` | 000 |
| PRESTORE | MC68851 | `1111 0001 01mm mrrr` | 000 |
| PFLUSH, PFLUSHA, PFLUSHS | MC68030 / MC68851 | `1111 0000 00mm mrrr` + ext `001m mm.. ....` | 000 |
| PFLUSHR | MC68851 | `1111 0000 00mm mrrr` + ext `1010 0000 0000 0000` | 000 |
| PLOAD | MC68030 / MC68851 | `1111 0000 00mm mrrr` + ext `0010 00w0 000f ffff` | 000 |
| PMOVE | MC68030 / MC68EC030 / MC68851 | `1111 0000 00mm mrrr` + ext `000.`/`010.`/`011.` forms | 000 |
| PTEST | MC68030 / MC68EC030 / MC68851 | `1111 0000 00mm mrrr` + ext `100l llw. .... ....` | 000 |
| PVALID | MC68851 | `1111 0000 00mm mrrr` + ext `0010 1000 0000 0000` or, as printed, `0010 1000 0000 0rrr` | 000 |
| PFLUSH, PFLUSHN, PFLUSHA, PFLUSHAN | MC68040 | `1111 0101 000o orrr` | 010 |
| PTEST | MC68040 | `1111 0101 01w0 1rrr` | 010 |

(For the MC68851 and MC68030 groups the distinguishing bits are in the
extension word; only the first-word pattern matters to this core.)

---

## Undefined or unclear points

1. **U-I3-1** RTD (also RTS, RTR): final SP and register state when
   the pulled return address is odd or the stack read faults. PRM
   4-166/4-168/4-169 are silent. Suggestion: follow the general
   address-error rule in `exceptions.md`; treat the stack pointer as
   already updated when the address error is taken (to be confirmed
   against the oracle in S2).
2. **U-I3-2** RTM (PRM 4-167) is a valid MC68020 instruction; the
   project excludes CALLM/RTM. Which trap `$06C0`..`$06CF` take is a
   project choice. Suggestion: illegal instruction (vector 4), the
   same choice as for CALLM.
3. **U-I3-3** SBCD: N and V are undefined (PRM 4-170). Suggestion:
   decide in S2 against the oracle; a simple choice is N = bit 7 of
   the result and V = 0.
4. **U-I3-4** SBCD with non-decimal digits (nibble $A..$F): result
   and flags not specified (PRM 4-170). Suggestion: define by the
   natural binary-subtract-then-correct algorithm chosen in the
   design, and record it.
5. **U-I3-5** SBCD/SUBX `-(Ax),-(Ay)`: order of the two predecrements
   and reads is not stated (PRM 4-170, 4-183); visible only when
   Ax = Ay or on a fault. Suggestion: source first, then destination.
6. **U-I3-6** Scc and MOVE from SR to memory: the PRM says only that
   the MC68000/008 read the Scc destination before writing (4-173);
   the MC68020 behaviour is implied, not stated. Suggestion: no read.
7. **U-I3-7** Byte-size operations on address registers that the
   manual calls "not allowed" (`SUB.B An,Dn`, `SUBQ.B #n,An`,
   `TST.B An`; PRM 4-175, 4-182, 4-193): the resulting exception is
   not stated on those pages. Suggestion: illegal instruction (vector
   4); the opcode map is the authority.
8. **U-I3-8** TAS: behaviour of the write half when the read half
   faults is not stated (PRM 4-186). Suggestion: no write; bus error.
9. **U-I3-9** UNLK A7: final A7 not stated (PRM 4-194). Suggestion:
   follow the stated order literally: A7 := (long at old A7) + 4.
   Confirm against the oracle. *Settled in S4a:* Musashi and the S2
   model both end with A7 = the long read (no 4 added); the core and
   SPEC.md D-16 follow that.
10. **U-I3-10** UNPK memory form: the access sizes and order of the
    two destination byte writes are not stated, nor whether the
    byte-sized source predecrement on A7 steps by 1 or 2 (PRM 4-196).
    Suggestion: source predecrement follows the normal byte rule (2
    for A7); destination written as two byte predecrement writes, the
    low-order byte r[7:0] first (at old Ay - 1), then r[15:8] (at old
    Ay - 2). Confirm against the oracle.
11. **U-I3-11** Trace behaviour of instructions that change T1/T0
    themselves: not on the PRM pages; defer to the UM trace section in
    `exceptions.md`.
12. **U-I3-12** MOVE to SR with a source EA using A7 while S or M
    changes: which stack pointer receives the postincrement or
    predecrement is not stated (PRM 6-19). Suggestion: the one active
    before the write.
13. **U-I3-13** MOVEC in user mode with an unimplemented register
    code: privilege violation or illegal instruction (PRM 6-23 note 1,
    UM 6-7, 6-8). Suggestion: privilege violation.
14. **U-I3-14** MOVES with a memory-indirect EA: function code of the
    intermediate pointer fetch is not stated (PRM 6-24). Suggestion:
    normal supervisor data space; only the final operand access uses
    SFC/DFC.
15. **U-I3-15** `MOVES An,(An)+` / `MOVES An,-(An)` with the same An:
    stored value undefined; the manual reports that the MC68020 stores
    the updated An (PRM 6-26). Suggestion: store the updated value.
    Note: the manual's second example is printed as "D(An)" where
    predecrement "-(An)" is evidently meant [ERRATUM?].
16. **U-I3-16** MOVES extension word bits 10..0 non-zero: not
    addressed (PRM 6-24). Suggestion: ignore.
17. **U-I3-17** MOVES with a disallowed EA mode: exception and its
    priority against the privilege check not stated. Suggestion:
    illegal instruction regardless of S (an invalid encoding is not a
    privileged instruction); the opcode map is the authority.
18. **U-I3-18** RESET: interrupt recognition during the 512-clock
    pulse is not stated (PRM 6-83); the pulse length itself is timing
    and a design choice for this core.
19. **U-I3-19** STOP with bit 13 of the immediate clear: no special
    case in the PRM (6-85). Suggestion: load SR and stop, in user
    mode.
20. **U-I3-20** [ERRATUM?] STOP trace condition printed as "T0 = 1,
    T1 = 0" (PRM 6-85); believed to mean trace-on-any-instruction
    (T1 = 1, T0 = 0). Cross-check with the UM trace section.
21. **U-I3-21** User-mode cpSAVE/cpRESTORE (and, more generally, any
    F-line word in user mode) on a system without a coprocessor:
    privilege violation or F-line trap. UM 6-7 states the privilege
    violation only for the id-000 group; UM 6-8 lists cpSAVE and
    cpRESTORE as privileged. Suggestion: vector 8 in user mode for
    `1111 iii1 0xmm mrrr` and for the id-000 group; vector 11
    otherwise.
22. **[ERRATUM?]** cpRESTORE mode table lists `#<data>` as allowed
    (PRM 6-6), contradicting its own text; believed a misprint.
23. **[ERRATUM?]** UNPK syntax line prints the mnemonic "UNPACK" (PRM
    4-195); the mnemonic is UNPK.
24. **[ERRATUM?]** PRM table 3-19 and the Scc/TRAPcc pages print the
    alias of CC as "HI" (which is also the name of condition 0010);
    the alias is HS. No effect on the encoding.
25. **Note on the subtract flag formulas:** PRM table 3-18 (3-18)
    prints the V and C equations with overbars for complemented terms;
    the formulas in the SUB entry restate them with explicit `!`.
