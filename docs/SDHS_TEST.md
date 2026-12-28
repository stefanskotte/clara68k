# Bench test 0f: can an SD card be read at 42.5 MHz on this board? (`a7_0f_sdhs`)

Session H1, 27 December 2026; **revision 2**, session H2, 28 December 2026 (section 7: what the test does
when a read goes wrong, after the first run on real cards). A throw-away bitstream in the manner of bench test 0d (`docs/PLAN.md`, "A7, step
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

- **GOOD:** at 42.5 MHz there is a system clock edge at which the whole test area read without any error, and
  the points for at least 3.5 ns before it and 3.5 ns after it read without any error too.
- **NARROW:** some points read without error, but no system clock edge has 3.5 ns of room on both sides. The
  report says how much room the best edge has. High speed may still be usable; it is not safe to build on
  this card's result alone.
- **BAD:** no point at 42.5 MHz reads the test area without error.
- **NO HIGH SPEED:** the card does not know command 6, or says it has no high speed function, or does not
  confirm the switch. Nothing is read at 42.5 MHz then: a card is not clocked faster than it has agreed to.
- **FAILED:** something went wrong before the question could be asked (the card does not start, the reference
  cannot be read without errors at 21.25 MHz, the card was taken out during the run). The last line says what.
- **no card:** nothing answers.

Each run reads 16 MB at each good point, 134 million bits; the counts of all runs since the card was put in
are added up and printed with every run, so a card left in for ten minutes has been read about ten times over.
An error that happens once in a thousand million bits shows as a count that is not zero.

## 4. What the serial port says

115,200 baud, 8 bits, no parity. The first line after loading, and the first line of every run, name the
revision (`a7_0f_sdhs revision 2  run N`). Every run prints numbered lines and ends with one line that begins
with `RESULT:`. The lines a tester looks at:

- `RESULT: GOOD ...`, `RESULT: NARROW ...`, `RESULT: BAD ...`, `RESULT: NO HIGH SPEED ...`,
  `RESULT: FAILED: ...` or `RESULT: no card`, as in section 3, with the numbers in the same line.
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

LEDs: blue, a run is going on; green, GOOD; green and red together, NARROW or NO HIGH SPEED; red, BAD or
FAILED; blue blinking, no card.

## 5. It only reads

**This bitstream cannot change what is stored on a card.** The commands it sends are 0, 6, 8, 9, 10, 12, 13,
16, 17, 18, 55, 58, 59 and, after 55, 13, 41 and 51. None of them writes, erases or locks. Command 6 changes
how the card times its output until the card is next started; it is let through only as the question and the
order for the high speed function (arguments `$00FFFFF1` and `$80FFFFF1`). This is enforced by the logic and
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
