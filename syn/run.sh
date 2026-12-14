#!/bin/bash
# Synthesize the core in the measurement wrapper and place-and-route it on
# the LFE5U-25F-6BG256C with four seeds (in parallel).  Run from the
# repository root:
#   syn/run.sh [seeds...]      results in build/syn/ (or $OUT)
#   PATHS=1 syn/run.sh         also print the worst path of every seed
set -e
export PATH="$PWD/.venv/bin:/opt/homebrew/bin:$PATH"
OUT=${OUT:-build/syn}
mkdir -p $OUT
yowasp-yosys -q -l $OUT/yosys.log -p "read_verilog -Irtl rtl/cr68020.v syn/pnr_top.v; synth_ecp5 -abc9 -top pnr_top -json $OUT/pnr_top.json"
grep -A60 "Number of cells" $OUT/yosys.log | tail -62 > $OUT/cells.txt
SEEDS=${@:-1 2 3 4}
for s in $SEEDS; do
  (yowasp-nextpnr-ecp5 --25k --package CABGA256 --speed 6 --json $OUT/pnr_top.json \
    --freq 85.13 --seed $s --report $OUT/report_$s.json > $OUT/nextpnr_$s.log 2>&1 || true) &
done
wait
for s in $SEEDS; do
  python3 syn/report.py $OUT/report_$s.json $s ${PATHS:+paths}
done
