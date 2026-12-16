# fpuprobe: questions for a real MC68882

This program asks the 68882 on the owner's A1200 accelerator what Motorola's manuals leave open. Our FPU is
being built from a specification (`docs/FPU_SPEC.md`), and some of its points are only sensible guesses. The
program runs about 900 small cases, compares each with what the specification expects, and writes a text file.

## What to do

1. The program is `build/probe/fpuprobe` (about 260 KB; `make` in this directory builds it). Copy it to the
   A1200, by CF card, floppy disk or network, into any drawer you can write to.
2. Close other programs, above all ones that use the FPU.
3. Open a Shell and type:

       cd <the drawer>
       protect fpuprobe +e
       fpuprobe

   It prints a short summary at the end. It needs Kickstart 2.04 or later, a 68020 or 68030 and a 68882; on
   anything else it says so and stops. It uses only exec and dos. Start it from the Shell: it has no icon.
4. Return the file **`fpuprobe.txt`**, which it writes next to itself (or in `RAM:` if it cannot: copy it
   before you switch off). Please also say which accelerator it is, and what is printed on the 68882 (the mask
   and the speed).
5. Run it a second time, from a copy in another drawer so that the first file stays, and return that file too. The
   verdicts should be the same; if not, that matters. (The raw contents of the state frames in group A may differ.)

**Or start from the floppy disk `fpuprobe.adf`** (`make adf` builds it). Its startup-sequence runs `run1/fpuprobe` and
then `run2/fpuprobe`, each writing `fpuprobe.txt` in its own drawer. The disk must not be write-protected. Wait for
"Done." on the screen, then return both `run1/fpuprobe.txt` and `run2/fpuprobe.txt`. On a real floppy drive
each run takes about 4 minutes, so about 9 in all (measured in an emulator at the speed of a real drive).

**A complete file ends with the line `END`.** Please return the file even if it does not.

Differences are not faults of your machine. They are what we want to learn.

## What it does to the machine

Each case runs by itself for a moment in which interrupts are masked and the processor uses a vector table of the
program's own (through the VBR; the system's vectors are not written to). Whatever exception a case causes, it comes
back to the program, which notes it, resets the FPU and goes on with the next case. After each case the VBR, the
stack pointers and the status register are as they were, and at the end the FPU is too. The program writes nothing but its
text file.

What it cannot catch is a processor that stops altogether. If the machine should hang, reset it, and return the part
of the file that exists: every result goes to the file system at once, and to the disk itself at least every 16 cases.
The case that hung is then among the next 16 or so after the last line.

## The file

One line for each case: its name, the point of the specification it tests (F-..), what the chip gave, what we
expected where that differs, and a verdict: `OK`, `DIFF`, `NEAR n` (a transcendental function or packed
decimal, n units in the last place of extended precision away, up to 2,048), or `INFO` (the manual promises
nothing, we only want to know).

A case that ended in an exception nobody expected shows `TRAP vector n, PC ...` in place of a result: the vector number
(11 is line F), the stacked PC, and the format of the stack frame. `stub+$00` is the case's own first instruction;
`program+$...` is an address in the program, to look up in `fpuprobe.elf`. The SUMMARY line counts these as `traps`; they
are in `diff` or `info` as well.

| group | about |
|---|---|
| A | FSAVE frames in all states, how long a pending exception stays, foreign frames, registers after a null FRESTORE |
| B | what the 19 undocumented "redundant" instruction codes do |
| C | all 128 offsets of the constant ROM, and how constants are rounded |
| D | NaNs, the quotient byte, range limits, denormals, FSGLMUL and FSGLDIV, FSCALE, integer stores |
| H | packed decimal in and out, the k-factor |
| E, F | results and flags with exceptions enabled; which trap is taken; what the state frame shows |
| G | the transcendental functions, the signs of FATANH at +1 and -1 |

## For the developer

- `mkprobes.py` writes `probes.s`, where each case stands with its expected result. The expected results come
  from `../fpu_model.py`, which was written from the specification alone: they are not facts about the chip.
- `harness.s` starts the program and runs the cases; `main.c` compares and writes; `mkhunk.py` makes the Amiga
  load file.
- `make test PY=<python with mpmath>` runs the finished program on a pretend Amiga: Musashi executes the
  integer instructions, our own model the FPU's. With the model as it is, no difference may appear; with seven
  broken ones, each must be noticed. Two of those trap: `trap` gives 64 cases in user state each unexpected
  vector in turn (2 to 11, 13, 14, 48 to 54), `nofpu` gives line F for every FPU instruction. The program must reach END
  with every case in the file, and the vectors, VBR, SR, stacks and registers as before.
- `make adf` writes `build/probe/fpuprobe.adf`, with `startup-sequence`; it needs xdftool (amitools).
