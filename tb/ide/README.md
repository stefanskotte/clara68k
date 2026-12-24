# The IDE board's tests (rows A12 and A19)

The board is specified in `docs/IDE_SPEC.md`. Its tests are in three layers; each has deliberate faults that
it must find.

| Layer | What runs | Command |
|---|---|---|
| The reference model | `ide_model.c` (the ATA disk as the specification says), tested by an ATA host written from the specification (`test_model.c`), and by lide.rom's own loader and drive routines run on Musashi (`lide_run.c`) | `make -C tb/ide` and `make -C tb/ide mutants` |
| The RTL beside the model | `b64_ide.v` and `b64_sdspi.v` (wrapped by `ide_unit.v`) on a simulated SD card (`sdcard_model.h`); the same two test programs run against the model and the RTL at once (`tb_ide.cpp`), and every access must give the same answer. Then the time of an access, counted in clocks (`tb_ide_time.cpp`, below) | `make -C tb/ide rtl` and `make -C tb/ide rtl-mutants` |
| The whole design | `b64_top` built with `B64_IDE` in the adapter's bench (`tb/adapter/tb_adapter.cpp` with `TB_IDE`), with a model of the configuration flash (`flash_model.h`) and the SD card on the pins. `top.sh` is the run list | `make -C tb ide-top`; all three layers: `make -C tb ide` and `make -C tb ide-mutants` |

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
the core's reset in the middle of a block of data.

In the whole design the adapter's bench counts the same thing for every access to the board (`tb_adapter.cpp`
with `TB_IDE`): no access may be answered sooner than 5 clocks after its start, and every byte or word that
is written must be answered in exactly 5. The count is printed ("IDE board: N accesses answered, the
fastest ...").

## The whole design

`top.sh` runs, with `lide.rom` in the flash model:

1. **Compatibility.** The adapter's test ROM and the profiler's five loads on the build with the board, the
   flash empty: the console text and every clock count must be those of the build without the board. Then
   the loads with the ROM in the flash and a card in the socket, the board in the chain and nobody using it.
   The power-up hold is longer then (the ROM is fetched), the program runs 1,056,300 clocks later (1,056,288
   until 24 December 2026, when a cycle answered with VPA became a clock of 7M longer: `top.sh` says how the
   two belong together), and the SDRAM's free-running refresh timer (640 clocks) stands 300 clocks differently
   against the program. The reference for these runs is therefore the build without the board with its
   refresh timer started at 300 (the bench's `refph=300`): the timed pass must be the same to the clock and
   the whole run 1,056,300 clocks longer.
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
`IDE_FAULT=` in `make rtl`). Bits 1 to 12, 21 and 22 are the model's mutants of the same numbers.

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

`make -C tb/ide rtl-mutants` tries 1 to 17 and 20 to 22 on the RTL beside the model, and 23 and 24 on the count
of an access's clocks (`tb_ide_time.cpp`; the tests beside the model have no clock, and whether they notice the
two is printed and not judged); `sh tb/ide/top.sh mutants` tries 18, 19, 1, 16, 20, 21, 22 and 23 on the whole
design.
