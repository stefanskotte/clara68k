#!/bin/bash
# The FPU against what a real MC68882 answered (tests/fpu/chip/, the probe run of 18 December 2026).
# Part 1: every case that is one FPU command, on the unit (tb/fpu/chip.py).  Part 2: a program on the core with the FPU (tb/fpu/chip_core.py).
# usage: tb/fpu/chip.sh [core source] [unit source]      exit code 0 only if nothing fails
cd "$(dirname "$0")/../.."; export PATH="$PWD/.venv/bin:/opt/homebrew/bin:$PATH"
C=${1:-rtl/cr68020.v}; U=${2:-rtl/cr_fpu.v}; B=build/fpucore; D=tests/fpu/chip; mkdir -p $B/obj build/fpu
tb/fpu/run.sh 100 1 $U > build/fpu/chip_build.log 2>&1 || { tail -5 build/fpu/chip_build.log; exit 2; }
python3 tb/fpu/chip.py $D/unit.vec build/fpu/tb_fpu; bad=$?
verilator --cc --exe --build -j 8 -O3 -Wno-fatal -Wno-WIDTH -Wno-UNUSED -Wno-DECLFILENAME -CFLAGS -O2 +define+CR_CHECK +define+CR68020_FPU -Irtl \
  --top-module cr68020 $C $U tb/tb_core.cpp --Mdir $B/obj -o ../tb_core >$B/build.log 2>&1 || { tail -30 $B/build.log; exit 2; }
echo 'ENTRY(run) SECTIONS { . = 0x08010000; .text : { *(.text) } .data : { *(.data) } . = 0x08038000; .fault : { *(.fault) } }' > $B/f.ld
t=$B/chip
python3 tb/fpu/chip_core.py $D $t && m68k-elf-as -m68020 -m68882 $t.s -o $t.o && m68k-elf-ld --no-warn-rwx-segments -T $B/f.ld $t.o -o $t.elf \
  && m68k-elf-objcopy -O binary $t.elf $t.bin || { echo "$t: not built"; exit 2; }
echo; echo "The core with the FPU against the chip (each line: what the chip did, the probe's case first):"
for w in 0 3; do
  $B/tb_core $t.bin -x $w > $t.log$w 2>&1
  grep -E '^[0-9a-f]{3,4}: ' $t.log$w | cut -d' ' -f2 > $t.got$w
  n=$(wc -l < $t.exp); g=$(wc -l < $t.got$w)
  f=$(paste -d' ' $t.got$w $t.exp | awk '$1 != $2 {n++; print "  FAIL (waits '$w'): got " $1 ", the chip " $2 ": " substr($0, index($0, $3))} END {exit n > 0}') || bad=1
  [ -n "$f" ] && echo "$f"
  [ "$n" = "$g" ] || { echo "  waits $w: the log has $g values, $n expected (the lines above are out of step from the first one that is missing)"; grep -m1 -E 'FAIL|outside|CHECK' $t.log$w; bad=1; }
  echo "core against the chip, waits $w: $n values, $(paste -d' ' $t.got$w $t.exp | awk '$1 != $2' | wc -l | tr -d ' ') differ"
done
exit $bad
