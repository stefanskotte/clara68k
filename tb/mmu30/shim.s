| tb/mmu30/shim.s: what the MMU probes need of AmigaOS, for the bench of the core with its MMU block (row A20,
| session S5 of docs/MMU_SPEC.md).  The probes (tools/mmu/probe, tools/mmu/probe2) are AmigaOS programs; their
| sources are built unchanged and linked behind this file.  Here are the reset vectors, a vector table, and the
| library entry points the probes call, each doing the least that the call's documented result needs:
|   exec   Supervisor, AllocMem (memory is handed out once and never taken back), FreeMem, FindTask, OpenLibrary,
|          CloseLibrary, OpenDevice, CloseDevice; ExecBase's version, AttnFlags, ThisTask and MemList
|   dos    Open, Close, Write, Output, Delay (no file system: a file is a channel of the bench's output device)
|   timer  ReadEClock: the bench's count of system clocks, so a "tick" in the probes' group Z is one clock
| The bench's devices (tb_p30.cpp): $7F000000 a character out, $7F000003 the channel for it, $7F000004 the end
| of the run with a status, $7F000008 and $7F00000C the clock count (low, then high).
| The program runs in user state as on an Amiga; the probes enter supervisor state through Supervisor().
        .equ    EXB,0xE1000
        .equ    DOSB,0xE2000
        .equ    TMB,0xE3000
        .equ    TASK,0xE3400
        .equ    MEMN,0xE3500
        .equ    HBASE,0xE3600
        .equ    DEV,0x7F000000
        .equ    SSTACK,0xF8000
        .equ    USTACK,0x1F0000
        .equ    HEAP,0x78040000         | the first allocation is where the probes' was on the chip's machine, so the
        .equ    RAMTOP,0x78200000       | text of a case has the same descriptors and page contents
        .text
        .globl  shim_vec
shim_vec:
        .long   SSTACK, shim_go
        .rept   254
        .long   unexp
        .endr
unexp:  move.w  6(%sp),%d0              | an exception nobody expected: end the run, the status says which
        ori.l   #0xEE000000,%d0
        move.l  %d0,DEV+4
        bra.s   unexp
shim_go:
        lea     tab(%pc),%a0
1:      move.w  (%a0)+,%d0
        beq.s   2f
        move.l  (%a0)+,%a1
        move.l  (%a0)+,%d1
        move.w  #0x4EF9,(%a1,%d0.w)
        move.l  %d1,2(%a1,%d0.w)
        bra.s   1b
2:      move.l  #EXB,4.w
        move.w  #39,EXB+20
        move.w  #0x8037,EXB+296
        move.l  #TASK,EXB+276
        move.l  #MEMN,EXB+322           | MemList: one node, then the list's tail
        clr.l   EXB+326
        move.l  #EXB+326,MEMN
        move.w  #0x0005,MEMN+14
        move.l  #HEAP,MEMN+20
        move.l  #RAMTOP,MEMN+24
        move.l  #USTACK-0x8000,TASK+58
        move.l  #USTACK,TASK+62
        moveq   #1,%d0
        move.l  %d0,TASK+172            | pr_CLI: started from a shell
        move.l  #HEAP,heap
        move.l  #HBASE,nexth
        move.l  #trap0,0x80.w
        lea     USTACK,%a0
        move.l  %a0,%usp
        move.w  #0,%sr
        lea     cmdl(%pc),%a0
        moveq   #1,%d0
        jsr     _start
        move.l  %d0,DEV+4
3:      bra.s   3b
cmdl:   .byte   10,0
        .even
trap0:  jmp     (%a5)
x_super: trap   #0
        rts
x_alloc: move.l heap,%d1
        move.l  %d1,%a0
        add.l   %d0,%d1
        addq.l  #7,%d1
        andi.w  #0xFFF8,%d1
        move.l  %d1,heap
        move.l  %a0,%d0
        rts
x_nop:  moveq   #0,%d0
        rts
x_true: moveq   #-1,%d0
        rts
x_task: move.l  #TASK,%d0
        rts
x_olib: move.l  #DOSB,%d0
        rts
x_odev: move.l  #TMB,20(%a1)
        moveq   #0,%d0
        rts
x_eclk: move.l  DEV+8,4(%a0)
        move.l  DEV+12,(%a0)
        move.l  #85130000,%d0
        rts
x_open: move.l  nexth,%d0
        addi.l  #16,%d0
        move.l  %d0,nexth
        lsr.l   #2,%d0
        rts
x_out:  move.l  #HBASE/4,%d0
        rts
x_write: move.l %d1,%d0
        lsl.l   #2,%d0
        subi.l  #HBASE,%d0
        lsr.l   #4,%d0
        move.b  %d0,DEV+3
        move.l  %d2,%a0
        move.l  %d3,%d1
        beq.s   2f
1:      move.b  (%a0)+,DEV
        subq.l  #1,%d1
        bne.s   1b
2:      move.l  %d3,%d0
        rts
tab:    .word   -30
        .long   EXB, x_super
        .word   -198
        .long   EXB, x_alloc
        .word   -210
        .long   EXB, x_nop
        .word   -294
        .long   EXB, x_task
        .word   -552
        .long   EXB, x_olib
        .word   -414
        .long   EXB, x_nop
        .word   -444
        .long   EXB, x_odev
        .word   -450
        .long   EXB, x_nop
        .word   -30
        .long   DOSB, x_open
        .word   -36
        .long   DOSB, x_true
        .word   -48
        .long   DOSB, x_write
        .word   -60
        .long   DOSB, x_out
        .word   -198
        .long   DOSB, x_nop
        .word   -60
        .long   TMB, x_eclk
        .word   0
        .bss
heap:   .long   0
nexth:  .long   0
