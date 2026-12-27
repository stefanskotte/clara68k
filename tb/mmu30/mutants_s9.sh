#!/bin/sh
# tb/mmu30/mutants_s9.sh: the rules of the 68030's faster form of translation (session S9; docs/MMU_SPEC.md 12.5
# and 14), broken on purpose, one at a time.  From the repository root, after `make -C tb MMU=1 IDENT=1 adapter`
# (it builds build/adapter030id/xlat.bin, the program of tb/adapter/rom/xlat.s):
#
#   sh tb/mmu30/mutants_s9.sh [NAME ...]        S9J=n   copies at a time (default 2)
#
# Each mutant is a copy of rtl/ with one text changed, built as the adapter's bench of the 68030 build and run
# with the program in three settings.  A run must fail: the script prints the program's failure code (the number
# of the check, see the program's head) or the bench's first message.  A mutant that passes all three is an error.
#
# the physical index (a line is marked only if its page is mapped onto itself)
#   blk_mark_any_page_data   cr_mmu.v: a read that the block brings marks its line whatever the page is mapped onto
#   blk_mark_any_page_fetch  cr_mmu.v: the same for a fetch
#   dc_peek_unmarked         b64_dcache.v: a read that is not translated yet is answered from any recent line
#   ic_peek_unmarked         b64_icache.v: the same for a fetch
# the recent lines when the translation changes
#   top_no_clear             b64_top.v: the marks stay when the translation changes
#   dc_no_clear              b64_dcache.v: the data cache keeps its marks
#   ic_no_clear              b64_icache.v: the instruction cache keeps its marks
#   blk_no_clear_tt          cr_mmu.v: a load of a transparent translation register is not reported as a change
# an access over two lines, and the line after the last one
#   dc_peek_two_lines        b64_dcache.v: a read over two lines is answered from the first line's mark
#   ic_next_line_any         b64_icache.v: the line that is looked up ahead has the mark of the line before it also
#                            when it lies in the next 256 bytes
# the address space
#   dc_no_space              b64_dcache.v: a mark answers every address space
#   ic_no_space              b64_icache.v: the same
#   blk_peek_any_fc          cr_mmu.v: reads of the function codes 0, 3, 4 and 7 are shown to the cache as well
# a write and the fetch behind it
#   blk_peek_beside_write    cr_mmu.v: a fetch is shown to the cache while a write of the core is inside the block
# (session S9g) the two registers on the data request's way: each must be the old expression in every clock (the bench stops
# on the block's check)
#   blk_go_after_answer      cr_mmu.v: the request's register (x_go) is set although the cache has answered the read
#                            (x_go without the M bit's verdict is a copy of tb/mmu/mutants.py only: this program never
#                            writes first to a page whose entry came from a read, so it does not notice that one)
#   blk_pda_after_search     cr_mmu.v: the leave for the data cache (pd_a) is given in the clock after a data search's end
#   blk_pda_without_e        cr_mmu.v: ... and while nothing is translated
set -e
export PATH="$HOME/Devel/cleanroom-68020/.venv/bin:/opt/homebrew/bin:$PATH"
ROM=build/adapter030id/xlat.bin
[ -f $ROM ] || { echo "no $ROM: make -C tb MMU=1 IDENT=1 adapter first"; exit 2; }
ALL="blk_mark_any_page_data blk_mark_any_page_fetch dc_peek_unmarked ic_peek_unmarked top_no_clear dc_no_clear ic_no_clear
     blk_no_clear_tt dc_peek_two_lines ic_next_line_any dc_no_space ic_no_space blk_peek_any_fc blk_peek_beside_write
     blk_go_after_answer blk_pda_after_search blk_pda_without_e"
[ $# -gt 0 ] && ALL="$*"
mkdir -p build/mut_s9
one() {
  m=$1; D=build/mut_s9/$m
  rm -rf $D; mkdir -p $D; cp -R rtl $D/rtl; ln -s ../../../tb $D/tb; ln -s ../../../fw $D/fw
  python3 - $m $D <<'EOF' || { echo "ERROR $m: text not found"; return 1; }
import sys
m, d = sys.argv[1], sys.argv[2]
B, T, DC, IC = 'rtl/mmu/cr_mmu.v', 'rtl/adapter/b64_top.v', 'rtl/adapter/b64_dcache.v', 'rtl/adapter/b64_icache.v'
M = {
 'blk_mark_any_page_data':  (B, "&& !split && x_addr[31:8] == wla[31:8] &&", "&& !split &&"),
 'blk_mark_any_page_fetch': (B, "x_iid <= i_pa == il_addr[29:6];", "x_iid <= 1'b1;"),
 'dc_peek_unmarked':        (DC, "pk_ok <= rl_pk[d_addr[3+RB:4]] && rl_rd[21-RB+RLX:22-RB] == pk_sp;", "pk_ok <= 1'b1;"),
 'ic_peek_unmarked':        (IC, "wire [3:0]  im_q    = {4{!i_pke}} | (im_pk & ~(im_sp ^ {4{i_super}}));\n    wire        in_q    = !i_pke || (in_pk && in_sp == i_super);",
                                 "wire [3:0]  im_q    = 4'hF;\n    wire        in_q    = 1'b1;"),
 'top_no_clear':            (T, ".pk_clr(mmu_chg | map_chg)", ".pk_clr(map_chg)"),
 'dc_no_clear':             (DC, "if (pk_clr || rst) rl_pk <= 16'd0;", "if (rst) rl_pk <= 16'd0;"),
 'ic_no_clear':             (IC, "if (pk_clr || rst) begin\n            im_pk <= 4'd0;", "if (rst) begin\n            im_pk <= 4'd0;"),
 'blk_no_clear_tt':         (B, "x_chg <= chg; nopk <= 1'b0;", "x_chg <= chg && !(k_op == OP_REG && (k_reg == R_TT0 || k_reg == R_TT1)); nopk <= 1'b0;"),
 'dc_peek_two_lines':       (DC, "&& rhit && !cross_q && (!pkq || pk_ok || pk_go);", "&& rhit && (!cross_q || pkq) && (!pkq || pk_ok || pk_go);"),
 'ic_next_line_any':        (IC, "nx_pkr <= nx_pkp && nx_pre[3:0] != 4'd0;", "nx_pkr <= nx_pkp;"),
 'dc_no_space':             (DC, "pk_ok <= rl_pk[d_addr[3+RB:4]] && rl_rd[21-RB+RLX:22-RB] == pk_sp;", "pk_ok <= rl_pk[d_addr[3+RB:4]];"),
 'ic_no_space':             (IC, "wire [3:0]  im_q    = {4{!i_pke}} | (im_pk & ~(im_sp ^ {4{i_super}}));\n    wire        in_q    = !i_pke || (in_pk && in_sp == i_super);",
                                 "wire [3:0]  im_q    = {4{!i_pke}} | im_pk;\n    wire        in_q    = !i_pke || in_pk;"),
 'blk_peek_any_fc':         (B, "&& !cd_we && !cd_rmw && (cd_fc[1] ^ cd_fc[0]);", "&& !cd_we && !cd_rmw;"),
 'blk_peek_beside_write':   (B, "&& i_st == I_IDLE && !cw_q && !nopk && !x_chg;", "&& i_st == I_IDLE && !nopk && !x_chg;"),
 'blk_go_after_answer':     (B, "x_go <= !rst && m_st == S_DLOOK && !(F_D && ad_ack)", "x_go <= !rst && m_st == S_DLOOK"),
 'blk_pda_after_search':    (B, "W_FIN:   pd_nx = src == SRC_I && !d_gate;", "W_FIN:   pd_nx = !d_gate;"),
 'blk_pda_without_e':       (B, "pd_a <= !rst && tc_e && pd_nx;", "pd_a <= !rst && pd_nx;"),
}
f, a, b = M[m]
p = d + '/' + f; s = open(p).read()
if s.count(a) != 1: sys.exit(1)
open(p, 'w').write(s.replace(a, b))
EOF
  ( cd $D && nice verilator --cc --exe --build -j 3 -O2 -Wno-fatal -Wno-WIDTH -Wno-UNUSED -Wno-DECLFILENAME -Wno-PINMISSING -Irtl \
      --pins-inout-enables --public-flat-rw -CFLAGS "-O2 -std=c++17" +define+CR68030 -CFLAGS "-DTB_MMU" \
      -GPWRUP_BIT=10 -GDBG_BAUD=8 -GDBG_SEC=400000 --top-module b64_top rtl/mmu/cr_mmu.v rtl/mmu/cr030_mmu.v rtl/cr68020.v \
      rtl/adapter/b64_grid.v rtl/adapter/b64_clk.v rtl/adapter/b64_reset.v rtl/adapter/b64_decode.v rtl/adapter/b64_sdram.v \
      rtl/adapter/b64_zorro.v rtl/adapter/b64_ctl.v rtl/adapter/b64_bus.v rtl/adapter/b64_dcache.v rtl/adapter/b64_icache.v \
      rtl/adapter/b64_ports.v rtl/a7/a7_uart_tx.v rtl/adapter/b64_dbg.v rtl/adapter/b64_top.v tb/adapter/ecp5_sim.v \
      tb/adapter/pll_sim.v tb/adapter/tb_adapter.cpp --Mdir obj -o ../tb_adapter > build.log 2>&1 ) || { echo "ERROR $m: does not build"; return 1; }
  seen=""
  for a in "phase=0" "phase=5 waits=3 seed=95" "phase=9 waits=1 brrand=20 seed=96"; do
    if $D/tb_adapter $ROM $a max=30000000 > $D/run.out 2> $D/run.err; then :; else
      seen="$seen [$a: $( (grep -m1 'FAIL\|CHECK' $D/run.err || echo 'status not 0') | sed 's/FAIL: the test ROM reports code /check /' | cut -c1-70)]"
    fi
  done
  if [ -z "$seen" ]; then echo "SURVIVES $m"; return 1; fi
  echo "noticed  $m:$seen" | awk '{ if (match($0, /check [0-9]+/)) { n = substr($0, RSTART + 6, RLENGTH - 6); printf "%s  (first: $%X)\n", $0, n } else print }'
}
if [ -n "$S9_ONE" ]; then one $S9_ONE; exit $?; fi
: > build/mut_s9/results.txt
for m in $ALL; do echo $m; done | S9_ONE= xargs -P ${S9J:-2} -I{} sh -c 'S9_ONE={} sh tb/mmu30/mutants_s9.sh || true' >> build/mut_s9/results.txt
cat build/mut_s9/results.txt
n=$(grep -c '^noticed' build/mut_s9/results.txt || true); t=$(echo $ALL | wc -w | tr -d ' ')
echo "faster form: $n of $t mutants noticed"
[ "$n" = "$t" ]
