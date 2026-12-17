#!/bin/bash
# T-14: every command word with every class of addressing mode, and the 512 first words, on the core with the FPU (tb/fpu/decode.py).
# usage: tb/fpu/decode.sh [core source] [unit source]     (J: how many at a time)
cd "$(dirname "$0")/../.."; export PATH="$PWD/.venv/bin:/opt/homebrew/bin:$PATH"; B=build/fpudec; mkdir -p $B/obj
verilator --cc --exe --build -j 8 -O3 -Wno-fatal -Wno-WIDTH -Wno-UNUSED -Wno-DECLFILENAME -CFLAGS -O2 +define+CR_CHECK +define+CR68020_FPU -Irtl \
  --top-module cr68020 ${1:-rtl/cr68020.v} ${2:-rtl/cr_fpu.v} tb/tb_core.cpp --Mdir $B/obj -o ../tb_core >$B/build.log 2>&1 || { tail -30 $B/build.log; exit 2; }
python3 tb/fpu/decode.py table || exit 2
one() {   # kind EA class
  t=$B/$1_$2_$3
  python3 tb/fpu/decode.py $1 $2 $3 $t && m68k-elf-as -m68020 -m68882 $t.s -o $t.o && m68k-elf-ld --no-warn-rwx-segments -Ttext 0x08010000 -e run $t.o -o $t.elf && m68k-elf-objcopy -O binary $t.elf $t.bin || { echo "$1 EA \$$2 class $3: NOT BUILT"; return; }
  TB_LOW=1 TB_CLOCKS=200000000 $B/tb_core $t.bin -x 0 > $t.log 2>&1
  grep -qE 'FAIL|outside|CHECK' $t.log && { echo "$1 EA \$$2 class $3: $(grep -m1 -E 'FAIL|outside|CHECK' $t.log) WRONG"; return; }
  grep -E '^[0-9a-f]{3,4}: ' $t.log | cut -d' ' -f2 | cmp -s - $t.exp && echo "$1 EA \$$2 class $3: right" || echo "$1 EA \$$2 class $3: $(grep -E '^[0-9a-f]{3,4}: ' $t.log | paste -d' ' - $t.exp | awk '$2 != $3' | head -1) WRONG"
}
export -f one; export B
{ echo first 0 0; for e in 00 08 10 18 20 28 30 38 39 3a 3b 3c 3d; do for c in 0 1 2 3 4 5 6 7; do echo cmd $e $c; done; done; } | xargs -P ${J:-6} -L 1 bash -c 'one $0 $1 $2' > $B/all.txt
n=$(grep -c ': right$' $B/all.txt); grep -v ': right$' $B/all.txt | sort | head -20
echo "decode: $n of 105 runs right (851,968 pairs of EA and command word, 512 first words)"; [ $n = 105 ]
