#!/bin/bash
# syn/fast/same12net.sh: the 12x files are the same circuits as before the test speeds (session F1).
# From the repository root:
#   syn/fast/same12net.sh [selftest] [BASE] [names...]    BASE: the commit to compare with (default b63066e, where F1 began)
#                                              names: of syn/carol/build.sh (default: its four)
# The commit BASE is unpacked under build/fast/same12net/base and each name is synthesised there and here, with
# syn/carol/build.sh's own synthesis step.  syn/fast/isonet.py then compares the two netlists module by module
# without looking at names: same cells, same parameters, same connections.  A 12x netlist that is the same
# circuit places and routes as it did, so the placements of before stand.  (Yosys' mapping follows the order in
# which cells are made, so new logic that is merely switched off by a parameter would map differently: at 12x
# the new parts are not built at all.  tb/fast/same12.sh proves the same thing formally, module by module.)
# (B1) BASEREV=N: the base's debug line revision is set to N before it is synthesised (b64_top.v's DBG_REV and the
# number syn/carol/idcheck.py expects), for a base that differs from this tree in that number alone and in what is
# not built at 12x: syn/fast/same12net.sh 6028e46 with BASEREV=8 compares with main and the cache switch, before
# the test speeds were merged.
# Must-fail: syn/fast/same12net.sh selftest compares the 68030's netlist with the 68020's, which must differ.
set -e -o pipefail
BASE=b63066e
[ "$1" = selftest ] && { ST=1; shift; }      # (B1) selftest may stand in front of a BASE
case $1 in carol68k_*|"") ;; *) BASE=$1; shift ;; esac
NAMES=${*:-carol68k_030_fpu_rise carol68k_030_fpu_fall carol68k_020_fpu_rise carol68k_020_fpu_fall}
O=build/fast/same12net; mkdir -p $O/base $O/new
[ -f $O/base/.commit ] && [ "$(cat $O/base/.commit)" = "$(git rev-parse $BASE)" ] || { rm -rf $O/base; mkdir -p $O/base; git archive $BASE | tar xf - -C $O/base; git rev-parse $BASE > $O/base/.commit; }
if [ -n "$BASEREV" ] && [ ! -f $O/base/.rev$BASEREV ]; then
  sed -i '' -e "s/localparam \[3:0\] DBG_REV = 4'd[2-9];/localparam [3:0] DBG_REV = 4'd$BASEREV;/" $O/base/rtl/adapter/b64_top.v
  sed -i '' -e "s/^B = [0-9]* << 4/B = $BASEREV << 4/" $O/base/syn/carol/idcheck.py
  grep -q "DBG_REV = 4'd$BASEREV;" $O/base/rtl/adapter/b64_top.v && grep -q "^B = $BASEREV << 4" $O/base/syn/carol/idcheck.py || { echo "BASEREV: the base's revision could not be set"; exit 1; }
  : > $O/base/.rev$BASEREV
fi
bad=0
for n in $NAMES; do
  # (one synthesis at a time: a shared machine; the base's netlist is kept for the next call)
  [ -f $O/base/out/$n/net.json ] && [ -f $O/base/out/$n/id.txt ] || (cd $O/base && CAROL_OUT=out STEP=synth nice -n 19 syn/carol/build.sh $n > out_$n.txt 2>&1)
  CAROL_OUT=$O/new STEP=synth nice -n 19 syn/carol/build.sh $n > $O/new_$n.txt 2>&1
  for w in sdram sdspi flash; do      # the three modules have the names Yosys gave them before
    a=$( (grep -o "paramod[^ .']*b64_$w[^ .']*" $O/base/out/$n/yosys.log || true) | sort -u | head -1); b=$( (grep -o "paramod[^ .']*b64_$w[^ .']*" $O/new/$n/yosys.log || true) | sort -u | head -1)
    [ "$a" = "$b" ] || { echo "FAIL  $n: b64_$w is elaborated as '$b', before as '$a'"; bad=$((bad + 1)); }
  done
  if python3 syn/fast/isonet.py $O/base/out/$n/net.json $O/new/$n/net.json > $O/iso_$n.txt; then echo "pass  $n: the same circuit as $BASE ($(grep -c '^same' $O/iso_$n.txt) modules, $(grep 'b64_top' $O/iso_$n.txt | sed 's/.*: \([0-9]*\) and.*/\1/') cells in the adapter)"
  else echo "FAIL  $n differs from $BASE"; grep DIFFER $O/iso_$n.txt; bad=$((bad + 1)); fi
done
if [ -n "$ST" ]; then
  if python3 syn/fast/isonet.py $O/new/carol68k_030_fpu_rise/net.json $O/new/carol68k_020_fpu_rise/net.json > $O/iso_selftest.txt; then echo "FAIL  selftest: the 68030 and the 68020 compare as the same"; bad=$((bad + 1)); else echo "pass  selftest: the 68030's netlist and the 68020's differ, and the comparison says so"; fi
fi
[ $bad = 0 ] && echo "same12net: PASS" || { echo "same12net: FAIL"; exit 1; }
