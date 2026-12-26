# Carol68k: study: a deeper FPU pipeline, a faster FPU clock, overlap and two pipelines (row A17)

21 December 2026. Documents only: nothing in `rtl/` or `tb/` is changed by this study.

The owner's question, 21 December 2026: "Perfom an analysis to determine If the 882 was extended to a deeper
pipeline with a matching increased clockspeed, would it be possible to increase throughput ? Potentially even
introducing 2 pipelines in a superscallar setup - run some numbers to determine the max performance".

The standing priority holds: compatibility first. To software the FPU stays a 68882: the same results to the
bit, FPSR, FPCR, FPIAR, the exceptions and when they are taken, and the FSAVE and FRESTORE frames. Section 3.3
says for each option what software could see.

**Decided by the owner on 21 December 2026** ("I will go with recommendations on 0-50 to 0-54, lets do aibb 6.5
for benchmarking the fpu"): O-50 to O-54 are answered with the recommendations of section 8, and the
floating-point benchmark of O-55 is AIBB 6.5, run on the board. Section 9 has the answers, section 10 the
benchmark. Nothing is built now: the overlap waits until step 3 of A7 has passed on the board.

## 0. The answer in short

1. **A deeper pipeline with a faster FPU clock gains nothing here, and loses a little.** The FPU is not a
   pipeline: it is one microcoded unit that takes one instruction at a time and walks it through shared parts
   (one adder, one shifter, one multiplier row, one divider, one rounding step). Its clock is limited on a broad
   front, and its two slowest parts are loops that registers cannot split (the microcode's jump loop and the
   divider's recurrence). Splitting the other steps adds clocks to every operation, so the time of an
   instruction in ns gets longer, not shorter. Modelled on the fp load: 0.95 to 1.03 times today.
2. **The FPU's own work is the smaller part of the time.** On the fp load the core waits for the FPU in 33.0 %
   of the clocks; 56.7 % are the core's own clocks inside floating-point instructions (decode, the address
   routine, operand reads, the hand-over) and 10.4 % are integer instructions. An FPU that took no time at all
   would give 1.49 times today.
3. **The gain is in the border and in latency, in this order:** let the core go on while the FPU works and
   take out the word in which it waits (1.19 times on the fp load, modelled; a guess of 200 to 400 cells);
   shorten the add, subtract, multiply and compare sequences (to 1.35 with the first); the faster divider for
   code that divides; the flow ROM clocks of line F. Together about **1.49 times** (8.04 clocks an instruction
   where there are 11.99).
4. **Two pipelines gain little more and cost much.** 71.2 % of neighbouring floating-point instructions in the
   fp load depend on each other, and the core cannot hand instructions over faster than one every 4 clocks
   (register operands) or every 9 to 17 clocks (a double from memory). A second unit for the short operations
   gives 1.37 times where a shorter add and multiply give 1.35, for about 3,000 to 3,500 cells and 4
   multipliers. A full second FPU does not fit the block RAMs.
5. **The bound:** with an FPU that takes no time and floating-point instructions that cost the core what an
   integer instruction costs, the fp load reaches 4.72 clocks an instruction, **2.54 times today**. It stops
   there because that is the rate at which the core decodes and reads memory (4.43 on bench c).

Everything gained is in clocks of the system clock. Nothing in this study has run on the board.

## 1. Method, and what it does not show

**Measured, with the RTL as it is on `main` (90faf5b):**

- `make -C tb prof` (the profiler of `PIPELINE_STUDY.md`): the fp load, 5,039 instructions, 60,413 clocks,
  11.989 clocks an instruction, as the log has it.
- A trace of every clock, made with a throw-away change to the adapter's test bench (one line an instruction:
  the profiler's category of each clock, whether the FPU is busy, where it starts and ends). Two programs were
  traced: the fp load, and the ROM of the probe's timing loops (`fputime`, the loops `tb/fpu/chiptime.sh` runs).
  The trace's totals equal the profiler's. The change was reverted and is not in the repository.
- Place and route (`syn/fpu.sh` for the FPU alone, 4 seeds; `syn/adapter/run.sh` for the whole design with
  the FPU at 12x with the path details, seeds 1 to 4), and fifteen small circuits of the FPU's parts placed
  alone at a target of 200 MHz on 3 seeds each (section 3.2).

**Derived from the measurements:**

- A model that replays the trace (`fpmodel.py`, thrown away): every instruction keeps its own clocks and its
  FPU clocks as traced; an option changes the rules (the core goes on or waits, how many operations the FPU
  holds, how long each takes, which of the core's clocks remain). Register dependencies and the condition
  codes are followed from the instruction words. Results complete in program order. The model of "today"
  gives the traced clocks exactly, and its loops equal `FPU_ARCH.md` 10.7 (FMOVE 14.01, FADD 20.01,
  FMUL 23.01, FDIV 85.01, FSIN 270.01, the packed store 2,588).
- Cells of options that were not built are estimates, and are marked so. `FPU_ARCH.md` 10.4 found estimates
  of this kind about 30 % short.

**What this does not show:**

- **No real Amiga program.** The fp load is a small C program written for this project (a 4 x 4 matrix
  product, a polynomial, vector lengths with a square root and a division, an escape-time loop; gcc `-O2
  -m68881`, double precision). It is 89.6 % floating-point by clocks. A ray tracer, a spreadsheet or a 3D
  program has far more integer work, calls through the mathematics libraries, and data that misses the cache.
  Bench c and the other loads have no floating-point instruction at all. So every gain below is for
  floating-point-dense code, and is smaller in a real program by the share of time that program spends in FP
  instructions. That share is not known for any real program (question O-55, answered on 21 December 2026:
  AIBB 6.5 on the board, section 10; a benchmark set, so the share in an application stays unmeasured).
- **No transcendental function, no packed decimal and almost no division in the fp load** (8 FDIV, 8 FSQRT of
  3,144 line-F instructions). They are in the probe's loops only.
- The fp load has no oracle run; the model is a replay, not a build. Memory is the test bench's (reads hit in
  the caches). The unit circuits placed alone are faster than the same logic in the full design, by a factor
  measured in 3.2.

## 2. Where the time goes today

### 2.1 The fp load

| | Clocks | Share |
|---|---|---|
| All | 60,413 | 100 % |
| The core waits for the FPU and does nothing else | 19,950 | 33.0 % |
| The core's own clocks in line-F instructions | 34,321 | 56.7 % |
| Integer instructions (1,896 of them, 3.31 clocks each) | 6,285 | 10.4 % |

The FPU is busy in 30,121 clocks (49.9 %); 10,171 of them fall beside clocks of the core's own, mostly its
steps into and out of the word in which it waits.

The core's own clocks in a line-F instruction, per instruction (3,144 instructions, 10.9 each): steps of
the flow ROM 3.79; the flow's words 3.64; the first word 2.00; waiting for read data 0.75; the address
routine 0.60; the rest is small.

By class (n in the timed pass; clocks each; all numbers measured from the trace):

| Class | n | Clocks | Core, before the FPU starts | FPU busy | of which the core only waits | Core, after | Core's own |
|---|---|---|---|---|---|---|---|
| FMOVE FPm,FPn | 716 | 9.00 | 3 | 5 | 1 | 1 | 8 |
| FADD FPm,FPn | 626 | 15.04 | 3 | 11 | 7 | 1 | 8 |
| FSUB FPm,FPn | 138 | 15.04 | 3 | 11 | 7 | 1 | 8 |
| FMUL FPm,FPn | 514 | 18.03 | 3 | 14 | 10 | 1 | 8 |
| FDIV FPm,FPn | 8 | 80 | 3 | 76 | 72 | 1 | 8 |
| FSQRT FPm,FPn | 8 | 79 | 3 | 75 | 71 | 1 | 8 |
| FMOVE (mem).D,FPn | 259 | 21.90 | 15.9 | 5 | 4 | 1 | 17.9 |
| FADD (mem).D,FPn | 230 | 25.67 | 13.7 | 11 | 10 | 1 | 15.7 |
| FMUL (mem).D,FPn | 196 | 31.07 | 16.0 | 14 | 13 | 1 | 18.0 |
| FCMP (mem).D,FPn | 138 | 19.00 | 12 | 6 | 5 | 1 | 14 |
| FMOVE FPn,(mem).D | 77 | 23.00 | 3 | 8 | 5 | 12 | 18 |
| FBcc | 138 | 7.05 | | | | | 7 |
| FMOVECR | 55 | 9 | 3 | 5 | 1 | 1 | 8 |
| FMOVEM (8 registers) | 16 | 101.4 | | | | | |
| Integer | 1,896 | 3.31 | | | | | |

Two things stand out.

- **A register-to-register instruction costs the core 8 clocks of its own whatever the FPU does**: 3 before
  the FPU starts (the first word and a step of the flow), 4 beside the FPU's work (three steps of the flow ROM
  into the word that waits, and that word), 1 after. FMOVE takes 9 clocks of which the FPU's work accounts
  for 1. This hand-over is the limit on how fast instructions reach the FPU today.
- **A double from memory costs the core 12 to 16 clocks before the FPU starts** (the address routine and two
  long words). 829 of the 3,144 line-F instructions read one, and 77 write one.

### 2.2 The probe's loops (one instruction and a DBRA)

A turn of the loop in clocks; the DBRA alone is 5.02 here (the short loop mode). Measured from the trace; the
chip's column is the owner's 68030 with its 68882 at 50 MHz (`FPU_ARCH.md` 10.6), in its own 20 ns clocks.

| Loop | Turn, clocks | Turn, ns (11.75) | Chip, clocks of 20 ns | Chip, ns | This FPU against the chip |
|---|---|---|---|---|---|
| DBRA alone | 5.02 | 59 | 7.9 | 158 | 2.7 |
| FMOVE FPm,FPn | 14.01 | 165 | 26.9 | 538 | 3.3 |
| FADD | 20.01 | 235 | 42.8 | 856 | 3.6 |
| FMUL | 23.01 | 270 | 61.6 | 1,232 | 4.6 |
| FDIV | 85.01 | 999 | 93.9 | 1,878 | 1.9 |
| FSQRT | 84.01 | 987 | 94.7 | 1,894 | 1.9 |
| FSIN | 270.01 | 3,173 | 376.1 | 7,522 | 2.4 |
| FETOX | 249.01 | 2,926 | 374.2 | 7,484 | 2.6 |
| FMOVE FPn,(mem).P | 2,588 | 30,409 | 1,376.8 | 27,536 | 0.91 |
| FMOVE (mem).D,FPn | 27.01 | 317 | 46.0 | 920 | 2.9 |

The fp load has not run on the chip. An estimate from the six classes the probe timed on the chip: the 2,269
instructions of the fp load in those classes take 34,146 clocks here (401 us) and would take about 79,100
clocks of 20 ns on the chip (1,582 us): **about 3.9 times the chip today**. This is derived, not measured.

### 2.3 How the instructions follow each other

From the fp load's trace (3,145 line-F instructions, 3,144 neighbouring pairs):

- **2,239 pairs (71.2 %) are dependent**: the second needs the first's register result or its condition
  codes. 905 (28.8 %) are independent.
- Distance from an instruction to the one that made its operand: 1 instruction in 2,239 cases, 2 in 14, 3 in
  152, 5 or more in 410; none in 330.
- Integer instructions in front of a line-F instruction: none in 2,599 cases (82.6 %), 1 in 24, 2 in 100, 3 in
  194, 4 in 169, 5 or more in 59.
- If only data flow counted, the FPU's 30,121 clocks of work could be done in 1,099 (the longest chain of
  dependent operations): so the dependencies alone are not the bound. The rate at which instructions reach the
  FPU is.

The probe's loops: FADD, FMUL and FDIV to the same register depend on themselves from turn to turn; FSQRT,
FSIN and FETOX with a fixed source do not.

## 3. A faster FPU clock with a deeper pipeline

### 3.1 What limits the FPU's clock today

The FPU alone (`syn/fpu.sh`, 4 seeds): 5,206 cells, 2,154 flip-flops, 11 block RAMs, 4 multipliers; 9.20 to
9.53 ns (104.9 to 108.7 MHz). The worst path on three seeds is the rounding increment into the 65-bit result
register (about 3.8 ns of logic and 5.1 ns of routing); on the fourth it is the exponent comparison into the
macro program counter. Asking for 85, 113, 142 or 170 MHz gives the same placement: the tool does not try
harder for a higher number.

The whole design with the FPU at 12x (4 seeds, 16,353 cells): 9.83 to 10.18 ns. The worst path is in the core
on two seeds and in the FPU on two (the start of an instruction into the microcode ROM's address, 10.18 ns;
the exponent comparison into the macro program counter, 9.83 ns).

The FPU's registers by their latest arrival in the whole design (the worst of the 4 seeds; 415 groups of
registers):

| A clock of | Limit less 0.5 ns | Groups of FPU registers that arrive later |
|---|---|---|
| 12x, 85.1 MHz | 11.25 ns | 0 |
| 14x, 99.3 MHz | 9.57 ns | 3 |
| 16x, 113.5 MHz | 8.31 ns | 24 |
| 18x (1.5 times), 127.7 MHz | 7.33 ns | 70 |
| 20x, 141.9 MHz | 6.55 ns | 98 |
| 24x (2 times), 170.3 MHz | 5.37 ns | 150 |

The latest, by register: the microcode ROM's address 9.93, the macro program counter (`mpc`) 9.83, `i_m`
9.59, the rounded result (`rq`) 9.45, the exponent (`en`) 9.40, `q` 9.22, the adder's result (`r`) 9.21, the
divider's remainder path 8.90, the register file 8.78, the shifter 8.66, the leading-zero count 8.57. **There is no single slow path: the FPU is built to about 100 MHz
on a broad front.**

### 3.2 The parts alone, and how far registers can take them

Each part placed alone (3 seeds, the worst of them). "As built" is the step as the FPU has it.

| Part | As built, ns | Split further | Limit |
|---|---|---|---|
| Adder (74 bits, with the choice of operands) | 7.03 | 5.27 with the choice in a clock of its own; the sum in two halves is no better (5.46) | |
| Shifter (72 bits, 2 clocks) | 7.02 | 5.84 in 4 clocks (6.76 in 3) | |
| Leading-zero count | 6.28 | not tried | |
| Rounding (2 clocks and the write) | 6.74 | 6.21 with one clock more | |
| Multiplier row into the 90-bit sum | 6.02 | not tried | |
| Compare | 6.60 | not tried | |
| Register file (5 block RAMs) | 6.82 | 5.16 with the block RAM's own output register | 5.61 ns of it is the block RAM's clock-to-output |
| **Microcode loop** (ROM, early controls, next address) | 8.63 | 7.89 with a register behind the ROM; 7.96 with the ROM's own output register | **a loop**: word, condition, next address. A register in it adds a clock to every jump |
| **Divider** (1 bit a clock) | 8.23 | none | **a loop**: remainder, 73-bit subtraction, next remainder |

The same parts arrive later in the whole design than alone: adder 7.03 to 9.21, shifter 7.02 to 8.66,
rounding 6.74 to 9.45, microcode 8.63 to 9.93, register file 6.82 to 8.57, divider 8.23 to 8.90: a factor of
1.08 to 1.40, about 1.25 on average. So a part must reach about (period less 0.5 ns) / 1.25 alone:

| FPU clock | Period | A part alone must reach | What fits |
|---|---|---|---|
| 12x | 11.75 ns | 9.0 ns | everything (as built) |
| 14x | 10.07 ns | 7.7 ns | not the microcode loop (7.9 to 8.6), not the divider (8.2); the rest as built |
| 16x (4/3) | 8.81 ns | 6.6 ns | the adder, the shifter and the rounding only when split; block RAM output registers; the two loops do not |
| 18x (3/2) | 7.83 ns | 5.9 ns | nearly every part must be split, the leading-zero count, the compare and the multiplier's sum too; the two loops do not |
| 24x (2) | 5.88 ns | 4.3 ns | nothing. The block RAM alone needs 5.6 ns to its output |

This agrees with the timing round (row A16): the build with the FPU reaches 14x on 7 of 16 seeds.

**The two loops decide.** The microcode's jump loop and the divider's recurrence cannot be registered without
adding clocks: a registered jump loop costs a clock at every jump of every routine, and a divider at a clock
1.5 times as fast with a registered recurrence delivers a bit every two clocks, which is slower than today.
The loops could be redesigned (a divider that makes two or more bits a step is a different circuit, as
`a10-div2`; wider micro-words with fewer jumps), but that is a new FPU data path, not a deeper one.

### 3.3 An FPU clock of its own: what it would cost and give

A second clock from a PLL, in a fixed ratio to the system clock (`b64_clk`, which makes 14x and 16x from the
board's clock, uses one output of its PLL), so the crossing is synchronous: one register stage each way, the command and up to three
operand words in (about 112 bits), the result's flags and `busy` back. Each instruction pays one FPU clock in
and one out. The model, fp load:

| Option | Clocks | Against today |
|---|---|---|
| Today | 60,413 | 1.00 |
| FPU at 4/3 (16x), the same steps (not reachable: the loops) | 60,569 | 1.00 |
| FPU at 3/2 (18x), the same steps (not reachable) | 58,578 | 1.03 |
| FPU at 3/2 with the steps that 3.2 says it needs (1.25 times as many) | 63,510 | **0.95** |
| FPU at 2 with 1.7 times the steps | 63,682 | **0.95** |
| FPU at 2, the same steps (not reachable) | 52,867 | 1.14 |
| Bound: the FPU takes no time at all, the rest as built | 40,593 | 1.49 |

Per loop (a turn in system clocks): FADD 20.01 today, 21.01 at 3/2 with its steps; FMUL 23.01 and 23.01;
FDIV 85.01 and 75.01; FSIN 270.01 and 229.01; the packed store 2,588 and 2,164. So a separate clock helps
only the long operations (12 to 16 %), where the crossing is small against the work, and it makes the short
ones, which are 99 % of the fp load, slower. And the long ones have cheaper cures (the divider of `a10-div2`
gives FDIV 52.01; a routine for the packed store gives three to four times).

**Why deeper is not faster here.** A deeper pipeline raises throughput only if a new operation can enter
every clock, that is if every stage has its own hardware. This FPU shares each part between the steps of one
operation, so more stages are more clocks for the same operation. A pipeline in the real sense is the option
of section 5.

**Cost:** small in cells (the stage registers, about 300 to 500 flip-flops, and the crossing), but the FPU's
clock must then close on all 8 seeds with 0.5 ns as well, at a period where 70 or more groups of registers
miss today. **Timing risk: high. Gain: none. Not recommended.**

**What software could see:** nothing; only time.

The opposite direction is worth one sentence: it is the FPU that holds the whole design back from 14x (7 of
16 seeds with it, 16 of 16 without). A system clock of 14x would make everything 1.17 times as fast, integer
code too. That is row A16's subject, not this study's.

## 4. The core goes on while the FPU works (overlap)

A real 68882 lets the main processor go on once it has taken the command and the operand. This design waits:
the core stays in the instruction's last micro-word until the FPU ends (`FPU_ARCH.md` 10.3).

### 4.1 The rules that keep it a 68882 to software

The model's options C1 to C3 follow these rules, and so would a build:

1. An instruction that only makes a register result (FMOVE to a register, FADD, FMUL, FDIV, FSQRT, the
   functions, FCMP, FTST) ends for the core when the command and the operand are handed over.
2. **The FPU takes the next operation only when it is idle.** Until then the core waits at the hand-over of
   the next line-F instruction (its decode, address routine and operand reads may already be done).
3. **Every instruction that reads or reports state waits until the FPU is idle, then runs as today**: a move
   to memory or to a data register, a move of FPCR, FPSR or FPIAR, FBcc, FDBcc, FScc, FTRAPcc, FMOVEM, FSAVE,
   FRESTORE. So no software can read a half-finished state. FSAVE waits as it does today (it never makes a
   busy frame; the kept difference O-34 stays as it is, and no new frame is needed).
4. **With any exception enabled in FPCR the core waits as today.** A 68882 reports an enabled exception of
   one instruction before the next one; here that check is in the next instruction's first word. If the first
   instruction were still running, the check would come too early. With the enables at zero (as Amiga programs
   normally leave them) nothing can be pending, and the rule costs nothing.
5. FMOD and FREM wait as today (an interrupt may abandon them, O-32).

Under these rules results, FPSR, FPCR, FPIAR, the exceptions and their frames are what they are today.
**What software could see: time only.** An interrupt handler that starts with FSAVE waits for the operation
in flight, up to its length (FSIN 265 clocks, 3.1 us; the packed store 2,579 clocks, 30 us); today the same
wait is inside the instruction before the interrupt is taken, so the time to the handler's first useful
instruction is the same.

A real 68882 goes further (it reports through the next instruction and makes busy frames). That is not
needed for the gain measured here, and it would be new visible behaviour, so it is not proposed.

### 4.2 The gain

The profiler's count of what overlap gives if only **integer** instructions run beside the FPU: 2,046 clocks,
**3.4 %** (the earlier estimate was 4 %). The fp load has an integer instruction between two line-F
instructions in 17 % of the cases only.

The larger part is that **the next line-F instruction's own clocks** (3 for register operands, 12 to 16 with a
double from memory) run beside the FPU's work on the one before, and that the word in which the core waits is
no longer needed:

| Option (fp load) | Clocks | Clocks an instruction | Against today |
|---|---|---|---|
| Today | 60,413 | 11.989 | 1.00 |
| C1: overlap, the hand-over as built | 53,299 | 10.577 | 1.13 |
| C2: overlap, and the word that waits gone (the core's own clocks of a register operation 8 to 4) | 50,714 | 10.064 | **1.19** |
| C3: C2, and no flow ROM steps in line-F instructions | 47,598 | 9.446 | 1.27 |

In C2 a line-F instruction still waits 5.8 clocks on average for the FPU to be free: with 71 % of the pairs
dependent and one unit, the FPU's own latency is now the limit, so every clock taken out of an add or a
multiply counts (section 6).

Loops (a turn): FMOVE 14.01 to 9.01, FADD 20.01 to 14.00, FMUL 23.01 to 17.00, FCMP 15.01 to 9.01, FADD
(mem).D 33.01 to 22.01, FMUL (mem).D 36.01 to 22.01, FMOVE (mem).D 27.01 to 22.01; FDIV 85.01 to 79.00,
FSIN 270.01 to 263.00. Moves to memory and the packed store do not change (rule 3).

### 4.3 Cost and risk

- Cells: `FPU_ARCH.md` 10.6 guessed 150 to 300 for the overlap; with the 30 % such guesses were short, **200
  to 400 cells**, no block RAM, no multiplier. Not measured.
- Timing: the change is on the path that stalls the core, which the FPU already made longer (`un_bsy`), and in
  the start of an FPU instruction, which is the FPU's worst path at 12x on one seed of four (10.18 ns). **Risk:
  medium.** It can be measured before the board: a trial build and 8 seeds.
- Verification: the whole FPU regression, the WinUAE FPU sets and the probe's loops again, and new tests for
  rules 2 to 5 (an operation in flight when a store, a conditional, an FSAVE, an interrupt or a bus error
  arrives; the enables switched on while an operation runs).
- C3 (the flow ROM steps of line F) is in the core's decode and microcode, where the design's worst paths at
  12x are on two seeds of four. It needs the core's whole regression. A guess of 100 to 300 cells; risk medium
  to high. It belongs with the next change of the core's microcode (`PIPELINE_STUDY.md`).

## 5. Two pipelines

### 5.1 The limit: how fast instructions can reach the FPU

The core decodes one instruction in about 4.4 clocks on bench c. A line-F instruction is at least two words.
The core's own clocks for one instruction that loads or computes (the turn of the probe's loop with an FPU
that takes no time, less the DBRA; today's column is measured, the others are the model's):

| | Today | Word that waits gone (C2) | No flow ROM steps (C3) | As cheap as an integer instruction (bound) |
|---|---|---|---|---|
| Register operands | 8 | 4 | 3 | 3 |
| A single from memory | 13 | 12 | 9 | 6 |
| A double from memory | 18 | 17 | 13 | 9 |
| An extended from memory | 23 | 22 | 17 | 12 |

Against that the FPU's latency: FMOVE 5 clocks, FADD 11, FMUL 14, and 3 more before the next may start. So
with register operands up to three or four operations could be in flight, with memory operands hardly two.
The model never has more than two in flight on the fp load, because of the dependencies.

### 5.2 What it needs to stay a 68882

- **Dependencies:** an operation may start only when the registers it reads are not the target of an
  operation in flight (8 registers: a 3-bit compare per operation in flight), or it takes the result as it is
  made (a forwarding path, one clock in the model).
- **Completion in order:** FPSR is written by every operation: the condition codes and the exception byte are
  those of the **last** instruction, the accrued byte collects all, the quotient byte is FMOD's or FREM's.
  Results and flags must be committed in program order, so a short operation that ends before a longer, older
  one waits in a register.
- **Precise reporting:** as rule 4 of 4.1: with any exception enabled, one at a time as today. Rule 3 stands:
  everything that reads state waits until all units are idle.
- **Only the short operations** (move, add, subtract, multiply, compare, test) go to the second unit or the
  pipeline. The divider, the square root, the functions and packed decimal are sequences of many steps on the
  shared parts; a second copy of those is a second FPU.

**What software could see:** time only, if these rules hold. The risk is in proving that they hold: the
order of FPSR's updates is the kind of fault no ordinary test finds.

### 5.3 The gain

| Option (fp load) | Clocks | Clocks an instruction | Against today | A line-F instruction waits for the FPU, clocks |
|---|---|---|---|---|
| C2: overlap, one unit | 50,714 | 10.064 | 1.19 | 5.8 |
| E1: overlap and a second unit for the short operations, hand-over as built | 47,793 | 9.485 | 1.26 | |
| E2: E1 with the word that waits gone | 44,246 | 8.781 | **1.37** | 3.7 |
| E3: E2 and no flow ROM steps | 40,790 | 8.095 | 1.48 | 4.5 |
| F2: as E2, but a true pipeline for the short operations (one may start every clock) | 44,198 | 8.771 | 1.37 | |
| F3: as E3, a pipeline | 40,724 | 8.082 | 1.48 | |

A pipeline that takes an operation every clock gains nothing over two units (1.37 and 1.37): the core cannot
deliver that fast, and 71 % of the pairs must wait for the result before them anyway. Where a second unit
helps is the 29 % of independent neighbours and the operations two or three apart.

In the probe's loops an add or a multiply to the same register is a dependent chain: a second unit gains only
the 3 clocks between operations (FADD 14.00 to 12.00, FMUL 17.00 to 15.00).

**A second FPU for everything** would halve the turn of independent long operations (FSQRT 78 to 39, FSIN 263
to 132 in the model) and do nothing for dependent ones or for the fp load beyond E. It does not fit: 5,206
cells of the 7,902 left, and 11 block RAMs where 9 are free.

### 5.4 Cost and risk

A second unit for the short operations is a second adder with its operand choice (478 cells alone), shifter
(1,233), leading-zero count (183), rounding (246), compare (245) and multiplier row (316 and 4 multipliers),
2,701 cells as placed alone, and with its sequencing, the forwarding, the dependency check and the commit
register an estimated **3,000 to 3,500 cells, 4 multipliers** (12 of 28 in use then), and up to 4 block RAMs
if it has a microcode ROM of its own (51 of 56). The pipeline costs the same parts and about 800 flip-flops
more. That leaves about 4,400 to 4,900 cells of the chip. **Timing risk: high**: the register file gets a
second read path and the forwarding joins the adder's inputs, which are already among the FPU's latest
arrivals. It cannot be measured without building most of it.

## 6. Latency instead: shorter sequences for the short operations

With overlap the fp load is limited by how long an add (11 clocks) and a multiply (14) take, and by the 3
clocks before the next may start. A sensitivity run of the model, "the short operations 2 or 4 clocks
shorter" (taken out of the sequence or out of the 3 clocks between operations; which is the same to the
model):

| Option (fp load) | Clocks | Clocks an instruction | Against today |
|---|---|---|---|
| As built, 2 clocks shorter | 56,681 | 11.248 | 1.07 |
| As built, 4 clocks shorter | 52,949 | 10.508 | 1.14 |
| C2 and 2 clocks shorter | 47,736 | 9.473 | 1.27 |
| C2 and 4 clocks shorter | 44,896 | 8.910 | **1.35** |
| C2, 4 clocks shorter, the divider of `a10-div2` | 44,368 | 8.805 | 1.36 |
| C3, 4 clocks shorter, the divider of `a10-div2` | 40,508 | 8.039 | **1.49** |

**Four clocks out of the short operations give what a second unit gives (1.35 against 1.37).** How they
would be taken out is not designed. The parts alone leave no room to do two of today's steps in one clock at
12x (adder 7.0 ns and rounding 6.7 ns against 9.0 ns), so the clocks must come from doing steps side by side:
counting the leading zeros beside the addition, rounding beside the normalising shift, a second shifter so
that aligning and normalising do not share one (`FPU_ARCH.md` section 8 put a second shifter and adder at
about 1,100 cells), and the 3 clocks between operations. An estimate of **500 to 1,200 cells**, no block RAM, no multiplier; **risk medium**; a
throw-away trial would measure it. Software sees time only: the results are made by the same arithmetic.

## 7. The maximum

### 7.1 The options side by side

fp load: clocks an instruction and the factor against today; "against the chip" is the factor times the 3.9
estimated in 2.2 (an estimate on an estimate). Cells are added to today's 16,386 (7,902 left of 24,288; 47
of 56 block RAMs; 8 of 28 multipliers). "M" measured, "E" estimated.

| Option | fp load, clocks an instruction | Against today | Against the chip (E) | Cells | Multipliers, block RAMs | Timing risk at 12x (8 seeds, 0.5 ns) | Seen by software |
|---|---|---|---|---|---|---|---|
| Today | 11.989 (M) | 1.00 | 3.9 | 0 | 0, 0 | closes (worst of 16 seeds 11.15 ns, 0.60 ns) | |
| Divider of `a10-div2` | 11.884 | 1.01 | 3.9 | +1,031 (M) | 0, 0 | one seed of 8 at 11.79 ns: not by the rule yet | one FATANH last bit differs (fault to fix) |
| FPU clock 3/2, deeper steps | 12.604 | 0.95 | 3.7 | +100 to 300 (E), 300 to 500 flip-flops | 0, 0 | high: a second clock at 7.83 ns where 70 groups miss | time only |
| C1 overlap | 10.577 | 1.13 | 4.4 | +200 to 400 (E) | 0, 0 | medium | time only (rules of 4.1) |
| C2 overlap, no waiting word | 10.064 | 1.19 | 4.6 | as C1 | 0, 0 | medium | time only |
| C2 and short operations 4 clocks shorter | 8.910 | 1.35 | 5.3 | +700 to 1,600 (E) | 0, 0 | medium | time only |
| C3 (C2 and no flow ROM steps in line F) | 9.446 | 1.27 | 5.0 | +300 to 700 (E) | 0, 0 | medium to high (the core's decode) | time only |
| E2 overlap, second unit for short operations | 8.781 | 1.37 | 5.3 | +3,200 to 3,900 (E) | +4, 0 to +4 | high | time only if the order of FPSR is proven |
| F2 overlap, pipeline for short operations | 8.771 | 1.37 | 5.3 | as E2, 800 flip-flops more | +4, 0 to +4 | high | as E2 |
| C3, 4 clocks shorter, `a10-div2` | 8.039 | 1.49 | 5.8 | +1,800 to 2,900 (E, the divider's 1,031 M) | 0, 0 | medium to high | time only |
| E3 (E2 and no flow ROM steps) | 8.095 | 1.48 | 5.8 | +3,300 to 4,200 (E) | +4, 0 to +4 | high | as E2 |
| **Bound G3**: the FPU takes no time, line F as cheap as integer | 4.721 | **2.54** | 10 | not buildable | | | |

The probe's loops, a turn in clocks and in ns, and the factor against the chip's turn:

| Loop | Today | `a10-div2` | C2 | C2, 4 shorter, div2 | C3, 4 shorter, div2 | E2 | Bound G3 | Chip, ns | Best buildable against the chip |
|---|---|---|---|---|---|---|---|---|---|
| FMOVE FPm,FPn | 14.01 (165 ns) | 14.01 | 9.01 | 9.01 | 8.01 (94 ns) | 9.01 | 8.01 | 538 | 5.7 |
| FADD | 20.01 (235) | 20.01 | 14.00 | 10.01 | 10.01 (118) | 12.00 | 8.01 | 856 | 7.3 |
| FMUL | 23.01 (270) | 23.01 | 17.00 | 13.00 | 13.00 (153) | 15.00 | 8.01 | 1,232 | 8.1 |
| FDIV | 85.01 (999) | 52.01 | 79.00 | 46.00 | 46.00 (541) | 79.00 | 8.01 | 1,878 | 3.5 |
| FSQRT | 84.01 (987) | 51.01 | 78.00 | 45.00 | 45.00 (529) | 78.00 | 8.01 | 1,894 | 3.6 |
| FSIN | 270.01 (3,173) | 270.01 | 263.00 | 263.00 | 263.00 (3,090) | 263.00 | 8.01 | 7,522 | 2.4 |
| FETOX | 249.01 (2,926) | 249.01 | 242.00 | 242.00 | 242.00 (2,844) | 242.00 | 8.01 | 7,484 | 2.6 |
| FMOVE FPn,(mem).P | 2,588 (30,409) | 2,588 | 2,588 | 2,588 | 2,581 (30,327) | 2,588 | 27 | 27,536 | 0.91 |
| FMOVE (mem).D,FPn | 27.01 (317) | 27.01 | 22.01 | 22.01 | 18.01 (212) | 22.01 | 14.01 | 920 | 4.3 |
| FADD (mem).D,FPn | 33.01 (388) | 33.01 | 22.01 | 22.01 | 18.01 (212) | 22.01 | 14.01 | | |
| FMOVE FPn,(mem).D | 32.00 (376) | 32.00 | 32.00 | 32.00 | 27.00 (317) | 32.00 | 21.00 | | |

No option of this study touches the functions or the packed store: they are long sequences inside the FPU,
and only work on those sequences shortens them (`FPU_ARCH.md` 10.6, items 6 and 7).

### 7.2 The bound, and why it stops there

- **Amdahl.** The core waits for the FPU in 33.0 % of the fp load's clocks. An FPU of any depth, clock or
  number, behind today's border, cannot give more than **1.49**.
- **The border.** With overlap and the waiting word gone the FPU's time hides behind the core's own clocks,
  and an FPU that took no time would give 1.92; without the flow ROM steps of line F 2.37.
- **The issue rate and memory.** If a line-F instruction cost the core what an integer instruction costs, the
  fp load would run at 4.72 clocks an instruction, **2.54 times today**. That is the core's own rate (4.43 on
  bench c) with the operand reads of the load (a double is two long words, 2 to 3 clocks each when they hit).
  Nothing in the FPU can pass it. Beyond it is the core's pipeline, the subject of `PIPELINE_STUDY.md`.
- **Dependencies.** 71 % of neighbouring pairs depend on each other, so parallel units serve 29 % of the
  pairs; latency serves all of them. That is why the buildable best (1.49) is reached with one unit.

In time: the fp load's timed pass takes 710 us today; about 476 us with the buildable best; 280 us at the
bound. In a real program multiply the gain by the share of its time spent in floating-point instructions:
a program that spends a third of its time there gains 1.12 times from the buildable best, not 1.49.

### 7.3 What can be measured before the board runs

- **Can:** cells and timing of the overlap and of shorter sequences, by trial builds on 8 seeds; their clocks
  on the fp load and the probe's loops in simulation, exactly; that results and FPSR are unchanged, by the FPU
  regression and the WinUAE FPU sets.
- **Cannot:** the gain on real Amiga programs (no such load exists here; O-55: AIBB 6.5 on the board, section
  10); the chip's time for the fp
  load (it has not run there); behaviour with real interrupts while an operation is in flight, beyond what
  the test bench's cases cover.

## 8. Recommendation, in order

| # | Step | Gain | Cost | Risk |
|---|---|---|---|---|
| 1 | **Overlap with the waiting word gone (C2), under the rules of 4.1**, behind a build parameter so that both can be run against each other | fp load 1.19; FMOVE's turn 14 to 9, FADD 20 to 14, FMUL 23 to 17 | 200 to 400 cells (E); the FPU's whole regression and new tests | medium; a trial build on 8 seeds first |
| 2 | **Shorter add, subtract, multiply and compare** (steps side by side, the clocks between operations): a throw-away trial first, to measure the cells and the timing | with 1: 1.27 (2 clocks) to 1.35 (4 clocks) | 500 to 1,200 cells (E) | medium |
| 3 | **The divider of `a10-div2`**, when its two faults are mended (the FATANH difference, the seed at 11.79 ns) | fp load 1.01; FDIV's and FSQRT's turn 85 and 84 to 52 and 51 (46 and 45 with 1): 1.6 to 1.8 times | 1,031 cells (M) | low once it meets the rule |
| 4 | **The flow ROM steps of line F** (C3), with the next change of the core's microcode | 1.19 to 1.27 with 1; memory operands 22 to 18 clocks a turn | 100 to 300 cells (E); the core's whole regression | medium to high |
| 5 | **The packed store's own routine**, only if software that prints numbers through the FPU matters | the store 2,588 to about 650 to 850 clocks; ahead of the chip by 3 to 4 where it is 9 % behind | 100 to 150 cells (E, `FPU_ARCH.md` 10.6) | low |

Steps 1 to 4 together: about 1.49 times on the fp load, an estimated 1,800 to 2,900 cells, no block RAM, no
multiplier, leaving about 5,000 to 6,100 cells of the chip.

**Not recommended:**

- **A clock of its own for the FPU, with or without deeper steps:** 0.95 to 1.03 times, a second clock to
  close, two loops that do not split.
- **A second unit or a pipeline for the short operations:** 1.37 where step 2 gives 1.35, for three times the
  cells, 4 multipliers, a high timing risk and the hardest proof of compatibility in this study.
- **A second whole FPU:** does not fit the block RAMs, and helps only independent long operations.

**Where the unmerged work stands.** `a10-div2` is step 3: independent of the border, worth the same with and
without overlap (it shortens what no overlap can hide when FP instructions stand back to back), and the only
option here that helps code that divides. The packed store's planned change (taking its loops apart, 18 %,
66 of the 69 free macro words) is overtaken by the routine of step 5 if the store matters at all; no option
of sections 3 to 6 changes the packed store by a clock.

The decisions that belong to the owner are O-50 to O-55 in `docs/LOG.md`. They were answered on 21 December
2026 (section 9).

## 9. The owner's answers (21 December 2026)

In the owner's words: "I will go with recommendations on 0-50 to 0-54, lets do aibb 6.5 for benchmarking the
fpu". ("0-50 to 0-54" is read as O-50 to O-54.)

| # | Answered (21 December 2026) |
|---|---|
| O-50 | **The overlap is built** (step 1 of section 8: C2, the core goes on while the FPU works and the waiting word goes, under the five rules of 4.1), as the next work on the FPU, in a row of its own (row A18 of `docs/PLAN.md`), behind a build parameter, with a trial build on 8 seeds first and the FPU's whole regression after. **Not now: after step 3 of A7 has passed on the board**, like all lasting RTL |
| O-51 | **With an exception enabled in FPCR the core waits as today** (rule 4 of 4.1). The 68882's whole way (reporting through the next instruction, busy frames from FSAVE) is not built; O-34 stays as it is |
| O-52 | **Shorter add, subtract, multiply and compare: a throw-away trial only, after the overlap is in**, to measure cells and timing. Whether it is built is decided from the trial's numbers, by the owner |
| O-53 | **Not built:** a clock of its own for the FPU with or without deeper steps, a second unit for the short operations, a pipeline for them, a second FPU |
| O-54 | **`a10-div2` stays unmerged until its two faults are mended** (the FATANH last bit; the seed at 11.79 ns); then it is step 3 of section 8. **The packed store is left as it is**; if it ever matters, a routine of its own, not the taking apart of its loops |
| O-55 | **AIBB 6.5** (Amiga Intuition Based Benchmarks, version 6.5), run on the board. One program, where the recommendation asked for two or three; it is taken as the owner's choice and not asked again. Section 10 |

Steps 4 and 5 of section 8 (the flow ROM steps of line F; the packed store's own routine) had no question of
their own and stay as recommended: with the next change of the core's microcode, and only if the store matters.

## 10. The floating-point benchmark: AIBB 6.5

### 10.1 What was read, and what was run

- **O-56 is answered** (the owner, 21 December 2026: "you can download aibb 6.5, but I think it might be in the
  webfloppy library"). It was not in the owner's WebFloppy library (no title matched; checked by the
  coordinator), so it was fetched from Aminet: `https://aminet.net/util/moni/AIBB_65.lha`, **200,907 bytes,
  SHA-256 `f5d3a37b88c5faa80b0e0e3af190119d2079dfa92d2e16ede6b2f0381b5527c5`**, kept with its Aminet read-me
  in `~/Devel/m68k-docs/aibb65/` and unpacked into `unpacked/` there. Nothing of it is in this repository.
  (The entry of the same day below this one gave 200,362 bytes from Aminet's page; the file is 200,907.)
- **Read, of the archive's 14 files:** the user's manual (`AIBB_Users_Manual`, 2,128 lines, whole), the notes
  on requirements, on the comparison systems and on the 68040, the two read-me files and the distribution
  licence. Of the version notes only the changes of 6.5. **Not read:** the guide file (the manual again in
  another format, by its size and Aminet's description; not compared), the bug report form, a bulletin
  board's advertisement. The program file was run and not looked into.
- **Run** as a black box in the owner's WinUAE port (section 10.6). **An emulator's figures are not a
  reference for anything** and none is kept here.
- The licence: freely distributable, not public domain; the archive's files stay together and unchanged,
  notices may be added; not with a commercial product without the author's permission.

### 10.2 The tests, and which use the FPU (from the manual and from the program's screen)

AIBB 6.5 has **20 tests**: 12 general ones (white on its screen) and 8 floating-point ones (yellow).

| Floating-point test | What it does, by the manual | Result as shown | Functions (the manual's own scale) | Which FPU work it is here |
|---|---|---|---|---|
| FMath | the arithmetic of the integer test IMath (add, subtract, multiply, divide) on floating-point numbers, **single precision** | seconds | none | the short operations and the divider, with single operands |
| Savage | the well-known Savage test: functions nested in each other to make one value, **double precision** | seconds | heavy: almost nothing else | the functions (250 to 270 clocks each here) |
| FMatrix | the integer Matrix test's operations on matrices of **doubles** (38,400 bytes); much of it is moving data, and the numbers cannot stay in FPU registers | seconds | none | the short operations with operands from and to memory |
| Flops | a mix of operations, reported as a rate | "Scalar AIBB MFlops" (millions of operations a second) | none | add, multiply, divide |
| TranTest | functions only, in a long loop | seconds | heavy: nothing else | the functions |
| BeachBall | a shaded ball drawn on a 640 by 400 interlaced screen of 16 colours (after a program from Byte, March 1988): arithmetic, and drawing through the graphics library | seconds | light (5 to 20 %) | the short operations, beside calls of the ROM and writes to Chip RAM |
| FTrace | part of the arithmetic of a ray tracer, without a picture | seconds | light | multiply, add, divide, square root (the last two are a guess: the manual does not name the operations) |
| CplxTest | arithmetic on complex numbers, with many small moves of memory | seconds | light to moderate (up to 50 %) | the short operations, memory operands, some functions |

The manual does not say which functions Savage and TranTest call, nor the precision of the four tests where
none is given above.

The 12 general tests, which do not use the FPU: EmuTest (a small emulator of a 68000; simulated MHz),
EllipseTest, LineTest, TGTest (text) and WritePixel (graphics library calls, to Chip RAM), InstTest (a 6 KB
loop of common instructions; instructions a second; the code setting does not change it), Matrix (three 50 by
50 integer matrices), Sieve, IMath, Sort (30,000 words), Dhrystone, and MemTest (moves of 32 KB in long
words, in fast RAM when there is any; MB a second: **this is the "AIBB MemTest" of `CLAUDE.md`'s
benchmarks**).

**The two settings, per machine.** In the table at the right of AIBB's screen each machine, the host ("You")
and each of the four it is compared with, has two gadgets that step through the code types:

- processor code: **68000** (runs on any processor) or **68020** (what the manual calls 68020+ code); it
  applies to every test except InstTest;
- mathematics: **SC Math** (standard: floating point done in software), **CP Math** (FPU instructions in the
  test's own code; only offered with an FPU), and on a 68040 a third one with the functions built from the
  68040's own instructions. It applies to the eight floating-point tests only.

**Only CP Math exercises the FPU.** What the earlier text guessed about the system's libraries was wrong for
this program as far as it can be seen from outside: with SC Math the eight tests ran from a disk with no
library on it at all (the IEEE double libraries are disk files), and Savage took more than a hundred times as long as
with CP Math on the same emulated machine. So SC Math is AIBB's own software arithmetic and measures the
integer core; with it nothing of this study shows. The manual only says "software emulation".

**Each row has its own setting, and the built-in machines start at 68000 and SC Math**, the A3000-25 too.
The column "KoopRate" is every machine's speed against the base machine (1.00; menu Test Parameters, Set
Comparison Base). A ratio means something only when both rows are set alike.

**Other settings** (menu Test Parameters): Disable Multitasking and Screen Overlay (a small one-plane screen
in front during a test, so the display takes little of the Chip RAM bus) are both on from the start, and all
built-in figures were made with them; the display mode of the graphics tests can be chosen (needs
asl.library of 2.1 or later). The cache gadgets on the main screen show and switch CACR's bits.

**What AIBB does at its start, of interest to this core:** it finds the processor, the FPU and the MMU by
trying instructions and expecting the trap where the part is missing (the manual says so of the MMU: on
boards where the FPU answers another coprocessor's number AIBB fails). Here line F with any number but 1
takes the line-F trap (`FPU_SPEC.md` F-3), which is what it needs. It also estimates a clock for the
processor and one for the FPU and shows them. If it misjudges, the types can be forced on the command line
(`-c2 -f2 -m0` for a 68020, a 68882 and no MMU). **It plays a click through the audio hardware at every
press of a gadget and waits for the sound to end**: in an emulator without audio interrupts it took no
further input (found the hard way, 10.6). On the board that sound depends on the audio interrupt arriving;
`-b` switches the click off.

### 10.3 The reference machines, results as files, and modules

- **Built in** (the note on comparison systems): **A600-NF** (68000, Chip RAM only, Kickstart 2.x),
  **A1200-NF** (68EC020, Chip RAM only, 3.0), **A3000-25** (**68030 and 68882 at 25 MHz**, fast RAM that
  takes burst fills, 2.x) and **A4000-40** (68040 at 25 MHz, 3.0). All were measured with code and data in
  the fastest memory of the machine, from ROM, with multitasking off and the overlay on. Only the A3000-25
  has figures with CP Math worth reading the board against; the two without fast RAM have software figures.
- **A log file** (menu Special, Start Log File): a text file with the machine's data and each test as it is
  run. This is the file to ask the owner for.
- **A module** (menu Special, All Tests | Make Module): AIBB runs all 20 tests in every combination of code
  types the machine allows (four on a 68020 or 68030 with an FPU), with multitasking off and the overlay on,
  and then offers to save the lot as a file; a name of at most 8 letters goes under the graph. After it,
  averages for integer, graphics and floating point against each loaded machine are shown. A module is
  loaded in place of one of the four machines from that machine's System Information Display (menu Load
  New, From File), or by a path in Load Module Prefs for every start. The file format is that of all 6.x
  versions.
- **Both need a file requester library in `LIBS:`** (asl.library of Kickstart 2.0 or later, kd_freq,
  req or reqtools; the manual and the requirements note give the order differently). Without one AIBB says
  so at its start, the two menu items are ghosted, and results can only be read off the screen. asl.library
  is a file of the Workbench disk, Commodore's, and not freely distributable.
- **The owner's A1200 with the Blizzard 1230 MkIV (68030 and 68882 at 50 MHz) is the reference**, as before:
  the chip this FPU was compared with instruction by instruction (`FPU_ARCH.md` 10.6). The owner makes a
  module there and loads it on the board; with both rows at 68020 and CP Math and the A1200 as the base, the
  KoopRate of "You" is the board against the chip, test by test. Modules that others put on Aminet are not
  used: their memory and settings are not known.

### 10.4 How the owner runs it, and what to report

**The disk** (21 December 2026): `~/Devel/cleanroom-68020-bitstreams/aibb65/aibb65.adf` with a `README.txt`
(the same text is on the disk as `README.cleanroom`). It holds the archive's 14 files unchanged, a
startup-sequence of one line, and two empty drawers (`Libs`, `Results`); nothing of Commodore's. It is named
`AIBB`, so `AIBB:`, where the program looks for its settings first, is the disk. Made by `make adf` in
`tools/aibb`. SHA-256 of the image handed over:
`040dac5d81ceb7bf3c2477e1cbc8b2db76e620e6fd51bee87f58a262f3c7cab8`.

**When.** With the file of step 4 that has the FPU (`a10_1_fpu_<edge>`, later `a16_1_fpu_<edge>`), after
step 3 of A7 has passed; and again, with the same settings, after the overlap is built (that pair is the
measurement of O-50's gain on real compiled code). On the A1200 at any time.

**How.** Two ways, both in the README:

- **A, from the owner's own Workbench** (2.04 or later, with SetPatch, nothing else running), the disk in a
  drive and `AIBB:AIBB` in a Shell. Only this way the log file and the module can be saved, because the
  Workbench has asl.library. Start a log, run All Tests | Make Module, save the module to `AIBB:Results`,
  stop the log; all of it twice. On the board afterwards: load the A1200's module, set both rows to 68020
  and CP Math, make the A1200 the base, and go through the eight floating-point tests in Review Mode.
- **B, from the disk alone** (Kickstart 2.04 or later): AIBB starts by itself, shows its two notices, and
  every test can be run by hand; results are photographs. The owner can copy his asl.library into the
  disk's `Libs` drawer to make B as good as A (not tried here).

**What to report:**

1. The file loaded and the debug channel's line (`id`, `b`); the Kickstart; way A or B.
2. What AIBB says the machine is: processor, FPU, MMU, the two clocks it estimates, the cache indicators,
   and from the System Information Display the memory nodes and where AIBB's code and data are. This is a
   compatibility result of its own: **68020, 68882 and no MMU are expected on the board**, 68030, 68882 and
   68030 on the A1200.
3. The log files and the modules from `AIBB:Results`, or for way B a photograph after each test (the
   result with its unit, and the KoopRate column with the code types of each row).
4. The averages AIBB shows after All Tests.
5. Anything that is not a number: a test that stops, a requester, the mouse ignored after a press (the
   click sound), a wrong picture (BeachBall draws one: say whether it looks right).

Optional: the file without the FPU. AIBB should then say FPU NONE and offer SC Math only; that is a check of
the line-F trap, and its SC Math figures are the software figures on the same core.

### 10.5 What the study's estimates say about AIBB's tests, and what they do not

**No number of this study is a prediction of an AIBB figure.** The fp load is one small compiled program and
AIBB's tests were not traced; the code of each test is not known here and is not looked into (the program is
a black box; what the manual says of each test is in 10.2). What can be related:

1. **The kind of work decides which option shows.** From the probe's loops (section 4.2), a turn with the
   overlap against today: FMOVE 1.56, FADD 1.43, FMUL 1.35, an add with a double from memory 1.50, FDIV 1.08,
   FSIN 1.03. So **the overlap should show in the tests the manual marks as free of functions (FMath,
   FMatrix, Flops), less in those with some (FTrace and BeachBall light, CplxTest light to moderate), and
   hardly in the two that are functions throughout (Savage, TranTest): there at most about 3 %**, which two runs
   of the same build may differ by. No option of this study shortens the functions (section 7.1). The divider
   of `a10-div2` would show where a test divides or takes square roots (FDIV's turn 85 to 52).
2. **A test's gain is smaller than a loop's** by its share of other work: if s is the share of its time in
   floating-point-dense code and g the gain there, the test gains 1 / ((1 - s) + s / g). With SC Math s is
   nothing (no FPU instruction, 10.2) and nothing will show; with coprocessor code s may be near the fp load's
   (0.9). The pair of runs before and after the overlap measures the product; s alone it does not give.
3. **Against the owner's 68882 at 50 MHz** the probe's loops are, today, 1.9 times the chip (divide, square
   root), 2.4 to 2.6 (the functions), 3.3 to 4.6 (move, add, multiply), and the empty loop 2.7 (table 2.2).
   If AIBB's floating-point tests with coprocessor code are run on both machines from fast RAM with the
   caches on, their ratios should fall in that range, about 2 to 4.6, the function tests near 2.5: **a
   figure far outside it, in either direction, is worth looking into** (a test far below it, for example,
   may spend its time in the packed store, 0.91, or in memory this board serves slowly). This is derived
   from ten loops of one instruction each, not from AIBB.
4. **Against AIBB's built-in A3000 at 25 MHz** only the direction is known: its chip runs at half the clock
   of the owner's, so the ratios should be larger than those of item 3. How much larger was not measured.
   Its row must be set to 68020 and CP Math first (10.2): as AIBB starts, it shows that machine's software
   figures.
5. **BeachBall** is not a measure of the FPU alone: its pixels go through the graphics library to Chip RAM,
   at the Amiga's bus speed.

**What AIBB does not answer:** the share of floating-point time in an application (a ray tracer, a
spreadsheet). AIBB's tests are loops made to measure one thing. The limit of section 1 stands in that form.

### 10.6 AIBB in an emulator (21 December 2026): that it starts, what it offers, that its tests run

**The figures of these runs are an emulator's and are not a reference for anything: none is written down
here.** The emulator is the owner's WinUAE port (`~/Devel/winuae-alice/build-cosim/winuae`, a black box as in
row A15: its source was not read), not FS-UAE, because it runs without a window and takes pictures by itself.
The Kickstart files were used by path from `~/Documents/FS-UAE/Kickstarts/`, not copied and not read.

AIBB is worked with the mouse only and the emulator has no way to move the mouse from outside, so a small
program of this project (`tools/aibb/mouse.c`) runs beside AIBB and writes mouse events into input.device,
from a list of steps (`tools/aibb/steps.py`); `tools/aibb/uae.sh` makes a floppy with AIBB, that program and
the list, runs it and keeps the pictures. AIBB's files are not changed and not looked into.

| Machine in the emulator | Kickstart file | What was seen |
|---|---|---|
| 68020 and 68882, ECS, 1 MB Chip RAM and 8 MB fast RAM; a floppy with AIBB and no library | `amiga-os-310.rom` | AIBB starts. It names the machine **68020, 68882, MMU NONE**. Two notices: no preferences file; no requester library, so no file functions. The menus: General, System, Test Parameters, Special; in Special the items Start Log File, All Tests \| Make Module and Show Aggregate Results are ghosted. **With 68020 code and CP Math all 20 tests were started one after the other: 18 results were read off the screen with their units; LineTest and TGTest were still drawing when their picture was taken** and the next press came after they had ended. With 68020 code and SC Math the 8 floating-point tests were started: 7 results read (FMath's picture was taken too early) |
| 68030 with its MMU and 68882, AGA, 2 MB Chip RAM and 16 MB of 32-bit fast RAM | `amiga-os-310-a1200.rom` | AIBB names it **68030, 68882, MMU 68030**. 68020 code and CP Math: all 20 started, 17 results read (LineTest, TGTest and Flops were running when their picture was taken) |
| The disk made for the owner, as a 68020 and 68882 | `amiga-os-310.rom`, `amiga-os-204.rom` | boots into AIBB on both; the disk is not written to by a boot |
| The same | `amiga-os-130.rom` | boots to the Shell's prompt; AIBB does not come up and prints nothing. Not followed further: AIBB's notes ask for Commodore's SetPatch on 1.3, which is not on the disk |

**Not tried:** saving a log file or a module, loading a module, All Tests | Make Module (no requester
library is on this machine outside the owner's own disk images, which were not opened); the 68000 code
setting; the cache gadgets.

**Three things learned that matter beyond the emulator:**

1. With the emulator's sound switched off altogether AIBB showed its first notice and then took no input at
   all, although the same events worked in the Shell. With the emulator's audio interrupts on it works. So
   AIBB waits for its click sound to end (10.2). On the board the audio interrupt comes from the Amiga's own
   chips through the adapter's interrupt path.
2. With an FPU set before the processor model in the emulator's configuration the 68030 run had no FPU at
   all, and AIBB said so: 68EC030, FPU NONE, and it offered SC Math only. That is how it should look with a
   file without the FPU.
3. Each result stays on the screen with its unit and the KoopRate of all five rows, so a photograph after
   each test is a complete record where no log file can be written.
