# The IDE board: specification (row A12)

21 December 2026. Written before any RTL: nothing here is built. It is what the RTL of row A12 will be written
from and checked against, after step 3 of A7 has passed on the board (the owner's sequencing, O-65).

The board is a third autoconfig board in the FPGA. To LIV2's lide.device it is a RIPPLE-IDE card with one ATA
disk on it; the disk is emulated in the FPGA and its sectors are those of the SD card in the module's socket, in
SPI mode. The driver comes from its own ROM, `lide.rom`, which lies in the SDRAM and is put there at power-up
from the module's configuration flash.

Where each statement comes from: **[L]** what `lide.rom` Release-40.12 does, read from its disassembly and
written in our own words (`docs/STUDY_IDE.md` section 8); **[M]** this project's choice, fixed by the reference
model `tb/ide/ide_model.c` and its tests; **[G]** general knowledge of ATA, SD cards and the ECP5, **to be
checked against the standard's text in the session that writes the RTL** (the ATA standard, the SD
Association's simplified specification and Lattice's documentation are allowed sources; none was opened in
this session). The model is the reference where this text and the model differ; a difference is a fault to
report.

## 1. The board in the autoconfig chain

| | Board 3: IDE |
|---|---|
| Type byte | `$D1`: Zorro II, boot vector valid, 64 KB |
| Product | 7 |
| Manufacturer | 5194 (`$144A`) |
| Serial number | 1 |
| Boot vector | `$0008` |
| Flags | 0 (it can be shut up and placed anywhere in the I/O space) |

These are RIPPLE's numbers (the owner, 21 December 2026: "use ripple autoconfig id's to behing with"), with
64 KB in place of the 128 KB of the emulator's RIPPLE. Three of them matter to the ROM [L]:

- **Manufacturer 5194 with product 7** makes the driver take two channels without probing for the second.
- **Serial number 1** makes the loader read the ROM's bytes at **odd** addresses.
- **64 KB**: with 128 KB the loader looks for a second ROM bank at `$10000`; with 64 KB it does not.

The board is offered after boards 1 and 2 (`docs/ADAPTER_SPEC.md` section 9), and **only when the ROM was
found in the flash** at power-up (section 9). It is offered with or without a card. `cfgout_n` goes low when all
three are configured or shut up. A reset puts it back to "not configured". Like the other two boards it
answers the data port only, is never cached, and never appears on the Amiga's bus.

## 2. The 64 KB

One rule decides whether an access is the ROM's or a register's, and it has no state [L, M]:

| Offset | A byte at an odd address | A byte at an even address, a word, a long word |
|---|---|---|
| `$0000` - `$0FFF` | ROM | ROM |
| `$1000` - `$1FFF` | ROM | **The disk's task file** (section 3) |
| `$2000` - `$2FFF` | ROM | **The second channel: nothing there.** Reads give `$FF` in every byte, writes do nothing |
| `$3000` - `$FFFF` | ROM | ROM |

- **The ROM**: the byte at board offset `o` is the file's byte `o >> 1`, at even and at odd `o` alike. A word
  of the ROM so has the same byte in both halves. Kickstart reads the boot image by nibbles at even addresses
  from offset 8; the loader reads the driver at odd addresses from `$2001` to `$E527`; nothing else reads it.
  Writes to the ROM do nothing.
- **Why this is enough**: every access the driver makes to a register is a byte at an even address, a word or
  a long word; every access the loader makes to the ROM inside `$1000` - `$2FFF` is a byte at an odd address
  (25,236 of them, measured). No switch from ROM to registers is needed and none exists.
- A word or long word at an odd address is not made by the ROM's code. The model splits it into bytes and
  counts it (`odd_access`); the RTL must acknowledge it and need not match the model.
- A **long word** access is two word accesses, at `o` and at `o + 2`, the first in the upper half. For the data
  register that is two different words (the autoconfig registers' "second word is `$FFFF`" does not apply).
- Every access is acknowledged; there is no bus error on this board.

## 3. The task file

Offsets from the board's base. A register fills 512 bytes of addresses (the processor's A11 to A9 choose it);
an 8-bit register is read and written in the **upper** byte of the word (the even address) and its lower byte
reads `$FF`. There is no control block: no alternate status, no device control register, no software reset.
The driver never uses one with these autoconfig numbers [L].

| Offset | Read | Write |
|---|---|---|
| `$1000` - `$11FF` | Data, 16 bits | Data, 16 bits |
| `$1200` | Error | Features |
| `$1400` | Sector count | Sector count |
| `$1600` | LBA 7 to 0 | the same |
| `$1800` | LBA 15 to 8 | the same |
| `$1A00` | LBA 23 to 16 | the same |
| `$1C00` | Device (bit 6: LBA; bit 4: drive; bits 3 to 0: LBA 27 to 24) | the same |
| `$1E00` | Status | Command |

**The data word.** The first byte of a sector is the upper byte of the first word, the second byte the lower
(the bytes are "swapped" as on RIPPLE, so a sector lands in the Amiga's memory in order). An ATA word with the
number `v`, as in IDENTIFY DEVICE's table, is therefore read as `(v & $FF) << 8 | v >> 8`; the driver swaps it
back.

**Status bits**: BSY `$80`, DRDY `$40`, DF `$20`, DSC `$10`, DRQ `$08`, ERR `$01`. The values the disk shows:

| Status | When |
|---|---|
| `$80` | Busy. **Nothing else is set with BSY**: the driver's wait for DRQ and its test for an error do not look at BSY |
| `$50` | Ready, no command running |
| `$58` | A block of data is wanted or waiting |
| `$51` | The last command ended with an error; the error register says which |
| `$71` | A write failed at the card (DF and ERR) |

**A status change is there in the clock of the access that causes it** [L]: the read after a command write
shows BSY or the result, never the old `$50`; the read after the last word of a block shows BSY or the next
state, never the old DRQ. The driver polls without a pause in several places.

**What the registers hold** [M]. Features, sector count, the three LBA bytes and device are plain registers:
a write is always taken, a read gives what was written. Sector count and the LBA bytes each keep their
previous value as well, for the 48-bit commands. **The disk never changes them**, with three exceptions: the
signature at reset and after EXECUTE DEVICE DIAGNOSTIC, and sector count `$FF` after CHECK POWER MODE. After an
error they do not point at the failing sector.

**Reset** (power-up and the RESET line, whoever drives it): error `$01`, sector count `$01`, LBA `$01`, `$00`,
`$00`, device `$00`, status `$50`; a command in progress is dropped (section 7 says what the card is told);
SET MULTIPLE MODE is forgotten. The RESET line does not start the card again.

**Which image the registers show**, in this order [L, M]:

| Condition | Reads | Writes |
|---|---|---|
| **No card** (none in the socket, or its start-up failed) | `$FF` from all eight registers and the data register | Nothing happens |
| **The card is starting** (after power-up only) | Status `$80`, the others as after reset | The plain registers are written; a command is ignored |
| **Drive 1 selected** (device bit 4 is 1) | Status `$01`, error `$04`, device as written, all else `$00` | The plain registers are written; a command and data are ignored |
| **Drive 0 selected** | The disk | The disk |

- *No card* is what the driver takes for an empty bus: it gives up on both drives without a single wait
  (measured, section 11).
- *Drive 1* cannot look like an empty bus, because the driver leaves drive 1 selected after it has looked for
  it and then waits, with drive 1 still selected, for BSY to go away before its first command to drive 0: an
  empty bus (`$FF`) there costs 10 s. With status `$01` the driver finds no drive 1 in 10 ms and never waits
  (measured). This differs from the ATA standard's answer for a missing drive 1; it is chosen for this driver.
- *Starting*: "no card" is known a few milliseconds after power-up (the card does not answer its first
  command), long before Kickstart reaches the driver. A card that answers and then fails leaves the driver in
  its 10 s wait once; that is accepted.

**The data register** [M]. A read while DRQ is clear gives `$0000` and changes nothing (the driver reads it
once as a byte when it looks for a drive). A write while DRQ is clear does nothing. A byte access counts as a
word access (the driver makes none at DRQ). Words may be moved with word or long word accesses in any mix, at
any address inside the register's 512 bytes: the driver's MOVEM reads long words at `$11CC` to `$11FC` and
writes them at `$1000` to `$1030`.

## 4. Commands

A command is taken when a card is there, drive 0 is selected and neither BSY nor DRQ is set; otherwise the
write is ignored. Taking a command clears the error register.

**Group A: what lide.rom sends by itself** [L]. Nothing else reaches a disk from the driver's own code.

| Opcode | Command | What the disk does |
|---|---|---|
| `$EC` | IDENTIFY DEVICE | One block of 256 words (section 5) |
| `$C6` | SET MULTIPLE MODE | Sector count 1, 2 or 4: that many sectors a block from now on. 0: no block mode. Anything else: abort |
| `$C4`, `$C5` | READ MULTIPLE, WRITE MULTIPLE | 28-bit LBA; sector count 0 means 256. Abort before SET MULTIPLE MODE |
| `$29`, `$39` | READ MULTIPLE EXT, WRITE MULTIPLE EXT | 48-bit LBA; sector count 0 means 65,536. Sent only to a card of `$0FFFFFFF` sectors (128 GB) or more |
| `$20`, `$30` | READ SECTORS, WRITE SECTORS | Blocks of one sector. Sent only if SET MULTIPLE MODE failed |

**Group B: for tools**, which can send any command through the driver's SCSI pass-through, and for other
hosts [M].

| Opcode | Command | What the disk does |
|---|---|---|
| `$21`, `$31`, `$24`, `$34` | The older and the 48-bit forms of READ and WRITE SECTORS | As above |
| `$40`, `$41`, `$42` | READ VERIFY SECTORS, and EXT | The range check only; no data |
| `$EF` | SET FEATURES | Features `$03` (set transfer mode) with a PIO mode in sector count (`$00`, `$01`, `$08` to `$0C`): nothing, no error. Anything else: abort |
| `$E7`, `$EA` | FLUSH CACHE, and EXT | Nothing, no error (a write is on the card when BSY ends) |
| `$10`, `$70`, `$91` | RECALIBRATE, SEEK, INITIALIZE DEVICE PARAMETERS | Nothing, no error |
| `$E0` - `$E3`, `$E6`; `$E5` | The power commands; CHECK POWER MODE | Nothing, no error; `$E5` puts `$FF` into sector count |
| `$90` | EXECUTE DEVICE DIAGNOSTIC | The reset signature, no error |
| every other opcode | (`$08`, `$A0`, `$A1`, the DMA commands and so on) | **Abort**: status `$51`, error `$04`; counted by opcode for the debug channel |

**Rules for reads and writes** [M]:

- **LBA only.** A read, write or verify with device bit 6 clear (cylinder, head and sector) is aborted. The
  driver never sends one to a disk that reports LBA.
- **The range is checked once, when the command is taken**: first sector plus count above the card's size
  gives status `$51`, error `$10` (IDNF), and no data moves.
- **A read**: BSY; the block (1 sector, or the SET MULTIPLE MODE count, or what is left) is fetched into the
  buffer; DRQ; the host takes its words; BSY and the next block, or `$50` after the last.
- **A write**: BSY for a moment, then DRQ; the host gives a block; BSY while it goes to the card; DRQ for
  the next block, or `$50` after the last. **The driver does not read the status after the last block** [L]: a
  write error there is seen by nobody (the next command clears it), so the debug channel counts write errors.
- **A card error**: in a read, status `$51`, error `$40` (UNC), no DRQ; in a write, status `$71`, error `$04`.
  The command ends there.

**The time the driver allows** [L]: 10 s for BSY to go away when it first looks at a drive and before it
selects another; 3 s for "ready" (`status & $C0 = $40`) before every command; 0.5 s for IDENTIFY DEVICE's DRQ;
5 s for the DRQ of each block. A card's own limits are far inside these (section 7).

## 5. IDENTIFY DEVICE

All 256 words are zero except these (numbers as ATA writes them; `S` is the card's size in sectors):

| Word | Value | What |
|---|---|---|
| 0 | `$0040` | A fixed disk |
| 1, 3, 6 | cylinders, 16, 63 | cylinders = `S / 1008`, at most 16,383, at least 1. **Not zero**: for a card below 16,514,064 sectors the driver takes its geometry from these and drops a drive that reports a zero [L] |
| 10 - 19 | `B64SD001` | Serial number: 20 characters, the first of each pair in the upper byte, spaces behind |
| 23 - 26 | `1.0` | Version, 8 characters |
| 27 - 46 | `Base64 SD card` | Name, 40 characters. The driver shows it through SCSI INQUIRY |
| 47 | `$8004` | The largest block: 4 sectors. The driver sets this with SET MULTIPLE MODE at once [L] |
| 49 | `$0200` | LBA; no DMA |
| 53 | `$0001` | Words 54 to 58 are valid |
| 54, 55, 56 | as words 1, 3, 6 | |
| 57, 58 | cylinders x 1008 | |
| 59 | `$0100` + the block size | After SET MULTIPLE MODE; zero before |
| 60, 61 | `S`, at most `$0FFFFFFF` | The driver uses 48 bits only when this reads `$0FFFFFFF` and word 83 has bit 10 [L] |
| 80 | `$0040` | |
| 83, 84, 87 | `$4400`, `$4000`, `$4000` | Bit 10 of word 83: the 48-bit commands |
| 86 | `$0400` | |
| 100 - 103 | `S`, 64 bits | The driver reads words 100 to 102 |

The driver reads only words 1, 3, 6, 10 to 13, 23, 24, 27 to 38, 47, 49, 60, 61, 83 and 100 to 102 [L]. The
serial number is a constant in the first build; the card's own serial number can replace it later.

## 6. The sector buffer

One block RAM: 1,024 words of 16 bits, four sectors, which is the largest block of word 47. Only one side uses
it at a time: the card's side while BSY is set, the host's side while DRQ is set. So both of the RAM's ports can
serve the host during DRQ (word `n` and word `n + 1`), and a long word access costs one RAM read.

A larger block (8 or 16 sectors: one or three more block RAMs) is a later choice, after the speed has been
measured on the board. The driver polls the status once a block; with blocks of four that is a few percent.

## 7. The SD card, in SPI mode [G]

Pins (`syn/adapter/base64_revc.lpf`): `sd_clk`; `sd_cmd` is the card's data input; `sd_d[0]` its data output;
`sd_d[3]` its chip select; `sd_d[1]` and `sd_d[2]` stay inputs with their pull-ups. Every pin has a register at
the pad. The first step is SPI mode (the owner, O-66); SD mode with four data lines is a later step.

**Clock.** Start-up at the system clock divided by 256 (332 kHz; the card wants 100 to 400 kHz). Afterwards
divided by 4: 21.28 MHz (the card allows 25 MHz without a speed switch), which is 2.66 MB/s before the
blocks' overhead.

**Start-up**, once after power-up (the card keeps its state over the Amiga's RESET):

1. At least 1 ms, then at least 74 clocks with chip select high and the data line high.
2. CMD0 with chip select low. Answer `$01`: a card. No answer in three tries: **no card**.
3. CMD8 with `$000001AA`. An "illegal command" answer: a card of the first version; otherwise the four bytes
   must come back.
4. CMD55 and ACMD41 (with the high-capacity bit for a card of the second version), repeated until the answer
   is `$00`; given up after 1 s.
5. CMD58: bit 30 of the answer says whether the card counts in blocks (SDHC, SDXC) or in bytes (2 GB and less:
   the sector number is shifted left by 9, and CMD16 sets blocks of 512 bytes).
6. CMD9: the card's size from its CSD register (two layouts). A third layout (cards above 2 TB) is "no card".
7. The clock goes to 21.28 MHz and the disk leaves BSY.

Only CMD0 and CMD8 need a checksum in SPI mode, and both are constants: **there is no CRC logic** in the
first build. The 16 checksum bits behind a block of data are skipped on a read and sent as `$FFFF` on a write.
To know: a bit error between card and FPGA is then not seen. The lines are a few centimetres on the module;
switching the checksum on (CMD59, with a CRC16 for both directions, about 60 cells) is the remedy if the board
shows any.

**A read**: CMD18 (read blocks until told to stop) with the first sector, when the ATA command is taken. For
each sector: wait for the start byte `$FE` (given up after 200 ms: card error), 512 bytes into the buffer, two
bytes skipped. The clock stops while the host empties the buffer. After the last sector, or at RESET: CMD12
and the wait for the card to leave its busy state.

**A write**: CMD25 (write blocks until told to stop) when the ATA command is taken. For each sector of a block
the host has given: the start byte `$FC`, 512 bytes, two bytes, the card's answer (accepted, or card error),
then the wait while the card holds its output low (given up after 1 s: card error). After the last sector, or
at RESET: the stop byte `$FD` and the wait again. BSY stays set until the card is no longer busy, so "ready"
means the data is on the card.

A simpler first form is allowed if the trial build wants it: one CMD17 or CMD24 a sector. It costs speed, not
correctness, and the model does not see the difference.

**Card errors** become the ATA errors of section 4 and are counted for the debug channel (reads, writes,
time-outs, the last answer byte).

## 8. The ROM in the SDRAM

64 KB of the SDRAM's unused 7 MB (`docs/ADAPTER_SPEC.md` section 10): **`$0900000` - `$090FFFF`**. The word
at `$0900000 + 2k` holds file byte `k` in **both** halves. A ROM access to board offset `o` is then an ordinary
SDRAM read of the byte at `$0900000 + o`: it gives file byte `o >> 1` at even and at odd `o`, which is the rule
of section 2. The file's 32,768 bytes fill the 64 KB exactly.

- It is written once, by the loader of section 9, before the core leaves reset. Nothing writes it afterwards:
  writes to the board's ROM addresses are dropped at the decoder. A warm reset keeps it (refresh never stops).
- ROM reads may go through the data cache like any SDRAM read (the contents never change), or past it; the
  trial build decides by timing. The registers of section 3 are never cached.

## 9. The configuration flash and the build step

The module's flash is a W25Q256JV (32 MB). Its image:

| Flash address | Content |
|---|---|
| `$000000` | The bitstream, as `ecppack` writes it (346 to 468 KB today) |
| up to `$0FFFFF` | `$FF` |
| `$100000` - `$107FFF` | **`lide.rom`, 32,768 bytes, unchanged** |
| `$108000` - `$10FFFF` | A notice in plain text (section 10), then `$FF` |
| `$110000` - `$11FFFF` | **Only in the images of bench test 0c** (`mkflash.py --pattern TAG`): a test pattern. 32 bytes of header (`B64PAT01`, the number of bytes that follow, a tag that names the image, their CRC-32, the CRC-32 of the header's first 20 bytes, 8 bytes of zero), then up to 65,504 pseudo-random bytes. The board's loader does not look at it |

**The build step** is `tools/ide/mkflash.py`: `--bit design.bit --rom lide.rom -o flash.bin` writes the whole
image; `--slot` writes the 64 KB at `$100000` alone; `--check` says what an image holds. It refuses a file that
is not 32,768 bytes from `LIV2` to `LIDE`, a release it does not know by its SHA-256 (unless told), and a
bitstream that reaches `$100000`. It has a self-test (`make -C tb ide` runs it). The ROM is taken by path
and is not in this repository.

**The loader in the FPGA** [G], during the 0.4 s for which the adapter holds RESET after configuration anyway:

- The flash's pins after configuration (Lattice's pin list): chip select N8, data in T8, data out T7; the
  clock pin is reached through the ECP5's `USRMCLK` block and is not in the pin file.
- Read command `$03` with the address `$100000`, then 32,768 bytes, at the system clock divided by 4
  (21.28 MHz; the flash allows 50 MHz for this command): 12.3 ms.
- Each byte goes into the SDRAM as a word with the byte in both halves.
- **The board is offered only if** the first four bytes were `LIV2` and the last four `LIDE`. A flash without
  the ROM gives a design that behaves as today's.

**How the image reaches the flash** is not known yet and is the bench test 0c (`docs/PLAN.md`, "A7, step by
step"): whether the iCELink drive writes a padded file as it is, whether a later plain `.bit` erases what lies
at `$100000`, or whether `icesprog -o 0x100000` is needed once. **The test is built** (21 December 2026:
`rtl/a7/a7_0c_flash.v`, the folder `a7/a7_0c_flash` of the bitstream folders) **and not run yet.** It also
reports at which sample points the flash is read rightly at the system clock divided by 4 and by 2, with the
clock going out through `USRMCLK`: the loader's sample point is to be chosen from that table, not assumed.
Two facts from the documents, used by the test: `USRMCLK`'s tristate input must be a signal and not a constant
(Lattice's sysCONFIG guide); the flash powers up with addresses of 3 bytes unless a bit of its third status
register says otherwise (Winbond's data sheet; the test prints the register).

## 10. The licence of lide.rom, as facts

`lide.rom` is LIV2's work under the GNU General Public License, version 2 only. The owner decided on
21 December 2026 that it is built into what is loaded onto the module. What the licence's text asks of
whoever passes a copy on, stated and not advised:

- **Section 1** (copies as received): keep the copyright notices and the notices that refer to the licence
  and to the absence of warranty, and **give the recipient a copy of the licence** with the program.
- **Section 3** (a binary): pass it on **with the complete corresponding source code**, or with a written
  offer, valid for three years, to give the source to anyone for the cost of copying; or, for passing on
  without charge only, with the offer one received oneself.
- **Section 2, last paragraph**: putting a separate work on the same medium as the program does not bring that
  work under the licence. Whether a bitstream and a ROM in one flash image are such a case is a question of
  law, not answered here.

What this project does about it:

- The file is copied **unchanged** (the build step cannot alter it) and is not in this repository.
- The flash image carries a notice behind the ROM: what the 32,768 bytes are, their SHA-256, the licence, no
  warranty, and where the source is: `https://github.com/LIV2/lide.device`, tag `Release-40.12` (the file names
  its commit as `a387f65`).
- **For whatever ships it** (a bitstream folder handed to anyone but the owner): the licence's text as a file
  `COPYING` beside the image, the notice as a read-me, and the source or the offer of it in the form the owner
  chooses. **Chosen on 21 December 2026 (O-69): the source itself, as a copy of the author's archive of
  Release-40.12, unopened** (`lide.device-Release-40.12.tar.gz`, SHA-256
  `5c66a7195d5061afa4657a9ebc234aebe258c38a5d84f2225b66b731451f8baf`; this project does not extract or read
  it). The owner's own board needs none of this.
- **This project's own parts carry no licence statement for now** (the owner, 21 December 2026, O-71: "leave
  license for now, we test in a private"). The notices for `lide.rom` above are not affected by that.

## 11. What was checked, and how

| Check | Result |
|---|---|
| `make -C tb ide`: the model's tests, by an ATA host written from this text (`tb/ide/test_model.c`), two seeds | 32,908 and 25,414 checks pass |
| `make -C tb/ide mutants`: twelve deliberate faults in the model | 12 of 12 found by the tests; 12 of 12 also by lide.rom's code |
| **lide.rom's own code on the model** (`tb/ide/lide_run.c`, Musashi as the processor): the boot image read by nibbles; its loader; the driver's set-up of a drive, its reads and writes | 70 checks pass: the loader reads 25,236 bytes at odd addresses and no register; drive 0 found (IDENTIFY, SET MULTIPLE MODE 4); drive 1 "not there" after one 10 ms wait; second channel and "no card" with no wait; reads and writes of 1 to 300 sectors by MOVEM and by long words, to even and odd addresses, with a slow card; a 256 GB card by `$29` and `$39` |
| The same ROM in the owner's WinUAE port, on its own RIPPLE and its own disk (a black box): a 16 MB image with a partition table and one bootable partition | The driver mounts the partition, Kickstart 3.1 boots from it and a file written by the start-up script is on the image afterwards |

**Not shown:** lide.rom mounting a partition **on this model**. The model run has no exec and no AmigaDOS: it
calls the ROM's routines for one drive directly. The mount is shown only on the emulator's own RIPPLE. The SD
card is not in the model at all.

## 12. Size and timing, estimated

Counted by parts, **not synthesised**:

| Part | Cells |
|---|---|
| Board 3 in the chain, the decode of section 2 | 60 to 120 |
| The flash loader (section 9) | 100 to 200 |
| The disk: task file, commands, IDENTIFY's table, the range check, block and buffer control | 280 to 450 |
| The SD card in SPI mode, no CRC | 350 to 600 |
| **Sum** | **790 to 1,370, about 1,100** |

The study said about 1,200; what fell away is the control block, cylinder-head-sector addressing, the ROM
switch and the updating of the LBA registers. With the FPU the design would have about 17,500 of 24,288 cells
(72 %), about 6,800 left; 48 of 56 block RAMs; no multiplier; no new pin.

**Timing, by the rule** (12x, 11.75 ns, all 8 seeds, about 0.5 ns of margin). The card's and the flash's side
run on every fourth clock at most; the registers are answered in several clocks, as the control board's are;
all new pins have pad registers. The risk is not the new logic but the build with the FPU getting fuller and
the board joining the data port's answer path. **A trial build on 8 seeds comes before any lasting RTL**; if it
does not hold the margin, the answer path gets one more register and the registers one more clock.

**Speed, calculated**: about 2.5 MB/s for reads, the card's clock being the limit; writes as the card allows.
