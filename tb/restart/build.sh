#!/bin/sh
# tb/restart/build.sh: the image of all forms and the bench, into build/restart.  Run from the repository root.
set -e
export PATH="$HOME/Devel/cleanroom-68020/.venv/bin:/opt/homebrew/bin:$PATH"
B=build/restart
mkdir -p $B
python3 tools/ucode/ucode.py >/dev/null
python3 tb/restart/gen.py $B >/dev/null
m68k-elf-as -m68020 -m68882 tb/restart/rt.s -o $B/rt.o
m68k-elf-as -m68020 -m68882 $B/cases.s -o $B/cases.o
m68k-elf-ld -T tb/restart/rt.ld -e _start $B/rt.o $B/cases.o -o $B/rt.elf
m68k-elf-objcopy -O binary $B/rt.elf $B/rt.bin
if [ ! -x $B/tb_restart ] || [ tb/restart/tb_restart.cpp -nt $B/tb_restart ] || [ rtl/cr68020.v -nt $B/tb_restart ] || [ rtl/cr_fpu.v -nt $B/tb_restart ]; then
  verilator --cc --exe --build -O2 -Wno-fatal -Wno-WIDTH -Wno-UNUSED -Wno-DECLFILENAME -Irtl --top-module cr68020 \
    +define+CR68020_FPU rtl/cr68020.v rtl/cr_fpu.v tb/restart/tb_restart.cpp --Mdir $B/obj -o ../tb_restart >$B/verilator.log 2>&1 \
    || { tail -20 $B/verilator.log; exit 1; }
fi
