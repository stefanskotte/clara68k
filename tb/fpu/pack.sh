#!/bin/bash
# Packed decimal: the FPU by itself against the reference model (T-8).  usage: tb/fpu/pack.sh [cases] [seed] [source of the unit]
cd "$(dirname "$0")/../.."; N=${1:-20000}; S=${2:-1}; B=build/fpu; mkdir -p $B
${PYM:-build/mpv/bin/python} tb/fpu/gen_pack.py $N $S > $B/vec_0_pk.txt       # (needs mpmath, as trans.sh does: functions of packed numbers are among the cases)
tb/fpu/run.sh 0 pk $3
