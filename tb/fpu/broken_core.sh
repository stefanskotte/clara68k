#!/bin/bash
export KINDS=${KINDS:-plain faults}
# Must-fail runs: the border between the core and the FPU with one rule broken at a time; the programs must notice.
D=build/fpucore/broken; mkdir -p $D; miss=0
u() { F=cr_fpu.v; t "$@"; F=cr68020.v; }      # the same with rtl/cr_fpu.v
F=cr68020.v
# ONLY=regular expression: only the runs whose name matches
only() { [ -z "$ONLY" ] || echo "$1" | grep -qE "$ONLY"; }
t() {   # name, text in rtl/cr68020.v (fixed), its replacement
  only "$1" || return 0
  cp rtl/cr68020.v rtl/cr_fpu.v $D/
  python3 - "$2" "$3" rtl/$F > $D/$F <<'P'
import sys
s = open(sys.argv[3]).read(); assert s.count(sys.argv[1]) == 1, (s.count(sys.argv[1]), sys.argv[1])
sys.stdout.write(s.replace(sys.argv[1], sys.argv[2]))
P
  [ -s $D/$F ] || { echo "$1: NOT BUILT"; miss=1; return; }
  r=$(tb/fpu/core.sh ${P:-6} 300 $D/cr68020.v $D/cr_fpu.v)
  case "$r" in *"SOME WRONG"*) echo "$1: noticed ($(echo "$r" | grep -c waits) of $((${P:-6} * 4)) runs)";; *) echo "$1: NOT NOTICED"; miss=1;; esac
}
d() {   # the same for the decode test (T-14)
  only "$1" || return 0
  python3 - "$2" "$3" rtl/$F > $D/$F <<'P'
import sys
s = open(sys.argv[3]).read(); assert s.count(sys.argv[1]) == 1, (s.count(sys.argv[1]), sys.argv[1])
sys.stdout.write(s.replace(sys.argv[1], sys.argv[2]))
P
  [ -s $D/$F ] || { echo "$1: NOT BUILT"; miss=1; return; }
  r=$(J=12 tb/fpu/decode.sh $D/$F); case "$r" in *"105 of 105"*|"") echo "$1: NOT NOTICED"; miss=1;; *) echo "$1: noticed, $(echo "$r" | tail -1)";; esac
}
t "legality check" "fp_rd <= fp_first & (fp_trap |" "fp_rd <= fp_first & (fp_pend | (fp_bsun & fp_enb) |"
t "register form skips the EA" "(fp_trap | ((fp_ty == 3'd0) & fp_reg) | fp_out3)" "(fp_trap | fp_out3)"
t "vector 11, command word" "if (fp_rd & fp_bad) vec <= fp_vec;" ""
t "no trace after the trap"     "if (fp_bad) begin tp <= 1'b0; t0q <= 1'b0; exf" "if (fp_bad) begin exf"
t "step of 12"                  "fp_x3 ? 4'd12 :" "fp_x3 ? 4'd8 :"
t "byte at A7"                  "(ir[2:0] == 3'd7) ? 4'd2 : 4'd1" "4'd1"
t "size of the access"          "assign fp_isz = fp_byt ? 2'd0 : fp_wrd" "assign fp_isz = fp_wrd"
t "wait for the FPU"            "un_bsy <= dv_busy_nx | fp_bsy_e;" "un_bsy <= dv_busy_nx;"
t "wait for the read data" "                     | (fp_line & (wd[F_SP +: 5] == SP_DIVHI) & (wd[F_ASEL +: 2] == ASEL_MAR));" ";"
t "last word"                   "fp_last_q <= (fp_cnt == 2'd0)" "fp_last_q <= 1'b1"
t "words still to come"         "(u_asel == ASEL_MAR)) ? fp_cnt[1]" "(u_asel == ASEL_MAR)) ? (fp_cnt != 2'd0)"
t "read data, not the ALU"      "(u_asel == ASEL_MAR) ? din : r0" "r0"
t "short immediate" "fp_imm ? fp_byt | fp_wrd :" "1'b0 ? fp_byt | fp_wrd :"
t "divider's result unharmed" "resq = fp_line ? fp_q : dv_q" "resq = fp_q"
t "word of the output"          ".q_sel({fp_cnt == 2'd0, fp_cnt == 2'd1})" ".q_sel({1'b0, fp_cnt == 2'd1})"
t "no read before an output" "& ~(fp_row & fp_nord & dabs)" ""
t "the FPU's row ends"         "fp_row <= (irs[15:6] == 10'h3C8)" "fp_row <= (irs[15:6] == 10'h3C8) | (ir[15:6] == 10'h3C8)"
t "output: no long format to Dn"   "fp_ok0 = fp_memw | (fp_dn & ~fp_big);" "fp_ok0 = fp_memw | fp_dn;"
t "output: Dn at all"              "fp_ok0 = fp_memw | (fp_dn & ~fp_big);" "fp_ok0 = fp_memw;"
d "an operation left out"         "fp_opok = ~fp_ek[6];" "fp_opok = ~fp_ek[6] & (fp_ek[5:0] != 6'h1D);"
d "codes with bit 6 set"          "fp_opok = ~fp_ek[6];" "fp_opok = 1'b1;"
# part 4, step 2: FMOVECR
t "FMOVECR has no operand"        "fp_reg  = (fp_cl == 3'd0) | fp_mcr;" "fp_reg  = (fp_cl == 3'd0);"
d "FMOVECR: any EA field"         "fp_ok0 = fp_opok & (fp_mcr | fp_mem" "fp_ok0 = fp_opok & (fp_mcr & (mc != 4'd1) | fp_mem"
d "F-24: FMOVECR from offset \$40 on is line F" "fp_ok0 = fp_opok & (fp_mcr | fp_mem" "fp_ok0 = (fp_opok | fp_mcr) & (fp_mcr | fp_mem"
t "F-24: FMOVECR from offset \$40 on, on the programs" "fp_ok0 = fp_opok & (fp_mcr | fp_mem" "fp_ok0 = (fp_opok | fp_mcr) & (fp_mcr | fp_mem"
# part 3, step 4: exceptions, conditionals, FMOVEM, the state frames
t "vector of the trap"            "fp_vec <= fp_pend ? {5'b00110, fp_vl} :" "fp_vec <= fp_pend ? 8'd49 :"
t "pending before line F"         "(fp_cnd ? fp_ok : (fp_ty == 3'd0))" "(fp_cnd ? fp_ok : (fp_ty == 3'd0) & fp_ok)"
t "pending at a conditional"      "fp_due & (fp_cnd ? fp_ok :" "fp_due & (fp_cnd ? 1'b0 :"
t "F-28: FMOVEM and the control registers report" "(fp_cnd ? fp_ok : (fp_ty == 3'd0))" "(fp_cnd ? fp_ok : (fp_ty == 3'd0) & ~fp_ek[15])"
t "F-28: FMOVEM reports"          "(fp_cnd ? fp_ok : (fp_ty == 3'd0))" "(fp_cnd ? fp_ok : (fp_ty == 3'd0) & ~&fp_ek[15:14])"
t "F-28: the control registers report" "(fp_cnd ? fp_ok : (fp_ty == 3'd0))" "(fp_cnd ? fp_ok : (fp_ty == 3'd0) & ~(fp_ek[15:14] == 2'd2))"
t "F-28: FSAVE passes"            "(fp_cnd ? fp_ok : (fp_ty == 3'd0))" "(fp_cnd ? fp_ok : (fp_ty == 3'd0) | (fp_ty == 3'd4))"
t "BSUN trap"                     "| (fp_bsun & fp_enb);" ";"
t "BSUN only with bit 4"          "fp_cnd & fp_p[4] & fp_cc[0]" "fp_cnd & fp_cc[0]"
t "BSUN recorded"                 "fp_bs_v <= fp_bsun" "fp_bs_v <= 1'b0"
t "condition held"                "if (fp_first) fp_tq <= fp_tr;" "fp_tq <= fp_tr;"
t "F-11: OR with Z and NAN"       "default: fp_tr = fp_cc[2] | ~fp_cc[0];" "default: fp_tr = ~fp_cc[0];"
t "F-11: NE with Z and NAN"       "3'd6:    fp_tr = fp_cc[0] | ~fp_cc[2];" "3'd6:    fp_tr = ~fp_cc[2];"
t "predicate OLE"                 "fp_cc[2] | (fp_cc[3] & ~fp_cc[0])" "fp_cc[2] | fp_cc[3]"
t "predicate ULT"                 "fp_cc[0] | (fp_cc[3] & ~fp_cc[2])" "fp_cc[0] | fp_cc[3]"
t "FBcc: predicate in the first word" "fp_p = ir[7] ? ir[4:0] : fp_ek[4:0]" "fp_p = fp_ek[4:0]"
t "trap at the end of a store"    "fp_xt_v <= run" "fp_xt_v <= 1'b0 & run"
t "store to Dn with enables"      "& fp_dn & fp_ena" "& 1'b0"
t "FMOVEM: list for -(An)"        "fp_pre <= ~fp_ek[12]" "fp_pre <= (ir[5:3] == 3'd4)"
P=24 t "FMOVEM: no early read"         "fp_nord <= fp_cl[0] | fp_mv" "fp_nord <= fp_cl[0]"
t "FRESTORE: idle frame"          "(din[31:16] == 16'h1F38)" "(din[31:24] == 8'h1F)"
t "FRESTORE: null frame"          "fp_n0 <= (din[31:24] == 8'd0)" "fp_n0 <= (din[31:16] == 16'd0)"
t "FSAVE: length of a null frame" "(ir[8] ? fp_null : fp_any)" "(ir[8] ? 1'b0 : fp_any)"
t "modes of FSAVE"                "(fp_ty == 3'd4) ? fp_memw & (mc != 4'd3)" "(fp_ty == 3'd4) ? fp_memw"
t "modes of FRESTORE"             "fp_mem & (mc != 4'd4) : 1'b1" "fp_mem : 1'b1"
t "modes of FMOVEM out"           "fp_memw & (mc != 4'd3);" "fp_memw;"
t "lists to Dn"                   "fp_ok0 = fp_memw | (~fp_cmu & fp_dn)" "fp_ok0 = fp_memw | fp_dn"
# ... and what the unit itself keeps of them
# (P=16, P=30: since the programs of 19 December 2026 these cases are rarer; 2, 2, 10 of 64 runs and 6 of 120 notice them)
P=16 u "pending cleared by the report"  "if ((start_i & st_ar) | cnd_v) pend <= 1'b0;" "if (1'b0) pend <= 1'b0;"
u "inexact by overflow"            "fpsr[9] | fpsr[12]" "fpsr[9]"
P=16 u "SNAN before OPERR"              "ef[6] ? 3'd6 : ef[5] ? 3'd4" "ef[5] ? 3'd4 : ef[6] ? 3'd6"
u "OVFL's vector"                  "ef[4] ? 3'd5 : ef[3] ? 3'd3" "ef[4] ? 3'd3 : ef[3] ? 3'd3"
u "FPIAR only with enables"        "| (wr_v & wr_ia)) & (fpcr[14:8] != 7'd0) |" "| (wr_v & wr_ia)) |"
u "IOP by BSUN"                    "begin fpsr[15] <= 1'b1; fpsr[7] <= 1'b1; end" "fpsr[15] <= 1'b1;"
u "operand: the source"            "(ef[2] & ~ef[4] & ~ef[3])" "1'b0"
u "operand: overflow of a store"   "(o_st ? A_X_SOV : A_X_OV)" "A_X_OV"
u "operand: underflow of a store"  "~o_st ? A_X_UN :" "1'b1 ? A_X_UN :"
P=12 u "operand: quotient of 64 bits"   "p_x | fpcr[12] | fpcr[11]" "p_x"
P=30 KINDS="user faults" u "operand: an infinity's integer bit" "| (uw[U_IPC] & infb);" ";"
P=16 u "operand: exponent in range"     "(unfl ? er[16] : ~er[16] & er[15])" "1'b0"
u "FRESTORE sets PEND"             "pend <= (cw[8:7] == 2'd2) & ~ow1[27]" "pend <= 1'b0"
u "FSAVE shows PEND"               "pend ? 32'h770FFFFF" "1'b0 ? 32'h770FFFFF"
u "null frame after a reset"       "null_st <= (cw[8:7] == 2'd1)" "null_st <= 1'b0"
u "null frame clears the controls" "(cw[8:7] == 2'd1)) begin fpcr <= 12'd0; fpsr <= 25'd0;" "(cw[8:7] == 2'd1)) begin fpsr <= 25'd0;"
u "last command"                   "lcmd <= cmd_v ? cmd : cw;" "lcmd <= cw;"
u "last predicate"                 "if (cnd_v) lcmd <= {11'd0, cnd_p};" "if (1'b0) lcmd <= 16'd0;"
u "list of control registers"      "(cw[11] & cw[10]) ? ow0[15:4]" "(cw[11] & cw[10]) ? ow1[15:4]"
u "empty list is FPIAR"            "if (cw[10] | ~(cw[12] | cw[11])) fpiar" "if (cw[10]) fpiar"
t "the stream's copy waits"       "(need_s[5] & un_bsy_s)" "1'b0"
u "a state frame's NaN untouched"  "qs_qb = mb[70] | (nanb & o_st)" "qs_qb = mb[70] | nanb"
u "a state frame's infinity"       "qs_j1 = mb[71] & ~(infb & o_st)" "qs_j1 = mb[71] & ~infb"
# (part 4, step 3: the transcendental functions)
u "exceptional operand of a function" "(mfn ? A_X_TSRC : A_X_SRC)" "A_X_SRC"
u "busy until the last macro word" "ended = uw[U_END] & ~mnl &" "ended = uw[U_END] &"
# (part 4, step 4: packed decimal)
d "packed decimal is a long format" "| (fp_fm[1:0] == 2'd3);   // X" ";   // X"
t "packed decimal: three words"     "(fp_fm == 3'd2) | (fp_fm == 3'd3) |" "(fp_fm == 3'd2) |"
t "FMOVE.P out, k in Dn: its flow"  "(ew[15:10] == 6'b011111) ? 3'd5" "(ew[15:10] == 6'b111111) ? 3'd5"
t "FMOVE.P out, k in Dn: which"     "(ird[15] | (&ird[13:10]))" "ird[15]"
t "FMOVEM is not FMOVE.P"           "fp_kq <= ~fp_ek[15];" "fp_kq <= 1'b1;"
# (part 4, step 5: FMOD and FREM abandoned for an interrupt)
K=$KINDS; KINDS="irq trace"
t "FMOD lets an interrupt in"       "wire       fp_dead  = st_op & need[5] & fp_abr;" "wire       fp_dead  = 1'b0;"
t "abandoned: its own flow"         "(fp_abq ? UA_FPA : UA_BERR[9:0])" "UA_BERR[9:0]"
t "abandoned: not an exception"     "exf <= ~fp_abq;" "exf <= 1'b1;"
t "abandoned: the undo log stays"   "(flt_r & ~fmid)) begin ul0" "flt_r) begin ul0"
u "abandoned: the FPU comes to rest" "!= 5'd0)) | mgo | stp;" "!= 5'd0)) | mgo | kq[0];"
KINDS=irq; export TB_CLOCKS=6000000               # (a program that never ends is stopped then)
u "abandoned: how often at most"    "dv_far & o_mod & ~stop & ~&nab;" "dv_far & o_mod & ~stop;"
KINDS=$K; unset TB_CLOCKS
P=16 KINDS=faults t "a store's bus error stops it" ".kill(flt_r & ~fp_abq)" ".kill(1'b0)"
# (19 December 2026, the chip's state frames, FPIAR and trace order: F-30, F-31, F-6, F-28, F-34)
t "F-31: the word of an instruction that traps is the last one written" "fp_wr_v <= fp_first & ((fp_ty == 3'd0) | fp_cnd) & ~hrst;" "fp_wr_v <= fp_first & ((fp_ty == 3'd0) | fp_cnd) & ~fp_trap & ~hrst;"
u "F-31: +\$06 is the culprit's word" "({32{qs_f1}} & {lw, lcmd})" "({32{qs_f1}} & {lw, lw})"
u "F-31: FRESTORE reads both words" "lw <= ow2[31:16];" "lw <= ow2[15:0];"
u "F-30: a word that takes line F ends the reset state" "| cnd_v | wr_v) null_st <= 1'b0;" "| cnd_v) null_st <= 1'b0;"
t "F-6: FPIAR before line F for a mode that does not exist" "fp_wr_ia <= (fp_ty == 3'd0) & ~fp_pend" "fp_wr_ia <= 1'b0 & (fp_ty == 3'd0) & ~fp_pend"
t "F-6: FPIAR stays for a command that does not exist" "& (((fp_cl == 3'd2) & fp_opok) | (fp_cl == 3'd3));" "& ((fp_cl == 3'd2) | (fp_cl == 3'd3));"
t "F-28: frame \$9 has \$000F beside the operation word" "xstat = {16'h000F, ir};" "xstat = {16'd0, ir};     "
t "F-34: the trace comes after the handler's RTE" "if (srw_q & u_k[0] & r0[15]) tp <= 1'b1;" "if (1'b0) tp <= 1'b1;"
t "F-34: no trace before the handler" "if (u_k[5]) begin tp <= 1'b0; t0q <= 1'b0; end end" "if (u_k[5] & (u_k[4:0] != 5'd0)) begin tp <= 1'b0; t0q <= 1'b0; end end"
# the core's last word goes a clock before the FPU is free (step 3 of 19 December 2026)
u "early end: said also where the result may be below the range" "& ~cw[13] & ~(ue[1] & ~tm1_d[16]);" "& ~cw[13];"
u "early end: said also where something is enabled" "ue[0] & ~mfn & ~en_q &" "ue[0] & ~mfn &"
u "early end: said also after a macro program" "ue[0] & ~mfn & ~en_q &" "ue[0] & ~en_q &"
u "early end: before a conditional too, where FPSR is written later" "assign end_c_nx = end_nx & ~ue[2];" "assign end_c_nx = end_nx;"
t "early end: whatever the next instruction is" "(fp_end_nx & ird_v & ~fp_cnd_i)" "(fp_end_nx & ird_v)"
tb/fpu/core.sh ${P:-6} 300
exit $miss
