# Clara68k

**A clean-room 68030 processor core for the Amiga, in a small FPGA.**

Written from scratch in Verilog for the Lattice ECP5 (LFE5U-25F). It runs a real Amiga 500 as a **68030 with MMU,
68882-compatible FPU and both caches**, on [jbilander's Base64](https://github.com/jbilander/Base64) board, with
24 MB of fast RAM, MapROM, and the board's SD card as a hard disk.

![xSysInfo on an Amiga 500 with Clara68k: 64,911 Dhrystones, 36.94 MIPS, 10.58 MFLOPS](docs/img/xsysinfo.jpg)

*xSysInfo 0.12 on a real Amiga 500, Clara68k 030 at 156 MHz. The program guesses the model and the clock
("Amiga 1000", "227 MHz") from what it measures.*

## Download

Ready-made files for the Base64 Rev C, one for each speed. **Start with 12x, then go up until your board stops
being stable, and stay one step below that.** Each zip holds the file to load, a README with the steps, the
MapROM tools, and an FPU and a disk test. All files: [releases](https://github.com/stefanskotte/clara68k/releases).

| Speed | [Revision 10](https://github.com/stefanskotte/clara68k/releases/tag/r10) | [Revision 12](https://github.com/stefanskotte/clara68k/releases/tag/r12): four-line SD card |
|---|---|---|
| 12x (85 MHz) | [download](https://github.com/stefanskotte/clara68k/releases/download/r10/clara68k-030-12x-r10.zip): runs on our A500, meets the FPGA tool's timing | [download](https://github.com/stefanskotte/clara68k/releases/download/r12/clara68k-030-12x-r12.zip): meets the FPGA tool's timing, simulated, not run on a board yet |
| 16x (113 MHz) | [download](https://github.com/stefanskotte/clara68k/releases/download/r10/clara68k-030-16x-r10.zip): simulated, not run on a board yet | [download](https://github.com/stefanskotte/clara68k/releases/download/r12/clara68k-030-16x-r12.zip): simulated, not run on a board yet |
| 20x (142 MHz) | [download](https://github.com/stefanskotte/clara68k/releases/download/r10/clara68k-030-20x-r10.zip): simulated, not run on a board yet | [download](https://github.com/stefanskotte/clara68k/releases/download/r12/clara68k-030-20x-r12.zip): simulated, not run on a board yet |
| 22x (156 MHz) | [download](https://github.com/stefanskotte/clara68k/releases/download/r10/clara68k-030-22x-r10.zip): ran five hours on our A500 without an error | [download](https://github.com/stefanskotte/clara68k/releases/download/r12/clara68k-030-22x-r12.zip): runs on our A500, the numbers below |

16x, 20x and 22x are overclocks: they are outside the FPGA tool's timing, and no two modules are the same.

## Benchmarks

Measured on 29 December 2026 on an Amiga 500 (PAL, Kickstart 3.1), at 22x (156 MHz), with a SanDisk Ultra 64 GB card.

| | MapROM off | MapROM on |
|---|---:|---:|
| Dhrystones (xSysInfo) | 65,071 | 64,911 |
| MIPS / MFLOPS | 37.03 / 10.29 | 36.94 / 10.58 |
| Chip RAM | 2.30 MB/s | 2.39 MB/s |
| Fast RAM | 47.19 MB/s | 48.48 MB/s |
| Kickstart ROM | 3.33 MB/s | 48.50 MB/s |
| SD card (xSysInfo) | 12.1 MB/s | 16.0 MB/s |
| Frontier timedemo, CPU test | 100.4 fps | 104.8 fps |
| Frontier timedemo, Amiga test | 39.2 fps | 40.6 fps |

| Frontier: Elite II, CPU test | Frontier: Elite II, Amiga test |
|---|---|
| ![Frontier timedemo, CPU test: 104.8 fps on average](docs/img/frontier_cpu.jpg) | ![Frontier timedemo, Amiga test: 40.6 fps on average](docs/img/frontier_amiga.jpg) |
| **104.8 fps** on average | **40.6 fps** on average |

| SD card as a hard disk | FPU against a real 68882 |
|---|---|
| ![xSysInfo's drive page: 16.0 MB/s](docs/img/sdcard.jpg) | ![fpucheck: 111 of 111 cases as the real 68882](docs/img/fpucheck.jpg) |
| **16.0 MB/s** with MapROM on | **111 of 111** results as on the real chip |

| The MMU at work: MuForce | MapROM |
|---|---|
| ![MuForce reports an illegal read from address $102](docs/img/muforce.jpg) | ![maprom: the Kickstart is read from the image in the board's memory](docs/img/maprom.jpg) |
| Illegal accesses are caught and reported | Kickstart runs from fast memory |

![Workbench 3.1 started from the SD card](docs/img/workbench.jpg)

*Workbench 3.1, started from the SD card.*

## Status: experimental

| | |
|---|---|
| Works on a real A500 | Kickstart 3.1, Workbench, the SD card, FPU, MMU with MuForce, MapROM |
| Not tested yet | runs of many hours, sound, WHDLoad, other Kickstarts at 22x |
| Clock speed | 12x (85 MHz) meets the FPGA tool's timing. **22x does not**: it runs on our board, but no two are the same |
| Caution | Use an SD card you can lose |

The build in the pictures is on branch **`a28-sd4`** (the four-line SD card), which is still being checked.
`a27-iside` has more timing room at high clocks. `main` holds what has passed its full checks.

## SoftIce: a build for a larger module

The source also holds a build for SoftIce, this project's own FPGA module (ECP5-45F, 32-bit SDRAM) for the
same socket. **It has never run on hardware: no SoftIce board exists yet.** It is tested in simulation only,
and there is no file to download. [docs/SOFTICE.md](docs/SOFTICE.md) has the design and the results.

## Documents

| | |
|---|---|
| [Building and testing](docs/BUILDING.md) | processor options, board files, regression commands |
| [Architecture](docs/ARCH.md) | how the core works |
| [The MMU and the 68030](docs/MMU_SPEC.md) · [the FPU](docs/FPU_SPEC.md) | specifications |
| [The Amiga side](docs/ADAPTER_SPEC.md) · [the SD card disk](docs/IDE_SPEC.md) | the adapter for the Base64 board |
| [Plan](docs/PLAN.md) · [log](docs/LOG.md) | what is done, what is next, and the clean-room record |

## How it was written

Under a clean-room rule: from Motorola's manuals and from tests on real chips, without reading any existing HDL
68k core. The rule and its allowed sources are in `CLAUDE.md`, the record of every session is in `docs/LOG.md`,
and what comes from other people's work is listed in `docs/THIRD_PARTY.md`. The code and the documents were
written with Claude, Anthropic's AI model, directed and tested by people.

## What you need to supply

These are not in this repository, and the build scripts take them by path:

- `lide.rom` of [lide.device](https://github.com/LIV2/lide.device) Release-40.12, for the SD card disk (GPL-2.0-only);
- a Kickstart ROM, only for the simulations that start one;
- the manuals the documents refer to.

The tools are yosys and nextpnr-ecp5 (as YoWASP packages), ecppack, Verilator and an m68k-elf GCC and binutils.
Some scripts still expect the directory layout of the machine they were written on (`~/Devel/...`).

## Licence

Clara68k is licensed under
[Creative Commons Attribution-ShareAlike 4.0 International](https://creativecommons.org/licenses/by-sa/4.0/)
(CC BY-SA 4.0), the licence of the Base64 board itself: see `LICENSE`. You may use, change and pass it on, also
commercially, if you credit Clara68k and keep the same licence. Other people's work keeps its own terms: see
`docs/THIRD_PARTY.md`. A flash image that contains `lide.rom` must go out with that program's licence and
source (`docs/IDE_SPEC.md`, section 10).

Amiga, Kickstart, Motorola and the processor names belong to their owners. This project is not connected to them.

## The name

The core was called Carol68k until 29 December 2026. Some scripts, folders and output files still carry the old
name (`syn/carol/`, `carol68k_030_...`). Module, file and signal names in the source stay as they are
(`cr68020`, `cr_mmu`, `b64_top` and so on): the core began as a 68020, and the source can still be built as one
([building](docs/BUILDING.md)). All files offered here are the 68030.
