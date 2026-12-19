#!/bin/sh
# The FPU by itself against the reference model.  usage: tb/fpu/run.sh [cases] [seed] [source of the unit]
export PATH="$PWD/.venv/bin:/opt/homebrew/bin:$PATH"
N=${1:-200000}; S=${2:-1}; V=${3:-rtl/cr_fpu.v}; B=build/fpu; mkdir -p $B $B/obj
python3 tools/ucode/fpucode.py >/dev/null
{ [ -f $B/vec_${N}_$S.txt ] && [ $B/vec_${N}_$S.txt -nt tb/fpu/gen_vec.py ] && [ $B/vec_${N}_$S.txt -nt tools/fpu/fpu_model.py ]; } || python3 tb/fpu/gen_vec.py $N $S > $B/vec_${N}_$S.txt
verilator --cc --exe --build -j 8 -O3 -Wno-fatal -Wno-WIDTH -Wno-UNUSED -Wno-DECLFILENAME --public-flat-rw -CFLAGS "-O2" -Irtl \
  -GUCODE='"rtl/gen/fpu_ucode.hex"' -GRFINIT='"rtl/gen/fpu_rf.hex"' -GMCODE='"rtl/gen/fpu_macro.hex"' --top-module cr_fpu $V tb/fpu/tb_fpu.cpp --Mdir $B/obj -o ../tb_fpu >$B/build.log 2>&1 || { tail -30 $B/build.log; exit 2; }
$B/tb_fpu $B/vec_${N}_$S.txt clocks
