# Clara68k

**A clean-room 68020/68030 processor core for the Amiga.**

Clara68k is a 68020-compatible processor written from scratch in Verilog for a small FPGA (Lattice ECP5,
LFE5U-25F). It can be built as a 68030 with its MMU, has an optional 68882-compatible FPU, and comes with the
adapter that puts it into an Amiga 500 on [jbilander's Base64](https://github.com/jbilander/Base64) board:
fast RAM, MapROM, and the board's SD card as an IDE hard disk.

**Status: experimental.** It starts Kickstart 3.1 and Workbench on a real A500. Expect rough edges, and use an
SD card you can lose. Work in progress is on the branches: `a28-sd4` has the four-line SD card and the fastest
build so far, `a27-iside` more timing room at high clocks. `main` holds what has passed its full checks.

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

The core was called Carol68k until 29 December 2026. A build with the MC68030 and its MMU is **Clara68k 030**, a
build with the MC68020 **Clara68k 020**. Some scripts, folders and output files still carry the old name
(`syn/carol/`, `carol68k_030_...`). Module, file and signal names in the source stay as they are (`cr68020`,
`cr_mmu`, `b64_top`, `CR68030` and so on).

## Where things are

Where things are written down: `docs/PLAN.md` (the sessions and their state), `docs/LOG.md` (the clean-room
record, newest first), `docs/REPORT.md` and `docs/ARCH.md` (the core), `docs/ADAPTER_SPEC.md` (the adapter),
`docs/MMU_SPEC.md` (the 68030 with its MMU, and its acceptance list in 13.5).

## Which processor a build has

**The default build is the MC68030 with its MMU** since 26 December 2026, when it passed its acceptance in
simulation (`docs/MMU_SPEC.md` 13.5). **The MC68020 is a build option**, and it stays in the regression.

| | The 68030 with its MMU (the default) | The 68020 (the option) |
|---|---|---|
| A build script of the whole design (`syn/a19/build.sh`, `syn/a20/build.sh`, `syn/a16/build.sh`, `syn/a10/build.sh`) | nothing, or `CPU=030` | **`CPU=020`** |
| The files for a board (`syn/carol/build.sh NAME`): the name decides, and a `CPU=` that says otherwise is refused | `carol68k_030_...` (Clara68k 030) | `carol68k_020_...` (Clara68k 020) |
| In the source | the define `CR68030`, with `rtl/mmu/cr_mmu.v` and `rtl/mmu/cr030_mmu.v` | no define |
| What the build script prints first | `the processor is the 68030 with its MMU ...` | `the processor is the 68020 ...` |
| The debug channel on the serial port, item `b`, second digit (`docs/ADAPTER_SPEC.md` 15.1) | 2, or 3 with the FPU | 0, or 1 with the FPU |

`syn/cpu.sh` is the one place where a build script learns its processor; it refuses any other value of
`CPU`. `syn/a7/build.sh` builds the bench and step files of row A7, which are 68020 files of an older commit,
and says so when it runs.

**The test commands did not change their meaning** when the default build changed, so that a command line
written before still tests what it tested. Every run of `make -C tb ...` and `make -C tb/boot ...` prints the
processor under test in its first line.

| Command | Processor |
|---|---|
| `make -C tb X` or `make -C tb CPU=020 X` (X: `ref`, `opmap`, `directed`, `smoke`, `restart`, `late`, `irqt`, `adapter`, `prof`, `ide`, `a7`, `fpu`, `fpu-int`, `kick`) | the 68020 |
| `make -C tb CPU=030 X` (X: `ref`, `opmap`, `directed`, `smoke`, `late`, `irqt`, `kick`) | the 68030's core alone, with the MMU's registers as a stub |
| `RT_CPU=030 sh tb/restart/run.sh` | the restart sweep on the 68030's core |
| `make -C tb MMU=1 X`, `make -C tb MMU=1 IDENT=1 X` (X: `adapter`, `prof`, `ide`, `a7`) | the whole design with the 68030 and its MMU block; `IDENT=1`: the test ROMs switch an identity mapping on |
| `make -C tb mmu`, `mmu-ref`, `mmu30`, `mmu-rx`, `mmu-top-mutants`, `fpu30`; `python3 tb/mmu/mutants.py` | the 68030 and its MMU block, whatever else is given |
| `make -C tb/boot check`, `make -C tb/boot run` | the whole design with the 68020 |
| `make -C tb/boot MMU=1 check`, `make -C tb/boot MMU=1 run` | the whole design with the 68030 and its MMU |

`CPU=020` together with `MMU=1` is refused.

## The files for a board

`syn/carol/build.sh NAME` builds one bitstream that is handed over (`carol68k_030_fpu_rise`,
`carol68k_030_fpu_fall`, `carol68k_020_fpu_rise`, `carol68k_020_fpu_fall`: the whole design at 12x with the
IDE board and the FPU; `_rise` and `_fall` are the SDRAM's read edge). The name decides what is built, through
`syn/cpu.sh` and `syn/busdef.sh`; nothing can be set from outside. `syn/carol/idcheck.py` reads from the
synthesis' own log what was built (the debug channel's `id=` and `b=`, the bus timing pair, the edge, the
modules) and compares it with the name. The placement that is packed must have 0.5 ns to spare of 11.75 ns.
`syn/carol/deliver.sh` writes the hand-over folder (`build/handover/carol68k_1/`: each file's folder a
complete package with its README) and proves every file again before it copies a byte;
`sh syn/carol/mustfail.sh` shows that a wrong processor, a wrong bus timing pair, a wrong edge and a changed
bitstream are each refused. `syn/a19/deliver.sh` wrote the older folder `a19_ide`; it still takes a 68020
build of the old names and points to `syn/carol/` for everything else. No bitstream enters this repository.

## The bus timing

`PHASE_OFS` and `DTACK_LAT` of every 12x build are the defaults in `rtl/adapter/b64_top.v`: **1 and 3** since
26 December 2026 (`docs/ADAPTER_SPEC.md` 4.4). `sh syn/busdef.sh` fails when a build script or a bench sets
another pair without being on its list, and every build script of the whole design runs it first. **No
bitstream built with the old pair, 3 and 3, may go to a board**: a file says its pair in the first two digits
of the debug channel's `id`.

## The tests that every change of the core runs

From the repository root, with `export PATH="$HOME/Devel/cleanroom-68020/.venv/bin:/opt/homebrew/bin:$PATH"`.
`ref` and `opmap` of the two processors share `build/ref` (and so do `mmu-ref` and `late`): never run two of
them at the same time in one worktree. The machine is shared: `TBJ=n` limits the runs of an adapter bench.
The FPU's benches need a Python with mpmath at `build/mpv` (`python3 -m venv build/mpv && build/mpv/bin/pip install
mpmath`, or `PYM=` a Python that has it); without it they compare nothing and fail.

| | The 68020 | The 68030 |
|---|---|---|
| The reference records, every operation word, the directed programs, the smoke test | `make -C tb ref opmap directed smoke` | `make -C tb CPU=030 ref opmap directed smoke` |
| The restart sweep (`restart020` and `restart030`) | `make -C tb restart` | `RT_CPU=030 sh tb/restart/run.sh` |
| Interrupts at any clock (O-312) | `make -C tb late`, `make -C tb irqt` | `make -C tb CPU=030 late`, `make -C tb CPU=030 irqt` |
| The MMU block, the core with it, the probes | | `make -C tb mmu`, `mmu-ref`, `mmu30`, `mmu-rx` |
| The micro-code's reads against the record | | `make -C tb ucode-reads` |
| The whole design | `make -C tb adapter`, `a7`, `ide`, `prof` | the same with `MMU=1`, and `adapter`, `ide` and `prof` again with `MMU=1 IDENT=1` |
| A DTACK in step with 7M (the slot check) | `make -C tb/boot check` | `make -C tb/boot MMU=1 check` |
| The bus timing in one place | `sh syn/busdef.sh`, `sh syn/busdef.sh selftest` | |
| Must-fail builds | `make -C tb ide-mutants` | `python3 tb/mmu/mutants.py`; `sh tb/restart/mutants030.sh`; after `MMU=1 IDENT=1 adapter`, `MMU=1 IDENT=1 ide` and `mmu30`: `make -C tb mmu-top-mutants` |
| With the FPU | `make -C tb fpu`, `fpu-int` | `make -C tb fpu30` |

A change of the RTL is also synthesised and placed again (`syn/a20/build.sh`, with `CPU=020` for the 68020):
12x on every seed, the margin and the cell count reported (`CLAUDE.md`).
