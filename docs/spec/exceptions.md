# Exceptions, interrupts, reset, privilege and bus faults

Part of the clean-room 68020 specification (`docs/SPEC.md`). File tag
for undefined points: `X`.

Sources for this part: MC68020 User's Manual ("UM") sections 2, 3
(interrupt and bus-exception signals), 5 (selected parts: misaligned
operands, read-modify-write, CPU space, bus exceptions, reset) and 6;
Programmer's Reference Manual ("PRM") appendix B and the RTE and STOP
pages. Everything below is restated in this project's own words and
tables. Marks: `[UNDEF]` the manual leaves it open; `[ERRATUM?]` the
manuals disagree or misprint; `[GK]` general knowledge, not from the
manuals; "derived" means it follows from stated rules but is not said
in so many words.

Conventions: vector numbers are decimal; offsets and addresses are `$`
hex. "SSP" means the active supervisor stack pointer: MSP when SR.M = 1,
ISP when SR.M = 0. Stack frames are described with offsets from the
stack pointer value after the frame has been pushed (lowest address =
offset `$00`). All multi-byte values are big-endian.

---

## 1. Processing states

| state | meaning | how it is left |
| --- | --- | --- |
| normal | Fetching and executing instructions, reading and writing operands. | An exception condition. |
| normal, stopped | Special case of normal, entered by STOP: no instruction is fetched or executed and no bus cycles run. It is **not** the halted state. | A trace exception, an interrupt that passes the mask test, or reset (section 3.9, 3.11). |
| exception processing | The transition from a program to a handler: all the stacking, the vector fetch, and the refill of the instruction stream at the handler address. It ends when the first handler instruction starts to execute. The handler itself runs in the normal state. | Completion, or a further exception (section 4). |
| halted | Entered on a double bus fault (section 7.6). The processor stops completely and signals the halted condition on an output (HALT on the real chip). It makes no attempt to change memory. | External reset only. |

All exception processing runs at supervisor privilege: every bus access
it makes is a supervisor access, and all stacking uses the SSP that is
active after step 1 below.

---

## 2. The general exception sequence

The manual describes four steps. It also states that the individual bus
cycles (vector number acquisition, the stack writes, the vector read)
are **not guaranteed to happen in the described order**, but that every
address and every offset from the stack pointer is exactly as
described. A new core may therefore order the bus cycles as it likes.

1. **Status register.**
   a. Take an internal copy of the whole SR as it is now ("SRcopy").
   b. Set S = 1.
   c. Clear T1 and T0 (the handler is not traced).
   d. Interrupt and reset only: update the interrupt mask I2-I0
      (interrupt: to the level being serviced; reset: to 7).
   M is **not** changed here. (For an interrupt with M = 1, M is
   cleared later, in step 3. Reset clears M.)
2. **Vector number.** An 8-bit number:
   - interrupt: obtained by an interrupt acknowledge cycle (section
     3.11): supplied by the device, or an autovector, or the spurious
     vector;
   - everything else in this core: generated internally (section 2.1).
3. **Stacking** (every exception except reset). A stack frame (section
   5) is pushed on the active supervisor stack: the stack chosen by M
   as it is now (S is already 1). The frame always holds SRcopy, a
   program counter value, and a format/vector-offset word; some frames
   hold more. For an interrupt taken while M = 1, after the first
   frame is pushed on the master stack, M is cleared and a second,
   "throwaway" frame is pushed on the interrupt stack (section 3.11).
4. **Handler entry.** Vector address = VBR + 4 x vector number. Read
   one long word there (supervisor data space; for reset: supervisor
   program space, and two long words, section 3.1). Load it into the
   PC. Refill the instruction stream from the new PC (the real chip
   prefetches three words; the number is a timing detail and out of
   scope). Normal execution then resumes at the handler, unless
   another exception is pending (section 4).

Notes:

- The vector table has 256 long-word entries (1024 bytes) and may be
  anywhere in memory: VBR is a full 32-bit base.
- Vectors 0-63 are assigned by the manufacturer, 64-255 are for user
  interrupt vectors. An interrupting device may nevertheless supply
  any 8-bit vector number, including 0-63; the processor uses whatever
  number it is given.
- A bus error on any bus cycle of steps 2-4, or an address error
  because the fetched vector is odd, is itself an exception of
  priority group 1 (section 4). It is a double bus fault only in the
  cases listed in section 7.6.
- `[UNDEF]` (U-X-1) The manual does not say what the stack pointer
  holds, or how much of the frame has been written, if a bus error
  interrupts the stacking of some other exception.

### 2.1 Vector table

"Frame" is the format code of the frame pushed (section 5). "Stacked
PC" is what the PC field of that frame holds. "This instr" = address of
the first word of the instruction that caused the exception; "next
instr" = address of the instruction that would have executed next.
Space is supervisor data (function code 5) for the vector read, except
vectors 0 and 1 at reset, which are read from supervisor program space
(function code 6).

| vector | offset | assignment | raised by this core? | frame | stacked PC |
| --- | --- | --- | --- | --- | --- |
| 0 | `$000` | Reset: initial interrupt stack pointer | on reset | none | nothing is stacked |
| 1 | `$004` | Reset: initial program counter | on reset | none | nothing is stacked |
| 2 | `$008` | Bus error | yes | `$A` or `$B` | `$A`: next instr. `$B`: the instruction in execution when the fault was detected (section 3.2) |
| 3 | `$00C` | Address error | yes | `$A` or `$B` | as for bus error (section 3.3) |
| 4 | `$010` | Illegal instruction (also BKPT whose acknowledge cycle ends in a bus error) | yes | `$0` | this instr |
| 5 | `$014` | Divide by zero (DIVU, DIVS and their long forms) | yes | `$2` | next instr; instruction-address field = this instr |
| 6 | `$018` | CHK, CHK2 | yes | `$2` | next instr; instruction-address field = this instr |
| 7 | `$01C` | TRAPcc, TRAPV (and cpTRAPcc) | yes (not cpTRAPcc) | `$2` | next instr; instruction-address field = this instr |
| 8 | `$020` | Privilege violation | yes | `$0` | this instr |
| 9 | `$024` | Trace | yes | `$2` | next instr to execute; instruction-address field = the traced instr |
| 10 | `$028` | Line A (first word `1010 xxxx xxxx xxxx`) | yes | `$0` | this instr |
| 11 | `$02C` | Line F (first word `1111 xxxx xxxx xxxx`) | yes | `$0` | this instr |
| 12 | `$030` | unassigned, reserved | no | - | - |
| 13 | `$034` | Coprocessor protocol violation | no (out of scope) | (`$9`) | - |
| 14 | `$038` | Format error | yes (RTE) | `$0` (see section 3.10) | this instr (the RTE) |
| 15 | `$03C` | Uninitialised interrupt | only if a device supplies 15 | `$0` (+ `$1`) | next instr |
| 16-23 | `$040`-`$05C` | unassigned, reserved | no | - | - |
| 24 | `$060` | Spurious interrupt | yes | `$0` (+ `$1`) | next instr |
| 25-31 | `$064`-`$07C` | Autovectors for interrupt levels 1-7 (vector = 24 + level) | yes | `$0` (+ `$1`) | next instr |
| 32-47 | `$080`-`$0BC` | TRAP #0 to TRAP #15 (vector = 32 + n) | yes | `$0` | next instr |
| 48 | `$0C0` | FP coprocessor: branch or set on unordered | no | - | - |
| 49 | `$0C4` | FP coprocessor: inexact result | no | - | - |
| 50 | `$0C8` | FP coprocessor: divide by zero | no | - | - |
| 51 | `$0CC` | FP coprocessor: underflow | no | - | - |
| 52 | `$0D0` | FP coprocessor: operand error | no | - | - |
| 53 | `$0D4` | FP coprocessor: overflow | no | - | - |
| 54 | `$0D8` | FP coprocessor: signalling NaN | no | - | - |
| 55 | `$0DC` | unassigned, reserved | no | - | - |
| 56 | `$0E0` | MMU configuration | no | - | - |
| 57 | `$0E4` | MMU illegal operation | no | - | - |
| 58 | `$0E8` | MMU access level violation | no | - | - |
| 59-63 | `$0EC`-`$0FC` | unassigned, reserved | no | - | - |
| 64-255 | `$100`-`$3FC` | User interrupt vectors (192 of them) | when a device supplies the number | `$0` (+ `$1`) | next instr |

"(+ `$1`)" means: when the interrupt is taken with M = 1, a second,
throwaway frame of format `$1` is also pushed, on the interrupt stack.

Vectors 13 and 48-58 are produced only through the coprocessor
interface, which this project leaves out; the core never generates
them internally. Like any other number, they can still arrive as an
interrupt vector from a device.

---

## 3. Each exception

### 3.1 Reset

Cause: the external reset input. It has the highest priority; it
abandons whatever is in progress (instruction or exception processing)
and nothing of the old context is saved. Any bus cycle in progress is
ended as if it had been terminated.

Actions, in the manual's order:

| # | action |
| --- | --- |
| 1 | T1 = T0 = 0 |
| 2 | S = 1, M = 0 (supervisor, interrupt mode) |
| 3 | I2-I0 = 7 |
| 4 | VBR = `$00000000` |
| 5 | CACR: cache enable (E) and freeze (F) bits cleared; see the note below |
| 6 | every instruction-cache entry invalidated |
| 7 | read the long word at address `$00000000` in supervisor program space into ISP (which is now A7) |
| 8 | read the long word at address `$00000004` in supervisor program space into PC |
| 9 | refill the instruction stream from PC and start executing |

- Nothing is stacked. The old PC and SR are lost.
- The vector address for reset is absolute 0 and 4 (VBR has just been
  cleared).
- `[ERRATUM?]` (U-X-2) The UM text (6.1.1) says only the E and F bits
  of CACR are cleared; the reset flowchart on the next page shows the
  whole CACR set to `$00000000`. The other CACR bits are write-only
  strobes or read as zero, so the two readings are indistinguishable to
  software. Believed: CACR reads as zero after reset.
- `[UNDEF]` (U-X-3) The manual lists no effect of reset on the
  condition codes, D0-D7, A0-A6, USP, MSP, SFC, DFC or CAAR. Suggested
  reading: reset leaves them as they were (and they are unknown after
  power-up). Software must not rely on them.
- A bus error while reading either reset vector, or a bus error or
  address error on the first instruction fetch (for example an odd
  initial PC), is a double bus fault: the processor halts (7.6).
- The RESET *instruction* is not a reset exception: section 7.7.

### 3.2 Bus error (vector 2)

Cause: the memory system reports a bus error on a bus cycle (BERR on
the real chip).

When it is taken:

- **Data access:** immediately after the faulted bus cycle ends.
- **Instruction fetch:** deferred until the processor tries to *use*
  the word that could not be fetched. If that word is never used (an
  earlier instruction branches away, an exception intervenes), no bus
  error exception occurs at all.

Processing: SRcopy taken, S = 1, T1 = T0 = 0, vector number 2, a bus
fault frame pushed on the active supervisor stack, PC loaded from
vector 2.

Frame choice:

| situation | frame | stacked PC |
| --- | --- | --- |
| The exception is taken at an instruction boundary (no instruction is partly executed). | `$A`, short, 16 words | address of the next instruction |
| The exception is taken while an instruction is partly executed. | `$B`, long, 46 words | address of the instruction that was executing when the fault was *detected*. On the real chip, which overlaps instructions, this need not be the instruction that started the faulted bus cycle. |

- The manual says data **read** faults always produce the long frame
  (only the long frame has a data input buffer).
- The manual warns software not to rely on which frame a given fault
  produces.
- A bus error during the exception processing of a bus error, an
  address error or reset, or while RTE is loading internal state from
  a bus fault frame, is a double bus fault (7.6).
- Contents of the frames, and recovery: sections 5.5 and 6.

### 3.3 Address error (vector 3)

Cause on a 68020: an attempt to fetch an instruction word from an odd
address. This is the **only** cause. Data operands of any size may sit
at any address, odd or even, including PC-relative data and the stack;
they never cause an address error (they may cost extra bus cycles,
section 7.2).

- It is detected internally. No bus cycle is run for the odd address.
  Exception processing starts at once.
- Processing is the same as for a bus error except that the vector
  number is 3 and the vector-offset field of the frame is `$00C`.
  Either the short or the long frame may be produced.
- In the frame's special status word the *fault* bits FC and FB are
  never set for an address error; only the *rerun* bits show it:
  either RC alone, or RB and RC together, depending on the state of
  the instruction stream (5.5.1).
- An address error can only be repaired by software (6.3); RTE cannot
  rerun it.
- An address error during the exception processing of a bus error, an
  address error or reset is a double bus fault. (So is an odd bus
  error or address error vector, by this rule: derived.)
- `[UNDEF]` (U-X-4) The manual does not say, for a jump, branch,
  return or exception vector that produces an odd PC: (a) whether the
  frame is `$A` or `$B`; (b) what exactly the stacked PC is (the
  instruction that made the transfer, or the odd target); (c) whether
  the side effects of the transferring instruction (the return address
  pushed by JSR/BSR, the stack pops of RTS/RTD/RTR/RTE, the SR loaded
  by RTE/RTR) have already happened; (d) where the odd address itself
  is recorded (for the long frame the stage B address field at `+$24`
  is the natural place; for the short frame the manual's rule is
  stage B = PC + 4, stage C = PC + 2). The oracle comparison in S2
  should settle these.
- `[UNDEF]` (U-X-5) A conditional branch that is *not* taken but whose
  target would be odd: the manual's wording ("attempts to prefetch")
  implies no address error unless the processor actually tries to
  fetch from the odd address. The real chip may prefetch the target
  speculatively; the manual does not say. Suggestion: raise the
  address error only when control is actually transferred to the odd
  address.

### 3.4 Instruction traps: TRAP, TRAPcc, TRAPV, CHK, CHK2, divide by zero

These are produced by an instruction as part of its normal execution.

| instruction | condition | vector | frame | stacked PC | instruction-address field |
| --- | --- | --- | --- | --- | --- |
| TRAP #n | always | 32 + n | `$0` | next instr | (none) |
| TRAPcc (all forms) | condition true | 7 | `$2` | next instr | the TRAPcc |
| TRAPV | V = 1 | 7 | `$2` | next instr | the TRAPV |
| CHK | operand below 0 or above the bound | 6 | `$2` | next instr | the CHK |
| CHK2 | operand outside the bound pair | 6 | `$2` | next instr | the CHK2 |
| DIVU, DIVS, DIVUL, DIVSL | divisor is zero | 5 | `$2` | next instr | the divide |

Processing: SRcopy, S = 1, T1 = T0 = 0, internal vector number, frame
on the active supervisor stack, PC from the vector.

"Next instr" for TRAPcc with an operand word or long word is the
address after the operand (the whole instruction is skipped): derived
from "the instruction following".

Register and flag results of the trapping instruction (for example the
condition codes after CHK, or the untouched destination of a divide by
zero) are given in the instruction files.

If the instruction was being traced, see 3.9 for the order of the trap
and the trace.

### 3.5 Illegal instruction (vector 4)

Causes:

- The first word of an instruction is a bit pattern that is not the
  first word of any valid 68020 instruction (the opcode map,
  `docs/spec/opmap.md`, lists them), other than line-A and line-F
  patterns.
- MOVEC whose extension word names a control register that does not
  exist on the 68020.
- The ILLEGAL instruction (`$4AFC`).
- BKPT, when its breakpoint acknowledge cycle ends in a bus error
  (3.12).

The manual defines "illegal" by the **first word** only, plus the
MOVEC case. `[UNDEF]` (U-X-6) It does not say what happens for a valid
first word followed by an invalid extension word (for example a
full-format index word with a reserved combination, or reserved bits
set in the extension word of a bit-field, multiply, divide, CAS, CHK2
or MOVES instruction). Each such case is listed in the instruction and
addressing files; the choice (illegal instruction, or ignore the bits)
must be made per case, with the oracles as a guide.

Processing: the instruction is **not executed**. SRcopy, S = 1,
T1 = T0 = 0, vector 4, frame `$0` on the active supervisor stack with
the stacked PC equal to the address of the illegal instruction itself.
A handler that emulates or skips the instruction must adjust the
stacked PC itself.

No trace exception follows an illegal instruction (3.9).

### 3.6 Line A (vector 10) and line F (vector 11)

- **Line A:** any first word with bits 15-12 = `1010`. Vector 10,
  frame `$0`, stacked PC = the instruction itself. Not executed, not
  traced.
- **Line F:** any first word with bits 15-12 = `1111`. On the real
  chip these are coprocessor instructions: bits 11-9 select one of
  eight coprocessors, the processor runs a CPU-space bus cycle (type
  2) to reach it, and if that cycle ends in a bus error because no
  such coprocessor exists, the instruction takes the line-F exception.
  This project has no coprocessor interface, so **every line-F first
  word takes the line-F exception**: vector 11, frame `$0`, stacked
  PC = the instruction itself, not executed, not traced. No CPU-space
  cycle is run.
- `[ERRATUM?]` (U-X-7) UM 6.1.5 contains a paragraph saying that
  line-F words with bits 11-9 = `000` are memory-management
  instructions when the following words are defined patterns, and
  that undefined following patterns give a line-F exception in
  supervisor mode but a privilege violation in user mode. A 68020 has
  no on-chip memory-management instructions (coprocessor number 0 is
  an external unit), so this paragraph appears to describe a different
  family member. Believed for this core: line F regardless of
  privilege level and of bits 11-9.
- `[UNDEF]` (U-X-8) UM 6.1.6 lists cpSAVE and cpRESTORE as privileged
  (line-F words with bits 8-6 = `100` and `101`). With no coprocessor
  present the manual does not say whether, in user mode, the privilege
  violation (vector 8) or the line-F exception (vector 11) comes
  first. Suggestion: follow the privileged-instruction list, so that
  in user mode these two encodings take vector 8 and in supervisor
  mode vector 11; confirm against the oracles in S2.

### 3.7 Privilege violation (vector 8)

Cause: an attempt to execute a privileged instruction with S = 0. The
privileged instructions of a 68020 are:

| instruction | note |
| --- | --- |
| ANDI to SR, EORI to SR, ORI to SR | |
| MOVE to SR, MOVE from SR | MOVE from SR is privileged on the 68020 |
| MOVE USP (both directions) | |
| MOVEC | |
| MOVES | |
| RESET | |
| RTE | |
| STOP | |
| cpSAVE, cpRESTORE | coprocessor instructions; see U-X-8 |

(A coprocessor can also ask the main processor for a privilege check;
out of scope.)

Processing: the check is made **before** the instruction does
anything. SRcopy, S = 1, T1 = T0 = 0, vector 8, frame `$0`, stacked
PC = address of the first word of the offending instruction. Not
traced.

`[UNDEF]` (U-X-9) Order of checks for a privileged instruction in user
mode whose encoding is also otherwise invalid (for example MOVEC with
an undefined register, or MOVES with an illegal addressing mode): the
manual does not say whether privilege violation or illegal instruction
wins. Suggestion: an invalid **first word** (including an addressing
mode not allowed for the instruction) is an illegal instruction; a
valid first word of a privileged instruction in user mode is a
privilege violation, checked before any extension word is examined.

### 3.8 (not used)

Interrupts are in 3.11 and BKPT in 3.12.

### 3.9 Trace (vector 9)

Control bits (SR bits 15 and 14):

| T1 | T0 | mode |
| --- | --- | --- |
| 0 | 0 | no tracing |
| 0 | 1 | trace only instructions that change the flow of control |
| 1 | 0 | trace every instruction |
| 1 | 1 | reserved, undefined `[UNDEF]` (U-X-10) |

Rules:

1. **The T bits as they are when an instruction begins** decide
   whether that instruction is traced. An instruction that clears the
   T bits (MOVE to SR, for example) is still traced if they were set
   when it began; an instruction that sets them (RTE restoring an SR
   with T1 = 1, for example) is not itself traced, the following one
   is. (Derived from the stated rule.)
2. A traced instruction executes completely; then, before the next
   instruction starts, the trace exception is processed: SRcopy (the
   SR as the traced instruction left it), S = 1, T1 = T0 = 0, vector
   9, frame `$2` on the active supervisor stack. Stacked PC = address
   of the next instruction to be executed. Instruction-address field =
   address of the traced instruction.
3. **Change-of-flow mode (T1,T0 = 0,1).** The manual names these as
   traced: all branches, jumps, instruction traps, returns, and
   instructions that manipulate the SR (because the instruction stream
   must be refilled after them); coprocessor instructions that change
   the PC (out of scope); and BKPT when the instruction word supplied
   in place of the breakpoint is itself a change-of-flow instruction.
   Instructions that simply step the PC to the next instruction are
   not traced. The PRM adds (3.3.5) that NOP counts as a
   change-of-flow instruction for this purpose.
   Reading for this core (the grouping is this project's):

   | class | instructions | traced in change-of-flow mode |
   | --- | --- | --- |
   | unconditional transfers | BRA, BSR, JMP, JSR, RTS, RTD, RTR, RTE | yes |
   | conditional transfers | Bcc, DBcc | yes when the branch is taken; `[UNDEF]` (U-X-11) when it falls through (suggestion: not traced) |
   | traps that are taken | TRAP, TRAPcc, TRAPV, CHK, CHK2, divide by zero | yes (rule 5 gives the order) |
   | conditional traps not taken | TRAPcc, TRAPV, CHK, CHK2 with no trap | no (derived: they step the PC normally) |
   | status register writers | MOVE to SR, ANDI to SR, ORI to SR, EORI to SR | yes |
   | STOP | | `[UNDEF]` (U-X-12): it writes the SR, see rule 7 |
   | condition code writers with an immediate | ORI to CCR, ANDI to CCR, EORI to CCR | yes (S-final: WinUAE's cputest data has the 68020 trace them like the to-SR forms; the manual does not mention them) |
   | NOP | | no (S-final: the PRM sentence describes the 68040's pipeline; the UM's list for the 68020 has no NOP, and WinUAE's cputest data has no trace) |
   | other | everything else, including MOVE to CCR, MOVEC, MOVES, CAS, CAS2, MOVE USP, Scc | no (S-final: confirmed by WinUAE's cputest data for MOVE to CCR, MOVEC, MOVES, CAS, CAS2 and MOVE USP, which the manual does not mention) |

4. **An instruction that is not executed is not traced.** Illegal
   instruction, line A, line F and privilege violation abort the
   instruction before execution; no trace exception is produced for
   it. (A handler that emulates the instruction and skips it should
   emulate the trace too, by looking at the T bits in the stacked SR.)
5. **An instruction that traps as part of its execution** (group 2 in
   section 4: TRAP, TRAPcc, TRAPV, CHK, CHK2, divide by zero) while
   traced: the trap's exception processing comes first, then the
   trace's. `[ERRATUM?]` (U-X-13) UM 6.1.4 says the trace exception is
   taken *after the trap handler's RTE*; UM 6.1.7 and 6.1.11 say the
   trap is processed first and the trace exception is processed
   *immediately afterwards*, before the trap handler runs, so that the
   trace handler runs first and returns into the trap handler.
   Believed: the second reading (it is stated twice, and is the
   general rule of 6.1.11). Under it (derived): the trap frame is
   pushed with the pre-trap SR (T bit set); then the trace frame is
   pushed with SRcopy = the SR after trap processing (S = 1,
   T1 = T0 = 0), stacked PC = the trap handler's first instruction,
   instruction address = the trapping instruction. The trap handler is
   not traced. Confirm against the oracles in S2.
6. **A traced instruction interrupted by a bus error or address
   error:** the trace is deferred. It is processed only after the
   suspended instruction has been resumed and has completed normally.
7. **STOP.** A STOP that begins with T1,T0 = 1,0 loads the SR from its
   operand, then takes a trace exception at once and never enters the
   stopped state; the stacked PC is the instruction after the STOP, so
   the trace handler's RTE continues there. `[ERRATUM?]` (U-X-12) The
   PRM's STOP page gives the condition as "T0 = 1, T1 = 0", the UM as
   T1,T0 = 1,0. Believed: the UM (trace-every-instruction mode).
   Whether STOP also counts as a traced "SR manipulation" in
   change-of-flow mode is not stated: `[UNDEF]`; suggestion: yes,
   treat it the same way, since it writes the whole SR.
8. **Trace and a pending interrupt** at the same boundary: the trace
   is processed first, then the interrupt (before the first trace
   handler instruction runs). The interrupt handler therefore runs
   first and returns into the trace handler.

### 3.10 Format error (vector 14)

Cause in this core: RTE finds a stack frame it cannot accept (section
6): an unknown format code, or a long bus fault frame whose version
field does not match the processor. (On the real chip also: CALLM and
RTM with bad descriptor fields, and cpRESTORE when the coprocessor
rejects the state frame's format word. CALLM, RTM and the coprocessor
interface are out of scope, so these never arise here.)

Processing: SRcopy, S = 1, T1 = T0 = 0, vector 14. The stacked PC is
the address of the instruction that detected the error (the RTE). The
new frame is pushed **below** the faulty frame: the faulty frame is
left in memory untouched and the stack pointer is not moved past it,
so the handler can inspect or repair it.

`[ERRATUM?]` (U-X-14) Frame format: UM 6.1.8 says the format error
"saves a short bus fault stack frame"; UM table 6-5 lists format error
under the four-word frame `$0`; UM 6.1.12 says that a format error or
bus error during RTE's validation produces "a normal four-word or a
bus fault" frame (that is, respectively). Believed: format `$0` for
the format error (two places against one, and a `$A` frame would have
nothing meaningful in its fault fields).

Derived detail: when the error is found in a frame reached *after* RTE
has already consumed a throwaway frame (section 6.2), the SR has
already been replaced by the throwaway frame's SR and that frame is
already popped; the format error then uses that new SR as SRcopy and
is pushed on whichever stack is active after S is forced to 1.

### 3.11 Interrupts

#### Request and recognition

- The request input is a 3-bit level, 0 to 7 (IPL2-IPL0, active low on
  the real chip; a new interface may present it true). Level 0 means
  no request. Level 7 is the highest priority.
- The real chip samples the level on consecutive falling clock edges
  and accepts a value only when it is the same on two consecutive
  samples (synchronise and debounce). A request held for as little as
  two clocks may be recognised; to be *sure* of recognition the device
  must hold the level until it is acknowledged.
- **Mask test.** A request of level L becomes a *pending interrupt*
  when L > I2-I0 (the mask is the highest level that is ignored).
- **Level 7 is not maskable and is edge-sensitive.** A pending
  interrupt is also made every time the (synchronised) request level
  changes from a lower level to 7, whatever the mask is. While the
  request stays at 7 with the mask at 7, no further interrupt is made.
  If the mask is then lowered below 7 while the request is still 7
  (by MOVE to SR, RTE and so on), the ordinary level comparison makes
  a new level-7 interrupt pending.

| request | mask values that let it through by level comparison |
| --- | --- |
| 1 | 0 |
| 2 | 0-1 |
| 3 | 0-2 |
| 4 | 0-3 |
| 5 | 0-4 |
| 6 | 0-5 |
| 7 | 0-6 by comparison; also any mask (0-7) on a transition from a lower level to 7 |

  Mask values 6 and 7 behave identically for levels 1-6 and for a
  transition to 7; they differ only in that lowering the mask from 7
  to 6 while the request is held at 7 produces another level-7
  interrupt.

  Worked examples (restating the manual's): request 3, mask 5: nothing.
  Request rises to 6: level-6 interrupt, mask becomes 6. Request drops
  to 3 and rises to 6 again with the mask still 6: nothing. RTE
  restores mask 5 with the request still 6: another level-6 interrupt.
  The same sequence with level 7: the first rise to 7 interrupts
  (transition), mask becomes 7; drop to 3 and rise to 7 again:
  **another** level-7 interrupt (transition); RTE to mask 5 with the
  request still at 7: another level-7 interrupt (comparison).

- **IPEND.** The real MC68020 has an output that is asserted when an
  interrupt has been made pending, telling external logic that an
  interrupt exception will be taken at an upcoming instruction
  boundary; it is negated at the start of the interrupt acknowledge
  cycle if no higher request has been synchronised meanwhile. A new
  core may provide such an output or not; nothing in the instruction
  set depends on it.
- **When a pending interrupt is taken.** The pending state is examined
  once per instruction, at the instruction boundary, and also during
  the instruction-stream refill at the end of any exception
  processing. So: an interrupt is taken between instructions, never
  in the middle of one (the real chip's exception, coprocessor
  instructions, is out of scope), and it can be taken immediately
  after another exception's processing, before that handler's first
  instruction. It is taken after any pending higher-priority exception
  (section 4).
- In the stopped state (after STOP) a pending interrupt ends the stop;
  the stacked PC is the instruction after the STOP. A request that
  does not pass the mask test (against the SR that STOP loaded) is
  ignored and the processor stays stopped.
- The real chip does not service interrupts while its bus is held by
  the external HALT input.
- `[UNDEF]` (U-X-15) The manual does not say what happens if the
  request is withdrawn or changes after being made pending and before
  the acknowledge (the device is simply told not to do that), nor
  whether the level used for the acknowledge and for the new mask is
  the level latched when the interrupt became pending or the level
  present at the boundary. Suggestion: at each boundary evaluate the
  synchronised level against the mask; keep a sticky flag only for
  the level-7 transition (set on a rise to 7, cleared when a level-7
  interrupt is acknowledged); service the level present at the
  boundary.

#### Interrupt exception processing

1. SRcopy = SR. S = 1. T1 = T0 = 0. I2-I0 = the level being serviced.
2. Interrupt acknowledge cycle, to get the vector number:

   | item | value |
   | --- | --- |
   | kind | read, byte size, CPU space (function code 7) |
   | address bits 31-20 | all 1 |
   | address bits 19-16 | `1111` (CPU-space type: interrupt acknowledge) |
   | address bits 15-4 | all 1 |
   | address bits 3-1 | the level being acknowledged |
   | address bit 0 | 1 |
   | full address | `$FFFFFFF1` + 2 x level, i.e. `$FFFFFFF3` (level 1) to `$FFFFFFFF` (level 7) |

   Three possible outcomes:

   | termination | vector number used |
   | --- | --- |
   | normal, with a byte of data | that byte (0-255). A device whose vector register was never programmed conventionally returns 15, "uninitialised interrupt"; that is the device's doing, not the processor's. |
   | autovector request (AVEC on the real chip) | 24 + level, i.e. 25-31. The data bus is ignored. |
   | bus error | 24, the spurious interrupt vector. This is **not** a bus error exception. (Bus error together with halt asks for a retry of the acknowledge cycle, as for any cycle.) |

   A new memory interface must therefore let the adapter answer an
   acknowledge request in these three ways.
3. Push a frame of format `$0` on the active supervisor stack (MSP if
   M = 1, else ISP): SRcopy, PC = address of the instruction that
   would have executed next, format/vector word = `$0` in the top four
   bits and the vector offset below.
4. If M = 1: clear M, and push a second frame, the **throwaway
   frame**, format `$1`, on the interrupt stack (now active). It holds
   the same PC and the same vector offset as the first frame, and an
   SR image described next. Afterwards S = 1 and M = 0.
5. PC = long word at VBR + 4 x vector. Refill and run the handler (or
   process another pending exception).

Which stack gets what, when the interrupt arrives with M = 1:

| stack | frame | SR field | PC field | format/vector word |
| --- | --- | --- | --- | --- |
| master (MSP) | `$0`, 4 words | SRcopy: the SR before the interrupt (S as it was, M = 1, old T bits, old mask) | next instr | `$0` : vector offset |
| interrupt (ISP) | `$1`, 4 words | see below; M = 1 and S = 1 in every reading | next instr (same value) | `$1` : same vector offset |

`[ERRATUM?]` (U-X-16) The SR image in the throwaway frame. The UM text
(6.1.9) says it is exactly the SR image placed on the master stack
except that S is set (S may or may not be set in the master-stack
copy). The UM flowchart (figure 6-5) instead shows the internal copy
being *reloaded from the current SR* before the second frame is
pushed, which would give S = 1, T1 = T0 = 0, the *new* interrupt mask,
and M = 1. The two differ in the T bits and the mask field. Software
cannot tell them apart through RTE (the throwaway SR is immediately
replaced by the next frame's SR, section 6.2); only a handler that
reads the interrupt stack directly can. Believed: the text (it is
explicit and specific); confirm against the oracles in S2.

With M = 0 when the interrupt arrives there is one frame, `$0`, on the
interrupt stack, and M stays 0.

### 3.12 BKPT and the breakpoint acknowledge cycle

BKPT #n is the group of opcodes `$4848`-`$484F` (n = low three bits).
On the real chip, executing one runs a **breakpoint acknowledge
cycle**:

| item | value |
| --- | --- |
| kind | read, word size, CPU space (function code 7) |
| address bits 19-16 | `0000` (CPU-space type: breakpoint acknowledge) |
| address bits 4-2 | n |
| all other address bits | 0 |
| full address | 4 x n, i.e. `$00000000` to `$0000001C` |

| termination | effect |
| --- | --- |
| normal, with a word of data | The word replaces the BKPT opcode as the instruction's first word and is executed as if it had been fetched at the BKPT's address. The rest of the instruction stream (the following words) is unchanged. Nothing is stacked and no vector is read. If the replacement is a change-of-flow instruction, it counts as one for tracing. |
| bus error | Illegal instruction exception: vector 4, frame `$0`, stacked PC = address of the BKPT. |

`[UNDEF]` (U-X-17, a project decision rather than a manual gap) This
core defines its own memory interface. Either the interface carries
CPU-space cycles so that an adapter can answer the breakpoint
acknowledge, or the core behaves as if the acknowledge always ended in
a bus error, in which case every BKPT simply takes the illegal
instruction exception. The second is what any system without
breakpoint hardware sees. Suggestion: the second, unless the
interface carries CPU-space cycles anyway for the interrupt
acknowledge and the first comes cheaply.

---

## 4. Several exceptions at once

### 4.1 Priority groups

Group 0 is the highest priority. Within a group, the lower second
number is the higher priority.

| group.rank | exceptions | character |
| --- | --- | --- |
| 0.0 | reset | Aborts everything, instruction or exception processing. Saves nothing. |
| 1.0 | address error | Suspends whatever is in progress (instruction or exception processing) and saves internal context. |
| 1.1 | bus error | as 1.0 |
| 2.0 | BKPT, CHK, CHK2, divide by zero, RTE (its format error), TRAP, TRAPcc, TRAPV. (Real chip also: CALLM, RTM, cpTRAPcc, coprocessor mid-instruction, coprocessor protocol violation.) | The exception processing is part of executing the instruction. |
| 3.0 | illegal instruction, line A, line F, privilege violation. (Real chip also: coprocessor pre-instruction.) | Exception processing starts before the instruction is executed. |
| 4.0 | (coprocessor post-instruction; not in this core) | Exception processing starts when the current instruction, or the previous exception processing, has finished. |
| 4.1 | trace | as 4.0 |
| 4.2 | interrupt | as 4.0 |

### 4.2 Rules

1. When one exception's processing finishes and another exception is
   pending, the processor starts processing the pending one
   **instead of** executing the first handler's first instruction.
2. Pending exceptions are processed in priority order, highest first.
   Each pushes its frame on top of the previous one. Consequently the
   handlers *run* in the reverse order: **the lowest-priority
   exception's handler runs first**, and returns (RTE) into the next
   higher one's handler, and so on.
   Example from the manual: a TRAP that is traced, with an interrupt
   pending. Order of exception processing: trap, then trace, then
   interrupt. Execution then starts in the interrupt handler; its RTE
   returns to the start of the trace handler; its RTE returns to the
   start of the trap handler.
3. Reset is the exception to rule 2: it clears every other pending
   exception and its "handler" (the reset code) runs first and alone.
4. A bus error or address error is processed **immediately** when it
   occurs, even in the middle of the exception processing of a
   lower-priority exception. Example from the manual: a bus error
   during trace exception processing is processed, and its handler
   executed, before the trace exception processing is completed.
   (How the interrupted exception processing is completed afterwards
   is internal to the real chip: `[UNDEF]`, U-X-1.) If it occurs
   during the processing of a bus error, address error or reset it is
   instead a double bus fault (7.6).
5. Most combinations cannot occur. The ones that can, in this core:

   | pending together | order of exception processing | handlers run in order |
   | --- | --- | --- |
   | group 2 trap + trace | trap, trace | trace, trap |
   | group 2 trap + trace + interrupt | trap, trace, interrupt | interrupt, trace, trap |
   | group 2 trap + interrupt | trap, interrupt | interrupt, trap |
   | trace + interrupt | trace, interrupt | interrupt, trace |
   | group 3 (illegal, line A/F, privilege) + interrupt | The interrupt, being examined at the instruction boundary, is taken before the offending instruction is reached: derived; the offending instruction is then met again after the interrupt handler returns. If the interrupt becomes pending during the group 3 exception processing, it is taken before the handler's first instruction. | - |
   | group 3 + trace | no trace: the instruction did not execute (3.9 rule 4) | - |
   | bus/address error in a traced instruction | fault first; the trace waits until the instruction completes after the handler's RTE | fault handler, then (after completion) trace handler |
   | reset + anything | reset only | - |

   Because each exception's step 1 clears T1/T0 and takes SRcopy
   afresh, the later frames in a chain hold SR images with S = 1 and
   T = 00, and (after an interrupt) the raised mask: derived.

---

## 5. Stack frames

Six formats exist on a 68020. Every frame begins with the same three
fields.

| offset | size | field |
| --- | --- | --- |
| `+$00` | word | SR image (SRcopy) |
| `+$02` | long | PC (meaning depends on the exception, section 2.1) |
| `+$06` | word | format/vector word: bits 15-12 = format code; bits 11-0 = vector offset = 4 x vector number (so bits 11-10 are always 0 and bits 1-0 are always 0) |

The real chip reads and writes frames with long-word transfers where
it can and in no guaranteed order; only the layout is defined. The
manual tells software not to assume a particular exception always
produces a particular format.

| format | name | size | pushed for | accepted by RTE |
| --- | --- | --- | --- | --- |
| `$0` | normal four-word | 4 words, 8 bytes | interrupts; TRAP #n; illegal instruction; line A; line F; privilege violation; format error | yes |
| `$1` | throwaway four-word | 4 words, 8 bytes | second frame of an interrupt taken with M = 1 (on the interrupt stack) | yes |
| `$2` | six-word | 6 words, 12 bytes | CHK, CHK2, TRAPcc, TRAPV, divide by zero, trace. (Real chip also: cpTRAPcc, coprocessor post-instruction, MMU configuration.) | yes |
| `$9` | coprocessor mid-instruction | 10 words, 20 bytes | coprocessor exceptions only: never pushed by this core | real chip: yes; this core: see 6.4 |
| `$A` | short bus fault | 16 words, 32 bytes | bus error or address error taken at an instruction boundary | yes |
| `$B` | long bus fault | 46 words, 92 bytes | bus error or address error taken during an instruction | yes |
| any other | - | - | never | no: format error |

### 5.1 Format `$0` (8 bytes)

| offset | size | field |
| --- | --- | --- |
| `+$00` | word | SR |
| `+$02` | long | PC |
| `+$06` | word | `$0` : vector offset |

### 5.2 Format `$1`, throwaway (8 bytes)

| offset | size | field |
| --- | --- | --- |
| `+$00` | word | SR image (3.11; S = 1, M = 1) |
| `+$02` | long | PC, same value as in the companion frame on the master stack |
| `+$06` | word | `$1` : vector offset (same vector as the companion frame) |

### 5.3 Format `$2` (12 bytes)

| offset | size | field |
| --- | --- | --- |
| `+$00` | word | SR |
| `+$02` | long | PC: the next instruction |
| `+$06` | word | `$2` : vector offset |
| `+$08` | long | instruction address: the instruction that caused the exception (for trace: the traced instruction) |

### 5.4 Format `$9`, coprocessor mid-instruction (20 bytes)

Recorded for completeness; this core never produces it.

| offset | size | field |
| --- | --- | --- |
| `+$00` | word | SR |
| `+$02` | long | PC: the next word to be fetched from the instruction stream |
| `+$06` | word | `$9` : vector offset |
| `+$08` | long | instruction address: the coprocessor instruction concerned |
| `+$0C` | 4 words | processor-internal registers (the manual's RTE text mentions an evaluated effective address among them); contents not defined |

(The PRM's caption for this frame calls it an "MC68020 Bus" frame;
that is a misprint, it is the coprocessor mid-instruction frame.)

### 5.5 Formats `$A` and `$B`, bus fault frames

"Internal" = processor-internal state. The manual gives these fields
no meaning: software must preserve them and must not interpret them.
A new core is therefore free to put its own state there (or nothing),
as long as the *defined* fields and the RTE rules of section 6 hold.

**Short frame, `$A` (32 bytes):**

| offset | size | field | defined? |
| --- | --- | --- | --- |
| `+$00` | word | SR | yes |
| `+$02` | long | PC | yes |
| `+$06` | word | `$A` : vector offset (`$008` bus error, `$00C` address error) | yes |
| `+$08` | word | internal | no |
| `+$0A` | word | special status word (SSW, 5.5.1) | yes |
| `+$0C` | word | instruction stream image, stage C | yes |
| `+$0E` | word | instruction stream image, stage B | yes |
| `+$10` | long | data cycle fault address | yes |
| `+$14` | word | internal | no |
| `+$16` | word | internal | no |
| `+$18` | long | data output buffer | yes |
| `+$1C` | word | internal | no |
| `+$1E` | word | internal | no |

**Long frame, `$B` (92 bytes):** identical to the short frame from
`+$00` to `+$1B`, then:

| offset | size | field | defined? |
| --- | --- | --- | --- |
| `+$00`-`+$1B` | | as the short frame, with format code `$B` | |
| `+$1C` | 4 words (`+$1C`, `+$1E`, `+$20`, `+$22`) | internal | no |
| `+$24` | long | stage B address | yes |
| `+$28` | 2 words (`+$28`, `+$2A`) | internal | no |
| `+$2C` | long | data input buffer | yes |
| `+$30` | 3 words (`+$30`, `+$32`, `+$34`) | internal | no |
| `+$36` | word | bits 15-12: processor version number; bits 11-0: internal | version nibble: yes (compared by RTE); value not given `[UNDEF]` (U-X-18) |
| `+$38` | 18 words (`+$38` to `+$5A`) | internal | no |

`[ERRATUM?]` (U-X-19) In the frame figure (UM table 6-5 and PRM figure
B-12) the row holding the version number appears beside the label
`+$38`. The text (UM 6.1.8 and 6.1.12) puts it at SP + `$36` (decimal
54), and the arithmetic agrees with the text: three internal words
occupy `+$30`, `+$32`, `+$34`, so the next word is `+$36`, and
eighteen further words from `+$38` end at `+$5A`, giving 46 words in
all. Believed: `+$36`.

Meaning of the defined fields:

| field | meaning |
| --- | --- |
| stage B, stage C images | The two instruction-stream words nearest execution that the processor was holding (or was about to fetch). Stage C is the earlier word, stage B the following one. Short frame: stage C's address is PC + 2 and stage B's is PC + 4 (PC = the frame's PC field). Long frame: stage B's address is the stage B address field, and stage C's address is that minus 2. |
| stage B address (long frame only) | Address of the stage B word. |
| data cycle fault address | Address of the data access that faulted (valid when DF = 1). `[UNDEF]` (U-X-20): for an operand that the real bus splits into several cycles the manual does not say whether this is the operand's first byte or the first byte of the part that faulted; the SSW size field (which can say "3 bytes") suggests the latter. |
| data output buffer | For a faulted write: the data that was to be written, right-justified (a byte in bits 7-0, a word in bits 15-0, three bytes in bits 23-0, a long word in all 32). |
| data input buffer (long frame only) | For a faulted read: where a software handler places the data it has read on the processor's behalf, right-justified the same way. RTE takes the value from here when DF has been cleared. |

#### 5.5.1 Special status word (SSW), at `+$0A` in both frames

| bit | name | meaning |
| --- | --- | --- |
| 15 | FC | Fault on stage C: the processor tried to use stage C and it was marked invalid because its fetch had a bus error. Informational. |
| 14 | FB | Fault on stage B: same, for stage B. Informational. |
| 13 | RC | Rerun flag for stage C: the stage C image is not valid (its fetch faulted, or is still pending). Always set when FC is set. Consulted by RTE (6.3). |
| 12 | RB | Rerun flag for stage B: same, for stage B. Always set when FB is set. Consulted by RTE. |
| 11-9 | - | reserved, 0; internal use: software must not change them |
| 8 | DF | Data fault / rerun flag: a data access faulted and caused this exception. Consulted by RTE: if still set, the data access is rerun. |
| 7 | RM | 1 = the data access was part of a read-modify-write operation (TAS, CAS, CAS2) |
| 6 | RW | direction of the data access: 1 = read, 0 = write |
| 5-4 | SIZE | size of the data access. `[UNDEF]` (U-X-21): UM section 6 does not give the encoding. Suggestion: the bus size-signal encoding of UM table 5-2: `01` byte, `10` word, `11` three bytes, `00` long word. |
| 3 | - | reserved, 0 |
| 2-0 | FC2-FC0 | function code (address space) of the data access (7.1) |

- Bits 8-0 describe a data access only; bits 15-12 describe the
  instruction stream. Both kinds of fault can be recorded in one
  frame; a handler must cope with any combination of FC, FB, RC, RB
  and DF.
- For an **address error**: FC = FB = 0 and DF = 0; either RC alone or
  RB and RC are set.
- Handlers may change only DF, RB and RC in the SSW; in the whole
  frame they may change only those, the SR image (condition codes),
  the stage B and C images and the data input buffer.

---

## 6. RTE (return from exception)

Privileged: with S = 0 it takes a privilege violation (3.7) and does
nothing else. Opcode `$4E73`.

### 6.1 Common start

1. Read the SR image at `(SP)` and the format/vector word at `6(SP)`
   from the active supervisor stack. (The SR is not updated yet.)
2. Look at the format code (bits 15-12 of the format word):

   | format | action |
   | --- | --- |
   | `$0` | 6.2 |
   | `$1` | 6.2 (loop) |
   | `$2` | 6.2 |
   | `$9` | 6.4 |
   | `$A`, `$B` | 6.3 |
   | anything else | format error (3.10); the frame is left in place and SP is unchanged |

The vector-offset field (bits 11-0) is not checked or used by RTE
(the manual defines no check on it).

If a bus error occurs while RTE reads the frame, a bus error exception
is taken in the normal way, its frame pushed below the frame RTE was
reading, which is left intact. (Exception to this: 6.3 step 4.)

### 6.2 Formats `$0`, `$1`, `$2`

| format | steps |
| --- | --- |
| `$0` | PC = long at `2(SP)`; SP = SP + 8 (on the stack that was active when RTE began this frame); SR = the image read. Execution resumes at PC. |
| `$2` | PC = long at `2(SP)`; SP = SP + 12; SR = the image read. The instruction-address field is ignored. Execution resumes at PC. |
| `$1` | The PC field is **not** used. SP = SP + 8 on the currently active stack, *then* SR = the image read (this may change S and M and so switch stacks), then RTE **starts again from 6.1** on whichever stack is now active: it reads a new SR image and format word there and acts on that format. |

- Order matters in every case: the stack pointer that is incremented
  is the one that was active *before* the SR image is loaded; the new
  SR takes effect afterwards. (UM figure 6-7 draws the increments as
  "+6" after a post-increment read of the SR word, with a second "+6"
  after the PC read that cannot be meant literally; the text's totals
  of 8 and 12 bytes are what counts.)
- The usual throwaway case: the `$1` frame is on the interrupt stack,
  its SR image has S = 1 and M = 1, so after loading it the master
  stack is active and the `$0` frame there is processed next. But the
  frame found after a throwaway frame may be of any format, including
  another throwaway frame, and may be on any of the three stacks
  (ISP, MSP, or, if the throwaway SR image had S = 0, the USP:
  derived from the manual's "any of the three system stacks").
- `[UNDEF]` (U-X-22) If the throwaway frame's SR image has S = 0, RTE
  continues reading a frame from the user stack; the manual does not
  say which function code (user or supervisor data) those reads use,
  nor whether RTE's continuation is still "privileged". Suggestion:
  continue, using the address space selected by the current S bit.
- The whole SR is loaded: T1, T0, S, M, I2-I0 and the condition codes.
  `[UNDEF]` (U-X-23) Bits of the image that are not implemented in
  the SR (bits 11, 7, 6, 5) are presumably discarded and read back as
  zero; the manual does not say.
- After RTE: A7 is USP if the new S = 0; MSP if S = 1 and M = 1; ISP
  if S = 1 and M = 0. The instruction stream is refilled from the new
  PC using the new privilege level's program space. If the new SR has
  a lower interrupt mask, a waiting interrupt is recognised by the
  level comparison at the next boundary. Tracing: 3.9 rule 1.
- If the restored PC is odd: address error (3.3).

### 6.3 Formats `$A` and `$B`

1. Check the format code (done in 6.1).
2. Long frame only: compare the version nibble (bits 15-12 of the word
   at `+$36`) with the processor's own. Different: format error
   (3.10), frame left intact.
3. Read from both ends of the frame to make sure all of it is
   accessible. A bus error here is an ordinary bus error exception;
   its frame is pushed below the frame being checked, which stays
   intact.
4. Load the whole frame into internal state and deallocate it (SP +
   32 or + 92), and load SR and PC from it. **A bus error during this
   loading halts the processor** (double bus fault, 7.6).
5. Resume according to the SSW:

   | SSW state in the frame | what RTE does |
   | --- | --- |
   | DF = 1, RM = 0 | Reruns the faulted data access (address, size, direction, function code as recorded). For a write, the data comes from the data output buffer. |
   | DF = 1, RM = 1 | Reruns the **entire** read-modify-write instruction (TAS, CAS or CAS2). |
   | DF = 0, RW = 1 | No rerun. The value in the data input buffer (long frame) is taken as the data that was read. |
   | DF = 0, RW = 0 | No rerun. The write is assumed to have been done (or no data fault happened). |
   | DF = 0, RM = 1 | The whole read-modify-write instruction is assumed to have been completed by software, including its condition codes (in the stacked SR) and register results, even if the fault was on its first read. |
   | RC = 1 and FC = 1 (or RB = 1 and FB = 1) | Reruns the instruction fetch for that stage, in the program space of the privilege level given by the S bit of the frame's SR image. |
   | RC = 1 and FC = 0 (or RB = 1 and FB = 0) | May or may not run a fetch for that stage, depending on whether the word is needed. |
   | RC = 0 (or RB = 0) | The stage image in the frame is accepted as the valid instruction word; no fetch is run for it. |

   Then the suspended instruction continues from where it stopped
   (long frame), or execution continues with the next instruction
   (short frame).
6. If a rerun cycle faults again, the old frame has already been
   deallocated; a new bus error or address error frame is pushed and
   exception processing proceeds normally (not a double fault).

What software may rely on (the manual's recovery contract):

- **Rerun by RTE:** fix the cause (for example map the page) and
  execute RTE with the frame unchanged. The faulted cycles are rerun
  and the instruction completes. Not possible for address errors.
- **Completion by software:** the handler performs the access itself
  and clears the corresponding flag:
  - instruction stream: for each stage whose rerun bit is set and
    which it repairs, copy the instruction word from the stage's
    address (5.5), in the program space given by the stacked S bit,
    into the stage image in the frame, and clear RB or RC. Leave FB
    and FC alone.
  - data write (DF = 1, RM = 0, RW = 0): write the data output
    buffer's value, of the recorded size, to the data cycle fault
    address in the recorded address space; clear DF.
  - data read (DF = 1, RM = 0, RW = 1; long frame): read the recorded
    size from the fault address and space, store it right-justified
    in the data input buffer; clear DF.
  - read-modify-write (RM = 1): read the opcode at the stacked PC to
    find which instruction it is, emulate the whole instruction
    (up to four long-word transfers for CAS2), put the resulting
    condition codes in the stacked SR and the results in the
    registers, clear DF.
  - address error: must be repaired this way (the stage images), never
    by rerun.
- Everything else in the frame must be returned unchanged.

Consequences for a new core (a note for the designer, not from the
manual): the real chip resumes a faulted instruction in mid-flight
from microcode state held in the internal fields. A new core cannot
and need not reproduce those bits, but to honour the contract above
it must (a) record PC, SSW, fault address, output data and the stage
images truthfully; (b) on RTE, honour DF/RB/RC as tabulated, including
"DF cleared means use the data input buffer / skip the write"; (c)
keep whatever it needs to complete or correctly re-execute the
interrupted instruction in the internal fields; (d) use the version
nibble to reject frames it did not write. How far to go (full
mid-instruction continuation, or restart of the instruction with the
software-completed access substituted) is a design decision for S3
and must be documented there; operating-system software for the Amiga
does not normally use bus fault recovery `[GK]`.

### 6.4 Format `$9`

On the real chip RTE restores SR, PC, the instruction address and the
internal registers, deallocates 20 bytes, and then reads the
coprocessor's response register to learn how to continue the
coprocessor instruction. `[UNDEF]` (U-X-24, project decision) With no
coprocessor interface this cannot be done. Suggestion: treat format
`$9` as an invalid format in this core (format error, vector 14), and
document it as a deviation.

---

## 7. Bus-related behaviour the memory interface must support

This section records architectural facts from UM section 5. The core
will have its own interface (`docs/INTERFACE.md`); signal names and
bus-state timing of the real chip are not requirements.

### 7.1 Address spaces (function codes)

| FC2 FC1 FC0 | value | space |
| --- | --- | --- |
| 0 0 0 | 0 | undefined, reserved by the manufacturer |
| 0 0 1 | 1 | user data |
| 0 1 0 | 2 | user program |
| 0 1 1 | 3 | undefined, reserved for the user's definition |
| 1 0 0 | 4 | undefined, reserved by the manufacturer |
| 1 0 1 | 5 | supervisor data |
| 1 1 0 | 6 | supervisor program |
| 1 1 1 | 7 | CPU space |

- Instruction-stream reads use the program space of the current
  privilege level; operand reads and writes use the data space of the
  current privilege level. (Which accesses of PC-relative operands
  count as program or data is covered in `addressing.md`.)
- All exception processing accesses are supervisor: stacking and
  vector reads in supervisor data space (5); the two reset vectors in
  supervisor program space (6).
- MOVES can produce any of the eight codes, from SFC or DFC, including
  CPU space (7).

### 7.2 Misaligned operands

- Instruction words and extension words must be at even addresses (an
  odd one is an address error, 3.3). The real chip fetches
  instructions as whole long words from addresses divisible by 4.
- Data operands may be at any address. On the real chip's 32-bit bus
  an operand that crosses a long-word boundary takes more than one
  bus cycle:

  | operand | address modulo 4 | bytes moved per bus cycle on a 32-bit port | cycles |
  | --- | --- | --- | --- |
  | byte | any | 1 | 1 |
  | word | 0, 1, 2 | 2 | 1 |
  | word | 3 | 1 + 1 | 2 |
  | long | 0 | 4 | 1 |
  | long | 1 | 3 + 1 | 2 |
  | long | 2 | 2 + 2 | 2 |
  | long | 3 | 1 + 3 | 2 |

  (On 16-bit and 8-bit ports the real chip needs up to 3 and 4 cycles
  for a long word; dynamic bus sizing is a property of the real bus,
  not required here.) The bytes are always transferred in ascending
  address order, most significant byte of the operand first.
- Requirement for the new interface: an access of 1, 2 or 4 bytes at
  any byte address must work, either in the core (splitting it) or in
  the adapter; `docs/INTERFACE.md` must say which. A bus error on
  **any** part of a split access is a bus error for the instruction;
  a write may by then have been partly performed. `[UNDEF]` (U-X-20):
  which address and size are recorded in the fault frame for a later
  part.
- A device must only be accessed in the bytes actually addressed (the
  real chip provides size and low address bits so that byte enables
  can be formed): a byte or word write must not disturb neighbouring
  bytes.

### 7.3 Read-modify-write

TAS, CAS and CAS2 are the only instructions that use indivisible
read-modify-write sequences. The real chip asserts a lock indication
(RMC) from the start of the first read to the end of the last write
and does not grant the bus to another master in between.

| instruction | locked sequence |
| --- | --- |
| TAS (memory operand) | read the byte; write the byte back with bit 7 set. Always both. |
| CAS | read the operand (1, 2 or 4 bytes; possibly split, 7.2); compare; if equal, write the update value to the same address. If not equal, no write cycle occurs and the lock is released. |
| CAS2 | read operand 1; read operand 2; compare both; if both equal, write update 1 then update 2. If not, no writes. All of it under one lock. |

- A bus error inside the sequence is recorded with RM = 1 in the SSW;
  recovery is by rerunning or emulating the whole instruction (6.3).
- A retry request during a locked sequence retries the single cycle
  with the lock still held.
- Requirement for the new interface: an indication, valid for every
  bus cycle of the sequence, that the cycle belongs to a locked
  read-modify-write, so that the adapter can keep other masters out.

### 7.4 CPU-space cycles

Function code 7. Address bits 19-16 give the type; the other address
bits carry parameters, not a memory address.

| type (A19-A16) | use | address layout | in this core |
| --- | --- | --- | --- |
| `$0` | breakpoint acknowledge | bits 4-2 = breakpoint number; all other bits 0 | optional (3.12) |
| `$1` | access level control (external MMU; used by CALLM/RTM) | bits 6-0 = MMU register; other bits 0 | not used (CALLM/RTM out of scope) |
| `$2` | coprocessor communication | bits 15-13 = coprocessor number; bits 4-0 = coprocessor register; other bits 0 | not used |
| `$F` | interrupt acknowledge | all bits 1 except bits 3-1 = level | required (3.11) |
| others | reserved | | |

### 7.5 Ending a bus cycle: normal, bus error, retry, halt

Summary of what the real chip's termination inputs mean:

| termination | effect |
| --- | --- |
| normal acknowledge | cycle complete, continue |
| normal acknowledge with halt asserted | cycle completes, then bus activity pauses until halt is released (single-stepping the bus); instructions needing no bus may continue; interrupts are not serviced meanwhile |
| bus error (alone; instead of, with, or shortly after the acknowledge) | cycle ends; bus error exception, immediately for data, deferred for instruction fetches (3.2). During an interrupt acknowledge: spurious interrupt. During a breakpoint acknowledge: illegal instruction. |
| bus error together with halt | **retry**: cycle ends, and when both are released the same cycle is run again with the same address, size, function code and data. A retried cycle is not a bus error and does not count towards a double bus fault. It may be repeated indefinitely. |
| autovector request | only during an interrupt acknowledge (3.11) |

- A bus error that arrives after the normal acknowledge of a read
  means the data just read was bad; it is still a bus error for that
  cycle.
- Requirements for the new interface: any number of wait states; a bus
  error response; for the interrupt acknowledge the three responses of
  3.11. A retry response is a feature of the real bus that the adapter
  can implement on its own side by simply not completing the cycle
  until it has retried; it need not be a core input (design note).

### 7.6 Double bus fault and the halted state

A double bus fault is:

- a bus error or an address error during the exception processing of
  a bus error, an address error, or reset (for example a bus error
  while pushing the bus fault frame, a bus error reading vector 2, an
  odd address in vector 2 or 3, a bus error reading the reset
  vectors); or
- a bus error while RTE is loading internal state from a bus fault
  frame (6.3 step 4).

Effect: the processor enters the halted state, indicates it on an
output, does not try to change memory, and stays there until an
external reset.

Not a double bus fault: a second bus or address error after the first
one's exception processing has finished (that is, once its handler
has started executing); any retried cycle; a bus error during the
exception processing of anything *other* than a bus error, address
error or reset (that is an ordinary bus error exception, 4.2 rule 4).

`[ERRATUM?]` (U-X-25) UM section 2 says, more broadly, that a bus
error or address error "while in the exception processing state"
halts the processor. UM 5.5.4, 6.1.2 and 6.1.3 restrict this to the
exception processing of a bus error, address error or reset, and UM
6.1.11 explicitly describes a bus error during *trace* exception
processing being handled normally. Believed: the restricted
definition above.

### 7.7 Reset input, reset output, the RESET instruction

- **Reset input.** Resets the processor (3.1). On the real chip it
  must be held for at least 520 clocks at power-up; 10 clocks are
  enough to reset the processor's logic, the longer figure exists so
  that the input outlasts a RESET instruction that may be executing.
  The pin is bidirectional and open-drain on the real chip; a new
  core should have separate reset input and reset output.
- **RESET instruction** (privileged). Drives the reset output active
  for 512 clock periods. It is not a reset exception: no processor
  register is affected (SR, PC, VBR, CACR, the cache, all data and
  address registers keep their values), and execution continues with
  the next instruction once the 512 clocks have elapsed. External
  devices are considered reset when the instruction completes.
- An external reset that arrives while a RESET instruction is
  executing must, on the real chip, extend at least 8 clocks beyond
  the instruction's own reset period to reset the processor. For a
  core with a separate reset input this special case disappears: the
  input always resets the core (design note).
- `[UNDEF]` (U-X-26, project decision) The 512-clock figure is in
  units of the real chip's clock. This core's clock is different and
  cycle-exact timing is out of scope; the length of the reset output
  pulse should be a parameter chosen to satisfy the Amiga's hardware
  (to be fixed in `docs/INTERFACE.md`).

---

## 8. Privilege and the three stack pointers

- **S bit (SR bit 13):** 1 = supervisor, 0 = user. In user mode the
  privileged instructions (3.7) trap, and bus accesses carry the user
  function codes.
- **M bit (SR bit 12):** meaningful only while S = 1: 1 = master
  mode, 0 = interrupt mode. Both are supervisor privilege; M does not
  affect which instructions may execute. After reset M = 0.
- **A7 selection:**

  | S | M | register used as A7 / SP |
  | --- | --- | --- |
  | 0 | any | USP |
  | 1 | 0 | ISP |
  | 1 | 1 | MSP |

  The switch takes effect whenever S or M change, by any means.
  Every reference to A7, explicit or implicit (stack pushes and pops,
  LINK/UNLK, exception stacking), uses the register selected at that
  moment.
- **What sets S:** only exception processing (every exception, step
  1) and reset. There is no instruction that raises privilege other
  than by causing an exception; TRAP #n is the intended controlled
  entry.
- **What can clear S (and change M, T, I):** the privileged
  instructions MOVE to SR, ANDI to SR, EORI to SR, ORI to SR, RTE
  (and STOP, which also loads the whole SR). After any of them the
  instruction stream is refilled from the address space of the new
  privilege level.
- **What changes M:** those same instructions; reset (clears it); and
  interrupt exception processing, which saves M in the stacked SR and
  then clears it (with the throwaway frame, 3.11). No other exception
  changes M: a trap, fault or trace taken with M = 1 stacks on the
  master stack and stays in master mode.
- The inactive stack pointers are reached with MOVE USP (USP) and
  MOVEC (USP, MSP, ISP), described in the instruction files.

---

## 9. Out of scope, and what follows from it

| left out by the project | consequences in this part |
| --- | --- |
| Coprocessor interface | Every line-F opcode takes vector 11 (3.6). Vector 13 (protocol violation) and vectors 48-58 are never generated internally. Frame `$9` is never pushed; RTE's handling of it is a project decision (6.4). cpTRAPcc never reaches vector 7. Coprocessor pre-, mid- and post-instruction exceptions do not exist, so interrupts are only ever taken at instruction boundaries, and priority rank 4.0 is empty. CPU-space type `$2` cycles are never run. cpSAVE/cpRESTORE privilege: U-X-8. |
| CALLM and RTM | They take the trap the project assigns (see the instruction files). Their format errors never occur; CPU-space type `$1` cycles are never run. |
| Cycle-exact timing | The number of prefetched words, the order of bus cycles within exception processing, the debounce of the interrupt inputs, the reset pulse length, and how many clocks any of this takes are the designer's choice. |
| Real-chip internal state | The "internal" fields of frames `$A` and `$B` and the version nibble are this core's own (5.5, 6.3). Frames written by a real MC68020 cannot be resumed by this core and vice versa; the version check is the guard. |
| Real bus protocol | Dynamic bus sizing, the halt input, bus arbitration and retry are properties of the real pins; only the architectural needs listed in section 7 carry over to the new interface. |

---

## Undefined or unclear points

1. **U-X-1** `[UNDEF]` State of the stack pointer and of a partly
   written frame when a bus error interrupts the stacking (or vector
   fetch) of another, non-fault exception, and how the interrupted
   exception is completed after the bus error handler returns (UM
   6.1.11, printed 6-18). Suggestion: decrement SSP by the frame size
   before writing; on a fault, take the bus error with a frame whose
   PC is the same as the abandoned exception would have stacked, and
   document that the abandoned exception is lost unless its cause
   persists.
2. **U-X-2** `[ERRATUM?]` CACR at reset: text clears E and F only (UM
   printed 6-4), flowchart clears the whole register (figure 6-1,
   printed 6-5). Believed equivalent: CACR reads `$00000000`.
3. **U-X-3** `[UNDEF]` Effect of reset on the condition codes, data
   and address registers, USP, MSP, SFC, DFC, CAAR: not stated (UM
   6.1.1). Suggestion: unchanged by reset.
4. **U-X-4** `[UNDEF]` Address error details: frame format, exact
   stacked PC, whether the transferring instruction's side effects
   are complete, where the odd address is recorded (UM 6.1.3, 6.2,
   printed 6-6, 6-22). To be settled with the oracles.
5. **U-X-5** `[UNDEF]` Untaken branch to an odd target: address error
   or not (UM 6.1.3). Suggestion: no.
6. **U-X-6** `[UNDEF]` Valid first word with invalid extension word:
   the definition of "illegal instruction" covers only first words
   and MOVEC's register field (UM 6.1.5, printed 6-7). Per-case
   decisions in the instruction and addressing files.
7. **U-X-7** `[ERRATUM?]` The paragraph about line-F words with bits
   11-9 = `000` being MMU instructions, with privilege violation in
   user mode (UM 6.1.5, printed 6-7), does not fit a 68020. Believed:
   plain line F.
8. **U-X-8** `[UNDEF]` cpSAVE/cpRESTORE encodings in user mode with no
   coprocessor: privilege violation or line F (UM 6.1.6, printed
   6-8). Suggestion: privilege violation in user mode, line F in
   supervisor mode.
9. **U-X-9** `[UNDEF]` Order of the privilege check against other
   validity checks (UM 6.1.5, 6.1.6). Suggestion: invalid first word
   gives illegal instruction; otherwise privilege violation before
   extension words are examined.
10. **U-X-10** `[UNDEF]` T1,T0 = 1,1 is reserved (UM table 6-2,
    printed 6-9; PRM figure 1-8). Suggestion: behave as T1 = 1 (trace
    every instruction); the bits are stored and read back as written.
11. **U-X-11** `[UNDEF]` Exact membership of "change of flow" for
    trace mode T0: untaken Bcc/DBcc, MOVEC, MOVE to CCR, MOVE USP and
    others not named (UM 6.1.7, printed 6-9; PRM 3.3.5, printed
    3-21, for NOP). Suggestions in the table of 3.9.
12. **U-X-12** `[ERRATUM?]`/`[UNDEF]` STOP and trace: PRM (printed
    6-85) says T0 = 1, T1 = 0; UM (printed 6-10) says T1,T0 = 1,0.
    Believed: UM. Whether STOP is traced in change-of-flow mode is
    not stated; suggestion: yes.
13. **U-X-13** `[ERRATUM?]` Trace of a trapping instruction: after
    the trap handler's RTE (UM 6.1.4, printed 6-6) or immediately
    after the trap's exception processing (UM 6.1.7 and 6.1.11,
    printed 6-9, 6-20). Believed: immediately after.
14. **U-X-14** `[ERRATUM?]` Format error frame: short bus fault frame
    (UM 6.1.8, printed 6-10) or four-word frame `$0` (UM table 6-5,
    printed 6-27, and 6.1.12, printed 6-22). Believed: `$0`.
15. **U-X-15** `[UNDEF]` Interrupt request withdrawn or changed
    between becoming pending and being acknowledged; which level is
    serviced (UM 6.1.9, printed 6-11 to 6-17). Suggestion in 3.11.
16. **U-X-16** `[ERRATUM?]` SR image in the throwaway frame: master
    copy with S forced to 1 (UM text, printed 6-17) or the current SR
    after step 1 (UM figure 6-5, printed 6-16). Believed: the text.
17. **U-X-17** Project decision: whether the interface carries the
    breakpoint acknowledge cycle or BKPT always traps as illegal (UM
    6.1.10, 5.4.2).
18. **U-X-18** `[UNDEF]` Value of the version nibble in the long
    frame: not given (UM 6.1.8, 6.1.12). The core picks its own
    constant and rejects others.
19. **U-X-19** `[ERRATUM?]` Offset of the version word: figure label
    suggests `+$38`, text and arithmetic say `+$36` (UM table 6-5,
    printed 6-28; PRM figure B-12, printed B-8). Believed: `+$36`.
20. **U-X-20** `[UNDEF]` Data cycle fault address and SSW size for a
    fault on a later part of a split (misaligned) access (UM 5.2.2,
    6.2.1, 6.2.2). Suggestion: record the address and remaining size
    of the part that faulted, as the real bus cycle would have had
    them.
21. **U-X-21** `[UNDEF]` Encoding of the SSW SIZE field (UM figure
    6-8, printed 6-23). Suggestion: the size-signal encoding of UM
    table 5-2 (`01` byte, `10` word, `11` three bytes, `00` long).
22. **U-X-22** `[UNDEF]` RTE continuing after a throwaway frame whose
    SR image clears S (UM 6.1.12, printed 6-20). Suggestion in 6.2.
23. **U-X-23** `[UNDEF]` Unimplemented SR bits in a restored SR image
    (UM 6.1.12). Suggestion: ignored, read as zero.
24. **U-X-24** Project decision: RTE on a format `$9` frame without a
    coprocessor interface (UM 6.1.12, printed 6-21). Suggestion:
    format error.
25. **U-X-25** `[ERRATUM?]` Scope of "double bus fault": any
    exception processing (UM section 2, printed 2-1) or only that of
    bus error, address error and reset (UM 5.5.4, 6.1.2, 6.1.3,
    6.1.11). Believed: the latter.
26. **U-X-26** Project decision: length of the RESET instruction's
    output pulse in this core's clocks (UM 5.8, printed 5-77: 512
    clocks of the real chip).
