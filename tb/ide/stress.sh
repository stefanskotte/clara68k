#!/bin/sh
# Code loaded from the IDE board and called at once, under Kickstart 3.1 on the whole design (session T2, 29 December
# 2026), from the repository root:
#   sh tb/ide/stress.sh [NAME]
# WHY: on 29 December the 22x file of revision 10 failed on the owner's A500 with the instruction cache on (wrong
# vectors, a halt) and nothing in simulation could say whether that was the design or the placement's timing.  This
# is the bench that would have shown a DESIGN fault in those steps.  The machine is tb/ide/kick.sh's: b64_top with
# the 68030, its MMU, the FPU and the IDE board (tb/boot, MMU=1 FPU=1 IDE=1), the real Kickstart by its path (a
# black box, never copied), lide.rom in the flash model, an SD card of 4 MB with one bootable partition.  AmigaDOS
# starts from the card, and the start-up script runs this project's `cstress` twice (tools/ide/cstress; main.c
# says what it does): it switches both caches on (Kickstart 3.1 leaves the data cache off), 40 pieces of code
# are read from the card into one buffer, the caches are cleared, each piece is called at once and its result
# compared with the generator's, twice over, while a CIA timer interrupts about 3,300 times a second and every
# eighth interrupt wakes one of two tasks of a higher priority, which then runs a long routine: the task
# switches fall wherever the interrupt fell.
# What is judged:
#   1. both runs of the program end with GOOD: 80 loads, 160 calls, none wrong, the check sum the generator's,
#      the two tasks' rounds all right, and both caches on;
#   2. each run took at least IRQMIN (300) timer interrupts and each task did at least 2 rounds;
#   3. interrupt requests reached the core inside instruction line fills at least FILLMIN (30) times, in at
#      least FILLCLK (6) different clocks of a fill (the bench counts them: tb_boot's last lines);
#   4. the processor did not halt, no exception other than an interrupt (and exec's privilege violation, its way into
#      supervisor state) was taken after the program's first mark, and the card model's rules were kept.
#   MUL=16, 20 or 22: the same at a test speed (build/boot030fpuidexMUL/tb_boot: make -C tb/boot MMU=1 FPU=1 IDE=1 FAST=MUL)
#   MUSTFAIL=1: the must-fail case.  BOOT=build/boot030fpuideflt (make -C tb/boot MMU=1 FPU=1 IDE=1 FLT=1) with
#     ARGS=markfault=139328: from the program's first mark on the instruction cache does not follow writes and
#     ignores both cache clears (the fault bits 6, 13 and 17 of b64_ports.v), so lines of the piece before are
#     still there when the next piece is called.  The run must then NOT be good, and the script says "pass" only
#     if the program itself counted wrong results or the machine left the rails.
#   KICK= KSHA= LIDE_ROM= BOOT= MAX= ENDWR= ARGS="more settings of tb_boot"   JUDGE=1: the verdict on an earlier run
# Time: about an hour on one core at 12x, about two at 22x.  Not part of `make -C tb ide`.
N=${1:-stress}
KICK=${KICK:-$HOME/Devel/m68k-docs/rom/kick40063.rom}
KSHA=${KSHA:-8c8a0cf04f91b88eaf0c4f1126041987067e2286a8ee590bdbae447a8000c5ee}
LIDE=${LIDE_ROM:-$HOME/Devel/m68k-docs/ide/lide-release-40.12/lide.rom}
LSHA=e151f10b75678537ab93144d80c26bf3dde2aabad1305d64428f95974b893b37
MUL=${MUL:-12}
case $MUL in 12) X= ;; 16|20|22) X=x$MUL ;; *) echo "ide-stress: MUL=$MUL is not a speed of this design"; exit 1 ;; esac
BOOT=${BOOT:-build/boot030fpuide$X}
O=build/ide/stress/$N
C=build/cstress
sha() { shasum -a 256 < "$1" | cut -d' ' -f1; }
[ -f "$KICK" ] || { echo "ide-stress: SKIPPED, no Kickstart image at $KICK"; exit 0; }
[ -f "$LIDE" ] || { echo "ide-stress: SKIPPED, no file $LIDE"; exit 0; }
[ "$(sha "$KICK")" = $KSHA ] || { echo "ide-stress: FAIL, $KICK is not the Kickstart image that KSHA names (the default: 3.1, 40.63)"; exit 1; }
[ "$(sha "$LIDE")" = $LSHA ] || { echo "ide-stress: FAIL, $LIDE is not Release-40.12"; exit 1; }
command -v rdbtool > /dev/null && command -v xdftool > /dev/null || { echo "ide-stress: SKIPPED, rdbtool and xdftool (amitools) are not installed"; exit 0; }
[ -x $BOOT/tb_boot ] || { echo "ide-stress: FAIL, no $BOOT/tb_boot (make -C tb/boot MMU=1 FPU=1 IDE=1)"; exit 1; }
[ -f $C/cstress ] && [ -f $C/blobs.dat ] && [ -f $C/gen.h ] || { echo "ide-stress: FAIL, no $C/cstress, blobs.dat and gen.h (make -C tools/ide/cstress)"; exit 1; }
if [ -z "$JUDGE" ]; then
mkdir -p $O || exit 1
for f in card.hdf after.hdf part_after.hdf out.txt err.txt; do [ ! -e $O/$f ] || mv $O/$f $O/$f.old; done
cat > $O/ss.txt <<END
DH0:cstress >DH0:log1.txt
DH0:cstress >DH0:log2.txt
echo "end" >DH0:end.txt
END
cp $C/cstress $C/blobs.dat $C/gen.h $O/ || exit 1
( cd $O && { [ ! -e rdb.hdf ] || mv rdb.hdf rdb.hdf.old; } && { [ ! -e part.hdf ] || mv part.hdf part.hdf.old; } &&
  rdbtool rdb.hdf create size=4Mi + init + add size=100% name=DH0 bootable=true dostype=DOS1 > mk.txt 2>&1 &&
  xdftool part.hdf create size=4177920 + format Carol ffs + makedir s + write ss.txt s/startup-sequence + write cstress cstress + write blobs.dat blobs.dat >> mk.txt 2>&1 &&
  ( head -c 16384 rdb.hdf; cat part.hdf ) > card.hdf ) || { echo "ide-stress: FAIL, the card's image could not be made"; cat $O/mk.txt; exit 1; }
[ "$(wc -c < $O/card.hdf | tr -d ' ')" = 4194304 ] || { echo "ide-stress: FAIL, the card's image has the wrong size"; exit 1; }
python3 tools/ide/fixroot.py $O/card.hdf 32 >> $O/mk.txt || { echo "ide-stress: FAIL, the image's root block could not be put right"; cat $O/mk.txt; exit 1; }
# the run ends ENDWR clocks after the card's last written sector: the first run's text is written when it ends,
# the second run takes well under a second, and the file system writes its bitmap up to a second after end.txt
EW=${ENDWR:-$((130000000 * MUL / 12))}
nice -n 19 $BOOT/tb_boot "$KICK" gary=56 lide="$LIDE" card=$O/card.hdf cardout=$O/after.hdf endboot=1 endwr=$EW max=${MAX:-$((1000000000 * MUL / 12))} $ARGS > $O/out.txt 2> $O/err.txt
rc=$?
[ $rc = 0 ] || { echo "ide-stress: the bench ended with status $rc"; tail -3 $O/err.txt; [ -n "$MUSTFAIL" ] || exit 1; }
fi
# ---- the verdict
bad=0
say() { if [ "$1" = 0 ]; then echo "pass  $2"; else echo "FAIL  $2"; bad=1; fi; }
file() { xdftool $O/part_after.hdf type "$1" 2> /dev/null; }
[ -f $O/after.hdf ] && tail -c 4177920 $O/after.hdf > $O/part_after.hdf
TOTAL=$(sed -n 's/^#define TOTAL 0x\([0-9A-F]*\)ul/\1/p' $O/gen.h)
NB=$(sed -n 's/^#define NB //p' $O/gen.h); PASSES=$(sed -n 's/^#define PASSES //p' $O/gen.h)
grep '^clocks ' $O/out.txt | tail -1
wrongs=0
for r in 1 2; do
  echo "---- the program's text on the card, run $r:"; file log$r.txt
  t=$(file log$r.txt)
  echo "$t" | grep -q '^cstress: GOOD' && echo "$t" | grep -q "^cstress: loads $((NB * PASSES)), calls $((NB * PASSES * 2)), wrong 0\$" &&
    echo "$t" | grep -q "^cstress: sum $TOTAL " && echo "$t" | grep -q '^cstress: instruction cache on, data cache on' && echo "$t" | grep -q 'rounds, wrong 0$'
  say $? "1. run $r: every piece loaded from the card and called at once gave the generator's result (check sum $TOTAL), both caches on"
  w=$(echo "$t" | sed -n 's/^cstress: loads .* wrong \([0-9]*\)$/\1/p'); tw=$(echo "$t" | sed -n 's/^cstress: tasks .* wrong \([0-9]*\).*/\1/p'); wrongs=$((wrongs + ${w:-0} + ${tw:-0}))
  iq=$(echo "$t" | sed -n 's/^cstress: interrupts \([0-9]*\),.*/\1/p'); r1=$(echo "$t" | sed -n 's/^cstress: tasks \([0-9]*\) and \([0-9]*\) rounds.*/\1/p'); r2=$(echo "$t" | sed -n 's/^cstress: tasks \([0-9]*\) and \([0-9]*\) rounds.*/\2/p')
  [ "${iq:-0}" -ge "${IRQMIN:-300}" ] && [ "${r1:-0}" -ge 2 ] && [ "${r2:-0}" -ge 2 ]
  say $? "2. run $r: ${iq:-0} timer interrupts (at least ${IRQMIN:-300}), the tasks did ${r1:-0} and ${r2:-0} rounds (at least 2 each)"
done
il=$(grep '^interrupts and the instruction side:' $O/out.txt | tail -1); echo "$il"
nf=$(echo "$il" | sed -n 's/.*rose at the core \([0-9]*\) times in a line fill.*/\1/p')
nc=$(echo "$il" | sed -e 's/.*by its clock://' -e 's/;.*//' | tr ' ' '\n' | grep -c ':$')
[ "${nf:-0}" -ge "${FILLMIN:-30}" ] && [ "${nc:-0}" -ge "${FILLCLK:-6}" ]
say $? "3. interrupt requests reached the core inside an instruction line fill ${nf:-0} times (at least ${FILLMIN:-30}), in ${nc:-0} different clocks of a fill (at least ${FILLCLK:-6})"
m1=$(grep -m1 'IDE: mark .*read at \$0001' $O/out.txt | sed -e 's/^\[clock \([0-9]*\),.*/\1/')
halt=$(grep -c 'the processor has HALTED' $O/out.txt)
# (vector 8 is left out: exec's Supervisor() enters supervisor state by a privilege violation, and every cache clear uses it)
exc=$(grep 'exception, vector' $O/out.txt | grep -v 'vector 8 ' | sed -e 's/^\[clock \([0-9]*\).*/\1/' | awk -v m="${m1:-0}" '$1 + 0 >= m + 0 { n++ } END { print n + 0 }')
[ -n "$m1" ] && [ "$halt" = 0 ] && [ "$exc" = 0 ] && grep '^IDE: card:' $O/out.txt | tail -1 | grep -q ' 0 rule(s) broken'
say $? "4. the program's first mark is at clock ${m1:-(none)}; the processor halted $halt times; $exc exceptions other than interrupts after the mark; $(grep '^IDE: card:' $O/out.txt | tail -1 | sed -e 's/.*, \([0-9]* rule(s) broken\).*/\1/')"
[ "$exc" = 0 ] || grep 'exception, vector' $O/out.txt | grep -v 'vector 8 ' | tail -3
if [ -n "$MUSTFAIL" ]; then
  if [ $bad = 1 ] && { [ "$wrongs" -gt 0 ] || [ "$halt" != 0 ] || [ "$exc" != 0 ] || ! file log2.txt | grep -q '^cstress: '; }; then
    echo "ide-stress: pass (the must-fail case: the fault was noticed: $wrongs wrong results counted by the program, $exc exceptions, $halt halts)"; exit 0
  fi
  echo "ide-stress: FAIL (the must-fail case was not noticed)"; exit 1
fi
if [ $bad = 0 ]; then echo "ide-stress: PASS"; else echo "ide-stress: FAIL"; fi
exit $bad
