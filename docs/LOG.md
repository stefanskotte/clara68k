# Log (newest first)

## 14 December 2026: S2, test oracle and harness

**Goal:** build Musashi as a 68020 reference runner, write a generator of randomised single-instruction tests, compare Musashi with the manuals on a sample, and plan the use of WinUAE's cputest (`docs/PLAN.md` row S2). S1 ran at the same time, so the comparison was made against the manuals directly.

**What was read**

- MC68020 User's Manual: section 6.1 to 6.1.12 (exception processing, the vector table 6-1, traps, illegal and unimplemented instructions, privilege violation, trace, format error, the M-bit part of interrupts, breakpoint, multiple exceptions and table 6-4, return from exception), section 6.4 with table 6-5 (stack frames), and the description of the CACR bits.
- M68000 Family Programmer's Reference Manual: the instruction pages for PACK, UNPK, CMP2, CHK2, DIVU/DIVUL (and the DIVS condition codes), the MOVEM note on the base register, the LINK operation line, and 3.3.5 (NOP).
- The manuals were turned into text with `pdftotext` into `/tmp` and searched there. No manual text or figure was copied into the repository.
- Musashi (`~/Devel/m68k-ref/Musashi`), run as a black box for every result. Its source was read for two purposes, as the rules allow:
  - to use it: `m68k.h`, `m68kconf.h`, the Makefile, and in `m68kcpu.c`/`m68kcpu.h` the execute loop, the register access functions, reset, the interrupt entry and the trace macros;
  - to understand disagreements: in `m68k_in.c` the handlers for PACK and UNPK (memory forms), CAS2 (word), CHK2/CMP2 (byte and word forms), MOVE to SR, ANDI to SR, STOP, the start of RTE, Bcc and DBcc, and the list of handlers that request T0 tracing.
- WinUAE (`~/Devel/m68k-ref/WinUAE`): a sub-agent read `cputest.cpp`, `cputest_support.cpp`, `gencpu.cpp` (the tester switch), `CMakeLists.txt` and the `cputest/` directory (readme, ini, `main.c`, `asm.S`, `amiga.S`, the tag definitions) to describe how cputest works. It tried one assembly of `cputest/asm.S` into `build/cputest-scratch/` (gitignored). No WinUAE code or text is in the repository.
- At the end, after S1 committed: `docs/SPEC.md` (the decision table) and the trace rules and PACK notes in `docs/spec/`, to check the open points against it.
- Nothing under `~/Devel/base64_gateware020/` was opened, and no text about that project appeared in this session's context. No other 68k HDL was read or searched for.

**What was produced**

- `tools/oracle/musashi_run.c` and its Makefile: the reference runner. It builds Musashi from the reference tree into `build/oracle/` (nothing is copied) as a 68020 with trace emulation on, and runs one instruction or one interrupt acceptance per record.
- `tools/testgen/gen.py`: the generator. It covers the whole 68020 integer instruction set with every allowed addressing mode (brief and full extension words, memory indirection), user and supervisor state, trace with T1 and T0, RTE frames of format $0, $1 and $2 and the invalid formats, privileged instructions, and interrupts.
- `tools/testgen/m68k_model.py`: an executable model of the instruction set written from the manuals. It is the "manual" side of the comparison and it names the condition-code bits the manual leaves undefined.
- `tools/testgen/compare.py`, `known.py`, `runmodel.py`, `fmt.py`: the comparison and the reference writer. A difference counts as explained only when the model with named Musashi deviations switched on reproduces Musashi exactly.
- `tools/testgen/opmap.py`, `disasm_check.py`: the opcode map check, and a check of the generator's encodings against GNU objdump.
- `tools/Makefile`: `make -C tools ref | soak | opmap`.
- `tests/FORMAT.md` (the record format and what a test bench does with it), `tests/README.md` (how to use everything, the disagreements, the open points), `tests/WINUAE_CPUTEST_PLAN.md`.
- `tests/ref/random-1.t68.gz`: the reference results, 19,929 records. `tests/ref/opmap.txt` and `tests/ref/opmap-vs-musashi.txt`.

**Results**

- Random tests: 260,000 records compared (seed 1: 20,000; seed 9: 220,000; seed 11: 20,000 divides). No unexplained difference between Musashi and the model. About 3.5% of records differ for a named reason.
- Opcode map: all 65,536 first words, in supervisor and in user state. Musashi and the model put every word in the same class (runs, illegal, privileged, A-line, F-line) except two groups: $06C0–$06FB (CALLM/RTM, which Musashi executes and this project treats as illegal) and 1,568 F-line words that Musashi executes as coprocessor or 68040 instructions.
- objdump agrees with the generator's instruction names on all 20,000 records of the reference set.

**Where Musashi disagrees with the manual** (details and manual references in `tests/README.md`). The reference file holds the manual's answer for these, marked with a `K` line (636 records):

1. DIVU/DIVS overflow and divide by zero leave C unchanged; the manual clears C.
2. DIVS of $80000000 by –1 (word form and 32-bit long form) gives a result instead of an overflow.
3. No trace exception after an instruction that traps (TRAP, TRAPV, TRAPcc, CHK, CHK2, zero divide), nor after a format error.
4. PACK and UNPK memory forms use the opposite byte order.
5. CAS2.W sign-extends the compare register when the pointer is an address register.
6. CHK2/CMP2 compare as signed only, compare just the low part of an address register for byte and word sizes, and do not sign-extend byte bounds read PC-relative.
7. MOVEM to –(An) with An in the list writes the initial An, not An minus the operand size.
8. MOVEC to CACR keeps the two clear bits, which should read as zero.
9. With T0 set, MOVE Dn,SR is not traced.
10. A format error in RTE stacks the address after the RTE, not the RTE's address.
11. F-line words: a coprocessor is emulated; CALLM and RTM are executed.

**Points the manual leaves open** (for S1's list and the final WinUAE check):

- T0 tracing: Musashi also traces CAS, CAS2, MOVEC, MOVES and MOVE An,USP. The manuals do not name them. These records (about 0.4%) are left out of the reference.
- Trace after an instruction trap: UM 6.1.4 disagrees with 6.1.7 and 6.1.11. The model follows 6.1.11, as `SPEC.md` D-27 does. Musashi cannot confirm it.
- Trace after an RTE format error: the model takes it (RTE is in group 2 of UM table 6-4). Not confirmed by any oracle.
- The format error frame: UM 6.1.8 says a short bus fault frame, table 6-5 says format $0. Model and Musashi use format $0.
- MOVE An,–(An) with the same register, and BFFFO on a register with a register offset: the manual is silent; model and Musashi agree.
- Left out of the tests as undefined or outside the oracle: T1 = T0 = 1, reserved extension-word encodings, invalid BCD digits, CHK2/CMP2 bounds reversed in both readings, the same-register cases of MULx.L, DIVx.L, CAS2 and MOVES, RTE frames $9/$A/$B, self-modifying instructions, address errors and bus errors. Musashi does not model the 68020 address error; WinUAE is the oracle for that.

**WinUAE cputest:** the test data cannot be generated on this Mac from the checkout as it is. The clone is sparse (the generator's headers, its Visual Studio project and softfloat are not on disk) and the generator has no non-Windows build; a port is estimated at one to three days. Running the data against a Verilator model is feasible with a host-side reader written from scratch. The plan and two questions for the owner (complete the checkout or use another machine; where a reader may live) are in `tests/WINUAE_CPUTEST_PLAN.md`. Nothing was built.

**Notes for later sessions**

- A test bench needs the default-memory function from `tests/FORMAT.md`, access to the core's registers, and an instruction-boundary signal from the core.
- Records marked `K` hold the model's result, which no second oracle has confirmed yet. If a core fails only `K` records, check the manual reference in `tests/README.md` before changing the core.
- The model runs about 4,000 records a second. It is not a cycle or bus model.

## 14 December 2026: S1, specification

**Goal:** write the specification of the MC68020 integer architecture from the Motorola manuals only (`docs/PLAN.md` row S1).

**What was read:** only the two manuals. Their text was extracted with `pdftotext` into a scratch folder outside the repository (`/tmp/s1spec`), and some pages were also viewed in the PDFs for figures. Page numbers below are PDF page indices, with the printed numbers in brackets.

- MC68020 User's Manual:
  - 17-35 (1-1 to 2-6): overview, processing states.
  - 38, 40, 42, 43 (section 3): interrupt and bus-exception signals.
  - 44-47 (4-1 to 4-4): cache control registers.
  - Section 5, selected: 54, 61-69 (5-14 to 5-22), 86-109 (5-39 to 5-62), 123-125 (5-76 to 5-78), and single sentences on 50, 111, 117.
  - 126-153 (6-1 to 6-28): all of exception processing.
  - Section 7, single facts only, about F-line words when no coprocessor answers: 156-157, 176, 178, 208.
- M68000 Family Programmer's Reference Manual:
  - 12-14, 19-25, 36-40 (section 1, integer parts).
  - 42-71 (2-1 to 2-30): addressing.
  - 72-92 (3-1 to 3-21): instruction summary, condition codes.
  - 105-302 (4-1 to 4-198): every integer instruction page.
  - Section 6: 455-456, 459-461, 464, 471-481, 537-540 in full; the other pages of 457-536 for instruction formats only, to classify instructions of other family members.
  - 557-596 (8-1 to 8-40) and 597-627 (A-1 to A-31): format summary and processor summary.
  - 628-640 (B-1 to B-13): exception reference.
- Not read or run: Musashi, WinUAE, any HDL core, anything under `~/Devel/base64_gateware020/`, any web page. No text about that project appeared in the session's context.

**How it was done:** the session wrote a shared conventions sheet (notation, the clean-room rules, the marks `[UNDEF]`, `[ERRATUM?]`, `[GK]`) and split the work over six parallel workers of the same session, each restricted to the two manuals and to its own file. The session then compared the files, read every list of undefined points and selected sections (vector table, stack frames, line F, bit fields, CAS, reset, STOP), and wrote `docs/SPEC.md`. It did not re-read every line of every part against the manual.

**Produced:**

- `docs/SPEC.md`: sources, index, notation, scope and what the core does for out-of-scope items, and 34 decisions (D-1 to D-34) that settle the points the manuals leave undefined, each marked fixed, provisional (for S2 to confirm) or design (for S3).
- `docs/spec/model.md`, `addressing.md`, `instr-1.md`, `instr-2.md`, `instr-3.md`, `exceptions.md`, `opmap.md`: about 337 kB in all. Each ends with its numbered list of undefined points and misprints (about 105 numbered points in total).

**Results and checks:**

- The instruction entries and the opcode map were derived independently (PRM sections 4 and 6 against section 8 and appendix A). A script compared them: all 117 first-word patterns in the instruction files outside line `$F` agree with a row of the opcode map; the 9 line-`$F` patterns are covered by the map's line-`$F` rule.
- The opcode-map worker enumerated all 65,536 first words against its tables: no word is claimed twice; lines `$0`-`$9` and `$B`-`$E` hold 47,420 legal first words (47,376 without CALLM/RTM) and 9,924 illegal ones.
- All `ENC:` lines are well-formed 16-bit patterns.
- Several dozen manual misprints were found and resolved from the other manual or from the same manual's other pages; the main ones are listed in SPEC.md section 5.6.

**Known limits:**

- Nothing was checked against an oracle; that is S2. SPEC.md section 6 lists which provisional decisions matter most.
- A few statements rest on general knowledge and are marked `[GK]` (about a dozen marks), notably the CHK2/CMP2 comparison rule and the PACK byte order.
- The manual does not define address-error frames in detail, nor the internal fields of the bus fault frames; SPEC.md D-28 and D-29 say what is left to S2 and S3.
- The scratch scripts (text extraction, the cross-check, the opcode enumerator) are in `/tmp/s1spec` and were not committed, because this session was limited to the spec, its plan row and this entry. S2 or S3 may want to rewrite the enumerator as a repository tool.

## 14 December 2026: repository set up (by the owner's coordinator)

- Created the repository, `CLAUDE.md` (the rules and requirements) and `docs/PLAN.md`.
- `bench/bench_c.c` and `bench/bench_c.ld` were copied in as test material. They are a plain C benchmark and linker script, with no CPU-core code.
- The coordinator that set this up has read a third-party 68k HDL core while working in another project. For that reason it writes no specification or design here: it only starts sessions, passes on the owner's requirements, and checks results.
