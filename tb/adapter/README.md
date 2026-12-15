# The adapter's test bench

`make -C tb adapter` builds and runs everything here. Started in session
A2 (15 December 2026); session A3 added interrupts, the CIA timers, the
second bus master, HALT and BERR from outside, and the fault register.

| File | What it is |
|---|---|
| `tb_adapter.cpp` | The bench: `rtl/adapter/b64_top.v` (the real top level, with its pins) in Verilator, and the model of the Amiga side. Its header lists the settings |
| `amiga_model.h` | The model of the Amiga side and the bus checker |
| `rom/rom.s`, `rom/rom.ld` | The test ROM, a program of this project's own at `$F80000` |
| `rom/rom.exp` | The text the test ROM must print |
| `tb_decode.cpp` | Unit test of `rtl/adapter/b64_decode.v` against the memory map |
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

## The model

| Part | Behaviour |
|---|---|
| Bus switches | The model sees a signal only if the adapter drives it and the switch for it is on. A strobe driven low behind a switch that is off is an error |
| Decoder | `$000000`-`$1FFFFF` Chip RAM (512 KB; the ROM instead in the low 512 KB while the overlay is on); `$A00000`-`$BFFFFF` the CIAs, answered with VPA; `$DFF000` custom chip registers; `$F80000` ROM (a 256 KB image appears twice); `$F00000` the bench's registers; `$F10000` answers with BERR; everything else DTACK and random data, counted as "unmapped" |
| DTACK | Low `dtack` ns after AS (first value 294), high 30 ns after AS. `wbase` and `waits` add whole clocks of 7M, the second at random per cycle, as display DMA does |
| Read data | Random until `data` ns after AS (first value 400, plus the wait clocks), then the real data until 15 ns after the strobes go high. The data pins of the FPGA see random levels when nobody drives them |
| Chip RAM | Random contents at power-up. A write takes the data when the strobes go high |
| Overlay | CIA-A port A bit 0: on while the bit is an input or high, so on after every reset |
| CIAs | 16 plain registers each; the ports read their outputs back and their inputs high. CIA-A on D7-D0 when A12 is low, CIA-B on D15-D8 when A13 is low. A write takes the data when E falls; a read drives data from 60 ns after E rises, valid from 150 ns. Timers A and B count E (one-shot and continuous, latch, force load); the interrupt data register is cleared by a read, the mask register has its set/clear bit. CIA-A's request is the PORTS bit, CIA-B's the EXTER bit |
| Custom chips | `INTENA`/`INTENAR` and `INTREQ`/`INTREQR` with their set/clear bit, a beam counter that moves, and the serial data register `$DFF030`, whose low byte is the console |
| Interrupts | The level is the highest enabled request of `INTENA`/`INTREQ` (master enable bit 14), or a level the test ROM forces. The three IPL lines follow `ipl` ns later (first value 100), each line `iplskew` ns later still, at random or (`iplfix=1`) line 0 first and line 2 last. The acknowledge cycle is answered with VPA (autovector), with DTACK and a vector number on D7-D0, or with BERR, as the test ROM sets it |
| Second bus master | A device as the 68000's manual describes one: BR low, waits for BG and for AS and DTACK high, BGACK low, BR high, its cycles (4 clocks of 7M each, not modelled pin by pin), BGACK high. Started by the test ROM (it writes `$A500`+n to `$034010`+2n), or at random moments through the whole run (`brrand=N`: about every N clocks of 7M; it then counts up the word at `$034000`). One random request in eight is withdrawn without BGACK. `brearly=1` makes it take the bus without waiting for BG (a must-fail run) |
| RESET, HALT | Open drain with pull-ups. A low RESET resets the CIAs and custom chip registers and makes the second master let go. The model can pull RESET (and HALT) itself, HALT alone, and HALT together with BERR |
| The bench's registers | `$F00000` r: times the RESET line went high. `$F00002` w: pull RESET for n clocks of 7M, 40 clocks from now (bit 15: HALT too). `$F00004` w: the test is over, with this result. `$F00008` r: length of the last RESET pulse the adapter drove, in clocks of 7M. `$F0000A` r: checker errors so far. `$F0000C` r: 1 once the adapter has driven HALT after power-up. `$F00010` w: how the acknowledge cycle is answered (0 VPA, 1 vector, 2 BERR); r: last acknowledged level and the count. `$F00012` w: the vector number. `$F00014` w: a forced interrupt level. `$F00018` r: edges of E so far. `$F00020` w: start the second master (bits 7-0 cycles, 14-8 clocks of 7M from now, 15 withdraw the request); r: its tenures. `$F00022` w: watch the read-modify-write pair at `$034200`. `$F00024` w: random requests, about every n clocks. `$F00026` r: withdrawn requests. `$F00028` w: pull HALT alone for n clocks, 8 clocks from now; r: tenures that ended while HALT was low. `$F0002C` w: bus errors come with HALT low too. `$F00030` w: note the word Chip RAM holds at `$03441E` now; r: that word |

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
  already taken away, is an error.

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
clock; the red LED (core halted, grid slipped) is off at the end.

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
- A second master that asks for the bus at random moments through the
  whole ROM: about every 6, 20 and 90 clocks of 7M, with wait clocks and
  with a slow DTACK. One run that must fail: a master that takes the bus
  without BG.
- Runs with the fault register (next section), which must fail.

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
cycle of an access, the RESET instruction with writes still in the
queue (the model measures the pulse), a reset from outside while the
bus is busy, and one with HALT as well.

## Not modelled, not tested (after session A3)

- Signal rise times: the open-drain lines change at once.
- The switches' enable and disable times (2.6 to 10 ns, 1 to 6 ns).
- A 7M that stops, and a grid slip after lock: the logic is there, no
  test drives it.
- The second master's own cycles pin by pin: the checker only sees that
  the adapter drives nothing meanwhile.
- The real delay from a write to `INTENA`/`INTREQ` or a CIA to the IPL
  lines: the model's is a setting (100 ns, 280 ns in one run).
- An interrupt acknowledge with writes still in the queue is not a test
  of its own (it takes the same way as every other bus access).
- A loop in fast RAM that goes on while the bus is granted (test ROM
  item 8's other half): there is no fast RAM before session A4.
- SDRAM, caches, autoconfig: sessions A4 to A6.
