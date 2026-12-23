#!/bin/sh
# tb/mmu30/run.sh: the two probes of the owner's chip on the core with its MMU block, and the comparison of
# their texts with the chip's files (tests/mmu/chip).  From the repository root, after tb/mmu30/build.sh
# (make -C tb mmu30 does both).  The probes' sources are tools/mmu/probe and tools/mmu/probe2, unchanged;
# tb/mmu30/shim.s stands in for the operating system and gives the memory the addresses of the chip's machine.
# In session S5 the frames of a fault of the MMU are not yet the chip's (S6, S7), so the first probe's group F
# is not compared and its run may end there with the processor halted; what must hold is the comparison:
# groups X, S, A and T, with the differences named in tb/mmu30/explained_s5.txt and no others.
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
# the second probe's group Z alone: the times of the MMU's instructions beside the chip's (for information)
$P/tb_p30 $P/probe2z/p.bin -o $P/probe2z/out -q -c 400000000 2>&1 | tail -1 | grep -q 'ended, status 00000000' || { echo "FAIL  group Z did not end"; exit 1; }
python3 tb/mmu30/ztimes.py $P/probe2z/out.1 tests/mmu/chip/probe2/run1/mmuprobe2.txt
( nice $P/tb_p30 $P/probe/p.bin  -o $P/probe/out  -q > $P/probe/run.log  2>&1 ) &
( nice $P/tb_p30 $P/probe2/p.bin -o $P/probe2/out -q > $P/probe2/run.log 2>&1 ) &
wait
tail -1 $P/probe/run.log; tail -1 $P/probe2/run.log
bad=0
python3 tb/mmu30/cmp_chip.py $P/probe/out.1 tests/mmu/chip/run1/mmuprobe.txt -g XSAT -x tb/mmu30/explained_s5.txt | tail -5 || bad=1
if [ -f tb/mmu30/explained2_s5.txt ]; then
  python3 tb/mmu30/cmp_chip.py $P/probe2/out.1 tests/mmu/chip/probe2/run1/mmuprobe2.txt -g "${P2G:-QR}" -x tb/mmu30/explained2_s5.txt | tail -8 || bad=1
fi
exit $bad
