# Speed at 12x: where the clocks go, and what was done about it (session P1, 27 December 2026)

This is the record of session P1 (row A22 of `docs/PLAN.md`). It answers three questions for the system
clock of 85.13 MHz: where the clocks of the 68030 build go that the 68020 build does not spend, what can
be done about it without software seeing a difference, and what each change costs in cells and in the
worst path. Everything here was measured in simulation on the whole design (`make -C tb prof`,
`tb/adapter/speed.py`); nothing has run on a board.

## 1. The measurement

### 1.1 How it is measured

The profiler's test ROM (`tb/adapter/rom/ident.s`) copies a load to fast RAM in the SDRAM, switches the
caches on, runs the load's `run()` twice and times the second pass; the bench counts the clocks of that
pass and sorts each clock by what the core was doing. The loads are in `bench/loads/`:

| Load | What it is |
|---|---|
| `bench_c` | the project's compiled C benchmark (`bench/bench_c.c`), the bar of the requirements |
| `cc` | compiled C of another kind: pointers, structures, calls |
| `dhry` | a Dhrystone-like load written for this session (`load_dhry.c`): records, strings, calls |
| `os` | lists, messages and tasks as an operating system handles them |
| `copy` | a memory copy by long words, with the loop around it |
| `mem` | written for this session (`load_mem.s`): a copy, a read and a fill over a block, the shape of a memory speed test |
| `fp` | floating point (only in builds with the FPU) |

Each is run in four settings (`tb/adapter/speed.py`):

| Setting | Processor | Translation |
|---|---|---|
| `020` | 68020 | none |
| `030` | 68030 | off (the E bit of TC clear) |
| `030id` | 68030 | on, every page mapped onto itself by early-termination entries |
| `030lib` | 68030 | on, a three-level map with 4 KB pages of the shape a 68030 library sets up (`LIBMAP` in `ident.s`): every page onto itself, the ROM write-protected, the first page as an invalid entry |

The result in D0 of every run agrees with the Musashi oracle's for the same load.

### 1.2 Before this session (commit `f36c392`)

Clocks of the timed pass, and clocks per instruction.

| Load | Instructions | 68020 = 68030 off | 68030, translation on | Translation costs |
|---|---|---|---|---|
| `bench_c` | 7,380 | 32,659 (4.425) | 37,913 (5.137) | +16.1 % |
| `cc` | 16,814 | 86,708 (5.157) | 96,743 (5.754) | +11.6 % |
| `dhry` | 32,920 | 182,032 (5.530) | 209,768 (6.372) | +15.2 % |
| `os` | 23,041 | 129,940 (5.640) | 138,850 (6.026) | +6.9 % |
| `copy` | 4,968 | 33,851 (6.814) | 39,952 (8.042) | +18.0 % |
| `mem` | 27,920 | 247,311 (8.858) | 307,973 (11.031) | +24.5 % |
| `fp` (FPU builds) | 5,038 | 60,413 (11.991) | 61,214 (12.150) | +1.3 % |

Three facts come out of it:

1. **The 68030 personality costs nothing.** With translation off the 68030 build takes the same number
   of clocks as the 68020 build, to the clock, on every load.
2. **The FPU and the IDE board cost nothing** in clocks: the builds with them give the same counts.
3. **Translation costs 7 to 25 %**, and the identity map and the library-shaped map cost the same (the
   table searches are a handful per run; what costs is the look-up of every access that the caches'
   marks do not cover).

Where the extra clocks of translation were, per instruction (the profiler's kinds):

| Load | Fetch wait | Read wait | Port (writes) | Change of flow | Sum |
|---|---|---|---|---|---|
| `bench_c` | +0.07 | +0.17 | +0.19 | +0.23 | +0.71 |
| `cc` | +0.02 | +0.16 | +0.24 | +0.16 | +0.60 |
| `dhry` | +0.03 | +0.14 | +0.32 | +0.33 | +0.84 |
| `os` | +0.02 | +0.25 | +0.02 | +0.09 | +0.39 |
| `copy` | 0 | +0.35 | +0.23 | +0.65 | +1.23 |
| `mem` | 0 | +0.51 | +1.32 | +0.34 | +2.17 |

So the cost was in three places of about equal weight: every write (3 clocks of look-up before the write
buffer could take it), the first fetch behind a change of flow that the instruction cache's marks did not
cover, and reads of lines that are not among the data cache's marked recent lines.

### 1.3 Where the clocks of the 68020 build go

Per instruction, on the 68020 (and the 68030 with translation off):

| Load | Decode | Address | Execute | Fetch wait | Read wait | Port | Change of flow | Multiply, divide, FPU | Reads | Writes | Changes of flow |
|---|---|---|---|---|---|---|---|---|---|---|---|
| `bench_c` | 0.40 | 0.51 | 2.20 | 0.04 | 0.57 | 0.11 | 0.59 | 0.01 | 0.22 | 0.15 | 0.13 |
| `cc` | 0.69 | 0.58 | 2.54 | 0.07 | 0.59 | 0.09 | 0.57 | 0.02 | 0.23 | 0.14 | 0.13 |
| `dhry` | 0.60 | 0.64 | 2.43 | 0.03 | 0.73 | 0.16 | 0.89 | 0.06 | 0.32 | 0.23 | 0.16 |
| `os` | 0.77 | 0.65 | 2.76 | 0.09 | 0.93 | 0.01 | 0.43 | 0.00 | 0.44 | 0.06 | 0.20 |
| `copy` | 1.01 | 0.73 | 3.27 | 0.01 | 1.01 | 0.16 | 0.64 | 0.00 | 0.42 | 0.22 | 0.36 |
| `mem` | 0.71 | 1.17 | 2.23 | 0.00 | 3.10 | 1.32 | 0.34 | 0.00 | 0.59 | 0.59 | 0.11 |

(The last three columns are counts per instruction, not clocks.) Half of the time is the core's own
execute states; a read costs 2.3 to 2.6 clocks of waiting on average (3 clocks for a hit in one of the 16
recent lines, 5 for another hit, 6 or more for a miss), and a change of flow 2.6 to 5.4.

How reads from the SDRAM divide by their length (the bench's histogram, timed pass):

| Load | 3 clocks | 5 clocks | 6 clocks or more |
|---|---|---|---|
| `bench_c` | 1,231 | 322 | 93 |
| `cc` | 2,973 | 666 | 229 |
| `dhry` | 8,890 | 1,330 | 240 |
| `os` | 8,282 | 1,861 | 52 |
| `copy` | 1,489 | 540 | 32 |

## 2. The 9 % of the board

The owner measured, on 26 December 2026 with xSysInfo 0.12.0: the 68030 build with MMU, FPU and IDE
29,980 Dhrystones, 17.06 MIPS and 23.83 MB/s in fast RAM; a 68020 build without FPU and IDE 32,946, 18.75
and 26.19. The three ratios are all 0.910.

What the simulation says about it:

- **The personality, the FPU and the IDE board explain none of it** (section 1.2, facts 1 and 2). With
  translation off the two builds of one commit are equal to the clock.
- **Translation switched on explains a difference of this size.** xSysInfo's disk reports "MMU 68030 (In
  use)", so a library had the translation on when the 68030 build was measured. With translation on, the
  68030 build of that day is 7 to 25 % slower than the 68020 build of the same commit (section 1.2).
- **Which 68020 file the owner measured matters.** If it was the older file without FPU and IDE (the
  design of commit `2247d61`, per the log), that file is itself slower than today's 68020: it takes
  36,564 clocks on `bench_c` (today 32,659), 95,696 on `cc`, 194,978 on `dhry`, 171,710 on `os`, 55,177 on
  `copy` and 275,715 on `mem`. Against that file the 68030 with translation on comes out 4 to 12 % slower
  on the compiled loads (`dhry`: 7.6 %, `mem`: 11.7 %), which is near the board's 9 %.
- **What is not explained:** that the board's three ratios are equal to three digits. Translation costs a
  memory test more than a Dhrystone in the simulation. xSysInfo's source was not read, so how its three
  numbers depend on each other is not known; they may share one calibration. This is question O-370, with
  an experiment for the board that settles it (section 8).

In short: of the 9 %, nothing is the 68030 personality, nothing is the FPU or IDE build, and all of what
the simulation can account for is translation being on.

## 3. Candidates

Gains are in clocks of the timed pass, estimated from the measured counts before building; "MMU on" means
the 68030 with translation on, "both" means both processors and translation off as well. Cells are
estimates for the candidates that were not built and measured for those that were. No candidate uses a
block RAM. "Visible" asks whether a program could see a difference other than time.

| Name | What | Gain | Cells | Timing risk | Visible | Outcome |
|---|---|---|---|---|---|---|
| L | The MMU block keeps the last two data pages and the last two fetch pages that were found mapped onto themselves; an access to one of them goes straight on like a transparently translated one: reads +0, writes and fetches +1 in place of +3 | MMU on: 8 to 15 % | about 0 net (measured: 13 fewer than before) | low: registers and compares beside the existing ones | no (section 4) | **built, kept** |
| L0 | A store of the last 16 long words read from the SDRAM, in distributed RAM beside the data cache, answering a repeated read in 2 clocks in place of 3 | both: 2.3 to 5.7 % | 200 to 250 | high: a compare and a hit into the acknowledge of the data port | no | section 5 |
| W0 | Writes to one of the last pages taken by the write buffer with no extra clock | MMU on: 1.1 % (`bench_c`), 1.9 % (`dhry`), 4.7 % (`mem`) | about 40 | high: the page compare would reach the acknowledge in the same clock | no | not built (section 6) |
| F0 | The first fetch behind a change of flow into one of the last pages with no extra clock | MMU on: about 1.5 % | about 80 | high: the instruction cache would start before the block has compared | no | not built |
| R32, R64 | The data cache's table of recent lines 16 to 32 or 64 | both: 0.1 to 1.8 % (32), 0.4 to 1.9 % (64) | 150 to 400 | medium | no | not built: under 1 % on the compiled loads |
| I8 | The instruction cache's recent lines 4 to 8 | both: under 1 to 1.6 % | about 150 | high: this is the design's tightest path | no | not built |
| R2 | A read of a recent line in 2 clocks in place of 3: the hit decided in the first clock, the data taken from the cache memory without the register behind it (found while L0 was judged) | both: 3.4 to 6.4 % | under 100 | high: the block RAM's delay in front of the core's data input | no | not built: a session of its own (O-374) |
| P | Overlap of the core's states (the forms b1 and b3 of `docs/PIPELINE_STUDY.md`) | both: 7 to 17 % | 500 to 900 | high | no | not built: more than the room; for the owner (O-372) |
| S | A finer rule for when a store makes the predictor's guess void | both: about 3 % on `bench_c` | about 60 | medium | no, if the rule is exact | not built: the owner decided `PRED_WCMP` stays 0; a question (O-373) |

Sections 4 to 6 say what happened to each.

## 4. Built and kept: form L, the last pages

The specification is `docs/MMU_SPEC.md` 12.5.3; this is the summary.

**The idea.** A program spends most of its accesses in very few pages: its stack, the data it works on,
and the code around the program counter. The MMU block already lets an access through without a look-up
when a transparent-translation register matches. Form L gives the same treatment to an access whose page
was just looked up and found mapped onto itself: the block remembers the last two such pages of the data
port and the last two of the instruction port (in flip-flops, with the function code or the supervisor
bit, and for data whether a write has passed), and an access to one of them goes on as it is.

| Access to one of the last pages | Before | With form L |
|---|---|---|
| A read | +3 clocks, or +0 if its line was one of the data cache's marked recent lines | +0: the data cache starts with the read as before, and the block says in the second clock that it may go on (`pd_go`) |
| A write | +3 | +1 |
| A fetch behind a change of flow | +3, or +0 from a mark of the instruction cache | +1, or +0 from a mark |

**Why software cannot see it.** A page gets among the last pages only after the full look-up has found
it mapped onto itself, without a fault, for that function code (and for a write only after a write has
passed the look-up, so the modified bit is set and write protection has been checked). The pages go
whenever the translation can change: every write to TC, a root pointer or a transparent-translation
register, every PFLUSH and PLOAD, and a reset (the same signal that clears the caches' marks). An access
over the end of a page is never let through. So an access that is let through gets the physical address,
the protection and the used and modified bits it would have got from the look-up. What changes is the
number of clocks.

**Measured gain** (68030, translation on; clocks of the timed pass):

| Load | Before | With form L | Change | Translation still costs |
|---|---|---|---|---|
| `bench_c` | 37,913 | 33,624 | -11.3 % | +3.0 % |
| `cc` | 96,743 | 88,820 | -8.2 % | +2.4 % |
| `dhry` | 209,768 | 189,299 | -9.8 % | +4.0 % |
| `os` | 138,850 | 130,616 | -5.9 % | +0.5 % |
| `copy` | 39,952 | 34,708 | -13.1 % | +2.5 % |
| `mem` | 307,973 | 261,089 | -15.2 % | +5.6 % |

With translation off, and on the 68020, nothing changes: the counts are the same to the clock, and the
68020 build's source after the preprocessor is the text of commit `f36c392` (`sh tb/pp020.sh f36c392`).

**Cost.** The 68030 build with FPU and IDE has 23,420 cells with form L (23,433 before; the difference
is the synthesis tool's, the new logic is about 130 flip-flops and four compares). No block RAM. The
worst paths of the placements are where they were before (the table search, the block's address
register, the instruction cache's memory, the core), not in the new logic. The placements are in
section 7.

**Tests.** Group 8 of `tb/adapter/rom/xlat.s` (46 checks: the modified bit set by a write behind reads,
a write-protected page, the pages going on every kind of change, the page beside, an access over a page's
end, supervisor against user); the block bench's checks of `pd_go` (`tb/mmu/tb_mmu.cpp`); eleven must-fail
copies, each noticed (`tb/mmu30/mutants_p1.sh`); `tb/mmu30/us_whole.sh` with the way back (`FAST` 3).
One older test became weaker with form L and was repaired: group `48x` of `xlat.s` (a write into code and a
jump to it at once) no longer reached the full look-up, and one must-fail copy of session S9 survived until
the group was made to write to a third page first (`docs/MMU_SPEC.md` 12.5.3, the last paragraph).
`FAST` is 15 by default now: bits 2 and 3 are the last pages of the data port and of the instruction
port, and each can be taken out alone.

## 5. Built and thrown away: L0, the last long words

**What it was.** A store of the last 16 long words read from the SDRAM, in distributed RAM beside the
data cache, with the address as its key. A read of one of them was acknowledged in the clock of its
request: 2 clocks in place of the 3 of a recent line. Entries were made by reads only; a write put its
bytes into the place of its long word and kept the place only if the key was its own address and the
write buffer took the write in that clock; everything went when the memory map changed. On the 68030 a
place had the mark and the address space of the data cache's recent lines.

**What it gave** (68020 build, `make -C tb prof`, results as before):

| Load | Before | With L0 | Change |
|---|---|---|---|
| `bench_c` | 32,659 | 31,885 | -2.4 % |
| `cc` | 86,708 | 84,764 | -2.2 % |
| `copy` | 33,851 | 33,701 | -0.4 % |
| `os` | 129,940 | 123,807 | -4.7 % |
| `fp` | 60,413 | 60,035 | -0.6 % |

**Why it was thrown away.** Two of the four conditions failed:

- **It does not fit with the reserve.** The 68030 build with FPU and IDE came to 24,171 cells: 751 more
  than with form L alone (the estimate was 200 to 250), which leaves 117 of the 24,288. The task keeps
  300 for the cache switch and the speed control.
- **It lengthens the worst path.** The two seeds that were placed gave 10.88 and 10.78 ns, against 10.32
  and 10.27 ns for the same seeds without it: about 0.5 ns, or 5 %, in a design that is then 99 % full.
  A gain of 2 to 5 % in clocks that costs 5 % of the clock rate is no gain for the overclocks to come.

Its tests were not finished (it was measured for cells and timing first), so nothing of it is in the
tree. A better way to the same clocks is described in section 6 (R2).

## 6. Not built

- **W0 and F0** (writes and fetches to a last page with no extra clock). They are what is left of the
  cost of translation (section 4's last column). Each needs the block's page compare, which starts from
  the core's address in the same clock, to reach the port's acknowledge or the instruction cache's start
  within that clock. That is a new long path in the part of the design where the worst paths already are,
  for 1 to 2 % on compiled code with translation on. Not built: the risk to the worst path is worth more
  than the gain, as L0 showed. Question O-375.
- **R32, R64, I8** (more recent lines). The bench's model (`tb/adapter/tb_adapter.cpp` prints it as
  "estimates") gives 0.1 to 0.4 % for 32 data lines on the compiled loads (1.8 % on `os`) and under 1.6 %
  for 8 fetch lines, for 150 to 400 cells. Under the 1 % at which the task stops.
- **R2: a read of a recent line in 2 clocks.** Today such a read takes 3 clocks because the cache
  memory's output passes a register before it reaches the core. If the hit were decided in the read's
  first clock (the recent lines are in distributed RAM and can be compared with the address at once) and
  the data taken from the memory's output without that register, every 3-clock read would take 2. From
  the histogram of section 1.3 that is 1,231 clocks of 32,659 on `bench_c` (3.8 %), 3.4 % on `cc`, 4.9 %
  on `dhry`, 6.4 % on `os` and 4.4 % on `copy`, on both processors, for few cells. But it puts the block
  RAM's output delay in front of the core's data input, and the register is there for the timing. It
  needs a session of its own that measures the worst path first. Question O-374.
- **P: overlap of the core's states** (`docs/PIPELINE_STUDY.md`, forms b1 and b3): 7 to 17 % for 500 to
  900 cells. More than the room that is left beside the FPU and the IDE board. Question O-372.
- **S: the predictor's store rule.** A store makes the guess of a following branch void today
  (`PRED_WCMP` 0, the owner's decision). An exact rule (void only for a store that can reach the bytes
  the guess was made from) would be worth about 0.14 clocks per instruction on `bench_c` (3 %). It needs
  a signal from the adapter and a rule for two addresses of one byte under translation. Question O-373.

## 7. Where it stands

### 7.1 Clocks per instruction and speed, before and after

"Before" is commit `f36c392`, "after" is this session's tree. MIPS here is 85.13 MHz divided by the clocks
per instruction of the load: a number for comparing rows of this table, not a benchmark's MIPS.

| Load | 68020, and 68030 with translation off: before and after | MIPS | 68030, translation on: before | MIPS | after | MIPS | Faster by |
|---|---|---|---|---|---|---|---|
| `bench_c` | 4.425 | 19.24 | 5.137 | 16.57 | 4.556 | 18.69 | 12.8 % |
| `cc` | 5.157 | 16.51 | 5.754 | 14.80 | 5.283 | 16.12 | 8.9 % |
| `dhry` | 5.530 | 15.40 | 6.372 | 13.36 | 5.750 | 14.80 | 10.8 % |
| `os` | 5.640 | 15.09 | 6.026 | 14.13 | 5.669 | 15.02 | 6.3 % |
| `copy` | 6.814 | 12.49 | 8.042 | 10.59 | 6.986 | 12.19 | 15.1 % |
| `mem` | 8.858 | 9.61 | 11.031 | 7.72 | 9.351 | 9.10 | 18.0 % |
| `fp` (FPU builds) | 11.991 | 7.10 | 12.150 | 7.01 | 12.029 | 7.08 | 1.0 % |

The 68020 build and the 68030 with translation off did not change: nothing that was kept helps them.
The identity map and the library-shaped map give the same numbers (`mem` differs by 7 clocks).

**What to expect on the board** (an estimate, not a measurement): with a library's translation on, the
68030 build should come from about 9 % behind the older 68020 file to within about 1 to 2 % of it on a
Dhrystone, if the board's Dhrystone behaves as the `dhry` load does (29,980 times 1.108 is about 33,200
against the 32,946 of the older 68020 file), and its memory test from 23.8 to about 28 MB/s if it
behaves as `mem` does. Against today's 68020 build of the same commit the 68030 with translation on stays
0.5 to 5.6 % behind (section 4).

### 7.2 Size and timing

Both builds have the FPU and the IDE board (`syn/carol/build.sh`, `carol68k_030_fpu_rise` and
`carol68k_020_fpu_rise`), eight seeds each, limit 11.75 ns.

| Build | Cells | Left of 24,288 | Flip-flops | Block RAMs | DSPs | Worst path, seeds 1 to 8 (ns) | Margin (ns) |
|---|---|---|---|---|---|---|---|
| 68030 with MMU, FPU and IDE | 23,420 (before: 23,433) | 868 | 9,490 | 50 | 8 | 10.32, 10.27, 10.96, 10.70, 10.87, 10.58, 10.35, 10.69 | 0.79 to 1.48 |
| 68020 with FPU and IDE | 19,287 | 5,001 | 8,057 | 48 | 8 | 10.07, 9.67, 10.11, 11.10, 10.79, 9.74, 10.03, 9.72 | 0.65 to 2.08 |

All sixteen placements meet 11.75 ns with more than the 0.5 ns that is wanted. The 68030 build's worst
paths start in the table search's address, the block's address register, the core's fetch address, the
user stack pointer, the multiplier, the instruction cache's read-back and the SDRAM controller's state:
none in form L's registers. Judged as the later overclocks will be (worst path over the clock period),
form L costs nothing: the first four seeds gave 10.26 to 11.34 ns before and 10.27 to 10.96 ns after.
The 68020 build's text is unchanged, so its placements are those of the design before.

Of the 868 cells left in the 68030 build, 300 are kept for the cache switch and the speed control, which
leaves 568 for anything else.

## 8. Questions for the owner (O-370 to O-376)

| # | Question | Recommendation |
|---|---|---|
| O-370 | **Which files gave the board's 9 %?** The simulation explains a difference of that size only by translation being on (xSysInfo says "MMU 68030 (In use)") and by the 68020 file being the older one without FPU and IDE. Two runs on the board would settle it: today's `carol68k_020_fpu_rise` and the 68030 file from the same disk and the same boot, and the 68030 file once more with the MMU known to be off (a boot without the MMU library). | Do both runs with the next files; they also show whether xSysInfo's three numbers move together (all three ratios were 0.910, which the simulation does not explain). |
| O-371 | **The next board files have form L in them** (`FAST` is 15 by default; `syn/carol/build.sh` refuses any other value for a file that goes to a board). The files the tester has were built with `FAST` 3. | Yes: build the next 68030 files with it, and have the MMU tests of the hand-over folder run again on them. If a board shows a fault with translation on, a file with `FAST` 3 is the way back and tells whether form L is the cause. |
| O-372 | **Overlap of the core's states** (the pipeline study's forms b1 and b3): 7 to 17 % on both processors, for 500 to 900 cells and a longer worst path. It does not fit the 68030 build beside the FPU and the IDE board once 300 cells are kept back. | Not at 12x in the full build. Take it up with the higher clocks, where the core's paths are reworked anyway, or for a build without one of the two. |
| O-373 | **The predictor's store rule** stays as decided (`PRED_WCMP` 0). An exact rule would give about 3 % on `bench_c`, on both processors, and needs a signal from the adapter and a rule for translation. | Leave it. The gain is small against the care it needs, and it is the kind of guess the standing rule (W-1) is wary of. |
| O-374 | **A read of a recent line in 2 clocks (R2):** 3.4 to 6.4 % on both processors for few cells, by taking the data from the cache memory without the register behind it and deciding the hit in the first clock. It moves the block RAM's delay in front of the core's data input. | A session of its own, measuring the worst path first, after the cache switch and the speed control are in. It is the best gain per cell that is left for both processors, but it competes with the higher clocks for the same margin. |
| O-375 | **What is left of translation's cost** (0.5 to 5.6 %: writes and fetches at +1): W0 and F0 would bring it to nearly nothing, at a risk to the worst path. | Wait for the board's numbers with form L. If the 68030 with a library's translation on is within 2 % of the 68020, leave it. |
| O-376 | **L0** (2 to 5 % on both processors for 751 cells and about 0.5 ns) was thrown away because it leaves 117 cells. Is the reserve of 300 cells worth more than it? | Yes, keep the reserve. R2 aims at the same clocks for far fewer cells. |
