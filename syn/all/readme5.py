#!/usr/bin/env python3
"""readme5.py DEST COMMIT DAY 12: the README.txt of the hand-over folder of set 5 (session D2): the 12x file with
the disk's second form (revision 9 of the debug line), written to standard output by syn/all/deliver.sh when it
is called with README=syn/all/readme5.py.  The id, the placement and the cells are read from DEST/12x; the
simulation's figures from syn/all/simdisk5.txt (lines "key value...", filled in by the session from its runs)."""
import os, re, sys
dest, commit, day = sys.argv[1:4]
speeds = [int(s) for s in sys.argv[4:]]
if speeds != [12]: sys.exit('readme5.py: set 5 is the 12x file only')
NAME = 'carol68k_030_fpu_rise'
V = {}
for l in open(os.path.join(os.path.dirname(os.path.abspath(__file__)), 'simdisk5.txt')):
    f = l.split()
    if f and not f[0].startswith('#'): V[f[0]] = f[1:]
# slow_after may be "running": the hand-over went out before that run had ended (the coordinator's request, 28 December 2026)
if V['slow_after'][0] == 'running':
    SLOWROW = '      the same card, this set:             (this run had not ended when the\n                                           folder was made: READY_D2.txt)'
    SLOWGAIN = 'by how much on the slowest card is what that run and the board will say'
else:
    SLOWROW = '      the same card, this set:             %6s KB/s   %6s KB/s' % (V['slow_after'][0], V['slow_after'][1])
    SLOWGAIN = 'about %s times on the slowest card, more on a faster one' % V['slow_gain'][0]
def txt(f):
    try: return open(os.path.join(dest, '12x', f)).read()
    except OSError: return ''
r, sd = txt('result.txt'), txt('seeds.txt')
m = re.search(r'id=(\w+) b=(\w+)', r); ident, b = m.groups() if m else ('?', '?')
m = re.search(r'^seed (\d+)\nworst ([0-9.]+) ns', r, re.M); seed, worst = m.groups() if m else ('?', '0')
m = re.search(r'cells (\d+) of 24288', r); cells = int(m.group(1)) if m else 0
netc = (re.search(r'^commit (\w+)', r, re.M) or [None, '?'])[1][:7]
ws = [float(w) for w in re.findall(r'^seed \d+:.*?IO_IN ([0-9.]+) ns', sd, re.M)]
meet = len([w for w in ws if w <= 11.75])
p = print
p('''Carol68k 030, set 5: THE DISK'S SECOND FORM (12x)
(%s; this folder was written from commit %s; the file's netlist was made
from commit %s: result.txt)
Carol68k: a clean-room 68020/68030 core for the Amiga.

RESULT: not run yet.  THIS FILE HAS NOT RUN ON ANY BOARD.

WHAT THIS IS
  The 68030 with its MMU, the 68882 FPU and the IDE disk on the module's SD
  card, for the Base64 board in an Amiga 500 or 500+ (PAL), at 12x.  It is
  the 12x file of set 4 with the disk's second form.  NEW IN THIS SET:
    - THE SD CARD IS READ AT 42.5 MHz, twice the old clock, where the board
      finds that it can: at every power-up it reads two small registers of
      the card 16 times at each of several sampling moments and takes the
      fast clock only if a row of them reads right every time.  It asks the
      card for its high speed mode first; a card that refuses is still read
      fast if its data reads right (the owner's cards of bench test 0f did).
    - WRITING STAYS AT THE OLD CLOCK (21 MHz) in this file: no real card has
      been seen to take written data at 42.5 MHz from this board yet (a
      module-alone test for that exists: a7_0g_sdfast).
    - CHECK SUMS: the board switches the card's check sums on.  Every
      command, every sector read and every sector written goes with one.  A
      sector that reads wrong at the fast clock is never passed on: the
      board gives the fast clock up, reads again at the old clock, and stays
      there until the next power-up.  A written block that arrives damaged
      is refused by the card.
    - THE CARD AND THE AMIGA WORK AT THE SAME TIME: the board has room for
      eight sectors now, so the card fetches the next block while the Amiga
      takes the one before (and the other way round for writes).
    - THE GREEN LIGHT blinks four times after power-up (about five seconds)
      and then stays dark.  A reset does not start it again.
  The driver is unchanged: lide.device 40.12, the released file.

THE FILE
  12x/  %s   85.1 MHz (11.75 ns)   id=%s b=%s
        seed %s: worst path %s ns of 11.75 ns: MEETS the clock, %.2f ns to spare
        %d placements were made, %d of them meet 11.75 ns (worst %.2f ns); the
        file is the one with the shortest worst path.
        %s of the FPGA's 24,288 cells are used; %d are left.
  In the folder 12x:
    NAME.bit          the bitstream alone (the disk's ROM is then missing: the
                      Amiga starts, the SD card disk is not there)
    NAME_flash.bit    THE FILE TO LOAD: the bitstream with lide.rom behind it
                      at $100000, for the disk.  NAME_flash.bin: the same bytes.
    id.txt            what the synthesis built, read from its own log
    result.txt        the placement that was packed: seed, worst path, cells,
                      the SHA-256 of the two files
    seeds.txt         every placement that was made, with its worst path
  fpucheck/           this project's FPU check: a floppy image that starts by
                      itself (fpucheck.adf), and the program alone
  dspeed/             this project's disk speed program: a floppy image with
                      the program on it (dspeed.adf), and the program alone
  LIDE_NOTICE.txt, COPYING, lide.device-Release-40.12.tar.gz: see LICENCE.
  SHA256SUMS.txt      the SHA-256 of every file here.
      Windows:  certutil -hashfile FILE SHA256        Mac:  shasum -a 256 FILE

WHAT YOU NEED
  - The Amiga 500 or 500+ with the Base64 board and the iCESugar-Pro module.
    Kickstart 3.1 first; 2.04 and 3.2 should do the same.  A PAL machine.
  - A computer (Windows or Mac) and the USB-C lead.
    THE MODULE MUST BE OUT OF THE AMIGA WHEN IT IS ON A NORMAL USB LEAD.
    NEVER BOTH SUPPLIES AT ONCE.  The serial text can only be seen while the
    module runs in the Amiga, so only with a USB lead whose 5 V wire is cut
    (data and ground only).  Without such a lead the LEDs and the screen are
    what counts; say so in the report.
  - Micro SD cards with Amiga partitions: the ones of the earlier tests, and
    any other you have (old, new, other makers).  THE FAST CLOCK IS NEW: USE
    NO CARD WHOSE CONTENT YOU WANT TO KEEP until this file has passed.

HOW TO LOAD THE FILE (the module out of the Amiga, on USB)
  1. Plug the module into USB.  A drive named iCELink appears.
  2. Close the serial program if one is open.
  3. Copy NAME_flash.bit onto the iCELink drive:
       Windows:  drag it onto the drive in Explorer, or in a command window
                 copy NAME_flash.bit E:\\        (E: being the iCELink drive)
       Mac:      cp NAME_flash.bit /Volumes/iCELink/
     (If the drive refuses the file, use NAME_flash.bin: the same bytes.)
  4. Wait until the copy is done and the drive has come back (up to a
     minute).  If a file FAIL.TXT appears on the drive, note what it says and
     copy again.
  5. Unplug USB, put the module back into the Amiga, switch the Amiga on.
  To go back, load the 12x file of set 4.

THE LIGHTS
  green  BLINKS FOUR TIMES AFTER POWER-UP (0.6 s on, 0.6 s off; 4.7 s in
         all) AND THEN STAYS DARK.  It says that the FPGA has loaded and the
         Amiga's clock is there.  A reset of the Amiga does not start it
         again; switching off and on does.  (In the earlier sets it blinked
         for ever.)
  blue   on: the processor is out of reset.  Off during a reset.
  red    FLICKERING: THE SD CARD IS IN USE (one flash of 74 ms for each
         access; steady work shows as an even flicker).
         STEADY ON: THE PROCESSOR HAS HALTED, OR THE CLOCK SLIPPED.  That is
         a fault: note what was running, and reset or switch off and on.
         Off: the card is idle and nothing is wrong.

THE SERIAL TEXT (115,200 baud, 8 data bits, no parity, 1 stop bit; optional)
  Windows:  Device Manager, "Ports (COM & LPT)": a "USB Serial Device (COMn)".
            With PuTTY: connection type Serial, line COMn, speed 115200.
  Mac:      ls /dev/cu.usbmodem*      then      screen -L /dev/cu.usbmodemNNNN 115200
            (leave screen with Ctrl-A, then K, then Y).
  A heading, then two lines every second.  The first begins
      S t=0012 id=%s b=%s lock=1 slip=0 run=1 halt=0 ...
  b=93: revision 9, the 68030 with its MMU and the FPU.  (b=83 was set 4.)
  Good is lock=1 slip=0 run=1 halt=0 late=0 sd=1.  THE DISK'S TWO FIELDS HAVE
  A NEW MEANING IN THIS SET:
    sdc=XY  X must be 0.  (8, 4 or 2 added to X: a read failed, a write
            failed, the card did not answer in time.  A WRITE THAT FAILED AT
            THE CARD MAY SHOW NO ERROR ON THE AMIGA: look at sdc= after every
            writing test.)  Y, with the low bit of X, is the sampling moment
            the board found for the fast clock: 01 is what simulation
            expects for a card in high speed mode, 03 for a card that
            refused it.  00 with a card: no moment was found, the card is
            read at the old clock.  SEND THIS NUMBER FOR EVERY CARD.
    sp=Z    (where ab= was)  8 the fast clock is in use, 4 the card has
            switched to high speed, 2 THE FAST CLOCK WAS GIVEN UP AFTER A
            FAULT, 1 the card checks check sums; they add.  A healthy card:
            sp=D (fast, high speed, check sums) or sp=9 (fast without the
            switch).  sp=5 or sp=1: the card is read at the old clock.
            sp=7 or sp=3: a transfer went wrong at the fast clock, the board
            fell back; the data is still right.  REPORT IT WITH THE CARD.
  If something goes wrong a block from "T reason=" to "T end" follows with
  the last 64 bus cycles.  Send it.

WHAT TO EXPECT
  The processor, the FPU and the cache switch: as set 4 (xSysInfo about
  35,400 Dhrystones and 26.1 MB/s fast RAM; fpucheck 111 of 111; CPU NOCACHE
  about 41 %%).  Nothing in this set should change them by more than a few
  per cent.
  THE DISK.  Measured on the owner's A500 with the 12x file of set 4 and its
  slowest card (8 MB through the file system): about 925 KB/s written and
  1,210 KB/s read.  In simulation (Kickstart 3.1 on the whole design, 512 KB
  through the file system by dspeed, Kickstart in the ROM):
                                           written        read
      a card that answers at once, set 4:  %6s KB/s   %6s KB/s
      the same card, this set:             %6s KB/s   %6s KB/s
      a card as slow as the owner's
      slowest (see below), set 4:          %6s KB/s   %6s KB/s
%s
  (The slow card of the simulation was set from the board's own figures: it
  lets 1.0 ms pass before the first sector of a read and 0.12 ms before each
  later one, and is busy for 0.22 ms after each written sector.  These are
  the card's own times and stay the same when the clock doubles.)
  EXPECTED ON THE BOARD: READS CLEARLY FASTER THAN SET 4 ON THE SAME CARD
  (%s); WRITES A
  LITTLE FASTER (the clock for writes is the old one; the gain comes from
  the card and the Amiga working at the same time).  If reads are not
  faster, look at sdc= and sp=: the card is then read at the old clock.

THE TESTS, IN THIS ORDER.  Stop at the first point that fails and report:
which point, which card, the LEDs, the screen (colour, an alert's numbers),
the serial text if you have it.
   1. Three cold starts (off for ten seconds, on) and three resets
      (Ctrl-Amiga-Amiga) from the SD card.  Expected: Workbench or the Shell
      from the card every time; green blinks four times after power-up only;
      red flickers while it loads and is dark afterwards.
   2. In a Shell: CPU.  Then xSysInfo (or SysInfo): the processor line, the
      boards, the memory, the speed numbers.  Expected: as set 4.
   3. fpucheck: boot fpucheck/fpucheck.adf (it starts by itself), or run the
      program from the card.  Expected:
          Cases: 111 of 111 as the real 68882
          RESULT: the FPU is there and every answer is right
   4. THE DISK'S SPEED AND ITS DATA: dspeed (from dspeed/dspeed.adf, or copy
      the program to the card).  With the current directory on the card
      (cd DH0:):
          DF0:dspeed 8192
      It writes 8 MB through the file system, reads them back, compares, and
      prints two speeds and "0 long words wrong: good".  Report the three
      lines.  Then wait five seconds, reset the Amiga, start from the card
      again and
          DF0:dspeed CHECK 8192       expected: 0 long words wrong: good
          DF0:dspeed DELETE
      Run it three times.  And one common benchmark of the card's partition
      (xSysInfo's or SysInfo's drive speed).
   5. THE SAME WITH EVERY CARD YOU HAVE: points 1 and 4, and for each card
      the serial line's sdc= and sp= (or, without the serial text, dspeed's
      read speed: about the old figure means the old clock).
   6. A card pulled out and put back while the Amiga is on and idle: the
      disk is gone until the next power-up (the card is started once, when
      the FPGA loads); nothing else may happen.  Switch off and on: the disk
      is back.  No card at power-up: the Amiga starts from floppy as before.
   7. Ordinary use for 15 minutes with the card at work: copy a drawer with
      many small files to the card and back to the RAM disk and compare; play
      a module or move the mouse during a large copy (nothing may stutter).
   8. With the caches off (CPU NOCACHE): dspeed 4096, no long word wrong;
      then CPU CACHE.

WHAT TO REPORT
  - for each point: passed, or what happened;
  - for each card: maker and size, dspeed's three lines, sdc= and sp=;
  - the green LED: four blinks after power-up, dark after, dark after a reset;
  - the red LED: did it flicker with the card and stay dark otherwise.

SIMULATED, AND NOT
  Simulated with this design at 12x: the disk's own tests on a model of the
  card that has the card's timing in nanoseconds (cards in high speed mode,
  cards that refuse it, cards without the command, without check sums, cards
  that give nonsense at the fast clock, wrong bits on the lines in reads and
  in writes, slow and irregular cards, cards that fail), the released
  driver's code on it, the whole design's lists for the 68030 and the 68020
  with deliberate faults that each must be found, the two lights, and
  Kickstart 3.1 starting from the card and reading and writing through the
  file system.  The session's log (docs/LOG.md, session D2) has every list
  and its count.
  NOT SHOWN BY ANY SIMULATION: where a real card's data really changes
  against the board's clock.  The board measures that itself at every
  power-up and takes the fast clock only where it reads right with room on
  both sides; the check sums catch what goes wrong later.  That is why sdc=
  and sp= of every card are the most useful thing to send.

LICENCE
  lide.rom (inside *_flash.bit and *_flash.bin) is the ROM of lide.device, by
  Matt Harlum (LIV2) and its contributors, free software under the GNU
  General Public License, version 2 only, with ABSOLUTELY NO WARRANTY; its
  source: github.com/LIV2/lide.device, tag Release-40.12, and the archive
  lide.device-Release-40.12.tar.gz in this folder.  Pass COPYING,
  LIDE_NOTICE.txt and the archive on with any of those files.
  No licence is stated for this project's own parts for now: the testing is
  private.''' % (day, commit, netc, NAME, ident, b, seed, worst, 11.75 - float(worst), len(ws), meet, max(ws) if ws else 0,
               '{:,}'.format(cells), 24288 - cells, ident, b,
               V['fast_before'][0], V['fast_before'][1], V['fast_after'][0], V['fast_after'][1],
               V['slow_before'][0], V['slow_before'][1], SLOWROW, SLOWGAIN))
