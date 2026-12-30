# Carol68k: the IDE board: specification (row A12)

21 December 2026. Written before any RTL, as what the RTL of row A12 is written from and checked against.
**The RTL was built on the same day** (the owner: "just build the ide support please.", which set aside
O-65's sequencing): `rtl/adapter/b64_ide.v`, `b64_sdspi.v` and `b64_flash.v`, only in a build with `B64_IDE`.
Where the RTL differs from this text or adds to it, a paragraph "As built" says so (sections 6, 7 and 9);
what was checked is section 11, what it costs section 12. **Nothing of it has run on a board.**

The board is a third autoconfig board in the FPGA. To LIV2's lide.device it is a RIPPLE-IDE card with one ATA
disk on it; the disk is emulated in the FPGA and its sectors are those of the SD card in the module's socket, in
SPI mode. The driver comes from its own ROM, `lide.rom`, which lies in the SDRAM and is put there at power-up
from the module's configuration flash.

Where each statement comes from: **[L]** what `lide.rom` Release-40.12 does, read from its disassembly and
written in our own words (`docs/STUDY_IDE.md` section 8); **[M]** this project's choice, fixed by the reference
model `tb/ide/ide_model.c` and its tests; **[G]** general knowledge of ATA, SD cards and the ECP5, **to be
checked against the standard's text in the session that writes the RTL** (the ATA standard, the SD
Association's simplified specification and Lattice's documentation are allowed sources; none was opened in
the session that wrote this text). The model is the reference where this text and the model differ; a
difference is a fault to report.

**Checked on 21 December 2026, by the session that wrote the RTL:** the ATA items against the T13 draft of
ATA/ATAPI-6 (T13/1410D revision 3a; the result is at the end of section 5); the flash against Winbond's
W25Q256JV datasheet (revision K) and the pins and `USRMCLK` against Lattice's sysCONFIG guide (FPGA-TN-02039)
(section 9). The SD card (section 7) was not checked then: the SD Association's text could not be fetched.

**Checked later on 21 December 2026, by the session that built bench test 0e:** the SD card (section 7, the
RTL `b64_sdspi.v` and the card models) against the SD Association's Physical Layer Simplified Specification,
version 9.10, which the owner supplied. The result is at the end of section 7.

**Revision 4, 21 December 2026** (the owner's answer to O-79: "yes"): the disk reads the card's status after
every write (CMD13) and reports a write that the card says failed as a failed write. Sections 4 (what the
Amiga side sees) and 7 (what goes to the card), the checks in section 11, size, timing and speed in section
12. The specification's 7.2.4, 7.3.2.3 and 7.3.3.1 were read again for it.

**Revision 5, 22 December 2026** (the owner's answer to O-100: "yes, take the extra clock on the IDE"): the
board takes the data port's inputs through registers, and every access to it is answered one clock later.
Nothing else changes: not what an access answers, not the disk, not the card's side. Section 2 ("The time of
an access") says what was built and why, section 11 what checks it, section 12 the size, the timing and the
speed.

**Revision 6, 26 December 2026** (session I1, after the board's first run): **the board did not boot by
itself.** The loader in the ROM's boot image reads the driver at **even** addresses, not at odd ones as
revisions 1 to 5 of this text said, and the board answered `$FF` there. The cause was a wrong reading of the
disassembly (which field of the board's record the loader looks at), carried into both benches. Corrected:
section 1 (which number decides odd or even), section 2 (the rule now has one state: the ROM at every
address from RESET until the first write to a register), section 11 (the checks that were wrong, and the new
ones). `docs/STUDY_IDE.md` section 8 has the corrected reading.

**Revision 7, 27 December 2026** (session D1; the owner asked for more disk speed after the board's first
start from the card, and O-352's recommendation is taken): **a read of the status register is held back while
BSY is set**, for at most 1,023 clocks (12 microseconds), so that the driver's own 1,000 reads of the status
last as long as the card needs for a block, and the driver does not go to sleep in timer.device for every
block. No access answers anything it would not have answered before; only the moment of the answer changes.
Section 2 ("The held read of the status register") has the rule, section 11 the checks, section 12 the size,
the timing and the speed.

**Revision 9, 28 December 2026** (session D2; the owner's plan of 27 December 2026 for the disk, steps 2 and 3,
and "go full speed on IDE so we can get that sorted" of 28 December): **the card's clock is doubled and the
disk has a second buffer.** After its start-up the card is clocked at half the system clock (42.56 MHz at 12x)
where a search made at every start-up, on the card's own data, finds a moment at which that card's data line
can be taken with room on both sides; otherwise, and from the moment a transfer at that clock goes wrong, at
the quarter (21.28 MHz) as before. **Every command and every block now carries a check sum that is checked**:
the board's on every block it reads, the card's on every command and every block it is sent. The sector
buffer is two blocks of four sectors, so the card moves one block while the driver moves the other, in both
directions. What the driver sees is what it saw: the same registers, the same answers, the same rule for when
a write is done. Section 6 (the buffers), section 7 ("The card's clock, the sampling point and the check
sums"), section 4 (when DRQ comes in a write; FLUSH CACHE), section 5 (words 53 to 58), section 11 the checks,
section 12 the size, the timing and the speed.

**Revision 12, 29 December 2026** (session S4; the owner's decision of that day: "Start work on four lines
directly", which settles O-493 without waiting for bench test 0h): **the card is used in its own mode, with
four data lines, and a read's stream stays open between commands.** The card's side is a new module
(`rtl/adapter/b64_sdc.v`, its program `tools/ide/sdprog.py`); it speaks the card's own bus (commands and
answers on the command line, a block on one or four data lines with a check sum for every line) and keeps
SPI mode, on the same pins and the same engine, as the last way back. The disk reads ahead into the ring
after a read command and gives a read that follows on what is already there. **What the driver sees does not
change**: the same registers, the same answers, the same rule for when a write is done, the same light.
**Bench test 0h has not run on a module: how long the owner's cards pause in their own mode is not known**,
and nothing in this text says it is. Section 6 ("The stream that stays open"), the new section 7A, section
11 the checks, section 12 the size, the timing and the speed.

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
- **The boot vector `$0008`** makes the loader read the ROM's bytes at **even** addresses. The loader looks
  at the word at offset 26 of the board's `ConfigDev` record, which is the boot vector (`er_InitDiagVec` of
  Commodore's public `ExpansionRom` layout: the record's node is 14 bytes, its flags and a pad 2, and the
  sixteen bytes of the board's autoconfig data follow from offset 16; the serial number is the long word at
  22 and the boot vector the word at 26). The value 1 or `$0100` there means "odd addresses"; every other
  value, `$0008` too, means "even addresses". **The serial number plays no part.** Revisions 1 to 5 of this
  text said that the serial number 1 selected odd addresses: that was wrong, and the board of 26 December
  2026 showed it (section 11).
- **64 KB**: with 128 KB the loader looks for a second ROM bank at `$10000`; with 64 KB it does not.

The board is offered after boards 1 and 2 (`docs/ADAPTER_SPEC.md` section 9), and **only when the ROM was
found in the flash** at power-up (section 9). It is offered with or without a card. `cfgout_n` goes low when all
three are configured or shut up. A reset puts it back to "not configured". Like the other two boards it
answers the data port only, is never cached, and never appears on the Amiga's bus.

## 2. The 64 KB

Whether an access is the ROM's or a register's is decided by the address, the size, and **one bit of state,
"the ROM is everywhere"** (`rom_all` in the RTL and the model) [L, M]:

| Offset | A byte at an odd address | A byte at an even address, a word, a long word: **read while the ROM is everywhere** | The same, **written, or read after the first write to a register** |
|---|---|---|---|
| `$0000` - `$0FFF` | ROM | ROM | ROM |
| `$1000` - `$1FFF` | ROM | ROM | **The disk's task file** (section 3) |
| `$2000` - `$2FFF` | ROM | ROM | **The second channel: nothing there.** Reads give `$FF` in every byte, writes do nothing |
| `$3000` - `$FFFF` | ROM | ROM | ROM |

**The state "the ROM is everywhere"** (revision 6):

- It is **set** at power-up and by the Amiga's RESET line (the same reset that puts the board back to "not
  configured"; the RESET instruction drives that line too).
- It is **cleared** by the first **write to a register**: a byte at an even address, a word or a long word,
  written inside `$1000` - `$2FFF` (either channel). That write is taken as a write to the register like any
  other; it is not lost. Nothing else clears it: no read, no write to an address of the ROM, no write of a
  byte at an odd address, and not the board's being configured.
- While it is set, a **read** anywhere in the 64 KB gives the ROM, and the registers cannot be read. Writes
  are decided by the table's last column in both states.

**Why a state, and why this one** (the choice asked for on 26 December 2026):

- The loader reads the driver at even addresses from `$2000` on, which passes through the second channel's
  addresses (2,048 bytes of the driver lie there, measured), and the driver later needs `$FF` at the same
  addresses to find no second channel's drive. The same read, of the same address and size, must answer
  differently before and after: no rule without state can do it.
- **Another boot vector does not help.** A vector of 1 or `$0100` would make the loader read at odd
  addresses, which the old rule served; but the vector is also where Kickstart looks for the boot image's
  header inside the board, and `lide.rom` (which stays unchanged) has it at file offset 4, board offset 8.
  The ROM would have to be shown shifted or changed for it, and a wrong step there fails on Kickstart 1.3
  and 2 as on 3.1.
- It is what the ROM's own code expects of a board with these numbers: the driver's set-up of such a board
  makes no probe and no access before its first write to the device register (`$E0` to offset `$1C00`), and
  from then on reads registers. The coordinator reports that the driver's source says the same in a comment
  (first access to the drive's select register turns the ROM off); this session did not read that source and
  has it from the disassembly only.
- **RESET** must set it again, because Kickstart and the loader read the ROM again after every reset; a board
  that kept "registers" over a reset would fail at the second start exactly as revision 5 failed at the
  first. Fault bit 27 is that fault.
- **The 68030's caches** need nothing: the board answers the data port only and is never cached (section 1),
  so a read after the switch is a new read. The loader's copy of the driver lies in RAM.
- **A driver started by hand** (loaded from a floppy and bound to the board, as on 26 December 2026) writes
  the device register before it reads any register, like the driver from the ROM: the state is cleared by
  its first access. Kickstart's own use is unchanged: its nibble read of the boot image, offsets `$0008` to
  `$0FA6`, never came near the registers.
- **What changes for other programs:** a program that reads a register of the task file after a reset without
  having written one sees the ROM's byte, not the register. In `lide.rom` the bytes shown at the task file's
  addresses are all `$FF` (file offsets `$0800` to `$0FFF` are empty), so such a program sees an empty bus
  until it writes. The benches' own programs write `$E0` to the device register first.
- **"No card"** is unchanged: after the first write the task file answers as section 3 says for no card.
- **Kickstart 1.3 and 2** are not made worse: what they read before the loader runs is what they read before.

- **The ROM**: the byte at board offset `o` is the file's byte `o >> 1`, at even and at odd `o` alike. A word
  of the ROM so has the same byte in both halves. Kickstart reads the boot image by nibbles at even addresses
  from offset 8; the loader reads the driver at **even** addresses from `$2000` to `$E526` (25,236 bytes,
  measured; 2,048 of them inside `$2000` - `$2FFF`); nothing else reads it. Writes to the ROM do nothing.
- **The odd bytes stay the ROM's in both states**: a board whose boot vector says "odd" would be served, and
  every access the driver makes to a register is a byte at an even address, a word or a long word.
- A word or long word at an odd address is not made by the ROM's code. The model splits it into bytes and
  counts it (`odd_access`); the RTL must acknowledge it and need not match the model.
- A **long word** access is two word accesses, at `o` and at `o + 2`, the first in the upper half. For the data
  register that is two different words (the autoconfig registers' "second word is `$FFFF`" does not apply).
- Every access is acknowledged; there is no bus error on this board.

**The time of an access** (as built, `rtl/adapter/b64_ide.v`; revision 5, 22 December 2026, the owner's answer
to O-100). The data port waits for the board's answer however long it takes, and the board uses that:

- **The port's inputs go behind registers first.** The start of an access, the address's low 16 bits, the
  size, the write flag and the write data (52 flip-flops) are taken in every clock, and all of the board's
  logic works from those copies, one clock after the port. The registers have no enable: the port holds its
  outputs until the acknowledge (`docs/INTERFACE.md`), so the copies stand for the whole access, and nobody
  looks at them when no access runs. Which board an access belongs to (the compare of address bits 23 to 16
  with the board's place) is still decided in the clock of the request, in `b64_top.v`: one gate in front of
  the start's register.
- **Why.** Without the registers the core's address, size and write data ran from the core's own registers
  across the chip and through the board's decode of a step within one clock, and most of that path is wire.
  In the fullest build (FPU and IDE) it was the slowest path of one placement in eight, and with the 68030's
  MMU in the design it left 0.39 ns where the rule asks for about 0.5 (`docs/TRIAL_68030.md`, remedy 3). It
  is in every build with the board, with the 68020 as with the later 68030: one form to test.
- **The price: one clock for every access to the board**, ROM or register, read or write. No other access is
  touched. In clocks from the clock in which the port starts the access to the clock of the board's answer
  (the port's acknowledge to the core is one clock after that, as before):

  | Access | Clocks | Before revision 5 |
  |---|---|---|
  | One step: a byte or a word at the task file or the second channel; a byte or a word written to the ROM | 5 | 4 |
  | Two steps: a long word at the task file or the second channel, or written to the ROM | 8 | 7 |
  | A byte of the ROM read (also a word or a long word at an odd address) | 6 + L | 5 + L |
  | A long word of the ROM read | 10 + 2L | 9 + 2L |

  `L` is the SDRAM's time for the ROM's long word, from the clock in which the board asks to the clock in
  which the word is there.
- **"A status change is there in the clock of the access that causes it"** (section 3) holds as before: the
  step that writes a command or takes a block's last word sets BSY in its own clock, and the next access's
  step is at least four clocks later.
- **The core's reset** drops an access that is under way, as before. An access that the port starts in a clock
  in which the core's reset is active is not taken (the start's register is held clear by it), as before. A
  register of the task file is written in the clock of its step, which is now the second clock after the
  port's start and was the first: a reset that falls before that clock leaves the register as it was.

**The held read of the status register** (revision 7, 27 December 2026; the answer to O-352) [L, M].

*Why.* For every block the driver reads the status up to 1,000 times, one read after the other, and if DRQ has
not come by then it asks timer.device for 1 ms and sleeps (`docs/STUDY_IDE.md` section 8.2). On this
processor the 1,000 reads last 0.31 ms; a block of four sectors takes the card 0.78 ms at its clock and a
real card longer, so the driver slept once for every block, and the machine came back to it 1.79 ms later:
four fifths of a block's time (measured, the log of 26 and 27 December 2026). The board cannot make the
card faster, but it can make the 1,000 reads last longer: while the disk is busy it answers a read of the
status late.

*The rule.*

- **Which access is held.** A **read** of the **status register** (offsets `$1E00` - `$1FFF`: a byte at an
  even address, or a word), in the state in which registers are read (after the first write to a register),
  with a card that has started, drive 0 selected, and **BSY set**. Nothing else.
- **For how long.** The step of the access (section 2's table: the clock in which a register is read) is
  repeated while BSY is set, **at most 1,023 times**. The access is then answered as always, with the status
  as it stands in the step's **last** clock. So a held read is answered `5 + h` clocks after its start, with
  `h` from 0 to 1,023: **at most 1,028 clocks, 12.08 microseconds**, whatever the card does. The count starts
  anew with every access. 1,000 such reads and the driver's own instructions between them last 12.3 ms.
- **When it ends early.** In the clock after BSY ends, for whatever reason: DRQ for a block, the end of a
  command, an error, a time-out of the card's side, the RESET line (which drops the command). The read then
  gives the new status (`$58`, `$50`, `$51`, `$71`; after RESET `$50`, or the ROM's byte if the answer is
  made after the RESET: see below). **A read never gives `$80` when BSY has ended before its last step**, and
  never gives anything but what a read without the hold, begun five clocks before the answer, would give:
  the model has no clock and is not changed.
- **The core's reset** drops a held access as it drops any other (no answer). **The RESET line** ends BSY and
  with it the hold; in the whole design the core is in reset then, too.
- **What is never held:** a write of any kind; a read of the data register, of the error register, of sector
  count, of the three LBA registers and of the device register; a **long word** read that covers the status
  register (its two steps are taken as before, three clocks apart: the driver uses four of them as a short
  delay before a command and they must stay short); every access to the second channel and to the ROM
  (also the status register's address while "the ROM is everywhere", and a byte at its odd address); the
  status with drive 1 selected (`$01`), with no card (`$FF`), and while the card starts after power-up
  (`$80`: nothing is gained there, and the driver's 10 s wait for a new drive, which reads 100 times and
  then sleeps, would last longer for nothing).
- **Where it helps.** The driver's wait for DRQ before each block of a read and of a write, and its wait for
  "ready" before a command (after a write BSY stays until the card has stored the last block and its status
  has been read; after a read the stream is closed in the background and the next command waits with BSY).
  Both loops are "1,000 reads, then 1 ms".
- **The length, and why 1,023.** With `h` at most 1,023 the driver's 1,000 reads cover 12.3 ms. The bench's
  card needs 0.78 ms for a block of four sectors. A real card needs longer and is not regular: some hundreds
  of microseconds before the first block of a read, and after each written sector a busy time of 0.1 to a
  few milliseconds, with now and then a pause of tens of milliseconds. The owner's card wrote at 642 KB/s
  where the bench's wrote at 731 with the same timer wait: about one written block in five missed the first
  wait (2.1 ms) and took a second one. 12 ms covers four written sectors of 2.8 ms each. A block that takes
  longer still costs what every block cost before revision 7: one sleep, then the next 1,000 reads. A shorter
  hold (2 microseconds, O-352's first figure) would cover the bench's card and not a real one's writes. A
  longer one buys nothing but latency (next point).
- **The bound at the test speeds (revision 8, session B1, 28 December 2026).** The bound is a time, not a
  number of clocks. A build of a test speed (`B64_FAST`: 16x, 20x, 22x of 7M) gives the board its bound in
  clocks of that speed, the fewest that last as long as 1,023 clocks do at 12x (`HOLD` of `b64_ide.v`, from
  `IDE_HOLD` of `b64_top.v`; `syn/fast/idcheck.py` checks it in nanoseconds):

  | Speed | Clock | `HOLD` | The longest hold | The longest access | 1,000 held reads |
  |---|---|---|---|---|---|
  | 12x | 11.75 ns | 1,023 | 12.02 us | 1,028 clocks, 12.08 us | 12.3 ms |
  | 16x | 8.81 ns | 1,364 | 12.02 us | 1,369 clocks, 12.06 us | 12.2 ms |
  | 20x | 7.05 ns | 1,705 | 12.02 us | 1,710 clocks, 12.05 us | 12.2 ms |
  | 22x | 6.41 ns | 1,876 | 12.02 us | 1,881 clocks, 12.05 us | 12.2 ms |

  With 1,023 clocks at every speed the driver's 1,000 reads would have covered 9.0, 7.2 and 6.6 ms at 16x,
  20x and 22x in place of 12.3 ms, while a block takes the card *longer* there than at 12x, because the
  card's clock is a whole fraction of the system clock (a bit is 8 clocks: 14.2, 17.7 and 19.5 MHz against
  21.3 MHz at 12x; `docs/ADAPTER_SPEC.md` 12.5): the faster the processor, the sooner a slow card would have
  met the driver's sleep again. The worst added interrupt latency is the same 12.02 us at every speed.
  Everything else of the rule is unchanged, and a 12x build is the circuit of revision 7 (the counter of ten
  bits, its end where all ten are set).
- **What it costs: the processor is held in the access**, as it is in every access that waits (a cycle on
  the Amiga's bus is 0.56 microseconds and more). An interrupt is taken between two instructions, so **an
  interrupt that arrives during a held read is taken up to 1,023 clocks (12.02 microseconds) later than
  without the hold**, once: the next read of the driver's loop is a new instruction. That is the worst added
  interrupt latency, and it is fixed. For scale: a 68000 at 7.09 MHz takes 22 microseconds for a signed
  division. While the driver polls it does not sleep, so other tasks run less during a transfer than they
  did (they ran during the 1.79 ms of every block); that is how a driver that polls behaves on a drive that
  answers within its 1,000 reads.
- **What does not wait.** The held access is the data port's, to the adapter's own board; it is not on the
  Amiga's bus. The SDRAM's refresh, the queue of Chip RAM writes, instruction fetches and a second bus
  master's request for the bus go on during it as during any access to the adapter's boards (tested, section
  11).
- **The driver's own time limits** count rounds of "1,000 reads and 1 ms", not time, so a round that is
  held lasts up to 14 ms and not 2: its 5 s for a block's DRQ would be 70 s, its 3 s for "ready" 42 s. Neither
  can be reached through the board: the card's side gives up a read's block after 200 ms and a write's busy
  time after 1 s (section 7) and ends BSY with an error then.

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
| `$71` | A write failed at the card (DF and ERR): the card refused a sector, or its status after the write says that one failed (section 4) |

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
| `$E7`, `$EA` | FLUSH CACHE, and EXT | Nothing, no error: **nothing is ever held back when it is taken** (a command is taken only when BSY is clear, and after a write BSY ends only when every sector is on the card and the card's status has been read: "Data safety" below) |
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
- **Data safety, and when DRQ comes in a write (revision 9).** With two buffers (section 6) the disk asks for
  the next block of a write (DRQ, status `$58`) as soon as it has room for it, which is while the block
  before is still on its way to the card. That is the only thing reported early, and it is not a report of
  anything being stored. **What "done" means is unchanged:** after the last block of a write command BSY
  stays set until the card has taken every sector of the command, has left its busy state after the stop
  byte, and its status has been read and says that nothing failed; only then does the status read `$50`. No
  sector of a command is still in a buffer when its command reads as ended, so there is nothing for FLUSH
  CACHE to do, and a power cut after `$50` loses nothing the driver was told was written. **A card error in
  an earlier block is reported in the middle of a later one:** DRQ ends at once (words written after that
  are dropped, as every word written without DRQ is), status `$71`, error `$04`, the command is over. A host
  that waits for the card to come to rest before it looks at the status sees exactly what the model says
  (the block that failed, `$71`, no further DRQ); a host that does not wait may have been asked for one
  block more first. In a read the next block is fetched while the host empties the one before; an error in
  it is shown when the host has taken the block before, not sooner, as the model says. **Never more is read
  from the card than the command asked for**, and no sector reaches the host before its check sum was right
  (section 7).
- **A card error**: in a read, status `$51`, error `$40` (UNC), no DRQ; in a write, status `$71`, error `$04`.
  The command ends there.
- **A write that the card takes and then fails** (since revision 4; the owner's answer to O-79, 21 December
  2026). A card answers each sector with "taken" or "refused"; what becomes of a sector it took, while it
  programs it, is only in the card's status, which the disk reads once after the command's last block
  (section 7). **What the Amiga side sees:**
  - *The card refuses a sector* (as before): the command ends at that block. Status `$71` (DRDY, DF, DSC,
    ERR), error `$04`, no DRQ for a further block.
  - *The card took every sector and its status then shows an error* (or the card does not answer the
    question, or is still busy a second after the write's end): every block of the command is asked for and
    taken as in a good write, with status `$58` between blocks and no error shown; after the last block BSY
    (`$80`) stays set until the card has answered; then, in the clock in which BSY ends, **status `$71`,
    error `$04`**, the same two values as for a refused sector. `$50` is never shown in between.
  - The other registers do not change and do not say which sector failed. The sectors the card did store
    are stored; which one failed is not known to the disk (the card's status has no address).
  - The next command that is taken clears status and error, as after every error. The card's status is
    cleared by being read, so the error of one write is not reported for the next. A RESET during the
    command drops the command and its error; the card's status is still read (and so cleared) when the
    stream is closed.
  - The debug channel's line shows `sdc=40` from then on (a write failed), until the FPGA is loaded again.
  - **What lide.device 40.12 makes of it: nothing.** Its write routine returns "good" in both cases that
    were run (the failed sector in the command's last block; in the first of the two commands of a write
    of 300 sectors), because it does not read the status after a command's last block [L] (measured:
    `tb/ide/lide_run.c`, and on the core in `tb/ide/fw/idetest.c`). The error is in the task file for a
    host that looks, and in the debug channel; the Amiga's user is not told. This is the same as for a
    refused sector in a command's last block, and is the driver's behaviour, not the board's. Whether the
    board should do more (hold the error over to the next command, which the driver would see) was a
    question for the owner (the log, 21 December 2026, O-82). **Answered on 21 December 2026: "go with
    the recommendation on O-82".** The board stays as built: the error is in the task file and on the
    debug line (`sdc=40`), and the README tells the tester to look there. The owner reports the
    behaviour to the driver's author. Holding the error over is **not built**. ATA/ATAPI-6 asks the host
    to read the status after every block of a PIO write, the last one too (its 9.6, state HPIOO0; the
    log, 22 December 2026), so the board does what the standard asks of a device here (its 9.6,
    transitions DPIOO0:DI0 and DI1; 8.60.6 and 8.62.6).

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
| 53 to 58 | 0 | **Revision 9:** not valid and zero (they were `$0001`, the geometry again and cylinders x 1008). The driver reads none of them, ATA-6 calls them obsolete, and the register that held the product is saved |
| 59 | `$0100` + the block size | After SET MULTIPLE MODE; zero before |
| 60, 61 | `S`, at most `$0FFFFFFF` | The driver uses 48 bits only when this reads `$0FFFFFFF` and word 83 has bit 10 [L] |
| 80 | `$0040` | |
| 83, 84, 87 | `$4400`, `$4000`, `$4000` | Bit 10 of word 83: the 48-bit commands |
| 86 | `$0400` | |
| 100 - 103 | `S`, 64 bits | The driver reads words 100 to 102 |

The driver reads only words 1, 3, 6, 10 to 13, 23, 24, 27 to 38, 47, 49, 60, 61, 83 and 100 to 102 [L]. The
serial number is a constant in the first build; the card's own serial number can replace it later.

**Against ATA/ATAPI-6** (T13/1410D revision 3a, checked on 21 December 2026). Confirmed: the status and
error bits, the signature after a reset, the command codes of section 4, a sector count of 0 meaning 256 (and
65,536 for the 48-bit commands), SET MULTIPLE MODE, the strings' byte order, words 47, 49 (bit 9), 59, 60, 61,
80, 83, 84, 86, 87 and 100 to 103, and the two bytes each of the 48-bit registers. Words 0, 1, 3, 6, 53 and 54
to 58 are obsolete in ATA-6 and could not be checked there. **Where this table is not what ATA-6 asks, and
stays so for now** (the driver reads none of these words; the model is the reference; question O-76 in the
log):

- Word 50 should be `$4000`; it is 0.
- The disk takes FLUSH CACHE and FLUSH CACHE EXT, so words 83 and 86 should also have bits 12 and 13
  (`$7400` and `$3400`), and words 82 and 85 the power management bit.
- Word 49 says "no DMA"; ATA-6 makes DMA mandatory. This is how a CompactFlash card in its plain mode
  answers, and it is deliberate: the board has no DMA.
- Words 53 (bit 1) and 64 to 68, the PIO modes, are zero although SET FEATURES takes PIO modes 3 and 4.
- After an error ATA-6 puts the failing sector's address in the LBA registers; this disk does not (section 4).

## 6. The sector buffer

**Revision 9: two blocks, as a ring of eight sectors** [M]. Two block RAMs (2,048 words of 16 bits; one RAM
holds the upper bytes and one the lower). The host has one port and the card's side the other, so both work
at the same time. The sectors of a command pass through the ring in order: the card's side has a place where
it puts (a read) or takes (a write) the next sector, the host a place where it takes or puts the next word,
and a count of the sectors that lie between them (0 to 8).

- **A read.** The card's side fetches sector after sector while the ring has room and the command has
  sectors left; it never fetches a sector the command did not ask for. DRQ is set when every sector of the
  host's next block is in the ring **and each one's check sum was right** (section 7). The host takes the
  block; with its last word DRQ ends, and BSY is set if the command has more sectors, for the one or two
  clocks until the next block is found complete or for as long as the card needs. So while the host empties
  one block the card fills the other.
- **A write.** DRQ is set when the ring has room for the whole next block. With the block's last word its
  sectors belong to the card's side, which sends them one after the other; meanwhile DRQ comes again for the
  next block if there is one and room for it. After the command's last block BSY stays set until section
  4's "done". A block is never sent to the card before the host has given all of it.
- **An error from the card** ends the command (section 4): in a read when the host has taken the blocks
  that were complete before it; in a write at once.
- **RESET** drops what is in the ring: a sector that is with the card at that moment is finished, the rest
  is not sent, the stream is closed (as before, for the one buffer).
- IDENTIFY DEVICE's words are not in the ring: they are made as they are read.
- The block RAMs' output is slow, so a word passes a second register on its way to the host and is given
  only when DRQ has been set for two clocks, as before; the card's side takes its byte through a register
  of its own.

**Revision 12: the stream that stays open, and reading ahead** [M]. Until revision 11 a read command's
stream was closed when its last sector had been fetched, and the next read opened a new one: the card's wait
before a stream's first block (1.0 ms on the owner's slowest card in SPI mode) was paid by every command. Now:

- **After a read command that ended without an error the stream stays open**, and the card's side goes on
  fetching the sectors that follow into the ring while there is room (eight sectors at most, less what the
  host has not taken) and the card has sectors left. It never asks the card for a sector behind its last one.
- **A read command that begins at the sector after the last one the host was given** (the 48 bits of its
  address equal the end of the read before) **continues**: the ring, its places and the stream are kept, and
  DRQ comes as soon as the block is complete, which is at once if it was read ahead.
- **Every other command ends it first**: a read elsewhere, every write, IDENTIFY DEVICE, and every command of
  section 4's lists. The request that is with the card is finished, the ring is emptied, the stream is closed
  (CMD12), and only then is the command looked at. A RESET ends it in the same way. So **nothing that was
  read ahead can be given to the host after anything was written**: a sector reaches the card only through
  a write command, and a write command empties the ring before its first sector moves. There is no other
  way to the card (the FPGA being loaded anew starts everything again).
- **An error while reading ahead is not an error of any command**: the ring is emptied and the stream closed,
  and nothing is shown. If the host then asks for that sector, it is fetched again and its error, if it
  still has one, is the command's.
- The light: the request line is high while a sector is read ahead, as for any sector; reading ahead ends
  within about eight sectors of the command's end, inside the flash the command made. The stream is not closed by a timer
  (that would flash the light with nobody using the disk); it stays open until the next command that does
  not continue it.
- The parameter `RA` of `b64_ide` (1 in every build; 0: every command opens and closes its own stream, as
  until revision 11) is there for the comparison of section 12.

What the host can see of this is time only. A command that continues is answered sooner; a command that
does not continue waits for the sector that is being read ahead (one sector's time at most) and for CMD12,
which until revision 11 ran in the background after the read.

A block is still at most four sectors (word 47): the driver's own rule for a block is not changed, and with
the ring a larger block would gain nothing.

**Until revision 8** there was one block RAM of 1,024 words, used by one side at a time: the card's side
while BSY was set, the host's while DRQ was set. The card's clock stood still while the host emptied or
filled it.

## 7. The SD card, in SPI mode [G]

Pins (`syn/adapter/base64_revc.lpf`): `sd_clk`; `sd_cmd` is the card's data input; `sd_d[0]` its data output;
`sd_d[3]` its chip select; `sd_d[1]` and `sd_d[2]` stay inputs with their pull-ups. Every pin has a register at
the pad. The first step is SPI mode (the owner, O-66); SD mode with four data lines is a later step.

**The disk light** (session L1, 28 December 2026). The module's red LED flashes while the disk asks the card for
a sector or for the end of a stream (`sd_req`), reads and writes alike: one flash of 73.9 ms for a single
access, 6.8 flashes in a second during a long transfer, dark otherwise and during the card's start-up. It only
listens to that one line. The whole of it is `docs/ADAPTER_SPEC.md` section 15.2.

**Clock.** Start-up at the system clock divided by 256 (332 kHz; the card wants 100 to 400 kHz). Afterwards
divided by 4: 21.28 MHz (the card allows 25 MHz without a speed switch), which is 2.66 MB/s before the
blocks' overhead.

**Start-up**, once after power-up (the card keeps its state over the Amiga's RESET):

1. At least 1 ms, then at least 74 clocks with chip select high and the data line high.
2. CMD0 with chip select low. Answer `$01`: a card. No answer in three tries: **no card**.
3. CMD8 with `$000001AA`. An "illegal command" answer: a card of the first version; otherwise the four bytes
   must come back.
4. CMD55 and ACMD41 (with the high-capacity bit for a card of the second version), repeated until the answer
   is `$00`; given up after 1.5 s (a card may take a second, and the host's limit has to be more than that).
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

**The card's status after a write** (since revision 4; the owner's answer to O-79). When a write stream has
been closed (by the stop byte, or by CMD12 after a refused sector) and the card is no longer busy, the card is
let go for a byte and asked for its status: **CMD13**, whose answer is two bytes. The first is the answer
byte of every command; the second holds the errors of the programming (a general error, an error of the
card's controller, its error correction failed, a write to a protected area, out of range). **Both bytes zero:
the write is good. Anything else, or no answer within 16 bytes: the write failed** (section 4 says what the
host sees), and the debug channel's count of write errors goes up by one (not a second time for a write whose
sector the card had refused: that was counted then). A card that is **still busy 1 s after the stop byte** is
not asked (a busy card's zeros would read as "good"): the write failed, and a time-out is counted. Reading
the status clears it in the card. It is read once a stream, which is once an ATA write command; a status
read inside a stream is not possible (only a block, the stop byte and CMD12 are). Not after a read: a read's
errors come in place of its data.

**The card's clock, the sampling point and the check sums (revision 9)** [M, G; the board's own figures are
in `docs/SDHS_TEST.md` section 8]. This replaces "Clock" and the paragraph on check sums above where they
differ.

*Three rates.* A bit is a whole number of system clocks, the card's clock low in its first half and high in
its second; the data to the card changes when its clock falls, half a bit before the edge at which the card
takes it.

| Speed | Start-up (a bit of 256 or 512 clocks) | The slow clock (a bit of 4 or 8 clocks) | The fast clock (2 or 4 clocks) |
|---|---|---|---|
| 12x, 85.13 MHz | 332 kHz | 21.28 MHz | **42.56 MHz** |
| 16x, 113.5 MHz | 222 kHz | 14.19 MHz | 28.38 MHz |
| 20x, 141.9 MHz | 277 kHz | 17.74 MHz | 35.47 MHz |
| 22x, 156.1 MHz | 305 kHz | 19.51 MHz | 39.02 MHz |

The limits: 400 kHz while the card starts; 25 MHz for a card in the mode it starts in; 50 MHz for a card
that has switched to high speed. **No rate of the table is above 42.56 MHz**, the rate at which the owner's
cards were read on the board (bench test 0f), and none above 50 MHz. **The fast clock is used with a card
that has not switched as well** (two of the owner's three cards refuse the switch in SPI mode, and one of
them read 6.5 GB at 42.5 MHz without an error): that is outside the specification by the owner's decision
(`docs/SDHS_TEST.md` section 9), and it is why nothing is taken on trust at that clock: the sampling point
is searched on the card itself, every block is checked, and one error ends the fast clock for good.

*The check sums.* After CMD8 the board sends **CMD59** (check sums on). From then on:

- **Every command carries its CRC-7**, calculated as it is sent (the six constants of the first build are
  gone), and the card refuses a command whose sum is wrong. A wrong sector number can no longer be taken.
- **Every block the board reads is checked against its CRC-16**: each sector, and the registers and the
  switch status of the start-up. A sector is written into the ring as it arrives, but it counts as fetched
  only when its sum was right; DRQ is never set for a block with a sector that was not.
- **Every sector the board writes is sent with its CRC-16**, and the card answers each one with "taken",
  "check sum wrong" or "write error". Anything but "taken" is a refused sector.
- A card that does not take CMD59 (it must, by the specification) is used all the same: its reads are
  checked as above, and **it is never written at the fast clock**, because it would not check what it is
  sent.

So, against the question "can a wrong bit reach the driver as good data": **a read** cannot, unless the
wrong bits also fit the 16-bit sum (one damaged block in 65,536); **a write** cannot reach the card's store
as good data, on the same terms, because the card checks before it stores; **a command** is covered by 7
bits. The answers of the card (one byte, or two for the status) have no check sum in the card's protocol: a
misread answer is taken as a failure, never as a success, except for the single value that means success.
What happens to a sector inside the card after it was taken is in the card's status, read after every write
as since revision 4.

*The switch to high speed.* After the size is known, still at the start-up clock: **CMD6** with the order
for function 1 of group 1 and every other group left alone. A card that answers it sends 64 bytes of
status; if the field for group 1 says 1 the card has switched. A card that does not know the command, says
no, or whose status block cannot be read is left as it is. Either way the search below decides; the switch
only changes where the card's good moment lies.

*The sampling point.* The card's data line is taken at the pin on both edges of the system clock. A
**point** is a moment counted in half system clocks from the clock in which the card's clock falls at the
start of a bit: point 0 is that edge, the card's clock rises at point N for a bit of N system clocks, and
point 2N is the start of the next bit. A point later than the bit's end costs clocks between bytes (a byte
ends when its last bit has been taken).

*The slow clock's point is fixed*: point 3 at 12x (a bit of 4 clocks) and point 6 at the other speeds (a bit
of 8), which is 17.6 ns to 26.4 ns after the falling edge of the card's clock and half a system clock or more
before the next one. It is the point the board has read its cards with since revision 3 (35 ns after the
edge that made the bit, then; the card's bit is still there, because a card holds its bit until the next
falling edge). There is no search at the slow clock: the first form of revision 9 had one, and it was taken
out for its cells (the log, 28 December 2026).

*The search*, at every start-up, **at the fast clock only** (points 0 to N + 2 of a slow bit's N clocks: 0
to 6 at 12x, 0 to 10 at the other speeds), from the earliest point on:

- At each point the card is asked 16 times for a register, its CSD and its CID in turn (16 bytes and a
  CRC-16 each, which are never all alike, whatever is stored on the card). The point is **right** if all 16
  came with the right answer byte, the block's start within 16 bytes and the right check sum.
- After a read that went wrong the card is not let go and not sent a command: with the card still selected
  the clock goes back to the start-up rate, where it can always be read, and bytes are clocked until 15 in
  a row were `$FF` (a block that was under way has then gone by). Only then is the card let go and the next
  read begun (`docs/SDHS_TEST.md` section 7 says why).
- **The first row of right points that is long enough is taken, and its middle is the sampling point.** Long
  enough is three points at 12x and five at the other speeds: 11.75 ns at 12x, 12.8 to 17.6 ns at the
  others. The chosen point then has a right point on each side at 12x (5.9 ns away) and two on each side at
  the other speeds (6.4 to 8.8 ns). The search stops at that row; later points are not tried.
- No such row: the card is used at the slow clock only.

*The fall-back.* Reads use the fast clock when the search found a point. **Writes use it too, but only with a
card that took CMD59** (the parameter `WFAST`, `SDC_WFAST` of `b64_top`, 1 since 28 December 2026; with 0
every write is at the slow clock, as in the first file of revision 9, set 5). The board showed it first:
bench test 0g wrote 65,536 sectors at 42.5 MHz to the owner's four cards on the module alone, 8 runs of 8
right, no wrong byte and no fall-back (the log, 28 December 2026). What that test does not show (another
module, the module in the Amiga, heat) is covered by the rule that follows, as it is for reads: the card
checks every written sector's CRC-16, and one refusal ends the fast clock. When a transfer at the fast clock goes wrong (the answer to the read or write command is
not "good", **which may also be the card's own refusal: the board cannot tell the two apart, so that too costs
the fast clock**; a block's start is not as it must be or does not come in 200 ms, a check sum is wrong, the card
does not take a written sector or does not answer it, or stays busy for a second):

1. The clock goes to the start-up rate with the card still selected. A write stream is sent the stop byte;
   bytes are clocked until 15 in a row are `$FF`; a stream is then ended with CMD12, and the bytes are
   waited for again; the card is let go.
2. **The fast clock is not used again until the FPGA is loaded anew**, for reads and writes alike. The
   debug line says so.
3. The same sector is asked for again at the slow clock, with a new stream that begins at that sector. The
   host sees nothing of it but the time.
4. If it goes wrong at the slow clock as well, it is the card error of section 4, as before.

A sector that the card took before a later one went wrong stays taken; what became of it is in the card's
status at the command's end, as always.

*Time-outs* are counted in units of 4,096 system clocks (48 us at 12x) and are up to one unit longer than
their names: 200 ms for a block's start, 1 s for a busy card, 1.5 s for ACMD41, 2 ms before the first clock.

*What the card's side does not do:* it does not start the card again (a card that is pulled out and put
back stays gone until the FPGA is loaded, as before; its reads then end with the card error after the
attempts above, about 0.4 s for the first and at once afterwards); it does not go back to the fast clock;
it does not read ahead past a command.

*Old cards.* A card of the first version (no CMD8), and one that counts in bytes, go the same way: CMD59,
CMD6 (refused or not known), the search. A card that is right at no fast point stays at 21.28 MHz and is
then exactly the card of revision 8, with check sums.

**Pins.** `sd_d[0]` (the card's data out) goes to a pin input that takes both edges (`IDDRX1F`); nothing
else changed at the pins. `sd_d[1]`, `sd_d[2]` are still inputs.

**The debug line** (field `sdc` and the digit after it, which was `ab`): `sdc`'s lower five bits are, with a
card, the fast clock's sampling point (0 when there is none), and without one the state in which the
start-up stopped, as before. The digit `sp`: 8 the fast clock is in use, 4 the card has switched to high
speed, 2 a transfer went wrong at the fast clock and the board has fallen back, 1 the card checks check
sums. A healthy card at the fast clock: `sp=9` or `sp=D`.

**As built** (`rtl/adapter/b64_sdspi.v`, 21 December 2026), where it differs from the text above or adds to
it:

- **The source.** The SD Association's simplified specification could not be fetched: its download asks the
  reader to accept a licence agreement, which is the owner's to accept (the log, 21 December 2026). This
  section and the RTL are therefore **from general knowledge of the card's SPI mode, not checked against the
  text**, and bench test 0d is the first real check. Three bytes the list above did not name are sent, as
  that knowledge says: a byte of `$FF` before the first `$FC` of a write, a byte that is not looked at after
  CMD12, and a byte after the stop byte `$FD` before the card's busy state is looked at.
- **Pins.** In the build with the board the socket's D3 is the port `sd_cs_n` (the same ball, G12); the pin
  table of that build is made from `syn/adapter/base64_revc.lpf` by `syn/a19/build.sh`. The clock is high in
  the second half of a bit. The data to the card changes one system clock after the bit's start, 11.75 ns or
  more before the rising edge and three clocks after it; the card's data is taken one system clock before the
  falling edge, 35 ns after the edge that made it.
- **A read's stream is closed in the background**: after the last sector the disk is ready at once, and CMD12
  goes to the card while the host works. A command that comes before the card is free waits with BSY.
- **CMD25 is sent when the first block is complete**, not when the ATA command is taken: a write that the
  host never fills then opens nothing on the card.
- **A write keeps BSY** until the stop byte is sent and the card has left its busy state.
- **Time-outs**: 200 ms for a read's start byte, 1 s for a write's busy state, **1.5 s for ACMD41** (it was
  1 s in the first build; changed after the check against the specification, below). The start-up waits 2 ms
  before its first clock.
- A card whose size does not fit 32 bits of sectors, or is zero, is "no card".

**As built in revision 9: a program in a block RAM** (`rtl/adapter/b64_sdspi.v`, `tools/ide/sdrom.py`; session
D2, 28 December 2026). The first form of revision 9 was the machine of revision 8 grown by the search, the check
sums and the fall-back, as states in logic. It came to 1,545 to 1,687 cells where revision 8 had 893, and the
68030 build with the FPU no longer fitted the FPGA (24,425 cells asked for, 24,288 there). The second form,
which is what is built, has three parts:

- **a bit engine**: a byte out and a byte in at one of the three rates, the card's clock, the two pin inputs
  and the sampling point, the two check sums (seven and sixteen flip-flops, a bit a step);
- **registers**: the sector's number, the counters and time-outs, the point being tried and the row of right
  points, what was found;
- **a program of 379 words of 36 bits** in one block RAM (512 words). A word says which byte is sent (`$FF`, a
  constant, a byte of the sector number, the check sum, a byte of the ring), whether it is repeated to the
  end of a block, one of 41 conditions on the byte that came or on the registers, where the program goes when
  the condition holds, and one of 38 small actions when the word ends (take a byte into a register, start a
  time-out, give `ack`, and so on). A word takes three clocks besides its byte (the block RAM is read through
  two registers); at the fast clock a byte is eight clocks, so nothing waits for the program inside a block,
  where one word repeats.

`tools/ide/sdrom.py` is the program's source and its assembler: it writes the table between two marked lines of
`b64_sdspi.v`, and `sdrom.py --check` (part of `make -C tb/ide rtl`) fails when the table in the file is not the
program. The card's side is **667 cells and one block RAM** in the 68030 build (893 cells in revision 8, which
did less). What the program does is this section, to the letter; where the two differ, the tests of section 11
are the judge. Two things the program does that the text above leaves open: after a transfer has gone wrong at
the fast clock the card is brought to rest at the start-up rate, slowly (the stop byte for a write stream, bytes
until fifteen in a row are `$FF`, CMD12, the bytes again), and a block the card **refuses** at the fast clock
(its answer says "check sum" or "write error") counts as "gone wrong at the fast clock" like a time-out does:
the fast clock is given up and the block is sent again at the slow clock, where the card's answer is final.

A simpler first form is allowed if the trial build wants it: one CMD17 or CMD24 a sector. It costs speed, not
correctness, and the model does not see the difference.

**Card errors** become the ATA errors of section 4 and are counted for the debug channel (reads, writes,
time-outs, the last answer byte).

**Checked against the SD Association's specification** (Physical Layer Simplified Specification, version 9.10;
21 December 2026, the log of that day has the whole list; section numbers are the specification's):

- **Agrees:** the start-up's order and its commands (6.4.1.1, 7.2.1, 4.3.14); which commands need a check sum
  and the six constants of the RTL (7.2.2, 4.5); the answers and how busy looks (7.3.2); the start bytes `$FE`
  and `$FC`, the stop byte `$FD`, the card's answer to a block and CMD12 after a refused block (7.3.3); the
  clock limits (4.4); the time-outs of a read and of a write (4.6.2: 100 ms and 250 ms, 500 ms for SDXC, are
  the least a host must wait); the two layouts of the size register (5.3.2, 5.3.3).
- **Changed: the limit for ACMD41 is 1.5 s**, not 1 s. A card may take up to a second from the first ACMD41,
  and the host's limit has to be more than a second (4.2.3, 6.4.1.1). The RTL counts from CMD8's answer, a few
  milliseconds earlier. In the bench a card that is ready 1.2 s after its first ACMD41 is taken, and one that
  never is, is given up after 1.46 s of ACMD41; the first build gave both up after 0.98 s.
- **Not done in revision 3; built in revision 4** (the owner's answer to O-79 on 21 December 2026: "yes"; "The
  card's status after a write" above). What revision 3 lacked: the status is not read after a write (CMD13). The
  card's answer `$E5` to a block says that the block arrived; an error while the card programs it (write
  protection, a failed ECC, a general error) shows only in the status, which the specification says a host
  should read (7.2.4).
- **A choice that stands:** the check sums stay off (7.2.2 says a host should switch them on; a card must
  work either way). Bench test 0d counts wrong check sums of a real card at these pins.
- **Still general knowledge:** the simplified edition leaves the SPI timing diagrams out (its 7.5), so the
  three extra bytes named under "The source" above, and how many bytes a card may wait before an answer (the
  RTL waits for up to 16), are not in the text that was read.
- **To know for any program on these pins:** a card keeps "out of range" in its status until the status is
  read (4.10.1). Bench tests 0d and 0e read behind the card's end on purpose and read the status right after.

## 7A. The SD card in its own mode (revision 12) [G, SD]

Section 7 is SPI mode and stays true for the way back. This section is the card's own bus, which is what the
board uses first. Sources: general knowledge of the card's bus, bench test 0h's engine and model (this
project's own, `docs/STUDY_IDE.md` 9.9), and the SD Association's Physical Layer Simplified Specification,
version 9.10 (**[SD]**: its sections 3.6, 4.2, 4.3, 4.4, 4.6, 4.7, 4.9, 4.10 and 7.2.1 were read for this
revision, by page text extracted into `build/` and deleted afterwards; nothing of it is copied). The
simplified edition leaves out the timing diagrams of the bus, so the numbers of clocks between a command, its
answer and a block are general knowledge and **are for the board to show**.

**Pins** (`syn/adapter/base64_revc.lpf`: the clock J12, the command line H12, the data lines K12, L12, F12,
G12, each a 3.3 V pin, the command and data lines with the FPGA's pull-up). The clock is an output with its
register at the pad, as before. **The command line and the four data lines are two-way pins**: each has an
input register at the pad that takes both edges of the system clock (`IDDRX1F`), an output register and an
enable. A pad of this FPGA cannot hold the both-edge input and a plain output register together (tried:
`build/padt`), so the five output registers and the enables are in the logic beside the pads, and what they
add to the output's delay is for the board to show (the search below is made on the card's answers and does
not cover the board's outputs; the card's own check of every written block does). A line is driven only
while the board sends on it; otherwise the pull-ups hold it.

### 7A.1 The bus, as the board uses it

- **A command** is 48 bits on the command line, the first two 0 and 1, six bits of number, 32 of argument, a
  CRC-7 and a 1. The board drives the line for these and lets go.
- **An answer** comes on the same line: a 0 some clocks later, 48 bits in all with a CRC-7 (the answers to
  CMD2 and CMD9 are 136 bits, with a CRC-7 of their own over the 120 bits behind the first eight; the answer
  to ACMD41 has no check sum). The board clocks one bit at a time until the 0 comes (255 bits at most),
  then takes the rest by bytes. **Every answer that has a check sum is checked.** A card does not answer a
  command whose check sum was wrong or which it does not allow [SD 4.6.1]: no answer is a failure.
- **A block** is on data line 0 alone, or on all four: a 0 on each line used, the data (with four lines a half
  byte a clock, the upper half first, bit 3 on line 3), **16 bits of CRC-16 for each line, of that line's
  bits**, a 1. The card may begin a block it sends while its answer is still on the command line. The board
  cannot listen to both: **for a command that is answered with a block (CMD18, ACMD13, CMD6) it does not read the
  answer and watches data line 0 for the block's start**. What such an answer would have said (a refusal) is
  then seen as a block that does not come (200 ms).
- **A block the board sends** (a write) is answered on data line 0, two clocks or more after the block's
  end: a 0, three bits (010 taken, 101 its check sum was wrong, 110 a write error), a 1; then the card holds
  the line low while it is busy.
- **The clock stops, low, whenever the board has nothing to move**, also between two blocks of a stream: a
  card may be stopped there for as long as the host likes. After a command without an answer, after an
  answer, and after the answer to a written block the board gives eight clocks more before it stops [SD
  4.4]; after a block of a read stream it stops at once, because the next block may follow eight clocks later.

### 7A.2 The clock, the sampling point and the check sums

The three rates of section 7 and their limits are unchanged (332 kHz, 21.28 MHz and **42.56 MHz** at 12x;
at 16x, 20x and 22x a start-up of 222, 277 and 305 kHz, a slow clock of 14.19, 17.74 and 19.51 MHz and a
fast clock of 28.38, 35.47 and 39.02 MHz). So are the points: all five inputs are taken at both edges, one
point serves all five, the slow clock's point is fixed (point 3 at 12x, 6 above), and the fast clock's
point is searched at every start-up: at each point from the earliest on, 16 reads of the card's status
register (ACMD13: a command with an answer that is checked, a second command, and a block of 64 bytes on
all the data lines in use, each line's CRC-16 checked); the first row of right points that is long enough
(three at 12x, five above) gives its middle; no such row, the slow clock only. **To know:** a data line
whose 64 bytes happen to be all zero has an all-zero check sum too and does not move during the search, so
the search says nothing of that line; a real block later does (every line's sum is checked in every block,
and one wrong block costs the fast clock as below).

**The check sums are not optional in this mode** and none is skipped: every command's CRC-7 (the card
checks it), every answer's (the board checks it), **each data line's CRC-16 in every block read** (a sector
counts as fetched only when all the lines in use were right), and each line's CRC-16 in every block written
(the card checks them and answers; the board treats everything but "taken" as not written).

### 7A.3 Start-up, from any state

The FPGA being loaded does not take the card's power away, so the card may be in any state: fresh, in its
own mode with four lines and at high speed, in the middle of a stream it is sending, receiving or
programming a written block, or in SPI mode from an earlier file. Once after the FPGA is loaded (not at the
Amiga's RESET, as before):

1. 2 ms, then **256 clocks** at the start-up rate with every line let go. (80 would do for a fresh card. A card
   that was in the middle of a long answer when the FPGA was loaded must have sent it to its end before the
   board drives the command line: found by the bench at 22x, where a reload fell into an answer of 136 bits.)
2. **CMD12**, its answer taken if one comes and not looked at; then data line 0 is watched until it has
   been high for 15 bytes in a row, for a second at most. A card that was sending stops; a card that was
   receiving or programming finishes the blocks whose check sums were right and comes to rest. **CMD0 is not
   sent to a card that is still busy**: it would end the programming and may destroy what was being written
   [SD 4.3]. (After the second it is sent all the same: a card that holds the line low for a second is not
   programming any more.)
3. **CMD0** with data line 3 not driven (high by its pull-ups): a card in its own mode goes to its idle state
   at the default speed with one data line. A card in SPI mode does not hear it (it is not selected).
4. **CMD8** (`$000001AA`). An answer with the right check sum and the same twelve bits: a card of the second
   version. No answer: a card of the first version, a card in SPI mode, or no card: step 5 decides.
5. **CMD55 and ACMD41** (the voltage window, and the high-capacity bit for a card of the second version),
   repeated until the answer's top bit is set, 1.5 s at most. **No answer to CMD55: SPI mode** (step 12).
6. **CMD2** (the card's identity, not used), **CMD3** (the card gives itself an address, which is kept),
   **CMD9** with that address (the size, from the two layouts of section 7), **CMD7** (the card is selected;
   its busy time waited for), and for a card that counts in bytes **CMD16** with 512.
7. The clock goes to the slow rate.
8. **Four lines: ACMD6 with 2.** Then the status register is read four times (ACMD13) with all four lines:
   every line's check sum must be right and the register itself must say "four lines". If so, four lines
   are used. **If the card refuses, does not answer, or one read is wrong: ACMD6 with 0, one line**, and
   the four reads are made again with one line. Wrong again: SPI mode (step 12).
9. **CMD6** (the switch to high speed: function 1 of group 1), its status block of 64 bytes read on the
   lines in use and checked. A card of the first version does not answer and sends no block: 200 ms are
   waited once, and it stays as it is.
10. The search for the fast clock's point (7A.2), whether or not the card has switched, as in section 7 and
    by the same decision of the owner (O-490).
11. The disk leaves BSY: the card is there.
12. **SPI mode, the last way back**: reached from steps 5 and 8, and from any step before 7 that got an
    answer it could not use. Data line 3 becomes the chip select and is driven, the command line is driven
    for good, and the start-up of section 7 runs from its first clock (CMD0 with the card selected, which
    also takes a card out of its own mode). No answer there in three tries: **no card**. A card that was
    left in SPI mode by an earlier file therefore works without its power being cycled, at the speed of
    revision 11. The debug line says which mode is in use.

What stops the start-up for good ("no card", with the number of the place on the debug line) is what
stopped it in section 7: no answer to SPI's CMD0, a size the board cannot use, a card that is never ready.

### 7A.4 A read, a write, the end of a stream

The disk's three requests are those of `b64_sdspi.v` (a sector read into the ring, a sector written from
it, the end of the stream), with the same answers.

- **A sector read.** The first one of a stream: CMD18 with the sector (the address in sectors or in bytes as
  the card counts). Then for each sector: data line 0 watched until the block starts (200 ms at most), 512
  bytes into the ring, the check sums, the end bit. **Right only if every line's sum is right.**
- **A sector written.** The first one of a stream: CMD25, its answer read and checked (a refusal there is
  the card's error). Then for each sector: the start bit, 512 bytes from the ring, each line's check sum,
  the end bit; the card's answer on line 0 (16 clocks waited at most); then the card's busy time (a second
  at most). **The sector counts as written when the answer was "taken" and the line is high again.**
- **The end of a stream.** CMD12, its answer read, the busy time waited for. After a write stream then
  **CMD13**: the answer's check sum must be right, none of its error bits may be set (the address or the
  range, write protection, the card's ECC or controller, a general error) and the card must be back in its
  transfer state. Otherwise the write failed, as in section 7 since revision 4. The error bits of CMD25's
  and CMD12's own answers are looked at in the same way (a card shows a bit once and clears it).
- **What "done" means for a write is section 4's, unchanged**: BSY ends only when every sector was answered
  with "taken", the card is no longer busy after CMD12, and its status says that nothing failed. A write
  stream is never kept open behind its command (the card may hold blocks back until CMD12).
- **A RESET or a loaded FPGA in the middle of a write.** At the Amiga's RESET the sector that is on its way
  is finished and answered, the rest of the ring is dropped, the stream is closed with CMD12 and CMD13 (as
  before). When the FPGA is loaded in the middle of a block, the card has part of a block: step 2 of the
  start-up ends the stream, and the card keeps the blocks that were complete and right and drops the
  partial one [SD 4.3]. A sector is therefore either the old one or the new one whole, as far as the card
  keeps that rule; a sector whose write the driver was told was done is not touched by either event.

### 7A.5 When something goes wrong: the ways back

One rule everywhere: **never wrong data without an error**. A block whose check sum is wrong is never
given on, and a request is answered "good" only by a transfer that was right.

| What is in use | What went wrong | What the board does |
|---|---|---|
| The fast clock | a wrong check sum (a block's, an answer's), the card answers a written block with "check sum wrong", no answer, no block in 200 ms, the card busy for a second | The card is brought to rest (below) and the same request is tried **once more at the fast clock**. Wrong again: **the fast clock is given up until the FPGA is loaded anew**, and the request is tried at the slow clock |
| The slow clock, four lines | the same | The card is brought to rest, **ACMD6 with 0: one line from now on**, until the FPGA is loaded anew; the request is tried again |
| The slow clock, one line (or SPI mode at its slow clock) | the same | The card's error, as in sections 4 and 7 |
| Any | the card itself refuses: an answer with a right check sum and an error bit, or "write error" for a written block | The card's error at once; no clock and no line is given up for it |

*Brought to rest:* the clock goes to the start-up rate, where the card can always be read; a stream is
ended with CMD12; data line 0 is watched until it has been high for 15 bytes in a row (a block that was
under way has gone by, a busy card has finished; a second at most). Sectors the card took before stay
taken; what became of them is in the card's status at the command's end, as always.

At the start-up the same ladder is walked by the checks of 7A.3: four lines only if four reads with four
lines are right; the fast clock only where the search finds a row; SPI mode if the card's own mode cannot
be brought up at all.

**No card, and a card pulled out.** No card: no answer in either mode, the disk is not there (the task
file reads `$FF`), as before. A card pulled out later: its requests go down the ladder (about 0.2 s a
step) and end as the card's error; later ones fail in the same way. It is not started again until the
FPGA is loaded, as before.

### 7A.6 As built: one engine, one program

`rtl/adapter/b64_sdc.v` is revision 9's second form made wider: **a bit engine** that moves a unit of 1, 7 or
8 bits on the command line or on data line 0, or a byte as two half bytes on four lines, at one of the three
rates, with the five pin inputs and the sampling point, a CRC-7 for both directions of the command line and
four CRC-16; **registers**; and **a program** of 36-bit words in two block RAMs (1,024 words), which holds
the card's own mode and section 7's SPI program. `tools/ide/sdprog.py` is its source and its assembler
(`--check` in `make -C tb/ide rtl4`). `b64_sdspi.v` is no longer in the Amiga design; it stays in the
repository for bench test 0g, which is a file that ran on the board.

**The debug line.** `sdc`'s low five bits: with a card, 16 if four lines are in use, plus the fast clock's
sampling point (0 when there is none); without a card, where the start-up stopped. The digit `sp`: 8 the
fast clock is in use, 4 the card has switched to high speed, 2 the fast clock was given up since the
start-up, **1 the card's own mode (0: SPI mode)**. A healthy card: `sdc=1x`, `sp=D` or `9`. A card in its own
mode on one line (it refused four, a line is stuck, or a block failed at the slow clock with four): `sdc=0x`
with `sp=D`, `9`, `7` or `3`. A card in SPI mode: `sp=8` or `C` and `sdc=0x`, as revision 11 showed it but
for the lowest bit. The three bits above the five of `sdc` are, as before, a read that failed, a write that
failed, a time limit that ran out; **a block that failed while reading ahead sets them too**, though the
host is told nothing of it (it did not ask for that sector yet). The item `b` begins with `C` (revision 12).

**As built, where it says more than 7A.3 to 7A.5:**

- *One more try at the fast clock is counted per run of failures*: a block that goes right clears the count,
  so the fast clock is given up only by two failures in a row, not by two in a day.
- *A time limit that runs out is a failure like a wrong check sum* and walks the same ladder.
- *An error bit in the answer to CMD12* (the card's own word on the stream it has just ended) is the card's
  error at once, without the ladder.
- *After a write stream* CMD13 is repeated while the card says it is still programming (its state in the
  answer), for a second at most; the write counts as done only with the card back in its transfer state.
- *A refusal of ACMD6* (no answer, or an answer with an error bit) is "one line", not SPI mode.
- *Reading ahead* (`b64_ide.v`, parameter `RA`): after the last sector of a read command the stream is left
  open and up to eight sectors more are fetched into the ring, never beyond the card's last sector. A read
  command whose first sector is the one behind the last one given continues from the ring; **every other
  command closes the stream and drops what was read ahead before it does anything else** (a write, a read
  elsewhere, IDENTIFY, SET MULTIPLE, a reset), so nothing read ahead can be given out after a write. An error
  while reading ahead is dropped with the data: the sector is fetched again when it is asked for, and fails
  then if it still does.
- *The check sums of the four lines* are made in one shared step (the four registers shift together, with the
  bits taken from the pins, the bits sent, or their own top bits when a sum is sent): written as separate
  cases the synthesis made about 850 cells more of the same logic.

**Not built, and why:** the announcement of a write's length (ACMD23: sectors announced and then not
written, because a RESET ended the command, may read as erased; it can only be judged on real cards); a
write stream kept open (above); more than eight sectors read ahead (the ring).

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
- Read command **`$13`** (read with an address of four bytes; **changed from `$03` on 21 December 2026**: the
  flash's address mode is state that a programmer may leave set and that a reconfiguration without a power
  cycle does not clear, and `$13` reads the same place in either mode; Winbond's datasheet, the same 50 MHz
  limit) with the address `$00100000`, then 32,768 bytes, at the system clock divided by 4 (21.28 MHz):
  12.3 ms.
- As built (`rtl/adapter/b64_flash.v`): first the command with four bytes only. If they are not `LIV2` the
  loader is done after about 400 clocks, and the design starts exactly as the one without the board. If they
  are, the whole ROM is read once the SDRAM is ready. The power-up hold (`b64_reset.v`) waits for the loader
  in its first half; on the board that half is 0.2 s and the hold is as long as before, in the bench (a hold
  of 2^10 clocks) the hold becomes 1,066,368 clocks.
- The clock leaves through `USRMCLK`, whose tristate input comes from a register (Lattice's sysCONFIG guide
  asks for a signal there). The flash's output is taken three system clocks after the falling edge.
- Each byte goes into the SDRAM as a word with the byte in both halves.
- **The board is offered only if** the first four bytes were `LIV2` and the last four `LIDE`. A flash without
  the ROM gives a design that behaves as today's.

**What the build writes** (`syn/a19/build.sh` with `LIDE=`): `NAME.bit`, the bitstream alone, and
`NAME_flash.bin`, the image of the table above (1,114,112 bytes). **Which of the two the iCELink drive takes
is not known**: nothing in the module's documents says whether a dropped file is written as it is.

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
| `make -C tb ide`: the model's tests, by an ATA host written from this text (`tb/ide/test_model.c`), two seeds | 32,987 and 25,493 checks pass (revision 4: with a card that takes a sector and fails it afterwards, by its status and by staying busy) |
| `make -C tb/ide mutants`: fourteen deliberate faults in the model (revision 4 added 21, a late write error not reported, and 22, an error after a good write) | 14 of 14 found by the tests; 14 of 14 also by lide.rom's code |
| **lide.rom's own code on the model** (`tb/ide/lide_run.c`, Musashi as the processor): the boot image read by nibbles; its loader; the driver's set-up of a drive, its reads and writes | 70 checks pass: the loader reads 25,236 bytes at odd addresses and no register; drive 0 found (IDENTIFY, SET MULTIPLE MODE 4); drive 1 "not there" after one 10 ms wait; second channel and "no card" with no wait; reads and writes of 1 to 300 sectors by MOVEM and by long words, to even and odd addresses, with a slow card; a 256 GB card by `$29` and `$39`. Revision 4: 76 checks; with a card that fails a sector after taking it the task file shows `$71` and `$04`, and **the driver's write routine returns "good"** (printed, not judged) |
| The same ROM in the owner's WinUAE port, on its own RIPPLE and its own disk (a black box): a 16 MB image with a partition table and one bootable partition | The driver mounts the partition, Kickstart 3.1 boots from it and a file written by the start-up script is on the image afterwards |

**Not shown on the model:** lide.rom mounting a partition. The model run has no exec and no AmigaDOS: it
calls the ROM's routines for one drive directly. The mount is shown only on the emulator's own RIPPLE.

**The RTL (21 December 2026).** `tb/ide/README.md` describes the benches and the fault bits.

| Check | Result |
|---|---|
| `make -C tb/ide rtl`: `b64_ide.v` and `b64_sdspi.v` on a simulated SD card, **beside the model**: the model's tests and lide.rom's code drive both, every access compared | No difference in 2,768,253, 2,189,735 and 2,118,550 accesses (a card that counts in blocks; in bytes; of the first version), 32,920, 25,426 and 27,793 checks; lide.rom's code on two kinds of card, 253,105 accesses and 70 checks each; no rule of the card model broken. **Revision 4:** no difference in 2,776,620, 2,198,120 and 2,126,927 accesses, 32,982, 25,488 and 27,855 checks; the card's status read 226, 233 and 229 times, 6 of them each with an error; lide.rom's code 330,648 accesses and 76 checks on each of two kinds of card, the status read 13 times, 2 with an error; no rule broken, among them the new one: CMD13 is the first command after a write stream. **Against the RTL of revision 3 the same bench fails**: 13 mismatches and 223 broken rules on the first card |
| `make -C tb/ide rtl-mutants`: the RTL's fault bits 1 to 17 | **17 of 17 found** by the model's tests on the RTL; lide.rom's code alone, on a card that counts in bytes, finds 14 (not 7, the block size ignored; not 9, the upper address bytes; not 13, the RESET inside a stream). **Revision 4: 20 of 20** (new: 20 the status not read, 21 what it says ignored, 22 an error after every write; all three also found by the run of lide.rom's code, through that run's own look at the task file) |
| `make -C tb ide-top`: the whole design with the board (`tb/ide/top.sh`) | 27 of 27 runs pass. Without the ROM in the flash the test ROM's text and every clock count of the test ROM and of the profiler's five loads are those of the build without the board. With the ROM and a card, and nobody using the board, the loads' timed passes are to the clock those of the build without the board at the same refresh phase, and the whole runs exactly 1,056,288 clocks longer (the fetch of the ROM) |
| **The acceptance program** on the core (`tb/ide/fw/idetest.c`), `lide.rom` in the flash model, a card of 8,192 sectors | Autoconfig finds board 3 with RIPPLE's numbers at `$EA0000`; the ROM in the SDRAM equals the file; the boot image is read by nibbles; **lide.rom's loader runs on this core and loads "lide 40.12"**; the driver's own routines find drive 0 (8,192 sectors, blocks of 4), find no drive 1 after one 10 ms wait and nothing on the second channel; they read and write 1 to 300 sectors, twice over; a RESET instruction inside a read: the boards come again and the disk starts clean; at the end the card holds exactly what the program left. With three kinds of card, the pins' data 0, 1 and 2 clocks late, with and without the FPU, with waits on the Amiga bus, and from a whole flash image. No card: the board is there, the bus empty, no wait. No ROM: no board 3 |
| `sh tb/ide/top.sh mutants`: fault bits 18, 19, 1 and 16 on the whole design | 4 of 4 found (18: check 104, the board must not be there; 19: check 200, the ROM's first byte; 1: check 501, the data; 16: the card model's rule, a command while the card is busy), and the same build with no fault bit passes. **Revision 4: 7 of 7** (20: the card model's rule, the status not read, and check 564; 21: check 564, the status must be `$71`; 22: check 574, a good write must end `$50`), and the build with no fault bit passes without and with a card: 9 of 9 runs as they must be |

**The acceptance program in revision 4** has one part more (4b): the bench's card takes a write of sector 8,128
and says in its status that it failed. By hand: status `$71` and error `$04` when BSY ends, the next command
clears them, a good write after it ends `$50`. By the driver's own write routine over that sector: the task
file shows `$71` and `$04` afterwards, **the routine returns 0 ("good")**, and the debug channel's line shows
`sdc=40`. The bench also requires the debug channel's count of write errors to be the number of status reads
that showed one (2 in each run). 27 of 27 runs of the whole design pass.

**Revision 5 (22 December 2026): the time of an access.** The checks above compare answers and have no
clock, or count whole runs; none of them would notice an access that is answered a clock sooner or later.
Two checks count:

| Check | Result |
|---|---|
| `make -C tb/ide rtl`, new part: `tb/ide/tb_ide_time.cpp`, the board alone, clocks from the start of an access to its answer | 2,199 checks pass. Every kind of access with its answer and its clocks (section 2's table; IDENTIFY's block, a sector written and read back by long words); 720 accesses back to back, the next start in the very clock of the answer and one clock after it, the port's outputs scrambled between accesses; one clock of the core's reset at every clock of five kinds of access (no answer when the reset fell before it, a register written exactly when the reset fell in the clock of its step or later, the next accesses as usual); a start in the last clock of a longer reset (not taken) and in the clock after it (taken); RESET in the middle of a block |
| The same bench with the change broken on purpose (`make -C tb/ide rtl-mutants`) | Fault bit 23 (the registers passed by, which is the board before revision 5): 1,519 of the 2,199 checks fail. Fault bit 24 (a start in a clock of the core's reset is taken): 25 fail. The tests beside the model notice neither, as expected: they have no clock |
| The whole design: the adapter's bench counts the clocks of every access to the board (`tb/adapter/tb_adapter.cpp`); none may be answered sooner than 5 clocks after its start, and every byte or word written must be answered in exactly 5 | In the acceptance run 677,290 accesses, the fastest 5 clocks, 596 bytes and words written, all in 5. With fault bit 23 the run fails (`sh tb/ide/top.sh mutants`) |
| The checks of revision 4, run again | `make -C tb/ide rtl`: no difference to the model in 2,776,620, 2,198,120 and 2,126,927 accesses and in lide.rom's 330,648 on each of two cards, the same counts as in revision 4. `tb/ide/top.sh`: 27 of 27 runs; with the board absent or idle the test ROM's and the five loads' clocks are those of the build without the board, to the clock, as before |

**Not shown: a partition mounted.** The acceptance program has no exec: it gives the driver's routines
stand-ins for the four exec calls they use and calls them directly. The driver's task, its mounter and
AmigaDOS do not run, so nothing reads a partition table. That needs Kickstart, which is the board's test. **Not
shown either:** anything on hardware; the card's protocol against the SD Association's text (section 7).

**Revision 6 (26 December 2026): what the board showed, why no check had seen it, and the checks since.**
On the owner's board (Base64 Rev C in an A500, Kickstart 3.1, the file `carol68k_030_fpu_rise` of revision 5
with its flash image) board 3 was offered and placed at `$EA0000`, and at every reset the ROM's loader showed
its failure screen; the driver, loaded from a floppy and started by hand, found the card, mounted a
partition and read and wrote 4 MB without an error. So the registers and the card's side worked, and the
loader did not get the driver from the ROM. **Every check of the tables above passed on that RTL.** The
reason is one wrong reading carried into the checks: the loader chooses odd or even addresses by the word at
offset 26 of the board's ConfigDev record (the boot vector), and the two programs that play
expansion.library's part (`tb/ide/lide_run.c` and `tb/ide/fw/idetest.c`) filled that record two bytes too
far, so the word at 26 was the serial number's lower half, 1, which means "odd". The specification had the
same error in words ("serial number 1 makes the loader read at odd addresses"). The emulator's run of the
table's fourth row was of the emulator's own board, not of this one.

| Check | Result |
|---|---|
| The two programs with the record filled by the public layout, **on the RTL and the model of revision 5** | Both fail as the board did. `make -C tb/ide lide`: 2 of 9 checks fail (no resident handed to `InitResident`; 0 bytes read at odd addresses). The acceptance program on the core: check 305 fails after 4,325,470 writes of the background colour |
| **Kickstart 3.1 on the whole design** (`tb/ide/kick.sh`, new: the real Kickstart by its path on `b64_top` with the 68030, its MMU, the FPU and the board; `lide.rom` in the flash model; a card of 8,192 sectors with a partition table and one bootable partition whose start-up script writes a file), **on the RTL of revision 5** | Fails on six of its seven points, as the board: the background is the failure screen's purple 2,162,688 times (33 times 65,536), lide.device is not in exec's device list, the board's ConfigDev keeps "configure me" (flags `$02`, serial number 1 at offset 22, boot vector `$0008` at offset 26, as the board reported), no sector of the card is read |
| The same on revision 6 | Passes all seven: no failure screen; the loader reads the driver at even addresses; the driver's first access is the write of `$E0` to `$1C00`, 4.341 s after power-up; lide.device is in exec's list and the ConfigDev is claimed; the partition table is read 29 ms later; AmigaDOS starts from `DH0` (the tasks `lide ata task`, `DH0` and `Initial CLI`); the script's file is on the card's image after the run (4 sectors written through the driver, the card's status read after each, no error). 5.04 s of the machine's time to the file |
| `make -C tb/ide` (model), `lide`, `rtl`, revision 6 | The model's tests 33,274 and 25,771 checks (a new group for the rule). lide.rom's code on the model: 82 checks; the loader reads 25,236 bytes at even addresses, 2,048 of them inside `$2000` - `$2FFF`, none at an odd address. The RTL beside the model: no difference in 2,776,919, 2,198,410 and 2,127,235 accesses. `tb_ide_time.cpp`: 2,212 checks, among them the clocks of a ROM read at the registers' addresses before the first write, the first write in 5 clocks, and the same after RESET |
| Must-fail: the model's mutants and the fault bits 25 (the ROM never at the registers' addresses: revision 5), 26 (a write does not end the state), 27 (RESET does not bring it back) | The model: 17 of 17 mutants found. The RTL beside the model: 23 of 23 fault bits found, and 2 of 2 by the count of clocks. The whole design (`sh tb/ide/top.sh mutants`, the 68030): 13 of 13 runs as they must be; bit 25 fails the acceptance program's check 210 (the ROM at `$2006`), bit 26 check 400 (the driver finds no drive), bit 27 check 638 (the ROM again after a RESET instruction) |
| `make -C tb MMU=1 ide-top`, revision 6 | 27 of 27 runs. The clocks of the test ROM and of the profiler's loads with the board absent or idle are unchanged. The driver's routines: 300 sectors read at 1,174 KB/s and 258 written at 969 KB/s (the 68030 with the processor's caches off, as that program runs) |

**Still not shown:** anything of revision 6 on hardware; Kickstart 1.3, 2.04 and 3.2 with the board (the
Kickstart test runs 3.1 only: the other images were not run); a card with more than one partition booting.

**Revision 7 (27 December 2026): the held read of the status register** (section 2). The rule has five
parts (which access is held; for how long at most; that it answers with the status of its last clock; that
nothing else is held; that the machine goes on meanwhile), and each has a check and a way to break it on
purpose.

| Check | Result |
|---|---|
| `make -C tb/ide rtl`, `tb/ide/tb_ide_time.cpp` part E: the board alone on the card model, clocks counted. The same reads on cards that let 0, 300, 2,000 and 5,000 bytes pass before a block, once held and once polled as in revision 6 (fault bit 28 switched in the same run): BSY must end in the same clock and the sector must be the same. Every access that is never held, while the disk is busy (the other registers, the data register, a long word at the status, the second channel, a write, the ROM's byte at an odd address, drive 1). A write to a card that is busy for 400 bytes after a sector. Blocks of four on a slow, irregular card. A sector the card refuses. A block that never comes (every read 1,028 clocks until the card's side gives up after its 200 ms). The core's reset and the RESET line inside a held read. The card pulled out inside one. No card (`$FF`) and a card that is starting (`$80`): not held | **15,742 checks, none wrong** (2,212 in revision 6). 2,587 reads of the status in polls, 2,550 of them held for all 1,023 clocks |
| Must-fail, on that count of clocks (`make -C tb/ide rtl-mutants`) | Each found: bit 28 (no read held: revision 6) 527,742 checks wrong; 29 (no bound) 76; 30 (the answer of the first clock) 33; 31 (every register of the task file held) 10; and 23 and 24 of revision 5 as before |
| `make -C tb/ide all rtl`: the model's tests and lide.rom's code, the RTL beside the model | Unchanged, as it must be (the model has no clock and the hold changes no answer): 33,274 and 25,771 checks; no difference in 2,776,919, 2,198,410 and 2,127,235 accesses and in lide.rom's 330,648 on each of two cards: the counts of revision 6 |
| **The whole design**, the 68030 (`make -C tb MMU=1 ide`, `tb/ide/top.sh`). The bench now checks every access's clocks from both sides: a one-step read of the status at most 1,028 clocks, and exactly 1,028 when it says `$80` on a card that is not starting; every other access to a register exactly 5 or 8. The acceptance program has a part 6: a status read at once after a command, with eight Chip RAM writes in the queue, and the reads that are never held. Three runs more: a slow card, an irregular one, and another bus master asking for the bus at random | **30 of 30 runs pass.** With the board absent or idle the clocks of the test ROM and of the profiler's five loads are those of the build without the board, to the clock, as before. In the acceptance run 26,766 reads were held, 27.2 million clocks in all, the longest 1,023; during held reads 28 bus cycles of the Amiga ended (the queued Chip RAM writes), 42,758 SDRAM refreshes ran (the longest gap between two refreshes in the run 7.69 us; 7.66 to 7.68 us in the runs without a held read), and in the run with another master the bus stood granted during 45,691 clocks of held reads |
| The driver's own routines on the core (the acceptance program; the stand-in for timer.device counts the waits) | 300 sectors read at **2,197 and 2,280 KB/s** (1,174 in revision 6), 258 written at **1,545 KB/s** (969). **3 timer waits in the whole run** (209 for 215 blocks before): the three are the drive search's, not a block's. The slow card (2,500 bytes before a read's first block, 40 before each later one, 600 busy bytes after a written sector): 2,010 and 913 KB/s. The irregular card (every fourth block 2,500 bytes late): 944 to 1,061 and 792 to 820 KB/s, still 3 waits |
| Must-fail on the whole design (`sh tb/ide/top.sh mutants`) | **17 of 17 runs as they must be** (13 in revision 6). Bit 28: a read of the status that says BSY answered after 5 clocks; 29: a read of the status answered after 16,595 clocks; 30: a read that says BSY answered after 856 clocks (the card had become ready and the first clock's answer was given); 31: a long word at the status answered after 1,031 clocks. The build with no fault bit passes without and with a card. The model's 17 mutants and the RTL's 23 fault bits beside the model are found as in revision 6 |
| The same for the 68020 (`make -C tb ide`, `make -C tb ide-mutants`) | **30 of 30 runs pass**, with the same counts as the 68030 to the clock in the acceptance runs (with translation off the 68030 takes the 68020's clocks: 2,197 and 2,280 KB/s read, 1,545 written, 26,766 reads held). The must-fail runs: **17 of 17 as they must be**, the model's 17 mutants, 23 of 23 fault bits beside the model and 6 of 6 by the count of clocks |
| **Kickstart 3.1 on the whole design, from the card, through the file system** (`tb/ide/speed.sh`, new; the program `tools/ide/dspeed`, new: it writes 512 KB of pattern, reads it back, compares every long word and times only the file system's calls). Revision 6 and revision 7, the same program, the same card image | Revision 6: **written at 800 KB/s (639.6 ms), read at 825 KB/s (620.6 ms)**; the driver waited in the timer 244 and 256 times (507 in the run); a sector costs 0.544 to 0.572 ms inside a command. Revision 7: **written at 1,613 KB/s (317.4 ms), read at 1,846 KB/s (277.3 ms): 2.0 and 2.2 times**; **no timer wait**; a sector costs 0.233 to 0.236 ms inside a command (2.1 MB/s); 15,475 and 15,711 reads held, 184 and 188 ms. The program's own figures, by timer.device's E clock, agree with the bench's count of clocks (801 and 825 KB/s; 1,616 and 1,850). No long word wrong in either. **Across a reset** (revision 7, the bench pulls RESET 1.76 s after the card's last write, the machine starts from the card again and `dspeed CHECK` reads the file): no long word wrong, read at 1,730 KB/s, no timer wait. In the whole run of 16.1 s no access took another number of clocks than section 2 gives it, the longest 1,028; the card model's rules were kept (262 commands, 2,228 sectors read, 1,067 written). The must-fail: the run of revision 6 judged with "no timer wait allowed" fails on that point (507), as does fault bit 28 on the bench of the whole design |
| The same on a card that is slow and irregular | A card that lets 2,660 bytes (1.0 ms) pass before the first sector of a read, 100 bytes (38 us) before each later one, is busy for 260 bytes (98 us) more after each written sector, and takes 13,000 bytes (4.9 ms) more for about one sector in 16, read or written. Revision 7: **written at 699 KB/s (732.2 ms), read at 789 KB/s (648.8 ms), no timer wait**, no long word wrong; 47,240 and 44,544 reads held, 567 and 534 ms: three quarters and more of the time is the card's own, and the driver's 1,000 reads (12.3 ms when held) outlast its longest pause. No access outside its clocks, the card model's rules kept. (Revision 6 was not run on this card: the comparison of the two is the row above) |
| The Kickstart test of revision 6 (`tb/ide/kick.sh` with `FULL=1`) | Passes all seven points on revision 7 (no failure screen; lide.device in exec's list; the ConfigDev claimed; the partition table read and `DH0` made; sectors of the partition read; the file system's task there; the script's file on the card, 4 sectors written), the card model's rules kept; 5.37 s of the machine's time |

**Interrupts during held reads** (the worst added latency is 1,023 clocks, 12.02 us, by the rule). In the
Kickstart run 45 held reads had an interrupt request standing on the IPL lines at some time, for at most
1,006 clocks of the read; every one of them was acknowledged before the next such read, the latest 74
clocks after the read's answer. So the request waits for the end of the read and no longer, as it waits for
the end of any instruction.

**Not shown:** anything of revision 7 on hardware, and so a real card's times; Kickstart 1.3, 2.04 and 3.2;
revision 6 on the slow card.

**Revision 9 (session D2, 28 and 29 December 2026).** Two netlists were tested: the one that was handed over
first (commit 3d0a82f, writes at the slow clock, set 5), and the same with `SDC_WFAST` = 1 (commit 3e0ebd0,
writes at the fast clock with a card that took CMD59), which is the tree as it stands. `tb/ide/README.md` has
the runs and the fault bits.

| Check | Writes slow (3d0a82f) | Writes fast (3e0ebd0) |
|---|---|---|
| `make -C tb/ide all rtl`: the model's tests and lide.rom's code on the RTL beside the model, the card's kinds (version 2, version 1, one that refuses the switch, one without CMD6, one without CMD59, one that is too slow for the fast clock, wrong bits in blocks read and in blocks written, a row of right points one too short), the ring, the clocks counted | pass; lide.rom's code 82 of 82; the timing bench 15,190 checks at 12x and 15,932, 15,433 and 15,252 with the bounds and the bit of 16x, 20x and 22x, none wrong | pass; 82 of 82; the timing bench with fast writes 14,882 checks at 12x and 15,432, 15,033 and 14,889 at 16x, 20x and 22x, none wrong |
| Must-fail at that level (`make -C tb/ide rtl-mutants`) | 10 of 10 fault bits of the ring and of the card's clock; 4 of 4 of the card's clock at a test speed; 12 of 12 of the held read with the bounds of the test speeds; 6 of 6 by the count of clocks; 23 of 23 by the model's tests | the same counts: 10 of 10, 4 of 4, 12 of 12, 6 of 6, 23 of 23 |
| The whole design, the 68020 (`make -C tb ide`, `tb/ide/top.sh`) | 37 of 37 runs | 38 of 38 (the new run: wrong bits in every 20th block written, which the card refuses: one sector refused, the fast clock given up, the card holds the right data) |
| The whole design, the 68030 (`make -C tb MMU=1 ide`) | 37 of 37 | 38 of 38 |
| The driver's own routines in those runs (300 sectors read, 258 written; revision 8: 2,280 and 1,545 KB/s) | 5,068 KB/s read, 2,527 written | 5,068 read, **3,801 written**; a card that refuses the switch 4,774 and 3,798; the slow card 4,494 and 1,813; a card without CMD59 5,068 and 2,527 (it is never written fast); wrong bits in blocks read 2,560 and 2,527 (it fell back) |
| Must-fail on the whole design (`sh tb/ide/top.sh mutants`), each processor | 29 of 29 runs as they must be | 31 of 31 (26 faults found, among them the new run 44: the card that refuses written blocks, with no second try at the slow clock; 5 runs without a fault pass) |
| The idle board | the five loads run in the same clocks as without the board, the whole run 1,056,288 clocks later (the start-up) | the same |
| The lights (`make -C tb led`, `tb/led/top.sh`; the green light: four flashes, then dark, no restart at a reset) | the disk light 7 of 7 faults found, the green light 7 tests and 3 of 3 faults; in the whole design 13 of 13 runs as they must be, each processor | the same: 13 of 13, each processor |
| **Kickstart 3.1 from the card, 512 KB through the file system** (`tb/ide/speed.sh`, the 68030 at 12x; revision 8: 1,613 KB/s written and 1,846 read), a card that answers at once | **1,908 written, 3,695 read**, 3,234 read again after a reset and a second start; no long word wrong, no timer wait, the card model's rules kept | **2,961 written** (172.9 ms), **3,713 read**, 3,234 read again after a reset; no long word wrong, no timer wait, the rules kept |
| The same on the slow card (1.0 ms before a read's first sector, 0.122 ms before each later one, 0.22 ms busy after each written one, as times; revision 8 there: 950 and 1,245, the board's own 918 to 935 and 1,201 to 1,222) | **947 written, 1,745 read** | **1,013 written, 1,722 read**: the card's busy time after each sector is most of a write there |
| The Kickstart test (`tb/ide/kick.sh`) | passes all seven points (`FULL=1`) | passes all seven points (`FULL=1`): the script's file is on the card, 4 sectors written, the rules kept |
| Bench test 0g in simulation (`tb/a7/run_g.sh`) | | 17 of 17 runs |

**On the board.** Bench test 0g (the module alone, the design's own card side with fast writes): 8 runs of
8 with `res=1` on the owner's four cards (two of 32 and 64 GB that refuse the switch, at point `D08`; two that
take it, at `918`), 65,536 sectors written at 42.5 MHz and read back, none wrong, no fall-back
(28 December 2026, 22:36 to 22:43). The 12x file of 3d0a82f (set 5) on the owner's A500, Kickstart 3.1, the
card not named: it starts from the card; 8 MB through the file system at 1,039 to 1,110 KB/s written and
1,773 to 2,560 read (set 4: 918 to 935 and 1,201 to 1,256), no long word wrong; the reads differ by up to
1.5 times from run to run, which the serial line (not read that evening) would explain or rule out as a
fall-back: a fall-back is for good until the power is cycled, and the figures rose again, so it was not one.

**Not shown:** the netlist with fast writes on an Amiga (the combined 22x file of session B1 has it and is on
the module since 29 December, not run yet); Kickstart 1.3, 2.04 and 3.2 from the card with revision 9; a
card pulled out on hardware (in simulation a card that stops answering ends the command with the card's
error after the attempts of section 7, and it stays gone until the FPGA is loaded, as before).

**Revision 12 (session S4, 29 and 30 December 2026): the card's own mode, four data lines, reading ahead**
(section 7A, and section 6 for reading ahead). `tb/ide/README.md` has the benches, the model's settings and
the fault bits.

| Check | Result |
|---|---|
| The program of the card's side (`tools/ide/sdprog.py --check`) | passes: 990 words |
| The model's tests on the RTL (`make -C tb/ide SD4=1 rtl4`): 16 runs, one for each kind of card and of fault of a card (counting in blocks, in bytes, of the first version; refusing four lines; a data line stuck; left in SPI mode; found at rest, in a read stream, in a block, programming; a block that comes early; wrong bits read, wrong bits written; no high speed; no CMD6; nonsense above 25 MHz) | all pass: 2.1 to 2.8 million accesses compared in each, 0 mismatches, 0 rules of the card broken |
| The own mode's bench (`make -C tb/ide SD4=1 sd4`, `tb/ide/tb_sd4.cpp`) at 12x clocks and at 22x clocks: the kinds of card, wrong bits on each single line, reading ahead and what closes the stream, a block counts as written only when the card is no longer busy, resets and reloads inside a transfer, no card, a card pulled out | 2,233 checks at each, 0 failed |
| Its planted faults (`sd4-mutants`): 17 of `b64_sdc.v`, 3 of reading ahead, and "every bit half as long" at 22x clocks | 20 of 20 found, and the 21st |
| Old beside new: `b64_ide.v` with reading ahead off and the SPI pair, against revision 10 (`tb/eqv/run.sh ide`) | 82 checks, no difference in any clock |
| The whole design at 12x, the disk list (`make -C tb MMU=1 ide-top`), with the own mode's cards and faults | 49 of 49 runs |
| Its fault runs (`tb/ide/top.sh mutants`), with four new fault bits of the card's side | 37 of 37 as they must be |
| The lights (`tb/led`) | unit: 7 of 7 faults found; whole design: 13 of 13 |
| The adapter's list at 12x (`make -C tb MMU=1 adapter`) | 308 of 308 runs |
| The 22x list (`make -C tb MMU=1 FAST=22 fast`): the bus runs of that speed, the acceptance program with `lide.rom`, the own mode's cards and faults | 143 of 143 runs |
| Kickstart 3.1 from the card at 22x, a card that pauses, with a RESET and a second start (`tb/ide/speed.sh`, `RESET=1`) | passes: 512 KB written, read and compared through the file system, 0 long words wrong, also after the reset; every access in its fixed clocks; the card's rules kept |
| The same at 12x | passes, the same checks |
| Bench test 0i for the module alone (`rtl/a7/a7_0i_sd4w.v`, `sh tb/a7/run_i.sh`): 4 KB in the middle of the card written with four lines and put back | 29 of 29 runs as they must be (26 cards and faults of cards, 3 planted faults) |

**Two runs and two fault runs had to be corrected, and what that says.** In the first pass of the 12x disk
list two runs failed and in its fault runs two were not as they must be. All four were expectations of
revision 11's SPI mode: (1) a card without CMD59 has no check sums in SPI mode and is written at the slow
clock, but in its own mode the check sums are always on, so it is written at the fast clock; the old case is
kept as a second run with the card left in SPI mode. (2) With one wrong block in 20 the fast clock is given up
only when two failures follow each other, which is chance; the list now has a run with one in 20 that expects
the clock kept and one with one in 2 that expects it given up. (3) The fault "ACMD6(0) left out" was hidden by
the next step of the way back; its run now asks that reads stay at the fast clock. (4) A "reference" with
wrong bits at every clock failed, and must: such a card ends in the card's error, never in wrong data without
an error; it was removed. The corrected runs were run again alone and then in the whole list above.

**On the board** (given by the coordinator's session; not measured by this one). Bench test 0i on the module
alone with three cards (a PNY 64 GB, a SanDisk Ultra 64 GB, a SanDisk 8 GB SDHC): every confirmed run good
(`res=1 n=0400 wf=2000 bad=0000 fb=0000 d=CD08`), also a reload of the file with the card still in its own
mode. The 22x file of this revision on the owner's A500 with the SanDisk Ultra 64 GB: about 40 minutes and 15
starts, 0 wrong in every finished compare; `fpucheck` 111 of 111; 5 of 5 resets with MapROM reached the
desktop; speeds in section 12.

**Not shown:** how long a real card pauses in its own mode (bench test 0h has not run; 0i gave a rough sign
only); the 12x, 16x and 20x files on a board; cold starts in a row, hours of use, sound, other cards in the
Amiga; a card that refuses four lines or that an older file left in SPI mode, on hardware (in simulation
both go the way back that section 7A.5 gives); the test lists of 16x and 20x with this revision (their
files were built, the 22x list and the 12x lists were run); Kickstart 1.3, 2.04 and 3.2.

## 12. Size and timing

(The newest measurements are at the end of this section: revision 5 with the board's inputs behind
registers, revision 6, and revision 7 with the held read of the status register.)

**Measured, 21 December 2026** (`syn/a19/build.sh`, 12x, 11.75 ns, eight placements each):

| Build | Cells | Flip-flops | Block RAMs | Multipliers | Worst path, the eight seeds |
|---|---|---|---|---|---|
| Without the FPU, falling edge | 13,687 of 24,288 | 5,895 | 33 of 56 | 4 of 28 | 9.53 to 9.94 ns |
| Without the FPU, rising edge | 13,479 | 5,879 | 33 | 4 | 9.69 to 10.90 ns |
| With the FPU, falling edge | 19,135 | 7,997 | 48 | 8 | 10.14 to 11.12 ns |
| With the FPU, rising edge | 19,157 | 7,981 | 48 | 8 | 10.14 to 10.85 ns |

**Left of the chip, with the FPU: 5,131 cells of 24,288 (21 %), 8 of 56 block RAMs, 20 of 28 multipliers.**
The slowest of the 32 placements has 0.63 ns of margin.

**Measured again the same day, revision 3** (the card's start-up limit at 1.5 s in `b64_sdspi.v`, and the
geometry's counting in `b64_ide.v` with its addition and its comparison side by side):

| Build | Cells | Flip-flops | Block RAMs | Multipliers | Worst path, the eight seeds |
|---|---|---|---|---|---|
| Without the FPU, falling edge | 13,570 of 24,288 | 5,917 | 33 of 56 | 4 of 28 | 9.39 to 10.39 ns |
| Without the FPU, rising edge | 13,548 | 5,901 | 33 | 4 | 9.42 to 10.36 ns |
| With the FPU, falling edge | 19,095 | 8,019 | 48 | 8 | 10.02 to 10.46 ns |
| With the FPU, rising edge | 19,166 | 8,003 | 48 | 8 | 10.07 to **12.01 ns: one of the eight misses** (seed 1), and seed 4 has 11.60 ns; the other six 10.07 to 10.55 |

**Left of the chip, with the FPU: 5,122 cells of 24,288 (21 %).** **The rule (all eight seeds, about 0.5 ns to
spare) is kept by three of the four builds and not by the fourth.** Both slow placements of that build have
their worst path inside the processor core, with single connections of 3 to 3.5 ns: nothing of the IDE board is
on them. A first rebuild, with the start-up limit alone, had a placement at 11.72 ns whose worst path was the
board's own: the geometry's adder followed by its comparison. That path was restructured (the next value is
kept in a register), and the falling-edge build then closed between 10.02 and 10.46 ns. What this says: with
the FPU and the board the chip is 79 % full, and about one placement in eight comes out with a long connection
in the core. The files that are handed over are placements that meet the limit with 1.29 ns or more to spare.
It was the owner's to say whether that is enough (the log, 21 December 2026, O-81). **The owner's answer, 21 December
2026: "yes its fine"**: a build may be handed over with one missed placement among its eight when the file that
is shipped is a good placement and its README says so.

**Measured again the same day, revision 4** (the card's status read after every write; `syn/a19/build.sh`, 12x,
11.75 ns, eight placements each):

| Build | Cells | Flip-flops | Block RAMs | Multipliers | Worst path, the eight seeds | The file |
|---|---|---|---|---|---|---|
| Without the FPU, falling edge | 13,442 of 24,288 | 5,918 | 33 of 56 | 4 of 28 | 9.58 to 10.15 ns | seed 4, 9.58 ns |
| Without the FPU, rising edge | 13,656 | 5,902 | 33 | 4 | 9.43 to 9.91 ns | seed 2, 9.43 ns |
| With the FPU, falling edge | 18,940 | 8,020 | 48 | 8 | 9.78 to 10.96 ns | seed 1, 9.78 ns |
| With the FPU, rising edge | 19,120 | 8,004 | 48 | 8 | 9.81 to 10.81 ns | seed 5, 9.81 ns |

**Left of the chip, with the FPU: 5,168 cells of 24,288 (21 %), 8 of 56 block RAMs, 20 of 28 multipliers.**
**All 32 placements meet the limit, the slowest with 0.79 ns to spare: the rule is kept by all four builds**,
and the exception of O-81 is not used. Nothing was done to the seeds or to the core for it: the build with
the FPU on the rising edge, which had one placement at 12.01 ns in revision 3, has its eight between 9.81 and
10.81 ns now. That is the same spread of placements as before seen from its good side, not an improvement:
the chip is as full as it was. **What the status read costs:** synthesised alone `b64_sdspi.v` has 921
lookup tables and 306 flip-flops (912 and 305 before), one state and one command more; `b64_ide.v` has three
assignments more. In the whole design the cell count moved by -155 to +108 against revision 3, which is the
mapper's spread from one netlist to the next and not the size of the change.

**The board costs about 2,700 cells and 1 block RAM, not the 1,100 estimated below.** Synthesised alone: the
disk (`b64_ide.v`) about 1,390 (1,057 lookup tables and 166 carry cells), the SD card's side (`b64_sdspi.v`)
about 1,130, the flash loader 115. The estimate counted registers and adders and not the two state machines'
decoding, IDENTIFY's table and the 48-bit range check. Nothing was done about it in this step: both builds
keep their margin. It is the first place to look if cells are needed (the log, question O-78).

**What the first placement showed, and what was changed by structure** (not by seeds): the sector buffer's
block RAM has no output register and gives its data 5.8 ns after the clock; from there to the host's answer
and to the card's shifter the worst paths were 11.81 to 12.47 ns. The card's side and the host's side now each
take the word through a register (section 6); after that the worst paths are the design's old ones.

**The estimate of the preparation** (counted by parts, not synthesised), kept for the record:

| Part | Cells |
|---|---|
| Board 3 in the chain, the decode of section 2 | 60 to 120 |
| The flash loader (section 9) | 100 to 200 |
| The disk: task file, commands, IDENTIFY's table, the range check, block and buffer control | 280 to 450 |
| The SD card in SPI mode, no CRC | 350 to 600 |
| **Sum** | **790 to 1,370, about 1,100** |

**Speed.** Calculated: about 2.5 MB/s for reads, the card's clock being the limit. **Simulated**, the
driver's own read and write routines on the core with the bench's card model (data at once, a short busy
time after each written block): 300 sectors read in
10.54 million clocks, **1.21 MB/s**; 258 sectors written in 11.14 million clocks, **0.99 MB/s**. The difference to the calculation is the block of four
sectors: the card's clock stops while the host empties the buffer, and the host waits while the card fills
it. A larger buffer (section 6) and four data lines are the two later steps.

**Speed with the status read (revision 4).** The status is asked for once an ATA write command (the driver
sends up to 256 sectors a command), not once a block. The exchange is 10 bytes more than the single byte
that ended a write before, plus the bytes the card lets pass before its answer: counted from the state
machine, **352 clocks (4.1 microseconds) with a card that answers in the first byte, 32 clocks more for each
byte it waits**; BSY stays set for that long. Simulated as above, the same run: **258 sectors written in
11.14 million clocks, 0.99 MB/s, before and after** (11,138,331 clocks in revision 3, 11,137,034 in revision
4; the acceptance program is another binary now, which moves such a count by a few thousand clocks either
way: the first read, which no status read touches, went from 10,542,997 to 10,539,800). To separate the two,
the new program was run on one build with the status read and with fault bit 20 (no status read), on a card
whose answers always take the same time: **11,137,040 clocks in both, to the clock**. Why not even the 352
clocks show was not looked into; the likely reason is that the driver takes longer than that before it looks
at the disk again between its two commands, and the status read of the last command falls behind the
routine's return. A real card is busy for milliseconds after a write, and there the 352 clocks are added
once a command: about 0.003 % of a command of 256 sectors. Reads are not changed.

**Measured on 22 December 2026, revision 5** (the board's inputs behind registers; `syn/a19/build.sh`, 12x,
11.75 ns, eight placements each, seeds 1 to 8; beside it revision 4, the table above):

| Build | Cells | Flip-flops | Block RAMs | Multipliers | Worst path, the eight seeds | Mean | Margin of the slowest | Revision 4: cells, range, margin |
|---|---|---|---|---|---|---|---|---|
| Without the FPU, falling edge | 13,546 of 24,288 | 5,970 | 33 of 56 | 4 of 28 | 9.76 to 10.42 ns | 10.11 | 1.33 ns | 13,442; 9.58 to 10.15; 1.60 |
| Without the FPU, rising edge | 13,513 | 5,954 | 33 | 4 | 9.71 to 10.76 ns | 10.15 | 0.99 ns | 13,656; 9.43 to 9.91; 1.84 |
| With the FPU, falling edge | 19,135 | 8,072 | 48 | 8 | 9.69 to **11.46 ns** | 10.39 | **0.29 ns** | 18,940; 9.78 to 10.96; 0.79 |
| With the FPU, rising edge | 19,049 | 8,056 | 48 | 8 | 9.75 to **11.54 ns** | 10.43 | **0.21 ns** | 19,120; 9.81 to 10.81; 0.94 |

Every seed, in order 1 to 8: without the FPU, falling 9.99 10.03 10.42 9.76 10.02 10.40 10.09 10.19; rising
10.32 10.76 10.19 9.97 9.71 10.00 9.71 10.52; with the FPU, falling 10.29 10.55 10.20 10.28 9.99 11.46 9.69
10.65; rising 10.76 11.54 9.88 10.21 10.37 9.75 10.09 10.82.

- **All 32 placements meet 11.75 ns. The rule (all eight seeds with about 0.5 ns to spare) is kept by the two
  builds without the FPU and is not kept by the two with it**: one placement of eight in each has 0.29 and
  0.21 ns. In revision 4 all four builds kept it. No seed was added or left out to change that.
- **Neither slow placement has anything of the board on its path.** Seed 6 of the falling-edge build: from
  the function field of the core's microcode word (`u_fn`) through the ALU's logic to the flag of the core's
  dispatch decision (`dgo`): 8 levels; 9.1 of the 11.46 ns are wire, two connections of 3.36 and 2.51 ns.
  Seed 2 of the rising-edge build: from the instruction register's valid flag (`ird_v`) to the register with
  the entry of the addressing routine (`eaddr`): 5 levels; 9.4 of 11.54 ns are wire, two connections of 3.42
  and 3.16 ns. This is what revision 3 showed with one placement
  at 12.01 ns: with the FPU and the board the chip is 79 % full, and now and then a placement comes out with
  long connections inside the core.
- **The board is off the deciding paths of the full build**: of its 16 placements none is decided by a path
  that touches the board, the card's side or the flash loader (in revision 4 the board's logic in the clock
  of a request decided one of eight, at 9.78 ns). Without the FPU the board's own inner paths decide four of
  the falling-edge build's eight (the geometry's carry chain, 9.99 and 10.19 ns; the range check into the
  block's size, 10.02 and 10.42 ns): they are between the board's own registers and not at its inputs.
- **Size**: 52 flip-flops more in every build, exactly the registers. The cell count moved by -143 to +195,
  which is the mapper's spread from one netlist to the next. **Left of the chip, with the FPU: 5,153 cells of
  24,288 (21 %), 8 of 56 block RAMs, 20 of 28 multipliers.**
- **For information only, not for the rule: seeds 9 to 16** of the falling-edge build with the FPU, of
  revision 4 (commit 53d9027; its netlist came out with the recorded 18,940 cells) and of revision 5, placed
  alternately with the same commands. Revision 4: 10.30 10.02 9.92 10.45 10.10 10.10 10.41 10.57. Revision 5:
  9.87 10.28 10.88 10.20 10.49 10.67 10.63 9.80. Over all 16 seeds revision 4 has a mean of 10.21 ns and a
  worst of 10.96; revision 5 a mean of 10.37 ns and a worst of 11.46, with that one placement above 10.88.
  **So the registers did not make the full build's worst paths shorter, and this netlist places on average
  0.16 ns slower than the last one**: that is inside what one netlist differs from the next (the worst of
  eight of the builds with the FPU was 11.12 and 10.85 ns in the first build, 10.46 and 12.01 in revision 3,
  10.96 and 10.81 in revision 4), and too small a difference for 16 placements to tell apart from chance.
  What the registers are for is the 68030 with its MMU, where this path was the slowest of the full build
  (`docs/TRIAL_68030.md`: 11.36 ns without them, 11.05 with them).
- **The files** of this measurement (`build/a19/`, seeds 4, 7, 7 and 6: 9.76, 9.71, 9.69 and 9.75 ns) were
  packed and their pins checked in the bitstreams; they were not handed over and no flash image was made.
  The tester's files are revision 4.

**Speed in revision 5.** Simulated as before (the driver's own routines on the core, the bench's card), the
same program on the design before and after the change:

| | Before (revision 4) | After (revision 5) | |
|---|---|---|---|
| 300 sectors read, first time | 10,539,800 clocks, 1,212 KB/s | 10,653,213 clocks, 1,199 KB/s | 1.08 % slower |
| 258 sectors written | 11,137,034 clocks, 986 KB/s | 11,201,170 clocks, 980 KB/s | 0.58 % slower |
| 300 sectors read, second time | 10,318,250 clocks, 1,238 KB/s | 10,431,679 clocks, 1,224 KB/s | 1.10 % slower |
| 258 sectors written, second time | 11,137,615 clocks | 11,201,854 clocks | 0.58 % slower |

A card that counts in bytes, with waits on the Amiga bus: 10,541,673 and 11,138,590 clocks before, 10,654,928
and 11,202,736 after. The whole acceptance run makes 677,290 accesses to the board and is 603,516 clocks
longer (104,420,371 clocks before, 105,023,887 after): a clock for an access, and none where the driver waits
for the card anyway. The card's clock still sets the speed, not the registers.

**Revision 6 (26 December 2026): the ROM until the first write to a register.** One flip-flop (`rom_all`) and
one term in the choice between the ROM and a register; three fault bits in the bench's build only. Placed as
the files for a board are (`syn/carol/build.sh`, 12x, 11.75 ns, the bus timing pair 1 and 3, the SDRAM's read
data at the rising edge, eight placements each):

| Build | Cells | Flip-flops | Block RAMs | Multipliers | Worst path, seeds 1 to 8 | The file |
|---|---|---|---|---|---|---|
| The 68030 with its MMU, the FPU and the board (`carol68k_030_fpu_rise`, `b=63`) | 23,433 of 24,288 (855 left) | 9,368 | 50 of 56 | 8 of 28 | 10.47, 11.34, 10.36, 10.26, 10.76, 11.05, 11.11, 10.87 ns | seed 4, 10.26 ns |
| The 68020 with the FPU and the board (`carol68k_020_fpu_rise`, `b=61`) | 19,287 (5,001 left) | 8,057 | 48 | 8 | 10.07, 9.67, 10.11, 11.10, 10.79, 9.74, 10.03, 9.72 ns | seed 2, 9.67 ns |

**All 16 placements meet 11.75 ns.** The 68020's slowest has 0.65 ns to spare. **The 68030's slowest (seed 2,
11.34 ns) has 0.41 ns, less than the 0.5 ns the rule asks for**; its worst path runs from the core's
instruction address into the instruction cache's control (`u_ports.u_ic`) and has nothing of the board on it
(its first connection alone is 3.3 ns). The revision-5 build of the same design (`carol68k_1`) had 23,521 cells and a slowest
placement of 11.24 ns (0.51 ns): the design is 96 % of the chip, and the change of a few cells moves every
placement. The file that is built is seed 4, with 1.49 ns.

**Speed, measured on the board and explained in simulation (26 and 27 December 2026).** The board (revision 5,
the driver started by hand, the coordinator's test through the file system): 4 MB written at 642 KB/s and
read back at 744 KB/s. The same test in simulation (Kickstart 3.1 on the whole design, the 68030, the driver
loaded from a floppy and started by hand, 512 KB through the file system, the bench's card, which answers at
once): **written at 731 KB/s, read at 720 KB/s.** So the card is not what limits it. From the log of every
access to the board, for each block of four sectors, read or written alike:

| Part of a block's 2.23 ms | Time |
|---|---|
| The driver polls the status 1,001 times; BSY is still set, because the block's 2,060 bytes take 0.78 ms on the card's clock | 0.31 ms |
| **The driver then asks timer.device for 1 ms and sleeps; the machine comes back to it after 1.79 ms** | 1.79 ms |
| The block is moved (4 sectors, 13 long words a `MOVEM`) | 0.13 ms |

Four fifths of the time is one timer wait a block. The driver's rule (section 8 of the study: 1,000 reads of
the status, then 1 ms) is made for drives that answer within its 1,000 reads; a block of four sectors over a
card clocked at 21.28 MHz takes two and a half times as long as those reads last on this processor. The
figure of 1.2 MB/s in the paragraphs above came from the acceptance program, whose stand-in for the timer
waits exactly 1 ms (209 waits in 215 blocks, counted); the real timer.device takes 1.79 ms for it, and the
file system splits a read of 128 KB into two commands. **Nothing was changed for it** (the task: measurement
only). What would help, for the owner to choose (the log, O-352): the board can hold back its answer to a
read of the status register while BSY is set, for a few microseconds a read, so that the driver's 1,000
reads last as long as a block takes; a block then costs about 0.9 ms (0.78 and 0.13) and the speed is about
2.2 MB/s, near the 2.5 MB/s of the card's clock. Four data lines (the later step) shorten the 0.78 ms
themselves. A block of one sector (0.2 ms, inside the driver's 1,000 reads) would do the same on the bench's
card and is not recommended: a real card that lets a few bytes pass before a block brings the wait back, for
every sector then.

**Revision 7 (27 and 28 December 2026): the held read of the status register.** One counter of 10 bits
(`hcnt`) and one term in the step of a register access; four fault bits in the bench's build only.
Synthesised alone, `b64_ide.v` has 1,101 lookup tables, 169 carry cells and 529 flip-flops (1,121, 168 and
519 before): ten flip-flops more and no lookup table more. Placed as the files for a board are
(`syn/carol/build.sh`, 12x, 11.75 ns, eight placements each):

| Build | Cells | Flip-flops | Block RAMs | Multipliers | Worst path, seeds 1 to 8 | The file |
|---|---|---|---|---|---|---|
| The 68030 with its MMU, the FPU and the board (`carol68k_030_fpu_rise`, `b=73`) | 23,708 of 24,288 (580 left) | 9,500 | 50 of 56 | 8 of 28 | 11.06, 10.86, 11.29, 10.92, 10.59, 10.59, 10.96, 10.87 ns | seed 6, 10.59 ns |
| The 68020 with the FPU and the board (`carol68k_020_fpu_rise`, `b=71`) | 19,341 (4,947 left) | 8,067 | 48 | 8 | 9.79, 9.66, 9.73, 10.21, 10.16, 10.08, 10.00, 9.91 ns | seed 2, 9.66 ns |

**All 16 placements meet 11.75 ns.** The 68020's slowest has 1.54 ns to spare. **The 68030's slowest (seed 3,
11.29 ns) has 0.46 ns, a little less than the 0.5 ns the rule asks for** (revision 6: 0.41 ns); its worst path
is inside the core (through the core's small RAMs `ptab`, `pctr` and `rstk` to its register `ptg`, 17 steps)
and has nothing of the board on it. The 68020 build has ten flip-flops more than in revision 6 (8,067 against
8,057), which is the counter, and 54 cells more (19,341 against 19,287).

**The 68030 build's 288 cells more than the tree before (23,420 in the same flow) are not the hold.** The
old tree with two state codes of `b64_ide.v` swapped, which is the same machine, comes out at 23,704; with
only the revision number changed at 23,419. By block, from the old tree to revision 7: the board's own
lookup tables 994 to 957; the MMU's, which nothing here touches, 2,491 to 2,715. The mapper has two results
for the MMU's block, about 285 cells apart, and a change anywhere in the flattened design decides which it
gives (the log, 28 December 2026, O-411). Nothing was done to steer it.

**Speed with revision 7, simulated** (Kickstart 3.1 on the whole design, the 68030, 512 KB through the file
system by `tools/ide/dspeed`, the bench's card, which answers at once; `tb/ide/speed.sh`):

| | Revision 6 | Revision 7 | Revision 7, Kickstart in the fast RAM |
|---|---|---|---|
| Written | 800 KB/s | **1,613 KB/s** | 2,091 KB/s |
| Read | 825 KB/s | **1,846 KB/s** | 2,167 KB/s |
| The driver's timer waits | 244 and 256 | 0 and 0 | 0 and 0 |
| A sector inside a command | 0.544 to 0.572 ms | 0.233 to 0.236 ms | 0.228 to 0.232 ms |

(Revision 6 comes out faster here than the 731 and 720 KB/s of the paragraph above: this is another
program, which times the file system's calls only.) A block of four
sectors now costs 0.94 ms inside a command, of which 0.78 ms are the card's clock: **the card's clock sets
the speed**, as the first calculation said, and what would shorten it is section 9 of the study
(`docs/STUDY_IDE.md`: the high speed mode at 42.56 MHz first). The part that is left between the commands
is Kickstart's code run from the ROM (1.2 ms a request; 0.03 ms from the fast RAM). On a card that is slow
and irregular (one sector in 16 takes 4.9 ms more): 699 and 789 KB/s, still without a timer wait. **None of
this is measured on a board.**

**Revision 9, measured on 28 and 29 December 2026** (session D2; `syn/carol/build.sh`, 12x, 11.75 ns, eight
placements each; `b=93`):

| The 68030 with its MMU, the FPU and the board (`carol68k_030_fpu_rise`) | Cells | Flip-flops | Block RAMs | Multipliers | Worst path, seeds 1 to 8 | The file |
|---|---|---|---|---|---|---|
| Writes at the slow clock (commit 3d0a82f; set 5, handed over and run on the board) | 23,808 of 24,288 (480 left) | 9,432 | 52 of 56 | 8 of 28 | 10.87, 11.07, 11.25, 10.48, 11.09, 11.37, 10.80, 10.51 ns | seed 4, 10.48 ns |
| Writes at the fast clock (commit 3e0ebd0; placed to know it, no file handed over: session B1 builds the files with it) | 23,539 (749 left) | 9,432 | 52 | 8 | 11.53, 11.63, 10.77, 11.00, 11.12, 10.97, 11.25, 11.49 ns | (seed 3, 10.77 ns) |

**All 16 placements meet 11.75 ns**, and each netlist has a seed with more than 0.5 ns to spare (1.27 and
0.98 ns). The tree before (14935cb) had 23,743 cells and 50 block RAMs: revision 9 is two block RAMs more
(the ring's second, and the card side's program) and, as the mapper happened to give it, 65 cells more in
one netlist and 204 fewer in the other. The two netlists differ by one parameter and by nothing in their
flip-flops; the 269 cells between them are the mapper's (O-411): 161 of them in the MMU's block, which
nothing here touches.

By block (`syn/blocks.py`: Yosys' lookup tables and carries, which the placer packs into about as many
cells):

| Block | 14935cb | 3d0a82f | 3e0ebd0 |
|---|---|---|---|
| The MMU | | 3,186 | 3,025 |
| The ports | | 2,666 | 2,761 |
| The disk (`u_ide`) | | 1,431 | 1,428 |
| The card's side (`u_sdc`) | 893 | 667 | 568 |
| The top | | 734 | 672 |
| The green light | | 6 | 6 |
| The board's own blocks together | 9,653 | 9,760 | 9,491 |

The first form of revision 9 (the card's side as states in logic) came to 1,545 to 1,687 cells for the
card's side and the design asked for 24,425 cells: it did not fit. The second form, a program of 379 words
in a block RAM, made the card's side smaller than it was in revision 8.

**One path to know about.** In two placements of the netlist with fast writes (seeds 1 and 2: 11.53 and
11.63 ns) the worst path is the disk's own: from the count of sectors left (`left`, 17 bits) through the
comparison with the block size to the size of the host's next block (`n_now`, into `nblk` and `ident`). It
meets the clock on every seed and was not the worst path in any placement of the other netlist (there the
core and the MMU were). It was left as it is, because the tree is being merged into the combined build as
this is written; a register for `n_now`, loaded where `left` changes, would take it off the list for about
ten cells and the IDE lists would run again (O-494).

**Revision 11 (session T2): that register is built.** `n_now`, the size of the host's next block (the smaller
of the sectors left and the block size), comes from a register `n_q` when `CR_ISIDE` is not 0. In each clock a
second register `n_aft` takes the same minimum for the count as it will be after the block in progress
(`left` less `nblk`); `n_q` takes `n_aft` in the clock in which a block's last word is transferred and the
count goes down, and the plain minimum of the current count in every other clock. While a command runs `n_q`
equals the old expression in every clock, which a check in simulation enforces (`$stop`); it is used nowhere
else. The path from `blk` through the comparison into `left` and `nblk` (10.83 ns at 22x in one placement of
revision 10, the worst of that placement) is gone.

**The card's clock at the four speeds** (the slow clock is a bit of four system clocks at 12x and of eight
above 14x; the fast clock half of that): 21.28 and 42.56 MHz at 12x; 14.19 and 28.38 at 16x; 17.73 and 35.47
at 20x; 19.51 and 39.02 at 22x. All are inside 25 MHz for the slow clock and 50 MHz for the fast clock; the
timing bench is run with the bit and the bounds of each speed (section 11), and the whole design at 16x,
20x and 22x is session B1's to run and build.

**Speed with revision 9, simulated** (Kickstart 3.1 on the whole design, the 68030 at 12x, 512 KB through
the file system by `tools/ide/dspeed`; `tb/ide/speed.sh`; KB/s written and read):

| | Revision 8 | Revision 9, writes slow | Revision 9, writes fast |
|---|---|---|---|
| A card that answers at once | 1,613 and 1,846 | 1,908 and 3,695 | **2,961 and 3,713** |
| The slow card (set from the board's figures of the owner's slowest card) | 950 and 1,245 | 947 and 1,745 | **1,013 and 1,722** |
| The driver's own routines (the acceptance program), read and written | 2,280 and 1,545 | 5,068 and 2,527 | **5,068 and 3,801** |
| The board, set 4 and set 5 (8 MB; the card of set 5 not named) | 918 to 935 and 1,201 to 1,256 | 1,039 to 1,110 and 1,773 to 2,560 | not run |

A read of 512 KB now spends 63 ms of its 138 ms waiting for the card's side with a card that answers at
once, and 207 of 297 ms on the slow card: **on a slow card the card's own pauses are two thirds of a read
and more of a write**, and a faster clock or more data lines can only shorten the rest. That is the
question bench test 0h puts to the cards (`docs/STUDY_IDE.md` 9.8 and 9.9).

**Revision 12 (session S4, 29 and 30 December 2026): the card's own mode with four lines.** The card's side
is `b64_sdc.v` (one bit engine and a program of 990 words of 36 bits in two block RAMs) in place of
`b64_sdspi.v`, and `b64_ide.v` reads ahead. The adapter alone, flat: 8,687 LUT4 (revision 11: 7,951).

| Build (the 68030 with its MMU, the FPU, the IDE board) | Cells of 24,288 (left) | Flip-flops | Block RAMs | Multipliers | Worst path, the eight seeds | Used |
|---|---|---|---|---|---|---|
| 12x, `carol68k_030_fpu_rise`, 11.75 ns | 23,908 (380) | 9,560 | 53 | 8 | 11.05 11.34 10.84 10.61 10.69 **11.78** 10.60 10.60 ns | not handed over (below) |
| 16x, 8.81 ns | 23,667 (621) | 9,612 | 53 | 8 | ratios 1.181 1.218 1.247 1.291 1.175 1.206 1.207 1.193 | seed 5, 10.35 ns |
| 20x, 7.05 ns | 23,752 (536) | 9,618 | 53 | 8 | ratios 1.557 1.478 1.500 1.553 1.494 1.518 1.472 1.532 | seed 7, 10.37 ns |
| 22x, 6.41 ns | 23,701 (587) | 9,618 | 53 | 8 | ratios 1.663 1.695 1.701 1.653 1.673 1.656 1.688 1.641 | seed 7, 10.82 ns |

**12x: one placement of eight misses** (seed 6: 11.78 ns, 0.03 ns over; seed 2 has 0.41 ns of margin, the
other six 0.70 to 1.15 ns). The path is inside the core (`jp` through `i_spec`, `bbad`, `wst` and `ibh` to
`dgo`: eight LUT levels, 7.4 of its 11.78 ns routing) and no cell of the disk is on it: the chip is fuller
(revision 11 at 22x: 23,150 cells) and the placer has less room. Whether a 12x file is handed over under the
exception for one placement of eight is the owner's to say; none was. At 22x one placement of eight is inside
the rule of `i_ack` and `x_ireq` (`syn/fast/iside.py`; revision 11: five of eight), and it was used. No cell
of the disk is on the worst paths of the 22x placement (`paths.txt`): its worst is the reset's register to a
pad's enable.

**Speed with revision 12, unit level** (`make -C tb/ide SD4=1 sd4-speed`: the disk board and the card's side
alone, 128 sectors in two commands of 64, a host that takes one long word after the other; KB/s read /
written; a pause is the same time in every column; a row counts only if no command ended in an error and
the fast clock was kept):

| The card's pauses (between sectors, before a stream, busy after a sector written) | SPI, a stream a command (as revision 11) | Four lines, no reading ahead | Four lines, reading ahead |
|---|---|---|---|
| 12x: none | 5,067 / 5,021 | 18,692 / 18,373 | 19,001 / 18,373 |
| 12x: 40 us, 0.3 ms, 0.3 ms | 3,504 / 1,249 | 7,175 / 1,524 | 7,443 / 1,524 |
| 12x: 120 us, 1 ms, 1 ms | 2,153 / 455 | 3,136 / 487 | 3,287 / 487 |
| 12x: 250 us, 2 ms, 2 ms | 1,330 / 238 | 1,649 / 247 | 1,730 / 247 |
| 22x: none | 4,682 / 4,645 | 17,764 / 17,390 | 17,970 / 17,390 |
| 22x: 40 us, 0.3 ms, 0.3 ms | 3,321 / 1,225 | 7,004 / 1,517 | 7,240 / 1,517 |
| 22x: 120 us, 1 ms, 1 ms | 2,081 / 452 | 3,103 / 486 | 3,247 / 486 |
| 22x: 250 us, 2 ms, 2 ms | 1,302 / 237 | 1,640 / 246 | 1,719 / 246 |

One line in the own mode with reading ahead is SPI's figure to within 2 % (12x: 5,078 / 5,028 without
pauses). With a host that waits 30 clocks between two long words the 12x figures without pauses are 4,927
and 8,399: the host's copy is then the limit.

**Speed with revision 12, the whole design** (Kickstart 3.1, the 68030, 512 KB written and read back through
the file system by `tools/ide/dspeed`, `tb/ide/speed.sh`; KB/s written and read; "old" is the same netlist's
source built with `SDC_OWN = 0` and `IDE_RA = 0`: the same engine held to SPI mode, no reading ahead, which
is what revision 11 does):

| | Old (SPI, one line) | New (four lines, reading ahead) |
|---|---|---|
| 22x, a card that never pauses | 2,921 and 3,540 | **5,168 and 8,559** |
| 22x, a card that pauses 120 us between sectors, 1 ms before a stream, 1 ms busy | 417 and 1,837 | **478 and 2,768** |
| 12x, the same pausing card | not run | 479 and 2,816 |

Said plainly about the second row: the SPI model counts a pause in bytes that the board clocks, the own
mode's model in time. A first old run, with the bytes worked out from the unit bench (2,025 bytes for 1 ms
busy), gave 731 and 2,399, but its card was busy for about 0.5 ms a sector, not 1 ms: in the whole design a
waiting byte takes the board about 250 ns at 22x where the unit bench measured 494 ns (why they differ was
not looked into). The row's old figure is from a second run with the bytes set from the whole design's own
times (4,000 bytes busy, 538 between sectors, 4,484 before a stream); its calls show the pauses meant (a
sector written takes 1.16 ms where it takes 0.15 ms without pauses, a sector read 0.27 ms against 0.14).
**With a card that is busy a millisecond after every sector, four lines give 1.15 times the writes** (the
busy time is nearly all of it) **and 1.5 times the reads.**

**On the board** (given by the coordinator's session, the owner's A500, SanDisk Ultra 64 GB, the 22x file of
this revision, 0 wrong in every finished compare): without MapROM the file system reads 5.8 to 6.5 MB/s and
writes 3.7 to 3.9 MB/s, and xSysInfo's drive test shows 12.1 MB/s; with MapROM reads 14.1 to 15.8 MB/s,
writes 5.9 to 6.1 MB/s, the drive test 16.0 MB/s. Revision 10 on the same board and card at 22x, one line:
2,712 and 2,730 KB/s read, 2,167 written, the drive test 3.5 MB/s. So this card pauses far less than the
model's "pausing card" above; how long it does pause in its own mode has still not been measured (bench
test 0h).
