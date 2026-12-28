# The disk light's tests (session L1, row A12)

The light is specified in `docs/ADAPTER_SPEC.md` section 15.2: in a build with the IDE board the module's red
LED flashes while the disk asks the card for something, and is steady while the core is halted or the grid has
slipped. The logic is the module `b64_led` at the end of `rtl/adapter/b64_top.v`.

| Layer | What runs | Command |
|---|---|---|
| The rules | `led_check.h`: the four rules of the specification, checked clock by clock on what is seen from outside (the request line, the faults, the LED's pin, the clocks in which the divider counts) | used by both layers below |
| The light alone | `tb_led.cpp` on `b64_led` (only that module is built), then each of the module's seven deliberate faults, which must fail (`run.sh`) | `make -C tb led-unit`, about a minute |
| The whole design | the adapter's bench in a build with the IDE board steps the same rules in every clock of every run (`tb/adapter/tb_adapter.cpp` with `TB_IDE`), so the IDE board's own run list (`make -C tb ide-top`) checks the light too. `top.sh` has the runs that are about the light, and the deliberate faults there | `make -C tb [MMU=1] led` (both layers) |

## The rules

Time is counted in counts of the green LED's divider; H is half a frame (2^19 counts in a bitstream).

1. While there is a fault (halted or slipped) the light is on, in every clock.
2. Otherwise a time in which the light is on lasts exactly H counts, and never more. (A time that began under
   a fault or ends in one is only held to "never more".)
3. A flash begins only if there was activity in the 2 H counts before it.
4. After every clock with activity the light is on at some clock H to 2 H counts later.

"Idle is dark" is rule 3; "a long transfer blinks and never looks steady" is rule 2; "one short access is
seen" is rules 4 and 2; "the fault wins" is rule 1.

## The light alone (`tb_led.cpp`)

The bench makes the divider itself: any bit as the frame's clock, counting in every clock, in every n-th, or
at random, and standing still on demand. Nine tests:

- idle from configuration on (which is also "no card": the request line never moves);
- one access of one clock at every clock of a frame: exactly one flash, exactly half a frame, beginning within
  a frame of the access;
- one access of the length of a sector at every clock of a frame: one flash, or two where it lies across the
  start of a frame (both cases must occur). **A read and a write are the same to this module**: it has one
  line for both. That a read and a write each move the line is shown in the whole design, below;
- a long transfer with the gaps between sectors: on for half of the time, never longer than half a frame;
- a fault alone, during a transfer, of every length beginning at every clock of a blinking frame; a fault that
  stays, for 300 frames;
- random activity and faults for 400,000 clocks with 15 kinds of divider;
- the divider standing still and counting again;
- the bitstream's own numbers: bit 19 and one count in 12 clocks, so half a frame is 6,291,456 clocks (73.9 ms
  at 85.13 MHz): idle, one sector, a second of transfer (6 to 8 flashes), a halt.

`tb_led fault=N` sets the module's fault input: 1 the light always on, 2 never on, 3 a flash hides the steady
light (activity masks a fault), 4 the light follows the request line itself, 5 no dark half, 6 activity in the
first clock of a frame is lost, 7 activity is never forgotten. `run.sh` runs all seven and prints which rules
saw each. In every build for a board the input is the constant zero.

## The whole design (`top.sh`)

The frame is 1,024 counts in these builds (`-GLED_BIT=9`, `tb/Makefile`), 12,288 clocks, so that a run of the
IDE board's acceptance program sees thousands of frames; the bitstream has bit 19. The bench prints two lines
at the end of every run ("disk light: ...") and fails the run if a rule was broken. In a build with the IDE
board its old check "the red LED is off at the end" looks at the two faults themselves, because red may be in
a flash when a run ends.

- The acceptance program with a card: flashes, no rule broken, and the disk asked for sectors to read, for
  sectors to write and for streams' ends (the bench counts the three kinds).
- No card; no ROM (no board), with and without a card: red never on. With a card this also shows that the
  card's start-up gives no light.
- The core halts (the debug ROM's double bus fault): steady from that clock on.
- A slip in the middle of the card's work: the bench sets the grid's `slipped` register at a clock
  (`ledslip=N`); red is steady from there on, and the disk goes on. The run ends with the bench's complaint
  about the red LED, which is what this run must show. (No bench drives a real slip of 7M: `tb/adapter/README.md`,
  "Not modelled".)
- Must-fail, the build with `B64_FAULTS`: the module's faults 1, 2, 4, 5 and 7 through `fault4` bits 31 to 29,
  and 3 together with the slip. Fault 6 cannot show in the whole design (a request lasts thousands of clocks);
  the light's own bench finds it.

## Kickstart's boot from the card (`tb/boot`, `make -C tb MMU=1 ide-kick`)

`tb/boot/tb_boot.cpp` steps the same rules in a build with the IDE board, with the bitstream's own frame (bit
19: a flash is 6,291,456 clocks), and prints the "disk light:" line; its line about the red LED prints the
two faults and, beside them, the pin. `tb/ide/kick.sh` does not judge the light's line: look for "rules
broken 0 times" in `build/ide/kick/kick/out.txt`. On 28 December 2026: 4 flashes, each whole, for 26 sectors
read and 4 written.

## The green light (session D2, `docs/ADAPTER_SPEC.md` section 15.3)

In a build with the IDE board the green LED shows the divider's bit 22 for that bit's first four periods after
the FPGA is loaded (four flashes of 0.59 s, 4.73 s in all) and is dark from then on; the Amiga's reset does
not start it again (the module `b64_green` at the end of `rtl/adapter/b64_top.v` has no reset input).

- **The rule** (`led_check.h`, `GreenCheck`): with T the count of the divider's steps since the FPGA was
  loaded, the light is lit exactly when bit 22 of T is set and T is less than four periods. It is checked in
  every clock, with the number of flashes and the clock of the last one.
- **The light alone** (`tb_green.cpp`, run by `run.sh` with the disk light's tests, `make -C tb led-unit`):
  seven tests (the divider counting in every clock, in every n-th and at random; the first clocks; a long
  time after the fourth flash; resets of everything else), then the module's three deliberate faults, each
  of which must fail: 1 the light never stops, 2 two flashes only, 3 lit at the end.
- **The whole design**: `tb_adapter.cpp` and `tb_boot.cpp` step the same rule in every clock of every run of a
  build with the board (the divider's bit is 12 there, `GRN_BIT`, so that a run sees all four flashes), and
  `wantgreen=4` asks for exactly four. The three faults in the whole design are `fault4` bits 8 and 7
  (`tb/ide/top.sh mutants`, the runs `mg1` to `mg3`).
