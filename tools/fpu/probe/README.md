# fpuprobe: questions for a real MC68882

This program asks the 68882 on the owner's A1200 accelerator what Motorola's manuals leave open. Our FPU is
being built from a specification (`docs/FPU_SPEC.md`), and some of its points are only sensible guesses. The
program runs about 900 small cases, compares each with what the specification expects, and writes a text file.

## What to do

1. The program is `build/probe/fpuprobe` (about 240 KB; `make` in this directory builds it). Copy it to the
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
5. Run it a second time and return that file too. The two should be the same; if not, that matters.

Differences are not faults of your machine. They are what we want to learn.

## What it does to the machine

Most cases are ordinary FPU instructions. For the exception cases it enters supervisor state, masks interrupts
and points ten exception vectors at itself for a moment, then puts everything back. It writes nothing but its
text file. If the machine should hang or show a guru, reset it, and return the part of the file that exists: it
is written in pieces as the program goes.

## The file

One line for each case: its name, the point of the specification it tests (F-..), what the chip gave, what we
expected where that differs, and a verdict: `OK`, `DIFF`, `NEAR n` (a transcendental function or packed
decimal, n units in the last place of extended precision away, up to 2,048), or `INFO` (the manual promises
nothing, we only want to know).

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
  integer instructions, our own model the FPU's. With the model as it is, no difference may appear; with five
  broken models, each must be noticed.
