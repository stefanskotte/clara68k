#!/bin/sh
# tb/mmu30/us_whole.sh: tb/mmu30/us.s on the WHOLE design (b64_top with its caches, the bench of tb/adapter), where
# one page holds different code for user and supervisor (session S9e; questions O-272 and O-280).
#
# THIS SCRIPT IS NOT PART OF ANY PASSING SET, and no make target calls it: on the design as it is (FAST 3) the
# program FAILS.  The fault it shows is question O-280 of docs/LOG.md (25 December 2026, S9e): a mark of the
# instruction cache is set for the wrong address space when the supervisor bit changes while the block has a
# request of its own on the instruction port.  The core-and-block run of the same program (tb/mmu30/run.sh) passes,
# because that bench has no caches.
#
#   sh tb/mmu30/us_whole.sh [fast3] [fast1] [fixa] [fixb]        (default: all four)     from the repository root
#
#   fast3   rtl/ as it is                                             expected today: FAIL (code $400E), and the
#                                                                     count of failing cases per kind is printed
#   fast1   a copy with FAST 1 (no marks for fetches)                 expected: pass
#   fixa    a copy with trial repair (a): the block's own request     expected: pass
#           carries the supervisor bit it was looked up with
#   fixb    a copy with trial repair (b): the block allows a mark     expected: pass
#           only while the core's request is still in the state it
#           looked up
#
# The copies are made under build/usw/ with one text change each; rtl/ is not touched.  For every build the
# program runs three times: the caches as the design starts them, the adapter's strict mode with the instruction
# cache off, and strict mode with the cache on and emptied before every case; each at another phase, wait count
# and seed.  The result word of the test ROM is 0 for a pass; else bits 15-14 why (0 the signature in D0, 1 a
# TRAP #15 was executed, 2 an exception nobody expected, 3 D1), 13-12 the mapping, 11-10 the state of the
# translation cache, 9-5 the kind of crossing (the list `kinds` of us.s) and 4-0 half the offset's low bits.
# The exit status is 0 only when every build asked for passes.
export PATH="$HOME/Devel/cleanroom-68020/.venv/bin:/opt/homebrew/bin:$PATH"
W=build/usw
mkdir -p $W
WHAT="$*"; [ -n "$WHAT" ] || WHAT="fast3 fast1 fixa fixb"

# the program, for the ROM socket of the bench: 0 the caches as they start, 1 strict and off, 2 strict and on,
# 3 as 0 but every failing case is counted and the run goes on
n=0
for d in "" "--defsym STRICT=1" "--defsym STRICT=2" "--defsym KEEPON=1"; do
  m68k-elf-as -m68030 --defsym WHOLE=1 $d tb/mmu30/us.s -o $W/us$n.o || exit 2
  m68k-elf-ld -Ttext 0x08000000 -e vec $W/us$n.o -o $W/us$n.elf 2>/dev/null || exit 2
  m68k-elf-objcopy -O binary $W/us$n.elf $W/us$n.bin || exit 2
  n=$((n + 1))
done

build() {   # $1: name
  D=$W/$1; R=$D/rtl
  rm -rf $D; mkdir -p $D; cp -R rtl $R
  python3 - $1 $R <<'EOF' || { echo "ERROR $1: text not found"; return 1; }
import sys
m, r = sys.argv[1], sys.argv[2]
M = {
 'fast3': None,
 'fast1': ('mmu/cr030_mmu.v', "parameter FAST = 3 ", "parameter FAST = 1 "),
 'fixa':  ('mmu/cr_mmu.v', "assign ai_super = ci_super;",
           "assign ai_super = (F_I && i_st[3] && tc_e) ? il_super : ci_super;"),
 'fixb':  ('mmu/cr_mmu.v', "assign pi_fl    = F_I && tc_e && (!i_st[3] || x_iid);",
           "assign pi_fl    = F_I && tc_e && (!i_st[3] || (x_iid && ci_super == il_super));"),
}
if M[m]:
    f, a, b = M[m]
    s = open(r + '/' + f).read()
    if s.count(a) != 1: sys.exit(1)
    open(r + '/' + f, 'w').write(s.replace(a, b))
EOF
  nice verilator --cc --exe --build -j 3 -O2 -Wno-fatal -Wno-WIDTH -Wno-UNUSED -Wno-DECLFILENAME -Wno-PINMISSING \
    -I$R --pins-inout-enables --public-flat-rw -CFLAGS "-O2 -std=c++17 -I$PWD/tb/adapter" +define+CR68030 \
    -CFLAGS "-DTB_MMU" -GPWRUP_BIT=10 -GDBG_BAUD=8 -GDBG_SEC=400000 --top-module b64_top \
    $R/mmu/cr_mmu.v $R/mmu/cr030_mmu.v $R/cr68020.v $R/adapter/b64_grid.v $R/adapter/b64_clk.v \
    $R/adapter/b64_reset.v $R/adapter/b64_decode.v $R/adapter/b64_sdram.v $R/adapter/b64_zorro.v \
    $R/adapter/b64_ctl.v $R/adapter/b64_bus.v $R/adapter/b64_dcache.v $R/adapter/b64_icache.v \
    $R/adapter/b64_ports.v $R/a7/a7_uart_tx.v $R/adapter/b64_dbg.v $R/adapter/b64_top.v \
    tb/adapter/ecp5_sim.v tb/adapter/pll_sim.v tb/adapter/tb_adapter.cpp --Mdir $D/obj -o ../tb_adapter \
    > $D/build.log 2>&1 || { echo "ERROR $1: the bench does not build"; tail -5 $D/build.log; return 1; }
}

run() {     # $1: name, $2: program, rest: the bench's options; one line, and the file $W/$1/res$2
  b=$1; r=$2; shift 2
  nice $W/$b/tb_adapter $W/us$r.bin "$@" max=1500000000 dbg=0 > $W/$b/out$r 2> $W/$b/err$r
  st=$?
  c=$(grep -o 'reports code [0-9]*' $W/$b/err$r | grep -o '[0-9]*$')
  k=$(grep -o ': [0-9]* clocks; cycles' $W/$b/err$r | head -1 | grep -o '[0-9]*')
  if [ $st = 0 ]; then echo "pass  $b us$r ($*): $k clocks"; echo pass > $W/$b/res$r
  elif [ $r = 3 ]; then echo "FAIL  $b us$r ($*): ${c:-?} cases fail; per mapping (a line) and kind (a column):"; tail -3 $W/$b/out$r; echo fail > $W/$b/res$r
  else echo "FAIL  $b us$r ($*): the test ROM's code ${c:-none} ($(printf '$%04X' ${c:-0})), status $st"; echo fail > $W/$b/res$r; fi
}

# the benches, two at a time; then the runs, six at a time
set -- $WHAT
while [ $# -gt 0 ]; do
  build $1 & [ $# -gt 1 ] && build $2 &
  wait
  shift; [ $# -gt 0 ] && shift
done
bad=0; n=0
for b in $WHAT; do
  [ -x $W/$b/tb_adapter ] || { bad=1; continue; }
  rm -f $W/$b/res?
  run $b 0 phase=0 &
  run $b 1 phase=7 waits=2 seed=99 &
  run $b 2 phase=3 waits=1 seed=98 &
  n=$((n + 3))
  [ $b = fast3 ] && { run $b 3 phase=5 waits=3 seed=95 & n=$((n + 1)); }
  [ $n -ge 6 ] && { wait; n=0; }
done
wait
for b in $WHAT; do
  for r in 0 1 2; do grep -q pass $W/$b/res$r 2>/dev/null || bad=1; done
done
rm -rf $W/*/obj $W/*/rtl
[ $bad = 0 ] && echo "us_whole: every build passes" || echo "us_whole: FAILS (see the lines above; question O-280)"
exit $bad
