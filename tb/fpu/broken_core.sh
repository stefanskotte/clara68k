#!/bin/bash
# Must-fail runs: the border between the core and the FPU with one rule broken at a time; the programs must notice.
D=build/fpucore/broken; mkdir -p $D; miss=0
t() {   # name, text in rtl/cr68020.v (fixed), its replacement
  python3 - "$2" "$3" > $D/cr68020.v <<'P'
import sys
s = open('rtl/cr68020.v').read(); assert s.count(sys.argv[1]) == 1, (s.count(sys.argv[1]), sys.argv[1])
sys.stdout.write(s.replace(sys.argv[1], sys.argv[2]))
P
  [ -s $D/cr68020.v ] || { echo "$1: NOT BUILT"; miss=1; return; }
  r=$(tb/fpu/core.sh ${P:-6} 300 $D/cr68020.v)
  case "$r" in *"SOME WRONG"*) echo "$1: noticed ($(echo "$r" | grep -c waits) of $((${P:-6} * 4)) runs)";; *) echo "$1: NOT NOTICED"; miss=1;; esac
}
t "legality check"              "fp_rd <= fp_first & (~fp_ok | (fp_cl == 3'd0))" "fp_rd <= fp_first & (fp_cl == 3'd0)"
t "register form skips the EA"  "fp_rd <= fp_first & (~fp_ok | (fp_cl == 3'd0))" "fp_rd <= fp_first & ~fp_ok"
t "vector 11, command word"     "if (fp_rd & fp_bad) vec <= 8'd11;" ""
t "vector 11, addressing mode"  "fp_row ? 8'd11 : 8'd4" "8'd4"
t "no trace after the trap"     "if (fp_bad) begin tp <= 1'b0; t0q <= 1'b0; exf" "if (fp_bad) begin exf"
t "step of 12"                  "fp_x3 ? 4'd12 :" "fp_x3 ? 4'd8 :"
t "byte at A7"                  "(ir[2:0] == 3'd7) ? 4'd2 : 4'd1" "4'd1"
t "size of the access"          "assign fp_isz = fp_byt ? 2'd0 : fp_wrd" "assign fp_isz = fp_wrd"
t "wait for the FPU"            "un_bsy <= dv_busy_nx | fp_bsy_nx" "un_bsy <= dv_busy_nx"
t "wait for the read data"      "                     | (fp_row & (wd[F_SP +: 5] == SP_DIVHI) & (wd[F_ASEL +: 2] == ASEL_MAR));" ";"
t "last word"                   "fp_last_q <= (fp_cnt == 2'd0)" "fp_last_q <= 1'b1"
t "words still to come"         "(u_asel == ASEL_MAR)) ? fp_cnt[1]" "(u_asel == ASEL_MAR)) ? (fp_cnt != 2'd0)"
t "read data, not the ALU"      "(u_asel == ASEL_MAR) ? din : r0" "r0"
t "short immediate"             "(mc == 4'd11) ? fp_short : fp_out_q" "fp_out_q"
t "divider's result unharmed"   "resq = fp_row ? fp_q : dv_q" "resq = fp_q"
t "word of the output"          ".q_sel({fp_cnt == 2'd0, fp_cnt == 2'd1})" ".q_sel({1'b0, fp_cnt == 2'd1})"
t "returns by the direction"    "UA_FPX[9:3], 1'b0, ew[13]," "UA_FPX[9:3], 1'b0, 1'b0,"
t "returns by the length"       "~ew[13] & (fp_x3 | fp_x2)" "1'b0"
t "no read before an output"    "& ~(fp_row & fp_out_q & dabs)" ""
t "the FPU's row ends"         "fp_row <= (irs[15:6] == 10'h3C8)" "fp_row <= (irs[15:6] == 10'h3C8) | (ir[15:6] == 10'h3C8)"
t "output: packed decimal"     "(fp_fm != 3'd3) & (fp_fm != 3'd7) & (fp_memw" "(fp_memw"
t "output: no long format to Dn" "(fp_dn & ~fp_big))" "fp_dn)"
t "output: Dn at all"           "(fp_memw | (fp_dn & ~fp_big))" "fp_memw"
t "an operation left out"        ": (ew[6:3] == 4'd4) | (ew" ": ((ew[6:3] == 4'd4) & (ew[2:0] != 3'd5)) | (ew"
t "a transcendental let in"     "~ew[2] & (ew[1:0] != 2'd2) | (ew[2:0] == 3'd4)" "~ew[2] | (ew[2:0] == 3'd4)"
tb/fpu/core.sh ${P:-6} 300
exit $miss
