| tools/ide/dspeed/start.s: where the program starts, and a library call (session D1, 27 December 2026).
| Written from scratch for this project.  68000 code.
        .text
        .globl  _start, libcall, cmdline, cmdlen, execbase
_start: move.l  %a0,cmdline             | the command line and its length, as AmigaDOS gives them
        move.l  %d0,cmdlen
        move.l  4.w,execbase
        movem.l %d2-%d7/%a2-%a6,-(%sp)
        jsr     dspeed_main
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

        .data
        .balign 4
cmdline: .long  0
cmdlen: .long   0
execbase: .long 0
