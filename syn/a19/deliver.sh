#!/bin/bash
# Put the four bitstreams of syn/a19/build.sh where the owner takes them from, each with its flash image and a
# README.txt:   syn/a19/deliver.sh [DEST]      (default ~/Devel/cleanroom-68020-bitstreams/a19_ide)
# Needs build/a19/NAME/ of all four names, built with LIDE= (so that NAME_flash.bin is there), and the text of
# the GNU General Public License, version 2, as GPL2= (default: the copy that comes with Homebrew's gcc).
# Nothing of lide.rom enters this repository: the images are made by tools/ide/mkflash.py from the file by path.
set -e -o pipefail
D=${1:-$HOME/Devel/cleanroom-68020-bitstreams/a19_ide}
LIDE=${LIDE:-$HOME/Devel/m68k-docs/ide/lide-release-40.12/lide.rom}
GPL2=${GPL2:-$(ls /opt/homebrew/Cellar/gcc/*/COPYING | head -1)}
head -3 "$GPL2" | grep -q "Version 2, June 1991" || { echo "$GPL2 is not the GPL, version 2"; exit 1; }
C=$(git rev-parse --short HEAD)
DAY=$(date "+%-d %B %Y")
mkdir -p "$D"
python3 -I tools/ide/mkflash.py --rom "$LIDE" --slot -o "$D/lide_slot.bin" > /dev/null
cp "$GPL2" "$D/COPYING"

notice() { cat <<'EOF'
LIDE.ROM IS IN THESE FILES, AND IT IS NOT THIS PROJECT'S WORK
  Every *_flash.bin here, and lide_slot.bin, holds lide.rom of Release-40.12:
  the ROM of lide.device, an IDE driver for the Amiga, by Matt Harlum (LIV2)
  and its contributors, 32,768 bytes, unchanged, at $100000 of the image
  (lide_slot.bin: at its start).  SHA-256 of those bytes:
    e151f10b75678537ab93144d80c26bf3dde2aabad1305d64428f95974b893b37
  lide.device is free software under the GNU General Public License, version
  2 only.  It comes with ABSOLUTELY NO WARRANTY.  The licence's text is the
  file COPYING in the folder a19_ide.  Its complete source code is at
    https://github.com/LIV2/lide.device      (tag Release-40.12)
  Whoever passes one of these files on must pass COPYING and this notice on
  with it, and the source or a written offer of it, as the licence says.
  The *.bit files hold nothing of lide.device.  The rest of each image (the
  bitstream) is a separate work.
EOF
}

for N in a19_1_fpu_fall a19_1_fpu_rise a19_1_nofpu_fall a19_1_nofpu_rise; do
  O=build/a19/$N
  [ -f "$O/$N.bit" ] && [ -f "$O/${N}_flash.bin" ] && grep -q '^pins ok' "$O/pins.txt" || { echo "$N is not built (with LIDE=)"; exit 1; }
  mkdir -p "$D/$N"
  cp "$O/$N.bit" "$O/${N}_flash.bin" "$D/$N/"
  case $N in *_fpu_*) F="with the FPU"; G="without the FPU"; B=21; OTHER=${N/_fpu_/_nofpu_} ;; *) F="without the FPU"; G="with the FPU"; B=20; OTHER=${N/_nofpu_/_fpu_} ;; esac
  case $N in *_fall) E="falling"; ID=33C4 ;; *) E="rising"; ID=33E4 ;; esac
  S=$(tail -1 "$O/seeds.txt" | sed 's/.*seed //; s/ .*//')
  BEST=$(grep "^seed $S:" "$O/seeds.txt" | sed 's/.*IO_IN \([0-9.]*\) ns.*/\1/')
  WORST=$(grep '^seed' "$O/seeds.txt" | sed 's/.*IO_IN \([0-9.]*\) ns.*/\1/' | sort -n | tail -1)
  CELLS=$(grep "^seed $S:" "$O/seeds.txt" | sed 's/.*cells \([0-9]*\), flip-flops \([0-9]*\), block RAMs \([0-9]*\), DSPs \([0-9]*\).*/\1 cells of 24,288, \2 flip-flops, \3 of 56 block RAMs, \4 of 28 multipliers/')
  {
  cat <<EOF
$N: the design of a16_1_* with the IDE board, $F.
IT HAS NOT RUN ON ANY BOARD.  Only simulated.  STEPS 1 TO 3 OF A7 (../a7/) COME
FIRST, then step 4 (../a10_1_main/ or ../a16_timing/).  Load this only after
the file of the same kind without the board works in your Amiga.

WHAT IT IS
  The design of ../a16_timing/ (the new 68020 on the Amiga's bus, 8 MB + 16 MB
  of fast RAM, the caches, $F) and one thing more: A THIRD AUTOCONFIG
  BOARD, AN IDE CONTROLLER WITH ONE DISK, WHICH IS THE SD CARD IN THE MODULE'S
  SOCKET.  The board has the numbers of LIV2's RIPPLE (manufacturer 5194,
  product 7, 64 KB) and carries lide.device 40.12 in its ROM, so Kickstart
  finds the driver by itself and can boot from the card.  The FPGA plays the
  ATA disk and talks to the card in SPI mode (one data line, 21 MHz).
  The ROM is not in the FPGA: after power-up the FPGA reads it from the
  module's configuration flash, from address \$100000, into the SDRAM.  IF THE
  ROM IS NOT IN THE FLASH THE BOARD IS NOT OFFERED, and the machine behaves
  exactly as with ../a16_timing/.  So the flash needs two things: the
  bitstream at 0 and lide.rom at \$100000.
  This is the file for the $E edge of the SDRAM: USE THE EDGE THAT STEP 2
  CHOSE.  $OTHER is the same design, $G: the fallback pair, to tell
  a fault of the FPU from a fault of the rest.

THE FILES
  $N.bit        the bitstream alone, as always.
  ${N}_flash.bin  one image of the flash from address 0: the bitstream,
                    then lide.rom at \$100000 and a notice behind it
                    (1,114,112 bytes).
  ../lide_slot.bin  the 64 KB that belong at \$100000, alone.
  ../COPYING        the licence of lide.rom (see the end of this file).

HOW TO LOAD IT: NOT KNOWN YET WHICH WAY WORKS
  The iCELink drive's documents do not say whether it writes a dropped file
  as it is, nor whether loading a plain .bit erases what lies at \$100000.
  Two short tests of the module alone, on USB, with no Amiga, would settle it
  and are NOT BUILT YET (docs/PLAN.md, "A7, step by step"):
    0c  the configuration flash read after configuration, and how the ROM
        gets into it;
    0d  an SD card in SPI mode (start-up, size, a read; nothing written).
  They fit before this file, at any time, also before steps 1 to 3.  Without
  them, try in this order, and note what the serial line says each time:
  Way 1. Copy ${N}_flash.bin onto the iCELink drive (serial port
         closed, as always).  If the drive takes it and the status line then
         shows ide=8... or more (below), one file by drag and drop is the way.
  Way 2. If the drive refuses it (FAIL.TXT) or the line shows ide=0:00:
         write ../lide_slot.bin to the flash at 0x100000 once with icesprog
         (its option -o is the offset; "icesprog -o 0x100000 -w lide_slot.bin"
         by its help text, NOT TRIED), then copy $N.bit onto the
         drive as usual.
  After any later load of any .bit: look at ide= again.  If it has gone back
  to 0, loading a bitstream erases the ROM, and it must be written again
  each time (or way 1 used each time).
  The USB lead, the two ways with the Amiga on or off, and the warning about
  the open serial port: exactly as ../a10_1_main/a10_1_fpu_fall/README.txt.

WHAT THE SERIAL PORT SHOWS (115,200 baud, 8 data bits, no parity, 1 stop bit)
  The debug channel of ../a16_timing/, with four more items at the end of the
  S line.  The line begins  S t=0012 id=$ID b=$B ...  (b=2x is this design:
  ${B} is $F) and ends, for example,
      ... ide=E:EA cmd=C4 sdc=00 ab=0
  ide=f:bb   f is a sum: 8 the ROM was found in the flash; 4 the board has
             been configured by Kickstart; 2 an SD card was found; 1 the
             card's start-up is still running.  bb: the board's address
             (EA = \$EA0000).  Good with a card: ide=E:EA (or another address).
             0: no ROM in the flash.  8 or C: ROM there, no card found.
  cmd=       the last command the driver gave the disk (EC identify, C4 read,
             C5 write, C6 set block size, 20/30 single reads and writes).
  sdc=       00 is good.  80, 40, 20 added: a read, a write, a wait for the
             card has failed at some time.  A low part other than 00: where
             the card's start-up stopped (02 no answer at all, 03/04 the
             second command, 05/06 the card never became ready, 07 to 09 and
             0A to 0F its registers).
  ab=        commands the disk refused (stays at F).
  Everything else on the lines, the LEDs and the letters you can type: as in
  ../a10_1_main/a10_1_fpu_fall/README.txt.

TESTING THE IDE WITH YOUR SD CARD
  FIRST MAKE AN IMAGE OF THE CARD ON A COMPUTER, AS A BACKUP, and check that
  the image can be read back.  This design writes to the card when the Amiga
  writes to the disk, it has never run on hardware, and it does not check the
  card's checksums.  Do nothing below without that image.
  The card goes into the module's socket BEFORE power-on (or before the file
  is loaded).  The FPGA looks for the card once, after it is loaded: a card
  put in later is not seen, and a card must not be pulled while the Amiga is
  on.  A RESET of the Amiga does not start the card again and need not.
  lide.device mounts the partitions it finds in an Amiga partition table (RDB)
  on the card.  If your card has none, say what it holds; the driver and the
  disk can still be seen (points 2 and 3).
   1. Without a card, switch on.  Expected: the machine starts exactly as
      with the file without the board, with no extra wait (the driver sees an
      empty bus and gives up in a hundredth of a second).  Serial: ide=C:..
      once Kickstart has run, sdc=02.
   2. With the card, switch on.  Serial line after a few seconds: ide=E:..,
      sdc=00, cmd= not 00.  Send the line.
   3. Does Kickstart show or boot the card's partitions?  (2.04 and later:
      both mouse buttons at reset show the boot menu and its list of
      devices.)  In a Shell, if you start from floppy: the partitions' names
      with "info"; the board with your usual board lister (5194/7 beside
      5194/13 and 5194/14).
   4. Read only: list directories, read large files, compare a file with a
      copy you know (a checksum).  Report any read error or requester.
   5. Then writing: copy a file of some megabytes onto the card, reset, read
      it back and compare.  Copy a drawer with many small files.  Delete.
   6. Speed: a disk speed program of your choice (or SysInfo's drive test),
      the numbers as shown.  In simulation the driver read 300 sectors at
      1.2 MB/s and wrote 258 at 1.0 MB/s with a card that answers at once;
      a real card adds its own time, mostly to writes.
   7. Boot from the card: three cold starts and three resets.  Then the same
      under the other Kickstarts (1.3, 2.04, 3.2), as far as steps 3 and 4
      went with them.
   8. Everything of step 4 that worked before must still work: Workbench from
      floppy, the memory test, the benchmarks, the same numbers.
   9. After the tests: put the card in the computer and check that it still
      reads; keep the backup until you trust the board.
  If the board does not appear at all (ide=0:00): the ROM is not in the flash
  or could not be read; that is test 0c's question.  If ide=8 or C and sdc is
  not 00: the card was not understood; that is test 0d's question; send the
  line and the card's make and size.
  Anything that gets warm: switch off at once and say so.

WHAT TO REPORT
  Which way of loading worked.  The S line at each point.  The points above,
  stopping at the first that fails, with the LEDs, the screen, any Guru
  number and all serial text from switching on (a block from "T reason=" to
  "T end", if one comes).  The card's make, size and what is on it.

LIMITS OF THIS FIRST BUILD
  One disk (drive 0 of the first channel).  SPI mode: about 1 to 2 MB/s.  No
  checksum on the data between card and FPGA.  Cards up to 2 TB; a card of
  2 GB or less is addressed in bytes, which was simulated but is the least
  tried path.  No hot plug.  The card's protocol was written without the SD
  Association's text at hand (its download needs a licence to be accepted);
  test 0d, or this file, is its first meeting with a real card.

SIMULATED
  The disk beside its reference model, access by access (three kinds of card,
  2.1 to 2.8 million accesses each, no difference); lide.rom's own loader and
  drive routines on this design in the adapter's bench: the board found by
  autoconfig, the ROM read, the driver loaded, the drive identified, sectors
  read and written, a RESET in the middle of a read (27 of 27 runs).  NOT
  simulated: Kickstart, the driver's own task, a partition being mounted.
  docs/LOG.md, 21 December 2026.

BUILT $DAY from commit $C (syn/a19/build.sh $N), best of eight
placements: seed $S, worst path $BEST ns of 11.75 ns.  The slowest of the eight:
$WORST ns; all eight meet the limit.  $CELLS.

SHA-256:
  $(shasum -a 256 < "$O/$N.bit" | cut -d' ' -f1)  $N.bit
  $(shasum -a 256 < "$O/${N}_flash.bin" | cut -d' ' -f1)  ${N}_flash.bin

EOF
  notice
  } > "$D/$N/README.txt"
done

{
cat <<EOF
a19_ide: the design of ../a16_timing/ with the IDE board ($DAY).
NOT FOR THE BOARD UNTIL STEPS 1 TO 3 OF A7 (../a7/) AND STEP 4 (../a10_1_main/
or ../a16_timing/) HAVE PASSED.  Nothing here has run on hardware.

  a19_1_fpu_fall     the whole design with the FPU and the IDE board  } use the edge
  a19_1_fpu_rise     the same, the other SDRAM edge                   } that step 2 chose
  a19_1_nofpu_fall   the same without the FPU (the fallback)
  a19_1_nofpu_rise
  lide_slot.bin      lide.rom and its notice, the 64 KB for flash address \$100000
  COPYING            the GNU General Public License, version 2: lide.rom's licence

The IDE board: a third autoconfig board (LIV2's RIPPLE numbers) with one ATA
disk, which is the SD card in the module's socket, driven by lide.device 40.12
from the board's ROM.  The ROM is read from the configuration flash (address
\$100000) after power-up; without it there the board is not offered and the
design behaves as ../a16_timing/.  Each directory has the bitstream alone
(.bit), one flash image with the ROM behind the bitstream (_flash.bin) and a
README.txt: what it is, how to load it (which of two ways works is not known
yet), how to test the IDE with your SD card (IMAGE THE CARD AS A BACKUP FIRST),
what to report.  The serial line says b=21 (with the FPU) or b=20 (without).

Two short tests of the module alone are named and not built yet: 0c (the
configuration flash read after configuration, and how the ROM gets into it) and
0d (an SD card in SPI mode).  They fit before these files; the README.txt of
each file says what to try without them.

Built from commit $C of the repository with syn/a19/build.sh and
syn/a19/deliver.sh.

SHA-256:
EOF
( cd "$D" && shasum -a 256 a19_1_*/*.bit a19_1_*/*_flash.bin lide_slot.bin COPYING | sed 's/^/  /' )
echo
notice
} > "$D/README.txt"
ls -la "$D" "$D"/a19_1_*
