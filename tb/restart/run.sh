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
echo "restart: the results equal $E ($(wc -l < $E | tr -d ' ') lines)"
