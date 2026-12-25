#!/bin/bash
# tb/mmu/run.sh: the unit bench of the MMU block (docs/MMU_SPEC.md 13.2), from the repository root or by
# `make -C tb mmu`.  Every vector of tests/mmu/vec with no wait clocks and with five settings of random waits
# (also: every translation of program space over the instruction port, and none), then the traffic test with
# four seeds, and with six more seeds with the caches' answers of the faster form, and four seeds of O-260 (two of them
# on a bench built with FAST 1).  Exit status 1 if anything fails.
cd "$(dirname "$0")/../.." || exit 1
tb/mmu/build.sh || exit 1
V="tests/mmu/vec/chip.vec tests/mmu/vec/directed.vec tests/mmu/vec/random.vec"; bad=0
build/mmu/tb_mmu -w 0 $V || bad=1
for a in "-w 1 -s 1" "-w 3 -s 2 -i 100" "-w 7 -s 3" "-w 3 -s 4 -i 0" "-w 12 -s 5 -i 100"; do
  r=$(build/mmu/tb_mmu $a $V) || { bad=1; echo "$r"; }
  echo "$a: $(echo "$r" | tail -1)"
done
for a in "-w 0 -s 1" "-w 2 -s 2" "-w 5 -s 3" "-w 1 -s 4"; do build/mmu/tb_mmu $a -x 500000 || bad=1; done
# (S9) the traffic test with the bench answering as the caches do in the faster form (-p; docs/MMU_SPEC.md 12.5)
for a in "-w 0 -s 5" "-w 0 -s 6" "-w 2 -s 7" "-w 5 -s 8" "-w 1 -s 9" "-w 3 -s 10"; do build/mmu/tb_mmu $a -p -x 500000 || bad=1; done
# (S9d, O-260) four seeds kept for their traffic: each holds a coincidence that the bench's model of the entries once
# got wrong.  -s 28 (FAST 3) and -s 10 (FAST 1): a read or a fetch that the cache answers by itself from a mark after
# another key has taken its entry's place.  -s 1225 (FAST 3) and -s 2153 (FAST 1): an acknowledge in the clock after
# the supervisor bit alone has changed.  The FAST 1 seeds run on the bench built with FAST 1.
for a in "-w 4 -s 28" "-w 1 -s 1225"; do build/mmu/tb_mmu $a -p -x 500000 || bad=1; done
VOPT="-O2 -GFAST=1" tb/mmu/build.sh rtl/mmu build/mmu/f1 || exit 1
for a in "-w 3 -s 10" "-w 5 -s 2153"; do r=$(build/mmu/f1/tb_mmu $a -p -x 500000) || bad=1; echo "FAST 1: $r"; done
# (S9f, O-283) the traffic test with a mapping that depends on the supervisor bit (-u: a tree of its own for the
# supervisor, other pages mapped onto themselves, the state changing under fetches that are on their way), and the
# check that a mark's space is the space of its translation (in every run with -p; O-280).  FAST 3, and FAST 1.
for a in "-w 0 -s 31" "-w 2 -s 32" "-w 5 -s 33" "-w 1 -s 34" "-w 3 -s 35" "-w 4 -s 36"; do build/mmu/tb_mmu $a -p -u -x 500000 || bad=1; done
for a in "-w 0 -s 37" "-w 3 -s 38"; do r=$(build/mmu/f1/tb_mmu $a -p -u -x 500000) || bad=1; echo "FAST 1: $r"; done
[ $bad = 0 ] && echo "mmu: PASS" || echo "mmu: FAIL"
exit $bad
