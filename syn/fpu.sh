#!/bin/bash
# The FPU alone, placed on the LFE5U-25F: its size and its own worst paths.  usage: syn/fpu.sh [seeds]; OUT=... FREQ=...
set -e
export PATH="$PWD/.venv/bin:/opt/homebrew/bin:$PATH"
OUT=${OUT:-build/syn_fpu}; FREQ=${FREQ:-99.31}; mkdir -p $OUT
python3 tools/ucode/fpucode.py >/dev/null
. syn/synth.sh
synth $OUT/skel cr_fpu "chparam -set UCODE \"rtl/gen/fpu_ucode.hex\" -set RFINIT \"rtl/gen/fpu_rf.hex\" -set MCODE \"rtl/gen/fpu_macro.hex\" cr_fpu;" rtl/cr_fpu.v
grep -E '^ +[0-9]+ +[A-Z]' $OUT/skel.log | tail -12
for s in ${@:-1 2 3 4}; do
  yowasp-nextpnr-ecp5 --25k --package CABGA256 --speed 6 --json $OUT/skel.json --lpf-allow-unconstrained --freq $FREQ --seed $s \
    --report $OUT/report_$s.json --textcfg $OUT/skel_$s.config > $OUT/nextpnr_$s.log 2>&1 &
done
wait
for s in ${@:-1 2 3 4}; do python3 syn/report.py $OUT/report_$s.json $s paths; done
