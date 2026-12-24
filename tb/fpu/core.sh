#!/bin/bash
# FP programs on the core with the FPU, against the reference model.
# (PYM: a Python with mpmath, see tb/fpu/trans.sh.  KINDS: which kinds of program, see tb/fpu/gen_core.py)
# usage: tb/fpu/core.sh [programs] [instructions each] [core source] [unit source]
export PATH="$PWD/.venv/bin:/opt/homebrew/bin:$PATH"
# FP_CPU=030: the core as a 68030 (CR68030 with the registers-only stub at the block's place), in build/fpucore30.
# Its fault programs leave out operands under the supervisor stack pointer with predecrement (FP_NOSDEC, see
# tb/fpu/gen_core.py and docs/MMU_SPEC.md D-21 and D-22); everything else is the 68020's run.
P=${1:-20}; N=${2:-300}; C=${3:-rtl/cr68020.v}; U=${4:-rtl/cr_fpu.v}; B=build/fpucore; X=""
if [ "$FP_CPU" = 030 ]; then B=build/fpucore30; X="+define+CR68030 +define+CR68030_STUB rtl/cr_mmu_stub.v"; export FP_NOSDEC=1; fi
mkdir -p $B/obj
verilator --cc --exe --build -j ${FP_J:-8} -O3 -Wno-fatal -Wno-WIDTH -Wno-UNUSED -Wno-DECLFILENAME -CFLAGS -O2 +define+CR_CHECK +define+CR68020_FPU -Irtl \
  --top-module cr68020 $C $U $X tb/tb_core.cpp --Mdir $B/obj -o ../tb_core >$B/build.log 2>&1 || { tail -30 $B/build.log; exit 2; }
echo 'ENTRY(run) SECTIONS { . = 0x08010000; .text : { *(.text) } .data : { *(.data) } . = 0x08038000; .fault : { *(.fault) } }' > $B/f.ld
bad=0; checks=0; ab=0
for s in $(seq 1 $P); do for kind in ${KINDS:-plain faults irq user trace}; do
  t=$B/p_${s}_${N}_$kind
  if [ ! -f $t.bin ] || [ tb/fpu/gen_core.py -nt $t.bin ] || [ tools/fpu/fpu_model.py -nt $t.bin ] || [ tools/ucode/fpmacro.py -nt $t.bin ]; then    # (the model gives the expected values)
    ${PYM:-build/mpv/bin/python} tb/fpu/gen_core.py $N $s $t $kind && m68k-elf-as -m68020 -m68882 $t.s -o $t.o && m68k-elf-ld --no-warn-rwx-segments -T $B/f.ld $t.o -o $t.elf \
      && python3 tb/fpu/resolve.py $t.elf $t.exp && m68k-elf-objcopy -O binary $t.elf $t.bin || { echo "$t: not built"; bad=1; continue; }
  fi
  for w in 0 3; do
    $B/tb_core $t.bin -x $w > $t.log$w 2>&1
    c=$(grep -m1 -E 'FAIL|outside|CHECK' $t.log$w)
    r=$(grep -E '^[0-9a-f]{3,4}: ' $t.log$w | cut -d' ' -f2 | paste -d' ' - $t.exp | awk '$1 != $2 {n++; if (n == 1) f = "line " NR ": " $0} END {if (n) print n " wrong of " NR ", first " f}')
    case "$r$c" in "") ;; *) echo "$t waits $w:${c:+ $c;} ${r:-no value wrong}"; bad=1;; esac
    a=$(grep -c 'NOTE abandoned' $t.log$w); ab=$((ab + a)); case $kind$a in irq0|user0) echo "$t waits $w: no FMOD or FREM was abandoned"; bad=1;; esac
    checks=$((checks + $(wc -l < $t.exp)))
  done
done; done
echo "core with FPU: $checks values compared, FMOD or FREM abandoned for an interrupt $ab times; $([ $bad = 0 ] && echo all as the model says || echo SOME WRONG)"
exit $bad
