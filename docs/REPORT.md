# Clara68k: final report of phase 1, the core (module `cr68020`)

Session S-final, 15 December 2026, brought up to date by the hardening
session S-polish of the same day (timing margin, the 68020's address
error, the cache control port: sections 2, 4, 6.1 and 7 changed, 5a is
new), and by the phase 2 timing session A2b of the same day (the core
restructured for the adapter's full top level: the size, clock and
bench c figures of sections 2 and 7 and the clock margin note of
section 6 changed; `docs/ARCH.md` section 18), and by the second timing
session A5b (size and clock figures; section 19 there). This report says what the core is,
how it stands against the stop point, what was tested and by which
oracle, what is known not to match a real 68020, and the numbers. The
history is in `docs/LOG.md`; the design in `docs/ARCH.md`; the interface
in `docs/INTERFACE.md`; the specification in `docs/SPEC.md`.

## 1. What the core is

`rtl/cr68020.v` is a 68020-compatible CPU core written from scratch for
a Lattice ECP5 LFE5U-25F. It owes nothing to any other HDL 68000-family
core: its sources are the two Motorola manuals, and two software
emulators used as black-box test oracles (Musashi, and the test data of
WinUAE's cputest). `docs/LOG.md` records what every session read.

- One Verilog 2005 file of about 1,600 lines, plus three generated
  files (`rtl/gen/`: two ROM images and a decode table) that
  `tools/ucode/ucode.py` writes from a microcode description.
- Microcoded: a 1,024-word flow ROM (967 words used) and a 1,024-row
  entry ROM in block RAM, a LUT pre-decode of the operation word, a
  32-entry register file in distributed RAM, one 32-bit ALU, a
  multiplier in 4 DSP blocks, a sequential divider and shifter.
- Two memory ports: an instruction port that reads aligned long words,
  and a data port for bytes, words, long words and three-byte bit-field
  accesses at any address. The adapter splits misaligned accesses.
- Implemented: the 68020 integer user and supervisor instruction set
  with all addressing modes (scaled index, full format, memory
  indirect), bit fields, CAS and CAS2, CHK2 and CMP2, PACK and UNPK,
  32- and 64-bit multiply and divide, MOVEC (VBR, CACR, CAAR, USP, MSP,
  ISP, SFC, DFC), MOVES, TRAPcc, RTD, the 68020 exception processing
  and stack frames (formats `$0`, `$1`, `$2`, `$A`, `$B`), trace in
  both modes, interrupts with autovector, device vector and spurious
  interrupt, the master and interrupt stacks, bus error and address
  error with RTE from their frames, the halted state, the RESET
  output, and a cache control port that shows CACR and CAAR writes to
  the adapter.
- Out of scope, as the requirements say: the coprocessor interface
  (every line-F word takes the line-F trap, or the privilege violation
  for cpSAVE and cpRESTORE in user state), CALLM and RTM (illegal
  instruction), and the real chip's cycle timing.

## 2. The stop point

The stop point of `docs/PLAN.md`: the core passes, fits under 5,700
LUT4, closes at 85.13 MHz, and beats 7.0 clocks per instruction on
bench c.

| Requirement | Limit | Measured | |
|---|---|---|---|
| Passes the reference (Musashi and the manual-derived model) | 0 differences | 33,936 of 33,936 records, with and without wait states (63 records left out, section 3) | met |
| Passes WinUAE's cputest data | judged per difference | see section 4 | met, with the documented differences of section 6 |
| Size | under 5,700 LUT4 | **4,896 LUT4** (4,077 LUT4 cells without wide LUTs) | met, 804 under |
| Block RAMs, DSPs | about 10, up to 10 | 9 block RAMs, 4 DSPs; 2,168 flip-flops | met |
| Clock | 11.75 ns (85.13 MHz) | core alone: worst path **10.27 ns** on the slowest of 4 seeds (9.81, 9.98, 9.60, 10.27). In the complete design (session A5b): **10.01 to 10.74 ns over seeds 1 to 16**, and 9.93 to 10.69 over seeds 17 to 32. Before that, in the adapter's full top level: **10.15 to 10.89 ns over 16 seeds** after A2b, 10.36 to 11.20 ns after the adapter's session A3, 10.11 to 11.11 ns after A4 (the real SDRAM controller in place), and 10.20 to 11.54 ns after A5 (the real caches; fifteen seeds at 10.81 or better) (the core unchanged; `docs/ADAPTER_ARCH.md` 9.5 to 9.7) | met on every seed; margin 1.48 ns alone, **1.01 ns in the complete design**. Earlier, in the full top level: 0.86 ns after A2b, 0.55 ns after A3, 0.64 after A4 and 0.21 after A5 (one seed of sixteen; the others 0.94 or more) (before A2b: 0.82 ns alone, and one seed in four failed in the full top level) |
| "Ideally up to 156 MHz" | 6.41 ns | 93 to 98 MHz | not met; it was a wish, and the design was not aimed at it |
| Speed on bench c | under 7.0 clocks per instruction | **4.202** (31,021 clocks for 7,383 instructions, reads answered in 2 clocks; 4.058 before A2b); full-system estimate with the adapter's latencies 4.829 (with the real SDRAM controller's clocks, session A4; 4.793 before); measured on the real adapter RTL from fast RAM without caches: 9.75; **with the adapter's caches (session A5): 4.954**, 5.066 with cold caches | met |

Compared with the incumbent soft core, on the owner's figures: it
measures 7.03 clocks per instruction on bench c in its real system and
takes 9,560 LUT4 and 10 DSPs for its core. This core: 4.202 clocks per
instruction (in simulation, with a memory system that answers reads in
2 clocks), 4,896 LUT4 and 4 DSPs. The two speed figures are not measured
the same way: the incumbent's includes its real caches and bus; this
core's will get worse by whatever its adapter's misses cost.

## 3. Test coverage

| Test | What it covers | Oracle | Result |
|---|---|---|---|
| `make -C tb ref` | 33,936 single-instruction records in three files (63 more, traced jumps to an odd target, describe an address error behaviour that is not the 68020's and are left out since S-polish): random instructions over the whole set, the full-format addressing modes, and corner cases of the S4d instructions. Registers, SR, PC, memory, the exception and its frame, function codes, the read-modify-write output. | Musashi, corrected by the manual-derived model where Musashi departs from the manual (1,425 records marked `K`) | all pass, with 0 and with 0 to 3 random wait states |
| `make -C tb opmap` | The class of all 65,536 operation words in both privilege states: runs, illegal, privileged, line A, line F | the model (checked against Musashi; differences explained in `tests/ref/opmap-vs-musashi.txt`) | 131,072 of 131,072 |
| `make -C tb directed`, `exc.s` | interrupts at all levels, device vectors, spurious, STOP, trace, the throwaway frame, privilege violations, traps, RESET, MOVEC | Musashi (292 log lines) | equal |
| `exc2.s` | the exception cases where Musashi is not the 68020: trap under trace, format error PC, trace before interrupt, T0 and NOP and ORI to CCR, STOP under trace, a held level 7, the cache control port | hand-written from the specification (58 lines) | equal |
| `berr.s` | 23 bus error and address error cases, RTE from both frames, three ways into the halted state, VBR after reset | hand-written from the specification (173 lines); Musashi for the vector, SR and PC of the first fault | equal |
| `make -C tb wuae` | WinUAE's cputest data for the 68020: eight sets, 179 instruction directories in the main one | the data, which WinUAE's authors check on real processors | section 4 |
| bench c, smoke | compiled C and a small assembly program; result and every instruction address | Musashi | equal |

What each oracle settled:

- **The manuals** are the specification. Where they contradict each
  other or leave a point open, `docs/SPEC.md` records a decision.
- **Musashi** found the bulk of the implementation errors during S4,
  because it can run any record the generator writes. It departs from
  the manual in 18 named ways (`tests/README.md`); in those the
  reference holds the manual's answer.
- **WinUAE's cputest** was the independent check: it shares nothing
  with the model or with Musashi, and its authors compare it with real
  chips. It confirmed the reference in almost everything and settled
  the points the manual leaves open. It found one decode bug (cpSAVE
  and cpRESTORE in user state), one wrong reading of the manuals that
  the specification, the model and the core shared (NOP under T0), one
  wrong reading in the trace rules (after a format error), and seven
  places where the manual is silent and the core had chosen
  differently from the 68020. Section 5 lists them.

## 4. WinUAE cputest results

All eight sets, every instruction directory, every round, on the final
core of S-polish. "0 waits": both ports answer in 2 clocks. "0 to 3
waits": a random number of extra clocks on every access.

| Set | Instruction directories | Rounds | Pass | Fail | of the passes: undefined flags | traced rounds |
|---|---|---|---|---|---|---|
| BASIC | 179 | 20,643,656 | 20,643,656 | 0 | 315,800 | 0 |
| EXTSRC | 6 | 17,722 | 17,722 | 0 | 0 | 0 |
| EXTDST | 6 | 30,136 | 30,136 | 0 | 0 | 0 |
| IRQ | 29 | 293,711 | 293,711 | 0 | 0 | 0 |
| AE | 12 | 759,920 | 759,920 | 0 | 0 | 0 |
| ODDSTK | 4 | 14,560 | 14,560 | 0 | 0 | 0 |
| ODDEXC | 16 | 643,712 | 643,712 | 0 | 140,208 | 37,092 |
| ODDIRQ | 4 | 1,024 | 1,024 | 0 | 0 | 64 |
| **all** | | **22,404,441** | **22,404,441** | **0** | **456,008** | **37,156** |

The sixteen runs (eight sets, with 0 waits and with 0 to 3 random waits)
were made on one build of the final core. The figures with wait states
are the same as without in every column, so the table is given once.

- **pass** is the number of rounds with no failure. There is no failing
  round. (S-final: 32,000 failed, DBcc in set AE, and 1,387,216 passed
  only under an allowance for the core's own address error model. Both
  are gone: the core takes the 68020's address error now.)
- **undefined flags**: rounds inside "pass" where the only difference is
  in condition codes that the manual leaves undefined after DIVU, DIVS,
  CHK and CHK2 and that the data marks as such. The core's values there
  follow `docs/SPEC.md`, not the 68020's internal arithmetic.
- **traced rounds** of ODDEXC and ODDIRQ: all vectors from 4 up are odd
  in these sets, the trace vector too. The data expects a recorded trace
  exception and then the address error of the round's closing ILLEGAL;
  a processor takes the address error on the trace vector itself. The
  bench accepts that (the trace frame must be under the address error's
  frame and is compared); `tests/WINUAE.md` has the rule. These 37,156
  rounds pass under it, not by plain comparison.

The first run of BASIC in S-final, before any change, had 65,296 failing
rounds in 15 of the 179 directories.

## 5. Bugs found and fixed in S-final

| # | What | Judgement | Fixed in |
|---|---|---|---|
| 1 | cpSAVE and cpRESTORE words in user state took the line-F trap | core bug: the manual and SPEC D-2 say privilege violation. The opcode-map reference had the same error. | core, model, opcode map |
| 2 | NOP was traced in change-of-flow mode | the specification was wrong: a sentence in the PRM that describes the 68040 | core, model, specification |
| 3 | A trace exception followed a format error | the specification's reading was wrong | core, model |
| 4 | ORI, ANDI, EORI to CCR were not traced in change-of-flow mode | the manual does not say; the 68020 traces them | core, model |
| 5 | ABCD, SBCD, NBCD left V as the binary operation set it; SBCD and NBCD missed a borrow with operands that are not decimal | undefined in the manual; the 68020 clears V and counts the borrow | core |
| 6 | LINK A7 stored the decremented A7 | the manual does not say; the 68020 stores the old value | core, model |
| 7 | 64-bit multiply with Dh = Dl kept the low half | undefined in the manual; the 68020 keeps the high half | core, model |
| 8 | PACK and UNPK moved A7 by 2 for each byte of the unpacked side | the manual does not say; the 68020 moves it by 1 | core, model |
| 9 | BFFFO on a data register added the offset modulo 32 | the manual does not say; the 68020 adds the whole offset | core, model |
| 10 | After an exception or interrupt with an odd vector, the address error's frame held the SR from before the exception; a level-sensitive interrupt with an odd vector was taken again and the core halted | core behaviour that followed from S4e's restart rule; the 68020 stacks the SR the exception left | core |
| 11 | **Reset did not clear VBR** | core bug against the manual and SPEC D-12. Not visible to any oracle run, because every bench loads VBR after reset; found by reading the reset flow while writing the interface document. A warm reset with a moved VBR would have used the old table. | core; `berr.s` checks it |

Two failures turned out to be the test bench's and not the core's: the
mapping from the data's interrupt number to a level, and the "value
before" of a write that overlaps another test's end words.

A point the earlier sessions had left open was closed by reading the
manual again: a level 7 request that stays while the handler lowers the
mask gives a second level 7 interrupt (UM 6.1.9). The core already did
that; the interface document had said it did not. `exc2.s` case F tests
it.

## 5a. Changed in S-polish

| # | What | Why | Where |
|---|---|---|---|
| 12 | The address error of a transfer to an odd address is taken inside the transferring instruction, with frame `$B`, the 68020's stacked PC, no return address written by JSR and BSR, and no trace exception | WinUAE's data shows the 68020 doing so; S-final had kept the core's own model (frame `$A` at the next boundary) | core; SPEC D-28; `docs/ARCH.md` section 17 |
| 13 | DBcc whose counter expires takes the address error when its target is odd | the same data (32,000 rounds failed in S-final) | one flow word |
| 14 | TRAP #n with an odd vector stacks 4 x the vector number | found when the bench's allowance was removed | core |
| 15 | CACR and CAAR writes are shown to the adapter (`cache_en`, `cache_frz`, `cache_clr`, `cache_clre`, `cache_caar`) | the adapter owns the caches and had no way to learn of a clear request | core; `docs/INTERFACE.md` |
| 16 | Five timing paths restructured; the margin on the slowest of 4 seeds went from 0.28 ns to 0.82 ns | CLAUDE.md: timing closes by structure | `docs/ARCH.md` section 17 |

Bench c took the same 29,958 clocks as before through these sixteen.

Session A2b (phase 2) changed no behaviour and one timing property: the
early decode of an opcode starts from a class ROM that is read when the
word enters the prefetch queue, so the first opcode after a change of
flow is dispatched one clock later than before. Bench c takes 31,021
clocks since then. Every test of sections 3 and 4 was run again on the
result.

Session A5b (phase 2, the timing round in the complete design) changed no
behaviour and no clock count: bench c takes the same 31,021 clocks on the
core and the same 36,564 from fast RAM. Every test of sections 3 and 4
was run again on the result.

## 6. Known limits

### 6.1 Address error

Since S-polish the core takes the address error of a jump, branch,
return or exception vector to an odd address as WinUAE's data shows the
68020 taking it (SPEC D-28): inside the transferring instruction, frame
`$B`, vector 3. All rounds of the four sets that test it pass. What is
left:

- Three cases are in no data and were chosen by analogy: RTD (like
  RTS: the instruction's own address is stacked), JMP with a
  full-format indexed mode (like the brief format: the address + 6),
  and an odd vector for the trace exception itself (4 x 9 is stacked,
  as for every other vector).
- The frame's internal fields are not the 68020's (section 6.2), and an
  address error cannot be repaired by RTE on either processor.
- The stacked PC rules come from an emulator's data that its authors
  check against real chips; this project has not run them on a chip.

### 6.2 Bus error recovery is restart, not continuation

From S4e (`docs/ARCH.md` section 15). The real chip saves its internal
state in the frame and continues the faulted instruction in the middle.
This core runs a faulted instruction again from its start, and reports a
faulted write late.

- An instruction that is run again repeats the reads and writes it had
  done. That matters for devices with side effects.
- A write fault is reported after the fact: instructions that use only
  registers may have run. The frame describes the write and RTE repeats
  it; the stacked PC is where execution stood.
- MOVEM from memory with the base register in the list, faulting after
  that register was loaded, runs again with the wrong base.
- CAS2, and a five-byte bit field change, whose first write succeeded
  and whose second faulted run again on changed memory.
- TAS, CAS or CAS2 completed by the handler (DF cleared): the
  instruction is run again, not skipped; the handler must move the
  stacked PC.
- A write fault under trace, or one taken at a boundary, loses the
  trace exception of the instruction that wrote.
- The internal fields and the pipeline stage images of the frames are
  not written; a handler that reads them gets nothing useful. RC and RB
  are always set.
- The frames are this core's: a frame made by a real 68020 (version
  number) is rejected with a format error, as the manual asks.
- A fault while the reset vectors are read, or an odd reset PC, halts;
  no test reaches this.

An Amiga 500 raises no bus error in normal use, so these limits matter
only if the adapter adds a source of bus errors (for example for
address ranges nothing answers).

### 6.3 Smaller points

- **Undefined condition codes** after DIVU and DIVS (overflow, zero
  divisor), CHK and CHK2 differ from the 68020's in 315,800 of the
  20.6 million BASIC rounds (the count is in section 4). The manual
  says programs must not use them.
- **Trace of STOP in change-of-flow mode**: traced, by this project's
  choice; no oracle has a round for it.
- **Reserved encodings of the full extension word format** are decoded
  leniently (SPEC D-6) and are untested: no oracle generates them.
- **cpSAVE and cpRESTORE with coprocessor number 1** follow the same
  rule as the other numbers; WinUAE's data holds no such word.
- **CACR and CAAR** are stored and read back, and since S-polish their
  writes are shown on the cache control port (`docs/INTERFACE.md`). The
  core has no cache: what enable, freeze and the two clear requests do
  is the adapter's (built and tested in the adapter's session A5:
  `docs/ADAPTER_SPEC.md` section 13).
- **The reset reads** use function code 5 (supervisor data), not 6.
- **The RESET pulse** is 124 clocks; the adapter stretches it.
- **Clock margin** is 1.01 ns on the slowest of four seeds for the core
  alone and 0.86 ns on the slowest of sixteen seeds in the adapter's
  full top level, where the core is placed among 2,700 cells and 19
  block RAMs of other logic (the top level's memories are a skeleton
  until sessions A4 and A5). The same logic moves by 0.3 to 0.5 ns
  between seeds and between builds. The mapper lengthens every path to
  the longest one in its own delay model, so a change in one place
  moves paths everywhere; `syn/depth.py` shows the groups and
  `docs/ARCH.md` section 18 the ones that stand next in line.
- **The LUT4 figure moves** by a few hundred between synthesis runs of
  nearly the same logic (4,821 and 4,943 in S-final); the figure
  without wide LUTs (3,818 and 3,861) is the steadier one. Both are
  given for every step of S-polish in `docs/ARCH.md` section 17.
- **The speed figure is a simulation figure** with ideal 2-clock
  memory. With the adapter's real caches and SDRAM controller, in
  simulation, bench c from fast RAM takes 4.954 clocks per instruction
  (adapter session A5; the same with the complete adapter of session
  A6). Nothing has run on hardware yet.
- **Verification is by simulation only.** The core has not run in an
  FPGA, and has not booted an operating system.

## 7. Numbers

| | |
|---|---|
| Source | `rtl/cr68020.v`, `tools/ucode/ucode.py` |
| Flow ROM | 967 of 1,024 words; 896 of 1,024 entry rows with microcode |
| LUT4 (yosys `synth_ecp5 -abc9`, nextpnr count) | 4,896 |
| LUT4 cells without wide LUTs | 4,077 |
| Flip-flops | 2,168 |
| Block RAM (DP16KD) | 9 (entry ROM 4, flow ROM 4, row class ROM 1) |
| DSP (MULT18X18D) | 4 |
| Worst path, seeds 1 to 4 | 9.81, 9.98, 9.60, 10.27 ns (limit 11.75; margin 1.48 ns) |
| Worst path in the adapter's full top level, seeds 1 to 16 | 10.15 to 10.89 ns, mean 10.54 (margin 0.86 ns); 8,096 cells and 28 block RAMs with the skeleton |
| Bench c | 4.202 clocks per instruction: 31,021 clocks, 7,383 instructions, D0 = `$61FEF797` (4.058 before A2b) |
| Bench c from fast RAM through the adapter's caches (session A5) | 4.954 clocks per instruction: 36,564 clocks, 7,381 instructions; 5.066 with cold caches; the adapter's top level with the core: 8,311 cells, 28 block RAMs, 10.20 to 11.54 ns over 16 seeds |
| The complete adapter in simulation (session A6: control board, boot ROM, MapROM) | bench c from fast RAM unchanged at 4.954 clocks per instruction (5.065 cold); the top level with the core: 8,587 cells, 29 block RAMs, 4 DSPs, 10.04 to 11.68 ns over 16 seeds (all meet 11.75; thirteen with 0.92 ns of margin or more); `make -C tb adapter` 117 of 117 runs |
| The complete design after the timing round (session A5b) | 8,657 cells, 3,698 flip-flops, 29 block RAMs, 4 DSPs; 10.01 to 10.74 ns over seeds 1 to 16 (margin 1.01 ns, mean 10.44), 9.93 to 10.69 over seeds 17 to 32; bench c from fast RAM 4.954 (5.065 cold), as before |
| ... with the debug channel (session A7, part 2) | 9,809 cells, 4,723 flip-flops, 32 block RAMs, 4 DSPs; 10.25 to 11.67 ns over seeds 1 to 16 (margin 0.08 ns, mean 10.92); 2 of 88 placements of the step 3 files miss 11.75 ns, the packed files have 1.07 ns or more; every clock count unchanged |
| ... after the timing round of session A7, part 3 | 9,920 cells, 4,751 flip-flops, 32 block RAMs, 4 DSPs; 9.85 to 10.82 ns over seeds 1 to 16 (margin 0.93 ns, mean 10.22), 9.56 to 10.67 over seeds 17 to 32; every clock count unchanged; `make -C tb adapter` 159 of 159 runs |
| Smoke | 4.409 clocks per instruction, D0 = `$AEE0267A` |
| Reference records | 33,936 of 33,936 (58.2 clocks per record without waits) |
| Opcode map | 131,072 of 131,072 |
| Directed logs | 292, 58 and 173 lines, equal |
| WinUAE cputest | 22,404,441 rounds in 8 sets: all pass, 0 fail; the same with wait states (456,008 of them differ in undefined flags only; 37,156 traced rounds under odd vectors pass by the rule of section 4) |

## 8. How to repeat it

```sh
export PATH="$HOME/Devel/cleanroom-68020/.venv/bin:/opt/homebrew/bin:$PATH"
make -C tools oracle                # the Musashi runner
make -C tb ref                      # reference records (WAITS=3 for wait states)
make -C tb opmap
make -C tb directed
make -C tb smoke
make -C tools/bench trace && build/tb/tb_core build/bench/bench_c.bin
make -C tb wuae SET=BASIC           # and IRQ EXTSRC EXTDST AE ODDSTK ODDEXC ODDIRQ; WAITS=3
syn/run.sh                          # size and timing, seeds 1 to 4
```

The WinUAE data is outside the repository
(`~/Devel/m68k-ref/cputest-data/68020/`); `tests/WINUAE.md` says how it
was made and how it is read.
