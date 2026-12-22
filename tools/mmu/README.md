# tools/mmu: the reference model of the 68030's MMU, its checks and its vectors

Row A20 of `docs/PLAN.md`; `docs/MMU_SPEC.md` is the specification and section 13 says what these are for.
Written from the Motorola manuals (in our own words) and from the answers of the owner's chip
(`tests/mmu/chip/`, never edited). No other implementation and no emulator's source was read. Python 3, no
packages.

| File | What |
|---|---|
| `mmu_model.py` | The model: the six registers, the configuration exception, transparent translation, the table search with its writes of U and M, the translation cache (three policies: `chip22`, `unbounded`, `idx512` = this design), PTEST, PLOAD, PFLUSH, the access rule with page crossing, the decode of line F for coprocessor number 0, the defined fields of a bus error frame. 77 named rules (`RULES`), each of which can be broken on purpose |
| `probe1.py` | The first probe's cases (`probe/main.c`) built again for the model: the same tables at the same offsets |
| `probe2.py` | The second probe's cases (`probe2/main.c`): all of the first probe's again, R4B and the groups Q01 to Q28 |
| `test_chip.py` | The model against every recorded line of the four files of `tests/mmu/chip/` (two runs of each probe), field by field |
| `gen_vectors.py` | Writes `tests/mmu/vec/`: every call and the model's answer (the format is in its head) |
| `check_vectors.py` | Replays the vector files against the model from the files alone, as the unit bench will |
| `mutants.py` | The must-fail checks: each rule broken in turn must be noticed by the chip's cases or by the vectors |
| `probe/`, `probe2/` | The two programs for the owner's A1200 (their own READMEs) |

    make -C tools/mmu check      # seconds
    make -C tools/mmu mutants    # about a minute

## The model against the chip (22 December 2026)

### The first probe (`tests/mmu/chip/run1`, `run2`)

Run 1 has 581 lines of cases, run 2 has 556 (its holes, `tests/mmu/chip/README.md`).

| | run 1 | run 2 |
|---|---|---|
| every field the same | 552 | 527 |
| explained (below) | 4 | 4 |
| not asked of the model (below) | 16 | 16 |
| timings, group Z | 9 | 9 |
| differs | **0** | **0** |

What is compared: MMUSR in full (PTEST level 0 with I set: without M and W, which the manual does not define
there); the address PTEST returns; every changed descriptor (`T+$...:old->new`) and changed long word of the
pages; the value read; the number of exceptions; of each frame the format and vector word, the stacked PC, the
fault address, the data output buffer of a write, and the special status word without its undefined bits 11
to 9 and 3; the vector of every word of group X; the registers read back.

**Explained, not hidden** (the model does something else by a decision of the specification):

| Case | The chip | The model | Why |
|---|---|---|---|
| S046a, S048a, S099a | PTEST's address register is `$00000005` | 0 | D-13: the root's limit refused, no descriptor was fetched; the manual defines nothing. (5 was the function code asked with.) |
| A41 | of 40 pages loaded, pages 17 to 31 of the first 32 have an entry (15) | pages 18 to 31 (14) | D-1: which entry the chip replaces when its 22 are full is not defined; the model's `chip22` replaces the oldest. A40 (23 pages: the first is gone) agrees |

With the other two policies the same run passes with these further differences, which are the cache's size and
shape and nothing else: `unbounded`: A40 (all 23 stay). `idx512` (this design): A40 and A41 (all stay), A10 to
A16 (one page under three function codes shares one entry; a flush by function code empties the cache).

**Not asked of the model** (16): R00, R08 and R51 (the machine as found; the probe's own safety check); F17 to
F22, F28, F41 to F44 (instruction fetches and trace are the core's: sections 9.3 and 10 of the specification
say what the core does, and where that is not the chip's: D-3); F50, F51 (the chip's own data cache, D-11).
Of F29 to F40 and F45 to F47 only the first frame is compared: what follows is the continuation, the core's.
Where this design's frame differs from the chip's by decision (F37 and F38: D-5; F46: D-4) the comparison
uses the chip's choice (`frame(..., chip=True)`) and `directed.vec` has this design's.

### The second probe (`tests/mmu/chip/probe2/`, the run of 22 December 2026)

Each of its two files has 745 lines of cases (all of the first probe's again, and 164 new ones), and both give
the same counts:

| | run 1 | run 2 |
|---|---|---|
| every field the same | 692 | 692 |
| of them: only the first frame is compared (below) | 37 | 37 |
| explained (below) | 8 | 8 |
| not asked of the model (below) | 20 | 20 |
| timings, group Z | 25 | 25 |
| differs | **0** | **0** |

Every line's checksum is taken off before the comparison (`probe2/check.py` checks them). A part of a line that
starts with `exp` is the probe's own expectation and is not an answer.

**Explained, not hidden** (8), as the model stood when the files came; the commit after this one corrects the
model where the chip is followed, and the list gets shorter:

| Case | The chip | The model | Why |
|---|---|---|---|
| R50 | CACR written with all ones reads `$00002100` | `$00003313` | **The probe's own harness, not the chip.** Before every operation the second probe writes CACR as (CACR AND `$2100`) OR 8 (`probe2/harness.s`); R50 writes in one operation and reads in the next. The first probe has no such step and read `$00003313` |
| S046a, S048a, S099a | PTEST's address register is `$00000005` | 0 | D-13, as in the first probe |
| Q05.1, Q05.2, Q05.3 | the register holds 1, 5, 6: the function code asked with | 0 | D-13 (Q5): a root of type table whose limit refuses, no descriptor fetched |
| Q13.1 | a root pointer of type 0: PTEST level 7 gives MMUSR 0 and leaves the address register alone; level 0 after PLOAD `$8600` | MMUSR `$0400`, register 0, level 0 `$8400` | Q13 as assumed until this run |

A41 is the same as the model in the second probe (pages 18 to 31, 14), where the first probe's run kept pages
17 to 31: which entry the chip replaces is not the same from run to run (D-1).

**Not asked of the model** (20): the first probe's 16, and Q01.3 to Q01.6 (a fault in an instruction's own
words and its continuation: the core's).

**Only the first frame is compared** (37; `test_chip.py -v` names each with its reason): F29 to F40, F45 to
F47 as before; Q01.1 and Q01.2 (the data fault's frame without FC, FB, RC and RB, which are the core's
pipeline); Q01.7, Q01.8; Q02.6 to Q02.9 (the frame and the tables); Q03.1 to Q03.7; Q18.1, Q18.2, Q19.1, Q19.2,
Q23.1, Q24.1, Q25.1. What comes after the first frame in these lines is the continuation, which the core does
and the model does not: `docs/spec/mmu-chip.md` section 11 reads every one of them by hand.

With the other two policies: `unbounded`: A40, A41, Q10.1, Q10.2 (nothing is replaced). `idx512`: those, and
A10 to A16.

**What the model corrected in the specification while it was written:** a save or restore form (bits 8 to 6
= 100, 101) takes the privilege violation in user state only with an addressing mode that is valid for it;
with another mode it takes the line-F trap in both states (X65, X67 against X69, X09, X11).

## The vectors (`tests/mmu/vec/`, this design's cache)

| File | Blocks | Steps | What |
|---|---|---|---|
| `chip.vec` | 461 | 8,767 | the first probe's cases |
| `directed.vec` | 17 | 5,058 | what the probe did not ask: function code 7, E clear, read-modify-write, reset, a bus error in a search, the 512 entries' index, page crossing, the low bits of addresses, S; CACR; 4,238 decodes of line F; 480 frames |
| `random.vec` | 160 | 21,412 | random layouts (page sizes 256 bytes to 32 KB, 1 to 4 levels, initial shifts, FCL, SRE), random trees with every kind of descriptor, 44 random operations each; seed 20261222 |

In `random.vec`: 2,534 translations (1,244 of them bus errors) and 1,360 accesses (714 bus errors, 36 of them
after the first part of a page crossing), 1,024 PTESTs with every MMUSR bit and N from 0 to 6, 707 PLOADs,
700 flushes, 331 descriptors changed by the program, 37 configuration exceptions, 73 resets, 15 cases with a
bus error in the tables.

## The must-fail checks

`mutants.py`: 77 rules, each broken in turn. **Every one is noticed**: 73 by at least one of the chip's cases,
4 only by the vectors, because the chip was not asked: `tc_sum_stops` (no recorded TC tells "stops at the
first zero" from "all four fields"), `tt_rmw_needs_rwm`, `fc7_untranslated`, `e_clear_identity` (the probe
never made an access that could show them). The table it prints has the counts for each rule.
