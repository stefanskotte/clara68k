#!/bin/sh
# tb/mmu30/mutants_s7.sh: the record of session S7 (docs/MMU_SPEC.md sections 10.3 to 10.6), broken on purpose, on
# the core with its MMU block.  From the repository root, after sh tb/mmu30/build.sh:
#
#   sh tb/mmu30/mutants_s7.sh [NAME ...]
#
# Each mutant is a copy of rtl/ with one line of rtl/cr68020.v changed, built as the bench of core and block
# (tb_p30) and run with tb/mmu30/rc.s, with no waits and with random waits of the memory.  One of the two runs must
# not end with status 0.  A mutant that passes both is an error.  (tb/restart/mutants030.sh breaks the same lines
# and more for the restart sweep.)
#   rep_never   no access is answered from the record: every access is made again
#   wr_again    a write that is in the record is made again
#   val_first   every read that is answered from the record gets the record's first value
#   dib_lost    the value a handler puts into the data input buffer does not become a value of the record
#   dib_over    the frame's unused value overwrites the one from the data input buffer
#   na_all      a read that the handler wants made again is answered from the record
#   na_frame    the frame's count of accesses is always zero
#   val_frame   the frame has no values
#   cc_now      RTE does not load the codes of the record
#   lst_base    a register list that is run again starts from its base register and its whole mask
#   lst_mask    the frame of a list does not have the registers that are left
#   lst_bit     the frame does not say that the instruction is a list
#   tp_lost     a fault of a traced instruction's last write loses the trace exception
#   tp_stays    a handler that clears T1 and T0 in the stacked SR does not switch the pending trace off
#   t4_lost     the trace exception after such a fault has the wrong instruction address
#   lst_part    a list that goes on in a long word over a page's end starts at the frame's address, not the register's
#   ae_flush    an address error in the clock of a wrong guess's flush leaves the flag that stops the jump's bus cycles up
set -e
[ -f build/p30/rc/rc.bin ] || { echo "no build/p30/rc/rc.bin: sh tb/mmu30/build.sh first"; exit 2; }
ALL="rep_never wr_again val_first dib_lost dib_over na_all na_frame val_frame cc_now lst_base lst_mask lst_bit tp_lost tp_stays t4_lost lst_part ae_flush"
[ $# -gt 0 ] && ALL="$*"
bad=0
for m in $ALL; do
  D=build/mut_s7/$m
  rm -rf $D; mkdir -p $D; cp -R rtl $D/rtl
  python3 - $m $D <<'EOF'
import sys
m, d = sys.argv[1], sys.argv[2]
M = {
 'rep_never': ("assign      rep    = r_on & ~exf & (rleft != 6'd0);", "assign      rep    = 1'b0;"),
 'wr_again':  ("`define NREQ if (!rep)", "`define NREQ"),
 'val_first': ("rvq <= rval[(bfm & ~rte_v) ? vix : nv];", "rvq <= rval[(bfm & ~rte_v) ? vix : 3'd0];"),
 'dib_lost':  ("| (bf_dib & rap);", "| (1'b0 & bf_dib & rap);"),
 'dib_over':  ("(bf_rng & fqv & ~(rap & (vix == nv)))", "(bf_rng & fqv)"),
 'na_all':    ("6'd0 : din[31:26] - {5'd0, rrd};", "6'd0 : din[31:26];"),
 'na_frame':  ("assign      flg_f  = {rec_f ? na_t : 6'd0,", "assign      flg_f  = {6'd0,"),
 'val_frame': ("rvq <= rval[(bfm & ~rte_v) ? vix : nv];", "rvq <= (bfm & ~rte_v) ? 32'd0 : rval[nv];"),
 'cc_now':    ("if (srw_q & rte_v & rfb & ~rmd) begin cc_x <= cc0[4];", "if (1'b0) begin cc_x <= cc0[4];"),
 'lst_base':  ("larm <= din[22] & ~rrm;", "larm <= 1'b0;"),
 'lst_mask':  ("if (bf_ssw) mm_mask <= din[31:16];", "if (1'b0) mm_mask <= din[31:16];"),
 'lst_bit':   ("wire        lst_f  = lmode & rec_f & f_data & ~d_we;", "wire        lst_f  = 1'b0;"),
 'tp_lost':   ("tpf <= evx & evt_tr; end", "tpf <= 1'b0; end"),
 'tp_stays':  ("if (srw_q & rte_v & tpf & (r0[15] | r0[14])) tp <= 1'b1;", "if (srw_q & rte_v & tpf) tp <= 1'b1;"),
 'lst_part':  ("assign      lcon   = {rlin, 2'b00} + {2'b00, pdl};", "assign      lcon   = {rlin, 2'b00};"),
 'ae_flush':  ("(question O-205).\n            if (flt_r) aej <= 1'b0;", "(question O-205).\n            if (1'b0) aej <= 1'b0;"),
 't4_lost':   ("`define RFABC ((evx | bfm) ? t4v : (din[15:13] == 3'b101))", "`define RFABC ((evx | bfm) ? (t4v & bfm) : (din[15:13] == 3'b101))"),
}
a, b = M[m]
p = d + '/rtl/cr68020.v'; s = open(p).read()
assert s.count(a) == 1, 'text not found: ' + a
open(p, 'w').write(s.replace(a, b))
EOF
  P30_DIR=$D P30_SRC="$D/rtl/mmu/cr68030.v $D/rtl/mmu/cr030_mmu.v $D/rtl/mmu/cr_mmu.v $D/rtl/cr68020.v" sh tb/mmu30/build.sh \
    || { echo "ERROR $m: does not build"; bad=1; continue; }
  seen=""
  for w in 0 3; do
    r=$($D/tb_p30 build/p30/rc/rc.bin -o $D/out -c 5000000 -w $w 2>&1 | tail -1)
    case "$r" in *"ended, status 00000000"*) ;; *) seen="$seen waits 0 to $w: $(echo "$r" | sed 's/;.*//; s/tb_p30: //');" ;; esac
  done
  if [ -z "$seen" ]; then echo "SURVIVES $m"; bad=1; else echo "noticed  $m:$seen"; fi
done
exit $bad
