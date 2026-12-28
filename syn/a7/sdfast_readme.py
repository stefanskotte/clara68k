#!/usr/bin/env python3
"""sdfast_readme.py BYTES DAY COMMIT: the README.txt of bench test 0g's hand-over folder (syn/a7/sdfast.sh)."""
import sys
size, day, commit = sys.argv[1:4]
print('''a7_0g_sdfast: bench test 0g, the module alone on USB, with an SD card in its
socket.  No Amiga, no Base64 board.
(%s; built from commit %s.)

RESULT: 8 OF 8 RUNS RIGHT on the owner's module (28 December 2026, 22:36 to
22:43, the module alone on USB at room temperature, the USB plug pulled and
put back between runs).  Four cards, two runs each, every run
  0g res=1 n=0400 wf=2000 bad=0000 fb=0000
with these last two fields:
  Biltema 32 GB            d=D08 s=03A3D000
  SanDisk Ultra 64 GB      d=918 s=076F5000
  PNY 64 GB                d=D08 s=0747B000
  SanDisk 8 GB (SDHC)      d=918 s=00F37400
65,536 sectors written at 42.5 MHz in all, no wrong byte, no fall-back.  Two
of the cards (d=918) do not take the high-speed switch and were written at
the fast clock all the same.  What this does not show: another module,
the module in the Amiga, heat and cold.  Before that it passed its
simulation (17 runs with good cards, faulty cards and deliberate faults).

THIS TEST WRITES TO THE CARD.  READ "WHAT IT DOES TO THE CARD" FIRST.

WHAT IT IS
  A test bitstream for the iCESugar-Pro module (LFE5U-25F).  The disk for the
  Amiga now reads an SD card with a clock of 42.5 MHz where the card allows
  it (bench test 0f showed that reading works).  WRITING still uses the old
  clock of 21 MHz, because nobody has seen a real card take written data at
  42.5 MHz from this board.  This test finds that out.  The part of the FPGA
  that talks to the card is the very part that is in the Amiga design, with
  one switch set: writes use the fast clock too.

WHAT IT DOES TO THE CARD
  1. It starts the card and reads its size.
  2. It reads eight sectors (4 KB) in the middle of the card and keeps them
     in the FPGA.
  3. 1,024 times: it writes eight sectors of a test pattern to that same
     place at 42.5 MHz, reads them back and compares every byte.  (8 MB
     written in all, always to the same eight sectors.)
  4. It writes the eight kept sectors back, reads them again and compares.
  So after a run that ends, the card holds what it held before.  Nothing
  else on the card is written: no other sector, no erase, no lock command
  (the logic can send none).
  IF THE CARD IS PULLED OUT OR THE USB LEAD UNPLUGGED DURING A RUN, EIGHT
  SECTORS IN THE MIDDLE OF THE CARD HOLD THE TEST PATTERN AND NOT THEIR OLD
  CONTENTS.  On a card with files that can damage one file or a directory.
  SO: USE A CARD THAT HOLDS NOTHING YOU WANT TO KEEP, and let a run finish
  (green or red light, or res= other than 0) before you take the card out.
  Every block that is written goes with a check sum that the card checks:
  a block that arrives damaged is refused by the card, not stored.  When
  that happens the FPGA gives the fast clock up, sends the block again at
  the old clock, and says so (res=2).

THE FILES IN THIS FOLDER
  a7_0g_sdfast.bit   the test (%s bytes)
  README.txt         this text
  SHA256.txt         the SHA-256 of both
      Windows:  certutil -hashfile a7_0g_sdfast.bit SHA256
      Mac:      shasum -a 256 a7_0g_sdfast.bit
  This bitstream contains nothing of anyone else's: no licence notice is
  needed with it.  It is handed to you for testing.

WHAT YOU NEED
  The module, a USB-C lead, a computer (Windows or Mac), and the micro SD
  cards you have at hand (cards whose contents you do not need): old and new,
  different makers and sizes; above all the cards that bench test 0f read.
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
                 copy a7_0g_sdfast.bit E:\\        (E: being the iCELink drive)
       Mac:      cp a7_0g_sdfast.bit /Volumes/iCELink/
     The test starts by itself when the copy is done.  A run takes between
     ten seconds and a few minutes, by the card.
  4. For the next card: unplug USB, change the card, plug in again.  The
     module keeps the file: the test starts again by itself at power-up.
     (To run the same card again, unplug and plug in.)

WHAT YOU SEE
  The lights:
    blue   flickers while the card is at work
    green  ON: PASS.  Every sector was written at 42.5 MHz and came back
           right, and the card's old contents are back.
           BLINKING: the data is right and the old contents are back, but
           the fast clock was not used for every write (see res=2 below).
    red    ON: something failed (res=3 to 9 below).
  The serial text, one line about every second, during the run and after:
      0g res=1 n=0400 wf=2000 bad=0000 fb=0000 d=D08 s=03B72400
    res=  0 the test is running
          1 PASS (as the green light)
          2 the data is right, but not every write went at 42.5 MHz: the
            card does not take check sums (then wf=0000: the design never
            writes fast to such a card), or the fast clock had to be given
            up (fb= says in which round), or no sampling point was found
            for this card (d= begins with 0 to 7)
          3 no card found
          4 the first read failed; nothing was written
          5 a write failed at the old clock too
          6 a read back failed
          7 bytes came back different (bad= says how many): the card stored
            something else than it was given
          8 THE OLD CONTENTS COULD NOT BE WRITTEN BACK (or not be read again)
          9 the old contents were written back and read back different
    n=    rounds done, in hexadecimal (0400 is all 1,024)
    wf=   sectors written at 42.5 MHz (2000 is all 8,192)
    bad=  bytes that came back different
    fb=   the round in which the fast clock was given up; 0000: never
    d=    the card side's own state.  First digit: 8 the fast clock is in
          use, 4 the card has switched to high speed, 2 the fast clock was
          given up after a fault, 1 the card checks check sums (they add: D
          is 8+4+1).  The other two digits: the sampling point times 8, and
          in the last digit 4 a read failed, 2 a write failed, 1 a time-out.
    s=    the card's size in sectors, in hexadecimal

WHAT TO REPORT, FOR EACH CARD
  - the card (maker, size, what is printed on it), and whether bench test 0f
    said it reads at 42.5 MHz;
  - the last serial line of the run (or, without the serial text, the
    lights: green on, green blinking, or red);
  - how long the run took, roughly;
  - if you can, two or three runs of the same card.

WHAT THE RESULT DECIDES
  The Amiga design of set 5 writes at 21 MHz.  The owner's four cards said
  res=1 run after run, so the next Amiga build writes at 42.5 MHz too (about twice
  the written speed where the card itself is not the limit).  A card that
  says res=2 with fb= not 0000 tells us that the fast clock is not safe for
  writing with that card; the Amiga design then keeps the old clock for
  writes, or falls back as this test did.  Nothing can go wrong silently:
  the card checks every block's check sum.''' % (day, commit, '{:,}'.format(int(size))))
