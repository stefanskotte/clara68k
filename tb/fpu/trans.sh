#!/bin/bash
# The transcendental functions of the FPU against the reference model.  usage: tb/fpu/trans.sh [cases a function] [seed] [source of the unit]
# EDGES=1: the arguments stand at the programs' own borders (fpmacro.py, edges()).
# Needs mpmath (PYM: a Python that has it; default build/mpv, made by `python3 -m venv build/mpv && build/mpv/bin/pip install mpmath`).
cd "$(dirname "$0")/../.."; N=${1:-2000}; S=${2:-1}; B=build/fpu; mkdir -p $B; P=${PYM:-build/mpv/bin/python}
for c in 02 06 08 09 0a 0c 0d 0e 0f 10 11 12 14 15 16 19 1c 1d 30; do
  f=$B/tr_${c}_${N}_$S${EDGES:+e}.txt; { [ -s $f ] && [ $f -nt tb/fpu/gen_trans.py ] && [ $f -nt tools/fpu/fpu_model.py ] && [ $f -nt tools/ucode/fpmacro.py ]; } || echo "$c $f"
done | xargs -P 10 -L 1 sh -c "$P tb/fpu/gen_trans.py $N $S \$0 > \$1.t && mv \$1.t \$1"
cat $B/tr_??_${N}_$S${EDGES:+e}.txt > $B/vec_0_tr.txt; touch $B/vec_0_tr.txt
tb/fpu/run.sh 0 tr $3
