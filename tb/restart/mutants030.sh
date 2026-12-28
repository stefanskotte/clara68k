#!/bin/sh
# tb/restart/mutants030.sh: the record of sessions S6 and S7 (docs/MMU_SPEC.md sections 9 and 10), broken on purpose,
# one fault at a time, in a copy of rtl/cr68020.v under build/.  Each copy is built as the restart sweep's 68030
# bench and the sweep is run (its first step only): the results must differ from tb/restart/expect030.txt.
# From the repository root, after `RT_CPU=030 sh tb/restart/run.sh`.  About 3 minutes for each copy.
#   sh tb/restart/mutants030.sh            all of them
#   sh tb/restart/mutants030.sh NAME ...   those named
set -e
cd "$(dirname "$0")/../.."
export PATH="$HOME/Devel/cleanroom-68020/.venv/bin:/opt/homebrew/bin:$PATH"
M=build/restart030m
mkdir -p $M
python3 - "$M" "$@" <<'EOF'
import sys, os
M, want = sys.argv[1], sys.argv[2:]
src = open('rtl/cr68020.v').read()
# name, the text as it is (it must be there exactly once), the broken text, what is broken
L = [
 ('rc_never',   "rc_q <= ~hcq;", "rc_q <= 1'b0;", 'RC is never set: a word the queue did not hold is taken from the frame'),
 ('rb_never',   "rb_q <= ~(hcq & rv[1]);", "rb_q <= 1'b0;", 'RB is never set'),
 ('fb_never',   "fb_q <= fbad & ~(hcq & rv[1]) & (hcq | ~spc[1]);", "fb_q <= 1'b0;", 'FB is never set: a handler that completes fetches does not see stage B'),
 ('berr_seen',  "| i_flt) & ~rp_on;", "| i_flt);", 'the bus error of a fetch that the record answers is taken'),
 ('bfm_kept',   "if (redir & rte_v) bfm <= 1'b0;", "if (1'b0) bfm <= 1'b0;", 'a fetch fault at the target of RTE is a double fault again'),
 ('no_align',   "wire [3:0]  wtk    = ld_disp ? wix + {3'd0, wix[0] ^ spc[1]} : wix;", "wire [3:0]  wtk    = wix;", "an instruction's first word is not put at a place of its address's kind"),
 ('img_wrong',  "s_b <= rl ? din[15:0]  : qw0;", "s_b <= rl ? din[15:0]  : ird;", "stage B's image is stage C's word"),
 ('no_half',    "wire        rhalf = rp_on & ~fskip & (rn == 4'd1);", "wire        rhalf = 1'b0;", 'a record that ends with the first word of a long word gives the second word too'),
 ('rn_long',    "rn <= (rmd ? 4'd0 : nwl) + (rrc ? 4'd0 : rrb ? 4'd1 : 4'd2);", "rn <= (rmd ? 4'd0 : nwl) + 4'd2;", 'RC and RB of the frame are not looked at: both images are always used'),
 ('nw_zero',    "wire [3:0]  nwf = (fmid & ~f_ae) ? nw : 4'd0;", "wire [3:0]  nwf = 4'd0;", "the version word says the instruction has taken no word"),
 ('rm_rerun',   "rm0 <= din[7] & din[6] & ~din[8];", "rm0 <= 1'b0;", 'a read-modify-write cycle marked as done is run again (C-4)'),
 ('no_replay',  "rp_on <= redir & rp_arm & (rn != 4'd0) & (qtg[1] == wix[0]);", "rp_on <= 1'b0;", 'RTE answers no fetch from the record'),
 ('fq_skip',    "fq <= ((fq == 4'd0) & ~`FLONG) ? 4'd13 : fq + 4'd1;", "fq <= ((fq == 4'd0) & ~`FLONG) ? 4'd13 : (fq == 4'd6) ? 4'd8 : fq + 4'd1;", "one long word of the record's stream is left out of the frame"),
 # session S7: the record's other half (docs/MMU_SPEC.md sections 10.3 to 10.6)
 ('rep_never',  "assign      rep    = r_on & ~exf & (rleft != 6'd0);", "assign      rep    = 1'b0;", 'no access is answered from the record: every access is made again'),
 ('wr_again',   "`define NREQ if (!rep)", "`define NREQ", 'a write that is in the record is made again'),
 ('val_first',  "rvq <= rval[(bfm & ~rte_v) ? vix : nv];", "rvq <= rval[(bfm & ~rte_v) ? vix : 3'd0];", "every read that is answered from the record gets the record's first value"),
 ('dib_lost',   "| (bf_dib & rap);", "| (1'b0 & bf_dib & rap);", 'the value a handler puts into the data input buffer does not become a value of the record'),
 ('dib_over',   "(bf_rng & fqv & ~(rap & (vix == nv)))", "(bf_rng & fqv)", "the frame's unused value overwrites the one from the data input buffer"),
 ('na_all',     "6'd0 : din[31:26] - {5'd0, rrd};", "6'd0 : din[31:26];", 'a read that the handler wants made again is answered from the record'),
 ('rec_always', "wire        rec_f  = rec_ok & fmid;", "wire        rec_f  = 1'b1;", "a fault between two instructions carries the counts of the instruction before"),
 ('lst_base',   "larm <= din[22] & ~rrm;", "larm <= 1'b0;", 'a register list that is run again starts from its base register and its whole mask'),
 ('lst_count',  "if (mmn & lmode) begin na <= {4'd0, lb}; nv <= {1'b0, lb}; lin <= 1'b1; end", "if (mmn & lmode) lin <= 1'b1;", "a register list's accesses are all counted: the record overflows"),
 ('tp_lost',    "tpf <= evx & evt_tr; end", "tpf <= 1'b0; end", "a fault of a traced instruction's last write loses the trace exception"),
 # (S8, O-204) the fetch request's prepared values: the check in simulation stops the bench, so the results end early
 # (two more, fq_hold and fq_pend, are states the sweep does not reach: tb/mmu30/mutants_s8.sh has them)
 ('fq_next',    "(* keep *) wire fq_n = fq_c & fq_f0;", "(* keep *) wire fq_n = fq_c & fq_f1;", "without an answer the fetch request looks at the other pair's slots"),
 ('fq_half',    "wire       fq_kk = fq_c & (rhalf ? fq_f0 : fq_f1) & ~(hpre & jv);", "wire       fq_kk = fq_c & fq_f1 & ~(hpre & jv);", "a record that ends with a long word's first word does not ask for the same long word again"),
 ('fq_err',     "(rp_on ? fq_kk : (fq_c & fq_f0 & spx))", "(rp_on ? fq_kk : (fq_c & fq_f0))", "the fetch request stays up behind an answer with a bus error"),
 # (session X1) the hold of interrupts behind RTE of a bus fault frame: noticed by the sweep's run -q only (names q_*)
 ('q_first',    "& ~(redir & r0[0]) & ~rhold;", "& ~(redir & r0[0]);", 'an interrupt that is pending when RTE of a bus fault frame ends is taken before the instruction: what the frame said is dropped (the fault a board showed with MuForce)'),
 ('q_never',    "(bf_ssw | (rhold & ~ld_disp & ~flt_r & ~evt_take))", "(bf_ssw | rhold)", 'the hold of interrupts behind RTE of a bus fault frame never ends'),
 ('fq_rep',     "(rp_on ? fq_kk : (fq_c & fq_f0 & spx))", "(fq_c & fq_f0 & spx)", "an answer the record replaces counts as a bus error when the port says so"),
]
for name, a, b, why in L:
    if want and name not in want: continue
    assert src.count(a) == 1, (name, src.count(a))
    d = os.path.join(M, name); os.makedirs(os.path.join(d, 'rtl'), exist_ok=True)
    open(os.path.join(d, 'rtl', 'cr68020.v'), 'w').write(src.replace(a, b))
    open(os.path.join(d, 'why.txt'), 'w').write(why + '\n')
open(os.path.join(M, 'list.txt'), 'w').write(''.join(n + '\n' for n, a, b, w in L if not want or n in want))
EOF
bad=0; n=0
for m in $(cat $M/list.txt); do
  n=$((n + 1))
  nice verilator --cc --exe --build -O2 -Wno-fatal -Wno-WIDTH -Wno-UNUSED -Wno-DECLFILENAME -Irtl --top-module cr68020 \
    +define+CR68020_FPU +define+CR68030 +define+CR68030_STUB -CFLAGS "-O2 -DCPU030" $M/$m/rtl/cr68020.v rtl/cr_fpu.v rtl/cr_mmu_stub.v \
    tb/restart/tb_restart.cpp --Mdir $M/$m/obj -o ../tb_restart > $M/$m/verilator.log 2>&1 || { echo "FAIL  $m: no build"; bad=1; continue; }
  case $m in q_*)   # judged as run.sh judges the run -q: the verdicts, no interrupt before the instruction, none lost
    nice $M/$m/tb_restart build/restart030/rt.bin build/restart030/cases.txt -q > $M/$m/out.txt 2>/dev/null || true
    python3 tb/restart/report.py $M/$m/out.txt build/restart030/cases.txt $M/$m/results.txt > $M/$m/tables.txt 2>/dev/null || true
    sed -E 's#/[A-Z0-9]+##g' tb/restart/expect030.txt > $M/$m/e_v.txt; sed -E 's#/[A-Z0-9]+##g' $M/$m/results.txt > $M/$m/r_v.txt
    if diff -q $M/$m/e_v.txt $M/$m/r_v.txt > /dev/null 2>&1 && tail -1 $M/$m/out.txt | grep -q ' taken, 0 of them (trace off) before an instruction had begun behind that RTE, 0 asked for and not taken'; then echo "FAIL  $m: not noticed ($(cat $M/$m/why.txt))"; bad=1
    else echo "noticed  $m: $(diff $M/$m/e_v.txt $M/$m/r_v.txt | grep -c '^>') lines of verdicts differ; $(tail -1 $M/$m/out.txt | cut -c3-) ($(cat $M/$m/why.txt))"; fi
    continue;;
  esac
  nice $M/$m/tb_restart build/restart030/rt.bin build/restart030/cases.txt > $M/$m/out.txt 2>/dev/null || true
  python3 tb/restart/report.py $M/$m/out.txt build/restart030/cases.txt $M/$m/results.txt > $M/$m/tables.txt 2>/dev/null || true
  if diff -q tb/restart/expect030.txt $M/$m/results.txt > /dev/null 2>&1; then echo "FAIL  $m: not noticed ($(cat $M/$m/why.txt))"; bad=1
  else echo "noticed  $m: $(diff tb/restart/expect030.txt $M/$m/results.txt | grep -c '^>') lines differ ($(cat $M/$m/why.txt))"; fi
done
[ $bad = 0 ] && echo "restart, 68030: all $n must-fail builds of the record were noticed" || { echo "restart, 68030: FAIL"; exit 1; }
