# The build for the SoftIce module

Session SI1, row A31 of `docs/PLAN.md`, 31 December 2026.

**No SoftIce board exists.** The board is designed and routed; none has been built or ordered. Everything in
this document is simulation, synthesis and placement. Nothing here has run on hardware, no delay of the board
has been measured, and no file was loaded into anything. Every number that depends on the board is an estimate
and is marked as one.

The build for the present module (the iCESugar-Pro on the Base64) stays the default and is not changed by
anything here: section 6.4 says how that was checked.

## 1. What this is

The SoftIce module is the project's own FPGA module for the same SO-DIMM socket. What differs for the design:

| | Present module | SoftIce module |
|---|---|---|
| FPGA | LFE5U-25F-6BG256C: 24,288 cells, 56 block RAMs, 28 multipliers | LFE5UM-45F-8BG381C: 43,848 cells, 108 block RAMs, 72 multipliers, speed grade 8 |
| Memory | one 16-bit SDRAM, 32 MB | one 32-bit SDRAM IS42S32160F-6BLI, 64 MB |
| Lights | lit by a high pin | lit by a LOW pin |
| Serial port for the debug channel | the module's own | none: `exp[0]` (out) and `exp[1]` (in) of the expansion header, 3.3 V, for now |
| Flash | 4 MB, the disk's ROM at `$100000` | 32 MB GD25Q256E; the configuration is longer, the ROM is at `$180000` (section 4) |
| How a file gets in | copied to a USB drive | the board's microcontroller writes a copied file to the flash from address 0, or loads it into the FPGA only |
| Other parts | | a display transmitter, a radio, an auxiliary channel, a microcontroller link: not used, kept at rest |

The design is the same one: `rtl/adapter/b64_top.v` with the 68030, its MMU, the FPU and the disk on the SD
card. `rtl/softice/si_top.v` is a wrapper for the pins, and `rtl/softice/b64_sdram32.v` is a memory controller
for 32 data lines. Three defines choose what differs inside shared files, and none of them is set in any
build for the present module:

- `B64_SOFTICE`: the ROM's place in the flash, its check, and the flash's read command (`b64_flash.v`,
  `b64_top.v`);
- `B64_SD32`: the 32-bit controller in place of the 16-bit one (`b64_top.v`, `b64_ports.v`);
- no define: the wrapper alone, with the present 16-bit controller on the lower 16 data lines. This was the
  first form of the session (names ending in `_m16`), kept for its figures.

Sources for the board (allowed by the coordinator for this session, added to `CLAUDE.md`): the module's pin
file `~/Devel/clara-module/gateware/softice.lpf`, its `docs/SPEC.md`, and the memory's data sheet
`datasheets/issi_32160f.pdf`. Nothing else of that directory was used and nothing there was changed. The pin
file is taken by path at build time and is not copied into this repository.

## 2. The pins

`si_top.v` has the port names of the pin file. `syn/softice/pins.py` writes the build's copy of the pin file
and prints what it changed (one thing, section 2.3). `syn/softice/pincheck.py` checks the result twice, in the
router's own output and in the bitstream unpacked again (section 6.3).

### 2.1 Signals the design uses

| Signals | What the wrapper does |
|---|---|
| The 68000 socket (`cpu_*`, `cfgin_n`, `cfgout_n`, `cbt_oe_*`), `clk_7m`, `clk_12x` | as `b64_top.v` has them; both clocks are on clock inputs of the FPGA |
| `sdram_*` | 13 address lines, 2 bank lines, 32 data lines, 4 byte masks, RAS, CAS, WE, clock; CKE high, CS low |
| `led_r`, `led_g`, `led_b` | the design's three lights, inverted: a light is lit by a low pin |
| `exp[0]` | the debug channel's serial output |
| `exp[1]` | the debug channel's serial input |
| `fl_cs_n`, `fl_d[0]`, `fl_d[1]`, the flash's clock through `USRMCLK` | `fl_d[0]` is data to the flash, `fl_d[1]` data from it |
| `sd_*` | the microSD card: clock, command, four data lines (the design uses them as the present one does); no card detect |

### 2.2 Signals the design does not use

| Signals | Level | Why |
|---|---|---|
| `mcu_miso` | driven HIGH | a low level while `mcu_cs_n` is high calls the microcontroller, and the pin file pulls the line down |
| `mcu_cs_n`, `mcu_mosi`, `mcu_sck` | inputs | the link is not used |
| `hd_*` (display transmitter) | outputs, driven low | at rest (question O-521) |
| `wl_clk` | driven low | the radio's clock at rest |
| `wl_cmd`, `wl_d[*]` | inputs | |
| `aux_tx_p` | driven low | at rest (question O-521) |
| `aux_rx_p`, `exp[2]`, `exp[3]`, `clk_25m` | inputs | |

An input that nothing reads has a buffer of its own with a `keep`, so that the pin gets the pin file's settings
and is not left to the tools' defaults. No port is written as an inout that is only ever high-impedance: the
synthesis would make a constant low driver of it.

### 2.3 The one change to the pin file's settings

`exp[1]`, the debug channel's input, has a pull-down in the pin file. A serial line rests high, so with nothing
connected the design would see a break without end. The build's copy gives it a pull-up. The module's own pin
file is not changed (question O-520).

`MASTER_SPI_PORT=ENABLE` is not in the build's settings, and `pincheck.py` refuses a pin file that has it.

### 2.4 Clocks and the PLL

`b64_clk.v` is used as it is. Its settings are valid in the new FPGA: the oscillator runs between 567 and
681 MHz at the four speeds (the family allows 400 to 800 MHz), and its phase detector at 14.19 MHz. These limits
do not depend on the speed grade. `clk_12x` and `clk_7m` reach the design through the FPGA's clock inputs and
its clock networks (checked in the router's log). `clk_25m`, the module's own oscillator, is not used.

## 3. The 32-bit memory

### 3.1 What changes for the design

The present memory gives 16 bits a clock, so a long word is two words of a burst, and a line of the cache (16
bytes) is a burst of eight. The new one gives 32 bits a clock. The controller `b64_sdram32.v` keeps the ports
of `b64_sdram.v` to the rest of the adapter: a read request for 1 to 4 long words of one line, a write buffer
of eight entries, and the same refresh and power-up. So the caches, the decoder and everything in front of
them are the same files, and the rules stand as they are: the caches are always coherent (a read is taken only
when every write before it is in the memory), a core access to ROM space is one bus cycle, and a program sees
no difference.

What the controller does differently:

- **Bursts of one.** The mode register asks for bursts of one location for reads and writes (`$220` with CAS
  latency 2, `$230` with 3). Each long word of a read is its own read command with its own column. A line
  wraps inside itself by the column the controller sends, so no burst stop command is needed and a line can
  start at any of its four long words.
- **A read's long words come two clocks apart or in successive clocks**, chosen by the request (`rd_seq`).
  Section 3.5 says which form the design uses and what was measured.
- **A write is one command.** The four byte masks choose its bytes. With the row open an entry of the write
  buffer takes two clocks; the 16-bit controller needs four or five.
- **Activate to precharge (tRAS) has a counter of its own.** The 16-bit controller keeps that time by a rest
  behind every write; here a write has none, so a precharge waits until the counter has run out.
- **Every register at a pin of the memory is in the pin's own cell, at every speed:** addresses, commands,
  masks, write data, an output enable for each of the 32 data pins, and the register that takes each data pin.

Addresses: the controller takes a long word's address of 23 bits (32 MB of the 64 are used; section 9 is about
the rest). The row is `{0, la[22:11]}`, the bank `la[10:9]`, the column `la[8:0]`. The four long words of a
line lie in one row. The byte at the lowest address is on data lines 31 to 24 and has mask 3.

### 3.2 The device's limits, and the clocks that keep them

From the data sheet of the IS42S32160F, speed grade -6, in my own table. `sdram32_model.h` checks every one of
them in every simulation.

| Limit | Value | 12x (11.75 ns) | 16x (8.81 ns) | 20x (7.05 ns) | 22x (6.41 ns) |
|---|---|---|---|---|---|
| Clock period, CAS latency 3 / 2 | 6 / 10 ns at least | latency 2 | latency 3 | latency 3 | latency 3 |
| Data valid after the clock (tAC), latency 3 / 2 | 5.4 / 6.0 ns at most | | | | |
| Data held after the clock (tOH) | 2.5 ns at least | | | | |
| Precharge to activate or refresh (tRP) | 18 ns | 2 clocks | 3 | 3 | 3 |
| Activate to read or write (tRCD) | 18 ns | 2 | 3 | 3 | 3 |
| Refresh to the next command (tRC) | 60 ns | 6 | 7 | 9 | 10 |
| Activate to precharge (tRAS) | 42 ns | 4 | 5 | 7 | 7 |
| Activate to activate, other bank (tRRD) | 12 ns | kept by the state machine: two activates are never closer than tRCD |
| Last write data to precharge (tDPL) | 12 ns | 2 clocks: a precharge that would follow a write at once waits one clock |
| Mode register to the next command (tMRD) | 12 ns | 2 clocks |
| Refresh | 8,192 in 64 ms | one every 7.5 microseconds or sooner at each speed |

The memory's clock is the system clock inverted, as on the present module: a command that leaves the pins'
registers at a rising edge of the system clock is taken by the memory half a clock later.

### 3.3 Clock by clock

Clock 0 is the clock in which the controller sees the request (`rd_req`, or an entry at the head of the write
buffer) in its idle state. "At the pins" means: in the pins' registers, from that clock's end.

**A read of a line, the row open, CAS latency 2, data taken at the rising edge:**

| Clock | Controller | Pins |
|---|---|---|
| 0 | idle: takes the request; the row compare is registered | |
| 1 | select: the row is open | |
| 2 | | READ, column of long word 0 |
| 3 | | (two apart: nothing; successive: READ, long word 1) |
| 4 | | (two apart: READ, long word 1; successive: READ, long word 2) |
| 5 | long word 0 is on `rd_data` (`rd_beat`) | |
| 6 | (successive: long word 1) | |
| 7 | (two apart: long word 1; successive: long word 2) | |
| 8 | (successive: long word 3, `rd_done`) | |
| 9, 11 | (two apart: long words 2 and 3; `rd_done` with the last) | |

Measured in the unit bench (`tb/softice/tb_sd32.cpp`), in clocks from the request to each long word:

| Case | Latency 2 (12x), two apart | Latency 2, successive | Latency 3 (16x to 22x), two apart | Latency 3, successive |
|---|---|---|---|---|
| The row is open | 5, 7, 9, 11 | 5, 6, 7, 8 | 6, 8, 10, 12 | 6, 7, 8, 9 |
| No row open in the bank (activate first) | 7, 9, 11, 13 | 7, 8, 9, 10 | 9, 11, 13, 15 | 9, 10, 11, 12 |
| Another row open in the bank (precharge, activate) | 9, 11, 13, 15 | 9, 10, 11, 12 | 12, 14, 16, 18 | 12, 13, 14, 15 |

With the late edge (section 3.4) every figure of latency 3 is one higher. A precharge that has to wait for
tRAS (20x and 22x only, and only when a row is closed within seven clocks of being opened) adds the clocks it
waits.

**A write, the row open:** clock 0 the entry is taken, clock 1 select, clock 2 WRITE at the pins with the data
and the masks. The controller is idle again in clock 2, so writes to an open row are two clocks apart. With an
activate first it is tRCD more, with a precharge tRP more than that.

**A refresh** is taken in the idle state before any request: precharge of all banks if a row is open (after
tRAS, and not straight behind a write), tRP, the refresh, tRC.

### 3.4 Taking the read data: the edge is a build setting

The memory drives its data tAC after its clock's edge and holds them tOH after the next one. When the data
reach the FPGA depends on the loop delay L: from the system clock's edge in the FPGA out through the clock pin
to the memory, and from the memory's data pins back into the pin registers. **L is not measured: no board
exists.** From the ECP5's data sheet figures for speed grade 8 and the board's short traces, my estimate is
2.0 to 4.2 ns. Because the board's delays are unknown, the edge at which the data are taken is a build setting
(the last word of a build's name), as the phase is on the present module:

- `fall`: the falling edge of the system clock, half a clock after the memory's own edge;
- `rise`: the rising edge, a whole clock after it;
- `late`: the falling edge one clock later (above 12x only).

The windows in which each works, in ns, T the clock period:

| Speed | `fall`: L at most | `rise`: L between | `late`: L at least |
|---|---|---|---|
| 12x, latency 2 | 5.75 | 3.38 and 11.6 | - |
| 16x, latency 3 | 3.41 | 1.91 and 7.8 | 6.31 |
| 20x, latency 3 | 1.65 | 1.02 and 5.17 | 4.55 |
| 22x, latency 3 | 1.01 | 0.70 and 4.21 | 3.91 |

So with the estimate, 12x takes `fall` (the whole estimate lies inside its window; `rise` would need more than
3.38 ns) and 16x, 20x and 22x take `rise`. At 22x the estimate's upper end (4.2 ns) is at the edge of the
window (4.21 ns): **22x on this memory has no room in the read window if the board is at the slow end of the
estimate**, whatever the FPGA's own timing says. That is for the first board to show, with the three builds
side by side (question O-523). The write side has no such question: commands, addresses and data leave pin
registers half a clock before the memory's edge.

The simulation's model takes the loop delay as a parameter, and the lists run each build inside its window and
must fail outside it (section 6).

### 3.5 The forms that were measured, and the one taken

Four forms of the controller, against the present 16-bit controller (`m16`), all in the whole design in
simulation, in clocks of the timed pass of each load (`tb/softice/forms.py`; the loads are the profiler's of
`bench/loads` and four new ones for the memory in `tb/softice/loads`: `sird` reads fast RAM, `siwr` writes it,
`sicp` copies it, `sicode` runs code that does not fit the instruction cache):

- `q0`: every read's long words two clocks apart;
- `q1`: every read's long words in successive clocks;
- `q2`: data reads in successive clocks, instruction reads two apart;
- `q2w`: `q2` with one clock of rest behind every write.

**At 12x, CAS latency 2** (clocks of the timed pass; in brackets the change against `m16`)

| Load | `m16` (16-bit) | `q0` | `q1` | `q2` | `q2w` |
|---|---|---|---|---|---|
| bench c | 32657 | 32668 (+0.0 %) | 32662 (+0.0 %) | 32668 (+0.0 %) | 32669 (+0.0 %) |
| Dhrystone | 182032 | 182032 (+0.0 %) | 182032 (+0.0 %) | 182032 (+0.0 %) | 182032 (+0.0 %) |
| compiler load | 86708 | 86706 (-0.0 %) | 86709 (+0.0 %) | 86706 (-0.0 %) | 86706 (-0.0 %) |
| system load | 129940 | 129939 (-0.0 %) | 129936 (-0.0 %) | 129939 (-0.0 %) | 129939 (-0.0 %) |
| copy inside the cache | 33851 | 33851 (+0.0 %) | 33851 (+0.0 %) | 33851 (+0.0 %) | 33851 (+0.0 %) |
| memory load | 247331 | 243424 (-1.6 %) | 233624 (-5.5 %) | 233623 (-5.5 %) | 233656 (-5.5 %) |
| read fast RAM | 87439 | 85535 (-2.2 %) | 81944 (-6.3 %) | 81944 (-6.3 %) | 81944 (-6.3 %) |
| write fast RAM | 42027 | 42027 (+0.0 %) | 42027 (+0.0 %) | 42027 (+0.0 %) | 42027 (+0.0 %) |
| copy fast RAM | 118079 | 116049 (-1.7 %) | 109899 (-6.9 %) | 109895 (-6.9 %) | 109895 (-6.9 %) |
| code larger than the cache | 55241 | 53443 (-3.3 %) | 53444 (-3.3 %) | 53443 (-3.3 %) | 53442 (-3.3 %) |

**At 22x, CAS latency 3** (clocks of the timed pass; in brackets the change against `m16`)

| Load | `m16` (16-bit) | `q0` | `q1` | `q2` | `q2w` |
|---|---|---|---|---|---|
| bench c | 32665 | 32655 (-0.0 %) | 32652 (-0.0 %) | 32655 (-0.0 %) | 32655 (-0.0 %) |
| Dhrystone | 182032 | 182032 (+0.0 %) | 182032 (+0.0 %) | 182032 (+0.0 %) | 182032 (+0.0 %) |
| compiler load | 86712 | 86710 (-0.0 %) | 86713 (+0.0 %) | 86710 (-0.0 %) | 86710 (-0.0 %) |
| system load | 129942 | 129941 (-0.0 %) | 129938 (-0.0 %) | 129941 (-0.0 %) | 129941 (-0.0 %) |
| copy inside the cache | 33851 | 33851 (+0.0 %) | 33851 (+0.0 %) | 33851 (+0.0 %) | 33851 (+0.0 %) |
| memory load | 257165 | 251464 (-2.2 %) | 241190 (-6.2 %) | 241096 (-6.2 %) | 241275 (-6.2 %) |
| read fast RAM | 89585 | 87424 (-2.4 %) | 83342 (-7.0 %) | 83342 (-7.0 %) | 83342 (-7.0 %) |
| write fast RAM | 42027 | 42027 (+0.0 %) | 42027 (+0.0 %) | 42027 (+0.0 %) | 42027 (+0.0 %) |
| copy fast RAM | 124432 | 122250 (-1.8 %) | 116326 (-6.5 %) | 116320 (-6.5 %) | 116320 (-6.5 %) |
| code larger than the cache | 57099 | 55597 (-2.6 %) | 55598 (-2.6 %) | 55597 (-2.6 %) | 55596 (-2.6 %) |

Every load gives the same result on every form. The counts differ by a few clocks between 12x and 22x where
the memory's waits are longer in clocks.

The form taken is **`q2`** (`SD32_SEQ` = 2, the default). It has the whole gain of `q1` on data, and the
instruction side keeps the rhythm it has with the 16-bit memory (the instruction cache hands each long word to
the core as it comes, and the core takes one in two clocks, so long words that come faster bring nothing
there and only change what the lists have covered). The rest behind a write brings nothing. The programs
(bench c, Dhrystone, the compiler and system loads) do not change by more than a few clocks: they run from the
caches, which is the design's point. What gains is what misses the data cache: reading and copying memory,
5.5 to 7 per cent in clocks at both speeds, and code that misses the instruction cache, about 3 per cent
(from the first long word's earlier arrival, which every form has).

## 4. The flash, the disk's ROM and the file for a module

### 4.1 Where the ROM lies

The uncompressed configuration of this FPGA is 1,155,180 bytes as `ecppack` writes it (the coordinator's
figure for the board was about 1.22 MB), so the disk's ROM cannot lie at `$100000` as in the present files. It
lies at **`$180000`**: 32,768 bytes of `lide.rom` (Release-40.12, unchanged, taken by path with its SHA-256
checked, never in this repository), then the four characters `CSI1`, then a check word of 32 bits, then the
GPL notice as text. The check word is a CRC (polynomial `$04C11DB7`, start value `$FFFFFFFF`, the highest bit
first, no final inversion) over the ROM and the four characters; the remainder over all 32,776 bytes is zero.

The file is `tools/softice/mkimage.py`'s: the configuration from address 0, `$FF` up to `$180000`, the ROM and
what follows it. It is 1,606,286 bytes, under the 2 MB the microcontroller takes. The tool refuses a
configuration that does not carry this FPGA's chip number, a ROM with another SHA-256, and a result of 2 MB or
more; `--check` reads a file back and checks all of it.

### 4.2 Never a wrong ROM

The board can also load a file into the FPGA only, without writing the flash. Then the flash holds another
file's ROM, or anything, or nothing. So with `B64_SOFTICE` the design checks what it copies: `b64_flash.v`
reads the 32,776 bytes, and the disk's board is offered to the Amiga only if the ROM's head is the one the
driver has, the four characters are there, and the CRC's remainder is zero. Otherwise there is no disk board
at all: the machine starts without it. A ROM of another build with the same layout passes, and that is right:
it is the same ROM, checked.

The flash is read with command `$03` and a three-byte address, which works for the first 16 MB of this flash
in its power-up state (question O-524).

Simulated (`tb_adapter`'s `flbad=1` to `6`): a flash that is empty, one with the ROM at the old place only,
one with a byte of the ROM changed, with the characters changed, with the check word changed, and with a ROM
cut short: each gives no disk board, and the machine starts.

### 4.3 The bitstream is not compressed

The file's configuration is written uncompressed, so its length is the same for every build and the ROM's
place is safe whatever the design holds (a compressed one was 664,474 bytes for the first form, and would
grow with the design). If the microcontroller's loader has a reason to prefer compressed files, the ROM's
place still holds: `mkimage.py` refuses a configuration that reaches `$180000`.

## 5. Building

```
syn/softice/build.sh softice_030_fpu_12x_fall        # synthesis, eight placements, the file
syn/softice/build.sh softice_030_fpu_22x_rise 1 2    # seeds 1 and 2 only
STEP=synth|place|pack                                # one step
```

Names: `softice_` `030` or `020`, `_fpu_`, the speed (`12x`, `16x`, `20x`, `22x`), the read edge (`fall`,
`rise`, `late`), and `_m16` for the first form. The tools' options: `--um-45k --package CABGA381 --speed 8`.
Output in `build/softice/NAME/`: the placements' reports, `seeds.txt` (every seed's worst path, cells, block
RAMs, multipliers), and after the pack step `NAME.bit` (the file for a module) and `result.txt`.

The pack step (`syn/softice/pack.sh`) runs, on the placement taken: the check of the paths that are not the
system clock's own (`syn/softice/paths.py`: the 7 MHz crossing, the 12x clock's logic in front of the PLL, and
that the registers at the memory's pins are in the pins' cells: 53 outputs, 32 output enables, 32 inputs; the
thirteenth address line is a constant low while 32 MB are used and has no register),
with its own self-test; the pin check on the router's file and on the bitstream unpacked again; the same pin
check with two balls exchanged in the pin file, which must refuse; packing the unpacked text again, which must
give the same bytes; and `mkimage.py` with its check.

**No file made here was loaded into anything, copied to a drive or sent to anyone.** No bitstream is in the
repository.

## 6. What was tested

All of it is simulation on the session's Mac, with Verilator. **No board exists and nothing ran on hardware.**
The lists are the project's own, run on the design as it is built for the SoftIce module (`SI=1`: the 32-bit
controller, its memory model, the flash's new layout), in build directories of their own.

### 6.1 The controller alone

`sh tb/softice/sd32.sh`: **all 59 runs as expected.** Eight builds (12x at the falling and the rising edge;
16x rising and falling; 20x rising; 22x rising, late and falling). Good runs inside each read window with
random traffic against a reference memory, the latency table of section 3.3 compared to the clock, writes
across refreshes, reads straight behind writes, the longest gap between refreshes. Must-fail runs: a loop
delay outside each window; each of the controller's ten planted faults (tRP, tRCD, tRC and tRAS a clock
short, refresh at half the rate, reads that overtake buffered writes, the late edge counted a clock early, two
byte masks exchanged, a precharge straight behind a write, the second long word from the first one's
column); each of seven faults of a board (a byte mask dead, two masks exchanged, data lines joined inside a
byte and across bytes, a mask stuck high, a data line open, an address line stuck).

The bench found one real fault of the controller while it was written: at 22x a precharge that waited for
tRAS went on with the row compare of the next access. It was repaired (the compare is held while the state
waits) before anything else was measured.

### 6.2 The whole design

| List | Command | Result |
|---|---|---|
| The adapter's list, 68030 with MMU | `make -C tb MMU=1 SI=1 adapter` | **309 of 309 runs pass** (the second, complete run on the final tree). The first run had 306: the cache bench's 14x variant gave the 32-bit controller a tRAS of 4 clocks (40.3 ns) where the design itself sets 5 at that speed; the model's tRAS check found it, the bench's parameter was corrected |
| What is only this build's | `sh tb/softice/whole.sh` | **20 of 20 runs pass**: the test ROM at loop delays of 2.0 and 4.2 ns; seven faults of a board and three of the controller, every one found (nine by the test ROM's own memory tests, one by the model's tDPL check); the flash empty, with the ROM damaged in four ways and with the ROM at the present module's place only: no disk board each time and the machine starts; the good flash without a card: the board is there |
| The disk's lists: the board alone against its model and against lide.rom, then the whole design with cards of every kind, writes, wrong bits, cards that refuse, resets | `make -C tb MMU=1 SI=1 ide` | **All pass; 49 of 49 runs of the whole design** in the second, complete run (`ide-top`). The first run (the unit lists, which passed, and the whole design) had 43 of 49, none a fault of the design: three runs from the constant that says when the ROM's fetch ends (1,055,940 clocks on this build), one timed run from the wrong phase that followed from it, and two runs with planted write faults whose outcome depends on the fault's random seed on this build's timing (the seeds are now per build, with the reason in `tb/ide/top.sh`) |
| The list of the test speeds at 22x | `make -C tb MMU=1 SI=1 fast FAST=22` | **All 143 runs pass**, 142 in the list's run and one run again alone: the run that starts from a whole flash image had the present module's image (the ROM at `$100000`), so the design found no ROM and offered no disk, as it must; with this build's image it passes. In the list: the new clock's place against the 7 MHz clock across its window, the read window (loop delays of 1.2, 2, 3 and 3.9 ns pass; 0.1 and 4.9 ns fail, as they must), the falling and the late edge in their windows, every timing rule with its must-fail run, the disk at 22x |
| The MMU on the whole design: one page with other code for user and supervisor, three variants of the translation, three runs each; line fills | `SI=1 sh tb/mmu30/us_whole.sh`, `SI=1 sh tb/mmu30/whole.sh build lf` | **All pass**: nine runs of the first, three phases of the second |
| Kickstart 3.1 (40.63) from the card at 12x, two boots with a reset between | `TWICE=1 FULL=1 sh tb/ide/kick.sh` with the SoftIce bench | **Passes** (run `kick_si3`, 1.155 thousand million clocks, 13.6 s of the machine's time): both boots pass all points. The first boot starts from the partition, runs the start-up script and writes its file at 4.44 s, the file system writes its bitmap at 5.23 s, the bench pulls RESET at 8.76 s; the second boot comes up, finds the disk board and lide.device again, starts from the partition and writes the file again at 13.2 s. The card model's rules were kept, no checker error. A run before it (`kick_si2`) pulled RESET 0.35 s after the file, before the bitmap was written: the volume was left not validated, and the second boot mounted it and read its root but wrote nothing in the 7 s the run went on. The present module's build does exactly the same with that timing (`kick_p2`, same clocks to a few hundred), so it is the test's timing and not this build; the test now waits 3.5 s and requires a write of each boot. Why a volume that is not validated stays silent that long was not found out |

What these lists hold that matters for this build: the read window of the memory at each speed with runs at
both ends of it and must-fail runs outside; the memory's timing rules with a must-fail run for each; the
caches' random test against a reference memory (which is where the coherence rule is tested); one bus cycle
for a core access to ROM space (the bus checker counts them); the MMU's translation with the memory behind
it; the disk's ROM fetched from the flash's new place.

**Not run on the SoftIce build**, and why: the lists of the core alone and of the MMU block alone (`make mmu`,
the first three parts of `make mmu30`, the oracle lists), because no file they build changed (section 6.4
proves it of every file under `rtl/` outside `rtl/softice`); the two long probes of the MMU on the whole
design (`make mmu30-whole`, eleven hours); the lists of 16x and 20x (22x was asked for; the controller's own
list covers 16x and 20x); MapROM's lists, the disk light's and the FPU's; and the 68020.

### 6.3 The files

For each of the four files the pack step (section 5) ran: the path check with its self-test, the pin check on
the router's file (all 170 ports followed by name to their balls) and on the bitstream unpacked again, the
pin check with two balls exchanged (refused), the unpacked text packed again (the same bytes), and the image
tool's check of the finished file. The pin check at first compared directions only and did not notice two
exchanged outputs; it now follows every port by name.

### 6.4 The present module's build did not change

`syn/softice/same.sh`: **passes.**

- The source. Outside `rtl/softice` the session changed three files of the design, and every changed line is
  behind `B64_SD32` or `B64_SOFTICE`. Each of the three is run through the preprocessor without those
  defines, for all 256 combinations of the eight other defines the files ask about, here and in revision 12
  (`d37ce3b`): 768 comparisons, the text is the same byte for byte. With the two defines set it differs (the
  check of the check). No other file under `rtl/`, and no build script of the present module, changed (one
  tool, `syn/fast/paths.py`, has its three pin counts in a tuple now; its results are the same).
- The netlists. The 12x file (`carol68k_030_fpu_rise`) and the 22x file (`carol68k_030_fpu_22x_rise`) were
  synthesised here and in revision 12 by their own build scripts and compared as circuits
  (`syn/fast/isonet.py`): the same cells, parameters and connections. 12x against 22x differs, as it must.

So the placements and the files of revision 12 stand as they are; nothing of the present module was built
again or touched.

## 7. Size and speed

All figures are the tools' (Yosys `synth_ecp5 -abc9`, nextpnr with the same placer setting as the present
builds, speed grade 8). **No board exists; none of these files has run.**

### 7.1 The final form (the 32-bit controller), eight placements each

| Speed | Period | Cells of 43,848 | Worst path, seeds 1 to 8 (ns) | Ratio to the period | The same speed on the present module (revision 12) |
|---|---|---|---|---|---|
| 12x | 11.75 ns | 23,610 | 8.91 9.71 8.88 8.62 8.52 9.05 8.93 8.78 | 0.726 to 0.827 | 23,908 cells of 24,288; 10.60 to 11.78 ns (one of eight misses 11.75) |
| 16x | 8.81 ns | 23,642 | 8.48 9.03 8.80 8.62 9.02 8.48 8.35 9.41 | 0.948 to 1.068 | 23,667 cells; ratio 1.175 to 1.291 |
| 20x | 7.05 ns | 24,134 | 9.24 8.88 8.44 9.34 9.18 8.56 9.34 8.47 | 1.198 to 1.325 | 23,752 cells; ratio 1.472 to 1.557 |
| 22x | 6.41 ns | 24,206 | 8.71 9.28 8.33 8.82 8.69 8.69 8.43 8.57 | 1.301 to 1.448 | 23,701 cells; ratio 1.641 to 1.701 |

Block RAMs 53 of 108 and multipliers 8 of 72 at every speed, as on the present module (53 of 56, 8 of 28);
9,629 flip-flops at 12x. Free at 12x: 20,238 cells, 55 block RAMs, 64 multipliers, all four PLLs (12x uses
none; the other speeds use one).

- **12x: all eight placements meet 11.75 ns**, the worst with 2.04 ns to spare (the rule asks for about 0.5).
  The file is seed 5's (8.52 ns).
- **16x: 5 of the eight placements meet the period itself** (8.81 ns); the others miss it by up to 0.6 ns. On
  the present module no placement of 16x does.
- **20x and 22x do not meet their periods in the tools**, as on the present module, but by much less: 22x on
  this FPGA has the ratio that lies between the present module's 16x and 20x.
- In the tools' terms the design runs at 103 to 120 MHz in this FPGA, whichever speed it is built for (the
  best placements: 117.3, 119.7, 118.5 and 120.0 MHz), against 85 to 94 MHz in the present one. That is
  the speed grade and the room together: 14.5 to 16.9 times the Amiga's clock.

### 7.2 What limits 22x, and 24x

The longest paths of the 22x placements are the design's own, inside the core and between the core and its
MMU: the micro-code's jump register onto itself (ten levels of logic, 8.3 ns of which 5.9 ns are wires), the
instruction cache's memory into the core's first instruction register (8.4 ns, of which 4.6 ns are the block
RAM and logic), the core's address into the MMU block's state (8.6 to 8.7 ns, nine levels). The memory
controller, the pins and the crossing from the 12x clock are not among them: the crossing has 1.46 ns against
a limit of 2.87 ns, and every register at the memory's pins is in its pin's cell. So nothing of the new board
limits 22x in the tools; the core does, as before. In most of these paths the wires are two thirds of the
delay, so room does not shorten them much further: structure would (section 8.2, option i).

Whether a 22x file runs is not the tools' to say: on the present module the 22x files run on the owner's
machine with a ratio of 1.64 to 1.70. For the board there is one more limit, which the tools do not see: the
window for the memory's read data (section 3.4), which at 22x is as wide as the estimate of the board's delay
and no wider.

**24x was not built.** The figures for it: the period would be 5.87 ns (170.2 MHz). The core's own limit in
the tools is the 8.3 to 9.3 ns of above, a ratio of 1.42 to 1.58: more than this board's 22x and less than
the present module's 22x that runs. But **the memory forbids 24x by its data sheet**: its shortest clock
period is 6 ns (166.7 MHz) at CAS latency 3, and the read window would shrink to loop delays of 0.44 to
3.41 ns, less than the estimate's range. 23x (6.13 ns) would be the last speed inside the memory's limit.

### 7.3 The first form, for comparison (the present 16-bit controller on half the data lines)

| Speed | Cells | Worst path, seeds 1 to 8 (ns) | Ratio to the period |
|---|---|---|---|
| 12x | 23,950 | 9.27 8.94 8.80 8.39 8.51 9.00 8.88 8.66 | 0.714 to 0.789 |
| 16x | 23,765 | 9.32 8.39 8.61 8.66 8.68 8.20 9.12 8.74 | 0.931 to 1.057 |
| 20x | 23,833 | 8.34 8.79 9.52 9.20 8.59 9.25 8.65 9.13 | 1.183 to 1.351 |
| 22x | 23,534 | 8.79 9.58 9.02 8.56 8.59 8.80 8.88 8.68 | 1.335 to 1.496 |

These were the session's first figures: the present RTL with a wrapper for the pins and nothing else changed,
the upper 16 data lines at rest. At 12x this form has its data inputs and output enables outside the pins'
cells, as the present module's 12x files have; it is kept for comparison and is not a file for a board.

The 32-bit controller makes the design 340 cells smaller at 12x (23,610 against 23,950; at the other speeds
it is 120 cells smaller to 670 larger, which is the synthesis' spread) and does not change the worst paths,
which are the core's.

## 8. Study: what the free cells and block RAMs could bring

On paper only; nothing of this section was built. The estimates are mine, from this design's own measured
figures (`docs/SPEED12_STUDY.md`, `docs/PIPELINE_STUDY.md`, section 3.5 above) and not from any other design.

What is free with the present design in the new FPGA (section 7.1): 20,238 of 43,848 cells at 12x (19,642 at
22x), 55 of 108 block RAMs, 64 of 72 multipliers, and three of the four PLLs (all four at 12x).

### 8.1 Room for a graphics board first

The owner's point for the new board is room for more features, graphics (RTG) first. A graphics board in this
FPGA needs, as an estimate: a register set and autoconfig (300 cells), a frame buffer in the SDRAM's unused
32 MB with a scan-out path that shares the memory with the processor (1,200 to 2,000 cells, 2 to 4 block RAMs
for line buffers), a colour table (1 block RAM, 200 cells), timing generators and the transmitter's pixel bus
(400 cells), a hardware pointer (300 cells, 1 block RAM), and, if wanted, block fills and copies in logic
(1,500 to 2,500 cells). That is 2,500 to 6,000 cells and 4 to 6 block RAMs, one PLL for the pixel clock, and a
share of the memory's time.

**The figure to keep free: 8,000 cells, 16 block RAMs, one PLL and 8 multipliers**, which is the upper
estimate with a third on top, and room in the placement so that 12x still closes with margin. That leaves
about 12,000 cells and 39 block RAMs that speed could use.

The scan-out's share of the memory matters more than its cells: a picture of 800 by 600 in 16 bits at 60 Hz
reads 58 MB a second, which is 14 million long words, one clock in six at 12x. The controller's bursts of one
with open rows suit it (a line of the picture is one row for 512 long words), but the processor's memory
reads would wait behind it more often. This belongs in the graphics board's own design.

### 8.2 The table

Gains are for programs that miss the caches unless said otherwise; a program that runs from the caches gains
from the clock speed alone. "Cells" and "block RAMs" are what the option adds.

| Option | Estimated gain | Cells | Block RAMs | Risk |
|---|---|---|---|---|
| a. Bigger caches: 64 KB each, still direct mapped | Large programs and the system's own code: 3 to 8 per cent; bench c and Dhrystone: none (they fit now) | 100 | 48 (24 each) | Low. The index grows by two bits, the tag shrinks; the tag RAMs' paths are in the 12x margin now. Uses most of the free block RAMs, so 32 KB each (16 more block RAMs) is the size that fits beside graphics: about half the gain |
| b. Two-way caches, 16 KB a way | As (a) at 32 KB for most code, better where two things collide | 500 | 16 | Medium. A way select behind the tag compare is in the path that limits 20x and 22x |
| c. A bigger translation cache, or two ways | Only under an MMU setup with many pages in use (the MMU libraries' tools): up to 5 per cent there; nothing elsewhere | 200 | 1 to 2 | Low |
| d. A second write buffer stage or a wider one (16 entries) | Write-heavy loops to fast RAM: 0 to 2 per cent; with the 32-bit controller a write is two clocks, so the buffer rarely fills | 150 | 0 | Low; small gain |
| e. Read ahead: fetch the next line after a data miss in sequential reads | Memory reads and copies: 10 to 20 per cent on those loops; nothing for code in the caches | 600 | 0 | Medium: the coherence rule (a read behind every write) must hold for the line fetched ahead; needs its own tests |
| f. The instruction side takes long words in successive clocks (the core's fetch takes one a clock) | Code that misses the instruction cache: up to 5 per cent on such code (`sicode` gained 3.3 per cent from the first long word's earlier arrival alone) | 400 | 0 | High: it changes the core's fetch path, which is where the T2 tests under interrupts were needed |
| g. Whole lines to the Chip RAM side: a cache for Chip RAM reads | Programs that read Chip RAM much; not safe in general, since the custom chips write it | - | - | Not recommended: it breaks "always coherent" |
| h. A faster multiplier and divider with more of the 64 free multipliers | Integer multiply-heavy code and the FPU's multiply: 1 to 3 per cent of FPU benchmarks | 300 | 0 (8 to 16 multipliers) | Low to medium: the FPU's multiply path is among the long paths |
| i. Use the cells for timing only: duplicate the registers that limit 20x and 22x, pipeline the bus decoder | No fewer clocks; raises the speed the tools report, by perhaps 5 per cent | 500 to 1,500 | 0 | Medium: by structure, path by path, each with its tests |

My order, if any of it is wanted: (a) at 32 KB each first, because it is the cheapest in risk and needs no new
logic; then (e); then (i) if a speed above 22x is the aim. (f) only with the tests of T2 rerun in full. All of
them wait until a board has shown that the plain build works.

## 9. More of the 64 MB as fast RAM (on paper)

The design offers 24 MB now, as on the present module: 8 MB in the Zorro II space by autoconfig and 16 MB at
`$08000000` that the boot ROM adds to the system's memory. The memory's map inside the design
(`docs/ADAPTER_SPEC.md` section 10) uses 32 MB: 8 MB Zorro II, 1 MB for the two MapROM images, 7 MB unused
but for the disk's ROM, 16 MB for the 32-bit part. The second 32 MB of the new chip are not reached at all:
the controller's address has 23 bits.

What offering more would take:

- **Address space.** The Zorro II space cannot hold more than its 8 MB. The 32-bit part can grow upward from
  `$08000000`: with all of the second 32 MB it is 48 MB, `$08000000` to `$0AFFFFFF`, and with the 7 MB that
  lie unused it could be 55 MB, but that needs a map with two pieces. One piece of 48 MB is the simple form,
  for 56 MB of fast RAM in all. Nothing else of the design lives above `$08FFFFFF`, and addresses outside the
  24-bit space make no bus cycle, so the decoder's compare for the 32-bit part changes and that is all there.
- **The controller and the caches.** The address grows from 23 to 24 bits and the row's top bit is used: a few
  lines of `b64_sdram32.v` and one bit more in the write buffer. The caches' tags hold the 23-bit address
  now (11 bits and a valid bit in a memory 12 wide): they grow by one bit, inside the block RAM's width.
  This is the part that needs the lists again.
- **The boot ROM.** It adds the memory with exec's `AddMemList` and a size that is a constant of the ROM: the
  constant changes. It should become a value the ROM reads from the control board, so that one ROM serves
  both modules.
- **Kickstart 3.1** (and 1.3, 2.04, 3.2): nothing. The memory is added by a call, not found by a scan, and
  exec takes a region of any size there. Its free list is one more node of the same kind.
- **A frame buffer for graphics would want part of the same 32 MB** (section 8.1): 4 to 8 MB.

This is question O-522, with the recommendation to wait for a board and for the graphics board's needs, then
to offer 40 MB at `$08000000` (56 MB less 8 for graphics would be 48 in all) in one step with its own tests.

## 10. Questions for the owner

Each has a recommendation, and the session went on with it.

| | Question | Recommendation (what the session did) |
|---|---|---|
| O-520 | `exp[1]`, the debug channel's input for now, has a pull-down in the module's pin file. A serial line rests high: with nothing connected the design would see a break without end. | The build's copy of the pin file pulls it up (section 2.3). Change the module's own pin file to a pull-up for `exp[1]` when it is next generated; until then the build keeps its change and says so in every `result.txt`. |
| O-521 | "Kept at rest" for the display transmitter's inputs (`hd_*`) and the auxiliary channel's driver (`aux_tx_p`): the session drives them all low (no pixel clock, data enable low; the differential driver low). Is low the right rest for both? | Low for both. If the auxiliary channel's far end wants its line high or released at rest, say so: it is one line of `si_top.v`. |
| O-522 | More of the 64 MB as fast RAM (section 9): the design offers 24 MB as on the present module, and 32 MB of the new memory are not reached. | Wait for a board and for what a graphics board needs of that memory. Then one step: the 32-bit part grows from 16 to 40 MB at `$08000000` (48 MB of fast RAM, 8 MB kept for a frame buffer), with the boot ROM reading the size from the control board. |
| O-523 | The read edge of the memory depends on the board's loop delay, which nobody has measured (section 3.4). The session's estimate is 2.0 to 4.2 ns. With it 12x takes the falling edge and 16x to 22x the rising edge, and **22x has no room at the estimate's slow end** (the window ends at 4.21 ns). | Before ordering: have the board's trace lengths of the memory's clock and data lines turned into a delay, so that the estimate's board part is a figure. With the first board: a memory test at each speed with the three edges (the builds exist by name). If 22x needs it, the memory's clock can get a phase of its own from the PLL, which is a change of `b64_clk.v` for this board only. |
| O-524 | The design reads the flash with command `$03` and a three-byte address. That is right while the flash is in its power-up state. Does the microcontroller leave it there after writing a file (and not in the mode with four-byte addresses)? | Leave it in the three-byte mode, or say that it is not: then the design reads with the four-byte command `$13`. A wrong mode cannot give a wrong ROM: the check word fails and the machine starts without the disk. |
| O-525 | The file for a module is the uncompressed configuration (1,155,180 bytes), `$FF` up to `$180000`, the ROM and its check (1,606,286 bytes in all). Does the microcontroller take a file with bytes behind the configuration, is "under 2 MB" 2,000,000 or 2,097,152, and where does it look for the chip number? | As built: the tool keeps the file under 2,000,000 bytes and refuses a configuration that does not name the LFE5UM-45F in its own check command. If the loader wants the configuration compressed, the ROM's place holds (section 4.3). |
| O-526 | The timing rule on the new FPGA. 12x meets 11.75 ns on all eight placements with more than 2 ns to spare. Should 16x become a speed that must meet its period on this board, as 12x is? | Decide when a board runs. The figures of section 7 say how far 16x is from it. |
| O-527 | The debug line's identification: a SoftIce file reports the same revision and build bits as the present module's file of the same speed. | Give the SoftIce builds a bit of their own in the identification with the first hand-over to a board, together with the tools that read it. Not done now: it would change what the lists compare. |
| O-528 | The 68020 for this board: the build script takes the names with `020`, and none was built or tested in this session. | Build and test it when a board exists and somebody wants it; the 68030 is the default as on the present module. |
| O-529 | The session listed `~/Devel/clara-module/datasheets/` once (the file names only) to find the data sheet, which is more than the three files it was allowed. Nothing else there was opened and nothing was changed. | Recorded here and in the log. If the list itself is a problem, say so. |
