# tools/mmu: the reference model of the 68030's MMU, its checks and its vectors

Row A20 of `docs/PLAN.md`; `docs/MMU_SPEC.md` is the specification and section 13 says what these are for.
Written from the Motorola manuals (in our own words) and from the answers of the owner's chip
(`tests/mmu/chip/`, never edited). No other implementation and no emulator's source was read. Python 3, no
packages.

| File | What |
|---|---|
| `mmu_model.py` | The model: the six registers, the configuration exception, transparent translation, the table search with its writes of U and M, the translation cache (three policies: `chip22`, `unbounded`, `idx512` = this design), PTEST, PLOAD, PFLUSH, the access rule with page crossing, the decode of line F for coprocessor number 0, the defined fields of a bus error frame. 85 named rules (`RULES`; three of them are this design's cache alone: the function code in the index, and the two of PFLUSH with an address), each of which can be broken on purpose |
| `probe1.py` | The first probe's cases (`probe/main.c`) built again for the model: the same tables at the same offsets |
| `probe2.py` | The second probe's cases (`probe2/main.c`): all of the first probe's again, R4B and the groups Q01 to Q28 |
| `test_chip.py` | The model against every recorded line of the four files of `tests/mmu/chip/` (two runs of each probe), field by field |
| `gen_vectors.py` | Writes `tests/mmu/vec/`: every call and the model's answer (the format is in its head) |
| `check_vectors.py` | Replays the vector files against the model from the files alone, as the unit bench will |
| `mutants.py` | The must-fail checks: each rule broken in turn must be noticed by the chip's cases or by the vectors |
| `probe/`, `probe2/` | The two programs for the owner's A1200 (their own READMEs) |

    make -C tools/mmu check      # seconds
    make -C tools/mmu mutants    # about three minutes

## The model against the chip (22 December 2026, after the second probe's answers were followed)

Four files: two runs of each probe. Probe 1's run 1 has 581 lines of cases and run 2 has 556 (its holes,
`tests/mmu/chip/README.md`); probe 2's runs have 745 each (all of the first probe's cases again, and 164 new).

| | probe 1, run 1 | probe 1, run 2 | probe 2, run 1 | probe 2, run 2 |
|---|---|---|---|---|
| every field the same | 555 | 530 | 699 | 699 |
| of them: only the first frame is compared (below) | 15 | 15 | 37 | 37 |
| explained (below) | 1 | 1 | 1 | 1 |
| not asked of the model (below) | 16 | 16 | 20 | 20 |
| timings, group Z | 9 | 9 | 25 | 25 |
| differs | **0** | **0** | **0** | **0** |

What is compared: MMUSR in full, all 16 bits, also at level 0 with I set (no mask: section 6.4's rule for M of
a failed search fits every line); the address PTEST returns, or that the register is not written; every
changed descriptor (`T+$...:old->new`) and changed long word of the pages; the value read; the number of
exceptions; of each frame the format and vector word, the stacked PC, the fault address, the data output
buffer of a write, and the special status word without its undefined bits 11 to 9 and 3; the vector of every
word of groups X, Q07 and Q16; the registers read back. Of the second probe's lines the checksum is taken
off first (`probe2/check.py` checks them), and a part that starts with `exp` is the probe's own expectation,
not an answer.

**Explained, not hidden** (one in each probe):

| Case | The chip | The model | Why |
|---|---|---|---|
| A41 (probe 1) | of 40 pages loaded, pages 17 to 31 of the first 32 have an entry (15) | pages 18 to 31 (14) | D-1: which entry the chip replaces when its 22 are full is not defined; the model's `chip22` replaces the oldest. In probe 2 the chip's A41 is the model's (14), and A40, Q10.1 and Q10.2 agree in both |
| R50 (probe 2) | CACR written with all ones reads `$00002100` | `$00003313` | **The second probe's own harness, not the chip.** Before every operation it writes CACR as (CACR AND `$2100`) OR 8 (`probe2/harness.s`); R50 writes in one operation and reads in the next. The first probe has no such step and read `$00003313` |

What the first commit of the second probe's files still had as explained, and the model now does as the
chip: S046a, S048a, S099a and Q05.1 to Q05.3 (PTEST's address register holds the function code when no
descriptor was fetched), Q13.1 (a root pointer of type 0), and M at level 0 with I set, which was masked.

With the other two policies the same run passes with these further differences, which are the cache's size
and shape and nothing else: `unbounded`: A40, A41, Q10.1, Q10.2 (nothing is replaced). `idx512` (this
design): those, and A10, A11, A14 and A15 (a flush by function code without an address empties the cache,
D-2). Until 23 December 2026 also A12, A13 and A16: one page under three function codes then shared one
entry; since the function code is in the index (O-180) and PFLUSH with an address looks at the page's four
places and removes what the mask selects, these three are the same as the chip.

**Not asked of the model** (16; 20 in probe 2): R00, R08 and R51 (the machine as found; the probe's own safety
check); F17 to F22, F28, F41 to F44 (instruction fetches and trace are the core's: sections 9.3 and 10 of the
specification say what the core does, and where that is not the chip's: D-3); F50, F51 (the chip's own data
cache, D-11); in probe 2 also Q01.3 to Q01.6 (a fault in an instruction's own words, and its continuation).

**Only the first frame is compared** (`test_chip.py -v` names each with its reason): F29 to F40 and F45 to F47;
in probe 2 also Q01.1 and Q01.2 (the data fault's frame without FC, FB, RC and RB, which are the core's
pipeline), Q01.7, Q01.8, Q02.6 to Q02.9 (the frame and the tables), Q03.1 to Q03.7, Q18.1, Q18.2, Q19.1,
Q19.2, Q23.1, Q24.1, Q25.1. What follows the first frame is the continuation, the core's;
`docs/spec/mmu-chip.md` section 11 reads each of those lines. Where this design's frame differs from the
chip's by decision (F37 and F38: D-5; F46: D-4) the comparison uses the chip's choice (`frame(..., chip=True)`)
and `directed.vec` has this design's.

**What the model corrected in the specification while it was written:** a save or restore form (bits 8 to 6
= 100, 101) takes the privilege violation in user state only with an addressing mode that is valid for it;
with another mode it takes the line-F trap in both states (X65, X67 against X69, X09, X11).

## The vectors (`tests/mmu/vec/`, this design's cache)

| File | Blocks | Steps | What |
|---|---|---|---|
| `chip.vec` | 581 | 11,702 | the cases of both probes (`probe2.py`) |
| `directed.vec` | 26 | 5,805 | what the probe did not ask: indirect descriptors whose targets are not at a multiple of 16, function code 7, E clear, read-modify-write, reset, a bus error in a search, page crossing, the low bits of addresses, S; **the 512 entries' places (9 blocks): one page under four function codes, the pairs of function codes that share a place, pages 128, 256 and 384 apart under other function codes, and PTEST of level 0, PLOAD, each form of PFLUSH and an access against entries in those places**; CACR; 4,238 decodes of line F; 480 frames |
| `random.vec` | 160 | 25,565 | random layouts (page sizes 256 bytes to 32 KB, 1 to 4 levels, initial shifts, FCL, SRE), random trees with every kind of descriptor, 44 random operations each (a PFLUSH with an address often has PLOADs of its page in front and PTESTs of level 0 behind, under function codes it selects and does not); the addresses include pages that share a place under another function code; seed 20261222 |

In `random.vec`: 2,585 translations (1,287 of them bus errors) and 1,416 accesses (690 bus errors, 35 of them
after the first part of a page crossing), 1,763 PTESTs, 1,198 PLOADs, 674 flushes (336 with an address),
340 descriptors changed by the program, 31 configuration exceptions, 63 resets, 16 cases with a bus error in
the tables.

## The must-fail checks

`mutants.py`: 82 rules, each broken in turn. **Every one is noticed**: 79 by at least one of the chip's cases,
3 only by the vectors, because the chip was not asked: `tt_rmw_needs_rwm`, `fc7_untranslated`,
`e_clear_identity` (no probe made an access that could show them). `tc_sum_stops`, which only the vectors
noticed before, is noticed by the second probe's R4B. The five rules of the second probe's answers
(`dt0_ptest_zero`, `ptest_a_fc`, `fail_m_none`, `fail_m_bit4`, `pt0_m_with_b`) are each noticed by the chip's
cases. The table it prints has the counts for each rule.
