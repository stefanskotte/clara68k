# 68020 specification, part M: the programmer's model

This part describes the registers, the data formats, the privilege
levels, the address spaces, the condition codes and the conditional
tests of the MC68020, and ends with a one-line summary of the integer
instruction set. Addressing modes are in `addressing.md`; instructions,
exceptions and the opcode map are in the other part files.

Sources: M68000 Family Programmer's Reference Manual (PRM) sections 1
and 3, and MC68020 User's Manual (UM) sections 1, 2.1, 2.2, 4, with single
facts taken from UM 5.2.2, 5.4 and 6.1.1 (pages are listed at each
point where it matters). Marks: `[UNDEF]` = the manual leaves it open,
`[ERRATUM?]` = the manual misprints or contradicts itself, `[GK]` =
general knowledge, not from the manuals. All three are collected in the
last section.

Notation: `!a` is NOT, `&` is AND, `|` is OR, `^` is exclusive OR. Bit 0
is the least significant bit. Hex is written `$xx`.

## M1. Register set

### M1.1 Registers visible at both privilege levels

| register | width | notes |
| --- | --- | --- |
| D0-D7 | 32 | Data registers. Operands of 1 to 32 bits (bit, bit field), 8, 16, 32 bits; two of them together hold a 64-bit value for the long multiply and divide. Any of them can be an index register. |
| A0-A6 | 32 | Address registers. Base registers, index registers, software stack pointers. Word and long operations only. |
| A7 | 32 | The system stack pointer. The name A7 (or SP) selects one of three physical registers, see M1.3. Otherwise it behaves as an address register, with one special rule for byte pushes and pulls (M3.4). |
| PC | 32 | Program counter. Architecturally the address of the instruction being executed (PRM 1-3) or of the next one (UM 1-4); what matters to a program is defined per use: the value used by PC-relative addressing (`addressing.md`), the value pushed by calls, and the value saved in each exception frame (exceptions part). |
| CCR | 8 | The low byte of SR. Only bits 4-0 exist (X N Z V C). |

### M1.2 Registers that exist only for the supervisor

| register | width | implemented bits | notes |
| --- | --- | --- | --- |
| SR | 16 | 15,14,13,12,10-8,4-0 | Status register, M2. |
| USP | 32 | all | User stack pointer. Is A7 while S=0. |
| ISP | 32 | all | Interrupt stack pointer. Is A7 while S=1 and M=0. |
| MSP | 32 | all | Master stack pointer. Is A7 while S=1 and M=1. |
| VBR | 32 | all | Vector base register: base address of the 256-entry (1024-byte) exception vector table. Vector address = VBR + 4 x vector number. |
| SFC | 3 (read as 32) | 2-0 | Source function code, used by MOVES for reads. |
| DFC | 3 (read as 32) | 2-0 | Destination function code, used by MOVES for writes. |
| CACR | 32 | 3-0 (only 1-0 hold state) | Cache control register, M2.4. |
| CAAR | 32 | see M2.5 | Cache address register, M2.5. |

"SSP" (supervisor stack pointer) is not a fourth register: it is a name
for whichever of ISP and MSP is active.

The 68020 has no other control registers. The control-register numbers
that MOVEC accepts on a 68020 are (PRM 6-23):

| number | register | number | register |
| --- | --- | --- | --- |
| `$000` | SFC | `$800` | USP |
| `$001` | DFC | `$801` | VBR |
| `$002` | CACR | `$802` | CAAR |
| | | `$803` | MSP |
| | | `$804` | ISP |

Every other 12-bit number (including the 68040-only `$003`-`$007` and
`$805`-`$807`) makes MOVEC take the illegal instruction exception. A
MOVEC transfer is always 32 bits; bits a register does not implement
read as 0. The MOVEC instruction itself is specified in the instruction
part.

### M1.3 Which register is A7

| S | M | A7 is | the other two are reached by |
| --- | --- | --- | --- |
| 0 | 0 or 1 | USP | not reachable (user level cannot use MOVEC or MOVE USP) |
| 1 | 0 | ISP | USP: `MOVE USP` or MOVEC `$800`; MSP: MOVEC `$803` |
| 1 | 1 | MSP | USP: `MOVE USP` or MOVEC `$800`; ISP: MOVEC `$804` |

Every use of register number 7 in an address-register field (operand,
base register, index register, MOVEM list bit, LINK/UNLK, implicit
stack use by BSR/JSR/RTS/RTD/RTR/PEA/LINK/UNLK and by exception
processing) means the currently selected one. Exception processing sets
S=1 first and then stacks, so it always stacks on ISP or MSP, never on
USP (UM 2-3).

When S and M change (by MOVE to SR, ANDI/ORI/EORI to SR, RTE, or
exception processing) no stack pointer value is copied: the name A7
simply starts to refer to a different register, and the previously
active one keeps its value.

MOVEC to or from the stack pointer that is currently active (ISP with
M=0, MSP with M=1) is not discussed in the pages read. Since A7 and that
register are the same storage, it must read and write A7. `[UNDEF]`
(U-M-1)

## M2. Control register layouts

### M2.1 Status register

| bit | name | meaning |
| --- | --- | --- |
| 15 | T1 | Trace enable, bit 1 |
| 14 | T0 | Trace enable, bit 0 |
| 13 | S | 1 = supervisor level, 0 = user level |
| 12 | M | 1 = master state, 0 = interrupt state (only matters while S=1) |
| 11 | - | always 0 |
| 10-8 | I2-I0 | interrupt priority mask, 0 to 7 |
| 7-5 | - | always 0 |
| 4 | X | extend |
| 3 | N | negative |
| 2 | Z | zero |
| 1 | V | overflow |
| 0 | C | carry |

Bits 15-8 are the system byte; bits 7-0 are the user byte, the CCR.

Trace modes:

| T1 | T0 | mode |
| --- | --- | --- |
| 0 | 0 | no tracing |
| 1 | 0 | trace after every instruction |
| 0 | 1 | trace on change of program flow |
| 1 | 1 | undefined, reserved `[UNDEF]` (U-M-2) |

The details of tracing, of the interrupt mask comparison and of how
exception processing changes SR are in the exceptions part. In short:
an interrupt request at level L is taken when L > I2-I0, and level 7 is
taken regardless of the mask (on a transition to level 7).

Rules for SR as a whole:

- Every instruction that reads or writes SR or CCR as an operand treats
  it as a word (PRM 1-27).
- For the CCR instructions (MOVE to CCR, MOVE from CCR, ANDI/ORI/EORI to
  CCR, RTR) the upper byte reads as zero and is ignored on a write, at
  either privilege level.
- The unimplemented bits (11, 7, 6, 5) are shown as 0 in both manuals.
  That they read as 0 follows from the general rule for reserved
  control-register bits (PRM 1-27: they read as zero and are to be
  written as zero). What a write of 1 to them does is not stated.
  `[UNDEF]` (U-M-3)
- Only supervisor-level instructions can write the system byte. The
  instructions that can change S or M are MOVE to SR, ANDI to SR, EORI
  to SR, ORI to SR and RTE (UM 2-3); exception processing changes them
  too.

### M2.2 VBR

All 32 bits read and write. There is no alignment requirement stated
for the value. Reset value `$00000000`.

### M2.3 SFC and DFC

Bits 2-0 hold a function code value 0-7 (any value, including the
reserved ones and 7 = CPU space). Bits 31-3 read as 0 and are ignored
on a write (PRM 1-27). Accessed only with MOVEC (long transfer). Their
value after reset is not stated. `[UNDEF]` (U-M-4)

### M2.4 CACR (cache control register)

On the real chip the CACR controls a 64-entry direct-mapped instruction
cache (each entry: one long word of instruction stream, tag = address
bits 31-8 plus FC2, one valid bit, index = address bits 7-2). Data
accesses are never cached.

| bit | name | read | write |
| --- | --- | --- | --- |
| 31-4 | - | 0 | ignored |
| 3 | C | always 0 | writing 1 invalidates every cache entry; writing 0 does nothing |
| 2 | CE | always 0 | writing 1 invalidates the one entry whose index is CAAR bits 7-2, whatever E and F are; writing 0 does nothing |
| 1 | F | stored value | 1 = freeze: on a cache miss the entry is not replaced (hits are still served); 0 = a miss refills the entry |
| 0 | E | stored value | 1 = cache enabled; 0 = cache disabled. Disabling does not invalidate entries: if E is set again, entries that were valid are valid again |

So the register holds two bits of state. A MOVEC read returns
`$0000000x` with x = 0 to 3. Reset clears E and F (the reset flowchart
shows the whole register cleared, which is the same thing) and
invalidates all entries (UM 4-3, 6-4). The C and CE actions happen only
when a MOVEC to CACR writes a 1 into the bit.

The real chip also has a CDIS input pin that disables the cache
regardless of E; it is intended for emulators and is not part of the
programmer's model.

What this core must do, as architecture: store E and F, read them back,
read C, CE and bits 31-4 as zero, clear E and F at reset. The cache
*effects* are a design choice, because this core need not contain a
68020-style instruction cache and the instruction cache lives in the
external adapter. `[UNDEF]` (U-M-5)

### M2.5 CAAR (cache address register)

A 32-bit register accessed with MOVEC. Bits 7-2 are the index field
(they correspond to address bits A7-A2 and select the cache entry that
a CE write invalidates). Bits 31-8 and 1-0 are "reserved" (UM 4-4). The
UM does not say whether the reserved bits are stored and read back or
read as zero, and gives no reset value. The PRM's general rule
(reserved control-register bits read as zero) would make only bits 7-2
readable. `[UNDEF]` (U-M-6)

### M2.6 State after reset

From UM 6.1.1 (reset exception; full sequence in the exceptions part):

| item | value after reset |
| --- | --- |
| SR | T1=T0=0, S=1, M=0, I2-I0=7. The CCR bits are not mentioned `[UNDEF]` (U-M-7) |
| VBR | `$00000000` |
| CACR | E=0, F=0 (reads `$00000000`); all cache entries invalid |
| ISP | long word read from address `$00000000`, supervisor program space |
| PC | long word read from address `$00000004`, supervisor program space |
| D0-D7, A0-A6, USP, MSP, SFC, DFC, CAAR | not mentioned `[UNDEF]` (U-M-7) |

The RESET *instruction* changes no register.

## M3. Data formats

### M3.1 The formats

| format | size | signedness | where it can live |
| --- | --- | --- | --- |
| bit | 1 bit | - | Dn (bit number modulo 32) or one memory byte (bit number modulo 8) |
| bit field | 1 to 32 consecutive bits | signed or unsigned, by instruction | Dn or memory (up to 5 bytes touched) |
| packed BCD | 1 byte = 2 decimal digits | unsigned | Dn low byte or memory |
| unpacked BCD | 1 byte = 1 decimal digit in bits 3-0; bits 7-4 undefined/zone | unsigned | memory or register, only as PACK/UNPK operands |
| byte integer | 8 bits | either | Dn low byte, memory, immediate |
| word integer | 16 bits | either | Dn/An low word, memory, immediate |
| long-word integer | 32 bits | either | Dn/An, memory, immediate |
| quad-word integer | 64 bits | either | any two data registers (product of 32x32 multiply, dividend of 64/32 divide); never a single memory operand |

There is no instruction that moves a quad word as a unit. The 16-byte
block of MOVE16 is a 68040 format and does not exist on the 68020.

### M3.2 In data registers

- Byte = bits 7-0, word = bits 15-0, long = bits 31-0.
- A byte or word operation **reads only** the low 8 or 16 bits and
  **writes only** the low 8 or 16 bits. Bits 31-8 (byte) or 31-16 (word)
  of a destination data register keep their old value. (Instructions
  that are defined to produce a wider result, such as EXT, MOVEQ, the
  multiplies and divides, say so in their own entries.)
- Bit operand: bit number n selects bit (n modulo 32); bit 0 is the
  least significant bit.
- Bit field: offset 0 is bit 31 (the most significant bit) and offsets
  count towards bit 0, so a field with offset o and width w occupies
  register bits 31-o down to 31-o-w+1. If o + w > 32 the field wraps
  around from bit 0 to bit 31 of the same register. For a register the
  offset is used modulo 32 (the instruction entries give the exact
  field encodings).
- Quad word: the high 32 bits in one data register and the low 32 bits
  in another; the instruction names both, with no fixed pairing.
- Packed BCD: bits 7-4 = more significant digit, bits 3-0 = less
  significant digit. Unpacked BCD: digit in bits 3-0.

### M3.3 In address registers

- No byte operations exist on address registers.
- As a **source**, an address register supplies its low 16 bits (word
  operation) or all 32 bits (long operation).
- As a **destination**, an address register is always written in full:
  a word-size source is sign-extended to 32 bits first, and all 32 bits
  of the register are replaced. (This applies to MOVEA, ADDA, SUBA, and
  to the word forms of MOVEM-to-register, LEA etc. as given in their
  entries. CMPA likewise sign-extends a word source and compares 32
  bits.)

### M3.4 In memory

Memory is byte addressed and big-endian.

| operand at address N | byte at N | N+1 | N+2 | N+3 |
| --- | --- | --- | --- | --- |
| byte | bits 7-0 | | | |
| word | bits 15-8 | bits 7-0 | | |
| long word | bits 31-24 | bits 23-16 | bits 15-8 | bits 7-0 |

The address of an operand is the address of its most significant byte.
Address arithmetic is 32-bit; an operand may sit at any address
(alignment rules are in `addressing.md` section A9).

- Bit operand in memory: the operand is one byte (the "base byte") at
  the effective address; the bit number is taken modulo 8; bit 7 is the
  most significant bit of the byte. Only that one byte is read and
  written.
- Bit field in memory: defined by a base byte address, a signed 32-bit
  offset and a width 1-32. Offset 0 is bit 7 (the MSB) of the base
  byte, offset 7 is bit 0 of the base byte, offset 8 is bit 7 of the
  byte at base+1, and offset -1 is bit 0 of the byte at base-1. In
  general, with the offset as a signed number, the field starts in the
  byte at address base + floor(offset / 8), at bit 7 - (offset modulo
  8) of that byte, and runs towards higher addresses and lower bit
  numbers for `width` bits. A field can span up to 5 bytes. The offset
  range is -2^31 to 2^31-1. `[ERRATUM?]` (E-M-1: the PRM prints this
  range and the register bit-field description in garbled form.)
- Packed BCD in memory: one byte per two digits, more significant digit
  in bits 7-4. Multi-byte BCD numbers are handled a byte at a time by
  the program, most significant byte at the lowest address.
- Unpacked BCD in memory: one byte per digit, digit in bits 3-0; two
  consecutive bytes (the first holds the more significant digit) form
  the operand of PACK/UNPK.

### M3.5 The system stack

- A7 is the system stack pointer; it grows towards lower addresses.
  A push is "decrement A7, then write"; a pull is "read, then increment
  A7". A7 points at the most recently pushed item.
- Byte operands moved to or from the stack with `-(A7)` or `(A7)+`
  change A7 by **2**, not 1, so that A7 stays even (PRM 2-6, 2-7, 2-28).
  This applies to whichever stack pointer is active, and only to those
  two addressing modes with register 7. Where in the two-byte slot the
  byte goes is not spelled out in the pages read; by the definition of
  the modes it is at the address used for the access: the new A7 for
  `-(A7)` (the lower, even address, i.e. the high-order byte of the
  slot) and the old A7 for `(A7)+`. The other byte of the slot is not
  written. `[UNDEF]` (U-M-8)
- Nothing forces A7 to be even or long-word aligned. The manuals only
  recommend it for speed.
- Other address registers can serve as user stacks or queues with
  `-(An)` and `(An)+`; they step by exactly the operand size (1, 2
  or 4).

### M3.6 Instruction stream

Instructions are sequences of 16-bit words, most significant byte
first, and must start at an even address. An instruction is 1 to 11
words long. The layout is in `addressing.md` section A1.

## M4. Privilege levels

- S=1: supervisor level. Every instruction may execute. Bus accesses
  are supervisor accesses (function codes 5 and 6).
- S=0: user level. Privileged instructions take the privilege violation
  exception instead of executing. Bus accesses are user accesses
  (function codes 1 and 2).
- M selects between two supervisor stacks and has no effect on what may
  execute. With M=0 (interrupt state, the state after reset) the 68020
  behaves like the earlier family members that have one supervisor
  stack.

Privileged on the 68020 (details in the instruction part): ANDI to SR,
EORI to SR, ORI to SR, MOVE to SR, MOVE from SR, MOVE USP, MOVEC, MOVES,
RESET, RTE, STOP. (Coprocessor cpSAVE/cpRESTORE are privileged too but
coprocessor instructions are out of scope: they take the F-line trap.)

Changing level:

| change | how |
| --- | --- |
| user -> supervisor | Only by exception processing. It saves the old SR (with the old S and M) in the exception frame, then sets S. |
| master -> interrupt state | Exception processing for an **interrupt** additionally clears M (after saving the old value); the details, including the extra "throwaway" frame, are in the exceptions part. Other exceptions leave M unchanged. |
| supervisor -> user, or any change of M | MOVE to SR, ANDI to SR, EORI to SR, ORI to SR, or RTE loading a saved SR. |

After any instruction that writes SR, the following instruction words
are fetched with the new privilege level's function code (the real chip
flushes and refills its instruction pipe; UM 2-3). The new stack pointer
selection applies from the next use of A7.

All of exception processing runs at supervisor level: its stack
accesses use the active supervisor stack pointer and its bus accesses
are supervisor accesses.

## M5. Address spaces and function codes

Every bus access carries a 3-bit function code FC2-FC0:

| FC2 FC1 FC0 | value | address space |
| --- | --- | --- |
| 0 0 0 | 0 | reserved (Motorola) - never generated by normal execution |
| 0 0 1 | 1 | user data |
| 0 1 0 | 2 | user program |
| 0 1 1 | 3 | reserved (user definable) - never generated by normal execution |
| 1 0 0 | 4 | reserved (Motorola) - never generated by normal execution |
| 1 0 1 | 5 | supervisor data |
| 1 1 0 | 6 | supervisor program |
| 1 1 1 | 7 | CPU space |

So FC2 = S for ordinary accesses, FC1 = program, FC0 = data.

Which space an access uses:

| access | space |
| --- | --- |
| instruction words and extension words (so also immediate operands) | program, at the current privilege level |
| operands reached through the PC-relative addressing modes | program (reads only; see `addressing.md` A7) |
| all other operand reads and writes, stack pushes and pulls | data, at the current privilege level |
| exception stack frames, exception vector fetch | supervisor data (5) |
| reset vector (initial ISP and PC, addresses `$0` and `$4`) | supervisor program (6) |
| MOVES operand | whatever value is in SFC (read) or DFC (write), any of 0-7 |
| interrupt acknowledge, breakpoint acknowledge, coprocessor and module-call communication | CPU space (7) |

Only the reset vector has a fixed location. Everything else is
relocatable (the vector table through VBR).

### M5.1 CPU-space addresses

In a CPU-space access the address is not a memory address. Address bits
19-16 give the type of access (UM 5-44, 5-45):

| type (A19-A16) | use | address layout | resulting address |
| --- | --- | --- | --- |
| `0000` | breakpoint acknowledge (BKPT #n) | all bits 0 except A4-A2 = n | `$00000000` + 4n, i.e. `$00`,`$04`,...,`$1C` |
| `0001` | access-level control (CALLM/RTM, MMU) | A31-A20 = 0, A15-A7 = 0, A6-A0 = register | `$0001_00xx` - not used by this core |
| `0010` | coprocessor communication | A31-A20 = 0, A15-A13 = coprocessor id, A12-A5 = 0, A4-A0 = interface register | `$0002_xxxx` - not used by this core |
| `1111` | interrupt acknowledge | all bits 1 except A3-A1 = level being acknowledged; A0 = 1 | `$FFFFFFF1` + 2 x level, i.e. `$FFFFFFF3` (level 1) ... `$FFFFFFFF` (level 7) |

All other type values are reserved. The breakpoint acknowledge is a
word-size read; the interrupt acknowledge is a byte-size read that
returns a vector number (or is answered with "autovector"). Both cycles
and their outcomes are specified in the exceptions part.

`[ERRATUM?]` (E-M-2): for the coprocessor and access-level layouts the
UM's text (page 5-53) gives wider register fields (A5-A0 and A7-A0)
than its figure 5-31 (A4-A0 and A6-A0). Neither matters to this core,
which generates neither kind of cycle.

A supervisor program can also create accesses in any space, CPU space
included, with MOVES.

## M6. Condition codes

### M6.1 Meaning of the bits

| bit | general meaning |
| --- | --- |
| N | copy of the most significant bit of the result (at the operation size) |
| Z | 1 if the result is zero (at the operation size) |
| V | 1 if signed (two's complement) overflow occurred: the true result does not fit the operation size |
| C | carry out of the most significant bit for an addition; borrow for a subtraction; last bit shifted out for shifts |
| X | for arithmetic and shift operations a copy of C; unchanged by everything else. It is the carry input of ADDX, SUBX, NEGX, ABCD, SBCD, NBCD, ROXL, ROXR |

Each instruction entry states its own flag rules; the table below is
the family-wide scheme those rules follow.

### M6.2 Computation rules by operation class

Definitions: m = the most significant bit position of the operation
size (7, 15 or 31). `Sm` = bit m of the source operand, `Dm` = bit m of
the destination operand *before* the operation, `Rm` = bit m of the
result. "R = 0" means all bits m..0 of the result are zero. For
subtract and compare the operation is destination minus source. Flag
columns: `-` unchanged, `0` cleared, `1` set, `*` by the general
meaning in M6.1 (N = Rm, Z = (R = 0), X = C), `U` undefined, `?` by the
formula in the last column.

| operations | X | N | Z | V | C | formulas |
| --- | --- | --- | --- | --- | --- | --- |
| ADD, ADDI, ADDQ | * | * | * | ? | ? | V = (Sm & Dm & !Rm) \| (!Sm & !Dm & Rm); C = (Sm & Dm) \| (!Rm & Dm) \| (Sm & !Rm) |
| ADDX | * | * | ? | ? | ? | V, C as ADD (the X input is part of the sum); Z = Z_old & (R = 0) |
| SUB, SUBI, SUBQ | * | * | * | ? | ? | V = (!Sm & Dm & !Rm) \| (Sm & !Dm & Rm); C = (Sm & !Dm) \| (Rm & !Dm) \| (Sm & Rm) |
| SUBX | * | * | ? | ? | ? | V, C as SUB (X is subtracted too); Z = Z_old & (R = 0) |
| CMP, CMPA, CMPI, CMPM, CAS, CAS2 | - | * | * | ? | ? | V, C as SUB, on the internal result destination - source, which is not stored |
| NEG | * | * | * | ? | ? | V = Dm & Rm; C = Dm \| Rm (the same as SUB with destination 0 and the operand as source) |
| NEGX | * | * | ? | ? | ? | V = Dm & Rm; C = Dm \| Rm; Z = Z_old & (R = 0) |
| AND, ANDI, OR, ORI, EOR, EORI, NOT, MOVE, MOVEQ, CLR, EXT, EXTB, TST, TAS | - | * | * | 0 | 0 | for TAS and TST, N and Z describe the operand tested (TAS: before bit 7 is set) |
| MULS, MULU | - | * | * | ? | 0 | V = multiplication overflow (the instruction entry defines it per form) |
| DIVS, DIVU (and the long forms) | - | * | * | ? | 0 | V = division overflow (the instruction entry defines it, and what N and Z are then) |
| ABCD | * | U | ? | U | ? | C = decimal carry; Z = Z_old & (R = 0) |
| SBCD, NBCD | * | U | ? | U | ? | C = decimal borrow; Z = Z_old & (R = 0) |
| CHK | - | * | U | U | U | N as defined in the CHK entry |
| CHK2, CMP2 | - | U | ? | U | ? | Z = (R = LB) \| (R = UB); C = 1 if R is outside the bounds LB..UB (R = register value compared; see the instruction entry for signed/unsigned and for LB > UB) |
| BTST, BCHG, BSET, BCLR | - | - | ? | - | - | Z = NOT (the tested bit, before any change) |
| BFTST, BFCHG, BFSET, BFCLR | - | ? | ? | 0 | 0 | N = most significant bit of the field, Z = (field = 0), both before any change |
| BFEXTS, BFEXTU, BFFFO | - | ? | ? | 0 | 0 | N = most significant bit of the source field, Z = (source field = 0) |
| BFINS | - | ? | ? | 0 | 0 | N = most significant bit of the inserted value, Z = (inserted value = 0), i.e. of the low `width` bits of the source register |
| ASL, count r > 0 | * | * | * | ? | ? | C = last bit shifted out = D(m-r+1); V = 1 if the most significant bit changed at any time during the shift, i.e. bits Dm, D(m-1), ..., D(m-r) are not all equal |
| ASL, r = 0 | - | * | * | 0 | 0 | |
| LSL, r > 0 | * | * | * | 0 | ? | C = last bit shifted out = D(m-r+1) |
| LSL, r = 0 | - | * | * | 0 | 0 | |
| ASR, LSR, r > 0 | * | * | * | 0 | ? | C = last bit shifted out = D(r-1) |
| ASR, LSR, r = 0 | - | * | * | 0 | 0 | |
| ROXL, r > 0 | * | * | * | 0 | ? | C = last bit rotated out of the top (into X); X = C |
| ROXR, r > 0 | * | * | * | 0 | ? | C = last bit rotated out of the bottom (into X); X = C |
| ROXL, ROXR, r = 0 | - | * | * | 0 | ? | C = X |
| ROL, r > 0 | - | * | * | 0 | ? | C = last bit rotated out of the top = the new bit 0 |
| ROR, r > 0 | - | * | * | 0 | ? | C = last bit rotated out of the bottom = the new bit m |
| ROL, ROR, r = 0 | - | * | * | 0 | 0 | |

Notes:

- "Z = Z_old & (R = 0)" means the instruction can only clear Z, never
  set it. This lets a multi-precision sequence end with Z describing
  the whole number.
- The bit positions D(m-r+1) and D(r-1) in the shift rows are valid as
  written only for counts up to the operand size; the shift and rotate
  entries in the instruction part define counts up to 63.
- Instructions not listed (MOVEA, ADDA, SUBA, LEA, PEA, EXG, MOVEM,
  MOVEP, LINK, UNLK, branches, jumps, Scc, DBcc, NOP, PACK, UNPK, SWAP
  excepted - see their entries) either leave all flags unchanged or
  have their own rule in the instruction part.
- `[ERRATUM?]` (E-M-3): the PRM's table 3-18 has several misprints (the
  ASL overflow formula, the CHK2/CMP2 carry
  formula, the BFEXT zero formula, a row labelled "LSR (r = 0)" where
  LSL is meant, and "DUVU"). The table above gives the consistent
  reading; see the last section.

### M6.3 The sixteen conditional tests

Used by Bcc, DBcc, Scc and TRAPcc. The 4-bit code sits in bits 11-8 of
the opcode word of all four.

| code | bits | name | true when | typical use |
| --- | --- | --- | --- | --- |
| 0 | `0000` | T | always | (not available in Bcc: that encoding is BRA) |
| 1 | `0001` | F | never | (not available in Bcc: that encoding is BSR) |
| 2 | `0010` | HI | !C & !Z | unsigned higher |
| 3 | `0011` | LS | C \| Z | unsigned lower or same |
| 4 | `0100` | CC (also written HS) | !C | carry clear, unsigned higher or same |
| 5 | `0101` | CS (also written LO) | C | carry set, unsigned lower |
| 6 | `0110` | NE | !Z | not equal |
| 7 | `0111` | EQ | Z | equal |
| 8 | `1000` | VC | !V | overflow clear |
| 9 | `1001` | VS | V | overflow set |
| 10 | `1010` | PL | !N | plus |
| 11 | `1011` | MI | N | minus |
| 12 | `1100` | GE | (N & V) \| (!N & !V), i.e. N = V | signed greater or equal |
| 13 | `1101` | LT | (N & !V) \| (!N & V), i.e. N != V | signed less |
| 14 | `1110` | GT | !Z & (N = V) | signed greater |
| 15 | `1111` | LE | Z \| (N != V) | signed less or equal |

Each odd code is the complement of the even code before it, so a
decoder needs eight tests and bit 8 of the opcode as an inversion.
X never takes part in a test.

`[ERRATUM?]` (E-M-4): the PRM's table 3-19 prints the tests for CC, NE,
VC and PL without their inversion bars and labels code 4 "CC(HI)"; the
table above is the intended one.

## M7. The integer instruction set of the 68020 (summary)

One line each; the full definitions are in the instruction part files.
"(P)" marks privileged instructions.

| group | instruction | purpose |
| --- | --- | --- |
| Data movement | MOVE | copy a byte, word or long operand, setting flags |
| | MOVEA | copy a word or long operand into an address register |
| | MOVEQ | load a sign-extended 8-bit constant into a data register |
| | MOVEM | save or restore a set of registers to or from memory |
| | MOVEP | transfer a word or long to or from alternate memory bytes |
| | EXG | exchange two 32-bit registers |
| | LEA | load an effective address into an address register |
| | PEA | push an effective address |
| | LINK | push a frame pointer and allocate stack space |
| | UNLK | undo LINK |
| | MOVE from CCR, MOVE to CCR | read or write the condition codes |
| Integer arithmetic | ADD, ADDA, ADDI, ADDQ | add |
| | SUB, SUBA, SUBI, SUBQ | subtract |
| | ADDX, SUBX | add or subtract with the X flag (multi-precision) |
| | NEG, NEGX | negate, negate with X |
| | CLR | write zero |
| | CMP, CMPA, CMPI, CMPM | compare (subtract without storing) |
| | CMP2 | compare a register against a pair of bounds |
| | TST | compare with zero |
| | EXT, EXTB | sign-extend byte to word, word to long, byte to long |
| | MULS, MULU | multiply: 16x16->32, 32x32->32, 32x32->64 |
| | DIVS, DIVU, DIVSL, DIVUL | divide: 32/16, 32/32, 64/32, with remainder |
| Logical | AND, ANDI, OR, ORI, EOR, EORI, NOT | bitwise operations |
| Shift and rotate | ASL, ASR | arithmetic shifts |
| | LSL, LSR | logical shifts |
| | ROL, ROR | rotates |
| | ROXL, ROXR | rotates through X |
| | SWAP | exchange the two halves of a data register |
| Bit manipulation | BTST, BSET, BCLR, BCHG | test one bit, then leave, set, clear or invert it |
| Bit field | BFTST, BFSET, BFCLR, BFCHG | test a field, then leave, set, clear or invert it |
| | BFEXTS, BFEXTU | extract a field signed or unsigned into a data register |
| | BFINS | insert a register's low bits into a field |
| | BFFFO | find the first 1 bit in a field |
| Binary-coded decimal | ABCD, SBCD, NBCD | add, subtract, negate packed decimal with X |
| | PACK, UNPK | convert between unpacked and packed decimal |
| Program control | Bcc, BRA, BSR | relative branch: conditional, always, to subroutine (8-, 16- or 32-bit displacement) |
| | DBcc | test condition, decrement a counter and branch |
| | Scc | set a byte to `$FF` or `$00` by condition |
| | JMP, JSR | jump, jump to subroutine |
| | RTS, RTR, RTD | return; return and restore CCR; return and discard parameters |
| | NOP | no operation |
| System control | TRAP, TRAPV, TRAPcc | trap always, on overflow, on condition |
| | CHK, CHK2 | bounds check, trapping when out of bounds |
| | ILLEGAL | take the illegal instruction exception |
| | BKPT | breakpoint acknowledge cycle |
| | ANDI to CCR, ORI to CCR, EORI to CCR | modify the condition codes |
| | ANDI to SR, ORI to SR, EORI to SR (P) | modify the status register |
| | MOVE to SR, MOVE from SR (P) | write or read the status register |
| | MOVE USP (P) | read or write the user stack pointer |
| | MOVEC (P) | read or write a control register |
| | MOVES (P) | move to or from the address space named by DFC or SFC |
| | RESET (P) | assert the reset output |
| | STOP (P) | load SR and wait for an interrupt or reset |
| | RTE (P) | return from exception |
| Multiprocessor | TAS | test a byte and set its bit 7 in one indivisible read-modify-write |
| | CAS, CAS2 | compare and swap, on one or two operands, indivisibly |
| Out of scope | CALLM, RTM | module call and return: not implemented by this core (trap; see `SPEC.md`) |
| | cpGEN, cpBcc, cpDBcc, cpScc, cpTRAPcc, cpSAVE, cpRESTORE | coprocessor instructions (all of line F): take the F-line exception |

Note that on the 68020 MOVE from SR is privileged (unlike the 68000),
and MOVE from CCR is the unprivileged way to read the flags.

## Undefined or unclear points

Undefined or left open:

1. **U-M-1** MOVEC to/from the active supervisor stack pointer. Not
   discussed (PRM 6-22, 6-23; UM 1-4). *Suggestion:* MOVEC of ISP while
   M=0, or of MSP while M=1, reads and writes A7 itself, and MOVEC of
   USP always accesses the USP register (A7 can never be USP in
   supervisor mode).
2. **U-M-2** Trace mode T1=1, T0=1 is "undefined" (PRM 1-11, figure
   1-8). The two bits can be written and read back as 11.
   *Suggestion:* decide in the exceptions part; the simplest rule is
   that T1 dominates (trace every instruction).
3. **U-M-3** Writes of 1 to SR bits 11, 7, 6, 5. Both manuals show the
   bits as 0 but do not say what a write does (PRM 1-11, 1-27; UM 1-7).
   This matters for MOVE to SR/CCR, ORI/EORI, RTE and RTR.
   *Suggestion:* the bits do not exist: always read 0, writes ignored.
   The S2 oracles should confirm.
4. **U-M-4** Reset values of SFC and DFC (not stated; UM 6-4 lists what
   reset initialises and they are not in the list). *Suggestion:*
   clear them to 0 in hardware so simulation is deterministic;
   software must not rely on it.
5. **U-M-5** What the CACR bits do in a core without the 68020's
   internal cache (UM 4-3, 4-4 describe the real chip only).
   *Suggestion:* keep E and F as two readable/writable state bits with
   the reset value 0 and present them, together with one-clock pulses
   for "C written as 1" and "CE written as 1" and the CAAR index, on
   the memory interface so the external instruction cache can honour
   them or ignore them; C and CE always read 0.
6. **U-M-6** CAAR: whether bits 31-8 and 1-0 are stored, and its reset
   value (UM 4-4 calls them reserved; PRM 1-27 says reserved bits read
   as zero). *Suggestion:* decide with the S2 oracles. Storing all 32
   bits is the safe superset for software that saves and restores the
   register; storing only bits 7-2 is the literal reading and is
   cheaper.
7. **U-M-7** Reset values of the CCR bits, D0-D7, A0-A6, USP, MSP,
   CAAR (not stated; UM 6-4). *Suggestion:* leave them without a
   hardware reset where that saves logic, except give simulation a
   defined start (zero); nothing may depend on them.
8. **U-M-8** Position of a byte in the 2-byte slot of a byte push/pull
   on A7 (PRM 2-6, 2-7, 2-28 give only the step of 2). *Suggestion:*
   as described in M3.5: the byte is accessed at the lower (even)
   address of the slot, and the odd byte is neither read nor written.

Misprints and contradictions:

1. **E-M-1** PRM 1-25 and 1-28: the description of bit fields in data
   registers is garbled (it says the address of the field's MSB is
   zero and the LSB is "the width of the register minus one (the
   offset)"), and the offset range of a memory bit field is printed as
   "2 - 31 to 231 - 1". Reading adopted: register offset 0 = bit 31;
   memory offsets -2^31 to 2^31-1. This agrees with PRM figures 1-18
   and 1-21.
2. **E-M-2** UM 5-45 (figure 5-31) versus UM 5-53 (text): width of the
   register-select field of coprocessor and access-level CPU-space
   addresses. Figure: A4-A0 and A6-A0; text: A5-A0 and A7-A0. No
   effect on this core.
3. **E-M-3** PRM 3-18, 3-19 (table 3-18): (a) the r = 0 rows that follow the
   "LSL, ROXL" row are mislabelled, see (e); (b)
   the ASL overflow formula is typographically broken: adopted reading
   "V = 1 if the sign bit changed at any time during the shift"; (c)
   the CHK2/CMP2 carry formula has unbalanced brackets and a stray
   "IR": adopted reading "C = R out of bounds", with the exact
   comparison left to the instruction entry; (d) the BFEXTS/BFEXTU/BFFFO
   zero formula lacks the inversion bar on its first term: adopted
   reading Z = (field = 0); (e) the row "LSR (r = 0)" directly under
   "LSL, ROXL" must be "LSL (r = 0)", since "ASR, LSR (r = 0)" appears
   again further down; (f) "DIVS, DUVU" is DIVS, DIVU; (g) the table
   gives MULS/MULU/DIVS/DIVU N and Z as "general" even on overflow,
   which the instruction entries qualify.
4. **E-M-4** PRM 3-19 (table 3-19): the tests printed for CC, NE, VC
   and PL are identical to those for CS, EQ, VS and MI (inversion bars
   lost), and code `0100` is labelled "CC(HI)" although HI is code
   `0010`; the usual alternative name for CC is HS. Adopted: CC = !C,
   NE = !Z, VC = !V, PL = !N.
5. **E-M-5** PRM 1-3 says the PC holds the address of the instruction
   being executed; UM 1-4 says the address of the next instruction.
   Neither is usable as a definition. Adopted: this spec never relies
   on "the PC" in the abstract; each use (PC-relative addressing,
   return addresses, exception frames) states the exact value.

General-knowledge statements in this file: none are relied on. The
alternative names HS and LO for CC and CS in M6.3 are the only item
not taken from the manual pages read (LO is printed there; HS is
`[GK]`).
