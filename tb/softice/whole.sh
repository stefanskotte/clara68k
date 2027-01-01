#!/bin/sh
# tb/softice/whole.sh: what is only the SoftIce build's, in the whole design (session SI1; docs/SOFTICE.md 6).
# NO SOFTICE BOARD EXISTS: simulation only.  From the repository root, after
#   make -C tb MMU=1 SI=1 adapter ide       (the two lists build the benches this script runs)
#   sh tb/softice/whole.sh
# 1. The test ROM on the good board, at the two ends of the estimate of the memory's loop delay.
# 2. Faults of a board planted at the memory's pins (sdram32_model.h, sdpin=1 to 7: a byte mask dead, two masks
#    exchanged, two data lines joined, a mask stuck high, two lines of different bytes joined, a data line
#    open, an address line stuck): every one must fail: in the model's checks, or in the test ROM, which finds the wrong data
#    (its "FAIL nnnn").
# 3. Faults planted in the controller (b64_sdram32.v fault[9:7] through fault5: the two middle masks exchanged,
#    a precharge straight behind a write, the second long word of a read from the first one's column): every
#    one must fail.
# 4. The flash (tb_adapter's flbad=1 to 6: a bit of the ROM changed, the letters wrong, the tail cut short, the
#    ROM at the present module's place only, the check word wrong, a bit of the ROM's end changed): the
#    program that expects NO disk board must pass with each, and the program that expects the board must pass
#    with the good flash and no card.  With lide.rom absent part 4 is skipped and the script says so.
# TBJ=N: at most N runs at once (default 2); TBJ=auto: one while the load is 7 or more, three below.
A=${ADIR:-build/adapter030si}
O=$A/siwhole
LIDE=${LIDE_ROM:-$HOME/Devel/m68k-docs/ide/lide-release-40.12/lide.rom}
SHA=e151f10b75678537ab93144d80c26bf3dde2aabad1305d64428f95974b893b37
TBJ=${TBJ:-2}
mkdir -p $O
: > $O/results.txt
go() { while :; do
         m=$TBJ; [ "$TBJ" != auto ] || { if [ "$(sysctl -n vm.loadavg | awk '{ print int($2) }')" -ge 7 ]; then m=1; else m=3; fi; }
         [ "$(jobs -pr | wc -l)" -ge "$m" ] || break; sleep 3
       done; }
run() { n=$1; b=$2; r=$3; shift 3; nice -n 19 $A/$b $A/$r "$@" > $O/$n.out 2> $O/$n.err; echo $? > $O/$n.rc; }
res() { echo "$1  $2" >> $O/results.txt; }

go; run good_L2.0 tb_adapter rom.bin sdd=2.0 &
go; run good_L4.2 tb_adapter rom.bin sdd=4.2 phase=7 waits=2 seed=5 &
# (expect=any: wrong data from the memory shows in the model's checks or in the test ROM's own "FAIL nnnn")
for f in 1 2 3 4 5 6 7; do go; run pin_$f tb_adapter rom.bin sdpin=$f expect=any max=9000000 & done
for f in 1 2 4; do go; run ctl_$f tb_adapter_flt rom.bin fault5=$f expect=any max=9000000 & done
have=1
if [ ! -f "$LIDE" ]; then have=0; echo "SKIPPED: no file $LIDE; the runs with lide.rom are left out"
elif [ "$(shasum -a 256 < "$LIDE" | cut -d' ' -f1)" != "$SHA" ]; then echo "FAIL: $LIDE is not Release-40.12"; exit 1; fi
if [ $have = 1 ]; then
  go; run flash_good_no_card tb_adapter_ide ide_1.bin lide=$LIDE &
  for f in 1 2 3 4 5 6; do go; run flash_bad_$f tb_adapter_ide ide_2.bin lide=$LIDE flbad=$f & done
fi
go; run flash_empty tb_adapter_ide ide_2.bin &
wait

for n in good_L2.0 good_L4.2; do
  if [ "$(cat $O/$n.rc)" = 0 ] && cmp -s $O/$n.out tb/adapter/rom/rom.exp; then res pass "$n: the test ROM's text is right; $(grep 'checker errors' $O/$n.err | sed 's/.*clocks; //')"; else res FAIL "$n"; fi
done
# a must-fail run: the bench ends with status 0 when the run failed, as expect=any asks
for n in pin_1 pin_2 pin_3 pin_4 pin_5 pin_6 pin_7 ctl_1 ctl_2 ctl_4; do
  if [ "$(cat $O/$n.rc)" = 0 ]; then res pass "$n fails, as it must: $( (grep -m1 CHECK $O/$n.err || grep -m1 FAIL $O/$n.out) | sed 's/.*]: //' | cut -c1-150)"
  else res FAIL "$n: the run did not fail"; fi
done
for n in flash_good_no_card flash_bad_1 flash_bad_2 flash_bad_3 flash_bad_4 flash_bad_5 flash_bad_6 flash_empty; do
  [ -f $O/$n.rc ] || continue
  if [ "$(cat $O/$n.rc)" = 0 ] && grep -q '^PASS$' $O/$n.out; then res pass "$n: the program's PASS"; else res FAIL "$n: $(grep -m1 -E '^FAIL' $O/$n.out $O/$n.err | cut -c1-120)"; fi
done
cat $O/results.txt
n=$(grep -c '^pass' $O/results.txt); t=$(wc -l < $O/results.txt | tr -d ' ')
echo "softice whole: $n of $t runs pass"
[ "$n" = "$t" ]
