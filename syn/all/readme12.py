#!/usr/bin/env python3
"""readme12.py DEST COMMIT DAY speeds...: the README.txt of a hand-over folder with files of revision 12 of the debug
line (b=C3) at one or more speeds (session S4, 29 December 2026), written to standard output by syn/all/deliver.sh
with README=syn/all/readme12.py IDB=C3.  Revision 12 is revision 11 with the SD card in its own mode: four data
lines, a check sum on each, the read stream kept open with sectors read ahead.  The text is syn/all/readme11.py's
(session T2) with what is new.  The ids, placements and cells are read from each speed's result.txt and seeds.txt
in DEST."""
import os, re, sys
dest, commit, day = sys.argv[1:4]
speeds = [int(s) for s in sys.argv[4:]]
NAME = {12: 'carol68k_030_fpu_rise', 16: 'carol68k_030_fpu_16x_rise', 20: 'carol68k_030_fpu_20x_rise', 22: 'carol68k_030_fpu_22x_rise'}
MHZ = {12: '85.1', 16: '113.5', 20: '141.9', 22: '156.1'}
NS = {12: '11.75', 16: '8.81', 20: '7.05', 22: '6.41'}
SLOW = {12: '21.3', 16: '14.2', 20: '17.7', 22: '19.5'}      # the card's clocks, MHz: system clock / 4 (12x) or / 8
FASTC = {12: '42.6', 16: '28.4', 20: '35.5', 22: '39.0'}     # and twice that
DHRY = {12: '35,405', 16: '46,995', 20: '59,058', 22: '64,981'}
RAM = {12: '26.1', 16: '34.0', 20: '42.7', 22: '46.8'}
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
def nseeds(s): return len(re.findall(r'^seed \d+:', txt(s, 'seeds.txt'), re.M))
bs = sorted(set(ident(s)[1] for s in speeds))
if bs != ['C3']: sys.exit('readme12.py: the files are not all b=C3: %s' % bs)
B = bs[0]; ONE = True
def chosen(s):
    m = re.search(r'^chosen by: (.*)$', txt(s, 'result.txt'), re.M); return m.group(1) if m else 'the lowest ratio'
fast = [s for s in speeds if s != 12]
p = print
p('Carol68k 030, THE SD CARD WITH FOUR DATA LINES (revision 12)')
p('''(%s; this folder was written from commit %s; each file's result.txt names
the commit its netlist was made from)
Carol68k: a clean-room 68020/68030 core for the Amiga.

RESULT: not run yet.  NO FILE OF THIS FOLDER HAS RUN ON ANY BOARD.
READY_*.txt beside this file says which checks had passed in simulation when
each file was put here, which were still running and which had not started.

WHAT THIS IS
  The 68030 with its MMU, the 68882 FPU and the IDE disk on the module's SD
  card, for the Base64 board in an Amiga 500 or 500+ (PAL): the design of set
  4 (the cache switch, the disk light, the held read of the disk's status)
  with''' % (day, commit))
p('''    - THE DISK'S SECOND FORM (revision 9, which runs at 12x on the owner's
      board since 28 December as set 5): the card is clocked twice as fast
      wherever a search at its start finds a point at which its bits can be
      taken, for reads AND for writes; every command and every block carries
      a check sum, and a block that arrives or is written wrong is moved
      again; if the fast clock gives wrong bits the disk goes back to the
      slow clock by itself.''')
p('''    - THE FASTER CHIP RAM and THE MUFORCE REPAIR (revision 10, set 7, which
      runs at 12x on the owner's board since 29 December).
    - THE INSTRUCTION SIDE REARRANGED FOR TIME (revision 11; nothing it does
      changed).
    - NEW IN THIS SET, NEVER ON A BOARD: THE SD CARD IN ITS OWN MODE WITH
      FOUR DATA LINES (revision 12).  Until now the card was run in SPI mode:
      one line each way.  Now the board starts the card in the SD mode
      proper: commands on the command line, data on four lines at once, at
      the same clocks as before.  Every command and every answer carries a
      check sum, and every block one check sum FOR EACH OF THE FOUR LINES.
      The board searches the moment at which the card's bits can be taken,
      for each card, as before.  A read no longer ends with the command: the
      stream stays open and up to eight sectors are read ahead, so that the
      next read that follows on has its data at once.  Anything else (a
      write, a read elsewhere) closes the stream first, and nothing read
      ahead is ever given out after a write.
      THE DISK AS THE AMIGA SEES IT HAS NOT CHANGED: the same board, the same
      lide.device, the same registers, errors and light.
      IF SOMETHING DOES NOT WORK THE BOARD GOES BACK BY ITSELF, step by step:
        a block that fails at the fast clock is moved once more; if it fails
        again the fast clock is given up (until the next power-up or reset);
        a block that fails at the slow clock with four lines: the card is
        switched to ONE data line and stays there;
        a card that does not start in its own mode at all (also: a card that
        an older file left in SPI mode and that has had power ever since) is
        run in SPI mode, as all sets before this one did.
      Only when all of that fails does the Amiga see an error.  The serial
      text says which step a card is on (sdc= and sp= below): REPORT IT FOR
      EVERY CARD.
      A written block counts as written only when the card has taken it,
      its check sums were right and the card is no longer busy.
      HOW MUCH FASTER IT IS DEPENDS ON THE CARD AND IS NOT KNOWN: a card
      pauses between sectors and before a stream, and how long these cards
      pause in this mode has not been measured.  In simulation, with a card
      that never pauses, a transfer is 3.7 times as fast; with pauses of
      120 us between sectors and 1 ms before a stream, reads are about 1.5
      times as fast and writes hardly faster.''')
p('''  The speed is a property of the file that is loaded.  Nothing is stored in
  the module besides the file.

THE FILES''')
for s in speeds:
    i, b = ident(s)
    p('  %2dx/  %-28s %s MHz (%s ns)   id=%s b=%s' % (s, NAME[s], MHZ[s], NS[s], i, b))
    p('        %s' % placed(s))
    p('        placements made when this was written: %d (seeds.txt).' % nseeds(s))
    if s != 12: p('        chosen by: %s.' % chosen(s))
    p('        the card\'s clock: %s MHz, and %s MHz where the search allows it; four data lines.' % (SLOW[s], FASTC[s]))
if 12 in speeds: p('''
  12x IS INSIDE THE DESIGN RULE: the place and route tool says every path is
  fast enough.  Use it for everything that is not a speed test.''')
if fast: p('''
  %s OUTSIDE THE DESIGN RULE, by the owner's decision ("here we will not
  abide by design rules, but rather test if it works outside spec"): the tool
  says the processor's own logic needs more time than the clock gives (the
  ratio above; 1.00 would meet it).  22x files with ratios of 1.641 and 1.690
  run on the owner's board; one with 1.667 did not: the ratio alone does not
  say it.  Since then a 22x placement is chosen by the two registers that
  were late in the file that failed (seeds.txt shows them for each
  placement: i_ack and x_ireq), and only then by the ratio.
  A file that does not work shows wrong results, a crash, a halt (red LED
  steady) or no start.  It cannot damage anything.  What is
  NOT stretched: the SDRAM is driven inside its data sheet, the 68000 bus
  keeps its times in nanoseconds, the SD card stays below 25 MHz at its slow
  clock and below 42.6 MHz at its fast one, the flash keeps its clock.''' % (' AND '.join('%dx' % s for s in fast) + (' IS' if len(fast) == 1 else ' ARE')))
p('''
  In each speed's folder:
    NAME.bit          the bitstream alone (the disk's ROM is then missing: the
                      Amiga starts, the SD card disk is not there)
    NAME_flash.bit    THE FILE TO LOAD: the bitstream with lide.rom behind it
                      at $100000, for the disk.  NAME_flash.bin: the same bytes.
    id.txt            what the synthesis built, read from its own log
    result.txt        the placement that was packed: seed, worst path, cells,
                      the SHA-256 of the two files
    seeds.txt         every placement that was rated, with its worst path
    paths.txt         (test speeds) the pins and clock crossings of the
                      placement, checked against their real limits
  fpucheck/           this project's FPU check: a floppy image that starts by
                      itself (fpucheck.adf), and the program alone
  dspeed/             this project's disk speed program: a floppy image with
                      the program on it (dspeed.adf), and the program alone
  LIDE_NOTICE.txt, COPYING, lide.device-Release-40.12.tar.gz: see LICENCE.
  SHA256SUMS.txt      the SHA-256 of every file here.
      Windows:  certutil -hashfile FILE SHA256        Mac:  shasum -a 256 FILE

WHAT YOU NEED
  - The Amiga 500 or 500+ (PAL) with the Base64 board and the iCESugar-Pro
    module.  Kickstart 3.1 first; 2.04 and 3.2 should do the same.
  - A computer (Windows or Mac) and the USB-C lead.
    THE MODULE MUST BE OUT OF THE AMIGA WHEN IT IS ON A NORMAL USB LEAD.
    NEVER BOTH SUPPLIES AT ONCE.  The serial text can only be seen while the
    module runs in the Amiga, so only with a USB lead whose 5 V wire is cut
    (data and ground only).  Without such a lead the LEDs and the screen are
    what counts; say so in the report.
  - A micro SD card with Amiga partitions.  THE CARD'S OWN MODE IS NEW AND
    HAS NEVER RUN ON A BOARD, AND A FILE OUTSIDE THE DESIGN RULE MAY WRITE
    WRONG DATA: USE NO CARD AND NO DISK WHOSE CONTENT YOU WANT TO KEEP.
    If you have several cards (SDHC and SDXC, old and new), try each.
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
  To go back, load the file you used before.

THE LIGHTS
  green  BLINKS FOUR TIMES AFTER THE MODULE GETS POWER (0.6 s on, 0.6 s off;
         4.7 s in all) and is dark from then on, also after a reset.
  blue   on: the processor is out of reset.  Off during a reset.
  red    FLICKERING: THE SD CARD IS IN USE.  Normal.
         STEADY ON: THE PROCESSOR HAS HALTED, OR THE CLOCK SLIPPED.  A fault:
         note what was running, and reset or switch off and on.
         Off: the card is idle and nothing is wrong.

THE SERIAL TEXT (115,200 baud, 8 data bits, no parity, 1 stop bit; optional)
  Windows:  Device Manager, "Ports (COM & LPT)": a "USB Serial Device (COMn)".
            With PuTTY: connection type Serial, line COMn, speed 115200.
  Mac:      ls /dev/cu.usbmodem*      then      screen -L /dev/cu.usbmodemNNNN 115200
            (leave screen with Ctrl-A, then K, then Y).
  A heading, then two lines every second.  The first begins
      S t=0012 id=.... b=%s lock=1 slip=0 run=1 halt=0 ...''' % B)
for s in speeds: p('      %2dx   id=%s' % (s, ident(s)[0]))
p('''  b=%s: %s.
  (b=B3: revision 11.  b=A3: revision 10, set 7.  b=93: revision 9.)
  Good is lock=1 slip=0 run=1 halt=0 late=0 sd=1.  The disk's two fields:
    sdc=XY  THE MEANING OF THIS FIELD HAS CHANGED WITH REVISION 12.
            X: 1 THE FOUR DATA LINES ARE IN USE; 8, 4 or 2 added: a read
            failed, a write failed, the card did not answer in time.  So X
            must be 1 (or 0 for a card on one line).  A WRITE THAT FAILED AT
            THE CARD MAY SHOW NO ERROR ON THE AMIGA: look at sdc= after
            every writing test.  Y is the sampling moment the board found
            for the fast clock (0 with a card: none was found, the card is
            run at the slow clock).  SEND BOTH DIGITS FOR EVERY CARD.
    sp=Z    8 the fast clock is in use, 4 the card has switched to high
            speed, 2 THE FAST CLOCK WAS GIVEN UP AFTER A FAULT, 1 THE CARD
            RUNS IN ITS OWN MODE (0: in SPI mode, as before this set); they
            add.  A healthy card: sp=D (or sp=9: it refused high speed).
            sp=C or sp=8: THE CARD DID NOT START IN ITS OWN MODE and runs in
            SPI mode.  sp=7 or sp=3: a transfer went wrong at the fast
            clock, the board fell back; the data is still right.
            sp=D with sdc=0Y: the card is on ONE data line (it refused
            four, or a block failed with four).  REPORT ALL OF THESE WITH
            THE CARD'S MAKE AND SIZE.
  If something goes wrong a block from "T reason=" to "T end" follows with
  the last 64 bus cycles.  Send it.

HOW THE CACHES ARE SWITCHED (as in set 4)
  Nothing has to be set: both caches are on after power-up and after every
  reset, and obey CACR from the first time a program writes it.  In a Shell
  of Workbench 2.04 or later:  CPU  (prints the state),  CPU NOCACHE,
  CPU CACHE,  CPU NODATACACHE / DATACACHE,  CPU NOINSTCACHE / INSTCACHE.

WHAT TO EXPECT
  The processor (xSysInfo 0.12 under Workbench from the SD card; figures of
  28 December on the owner's A500, Kickstart 3.1, with the files before these):
              Dhrystones   fast RAM MB/s''' % (B, 'revision 12, the 68030 with its MMU and the FPU'))
for s in speeds: p('      %2dx     %7s        %s' % (s, DHRY[s], RAM[s]))
p('''  The FPU: fpucheck says 111 of 111 at every speed.
  The disk, through the file system on the owner's board, with one line:
      set 5 at 12x:                    1,039 to 1,110 written, 1,721 to 2,560 read
      revision 10 at 22x, 64 GB card:  2,167 KB/s written, 2,712 to 2,730 read
      revision 10 at 22x, 8 GB card:   1,625 KB/s written, 2,805 to 2,884 read
  WITH THIS SET: NOT KNOWN.  It should be no slower than those figures with
  any card, and faster with a card that pauses little.  If a card is slower
  than with set 7 or the files of revision 11, that is a finding: report it
  with sdc= and sp=.
  EVERYTHING ELSE MUST BE AS WITH SET 7's 12x FILE: the same processor
  speeds, the same screen, sound and floppy.''')
p('''
THE TESTS, IN THIS ORDER.  Stop at the first point that fails and report:
which file, which point, the LEDs, the screen (colour, an alert's numbers),
the serial text if you have it.
   1. Three cold starts (off for ten seconds, on) and three resets
      (Ctrl-Amiga-Amiga) from the SD card.  Expected: Workbench or the Shell
      from the card every time, the red LED flickering while it loads and
      dark afterwards; green blinks four times after power-up only.
   2. In a Shell: CPU.  Then xSysInfo (or SysInfo): the processor line, the
      boards, the memory, the speed numbers.
   3. fpucheck: boot fpucheck/fpucheck.adf (it starts by itself), or run the
      program from the card.  Expected:
          Cases: 111 of 111 as the real 68882
          RESULT: the FPU is there and every answer is right
   4. THE DISK: dspeed (from dspeed/dspeed.adf, or copy the program to the
      card).  With the current directory on the card (cd DH0:):
          DF0:dspeed 8192
      It writes 8 MB through the file system, reads them back, compares, and
      prints two speeds and "0 long words wrong: good".  Report the three
      lines.  Then wait five
      seconds, reset the Amiga, start from the card again and
          DF0:dspeed CHECK 8192       expected: 0 long words wrong: good
          DF0:dspeed DELETE
      The same once with the caches off (CPU NOCACHE first, CPU CACHE after).
      WITH EVERY CARD YOU HAVE.  For each: its make and size, dspeed's three
      lines, and sdc= and sp= after the test if you have the serial text.
   4a. A RESET WHILE THE CARD IS AT WORK: start a large copy to the card,
      reset the Amiga in the middle of it (Ctrl-Amiga-Amiga), start from the
      card again.  Expected: it starts (the file system may validate the
      volume, as on any Amiga); files written BEFORE the copy are whole.
      Three times.  Then the same during a large read.
   4b. IF YOU STILL HAVE AN OLDER FILE AT HAND (set 7 or before): load it,
      start from the card, then WITHOUT TAKING THE MODULE'S POWER AWAY for
      longer than the load needs, load this set's file again.  Expected: the
      card works (if the card kept its power it is still in SPI mode, and
      the board then runs it there: sp=C or sp=8).  After a power cycle of
      the Amiga the card is back in its own mode (sp=D).
   5. Ordinary use for 15 minutes with the card at work: copy a drawer with
      many small files to the card and back to the RAM disk and compare; play
      a module or move the mouse during a large copy (nothing may stutter).
      At 16x and above also: a memory test or a benchmark in a loop.''')
p('''   6. AT 22x, WHAT FAILED WITH SET 7's 22x FILE (revision 11's repair is in
      this set): with both caches on (CPU
      prints the state) start from the card ten times, start Workbench and
      several programs from the card one after another, a network stack if
      you have one, a game or a demo.  Then the same with CPU NOINSTCACHE.
      Expected: no difference between the two, no crash, no halt.  If it
      fails with the instruction cache on and runs with it off, say so in
      the first line of the report.
   7. Chip RAM and MuForce as with set 7: a game or a demo from floppy that
      uses the blitter, sound and the disk at once; MuForce reports a hit
      once and the machine goes on.''')
p('''
WHAT TO REPORT, FOR EACH FILE
  - the file, and for each point: passed, or what happened;
  - the benchmark numbers, dspeed's three lines, what CPU printed;
  - the red LED (flicker with the card, dark otherwise) and the green
    one (four blinks after power-up, dark after);
  - the serial lines, if you have the serial text;
  - at 16x and above: how warm the module got.

SIMULATED, AND NOT
  READY_*.txt lists, for each file, the simulations that had passed when it
  was put here and those that were still running.  A simulation runs the
  logic at any speed: IT CANNOT SAY WHETHER THE REAL CHIP IS FAST ENOUGH at
  16x, 20x and 22x, and it cannot say how long a real card stays busy.  The
  board says that.

LICENCE
  lide.rom (inside every *_flash.bit and *_flash.bin) is the ROM of
  lide.device, by Matt Harlum (LIV2) and its contributors, free software
  under the GNU General Public License, version 2 only, with ABSOLUTELY NO
  WARRANTY; its source: github.com/LIV2/lide.device, tag Release-40.12, and
  the archive lide.device-Release-40.12.tar.gz in this folder.  Pass COPYING,
  LIDE_NOTICE.txt and the archive on with any of those files.
  No licence is stated for this project's own parts for now: the testing is
  private.''')
