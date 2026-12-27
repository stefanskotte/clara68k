#!/bin/sh
# tb/mmu30/mutants_p1.sh: the rules of the block's last pages (session P1; docs/MMU_SPEC.md 12.5.3), broken on
# purpose, one at a time.  From the repository root, after `make -C tb MMU=1 IDENT=1 adapter` (it builds
# build/adapter030id/xlat.bin, the program of tb/adapter/rom/xlat.s; its group 8 is written for these):
#
#   sh tb/mmu30/mutants_p1.sh [NAME ...]        S9J=n   copies at a time (default 2)
#
# Each mutant is a copy of rtl/ with one text changed, built as the adapter's bench of the 68030 build and run
# with the program in three settings.  A run must fail: the script prints the program's failure code (the number
# of the check, see the program's head) or the bench's first message.  A mutant that passes all three is an error.
#
# only a page mapped onto itself
#   blk_last_any_page_data   cr_mmu.v: a page gets among the data port's last pages whatever it is mapped onto
#   blk_last_any_page_fetch  cr_mmu.v: the same for the instruction port
#   dc_go_always             b64_dcache.v: the data cache goes on with every read it was shown before its translation
# the pages go when the translation changes
#   blk_last_no_clear_data   cr_mmu.v: the data port's last pages stay when the translation changes
#   blk_last_no_clear_fetch  cr_mmu.v: the instruction port's
# what a page was looked up for
#   blk_last_write_any       cr_mmu.v: a write is let through to a page that only reads have passed
#   blk_last_no_fc           cr_mmu.v: a page of one function code is every function code's
#   blk_last_no_super        cr_mmu.v: a page of the supervisor's program space is the user's too, and the other way
# which page
#   blk_last_page_bits_data  cr_mmu.v: the address bits 14 to 8 are not compared (pages of 32 KB whatever TC says)
#   blk_last_page_bits_fetch cr_mmu.v: the same for the instruction port
#   blk_last_over_page       cr_mmu.v: an access over the end of one of the last pages is let through whole
set -e
export PATH="$HOME/Devel/cleanroom-68020/.venv/bin:/opt/homebrew/bin:$PATH"
ROM=build/adapter030id/xlat.bin
[ -f $ROM ] || { echo "no $ROM: make -C tb MMU=1 IDENT=1 adapter first"; exit 2; }
ALL="blk_last_any_page_data blk_last_any_page_fetch dc_go_always blk_last_no_clear_data blk_last_no_clear_fetch
     blk_last_write_any blk_last_no_fc blk_last_no_super blk_last_page_bits_data blk_last_page_bits_fetch blk_last_over_page"
[ $# -gt 0 ] && ALL="$*"
mkdir -p build/mut_p1
one() {
  m=$1; D=build/mut_p1/$m
  rm -rf $D; mkdir -p $D; cp -R rtl $D/rtl; ln -s ../../../tb $D/tb; ln -s ../../../fw $D/fw
  python3 - $m $D <<'EOF' || { echo "ERROR $m: text not found"; return 1; }
import sys
m, d = sys.argv[1], sys.argv[2]
B, T, DC, IC = 'rtl/mmu/cr_mmu.v', 'rtl/adapter/b64_top.v', 'rtl/adapter/b64_dcache.v', 'rtl/adapter/b64_icache.v'
M = {
 'blk_last_any_page_data':   (B, "if (F_LD && !split && x_idp && (wfc[1] ^ wfc[0])) begin", "if (F_LD && !split && (wfc[1] ^ wfc[0])) begin"),
 'blk_last_any_page_fetch':  (B, "if (F_LI && x_iid) begin", "if (F_LI) begin"),
 'dc_go_always':             (DC, "else if (pkq && !pk_go) st <= S_IDLE;", "else if (1'b0) st <= S_IDLE;"),
 'blk_last_no_clear_data':   (B, "if (chg) begin ld_v <= {LDN{1'b0}}; li_v <= {LIN{1'b0}}; end", "if (chg) begin li_v <= {LIN{1'b0}}; end"),
 'blk_last_no_clear_fetch':  (B, "if (chg) begin ld_v <= {LDN{1'b0}}; li_v <= {LIN{1'b0}}; end", "if (chg) begin ld_v <= {LDN{1'b0}}; end"),
 'blk_last_write_any':       (B, "|(ld_h & ((cd_we || cd_rmw) ? ld_w : {LDN{1'b1}}))", "|ld_h"),
 'blk_last_no_fc':           (B, "ld_k[lx][26:7] == {cd_fc, cd_addr[31:15]}", "ld_k[lx][23:7] == cd_addr[31:15]"),
 'blk_last_no_super':        (B, "li_k[lx][24:7] == {ci_super, ci_addr[29:13]}", "li_k[lx][23:7] == ci_addr[29:13]"),
 'blk_last_page_bits_data':  (B, "((ld_k[lx][6:0] ^ cd_addr[14:8]) & ~pgm) == 7'd0", "1'b1"),
 'blk_last_page_bits_fetch': (B, "((li_k[lx][6:0] ^ ci_addr[12:6]) & ~pgm) == 7'd0", "1'b1"),
 'blk_last_over_page':       (B, "{LDN{1'b1}})) && !d_crossp;", "{LDN{1'b1}}));"),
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
: > build/mut_p1/results.txt
for m in $ALL; do echo $m; done | S9_ONE= xargs -P ${S9J:-2} -I{} sh -c 'S9_ONE={} sh tb/mmu30/mutants_p1.sh || true' >> build/mut_p1/results.txt
cat build/mut_p1/results.txt
n=$(grep -c '^noticed' build/mut_p1/results.txt || true); t=$(echo $ALL | wc -w | tr -d ' ')
echo "last pages: $n of $t mutants noticed"
[ "$n" = "$t" ]
