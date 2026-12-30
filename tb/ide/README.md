# The IDE board's tests (rows A12 and A19)

The board is specified in `docs/IDE_SPEC.md`. Its tests are in four layers; each has deliberate faults that
it must find.

| Layer | What runs | Command |
|---|---|---|
| The reference model | `ide_model.c` (the ATA disk as the specification says), tested by an ATA host written from the specification (`test_model.c`), and by lide.rom's own loader and drive routines run on Musashi (`lide_run.c`) | `make -C tb/ide` and `make -C tb/ide mutants` |
| The RTL beside the model | `b64_ide.v` and `b64_sdspi.v` (wrapped by `ide_unit.v`) on a simulated SD card (`sdcard_model.h`); the same two test programs run against the model and the RTL at once (`tb_ide.cpp`), and every access must give the same answer. Then the time of an access, counted in clocks (`tb_ide_time.cpp`, below) | `make -C tb/ide rtl` and `make -C tb/ide rtl-mutants` |
| The whole design | `b64_top` built with `B64_IDE` in the adapter's bench (`tb/adapter/tb_adapter.cpp` with `TB_IDE`), with a model of the configuration flash (`flash_model.h`) and the SD card on the pins. `top.sh` is the run list | `make -C tb ide-top`; all three layers: `make -C tb ide` and `make -C tb ide-mutants` |
| **Kickstart on the whole design** (26 December 2026) | The real Kickstart 3.1, by its path, on `b64_top` with the 68030, its MMU, the FPU and the board (`tb/boot` built with `MMU=1 FPU=1 IDE=1`), `lide.rom` in the flash model and a card with a partition table and a bootable partition: expansion.library, the ROM's loader, the driver's tasks, the mounter and the boot. `kick.sh` | `make -C tb MMU=1 ide-kick` (about 45 minutes; not part of `make -C tb ide`) |

**Why the fourth layer exists.** The board's first run on an Amiga (26 December 2026) did not boot: the ROM's
loader read the driver at even addresses and the board gave it the second channel's `$FF`. The first three
layers passed, because the two programs that stand in for expansion.library (`lide_run.c` and
`fw/idetest.c`) filled the board's ConfigDev record with every field two bytes too far, so the loader found
the serial number 1 where the boot vector `$0008` belongs and read at odd addresses. Both now fill the record
by Commodore's public layout (the autoconfig bytes from offset 16: the serial number at 22, the boot vector at
26), from the bytes the board itself gave, and check it. Only a real Kickstart tests what a real
expansion.library hands the loader: that is `kick.sh`.

`lide.rom` (Release-40.12) is not in this repository. It is taken from
`~/Devel/m68k-docs/ide/lide-release-40.12/lide.rom` (or `LIDE_ROM=`); without the file the runs that need it
are skipped, and the scripts say so.

## The RTL beside the model

`tb_ide.cpp` gives the test programs the model's four calls under other names (`rt_init`, `rt_reset`,
`rt_read`, `rt_write`). Each call goes to the model and to the RTL, and the answers are compared. The RTL is
slower than the model (the card's time), so before an access whose answer depends on it the harness reads the
status register until BSY is gone; those reads are counted and not compared. The millisecond of `b64_sdspi.v`
is 1,000 clocks here (`MS`), so its time-outs are short.

- `IDE_CARD=0`, `1`, `2`: a card that counts in blocks, one of the second version that counts in bytes, one
  of the first version. `IDE_SEED=` the tests' seed. `IDE_FAULT=n` sets fault bit `n`.
- The card model checks the rules of SPI mode as this project knows them: the start-up order, the gap byte
  before a command, a stream opened before it is used and closed before the next, the stuff byte after
  CMD12, the busy time after a written block and after the stop byte, no clock edge while the card is not
  selected in the middle of a byte, **the card's status read (CMD13) as the first command after a write
  stream**. A broken rule fails the run. The rules were written from memory and then checked against the SD
  Association's specification, version 9.10 (the log, 21 December 2026).
- **A card that fails a write.** The function behind a card (the model's `card`, the card model's `io`)
  answers a written sector with 0 (stored), 1 (the card refuses the block at once), 2 (the card takes the
  block and its status says afterwards that the programming failed) or 3 (the card takes it and stays busy
  after the stream's end). The reference model reports 2 and 3 at the command's end as status `$71`, error
  `$04`; the tests of `test_model.c` ("a write the card takes and then fails") and of `lide_run.c` (part
  4b) use such cards, and the card model counts how often its status was read and how often it showed an
  error.

## The ring and the card's clock (session D2, revision 9)

`docs/IDE_SPEC.md` sections 6 and 7 say what was built. What the tests have for it:

- **The card model has time** (`sdcard_model.h`). Its data line is asked for at a time in ns, at both edges
  of the system clock (`miso(t)`; the benches model the pin's two flip-flops with `tb/adapter/ecp5_sim.v`'s
  `IDDRX1F`). A bit leaves the card `dly_min` to `dly_max` ns (6 to 9) after its clock edge: the falling
  edge, or, once the card has switched to high speed, the rising edge half a bit before. That is how the
  owner's cards behaved in bench test 0f (`docs/SDHS_TEST.md` section 8). The model answers CMD59 (and then
  checks the CRC-7 of every command and the CRC-16 of every written block, and refuses what is wrong), CMD6
  (it switches, refuses, or does not know the command), CMD10; it counts the bits it was clocked faster
  than 25 MHz without the switch, and a clock above 50 MHz, or above 400 kHz during the start-up, is a
  broken rule. It can give nonsense above a clock rate (`max_mhz`), and put one wrong bit in about one block
  in N that is read or written (`flip_rd`, `flip_wr`; at the fast clock only, or at any clock).
- **The card's delays can be times** (`unit_ns`, the benches' `cardtime=1`): the bytes a card lets pass
  before a block, and its busy bytes, then count in units of 376 ns (a byte at 21.28 MHz), so that a slow
  card stays as slow in time when the clock doubles. Without it they are bytes, as before.
- `tb_ide.cpp` (`rtl_test`): `IDE_HS=0` (a card that refuses the switch), `-1` (no CMD6), `IDE_DLY=a,b`,
  `IDE_MAXMHZ=`, `IDE_NOCRC=1`, `IDE_FLIPRD=`, `IDE_FLIPWR=`, `IDE_FLIPALL=1`; `IDE_WANT_PT=` (the sampling
  point every start-up must find; -1: none), `IDE_WANT_FB=`, `IDE_WANT_FASTWR=`. It prints what the card saw
  of the clock.
- `tb_ide_time.cpp`, section G: a host that takes every block the moment DRQ comes. The data of long reads
  and writes in blocks of 1, 2 and 4 sectors; both sides at work at the same time (a transfer must take
  less than 0.7 of the same transfer with one side waiting for the other); the card's error inside what was
  read ahead, and a refused block while the host has given more; the search's result; seven kinds of card
  started from power-up (one that refuses the switch, one without CMD6, one that gives nonsense above
  25 MHz, one without check sums, one whose row of right points is one too short, wrong bits in read
  blocks and in written blocks at the fast clock).
- The same bench is built for the test speeds (`rtl_time_h1364`, `_h1705`, `_h1876`: a bit of 8 clocks at
  the slow clock, the system clock's period of that speed) and with writes at the fast clock
  (`rtl_time_wf` and `rtl_time_wf_h1364`, `_h1705`, `_h1876`; the parameter `WFAST`). Since 28 December
  2026 the design's default is `WFAST` = 1 (`SDC_WFAST` in `b64_top.v`), and `rtl_test` and `rtl_lide` are
  built with it; the builds without it stay in the list, because a card without CMD59 is written that way.
- **In the whole design** (`tb/ide/top.sh`) three runs say which clock a card was written at: `a_card_point`
  and `a_card_refuses` must write fast (`wantfastwr=1`), `a_card_no_crc` must read fast and write slow, and
  `a_card_bad_writes` (`cardflipwr=20`: wrong bits on the line in every 20th written block, which the card
  refuses by its check sum) must fall back and leave the right data on the card. Fault run `m44` is that
  card with fault 40 of the table below (no second try at the slow clock): the acceptance program must fail.
- **The program in the block RAM** (`tools/ide/sdrom.py`) is checked against the table in `b64_sdspi.v` by
  `make -C tb/ide rtl` (`sdrom.py --check`).

Fault bits (`IDE_FAULT=n`, `make -C tb/ide rtl-mutants`; in the whole design `fault4=`, `tb/ide/top.sh
mutants`):

| Bit | In `b64_top` | The fault | Found by |
|---|---|---|---|
| 32 | `fault4` bit 25 | the card's side does not read ahead while the host has a block | G2 (time) |
| 33 | bit 26 | no block is taken from the host while one is with the card | G2 (time) |
| 34 | bit 27 | DRQ a sector before the block is complete | G1 (data) |
| 35 | bit 28 | the ring's room for a block is counted wrongly | G1 (data) |
| 36 | bit 5 | (a bit of 8 clocks) every bit half as long: 57 to 78 MHz | the card's rule, at a test speed |
| 37 | bit 6 | the start-up at full speed | the card's rule |
| 38 | bit 20 | a block's check sum is not looked at | G4, wrong bits in a read block |
| 39 | bit 21 | the first right point of the row is taken, not its middle | G0 |
| 40 | bit 22 | no second try at the slow clock | G4 |
| 41 | bit 23 | a sector is sent with `$FFFF` for its check sum | section A |
| 42 | bit 24 | a row one too short is enough | G0, G4 |

## The time of an access

The board takes the data port's inputs through registers (the owner's answer to O-100, 22 December 2026;
`docs/IDE_SPEC.md` section 2), so an access is answered one clock later than in the board's first form. The
model has no clock and `tb_ide.cpp` compares answers only, so `tb_ide_time.cpp` counts: `N` is the number of
clocks from the clock of `start` to the clock of `ld`.

| Access | N | The first form |
|---|---|---|
| One step: a byte or a word at the task file or the second channel; any byte or word written to the ROM | 5 | 4 |
| Two steps: a long word at the task file or the second channel, or written to the ROM | 8 | 7 |
| One read of the ROM: a byte, or a word or long word at an odd address | 6 + L | 5 + L |
| Two reads of the ROM: a long word at an even address | 10 + 2L | 9 + 2L |

`L` is the number of clocks from the clock in which `x_want` is first high to the clock of `x_beat` (the
SDRAM's time; 1 in this bench). What it runs: (A) every kind of access with its answer and its `N`, among them
IDENTIFY's block and a sector written and read back through the data register; (B) accesses back to back,
the next `start` in the very clock of `ld` and one clock after it, 360 accesses each, with the port's
outputs scrambled whenever no access runs; (C) one clock of the core's reset at every clock of five kinds of
access, the clock of `start` included: no answer when the reset fell before the answer, a register written
exactly when the reset fell in the clock of its step or later, the next accesses answered as usual; a longer
reset with a `start` in its last clock (not taken) and in the clock after it (taken); (D) the RESET line and
the core's reset in the middle of a block of data; (E) **the held read of the status register** (revision 7,
27 December 2026; `docs/IDE_SPEC.md` section 2).

Part E's rule: a one-step read of the status while BSY is set is answered `5 + h` clocks after its start,
`h` being the number of further clocks BSY stayed set, 1,023 at most, and it answers with the status of its
last clock. What it runs: (E1) the same reads on a card that lets 0, 300, 2,000 and 5,000 bytes pass before
a block, once held and once with fault bit 28 set in the same run (the board of revision 6, polled): both
must see BSY end in the same clock and read the same sector; (E2) every access that is never held, while
the disk is busy: the other registers, the data register, a long word at the status, the second channel, a
write, the ROM's byte at an odd address, drive 1; (E3) a write to a card that is busy for 400 bytes after a
block; (E4) blocks of four sectors on a slow and irregular card; (E5) a sector the card refuses (the read
ends with `$51`, no later than the card's answer); (E6) a block that never comes (every read 1,028 clocks
until the card's side gives up); (E7) the core's reset and the RESET line in a held read; (E8) the card
pulled out in a held read; (E9) no card (`$FF`) and a card that is starting (`$80`): not held.

The card model's settings for it (`sdcard_model.h`): `rd_first` (bytes before the first block of a read),
`rd_each` (before each later block), `wr_busy` (busy bytes after a written block), `irr` and `irr_n` (every
`irr`-th block takes `irr_n` bytes more).

In the whole design the adapter's bench counts the same thing for every access to the board (`tb_adapter.cpp`
with `TB_IDE`): no access may be answered sooner than 5 clocks after its start, and every byte or word that
is written must be answered in exactly 5. The count is printed ("IDE board: N accesses answered, the
fastest ..."). Since revision 7 it also checks every access's upper limit: a one-step read of the status at
most 1,028 clocks, and exactly 1,028 when it answers `$80` on a card that is not starting; every other
access to a register exactly 5 or 8 ("IDE board: reads of the status held ..."). `heldchk=1` asks that bus
cycles of the Amiga ended and the SDRAM was refreshed during held reads; `heldbg=1` that the bus was
granted to another master during one. The card's slow settings are `cardfirst=`, `cardeach=`, `cardbusy=`
and `cardirr=K,N`.

## The whole design

`top.sh` runs, with `lide.rom` in the flash model:

1. **Compatibility.** The adapter's test ROM and the profiler's five loads on the build with the board, the
   flash empty: the console text and every clock count must be those of the build without the board. Then
   the loads with the ROM in the flash and a card in the socket, the board in the chain and nobody using it.
   The power-up hold is longer then (the ROM is fetched), the program starts 1,055,700 clocks later (1,056,288 until session R1 took the pause between two accesses away), and the
   SDRAM's free-running refresh timer (640 clocks) stands 340 clocks differently against the program. The
   reference for these runs is therefore the build without the board with its refresh timer started at 340
   (the bench's `refph=340`): the timed pass must be the same to the clock and the whole run 1,055,700 clocks
   longer.
2. **The acceptance program** (`fw/idetest.c`, started by `tb/adapter/rom/ide.s`), on the core: autoconfig
   finds the board, its ROM is read by nibbles as expansion.library does, lide.rom's loader runs and loads
   the driver, the driver's own routines set up the drives and read and write sectors on the simulated card,
   a sector that the card takes and then fails (by hand: status `$71`, error `$04`; then by the driver's own
   write, whose return value is printed and not judged), then a RESET instruction in the middle of a read. Three kinds of card; the card's and the flash's data 0,
   1 and 2 clocks late; with and without the FPU; with waits on the Amiga bus; once from a whole flash image
   made by `tools/ide/mkflash.py`. Then no card, and no ROM in the flash (no board 3, with and without a
   card).

What it does not have: exec, the driver's task, the mounter and AmigaDOS. The driver's routines are called
directly with stand-ins for the four exec calls they use, so **no partition is mounted** in this simulation.

Bench options: the comment at the top of `tb/adapter/tb_adapter.cpp` (`lide=`, `flashimg=`, `card=`,
`cardkind=`, `cardcheck=`, `cardlate=`, `cardslow=`, `spid=`, `fault2=`, `refph=`).

## Fault bits

`b64_top`'s second fault register (`tb_fault2`, only in a build with `B64_FAULTS`; `fault2=` in the bench,
`IDE_FAULT=` in `make rtl`). Bits 1 to 12, 21, 22 and 25 to 27 are the model's mutants of the same numbers.

| Bit | In | The rule that is broken |
|---|---|---|
| 1 | `b64_ide.v` | The two bytes of every word from the card are swapped |
| 2 | | The second word of a long word access repeats the first and takes nothing from the buffer |
| 3 | | DRQ does not end after the block's last word |
| 4 | | A byte at an odd address in the task file reads the register and not the ROM |
| 5 | | A sector count of 0 means 1 sector and not 256 |
| 6 | | Drive 1 answers as drive 0 |
| 7 | | READ MULTIPLE gives blocks of one sector whatever SET MULTIPLE MODE set |
| 8 | | IDENTIFY's words 60 and 61 are swapped |
| 9 | | The 48-bit address loses its bits 24 to 31 |
| 10 | | The range check allows one sector beyond the card's end |
| 11 | | A written block ends after one sector whatever the block size |
| 12 | | The status has DRQ set while BSY is set |
| 13 | | A RESET drops the card's open stream without closing it |
| 14 | `b64_sdspi.v` | A card that counts in bytes is given the sector number |
| 15 | | The two checksum bytes behind a sector that was read are not clocked out |
| 16 | | The card's busy time after a written block is not waited for |
| 17 | | A stream is ended by the chip select alone: no CMD12, no stop byte |
| 18 | `b64_flash.v` | The board is offered although the flash does not hold the ROM's marks |
| 19 | | The ROM's bytes reach only one half of each SDRAM word |
| 20 | `b64_sdspi.v` | The card's status is not read after a write (no CMD13) |
| 21 | | The status is read and what it says is not looked at: a write the card reports as failed ends good |
| 22 | | An error is reported after every write, also a good one |
| 23 | `b64_ide.v` | The data port's inputs are not taken through the registers: an access is answered a clock sooner (the board's first form) |
| 24 | | A `start` in a clock of the core's reset is taken |

| 25 | `b64_ide.v` | The ROM is never shown at the registers' addresses (the board as it was until 26 December 2026): the loader gets `$FF` from the second channel |
| 26 | | The first write to a register does not end "the ROM is everywhere": the registers can never be read |
| 27 | | The RESET line does not bring "the ROM is everywhere" back: the second start after a reset fails as bit 25 does |
| 28 | `b64_ide.v` | No read of the status is held (the board of revision 6): the driver sleeps once a block again |
| 29 | | A held read has no bound: it lasts as long as BSY |
| 30 | | A held read answers with the status of its first clock, not of its last |
| 31 | | A read of any register of the task file is held, not the status alone |

`make -C tb/ide rtl-mutants` tries 1 to 17, 20 to 22 and 25 to 27 on the RTL beside the model, and 23, 24 and 28 to 31 on the count
of an access's clocks (`tb_ide_time.cpp`; the tests beside the model have no clock, and whether they notice
them is printed and not judged); `sh tb/ide/top.sh mutants` tries 18, 19, 1, 16, 20, 21, 22, 23, 25, 26, 27 and 28 to 31 on the whole
design. Bit 28 is also the must-fail case of the speed test under Kickstart (below).

## The card's own mode (session S4, revision 12)

The Amiga design's card side is `rtl/adapter/b64_sdc.v` since revision 12: the card in its own mode with four
data lines, SPI mode as the last way back (`docs/IDE_SPEC.md` section 7A). The card model with all its lines is
`sdcard4_model.h` (it holds `sdcard_model.h` for a card that is in SPI mode), the unit wrapper `ide_unit4.v`.
Everything here is built with `SD4=1` into `build/ide4`:

| Command | What it runs |
|---|---|
| `make -C tb/ide SD4=1 rtl4` | the model's tests of `test_model.c` on `b64_ide.v` with `b64_sdc.v` (as `make rtl`'s `rtl_test`), with the kinds of card by the environment: `SD4_W4=1` a card that refuses four lines, `2` one with a data line stuck; `SD4_SPI=1` a card left in SPI mode; `SD4_PRE=1` to `4` a card found at rest in its own mode, in a read stream, in the middle of a block, programming; `SD4_EARLY=1` a first block two clocks early |
| `make -C tb/ide SD4=1 sd4` | `tb_sd4.cpp`, the own mode's bench, at 12x clocks and at 22x clocks (a bit of 8 clocks): K 24 kinds of card; F wrong bits in blocks read and written, at the fast clock only or always, on any line or on one; A reading ahead (what is fetched, what is given, that a write or any other command drops it, the card's end); W a write counts only when the card is no longer busy, a late error, a refused block, a card that stays busy; R 44 cuts by a RESET or a reload in the middle of a transfer and 12 reloads during the start-up; N no card and a card pulled out. `SD4_ONLY=KF` runs only those parts |
| `make -C tb/ide SD4=1 sd4-mutants` | each fault bit of `b64_sdc.v` and of reading ahead on that bench: every one must be found |
| `make -C tb/ide SD4=1 sd4-speed` | the table of transfer times (part S): SPI mode without reading ahead (what revision 11 does), with it, the own mode with four lines without and with it, with one line; at 12x and 22x clocks. A card's pauses are the same time in every row (in SPI mode the model counts them in bytes the board clocks, so the time of such a byte is measured first). A row counts only when all its commands ended without an error and the fast clock was not given up. `SD4_PZ=first,each,busy` (units of 376 ns): one row with these pauses |

`tb_ide_time.cpp` (the count of an access's clocks) stays the SPI pair's bench: 14 of its expectations are
revision 11's own (the card's commands and their order), and the times of an access to the board are the same
with either card side, which `tb_adapter.cpp` checks in every run of the whole design.

The fault bits of `b64_sdc.v` (`fault[17:0]`), by the numbers of `IDE_FAULT=` in the unit benches and where the
whole design has them:

| `IDE_FAULT` | `b64_sdc.v` | Whole design | The rule that is broken |
|---|---|---|---|
| 14 to 17 | 0 to 3 | `fault2` bits 14 to 17 | as bits 14 to 17 above (15 is SPI mode's alone) |
| 20 to 22 | 4 to 6 | `fault2` bits 20 to 22 | as bits 20 to 22 above |
| 36 | 7 | `fault4` bit 5 | (a bit of 8 clocks) every bit is half as long |
| 37 | 8 | `fault4` bit 6 | the start-up runs at full speed |
| 38 | 9 | `fault4` bit 20 | a block's check sums are not looked at |
| 39 | 10 | `fault4` bit 21 | the first right point of the search is taken, not the middle of the row |
| 40 | 11 | `fault4` bit 22 | no second try and no way back after a failure |
| 41 | 12 | `fault4` bit 23 | a block is sent with `$FFFF` for its check sums |
| 42 | 13 | `fault4` bit 24 | a row of right points one too short is enough |
| 43 | 14 | `fault4` bit 9 | the card's own mode is not tried |
| 44 | 15 | `fault4` bit 10 | four lines are kept although their check failed |
| 45 | 16 | `fault4` bit 11 | the card's word on a written block is not looked at |
| 46 | 17 | `fault4` bit 12 | the check sums of data lines 1 to 3 are not looked at |
| 47 to 49 | (`b64_ide.v` `fault_a` 0 to 2) | `fault4` bits 13, 14, `fault2` bit 0 | reading ahead: a read counts as the next one when only the low 16 bits of its address fit; the card's end does not stop it; an error while reading ahead is shown to the host |

`sh tb/ide/top.sh` has the own mode's cards in the whole design (a card that refuses four lines, a stuck line,
a card left in SPI mode, the three states a card can be found in, wrong bits on one line, an early block;
`wantmode=own4`, `own1` or `spi` says what the debug line must show at the end), and `top.sh mutants` the
bits 9 to 12 of `fault4`. `TBJ=auto` in `top.sh` and in `tb/adapter/run.sh`: one run at a time while the
machine's load is 7 or more, three below that.

## Kickstart on the whole design

`sh tb/ide/kick.sh` (or `make -C tb MMU=1 ide-kick`) makes a card image of 8,192 sectors with amitools
(`rdbtool`, `xdftool`: a partition table of 32 blocks and one bootable partition `DH0`, FFS, whose start-up
script writes a file to the partition; nothing of Commodore's is on it), and runs Kickstart 3.1 on the whole
design until the card has been written or the clock limit is reached. `tb/boot/tb_boot.cpp` (built with
`IDE=1`) has the flash model and the card model on the pins, logs every access to the board (`idelog=`),
counts the ROM reads at even and odd addresses and how often the background colour was the loader's purple,
and at the end prints expansion.library's board list and mount list beside exec's lists. What `kick.sh`
judges is in its header: no failure screen; lide.device in exec's device list; the board's ConfigDev claimed;
`DH0` in the mount list on lide.device; sectors of the partition read; the file system's task there; and,
with `FULL=1`, the script's file on the card after the run.

It needs the Kickstart image and `lide.rom` by path and amitools; without one of them it says SKIPPED. Its
must-fail case is fault bit 25 (`ARGS=fault2=33554432` on a build with `B64_FAULTS`), which is the board as it
was: the failure screen is seen and the driver is not in the list.

## Code loaded from the card and called at once (the bench for a design fault of the instruction side)

`sh tb/ide/stress.sh NAME` (session T2, 29 December 2026). On 29 December a 22x file failed on the owner's
board with the instruction cache on, and no simulation could say whether the design or the placement's timing
was at fault (it was the placement: another placement of the same netlist ran). This run does in simulation
what the owner's steps did, reduced to a number that can be checked: Kickstart 3.1 starts from the card with
both caches on, and the start-up script runs `tools/ide/cstress` twice. The program

- reads 40 pieces of code of 4 KB each from the card, **every one into the same buffer** (every fourth into a
  second one), clears the caches (`CacheClearU`, for the odd pieces `CacheClearE`), calls the piece at once
  with two seeds and compares each result with the generator's; and all of that a second time;
- switches both caches on first (Kickstart 3.1 leaves the 68030's data cache off) and puts them back at its end;
- has a CIA timer interrupt it about 3,300 times a second, whose code takes other cache lines each time, and
- has every eighth interrupt wake one of two more tasks of priority 5, in turn: exec switches to that task
  when the interrupt ends, wherever the program was, the task runs a long routine once, compares its result
  and waits again. (The first form had the two tasks at priority -1; they never ran, because the driver does
  not wait while it reads: the run of 29 December 2026 showed 0 rounds.)

The pieces come from `tools/ide/cstress/gen.py`: chains of operations with instruction lengths of 2, 4, 6 and
10 bytes, short branches over an ILLEGAL word, DBF loops and calls, all pieces of one shape with other
constants. So a line of the piece before that the cache still holds, one long word of a line taken wrong, or
an interrupt that disturbs a line fill gives another result, an illegal instruction, or a halt.
`make -C tools/ide/cstress selftest` runs every piece on the core alone against the generator's model (and one
changed constant must be noticed), so the model is known to be right before the long run.

`tb_boot` counts for it (its last lines): the instruction line fills, and how often an interrupt request rose
at the core inside a fill, by the fill's clock, and in which state of the cache each interrupt was taken.

Judged: both runs say GOOD with the generator's check sum and both caches on; enough timer interrupts and
task rounds; interrupt requests inside line fills in several different clocks of a fill; no halt, no
exception other than interrupts after the program's first mark (exec's own privilege violations, its way
into supervisor state, are left out), the card model's rules kept. `MUL=22` runs it at 22x.

The must-fail case is `MUSTFAIL=1 BOOT=build/boot030fpuideflt ARGS=markfault=139328`: at the program's first
mark the bench sets three fault bits of the design (`markfault=`, new in `tb_boot`), after which the
instruction cache neither follows writes nor obeys the two cache clears. The program must then count wrong
results. (One of the three alone is not noticed and must not be: the cache follows writes by itself, so a
cache clear that is ignored changes nothing as long as the snoop works.)

## The file system's speed under Kickstart

`sh tb/ide/speed.sh NAME` (27 December 2026) builds `tools/ide/dspeed` (a small AmigaDOS program of this
repository: it writes a file of pattern data in pieces of 128 KB, reads it back, compares every long word
and prints the times; `dspeed CHECK` only reads and compares), puts it on a card image of 4 MB with a
start-up script, and runs Kickstart 3.1 on the whole design from the card. With `RESET=1` the bench presses
the Amiga's reset after the first run, the machine starts from the card a second time and `dspeed CHECK`
compares the file that was written before the reset. The program times only its calls of the file system
(Open, each Write or Read of 128 KB, Close; making the pattern and comparing it are outside), and marks them
by reading a byte of the board's ROM at an odd address, which the bench logs with the clock ("IDE: mark
ADDRESS"): `$0001` a call begins, `$0003` it ends, `$0005` a phase (the writing, the reading) is over. So
the speeds are counted in clocks, and the program's own figures (timer.device's E clock) can be held against
them. `tb_boot` counts for it: the reads of the status that were held and for how long, the longest access,
the **driver's timer waits** (1,000 or more reads of the status in a row that said BSY, then more than
0.5 ms without any access to the board; a pause after fewer such reads is an interrupt or another task and
is counted apart), and the interrupt requests that stood during a held read. What it judges is in its
header; `WMAX=` is the largest number of timer waits allowed inside the timed calls, `KB=` the file's size,
`ARGS=` goes to the bench (the slow card: `cardfirst=` and the others; `mapimg=`: Kickstart from the fast
RAM; the must-fail: `fault2=268435456` on a build with `B64_FAULTS`, or `JUDGE=1 WMAX=0` on a run of
revision 6).

Two things about the card image, both found the hard way. **The root block:** `xdftool` writes the file
system's name (`DOS\1`) into the long word at offset 496 of the root block, where a volume formatted on an
Amiga has 0. Kickstart reads that word only when it validates a volume, takes it for a block number and
stops with a requester ("Block 1146049281 out of range"). `tools/ide/fixroot.py IMAGE [FIRST [BLOCKS]]`
sets the word to 0 and redoes the block's check sum; the script runs it on its image, and
`make -C tools/ide/dspeed adf` on its floppy. **The reset:** the file system writes its bitmap and root
block up to about a second after the last change. `ENDWR=` (150 million clocks, 1.76 s, by default) is how
long after the card's last write the bench resets or ends; a reset sooner than the file system's last write
leaves a volume that is validated at the next start, as on a real Amiga.
It needs the Kickstart image, `lide.rom` and amitools, and says SKIPPED without them.
