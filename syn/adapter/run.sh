#!/bin/bash
# Session A1: synthesize the adapter SKELETON (syn/adapter/b64_skel.v) with the
# core and place-and-route it on the LFE5U-25F-6BG256C with the Base64 Rev C
# pin constraints, four seeds in parallel.  Run from the repository root:
#   syn/adapter/run.sh [seeds...]     results in build/syn_adapter/
#   PATHS=1 syn/adapter/run.sh        also print the worst path of every seed
set -e
export PATH="$PWD/.venv/bin:/opt/homebrew/bin:$PATH"
OUT=${OUT:-build/syn_adapter}
mkdir -p $OUT
yowasp-yosys -q -l $OUT/yosys.log -p "read_verilog -Irtl rtl/cr68020.v syn/adapter/b64_skel.v; synth_ecp5 -abc9 -top b64_skel_top -json $OUT/skel.json"
grep -E '^ +[0-9]+ +[A-Z]' $OUT/yosys.log | tail -30 > $OUT/cells.txt
SEEDS=${@:-1 2 3 4}
for s in $SEEDS; do
  (yowasp-nextpnr-ecp5 --25k --package CABGA256 --speed 6 --json $OUT/skel.json \
    --lpf syn/adapter/base64_revc.lpf --freq 85.13 --seed $s --report $OUT/report_$s.json \
    --textcfg $OUT/skel_$s.config > $OUT/nextpnr_$s.log 2>&1 || true) &
done
wait
for s in $SEEDS; do
  python3 syn/report.py $OUT/report_$s.json $s ${PATHS:+paths}
  grep -E "TRELLIS_COMB|TRELLIS_FF|DP16KD|MULT18X18D|TRELLIS_IO|TRELLIS_RAMW" $OUT/nextpnr_$s.log | tail -6 | tr -s ' ' | tr '\n' ';'; echo
done
echo "yosys cells: $(awk '{printf "%s %s  ", $2, $1}' $OUT/cells.txt)"
