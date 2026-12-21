| tools/aibb/start.s: entry and library call of `mouse`, the small AmigaOS program that plays mouse and key
| events into input.device so that AIBB 6.5 (a program worked with the mouse only) can be run unattended in an
| emulator.  Written from Commodore's documented calling convention (base in A6, arguments in registers).
        .text
        .globl  _start, libcall, cmdline
_start: move.l  %a0,cmdline             | the command line, ended by a line feed
        movem.l %d2-%d7/%a2-%a6,-(%sp)
        bsr.l   mouse_main
        movem.l (%sp)+,%d2-%d7/%a2-%a6
        moveq   #0,%d0
        rts

| u32 libcall(void *base, int lvo, u32 d0, u32 d1, u32 d2, u32 d3, u32 a0, u32 a1)
libcall: movem.l %d2-%d7/%a2-%a6,-(%sp)
        move.l  48(%sp),%a6
        move.l  52(%sp),%a2
        movem.l 56(%sp),%d0-%d3/%a0-%a1
        jsr     (%a6,%a2.l)
        movem.l (%sp)+,%d2-%d7/%a2-%a6
        rts
        .data
cmdline: .long  0
