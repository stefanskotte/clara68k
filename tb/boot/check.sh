#!/bin/sh
# The slot test of tb/boot (README.md, "The Amiga's answer in step with 7M"), from the repository root:
#   sh tb/boot/check.sh DIR
# DIR/tb_boot is the design's default, DIR_o3l3/tb_boot the build with PHASE_OFS 3 and DTACK_LAT 3 (the default
# until 26 December 2026; the default is 1 and 3 since), DIR/slot.bin the small ROM (rom/slot.s).  The Amiga's DTACK comes 56 ns after the
# rising edge that begins S4, which a 68000 takes (up to 60.5 ns), and chip bus read data is there only in the
# processor's slot.  The default must run the ROM with every cycle in 4 clocks of 7M and no read lost; the
# build with 3 and 3 must fail the same run.
B=$1
CHK="diag=1 max=6000000 gary=56"
for f in $B/tb_boot ${B}_o3l3/tb_boot $B/slot.bin; do [ -f $f ] || { echo "FAIL  $f is not there"; exit 1; }; done
$B/tb_boot $B/slot.bin $CHK > $B/check.out 2>&1
${B}_o3l3/tb_boot $B/slot.bin $CHK > $B/check_o3l3.out 2>&1
ok() {
  grep -q "serial: PASS 0008" $1 && grep -q " 0 of 5, 0 of 6, 0 longer" $1 && grep -q "had gone: 0" $1
}
if ok $B/check.out; then
  echo "pass  the default takes a DTACK 56 ns after the rising edge of S4 in the clock a 68000 takes it"
else
  echo "FAIL  the default: $(grep -E 'serial:' $B/check.out | tr '\n' ' ')$(grep -o 'DTACK: .*had gone: [0-9]*' $B/check.out)"
  exit 1
fi
if ok $B/check_o3l3.out; then
  echo "FAIL  the build with 3 and 3 did not fail"
  exit 1
fi
grep -q "cycles answered" $B/check_o3l3.out || { echo "FAIL  the build with 3 and 3 did not run"; exit 1; }
echo "pass  the build with 3 and 3 fails, as it must: $(grep -E 'serial:' $B/check_o3l3.out | tr '\n' ' ')$(grep -o 'DTACK: .*had gone: [0-9]*' $B/check_o3l3.out)"
