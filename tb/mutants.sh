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
    pred) # the predictor: the directed program against Musashi with waits 0, 0 to 3 and 0 to 12, the results of the four loads, and the
          # core's own checks (CR_CHECK) in those runs
          verilator --cc --exe --build -j 8 -O3 -Wno-fatal -Wno-WIDTH -Wno-UNUSED -Wno-DECLFILENAME -CFLAGS -O2 +define+CR_CHECK -I$D/rtl -Irtl --top-module cr68020 \
            $D/rtl/cr68020.v tb/tb_core.cpp --Mdir $D/pred -o ../tb_pred >/dev/null 2>&1 || { echo "$1: NOT BUILT"; miss=1; return; }
          [ -f build/directed/pred.musashi ] || make -C tb directed >/dev/null
          why=""
          for w in 0 3 12; do
            TB_CLOCKS=3000000 $D/tb_pred build/directed/pred.bin -x $w > $D/pred.$w 2>&1
            grep -v -e '^#' -e CHECK $D/pred.$w | cmp -s - build/directed/pred.musashi || why="$why, the directed program with waits $w"
            grep -q CHECK $D/pred.$w && why="$why, $(grep -c CHECK $D/pred.$w) of the core's checks there"
          done
          for l in bench_c:499e7298 cc:ef71bac3 copy:1a48806e os:40083972; do
            TB_CLOCKS=3000000 $D/tb_pred build/loads/${l%:*}.bin 2 > $D/load 2>&1
            grep -q "^result d0=${l#*:} " $D/load || why="$why, the result of ${l%:*}"
            grep -q CHECK $D/load && why="$why, the core's checks in ${l%:*}"
          done
          [ -n "$why" ] && echo "$1: noticed by${why#,}" || { echo "$1: NOT NOTICED"; miss=1; };;
    link) # the adapter bench with this core, the run "rom_link": its checker of the reads in ROM space (ADAPTER_SPEC.md 8.1, W-1)
          c=$(make -C tb -n -W $PWD/rtl/cr68020.v $PWD/build/adapter/tb_adapter 2>/dev/null | grep -A1 '^cd .*verilator' | tr -d '\\\n' |
              sed "s| rtl/cr68020.v | $D/rtl/cr68020.v |; s|--Mdir build/adapter/obj -o ../tb_adapter|--Mdir $D/link -o ../tb_link|")
          case "$c" in *"$D/rtl/cr68020.v"*"-o ../tb_link"*) ;; *) echo "$1: NOT BUILT (the bench's build command was not found)"; miss=1; return;; esac
          sh -c "$c" 2>&1 || { echo "$1: NOT BUILT"; miss=1; return; }
          [ -f build/adapter/link.bin ] || make -C tb $PWD/build/adapter/link.bin >/dev/null
          if $D/tb_link build/adapter/link.bin phase=0 rom=link link=1 > $D/link.out 2> $D/link.err
          then echo "$1: NOT NOTICED"; miss=1
          else echo "$1: noticed by the adapter's run rom_link ($(grep -m1 -e CHECK -e 'ROM link' $D/link.err | sed 's/.*]: //' | cut -c1-90))"; fi;;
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
# ---- the branch predictor (docs/ARCH.md sections 22.4 to 22.8): what keeps a guess from changing what is executed
m "predictor: the words behind a jump are not visible before it is passed" pred "wire        fokv = fok & ~jv;" "wire        fokv = fok;"
m "predictor: the head behind a passed jump is not valid before the compare" pred "ird_v <= lv & (~jp | jxo);" "ird_v <= lv;"
m "predictor: the redirect is compared with the guess"    pred "wire        jxo   = rkeep & jeq & ~bbad & ~wst" "wire        jxo   = rkeep & ~bbad & ~wst"
m "predictor: the compare without carries"                pred "wire [31:0] jkw   = (jka & opbx) | ((jka | opbx) & ~jkk);" "wire [31:0] jkw   = (jka & opbx) | ((jka | opbx) & jkk);"
m "predictor: an instruction that ends without a redirect is a wrong guess" pred "wire        pfl_t1 = jp & ~jc & endq;" "wire        pfl_t1 = 1'b0;"
m "predictor: an instruction longer than the guess says is a wrong guess" pred "wire        pfl_t2 = jp & ~jc & opi & ~kill & (need[0] | need[1]);" "wire        pfl_t2 = 1'b0;"
m "predictor: the word behind the jump asked for before the pass is a wrong guess" pred "wire        pfl_t3 = p1 & ((opi & ~kill & need[1]) | (av & idle & pdv & pd[12] & ~rv[1]));" "wire        pfl_t3 = 1'b0;"
m "predictor: a bus error at a guessed target is not the stream's" pred "if (facc & i_berr & ~((PRED != 0) & (jv | jp))) fbad <= 1'b1;" "if (facc & i_berr) fbad <= 1'b1;"
m "predictor: the jump's last word is in IRD, not four places on" pred "wire        p1 = (PRED != 0) & jv & ird_v & jh;" "wire        p1 = (PRED != 0) & jv & ird_v & (jr == 2'd0);"
m "predictor: the long word's second word behind the jump is dropped" pred "wire        k2   = hpre & ~pe_end;" "wire        k2   = 1'b0;"
m "predictor: the index register of the head behind a jump" pred "wire [3:0]  qx_n = (PRED && jp) ? qw1[15:12] : qw0[15:12];" "wire [3:0]  qx_n = qw0[15:12];"
m "predictor: the early dispatch waits for the head in IRD" pred "| (jxo & rv[0] & ibh);" "| (jxo & rv[0]);"
m "predictor: the return address behind a guessed call"   pred "if (rkeep) begin aej <= r0[0] & ~exf; rpc <= spc; spc <= r0[31:1]; pc0 <= r0[0]; end" "if (rkeep) begin aej <= r0[0] & ~exf; spc <= r0[31:1]; pc0 <= r0[0]; end"
m "predictor: the head stays in its slot behind a passed jump" pred "rvnext(rv & {3'b111, ird_v | (jp & ~jxo)}, 2'd0, frel);" "rvnext(rv & {3'b111, ird_v}, 2'd0, frel);"
m "predictor: a store in front of a guessed jump ends the guess" pred "wire        wlive = d_req & d_we;" "wire        wlive = 1'b0;"
m "predictor: the RESET instruction ends the guess"       pred "& (reset_out | (sr_s ^ srs_q))));" "& (sr_s ^ srs_q)));"
m "predictor: a change of mode ends the guess"            pred "& (reset_out | (sr_s ^ srs_q))));" "& reset_out));"
m "predictor: the fetch on its way when a store ends a guess is not taken" pred "fdrop <= (PRED != 0) & (wst | wnow) & freq & ~fraw & ~qtg[0];" "fdrop <= 1'b0;"
# (Not here: dropping "& ~wnow" or "& ~exf" from jxo.  Tried at waits 0 to 15: not noticed.  "wst" is one clock behind
# "wnow"; for "~wnow" to decide, a write would have to appear on the port in the very clock of the redirect, and the
# write of the instruction in front appears a clock before that at the latest, a call's own push after it.  Exception
# processing writes its stack frame, and changes the mode if it comes from user mode, before it redirects: the guess
# is void by then.  Both terms say what is meant and stay.)
# (Not here: dropping "& ~dh & ~(hpre & jv & fok)" from the fetch request.  Tried: not noticed, and a probe says why.
# The second term differs from the rest in the one clock in which a hit arrives behind a recorded jump (146 times in
# the directed program); without it the request stays up for one clock more and is withdrawn unanswered, because the
# pair it would fill is the one that has just been filled (the hidden words' bits stop it from then on, which is also
# why "~dh" never decides).  A withdrawn request is what every redirect does too; the terms stay, so that the memory
# system is not asked for a long word nobody takes.)
m "predictor: the hidden words keep their slots"          pred "& ~bbad & ~bv[nrelb] & ~bv[nrelb + 2'd1] & ~dh & ~(hpre & jv & fok);" "& ~bbad & ~dh & ~(hpre & jv & fok);"
# ---- the predictor's ranges without guesses (the adapter names the ROM space)
m "predictor: a jump into a named range does not train the table" link "wire        trw = trw_r & ~pxc(spc[31:16]);" "wire        trw = trw_r;"
m "predictor: a return address in a named range is not used"       link "rstk[rsp + 2'd1] <= {pxc(rpc[31:16]), rpc};" "rstk[rsp + 2'd1] <= {1'b0, rpc};"
m "predictor: a long word fetched from a named range finds no entry" link "& rstk_t[31]) & ~pxc(fpc[31:16]);" "& rstk_t[31]);"
# ---- the timing round of 20 December 2026: the stream's copy of the stall logic (`sgo_s`) is in the build without the
# FPU too ("pred": the directed program and the four loads with the core's own checks, which compare `sgo_s` with `sgo`)
m "timing round: the stream's copy of the divider's busy flag" pred "always @(posedge clk) un_bsy_s <= dv_busy_nx;" "always @(posedge clk) un_bsy_s <= 1'b0;"
m "timing round: the stream's copy of the multiplier's busy flag" pred "always @(posedge clk) busy_rs <= ~rst & (start_mul | start_sh | ((st != 3'd0) & (st != 3'd1) & ~sh_pen));" "always @(posedge clk) busy_rs <= ~rst & (start_mul | start_sh);"
m "timing round: the stream's copy of the word's needs"   pred '`ST(need_s <= fneed(xq);)' "\`ST(need_s <= 6'd0;)"
[ $miss = 0 ] && echo "mutants: all noticed" || { echo "mutants: SOME NOT NOTICED"; exit 1; }
