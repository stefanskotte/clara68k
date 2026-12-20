# The MMU probe for a real MC68030

Session of 20 December 2026 (row A15 of `docs/PLAN.md`; step 1 of `docs/STUDY_68030.md` 8.2). The owner's word
for it, the same day: "it's fine to probe my 68030 in terms of mmu".

There is no oracle for a 68030's MMU but the chip (the study's section 7). This program asks the owner's chip
(an A1200 accelerator with an MC68030 and MC68882 at 50 MHz: a Blizzard 1230 MkIV, the processor marked
MC68030RC50C, as the owner said on 20 December 2026, O-47) everything the study lists as open about the MMU,
the caches and the bus error frames, and writes the answers to a text file. It is built the way the 68882 probe
was (`tools/fpu/probe/`): one bootable floppy, results in a file on that floppy, and it runs to the word `END`
whatever happens on the way.

    make            build/mmuprobe/mmuprobe        the AmigaOS program
    make adf        build/mmuprobe/mmuprobe.adf    the floppy; needs xdftool (amitools)
    ./uae.sh name kickstart-file [frames [key=value ...]]     a run in the owner's WinUAE port, results in
                                                               build/mmuprobe/uae/name/

The copy for the owner is in `~/Devel/cleanroom-68020-bitstreams/a15_probe/` with a `README.txt`.

## What keeps the machine safe

- **Nothing the machine uses is ever translated.** Translation is only switched on while TT0 holds `$007F8107`:
  every address with bit 31 clear, every function code, reads and writes, is transparent. The program checks
  that the value reads back before it sets TC's E bit; if it does not, E is not set (the operation is marked
  NOT RUN).
- **Only addresses from `$80000000` up go through tables**, and the tables are the program's own, built in
  352 KB that it allocates (32 KB of tables, 224 KB of pages, and the model's copies). Every long word of the
  pages holds its own address exclusive-or `$5A5A5A58`, so a value read through the window says which physical
  long word it came from, and the same value read as a descriptor is of type "invalid".
- **If any memory, the program, its stack or the vector base lies at `$80000000` or above**, translation is
  never switched on. The searches are then asked with E clear (PTEST and PLOAD work without E) and the cases
  that need an access through the tables are SKIPPED. `mmuprobe off` asks for the same by hand; its file is
  `mmuprobe-off.txt`.
- **If TC's E bit is already set when the program starts** (another program uses the MMU), nothing is written
  to any MMU register and no case is run. The file says so and ends with `END`.
- **Each list of operations runs inside one call of exec's `Supervisor()`** with interrupts masked at level 7,
  both caches switched off and emptied (the chip's caches are looked up with logical addresses), and the VBR
  pointing at a vector table of the program's own. Nothing is written into the system's vectors.
- **After every list**, whatever it did: TC, TT0, TT1, CRP, SRP and MMUSR are written back as they were found
  at the program's first call, the translation cache is emptied, and SFC, DFC, CACR, USP and VBR are put back.
  A root pointer that was found with type 0 takes the configuration exception when written back; that is
  expected and handled.
- **Every exception is caught** and treated as the operation's policy says: give the instruction up; return
  with RTE as the frame is; repair a descriptor, empty the translation cache and return; or complete the cycle
  in the frame and return. At most 8 bus errors are handled for one operation. An exception where none can be
  gives up the list, is counted ("lost lists" in the summary) and reported in the file.
- **The drive is at rest while a list runs.** The text is kept in memory and written every 24 steps, each
  time together with ACTION_FLUSH, which returns when the file system and the drive have finished; nothing
  is written in between. The names of the cases that have ended are printed on the screen, so a machine that
  stops shows how far it came, and the file has everything up to the last write.
- It needs a 68030 by exec's AttnFlags and Kickstart 2.04 or later; otherwise it says so and runs nothing.

The program never reads or writes a hardware register of the Amiga and never touches the floppy drive itself.

## What it asks

About 580 cases in six groups and nine timings. Each line: name | what is asked | the result | `exp:` what the
manual says as this project reads it, only where the result differs | the verdict.

| Group | Cases | What |
|---|---|---|
| R | 33 | The registers as found. PMOVE to and from TC, TT0, TT1, CRP, SRP and MMUSR: which bits are kept. The configuration exception: root pointers of type 0, and TC with E set and a page size, an initial shift and index fields that do not add up to 32, reserved page sizes, a zero field between two others (open point 5 and its neighbours), with the frame. CACR's 68030 bits and CAAR |
| X | 84 | What a 68030 does not have, each word in supervisor and in user state: the 68851's instructions (PBcc, PDBcc, PScc, PTRAPcc, PSAVE, PRESTORE, PFLUSHR, PFLUSHS, PVALID, PMOVE to the 68851's registers), the 68040's (PFLUSH and PTEST forms, CINV, CPUSH, MOVE16), PMOVE and PTEST forms the 68030 defines as invalid, CALLM and RTM, MMU instructions in user state |
| S | 355 | The table search, each case in four steps from the same tables: PTESTR level 7 with the descriptor's address in A1; PLOADR then PTEST level 0; PLOADW then PTEST level 0; a read through the window. Valid pages in the four mixes of short and long descriptors; an invalid descriptor at each level; write protection at each level and in combinations (open point 3); U and M as found and as left; early termination at each level; indirection, also to an invalid, a table and another indirect descriptor (open point 1); limits, lower and upper, on tables, on early termination and on the root pointer (open points 2 and 6); a root pointer of type page (open point 2); the S bit against the function code; the function code level; SRP with SRE; 256-byte and 32 KB pages, four levels, an initial shift, unused index bits (open point 7); PTEST levels 1 to 6 (open point 8); and searches asked with E clear (open point 9) |
| A | 29 | The translation cache as software sees it: PFLUSHA, PFLUSH by function code and mask and by address, with the function code from a data register, SFC and DFC; PMOVE to each register with and without FD; 23 and 40 loads against 22 entries; an early termination block; the bits an entry is compared on; entries made by a bus error or under write protection stay until flushed; M set by a second search (open point 4) |
| T | 19 | Transparent translation by TT1, with PTEST level 0's T bit: base and mask, the function code base and mask, R/W and RWM, both registers at once, CI |
| F | 52 | Bus errors from the MMU: the frame of an invalid page, a write-protected page, a supervisor-only page, a limit; read, write, read-modify-write, TAS, CAS, MOVES, misaligned accesses across a page boundary; faults on instruction fetches (frames whole); RTE with the frame as it is, after repairing the descriptor, and without emptying the translation cache; the rows of the study's 4.6.1 with a handler that completes the access in the frame and leaves the page invalid; trace; what the data cache shows |
| Z | 9 | Times, for information: E-clock ticks around 1,000 turns of PTEST, PFLUSHA, PLOAD over three short, three long and four levels, an access with and without a translation cache entry, PMOVE to TC |

The nine open points of the study's 2.4.1 are named in the lines ("open 1" to "open 9"). **Open point 5 turned
out to be no question:** the page size is at most 15 bits and the initial shift at most 15, so with TIB zero
the sum rule already needs TIA to be at least 2; TIA 0, or TIA 1 with TIB 0, cannot be reached without the sum
failing first. R48 asks the nearest thing that can be asked (a zero field between two others).

**The expected values are a model of the search written from the study's 2.4.1** (the manual's 9.5), in
`main.c`. They are the manual as this project reads it, not facts about the chip: a DIFF on the real chip is
what the probe is for.

## Runs in WinUAE (a black box; not the reference)

The owner's WinUAE port (`~/Devel/winuae-alice/build-cosim/winuae`) with a 68030, a 68882 and its 68030 MMU
emulation, with the owner's Kickstart files used by path. The emulator's source was not read. These runs show
that the probe reaches `END`; what the emulator answers is not evidence about the chip.

| Machine as configured in the emulator | Kickstart file (in `~/Documents/FS-UAE/Kickstarts/`) | Result |
|---|---|---|
| A1200 (AGA), 68030 with MMU, 68882; three times | `amiga-os-310-a1200.rom` | both runs END, 697 lines each |
| A500+ (ECS), 68030 with MMU | `amiga-os-204.rom` | both runs END |
| A600 (ECS), 68030 with MMU | `amiga-os-205.rom` | both runs END |
| A3000 (ECS), 68030 with MMU | `amiga-os-310-a3000.rom` | both runs END. This ROM leaves TT0 = `$04038207` and TT1 = `$403F8107`; they are back after the run |
| A500+ (ECS), 68030 with MMU | `amiga-os-310.rom` | both runs END |
| A1200, `mmuprobe off`, then a full run | `amiga-os-310-a1200.rom` | END, 479 lines, 77 cases not run; the full run after it END |
| A1200, 68020 | `amiga-os-310-a1200.rom` | refuses: "needs a 68030", nothing run |
| A1200, 68030, the emulator's MMU off | `amiga-os-310-a1200.rom` | END, 639 lines (an earlier build) |

Every machine had 2 MB of chip memory and 16 MB at `$40000000`. The last build ran to END in 16 runs of 16
on the first five rows, and the two runs of a boot agree in every line but the times. In each the summary is
the same: 351 OK, 170 DIFF, 50 INFO, 0 not run, 0 lost lists.

**The emulator's floppy at eight times its speed gives disk errors by itself** ("read error" and "write error
on disk block" requesters in about one run of four). A control build that never enters supervisor state got
them too, 7 runs of 7, and at normal floppy speed there were none in 7 control runs and 16 probe runs. So
`uae.sh` runs the floppy at normal speed. The scare was still useful: the program now writes to the disk only
together with ACTION_FLUSH and keeps its text in memory in between, so that the drive is at rest while a list
runs with interrupts masked.

In the emulator 351 cases are OK, 170 DIFF and 50 INFO. The DIFFs are the emulator's: it keeps every bit
written to TC, TT0, TT1, CRP and MMUSR; its configuration exception has a frame of format `$0`; PTEST level 0
finds an entry only for function code 6 and reports I for the others (140 of the 170, all steps b and c of
group S, and group A); PBcc, PDBcc, PScc and PTRAPcc in user state take vector 11; PFLUSHR and a command word
`$E000` do not trap; one early termination descriptor gets its U bit although its limit fails. Its table
search itself (PTEST level 7, the descriptor address, U and M, what a read returns) agrees with the model in
all four descriptor mixes. With its MMU switched off the emulator does not behave as a 68EC030 (it accepts the
MMU instructions and does nothing), so that run says nothing about a machine without an MMU. With E clear
(`mmuprobe off`) its searches do not follow TC's fields at all, so that mode's 240 DIFFs are the emulator's
too; what the chip does with E clear is open point 9.

(Added on 20 December 2026, after the chip's run. Two things in the paragraph above are wrong. Vector 11 for
PBcc, PDBcc, PScc and PTRAPcc in user state is what the chip does too: that was the model's mistake, not the
emulator's. And "its table search agrees with the model" covers two places where the model itself is not the
chip: the used bit of a table descriptor whose limit refuses, and M for a root of type "page". The comparison
case by case is section 9 of `docs/spec/mmu-chip.md`.)

## One fault found on the way, worth knowing

The first versions crashed the emulated machine with "Program failed (error #80000006)" after a few cases. It
was not the MMU: gcc gave one function a frame pointer in A6 although `-fomit-frame-pointer` was set, and the
library calls, written as inline assembly with the library's base in A6, destroyed it. Library calls now go
through `libcall()` in `harness.s`, which saves A6. **`tools/fpu/probe/main.c` has its library calls written
the same inline way**; it ran on the real machine, but the hazard is there if it is ever changed. **Decided by
the owner on 20 December 2026 (O-46):** the 68882 probe gets `libcall()` the next time it is touched or built;
not now.

## What comes back, and what to do with it

`run1/mmuprobe.txt` and `run2/mmuprobe.txt` from the owner's machine. The two should agree but for the Z lines.
Every DIFF and INFO line is then an entry for the reference model of the MMU (the study's 7.3) and settles an
open point of 2.4.1 or a row of 4.6.1. `SUMMARY` counts them; "lost lists" should be 0.

## What came back (20 December 2026)

Both runs reached END on the owner's A1200: 543 OK, 17 DIFF, 11 INFO, nothing skipped, no list lost. The files
are in `tests/mmu/chip/`, the analysis in `docs/spec/mmu-chip.md`. **This program was not changed or built
again afterwards**, so the disk and these sources still agree. What the next build must change:

| Where | What is wrong or missing |
|---|---|
| `group_x`: the expectation for user state | **The model's mistake.** PBcc, PDBcc, PScc and PTRAPcc (`$F080`, `$F048`, `$F050`, `$F07C`) take vector 11 in user state on the chip, not vector 8. The privilege violation belongs to the general form of the first word (bits 8 to 6 zero) and to the save and restore forms, the latter for every coprocessor number (`$F568`) |
| `model()`: a table descriptor with a limit | The chip checks a long descriptor's limit against the next index **before** it writes that descriptor's used bit; the model writes the bit first (the manual's flowchart) |
| `model()`: a root of type "page" | The chip reports M set (PTEST level 7 and level 0); the model has 0, and presented a guess as an expectation |
| `rw64` for R21 | CRP and SRP keep all 64 bits on the chip; the expectation masks the "not alterable" bits |
| `f_show` for the frames | Only the number of exceptions is compared. The special status word, the format and the stacked PC of each kind of fault are now known and should be expectations |
| `flush()` | Run 2's file lost seven disk sectors below the file system (and the 68882 probe lost 170 bytes two days before). Both ran from WebFloppy, a floppy emulator, not a drive (O-47), so the emulator is the likely place; not proven. Keep the whole text and write it a second time at the end under another name, put a checksum on each line, and wait a moment after ACTION_FLUSH before the next list masks the interrupts |
| `uae.sh` | With no third argument `shift 3` fails and the name and the ROM path are added to the configuration as two junk lines; and 6,000 frames are not enough for both runs (40,000 are) |
| The comment in the result file | "open 9" is used for PTEST's levels and N, and this README's table says "open point 8" for them and "open point 9" for the searches with E clear. The study's numbers are: 8, does PTEST write U or M; 9, what N holds |

The questions a second probe would ask are in `docs/spec/mmu-chip.md` section 10. **Decided by the owner on
20 December 2026 (O-48): it is not built now**, but together with the MMU specification (step 4 of the study's
8.2); the target programs (MuScan, MuForce, WHDLoad) are run on the owner's A1200 first. And where the chip
differs from the manual (the first four rows of the table above), **the core follows the chip (O-49)**, so the
next build's model is corrected to the chip in all four.

## Files

| File | What |
|---|---|
| `main.c` | AmigaOS glue, the operations, the tables, the model of the search, the cases |
| `harness.s` | `libcall()`, `sv_run()`: the supervisor part, the exception handlers and their policies, the restore |
| `probe.h` | the operation record shared by the two |
| `Makefile`, `startup-sequence` | the program and the floppy (it runs the program twice, in `run1` and `run2`) |
| `uae.sh` | a run in the emulator |
| `../../fpu/probe/mkhunk.py` | makes the AmigaOS load file (shared with the 68882 probe) |
