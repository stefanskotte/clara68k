# tb/boot: a real Kickstart on the complete design

Row A7, branch `a7-kick`, 24 December 2026. Until this bench no ROM of the
Amiga had run through `rtl/adapter/b64_top.v` in simulation: `tb/kick` runs
the core alone with both ports answered in one clock, and `tb/adapter` runs
this project's own test ROM.

| File | What it is |
|---|---|
| `tb_boot.cpp` | The bench: `b64_top.v` with its pins, the SDRAM model (`tb/adapter/sdram_model.h`) and the Amiga side. Its header lists the settings |
| `boot_model.h` | The Amiga side: the adapter bench's model (`tb/adapter/amiga_model.h`: 7M, switches, the 68000 bus and its checker, E, the CIAs' timers, the interrupt lines, RESET) with the devices of an A500 in place of the test ROM's: Chip RAM and its mirror, the ROM and the overlay, the CIAs' event counters and port inputs, the custom chip registers a boot needs, the beam and its interrupt, boards in the autoconfig chain |
| `Makefile` | The build. The base class is made from `amiga_model.h` at build time (its device functions virtual, its private part protected); `MODEL=` takes another one, `SRC=` another tree's design, `VPAR=` parameters of `b64_top`, `OUT=` the build directory |
| `rom/slot.s` | A small ROM of this project's own: Chip RAM and a custom chip register written and read back, the result on the serial port. Seconds, where a Kickstart needs ten minutes |
| `uae_ref.py` | The reference: the same ROM in the owner's WinUAE port, as a black box, through its gdb server; prints the same structures, saves Chip RAM, fast RAM and a picture |

Nothing of a Kickstart or of DiagROM is in the repository: the ROMs are
taken by path, run as black boxes and not disassembled. What is reported is
what exec wrote into its public structures and what the processor and the
bus did.

## How it is run

```
make -C tb/boot                                       # build/boot/tb_boot
build/boot/tb_boot ~/Devel/m68k-docs/rom/kick40063.rom max=400000000
make -C tb/boot OUT=boot_o2l2 VPAR="-GPHASE_OFS=2 -GDTACK_LAT=2"
build/boot/tb_boot build/boot/slot.bin diag=1 max=6000000 gary=44
python3 tb/boot/uae_ref.py ~/Devel/m68k-docs/rom/kick40063.rom $PWD/build/boot/uae31 seconds=25
```

A Kickstart needs about 390 million clocks (4.6 s of the machine's time,
ten to twenty minutes here) to build exec in fast RAM: the ROM runs from the
Amiga's bus, and Kickstart's own delay loops take most of that.

## What the model has and has not

It has what `tb/kick` has (see that file's head) and the adapter bench's
bus. It has no copper, no bitplanes, no blitter that blits, no audio, no
keyboard (a disk since session A7-guru, below). Display DMA takes no slots unless `waits=` is set (then
at random). So a boot shows that the design carries the system through
exec's start, autoconfiguration, the boot ROM and the first libraries; it
shows no picture.

## The floppy, interrupts and the checks of session A7-guru (26 December 2026)

Added to find the alert that a board showed while it started from a floppy (`docs/LOG.md`, session A7-guru).

- **`df0=FILE`**: a disk image of 901,120 bytes in drive 0, write protected. The model (`boot_model.h`) has the
  drive's lines on the two 8520s (select, motor, step, side, ready, track 0, change, the index pulse on CIA B's
  FLAG), the tracks as MFM, Paula's disk DMA into Chip RAM with word sync, DSKSYN and DSKBLK. `fdbit=N` is the
  length of a bit cell in system clocks (170), `fdpos=N` where the disk stands at the start. No image is in the
  repository. `make -C tb/boot fdcheck ADF=path` reads every track through the model's DMA from three starting
  places and decodes it with a decoder of its own (`fd_check.cpp`): 480 reads, no fault, is the expected end.
- **Interrupt acknowledges are answered as an A500 answers them** (the default; `iack=0` gives the adapter
  bench's VPA): Gary decodes the address only, so the cycle at `$FFFFFx` is a read of the ROM's last words with
  DTACK, and those words hold the numbers of the autovectors.
- **`irqrand=N`** with `rom/irqs.s`: two tasks, six levels, requests at random, switches from interrupts.
  **`rom/ae.s`** prints the frame of an address error in six cases.
- **`node=HEX`** prints the exec node at an address (whose task it is).
- **`stopae=1`** stops the run three million clocks after a bus error or address error exception, and at a RESET
  instruction (an alert ends in one).
- **`shadow=1`** keeps every byte the core writes to the SDRAM and compares each fetch and each data read of
  the SDRAM with it. A fetch that differs more than 40 clocks after the last write to its long word is a stale
  instruction cache; a data read that differs is a stale data cache.
- **`fork=N forkat=CLK out=NAME`**: at clock CLK (385,000,000 is just before Kickstart 3.1's first read of the
  disk) the process copies itself N times, one copy after the other, each with the disk at another place of its
  turn. Eight variations of the disk phase then cost one start of exec. Output in `NAME_i.txt`.
- **`iackat=CLK iackval=HEX`**: a fault for experiments: the first interrupt acknowledge after CLK reads the
  word HEX instead of the ROM's.
- **`pctrace=LO-HI`** prints the instructions that begin in that range of addresses (`pctall=1`: every one,
  not only the first of each address) and every CIA bus cycle made while such an instruction is in progress;
  **`pchit=HEX`** reports when an instruction begins at that address. This is how the bus accesses of a piece
  of ROM are seen without reading the ROM.
- **CIA A's time-of-day counter** counts one tick per frame of the model. `todrate=N` changes that to N
  thousandths of a tick per frame (1000 is the default; 0 is no ticks; the ticks stay on frame boundaries, so
  this cannot make 60 Hz), `toddrop=N` leaves out every Nth tick, and `todstrict=1` stops the counter from a
  write of its high or middle byte until its low byte is written, as an 8520 does. `todlist=A,B,...` gives
  each copy of a `fork=` run its own `todrate`.
- **`dropat=CLK ciadrop=REG.N[,REG.N...]`**: after CLK, CIA A loses the Nth write to register REG (hex); with
  `fork=`, each copy takes one entry of the list. With a counter that gets no tick, or whose low byte is never
  written under `todstrict=1`, Kickstart 3.1 calls `Alert()` from its start-up task (the log entry of
  26 December 2026 has the table).
- A build against the tester's source (commit 2247d61, checked out under `build/`): `SRC=`, `OUT=`,
  `XCF=-DOLD_Z2`, `ARTL=` its file list, `VPAR="-GPHASE_OFS=1 -GDTACK_LAT=3"`; run it from that tree (the
  microcode is loaded by relative path).

## The interrupt behind the access that takes its request away (session Q1, 27 December 2026)

Every run checks the rule of `docs/ADAPTER_SPEC.md` 6.1 with `tb/adapter/irq_check.h`, as the adapter's bench
does, and its last lines count the interrupts that were decided at the end of the instruction whose access to
INTENA, INTREQ or a CIA then followed, in such an access's first three clocks, and later (an error). `late=N`
prints the first N of them in full (default 6), each with `latecyc=N` bus cycles from the access on (default
18; 400 show what a ROM's handler does and when the request is served). `strict=1` is the rule as it was
before the session: every acknowledge that finds the lines changed is an error. A build of the 68030
(`make MMU=1`) is compiled with `TB_MMU`, so that the access's first clock is the core's own request in front
of the MMU block. The printed bus cycles hold the data of a ROM's fetches: such output stays in `build/`.

## The Amiga's answer in step with 7M (`gary=`, `slot=`)

The adapter bench's model answers a fixed time after AS and keeps read data
on the bus while the strobes are low. With that model a cycle that the
adapter makes one clock of 7M longer than a 68000 would costs time and
nothing else, whatever `DTACK_LAT` and `PHASE_OFS` are. The board's results
of 24 December 2026 say otherwise (`docs/LOG.md`), and `gary=G` models what
they point at:

- DTACK falls G ns after the rising edge of 7M that begins S4. A 68000
  takes it at the falling edge 70.5 ns later if it is there 10 ns before,
  so up to G = 60.5.
- Read data from Chip RAM and the custom chips is on the bus only in the
  processor's slot: until `slot` ns (default 60) after the falling edge at
  which a 68000 would have taken it. Later the bus carries random data.

- `gmiss=N`: one cycle in N, at random, has its DTACK 12 ns later still: an
  answer that is late only now and then.

This is a model of a hypothesis, not of a measurement: G on a real A500 is
not known here, and that the data is gone a clock later has not been
measured. What the model shows is which settings behave like a 68000 for
which G.

## Results (24 December 2026)

Where the adapter still takes DTACK in the clock a 68000 takes it, on the
bench's delays (the 7M buffer 6 ns, inputs 2.5 ns, outputs 8 ns), for
`PHASE_OFS` + `DTACK_LAT`:

| Sum | Pairs run | Last G with 4-clock cycles | Against a 68000 (60.5) |
|---|---|---|---|
| 7 | 4/3, 3/4 | 24 ns | 36 ns stricter |
| 6 | 3/3 (the default), 4/2, 2/4 | 36 ns (37.7) | 24 ns stricter |
| 5 | 3/2, 2/3, 1/4 | 48 ns | 12 ns stricter |
| 4 | 2/2, 1/3 | 60 ns | the same |
| 3 | 1/2 | 70 ns or more | at least 10 ns laxer: the checker objects from G = 62 |

`PHASE_OFS` 4 breaks the bus rules on the bench's delays with any
`DTACK_LAT` (the outputs are a system clock early), as the adapter bench's
must-fail run shows.

Where the adapter's outputs lie against 7M (`PHASE_OFS`, with the delay of
7M to the adapter, `buf7`, swept from 0 to 30 ns; the bus checker's first
objection at both ends is the E clock's edge, which must come 0 to 55 ns
after 7M's edge, and the strobes follow the same grid):

| `PHASE_OFS` | 7M delays without a checker message | With the bench's 6 ns: from the early edge, from the late edge |
|---|---|---|
| 4 | 10 ns and more | outside (4 ns short) |
| 3 | all of 0 to 30; by the step of 11.75 ns: about -3 to 56 | 9 ns, 50 ns |
| 2 | all of 0 to 30; about -15 to 44 | 21 ns, 38 ns |
| 1 | all of 0 to 30; about -26 to 33 | 32 ns, 27 ns |
| 0 | up to 20 ns | 44 ns, 15 ns |

In none of these runs was read data lost at the late end (the slot's 60 ns
are this model's guess, so that says little about a real machine).

Kickstart 3.1 (40.63), 512 KB Chip RAM, the 68020:

| Setting | The Amiga's DTACK | Result |
|---|---|---|
| 3/3, today's main | the adapter bench's (294 ns after AS, data stays) | exec in fast RAM at 4.57 s, no checker message, every cycle 5 clocks of 7M |
| 2/2 | `gary=36 gjit=1.6` | exec in fast RAM at 3.75 s, every cycle 4 clocks, no read lost |
| 3/3 | `gary=37.2 gjit=0.6` (at the limit) | 443,190 of 4.67 million cycles take 5 clocks; 1 of the first 6 Chip RAM reads is taken after the slot; Kickstart stops in its error loop at $F80422, the background colour $0F0, no ExecBase |
| 3/3 | `gary=36 gmiss=3000` | 2,200 of 6.6 million cycles take 5 clocks; 5 of 12,629 chip bus reads lost; at 2.40 s a line F exception from an instruction at $00095C (not code), then the same loop with the colour $FE5, no ExecBase |
| 2/2 | `gary=36 gmiss=3000` | no cycle of 5 clocks, no read lost; exec at $00200810, 8 libraries, 7 devices, the tasks waiting as in the reference (WinUAE), LastAlert empty, at 4.9 s |

## The 68030 build (`MMU=1`), 24 December 2026 (row A20, session S8)

The slot check with the two timing pairs that take DTACK where a 68000 takes it, given as build settings
(`VPAR`), not as defaults: the two constants' defaults are in `rtl/adapter/b64_top.v` only and were not touched.

```
make -C tb/boot MMU=1 OUT=boot030_o2l2 VPAR="-GPHASE_OFS=2 -GDTACK_LAT=2"
make -C tb/boot MMU=1 OUT=boot030_o1l3 VPAR="-GPHASE_OFS=1 -GDTACK_LAT=3"
make -C tb/boot MMU=1 OUT=boot030_o3l3 VPAR="-GPHASE_OFS=3 -GDTACK_LAT=3"
build/boot030_o2l2/tb_boot build/boot030_o2l2/slot.bin diag=1 max=6000000 gary=56
```

| Pair | `gary=56` (the check's setting) | Last G with every cycle in 4 clocks | 7M delays (`buf7`) without a checker message, at `gary=56` |
|---|---|---|---|
| 2/2 | PASS: 73,236 cycles of 4 clocks, none longer; 5,766 chip bus reads, none taken after the slot | 61 ns (62 fails); the bench's checker says from 60.5 on that a 68000 would not have taken it | all of 0 to 42 ns tried |
| 1/3 | the same numbers | the same | 0 to 30 ns; at 36 ns the E clock's edge lies 66.7 ns after 7M's (0 to 55 allowed) |
| 3/3 (today's default) | fails, as it must and as the 68020 build does: all 64,758 cycles take 5 clocks, all 5,746 chip bus reads are taken after the slot | | |

So against the check's 56 ns both pairs have 5 ns on the late side, which is a 68000's own limit, and the 68030
build behaves here exactly as the 68020 build does (the table above: sum 4, "the same"). The two pairs differ
only in where the adapter's outputs lie against 7M, as for the 68020. Nothing in the 68030 build argues for
one pair over the other.

Kickstart 3.1 (40.63) on the 68030 build with each pair and `gary=56`, 400 million clocks: with both, exec
40.10 in fast RAM (ExecBase $00200810), AttnFlags $0007, 8 libraries, 7 devices, the same three tasks waiting,
LastAlert empty; 6,954,952 cycles of 4 clocks and none longer, none of 35,550 chip bus reads taken after the
slot, no checker message.

**After session S9** (24 December 2026, the faster form of translation in the 68030 build; the constants'
defaults untouched, the pairs again given as build settings): the slot check and Kickstart 3.1 were run again
with 2/2 and 1/3, and with 3/3 for the slot check. Every number above is the same: 73,236 cycles of 4 clocks
and 5,766 chip bus reads with none taken late for both pairs, 64,758 cycles of 5 clocks with 3/3; Kickstart
with both pairs to exec 40.10 at $00200810, AttnFlags $0007, 8 libraries, 7 devices, the same three tasks
waiting, 6,954,952 cycles of 4 clocks, none of 35,550 chip bus reads taken after the slot, no checker message.
(Kickstart runs with translation off, where the 68030 build's clocks are the 68020's.)

## The default is 1 and 3 (26 December 2026, row A20, session S8's second part)

`PHASE_OFS` 1 and `DTACK_LAT` 3 are the 12x defaults in `rtl/adapter/b64_top.v` since this day, for the 68020
and the 68030 build alike (`docs/ADAPTER_SPEC.md` 4.4 has the boards' results and the reason). So `make -C
tb/boot check` passes on the source as it is, for both processors; until now it failed on the default, on
purpose. Every run of this Makefile prints the processor under test in its first line: without `MMU=1` the
68020, with it the 68030 with its MMU block.

| | `make -C tb/boot check` (the 68020) | `make -C tb/boot MMU=1 check` (the 68030) |
|---|---|---|
| The default, DTACK 56 ns after S4's rising edge | passes: 73,236 cycles of 4 clocks of 7M, none longer; 5,766 chip bus reads, none taken after the slot; the ROM's `PASS 0008` on the serial port | the same numbers |
| The must-fail build, 3 and 3 (`build/boot_o3l3`, `build/boot030_o3l3`) | fails, as it must: 64,758 cycles of 5 clocks, 5,746 chip bus reads, all taken after the slot | the same numbers |

Kickstart 3.1 (40.63) on the whole design with the default, `make -C tb/boot [MMU=1] run ARGS="max=400000000
gary=56"`, 400 million clocks (4.70 s of the machine's time):

| | The 68020 | The 68030 with its MMU |
|---|---|---|
| exec | 40.10 at `$00200810` | the same |
| `AttnFlags` | `$0003` | `$0007` |
| Libraries, devices, tasks waiting | 8, 7, console.device, trackdisk.device and input.device | the same |
| `LastAlert` | empty | empty |
| Cycles answered with DTACK | 6,955,137 of 4 clocks of 7M, none longer | the same number |
| Chip bus reads | 35,553, none taken after the slot's data had gone | the same |
| The bus checker's messages | none | none |

The two builds make the same bus cycles to the last one: Kickstart runs with translation off, where the
68030's clocks are the 68020's.

## The chip bus's slots (`agnus=1`; session R1, 28 December 2026, row A25)

Without it the model answers every cycle to Chip RAM and the chip registers as soon as `gary=` allows. With
`agnus=1` it keeps the chip bus's time: slots of two clocks of 7M (a colour clock), 227 to a line; a cycle of
the processor to Chip RAM or a chip register is answered only in step with them, and not in a slot that the
chips use themselves. Modelled from the Amiga Hardware Reference Manual's description of the DMA time slots:
the four refresh slots of a line, and the bitplane DMA of the display the program sets up (BPLCON0's number of
planes and its hires bit, DDFSTRT and DDFSTOP, DIWSTRT and DIWSTOP for the lines, DMACON's two enable bits;
low resolution takes the slots of 8 in the order -, 4, 6, 2, -, 3, 5, 1, high resolution 4, 2, 3, 1). VPOSR
and VHPOSR give the slot of the cycle that reads them. Not modelled: the copper, the blitter, sprites, audio
and disk DMA.

| Setting | Meaning |
|---|---|
| `agnus=1` | The slots as above |
| `cckph=N` | Where the slots lie against the first cycle (0 or 1 clock of 7M) |
| `ivcyc=1` | A line for every cycle inside a measured interval |

**Intervals.** A program times itself as on a real machine, by reading the beam with one long word at $DFF004.
The bench notes the two cycles of every such read, and for the stretch between two of them prints a line
`iv N:` with: its length in clocks of 7M; the clocks a perfect 68000-style master would have needed for the
same cycles (each at once behind the one before, waiting only for the slots); the cycles by kind; the clocks in
the cycles (4 each), lost to DMA slots, lost to the grid of the slots, and other waits; the clocks without a
cycle, divided into the time a request stood, the hand-over between two accesses, settling time and time the
core did not ask; what the core waited for meanwhile (the queue full, the queue emptying before a read, its
own cycle); system clocks and instructions. At the end the bench prints how many system clocks passed from
the end of an access on the Amiga bus to the next request (a histogram).

`tools/chipprobe` is the program for it: 18 drawing loops into Chip RAM with 0, 4, 5 and 6 bitplanes of
display DMA (`make -C tools/chipprobe`, then `build/boot030/tb_boot build/chipprobe/rom.bin diag=1 agnus=1
chipzero=1`; `tools/chipprobe/report.py` makes the table, of one run or of two side by side). The same loops
as a floppy for a real machine: `make -C tools/chipprobe adf`. On the owner's A500 (Kickstart 3.1, the 12x
file of commit cfb64c8, 28 December 2026) the floppy's numbers are the bench's within 0.25 %, the loop
`empty` left out (`docs/LOG.md` of that day).
