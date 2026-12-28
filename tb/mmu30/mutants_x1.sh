#!/bin/sh
# tb/mmu30/mutants_x1.sh: the hold of interrupts behind RTE of a bus fault frame (session X1; docs/MMU_SPEC.md 10.3),
# broken on purpose in a copy of rtl/cr68020.v under build/: the directed program tb/mmu30/ir.s must fail with each.
# From the repository root, after tb/mmu30/build.sh.  (The restart sweep's run -q has the same two builds:
# tb/restart/mutants030.sh q_first q_never.)
set -e
cd "$(dirname "$0")/../.."
export PATH="$HOME/Devel/cleanroom-68020/.venv/bin:/opt/homebrew/bin:$PATH"
M=build/p30x1
bad=0
one() {  # name, the text as it is, the broken text, what is broken
  mkdir -p $M/$1/rtl
  python3 - "$M/$1/rtl/cr68020.v" "$2" "$3" <<'PY'
import sys
s = open('rtl/cr68020.v').read(); assert s.count(sys.argv[2]) == 1, sys.argv[2]
open(sys.argv[1], 'w').write(s.replace(sys.argv[2], sys.argv[3]))
PY
  P30_DIR=$M/$1 P30_SRC="rtl/mmu/cr68030.v rtl/mmu/cr030_mmu.v rtl/mmu/cr_mmu.v $M/$1/rtl/cr68020.v" sh tb/mmu30/build.sh
  for w in 0 3; do
    r=$($M/$1/tb_p30 build/p30/ir/ir.bin -o $M/$1/out -c 2000000 -w $w 2>&1 | tail -1 | cut -c1-40)
    case "$r" in *'ended, status 00000000'*) echo "FAIL  $1, waits 0 to $w: not noticed ($4)"; bad=1;; *) echo "noticed  $1, waits 0 to $w: $r ($4)";; esac
  done
}
one first "& ~(redir & r0[0]) & ~rhold;" "& ~(redir & r0[0]);" "an interrupt that waits is taken between RTE of a bus fault frame and the instruction"
one never "(bf_ssw | (rhold & ~ld_disp & ~flt_r & ~evt_take))" "(bf_ssw | rhold)" "the hold never ends"
[ $bad = 0 ] && echo "mmu30, X1: both must-fail builds were noticed by ir.s" || { echo "mmu30, X1: FAIL"; exit 1; }
