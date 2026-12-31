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
b=$(nice -n 19 $A/tb_adapter_ide $A/prof_copy.bin lide=$LIDE card=8192 2>&1 > /dev/null | whole)
[ -n "$b" ] || { echo "late: the run with the board failed" >&2; exit 1; }
rph=0
for i in 1 2 3 4 5; do
  r=$(nice -n 19 $A/tb_adapter $A/prof_copy.bin refph=$rph 2>&1 > /dev/null | whole)
  [ -n "$r" ] || { echo "late: the reference run failed" >&2; exit 1; }
  d=$((b - r))
  [ $((d % 640)) = $rph ] && { echo $d; exit 0; }
  rph=$((d % 640))
done
echo "late: the two runs do not agree" >&2; exit 1
