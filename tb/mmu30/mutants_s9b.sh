#!/bin/sh
# tb/mmu30/mutants_s9b.sh: the rules of session S9b (O-242; docs/MMU_SPEC.md 12.7, docs/ARCH.md section 29), broken
# on purpose, one at a time.  From the repository root, after `make -C tb MMU=1 IDENT=1 adapter` (it builds
# build/adapter030id/xlat.bin and rom.bin) and `sh tb/mmu30/build.sh` (the core's programs):
#
#   sh tb/mmu30/mutants_s9b.sh [NAME ...]        S9J=n   copies at a time (default 2)
#
# The data port's acknowledge and bus error reach the core from two registers of b64_ports.v, which take in the MMU
# block's gate; the core loads the bytes already read of a faulted read into its data input register a clock after
# the bus error, from a flip-flop of its own.  Both are checked in every clock of a simulation against the form
# they replace (b64_top.v, cr_mmu.v, cr68020.v), and group 7 of tb/adapter/rom/xlat.s and tb/mmu30/fr.s ask for
# the cases.  Each mutant is a copy of rtl/ with one text changed.  A run must fail: with the program's failure
# code, or with the message of a check in simulation, which stops the run.  A mutant that passes all its runs is
# an error.
#
# the adapter's two registers (the whole design: xlat.s in three settings, then the adapter's test ROM)
#   port_ack_no_gate     b64_ports.v: an acknowledge the block holds back (a search's; the first part of an access
#                        over a page's end) reaches the core
#   port_berr_no_walk    b64_ports.v: a search's own bus error reaches the core
#   port_berr_no_blk     b64_ports.v: the block's own bus error does not reach the core
#   port_berr_any_owner  b64_ports.v: the bus error of another owner's bus cycle is taken for the data port's
#   blk_fnx_no_search    cr_mmu.v: the block's bus error of the next clock is not announced at a search's end
#   blk_fnx_no_entry     cr_mmu.v: ... nor when an entry of the translation cache refuses the access
#   blk_nak_walk_only    cr_mmu.v: the first part of an access over a page's end is not held back
# the core's late load (core and block: fr.s; the whole design: xlat.s)
#   core_dfl_never       cr68020.v: the bytes already read are never loaded
#   core_dfl_any_part    cr68020.v: the load is made for a fault with no part done
#   core_dfl_write       cr68020.v: the load is made for a write's fault as well
# the flash loader's compares made a clock ahead (the whole design with the IDE board and lide.rom in the flash model;
# left out, and said so, when lide.rom is not on this machine)
#   flash_cmp_stale      b64_flash.v: the compare with "LIV2" is taken from before the last bit but one came in
#   flash_last_bit       b64_flash.v: the last bit of "LIDE" is compared with a 0
# (The search's two registered verdicts of the same session have their copies in tb/mmu/mutants.py: x_islast_prev_level
# and x_lim_before_word.)
set -e
export PATH="$HOME/Devel/cleanroom-68020/.venv/bin:/opt/homebrew/bin:$PATH"
A=build/adapter030id
[ -f $A/xlat.bin ] && [ -f $A/rom.bin ] || { echo "no $A/xlat.bin or rom.bin: make -C tb MMU=1 IDENT=1 adapter first"; exit 2; }
[ -f build/p30/fr/fr.bin ] || { echo "no build/p30/fr/fr.bin: sh tb/mmu30/build.sh first"; exit 2; }
ALL="port_ack_no_gate port_berr_no_walk port_berr_no_blk port_berr_any_owner blk_fnx_no_search blk_fnx_no_entry blk_nak_walk_only
     core_dfl_never core_dfl_any_part core_dfl_write flash_cmp_stale flash_last_bit"
[ $# -gt 0 ] && ALL="$*"
mkdir -p build/mut_s9b
one() {
  m=$1; D=build/mut_s9b/$m
  rm -rf $D; mkdir -p $D; cp -R rtl $D/rtl; ln -s ../../../tb $D/tb; ln -s ../../../fw $D/fw
  python3 - $m $D <<'EOF' || { echo "ERROR $m: text not found"; return 1; }
import sys
m, d = sys.argv[1], sys.argv[2]
B, P, C, F = 'rtl/mmu/cr_mmu.v', 'rtl/adapter/b64_ports.v', 'rtl/cr68020.v', 'rtl/adapter/b64_flash.v'
M = {
 'port_ack_no_gate':    (P, "c_ack  <= d_ack_nx && !g_nak;", "c_ack  <= d_ack_nx;"),
 'port_berr_no_walk':   (P, "c_berr <= (d_berr_nx && !g_walk) || g_fnx;", "c_berr <= d_berr_nx || g_fnx;"),
 'port_berr_no_blk':    (P, "c_berr <= (d_berr_nx && !g_walk) || g_fnx;", "c_berr <= (d_berr_nx && !g_walk);"),
 'port_berr_any_owner': (P, "wire d_berr_nx = x_bus && ab_done && ab_for == F_D && ab_berr;", "wire d_berr_nx = x_bus && ab_done && ab_berr;"),
 'blk_fnx_no_search':   (B, "(m_st == S_DCHK && !v_go && v_flt) || (m_st == W_FIN && src == SRC_D && (e_b || (wr_w && wp))));", "(m_st == S_DCHK && !v_go && v_flt));"),
 'blk_fnx_no_entry':    (B, "(m_st == S_DCHK && !v_go && v_flt) || (m_st == W_FIN && src == SRC_D && (e_b || (wr_w && wp))));", "(m_st == W_FIN && src == SRC_D && (e_b || (wr_w && wp))));"),
 'blk_nak_walk_only':   (B, "assign cd_nak   = x_noack;", "assign cd_nak   = x_noack && x_walk;"),
 'core_dfl_never':      (C, "if (dfl_q) din <= {d_pdata, 8'd0};", ";"),
 'core_dfl_any_part':   (C, "dfl_q <= dacc & dfault & ~d_we & (d_part != 2'd0);", "dfl_q <= dacc & dfault & ~d_we;"),
 'core_dfl_write':      (C, "dfl_q <= dacc & dfault & ~d_we & (d_part != 2'd0);", "dfl_q <= dacc & dfault & (d_part != 2'd0);"),
 'flash_cmp_stale':     (F, "begin e_liv2 <= si[30:0] == 31'h2624AB19;", "begin if (p == 2'd3) e_liv2 <= si[30:0] == 31'h2624AB19;"),
 'flash_last_bit':      (F, "wire        is_lide = e_lide && miso_q;", "wire        is_lide = e_lide && !miso_q;"),
}
f, a, b = M[m]
p = d + '/' + f; s = open(p).read()
if s.count(a) != 1: sys.exit(1)
open(p, 'w').write(s.replace(a, b))
EOF
  seen=""
  case $m in
    flash_*)
      # the whole design with the IDE board: the acceptance program's case 1 with lide.rom in the flash model
      LIDE=${LIDE_ROM:-$HOME/Devel/m68k-docs/ide/lide-release-40.12/lide.rom}
      [ -f "$LIDE" ] && [ -f $A/ide_1.bin ] || { echo "SKIPPED  $m: no lide.rom, or no $A/ide_1.bin (make -C tb MMU=1 IDENT=1 ide)"; return 0; }
      ( cd $D && nice verilator --cc --exe --build -j 3 -O2 -Wno-fatal -Wno-WIDTH -Wno-UNUSED -Wno-DECLFILENAME -Wno-PINMISSING -Irtl \
          --pins-inout-enables --public-flat-rw -CFLAGS "-O2 -std=c++17" +define+CR68030 -CFLAGS "-DTB_MMU" -CFLAGS "-DTB_IDE" +define+B64_IDE \
          -GPWRUP_BIT=10 -GDBG_BAUD=8 -GDBG_SEC=400000 -GSDC_MS=1000 --top-module b64_top rtl/mmu/cr_mmu.v rtl/mmu/cr030_mmu.v rtl/cr68020.v \
          rtl/adapter/b64_grid.v rtl/adapter/b64_clk.v rtl/adapter/b64_reset.v rtl/adapter/b64_decode.v rtl/adapter/b64_sdram.v \
          rtl/adapter/b64_zorro.v rtl/adapter/b64_ctl.v rtl/adapter/b64_bus.v rtl/adapter/b64_dcache.v rtl/adapter/b64_icache.v \
          rtl/adapter/b64_ports.v rtl/a7/a7_uart_tx.v rtl/adapter/b64_dbg.v rtl/adapter/b64_top.v rtl/adapter/b64_ide.v rtl/adapter/b64_sdspi.v \
          rtl/adapter/b64_flash.v tb/adapter/ecp5_sim.v tb/adapter/pll_sim.v tb/adapter/tb_adapter.cpp --Mdir obj -o ../tb_adapter_ide > build.log 2>&1 ) \
        || { echo "ERROR $m: does not build"; return 1; }
      if $D/tb_adapter_ide $A/ide_1.bin lide=$LIDE > $D/run.out 2> $D/run.err; then echo "SURVIVES $m"; return 1; fi
      echo "noticed  $m: [the acceptance program's case 1 with lide.rom: $( (grep -h -m1 'b64_flash:' $D/run.out $D/run.err || grep -m1 'FAIL\|CHECK' $D/run.err || echo 'status not 0') | cut -c1-80)]"
      return 0 ;;
  esac
  case $m in
    core_*)
      # core and block alone, with tb/mmu30's programs (fr.s: a read over a page's end, completed by the handler)
      P30_DIR=$D P30_SRC="$D/rtl/mmu/cr68030.v $D/rtl/mmu/cr030_mmu.v $D/rtl/mmu/cr_mmu.v $D/rtl/cr68020.v" sh tb/mmu30/build.sh \
        > $D/build30.log 2>&1 || { echo "ERROR $m: the core's bench does not build"; return 1; }
      for p in fr rc; do for w in 0 3; do
        r=$($D/tb_p30 build/p30/$p/$p.bin -o $D/out -c 5000000 -w $w 2>&1 | tail -1)
        case "$r" in *"ended, status 00000000"*) ;; *) seen="$seen [$p.s, waits 0 to $w: $(echo "$r" | sed 's/;.*//; s/tb_p30: //' | cut -c1-80)]" ;; esac
      done; done ;;
  esac
  ( cd $D && nice verilator --cc --exe --build -j 3 -O2 -Wno-fatal -Wno-WIDTH -Wno-UNUSED -Wno-DECLFILENAME -Wno-PINMISSING -Irtl \
      --pins-inout-enables --public-flat-rw -CFLAGS "-O2 -std=c++17" +define+CR68030 -CFLAGS "-DTB_MMU" \
      -GPWRUP_BIT=10 -GDBG_BAUD=8 -GDBG_SEC=400000 --top-module b64_top rtl/mmu/cr_mmu.v rtl/mmu/cr030_mmu.v rtl/cr68020.v \
      rtl/adapter/b64_grid.v rtl/adapter/b64_clk.v rtl/adapter/b64_reset.v rtl/adapter/b64_decode.v rtl/adapter/b64_sdram.v \
      rtl/adapter/b64_zorro.v rtl/adapter/b64_ctl.v rtl/adapter/b64_bus.v rtl/adapter/b64_dcache.v rtl/adapter/b64_icache.v \
      rtl/adapter/b64_ports.v rtl/a7/a7_uart_tx.v rtl/adapter/b64_dbg.v rtl/adapter/b64_top.v tb/adapter/ecp5_sim.v \
      tb/adapter/pll_sim.v tb/adapter/tb_adapter.cpp --Mdir obj -o ../tb_adapter > build.log 2>&1 ) || { echo "ERROR $m: does not build"; return 1; }
  for a in "xlat phase=0" "xlat phase=5 waits=3 seed=95" "xlat phase=9 waits=1 brrand=20 seed=96" "rom phase=0"; do
    r=${a%% *}; s=${a#* }
    if $D/tb_adapter $A/$r.bin $s max=30000000 > $D/run.out 2> $D/run.err; then :; else
      seen="$seen [$a: $( (grep -h -m1 'b64_top:\|cr_mmu:\|cr68020:' $D/run.out $D/run.err || grep -m1 'FAIL\|CHECK' $D/run.err || echo 'status not 0') | sed 's/FAIL: the test ROM reports code /check /' | cut -c1-80)]"
    fi
  done
  if [ -z "$seen" ]; then echo "SURVIVES $m"; return 1; fi
  echo "noticed  $m:$seen"
}
if [ -n "$S9_ONE" ]; then one $S9_ONE; exit $?; fi
: > build/mut_s9b/results.txt
for m in $ALL; do echo $m; done | S9_ONE= xargs -P ${S9J:-2} -I{} sh -c 'S9_ONE={} sh tb/mmu30/mutants_s9b.sh || true' >> build/mut_s9b/results.txt
cat build/mut_s9b/results.txt
n=$(grep -c '^noticed\|^SKIPPED' build/mut_s9b/results.txt || true); t=$(echo $ALL | wc -w | tr -d ' ')
echo "S9b: $n of $t mutants noticed"
[ "$n" = "$t" ]
