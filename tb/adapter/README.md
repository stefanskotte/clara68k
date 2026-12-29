# The adapter's test bench

`make -C tb adapter` builds and runs everything here. Started in session
A2 (15 December 2026); session A3 added interrupts, the CIA timers, the
second bus master, HALT and BERR from outside, and the fault register;
session A4 added the SDRAM model, an expansion board behind the adapter
in the autoconfig chain, the marks and the bench c measurement;
session A5 added the random test of the caches, the caches' event
counters and the cache cases of the test ROM; session A7 added the
check of the debug channel, the small ROM, the builds of the board's
step 3 and a bitstream loaded in the middle of a run.

| File | What it is |
|---|---|
| `tb_adapter.cpp` | The bench: `rtl/adapter/b64_top.v` (the real top level, with its pins) in Verilator, and the model of the Amiga side. Its header lists the settings |
| `amiga_model.h` | The model of the Amiga side and the bus checker |
| `dbg_check.h` | The bench's side of the debug channel (specification 15.1): decodes the serial pin, sends commands, compares the printed trace and counts with the model's own record of the bus cycles |
| `sdram_model.h` | The model of the SDRAM and its rule checks |
| `rom/rom.s`, `rom/rom.ld` | The test ROM, a program of this project's own at `$F80000` |
| `rom/rom.exp` | The text the test ROM must print |
| `link_check.h`, `rom/link.s` | The ROM link (specification 8.1): a small ROM that reads a window of the ROM space in every way a program does, with interrupts arriving, and the list the bus cycles must equal |
| `rom/fputime.s` | A small ROM for the build with the FPU: the timing loops of the 68882 probe, run from fast RAM; the bench counts each instruction's clocks (`iprof=1`). Not part of the regression: `tb/fpu/chiptime.sh` runs it (`docs/FPU_ARCH.md` 10.6) |
| `irq_check.h` | The rule for an interrupt around an access that takes its request away (specification 6.1), checked in every run of `tb_adapter` and `tb_boot` |
| `gap_check.h`, `rom/nogap.s` | No pause between two accesses on the Amiga bus (specification 4.11, session R1): a small ROM that writes and reads Chip RAM and chip registers from fast RAM in eight phases, and the list its data cycles must equal (order, strobes, the writes' data), with the cycles that must begin in the clock of 7M in which the one before ends. `nogap=1`. It also holds this design's 100 ns from a new function code to AS, wants at least 8 accesses to begin late from an idle bus (what shows a missing late start at the test speeds), and prints where in 7M's period the accesses from an idle bus began |
| `rom/irqoff.s` | A small ROM for that rule (session Q1): from fast RAM with warm caches, an interrupt request at every clock around the write that disables it; the bench notes for every trial when the request reached the pins and the core, when the core decided and when it acknowledged (`irqoff=1`) |
| `rom/dbg.s` | A small ROM that brings the machine into the situations that stop the debug channel's trace |
| `tb_decode.cpp` | Unit test of `rtl/adapter/b64_decode.v` against the memory map |
| `tb_cache_rt.cpp`, `cache_rt.v` | The random test of the caches: the two ports without the core (section below) |
| `pll_sim.v` | Stand-ins for the PLL and the clock gate (builds above 12x) |
| `ecp5_sim.v` | A simulation stand-in for the one FPGA cell the top level instantiates |
| `run.sh` | The list of runs |

## How time is modelled

The bench's clock is the 85.13 MHz system clock; 7M is derived from it, so
that one clock of 7M is exactly 12 system clocks, as on the board. Time is
kept in nanoseconds:

- system clock edge k is at k x 11.7475 ns at the FPGA's clock pin;
- the FPGA's registers see their inputs 2.5 ns after that (the clock's
  way into the device);
- the FPGA's outputs change at the socket 8 ns after the edge (clock to
  pin, and the bus switch; setting `tco`);
- 7M rises at system clock `phase` of every 12 (setting `phase`, 0 to
  11; `skew` moves it by nanoseconds), and the FPGA's 7M pin shows it
  6 ns later (the Schmitt buffer; setting `buf7`). The pin is sampled
  half a system clock after the edge, as the adapter does it.

With these values the adapter's grid constant `PHASE_OFS` is 3. The real
board's value is found on hardware (session A7).

**Above 12x** (session A9): the bench is built with `-DMUL=14` and the design
with `-GMUL=14` (`tb_adapter_14`). The 12x clock and 7M stay as above; the
bench also plays the PLL: it takes the edges of the design's reference
(`ref14`), waits, raises LOCK and puts an edge of the 14x clock `pll` ns
(default 3) after each reference edge, with 6 more in between. A reference edge that
is not where the last ones were is an error ("the PLL's reference moved
against 7M"). `pll` stands for the routing to the PLL, the PLL's error and the
difference of the clock trees: D in section 3.1 of the specification. The
SDRAM loop delay `sdd` is 4 by default there, for the rising capture edge.
Variants: `_14cl2` (CAS latency 2), `_14fall` (falling capture edge),
`_14ref3`, `_14ref5` (other `REF_STEP`/`PHASE_OFS` pairs), `_14lat4`
(`DTACK_LAT` 4), `_14ofs` (a wrong `PHASE_OFS`: must fail). 16x is not simulated.

## The SDRAM model (`sdram_model.h`)

Written from the IS42S16160J datasheet (speed grade -6); its header lists
every rule. It decodes the command at each rising edge of the SDRAM's
clock, keeps the four banks' open rows, the mode register and the
memory (random contents at power-up), and objects when a rule is broken:
the power-up sequence (100 µs, precharge all, two refreshes, mode
register); activate into a bank that is open; read or write without an
open row or sooner than tRCD after the activate; tRP, tRAS (minimum and
maximum), tRC, tRRD, write recovery before a precharge, tMRD; refresh
with a bank open; 8,192 refreshes in every 64 ms; a read or write that
is cut by anything but a burst stop, a new read or a precharge; data
driven by the adapter while the SDRAM drives; a mode other than the one
the specification names. A message is `CHECK [time, SDRAM]: ...` and
counts as a checker error.

Read data is on the pins from tAC (5.4 ns, setting `tac`) after the
clock edge until tOH (2.5 ns) after the next one, and random in
between, so a capture outside the valid window reads wrong data. The
bench looks at the pins where the adapter's registers do: at each
rising edge of the system clock and half a period later.

The SDRAM's clock edge is half a system clock after the adapter's edge
plus `sdd` ns: the delay of the clock on its way out of the FPGA plus
that of the data on its way in (first value 0). With the falling-edge
capture (the default build) the test passes up to `sdd=6` and fails at
7; the build `tb_adapter_re` (rising-edge capture, `SD_RD_EDGE=1`)
passes from 4 to 9 and fails at 2. The calculation is in the
specification, section 12.4.

## The model

| Part | Behaviour |
|---|---|
| Bus switches | The model sees a signal only if the adapter drives it and the switch for it is on. A strobe driven low behind a switch that is off is an error |
| Decoder | `$000000`-`$1FFFFF` Chip RAM (512 KB; the ROM instead in the low 512 KB while the overlay is on); `$A00000`-`$BFFFFF` the CIAs, answered with VPA; `$DFF000` custom chip registers; `$F80000` ROM (a 256 KB image appears twice); `$F00000` the bench's registers; `$F10000` answers with BERR; `$F20000` answers never; everything else DTACK and random data, counted as "unmapped" |
| DTACK | Low `dtack` ns after AS (first value 294), high 30 ns after AS. `wbase` and `waits` add whole clocks of 7M, the second at random per cycle, as display DMA does |
| Read data | Random until `data` ns after AS (first value 400, plus the wait clocks), then the real data until 15 ns after the strobes go high. The data pins of the FPGA see random levels when nobody drives them |
| Chip RAM | Random contents at power-up. A write takes the data when the strobes go high |
| Overlay | CIA-A port A bit 0: on while the bit is an input or high, so on after every reset |
| CIAs | 16 plain registers each; the ports read their outputs back and their inputs high. CIA-A on D7-D0 when A12 is low, CIA-B on D15-D8 when A13 is low. A write takes the data when E falls; a read drives data from 60 ns after E rises, valid from 150 ns. Timers A and B count E (one-shot and continuous, latch, force load); the interrupt data register is cleared by a read, the mask register has its set/clear bit. CIA-A's request is the PORTS bit, CIA-B's the EXTER bit |
| Custom chips | `INTENA`/`INTENAR` and `INTREQ`/`INTREQR` with their set/clear bit, a beam counter that moves, and the serial data register `$DFF030`, whose low byte is the console |
| Interrupts | The level is the highest enabled request of `INTENA`/`INTREQ` (master enable bit 14), or a level the test ROM forces. The three IPL lines follow `ipl` ns later (first value 100), each line `iplskew` ns later still, at random or (`iplfix=1`) line 0 first and line 2 last. The acknowledge cycle is answered with VPA (autovector), with DTACK and a vector number on D7-D0, or with BERR, as the test ROM sets it |
| Second bus master | A device as the 68000's manual describes one: BR low, waits for BG and for AS and DTACK high, BGACK low, BR high, its cycles (4 clocks of 7M each, not modelled pin by pin), BGACK high. Started by the test ROM (it writes `$A500`+n to `$034010`+2n), or at random moments through the whole run (`brrand=N`: about every N clocks of 7M; it then counts up the word at `$034000`). One random request in eight is withdrawn without BGACK. `brearly=1` makes it take the bus without waiting for BG (a must-fail run) |
| Expansion board | A board of the model's own behind the adapter in the autoconfig chain: it answers at `$E80000` while the adapter's `cfgout_n` is low and it is neither configured nor shut up (type `$C1`, product `$42`, manufacturer `$07DB`). Configured, it reads `$B64A` at its base and has a writable word at base+2. A cycle on the bus to `$E8xxxx` while `cfgout_n` is high is an error (the adapter's own registers must not appear on the bus) |
| RESET, HALT | Open drain with pull-ups. A low RESET resets the CIAs and custom chip registers and makes the second master let go. The model can pull RESET (and HALT) itself, HALT alone, and HALT together with BERR |
| The bench's registers | `$F00000` r: times the RESET line went high. `$F00002` w: pull RESET for n clocks of 7M, 40 clocks from now (bit 15: HALT too). `$F00004` w: the test is over, with this result. `$F00008` r: length of the last RESET pulse the adapter drove, in clocks of 7M. `$F0000A` r: checker errors so far. `$F0000C` r: 1 once the adapter has driven HALT after power-up. `$F00010` w: how the acknowledge cycle is answered (0 VPA, 1 vector, 2 BERR); r: last acknowledged level and the count. `$F00012` w: the vector number. `$F00014` w: a forced interrupt level. `$F00018` r: edges of E so far. `$F00020` w: start the second master (bits 7-0 cycles, 14-8 clocks of 7M from now, 15 withdraw the request); r: its tenures. `$F00022` w: watch the read-modify-write pair at `$034200`. `$F00024` w: random requests, about every n clocks. `$F00026` r: withdrawn requests. `$F00028` w: pull HALT alone for n clocks, 8 clocks from now; r: tenures that ended while HALT was low. `$F0002C` w: bus errors come with HALT low too. `$F00030` w: note the word Chip RAM holds at `$03441E` now; r: that word `$F0003A` r: the bench's setting `sel`, for the small ROM. `$F0003C` w: the ROM link's phase (small ROM `link.s`; 0: the end of one). `$F00060` w: make the request of `$F00062` appear n quarters of a system clock after this bus cycle's end. `$F00062` w: which request (bit 15 set: these bits of `INTREQ`; else 1: CIA-A's timer A flag, 2: CIA-B's). `$F00064`, `$F00066` w: a trial's result and what it was, for the bench's table (small ROM `irqoff.s`). `$F00038` r: read cycles the ROM has answered (low 16 bits; the MapROM test sees that there are none while the image is active) |

## What the bus checker checks

Limits are those of the 8 MHz 68000 in the MC68000 User's Manual's timing
table, as `docs/ADAPTER_SPEC.md` section 4 lists them. Every message
names the time and the cycle's address.

Every cycle:
- AS falls 3 to 60 ns after a rising edge of 7M; the strobes go high 0
  to 62 ns after a falling edge.
- The address is driven, visible through its three switches, and stable
  from 30 ns before AS falls to 30 ns after AS rises. The function code
  is stable from 90 ns before AS, and never changes while AS is low.
- AS is low for at least 270 ns and high for at least 150 ns.
- A data strobe is never low without AS, and does not change during a
  cycle.
- **The cycle may end only if a 68000 would have ended it:** DTACK (or
  BERR) was low 10 ns before the falling edge of 7M one clock before the
  strobes went high. The checker also counts cycles that a 68000 with
  30 ns to spare would have ended a clock earlier ("recognised a clock
  late"); these are not errors.
- Read: the strobes fall with AS and are low for 270 ns;
  the data was valid 10 ns before the edge where the cycle ends. The
  adapter does not drive the data bus while the Amiga does.
- Write: R/W falls at least 20 ns after the address and at most 20 ns
  after AS, and 80 ns before the strobes. The strobes fall 3 to 60 ns
  after a rising edge and are low for 140 ns. The data is driven on all
  16 lines with both data switches on, from 40 ns before the strobes
  fall to 40 ns after they rise, and does not change in between. R/W
  stays low 40 ns after the strobes.

E and VPA cycles:
- E changes 0 to 55 ns after a falling edge of 7M, is low for 6 clocks
  and high for 4, from the first clock on. The bench checks at the end
  that the number of E edges fits the run's length, so E never stopped,
  through every reset.
- VMA falls 0 to 70 ns after a falling edge, only in a cycle answered
  with VPA, while E is low, and at least 200 ns before E rises.
- The transfer is at E's falling edge with VMA low through all of E's
  high time. The strobes go high within 70 ns of that edge. Address and
  write data stay 30 ns after it, VMA 60 ns (the adapter's own rule:
  half a clock).

Reset:
- From the first moment RESET and HALT are driven low, and nothing else
  is driven and no switch is on, for exactly the power-up hold's number
  of clocks; then both are let go together.
- No cycle starts while RESET is low (for a reset from outside: later
  than one clock of 7M after it fell; this rule did not fire before
  session A3, see `docs/LOG.md`), and the adapter does not start
  driving RESET while a cycle runs. A cycle cut short by a reset from
  outside ends with the strobes high at a falling edge; its length is
  not checked (counted as "ended by reset").

Interrupts:
- The acknowledge cycle has function code 7, A23-A4 high, R/W high and
  both data strobes low, and its level (A3-A1) is the level the IPL
  lines ask for at that moment. So an acknowledge for a level that was
  only seen while the lines changed, or for a request the program had
  already taken away, is an error. One case is allowed since session Q1
  (specification 6.1): the lines asked for the level until a write to
  `INTENA`/`INTREQ` or a CIA access took the request away, and the core
  had decided to take it no later than two clocks after the first clock
  in which it asked for that access.
- The same rule from the core's side (`irq_check.h`, in every run): a
  decision to take an interrupt of level 1 to 6 in the fourth or a later
  clock of such an access, up to its acknowledge, is an error. The
  decision is the core's `evt_take` with a pending interrupt; the
  access's first clock is the core's own request (in front of the MMU
  block in the 68030). Every run prints how many interrupts were decided
  at the end of the instruction whose such access then followed, how
  many in each of the access's first three clocks, and how many
  acknowledges found the lines changed by that access. `strict=1` is the
  rule as it was before session Q1.

Bus arbitration:
- BG falls only while BR is low and no cycle runs, within 100 clocks of
  7M of BR, and goes high within 4 clocks of BGACK (or of BR going high
  again).
- While BG is low or BGACK is low the adapter drives nothing and has no
  switch on.
- With the watch on (`$F00022`): BG does not fall between the read and
  the write of a read-modify-write.

HALT:
- No cycle starts later than 2 clocks of 7M after HALT (alone) went low,
  until it is high again.

Also checked by the bench: the SDRAM clock pin is the inverted system
clock; the red LED (core halted, grid slipped) is off at the end (in a
build with the IDE board, where red is the disk light as well, the two
faults themselves are looked at, and the light by its rules: `tb/led`).

## The runs (`run.sh`)

- The test ROM at each of the 12 phases of 7M, once with the model's
  first timing and once with 0 to 3 random wait clocks per cycle.
- DTACK from 60 to 340 ns after AS in 10 ns steps (cycles without wait
  clocks up to two), random waits on top of an early DTACK, two wait
  clocks in every cycle, the 7M pin seen one system clock later, 7M
  2 ns early and late.
- Three runs that must fail, to show that the checker bites: read data
  that comes too late for a 68000; outputs 70 ns late; and a build whose
  grid is one system clock early.
- Interrupts: the IPL lines 60 and 120 ns apart at random, one after the
  other in 60 ns steps, and slow lines (280 ns).
- An interrupt request around the access that takes it away
  (`rom/irqoff.s`, session Q1; specification 6.1). The program runs from
  fast RAM with warm caches and with nothing else on the bus. A trial
  asks the model for a request a number of system clocks after a bus
  cycle that fixes the phase, runs a stretch of register instructions
  whose length sets the clock of 7M at which the write falls (48
  stretches: a rotate through X by 8 to 19 places, then 0 to 3 register
  instructions. The rotate takes one clock for each place, as execution
  time alone: no cache and no translation is in it, so twelve counts
  are twelve clocks in a row whatever the code around them costs, and
  every clock is met from 4 of the 48 stretches. The bench checks that
  every form met all twelve clocks, each with at least a third of an
  even share of its trials, and prints the shares; the stretches before
  this got their odd clocks from fetch effects and failed that check
  twice when the translation's speed changed),
  and then one of eight forms of code: exec's own form of Disable() and
  Enable() (levels 1 to 6), the write from a register with register
  instructions behind it, the write and a read of `INTREQR`, a MOVEM
  whose first word is the write, a divide in front and a multiply
  behind, the masks of CIA-A and CIA-B, and two Chip RAM writes still in
  the queue in front of it. The request moves clock by clock from before
  the write to behind its bus cycle's end. The handler sorts every
  interrupt by its return address: before the disabling write, behind it
  (it then reads `INTENAR` and the distance from the write's
  instruction), or behind the enabling one. An interrupt behind the
  disabling write must be within the variant's limit of words and must
  find the master bit clear. With `irqoff=1` the bench notes for every
  trial when the request reached the pins and the core, when the core
  decided, when the write's bus cycle ended and when the acknowledge
  came, prints the table per variant and fails on a trial it cannot
  sort and on a decision after the write's bus cycle has ended. Four
  runs: the full sweep (143,520 trials), and shorter ones (`sel=1`, a
  quarter)
  with the lines 60 ns apart, with lines that follow after 280 ns, and
  with random wait clocks and a second master. Four runs that must
  fail: the level not hidden (`fault=4`), no settling (`fault=2`), the
  first clock not hidden (`fault=32768`), and the checker's rule as it
  was before the session (`strict=1`). The third is not in the list of
  the 68030 with translation on (`MMU=1 IDENT=1`): there `b64_top.v`
  hides the level from the core's own request on, the port's first
  clock is covered twice, and the full sweep passes with the fault.
- A second master that asks for the bus at random moments through the
  whole ROM: about every 6, 20 and 90 clocks of 7M, with wait clocks and
  with a slow DTACK. One run that must fail: a master that takes the bus
  without BG.
- The SDRAM's loop delay (`sdd`) at 2, 4 and 6 ns and a slow access
  time (6 ns) with the falling-edge build, 4, 6 and 9 ns with the
  rising-edge build; one run each that must fail because the delay is
  outside the edge's window (7 ns falling, 2 ns rising).
- Runs with the fault register (below), which must fail.
- The random test of the caches: four seeds of 20 million clocks, two
  with the program-like mix, one without control events; one run that
  must fail for each of the caches' eight rules; and the test ROM with
  the six of those faults that it notices by itself.
- The builds of step 3 on the board (`docs/PLAN.md`, A7): `PHASE_OFS` 2,
  `PHASE_OFS` 4 with 7M seen one system clock later (with 7M as the
  model has it, 4 is the must-fail run above), `DTACK_LAT` 2 and 4 with
  seven DTACK timings each; every one also with random waits and the
  second master. The PLAIN build: the test ROM's text is right up to
  autoconfig, and the small ROM finds nothing at the boards' addresses.
- The debug channel: commands sent while the test ROM runs, and the
  small ROM once for each of the reasons H, S, W, G and E (B happens in
  every run of the test ROM, C at the end of every run). After the trace
  has stopped the bench resets the machine and the trace must run again.
- The ROM link (specification 8.1, requirement W-1): six runs of
  `rom/link.s` (plain, random waits, the second master, an early DTACK,
  `DTACK_LAT` 2 and 4) and two that must fail. The program reads the
  window `$FA0000`-`$FBFFFF` and the other ROM area at `$E04000` with
  byte, word and long word reads, even and odd, MOVEM, CMPM and memory to
  memory moves: from loops in fast RAM that hit the instruction cache,
  the same loops with the cache cleared in every round, and from loops in
  the ROM itself, with CIA-A's timer interrupting all the time, and with
  bus errors between the reads. `link_check.h` compares every cycle in
  the ROM space with its own list: address, strobes, number, order,
  nothing between the two halves of a long word; no fetch from the ROM
  while the program runs in fast RAM, never one from the window; and in
  straight code in the ROM every word fetched once. The model answers a
  read of the window with the number of reads before it, and the program
  checks that as well. A run needs at least 300 interrupts.
- A bitstream loaded under a running Amiga, at four moments: the adapter
  lets go of every pin for 1 ms (E stands still, a cycle may be cut off,
  an SDRAM row stays open), then a new adapter starts. Chip RAM keeps its
  contents, the SDRAM loses them. RESET and HALT must be low, the bus
  let go and the switches off from the first moment, and the test ROM
  must then pass from its start.

- **The 68030 build only (session S9): the faster form of translation**
  (`rom/xlat.s`, six runs: no waits, random waits, a second master, the
  SDRAM's loop delay with a second master, the build with the FPU, the
  build at 14x). The program has translation tables of its own in fast
  RAM, in which some pages are not mapped onto themselves, and asks for
  the cases in which a cache's answer before the translation would be
  the wrong one: a logical page on another's physical page (reads and
  fetches), every way of changing the translation behind a marked line,
  reads over two lines and two pages, code that runs over the end of a
  page, writes beside marked lines and into code, the supervisor's and
  the user's tables, a table by function code, a transparent translation
  register for one function code, translation off again. Its head says
  what each group of checks is; a failure reports the check's number.
  The copies that must fail are `tb/mmu30/mutants_s9.sh`
  (`make -C tb mmu-top-mutants`).
  Since session S9b the program has a seventh group (checks 701 to 716)
  for the data port's answers, which reach the core from two registers
  of `b64_ports.v` (`docs/ARCH.md` section 29): the block's own bus
  error at the end of a table search and from an entry of the
  translation cache, a write to a write-protected page, a long read
  over a page's end whose second part faults (the frame's data input
  buffer must hold the two bytes already read), the same read with
  both pages valid, and a table at an address that the Amiga answers
  with a bus error (one bus error must be counted, the search's own
  must not reach the core as a second); then a fetch's bus error, which
  is not the data port's: a jump to where the bus answers with a bus
  error (one more is counted), and words fetched ahead of the program
  from there while a read of a CIA register waits for the bus (none is
  counted). Its copies that must fail are
  `tb/mmu30/mutants_s9b.sh`.

**The debug channel in every passing run.** When the ROM has finished,
the counts in the adapter are compared with the model's (reads, writes,
fetches, VPA cycles, acknowledges, bus errors, grants; a cycle cut by a
reset may be missing on one side), the command `D` is sent, and each of
the cycles in every trace printed during the run must be the model's:
address, direction, strobes, data on the strobed lanes, function code,
how it ended, its length and the gap before it. Data read from a CIA is
not compared. The clock counts of the 117 runs that existed before
session A7 are the same with the debug channel as without it.

Every passing run also needs the SDRAM model silent, and runs 87 ms of
simulated time, more than the 64 ms in which 8,192 refreshes must
happen.

## Marks, the stopwatch and bench c

The test ROM writes to `$09000010` and above, where nothing is: such a
write makes no bus cycle and does not wait for the Chip RAM queue. The
bench sees it on the core's data port:

| Address | Meaning |
|---|---|
| `$09000010`, `$09000014` | Before and after eight Chip RAM writes (one MOVEM) from code in fast RAM. The bench reports the clocks between the two; more than 150 is an error (not in runs with a random second master, where the queue may be full for long) |
| `$09000018`, `$0900001C` | The same eight writes, then 20 loops of work in fast RAM: reported only |
| `$09000020` | Written by a loop in fast RAM; the bench counts those it sees while another master has the bus (BGACK low), and the ROM reads the count at `$F00034` |

The caches' events (`ev` of `b64_ports.v`) are counted by the bench, and
the test ROM reads the low 16 bits of each count as a word of the
bench's registers:

| Address | Count of |
|---|---|
| `$F00040` | instruction fetches answered as fast hits |
| `$F00042` | instruction fetches answered as ordinary hits |
| `$F00044` | instruction line fills started |
| `$F00046` | single long words read for a fetch (the instruction cache off or frozen) |
| `$F00048` | instruction lines made invalid by a data write |
| `$F0004A` | line fills thrown away because a write overtook them |
| `$F0004C` | data reads answered as fast hits |
| `$F0004E` | data reads answered as ordinary hits |
| `$F00050` | data line fills started |
| `$F00052` | data cache lines updated by a write |
| `$F00054` | single long words read for a data read (the data cache off, or frozen and the line not there; session C1) |

The run's summary prints the counts, and for the timed pass of bench c
how many fetches, data reads and writes took how many clocks. The
setting `cold=1` empties both caches (tags and recent-line registers)
at the start of the timed pass.

bench c (`bench/bench_c.c`, `build/bench/bench_c.bin`) is part of the
test ROM, which copies it to `$08010000` and calls it twice with the
stack at `$08030000`. The bench counts instructions and clocks from the
second time the instruction at `$08010000` runs until the instruction
at `$08000200` (the one after the second call), and prints clocks per
instruction with every run. The ROM checks the result, `$61FEF797`.

## The fault register

`build/adapter/tb_adapter_flt` is the same design built with
`B64_FAULTS` defined: `b64_top.v` then has a register `tb_fault` that
the bench sets from `fault=N`. Each bit takes one rule of the adapter
away, and the run must then fail. In every other build the register is
the constant zero and costs nothing.

| Bit | `fault=` | Rule taken away | Who objects |
|---|---|---|---|
| 0 | 1 | The IPL lines are passed on without the two looks one clock apart | checker: acknowledge for a level the lines do not ask for |
| 1 | 2 | No settling time after a write to the interrupt registers or a CIA access | the same |
| 2 | 4 | The level is not hidden from the core while such an access is in progress | the same |
| 3 | 8 | The bus is given away while the core's `d_rmw` is high | checker: grant inside a read-modify-write |
| 4 | 16 | Reads, register writes and fetches go to the bus before the queued Chip RAM writes | the test ROM (a read sees old data) |
| 5 | 32 | HALT from outside is not obeyed | checker: a cycle started while HALT was low |
| 8 | 256 | The SDRAM's precharge time is one clock, not two | SDRAM model: activate too soon after the precharge |
| 9 | 512 | Refresh at half the rate | SDRAM model: fewer than 8,192 refreshes in 64 ms |
| 10 | 1024 | SDRAM reads do not wait for the write buffer | the test ROM (code in fast RAM reads back what it has just written) |
| 11 | 2048 | Chip RAM writes are not queued | the bench's stopwatch (eight writes from fast RAM: 1,074 clocks, against 52) |
| 12 | 4096 | Fast RAM accesses wait while another master has the bus | the test ROM (the loop in fast RAM made no round while the bus was away) |
| 6 | 64 | A data write does not make the instruction cache's line invalid, and fetches are not held while a write is on its way | random test (a fetch gives the old word); the test ROM (self-modifying code) |
| 7 | 128 | Data reads do not wait for a pending write to their line | random test (a read gives old bytes) |
| 13 | 8192 | `cache_clr` is ignored | random test (a hit after the clear); the test ROM (no line fills after the clear) |
| 14 | 16384 | The instruction cache ignores its switch: always on, never frozen (until session C1: strict mode is ignored) | random test (a hit or a line fill with the cache off); the test ROM |
| 16 | 65536 | A line fill that a write overtook is kept | random test (a fetch gives the old word) |
| 17 | 131072 | Fetches are not held while a write to their line is on its way | random test; the test ROM |
| 18 | 262144 | `cache_clre` is ignored | random test (a hit in the cleared line); the test ROM |
| 19 | 524288 | A write does not update the data cache | random test (a read gives old bytes); the test ROM |
| 20 | 1048576 | A control register write is not signalled to the instruction cache (`map_chg`) | random test (a fetch from the map that was switched off); the test ROM (a routine that just ran from the image answers after MapROM is switched off) |
| 21 | 2097152 | The RESET line does not clear the load bit | random test (a write reaches the image); the test ROM (the register after the RESET instruction) |
| 22 | 4194304 | The reset vectors do not come from the image | random test (the vector reads after a reset); the test ROM (the warm start is not entered through the image's vector) |
| 23 | 8388608 | The RESET line clears the active bit | random test; the test ROM (the image's mark is not read after the RESET instruction) |
| 24 | 16777216 | A control register write needs no key | random test (a write that must do nothing changes a bit); the test ROM |
| 25 | 33554432 | Writes to the ROM's addresses go to the image while it is active without load | random test (the image changes); the test ROM (the mark is overwritten) |
| 26 | 67108864 | One data read of the window `$FA0000` is run twice on the bus (the first one, once) | the ROM link's list: a cycle too many |
| 27 | 134217728 | The last data read of the ROM is kept and answers the next one of the same address, as a data cache over the ROM would | the ROM link's list: cycles missing |
| 28 | 268435456 | A line fill leaves the line it replaces among the data cache's recent lines (session A8) | random test (a 3-clock hit gives the other line's bytes) |
| 29 | 536870912 | A data read over two long words in two lines is answered without looking at the second line's tag (session A8) | random test (the second part comes from another line) |
| 30 | 1073741824 | Only data reads over two long words do not wait for pending writes (session A8) | random test (a read gives old bytes) |
| 31 | 2147483648 | A write does not stop the instruction cache's look-up of the next line (session A8) | random test (a fetch gives the old word) |
| 15 | 32768 | The interrupt level is not hidden in the first clock of a data access (only from the second, through the registered decode) | `irqoff.s` since session Q1: the core decides in the access's fourth clock (the checker), and a register instruction further behind the write than the table allows is interrupted (the ROM's code `$104`). Until then nobody objected (session A6). With the 68030's translation on nobody does: `ipl_blk` covers that clock too |

### The cache switch's bits (session C1)

**The bench's fault registers, all four** (session B1, 28 December 2026, when the branches were put together;
each exists only in a build with `B64_FAULTS` and is the constant zero in every build for a board):

| Register of `b64_top.v` | The bench's setting | Whose rules | Where the bits are listed |
|---|---|---|---|
| `tb_fault` | `fault=` | the adapter's (bus, queue, caches, SDRAM, autoconfig, MapROM, ...) | this file |
| `tb_fault2` | `fault2=` | the IDE board's, the card's side and the flash loader's; bits 28 to 31 the held read of the status | `tb/ide/README.md` |
| `tb_fault3` (12 bits) | `fault3=` | the cache switch's | below |
| `tb_fault4` | `fault4=` | bits 0 to 6 the test speeds' (the SDRAM's waits, the flash's and the card's clocks); bits 15 to 19 the Amiga bus's hand-over (15 no early answer, 16 no late start, 17 the answer a clock too soon, 18 a start up to 15 clocks after step 0, 19 a start at S7's end although another master asks); bits 29 to 31 the disk light's | `tb/fast/README.md`, `tb/led/README.md`, `run.sh` (the `no_pause` runs) |

Before the merge the test speeds' register was also called `tb_fault3`, and the disk light's three bits were bits
29 to 31 of `tb_fault2`, which the held read's faults 29 to 31 use too (two sessions that ran side by side): a
must-fail run of either then broke a rule of the other as well. Each has its own bits now.

A second register, `tb_fault3` of `b64_top.v`, is set from `fault3=N`
(the random test: `faultc=N`). Each bit takes one rule of the cache
switch away (`docs/ADAPTER_SPEC.md` 13.5).

| Bit | `fault3=` | Rule taken away | Who objects |
|---|---|---|---|
| 0 | 1 | The data cache ignores its switch: always on, never frozen | random test (a hit or a fill with the cache off); the test ROM (`$1A25`: the 24 reads were not single reads) |
| 1 | 2 | While the data cache is off, writes are not followed into its lines | random test (old bytes after it is on again); the test ROM (`$1A2B`) |
| 2 | 4 | A read past the data cache writes the cache's memory | random test (another line's bytes); the test ROM (`$1B04`: the first area holds the second area's long words) |
| 3 | 8 | A read past the data cache writes the tag and the recent lines | random test; the test ROM (wrong data, `$1A2B`, or it does not finish: its stack is read from lines that were never filled) |
| 4 | 16 | The data cache ignores freeze | random test (a fill while frozen); the test ROM (`$1A47`) |
| 5 | 32 | A read over two long words past the data cache takes its long words from the cache's memory, not from the SDRAM | random test (wrong bytes); the test ROM (`$1A29`) |
| 6 | 64 | CACR rules from the reset on, without a write | random test (a cache is off before CACR was written); the test ROM (`$1A03`: after the start, CACR 0, the cache is off) |
| 7 | 128 | The RESET instruction does not give the caches back | random test; the test ROM (`$1AC3`) |
| 8 | 256 | 68030: the data cache never gets its own bits (ED and FD), it follows EI and FI for good | the test ROM of the 68030 build (`$1A6B`); the random test has no 68030 form of the switch |
| 9 | 512 | While the instruction cache is off, data writes are not followed into its lines | random test (a fetch gives the old word after it is on again); the test ROM (`$1A2A`) |
| 10 | 1024 | Strict mode does nothing | random test; the test ROM (`$1AD2`) |
| 11 | 2048 | A reset from outside does not give the caches back | random test; the test ROM (`$1A03` in warm start 1) |

## The random test of the caches (`tb_cache_rt`)

`cache_rt.v` is `b64_ports.v` with the real decoders and the real SDRAM
controller behind it, the SDRAM model, and a stand-in for the bus
master; there is no core. `tb_cache_rt.cpp` drives the two ports as the
core does (`docs/INTERFACE.md`): fetches that run on, change address
without waiting and are dropped; data accesses of every size and
alignment, at the ends of the regions, on the Amiga bus and nowhere. It
keeps a plain model of the memory and compares every answer with it;
its header lists the rules. Between the accesses it gives `cache_clr`
and `cache_clre` pulses, changes the mode bits, and resets. Since
session A6 the control board (`b64_ctl.v`, the real one) is at
`$E90000` in `cache_rt.v`: the bench changes the MapROM bits and the
strict mode bit by writing its registers through the data port while
fetches are in flight (some writes without the key, as bytes or long
words, or to other addresses, which must do nothing), reads the board
at every size and alignment against a model of its ROM and registers,
pulses the RESET line (load is cleared, active is not) and reads the
two reset vectors after a reset of the core. A fetch whose address
first appears before the first clock of a new map may be answered from
either map, a later one only from the new. A fetch must give a value its long word had since its address
appeared on the port: a fetch asked for after the clock of a write's
request must see the write.

Since session C1 the bench also writes CACR (a pulse of `cache_wr`
with new levels of the enable and freeze bits, at any clock: in a line
fill, behind a write, in a burst of fetches) and gives RESET
instructions (`sw_rst`), and keeps a model of the switch: before the
first write of CACR after a reset or a RESET instruction, and with
`sw=0` in the whole run, the levels change at random without a write and
must not matter. It checks that a cache that is off answers nothing
and fills nothing, that a frozen one fills nothing, that a cache that
is on is not read past, and, as before, every answer against the
memory model, so a line that was written while its cache was off shows
as wrong data when the cache is on again. Its last line counts the
clocks each state lasted and the reads past each cache.

Settings: `n=` clocks, `seed=`, `fault=`, `faultc=`, `sw=0`, `expect=fail`, `mix=1`
(program-like: long straight runs, few places), `quiet=1` (no control
events), `watch=` an SDRAM byte address whose writes are printed,
`from=` and `to=` a span of clocks to print.

## What the test ROM does

See the head of `rom/rom.s`. In short: start-up from the overlay as a
Kickstart does it, a Chip RAM test, every size and alignment of access
(with bit fields for the three-byte ones, TAS and CAS for the
read-modify-write pairs), CIA registers, a custom chip register written
and read in the next cycle, the Chip RAM write queue (15 long words from
one MOVEM so that it fills, a read behind them, a register write behind
queued writes, odd addresses, TAS), addresses above the 24-bit space, an
exception through vectors in Chip RAM, bus errors on a read and on a
write, interrupts (each of the six levels through the model's
registers, the mask, level 7, a vector number, the spurious interrupt,
CIA timers on levels 2 and 6, a request taken away just before the mask
is lowered), bus arbitration (a grant with eight cycles of the other
master while a loop in Chip RAM waits, a withdrawn request, TAS and CAS
under random requests), HALT alone, BERR with HALT, BERR in the second
cycle of an access, autoconfig (the fast RAM board's registers nibble by
nibble, shut up three times down to 1 MB and once more so that it gives
up, the model's board found behind it and configured, the RESET
instruction, the board configured as 4 MB at `$400000`, RESET again and
8 MB at `$200000`, where the first long word still holds what was
written through the 4 MB board), fast RAM in both regions (long words
across rows and banks, a block, every size and alignment across long
words and 16-byte lines, bit fields, TAS and CAS, the stack, code
copied there and run at two alignments with eight writes and a read
right behind them), a loop in fast RAM while the second master has the
bus for 16 cycles, eight Chip RAM writes from code in fast RAM, bench c
in fast RAM, the RESET instruction with writes still in the
queue (the model measures the pulse), a reset from outside while the
bus is busy, and one with HALT as well. Since session A5, before
bench c: code copied to both fast RAM regions and changed while it
runs, without a cache clear (by word, byte and line-crossing long word
writes, 96 times; one routine in the same line as the loop that changes
it), four routines 16 KB apart that share one cache line, writes and
reads of the same bytes, CACR's clear and clear-entry bits (seen in the
number of line fills while 96 bytes of code run), and the instruction
cache off, on, frozen, frozen with the lines in and off again by CACR's
bits (until session C1 these needed strict mode). Since session C1 the
cache switch, described below.
Since session A6: the control board in the autoconfig chain (its
registers, shut up, configured at `$E90000` with the model's board
behind it at `$EA0000`), the strict mode bit set through its register,
item 9 (the control board's registers and the boot ROM called as
expansion.library calls it) and item 7 (MapROM), both described in
`docs/ADAPTER_ARCH.md` 8.2. The model counts the read cycles its ROM
answers (`$F00038`).

## The cache switch (session C1)

The rules are in `docs/ADAPTER_SPEC.md` 13.5. The test ROM's code is at
`swcode` in `rom/rom.s`, copied to `$080A0000`; it has four entries, and
the same ROM runs on both processors (it finds a 68030 by CACR's IBE
bit, which a 68020 does not keep). What a cache does is measured, not
assumed: `smeas` runs 82 bytes of code and reads 24 long words (six
lines) and takes the bench's counts of hits, line fills and single
reads before and behind. "On" is: hits, no fill, no single read. "Off"
is: no hit, no fill, at least 20 single fetches, and for the data cache
exactly 24 single reads.

| Entry | When | What it checks (its codes) |
|---|---|---|
| 1 | before anything has written CACR: the case of a Kickstart that does not know the register | CACR reads 0 and both caches are on (`$1A01` to `$1A07`) |
| 2 | after the cache cases | on (`$1A11`); CACR 0: both off, on the 68030 too because no write has set ED (`$1A21`); a second area 16 KB away read while off (`$1B01`); code and data written while off, read at once and again with the caches on, a read over two long words and two lines among them (`$1A27` to `$1A2D`); nothing was replaced or lost (`$1B04` to `$1B06`); on again at once, without a fill (`$1A31`); frozen with the instruction cache emptied: the data lines that are there answer, the other area's reads go past the cache and replace nothing (`$1A41` to `$1A4A`); 96 rounds in which CACR is written 0 to 7 instructions behind a read that starts a line fill, with reads, a write and a call right behind it (`$1B10`); 68030 only: both on, each cache off alone, both off, the data cache frozen by FD, and FI without ED, which leaves the data cache off (`$1A61` to `$1AA4`). It leaves both caches on (CACR `$0001`, 68030 `$0101`), so bench c runs as before |
| 3 | just before the RESET instruction | CACR 0: both off (`$1AB1`) |
| 4 | behind the RESET instruction | CACR still reads 0 and both caches are on (`$1AC1`); strict mode: both off without a write of CACR, and on again when strict mode is left (`$1AD1`, `$1AD7`); strict mode on the 68030: the data cache has its own bit from the start (`$1AE7`), and without strict mode EI takes both again (`$1AF1`) |

Before each of the two resets from outside the ROM writes CACR 0 (both
caches off), and each warm start calls entry 1 again: CACR reads 0 and
both caches are on.

## Not modelled, not tested (after session A5)

- Signal rise times: the open-drain lines change at once.
- The switches' enable and disable times (2.6 to 10 ns, 1 to 6 ns).
- A 7M that stops, and a grid slip after lock: the logic is there, no
  test drives it.
- The second master's own cycles pin by pin: the checker only sees that
  the adapter drives nothing meanwhile.
- The real delay from a write to `INTENA`/`INTREQ` or a CIA to the IPL
  lines: the model's is a setting (100 ns, 280 ns in one run and in one
  of `irqoff.s`).
- An interrupt acknowledge with writes still in the queue is not a test
  of its own (it takes the same way as every other bus access).
- The SDRAM's input set-up and hold times at its pins (commands,
  addresses, write data): the model takes what the pins hold at its
  clock edge. By construction they change half a period away from it.
- The SDRAM model's memory outside what the test ROM touches; a memory
  test over all 32 MB is a hardware test (A7).
- A fast RAM access that runs over the end of a region (specification
  section 10).
- A real Kickstart calling the boot ROM: the test ROM's stand-in does
  what the documentation says expansion.library does. That the four
  Kickstarts find the 16 MB is a hardware test (A7).
- A MapROM image of a real Kickstart, and one of 256 KB written twice.
- The registers' values after power-up, other than as the zeros the
  test ROM reads at its cold start.
- The caches with another master writing the fast RAM: no such master
  exists (specification 13.4).

## The build with the IDE board

`b64_top` built with `B64_IDE` (and the bench with `TB_IDE`) has the IDE
board of `docs/IDE_SPEC.md`: `tb_adapter_ide`, `tb_adapter_idefpu` and,
with the fault registers, `tb_adapter_ideflt`. The bench then has a model
of the configuration flash and of an SD card on the pins (`tb/ide/`), the
options `lide=`, `flashimg=`, `card=`, `cardkind=`, `cardcheck=`, `spid=`
and `fault2=`, and it checks revision 2 of the debug channel's `S` line.
`refph=N` (every build) starts the SDRAM's refresh timer at N. The runs,
what they show and the fault bits: `tb/ide/README.md`; `make -C tb ide`,
`make -C tb ide-mutants`. `make -C tb adapter` does not build or run it.
