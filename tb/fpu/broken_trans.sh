#!/bin/bash
# Must-fail runs for the transcendental functions: the macro sequencer with one rule broken at a time; tb/fpu/trans.sh must notice.
# usage: tb/fpu/broken_trans.sh [cases a function]
N=${1:-150}; D=build/fpu/broken; mkdir -p $D; miss=0
t() {   # name, text in rtl/cr_fpu.v (fixed), its replacement
  [ -z "$ONLY" ] || echo "$1" | grep -qE "$ONLY" || return 0          # (ONLY=regular expression: only the runs whose name matches)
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
t "FPCR's precision on temporaries" ': mx | mrn | o_xp | (fpcr[7:6] == 2'"'"'d0)' ': mrn | o_xp | (fpcr[7:6] == 2'"'"'d0)'
t "a tiny temporary"               '& ~rz & ~(mx & ~iph)' '& ~rz'
t "a large temporary"              '(over & ~uw[U_SUBF] & ~mx)' '(over & ~uw[U_SUBF])'
t "an intermediate of 2^16384"     "xen <= xb;" "xen <= 1'b1;"
# ("scale beyond 2^14", '(sc_far & ~mfn)' to 'sc_far', was here until e^x took its k from the integer latch: no program scales by a number that large now)
t "a quotient's last bits"         "17'd68 : 17'd71" "17'd60 : 17'd60"
t "branch not taken"               'if (mw[16]) mtk = ~mtk;' ''
t "branch: sign of the argument"   "4'd3:    mtk = sx;" "4'd3:    mtk = sb;"
t "branch: which function"         "4'd9:    mtk = cw[0];" "4'd9:    mtk = cw[1];"
t "branch: quadrant"               "4'd8:    mtk = i_m[1];" "4'd8:    mtk = i_m[0];"
t "e^x: a table index of 7 bits"   "{i_m[7] & ~mw[10], i_m[6:0]}" "i_m[7:0]"
t "always inexact"                 '(inex | minx) & ~rzx' 'inex & ~rzx'
t "F-18: a logarithm of 1 toward minus infinity" "| (o_lg & mfn & ~mnl))) ?" ")) ?"
# (19 December 2026: the bench took an infinity without its integer bit for "one unit off"; it is exact for infinities and NaNs now)
t "F-12: a function's infinity keeps the operand's integer bit" "wire        sp_j = infb ? jb : dy & infa & ja;" "wire        sp_j = infb ? jb & dy : dy & infa & ja;"
N=2000 t "F-14: FSINCOS's cosine when the sine is held back" "x_we <= (~hold | mto)" "x_we <= ~hold"
t "FSINCOS: the second register"   'mto ? cw[2:0] : cw[9:7]' 'cw[9:7]'
t "a polynomial's routine"         "(~mbr & (mw[8:5] != 4'd0)) ?" "1'b0 ?"
t "a polynomial's coefficient"     "rdf <= {mw[9] & ~mbr," "rdf <= {1'b0,"
t "a polynomial's step: the sum"   "{5'b10110, mw[8:5], 1'b0}" "{5'b10110, mw[8:6], 2'b10}"
t "the exponent test: always"      "mtk = mw[12] ? wdf[17] :" "mtk = mw[12] ? 1'b1 :"
t "the exponent test: its sign"    "{{11{eln[6]}}, eln}" "{11'd0, eln}"
t "e^x: k to the nearest"          "{16'd0, mk ? i_m[6] : sb}" "{16'd0, mk ? 1'b0 : sb}"
t "e^x: k is 0"                    "mw[13] ? k0 :" "mw[13] ? 1'b1 :"
t "e^x: scale by k"                "mk <= mw[10] & ~mbr;" "mk <= 1'b0;"
t "a polynomial's u: its sign"     "rfq[89] & (jc != J_MEV)" "rfq[89]"
t "a polynomial's sum, from the adder" "ma <= uw[U_WBB] ? r : n;" "ma <= n;"
t "a function's two words"         "{3'd0, cop, 1'b0}" "{4'd0, cop}"
# A test that looks at the number before the last one gives the right results the long way round: only the paths say so.
python3 - > $D/cr_fpu.v <<'P'
s = open('rtl/cr_fpu.v').read(); a = "wexn = ~we ? wex :"; assert s.count(a) == 1
print(s.replace(a, "wexn = 1'b1 ? wex :"))
P
FPU_PROF=$D/prof.txt tb/fpu/trans.sh $N 9 $D/cr_fpu.v > /dev/null
if python3 tools/fpu/paths.py $D/prof.txt > $D/paths.txt; then echo "the exponent test: of the number written last: NOT NOTICED ($(tail -1 $D/paths.txt))"; miss=1
else echo "the exponent test: of the number written last: noticed, $(tail -1 $D/paths.txt)"; fi
FPU_PROF=$D/prof.txt tb/fpu/trans.sh $N 9
python3 tools/fpu/paths.py $D/prof.txt || miss=1
exit $miss
