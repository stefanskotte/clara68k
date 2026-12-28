#!/bin/sh
# The disk's speed through the file system, under Kickstart 3.1 on the whole design (session D1, 27 December
# 2026), from the repository root:
#   sh tb/ide/speed.sh [NAME]
# The machine is tb/ide/kick.sh's: b64_top with the 68030, its MMU, the FPU and the IDE board (tb/boot, built with
# MMU=1 FPU=1 IDE=1), the real Kickstart by its path, lide.rom in the flash model, an SD card of 4 MB with one
# bootable partition DH0.  AmigaDOS starts from the card, and the start-up script runs this project's `dspeed`
# (tools/ide/dspeed) from the card: a file of KB kilobytes (default 512) is written through the file system, read
# back and compared.  With RESET=1 the bench then pulls the Amiga's RESET line, the machine starts from the card
# a second time, and `dspeed CHECK` reads the file again and compares it: what was written is still there.
# The program leaves marks in the bench's log of the board (a byte of the ROM read at an odd address); the bench
# prints at each mark its clock, how often the driver has waited in timer.device so far (a read of the status
# that said BSY, then half a millisecond without an access to the board), how many reads of the status were held
# and for how long (docs/IDE_SPEC.md section 2, revision 7).  What is judged:
#   1. the program's text is on the card and says that no long word was wrong (also after the reset);
#   2. no access to the board took another number of clocks than the specification gives it, and no read of the
#      status was held for more than 1,023 clocks;
#   3. with WMAX=N: the driver waited in the timer at most N times in the program's timed calls of boot 1
#      (revision 6 waits once for every block of four sectors: about 500 times for 512 KB written and read);
#   4. the card model's rules were kept.
# Reported: KB/s written and read (from the marks' clocks, at 85.13 MHz), the waits, the held reads, and the
# interrupt requests that stood during a held read.
#   KICK= KSHA= LIDE_ROM= BOOT= MAX= KB= ENDWR= RESET=1 WMAX= ARGS="more settings of tb_boot" (cardfirst= cardeach=
#   cardbusy= cardirr=: a card that is slow as real ones are; mapimg=: Kickstart from the fast RAM)
#   MUL=16, 20 or 22 (B1): the same at a test speed, on build/boot030fpuidexMUL/tb_boot (make -C tb/boot MMU=1 FPU=1
#   IDE=1 FAST=MUL).  The clock counts ENDWR and MAX are then in clocks of that speed (the defaults follow), and
#   the times are counted at 85.13 MHz * MUL / 12.  The most a read of the status is held is the same time, 12.02 us,
#   which is 1,023 clocks at 12x, 1,364 at 16x, 1,705 at 20x and 1,876 at 22x.
#   JUDGE=1: no run, the verdict on what build/ide/speed/NAME holds from an earlier run
# Time: about 70 minutes on one core without RESET=1, about 2 hours with it.  Not part of `make -C tb ide`.
N=${1:-speed}
KICK=${KICK:-$HOME/Devel/m68k-docs/rom/kick40063.rom}
KSHA=${KSHA:-8c8a0cf04f91b88eaf0c4f1126041987067e2286a8ee590bdbae447a8000c5ee}
LIDE=${LIDE_ROM:-$HOME/Devel/m68k-docs/ide/lide-release-40.12/lide.rom}
LSHA=e151f10b75678537ab93144d80c26bf3dde2aabad1305d64428f95974b893b37
MUL=${MUL:-12}
case $MUL in 12) X= ;; 16|20|22) X=x$MUL ;; *) echo "ide-speed: MUL=$MUL is not a speed of this design"; exit 1 ;; esac
BOOT=${BOOT:-build/boot030fpuide$X}
KB=${KB:-512}
O=build/ide/speed/$N
sha() { shasum -a 256 < "$1" | cut -d' ' -f1; }
[ -f "$KICK" ] || { echo "ide-speed: SKIPPED, no Kickstart image at $KICK"; exit 0; }
[ -f "$LIDE" ] || { echo "ide-speed: SKIPPED, no file $LIDE"; exit 0; }
[ "$(sha "$KICK")" = $KSHA ] || { echo "ide-speed: FAIL, $KICK is not the Kickstart image that KSHA names (the default: 3.1, 40.63)"; exit 1; }
[ "$(sha "$LIDE")" = $LSHA ] || { echo "ide-speed: FAIL, $LIDE is not Release-40.12"; exit 1; }
command -v rdbtool > /dev/null && command -v xdftool > /dev/null || { echo "ide-speed: SKIPPED, rdbtool and xdftool (amitools) are not installed"; exit 0; }
[ -x $BOOT/tb_boot ] || { echo "ide-speed: FAIL, no $BOOT/tb_boot (make -C tb/boot MMU=1 FPU=1 IDE=1)"; exit 1; }
[ -f build/dspeed/dspeed ] || { echo "ide-speed: FAIL, no build/dspeed/dspeed (make -C tools/ide/dspeed)"; exit 1; }
if [ -z "$JUDGE" ]; then
mkdir -p $O || exit 1
for f in card.hdf after.hdf part_after.hdf out.txt err.txt; do [ ! -e $O/$f ] || mv $O/$f $O/$f.old; done
cat > $O/ss.txt <<END
if exists DH0:s2
  DH0:dspeed CHECK $KB >DH0:log2.txt
  echo "end" >DH0:end.txt
else
  echo "2" >DH0:s2
  DH0:dspeed $KB >DH0:log1.txt
  echo "end" >DH0:end1.txt
endif
END
cp build/dspeed/dspeed $O/dspeed || exit 1
( cd $O && { [ ! -e rdb.hdf ] || mv rdb.hdf rdb.hdf.old; } && { [ ! -e part.hdf ] || mv part.hdf part.hdf.old; } &&
  rdbtool rdb.hdf create size=4Mi + init + add size=100% name=DH0 bootable=true dostype=DOS1 > mk.txt 2>&1 &&
  xdftool part.hdf create size=4177920 + format Carol ffs + makedir s + write ss.txt s/startup-sequence + write dspeed dspeed >> mk.txt 2>&1 &&
  ( head -c 16384 rdb.hdf; cat part.hdf ) > card.hdf ) || { echo "ide-speed: FAIL, the card's image could not be made"; cat $O/mk.txt; exit 1; }
[ "$(wc -c < $O/card.hdf | tr -d ' ')" = 4194304 ] || { echo "ide-speed: FAIL, the card's image has the wrong size"; exit 1; }
# xdftool leaves the file system's name in the root block where the Amiga has 0, and Kickstart stops over it when it
# has to validate the volume (tools/ide/fixroot.py says more; seen in this test after a reset 0.7 s behind the last
# write, on revision 6 and 7 alike).  The image gets the Amiga's 0
python3 tools/ide/fixroot.py $O/card.hdf 32 >> $O/mk.txt || { echo "ide-speed: FAIL, the image's root block could not be put right"; cat $O/mk.txt; exit 1; }
# the run ends ENDWR clocks after the card's last written sector (and the reset of RESET=1 comes that long after
# boot 1's): long enough for a read of the whole file at the speed of revision 6, for the program's text, and
# for the file system to write its bitmap back (it does so up to a second after the last change; a reset before
# that leaves a volume that must be validated at the next start, as on any Amiga)
EW=${ENDWR:-$((150000000 * MUL / 12))}
if [ -n "$RESET" ]; then RUN="rstwr=1,$EW endboot=2 endwr=$EW max=${MAX:-$((1700000000 * MUL / 12))}"; else RUN="endboot=1 endwr=$EW max=${MAX:-$((900000000 * MUL / 12))}"; fi
nice -n 19 $BOOT/tb_boot "$KICK" gary=56 lide="$LIDE" card=$O/card.hdf cardout=$O/after.hdf $RUN $ARGS > $O/out.txt 2> $O/err.txt
rc=$?
[ $rc = 0 ] || { echo "ide-speed: FAIL, the bench ended with status $rc"; tail -3 $O/err.txt; exit 1; }
fi
# ---- the verdict
bad=0
say() { if [ "$1" = 0 ]; then echo "pass  $2"; else echo "FAIL  $2"; bad=1; fi; }
file() { xdftool $O/part_after.hdf type "$1" 2> /dev/null; }
[ -f $O/after.hdf ] && tail -c 4177920 $O/after.hdf > $O/part_after.hdf
grep '^clocks ' $O/out.txt | tail -1
echo "---- the program's text on the card (boot 1):"; file log1.txt
file log1.txt | grep -q '^0 long words wrong: good'; say $? "1. the file was written, read back and compared: no long word wrong"
if [ -n "$RESET" ]; then
  echo "---- after the reset (boot 2):"; file log2.txt
  file log2.txt | grep -q '^0 long words wrong: good' && file end.txt | grep -q end; say $? "1b. after RESET and a second start from the card the file is still what was written"
fi
tl=$(grep '^IDE: time:' $O/out.txt | tail -1); echo "$tl"
echo "$tl" | grep -q '^IDE: time: 0 accesses were not answered'; say $? "2. every access to the board took the clocks the specification gives it; no read of the status was held longer than 12.02 us ($(( MUL > 14 ? (1023 * MUL + 11) / 12 : 1023 )) clocks)"
grep '^IDE: interrupts:' $O/out.txt | tail -1
# the marks: address, clock, waits, polls, held, held clocks.  $0001 begins a timed span of the program (one call of
# the file system), $0003 ends it, $0005 ends a phase: boot 1 has the write and the read, boot 2 the check
grep 'IDE: mark ' $O/out.txt | sed -e 's/^\[clock \([0-9]*\),.*read at \$\([0-9A-F]*\);.*waited \([0-9]*\) times.*timer, \([0-9]*\) reads.*BSY, \([0-9]*\) were held (\([0-9]*\) clocks).*/\2 \1 \3 \4 \5 \6/' > $O/marks.txt
awk -v kb=$KB '
  $1 == "0001" { k = $2; w = $3; p = $4; h = $5; c = $6; open = 1 }
  $1 == "0003" && open { K += $2 - k; W += $3 - w; P += $4 - p; H += $5 - h; C += $6 - c; n++; open = 0 }
  $1 == "0005" { ph++; printf "%d %d %d %d %d %d %d\n", ph, K, W, P, H, C, n; K = W = P = H = C = n = 0 }' $O/marks.txt > $O/phases.txt
np=$(wc -l < $O/phases.txt | tr -d ' ')
if [ -n "$RESET" ]; then want=3; else want=2; fi
if [ "$np" -ge $want ]; then
  awk -v kb=$KB -v khz=$((85130 * MUL / 12)) 'BEGIN { nm[1] = "written:  "; nm[2] = "read back:"; nm[3] = "checked after the reset:" }
    { printf "%s %d KB in %.1f ms of the file system'"'"'s calls (%d calls): %.0f KB/s; the driver waited in the timer %d times; %d reads of the status said BSY, %d were held, %.1f ms in all\n",
             nm[$1], kb, $2 / khz, $7, kb * khz * 1000.0 / $2, $3, $4, $5, $6 / khz }' $O/phases.txt
  wt=$(awk '$1 <= 2 { a += $3 } END { print a + 0 }' $O/phases.txt)
  if [ -n "$WMAX" ]; then [ "$wt" -le "$WMAX" ]; say $? "3. the driver waited in the timer $wt times in the timed calls of boot 1 (at most $WMAX allowed)"
  else echo "note  3. the driver waited in the timer $wt times in the timed calls of boot 1 (no limit asked for: WMAX=)"; fi
else say 1 "3. the program's phases are not all in the bench's log ($np of $want found)"; fi
grep '^IDE: card:' $O/out.txt | tail -1
grep '^IDE: card:' $O/out.txt | tail -1 | grep -q ' 0 rule(s) broken'; say $? "4. the card model's rules were kept"
if [ $bad = 0 ]; then echo "ide-speed: PASS"; else echo "ide-speed: FAIL"; fi
exit $bad
