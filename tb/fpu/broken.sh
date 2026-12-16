#!/bin/bash
# Must-fail runs: the unit with one rule broken at a time; the vectors must notice.  usage: tb/fpu/broken.sh [cases]
N=${1:-100000}; D=build/fpu/broken; mkdir -p $D; miss=0
t() {   # name, text in rtl/cr_fpu.v (fixed), its replacement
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
t "product sticky"         'accst <= ~mf[2] & (accst | (acc[17:0] != 18'"'"'d0))' 'accst <= 1'"'"'b0'
t "sign of x - x"          "? (rmode == 2'd2) : rs" "? 1'b0 : rs"
t "double's largest exponent" "17'h043FE" "17'h043FF"
t "single's smallest exponent" "17'h03F81" "17'h03F80"
t "overflow by rounding"   'rq[64] ? ov1 : ov0' 'ov0'
t "overflow to infinity"   "(rmode == 2'd0) | (rmode[1] & (rs ^ rmode[0]))" "1'b1"
t "signalling NaN"         '(nanb & ~qb) | (dy & nana & ~qa)' '(nanb & ~qb)'
t "infinity minus infinity" '((o_add | o_sub) & infa & infb & (sa ^ sbe))' "1'b0"
t "enabled OPERR holds"    "wire        hold = (q_exc & fpcr[15:8]) != 8'd0" "wire        hold = 1'b0"
t "accrued INEX"           'x_exc[4] | x_exc[1] | x_exc[0]}' 'x_exc[1] | x_exc[0]}'
t "accrued UNFL needs INEX2" 'x_exc[3] & x_exc[1]' 'x_exc[3]'
t "denormal single"        "ow2[23] | (ow2[30:24] == 7'd0)" 'ow2[23]'
t "negative integer"       "+ {31'd0, ix[31]}" ''
t "FCMP of equal magnitudes" '(sa ^ ~age)' '~age'
t "a zero is the smaller one" 'age <= zrob | (~zroa & ~cmpd[89])' 'age <= ~cmpd[89]'
t "zero without counting"  'if (uw[U_SH1] & (uw[U_EN +: 2] == EN_B)) rz <= zrob' "if (1'b0) rz <= zrob"
t "zero product"           'rz <= zroa | zrob' 'rz <= zrob'
tb/fpu/run.sh $N 1
exit $miss
