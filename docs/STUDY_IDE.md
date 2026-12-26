# Carol68k: study: an IDE controller for lide.device (row A19)

21 December 2026. Documents only: no RTL, nothing built, nothing run on the board. The owner's words: "I'm curious
if we can add ide controller to this somehow ?" and, on the driver, "preferably using lide.device by LIV2".

**Since this study was written** (the same day): the owner has answered O-58 to O-66 (section 7), `lide.rom`
has been disassembled with the owner's leave and the three unknowns of section 1.7 are settled (section 8), and
the board is specified in `docs/IDE_SPEC.md` with a reference model in `tb/ide/`. Sections 1 to 6 stand as they
were written, as the record of what was known before; where section 8 corrects them it says so.

**The answer in short.** Yes. lide.device needs very little from the hardware: one Zorro II board with a ROM and eight
task-file registers, no interrupt. Two ways lead to a disk:

| | (a) a real IDE or CompactFlash port | (b) an ATA disk emulated in the FPGA, the module's SD card behind it |
|---|---|---|
| Hardware | **A new carrier board.** The FPGA has the pins (24 to 26 needed, 33 free on the connector), but Rev C routes none of them anywhere | **None.** The SD socket's six pins are already in the pin file |
| Cells (estimated, not synthesised) | 300 to 550 | about 1,200 (900 to 1,550) with the card in SPI mode; about 1,700 in 4-bit mode |
| Block RAMs | 0 | 1 (the sector buffer) |
| Speed the Amiga sees (calculated) | 3.3 MB/s at PIO mode 0, 8 at mode 2, 15 at mode 4; the drive decides | about 2.5 MB/s in SPI mode at 21 MHz; about 10 in 4-bit mode; 15 to 20 in 4-bit high-speed mode |
| CD-ROM and other ATAPI drives | yes | no |
| Timing risk at 12x | low | low for the logic; medium for the build with the FPU as a whole (it gets fuller) |

**Recommended: (b), with the card in SPI mode first**, the ROM held in the SDRAM and loaded at power-up from the
module's configuration flash, the SD interface written new for this project (which also answers O-3). Not before
step 3 of A7 has passed on the board. Two things must be found out before any RTL, and the documentation does not
give them: how the ROM and the IDE registers share the board's addresses, and whether the driver checks the board's
autoconfig numbers (section 1.7). The licence of `lide.rom` (GPL-2.0-only) is a decision for the owner (section 4).

How each statement below is known is marked: **[R]** lide.device's README, **[N]** its release notes, **[D]** its
`DEVELOPING.md`, **[S]** RIPPLE-IDE's schematic, **[H]** the first bytes and the fill of `lide.rom` (not its code),
**[E]** a black-box run in the owner's WinUAE port, **[G]** general knowledge of ATA and SD cards, not checked
against a document in this session. lide.device's source code was not read, and neither was RIPPLE's CPLD source.

## 1. What lide.device expects from the hardware

### 1.1 The driver

lide.device is an open-source IDE driver for the Amiga by Matt Harlum (LIV2), GPL-2.0-only. Release 40.12
(18 July 2026) is the latest release; 40.13 is a preview. It starts from a ROM on the board at boot (autoboot),
works with Kickstart 1.3 and later, handles ATA disks and ATAPI drives, drives over 4 GB (TD64, NSD, SCSI direct;
LBA48 since 40.5) and mounts partitions from the disk's Rigid Disk Block [R, N]. Its main builds are compiled for a
plain 68000 [D], so nothing in it needs more than this core has.

The release's files that matter here [N, the release's list of files]:

| File | Size | What |
|---|---|---|
| `lide.rom` | 32,768 bytes | The ROM for the boards CIDER, RIPPLE and RIDE. The one this study is about |
| `lide-atbus.rom` | 32,768 | The ROM for AT-Bus 2008 boards and a family of accelerators. Not of interest |
| `cdfs.rom` (40.12), `odfs.rom` (40.13) | 31,812, 31,488 | A CD file system for a second ROM bank. Optional |
| `lide-update.lha`, `lide-update-40.12.adf` | 141,850, 901,120 | The update disk: `lideflash`, `lidetool`, the plain device file |
| `AIDE-lide.device` | 25,096 | The driver as a file, for a board without a ROM |

### 1.2 The board, as its README describes it [R]

A reference design is named: RIPPLE-IDE, a Zorro II card with a small CPLD, an 8-bit flash, three bus buffers and two
40-pin connectors. In our words:

- An **autoconfig board** in the Zorro II I/O space.
- **The command block** (the ATA chip select the README calls IDECS1) at **offset `$1000`**; **the control block**
  (IDECS2) at **offset `$2000`**.
- **IDE address lines A0, A1, A2 on the processor's A9, A10, A11.** Each register so fills 512 bytes of addresses.
  The purpose: a `MOVEM` or a run of long word moves reads successive addresses, and every one of them must be the
  data register.
- **No interrupt.** The driver polls.
- **The data bytes are swapped**: the drive's D7 to D0 are on the Amiga's D15 to D8 and its D15 to D8 on D7 to D0
  [R, S]. An 8-bit register is therefore a byte at the even address, and the first byte of a sector lands in the
  first byte of memory with no swap by software.
- **D15 and D14 have 10 k pull-ups**, so that a status read with no drive connected shows both BSY and DRDY set, which
  no drive does: the driver takes that as "nothing there".
- Buffered. Optional: 128 KB instead of 64 KB, so that a second ROM bank can hold a CD file system; optional: logic
  to program the flash from the Amiga.
- **A second channel** is possible: its command block at `$2000`, where the first channel's control block would be,
  and then neither channel has a control block (both IDECS2 lines are held high). So **the driver can work without
  the control block**: no alternate status, no device control register, no software reset through it.

### 1.3 The register map

Offsets from the board's base. Bytes are read and written at the even address (D15 to D8). [R, S; the registers'
names and order are the ATA standard's, G]

| Offset | Read | Write |
|---|---|---|
| `$1000` - `$11FF` | Data, 16 bits | Data, 16 bits |
| `$1200` | Error | Features |
| `$1400` | Sector count | Sector count |
| `$1600` | LBA 7 to 0 (sector number) | the same |
| `$1800` | LBA 15 to 8 (cylinder low) | the same |
| `$1A00` | LBA 23 to 16 (cylinder high) | the same |
| `$1C00` | Device and head (LBA 27 to 24, the LBA bit, the drive select bit) | the same |
| `$1E00` | Status | Command |
| `$2C00` | Alternate status | Device control |
| `$2000` - `$2FFF`, if a second channel | the second channel's command block, laid out as `$1000` - `$1FFF` | |

A long word access to the data register is two word transfers, the upper word first. On a 68020 the driver chooses
a loop of long word moves by itself (since 40.4; before that a word loop was chosen for the 68020 and 68030, and
dropped) [N]; on a 68000 it uses `MOVEM`. `lidetool` can force a method [R].

### 1.4 The ROM, and how the driver is found and started

From the file itself, its first bytes and where its fill lies [H], and from the schematic [S]:

| File offset | Length | What |
|---|---|---|
| 0 | 4 | The ASCII letters `LIV2` |
| 4 | 2,000 | A boot image (DiagArea) of **1,000 bytes stored as nibbles**: each file byte holds one nibble in its upper half, the lower half is `$F`. Its header: read by nibbles, called at configuration time (`$10`); flags 0; size `$03E8`; configuration routine at `$000E`; boot routine at `$0050`; name at `$01C8` |
| 2,004 | 2,092 | Fill (`$FF`) |
| 4,096 | 25,236 | The driver (the device file alone is 25,096 bytes, so it is not compressed in this build) |
| 29,332 | 3,432 | Fill (`$FF`) |
| 32,764 | 4 | Four bytes that are not fill (not looked into) |

27,244 of the 32,768 bytes are in use. SHA-256 of the file as fetched:
`e151f10b75678537ab93144d80c26bf3dde2aabad1305d64428f95974b893b37`.

- On RIPPLE the flash is 8 bits wide, on the buffered D15 to D8, with its address lines on A1 to A15 and two bank
  lines from the CPLD above them [S]. So **file byte k is read at board offset 2k, on D15 to D8**, and one bank of
  32 KB fills the board's 64 KB.
- The boot image therefore starts at board offset 8, and the board's boot vector register must read **`$0008`**. The
  emulator's RIPPLE has exactly that [E].
- The image is read by nibbles because Kickstart 1.3 reads a boot image by nibbles or by words only
  (`docs/ADAPTER_SPEC.md` 9.2 found the same for this project's own boot ROM).
- What happens next is the usual sequence (specification 9.2): expansion.library copies the 1,000 bytes to RAM and
  calls the configuration routine with the board's base in A0. That routine is a loader: it must fetch the 25 KB
  driver from the board, relocate it and start it; later the boot routine is called. **This part is inferred** from
  the layout, from the names of the README's third-party notice (a relocation routine, a mounter, a decompressor) and
  from the run in the emulator; it was not read anywhere.
- **Open (section 1.7, point 1):** the driver's bytes at file offsets `$1000` to `$17FF` would be read at board
  offsets `$2000` to `$2FFF`, where the control block (or the second channel) is. The ROM and the IDE registers
  cannot both answer there. The CPLD must switch between them, and the documentation does not say how.

### 1.5 Autoconfig numbers

Not in any document read. From the emulator's model of a RIPPLE [E], which is its author's reading of the board and
not the board itself:

| | Value |
|---|---|
| Type byte | `$D2`: Zorro II, boot vector valid, 128 KB |
| Product | 7 |
| Manufacturer | 5194 (`$144A`), the number this project's two boards also carry (specification 9) |
| Serial number | 1 |
| Boot vector | `$0008` |

Kickstart 3.1 placed it at `$EA0000`. The 128 KB is the README's optional second bank; 64 KB (`$D1`) should do when
no CD file system is wanted, and 40.13 loads the CD file system only when needed [N]. Whether the driver **checks**
these numbers is open (section 1.7, point 2). The release notes show that it does know boards by their numbers:
"dual-channel mode is forced for RIPPLE", transfer methods can be chosen by autoconfig number, and the AT-Bus ROM
rewrites its board's number so that another driver leaves it alone [N].

### 1.6 Timing and polling

- **PIO only, and no mode is set.** Only the build for one family of accelerators asks the drive for PIO mode 3 or 4
  [R]. On every other board the drive stays in its power-on mode and the hardware's cycle is what it is: on a
  Zorro II card a 68000 bus cycle of 7.09 MHz (564 ns without waits). RIPPLE does not connect IORDY or the
  interrupt line to its CPLD [S].
- **Polled, with timeouts** [N]: after a command the driver waits before the first status read (added in 40.4 "for
  fast accelerators": a real drive needs 400 ns to raise BSY); it checks BSY and DRDY before DRQ; it waits for DRDY
  after selecting a drive; it writes the device register only after BSY has cleared; the wait for BSY at start-up is
  up to 10 s, in steps of 1 ms (40.1); IDENTIFY's wait for DRQ is cut short when the drive reports an error.
- **Blocks of sectors.** The driver sets the drive's multiple-sector mode: in the emulator it set 128 sectors on a
  drive that offered 128 [E], and `DEVELOPING.md` speaks of the sectors per "DRQ block" [D]. So READ MULTIPLE and
  WRITE MULTIPLE are used when the drive offers them.
- **Commands seen or implied**: IDENTIFY DEVICE; SET MULTIPLE MODE [E]; reads and writes by LBA with 28 and 48 bits,
  and by cylinder, head and sector for old drives [N]; the ATAPI identify and packet commands for drives that sign
  as ATAPI [R]; any command a tool sends through SCSI pass-through [R]. During a boot from an empty disk the
  emulator logged no SET FEATURES, no INITIALIZE DEVICE PARAMETERS, no RECALIBRATE and no unknown command [E].
  **The exact list of opcodes is open** (section 1.7, point 3).
- **No drive.** With the pull-ups the driver sees a floating bus [R]. It does not look for a second drive when the
  first is missing (2023), but supports a second drive alone since 40.7 [N]. In the emulator, without a drive, the
  boot screen was reached within 10 s, as with a drive [E]; on real hardware this is not measured.

### 1.7 What the documentation leaves open

| # | Open | How it can be answered |
|---|---|---|
| 1 | **How ROM and registers share the addresses** (a switch at the first write, a register, a bank line?), and what else the CPLD offers (the bank register, flash programming) | (i) A short probe program run on the emulator's RIPPLE; (ii) a trace of every access `lide.rom` makes to our own board in simulation (the loader shows what it reads and writes before it touches a register); (iii) RIPPLE's CPLD source, three files, GPL-2.0-only: **not read, question O-59** |
| 2 | **Whether the driver checks manufacturer and product**, and what it does differently for product 7 | Run the ROM on our simulated board with other numbers; or present RIPPLE's numbers and not ask |
| 3 | **The exact commands**, and the IDENTIFY words the driver reads | The emulator logs some; our own emulated disk can count and report every opcode it does not know on the debug channel; the ATA standard says what a disk must answer to the mandatory ones |
| 4 | **Whether any wait in the driver is a counted loop** that a fast processor shortens | An emulated disk raises BSY in the clock of the command write, so nothing there can be too early; for a real drive (way (a)) it matters and is tested on the board |
| 5 | **A long word read of the data register** by this adapter must give two different words; the autoconfig registers today give `$FFFF` as the second word | A design rule for the new board, with a test |

**The run in the emulator** [E]: the owner's WinUAE port (`~/Devel/winuae-alice/build-cosim/winuae`) offers a
RIPPLE board among its expansion boards. `lide.rom` 40.12 was run on it as a black box: a 68020, Kickstart 3.1 by
path, a 16 MB empty disk file on the board's first channel, 1,200 frames; and again without a disk, and for 500
frames. Result: the board is listed with the numbers of section 1.5, the driver starts and sets the multiple mode,
and Kickstart reaches its "insert disk" screen (the disk is empty, so nothing boots). The emulator's source was not
read. FS-UAE 3.1.66, also on this machine, was not tried.

## 2. Two ways to put a disk behind it

Both need the same front: a third autoconfig board in the chain (`b64_zorro.v` has two), its ROM (section 3), and
the task-file addresses answered on the data port only, never from the caches and never twice for one access of the
core (a read of the data register has a side effect).

### 2.1 (a) A real IDE or CompactFlash port

**Pins.** 16 data, 3 address, 2 chip selects, read strobe, write strobe, reset: **24**. With IORDY (needed by the
standard for PIO modes 3 and 4) and a drive-activity input: **26**. The interrupt line is not needed.

**Does Rev C have them free?** The FPGA has: of the module's pads on the SODIMM connector, **38 are not connected
to anything on the carrier** (read from `Base64.kicad_pcb`: nets with one pad). 33 are plain I/O (29 on the left
side, banks 6 and 7; PT4A, PT24B, PT33B on the top), 5 are configuration pins of bank 8 (PB4A, PB4B, PB6A, PB6B,
PB13A) better left alone. **But the carrier has no place to reach them:** its only parts with pins are the 68000
header, the SODIMM socket and the three-pin header J2 (the autoconfig chain). The free pads end at the socket's
0.6 mm contacts.

**So (a) means a new carrier revision** (the board is jbilander's, CC BY-SA: a changed board is shared alike):

- a 40-pin or 44-pin header, or a CompactFlash socket, and tracks to 24 to 26 of the free pads;
- for a 5 V drive, three more bus switches of the kind the board already uses (SN74CBTD3861, ten channels each), since
  the FPGA's pins do not stand 5 V (specification 2.4). A CompactFlash card fed with 3.3 V needs none;
- the 10 k pull-ups on the drive's D7 and D6, series resistors on the strobes and selects as RIPPLE has [S];
- room: the board sits in the 68000 socket under the keyboard, and an A500 has no drive bay, so a card or a
  disk-on-module on a short cable.

A small add-on board without a new carrier is not possible: nothing brings the free pins out. (The SD socket's six
pins are the only spare signals that leave the module, and they are way (b).)

**In the FPGA:** the board's front, a cycle generator for the strobes (set-up, pulse, recovery, IORDY), the pins'
registers. **300 to 550 cells** estimated with the ROM loader, no block RAM, no multiplier.

**Timing at 12x:** low risk. The strobes are slow, every pin has a register, and the core is held for the cycle as
it is for the control board today.

**Speed the Amiga sees.** The driver does not set a mode, so the FPGA's cycle must suit the drive's power-on mode;
the IDENTIFY data passing through tells the FPGA which modes the drive has, or a register on the control board
chooses. Per word: PIO mode 0, 600 ns (52 system clocks), **3.3 MB/s**; mode 2, 240 ns (21 clocks), **8.1 MB/s**;
mode 4 with IORDY, 120 ns (11 clocks), **15.5 MB/s**. The drive or card is usually slower than mode 4's limit.

**In simulation:** a model of an ATA disk written from the ATA standard (task file, the mandatory commands, PIO
timing rules as checks), the test ROM driving the registers, a random test against a disk image.

**ATAPI works** (CD-ROM, with the CD file system from a second ROM bank or from disk). Two drives work.

### 2.2 (b) An ATA disk emulated in the FPGA, the SD card behind it

The FPGA is the disk. To lide.device it is one ATA disk as the first drive of the first channel; the second drive
and the second channel read as a floating bus (`$FF`).

**What must be emulated** (from section 1.6 and the ATA standard [G]; the final list after point 3 of 1.7):

| Part | Content |
|---|---|
| Task file | Features, sector count, the three LBA bytes, device, command; error, status (BSY, DRDY, DRQ, ERR); the second byte of each for LBA48; device control and alternate status if the control block is kept |
| Reset | The signature of an ATA disk after power-up, RESET and a software reset |
| IDENTIFY DEVICE | 256 words: mostly zero; a model name, serial number and version; LBA supported; the card's size in the LBA28 and LBA48 words; the largest multiple-sector count; a cylinder, head and sector geometry made from the size |
| Reads and writes | READ SECTORS, WRITE SECTORS, READ MULTIPLE, WRITE MULTIPLE, SET MULTIPLE MODE; the LBA48 forms; cylinder-head-sector addressing translated with the reported geometry |
| Commands that do nothing | INITIALIZE DEVICE PARAMETERS, RECALIBRATE, SET FEATURES, FLUSH CACHE, the power commands, READ VERIFY: answered without an error |
| Everything else | The standard's abort (ERR and ABRT), and the opcode counted for the debug channel |
| Sector buffer | One block RAM: 1,024 words of 16 bits, four sectors, written by one side and read by the other |
| SD card | Start-up (the card's own sequence, with its voltage and capacity questions), the card's size from its CSD register, single and multiple block reads and writes, the stop command, error and time-out reporting into the ATA error register. Cards with byte addresses (2 GB and less) need a shift of the address |

The card is not removable to an ATA driver: it must be in the socket at reset. Without a card the board appears and
the disk is absent (the floating bus), so the machine boots from floppy as before. The socket is on the module,
inside the case.

**SPI mode or SD mode.** The module wires all six pins (clock, command, four data), so both are possible.

| | SPI mode | SD mode, 4 data lines | SD mode, high speed |
|---|---|---|---|
| Card clock from 85.13 MHz | 21.28 MHz (a quarter) | 21.28 MHz | 42.56 MHz (a half) |
| Raw rate | 2.66 MB/s | 10.6 MB/s | 21.3 MB/s |
| With a block's start, CRC and gaps | **about 2.5 MB/s** | **about 10 MB/s** | **15 to 20 MB/s**, the card deciding |
| Logic | one shift register, a command sequencer, CRC7 for the first commands only | CRC7 on every command, a CRC16 for each of the four lines in both directions, responses on the command line, the switch to four lines | the same, plus the speed switch and a chosen capture edge as for the SDRAM (specification 12.4) |
| Cells, the SD part (estimated) | 400 to 700 | 800 to 1,300 | a little more |

The copy loop on the Amiga's side is not the limit: a long word from the board (3 to 5 clocks if the data register
gets a short path), a write into fast RAM (2 clocks) and the loop's instructions come to roughly 10 to 14 clocks a
long word, **of the order of 30 MB/s** (an estimate from the core's 4.4 clocks an instruction, not measured). The
card is the limit in every mode. For scale: the owner's fast RAM benchmark is 26.51 MB/s, and an IDE card on a
plain A500's bus cannot pass 3.5 MB/s (two bytes in four clocks of 7.09 MHz).

Writes are slower than reads on every card and depend on the card: a block is written in about 1 to 5 ms typically,
with pauses of up to 250 ms allowed [G]. WRITE MULTIPLE with the card's multiple-block write is what makes writing
bearable; the sector buffer of four sectors may have to grow to the multiple count (one more block RAM for eight
more sectors), which the trial decides.

**Cells, estimated by counting parts, not synthesised:**

| Part | Cells |
|---|---|
| Board 3 in the autoconfig chain, the decode, the ROM's read path | 80 to 150 |
| The ROM loader from the configuration flash (section 3) | 100 to 200 |
| The ATA disk: task file, command decode, IDENTIFY, BSY and DRQ sequencing, buffer control (LBA48: 60 to 100 of them) | 300 to 500 |
| The SD card in SPI mode | 400 to 700 |
| **Sum, SPI mode** | **880 to 1,550, about 1,200** |
| Sum, SD mode with 4 lines | 1,280 to 2,150, about 1,700 |

| Budget (`docs/PLAN.md`) | Today | With (b), SPI | Left |
|---|---|---|---|
| Cells, build with the FPU | 16,386 | about 17,600 (72 %) | about 6,700 of 24,288 |
| Cells, build without the FPU | 10,698 | about 11,900 (49 %) | about 12,400 |
| Block RAMs, with the FPU | 47 | 48 | 8 of 56 |
| Block RAMs, without the FPU | 32 | 33 | 23 |
| Multipliers | 8 or 4 | unchanged | 20 or 24 |
| Pins | 118 | 118 (the six SD pins are in the pin file, held idle today) | |

**Timing at 12x (the rule: 8 seeds, about 0.5 ns).** The new logic itself is a low risk: the card's side runs on
every second or fourth clock, the ATA registers are answered in several clocks like the control board's, and the
SD pins are registered at the pads. The risk is the build with the FPU as a whole: it has 0.60 ns on the worst of
16 seeds today and would go from 67 % to about 72 % full, and the new board joins the data port's answer path. A
trial build on 8 seeds comes first, as for row A18. High-speed SD mode adds a capture-edge question at the pins
(medium).

**In simulation:**
- a model of an SD card written from the SD Association's simplified specification, with rule checks (as the SDRAM
  model has), in SPI and SD mode, with a disk image behind it;
- the test ROM as an ATA host: reset signature, IDENTIFY, reads and writes of every kind, the abort, no card;
- a random test: reads and writes by a host model against a plain copy of the image, with card errors and slow
  cards injected;
- **`lide.rom` itself as a black box on the simulated board** needs exec, expansion and dos, that is a Kickstart
  image, which the owner supplies by path (`CLAUDE.md`); whether the bench's Amiga model is enough for a Kickstart
  to come up was never tried. If it is, this run answers points 1 to 3 of section 1.7 on our own hardware;
- the owner's WinUAE port with its RIPPLE as the reference for what the driver does.

**How it relates to row A12 and O-3.** Row A12 is "SD card boot", waiting for O-3: whether to reuse the reference
gateware's SD files (GPL-2.0-only) and its driver ROM `sfsd.mem` (no licence), or write new. Way (b) **is** row A12
by another route: the SD interface is written new for this project, so no GPL text enters the gateware, and the
driver is lide.device, whose licence is known, in place of a ROM without one. The reference's SD files are then not
needed at all. What way (b) costs over a plain SD device with a driver of its own is the ATA disk (300 to 500
cells); what it saves is writing and proving an Amiga disk driver (partition mounting, the 4 GB matters, HDToolbox,
SCSI direct).

### 2.3 For completeness: an IDE board on the Amiga's own bus

An lide-compatible board on the A500's expansion connector needs nothing from the FPGA: the adapter runs its
68000 cycles like any others. It is bound to the 7 MHz bus, at most 3.5 MB/s, and it is hardware the owner would
have to have. Not followed further.

## 3. The ROM

**The real numbers.** Block RAMs free today: **9 with the FPU** (47 of 56 used), **24 without** (32 used); from
nextpnr's reports of row A16. One block RAM holds 2,048 bytes as bytes.

| Option | Needs | With the FPU (9 free) | Without (24 free) |
|---|---|---|---|
| The whole file in block RAM | 16 block RAMs | **does not fit** | fits, 8 left (7 with the sector buffer) |
| Only the bytes in use, the gap closed, the loader stored as bytes and spread to nibbles by logic (26,244 bytes) | 13 block RAMs | **does not fit** | fits, 11 left |
| A smaller image | The driver is 25,236 bytes uncompressed: 13 block RAMs. A build without ATAPI, or a compressed one, would have to be made from the source, which is not read | does not fit as it is | |
| **In the SDRAM, loaded at power-up from the configuration flash** | 0 block RAMs; 100 to 200 cells; 64 KB of the 7 MB the SDRAM has unused (`$0900000` on, specification 10) | **fits** | fits |
| In the SDRAM, loaded from the SD card | A file system reader in logic, or fixed raw sectors on the card | not recommended | |

**The recommended form.** The module's flash (W25Q256JV, 32 MB) holds the bitstream from address 0; today's files
are 346 to 468 KB. `lide.rom` goes behind it at a fixed address below 16 MB (say `$100000`). After configuration,
and inside the 0.4 s for which the adapter holds RESET anyway, a small reader fetches the 32,768 bytes over the
flash's SPI pins (12 ms at 21 MHz) and writes them into the SDRAM **as the board presents them**: one byte in each
word's upper half. A read of the board's ROM is then an ordinary SDRAM read. A warm reset keeps it (refresh never
stops); a wrong or missing image (no `LIV2` at its start) leaves the board out of the autoconfig chain, so a
bitstream without the ROM behaves as today.

**To be tried on the bench first** (the module alone on USB, no Amiga, like step 0):
- that the FPGA can read its configuration flash after configuration (the clock pin needs the ECP5's `USRMCLK`
  block; the other three pins are user pins when the configuration settings leave them free);
- how the ROM gets there: `icesprog -o` writes a file at an offset (the module's README); whether copying a `.bit`
  onto the iCELink drive later erases it is not known. A `.bit` padded to a fixed length with the ROM appended would
  make one file of both, if the iCELink writes the file as it is. Both are five-minute tests.

## 4. Licensing, as it touches this design

Stated, not advised: the decision is the owner's.

**The licences.**
- **lide.device and `lide.rom`: GPL-2.0-only** (its LICENSE and README). Inside the ROM, by the README's own
  notice: a relocation routine and a mounter adapted from the A4091 driver (copyright Stefan Reinauer, Toni Wilen),
  transfer routines adapted from at_apollo_device, a ZX0 decompressor. `odfs.rom` is a separate work.
- **RIPPLE-IDE: GPL-2.0-only**, hardware and CPLD source.
- **The Base64 carrier: CC BY-SA** (jbilander). A changed carrier (way (a)) is shared alike.
- **This repository:** no licence chosen yet; the goal is a core and adapter "free to license as its owner chooses".
  No GPL text is in it (`docs/THIRD_PARTY.md`).

**The options for the ROM.**

| | Where `lide.rom` is | What is passed on with a bitstream |
|---|---|---|
| L-1 | **Not shipped.** The user fetches it from LIV2's release page and writes it to the flash (or it is loaded from a floppy with LoadModule for a first test) | Nothing under the GPL. The project documents where the file goes |
| L-2 | **Beside the bitstream**, unchanged, as a file of its own or behind it in one flash image | A copy of a GPL program: it goes with its licence text and with its source or the offer of it, as the GPL asks of anyone who passes a copy on. The bitstream is a separate file that the ROM is not built into |
| L-3 | **Inside the bitstream**, as the contents of block RAM | The same as L-2, and the question whether the bitstream as a whole then falls under the GPL. `CLAUDE.md` already answers the like question for GPL gateware with "ask the owner first". It also only fits the build without the FPU |

**What O-3 already says:** the reference's SD files are GPL-2.0-only and its driver ROM has no licence; nothing was
copied; the owner decides at row A12. With way (b) nothing of either is used.

**Two things besides the ROM.** The board would present RIPPLE's autoconfig numbers (manufacturer 5194 is
jbilander's number, product 7 is RIPPLE's by the emulator): a number of our own would be arranged with jbilander
and LIV2, who invites additions to his list of boards [R]; that is a contact for the owner to make. And a host in
SD mode may come under the SD Association's licence terms, which SPI mode is commonly said not to: for the owner to
check before SD mode is chosen.

## 5. Plan and recommendation

**Recommendation.**
1. **Way (b)**: the ATA disk in the FPGA on the module's SD card, **SPI mode first** (about 2.5 MB/s, about 1,200
   cells, 1 block RAM, no hardware change), the SD interface written new. 4-bit SD mode as a later speed step
   (about 10 MB/s, about 500 cells more) when the first works on the board.
2. **The ROM in the SDRAM, loaded from the configuration flash**; the unchanged `lide.rom` fetched by the user
   (L-1) until the owner decides otherwise.
3. **RIPPLE's autoconfig numbers** for the first tests; an own number later if the owner wants one.
4. **Before any RTL:** points 1 to 3 of section 1.7 answered by black-box runs; the ATA and SD documents allowed as
   sources; the two bench tests of section 3.
5. **When:** lasting RTL after step 3 of A7 has passed on the board, like row A18. It is then also the disk for the
   HyperCache test of row A7.
6. **Way (a)** only if the owner wants a real drive or a CD-ROM and is ready to make a new carrier; its FPGA side
   is small and shares the board's front and the ROM with (b), so it can follow later.

**Steps** (row A12, rewritten when the owner has answered):

| Step | What | Lasting RTL |
|---|---|---|
| 1 | Black-box runs: a probe on the emulator's RIPPLE for the ROM switch; the driver's commands on a prepared disk; the numbers | no |
| 2 | Bench tests on the module alone: reading the configuration flash; where the ROM survives; an SD card's start-up and one sector read in SPI mode, on the serial port | no (throw-away bitstreams) |
| 3 | Specification of the board, the emulated disk and the SD interface (`docs/ADAPTER_SPEC.md`), from the ATA standard and the SD simplified specification; the SD card model and the host tests | test bench only |
| 4 | RTL behind a build parameter; a trial build on 8 seeds first; the adapter's regression; cells and timing for both builds | yes, after step 3 of A7 |
| 5 | The board: boot from the card under Kickstart 1.3, 2.04, 3.1 and 3.2; no card; a disk benchmark; HyperCache | |
| 6 | Later: SD mode with 4 lines; larger buffer; way (a) with a new carrier | |

## 6. What was not done, plainly

- Nothing was synthesised: every cell count here is a count of parts by experience, with a wide range.
- Every speed is calculated from clock rates, not measured; no SD card was touched.
- The autoconfig numbers and the driver's behaviour come from an emulator's model of a RIPPLE, not from a RIPPLE.
- The ROM switch (1.7, point 1) is not known. The design cannot be specified before it is.
- `lide.rom` was looked at as far as its first 32 bytes and the places of its fill; it was not disassembled.
- The module's schematic was not opened for the flash's pins; the claim that they can be read after configuration is
  general knowledge of the ECP5 and is one of the bench tests.

## 7. The owner's answers (21 December 2026)

In these words: **"lets go with simple way (b), I know LIV2 and you are free to disassemble lide.rom if needed - it
should live in sdram, fetch it for me, include it in the bitstream. use ripple autoconfig id's to behing with.
Building as you recommend"**.

| # | Answer |
|---|---|
| O-58 | **Way (b)**: the ATA disk emulated in the FPGA, on the module's SD card |
| O-59 | RIPPLE's CPLD source was **not** asked for and **stays unread**. Instead the owner, who knows the driver's author, allows **`lide.rom` to be disassembled** |
| O-60 | The ROM **lives in the SDRAM** |
| O-61 | `lide.rom` is **included** in what is loaded onto the module (L-3 in section 4's words). The coordinator fetched it: `~/Devel/m68k-docs/ide/lide-release-40.12/lide.rom`, 32,768 bytes, SHA-256 `e151f10b75678537ab93144d80c26bf3dde2aabad1305d64428f95974b893b37`, the digest GitHub gives for that asset of Release-40.12. What the licence asks of whoever passes it on: `docs/IDE_SPEC.md` section 10 |
| O-62 | O-3 is answered: **the SD interface written new, lide.device as the driver**. The reference's GPL SD files and its driver ROM are not used |
| O-63 | **RIPPLE's autoconfig numbers** to begin with |
| O-64 | The new sources as recommended, **and the disassembly of `lide.rom`**: the binary as data, notes in our own words, no listing of it in this repository (`CLAUDE.md`) |
| O-65 | As recommended: **lasting RTL after step 3 of A7** has passed on the board |
| O-66 | **SPI mode first**, four data lines later |

One thing in the answer had to be read: "include it in the bitstream". Section 3 shows that the block RAMs
of the build with the FPU cannot hold the ROM, and the answer also says "it should live in sdram". So it is
built into the **flash image, behind the bitstream**, one file made by one build step
(`tools/ide/mkflash.py`), and loaded into the SDRAM at power-up. Whether that one file can be copied onto the
iCELink drive like a `.bit` is the bench test 0c; the log asks the owner whether this reading is the meant one
(O-68).

## 8. What the disassembly settled: the interface the hardware must meet

**Corrected on 26 December 2026** (session I1; the board's first run, `docs/LOG.md` of that day). The first
reading of the loader took the word it tests for the serial number. **It is the boot vector**: the word at
offset 26 of the ConfigDev record, `er_InitDiagVec` in Commodore's public layout (the serial number is the
long word at offset 22). With our boot vector `$0008` the loader reads the driver at **even** addresses, and
the "static address rule" of the first version of this section could not serve it: the board showed the
loader's failure screen at every reset. The boot image was disassembled again for the correction (the same
way, into `build/`, not kept), and the statements below are the corrected ones. The driver's set-up of a
board with our numbers was read again too: it reaches "two channels" without any access to the board.

**How it was done.** `lide.rom` Release-40.12 was split by a throw-away script into its boot image (the 2,000
nibble bytes at file offset 4, 1,000 bytes) and the driver (an AmigaDOS load file of one code hunk, 24,676
bytes of code and 127 relocations, at file offset 4,096). Both were disassembled with `m68k-elf-objdump` into
`build/` (ignored by git, not kept). The boot image was read whole; of the driver, the start-up, the set-up of
a drive, the routines that wait, select, identify, read, write and pass a command through, and the start of
the ATAPI probe: about 2,400 of its 8,100 lines. The file system mounter, the SCSI emulation and the ATAPI
packet code were not read. Everything below is in our own words; no listing is in this repository. The four
entry offsets in `tb/ide/lide_run.c` are the only numbers taken from it besides those in this section.
lide.device's source was not read, and neither was RIPPLE's.

### 8.1 Booting: the boot vector, the boot image, the resident

- The boot image's header says: read by nibbles, call at configuration time, 1,000 bytes, a configuration
  routine, a boot routine, the name "Chainloader". expansion.library copies it to RAM.
- **The configuration routine** relocates a resident structure that lies inside the image (it adds the copy's
  address to its pointers), notes the board's base and its ConfigDev, and returns 1. For one other
  manufacturer's board it rewrites the autoconfig numbers; not for ours.
- **The resident** (cold start, version 1, priority 0) is initialised by the system after that. Its init
  routine is **the loader**:
  - it takes the **boot vector** (the word at offset 26 of the ConfigDev record whose address the
    configuration routine noted): if it is 1 or `$0100`, the ROM is read at **odd** addresses, otherwise at
    **even** ones (ours is `$0008`: even); the word's upper four bits, times `$1000`, are added to every ROM
    offset (zero for us);
  - **only if the board is 128 KB**: it reads four bytes at `$1FFF8`; unless they are `LIDE` it tries to load
    a second program (the CD file system) from `$10000`; for product 9 of the same manufacturer it also
    switches ROM banks through a register at `$8000`. **None of this happens with 64 KB**;
  - it loads **an AmigaDOS load file from board offset `$2000`**, one byte from every second address
    (`$2000`, `$2002`, ... with our boot vector; `$2001`, `$2003`, ... with a vector of 1 or `$0100`): it
    allocates the hunks, copies, relocates, links them as a
    segment list, looks through the code for a resident structure and hands it to exec's `InitResident`. A
    failure flashes the screen's background and returns: it writes `$0F0C` and `$0000` in turn to the
    background colour register, 33 times 65,536 times, which is the purple and black stripes the board of 26
    December 2026 showed;
  - it uses `AllocMem`, `FreeMem` and `InitResident`, nothing else, and **writes nothing to the board**.
- **The boot routine** (called later, at boot time) looks up the resident `dos.library` and calls its init:
  the usual hand-over to AmigaDOS.
- **The driver's own init** opens expansion.library and takes its board from the **current binding** (the
  ConfigDev the system is configuring), not from a search by numbers. For each such board it starts one task
  per channel; a task sets up two drives, then serves requests. The partition mounter and the boot nodes
  come after that (not read).

### 8.2 The three unknowns of section 1.7

**1. How the ROM and the registers share the addresses.** As far as this ROM goes, **by time**: the ROM's
readers have finished before the driver's first access, and the driver's first access is a write:

| Who | Reads | How |
|---|---|---|
| expansion.library | the boot image, offsets `$0008` to `$0FA6` | bytes at even addresses, the upper nibble used |
| The loader | the driver, offsets `$2000` to `$E526` | **bytes at even addresses** (boot vector `$0008`), 2,048 of them inside `$2000` to `$2FFF` |
| The driver | the registers, `$1000` to `$1FFF` and `$2000` to `$2FFF` | bytes at **even** addresses; words and long words for the data register; long word reads of the status register as a delay |

The loader has finished before the driver touches a register, and it never writes. The driver never reads the
ROM, and the first thing it does to a channel is write the device register. The loader's bytes and the
second channel's registers are the same accesses (a byte read at an even address inside `$2000` to `$2FFF`),
so **a switch is needed: the ROM at every address from RESET until the first write to a register, the
registers after it**. That is the rule of `docs/IDE_SPEC.md` section 2 (revision 6), with the reasons for it,
and `tb/ide/lide_run.c` runs the loader and the driver's routines on it. What RIPPLE's CPLD really does was
not read. (The first version of this paragraph claimed that the kind of access was enough, with the ROM at
odd bytes only. That served a loader that reads at odd addresses, which ours does not.)

**2. Whether the driver checks the autoconfig numbers.** It does not look for its board by them, but it
**reads them in three places**:

- manufacturer 5194 with **product 7: two channels, taken without a probe**. Every other board is probed: the
  driver compares the status register with the byte at `$2C00` four times, 250 ms apart, and takes one channel
  if they always agree (which is what a control block's alternate status would give);
- the loader's use of the **boot vector** and of the **board's size**, above (the serial number is not used);
- two other manufacturers' numbers and product 9, which are not ours.

So with RIPPLE's numbers there is **no control block at all**: the second channel's command block is at
`$2000`, and the driver never reads an alternate status or writes a device control register. Nothing in the
code read sets a software reset.

**3. The commands, the registers, the polling, the time-outs.**

*Setting up a drive* (twice a channel: drive 0, then drive 1):

1. Write `$E0` (drive 0) or `$F0` (drive 1) to the device register.
2. **Is anything there?** Read one byte from each of the other seven registers, the data register among
   them. If **all seven have bits 7 and 6 set**, there is no drive: done, no wait.
3. Wait for BSY to clear: 100 reads, then a 1 ms timer wait, up to 10,000 times (10 s).
4. IDENTIFY DEVICE: zero into sector count, the three LBA bytes and features; the device register; command
   `$EC`. If the status then shows ERR or DF: failed. Otherwise wait for DRQ (the DRQ bit alone, **BSY is not
   looked at**; 100 reads then 1 ms, 500 times). Then 256 **word** reads of the data register, each swapped.
5. From the 256 words: LBA if word 49 has bit 9; cylinders, heads, sectors from words 1, 3, 6; the size from
   words 60 and 61; if word 83 has bit 10 **and** the size is above `$0FFFFFFE`, the 48-bit commands and the
   size from words 100 to 102; the block size from the low byte of word 47. Geometry for the system: above
   267,382,799 sectors 64 heads and 256 sectors a track; above 16,514,063 sectors 16 and 255; below that the
   drive's own words. **A drive whose heads, cylinders, size or sector size come out as zero is dropped.**
6. If word 47 gave a block size: SET MULTIPLE MODE (`$C6`) with exactly that count. If it fails, block mode
   is off and the block size is 1.
7. If IDENTIFY DEVICE failed, the drive is tried as an ATAPI drive: DEVICE RESET (`$08`), a 10 ms wait, then
   the LBA bytes must read `$14` and `$EB`, or the drive is given up.

*A read or a write* (one routine each; the caller gives a buffer, a 64-bit sector number and a count):

1. Select: `$E0` or `$F0` (LBA), `$A0` or `$B0` (no LBA), written only if it differs from the last value
   written. If the **drive** changes, the driver first waits for BSY to clear **with the old drive still
   selected**, writes, waits 5 microseconds, and waits for BSY again.
2. Wait for ready: four long word reads of the status register (a delay), then `status & $C0 = $40`, 1,000
   reads then 1 ms, up to 3,000 times (3 s).
3. At most 256 sectors a command. The registers are written in this order. 28 bits: device (with LBA 27 to
   24), sector count, LBA low, mid, high, features (zero), command. 48 bits: the upper byte of the count, the
   three upper LBA bytes, the lower byte of the count, the three lower LBA bytes, features, command; **the
   device register is not written again**.
4. The command: `$C4` or `$C5` with a block size; `$20` or `$30` without; **`$29` or `$39` whenever the 48-bit
   commands are on**.
5. For each block: poll the status, 1,000 reads then 1 ms, up to 5,000 times (5 s): DRQ starts the transfer,
   ERR or DF ends the command with an error (the six registers are read and kept for the error report).
   Then the block's sectors are moved **back to back with no status read between them**.
6. **After the last block the status is not read**: not after a read, not after a write.

*Moving a sector.* By default one `MOVEM.L` of 13 long words, repeated: reads at the data register's offsets
`$1CC` to `$1FC`, writes at `$000` to `$030` (this is why a register fills 512 bytes). A device command of the
driver's own (`$1001`) switches to a loop of 128 plain long word moves at the register's first address. For a
buffer at an odd address: the same long word accesses, with the bytes moved one at a time on the memory side.
(Section 1.3 says the driver chooses long word moves by itself on a 68020; in this release's code the choice
is made only by that command.)

*Everything the driver's own code can write into the command register*: `$EC`, `$C6`, the read and write
opcodes above, `$EF` (SET FEATURES with features 3 and a PIO mode, only on the device command `$1002`), `$08`,
`$A1` and `$A0` (ATAPI only), and **any opcode a program passes through** the SCSI command with opcode `$A1` (ATA PASS-THROUGH (12), by its layout), with or without one direction of PIO data. There is no FLUSH CACHE, no READ or WRITE SECTORS EXT, no
cylinder-head-sector command to an LBA disk, no DMA.

*What it never does*: use an interrupt; read alternate status; write device control; set a PIO mode by
itself; retry a failed command (not seen in the code read).

### 8.3 What follows for the hardware

- A ROM switch: the ROM everywhere from RESET until the first write to a register (corrected on 26 December
  2026; the first version said "the static address rule, serial number 1, 64 KB: no ROM switch"). 64 KB.
- No control block. The second channel reads `$FF`.
- **With BSY set, DRQ, ERR and DF must read 0.**
- **Status changes in the clock of the access that causes them.**
- "No card" must read as an empty bus (`$FF` everywhere). "No drive 1" must **not**: the driver leaves drive
  1 selected and later waits there for BSY to clear, 10 s on an empty bus. Status `$01` for drive 1 costs 10 ms
  once (measured on the model).
- The data register must give two different words to a long word read, anywhere in its 512 bytes, and must
  ignore the byte read that looks for a drive.
- IDENTIFY DEVICE's words 1, 3 and 6 must not be zero; word 47's count is taken as it is.
- A write must be safely on the card when BSY ends, because nothing reads a status after the last block.
- The commands that must work: `$EC`, `$C6`, `$C4`, `$C5`, `$20`, `$30`, and `$29`, `$39` for cards of 128 GB
  and more. The rest is for tools.

The specification is `docs/IDE_SPEC.md`; the model that fixes it is `tb/ide/ide_model.c`.
