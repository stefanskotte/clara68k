#!/bin/sh
# The simulations of bench test 0g (rtl/a7/a7_0g_sdfast.v: an SD card written at 42.5 MHz by the design's own
# card side, b64_sdspi.v with WFAST = 1; session D2), from the repository root:   sh tb/a7/run_g.sh
# (make -C tb a7g).  The bench is tb/a7/tb_sdfast.cpp on the card model of the disk's tests; six rounds of
# eight sectors.  The words:
#   good NAME settings     the run must end with the result named in want= (default 1, PASS) and nothing wrong
#   mutant NAME F settings the design built with the deliberate fault F (the parameter FAULT): a run that is
#                          good without it must not be good
# Set VJ= for the number of compilers at once (default 2).
set -e
export PATH="$PWD/.venv/bin:$HOME/Devel/cleanroom-68020/.venv/bin:/opt/homebrew/bin:$PATH"
A=${A7DIR:-build/a7}; mkdir -p $A
for F in 0 1 2 4; do
  verilator --cc --exe --build -j ${VJ:-2} -O2 -Wno-fatal -Wno-WIDTH -Wno-UNUSED -Wno-DECLFILENAME -CFLAGS "-O2 -std=c++17" \
    -GMS=1000 -GROUNDS=6 -GBAUD=8 -GGAP=13 -GFAULT=$F --top-module a7_sdfast \
    rtl/adapter/b64_sdspi.v rtl/a7/a7_uart_tx.v rtl/a7/a7_0g_sdfast.v tb/adapter/ecp5_sim.v tb/a7/tb_sdfast.cpp \
    --Mdir $A/obj_g$F -o ../tb_sdfast$F > $A/g_build$F.log 2>&1 || { tail -20 $A/g_build$F.log; exit 1; }
done
set +e
n=0; t=0
good() { name=$1; shift; t=$((t + 1))
  if $A/tb_sdfast0 "$@" > $A/g_$name.out 2>&1; then n=$((n + 1)); echo "pass  $name: $(grep -m1 'serial line' $A/g_$name.out | cut -c25-)"
  else echo "FAIL  $name"; grep WRONG $A/g_$name.out; fi; }
mutant() { name=$1; f=$2; shift 2; t=$((t + 1))
  if $A/tb_sdfast$f "$@" > $A/g_$name.out 2>&1; then echo "FAIL  $name: NOT NOTICED"
  else n=$((n + 1)); echo "pass  $name (noticed: $(grep -m1 WRONG $A/g_$name.out | cut -c15-90))"; fi; }
# cards that are in order
good card_hs
good card_refuses_switch   hs=0
good card_without_cmd6     hs=-1
# cards at which the fast clock is not used for writes, or not for all: the data must be right, the result 2
good card_no_check_sums    nocrc=1 want=2 wantfast=none
good card_nonsense_at_fast maxmhz=25 want=2 wantfast=none
good lines_flip_written    flipwr=7 want=2 wantfast=some wantfb=1
good lines_flip_read       fliprd=9 want=2 wantfast=some wantfb=1
# no card; cards that fail: each must be said, and the old contents must be back wherever the card lets them
good no_card               nocard=1 want=3 wantfast=none
good first_read_fails      rdfail=3 want=4 wantfast=none
good a_write_fails         wrfail=11 want=5 wantfast=some
good read_back_fails       rdfail=20 rdto=21 want=6 wantfast=some
good card_keeps_wrong_byte badstore=20 want=7 wantfast=some
good write_back_fails      backfail=1 want=8
good lines_flip_always     flipall=1 flipwr=3 want=8 wantfast=some
# deliberate faults of the design
mutant m_pattern_byte 1
mutant m_no_write_back 2

mutant m_no_read_back 4
echo "$n of $t runs of bench test 0g as they must be"
[ $n = $t ]
