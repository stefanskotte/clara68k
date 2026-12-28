#!/bin/bash
# Put the four bitstreams of syn/a19/build.sh where they are handed over from, each in a folder that is a
# complete package (CLAUDE.md: "Every hand-over folder is a complete package"): the bitstream, the flash image
# with lide.rom behind it, lide.rom's notice, its licence's text and its unopened source archive, and a
# README.txt for a tester who has neither the owner nor this repository at hand.
# (Since session S10 the files for a board are built by syn/carol/build.sh and handed over by
# syn/carol/deliver.sh, under the name Carol68k; this script is kept for the 68020 files of row A19.)
#   syn/a19/deliver.sh [DEST]      (default ~/Devel/cleanroom-68020-bitstreams/a19_ide)
# Needs build/a19/NAME/ of all four names, built with LIDE= (so that NAME_flash.bin is there), and:
#   LIDE=  lide.rom of Release-40.12 (default: the copy under ~/Devel/m68k-docs/ide/)
#   SRC=   the author's source archive of that release.  IT IS COPIED AS A FILE AND ITS SHA-256 IS CHECKED;
#          it is never extracted, listed or read (CLAUDE.md, the sources for row A12)
#   GPL2=  the text of the GNU General Public License, version 2 (default: the copy in the folder of test 0c)
# Nothing of lide.rom or of its source enters this repository.
set -e -o pipefail
D=${1:-$HOME/Devel/cleanroom-68020-bitstreams/a19_ide}
LIDE=${LIDE:-$HOME/Devel/m68k-docs/ide/lide-release-40.12/lide.rom}
SRC=${SRC:-$HOME/Devel/m68k-docs/ide/lide-src-40.12/lide.device-Release-40.12.tar.gz}
GPL2=${GPL2:-$HOME/Devel/cleanroom-68020-bitstreams/a7/a7_0c_flash/COPYING}
sha() { shasum -a 256 < "$1" | cut -d' ' -f1; }
[ "$(sha "$SRC")" = 5c66a7195d5061afa4657a9ebc234aebe258c38a5d84f2225b66b731451f8baf ] || { echo "$SRC is not the source archive of Release-40.12"; exit 1; }
[ "$(sha "$LIDE")" = e151f10b75678537ab93144d80c26bf3dde2aabad1305d64428f95974b893b37 ] || { echo "$LIDE is not lide.rom of Release-40.12"; exit 1; }
head -3 "$GPL2" | grep -q "Version 2, June 1991" || { echo "$GPL2 is not the GPL, version 2"; exit 1; }
C=$(git rev-parse --short HEAD)
DAY=$(date "+%-d %B %Y")
mkdir -p "$D"
rm -f "$D/lide_slot.bin" "$D/COPYING"          # (of this script's first form)

for N in a19_1_fpu_fall a19_1_fpu_rise a19_1_nofpu_fall a19_1_nofpu_rise; do
  O=build/a19/$N
  [ -f "$O/$N.bit" ] && [ -f "$O/${N}_flash.bin" ] && grep -q '^pins ok' "$O/pins.txt" || { echo "$N is not built (with LIDE=)"; exit 1; }
  # The README this script writes describes the 68020's files of row A19 (b=50, b=51) under their old names.
  # Since session S10 (26 December 2026) the files for a board are Carol68k's: syn/carol/build.sh builds them
  # (carol68k_030_*, carol68k_020_*) and syn/carol/deliver.sh hands them over, the 68030 with its MMU among them.
  # This script still hands over a 68020 build of the old names and nothing else, and says where to go instead
  # of mislabelling a file.
  [ "$(cat "$O/cpu.txt" 2>/dev/null)" = 020 ] || { echo "$N was not built with CPU=020 (build/a19/$N/cpu.txt): this script's README describes the 68020's files of row A19 only.  The 68030 with its MMU is built for a board by syn/carol/build.sh (carol68k_030_fpu_rise, ...) and handed over by syn/carol/deliver.sh"; exit 1; }
  P="$D/$N"; mkdir -p "$P"
  cp "$O/$N.bit" "$P/"
  cp "$O/${N}_flash.bin" "$P/${N}_flash.bit"
  cp "$O/${N}_flash.bin" "$P/${N}_flash.bin"
  python3 -I tools/ide/mkflash.py --rom "$LIDE" --slot -o "$P/lide_slot_100000.bin" > /dev/null
  python3 -I -c 'import sys; b = open(sys.argv[1], "rb").read()[0x108000:]; open(sys.argv[2], "wb").write(b[:b.index(b"\xff")])' "$O/${N}_flash.bin" "$P/LIDE_NOTICE.txt"
  cp "$GPL2" "$P/COPYING"
  cp "$SRC" "$P/lide.device-Release-40.12.tar.gz"
  case $N in *_fpu_*) F="with the FPU"; G="without the FPU"; B=51; OTHER=${N/_fpu_/_nofpu_} ;; *) F="without the FPU"; G="with the FPU"; B=50; OTHER=${N/_nofpu_/_fpu_} ;; esac
  case $N in *_fall) E="falling"; ID=13C4 ;; *) E="rising"; ID=13E4 ;; esac    # the bus timing pair 1 and 3 (26 December 2026)
  S=$(tail -1 "$O/seeds.txt" | sed 's/.*seed //; s/ .*//')
  BEST=$(grep "^seed $S:" "$O/seeds.txt" | sed 's/.*IO_IN \([0-9.]*\) ns.*/\1/')
  WORST=$(grep '^seed' "$O/seeds.txt" | sed 's/.*IO_IN \([0-9.]*\) ns.*/\1/' | sort -n | tail -1)
  MISS=$(grep -c 'MISSES ITS CLOCK' "$O/seeds.txt" || true)       # placements that do not meet the limit (never the one used)
  if [ "$MISS" = 0 ]; then ALL="all eight meet
the limit."; else ALL="$MISS of the eight
DOES NOT MEET THE LIMIT (not the one in this file, which meets it)."; fi
  CELLS=$(grep "^seed $S:" "$O/seeds.txt" | sed 's/.*cells \([0-9]*\), flip-flops \([0-9]*\), block RAMs \([0-9]*\), DSPs \([0-9]*\).*/\1 cells of 24288, \2 flip-flops, \3 of 56 block RAMs, \4 of 28 multipliers/')
  cat > "$P/README.txt" <<EOF
$N: the Amiga accelerator's design with an IDE disk on the SD card,
$F.  For an Amiga 500 or 500+ with the Base64 board.

RESULT: not run yet.  IT HAS NEVER RUN ON ANY BOARD; it has only been simulated.

DO NOT START HERE.  This file comes after:
  - steps 1 to 3 of A7 (the folders a7_1_pins, a7_2_sdram_*, a7_3_* of the A7
    tests) in the same Amiga with the same module, and after step 4 (a10_1_*
    or a16_1_*), the same design without the disk.  This file is that design
    plus the disk; if that design does not work in your Amiga, this will not;
  - the two short tests of the module alone on USB: a7_0c_flash (can the FPGA
    read its flash, and how does a ROM get into it) and a7_0d_sd (does your SD
    card answer).  They need no Amiga.  If you have not done them, this file
    can still be tried, but when something does not appear you will not know
    whether the flash, the card or the Amiga side is the reason.

WHAT IT IS
  The design of a16_1_*: the new 68020 in the FPGA in place of the Amiga's
  68000, 8 MB + 16 MB of fast RAM, the caches, $F.  And one thing
  more: A THIRD AUTOCONFIG BOARD, AN IDE CONTROLLER WITH ONE DISK, WHICH IS
  THE MICRO SD CARD IN THE MODULE'S OWN SOCKET.  To the Amiga it looks like
  LIV2's RIPPLE IDE card (manufacturer 5194, product 7) and it carries
  lide.device 40.12 in its ROM, so Kickstart finds the driver by itself and
  can boot from the card.  The FPGA plays the IDE disk and talks to the card
  the simple way ("SPI mode": one data line, 21 MHz).
  The ROM is not inside the FPGA.  After power-up the FPGA reads it from the
  module's flash chip (the chip that holds the bitstream), from address
  \$100000, into its memory.  IF THE ROM IS NOT IN THE FLASH, THE IDE BOARD IS
  NOT OFFERED and the machine behaves exactly as with a16_1_*.  So the flash
  must hold two things: the bitstream at 0 and lide.rom at \$100000.
  This is the file for the $E edge of the SDRAM.  USE THE EDGE THAT
  STEP 2 CHOSE (the files ending in _fall or in _rise).
  $OTHER is the same design $G: the fallback, to tell
  a fault of the FPU from a fault of the rest.

THE FILES IN THIS FOLDER
  $N.bit
        the bitstream alone.
  ${N}_flash.bit
        the bitstream with lide.rom behind it at \$100000 (1,114,112 bytes):
        the whole content of the flash in one file.
  ${N}_flash.bin
        the same bytes under another name, in case the drive looks at the name.
  lide_slot_100000.bin
        only what belongs at \$100000 (65,536 bytes), for way 2 below.
  LIDE_NOTICE.txt, COPYING, lide.device-Release-40.12.tar.gz
        see "LICENCE" at the end.
  README.txt   this text.

WHAT YOU NEED
  - The Amiga 500 or 500+ with the Base64 board and the iCESugar-Pro module
    in which steps 1 to 4 have passed; the jumper and everything else as
    there; the Kickstart that step 3 ended with (3.1 first).
  - A computer (Windows or Mac) and the USB-C lead.  A NORMAL USB LEAD MUST
    NEVER BE PLUGGED IN WHILE THE MODULE SITS IN THE AMIGA (the two 5 V
    supplies would feed each other).  Either take the module out to load it,
    or use a lead whose 5 V wire is cut (data and ground only), if steps 1 to
    3 have shown that the iCELink works with it.
  - A micro SD card that already holds Amiga partitions (a partition table of
    the Amiga's kind, "RDB"), such as the card you use with the Base64's
    earlier firmware or in another Amiga.  AND A BACKUP IMAGE OF IT, see
    below.  How to prepare a new card is not described here.

HOW TO LOAD A FILE (the module on USB)
  1. Plug the module into USB.  A drive named iCELink appears.
  2. Close the serial program if it is open (this matters: an open port has
     twice given a FAIL.TXT, "The transfer timed out", and an empty FPGA with
     only the red LED lit; then copy again with the port closed).
  3. Copy the file onto the iCELink drive:
       Windows:  drag it onto the drive in Explorer, or in a command window
                 copy ${N}_flash.bit E:\\      (E: being the iCELink drive)
       Mac:      cp ${N}_flash.bit /Volumes/iCELink/
  4. Wait until the copy is done and the drive has come back (it disappears
     and returns; up to a minute).  If a file FAIL.TXT appears on the drive,
     open it and note what it says.
  With the module out of the Amiga: then unplug USB, put the module back,
  switch the Amiga on.  With the cut lead and the Amiga running: the Amiga
  stops when the copy starts and starts by itself afterwards (the FPGA holds
  RESET for 0.4 seconds); no disk may be being written at that moment.

WHICH FILE TO LOAD: THIS IS NOT KNOWN YET
  Nothing says whether the iCELink drive writes a file that is longer than a
  bitstream as it is, nor whether loading a plain .bit later wipes what lies
  at \$100000.  Test a7_0c_flash answers both; if you have run it, do what it
  showed.  If not, try in this order and note the serial line each time:
  Way 1.  Load ${N}_flash.bit.  If the drive refuses it, load
          ${N}_flash.bin.  If the status line (below) then shows
          ide=8 or more in its first digit, this is the way.
  Way 2.  If the line shows ide=0:00 (no ROM found): write
          lide_slot_100000.bin to the flash at address 0x100000 once with the
          module maker's tool icesprog (github.com/wuxx/icesugar, tools):
            icesprog -w -o 0x100000 lide_slot_100000.bin
          (see icesprog -h; we have not tried this command), then load
          $N.bit as usual.
  After any later load of any bitstream, look at ide= again.  If it has gone
  back to 0, loading a bitstream wipes the ROM, and way 1 or way 2 must be
  repeated each time.

HOW TO SEE THE SERIAL TEXT (115,200 baud, 8 data bits, no parity, 1 stop bit)
  The module's USB lead is also a serial port (so: only with the cut lead
  while the module is in the Amiga).
  Windows:  Device Manager, "Ports (COM & LPT)": a "USB Serial Device (COMn)"
            appears when the module is plugged in.  With PuTTY: connection
            type Serial, line COMn, speed 115200.  To keep the text: PuTTY's
            Session, Logging, "All session output".
  Mac:      ls /dev/cu.usbmodem*      then      screen -L NAME 115200
            (-L writes the text into the file screenlog.0; leave screen with
            Ctrl-A, then K, then Y).
  After a copy wait about a minute, until the drive is back, before you open
  the port.

WHAT YOU SHOULD SEE
  The LEDs, as in steps 3 and 4:
    green  blinks four times after power-up, then stays dark (builds with
         the disk; without it, it blinks for ever).
    blue   on: the processor is out of reset.  Off during a reset.
    red    off.  On: the processor has halted, or the clock slipped.
  The serial port: a heading, then two lines every second, as in step 4.  The
  first begins
      S t=0012 id=$ID b=$B lock=1 slip=0 run=1 halt=0 ...
  b=$B says: this design (the 5), $F.  Good is lock=1 slip=0 run=1
  halt=0 late=0 sd=1, as before.  New are four items at the line's end:
      ... ide=E:EA cmd=C4 sdc=01 sp=D
  ide=f:bb  f is a sum: 8 the ROM was found in the flash; 4 Kickstart has
            configured the board; 2 an SD card was found; 1 the card is
            still being started.  bb is the board's address (EA = \$EA0000).
            Good with a card: ide=E:EA (the address may differ).
            ide=0:00: no ROM in the flash.  8 or C: the ROM is there, no card
            was found.
  cmd=      the last command the driver gave the disk (EC identify, C4 read,
            C5 write, C6 set the block size, 20 and 30 single sectors).
  sdc=XY    X must be 0.  With 8, 4 or 2 added to X: a read, a write, a wait
            for the card has failed at some time since power-up.  4 (a
            write): the card refused a block, or said afterwards that it
            could not store one.  THE AMIGA MAY SHOW NO ERROR FOR THAT:
            lide.device 40.12 does not look at the disk's status after the
            last block of a write.  So look at sdc= after every writing
            test.  Y, with a card: the sampling moment the board found for
            the fast clock (01 or 03 are usual; 00: none, the card is read
            at the old clock).  Without a card: where the card's start
            stopped (02 the card did not answer at all, 03 or 04 its second
            command, 05 or 06 it never became ready, 07 to 0F its registers).
  sp=       8 the fast clock is in use, 4 the card has switched to high
            speed, 2 the fast clock was given up after a fault, 1 the card
            checks check sums; they add.  A healthy card: sp=D or sp=9.
  If something goes wrong (the processor halts, a bus error, no bus activity
  for 0.8 seconds) a block from "T reason=" to "T end" follows with the last
  64 bus cycles.  Send it.  Single letters you can type (no Enter):
    s  status now       d  the last 64 bus cycles    D  the last 512
    r  record again     c  counters to zero          ?  the heading
  Nothing you type can disturb the Amiga.

THE SD CARD: MAKE A BACKUP IMAGE FIRST
  BEFORE THE CARD GOES INTO THE MODULE, MAKE AN IMAGE OF THE WHOLE CARD ON A
  COMPUTER AND CHECK THAT THE IMAGE FILE HAS THE CARD'S SIZE.  This design
  writes to the card whenever the Amiga writes to the disk, it has never run
  on hardware, and it does not check the card's check sums.  (It does ask
  the card after every write whether the write went well; a "no" shows as
  sdc=40 on the serial line and perhaps nowhere on the Amiga.)
    Windows:  an imaging program, for example Win32 Disk Imager: choose a
              file name, choose the card's drive letter, "Read".
    Mac:      diskutil list          (find the card: its size tells; say it
                                      is disk4.  CHECK THE NUMBER TWICE)
              diskutil unmountDisk /dev/disk4
              sudo dd if=/dev/rdisk4 of=card-backup.img bs=1m
  The card goes into the module's socket BEFORE the Amiga is switched on.
  The FPGA looks for the card once, when it is loaded or powered up: a card
  put in later is not seen, and a card must not be pulled while the Amiga is
  on.  A reset of the Amiga does not start the card again and need not.

WHAT TO DO AND REPORT
  Stop at the first point that fails and send: which point, the LEDs, the
  screen (its colour, any Guru number) and all serial text from switching on.
  A point that goes wrong is a result too.
   0. Which way of loading worked (above), and the S line after it.
   1. WITHOUT a card: switch on.  Expected: the Amiga starts exactly as with
      the step 4 file, with no extra wait.  The S line: ide=C:.. and sdc=02
      once Kickstart has run.
   2. WITH the card: switch on.  The S line after a few seconds: ide=E:..,
      sdc=01 or 03 (the first digit 0), cmd= not 00.  Send the line.
   3. Does Kickstart show or boot the card's partitions?  (Kickstart 2.04 and
      later: hold both mouse buttons at a reset for the boot menu and its
      list of devices.)  If you start from a floppy: the partitions' names in
      a Shell with "info", and the list of boards with the program you used
      in step 3 (a board 5194/7 beside 5194/13 and 5194/14).
      If the card has no Amiga partitions nothing is mounted: say what the
      card holds, and stop here.
   4. Reading only: list drawers, read large files, compare a file with a
      copy whose check sum you know.  Any read error or requester: report it.
   5. Writing (only with the backup made): copy a file of some megabytes
      onto the card, reset, read it back and compare.  Copy a drawer with
      many small files.  Delete them.  Then send the S line: sdc='s first
      digit must still be 0.  If it shows 4 (or 6), a write failed at the card even
      if the Amiga said nothing: say which card (make, size) and what you
      had copied.
   6. Speed: a disk speed program of your choice (or SysInfo's drive test),
      the numbers as shown.  For comparison, from simulation only: the driver
      read at about 1.2 MB/s and wrote at about 1.0 MB/s with a card that
      answers at once; a real card adds its own time, mostly to writes.
   7. Boot from the card: three cold starts and three times
      Ctrl-Amiga-Amiga.  Then the other Kickstarts (1.3, 2.04, 3.2) as far
      as steps 3 and 4 went with them: what does each do with the card?
   8. Everything of step 4 that worked before must still work: Workbench
      from floppy, the memory test, the benchmarks with the same numbers.
   9. Afterwards: put the card into the computer and check that it still
      reads.  Keep the backup until you trust the board.
  If the board does not appear at all (ide=0:00): the ROM is not in the
  flash, or the FPGA could not read it: that is test a7_0c_flash's question.
  If ide=8 or C and sdc is not 00 with a card in the socket: the card was not
  understood: that is test a7_0d_sd's question; send the line and the card's
  make and size.
  Anything that gets warm: switch off at once and say so.

LIMITS OF THIS FIRST BUILD
  One disk (drive 0 of the first channel).  SPI mode: about 1 to 2 MB/s.  No
  check sum on the data between card and FPGA.  Cards up to 2 TB; a card of
  2 GB or less is addressed in bytes, which was simulated but is the least
  tried path.  No changing of cards while the Amiga is on.  The card's
  protocol was checked against the SD Association's specification, but it
  has met no real card: test a7_0d_sd, or this file, is its first.  A write
  that the card reports as failed after it took the data is shown in the
  disk's status and on the serial line (sdc=40); lide.device 40.12 does not
  pass that on to the Amiga.

SIMULATED
  The disk beside its reference model, access by access (three kinds of card,
  2.1 to 2.8 million accesses each, no difference).  lide.rom's own loader
  and drive routines on this design: the board found by autoconfig, the ROM
  read, the driver loaded, the drive identified, sectors read and written, a
  reset in the middle of a read (27 of 27 runs of the whole design).
  NOT simulated: Kickstart, the driver's own task, a partition being mounted.

BUILT $DAY from commit $C of the clean-room 68020 project
(syn/a19/build.sh $N), the best of eight placements: seed $S,
worst path $BEST ns of 11.75 ns; the slowest of the eight $WORST ns; $ALL  $CELLS.

LICENCE
  ${N}_flash.bit, ${N}_flash.bin and lide_slot_100000.bin
  contain lide.rom, Release-40.12, unchanged: the ROM of lide.device, by Matt
  Harlum (LIV2) and its contributors.  It is free software under the GNU
  General Public License, version 2 only, and comes with ABSOLUTELY NO
  WARRANTY.
    LIDE_NOTICE.txt   the notice that is also stored in the image, behind
                      the ROM
    COPYING           the licence's text
    lide.device-Release-40.12.tar.gz
                      the complete source code of that release, as its
                      author published it (github.com/LIV2/lide.device, tag
                      Release-40.12), unopened and unchanged
  If you pass any of the three files on, pass these three files on with it.
  The rest of each image (the bitstream) is a separate work of the clean-room
  68020 project and not part of lide.device; it is handed to you for testing.
  $N.bit contains nothing of lide.device.

SHA-256  (Windows: certutil -hashfile FILE SHA256     Mac: shasum -a 256 FILE)
  $N.bit
    $(sha "$P/$N.bit")
  ${N}_flash.bit and ${N}_flash.bin
    $(sha "$P/${N}_flash.bit")
  lide_slot_100000.bin
    $(sha "$P/lide_slot_100000.bin")
  lide.device-Release-40.12.tar.gz
    $(sha "$P/lide.device-Release-40.12.tar.gz")
  COPYING
    $(sha "$P/COPYING")
  LIDE_NOTICE.txt
    $(sha "$P/LIDE_NOTICE.txt")
  lide.rom, the 32,768 bytes at \$100000 of the images
    $(sha "$LIDE")
EOF
done

cat > "$D/README.txt" <<EOF
a19_ide: the Amiga accelerator's design with an IDE disk on the module's SD
card ($DAY).  RESULT: not run yet.  Nothing here has run on hardware.

NOT BEFORE steps 1 to 3 of A7 and step 4 (a10_1_* or a16_1_*) have passed in
the same Amiga, and best after the two tests of the module alone, a7_0c_flash
and a7_0d_sd.

  a19_1_fpu_fall     the whole design with the FPU and the IDE disk  } use the edge
  a19_1_fpu_rise     the same, the other SDRAM edge                  } that step 2 chose
  a19_1_nofpu_fall   the same without the FPU (the fallback)
  a19_1_nofpu_rise

Each of the four folders is complete by itself: the bitstream alone, the
flash image with lide.rom behind the bitstream (as .bit and as .bin), the
64 KB for flash address \$100000 alone, lide.rom's notice, its licence
(COPYING) and its unopened source archive, and a README.txt that says what it
is, what you need, how to load it (Windows and Mac; which of two ways works
is not known before test a7_0c_flash has run), how to test the disk with your
SD card (MAKE A BACKUP IMAGE OF THE CARD FIRST), what you should see and what
to report.  The serial line says b=51 (with the FPU) or b=50 (without).

New in revision 4: after every write the design asks the card whether
the write went well (the card's status), and a "no" is a failed write: in the
disk's status and as sdc=40 on the serial line.

New in this revision (5): inside the FPGA the disk's registers answer one
clock (about 12 ns) later than in revision 4.  It makes room in the design's timing
and changes nothing that can be seen: the disk is about as fast as before.

The IDE disk: a third autoconfig board (the numbers of LIV2's RIPPLE) with
one ATA disk, which is the micro SD card in the module's socket, driven by
lide.device 40.12 from the board's ROM.  The FPGA reads that ROM from the
module's flash (address \$100000) after power-up; without it there the board
is not offered and the design behaves as a16_1_*.

lide.rom (in every *_flash.bit, *_flash.bin and lide_slot_100000.bin) is the
ROM of lide.device, by Matt Harlum (LIV2) and its contributors, free software
under the GNU General Public License, version 2 only, with ABSOLUTELY NO
WARRANTY; its source: github.com/LIV2/lide.device, tag Release-40.12, and the
archive in each folder.  Pass COPYING, LIDE_NOTICE.txt and the archive on
with any of those files.

Built from commit $C with syn/a19/build.sh and syn/a19/deliver.sh.

SHA-256  (Windows: certutil -hashfile FILE SHA256     Mac: shasum -a 256 FILE)
EOF
( cd "$D" && shasum -a 256 a19_1_*/*.bit a19_1_*/*.bin a19_1_*/COPYING a19_1_*/LIDE_NOTICE.txt a19_1_*/*.tar.gz | sed 's/^/  /' ) >> "$D/README.txt"
ls -la "$D" "$D"/a19_1_fpu_fall
