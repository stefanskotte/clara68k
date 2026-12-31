#!/bin/bash
# syn/softice/same.sh [BASE]: the build for the present module did not change (session SI1; docs/SOFTICE.md 6.4).
# BASE is the commit where the session began (default d37ce3b, revision 12).  From the repository root.
# 1. The source.  Outside rtl/softice the session changed three files of the design (b64_top.v, b64_ports.v,
#    b64_flash.v), and every changed line stands behind the defines B64_SD32 or B64_SOFTICE, which no build for
#    the present module sets.  The check: each of the three files is run through the preprocessor (verilator -E,
#    comments and line marks left out) without those two defines, for every combination of the other defines the
#    files ask about, here and in BASE: the text must be the same, byte for byte.  With one of the two defines
#    set it must differ (the check of the check).  Every other file under rtl/ outside rtl/softice, and the
#    build scripts of the present module (syn/ but for syn/softice and one tool, below), must be BASE's files.
# 2. The netlists (NET=1, an hour): two files of the present module, 12x and 22x, synthesised here and in BASE by
#    their own build scripts and compared as circuits (syn/fast/isonet.py: same cells, parameters, connections).
# syn/fast/paths.py changed in one constant's place (the numbers of pin registers, now a tuple the SoftIce
# script replaces): it is run on a placed report of BASE's by the present module's own pack step, not here.
set -e -o pipefail
export PATH="$PWD/.venv/bin:$HOME/Devel/cleanroom-68020/.venv/bin:/opt/homebrew/bin:$PATH"
BASE=${1:-d37ce3b}
O=build/softice/same; mkdir -p $O
[ -f $O/base/.commit ] && [ "$(cat $O/base/.commit)" = "$(git rev-parse $BASE)" ] || { rm -rf $O/base; mkdir -p $O/base; git archive $BASE | tar xf - -C $O/base; git rev-parse $BASE > $O/base/.commit; }
bad=0
F="rtl/adapter/b64_top.v rtl/adapter/b64_ports.v rtl/adapter/b64_flash.v"
# every other file of the design and of the present module's build
ch=$(git diff --name-only $BASE -- rtl syn tools/ide | grep -v -e '^rtl/softice/' -e '^syn/softice/' | sort | tr '\n' ' ')
[ "$ch" = "rtl/adapter/b64_flash.v rtl/adapter/b64_ports.v rtl/adapter/b64_top.v syn/fast/paths.py " ] || { echo "FAIL  other files changed: $ch"; bad=1; }
[ -z "$(git status --porcelain -- rtl syn tools)" ] || { echo "FAIL  changes that are not committed under rtl, syn or tools"; bad=1; }
D="B64_FAST B64_FAULTS B64_IDE CR_ISIDE CR68020_FPU CR68030 SYNTHESIS YOSYS"
pp() { verilator -E -P -Wno-fatal "$@" 2>/dev/null | grep -v '^ *$' | shasum -a 256 | cut -d' ' -f1; }
n=0
for i in $(seq 0 255); do
  defs=; k=0
  for d in $D; do [ $(( (i >> k) & 1 )) = 1 ] && defs="$defs +define+$d"; k=$((k + 1)); done
  for f in $F; do
    a=$(pp $defs $O/base/$f); b=$(pp $defs $f); n=$((n + 1))
    [ -n "$a" ] && [ "$a" = "$b" ] || { echo "FAIL  $f differs from $BASE with:$defs"; bad=$((bad + 1)); }
  done
done
echo "source: $n comparisons of the preprocessed text"
for f in $F; do
  a=$(pp +define+B64_IDE $O/base/$f); b=$(pp +define+B64_IDE +define+B64_SD32 +define+B64_SOFTICE $f)
  [ "$a" != "$b" ] || { echo "FAIL  the check of the check: $f with the SoftIce defines is $BASE's text"; bad=$((bad + 1)); }
done
if [ -n "$NET" ]; then
  iso() {   # NAME SCRIPT OUTVAR
    n=$1
    [ -f $O/base/out/$n/net.json ] || (cd $O/base && env $3=out STEP=synth nice -n 19 $2 $n > out_$n.txt 2>&1)
    env $3=$O/new STEP=synth nice -n 19 $2 $n > $O/new_$n.txt 2>&1
    if python3 syn/fast/isonet.py $O/base/out/$n/net.json $O/new/$n/net.json > $O/iso_$n.txt; then echo "pass  $n: the same circuit as $BASE ($(grep -c '^same' $O/iso_$n.txt) modules)"
    else echo "FAIL  $n differs from $BASE"; grep DIFFER $O/iso_$n.txt; bad=$((bad + 1)); fi
  }
  iso carol68k_030_fpu_rise syn/carol/build.sh CAROL_OUT
  iso carol68k_030_fpu_22x_rise syn/fast/build.sh FAST_OUT
  if python3 syn/fast/isonet.py $O/new/carol68k_030_fpu_rise/net.json $O/new/carol68k_030_fpu_22x_rise/net.json > $O/iso_selftest.txt; then echo "FAIL  the check of the check: 12x and 22x compare as the same"; bad=$((bad + 1)); else echo "pass  the check of the check: 12x and 22x differ"; fi
fi
[ $bad = 0 ] && echo "same: PASS" || { echo "same: FAIL ($bad)"; exit 1; }
