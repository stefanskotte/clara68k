# The second MMU probe for a real MC68030

Session of 22 December 2026 (row A20 of `docs/PLAN.md`, step 4; the owner's O-48: the second probe is built
together with the MMU specification). It is the first probe (`tools/mmu/probe/`, which ran on the owner's
A1200 on 20 December 2026 and is not changed) with three things added:

- **Group Q**: what the first probe left open (`docs/spec/mmu-chip.md` section 10, questions 1 to 10) and what
  `docs/MMU_SPEC.md` section 15 assumes until the chip has been asked.
- **The file** (question 11, after run 2's file of the first probe lost seven disk sectors): every line that
  is not empty ends with ` ~XXXX`, the sum of its bytes before that; the last line is
  `END lines=N sum=XXXXXXXX`; the whole text is kept in memory and written a second time at the end as
  `mmuprobe2.bak`; after each ACTION_FLUSH the program waits half a second before interrupts are masked again.
  `check.py` checks all of it before anything is read from a file.
- **The expectations** of the first set are corrected in the four places where the chip answered otherwise
  (CRP and SRP keep 64 bits; a limit is looked at before the used bit is written; a root of type page has M
  set; which line-F words are privileged in user state), and the frames of group F are now compared (format,
  vector, stacked PC, the defined bits of the special status word).

      make            build/mmuprobe2/mmuprobe2        the AmigaOS program
      make adf        build/mmuprobe2/mmuprobe2.adf    the floppy; needs xdftool (amitools)
      ./uae.sh name kickstart-file [frames [key=value ...]]    a run in the owner's WinUAE port (a black box),
                                                               results in build/mmuprobe2/uae/name/
      ./check.py FOLDER | FILE ...                             checksums, END, the second copy, run 1 against run 2

The copy for the owner is in `~/Devel/cleanroom-68020-bitstreams/a20_probe2/` with a `README.txt`.

## What keeps the machine safe

Everything of the first probe's README under this heading holds unchanged; the harness (`harness.s`) is the
first probe's but for four small things, listed below. In short: nothing the machine uses is ever translated
(TT0 = `$007F8107` covers every address below `$80000000` whenever E is set, and is read back first); only the
program's own tables and pages, in memory it allocated, lie behind `$80000000`; if any memory, the program,
its stack or the vector base is at `$80000000` or above, or with `mmuprobe2 off`, translation is never switched
on; if TC's E is found set, nothing is written to the MMU at all and no case is run; every list of operations
runs inside one `Supervisor()` call with interrupts masked, on a vector table of the program's own (the
system's vectors are never written); after every list TC, TT0, TT1, CRP, SRP, MMUSR, SFC, DFC, CACR, USP and
VBR are put back as found and the translation cache is emptied; every exception is caught, at most 8 bus
errors per operation; the drive is at rest while a list runs. It writes only `mmuprobe2.txt` and
`mmuprobe2.bak` (with `off`: `mmuprobe2-off.*`) in the drawer it was started from, or in `RAM:` if that cannot
be written; it never touches a hardware register of the Amiga, the drive itself, or any other disk.

What is new against the first probe, each reviewed for this (22 December 2026):

| Change | Why it is as safe |
|---|---|
| The harness: the instruction cache is switched off and emptied before each operation's words are written; an operation may be entered with condition codes set; the frame of a chosen exception is captured; a handler may write one word into the frame's stage B or C image | All inside the masked `Supervisor()` call, on the program's own stack and slot; the restore at the end of the list is the first probe's, unchanged |
| Z10 to Z21 switch the chip's instruction and data caches on for one loop of 1,000 turns | Inside one operation, interrupts masked, on the program's own code and pages; both caches are off and emptied before the operation ends, and if it ends by an exception the list's end puts CACR back as found, emptied |
| Z30 to Z33 and some Q cases write descriptors while the list runs | Into the program's own tables only (addresses it allocated) |
| Q06 writes a long word through a root pointer of type page | The window `$80000000` up, mapped onto the program's own pages |
| 320 KB more memory for the text (672 KB in all) | Allocated from exec and freed at the end; if it is not there the program says so and runs nothing |
| A second file, written at the end | Through dos.library, in the same drawer, after the last list |

## What it asks

719 cases with a verdict and 25 timings: the first probe's groups R (34 lines), X (84), S (355), A (29),
T (19), F (52), one case added to R (R4B: TC = `$80C0700D`, a zero field between two others, for the rule
that the sum stops at the first zero), and group Q (147 lines). The numbers Q01 to Q10 are the questions of
`docs/spec/mmu-chip.md` section 10; Q12 on are the specification's. Against `docs/MMU_SPEC.md` section 15:

| Probe | Lines | What | MMU_SPEC section 15 |
|---|---|---|---|
| Q01 | 8 | A data fault while a prefetch is pending; fetch faults with stage B; the stage images of a data fault | Q1 |
| Q02 | 9 | A read and a write across a page boundary into an invalid page, completed by the handler or the page repaired | Q2 |
| Q03 | 9 | TAS, CAS and CAS2 on invalid pages, taken as done by the handler; the condition codes preset to ones and to zeros | Q3 |
| Q04 | 12 | A limit one level further down, in each direction; the used bit of the level above | Q8 |
| Q05 | 6 | PTEST level 7's address register when no descriptor was fetched | Q5 |
| Q06 | 3 | A write through a root pointer of type page; PTESTW of it | (chip question 6) |
| Q07 | 10 | Line-F words of number 0 with bits 8 to 6 = 110 and 111; PBcc with a long displacement | Q7 |
| Q08 | 20 | The S bit with early termination and under SRE; the used bits above | (chip question 8) |
| Z10 to Z33 | 16 | The loops with the chip's caches off and on; a search with the used bits clear against set | (chip question 9) |
| Q10 | 2 | Which of 64 pages loaded in turn still have an entry (for information; may differ between runs) | D-1 |
| Q12 | 4 | Does a PMOVE that takes the configuration exception flush, with and without FD | Q12 |
| Q13 | 1 | A root pointer of type 0 that got in with E clear, then a search | Q13 |
| Q14, Q15 | 24 | Low bits in a root pointer's and a table's address, and below the page size in a page descriptor | Q14, Q15 |
| Q16 | 16 | Command words with bits set that the manual has as zero, in both states | Q16, Q7 |
| Q17, Q20 | 4 | PTEST and PLOAD of an address a transparent register covers | Q17 |
| Q18 | 2 | The condition codes in the frame of a write fault that follows the instruction's arithmetic | Q18 |
| Q19, Q23 to Q25 | 5 | MOVEM with its base in the list, completed access by access; the last write's frame; traced | Q19, Q4 |
| Q21, Q22 | 6 | The function code of PLOAD and PTEST from D1, SFC and DFC; PTESTW against PTESTR at level 7 | (the model's rules, checked) |
| Q26 | 1 | An entry made with E clear, used after E is set | Q10 |
| Q27 | 1 | PLOAD of an address whose entry has B | Q11 |
| Q28 | 4 | N with a function code table and indirection | Q9 |

MMU_SPEC's Q6 (M and W of PTEST level 0 with I set) is read from group S's steps 2 and 3, which print the
whole MMUSR. Nearly all of group Q is INFO: nothing is promised, the value is wanted.

## The runs in the emulator

22 December 2026, the build with SHA-256 `6d5822f2…` (the folder's README has it whole), in the owner's WinUAE
port as a black box (its source not read), the owner's Kickstart files used by path. The emulator's MMU is
**not** the reference (of the first probe's cases it agreed with the chip in 347 of 572): these runs show that
the probe runs to END, that both copies of the file are the same, and that the registers are back.

| Machine as configured in the emulator | Kickstart file (in `~/Documents/FS-UAE/Kickstarts/`) | Result |
|---|---|---|
| A1200 (AGA), 68030 with MMU, 68882 | `amiga-os-310-a1200.rom` | both runs END, 947 lines each, `check.py`: everything holds |
| A500+ (ECS), 68030 with MMU | `amiga-os-204.rom` | the same |
| A600 (ECS), 68030 with MMU | `amiga-os-205.rom` | the same |
| A3000 (ECS), 68030 with MMU | `amiga-os-310-a3000.rom` | the same. This ROM leaves TT0 = `$04038207` and TT1 = `$403F8107`; run 2 finds them as run 1 did |
| A500+ (ECS), 68030 with MMU | `amiga-os-310.rom` | the same |
| A1200, `mmuprobe2 off` | `amiga-os-310-a1200.rom` | END, 619 lines, 128 cases not run, both copies good |
| A1200, 68030, the emulator's MMU off | `amiga-os-310-a1200.rom` | both runs END, 621 lines: R08 says that nothing is translated, 128 cases not run (see below) |
| A1200, 68020 | `amiga-os-310-a1200.rom` | refuses twice: "mmuprobe2 needs a 68030", nothing run, no file |

**One fault found by these runs and corrected.** With the emulator's MMU off (PMOVE is taken, nothing is
translated: what a 68EC030 would be) the first build stopped for good in group F, at a case that runs code
through the window, with interrupts masked. The first probe's last build has the same cases and the same
canary, which only read TC back. The canary R08 now also reads one long word through the window and takes
translation as working only if the value is one of the program's own pages' signatures; if not, translation
is never switched on again and the cases that need it are skipped. All runs of the table are of the build
with this in it. `check.py` was corrected once too: Q10's line is left out of the comparison of the two runs.

In every full run with the MMU: 947 lines and END, `mmuprobe2.bak` the same as `mmuprobe2.txt` byte for byte, every line's
checksum and the END line good (`check.py`), run 1 and run 2 the same but for the times and Q10, no list lost,
nothing skipped. The emulator's verdicts: 401 as expected, 184 different, 134 for information. A run takes
about five and a half minutes in the emulator at the speed of a real floppy drive; both runs about eleven.

Not done: a run on a real machine. That is the owner's (O-112 in the log).

## What is assumed until it has run

`docs/MMU_SPEC.md` section 15, row by row: what the core does meanwhile and what an answer would change.
**The build does not wait for the probe**; no answer changes the structure of the MMU block or of the
continuation after a fault.

## When the files come back

`./check.py FOLDER` first (the floppy's `run1` and `run2` drawers). Then the two files go to
`tests/mmu/chip/` as they are, with the first probe's (never edited), `docs/spec/mmu-chip.md` gets the answers,
MMU_SPEC section 15's rows are closed one by one, and the model (`tools/mmu/mmu_model.py`) gets a case for
each line, as `probe1.py` did for the first probe.

## Files

| File | What |
|---|---|
| `harness.s` | start-up, the `Supervisor()` call, the vector table, the handlers, the restore |
| `main.c`, `probe.h` | the cases, the model of the search for the expectations, the text and the files |
| `startup-sequence` | the floppy's: run 1 in `run1`, run 2 in `run2` |
| `Makefile` | `make`, `make adf` |
| `uae.sh` | a run in the emulator |
| `check.py` | checks the result files |
