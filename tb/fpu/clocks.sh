#!/bin/bash
# Clocks per FP instruction on the core (reads hit in 2 clocks): 20 of each in a row.  Run tb/fpu/core.sh first (it builds the bench).
export PATH="$PWD/.venv/bin:/opt/homebrew/bin:$PATH"; B=build/fpucore
m() {   # name, instruction words, the operand's three long words in memory (1.5 as a double if not given)
  { echo "        .text
        .globl run
run:    move.l #0x08020000,%a0
        lea     32(%a0),%a1
        moveq   #3,%d1
        move.l  #${3:-0x3ff80000},(%a0)
        move.l  #${4:-0},4(%a0)
        move.l  #0,8(%a0)
        .short 0xf23c,0x4400,0x3fc0,0x0000,0xf23c,0x4480,0x3f80,0x0001"; echo "go:"; for i in $(seq 20); do echo "        .short $2"; done; echo "end:    rts"; } > $B/c.s
  m68k-elf-as -m68020 $B/c.s -o $B/c.o && m68k-elf-ld --no-warn-rwx-segments -T bench/bench_c.ld $B/c.o -o $B/c.elf && m68k-elf-objcopy -O binary $B/c.elf $B/c.bin
  g=$(m68k-elf-nm $B/c.elf | awk '/ go$/{print $1}'); e=$(m68k-elf-nm $B/c.elf | awk '/ end$/{print $1}')
  TB_TRACE=1 $B/tb_core $B/c.bin -x 0 | awk -v n="$1" -v g=$g -v e=$e '$2 == g {a = $1} $2 == e {printf "%-24s %.1f\n", n, ($1 - a) / 20}'
}
m "FMOVE.X FP1,FP0" 0xf200,0x0400
m "FADD.X FP1,FP0" 0xf200,0x0422
m "FMUL.X FP1,FP0" 0xf200,0x0423
m "FCMP.X FP1,FP0" 0xf200,0x0438
m "FMOVE.D (A0),FP0" 0xf210,0x5400
m "FADD.S (A0),FP0" 0xf210,0x4422
m "FADD.D (A0),FP0" 0xf210,0x5422
m "FADD.X (A0),FP0" 0xf210,0x4822 0x3fff0000 0xc0000000
m "FMUL.D (A0),FP0" 0xf210,0x5423
m "FADD.L D1,FP0" 0xf201,0x4022
m "FADD.D #x,FP0" 0xf23c,0x5422,0x3ff8,0,0,0
m "FMOVE.X FP0,(A1)" 0xf211,0x6800
m "FMOVE.L FPSR,D0" 0xf200,0xa800
m "FMOVE.D (A0) of 0" 0xf210,0x5400 0
m "FADD.D (A0) of 0" 0xf210,0x5422 0
m "FDIV.X FP1,FP0" 0xf200,0x0420
m "FDIV.D (A0),FP0" 0xf210,0x5420
m "FSQRT.X FP1,FP0" 0xf200,0x0404
m "FSGLDIV.X FP1,FP0" 0xf200,0x0424
m "FSGLMUL.X FP1,FP0" 0xf200,0x0427
m "FINT.X FP1,FP0" 0xf200,0x0401
m "FSCALE.X FP1,FP0" 0xf200,0x0426
m "FMOD.X FP1,FP0" 0xf200,0x0421
m "FREM.X FP1,FP0" 0xf200,0x0425
m "FGETEXP.X FP1,FP0" 0xf200,0x041e
m "FMOVE.S FP0,(A1)" 0xf211,0x6400
m "FMOVE.D FP0,(A1)" 0xf211,0x7400
m "FMOVE.L FP0,(A1)" 0xf211,0x6000
m "FMOVE.L FP0,D0" 0xf200,0x6000
m "FBcc.W, not taken" 0xf280,0x0002
m "FBcc.W, taken" 0xf28f,0x0002
m "FScc D0" 0xf240,0x000f
m "FDBcc D1, true" 0xf249,0x000f,0x0002
m "FTRAPcc, false" 0xf27c,0x0000
m "FMOVEM.X FP0-FP1,(A1)" 0xf211,0xf0c0
m "FMOVEM.X FP0-FP7,(A1)" 0xf211,0xf0ff
m "FMOVEM.X (A1),FP0-FP1" 0xf211,0xd0c0
m "FMOVEM.X (A1),FP0-FP7" 0xf211,0xd0ff
m "FMOVEM.L three,(A1)" 0xf211,0xbc00
m "FSAVE (A1)" 0xf311
m "FSAVE and FRESTORE" 0xf311,0xf351
