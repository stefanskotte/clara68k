# The adapter's test bench

`make -C tb adapter` builds and runs everything here. Started in session
A2 (15 December 2026); later sessions add to it.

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
| CIAs | 16 plain registers each; the ports read their outputs back and their inputs high. CIA-A on D7-D0 when A12 is low, CIA-B on D15-D8 when A13 is low. A write takes the data when E falls; a read drives data from 60 ns after E rises, valid from 150 ns. Timers and interrupts come in session A3 |
| Custom chips | `INTENA`/`INTENAR` and `INTREQ`/`INTREQR` with their set/clear bit, a beam counter that moves, and the serial data register `$DFF030`, whose low byte is the console |
| RESET, HALT | Open drain with pull-ups. A low RESET resets the CIAs and custom chip registers. The model can pull RESET (and HALT) itself |
| The bench's registers | `$F00000` r: times the RESET line went high. `$F00002` w: pull RESET for n clocks of 7M, 40 clocks from now (bit 15: HALT too). `$F00004` w: the test is over, with this result. `$F00008` r: length of the last RESET pulse the adapter drove, in clocks of 7M. `$F0000A` r: checker errors so far. `$F0000C` r: 1 once the adapter has driven HALT after power-up |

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
- No cycle starts while RESET is low, and the adapter does not start
  driving RESET while a cycle runs. A cycle cut short by a reset from
  outside ends with the strobes high at a falling edge; its length is
  not checked (counted as "ended by reset").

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

## What the test ROM does

See the head of `rom/rom.s`. In short: start-up from the overlay as a
Kickstart does it, a Chip RAM test, every size and alignment of access
(with bit fields for the three-byte ones, TAS and CAS for the
read-modify-write pairs), CIA registers, a custom chip register written
and read in the next cycle, addresses above the 24-bit space, an
exception through vectors in Chip RAM, bus errors on a read and on a
write, the RESET instruction (the model measures the pulse), a reset
from outside while the bus is busy, and one with HALT as well.

## Not modelled, not tested (session A2)

- Signal rise times: the open-drain lines change at once.
- The switches' enable and disable times (2.6 to 10 ns, 1 to 6 ns).
- A 7M that stops, and a grid slip after lock: the logic is there, no
  test drives it.
- HALT pulled from outside without RESET; BERR together with HALT.
- Interrupts, bus arbitration, CIA timers, the Chip RAM write queue,
  SDRAM, caches, autoconfig: sessions A3 to A6.
