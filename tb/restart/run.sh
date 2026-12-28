#!/bin/sh
# tb/restart/run.sh: the restart sweep (README.md in this directory).  Run from anywhere; about two minutes.
#   1. every form, every injection point, both handlers, trace off and on: the results must equal expect.txt
#   2. the same with two broken handlers: each must be noticed (must-fail runs)
# `run.sh keep` writes the results of step 1 to expect.txt instead of comparing.
set -e
cd "$(dirname "$0")/../.."
# RT_CPU=030: the sweep on the core as a 68030; its expectation is expect030.txt (docs/MMU_SPEC.md section 16, S6)
B=build/restart${RT_CPU:+$RT_CPU}
E=tb/restart/expect${RT_CPU:+$RT_CPU}.txt
sh tb/restart/build.sh
$B/tb_restart $B/rt.bin $B/cases.txt -h 2 > $B/out_h2.txt &
$B/tb_restart $B/rt.bin $B/cases.txt -h 3 > $B/out_h3.txt &
$B/tb_restart $B/rt.bin $B/cases.txt > $B/out.txt
wait
python3 tb/restart/report.py $B/out.txt $B/cases.txt $B/results.txt > $B/tables.txt
python3 tb/restart/report.py $B/out_h2.txt $B/cases.txt $B/results_h2.txt > $B/tables_h2.txt
python3 tb/restart/report.py $B/out_h3.txt $B/cases.txt $B/results_h3.txt > $B/tables_h3.txt
sed -n 1,13p $B/tables.txt
tail -1 $B/out.txt
if [ "$1" = keep ]; then cp $B/results.txt $E; echo "restart: expect.txt written"; exit 0; fi
if ! diff $E $B/results.txt > $B/diff.txt; then
  echo "restart: FAIL, the results differ from $E ($(grep -c '^>' $B/diff.txt) lines; $B/diff.txt)"; exit 1
fi
# the must-fail runs.  A repair handler that says "done" for a write it did not do: more wrong ends under "repair".
# A completing handler that supplies a wrong value: more wrong ends under "complete".
wrong() { grep "^P" $1 | grep " t0 $2 [dbp]" | grep -c " WRONG" || true; }
w0=$(wrong $B/out.txt rep); w2=$(wrong $B/out_h2.txt rep); c0=$(wrong $B/out.txt cmp); c3=$(wrong $B/out_h3.txt cmp)
echo "restart: must-fail: a handler that drops writes, $w2 wrong ends (the right handler: $w0); a handler that gives a wrong value, $c3 (the right one: $c0)"
[ "$w2" -gt $((w0 + 100)) ] && [ "$c3" -gt $((c0 + 100)) ] || { echo "restart: FAIL, a broken handler was not noticed"; exit 1; }
# (session X1) the 68030 only: the whole sweep again with a level 7 interrupt asked for while every RTE of the bus
# error handler runs (tb_restart -q), so that it is pending when RTE ends.  The verdict of every point must be the
# one of expect030.txt (the numbers of frames may differ: an interrupt empties the queue, and words that a handler
# had completed are fetched and fault again), no interrupt may be taken between such an RTE and the instruction it
# returns to, and every interrupt asked for must be taken.  The 68020 build is not asked: there an interrupt at
# that place still drops the one read the core can take from a frame (docs/ARCH.md section 15; O-471).
if [ "$RT_CPU" = 030 ]; then
  $B/tb_restart $B/rt.bin $B/cases.txt -q > $B/out_q.txt
  python3 tb/restart/report.py $B/out_q.txt $B/cases.txt $B/results_q.txt > $B/tables_q.txt
  tail -1 $B/out_q.txt
  sed -E 's#/[A-Z0-9]+##g' $E > $B/expect_v.txt; sed -E 's#/[A-Z0-9]+##g' $B/results_q.txt > $B/results_qv.txt
  diff $B/expect_v.txt $B/results_qv.txt > $B/diff_q.txt || { echo "restart: FAIL, with an interrupt at the handler's RTE $(grep -c '^>' $B/diff_q.txt) lines of verdicts differ from $E ($B/diff_q.txt)"; exit 1; }
  tail -1 $B/out_q.txt | grep -q ' taken, 0 of them (trace off) before an instruction had begun behind that RTE, 0 asked for and not taken' || { echo "restart: FAIL, an interrupt was taken between RTE of a bus fault frame and its instruction, or one was lost"; exit 1; }
  [ "$(tail -1 $B/out_q.txt | sed -e 's/^# -q: \([0-9]*\) .*/\1/')" -gt 5000 ] || { echo "restart: FAIL, the run -q took too few interrupts to say anything"; exit 1; }
  echo "restart: with an interrupt pending at every RTE of the bus error handler the verdicts are the same ($(diff $E $B/results_q.txt | grep -c '^>') lines differ in a number of frames)"
fi
echo "restart: the results equal $E ($(wc -l < $E | tr -d ' ') lines)"
