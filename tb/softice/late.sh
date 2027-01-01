#!/bin/sh
# tb/softice/late.sh: how many clocks later the program starts when the disk's ROM is fetched from the flash, in
# the build for the SoftIce module (session SI1).  tb/ide/top.sh compares its runs with this number (LATE_SI);
# it is the present module's 1,055,700 with this build's longer fetch (the plain read command, the letters and
# the check word behind the ROM).  From the repository root, after make -C tb MMU=1 SI=1 ide-bins.
# The reference run's refresh timer must start at the number modulo its period (640 clocks), so the run is
# repeated until the two agree.  NO SOFTICE BOARD EXISTS: simulation only.
A=${ADIR:-build/adapter030si}
LIDE=${LIDE_ROM:-$HOME/Devel/m68k-docs/ide/lide-release-40.12/lide.rom}
whole() { grep -E '^phase [0-9]+, waits' | sed -e 's/; cycles.*//' -e 's/.*: \([0-9]*\) clocks$/\1/'; }
# two loads: one alone can agree with a neighbouring number (the copy load's run does not move with the refresh
# timer, and on 1 January 2027 it agreed with 1,055,952 where the others say 1,055,940)
b1=$(nice -n 19 $A/tb_adapter_ide $A/prof_bench_c.bin lide=$LIDE card=8192 2>&1 > /dev/null | whole)
b2=$(nice -n 19 $A/tb_adapter_ide $A/prof_copy.bin lide=$LIDE card=8192 2>&1 > /dev/null | whole)
[ -n "$b1" ] && [ -n "$b2" ] || { echo "late: a run with the board failed" >&2; exit 1; }
rph=0
for i in 1 2 3 4 5 6 7 8; do
  r1=$(nice -n 19 $A/tb_adapter $A/prof_bench_c.bin refph=$rph 2>&1 > /dev/null | whole)
  r2=$(nice -n 19 $A/tb_adapter $A/prof_copy.bin refph=$rph 2>&1 > /dev/null | whole)
  [ -n "$r1" ] && [ -n "$r2" ] || { echo "late: a reference run failed" >&2; exit 1; }
  d=$((b1 - r1))
  [ $((d % 640)) = $rph ] && [ $((b2 - r2)) = $d ] && { echo $d; exit 0; }
  rph=$((d % 640))
done
echo "late: the runs do not agree" >&2; exit 1
