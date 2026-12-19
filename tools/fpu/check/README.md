# fpucheck: is the FPU there, and right?

A short program for the owner's Amiga with the new core (step 4 of "A7, step by step" in `docs/PLAN.md`), written
on 19 December 2026. It is not the probe (`../probe/`), which asked a real 68882 what the manuals leave open: this
one takes some of that chip's answers and checks this FPU against them, on the board.

What it does, in a few seconds, on the screen and into `fpucheck.txt`:

1. exec's AttnFlags: the processor and the FPU that Kickstart found.
2. One FNOP. Everything runs with the task's `tc_TrapCode` set, so without an FPU the line-F exception is caught and
   reported, and the program ends in order.
3. FSAVE (inside exec's `Supervisor()`): the frame must begin with `$1F38`, as the chip's idle frame does.
4. 111 cases from `tests/fpu/chip/unit.vec`, chosen by `mkcheck.py`, none with an exception enabled:
   - 61 that leave a result in FP0 and 14 stores to memory (vector kind X): the chip's bits and FPSR exactly;
   - 36 transcendental functions (kind T): FPSR as the chip's, and the value exactly as the FPU unit gives it in
     simulation (`mkcheck.py` asks the unit's bench). The distance to the chip's own value is printed: 0 to 67
     units of the last place in these cases. The owner's rule for these functions is the 68882's documented error,
     not the chip's bits (`docs/FPU_SPEC.md` F-22); on the board the RTL must simply give what it gives in simulation.
5. The probe's ten timing loops, byte for byte (the Makefile compares them), by timer.device's `ReadEClock()`:
   Kickstart 2.0 or later. Simulated for the whole design at 12x from fast RAM (`tb/fpu/chiptime.sh`), clocks a
   turn: the loop alone 5, FMOVE 14, FADD 20, FMUL 23, FDIV 85, FSQRT 84, FSIN 270, FETOX 249, the packed store
   2,588, a double from memory 27. An E-clock tick is 120 system clocks at 12x.

It uses exec, dos and timer.device only, no C library, and nothing that Kickstart 1.3 lacks (but the times).

| File | What |
|---|---|
| `mkcheck.py` | chooses the cases; writes `cases.s` (stubs and table) and `cases.exp` |
| `check.s` | start-up, the routine that runs a case, FNOP, FSAVE, the trap catcher, the timing loops |
| `main.c` | the Amiga side: compares and prints |
| `bare.s`, `cmp.py` | the same cases and the same routine without an Amiga, on the core's bench (`tb/tb_core.cpp -x`) |
| `simcheck.py` | the whole program on the probe's pretend Amiga (`../probe/sim.py`: Musashi and the reference model) |
| `loops.py` | the timing loops against the probe's |
| `startup-sequence` | the floppy's: the program's name and nothing else, so that it needs no command of Kickstart 2 |

    make                    build/check/fpucheck
    make cases              choose the cases again (after tb/fpu/run.sh has built the unit's bench)
    make test PY=<python with mpmath>     the cases on the RTL with 0 and 3 wait states; three runs on the pretend Amiga
    make adf                build/check/fpucheck.adf (xdftool; the old file system, for Kickstart 1.3)

Results on 19 December 2026: the cases on the core with the FPU, 111 of 111 right at 0 and at 3 wait states; on the
pretend Amiga 111 of 111 and FSAVE right, the run without an FPU says so, a run with an FPU that exec did not report
runs the cases all the same; in WinUAE (a black box) under Kickstart 1.3, 2.04 and 3.1, with and without an FPU, the
floppy starts, the program reaches END and its file is on the disk. WinUAE's FPU is not a 68882 to the last bit:
96 of the 111 cases are reported wrong there, which is the check's must-fail run.
