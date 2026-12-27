#!/bin/sh
# tb/pp020.sh [COMMIT]: is the 68020 build's source the same text as in COMMIT?  The default is the commit of
# session C1 that changed it last on purpose (the cache switch: the core's cache_wr, b64_ports.v, both caches and
# b64_top.v; before that the default was the merge of session S6, 7ac5e41).
# rtl/cr68020.v, rtl/adapter/b64_top.v, b64_ports.v and (S9) the two caches are given to the preprocessor (verilator -E -P)
# without CR68030 under seven sets of defines, from the commit and from the working tree; with white space
# removed the texts must be the same bytes.  The four ROM files of the 68020 build must be the commit's too.
# From the repository root; a few seconds.
set -e
cd "$(dirname "$0")/.."
export PATH="$PWD/.venv/bin:$HOME/Devel/cleanroom-68020/.venv/bin:/opt/homebrew/bin:$PATH"
C=${1:-e3119bc}
O=build/pp020; rm -rf $O; mkdir -p $O/old/rtl/adapter $O/new
git archive "$C" rtl | tar -x -C $O/old
bad=0; n=0
for f in rtl/cr68020.v rtl/adapter/b64_top.v rtl/adapter/b64_ports.v rtl/adapter/b64_dcache.v rtl/adapter/b64_icache.v; do
  for d in "" "+define+CR68020_FPU" "+define+CR_CHECK" "+define+CR_CHECK +define+CR68020_FPU" "+define+YOSYS" \
           "+define+YOSYS +define+CR68020_FPU +define+B64_IDE" "+define+B64_IDE +define+B64_FAULTS"; do
    verilator -E -P -I$O/old/rtl -I$O/old/rtl/adapter $d $O/old/$f 2>/dev/null | tr -d ' \t\n\r' > $O/a.txt
    verilator -E -P -Irtl -Irtl/adapter $d $f 2>/dev/null | tr -d ' \t\n\r' > $O/b.txt
    n=$((n + 1))
    [ -s $O/a.txt ] || { echo "pp020: FAIL, no text from the preprocessor for $f ($d)"; bad=1; }
    cmp -s $O/a.txt $O/b.txt || { echo "pp020: FAIL, $f differs with defines '$d'"; bad=1; }
  done
done
for r in erom.hex from.hex erom_fpu.hex from_fpu.hex; do
  cmp -s $O/old/rtl/gen/$r rtl/gen/$r || { echo "pp020: FAIL, rtl/gen/$r differs"; bad=1; }
done
[ $bad = 0 ] && echo "pp020: the 68020 build's source is the text of $C ($n comparisons), and its four ROM files are the same bytes"
exit $bad
