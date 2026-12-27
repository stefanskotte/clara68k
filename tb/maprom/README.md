# tb/maprom: MapROM's tests (session M1, 27 December 2026)

MapROM is specified in `docs/ADAPTER_SPEC.md` sections 9.1 and 11; the program for the Amiga side is
`tools/maprom`. Everything here is simulation. Nothing here has run on a board.

| Test | Command (from the repository root) | What runs | Time on one core |
|---|---|---|---|
| The program's file checks | `make -C tools/maprom test` | `maprom` in vamos (amitools' AmigaOS run-time on the host: exec and dos, no board) on files made by `tools/maprom/mkrom.py` | seconds |
| The floppy in an emulator | `cd tools/maprom && sh uae.sh NAME KICKSTART` | the hand-over floppy in the owner's WinUAE port (a black box), a plain 68000, no board: it boots, the program says "no board" and checks a file from the floppy. Judged by eye from a screenshot | half a minute |
| The program's hardware part | `sh tb/maprom/core.sh 030` and `020` (or `make -C tb [MMU=1] maprom-core`) | `tools/maprom/core.s`, the very file the program is made of, called by a small ROM (`tb/boot/rom/mapcore.s`) on the whole design; and five must-fail builds of it | 40 minutes each |
| Real Kickstarts, the image filled by the bench | `sh tb/maprom/kick.sh image` | Kickstart 3.2.2 as the image, 3.1 in the socket, the IDE board and a card; two boots | 40 minutes |
| Real Kickstarts, the image filled by the program | `sh tb/maprom/kick.sh program` | Kickstart 3.1 starts from the socket and runs `maprom` from the card: state, CHECK, LOAD; 3.2.2 starts from the image and runs `maprom` and `maprom OFF`; 3.1 again | 2.5 hours |

The design in all of them is `b64_top` as it is built for a board, with the FPU and the IDE board (`tb/boot`'s
bench with its model of the Amiga: the 68000 bus with its checkers, Chip RAM, the CIAs, the custom chips as far as
a Kickstart needs them, the SDRAM, the flash and the SD card).

## What each test proves, and what it does not

**`core.sh`** proves the order of a load on the real registers, caches and reset logic, for both processors:

- a wrong board address, a translation that is on, and a "file" that does not read back are refused, and nothing
  is left changed;
- a 256 KB image is written twice and started by `core.s`'s reset: it runs at `$FC0000`, with `active` alone set,
  VBR and CACR zero, writes to the ROM dropped; interrupts are taken, and while the image runs the socket's ROM
  answers no read cycle (the interrupts' acknowledges are the only cycles there);
- a reset from outside starts the image again (the reset vectors come from the image);
- a 512 KB image is loaded over the running one, and OFF brings the socket's ROM back;
- a reset from outside in the middle of a load starts the socket's ROM, with MapROM off.

The must-fail builds leave one rule of `core.s` out each (`MUT_` in the source): no compare, the translation not
looked at, the register written without its key, interrupts not masked, `active` kept during the load. Each must
make the sequence fail; a build that does not assemble or a run that does not reach its end counts as a failure of
the test, not as a must-fail that worked.

It does not prove anything about AmigaOS: the caller is a ROM of ours.

**`kick.sh image`** proves what the hardware does with a real Kickstart, with as little else as possible: with
`active` set and Kickstart 3.2.2 in the image, the processor takes its reset vectors from the image, exec 47 comes
up, the socket's ROM (3.1) answers not one read cycle, both fast memories and the IDE board are found, lide.device
mounts the card's partition and the start-up script runs from it; and after a reset by the RESET line the same
happens again. The image is put into the SDRAM model by the bench, so this test says nothing about the program.

**`kick.sh program`** proves the program under a real AmigaOS on this design: found through expansion.library,
its texts, a file of 512 KB read through lide.device, the load with the caches and interrupts of a running system,
its reset, and OFF. The Kickstart file is on the card as a stand-in (each block says which block it is) and the
bench gives those sectors the Kickstart's bytes in its own memory, so no disk image ever holds a Kickstart.

Not proven by any of them: a real SDRAM and real bus timing; Kickstart 1.3 and 2.04 (no image of them is on this
machine; the program's 256 KB path is tested with files of our own and by `core.sh`); a reset by the keyboard as
a real A500 makes it (the bench pulls the RESET line for 2,000 clocks of 7M); power-off.

## The must-fail case of `kick.sh`

`ARGS="mapon=0 endboot=1 endexec=20000000" sh tb/maprom/kick.sh image off`: the image is filled and `active` is not
set. Kickstart 3.1 starts from the socket, and the points of boot 1 fail (`active`, the version, exec, the cycles
at the socket).

## A point of `kick.sh program` that fails today, and is not MapROM's

The run ends with "the bus checkers' errors: 3/0": three interrupt acknowledges for a level the IPL lines no
longer ask for, all in boot 1 with MapROM off, each right after the instruction of exec that switches the
interrupts off (`docs/LOG.md`, 27 December 2026, section 3.1; question O-366). The script counts it, so its
verdict is FAIL until that is decided. All of MapROM's own points pass.

## Results

See `docs/LOG.md`, 27 December 2026.
