#!/bin/bash
# tb/fast/same12.sh: at 12x the adapter is what it was before the test speeds (session F1), clock for clock.
# From the repository root:
#   tb/fast/same12.sh [BASE]      BASE: the commit to compare with (default b63066e, where session F1 began)
# For every module of rtl/adapter that F1 changed, the old text (git show BASE:file) and the new one are read by
# Yosys with the parameters of a 12x build, and Yosys proves that the two are the same machine: every output and
# every register's next value equal in every clock, by induction over the registers, which keep their names
# (equiv_make, equiv_simple, equiv_induct, equiv_status -assert).  The test-bench fault inputs, three of which
# grew, are taken away and read as zero in both, as b64_top.v ties them in a real build.  The variants: the SDRAM controller with
# both read edges and in the form of the build with the FPU; the flash loader in the 68030's form; the grid with
# the old and the new default pair; the SDRAM controller also as the 14x build has it.
# A must-fail case at the end: the new SDRAM controller with one of 16x's waits (T_RCD 3) is NOT the old one.
set -e -o pipefail
export PATH="$PWD/.venv/bin:$HOME/Devel/cleanroom-68020/.venv/bin:/opt/homebrew/bin:$PATH"
BASE=${1:-b63066e}
O=build/fast/same12; rm -rf $O; mkdir -p $O/old/rtl/adapter $O/old/rtl/a7 $O/old/fw
for f in b64_grid b64_sdram b64_dbg b64_sdspi b64_flash b64_clk; do git show $BASE:rtl/adapter/$f.v > $O/old/rtl/adapter/$f.v; done
git show $BASE:rtl/a7/a7_uart_tx.v > $O/old/rtl/a7/a7_uart_tx.v
n=0; bad=0
# eq NAME MODULE "defines" "chparams for both" "chparams for the new one only" "extra files" [mustdiffer]
eq() {
  local name=$1 m=$2 def=$3 par=$4 npar=$5 extra=$6 must=${7:-same}
  cat > $O/$name.ys <<YS
read_verilog -defer $def -Irtl $O/old/rtl/adapter/$m.v $(for x in $extra; do printf "%s " "$O/old/$x"; done)
hierarchy -top $m $par
proc; memory_map; opt_clean
delete w:fault
setundef -undriven -zero
rename $m gold
design -stash gold
read_verilog -defer $def -Irtl rtl/adapter/$m.v $extra
hierarchy -top $m $par $npar
proc; memory_map; opt_clean
delete w:fault
setundef -undriven -zero
rename $m gate
design -stash gate
design -copy-from gold -as gold gold
design -copy-from gate -as gate gate
YS
  cat >> $O/$name.ys <<YS
equiv_make gold gate eq
hierarchy -top eq
flatten; opt_clean
equiv_simple -seq 3
equiv_induct -seq 3
equiv_status -assert
YS
  n=$((n + 1))
  if yowasp-yosys -q -l $O/$name.log -s $O/$name.ys > /dev/null 2>&1; then r=same; else r=differ; fi
  if [ $r = $must ]; then
    echo "pass  $name: $(grep -c '' $O/$name.log >/dev/null; grep -E 'Found [0-9]+ .equiv cells' $O/$name.log | tail -1 | sed 's/^ *//') ($r, as it must)"
  else echo "FAIL  $name: old and new $r"; tail -3 $O/$name.log; bad=$((bad + 1)); fi
}
eq grid_12x_default      b64_grid  ""               "-chparam PHASE_OFS 1" "" ""
eq grid_12x_old_pair     b64_grid  ""               "" "" ""
eq sdram_12x_falling     b64_sdram ""               "" "" ""
eq sdram_12x_rising      b64_sdram ""               "-chparam RD_EDGE 1" "" ""
eq sdram_12x_rising_fpu  b64_sdram "-DCR68020_FPU"  "-chparam RD_EDGE 1" "" ""
eq sdram_14x             b64_sdram ""               "-chparam RD_EDGE 1 -chparam CL 3 -chparam REF_CLKS 746 -chparam INIT_CLKS 19950" "" ""
eq dbg_12x               b64_dbg   ""               "" "" "rtl/a7/a7_uart_tx.v"
eq dbg_12x_ide           b64_dbg   "-DB64_IDE"      "" "" "rtl/a7/a7_uart_tx.v"
eq sdspi_12x             b64_sdspi ""               "" "" ""
eq flash_12x             b64_flash ""               "" "" ""
eq flash_12x_68030       b64_flash "-DCR68030"      "" "" ""
eq sdram_with_trcd_3_must_differ b64_sdram ""       "" "-chparam T_RCD 3" "" differ
eq sdram_with_twrx_1_must_differ b64_sdram ""       "" "-chparam T_WRX 1" "" differ
eq grid_with_dtack_lat_4_must_differ b64_grid ""    "" "-chparam DTACK_LAT 4" "" differ
echo "same12: $((n - bad)) of $n comparisons as they must be"
[ $bad = 0 ]
