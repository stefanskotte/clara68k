# 68020 specification, part A: addressing modes

This part defines every effective addressing mode of the MC68020: its
encoding, its extension words and exactly how the operand address is
computed. The registers and data formats it refers to are in
`model.md`.

Sources: M68000 Family Programmer's Reference Manual (PRM) section 2
(printed pages 2-1 to 2-30), MC68020 User's Manual (UM) section 1.3
(1-8, 1-9), 2.2 (2-4) and 5.2.2/5.2.3 (5-14, 5-20, 5-21). Marks:
`[UNDEF]`, `[ERRATUM?]`, `[GK]` as in the other parts; they are
collected in the last section.

Notation: `sext8(x)`, `sext16(x)` = sign-extension to 32 bits;
`mem32(a)` = the long word read from address a (big-endian). All
address arithmetic is 32-bit and wraps modulo 2^32 `[UNDEF]` (U-A-1).

## A1. Instruction layout

An instruction is a sequence of 16-bit words at an even address, in
this order:

| order | words | content |
| --- | --- | --- |
| 1 | 1 | the operation word (opcode), which contains at most two 6-bit effective address fields |
| 2 | 0, 1 or 2 | instruction-specific extension words: bit number, bit-field specification, register list mask, MOVEC/MOVES/CAS/CHK2/long multiply and divide control word, and so on (each instruction entry defines its own) |
| 3 | 0 to 6 | immediate operand, or the extension words of the **source** effective address |
| 4 | 0 to 6 | the extension words of the **destination** effective address |

For the 68020 integer instructions an immediate operand is 1 or 2
words and an effective address has 0 to 5 extension words. The longest
instruction is 11 words: a MOVE whose source and destination both use a
full extension word with 32-bit base and outer displacements (1 + 5 +
5). `[ERRATUM?]` (E-A-1)

**Length rule.** Instruction length in words = 1 + instruction-specific
words + immediate words + extension words of each effective address
(table A3). The length is fully determined by the operation word, the
instruction-specific words and, for mode `idxAn`/`idxPC`, the first
extension word of that effective address.

The standard effective address field is bits 5-0 of the operation
word: mode `mmm` in bits 5-3 and register `rrr` in bits 2-0. MOVE has a
second, destination field in bits 11-6 with the order reversed:
register in bits 11-9, mode in bits 8-6.

## A2. The modes

| token | assembler syntax | mmm | rrr | extension words | category (A8) |
| --- | --- | --- | --- | --- | --- |
| `Dn` | Dn | 000 | n | 0 | data, alterable |
| `An` | An | 001 | n | 0 | alterable |
| `(An)` | (An) | 010 | n | 0 | data, memory, control, alterable |
| `(An)+` | (An)+ | 011 | n | 0 | data, memory, alterable |
| `-(An)` | -(An) | 100 | n | 0 | data, memory, alterable |
| `d16An` | (d16,An) | 101 | n | 1 | data, memory, control, alterable |
| `idxAn` | (d8,An,Xn) | 110 | n | 1 | data, memory, control, alterable |
| | (bd,An,Xn) | 110 | n | 1 to 3 | same |
| | ([bd,An],Xn,od) | 110 | n | 1 to 5 | same |
| | ([bd,An,Xn],od) | 110 | n | 1 to 5 | same |
| `absW` | (xxx).W | 111 | 000 | 1 | data, memory, control, alterable |
| `absL` | (xxx).L | 111 | 001 | 2 | data, memory, control, alterable |
| `d16PC` | (d16,PC) | 111 | 010 | 1 | data, memory, control |
| `idxPC` | (d8,PC,Xn) | 111 | 011 | 1 | data, memory, control |
| | (bd,PC,Xn) | 111 | 011 | 1 to 3 | same |
| | ([bd,PC],Xn,od) | 111 | 011 | 1 to 5 | same |
| | ([bd,PC,Xn],od) | 111 | 011 | 1 to 5 | same |
| `imm` | #data | 111 | 100 | 1 or 2 | data, memory |
| - | (none) | 111 | 101, 110, 111 | - | not an addressing mode |

Mode 111 with register 101, 110 or 111 is not defined. An instruction
whose effective address field holds one of these, or a mode that the
instruction does not allow, is not that instruction; what it decodes to
instead (normally the illegal instruction exception) is given by the
opcode map part.

### A2.1 Dn: data register direct

The operand is data register n, at the operation size (`model.md`
M3.2). No address exists.

### A2.2 An: address register direct

The operand is address register n (register 7 = the active stack
pointer). Word and long only; rules in `model.md` M3.3.

### A2.3 (An): address register indirect

    EA = An

### A2.4 (An)+: postincrement

    EA = An                      (value before the increment)
    An = An + step               (after the operand address is used)

### A2.5 -(An): predecrement

    An = An - step               (before the operand address is used)
    EA = An                      (the decremented value)

Step for both modes:

| operand size | step, n = 0..6 | step, n = 7 (the active stack pointer) |
| --- | --- | --- |
| byte | 1 | **2** |
| word | 2 | 2 |
| long | 4 | 4 |

Instructions that use these modes for something other than one operand
of their own size (MOVEM, CMPM, ADDX/SUBX, ABCD/SBCD, PACK/UNPK, bit
instructions on a byte, and so on) state the step, and the order of
multiple updates, in their own entries.

Open points common to both modes `[UNDEF]` (U-A-2): the manual pages
read do not say (a) what value an instruction sees when the same
address register is also used elsewhere in the same instruction (as
the other operand, as an index register, or in the other effective
address of a MOVE), nor (b) whether the register update is kept or
undone when the instruction takes a bus error or another exception
part-way.

### A2.6 (d16,An): address register indirect with displacement

One extension word holding a signed 16-bit displacement.

    EXT1: `dddd dddd dddd dddd`
    EA = An + sext16(d16)

### A2.7 Modes with an index: brief and full extension word

Modes 110/n and 111/011 always have a first extension word with this
common upper part:

| bits | field | meaning |
| --- | --- | --- |
| 15 | D/A | index register type: 0 = data register, 1 = address register |
| 14-12 | REG | index register number (address register 7 = the active stack pointer) |
| 11 | W/L | index size: 0 = low word of the register, sign-extended to 32 bits; 1 = all 32 bits |
| 10-9 | SCALE | 00 = x1, 01 = x2, 10 = x4, 11 = x8 |
| 8 | - | 0 = brief format (A2.8), 1 = full format (A2.9) |

The index operand is

    Xn  = (W/L = 0) ? sext16(R[15:0]) : R          (R = the index register)
    X   = Xn << SCALE                               (low 32 bits kept)

Size and scale apply only to the value used in the sum; the index
register itself is never changed. The 68020 honours SCALE in the brief
format too (the 68000 and 68010 did not).

### A2.8 Brief format: (d8,An,Xn) and (d8,PC,Xn)

    EXT1: `arrr wss0 dddd dddd`   a = D/A, r = index register, w = W/L, s = SCALE, d = d8

    EA = base + sext8(d8) + X

`base` is An for mode 110, or the PC value defined in A2.12 for mode
111/011. Exactly one extension word.

### A2.9 Full format

    EXT1: `arrr wss1 bipp 0jjj`

| bits | field | values |
| --- | --- | --- |
| 15-9 | D/A, REG, W/L, SCALE | as in A2.7 |
| 8 | - | 1 |
| 7 | BS (base suppress) | 0 = the base register (An or PC) is added; 1 = the base register is replaced by zero |
| 6 | IS (index suppress) | 0 = the index operand X is used; 1 = X is replaced by zero (bits 15-9 are then irrelevant) |
| 5-4 | BD SIZE | 00 = reserved; 01 = no base displacement (bd = 0, no words); 10 = one word, sign-extended; 11 = two words (32 bits, high word first) |
| 3 | - | 0 |
| 2-0 | I/IS | selects memory indirection and the outer displacement, together with IS (table below) |

All sixteen IS : I/IS combinations:

| IS | I/IS | action | outer displacement | od words |
| --- | --- | --- | --- | --- |
| 0 | 000 | no memory indirection: (bd,An,Xn) | - | 0 |
| 0 | 001 | memory indirect, **pre**-indexed: ([bd,An,Xn]) | none (od = 0) | 0 |
| 0 | 010 | memory indirect, pre-indexed: ([bd,An,Xn],od.W) | word, sign-extended | 1 |
| 0 | 011 | memory indirect, pre-indexed: ([bd,An,Xn],od.L) | long | 2 |
| 0 | 100 | **reserved** | | |
| 0 | 101 | memory indirect, **post**-indexed: ([bd,An],Xn) | none (od = 0) | 0 |
| 0 | 110 | memory indirect, post-indexed: ([bd,An],Xn,od.W) | word, sign-extended | 1 |
| 0 | 111 | memory indirect, post-indexed: ([bd,An],Xn,od.L) | long | 2 |
| 1 | 000 | no memory indirection, no index: (bd,An) | - | 0 |
| 1 | 001 | memory indirect, no index: ([bd,An]) | none (od = 0) | 0 |
| 1 | 010 | memory indirect, no index: ([bd,An],od.W) | word, sign-extended | 1 |
| 1 | 011 | memory indirect, no index: ([bd,An],od.L) | long | 2 |
| 1 | 100 | **reserved** | | |
| 1 | 101 | **reserved** | | |
| 1 | 110 | **reserved** | | |
| 1 | 111 | **reserved** | | |

The words follow EXT1 in this order: base displacement (0, 1 or 2
words), then outer displacement (0, 1 or 2 words). A full-format
effective address therefore has 1 + bdwords + odwords = 1 to 5
extension words.

Computation, with `base` = An (mode 110) or the PC value of A2.12
(mode 111/011), and with any suppressed or absent element equal to
zero:

    B  = (BS = 1) ? 0 : base
    X  = (IS = 1) ? 0 : index operand of A2.7
    bd = 0, sext16(word) or the long, by BD SIZE
    od = 0, sext16(word) or the long, by I/IS

    no memory indirection (I/IS = 000):
        EA = B + bd + X

    memory indirect pre-indexed (IS = 0, I/IS = 001, 010, 011):
        IA = B + bd + X            (address of the intermediate pointer)
        EA = mem32(IA) + od

    memory indirect post-indexed (IS = 0, I/IS = 101, 110, 111):
        IA = B + bd
        EA = mem32(IA) + X + od

    memory indirect, index suppressed (IS = 1, I/IS = 001, 010, 011):
        IA = B + bd
        EA = mem32(IA) + od

The intermediate pointer is always a 32-bit long word read from memory
at IA; IA may be any address, aligned or not. The pointer fetch is a
read even when the instruction only writes its operand, and it happens
also for instructions that only compute an address (LEA, PEA, JMP,
JSR).

Every element can be left out independently. The manual says that at
least one of base, index, bd, od "must" be active; with all of them
suppressed and no indirection the formula simply gives EA = 0, and
with indirection it gives EA = mem32(0) + od. Useful special cases of
the same formulas: BS=1, IS=0, no bd gives "data register indirect"
EA = X; BS=1, IS=1, bd present gives an absolute address EA = bd.

Reserved encodings `[UNDEF]` (U-A-3): BD SIZE = 00; bit 3 = 1; IS=0
with I/IS = 100; IS=1 with I/IS = 100 to 111. The PRM names them
reserved and does not say what a 68020 does on meeting one.

### A2.10 (xxx).W: absolute short

    EXT1: `aaaa aaaa aaaa aaaa`
    EA = sext16(EXT1)

So it reaches `$00000000`-`$00007FFF` and `$FFFF8000`-`$FFFFFFFF`.

### A2.11 (xxx).L: absolute long

    EXT1: address bits 31-16
    EXT2: address bits 15-0
    EA = EXT1:EXT2

### A2.12 PC-relative modes: the PC value

For every PC-based mode (`d16PC`, and all forms of `idxPC`), the value
used for "PC" is **the address of that effective address's first
extension word** (the d16 word, or the brief/full extension word).
That is the address of the operation word + 2 + 2 x (number of
instruction-specific extension words and immediate words that precede
it in the instruction). For most instructions that is simply
operation-word address + 2. `[UNDEF]` (U-A-4) for the detail when
instruction-specific words precede.

    (d16,PC):     EXT1 = d16;  EA = PCx + sext16(d16)
    (d8,PC,Xn):   brief format, A2.8 with base = PCx
    full format:  A2.9 with base = PCx

where PCx is the address just defined. With BS = 1 in the full format
the PC is not added (assembler notation ZPC), so EA is formed from bd,
X and od only, but the mode is still a PC mode for the purposes of
address space (A7) and category (A8).

All PC-based modes are read-only: they are not in the alterable
category, and no instruction accepts them for a written operand.

### A2.13 #data: immediate

The operand value is in the instruction stream, directly after the
operation word and any instruction-specific extension words.

| operation size | words | layout |
| --- | --- | --- |
| byte | 1 | value in bits 7-0 of the word; bits 15-8 are not part of the operand `[UNDEF]` (U-A-5) |
| word | 1 | the whole word |
| long | 2 | high-order word first, then low-order word |

The size is the instruction's operation size, except where an
instruction entry says otherwise (some instructions have immediates of
a fixed size, and the "quick" instructions carry their constant inside
the operation word, which is not this mode). Immediate is never a
destination.

## A3. Extension word counts (summary)

| token | extension words |
| --- | --- |
| `Dn`, `An`, `(An)`, `(An)+`, `-(An)` | 0 |
| `d16An`, `d16PC`, `absW` | 1 |
| `absL` | 2 |
| `idxAn`, `idxPC`, brief format (EXT1 bit 8 = 0) | 1 |
| `idxAn`, `idxPC`, full format (EXT1 bit 8 = 1) | 1 + B + O, where B = 0, 1, 2 for BD SIZE 01, 10, 11 and O = 0, 1, 2 for I/IS low two bits 00 or 01, 10, 11 (I/IS = 000: O = 0) |
| `imm` | 1 (byte, word) or 2 (long) |

More exactly for O: I/IS 000, 001, 101 give 0 words; 010, 110 give 1;
011, 111 give 2.

## A4. Sign extension and widths (summary)

| item | width in the instruction | treatment |
| --- | --- | --- |
| d8 (brief format) | 8 bits | sign-extended to 32 |
| d16 | 16 bits | sign-extended to 32 |
| bd, word | 16 bits | sign-extended to 32 |
| bd, long | 32 bits | used as is |
| od, word | 16 bits | sign-extended to 32 |
| od, long | 32 bits | used as is |
| absolute short address | 16 bits | sign-extended to 32 |
| index register, W/L = 0 | low 16 bits of the register | sign-extended to 32, then scaled |
| index register, W/L = 1 | 32 bits | scaled |
| intermediate pointer | 32 bits from memory | used as is |

All sums are 32 bits wide with carries out of bit 31 discarded
(U-A-1). The full 32-bit address is presented to the memory interface
(the MC68020 has a 32-bit address bus; the 24-bit MC68EC020 variant is
not the reference).

## A5. Two effective addresses in one instruction

Only MOVE (and MOVEA) has two general effective address fields. The
source field is bits 5-0 (mode 5-3, register 2-0); the destination
field is bits 11-6 with **register in bits 11-9 and mode in bits 8-6**.
The source's extension words (or immediate words) come first in the
instruction stream, then the destination's. A PC-relative source uses
the address of its own first extension word (A2.12); the destination
cannot be PC-relative.

Other two-operand instructions have one general effective address plus
registers, an immediate, or instruction-specific words; in every case
the instruction-specific words come first, then the immediate, then
the effective address extension words (A1). The order in which the two
operands' addresses are calculated, registers are updated and memory
is accessed is given per instruction in the instruction part; where
the manual gives no order it is marked there.

## A6. Operand size and the modes

- `Dn`: byte, word, long; partial writes keep the upper bits.
- `An`: word and long only; a byte-size instruction never allows `An`.
- Memory modes: the operand is 1, 2 or 4 bytes starting at EA, most
  significant byte first.
- Control-type uses (LEA, PEA, JMP, JSR and the like) use only the
  address EA; no operand is read at EA.
- Bit-field, MOVEM, MOVEP, CAS2, CHK2/CMP2 and the multi-word operands
  of other special instructions start from the EA computed here and
  define their own extent.

## A7. Address space of each access

| access | address space (function code) |
| --- | --- |
| operation word, extension words, displacement words, immediate data | program space at the current level: 2 (user) or 6 (supervisor) |
| operand read through `(An)`, `(An)+`, `-(An)`, `d16An`, `idxAn`, `absW`, `absL` | data space: 1 or 5 |
| operand written through any alterable memory mode | data space: 1 or 5 |
| intermediate pointer of an An-based memory indirect mode (mode 110) | data space: 1 or 5 (the PRM says only "memory" here; data space follows from the general rule that operand references are data references) `[UNDEF]` (U-A-6) |
| operand read through `d16PC` or `idxPC` without memory indirection | program space: 2 or 6 ("a program reference allowed only for reads", PRM 2-13 to 2-15) |
| intermediate pointer of a PC-based memory indirect mode (mode 111/011) | program space: 2 or 6 (PRM 2-16, 2-17 figures say so explicitly) |
| final operand of a PC-based memory indirect mode | the PRM calls the whole mode a program reference, which gives program space: 2 or 6. It does not state the space of the final access separately `[UNDEF]` (U-A-6) |
| MOVES operand | SFC or DFC value (instruction part) |

With BS = 1 (ZPC) the mode is still 111/011, and the manual says ZPC
exists precisely to reach program space without using the PC value, so
the accesses stay in program space.

## A8. Categories

| token | data | memory | control | alterable | data alterable | memory alterable | control alterable |
| --- | --- | --- | --- | --- | --- | --- | --- |
| `Dn` | yes | - | - | yes | yes | - | - |
| `An` | - | - | - | yes | - | - | - |
| `(An)` | yes | yes | yes | yes | yes | yes | yes |
| `(An)+` | yes | yes | - | yes | yes | yes | - |
| `-(An)` | yes | yes | - | yes | yes | yes | - |
| `d16An` | yes | yes | yes | yes | yes | yes | yes |
| `idxAn` (all forms) | yes | yes | yes | yes | yes | yes | yes |
| `absW` | yes | yes | yes | yes | yes | yes | yes |
| `absL` | yes | yes | yes | yes | yes | yes | yes |
| `d16PC` | yes | yes | yes | - | - | - | - |
| `idxPC` (all forms) | yes | yes | yes | - | - | - | - |
| `imm` | yes | yes | - | - | - | - | - |

Meaning: *data* = everything except `An`; *memory* = everything except
the two register-direct modes; *control* = memory modes that give an
address without a size-dependent side effect (no `(An)+`, `-(An)`,
`imm`); *alterable* = may be written (no PC modes, no `imm`). The
combined categories are intersections. "All" means all twelve tokens.
`[ERRATUM?]` (E-A-2, E-A-3)

The instruction entries list allowed modes by token, so these names
are a convenience only. Several instructions allow sets that are not
exactly one category (for example a category plus or minus one mode);
the token list in the entry is what counts.

## A9. Alignment

- **Instructions** must be at even addresses. An attempt to fetch an
  instruction word from an odd address (an odd value loaded into the
  PC by a jump, branch, return, exception vector or RTE) causes the
  address error exception (vector 3) and no bus access is made for
  that fetch. This is the only cause of an address error on the 68020.
  When exactly it is detected (at the instruction that loads the PC,
  or at the fetch) and what is stacked is in the exceptions part.
- **Data operands** have no alignment requirement at all, in any mode,
  including PC-relative data, stack accesses through an odd A7, and
  the intermediate pointer of the memory indirect modes. A word at an
  odd address and a long word at any address are legal and behave as
  the bytes EA, EA+1, (EA+2, EA+3), most significant first.
- On the real chip a misaligned operand costs extra bus cycles, each
  transferring the part of the operand that fits the bus section it
  starts in. On a 32-bit port:

  | operand | EA modulo 4 = 0 | 1 | 2 | 3 |
  | --- | --- | --- | --- | --- |
  | byte | 1 cycle | 1 | 1 | 1 |
  | word | 1 | 1 | 1 | 2 (1 byte + 1 byte) |
  | long | 1 | 2 (3 bytes + 1) | 2 (2 + 2) | 2 (1 + 3) |

  The pieces are transferred in order of increasing address. How this
  core and its memory adapter split a misaligned access is a design
  decision to be recorded in `docs/INTERFACE.md`; the architectural
  requirement is only the byte-wise result. `[UNDEF]` (U-A-7) covers
  what the manual leaves open about partial completion.
- The real chip always fetches instruction words as aligned long
  words (both words of the long word at once). That is a timing and
  caching property, not something a program can rely on, except that
  it determines which address a bus error on an instruction fetch
  reports (exceptions part).

## Undefined or unclear points

Undefined or left open:

1. **U-A-1** Address wrap-around. The PRM gives the sums but never
   says what happens on overflow past `$FFFFFFFF` or for an operand
   that straddles the top of memory (PRM 2-8 to 2-17). *Suggestion:*
   plain 32-bit modular arithmetic everywhere, including the byte
   addresses of a multi-byte operand.
2. **U-A-2** Same address register used twice with `(An)+` or `-(An)`,
   and register state after a faulted instruction (PRM 2-6, 2-7 are
   silent). *Suggestion:* (a) evaluate the source effective address
   completely, including its register update, before the destination
   effective address, so the destination sees the updated register;
   the instruction part must fix the per-instruction cases (for
   example MOVE An,-(An) and MOVE (An)+,(d8,An,Xn)), checked against
   the S2 oracles; (b) decide in the exceptions part.
3. **U-A-3** Reserved full-format encodings: BD SIZE = 00; bit 3 = 1;
   IS=0 with I/IS=100; IS=1 with I/IS=100-111 (PRM 2-3, 2-4). No
   behaviour is given for the 68020 (PRM 2-21 says only that the
   *earlier* processors do not trap on extension-word encodings they
   do not know). *Suggestion:* choose one of (i) take the illegal
   instruction exception, or (ii) decode them leniently (BD SIZE 00 as
   no displacement, bit 3 ignored, I/IS 100 as no indirection, IS=1
   with 1xx as the corresponding 0xx row with X = 0); pick whichever
   the S2 oracles agree on, and if they disagree, whichever is cheaper
   in logic. Record the choice in `SPEC.md`.
4. **U-A-4** PC value for PC-relative modes when instruction-specific
   words or an immediate precede the effective address extension. The
   PRM states "the address of the extension word" (2-13, 2-14) and
   "the address of the first extension word" (2-15 to 2-17, 2-22)
   without treating instructions such as `BTST #n,(d16,PC)`, the
   bit-field instructions, CHK2/CMP2, the long multiply/divide or
   MOVEM with a PC-relative source. *Suggestion:* always the address
   of the effective address's own first extension word (so
   operation-word address + 4 for those instructions, + 2 otherwise);
   this is the literal reading and should be confirmed with the S2
   oracles.
5. **U-A-5** Upper byte of a byte-size immediate word (PRM 2-19, table
   2-3, says only that the operand is the low-order byte).
   *Suggestion:* ignore bits 15-8 entirely.
6. **U-A-6** Address space of (a) the intermediate pointer fetch of
   the An-based memory indirect modes and (b) the final operand of the
   PC-based memory indirect modes (PRM 2-11, 2-12, 2-16, 2-17).
   *Suggestion:* (a) data space; (b) program space, following the
   manual's statement that the PC memory indirect modes are program
   references. This only matters to hardware that decodes the function
   code, and should be noted in `docs/INTERFACE.md`.
7. **U-A-7** Partially completed misaligned or multi-part accesses: if
   the second part of a split write takes a bus error after the first
   part has been written, memory is left partly updated. The pages
   read (UM 5-14 to 5-21) do not discuss it. *Suggestion:* accept
   partial writes (no undo), and specify the fault address and
   continuation in the exceptions part.

Misprints and contradictions:

1. **E-A-1** PRM 2-1/2-2: the text says an immediate or source
   extension can be "one to six words" and that the longest
   instruction has "eight other extension words"; six-word operands
   are floating-point only, and the stated maximum of 11 words (PRM
   2-1) corresponds to 1 + 5 + 5. Adopted: integer instructions have
   at most 2 immediate words and 5 extension words per effective
   address.
2. **E-A-2** PRM 2-20 (table 2-4) marks the two PC memory indirect
   modes as alterable. This contradicts the text on 2-16 and 2-17
   (program reference, reads only) and the instruction pages, none of
   which accepts a PC mode as a destination. Adopted: no PC mode is
   alterable.
3. **E-A-3** PRM 2-20 (table 2-4) gives the register field of absolute
   long as 000, the same as absolute short. PRM 2-18 gives 001, which
   is right.
4. **E-A-4** PRM 2-12 and 2-17: the "generation" lines of the
   pre-indexed modes are printed as EA = (bd + An) + Xn.SIZE*SCALE +
   od, the same as the post-indexed lines. The accompanying text and
   figures put the index inside the indirection for the pre-indexed
   forms, which is what A2.9 specifies.
5. **E-A-5** PRM 2-9: the brief-format description says the address is
   the sum of the base, the displacement and "the index register's
   sign-extended contents (possibly scaled)", which could be read as
   always sign-extending 16 bits; the W/L field definition (PRM 2-3)
   makes clear that W/L = 1 uses all 32 bits.

General-knowledge statements in this file: none.
