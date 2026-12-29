#!/usr/bin/env python3
"""sd4_readme.py BYTES DAY COMMIT SEED WORST CELLS: the README.txt of bench test 0h's hand-over folder (syn/a7/sd4.sh)."""
import sys
size, day, commit, seed, worst, cells = sys.argv[1:7]
print('''a7_0h_sd4: bench test 0h, the module alone on USB, with an SD card in its
socket.  No Amiga, no Base64 board.
(%s; built from commit %s; placement seed %s, worst path %s ns of 11.76;
%s cells.)

RESULT: not run yet.  THIS FILE HAS NOT RUN ON ANY MODULE.  It has passed its
simulation (22 runs with good cards, slow cards, faulty cards and deliberate
faults of the design).

THIS TEST ONLY READS.  IT NEVER WRITES TO THE CARD.  The card's four data
lines are inputs of the FPGA in this file and nothing else (checked in the
bitstream itself), and the test sends no command that writes, erases or
locks.  A card with files on it is as safe as in a card reader.

WHAT IT IS
  A test bitstream for the iCESugar-Pro module (LFE5U-25F).  The disk for the
  Amiga talks to the SD card in "SPI mode": one data line, 42.5 MHz.  On the
  owner's A500 that gives about 1 MB/s written and 1.8 to 2.5 MB/s read,
  where the clock alone would allow 5 MB/s.  So most of the time is not the
  clock: it is the card's own pauses between blocks.  The card's own mode
  ("SD mode") has four data lines.  Four lines can only help if the card
  pauses less in that mode than it does in SPI mode.  Nobody knows that for
  these cards, and it decides whether four lines are worth building into the
  Amiga design.  This test measures it.

WHAT IT DOES
  It starts the card in SD mode and reads the card's first 8 MB (16,384
  sectors, as 64 streams of 256 sectors) four times:
      part 1   one data line,   21.25 MHz
      part 2   four data lines, 21.25 MHz
      part 3   four data lines, 42.5 MHz
      part 4   one data line,   42.5 MHz
  Before parts 3 and 4 it asks the card to switch to high speed.  If the card
  refuses, the 42.5 MHz clock is tried all the same (that is what the Amiga
  design does in SPI mode: the owner's decision); the first line then says
  hs=0.  Before each part it finds the right moment to take the lines' levels
  by trying each one with two single blocks.
  Every block is checked: each data line carries its own check sum.
  For each part it counts, in millionths of a second: the whole time; the
  time it waited for a stream's first block; the time it waited for each
  later block; the time in which data moved.
  A run takes about 20 seconds with a card that is quick to start, and up to
  a minute with a slow one.

THE FILES IN THIS FOLDER
  a7_0h_sd4.bit      the test (%s bytes)
  README.txt         this text
  SHA256.txt         the SHA-256 of both
      Windows:  certutil -hashfile a7_0h_sd4.bit SHA256
      Mac:      shasum -a 256 a7_0h_sd4.bit
  This bitstream contains nothing of anyone else's: no licence notice is
  needed with it.  It is handed to you for testing.

WHAT YOU NEED
  The module, a USB-C lead, a computer (Windows or Mac), and the micro SD
  cards you have at hand: above all the cards of the earlier bench tests
  (0f and 0g) and the card that is used in the Amiga.
  A normal USB lead must never be plugged in while the module sits in the
  Amiga (the two 5 V supplies would feed each other): TAKE THE MODULE OUT OF
  THE AMIGA.

HOW TO RUN IT
  1. Put a card into the module's socket.  Plug the module into USB.  A
     drive named iCELink appears.
  2. Open the serial port (115,200 baud, 8 data bits, no parity, 1 stop bit):
       Windows:  Device Manager, "Ports (COM & LPT)": "USB Serial Device
                 (COMn)".  PuTTY: connection type Serial, line COMn, speed
                 115200.  CLOSE PuTTY BEFORE YOU COPY A FILE TO THE DRIVE.
       Mac:      ls /dev/cu.usbmodem*
                 screen -L /dev/cu.usbmodemNNNN 115200
                 (leave with Ctrl-A, then K, then Y)
  3. Copy the file onto the iCELink drive:
       Windows:  drag it onto the drive in Explorer, or in a command window
                 copy a7_0h_sd4.bit E:\\        (E: being the iCELink drive)
       Mac:      cp a7_0h_sd4.bit /Volumes/iCELink/
  4. UNPLUG USB AND PLUG IT IN AGAIN.  This matters: whatever ran on the
     module before (the Amiga design, an earlier test) has put the card into
     SPI mode, and a card leaves that mode only when its power goes away.
     The module keeps the file: the test starts by itself at power-up.
     (Without this step the first run says res=3.)
  5. Wait for the green or the red light, then copy the serial lines.
  6. For the next card: unplug USB, change the card, plug in again.  To run
     the same card again: unplug and plug in.  Two or three runs a card.

WHAT YOU SEE
  The lights:
    blue   on while the test runs
    green  ON: all four parts ran and no check sum was wrong.
           BLINKING: the test ended, but something is to be read in the
           text (a wrong check sum, or the 42.5 MHz parts did not run).
    red    ON: the test stopped early (res=3 to 7 below).
  The serial text, when the test has ended, repeated about every second:
      0h res=1 at=00 hs=1 ccs=1 n=16384 np=4
      0h w=1 f=21 pt=01111111/3 kb=02541 er=00000 ce=00000 us=03224000 fw=00064000 nw=00480000 dt=03170000 mx=001003
      0h w=4 f=21 pt=01111111/3 kb=...
      0h w=4 f=42 pt=00000111/1 kb=...
      0h w=1 f=42 pt=00000111/1 kb=...
  (Nothing is printed while the test runs: the blue light is on.)
  The first line:
    res=  1 all four parts ran, nothing wrong
          2 the test ended; a check sum or an answer was wrong somewhere
            (er= or ce= of a part is not zero), or the 42.5 MHz parts did
            not run because no moment was found at which the lines read
            right (np=2)
          3 the card did not answer.  No card; or the card is in SPI mode
            (step 4: unplug and plug in); or a very old card (the first SD
            standard), which this test does not start
          4 the card did not get ready in 2.5 seconds
          5 no moment was found at which the lines read right at 21 MHz
          6 a block did not come within half a second
          7 a command of the start-up was not answered as it must be
    at=   the step at which the test stopped (00: at its end)
    hs=   1 the card switched to high speed, 0 it refused
    ccs=  1 a card that counts in sectors (SDHC, SDXC), 0 in bytes (2 GB
          and less)
    n=    sectors read in each part
    np=   parts that ran (4: all)
  A line for each part:
    w=    data lines: 1 or 4
    f=    the clock in MHz: 21 or 42
    pt=   the eight (at 42 MHz: the last four) moments that were tried, 1
          where the card read right, the leftmost digit is moment 7; after
          the stroke the moment that was used
    kb=   KB/s over the whole part (8,192 KB)
    er=   blocks whose check sum was wrong (they are counted, not repeated)
    ce=   commands whose answer was missing or wrong
    us=   the whole time of the part, in millionths of a second
    fw=   of that: waiting for the first block of a stream, 64 times (the
          card's answer to the command, about 2 us, is inside it)
    nw=   of that: waiting for each later block, 16,320 times
    dt=   of that: data moving (from a block's start bit to its end bit)
    mx=   the longest single wait
    (us less fw, nw and dt is the commands themselves.)

WHAT TO REPORT
  For each card: its maker, size and what is printed on it; all the serial
  lines of each run (the first line and the lines of the parts); the light.
  The card that is used in the Amiga is the most useful one.

WHAT THE RESULT DECIDES
  nw divided by 16,320 is the card's pause between two sectors of a stream,
  and fw divided by 64 its pause before a stream.  In SPI mode the owner's
  slowest card needed about 120 us between sectors and 1,000 us before a
  stream (worked out from the Amiga's own figures).  If the card pauses as
  long in SD mode, four lines would make reads at most one and a half times
  faster, and the Amiga design keeps its one line.  If the pauses are much
  shorter here, four lines are worth building: kb= of part 3 against part 4
  then says by how much.
  One thing this test cannot say: how long the same card pauses in SPI mode
  on this module.  The comparison is with the Amiga's figures.''' % (day, commit, seed, worst, cells, '{:,}'.format(int(size))))
