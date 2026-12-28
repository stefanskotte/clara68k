#!/usr/bin/env python3
"""readme.py DEST COMMIT DAY speeds...: the README.txt of the hand-over folder of the one design with everything
at four fixed speeds (session B1), written to standard output by syn/all/deliver.sh.  The ids, the placements and
the ratios are read from each speed's result.txt and seeds.txt in DEST; the figures of the simulation and of the
board (28 December 2026) are in the tables below."""
import os, re, sys
dest, commit, day = sys.argv[1:4]
speeds = [int(s) for s in sys.argv[4:]]
NAME = {12: 'carol68k_030_fpu_rise', 16: 'carol68k_030_fpu_16x_rise', 20: 'carol68k_030_fpu_20x_rise', 22: 'carol68k_030_fpu_22x_rise'}
MHZ = {12: '85.1', 16: '113.5', 20: '141.9', 22: '156.1'}
NS = {12: '11.75', 16: '8.81', 20: '7.05', 22: '6.41'}
HOLD = {12: 1023, 16: 1364, 20: 1705, 22: 1876}
CARD = {12: '21.3', 16: '14.2', 20: '17.7', 22: '19.5'}
# the board, 28 December 2026 (the owner's A500, Kickstart 3.1): the files before this folder's, by speed
DHRY = {12: '35,405', 16: '46,995', 20: '59,058', 22: '64,811'}
FAST = {12: '26.1', 16: '34.0', 20: '42.7', 22: '46.8'}
# simulation, Kickstart 3.1 on the whole design from the card (tb/ide/speed.sh): KB/s written and read; filled in by
# the session from its own runs (None: not run at that speed)
SIM = {}
for l in open(os.path.join(os.path.dirname(os.path.abspath(__file__)), 'simdisk.txt')):
    f = l.split()
    if len(f) == 3 and f[0].isdigit(): SIM[int(f[0])] = (f[1], f[2])
def txt(s, f):
    try: return open(os.path.join(dest, '%dx' % s, f)).read()
    except OSError: return ''
def ident(s):
    m = re.search(r'id=(\w+) b=(\w+)', txt(s, 'result.txt')); return m.groups() if m else ('?', '?')
def placed(s):
    r = txt(s, 'result.txt')
    if s == 12:
        m = re.search(r'^seed (\d+)\nworst ([0-9.]+) ns', r, re.M)
        return 'seed %s: worst path %s ns of 11.75 ns: MEETS the clock, %.2f ns to spare' % (m.group(1), m.group(2), 11.75 - float(m.group(2))) if m else '?'
    m = re.search(r'^used: seed (\d+), system clock ([0-9.]+) ns of ([0-9.]+), ratio ([0-9.]+)', r, re.M)
    return 'seed %s: worst path %s ns of %s ns: ratio %s (above 1: OUTSIDE the tool\'s timing)' % m.groups() if m else '?'
def cells(s):
    m = re.search(r'cells (\d+)', txt(s, 'result.txt') + txt(s, 'seeds.txt')); return m.group(1) if m else '?'
def nseeds(s):
    t = txt(s, 'seeds.txt')
    if s == 12: return len(re.findall(r'^seed \d+:', t, re.M)), len([1 for w in re.findall(r'^seed \d+:.*?IO_IN ([0-9.]+) ns', t, re.M) if float(w) <= 11.75])
    r = [float(x) for x in re.findall(r'^seed \d+: system clock [0-9.]+ ns of [0-9.]+, ratio ([0-9.]+)', t, re.M)]
    return len(r), (min(r), max(r)) if r else (0, 0)
p = print
p('''Carol68k 030, set 4: ONE DESIGN WITH EVERYTHING, AT FOUR FIXED SPEEDS
(%s; this folder was written from commit %s; each file's result.txt names
the commit its netlist was made from: the design's source is the same in all)
Carol68k: a clean-room 68020/68030 core for the Amiga.

RESULT: not run yet.  NO FILE OF THIS FOLDER HAS RUN ON ANY BOARD.

WHAT THIS IS
  The 68030 with its MMU, the 68882 FPU and the IDE disk on the module's SD
  card, for the Base64 board in an Amiga 500 or 500+ (PAL), with everything
  that is finished, in one design:
    - the faster core of set 3 and its cache switch (CACR switches the caches);
    - the faster disk: the board holds a read of the disk's status while the
      disk is busy, so the driver no longer sleeps once for every block.  NEW
      ON A BOARD IN THIS SET;
    - the disk light: the red LED flickers while the SD card is used.  NEW ON
      A BOARD IN THIS SET;
    - at 16x, 20x and 22x: the test speeds of 27 December, now with all of
      the above.
  The speed is a property of the file that is loaded.  Nothing is stored in
  the module besides the file.

THE FILES''' % (day, commit))
for s in speeds:
    i, b = ident(s)
    p('  %2dx/  %-28s %s MHz (%s ns)   id=%s b=%s' % (s, NAME[s], MHZ[s], NS[s], i, b))
    p('        %s' % placed(s))
    n, r = nseeds(s)
    if s == 12: p('        %d placements were made, %d of them meet 11.75 ns; the file is the one with the shortest worst path.' % (n, r))
    else: p('        %d placements were made, ratios %.3f to %.3f; the file is the one with the lowest ratio.' % (n, r[0], r[1]))
p('''
  12x IS INSIDE THE DESIGN RULE: the place and route tool says every path is
  fast enough, with margin.  Use it for everything that is not a speed test.
  16x, 20x AND 22x ARE OUTSIDE THE DESIGN RULE, by the owner's decision ("here
  we will not abide by design rules, but rather test if it works outside
  spec"): the tool says the processor's own logic needs more time than the
  clock gives (the ratio above; 1.00 would meet it).  Files of these speeds
  ran on the owner's board on 28 December without a fault (below).  A file
  that does not work shows wrong results, a crash, a halt (red LED steady) or
  no start.  It cannot damage anything.  What is NOT stretched at any speed:
  the SDRAM is driven inside its data sheet, the 68000 bus keeps its times in
  nanoseconds, the SD card and the flash keep theirs.

  In each speed's folder:
    NAME.bit          the bitstream alone (the disk's ROM is then missing: the
                      Amiga starts, the SD card disk is not there)
    NAME_flash.bit    THE FILE TO LOAD: the bitstream with lide.rom behind it
                      at $100000, for the disk.  NAME_flash.bin: the same bytes.
    id.txt            what the synthesis built, read from its own log
    result.txt        the placement that was packed: seed, worst path, cells,
                      the SHA-256 of the two files
    seeds.txt         every placement that was made, with its worst path
    paths.txt         (16x, 20x, 22x) the pins and clock crossings of the
                      placement, checked against their real limits
  fpucheck/           this project's FPU check: a floppy image that starts by
                      itself (fpucheck.adf), and the program alone
  dspeed/             this project's disk speed program: a floppy image with
                      the program on it (dspeed.adf), and the program alone
  LIDE_NOTICE.txt, COPYING, lide.device-Release-40.12.tar.gz: see LICENCE.
  SHA256SUMS.txt      the SHA-256 of every file here.
      Windows:  certutil -hashfile FILE SHA256        Mac:  shasum -a 256 FILE

WHAT YOU NEED
  - The Amiga 500 or 500+ with the Base64 board and the iCESugar-Pro module.
    Kickstart 3.1 first; 2.04 and 3.2 should do the same.  (Kickstart 1.3
    has no CPU command and was not tried with this disk.)  A PAL machine:
    the settings are made for PAL's clock.
  - A computer (Windows or Mac) and the USB-C lead.
    THE MODULE MUST BE OUT OF THE AMIGA WHEN IT IS ON A NORMAL USB LEAD.
    NEVER BOTH SUPPLIES AT ONCE.  The serial text can only be seen while the
    module runs in the Amiga, so only with a USB lead whose 5 V wire is cut
    (data and ground only).  Without such a lead the LEDs and the screen are
    what counts; say so in the report.
  - A micro SD card with Amiga partitions (the one of the earlier tests).
    AT 16x, 20x AND 22x A WRITE MAY GO WRONG: USE NO CARD AND NO DISK WHOSE
    CONTENT YOU WANT TO KEEP.
  - At 16x and above the module gets warmer than at 12x.  If anything gets
    hot to the touch, switch off and say so.

HOW TO LOAD A FILE (the module out of the Amiga, on USB)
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

THE ORDER
  1. 12x first, with every point of "THE TESTS" below.  It is the file that
     counts: it replaces the 12x file of set 3.
  2. Then 16x, then 20x, then 22x, each with points 1 to 6.  If a speed
     fails, note where, and still try the next one once: the placements
     differ, and a higher speed's file can be the luckier one.
  To go back, load the 12x file.

THE LIGHTS
  green  blinks slowly: the Amiga's clock is there (and, at 16x and above,
         the PLL has locked).
  blue   on: the processor is out of reset.  Off during a reset.
  red    FLICKERING: THE SD CARD IS IN USE.  Each access gives one flash of
         74 ms; steady work on the card shows as an even flicker (on and off
         about seven times a second).  This is normal and new in this set.
         STEADY ON: THE PROCESSOR HAS HALTED, OR THE CLOCK SLIPPED.  That is
         a fault: note what was running, and reset or switch off and on.
         Off: the card is idle and nothing is wrong.
  The flicker has the same length at every speed (it is counted in the
  Amiga's clock).

THE SERIAL TEXT (115,200 baud, 8 data bits, no parity, 1 stop bit; optional)
  Windows:  Device Manager, "Ports (COM & LPT)": a "USB Serial Device (COMn)".
            With PuTTY: connection type Serial, line COMn, speed 115200.
  Mac:      ls /dev/cu.usbmodem*      then      screen -L /dev/cu.usbmodemNNNN 115200
            (leave screen with Ctrl-A, then K, then Y).
  A heading, then two lines every second.  The first begins
      S t=0012 id=.... b=83 lock=1 slip=0 run=1 halt=0 ...
  b=83 in all four files: revision 8, the 68030 with its MMU and the FPU.  The
  id says the speed:''')
for s in speeds: p('      %2dx   id=%s' % (s, ident(s)[0]))
p('''  Good is lock=1 slip=0 run=1 halt=0 late=0 sd=1, and sdc=00.  If something
  goes wrong a block from "T reason=" to "T end" follows with the last 64 bus
  cycles.  Send it.
  (Earlier files said b=63: set 3.  b=73 was used twice, for the 12x file with
  the faster disk, which was never handed over, and for the test speeds of 27
  December, which had neither the faster disk nor the cache switch.)

HOW THE CACHES ARE SWITCHED
  Nothing has to be set.  After power-up and after every reset both caches
  are on.  They obey CACR, the processor's own cache register, from the first
  time a program writes it; Kickstart 2.04 and later do so early in their
  start.  In a Shell of Workbench 2.04 or later (the command is C:CPU):
      CPU                 prints the processor and the state of the caches
      CPU NOCACHE         both caches off          CPU CACHE         both on
      CPU NOINSTCACHE     the instruction cache off    CPU INSTCACHE   on
      CPU NODATACACHE     the data cache off           CPU DATACACHE   on
  The data cache alone can be switched once SetPatch has run (a normal
  Workbench start); without SetPatch type CPU DATACACHE once first, or use
  CPU NOCACHE.  A reset switches both caches on again.  Kickstart 1.3 never
  writes CACR: the caches stay on.
  What "off" costs (measured on the board with set 3, 12x, xSysInfo): data
  cache off 66 %% of the speed, instruction cache off 57 %%, both off 41 %%.
  The same shares are expected at every speed.

WHAT TO EXPECT
  The processor (xSysInfo 0.12, started from the SD card under Workbench;
  the figures of 28 December on the owner's A500, Kickstart 3.1, with the
  files before this set's: nothing in this set should change them by more
  than a few per cent):
              Dhrystones   fast RAM MB/s''')
for s in speeds: p('      %2dx     %7s        %s' % (s, DHRY[s], FAST[s]))
p('''  The FPU: fpucheck says 111 of 111 at every speed.
  The disk.  THIS IS WHAT IS NEW.  Until now the SD card gave 523 to 561 KB/s
  written and 599 to 619 KB/s read through the file system, the same at every
  speed.  In simulation (Kickstart 3.1 on the whole design, a card that
  answers at once, 512 KB through the file system, Kickstart in the ROM):''')
p('      set 3 and before (12x):   800 KB/s written,   825 KB/s read')
for s in speeds:
    if s in SIM: p('      this set, %2dx:          %6s KB/s written, %6s KB/s read' % (s, SIM[s][0], SIM[s][1]))
p('''  A real card adds its own busy time, most of all when writing.  Expected on
  the board: ABOUT TWICE THE OLD FIGURES ON THE SAME CARD, reads more than
  writes.  If writes stay near the old figure while reads double, the card's
  own busy time is the limit: report both.  At 16x, 20x and 22x the card's
  clock is a little slower than at 12x (the card is clocked at a whole
  fraction of the system clock:''')
p('  ' + ', '.join('%s MHz at %dx' % (CARD[s], s) for s in speeds) + '), so the disk')
p('''  is NOT faster at the higher speeds, and at 16x it is the slowest.  That is
  expected and no fault.
  The held read of the status lasts at most 12 microseconds at every speed
  (%s clocks).  It adds at
  most that much to the wait of an interrupt during disk work: sound and the
  mouse must stay smooth while the card works.

THE TESTS, IN THIS ORDER.  Stop a speed at the first point that fails and
report: which file, which point, the LEDs, the screen (colour, an alert's
numbers), the serial text if you have it.
   1. Three cold starts (off for ten seconds, on) and three resets
      (Ctrl-Amiga-Amiga) from the SD card.  Expected: Workbench or the Shell
      from the card every time, the red LED flickering while it loads and
      dark afterwards.
   2. In a Shell: CPU.  Then xSysInfo (or SysInfo): the processor line, the
      boards, the memory, the speed numbers.  Expected: the table above.
   3. fpucheck: boot fpucheck/fpucheck.adf (it starts by itself), or run the
      program from the card.  Expected:
          Cases: 111 of 111 as the real 68882
          RESULT: the FPU is there and every answer is right
   4. THE DISK'S SPEED: dspeed (from dspeed/dspeed.adf, or copy the program to
      the card).  With the current directory on the card (cd DH0:):
          DF0:dspeed 4096
      It writes 4 MB through the file system, reads them back, compares, and
      prints two speeds and "0 long words wrong: good".  Report the three
      lines.  Watch the red LED: an even flicker during the whole run.
      Then wait five seconds, reset the Amiga, start from the card again and
          DF0:dspeed CHECK 4096       expected: 0 long words wrong: good
          DF0:dspeed DELETE
      And one common benchmark of the card's partition (xSysInfo's or
      SysInfo's drive speed), for comparison with the old 843 KB/s (xSysInfo).
   5. The cache switch (12x: all of it; the higher speeds: a and b):
      a. CPU NOCACHE, the benchmark (about 41 %% of point 2), CPU CACHE, the
         benchmark again (as point 2);
      b. dspeed 4096 with the caches off (CPU NOCACHE first): no long word
         wrong; then CPU CACHE;
      c. CPU NODATACACHE, benchmark (about 66 %%), CPU DATACACHE;
         CPU NOINSTCACHE, benchmark (about 57 %%), CPU INSTCACHE;
      d. with the caches off, reset: Workbench comes up at full speed.
   6. Ordinary use for 15 minutes with the card at work: copy a drawer with
      many small files to the card and back to the RAM disk and compare; play a
      module or move the mouse during a large copy (nothing may stutter).
      At 16x and above also: a memory test or a benchmark in a loop.
   7. (12x only, if there is time) the open point of set 3: writing 4,096 KB
      to RAM: took 8.8 to 9.1 s with set 3 and 6.8 s with set 2.  Time the
      same command with this file and report the seconds.

WHAT TO REPORT, FOR EACH SPEED
  - the file, and for each point: passed, or what happened;
  - the benchmark numbers, dspeed's three lines, what CPU printed;
  - the red LED: did it flicker with the card and stay dark otherwise;
  - the serial line's sdc= at the end, if you have the serial text;
  - at 16x and above: how warm the module got.

SIMULATED, AND NOT
  Simulated with this design: at 12x the whole design's regression with the
  model of the Amiga's bus (every bus time checked in nanoseconds) and of the
  SDRAM (the data sheet's limits in nanoseconds), the cache switch's own
  tests, the disk and its driver's code with a model of the card, the disk
  light, and Kickstart 3.1 starting from the card and reading and writing
  through the file system; at 16x, 20x and 22x the whole design's list of
  that speed, and at one of them Kickstart 3.1 from the card as at 12x.  The
  session's log (docs/LOG.md, session B1) has every list and its count.
  A simulation runs the logic at any speed: IT CANNOT SAY WHETHER THE REAL
  CHIP IS FAST ENOUGH at 16x, 20x and 22x.  The board says that.  A real
  card's busy times are not known either: the disk figures above are for a
  card that answers at once.

LICENCE
  lide.rom (inside every *_flash.bit and *_flash.bin) is the ROM of
  lide.device, by Matt Harlum (LIV2) and its contributors, free software
  under the GNU General Public License, version 2 only, with ABSOLUTELY NO
  WARRANTY; its source: github.com/LIV2/lide.device, tag Release-40.12, and
  the archive lide.device-Release-40.12.tar.gz in this folder.  Pass COPYING,
  LIDE_NOTICE.txt and the archive on with any of those files.
  No licence is stated for this project's own parts for now: the testing is
  private.''' % ', '.join('%d at %dx' % (HOLD[s], s) for s in speeds))
