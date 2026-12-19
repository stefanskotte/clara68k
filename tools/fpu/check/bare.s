| tools/fpu/check/bare.s: fpucheck's cases without an Amiga, for the core's bench (tb/tb_core.cpp -x): run() puts
| every case through ck_run, the routine the Amiga program uses, and logs what each left: FP0 (three long words),
| FPSR, the memory operand (three).  tools/fpu/check/cmp.py compares the log with cases.exp.
        .text
        .globl  run
run:    movem.l %d2-%d7/%a2-%a6,-(%sp)
        lea     0x08020000,%a6
        lea     cases,%a2
        move.l  ncases,%d7
1:      move.l  %a6,-(%sp)
        bsr     ck_run
        move.l  (%sp)+,%a6
        lea     52(%a2),%a0
        moveq   #6,%d0
2:      move.l  (%a0)+,(%a6)+
        dbra    %d0,2b
        lea     132(%a2),%a2
        subq.l  #1,%d7
        bne.s   1b
        move.l  %a6,%d0
        sub.l   #0x08020000,%d0
        movem.l (%sp)+,%d2-%d7/%a2-%a6
        rts
        .globl  check_main
check_main: rts
