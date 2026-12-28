#!/usr/bin/env python3
"""readme.py DEST TABLE COMMIT DAY names...: the README.txt of the hand-over folder of the test speeds (session
F1), written to standard output by syn/fast/deliver.sh.  TABLE has two lines for each file: what
syn/fast/idcheck.py says it is and the placement that was packed."""
import os, re, sys
dest, table, commit, day = sys.argv[1:5]
names = sys.argv[5:]
speeds = [s for s in (16, 20, 22) if any('_%dx_' % s in n for n in names)]
MHZ = {16: '113.5', 20: '141.9', 22: '156.1'}
NS = {16: '8.81', 20: '7.05', 22: '6.41'}
PASS = {16: 10.6, 20: 8.5, 22: 7.7}      # a pass over 32 MB: 14.2 s at 12x on the board, by the clock
def have(n): return n in names
def ratio(n):
    try: return re.search(r'ratio ([0-9.]+)', open(os.path.join(dest, n, 'result.txt')).read()).group(1)
    except (OSError, AttributeError): return '?'
def ident(n):
    try: return re.search(r'id=(\w+) b=(\w+)', open(os.path.join(dest, n, 'result.txt')).read()).groups()
    except (OSError, AttributeError): return ('?', '?')
p = print
p('''Carol68k at 16x, 20x and 22x of the Amiga's clock: TEST FILES OUTSIDE THE DESIGN RULE
(%s; the design's source is commit %s)
Carol68k: a clean-room 68020/68030 core for the Amiga.

RESULT: not run yet.  NO FILE HERE HAS RUN ON ANY BOARD.

WHAT THIS IS
  The 12x design (85.1 MHz) with its system clock at
      16x = 113.5 MHz,   20x = 141.9 MHz,   22x = 156.1 MHz,
  made inside the FPGA by a PLL from the board's 12x clock.  It is an
  overclocking test.  The place and route tool says that the processor's own
  logic needs more time than these clocks give: each file states the ratio
  (worst path divided by the clock's period; 1.00 would meet it).  Whether a
  file works is for the board to say.  A file that does not work shows wrong
  results, a crash, a halt (red LED) or no start.  It cannot damage anything.
  What is NOT stretched: the SDRAM is driven inside its data sheet at every
  speed, the 68000 bus keeps its times in nanoseconds, the SD card and the
  flash keep theirs.
  Test 16x first, then 20x, then 22x.  The files at 12x are not changed.

THE FILES''' % (day, commit))
for l in open(table): p(l.rstrip('\n'))
p('''
  In each file's folder: NAME.bit; for a processor file also NAME_flash.bit
  and NAME_flash.bin (the same bytes: the bitstream with lide.rom behind it
  at $100000, for the IDE disk); result.txt, seeds.txt (every placement that
  was tried) and paths.txt (the pins and clock crossings of the placement
  that was packed, checked against their real limits).
  back_to_12x/   the 12x file that ran on the owner's board on 26 December
                 (carol68k_030_fpu_rise.bit and its flash image), unchanged.
  fpucheck/      this project's FPU check: a floppy image that starts by
                 itself, and the program alone.
  LIDE_NOTICE.txt, COPYING, lide.device-Release-40.12.tar.gz: see LICENCE.
  SHA256SUMS.txt  the SHA-256 of every file here.
      Windows:  certutil -hashfile FILE SHA256        Mac:  shasum -a 256 FILE

  Names: fast_sdram_NNx_EDGE is the memory test of speed NN; carol68k_030_fpu_
  NNx_EDGE is the whole design (68030 with MMU, 68882 FPU, IDE disk) at speed
  NN.  EDGE is where the SDRAM's read data are taken: "rise" or "late".  A
  name that ends in _e or _l is a neighbour of the bus timing (below).

WHAT YOU NEED
  - The Amiga 500 or 500+ with the Base64 board and the iCESugar-Pro module,
    in which the 12x file carol68k_030_fpu_rise runs.  Kickstart 3.1 first.
    A PAL machine: the files' settings are made for PAL's clock (7.09 MHz).
  - A computer (Windows or Mac) and the USB-C lead.
    THE MODULE MUST BE OUT OF THE AMIGA WHEN IT IS ON A NORMAL USB LEAD.
    NEVER BOTH SUPPLIES AT ONCE.  The serial text can only be seen while the
    module runs in the Amiga, so only with a USB lead whose 5 V wire is cut
    (data and ground only).  Without such a lead the LEDs and the screen are
    what counts; say so in the report.
  - A spare micro SD card and spare floppies or floppy images: AT THESE
    SPEEDS A WRITE MAY GO WRONG.  USE NO CARD AND NO DISK WHOSE CONTENT YOU
    WANT TO KEEP.
  - The module gets warmer than at 12x.  If anything gets hot to the touch,
    switch off and say so.

HOW TO LOAD A FILE (the module out of the Amiga, on USB)
  1. Plug the module into USB.  A drive named iCELink appears.
  2. Close the serial program if one is open.
  3. Copy the file onto the iCELink drive:
       Windows:  drag it onto the drive in Explorer, or in a command window
                 copy NAME.bit E:\\        (E: being the iCELink drive)
       Mac:      cp NAME.bit /Volumes/iCELink/
  4. Wait until the copy is done and the drive has come back (up to a
     minute).  If a file FAIL.TXT appears on the drive, note what it says and
     copy again.
  5. Unplug USB, put the module back into the Amiga, switch the Amiga on.
  For the IDE disk load NAME_flash.bit instead (if the drive refuses it,
  NAME_flash.bin): it is the same bitstream with the disk's ROM behind it.

THE SERIAL TEXT (115,200 baud, 8 data bits, no parity, 1 stop bit)
  Windows:  Device Manager, "Ports (COM & LPT)": a "USB Serial Device (COMn)".
            With PuTTY: connection type Serial, line COMn, speed 115200.
  Mac:      ls /dev/cu.usbmodem*      then      screen -L /dev/cu.usbmodemNNNN 115200
            (leave screen with Ctrl-A, then K, then Y).

FOR EACH SPEED, IN THIS ORDER: FIRST THE MEMORY TEST, THEN THE PROCESSOR FILE

STEP 1.  THE MEMORY TEST  fast_sdram_NNx_rise  (and fast_sdram_NNx_late)
  It tests the PLL, the SDRAM at this speed and the edge at which its data
  are read, without the Amiga's bus (the bus switches are off; the Amiga's
  screen shows nothing useful; the Amiga must be ON, because the clock comes
  from it).  A small 68020 system inside the FPGA runs the test program, so
  at these speeds a failure can also be the processor's and not the memory's:
  that is why both edges are tried and compared.
  LEDs:
    blue   changes a few times a second: the test program is running.
           If no LED ever changes: the PLL did not lock or the processor did
           not start.  Check that the Amiga is on; load the file again.
    green  changes at the end of every pass over all 32 MB:''')
for s in speeds: p('             %dx: about every %.1f seconds' % (s, PASS[s]))
p('''    red    comes on at the first error and stays on (also if the processor
           inside the test has halted).
  Serial: a heading with the file's name, then for every pass
      pass 1 (fast_sdram_16x_rise): ok, all passes: errors 0, wrong bits 00000000, time 10.6 s
  and a line "ERROR test ... address ... expected ... read ... read again ..."
  for each of the first 16 errors.
  Do: 10 minutes from cold, then 10 minutes more when the machine is warm.
  Then the same with fast_sdram_NNx_late.
  Result:
    - rise passes (green keeps changing, red stays off): use the processor
      file ..._NNx_rise.  This is what we expect.
    - only late passes: use ..._NNx_late.
    - both pass: use rise.
    - neither passes: report the LEDs and the serial text of both, and do not
      go on with this speed.  If the errors' "wrong bits" are a few bits and
      "read again" gives the right value, it is the read edge; if the test
      stops or prints nonsense, it is more likely the processor in the test.

STEP 2.  THE PROCESSOR FILE  carol68k_030_fpu_NNx_rise  (or _late, by step 1)
  LEDs, as at 12x:
    green  blinks four times after power-up (the Amiga's clock is there and
           the PLL has locked), then stays dark.
    blue   on: the processor is out of reset.  Off during a reset.
    red    off.  On: the processor has halted, or the clock slipped.
  Serial, as at 12x: a heading, then two lines every second.  The first
  begins   S t=0012 id=.... b=73 lock=1 slip=0 run=1 halt=0 ...
  The id and b of each file:''')
for n in names:
    if n.startswith('carol68k'):
        i, b = ident(n); p('      %-30s id=%s b=%s   ratio %s' % (n, i, b, ratio(n)))
p('''  (b=73: the build of the test speeds with the IDE board, the 68030 with its
  MMU and the FPU.  The 12x file says id=13E4 b=63.)
  Good is lock=1 slip=0 run=1 halt=0 late=0 sd=1.
  If something goes wrong a block from "T reason=" to "T end" follows with
  the last 64 bus cycles.  Send it.

  THE TESTS, IN THIS ORDER.  Stop at the first that fails and report: which
  file, which point, the LEDs, the screen (colour, an alert's numbers), the
  serial text if you have it.
   1. Ten cold starts (off for ten seconds, on) and ten resets
      (Ctrl-Amiga-Amiga), no floppy, no card.  Expected: Kickstart's "insert
      disk" picture every time.
   2. Workbench 3.1 from floppy.  xSysInfo (or SysInfo): the processor line,
      the boards, the memory, and the speed numbers.  For comparison at 12x on
      this board class: a 68020 build gave 32,946 Dhrystones in xSysInfo.
      Expected here, if the file works: about NN/12 of the 12x figures.
   3. A memory test under AmigaOS over the fast RAM (for example xSysInfo's
      memory speed lines, or a memory test program of your choice), 5 minutes.
   4. fpucheck: boot fpucheck/fpucheck.adf (it starts by itself).  Expected:
          Cases: 111 of 111 as the real 68882
          RESULT: the FPU is there and every answer is right
          END
      Send fpucheck.txt from the floppy, or a photo.
   5. The IDE disk (the _flash file, a SPARE card with Amiga partitions):
      a. boot from the card: three cold starts, three resets;
      b. copy a file of some megabytes onto the card, reset, copy it back and
         compare with the original (for example with a check sum program, or
         "copy" and then a byte compare tool); do it three times;
      c. copy and delete a drawer with many small files;
      d. the serial line's sdc= must still begin with 0.
   6. Leave Workbench running with a program that works the processor (a
      module player, a benchmark in a loop) for 15 minutes.
  A speed counts as working when all six points pass.  Then go to the next
  speed, with its memory test first.

IF A PROCESSOR FILE DOES NOT START, OR SHOWS BUS ERRORS AT ONCE
  The memory test of that speed passed, so the clock and the SDRAM are fine.
  Two things remain: the processor's own logic is too slow at this speed
  (nothing to be done: report it), or the 68000 bus timing sits a little off.
  For the second there are neighbours of each file, if they are in this
  folder: NAME_l (the bus edges one step later) first, then NAME_e (earlier).
  Run point 1 with each and report what each did.

HOW TO GO BACK TO 12x
  Load back_to_12x/carol68k_030_fpu_rise.bit (or its _flash.bit for the
  disk) exactly as any other file.  Nothing else is kept in the module: the
  speed is a property of the file that is loaded.

WHAT TO REPORT, FOR EACH SPEED
  - the memory test: rise and late, each: minutes run, green changing or not,
    red or not, the serial lines if you have them;
  - which processor file was used, and for each of the six points: passed or
    what happened;
  - the benchmark numbers;
  - how warm the module got.

SIMULATED, AND NOT
  Simulated at each of the three speeds: the whole design with a model of
  the Amiga's bus that checks every bus time in nanoseconds, a model of the
  SDRAM that checks the data sheet's limits in nanoseconds, the FPU's test
  ROM, the 68030's translation, lide.rom's own loader and drive routines with
  a model of the card, and the memory test file itself.  A simulation runs
  the logic at any speed: IT CANNOT SAY WHETHER THE REAL CHIP IS FAST ENOUGH.
  That is what this test is for.

LICENCE
  lide.rom (inside every *_flash.bit and *_flash.bin) is the ROM of
  lide.device, by Matt Harlum (LIV2) and its contributors, free software
  under the GNU General Public License, version 2 only, with ABSOLUTELY NO
  WARRANTY; its source: github.com/LIV2/lide.device, tag Release-40.12, and
  the archive lide.device-Release-40.12.tar.gz in this folder.  Pass COPYING,
  LIDE_NOTICE.txt and the archive on with any of those files.
  No licence is stated for this project's own parts for now: the testing is
  private.''')
