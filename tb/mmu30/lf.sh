#!/bin/sh
# tb/mmu30/lf.sh: tb/mmu30/lf.s on the bench of core and block, with the instruction port behaving as behind an
# instruction cache whose lines must be filled (tb_p30 -l N), and the board's own result files against the
# chip's (session T1).  From the repository root, after sh tb/mmu30/build.sh.   sh tb/mmu30/lf.sh [mutants]
#
# What must hold:
#  - the program ends with status 0 with line fills of 0, 4, 8, 12, 16 and 24 clocks, and with random waits of the
#    memory on top (0 to 3) for three seeds: every fault is repaired or completed by its handler, RTE continues,
#    and each instruction behind the faulted one runs once and only once (the program's own checks);
#  - without line fills no frame of a read has a rerun bit (the state every bench had until this session);
#  - with fills of 12 clocks and more the read whose fault is decided at once (the refusing entry loaded by PLOAD,
#    kinds 0 and 5; the root pointer's limit, kind 6) has RB at the seventh place of the line (the last long word:
#    where the owner's board had the probes' slot, and its special status word, $1145) and RC and RB at the
#    eighth: the state the board showed is made, not only allowed.
#  - the board's two result files (tests/mmu/board/owner_a500) pass tools/mmu/board_compare.py with exactly the
#    cases of the lists beside them, and the program's selftest passes on them, on the chip's files and on the
#    bench's text (if build/p30/probe/out.1 is there).
# mutants: copies of rtl/ with one line changed, each built as the bench and run with fills of 0, 12 and 16
# clocks; one of the runs with fills must not end with status 0.  Whether the run without fills notices it is
# printed (it says whether the benches before this session could have).
#   rb_clear   the frame says stage B's image is good when the queue does not hold the word
#   rc_clear   the same for stage C
#   rte_keep   RTE takes both images whatever the frame's rerun bits say
P=build/p30
[ -x $P/tb_p30 ] || { echo "no $P/tb_p30: sh tb/mmu30/build.sh first"; exit 2; }
export PATH="$HOME/Devel/cleanroom-68020/.venv/bin:/opt/homebrew/bin:$PATH"
mkdir -p $P/lf
m68k-elf-as -m68030 tb/mmu30/lf.s -o $P/lf/lf.o || exit 2
m68k-elf-ld -Ttext 0 -e vec $P/lf/lf.o -o $P/lf/lf.elf 2>/dev/null || exit 2
m68k-elf-objcopy -O binary $P/lf/lf.elf $P/lf/lf.bin || exit 2
bad=0
run() {   # $1: the bench, $2: a name for the output, rest: options; prints the bench's last line
  b=$1; o=$2; shift 2
  $b $P/lf/lf.bin -o $o -c 20000000 -q "$@" 2>&1 | tail -1
}
if [ "$1" = mutants ]; then
  for m in rb_clear rc_clear rte_keep; do
    D=build/mut_t1/$m
    rm -rf $D; mkdir -p $D/obj; cp -R rtl $D/rtl
    python3 - $m $D <<'EOF' || { echo "ERROR $m: text not found"; bad=1; continue; }
import sys
m, d = sys.argv[1], sys.argv[2]
C = 'rtl/cr68020.v'
M = {
 'rb_clear': (C, "rc_q <= ~hcq; rb_q <= ~(hcq & rv[1]);", "rc_q <= ~hcq; rb_q <= ~hcq;"),
 'rc_clear': (C, "rc_q <= ~hcq; rb_q <= ~(hcq & rv[1]);", "rc_q <= 1'b0; rb_q <= ~(hcq & rv[1]);"),
 'rte_keep': (C, "rte_v <= 1'b1; rrc <= din[13]; rrb <= din[12];", "rte_v <= 1'b1; rrc <= 1'b0; rrb <= 1'b0;"),
}
f, a, b = M[m]
p = d + '/' + f; s = open(p).read()
if s.count(a) != 1: sys.exit(1)
open(p, 'w').write(s.replace(a, b))
EOF
    P30_DIR=$D P30_SRC="$D/rtl/mmu/cr68030.v $D/rtl/mmu/cr030_mmu.v $D/rtl/mmu/cr_mmu.v $D/rtl/cr68020.v" sh tb/mmu30/build.sh \
      || { echo "ERROR $m: does not build"; bad=1; continue; }
    seen=""
    for l in 12 16; do
      r=$(run $D/tb_p30 $D/out$l -l $l)
      case "$r" in *"ended, status 00000000"*) ;; *) seen="$seen fills of $l: $(echo "$r" | sed 's/;.*//; s/tb_p30: //');" ;; esac
    done
    r=$(run $D/tb_p30 $D/out0)
    case "$r" in *"ended, status 00000000"*) old="without fills it is not noticed" ;; *) old="without fills: $(echo "$r" | sed 's/;.*//; s/tb_p30: //')" ;; esac
    if [ -z "$seen" ]; then echo "SURVIVES $m"; bad=1; else echo "noticed  $m:$seen $old"; fi
    rm -rf $D/obj $D/rtl
  done
  exit $bad
fi
for l in 0 4 8 12 16 24; do
  r=$(run $P/tb_p30 $P/lf/l$l -l $l)
  case "$r" in *"ended, status 00000000"*) echo "pass  lf, line fills of $l clocks: $(grep '^RB=' $P/lf/l$l.0)" ;; *) echo "FAIL  lf, line fills of $l: $(echo "$r" | cut -c1-80)"; bad=1 ;; esac
done
for sd in 1 2 3; do
  r=$(run $P/tb_p30 $P/lf/w$sd -l 12 -w 3 -s $sd)
  case "$r" in *"ended, status 00000000"*) echo "pass  lf, line fills of 12 clocks and waits 0 to 3, seed $sd: $(grep '^RB=' $P/lf/w$sd.0)" ;; *) echo "FAIL  lf, fills of 12, waits 0 to 3, seed $sd: $(echo "$r" | cut -c1-80)"; bad=1 ;; esac
done
# the reads' frames: none with a rerun bit without fills; RB at the seventh place and RC, RB at the eighth with them
n=$(grep -c '^[056] [01]: B0145+00 B0145+00 B0145+00 B0145+00 B0145+00 B0145+00 B0145+00 B0145+00$' $P/lf/l0.0)
[ "$n" = 6 ] && echo "pass  without line fills no read's frame has a rerun bit" || { echo "FAIL  without line fills: $n of 6 rows of reads are without rerun bits"; bad=1; }
for l in 12 16 24; do
  n=$(grep -c '^\(0 1\|5 1\|6 0\|6 1\): B0145+00 B0145+00 B0145+00 B0145+00 B0145+00 B0145+00 B1145+00 B3145+00$' $P/lf/l$l.0)
  [ "$n" = 4 ] && echo "pass  line fills of $l clocks: a read that faults at once has \$1145 in the line's last long word and \$3145 in its last word" \
    || { echo "FAIL  line fills of $l clocks: $n of 4 rows are as the board's frames"; bad=1; }
done
# the board's files
B=tests/mmu/board/owner_a500
for n in 1 2; do
  f=$B/mmuprobe.txt; [ $n = 2 ] && f=$B/mmuprobe2.txt
  r=$(python3 tools/mmu/board_compare.py $f --rerun-list $B/rerun$n.txt | tail -2)
  case "$r" in *PASS:*) echo "pass  the board's file of probe $n: $(echo "$r" | tail -1 | sed 's/PASS: //'); $(echo "$r" | head -1 | sed 's/.*explained: //') with rerun bits" ;; *) echo "FAIL  the board's file of probe $n: $r"; bad=1 ;; esac
  # ... and it must fail when the list is another one, and without the allowance
  if python3 tools/mmu/board_compare.py $f --rerun-list $B/rerun$((3 - n)).txt > /dev/null 2>&1; then echo "FAIL  the board's file of probe $n passes with the other probe's list"; bad=1; fi
  if python3 tools/mmu/board_compare.py $f --strict > /dev/null 2>&1; then echo "FAIL  the board's file of probe $n passes without the allowance for rerun bits"; bad=1; fi
done
for f in $B/mmuprobe.txt $B/mmuprobe2.txt tests/mmu/chip/run1/mmuprobe.txt tests/mmu/chip/probe2/run1/mmuprobe2.txt; do
  python3 tools/mmu/board_compare.py --selftest $f | tail -1 | grep -q 'selftest: pass' && echo "pass  board_compare.py --selftest $f" || { echo "FAIL  board_compare.py --selftest $f"; bad=1; }
done
for d in probe probe2; do
  [ -f $P/$d/out.1 ] || continue
  python3 tools/mmu/board_compare.py --selftest --image-base 0 $P/$d/out.1 | tail -1 | grep -q 'selftest: pass' && echo "pass  board_compare.py --selftest on the bench's text of $d" || { echo "FAIL  board_compare.py --selftest on the bench's text of $d"; bad=1; }
  python3 tools/mmu/board_compare.py --strict --image-base 0 $P/$d/out.1 | tail -1 | grep -q '^PASS' && echo "pass  the bench's text of $d, compared as a board's without the allowance" || { echo "FAIL  the bench's text of $d by board_compare.py --strict"; bad=1; }
done
exit $bad
