#!/bin/sh
# tb/mmu30/us_whole.sh: tb/mmu30/us.s on the WHOLE design (b64_top with its caches, the bench of tb/adapter), where
# one page holds different code for user and supervisor (sessions S9e and S9f; questions O-272, O-280, O-281).
#
# Until session S9f the design failed this program with FAST 3 (O-280: a mark of the instruction cache could be
# made for the new address space from the old space's translation when the supervisor bit changed under a request
# of the block's own).  It is repaired in rtl/mmu/cr_mmu.v, and the program is part of the passing set:
# `make -C tb mmu30` runs `fast3 fast1`, `make -C tb mmu-top-mutants` runs `mutants`.
#
#   sh tb/mmu30/us_whole.sh [fast3] [nolast] [fast1] [mutants | NAME ...]   (default: fast3 nolast fast1)   from the repository root
#
#   fast3   rtl/ as it is (since session P1 that is FAST 15: the marks and the last pages; the name is kept)   must pass
#   nolast  a copy with FAST 3 (the marks without the last pages of session P1: the way back from them)        must pass
#   fast1   a copy with FAST 1 (no marks for fetches: the way back)   must pass
#   mutants the must-fail copies below, each a copy of rtl/ with one text changed; each must FAIL
#     nofix          the repair of O-280 taken out (the line of pi_fl in rtl/mmu/cr_mmu.v as it was)
#     nofix_prog     the same, with the bench's own check of the marks switched off (mkchk=0): the PROGRAM must
#                    fail, by executing a word of the other state's page
#     super_late6    the core's supervisor bit reaches the instruction port six clocks late (O-281)
#                    (T2, revision 11: the adapter and the block take the bit from the core's second output
#                    i_usr, so the copy delays that one too; the first form delayed i_super alone and was no
#                    longer noticed)
#     mark_no_space  the instruction cache answers an untranslated fetch from a marked line whatever space the
#                    mark is for (O-281: "the mark without its space")
#   One copy that O-281 names is NOT noticed and is not in the list (it can be asked for by name; the script then
#   fails):
#     super_late3    the core's supervisor bit reaches the instruction port three clocks late.  All 9,216 cases
#                    pass in all three runs; only clocks move (11,088 of 27.9 million in the first run).  Measured
#                    in that run: the port's bit is not the core's in 71,835 clocks, the instruction cache answers
#                    from a marked line in 1,290 of them and the core gets 2,615 acknowledges in them, and none of
#                    these words is executed: they are the fetches between the write of the status register and
#                    the redirect that follows every change of the bit, which the core throws away (docs/ARCH.md
#                    22.7); the redirect's first request comes three clocks after the write, when the late bit has
#                    turned.  tb/mmu30/mutants_us.sh has the same copy on core and block, not noticed there
#                    either.  Six clocks late reaches past the redirect and is noticed.
#   The repair is the one called (b) in docs/LOG.md: a request of the block's own allows a mark only while the
#   core's supervisor bit is the one the address was looked up with.  Repair (a) (the block's own request carries
#   the bit it was looked up with) was tried beside it and taken back by the timing rule (docs/LOG.md, S9f).
#
# The copies are made under build/usw/ ; rtl/ is not touched.  For every build the program runs three times: the
# caches as the design starts them, the adapter's strict mode with the instruction cache off, and strict mode with
# the cache on and emptied before every case; each at another phase, wait count and seed.  The bench checks in
# every clock that a mark's space is the space of its translation (tb_adapter.cpp, mkchk).  The result word of the
# test ROM is 0 for a pass; else bits 15-14 why (0 the signature in D0, 1 a TRAP #15 was executed, 2 an exception
# nobody expected, 3 D1), 13-12 the mapping, 11-10 the state of the translation cache, 9-5 the kind of crossing
# (the list `kinds` of us.s) and 4-0 half the offset's low bits.
# The exit status is 0 only when every build asked for does what it must.   USJ=n: runs at a time (default 6).
export PATH="$HOME/Devel/cleanroom-68020/.venv/bin:/opt/homebrew/bin:$PATH"
W=build/usw
# (SI1) SI=1: the design as it is built for the SoftIce module (the memory with 32 data lines, rtl/softice/b64_sdram32.v,
# and its model), in a build directory of its own.  No such board exists; the board's own lines are the present module's.
SIF=; SIS=
if [ -n "$SI" ]; then W=${W}_si; SIF='+define+B64_SD32 +define+B64_SOFTICE -CFLAGS -DTB_SD32'; SIS=rtl/softice/b64_sdram32.v; fi
mkdir -p $W
MUT="nofix nofix_prog super_late6 mark_no_space"
WHAT=""
for a in ${*:-fast3 nolast fast1}; do [ $a = mutants ] && WHAT="$WHAT $MUT" || WHAT="$WHAT $a"; done
USJ=${USJ:-6}

# the program, for the ROM socket of the bench: 0 the caches as they start, 1 strict and off, 2 strict and on
n=0
for d in "" "--defsym STRICT=1" "--defsym STRICT=2"; do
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
B, C, I = 'mmu/cr_mmu.v', 'cr68020.v', 'adapter/b64_icache.v'
FB = (B, "assign pi_fl    = F_I && tc_e && (!i_st[3] || (x_iid && ci_super == il_super));",
         "assign pi_fl    = F_I && tc_e && (!i_st[3] || x_iid);")
M = {
 'fast3': [],
 'nolast': [('mmu/cr030_mmu.v', "parameter FAST = 15 ", "parameter FAST = 3 ")],
 'fast1': [('mmu/cr030_mmu.v', "parameter FAST = 15 ", "parameter FAST = 1 ")],
 'nofix': [FB], 'nofix_prog': [FB],
 'super_late3': [(C, "assign i_super = sr_s;", "reg [2:0] sr_s_late; always @(posedge clk) sr_s_late <= {sr_s_late[1:0], sr_s}; assign i_super = sr_s_late[2];"), (C, "assign i_usr = sr_u;", "assign i_usr = ~i_super;")],
 'super_late6': [(C, "assign i_super = sr_s;", "reg [5:0] sr_s_late; always @(posedge clk) sr_s_late <= {sr_s_late[4:0], sr_s}; assign i_super = sr_s_late[5];"), (C, "assign i_usr = sr_u;", "assign i_usr = ~i_super;")],
 'mark_no_space': [(I, "wire [3:0]  im_q    = {4{!i_pke}} | (im_pk & ~(im_sp ^ {4{i_super}}));", "wire [3:0]  im_q    = {4{!i_pke}} | im_pk;"),
                   (I, "wire        in_q    = !i_pke || (in_pk && in_sp == i_super);", "wire        in_q    = !i_pke || in_pk;")],
}
for f, a, b in M[m]:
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
    $R/adapter/b64_ports.v $R/a7/a7_uart_tx.v $R/adapter/b64_dbg.v $R/adapter/b64_top.v $SIF $SIS \
    tb/adapter/ecp5_sim.v tb/adapter/pll_sim.v tb/adapter/tb_adapter.cpp --Mdir $D/obj -o ../tb_adapter \
    > $D/build.log 2>&1 || { echo "ERROR $1: the bench does not build"; tail -5 $D/build.log; return 1; }
}

run() {     # $1: name, $2: program, rest: the bench's options; one line, and the file $W/$1/res$2
  b=$1; r=$2; shift 2
  x=""; [ $b = nofix_prog ] && x="mkchk=0"
  nice $W/$b/tb_adapter $W/us$r.bin "$@" $x max=1500000000 dbg=0 > $W/$b/out$r 2> $W/$b/err$r
  st=$?
  c=$(grep -o 'reports code [0-9]*' $W/$b/err$r | grep -o '[0-9]*$')
  k=$(grep -o ': [0-9]* clocks; cycles' $W/$b/err$r | head -1 | grep -o '[0-9]*')
  mk=$(grep -c 'mark may be made\|mark is written' $W/$b/err$r)
  if [ $st = 0 ]; then echo "pass  $b us$r ($*): $k clocks"; echo pass > $W/$b/res$r
  else echo "FAIL  $b us$r ($*): the test ROM's code ${c:-none} ($(printf '$%04X' ${c:-0})), the bench's check of the marks: $mk, status $st"; echo "fail ${c:-0} $mk" > $W/$b/res$r; fi
}

# the benches, two at a time; then the runs, USJ at a time
set -- $WHAT
while [ $# -gt 0 ]; do
  build $1 & [ $# -gt 1 ] && build $2 &
  wait
  shift; [ $# -gt 0 ] && shift
done
n=0
for b in $WHAT; do
  [ -x $W/$b/tb_adapter ] || continue
  rm -f $W/$b/res?
  run $b 0 phase=0 & n=$((n + 1)); [ $n -ge $USJ ] && { wait; n=0; }
  run $b 1 phase=7 waits=2 seed=99 & n=$((n + 1)); [ $n -ge $USJ ] && { wait; n=0; }
  run $b 2 phase=3 waits=1 seed=98 & n=$((n + 1)); [ $n -ge $USJ ] && { wait; n=0; }
done
wait
bad=0
for b in $WHAT; do
  p=0; f=0; prog=0
  for r in 0 1 2; do
    if grep -q pass $W/$b/res$r 2>/dev/null; then p=$((p + 1)); else f=$((f + 1)); fi
    [ "$(cut -d' ' -f2 $W/$b/res$r 2>/dev/null)" -gt 0 ] 2>/dev/null && prog=$((prog + 1))
  done
  case $b in
    fast3|nolast|fast1) [ $p = 3 ] && echo "ok    $b: passes its three runs" || { echo "ERROR $b: fails (see the lines above)"; bad=1; } ;;
    nofix_prog)  [ $prog -gt 0 ] && echo "ok    $b: noticed by the program in $prog of 3 runs" || { echo "ERROR $b: the program does NOT notice it"; bad=1; } ;;
    *)           [ $f -gt 0 ] && echo "ok    $b: noticed in $f of 3 runs ($prog by the program)" || { echo "ERROR $b: NOT noticed"; bad=1; } ;;
  esac
done
rm -rf $W/*/obj $W/*/rtl
[ $bad = 0 ] && echo "us_whole: PASS" || echo "us_whole: FAIL"
exit $bad
