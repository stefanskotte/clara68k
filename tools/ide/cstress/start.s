| tools/ide/cstress/start.s: where the program starts, library calls, the interrupt's code (session T2, 29 December
| 2026).  Written from scratch for this project.  68020 code.
        .text
        .globl  _start, libcall, libcall3, cmdline, cmdlen, execbase, irqh
_start: move.l  %a0,cmdline             | the command line and its length, as AmigaDOS gives them
        move.l  %d0,cmdlen
        move.l  4.w,execbase
        movem.l %d2-%d7/%a2-%a6,-(%sp)
        jsr     cstress_main
        movem.l (%sp)+,%d2-%d7/%a2-%a6
        rts

| u32 libcall(void *base, int lvo, u32 d0, u32 d1, u32 d2, u32 d3, u32 a0, u32 a1): a library function, A6 kept
libcall: movem.l %d2-%d7/%a2-%a6,-(%sp)
        move.l  48(%sp),%a6
        move.l  52(%sp),%a2
        movem.l 56(%sp),%d0-%d3/%a0-%a1
        jsr     (%a6,%a2.l)
        movem.l (%sp)+,%d2-%d7/%a2-%a6
        rts

| u32 libcall3(void *base, int lvo, u32 a1, u32 a2, u32 a3): a function with arguments in A1, A2 and A3 (AddTask)
libcall3: movem.l %d2-%d7/%a2-%a6,-(%sp)
        move.l  48(%sp),%a6
        move.l  52(%sp),%a0
        movem.l 56(%sp),%a1-%a3
        jsr     (%a6,%a0.l)
        movem.l (%sp)+,%d2-%d7/%a2-%a6
        rts

| The interrupt's code, called by the CIA resource with A1 = the two long words (a count, a mix).  It counts, and
| runs one of eight short pieces that lie 64 bytes apart, so that it takes other lines of the instruction cache
| from one interrupt to the next.  D0, D1, A0 and A1 are free to use here.
irqh:   addq.l  #1,(%a1)
        move.l  (%a1),%d0
        and.w   #7,%d0
        lsl.w   #6,%d0
        lea     ih0(%pc),%a0
        jsr     (%a0,%d0.w)
        moveq   #0,%d0
        rts
        .balign 64
ih0:    add.l   #0x01000193,4(%a1)
        rts
        .balign 64
        eor.l   #0x9E3779B1,4(%a1)
        rts
        .balign 64
        add.l   #0x7F4A7C15,4(%a1)
        rts
        .balign 64
        sub.l   #0x00C0FFEE,4(%a1)
        rts
        .balign 64
        eor.l   #0x13579BDF,4(%a1)
        rts
        .balign 64
        add.l   #0x2468ACE1,4(%a1)
        rts
        .balign 64
        sub.l   #0x0BADF00D,4(%a1)
        rts
        .balign 64
        eor.l   #0x600DCAFE,4(%a1)
        rts

        .data
        .balign 4
cmdline: .long  0
cmdlen: .long   0
execbase: .long 0
