# How the FPU will be tested

Session A10, part 1 (16 December 2026), written as a plan. Section 6 says what exists since part 4.
What was tried out is said to be so. The specification is `docs/FPU_SPEC.md` (decisions
F-1 to F-34).

## 1. Who is the judge

| What | Judge | Why |
|---|---|---|
| FADD, FSUB, FMUL, FDIV, FSQRT, FINT, FMOD, FREM, the conversions and all moves, in every mode and precision | **our own reference model** in Python with exact integers, written from `FPU_SPEC.md` | IEEE defines each result exactly, so no emulator is needed, and it knows this specification's exponent range and flags |
| Transcendental functions | mpmath at 300 bits, with a tolerance | only an error bound is specified (F-22) |
| Packed decimal | exact integers, with the manual's bound, and correct rounding as the aim | F-20 |
| Exceptions, stack frames, FSAVE and FRESTORE | directed programs, expected logs made from the specification by hand | no oracle covers them |
| Everything, as an independent second opinion | WinUAE's cputest data | not written by us |

The order of trust when two disagree: the manual, then the decisions F-n, then the data. Every
difference is judged on its own and written down, as for the integer core: our error, an undefined
point (then the decision is looked at again), or the data's error.

**The weak spot:** model and RTL come from the same specification, so a
misreading would pass. Against that: the model is written by a session (or worker) that does
not write the RTL, and WinUAE's data is run on the model too, before there is any RTL.

## 2. WinUAE's cputest

Used as for the integer core: the generator outside this repository, its data read by our own
bench (`tests/WINUAE.md`), no WinUAE code here. The FPU sets were not generated in December.

**Tried in this session:** the generator built on this Mac makes all five FPU sets with `fpu=68882`, in less than
half a minute each. The data went to a temporary directory and was not kept, nor looked into.

| Set | Instructions | Tests | Size | What it leaves out, by its settings |
|---|---|---|---|---|
| FBASIC | FMOVE, FABS, FNEG, FINT, FINTRZ, FADD, FSUB, FMUL, FDIV, FSQRT, FSGLMUL, FSGLDIV, FCMP, FTST in B to X | 1,353,200 | 25 MB | arithmetic exceptions, denormals, unnormals |
| FCPX | the transcendentals, FMOD, FREM, FSCALE, FGETEXP, FGETMAN. **FLOG2 is not in the preset** | 852,836 | 18 MB | the same |
| FINT | FMOVECR, FMOVEM, moves of control registers, FBcc, FDBcc, FScc, FTRAPcc | 1,877,120 | 41 MB | |
| FPACK | FBASIC's instructions with packed operands | 81,756 | 3.6 MB | exceptions |
| FILLG | illegal and undefined command words | 153,324 | 9.3 MB | only the line-F trap is looked at |

Its documentation says that FSAVE and FRESTORE are not covered and that the FPU support is not complete. By its settings
the sets can be made with unnormals and with narrower exponent ranges, so variants with
denormals, unnormals and the exceptions enabled are worth trying.

**Work needed:** the reader `tb/tb_wuae.cpp` does not know the FPU's items of the format (FP registers, FPCR, FPSR,
FPIAR). Their layout has to be learned from the runner's source as documentation, as was done for the integer part;
the files that hold its floating-point *arithmetic* must not be opened.

**How a difference is judged:**

| Where | Rule |
|---|---|
| FBASIC | bit for bit, result and FPSR. The expected values come from an emulator, not a chip, so a difference is checked with the model first |
| FCPX, transcendentals | the result within 64 units of extended (the manual's typical error) of the data **and** within 1 unit of mpmath; INEX2 not compared; the other bits exact |
| FCPX, the rest | bit for bit, the quotient byte too, but for the cases of F-13 |
| FINT | bit for bit; FMOVECR offsets outside the table are left out (F-24) |
| FPACK | results within the manual's bound; the last digit is reported, not failed |
| FILLG | vector, frame and stacked PC, and that nothing changed. The redundant codes (F-4) are listed by themselves; the 68040's FS and FD instructions must trap |

## 3. Musashi

**Tried in this session, as a black box** (Musashi 313ebf1, through a copy of `tools/oracle/musashi_prog.c` with another processor
chosen; its FPU source was not read):

| Tried | Result |
|---|---|
| as a 68020 (the type this project uses) and a 68030 | no FPU result: a line-F trap. **Musashi has no 68020 with a 68882** |
| as a 68040: FADD, FSUB, FMUL, FDIV, extended, all four rounding modes | 400 of 400 random cases equal exact arithmetic |
| FSQRT, FABS, FNEG, FINT, FMOVE.X, FMOVECR pi and e | right in the one or two cases tried |
| rounding precision single and double | **ignored**: the result is extended |
| FPSR exception bytes | **never set**: inexact, overflow, divide by zero, operand error all read 0 |
| FMOD | gives FREM's result |
| FSIN, FCOS, FSINCOS | 680 to 1,270 units of extended away: computed in double |
| FTAN, the arc and hyperbolic functions, the exponentials, the logarithms, FSCALE, FGETMAN | stops: not implemented |
| FMOVECR 10^4096 | 6,800 units away |
| packed output and FSAVE to an absolute address | stops: not implemented |
| FPIAR | 0 after an instruction without enabled traps: as F-10, but that does not show that it is ever loaded |

So it is trustworthy for **the four basic operations in extended precision and the normal range**, and there exact
integers do the same job. It is not part of the plan beyond a check of the reference model itself. Integer programs
that run FP code are not compared with it.

## 4. What neither covers: our own tests

| # | Test | How | Passes when |
|---|---|---|---|
| T-1 | **Directed rounding.** Basic operations in 4 modes x 3 precisions: exact ties, one bit above and below a tie, carry out of the mantissa, results that cancel to 1 bit or to zero, sticky from the last bit only, exponents far apart | generated with the model's help, so that each case is reached on purpose; a count per case | 0 differences in result and FPSR; every case hit |
| T-2 | **Random operations**, 10 million or more, exponents chosen to meet | model | 0 differences |
| T-3 | **Edges of the range:** overflow, underflow, denormals in and out, unnormals, the weight of exponent 0, per precision | model | 0 differences |
| T-4 | **Special operands:** every pair of zero, finite, denormal, infinity, quiet and signalling NaN, for every instruction | the tables of `spec/fpu-instr.md`, entered by hand, not made by the model | 0 differences |
| T-5 | **Divide and square root:** the hardest cases for the digit choice (divisors at the edges of the table's entries, quotients next to a tie), and a proof of the digit's bound | `tools/fpu/method_model.py` grown to the RTL's word lengths | 0 differences; the bound written down |
| T-6 | **Transcendental error:** at least 1 million arguments a function: random over all exponents, near the zeros and poles, at table borders, near 1 (logarithms, arc functions), near multiples of pi/2 | mpmath | worst error 1 unit of extended or less by design; **the requirement is 2,048**, one unit of double. The worst and the mean go into the log |
| T-7 | Monotonic at table borders; sin^2 + cos^2; FSINCOS equals FSIN and FCOS | | reported |
| T-8 | **Packed decimal:** in, random digits over all exponents; out, every static and dynamic k from -64 to 63; there and back for doubles with 17 digits; digits above 9; exponents of 4 digits | exact integers | the manual's bound always; a double comes back unchanged; the share of correctly rounded results reported |
| T-9 | **FPSR and FPIAR:** exception byte against accrued byte, quotient byte, all 32 predicates against all 16 condition codes, BSUN | tables of the specification | all 512 predicate cases, all accrual cases |
| T-10 | **Exceptions:** each of the eight alone, every pair with two enabled (the vector), report at the next instruction, the instructions that do not report, FMOVE to memory with frame `$9` and its RTE, a handler as the manual asks, and one that does only RTE (it must loop) | directed program, log by hand, as `tests/directed/berr.s` | log equal |
| T-11 | **State frames:** null after reset, after one instruction, idle with and without an exception, restore to another state, wrong format words, the detection routine (a 68882 must come out) | directed program | log equal |
| T-12 | **Faults and restarts:** a bus error on every operand access of every form, FMOVEM and FSAVE included; the repeated instruction must end as if there had been no fault | the bench's fault device | equal to the run without fault |
| T-13 | Interrupts and trace at every boundary of an FP program; the longest latency | random IPL | results unchanged; latency in the log |
| T-14 | **Decode:** all 65,536 command words x the EA classes, the 512 first words, against the counts of `spec/fpu-encoding.md` A.9. **Built (A10, part 4):** `tb/fpu/decode.py` and `decode.sh`, 65,536 command words with 13 kinds of EA and the 512 first words | table made from the specification | 0 differences |
| T-15 | Wait states 0 to 3 on both ports, in all of the above | | the same results |
| T-16 | Real programs: compiled C with `-m68882`, a matrix and an FFT program, against the same source run on this Mac in double | | within double rounding; clocks in the log |
| T-17 | On the board, after A10: SysInfo, AIBB's FPU tests and a program that prints the open points of `FPU_SPEC.md` section 6 | the owner | |

**The integer core must not change:** its reference, the opcode map, the directed logs, the eight integer sets and `make -C tb adapter` run as
before after every step. Only line-F words with coprocessor number 1 may differ.

## 5. Order

1. The reference model, checked against T-4's hand-made tables, exact integers, and Musashi where it is right.
2. The reader for the FPU sets; the sets run **on the model**. Differences are judged now, before there is RTL.
3. The RTL step by step, each step with its tests: moves and formats (T-3, T-9, T-14), basic operations (T-1, T-2, T-5),
   exceptions and state frames (T-10 to T-13), packed decimal (T-8), transcendentals (T-6, T-7).
4. Everything together with the integer regressions; size and timing on 16 seeds.

mpmath is general mathematical software, installed outside the repository (`tools/fpu/method_model.py` says how).

## 6. What exists (after session A10, part 4)

| Test | Where | Remark |
|---|---|---|
| T-1 to T-5 | `tb/fpu/run.sh`, `gen_vec.py`; must fail: `broken.sh` | the unit against `tools/fpu/fpu_model.py` |
| T-6, T-7 | `tb/fpu/trans.sh`, `gen_trans.py`; must fail: `broken_trans.sh`; `tools/ucode/fpmacro.py test` for the error in units | 10,000 to 50,000 arguments a function, not a million; T-7 is not built by itself: every result is held against the true value to one unit, which bounds both |
| T-8 | `tb/fpu/pack.sh`, `gen_pack.py`; must fail: `broken_pack.sh` | |
| T-9 to T-13, T-15 | `tb/fpu/core.sh`, `gen_core.py`; must fail: `broken_core.sh` | random programs on the core: plain, bus errors, interrupts, user state, trace; waits 0 and 3 |
| T-14 | `tb/fpu/decode.sh`, `decode.py` | all command words with 13 kinds of EA |
| WinUAE's sets | `make -C tb wuae-fpu`, `tests/WINUAE.md` | every difference judged |
| **The chip** | `tb/fpu/chip.sh`, `chip.py`, `chip_core.py`; vectors in `tests/fpu/chip/` | **what a real MC68882 answered** (18 December 2026): 1,233 vectors on the unit (686 bit for bit, 512 transcendental within the documented error, 35 packed decimal inwards) and 73 values on the core. On the RTL of that day 158 and 21 fail: it was built before the chip had answered. The half of T-17 that prints the open points is done by this; SysInfo and AIBB are not |
| T-16, T-17 | not built | compiled C; the board |
