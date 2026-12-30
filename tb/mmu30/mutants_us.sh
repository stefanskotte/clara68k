#!/bin/sh
# tb/mmu30/mutants_us.sh: can tb/mmu30/us.s fail?  (session S9e; question O-272.)  From the repository root, after
# `sh tb/mmu30/build.sh` (it builds build/p30/us/us.bin):
#
#   sh tb/mmu30/mutants_us.sh [NAME ...]        USJ=n   copies at a time (default 2)
#
# Each copy is rtl/ with one rule broken that keeps a fetch of one state out of the other, built as the bench of
# core and block (tb_p30), and run with us.s at waits 0, 0 to 1 and 0 to 3.  A copy must fail at least one of the
# three runs: with the program's failure code, with a check in simulation that stops the run, or by not ending.
# A copy that passes all three is an error.
#
# the core (rtl/cr68020.v)
#   core_super_late16  the supervisor bit reaches the instruction port sixteen clocks late: the first requests
#                      after a change are made in the old state, and stand long enough to be answered
#   core_farm_kept     a redirect does not forget the request that stood before it: the answer of the next clock,
#                      which is the old request's, is taken for the new one (the rule O-272 names)
#   core_guess_super   a change of the supervisor bit does not end the branch predictor's guesses: the words
#                      fetched ahead in the old state are used when the guess of MOVE to SR's own refill is right
# the block (rtl/mmu/cr_mmu.v)
#   blk_same_no_super  "the same fetch" leaves out the supervisor bit: a fetch goes on with the old state's
#                      translation (tb/mmu/mutants.py has it as x_i_same_super for the unit bench)
#   blk_entry_no_super the place and the tag of a program entry leave out the supervisor bit: a fetch finds the
#                      other state's entry of its page
#   blk_sre_off        SRE is ignored: every search uses CRP
#
# Three copies are NOT noticed, and are not in the list (they can be asked for by name, and then the script fails):
#   core_super_late    the bit reaches the port ONE clock late.  The core writes SR at least two clocks before the
#                      redirect that follows (MOVE to SR: the write, then the refill's micro-word; RTE and
#                      exception processing: more), so a bit that is one clock late is right again when the first
#                      request after the redirect is made, and what is fetched in between is thrown away by that
#                      redirect.
#   core_super_late3   THREE clocks late.  The first request after the redirect is then made in the old state, but
#                      the block needs three clocks before it brings a request to the bus, and it starts again when
#                      the bit changes ("the same fetch" has the bit in it: blk_same_no_super), so no answer of the
#                      old state's translation can come while the bit is wrong.  The bench of core and block has no
#                      cache that could answer sooner.  (In the whole design the requests of just these clocks are
#                      what set the instruction cache's marks: O-280, repaired in session S9f; tb/mmu30/us_whole.sh has
#                      this copy on the whole design, where it must fail.)
#   core_super_late6   SIX clocks late: the same.  The redirect's first request comes three clocks after the write
#                      of SR and the block's request four clocks after that, in the clock in which the late bit
#                      turns; the block starts again.
# (T2, revision 11) the core_super_late copies delay the core's second output i_usr as well: the block and the
# adapter take the supervisor bit from it (docs/MMU_SPEC.md 12.8).
set -e
export PATH="$HOME/Devel/cleanroom-68020/.venv/bin:/opt/homebrew/bin:$PATH"
[ -f build/p30/us/us.bin ] || { echo "no build/p30/us/us.bin: sh tb/mmu30/build.sh first"; exit 2; }
ALL="core_super_late16 core_farm_kept core_guess_super blk_same_no_super blk_entry_no_super blk_sre_off"
[ $# -gt 0 ] && ALL="$*"
mkdir -p build/mut_us
one() {
  m=$1; D=build/mut_us/$m
  rm -rf $D; mkdir -p $D; cp -R rtl $D/rtl
  python3 - $m $D <<'EOF' || { echo "ERROR $m: text not found"; return 1; }
import sys
m, d = sys.argv[1], sys.argv[2]
B, C = 'rtl/mmu/cr_mmu.v', 'rtl/cr68020.v'
M = {
 'core_super_late':    [(C, "assign i_super = sr_s;", "reg sr_s_late; always @(posedge clk) sr_s_late <= sr_s; assign i_super = sr_s_late;"), (C, "assign i_usr = sr_u;", "assign i_usr = ~i_super;")],
 'core_super_late16':  [(C, "assign i_super = sr_s;", "reg [15:0] sr_s_late; always @(posedge clk) sr_s_late <= {sr_s_late[14:0], sr_s}; assign i_super = sr_s_late[15];"), (C, "assign i_usr = sr_u;", "assign i_usr = ~i_super;")],
 'core_super_late6':   [(C, "assign i_super = sr_s;", "reg [5:0] sr_s_late; always @(posedge clk) sr_s_late <= {sr_s_late[4:0], sr_s}; assign i_super = sr_s_late[5];"), (C, "assign i_usr = sr_u;", "assign i_usr = ~i_super;")],
 'core_super_late3':   [(C, "assign i_super = sr_s;", "reg [2:0] sr_s_late; always @(posedge clk) sr_s_late <= {sr_s_late[1:0], sr_s}; assign i_super = sr_s_late[2];"), (C, "assign i_usr = sr_u;", "assign i_usr = ~i_super;")],
 'core_farm_kept':     [(C, "rv <= 4'd0; ird_v <= 1'b0; freq <= ~qtg[0]; farm <= 1'b0; fen <= ~qtg[0];",
                            "rv <= 4'd0; ird_v <= 1'b0; freq <= ~qtg[0]; farm <= freq & ~fraw; fen <= ~qtg[0];")],
 'core_guess_super':   [(C, "((jv | jp) & (reset_out | (sr_s ^ srs_q)))", "((jv | jp) & reset_out)")],
 'blk_same_no_super':  [(B, "wire        i_same  = ci_req && ci_addr == il_addr && ci_super == il_super;",
                            "wire        i_same  = ci_req && ci_addr == il_addr;")],
 'blk_entry_no_super': [(B, "tlb_ix = tlb_ix ^ {fc[2], fc[0], 7'd0};", "tlb_ix = tlb_ix ^ {1'b0, fc[0], 7'd0};"),
                        (B, "q_fc == {il_super, 2'b10};", "q_fc[1:0] == 2'b10;")],
 'blk_sre_off':        [(B, "(tc[25] && wfc[2]) ? srp : crp", "crp")],
}
for f, a, b in M[m]:
    p = d + '/' + f; s = open(p).read()
    if s.count(a) != 1: sys.exit(1)
    open(p, 'w').write(s.replace(a, b))
EOF
  P30_DIR=$D P30_SRC="$D/rtl/mmu/cr68030.v $D/rtl/mmu/cr030_mmu.v $D/rtl/mmu/cr_mmu.v $D/rtl/cr68020.v" sh tb/mmu30/build.sh \
    > $D/build30.log 2>&1 || { echo "ERROR $m: the bench does not build"; return 1; }
  seen=""
  for w in 0 1 3; do
    $D/tb_p30 build/p30/us/us.bin -o $D/out -c 150000000 -w $w -s $((w + 7)) > $D/run$w.log 2>&1 || true
    r=$(tail -1 $D/run$w.log)
    case "$r" in *"ended, status 00000000"*) ;;
      *) c=$(grep -h -m1 'CHECK\|cr68020:\|cr_mmu:' $D/run$w.log | cut -c1-70 || true)
         seen="$seen [waits 0 to $w: $(echo "$r" | sed 's/;.*//; s/tb_p30: //' | cut -c1-60)${c:+; $c}]" ;;
    esac
  done
  if [ -z "$seen" ]; then echo "SURVIVES $m"; return 1; fi
  echo "noticed  $m:$seen"
}
if [ -n "$US_ONE" ]; then one $US_ONE; exit $?; fi
: > build/mut_us/results.txt
for m in $ALL; do echo $m; done | US_ONE= xargs -P ${USJ:-2} -I{} sh -c 'US_ONE={} sh tb/mmu30/mutants_us.sh || true' >> build/mut_us/results.txt
cat build/mut_us/results.txt
n=$(grep -c '^noticed' build/mut_us/results.txt || true); t=$(echo $ALL | wc -w | tr -d ' ')
echo "us.s: $n of $t mutants noticed"
[ "$n" = "$t" ]
