#!/bin/sh
# The simulations of bench test 0i (rtl/a7/a7_0i_sd4w.v: an SD card written in its own mode with four data lines
# by the design's own card side, b64_sdc.v; session S4), from the repository root:   sh tb/a7/run_i.sh
# (make -C tb a7i).  The bench is tb/a7/tb_sd4w.cpp on the card model with all its lines; six rounds of eight
# sectors.  The words:
#   good NAME settings     the run must end with the result named in want= (default 1, PASS) and nothing wrong
#   mutant NAME F settings the design built with the deliberate fault F (the parameter FAULT): a run that is
#                          good without it must not be good
# Set VJ= for the number of compilers at once (default 2).
set -e
export PATH="$PWD/.venv/bin:$HOME/Devel/cleanroom-68020/.venv/bin:/opt/homebrew/bin:$PATH"
A=${A7DIR:-build/a7}; mkdir -p $A
for F in 0 1 2 4; do
  verilator --cc --exe --build -j ${VJ:-2} -O2 -Wno-fatal -Wno-WIDTH -Wno-UNUSED -Wno-DECLFILENAME -CFLAGS "-O2 -std=c++17" \
    -GMS=1000 -GROUNDS=6 -GBAUD=8 -GGAP=13 -GFAULT=$F --top-module a7_sd4w \
    rtl/adapter/b64_sdc.v rtl/a7/a7_uart_tx.v rtl/a7/a7_0i_sd4w.v tb/adapter/ecp5_sim.v tb/a7/tb_sd4w.cpp \
    --Mdir $A/obj_i$F -o ../tb_sd4w$F > $A/i_build$F.log 2>&1 || { tail -20 $A/i_build$F.log; exit 1; }
done
set +e
n=0; t=0
good() { name=$1; shift; t=$((t + 1))
  if $A/tb_sd4w0 "$@" > $A/i_$name.out 2>&1; then n=$((n + 1)); echo "pass  $name: $(grep -m1 'serial line' $A/i_$name.out | cut -c25-)"
  else echo "FAIL  $name"; grep WRONG $A/i_$name.out; fi; }
mutant() { name=$1; f=$2; shift 2; t=$((t + 1))
  if $A/tb_sd4w$f "$@" > $A/i_$name.out 2>&1; then echo "FAIL  $name: NOT NOTICED"
  else n=$((n + 1)); echo "pass  $name (noticed: $(grep -m1 WRONG $A/i_$name.out | cut -c15-90))"; fi; }
# cards that are in order: four lines, the fast clock
good card_hs
good card_refuses_switch   hs=0
good card_without_cmd6     hs=-1
good card_first_block_early early=1
# cards found in the state an Amiga's reset or a new bitstream can leave them in
good card_found_at_rest    pre=1
good card_found_reading    pre=2
good card_found_in_a_block pre=3
good card_found_programming pre=4
# cards with which not every write is at the fast clock with four lines: the data must be right, the result 2
# (wantfast=nofour: the design counts no sector as written fast with four lines; the card may still see the fast
# clock, on one line or in SPI mode.  A wrong bit in a block read costs the fast clock before the first write)
good card_nonsense_at_fast maxmhz=25 want=2 wantfast=none
good card_refuses_four     w4=1 want=2 wantfast=nofour wantmode=own1
good card_line0_stuck      w4=2 badline=0 want=2 wantfast=nofour wantmode=own1
good card_line1_stuck      w4=2 badline=1 want=2 wantfast=nofour wantmode=own1
good card_line2_stuck      w4=2 badline=2 want=2 wantfast=nofour wantmode=own1
good card_line3_stuck      w4=2 badline=3 want=2 wantfast=nofour wantmode=own1
good card_left_in_spi      spi=1 want=2 wantfast=nofour wantmode=spi
good lines_flip_written    flipwr=2 want=2 wantfast=some wantfb=1
good lines_flip_read       fliprd=2 want=2 wantfast=nofour wantfb=1
good line1_flips_always    flipall=1 flipwr=3 flipline=1 want=2 wantfast=some wantfb=1 wantmode=own1
good line3_flips_always_rd flipall=1 fliprd=3 flipline=3 want=2 wantfast=nofour wantfb=1 wantmode=own1
# no card; cards that fail: each must be said, and the old contents must be back wherever the card lets them
good no_card               nocard=1 want=3 wantfast=none
good first_read_fails      rdfail=3 want=4 wantfast=none
good a_write_fails         wrfail=11 want=5 wantfast=some
good read_back_fails       rdfail=20 rdto=20 want=6 wantfast=some
good card_keeps_wrong_byte badstore=20 want=7 wantfast=some
good write_back_fails      backfail=1 want=8
good lines_flip_always     flipall=1 flipwr=3 want=8 wantfast=some wantmode=own1
# deliberate faults of the design
mutant m_pattern_byte 1
mutant m_no_write_back 2
mutant m_no_read_back 4
echo "$n of $t runs of bench test 0i as they must be"
[ $n = $t ]
