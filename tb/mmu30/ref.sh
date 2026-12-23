#!/bin/sh
# tb/mmu30/ref.sh: the reference records (tests/ref, a 68020's) on the core with its MMU block, from the
# repository root (make -C tb mmu-ref builds build/tb30/tb_ref30 and build/ref/all.t68 first).
#   -m 0  translation off        -m 1  identity mapping        -m 2  pages scattered over the memory
#   -g 0, 1, 2: three layouts of the tables (pages of 4 KB, 256 bytes, 32 KB)      -w N: random waits up to N
# Every run must pass tb/mmu_rx/ref030.py: all records run, and none fails but the 68030's own line F records.
# With TBJ=N in the environment at most N runs go at once (default 3).
B=build/tb30/tb_ref30; R=build/ref/all.t68; O=build/tb30
J=${TBJ:-3}; n=0; names=""
for a in "0 0 0" "1 0 0" "1 1 2" "1 2 3" "2 0 0" "2 1 2" "2 2 5" "2 0 7" "2 1 3"; do
  set -- $a; nm=m$1g$2w$3; names="$names $nm"
  ( $B $R -m $1 -g $2 -w $3 > $O/$nm.out 2>&1; python3 tb/mmu_rx/ref030.py $R $O/$nm.out > $O/$nm.res 2>&1; echo $? > $O/$nm.rc ) &
  n=$((n + 1)); [ $((n % J)) = 0 ] && wait
done
wait
bad=0
for nm in $names; do
  if [ "$(cat $O/$nm.rc)" = 0 ]; then echo "pass  $nm: $(grep '^records run' $O/$nm.out | sed 's/ (K.*//'); $(grep '^mapping' $O/$nm.out)"
  else echo "FAIL  $nm: $(tail -1 $O/$nm.res)"; bad=1; fi
done
exit $bad
