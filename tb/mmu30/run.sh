#!/bin/sh
# tb/mmu30/run.sh: the two probes of the owner's chip on the core with its MMU block, and the comparison of
# their texts with the chip's files (tests/mmu/chip).  From the repository root, after tb/mmu30/build.sh
# (make -C tb mmu30 does both).  The probes' sources are tools/mmu/probe and tools/mmu/probe2, unchanged;
# tb/mmu30/shim.s stands in for the operating system and gives the memory the addresses of the chip's machine.
# Since session S6 both probes must run to their END line with status 0, and every group of both is compared:
# the first probe's X, S, A, T and F with the differences named in tb/mmu30/explained_s8.txt and no others, the
# second probe's Q, R and F with those of tb/mmu30/explained2_s8.txt.  (Group F's cases of an instruction with
# several accesses, and trace, end as on the chip since session S7; what is left of them is named there.)  The comparison leaves out the bits
# of the special status word that the manual does not define (D-6), moves the chip's addresses of the probe's own
# image to where the bench has it, and does not compare a frame's dump.
P=build/p30
# first the directed program for PTEST's address register (tb/mmu30/c1.s), a few thousand clocks
$P/tb_p30 $P/c1/c1.bin -o $P/c1/out -c 100000 2>&1 | tail -1 | grep -q 'ended, status 00000000' && echo "pass  c1 (PTEST's address register)" || { echo "FAIL  c1"; exit 1; }
# then the directed program for the translation cache's places and the function code (tb/mmu30/fl.s; O-180), with
# no waits and with random waits of the memory
for w in 0 3; do
  $P/tb_p30 $P/fl/fl.bin -o $P/fl/out -c 1000000 -w $w 2>&1 | tail -1 | grep -q 'ended, status 00000000' && echo "pass  fl (the places of the translation cache, waits 0 to $w)" || { echo "FAIL  fl, waits $w"; exit 1; }
done
# and the directed program for a write and a guessed fetch beside a table search, translating (tb/mmu30/gw.s)
for w in 0 3; do
  $P/tb_p30 $P/gw/gw.bin -o $P/gw/out -c 5000000 -w $w 2>&1 | tail -1 | grep -q 'ended, status 00000000' && echo "pass  gw (a write and a guessed fetch beside a search, waits 0 to $w)" || { echo "FAIL  gw, waits 0 to $w"; exit 1; }
done
# and the directed program for the frames and the stream of session S6 (tb/mmu30/fr.s)
for w in 0 3; do
  $P/tb_p30 $P/fr/fr.bin -o $P/fr/out -c 5000000 -w $w 2>&1 | tail -1 | grep -q 'ended, status 00000000' && echo "pass  fr (the frames and the stream, waits 0 to $w)" || { echo "FAIL  fr, waits 0 to $w"; exit 1; }
done
# and the directed program for the record of session S7 (tb/mmu30/rc.s)
for w in 0 3; do
  $P/tb_p30 $P/rc/rc.bin -o $P/rc/out -c 5000000 -w $w 2>&1 | tail -1 | grep -q 'ended, status 00000000' && echo "pass  rc (the record: counts, values, lists, trace; waits 0 to $w)" || { echo "FAIL  rc, waits 0 to $w"; exit 1; }
done
# the second probe's group Z alone: the times of the MMU's instructions beside the chip's (for information)
$P/tb_p30 $P/probe2z/p.bin -o $P/probe2z/out -q -c 400000000 2>&1 | tail -1 | grep -q 'ended, status 00000000' || { echo "FAIL  group Z did not end"; exit 1; }
python3 tb/mmu30/ztimes.py $P/probe2z/out.1 tests/mmu/chip/probe2/run1/mmuprobe2.txt
( nice $P/tb_p30 $P/probe/p.bin  -o $P/probe/out  -q > $P/probe/run.log  2>&1 ) &
( nice $P/tb_p30 $P/probe2/p.bin -o $P/probe2/out -q > $P/probe2/run.log 2>&1 ) &
wait
tail -1 $P/probe/run.log; tail -1 $P/probe2/run.log
bad=0
for d in probe probe2; do
  tail -1 $P/$d/run.log | grep -q 'ended, status 00000000' || { echo "FAIL  $d did not run to its end"; bad=1; }
done
python3 tb/mmu30/cmp_chip.py $P/probe/out.1 tests/mmu/chip/run1/mmuprobe.txt -g XSATF -m 0E08 -r 78017028 -d -x tb/mmu30/explained_s8.txt | tail -6 || bad=1
python3 tb/mmu30/cmp_chip.py $P/probe2/out.1 tests/mmu/chip/probe2/run1/mmuprobe2.txt -g "${P2G:-QRF}" -m 0E08 -r 78017630 -d -x tb/mmu30/explained2_s8.txt | tail -8 || bad=1
# (S8; 13.5, point 4) both texts against the reference model, field by field (tb/mmu30/cmp_model.py), and the same with
# one rule of the model broken, which must fail
python3 tb/mmu30/cmp_model.py $P/probe/out.1 $P/probe2/out.1 | tail -1 || bad=1
python3 tb/mmu30/cmp_model.py $P/probe/out.1 $P/probe2/out.1 | tail -1 | grep -q '^PASS' || bad=1
if python3 tb/mmu30/cmp_model.py $P/probe/out.1 $P/probe2/out.1 --broken tc_sum_32 > /dev/null 2>&1; then
  echo "FAIL  the comparison with the model did not notice a broken rule"; bad=1
else echo "pass  the comparison with the model fails when a rule of the model is broken (tc_sum_32)"; fi
exit $bad
