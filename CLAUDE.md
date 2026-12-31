# Clean-room 68020: a new 68020 CPU core for a small FPGA

Every session in this repository loads this file. Read it fully before
doing anything.

## The name: Clara68k

**The core's name is Clara68k** (the owner's decision of 29 December 2026; until then it was Carol68k, O-332).
A build with the MC68030 and its MMU is Clara68k 030, a build with the MC68020 is Clara68k 020. File and
folder names with the old name (`carol68k_...`, `syn/carol/`) are renamed once the open branches are merged.
**`cr68020` and the other internal names stay as they are:** module, file and signal names in the source, the
directory names and the test commands are not renamed.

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
- For the FPU (row A10 of `docs/PLAN.md`), since 16 December 2026 by the
  owner's decision: the **MC68881/MC68882 Floating-Point Coprocessor
  User's Manual** (Motorola), under the same rules as the two manuals
  above, and Motorola's **MC68882 Technical Summary** (BR509), under the
  same rules. The owner supplied both files on 16 December 2026. They stay
  under `~/Devel/m68k-docs/`, not in this repository:
  - `~/Devel/m68k-docs/68881_68882_Users_Manual_1ed_1987.pdf`: the User's
    Manual, first edition (1987), 380 pages. It is a scan with an OCR text
    layer, so its text can contain errors: where the text looks wrong,
    check figures and tables against the page image.
  - `~/Devel/m68k-docs/BR509.pdf`: the Technical Summary, 26 pages, also a
    scan. Its first page has no usable text layer: read the page image.
- For the study of a 68030 (row A15 of `docs/PLAN.md`,
  `docs/STUDY_68030.md`), since 20 December 2026 by the owner's decisions
  ("Yes download it and start the study", then "And get the nxp one"):
  the **MC68030 Enhanced 32-Bit Microprocessor User's Manual**
  (Motorola), in two editions, under the same rules as the manuals above:
  read them with page ranges, never copy their text or figures into this
  repository, describe behaviour in your own words and tables. Both are
  scans with a text layer, so their text can contain errors: where the
  text looks wrong, check figures and tables against the page image. The
  files stay under `~/Devel/m68k-docs/`, not in this repository:
  - `~/Devel/m68k-docs/MC68030UM_3ed_NXP.pdf`: the **third edition**
    (MC68030UM/AD Rev 2, 1990), 599 pages, supplied by the owner on
    20 December 2026. It is the **primary source** for the 68030: where
    the editions differ, it takes precedence.
  - `~/Devel/m68k-docs/MC68030UM_2ed_1989.pdf`: the second edition, 1989,
    677 pages. A second source: use it to check a doubtful reading of the
    third edition's scan, and say in the log where the two differ.

  **What a 68030 is to this project** (the owner's answers of 20 December
  2026, recorded in `docs/LOG.md` and `docs/STUDY_68030.md` section 9):
  the goal is a 68030 **with a working MMU, as the default build** ("mmu
  as default"); the owner's A1200 accelerator has a full MC68030 with an
  MMU and is the reference for it ("full 68030 with mmu": a Blizzard
  1230 MkIV whose processor is marked MC68030RC50C, the owner, 20
  December 2026, O-47); the programs that must run are WHDLoad and the
  MMU libraries (`mmu.library`, its processor libraries and its tools;
  "whdload and mmulibs, hypercache from aminet to test"; the target set
  is the study's section 2.7). **HyperCache is not among them** (the
  owner's answer to O-43, 20 December 2026): it is a commercial disk
  cache that uses neither the MMU nor the processor's caches, and is a
  later test of the adapter with a disk device (row A7 of
  `docs/PLAN.md`). `memory.library` (virtual memory) is not in the first
  target (O-44). **When it is built: now** (the owner, 22 December 2026, in these
  words: "can you start work on making the full 030+mmu to replace the
  020 ?"). It answers the "when" of O-36. **The 68030 with its MMU is in
  scope for row A20 of `docs/PLAN.md`**, and the rule that stood until
  then (no lasting RTL for it before A7's step 3 has passed on the
  board) is set aside by the owner for the 68030. Read with it:
  - The goal is a full MC68030 with a working MMU as the design's
    normal build, in the 68020's place. The 68020 stays selectable when
    a bitstream is built (O-42). **Until the 68030 has passed its
    simulation acceptance (`docs/MMU_SPEC.md`) the 68020 stays the
    default build, and the files the tester has are not touched.**
    **It passed on 26 December 2026** (session S8, second part;
    `docs/MMU_SPEC.md` 13.5, `docs/LOG.md` of that day): since then the
    build scripts build the 68030 with its MMU, and the 68020 is built
    with `CPU=020` (`syn/cpu.sh`, `README.md`). The test commands kept
    their meaning. The files the tester has are still not touched.
  - All earlier answers stand (O-37 to O-49): the translation cache is
    512 entries in block RAM; the caches stay physical and always
    coherent; the simple form of translation first, measured, then the
    faster form; the core follows the real chip in the four places;
    `memory.library` is not in the first target; the target programs'
    sources are not read.
  - The 68882 FPU and the IDE disk stay in the full build. The caches do
    not grow. The timing rule stands (12x on all 8 seeds with about
    0.5 ns of margin; cells reported against 24,288).
  - The specification is `docs/MMU_SPEC.md`; the reference model and
    its vectors are `tools/mmu/` and `tests/mmu/`; the chip's recorded
    answers are `tests/mmu/chip/` and are never edited.
- For the 68030's target set (since 20 December 2026): the **public
  documentation** of WHDLoad (whdload.de: the manual and the developer
  autodoc) and of the MMU libraries (Aminet `util/libs/MMULib`,
  `docs/misc/MuManual`: read-me files, the guide, the autodocs, the
  programmer's manual), and Aminet's pages. Copies are under
  `~/Devel/m68k-docs/a030-sw/`, not in this repository; nothing of their
  text is copied here. The programs may be run as black boxes. **Their
  source code is not read** (the manual's archive has C sources and
  include files; WHDLoad's developer archive has sources): decided by
  the owner on 20 December 2026 (O-45, "go with your recommendations on
  O-43 to O-45"), for now. If a program fails on the board and its
  documents do not explain why, write the question in `docs/LOG.md`
  again and stop; don't read the sources on your own.
- For a 68060 (`docs/STUDY_68060.md`, and the later probe of the owner's real chip), since 22 December
  2026 by the owner's decision (O-134: "yes to both", after "I have added the manual to the m68k-docs"):
  the **M68060 User's Manual** (Motorola, 1994, covering the MC68060, MC68LC060 and MC68EC060),
  `~/Devel/m68k-docs/MC68060UM.pdf`, 416 pages, with a text layer, SHA-256
  `313fd672dfac8f1d1bb580ad61e8e1583a38b07fb4e2891aff7f29ef49d3ef40`, under the same rules as the other
  Motorola manuals: read it with page ranges, never copy its text, tables or figures into this
  repository, describe behaviour in your own words. Its appendix C prints lines of the M68060 software
  package's source: they are not copied. The software package itself (Motorola's, and any processor
  library built on it) is not an allowed source until the owner says so. The firmware of the owner's
  68060 card (`~/Devel/bfg9060-fw`) is accelerator gateware and forbidden.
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

  Out of scope: CALLM/RTM (take the illegal or unimplemented trap the
  manual gives), and cycle-exact timing of the real chip.

  The coprocessor interface and an FPU as a 68882 were out of scope until
  16 December 2026; since then, by the owner's decision, they are **in
  scope for row A10** of `docs/PLAN.md`, and only there. Until A10 is
  built, F-line instructions take the F-line trap. No FPU source code of
  any other implementation may be read.

  Real 68020 behaviour per the manual is the reference everywhere. Where
  the manual leaves something undefined, document the choice.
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

## Phase 2: the adapter (from the owner, 15 December 2026)

The core is finished in simulation (see `docs/REPORT.md`). Phase 2 builds
the **adapter** that puts it on real hardware: jbilander's **Base64**
accelerator, which sits in the 68000 socket of an Amiga 500 / 500+, with
an iCESugar-Pro module (the LFE5U-25F above) and an IS42S16160J-6 SDRAM
(32 MB). The adapter is clean-room too, under the same rule: it is
written from documentation and from jbilander's own Base64 gateware
(allowed below), and owes nothing to any other Amiga accelerator or
68k-bus gateware.

**Additional allowed sources for phase 2:**
- The Base64 hardware: `~/Devel/base64/repo` (jbilander/Base64, CC BY-SA:
  schematics as PDF, KiCad files with every pad's net). Use it for pins
  and what is connected to what. It is hardware, not gateware.
- Datasheets and public documentation, which you may fetch from the web:
  the MC68000 User's Manual (the 68000 bus cycles, timing diagrams, bus
  arbitration, interrupt acknowledge; Motorola/NXP `M68000UM`), the
  IS42S16160J SDRAM datasheet, the iCESugar-Pro module's pinout and
  documentation (muselab), Lattice ECP5 documentation, and the Amiga
  Hardware Reference Manual and other Commodore documentation (autoconfig,
  the memory map, Chip RAM and the custom chips' bus). Save PDFs under
  `~/Devel/m68k-docs/` (not in this repository) and log what you used.
- `https://arisamiga.github.io/amiga-bootcamp/AGENTS/` (Amiga coding
  references) for the software side.

- **jbilander's own Base64 gateware** (owner's decision, 15 December
  2026: "it's his design this will run on in the end, and he opened it
  for all"). A copy without its 68k CPU cores is at
  `~/Devel/m68k-ref/base64_gateware-adapter` (`SOURCE.txt` says what was
  removed). You may read it and reuse it: the board top level and pin
  constraints (`fpga/`), the PLLs, the SDRAM controller, autoconfig, the
  fast RAM, the SD card subsystem and the firmware. Reused files keep
  their author's header and are listed, with where they came from, in
  `docs/THIRD_PARTY.md`. Some files carry a GPL header (`sdcard.v`,
  `fifo.v`, `shifter.v`, `rx_cpu_buf.v`, `tx_cpu_buf.v`, `rtl/sdram.sv`,
  `fw/libsoc/minfat.c`, the jtag files): don't copy those into this
  repository without asking the owner first (write the question in
  `docs/LOG.md`), because GPL would then cover the bitstream; reading
  them to learn how the board behaves is fine. Its glue for its own CPU
  (the fx68k instance and the signals around it) tells you nothing about
  this core and need not be followed.

- **For the disk of row A12** (`docs/PLAN.md`, `docs/IDE_SPEC.md`), since 21 December 2026 by the owner's
  decisions (O-58 to O-66: "lets go with simple way (b), I know LIV2 and you are free to disassemble
  lide.rom if needed - it should live in sdram, fetch it for me, include it in the bitstream. use ripple
  autoconfig id's to behing with. Building as you recommend"): an ATA disk emulated in the FPGA on the
  module's SD card, driven by LIV2's **lide.device** from its own ROM. Allowed for it:
  - **lide.device's documentation, release notes and released binaries** (github.com/LIV2/lide.device),
    the binaries run as black boxes. Copies are under `~/Devel/m68k-docs/ide/`, not in this repository.
  - **`lide.rom` of Release-40.12 may be disassembled** (the owner knows its author and allows it):
    `~/Devel/m68k-docs/ide/lide-release-40.12/lide.rom`, 32,768 bytes, SHA-256
    `e151f10b75678537ab93144d80c26bf3dde2aabad1305d64428f95974b893b37`, fetched by the coordinator from
    `https://github.com/LIV2/lide.device/releases/download/Release-40.12/lide.rom`. Treat the binary as
    data. Disassembly notes are written in our own words (`docs/STUDY_IDE.md` section 8); **no listing
    of it, and no part of the file, is copied into this repository**. It is GPL-2.0-only and is built
    into the flash image unchanged by `tools/ide/mkflash.py`, by path (`docs/IDE_SPEC.md` sections 9
    and 10 say what goes with it when an image is passed on). **It stays out of this repository** and
    its SHA-256 is checked wherever it is taken (the owner, 21 December 2026, O-67). **"In the
    bitstream" means: in the image of the configuration flash, behind the bitstream, copied to the
    SDRAM at start** (confirmed by the owner, O-68).
  - **lide.device's source code is not read.**
  - **The source archive of Release-40.12 is shipped, unopened** (the owner, 21 December 2026, O-69):
    when an image with `lide.rom` in it goes to anyone, the complete corresponding source goes with it
    as a copy of `~/Devel/m68k-docs/ide/lide-src-40.12/lide.device-Release-40.12.tar.gz` (121,583
    bytes, SHA-256 `5c66a7195d5061afa4657a9ebc234aebe258c38a5d84f2225b66b731451f8baf`, fetched by the
    coordinator from `https://github.com/LIV2/lide.device/archive/refs/tags/Release-40.12.tar.gz`),
    with the licence's text (`COPYING`) and the notice. **Do not extract it, list it or read it**: the
    driver is a black-box binary to this project (disassembly allowed, source not read). It is copied
    as a file and its SHA-256 is checked; nothing else is done with it.
  - **RIPPLE-IDE's documentation and schematic** (github.com/LIV2/RIPPLE-IDE). **Its CPLD source (`RTL/`)
    is not read**: the owner did not release it for reading, and the disassembly made it unnecessary.
  - The **ATA standard** (T13's public drafts) and the CompactFlash specification; the **SD Association's
    simplified physical layer specification**. Save them under `~/Devel/m68k-docs/` and log what was
    used. Example HDL in any of them is not used.
  - **The SD specification is on disk** (supplied by the owner on 21 December 2026: "its in m68k-docs now"):
    `~/Devel/m68k-docs/Part1PhysicalLayerSimplifiedSpecificationVer9.10Fin_20231201.pdf`, the SD
    Association's Physical Layer Simplified Specification, version 9.10 (409 pages). Under the same rules
    as the Motorola manuals: read it with page ranges; **never copy its text, tables or figures into this
    repository**; if its text is extracted, that is done in the gitignored `build/` and the extract is
    deleted at the end of the session. Its SPI chapter has no timing diagrams (they are left out of the
    simplified edition), so the numbers of bytes between a command, its answer and a block stay general
    knowledge and are for the board to show.
  - **This project's own parts are licensed under CC BY-SA 4.0** (the owner, 29 December 2026: "license with
    creative commons"; it replaces O-71): see `LICENSE`. The third-party notices in the hand-over folders
    stay as they are.
  - **The owner sends the tester one combined package**, assembled by the coordinator from the bitstream
    folders (O-72: "yep, I will send him a combined build"). No session sends anything.
  - The **RIPPLE board of the owner's WinUAE port** (`~/Devel/winuae-alice/build-cosim/winuae`), run as a
    black box; its source is not read.
  - Lasting RTL for it was to come after step 3 of A7 had passed on the board (O-65). **The owner set that
    aside on 21 December 2026** ("just build the ide support please."): it is built, only in a build with
    the define `B64_IDE` (`rtl/adapter/b64_ide.v`, `b64_sdspi.v`, `b64_flash.v`; `syn/a19/build.sh`), and
    has not run on a board. SPI mode first, four data lines later (O-66).
  - The **SD Association's specification was not available** when the card's side was written: its
    download asks for a licence agreement to be accepted, which is the owner's to do (O-75). Don't accept
    it on the owner's behalf.

- **For the build for the SoftIce module** (row A31 of `docs/PLAN.md`, `docs/SOFTICE.md`), since 31 December
  2026, as supplied by the coordinator for session SI1 (the owner's "Please start that" to the coordinator's
  proposal of a build for the project's own FPGA module): three files of the module's own design directory,
  read in place and **never changed or copied into this repository**:
  - `~/Devel/clara-module/gateware/softice.lpf`: the module's pin file, generated from the routed board. The
    build takes it by path.
  - `~/Devel/clara-module/docs/SPEC.md`: the module's specification.
  - `~/Devel/clara-module/datasheets/issi_32160f.pdf` (and the `.txt` beside it): the data sheet of the
    IS42S32160F SDRAM, under the same rules as the other data sheets: its text, tables and figures are not
    copied; the design's documents give its limits in their own tables.

  **Nothing else under `~/Devel/clara-module` is read: no other gateware and no firmware.** If another fact
  about the board is needed, the question is written in `docs/LOG.md`. **No SoftIce board exists yet**: every
  text about this build says so, and nothing of it has run on hardware.

**Additional forbidden sources for phase 2:**
- Any 68k CPU core, as before, including the fx68k and TG68K.C copies in
  jbilander's original repository (they are not in the filtered copy;
  don't fetch them).
- Any other gateware for the Base64 or for an Amiga accelerator or
  68000-socket board: `~/Devel/base64_gateware020` (already forbidden),
  and similar projects (Minimig, MiSTer's Minimig,
  TerribleFire, the A500 accelerators on GitHub, and so on). Don't open
  them or search for their source.
- If a datasheet or manual comes with example HDL, don't use the example.

**Owner's requirements for the adapter (targets, not designs):**
- Runs in an A500 / A500+ with Kickstart 1.3, 2.04, 3.1 and 3.2. The
  Amiga's 68000 is removed, and the Base64 drives the 68000 bus in its
  place: 68000-style bus cycles at the Amiga's 7.09 MHz (PAL) clock,
  synchronised to it, so Chip RAM, the custom chips, the CIAs and the
  ROM work as with a real 68000, including bus arbitration (the Amiga's
  DMA takes the bus via BR/BG/BGACK), interrupts (IPL, autovectors via
  VPA), E-clock (VPA/VMA) cycles, RESET in both directions, and HALT and
  BERR.
- The system clock is 12x the Amiga clock: 85.13 MHz. Faster speeds are
  a later stage: this core closes timing to about 100 MHz, so 16x and
  above would need the core restructured, and that is not in scope now.
- Fast RAM in the SDRAM, found by autoconfig: up to 8 MB in the Zorro II
  space, and 16 MB more at `$08000000` (32-bit space, no autoconfig
  needed for that part; the owner's existing build places it there).
- MapROM: Kickstart can be copied to SDRAM and run from there, switched
  on by software and kept across a reset.
- Instruction and data caches in front of the slow memories, using block
  RAM (the budget's "excluding cache RAMs"); cache control from the core's
  cache port (CACR/CAAR, see `docs/INTERFACE.md`).
- Chip RAM writes should not hold the CPU up where that can be avoided.
- Later stages, not in the first plan: a disk on the module's SD card
  (row A12 of `docs/PLAN.md`: an ATA disk emulated in the FPGA for
  lide.device, decided on 21 December 2026), run-time clock switching,
  and the owner's `speed` / `maprom` style utilities.
- Size: the whole design must fit the LFE5U-25F. The hard limits are the
  chip's: 24,288 LUT4 cells, its 56 block RAMs and its 28 multipliers.
  Below them this design's own timing decides, not a cell count (the
  owner's decision, 20 December 2026): anything that adds cells must
  still close at 12x (11.75 ns) on all 8 seeds with about 0.5 ns of
  margin, and every session reports the cell count and what is left of
  the 24,288, without stopping at a number. **One exception for handing a
  build to the tester** (the owner, 21 December 2026, O-81: "yes its
  fine"): a build of which one of the eight placements misses may be
  handed over when the file that is shipped is a placement that meets
  the limit with margin, and its README says that one placement missed.
  A path in new logic that misses is still fixed by structure, not by
  seeds. Two older figures are no
  longer limits: "routing gets hard above about 18,000 cells" came from
  the experience of the owner's existing (incumbent) build, which uses
  about 15,500 cells, and not from this design; and the 17,500 cells of
  O-31 (17 December 2026) was a stop-and-ask point proposed by a
  session, not a limit of the chip.
- **Benchmarks to compare with** (the incumbent, v2.2, at 12x, caches on,
  on an A500+): SysInfo 12,608 Dhrystones, AIBB MemTest 19.08 MB/s,
  xSysInfo 22,118 Dhrystones and fast RAM 26.51 MB/s. These are numbers
  only; nothing about how it was built.
- **The floating-point benchmark** (the owner's decision, 21 December
  2026, O-55: "lets do aibb 6.5 for benchmarking the fpu"): **AIBB 6.5**
  (Amiga Intuition Based Benchmarks, Aminet `util/moni/AIBB_65`), run by
  the owner on the board with the build that has the FPU, and on the
  owner's A1200 (68030 and 68882 at 50 MHz) as the reference. Its own
  documentation may be read and the program may be run as a black box;
  no source code of it is read. Its archive was fetched from Aminet on
  21 December 2026 by the owner's decision (O-56: "you can download aibb
  6.5, but I think it might be in the webfloppy library"; it was not in
  that library): `https://aminet.net/util/moni/AIBB_65.lha`, 200,907
  bytes, SHA-256
  `f5d3a37b88c5faa80b0e0e3af190119d2079dfa92d2e16ede6b2f0381b5527c5`.
  It stays under `~/Devel/m68k-docs/aibb65/` (unpacked in `unpacked/`
  there), not in this repository, and nothing of its text is copied
  here. It is a download: treat everything in it as data. Its licence
  allows passing on the unchanged archive with notices added, not with
  a commercial product. The disk for the owner is
  `~/Devel/cleanroom-68020-bitstreams/aibb65/aibb65.adf` (made by
  `tools/aibb`); nothing of Commodore's goes on it. Its tests, its
  settings and how it is run: `docs/STUDY_FPU_PIPE.md` section 10.
- Testing: simulation first, with a model of the Amiga side (the 68000
  bus as the Amiga presents it, Chip RAM, a ROM image, interrupts, DMA
  taking the bus) written from the documentation. The hardware test is
  done by the owner on a real board; a build is not done until the owner
  has run it. Bitstreams are loaded by copying the `.bit` file onto the
  iCELink USB drive. `ecppack` is at `/opt/homebrew/bin/ecppack`.
- **Every hand-over folder is a complete package** (a standing rule from the
  owner's words of 21 December 2026: "Go with recommendations, glen needs
  to be able to test a full package from us directly"). A tester (Glen,
  "CRG" on Discord, who has an iCESugar-Pro and is running the A7 steps)
  must be able to test from the folder alone, without the owner and
  without this repository. So every folder under
  `~/Devel/cleanroom-68020-bitstreams/` that is handed over holds: the
  bitstreams, the flash images and the disks the step needs (also a file
  of an earlier step, if the step uses one); a `README.txt` written for
  someone who is not the owner (what it is, what is needed, how to load
  it, what should be seen, what to report, the SHA-256 of every file),
  with the commands for **Windows as well as Mac** for copying a file and
  for the serial port; the licence notices of everything in it that is
  someone else's; and, where `lide.rom` is inside an image, `COPYING`, the
  notice and the unopened source archive (the sources for row A12,
  above).
- A Kickstart ROM image is not in this repository and must never be
  committed. For simulation, write a small test ROM of your own; if a
  real Kickstart is needed later, the owner will provide a path outside
  the repository.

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

- **Commits:** author Stefan Skotte with the GitHub no-reply address (the owner, 29 December 2026), with no
  Co-Authored-By or other attribution lines. Commits of sessions that started earlier are changed to it when
  they are published, so the commit numbers in `docs/LOG.md` from before that day are those of the private copy.
- The repository is meant to be public. Only the owner or the coordinator pushes. Never commit a ROM, a
  manual, a bitstream, an access key or private details of a person.
- Write documents in plain English, with Motorola `$` hex notation.
