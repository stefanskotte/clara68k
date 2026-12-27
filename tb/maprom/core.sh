#!/bin/sh
# The hardware part of `maprom` (tools/maprom/core.s) on the whole design, and its must-fail cases (session M1,
# 27 December 2026).  From the repository root:
#   sh tb/maprom/core.sh [030|020] [pass|int|must|all]        (default: 030 all)
# The ROM in the socket's model is tb/boot/rom/mapcore.s, which includes core.s, the very file the Amiga program is
# made of, and lets it load two images made of itself (the stages are described at its head).  The design is
# b64_top with the FPU and the IDE board: the 68030 with its MMU (build/boot030fpuide, make -C tb/boot MMU=1 FPU=1
# IDE=1) or the 68020 (build/bootfpuide, make -C tb/boot FPU=1 IDE=1).
#   pass   the whole sequence: three refusals with nothing changed; image 1 (256 KB, written twice) loaded and
#          started by core.s's reset, running at $FC0000 with interrupts; a reset from outside, after which image
#          1 runs again; image 2 (512 KB) loaded over the running one; OFF; the socket's ROM again.
#   int    the same, and the bench pulls RESET in the middle of the second load: the socket's ROM must start, with
#          MapROM off (core.s switches `active` off before it writes).
#   must   core.s with one rule left out at a time (MUT_ in core.s): every run must FAIL.
#            NOCMP  no compare after the load         a "file" that does not read back is taken
#            NOTC   the MMU's translation not looked at   a load with the translation on (68030 only)
#            NOKEY  the register written without $5A  nothing is loaded
#            NOIRQ  interrupts not masked             an interrupt is taken while the ROM changes
#            NOOFF  `active` kept during the load     run as `int`: a half-written image starts
# A run is about 45 million clocks (5 minutes on one core).  BOOT= another build directory.
P=${1:-030}
W=${2:-all}
case $P in 030) BOOT=${BOOT:-build/boot030fpuide}; MMU=1;; 020) BOOT=${BOOT:-build/bootfpuide}; MMU=;; *) echo "core.sh: 030 or 020"; exit 2;; esac
O=build/maprom/core
[ -x $BOOT/tb_boot ] || { echo "maprom-core $P: FAIL, no $BOOT/tb_boot"; exit 1; }
mkdir -p $O
bad=0
# the bench pulls RESET at clock 30 million (image 1 waits there, from about 14 million on) and, for `int`, again
# a million clocks after `load` has been set for the third time (the refused "file", image 1, image 2): image 2's
# long words are being written then
MID=rstload=3,1000000
rom() { rm -f $BOOT/mapcore${1:+_$1}.bin; make -s -C tb/boot ${MMU:+MMU=1} FPU=1 IDE=1 OUT=$(basename $BOOT) ${1:+MUT=$1} mapcore > $O/make.txt 2>&1; echo $BOOT/mapcore${1:+_$1}.bin; }
run() { # $1 name, $2 ROM, $3 more settings
  rm -f $O/$1.txt
  [ -f $2 ] || { echo "FAIL  $P: the ROM $2 could not be made"; cat $O/make.txt; bad=1; return; }
  nice -n 19 $BOOT/tb_boot $2 diag=1 max=90000000 gary=56 rst=30000000 bootrep=1 $3 > $O/$1.txt 2> $O/$1.err
}
code() { grep -m1 'the ROM ended the run with code' $O/$1.txt | sed -e 's/.*code \([0-9]*\).*/\1/'; }
clean() { grep -q 'checker errors 0$' $O/$1.txt && grep -q 'rule errors 0' $O/$1.txt; }
say() { if [ "$1" = 0 ]; then echo "pass  $2"; else echo "FAIL  $2"; bad=1; fi; }
if [ $W = pass ] || [ $W = all ]; then
  n=pass$P; run $n $(rom)
  [ "$(code $n)" = 0 ] && grep -q '^serial: PASS' $O/$n.txt; say $? "$P: the whole sequence ($(grep -m1 '^clocks' $O/$n.txt | cut -d, -f1))"
  # (the 68020 has no MMU: core.s finds that out by the line F exception, and the ROM says so)
  tc='0: with the translation on nothing is done'; [ $P = 020 ] && tc='0: this processor has no MMU'
  for t in '0: a wrong board address is refused' "$tc" '0: a file that does not read back is refused, MapROM is off' \
           '1: image 1 runs at $FC0000: active alone, VBR and CACR zero, both copies, writes dropped, two interrupts' \
           '2: after the reset from outside image 1 runs again' '3: image 2 (512 KB) runs' '4: MapROM off, the socket'; do
    grep -qF "serial: $t" $O/$n.txt; say $? "$P:   $t"
  done
  grep '^---- report (the bench pulls RESET)' $O/$n.txt | grep -q "MapROM active;.*socket's ROM answered 0 read cycles and 0 write cycles, and [1-9][0-9]* interrupt acknowledges went to the socket"
  say $? "$P:   while image 1 ran, the socket's ROM answered no read cycle, and the interrupts' acknowledges went to the socket"
  clean $n; say $? "$P:   no error of the bus checkers or of the SDRAM model"
fi
if [ $W = int ] || [ $W = all ]; then
  n=int$P; run $n $(rom) $MID
  [ "$(code $n)" = 1 ] && grep -q '^serial: PASS-INTERRUPTED' $O/$n.txt; say $? "$P: RESET from outside in the middle of the second load: the socket's ROM starts, MapROM is off (code $(code $n))"
  grep '^---- report (the bench pulls RESET, in the middle of a load)' $O/$n.txt | grep -q 'MapROM off, load;'; say $? "$P:   the reset came while \`load\` was set and \`active\` was not"
  clean $n; say $? "$P:   no error of the bus checkers or of the SDRAM model"
fi
if [ $W = must ] || [ $W = all ]; then
  for m in NOCMP NOTC NOKEY NOIRQ NOOFF; do
    [ $P$m = 020NOTC ] && { echo "note  $P: must-fail NOTC is not run: the 68020 has no translation to look at"; continue; }
    n=must$P$m; x=; [ $m = NOOFF ] && x=$MID
    run $n $(rom $m) "$x"
    # a must-fail run counts when the bench ran to its end and the ROM said FAIL (or, for NOOFF, the run did not
    # end as an interrupted load must: code 1)
    c=$(code $n); want=0; [ $m = NOOFF ] && want=1
    if ! grep -q '^clocks ' $O/$n.txt 2> /dev/null; then echo "FAIL  $P: must-fail $m did not run"; bad=1
    elif [ "$c" = $want ]; then echo "FAIL  $P: must-fail $m passed"; bad=1
    elif grep -q 'the processor has HALTED' $O/$n.txt; then echo "pass  $P: must-fail $m fails (what was started as an image was not one: the processor halted)"
    else echo "pass  $P: must-fail $m fails ($(grep -m1 '^serial: FAIL' $O/$n.txt | sed 's/^serial: //' | cut -c1-60), code ${c:-none: the ROM did not end the run})"; fi
  done
fi
if [ $bad = 0 ]; then echo "maprom-core $P $W: PASS"; else echo "maprom-core $P $W: FAIL"; fi
exit $bad
