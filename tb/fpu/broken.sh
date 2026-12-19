#!/bin/bash
# Must-fail runs: the unit with one rule broken at a time; the vectors must notice.  usage: tb/fpu/broken.sh [cases]
N=${1:-100000}; D=build/fpu/broken; mkdir -p $D; miss=0
t() {   # name, text in rtl/cr_fpu.v (fixed), its replacement
  [ -z "$ONLY" ] || echo "$1" | grep -qE "$ONLY" || return 0          # (ONLY=regular expression: only the runs whose name matches)
  python3 - "$2" "$3" > $D/cr_fpu.v <<'P'
import sys
s = open('rtl/cr_fpu.v').read(); assert s.count(sys.argv[1]) == 1, (s.count(sys.argv[1]), sys.argv[1])
sys.stdout.write(s.replace(sys.argv[1], sys.argv[2]))
P
  [ -s $D/cr_fpu.v ] || { echo "$1: NOT BUILT"; miss=1; return; }
  r=$(tb/fpu/run.sh $N 1 $D/cr_fpu.v | grep '^cr_fpu:')
  case "$r" in *" 0 wrong"|"") echo "$1: NOT NOTICED ($r)"; miss=1;; *) echo "$1: noticed, $r";; esac
}
t "tie to even"            'gb & (sk | lb)' 'gb'
t "sticky of the shifter"  's_st | (|sg) | (|lost)' 's_st | (|lost)'
t "sticky, last step"      '(|sg) | (|lost)' '(|sg)'
t "far operand dropped"    '| (s_far & (s1 != 72'"'"'d0))' ''
t "product sticky"         'accst <= accst | (acc[17:0] != 18'"'"'d0)' 'accst <= 1'"'"'b0'
t "sign of x - x"          "? (rmode == 2'd2) : rs" "? 1'b0 : rs"
t "double's largest exponent" "17'h043FE" "17'h043FF"
t "single's smallest exponent" "17'h03F81" "17'h03F80"
t "overflow by rounding"   'rq[64] ? ov1 : ov0' 'ov0'
t "overflow to infinity"   "(rmode == 2'd0) | (rmode[1] & (rs ^ rmode[0]))" "1'b1"
t "signalling NaN"         '(nanb & ~qb) | (dy & nana & ~qa)' '(nanb & ~qb)'
t "infinity minus infinity" '((o_add | o_sub) & infa & infb & (sa ^ sbe))' "1'b0"
t "enabled OPERR holds"    "wire        hold = (q_exc & fpcr[15:8]) != 8'd0" "wire        hold = 1'b0"
t "accrued INEX"           'x_ex[4] | x_ex[1] | x_ex[0]}' 'x_ex[1] | x_ex[0]}'
t "accrued UNFL needs INEX2" 'x_ex[3] & x_ex[1]' 'x_ex[3]'
t "denormal single"        "ow2[23] | (ow2[30:24] == 7'd0)" 'ow2[23]'
t "negative integer"       "{33{ineg & ~i_lim}}" "{{32{ineg & ~i_lim}}, 1'b0}"
t "FCMP of equal magnitudes" '(sa ^ ~age)' '~age'
t "a zero is the smaller one" 'age <= zrob | (~zroa & ~cmpd[89])' 'age <= ~cmpd[89]'
t "zero without counting"  'if (uw[U_SH1] & (uw[U_EN +: 3] == EN_B)) rz <= zrob' "if (1'b0) rz <= zrob"
t "zero product"           'rz <= (zroa | zrob) & o_mul' 'rz <= zrob & o_mul'
# (session A10, part 3: divide, square root, remainder, integers, the output formats)
t "quotient's sticky"      '(dv_nz & ~o_mod & ~o_mul)' "1'b0"
t "kept if equal"          'wire        b = ~t[72];' "wire        b = ~t[72] & (t[71:0] != 72'd0);"
t "quotient's exponent"    "x_div ? 17'd16382" "x_div ? 17'd16383"
t "steps for single"       "p_s ? 17'd25" "p_s ? 17'd23"
t "steps for double"       "17'd25 : 17'd54" "17'd25 : 17'd52"
t "odd exponent of a root" '(cs == CNT_ODD) & eb[0]' "1'b0"
t "root's exponent"        '{16'"'"'d0, x_sqr & eb[0]}' "17'd0"
t "cut to 24 bits"         'uw[U_T24] & o_sgl & ja' "1'b0 & ja"
t "F-17: FSGLDIV's dividend whole" "(odd ? {1'b0, n[71:1]} : {n[71:1], 1'b0})" "(odd ? {1'b0, n[71:48], 47'd0} : {n[71:48], 48'd0})"
# the divider's two bits a clock (step 3 of 19 December 2026)
t "divider: an odd number of steps starts half a step early" "(odd ? {1'b0, n[71:1]} : {n[71:1], 1'b0})" "{n[71:1], 1'b0}"
t "divider: the second bit after a 1" "wire        b0 = b1 ? z3 : z2;" "wire        b0 = z2;"
t "divider: what is left after two 1s" "{s3[70:0], 2'b00} : m1;" "{s3[69:0], 3'b000} : m1;"
t "divider: what is left after a 0 and a 1" "{s2[71:0], 1'b0} : m0;" "{s2[70:0], 2'b00} : m0;"
t "root: the second step after a 0" "wire [71:0] y2 = yr | {2'b00, ws[72:3]};" "wire [71:0] y2 = yr | {1'b0, ws[72:2]};"
t "root: the second step after a 1" "wire [72:0] o1 = {yr, 1'b0} | wk;" "wire [72:0] o1 = {yr, 1'b0} | ws;"
t "root: half the root so far" "else if (run & sq) yr <= {1'b0, qn[71:1]};" "else if (run & sq) yr <= {1'b0, q[71:1]};"
t "divider: the number of clocks" "cnt <= ld ? {cnt0[16], cnt0[16:1]} : cnt - 17'd1;" "cnt <= ld ? {cnt0[16], cnt0[16], cnt0[16:2]} : cnt - 17'd1;"
t "divider: the single step takes the divisor off (FREM's tie)" "wire [72:0] m1 = one ? {s1[71:0], 1'b0} :" "wire [72:0] m1 = one ? {rem[71:0], 1'b0} :"
t "old product left"       'if (uw[U_LDB] | uw[U_WBB]) begin acc' 'if (uw[U_LDB]) begin acc'
t "FSGLDIV's range"        "emax <= (b_x | o_sgl)" "emax <= b_x"
t "smallest, 24 bits"      'o_sgl & ((tm1[15:6]' "1'b0 & ((tm1[15:6]"
t "FREM: a tie"            'dv_ge & (dv_nz | dv_q7[0])' 'dv_ge'
t "FREM: below a half"     'dab[16] & ~(o_rem & (&dab))' 'dab[16]'
t "FREM: quotient"         "dv_q7 + {6'd0, rup}" 'dv_q7'
t "FREM: sign"             'o_mod ? sa ^ rup' 'o_mod ? sa'
t "small destination: quotient" "if (go) begin rup <= 1'b0; quo <= 7'd0; end" "if (go) rup <= 1'b0;"
t "quotient kept if invalid" 'x_qw <= o_mod & ~q_nan & ~q_oe' 'x_qw <= o_mod & ~q_nan'
t "FINTRZ"                 'r_rz <= iph & o_irz' "r_rz <= 1'b0"
t "bits lost by FINT"      '& ~rzx) | inx0' '& ~rzx)'
t "FSCALE, 2^14"           '(eb[3] & eb[2] & (eb[1] | eb[0]))' '(eb[3] & eb[2] & eb[1])'
t "FSCALE, source 0"       'sc_far = ~zrob &' 'sc_far ='
t "divide by zero"         'o_div & zrob & ~zroa & ~xa' 'o_div & zrob & ~zroa'
t "root: the bit tried"    "wire [71:0] y1 = yr | {1'b0, ws[72:2]};" "wire [71:0] y1 = yr;"
t "root of a negative"     '(o_sqrt & sb & ~zrob)' "1'b0"
t "root of -0"             '(zrob & (o_sqrt | o_gexp | o_gman)) | (sb & o_sqrt)' '(zrob & (o_gexp | o_gman)) | (sb & ~zrob & o_sqrt)'
t "integer out: range"     '(iz | (im_s == sb))' "1'b1"
t "integer out: -2^n"      '(im_s == sb)' '(im_s & ~im_s | ~im_s)'
t "integer out: word"      '((fmt == 3'"'"'d4) | hz3)' "1'b1"
t "integer out: saturated" 'i_lim = uw[U_WR] & st_i' "i_lim = 1'b0 & st_i"
t "integer out: which limit" '{(fmt == 3'"'"'d0) ? sb : ~sb' '{(fmt == 3'"'"'d0) ? ~sb : ~sb'
t "a NaN gets quiet"       'mb[70] | (nanb & o_st)' 'mb[70]'
t "default NaN"            "{3{uw[U_SPEC] & q_oe}}" "3'b000"
t "integer out: no INEX2 with OPERR" 'inx0 & ~nanb & ~i_ov' 'inx0 & ~nanb'
t "denormal out"           'x_den <= ~rq[64] & ~rq[63]' "x_den <= 1'b0"
t "F-14: condition codes of a result held back" "& ~o_cmp & ~o_tst & ~o_st; x_ccw <= ~o_st;" "& ~o_cmp & ~o_tst & ~o_st; x_ccw <= ~hold & ~o_st;"
t "condition codes stay"   'x_ccw <= ~o_st; x_qw' "x_ccw <= 1'b1; x_qw"
# (session A10, part 4: FMOVECR and the redundant codes)
t "F-24: FMOVECR, no overflow in single or double" "emax <= (b_x | o_sgl | o_cr) ?" "emax <= (b_x | o_sgl) ?"
t "F-24: FMOVECR, a pattern as it is" "ncrp ? {5'b10111, 4'd7, 1'b0} :" "1'b0 ? {5'b10111, 4'd7, 1'b0} :"
t "F-24: FMOVECR, a pattern's NAN" "{1'b0, zb & ~jb, 1'b0, mb[0]}" "{1'b0, zb & ~jb, 1'b0, 1'b0}"
t "F-24: FMOVECR, a pattern's Z"   "{1'b0, zb & ~jb, 1'b0, mb[0]}" "{1'b0, 1'b0, 1'b0, mb[0]}"
t "F-15: FINT ignores FPCR's precision" "o_xp <= (cop == 6'h01) | (cop == 6'h03) | (cop == 6'h1F);" "o_xp <= (cop == 6'h03) | (cop == 6'h1F);"
t "F-15: FGETMAN ignores FPCR's precision" "o_xp <= (cop == 6'h01) | (cop == 6'h03) | (cop == 6'h1F);" "o_xp <= (cop == 6'h01) | (cop == 6'h03);"
t "F-15: a result that vanished keeps the lowest exponent" "& ~(unfl & ~px_q);" ";"
t "F-12: a single NaN without the integer bit" "bm = {(|ow2[30:23]) & ~(&ow2[30:23])," "bm = {(|ow2[30:23]),"
t "F-12: a double NaN without the integer bit" "bm = {(|ow1[30:20]) & ~(&ow1[30:20])," "bm = {(|ow1[30:20]),"
t "F-12: an infinity keeps its integer bit" "wj <= uw[U_SPEC] & q_j;" "wj <= 1'b0;"
t "F-12: the source's integer bit comes first" "wire        sp_j = infb ? jb : dy & infa & ja;" "wire        sp_j = (dy & infa) ? ja : infb & jb;"
t "F-19: INEX2 beside OPERR on an integer store" "3'd0, inx0 & ~nanb, 1'b0}" "3'd0, inx0 & ~nanb & ~i_ov, 1'b0}"
t "F-17: FSGLDIV takes its operands whole" "uw[U_T24] & o_sgl & o_mul & ja" "uw[U_T24] & o_sgl & ja"
t "F-17: FSGLMUL and FSGLDIV far below the range round at bit 40" "+ {24'd0, u2 & p_s, 28'd0, u2 & ~p_s & ~p_x, 10'd0, u2 & p_x};" "+ {24'd0, u2 & p_s & ~(o_sgl & unfl), 28'd0, u2 & ~p_s & ~p_x, 10'd0, u2 & (p_x | (o_sgl & unfl))};"
t "F-12: FCMP with a NaN, no N" "{(sp_a ? sa : sb) & ~o_cmp, 3'b001}" "{(sp_a ? sa : sb), 3'b001}"
t "FMOVECR: the page"      "{3'b001, cmd[6:0]}" "{3'b000, cmd[6:0]}"
t "FMOVECR: no operand"    '((ccls == 3'"'"'d2) & ~ccr)' '(ccls == 3'"'"'d2)'
t "FMOVECR: its entry"     '& {6{~(ncl[1] & (cmd_n[11:10] == 2'"'"'d3))}}' ''
t "\$05 is FSQRT"          "o_sqrt <= (cop[5:1] == 5'h02)" "o_sqrt <= (cop == 6'h04)"
t "\$1B is FNEG"           "o_neg <= (cop[5:1] == 5'h0D)" "o_neg <= (cop == 6'h1A)"
t "\$29 to \$2F are FSUB"  "csub = (cop[5:3] == 3'd5)" "csub = (cop == 6'h28)"
t "\$3E is FTST"           "o_tst <= ctc & cop[1]" "o_tst <= (cop == 6'h3A)"
tb/fpu/run.sh $N 1
exit $miss
