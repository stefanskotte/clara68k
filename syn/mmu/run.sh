#!/bin/bash
# syn/mmu/run.sh [seeds...]: the MMU block alone (rtl/mmu/cr_mmu.v in syn/mmu/pnr_top.v), synthesized with the
# mapper settings of the adapter's builds (syn/synth.sh) and placed on the LFE5U-25F-6BG256C at 12x (85.13 MHz)
# with 8 seeds, at most 3 at once.  From the repository root; results in build/syn_mmu/.
# Prints the block's own cells as Yosys counts them (the wrapper's shift register is not in them), then each
# placement, then the worst.
set -e -o pipefail
export PATH="$HOME/Devel/cleanroom-68020/.venv/bin:/opt/homebrew/bin:$PATH"
O=build/syn_mmu; mkdir -p $O; SEEDS=${*:-1 2 3 4 5 6 7 8}
. syn/synth.sh
if [ -z "$NOSYNTH" ]; then nice bash -c ". syn/synth.sh; synth $O/net pnr_mmu '' rtl/mmu/cr_mmu.v syn/mmu/pnr_top.v"; fi
nice yowasp-yosys -q -l $O/stat.log -p "read_json $O/net.json; stat" > /dev/null
python3 - $O/stat.log <<'P'
import re, sys
t = open(sys.argv[1]).read()
m = re.search(r'=== cr_mmu ===(.*?)(?:===|\Z)', t, re.S)
c = dict((b, int(a)) for a, b in re.findall(r'^\s+(\d+)\s+(?:[\d.e+]+\s+)?([A-Z0-9_]+)\s*$', m.group(1), re.M))
print('the block (Yosys): LUT4 %d, PFUMX %d, L6MUX21 %d, CCU2C %d, flip-flops %d, DP16KD %d, TRELLIS_DPR16X4 %d, MULT18X18D %d' % (
    c.get('LUT4', 0), c.get('PFUMX', 0), c.get('L6MUX21', 0), c.get('CCU2C', 0), c.get('TRELLIS_FF', 0), c.get('DP16KD', 0),
    c.get('TRELLIS_DPR16X4', 0), c.get('MULT18X18D', 0)))
P
run1() { nice yowasp-nextpnr-ecp5 --25k --package CABGA256 --speed 6 --json $O/net.json --freq 85.13 --seed $1 $PNR_OPT \
           --report $O/report_$1.json > $O/nextpnr_$1.log 2>&1 || echo "seed $1 failed"; }
n=0
for s in $SEEDS; do run1 $s & n=$((n+1)); if [ $n = 3 ]; then wait; n=0; fi; done; wait
for s in $SEEDS; do python3 syn/report.py $O/report_$s.json $s; done | tee $O/seeds.txt
python3 - $O/seeds.txt <<'P'
import re, sys
ns = [float(x) for x in re.findall(r'\(([\d.]+) ns\)', open(sys.argv[1]).read())]
print('worst of %d placements: %.2f ns (margin %.2f to 11.75 ns); mean %.2f ns' % (len(ns), max(ns), 11.75 - max(ns), sum(ns) / len(ns)))
P
