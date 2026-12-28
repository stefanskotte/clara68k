#!/bin/bash
# syn/carol/deliver.sh: the hand-over folder of the Carol68k bitstreams of syn/carol/build.sh (row A20, session
# S10).  Each file gets a folder that is a complete package (CLAUDE.md: "Every hand-over folder is a complete
# package"): the bitstream, the flash image with lide.rom behind it, lide.rom's notice, its licence's text and
# its unopened source archive, the floppy images its tests need, and a README.txt for a tester who has neither
# the owner nor this repository at hand.  From the repository root:
#   syn/carol/deliver.sh [DEST]      (default build/handover/carol68k_1, inside the worktree: the coordinator
#                                     copies it to where it is handed over from; this script sends nothing)
#   NAMES="..."   the files (default: the four of session S10); each must be built to its end by
#                 syn/carol/build.sh, and is CHECKED AGAIN here before a byte is copied (prove, below)
#   LIDE=   lide.rom of Release-40.12 (default: the copy under ~/Devel/m68k-docs/ide/)
#   SRC=    the author's source archive of that release.  IT IS COPIED AS A FILE AND ITS SHA-256 IS CHECKED;
#           it is never extracted, listed or read (CLAUDE.md, the sources for row A12)
#   GPL2=   the text of the GNU General Public License, version 2 (default: the copy in the folder of test 0c)
#   DISKS=  where the project's own floppy images are (default ~/Devel/cleanroom-68020-bitstreams): fpucheck
#           (tools/fpu/check) and the two MMU probes (tools/mmu/probe, probe2), the very files that ran on the
#           owner's A1200; each is taken by its SHA-256.  AIBB's disk is NOT taken: the owner's copy has
#           libraries of Commodore's on it (docs/LOG.md, O-331).
# Nothing of lide.rom, of its source or of any bitstream enters this repository.
set -e -o pipefail
export PATH="$PWD/.venv/bin:$HOME/Devel/cleanroom-68020/.venv/bin:/opt/homebrew/bin:$PATH"
D=${1:-build/handover/carol68k_1}
NAMES=${NAMES:-carol68k_030_fpu_rise carol68k_030_fpu_fall carol68k_020_fpu_rise carol68k_020_fpu_fall}
ROOT=${CAROL_OUT:-build/carol}
LIDE=${LIDE:-$HOME/Devel/m68k-docs/ide/lide-release-40.12/lide.rom}
SRC=${SRC:-$HOME/Devel/m68k-docs/ide/lide-src-40.12/lide.device-Release-40.12.tar.gz}
GPL2=${GPL2:-$HOME/Devel/cleanroom-68020-bitstreams/a7/a7_0c_flash/COPYING}
DISKS=${DISKS:-$HOME/Devel/cleanroom-68020-bitstreams}
sha() { shasum -a 256 < "$1" | cut -d' ' -f1; }
[ "$(sha "$SRC")" = 5c66a7195d5061afa4657a9ebc234aebe258c38a5d84f2225b66b731451f8baf ] || { echo "$SRC is not the source archive of Release-40.12"; exit 1; }
[ "$(sha "$LIDE")" = e151f10b75678537ab93144d80c26bf3dde2aabad1305d64428f95974b893b37 ] || { echo "$LIDE is not lide.rom of Release-40.12"; exit 1; }
head -3 "$GPL2" | grep -q "Version 2, June 1991" || { echo "$GPL2 is not the GPL, version 2"; exit 1; }
# the project's own disks, by SHA-256 (fpucheck's are docs/PLAN.md's, step 4; the probes' are the files that ran on the chip)
disk() { [ "$(sha "$DISKS/$1")" = "$2" ] || { echo "$DISKS/$1 is not the file this script knows (SHA-256)"; exit 1; }; }
disk a10_1_main/fpucheck/fpucheck.adf 4fc8675c9ef98c5a7e0723ce50d51d2b33ce49e38784237e9461db96737b04ee
disk a10_1_main/fpucheck/fpucheck     5fa873d54fe7c8f61972633ccd43b1ced346369a71cca4ea7f34dab5d9e90d14
disk a15_probe/mmuprobe.adf           e41520f9e94e9b4a1261ead5ff2cd52bdbafdc06efe2cf7393f88353b7eb4d0e
disk a15_probe/mmuprobe               6729d1fa92c6d3e0dd06d6f4941db52c9d8c6ea0b448f451c6177c82e912c022
disk a20_probe2/mmuprobe2.adf         e51bca7b5d84b54b024f8b1ae42f4d0c10facb436d663998972566b0cd5d7255
disk a20_probe2/mmuprobe2             6d5822f2a4ac98bcdb86d117549ea18d321f80492328f45d127503d5bb52f35b

# prove NAME: everything that says a built file is what its name says, checked again from the files themselves.
# A wrong processor, a wrong bus timing pair, a wrong edge, a file that was not placed with the margin, a
# bitstream that is not the placement's, or pins that were not checked: any of them stops the hand-over.
prove() {
  local N=$1 O=$ROOT/$1 S W
  case $N in carol68k_030_fpu_rise|carol68k_030_fpu_fall|carol68k_020_fpu_rise|carol68k_020_fpu_fall) ;; *) echo "$N is not a file this script hands over"; return 1 ;; esac
  [ -f "$O/result.txt" ] && [ -f "$O/$N.bit" ] && [ -f "$O/${N}_flash.bin" ] || { echo "$N is not built to its end (syn/carol/build.sh $N)"; return 1; }
  case $N in carol68k_030_*) [ "$(cat "$O/cpu.txt")" = 030 ] ;; *) [ "$(cat "$O/cpu.txt")" = 020 ] ;; esac || { echo "$N was synthesised as another processor ($O/cpu.txt)"; return 1; }
  python3 syn/carol/idcheck.py "$N" "$O/yosys.log" > "$O/id.again" || { cat "$O/id.again"; return 1; }
  [ "$(cat "$O/id.again")" = "$(head -1 "$O/id.txt")" ] && [ "$(sed -n 's/^netlist //p' "$O/id.txt")" = "$(sha "$O/net.json")" ] || { echo "$N: id.txt does not belong to this name, log and netlist"; return 1; }
  grep -q '^pins ok' "$O/pins.txt" || { echo "$N: the pins were not checked"; return 1; }
  S=$(sed -n 's/^seed //p' "$O/result.txt"); W=$(sed -n 's/^worst \([0-9.]*\) ns.*/\1/p' "$O/result.txt")
  python3 -c "import json, sys; r = json.load(open(sys.argv[1])); w = max(1000 / v['achieved'] for v in r['fmax'].values()); sys.exit(0 if w <= 11.25 + 1e-9 and abs(w - float(sys.argv[2])) < 0.006 else 'the placement of seed $S has %.2f ns, result.txt says %s; 11.25 ns is the most a file for a board may have' % (w, sys.argv[2]))" "$O/report_$S.json" "$W" || return 1
  # the bitstream is the placement's: packed again from the router's file it must be the same bytes
  ecppack --compress --input "$O/s$S.config" --bit "$O/again.bit" 2> /dev/null
  [ "$(sha "$O/again.bit")" = "$(sha "$O/$N.bit")" ] && [ "$(sha "$O/$N.bit")" = "$(sed -n 's/^bit //p' "$O/result.txt")" ] || { echo "$N.bit is not the bitstream of seed $S's placement"; return 1; }
  rm -f "$O/again.bit" "$O/id.again"
  # the flash image: this bitstream at 0, lide.rom at \$100000
  [ "$(sha "$O/${N}_flash.bin")" = "$(sed -n 's/^flash //p' "$O/result.txt")" ] && [ "$(head -c $(($(wc -c < "$O/$N.bit"))) "$O/${N}_flash.bin" | shasum -a 256 | cut -d' ' -f1)" = "$(sha "$O/$N.bit")" ] || { echo "${N}_flash.bin does not begin with $N.bit"; return 1; }
  python3 -I tools/ide/mkflash.py --check "$O/${N}_flash.bin" | grep -q "lide.rom at \$100000, Release-40.12" || { echo "${N}_flash.bin has no lide.rom of Release-40.12 at \$100000"; return 1; }
}
if [ "$1" = prove ]; then shift; for N in "$@"; do prove "$N" && echo "proved: $(head -1 "$ROOT/$N/id.txt" | sed 's/^id ok: //')" || exit 1; done; exit 0; fi
for N in $NAMES; do prove "$N" || { echo "NOTHING WAS WRITTEN"; exit 1; }; done

C=$(git rev-parse --short HEAD)
RTL=$(git log -1 --format=%h -- rtl)
DAY=$(date "+%-d %B %Y")
mkdir -p "$D"
for N in $NAMES; do
  O=$ROOT/$N; P="$D/$N"; rm -rf "$P"; mkdir -p "$P/fpucheck"
  cp "$O/$N.bit" "$P/"
  cp "$O/${N}_flash.bin" "$P/${N}_flash.bit"
  cp "$O/${N}_flash.bin" "$P/${N}_flash.bin"
  python3 -I tools/ide/mkflash.py --rom "$LIDE" --slot -o "$P/lide_slot_100000.bin" > /dev/null
  python3 -I -c 'import sys; b = open(sys.argv[1], "rb").read()[0x108000:]; open(sys.argv[2], "wb").write(b[:b.index(b"\xff")])' "$O/${N}_flash.bin" "$P/LIDE_NOTICE.txt"
  cp "$GPL2" "$P/COPYING"
  cp "$SRC" "$P/lide.device-Release-40.12.tar.gz"
  cp "$DISKS/a10_1_main/fpucheck/fpucheck.adf" "$DISKS/a10_1_main/fpucheck/fpucheck" "$P/fpucheck/"
  case $N in *_fall) E="falling"; EN=fall; ID=13C4; OE=${N/_fall/_rise} ;; *) E="rising"; EN=rise; ID=13E4; OE=${N/_rise/_fall} ;; esac
  S=$(sed -n 's/^seed //p' "$O/result.txt"); BEST=$(sed -n 's/^worst \([0-9.]*\) ns.*/\1/p' "$O/result.txt")
  WORST=$(grep '^seed' "$O/seeds.txt" | sed 's/.*IO_IN \([0-9.]*\) ns.*/\1/' | sort -n | tail -1)
  NSEED=$(grep -c '^seed' "$O/seeds.txt")
  MISS=$(grep -c 'MISSES ITS CLOCK' "$O/seeds.txt" || true)       # placements that do not meet the limit (never the one used)
  if [ "$MISS" = 0 ]; then ALL="all $NSEED meet the limit"; else ALL="$MISS OF THE $NSEED DOES NOT MEET THE LIMIT (not the one in this file, which meets it)"; fi
  CELLS=$(sed -n 's/^cells \(.*\)/\1/p' "$O/result.txt")
  if [ "${N#carol68k_030}" != "$N" ]; then
    # ------------------------------------------------------------------ Carol68k 030
    B=73; OTHER=${N/_030_/_020_}
    mkdir -p "$P/mmuprobe/chip"
    cp "$DISKS/a15_probe/mmuprobe.adf" "$DISKS/a15_probe/mmuprobe" "$DISKS/a20_probe2/mmuprobe2.adf" "$DISKS/a20_probe2/mmuprobe2" "$P/mmuprobe/"
    cp tools/mmu/probe2/check.py "$P/mmuprobe/check.py"
    cp tools/mmu/board_compare.py "$P/mmuprobe/compare.py"
    cp tb/mmu30/cmp_chip.py tb/mmu30/explained_s8.txt tb/mmu30/explained2_s8.txt "$P/mmuprobe/"
    cp tests/mmu/chip/run1/mmuprobe.txt "$P/mmuprobe/chip/mmuprobe.txt"
    cp tests/mmu/chip/probe2/run1/mmuprobe2.txt "$P/mmuprobe/chip/mmuprobe2.txt"
    WHAT="Carol68k 030: a 68030 with its MMU, a 68882 FPU and an IDE disk"
    PROC="a 68030 with a working MMU"
    NAMES3="a 68030, an MMU (shown as 68030 or \"MMU: yes\"), and a 68882 FPU"
    ATTN="AttnFlags 8037: exec 40 found a 68030 and a 68882"
  else
    # ------------------------------------------------------------------ Carol68k 020
    B=71; OTHER=${N/_020_/_030_}
    WHAT="Carol68k 020: a 68020, a 68882 FPU and an IDE disk"
    PROC="a 68020"
    NAMES3="a 68020, NO MMU, and a 68882 FPU"
    ATTN="AttnFlags 8033: exec 40 found a 68020 and a 68882"
  fi
  {
  cat <<EOF
$N
$WHAT,
for an Amiga 500 or 500+ with the Base64 board.
Carol68k: a clean-room 68020/68030 core for the Amiga.

RESULT: not run yet.  THIS FILE HAS NEVER RUN ON ANY BOARD.

WHAT HAS RUN ON A BOARD, AND WHAT HAS NOT  (as of $DAY)
  Has run, on one Base64 Rev C in an A500 (PAL, Kickstart 3.1, 512 KB of
  Chip RAM):
    - the pin test and the SDRAM test (steps 1 and 2), the SDRAM with both
      edges;
    - a 68020 build WITHOUT the FPU and WITHOUT the IDE disk, with the same
      68000 bus timing as this file and the rising SDRAM edge: 10 of 10 cold
      starts, 12 of 12 resets, floppy boots, Workbench 3.1, and xSysInfo:
      32,946 Dhrystones, 18.75 MIPS, memory lines 2.04, 26.19 and 2.71 MB/s.
  Has NOT run on any board, only in simulation:
    - the 68030 and its MMU;
    - the FPU;
    - the IDE disk on the SD card, and reading its ROM from the flash;
    - this file and every other file in this package.
  So anything below can go wrong, and a point that goes wrong is a result.

WHAT IT IS
  The whole design in the FPGA, in place of the Amiga's 68000:
  $PROC, a 68882 FPU, 8 MB + 16 MB of fast RAM,
  instruction and data caches, and a third autoconfig board: an IDE
  controller with one disk,
  which is the micro SD card in the module's own socket (to the Amiga it
  looks like LIV2's RIPPLE IDE card, manufacturer 5194, product 7, with
  lide.device 40.12 in its ROM).  The system clock is 12 times the Amiga's
  (85.13 MHz).
  This is the file for the $E edge of the SDRAM.  USE THE EDGE THAT THE
  SDRAM TEST (step 2) CHOSE on your board.  If both edges passed there, start
  with _rise: it is the edge the board run above used.
  $OE is the same design for the other edge.
  $OTHER is the same design with the other processor
  ($( [ $B = 73 ] && echo "a 68020, no MMU" || echo "the 68030 with its MMU" )): the comparison on the same bench, to tell a fault
  of the 68030 and its MMU from a fault of the rest, and for the benchmarks
  side by side.

THE FILES IN THIS FOLDER
  $N.bit
        the bitstream alone.  IT WORKS WITHOUT THE FLASH IMAGE, with one thing
        missing: the IDE board is not offered (see "THE PLAIN .bit" below).
  ${N}_flash.bit
        the bitstream with lide.rom behind it at \$100000 (1,114,112 bytes):
        the whole content of the flash in one file.
  ${N}_flash.bin
        the same bytes under another name, in case the drive looks at the name.
  lide_slot_100000.bin
        only what belongs at \$100000 (65,536 bytes), for way 2 below.
  fpucheck/fpucheck.adf, fpucheck/fpucheck
        this project's FPU check: a floppy image that starts by itself, and
        the program alone.
EOF
  [ $B = 73 ] && cat <<EOF
  mmuprobe/mmuprobe.adf, mmuprobe/mmuprobe2.adf  (and the programs alone)
        this project's two MMU probes: floppy images that start by themselves.
  mmuprobe/compare.py, check.py, cmp_chip.py, explained_s8.txt,
  explained2_s8.txt, chip/
        the comparison of a probe's result with what a real MC68030 answered
        (chip/: the real chip's two result files).  Python 3, Windows or Mac.
EOF
  cat <<EOF
  LIDE_NOTICE.txt, COPYING, lide.device-Release-40.12.tar.gz
        see "LICENCE" at the end.
  README.txt   this text.
  Not in this folder, to be fetched by you: xSysInfo or SysInfo, AIBB 6.5
  (Aminet, util/moni/AIBB_65.lha)$( [ $B = 73 ] && echo ", the MMU libraries (Aminet,
  util/libs/MMULib.lha) and WHDLoad (whdload.de)" ).

WHAT YOU NEED
  - The Amiga 500 or 500+ with the Base64 board and the iCESugar-Pro module
    in which steps 1 to 3 (pins, SDRAM, the full adapter) have passed;
    Kickstart 3.1 first.
  - A computer (Windows or Mac) and the USB-C lead.
    THE MODULE MUST BE OUT OF THE AMIGA WHEN IT IS ON A NORMAL USB LEAD.
    NEVER BOTH SUPPLIES AT ONCE: the Amiga's 5 V and the USB's 5 V would feed
    each other.  Take the module out, load it on USB, unplug USB, put it back.
    The serial text (below) can only be seen while the module runs in the
    Amiga, so only with a USB lead whose 5 V wire is cut (data and ground
    only).  If you have no such lead, leave the serial points out and say so.
  - A way to boot floppy images: a floppy emulator (Gotek, WebFloppy) or real
    disks written from the images.  The images must NOT be write-protected:
    the tests write their results onto them.
  - For the IDE disk, later: a micro SD card that holds Amiga partitions
    (an "RDB" partition table), AND A BACKUP IMAGE OF IT.

HOW TO LOAD A FILE (the module out of the Amiga, on USB)
  1. Plug the module into USB.  A drive named iCELink appears.
  2. Close the serial program if one is open (an open port has twice given a
     FAIL.TXT, "The transfer timed out", and an empty FPGA with only the red
     LED lit; then copy again with the port closed).
  3. Copy the file onto the iCELink drive:
       Windows:  drag it onto the drive in Explorer, or in a command window
                 copy ${N}.bit E:\\      (E: being the iCELink drive)
       Mac:      cp ${N}.bit /Volumes/iCELink/
  4. Wait until the copy is done and the drive has come back (it disappears
     and returns; up to a minute).  If a file FAIL.TXT appears on the drive,
     open it and note what it says.
  5. Unplug USB, put the module back into the Amiga, switch the Amiga on.

THE PLAIN .bit AND THE FLASH IMAGE
  Start with the plain $N.bit: everything up to the IDE
  disk (points 1 to $( [ $B = 73 ] && echo 6 || echo 4 ) below) needs nothing else.
  The IDE board's ROM (lide.rom) is not inside the FPGA.  After power-up the
  FPGA looks for it in the module's flash chip at address \$100000.  IF IT IS
  NOT THERE, THE IDE BOARD IS NOT OFFERED: Kickstart sees two boards (5194/13,
  the fast RAM, and 5194/14, the control board) and not the third (5194/7), no disk
  appears, and everything else is as with the ROM.  The serial line then
  says ide=0:00.  (Simulated for this design: without the ROM the processor
  runs the same clocks as a build that has no IDE board at all.)
  For the disk the flash must hold both: the bitstream at 0 and lide.rom at
  \$100000.  Which way of loading does that is not known yet (nothing says
  whether the iCELink drive takes a file longer than a bitstream, nor whether
  loading a plain .bit later wipes what lies at \$100000):
  Way 1.  Load ${N}_flash.bit.  If the drive refuses it, load
          ${N}_flash.bin.  If the serial line then shows ide=8 or
          more in its first digit, or the board 5194/7 appears, this is it.
  Way 2.  If not: write lide_slot_100000.bin to the flash at address 0x100000
          once with the module maker's tool icesprog (github.com/wuxx/icesugar):
            icesprog -w -o 0x100000 lide_slot_100000.bin
          (see icesprog -h; we have not tried this command), then load
          $N.bit as usual.
  After any later load of any bitstream, look again whether the IDE board is
  still there.  If it has gone, loading a bitstream wipes the ROM, and way 1
  or way 2 must be repeated each time.

THE LEDS
  green  blinks four times after power-up, then stays dark (builds with
         the disk; without it, it blinks for ever).
  blue   on: the processor is out of reset.  Off during a reset.
  red    off.  On: the processor has halted, or the clock slipped.

THE SERIAL TEXT (115,200 baud, 8 data bits, no parity, 1 stop bit)
  Only with the cut lead (above), the module in the running Amiga.
  Windows:  Device Manager, "Ports (COM & LPT)": a "USB Serial Device (COMn)".
            With PuTTY: connection type Serial, line COMn, speed 115200.  To
            keep the text: Session, Logging, "All session output".
  Mac:      ls /dev/cu.usbmodem*      then      screen -L NAME 115200
            (-L writes the text into the file screenlog.0; leave screen with
            Ctrl-A, then K, then Y).
  A heading, then two lines every second.  The first begins
      S t=0012 id=$ID b=$B lock=1 slip=0 run=1 halt=0 ...
  id=$ID  the 68000 bus timing of this file (13) and its SDRAM edge.
  b=$B     THIS design: 7 = with the IDE board (a read of its status held while the disk is busy); $( [ $B = 73 ] && echo "3 = the 68030 with its MMU," || echo "1 = the 68020," )
           with the FPU.  ($( [ $B = 73 ] && echo "b=71 would be the 68020 file." || echo "b=73 would be the 68030 file." ))
  Good is lock=1 slip=0 run=1 halt=0 late=0 sd=1.  At the line's end:
      ... ide=E:EA cmd=C4 sdc=01 sp=D
  ide=f:bb  f is a sum: 8 the ROM was found in the flash; 4 Kickstart has
            configured the board; 2 an SD card was found; 1 the card is
            still being started.  bb is the board's address (EA = \$EA0000).
            ide=0:00: no ROM in the flash (the plain .bit).
  cmd=      the last command the driver gave the disk.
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
  64 bus cycles.  Send it.  Keys (no Enter): s status now, d the last 64 bus
  cycles, D the last 512, r record again, c counters to zero, ? the heading.
  Nothing you type can disturb the Amiga.

A KNOWN ALERT THAT IS PROBABLY NOT THIS DESIGN'S
  On the A500 of the board run above, now and then an alert "8000 0000" with
  task 00203290 appears at the start.  That machine's CIA A time-of-day
  counter is faulty (it is the same with a real 68000 in the socket); that
  this causes the alert is likely, not proven.  IF YOU SEE AN ALERT AT THE
  START, NOTE ITS NUMBERS, THE TASK, AND WHEN IT CAME (cold start or reset,
  with or without a disk, how many starts in how many tries).

THE TESTS, IN THIS ORDER
  Stop at the first point that fails and send: which point, the LEDs, the
  screen (its colour, any alert's numbers), and the serial text if you have
  it.  For every point: which file was loaded and which Kickstart.

  1. COLD STARTS AND RESETS (the plain .bit, no floppy, no SD card).
     Ten cold starts (power off for ten seconds, on) and ten resets
     (Ctrl-Amiga-Amiga).
     Expected: Kickstart's "insert disk" picture every time; green blinks,
     blue on, red off.
     Report: how many of ten each; any alert (see above); anything else.

  2. THE SERIAL LINE (only with the cut lead).
     Expected: id=$ID b=$B lock=1 slip=0 run=1 halt=0 late=0 sd=1, and
     ide=0:00 with the plain .bit.
     Report: one S line, and any block "T reason=" to "T end".

  3. WHAT THE AMIGA SAYS IT IS.  Boot Workbench 3.1 from floppy.  Run
     ShowConfig (Workbench's Tools or C: drawer), and xSysInfo or SysInfo.
     Expected: $NAMES3;
     boards 5194/13 (8 MB of fast RAM) and 5194/14 (the Base64's own
     control board); fast RAM: 8 MB, and 16 MB more at \$08000000.
     Benchmarks: for comparison, the 68020 build without the FPU on the
     board above gave 32,946 Dhrystones and 18.75 MIPS in xSysInfo.
     Report: the processor line of each program, word for word (a photo is
     fine), the boards, the memory, and the benchmark numbers.

  4. THE FPU: fpucheck.  Boot fpucheck/fpucheck.adf (it starts by itself and
     takes a few seconds), or run fpucheck/fpucheck from a Shell.
     It runs 111 floating-point instructions whose answers were taken from a
     real MC68882, and times ten small loops.
     Expected on the screen:
         $ATTN
         FNOP: runs. There is an FPU
         FSAVE: frame 1F38, a 68882's idle frame | OK
         Cases: 111 of 111 as the real 68882
         RESULT: the FPU is there and every answer is right
         END
     (The AttnFlags number depends on the Kickstart; the words behind it
     count.)
     Report: the file fpucheck.txt from the floppy (it ends with END), or a
     photo.  If cases are wrong: run it twice more and send all three files.
EOF
  if [ $B = 73 ]; then cat <<EOF

  5. THE MMU: the two probes.  Boot mmuprobe/mmuprobe.adf from the floppy
     alone (no hard disk, no SetPatch, no MMU tools), leave it alone until
     it says "Done." (it runs its set twice; 5 to 25 minutes a run, most of
     it the floppy; the screen stands still for seconds at a time).  Then
     the same with mmuprobe/mmuprobe2.adf.  Each asks the processor several
     hundred questions about its MMU and its bus error frames and writes
     the answers to text files on its floppy (run1 and run2: mmuprobe.txt;
     mmuprobe2.txt and mmuprobe2.bak).  Address translation is switched on
     only for moments and only for addresses from \$80000000 up, which
     nothing in the machine uses.
     Expected: both run to "Done."; every result file ends with a line END.
     Many lines saying "Different" or "Information" are normal.
     HOW THE RESULTS ARE COMPARED.  The same two disks ran on a real
     MC68030 (an A1200 with a 50 MHz 68030 card); its answers are in
     mmuprobe/chip/.  Take the files off the floppy image with xdftool
     (part of amitools: "pip install amitools"):
         mkdir back
         xdftool mmuprobe.adf unpack back
     then:
         Mac:      python3 mmuprobe/compare.py back/MMUPROBE/run1/mmuprobe.txt
         Windows:  py mmuprobe\\compare.py back\\MMUPROBE\\run1\\mmuprobe.txt
     and the same for mmuprobe2.txt (for it, "python3 mmuprobe/check.py
     back/MMUPROBE2" first checks every line's check sum).  compare.py
     prints, for each group of questions, how many answers are the same as
     the real chip's, how many differ in a known and explained way, and how
     many differ.  In simulation this design gives:
         mmuprobe:   539 cases, 505 the same as the chip, 34 explained, 0 differ
         mmuprobe2:  233 cases, 182 the same as the chip, 51 explained, 0 differ
     The explained ones are where this design is built differently on
     purpose (its translation cache has 512 entries, the chip's 22; bits
     that the manual leaves undefined; and the like: explained_s8.txt and
     explained2_s8.txt name each).  compare.py has met the files of ONE
     board (the owner's A500, 26 December 2026): both passed.  On a board
     it also prints a line "rerun bits of words still on their way ..."
     with a few case names (eight and three on that board): in those the
     fault came before the next instruction words had arrived from memory,
     which the manual allows and a program cannot tell; which cases they
     are depends on where the probe was loaded.  If compare.py says FAIL,
     or will not run, that is a reason to send the files, not a verdict.
     Report: both floppy images as they are after the runs (simplest), and
     what compare.py printed.  If a probe stops or the machine hangs: the
     LAST case name on the screen (a photo), then send the image anyway.

  6. AIBB 6.5 (Aminet, util/moni/AIBB_65.lha), from your Workbench.
     Expected on its main screen: CPU 68030, FPU 68882, MMU 68030.
     Run all tests ("All Tests | Make Module" in the menu Special) with
     68020 code and "CP Math" (FPU code) set for the "You" row.
     Report: the main screen, the numbers of all 20 tests (the log file or
     photos), and any test that stops or draws a wrong picture (BeachBall
     draws a shaded ball).

  7. THE IDE DISK.  Now the flash image (above), and the SD card.
EOF
  else cat <<EOF

  (The MMU probes are not for this file: a 68020 has no MMU.  They would
  say "needs a 68030" and run nothing.)

  5. AIBB 6.5 (Aminet, util/moni/AIBB_65.lha), from your Workbench.
     Expected on its main screen: CPU 68020, FPU 68882, MMU NONE.
     Run all tests ("All Tests | Make Module" in the menu Special) with
     68020 code and "CP Math" (FPU code) set for the "You" row.
     Report: the main screen, the numbers of all 20 tests (the log file or
     photos), and any test that stops or draws a wrong picture.

  6. THE IDE DISK.  Now the flash image (above), and the SD card.
EOF
  fi
  cat <<EOF
     BACK UP THE CARD FIRST.  BEFORE THE CARD GOES INTO THE MODULE, MAKE AN
     IMAGE OF THE WHOLE CARD ON A COMPUTER AND CHECK THAT THE IMAGE FILE HAS
     THE CARD'S SIZE.  This design writes to the card whenever the Amiga
     writes to the disk, it has never run on hardware, and it does not check
     the card's check sums.
       Windows:  an imaging program, for example Win32 Disk Imager: choose a
                 file name, choose the card's drive letter, "Read".
       Mac:      diskutil list          (find the card by its size; say it
                                         is disk4.  CHECK THE NUMBER TWICE)
                 diskutil unmountDisk /dev/disk4
                 sudo dd if=/dev/rdisk4 of=card-backup.img bs=1m
     The card goes into the module's socket BEFORE the Amiga is switched on
     (the FPGA looks for it once, at power-up), and is not pulled while the
     Amiga is on.
     a. Without a card: the Amiga starts as before, with no extra wait; the
        board 5194/7 is there (serial: ide=C:.., sdc=02).
     b. With the card: Kickstart shows or boots the card's partitions (boot
        menu: both mouse buttons at a reset).  Serial: ide=E:.., sdc=01 or 03.
     c. Reading: list drawers, read large files, compare a file with a copy
        whose check sum you know.
     d. Writing (only with the backup made): copy a file of some megabytes
        onto the card, reset, read it back and compare.  Copy and delete a
        drawer with many small files.  Serial: sdc='s first digit must still be 0.
     e. Boot from the card: three cold starts, three resets.
     f. Afterwards: the card back in the computer; does it still read?
     Expected speed, from simulation only: about 1.2 MB/s reading and
     1.0 MB/s writing (the card is driven the simple way, one data line).
     Report: what each of a to f did; any requester or error; the card's
     make and size; the S line after d.
EOF
  [ $B = 73 ] && cat <<EOF

  8. THE MMU PROGRAMS.  Only after point 5 has run to its end.
     a. mmu.library 47.x with 68030.library (Aminet, util/libs/MMULib.lha),
        installed as its guide says.  Run MuScan.
        Expected: it prints the memory map; no crash.
     b. MuForce.  Expected: it starts; a deliberate read of address 0 (for
        example from a monitor, or a program known to do it) is reported
        and the system goes on.
     c. MuGuardianAngel.  Expected: it starts; a deliberate write past an
        allocation is reported.
     d. MuFastZero, MuFastRom, MuMove4K: each starts, the system stays up,
        and MuScan shows the change.
     e. MuProtectModules, MuRedox, MuOmniSCSIPatch, MuLockLib: each starts
        and the system stays up.
     f. WHDLoad with its MMU use on (its default on a 68030): three
        installed games of your choice start, play, and quit back to
        Workbench.
     g. The IDE disk under mmu.library: a file copy with a check sum.
     Report for each: started or not, what it printed, any alert's numbers,
     and for WHDLoad which games and what happened.
     None of these programs has run on this design, not even in simulation.
EOF
  cat <<EOF

  Anything that gets warm: switch off at once and say so.

SIMULATED, AND NOT
  Simulated: the processor against a reference emulator, instruction by
  instruction$( [ $B = 73 ] && echo "; the MMU against what the real chip answered (the two
  probes run to their end in simulation with the numbers above)" ); the FPU
  against a model checked with a real 68882's answers; the whole design
  with a model of the Amiga's bus, and the first 4.7 seconds of Kickstart
  3.1 on it, in a build without the FPU and without the IDE board (exec,
  its libraries and devices come up$( [ $B = 73 ] && echo ";
  exec finds a 68030" )); lide.rom's own loader and drive routines on this
  design with a model of the card (the board found, the ROM read, the drive
  identified, sectors read and written).
  NOT simulated: Workbench; any program named above$( [ $B = 73 ] && echo " other than the two
  probes (fpucheck's 111 cases were simulated on the 68020's core); the MMU
  libraries; WHDLoad" || echo " other than the 111
  cases of fpucheck" ); Kickstart mounting a partition of the card; a real SD
  card; the FPU$( [ $B = 73 ] && echo ", the disk and the MMU" || echo " and the disk" ) all in use at once under an operating
  system.

BUILT $DAY
  The design's source is that of commit $RTL of the Carol68k project,
  the build scripts those of commit $C
  (syn/carol/build.sh $N, syn/carol/deliver.sh).
  The best of $NSEED placements: seed $S, worst path $BEST ns of 11.75 ns;
  the slowest of them $WORST ns; $ALL.
  Cells: $CELLS.

LICENCE
  ${N}_flash.bit, ${N}_flash.bin and
  lide_slot_100000.bin contain lide.rom, Release-40.12, unchanged: the ROM of
  lide.device, by Matt Harlum (LIV2) and its contributors.  It is free
  software under the GNU General Public License, version 2 only, and comes
  with ABSOLUTELY NO WARRANTY.
    LIDE_NOTICE.txt   the notice that is also stored in the image, behind
                      the ROM
    COPYING           the licence's text
    lide.device-Release-40.12.tar.gz
                      the complete source code of that release, as its
                      author published it (github.com/LIV2/lide.device, tag
                      Release-40.12), unopened and unchanged
  If you pass any of the three files on, pass these three files on with it.
  The rest of each image (the bitstream) is a separate work of the Carol68k
  project and not part of lide.device; it is handed to you for testing.
  $N.bit contains nothing of lide.device.
  The floppy images$( [ $B = 73 ] && echo ", the probes, the comparison programs and the chip's
  result files" || echo " and fpucheck" ) are this project's own work, handed to you for testing.

SHA-256  (Windows: certutil -hashfile FILE SHA256     Mac: shasum -a 256 FILE)
EOF
  ( cd "$P" && for f in $(find . -type f ! -name README.txt | sed 's|^\./||' | sort); do echo "  $f"; echo "    $(shasum -a 256 < "$f" | cut -d' ' -f1)"; done )
  echo "  lide.rom, the 32,768 bytes at \$100000 of the images"; echo "    $(sha "$LIDE")"
  } > "$P/README.txt"
done

{
cat <<EOF
carol68k_1: the first bitstreams of Carol68k with the 68030, its MMU, the FPU
and the IDE disk ($DAY).
Carol68k: a clean-room 68020/68030 core for the Amiga.

RESULT: not run yet.  NO FILE HERE HAS RUN ON ANY BOARD.

For an Amiga 500 or 500+ with the Base64 board and the iCESugar-Pro module,
after steps 1 to 3 (pins, SDRAM, the full adapter) have passed in it.

EOF
for N in $NAMES; do
  case $N in
    carol68k_030_fpu_rise) echo "  $N   Carol68k 030: the 68030 with its MMU, the FPU, the IDE disk.  START HERE" ;;
    carol68k_030_fpu_fall) echo "  $N   the same for the other SDRAM edge" ;;
    carol68k_020_fpu_rise) echo "  $N   Carol68k 020: the same design with the 68020 (no MMU): the comparison" ;;
    carol68k_020_fpu_fall) echo "  $N   the same for the other SDRAM edge" ;;
  esac
done
cat <<EOF

Use the SDRAM edge that step 2 chose on your board (_rise or _fall).  If both
passed there, use _rise: it is the edge that has run a full design on a board.

Each folder is complete by itself: the bitstream alone, the flash image with
lide.rom behind the bitstream (as .bit and as .bin), the 64 KB for flash
address \$100000 alone, lide.rom's notice, its licence (COPYING) and its
unopened source archive, the floppy images of this project's own tests (the
FPU check; for the 68030 the two MMU probes with the program that compares
their results with a real chip's), and a README.txt that says what the file
is, what has and has not run on a board, what you need, how to load it
(Windows and Mac), and one order of tests with what is expected and what to
report for each.

On the serial line the files say:
  carol68k_030_fpu_rise  id=13E4 b=73        carol68k_030_fpu_fall  id=13C4 b=73
  carol68k_020_fpu_rise  id=13E4 b=71        carol68k_020_fpu_fall  id=13C4 b=71

What has run on a board so far (one Base64 Rev C in an A500, Kickstart 3.1):
the pin and SDRAM tests, and a 68020 build without the FPU and without the
IDE disk, with the same bus timing as these files and the rising SDRAM edge
(10 of 10 cold starts, 12 of 12 resets, Workbench 3.1, 32,946 Dhrystones in
xSysInfo).  The 68030, its MMU, the FPU and the IDE disk have only been
simulated.

Do not load files from older folders (names starting a10_1_, a16_1_, a19_1_,
a7_3_full, a7_3_lat4, a7_3_ofs4): they have an older bus timing that did not
start Kickstart on a board.

lide.rom (in every *_flash.bit, *_flash.bin and lide_slot_100000.bin) is the
ROM of lide.device, by Matt Harlum (LIV2) and its contributors, free software
under the GNU General Public License, version 2 only, with ABSOLUTELY NO
WARRANTY; its source: github.com/LIV2/lide.device, tag Release-40.12, and the
archive in each folder.  Pass COPYING, LIDE_NOTICE.txt and the archive on
with any of those files.

The design's source is that of commit $RTL; built with syn/carol/build.sh and
syn/carol/deliver.sh of commit $C.

SHA-256 of every file: SHA256SUMS.txt
  (Windows: certutil -hashfile FILE SHA256     Mac: shasum -a 256 FILE)
EOF
} > "$D/README.txt"
( cd "$D" && find . -type f ! -name SHA256SUMS.txt | sed 's|^\./||' | sort | xargs shasum -a 256 ) > "$D/SHA256SUMS.txt"
echo "written: $D ($(du -sh "$D" | cut -f1)); $(wc -l < "$D/SHA256SUMS.txt" | tr -d ' ') files"
