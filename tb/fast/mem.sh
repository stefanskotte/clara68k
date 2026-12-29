#!/bin/sh
# tb/fast/mem.sh: the memory test of the test speeds in simulation (session F1), from the repository root
# (make -C tb fastmem).  For each speed and read edge: the SDRAM's loop delay (clock out plus data in) across the
# edge's window, where the test must pass (its first line names the file, two passes end in "ok", green, never
# red, and the SDRAM model sees no rule broken, its rules being in nanoseconds), and beyond each end of the
# window, where the test's own compare must report errors.  Then a data line stuck, the PLL that never locks
# (no clock may reach the SDRAM or the serial line), and the file's own constants with the serial rate measured
# in nanoseconds (8,680.6 ns a bit at 115,200 baud).
# The windows (docs/ADAPTER_SPEC.md 12.5), with T the clock's period, 5.4 ns the SDRAM's access time and
# 2.5 ns its hold time: rising edge T/2 - 2.5 to 1.5 T - 5.4; falling edge a clock later T - 2.5 to 2 T - 5.4;
# falling edge up to T - 5.4.
D=${FMDIR:-build/fastmem}
R=$D/results.txt; : > $R
# run NAME BIN must(ok|errors|nolock) FILE args...
run() {
  n=$1; b=$2; must=$3; file=$4; shift 4
  [ -z "$ONLY" ] || case $n in *$ONLY*) ;; *) return ;; esac
  $D/$b "$@" > $D/$n.out 2> $D/$n.err; rc=$?
  first=$(grep -m1 'memory test' $D/$n.out)
  case $must in
    ok) if [ $rc = 0 ] && [ "$(grep -c '^pass .*: ok, all passes: errors 0,' $D/$n.out)" -ge 2 ] && ! grep -q '^ERROR' $D/$n.out && grep -q 'red never' $D/$n.err && echo "$first" | grep -q "bitstream $file,"; then
          echo "pass  $n: $first; $(grep -c '^pass' $D/$n.out) passes ok; $(grep -o 'rule errors [0-9]*' $D/$n.err)" >> $R
        else echo "FAIL  $n: $(tail -2 $D/$n.err | tr '\n' ' ')" >> $R; fi ;;
    errors) if grep -q '^ERROR' $D/$n.out && grep -q 'red on' $D/$n.err; then echo "pass  $n (the test reports errors, as it must: $(grep -c '^ERROR' $D/$n.out) lines, the first: $(grep -m1 '^ERROR' $D/$n.out | cut -c1-80))" >> $R
        elif [ $rc != 0 ] && grep -q 'serial: no stop bit' $D/$n.err; then echo "pass  $n (nothing readable on the serial line, as it must: $(tail -1 $D/$n.err | cut -c1-90))" >> $R
        else echo "FAIL  $n: no error was reported" >> $R; fi ;;
    nolock) if [ $rc = 0 ]; then echo "pass  $n ($(grep 'no lock' $D/$n.err))" >> $R; else echo "FAIL  $n: $(tail -1 $D/$n.err)" >> $R; fi ;;
  esac
}
J=${TBJ:-3}
go() { while [ "$(jobs -pr | wc -l)" -ge "$J" ]; do sleep 1; done; }
for S in ${FAST:-16 20 22}; do
  T=$(python3 -c "print(140.97 / $S)")
  w() { python3 -c "T=$T; print(round($1, 2))"; }
  # rising edge
  for d in $(w "T/2-2.5+0.3") $(w "T-3.95") $(w "1.5*T-5.4-0.3"); do go; run x${S}_rise_loop_delay_${d}ns mt_fast${S}rise ok fast_sdram_${S}x_rise sdd=$d & done
  go; run x${S}_rise_loop_delay_$(w "T/2-2.5-0.7")ns_too_short mt_fast${S}rise errors - sdd=$(w "T/2-2.5-0.7") max=40e6 &
  go; run x${S}_rise_loop_delay_$(w "1.5*T-5.4+0.7")ns_too_long mt_fast${S}rise errors - sdd=$(w "1.5*T-5.4+0.7") max=40e6 &
  # the falling edge a clock later
  for d in $(w "T-2.5+0.3") $(w "1.5*T-3.95") $(w "2*T-5.4-0.3"); do go; run x${S}_late_loop_delay_${d}ns mt_fast${S}late ok fast_sdram_${S}x_late sdd=$d & done
  go; run x${S}_late_loop_delay_$(w "T-2.5-0.7")ns_too_short mt_fast${S}late errors - sdd=$(w "T-2.5-0.7") max=40e6 &
  go; run x${S}_late_loop_delay_$(w "2*T-5.4+0.7")ns_too_long mt_fast${S}late errors - sdd=$(w "2*T-5.4+0.7") max=40e6 &
  if [ $S = 16 ]; then
    go; run x16_fall_loop_delay_2ns mt_fast16fall ok fast_sdram_16x_fall sdd=2 &
    go; run x16_fall_loop_delay_4.5ns_too_long mt_fast16fall errors - sdd=4.5 max=40e6 &
  fi
  E=rise
  go; run x${S}_new_clock_at_0ns mt_fast${S}$E ok fast_sdram_${S}x_$E pll=0 &
  go; run x${S}_new_clock_at_6ns mt_fast${S}$E ok fast_sdram_${S}x_$E pll=6 &
  go; run x${S}_data_line_3_stuck mt_fast${S}$E errors - stuck=3 max=40e6 &
  go; run x${S}_one_bit_wrong_in_every_99991st_sample mt_fast${S}$E errors - flip=99991 max=60e6 &
  go; run x${S}_pll_never_locks mt_fast${S}$E nolock - nolock=1 max=3e6 &
  # the file's own constants; the serial bit as the bench measures it is 8,680.6 ns in clocks of this speed
  go; run x${S}_real_constants mt_fast${S}real ok fast_sdram_${S}x_$E lockbit=16 baud=$(python3 -c "print(round(1e9 / 115200 / $T))") passes=2 max=900e6 &
  go; run x${S}_real_constants_serial_rate_of_12x mt_fast${S}real errors - lockbit=16 baud=739 passes=1 max=60e6 &
done
wait
grep -v '^pass' $R
n=$(grep -c '^pass' $R); t=$(wc -l < $R | tr -d ' ')
echo "fastmem: $n of $t runs pass"
[ "$n" = "$t" ]
