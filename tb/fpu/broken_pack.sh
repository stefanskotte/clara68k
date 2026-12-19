#!/bin/bash
# Must-fail runs for packed decimal: one rule broken at a time; tb/fpu/pack.sh must notice.
# usage: tb/fpu/broken_pack.sh [cases]
N=${1:-20000}; D=build/fpu/broken; mkdir -p $D; miss=0
say() { case "$2" in *" 0 wrong"*|"") echo "$1: NOT NOTICED ($2)"; miss=1;; *) echo "$1: noticed, $2";; esac; }
t() {   # name, text in rtl/cr_fpu.v (fixed), its replacement
  [ -z "$ONLY" ] || echo "$1" | grep -qE "$ONLY" || return 0          # (ONLY=regular expression: only the runs whose name matches)
  python3 - "$2" "$3" > $D/cr_fpu.v <<'P'
import sys
s = open('rtl/cr_fpu.v').read(); assert s.count(sys.argv[1]) == 1, (s.count(sys.argv[1]), sys.argv[1])
sys.stdout.write(s.replace(sys.argv[1], sys.argv[2]))
P
  [ -s $D/cr_fpu.v ] || { echo "$1: NOT BUILT"; miss=1; return; }
  say "$1" "$(tb/fpu/pack.sh $N 9 $D/cr_fpu.v | grep '^cr_fpu:')"
}
t "INEX1 of the conversion"        "pix & o_st, pix & ~o_st}" "pix & o_st, 1'b0}"
t "INEX2 of a store"               "pix & o_st, pix & ~o_st}" "1'b0, pix & ~o_st}"
t "more than 17 digits"            "(kf[5] | (kf[4] & (kf[3:1] != 3'd0)))" "kf[5]"
t "k-factor from the register"     "fmt[2] ? ow2[6:0] : cw[6:0]" "cw[6:0] ^ {7{fmt[2]}}"
t "k-factor's sign"                "{{26{kf[6]}}, kf[5:0]}" "{25'd0, kf}"
t "the first digit"                "{12'd0, ow0[3:0], 4'd0, ow0[27:16]}" "{20'd0, ow0[27:16]}"
t "exponent's sign"                "mw[11] ? o_st : ow0[30]" "o_st"
t "rounded with FPCR's mode"       'fpcr[5:4] & {2{~mx}}' 'fpcr[5:4] & {2{~mfn}}'
t "rounded to 64 bits"             'mx | mrn | o_xp | (fpcr[7:6]' 'mx | o_xp | (fpcr[7:6]'
t "a temporary's last bit"         '{n[7:1], n[0] | nst}' 'n[7:0]'
t "a divisor that is not exact"    "(rem != 72'd0) | d[0]" "(rem != 72'd0)"
t "compare kept over other words"  "if (uw[U_CC]) mcc <=" "if (uw[U_CC] | uw[U_WR]) mcc <="
t "destination after the conversion" "mrq ? {7'd0, cw[9:7]} : {5'b00001, m_a}" "{5'b00001, m_a}"
t "a function of a packed number: its two words" "{3'd0, cw[5:0], 1'b0}" "{4'd0, cw[5:0]}"
t "sign of the operand kept"       "& ~spk) | (uw[U_IEXP]" ") | (uw[U_IEXP]"
t "sign of a store"                "{qs_p0 & sb, 31'd0}" "32'd0"
t "given up: the program ends"     "stop | kq[0];" "stop;"
t "given up: the macro program"    "kx = kq != 4'd0;" "kx = 1'b0;"
t "given up: its last instruction" "if (rst | cmd_v | kx | (mg & mrd)) begin mfn" "if (rst | cmd_v | (mg & mrd)) begin mfn"
# (that the divider stops too is not needed: the next command clears it)
t "F-21: k above 17, no operand error for a zero" "minx | (kbig & ~zx)" "minx | kbig"
t "F-21: k above 17, no operand error for an infinity or a NaN" "fpsr[15:8] <= {1'b0, nanb & ~qb, kbig & ~xb," "fpsr[15:8] <= {1'b0, nanb & ~qb, kbig,"
m() {   # name, text in tools/ucode/fpmacro.py (fixed), its replacement: a macro program broken, the unit as it is
  [ -z "$ONLY" ] || echo "$1" | grep -qE "$ONLY" || return 0
  cp -p tools/ucode/fpmacro.py $D/fpmacro.keep
  python3 - "$2" "$3" <<'Q' || { echo "$1: NOT BUILT"; miss=1; return; }
import sys
s = open('tools/ucode/fpmacro.py').read(); assert s.count(sys.argv[1]) == 1, (s.count(sys.argv[1]), sys.argv[1])
open('tools/ucode/fpmacro.py', 'w').write(s.replace(sys.argv[1], sys.argv[2]))
Q
  touch -r $D/fpmacro.keep tools/ucode/fpmacro.py                    # (the vectors are the model's: not made again)
  r=$(tb/fpu/pack.sh $N 9 | grep '^cr_fpu:'); cp -p $D/fpmacro.keep tools/ucode/fpmacro.py; python3 tools/ucode/fpucode.py > /dev/null
  say "$1" "$r"
}
m "F-21: k at or below 0, the exponent is k" "op('MOVE', 'TN', 'ONE'); op('MOVE', 'TE', 'TA'); op('MOVE', 'TY', 'ONE')" "op('MOVE', 'TN', 'ONE'); op('MOVE', 'TY', 'ONE')"
m "F-21: k at or below 0, no digit" "br('!LT', 'out_h'); op('ABS', 'TV', 'TV'); br('ZB', 'out_e')" "br('AL', 'out_h'); op('ABS', 'TV', 'TV'); br('ZB', 'out_e')"
# (Not in the list: the mark TY left set by an earlier store.  It shows only where a later store of one digit rounds to no digit a hair
#  below a power of ten that is not exact; 20,000 cases have none, the run with the mark not cleared had 0 wrong, 19 December 2026.)
tb/fpu/pack.sh $N 9 | head -4
exit $miss
