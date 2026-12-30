#!/usr/bin/env python3
"""sd4w_readme.py BYTES DAY COMMIT: the README.txt of bench test 0i's hand-over folder (syn/a7/sd4w.sh)."""
import sys
size, day, commit = sys.argv[1:4]
print('''a7_0i_sd4w: bench test 0i, the module alone on USB, with an SD card in its
socket.  No Amiga, no Base64 board.
(%s; built from commit %s.)

THIS FILE HAS NOT RUN ON A MODULE YET.  It passed its simulation (29 runs
with good cards, faulty cards and deliberate faults).  What a real card does
with it is what the test is for.

THIS TEST WRITES TO THE CARD.  READ "WHAT IT DOES TO THE CARD" FIRST.

WHAT IT IS
  A test bitstream for the iCESugar-Pro module (LFE5U-25F).  Until now the
  disk for the Amiga talked to the SD card over one data line (SPI mode).
  The next Amiga build (debug revision 12, set carol68k_9) uses the card's
  own mode with all four data lines, at the same clock of 42.5 MHz, so four
  times the bits in the same time.  This test finds out whether a card takes
  written data that way from this board, and gives it back right.  The part
  of the FPGA that talks to the card is the very part that is in that Amiga
  build.

WHAT IT DOES TO THE CARD
  1. It starts the card in its own mode, switches it to four data lines and
     to high speed where the card has them, and reads its size.
  2. It reads eight sectors (4 KB) in the middle of the card and keeps them
     in the FPGA.
  3. 1,024 times: it writes eight sectors of a test pattern to that same
     place, reads them back and compares every byte.  (8 MB written in all,
     always to the same eight sectors.)
  4. It writes the eight kept sectors back, reads them again and compares.
  So after a run that ends, the card holds what it held before.  Nothing
  else on the card is written: no other sector, no erase, no lock command
  (the logic can send none).
  IF THE CARD IS PULLED OUT OR THE USB LEAD UNPLUGGED DURING A RUN, EIGHT
  SECTORS IN THE MIDDLE OF THE CARD HOLD THE TEST PATTERN AND NOT THEIR OLD
  CONTENTS.  On a card with files that can damage one file or a directory.
  SO: USE A CARD THAT HOLDS NOTHING YOU WANT TO KEEP, and let a run finish
  (green or red light, or res= other than 0) before you take the card out.
  Every block that is written goes with a check sum on each data line, and
  the card checks them: a block that arrives damaged is refused by the
  card, not stored.  When that happens the FPGA sends the block again; if it
  happens twice in a row it gives the fast clock up, and if the slow clock
  does not help either it goes back to one data line.  The line of text
  says which of these happened.

THE FILES IN THIS FOLDER
  a7_0i_sd4w.bit     the test (%s bytes)
  README.txt         this text
  SHA256.txt         the SHA-256 of both
      Windows:  certutil -hashfile a7_0i_sd4w.bit SHA256
      Mac:      shasum -a 256 a7_0i_sd4w.bit
  This bitstream contains nothing of anyone else's: no licence notice is
  needed with it.  It is handed to you for testing.

WHAT YOU NEED
  The module, a USB-C lead, a computer (Windows or Mac), and the micro SD
  cards you have at hand (cards whose contents you do not need): old and new,
  different makers and sizes; above all the cards that bench test 0g wrote.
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
                 copy a7_0i_sd4w.bit E:\\        (E: being the iCELink drive)
       Mac:      cp a7_0i_sd4w.bit /Volumes/iCELink/
     The test starts by itself when the copy is done.  A run takes between
     a few seconds and a few minutes, by the card.
  4. For the next card: unplug USB, change the card, plug in again.  The
     module keeps the file: the test starts again by itself at power-up.
     (To run the same card again, unplug and plug in.)
  5. One more thing worth trying with each card, after a run has ended: copy
     the file onto the drive AGAIN without unplugging.  The FPGA then starts
     anew while the card has kept its power and is still in its own mode
     with four lines; the test must run as before.  (An Amiga's reset leaves
     a card like that.)

WHAT YOU SEE
  The lights:
    blue   flickers while the card is at work
    green  ON: PASS.  Every sector was written at 42.5 MHz with four lines
           and came back right, and the card's old contents are back.
           BLINKING: the data is right and the old contents are back, but
           not every write was at the fast clock with four lines (see res=2
           below).
    red    ON: something failed (res=3 to 9 below).
  The serial text, one line about every second, during the run and after:
      0i res=1 n=0400 wf=2000 bad=0000 fb=0000 d=CD08 s=03B72400
    res=  0 the test is running
          1 PASS (as the green light)
          2 the data is right, but not every write went at 42.5 MHz with
            four lines: the card has no four lines or one of them does not
            work (d= begins with 8 or A), or the fast clock had to be given
            up (fb= says in which round), or no sampling point was found
            for this card, or the card was found in SPI mode (d= begins
            with 0)
          3 no card found
          4 the first read failed; nothing was written
          5 a write failed, also at the slow clock with one line
          6 a read back failed
          7 bytes came back different (bad= says how many): the card stored
            something else than it was given
          8 THE OLD CONTENTS COULD NOT BE WRITTEN BACK (or not be read again)
          9 the old contents were written back and read back different
    n=    rounds done, in hexadecimal (0400 is all 1,024)
    wf=   sectors written at 42.5 MHz with four lines (2000 is all 8,192)
    bad=  bytes that came back different
    fb=   the round in which the fast clock was given up; 0000: never
    d=    the card side's own state, four digits.
          First digit: 8 the card's own mode (0: SPI mode, the old way),
          4 four data lines in use, 2 four lines were given up after the
          start, 1 a block is being sent a second time.  They add: C is the
          card's own mode with four lines.
          Second digit: 8 the fast clock is in use, 4 the card has switched
          to high speed, 2 the fast clock was given up after a fault, 1 is
          always set in the card's own mode.  D is 8+4+1.
          The last two digits: the sampling point times 8, and in the last
          digit 4 a read failed, 2 a write failed, 1 a time-out.
    s=    the card's size in sectors, in hexadecimal

WHAT TO REPORT, FOR EACH CARD
  - the card (maker, size, what is printed on it), and what bench test 0g
    said for it if it was run there;
  - the last serial line of the run (or, without the serial text, the
    lights: green on, green blinking, or red);
  - how long the run took, roughly;
  - what happened when the file was copied again without unplugging (step 5);
  - if you can, two or three runs of the same card.

WHAT THE RESULT DECIDES
  Whether the Amiga build with four data lines can be trusted with a card
  that holds files.  A card that says res=1 here is written and read with
  four lines at the fast clock without a wrong byte in 8 MB.  A card that
  says res=2 is still handled right, more slowly; the line says by which
  step back.  res=5 to 9 with a card that bench test 0g wrote right would
  be a fault of the four-line way, and the line of text is what is needed
  to find it.''' % (day, commit, size))
