#!/bin/bash
# Synthesize the adapter with the core and place-and-route it on the
# LFE5U-25F-6BG256C with the Base64 Rev C pin constraints, the seeds in
# parallel.  Run from the repository root:
#   syn/adapter/run.sh [seeds...]     rtl/adapter/b64_top.v as it is simulated: the full top level
#                                     (every block is the real one, the control
#                                     board of session A6 included); results in build/syn_adapter/
#   PAR='chparam -set DEBUG 0 b64_top;' ...   other parameters
#   FPU=1 ...                         the core with its floating-point unit (not finished)
#   PATHS=1 ...                       also print the worst path of every seed
#   FREQ=99.31 ...                    the frequency asked of place and route (default 85.13, as in the pin file)
#   DETAIL=1 ...                      write the arrival of every register into the reports, and rank the
#                                     registers over all seeds (syn/arrivals.py)
#   MUL=14 ...                        the 14x build: the PLL, its clock asked for at 99.31 MHz, clk_12x at 85.13
#   NPNR='...' ...                    the placer's options in place of syn/synth.sh's PNR_OPT (NPNR='' for nextpnr's own, as before 20 December 2026)
#   PLAINMAP=1 ...                    Yosys' own mapper settings, as before session A9 (syn/synth.sh has today's)
set -e
export PATH="$PWD/.venv/bin:/opt/homebrew/bin:$PATH"
OUT=${OUT:-build/syn_adapter}; TOP=b64_top
SRC="rtl/cr68020.v rtl/adapter/b64_grid.v rtl/adapter/b64_clk.v rtl/adapter/b64_reset.v rtl/adapter/b64_bus.v rtl/adapter/b64_decode.v rtl/adapter/b64_sdram.v rtl/adapter/b64_zorro.v rtl/adapter/b64_ctl.v rtl/adapter/b64_dcache.v rtl/adapter/b64_icache.v rtl/adapter/b64_ports.v rtl/a7/a7_uart_tx.v rtl/adapter/b64_dbg.v rtl/adapter/b64_top.v"
DEF=""; [ -z "$FPU" ] || { SRC="$SRC rtl/cr_fpu.v"; DEF="-DCR68020_FPU"; }
DEF="$DEF $XDEF"                                 # XDEF="-DNAME ...": more defines (trials of the pipeline study)
mkdir -p $OUT
. syn/synth.sh; NPNR=${NPNR-$PNR_OPT}
MUL=${MUL:-12}; [ $MUL = 12 ] || PAR="chparam -set MUL $MUL $TOP; $PAR"
if [ -n "$PLAINMAP" ]; then
  yowasp-yosys -q -l $OUT/skel.log -p "read_verilog $DEF -Irtl $SRC; $PAR synth_ecp5 -abc9 -top $TOP -json $OUT/skel.json"
else
  synth $OUT/skel $TOP "$PAR" $DEF $SRC
fi
grep -E '^ +[0-9]+ +[A-Z]' $OUT/skel.log | tail -30 > $OUT/cells.txt
SEEDS=${@:-1 2 3 4}
FREQ=${FREQ:-$([ "$MUL" = 12 ] && echo 85.13 || echo "85.13 * $MUL / 12" | bc -l | cut -c1-6)}
if [ "$MUL" = 12 ]; then
  sed "s/^FREQUENCY PORT \"clk_12x\" .*/FREQUENCY PORT \"clk_12x\" $FREQ MHz ;/" syn/adapter/base64_revc.lpf > $OUT/pins.lpf
else                                             # the port keeps its 85.13 MHz; the PLL's clock is a net
  (cat syn/adapter/base64_revc.lpf; echo "FREQUENCY NET \"clk\" $FREQ MHz ;"; echo "FREQUENCY NET \"g_pll.u_clk.clk_pll\" $FREQ MHz ;") > $OUT/pins.lpf
fi
for s in $SEEDS; do rm -f $OUT/report_$s.json; done      # (no stale numbers if a run fails)
for s in $SEEDS; do
  (yowasp-nextpnr-ecp5 --25k --package CABGA256 --speed 6 --json $OUT/skel.json \
    --lpf $OUT/pins.lpf --freq $FREQ --seed $s --report $OUT/report_$s.json ${DETAIL:+--detailed-timing-report} \
    --textcfg $OUT/skel_$s.config $NPNR > $OUT/nextpnr_$s.log 2>&1 || true) &
done
wait
for s in $SEEDS; do
  if [ ! -f $OUT/report_$s.json ]; then echo "seed $s: place and route FAILED: $(grep -m1 ERROR $OUT/nextpnr_$s.log)"; continue; fi
  python3 syn/report.py $OUT/report_$s.json $s ${PATHS:+paths}
  grep -E "TRELLIS_COMB|TRELLIS_FF|DP16KD|MULT18X18D|TRELLIS_IO|TRELLIS_RAMW" $OUT/nextpnr_$s.log | tail -6 | tr -s ' ' | tr '\n' ';'; echo
done
echo "yosys cells: $(awk '{printf "%s %s  ", $2, $1}' $OUT/cells.txt)"
[ -z "$DETAIL" ] || python3 syn/arrivals.py $OUT
