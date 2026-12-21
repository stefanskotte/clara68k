# Plan: sessions and status

Each session does one row, marks it done here, and logs it in `LOG.md`.
The spec (S1) is written before any design. Designers work from the spec
and the manuals.

## Design priority: the owner's end goal

The owner, 16 December 2026, in their own words:

> "the important end for me is running an 68020 at a decent (amiga side)
> speed, with room for soft fpu and pipelining, which will secure good
> speeds without resorting to huge caches etc"

What it means for every later session:
- **Speed comes from the core's pipeline and its clock,** not from larger
  caches.
- **Room is kept on the LFE5U-25F for an FPU (row A10) and a deeper
  pipeline (row A9).** A session that adds cells, block RAMs or multipliers
  says in the log what it took from the figures below, and updates them.
- **Timing decides how much may be added, not a cell count** (the owner,
  20 December 2026; the rule is below the table).

**The budget today** (nextpnr's report for the complete design, `b64_top`
with the debug channel, at 12x, after the timing round of 20 December 2026, row A16; the falling-edge builds, the
rising-edge ones differ by about 100 cells):

| | Device | Used without the FPU | Left | Used with the FPU | Left |
|---|---|---|---|---|---|
| LUT4 cells (TRELLIS_COMB) | 24,288 | 10,698 (44 %) | 13,590 | 16,386 (67 %) | 7,902 |
| Block RAMs (DP16KD) | 56 | 32 (57 %) | 24 | 47 (84 %) | 9 |
| Multipliers (MULT18X18D) | 28 | 4 (14 %) | 24 | 8 (29 %) | 20 |

**Timing today** (row A16; `docs/ADAPTER_ARCH.md` section 9.19): 12x, limit 11.75 ns, seeds 1 to 16: without the FPU
9.47 to 10.33 ns (1.42 ns of margin), with the FPU 9.85 to 11.15 ns (0.60 ns; 0.82 ns on the 8 seeds of each of the two
bitstreams). 14x, limit 10.07 ns: without the FPU 16 of 16 seeds, 0.11 ns on the worst; with the FPU 7 of 16, the worst
0.63 ns over. **Place and route is run with `--placer-heap-timingweight 30`** (`PNR_OPT` in `syn/synth.sh`): every
figure after 20 December 2026 is with it, every figure before with nextpnr's 10.

**The rule for size, since 20 December 2026** (the owner: "Yes please go with
your suggestion"; the log entry of that date):

- Anything that adds cells must still close at 12x (limit 11.75 ns) on
  **all 8 seeds, with about 0.5 ns of margin**. Both builds do since row A16.
- Every session reports the cell count and what is left of the chip's
  24,288. No session stops at a number.
- The hard limits are the chip's: 24,288 LUT4 cells, 56 block RAMs and 28
  multipliers.

Two figures that this section used before are dropped as limits: the
stop-and-ask point of 17,500 cells (O-31, 17 December 2026), which a session
had proposed and which was never a limit of the chip, and the line of "about
18,000 cells, above which routing gets hard", which came from the experience
of the owner's other (incumbent) build and not from this design. Rows below
and older log entries that count "left of 17,500" or "to the 18,000 line"
stay as they were written, as history.

The FPU, the extra pipeline
stages and the later stages below share the room. (A10 part 3's timing round took 155. A9 part 1 took 480: 165 when the clock became a
parameter, with the same logic, and 315 in the timing round, about 110 of them
for the mapper settings. The 14x build has 28 more for its PLL block. Block RAMs and
multipliers did not change.)

**The FPU** (row A10, a build option, off), complete since A10 part 4 on 17 December 2026: the design with it is **15,620 cells** at 12x (64 %), 45 block RAMs and 8
multipliers, so the FPU takes about 5,400 cells, 13 block RAMs and 4 multipliers. (Without it: 10,228 cells.) That left 8,668 cells of the chip's 24,288, 11 block RAMs
and 20 multipliers. **Today's `main`** (19 December 2026, the log's entries of that date): **16,309 cells** with the FPU at 12x as merged, **7,979 left of 24,288**, 47 block RAMs (9 left) and 8 multipliers (20 left); 8 seeds 10.10 to 11.15 ns of 11.75. As placed for the board's step 4: 16,342 and 16,335 cells with the FPU, 10,654 and 10,758 without it. The FPU's microcode has 866 of 1,024 words in use and the macro programs 613 of 1,024.
*After the speed round of 18 December 2026 (branch `a10-fpu-speed`, **not merged**): 15,416 cells, 47 block RAMs and 8 multipliers, so the FPU takes about 5,200 cells, 15 block RAMs and 4 multipliers, and 9 block RAMs
are left; the microcode has 897 of 1,024 words in use, the macro programs 948 and the register file 812 of 1,024 numbers.*

## Phase 1: the core

| # | session | ends with | status |
| --- | --- | --- | --- |
| S1 | **Specification**, from the manuals only: `docs/SPEC.md`. It covers the programmer's model, every instruction (operation, flags, sizes, addressing modes allowed, encodings as tables in your own words), the addressing modes and extension words, exception processing (causes, priorities, vectors, the stack frame formats a 68020 uses, RTE), interrupts, reset, privilege, trace, MOVEC registers, and what is out of scope. It also lists every point the manual leaves undefined. | A spec a hardware designer can build from without the manuals open. | done (14 December 2026): `docs/SPEC.md` and `docs/spec/*.md`. 34 decisions on undefined points in SPEC.md section 5; the provisional ones are for S2 to confirm against the oracles. |
| S2 | **Test oracle and harness:** build Musashi as a 68020 reference runner, plus a generator of randomised single-instruction test programs (registers, flags and memory before and after; exceptions recorded). Compare Musashi against the spec on a sample and log where Musashi disagrees with the manual. Investigate WinUAE cputest: can its test data be generated on this Mac and run against a Verilator model? Plan that, but don't build it yet. | A test generator, and a reference results file from Musashi. | done (14 Dec 2026): `tools/oracle`, `tools/testgen`, `tests/` (start at `tests/README.md`). Generating WinUAE test data is planned, not built: it needs the owner's decisions in `tests/WINUAE_CPUTEST_PLAN.md`. |
| S3 | **Architecture:** from SPEC.md and the requirements, choose the CPU's organisation, and prove the size and clock early. Write `docs/ARCH.md`, build the datapath and control skeleton in RTL, and synthesize and place-and-route it on the LFE5U-25F (4 seeds) for LUT4 and the worst path. Estimate clocks per instruction on bench c. | A design that fits the budget and closes at 85.13 MHz, measured. | **done** (14 December 2026): skeleton measured at 3,859 LUT4, 8 block RAMs, 4 DSPs, worst path 10.76 ns over 4 seeds; bench c estimate 4.02 clocks per instruction. See `docs/ARCH.md`. Starter instruction set only; S4 must re-measure after every step. |
| S4 | **Implementation**, in testable steps (the sub-rows below). Each step ends with the generator's tests for its scope equal to the oracle (or the spec, where the oracle is wrong), and with size and timing re-measured on 4 seeds. `make -C tb ref` is the regression for every step. | 0 differences on the full instruction set; bench c clocks per instruction measured. | **done** (15 December 2026): rows S4a to S4e are done. 0 differences on the whole reference (33,800 records); bench c on the core 4.058 clocks per instruction; 4,874 LUT4, 10.84 ns. |
| S4a | The base integer set: everything a 68000 has in user mode (moves, arithmetic, logic, shifts and rotates, bit operations, BCD, compares, branches, DBcc, Scc, MOVEM, MOVEP, LINK/UNLK, 16-bit multiply and divide) with all 68000 addressing modes. The reference-record runner `tb/tb_ref.cpp` and the scope selector `tb/select.py`. | S4a records equal to the reference. | **done** (14 December 2026): 8,909 of 8,909 S4a records of `tests/ref/random-1` pass, with and without random wait states; 53,778 of 53,778 from a second seed. 4,387 LUT4, worst path 11.17 ns over 4 seeds (margin 0.58 ns: see the log, S4b should shorten the dispatch path first). bench c estimate 4.06. |
| S4b | Exceptions, privilege and interrupts: the exception entries and stack frames, RTE, TRAP/TRAPV/TRAPcc/CHK, zero divide, privilege violation, the exact illegal-opcode decode (validity classes), MOVE to/from SR, ANDI/ORI/EORI to SR, MOVE USP, MOVEC, MOVES, STOP, RESET, BKPT, trace, the interrupt input and autovectors. | Records with an exception or a supervisor instruction equal to the reference. | **done** (14 December 2026): 13,242 of 13,242 S4b-scope records of `tests/ref/random-1` pass (the 8,909 of S4a among them), with and without random wait states; 79,432 of 79,432 from a second seed. Directed tests: the class of all 65,536 operation words in both privilege states equals `tests/ref/opmap.txt` (apart from 1,708 words of S4d instructions, listed in the test); an interrupt/trace/STOP/RESET program equals Musashi (292 log lines), and a second one equals the manual where Musashi differs (44 lines). 4,450 LUT4, worst path 11.12 ns over 4 seeds (margin 0.63 ns). bench c estimate 4.06, unchanged. Not in this row and not done: bus error and address error (row S4e). |
| S4c | The 68020 addressing modes: scaled index in the brief format, the full format (base and outer displacement, suppression, memory indirect pre- and post-indexed), also PC-relative. | Records with 68020 modes equal to the reference. | **done** (14 December 2026): 22,483 of 22,483 S4c-scope records pass (16,422 of `tests/ref/random-1`, the 13,242 of S4b among them, and 6,061 of the new `tests/ref/random-2`, which holds full-format records only), with and without random wait states; 98,323 of 98,323 from a second seed. The opcode-map test and the two directed programs are unchanged and pass. The runner now also checks the address space of every data access and the read-modify-write output. The dispatch path was restructured first (4,406 LUT4, 10.82 ns). Final: 4,809 LUT4, worst path 10.87 ns over 4 seeds (margin 0.88 ns); the LUT4 figure moved between 4,282 and 4,809 for the same logic content (see the log). bench c estimate 4.06, unchanged; on the core itself bench c now runs its first 695 instructions (same addresses as Musashi, 4.09 clocks per instruction) and stops at the 696th, the first MULS.L, which is S4d. Reserved full-format encodings are decoded leniently (SPEC D-6) and are untested: no oracle record holds one. |
| S4d | Bit fields, CAS/CAS2, CHK2/CMP2, PACK/UNPK, MULx.L and DIVx.L, EXTB.L check, RTD check, and whatever is left. bench c runs on the core itself (it needs MULx.L and scaled indexing). | 0 differences on the whole reference; bench c measured, not estimated. | **done** (14 December 2026): 33,737 of 33,737 S4d-scope records pass, with and without random wait states: all of `tests/ref/random-1` and `random-2` apart from the 63 records that need S4e's address error (traced JMP/JSR to an odd target), and the new `tests/ref/random-3` (5,892 records of the S4d instructions with corner cases). EXTB.L (60 records) and RTD (143) are among them. The operation-word test matches `tests/ref/opmap.txt` with no exceptions; `exc.s` and `exc2.s` unchanged. **bench c on the core: 4.058 clocks per instruction** (D0 and the instruction addresses equal to Musashi; estimate 4.06). The shift controls, the first word's source and the Scc value were registered first (4,120 LUT4, 10.36 ns). Final: 4,680 LUT4 (3,686 LUT4 cells without wide LUTs), worst path 10.64 ns over 4 seeds (margin 1.11 ns). Interface additions: `d_size` = 3 for a three-byte bit-field access, and `d_rmw` as a level over CAS/CAS2 (`docs/INTERFACE.md`). The flow ROM is 91% full (933 of 1,024 words) and every code of the special-action, condition, dispatch, flag and special-source fields is used: see ARCH section 14 before S4e. |
| S4e | Bus error and address error: `i_berr` and `d_berr` on ordinary accesses, an odd instruction address, the long frames (`$A`, `$B`) and RTE of them as SPEC.md decides, the double fault and `halted`. Directed tests (the reference records have neither). Added in S4b: these were pencilled in for an "S5" in `docs/ARCH.md` and `docs/INTERFACE.md` but had no row here. | Directed bus error and address error tests equal to the spec; size and timing re-measured. | **done** (15 December 2026): the whole reference passes, 33,800 of 33,800 records with and without random wait states (the 63 traced JMP/JSR records to an odd target among them; the default scope of `make -C tb ref` is now `all`). Directed test `tests/directed/berr.s`: 22 cases, 165 log lines equal to the spec-derived log, with and without wait states (reads, writes, TAS and CAS, MOVEM, TRAP and interrupt frame writes, opcode and extension word fetches, an unused faulting prefetch, address error, wrong version number, software completion of a write and of a read, trace, and three ways into `halted`). Musashi models only the vector, SR and PC of a bus error; those are compared, the rest is against the spec. Recovery is restart, not continuation, and a write fault is reported late: `docs/ARCH.md` section 15 and `docs/INTERFACE.md` say what a handler and the adapter can rely on, and list the limits. Opcode map, `exc.s`, `exc2.s` unchanged; bench c 4.058 clocks per instruction, unchanged. 4,874 LUT4 (3,819 LUT4 cells without wide LUTs), worst path 10.84 ns over 4 seeds (margin 0.91 ns). Flow ROM 968 of 1,024 words. Not tested: a fault in the reset vectors (the bench cannot make one). |
| S-final | WinUAE cputest run as the independent final check; the interface document; a report. | **Stop point:** the core passes, fits under 5,700 LUT4, closes at 85.13 MHz, and beats 7.0 clocks per instruction on bench c. | **done** (15 December 2026): the stop point is met. WinUAE cputest, eight sets with and without wait states: 22,404,441 rounds, 22,372,441 pass, 32,000 fail (DBcc with an expired counter and an odd target: the 68020 takes an address error there, this core does not; left by decision). Inside the passes, 1,387,216 rounds differ only in the address error model (frame `$A` at the next boundary against the 68020's frame `$B` inside the instruction, SPEC D-28) and 456,008 only in flags the manual leaves undefined. Eleven core changes came out of it (`docs/REPORT.md` section 5), among them one decode bug (cpSAVE/cpRESTORE in user state), NOP under T0, and reset not clearing VBR. Reference 33,999 of 33,999, opcode map and directed tests equal. **4,943 LUT4** (3,861 LUT4 cells without wide LUTs), 8 block RAMs, 4 DSPs; worst path **11.47 ns** on the slowest of 4 seeds (margin 0.28 ns, down from 0.91: see the log); bench c **4.058** clocks per instruction. `docs/INTERFACE.md` is complete for the adapter; `docs/REPORT.md` is the report. Not done by anyone yet: the adapter, and a run in the FPGA. |
| S-polish | Hardening after S-final, at the owner's request: (1) timing margin by structure, at least about 0.8 ns on the worst of 4 seeds, without hurting bench c; (2) DBcc with an expired counter and an odd target takes the 68020's address error; (3) the address error as the 68020 takes it (frame `$B` inside the transferring instruction), and the bench's address-error-model allowance removed; (4) a cache control port that shows CACR and CAAR writes to the adapter. | All regressions pass at every step; WinUAE's set AE has no failure; size and timing re-measured on 4 seeds. | **done** (15 December 2026): all four goals. Worst path 10.93 ns on the slowest of 4 seeds (10.65, 10.93, 10.69, 10.87), margin 0.82 ns (S-final: 0.28); 5,185 LUT4, 4,111 LUT4 cells without wide LUTs, 1,826 flip-flops, 8 block RAMs, 4 DSPs. Bench c unchanged: 4.058 clocks per instruction, D0 = `$61FEF797`. WinUAE cputest, eight sets with and without wait states: 22,404,441 rounds, all pass, 0 fail (AE: 759,920 of 759,920; the address-error-model allowance is gone; 37,156 traced rounds under odd vectors pass by a bench rule that `tests/WINUAE.md` explains). Reference 33,936 of 33,936 (the 63 traced jumps to an odd target are left out: they describe the earlier address error), opcode map 131,072, directed logs 292, 58 and 173 lines equal. Details: `docs/ARCH.md` section 17, `docs/REPORT.md`, `docs/LOG.md`. |

## Phase 2: the adapter

The specification is `docs/ADAPTER_SPEC.md`, the organisation
`docs/ADAPTER_ARCH.md`, reused material `docs/THIRD_PARTY.md`. Every
session re-measures size and timing with `syn/adapter/run.sh` (4 seeds)
once its RTL is in the top level, runs the core's regressions unchanged,
and logs its sources. A build is not done until the owner has run it on
the board.

| # | session | ends with | status |
| --- | --- | --- | --- |
| A1 | **Specification and plan:** the board's pins checked against the KiCad board file, the 68000 bus as the Amiga needs it, memory map, autoconfig, fast RAM, MapROM, SDRAM, caches; what is reused from jbilander's gateware; the organisation; a skeleton of the whole top level synthesised and placed on the LFE5U-25F with the board's pins (4 seeds); a bench c estimate with cache and SDRAM latencies; the plan of the Amiga model and the test ROM. | Specification, architecture, measurements, these rows. | **done** (15 December 2026): `docs/ADAPTER_SPEC.md`, `docs/ADAPTER_ARCH.md`, `docs/THIRD_PARTY.md`, `syn/adapter/` (constraints, skeleton, run script), `tb/tb_est.cpp`. Pins: 65 of 66 bus pins of the reference constraint file agree with the Rev C board file; the A8 to A17 switch enable is on ball P12 by the board file, not M11 (open point O-4). No source text reused from the reference gateware; its pins, measured constants, numbers and register layout are. Skeleton of the whole top level with the core, 4 seeds: **8,244 cells, 3,299 flip-flops, 27 block RAMs, 4 DSPs; worst path 11.67 ns on the slowest seed (11.41, 11.67, 11.00, 10.80), margin 0.08 ns**, after seven runs that moved every block RAM output behind a register (first run: 15.46 ns). bench c estimate with the latencies of that structure: **4.649 clocks per instruction** (4.742 with cold caches). The skeleton is not simulated. Open points O-1 to O-11 for the owner in the specification, section 18. Not done: nothing was run on hardware or simulated; the pins' flip-flop use was not checked in the tool's report. |
| A2 | **Amiga model and bus master, part 1.** `tb/adapter/`: the model of the Amiga side (7M with a settable phase, bus switches, the bus checker that enforces the 68000's timing rules, decoder with DTACK and wait clocks, Chip RAM, ROM with overlay, console register) and the first test ROM. `rtl/adapter/`: top level, decoder, the grid, E, the 68000 read and write cycles with wait states, the splitting of the core's accesses, reset in both directions and the power-up hold. No SDRAM yet: the core runs from the model's ROM and Chip RAM. | The test ROM's start-up and bus tests (ARCH 8.2, items 1 and 2) pass with the bus checker silent, over all 12 phases of 7M and with random wait clocks; `make -C tb adapter`. | **done** (15 December 2026; the timing margin the owner asked for with it was delivered by row A2b). In the session itself: `make -C tb adapter` passes 55 of 55 runs with the bus checker silent (the test ROM's 14 log lines equal `tb/adapter/rom/rom.exp` on all 12 phases of 7M, with and without random wait clocks, over DTACK from 60 to 340 ns after AS, with clock skew; three runs that must fail do fail), and the decoder agrees with an independent copy of the memory map on 4,000,000 addresses. Ahead of A3, because the start-up needs the CIA: E-clock cycles with VPA and VMA, BERR, and plain CIA registers in the model. `b64_top`: 5,687 cells, 8 block RAMs, worst seed 11.17 ns (margin 0.58). **Left:** the full top level (the real grid, reset and bus master with the skeleton of SDRAM and caches) is 8,414 cells, 27 block RAMs, 11.42, 11.89, 11.40, 10.64 ns: seed 2 misses 11.75 ns by 0.14 ns. The adapter's own paths were shortened and are off the list; the paths left are inside the core, and the adapter cannot shorten them (`docs/ADAPTER_ARCH.md` 9.3). The owner decided on a core timing session: row A2b. Core regression unaffected; bench c 4.058, estimate 4.649, both unchanged. Not tested yet: a 7M that stops, a grid slip after lock, HALT alone from outside. |
| A2b | **Core timing for the full top level** (open point O-12, option a): restructure the core so that the full top level (adapter, skeleton of SDRAM and caches, core) closes on all of 8 seeds with a worst-seed margin of about 0.8 ns, by structure; clocks per instruction may be spent and must be measured. | The core's whole regression after every change, the eight WinUAE sets at the end, `make -C tb adapter`; 8 seeds of the full top level; bench c and the estimate. | **done** (15 December 2026). Full top level, seeds 1 to 8: **10.80, 10.40, 10.62, 10.85, 10.69, 10.47, 10.15, 10.54 ns** (before: 10.53 to 11.93, three seeds over 11.75); worst margin 0.90 ns; seeds 9 to 16 also meet (worst of 16: 10.89 ns, margin 0.86). 8,096 cells, 3,412 flip-flops, 28 block RAMs. Core: 4,992 LUT4, 4,082 LUT4 cells without wide LUTs, 1,920 flip-flops, 9 block RAMs (was 8), 4 DSPs; alone 10.69, 10.74, 10.19, 10.66 ns. **Cost: bench c 4.202 clocks per instruction (was 4.058), estimate 4.793 (was 4.649)**: the first opcode after a change of flow waits one clock for its class. What changed: the early decode starts from a row class ROM read when a word enters the prefetch queue; the first word's fields and validity class from a 64-entry table; the B operand's source decoded at word load; flip-flops of their own for the control hub; smaller cuts; one more state in the skeleton's SDRAM controller. Regression: all eight sets (BASIC, IRQ, EXTSRC, EXTDST, AE, ODDSTK, ODDEXC, ODDIRQ), 22,404,441 rounds, all pass and 0 fail, both without waits and with waits 0 to 3 (BASIC alone 20,643,656 rounds each way). Details: `docs/ARCH.md` section 18, `docs/ADAPTER_ARCH.md` 9.4, `docs/LOG.md`. Left for later: the cones next in line (ARCH 18) and the data cache's way choice (for A5). |
| A3 | **Bus master, part 2:** E-clock cycles with VPA and VMA and a CIA model (the cycles, BERR and plain CIA registers were built in A2; A3 adds the CIA's timers and the checks); interrupts (IPL filter, the acknowledge cycle with autovector, vector and spurious); bus arbitration with the scripted second master; HALT and BERR; the Chip RAM write queue with its ordering rule. | Test ROM items 3, 6 and 8 pass; the checker verifies E, VMA and that nothing is driven while the bus is granted. | **done** (15 December 2026; finished by session A4): everything the row lists is built and passes its tests. The two things left open in A3 itself were delivered in A4: item 8's loop in fast RAM goes on while the bus is granted to another master (test ROM, with a must-fail run), and the Chip RAM queue's benefit is measured (eight writes from fast RAM hold the core 52 clocks, 1,074 without the queue). The timing margin is reported with row A4 and carried by row A4b. Open point O-13 is answered: 3 clocks of 7M stay the default, as a parameter; the hardware test in A7 decides. `make -C tb adapter` at the end of A3: 70 of 70 runs, 9 of them must fail and do |
| A4 | **SDRAM and fast RAM, without caches:** the SDRAM model from the datasheet with its rule checks; the controller (initialisation, open rows, bursts, refresh), the write buffer; the 32-bit region at `$08000000` and the Zorro II board with autoconfig (chain, shut-up, smaller sizes, `cfgout_n`). Every SDRAM access goes to the controller. | Test ROM items 4 and 5 pass (without the cache cases), the SDRAM model reports no rule broken, refresh interval checked over a long run. | **partial** (15 December 2026): everything the row lists is built and passes; one thing of the session's brief is left, the timing margin. Built: `tb/adapter/sdram_model.h` (the IS42S16160J from its datasheet, with rule checks), `rtl/adapter/b64_sdram.v` (power-up sequence, one open row per bank, reads of 1 to 4 long words ended by a burst stop, a write buffer of 8 entries, refresh every 640 clocks, capture edge by parameter), `b64_zorro.v` (the fast RAM board: 8 MB, after a shut-up 4, 2, 1 MB, then it gives up; `cfgout_n`), `b64_ports.v` serving both ports from the SDRAM without caches. `make -C tb adapter`: **84 of 84 runs**, 17 of them must fail and do; the SDRAM model reports no rule broken in any passing run, each of which lasts about 87 ms of simulated time (the 64 ms refresh rule is in force; longest gap between refreshes 7.65 µs). Test ROM items 4 and 5 (without the cache cases) and A3's two pass. **bench c from fast RAM on the real RTL without caches: 9.75 clocks per instruction** (D0 `$61FEF797`); estimate with caches and the real controller's clocks 4.829 (was 4.793). Full top level (real SDRAM controller, autoconfig and decoder; skeleton caches): **8,353 cells, 28 block RAMs; seeds 1 to 8: 10.36 10.61 10.49 11.11 10.62 10.31 10.82 10.11 ns; seeds 9 to 16 all meet (worst 10.87)**; `b64_top`: 6,752 cells, 10.39 10.74 10.39 10.70 ns. No worst path is in the SDRAM or fast RAM logic (two adapter paths that were, were restructured). **Left: the margin is 0.64 ns on the worst of 16 seeds (goal about 0.8), and the paths that decide it are in the core: row A4b.** Details: `docs/ADAPTER_ARCH.md` 7 and 9.6, `docs/ADAPTER_SPEC.md` 9, 10, 12, `docs/LOG.md` |
| A4b | **Core timing, second round** (proposed by session A4; the owner or coordinator decides whether before or together with A5): the two cones that are the worst path on 11 of 16 seeds of the full top level: second operand and register file through the shift count's decoding into the multiplier's operand register; bit field registers and operand select through the stall logic to the prefetch queue. | As A2b: the core's whole regression after every change, the eight WinUAE sets at the end, `make -C tb adapter`, 16 seeds of the full top level with a worst margin of about 0.8 ns; bench c and what it cost. | **not run** (coordinator's decision in session A5: the caches first, the timing round afterwards in the real context). Replaced by row A5b, which starts from the measurement with the real caches |
| A5 | **Caches:** instruction and data cache with fast and ordinary hits, line fills, the snoop, clears from the core's cache port, default and strict mode; the pending-write comparator. bench c from fast RAM on the real RTL. | Test ROM item 5 complete (self-modifying code, misaligned and line-crossing accesses) and item 10; **bench c measured under 7.0 clocks per instruction** (estimate 4.65); a random test that compares every read with a plain memory model, caches on, for millions of accesses. | **done** (15 December 2026), with one thing of the session's brief carried to row A5b: the timing margin of one seed in sixteen. Built: `rtl/adapter/b64_icache.v` (1,024 lines of four long words; four recent-line registers and a next-line register for 2-clock hits, ordinary hits in 5, line fills that start at the wanted long word and give the beats to the core, a single long word read in strict mode, the snoop's copy of the tags, clears from the cache port), `b64_dcache.v` (read hits in 3 clocks on a recent line and 5 otherwise, writes into the write buffer in 2 with the cache updated behind them, the pending-write comparator), `b64_ports.v` rewritten around them; the strict mode bit is a register the bench sets until A6's control board owns it. **bench c from fast RAM on the real RTL: 4.954 clocks per instruction** (36,564 clocks for 7,381 instructions, D0 `$61FEF797`); 5.066 with both caches emptied at the start of the timed pass; estimate 4.829, without caches 9.75, the incumbent 7.03. **Random test** (`tb/adapter/tb_cache_rt`, the two ports without the core, the real decoders and SDRAM controller, a plain memory model): 16 seeds of 20 million clocks on the final RTL without an error (320 million clocks: 28.4 million fetches, 13.8 million data reads and 9.2 million writes, with clears, mode and map changes and resets among them); it found four errors of the first version and three of the later timing changes, each repaired (log). `make -C tb adapter`: **105 of 105 runs**, 31 of them must fail and do (14 new: one per cache rule in the random test, six of them again in the test ROM). Test ROM: item 5 complete (self-modifying code by word, byte and line-crossing long word writes, four routines sharing a cache line, read after write, every size and alignment across long words and lines) and item 10 (CACR clear and clear entry seen in the count of line fills, strict mode off, on, frozen). **Size and timing** (`b64_top` with every real block; the skeleton is gone): 8,311 cells, 3,368 flip-flops, 28 block RAMs, 4 DSPs; seeds 1 to 16: 10.37 10.40 10.71 10.81 10.39 10.68 10.36 10.26 10.57 10.29 10.37 10.55 10.70 10.47 11.54 10.20 ns: all meet 11.75; fifteen have 0.94 ns of margin or more, seed 15 has 0.21. No cache, SDRAM or write buffer path is the worst on any seed (11 in the core, 5 from the core's data address through the interrupt-level gate into the core). The core was not changed; its regression is unchanged (33,936 records with and without waits, opcode map, directed logs, bench c 4.202) |
| A5b | **Timing round in the real context, and the caches' speed** (proposed by session A5; the owner or coordinator decides whether before A6, with it, or after the first hardware results). Timing: one seed of sixteen has 0.21 ns of margin (11.54 ns, a core path that is mostly wire: fetch release through the predecode into a predecode register); the others have 0.94 or more. Options, with what they cost: (a) the core's cones that take turns as the worst path, as row A4b listed them, plus the predecode path of seed 15: registers of their own for the predecode's inputs (a few dozen flip-flops, no clocks if done as A2b did it) and a register between the second operand and the shift count's decoding (one clock in every shift and multiply; bench c perhaps 0.02 to 0.05 clocks per instruction): a core change, so the whole regression with the eight WinUAE sets; (b) the interrupt-level gate (worst path on 5 seeds, at 10.26 to 10.81 ns): the adapter's decision "this access touches the interrupt registers" taken from a register one clock later, if session A3's rule allows the level to stay visible one clock longer (to be shown with A3's must-fail runs; no clocks, about 10 cells); (c) accept the figures: every seed meets, and the mean is 1.2 ns under the limit; a bitstream is built from a seed that is known. Speed (specification O-16): eight recent-line registers in the data cache (measured 4.919 against 4.954; about 100 cells and a wider compare in the data port's request clock); data reads over two long words whose lines are not both in the recent set done with one look-up for both halves instead of two in a row (214 reads of bench c at 9 to 13 clocks; about 0.1); the next-line look-up in 3 clocks instead of 4 (about 0.03). | As A2b for a core change: the core's whole regression after every change, the eight WinUAE sets at the end; `make -C tb adapter` with the random test on 16 seeds; 16 seeds of `b64_top` with a worst margin of about 0.8 ns; bench c on the core and from fast RAM, and what each step cost or gained. | **split by the coordinator (session A6).** The adapter part, option (b), was done in A6: the interrupt-level gate's decode goes through a register and the first clock of every data access hides the level, so A3's rule is kept with no clock added anywhere; that path is the worst on no seed now (it was on 5 of 16). **The core part, option (a): done** (15 December 2026, session A5b; asked for before the hardware results after all). No clock was spent: what the ALU clock decodes is registered a clock earlier, the shift count is worked out in the operand clock, the flow condition is chosen there too, and the word's part of the early decode is made in the queue (`docs/ARCH.md` 19). Complete design: 8,657 cells, 3,698 flip-flops, 29 block RAMs, 4 DSPs; **seeds 1 to 16: 10.01 to 10.74 ns, mean 10.44, worst margin 1.01 ns**; seeds 17 to 32 of the same netlist 9.93 to 10.69. Core: 4,896 LUT4, 4,077 without wide LUTs; alone 9.60 to 10.27 ns. bench c 4.202 on the core and 4.954 (5.065 cold) from fast RAM, both unchanged. Regression: the reference with and without waits, opcode map, directed logs, the eight WinUAE sets with and without waits (22,404,441 rounds each way, none failed), 117 of 117 adapter runs. The figures it started from were A6's: 16 seeds 10.04 to 11.68 ns, all meet 11.75; thirteen have 0.92 ns of margin or more, three have less (seed 16: 0.75, seed 12: 0.47, seed 7: 0.07); 15 of the 16 worst paths are inside the core (into the multiplier's operand and result-zero registers: 6; stall and prefetch queue: 3; predecode, operand select and sequencing registers: 6), one runs from the core's instruction address into the instruction cache's recent-line registers at 10.21 ns. The speed items (O-16) are not wanted now (coordinator, session A6): they are noted in row A8 |
| A6 | **Control board, boot ROM, MapROM:** board 2 with its registers; `fw/bootrom.s` (adds the 16 MB with `AddMemList`); MapROM load, active, reset rules, reset vectors from the image. Documentation of the Amiga side read for it (DiagArea layout, `AddMemList`) is logged. Full regression; size and timing on the complete design. | Test ROM items 7 and 9 pass; everything of the first plan passes together; the complete design closes at 85.13 MHz on 4 seeds and its size is recorded. | **done** (15 December 2026), in simulation; the boot ROM's first call by a real Kickstart is A7's. Built: board 2 in the autoconfig chain (`b64_zorro.v`: type `$D1`, product 14, boot vector `$2000`, the base from D15 to D8); `rtl/adapter/b64_ctl.v` (the boot ROM in one block RAM, the identification and version words, the MapROM control word and the mode word, keyed word writes only, reads of every size in 5 clocks, load cleared by the RESET line, active and the strict bit kept through every reset, the change signalled to the instruction cache in the first clock of the new map, the reset vectors from the image); `fw/bootrom.s` (74 bytes: a DiagArea whose configuration routine calls `AddMemList` for the 16 MB at priority 10), written from Commodore's documentation, which is listed in the log; the strict mode bit is the board's register. Tests: test ROM items 7 and 9 and the control board in the autoconfig item (26 console lines); the random test drives the real control board (map changes by register writes with fetches in flight, RESET pulses, vector reads); six new fault bits, each with a must-fail run in the test ROM and in the random test. **`make -C tb adapter`: 117 of 117 runs** (43 must fail and do). **bench c from fast RAM: 4.954 clocks per instruction** (36,564 clocks, 7,381 instructions, D0 `$61FEF797`), 5.065 with the caches emptied (37,382 clocks). **Size and timing of the complete design:** 8,587 LUT4 cells, 3,450 flip-flops, 29 block RAMs, 4 DSPs; seeds 1 to 16: 10.57 10.83 10.04 10.21 10.50 10.29 11.68 10.56 10.34 10.60 10.55 11.28 10.65 10.31 10.62 11.00 ns, all meet 11.75 (mean 10.63); see row A5b for the margin. The core was not changed; its regression is unchanged |
| A7 | **First bitstreams for the owner's board,** in steps, each a `.bit` the owner copies to the iCELink drive and reports on: (1) pins only: LEDs, E on the socket, RESET released, nothing else driven; (2) SDRAM memory test from a small ROM-less program in the FPGA, result on the LEDs and the serial pin, both capture edges; (3) the full adapter: Kickstart 1.3, 2.04, 3.1 and 3.2 boot, fast RAM found, `PHASE_OFS` and `DTACK_LAT` confirmed or adjusted, cold start and warm reset repeated. (MapROM is not part of it: deferred, see the backlog.) Needs the owner's answers to open points O-4 and O-5 first. | **The owner has booted the four Kickstarts on an A500 or A500+** and run the benchmarks of `CLAUDE.md` (SysInfo, AIBB MemTest, xSysInfo); results in the log. | **in progress** (session A7, parts 1 to 3, 15 and 16 December 2026): **steps 0a and 0b have passed on the owner's module** (the core, caches and SDRAM at 85.00 MHz, both capture edges, no error). Steps 1 and 2 are built and wait for the carrier board to be assembled. Step 3 is built and simulated with a debug channel on the serial port, not yet run; it is loaded only after steps 1 and 2 have passed. Part 3: the owner's machine and the WiFi ROM (requirement W-1, specification 8.1, with a test), and the timing margin back by structure: **seeds 1 to 16 of the complete design 9.85 to 10.82 ns, worst margin 0.93 ns** (part 2: 0.08), seeds 17 to 32 9.56 to 10.67, no clock spent; `make -C tb adapter` 159 of 159 runs; all files of steps 2 and 3 rebuilt. The files are in `~/Devel/cleanroom-68020-bitstreams/a7/`. See "A7, step by step" below. **19 December 2026:** the owner is assembling the carrier ("Let's test on real hardware when you are ready, I will build the adapter"); steps 1 to 3 use those files unchanged. **Step 4 is built** for after step 3: today's `main` at 12x with and without the FPU, both capture edges, and a floppy that checks the FPU, in `~/Devel/cleanroom-68020-bitstreams/a10_1_main/` ("Step 4" below). **A later test, not part of steps 1 to 4 (the owner's answer to O-43, 20 December 2026):** HyperCache (HyperCache Professional, a commercial disk cache) as a general test of the adapter with a disk device, when the board has one (the SD card of row A12, or another disk); it uses neither the MMU nor the processor's caches and is not part of the 68030's target set (row A15). The copy is the owner's to supply: the program is not on Aminet, only its review. Not built, not scheduled |
| A8 | **After the first hardware results:** fixes; the bus cycles compared with a real 68000's where the owner can measure; (caching the ROM is answered: no, O-2); performance tuning against the incumbent's numbers, with the data cache's speed items of O-16 (eight recent-line registers, measured 4.919 against 4.954; one look-up for a read over two long words, about 0.1; the next-line look-up in 3 clocks, about 0.03). (The core part of row A5b, the timing margin, is done.) | Agreed with the owner after A7. | **simulation part done** (session A8-sim, 16 December 2026; merged into `main` the same day at the owner's request; not on hardware). The three speed items of O-16 are built and kept: the data cache's recent lines as a table of 16 (instead of eight registers, which left 0.46 ns of margin), one pass for a data read over two long words (5 or 6 clocks, was 6 to 13), the next-line look-up in 3 clocks. **bench c from fast RAM 4.954 -> 4.737** (36,564 -> 34,967 clocks), with empty caches 5.065 -> 4.869; item by item 0.091, 0.124 and 0.002. `b64_top`: 9,593 cells, 4,664 flip-flops, 32 block RAMs, 4 DSPs; seeds 1 to 16 at 10.79 ns or better (0.96 ns), mean 10.19. Requirement W-1 holds: all six ROM link runs see the same 3,336 data cycles in the ROM space, in order. Numbers in `docs/ADAPTER_ARCH.md` 9.12. **Waits for hardware:** the owner's steps 1 to 3 of A7 with the files built before the merge (commit 2247d61); then new bitstreams from the merged design and the benchmarks on the board (before and after, caches on), and everything else in this row: fixes, the bus cycles compared with a real 68000's, tuning against the incumbent's numbers. **19 December 2026: those bitstreams are built** (step 4 of "A7, step by step": `a10_1_nofpu_fall` and `a10_1_nofpu_rise` are the merged design without the FPU, `a10_1_fpu_*` with it); not run. Found while building them: **without the FPU, 3 of 16 placements of today's `main` miss 11.75 ns** (12.00, 11.77, 12.02 ns; one path, from the core's `rv` into `ird`, 10 ns of it wire); the files are from placements that meet it with 1.67 and 1.73 ns to spare. A timing round for that path is open (the log, 19 December 2026) |
| A9 | **Higher clock** (asked for by the owner, 16 December 2026). First **14x of 7M: 99.3 MHz, 10.07 ns**, by a timing round that spends no clocks, if possible. Then **16x: 113.5 MHz, 8.81 ns**, which probably needs an extra pipeline stage in the slowest paths; what that costs in clocks per instruction is measured before it is accepted. Switching between speeds at run time is considered here (this was a row of its own, the old A11). Where it starts from (the merged design): seeds 1 to 16 at 9.64 to 10.79 ns, mean 10.19; 6 of the 16 would meet 10.07 ns, none 8.81. The board's clock chip gives 12x; the other multiples would come from the FPGA's PLLs, which cannot take 7M itself (specification 2.1) and so would start from the 12x clock. To settle: the adapter's 7M grid, a counter of 12 steps today, must work at each multiple; with a divider in front of the PLL its phase against 7M may differ from one lock to the next; everything counted in system clocks (SDRAM timing and capture edge, the power-up hold, the serial port) has to follow. Room must be left for A10 | The complete design closes at each multiple over 16 seeds, with a margin agreed beforehand; the regressions of the core and the adapter pass at each; clocks per instruction and speed on bench c before and after; then the owner's board | **part 1 done** (16 December 2026, simulation and builds only, **not run on hardware**): the clock design is specified and built in (parameter `MUL`; specification 3.1), and 14x closes: 16 of 16 seeds meet 10.07 ns, mean 9.39, worst 9.81 (0.26 ns; 0.5 was the aim, 11 seeds have it). No clock spent: bench c 4.202 on the core, 4.737 from fast RAM, every 12x result line as before; 12x has 1.91 ns of margin (was 0.96). 16x: no seed meets 8.81 ns (worst 9.95), and the pipeline stages it would take cost about what the clock gains (`docs/ADAPTER_ARCH.md` 9.14). **Part 2 waits for** A7's hardware results, then: the SDRAM test at 100 MHz on the module (O-22), the 14x bitstream and its phase (O-21). **Answered by the owner, 16 December 2026:** O-19, "for now, switch it while running later": the speed stays chosen at build time for now; a switch at run time is wanted later (backlog row B-3), and the design should not rule it out. O-20, "yes its fine": CAS latency 3 at 14x. Whether 16x is worth a reorganised pipeline (O-23), "no, wait atleast for the fpu": no pipeline work for 16x before A10, looked at again after it. O-21 and O-22 stay open: they wait for the owner's hardware, after A7's steps 1 to 3 |
| A10 | **An FPU, as a 68882** (the owner, 16 December 2026: "I'd prefer fpu is a 68882"). To software it must look like a 68882: the instruction set, the data formats with packed decimal, FPCR, FPSR and FPIAR, the exceptions, the conditional instructions, and FSAVE and FRESTORE frames as a 68882's, so that software that tells the 68881 and the 68882 apart sees a 68882. **Answered by the owner, 16 December 2026** ("yes to all, use your recommendations"): (a) the transcendental and logarithmic instructions (FSIN to FLOG2, FETOX and its relatives, FSINCOS) are done **inside the FPU**, for example as microcoded iterative loops, not by a trap to software; (b) the basic operations are **IEEE-exact in every rounding mode and precision**, as a 68882; the transcendental ones are **within the error the 68882's documentation states**, not bit for bit as a real chip; (c) concurrency (overlap with integer instructions) comes **later**: first correct, then fast, but the design must not rule it out; (d) the MC68881/MC68882 User's Manual is an **allowed source** (**in place since 16 December 2026**, with the MC68882 Technical Summary, BR509, both supplied by the owner; paths and the OCR caveat are in `CLAUDE.md`); (e) the coprocessor interface and the FPU are **in scope** for this row (both now in `CLAUDE.md`). No FPU source code of any other implementation may be read. Verification: the FPU data of WinUAE's cputest, every difference judged on its own as for the integer core. Every line-F word traps today (decision D-2 in `SPEC.md`); `FPU_SPEC.md` section 5 says what changes | First step: a specification and an estimate of size and timing against the budget at the top of this file. **No RTL** before the owner has seen them | **part 1 done: specification and estimate; RTL not started** (16 December 2026, documents only). Specification: `docs/FPU_SPEC.md` (decisions F-1 to F-34) and `docs/spec/fpu-*.md`. Estimate: `docs/FPU_ARCH.md`: about 4,600 cells (3,600 to 5,500), 13 block RAMs, 4 multipliers, so about 14,700 cells for the whole design; FADD 18 clocks, FMUL 19, FDIV 53, FSQRT 61, FSIN 130, FETOX 100 (a 68882: 56, 76, 108, 110, 394, 500). These are counted, not measured; the largest risk is the 0.26 ns of margin at 14x in a fuller device. Test plan: `tests/FPU_TEST_PLAN.md`. **Answered by the owner, 16 December 2026:** "I agree with all, I have an accelerator board for this A1200 that has an onboard 68882 fpu". So, as recommended: O-24, built into the core, no coprocessor interface registers, a bus error at their addresses; O-25, a pending exception is cleared only the 68882's way; O-26, FATANH of +1 and -1 with the mathematical sign; O-27, the size (about 4,600 cells) is accepted; O-28, if the design with the FPU misses 14x, another timing round first, and meanwhile two builds, 12x with the FPU and 14x without it; O-29, part 2 starts now and does not wait for A7. O-30: the owner has a real 68882, on an accelerator board in an A1200. **Part 2 done** (16 December 2026, simulation and builds only, **not run on hardware and not usable as an FPU yet**): the probe program for that 68882 (`tools/fpu/probe/`; it **waits for the owner to run it**; since then made proof against any exception, two runs to END in WinUAE); the integer reference model (`tools/fpu/fpu_model.py`); the skeleton as a build option of the core that is off by default (`CR68020_FPU`): FMOVE, FABS, FNEG, FADD, FSUB, FMUL, FCMP, FTST from registers and memory in B, W, L, S, D, X, FMOVE.X to memory, moves of one control register; no exception is reported, the rest still traps. 0 differences to the model in 1,000,000 cases on the unit and 592,074 values on the core. With it the design is 13,847 cells, 38 block RAMs, 8 multipliers: **12x closes on 8 of 8 seeds (worst 10.36 ns, margin 1.39); 14x misses on 3 of 8 (worst 10.68 ns, 0.61 over)**, in the core and the adapter, not in the FPU. Without it the netlist is unchanged. **Part 3:** the timing round that O-28 asks for, then the rest of the instructions; the list is at the end of the session's entry in `docs/LOG.md`. **Part 3 done** (17 December 2026, simulation and builds only, **not run on hardware; not yet a 68882**): the timing round (16 of 16 seeds at 14x with the FPU of part 2); zeros and the transfer direction without extra clocks; FDIV, FSGLDIV, FSQRT, FSGLMUL, FINT, FINTRZ, FGETEXP, FGETMAN, FSCALE, FMOD, FREM and the B, W, L, S, D outputs; pending exceptions, FBcc, FScc, FDBcc, FTRAPcc, FMOVEM, the reset, F-2, and FSAVE and FRESTORE with **provisional** frames. 0 differences to the model in 1,000,000 cases on the unit and 1,691,770 values on the core. Still the line-F trap: packed decimal, FMOVECR, the transcendental functions, the redundant codes. With it the design is 15,986 cells, 43 block RAMs, 8 multipliers: **12x closes on 16 of 16 seeds (worst 10.74 ns, margin 1.01); 14x misses on 2 of 16 (worst 10.14 ns, 0.07 over)**. Without it nothing changed after the timing round. **The probe has not run yet.** **Answered by the owner, 17 December 2026** ("1. proceed and carry on 2. go with your suggestion"): O-31, go on with the size, measure after the first transcendental function, stop and ask above 17,500 cells for the whole design (**dropped by the owner on 20 December 2026**: timing decides, see the budget at the top; the counts "left of 17,500" further on in this row are of their day); O-32, an interrupt may abandon FMOD and FREM, which then start again. **Part 4 done** (17 December 2026, simulation and builds only, **not run on hardware**): logic that was there twice removed (704 cells); FMOVECR and the redundant codes, and the decode test over all command words; the transcendental functions, as programs made of the FPU's own instructions (at most 1 unit in the last place of the result, the 68882 is allowed 2,048 units of extended); packed decimal in and out; an interrupt abandons a long FMOD or FREM; WinUAE's FPU data as a black box, 4,164,912 rounds, no error of the core found. **Every instruction of the 68882 runs now; what it does on the points the manuals leave open is provisional until the probe has run.** With it the design is 15,620 cells, 45 block RAMs, 8 multipliers: **12x closes on 16 of 16 seeds (worst 10.87 ns, margin 0.88); 14x misses on 1 of 16, by 0.18 ns**, so O-28's two builds stand. Without it the source after the preprocessor is the same as after part 3. **Next:** the probe's results, then a test on the board at 12x (`docs/LOG.md`, end of the entry of part 4). **18 December 2026:** the probe asks everything that is open in one run now (1,357 cases in its table, 939 before, and 62 more on state frames, line F, trace and the predicates; 304 of them a sample of the 19 transcendental functions; times of nine instructions), as one floppy, `fpuprobe3.adf`; the log of that day lists each provisional point with the cases that ask it, and how the answers will be taken in. Three things are not asked because they are not safe on a running Amiga: the RESET instruction, bus errors, a foreign busy frame. **It waits for the owner to run it.** **18 December 2026, the speed round** (branch `a10-fpu-speed`, four steps, **not merged**; `docs/FPU_ARCH.md` 10.5 and the log of that day): the transcendental functions' polynomials run in fixed point on the multiplier's rows, e^x has a table of 128, sine and cosine a short reduction, the logarithms no division. Means in clocks, before to now: **FSIN 549 to 268 (2.05 times), FETOX 543 to 240 (2.26 times)**, FCOS 541 to 271, FTAN 956 to 461, FSINCOS 876 to 384, FTWOTOX 474 to 228, FTENTOX 558 to 261, FETOXM1 570 to 324, FSINH 704 to 473, FCOSH 656 to 359, FTANH 687 to 453, FLOGN 454 to 341, FLOG10 457 to 344, FLOG2 431 to 318, FLOGNP1 499 to 386, FATAN 525 to 486 above 1, FASIN 715 to 625, FACOS 683 to 597, FATANH 596 to 483; every function is 1.4 to 4.3 times as fast as a 68882 at 50 MHz. Accuracy as before (at most one unit of the result's precision; the model's worst error 0.5 units before the last rounding), INEX2 as before. **15,416 cells (15,620), 47 block RAMs (45), 8 multipliers; 12x closes on 16 of 16 seeds, worst 11.16 ns, margin 0.59 (0.88 before)**; 14x misses on 3 of 16 by up to 0.13 ns. Packed decimal was not shortened (not cheap). WinUAE's FILLG set was run: 153,324 rounds, the 1,150 that differ are of two kinds already judged. **Open for the owner** (the log's entry): the two block RAMs, the smaller margin on the worst seed, packed decimal. Nothing that the probe is to settle was changed. **18 December 2026, timing against the real chip** (branch `a10-timing`, simulation only, no RTL; `docs/FPU_ARCH.md` 10.6): the probe's ten timing loops, byte for byte, on the whole design from fast RAM, beside the times of the owner's 68030 and 68882 at 50 MHz. A turn of the loop, the chip's clocks of 50 MHz against ours (the same at 12x and 14x), and the chip's time over ours at 12x: FMOVE 26.9 against 27 (1.69), FADD 42.8 against 33 (2.21), FMUL 61.6 against 36 (2.91), FDIV 93.9 against 98 (1.63), FSQRT 94.7 against 97 (1.66), FSIN 376 against 282 (2.27), FETOX 374 against 261 (2.44), a double from memory 46.0 against 40 (1.96); **slower than the chip: the packed store, 1,377 against 2,576 (0.91), and the loop alone, 7.9 against 17 (0.79: a DBRA that branches takes 17 clocks)**. Of FADD's 33 clocks 17 are the DBRA, 5 the hand-over to the FPU and 11 the FPU. What would gain most is listed there with estimates; nothing of it is built **18 December 2026, later: it ran** on the owner's A1200 (68030, real MC68882), twice, to the end: ok 724, diff 171, near 386 (worst 472 units of 2,048), info 138, traps 64 in both runs; the runs differ in two cases, by the chip's own timing. The answers are in `spec/fpu-chip.md` and `FPU_SPEC.md` section 4: every provisional point is settled or named as open; the owner's FATANH decision is confirmed; 14 decisions change (the largest: control register moves and FMOVEM report a pending exception too). The chip is within its documented error on all 512 transcendental results (at most 472 units; this FPU at most 1). Vectors from the chip in `tests/fpu/chip/`, run by `tb/fpu/chip.sh`: **the RTL as it is fails 158 of 1,233 on the unit and 21 of 73 values on the core; no RTL was changed** (the owner's instruction: after `a10-fpu-speed`). The log has the 11 changes in order and three questions (O-33 to O-35). **Answered by the owner, 18 December 2026:** O-33, "the blizzard is clocked synchronously 50mhz for 68030 cpu and 68882 fpu": the 68882 runs at 50 MHz from the 68030's clock (its mask and marking: not given), so the chip's times are FMOVE 19, FADD 35, FMUL 54, FDIV 86, FSQRT 87, FSIN 368, FETOX 366 of its clocks, the 68030's share included (`spec/fpu-chip.md` section 5); O-34, "use your recommendations": the five places where this FPU does not follow the chip stay as built, as deliberate differences (frame `$0` always; no busy frames; exact reduction of large trigonometric arguments; the right packed digits for the smallest denormal; the pending exception before line F); O-35, "use your recommendations": FMOVECR follows the chip, its three imperfect constants and its patterns at the unnamed offsets included. The 11 changes stand as listed. **Next:** those changes, model first, until `tb/fpu/chip.sh` passes; then the board at 12x. **19 December 2026, the owner on what comes next:** "For now compatibility matters, so keep all speed ups that don't upset memory or cause different behaviour, we can experiment with those later". Of the gains in `FPU_ARCH.md` 10.6: the core going on while the FPU works is **later, an experiment** (it changes when things become visible to software); the others are wanted now where they leave every result, flag, exception, frame and bus access the same: the core's last word started before the FPU is free, a faster divider, the packed store if it fits. The DBRA that branches is 5 clocks since the merge of `pipe-study` (17 before), so a turn of each timing loop is 12 clocks shorter: FADD 21, FMUL 24, FDIV 86, FSIN 270 clocks; 16,202 cells with the FPU at 12x, 1,298 left of 17,500. **19 December 2026, branch `a10-chipfix`, merged:** the 11 changes are built, model first, and `tb/fpu/chip.sh` passes: 0 of 1,233 unit vectors and 0 of 73 values on the core differ (158 and 21 before); the five differences of O-34 stay. A twelfth change came out of the long checks: the model keeps an infinity's integer bit through a function, as the RTL does (the chip was not asked). A thirteenth puts right two old faults in the idle frame's exceptional operand (a wrapped number with the exponent `$7FFF`, behind a store and through FRESTORE). Of the three gains: **the core's last word a clock before the FPU is free is built** (one clock, not two, on every instruction that waits: FMOVE 9, FADD 15, FMUL 18, FDIV 80; as merged 16,309 cells, 1,191 left of 17,500; 8 seeds 10.10 to 11.15 ns); **the divider at two bits a clock is built and checked but not merged** (branch `a10-div2`: FDIV 80 to 47 and FSQRT 79 to 46 clocks, but one FATANH value of the long core bench differs in its last bit, it takes 1,031 cells, which would leave about 160 of 17,500 (no longer a reason since 20 December 2026: 7,024 would be left of the chip's 24,288; the other two reasons stand), and one seed of 8 is at 11.79 ns: not ready, and the cells are the owner's decision); **the packed store is not built** (it does not fit the free micro-code words usefully: 69 macro words and 130 micro-code words are free). `FPU_ARCH.md` 10.7. **Next:** the owner's decision on the divider; then the board at 12x. **19 December 2026, for the board:** the bitstreams with the FPU at 12x are built, `a10_1_fpu_fall` and `a10_1_fpu_rise` (16,342 and 16,335 cells as placed; best of eight seeds 9.87 and 10.03 ns of 11.75; one of the sixteen placements at 11.74), with the same design without the FPU as the fallback, and `fpucheck`, a floppy for the Amiga that shows AttnFlags, FNOP, the FSAVE frame, 111 instructions against the real 68882's answers (`tests/fpu/chip/`) and the probe's ten times (`tools/fpu/check/`; 111 of 111 right on the core in simulation and on the pretend Amiga; run in WinUAE under Kickstart 1.3, 2.04 and 3.1). They are step 4 of "A7, step by step" and are loaded only after step 3 has passed. **Not run on hardware** |
| A11 | Later stage: **the fast RAM served to another bus master** (DMA devices on the expansion connector), if the owner needs it (risk R-6). | | later |
| A12 | **A disk: the SD card as an ATA disk for LIV2's lide.device** (was "SD card boot"; decided by the owner on 21 December 2026, O-58 to O-66: "lets go with simple way (b), I know LIV2 and you are free to disassemble lide.rom if needed - it should live in sdram, fetch it for me, include it in the bitstream. use ripple autoconfig id's to behing with. Building as you recommend"). A third autoconfig board in the FPGA with RIPPLE's numbers (manufacturer 5194, product 7, serial number 1, 64 KB, boot vector `$0008`); one ATA disk emulated in the FPGA; the module's SD card behind it, in SPI mode first; the SD interface written new (**this answers O-3**: nothing of the reference's GPL SD files or of its driver ROM is used); `lide.rom` Release-40.12 unchanged, in the SDRAM at `$0900000`, loaded at power-up from the configuration flash at `$100000`, behind the bitstream. **Specification: `docs/IDE_SPEC.md`. Reference model: `tb/ide/`. Build step for the flash image: `tools/ide/mkflash.py`.** **Steps:** (1) the unknowns settled by disassembly: **done** (`docs/STUDY_IDE.md` section 8). (2) Two bench tests on the module alone, steps **0c** (the flash read after configuration, and how the ROM gets into it) and **0d** (an SD card in SPI mode) of "A7, step by step": **built on 21 December 2026** (O-70) as throw-away bitstreams, `a7_0c_flash` and `a7_0d_sd`, simulated, **not run on a module yet**; they may run before step 3 of A7. A third, **0e** (the card write test, `a7_0e_sdwrite`; the owner's "do write test", O-73), was built the same day and comes after 0d. (3) Specification and reference model: **done**; the SD card's model for the bench comes with step 4. (4) **Lasting RTL: built on 21 December 2026**, before step 3 of A7, by the owner's words of that day ("just build the ide support please.", which set aside O-65): `rtl/adapter/b64_ide.v`, `b64_sdspi.v`, `b64_flash.v`, only in a build with `B64_IDE`; bitstreams by `syn/a19/build.sh`. **Revision 3, the same day** (the debug channel says `b=30` or `b=31`): after the SD side was checked against the SD specification, the card's start-up limit is 1.5 s and not 1 s, and the geometry's counting in `b64_ide.v` was restructured for timing; the four bitstreams were built again and the folder `a19_ide` replaced. **One of the eight placements of `a19_1_fpu_rise` misses the clock** (12.01 ns, a path in the core; the file handed over is another placement, 10.07 ns): the log's O-81. Open besides: the card's status is not read after a write (O-79). (5) The board: boot from the card under Kickstart 1.3, 2.04, 3.1 and 3.2; no card; a disk benchmark; HyperCache (row A7). (6) Later: SD mode with four data lines (about 10 MB/s, about 500 cells more; O-66), a larger buffer, an autoconfig number of our own. | **For step 4.** Tests: the model's host (`tb/ide/test_model.c`) driving the RTL with the model beside it, every read compared; an SD card model in SPI mode written from the SD Association's simplified specification, with rule checks (clock rate at start-up, the 74 clocks, chip select, no command while busy) and a disk image behind it; the adapter's test ROM: the board in the chain with and without the ROM in the flash model, the address rule of specification 2, a long word read of the data register, RESET in the middle of a write; a random test of reads and writes against a plain copy with slow cards and card errors injected; **`lide.rom`'s own loader and drive routines run on the core and the board in the adapter's bench** (the file by path; skipped without it), as `tb/ide/lide_run.c` runs them on the model. Mutants, each to be found: the model's twelve carried over to the RTL (data bytes swapped; a long word read gives one word twice; DRQ left after the last word; an odd byte read answered by a register; count 0 not 256; drive 1 answering as drive 0; the block size ignored; IDENTIFY's words 60 and 61 swapped; the upper LBA bytes lost; the range check off by one; a block sent to the card before it is complete; DRQ shown with BSY), and for the card's side: the address not shifted for a byte-addressed card; the two checksum bytes not skipped; the busy state after a write not waited for; the stop byte or CMD12 left out; RESET in a write leaving the card in its write; the ROM offered without `LIV2` and `LIDE`; the ROM's byte in one half of the word only. Size and timing: cells and block RAMs for both builds, **8 seeds at 11.75 ns with about 0.5 ns**, reported against the 24,288. **The owner has booted from the card** on the four Kickstarts and run a disk benchmark; results in the log. | **built and simulated, not on a board** (21 December 2026, branch `a19-ide`, merged; the log). The RTL beside the reference model: no difference in 2.1 to 2.8 million accesses on each of three kinds of card; 17 of 17 fault bits found. The whole design: 27 of 27 runs; without the ROM in the flash every clock of the test ROM and the profiler's loads as before; **lide.rom's loader and drive routines run on the core**: board 3 found by autoconfig, the driver loaded, the drive identified, 1 to 300 sectors read and written (1.21 and 0.99 MB/s in simulation), RESET inside a read, no card, no ROM. **No partition mounted** (no exec in the bench). Four bitstreams with flash images in `~/Devel/cleanroom-68020-bitstreams/a19_ide/`: 13,687 cells without the FPU, **19,157 with it (5,131 of 24,288 left, 8 of 56 block RAMs, 20 of 28 multipliers)**, all 32 placements at 11.75 ns with 0.63 ns or more; the board costs about 2,700 cells, not the 1,100 estimated. Debug channel revision 2 (`b=20`, `b=21`). **The SD card's side is not checked against the SD Association's text** (its download needs a licence accepted: O-75). **Waits for:** steps 1 to 3 of A7 on the board; the bench tests 0c and 0d on a module (built, not run: 0c says how the image reaches the flash and at which sample point the flash is read rightly; 0d is the card's first real answer); the owner's answers to O-71 to O-78; then step 5. **Before that, the preparation:** specified (branch `ide-prep`, merged). On the model: `make -C tb ide` passes (32,908 and 25,414 checks of the model by its own host, on two seeds; lide.rom's own loader and drive routines in Musashi, 70 checks: drive found, IDENTIFY, SET MULTIPLE MODE, reads and writes of 1 to 300 sectors, no card, no drive 1, a 256 GB card); 12 of 12 mutants found. In the owner's WinUAE port, on its own RIPPLE and disk (not this model): the driver mounts a partition, Kickstart 3.1 boots from it and writes a file. **Estimated, not synthesised:** about 1,100 cells (790 to 1,370) and 1 block RAM; with the FPU about 17,500 of 24,288 cells, about 6,800 left, 48 of 56 block RAMs. **Not shown:** a mount on this model; anything of the SD card; anything on the board. **Waits for:** step 3 of A7 on the board; the bench tests 0c and 0d; the owner's answers to O-67 to O-70 (the log) |
| A13 | Later stage: **the owner's utilities** (`maprom`, `speed`) against this adapter's control board (O-8). | | later |
| A14 | **Pipelining study** (asked for on 18 December 2026 while the owner is away; on the branch `pipe-study`, merged on 19 December 2026). Where the clocks go on bench c and four more loads, and what a deeper pipeline, branch handling and FPU concurrency would gain, in cells, clocks per instruction and clock. A study with measurements: the owner decides what is built. | `docs/PIPELINE_STUDY.md`. Measured, clocks per instruction from fast RAM: bench c 4.737, cc 5.498, copy 11.030, os 7.284, fp 12.943. On bench c: micro-words 2.71, flow ROM 0.32, read data 0.57, refill after taken branches 0.92. Counted estimates (nothing built): a predictor at the fetch (32 entries, return stack, about +450 cells) 10% to 16%; overlap of operand and ALU clock 7% to 25% (about +500 to +900 cells); both together bench c about 3.25. 14x with the FPU: no single path; a trial fix made 3 of 8 seeds miss instead of 1 of 8. FPU concurrency: 4% of the fp load at most. Found on the way: a taken DBcc takes 17 clocks, a register shift 7, CMPM 18.5. The core is unchanged. | **study done; P-1 to P-5 answered by the owner on 18 December 2026** ("use your recommendations for P-1 to P-5"): P-1, the predictor's table in distributed RAM, 32 entries, the size a parameter, measured on the board later; P-2, the predictor before the overlap; P-3, the micro-code matters first (taken DBcc, register shifts in one word, a look at CMPM); P-4, no timing round for 14x with the FPU now, 12x with the FPU until the pipeline work has changed the structure, then one round for both; P-5, the overlap without forwarding first, place and route decides later about the mux. **Built on the branch `pipe-study` (session A14b, 18 and 19 December 2026; the log, and `docs/PIPELINE_STUDY.md` section 9): the micro-code matters and the branch predictor.** Clocks per instruction from fast RAM, study -> micro-code matters -> predictor: bench c 4.737 -> 4.693 -> **4.425**, cc 5.498 -> 5.395 -> 5.157, copy 11.030 -> 7.353 -> 6.814, os 7.284 -> 6.376 -> 5.640, fp 12.943 -> 12.943 -> 12.559. Cells with the FPU at 12x 16,052 (1,448 left of 17,500, the stop-and-ask point of that day, dropped on 20 December 2026); 8 seeds 9.84 to 10.20 ns, all under 11.75 ns. Regression, adapter 235 of 235, A7 15 of 15, the eight WinUAE sets: no failure. The predictor gains about half of the study's estimate, because a guess must be given up when a store comes before its jump. **Answered by the owner on 19 December 2026** ("For now compatibility matters, so keep all speed ups that don't upset memory or cause different behaviour, we can experiment with those later"; and "Merge it - you are free to do that going forward"): `PRED_WCMP` stays 0, the exact rule; ROM space is never guessed, under MapROM too, for now; the table stays at 32 entries; the check on clock counts is "bench c inside every run must fall; whole runs are reported". **Merged into `main` on 19 December 2026** (adapter 235 of 235, A7 15 of 15, records 33,936 with 0 failed, with the FPU too; 16,202 cells with the FPU at 12x, 10.20 ns on seed 1). **Not started:** the overlap (P-5; the log says what it needs), the 14x timing round (P-4) |
| A15 | **A 68030: preliminary feasibility study** (the owner, 20 December 2026: "Could you do a preliminary study session on the 68030 being a possibility?"; on the branch `a030-study`). What a 68030 is to software beyond this 68020 (the MMU, the data cache and CACR, what is removed), how it would fit this design, what it costs, how it could be verified, options. **Study only: documents, no RTL.** The MC68030 User's Manual (second edition, 1989) is an allowed source for it since that day (`CLAUDE.md`) | `docs/STUDY_68030.md`. Counted, not synthesised: about +1,500 cells (1,100 to 2,100) and +2 block RAMs, about 17,850 of 24,288 with the FPU. Clocks, from the profiler's counts: none with translation off if the fast paths close; with it on 1 % to 3 %, or 3 % to 13 % with a clock of its own (bench c 4.425 to 4.86). Timing is the main risk and is not shown. No oracle for the MMU: Musashi's 68030 has no PTEST, no PFLUSH and no write protection (tried), cputest has no MMU tests; the owner's real 68030 with a probe is the reference | **study done** (20 December 2026). Recommendation: feasible, not now (the board and the owed timing round first); never a 68030 in name only; if wanted, a build option in seven steps, the first three without lasting RTL (the probe, a restart sweep of today's core with injected bus errors, a throw-away timing trial). **Open for the owner: O-36 to O-42** (the log). Nothing is built, and nothing is in scope to build until the owner decides. **Rechecked the same day against the manual's third edition** (MC68030UM/AD Rev 2, supplied by the owner, the primary source since then; `CLAUDE.md`): section 9 read in full, the descriptor figures and the search's flowcharts compared with the page images. Nothing the study stated was found wrong; the descriptor layouts and the table search are now written out (the study's 2.4.1) with nine open points for the probe; a search through long descriptors takes two reads a level (20 to about 100 clocks for a page not in the translation cache, 20 to 60 before); two small parts are now named (about 100 cells, inside the range). **No estimate moved in substance and no recommendation changed**; O-36 to O-42 stand as asked. **The owner's answers of 20 December 2026:** O-36 "mmu as default": the goal is a 68030 with a working MMU, as the **default build** (never the name only, not nothing); **when is not answered**, so the sequencing stands (no lasting RTL before A7's step 3 has passed on the board and the owed timing round is done; the steps without lasting RTL may run earlier). O-37 "full 68030 with mmu": the owner's A1200 accelerator has a full MC68030, so the chip is the reference for the MMU; whether a probe may switch its MMU on briefly is still open. O-38 "whdload and mmulibs, hypercache from aminet to test": **the target set is the study's new 2.7**, from the programs' documentation (no source read, nothing run). WHDLoad on a 68030 switches the MMU off by default (a PMOVE that must work) and with its option `MMU` builds 4 KB pages mapped onto themselves, everything else invalid; `mmu.library` builds a three-level tree of its own, needs every table shape, U and M, indirection, and AmigaOS 2.04 or later. **What changed:** both programs let an instruction go on after a fault by completing the access in the handler and leaving the page invalid, for data and for instruction words (snooping, the protect functions, MuForce). This core runs the instruction again from its start, so an instruction with two such accesses, or a completed instruction fetch, never ends (the study's 4.6.1; reasoned from `ARCH.md` section 15, not run). Part of the old step 7 is therefore a **new step 5a, the continuation**, in front of the first board test of the whole target set; it is in the core, can be built with injected bus errors on the 68020, and is **not counted** in the 1,500 cells (a guess: of the order of today's bus fault machinery, 194 LUT4). The MMU block's cells, block RAMs and clocks did not move. Step 2 (the restart sweep) now runs with a second handler and sizes 5a; step 3 (the timing trial) is now a gate for the default build. **Open for the owner: O-36 (when), O-37 (the probe), O-39 to O-42 as asked, and new: O-43 (which HyperCache: Aminet has only a review of a commercial disk cache of that name), O-44 (is `memory.library`, virtual memory, part of the target), O-45 (may the programs' sources be read)**. **The owner's second answer of 20 December 2026: "Go with your recommendations- it's fine to probe my 68030 in terms of mmu".** O-39 to O-42 are answered as recommended: the translation cache is 512 entries in block RAM (O-39); the caches stay physical and always coherent, CACR's data cache bits and the cache inhibit bits are stored and reported and change nothing (O-40); the simple form first, 3 % to 13 % with translation on, measured, then the faster form (O-41); 68020 or 68030 chosen at build time first (O-42). O-37's second part: a probe may switch the owner's 68030's MMU on for short moments (interrupts off, everything the machine uses left untranslated). Still open: O-36 (when), O-43, O-44, O-45. **Step 2 of the study's 8.2, the restart sweep, done on 20 December 2026** (`tb/restart`, `make -C tb restart`; test bench only, no RTL): 248 forms, 8,478 injection points, 64,026 frames all as `ARCH.md` section 15 says; a handler that repairs and returns ends right at 1,590 of 1,662 points (48 points in 17 instructions are holes, four of them new and now in section 15: the supervisor stack pointer after a fault in a frame's pushes, RTD, RTE, LINK.L); a handler that completes the access and leaves the fault in place never ends for 70 of the 248 forms (rows c and d of the study's 4.6.1) and, for a completed instruction fetch, never ends at 291 and **halts the core at 379** of 670 points (row e); the study's 4.6.2. **Step 1 of 8.2, the probe for the owner's real 68030, written and handed over on 20 December 2026** (`tools/mmu/probe/`; the floppy image and a `README.txt` in `~/Devel/cleanroom-68020-bitstreams/a15_probe/`): about 580 cases (registers 33, what a 68030 lacks 84, the table search 355, the translation cache 29, transparent translation 19, bus error frames and their restart 52) and 9 timings; translation is only ever on with TT0 making everything below `$80000000` transparent; in the owner's WinUAE port it reaches END in 16 runs of 16 on Kickstart 2.04, 2.05 and 3.1. **Waiting for the owner's run on the A1200** (`run1/mmuprobe.txt`, `run2/mmuprobe.txt`). **The owner's third answer of 20 December 2026: "go with your recommendations on O-43 to O-45".** O-43: HyperCache is taken as the commercial disk cache the review describes; it uses neither the MMU nor the processor's caches, so it sets no requirement for the 68030 target; it becomes a general test of the adapter with a disk device (row A7's tests, when the board has a disk) and is not part of the 68030's target set. O-44: `memory.library` is not in the first target; `mmu.library`, its processor libraries and its tools come first, and step 7 (the rerun holes) is not needed for the first target. O-45: no session reads the programs' shipped sources for now; the black-box runs on the real chip answer the same questions; asked again if a program fails on the board and its documents do not explain why. **No estimate and no recommendation moved** (the recommendations became decisions; the study's 2.7, 8.2 and section 9). Still open: O-36 (when) and O-46 (the 68882 probe's inline library calls). **The probe ran on the owner's A1200 on 20 December 2026** (Kickstart 3.x, exec 39; started from the floppy alone): both runs to END, no crash, about 3.5 minutes a run; **543 cases as the manual says, 17 different, 11 for information, none not run, no list lost** (`docs/spec/mmu-chip.md`; the files unchanged in `tests/mmu/chip/`). The nine open points of the study's 2.4.1 are all answered. The 17 differences are four things: CRP and SRP keep all 64 bits (R21); a long descriptor whose limit refuses the address does not get its used bit (S050, S052); a root pointer of type "page" reports M set (S055, S058); and PBcc, PDBcc, PScc and PTRAPcc take the line-F trap in user state, not the privilege violation (X01 to X07), which was **a mistake of the study and of the probe's model** (the manual's rule read too widely) and is corrected in the study's 2.4 and 4.1. Every row of the study's 4.6.1 is confirmed on the chip: one bus error for each faulted access of an instruction, each completed in turn, a faulted fetch completed through the frame, both exceptions under trace. A miss in the translation cache costs the chip about 45 clocks of 50 MHz with three levels (0.90 µs). Run 2's file came back with two holes (seven disk sectors of zeros, the first sectors of tracks 133 and 135; 25 lines): the probe's text and the file system's lists are right, the loss is below the file system, most likely the floppy emulation; run 1 has the lines, and run 2's summary shows their verdicts were the same. **No estimate of cells, block RAMs, timing or clocks per instruction moved and no recommendation changed.** What is left of step 1: the reference model, the black-box runs of the target programs on that machine (the owner's), and a second probe if wanted (eleven smaller questions, `docs/spec/mmu-chip.md` section 10; not built). New for the owner: O-47 (the accelerator, the processor's marking, the floppy), O-48 (a second probe: when), O-49 (follow the chip in the four places where it differs from the manual). Still open besides: O-36 (when) and O-46. **The owner's answer to O-47, 20 December 2026: "It's a Blizzard 1230 MkIV, CPU says MC68030RC50C".** The reference machine is an A1200 with a Blizzard 1230 MkIV, its processor marked MC68030RC50C. Both probes (the 68882 probe of 16 to 18 December, the MMU probe of 20 December) ran from WebFloppy, the owner's wifi floppy emulator in DF0, not a real drive, so the holes in run 2's file point at the floppy emulator, still unproven. Not given: the mask and date code, and the card's memory size (the probe's memory list has one fast region of 32 MB; the documents go by that). No estimate and no recommendation moved. Still open then: O-36 (when), O-46, O-48 and O-49. **The owner's answer to O-46, O-48 and O-49, 20 December 2026: "I will go with your suggestions".** O-49: where the real chip differs from the manual (CRP and SRP keep all 64 bits; a long descriptor refused by its limit is not marked used; a root pointer of type "page" reports M set; PBcc, PDBcc, PScc and PTRAPcc take vector 11 in user state, as recorded), the core follows the chip, as for the FPU. O-48: the second MMU probe is not built now; it is built together with the MMU specification (step 4); before that the target programs (MuScan, MuForce, WHDLoad) are run on the owner's A1200 (Blizzard 1230 MkIV) as the real-program test, the owner's run, on his time. O-46: the 68882 probe gets the MMU probe's library-call fix the next time it is touched or built, not now. No estimate and no recommendation moved. **Still open: O-36 (when)**; the study's sequencing stands |
| A16 | **The timing round owed before any 68030 work** (the owner, 20 December 2026: "Do that please"; on the branch `timing-round`, merged). (1) The build without the FPU by the rule at 12x: its miss on 3 of 16 placements, the path from `rv` to `ird`. (2) The build with the FPU kept by the rule (one seed had 0.01 ns). (3) P-4's "one round for both": 14x measured for both, fixed only if it falls out. (4) A build number in the debug channel. No change of behaviour: timing structure only | 12x on all 8 seeds with about 0.5 ns of margin for both builds; 14x reported; every regression as before | **done in simulation and placement** (21 December 2026; `docs/ADAPTER_ARCH.md` section 9.19, the log). **12x: all 32 placements of the four bitstreams meet, the worst 10.93 ns (0.82 ns of margin); seeds 1 to 16: without the FPU worst 10.33 ns, with it 11.15 ns.** Two changes: the stream's copy of the stall logic (`sgo_s`) in the build without the FPU too (9 flip-flops), and the placer's timing weight 30 in the flow (`PNR_OPT`, `syn/synth.sh`). The second is the one that closes the timing: `main`'s RTL placed with it is as good. Two other cuts in the RTL and two other settings of the placer were tried and taken out; the weights 20, 50 and 100 were measured as well (50 is a little better than 30, 100 is not; the flow stays at 30). **No clock spent:** the five profiler loads as on `main`, to the clock. **14x: without the FPU 16 of 16 seeds, worst 9.96 ns (0.11 ns); with the FPU not reached, 7 of 16, worst 10.70 ns (0.63 ns over); no cut was tried for it, and no placer weight reaches it (6 of 8 seeds at best, with 50).** The debug channel's lines are version 2: `id` ends in 4 (12x) or 5 (14x) and an item `b` follows it, the design's revision and 1 with the FPU (`b=10`, `b=11`); the files built before print version 1 as before. Cells: 10,698 without the FPU (13,590 left of 24,288), 16,386 with it (7,902 left); 32 and 47 block RAMs, 4 and 8 multipliers. Regressions: adapter 238 of 238 (235 and three must-fail runs for `id` and `b`), a7 15 of 15, the FPU against the chip 0 differ, the WinUAE sets, the records, three mutants. **Bitstreams `a16_1_*` in `~/Devel/cleanroom-68020-bitstreams/a16_timing/`: not for the board until steps 3 and 4 of A7 have passed.** Not run on hardware |
| A17 | **Study: a deeper FPU pipeline at a faster clock, overlap, two pipelines** (the owner, 21 December 2026: "Perfom an analysis to determine If the 882 was extended to a deeper pipeline with a matching increased clockspeed, would it be possible to increase throughput ? Potentially even introducing 2 pipelines in a superscallar setup - run some numbers to determine the max performance"; on the branch `fpu-pipe-study`, merged). **Study only: no RTL.** `docs/STUDY_FPU_PIPE.md` | Where the FPU's time goes per class; what limits the FPU's clock (placement of the FPU alone, of the whole design, of its parts alone); a trace-driven model of the options on the fp load and the probe's loops; the bound; a recommendation in order; the questions O-50 to O-55 (answered on 21 December 2026, the study's section 9); what is known of the owner's floating-point benchmark, AIBB 6.5 (section 10) | **done, as a study** (21 December 2026). fp load today 11.989 clocks an instruction: the core waits for the FPU in 33.0 % of the clocks, 56.7 % are the core's own clocks in line-F instructions, 10.4 % integer. **A faster FPU clock with deeper steps: 0.95 to 1.03 times, not recommended** (the FPU is one shared unit, not a pipeline; its clock is limited on a broad front, and the microcode's jump loop, 7.9 to 8.6 ns alone, and the divider's recurrence, 8.2 ns, cannot be split by registers). **Overlap with the waiting word gone: 1.19 times** (modelled; 200 to 400 cells estimated), invisible to software under five rules (section 4.1), the first step recommended. Shorter add and multiply sequences: 1.35 with it. **A second unit or a pipeline for the short operations: 1.37, for 3,000 to 3,500 cells and 4 multipliers, not recommended** (71.2 % of neighbouring FP instructions depend on each other; the core hands over one instruction in 4 clocks at best). Buildable best about **1.49 times** (8.04 clocks an instruction); **the bound 2.54 times** (4.72, the core's own rate). Nothing built; the trace, the model and the trial circuits were thrown away. **O-50 to O-55 answered by the owner on 21 December 2026** ("I will go with recommendations on 0-50 to 0-54, lets do aibb 6.5 for benchmarking the fpu"): the overlap is built, in row A18, after step 3 of A7 has passed on the board (O-50); with an exception enabled in FPCR the core waits as today (O-51); shorter short operations as a throw-away trial after the overlap (O-52); no FPU clock of its own, no second unit, no pipeline, no second FPU (O-53); `a10-div2` unmerged until its two faults are mended, the packed store left (O-54); the floating-point benchmark is **AIBB 6.5** on the board (O-55; step 4 below). **O-56 answered on 21 December 2026** ("you can download aibb 6.5, but I think it might be in the webfloppy library"; it was not there, so it came from Aminet): the manual was read and section 10 corrected, AIBB was run in an emulator as a 68020 and as a 68030, each with a 68882 (it starts, names the parts correctly, all 20 tests run), and a disk for the owner is in `~/Devel/cleanroom-68020-bitstreams/aibb65/` (`tools/aibb`). **O-57 waits for the owner** (may reqtools.library be fetched and put on that disk, so it can save results without the owner's Workbench) |
| A18 | **The FPU's overlap** (decided by the owner on 21 December 2026, O-50; the study's step 1, option C2). The core goes on while the FPU works and the word in which it waits goes, under the five rules of `docs/STUDY_FPU_PIPE.md` 4.1 (with an exception enabled in FPCR it waits as today, O-51). Behind a build parameter, so that both can be run against each other. First a trial build on 8 seeds; after it the FPU's whole regression, the WinUAE FPU sets, the probe's loops, and new tests for rules 2 to 5. Then a throw-away trial of shorter add, subtract, multiply and compare (O-52), whose numbers go to the owner | The overlap in the RTL behind a parameter; its cells and timing on 8 seeds at 12x; the fp load and the probe's loops with and without it; bitstreams for AIBB 6.5 before and after | **not started. Waits for step 3 of A7 on the board** (no lasting RTL before it). Modelled: fp load 1.19 times, 200 to 400 cells estimated, timing risk medium |
| A19 | **Study: an IDE controller for lide.device** (the owner, 21 December 2026: "I'm curious if we can add ide controller to this somehow ?", "preferably using lide.device by LIV2"; on the branch `ide-study`, merged). **Study only: no RTL.** `docs/STUDY_IDE.md` | What lide.device expects of the hardware (from its README, release notes, RIPPLE-IDE's schematic, the first bytes of `lide.rom`, and a black-box run on the RIPPLE board of the owner's WinUAE port); a real IDE port against an ATA disk emulated on the SD card; where the 32 KB ROM goes; the licences; a plan | **done, as a study** (21 December 2026). **Feasible.** The board: Zorro II, command block at `$1000`, control block at `$2000`, a register every 512 bytes, bytes on D15 to D8, no interrupt; the emulator's RIPPLE is manufacturer 5194, product 7, 128 KB, boot vector `$0008`; `lide.rom` 40.12 is a 1,000-byte loader stored as nibbles and 25,236 bytes of driver. **(a) A real IDE or CompactFlash port** needs 24 to 26 pins: the FPGA has 33 plain ones free on the SODIMM connector, but Rev C routes none of them, so it means a new carrier; 300 to 550 cells estimated; 3.3 to 15.5 MB/s by PIO mode. **(b) An ATA disk emulated in the FPGA on the module's SD card** needs no hardware: about 1,200 cells (900 to 1,550, estimated, not synthesised) and 1 block RAM in SPI mode, about 2.5 MB/s calculated; about 1,700 cells and about 10 MB/s with four data lines. With the FPU that is about 17,600 cells, about 6,700 left of 24,288, 48 of 56 block RAMs. **The ROM does not fit the block RAMs of the build with the FPU** (16 needed, 13 at best, 9 free); it fits the SDRAM, loaded at power-up from the configuration flash (0 block RAMs, 100 to 200 cells). `lide.rom` is GPL-2.0-only: shipped or fetched by the user is the owner's decision. **Recommended: (b), SPI mode first, the ROM in the SDRAM, after step 3 of A7; it is row A12 by another route and answers O-3.** Not known and needed before any RTL: how the ROM and the registers share the board's addresses, whether the driver checks the autoconfig numbers, the exact commands. **Open for the owner: O-58 to O-66** (the log). Nothing built. **Answered by the owner on 21 December 2026** (`docs/STUDY_IDE.md` section 7): way (b), SPI first, the ROM in the SDRAM and built into the flash image, RIPPLE's numbers, `lide.rom` may be disassembled, RTL after step 3 of A7. **The three unknowns are settled** by the disassembly (section 8 there): the ROM is read at odd addresses and the registers at even ones, so no switch is needed; the driver reads the numbers (product 7: two channels, no control block; serial number 1: odd addresses; 128 KB: a second bank) but does not search by them; its own commands to a disk are `$EC`, `$C6`, `$C4`, `$C5` (`$20`, `$30` without block mode; `$29`, `$39` from 128 GB). The work goes on in row A12. **Built on 21 December 2026** (the owner: "just build the ide support please."): row A12's status |

Rows A9 and A10 were put in on 16 December 2026. The later stages that had
those numbers moved: fast RAM for another bus master A9 to A11, SD card boot
A10 to A12, the utilities A12 to A13; the old A11 (clock switching and faster
clocks) is part of A9. Log entries before that date use the old numbers.

### Backlog (no session yet)

| # | What | What it needs |
|---|---|---|
| B-1 | **MapROM on the board** (deferred by the owner, 16 December 2026). Loading a Kickstart into the SDRAM, running from it, keeping it across a reset. The logic and its simulation tests are in the design since session A6; it is off until a program switches it on and does not decide the timing (its load bit is in the address decoder of one of the 16 worst paths, which has 1.74 ns to spare) | The owner's `maprom` program or one of our own (O-8, O-18: keyed word writes, the words at `$F002` to `$F006`); never together with a WiFi ROM (specification 8.1) |
| B-2 | **A diagnosis helper for the owner:** an MCP server or a similar tool that takes a description ("the Amiga does this") and the debug channel's serial output, and says what can be causing it. It would use the specification and architecture, the meaning of the debug channel's fields, and the history of tests and faults (the must-fail runs say what each fault looks like) | A stable, documented format with a version number: written down now as format version 1 in specification 15.1 (the last digit of `id` in every `S` line). Also: a table of known symptoms that grows with each hardware report; the serial logs the owner sends, kept with the file's hash; the hash to RTL commit list below; a parser of the lines with the bench's own text as its test (`tb/adapter/dbg_check.h` has the rules) |
| B-3 | **Switching the speed while running** (the owner, 16 December 2026, on O-19: "for now, switch it while running later"). Until then the speed is chosen when the bitstream is built (`MUL`). Later work should not rule the switch out | A fixed 14x build that has run on the owner's board (O-21, O-22) first. Then what specification 3.1 lists: a glitch-free clock switch made while nothing is in progress, and the constants that depend on the speed selectable. The simplest safe form there takes effect with a reset of the Amiga; whether that is enough for the owner, or the switch must work without a reset, is to be settled when this gets a session. Belongs with the `speed` utility (row A13, O-8) |

## A7, step by step

Written in session A6; step 0 and the owner's answers were added in
session A7; step 4 on 19 December 2026. Five steps (0 on the bench, 1 to 4 in the Amiga), each a set
of `.bit` files the owner copies onto the iCELink USB drive, one at a time. **A step is loaded
only when the step before it has been reported and looked at:** step 0
needs no Amiga, step 1 drives no address, data or strobe, step 2 only the
SDRAM, step 3 everything, step 4 everything again with what was built after step 3's files. Every file's name, the seed it was placed with, its worst
path and its SHA-256 are written into the log when it is built; the
files themselves stay out of the repository: they are in
`~/Devel/cleanroom-68020-bitstreams/a7/` (step 4: `.../a10_1_main/`), one directory each, with a
`README.txt` that says what to do and what to report. They are built with
`syn/a7/build.sh NAME` (step 4: `syn/a10/build.sh NAME`).

**The machine (owner, 16 December 2026):** an A500 with **512 KB of Chip RAM
and no trapdoor memory**. Kickstart **3.1** is tried first, from a physical
ROM; then the other Kickstarts, from ROM chips and from the **WiFi ROM**, a
ROM emulator in the Kickstart socket that counts every read (specification
8.1). Nothing in the design depends on the memory size: it must also work
with trapdoor memory and on an A500+.

**State (session A7, part 3, 16 December 2026):**

| Step | State |
|---|---|
| 0a | **Passed** (15 December 2026, the module alone on USB). LEDs in the order red, green, blue, white, dark, dark: a high pin lights an LED and the colours match the pin file. The serial port is there (`/dev/cu.usbmodem*`), 115,200 baud, lines as designed |
| 0b | **Passed on both edges** at 85.00 MHz, board warm: `a7_0_sdram_fall` 46 passes, `a7_0_sdram_rise` 48 passes, both "errors 0, wrong bits 00000000", 14.2 s a pass as simulated. The bench does not choose between the edges; step 2 in the Amiga does |
| 0c, 0d | **Built, not run** (21 December 2026): `a7_0c_flash` (the configuration flash) and `a7_0d_sd` (an SD card in SPI mode), for the disk of row A12; the module alone on USB. They wait for a tester with a module; they do not wait for steps 1 to 3. 0d's bitstream was built a second time on the same day (a false "FAILED" on a good card, found against the SD specification; below) |
| 0e | **Built, not run** (21 December 2026, the owner's "do write test", O-73): `a7_0e_sdwrite`, the SD card **write** test, for the disk of row A12; the module alone on USB. It writes to four sectors at about 70 % of the card and puts their old contents back. **For a card that is backed up, or a spare one.** It waits for a tester with a module and comes after 0d |
| 1, 2 | Built (step 2 again in part 3); wait for the carrier to be assembled (U1, U2 to U8, the pin strip, J2 with a jumper on pins 2 and 3) |
| 3 | Built and simulated, eleven files, all again in part 3. Loaded only after steps 1 and 2 have passed |
| 4 | Built on 19 December 2026 from today's `main` (commit 1d7cdaa), simulated: four files and a floppy image. Loaded only after step 3 has passed |

**The files to use** (built in session A7, part 3, 16 December 2026, from
the RTL of commit 6a53331; step 1 is part 1's file, whose sources have not
changed). Best of eight seeds each; limit 11.75 ns. The files they replace
are in `a7/old_part2/`.

**These files are older than the merge of `a8-sim`.** The files of steps 1 to 3
in `~/Devel/cleanroom-68020-bitstreams/a7/` were built from commit 2247d61
(its RTL is that of 6a53331), before `a8-sim` was merged into `main` on
16 December 2026. They stay the ones for the owner's hardware steps and are
not built again now, so that a fault on the board is not mixed up with the
caches' change. `syn/a7/build.sh` on today's `main` builds a different design
under the same names: to build one of these files again, check out 2247d61
first.

| File | Seed | Worst path | Margin | Mean, worst of 8 (ns) | Cells | SHA-256 |
|---|---|---|---|---|---|---|
| `a7_3_full_fall` | 6 | 9.96 ns | 1.79 ns | 10.39, 10.96 | 9903 | `d6c4f0f8ca2787a4ac38e0230c6f4c4c2423796ad754ac135f84d8cd9af25d18` |
| `a7_3_full_rise` | 2 | 10.01 ns | 1.74 ns | 10.41, 11.17 | 10288 | `d4bcb655d3d497cc429fd9b2a0b3835951ca12a854a1ee41d3f3a5746f7d9fb9` |
| `a7_3_plain` | 5 | 9.87 ns | 1.88 ns | 10.21, 10.75 | 9651 | `9814f68f623b8fc11f66629ff1132169e4ccf152ff143d49ff39003c2016da03` |
| `a7_3_ofs2_fall` | 4 | 10.05 ns | 1.70 ns | 10.31, 10.60 | 9853 | `15e0a9b476b9548fb82b4fefff9cd13ea7026e57cc11e4fb8a9247e03e65f7bd` |
| `a7_3_ofs2_rise` | 2 | 9.63 ns | 2.12 ns | 10.45, 11.10 | 10000 | `9d8b1f411c2b3636c8a96de4fd7623ebb50f51d3c3275af43435704c4b77ac5f` |
| `a7_3_ofs4_fall` | 3 | 9.87 ns | 1.88 ns | 10.11, 10.59 | 10051 | `515c9d184abc69a045e058fedef6dfc5fa0278ea4a0b56ce7d4d0aa092dd9e66` |
| `a7_3_ofs4_rise` | 5 | 10.35 ns | 1.40 ns | 10.72, 11.45 | 10313 | `dd40be7dd41d11b5c182970b32b7ce1e7b6c2f8d9302a361f050b20f3cba36b7` |
| `a7_3_lat2_fall` | 1 | 9.84 ns | 1.91 ns | 10.29, 10.83 | 10024 | `754b8753e0231f3553983326f6803d92610f1f3e474aad99a877c0e76ba01000` |
| `a7_3_lat2_rise` | 2 | 9.81 ns | 1.94 ns | 10.14, 10.73 | 10024 | `34c95b6a84fdc10f4d7133be69d662090ac3bbd0e48558306fc279626710641c` |
| `a7_3_lat4_fall` | 2 | 9.83 ns | 1.92 ns | 10.20, 10.61 | 9902 | `562ccab0c109fcef5084c136e7f367e9334ae0ed29bfed2ec7915c6ff207799b` |
| `a7_3_lat4_rise` | 1 | 9.94 ns | 1.81 ns | 10.18, 10.51 | 9915 | `88c759117f9917d26ea22f6f1a284604d62f595b878a14449e2893881408e926` |
| `a7_2_sdram_fall` | 6 | 10.30 ns | 1.45 ns | 10.56, 11.09 | 8899 | `1709bb7be73db0e3ed4831420dd81317a36c74d168587486b14855f182ec754b` |
| `a7_2_sdram_rise` | 4 | 10.08 ns | 1.67 ns | 10.46, 10.71 | 8848 | `34c279035c17eb2d20d6cb10e8dcac91f26409ea9b2e82b9a8fe76515f152cde` |
| `a7_1_pins` | | | | | | `ef27f54a290ea2f09c391c561371b6ea16bd3ef4ac95872aaa2dce2607e1517c` (part 1) |

**Handling, learned on the bench:**
- The serial port must be **closed** while a `.bit` is copied. An open
  port twice gave `FAIL.TXT` ("The transfer timed out") and left the FPGA
  unconfigured; then only the red LED is lit.
- Wait about a minute for the drive to come back before opening the port.
- On macOS the settings made with `stty -f` are lost when the port closes;
  use `screen NAME 115200`.

**USB and the Amiga.** A normal USB lead must not be plugged in while the
module sits in the Amiga: by the module's schematic (v1.3) the USB-C 5 V
pin is tied straight to the module's 5 V net, with no diode, so the two
supplies would feed each other. The owner will use a lead whose 5 V wire
is cut (data and ground only): the iCELink then runs from the Amiga's 5 V,
and its drive and serial port should appear on the computer. **Not tested
yet:** the iCELink must enumerate without 5 V from USB. If it does not,
files are copied with the module out of the Amiga, as before (they are
written to the module's flash). The owner will try the lead when the carrier
is assembled; the question stays open until then.

With that lead a `.bit` can be copied while the Amiga runs. The machine
stops, every FPGA pin is released during the configuration, and at its
end the designs of steps 1 and 3 hold RESET and HALT low for 0.4 s with the
bus released (specification 7.1; step 3's simulated at eleven moments in
session A7). Step 2's files do not use the 68000 bus and do not reset the
Amiga: its picture may stay. It is not
a cold start: Chip RAM keeps its contents.

**Closed loop.** The owner can give the coordinator the Amiga's screen
and keyboard through a network KVM (with a reset through the keyboard
header), the serial port, and later a Saleae Logic 8. Power cycling stays
with the owner.

Common to steps 1 to 3: the Amiga's 68000 is out, the Base64 with the module is
in its socket, nothing on the expansion connector, the machine is
switched on (the system clock is made from the Amiga's 7M, so nothing
works on USB power alone). A high pin lights an LED; the colours are red
B11, green A11, blue A12 (confirmed in step 0a).

### The questions asked before anything was built, and the answers

Answered by the owner on 15 December 2026: (1) an A500 with Kickstart 3.1;
512 KB Chip RAM, no trapdoor memory (answered on 16 December 2026).
(2) Answered on 16 December 2026: physical ROMs and a WiFi ROM in the
Kickstart socket, no MapROM. (3) An oscilloscope and a Saleae Logic 8
(8 channels); whether the module's serial port appears is not known,
step 0a has shown that it does; no normal USB lead in the Amiga, see above. (4) Yes, a `.bit`
survives a power cycle. (5) O-6: read from the board file, see the
specification, section 9: **`cfgin_n` is not tied low. A jumper on J2 pins
2 and 3 is needed before step 3**, or the boards never appear. O-17: the
boot ROM's choices are fine as they are. The board is the owner's own Base64
Rev C (being assembled) with the iCESugar-Pro module. The questions were:

1. The machine: A500 or A500+, which Kickstart ROM is in it, how much
   Chip RAM, what else is fitted (trapdoor memory, clock).
2. How the other Kickstarts will be tried: ROM chips to swap, or MapROM
   with an existing `maprom` utility (then open points O-8 and O-18 of
   the specification matter: does it write the registers as keyed
   words, and does it read the words at `$F002` to `$F006`?).
3. Instruments: does the module's USB programmer show a serial port on
   the owner's computer while the board sits in the Amiga? An
   oscilloscope or logic analyser (how many channels)?
4. Does a `.bit` copied to the iCELink drive survive a power cycle (is
   it written to the module's flash), or must it be copied after every
   power-on? (Step 3's cold-start test depends on it.)
5. O-6: is `cfgin_n` tied low on the board? O-17: the boot ROM's
   choices (priority 10, the memory's name).

### Step 0: the module alone on USB, no Amiga

The module may lie on the bench by itself. Neither bitstream has a pin of
the carrier connector in it; those pins keep only the FPGA's weak
pull-down (checked in the bitstream).

**0a, `a7_0_hello.bit`.** LEDs in a cycle of six seconds: pin `led_r`
high, then `led_g`, then `led_b`, then all three, then none for two
seconds. A serial line each second (115,200 baud, 8 data bits, no parity,
1 stop bit) names the pins that are high now. Report: the colours seen, in
order, with the two dark seconds (if it is bright for two seconds
instead, a low pin lights the LED); whether a serial port appeared and
what it shows. It decides how the LEDs of every later step are read.

**0b, `a7_0_sdram_fall.bit` and `a7_0_sdram_rise.bit`.** Step 2's memory
test (core, caches, SDRAM controller, all 32 MB), clocked from the module's
25 MHz oscillator through one of the FPGA's PLLs at **85.00 MHz**:
85.13 cannot be made from 25 MHz inside the PLL's limits (phase detector
10 MHz or more, oscillator 400 to 800 MHz), and 85.00 is 0.15 % slower.
LEDs and serial lines as in step 2. Report for each file: ten minutes or
more; LEDs; the serial lines. One of the two failing is a result, not a
fault: by calculation (specification 12.4) the falling edge works with a
loop delay up to 6.35 ns and the rising edge from 3.4 to 12.2 ns.

**The edge found on the bench is not the final one.** It must be
confirmed in the Amiga in step 2: there the clock comes from the Amiga's
7M through U1 and reaches the SDRAM by a different path. What 0b does
settle is that the core, the caches, the controller and the SDRAM work
on real silicon.

**0c and 0d: two bench tests for the disk of row A12** (named on 21 December 2026 and **built the same day**,
the owner's answer to O-70; throw-away bitstreams like 0a and 0b; nothing of them is in the core or the
adapter). The module alone on USB, no Amiga, no carrier; they do not wait for steps 1 to 3 and steps 1 to 3 do
not wait for them. **Not run on a module yet.** Row A12's RTL (its step 4) was to wait for both and for step 3;
**it was built on 21 December 2026 without them**, by the owner's words ("just build the ide support
please."). The two tests are still wanted before the files of `a19_ide/` are tried: 0c says how the ROM
reaches the flash and at which sample point the flash is read rightly (the board's loader takes the flash's
data three system clocks after the falling edge at the clock divided by 4, and that is to be compared with
0c's table), 0d is the card's first real answer (the card's side was written without the SD Association's
text).

Both are the same small system (`rtl/a7/a7_bench.v`): the core, unchanged, with a block RAM of 16 KB that
holds a test program in C (`fw/a7b/`), a serial transmitter, and one SPI master (`rtl/a7/a7_spi.v`) at
85.00 MHz from the module's oscillator (the PLL of step 0b). **The SPI master has a guard in its logic**: for
the flash it lets through the instructions `$9F`, `$03`, `$05`, `$35` and `$15` only; for a card the commands
0, 8, 9, 10, 12, 13, 16, 17, 18, 55, 58, 59 and, after 55, 13, 41 and 51 only. A byte it refuses is not sent.
So neither test can write, whatever its program does; the bench shows it with programs that try. The clock
rate and the sample point (how many system clocks after the SPI clock's rising edge the input is taken) are
set by the program, and both tests report which sample points work: that table is wanted for row A12's RTL.
They are built with `syn/a7/build.sh a7_0c_flash` and `syn/a7/build.sh a7_0d_sd` and simulated by
`make -C tb a7` (its second half, `make -C tb a7b`: `tb/a7/tb_bench.cpp` with a model of the flash and of a
card, `tb/a7/run_b.sh`).

| File | Seed | Worst path | Margin | Worst of 8 (ns) | Cells | SHA-256 |
|---|---|---|---|---|---|---|
| `a7_0c_flash.bit` | 3 | 10.06 ns | 1.70 ns | 11.11 | 6982 | `44114b5c68ad713522640569431d4d36556536c3f225c9b49b9e7bd0d71681ad` |
| `a7_0d_sd.bit`, first build (replaced) | 5 | 9.99 ns | 1.77 ns | 10.80 | 6993 | `41e9149dc6d08f9f70b8a3d53cdc6d3521f9b6e1dbcce88d64232b02aa182c35` |
| **`a7_0d_sd.bit`, second build** | 7 | 9.69 ns | 2.07 ns | 10.62 | 7051 | `2e1fd73ec6e41d0fd177a4005f7e0ed688c896809ea1ea3739875bcdd16bd239` |
| `a7_0e_sdwrite.bit` | 2 | 9.91 ns | 1.85 ns | 10.72 | 7417 | `243397c3c240d1a2e26f032d26fa305c0af6b540cc54bf573de1c29028705d59` |

(Limit 11.76 ns: these run at 85.00 MHz, as step 0b does. All 8 seeds of each meet it; the smallest margin
of the first two builds' 16 is 0.65 ns, of the 16 of 0d's second build and 0e 1.04 ns. 25 block RAMs and 4
multipliers each, the core's and 8 for the program.)

**0c, the configuration flash** (folder `a7/a7_0c_flash`: `a7_0c_flash.bit`; `a7_0c_flash_rom.bit`, which is
the same bitstream with `lide.rom` at `$100000` and a test pattern at `$110000` behind it, 1,179,648 bytes,
SHA-256 `775d9023f06e45c299a007fa5cc02bd79521f93949ac74c178ab9d45f6527d53`, made by
`tools/ide/mkflash.py --bit ... --rom ... --pattern A70C0001`; the same bytes again as `.bin`;
`a7_0c_slot_100000.bin`; and, because `lide.rom` is inside, `COPYING`, the notice and the unopened source
archive). After configuration the FPGA reads its own flash over the flash's pins (the clock through the
ECP5's `USRMCLK` block) and prints, every two seconds (115,200 baud): the flash's identification, three times;
its three status registers (the third says whether it takes addresses of 3 bytes); 16 bytes at `$000000`;
16 bytes at `$100000` and the last 4 of the ROM's place, with the CRC-32 of the 32,768 bytes (for
Release-40.12 `$36BA8AAB`); the pattern's header, tag and check sum; and for the clock divided by 4 and by 2
which of six sample points read 64 KB rightly. The flash is read at the start and every 30 seconds; in
between, the design does not drive the flash's pins (so that the module's programmer can). LEDs: red, no
answer; green blinking, flash read but no pattern; green steady, pattern right; blue, ROM found; red blinking,
something damaged. What the tester does, the serial lines each time:
1. Copy `a7_0c_flash.bit` onto the iCELink drive. Expected: the identification `EF 40 19` and "not there"
   twice. This shows that the flash can be read after configuration at all.
2. Copy `a7_0c_flash_rom.bit` onto the drive (then the `.bin`, if the drive refuses it or nothing arrives). If
   the lines now say "FOUND (Release-40.12)" and "RIGHT (tag A70C0001)", **one file by drag and drop is the
   way** and nothing else is needed.
3. Unplug and plug in again: still found?
4. Copy the plain `a7_0c_flash.bit` again. **Are the ROM and the pattern still found?** This says whether
   loading another bitstream erases what lies at `$100000`.
5. Only if step 2 put nothing there, and only with the maker's tool: `icesprog -w -o 0x100000
   a7_0c_slot_100000.bin` once (not tried here), then step 4.

**0d, the SD card in SPI mode** (folder `a7/a7_0d_sd`: `a7_0d_sd.bit`). With a card in the module's socket the
FPGA runs the start-up of `docs/IDE_SPEC.md` section 7 and prints, in a run that repeats every few seconds:
the answer to each command (0; 8; how many times 55 and 41 and how long; 58; 59, which switches the check
sums on for this test; 16 for a card that counts in bytes); the card's size register and its maker's register
(not the serial number); the card's kind and its size in sectors; **which of six sample points read sector 0
rightly at 21.25 MHz** (and at half and a quarter of that, if none does); the first 16 and the last two bytes
of sector 0 and its partition entries; three more sectors, the last one of the card among them; that the
sector behind the last is refused (which proves the size); 64 single sectors spread over the card, timed;
2,048 sectors in one read (command 18) with the time, KB/s, the longest wait for a sector and the number of
wrong CRC-16s (counted by the SPI master's hardware). **It reads only; nothing is written to the card.**
LEDs: green, all of it worked; red, a step failed and the last line says which; blue blinking, no card. What
the tester does and reports: one run without a card ("no card" within a second), and one run's text for each
card at hand, ideally one of 2 GB or less, one of 4 to 32 GB and one of 64 GB or more. The write test is 0e, below.
**The second build** (21 December 2026): after line 12, the refused read behind the card's end, the test now
reads the card's status once and prints it. A card keeps "out of range" in its status until the status is
read (the SD specification, 4.10.1), and the first build read it only at its end, where a good card would
likely have been called faulty ("the card reports an error at the end"). Nothing else changed.

**The owner's answers to O-71 to O-74** (21 December 2026; the log has the words): no licence is stated for
this project's own parts for now, the testing is private (O-71); the owner sends the tester one combined
package, which the coordinator assembles from the bitstream folders (O-72); **the write test is wanted** (O-73:
"do write test"): it is bench test 0e, below; 0c's result on the board is waited for before another way to
load the flash is chosen (O-74).

**0e, the SD card write test** (folder `a7/a7_0e_sdwrite`: `a7_0e_sdwrite.bit`; built on 21 December 2026;
**not run on a module or on a real card**). The same small system as 0d, with a third mode of the SPI
master's guard and its own program (`fw/a7b/a7_0e_sdwrite.c`). **It writes to the card: the README tells the
tester to back the card up first or to use a spare one.**

- **Where it writes:** "the block", four sectors (2 KB) that begin at a multiple of 8, at 45/64 (70 %) of the
  card; with a card of 16 GB sectors 21,878,640 to 21,878,643. Not sector 0 and nowhere near it. A place is
  refused if it lies in the first eighth of a partition of sector 0's table (a file system's own tables),
  within a 64th of its middle (an Amiga file system's root block) or in its last 64th, or within 65,536
  sectors (32 MB) of the card's start or end (the partition table; a GPT's second copy); then 43, 39, 37, 51
  and 53 64ths are tried, and nothing is written if none will do. Four sectors because the program's 4 KB of
  RAM hold four old sectors.
- **What the guard still enforces:** everything 0d's guard does, and for the two write commands (24 and 25)
  **the hardware builds the command and its address itself** from the block's first sector, which it takes
  only if it is 65,536 or above and a multiple of 8, and only after it has itself seen in the card's answer
  to command 58 whether the card counts in sectors or bytes. A data token goes out only after the card has
  answered the command with `$00`; a stream gets no fifth sector; commands 24 and 25 as bytes, and every
  erase, lock and register-write command, are refused.
- **What a run does:** the start-up of 0d (check sums on before command 41). The first run that sees a card
  only says so; **the next run writes**, if the same card is still there. Before the first write: the last
  sector reads and the one behind it is refused; not write-protected; 256 MB or more; a clean status. Then
  the block is read twice and kept, and the four sectors on each side are summed. Five write steps, each
  followed by command 13 and by reading all four sectors back: command 24 four times with each sector's own
  old contents; command 24 four times with a pattern; command 25 with one sector; with four; with two (the
  stream forms lide's disk will use). Then the old contents are written back in one stream and read back; a
  sector that differs is written alone up to three times; the eight neighbours must be as before. A step
  that fails ends the patterns and goes to the writing back.
- **If the old contents cannot be put back** the run says "NOT RESTORED", prints the four old sectors as
  text, and every later run tries again while the same card (its maker's register) is in the socket and the
  module has power; another card is told apart and not written to.
- LEDs: blue, a run; blue and green, a card was seen and the write comes next; green, passed; red, failed
  with the card as it was (or nothing written); red blinking with blue, old contents not back on the card;
  blue blinking, no card.
- **What the tester does and reports:** load it without a card, put a card in, leave card and lead in while
  the LED is blue alone, and send the text of the run that wrote, for each card that 0d read.
- The bench (`make -C tb a7`): 38 runs of 0e: 14 good, 16 faults of a card that the test must say (a lost
  write, a write to the wrong sector, a failed restore among them), 8 deliberate faults of the design that
  must be noticed (the guard switched off under a program that writes outside the block; a program that does
  not put the old contents back).


### Step 1: pins only (`a7_1_pins.bit`)

What it is: the grid counter locked to 7M, E generated and driven on
the socket, the power-up hold and then RESET and HALT released; the bus
switches stay off and no address, data or strobe pin is driven, ever;
BG stays high. The SDRAM pins are idle (clock running, chip
deselected). The serial pin sends one line a second: whether the grid
is locked, how many slips, the level of DTACK, VPA, BERR, BR, BGACK,
the three IPL lines, RESET, HALT and `cfgin_n` as sampled, and a count
of the seconds since the hold ended.

Blue shows the state of the lines: off during the hold and during a
reset, then steadily on if every line looks idle, or else groups of
flashes: 3 BERR low, 4 BR low, 5 BGACK low, 6 DTACK low, 7 VPA low, 8 an
IPL line low, 9 `cfgin_n` high (no jumper on J2). The lowest number wins.
**Nine flashes is the expected answer without the jumper, steady blue
with it.**

What the owner does: copy it with the module on USB, unplug USB, put the
module into the Base64 in the Amiga, switch the Amiga on, watch for one
minute; press Ctrl-Amiga-Amiga once; switch off and on once.

What to report:
- The LEDs: green must blink about 8.5 times in 10 seconds (7M is
  there and the grid is locked); red must stay off (red = the grid
  slipped); blue comes on about 0.4 s after power-on (the hold is
  over). Colours and what they did at the keyboard reset.
- The screen: with no CPU on the bus a dark or grey screen that never
  changes is expected. Anything else is worth a line.
- The serial lines, pasted, if the serial port is there.
- Blue's number of flashes.
- With the logic analyser, all eight channels (socket pins): CLK 15, E 20,
  RESET 18, HALT 17, AS 6, DTACK 10, VPA 21, BG 11.
- With an oscilloscope: E at the socket's pin 20 (709 kHz, high 4 of 10
  clocks of 7M); RESET (pin 18) going high after power-on and how long
  after; that AS (pin 6) is not driven low.
- Anything that gets warm, and the machine's current if it can be
  measured.

What it decides: that the pin file is right for everything the later
steps read, that the clock and the grid work, that RESET is released.
If green does not blink, nothing else is tried.

### Step 2: the SDRAM (`a7_2_sdram_fall.bit`, `a7_2_sdram_rise.bit`)

What it is: step 0b's test with the clock of the full design: 85.13 MHz
made from the Amiga's 7M by U1. The core, the caches and the SDRAM
controller are as they are in the full design, running a memory test from a small ROM inside the
FPGA (a block RAM in the place of the Amiga bus; the 68000 bus is still
not driven except BG, which is held high; the switches are off). The test covers all 32 MB: each
long word's address, its inverse, a pseudo-random pattern, bytes at
every alignment, and a block that is run as code, each with the
instruction cache on and off (strict mode), over and over. The two
files differ only in the edge at which the read data is taken
(`SD_RD_EDGE` 0 and 1; specification 12.4, open point O-14).

What the owner does: load the first file, let it run 10 minutes from
cold and 20 more when the machine is warm; then the same with the
second file.

What to report, for each file:
- The LEDs: green changes state at the end of every pass (a pass takes
  about 14 seconds); red comes on at the
  first error and stays; blue changes about five times a second while the
  program runs, and stands still if it does not.
- The serial lines, if the serial port is there: one per pass (pass number,
  errors so far) and one per error for the first 16 (which test, the
  SDRAM address, the value expected and the value read).
- How many passes without an error, and whether anything changed when
  the machine got warm.

What it decides: the capture edge for step 3. If both edges pass, the
one whose calculated margin is larger is taken (the log will say). If
only one passes, that one. If neither passes, step 3 is not built: the
error lines say whether it is single bits, whole words, or addresses,
and the next bitstream is a variation of this one.

### Step 3: the full adapter (`a7_3_*.bit`)

**Only after steps 1 and 2 have passed.** Needs the jumper on J2 pins 2
and 3. Eleven files; all carry the debug channel (specification 15.1):

| File | What it is | Simulated |
|---|---|---|
| `a7_3_full_fall`, `a7_3_full_rise` | `b64_top` as it is simulated, `PHASE_OFS` 3, `DTACK_LAT` 3, `IPL_SETTLE` 3. Load the one whose edge step 2 chose | the whole regression; `rise` with loop delays of 4, 6 and 9 ns |
| `a7_3_plain` | No boards, no fast RAM, no MapROM: a 68000 replacement and nothing else. If the full file does not boot, it says whether the bus or the memory side is at fault | the test ROM up to autoconfig; nothing found at the boards' addresses |
| `a7_3_ofs2_*` | Everything on the 68000 bus one system clock **later** against 7M | passes |
| `a7_3_ofs4_*` | ... one system clock **earlier** | breaks the 68000's timing with 7M as the model has it, passes if 7M is seen one clock later. A failure on hardware is likely |
| `a7_3_lat2_*`, `a7_3_lat4_*` | DTACK, VPA and BERR looked at one clock later, earlier | pass, with seven DTACK timings each |

`DTACK_LAT` 2 did not work as it was: the capture and the decision fall on
the same edge, so the decision would have used the look of one clock of 7M
before. With 2 the bus master now takes the synchronisers' outputs
directly.

**Safe for any memory fitted.** The owner's machine has 512 KB of Chip RAM
and no trapdoor memory. Nothing in the adapter depends on it:
Chip RAM, `$C00000` and everything else in the low 16 MB that is not one
of the two boards goes to the Amiga's bus as with a 68000.

What the owner does, with the Kickstart that is in the machine, and
what to report after each point (the first one that fails ends the list:
report the LEDs, the screen's colour, any Guru number, the serial text):
0. Before the first start: Kickstart 3.1 as a **physical ROM** in the
   socket, not the WiFi ROM. MapROM is not used in any point.
1. Cold start with no disk: does the Kickstart screen (the hand or the
   animation) appear, and after how many seconds?
2. Ten cold starts (off for 10 seconds between them): how many reach
   that screen at the first attempt? (The reference design needed a
   second reset after power-up; this one does not do one, D-13.)
3. Ten keyboard resets.
4. Boot Workbench from floppy. The mouse and keyboard work (CIA
   cycles); a disk is read and written.
5. In a Shell: `avail` (expected: 8 MB and 16 MB of fast memory beside
   Chip RAM), and a board list (ShowConfig or the like: manufacturer
   5194 product 13 at `$200000`, 8 MB; product 14 at `$E90000`, 64 KB;
   processor 68020). If the 16 MB are missing but the 8 MB are there,
   say so: that is the boot ROM (risk R-18).
6. A memory test of all fast RAM, 30 minutes.
7. The benchmarks of `CLAUDE.md`: SysInfo (Dhrystones), AIBB MemTest
   (MB/s), xSysInfo (Dhrystones, fast RAM MB/s), each number as shown.
   For comparison: 12,608, 19.08, 22,118 and 26.51. With AIBB 6.5
   open, its other integer and graphics tests too, each number as
   shown with AIBB's settings (they are the "before" of step 4). Its
   floating-point tests belong to step 4: this file has no FPU.
8. Something with sound, the floppy and the blitter at once (a game or
   a demo) for ten minutes: interrupts and DMA taking the bus.
9. The WiFi ROM in the socket with the same Kickstart 3.1: points 1, 3
   and 4 again. Then its network link: does it connect, and does a
   transfer of some minutes arrive without an error? (Every read must
   reach the socket exactly once: specification 8.1.)
10. Points 1, 3, 4 and 5 again with each of Kickstart 1.3, 2.04 and 3.2,
    from ROM chips or the WiFi ROM; say which.
11. When all of that works: the four variant files, each for points 1,
    4 and 6 (five minutes), pass or fail. They show the margin of the
    two timing constants.

What it decides: whether row A7 is met (the four Kickstarts boot, the
benchmarks are run), the final values of `PHASE_OFS` and `DTACK_LAT`,
and the list for A8.

### Step 4: today's design, with and without the FPU (`a10_1_*.bit`, `fpucheck.adf`)

**Only after step 3 has passed.** Steps 1 to 3 use the files built from commit 2247d61; this step brings in what
`main` has gained since: the caches' speed items of A8, the micro-code matters and the branch predictor of A14b, and
the FPU of A10 at 12x. Built on 19 December 2026 from commit 1d7cdaa with `syn/a10/build.sh NAME` (the mapper
settings of `syn/synth.sh`, which the design has been measured with since A9; step 3's files were built with Yosys'
own). Best of eight seeds each, limit 11.75 ns. The files are in `~/Devel/cleanroom-68020-bitstreams/a10_1_main/`,
one directory each with a `README.txt`. All carry step 3's debug channel, unchanged.

| File | What it is | Seed | Worst path | Margin | Mean, worst of 8 (ns) | Cells | SHA-256 |
|---|---|---|---|---|---|---|---|
| `a10_1_fpu_fall` | `b64_top` with the FPU, SDRAM data at the falling edge | 1 | 9.87 ns (in the FPU: `o_st` to the mantissa register `i_m`) | 1.88 ns | 10.52, 11.74 | 16342 | `c6494e48fcd83e2c762017409d4a02b37cc349a2df10e36119d7dc5aa760f9d3` |
| `a10_1_fpu_rise` | the same, the rising edge | 8 | 10.03 ns (core: carry `cin` to the instruction address) | 1.72 ns | 10.27, 10.62 | 16335 | `01cf3ad6b195ace4b1a51115badf3aa388db32ec3f7f0647fe4014c0ef16fb13` |
| `a10_1_nofpu_fall` | `b64_top` without the FPU (the fallback), falling edge | 6 | 10.02 ns (core: register file read to `endq`) | 1.73 ns | 10.94, **12.00** | 10654 | `75d9b999559395c8be259e9929e7cbf392f247d8eb084b21050a2995fb8eabed` |
| `a10_1_nofpu_rise` | the same, the rising edge | 5 | 10.08 ns (core: the multiplier's `r_zero` to its operand `b`) | 1.67 ns | 10.91, **12.02** | 10758 | `9a9bd557c0f02ba9841fb5d026dae2cc706cdc6d1dcb0125d6ec5b828344a91c` |
| `fpucheck.adf` | a floppy that starts by itself and checks the FPU (`tools/fpu/check/`) | | | | | | `4fc8675c9ef98c5a7e0723ce50d51d2b33ce49e38784237e9461db96737b04ee` |
| `fpucheck` | the program alone | | | | | | `5fa873d54fe7c8f61972633ccd43b1ced346369a71cca4ea7f34dab5d9e90d14` |

Flip-flops 7,065 and 7,049 with the FPU, 4,954 and 4,938 without; block RAMs 47 and 32; multipliers 8 and 4. Each
bitstream's pins were checked in the bitstream itself (`syn/a7/pincheck.py`, step 3's rules): 118 pins, as step 3.

**Timing, plainly.** With the FPU all 16 placements meet 11.75 ns, but one has 0.01 ns to spare (falling edge,
seed 4: 11.74 ns, from the instruction port's address into the instruction cache's `add_q`, 9.4 ns of it wire).
**Without the FPU 3 of 16 placements miss:** 12.00 and 11.77 ns (falling edge, seeds 1 and 8) and 12.02 ns (rising
edge, seed 7), each time from the core's `rv` into the registers `ird`, 15 levels with about 10 ns of wire. The four
files are from placements that meet the limit with 1.67 ns or more, and a placed file's timing does not depend on
the other seeds; but "by structure, not by trying seeds" does not hold for the build without the FPU today. That
build had not been placed on several seeds since the pipeline work was merged.

**Which file.** The edge is the one step 2 chose. The four files have `PHASE_OFS` 3 and `DTACK_LAT` 3, as
`a7_3_full_*`: if step 3 passed with the full file, they are right. **If step 3 only worked with one of its
variants, these are not loaded**: the owner says which, and they are built again with that constant
(`PAR="chparam -set DTACK_LAT 4'd2 b64_top;" syn/a10/build.sh NAME`, about 45 minutes for the four). First
`a10_1_fpu_<edge>`; if it does not behave as step 3's file did, `a10_1_nofpu_<edge>` with the same points: if that
works, the fault is in the FPU or in what the build with the FPU changes around it (the SDRAM controller's and the
reset's lines under `CR68020_FPU`, the placement); if it fails the same way, in what changed since step 3.

**The debug channel's `id` is step 3's** (`33C1` falling, `33E1` rising), with and without the FPU: it does not
tell these files from `a7_3_full_*` or from each other. The owner notes which file was copied; `fpucheck` says
whether there is an FPU.

**After step 4: the files of the timing round** (row A16; `a16_1_fpu_fall`, `a16_1_fpu_rise`, `a16_1_nofpu_fall`,
`a16_1_nofpu_rise` in `~/Devel/cleanroom-68020-bitstreams/a16_timing/`, built by `syn/a16/build.sh NAME`). The same
design as step 4's to the clock in simulation, placed so that every seed has margin (the worst of the 32 placements
10.93 ns), and with a number of its own on the serial line: `id=33C4` (falling) or `33E4` (rising), and `b=11` with
the FPU, `b=10` without. **They are not loaded before steps 3 and 4 have passed with the files made for them**: a
fault must be found with the file the step was planned with. After step 4 they take the place of `a10_1_*` for
everything that follows, with step 4's points repeated once as the check. A program that reads the serial lines must
know version 2 (`docs/ADAPTER_SPEC.md` 15.1): one item more, `b=hh`, behind `id`.

**Simulated.** The RTL is that of commit 1d7cdaa, whose regression is in the log of 19 December 2026 (adapter 235
of 235 runs, among them the FPU's ROM and the test ROM on the build with the FPU, and the rising edge without it).
The combination of `a10_1_fpu_rise`, the FPU with the rising edge, was not in that list and was run for this step:
the FPU's ROM with loop delays of 4 and 6 ns, the test ROM with 4, 6 and 9 ns, all pass with the checker silent;
2 ns fails, as it must.

**`fpucheck`** (the floppy; `tools/fpu/check/README.md`): AttnFlags; one FNOP under the task's trap handler, so
that a build without an FPU is reported and not a Software Failure; FSAVE's frame (`$1F38`); 111 instructions from
`tests/fpu/chip/unit.vec`, 75 against the real 68882's bits and 36 transcendental ones against this FPU's own bits
with the distance to the chip's printed; the probe's ten timing loops. Expected times at 12x from fast RAM, clocks a
turn: the loop alone 5, FMOVE 14, FADD 20, FMUL 23, FDIV 85, FSQRT 84, FSIN 270, FETOX 249, the packed store 2,588, a
double from memory 27. It runs under Kickstart 1.3 too (old file system on the disk, no times).

What the owner does, for the file with the FPU (each `README.txt` has it in full): cold starts and keyboard
resets; the `fpucheck` floppy; Workbench; `avail` and the boards; a memory test of 30 minutes; the benchmarks of
`CLAUDE.md`, beside step 3's file on the same machine (this is A8's "before and after"); a program that uses the
FPU; a game or demo; the WiFi ROM and the other Kickstarts as far as step 3 went. What to report: each point, the
file `fpucheck.txt`, the serial text.

**The floating-point benchmark: AIBB 6.5** (the owner, 21 December 2026, O-55: "lets do aibb 6.5 for benchmarking
the fpu"). It is "a program that uses the FPU" of the list above and the benchmark for every later change of the
FPU. `docs/STUDY_FPU_PIPE.md` section 10 has its tests and settings (checked against its manual on 21 December 2026,
after the owner's answer to O-56: the archive was fetched from Aminet and is under `~/Devel/m68k-docs/aibb65/`),
how it is run, what was seen of it in an emulator, and what the study's numbers say about it. In short:

- **The disk:** `~/Devel/cleanroom-68020-bitstreams/aibb65/aibb65.adf` with a `README.txt` for the owner (made by
  `make adf` in `tools/aibb`): AIBB's archive unchanged, nothing of Commodore's. For the board and for the A1200.
- AIBB has 8 floating-point tests (FMath, Savage, FMatrix, Flops, TranTest, BeachBall, FTrace, CplxTest) and 12
  others. **Only its "CP Math" setting uses the FPU**; "SC Math" is its own software arithmetic. Each row of its
  comparison table has its own settings, and the built-in machines start at 68000 code and SC Math.
- With the file that has the FPU. **Way A:** from the owner's own Workbench (2.04 or later; it has asl.library,
  which AIBB needs to save anything), `AIBB:AIBB`: start a log file, run "All Tests | Make Module" (all 20 tests
  in all four combinations of code types), save the module, twice. **Way B:** booted from the disk alone, each
  test by hand, a photograph after each.
- Report: the file and the serial line (`id`, `b`); the Kickstart; what AIBB says the machine is (**68020, 68882,
  MMU NONE expected**), its two clock estimates, the caches, the memory nodes; the log files and modules, or the
  photographs; the averages after All Tests; anything that is not a number (a test that stops, the mouse ignored
  after a press, a wrong BeachBall).
- The same on the owner's A1200 with the Blizzard 1230 MkIV (68030 and 68882 at 50 MHz): its module, loaded on
  the board and made the base of the comparison with both rows at 68020 code and CP Math, gives the board against
  the real chip test by test.
- Again after the overlap of row A18, with the same settings: the before and after of that row.

The `README.txt` files beside the bitstreams were written before this and do not name AIBB's floating-point
tests; the disk's own `README.txt` does.

What it decides: whether the merged design and the FPU work on the board; A8's performance numbers before and after
the caches' speed items and the pipeline work; whether row A10's FPU is a 68882 to software on real hardware.
