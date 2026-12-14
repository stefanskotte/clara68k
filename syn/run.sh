#!/bin/bash
# Synthesize the core in the measurement wrapper and place-and-route it on
# the LFE5U-25F-6BG256C with four seeds.  Run from the repository root:
#   syn/run.sh [seeds...]      results in build/syn/
set -e
export PATH="$PWD/.venv/bin:/opt/homebrew/bin:$PATH"
mkdir -p build/syn
yowasp-yosys -q -l build/syn/yosys.log -p "read_verilog -Irtl rtl/cr68020.v syn/pnr_top.v; synth_ecp5 -abc9 -top pnr_top -json build/syn/pnr_top.json" 
grep -A60 "Number of cells" build/syn/yosys.log | tail -62 > build/syn/cells.txt
for s in ${@:-1 2 3 4}; do
  yowasp-nextpnr-ecp5 --25k --package CABGA256 --speed 6 --json build/syn/pnr_top.json \
    --freq 85.13 --seed $s --report build/syn/report_$s.json > build/syn/nextpnr_$s.log 2>&1 || true
  python3 syn/report.py build/syn/report_$s.json $s
done
