#!/bin/bash
# Must-fail runs for the pipeline work (session A14b, docs/PIPELINE_STUDY.md section 9): the core with one
# rule broken at a time; a test of the regression must notice.  From the repository root:
#   tb/mutants.sh [name-pattern]
# Each line below: a name, the test (ref: the reference records; wuae SET INSTRUCTION: WinUAE's data;
# adapter ROM-KEYS: the adapter bench, see m_adapter), a text in rtl/cr68020.v (it must be there exactly once)
# and its replacement.
export PATH="$PWD/.venv/bin:/opt/homebrew/bin:$PATH"
D=build/mutants; mkdir -p $D/rtl; miss=0; PAT=${1:-.}
DATA=${DATA:-$HOME/Devel/m68k-ref/cputest-data/68020}
VF="-O2 -Wno-fatal -Wno-WIDTH -Wno-UNUSED -Wno-DECLFILENAME -I$D/rtl -Irtl --top-module cr68020 --public-flat-rw"
m() {   # name, test, text, replacement
  echo "$1" | grep -q -- "$PAT" || return
  python3 - "$3" "$4" rtl/cr68020.v > $D/rtl/cr68020.v <<'P'
import sys
s = open(sys.argv[3]).read(); assert s.count(sys.argv[1]) == 1, (s.count(sys.argv[1]), sys.argv[1])
sys.stdout.write(s.replace(sys.argv[1], sys.argv[2]))
P
  [ -s $D/rtl/cr68020.v ] || { echo "$1: NOT BUILT"; miss=1; return; }
  set -- "$1" $2
  case $2 in
    ref)  verilator --cc --exe --build -j 8 $VF $D/rtl/cr68020.v tb/tb_ref.cpp --Mdir $D/ref -o ../tb_ref >/dev/null 2>&1 || { echo "$1: NOT BUILT"; miss=1; return; }
          [ -f build/ref/all.t68 ] || make -C tb ref >/dev/null
          r=$($D/tb_ref build/ref/all.t68 -w 0 | tail -1)
          case "$r" in *"failed 0 "*|"") echo "$1: NOT NOTICED ($r)"; miss=1;; *) echo "$1: noticed by the reference records ($(echo "$r" | sed 's/.*passed [0-9]*, //; s/ (K.*//'))";; esac;;
    wuae) verilator --cc --exe --build -j 8 $VF -CFLAGS "-O2 -std=c++17" $D/rtl/cr68020.v tb/tb_wuae.cpp --Mdir $D/wuae -o ../tb_wuae >/dev/null 2>&1 || { echo "$1: NOT BUILT"; miss=1; return; }
          r=$($D/tb_wuae $DATA/2_$3 $4 -w 0 -f 40 | grep '^SUM')
          case "$r" in *" fail 0 "*|"") echo "$1: NOT NOTICED ($r)"; miss=1;; *) echo "$1: noticed by WinUAE's $3 $4 ($(echo "$r" | sed 's/.* pass [0-9]* //; s/ undefined.*//'))";; esac;;
  esac
}
# ---- DBcc: the redirect in the first word, the count behind it
m "DBcc: the sense of the condition"                      ref              "wire       db_go  = ~cc_true & (~dbz | ird[0]);" "wire       db_go  = cc_true & (~dbz | ird[0]);"
m "DBcc: a counter of zero does not branch"               ref              "wire       db_go  = ~cc_true & (~dbz | ird[0]);" "wire       db_go  = ~cc_true;"
m "DBcc: the counter is the register's low word"          ref              "wire       dbz    = (rfb_q[15:0] == 16'd0);" "wire       dbz    = (rfb_q == 32'd0);"
# (Not here: dropping "& ~(dbl & ~cc_true)" from fin_q and endq.  Tried with the reference records and with WinUAE's
# traced DBcc data, 1,012,224 rounds: not noticed.  The flow word behind the first one is already on its way (ph) and
# nothing can be dispatched in that clock, because the first word has just taken the displacement word; a trace taken
# there still runs the count word first.  The term says what is true, that the instruction does not end there, and stays.)
m "DBcc: the first word is the last only if the condition holds" ref       "end else if (w_last & ~(dbl & ~cc_q)) begin" "end else if (w_last) begin"
m "DBcc: an odd target keeps its address error when the counter is zero" "wuae AE DBcc.W" "wire       db_go  = ~cc_true & (~dbz | ird[0]);" "wire       db_go  = ~cc_true & ~dbz;"
# ---- shifts: the sum as an OR, the result past its register
m "shift: the low partial product is part of the sum"   ref  "{{14{mid_o[35]}}, mid_o, 16'd0} | {30'd0, p_ll};" "{{14{mid_o[35]}}, mid_o, 16'd0};"
m "shift: the middle products are sign extended"         ref  "{{14{mid_o[35]}}, mid_o, 16'd0}" "{14'd0, mid_o, 16'd0}"
m "shift: ASL waits for its overflow flag"               ref  "(st == 3'd2) & ~(r_left & r_arith);" "(st == 3'd2);"
m "shift: the reading word gets the new result"          ref  "assign sh_res = sh_l ? sh_n : sh_rr;" "assign sh_res = sh_rr;"
m "shift: the overflow is taken in the clock of its sum"  ref "always @(posedge clk) shv_ld <= r_sh & (st == 3'd1);" "always @(posedge clk) shv_ld <= r_sh & (st == 3'd0);"
# ---- CMPM: the read of (Ay)+ as a built-in first word
m "CMPM: its first word is the built-in read"            ref  "wfact[17] = (w[15:12] == 4'hB) & w[8] & (w[7:6] != 2'd3) & (w[5:3] == 3'b001);" "wfact[17] = 1'b0;"
m "CMPM: the read is at the address before the step"     ref  "aw[F_WE]        = 1'b1;
            aw[F_MAR +: 2]  = MAR_A;" "aw[F_WE]        = 1'b1;
            aw[F_MAR +: 2]  = MAR_ALU;"
m "CMPM: the built-in word is not the row's alternative" ref  "& ~anq & ~dbf & ~cmpm;
            ovr" "& ~anq & ~dbf;
            ovr"
[ $miss = 0 ] && echo "mutants: all noticed" || { echo "mutants: SOME NOT NOTICED"; exit 1; }
