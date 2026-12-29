# Clara68k: specification: the 68020 this core must be

This is the specification for the clean-room core (session S1 of
`docs/PLAN.md`). It says **what** a 68020 does, as the Motorola manuals
define it, so that a hardware designer can build the core without the
manuals open. It says nothing about **how** to build it: organisation,
pipeline, clocks per instruction and the memory interface are the
designer's (S3 and later).

## 1. Sources and method

- The only sources are the two Motorola manuals named in `CLAUDE.md`:
  the MC68020 User's Manual ("UM") and the M68000 Family Programmer's
  Reference Manual ("PRM"). Every statement is restated in this
  project's own words and tables; no manual text or figure is copied.
- No other 68k implementation, emulator or HDL core was read for this
  specification. The test oracles were not run or read (that is S2).
- A few statements come from general knowledge of the documented
  family behaviour, not from the pages read. Each is marked `[GK]` where
  it stands. A designer should treat a `[GK]` statement as a hypothesis
  for the S2 oracles to confirm.
- Page references are to the manuals' printed page numbers (for example
  "UM 6-9", "PRM 4-67").

## 2. The parts

| file | tag | contents |
| --- | --- | --- |
| [`spec/model.md`](spec/model.md) | M | Registers; SR, VBR, SFC, DFC, CACR, CAAR layouts and reset state; which stack pointer A7 is; data formats in registers and memory; the stack; privilege levels; function codes and CPU-space addresses; the condition-code rules per operation class; the sixteen conditional tests; a summary of the instruction set. |
| [`spec/addressing.md`](spec/addressing.md) | A | Every effective addressing mode: encodings, brief and full extension words (all sixteen index/indirect selections), address formulas, sign extension, the PC value for PC-relative modes, immediates, instruction length, address space per access, the mode categories, alignment. |
| [`spec/instr-1.md`](spec/instr-1.md) | I1 | Instructions ABCD to CMP2 (arithmetic, logic, shifts ASL/ASR, branches, bit and bit-field instructions, BKPT, CALLM, CAS/CAS2, CHK/CHK2, CLR, compares) and the coprocessor instruction encodings. |
| [`spec/instr-2.md`](spec/instr-2.md) | I2 | Instructions DBcc to PEA (divide and multiply in all forms, EOR, EXG, EXT, ILLEGAL, JMP, JSR, LEA, LINK, LSL/LSR, the MOVE family, MOVEM, MOVEP, MOVEQ, NBCD, NEG, NEGX, NOP, NOT, OR, PACK, PEA). |
| [`spec/instr-3.md`](spec/instr-3.md) | I3 | Instructions ROL to UNPK (rotates, RTD, RTM, RTR, RTS, SBCD, Scc, the subtracts, SWAP, TAS, TRAP, TRAPcc, TRAPV, TST, UNLK, UNPK) and the privileged instructions (ANDI/EORI/ORI to SR, MOVE to/from SR, MOVE USP, MOVEC, MOVES, RESET, RTE, STOP), plus a table of the supervisor instructions of other family members. |
| [`spec/exceptions.md`](spec/exceptions.md) | X | Processing states; the exception sequence; the vector table with frame format and stacked PC per vector; every exception in detail; trace; interrupts; priorities; all stack frame formats and the special status word; RTE; what the memory interface must support (function codes, misaligned operands, read-modify-write, bus error, double bus fault, reset); privilege and stack pointer switching. |
| [`spec/opmap.md`](spec/opmap.md) | O | The complete first-word decode map by line, with the constraints that separate overlapping patterns; what is illegal; encodings of other family members; extension-word layouts; counts of legal and illegal first words per line for checking a decoder; an index of all instructions. |

How to use them: `opmap.md` answers "what is this opcode word";
the instruction files answer "what does it do"; `addressing.md` and
`model.md` define the terms the instruction entries use; `exceptions.md`
covers everything that leaves normal sequential execution.

The instruction files and the opcode map were written independently
(from PRM section 4 and section 6 on one side, PRM section 8 and
appendix A on the other). The two were then compared mechanically:
every first-word pattern of the 117 `ENC:` lines in the instruction
files outside line `$F` agrees with a row of the opcode map (same fixed
bits, or one nested in the other where a file gives a family in one
line). The opcode map's rows were also enumerated over all 65,536
first words and no word is claimed by two rows.

## 3. Notation used in every part

- Hex is written `$1F`. Bit 0 is the least significant bit.
- An opcode word is sixteen characters in groups of four, bit 15 first:
  `0`/`1` are fixed bits, letters are fields. First words are prefixed
  `ENC:`, following words `EXT1:`, `EXT2:`.
- The effective-address field is `mmm` (mode, bits 5-3) and `rrr`
  (register, bits 2-0). Modes are named by these tokens:

  | token | mode | mode/register bits |
  | --- | --- | --- |
  | `Dn` | data register direct | 000/n |
  | `An` | address register direct | 001/n |
  | `(An)` | address register indirect | 010/n |
  | `(An)+` | postincrement | 011/n |
  | `-(An)` | predecrement | 100/n |
  | `d16An` | (d16,An) | 101/n |
  | `idxAn` | every mode with mode bits 110: brief format and all full-format forms, memory indirect included | 110/n |
  | `absW` | (xxx).W | 111/000 |
  | `absL` | (xxx).L | 111/001 |
  | `d16PC` | (d16,PC) | 111/010 |
  | `idxPC` | every mode with 111/011: brief and full-format PC forms | 111/011 |
  | `imm` | #data | 111/100 |

- Flags are given per instruction as X N Z V C, each `-` unchanged, `0`
  cleared, `1` set, `*` set by the stated rule, `U` undefined.
- Marks: `[UNDEF]` the manual defines no behaviour or is silent;
  `[ERRATUM?]` the manuals disagree or a page is misprinted (both
  readings and the one adopted are given); `[GK]` general knowledge, not
  from the pages read. Each part ends with a numbered list of its marks,
  with ids `U-<tag>-<n>` (and `E-<tag>-<n>` in two parts).

## 4. Scope

In scope: the complete MC68020 integer user and supervisor
architecture as the parts above describe it.

Out of scope, by the owner's requirements, with the behaviour the core
must show instead:

| item | what the core does |
| --- | --- |
| Coprocessor interface | None. No CPU-space coprocessor cycles. Line-F words trap (decision D-2). Vectors 13 and 48-58 and frame format `$9` are never produced. This describes the core as built. Since 16 December 2026 the interface and an FPU as a 68882 are in scope for row A10 of `PLAN.md`: `docs/FPU_SPEC.md` is its specification, and its section 5 says what will change here, in D-2 and in D-30 when the FPU is built. |
| CALLM, RTM | Valid on a real MC68020; not implemented here. They trap (decision D-1). |
| Cycle-exact timing | Not reproduced. Clocks per instruction, the order of bus cycles inside an instruction where the manual does not fix it, prefetch depth and the length of the RESET output pulse are design choices. |
| The 68020's internal 256-byte instruction cache | Not required. CACR and CAAR exist as registers (decision D-9). |
| Bus arbitration, dynamic bus sizing, DSACK/HALT/retry signalling, electrical behaviour | Belong to the adapter and the memory interface (`docs/INTERFACE.md`, a later session), not the core. `exceptions.md` section 7 records the architectural facts the interface must still carry. |
| Instructions of other family members (MOVE16, CINV, CPUSH, the 68030/68851 MMU set, CPU32's TBL/LPSTOP/BGND, the 68040's MOVEC registers) | Decoded as the opcode map says a 68020 decodes them: illegal instruction or line F. |

## 5. Decisions on points the manual leaves open

The parts mark well over a hundred places as `[UNDEF]` or `[ERRATUM?]`,
often the same question seen from two files, and usually offer a suggestion. This
section turns them into project rules. **Where a suggestion in a part
file differs from a decision here, this section wins.**

Each decision has a status:

- **fixed**: follows from the owner's requirements or from the manual
  read as a whole; not expected to change.
- **provisional**: a reasoned default. S2 compares it against the
  oracles and logs the outcome; S3 or S4 may then change it, recording
  why in this section.
- **design**: left to the architecture session (S3), which records its
  choice in `docs/ARCH.md` and here.

### 5.1 Decoding and traps

| id | decision | status | covers |
| --- | --- | --- | --- |
| D-1 | CALLM (`0000 0110 11mm mrrr` with a control EA) and RTM (`0000 0110 1100 drrr`) take the illegal instruction exception, vector 4, frame `$0`, stacked PC = the instruction. No extension word is fetched. | fixed | U-I1-13, U-I3-2, U-O-3 |
| D-2 | Every first word in line `$F` takes the line-F exception, vector 11, frame `$0`, stacked PC = the instruction, in both privilege levels and for every coprocessor number including 000. One exception: a cpSAVE or cpRESTORE pattern (bits 8-6 = `100` or `101`, a valid EA for that instruction, coprocessor number not 000) executed with S = 0 takes the privilege violation, vector 8, because the manual has the 68020 check privilege before it looks for the coprocessor. **As built (S-final):** the cpSAVE and cpRESTORE exception is implemented, and for every coprocessor number including 000 (WinUAE's cputest data has vector 8 for numbers 0 and 2 to 7; number 1 is not in the data and follows the same rule). The allowed modes are: cpSAVE (An), -(An), (d16,An), (d8,An,Xn), absolute short and long; cpRESTORE (An), (An)+, (d16,An), (d8,An,Xn), absolute short and long, and the two PC-relative modes. In supervisor state these words take vector 11 like every other line-F word. **With the FPU** (build option `CR68020_FPU`, row A10 of `PLAN.md`): coprocessor number 1 runs on the FPU; what is not built there still takes vector 11. Every other number is as above. | provisional | U-I1-14, U-I3-21, U-O-1, U-O-2, U-X-7, U-X-8 |
| D-3 | Every first word in line `$A` takes vector 10. Every first word in the other lines that `opmap.md` does not claim takes vector 4. This includes a valid instruction pattern with an EA mode it does not allow, and byte-size forms on address registers. | fixed | U-I3-7, U-O-6, U-I3-17 |
| D-4 | Order of checks: (1) the first word alone decides illegal / line A / line F; (2) if the first word is a valid privileged instruction and S = 0, privilege violation, before any extension word is examined (so MOVEC with an unknown register code in user mode is vector 8); (3) MOVEC in supervisor mode with a register code the 68020 does not have is vector 4. | provisional | U-X-9, U-O-5, U-I3-13 |
| D-5 | Bits the manual draws as zero in an instruction's own extension word (bit-field word, long multiply/divide word, CAS/CAS2, CHK2/CMP2, MOVES, the bit-number word, the upper byte of byte immediates and of the CCR immediates) are ignored. They never cause an exception. | provisional | U-I1-1, U-I1-7, U-I1-10, U-I2-1, U-I2-8, U-I3-16, U-O-4, U-A-5, U-X-6 |
| D-6 | Reserved full-format effective-address encodings (BD size 00, bit 3 set, the reserved index/indirect selections) do not trap. Until S2 reports what the oracles do, decode them leniently as `addressing.md` U-A-3 option (ii) describes. S4c built it this way (BD size 00 as no displacement, bit 3 ignored, I/IS 100 as no indirection, index suppress with 1xx as 0xx); no oracle record holds a reserved encoding, so it is untested. | provisional | U-A-3 |
| D-7 | BKPT takes the illegal instruction exception (vector 4) directly, as the real chip does when the breakpoint acknowledge cycle ends in a bus error. S3 may instead expose the acknowledge cycle on the memory interface; if so, `exceptions.md` 3.12 is the behaviour to implement. | design | U-I1-12, U-X-17 |

### 5.2 Registers

| id | decision | status | covers |
| --- | --- | --- | --- |
| D-8 | SR bits 11, 7, 6 and 5 do not exist: they read as 0 and writes to them (MOVE to SR/CCR, the immediate-to-SR/CCR instructions, RTE, RTR, STOP) are ignored. SFC and DFC are 3 bits; MOVEC reads them zero-extended. | provisional | U-M-3, U-X-23 |
| D-9 | CACR: bits E (0) and F (1) are stored and read back; C (2) and CE (3) always read 0; all other bits read 0. Writing C or CE as 1 has no effect inside the core beyond what S3 chooses to present on the memory interface for an external instruction cache. CAAR: S3 chooses between storing all 32 bits and storing bits 7-2 only, after S2 reports the oracles. Reset clears CACR. | design | U-M-5, U-M-6, U-X-2 |
| D-10 | T1 = 1 with T0 = 1 behaves as T1 = 1, T0 = 0 (trace every instruction). Both bits are stored and read back as written. | provisional | U-M-2, U-X-10 |
| D-11 | MOVEC to or from the stack pointer that is currently A7 (ISP with M = 0, MSP with M = 1) accesses A7 itself. USP is always a separate register in supervisor mode. | provisional | U-M-1 |
| D-12 | Reset loads ISP and PC from vectors 0 and 1, sets the system byte of SR to `$27` (T1 = T0 = 0, S = 1, M = 0, interrupt mask 7), clears VBR and CACR. Everything else (D0-D7, A0-A6, USP, MSP, SFC, DFC, CAAR, the condition codes) is not defined by the manual; software must not rely on it. The RTL may give them any reset value or none; simulation starts them at zero. | fixed | U-M-4, U-M-7, U-X-3 |

### 5.3 Operand evaluation

| id | decision | status | covers |
| --- | --- | --- | --- |
| D-13 | All address arithmetic is 32-bit and wraps modulo 2^32. | provisional | U-A-1 |
| D-14 | An instruction with a source and a destination operand evaluates the source completely first, including its postincrement or predecrement, then the destination. This holds for MOVE and for the two-memory-operand forms (ABCD, SBCD, ADDX, SUBX, CMPM, PACK, UNPK): the destination sees the register as the source left it. | provisional | U-A-2, U-I1-4, U-I2-11, U-I2-20, U-I3-5 |
| D-15 | For PC-relative modes the PC value is the address of the effective address's own first extension word, also when instruction-specific words or an immediate come before it. | provisional | U-A-4 |
| D-16 | JSR, PEA, LINK and UNLK that involve A7 follow the operation order written in their entries literally (effective address formed before the push; `LINK A7` pushes the already decremented value; `UNLK A7` ends with A7 = the long read, with no 4 added: changed in S4a from "the long read + 4", because the oracle and the S2 model both give the long read, and U-I3-9 asked for the oracle to settle it). `MOVE to SR` with an A7-based source updates the stack pointer that was active before the write. **S-final:** `LINK A7` stores the value A7 had before the instruction (not the decremented one): WinUAE's cputest data has it so, the manual does not address the case, and the core, the model and the reference follow the data. Musashi stores the decremented value (tag `link-a7-pushes-decremented`). | provisional (the UNLK part confirmed against Musashi in S4a) | U-I2-9, U-I2-10, U-I3-9, U-I3-12 |
| D-17 | A byte push or pop on A7 moves A7 by 2 and accesses the byte at the lower (even) address of the pair. **S-final:** the two bytes of the unpacked side of PACK and UNPK are the exception, see D-26. | provisional | U-M-8 |
| D-18 | Bit fields in a data register use the offset modulo 32 and wrap around within the register. The value BFFFO adds to the bit position for a register offset outside 0-31 is left for S2. As built (S4d): for a data register BFFFO adds the offset modulo 32, for memory the whole 32-bit offset; a memory field is read and written in the bytes that hold it and no others (1 to 4 bytes in one access, a fifth on its own). **S-final:** BFFFO adds the whole 32-bit offset for a data register too (the field itself still uses the offset modulo 32): WinUAE's cputest data has it so; Musashi uses the offset modulo 32 (tag `bfffo-register-offset-mod-32`). | provisional | U-I1-9 |
| D-19 | No read before the write of Scc, CLR and MOVE from SR to memory. On CAS/CAS2 mismatch nothing is written. TAS does not write if its read faulted. | provisional | U-I3-6, U-I3-8 |
| D-20 | MOVEM with an empty mask transfers nothing and leaves the address register unchanged. MOVEP word to a data register leaves bits 31-16. `MOVES An,(An)+` and `MOVES An,-(An)` with the same register store the updated value, as the manual reports for the 68020. MOVES memory-indirect pointer fetches use normal supervisor data space; only the operand access uses SFC or DFC. | provisional | U-I2-12, U-I2-14, U-I3-14, U-I3-15 |
| D-21 | Address space of indirect accesses: the pointer fetch of an An-based memory-indirect mode is a data-space read; PC-based modes read from program space, the final operand of the PC memory-indirect modes included. | provisional | U-A-6 |

### 5.4 Undefined results and flags

These are results the manual explicitly calls undefined, or does not
give. The core may produce anything deterministic. The rule for the
project: **pick the cheapest logic unless an oracle value is free to
match**, and have the S2 harness either mask these bits or compare them
against the oracle knowingly. S3/S4 record the value chosen for each in
this table.

| id | undefined item | status | covers |
| --- | --- | --- | --- |
| D-22 | ABCD, SBCD, NBCD: flags N and V; result and flags when a digit is above 9. **As built (S-final, from WinUAE's cputest data):** V is cleared; N is the most significant bit of the result; C and X are the decimal carry or borrow, and for a subtraction also the borrow out of the byte when the low-digit correction (minus 6) passes below zero, which only operands that are not decimal can cause. The result byte for such operands is the binary result with the corrections applied. | design | U-I1-2, U-I1-3, U-I2-17, U-I2-18, U-I3-3, U-I3-4 |
| D-23 | CHK: Z, V, C always; N when in bounds. CHK2/CMP2: N and V; the comparison when the bounds are ordered for neither the signed nor the unsigned reading (the CHK2 entry gives a modular rule marked `[GK]`). As built (S4d): the modular rule, on 32 bits after sign extension; N and V take whatever the last subtraction leaves. | design | U-I1-5, U-I1-6 |
| D-24 | DIVU/DIVS, all forms: N and Z on overflow (V = 1, C = 0, operands unchanged); N, Z, V in the SR stacked by the divide-by-zero trap (C = 0). The remainder of every signed form has the sign of the dividend. 64-bit dividend with Dr = Dq: both halves are that register, the quotient is stored. As built (S4d): Dr is written first, then Dq; on overflow N and Z are those of an intermediate value; the 32-bit signed form of $80000000 / -1 is an overflow. | design | U-I2-3, U-I2-4, U-I2-5, U-I2-6 |
| D-25 | MULU.L/MULS.L: N and Z when the 32-bit form overflows (default: from the stored 32 bits); register contents when Dh = Dl in the 64-bit form. As built (S4d): N and Z from the stored 32 bits; with Dh = Dl the register ends with the low half. **S-final:** with Dh = Dl the register ends with the high half (the low half is written first): WinUAE's cputest data has it so. | design | U-I2-15, U-I2-16 |
| D-26 | CAS2 with overlapping operands; PACK/UNPK byte order and the A7 cases (defaults in U-I2-19, U-I2-20, U-I3-10). As built (S4d): CAS2 reads (Rn1) then (Rn2); when both compares hold it writes (Rn1) then (Rn2), so the second wins where they overlap; when one fails Dc1 and then Dc2 are loaded, so the second operand wins when they are one register. PACK and UNPK take the byte at the higher address as the less significant; A7 moves by 2 for each byte. **S-final:** in PACK -(Ay),-(Ax) the two source bytes, and in UNPK the two destination bytes, move the register by 1 each, also when it is A7 (2 in all, a word); the single byte on the packed side follows D-17 (A7 moves by 2). WinUAE's cputest data has it so; Musashi moves A7 by 2 for every byte (tag `pack-unpk-a7-steps-two`). | design | U-I1-11, U-I2-19, U-I3-10 |

### 5.5 Exceptions

| id | decision | status | covers |
| --- | --- | --- | --- |
| D-27 | Adopted readings where the UM contradicts itself: a traced instruction that traps is followed by the trace exception immediately after the trap's own exception processing; the format error pushes frame `$0`; the throwaway frame's SR image is the SR copy with S forced to 1 as the text says; the version word of the long frame is at `+$36`; a double bus fault is a bus or address error during the exception processing of a bus error, address error or reset. STOP is traced when T1 = 1. **S-final:** WinUAE's cputest data confirms the trace exception directly after the exception processing of TRAP, TRAPV, TRAPcc, CHK, CHK2 and the zero divide. It has **no** trace exception after a format error; the core, the model and the reference follow the data there (an RTE that takes the format error has not completed). | provisional | U-X-12, U-X-13, U-X-14, U-X-16, U-X-19, U-X-25, U-I3-20 |
| D-28 | Address error occurs only for an odd instruction address (a taken branch, jump, return or exception vector). It uses a bus fault frame (`$A` or `$B`) as the manual states. The exact stacked PC, the frame chosen, the recorded address and whether the transferring instruction's side effects (pushed return address, updated SP) are complete are not in the manual: S2 establishes them from the oracles. An untaken branch to an odd target raises nothing. **As built (S4e):** frame `$A`; the stacked PC and the fault address field are the odd target; the transferring instruction is complete (return address pushed, stack popped, SR loaded); the status word is `$3000` (RC and RB). A trace or interrupt due at the same boundary is processed first and stacks the odd address; the address error follows when its handler returns there. Musashi does not model it (its reference records show the trace frame with the odd address, which the core matches). **S-final:** WinUAE's cputest data (sets AE, ODDSTK, ODDEXC, ODDIRQ) shows the 68020 taking the address error inside the transferring instruction: frame `$B`; a stacked PC that depends on the instruction (the instruction's address for Bcc, BSR, RTS and RTE, that address + 2 for JMP and RTR, the odd target for JSR and a taken DBcc, four times the vector number for an odd exception vector); no return address written by JSR and BSR (A7 is lowered); no trace exception; and an address error also for a DBcc that falls through with its counter expired. The manual allows either frame and defines none of the rest, so the core keeps the behaviour above (frame `$A` at the boundary). One thing was changed: after an exception with an odd vector the address error's frame holds the SR that the exception's processing left (S set, T clear, the new interrupt mask), not the SR from before it, so that an interrupt with an odd vector is not taken a second time (which ended in a halt). `docs/REPORT.md` lists the differences that remain. **S-polish: the core now does what the 68020 does**, as that data shows it (`docs/ARCH.md` section 17): the address error is taken inside the transferring instruction with frame `$B` (status word `$3000`, fault address = the odd target), no trace exception follows, and a pending interrupt waits for the handler. Stacked PC: the instruction's own address for Bcc, BRA, BSR, RTS and RTE (and, by analogy and untested, RTD); that address + 2 for JMP (An), d16(An), absolute and d16(PC) and for RTR; that address + 6 for JMP with an indexed mode (the data has the brief formats; the full formats are assumed to do the same); the odd target for JSR and DBcc; four times the vector number for an odd exception or interrupt vector (with the SR that the exception's processing left). JSR and BSR lower A7 by 4 and write nothing; RTS, RTR, RTD and RTE have popped (RTR has loaded the CCR, RTE the SR). DBcc whose counter expires takes the address error when its target is odd, with Dn = `$FFFF`; a DBcc whose condition is true does not. The earlier behaviour (frame `$A` at the boundary) is gone. | provisional | U-X-4, U-X-5, U-I3-1 |
| D-29 | Bus fault frames. The manual defines only part of frames `$A` and `$B`; the rest is internal state of the real chip that no new core can reproduce. The contract this core must keep is the one `exceptions.md` 5.5 and 6.3 list: the defined fields (SR, PC, format/vector word, SSW, fault address, data output and input buffers, stage B and C images) are filled as described; RTE accepts frames this core produced and continues or reruns according to the DF, RB and RC bits; RTE rejects an unknown format or a long frame with the wrong version with a format error. Which frame the core produces in which situation, what it keeps in the internal fields, its version nibble, the SSW size encoding (default: `01` byte, `10` word, `11` three bytes, `00` long), and the address and size recorded for a fault on a later part of a split access are S3's design. Partial writes of a faulted split access are not undone. **As built (S4e; `docs/ARCH.md` section 15):** `$A` at an instruction boundary, `$B` inside an instruction (every read fault); version number 1; internal fields and stage images not written, RC and RB always set; the default size encoding. Recovery is restart, not continuation: a faulted read abandons the instruction, which runs again after RTE with its address registers put back; a faulted write is reported late and RTE runs the write again from the frame; DF cleared skips the write, or (read, long frame) makes the instruction take the data input buffer. Not kept: DF = 0 with RM = 1 does not skip the instruction; RTE ignores RC and RB and always fetches again. | design | U-X-1, U-X-18, U-X-20, U-X-21, U-A-7, U-I2-13 |
| D-30 | RTE on a format `$9` frame takes the format error. (**With the FPU** RTE accepts it: the frame follows an FMOVE to memory that raised an enabled exception, and RTE goes on at its PC. `FPU_SPEC.md` has the details.) RTE after a throwaway frame continues with the SR image just loaded, as `exceptions.md` 6.2 suggests. | provisional | U-X-22, U-X-24 |
| D-31 | Trace on change of flow (T0): the instruction list in `exceptions.md` 3.9, including its suggestions for the instructions the manual does not name. **S-final (WinUAE's cputest data):** NOP is **not** a change of flow (the PRM sentence describes the 68040); ORI, ANDI and EORI to CCR are traced like their to-SR forms, MOVE to CCR is not; CAS, CAS2, MOVEC, MOVES and MOVE USP are not traced. The core, the model and `exceptions.md` 3.9 follow. | provisional | U-X-11, U-I3-11 |
| D-32 | Interrupts: the level serviced and acknowledged is the level present when the processor commits to the interrupt at an instruction boundary; a request that has gone away by then is not serviced. Whether the interface carries the acknowledge cycle (vector number, autovector, spurious) is part of `docs/INTERFACE.md`; the requirement asks at least for autovectors. | design | U-X-15 |
| D-33 | RESET instruction: asserts the reset output for a designer-chosen number of clocks, changes no register, and execution continues with the next instruction. Interrupts are not recognised during the pulse. | design | U-X-26, U-I3-18 |
| D-34 | STOP loads the immediate into SR even if that clears S, then stops; it leaves the stopped state on an interrupt of sufficient level, a trace exception (when it was traced) or reset. | provisional | U-I3-19 |

### 5.6 Misprints in the manuals

The parts list several dozen misprints and contradictions, each with the
reading adopted (`model.md` E-M-1 to E-M-5, `addressing.md` E-A-1 to
E-A-5, `opmap.md` U-O-7 to U-O-9, `instr-1.md` U-I1-8, `instr-2.md`
U-I2-2 and U-I2-7, `instr-3.md` items 20 and 22-25, and the
`[ERRATUM?]` items of `exceptions.md`). The ones a decoder or datapath
designer is most likely to trip over:

- PRM table 3-19 prints the tests for CC, NE, VC and PL without their
  inversion, and PRM table 3-18 has several broken formulas. `model.md`
  M6 gives the corrected tables.
- The BFFFO page prints BFEXTU's opcode. BFFFO is `1110 1101 11mm mrrr`.
- PRM section 8 misprints the ANDI and long DIVU first words; the
  section 4 pages are right.
- DIVS and word MULS are described as taking a "data alterable" source;
  their own tables, and this spec, allow all data modes.
- The word DIVU overflow note says "signed"; the overflow test is
  quotient above `$FFFF`.
- PRM table 2-4 marks PC memory-indirect modes as alterable and gives
  absolute long the wrong register field. No PC mode is alterable;
  absolute long is 111/001.
- TST with an immediate operand, and BTST with a static bit number and a
  PC-relative operand, are valid on the 68020 as the PRM tables print
  them (U-O-8, U-O-9). S2 should confirm both against the oracles.

## 6. What S2 should check first

The oracle comparison in S2 is the natural place to close the
provisional decisions. In rough order of how much design depends on
them: D-28 (address error frames), D-2 and D-4 (trap choice and order),
D-6 (reserved full-format encodings), D-14 and D-15 (evaluation order
and PC-relative base), D-8 (SR bits), D-27 (trace after a trap, format
error frame), D-18 (bit-field offsets), then the undefined flags of
5.4. Where the two oracles disagree with each other or with the manual,
the manual wins if it speaks; otherwise the choice is recorded here.
