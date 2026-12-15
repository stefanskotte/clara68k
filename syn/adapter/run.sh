#!/bin/bash
# Synthesize the adapter with the core and place-and-route it on the
# LFE5U-25F-6BG256C with the Base64 Rev C pin constraints, four seeds in
# parallel.  Run from the repository root:
#   syn/adapter/run.sh [seeds...]            the full top level: the real RTL of rtl/adapter that
#                                            exists (grid, reset, bus master, SDRAM controller,
#                                            fast RAM board, decoder) with the skeleton of what
#                                            does not yet (caches, control board);
#                                            results in build/syn_adapter/
#   DESIGN=top syn/adapter/run.sh [seeds...] rtl/adapter/b64_top.v as it is (session A4: SDRAM and
#                                            fast RAM, no caches); results in build/syn_adapter_top/
#   PATHS=1 ...                              also print the worst path of every seed
set -e
export PATH="$PWD/.venv/bin:/opt/homebrew/bin:$PATH"
REAL="rtl/adapter/b64_grid.v rtl/adapter/b64_reset.v rtl/adapter/b64_bus.v rtl/adapter/b64_decode.v rtl/adapter/b64_sdram.v rtl/adapter/b64_zorro.v"
if [ "${DESIGN:-skel}" = top ]; then
  OUT=${OUT:-build/syn_adapter_top}; TOP=b64_top
  SRC="rtl/cr68020.v $REAL rtl/adapter/b64_ports.v rtl/adapter/b64_top.v"
else
  OUT=${OUT:-build/syn_adapter}; TOP=b64_skel_top
  SRC="rtl/cr68020.v $REAL syn/adapter/b64_skel.v"
fi
mkdir -p $OUT
yowasp-yosys -q -l $OUT/yosys.log -p "read_verilog -Irtl $SRC; synth_ecp5 -abc9 -top $TOP -json $OUT/skel.json"
grep -E '^ +[0-9]+ +[A-Z]' $OUT/yosys.log | tail -30 > $OUT/cells.txt
SEEDS=${@:-1 2 3 4}
for s in $SEEDS; do rm -f $OUT/report_$s.json; done      # (no stale numbers if a run fails)
for s in $SEEDS; do
  (yowasp-nextpnr-ecp5 --25k --package CABGA256 --speed 6 --json $OUT/skel.json \
    --lpf syn/adapter/base64_revc.lpf --freq 85.13 --seed $s --report $OUT/report_$s.json \
    --textcfg $OUT/skel_$s.config > $OUT/nextpnr_$s.log 2>&1 || true) &
done
wait
for s in $SEEDS; do
  if [ ! -f $OUT/report_$s.json ]; then echo "seed $s: place and route FAILED: $(grep -m1 ERROR $OUT/nextpnr_$s.log)"; continue; fi
  python3 syn/report.py $OUT/report_$s.json $s ${PATHS:+paths}
  grep -E "TRELLIS_COMB|TRELLIS_FF|DP16KD|MULT18X18D|TRELLIS_IO|TRELLIS_RAMW" $OUT/nextpnr_$s.log | tail -6 | tr -s ' ' | tr '\n' ';'; echo
done
echo "yosys cells: $(awk '{printf "%s %s  ", $2, $1}' $OUT/cells.txt)"
