#!/bin/sh
# tb/mmu30/mutants_top.sh: the two rules that session S5 added around the MMU block, broken on purpose.
# From the repository root, after the identity ROM has been built (make -C tb MMU=1 IDENT=1 adapter builds it):
#
#   sh tb/mmu30/mutants_top.sh [NAME ...]
#
# Each mutant is a copy of rtl/ with one line changed, built as the adapter's bench of the 68030 build and
# run with the test ROM under the identity mapping (tb/adapter/rom/ident.s).  The run must fail: the script
# prints the test ROM's FAIL line or the bench's first message.  A mutant that passes is an error.
#   top_no_hide        b64_top.v: the interrupt level is not hidden while an access is inside the block
#   top_hide_one_clock b64_top.v: it is hidden only in the request's first clock
#   blk_no_order       cr_mmu.v: a fetch does not wait for a write that the adapter has not seen
#   glue_ok_stuck      cr030_mmu.v: the block's word that an answer is the core's is stuck high (i_ok)
#   core_guess_refused cr68020.v: a guess that comes true in the clock in which the block refuses its fetch is recorded
#                      as a bad word behind the jump (the core then fetches nothing more).  This one is run with the
#                      IDE board's program and lide.rom under the identity mapping (make -C tb MMU=1 IDENT=1 ide
#                      builds the program; the file of lide.rom is taken by path as tb/ide/top.sh does, and the
#                      run is left out with a message if it is not there); the run must not end.  About 10 minutes.
set -e
ROM=build/adapter030id/rom.bin
[ -f $ROM ] || { echo "no $ROM: make -C tb MMU=1 IDENT=1 first"; exit 2; }
ALL="top_no_hide top_hide_one_clock blk_no_order glue_ok_stuck core_guess_refused"
LIDE=${LIDE_ROM:-$HOME/Devel/m68k-docs/ide/lide-release-40.12/lide.rom}; IPROG=build/adapter030id/ide_0.bin
[ $# -gt 0 ] && ALL="$*"
bad=0
for m in $ALL; do
  D=build/mut_top/$m
  rm -rf $D; mkdir -p $D; cp -R rtl $D/rtl; ln -s ../../../tb $D/tb; ln -s ../../../fw $D/fw
  python3 - $m $D <<'EOF'
import sys
m, d = sys.argv[1], sys.argv[2]
M = {
 'top_no_hide':        ('rtl/adapter/b64_top.v', "wire        ipl_blk  = c_drise || ipl_blk_r;", "wire        ipl_blk  = 1'b0 && (c_drise || ipl_blk_r);"),
 'top_hide_one_clock': ('rtl/adapter/b64_top.v', "wire        ipl_blk  = c_drise || ipl_blk_r;", "wire        ipl_blk  = c_drise || (1'b0 && ipl_blk_r);"),
 'blk_no_order':       ('rtl/mmu/cr_mmu.v', "wire        d_wpend = tc_e && cd_req", "wire        d_wpend = 1'b0 && tc_e && cd_req"),
 'glue_ok_stuck':      ('rtl/mmu/cr030_mmu.v', "OK", None),
 'core_guess_refused': ('rtl/cr68020.v', "if (facc & `I_BERR & (jv | jp)`SM( & ~jxo)) bbad <= 1'b1;", "if (facc & `I_BERR & (jv | jp)) bbad <= 1'b1;"),
}
f, a, b = M[m]
p = d + '/' + f; s = open(p).read()
if b is None:
    import re
    pat = r'\.ci_flt\(([^)]*)\)' if a == 'FLT' else r'\.ci_ok\(([^)]*)\)'
    assert len(re.findall(pat, s)) == 1, 'pin not found'
    s = re.sub(pat, '.ci_flt()' if a == 'FLT' else '.ci_ok()', s)
    w = 'c_i_flt' if a == 'FLT' else 'c_i_ok'
    # the output is then driven by a constant
    assert re.search(r'output\s+wire\s+%s\b' % w, s) or re.search(r'\b%s\b' % w, s)
    s = s.replace('endmodule', "    assign %s = 1'b%d;\nendmodule" % (w, 0 if a == 'FLT' else 1), 1)
else:
    assert s.count(a) == 1, 'text not found: ' + a
    s = s.replace(a, b)
open(p, 'w').write(s)
EOF
  if [ $m = core_guess_refused ]; then
    [ -f "$LIDE" ] && [ -f $IPROG ] || { echo "left out $m: no lide.rom or no $IPROG"; continue; }
    ( cd $D && verilator --cc --exe --build -j 3 -O2 -Wno-fatal -Wno-WIDTH -Wno-UNUSED -Wno-DECLFILENAME -Wno-PINMISSING -Irtl \
        --pins-inout-enables --public-flat-rw -CFLAGS "-O2 -std=c++17" +define+CR68030 -CFLAGS "-DTB_MMU" -CFLAGS "-DTB_IDE" +define+B64_IDE \
        -GPWRUP_BIT=10 -GDBG_BAUD=8 -GDBG_SEC=400000 -GSDC_MS=1000 --top-module b64_top rtl/mmu/cr_mmu.v rtl/mmu/cr030_mmu.v rtl/cr68020.v \
        rtl/adapter/b64_grid.v rtl/adapter/b64_clk.v rtl/adapter/b64_reset.v rtl/adapter/b64_decode.v rtl/adapter/b64_sdram.v \
        rtl/adapter/b64_zorro.v rtl/adapter/b64_ctl.v rtl/adapter/b64_bus.v rtl/adapter/b64_dcache.v rtl/adapter/b64_icache.v \
        rtl/adapter/b64_ports.v rtl/a7/a7_uart_tx.v rtl/adapter/b64_dbg.v rtl/adapter/b64_top.v tb/adapter/ecp5_sim.v \
        tb/adapter/pll_sim.v rtl/adapter/b64_ide.v rtl/adapter/b64_sdspi.v rtl/adapter/b64_flash.v tb/adapter/tb_adapter.cpp \
        --Mdir obj -o ../tb_adapter > build.log 2>&1 ) || { echo "ERROR $m: does not build"; bad=1; continue; }
    if ( cd $D && ./tb_adapter $(pwd | sed 's|/build/mut_top/.*||')/$IPROG lide="$LIDE" card=8192 cardcheck=1 max=200e6 > run.out 2> run.err ); then
      echo "SURVIVES $m"; bad=1
    else
      echo "noticed  $m: $(grep -m1 'FAIL' $D/run.err | cut -c1-120)"
    fi
    continue
  fi
  ( cd $D && verilator --cc --exe --build -j 3 -O2 -Wno-fatal -Wno-WIDTH -Wno-UNUSED -Wno-DECLFILENAME -Wno-PINMISSING -Irtl \
      --pins-inout-enables --public-flat-rw -CFLAGS "-O2 -std=c++17" +define+CR68030 -CFLAGS "-DTB_MMU" \
      -GPWRUP_BIT=10 -GDBG_BAUD=8 -GDBG_SEC=400000 --top-module b64_top rtl/mmu/cr_mmu.v rtl/mmu/cr030_mmu.v rtl/cr68020.v \
      rtl/adapter/b64_grid.v rtl/adapter/b64_clk.v rtl/adapter/b64_reset.v rtl/adapter/b64_decode.v rtl/adapter/b64_sdram.v \
      rtl/adapter/b64_zorro.v rtl/adapter/b64_ctl.v rtl/adapter/b64_bus.v rtl/adapter/b64_dcache.v rtl/adapter/b64_icache.v \
      rtl/adapter/b64_ports.v rtl/a7/a7_uart_tx.v rtl/adapter/b64_dbg.v rtl/adapter/b64_top.v tb/adapter/ecp5_sim.v \
      tb/adapter/pll_sim.v tb/adapter/tb_adapter.cpp --Mdir obj -o ../tb_adapter > build.log 2>&1 ) || { echo "ERROR $m: does not build"; bad=1; continue; }
  R=$(pwd)/$ROM
  if ( cd $D && ./tb_adapter $R phase=0 max=20000000 > run.out 2> run.err ) && cmp -s $D/run.out tb/adapter/rom/rom.exp; then
    echo "SURVIVES $m"; bad=1
  else
    echo "noticed  $m: $( (grep -m1 '^FAIL' $D/run.out || grep -m1 'CHECK\|FAIL' $D/run.err) | cut -c1-120)"
  fi
done
exit $bad
