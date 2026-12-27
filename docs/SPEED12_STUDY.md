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
  an experiment for the board that settles it (section 7).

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
| P | Overlap of the core's states (the forms b1 and b3 of `docs/PIPELINE_STUDY.md`) | both: 7 to 17 % | 500 to 900 | high | no | not built: more than the room; for the owner (O-372) |
| S | A finer rule for when a store makes the predictor's guess void | both: about 3 % on `bench_c` | about 60 | medium | no, if the rule is exact | not built: the owner decided `PRED_WCMP` stays 0; a question (O-373) |

Sections 4 to 6 say what happened to each.
