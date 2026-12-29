#!/bin/sh
# The simulations of bench test 0h (rtl/a7/a7_0h_sd4.v: an SD card read in its own mode with one data line and
# with four, read only; session D2), from the repository root:   sh tb/a7/run_h.sh     (make -C tb a7h)
# The bench is tb/a7/tb_sd4.cpp on a model of a card in that mode (tb/a7/sdmode_model.h); three streams of eight
# sectors in each of the four parts.  The words:
#   good NAME settings     the run must end with the result named in want= (default 1) and nothing wrong
#   mutant NAME F settings the design built with the deliberate fault F (the parameter FAULT): the run must not be
#                          good
# Set VJ= for the number of compilers at once (default 2).
set -e
export PATH="$PWD/.venv/bin:$HOME/Devel/cleanroom-68020/.venv/bin:/opt/homebrew/bin:$PATH"
A=${A7DIR:-build/a7}; mkdir -p $A
for F in 0 1 2 4; do
  verilator --cc --exe --build -j ${VJ:-2} -O2 -Wno-fatal -Wno-WIDTH -Wno-UNUSED -Wno-DECLFILENAME -CFLAGS "-O2 -std=c++17 -DNSTREAMS=3 -DNSLEN=8" \
    -GPWR_MS=1 -GA41_US=300 -GSTREAMS=3 -GSLEN=8 -GSWAIT=150 -GFWAIT=1500 -GBWAIT=20000 -GBAUD=8 -GGAP=13 -GFAULT=$F --top-module a7_sd4 \
    rtl/a7/a7_uart_tx.v rtl/a7/a7_0h_sd4.v tb/adapter/ecp5_sim.v tb/a7/tb_sd4.cpp \
    --Mdir $A/obj_h$F -o ../tb_sd4_$F > $A/h_build$F.log 2>&1 || { tail -20 $A/h_build$F.log; exit 1; }
done
# ... and once with the numbers of the board's build: 64 streams of 256 sectors in a part (8 MB), the search's
# and the blocks' waits as on the board; only the wait after the start is short
verilator --cc --exe --build -j ${VJ:-2} -O2 -Wno-fatal -Wno-WIDTH -Wno-UNUSED -Wno-DECLFILENAME -CFLAGS "-O2 -std=c++17 -DNSTREAMS=64 -DNSLEN=256" \
  -GPWR_MS=1 -GBAUD=8 -GGAP=13 --top-module a7_sd4 \
  rtl/a7/a7_uart_tx.v rtl/a7/a7_0h_sd4.v tb/adapter/ecp5_sim.v tb/a7/tb_sd4.cpp \
  --Mdir $A/obj_hfull -o ../tb_sd4_full > $A/h_buildfull.log 2>&1 || { tail -20 $A/h_buildfull.log; exit 1; }
set +e
n=0; t=0
good() { name=$1; shift; t=$((t + 1))
  if $A/tb_sd4_0 "$@" > $A/h_$name.out 2>&1; then n=$((n + 1)); echo "pass  $name: $(grep 'serial: 0h' $A/h_$name.out | sed -e 's/BENCH: serial: 0h //' -e 's/ kb=.*//' | tr '\n' ';' | cut -c1-150)"
  else echo "FAIL  $name"; grep WRONG $A/h_$name.out | head -5; fi; }
mutant() { name=$1; f=$2; shift 2; t=$((t + 1))
  if $A/tb_sd4_$f "$@" > $A/h_$name.out 2>&1; then echo "FAIL  $name: NOT NOTICED"
  else n=$((n + 1)); echo "pass  $name (noticed: $(grep -m1 WRONG $A/h_$name.out | cut -c15-110))"; fi; }
# cards that are in order: one that switches to high speed; one that counts in bytes; cards whose lines change
# early and late against the clock (the search must find each one's row)
good card_hs
good card_counts_in_bytes   ccs=0
good card_lines_early       dly=2 dlyhs=3
good card_lines_late        dly=13 dlyhs=13.5
good card_lines_unsure_long unc=9
# a card that is slow as real ones are: 1 ms before a stream's first block, 0.12 ms before each later one.  The
# times on the serial line must be the card's
good card_slow              first=1000 each=122
good card_slow_bytes        first=300 each=40 ccs=0 dly=5
# cards that do not switch to high speed: the fast clock is tried all the same (as the Amiga design does), and
# the first line says hs=0
good card_refuses_switch    hs=0
good card_without_cmd6      c6=0
# a card whose lines are nonsense above 25 MHz: the two parts at the fast clock do not run, the result is 2
good card_nonsense_at_fast  maxmhz=25 want=2 wantnp=2
# wrong bits on each of the four lines in every fifth block of a stream: each must be counted, the result is 2
good flip_line_0            flip=5 flipline=0 want=2
good flip_line_1            flip=5 flipline=1 want=2
good flip_line_2            flip=5 flipline=2 want=2
good flip_line_3            flip=7 flipline=3 want=2
# no card (or a card left in SPI mode); a card that never gets ready; a card whose lines are nonsense at every
# clock; a card that stops sending in the middle of a part
good no_card                nocard=1 want=3 wantnp=0
good card_never_ready       never=1 want=4 wantnp=0
good card_nonsense_always   maxmhz=1 want=5 wantnp=0
good card_stops_sending     stall=30 want=6 wantnp=1
# the board's numbers: 8 MB in each part, on a card as slow as the owner's slowest was in SPI mode
t=$((t + 1))
if $A/tb_sd4_full first=1000 each=122 max=3e9 > $A/h_full_size.out 2>&1; then n=$((n + 1)); echo "pass  full_size_slow_card: $(grep 'serial: 0h w' $A/h_full_size.out | sed -e 's/BENCH: serial: 0h //' -e 's/pt=[01/]* //' -e 's/ er=.*//' | tr '\n' ';')"
else echo "FAIL  full_size_slow_card"; grep WRONG $A/h_full_size.out | head -5; fi
# deliberate faults of the design
mutant m_line_2_not_checked 1 flip=5 flipline=2 want=2
mutant m_times_mixed        2 first=1000 each=122
mutant m_first_point        4
# ... and the runs they are judged against are good without the fault: flip_line_2, card_slow and card_hs above
echo "$n of $t runs of bench test 0h as they must be"
[ $n = $t ]
