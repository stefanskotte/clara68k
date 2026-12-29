# Clara68k: pipelining study (18 December 2026)

A study with measurements, on the branch `pipe-study`. When it was written nothing of it was built into the core: the owner
decides what is built (section 0 has the decisions, section 9 what was built since). The owner's goal, in his words: "the important end for me is running an 68020
at a decent (amiga side) speed, with room for soft fpu and pipelining, which will secure good speeds
without resorting to huge caches etc".

Two kinds of numbers appear below and they are kept apart:

- **measured**: counted clock by clock in simulation of the real RTL (`make -C tb prof`), or taken from
  place and route;
- **counted estimate**: worked out from those counts for a design that does not exist yet. No estimate
  below has been checked by building the thing.

## 0. The owner's decisions (18 and 19 December 2026)

The study ended with five open points, P-1 to P-5 (`docs/LOG.md`). The owner answered them on
18 December 2026, in these words: "use your recommendations for P-1 to P-5". That is:

| | Decision |
|---|---|
| P-1 | The predictor's table in distributed RAM, 32 entries, the size a parameter; measure on the board later |
| P-2 | The predictor before the overlap of operand read and execute |
| P-3 | The micro-code matters first: the taken DBcc, register shifts in one word, a look at CMPM |
| P-4 | No timing round for 14x with the FPU now; 12x with the FPU until the pipeline work has changed the structure, then one round for both |
| P-5 | The overlap is built without forwarding first; place and route decides later whether the forwarding mux fits |

**19 December 2026.** After the micro-code matters and the predictor were built (section 9), the
owner answered the four points that session left open, in these words: "For now compatibility
matters, so keep all speed ups that don't upset memory or cause different behaviour, we can
experiment with those later". And on the branch: "Merge it - you are free to do that going
forward". That is:

| | Decision (19 December 2026) |
|---|---|
| The rule for stores | `PRED_WCMP` stays 0, the exact rule: a guess is given up when a store comes before its jump (section 9.3) |
| ROM space under MapROM | never guessed, under MapROM too, for now |
| The table's size | stays at 32 entries |
| The check on clock counts | bench c inside every run must fall; whole runs are reported |
| FPU concurrency (5.4) | later, as an experiment: it changes when things become visible to software |
| The branch `pipe-study` | merged into `main` on 19 December 2026 |

Whatever changes what software or the memory system can see is an experiment for later; a gain
that leaves every result, flag, exception, frame and bus access the same is taken.

The sections below are the study as it was written, before anything was built. What was built
afterwards, with measured numbers, is in section 9.

## 1. Summary

1. Today a micro-word takes two clocks (operand clock, ALU clock) and nothing overlaps. On bench c from
   fast RAM (4.737 clocks per instruction) the instruction's own micro-words are 2.71 clocks, the flow
   ROM 0.32, waiting for read data 0.57, the refill after a taken branch 0.92, the rest 0.22.
2. Two things would each remove about a sixth of the clocks, and they add up because they remove
   different clocks:
   - **a branch predictor at the fetch** (a small table and a return stack): about 0.5 to 1.0 clocks per
     instruction on the integer loads (10% to 16%), for about 450 cells;
   - **overlapping the operand clock of a micro-word with the ALU clock of the one before** (a real
     pipeline): 0.3 to 0.7 clocks per instruction in its plain form, 0.8 to 2.8 (15% to 25%) when the
     flow words overlap too, for about 500 to 900 cells.
   Together: bench c about 3.2 to 3.3 clocks per instruction instead of 4.74 (counted estimate).
3. **14x with the FPU** does not miss on one path. A trial that removed the start of the path that missed
   made it worse within the noise (3 of 8 seeds miss instead of 1 of 8). The design sits on a broad
   front of paths that are three quarters wire. No stage is proposed for it alone.
4. **FPU concurrency** gains little on compiled floating-point code: 0.52 of 12.94 clocks per
   instruction (4%) at most on the load here. The FPU instructions come in runs, and the next one has
   to wait anyway. The hand-over between core and FPU costs more than the waiting that could overlap.
5. On the way, three micro-code matters showed up that are not pipelining but cost more than expected:
   a taken DBcc takes 17 clocks, a register shift 7, CMPM 18.5.

Recommended order: the micro-code matters first (small, each checked by the tests that exist), then the
predictor, then the overlap, then a timing round for 14x on the design as it then is. Section 7.

## 2. What was measured, and how

### 2.1 The loads

All are linked like bench c (`bench/bench_c.ld`, at `$08010000`, entry `run`), called twice, and the
second pass is timed. `make -C bench/loads` builds them.

| Load | Source | What it is | Instructions in the timed pass |
|---|---|---|---|
| bench c | `bench/bench_c.c` | the project's benchmark | 7,381 |
| cc | `bench/loads/load_cc.c` | integer C as a compiler makes it: quicksort, a symbol table with hashing and string compare, a byte-code interpreter with a `switch`, number to text with divisions, CRC-32, recursion | 16,815 |
| copy | `bench/loads/load_copy.s` | memory work: long copies with `MOVE.L (A0)+,(A1)+` and DBRA, a byte copy, a clear, a compare with CMPM, a misaligned copy, a checksum | 4,969 |
| os | `bench/loads/load_os.s` | code in the style of the Amiga's system software, written for this study from general knowledge of how such code looks (no Kickstart code was read): calls through a jump table below a base pointer, MOVEM frames, linked lists (enqueue by priority, find by name, remove), a first-fit allocator with merging, a nesting counter, a text routine that shifts bits into a bitmap | 23,042 |
| fp | `bench/loads/load_fp.c` | doubles as gcc compiles them for a 68881: a 4x4 matrix product, a polynomial, norms with square root and divide, an escape-time loop | 5,039 |

The results (D0) of the four integer loads agree between the core and Musashi (bench c `$61FEF797`,
cc `$EF71B9C8`, copy `$4BBE49FC`, os `$40083972`). The fp load's result has no oracle here (Musashi's
68020 has no FPU); it is used for its clocks only.

The loads are small (1 to 12 KB). Section 8 says what that means for the estimates.

### 2.2 The profiler

`tb/adapter/prof.h`, switched on with `prof=1` in the adapter bench: the full top level (core, caches,
SDRAM controller, the Amiga model), the load in fast RAM. After every clock of the timed pass it reads
the core's registers and gives the clock to one cause. `make -C tb prof` runs the five loads (the fp
load on the build with the FPU). `PROF_TRACE=n` prints the first n clocks one line each.

The causes:

- **operand clock, ALU clock** of a micro-word; the words are sorted into effective-address words (the
  built-in address step of a first word, the second step of the two-step forms, the address routine)
  and the instruction's own words;
- **flow ROM clock**: no word is in execute; the next one is being read and decoded;
- **waits** of a word in its operand clock, by what it waits for: read data, the data port (busy with
  the write before), an extension word, the multiplier/shifter, the divider or the FPU;
- **refill** after a change of flow: the idle clocks from the redirect to the next dispatch, split
  into the fetch, the row class with the early decode, and the dispatch;
- **boundary**: idle clocks between two instructions that are not a refill.

### 2.3 The clocks per instruction

Measured. "Core alone" is the core's own bench with a memory that answers every read in 2 clocks.

| | bench c | cc | copy | os | fp |
|---|---|---|---|---|---|
| Core alone | 4.202 | 4.915 | 10.376 | 6.460 | |
| **From fast RAM on the adapter** | **4.737** | **5.498** | **11.030** | **7.284** | **12.943** |
| Micro-words per instruction | 1.354 | 1.560 | 2.749 | 1.873 | 2.286 |
| Data reads per instruction | 0.223 | 0.230 | 0.415 | 0.442 | 0.251 |
| Changes of flow per instruction | 0.134 | 0.126 | 0.361 | 0.204 | 0.096 |

## 3. Where the clocks go

Measured; clocks per instruction, and the share of the load's clocks.

| Cause | bench c | cc | copy | os | fp |
|---|---|---|---|---|---|
| Decode: flow ROM clocks, early decode at a boundary | 0.379 (8%) | 0.657 (12%) | 1.756 (16%) | 0.874 (12%) | 2.600 (20%) |
| Effective address: its micro-words | 0.505 (11%) | 0.580 (11%) | 0.728 (7%) | 0.653 (9%) | 0.260 (2%) |
| Execute: the instruction's own micro-words | 2.203 (47%) | 2.540 (46%) | 4.771 (43%) | 3.093 (43%) | 4.311 (33%) |
| Waits for the fetch (opcode, extension word) | 0.000 | 0.010 | 0.001 | 0.001 | 0.008 |
| Waits for read data | 0.574 (12%) | 0.593 (11%) | 1.066 (10%) | 1.087 (15%) | 0.486 (4%) |
| Waits for the data port (the write before) | 0.110 (2%) | 0.075 (1%) | 0.155 (1%) | 0.009 | 0.028 |
| Branches: refill after a change of flow | 0.916 (19%) | 0.915 (17%) | 2.168 (20%) | 1.418 (20%) | 0.723 (6%) |
| Multiplier/shifter, divider, FPU | 0.049 (1%) | 0.128 (2%) | 0.386 (4%) | 0.150 (2%) | 4.528 (35%) |

What the table says:

- **The fetch never holds the core up** (0.00 to 0.01). The prefetch queue and the instruction cache
  already hide the fetch completely in straight code. Nothing is to be gained there.
- **The micro-words themselves are half of everything.** Each takes two clocks, and the next one's
  operand clock starts only when the ALU clock is over.
- **A fifth is refill after taken branches**, on every integer load.
- **Read data is a tenth to a seventh.** A read that hits the data cache at its fastest takes 3 clocks
  from the request; one of them is the flow ROM clock, two are waits.

### 3.1 A taken branch, clock by clock

Measured (trace of bench c). A change of flow costs **6.0 to 7.2 idle clocks** after the ALU clock that
decides it (bench c 6.84, cc 7.24, copy 6.00, os 6.93 on average).

| Clock | What happens |
|---|---|
| 0 | ALU clock of the branch: the target is computed, the redirect is decided |
| 1, 2 | the fetch at the target: request, answer (2 clocks at the cache's fastest; more when the line is not the one just used: that is the difference between 6.0 and 7.2) |
| 3 | the word is in the queue; its row class is being read from the class ROM |
| 4 | the word is the head (IRD) |
| 5 | the row class is there; the early decode is worked out |
| 6 | the early decode is registered; the dispatch is decided |
| 7 | operand clock of the first instruction at the target |

Split of the refill, per instruction: the fetch 0.51, class and early decode 0.27, dispatch 0.13 (bench
c). Every one of these steps is a register that an earlier timing round put there (the class ROM in a
block RAM, the early decode register, the dispatch a clock after the decode). In straight code they cost
nothing, because the queue runs ahead. So **a deeper pipeline does not shorten the refill: it is the
pipeline.** What removes it is knowing the target before the branch executes: prediction (section 5.3).

### 3.2 A memory read, clock by clock

Measured: `MOVE.L 8(SP),A3`, 7 clocks.

| Clock | What happens |
|---|---|
| 1, 2 | the address step: operand clock, ALU clock (An + displacement) |
| 3 | flow ROM clock; the read request is out |
| 4, 5 | waiting for the data |
| 6, 7 | the word that uses the data: operand clock, ALU clock |

`MOVE mem,reg` is 17% of bench c's instructions at 7.5 clocks each: 1.30 of the 4.74.

### 3.3 Instruction classes

Measured; share of the instructions, and clocks each.

| Class | bench c | cc | copy | os |
|---|---|---|---|---|
| Register to register (MOVE, ALU, ADDQ, MOVEQ) | 43% at 2.0 to 2.1 | 44% at 2.0 to 2.2 | | 17% at 2.0 to 2.1 |
| MOVE mem,reg | 17.3% at 7.5 | 10.8% at 8.1 | | 8.7% at 7.9 |
| MOVE reg,mem | 10.2% at 2.5 | 3.8% at 3.1 | 5.2% at 2.0 | 0.9% at 2.7 |
| MOVE mem,mem | 1.8% at 12.2 | 0.9% at 10.3 | 16.9% at 8.6 | |
| Bcc (taken and not) | 15.4% at 6.4 | 13.6% at 6.1 | | 26.3% at 5.8 |
| DBcc | | | 36.2% at 17.0 | 4.5% at 17.0 |
| JSR / RTS | 1.5% at 12.6 / 15.0 | 1.9% at 11.3 / 14.4 | | 0.6% at 11.1 / 0.7% at 15.9 |
| Shifts and rotates (register) | 2.2% at 7.0 | 5.2% at 7.0 | 19.3% at 7.0 | 7.5% at 7.0 |
| TST | 0.4% at 2.0 | 2.5% at 2.1 | | 15.5% at 7.0 (memory) |
| CMPM | | | 2.6% at 18.9 | 7.9% at 18.5 |
| MOVEM | 0.3% at 34 | 1.7% at 57 | | 0.2% at 37 |

## 4. What could overlap, and what stands in the way

Measured. Per instruction: how often the operand clock of a micro-word follows the ALU clock of the word
before it with nothing between (these two clocks could be one), and how often something stands in the
way of that.

| Per instruction | bench c | cc | copy | os | fp |
|---|---|---|---|---|---|
| An operand clock follows an ALU clock at once | 0.817 | 0.815 | 0.557 | 0.764 | 0.837 |
| ... of those, the word reads the register the word before writes | 0.356 | 0.267 | 0.194 | 0.113 | 0.033 |
| ... of those, a conditional instruction behind the instruction that sets its flags | 0.146 | 0.134 | 0.026 | 0.258 | 0.098 |
| An operand clock follows a flow ROM clock at once | 0.073 | 0.183 | 1.141 | 0.311 | 0.422 |
| A stalled operand clock follows a flow ROM clock (the flow clock hides in a wait) | 0.249 | 0.333 | 0.608 | 0.487 | 0.864 |

Two findings decide the design of an overlap:

- **In compiled code a third to a half of the pairs read what the word before writes** (bench c 0.356 of
  0.817). Without forwarding the ALU result to the next word's operands, the overlap loses almost half
  of its gain there. Hand-written system code depends less (os 0.113 of 0.764).
- **Nearly every conditional branch follows the instruction that sets its flags** (bench c 0.151 of
  0.155 conditional instructions per instruction). N and Z are known a clock after the ALU clock today,
  and the path from the condition to the chosen flow ROM word is already the slowest of the core. So a
  conditional word directly behind its flags keeps its clock.

## 5. The options

Cells are estimates by judgement from the size of comparable logic in this core; none was synthesised.
The whole design has 15,620 cells with the FPU today (10,228 without); when this was written
a stop-and-ask point of 17,500 cells applied (O-31). **It was dropped by the owner on 20 December 2026:** timing decides now (all 8 seeds at
12x with about 0.5 ns of margin), and the only limit on the count is the chip's 24,288 cells. The mentions of 17,500 below are of their day.

### 5.1 (a) The stage that 14x with the FPU needs

Measured. 14x with the FPU, 8 seeds, as it is: 15,777 cells, worst paths 9.41, 9.17, 9.74, 9.62, 9.19,
**10.25**, 9.44, 9.43 ns (mean 9.53); one of eight misses the 10.07 ns, as the 16 seeds of A10 did (1 of
16, by 0.18 ns).

The path that misses: from the M bit of the status register, through the choice of the active stack
pointer and the last mux of the register-file addresses, into the copy of the B address that the shift
count is read with: 6 levels, 10.25 ns of which **8.38 ns are wire**. The next ones are within 0.6 ns of
each other and in different places: the divider's operand (9.57), the FPU's adder (9.62) and divider
(9.50), the SDRAM's open-row compare (9.67), the instruction cache's state (9.47 to 9.55), the queue
(9.35). They have 5 to 7 levels (the two carry chains apart), and wire is 75% to 80% of each.

**The trial.** The path that missed was given a start of its own: S and M once more, only for the choice
of the stack pointer (two flip-flops, written wherever the real ones are; `CR_SPCOPY` in the commit
before this document, taken out again after). Measured, 8 seeds: 15,378 cells, worst paths 9.53,
**10.45**, 9.56, 9.56, **10.13**, 9.91, 9.42, **10.40** ns (mean 9.87): three of eight miss, on three
different paths (the register address again from another start, the divider's operand twice, the
effective address).

So: **no single path and no single stage.** The mapper's result changed by 400 cells for two flip-flops,
and place and route moved the miss elsewhere. With the FPU the design is 15,500 cells of 24,288 and the
core's parts lie further apart; without the FPU the same core meets 14x on 16 of 16 seeds (worst 9.96).

What would make 14x with the FPU safe, in the order of what it costs:

| Way | Clocks | Remark |
|---|---|---|
| A timing round like A9's first part: find the five to ten paths of the front and shorten each | none | A9 gained 14x without the FPU that way. The trial shows that one fix does nothing; whether ten do is not known before it is done |
| Keep the FPU's logic away from the core's: registers on both sides of the hand-over | 1 to 2 per FPU instruction | Only FPU code pays. It attacks the cause (the core's own paths got longer wires) |
| A stage in the core's operand path | 0.13 to 0.29 per instruction each (`ADAPTER_ARCH.md` 9.14) | That is 3% to 6% of the speed for a clock that is 17% faster. Worth it only if nothing else works |

Recommendation: not now. Both pipeline options below change the core's structure; a timing round before
them would be done twice. With the FPU the design stays at 12x (16 of 16 seeds, margin 0.88 ns) until
then.

### 5.2 (b) Overlap of decode / operand read with execute

Today: operand clock (register file read, operand choice), ALU clock (compute, write), and only then the
next word's operand clock. The overlap: the next word's operand clock runs during this word's ALU clock.

What it needs:

- a second copy of the micro-word's controls for the ALU clock (most ALU-clock controls are registered
  already since A5b), so that the next word can be loaded while this one computes;
- the dispatch decision a clock earlier, and a front end that can deliver an instruction every clock:
  the early decode of the instruction after the head, ready while the head dispatches (today one
  dispatch every two clocks is all that is ever needed);
- a rule for a word that reads the register the word before writes: wait a clock (b1), or take the ALU
  result instead of the register (b2);
- a conditional word directly behind new flags waits a clock (as section 4 explains);
- for flow words (b3): the flow ROM read during the operand clock instead of the ALU clock. The pair of
  words read from the ROM and the late choice between them stay as they are.

Counted estimate (from section 4), clocks per instruction saved:

| Variant | bench c | cc | copy | os | fp | Cells | Clock |
|---|---|---|---|---|---|---|---|
| b1: overlap, waiting a clock on a dependency | 0.32 (7%) | 0.41 (8%) | 0.34 (3%) | 0.39 (5%) | 0.71 (5%) | about +500 | as today: no new level in the ALU's path |
| b2: with forwarding of the ALU result | 0.67 (14%) | 0.68 (12%) | 0.53 (5%) | 0.51 (7%) | 0.74 (6%) | about +650 | at risk: one mux level more in front of the ALU, the deepest cone of the core (about 1 ns; the margin at 12x with the FPU is 0.88 ns) |
| b3: b2 and the flow words overlap too | 0.82 (17%) | 1.05 (19%) | 2.81 (25%) | 1.13 (15%) | 1.58 (12%) | about +900 | as b2 |

Not removed by any of them: the waits for read data, the refill, and a flow ROM clock that hides in a
wait.

Risk: high. Every instruction's micro-code runs through the changed timing; precise exceptions, the
undo log, trace and interrupts between instructions all depend on "one word at a time". It is a
restructuring of the core's execute part, not an addition. It needs the whole regression (the eight
WinUAE sets) at every step. It was not prototyped: a prototype that is not correct would not measure
anything honestly, and a correct one is the work itself.

### 5.3 (c) Branch handling

**c1. A predictor at the fetch.** A small table, indexed by the address being fetched, that says "the
instruction here jumped to T last time"; the fetch then continues at T instead of the next address, and
the queue marks where the stream changes. When the branch executes, its real target is compared with
the predicted one: equal, and nothing is flushed; different (or not a branch any more: self-modifying
code), and the redirect happens as today. A return stack of a few entries gives the target of RTS. The
comparison at execute makes it safe: a wrong entry costs clocks, never correctness.

Counted estimate: `tools/bench/predict.py` runs such a predictor over the oracle's instruction traces
(run twice, second run counted; two-bit counters; direct mapped with a tag). A known taken branch is
charged 1 clock; a branch wrongly predicted taken is charged a full refill.

| Table, return stack | bench c: known, saved | cc | copy | os |
|---|---|---|---|---|
| none, 4 | 11%, 0.09 | 15%, 0.12 | 0%, 0 | 3%, 0.04 |
| 16, none | 72%, 0.49 | 67%, 0.45 | 100%, 1.80 | 89%, 0.94 |
| 16, 4 | 86%, 0.60 | 72%, 0.48 | 100%, 1.80 | 94%, 1.00 |
| **32, 4** | **94%, 0.67 (14%)** | **77%, 0.53 (10%)** | **100%, 1.80 (16%)** | **95%, 1.01 (14%)** |
| 64, 4 | 97%, 0.70 | 84%, 0.57 | 100%, 1.80 | 96%, 1.02 |
| 1,024, 8 | 98%, 0.70 | 85%, 0.58 | 100%, 1.80 | 96%, 1.02 |

("known": share of the taken changes of flow whose target the predictor had; "saved": clocks per
instruction.) What stays unknown in cc is the interpreter's `switch` (a jump through a table goes to a
different place each time) and data-dependent compares.

Cells: 32 entries of about 43 bits (tag, target, counter) in distributed RAM, a 4-deep return stack,
the compare at the fetch and at execute, the marks in the queue: about +450. Or one block RAM for 512
entries (11 are free), which is against the spirit of "no larger caches"; open point P-1.
Clock: the fetch address gets one more source. The instruction cache's address path is at 9.4 to 9.6 ns
in the 14x build, so the table's answer has to be registered before it steers the fetch (that is the 1
clock charged above). 12x: yes. 14x: no worse than today if done so.
Risk: medium. It is confined to the front end (fetch address, queue, the redirect's compare); the
execute part does not change. The queue is indexed by address bits today and assumes a straight
stream between redirects; that is the part to redesign. The bus sees fetches at predicted targets:
harmless for memory, and the fetch port already drops answers it no longer wants.

**c2. Folding** (the branch takes no clocks of its own: the instruction at the target is dispatched in
its place). On top of c1 it would save the branch's two clocks: up to 0.3 per instruction on bench c.
It needs the condition at dispatch, and section 4 shows that the flags are almost always one
instruction old. Not recommended before c1 and b exist.

**c3. Starting the target's fetch a clock early** (a separate adder for PC + displacement in the
operand clock). Counted: one clock for each taken Bcc/BRA/BSR: 0.10 (bench c), 0.08 (cc), 0.15 (os);
about +100 cells. c1 makes it pointless; only worth doing if c1 is not built.

**c4. DBcc: branch first, count after** (micro-code). Measured: a taken DBcc takes **17 clocks**. Its
four micro-words run one after the other (the first word, then decrement, write back and branch as
flow words of three clocks each: 11 clocks), and only the last one redirects; then the 6 clocks of the
refill follow. JSR already redirects in its first word and does the rest
while the target is fetched. The same order for DBcc (redirect to the target unless the condition
holds; decrement; write back; if the counter has expired, redirect to the address after the
instruction) lets the refill run beside the remaining words: the redirect is in clock 5, the target's first
instruction could start in clock 12, and the remaining words are done by then. Counted estimate: about
11 clocks instead of 17, and one more refill when the loop ends. copy: about 2.2 clocks per instruction (20%); os: 0.27
(4%); bench c and cc: nothing (gcc made no DBcc there). Cells: about +20 (one more special code). An odd
target must still give the address error exactly when the 68020 gives it; the WinUAE DBcc set checks
that. Risk: low. With c1 the gain shrinks to the micro-words' own clocks.

### 5.4 (d) FPU concurrency

Today the core waits in the FPU instruction until the FPU is done. A 68882 lets the main processor go
on once the operands are handed over; the next FPU instruction waits.

Measured on the fp load: 62% of the instructions are line-F instructions, at 18.5 clocks each. The core
waits 22,809 clocks for the FPU in the timed pass, 22,285 of them in instructions whose result stays in
the FPU (the others store to memory or set conditions and must wait). But only **2,610 clocks** lie
beside integer instructions that follow before the next line-F instruction: **0.52 of 12.94 clocks per
instruction, 4%**. That is the ceiling for integer/FPU concurrency on this load. The reason: compiled
floating-point code is runs of FPU instructions (load, multiply, add, store), and the second one waits
for the first whoever does the waiting.

What it needs: the FPU's busy signal holds the core only at the next line-F instruction, at FSAVE,
before a trace exception and before an interrupt is taken; the FPU's exceptions are reported at the
next FPU instruction (as the real chip does, and as the frames of the 68882 are specified for);
FPIAR already holds the right address. `FPU_ARCH.md` section 2 foresaw it. Cells: about +100 to +150.
Clock: no effect on the paths.

**Neither (b) nor (c) rules it out.** The FPU stays a unit behind a hand-over with its own busy
state; the overlap in the core concerns the core's micro-words. The one thing to keep: the core's
"wait for the FPU" must stay a condition of its own (it is, `need[5]`), not be folded into a general
stall of the new pipeline.

More to gain on floating-point code than concurrency, from the same measurement: of the 18.5 clocks of
an FPU instruction only 7.3 are waiting for the FPU; 11.2 are the core's hand-over (micro-words, flow
ROM clocks, the operand's address and read). On the fp load the flow ROM clocks alone are 2.39 per
instruction. Option b3 takes 1.58 of that.

### 5.5 Found on the way (micro-code, not pipelining)

Measured clocks; the gains are counted estimates.

| What | Today | Could be | Gain, clocks per instruction |
|---|---|---|---|
| Register shifts and rotates | 7 clocks: two micro-words, a flow ROM clock, two waits for the shifter | 4 with one micro-word | bench c 0.07, cc 0.16, copy 0.58, os 0.23 |
| DBcc taken | 17 | about 11 (c4) | copy 2.2, os 0.27 |
| CMPM | 18.5 (two reads, one after the other, with their address steps) | not looked at closely | os has 7.9% CMPM: every clock saved is 0.08 |
| TST of memory | 7.0 | as any read: section 3.2 | |

## 6. Ranking

Gain: share of the clocks removed, the four integer loads (bench c, cc, copy, os). All gains are
counted estimates.

**By gain per cell**

| | Option | Gain | Cells | Gain per 100 cells (bench c / os) |
|---|---|---|---|---|
| 1 | c4 DBcc branches first | 0 / 0 / 20% / 4% | +20 | nothing on bench c; 18% on os; the whole of it on copy loops |
| 2 | Shifts in one micro-word | 1.4% / 2.8% / 5% / 3% | +50 at most | about 3% / 6% |
| 3 | c1 predictor, 32 entries and a return stack | 14% / 10% / 16% / 14% | +450 | 3.1% / 3.1% |
| 4 | b2 overlap with forwarding | 14% / 12% / 5% / 7% | +650 | 2.2% / 1.1% |
| 5 | b3 full overlap | 17% / 19% / 25% / 15% | +900 | 1.9% / 1.7% |
| 6 | b1 overlap without forwarding | 7% / 8% / 3% / 5% | +500 | 1.3% / 1.1% |
| 7 | c3 early target fetch | 2% / 1.5% / 0 / 2% | +100 | 2% / 2% (nothing once c1 exists) |
| 8 | d FPU concurrency | 4% of the fp load, nothing elsewhere | +125 | |

**By risk**

| Risk | Options |
|---|---|
| Low: micro-code and a special code; the tests that exist cover it | c4, shifts |
| Medium: confined to the front end; wrong predictions are caught by a compare | c1, c3 |
| Medium: confined to the hand-over; changes when FPU exceptions are seen | d |
| High: the execute part's timing changes for every instruction | b1, b2, b3 |
| Unknown outcome: place-and-route noise is as large as the gain looked for | a (timing round for 14x with the FPU) |

**Together.** c1 and b3 remove different clocks, so their gains add (counted estimate):

| | Today | c1 | c1 + b1 | c1 + b3 |
|---|---|---|---|---|
| bench c | 4.737 | 4.06 | 3.75 | 3.25 (-31%) |
| cc | 5.498 | 4.97 | 4.56 | 3.93 (-29%) |
| copy | 11.030 | 9.23 | 8.90 | 6.42 (-42%) |
| os | 7.284 | 6.27 | 5.88 | 5.15 (-29%) |
| Cells with the FPU | 15,620 | about 16,070 | about 16,570 | about 16,970 |

The last column stays under the 17,500 of that day (dropped on 20 December 2026, see section 5), with about 500 to spare; that margin is smaller than
the uncertainty of the cell estimates. For comparison: 14x instead of 12x is 16.7% more speed, and c1
alone is 11% to 19% (1 / (1 - 0.10) to 1 / (1 - 0.16)) without touching the clock.

## 7. Recommendation: an ordered plan

1. **The micro-code matters** (c4, shifts; look at CMPM): one short session. Small, measurable at once
   with `make -C tb prof`, checked by the regression that exists, and they do not get in the way of
   anything later. They matter most for exactly the code the Amiga runs most: copy loops and system
   code.
2. **The predictor (c1)**, 32 entries in distributed RAM and a 4-deep return stack: one session for the
   queue's redesign and the predictor, with the profiler as the measure. It is the largest gain that
   leaves the execute part alone, and what it removes (the refill) nothing else removes.
3. **The overlap, b1 first** (no forwarding, no new level in the ALU's path), then the flow words (the
   part of b3 that does not need forwarding: the flow ROM read a clock earlier), each with the full
   regression. **Forwarding (b2) only if place and route shows room for the mux**; otherwise the design
   keeps the one-clock wait on a dependency.
4. **A timing round for 14x** on the design as it then is, with and without the FPU. Not before: steps
   2 and 3 move the paths.
5. **FPU concurrency (d)** last, together with shortening the hand-over, and after the real chip's
   answers on the open FPU points are in.

After every step: the whole regression, 16 seeds at 12x and 14x with and without the FPU, the five
loads through the profiler, and the cell count with what is left of the chip's 24,288 (until
20 December 2026: against 17,500).

## 8. Limits of this study

- **No option was built.** The only RTL trial was the one of section 5.1, and it is out again: the
  core is byte for byte the one of `main` at a38b738.
- **The loads are small.** A 32-entry predictor knows 94% of bench c's taken branches because bench c
  has few branches. A real program has thousands, and Kickstart more. The table's size for real code
  cannot be read from these loads; the predictor should be built with the size as a parameter and
  measured on the board. The share of the refill (a fifth of the clocks) does not depend on that.
- **The os load is written for this study**, in the style of system code. It is not Kickstart, and no
  Kickstart was read or run for it.
- **The fp load's result was not checked against an oracle.**
- **The cell numbers are judgement.** The trial of section 5.1 shows how much the mapper moves by
  itself: 400 cells for two flip-flops.
- **The gains of (b) assume that the front end delivers an instruction every clock.** Where it cannot
  (an instruction whose extension words are not there yet), the gain is smaller; today those waits are
  0.00 to 0.01 clocks per instruction, with a front end that has two clocks for every instruction.
- **The memory system is as it is.** A read takes 3 clocks at best and a write holds the next access up
  (0.11 clocks per instruction on bench c); neither is the core's pipeline, and no larger caches were
  considered, as the owner asked.

## 9. What was built afterwards (session A14b, 18 and 19 December 2026)

Sections 1 to 8 are estimates made before anything was built. This section has the measured
numbers of what was built on the branch `pipe-study`: step 1 of section 7 (the micro-code
matters) and step 2 (the predictor). Steps 3 to 5 are not started. The details and the checks
are in `docs/LOG.md` (session A14b); the design is in `docs/ARCH.md` section 22.

### 9.1 Clocks per instruction

From fast RAM on the adapter, the timed pass (`make -C tb prof`):

| Load | study (section 2.3) | micro-code matters | predictor | all together |
|---|---|---|---|---|
| bench c | 4.737 | 4.693 | 4.425 | -6.6% |
| cc | 5.498 | 5.395 | 5.157 | -6.2% |
| copy | 11.030 | 7.353 | 6.814 | -38.2% |
| os | 7.284 | 6.376 | 5.640 | -22.6% |
| fp (with the FPU) | 12.943 | 12.943 | 12.559 | -3.0% |

Core alone, reads of two clocks: bench c 4.20 -> 4.158 -> 3.960; cc 4.915 -> 4.823 -> 4.689; copy
10.376 -> 6.630 -> 6.124; os 6.460 -> 5.604 -> 5.045.

Cells with the FPU at 12x: 15,620 -> 15,625 -> 16,052 (1,448 left of 17,500). Timing at 12x with
the FPU, 8 seeds: 9.84 to 10.20 ns, all under 11.75 ns.

### 9.2 The micro-code matters against section 5.5

| Matter | Estimated | Measured |
|---|---|---|
| Taken DBcc | 17 clocks -> about 8 | 17 -> 8.3; an expired count 15 -> 5; condition true 8 -> 2 |
| Register shift | 7 -> 4, one word | 7 -> 5, still two words (an arithmetic shift left 6). The write-back was not counted; the last clock belongs to the overlap |
| CMPM | "a look" | 18.5 -> 13.4 to 13.7: its first read became a built-in first word |

### 9.3 The predictor against section 5.3

| | Estimated (c1) | Measured |
|---|---|---|
| Saved, clocks per instruction, bench c / cc / copy / os | 0.67 / 0.53 / 1.80 / 1.01 | 0.27 / 0.24 / 0.54 / 0.74 |
| Cells | about +450 | +427 |
| Right guess, idle clocks | "1 to 2" | 1, or 2 when the head register did not hold the target's first word yet |

Why the gain is about half the estimate:

- **Stores make guesses void.** The estimate did not know that a guess must be given up when a
  write comes between the fetch for it and the jump (a program may write the instruction it then
  jumps to, or change the memory map; the adapter's own test of its caches does the first). On
  bench c 170 guesses are lost this way, against 451 that are right; on copy 353 against 1,086. A
  narrower rule (only writes near the target, parameter `PRED_WCMP`) measures 3.823 on bench c,
  core alone, against 3.960, but it is not exact for writes that change the memory map. That choice
  is the owner's.
- **A lost guess lowers the entry's counter**, and the entry is then not used until the jump has
  redirected once more: 161 of bench c's redirects find their entry with the counter low.
- **The copy load's loop** is two long words that jump to each other: the head register rarely
  holds the target's first word, so every right guess there costs 2 idle clocks, not 1.
- **A wrong guess costs more than the estimate's "as today"**: 8 to 9 idle clocks, and a guess
  "taken" for a branch that falls through costs 7 to 8 where it cost nothing before.

What is left on the table (not built): the compare of a PC-relative target one clock earlier; the
return stack kept at the fetch too, so that a return can be guessed while another guess is on its
way; a bigger table (32 / 64 / 128 / 256 entries measured 3.824 / 3.804 / 3.761 / 3.756 on bench
c, core alone, on an earlier version); and the two decisions of the owner in the log (the rule
for stores, and guesses in ROM space, which the adapter switches off for requirement W-1).

### 9.4 Where the clocks go now, bench c

Per instruction, from the profiler on the final state: micro-words 2.71 (unchanged: 1.354 words,
two clocks each); flow ROM clocks 0.32; waiting for read data 0.57; for the data port 0.11; the
changes of flow 0.59 (was 0.92): fetch of the target 0.27, target into the queue 0.04, row class
and early decode 0.21, dispatch 0.07; at an instruction boundary 0.12. The micro-words and the
flow ROM clocks are now two thirds of the total: they are what the overlap (step 3) works on.
