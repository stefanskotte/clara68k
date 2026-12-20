# fpuprobe: questions for a real MC68882

This program asks the 68882 on the owner's A1200 accelerator what Motorola's manuals leave open. Our FPU was
built from a specification (`docs/FPU_SPEC.md`), and some of its points are only sensible guesses. The
program runs about 1,400 small cases, compares each with what the specification expects, and writes a text
file. Since 18 December 2026 (version 3) one run asks everything that is still open; the list is in `docs/LOG.md`
of that day.

**It ran on 18 December 2026** on the owner's A1200 (68030 and MC68882), twice, to the end. The accelerator is
a Blizzard 1230 MkIV, its processor marked MC68030RC50C, and the disk was WebFloppy, the owner's wifi floppy
emulator in DF0, not a real drive (the owner, 20 December 2026, O-47; what is printed on the 68882 was not given). The two files are kept in
`tests/fpu/chip/`; what they show is in `docs/spec/fpu-chip.md`, and `chipvec.py` here turns them into test vectors
(`tests/fpu/chip/README.md`). The "expected" values in `mkprobes.py` are still those of the specification **before**
that run, so that the kept files and this program stay one thing; they are no longer what is specified.

Since 19 December 2026 the reference model (`tools/fpu/fpu_model.py`) and the FPU do what the chip did. `make test` here
runs the program against that model as a pretend 68882, so it now reports as differences what the chip's run reported
(and `sim.py`, the pretend machine around the model, still has the old rules for who reports a pending exception and for
the state frames): it is **out of date** until the program is made again for another run on a chip. What checks the FPU
against the chip is `tb/fpu/chip.sh`, with the vectors made from the kept files.

## What to do: the floppy disk

The disk image is `fpuprobe3.adf` (`make adf` builds it as `build/probe/fpuprobe.adf`). It starts by itself.

1. Put the image on the floppy emulator (or write it to a real disk). **It must not be write-protected**: the
   results go onto it.
2. Start the A1200 from it, with the accelerator and its 68882 fitted. Nothing else needs to be done.
3. Wait for the line **"Done. Results in run1/fpuprobe.txt and run2/fpuprobe.txt"**. The program runs twice. Each
   run takes about 7 minutes on a real disk drive (7 and 6.5 measured in an emulator at a real drive's speed), so
   about 15 minutes from switching on. For most of that time only the drive shows that something happens. A
   floppy emulator may be faster.
4. Return the disk image, or the two files `run1/fpuprobe.txt` and `run2/fpuprobe.txt` (about 200 KB each).
   Please also say which accelerator it is, and what is printed on the 68882 (the mask and the speed).

**A complete file ends with the line `END`.** Please return the files even if they do not. If the machine should
hang or show a Software Failure, reset it and return what is on the disk all the same: every result is written to
the file at once, and to the disk itself at least every 16 cases, so little is lost and we see where it stopped.

Differences are not faults of your machine. They are what we want to learn.

## Or: from a Shell

The program alone is `build/probe/fpuprobe` (about 380 KB). Copy it to the A1200, then:

    cd <a drawer you can write to>
    protect <where it is>/fpuprobe +e
    <where it is>/fpuprobe

It writes **`fpuprobe.txt` in the current drawer** (or in `RAM:` if it cannot: copy it before you switch off),
and prints a short summary. For the second run, `cd` to another drawer, so that the first file stays. It needs
Kickstart 2.04 or later, a 68020 or 68030 and a 68882; on anything else it says so and stops. It uses only exec,
dos and, for the times at the end, timer.device. Close other programs first, above all ones that use the FPU.

## What it does to the machine

Each case runs by itself for a moment in which interrupts are masked and the processor uses a vector table of the
program's own (through the VBR; the system's vectors are not written to). Whatever exception a case causes, it comes
back to the program, which notes it, resets the FPU and goes on with the next case. After each case the VBR, the
stack pointers and the status register are as they were, and at the end the FPU is too. The program writes nothing but its
text file.

The times at the end are measured in the ordinary way, in user state with interrupts and multitasking on. For those few
seconds the program's own task has a trap handler (exec's `tc_TrapCode`), so that even there an exception ends one
measurement and not the program. No hardware register is written: the clock is read through timer.device.

What it cannot catch is a processor that stops altogether. Then the case that hung is among the next 16 or so after the
last line of the file.

What it leaves alone, because it is not safe on a running Amiga: the RESET instruction (does it reset the FPU?), bus
errors inside an FPU instruction, and FRESTORE of a busy frame that the chip did not write itself.

## The file

One line for each case: its name, the point of the specification it tests (F-.., or `chk` for a point the manual
does settle), what the chip gave, what we expected where that differs, and a verdict: `OK`, `DIFF`, `NEAR n` (a
transcendental function or packed decimal, n units in the last place of extended precision away, up to 2,048), or
`INFO` (the manual promises nothing, we only want to know).

A case that took a floating-point exception shows the frame's format and vector offset (`VEC=90D0`: frame `$9`,
vector 52), where it was taken (`AT=next`: by the FNOP behind the case), for a frame `$9` the rest of the stack frame,
and below the line the whole state frame that the handler's FSAVE gave.

A case that ended in an exception nobody expected shows `TRAP vector n, PC ...` in place of a result: the vector number
(11 is line F), the stacked PC, and the format of the stack frame. `stub+$00` is the case's own first instruction;
`program+$...` is an address in the program, to look up in `fpuprobe.elf`. The SUMMARY line counts these as `traps`; they
are in `diff` or `info` as well.

| group | about |
|---|---|
| A00 to A08, A40 to A46 | FSAVE frames: after a null FRESTORE, after each kind of instruction, with an exception pending; what FSAVE and FRESTORE do to a pending exception; the registers after a null FRESTORE |
| A10 to A18 | FSAVE straight behind a long instruction (a busy frame, mid-instruction), FRESTORE of it, the result; once with an exception on its way |
| A20 to A23 | how long a pending exception stays, what the handler sees |
| A30 to A37 | FRESTORE of foreign format words |
| A50 to A53 | FPIAR after a line-F trap; a pending exception against a line-F trap |
| A60, A61 | a traced FMOVE to memory that takes its own exception: the order of the two |
| P00 to P15 | all 32 conditional predicates for all 16 sets of condition codes |
| B | what the 19 undocumented "redundant" instruction codes do; codes that must take line F |
| C | all 128 offsets of the constant ROM, and how constants are rounded |
| D | NaNs (also from single and double, and N after FCMP), the quotient byte, range limits and precision of every instruction, denormals, FSGLMUL and FSGLDIV, FSCALE, integer stores, the odd FMOVEM forms |
| H | packed decimal in and out, the k-factor |
| E, F | results and flags with exceptions enabled; which trap is taken, when and with which frame; the exceptional operand; BSUN; exceptions enabled or cleared after the fact |
| G | the transcendental functions at chosen points, the signs of FATANH at +1 and -1 |
| T | 304 arguments with random bits, 16 for each of the 19 transcendental functions over its range: the chip's bits, to set the core's beside them |
| Z | time for 1,000 of FMOVE, FADD, FMUL, FDIV, FSQRT, FSIN, FETOX, a packed store and a double from memory, in E-clock ticks (709,379 a second on a PAL machine), with the processor found. Information only; these lines differ from run to run |

## For the developer

- **Owed at the next change or build (the owner's decision of 20 December 2026, O-46; not done now):** `main.c`
  writes its library calls as inline assembly with the library's base in A6. The same pattern broke the MMU
  probe when gcc kept a frame pointer in A6 although `-fomit-frame-pointer` was set. Before this program is
  changed or built again, its library calls go through a routine that saves A6, as `libcall()` in
  `tools/mmu/probe/harness.s` does. The program as it ran is unchanged, and its results from the real machine
  stand.

- `mkprobes.py` writes `probes.s`, where each case stands with its expected result. The expected results come
  from `../fpu_model.py`, which was written from the specification alone: they are not facts about the chip.
- `harness.s` starts the program and runs the cases; `main.c` compares and writes; `mkhunk.py` makes the Amiga
  load file.
- `make test PY=<python with mpmath>` runs the finished program on a pretend Amiga: Musashi executes the
  integer instructions, our own model the FPU's. With the model as it is, no difference may appear; with nine
  broken ones, each must be noticed. Two of those trap: `trap` gives 64 cases in user state each unexpected
  vector in turn (2 to 11, 13, 14, 48 to 54), `nofpu` gives line F for every FPU instruction, the timing loops
  included. The program must reach END with every case in the file, and the vectors, VBR, SR, stacks and registers
  as before.
- `make adf` writes `build/probe/fpuprobe.adf`, with `startup-sequence`; it needs xdftool (amitools). The disk holds
  one copy of the program, which is started from the drawers `run1` and `run2` in turn: two copies would leave no
  room for the results. After both runs about 100 KB are free.
- **When the files are back:** `python3 results.py run1/fpuprobe.txt run2/fpuprobe.txt --vectors chip.txt` says whether
  they are complete, where the two runs disagree, how the cases of each decision F-n came out, lists every line that
  is not OK, and writes the chip's transcendental results (groups G and T) one to a line for the benches.
