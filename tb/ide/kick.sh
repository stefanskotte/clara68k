#!/bin/sh
# Kickstart 3.1 on the whole design with the IDE board (session I1, 26 December 2026), from the repository root:
#   sh tb/ide/kick.sh [NAME]        or: make -C tb MMU=1 ide-kick
# The test that was missing when the board first met an Amiga: until now nothing ran lide.rom's loader under a
# real expansion.library, and the two programs that stood in for it had the ConfigDev's fields in the wrong
# places (docs/LOG.md).  Here the real Kickstart 3.1 (by its path, a black box, never copied) runs on b64_top
# with the 68030, its MMU, the FPU and the IDE board (tb/boot, built with MMU=1 FPU=1 IDE=1), lide.rom in the
# flash model, and an SD card model that holds a small disk: a partition table (RDB) and one bootable partition
# DH0 (FFS) whose start-up script writes a file.  What must be seen, in this order:
#   1. the failure screen of the driver ROM's loader (purple, $F0C, in the background colour) never appears;
#   2. lide.device is in exec's device list;
#   3. expansion.library's ConfigDev of board 5194/7 has been claimed (its flag "configure me" is gone);
#   4. the card's first sector (the partition table) was read and DH0 was made from it: DH0 in the mount list on
#      lide.device, or (after AmigaDOS has taken the node from the list) a task of that name;
#   5. the partition is mounted: sectors inside it were read (its root block);
#   6. the boot from it has begun: the file system's task is there (the device node's task);
#   7. (reported, and required only with FULL=1) the start-up script ran: the file it writes is on the card.
# The run stops IDESTOP clocks after the first sector written to the card, or after MAX clocks.
# Needs: the Kickstart image and lide.rom by path (neither is in this repository), and amitools' rdbtool and
# xdftool to make the card's image (nothing of Commodore's is on it).  Without any of them the test is SKIPPED
# and says so.  A run that passes takes about 45 minutes on one core (about 11 million
# clocks a minute; the script's file is written after 5.0 s of the machine's time and the run ends 0.35 s later);
# a run that fails goes on to MAX, about 65 minutes (the loader's failure screen alone lasts 2.6 s).
#   KICK=  LIDE_ROM=  MAX=  IDESTOP=  FULL=1  ARGS="more settings of tb_boot"  BOOT=the build directory
#   JUDGE=1: no run, the verdict on what build/ide/kick/NAME holds (out.txt, after.hdf) from an earlier run
#   TWICE=1: two boots in one run, a RESET between them, each judged by the seven points (session SI1; below)
# The must-fail case: BOOT=build/boot030fpuideflt (make -C tb/boot MMU=1 FPU=1 IDE=1 FLT=1) ARGS=fault2=33554432
# MAX=520e6, the board as it was on 26 December 2026: points 1 to 6 fail.
N=${1:-kick}
KICK=${KICK:-$HOME/Devel/m68k-docs/rom/kick40063.rom}
KSHA=${KSHA:-8c8a0cf04f91b88eaf0c4f1126041987067e2286a8ee590bdbae447a8000c5ee}   # (another Kickstart: KICK= and KSHA= together)
LIDE=${LIDE_ROM:-$HOME/Devel/m68k-docs/ide/lide-release-40.12/lide.rom}
LSHA=e151f10b75678537ab93144d80c26bf3dde2aabad1305d64428f95974b893b37
BOOT=${BOOT:-build/boot030fpuide}
O=build/ide/kick/$N
MAX=${MAX:-700e6}
IDESTOP=${IDESTOP:-30e6}
sha() { shasum -a 256 < "$1" | cut -d' ' -f1; }
[ -f "$KICK" ] || { echo "ide-kick: SKIPPED, no Kickstart image at $KICK"; exit 0; }
[ -f "$LIDE" ] || { echo "ide-kick: SKIPPED, no file $LIDE"; exit 0; }
[ "$(sha "$KICK")" = $KSHA ] || { echo "ide-kick: FAIL, $KICK is not the Kickstart image that KSHA names (the default: 3.1, 40.63)"; exit 1; }
[ "$(sha "$LIDE")" = $LSHA ] || { echo "ide-kick: FAIL, $LIDE is not Release-40.12"; exit 1; }
command -v rdbtool > /dev/null && command -v xdftool > /dev/null || { echo "ide-kick: SKIPPED, rdbtool and xdftool (amitools) are not installed"; exit 0; }
[ -x $BOOT/tb_boot ] || { echo "ide-kick: FAIL, no $BOOT/tb_boot (make -C tb/boot MMU=1 FPU=1 IDE=1)"; exit 1; }
if [ -z "$JUDGE" ]; then
mkdir -p $O && rm -f $O/*.hdf $O/out.txt $O/err.txt $O/ide.log
# ---- the card: 8,192 sectors (4 MB).  32 blocks of partition table, then the partition's 8,160 blocks
( cd $O &&
  printf 'echo "written through lide.device" >DH0:proof.txt\n' > ss.txt &&
  rdbtool rdb.hdf create size=4Mi + init + add size=100% name=DH0 bootable=true dostype=DOS1 > mk.txt 2>&1 &&
  xdftool part.hdf create size=4177920 + format Carol ffs + makedir s + write ss.txt s/startup-sequence >> mk.txt 2>&1 &&
  ( head -c 16384 rdb.hdf; cat part.hdf ) > card.hdf && rm -f rdb.hdf part.hdf ) || { echo "ide-kick: FAIL, the card's image could not be made"; cat $O/mk.txt; exit 1; }
[ "$(wc -c < $O/card.hdf | tr -d ' ')" = 4194304 ] || { echo "ide-kick: FAIL, the card's image has the wrong size"; exit 1; }
# ---- the run
STOP="idestop=$IDESTOP"; [ -z "$TWICE" ] || STOP="rstwr=1,${RSTW:-300e6} endboot=2 endwr=$IDESTOP"
nice $BOOT/tb_boot "$KICK" max=$MAX gary=56 lide="$LIDE" card=$O/card.hdf cardout=$O/after.hdf idelog=$O/ide.log $STOP $ARGS > $O/out.txt 2> $O/err.txt
rc=$?
[ $rc = 0 ] || { echo "ide-kick: FAIL, the bench ended with status $rc"; tail -3 $O/err.txt; exit 1; }
fi
# ---- the verdict
# (SI1) TWICE=1: two boots in one run.  The bench pulls RESET RSTW clocks (default 300e6, 3.5 s) after the last
# sector the first boot wrote, and the run ends IDESTOP clocks after the last sector the second boot wrote.
# RSTW must leave the file system the time to write its bitmap (it does so 0.8 s after the script's file): with
# a RESET 0.35 s after the file (RSTW=30e6) the volume is left not validated, the second boot mounts it, reads
# its root and then writes nothing in 7 s, on the SoftIce build and on the present module's alike (runs
# kick_si2 and kick_p2 of 1 January 2027).  So with TWICE each boot must have written sectors of its own (7a).  Each boot is judged by the
# seven points: the first by the report the bench prints before it pulls RESET, the second by the report at the
# end, each with the runs of sectors of its own time (the list of sectors is printed once, at the end).
bad=0
judge() {
say() { if [ "$1" = 0 ]; then echo "pass  $2"; else echo "FAIL  $2"; bad=1; fi; }
num() { grep -m1 "$1" $F | sed -e "s/.*$2 \([0-9-]*\).*/\1/"; }
grep -m1 '^clocks ' $F
grep -m1 '^ExecBase' $F; grep -m1 '^AttnFlags' $F; grep -m1 '^LastAlert' $F
purple=$(grep -m1 'failure screen' $F | sed -e 's/.*(\$F0C) \([0-9]*\) times.*/\1/')
[ "$purple" = 0 ]; say $? "1. the loader's failure screen: the background was its purple $purple times"
grep -q '^  devices:.* lide\.device' $F; say $? "2. lide.device is in exec's device list ($(grep -m1 '^  devices:' $F | sed 's/^  devices://' | cut -c1-110))"
cd=$(grep -m1 'product 7 er_Flags.* manufacturer 5194 ' $F)
echo "$cd" | grep -q 'flags \$00 '; say $? "3. the board's ConfigDev was claimed ($(echo "$cd" | sed -e 's/^ *//' -e 's/  type.*boot vector/, boot vector/' | cut -c1-90))"
# (once AmigaDOS has started from the partition its node has left expansion.library's mount list: then the file
# system's task, named DH0, is the sign; before that, the node in the list on lide.device)
dh0task=$(grep -E '^  (the running task|tasks ready|tasks waiting):' $F | grep -c ' DH0(')
{ grep -q '"DH0".* on "lide\.device" unit 0' $F || [ "$dh0task" -gt 0 ]; } && grep -q 'IDE:   clock .*: sectors 0 to ' $F
say $? "4. the partition table was read and DH0 was made from it ($(grep -m1 '"DH0"' $F | sed 's/^ *//' | cut -c1-100)$( [ "$dh0task" -gt 0 ] && echo "a task DH0"))"
inpart=$(grep 'IDE:   clock .*: sectors [0-9]* to [0-9]* read' $F | awk '$7 >= 32 { n++ } END { print n + 0 }')
[ "$inpart" -gt 0 ]; say $? "5. sectors inside the partition were read ($inpart runs; the first: $(grep 'IDE:   clock .*: sectors [0-9]* to [0-9]* read' $F | awk '$7 >= 32' | head -1 | sed 's/^IDE: *//'))"
{ [ "$dh0task" -gt 0 ] || { grep -q '"DH0"' $F && grep '"DH0"' $F | grep -qv 'task \$00000000'; }; }; say $? "6. the file system's task for DH0 is there: the boot from the partition has begun ($(grep -m1 '^  the running task:' $F | sed 's/^ *//'))"
[ -f $O/after.hdf ] && tail -c 4177920 $O/after.hdf > $O/part_after.hdf
if xdftool $O/part_after.hdf type proof.txt 2> /dev/null | grep -q 'written through lide.device'; then
  echo "pass  7. the start-up script ran: proof.txt is on the card ($(grep -m1 '^IDE: card:' $F | sed -e 's/.* sectors read, \([0-9]*\) written.*/\1/') sectors written)"
elif [ -n "$FULL" ]; then say 1 "7. the start-up script's file is not on the card"
else echo "note  7. the start-up script's file is not on the card yet: the run ended before it (not required without FULL=1)"; fi
if [ -n "$TWICE" ]; then w=$(grep -c 'IDE:   clock .*: sectors [0-9]* to [0-9]* written' $F); [ "$w" -gt 0 ]; say $? "7a. this boot wrote to the card itself ($w runs of sectors)"; fi
grep -m1 '^IDE: accesses' $F; grep -m1 '^IDE: card:' $F
grep -q 'IDE: card: .* 0 rule(s) broken' $F; say $? "the card model's rules were kept"
[ "$(grep -c 'exception, vector' $F)" = 0 ] || { echo "note  exceptions other than interrupts:"; grep 'exception, vector' $F | head -5; }
}
if [ -n "$TWICE" ]; then
  rk=$(sed -n 's/^\[clock \([0-9]*\)\] the bench pulls RESET for.*/\1/p' $O/out.txt | head -1)
  [ -n "$rk" ] || { echo "ide-kick: FAIL, the bench did not pull RESET (the first boot wrote nothing?)"; exit 1; }
  awk -v rk=$rk '/the bench pulls RESET for/ { exit } { print }' $O/out.txt > $O/out1.txt
  awk -v rk=$rk 'f { print } /the bench pulls RESET for/ { f = 1 }' $O/out.txt > $O/out2.all
  grep 'IDE:   clock .*: sectors ' $O/out.txt | awk -v rk=$rk '$3 + 0 < rk' >> $O/out1.txt
  grep -E '^IDE: (accesses|card:)|failure screen' $O/out.txt >> $O/out1.txt
  awk -v rk=$rk '!/IDE:   clock .*: sectors / || $3 + 0 > rk' $O/out2.all > $O/out2.txt; rm -f $O/out2.all
  echo "== the first boot (until the bench pulls RESET at clock $rk)"; F=$O/out1.txt; judge
  echo "== the second boot"; F=$O/out2.txt; judge
else F=$O/out.txt; judge; fi
if [ $bad = 0 ]; then echo "ide-kick: PASS"; else echo "ide-kick: FAIL"; fi
exit $bad
