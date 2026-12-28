# The restart sweep: bus errors at every bus cycle of 248 instruction forms

Session of 20 December 2026 (row A15 of `docs/PLAN.md`; step 2 of `docs/STUDY_68030.md` 8.2). **Test bench
only: no RTL and no microcode was changed.** It runs today's core, with the FPU, in Verilator.

The question: an MMU turns page faults into bus errors, and the owner's target programs (WHDLoad, the MMU
libraries) return from them in two ways. How does this core, which runs a faulted instruction again from its
start instead of continuing it, behave under each? `docs/ARCH.md` section 15 lists limits and the study's
4.6.1 reasons about eight cases (rows a to h); here they are run.

    make -C tb restart          (or: sh tb/restart/run.sh)

About 100 seconds: 8,706 runs of the core in the sweep proper (64.4 million clocks), and the same twice more
for the must-fail runs. It ends with status 0 when the results equal `expect.txt`. **The holes it finds are
the expectation**: the file records today's behaviour, right and wrong, so that a change shows.
`sh tb/restart/run.sh keep` writes the file again.

## What it does

`gen.py` holds the forms: 248 instructions with their operands, each in a block of code of its own.
`rt.s` is the run-time on the core: start-up, the bus error handler in its modes, a trace handler, a handler
for every other vector, and an epilogue that writes the end state to memory. `tb_restart.cpp` is the bench:
memory on both ports (hits in 2 clocks), the injection, the frame check and the comparison. `report.py`
makes the compact result file and the tables below.

For each form, with trace off and with trace on (T1 set for the instruction):

1. **A run without a fault.** The bench records the data port's cycles from the instruction's start to the
   start of the next instruction (its own exception's frame and vector read included), the long words fetched
   from its block, and the end state.
2. **Handler 1, repair and return.** One run for each data cycle: the bus error is given once, at that cycle.
   One run for each fetched long word: its first fetch gets the bus error. The handler does nothing and
   returns with RTE, so the cycle is run again and succeeds. This is a page fault that the handler repaired.
3. **Handler 2, complete and leave the fault in place.** The fault stays: every access that touches the
   protected bytes gets a bus error, from the instruction's start to the epilogue, except while the handler
   itself is at work. Three kinds of protected range: the bytes of one access of the form; a whole **page of
   256 bytes** (the smallest page of a 68030) that the form touches; one long word of the instruction stream.
   The handler does what the manual gives software for completing a cycle (MC68020 User's Manual, the section
   on bus fault recovery): for a read it reads the value itself, puts it into the long frame's data input
   buffer and clears DF; for a write it writes the data output buffer to the fault address in the size the
   status word gives and clears DF; for a fetch fault it puts the words into the frame's images of stages C
   and B and clears FC, RC, FB and RB (stage B's address: PC + 4 in a short frame, the long word at `+$24` in
   a long one). It treats a read-modify-write cycle like any other.
4. **The frame of every fault taken** is checked against `ARCH.md` section 15: format `$A` or `$B`, vector
   offset `$008`, version word `$1008` in a long frame, the special status word (`$3100` + RM + RW + size +
   function code for a data fault, `$B000` for a fetch fault), the fault address, the data output buffer of a
   write, a long frame for every read, and the stacked SR.
5. **The end state** is compared with the run without a fault: D0 to D7, A0 to A7, CCR, FP0 to FP7, FPCR,
   FPSR, FPIAR, SR, USP, SSP, the two data areas (8 KB), the stack above the final stack pointer, the number
   of trace exceptions and the PC of the last one, and vector, SR, PC and format word of an exception the
   instruction takes itself.

The verdicts: **ok**; **nofault** (the bus error was given but no exception followed: a prefetch that was not
used); **WRONG** (the run ended and the state differs; the letters say where: `r` registers, `c` flags, `f`
FPU, `s` SR or a stack pointer, `t` trace, `e` the instruction's own exception, `m` memory, `k` the stack's
contents); **NEVER** (more bus errors than six times the form's cycles plus 12: it does not end); **HALT**
(the core's `halted` output: a double bus fault); **WILD** (an access outside the bench's memory); **na**
(not run: the protected range is in the supervisor stack that is in use, and both target programs require
that stack to be valid).

Tests run in user state unless the instruction is privileged or is meant to push on the supervisor stack.
A form in supervisor state has the stack under test as its supervisor stack, so the bus error frames are
pushed below it.

### Does a pass mean anything?

`run.sh` runs the sweep twice more with a broken handler and requires that each is noticed:

| Broken handler | Wrong ends, trace off | With the right handler |
|---|---|---|
| "Repair" that clears DF for a write it did not do (the write is lost) | 191 | 44 |
| "Complete" that supplies a read's value with one bit changed | 397 | 1 |

A run with 0 to 3 random wait clocks on both ports (`tb_restart ... -w 3`) gave the same verdict at every one
of the 8,478 points; only the frame formats and stacked PCs of late write faults moved, as section 15 says
they may. The expectation is for no wait clocks.

## Results

20 December 2026, `main`'s RTL at 89dbb58, the core with the FPU (`+define+CR68020_FPU`).

| Handler and injection point | Trace | Points | ok | nofault | WRONG | NEVER | HALT | WILD | na |
|---|---|---|---|---|---|---|---|---|---|
| repair; a data cycle of the form | off | 707 | 636 | 0 | 44 | 0 | 24 | 3 | 0 |
| repair; a data cycle of the form | on | 707 | 475 | 0 | 205 | 0 | 24 | 3 | 0 |
| repair; a cycle of the trace exception itself | on | 1,210 | 0 | 0 | 1,210 | 0 | 0 | 0 | 0 |
| repair; a fetch | off | 955 | 667 | 287 | 1 | 0 | 0 | 0 | 0 |
| repair; a fetch | on | 955 | 305 | 649 | 1 | 0 | 0 | 0 | 0 |
| complete; the bytes of one access stay faulting | off | 643 | 412 | 0 | 1 | 116 | 0 | 3 | 111 |
| complete; the bytes of one access stay faulting | on | 643 | 263 | 0 | 150 | 116 | 0 | 3 | 111 |
| complete; a page of 256 bytes stays faulting | off | 374 | 274 | 0 | 0 | 76 | 0 | 1 | 23 |
| complete; a page of 256 bytes stays faulting | on | 374 | 147 | 0 | 127 | 76 | 0 | 1 | 23 |
| complete; a long word of the instruction stream stays faulting | off | 955 | 0 | 285 | 0 | 291 | 379 | 0 | 0 |
| complete; a long word of the instruction stream stays faulting | on | 955 | 0 | 285 | 0 | 291 | 379 | 0 | 0 |

No run hung. 88 of the 248 forms have at least one point that does not end right with trace off, the fetch
points of handler 2 not counted (there every form fails).

### The frames

64,026 bus fault frames in 6,656 runs were checked.

| Field | Result |
|---|---|
| Format, vector offset, version word | as section 15 says, in every frame |
| Special status word, fault address, data output buffer | as section 15 says, in every frame: no difference in 64,026 |
| A read fault comes with a long frame | every one |
| **RC and RB** (row f of 4.6.1) | **set in 43,124 of 43,124 data fault frames**, as section 15 says. A handler cannot tell from them whether a prefetch is pending |
| Stacked SR | differs from the instruction's SR in the first frame of 412 runs. All are forms that change SR before the faulted cycle (RTE, MOVE to SR) or runs in which the trace handler had already switched trace off; see R5 |
| Stacked PC and format of a run's first frame | data faults: long frame with the instruction's PC 2,390, long with a PC behind it in the form's block 1,536, short at a boundary 371, long elsewhere 45. Fetch faults: short with the faulted instruction's PC 992 and with the next one's 393, long 929 |
| Stage images (`+$0C`, `+$0E`), stage B address (`+$24`) | not written (section 15); the handler's fall-back for the address is PC + 4. It makes no difference to the result: RTE does not read them |

So the frame is what `ARCH.md` promises, and a handler written for the chip finds the fault address, the
direction, the size, the function code and the data where it expects them. What it cannot do is hand
instruction words back.

### By class of form, trace off

"Right" is ok or nofault; na points are left out.

| Class | Forms | Repair, data cycles | Complete, one access | Complete, a page |
|---|---|---|---|---|
| MOVE memory to memory, 10 source by 7 destination modes, and misaligned or page-crossing operands | 69 | 161 of 161 | 161 of 161 | 164 of 164 |
| one read (MOVE, ADD, CMP, TST, BTST, CHK in bounds, MOVE to SR and CCR, MOVES, MULS, DIVS, LEA and JMP through a pointer) | 21 | 22 of 22 | 22 of 22 | 22 of 22 |
| one write (MOVE, CLR, Scc, MOVE from SR and CCR, MOVES, a MOVE of an immediate to each destination mode) | 15 | 16 of 16 | 16 of 16 | 16 of 16 |
| read and write of one operand (ADDQ, NOT, NEG, shifts, ADD, OR, EORI, ADDI, BCHG, BSET, NBCD; through a pointer) | 15 | 31 of 31 | 16 of 16 | 17 of 17 |
| pushes (PEA, JSR, BSR, LINK) | 7 | 9 of 9 | 9 of 9 | 9 of 9 |
| pops (RTS, RTD, UNLK) | 3 | 2 of 3 | 2 of 3 | 2 of 3 |
| two pops (RTR, RTE of frames `$0`, `$1`, `$2`) | 5 | 14 of 16 | 2 of 2 | 0 of 1 |
| two reads in different pages (CMPM, CMP2, CHK2) | 6 | 12 of 12 | 12 of 12 | 6 of 9 |
| two reads and a write (ADDX, SUBX, ABCD, SBCD, PACK, UNPK) | 7 | 21 of 21 | 15 of 16 | 12 of 14 |
| **both operands in one page** (CMPM, ADDX, ABCD, MOVE, a pointer and its operand, a stack and an operand) | 10 | 23 of 23 | 20 of 20 | **5 of 10** |
| **MOVEM from memory** | 8 | 42 of 45 | 36 of 39 | **0 of 8** |
| **MOVEM to memory** | 7 | 41 of 41 | **6 of 35** | **0 of 7** |
| **MOVEP** from memory, to memory | 2, 2 | 6 of 6, 6 of 6 | 6 of 6, **2 of 6** | **0 of 2, 0 of 2** |
| **TAS, CAS** | 6 | 11 of 11 | **0 of 6** | **0 of 6** |
| **CAS2** | 4 | 10 of 12 | **0 of 8** | **0 of 8** |
| **bit field over five bytes**, reading (BFTST, BFEXTU, BFEXTS, BFFFO) | 4 | 8 of 8 | 8 of 8 | **0 of 4** |
| **bit field over five bytes**, writing (BFCHG, BFSET, BFCLR, BFINS) | 7 | 24 of 28 | **7 of 14** | **0 of 7** |
| bit field in up to four bytes | 4 | 7 of 7 | 4 of 4 | 4 of 4 |
| the instruction's own exception (TRAP, TRAPcc, ILLEGAL, line F, privilege, CHK, CHK2, zero divide, address error) | 15 | **28 of 87** | 8 of 8 | 6 of 7 |
| FPU, one long word or less (FMOVE.S/.L/.W both ways, FPCR, FPSR, a null FRESTORE) | 8 | 8 of 8 | 8 of 8 | 8 of 8 |
| **FPU, reads of two or three long words and more** (.D, .X, .P, FMOVEM, FRESTORE) | 13 | 52 of 52 | 46 of 46 | **2 of 13** |
| **FPU, writes of two long words and more** (.D, .X, .P, FMOVEM, FSAVE) | 10 | 82 of 82 | **6 of 67** | **1 of 10** |

## What it shows

### Handler 2, complete and leave the fault in place (rows a to h of the study's 4.6.1)

| Row | The study's reasoning | The simulation |
|---|---|---|
| a | one completed read works | **Confirmed.** Every form with one read from the protected range ends right, 100 % of the points, also under trace |
| b | one completed write works when it is the instruction's last access | **Confirmed**, and wider than reasoned: a read and a write of the **same** operand (ADDQ, NOT, a shift, BCHG on memory) both complete, 16 of 16 and 17 of 17; and so does a MOVE from memory to memory with source and destination in one protected page, in the three such forms; and the 69 memory-to-memory forms with source and destination in different pages end right at all 164 page points. The read is replaced on the second run and the write is then the last access |
| c | two completed reads in one instruction never end | **Confirmed: NEVER.** Every form that reads twice from the protected page: MOVEM from memory (8 of 8 forms), MOVEP from memory, CMPM, ADDX and ABCD with both operands in the page, a pointer and its operand in the page, CMP2 and CHK2 (two bounds), a bit field over five bytes, RTR, PACK, FMOVE of a double, extended or packed value, FADD.D, FMUL.X, FTST.X, FMOVEM of registers and of control registers, FRESTORE |
| d | a completed write followed by another access never ends | **Confirmed: NEVER.** MOVEM to memory at every write but the last (29 of 35 points), MOVEP to memory, UNPK, CAS2, the writing bit fields over five bytes, FMOVE of a double, extended or packed value to memory, FMOVEM, FSAVE (61 of 67 points) |
| e | a completed instruction fetch never ends | **Confirmed, and worse than reasoned.** Of the 670 points where the faulted word is used, none ends right. 291 never end (the faulted long word holds an extension word or the next instruction). **379 end with the core halted** (the long word holds the instruction's first word): the fetch for the instruction that RTE returns to faults while the core still counts itself inside bus fault processing (section 15: `bfm` is cleared when the next instruction is dispatched), and that is a double bus fault. Only a reset ends it |
| f | RC and RB always set | **Confirmed**: 43,124 of 43,124 |
| g | TAS, CAS, CAS2 completed by the handler are run again | **NEVER**, 14 of 14 points with the bytes protected. The handler here completes the read like any other read; with RM set RTE does not hand the value over, so the read faults again. A handler that emulates the whole instruction and moves the stacked PC behind it (section 15's advice) was not tried |
| h | a write fault under trace loses the trace exception | **Confirmed.** Under trace the trace exception of the writing instruction is not taken at 157 points where a write of the form is faulted and repaired (those taken at the boundary: the instruction's last write); at 138 others the fault is inside the instruction and the trace exception is kept. With handler 2 the same: 149 and 127 points. The lost exception is taken one instruction late. Completed **reads** keep their trace exception |

### Handler 1, repair and return (what virtual memory needs)

1,662 points with trace off; 1,590 end right (95.7 %), 24 halt as the architecture defines, and 48 are
restart holes in 17 instructions:

| # | Hole | Points | Result | In section 15? |
|---|---|---|---|---|
| R1 | MOVEM from memory with the base register in the list, a read faulting after the base was loaded | 3 (2 forms) | WILD: runs again from the loaded value | yes |
| R2 | CAS2, and BFCHG, BFSET, BFCLR over five bytes: **the first of the two writes** faults. RTE runs the write again and then the instruction again, which now sees the changed memory: CAS2 fails its compare, BFCHG flips its fifth byte back, BFSET and BFCLR give wrong flags. A fault at the second write is right (it is the last access) | 6 (6 forms; BFINS is right) | WRONG: memory, registers or flags | yes, but described as "first write succeeded, second faulted". It is the other way round: the first write's fault is inside the instruction, the second's is at the boundary |
| R3 | An exception the instruction takes itself, with a fault in the second or a later push of its frame or in the vector read: **the supervisor stack pointer ends 2, 4 or 6 bytes too low** (the undo log holds two of the frame's three or four pushes); and (An)+ of the operand is stepped again, so DIVU (A1)+ by zero divides by the next word and no longer traps (DIVS -(A1) likewise) | 35 (12 forms) | WRONG: SSP; registers | the second half, yes. **The stack pointer is new** |
| R4 | **RTD**: the read of the return address faults. The displacement has been added to the stack pointer and is added again (it is a word from the stream, not a constant, so rule 22 does not log it) | 1 | WRONG: reads a wrong return address (here an odd one: address error); SP 8 too high | **new** |
| R5 | **RTE**, frame `$0` or `$2`: the read of the PC faults after the SR was loaded. The bus fault frame stacks the **new** SR and RTE runs again under it: for a return to user state, a privilege violation | 2 | WRONG | **new** |
| R6 | **LINK.L**: the fetch of the displacement's second word faults after A5 was pushed and loaded; the second run pushes the new A5 | 1 (a fetch point) | WRONG: the saved A5 | **new** |
| | An instruction that takes an address error, with a bus error in that frame's pushes or vector read | 24 | HALT | right: a bus error inside address error processing is a double bus fault |

Under trace, in addition: every boundary write fault loses the trace (row h), and **a bus error inside the
trace exception's own processing loses the trace in 1,210 of 1,210 points** (section 15 says so) and leaves
the supervisor stack pointer 2 to 6 bytes low in 736 of them (R3 again).

Everything else that section 15 says was seen as written: the stacked PCs, the rerun of writes from the
frame, the undo of (An)+ and -(An) (no form with two such updates ended wrong), UNLK and the FPU's
instructions run again cleanly (every FPU form is right at every repair data point, 142 of 142).

## What the owner's target programs would meet

From the programs' documentation as the study's 2.7 has it; no program was run.

| Program and use | Needs | Meets |
|---|---|---|
| WHDLoad with the option `MMU`, memory protection (a fault ends the program with a report) | the frame | nothing: the frame's fields are right in all 64,026 frames |
| WHDLoad's snooping and protect functions (every access to a page faults and is completed; fetches from such a page too) | handler 2 | **c** (a MOVEM, CMPM or MOVEP that reads registers or a protected stack; any instruction with a double or extended FPU operand there), **d** (a MOVEM that saves registers on a protected stack page: every subroutine entry), **e** (code on a page that holds a protected area: the machine **halts**), f if it reads RC and RB. Not g: it refuses the locked instructions on a 68030 |
| WHDLoad's detector of self-modifying code (write protection with trace) | handler 2 with trace | **h**: the trace exception of the writing instruction comes one instruction late |
| `mmu.library`: MuForce, MuGuardianAngel ("write complete", "read back"; the first page of memory protected, with code in it) | handler 2 | **c** and **d** (a MOVEM through a null pointer is what MuForce is for), **e** (code in the protected first page), **g** (a hit by TAS or CAS: rare) |
| `mmu.library`: MuFastZero, MuFastRom, MuProtectModules, MuScan (remapping and write protection; a fault is a program's error) | translation; the frame | nothing found here |
| `mmu.library`, a handler that repairs the page and has the access run again; `memory.library` (virtual memory, O-44) | handler 1 | **R1, R2, R4, R6**. R3 and R5 need a fault on the supervisor stack, which both programs require to be valid |
| HyperCache | unknown (O-43) | |

Single reads, single writes, read-modify-write of one operand and memory-to-memory moves, which are most
of what a snooped register block or a MuForce hit sees, work today.

## What this says about step 5a (the continuation)

Not a design; only what the numbers bound.

- **A fix per instruction does not close it.** With trace off, 70 of the 248 forms never end under handler
  2 with data faults, in 15 of the 29 classes. By instruction: MOVEM and MOVEP in both directions; CMPM,
  ADDX, SUBX, ABCD, SBCD, PACK, UNPK; CMP2 and CHK2; the eight bit field instructions over five bytes; TAS,
  CAS, CAS2; RTR (and RTE); every FPU instruction with a double, extended or packed memory operand, FMOVEM
  of both kinds in both directions, FSAVE, FRESTORE. And two cases are not instructions at all but
  **addressing**: a memory indirect mode whose pointer and operand are both in the page (any instruction
  that has an effective address), and **the instruction stream** (every instruction, 670 of 670 points).
- What works today is "at most one completed read, then at most one completed write as the last access".
  The continuation has to lift exactly that: several completed reads (their values kept across the
  restart, or the instruction not restarted), completed writes that are not the last access, and
  instruction words taken from the frame. The frame has no field of this core's for any of the three.
- The halt of row e is separate and small in kind: a fetch fault for the instruction RTE returns to is
  counted as a double fault. It matters also without any continuation: a handler that returns to a PC whose
  page is still invalid halts the machine instead of faulting again.
- Trace (row h) and the supervisor stack pointer after a fault in a frame's pushes (R3) are separate from
  the continuation too.
- For virtual memory (step 7, O-44) the list is short: R1, R2, R4, R6, and R3 and R5 only if a supervisor
  stack may fault.

## Limits

- **Injected bus errors, not an MMU.** A real page fault is known before the access leaves the MMU block; here
  the port answers with `d_berr` or `i_berr` after the usual two clocks. With wait clocks the verdicts did
  not change, but an MMU's timing was not modelled.
- **A page is 256 bytes and the operands sit where `gen.py` puts them.** With 4 KB pages more accesses of
  an instruction share a page, so the page results are a lower bound on what never ends, not an upper one.
  An access that crosses a page boundary is one request at the port and faults as a whole.
- **Handler 2 is this bench's reading of the manual**, not WHDLoad's or the libraries' code. Whether their
  handlers read RC and RB, fill the stage images, or treat locked cycles specially is not known (the study's
  limits).
- The forms are a list, not the instruction set: 248 forms, one operand placement each (a few with two).
  Not in it: an FPU instruction that takes an FPU exception with a faulting frame push (the frame `$9`
  case of section 15), STOP with a write fault pending, interrupts between a fault and its rerun (since session X1: the run `-q`, below), MOVE16
  (not a 68020 instruction), a fault in the reset vectors. BFINS over five bytes ended right at its first
  write; the study's 4.6 lists its flags as a hole, and this operand did not show it.
- The comparison is with **this core's own run without a fault**, not with a 68020. What the chip does in
  each case is the manual's contract (it continues), not something measured here.
- Under trace the trace handler switches trace off at the first trace exception, so "one late" is what a
  lost exception looks like here.

## The sweep on the core as a 68030 (session S6 of `docs/MMU_SPEC.md`)

`RT_CPU=030 sh tb/restart/run.sh` builds the same bench with the core as a 68030 (`CR68030`, the MMU stub, the
FPU) into `build/restart030` and compares with `expect030.txt`. The forms, the points and the handlers are
the same. What differs:

- **The frame checks** read the 68030's frames (`MMU_SPEC.md` 9.2): the version word (2, the count of words,
  where the first word lies), RC and RB, FC and FB of a fetch fault (`$F000`, `$5000` or `$B000`), a fetch
  fault's long frame and its fault address, the stage B address, the two images against memory when their
  rerun bits are clear, and the record's words against memory.
- **Row e (the completing handler, a long word of the instruction stream stays faulting) ends at every
  point**: 669 right, 285 where the faulting long word was a prefetch nobody needed, 1 wrong (LINK.L, hole R6
  above), no halt and no run that never ends. On the 68020 the same row halts at 379 points and never ends at
  291.
- The points of TAS, CAS and CAS2 under the completing handler are "wrong" and no longer "never ends": the
  handler clears DF, the 68030 takes the instruction as done (rule g) and the handler does not emulate it.
- **Since session S7 the other rows of the completing handler are right too.** With one access's bytes left
  faulting: 691 points, 517 right, 15 wrong, 159 not applicable; with a page of 256 bytes left faulting: 374
  points, 336 right, 15 wrong, 23 not applicable; no run that never ends, no halt, no wild end, with trace off
  and on. The 15 wrong ends are TAS, CAS and CAS2 (taken as done) and RTD (its displacement, a hole of the
  supervisor stack's kind). On the 68020 the same two rows never end at 370 points.
- **LINK.L (hole R6) is closed on the 68030**: the push is in the record and is not made again.
- **MOVEM (hole R1) is closed on the 68030**: a list goes on at the frame's address, not at a base register the
  list has loaded.
- **New under the repairing handler: 18 points of `movem_w_pd_sup` and `fsave_pd`.** Both write below the
  supervisor stack pointer; the bus fault frame lies over the writes already made, and the instruction run
  again does not make them again. The 68020 repeats every write and is right there. (`MMU_SPEC.md` 10.11,
  D-21.)
- The address error forms (`jmp_odd`, `jmp_odd_s`, `rts_odd`) have 24 points each where they had 17: the long
  frame is written with more and longer cycles. A bus error in them halts, as before.
- A fault of a traced instruction's last write keeps the trace exception: 462 points of the trace exception's
  own cycles are right that were wrong.

`sh tb/restart/mutants030.sh` breaks the record in 27 ways (13 of the stream's half, 10 of session S7's half, and 4 terms of
session S8's fetch request, which the 68030 build's check in simulation notices by stopping the sweep), one at a time, in a copy of the core,
and runs the sweep's first step with each: the results must differ from `expect030.txt` (about three minutes
for each copy).

## An interrupt that waits at the handler's RTE (session X1, 28 December 2026)

`tb_restart ... -q` is the same sweep with one addition: while every RTE of the bus error handler runs, the
bench asks for a level 7 interrupt, so that it is pending when RTE ends. The interrupt's handler is one RTE that
the bench puts into memory itself (nothing in `rt.s` moves; the table's header has the handler's first and last
address). This is what MuForce's handler does on a board: it asks for a software interrupt before it returns.

`RT_CPU=030 sh tb/restart/run.sh` runs it after the sweep proper and requires three things: the verdict of every
point is the one of `expect030.txt` (the number of frames may differ, in 86 lines: an interrupt empties the
queue, so words that a handler had completed are fetched and fault once more); with trace off no interrupt is
acknowledged before an instruction has begun behind such an RTE; and every interrupt asked for is taken (7,412).

| The core | Completing handler: points that never end, trace off | Interrupts before the instruction (trace off) |
|---|---|---|
| the 68030 before session X1 | 398 + 238 + 670 = 1,306 (none without the interrupt) | 51,134 |
| the 68030 with the hold (`docs/MMU_SPEC.md` 10.3) | 0 | 0 |
| the 68020 (not changed; `docs/ARCH.md` section 15) | 412 + 252 + 670 (116 + 76 + 291 without the interrupt, and 379 halts) | 52,711 |

The 68020 build is not asked by `run.sh`: there an interrupt at that place still drops the one read that the
core can take from a frame. `mutants030.sh` has two must-fail builds for the run (`q_first`: the hold taken
out, 514 lines of verdicts differ; `q_never`: a hold that never ends, 6,656 interrupts asked for and not
taken).

## Files

| File | What |
|---|---|
| `gen.py` | the forms; writes `build/restart/cases.s` and `cases.txt` |
| `rt.s`, `rt.ld` | the run-time and the memory layout (code `$08010000`, the forms' blocks `$08030000`, data areas `$08060000` and `$08062000`, the stack under test below `$08064780`, the end state at `$08068000`, the handlers' stack below `$0806C000`) |
| `tb_restart.cpp` | the bench. `-o n` one form, `-v` the frames and the differing state, `-w n` wait clocks, `-h 2`, `-h 3` the broken handlers, `-q` an interrupt at every RTE of the bus error handler (the section above); `RT_TRACE=1` lists the instructions |
| `report.py` | `build/restart/results.txt` (compared with `expect.txt`) and `build/restart/tables.txt` |
| `build.sh`, `run.sh` | build; build, run, compare, must-fail |
| `expect030.txt`, `mutants030.sh` | the 68030's expectation and the must-fail builds of its stream record (the section above) |
| `expect.txt` | today's results: per form, trace and handler one line with every point's verdict, the first frame's format and stacked PC (`T` the instruction, `S` in its block, `O` elsewhere) and the number of frames |
