# Clean-room 68020: a new 68020 CPU core for a small FPGA

Every session in this repository loads this file. Read it fully before
doing anything.

## Why this repository exists, and the clean-room rule

The goal is a 68020-compatible CPU core, written from scratch, that owes
nothing to any existing HDL 68k core. It should be free to license as its
owner chooses. It is meant to replace a third-party core in an Amiga
accelerator (an ECP5 FPGA on an Amiga 500), but nothing about that core
may influence this one.

**Allowed sources:**
- The Motorola manuals, which are the specification:
  `~/Devel/m68k-docs/MC68020UM.pdf` (MC68020 User's Manual) and
  `~/Devel/m68k-docs/M68000PRM.pdf` (M68000 Family Programmer's Reference
  Manual). Read them with page ranges. **Never copy their text or
  figures into this repository.** Describe behaviour in your own words
  and tables.
- Your own general knowledge of digital design and of the 68000 family's
  documented behaviour.
- Test oracles, used as black boxes to compare results (details below):
  - **Musashi** (`~/Devel/m68k-ref/Musashi`, an MIT-licensed C
    emulator), and
  - **WinUAE's cputest** (`~/Devel/m68k-ref/WinUAE/cputest`, GPL).

  Run them and compare against them; don't copy their code into the core.
  Musashi's source may be read to understand a disagreement; say so in
  the log when you do. WinUAE code must never enter this repository's
  core or tools.
- General FPGA documentation (Lattice ECP5 family data, Yosys/nextpnr
  documentation).

**Forbidden, without exception:**
- **Any other HDL implementation of a 68000-family CPU:** TG68 / TG68K,
  fx68k, ao68000, WF68K, the cores in MiSTer, Minimig and similar
  projects, and any VHDL or Verilog 68k core found anywhere.
- **Anything under `~/Devel/base64_gateware020/`**, which contains a
  third-party 68k core and design notes derived from it. Don't open,
  list, grep or read anything there. If you see text about that project
  in your context, ignore it and say so in your log.
- Web searches for 68k HDL cores or their source.

If you are unsure whether a source is allowed, don't use it. Write the
question in `docs/LOG.md` and stop.

**Provenance:** every session ends with a log entry in `docs/LOG.md`
(newest first) saying the date, the session's goal, what was read (manual
page ranges, oracle runs), what was produced, and the results. This log
is the clean-room record. Keep it honest and complete.

## Requirements (from the owner; these are targets, not designs)

- **Instruction set:** the 68020 integer user and supervisor
  architecture as the MC68020 User's Manual defines it, including:
  - the 68020 addressing modes (scaled index, full format, memory
    indirect);
  - bitfields, CAS/CAS2, CHK2/CMP2, PACK/UNPK, the 32-bit multiply and
    divide, MOVEC (VBR, CACR, CAAR, USP, MSP, ISP, SFC, DFC);
  - TRAPcc, RTD, the 68020 exception processing and stack frames;
  - interrupts with an interrupt-pending input and autovectors;
  - the RESET instruction's output.

  Out of scope: the coprocessor interface (F-line instructions take the
  F-line trap), CALLM/RTM (take the illegal or unimplemented trap the
  manual gives), and cycle-exact timing of the real chip. Real 68020
  behaviour per the manual is the reference everywhere. Where the manual
  leaves something undefined, document the choice.
- **Target device:** Lattice ECP5 LFE5U-25F-6BG256C, with 24,288 LUT4
  logic cells, 56 block RAMs (DP16KD, 18 kbit) and 28 MULT18X18D DSPs.
  Tools: yowasp-yosys (`synth_ecp5 -abc9`) and yowasp-nextpnr-ecp5 in
  `./.venv/bin/`.
- **Size budget:** the whole CPU (core plus any caches' control logic it
  owns, excluding cache RAMs) should be **under 5,700 LUT4**, and the
  smaller the better: the rest of the FPGA is needed for other things. It
  may use about 10 block RAMs and up to 10 DSPs.
- **Clock:** the CPU runs from a system clock of **85.13 MHz (11.75 ns)**,
  and ideally keeps working up to 156 MHz. How many clocks an operation
  takes is the designer's choice. Timing must close by structure, not
  by trying seeds.
- **Speed target:** on `bench/bench_c.c` (compiled C; build flags
  below), fewer than **7.0 clocks per instruction on average**, with a
  memory system where instruction and data reads hit in 2 clocks. Lower
  is better. The incumbent core measures 7.03 on the same program in its
  real system, which is the bar.
- **Memory interface:** define your own, documented in
  `docs/INTERFACE.md`. It will later be connected to an adapter that
  provides instruction and data caches, a 32-bit SDRAM path, and
  68000-style bus cycles to the Amiga's 16-bit motherboard bus. So it
  needs:
  - 32-bit addresses and data;
  - byte enables or size, and misaligned access handling (the core or
    the adapter: say which);
  - function codes / supervisor and program/data indication;
  - read-modify-write indication for TAS/CAS;
  - wait states (any latency);
  - bus error input;
  - an interrupt level input (IPL);
  - a reset output.
- **Language:** Verilog 2005, or SystemVerilog accepted by Yosys and
  Verilator 5.

## Toolchain on this Mac

- `export PATH="$HOME/Devel/cleanroom-68020/.venv/bin:/opt/homebrew/bin:$PATH"`.
  This gives yowasp-yosys and yowasp-nextpnr-ecp5, Verilator
  (`/opt/homebrew/bin/verilator`), and the m68k toolchain as
  `m68k-elf-as`, `m68k-elf-gcc`, `m68k-elf-ld` and `m68k-elf-objcopy`.
- Assemble with `m68k-elf-as -m68020`.
- bench c is built with: `m68k-elf-gcc -m68020 -O2 -fomit-frame-pointer
  -ffreestanding -fno-builtin -fno-pic -fno-pie
  -fno-tree-loop-distribute-patterns -fno-asynchronous-unwind-tables -c
  bench/bench_c.c`, linked with `bench/bench_c.ld` at $08010000. Its
  `run()` is called twice and the second pass is timed. Write your own
  harness and start-up code.
- YoWASP tools can't read files under /tmp: keep build outputs in
  `./build/`, which is gitignored.

## How the work is organised

Sessions run one at a time. Each session reads `docs/PLAN.md` (the
session list and its status) and `docs/LOG.md`, does its session, updates
both, and commits.

- **Commits:** author "Glen Milford <casualretrogamer@outlook.com>", with no
  Co-Authored-By or other attribution lines:
  `git -c user.name="Glen Milford" -c user.email="casualretrogamer@outlook.com" commit`.
- Don't push: there is no remote yet.
- Write documents in plain English, with Motorola `$` hex notation.
