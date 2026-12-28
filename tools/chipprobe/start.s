| tools/chipprobe/start.s: where the program `chipprobe` starts, a library call, and the call of the tests
| (session R1, 28 December 2026).  Written from scratch for this project.  68000 code.
        .text
        .globl  _start, libcall, cp_call, execbase
_start: move.l  4.w,execbase
        movem.l %d2-%d7/%a2-%a6,-(%sp)
        jsr     chipprobe_main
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

| void cp_call(void *chip, u32 *results)
cp_call: movea.l 4(%sp),%a0
        movea.l 8(%sp),%a1
        bra.w   cp_run

        .include "tests.s"

        .data
        .balign 4
execbase: .long 0
