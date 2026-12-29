# Clara68k: the adapter: architecture

Session A1, 15 December 2026. `docs/ADAPTER_SPEC.md` says what the
adapter must do; this document says how it is organised, and gives the
early measurements that show the organisation fits the FPGA, closes
timing, and keeps the core's speed.

The early measurements (sections 9.1 to 9.6) come from a **skeleton**
(`syn/adapter/b64_skel.v`): a first, unsimulated version of every block
with roughly the right amount of logic and the right paths between
registers. It existed to be synthesised. The real RTL was written in
sessions A2 to A5 without copying it, and since session A5 the skeleton
is gone from the repository: what is synthesised is `b64_top.v` as it
is simulated (section 9.7). Sections 5 and 6 end with what the real
caches do differently from the plan above them. Session A6 added the
control board (`b64_ctl.v`); the complete design's figures are in
section 9.8, and after the core's timing round (session A5b) in 9.9.

## 1. Blocks

```
                 +--------------------------------------------------+
   85.13 MHz --->|  one clock domain                                |
                 |                                                  |
                 |  +--------+  I port   +---------+               |
                 |  |        |---------->| I cache |--+            |
                 |  | cr68020|           +---------+  | fill       |
                 |  |  core  |  D port   +---------+  v            |
                 |  |        |---------->| D cache |->+--------+   |      SDRAM
                 |  +--------+     |     +---------+  | SDRAM  |<--+----> 32 MB
                 |   ^ ipl  |      |     +---------+  | ctrl   |   |
                 |   | reset|      +---->| write   |->+--------+   |
                 |   |      |      |     | buffer  |               |
                 |   |      |      |     +---------+               |
                 |   |      |      |     +---------+   +--------+  |
                 |   |      |      +---->| Chip RAM|-->| Amiga  |<-+----> 68000 socket
                 |   |      |      |     | queue   |   | bus    |  |      (bus switches)
                 |   |      |      +------------------>| master |  |
                 |   |      |      |  (I port too)     +--------+  |
                 |   |      |      |     +---------+       |       |
                 |   |      |      +---->| autoconf|   grid, E,    |
                 |   |      |            | control |   reset, IPL, |
                 |   +------+------------| boot ROM|   arbitration |
                 |                       +---------+               |
                 +--------------------------------------------------+
```

| Block | File (planned) | What it does | Session |
|---|---|---|---|
| Top level | `rtl/adapter/b64_top.v` | Pins, the SDRAM clock output cell, wiring | A2 on |
| Decoder | `rtl/adapter/b64_decode.v` | Says for an address which of SDRAM, Amiga bus, own boards or nothing answers (the map of the specification, section 8) | A2 |
| Grid and E | `rtl/adapter/b64_grid.v` | The 7M synchroniser, the grid counter with its lock, the ticks, the E clock | A2 |
| Reset | `rtl/adapter/b64_reset.v` | Power-up hold, RESET and HALT in both directions, the RESET instruction's pulse | A2 |
| Port logic | `rtl/adapter/b64_ports.v` | Takes the core's two ports' requests, sends them to the bus master (data first) or answers them; grows into the cache and SDRAM front end | A2, A4, A5 |
| Amiga bus master | `rtl/adapter/b64_bus.v` | The 68000 cycle state machine with wait clocks, E-clock (VPA) cycles and BERR, the splitting of accesses; then interrupt acknowledge, arbitration, the IPL filter | A2, A3 |
| Chip RAM queue | in `b64_ports.v` | 8 writes waiting for the bus (it sits where the order of accesses is decided: queue first, then the data port, then fetches) | A3 |
| SDRAM controller | `rtl/adapter/b64_sdram.v` | Initialisation, open rows, burst reads, writes, refresh | A4 |
| Write buffer | in `b64_sdram.v` | 8 long word writes waiting for the SDRAM | A4 |
| Instruction cache | `rtl/adapter/b64_icache.v` | Section 5 | A5 |
| Data cache | `rtl/adapter/b64_dcache.v` | Section 6 | A5 |
| Own boards | `rtl/adapter/b64_zorro.v`, `b64_ctl.v` | Autoconfig of the two boards (`b64_zorro.v`); the control board's registers, the MapROM bits, the mode bit, the boot ROM and the reset vector counter (`b64_ctl.v`; the ROM's contents are `fw/bootrom.hex`, built from `fw/bootrom.s`) | A4 (RAM board), A6 |
| Debug channel | `rtl/adapter/b64_dbg.v`, `fw/dbgtext.py` | Section 7.1: counts, the trace of bus cycles, the serial port | A7 |
| Boot ROM | `fw/bootrom.s` | The program of section 9.2 of the specification | A6 |

## 2. Clocking

One clock: the board's 85.13 MHz. The 7M clock is never used as a clock;
it is a data input that the grid counter follows (specification,
section 3). Everything on the Amiga side happens at chosen steps of the
grid, in the pins' own flip-flops. This is why timing can close "by
structure": there is one clock, no clock crossing, and the slow 68000 bus
gives every path on that side many system clocks.

The paths that must make 11.75 ns are therefore all between the core's
two ports and the caches, and inside the SDRAM controller.

**Above 12x (session A9, not run on hardware).** `b64_top.v` has a
parameter `MUL` (12, 14 or 16). At 12 nothing changes: `clk` is the pin. Above,
`rtl/adapter/b64_clk.v` makes `clk` with a PLL; specification 3.1 gives the
reasons and the numbers.

```
clk_12x, 7M pin -> 12x grid -> counter 0..11 -> ref14 (2 x 7M) -> PLL x 7 (or 8) -> DCCA -> clk
                                             -> m7 (7M again) -> b64_grid, 14 (16) steps -> the bus master
```

There is still one clock for everything but that block. The grid's length
is a parameter of `b64_grid.v`; the bus master works from the grid's ticks
and did not change. Per speed: the SDRAM's refresh, latency and power-up
wait (`b64_sdram.v`), the power-up hold (`b64_reset.v`), the debug channel's
baud rate, seconds and refresh alarm.

## 3. Serving the core's two ports

The core's rules (`docs/INTERFACE.md`): a request stays up until it is
acknowledged; the fastest answer is in the clock after the request (a
"2-clock" access); the acknowledge must come from a register, or from a
register through at most one LUT.

Each port has a small state machine and the decoder's answer for the
port's address:

| Where the address belongs | Instruction port | Data port |
|---|---|---|
| SDRAM | instruction cache; a miss asks the SDRAM controller for a line | data cache for reads; writes go to the write buffer and, on a hit, to the cache |
| Amiga bus, Chip RAM write | (does not occur) | Chip RAM queue |
| Amiga bus, anything else | asks the bus master for two word cycles | waits for the queue to be empty, then asks the bus master |
| Own boards | (not decoded: instruction fetches from the boot ROM go the same way as data, through the board's read port) | answered inside, 3 clocks |
| Nothing | zero, 3 clocks | zero, 3 clocks |

Shared resources and who goes first:

- **The SDRAM controller** takes one read (a line fill) at a time. The
  data port's fill goes before the instruction port's when both wait.
  Writes from the buffer are done when no fill is waiting, except that a
  fill for a line with a write still in the buffer lets the buffer drain
  first.
- **The bus master** takes one access at a time: first the queue's
  writes, then the data port, then the instruction port. (The data port
  first, because the core's instruction is waiting on it; the
  instruction port only reads ahead.)

An instruction fetch that the core gives up (the address changes before
the acknowledge) is finished quietly on the Amiga bus if its first cycle
has started, and its result dropped.

## 4. The Amiga bus master

A state machine that moves only on grid steps 0 and 6 (the two edges of
7M). Its states are the 68000's: S0 to S7 with the wait loop after S4,
the three extra states of an E-clock cycle (wait for E clock 1, VMA
low until E falls, VMA held half a clock), "bus granted away", and
"held" (HALT, reset).

One access from a port is up to three cycles (specification, 4.6). A
small counter walks through them; the address and the data lanes for
each come from the access's address and size.

All outputs are registers in the pins. The data pins' input registers
load at the grid step that starts S7 (and where E falls, for an E-clock
cycle). DTACK, VPA, BERR, BR, BGACK, the IPL lines, RESET and HALT pass
two flip-flops each.

### 4.1 What decides how long a cycle takes

| Cycle | 7M clocks | System clocks |
|---|---|---|
| Any cycle with DTACK in time | 4 | 48 |
| Each time DTACK is late (Chip RAM during display DMA, for example) | +1 | +12 |
| CIA | 10 to 19 | 120 to 228 |
| Waiting for the next S0 when a request arrives | 0 to 1 | 0 to 11 |

A long word fetch from the real ROM is two cycles: about 100 system
clocks. This is why code must run from SDRAM (MapROM, fast RAM) for the
core's speed to show, and why the first plan does not try to make the
Amiga bus itself faster.

### 4.2 Chip RAM write queue

8 entries of address (21 bits), data (32) and size and offset. A write
is acknowledged in 2 clocks if there is room. The bus master empties it
in order. The data port's state machine does not start any other Amiga
bus access while the queue holds something.

## 5. The instruction cache

Direct mapped, 1,024 lines of 4 long words, indexed by the SDRAM address.

- **Data:** 4,096 x 32 bits. Eight block RAMs in their 4,096 x 4 shape,
  so one read address reaches all of them and there is no multiplexer
  after them. The output goes straight to the core's `i_rdata`
  (through one 2-way choice, below).
- **Tags:** 1,024 x 12 bits (a valid bit and the 11 address bits above
  the index) in one block RAM, and a second copy that the data port
  reads to find out whether a write hits a cached instruction line.

### 5.1 Why there are two kinds of hit

A block RAM gives its output in the clock after the address, and on this
FPGA that output is late in the clock: 5.8 ns after the edge, by the
tool's timing data, before any routing. What can follow it in the same
clock was found by measurement, in four steps (section 9.1):

- A tag compare that leads on into a state machine: 14.7 to 15.5 ns.
- A tag compare into a register through shared logic: 12.3 ns.
- A tag compare into a register of its own, nothing else: 11.6 to
  12.1 ns. A 12-bit equality is 4 to 6 LUT levels as the tools build it.
- The RAM's output into a register, the compare in the next clock: fits.

So the rule of this design is: **a block RAM's output goes into a
register and nowhere else** (for data, through at most one 4-way
choice). An acknowledge decided from a tag RAM therefore comes late, and
the common case must not need the tag RAM at all:

- **Fast hit, 2 clocks.** Four registers hold the addresses of the four
  lines used most recently. They are compared with the core's address in
  the request's own clock (the address comes early in the clock), and
  the acknowledge register is set from that. The data RAM is read in
  the same clock regardless; its output is right if the line is in the
  cache, which the registers guarantee. A fifth register holds "the
  line after the one last fetched from", looked up in the tag RAM ahead
  of time, so that straight-line code crossing into the next line is
  also a fast hit.
- **Ordinary hit, 5 clocks.** The tag RAM's output is registered, then
  compared into a second register; the acknowledge follows from that.
  The line then enters the recent set.
- **Miss.** The line is read from the SDRAM in one burst that starts at
  the long word wanted. That long word goes to the core directly (the
  2-way choice above) while the burst continues into the data RAM. The
  tag is written when the burst is complete.

Any change of a tag (a fill, an invalidation by a data write, a clear)
removes that line from the recent set and the next-line register.

On bench c, 97% of the fetches are fast hits (section 9).

### 5.2 Clearing

`cache_clr`, a change of the MapROM state or of the fast RAM's
configuration: the state machine writes all 1,024 tags invalid (1,024
clocks, during which fetches wait). `cache_clre`: one tag.

### 5.3 As built (session A5, `rtl/adapter/b64_icache.v`)

- **The next-line register** is filled by a look-up that starts with
  every acknowledge of a fetch from the cache and takes 4 clocks (tag
  RAM, register, compare, register; 3 since session A8, see 5.4). It uses the tag RAM's read port
  when no ordinary look-up needs it. Code that enters the next line
  before the look-up is done waits for it: such a fetch takes 3 or 4
  clocks.
- **Line fills** start at the wanted long word and give each beat to
  the core as it arrives if the core asks for exactly that address;
  the fetch that follows a taken branch out of the line simply waits
  for the fill to end.
- **Strict mode** with the cache off (or frozen, on a miss): one long
  word is read from the SDRAM for each fetch, 9 clocks or more.
- **Writes.** The data cache hands every SDRAM write to the
  instruction cache in three stages, one clock apart (the address
  as the write buffer gets it, then twice registered), and the write's
  own request clock is seen one clock later through a register. In
  those four clocks no fetch from a line with the same four low index
  bits is answered or looked up (comparing four bits keeps the path
  short; the cost is a few held fetches). The second copy of the tags
  is read with the data cache's own tag address; a match makes the tag
  invalid in the third stage, and the recent-line and next-line
  registers drop a line with the write's index at the first stage.
- **A fill and a write that meet.** A fill whose line is written while
  it runs is "poisoned": the beats already given to the core stand (the
  fetch was asked for before the write), the tag is not written, and
  the next fetch reads the line again. One case needed a register of
  its own: a write asked for in the very clock in which the fill
  writes its tag. The second copy is then read with the old tag, so
  the line just written is remembered for one clock and the snoop is
  told that it matched. (The first version looked at the data port's
  request directly; that was the cache's worst path, the data address
  from the core's adder into the acknowledge. The random test found
  the hole that the register opened within 70,000 clocks.)
- **Clears go first:** no hit is given in or after the clock of a
  `cache_clr` or `cache_clre` pulse until the clear is done; a fetch in
  progress waits, it is not repeated or dropped.
- **A map change** (`map_chg`) empties the recent-line registers and
  starts the full clear; a fetch in flight across it is taken again
  under the new map.

### 5.4 Session A8 (simulation): the next-line look-up in 3 clocks

**What.** The compare's result is used in the clock after the compare, and
not first copied into the next-line register's valid bit.

| Clock | | |
|---|---|---|
| `nxv1` | the acknowledge that starts it | the tag memory is read for the next line |
| `nxv2` | | the tag arrives |
| `nxv3` | | the tag, registered, is compared (`in_m`); the line's address goes into the next-line register `in_la`, whose valid bit is cleared |
| `nxv4` | **the line can be hit** | "valid" is the valid bit or `in_m`; the valid bit takes `in_m` over |

**What stops a look-up.** In `nxv1` to `nxv3`: a write that may be to its
line in stages 1 to 3 (four address bits), any write to the tags, a clear,
a change of the map. From `nxv4` on the address is in `in_la`, so the rules
that drop a line from that register (a write's index in stage 1, a line a
fill replaces, a cleared entry, a clear, a map change) cover it, and the
rules that hold a fetch while a write is on its way cover the hit itself.
Two look-ups can overlap: one in `nxv1` while the one before is in `nxv2`
or `nxv3`. Each has its own compare with the writes. (The first version had
one compare for both, which looked at the new line only; a write to the old
one was missed and the line stayed. The random test found it within
0.9 million clocks.) If the new look-up is for
another line and the old one is in `nxv2`, the old one is given up, because
its tag to compare with is replaced.

**The registers no longer wait for the hit.** The next line's address and
the acknowledged line's place in the SDRAM follow the core's address in
every clock, and `nxv1` picks them up one clock later. Until then about 77
flip-flops had the fast hit's decision (five compares of 28 bits) on their
enables; that was the worst path of item 2's netlist.

**Tests.** The random test; must-fail run: fault bit 31, a write does not
stop a look-up.

## 6. The data cache

Direct mapped, 1,024 lines of 4 long words.

- **Data:** 4,096 x 32 bits in eight block RAMs of 4,096 x 4, two per
  byte, so that bytes can be written separately and no multiplexer
  follows the RAMs.
- **The read path: one 4-way choice per byte, then a register.** The
  RAM gives the long word that holds the access. Which of its bytes
  goes to which byte of the right-justified `d_rdata` (or none: zero) is
  worked out from the address and size ahead of time and registered.
  The chosen bytes go into a register, and that register drives
  `d_rdata` (through one 2-way choice with the register for everything
  else: Amiga bus data, the own boards, an access over two long words).
  The register is needed because the core puts a multiplexer level
  (size and sign extension) between `d_rdata` and its own register:
  the RAM's late output, a byte choice and the core's level together
  measured 12.7 to 13.3 ns; with a general byte shifter and two RAM
  halves (to read a long word at any offset at once, the first idea)
  13.8 to 14.6 ns.
- **So a data read hit takes 3 clocks at best** (fast hit; 6 for an
  ordinary hit), one more than the instruction side, whose RAM drives
  registers in the core directly. Section 9.2 gives the cost and names
  the way to win the clock back.
- **Tags:** 1,024 x 12 in one block RAM.
- **Fast and ordinary hits** are told apart as in the instruction
  cache, with four recent-line registers (no next-line register).
  *(Since session A8 a table of 16 lines: 6.2.)*
- A read that crosses a long word boundary (a misaligned word or long
  word) is done as two reads of the RAM and put together in the
  register: 3 clocks more. On bench c 246 of 3,292 data reads do this.
- **Writes:** acknowledged in 2 clocks when the write buffer has room
  (one entry per long word touched; a write over two long words takes
  two entries and one clock more). The cache is updated two clocks
  later if the line is present: the recent registers say so at once,
  the tag RAM three clocks later. A read of the same long word in those
  clocks must see the new data: the real design compares the
  pending write's address with the read's and holds the read one clock
  (the skeleton does not have this; it is a 12-bit comparator).
- A write miss does not load the line. Measured on bench c, loading it
  gains 0.004 clocks per instruction, not worth the logic.

### 6.1 As built (session A5, `rtl/adapter/b64_dcache.v`)

(The recent lines and the reads over two long words are different since
session A8: 6.2 and 6.3.)

- Read hit on a recent line: 3 clocks; other hit: 5 (the plan said 6);
  a read over two long words: 6 when both are in recent lines,
  otherwise the two halves are done one after the other, 9 to 13.
- A write is pushed into the write buffer in the clock of its request
  and acknowledged in the next (3 clocks over two long words). The
  cache's bytes are written three clocks after the request, when the
  tag has been compared. The pending-write comparator holds every
  read while a write is in those three stages, and for two clocks more
  a read whose long word has the same six low address bits as the
  write's (a read over two long words: any).
- A fill gives its acknowledge when the wanted long word has arrived
  and goes on in the background; it starts only when the write buffer
  is empty.
- The four byte lanes are four memories of 4,096 x 8 (two block RAMs
  each), written by lane.

### 6.2 Session A8 (simulation): the recent lines are a table

**What.** The four recent-line registers are replaced by a table of 16
entries in distributed RAM, addressed by the four low bits of the line.
An entry holds a valid bit and the other 17 bits of one line's address,
and means "this line is in the cache".

**Timing.** The table is read in the request's clock, straight from the
core's address register (these bits are the same before and after the
address decoder), into a register. In the next clock one compare of 18
bits decides the 3-clock hit. The four registers needed four compares of
21 bits there, eight would need eight.

**Why it is correct.** A line can leave the cache in two ways only: a
fill puts another line with the same ten index bits in its place, or a
reset clears all tags. Lines with the same index have the same entry, so
the fill's own line, written into the table in the clock in which its tag
is written, overwrites the old one; no read is taken between the start of
a fill and that clock. The clearing after a reset goes through the
table's entries beside the tags. So no search for an entry to drop is
needed. Writes do not matter: a write never loads or removes a line. An
entry is written by a fill and by an ordinary hit, both at the end of an
access, and read at the start of the next.

**Tests.** The random test compares every read with the plain memory
model; its addresses collide in the index all the time. Must-fail run:
fault bit 28, a fill that does not write the table (the old entry then
gives a 3-clock hit on the wrong line).

### 6.3 Session A8 (simulation): one pass for a read over two long words

**What.** The memories (data and tags) are addressed with the first long
word in the request's clock, as for every read, and with the second one
in the next clock. Both answers then follow each other through the same
registers. There is no second look-up and no second reading of the data.

| Clock | State | Memories addressed with | First long word | Second long word |
|---|---|---|---|---|
| 1 | S_IDLE | first | | |
| 2 | S_CHK | second | memory output | |
| 3 | S_T1 | second | in the register; its tag is compared; goes to `xa` | memory output |
| 4 | S_T2 | | hit or miss known | in the register; its tag is compared |
| 5 | S_T3 (two lines only) | | | hit or miss known |

The acknowledge is in clock 5 if both long words are in one line (one tag
decides), in clock 6 if they are in two. Before: 6 or 9 for one line (6 if
it was a recent one), 11 or 13 for two. A wait for a pending write comes
on top, then as now.

**A miss** in S_T2 fills the first line, a miss in S_T3 the second; then
the pass is made again from the start (state S_XW, which addresses the
first long word). The two lines follow each other, so their indexes
differ and the second fill cannot remove the first line: at most two
fills and three passes. A pass after a fill costs up to 5 clocks beside
the fill.

**Pending writes.** The pass is right only if every write to either long
word is in the memory before the clock of the first reading. The write of
stage 3 is in the memory for a reading in stage 4 or later. In S_CHK the
first reading was one clock ago, so no write may be in stages 1 to 4
then; stage 5 is safe. If one is, the pass starts again from S_XW, as
soon as stages 1 to 3 are empty. No address is compared. No new write
can come meanwhile: the port is busy with the read.

**The recent lines** (6.2) are not asked: the tag memory decides in the
same time. Lines found or filled by such a read do go into the table.

**The choice of address** ("second") comes from the state and the
registered "over two" bit only. A first version had it in a register set
by the decision to take the access, which comes through the address
decoder; that left 0.73 ns on the worst seed.

**Tests.** The random test makes reads of every size at every offset, at
line ends and behind writes. Must-fail runs: bit 29 (the second line's
tag is not looked at), bit 30 (only these reads do not wait for writes).

## 7. SDRAM controller and write buffer

A state machine with these sequences (system clocks; CAS latency 2):

| Operation | Sequence | Clocks until the first data, row open / row to be opened / another row open in that bank |
|---|---|---|
| Line read | [precharge, 2] [activate, 2] read; 8 words arrive from 3 clocks after the read command, one per clock | 4 / 6 / 8 to the first word; the first long word is complete one clock later |
| Long word write | [precharge, 2] [activate, 2] write, write | 2 / 4 / 6 |
| Refresh | precharge all, 2; refresh, 6 | 8, every 640 clocks |
| Initialisation | 200 µs wait, precharge all, 2 refreshes, mode register | once |

A register per bank holds the open row and a valid bit. The row's
minimum open time (4 clocks) and the write recovery time (2 clocks) are
counted before a precharge.

Read data path: pin flip-flops (falling or rising edge, a parameter),
one more register, then two words are put together into a long word.
The long word goes to the cache RAM's write port and, for the first one,
to the port's direct register.

The write buffer is a first-in first-out memory of 8 entries (SDRAM
address 23 bits, 4 byte enables, 32 data bits) in distributed RAM.

Added to the cache side's own clocks, the specification's targets
follow: an instruction miss gives its long word after about 13 clocks
with the row to be opened; a data miss after about 15.

As built in session A4 (`rtl/adapter/b64_sdram.v`; the clocks count from
the one in which the controller first sees the request):

| Operation | Sequence | Clocks |
|---|---|---|
| Read of n long words (1 to 4) | take the request and compare its row with the bank's open row, into registers; choose the command; [precharge, 2] [activate, 2]; read; a burst stop for fewer than 4 long words | the first long word is offered in clock 6 with the row open, 8 with the bank closed, 10 with another row open; each further one 2 clocks later; the controller is free 2 clocks after the last |
| Long word write (from the write buffer) | the same start; write, write; one clock of recovery | 5 with the row open, 7, 9 |
| Refresh | [precharge all, 2 (only if a row is open)]; refresh, 4 clocks until the next command (6 until the next activate, by the start sequence) | every 640 clocks |

- The row comparison was first made in the clock that chooses the
  command. That path (write buffer or read address, the open-row
  memory, a 13-bit comparison, the command choice, the address pins'
  flip-flops at the edge of the chip) was the worst path of the whole
  design on one seed of eight (11.29 ns). The comparison now happens one
  clock earlier, in the clock in which the request is taken, at no cost
  in clocks: the request was already taken into a register in that
  clock.
- Every pin of the SDRAM has its flip-flop in the pin's cell (commands,
  addresses, data out); the data-out enable is one flip-flop for the 16
  pins. Read data: a flip-flop per pin at the falling edge (or none),
  then one at the rising edge; a long word is the previous word's
  register and this one.
- The write buffer is 8 entries of 59 bits in distributed RAM, in the
  controller. `wb_room` is a register: "at most 6 entries used", so a
  port may push in two successive clocks after seeing it high.

Without caches (session A4) `b64_ports.v` adds to this: one clock to
take the core's request and choose the port, one to pass the data and
the acknowledge through the port's registers. A read is 9 clocks from
the core's request to its acknowledge with the row open; a write 2.

### 7.1 The debug channel (`rtl/adapter/b64_dbg.v`)

What it shows is in the specification, section 15.1. How it is kept
small and out of the way:

- **Taps.** Every input goes into a register of this module first, so
  that a tapped signal gets one more load and no logic. Nothing is taken
  from the core's address outputs or from a flip-flop that sits in a
  pin's cell (a second load would pull it out of the cell): the bus
  cycle comes from the bus master's own state (`dbg_*` outputs of
  `b64_bus.v`), the program's position from the fetch register of the
  instruction cache, not from the core's `dbg_pc`, which would put 32
  loads on the core's most critical register.
- **Counts.** 16 counters of 24 bits in distributed RAM. An event sets a
  flip-flop; a counter that goes round the 16 places adds it. One adder
  for all, and two events of one kind must be 16 clocks apart (bus
  cycles are 48 apart). Reads of the SDRAM can be closer; they pass a
  small count of their own.
- **Trace.** 512 entries of 72 bits, two block RAMs. An entry is written
  when its cycle ends.
- **Text.** The lines are a table in one block RAM (1,024 words, made by
  `fw/dbgtext.py`): a word is a character, or "field n with so many
  digits". The value is chosen through two registered steps; there are
  thousands of clocks between two characters.
- The module is synthesised as a unit of its own (`keep_hierarchy`), so
  the mapping of the rest does not see it.

Parameters of the top level: `DEBUG`, `DBG_BAUD` (clocks per bit, 739),
`DBG_SEC` (clocks per second), `DBG_WD` (the watchdog is 2^n clocks, 26).

## 8. Simulation: the Amiga model and the test ROM

All of it is new, in `tb/adapter/`, with Verilator as for the core. The
reference gateware's test bench is not reused (it is built around its
own CPU); two of its timing numbers are.

### 8.1 The model of the Amiga side (`tb/adapter/amiga_model.*`)

A C++ model driven by the adapter's pins, clocked at the system clock
so that it can check timing in system clock steps.

| Part | Behaviour, and where it is from |
|---|---|
| 7M | Derived from the bench's clock with a settable phase, so that the grid's locking and every `PHASE_OFS` can be tested |
| Bus switches | The model sees the bus only through the five enables; a driven pin with its switch off is invisible, two drivers at once are an error |
| Bus checker | Checks every cycle against the 68000 manual's rules as the specification's section 4 lists them: address stable before AS and until after it, strobe order, R/W, write data before the strobes and held after, AS high time, function codes. Counts cycles by kind. This checker is the main test of the bus master |
| Address decoder and DTACK | Chip RAM, ROM and custom chip addresses get DTACK at a settable delay after AS (first value 294 ns, the reference bench's figure); CIA addresses get VPA; settable extra wait clocks to stand for display DMA, also random |
| Chip RAM | 512 KB to 2 MB array. Read data valid a settable time after AS (first value 400 ns) and invalid (random) before, so that a wrong latch step shows |
| ROM | An array loaded from a file, at `$F80000`, mirrored as a 256 KB ROM would be when the file is that size; shown at address 0 while the overlay is on |
| CIAs | Two register sets with VPA cycles checked against E and VMA (address and VMA before E rises, data taken when E falls, VMA held). Enough behaviour for the tests: the overlay bit of CIA-A's port, one timer counting E, an interrupt flag register that clears when read |
| Custom chips | A few registers at `$DFF000`: interrupt enable and request (with the level they raise on the IPL lines), a readable beam counter, a serial data register that prints (the test ROM's console) |
| Interrupts | IPL lines from the model's interrupt request and enable registers; the three lines can be set to change a little apart. Interrupt acknowledge cycles are answered with VPA, or with DTACK and a vector for one test |
| Another bus master | A scripted device: BR, wait for BG and for the adapter's cycle to end, BGACK, a few read and write cycles of its own to Chip RAM, release. The checker verifies the adapter drives nothing meanwhile |
| Reset | RESET and HALT as open-drain lines with pull-ups; the model can pull RESET (a keyboard reset) and sees the adapter's own |
| Expansion device | One autoconfig board behind `cfgout_n`, to check the chain |
| SDRAM | A model of the IS42S16160J's commands and timing rules, written from its datasheet: it stores data, and reports any command that breaks a rule of the specification's table 12.1 |

### 8.2 The test ROM (`tb/adapter/rom/`)

A ROM image of this project's own, assembled with `m68k-elf-as`, never a
Kickstart. It has reset vectors and runs tests that print "pass" or
"fail" lines through the model's console register; the bench compares
the log with an expected file, as the core's directed tests do.

1. Start-up as a Kickstart does it: runs from the ROM while the overlay
   shows it at address 0, turns the overlay off through the CIA, tests
   Chip RAM.
2. Bus: byte, word and long word reads and writes at even and odd
   addresses in Chip RAM; CIA register reads and writes; a custom
   register write followed at once by a read.
3. The queue: a burst of Chip RAM writes followed by a read of the
   same; a Chip RAM write followed by a register write (order checked
   by the model).
4. Autoconfig: reads both boards' registers nibble by nibble, checks
   them, assigns addresses, then finds the model's own board behind
   them; shut-up and the smaller sizes.
5. Fast RAM: pattern tests across rows and banks, misaligned accesses
   across long words and cache lines, write then read at once,
   self-modifying code (write an instruction, run it) with and without a
   cache clear.
6. Interrupts: each level through the model's registers, the
   acknowledge cycle, a handler that clears the request, a level 7.
7. MapROM: copy the ROM to the image, switch on, RESET, check that the
   code now runs from SDRAM (the model sees no ROM cycles) and that the
   vectors came from the image; a reset from outside; power-up clears
   it. As built in session A6: load on, the ROM copied through its own
   addresses, three places of the copy changed (a mark, a routine's
   result, the reset vector to a second entry that sets a register);
   active on and the program goes on from the image; writes with and
   without load; the key; no ROM cycle counted by the model; off right
   after a routine ran from the image, and on again; the RESET
   instruction (active stays, load goes); two resets from outside,
   entered through the image's vector; off at the end. "Power-up clears
   it" is seen only as zeros in the registers at the cold start.
8. Arbitration: the scripted master takes the bus while the ROM runs a
   loop in fast RAM (which must go on) and one in Chip RAM (which must
   wait).
9. The boot ROM: a stand-in for Kickstart's call of the boot vector,
   with a stub `AddMemList` that checks its arguments. As built in
   session A6: the control board's registers at every size, the key and
   what is not a register; then what the documentation says
   expansion.library does: the image found at the board's base plus the
   boot vector, its first byte (word wide, configuration time), a boot
   routine offset that is not zero, the size, the image copied to
   Chip RAM by words and compared with the bytes at the board's base
   (the repeat), and the configuration routine called in the copy with
   A0, A2, A3, A5 and A6 as the system sets them, against a stand-in
   for exec whose entry -618 records D0, D1, D2, A0, A1 and A6 and then
   spoils D0, D1, A0 and A1; the result, the five arguments, the name
   in the copy, the kept registers and the stack pointer are checked.
10. bench c from fast RAM, for the clocks per instruction on the real
    adapter RTL.

11. The ROM link (session A7, part 3; specification 8.1, requirement
    W-1): a ROM of its own, `rom/link.s`, in eleven phases (the eleventh
    since A14b, below). 1 to 5 read the
    window `$FA0000` - `$FBFFFF` by words, long words and bytes, also at
    odd addresses and the same address again and again; 6 uses `MOVEM`,
    `CMPM` and memory to memory moves; 7 the other ROM area, `$E04000`.
    These run from fast RAM twice: out of the instruction cache, and with
    the cache emptied in every round. 8 runs the loops from the ROM
    itself; 9 is straight ROM code without interrupts, where every word
    must be fetched once and in order; 10 has bus errors between and
    inside the reads. A timer interrupt arrives all the time. Phase 11
    (A14b, for the core's branch predictor) calls a subroutine in fast
    RAM from the ROM, whose return the core has learnt in fast RAM, and
    the subroutine comes back somewhere else: no fetch from the ROM may
    go back to a lower address, as it would if the return were guessed.
    `link_check.h` holds the list of cycles each phase must make, written
    from the program's meaning and not recorded from a run, and compares
    it with every cycle in ROM space. Fault bits 26 (the bus master runs
    one ROM read twice) and 27 (the data port keeps a ROM word and
    answers the next read of it) are the two must-fail runs.

The core's own regressions (`make -C tb ref` and the others) stay as
they are; the adapter gets `make -C tb adapter`.

When a real Kickstart is to be tried in simulation, the owner gives a
path outside the repository; the bench takes the ROM file by argument.

## 9. Measurements

### 9.1 Size and timing of the skeleton

`syn/adapter/run.sh`: yowasp-yosys `synth_ecp5 -abc9`, then
yowasp-nextpnr-ecp5 for the LFE5U-25F-6BG256C with
`syn/adapter/base64_revc.lpf` (all 118 pins placed), seeds 1 to 4,
target 85.13 MHz.

Seven runs were made; each changed the structure after reading the
worst path of the one before. Cells are nextpnr's TRELLIS_COMB count
(LUT4, carry and distributed RAM cells), the measure of the 24,288.

| Run | What changed | Cells | Worst path, seeds 1 to 4 (ns) | Worst path runs from, to |
|---|---|---|---|---|
| 1 | first skeleton: tag compare feeds the state machines; data RAM in two halves with a byte shifter | 8,310 | 14.98, 15.46, 14.72, 15.14 | tag RAM, through compare and hit, to the SDRAM request and the cache write address |
| 2 | tag compare result registered | 8,418 | 13.77, 14.58, 13.78, 13.87 | data RAM, through the shifter and the core's size and sign level, to the core's data register |
| 3 | data cache as one memory, one 4-way choice per byte | 8,158 | 12.72, 13.31, 12.89, 13.09 | the same, shorter |
| 4 | data read registered before `d_rdata` (shared register) | 8,249 | 12.30, 12.87, 12.51, 12.78 | data RAM to that register through its other sources; tag RAM to the next-line flag |
| 5 | a register of its own after every RAM compare and for the RAM's data | 8,450 | 12.10, 12.10, 11.62, 12.14 | tag RAM, 12-bit compare, register |
| 6 | tag RAM outputs registered before the compare | 8,242 | 11.56, 11.13, 10.97, 11.83 | inside the core (two seeds); write buffer to SDRAM state; the core's data address through the recent-line compare |
| **7** | the data address register no longer waits for the hit decision | **8,244** | **11.41, 11.67, 11.00, 10.80** | the core's data address through the recent-line compare to the data port's state; inside the core |

**Result of run 7: 8,244 cells (34% of the device), 3,299 flip-flops,
27 block RAMs of 56 (8 in the core, 8 instruction cache data, 8 data
cache data, 2 instruction tags, 1 data tags, 1 boot ROM), 4 DSPs, 66
distributed RAM cells. All four seeds meet 11.75 ns; the slowest is
11.67 ns, a margin of 0.08 ns.**

The core alone is 5,185 LUT4 with a worst path of 10.93 ns, so the
adapter's skeleton is about 3,060 cells. The owner's existing build
uses about 15,500 cells; routing gets hard above about 18,000. (Note of
20 December 2026: that 18,000 is the experience of the owner's existing
build, not of this design, and is no longer a limit here. This design's
timing decides, and the chip's 24,288 cells; see the top of `PLAN.md`.)

What the margin says. The block RAM paths, which were the structural
problem, are gone from the list. What is left at 11.0 to 11.7 ns is
(a) the fast-hit decision: the core's address register, four 28-bit
compares, and the port's state, all in the request's clock, and (b)
paths inside the core, which had 0.82 ns of margin when the core was
alone in the FPGA and have less with 3,000 more cells around it. 0.08 ns
is not a margin to build on. Sessions A2 to A6 must win some back, and
the ways are known: compare only the address bits that can differ (the
upper bits of an SDRAM address are fixed), take the compare out of the
data port's next-state logic as run 7 began to do, and keep the adapter's
registers that talk to the core few and near it. Size and timing are
re-measured in every session; a session that ends below about 0.3 ns
says so in its log.

Not verified in this run: that the bus and SDRAM pins use the pins' own
flip-flops (the constraint file and the skeleton ask for it, the
tool's report was not checked for it), and the pin-to-pin delays.
(Session A2 checked the bus pins: section 9.3.)


What the skeleton holds: the core; the bus master with grid, E, reset,
IPL filter, splitting and tristate pins; the Chip RAM queue; the SDRAM
controller with open rows, bursts, refresh and initialisation; the
write buffer; both caches with tags, recent-line registers, next-line
look-ahead and the snoop copy; autoconfig for two boards, the control
register and a boot ROM block RAM. What it lacks: the arbitration state
(a few flip-flops), the SD card (later stage), the pending-write
comparator of section 6, and everything simulation will show to be
missing. The real design should be expected to grow by some hundreds of
LUTs.

What it is not: correct. It has never been simulated, and at least one
error is known (the SDRAM read data is taken one clock off).

### 9.2 bench c estimate

`make -C tb est`: the real core in Verilator, with a model of the
adapter that decides only how long each access takes (`tb/tb_est.cpp`;
its header lists the parameters). The program runs in the 32-bit fast
RAM at `$08010000`, as it will on the board. Result checked: D0 =
`$61FEF797`, 7,383 instructions in the timed pass.

| Case | Clocks | Clocks per instruction |
|---|---|---|
| The core alone, every access 2 clocks (its own figure) | 29,958 | 4.058 |
| **The adapter as run 7 has it** (instruction: fast hit 2, ordinary hit 5, miss 13; data: fast hit 3, ordinary hit 6, miss 15, a read over two long words 3 more; write 2, SDRAM write 6, open rows, 8-entry write buffer) | 34,324 | **4.649** |
| The same, both caches empty at the start of the timed pass | 35,010 | 4.742 |
| The same, cold, misses 2 clocks slower and SDRAM writes 2 clocks slower | 35,294 | 4.780 |
| Without the recent-line registers and next-line look-ahead (every hit ordinary) | 42,049 | 5.695 |
| Caches of 8 lines each (to see what misses cost: 668 instruction and 262 data misses) | 42,123 | 5.705 |
| If fast data hits took 2 clocks (the improvement below) | 33,013 | 4.471 |
| The first skeleton's figures (ordinary hit 3, misses 11 and 13, data hit 2, any read in one access): 15 ns, did not close timing | 30,844 | 4.178 |

In the planned case 6,431 of 6,646 instruction fetches and 3,626 of
3,970 data read hits are fast hits; there are 4 instruction misses and
no data miss in the timed pass, and the write buffer is full once.

The estimate moved from 4.178 to 4.649 as the skeleton was made to
close timing: each register added after a block RAM is a clock on some
path. Every case is still far below the 7.0 of the requirement and the
incumbent's 7.03.

The one clock that costs most is the data read's (3 instead of 2). It
can be won back for the common case by keeping the four recent data
lines (16 long words) in distributed RAM as well, whose output is
early in the clock: one 16 x 32 memory, 8 cells, written whenever the
block RAM is. That is worth 0.18 clocks per instruction on bench c and
is left as an option for session A5, after the plain design works. Two cautions: bench c is 1,302 bytes of code and fits any cache,
so it says little about misses (the 8-line row is there for that); and
these are latencies the RTL must still reach. Session A5 measures the
real figure.

### 9.3 Session A2: the real top level, and the full top level again

`syn/adapter/run.sh` now measures two designs, both with the Rev C pin
file, seeds 1 to 4:

- `DESIGN=top`: `rtl/adapter/b64_top.v` as it is after session A2 (the
  core, grid, E, reset, decoder, port logic, bus master; no SDRAM, no
  caches);
- the default: the **full top level**, which is the skeleton of 9.1 with
  its bus master replaced by the real `b64_grid.v`, `b64_reset.v` and
  `b64_bus.v`. The SDRAM, the caches and the own boards are still
  skeleton. Stand-ins of a few flip-flops remain for what A3 adds
  (interrupt level, arbitration, autovector).

| Design | Cells | Flip-flops | Block RAMs | DSPs | Worst path, seeds 1 to 4 (ns) | Margin on the worst seed |
|---|---|---|---|---|---|---|
| `b64_top` (session A2's real RTL) | 5,687 | 1,989 | 8 | 4 | 10.69, 10.81, 11.17, 10.31 | 0.58 ns |
| full top level | 8,414 | 3,315 | 27 | 4 | 11.42, **11.89**, 11.40, 10.64 | **none: seed 2 misses 11.75 ns by 0.14 ns** |

The real adapter logic of session A2 is about 500 cells (5,687 less the
core's 5,185).

**The margin was not won back.** What was done, and what was learned:

1. *The data port's hit decision was taken out of the request's clock.*
   The core's data address now goes into one register, into the RAMs'
   address pins and into the short decode of a write, and nowhere else.
   The recent-line compare, the address class and the choice of the path
   are made in the next clock from that register, while the RAMs are
   being read. A read hit still takes 3 clocks, a write 2, a tag hit 6,
   so the bench c estimate does not move. The second long word of a
   crossing read is addressed from a register through a 2-way choice
   instead of an adder. After this, no path from the core's data address
   is the worst path on any seed (in 9.1 it was on two of four).
2. *The core is synthesized as a unit of its own* (`keep_hierarchy` on
   its instance, in the skeleton and in `b64_top.v`). When the core was
   flattened into the changed adapter, the same path of the core (the
   instruction register to the early decode register) came out deeper
   and was the worst path on all four seeds, up to 12.88 ns. Kept as a
   unit, the core's logic is the same whatever the adapter around it
   looks like. It costs about 280 cells (logic the flattened flow
   removes across the boundary).
3. *What is left is the core's own paths.* On 8 seeds (used here to
   measure the spread, not to choose a result) the worst path of the
   full top level is 10.5 to 11.9 ns, mean 11.4; six of the eight
   worst paths are inside the core (instruction register to early
   decode and to the decode-valid flag), the other two are a data cache
   RAM's output to its register (11.40) and the write buffer to the
   SDRAM's state (10.53). The skeleton of 9.1, measured the same way, gives 10.8
   to 11.9, mean 11.3: its seed 7 misses 11.75 ns too, so its "all four
   seeds meet" was partly luck. The same core in the small `b64_top` is
   10.0 to 11.2, mean 10.7, and alone in the device 10.65 to 10.93.
4. *It is not the adapter's connections to the core.* Two diagnostic
   builds (not kept) put a register on both of the core's addresses
   before anything of the adapter, and a register on both read data
   buses before the core. Neither moved the mean (11.4 and 11.45). A
   tighter clock constraint gives bit-identical results: the tools
   already place for the shortest worst path.

So the core's paths of about 10.7 to 10.9 ns grow by 0.5 to 1 ns when
2,700 cells and 19 block RAMs share the device with it, and nothing in
the adapter's structure changes that. The adapter's own paths now have
room; the core's do not. The ways left are in the core (shorten its
front: the early decode from the instruction register and the
multiplier's start are the groups seen most, with others close behind), or a
placement constraint that keeps the core compact. Both are for the owner
to decide (the log's open questions); neither was in this session.

Pins: in `b64_top` the tool's report shows the pins' own flip-flops in
use for the address (23), AS, UDS, LDS, R/W, VMA, FC (3), E and the 16
data inputs. The data outputs and the output enables are ordinary
flip-flops (a data pin's cell holds one flip-flop here, and it is the
input's). The longest clock-to-pin path inside the FPGA is then 7.1 ns,
on a data output or an enable; the strobes and the address leave from
the pins' cells.

### 9.4 Session A2b: the margin, from the core's side

Open point O-12 was answered with option (a): a timing session on the
core (`docs/ARCH.md` section 18 has what was changed and why). The full
top level of 9.3, unchanged except for one state in the skeleton's SDRAM
controller, was measured after every step on seeds 1 to 8:

| | cells | flip-flops | block RAMs | seeds 1 to 8, ns | worst margin |
|---|---|---|---|---|---|
| A2 (9.3; seeds 5 to 8 measured in A2b) | 8,414 | 3,315 | 27 | 11.42 11.89 11.40 10.64 11.93 10.53 11.72 11.50 | -0.18 |
| A2b part 1 | 8,312 | 3,393 | 29 | 10.67 10.75 11.03 11.41 11.15 10.62 10.98 10.95 | 0.34 |
| A2b part 2 | 8,153 | 3,400 | 29 | 10.26 10.40 10.47 10.25 10.33 10.26 10.45 10.96 | 0.79 |
| **A2b part 3 (final)** | **8,096** | **3,412** | **28** | **10.80 10.40 10.62 10.85 10.69 10.47 10.15 10.54** | **0.90** |

Parts 2 and 3 were also run on seeds 9 to 16: part 2 gives 10.69, 10.40,
10.37, 10.76, 10.39, 10.49, 10.22, 10.58, part 3 gives 10.89, 10.43,
10.68, 10.60, 10.34, 10.36, 10.15, 10.69. Over 16 seeds the two are the
same within the scatter (means 10.46 and 10.54 ns, worst 10.96 and
10.89 ns); part 3 is kept because it is one block RAM and about 110
cells smaller. **All 16 seeds meet 11.75 ns; the worst leaves 0.86 ns.**

The core is 4,083 LUT4 cells and 9 block RAMs inside this top level.
The price is in clocks: bench c on the core alone went from 4.058 to
4.202 clocks per instruction and the estimate of 9.2 from 4.649 to
**4.793**, because the first opcode after a change of flow waits one
clock for its class.

What is on the list of worst paths now (one per seed, 16 seeds):

1. **The data cache's read: block RAM output, the way choice, the
   register `d_pick_r`** (seven seeds, 10.2 to 10.7 ns). Three or four
   levels, but they start 5.8 ns into the clock. This is the skeleton's
   path, and the real data cache of session A5 has to avoid it: choose
   the way from the registered tag compare of the clock before, or
   register each way and choose after the register.
2. The core's early decode from the class registers to `pd`, its B
   operand, and the stall and take logic of the prefetch queue (10.2 to
   10.9 ns, eight levels).
3. Once, the skeleton's instruction cache address to `im_next`.

The skeleton's SDRAM controller got one more state: a request is taken
into the controller's own address register first, and the open-row
compare and the command start from that register in the next clock.
Before, the write buffer's read pointer, the buffer's read, the compare
and the command were one path of 10 to 12 levels and the worst of three
seeds. It costs one clock per SDRAM access in the skeleton; the real
controller (A4) should be built the same way.

Placement constraints (option b of O-12) were not needed and not tried.

### 9.5 Session A3: the bus master complete

The bus master got the IPL filter, the interrupt acknowledge, settling,
bus arbitration and HALT; the ports got the Chip RAM write queue. The
full top level (`syn/adapter/run.sh`: the real grid, reset and bus
master, the skeleton for SDRAM, caches and own boards; the skeleton's
stand-ins for interrupts and arbitration are gone) and the real top
level alone (`DESIGN=top`: `b64_top.v` with the core, no SDRAM yet):

| | cells | flip-flops | block RAMs | DSPs | worst path per seed, ns | worst margin |
|---|---|---|---|---|---|---|
| Full top level, seeds 1 to 8 | 8,136 | 3,418 | 28 | 4 | 10.45 10.90 10.39 10.70 10.58 10.74 10.99 10.53 | 0.76 |
| Full top level, seeds 9 to 16 | | | | | 10.77 10.63 11.20 10.42 10.74 10.77 10.36 10.89 | 0.55 |
| `b64_top` alone, seeds 1 to 4 | 5,728 | 2,119 | 9 | 4 | 10.40 10.70 10.87 11.27 | 0.48 |

- All 16 seeds meet 11.75 ns. The mean is 10.69 ns (A2b: 10.54), the
  worst 11.20 (A2b: 10.89). The goal of about 0.8 ns of margin is held
  on the first 8 seeds almost (0.76) and missed on one of the second 8
  (0.55).
- The worst paths are not in what A3 built: in 9 of 16 seeds it is
  inside the core (most often the chain from the divider's and
  multiplier's busy flags through the stall logic to the prefetch
  queue's registers, 7 levels with long wires), in the others the
  skeleton's data cache read. A3's logic shows as the worst path on no
  seed of the last measurement.
- Three things in the adapter were changed for timing, by structure:
  the BG pin's flip-flop is a plain copy of the state machine's bit (the
  packer could not put the state bit itself into the pin, and the build
  failed); the switch enables come from a register (in `b64_top` as the skeleton
  already had it); the core's `d_rmw`
  goes through a register before it reaches the arbitration logic at the
  pins (before that register: 10.94 11.01 10.56 10.89 10.89 11.32 10.88
  10.42 on seeds 1 to 8, mean 10.86).
- The skeleton's port logic has no Chip RAM queue (the real one is in
  `b64_ports.v`, which the skeleton stands in for). In `b64_top` the
  queue, arbitration, the filter and settling together cost 299 cells
  (5,429 to 5,728). When A4 replaces the skeleton's port logic by the
  real one, the full top level grows by about 200 cells.
- `syn/adapter/run.sh` used to print the numbers of an older run when
  place and route failed. It now removes the old reports first and says
  "FAILED" with the tool's message.

### 9.6 Session A4: SDRAM and fast RAM without caches

The full top level is now the real grid, reset, bus master, SDRAM
controller with its write buffer, fast RAM board and decoder, with the
skeleton only for the caches and the control board (it still has no
Chip RAM queue). `DESIGN=top` is `b64_top.v` as simulated: every SDRAM
access goes to the controller.

| | cells | flip-flops | block RAMs | DSPs | worst path per seed, ns | worst margin |
|---|---|---|---|---|---|---|
| Full top level, seeds 1 to 8 | 8,353 | 3,383 | 28 | 4 | 10.36 10.61 10.49 11.11 10.62 10.31 10.82 10.11 | 0.64 |
| Full top level, seeds 9 to 16 | | | | | 10.55 10.72 10.69 10.87 10.70 10.64 10.43 10.86 | 0.88 |
| `b64_top` alone, seeds 1 to 4 | 6,752 | 2,472 | 9 | 4 | 10.39 10.74 10.39 10.70 | 1.01 |

- All 16 seeds meet 11.75 ns. Mean 10.62 ns (A3: 10.69), worst 11.11
  (A3: 11.20). The goal of about 0.8 ns is held on 15 seeds of 16 and
  missed on one (0.64).
- **Where the worst paths are:** in 14 seeds of 16 inside the core, in 2
  the skeleton's data cache read. None is in the SDRAM controller, the
  write buffer, the autoconfig logic, the decoder or the bus master. In
  the core two cones take turns: from the bit field registers or the
  second operand's select through the stall logic to the prefetch
  queue's registers (6 seeds), and from the second operand's select and
  the register file through the shift count's decoding into the
  multiplier's operand register (5 seeds); three seeds have other core
  paths (the register number selects, the predecode register).
- Two paths of the adapter were the worst before they were changed, and
  both were changed by structure, not by seeds:
  - the SDRAM controller's row comparison (section 7): 11.29 ns on one
    seed; moved one clock earlier, no clocks lost;
  - the bus master cleared its 32 read-data flip-flops in the clock in
    which it decides to start an access, a decision that depends on
    reset, HALT and arbitration signals from all over the chip. In
    `b64_top` alone one seed missed timing with it (12.52 ns, two wires
    of 3.9 and 3.2 ns). The register is now cleared between accesses,
    from the state machine's own registers.
  After the first, before the second: 10.27 10.24 10.48 10.77 11.04
  10.36 11.63 10.78 on seeds 1 to 8 (worst margin 0.12, a core path).
- **The margin was not brought to 0.8 ns on every seed.** What is left
  is in the core, and the two cones above are not small changes: the
  second one needs a register between the second operand and the
  shifter's count decoding, which costs one clock in every shift and
  multiply and needs the whole core regression with the WinUAE sets.
  This is a core timing session of its own (like A2b), proposed as row
  A4b of the plan.
- Size: `b64_top` grew by 1,024 cells (5,728 to 6,752): the controller
  with its buffer, the autoconfig board, and (not measured apart, but
  by the look of the logic the larger part) the ports' way to the SDRAM
  without caches: byte lanes and shifts for accesses over two long
  words, the second channel for fetches. That last part is replaced
  when the caches come (A5). The full top level grew by 217 cells (8,136 to
  8,353).

**bench c from fast RAM on the real RTL, without caches** (the test ROM
copies it to `$08010000`, stack at `$08030000`; the bench counts the
second pass): D0 = `$61FEF797`, **7,381 instructions in 71,974 clocks:
9.75 clocks per instruction** (9.746 to 9.751 over the runs;
`tb_core.cpp` counts 7,383 instructions for the same pass: the two
spans differ by two instructions at their ends). Every fetch and every data read is an SDRAM
read of 9 clocks or more. This is the figure the caches of A5 must
bring under 7.0.

**The estimate with caches** (`make -C tb est`), with the real
controller's clocks instead of the skeleton's (`miss=14 dmiss=16
wtime=7 wopen=5`: one clock more per miss for the registered row
comparison, and 5 clocks, not 3, for a buffered write into an open
row): **4.829 clocks per instruction** (35,652 clocks; 4.793 with A1's
figures), 4.966 with both caches empty at the start. Nearly all of the
difference is the write buffer, which is found full 247 times in the
pass instead of once.

**Chip RAM writes from fast RAM** (the queue's benefit, measured by the
bench's stopwatch): eight long word writes to Chip RAM from one MOVEM
in fast RAM hold the core for 52 clocks with the queue (most of that is
the fetches around them) and 1,074 clocks without it.

### 9.7 Session A5: the real caches

The skeleton is gone. `syn/adapter/run.sh` synthesises `b64_top.v` with
every real block: this is now both "the full top level" and "`b64_top`"
of the earlier tables (the control board of session A6 is the one block
of the first plan not in it).

| | cells | flip-flops | block RAMs | DSPs | worst path per seed, ns | worst margin |
|---|---|---|---|---|---|---|
| `b64_top`, seeds 1 to 8 | 8,311 | 3,368 | 28 | 4 | 10.37 10.40 10.71 10.81 10.39 10.68 10.36 10.26 | 0.94 |
| seeds 9 to 16 | | | | | 10.57 10.29 10.37 10.55 10.70 10.47 11.54 10.20 | 0.21 |

- All 16 seeds meet 11.75 ns. Mean 10.54 ns (A4: 10.62). Fifteen seeds
  are at 10.81 ns or better (margin 0.94 or more); **one, seed 15, is at
  11.54 (margin 0.21)**. The goal of about 0.8 ns on every seed is
  missed by that one seed.
- **Where the worst paths are.** On no seed in the caches, the SDRAM
  controller or the write buffer.
  - 11 seeds: inside the core. The register file or the result
    register into the multiplier's operand register (seeds 1, 2, 10,
    16), the candidate registers of the early decode into the B
    operand's register (7, 12), the stall and predecode logic (5, 9,
    11, 15), a bit field register into the prefetch queue (14). Seed
    15's path is the release of a fetch through the predecode into a
    predecode register: 8.8 of its 11.5 ns are wires, one of them
    2.7 ns long.
  - 5 seeds (3, 4, 6, 8, 13; 10.26 to 10.81 ns): from the core's data
    address through the adapter's decoder ("is this an access to the
    interrupt registers or a CIA") and the gate that hides the
    interrupt level during such an access (section 4, session A3) into
    the core's interrupt sampling. Half adapter, half core; it has
    0.94 ns of margin.
- Block RAMs: 9 in the core, 8 instruction cache data, 8 data cache
  data, 2 instruction tags (the second is the snoop's copy), 1 data
  tags. 62 distributed RAM cells (the core's register file, the write
  buffer, the Chip RAM queue).
- Size: 8,311 cells, 34% of the device; 42 fewer than the full top
  level with the skeleton's caches (8,353), 1,559 more than `b64_top`
  without caches (6,752).

**How the caches were kept off the list.** The first synthesis of the
real caches (8,258 cells; 10.85 10.69 11.13 10.76 ns on seeds 1 to 4)
had a cache or controller path as the worst on three seeds of four.
Each was changed by structure and the random test run again:

| Path that was the worst | Change |
|---|---|
| The core's data size and address, through the adder that finds a write's last byte, into "a write is on its way to this line" and on into the fetch acknowledge | Line and long word crossing written out as a table of size and the two low address bits; then the whole live term moved behind a register (5.3) |
| The SDRAM address of a fetch into the poison flag, the tag write enable and the recent-line valid bits | The recent-line registers are dropped by line index from the state alone (fill, clear entry), not from the snoop's tag match |
| The core's fetch address into the decision to take a request | A fast hit no longer blocks the take; the look-up that starts beside a fast hit is simply dropped |
| The write buffer's pointers, through its memory and the open-row memory (which the tool had shared between two compares), into the row hit | The buffer's head entry is kept in a register; the four open rows are registers |
| The Chip RAM queue's pointers through "empty" into the bus master's request | "Not empty" is a register |
| The core's fetch address through the compare with the beat's address into the 32 bits of the bypass register | The register takes every beat; only the acknowledge depends on the address |

One of these changes was wrong at first: with the live term behind a
register, a write asked for in the clock in which a fill writes its tag
was not seen, and the line stayed valid with old contents. The random
test failed on every one of 16 seeds within 400,000 clocks; 5.3 has the
repair.

**bench c from fast RAM on the real RTL, with the caches** (D0 =
`$61FEF797`, 7,381 instructions):

| | clocks | clocks per instruction |
|---|---|---|
| Real RTL, second pass (warm caches) | 36,564 | **4.954** |
| Real RTL, both caches emptied at the start of the timed pass | 37,394 | 5.066 |
| Real RTL without caches (A4) | 71,974 | 9.75 |
| Estimate (`tb_est`, the real controller's clocks) | 35,652 | 4.829 (cold 4.966) |
| The core alone, reads in 2 clocks | 31,021 | 4.202 |
| The incumbent in its real system | | 7.03 |

In the timed pass the instruction cache gave 6,133 fast hits, 242
ordinary hits and 14 line fills (12 lines were made invalid by writes: the
stack and the code share lines in this test's layout); the fetches the core
used, by clocks: 5,145 in 2, 424 in 3, 5 in 4, 196 in 5, 85 in 6, 12 in 7, 13 in 12 or more.
Data reads: 1,054 in 3 clocks, 253 in 5, 77 in 6, 48 in 7, 214 in 9 to
13. Writes: 791 in 2 clocks, 336 in 3.

Where the 0.125 above the estimate goes: the 214 data reads over two
long words whose lines are not both in the recent set (the two halves
are then done one after the other: about 0.13); fetches that wait for
the next-line look-up or for a write on its way (about 430 fetches at 3
or 4 clocks: 0.06); against that, ordinary data hits are a clock
faster than estimated. Two things were tried and measured: eight
recent-line registers in the data cache give 4.919 (not kept: the
compare is in the data port's request clock, the path the skeleton
struggled with); nothing else was tuned. Both are in the plan's row
A5b as options.

### 9.8 Session A6: the complete design

`syn/adapter/run.sh` on `b64_top` with the control board (15 December
2026, 16 seeds, the final RTL of the session).

| | A5 | A6 |
|---|---|---|
| LUT4 cells | 8,311 | **8,587** |
| Flip-flops | 3,368 | 3,450 |
| Block RAMs | 28 | **29** (the boot ROM) |
| DSPs | 4 | 4 |
| bench c from fast RAM | 4.954 | **4.954** (36,564 clocks, 7,381 instructions) |
| ... caches emptied at the start | 5.066 | 5.065 (37,382 clocks) |

The control board, board 2's autoconfig and the reader of the boot ROM
cost about 280 cells and 80 flip-flops. The budget of the whole design
(room to spare under about 18,000 cells) is not near.

Worst path, seeds 1 to 16: **10.57 10.83 10.04 10.21 10.50 10.29 11.68
10.56 10.34 10.60 10.55 11.28 10.65 10.31 10.62 11.00 ns.** All meet
11.75; mean 10.63. Thirteen seeds have 0.92 ns of margin or more;
seed 16 has 0.75, seed 12 has 0.47 and seed 7 has 0.07.

| Where the worst path is | Seeds |
|---|---|
| Core: into the multiplier's operand register or its result-zero flag | 2, 3, 9, 11, 12, 14 |
| Core: bit field register or data-in register through the stall logic into the prefetch queue | 5, 6, 10 |
| Core, elsewhere: from the instruction register, the early decode candidates, the prefetch registers and the divider's busy flag into predecode, operand select and sequencing registers (told from the first and last register names of each path) | 1, 7, 8, 13, 15, 16 |
| Adapter: the core's instruction address into the instruction cache's recent-line registers | 4 (10.21 ns) |
| The interrupt-level gate (5 seeds in A5) | none |

**The interrupt-level gate.** In A5 the path from the core's data
address register through the adapter's decoder and the gate into the
core's interrupt sampling was the worst on 5 seeds (10.26 to 10.81 ns).
The decode now goes through a register and the first clock of every
access is hidden without it (specification section 6; `b64_ports.v`).
What is left between the core and its own interrupt input is the data
request, one register of the adapter and one gate. No clock was added
to any access. The path is the worst on no seed.

**The margin.** The figures did not get better as a whole: the mean is
10.63 against 10.54, and one seed is 0.07 ns under the limit where A5's
worst was 0.21. All 15 core seeds are in the cones that row A5b of the
plan names (its core part, which the coordinator has put after the
first hardware results). The mapper and the placer move these by a few
tenths from one run to the next for the same core; a bitstream is built
from a seed whose report is kept (section 10, R-3).

### 9.9 Session A5b: the core's timing round in the complete design

`syn/adapter/run.sh` on `b64_top` (15 December 2026). Only the core
changed (`docs/ARCH.md` section 19); no adapter file was touched.

| | A6 | A5b |
|---|---|---|
| LUT4 cells | 8,587 | **8,657** |
| Flip-flops | 3,450 | 3,698 |
| Block RAMs, DSPs | 29, 4 | 29, 4 |
| Worst path, seeds 1 to 16 | 11.68 ns | **10.74 ns** (margin 1.01) |
| Mean of seeds 1 to 16 | 10.63 ns | 10.44 ns |
| bench c from fast RAM | 4.954 | **4.954** (36,564 clocks) |
| ... caches emptied at the start | 5.065 | 5.065 (37,382 clocks) |

Seeds 1 to 16: **10.13 10.45 10.74 10.68 10.58 10.69 10.37 10.65 10.32 10.49 10.33 10.33 10.51 10.01 10.17 10.53 ns.** Seeds 17 to 32 of the same netlist:
10.32 10.34 9.93 10.65 10.19 9.93 10.31 10.10 10.60 10.03 10.30 10.57 10.41 10.38 10.30 10.69 ns (mean 10.32). No seed of 32 has less than 1.01 ns of margin.

| Where the worst path is | Seeds (1 to 16) |
|---|---|
| Core: stream pointer, class of the word or stall logic into the early decode's registers | 5, 7, 8, 9, 10, 11, 12, 14, 15, 16 |
| Core: register fields into a register-file address | 2 |
| Adapter: fetch address into the instruction cache's recent-line registers | 4, 6, 13 (10.51 to 10.69 ns) |
| Adapter: fetch address into the instruction port's acknowledge | 1 (10.13 ns) |
| Adapter: data cache into the data port's acknowledge | 3 (10.74 ns) |

The worst seed of the first 16 is an adapter path, so more work on the
core alone would not move the worst case; the next step, if one is
wanted, has to take the early decode and the instruction cache's
recent-line registers together.

### 9.10 Session A7, part 2: the debug channel, and what it costs

`syn/adapter/run.sh` on `b64_top`, seeds 1 to 16, 16 December 2026. The
third column is the same RTL with `DEBUG` 0 (the module gone, the other
small edits of this session in). The committed design of A5b was placed
again with today's tools and gave its old figures to the last digit.

| | A5b | `DEBUG` 0 (*) | debug channel (*) | **final RTL** |
|---|---|---|---|---|
| LUT4 cells | 8,657 | 8,552 | 9,845 | **9,809** (40 % of the device) |
| Flip-flops | 3,698 | 3,698 | 4,723 | 4,723 |
| Block RAMs, DSPs | 29, 4 | 29, 4 | 32, 4 | 32 (of 56), 4 |
| Mean worst path | 10.44 ns | 10.77 ns | 10.82 ns | 10.92 ns |
| Worst seed | 10.74 ns | 11.43 ns | 11.46 ns | **11.67 ns** (margin 0.08) |

(*) before the last edit, which made the SD card's command and data pins
inputs. That edit touches no logic, and the worst seed still moved by
0.2 ns.

Final RTL: 10.53 11.09 10.81 10.92 10.93 11.36 10.92 11.43 11.67 10.73
10.69 10.85 10.25 11.21 10.99 10.30 ns. All 16 meet. The eleven files of
step 3 were placed with eight seeds each: **2 of those 88 placements miss**
11.75 ns (`full_fall` seed 8 at 11.82, `full_rise` seed 6 at 12.26).
**The aim of about 0.8 ns on the worst seed is not met**, and the design no
longer meets its clock on every seed. The files that were packed have 1.07
to 1.80 ns each.

What can and cannot be said about the cause:

- The debug channel's own paths are not the worst on any seed (its block
  RAM outputs were, at 11.7 to 13.3 ns, until each got a register).
- The core is mapped as a unit of its own and is the same, cell for cell,
  in all three netlists. The top part is mapped again after every edit:
  3,236, 3,131 and 3,288 LUT4 in its part of the three netlists, from
  sources that do the same.
- `DEBUG` 0 is as slow as the full build, so most of the 0.4 ns came with
  the small edits, not with the module. Which of them, and whether by
  mapping or by placement, was not found out.

Tried on the same netlist, 16 seeds each, and **not taken**:

| Setting | Mean, worst (ns) |
|---|---|
| placer timing weight 20 | 10.45, 11.03; on seeds 17 to 32: 10.59, 11.39 |
| timing weight 30; 40 | 10.48, 11.34; 10.46, 11.23 |
| timing weight 20 and criticality exponent 3 | the same as weight 20 |
| timing-driven rip-up in the router | 10.82, 11.46 (the same as without, but for 0.00 to 0.01) |
| router2 with rip-up | 11.98, 12.64 |
| **control:** timing weight 20 on the `DEBUG` 0 netlist | **11.30, 12.45** (the default: 10.77, 11.43) |

The timing weight helps this netlist and harms its neighbour, so it is
not a general gain and the default stays. A bitstream is placed with
eight seeds and the best is packed; its own worst path is what counts for
that file and is in its report (`docs/LOG.md`).

### 9.11 Session A7, part 3: the margin again, by structure

**The cause.** Part 2 could not say why nearly the same RTL was 0.4 ns
slower. The netlists of A5b and part 2 were compared, and the worst path
of every seed was traced:

- The core's netlist is the same, cell for cell. The SD pins,
  `DTACK_LAT` and the debug channel's taps are in no worst path.
- On 12 of 16 seeds the worst path is one and the same cone of the core:
  stream pointer, choice of the queue slot, early decode, into registers
  without a name. They are the validity class register, which Yosys had
  moved behind a lookup table (`docs/ARCH.md` section 20). So this path
  was one table longer than the source says, already in A5b. It had just
  enough room then.
- With about 1,150 cells more in the device its wires became longer. It
  has the most logic of all paths, so it shows first.
- With `DEBUG` 0 it was another one: the compare of the SDRAM's power-up
  counter (16 bits) into the command pins' registers.

So the margin was lost by two paths that were too deep in any case, and
the debug channel only used up the room.

**What was changed**, each step with seeds 1 to 16 (ns):

| Step | Mean | Worst |
|---|---|---|
| part 2 as committed | 10.92 | 11.67 |
| 1: SDRAM power-up moments compared a clock early (`in_pre` and others); `idx_n` in the core | 11.04 | 11.75 |
| 2: + `vmask` as equations (the cause) | 10.55 | 11.81, now in the instruction cache |
| (step 2 without `idx_n`) | 10.82 | 11.47; so `idx_n` stays |
| 3: + data cache: the registers of an access are loaded in every idle clock, not only when one is taken; instruction cache: the line of a hit joins the recent lines one clock later, in the clock of the acknowledge | 10.43 | 11.24 |
| **4: + `spn`, the core's own copy of the slot choice** | **10.22** | **10.82** |

**Final RTL:** 10.24 10.16 10.39 10.39 10.36 10.31 9.91 10.01 10.19 9.85
10.28 10.49 10.04 10.14 9.87 10.82 ns. All 16 meet, **worst margin
0.93 ns**; 9,920 LUT4 cells, 4,751 flip-flops, 32 block RAMs, 4 DSPs.
Better than A5b's (10.44, 10.74) in the mean, although the design is
larger. Nothing takes a clock more or less: see the log for the
regression.

Seeds 17 to 32 of the same netlist: 9.56 to 10.67 ns, mean 10.05. The
files of steps 2 and 3 are thirteen netlists of their own (a parameter
differs, and the mapper starts again): all of their 104 placements meet,
8 of them with less than 0.8 ns, the worst with 0.30 ns (`ofs4_rise`,
seed 7). So the margin holds for the default build, and a variant can
still lose 0.6 ns of it to the mapper. The packed files have 1.40 ns or
more.

**What the worst paths are now:** 5 of 16 still the slot choice into the
early decode; 2 the dispatch into the stream pointer's enable (one of them
the 10.82); 4 others in the core; 5 in the adapter (2 in or into the
instruction cache, 1 from the SDRAM's beat to it, 1 in the data cache's
request clock, 1 from the SDRAM controller into a data mask pin). No
group stands out any more. The pointer's enable, with its long wires, is
the next thing to look at.

### 9.12 Session A8, simulation part: the caches' speed

Branch `a8-sim`, 16 December 2026, merged into `main` the same day (the
merged design gives the same figures). Each row has the rows above it in.
**Nothing here has run on hardware**; the bitstreams of A7 are built from
the design before it. bench c from fast RAM, 7,381 instructions; the core
alone stays at 31,021 clocks, 4.202:

| | clocks, caches warm | per instruction | clocks, caches emptied | per instruction | Gain (warm) |
|---|---|---|---|---|---|
| A7, part 3 | 36,564 | 4.954 | 37,382 | 5.065 | |
| **Item 1:** recent lines of the data cache, a table of 16 | 35,895 | 4.863 | 36,749 | 4.979 | 669 clocks, 0.091 |
| **Item 2:** one pass for a read over two long words | 34,980 | 4.739 | 35,931 | 4.868 | 915 clocks, 0.124 |
| **Item 3:** next-line look-up in 3 clocks | 34,967 | **4.737** | 35,940 | **4.869** | 13 clocks, 0.002 |

| `b64_top`, seeds 1 to 16 | LUT4 cells | Flip-flops | Block RAMs | DSPs | Mean | Worst | Worst margin |
|---|---|---|---|---|---|---|---|
| A7, part 3 (placed again: the same figures) | 9,920 | 4,751 | 32 | 4 | 10.22 ns | 10.82 ns | 0.93 ns |
| after item 1 | 9,967 | 4,679 | 32 | 4 | 10.15 | 10.56 | 1.19 |
| after item 2 | 9,908 | 4,678 | 32 | 4 | 10.09 | 10.98 | 0.77 |
| **after item 3** | **9,593** | 4,664 | 32 | 4 | 10.19 | 10.79 | **0.96** |

Seeds 1 to 16 of the last row: 10.13 10.44 10.16 10.04 9.78 9.84 9.93
10.59 9.83 10.22 9.64 10.38 10.49 10.79 10.21 10.61 ns.

**What was tried and not kept, in the same measure:**

| Version | bench c | Mean, worst (ns) | Margin |
|---|---|---|---|
| Item 1 as planned: eight recent-line registers | 4.923 | 10.51, 11.29 | 0.46: too little. The worst path ended in the data port's acknowledge, which the compares feed, on 4 seeds, the 11.29 among them |
| Item 1, table of 8 lines | 4.895 | not placed | |
| Item 1, table of 32 lines | 4.846 | 10.23, 11.15 | 0.60: too little for 0.017 |
| Item 2, first version: the second address chosen by a register that the address decoder sets | 4.739 | 10.41, 11.02 | 0.73; restructured (6.3) |

The differences of a few tenths between netlists are partly the mapper's
and the placer's (9.11): the worst seed of most rows is a path of the
core, which did not change.

**What each item did.** Data reads in the timed pass, by clocks:

| | 3 | 5 | 6 | 7 | 9 to 13 |
|---|---|---|---|---|---|
| A7, part 3 | 1,054 | 253 | 77 | 48 | 214 |
| after item 1 | 1,231 | 76 | 140 | 84 | 115 |
| after item 2 | 1,231 | 322 | 93 | 0 | 0 |

Even a table of 8 was better than eight registers, although each line has
only one place in it. One reason is in the logic: the second line of a read
over two long words goes into the table as well, which the registers did
not do. Whether the way lines share places also plays a part was not
looked into.

**Item 3 gave 13 clocks, not the 200 or so (0.03) that were estimated**,
and with empty caches it is 9 clocks slower. The estimate took every fetch
of 3 or 4 clocks for one that waits for this look-up. Only 57 of
those 429 were (they take 2 clocks now), and 54 of the 5-clock ones (4
now); the rest did not change. What they wait for was not traced.
All fetches together are 111 clocks shorter, and the core's prefetch hides
nearly all of that. The item is kept for what it did to the structure:
315 cells fewer, and the registers that were the worst path after item 2
no longer depend on the hit (5.4).

### 9.13 Session A9, part 1: the timing round for 14x

16 December 2026. Goal: 10.07 ns on all 16 seeds, about 0.5 ns to spare on
the worst, no clock spent. **Nothing here has run on hardware.**

Seeds 1 to 16, asked for 10.07 ns. "Meet" counts the seeds at 10.07 or better.

| `b64_top` at 12x, timed for 14x | Cells | Flip-flops | Mean | Worst | Meet |
|---|---|---|---|---|---|
| before the session (merged A8) | 9,593 | 4,664 | 10.19 | 10.79 | 6 |
| step 1 in (clock parameters), same logic | 9,758 | 4,664 | 10.27 | 11.11 | |
| mapper: wire delay 600 | 9,824 | | 10.15 | 10.73 | |
| BFFFO, early decode, instruction acknowledge, decoder | 9,935 | 4,672 | 10.20 | 11.04 | |
| move's zero flag (`docs/ARCH.md` 21) | 9,932 | 4,674 | 9.69 | 10.16 | 15 |
| mapper: without `&dc2` | 9,976 | 4,674 | 9.39 | 10.36 | 15 |
| queue flags, interrupt level 7 bit | 10,073 | 4,676 | 9.62 | 9.99 | 16 |
| write buffer's head a real register, following the registered pointer; autoconfig word registered | 10,077 | 4,736 | 9.55 | 10.43 | 12 |
| data acknowledge as one equation | 9,942 | 4,736 | 9.55 | 10.20 | 14 |
| memory map without impossible terms; SDRAM address pins without the timer | 9,956 | 4,736 | 9.39 | 10.29 | 15 |
| reset vector compare beside the map, not in front | 9,931 | 4,736 | 9.35 | 9.80 | 16 |
| **data cache's state without the address decoder** | **10,073** | 4,737 | **9.31** | **9.84** | 16 |

| Final RTL | Cells | Flip-flops | Block RAMs | DSPs | Mean | Worst | Margin |
|---|---|---|---|---|---|---|---|
| **14x build**, PLL in, 10.07 ns | 10,101 | 4,780 | 32 | 4 | 9.39 | **9.81** | **0.26** |
| **12x build**, 11.75 ns | 10,073 | 4,737 | 32 | 4 | 9.31 | **9.84** | **1.91** (was 0.96) |

14x, seeds 1 to 16: 9.20 9.35 9.18 9.60 9.63 9.07 9.81 9.36 9.18 9.64 9.28
9.05 9.31 9.57 9.76 9.27 ns. All 16 meet; 11 of them have 0.5 ns or more,
the worst has 0.26. **The target of 0.5 ns on the worst seed is not
reached.** The round cost 315 cells at 12x (9,758 to 10,073), of which
about 110 are the mapper settings; the PLL block adds 28.

The same logic placed or mapped again moves the mean by about 0.15 ns and
the worst seed by up to 0.6, so single rows should not be read too closely.

**What was changed, and why each is the same in every clock:**

- **Mapper settings** (`syn/synth.sh`, used by `syn/adapter/run.sh`;
  `PLAINMAP=1` gives the old ones). The mapper's wire delay is 600 ps and not
  300: a level costs about 1.2 ns in the placed design, 0.24 of it the
  lookup table. And the step `&dc2` is left out: it saves area by sharing
  logic between cones, which makes the deepest ones deeper; without it the
  core has 5 levels and not 6. `syn/a7/build.sh` keeps Yosys' own settings,
  so that A7's files can be built again as they are.
- **`b64_icache.v`, `b64_ports.v`: the two acknowledges** are one equation
  each, with the address compares, or the decoder's answer, last.
- **`b64_decode.v`:** the fast RAM board is a map of 16 bits, one for each
  megabyte, that `b64_zorro.v` sets with the base (`z2_map`). Terms that
  cannot be true together are gone (a Chip RAM address is never in the ROM,
  and so on). `ami` is "24-bit space, not the control board", which is all
  the interrupt gate needs.
- **`b64_sdram.v`, the write buffer's head.** A7 put it in a register so
  that the open-row compare would start there. Yosys had undone that: it saw
  a transparent memory port and moved the register to the memory's address,
  and the compare started from the memory. With the pointers compared on all
  four bits it does not. The head now follows the *registered* read pointer:
  it is right two clocks after a take, and is looked at four clocks after it
  at the soonest.
- **`b64_sdram.v`, the address pins** follow the state also in clocks
  without a command, when the memory does not look at them.
- **`b64_dcache.v`:** the state leaves idle for every access, and a register
  says one clock later whether it was one to the SDRAM. If not, the state
  comes back with nothing done. No access is over in less than two clocks,
  so the next one finds it idle.
- **`b64_ports.v`:** the queue's "full" and "not empty" come from the
  number of entries in registers; the autoconfig word goes through a
  register in the clock before it is used. **`b64_bus.v`:** "the level is 7"
  is a bit of its own; `give` does not ask for `en`, without which `own` is
  low anyway.

**A mistake the random test found.** For one version the decoder took every
read in the reset-vector window from the image without looking at the address,
because the core makes only the two vector reads then. `tb_cache_rt` starts
most of its resets with other reads, and 9 of its runs failed. The test is
stricter than the core, but the specification says `$000000` to `$000007`
(section 11), so the compare went back in, beside the rest of the map
instead of in front of it. That is also the faster netlist.

**What is left at 14x.** The groups with the latest mean arrival: the flow word
register behind its block RAM (9.00), the debug channel's counters (8.95), the
constant register (8.88), the register-file address (8.82), the data
port's acknowledge (8.79), the queue slots behind the instruction cache's
block RAM (8.78). No group stands out, and the worst path of most seeds
is four fifths wire.

**The 14x build.** `MUL=14 syn/adapter/run.sh`, both clocks constrained
(`clk_12x` at 85.13 MHz, the PLL's at 99.318). Seed 6 was packed in `build/`
and its pins checked in the routed design and in the packed file: 118 pins,
all as the board's table says. **It is not in the owner's bitstream folder.**
Routed delays that make up D of specification 3.1 (seeds 6, 1, 2, typical):
register 0.52, to the PLL 1.76, 1.76 and 1.54, the feedback's way -0.78, to the gate
cell 0.15: **1.4 to 1.7 ns, plus the clock tree behind the gate cell**, which the
feedback does not cover and the tools give as zero. The default pair passes in
simulation for D up to 5 ns, so it holds for a tree of up to about 3.3 ns. What
the tree really has, only the board can say (O-21).

### 9.14 16x: where the design stands (measured only)

`MUL=16`, seeds 1 to 16 asked for 8.81 ns: 9.71 9.13 9.59 9.44 9.15 9.35 9.83
9.32 9.25 9.58 9.05 9.95 9.00 8.95 9.31 9.47; mean 9.38, worst 9.95, **none
meets**. 10,059 cells. The worst seed is 1.14 ns too long. 62 register
groups arrive later than 8.81 on at least one seed, so this is not a matter of a few
paths. (The build is for timing only: the SDRAM controller's row timings do not
fit 16x yet, specification 3.1.)

What a stage would have to cut, with its cost. Counted on the core's
bench c (two passes, 14,766 instructions): 1.35 micro-words for each
instruction, 29 % of the instructions use the flow ROM, 0.134 redirects,
0.155 conditional branches whose flags come from the instruction right
before, 0.223 data reads.

| Cut | Registers behind it | Cost, clocks per instruction |
|---|---|---|
| A register at the flow ROM's output | `uw`, `cq_r` | about 0.29 (one for each instruction that uses the ROM); 0.34 if every flow word pays |
| A register at the instruction cache's output and in its acknowledge (a hit in 3 clocks) | `q0` to `q3`, `i_ack`, `nxv1`, `in_v`, `add_q` | **0.032, measured** (core with 3-clock fetches: 31,258 clocks) |
| One more clock of early decode after a redirect | `pd`, `ird`, `spn`, `spc` | about 0.13 |
| Flags a clock after the result | `cc_c`, `cc_x`, `cc_z` | about 0.16 (a conditional branch right behind waits) |
| The data port's decision a clock later | `d_ack`, `s1_la`, `d_od`, `din` | **0.274, measured** (every data access a clock longer: 33,049 clocks) |
| A register between the register file and the operand | `bm`, `b`, `xs`, `dout` | up to 1.35 without overlap: not acceptable; needs bypasses, or has to be shortened in place |
| Divider's shift register behind the adder | `u_div.sh` | one for each quotient bit: shorten in place |
| SDRAM row compare, address pins | `cur_hit`, `sdram_a` | one for each burst, so only on misses |
| Debug channel counters | `cnt` | none: can be registered freely |

The first four together are about 0.6. With the data port it is about 0.9.
On bench c from fast RAM (4.737) that gives:

| | Clocks per instruction | Speed against 14x |
|---|---|---|
| 14x | 4.737 | 1.00 |
| 16x, first four cuts | about 5.35 | about 1.01 |
| 16x, data port too | about 5.6 | about 0.96 |

**So a 16x made by adding these stages is worth nothing:** the clock gains
14 % and the stages take it back. 16x pays only if most of the stages are hidden
by overlap (the ALU clock of one micro-word over the operand clock of the
next, with bypasses), which is a change of the core's organisation and not a
timing round. The figures not marked "measured" are counts times one clock; they are
upper estimates where a wait is already there for another reason.

### 9.15 Session A10, part 3: the timing round with the FPU in the core

Simulation and placement only. The aim (O-28): `b64_top` with the FPU at 14x (10.07 ns) on 16 of 16 seeds with about
0.5 ns of margin. Before: 13 of 16 passed, mean 9.75 ns, worst 10.68. **After: 16 of 16, mean 9.05, worst 9.52**
(0.55 ns). No clock was spent: every result line of the benches is the same to the clock.

**What the mapper does, and what follows for the RTL.** (Yosys 0.70, abc9.)
- It believes that every block RAM output arrives at the start of the clock. The real figure is 5.6 ns. So it puts its extra
  levels there as gladly as anywhere else. Giving the memory an arrival time (a `specify` block, or a delay box behind it) changes nothing:
  the value is not used. `syn/ramlev.py` counts the levels behind block RAM outputs in a netlist.
- It leaves instantiated `LUT4` cells alone. So the gates that must be last, or alone, behind a memory are instantiated (`cr_mux2` in
  `cr68020.v`): the choice between the two words of the flow ROM, and the gate in front of the micro-word register.
- A hold (`if (x) r <= d`) becomes a clock enable and a zero a synchronous reset, each with a route of its own to the far side of
  the device. Where the enable was the late signal, the register is now written without one (as a sum, an AND-OR, or loaded always).
- Two registers with the same input are merged. Copies need `(* keep *)`.
- Relaxing the target of the mapper (`abc9 -D`) saves about 1,000 cells and loses 0.4 to 1.6 ns on the mean. Not used.

**The cuts.**

| Where | Cut |
|---|---|
| Core, stall | the divider's and the FPU's busy flags are one register, worked out one clock ahead |
| Core, operand B | the register file joins last; the shift count has a small copy of the register file of its own |
| Core, micro-word | one gate behind the entry ROM and one behind the flow ROM |
| Core, prefetch pointer | a sum without an enable |
| FPU, adder | its controls are decoded a clock early and doubled. So the larger operand and the signs must be known **one clock before the word that adds** |
| FPU, special operands and precision | from registers |
| Data port | one flip-flop per state, each set from its own line of the address decoder (there was a chain of choices); the end of a bus access is known a clock ahead |
| Address decoder | copies of the boards' places beside it; a separate line "this write goes to the SDRAM"; **the control board is taken for granted not to lie in Chip RAM or in the ROM** |
| `b64_zorro.v` | makes that true: a base below `$200000` or in `$F80000`-`$FFFFFF` is refused for the control board (the system never gives one: the board is in the I/O space) |
| Bus master | address pins and everything asked about the cycle (size, last, odd) from registers: they stand for half a clock of 7M |
| SDRAM pins, debug counters | no enables or resets on the pins' registers; counters written one clock later |

| `b64_top`, seeds 1 to 16 | Cells | Flip-flops | Block RAMs | Multipliers | Mean | Worst | Margin |
|---|---|---|---|---|---|---|---|
| 12x, without the FPU | 10,228 | 4,793 | 32 | 4 | 9.38 | 10.09 | 1.66 |
| 14x, without the FPU | 10,290 | 4,836 | 32 | 4 | 9.24 | 9.79 | 0.28 |
| 12x, with the FPU | 13,734 | 6,558 | 38 | 8 | 9.64 | 10.28 | 1.47 |
| 14x, with the FPU | 13,845 | 6,601 | 38 | 8 | 9.05 | 9.52 | **0.55** |

Without the FPU both speeds keep their result (16 of 16; before: 12x worst 9.84, 14x 9.81) for about 170 cells.
The worst paths are now spread over the whole design and are three quarters wire. `syn/worst.py` prints them.

### 9.16 Session A10, part 3: 14x after the whole of part 3

Simulation and placement only. Each step added logic (`docs/LOG.md` has the sizes), and the margin that 9.15 had won was used up:
**14x with the FPU passes on 14 of 16 seeds; the worst is 10.14 ns, 0.07 over.** 12x with the FPU passes on all 16 (worst 10.74 ns,
1.01 ns of margin). Without the FPU nothing has changed since 9.15.

As the exceptions first worked, 10 of 16 seeds met 14x (worst 10.53 ns). Five rounds of cuts followed. They spent no clocks:

| Where | Cut |
|---|---|
| Data port | an access to CPU space goes the bus's way as before and is cancelled a clock later, so the new decoder line is not in the late path; the "queue not empty" gate is instantiated |
| FPU, result | the constants for overflow and zero join behind the result register |
| FPU, jumps | the conditions of the slow ones are registers worked out a clock ahead, and so is the amount of the normalising shift |
| FPU, command | it arrives one clock before its strobe, so the entry address starts from a register. **It must be chosen by the micro-word only, not by whether the word goes on:** that is the stall logic, and it cost 0.4 ns on the mean |
| Core | a copy of the command word for the legality check; the special status word and the control register read-out are registers; the prefetch pointer is an AND-OR sum |

Tried and taken out: the registers inside the multiplier blocks. Mean 9.93 and worst 11.23 ns against 9.72 and 10.14, and the vendor's block cannot
be simulated here.

**What is left.** The paths over or near 10.07 ns have nothing in common: the condition to the chosen word of the flow ROM (10.14), the BCD correction of the
integer core to the ALU's second operand (10.10), the FPU's incoming operand to its "not normalised" flag (10.03), the SDRAM's open-row check (9.98). Each is 5 to 8 levels with two thirds or more
of wire. So single cuts no longer help much; the fuller device is the reason (16,021 cells). Until that is better, O-28's answer holds: two builds, 12x with
the FPU and 14x without it.

| `b64_top`, seeds 1 to 16 | Cells | Flip-flops | Block RAMs | Multipliers | Mean | Worst | Margin |
|---|---|---|---|---|---|---|---|
| 12x, with the FPU | 15,986 | 7,119 | 43 | 8 | 10.23 | 10.74 | 1.01 |
| 14x, with the FPU | 16,021 | 7,162 | 43 | 8 | 9.72 | 10.14 | **-0.07: 2 of 16 miss** |

### 9.17 Session A10, part 4: cells back, and 14x with the FPU again

Simulation and placement only. The aim was 14x with a margin, by looking for logic that is there twice first (a full device was the cause of 9.16).
**The cells came back: 704 fewer with the FPU (15,317 against 16,021), and 399 fewer flip-flops. The margin at 14x did not:** one round had all 16 seeds (worst 10.04 ns),
a later one, with 76 cells fewer, 15 of 16 (worst 10.13). 12x got better: worst 10.53 ns, 1.22 ns of margin (9.16: 1.01).

| Where | What was there twice, or too wide |
|---|---|
| FPU, what goes out | one AND-OR sum instead of a chain of choices (470 cells, now about half) |
| FPU, result | FMOVEM, the exceptional operand and the special results go through the rounder's register (a word that rounds nothing), not round it |
| FPU, integers | the sign change and the limit of an integer share one adder |
| FPU, adder | add, subtract and "let through" are chosen inside the carry cells, named by hand (`cr_addsub`; a SAT proof with Yosys's cell models says they do what the simulated text does: `tb/fpu/addsub.sh`) |
| FPU, entry | the start of a program is made of the command's own bits, two words of microcode for each operation, instead of a decoder |
| Both multipliers | the registers inside the blocks, named by hand. (Part 3 had tried to let the tools do it and lost 0.2 ns on the mean.) |
| Core | PACK, UNPK and the bit field values have a register of their own in front of the operand choice; the prefetch queue has its own copies of the stall logic's inputs |
| Adapter | the SDRAM's open-row check is loaded in every clock, as it counts in one state only; the bus master has its own copy of the reset |

**All of this is in the build with the FPU only** (`CR68020_FPU`). The shared parts were first changed for both builds. Without the FPU that saved 237 cells at 14x, but the worst of 16 seeds
went from 9.79 to 10.38 ns, so they were put behind the define. The build without the FPU has the source from before, after the preprocessor, and 9.15's numbers hold.

| `b64_top`, seeds 1 to 16 | Cells | Flip-flops | Block RAMs | Multipliers | Mean | Worst | Margin |
|---|---|---|---|---|---|---|---|
| 12x, with the FPU | 15,160 | 6,720 | 43 | 8 | 9.87 | 10.53 | 1.22 |
| 14x, with the FPU | 15,317 | 6,763 | 43 | 8 | 9.68 | 10.13 | **-0.06: 1 of 16 misses** |

**What it shows.** Between builds that differ by a few cells, the worst of 16 seeds moves by up to 1 ns (10.04, 11.16 and 10.13 ns in three rounds in a row). The paths that miss are mostly the integer core's own
long ones, 5 to 8 levels with two thirds of wire. A single cut does not give a margin any more. It would take a stage more in the core's operand path, which costs clocks. So O-28's answer holds: 12x with the
FPU, 14x without it.

**Not proven on hardware:** the registers inside the multiplier blocks are used for the first time here. The simulations use the behavioural text, not the vendor's block.

### 9.18 Session A10, part 4: the complete FPU

Simulation and placement only. Seeds 1 to 16; the limit is 11.75 ns at 12x and 10.07 ns at 14x.

| After item | Build | Cells | Flip-flops | Block RAMs | Multipliers | Mean (ns) | Worst (ns) | Margin |
|---|---|---|---|---|---|---|---|---|
| 2, duplicated logic | 12x, with | 15,160 | 6,720 | 43 | 8 | 9.87 | 10.53 | 1.22 |
| 2, duplicated logic | 14x, with | 15,317 | 6,763 | 43 | 8 | 9.68 | 10.13 | **-0.06: 1 of 16 misses** |
| 3, FMOVECR | 12x, with | 15,128 | 6,719 | 43 | 8 | 9.79 | 10.70 | 1.05 |
| 3, FMOVECR | 14x, with | 15,285 | 6,762 | 43 | 8 | 9.65 | 10.28 | **-0.21: 2 of 16 miss** |
| 4, transcendental functions | 12x, with | 15,544 | 6,826 | 44 | 8 | 9.97 | 10.70 | 1.05 |
| 4, transcendental functions | 14x, with | 15,701 | 6,869 | 44 | 8 | 9.68 | 10.63 | **-0.56: 3 of 16 miss** |
| 5, packed decimal | 12x, with | 15,692 | 6,840 | 45 | 8 | 9.88 | 11.09 | 0.66 |
| 5, packed decimal | 14x, with | 15,849 | 6,883 | 45 | 8 | 9.61 | 10.47 | **-0.40: 2 of 16 miss** |
| 6, FMOD and FREM abandoned | 12x, with | 15,620 | 6,850 | 45 | 8 | 9.92 | 10.87 | 0.88 |
| 6, FMOD and FREM abandoned | 14x, with | 15,777 | 6,893 | 45 | 8 | 9.58 | 10.25 | **-0.18: 1 of 16 misses** |
| 6 | 12x, without | 10,228 | 4,793 | 32 | 4 | 9.37 | 9.67 | 2.08 |
| 6 | 14x, without | 10,290 | 4,836 | 32 | 4 | 9.42 | 9.96 | 0.11 |

- **12x passes on every seed of every build.** The margin is 0.66 to 1.22 ns, and 0.88 for the finished FPU.
- **14x misses on 1 of 16 seeds with the finished FPU, by 0.18 ns.** The four steps before it missed on 1 to 3. A build that differed from the finished one by 29 cells (item 6 before its fault was put right) passed on
  all 16, by 0.01 ns: which seeds pass is luck of the placement. O-28's answer holds: 12x with the FPU, 14x without it.
- Without the FPU the cells and flip-flops are those of 9.15, to the cell. The worst path differs by the placement only (a wire in `b64_top` has a second name, and the tools' order follows the names).

### 9.19 The timing round of 20 December 2026: 12x by the rule for both builds, and where 14x stands

Simulation and placement only. Asked for by the owner ("Do that please", 20 December 2026) before any work on a 68030.
The rule (`docs/PLAN.md`): 12x, limit 11.75 ns, on all 8 seeds with about 0.5 ns of margin. Before: the build without the
FPU missed on 3 of 16 placements (8 seeds on each SDRAM edge: 12.00, 11.77, 12.02 ns), the build with it had one placement
at 11.74 ns. **After: all 32 placements of the four bitstreams meet, the worst at 10.93 ns (0.82 ns of margin); on seeds 1
to 16 the worst is 10.33 ns without the FPU and 11.15 ns with it.** No clock was spent: the five profiler loads take the
same number of clocks as on `main`, to the clock.

**What the path was.** From the queue's valid bits (`rv`, `ird_v`) through the stall logic to `take`, and from `take` into
the queue's registers (`ird`, `rv`, `spn`, `jh`, `bv`): 6 levels, 0.5 ns of flip-flop, 1.5 ns of lookup tables and 9 ns
of wire. The queue stands at the instruction port, the stall logic beside the micro-word, about 3 ns of wire apart (35
columns and 15 rows of the device). The placer put the tables of this path beside the micro-word, so the path crossed
the device twice in one clock: there and back.

**Two changes. The second is the one that closes the timing; the first alone does not.**

1. **RTL: the stream's copy of the stall logic (`sgo_s`, A10's cut in section 9.17) is in the build without the FPU
   too.** The queue takes its words with `sgo_s`, worked out from copies of the micro-word's flip-flops (`need_s`,
   `opi_s`, `kill_s`, the multiplier's `busy_rs`, and `un_bsy_s`, which without the FPU is the divider's flag alone), not
   with the stall signal that also holds the operand registers. 9 flip-flops. With the placer as it was, the falling
   edge went from 12.00 11.42 10.08 11.19 10.45 10.02 10.57 11.77 ns (step 4's file) to 11.24 10.10 10.11 10.51 11.06
   10.75 10.75 10.79: the two misses are gone, but the same path is still the worst on three seeds and the margin is
   0.51 ns, on the edge of the rule. A second build of the same RTL (with the debug channel's new item) had 11.41 ns on
   one seed.
2. **Flow: the placer's timing weight is 30** (`--placer-heap-timingweight 30`; nextpnr has 10), in `syn/synth.sh` as
   `PNR_OPT`, used by `syn/adapter/run.sh` and `syn/a16/build.sh`. It is the weight the placer gives the timing of a
   net against its length. With 30 it puts the tables of such a path on the right side. The same netlist, the same
   seeds, falling edge without the FPU: 10.12 10.03 11.41 10.56 10.37 10.11 10.99 10.45 ns with weight 10, **10.19
   9.90 10.33 9.96 9.48 9.83 9.73 9.48** with weight 30.

**The control run, plainly.** `main`'s RTL (without change 1) placed with weight 30, falling edge without the FPU: 9.90
10.09 10.16 9.36 10.11 9.72 9.74 9.71 ns. That is as good as with change 1 (mean 9.85 against 9.86). So with weight 30
change 1 is not what closes the timing. It is kept because it is the right structure whatever the placer does (the queue
does not wait for the logic that holds the operand registers), it makes the two builds alike in this path, and it took the
two misses away with the old weight. It costs 9 flip-flops and no clock.

**Why 30, and what other weights give** (measured after the choice, 8 seeds each, the worst and the mean in ns; no seed
was chosen from these runs):

| Weight | 12x without the FPU, falling edge | 12x with the FPU, falling edge | 14x with the FPU (limit 10.07) |
|---|---|---|---|
| 10 (nextpnr's own) | 11.41, 10.51 | step 4's file: 11.74 | not placed |
| 20 | 10.88, 10.18 | not placed | not placed |
| **30 (the flow)** | **10.33, 9.86** | **10.57, 10.26** | 10.70, 10.14; 4 of 8 meet |
| 50 | 9.92, 9.44 | 10.37, 10.03 | 10.33, 9.94; 6 of 8 meet |
| 100 | 9.74, 9.35 | 10.78, 10.11 | 10.65, 10.06; 4 of 8 meet |

The eight seeds: weight 20 without the FPU 10.32 9.89 9.80 10.88 10.06 10.61 9.95 9.91; weight 50 without the FPU 9.92
9.32 8.93 9.41 9.48 9.46 9.46 9.50, with it 9.90 9.73 9.92 10.11 9.70 10.23 10.37 10.25, at 14x with it 10.09 9.89 10.33
10.00 9.51 9.92 10.05 9.70; weight 100 without the FPU 9.49 9.28 9.48 8.96 9.16 9.37 9.30 9.74, with it 10.06 10.78 9.82
10.09 10.15 9.56 10.11 10.27, at 14x with it 9.89 9.99 10.14 10.65 9.71 10.50 9.46 10.15. 30 was the first weight tried
and it met the rule, and the bitstreams of this round are built with it. 50 is a little better in all three columns (0.2
to 0.4 ns on the worst seed), 100 is better than 50 only without the FPU. **The flow stays at 30 in this round**: the rule is met
with room, 8 seeds do not tell 30 from 50 with certainty, and trying weights until a number comes out is seed hunting by
another name. No weight brings 14x with the FPU to all seeds. If a round for 14x is made, 50 is where to start.

**Tried and taken out** (all on the build without the FPU, falling edge, weight 10, 8 seeds):

| Trial | Result |
|---|---|
| `sgo_s` as four lookup tables by hand, the queue's two terms in a table of their own (so that the mapper cannot mix them with the rest) | 11.34 ns on the worst seed, no better: the placer put that table beside the micro-word too |
| Copies of `rv[1]` and `ird_v` for the stall logic, each loaded through tables of its own that `take` chooses | worse: 12.04 and 11.46 ns on two seeds. The copy of `ird_v` needs the predictor's "the guess was right" (`jxo`), which comes from the ALU's compare, and that path became the longest |
| The frequency asked of place and route, 99.31 MHz for the 12x build | nothing: the placements are the same to the cell. nextpnr's placer works on the slack relative to the worst path, not to the limit |
| `--placer-heap-critexp 4` | nothing: the same placements |

**What follows for later rounds.** Where the worst path is three quarters wire between two groups of registers that
stand far apart, look at where its tables were placed (`syn/worst.py DIR seed` prints the places) before cutting logic.
Hand-made tables do not tell the placer where to put them.

**12x, the four bitstreams' netlists** (`syn/a16/build.sh`; limit 11.75 ns), seeds 1 to 8:

| Build | Cells | Flip-flops | Block RAMs | Multipliers | The eight seeds (ns) | Worst | Margin | Before (step 4, worst) |
|---|---|---|---|---|---|---|---|---|
| without the FPU, falling edge | 10,698 | 4,963 | 32 | 4 | 10.19 9.90 10.33 9.96 9.48 9.83 9.73 9.48 | 10.33 | 1.42 | 12.00 |
| without the FPU, rising edge | 10,817 | 4,947 | 32 | 4 | 9.73 9.70 9.96 9.86 10.04 9.69 10.20 9.68 | 10.20 | 1.55 | 12.02 |
| with the FPU, falling edge | 16,386 | 7,065 | 47 | 8 | 9.85 10.57 10.25 9.91 9.95 10.57 10.48 10.48 | 10.57 | 1.18 | 11.74 |
| with the FPU, rising edge | 16,363 | 7,049 | 47 | 8 | 10.68 10.93 9.89 9.53 9.97 10.52 10.19 10.36 | 10.93 | 0.82 | 10.62 |

Seeds 9 to 16, falling edge: without the FPU 9.51 9.62 9.66 10.10 9.56 9.47 9.57 10.02; with it 10.16 9.97 10.77 11.15
10.08 10.12 10.15 10.61. **Over 16 seeds: without the FPU worst 10.33 ns (1.42 ns), mean 9.78; with the FPU worst 11.15 ns
(0.60 ns), mean 10.32.** The worst paths are spread again: the constant register behind the flow ROM (`r` to `cq_r`), the
early decode (`spn` to `pd`), the register file's address to `rdq`, and with the FPU the multiplier's sum and paths inside
the FPU.

Cells against step 4's files: 44 and 59 more without the FPU (10,654 and 10,758 then), 44 and 28 more with it (16,342 and
16,335). Change 1 is 9 flip-flops and a handful of tables in the build without the FPU and nothing in the other; the
debug channel's item is a constant. The rest is the mapper's answer to a changed netlist, which moves by that much
between any two builds. **With the FPU 7,902 cells are left of the chip's 24,288, 9 block RAMs of 56 and 20 multipliers of
28; without it 13,590 cells, 24 block RAMs and 24 multipliers.**

**14x, measured after the two changes and not worked on** (P-4: "one round for both"; `MUL=14 syn/adapter/run.sh`, the
PLL's clock asked for at 99.31 MHz, limit 10.07 ns; seeds 1 to 16):

| Build | Cells | Flip-flops | Block RAMs | Multipliers | Seeds 1 to 16 (ns) | Mean | Worst | Meet | Margin |
|---|---|---|---|---|---|---|---|---|---|
| 14x, without the FPU | 10,991 | 5,006 | 32 | 4 | 9.69 9.80 9.71 9.60 9.96 9.81 9.69 9.33 9.78 9.71 9.65 9.78 9.65 9.30 9.50 9.46 | 9.65 | 9.96 | 16 of 16 | 0.11 |
| 14x, with the FPU | 16,449 | 7,108 | 47 | 8 | 9.77 9.74 10.53 9.77 10.32 10.70 10.02 10.23 9.93 10.04 10.27 10.02 10.27 10.66 10.45 10.12 | 10.18 | 10.70 | **7 of 16** | **-0.63** |

- **Without the FPU 14x closes on every seed, as it did, but with 0.11 ns on the worst seed**, which is not the rule's
  0.5 ns (9 of the 16 seeds have 0.3 ns or more; none has 0.8). O-28's answer still describes it: a 14x build without
  the FPU can be made, from a seed with margin, and the PLL's own jitter (R-22) is of the size of the worst seed's margin.
- **With the FPU 14x is not reached: 9 of 16 seeds miss, the worst by 0.63 ns, the mean is 0.11 ns over the limit.**
  It did not fall out of this round's changes. The paths over the limit have nothing in common, as in 9.16 to 9.18:
  the fetch address into the predictor's target (`i_addr` to `ptg`, 10.70), inside the FPU from its write strobe to
  its micro-program counter (`wo` to `mpc`, 10.66, 10.27, 10.04), the supervisor bit and the RESET output through the
  predictor's "a guess is void" into the dispatch (`sr_s` to `dgo`, 10.53 and 10.45; `reset_out` to `jp`, 10.32), the
  multiplier (10.23), CMPM's flag into the ALU's function (10.27). Each is 7 or 8 levels with three quarters of wire,
  or a carry chain. **No cut was tried for it in this round** (the task: no seed hunt, and 14x only if it comes out
  of the same changes), and the placer's weight does not reach it either: 6 of 8 seeds at best, with 50 (the table of
  weights above). What it would take is what 9.17 said: stages in the core's long paths, which cost clocks, or
  fewer cells. `main` at 14x with the FPU and the old weight was not placed in this round, so how much of the 0.63 ns
  the weight gave or took here is not known; for the finished FPU of 17 December (15,777 cells, before the predictor and
  the chip's changes) the worst of 16 was 10.25 ns.

## 10. Risks

| # | Risk | What is done about it |
|---|---|---|
| R-1 | The adapter's 68000 cycles differ from a real 68000's by the few nanoseconds of its output delay and its synchronisers; DTACK from the Amiga's decoder is timed for a real one | The reference gateware runs on this board with the same structure; its measured constants are the starting values; `PHASE_OFS` and `DTACK_LAT` stay parameters; A7 tests on hardware |
| R-2 | SDRAM read data capture at 85.13 MHz. Recalculated in session A4 (specification 12.4): which edge works depends on the delay of the SDRAM clock out of the FPGA plus that of the data into it, which is not known: the falling edge works up to 6.35 ns, the rising edge from 3.38 ns. The expected 4 to 6.5 ns favours the rising edge; the default is still the falling edge | Capture edge is one parameter and both builds pass the whole regression at delays inside their windows; A7's memory test bitstream tries both; a PLL-shifted SDRAM clock as the fallback. Decided by the coordinator in session A5: the parameter and the falling-edge default stay; A7's memory-test bitstream tries both edges on the board and the owner's result decides (specification O-14) |
| R-3 | Timing: the full top level had no margin after session A2 (one seed in four missed 11.75 ns). Session A2b restructured the core: all of 16 seeds meet, the worst leaves 0.86 ns (section 9.4). The margin can still move: the mapper lengthens every path to its longest one, so a change anywhere in the core or a deep path in the adapter shows up everywhere After session A3 (section 9.5): all of 16 seeds meet, worst 11.20 ns (0.55 ns), mean 10.69; the worst paths are in the core and in the skeleton's data cache After session A4 (section 9.6): all of 16 seeds meet, worst 11.11 ns (0.64 ns), mean 10.62; 14 of the 16 worst paths are in the core After session A5 (section 9.7, the real caches, no skeleton left): all of 16 seeds meet, fifteen at 10.81 ns or better, one at 11.54 (0.21 ns), mean 10.54; 11 worst paths are in the core, 5 run from the core's data address through the interrupt-level gate back into the core, none is in the caches or the SDRAM logic. The margin of one seed in sixteen is therefore still not there; plan row A5b After session A6 (section 9.8, the complete design with the control board): all of 16 seeds meet, thirteen at 10.83 ns or better, three closer (11.00, 11.28, 11.68: 0.07 ns of margin); mean 10.63. The interrupt-level gate is no longer a worst path; 15 of 16 are in the core, whose timing round (plan row A5b, core part) was to wait for the first hardware results. **After session A5b (section 9.9): all of 32 seeds at 10.74 ns or better (1.01 ns of margin), mean 10.44 on seeds 1 to 16**; five of those 16 worst paths are in the adapter now. The margin holds for this netlist; a change of the RTL makes a new one. **After session A7, part 2 (section 9.10): it did.** With the debug channel seeds 1 to 16 meet, worst 11.67 ns (0.08), mean 10.92, but 2 of the 88 placements of step 3's files miss; without the channel nearly the same RTL gives 11.43 and 10.77. The aim of about 0.8 ns is not met; the files packed for step 3 have 1.07 ns or more each. **After session A7, part 3 (section 9.11): the cause was found and the margin is back by structure:** seeds 1 to 16 at 10.82 ns or better (0.93 ns), mean 10.22, with the debug channel in; seeds 17 to 32 at 10.67 or better. The variants of step 3 still spread more (worst of 104 placements 11.45). **After session A9, part 1 (section 9.13):** at 12x worst 9.84 ns, 1.91 ns of margin; the 14x build meets its 10.07 ns on 16 of 16 seeds, but with 0.26 ns on the worst, about the PLL's own jitter (R-22): take a seed with 0.5 ns or more for the board | Re-measure the full top level on 8 seeds in every session; look at `syn/depth.py -abc` when the core changes; keep block RAM outputs behind a register in the adapter (the data cache's way choice in A5, section 9.4 point 1) |
| R-4 | The A8 to A17 switch enable ball (specification 2.3) | Answered by the owner on 15 December 2026: P12, as in this repository's pin file |
| R-5 | Power-up: the reference needed an automatic second reset, cause unknown | Named test in A7; SDRAM initialisation finished and the reset release order checked in simulation |
| R-6 | A DMA device on the expansion connector cannot reach the fast RAM | Later-stage row in the plan; documented |
| R-7 | Kickstart 1.3 with a 68020 and 32-bit memory; software that probes addresses above 24 bits | Reads of unmapped addresses give zero without a bus error; tested with real Kickstarts only on the owner's board |
| R-8 | The always-on data cache has no equivalent on a 68020 | It is coherent by construction (specification 13.4); the strict mode bit does not touch it. If a problem appears, a second mode bit can switch it off. Session A5: the random test compares every data read with a plain memory model (16 seeds of 20 million clocks without an error), and two must-fail runs show it notices a cache that is not updated or a read that does not wait for a pending write |
| R-9 | No real Kickstart in simulation unless the owner provides one | The test ROM covers the bus; the first bitstreams are small tests before a full boot |
| R-10 | *(Closed in session A5.)* The skeleton was not the design, and its numbers could move | The skeleton is gone; what is synthesised is what is simulated, except the control board of A6. Size 8,311 cells: about 9,700 are free below the 18,000 where routing gets hard |
| R-14 | An access that runs over the end of a fast RAM region is not split (specification section 10) | No memory list ends inside a long word; documented |
| R-15 | The SDRAM controller and its write buffer have no reset. A write in the buffer when the Amiga is reset is still written (as a real memory would have taken it already). A glitch on the configuration (not a power cycle) cannot restart the power-up sequence | The FPGA configures once at power-up, and the SDRAM's power-up sequence follows 200 µs later; if the owner's board needs a re-initialisation after a warm reconfiguration, it is one state to add |
| R-11 | Interrupt settling (specification section 6, open point O-13): the 3 clocks of 7M are chosen from the model, not measured. Too short on the real machine, and a handler could be entered twice for one request; too long only costs time | `IPL_SETTLE` is a parameter (0 to 3); A7 measures the real delay from a write to INTREQ or a CIA to the IPL lines; the must-fail runs show the bench notices a missing wait |
| R-12 | The core runs on while a write is pending, so the order "write to the hardware, then the next instruction" holds only where the adapter makes it hold (the level hidden during interrupt-register accesses; everything else waits for the queue). Another access with a side effect the next instruction depends on within a few clocks would not be covered | None is known in an A500. If one appears, its address range is added to the same rule in `b64_ports.v` |
| R-13 | While HALT is low the adapter keeps driving the address and data lines (a 68000 lets them go). A device that halts the processor in order to drive the bus without BR/BG would collide | Nothing in an A500 or the documented expansion bus does this; such a device must use bus arbitration |
| R-16 | The fetch-after-write rule (specification 13.4) rests on timing between the two ports that only the random test exercises in full; the hole found in session A5 (section 5.3) was one clock wide | The random test runs in `make -C tb adapter` (7 runs, 130 million clocks) with one must-fail run per rule; 16 seeds of 20 million clocks were run on the final RTL. Any change to `b64_icache.v`, `b64_dcache.v` or `b64_ports.v` must be followed by more seeds than the regression's. Session A8 changed both caches: 16 seeds of 20 million clocks after each of its three items; its third item had such a hole at first, and the test found it (5.4) |
| R-17 | `map_chg` must come no later than the first clock of a new memory map (specification 13.4) | **Built in session A6** (`b64_ctl.v`): a register write is applied two clocks after the request and `map_chg` is high in that clock. The random test now makes every map change by a register write through the data port, with fetches in flight, and checks which map each fetch is answered from; a build that does not signal the change fails in the random test and in the test ROM. What remains: the rule is one of timing between the two ports, like R-16, and rests on the random test |
| R-18 | The boot ROM is called by a stand-in in simulation, not by a Kickstart. What expansion.library really does with the image (the boot vector's unit, word-wide reading under Kickstart 1.3, the registers at the call) is taken from documentation that disagrees with itself in one place (specification 9.2) | The vector and the repeated ROM are chosen so that both readings work, and they are the values the reference board uses on hardware. A7's third bitstream is the test: if the 16 MB do not appear, the control board still works and the memory can be added by a small program (`AddMemList` from the CLI) while the cause is found |
| R-19 | A program that turns MapROM on or off under its own feet runs a few already-fetched instructions from the old map (specification 11) | The intended use is load, set active, reset. The test ROM does switch under itself (its image is a copy of the ROM, so the old and new instructions are the same) |
| R-20 | The WiFi ROM (specification 8.1) is known from its rules only; its own timing, and how it tells link reads from other reads, are not. The instruction prefetch reads up to 8 bytes past the end of ROM code | The count and the order of the reads are tested cycle by cycle. The speed of the answer is the decoder's business as with any ROM (DTACK comes from the Amiga, not from the ROM). The physical ROM is tried first in A7, so that a fault can be told apart |
| R-21 | (Session A9.) Above 12x the phase against 7M rests on D, the way from a fabric register to the PLL and the PLL's own offset (specification 3.1). It is estimated, not measured, and a new place and route moves it by parts of a nanosecond | The window in simulation is about 6 ns wide; the pair `REF_STEP`/`PHASE_OFS` moves it in steps of 1.68 ns; the board decides (O-21) |
| R-22 | (Session A9.) The PLL's reference comes from a register in the fabric, behind the board's own multiplier: two PLLs in a row, and fabric noise on the reference. The jitter of the result is not known | Eleven of 16 seeds leave 0.5 ns or more (9.13), and the build for the board is made from one of them; the fallback with the 12x clock straight into the PLL is described in specification 3.1 |
