#!/bin/bash
# Must-fail runs for the transcendental functions: the macro sequencer with one rule broken at a time; tb/fpu/trans.sh must notice.
# usage: tb/fpu/broken_trans.sh [cases a function]
N=${1:-150}; D=build/fpu/broken; mkdir -p $D; miss=0
t() {   # name, text in rtl/cr_fpu.v (fixed), its replacement
  python3 - "$2" "$3" > $D/cr_fpu.v <<'P'
import sys
s = open('rtl/cr_fpu.v').read(); assert s.count(sys.argv[1]) == 1, (s.count(sys.argv[1]), sys.argv[1])
sys.stdout.write(s.replace(sys.argv[1], sys.argv[2]))
P
  [ -s $D/cr_fpu.v ] || { echo "$1: NOT BUILT"; miss=1; return; }
  r=$(tb/fpu/trans.sh $N 9 $D/cr_fpu.v | grep '^cr_fpu:')
  case "$r" in *" 0 wrong"*|"") echo "$1: NOT NOTICED ($r)"; miss=1;; *) echo "$1: noticed, $r";; esac
}
t "a temporary's last 8 bits"      "rql <= {n[7:1], n[0] | nst} & {8{mx & ~iph}}" "rql <= 8'd0"
t "FPCR's rounding on temporaries" 'fpcr[5:4] & {2{~mx}}' 'fpcr[5:4]'
t "FPCR's precision on temporaries" ': mx | mrn | (fpcr[7:6] == 2'"'"'d0)' ': mrn | (fpcr[7:6] == 2'"'"'d0)'
t "a tiny temporary"               '& ~rz & ~(mx & ~iph)' '& ~rz'
t "a large temporary"              '(over & ~uw[U_SUBF] & ~mx)' '(over & ~uw[U_SUBF])'
t "an intermediate of 2^16384"     "xen <= xb;" "xen <= 1'b1;"
t "scale beyond 2^14"              '(sc_far & ~mfn)' 'sc_far'
t "a quotient's last bits"         "17'd68 : 17'd71" "17'd60 : 17'd60"
t "branch not taken"               'if (mw[16]) mtk = ~mtk;' ''
t "branch: sign of the argument"   "4'd3:    mtk = sx;" "4'd3:    mtk = sb;"
t "branch: which function"         "4'd9:    mtk = cw[0];" "4'd9:    mtk = cw[1];"
t "branch: quadrant"               "4'd8:    mtk = i_m[1];" "4'd8:    mtk = i_m[0];"
t "table index with a sign"        "{i_m[7:6] & {2{~i_m[8]}}, i_m[5:0]}" "i_m[7:0]"
t "always inexact"                 '(inex | minx) & ~rzx' 'inex & ~rzx'
t "FSINCOS: the second register"   'mto ? cw[2:0] : cw[9:7]' 'cw[9:7]'
t "a polynomial's routine"         "(~mbr & (mw[8:5] != 4'd0)) ?" "1'b0 ?"
t "a polynomial's coefficient"     "rdf <= {mw[9] & ~mbr," "rdf <= {1'b0,"
t "a polynomial's step: the sum"   "{5'b10110, mw[8:5], 1'b0}" "{5'b10110, mw[8:6], 2'b10}"
t "tiny r: always"                 "tny <= wd[88:78] < 11'd255" "tny <= 1'b1"
tb/fpu/trans.sh $N 9
exit $miss
