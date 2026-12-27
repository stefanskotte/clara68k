#!/bin/sh
# MapROM with real Kickstarts on the whole design (session M1, 27 December 2026), from the repository root:
#   sh tb/maprom/kick.sh image   [NAME]     the image filled by the bench: what the hardware does with a Kickstart
#   sh tb/maprom/kick.sh program [NAME]     the image filled by the program `maprom` itself, started by Kickstart
# The machine is the owner's: b64_top with the 68030, its MMU, the FPU and the IDE board (tb/boot, built with
# MMU=1 FPU=1 IDE=1), Kickstart 3.1 (40.63) in the socket's model, lide.rom in the flash model, an SD card with one
# bootable partition DH0.  The second Kickstart is 3.2.2 for the A500 (47.111).  Both are used by path, as black
# boxes: they are never copied, and the second one is never on a disk image either (in `program` the card holds a
# stand-in file, and the bench gives its sectors the Kickstart's bytes in its own memory: tb_boot's cardrom=).
#
# image: the bench writes 3.2.2 into the SDRAM model where the image is and sets `active`, as a finished load
#   leaves them; then the machine is released from reset.  The script on the card adds a line to a file.
#   Boot 1 must be 3.2.2 from the image: the processor took its reset vectors from the image, exec is 47.x, the
#   socket's ROM answers not one read cycle (only interrupt acknowledges), both fast memories are in exec's list,
#   the IDE board's driver is there and the script ran from the card.  Then the bench pulls RESET (the keyboard
#   reset, as the Amiga does it): boot 2 must be the same again, with `active` still set.
# program: the cold start is Kickstart 3.1 from the socket.  The script on the card runs `maprom` (the state),
#   `maprom CHECK` and `maprom LOAD` on the stand-in file.  The program resets the Amiga: boot 2 must be 3.2.2 from
#   the image.  There the script runs `maprom` again and `maprom OFF`: boot 3 must be 3.1 from the socket, with
#   MapROM off.  Every text the program wrote is read from the card afterwards.
# What a run proves and what it does not is said in tb/maprom/README.md.
# Needs: the two Kickstart images and lide.rom by path, amitools' rdbtool and xdftool, build/maprom/maprom
# (make -C tools/maprom).  Without one of them the test is SKIPPED and says so.
# Time, on one core at about 12 million clocks a minute: image 40 minutes, program about 2.5 hours.
#   KICK= KICK2= LIDE_ROM= BOOT= MAX= ARGS="more settings of tb_boot"
#   JUDGE=1: no run, the verdict on what build/maprom/kick/NAME holds from an earlier run
# The must-fail case: sh tb/maprom/kick.sh image off  with ARGS="mapon=0 endboot=1 endexec=20000000": the image is
# filled and `active` is not set, so Kickstart 3.1 starts: the points of boot 1 fail.
MODE=${1:-image}
N=${2:-$MODE}
KICK=${KICK:-$HOME/Devel/m68k-docs/rom/kick40063.rom}
KSHA=8c8a0cf04f91b88eaf0c4f1126041987067e2286a8ee590bdbae447a8000c5ee
KICK2=${KICK2:-$HOME/Devel/m68k-docs/rom/kick47111_a500.rom}
K2SHA=4d4f2aac986f0ffa8da2ba23c7da3d531a880027ecf36a63ae48352c9cdfd9b4
LIDE=${LIDE_ROM:-$HOME/Devel/m68k-docs/ide/lide-release-40.12/lide.rom}
LSHA=e151f10b75678537ab93144d80c26bf3dde2aabad1305d64428f95974b893b37
BOOT=${BOOT:-build/boot030fpuide}
O=build/maprom/kick/$N
sha() { shasum -a 256 < "$1" | cut -d' ' -f1; }
case $MODE in image|program) ;; *) echo "maprom-kick: image or program"; exit 2;; esac
for f in "$KICK" "$KICK2" "$LIDE"; do [ -f "$f" ] || { echo "maprom-kick $MODE: SKIPPED, no file $f"; exit 0; }; done
[ "$(sha "$KICK")" = $KSHA ] || { echo "maprom-kick: FAIL, $KICK is not Kickstart 3.1 (40.63)"; exit 1; }
[ "$(sha "$KICK2")" = $K2SHA ] || { echo "maprom-kick: FAIL, $KICK2 is not Kickstart 3.2.2 (47.111) for the A500"; exit 1; }
[ "$(sha "$LIDE")" = $LSHA ] || { echo "maprom-kick: FAIL, $LIDE is not Release-40.12"; exit 1; }
command -v rdbtool > /dev/null && command -v xdftool > /dev/null || { echo "maprom-kick $MODE: SKIPPED, rdbtool and xdftool (amitools) are not installed"; exit 0; }
[ -x $BOOT/tb_boot ] || { echo "maprom-kick: FAIL, no $BOOT/tb_boot (make -C tb/boot MMU=1 FPU=1 IDE=1)"; exit 1; }
[ $MODE = image ] || [ -f build/maprom/maprom ] || { echo "maprom-kick: FAIL, no build/maprom/maprom (make -C tools/maprom)"; exit 1; }
if [ -z "$JUDGE" ]; then
mkdir -p $O || exit 1
for f in card.hdf after.hdf part_after.hdf out.txt err.txt; do [ ! -e $O/$f ] || mv $O/$f $O/$f.old; done
# ---- the card: 8,192 sectors (4 MB).  32 blocks of partition table, then the partition's 8,160 blocks
if [ $MODE = image ]; then
  printf 'echo "booted" >>DH0:proof.txt\n' > $O/ss.txt
  FILES=""
  RUN="mapimg=$KICK2 rstwr=1,100000000 endboot=2 endwr=100000000 max=${MAX:-900e6}"
else
  cat > $O/ss.txt <<'END'
if exists DH0:s2
  if exists DH0:s3
    DH0:maprom >DH0:log3.txt
    echo "end" >DH0:end.txt
  else
    echo "3" >DH0:s3
    DH0:maprom >DH0:log2.txt
    DH0:maprom OFF >DH0:off.txt
  endif
else
  echo "2" >DH0:s2
  DH0:maprom >DH0:log1.txt
  DH0:maprom CHECK DH0:kick.rom >DH0:check.txt
  DH0:maprom LOAD DH0:kick.rom >DH0:load.txt
endif
END
  python3 tools/maprom/mkrom.py $O/standin.rom 524288 standin=1 && cp build/maprom/maprom $O/maprom || exit 1
  FILES="+ write maprom maprom + write standin.rom kick.rom"
  RUN="cardrom=$KICK2 endboot=3 endwr=100000000 max=${MAX:-2200e6}"
fi
( cd $O && rm -f rdb.hdf part.hdf &&
  rdbtool rdb.hdf create size=4Mi + init + add size=100% name=DH0 bootable=true dostype=DOS1 > mk.txt 2>&1 &&
  xdftool part.hdf create size=4177920 + format Carol ffs + makedir s + write ss.txt s/startup-sequence $FILES >> mk.txt 2>&1 &&
  ( head -c 16384 rdb.hdf; cat part.hdf ) > card.hdf && rm -f rdb.hdf part.hdf standin.rom ) || { echo "maprom-kick: FAIL, the card's image could not be made"; cat $O/mk.txt; exit 1; }
[ "$(wc -c < $O/card.hdf | tr -d ' ')" = 4194304 ] || { echo "maprom-kick: FAIL, the card's image has the wrong size"; exit 1; }
# ---- the run
nice -n 19 $BOOT/tb_boot "$KICK" gary=56 lide="$LIDE" card=$O/card.hdf cardout=$O/after.hdf $RUN $ARGS > $O/out.txt 2> $O/err.txt
rc=$?
[ $rc = 0 ] || { echo "maprom-kick: FAIL, the bench ended with status $rc"; tail -3 $O/err.txt; exit 1; }
fi
# ---- the verdict
bad=0
say() { if [ "$1" = 0 ]; then echo "pass  $2"; else echo "FAIL  $2"; bad=1; fi; }
# the report of boot B that the bench printed last in that boot, as one block of text
rep() { awk -v b="boot $1:" '/^---- report/ { on = index($0, b) > 0; if (on) t = "" } on { t = t $0 "\n" } /^---- end of report/ { on = 0 } END { printf "%s", t }' $O/out.txt; }
has() { echo "$1" | grep -q -- "$2"; }
file() { xdftool $O/part_after.hdf type "$1" 2> /dev/null; }
[ -f $O/after.hdf ] && tail -c 4177920 $O/after.hdf > $O/part_after.hdf
# a boot from the image: what its report must hold
from_image() {  # $1 the boot, $2 0: no cycle at the socket's ROM allowed
  r=$(rep $1)
  [ -n "$r" ]; say $? "boot $1: there is a report of it ($(echo "$r" | head -1 | sed -e 's/^---- report (\(.*\)) at clock \([0-9]*\) (\(.*\) s).*/\1, at \3 s/'))"
  has "$r" "boot $1: MapROM active;"; say $? "boot $1: \`active\` is set and \`load\` is not"
  has "$r" 'version words 47\.111 at'; say $? "boot $1: the processor reads Kickstart 47.111 at \$F80000"
  has "$r" '^ExecBase .*exec.library 47\.'; say $? "boot $1: exec is 47.x: this Kickstart started, so the reset vectors came from the image ($(echo "$r" | grep -m1 '^ExecBase'))"
  if [ "$2" = 0 ]; then
    has "$r" "socket's ROM answered 0 read cycles and 0 write cycles"; say $? "boot $1: the socket's ROM answered no read and no write cycle ($(echo "$r" | head -1 | sed 's/.*and \([0-9]* interrupt acknowledges\).*/\1/') went to the socket)"
  fi
  has "$r" '"base64 fast memory".*\$08000020-\$09000000' && has "$r" '"expansion memory".*\$00200020-\$00A00000'; say $? "boot $1: both fast memories are in exec's list (16 MB at \$08000000, 8 MB at \$00200000)"
  has "$r" '^  devices:.* lide\.device' && has "$r" 'product 7 er_Flags.* manufacturer 5194 .* driver \$0[0-9A-F]*[1-9A-F]'; say $? "boot $1: the IDE board has its driver and lide.device is there"
  has "$r" 'LastAlert: \$FFFFFFFF'; say $? "boot $1: no alert ($(echo "$r" | grep -m1 '^LastAlert'))"
}
from_socket() { # $1 the boot
  r=$(rep $1)
  [ -n "$r" ]; say $? "boot $1: there is a report of it"
  has "$r" "boot $1: MapROM off;"; say $? "boot $1: MapROM is off"
  has "$r" 'version words 40\.63 at' && has "$r" '^ExecBase .*exec.library 40\.'; say $? "boot $1: Kickstart 40.63 from the socket runs ($(echo "$r" | grep -m1 '^ExecBase'))"
}
if [ $MODE = image ]; then
  from_image 1 0
  from_image 2 0
  n=$(file proof.txt | grep -c '^booted')
  [ "$n" = 2 ]; say $? "the script on the card ran in both boots: proof.txt has $n lines"
  grep -q 'the bench pulls RESET for' $O/out.txt; say $? "the reset between the two boots was the RESET line, pulled from outside"
else
  l1=$(file log1.txt); ck=$(file check.txt); l2=$(file log2.txt); l3=$(file log3.txt)
  has "$l1" 'Carol68k control board at \$00E90000' && has "$l1" 'MapROM is off' && has "$l1" 'version 40\.63, exec 40\.'; say $? "boot 1 (3.1 from the socket): \`maprom\` finds the board and says off, 40.63 ($(echo "$l1" | tr '\n' ' ' | cut -c1-150))"
  has "$ck" 'a Kickstart, version 47\.111' && has "$ck" 'Checksum and length are right'; say $? "boot 1: \`maprom CHECK\` of the file on the card ($(echo "$ck" | tr '\n' ' ' | cut -c1-120))"
  # the program's reset: the report before a RESET instruction with `active` set, in boot 1
  awk '/^---- report \(.*RESET instruction/ && /boot 1: MapROM active;/ && /version words 47\.111/ { f = 1 } END { exit !f }' $O/out.txt
  say $? "boot 1: \`maprom LOAD\` ended in a RESET instruction with \`active\` set, \`load\` clear and 47.111 read at \$F80000"
  ld=$(file load.txt); has "$ld" 'Loading it into the MapROM image'; say $? "boot 1: what \`maprom LOAD\` printed before its reset is on the card"
  # boot 2's report is taken at the RESET instruction of \`maprom OFF\`: MapROM is off again by then, and the names
  # exec's lists point to are in a ROM that is no longer read.  So boot 2 is judged by what the program itself
  # wrote while 3.2.2 ran (from the card, so lide.device and the card worked), by exec's version words in RAM, and
  # by the cycles at the socket's ROM in the whole boot: the four words of the two vectors that OFF reads
  has "$l2" 'Carol68k control board at \$00E90000' && has "$l2" 'MapROM is ACTIVE' && has "$l2" 'version 47\.111, exec 47\.'; say $? "boot 2 (3.2.2 from the image): \`maprom\`, run from the card, finds the board and says active, 47.111 ($(echo "$l2" | tr '\n' ' ' | cut -c1-170))"
  r=$(rep 2)
  has "$r" '^---- report (the RESET instruction).*boot 2: MapROM off;.*version words 40\.63 at'; say $? "boot 2: \`maprom OFF\` ended in a RESET instruction with both bits clear and 40.63 read at \$F80000"
  has "$r" '^ExecBase .* 47\.[0-9]*, SoftVer 111'; say $? "boot 2: the exec that ran was 47.x ($(echo "$r" | grep -m1 '^ExecBase'))"
  has "$r" "socket's ROM answered 4 read cycles and 0 write cycles"; say $? "boot 2: in the whole boot the socket's ROM answered 4 read cycles (the two vectors \`maprom OFF\` reads) and no write ($(echo "$r" | head -1 | sed 's/.*and \([0-9]* interrupt acknowledges\).*/\1/') went to the socket)"
  of=$(file off.txt); has "$of" 'MapROM off: the Amiga resets now'; say $? "boot 2: what \`maprom OFF\` printed before its reset is on the card"
  from_socket 3
  has "$l3" 'MapROM is off' && has "$l3" 'version 40\.63, exec 40\.'; say $? "boot 3 (after \`maprom OFF\`): \`maprom\` says off, 40.63"
  file end.txt | grep -q end; say $? "boot 3: the script ran to its end"
  grep -q '^cardrom: 1024 sectors' $O/out.txt && [ "$(grep -c MAPROMKS $O/after.hdf)" != 0 ]; say $? "the Kickstart file was on the card only in the bench's memory (1,024 stand-in sectors; the card written back holds the stand-in)"
fi
grep -q 'IDE: card: .* 0 rule(s) broken' $O/out.txt; say $? "the card model's rules were kept"
ce=$(grep 'checker errors' $O/err.txt | tail -1 | sed -e 's/.*checker errors \([0-9]*\/[0-9]*\).*/\1/')
[ "$ce" = 0/0 ]; say $? "the bus checkers' errors (the Amiga bus / the SDRAM): $ce"
grep '^CHECK ' $O/err.txt | head -5
if [ $bad = 0 ]; then echo "maprom-kick $MODE: PASS"; else echo "maprom-kick $MODE: FAIL"; fi
exit $bad
