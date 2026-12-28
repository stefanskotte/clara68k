# Bench test 0f: can an SD card be read at 42.5 MHz on this board? (`a7_0f_sdhs`)

Session H1, 27 December 2026; **revision 2**, session H2, 28 December 2026 (section 7: what the test does
when a read goes wrong, after the first run on real cards); **revision 3**, session H3, the same day (sections
8 and 9: what three real cards said, 42.5 MHz without the switch, the longer check; **sections 3 and 4 are
revision 3's**). A throw-away bitstream in the manner of bench test 0d (`docs/PLAN.md`, "A7, step
by step"): the iCESugar-Pro module alone on USB, an SD card in its socket, the result as text on the USB serial
port. Nothing of it is in the core or the adapter. It answers one question for the disk of row A12 before any
lasting logic is written: **when the card's clock is doubled, is there a moment at which the card's data can be
taken safely, and how much room is there around it?**

## 1. Why this has to be measured

Today the disk clocks the card at a quarter of the system clock (21.28 MHz in the Amiga, 21.25 MHz in this
test, which runs from the module's 25 MHz oscillator at 85.00 MHz). Half the system clock is 42.5 MHz. That is
above what a card allows in the mode it starts in (25 MHz) and needs the card's *high speed* function (up to
50 MHz at 3.3 V), which a card may or may not have and which is switched on by command 6. At 42.5 MHz one bit
lasts 23.5 ns, two system clocks, and in high speed mode the card changes its output after the *rising* clock
edge instead of the falling one. How long after is not printed in the edition of the SD specification this
project may read, and the board's own delays add to it. So the test measures it.

## 2. What is measured

For the card in the socket, in every run (a run repeats for as long as the module has power):

1. **The card's own statements.** Its size and kind; whether it knows the switch command at all (its register
   of sizes, class 10); what its configuration register says of its version and of four data lines (a
   statement only: see section 6); **whether it says it has the high speed function** (command 6 as a
   question); **whether it confirms the switch** (command 6 as an order, then the answer's function field and
   the speed field of the register of sizes read again).
2. **The reference.** Before the switch, at 21.25 MHz in the card's start-up mode: the sampling points that
   read rightly, and then the *test area* read once at the middle one. The test area is the card's first
   32,768 sectors (16 MB; the whole card if it is smaller). Every sector's check sum (the card's own CRC-16)
   must be right, and a second check sum (a CRC-32 made in the FPGA) of every 256 sectors is kept. The
   reference also counts how often neighbouring bits differ: an empty card (all zeros) is a weak test, and
   the report says so.
3. **After the switch, at 21.25 MHz:** the sampling points again (the card's output has moved to the other
   clock edge; this shows the card's own delay and hold time directly).
4. **After the switch, at 42.5 MHz, the answer:** for each of the 24 sampling points of one bit and its
   neighbour, first 32 sectors; then, for every point that read those without an error, **the whole test
   area**, compared with the reference. For each point the report gives the count of errors: sectors whose
   check sum was wrong, sectors that did not come, and blocks of 256 sectors whose second check sum differs
   from the reference's.
5. **The clock itself**, as the FPGA sees it at its own pin through the same kind of sampling: where its
   rising edge falls (taken at 21.25 MHz, with no card selected). This takes the FPGA's own output and input
   delay out of the figures. It is also a check of the test itself: if the clock does not show as one rise
   and one fall, or a row of right points has a gap in it, the sampling points are not in the order of time
   the report assumes, and the run ends with `RESULT: FAILED: the sampling phases are not in order`.

**A sampling point** is a moment at which the level of the card's data line is taken, counted from the system
clock edge at which the FPGA raises the card's clock for that bit. The points lie 1.8 to 2.1 ns apart, six in
each system clock (0, 2.1, 3.8, 5.9, 7.9 and 9.7 ns), from one bit before that edge to one bit after it. Two
of every six are edges of the system clock itself (the rising and the falling one): those are the points a
lasting design can use with a register at the pin.

## 3. What counts as good

The last line of a run begins with `RESULT:` and one of these words (revision 3; section 9 says why a card
without the function is no longer turned away):

- **GOOD:** the card has switched to high speed; at 42.5 MHz there is a system clock edge at which the whole
  test area read without any error, the points for at least 3.5 ns before it and 3.5 ns after it read
  without any error too, and the longer check at that edge found no error.
- **GOOD WITHOUT THE SWITCH:** the same, for a card that has **not** switched (it does not know command 6,
  says it has no high speed function, or refuses the order). The line says in words that this is outside
  the specification.
- **NARROW**, **NARROW WITHOUT THE SWITCH:** some points read without error, but no system clock edge has
  3.5 ns of room on both sides. The line says how much room the best edge has.
- **BAD:** the card has switched, and no point at 42.5 MHz reads the test area without error, or the longer
  check found errors at the chosen point.
- **NO:** neither: the card has not switched, and without the switch no point reads the test area without
  error, or the longer check found errors at the chosen point. This is a proper result, not a failure of
  the test.
- **FAILED:** something went wrong before the question could be asked (the card does not start, the reference
  cannot be read without errors at 21.25 MHz, the card was taken out during the run). The last line says what.
- **no card:** nothing answers.

GOOD and NARROW lines carry: the count of points without error, the best clock edge with its time and the
room before and after it in nanoseconds, the window (`right from A to B ns`), the longer check's sectors, and
the speed at the chosen point in KB/s.

Each run reads 16 MB at each good point, 134 million bits; the counts of all runs since the card was put in
are added up and printed with every run, so a card left in for ten minutes has been read about ten times over.
An error that happens once in a thousand million bits shows as a count that is not zero.

## 4. What the serial port says

115,200 baud, 8 bits, no parity. The first line after loading, and the first line of every run, name the
revision (`a7_0f_sdhs revision 2  run N`). Every run prints numbered lines and ends with one line that begins
with `RESULT:`. The lines a tester looks at:

- `RESULT: GOOD ...`, `RESULT: GOOD WITHOUT THE SWITCH ...`, `RESULT: NARROW ...`, `RESULT: BAD ...`,
  `RESULT: NO: ...`, `RESULT: FAILED: ...` or `RESULT: no card`, as in section 3, with the numbers in the
  same line. (`NO HIGH SPEED` is no longer a result: it is a line in the middle of the run, and the run goes
  on.)
- The table of sampling points at 42.5 MHz: one line of 24 marks (`o` no error, `x` errors, `.` wrong in the
  first 32 sectors already) and one line for each point with its time in nanoseconds and its error counts.
- `all N run(s) with this card:` the same 24 marks over all runs since the card was put in (a point counts
  as good only if it never had an error); the `RESULT:` line is made from these, and says how many sectors
  were read at each point in all.

- Before line 5, `the first read after the start-up (sector 0 at 5.31 MHz): right, its block began N ms
  after the command`, and in line 12 `the longest wait for a block in this run: N ms`: how long this card
  takes from a read command to its data.
- When a run fails, or the card had to be waited for longer than for its block, a line `seen:` says what was
  seen (section 7).

- Line 13, the longer check (section 9): one mark for each place on the card, then the counts, the speed, how
  lively the data was, and the sums over all runs with this card.

LEDs: blue, a run is going on; green, GOOD; **green and blue together, GOOD WITHOUT THE SWITCH**; green and
red together, NARROW or NO; red, BAD or FAILED; blue blinking, no card.

## 5. It only reads

**This bitstream cannot change what is stored on a card.** The commands it sends are 0, 6, 8, 9, 10, 12, 13,
16, 17, 18, 55, 58, 59 and, after 55, 13, 41 and 51. None of them writes, erases or locks. Command 6 changes
how the card times its output until the card is next started; it is let through only as the question and the
order for the high speed function (arguments `$00FFFFF1` and `$80FFFFF1`). Revision 3 clocks a card that has
not switched at 42.5 MHz, which the card has not agreed to; this is a matter of timing only, it sends no
other command than before, and what is stored on the card cannot change by it. This is enforced by the logic and
not by the program: a guard in the SPI master looks at every byte before it is sent, refuses anything else,
then lets the card go and sends nothing more until the module is loaded again. The guard also refuses chip
select raised in the middle of a command, so that no command can be hidden in the bytes of another. The simulation shows it with
programs that try to write, and its card model lists every command it has seen in every run.

Writing at 42.5 MHz is a different test with a different bitstream, for a spare card only (section 6).

## 6. What this test does not do

- **Four data lines.** The card is only asked whether it supports them (its configuration register). Seeing
  it alive on all four lines needs the card's other mode (SD mode: a two-way command line, another start-up,
  check sums on every command), which is a second interface and would make this test about twice as large.
  It is left for a test of its own when that interface is designed.
- **Writing at 42.5 MHz.** The card takes the host's data with the same clock edge at both speeds and the
  FPGA's outputs are registers at the pins, so the write direction is the smaller risk; it is not shown here.
- **The Amiga's clock.** The test runs at 85.00 MHz from the module's oscillator; in the Amiga the system
  clock is 85.13 MHz from another source. The difference in a bit's length is 0.03 ns.

## 7. When a read goes wrong (revision 2)

Most of the sampling points this test tries cannot read: that is what it is for. At such a point the card's
answer to a read command is misread, or the block's first byte, or its check sum. The card itself has taken
the command rightly (what the FPGA sends does not depend on the sampling point) and goes on with the read.

**What the specification says, and what it leaves open.** A card may take up to 100 ms from a read command
to the first byte of its block, and the host should wait at least that long (4.6.2.1; the same for the
status block of command 6, 4.3.10). In SPI mode a card answers a command within eight bytes, and the block
follows the answer whenever the card is ready (7.2.3). The edition this project may read says nothing of
what a card does when chip select is raised in the middle of a read, or when another command is sent before
the block has come; so a host must do neither.

**What revision 1 did, and what happened** (28 December 2026, the owner's module). At the first point of
step 5 (point -24, where every byte is read one bit late) the answer `00` reads as `7F`. Revision 1 then let
the card go at once, selected it again, sent 600 bytes (0.9 ms at 5.31 MHz), took the first `$FF` as "the
card has finished", asked for the status once, and called a card that gave no answer gone. A 64 GB SDXC card
whose first block after each start-up takes longer than that stopped every run there; an 8 GB SDHC card did
so only in the first run after it was put in. In the bench, a card model whose block comes 2 ms after the
command, which goes on with a read when chip select is raised and lowered, and which gives no answer to a
command sent in the middle of a read, stops revision 1 at the same mark with the same line. Whether the real
cards behave exactly so is not proven: the serial text of revision 1 does not say what they answered.

**What revision 2 does.**
- **The card is never let go in the middle of a read.** Chip select stays low from the read command until
  the block has gone by, or, for a read of several sectors, until the card has been told to stop (command
  12), whatever was misread on the way.
- **What is left of the read is waited out where the card can be read:** the clock is set to 5.31 MHz at
  point 0 with the card still selected. First the card's true answer is taken, if the bytes that were misread
  as the answer came before it (at a point that reads noise, the program stops listening too early). Then the
  block's first byte is waited for, for up to 250 ms, which is longer than any read may take. Then the card
  must send 520 bytes of `$FF` in a row: a block with its token and check sum is 515 bytes, so the card is
  then not in the middle of one.
- **A read of several sectors that goes wrong** is stopped at 5.31 MHz, and the stop is sent while a block
  goes by (or after the 250 ms).
- **Only then is the status asked for** (command 13). A card that gives no answer is waited for another
  250 ms and asked again; then it is told to stop (command 12) and asked a third time. **Only a card that
  gives no answer all three times is called gone**: within about a second of a card really being taken out.
- **The report says what was seen.** `seen: command 17 at 21.25 MHz, point -24: answer 7F, then: the read
  was given up; at 5.31 MHz then: a byte that was not FF (FE) after 1.3 ms; command 13: 00 00` is printed
  before every `RESULT: FAILED` that comes from a read, and, after a line `NOTE:`, whenever a card had to be
  asked for its status more than once. With `the first read after the start-up` and `the longest wait for a
  block` (section 4) one run is enough to see how a card behaves.

**What it costs.** A point that cannot read costs the block at 5.31 MHz and the 520 bytes, about 2 ms, in
place of revision 1's 1 ms: under a second in a whole run. A point where the block's token is read rightly
but its check sum is wrong costs 250 ms (the block may have begun with a misread token, so the true one is
waited for): there are a few such points at the edges of each row. A card that takes the full 100 ms for
every read is slower by its own 100 ms at each of the 120 points of steps 5, 9 and 10 and no more.

**The guard is as it was**: the commands are the same list, and the bench's card still lists every command
of every run. The bench's card now also complains if it is let go or sent a command in the middle of a
read, in every run.

## 8. What three real cards said (28 December 2026, the owner's module)

| Card | Revision | What was seen |
|---|---|---|
| SanDisk Ultra 64 GB SDXC I (maker `03`, "SDACLCE", 2017-7) | 2, seven runs, all alike, all to the end | the first read's block began 3.4 to 3.6 ms after the command; right at 21.25 MHz from point -7 to 16; the reference of 32,768 sectors: wrong 0, not come 0, 2,381 KB/s; command 6, the question: answer `00`, status `00 00 80 01 80 01 80 01 80 01 C0 01 80 01 00 00 0F 00`: **no high speed function** |
| SanDisk 8 GB SDHC (maker `03`, "SDSU08G", 2008-7) | 1 and 2 | the same status, byte for byte: **no high speed function** |
| 32 GB SDHC (maker `FE`, 2025-2) | 2 | status `00 32 80 01 80 01 80 01 80 01 80 01 80 03 00 00 01 00`: **yes**; it switched and was **right at 42.5 MHz** |

- **This settles question O-440.** The 64 GB card takes 3.4 to 3.6 ms to its first block after a start-up;
  revision 1 waited 0.9 ms and let the card go. Revision 2 runs to the end with it.
- **The status block of the two cards of maker `03`:** the first two bytes (the current the card would draw)
  are 0, which the specification gives as the sign of an error in the answer; group 1's list of functions is
  `80 01`, function 0 only; group 2's is `C0 01` (functions 0, 14 and 15: a command set of the maker's own);
  the function the card would switch to in group 1 is `F`, "cannot". So these cards say plainly: no.
- **A guess, not proven** (the coordinator's): a card marked UHS-I must have the high speed function on the
  SD bus, so these cards may be denying it in SPI mode only. What the specification this project may read
  says about it: the switch command and the high speed mode are "as in SD mode" in the SPI chapter (7.2.13,
  7.2.14), with two exceptions that are about when the command is valid and when the switch takes effect;
  UHS-I as a whole is given for the SD bus and not for SPI mode (chapter 3's part on UHS-I, and the SPI
  chapter's opening: what was defined after version 2.00 is not for SPI mode). Nothing in it says that a card may deny high speed in SPI
  mode only, and nothing in it was found that makes high speed in SPI mode a duty of a UHS-I card. Whether
  these two cards offer the function on the SD bus is not known: this test has no SD bus. **It stays a
  guess.**

## 9. Revision 3: 42.5 MHz without the switch, and the longer check

**The owner's rule that applies:** test whether it works outside the specification; do not reject it because
a rule says no. Two of the three cards tried say no to high speed, and one of them is the card the disk is
wanted for most.

**Without the switch.** When a card does not know command 6, says it has no high speed function, or refuses
the order, revision 3 prints that (`NO HIGH SPEED: ...  42.5 MHz is tried all the same, WITHOUT THE SWITCH,
which is outside the specification`) and goes on with steps 10 to 13 in the mode the card starts in: the same
24 points, the same 32 sectors first, the same test area at every point that read those, the same counts
against the same 21.25 MHz reference. Such a card changes its data after the *falling* clock edge, which at
42.5 MHz comes 11.8 ns after the rising one, and it may take longer to do so than a card in high speed mode;
so its window lies later than a switched card's, and may not exist. The 24 points cover two whole clock
periods of 42.5 MHz (from 23.5 ns before the edge that raises the card's clock to 21.5 ns after it), so a
window is found wherever it lies. What the 64 GB card showed at 21.25 MHz (right from point -7 to 16: its
data changes about 8 to 10 ns after the falling edge as the FPGA sees it) would put its window at 42.5 MHz
at about points -1 to 10; that is a forecast from one measurement, and the test is there to find out.

**The longer check (step 13), for every card with a right point, switched or not.** The point is the one
the result line names: the system clock edge with the most room, or, if no right point is such an edge, the
middle of the longest row. 64 places are spread evenly over the whole card (place j begins at sector j times
a 64th of the card's size); at each place 4,096 sectors (2 MB) are read at 21.25 MHz and then at 42.5 MHz at
the chosen point, with the card's CRC-16 of every sector and the CRC-32 of every 256 sectors compared between
the two reads. That is 262,144 sectors, 128 MB, eight times the test area, and not only the card's
beginning. One mark is printed for each place: `o` the same, `e` the same but nearly empty (fewer than 5 of
100 neighbouring bits differ, which tests little), `x` errors, `r` the 21.25 MHz read itself went wrong (the
place does not count). The line under them gives the counts, the speed at 42.5 MHz in KB/s, how lively the
data was over all places, and how many places were nearly empty; the sums over all runs with the card
follow. **Any error in the longer check, in any run with the card, makes the result BAD or NO.** In high
speed mode the 21.25 MHz reads are taken at the middle of step 9's row; if step 9 found no point, the longer
check is left out and the result line says so.

**How long a run takes.** The reference 7 s, the test area about 4 s at each right point (10 points: 40 s),
the longer check about 85 s (128 MB at 2.4 MB/s and again at about 4.4 MB/s): about two and a quarter
minutes with ten right points, under three with fourteen.

**The memory.** The program had 260 bytes left of the 12 KB below `$3000` and seven functions above it
(revision 2). Revision 3 needs about 2.8 KB more (16,364 bytes of code and text in all), so the test system's block RAM is 32 KB now
(`rtl/a7/a7_sdhs_sys.v`: 8,192 long words, writable from `$6000`; `fw/a7b/a7b_0f.ld`), and the seven
functions are back below the line. The SPI master and its guard are unchanged. The cost: a new netlist (7,326 cells, 41 block RAMs where 25
were), so all eight seeds were placed again, and with it a new placement of the sampling flip-flops.

**The sampling flip-flops are fixed in place since revision 3.** Until revision 2 they were placed freely
and the build's check (`syn/a7/sdhs_check.py`: the six wires of one pin within 0.45 ns of each other, each 0.8 to 2.0 ns)
chose a seed that fitted: 2 of 8 did. With revision 3's netlist none of 16 seeds fitted, though all 16 meet
the clock (9.55 to 10.37 ns). So the twelve flip-flops now have their places from a file
(`syn/a7/a7_0f_sdhs.bels`, put into the netlist by `syn/a7/sdhs_bels.py` before placing; no RTL was changed
for it): the data pin's six where seed 11 had put them, the clock pin's six where seed 8 had. The check is
as it was and still decides. With the places fixed, the data pin's six wires are 0.94 to 1.32 ns in all
eight seeds and differ by 0.26 to 0.32 ns in each; the clock pin's six (which only serve line 4 of the
report) still depend on the router's choice of wire and differ by 0.26 to 0.75 ns, so 3 of 8 seeds pass
(1, 2 and 4). Seed 1 is packed: 9.93 ns of 11.75, data 1.00 to 1.26 ns, clock 1.35 to 1.63 ns. Revision 2's
were 1.06 to 1.32 and 1.40 to 1.77 ns: a sampling point's moment is the same as revision 2's to about
0.1 ns for the data pin.

**The bench** (`make -C tb a7f`: 58 runs, 50 before). A card without the function that is right at 42.5 MHz without the switch (three kinds: no
function, no command 6, a refused order, and a version 1 card); one whose output is never valid above
25 MHz (`RESULT: NO`); one with a wrong check sum at one sector of the longer check and one with a wrong bit
under a fitting check sum (`NO` and `BAD`, the place marked `x`); a card taken out in the longer check; and
three deliberate faults that must be noticed: a card that has the function is not switched (the card
complains of 42.5 MHz in its starting mode), the longer check's errors are not counted, and good without the
switch is called plain GOOD.
