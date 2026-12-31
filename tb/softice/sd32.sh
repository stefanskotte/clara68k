#!/bin/sh
# tb/softice/sd32.sh: the SoftIce module's memory controller alone against the model of its memory (tb_sd32.cpp),
# at every speed and read edge, with its must-fail runs (session SI1; docs/SOFTICE.md 3.7).  From the repository
# root: sh tb/softice/sd32.sh [build] [run]     (default: both).  NO SOFTICE BOARD EXISTS: simulation only.
# A variant is NAME MUL CL EDGE and the controller's waits as b64_top.v sets them at that speed.
export PATH="$HOME/Devel/cleanroom-68020/.venv/bin:/opt/homebrew/bin:$PATH"
B=build/sd32
mkdir -p $B
WHAT=${*:-build run}
V="12:12:2:0:2:2:6:4 12r:12:2:1:2:2:6:4 16:16:3:1:3:3:7:5 16f:16:3:0:3:3:7:5 20:20:3:1:3:3:9:7 22:22:3:1:3:3:10:7 22l:22:3:2:3:3:10:7 22f:22:3:0:3:3:10:7"
bad=0
case " $WHAT " in *" build "*)
  for v in $V; do
    IFS=: read n mul cl e rp rcd rc ras <<X
$v
X
    nice -n 19 verilator --cc --exe --build -j 2 -O2 -Wno-fatal -Wno-WIDTH -Wno-UNUSED -Wno-DECLFILENAME -Wno-PINMISSING \
      -CFLAGS "-O2 -std=c++17 -DMUL=$mul -DTB_CL=$cl -DTB_EDGE=$e -I$PWD/tb/softice" -GCL=$cl -GRD_EDGE=$e -GT_RP=$rp -GT_RCD=$rcd -GT_RC=$rc -GT_RAS=$ras \
      -GREF_CLKS=$((160 * mul / 3)) -GINIT_CLKS=$((1425 * mul)) --top-module b64_sdram32 rtl/softice/b64_sdram32.v tb/softice/tb_sd32.cpp \
      --Mdir $B/obj_$n -o ../tb_sd32_$n > $B/build_$n.log 2>&1 || { echo "ERROR tb_sd32_$n does not build"; tail -5 $B/build_$n.log; exit 2; }
  done ;;
esac
case " $WHAT " in *" run "*) ;; *) exit 0 ;; esac
L=$B/runs.txt
: > $L
# the estimate of the loop delay L on this board is 2.0 to 4.2 ns (docs/SOFTICE.md 3.6); sdd is L in the bench
for s in 1 2 3; do echo "12_falling_edge_seed_$s 12 seed=$s sdd=$((s + 1))" >> $L; done
echo "12_falling_edge_L_0 12 sdd=0" >> $L
echo "12_falling_edge_L_5.5 12 sdd=5.5 seed=4" >> $L
echo "!12_falling_edge_L_6.5_is_outside_its_window 12 sdd=6.5 expect=fail nolat=1" >> $L
echo "12_rising_edge_L_4 12r sdd=4 seed=5" >> $L
echo "12_rising_edge_L_9 12r sdd=9 seed=6" >> $L
echo "!12_rising_edge_L_2.5_is_outside_its_window 12r sdd=2.5 expect=fail nolat=1" >> $L
for m in 16 20 22; do
  echo "${m}_rising_edge_L_2 $m sdd=2 seed=$m" >> $L
  echo "${m}_rising_edge_L_3 $m sdd=3 seed=$((m + 1))" >> $L
  echo "${m}_rising_edge_L_4 $m sdd=4 seed=$((m + 2))" >> $L
done
echo "16_rising_edge_L_7 16 sdd=7" >> $L
echo "!16_rising_edge_L_1.2_is_outside_its_window 16 sdd=1.2 expect=fail nolat=1" >> $L
echo "!22_rising_edge_L_5_is_outside_its_window 22 sdd=5 expect=fail nolat=1" >> $L
echo "16_falling_edge_L_2.5 16f sdd=2.5" >> $L
echo "22_falling_edge_L_0.5 22f sdd=0.5" >> $L
echo "!22_falling_edge_L_2_is_outside_its_window 22f sdd=2 expect=fail nolat=1" >> $L
echo "22_late_edge_L_5 22l sdd=5" >> $L
echo "!22_late_edge_L_3_is_outside_its_window 22l sdd=3 expect=fail nolat=1" >> $L
# the controller's planted faults (b64_sdram32.v, fault[9:0]); [2] is the order of reads against buffered writes
for f in 1:tRP_a_clock_short 2:refresh_at_half_the_rate 4:reads_overtake_buffered_writes 8:tRCD_a_clock_short 16:tRC_a_clock_short \
         32:precharge_does_not_wait_for_tRAS 128:two_byte_masks_exchanged 256:precharge_straight_behind_a_write 512:second_long_word_from_the_first_column; do
  for m in 12 22; do
    # (at 12x, and at 16x, a precharge never has to wait for tRAS: its clocks have always passed; the fault shows at 20x and 22x)
    [ $m${f%:*} = 1232 ] || echo "!${m}_fault_${f#*:} $m fault=${f%:*} expect=fail nolat=1 sdd=3" >> $L
  done
done
echo "!20_fault_precharge_does_not_wait_for_tRAS 20 fault=32 expect=fail nolat=1 sdd=3" >> $L
echo "!22_late_edge_fault_data_counted_a_clock_early 22l fault=64 sdd=5 expect=fail nolat=1" >> $L
# faults of the board at the memory's pins (sdram32_model.h, pin_fault)
for f in 1:byte_mask_2_dead_low 2:byte_masks_1_and_2_exchanged 3:data_lines_8_and_9_joined 4:byte_mask_0_stuck_high 5:data_lines_15_and_31_joined \
         6:data_line_20_open 7:address_line_8_stuck_low; do
  echo "!12_board_${f#*:} 12 sdpin=${f%:*} expect=fail nolat=1 sdd=3" >> $L
  echo "!22_board_${f#*:} 22 sdpin=${f%:*} expect=fail nolat=1 sdd=3" >> $L
done
n=0
while read name v args; do
  n=$((n + 1))
  if $B/tb_sd32_$v $args > $B/$n.out 2> $B/$n.err; then echo "pass  $name"; else echo "FAIL  $name ($B/$n.err)"; bad=1; fi
done < $L
[ $bad = 0 ] && echo "sd32: all $n runs as expected" || echo "sd32: FAILED"
exit $bad
