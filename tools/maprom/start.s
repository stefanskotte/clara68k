| tools/maprom/start.s: where the program starts, the library calls, and the two entries into supervisor state
| (session M1, 27 December 2026).  Written from scratch for this project.  Everything outside core.s is 68000 code:
| the program must be able to say "no board" on any Amiga.
        .text
        .globl  _start, libcall, sv_load, sv_tc, mr_blk, cmdline, cmdlen
_start: move.l  %a0,cmdline             | the command line and its length, as AmigaDOS gives them
        move.l  %d0,cmdlen
        movem.l %d2-%d7/%a2-%a6,-(%sp)
        jsr     maprom_main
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

| void sv_load(void *execbase): mr_run(mr_blk) in supervisor state, through exec's Supervisor().  It returns only
| if nothing was done (core.s).
sv_load: movem.l %d2-%d7/%a2-%a6,-(%sp)
        move.l  48(%sp),%a6
        lea     1f(%pc),%a5
        jsr     -30(%a6)                | Supervisor()
        movem.l (%sp)+,%d2-%d7/%a2-%a6
        rts
1:      lea     mr_blk,%a0
        bsr.w   mr_run
        rte

| u32 sv_tc(void *execbase, u32 *has_mmu): the 68030's translation control register (0 if there is no MMU)
sv_tc:  movem.l %d2-%d7/%a2-%a6,-(%sp)
        move.l  48(%sp),%a6
        lea     2f(%pc),%a5
        jsr     -30(%a6)
        movea.l 52(%sp),%a0
        move.l  tc_mmu,(%a0)
        move.l  tc_val,%d0
        movem.l (%sp)+,%d2-%d7/%a2-%a6
        rts
2:      move.w  %sr,-(%sp)
        ori.w   #0x0700,%sr
        movem.l %d1/%d6/%a1-%a2/%a5,-(%sp)
        bsr.w   mr_tc
        move.l  %d0,tc_val
        move.l  %d6,tc_mmu
        movem.l (%sp)+,%d1/%d6/%a1-%a2/%a5
        move.w  (%sp)+,%sr
        rte

        .include "core.s"

        .balign 4
mr_blk: .space  32
tc_val: .long   0
tc_mmu: .long   0
cmdline: .long  0
cmdlen: .long   0
