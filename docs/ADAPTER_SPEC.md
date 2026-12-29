# Carol68k: the adapter: specification

Session A1, 15 December 2026. This document says what the adapter must
do: the board it runs on, the 68000 bus it must drive for the Amiga, the
memories it serves, and the decisions taken on open points. How it is
built is in `docs/ADAPTER_ARCH.md`. What is reused from other people's
work is in section 17 and in `docs/THIRD_PARTY.md`.

Numbers written as "nominal" or "to calibrate" are starting values. They
are fixed in simulation first (session A2 onwards) and then on the
owner's board. Nothing in this document has run on hardware.

Terms: the **core** is `rtl/cr68020.v` with the ports of
`docs/INTERFACE.md`. The **system clock** is 85.13 MHz (11.75 ns). **7M**
is the Amiga's 7.09 MHz processor clock (PAL: 7.09379 MHz, a period of
140.97 ns, 12 system clocks). A **7M clock** means one period of it. The
**Amiga bus** is the 68000 socket's bus. The **reference gateware** is
jbilander's own gateware for this board, in the filtered copy
`~/Devel/m68k-ref/base64_gateware-adapter`.

## 1. Scope

The adapter is everything in the FPGA apart from the core:

- the master of the Amiga's 68000 bus, in place of the removed 68000;
- the SDRAM controller and the fast RAM in it, with autoconfig;
- MapROM;
- an instruction cache and a data cache in block RAM, in front of the
  SDRAM;
- the queue that lets Chip RAM writes finish without holding the core;
- reset, interrupts, bus arbitration, HALT and BERR;
- a small expansion board of its own with a boot ROM and a control
  register.

In the first plan (sessions A2 to A7) and specified here. Later stages,
named but not specified here: the SD card, run-time clock switching, the
owner's utilities, and serving the fast RAM to another bus master.

Kickstart 1.3, 2.04, 3.1 and 3.2 must run, in an A500 and an A500+.

## 2. The board

### 2.1 Parts

| Part | What it is | What it means for the adapter |
|---|---|---|
| Base64 Rev C (jbilander) | A board in the 68000 socket with a SODIMM-200 socket for the FPGA module | Every 68000 signal reaches the FPGA through a bus switch |
| iCESugar-Pro v1.3 (muselab) | Module with the LFE5U-25F-6BG256C, the SDRAM, a 25 MHz oscillator (ball P6), a three-colour LED, an SD socket and a USB programmer (iCELink) | All FPGA banks are at 3.3 V. There is no user button. The LED lights when its pin is high |
| IS42S16160J (ISSI) | SDRAM, 16 M x 16 bits (32 MB), 4 banks x 8,192 rows x 512 columns | Section 12. The module's own README names the older IS42S16160B: the marking on the owner's module should be read (open point O-5) |
| 7 x SN74CBTD3861 | 10-bit FET bus switches with a level-shifting diode, one enable each | They join the 5 V bus to the 3.3 V FPGA pins in both directions, with 0.35 ns delay. Enable takes 2.6 to 10 ns, disable 1 to 6 ns. Two of them (U5, U6) are always on; five have their enable on an FPGA pin |
| ICS570B | Zero-delay clock multiplier, set to x12 | 85.13 MHz on ball L1, locked to 7M with a fixed phase (skew within 300 ps of its own feedback) |
| 74LVC1G17 | Schmitt buffer | A 3.3 V copy of 7M on ball C7, about 6 ns late |

The ECP5's own PLLs cannot multiply 7M: their input must be at least
8 MHz. The system clock therefore comes from the ICS570B. The two PLLs
are free (section 12.4 names one possible use).

### 2.2 Pin table

`syn/adapter/base64_revc.lpf` holds these constraints. Port names are the
adapter's. "Sw" says which switch enable connects the signal: "on" means
a switch that is always enabled.

| Port | Direction | Balls (in the order of the port column) | Sw | Signal |
|---|---|---|---|---|
| `clk_12x` | in | L1 |  | 85.13 MHz from the ICS570B |
| `clk_7m` | in | C7 |  | 7M through the Schmitt buffer |
| `cpu_d[15:8]` | both | C6, D6, C5, D5, C4, D4, C3, E4 | `cbt_oe_d8_15_n` | D15 - D8 |
| `cpu_d[7:0]` | both | F4, F3, G4, G3, H3, J4, J3, K4 | `cbt_oe_d0_7_n` | D7 - D0 |
| `cpu_a[23:18]` | out | D11, C11, D12, C12, D13, C13 | `cbt_oe_ctl_hi_n` | A23 - A18 |
| `cpu_a[17:8]` | out | P11, N12, B3, A3, B4, A4, P13, N13, J14, J13 | `cbt_oe_a8_17_n` | A17 - A8 |
| `cpu_a[7:1]` | out | A8, B8, A7, B7, A6, B6, A5 | `cbt_oe_a1_7_n` | A7 - A1 |
| `cpu_as_n`, `cpu_uds_n`, `cpu_lds_n`, `cpu_rw` | out | C10, D10, C9, D9 | `cbt_oe_ctl_hi_n` | AS, UDS, LDS, R/W |
| `cpu_fc[2:0]` | out | P14, M12, M13 | on | FC2 - FC0 |
| `cpu_dtack_n`, `cpu_vpa_n`, `cpu_berr_n` | in | F13, G14, K13 | on | DTACK, VPA, BERR |
| `cpu_e`, `cpu_vma_n` | out | G13, F14 | on | E, VMA |
| `cpu_br_n`, `cpu_bgack_n` | in | E14, E12 | on | BR, BGACK |
| `cpu_bg_n` | out | E13 | on | BG |
| `cpu_ipl_n[2:0]` | in | K14, L13, L14 | on | IPL2 - IPL0 |
| `cpu_reset_n`, `cpu_halt_n` | both, open drain | H14, H13 | on | RESET, HALT |
| `cfgin_n`, `cfgout_n` | in, out | B1, B2 | on | autoconfig chain |
| `cbt_oe_d8_15_n`, `cbt_oe_d0_7_n` | out | E3, K3 |  | switch enables, low = on |
| `cbt_oe_ctl_hi_n`, `cbt_oe_a8_17_n`, `cbt_oe_a1_7_n` | out | C8, P12, B5 |  | switch enables, low = on |
| `sdram_clk`, `sdram_cke`, `sdram_cs_n` | out | R15, L16, A14 |  | SDRAM |
| `sdram_ras_n`, `sdram_cas_n`, `sdram_we_n` | out | B16, G16, A15 |  | SDRAM |
| `sdram_ba[1:0]`, `sdram_dqm[1:0]` | out | B14, G15; T15, C16 |  | SDRAM |
| `sdram_a[12:0]` | out | T14, R14, A13, K15, T13, R13, K16, R12, J15, J16, B12, B13, H15 |  | SDRAM |
| `sdram_dq[15:0]` | both | L15, M15, M16, N14, N16, P15, P16, R16, B15, D16, C15, E16, D14, F15, E15, F16 |  | SDRAM |
| `led_r`, `led_g`, `led_b` | out | B11, A11, A12 |  | LED, high = on |
| `sd_clk`, `sd_cmd`, `sd_d[3:0]` | (later) | J12, H12, G12, F12, L12, K12 |  | SD socket |
| `uart_tx`, `uart_rx` | (free) | B9, A9 |  | serial through the USB programmer |

All bus pins are LVTTL33 with slow slew; inputs and bidirectional pins
have the FPGA's pull-up on (the motherboard pulls the 5 V side up
anyway). SDRAM pins are LVCMOS33, fast slew, 4 mA.

### 2.3 How the table was checked, and one difference

The balls come from the reference gateware's `fpga/base64_icesugarpro.lpf`.
Each of the 66 bus and control pins was then followed through the Rev C
KiCad board file (`~/Devel/base64/repo/KiCad/Base64.kicad_pcb`): from
the 68000 socket pad to a switch pin, through the switch (channel n is
pin n+1 on one side and pin 23-n on the other; the enable is pin 23), to
the SODIMM pad, and from the SODIMM pad to the FPGA ball with the
module's schematic and Lattice's pin list.

65 agree. **One does not: the enable of the switch for A8 to A17.** The
board file puts it on SODIMM pin 44, which the module connects to ball
**P12** (pad name PR47D). The reference constraint file says M11 (PR47A),
a ball the module does not bring out. This repository's file uses P12.
If M11 is what the reference build really uses, that enable pin floats
in it; the switch would then be held by whatever the pin floats to. Open
point O-4 asks the owner which is right on the real board, because a
wrong enable there means A8 to A17 never reach the Amiga.
**Answered (owner, 15 December 2026): P12 is right.** It is the ball in
the build that runs on the real Rev C board.

Two pad names differ between the KiCad symbol and Lattice's pin list
(C12 and C13); the ball is what counts and it agrees.

### 2.4 Electrical rules

- The FPGA pins are not 5 V tolerant. The switches' diode limits the
  level on the FPGA side to about 3.3 V; a high level driven by the FPGA
  reaches the bus as about 3.3 V less the switch's drop and is pulled the
  rest of the way by the motherboard's pull-ups or holds as a TTL high.
- Open-drain lines of the 68000 bus (RESET, HALT, and the lines other
  devices may also drive: DTACK, BERR, BR, BGACK, IPL) are never driven
  high by the adapter. It drives low or leaves the pin floating.
- While the FPGA is being configured its pins float with a weak
  pull-down, and the two always-on switches connect them to the bus. The
  motherboard's pull-ups win; nothing is driven.
- Banks 2, 3, 6 and 7 of the ECP5 are not hot-socketable: the module is
  fitted and removed with the Amiga off.

## 3. Clocks and synchronisation

- One clock domain: the 85.13 MHz from ball L1, without a PLL. Everything
  in the adapter and the core runs from it. (Builds above 12x: section 3.1.)
- The ICS570B locks the 85.13 MHz to 7M, so every 7M clock is exactly 12
  system clocks and the phase between them is fixed. It is not known in
  advance (it holds the Schmitt buffer's delay, the multiplier's skew
  and the FPGA's clock delay), so the adapter finds it: it samples the
  7M pin with the system clock, finds the rising edge, and runs a
  counter 0 to 11 (the **grid**) locked to it.
- Grid step 0 is defined as the system clock edge at which an output
  register must change for the pin to change just after 7M's rising edge
  at the socket. A constant (`PHASE_OFS`) sets it from the sampled edge.
  The reference gateware measured 2 for its own definition of step 0, on
  hardware. This adapter's definition is its own (`rtl/adapter/b64_grid.v`
  states it): `PHASE_OFS` is the value the grid counter shows in the clock
  in which the sampled edge is seen. With the delays of the Amiga model
  (session A2: 6 ns for the 7M buffer, outputs at the socket 8 ns after
  the clock) the value was taken as 3, and that was the default until
  26 December 2026. **The boards settled it otherwise: the 12x default is
  1** (with `DTACK_LAT` 3; section 4.4 says why and what was measured).
  How the reference's 2 maps onto this definition has not been derived.
  The regression has a run with the grid three clocks early (4), which
  the bus checker must reject, and it does; and one with the grid a clock
  late (0) on a 7M that is seen 26 ns later, which it rejects too.
- The 7M sample is taken on the falling edge of the system clock and
  then passes two flip-flops. 7M's edges are locked close to a rising
  system clock edge, and sampling there would sit on the edge. (The
  reference gateware does the same and reports it stable.)
- The grid resets itself only after the sampled edge has been found at
  a different step several times in a row (a slip). A slip is counted
  and shown on the red LED. If 7M stops, the adapter holds the core.
- Everything from the bus is asynchronous to the grid in principle
  (DTACK, VPA, BERR, BR, BGACK, IPL, RESET, HALT) and passes two
  flip-flops. Read data is taken by the input flip-flops of the pins at a
  chosen grid step.
- All bus outputs come from the output flip-flops of the pins. The
  ECP5's clock-to-pin delay without a PLL is about 7 ns; with the switch,
  a pin changes about 7 to 9 ns after its grid step.

### 3.1 Above 12x: 14x and 16x of 7M (session A9)

Written before any board has run it. 12x stays the default build and does
not change: it has no PLL.

| | 12x | 14x | 16x |
|---|---|---|---|
| System clock (PAL) | 85.13 MHz, 11.75 ns | 99.31 MHz, 10.07 ns | 113.50 MHz, 8.81 ns |
| Parameter `MUL` of `b64_top.v` | 12 | 14 | 16 |
| Clock source | ball L1 | PLL, oscillator at 595.9 MHz | PLL, oscillator at 681.0 MHz |
| Grid steps per 7M clock, per half | 12, 6 | 14, 7 | 16, 8 |
| `DTACK_LAT` | 3 (35 ns before the end of S4) | 3 (30 ns) | 3 (26 ns), not simulated |
| `PHASE_OFS` | 1 (3 until 26 December 2026; section 4.4) | 8, with `REF_STEP` 4 and `OFS12` 3: unchanged, not tried on a board | open |
| SDRAM CAS latency | 2 | 3 (below) | 3 |
| SDRAM refresh every | 640 clocks, 7.52 µs | 746 clocks, 7.51 µs | 853 clocks, 7.52 µs |
| SDRAM capture edge, first choice | falling | rising | open |
| Serial divider for 115,200 baud | 739 | 862 | 985 |
| Last digit of the debug `id` (15.1; version 2 of the lines, version 1 had 1, 2, 3) | 4 | 5 | 6 |

Every multiple is even, so both edges of 7M stay on a grid step. The
states of a 68000 cycle (section 4) keep their places: step 0 and the half
step. Waiting times given in 7M clocks (`IPL_SETTLE`, the reset pulse) do
not change. An NTSC machine is 0.94% faster: 14x is then 100.23 MHz,
9.98 ns.

**The problem the PLL brings.** The board gives 12x. 14x is 7/6 of it, so
the PLL must work from a reference of 12x divided by 6 (2 x 7M, 14.19 MHz).
If the PLL's own input divider makes that reference, nothing says which of
the six 12x edges it starts with, and the new clock comes up in one of six
places against 7M, 1.68 ns apart after each lock. The bus timing would
differ from one power-up to the next.

**The choice.** The divider is in the fabric (`rtl/adapter/b64_clk.v`). A 12x
grid, the same block as today's, finds 7M; once it has been locked for
256 clocks, a counter starts at its step 0 and runs free from then on. Two
registers follow the counter:
- `ref14`, the PLL's reference: rises at steps `REF_STEP` and
  `REF_STEP` + 6;
- `m7`, which is 7M again: rises with `ref14` at `REF_STEP`.

The PLL multiplies `ref14` by 7 (or 8). The feedback is the output clock
itself (`CLKOP`), so one edge in every 7 (8) stands on an edge of `ref14`,
the same one after every lock. The rest of the adapter samples `m7` in
place of the 7M pin, and its grid is `b64_grid.v` with 14 (16) steps.
`m7` and the new clock have a known relation, so the sampling edge can be
placed, and the phase is a property of the build, not of the power-up.

**Where step 0 lands.** Against step 0 of the 12x grid:

> offset = `REF_STEP` x 11.75 ns + D - (`PHASE_OFS` - 3) x 10.07 ns (14x)

D is the way from the register `ref14` to the PLL, plus the PLL's static
error, plus the difference between the two clock trees. The routed
14x build gives 1.4 to 1.7 ns plus the new clock's tree, which the tools do not
model (`docs/ADAPTER_ARCH.md` 9.13); the board gives the rest.

| `REF_STEP` | `PHASE_OFS` at 14x | Offset |
|---|---|---|
| 3 | 7 | D - 5.03 ns |
| **4** (default) | **8** | **D - 3.35 ns** |
| 5 | 9 | D - 1.68 ns |
| 0 | 3 | D |
| 1 | 4 | D + 1.68 ns |
| 2 | 5 | D + 3.36 ns |

So the bus timing can be moved in steps of 1.68 ns, finer than the 11.75 ns
that 12x allows. The default aims at an offset near 0 for D of about 3 ns.
In simulation (`pll=`, the model's D) the default passes for D from -1 to
5 ns, and fails below -1 (AS less than 3 ns after 7M's edge) and from 6 to
8 ns (the sample of `m7` falls on the other side of its edge).

**Starting.** The new clock passes a gate cell (DCCA) that opens once, when
the PLL has reported lock for 2^16 clocks of 12x without a break (0.77 ms; the data
sheet allows 15 ms for the lock itself). The design behind it, the SDRAM
controller included, therefore never sees an unsteady clock. The power-up
wait counts as before, behind the gate. The gate stays open: if lock is
lost later, the clock does not stop.

**A disturbed 7M.** The counter runs free, so noise on the 7M pin cannot
move the reference. If the 12x grid slips against it, the 12x side
raises `slip12`, which passes two flip-flops into the new clock and shows
as a slip, as it does today. It does not correct itself; a power
cycle does. (At 12x the grid follows.) A slip at 12x would mean the
board's own multiplier had lost 7M, which the Amiga does not survive either.

**What crosses between the clocks.** `m7` (sampled at a chosen edge, then
two flip-flops), `slip12` (two flip-flops) and the gate's enable (made for
it). Nothing else uses the 12x clock.

**PLL limits** (Lattice FPGA-DS-02012, sysCLOCK PLL timing): input and phase
detector 8 and 10 MHz at least, against 14.19; oscillator 400 to 800 MHz,
against 595.9 and 681.0. Period jitter below 100 MHz is 0.025 of a period,
about 0.25 ns at 14x: the timing margin must hold it. The data sheet
also limits the jitter of the *reference* to 0.02 of its period at this
phase detector frequency (1.4 ns); `ref14` has the jitter of the ICS570B and
a register, which is not known but should be well inside.

**The SDRAM at 14x.**

| Rule (datasheet, -6) | Needs | Clocks at 14x | What the controller gives |
|---|---|---|---|
| Clock period at CAS latency 2 | 10 ns | 10.07 ns nominal, less with jitter | latency 3 (6 ns) |
| tRCD, tRP | 18 ns | 2 (20.1) | 2 |
| tRAS | 42 ns | 5 (50.4) | 5 |
| tRC | 60 ns | 6 (60.4) | 6 |
| tDPL | 12 ns | 2 | 2 |
| Refresh | 7.81 µs | 775 | 746 |

Latency 2 has 0.07 ns to spare in the nominal period and none with the
PLL's jitter, so it breaks the datasheet. Latency 3 costs one clock for
each burst: nothing on bench c when the caches are warm. `SD_CL` is the
parameter. At 14x a word is valid at the capturing register for a loop
delay L (section 12.4) up to 4.67 ns with the falling edge, and from
2.54 to 9.7 ns with the rising edge. The estimate of L is 4 to 6.5 ns,
so the rising edge is the first choice.

At 16x tRCD and tRP take 3 clocks and tRC 7: the controller has to change,
and that belongs to the session that builds 16x.

**Chosen when the bitstream is built, not at run time.** Reasons:
- A change at run time needs a glitch-free switch (DCSC, whose two clocks
  must both run), with the core held, no 68000 cycle open, the bus not
  given away, and the SDRAM idle and refreshed just before. All of that can be
  built, but none of it can be tried before one fixed 14x build has run.
- Every constant in the first table becomes a register or a multiplexer. Some
  sit in paths that decide the timing (the grid's compare, the SDRAM
  state machine).
- Timing closes for the fastest speed anyway, so switching saves nothing in
  the timing round.
- With three speeds, 12x comes from the pin, and 14x and 16x take both PLLs
  of the LFE5U-25F, which leaves none for an SDRAM clock phase.
  One oscillator could give 14x and 16x (794.5 MHz, divided by 8 and 7), but
  the phase between its outputs after a lock is not documented for that.

A `speed` utility that changes the clock is therefore a later step. The
owner wants it later (O-19, backlog row B-3 in `docs/PLAN.md`), so the
design should not rule it out. When it comes, the simplest safe form is: the register is written, the Amiga is
reset, and the switch happens while the core is in reset (open point O-19).

**Alternatives kept in reserve** if the board shows jitter on the fabric
reference: take the 12x clock directly into the PLL with its divider at 6, and move
that divider step by step, by blanking one 12x clock with a gate cell, until
`m7` is seen at the wanted step.

### 3.2 The test speeds: 16x, 20x and 22x of 7M (session F1, 27 December 2026)

Written before any board has run them. **These are test files outside the design rule** (the owner, 27 December
2026: overclocking "was possible up to 22x in some cases, so here we will not abide by design rules, but rather
test if it works outside spec"): the core's own logic does not meet these periods in the tools' worst case, the
ratio of worst path to period is reported with each file, and the board decides. What is not the core's logic
is designed to its real limits here: the PLL, the crossing between the two clocks, the Amiga bus in
nanoseconds, the SDRAM, the SD card, the flash and the serial line. **12x does not change.** Everything
of this section is built only with the define `B64_FAST`; without it the text that Yosys reads is the one of
before, `b64_top.v` refuses a speed above 14x, and two proofs say that the 12x design is what it was:
`tb/fast/same12.sh` (every changed module is formally the same machine as at commit b63066e) and
`syn/fast/same12net.sh` (the four 12x netlists are the same circuits, compared without names).

| | 12x | 16x | 20x | 22x |
|---|---|---|---|---|
| System clock (PAL) | 85.13 MHz, 11.75 ns | 113.50 MHz, 8.81 ns | 141.88 MHz, 7.05 ns | 156.07 MHz, 6.41 ns |
| Clock source | ball L1 | PLL from ball L1 | PLL from ball L1 | PLL from ball L1 |
| PLL: reference, feedback divider, output divider, oscillator | none | 14.19 MHz, 8, 6, 681.0 MHz | 14.19 MHz, 10, 4, 567.5 MHz | 14.19 MHz, 11, 4, 624.3 MHz |
| Grid steps per 7M clock, per half | 12, 6 | 16, 8 | 20, 10 | 22, 11 |
| `OFS12` (the 12x grid in front of the PLL) | (the grid itself: `PHASE_OFS` 1) | 1 | 1 | 1 |
| `REF_STEP`, `M7_DLY`, `PHASE_OFS` (default) | | 5, 7, 3 | 5, 8, 5 | 3, 10, 5 |
| `DTACK_LAT`: the look before the end of S4 | 3: 35.25 ns | 4: 35.25 ns | 5: 35.25 ns | 6: 38.45 ns |
| SDRAM CAS latency | 2 | 3 | 3 | 3 |
| SDRAM read data taken (12.5), first choice | falling or rising (both passed on the board) | rising | rising | rising |
| Last digit of the debug `id` (15.1) | 4 | 6 | 7 | 8 |

(14x, section 3.1, is as it was and is not built in this session.)

**The PLL** (`rtl/adapter/b64_clk.v`; the data sheet's limits: phase detector 10 MHz or more, oscillator 400 to
800 MHz, output 3.125 to 400 MHz). The board's ICS570B stays at 12x (the owner, 26 December 2026) and no PLL is
fed from 7M, which is below the phase detector's 10 MHz. The reference is section 3.1's: a register of the 12x
domain that rises at steps `REF_STEP` and `REF_STEP` + 6 of the 12x grid (14.19 MHz), so that the new clock
stands in one known place against 7M after every lock. The feedback is the output itself through the PLL's own
divider (8, 10, 11), so one edge in 8, 10 or 11 stands on an edge of the reference. The oscillator's periods
are 1.47, 1.76 and 1.60 ns. The data sheet's period jitter at 100 MHz and above is 0.1 ns from peak to peak,
its duty cycle 45 to 55 %. The gate, the lock wait and the power-up hold are section 3.1's.

**The 12x grid in front of the PLL has `OFS12` 1**, the proven 12x value, so its step 0 is the step 0 of the
12x files that run on the boards. Everything below is measured against that step.

**Where the new grid's step 0 lands**, in nanoseconds behind the 12x grid's step 0 (`tools/fast/clkplan.py`
computes it for every setting):

> offset = `REF_STEP` x 11.75 ns + D + (n0 + 3 - `PHASE_OFS`) x period, modulo 141 ns

D is the way from the 12x domain's flip-flops to the new domain's: the reference register's delay and way to
the PLL, less the feedback's way, plus the gate cell and **the new clock's tree**, which the tools give as
zero. n0 is the new clock's falling edge that first sees `m7` (below). The estimate of D: 1.4 to 1.7 ns from
the routed 14x design (`docs/ADAPTER_ARCH.md` 9.13), and for the tree what the data sheet's two clock-to-pin
figures differ by (6.8 ns with the plain clock pin, 4.1 ns with a PLL that takes the tree out: 2.7 ns for the
pin and the tree, so about 2 ns for the tree): **D is about 3.75 ns, give or take 1 ns**, and the board gives
the rest. The settings, with D taken as 3.75 ns:

| Speed | Step in time | `REF_STEP` / `M7_DLY` / `PHASE_OFS` | Step 0 against 12x | The look at DTACK against 12x |
|---|---|---|---|---|
| 16x | 2.94 ns | 4 / 7 / 2 | -2.1 ns | -2.1 ns |
| | | **5 / 7 / 3 (default)** | **+0.8 ns** | **+0.8 ns** |
| | | 3 / 7 / 0 | +3.75 ns | +3.75 ns |
| 20x | 2.35 ns | 3 / 8 / 2 | -3.3 ns | -3.3 ns |
| | | **5 / 8 / 5 (default)** | **-0.95 ns** | **-0.95 ns** |
| | | 4 / 8 / 3 | +1.4 ns | +1.4 ns |
| 22x | 1.07 ns | 5 / 10 / 9 | -1.6 ns | -4.8 ns |
| | | 4 / 10 / 7 | -0.5 ns | -3.7 ns |
| | | **3 / 10 / 5 (default)** | **+0.55 ns** | **-2.65 ns** |
| | | 2 / 10 / 3 | +1.6 ns | -1.6 ns |
| | | 1 / 10 / 1 | +2.7 ns | -0.5 ns |

A positive number is later. **The neighbours to try** if a speed's default shows bus errors, in this order:
the row below the default (later), then the row above (earlier). A file's `id` begins with its `PHASE_OFS`
and `DTACK_LAT`, which names the row.

**The look at DTACK** must stand where 12x's pair puts it (section 4.4: the pin is taken 35.25 ns before the
edge that ends S4, which on the bench's delays is 0.7 ns laxer than a 68000 and runs on both boards). At 16x
and 20x four and five clocks are 35.25 ns exactly. **At 22x no whole number of clocks is**: five are 32.05 ns
(3.2 ns laxer than the proven look, which already stands at a 68000's limit) and six are 38.45 ns (3.2 ns
stricter, 2.5 ns stricter than a 68000; the pairs that were 12 ns stricter than 12x's still started both
boards, the pair 24 ns stricter did not start one of them). **Six is the default**, and the default grid of
22x is the setting half a nanosecond late, so the look is 2.65 ns early and the bus edges 0.55 ns late.
`DTACK_LAT` 5 is the variant to try if cycles come out a 7M clock long.

**The crossing between the clocks, by construction.** Three signals cross from the 12x clock to the new one:
`m7` (7M again, from the 12x counter), `slip12` and the gate's enable. The last two are levels that pass two
flip-flops. `m7` decides which edge of the new clock is step 0, so its sample must never stand on its edge.
The two clocks are locked: `m7`'s edge always arrives at the same place x against the new clock's edges,
with x = r - D (r: `m7`'s way to the sampling flip-flop, about 2 ns). In section 3.1's form `m7` rose with the
reference and was taken at the falling edge half a period later, a window for x of plus and minus half a
period around zero: at 22x that is 3.2 ns either way, and the estimate of x (-1.75 ns, between -3 and -0.5)
uses nearly all of the early side. **So `m7` now rises `M7_DLY` steps of 12x behind the reference**, chosen
for each speed so that its edge falls where the estimate of x is in the middle of the window:

| Speed | `m7` behind the reference (`M7_DLY` modulo 6) | The sample is the same for x from | To | To spare around -3 to -0.5 ns |
|---|---|---|---|---|
| 16x | 1 step (11.75 ns: one clock and 2.94 ns) | -7.34 ns | +1.47 ns | 4.3 and 2.0 ns |
| 20x | 2 steps (23.5 ns: three clocks and 2.35 ns) | -5.88 ns | +1.18 ns | 2.9 and 1.7 ns |
| 22x | 4 steps (47 ns: seven clocks and 2.14 ns) | -5.34 ns | +1.07 ns | 2.3 and 1.6 ns |

(`M7_DLY` is 6 more than the table's number where that keeps `PHASE_OFS` in one hexadecimal digit: `m7` then
falls where it rose, which is the same edge for the PLL's clock.) What stays an estimate is the tree's 2 ns.

**What a sample on the other side would do, and what the bench shows.** If a board's x were beyond an end of
the window, the sample would be taken one edge earlier or later and step 0 would stand one system clock away
from where the formula above puts it. Because the window is one period wide, that is the same as the new
clock standing a little later or earlier inside the next period: the bench moves the new clock through more
than a whole period (`pll=`, twelve places and both ends of the window) and the Amiga side's checker, which
measures every bus time in nanoseconds, passes at every place at all three speeds. **So no place of the
clock gives wrong bus timing; the window's purpose is only to keep `m7`'s edge away from the sampling edge
itself**, where jitter could take the sample differently from one 7M clock to the next. The grid would then
see 7M move by a clock and say so (`slip=1` on the serial line, the red LED). The routed design's r is read
from each build and checked against the window with the whole estimate of D (`syn/fast/paths.py`). Question
O-381.

**Every constant that is a time**, for each speed. A search of `rtl/adapter` for numbers that assumed 12x
found the rows marked "new".

| What | Rule | 12x | 16x | 20x | 22x | |
|---|---|---|---|---|---|---|
| Bus states, E, VMA, the IPL look, `IPL_SETTLE`, arbitration, the RESET pulse (132), the release after reset (16, 32) | counted in clocks of 7M | | | | | unchanged |
| Power-up hold | 394 ms | 2^25 | 2^26 - 22,369,616 | 2^26 - 11,184,808 | 2^26 - 5,592,404 | formula |
| PLL lock wait; the 12x grid's settling | 2^16 and 256 clocks of 12x | | | | | unchanged |
| 7M counted as lost | `MUL` + 3 clocks without an edge | 15 | 19 | 23 | 25 | the grid's counter has 5 bits above 16x: new |
| SDRAM: clocks before the first command | 200 us | 17,100 | 22,800 | 28,500 | 31,350 | formula |
| SDRAM: refresh every | 7.52 us (7.81 allowed) | 640 | 853 | 1,066 | 1,173 | formula; the two counters that hold it are wider above 16x: new |
| SDRAM: tRCD, tRP (18 ns) | clocks | 2 | 3 (26.4 ns) | 3 (21.2 ns) | 3 (19.2 ns) | new |
| SDRAM: tRC (60 ns) | clocks | 6 | 7 (61.7 ns) | 9 (63.5 ns) | 10 (64.1 ns) | new |
| SDRAM: tRAS (42 ns), from the shortest way through a write | clocks | 5 | 6 (52.9 ns) | 7 (49.4 ns) | 7 (44.9 ns) | new: one clock more behind a write at 20x and 22x |
| SDRAM: tDPL (12 ns) | clocks | 2 | 2 (17.6 ns) | 3 (21.2 ns) | 3 (19.2 ns) | follows from the row above |
| SDRAM: mode register to command (12 ns, 2 clocks) | clocks | 2 | 2 | 2 | 2 | |
| SD card: clock while it starts | 400 kHz at most | 332 kHz (a quarter of a bit is 64 clocks) | 222 kHz (128) | 277 kHz (128) | 305 kHz (128) | new |
| SD card: clock afterwards | 25 MHz at most | 21.28 MHz (1) | 14.19 MHz (2) | 17.74 MHz (2) | 19.51 MHz (2) | new |
| SD card: the waits (2 ms, 1.5 s, 200 ms, 1 s) | `SDC_MS` clocks in a millisecond | 85,130 | 113,506 | 141,883 | 156,071 | formula; the counter of 28 bits holds 1.5 s at 22x (234 million) |
| Flash: its clock | (its data are looked at 3 system clocks after the clock falls: 35 ns at 12x) | 21.28 MHz | 14.19 MHz | 17.74 MHz | 19.51 MHz | new: a quarter of a bit is 2 clocks above 12x, the look 7 clocks (45 ns at 22x) after the fall |
| Serial line | 115,200 baud | 739 | 985 | 1,232 | 1,355 | formula: new for 20x and 22x; the receiver's counter is wider |
| Debug channel: a second | clocks | 85,130,000 | 113,506,666 | 141,883,333 | 156,071,666 | formula; the counter has 28 bits above 16x: new |
| Debug channel: watchdog (no bus cycle) | about 0.8 s | 2^26: 0.79 s | 2^26: 0.59 s | 2^27: 0.95 s | 2^27: 0.86 s | new |
| The IDE board, the caches, the ports | no times | | | | | unchanged |

**What can't be stretched, and where it stands.** The SDRAM is inside its data sheet at all three speeds
(section 12.5; at 22x the clock's high and low times have 0.4 ns to spare against the PLL's duty cycle; every
register at an SDRAM pin is in the pin's own cell; which read edge fits is the board's to find, with the
memory test). The Amiga bus keeps its nanoseconds (the table of settings). The SD
card and the flash stay inside their own limits. The crossing is as above. Everything else, the core, the
caches, the MMU block, the FPU, is a path from register to register that is too long on paper by the ratio
each file states, and a fault there shows as a wrong result, a crash or a halt, not as damage.

### 3.3 What a switch at run time would need (row B-3; not built)

Written at the end of session F1, from what building three fixed speeds showed.

- **The clock.** One PLL can give all the speeds only if its feedback divider changes, which is a new lock
  (up to 15 ms without a clock) and a new place against 7M. The safe form is therefore the one section 3.1
  names: a register is written, the Amiga is reset, and while the core is in reset the gate closes, the PLL
  is given the new divider (two PLLs, one for each of two speeds, or the dividers through the PLL's
  programming port, which the open tools have not been tried with here), the lock wait runs, the grid locks
  again, and the gate opens. 12x itself needs no PLL: a switch between the pin's clock and the PLL's (DCSC)
  is the second cell.
- **The SDRAM must not see the change.** Its controller has no reset and its refresh must go on. So before
  the gate closes: the write buffer empty, all rows closed, one refresh just done. The chip wants 8,192
  refreshes in every 64 ms: a lock wait of 1 ms is the time of about 130 of them, which the first refreshes
  afterwards make good if they come in a burst (a rule to add to the controller: "n refreshes owed").
  The mode register does not change if every speed uses latency 3 (12x would lose one clock a burst).
- **Every row of the table above becomes a register or a multiplexer**: the grid's length and its three
  compare values, `PHASE_OFS`, `DTACK_LAT`, the SDRAM's four waits, its refresh interval, the read edge, the
  card's and the flash's quarters, the millisecond, the baud divider, the second. Session F1 made each of them
  a parameter with one place of use, so the list is complete; none is in a path that decides the timing
  except the grid's compares and the SDRAM's wait counter, which would be loaded from registers.
- **The read edge is in the pins.** At the test speeds the register that takes the read data is in each data
  pin's own cell (12.5), and a pin's cell has one such register: a file has one read edge. A file that
  switches speeds needs the edge that fits its fastest speed to fit the slower ones too (the rising edge
  does, by the windows of 12.5, if the loop delay is under 4.2 ns), or the pin cell's two-edge input.
- **Timing closes for the fastest speed in the file**, so a file that can switch to 22x is a 22x file by its
  ratio whatever speed it runs at; the gain of a switch is only that one file serves.
- **The caches and the core keep their state** across the switch if the core is only held (not reset) while
  the clock is away; the simple form with a reset of the Amiga needs nothing of that.
- **Order of work, if it is wanted:** the fixed files on the board first (which speeds work at all, and with
  which settings: O-380 to O-383), then the switch with a reset, then, if the owner wants it, without one.

## 4. The 68000 bus as the Amiga needs it

The adapter drives the bus the way a 68000 at 7.09 MHz does, because the
Amiga's address decoder and DTACK generator, the custom chips and the
CIAs are built around that timing. The 68000's cycle has eight states,
S0 to S7, each half a 7M clock (70.5 ns, 6 grid steps). S0 starts at 7M's
rising edge.

### 4.1 A read cycle

| State | Grid step where it starts | What the adapter does | 68000 limit it must meet (8 MHz part) | Nominal result |
|---|---|---|---|---|
| S0 | 0 | Function code for the new cycle; R/W high. The address of the previous cycle is still held | function code valid within 62 ns of the edge | about 8 ns |
| S1 | 6 | New address on A1 to A23 | address valid within 62 ns of the edge | about 8 ns |
| S2 | 0 | AS low; UDS and LDS low as the access needs | strobes within 3 to 60 ns of the edge; address valid 30 ns before AS | about 8 ns; address 70 ns before AS |
| S3 | 6 | nothing | | |
| S4 | 0 | nothing. At the falling edge that ends S4, the 68000 looks at DTACK, BERR and VPA | DTACK 10 ns before that edge, else a wait | section 4.4 |
| S5 | 6 | nothing | | |
| S6 | 0 | nothing. At the falling edge that ends S6 the data is taken | data 10 ns before the edge; hold 0 ns after the strobes go high | pin flip-flops take D15 to D0 at the grid step that starts S7 |
| S7 | 6 | AS, UDS, LDS high. The address stays | strobes high within 62 ns | about 8 ns |

A cycle without waits is 4 clocks of 7M (48 system clocks, 564 ns). AS is
low for 352 ns (the 68000's minimum is 270) and high for at least 211 ns
between cycles (minimum 150).

For a byte the adapter asserts one strobe: UDS for an even address (data
on D15 to D8), LDS for an odd one (D7 to D0).

### 4.2 A write cycle

| State | Grid step | What the adapter does | 68000 limit | Nominal result |
|---|---|---|---|---|
| S0 | 0 | Function code; R/W still high | | |
| S1 | 6 | Address | as for a read | |
| S2 | 0 | AS low, R/W low | R/W low at least 20 ns after the address is valid | 70 ns |
| S3 | 6 | Data driven on D15 to D0 (the data switches are on and the FPGA's data pins drive) | data valid within 62 ns of the edge | about 8 ns |
| S4 | 0 | UDS and LDS low | data valid 40 ns before the strobes | about 70 ns |
| S5, S6 | | nothing; DTACK is looked at as in a read | | |
| S7 | 6 | AS, UDS, LDS high; data and address stay | | |
| S0 of the next cycle | 0 | R/W high; data pins stop driving | data held 40 ns after the strobes | 70 ns |

A byte write puts the byte on both halves of the data bus, as a 68000
does.

### 4.3 Wait states

If none of DTACK, BERR and VPA is seen at the end of S4, the adapter
waits one whole 7M clock and looks again, without limit. The Amiga uses
this to hold the processor while the display hardware uses the chip bus:
its DTACK simply comes later, and the cycle ends in step with the chip
bus. The adapter needs no knowledge of the chip bus slots, but it must
end a cycle in the 7M clock in which a 68000 would end it (section 4.4).

There is no time-out in the first plan: a 68000 has none, and the A500
answers every address. (A time-out that ends the cycle with a bus error
is a possible addition if the owner wants one: open point O-9.)

### 4.4 Where DTACK is looked at

A 68000 accepts DTACK up to 10 ns before the falling edge that ends S4.
The adapter sees it through two flip-flops, so the decision at that edge
is made from the pin's state two system clocks earlier, 23.5 ns before
the edge, plus the adapter's own output delay which makes its AS a few
nanoseconds late against a real 68000's. Two constants place this:
`DTACK_LAT` (how many system clocks before the nominal decision step the
pin is sampled) and `PHASE_OFS`. The reference gateware, on hardware,
settled on values equivalent to "the cycle's remaining states follow the
sampled DTACK by a fixed number of steps", which is what this adapter
does too. If the adapter is stricter than a 68000 by a few nanoseconds
the cost is one extra 7M clock on a cycle that was on the limit, never a
wrong result. If it were laxer, it could end a cycle a real 68000 would
have stretched; so the starting values are on the strict side.
As built in session A2: `DTACK_LAT` is 3. DTACK, VPA and BERR are taken
from the pins 3 system clocks (35 ns) before the edge that ends S4, which
is 25 ns stricter than the 68000's 10 ns set-up time. In the regression,
a DTACK that a 68000 would have seen in time is never recognised a clock
late over the timings tried (60 to 340 ns after AS). At 14x (section 3.1) 3
system clocks are 30 ns, 20 ns stricter than the 68000.

**Corrected on 24 and 26 December 2026, after step 3 on two real
machines** (`docs/LOG.md` of those days, `tb/boot/README.md`). The
sentence above that a stricter look costs a clock and "never a wrong
result" does not hold on a board. What decides is the sum of the two
constants: lowering `PHASE_OFS` by one moves the whole cycle, and with it
the look at DTACK, one system clock later against 7M, exactly as lowering
`DTACK_LAT` by one moves the look alone.

| `PHASE_OFS` / `DTACK_LAT` | Sum | On a tester's A500+ class machine (Kickstart 3.2.2) | On the owner's A500 (PAL, Kickstart 3.1, 512 KB Chip RAM) | In simulation: DTACK taken in a 68000's clock up to (a 68000: 60.5 ns after the rising edge that begins S4) |
|---|---|---|---|---|
| 4/3, 3/4 | 7 | do not boot | not run | 24 ns |
| 3/3 (the default until 26 December 2026) | 6 | does not boot | not run | 36 ns (37.7 exactly) |
| 3/2 | 5 | boots | boots to Kickstart | 48 ns |
| 2/3 | 5 | boots | not run | 48 ns |
| 2/2 | 4 | not run | 3 of 3 cold starts | 60 ns |
| **1/3 (the default)** | 4 | not run | 10 of 10 cold starts and 12 of 12 resets without a disk (judged by the picture); floppy boots, Workbench 3.1 runs, fast RAM tests clean | 60 ns |
| 1/2 | 3 | not run | not run | 70 ns or more: laxer than a 68000 (the bus checker objects from 62 ns) |

(The boards' results were measured by the coordinator and the owner on 24
to 26 December 2026 with files built from commit 2247d61; the simulation's
column is `tb/boot` with its model of the hypothesis, `gary=`.) The cause
the simulation shows, which no board has confirmed by a measurement of its
DTACK: the Amiga's DTACK is in step with 7M and falls later than the old
look but in time for a 68000; a cycle that misses it is one 7M clock longer
than a 68000's, and read data from the chip bus is on the bus only in the
processor's slot. So the rule is: **the adapter must take DTACK in the same
7M clock as a 68000, for any DTACK a 68000 takes, and not later than a
68000 would.**

**The 12x default is `PHASE_OFS` 1 with `DTACK_LAT` 3 since 26 December
2026**, set in one place (the defaults in `rtl/adapter/b64_top.v`) for
every 12x build: the 68020 and the 68030, with and without the FPU and the
IDE board. `syn/busdef.sh` fails when a build script or a bench sets
another pair without being on its list. Why this pair of the two with the
sum 4: on the bench's delays its outputs lie 32 ns from the early edge of
a 68000's window and 27 ns from the late one (2/2: 21 and 38 ns), the
look stays registered (`DTACK_LAT` 2 is the other form of the look,
`CAP_NOW` in `b64_bus.v`, and cost about 540 lookup tables in the build
with the FPU), and it is the pair with the most starts on a board. Both
pairs meet 12x in the full builds (`docs/LOG.md`, 25 and 26 December
2026). **One property of the pair to know:** on the bench's
delays (7M's buffer 6 ns, inputs 2.5 ns, outputs 8 ns) it takes a DTACK
up to 0.7 ns later than the 10 ns of set-up that a 68000's data sheet
asks for (61.2 ns against 60.5 ns after the rising edge that begins S4),
where 3/3 was 22.8 ns stricter. The bus checker objects to a DTACK that
falls in those 0.7 ns, and the regression has that run as one that must
fail (`dtack_170.5ns_...`); 2/2 has the same look. It is less than the
delays themselves are known to, and an Amiga's DTACK is made in step with
7M for a 68000 to take, not at its limit (question O-320). The regression's runs with DTACK "60 to 340 ns after AS" did not
see the fault, because their DTACK is counted from AS and their data stays
on the bus; `make -C tb/boot check` is the test that does (its must-fail
build is 3/3). The neighbours the regression builds beside the default
are 0/3 and 2/3, 1/2 and 1/4, and the two must-fail builds 4/3 on the
bench's 7M and 0/3 on a 7M seen 26 ns later (`tb/adapter/run.sh`).

**Files built with 3/3 must not go to a board.** That is every bitstream
and flash image built before 26 December 2026 except the step 3 variants
named for another pair (`a7_3_ofs2_*`, `a7_3_lat2_*`, the three of
`a7_window`): the files of rows A10, A16, A19 and A20 and step 3's
`a7_3_full_*` among them. A file says its pair in the first two digits of
its debug `id` (15.1): `33..` is the old pair, `13..` the default.

The pair above 12x (`PHASE_OFS` 8, `DTACK_LAT` 3, `OFS12` 3 at 14x) is
unchanged and has not been on a board; its look is 30 ns before the edge,
so by the rule above it is likely too early as well (O-233 of the log
entry of 24 December 2026).

The reference gateware's test bench models the Amiga with DTACK 294 ns
after AS and read data valid 400 ns after AS, numbers its author marks
as measured. The Amiga model of this project uses them as its first
case (section 4.2 of `docs/ADAPTER_ARCH.md`).

### 4.5 E, VPA and VMA

The CIAs (`$BFxxxx`) are 6800-style peripherals. The 68000 gives them
the E clock and the cycle goes like this:

- **E** is 7M divided by 10: low for 6 clocks, high for 4. Like the
  68000's, it changes at **falling** edges of 7M (grid step 6); the
  manual's timing table gives E's edges from clock low. (The first
  version of this section did not say which edge; session A2 checked.)
  The adapter
  generates it from the first 7M clock after configuration and never
  stops or restarts it, also through resets, because the CIAs' timers
  count it. Call the clocks of one E period 0 to 9, E high in 6 to 9.
- The Amiga's decoder answers a CIA address with **VPA** instead of
  DTACK. The adapter sees VPA where it looks for DTACK.
- It then waits until E clock 1 (E is low, with 5 clocks to go before
  it rises) and asserts **VMA**. If VPA came too late for that, it waits
  for clock 1 of the next E period.
- The cycle's data is transferred when E falls (the end of clock 9). The
  adapter takes read data there, then ends the cycle like S7: AS and the
  strobes go high.
- **VMA stays low for half a 7M clock after E has fallen**, then goes
  high. The reference gateware found on real boards that a CIA can lose
  a write to its interrupt control register if VMA goes away with E;
  this is one of its measured facts and is taken over as a requirement.

A cycle to a CIA takes between 10 and 19 clocks of 7M depending on where
in the E period it starts.

### 4.6 How the core's accesses become cycles

The Amiga bus is 16 bits wide. The core's ports are 32 bits wide and its
data port takes any alignment (`docs/INTERFACE.md`). The bus master
splits:

| Core access | Address | 68000 cycles, in this order |
|---|---|---|
| instruction long | aligned | word at A, word at A+2 |
| byte | any | one byte cycle |
| word | even | one word cycle |
| word | odd | byte at A, byte at A+1 |
| long | even | word at A, word at A+2 |
| long | odd | byte at A, word at A+1, byte at A+3 |
| three bytes | even | word at A, byte at A+2 |
| three bytes | odd | byte at A, word at A+1 |

The cycles of one access follow each other without a gap. Bytes are
placed in the core's right-justified data as the interface document
says. If any cycle ends with BERR, the access ends with a bus error and
the remaining cycles are not run.

A real 68000 never issues a word at an odd address. The Amiga's hardware
does not care: it sees correct byte cycles.

### 4.7 Read-modify-write

TAS and CAS hold `d_rmw` over a read and a write. On the Amiga bus the
adapter runs them as an ordinary read cycle and an ordinary write cycle;
AS goes high between them. The 68000's indivisible cycle is not
reproduced (decision D-7): the Amiga's hardware does not support it, and
its documentation tells programmers not to use TAS. In SDRAM the pair is
indivisible by construction, since only the core reaches the SDRAM.

### 4.8 Function codes

FC2 to FC0 are driven from the core's function code for every cycle
(for instruction fetches: 2 in user state, 6 in supervisor state). The
Amiga's hardware decodes them only to recognise the interrupt
acknowledge cycle (all three high).

### 4.9 Bus error

BERR is looked at where DTACK is. BERR low ends the cycle as S7 does and
the access ends with `d_berr` or `i_berr`. BERR together with HALT (the
68000's "run the cycle again") is not supported in the first plan: the
adapter treats it as a bus error (decision D-8). Nothing in an A500
drives BERR; an expansion device could.

### 4.10 The data switches

The two data switches are on only while the adapter runs a cycle on the
Amiga bus (and while another master has the bus and the adapter must not
load it: off). During the core's SDRAM and cache accesses they are off,
so the FPGA's data pins and the Amiga's data bus do not see each other.
The address and strobe switches are on whenever the adapter owns the
bus.

### 4.11 No pause between two accesses (session R1, 28 December 2026)

**What was measured** (`docs/LOG.md` of 28 December 2026; `tools/chipprobe`, `tb/boot` with `agnus=1`). Until
this session the bus master ended an access at the rising edge of 7M that ends S7, said so to the ports, and
could begin the next access only at a rising edge at which the new request already stood: the next rising edge
but one at the earliest. Between two accesses the bus therefore stood still for one whole clock of 7M, where
the cycles of one access follow each other without a pause (4.6). One clock in five is not the whole cost. The
chip bus works in slots of two clocks of 7M (a colour clock), and a cycle to Chip RAM or a chip register is
answered only in step with them (4.3). Cycles of 4 clocks that follow each other without a pause stay in step;
a cycle that begins one clock late waits one more. So every word written to Chip RAM cost 6 clocks of 7M, not
4, and with a display of four bitplanes 7 on average, because every second such cycle falls into a slot that
the display's DMA has taken.

**The rule.** An access may begin at the very edge at which the one before it ends, as the second cycle of a
long word always could. Nothing else changes on the bus: every cycle is the 68000's of 4.1 and 4.2, AS is high
between two cycles for the same 211 ns as between the two cycles of a long word, the order of the cycles is
the program's, and no cycle is added, left out or joined with another.

**How.** Two things, both in `b64_bus.v`:

1. *The answer of an access is given when its last cycle's strobes go high* (the falling edge of 7M that begins
   S7; in the clock after it, when a read's data has been taken from the pins), not half a clock of 7M later at
   the end of S7. At that edge the cycle is over for the Amiga: the strobes are high, a write's data has been
   taken, a read's data is in the adapter's registers, and whether the cycle ended with DTACK or BERR was
   decided at the end of S4. The bus master finishes S7 by itself (R/W high, the data pins let go at its end).
   The ports thus learn half a clock of 7M earlier that the access is done, and their next request (the next
   queued write after 2 system clocks) stands before S7 ends. If it does, that edge is the next access's S0.
   Not answered early, but at the end of S7 or later as before: an access that ends with BERR; one answered
   with VPA (the CIAs); the interrupt acknowledge; and an access after which the interrupt lines must settle
   (section 6). For these nothing changes.
2. *An access may begin up to `LATE` system clocks after the rising edge of 7M* when the bus is idle. S0 does
   one thing, it puts the function code out, and the 68000's limit for that is 90 ns before AS, which falls a
   whole clock of 7M after S0's edge. `LATE` is the number of system clocks that leaves the function code 100 ns
   or more: 3 at 12x (105.7 ns), 4 at 14x and 16x, 5 at 20x, 6 at 22x (102.5 ns). The address comes at S1 as
   always, and everything from S1 on is where it was. This is for the core: after a read it needs some clocks
   to ask for the write that follows (6 in `OR.W D0,(A0)`), which is more than half a clock of 7M at 12x.
   The bus is given to another master (section 5) only at a rising edge, as before; an access does not begin
   late in a clock in which BR asks.

Hand-over times and what fits (system clocks from the answer to the next request at the bus master; S7 lasts
MUL/2 clocks and the request must stand 2 clocks before its end, or up to `LATE` after it):

| What follows | Clocks needed | 12x: up to 7 | 22x: up to 15 |
|---|---|---|---|
| The next queued write, or a read that waited for the queue | 2 | no pause | no pause |
| A fetch from the Amiga bus that follows a fetch | 2 to 4 | no pause | no pause |
| The write of a read-and-write instruction (`OR.W D0,(A0)+`, `BSET`, `MOVE.W (A0)+,(A1)+`) | 6 | no pause | no pause |
| The read of the next turn of a loop of reads (`ADD.L (A0)+,D0`, `DBRA`) | 13 | one clock of 7M, and one for the grid | no pause |

**What nobody can tell.** For the Amiga's hardware and for another bus master, two accesses without a pause
are what the two cycles of a long word are, and a 68000 runs its own cycles like that too. Each cycle's own
timing against 7M is unchanged except the function code of a late start, which keeps the 68000's limit. The
core gets a read's data, and the acknowledge of a write that is not queued, half a clock of 7M earlier than
before against the bus; in both cases the cycle's effect on the Amiga has happened (the strobes are high).
The accesses whose effect the core must wait for (section 6) keep their old end. The RESET instruction waits
for the bus master to be idle, not for its answer (section 7), so it still begins after S7.

**What it gives** (the drawing loops of `tools/chipprobe` on the 68030 build, clocks of 7M; the table of
`docs/LOG.md`): a fill by words takes 4 clocks a word (6 before), a fill by long words 8 (10), a span through
masks in five bitplanes with five bitplanes of display DMA 34 % fewer clocks at 12x.

**Tests** (`tb/adapter/README.md`). `tb/adapter/rom/nogap.s` with `gap_check.h` (`nogap=1`; the runs `no_pause`
of `tb/adapter/run.sh`): the order, the strobes and the written data of every data cycle of eight phases
(words, long words, registers and a register read between writes, read-and-write instructions on words, bytes
and long words, another master in the middle, code in Chip RAM, a read from an idle bus after 48 lengths of
code), no clock of 7M between the queued writes and between a read and its instruction's write, 100 ns
from a new function code to AS, and that accesses do begin late from an idle bus (at 22x the write behind a
read is asked for before S7 ends, so there only this count shows a late start that is missing: 26 of 214
accesses from the idle bus begin late in the run, none with the fault). Five faults can be planted (`tb_fault4` bits 15 to 19): no early answer, no
late start, the answer a clock too soon, a start up to 15 clocks after step 0, a start at S7's end although
another master asks; each makes a run fail. The measurement of the slots before the change was repeated on
the owner's A500 at 12x (`tools/chipprobe`'s floppy, 28 December 2026): the board's numbers are the bench's
within 0.25 %.

## 5. Bus arbitration

Devices on the expansion connector take the bus with BR, BG and BGACK,
as with a 68000. (The Amiga's own display and disk DMA does not: it
holds DTACK back, section 4.3.)

- BR low, seen through the synchroniser: the adapter finishes the cycle
  it is in. Between the cycles of one split access (section 4.6) it may
  give the bus away too; it must not give it away between the read and
  the write of a read-modify-write.
- It then stops driving the address, data, AS, UDS, LDS, R/W, the
  function codes and VMA, and one system clock later drives BG low and
  turns the address, strobe and data switches off. E keeps running.
- BG goes high again when BGACK has been seen low, or when BR goes high
  without BGACK ever coming.
- The adapter owns the bus again when BR and BGACK are both high and its
  own BG has been high for one 7M clock. It starts its next cycle at the
  next S0.
- While the bus is away, the core keeps running from the caches and the
  SDRAM. Only an access that needs the Amiga bus waits.
- Arbitration goes on while the core is in reset and while HALT is low
  (the 68000's manual says so for HALT). During the power-up hold the
  adapter drives nothing and BG stays high.
- As built (session A3): BR and BGACK are looked at once per clock of
  7M. "Between the read and the write of a read-modify-write" is the
  core's `d_rmw` level, so the bus is also kept from the start of the
  read (while Chip RAM writes queued before it are still being run) and
  for the few clocks until a CAS that does not write lets `d_rmw` go.
  Queued Chip RAM writes are separate accesses: the bus can be given
  away between any two of them.
- If BR is already low when the adapter leaves reset, it grants the bus
  like at any other time. (The reference gateware has a "passive" mode
  for a BR held low from power-up; that is for running beside another
  processor and is not planned here.)

Not in the first plan: answering the other master's cycles. A DMA device
on the expansion connector (a hard disk controller that writes straight
into memory) cannot reach the fast RAM in the SDRAM, because that RAM is
not on the Amiga bus. Until the adapter serves such cycles (a later
stage in the plan), such a controller must be told to use Chip RAM
buffers, or a `MEMF_24BITDMA`-style mask in its driver. This is risk R-6.

## 6. Interrupts

- IPL2 to IPL0 are active low on the bus. The adapter synchronises them
  and passes a level to the core only when two samples one 7M clock
  apart agree (the three lines do not change at the same instant). The
  core's `ipl` input is active high.
- The core acknowledges with a data read with function code 7 at
  `$FFFFFFF1` + 2 x level. The adapter runs it as the 68000's interrupt
  acknowledge cycle: FC2 to FC0 high, the level on A3 to A1, all other
  address lines high, R/W high, AS and both data strobes low (the
  68000's manual draws the cycle that way and notes that both strobes
  are asserted although only the low byte is read; corrected in session
  A3, this line said LDS only). Chip RAM writes still in the queue are
  finished first.
- The A500 answers with VPA. The adapter then completes the cycle in
  step with E, with VMA, as in section 4.5, and answers the core with
  `d_ack` and `d_avec` (autovector).
- If a device answers with DTACK instead, the vector number is the byte
  on D7 to D0, passed to the core in `d_rdata`.
- BERR ends it as a spurious interrupt: `d_berr`.
- Writes to the interrupt registers of the custom chips and the CIAs are
  never delayed (section 14), so that a handler's "clear the request"
  write has reached the chip before the core can look at `ipl` again.
- That alone is not enough for this core, and session A3 added two
  rules. A 68000 needs several clocks of 7M after such a write before it
  can take an interrupt; this core can lower its mask (RTE, or a move to
  the status register) a few system clocks later, while the IPL lines
  still show the request that was just taken away, and would then take
  the interrupt a second time.
  - **Settling.** After a write to `$DFx098` - `$DFx09F` (INTENA and
    INTREQ) and after every access to the CIAs (`$A00000` - `$BFFFFF`;
    reading a CIA's interrupt register clears its request), the access
    is acknowledged to the core `IPL_SETTLE` clocks of 7M later
    (parameter, 0 to 3; 3 as built: two looks of the filter and the
    lines' own delay). The level the adapter shows when the access ends
    is then the level after the access.
  - **Hiding.** From the first clock of such an access to its
    acknowledge the core is shown level 0 (level 7 is passed on: it is
    edge-triggered in the core, and a gap would make a second edge).
    The core runs on while a write is pending, so without this an
    instruction that is already in the core could lower the mask before
    the write has even reached the chip.
    As built since session A6: "such an access" is decided through a
    register, which hides the level from the access's second clock to
    the clock after its acknowledge; the first clock is hidden for
    every data access, whatever its address. An access that is not one
    of these therefore shows the core one clock of level 0, which the
    core does not act on (it wants two equal samples in a row), and a
    level that stays gets through between two accesses. The rule above
    is unchanged; the address decoder is no longer in the path from the
    core's address to the core's interrupt input (it was the design's
    worst path on 5 seeds of 16).
  The cost is 3 clocks of 7M (0.42 microseconds) on each of these
  accesses; nothing else is slowed. How long Paula and the CIAs really
  take from the write to the IPL lines is not in the documentation; the
  bench's model uses 100 ns (280 ns in one run). Open point O-13.
- Not covered: an interrupt request that a program takes away by some
  other access than the ones listed (none is known in an A500), and a
  mask lowered in the very clock in which the clearing write is issued
  (the core issues the write and runs the next instruction a clock
  later at the earliest; the test ROM's case, MOVE to SR right behind
  the write with everything already in the core, passes).

### 6.1 The interrupt just behind the access that takes its request away (session Q1, 27 December 2026)

The two rules above keep a request that software has taken away from
being taken **again**. They do not, and cannot, keep the core from taking
a request that it was shown **before** it asked for the access. Session
M1 met this with a real Kickstart 3.1: three times in one boot an
interrupt was taken right behind exec's write of `$4000` to INTENA, and
its acknowledge came when the IPL lines no longer asked for it. The bus
checker called that an error, and the last bullet of the checker's rule
said that it must not happen. This section says what happens, what a
real processor does in the same place, and what is allowed.

**What this design does** (measured by `tb/adapter/rom/irqoff.s`, both
processors, and the 68030 with translation on; 143,520 trials each, of
which 4,848 (4,896 with translation on) took the interrupt behind the
disabling write, none of them later than said here. These are the
numbers of the tree with sessions M1 and P1 merged, on which the
translation is faster (`docs/MMU_SPEC.md` 12.5.3); before that merge
they were 4,456 and 4,236. The tables of both are in `docs/LOG.md` of
27 December 2026). Let T be the
first clock in which the core asks its data port for an access of the
kind listed above (a write to INTENA or INTREQ, any CIA access); with
the 68030's translation on it is the core's own request, in front of the
MMU block. A level reaches the core's interrupt logic three clocks after
the adapter shows it (two samples and a register), and the core looks at
it where an instruction ends.

- (a) **At the end of the instruction that makes the access.** The core
  ends a writing instruction before it asks for the write: the write is
  committed, and the request for it follows one clock later (later if
  the port is busy). If the level was shown to the core three or more
  clocks before that instruction ended, the interrupt is taken there.
  The return address is the instruction behind the write. This is the
  case of a 68000 in the same place.
- (b) **In the clocks T to T + 2**, at the end of an instruction that
  ends there. The level was shown one or two clocks before the hiding
  began and is still on its way. Behind a write this can only be one
  short register instruction (two clocks in this core): one that reads
  or writes memory, or takes longer, does not end in time. The return
  address is then one instruction further. (A decision in clock T itself
  is case (a) again where the instruction's end and its request fall
  together.)
- Never later: from T + 3 to the access's acknowledge the core has
  level 0 in all three places, and when the access is acknowledged the
  lines show the level after it (settling).

In both cases the request was on the IPL pins before the core asked for
the access: between 16 and 36 clocks before (0.19 to 0.42 microseconds;
the filter's two looks take 14 to 25 clocks). A request that arrives
later than that is not taken before the access has had its effect. The
order of effects is kept: the write's bus cycle ends first, then the
interrupt is acknowledged (204 to 312 clocks later in the test), then
the handler runs; a handler that reads INTENAR finds the master bit
clear.

**What a real processor does.** The MC68020's manual (sections 6.1.9,
5.6 and 8.1.4; the MC68030's, third edition, sections 8.1.9 and 7.6,
says the same) describes it this way, in our words:

- The IPL lines are sampled at every falling edge of the clock; a level
  that is the same at two edges in a row is valid, is compared with the
  mask, and makes an interrupt pending.
- Whether an interrupt is pending is looked at once per instruction,
  whatever the bus is doing, and it is taken at an instruction boundary.
- The processor overlaps instructions with bus cycles: while one
  instruction's write is on the bus, instructions that need no bus cycle
  are executed, several of them when they come from the cache. Only NOP
  waits for the pending cycles. The manual says outright that a write
  that clears an interrupt request must be followed by a NOP before the
  mask is lowered, or the old request is taken again.

So on a real 68020 or 68030 in an Amiga the window is wider than (a) and
(b): the write to INTENA is a bus cycle of at least four clocks of 7M
(0.56 microseconds, 28 clocks of a 68030 at 50 MHz), the chip set then
takes its own time to change the lines (not documented; open point O-13),
and until then every instruction boundary is a place where the request
can be taken, with as many register instructions executed behind the
write as fit into that time. A 68000 takes a pending interrupt between
instructions too (its manual, section 6.3.2), and a request that arrives
while the MOVE to INTENA runs (20 clocks of 7M, 2.8 microseconds) is
taken behind it unless the chip set has taken it back by the instruction's
last bus cycle. Software on an Amiga therefore has to live with an
interrupt right behind the instruction that disabled it, on every
processor. Kickstart 3.1 does, as far as its bus cycles show (session
Q1's run of the whole design with the real ROM, `docs/LOG.md` of 27
December 2026; the ROM is a black box and only its bus cycles were
looked at): three times in the boot an interrupt (level 2, 3, 2) was
decided one clock before the core asked for a write of `$4000` to
INTENA. Each time the write's bus cycle came first, then the
acknowledge; the handler read INTENAR (bit 14 clear), touched no other
register of the chip set or of a CIA, and returned after about 30 more
fetches; the program went on to its write of `$C000` to INTENA, and
four bus cycles behind that write the same level was acknowledged
again, the handler read INTENAR (bit 14 set) and INTREQR and served the
request. The request was served once, after the interrupts were on
again.

**What is allowed, and what is not** (the bus checker's rule since
session Q1; `tb/adapter/irq_check.h`, used by `tb_adapter` and
`tb_boot`):

- The core may decide to take an interrupt at the end of the instruction
  whose access of the listed kind then follows (a), or in the clocks T to
  T + 2 of such an access (b). The acknowledge of such an interrupt may
  find the IPL lines changed by that access. The benches count these
  ("acknowledges that found the lines changed by that access").
- A decision in any later clock of the access, up to its acknowledge, is
  an error (level 7 excepted: it is never hidden).
- An acknowledge for a level that the lines do not ask for is an error in
  every other case, as before: when the level was only seen while the
  lines changed, when the request was taken away by an access that began
  more than two clocks before the core decided (the settling or the
  hiding failed), and when no such access took it away at all.
- For software: an interrupt of a level that an instruction disables can
  still be taken at that instruction's end, or at the end of one register
  instruction behind it, and nowhere later. The limit of each case in the
  test is its table's `lim`.

This is no fault of the design and nothing in the RTL was changed for
it: the window is the 68000's own case plus one register instruction, and
narrower than a real 68020's or 68030's by the manual.

## 7. Reset, HALT and power-up

| Event | What the adapter does |
|---|---|
| FPGA configured (power-up, or a new bitstream) | Drives RESET and HALT low for about 400 ms (the 68000's manual asks for 100 ms; the reference gateware uses about 394 ms, and its number is kept). SDRAM initialisation runs in this time. Everything of the adapter is reset, MapROM off. Then it lets both lines go and waits until both are seen high before the core leaves reset |
| RESET low from outside (Ctrl-Amiga-Amiga, the reset circuit) | The core is held in reset for as long as the line is low and at least 16 clocks of 7M. A cycle in progress is ended cleanly. The Chip RAM queue is emptied without writing. Autoconfig starts again. Kept: the SDRAM's contents (refresh never stops), MapROM state (section 11), the control register's mode bits, E |
| The core's RESET instruction (`reset_out`, 124 system clocks) | The adapter stretches it and drives RESET (not HALT) low for 132 clocks of 7M (the 68000 gives 124; the reference gateware's 132 is kept). The core is **not** reset. The adapter's autoconfig starts again, as for every device on the bus. The pulse starts when the Chip RAM queue is empty and the bus master is idle; from the instruction on, the adapter takes no new bus access from the core (and puts nothing in the queue) until the line is high again |
| The core's `halted` (double bus fault) | Drives HALT low and lights the red LED, until a reset |
| HALT low from outside, RESET high | The adapter starts no new cycle on the Amiga bus until HALT is high (the 68000 stops after the current cycle; the adapter also stops between the cycles of one split access). The core runs on until it needs the bus. Bus arbitration goes on. The adapter keeps driving the address and data lines (a 68000 lets them go while halted); nothing in an A500 depends on that |

The adapter tells its own RESET (from the RESET instruction) from an
outside one by knowing when it drives the line itself.

The reference gateware's notes say that on the real board the first
start after power-up failed and a second reset, issued automatically
when the processor was seen halted, worked; the cause was not found.
That work-around is not taken over. Session A7 has this as a named test:
if this adapter shows the same, the cause is looked for first (the
suspects are the reset release order and the SDRAM not being ready).

### 7.1 Loading a bitstream while the Amiga runs

Since 15 December 2026 the owner can do this: the module's USB-C lead
has its 5 V wire cut (data and ground stay), so the module runs from the
Amiga's 5 V and the iCELink drive and serial port should still appear on
the computer (not yet tested: the iCELink must enumerate without 5 V
from USB). Copying a `.bit` then reconfigures the FPGA under a running
Amiga. What happens, and why it does no harm:

1. **During configuration** (up to a few seconds) no FPGA pin drives:
   every pin is released with a weak pull-down at most. The five
   switch enables have no resistor on the board (Rev C board file: each
   net joins the SODIMM pad and the switch, nothing else), so the weak
   pull-down may turn those switches on; they then connect pins that do
   not drive. AS, the strobes, R/W, RESET and HALT are held by the
   motherboard's pull-ups. The running program is dead from this moment.
   E stops, so the CIAs' timers stand still. The SDRAM is not refreshed:
   fast RAM and a MapROM image are lost.
2. **In the first clock after configuration** every register has its
   initial value from the bitstream: RESET and HALT are driven low, the
   address, data, strobe, function code and VMA pins are not driven, all
   five switch enables are high (off), BG is high, `cfgout_n` is high.
   The bench checks this from the first moment of every run. No cycle
   can start, whatever state the Amiga was left in.
3. **For 394 ms** RESET and HALT stay low (the power-up hold). This is a
   complete reset of the Amiga's chips, the same as at power-up. The
   SDRAM goes through its whole power-up sequence again in this time
   (200 us without a command, precharge all, two refreshes, mode
   register), which is right for a chip that was cut off in the middle
   of something.
4. Then both lines are let go, and the core starts as after power-up,
   with MapROM off and both boards unconfigured.

So the design resets the machine by itself, and a second reset
(Ctrl-Amiga-Amiga) is only needed if it does not start cleanly. **One
difference from a power cycle:** Chip RAM and trapdoor RAM keep most of
their contents, so Kickstart may find traces of the system that ran
before. A result that matters (a cold start) is measured with a power
cycle. A `.bit` must not be copied while a disk is being written.

## 8. Memory map

What the adapter does with an address from the core. "Bus" means a cycle
on the Amiga bus.

| Address | What it is on an A500 | Adapter |
|---|---|---|
| `$00000000` - `$001FFFFF` | Chip RAM (and the ROM's image at the bottom after reset, while the overlay is on) | Bus. Writes go through the queue of section 14 |
| `$00200000` - `$009FFFFF` | Zorro II memory space | The part the fast RAM board was configured to: SDRAM. The rest: bus |
| `$00A00000` - `$00BFFFFF` | CIAs (`$BFD000`, `$BFE001` and their mirrors) | Bus (VPA cycles) |
| `$00C00000` - `$00DFFFFF` | Trapdoor RAM, real-time clock, custom chips at `$DFF000` | Bus |
| `$00E00000` - `$00E7FFFF` | Second ROM area on some machines | Bus, or the MapROM image if switched on (section 11) |
| `$00E80000` - `$00E8FFFF` | Autoconfig | The adapter's own board while one is waiting to be configured; bus after that |
| `$00E90000` - `$00EFFFFF` | Zorro II I/O space | The adapter's control board (64 KB, where it was configured to): internal. The rest: bus |
| `$00F00000` - `$00F7FFFF` | Cartridge and diagnostic ROM space | Bus |
| `$00F80000` - `$00FFFFFF` | Kickstart | Bus, or the MapROM image if switched on |
| `$01000000` - `$07FFFFFF` | nothing | No cycle. Reads give zero, writes are dropped, the access ends at once (decision D-3) |
| `$08000000` - `$08FFFFFF` | nothing | SDRAM, 16 MB, from power-up on |
| `$09000000` - `$FFFFFFFF` | nothing | As `$01000000`: no cycle, reads give zero |
| function code 7 | interrupt acknowledge only | Section 6 |

The address bus of the socket has A23 to A1 only. The adapter never
lets an address above `$00FFFFFF` out as a cycle, because the Amiga would
decode its low 24 bits as something else.

The map does not depend on how much memory the machine has. Chip RAM
(512 KB, 1 MB, 2 MB), trapdoor memory or none, A500 or A500+: all of it is
"bus", and the Amiga's own decoder decides what answers.

### 8.1 The ROM link (requirement W-1)

Added in session A7, part 3, from the owner. Some Kickstarts come from a
**WiFi ROM**: a ROM emulator in the Kickstart socket, built on a
microcontroller, which also carries a network link to the Amiga *through
ROM reads*. The Amiga sends a value by reading the word at window +
(value x 2), where the window is a part of the ROM space; the emulator
sends data back as the word that is read. It acts on every read that
reaches the socket. A read that is repeated, left out, merged with
another, moved or made in advance corrupts the link.

**Requirement W-1.** "ROM space" is `$F80000` - `$FFFFFF` and `$E00000` -
`$E7FFFF`.

| | Rule | How the design meets it |
|---|---|---|
| a | A data read of ROM space by the program is one read at the socket for each word, at exactly the address the program gave; the program gets the word that cycle returned | The address goes to the bus master as the core gave it. Nothing between the core and the bus keeps or compares data of the Amiga bus |
| b | ROM space is never cached, never read ahead by the data side, never read twice. The cycles are in program order. A long word is two word cycles, the lower address first, with no other access to ROM space between them | The caches cover the SDRAM only (D-4). The bus master runs one access at a time and finishes all its cycles before it looks at the next (4.6). The Chip RAM queue holds writes only, and a read waits until it is empty (section 14). Between the two cycles of a long word only another bus master can have the bus (section 5) |
| c | The same for instruction fetches, as far as a prefetch allows: each word is fetched once for each time the program flows through it. No data read of the window is ever repeated or made speculatively | See "What the core does" below |
| d | MapROM is off while a WiFi ROM is used: with MapROM active the reads of `$F80000` - `$FFFFFF` are answered from the SDRAM and never reach the socket | MapROM is off after power-up and stays off until a program switches it on with the keyed register write (section 9.1). Nothing in the adapter or its boot ROM does |

How other sizes appear at the socket, so that a driver can be written for
it: a byte read is one byte cycle (one strobe; the ROM sees the word's
address); a word at an odd address is two byte cycles; a long word at an
odd address is a byte, a word and a byte cycle. A driver of the link uses
words or long words at even addresses.

**What the core does (data reads).**
- A data read is made when its instruction is executed, never in
  advance, and once. There is no speculative data access.
- **Interrupts** are taken between instructions only. An instruction
  that has started, a `MOVEM` from the window included, finishes before
  the interrupt is taken and is not run again.
- **A bus error** (BERR) is the one case in which a read can be made
  twice, and only if the handler asks for it. An access that ends with
  BERR runs no further cycles, and the adapter does not retry. The core
  then recovers by *restart* (`docs/ARCH.md` section 15): if the
  handler returns with RTE and leaves the fault to be rerun, the whole
  instruction is run again, so window reads the instruction had already
  made are made again. Nothing in an A500 drives BERR, and the adapter
  has no time-out that makes one (O-9). A driver that wants to be safe
  beside a device that does uses single `MOVE` instructions for the
  window, with nothing else in them that can fault.
- **BERR with HALT**, the 68000's retry, is taken as a bus error (D-8),
  so the adapter never repeats a cycle by itself.
- **A reset** can cut a cycle short. The link has to start afresh after a
  reset in any case.
- `TAS` and `CAS` on ROM space are one read cycle and one write cycle.

**What the core does (instruction fetches).** Instructions are fetched as
whole aligned long words (two word cycles, the lower address first), up to
two long words ahead of the instruction being executed. Therefore:
- In straight code every word is fetched once, in order.
- After a jump, branch or exception, words already fetched are dropped;
  some of them were never executed. After an interrupt the words that
  had been fetched ahead are fetched again. This is harmless for code,
  and is why **the window must be read with data reads only**.
- A fetch can reach the bus before an earlier instruction's data read.
  Fetches and data reads keep their order among themselves, not with
  each other.
- The fetch never jumps ahead to a branch's target. It can only run on
  past the end of the code. **The window must not start within 16 bytes
  after the end of code that runs from ROM**, or the fetch could run
  into it. (Two long words ahead is 8 bytes; 16 leaves room.) Since
  A14b the core has a branch predictor, which does fetch at a
  remembered target ahead of a jump; the adapter names the ROM space
  to it as a place without guesses (`b64_top.v`, the core's parameters
  `PRED_X0M` to `PRED_X1V`; `docs/ARCH.md` section 22.7), so in ROM
  space this sentence still holds, also while MapROM is active.

If caching the ROM is ever looked at again, see O-2.

**Tested** by the runs `rom_link` of `make -C tb adapter`
(`tb/adapter/rom/link.s`, `link_check.h`): the window read by words, long
words and bytes, from loops in fast RAM (out of the instruction cache,
and with the cache emptied every round) and in the ROM itself, with
interrupts arriving, with bus errors, with another bus master; the model
compares every ROM space cycle with the expected one, in order and in
number. Two must-fail runs repeat one ROM read on the bus and let the data
port keep a ROM word.

## 9. Autoconfig

The adapter presents two Zorro II boards at `$E80000`, one after the
other, in the way the Amiga Hardware Reference Manual describes: each
register is a byte read as two nibbles on D15 to D12 at two successive
even addresses, all registers but the first inverted; a write to the
base-address register (`$48`, with `$4A` holding the low nibble for a
board that takes it) configures the board; a write to `$4C` shuts it up.

| | Board 1: fast RAM | Board 2: control and boot ROM |
|---|---|---|
| Type byte | Zorro II, add to the free memory list, no boot vector, size 8 MB (`$E0`) | Zorro II, boot vector valid, size 64 KB (`$D1`) |
| Product | 13 | 14 |
| Manufacturer | 5194 (`$144A`) | 5194 |
| Boot vector | none | points into the board's ROM |
| Space | the 8 MB memory space | the I/O space (`$E90000` on) |
| If shut up | offers itself again as 4 MB, then 2 MB, then 1 MB, then gives up | stays away until the next reset |

Manufacturer number 5194 with products 13 and 14 are the numbers
assigned to the Base64 for exactly these two functions (they are in the
reference gateware); the owner's existing tools look for them.

- The chain: board 1 is offered first, then board 2. When both are
  configured or shut up, accesses to `$E80000` go to the Amiga bus and
  the adapter drives `cfgout_n` low, so that devices on the expansion
  connector configure after it. `cfgin_n` is read: the adapter's boards
  appear only while it is low. **It is not tied low on the board** (O-6,
  read from the Rev C board file in session A7): the net joins the FPGA's
  bus switch U6 (always on), a 10 k resistor R5 to the supply, and pin 2 of the
  header J2, whose pin 1 is CFGOUT and pin 3 ground. A jumper on J2 pins 2
  and 3 makes the Base64 the first board of the chain; without it
  `cfgin_n` stays high and neither board ever appears.
- Autoconfig cycles for the adapter's own boards are answered inside the
  FPGA and do not appear on the Amiga bus.
- A reset from outside and the RESET instruction both put the two boards
  back to "not configured".
- Kickstart 1.3 configures an 8 MB board and calls a boot vector; so do
  the later ones.

As built (`rtl/adapter/b64_zorro.v`; board 1 in session A4, board 2 in
A6): board 1 is offered first, then board 2; `cfgout_n` goes low when
both are configured or have given up. Bytes and words can be read and
written. Board 1 takes its base (A23 to A20) from D15 to D12 of the
write to `$48`. Board 2 takes its base (A23 to A16) from D15 to D8 of
the write to `$48`, the whole byte, as the Hardware Reference Manual
describes that register; a write to `$4A` (the low nibble alone) is
accepted and ignored for both. Board 2's flags byte is zero (it can be
shut up, and it may be placed anywhere in the I/O space), and its boot
vector register reads `$2000` (section 9.2 says why). The second word
of a long word read is `$FFFF`. The registers
answer the data port only: a fetch from `$E80000` goes to the Amiga
bus. A configured board 1 is fast RAM only where it lies inside
`$200000`-`$9FFFFF`.

### 9.1 Board 2: the control board

64 KB. Its registers are laid out as the reference gateware lays them
out (open point O-8 asked how far that compatibility must go). Since
session M1 (27 December 2026) the program that uses them is this
project's own, `tools/maprom` (section 11.2), written from this section:

| Offset | Access | What |
|---|---|---|
| `$0000` - `$EFFF` | read | Boot ROM, 2 KB in one block RAM, repeated through the range. A program of this project's own (section 9.2) |
| `$F000` | read word | The identification word `$544D` |
| `$F002` | read word | A version: `$0100` |
| `$F004`, `$F006` | read word | Zero (the reference gateware has counters here; this adapter has none) |
| `$F008` | read and write word | MapROM control. Bit 0: load (writes to the ROM addresses go to the image). Bit 1: active (reads of the ROM addresses come from the image). Reads give the two bits in the low byte |
| `$F00A` | read and write word | Mode, new in this adapter. Bit 0, strict mode: CACR rules the caches from every reset on, as on the chip, and not only from its first write (section 13.5; its meaning since session C1, 27 December 2026). Other bits reserved, read as zero |
| the rest of `$F000` - `$FFFF` | read | Zero |

Writes are decoded only inside the board's configured 64 KB.

A base address below `$200000` or in `$F80000`-`$FFFFFF` is refused, as if the board had been shut up (session A10: the
address decoder relies on it). The system does not give one: the board asks for I/O space.

As built in session A6 (`rtl/adapter/b64_ctl.v`):
- A write changes a register only when it is a **word** write to
  `$F008` or `$F00A` with **`$5A` in the upper byte** of the word (as
  in `move.w #$5A03,base+$F008`). Byte writes, long word writes, writes
  without the key and writes anywhere else on the board are
  acknowledged and do nothing.
- Reads work with every size and at every alignment (5 clocks). The
  board answers the data port only: an instruction fetch from its
  addresses goes to the Amiga bus. Nothing needs to run code from the
  board: the system copies the boot ROM to RAM before it calls it.
- After power-up (a new bitstream) all three bits are zero. The RESET
  line, whoever drives it, clears load and leaves active and the mode
  bit as they are.

### 9.2 The boot ROM

A short program, written for this project (`fw/bootrom.s`, session A6),
called by Kickstart through the boot vector when it configures board 2.
It adds the 16 MB at `$08000000` to the system's free memory with
exec's `AddMemList`, with a priority above the Zorro II RAM so that
programs get it first. Nothing else in the first plan.

As built, from Commodore's documentation (the sources are listed in the
log entry of session A6):

- The image starts with the structure the system expects at the board's
  base plus the boot vector (a "DiagArea"): one byte that says how the
  image is to be read and when it is to be called (`$90`: by words, at
  configuration time), a flags byte (zero), the image's size (74
  bytes), the offsets of the routine to call at configuration time, of
  the boot routine and of a name, and two reserved words.
- expansion.library copies the image to RAM and calls the configuration
  routine there with the board's base in A0, the copy in A2, the
  board's ConfigDev in A3, ExpansionBase in A5 and ExecBase in A6. The
  routine calls `AddMemList` (exec's entry at -618) with size
  `$01000000`, attributes fast and public (5), priority 10, base
  `$08000000` and a name that lies in the copy (exec does not copy the
  name), keeps D2 to D7 and A2 to A6, and returns 1, so that the copy
  stays in memory.
- The boot routine only returns. It is there because the system ignores
  an image whose boot routine's offset is zero. No boot node is made
  and no resident tag is in the image.
- **The boot vector is `$2000`, not zero,** and the ROM repeats every
  2 KB, so that `$2000` is its first byte again. Commodore's include
  file calls the vector a word offset while the manual's example treats
  it as a byte offset; with the repeat both readings find the image.
  jbilander's board uses the same value and reports that it works on
  Kickstart 1.3 and 3.1.4 hardware (`docs/THIRD_PARTY.md`).
- Kickstart 1.3 reads a DiagArea by nibbles or by words, not by bytes
  (the include file says so), which is why the image is word wide.

What simulation cannot show: that the four Kickstarts call it. The test
ROM's stand-in does what the documentation says expansion.library does
(section 8.2 of `docs/ADAPTER_ARCH.md`, item 9); the first real call is
session A7's.

The reference gateware carries a 454-byte image for the same purpose
without its source. It is not used: this project writes its own.

## 10. Fast RAM

| Region | Size | Where in the SDRAM (byte address) | How the system finds it |
|---|---|---|---|
| Zorro II | 8 MB (or 4, 2, 1) | `$0000000` - `$07FFFFF` | Autoconfig, board 1 |
| MapROM image of `$F80000` | 512 KB | `$0800000` - `$087FFFF` | Section 11 |
| MapROM image of `$E00000` | 512 KB | `$0880000` - `$08FFFFF` | Section 11 |
| unused | 7 MB | `$0900000` - `$0FFFFFF` | (open point O-7: it could be offered too) |
| 32-bit | 16 MB | `$1000000` - `$1FFFFFF` | At `$08000000`, added by the boot ROM |

The layout is the reference gateware's, so that an image loaded by an
existing tool sits where this adapter expects it.

All of it is served through the caches (section 13); in session A4,
before the caches exist, every access goes to the SDRAM controller.
Only the core reads and writes it.

Fast RAM does not wait for the Amiga bus: the core goes on in fast RAM
while Chip RAM writes wait in their queue and while the bus is granted
to another master.

A limit, as built: an access that starts in the last three bytes of a
region and runs over its end (a long word at `$9FFFFE` with an 8 MB
board at `$200000`, or at `$08FFFFFE`) is not split between the SDRAM
and what lies behind the region; it goes on in the SDRAM's next long
word (the MapROM image's first one, or the Zorro II board's first one).
No program has a reason to do this: the memory list never holds a
block that ends in the middle of a long word at the region's end.

## 11. MapROM

The owner deferred it on 16 December 2026 and asked for it on 27 December
2026: session M1 reviewed it against today's design (section 11.1), wrote
the program for the Amiga side (section 11.2) and tested both in
simulation. It is in every build, off until the program switches it on.
**It has not run on a board yet.** It must stay **off with a WiFi ROM** in
the socket (section 8.1, rule d).

- With **load** on, a write to `$F80000` - `$FFFFFF` goes to the image in
  the SDRAM and not to the Amiga bus. (`$E00000` - `$E7FFFF` is not part
  of it: decision D-6, and nothing is built for it.)
  A utility reads a Kickstart file and writes it there. A 256 KB
  Kickstart is written twice, so that it appears at `$FC0000` too.
- With **active** on, reads of those addresses come from the image.
  Writes are dropped (unless load is on).
- **Active survives a reset**, both the RESET instruction and a reset
  from outside: this is the point of it. The utility sets active and
  resets the machine; the new Kickstart starts from the image. **Load**
  is cleared by any reset.
- Power-up (and a new bitstream) clears both.
- The overlay: after a reset the Amiga shows its ROM at address 0 until
  the ROM switches that off, and the core reads its reset vectors from
  address 0. With active on, the adapter gives the first two long words
  after a reset (`$00000000` and `$00000004`) from the image, so that the
  reset vectors are the new ROM's. All later accesses below `$200000`
  go to the bus as always. (Kickstart's own start-up code runs at its
  ROM address and turns the overlay off.) Decision D-5.
- Whether the `$E00000` image is wanted is the utility's choice: a
  second control bit is not planned; active covers both ranges only if
  the utility loaded both. First plan: active covers `$F80000` only and
  `$E00000` is a later addition (decision D-6).

As built in session A6 (`rtl/adapter/b64_ctl.v`, `b64_decode.v`):

- The image is 512 KB at SDRAM address `$0800000`. A 256 KB Kickstart
  must be written twice by the utility (at `$F80000` and at `$FC0000`).
- A register write is applied two clocks after the data port's request
  appears, three clocks before its acknowledge. The instruction cache
  is told in the first clock of the new map (section 13.4). The
  instructions the core has already fetched when the write is made are
  executed as they were fetched: a program that switches the ROM under
  itself must expect that, as on any 68020 with a prefetch. The
  intended use is: load, set active, reset.
- The reset vectors: a counter is set to 2 by every reset of the core
  and counts the data accesses that end. While it is not zero and
  active is set, reads of `$000000` - `$000007` come from the image's
  first eight bytes. (The core reads its vectors on the data port,
  `docs/INTERFACE.md`.) The RESET instruction does not reset the core
  and so reads no vectors.
- The image is fast RAM as far as the caches go: code that runs from it
  is cached, and the Amiga bus sees no cycle for it.
- "Power-up clears both" is the registers' initial value in the
  bitstream; simulation shows it only as the first values the test ROM
  reads.

### 11.1 The review of session M1 (27 December 2026)

What session A6 built was read again against the design as it is now: the
68030 with its MMU and its two caches, the IDE board with its ROM in the
SDRAM, the resets, and the bus timing 1/3. **No fault was found in the
RTL, and session M1 changed none of it.** What the review found:

| # | What | Result |
|---|---|---|
| 1 | The 68030's caches and marks. Both caches and the marks of the translation are keyed on the SDRAM address the decoder gives, and a change of the map clears the instruction cache and the marks in its first clock | Right as built. Tested: code runs from the image right after the switch, in the 68030 build (`tb/maprom/core.sh`) |
| 2 | The reset vectors with the 68030: the first two data accesses after the core's reset come from the image when active is set | Right as built. Tested with a reset from outside while an image runs, and with Kickstart 3.2.2 as the image |
| 3 | The IDE board: its ROM is at SDRAM `$0900000`, the image at `$0800000` to `$087FFFF`: they do not overlap. The flash's copy at start does not touch the image | Right as built. Tested: Kickstart from the image finds the board and starts from the card |
| 4 | The RESET instruction and a reset from outside: both clear load and keep active | Right as built. Was tested by A6 on the 68020 only; now on both processors |
| 5 | **An interrupt acknowledge is a cycle on the Amiga bus.** On an A500 it is answered by the ROM in the socket (the autovector's number is read from its last 16 bytes), also while MapROM is active | A rule for the user, not a fault: **the socket must hold a Kickstart ROM while MapROM is used.** Every Kickstart has the same words there. Tested: with an image active, interrupts are taken and their acknowledges are the only cycles at the socket ROM |
| 6 | With active set and load clear, a reset in the middle of a load would start a half-written image | The program switches active **off** before it writes (section 11.2). Tested with a must-fail case |
| 7 | The text of this section said that load also covers `$E00000`. It never did | Text corrected above (D-6) |
| 8 | A write of more than one byte that begins in the last three bytes of the 8 MB of Zorro II fast RAM (`$9FFFFD` to `$9FFFFF`) and runs over its end is completed in the SDRAM, whose next bytes are the image's first three | Not repaired here: it is in the data cache's path, outside this session's files, and no program does it (the address after the board is `$A00000`, which is nothing). Open point O-361 |
| 9 | A WiFi ROM in the socket cannot be seen by the adapter or by the program | A rule for the user (section 8.1, rule d), said in the program's text |
| 10 | Not tested by A6: a real Kickstart as the image, a 256 KB image written twice, interrupts with an image active, the 68030 build, the build with the IDE board | Tested now (`tb/maprom`) |

Seen in the same session and **not MapROM's**: with MapROM off, the core
took an interrupt three times right after the instruction of exec that
switches all interrupts off, so that the acknowledge came for a level the
lines no longer asked for (section 6 says that must not happen; the
bench's checker reports it). `docs/LOG.md`, 27 December 2026, section 3.1;
open point O-366.

### 11.2 The program `maprom` (session M1)

`tools/maprom`: a program for the Shell, for Kickstart 1.3 and newer,
written from this specification. Its user text is `tools/maprom/maprom.txt`.
It finds the control board through expansion.library (manufacturer 5194,
product 14) and checks the identification word before it writes anything.

| Command | What it does |
|---|---|
| `maprom` | The state: the board, active or not, the version words of the ROM as the processor reads it, exec's version |
| `maprom CHECK file` | Says what the file is. Needs no board |
| `maprom LOAD file [FORCE]` | Checks the file, loads it, compares, sets active, resets |
| `maprom OFF` | Clears both bits, resets |

**The file.** 524,288 bytes, or 262,144 bytes (then written twice).
Refused: any other size; a file that begins with `AMIROMTYPE1`
(encrypted); a file whose words have their bytes exchanged; a file that
does not begin with a byte `$11`; a long word at offset 4 (the reset
vector's start address) that is odd or outside `$F80000` - `$FFFFFF`; a
second word that is not `$4EF9` (a ROM for the place that is not a
Kickstart: DiagROM); a sum of all long words (the carry added back) that
is not `$FFFFFFFF`; a length, 20 bytes before the end, that is not the
file's. The last three can be overruled with `FORCE`.

**The order of a load** (`tools/maprom/core.s`, which runs from the
program's own memory, in supervisor state, with the interrupt mask at 7
from its first instruction to the reset; nothing of it calls the ROM):

1. If the processor has an MMU and its translation is on (TC's bit 31):
   stop, nothing changed. The program does not switch a translation off
   that belongs to another program. (The MMU is found by trying an MMU
   instruction with the program's own exception vectors, so a 68020 or a
   68000 is told apart from a 68030.)
2. Check the identification word again.
3. Write `$5A01`: load on, **active off**. From here the ROM addresses
   read the socket's ROM and write the image, so a reset from outside in
   the middle of the load starts the socket's Kickstart.
4. Write the file's long words to `$F80000` (a 256 KB file also to
   `$FC0000`).
5. Write `$5A02`: load off, active on. Read all 512 KB back and compare.
   If one long word differs: write `$5A00`, return, and say where.
6. VBR to zero, the caches off and cleared (CACR `$0808`), both
   transparent translation registers off (68030), the stack pointer and
   the start address from the image's first two long words, then the
   RESET instruction and the jump, both in one long word that was fetched
   before RESET ran. Active survives the RESET; the new Kickstart starts
   cold.

`OFF` is step 1 and 2, `$5A00`, and step 6 with the socket's ROM.

Before step 1 the program waits 1.5 seconds (dos.library's Delay) so that
its text is seen and the file systems have written what they hold. It does
not ask "are you sure" (so that it can be used in a script) and it has no
command that sets active without a load: an image can only be switched on
right after it was compared.

**Not done by the program:** it cannot see a WiFi ROM; it does not know
which Amiga a Kickstart file is for; it loads nothing to `$E00000` or
`$F00000`.

**Tests** (all in simulation; `tb/maprom/README.md`): the file checks in
vamos (`make -C tools/maprom test`); `core.s` itself on the whole design,
both processors, with must-fail cases for each of its rules
(`tb/maprom/core.sh`); the program itself, started by Kickstart 3.1 from
the IDE board's card, loading Kickstart 3.2.2 (`tb/maprom/kick.sh`). The
results are in `docs/LOG.md`, 27 December 2026.

## 12. SDRAM

### 12.1 The device (from its datasheet, speed grade -6)

| Parameter | Value | In system clocks (11.75 ns) |
|---|---|---|
| Clock period at CAS latency 2 | 10 ns minimum | 85.13 MHz is allowed with latency 2 |
| Access time from clock; output hold | 5.4 ns at latency 2 and 3; 2.5 ns | section 12.4 |
| Input set-up; hold | 1.5 ns; 0.8 ns | |
| Row to column delay | 18 ns | 2 |
| Precharge time | 18 ns | 2 |
| Row active time, minimum | 42 ns | 4 |
| Row cycle, refresh cycle | 60 ns | 6 |
| Activate to activate, other bank | 12 ns | 2 |
| Last data in to precharge | 12 ns | 2 (0.25 ns to spare: use 2, never 1) |
| Mode register set to next command | 2 clocks | 2 |
| Refresh | 8,192 rows in 64 ms | one every 664 clocks at most |
| After power-up | 100 µs of clock, then precharge all, at least 2 refreshes, mode register | the datasheet says 200 µs in one place: 200 µs is used |

### 12.2 How it is used

- CAS latency 2 (3 above 12x, section 3.1). Burst length 8 for reads, sequential, wrapping; single
  location for writes (mode register `$223`).
- A 16-bit word at byte address B of the SDRAM (section 10) is at row
  B[24:12], bank B[11:10], column B[9:1].
- One row may stay open in each bank. An access to an open row needs no
  activate; another row in that bank needs precharge (2 clocks) and
  activate (2 clocks) first.
- A cache line is 16 bytes: 8 words, one burst, which never crosses a
  row. The burst starts at the word the core is waiting for and wraps
  inside the line.
- A long word write is two write commands in successive clocks. Byte
  writes use the two data mask lines.
- Refresh: one auto-refresh every 640 system clocks. It closes all rows
  (precharge all, 2 clocks; refresh, 6 clocks), so it costs about 8
  clocks plus the re-opening of rows afterwards, about 1.5% of the time.
  It waits for a burst in progress. It never stops, also while the Amiga
  is in reset.

As built in session A4 (`rtl/adapter/b64_sdram.v`):

- A read is 1 to 4 long words (2 to 8 words of the burst); a read of
  fewer than 4 is ended by a burst stop command, timed so that the last
  wanted word is the last one driven. Without caches the ports read one
  long word, or two for an access that crosses into the next long word
  of the same line.
- The write buffer (8 entries) is in the controller. A read is started
  only when the buffer is empty and no write is in progress, so a read
  sees every write before it; the buffer has no reset and is always
  written out, also when the core is reset.
- A request is registered before the row comparison (one clock), as
  session A2b's measurements asked for. From the core's request to the
  acknowledge, without caches: a read with the row open 9 clocks, with
  the bank closed 11, with another row open in that bank 13; a write 2
  (3 over two long words).
- The precharge before a refresh is "precharge all" only if a row is
  open. Refresh waits for the access in progress, never longer than a
  4 long word read. Measured over the regression: the longest gap
  between two refreshes is 7.64 µs (the rule allows 7.81 on average).
- The controller has no reset: the power-up sequence runs once, 200 µs
  after configuration, and refresh never stops.

### 12.3 Latency targets (system clocks, from the core's request to the acknowledge)

| Access | Target | Used in the estimate |
|---|---|---|
| Instruction read, hit in a recently used line or the next line | 2 | 2 |
| Instruction read, other hit | 5 | 5 |
| Data read, hit in a recently used line | 3 | 3 |
| Data read, other hit | 6 (built in A5: 5) | 6 |
| Read miss, instruction | first long word after about 11 (row open) to 15 (another row open in that bank); the other three long words of the line follow 2 clocks apart and can be used as they arrive | 13, then 2 per long word |
| Read miss, data | as above plus the wait for writes to the same memory still in the buffer | 15 |
| Data read over two long words | 3 more (built in A5: 6 in all when both long words are in recently used lines, 9 to 13 otherwise) | 3 more |
| Write | 2 (into the write buffer); the SDRAM write itself takes about 6 clocks per long word behind the core's back | 2; 6 |

### 12.4 Pin timing

The SDRAM's clock is the system clock inverted (an output DDR cell
sending 0 then 1), so its rising edge is in the middle of the FPGA's
clock period. Commands, addresses and write data leave the pins' output
flip-flops at the FPGA's edge and are steady around the SDRAM's edge:
about 5.9 ns less the FPGA's output delay before it, more than that
after it.

Read data, calculated again in session A4 with the delays the first
version left out. Let L be the delay of the SDRAM's clock on its way
out of the FPGA (from the internal clock edge to the SDRAM's pin) plus
the delay of the data on its way in (from the FPGA's pin to the
capturing flip-flop). A word that the SDRAM starts to drive at its edge
in system clock k is valid at the capturing flip-flop from 11.27 ns + L
after the FPGA's edge k (half a period, L, 5.4 ns access time) until
20.12 ns + L (one and a half periods, L, 2.5 ns hold).

| Capture | At | Works for L |
|---|---|---|
| Falling edge of clock k+1 (then a rising-edge register) | 17.62 ns | up to 6.35 ns |
| Rising edge of clock k+2 | 23.50 ns | from 3.38 ns up to 12.2 ns |

Both give the word to the state machine in the same clock, so the edge
is one parameter (`RD_EDGE` of `b64_sdram.v`, `SD_RD_EDGE` of the top
level) and nothing else changes. The simulation agrees: with the
datasheet's worst-case times the falling-edge build passes with L up to
6 ns and fails at 7; the rising-edge build passes from 4 to 9 ns and
fails at 2.

L is not known for the board: an output cell's clock-to-pin delay is a
few nanoseconds and the input path adds one or two, so L is probably
between 4 and 6.5 ns. That is inside the rising edge's window with
0.6 to 3 ns to spare against the worst-case hold time, and near the
upper end of the falling edge's window (0 to 2.3 ns to spare against
the worst-case access time). The first version of this section,
with L taken as zero, preferred the falling edge; with L counted
**the rising edge looks like the safer first choice**, which also fits
the fact that the reference gateware captures on the rising edge and
works on real boards. The default stays the falling edge until the
memory test on the owner's board (session A7, both edges) has decided;
it is one parameter. If neither edge has margin, one of the free PLLs
can make a shifted SDRAM clock from the 85.13 MHz.

### 12.5 The SDRAM at the test speeds 16x, 20x and 22x (session F1, 27 December 2026)

The device's limits are kept at every speed (section 3.2 says why: this is not the core's logic). All three
clocks are shorter than 10 ns, so the CAS latency is 3 (6 ns at least: 22x has 6.41 ns for PAL and 6.35 ns
for NTSC). The mode register is `$233`.

**The waits**, as parameters of `b64_sdram.v` (`T_RP`, `T_RCD`, `T_RC`, `T_WRX`; the top level's `SD_TRP`,
`SD_TRCD`, `SD_TRC`, `SD_TWRX`), in clocks, with the time they give at the shorter (NTSC) period:

| | Limit | 12x | 16x | 20x | 22x |
|---|---|---|---|---|---|
| Precharge to activate or refresh, `T_RP` | 18 ns | 2 | 3: 26.2 ns | 3: 21.0 ns | 3: 19.1 ns |
| Activate to read or write, `T_RCD` | 18 ns | 2 | 3: 26.2 ns | 3: 21.0 ns | 3: 19.1 ns |
| Refresh to the next command, `T_RC` | 60 ns | 6 | 7: 61.1 ns | 9: 62.9 ns | 10: 63.5 ns |
| One clock more behind a write, `T_WRX` | | 0 | 0 | 1 | 1 |
| Activate to the earliest precharge (`T_RCD` + 3 + `T_WRX`: the shortest way is a single write) | 42 ns | 5 | 6: 52.4 ns | 7: 48.9 ns | 7: 44.5 ns |
| Last data in to precharge (2 + `T_WRX`) | 12 ns | 2 | 2: 17.5 ns | 3: 21.0 ns | 3: 19.1 ns |
| Activate to activate in another bank | 12 ns | 2 | 3 | 3 | 3 |
| Refresh every (`SD_REF`) | 7.81 us on average | 640 | 853 | 1,066 | 1,173 |

At 20x the extra clock behind a write is needed by NTSC's period only (six clocks are 42.3 ns for PAL and
41.9 ns for NTSC); one file serves both, so it is there. The values are checked three times: by
`tools/fast/clkplan.py` when they are chosen, by the SDRAM model of the benches in nanoseconds on every
command (also the clock's period against the latency that was set), and by `syn/fast/idcheck.py` from the
parameters the synthesis reports for each file that is built.

**The read data.** With L as in section 12.4 and T the period, the word that the SDRAM starts to drive at its
edge in clock k can be taken at three places. The third is new: the falling edge one clock later, with one
clock more before the state machine has the word (`RD_EDGE` 2, "late").

| Capture | Works for L | 16x (8.81 ns) | 20x (7.05 ns) | 22x (6.41 ns) |
|---|---|---|---|---|
| Falling edge of clock k+1 (`RD_EDGE` 0) | up to T - 5.4 | up to 3.4 ns | up to 1.6 ns | up to 1.0 ns |
| Rising edge of clock k+2 (`RD_EDGE` 1) | T/2 - 2.5 to 1.5 T - 5.4 | 1.9 to 7.8 ns | 1.0 to 5.2 ns | 0.7 to 4.2 ns |
| Falling edge of clock k+2 (`RD_EDGE` 2) | T - 2.5 to 2 T - 5.4 | 6.3 to 12.2 ns | 4.6 to 8.7 ns | 3.9 to 7.4 ns |

**The pins, by construction.** In the 12x files the registers of the SDRAM's address, command and data
outputs are in the pins' own cells, but the register that takes the read data and the one that switches the
data pins' outputs on are ordinary flip-flops with a routed wire to the pin: 0.9 to 2.4 ns to the capture
register and 2.0 to 4.7 ns from the enable to the sixteen pins in the placements that were looked at, different
for every pin and every placement. At 11.75 ns that has room (and is not changed: O-384). At 6.4 ns it has
none: the SDRAM takes write data 3.2 ns after the FPGA's edge and wants them 1.5 ns earlier, which leaves
1.7 ns for the enable. **So in a build with `B64_FAST` every register at an SDRAM pin is in that pin's own
cell**: the 36 outputs as before, a data enable of its own for each of the sixteen data pins (`dq_t` of
`b64_sdram.v`, through the pin's buffer cell itself, so that no inverter stands between), and the register
that takes each data pin, at whichever edge. The clock pin is such a cell too. Then data, enable and clock
leave their pins after the same delay, the SDRAM sees its inputs change half a period before its clock edge
whatever the placement is, and L is only the delay of an output cell and its pin plus that of an input pin
and its cell. `syn/fast/paths.py` checks it in every file that is built: 36, 16 and 16 pin cells and no routed
net at an SDRAM pad; the script fails otherwise.

**The estimate of L for this structure.** The FPGA's data sheet gives 4.1 ns at most from a clock to an
output pin when the clock's tree is taken out, and 0.85 ns of set-up at an input pin's register: about 5 ns
in the worst case, about 3 to 3.5 ns for a chip at room temperature. The owner's board agrees: at 12x both
edges passed its memory test, which puts L plus that file's 0.9 to 2.4 ns of wire between 3.4 and 6.35 ns
(section 12.4's table), so L itself between about 2.5 and 4 ns. **L is taken as 2.5 to 5 ns.** With that:

- **16x: rising** (1.9 to 7.8 ns) covers all of it. Late is offered as the alternative.
- **20x: rising** (1.0 to 5.2 ns) covers all of it. Late (from 4.6 ns) is the alternative if L is at the top.
- **22x: rising** (0.7 to 4.2 ns) covers the estimate from the board; **late** (3.9 to 7.4 ns) covers the
  upper part of the data sheet's range. Rising is the first choice, and the memory test is offered with both.
- The plain falling edge (up to 3.4, 1.6 and 1.0 ns) is not built.

These windows are the SDRAM's worst cases (5.4 ns to drive, 2.5 ns of hold); a real chip at room temperature
drives sooner and holds longer, so a board usually passes somewhat outside them. **The memory test of a speed
is run before a processor file of that speed**, and the processor file with the edge that passed is the one
to load.

**The memory test** (`rtl/fast/fast_sdram.v`, built by `syn/fast/memtest.sh` as `fast_sdram_NNx_edge`) is
`a7_2_sdram`'s test (the small 68020 system on the module, without the Amiga's bus) with the new clock: the
12x pin feeds the PLL as in a processor file, 7M is used only to make the reference, and the test starts when
the PLL has locked. It prints `fast_sdram_NNx_edge` and its result on the serial line at 115,200 baud and
shows it on the LEDs as `a7_2_sdram` does. If 7M is missing (the module outside the Amiga) the PLL does not
lock and the test does not start: nothing is sent and the blue LED does not change.

**The clock pin.** The SDRAM's clock is still the system clock through an output DDR cell. At 22x its high
and low times are 2.9 ns at the PLL's worst duty cycle (45 %), against the 2.5 ns the device needs.

## 13. Caches and cache control

### 13.1 What is cached

Only memory in the SDRAM: the Zorro II fast RAM, the 32-bit fast RAM and
the MapROM image. An SDRAM read takes 5 to 9 clocks without a cache and
2 to 6 with one, 2 or 3 in the common case.

Nothing on the Amiga bus is cached in the first plan: not Chip RAM (the
custom chips and the disk DMA change it behind the core's back), not the
real ROM. The ROM must not be cached: requirement W-1 (section 8.1), and
O-2 is answered with "no".

### 13.2 Instruction cache

- Direct mapped, 16 KB: 1,024 lines of 16 bytes (4 long words). Data in
  8 block RAMs, tags (valid bit and the upper address bits of the
  SDRAM address) in 1, and a second copy of the tags in 1 more
  (13.4).
- A miss reads the whole line in one burst. The long word the core
  waits for arrives first and is given to the core directly.
- Hits in one of the four most recently used lines, and in the line
  that follows the last one fetched from, are answered in 2 clocks. Any
  other hit takes 5. (`docs/ADAPTER_ARCH.md` section 5 says why.)
- The look-up of the following line takes 3 clocks from the acknowledge
  that starts it (4 until session A8), so a run of code that enters a
  new line sooner than that waits for it (3 or 4 clocks for that
  fetch instead of 2).

### 13.3 Data cache

- Direct mapped, 16 KB: 1,024 lines of 16 bytes. Data in 8 block RAMs,
  written by byte. An access inside one long word is one read. A read
  that crosses a long word boundary takes the two long words and their
  tags one clock apart in one pass (session A8): 5 clocks if both are in
  one line, 6 if they are in two, when they are in the cache. A line
  that is missing is filled, and the pass is made again. (Until A8 the
  two halves were looked up one after the other, 6 to 13 clocks.)
- A hit in a recent line takes 3 clocks, any other hit 5 (the first
  plan said 6). Since session A8 the recent lines are a table of 16, one
  for each value of the four low bits of the line's index: the line of
  that group that was last filled, or last read by an ordinary hit. A
  line in the table is always in the cache. (Until then: the four most
  recently used lines.) (One clock more than the instruction cache: the read data
  passes a register before the core. `docs/ADAPTER_ARCH.md` section 6.)
- Read miss: fills the line, as the instruction cache does.
- Write: in every case the write goes into a write buffer of 8 long
  words and is acknowledged in 2 clocks (3 over two long words). If
  the line is in the cache, the cache is updated three clocks after
  the request; a read of the same line in those clocks is held until
  the update is done (the pending-write comparator), so it never sees
  the old bytes; a read over two long words waits for every write that
  is on its way. A write miss does not load the line.
- The 68020 has no data cache. This one's contents are invisible to
  software (13.4); it is switched on and off with the instruction cache
  (13.5).
- **A read with the data cache off or frozen** (13.5, session C1): one
  long word is read from the SDRAM and given to the core; nothing is
  written into the cache's memory, its tags or its recent lines. A read
  over two long words is two such reads. No look at the tag memory comes
  first when the cache is off; when it is frozen, a read that the cache
  holds is a hit as always, and one that it does not hold (or not all
  of) is read from the SDRAM in full.

### 13.4 Coherence

- The SDRAM is written only by the core, through the adapter. So the
  data cache can never be stale: every write updates it.
- A data write also marks the matching instruction cache line invalid
  if that line is in the instruction cache. Self-modifying code and
  loaders therefore work even without the cache flushes a 68020 needs.
  This costs a second copy of the instruction tags (1 block RAM).
- A line fill waits until the write buffer is empty.
- **What a fetch sees after a write (as built in A5).** A fetch whose
  address appears on the instruction port after the clock in which the
  write was asked for gets the new contents. A fetch asked for in that
  clock or before it may get the old contents, as on a 68020 whose
  prefetch has already read the word. To keep this: while a write to
  a line is on its way through the adapter (four clocks), fetches from
  lines with the same low index bits are held; a line fill or a single
  read that a write to its line overtakes is not kept in the cache,
  and the fetch is done again.
- A change of the memory map (the fast RAM board configured or shut
  up, MapROM switched) clears the instruction cache, and no fetch in
  progress across the change is answered from the old map. The control
  board must signal the change (`map_chg`) no later than the first
  clock in which the new map decodes. As built in session A6: a write
  to a control register is applied two clocks after the data port's
  request first appears, and `map_chg` is high in exactly that clock;
  the RESET line holds `map_chg` high while it is low. A fetch whose
  address first appears in that clock or later is answered from the
  new map; an earlier one may be answered from either (its answer may
  have been decided in the last clock of the old map). The data port
  needs no such rule: it is the data port that makes the change, and
  its next access comes after the acknowledge.
- When a later stage lets another bus master write the fast RAM, its
  writes must go the same way.

### 13.5 Cache control from the core: the cache switch

Rewritten in session C1 (27 December 2026) for the owner's wish of that
day: CACR's enable bits switch the caches, so that a user or a program
can slow the machine down for software that is too fast with them, and
speed it up again. Until then enable was ignored except in strict mode.

**The core's cache port** (`docs/INTERFACE.md`): CACR's bits as levels
(`cache_en` EI, `cache_frz` FI; in the 68030 build also `cache_den` ED
and `cache_dfrz` FD), one pulse for every MOVEC that writes CACR
(`cache_wr`), the clear pulses and CAAR.

**The rule.** After power-up, after a reset from outside and after a
RESET instruction both caches are **on**, whatever CACR holds. **CACR
rules from the first MOVEC that writes it after that**, whatever value
it writes, until the next reset or RESET instruction. Nothing has to be
set in the control board first.

| While CACR rules | Instruction cache | Data cache |
|---|---|---|
| The 68020 build | on with EI, frozen with FI | **the same two bits**: on with EI, frozen with FI (the 68020 has no data cache of its own; this one is what makes data reads fast, so one switch must take both) |
| The 68030 build, as long as no write has set ED since the reset | on with EI, frozen with FI | as the 68020 build: EI and FI |
| The 68030 build, from the first write with ED set | on with EI, frozen with FI | on with ED, frozen with FD: each cache has its own bits |

**Why "from the first write".** Kickstart 1.3 does not know CACR: it
never writes it, so its caches stay on from power-up for ever, as
before this session. A program that does know CACR says so with its
first write, and from there every write is obeyed, also one that writes
zero: a cache tool started under Kickstart 1.3 switches the caches off
with its first write. (Waiting for the first write that *sets* an
enable bit would have lost exactly that case.)

**Why the 68030's data cache waits for ED.** Kickstart 3.1 and 3.2 on a
68030 set EI and never ED (measured, below): the data cache of a real
68030 is switched on later, by SetPatch. If ED ruled from the first
write, every start without SetPatch (a game's disk) would run without
the data cache, slower than before this session. So until software has
shown that it knows ED by setting it once, the 68030 build behaves as
the 68020 build: EI stands for both. From then on a write of zero to ED
switches the data cache alone. What this costs: under a system that has
never set ED, "data cache off" alone cannot be asked for (it is off
with EI, and with ED after ED was once on). Question O-401.

**What a reset does.**

| Event | CACR | The caches |
|---|---|---|
| Power-up, a new bitstream | 0 | on; contents empty |
| Reset from outside (the RESET line: keyboard, a switch) | 0 (the core is reset) | on, until the first write of CACR; contents emptied |
| The RESET instruction | unchanged (as on the chip) | **on again, until the next write of CACR**, also if CACR's enable bits are clear; the 68030's "ED was set" is forgotten too; contents kept |
| A second start with another Kickstart (MapROM, section 11) | as the reset before it left it | The program `maprom` clears CACR and runs the RESET instruction (11.2); a keyboard reset resets the core. In both cases the new Kickstart starts with both caches on, and a Kickstart 1.3 keeps them |

A write of CACR in the clocks in which the core executes the RESET
instruction cannot happen; a write after it counts.

**What each Kickstart gets** (measured on the core with the two images
the owner has supplied, `make -C tb kick`, both processors):

| Kickstart | Its writes of CACR | The caches during its start | At the end of its start |
|---|---|---|---|
| 1.3 | none (general knowledge; no image to run, O-406) | on throughout | both on |
| 3.1 (40.63), 3.2.2 (47.111) on the 68020 | 28 in the first 16 million clocks; the first after 429,452 instructions (2.2 million clocks, 26 ms); **every one with EI set**, FI clear | on throughout: no write ever clears EI | both on (EI) |
| 3.1, 3.2.2 on the 68030 | the same 28; the first also sets FD for 9 instructions (it has ED clear); **EI set in every one, ED in none** | on throughout (FD without ED means nothing here) | both on (EI stands for both); SetPatch's write of ED hands the data cache to ED |

So no Kickstart is slower than before at any point of its start, and
after it the caches are off only when a program has written CACR to say
so.

**What "off" is.** A cache that is off gives no hit and starts no fill:

- *Instruction cache off:* every fetch from the SDRAM is one long word
  read from the SDRAM. Not answered from: the cache's memory, the four
  recent lines, the line looked up ahead (no look-up ahead is started),
  and in the 68030 build the marks of those five lines.
- *Data cache off:* every read from the SDRAM is one long word read
  from the SDRAM (two for a read over two long words), 13.3. Not
  answered from: the cache's memory, the table of 16 recent lines, and
  in the 68030 build their marks.
- *Frozen:* hits as always; a miss is read from the SDRAM as with the
  cache off and replaces nothing.
- Fetches and reads from the Amiga bus were never cached and do not
  change.

**What off costs** (simulation, the six loads of `tb/adapter/speed.py`
from fast RAM; the table is `docs/CACHE_SWITCH.md` section 2): with
both caches off a program needs 2.0 to 2.5 times the clocks. In the
68030 build the data cache off alone costs 41 to 65 % more clocks, the
instruction cache off alone 31 to 91 %. With the caches on, written or
never written, the clocks are those of the design before this session
in every row.

**What stays on, and why** (question O-402 and O-403):

- **The write buffer.** A write to the SDRAM is acknowledged in 2 clocks
  as before. It is no cache: nothing is ever read from it.
- **The 68030's translation**, the last pages of `docs/MMU_SPEC.md`
  12.5.3 with it: they shorten the look-up of an address, not the
  access. With a cache off the access they let through is a full read
  from the SDRAM. (`pd_go`, the block's "this read may go on", then
  starts that SDRAM read; it never makes the data cache answer.)
- **The core's branch predictor.** It holds addresses, not instruction
  words: it only chooses which long word is fetched next, and every
  fetch it asks for is read from the SDRAM when the cache is off.

**Never old contents.** Everything that keeps the caches coherent
(13.4) runs whether a cache is on or off: a write updates the data
cache's line if the cache holds it, and marks the instruction cache's
line invalid; a change of the map and of the 68030's translation clears
what it clears. Every write to the SDRAM goes that way: the core's, a
table search's own (the used and modified bits), MapROM's load of an
image. So a cache that is switched on again holds, for every line it
still has, what the SDRAM holds. It is not emptied at the switch and
needs no clear.

**When a switch takes effect.** The levels pass one register in the
adapter. A fetch or a data read whose request first appears two clocks
after the write or later is served in the new state. An access in
progress ends as it began: a line fill that has started is completed
and kept. Words that the core fetched before the write are executed,
as on the chip (`docs/INTERFACE.md`).

**The clear bits** are obeyed always, as before: CI empties the
instruction cache, CEI the line that CAAR names. The 68030's CD and CED
do nothing (the data cache is never stale).

**CACR's read-back** is the chip's and is not touched by any of this:
the register is the core's, the adapter only reads its levels. After a
RESET instruction, and under Kickstart 1.3, CACR can therefore read "off"
while the caches are on. A tool that reads CACR first and does nothing
when the bit already has the wanted value does not switch them off
there; switching on and then off does (`docs/CACHE_SWITCH.md`).

**Strict mode** (bit 0 of `$F00A`, section 9.1) means from now on:
**CACR rules from every reset on**, without waiting for its first
write, and in the 68030 build each cache has its own bits from the
start. That is the chip: after a reset both caches are off until a
program enables them. It is for a program that measures or depends on
the chip's behaviour; nothing needs it. Until session C1 the bit made
the instruction cache alone obey EI and FI. The bit is cleared by
power-up only.

**The cache inhibit bits of the 68030's MMU** (CI in a page descriptor
and in TT0 and TT1) are still stored and reported and change nothing
(O-40 stands for them). What obeying them would cost, not built: the
bit is in the translation cache's entry already; it would have to go to
the adapter with every access of the block (one signal for each port,
registered beside the request), each of the block's four last pages
would need it (4 flip-flops), no line of a CI page may get a mark, and
the caches would treat the access as one with the cache off, for which
the path now exists. About 40 to 60 cells, no block RAM; the signal
joins the two paths that S9 and S9g had to restructure (the fetch's
acknowledge, the data port's request), so it is a timing round of its
own. Question O-405.

**How it is built.** `b64_ports.v` holds the switch: one flip-flop for
"CACR has been written", one in the 68030 build for "ED has been set",
and four that go to the caches as they are (each cache's "on" and
"frozen"), so that nothing of the rule stands in front of a hit. The
instruction cache had the path of a fetch past the cache already
(strict mode). The data cache got one: from its first state behind the
request a read goes to the SDRAM for one long word, which is
acknowledged as a line fill's first long word is. A read over two long
words takes each of the two through the register behind the cache's
memory, and from there the way of a hit; a first form with a choice of
its own in front of the aligner cost 310 cells in the 68030 build for
120 gates of logic, because the mapper answered the longer read path by
building the adapter wider (`docs/LOG.md`, 27 December 2026). As built:
84 gates, 45 lookup tables, 8 flip-flops in the adapter and 1 in the
core; the 68030 build with FPU and IDE has 23,482 cells (62 more, 806
left), the 68020 build 19,003.

Decision D-4. Tests: `tb/adapter/README.md` ("The cache switch"). The
owner's guide and the open questions (O-400 to O-409):
`docs/CACHE_SWITCH.md`.

### 13.6 The 68030 build: answers before the translation (session S9 of row A20)

Only with `CR68030`; the 68020 build's caches are, as the preprocessor gives them, unchanged. The caches' keys
stay physical. Each recent line of the data cache (16), each of the instruction cache's four recent lines and
its line looked up ahead has a **mark** and the address space it holds for. The MMU block sets a mark when it
has brought an access to the line and the access's page is mapped onto itself; `pk_clr` (the block's "the
translation has changed", or `map_chg`) clears them all. A read (`d_pk`) or a fetch (`i_pk`) that the block
shows before it has translated it is answered only from a marked line of the same space, with the timing of
13.2 and 13.3 (2 clocks for a fetch, 3 for a read inside one long word); otherwise the cache does nothing and
the block brings the access itself. An untranslated request never starts the instruction cache's state
machine, never asks a tag memory and never asks the SDRAM. The rules and their tests: `docs/MMU_SPEC.md`
12.5.2, 13.2 and 13.4.

**The data port's answers to the core (session S9b).** Only with `CR68030`: the ports keep two more registers,
`c_ack` and `c_berr`, which are the core's acknowledge and bus error of the data port. They are loaded with the
ports' own next-clock answers and three registered signals of the MMU block (`g_nak`: this acknowledge is not
the core's; `g_walk`: a bus error now is a table search's own; `g_fnx`: the block's own bus error is up in the
next clock). They equal the block's gate on `d_ack` and `d_berr` in every clock, which a check in simulation
enforces. Nothing of the 68000 bus timing is in them; `PHASE_OFS` and `DTACK_LAT` are untouched and stay the
two parameters of `b64_top.v` that both builds share. `docs/ARCH.md` section 29, `docs/MMU_SPEC.md` 12.7.

### 13.7 The 68030 build: the fetch address's compares for two registers (session T2, revision 11)

Only with `CR68030`, and only with `CR_ISIDE` not 0 (`b64_icache.v`'s parameter `SPLIT`). The fetch address at
the instruction cache is one of two registers: the core's (`i_ca`) or the MMU block's (`i_xa`), and the block
says which in each clock (`i_xs`, from the block's state register and TC's E). Until revision 10 the cache
compared the chosen address (`i_addr`). Now every compare of the address that the hit and the acknowledge are
made of (the four recent lines, the line looked up ahead, the line the state machine works on, the long word in
it, the index of a write not yet followed) is made for both registers, and `i_xs` chooses between the two
results. `i_addr` still goes to the two memories' address inputs and into the cache's own registers. The
results are the same in every clock: `i_addr` is by definition the register `i_xs` names, which a check in
simulation enforces (`$stop`).

What it gave: nothing that can be measured on the acknowledge's arrival (it is as late as before: its cone is
wide, about 230 registers, not deep; `docs/MMU_SPEC.md` 12.7 said so of this family before), and a netlist that
is about 370 lookup tables smaller at 22x. It stays for the second reason, and because the two address
registers no longer meet in front of thirty lookup tables that everything else waits for. A unit of its own for
the acknowledge (mapped two levels shorter, 930 cells more) was measured and is not in the source: the
acknowledge arrived 0.6 to 1.5 ns later in it.

## 14. Chip RAM writes

- A write to `$000000` - `$1FFFFF` that needs the Amiga bus is put in a
  queue of 8 entries (address, data, size) and acknowledged to the core
  in 2 clocks. The bus master runs the queued writes in order.
- If the queue is full the core waits for one entry.
- **Every other access to the Amiga bus waits until the queue is
  empty**: all reads, writes to the custom chips, the CIAs and anything
  else, and the interrupt acknowledge. So the order of everything the
  Amiga's hardware sees is the program's order.
- The write of a read-modify-write (TAS, CAS, CAS2) is not queued: its
  read has waited for the queue, and the pair then runs on the bus with
  the bus kept (section 5).
- Instruction fetches from the Amiga bus wait for the queue like every
  read. (So code that runs from the ROM or from Chip RAM gains little
  from the queue: each fetch waits for the writes before it. The gain
  comes with code in fast RAM, sessions A4 to A6.)
- Writes outside Chip RAM are never queued. A write to a custom chip or
  CIA register has side effects (clearing an interrupt, starting DMA)
  that the program expects to have happened when the instruction ends.
- A queued write cannot report a bus error. Nothing in the A500 gives
  one for Chip RAM.
- While the overlay is on, writes to the bottom of this range go where
  the Amiga sends them, as they would without the queue.
- A reset from outside empties the queue (a write that is on the bus at
  that moment is cut short like any cycle). The RESET instruction waits
  for it to drain first.
- As built (session A3): the queue is in `b64_ports.v`, 8 entries of 58
  bits in distributed RAM (15 cells); an entry is one access of the core
  (1 to 4 bytes at any address) and becomes 1 to 3 cycles.

- Since session R1 the queued writes follow each other on the bus without a
  pause (section 4.11): the queue's next entry is asked for while the one
  before it is in its S7.

SDRAM and cache accesses do not wait for the queue: the core can work in
fast RAM while Chip RAM writes drain. This is what "Chip RAM writes
should not hold the CPU up" means here: a burst of up to 8 long word
writes costs the core 2 clocks each instead of about 100.

## 15. LEDs, serial port, SD socket

- Green: blinks with E divided down (the adapter is alive and 7M is
  there). **In a build with `B64_IDE` it blinks four times after the
  FPGA is loaded and is dark from then on** (section 15.3; the owner,
  28 December 2026). Red: the core is halted, or the grid slipped. Blue: the core
  is out of reset.
- **In a build with `B64_IDE` red is also the disk light** (section
  15.2; the owner, 27 December 2026): it flashes while the SD card is
  used. Steady red keeps its meaning and wins over the flashes. In
  every other build red is as above and nothing has changed.
- The module's serial pins (through its USB programmer) carry the debug
  channel, section 15.1.
- The SD socket's six pins are in the constraint file and not driven in
  the first plan: command and data are inputs with a pull-up, the clock
  is low. The SD card is a later stage: since 21 December 2026 it is
  specified as an ATA disk for lide.device on a third autoconfig board,
  in `docs/IDE_SPEC.md` (row A12; this answers open point O-3). It is
  built since 21 December 2026, **only in a build with `B64_IDE`**
  (`syn/a19/build.sh`): there the socket is used in SPI mode (clock,
  command as the card's data input, D0 as its data output, D3 as its
  chip select; D1 and D2 stay inputs), and the configuration flash's
  chip select and two data pins (N8, T8, T7) are pins of the design.
  In every other build nothing of this section has changed.

### 15.1 The debug channel

Added in session A7, for finding out over the serial port where a boot
got to and what went wrong. 115,200 baud, 8 data bits, no parity, 1 stop
bit; `uart_tx` on ball B9 (pad PT38A), `uart_rx` on A9 (PT42A). Neither
pad is on the carrier's SODIMM connector in the Rev C board file, so
they cannot meet a signal of the board.

**It only watches.** Nothing in the adapter or the core depends on it:
its one output is `uart_tx`. Characters received change only the debug
channel itself. Every signal it looks at passes a register of its own
first. It is in every build unless the parameter `DEBUG` is 0.

**Lines it sends.** All numbers are hexadecimal except `t`. This section is
the description of the format; the exact text is at the end of it.

| When | Line |
|---|---|
| Once after configuration, and for `?` | A heading with the build's number and the commands |
| Every second, at both ends of every reset of the core, after a trigger, and for `s` | Two lines: `S` (state) and `C` (counts) |
| A trigger | `T reason=x t=nnnn`, then `S` and `C`, then the last 64 bus cycles, then `T end` |

The `S` line:

| Name | Meaning |
|---|---|
| `t` | seconds since configuration (decimal, 4 digits) |
| `id` | the build: `PHASE_OFS`, `DTACK_LAT`, then a digit of `IPL_SETTLE` x 4 + 2 if the SDRAM edge is rising + 1 if the build is the plain one, then the debug channel's version and the speed (version 2: 4 at 12x, 5 at 14x, 6 at 16x; version 1: 1, 2, 3; below) |
| `b` | (version 2 only) the build, two digits: the design's revision, then the processor: 0 the 68020, 1 the 68020 with the FPU, 2 the 68030 with its MMU, 3 the 68030 with MMU and FPU (below) |
| `lock`, `slip` | the grid follows 7M now; it has slipped at some time |
| `run`, `halt` | the core is out of reset; it has halted (double bus fault) |
| `rst hlt br bgk cfg` | the levels of the pins RESET, HALT, BR, BGACK, CFGIN |
| `ipl`, `own` | the interrupt level shown by the bus master; the adapter owns the bus |
| `z2=a:b:c` | fast RAM board: configured, base in MB (2 = `$200000`), size in MB offered or configured |
| `io=a:bb` | control board: configured, address bits 23 to 16 |
| `ac` | a board of the adapter's own is waiting at `$E80000` |
| `map` | 1 load + 2 active + 4 strict cache mode |
| `sd`, `late` | the SDRAM has been initialised; a refresh was once late by a whole period |
| `col` | the last word written to the background colour register (`$DFF180`): a Kickstart that stops shows its reason as a colour |
| `pra` | the last byte written to CIA-A port A (`$BFE001`): bit 0 the overlay, bit 1 the power LED |
| `pc` | the last fetch address the instruction cache took up: where the program is, to within a line or two |
| `last`, `flt` | the address of the last bus cycle; of the last one that ended with BERR |
| `vec` | the last exception vector from 2 to 23 that was read at its place in low memory (it assumes VBR = 0) |
| `tr` | the trace: `R` running, or the letter of the reason it stopped for |

The `C` line, 24-bit counts since configuration (or since `c`):

| Name | Counts |
|---|---|
| `rd wr cia iack berr cut` | bus cycles by kind: reads and writes ended by DTACK, cycles ended by VPA, interrupt acknowledges however they ended, cycles ended by BERR, cycles cut short by a reset. Each cycle is in one of them |
| `pf` | those of `rd` that were instruction fetches |
| `rst`, `ri` | resets of the core; RESET instructions |
| `qf` | times the Chip RAM write queue became full |
| `bg` | times the bus was given to another master |
| `lost` | times the grid lost its lock |
| `ref`, `sdr` | SDRAM refreshes (about 133,000 a second); SDRAM reads (line fills and single reads) |
| `aerr` | reads of vector 3, address error |
| `cfg` | changes of the boards' or MapROM's state |

**The trace** holds the last 512 cycles of the Amiga bus, and three kinds
of events between them. One line each, the oldest first:

    03F g=000 n=04 R w F800D2 4EF9 f=6 i=0 D

that is: how many entries came after it (000 is the last), idle clocks
of 7M before it (up to FFF), its length in clocks of 7M (4 is a cycle
without waits; up to FF), R or W, the strobes (`w` both, `u` UDS, `l`
LDS), the address, the 16 data lines, the function code, the interrupt
level, and how it ended: `D` DTACK, `V` VPA, `B` BERR, `X` cut by a
reset, `?` it had not ended when the trace stopped. Events: `r` the RESET
line changed (data 0001: it is low now); `c` a board or MapROM changed
(the six address digits are: board 1 configured, its base, its size,
board 2 configured, its base (two digits); data: `map` as above); `n` the trace was
stopped and runs again from here: older lines are from before it
stopped. `.` is
an entry never written.

Accesses that never reach the bus (fast RAM, MapROM's image, the
adapter's own boards) are not in the trace.

**What stops it** (the first reason counts, but `H` replaces a `B` or an
`E` whose 32 entries are not complete; it then stays stopped until
`r`, or until a reset of the core comes after the dump is out):

| Letter | Reason | Entries after it |
|---|---|---|
| `H` | the core halted | 0 |
| `B` | a cycle ended with BERR | 32 |
| `E` | vector 2 or 3 was read (bus error, address error) | 32 |
| `S` | a cycle has been waiting for an answer for about 0.8 s (it is put into the trace as `?`) | 0 |
| `G` | the bus has been with another master for about 0.8 s | 0 |
| `W` | no cycle for about 0.8 s for any other reason | 0 |
| `C` | command `d` or `D` | 0 |

`E` cannot tell an exception from a program that reads those two
addresses, and `W` can be a program in fast RAM with interrupts off: a
stopped trace is a hint, not an error of the machine.

**Commands**, one character each, no Enter needed: `s` the two status
lines now; `d` stop the trace and send the last 64 entries; `D` the
same with all 512 (about 2 seconds); `r` let the trace run again; `c`
set the counts to zero; `?` the heading. Anything else is ignored.

**The exact format, versions 1 and 2.** Version 2 (since the timing round of 20 December 2026) is version 1 with one
item more, `b=hh`, behind `id=hhhh` in the `S` line and in the heading; nothing else differs. Written down so that a program can read
it. `h` stands for one hexadecimal digit (`0` - `9`, `A` - `F`), `d` for a
decimal one. Every line ends with CR LF. Items are separated by one space,
always present, always in this order, always of this width. Each block
below is one line, broken here only for the page.

    S t=dddd id=hhhh [b=hh] lock=h slip=h run=h halt=h rst=h hlt=h br=h bgk=h
      cfg=h ipl=h own=h z2=h:h:h io=h:hh ac=h map=h sd=h late=h col=hhhh
      pra=hh pc=hhhhhhhh last=hhhhhh flt=hhhhhh vec=hh tr=c

    C rd=hhhhhh wr=hhhhhh cia=hhhhhh iack=hhhhhh berr=hhhhhh cut=hhhhhh
      pf=hhhhhh rst=hhhhhh ri=hhhhhh qf=hhhhhh bg=hhhhhh lost=hhhhhh
      ref=hhhhhh sdr=hhhhhh aerr=hhhhhh cfg=hhhhhh

    T reason=c t=dddd
    hhh g=hhh n=hh c c hhhhhh hhhh f=h i=h c
    T end

- `tr` is `R` or a reason letter of the table above.
- A trace line's three letters are, in order: the direction (`R`, `W`, or
  `-` for an event), the strobes (`w`, `u`, `l`, or `-` for an event), and
  the last one, which says what the entry is: `D V B X ?` for a bus cycle
  and how it ended, `r c n` for an event, `.` for an entry never written
  (everything else in that line means nothing). A line is 40 characters.
- A dump is `T reason=`, an `S` line, a `C` line, 64 trace lines (512 after
  `D`), `T end`.
- The heading is an empty line and then
  `cr68020 adapter id=hhhh  commands: ` with the list of commands
  (version 2: `cr68020 adapter id=hhhh b=hh  commands: `).
- `[b=hh]` is there in version 2 and not in version 1 (the brackets are not printed).
- A reader must ignore lines it does not know, and broken ones: the first
  line after a file is loaded or the port is opened can be a fragment.

**The version number** is the last digit of `id`, and so is in every `S`
line and in the heading: `id=33C1` is version 1. Since session A9 it says the
speed too: 1, 2 and 3 are version 1 of the lines at 12x, 14x and 16x (a reader
needs that for every number counted in system clocks); the default 14x build is
`id=83E2`. `REF_STEP` (3.1) has no digit of its own, `PHASE_OFS` tells it. **Version 2**
of the lines has 4, 5 and 6 at 12x, 14x and 16x: the default builds are `id=13C4` (12x; `id=33C4` until 26 December 2026, the pair that must not go to a board, 4.4) and `id=83E5`.
The first three digits mean what they meant. The bitstreams built before 20 December 2026 (the
files of A7's steps 1 to 3 and of step 4, `a10_1_*`) print version 1 and are read by version 1's
tables, as before. The version after 2 takes 7 to 9. A `C` or trace line has no
number of its own; it belongs to the last `S` line or heading before it. In
a dump the `S` line comes before the trace. **Rule:** any change of these
lines (an item added, removed, renamed, moved, or with another width or
meaning; a new letter) raises the number by one, in `b64_top.v` where `ID`
is put together, and this section then describes both versions. A
bitstream with another number must not be read by these tables.

**The test speeds (session F1, a build with `B64_FAST`).** The last digit of `id` is 6, 7 and 8 at 16x, 20x and
22x, and 9, A and B at the same speeds when the SDRAM's read data is taken a clock later (`SD_RD_EDGE` 2, 12.5).
The first digit is `PHASE_OFS` and the second `DTACK_LAT`, as before; the third is `E` with the rising read edge
and `C` otherwise. The files for the board are `id=34E6` (16x), `id=55E7` (20x) and `id=56E8` (22x); with the late
read they are `34C9`, `55CA` and `56CB`. The lines are those of version 2: a reader uses the last digit only for
the speed, and so for every number that is counted in system clocks. `syn/fast/idcheck.py` proves, from the
synthesis log, that a file's name, its settings and these digits agree.

**The item `b` (version 2).** `id` says how a build is set; `b` says which design it is, so that two
bitstreams with the same settings can be told apart on the serial line.

| Digit | Meaning |
|---|---|
| first | the design's revision, `DBG_REV` in `b64_top.v`. It is raised by hand, there and in the list below, each time bitstreams of changed RTL are built for the board |
| second | options of the build: 1 if the core has the FPU (`CR68020_FPU`); 2 if the processor is the 68030 with its MMU (`CR68030`; since 26 December 2026). So 0 and 1 are the 68020 without and with the FPU, 2 and 3 the 68030 without and with it; 4 and 8 are free. No file handed over before 26 December 2026 is a 68030, so every `b` seen so far has 0 or 1 here |

| Revision | The design |
|---|---|
| (no `b`, version 1) | everything up to step 4's files: `a7_*` (from commit 2247d61) and `a10_1_*` (from 1d7cdaa). Those two sets cannot be told apart by what they print; the file's name must be noted |
| 1 | the timing round of 20 December 2026 (`a16_*`): `b=10` without the FPU, `b=11` with it |
| 2 | the IDE board, 21 December 2026 (`a19_*`, a build with `B64_IDE`): `b=20` without the FPU, `b=21` with it. The builds without `B64_IDE` are unchanged and stay revision 1. These files were replaced the same day by revision 3 and were not handed over |
| 3 | the IDE board with one change in `b64_sdspi.v`: a card is given 1.5 s for its start-up, not 1 s (the SD specification asks for more than a second; `docs/IDE_SPEC.md` section 7), 21 December 2026 (`a19_*`): `b=30` without the FPU, `b=31` with it |
| 4 | the IDE board reads the card's status after every write (command 13) and reports a write that the card says failed as a failed write (`b64_sdspi.v`, `b64_ide.v`; the owner's answer to O-79; `docs/IDE_SPEC.md` sections 4 and 7), 21 December 2026 (`a19_*`): `b=40` without the FPU, `b=41` with it |
| 5 | the IDE board takes the data port's inputs through registers: one clock more for every access to the board, nothing else changed (`b64_ide.v`; the owner's answer to O-100; `docs/IDE_SPEC.md` section 2), 22 December 2026: `b=50` without the FPU, `b=51` with it. Placed and measured; **no file of this revision has been handed over** (the tester's files are revision 4) |
| 6 | the IDE board shows its ROM at every address from RESET until the first write to a register (`b64_ide.v`; `docs/IDE_SPEC.md` section 2, revision 6), 26 December 2026: `b=60` and `b=61` for the 68020 without and with the FPU, `b=62` and `b=63` for the 68030. The files `carol68k_*` of the folder `carol68k_1` are revision 5 (`b=53`, `b=51`): with them the disk does not start by itself |
| 7 (the 12x files of session D1) | the IDE board holds a one-step read of its status register while the disk is busy, at most 1,023 clocks (12 microseconds), so that the driver's polling covers a block and it does not sleep once a block (`b64_ide.v`; `docs/IDE_SPEC.md` section 2, revision 7), 27 December 2026: `b=70` and `b=71` for the 68020 without and with the FPU, `b=72` and `b=73` for the 68030. Nothing else of the board's answers changed |
| 7 (the files of session F1: 16x, 20x, 22x) | the test speeds of 27 December 2026 (session F1; a build with `B64_FAST` and `MUL` above 14: 16x, 20x, 22x): the SDRAM's waits and pins of section 12.5, the clock of 3.2, the card's and the flash's clocks at half the rate. `b=73` for the 68030 with the FPU, `b=71` for the 68020 with it. Without the held read of the status and without the cache switch. **The number 7 was given twice**, by two sessions that ran side by side: a file that says `b=73` or `b=71` is told apart by its speed (`id=`: `13C4` is 12x and has the held read; `34E6`, `55E7` and `56E8` are 16x, 20x and 22x and do not have it) |
| 8 | the one design with everything (session B1, 28 December 2026), at every speed: the held read of the status register of the first revision 7, held for the same time at every speed (12.02 microseconds at most: 1,023 clocks at 12x, 1,364 at 16x, 1,705 at 20x, 1,876 at 22x; `b64_ide.v`'s `HOLD`); the disk light (15.2); the cache switch (13.5; `docs/CACHE_SWITCH.md`); and, in a build with `B64_FAST`, the test speeds of the second revision 7. `b=80` and `b=81` for the 68020 without and with the FPU, `b=82` and `b=83` for the 68030, at 12x, 16x, 20x and 22x alike; the speed is in `id=` |
| 9 | the disk's second form (session D2, 28 December 2026): the card's clock doubled where a search on the card finds a sampling point, check sums on every command and block, the fall-back, two buffers as a ring (`docs/IDE_SPEC.md` sections 6 and 7); the item `ab` is replaced by `sp`, and `sdc`'s lower five bits show the sampling point when there is a card; the green light of 15.3. `b=90` and `b=91` for the 68020 without and with the FPU, `b=92` and `b=93` for the 68030 |

**The `S` line of revision 2** (a build with `B64_IDE`; the text table is `fw/dbgtext_ide.hex`, made by
`fw/dbgtext.py ide`) has four more items at its end. Everything before them is as in revision 1.

| Name | Meaning |
|---|---|
| `ide=f:bb` | `f`, one digit: 8 the ROM was found in the configuration flash and is in the SDRAM, 4 board 3 is configured, 2 an SD card was found, 1 the card's start-up is still running. `bb`: the board's address bits 23 to 16. A healthy board with a card, configured: `ide=E:EA` |
| `cmd` | the last command byte written to the disk |
| `sdc` | two digits. Bit 7: a read from the card has failed at some time; bit 6: a write; bit 5: a wait for the card has run out. Bits 4 to 0: the state in which the card's start-up stopped (`b64_sdspi.v`'s state numbers: 02 no answer to CMD0, 03 or 04 CMD8, 05 or 06 the card never became ready, 07 to 09 CMD58 or CMD16, 0A to 0F the size), 00 if it did not stop **Since revision 9**, when a card was found, these five bits are the fast clock's sampling point (`docs/IDE_SPEC.md` section 7; 00: the fast clock is not used) |
| `ab` | until revision 8: how many commands the disk has refused (ABRT), one digit, stays at F |
| `sp` | since revision 9, in `ab`'s place, one digit: 8 the fast clock is in use, 4 the card has switched to high speed, 2 a transfer went wrong at the fast clock and the board has fallen back to the slow one for good, 1 the card checks check sums. A healthy card at the fast clock: `sp=9` or `sp=D`; `sp=1` or `sp=5`: the slow clock only (no row of right points was found); a digit with 2 in it (`sp=3`, `sp=7`): the fall-back was taken |

The bench of the build with the board checks `b=2x` and these items at the end of every run.

The bench checks `id` and `b` of every run's status line, and four runs that must fail show that it objects to
version 1's number, to the other build's `b` and to the other processor's `b`.

### 15.2 The disk light (only in a build with `B64_IDE`)

Added in session L1 (28 December 2026), after the owner's words of 27
December 2026: "I dont have any SD indicator lights, could those be
added somehow?" and "I just need activity lights, not read and write
separately, so just a harddisk light is good enough". The module has one
three-colour LED and no other light, so the disk light shares the red
one. Green and blue are not touched.

**What counts as activity.** The disk (`b64_ide.v`) is asking the card's
side (`b64_sdspi.v`) for something: a sector to be read, a sector to be
written, or a stream to be closed (the request line between the two,
`sd_req`, a register). Reads and writes are not told apart. These are
*not* activity, and give no light:

- the driver reading the status register or any other register of the
  task file, however often (nothing goes to the card for that);
- IDENTIFY DEVICE and the other commands the board answers by itself
  (IDE_SPEC section 4), a verify among them;
- the card's start-up after the FPGA is loaded, with its repeats, and
  whatever the start-up does with an empty socket;
- the ROM's copy from the configuration flash, and reads of the ROM.

**What is seen.** Time is cut into frames by bit 19 of the divider that
blinks the green LED (so no new divider): a frame is 2^20 periods of
7M, 147.8 ms on a PAL machine, 6.8 frames in a second. The light is on
for exactly the first half of a frame (73.9 ms) if there was activity
in the frame before, and dark otherwise. So:

| Case | Red |
|---|---|
| Nothing happens | dark |
| One access, however short (one sector is about 0.2 ms) | one flash of 73.9 ms, which begins 0 to 147.8 ms after the access (two flashes if the access lies across the start of a frame) |
| A long transfer | 73.9 ms on, 73.9 ms dark, again and again: 6.8 flashes in a second. It is never on for longer than 73.9 ms at a time |
| The core has halted, or the grid slipped | steady, with or without activity: the fault wins, and the flashes cannot be seen in it |
| After the FPGA is loaded | dark until the first activity. The card's start-up shows nothing |
| No card, or a card the start-up gave up | dark for ever: the disk never asks such a card for anything |
| The Amiga's RESET | changes nothing in the light. A sector that was on its way is finished and its stream is closed (IDE_SPEC section 3), which is activity like any other and may give one last flash. A flash that has begun is finished |

The frame's bit is the parameter `LED_BIT` of `b64_top` (19). The
simulation's builds set 9, so that a run sees thousands of frames.

The same in exact terms, which is what the tests check (`tb/led`), with
H = 2^19 counts of the divider:

1. While the core is halted or the grid has slipped, red is on in every
   clock.
2. Otherwise a time in which red is on lasts exactly H counts, and
   never more.
3. A flash begins only if there was activity in the 2 H counts before
   it.
4. After every clock with activity red is on at some clock that lies H
   to 2 H counts after it.

**What it is made of.** Three flip-flops and their logic in a module of
its own, `b64_led`, at the end of `rtl/adapter/b64_top.v` (no new file,
so no list of files changes). It only listens: its inputs are the
divider's bit, the request line and the two fault signals, all of them
registers' outputs, and its one output is the LED's pin. Nothing in the
core, the caches, the bus or the card's side reads anything of it.

**What it costs** (28 December 2026, `carol68k_030_fpu_rise`: the 68030
with its MMU, the FPU and the IDE board). The light is 3 flip-flops and
2 lookup tables; the red LED's own lookup table gets two more inputs.
The whole design came out 252 cells larger all the same (23,420 before,
23,672 after, of 24,288), and none of that is the light's: the core's
and the FPU's netlists are the same cell for cell, and the adapter's
part, which the mapper handles as one piece, was mapped differently.
The mapper does that for any small change: the design before the light
with one unrelated flip-flop added (the blue LED behind a register)
came out at 24,035 cells, the light written into `b64_top` without a
module of its own at 23,791, the light with the request line behind one
more register at 23,885; a changed name or operand order changes
nothing. Four placements, seeds 1 to 4: 10.60, 10.65, 10.70 and
10.78 ns of 11.75; the slowest path is the MMU's and the instruction
cache's as before, and no path of the light is among the reported ones.

**When the divider stands.** The divider counts 7M's periods once the
grid is locked. If 7M stops, the green LED stands still and the disk
light's frame with it: red then stays as it was. A grid that had been
locked and lost 7M reports a slip, which is steady red anyway.

### 15.3 The green light (only in a build with `B64_IDE`)

Added in session D2 (28 December 2026). The owner's decision, passed on
by the coordinator that day: green blinks for a few seconds after
power-on and then stays off; blue stays "the core runs", red stays the
disk light and the fault light. Two things were left to the session and
are decided here:

- **How long: four flashes, 4.73 s.** Green shows bit 22 of the divider
  that counts 7M's periods, as it always did (a period of 2^23 counts,
  1.18 s on a PAL machine: 0.59 s dark, 0.59 s lit), for the divider's
  first four periods. After the fourth flash it is dark in every clock.
  Four periods are the whole number nearest the "about five seconds"
  that was suggested, and need a counter of three bits.
- **The Amiga's RESET does not begin it again.** Only loading the FPGA
  does (power-on, or a new bitstream): the module has no reset input.
  A machine that is reset by its keyboard therefore shows no green.

What it still says: the four flashes come only if 7M is there and the
grid has locked, because the divider counts 7M. **No green at all after
power-on means no 7M** (as a green that stood still did before); a
module outside an Amiga stays dark. If 7M stops during the flashes the
light stays as it is, and goes on when 7M does.

In exact terms, which is what the tests check (`tb/led`, and the
adapter's bench in every clock of every run of a build with the board):
with T the number of counts the divider has made, green is lit exactly
while bit 22 of T is set and T is below 4 x 2^23.

`b64_green`, at the end of `rtl/adapter/b64_top.v`: 4 flip-flops and
about 6 lookup tables; nothing reads it but the pin. The bit is the
parameter `GRN_BIT` (22); the simulation's builds set 12. Every build
without `B64_IDE` is the same text after the preprocessor, and its green
blinks without end as before (question O-491 of the log).

## 16. Decisions

| # | Point | Decision | Why |
|---|---|---|---|
| D-1 | Clocking | One clock, 85.13 MHz from the board's multiplier; the 7M grid by counting; no PLL. (A build above 12x has one PLL on a reference made by the 12x grid: 3.1) | Simple timing analysis; the multiplier already gives a locked clock |
| D-2 | Who splits misaligned and wide accesses | The adapter (the bus master for the Amiga bus, the data cache for the SDRAM) | The core's interface says so |
| D-3 | Addresses outside the 24-bit space and the 16 MB at `$08000000` | No cycle; reads give zero; no bus error | The socket has no A24 to A31. A bus error would crash programs that probe; aliasing into the 24-bit space would be worse |
| D-4 | Cache policy | Caches cover the SDRAM only (for the ROM this is also requirement W-1, section 8.1), are always coherent, and on after every reset and RESET instruction; CACR is obeyed for clearing always, and for enable and freeze from its first write on (session C1; in strict mode from the reset on). The 68020's one enable bit switches both caches | Section 13.5 |
| D-5 | Reset vectors with MapROM active | The first two long word reads after reset come from the image | The overlay at address 0 shows the real ROM |
| D-6 | The `$E00000` image | Space reserved; not built in the first plan | The four Kickstarts named fit in 512 KB |
| D-7 | TAS and CAS on the Amiga bus | Two ordinary cycles | The Amiga does not support the indivisible cycle |
| D-8 | BERR with HALT (retry) | Treated as a bus error | Nothing in an A500 uses it |
| D-9 | Interrupt acknowledge | A real cycle on the Amiga bus | Vectored devices on the expansion connector need it; the requirement names it |
| D-10 | Which writes are queued | Chip RAM only (`$000000` - `$1FFFFF`) | Registers have side effects; the trapdoor RAM range is shared with register mirrors |
| D-11 | Control board registers | Laid out as the reference gateware's, plus a mode register | The owner's existing utilities |
| D-14 | Boot vector of board 2 | `$2000`, with the 2 KB ROM repeated through the board | Found by both readings of the vector (byte offset, word offset); the value the reference board uses on hardware |
| D-15 | When a control register write takes effect | Two clocks after the request, before the acknowledge; fetches already asked for may come from either map | Section 11; the instruction cache's rule (13.4) is kept without stopping the instruction port |
| D-16 | Debug channel (section 15.1) | Always in the bitstream, sees only registers, drives only the serial pin; no pin of the Amiga side can be changed from the computer | A diagnosis tool that can alter the machine would make its own results doubtful |
| D-17 | The "plain" build (parameter `PLAIN`) | No board in the autoconfig chain, nothing at `$08000000`, `cfgout_n` stays high | It separates faults of the bus from faults of the memory side |
| D-12 | Reused code | None from the reference gateware as source text; its pin constraints, measured parameters, numbers and register layout are used as facts | Section 17 |
| D-13 | The reference's automatic second reset at power-up | Not taken over; tested for in A7 | The cause should be known first |

## 17. What is reused from jbilander's design, and what is new

| Part of the adapter | Reused from the reference gateware | New |
|---|---|---|
| Pin constraints | The balls of `fpga/base64_icesugarpro.lpf`, checked against the KiCad board file, one corrected | Port names, grouping, I/O attributes reviewed |
| Top level, clocks | The idea of one 12x clock with a counted 7M grid sampled on the falling edge; the phase constant as a starting value (`rtl/base64_fx68k/base64_top.sv`) | All RTL |
| Amiga bus master | Measured parameters: where DTACK is looked at, VMA held past E's fall, the 132-clock RESET, the 394 ms power-up hold, the two-sample IPL filter (same file) | All RTL: the state machine, the splitting of the core's accesses, interrupt acknowledge, arbitration. The reference's bus logic is glue for its own CPU and is not followed |
| SDRAM controller | The address arrangement (row, bank, column), the inverted clock, CAS latency 2 as known to work on this board (`rtl/base64_fx68k/sdram_ctrl.v`) | All RTL: bursts, write buffer, refresh scheme |
| Autoconfig | Manufacturer and product numbers, type bytes, the smaller-size fallback (`fastmem_zii.v`, `turbomem_zii.v`) | All RTL, from the Hardware Reference Manual's register description |
| Fast RAM and MapROM | The SDRAM layout, the control register's place and key (`fastmem_zii.v`, `turbomem_zii.v`) | All RTL; the reset vector rule; the mode register |
| Boot ROM | Nothing (`turbomem.mem` has no source) | Own program |
| Caches, Chip RAM queue | Nothing | All |
| Test bench | The Amiga model's two timing numbers (`sim/tb_base64.sv`). The bench itself needs the reference's CPU and is not used | Own model (`docs/ADAPTER_ARCH.md` section 8) |
| SD card (later) | To be decided: the reference's SD subsystem is other people's GPL code and a driver ROM without a licence (open point O-3) | |

Why no source text is reused, although the owner allows it: the
reference's modules for this board are either glue around its own CPU,
or carry other projects' lineage (its autoconfig and SD parts are
adapted from another accelerator's gateware, its fast RAM module credits
a third project, one SDRAM file and the SD files are GPL), or have no
licence statement at all. Writing these parts new, from the manuals and
from the facts above, keeps this repository's licence in its owner's
hands. The cost is small: the reused facts are where the hardware
experience is.

## 18. Open points for the owner

| # | Question |
|---|---|
| O-1 | **Answered (owner, 27 December 2026: "run the cache on/off"): CACR's enable bits switch the caches, by default, and Kickstart 1.3 keeps its caches. Built in session C1 as section 13.5: CACR rules from its first write.** *(15 December 2026: the planned default stays for now; the owner can change it.)* Cache policy: is "on by default, strict mode by a control bit" what is wanted, or should CACR rule from the start (then Kickstart 1.3 runs uncached until a utility sets CACR)? |
| O-2 | **Answered (owner, 16 December 2026): no.** The real ROM is not cached: a ROM emulator in the socket counts the reads (section 8.1, W-1). If it is ever looked at again, it must be possible to switch it off, and off must be the state after power-up. Caching fetches from Chip RAM was not decided by this answer; it is not planned. The question was: should instruction fetches from the real ROM (and perhaps Chip RAM) be cached later? |
| O-3 | *(Waits for the owner until session A12.)* SD card stage: the reference's SD files (`sdcard.v`, `fifo.v`, `shifter.v`, `rx_cpu_buf.v`, `tx_cpu_buf.v`) are GPL-2.0-only and its driver ROM `sfsd.mem` has no licence. Reuse them (the bitstream is then GPL), or write the SD interface and driver new? None is needed before that stage |
| O-4 | **Answered: P12.** The A8 to A17 switch enable: ball P12 by the Rev C board file, M11 in the reference constraints. Which does the real board use? |
| O-5 | **Answered: IS42S16160J-6.** The SDRAM's marking on the module (IS42S16160J or B, and the speed grade) |
| O-6 | **Answered (session A7, from the Rev C board file): it is not tied low; 10 k to the supply (R5) and header J2. The owner fits a jumper on J2 pins 2 and 3** (section 9). Is `cfgin_n` tied low on the board, or does something drive it? |
| O-7 | 7 MB of the SDRAM are unused. Offer them (for example the 32-bit region as 23 MB)? |
| O-8 | *(15 December 2026: the planned default, the same registers, stays for now; the owner can change it.)* How compatible must the control board be with the existing `maprom` and `speed` utilities: same registers (planned), or are new utilities acceptable? |
| O-9 | A bus time-out that ends a dead cycle with a bus error: wanted? |
| O-10 | **Answered** with the owner's statement, recorded in `docs/THIRD_PARTY.md`: "it's his design this will run on in the end, and he opened it for all". The GPL files keep their own terms. The reference copy has no licence file. The owner's note says its author opened it for all; a line saying under which terms would complete `docs/THIRD_PARTY.md` |
| O-11 | **Done (15 December 2026):** the files were removed from the copy and its `SOURCE.txt` lists them. `~/Devel/m68k-ref/base64_gateware-adapter/sim/` still holds two files of a 68k core (`TG68KdotC_Kernel.v`, `tg68.v`) and `rtl/` three CPU glue files. They were not opened. They should be removed from the copy |
| O-12 | (Session A2.) The timing margin: the full top level sits at the 11.75 ns limit and the paths that decide it are inside the core (`docs/ADAPTER_ARCH.md` 9.3). A core timing session before the caches are built (recommended), a placement constraint for the core, or accept the limit and report each session's worst seed? **Answered (15 December 2026): a core timing session, done as A2b.** All of 16 seeds meet 11.75 ns in the full top level and the worst leaves 0.86 ns; bench c costs 0.144 clocks per instruction more (`docs/ADAPTER_ARCH.md` 9.4, `docs/ARCH.md` section 18) |
| O-13 | (Session A3.) Interrupt settling (section 6): every write to INTENA or INTREQ and every CIA access is held 3 clocks of 7M (0.42 microseconds) longer, so that the core cannot take an interrupt again whose request it has just cleared. Is that cost acceptable as the default? The real delay from those writes to the IPL lines is not documented; A7 can measure it on the board (the parameter `IPL_SETTLE` goes down to 0), and if 1 or 2 clocks prove enough the default can drop. The alternative, no settling, risks a second, spurious pass through an interrupt handler on real hardware. **Answered (coordinator, session A4): keep 3 clocks of 7M as the default, as the parameter `IPL_SETTLE`; the owner's hardware test in A7 decides** |
| O-14 | (Session A4.) SDRAM capture edge: make the rising edge the default on the strength of the calculation (12.4), or wait for the board? **Answered (coordinator, session A5): keep the parameter and the current default (falling edge); the memory-test bitstream of A7 must try both edges on the board, and the owner's result decides** |
| O-15 | (Session A4.) A second core timing round (plan row A4b) before the caches? **Answered (coordinator, session A5): not then; the caches first, the timing round afterwards in the real context.** Session A5 measured the real context (`docs/ADAPTER_ARCH.md` 9.7): 15 of 16 seeds have 0.94 ns of margin or more, one has 0.21; the round is plan row A5b. **Done in session A5b:** 16 seeds of the complete design with 1.01 ns of margin or more, no clock spent (`docs/ADAPTER_ARCH.md` 9.9) |
| O-16 | (Session A5.) Speed against logic in the caches: bench c runs at 4.954 clocks per instruction from fast RAM. Two known steps would bring it to about 4.8: eight recent-line registers in the data cache (measured: 4.919) and a faster path for data reads over two long words. Each adds compare logic to the data port's request clock. Wanted now, after the first hardware results (A8), or not? Answered (coordinator, session A6): not now; it is noted for A8's tuning. **Done in simulation (session A8, 16 December 2026, branch `a8-sim`, since merged into `main`): 4.737** (4.869 with empty caches), with 0.96 ns of margin on the worst of 16 seeds. The eight registers became a table of 16 lines (13.3). Not on hardware: the owner's A7 steps come first (`docs/ADAPTER_ARCH.md` 9.12) |
| O-17 | **Answered (owner, 15 December 2026): fine as they are.** (Session A6.) The boot ROM's choices, for the owner to confirm or change before A7's third bitstream: priority 10 for the 16 MB (above Zorro II fast RAM at 0); the memory's name `base64 fast memory`; the version word `$0100` at `$F002`; zeros at `$F004` and `$F006` where the reference gateware has counters (does an existing utility read them?) |
| O-18 | (Session A6.) The control board answers only keyed **word** writes. Do the owner's `maprom` and `speed` utilities write the registers as words with `$5A` in the upper byte, and nothing else? (That is what the reference gateware's own comment shows.) |
| O-19 | **Answered (owner, 16 December 2026): "for now, switch it while running later".** The speed stays chosen at build time for now; a switch at run time is wanted later (backlog row B-3 in `docs/PLAN.md`), and the design should not rule it out. (Session A9.) The question was: **Speed chosen when the bitstream is built, or at run time?** Recommended: at build time, one bitstream per speed, until a fixed 14x build has run on the board; then, if a `speed` utility is wanted, a switch that takes effect with a reset of the Amiga (section 3.1 says what it needs). |
| O-20 | **Answered (owner, 16 December 2026): "yes its fine".** CAS latency 3 at 14x. (Session A9.) The question was: **SDRAM CAS latency at 14x.** 2 has 0.07 ns to spare on paper and none with the PLL's jitter; 3 is inside the datasheet and costs nothing on bench c with warm caches. Recommended: 3, and not to test 2 as anything but a curiosity. |
| O-21 | (Session A9, needs the board.) **`REF_STEP` and `PHASE_OFS` at 14x.** Simulation shows which pairs belong together, not which one suits the board. Order: A7 step 3 first (it settles `PHASE_OFS` at 12x, which is `OFS12` here), then the 14x build with the default pair, then its neighbours (3/7 and 5/9) if the bus test or Kickstart shows errors. The pair in the middle of the working ones is the one to keep. |
| O-22 | (Session A9, needs the module only.) **SDRAM at the higher clock, before any 14x build goes into the Amiga:** the memory test of A7 step 0 at 100.00 MHz (the module's own 25 MHz, times 4), with latency 3 and both capture edges. 100.00 MHz is a little harder than 99.31, so a pass counts. Recommended as the first hardware step of A9, part 2. Its bitstream is not built yet. |
| O-23 | **Answered (owner, 16 December 2026): "no, wait atleast for the fpu".** No pipeline work for 16x before row A10 (the FPU); it is looked at again after it. (Session A9; given a number when it was answered.) The question was: is 16x worth a reorganised pipeline? Stages added one by one cost about what the clock gains (`docs/ADAPTER_ARCH.md` 9.14) |
