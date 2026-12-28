| crt0.s: the start of the bench tests' programs (fw/a7b/, rtl/a7/a7_bench.v).
| Written from scratch for this project (clean-room rule in CLAUDE.md).
| The stack's top is $4000, or what the assembler is given as STACK (--defsym: bench test 0f has 32 KB).
        .ifndef STACK
        .set    STACK,0x4000
        .endif
| 64 vectors: the stack, the start, and one entry for every exception, which
| says its vector's offset on the serial port and starts the program again.
        .text
        .globl  _start
        .long   STACK, _start
        .rept   62
        .long   trap
        .endr
_start: move.w  #0x2700,%sr
        lea     STACK,%sp
        lea     __bss_start,%a0
        lea     __bss_end,%a1
1:      cmp.l   %a1,%a0
        bcc.s   2f
        clr.l   (%a0)+
        bra.s   1b
2:      jsr     main
        bra.s   _start
trap:   move.w  6(%sp),%d0              | format and vector offset
        and.l   #0xFFF,%d0
        move.l  2(%sp),-(%sp)           | the program counter
        move.l  %d0,-(%sp)
        jsr     trapped
        bra.s   _start
