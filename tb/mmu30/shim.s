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
|
| (T1) WHOLE=1: the same for the bench of the whole design (tb/adapter/tb_adapter, with the caches and the SDRAM),
| so that a probe runs where a board had it (tb/mmu30/whole.sh).  The image is a ROM at $F80000 that copies itself
| to the fast RAM, to the address it is linked for (the board's own, so that the probe's slot lies in a line of
| the instruction cache where the board had it), and runs there; everything the stand-in keeps is in the fast RAM
| at $08200000; the first allocation is at $08040000, where Kickstart 3.1 on the owner's board gave it.  The text
| of the result file (the handle Open returns) goes to the bench's console; what the probe writes to its own
| output is dropped.  ReadEClock counts its calls (no group that is compared uses the time).  The end: the
| status's low word to $F00004.
        .ifdef  WHOLE
        .equ    LOW,0x08200000
        .equ    EXB,LOW+0x1000
        .equ    DOSB,LOW+0x2000
        .equ    TMB,LOW+0x3000
        .equ    TASK,LOW+0x3400
        .equ    MEMN,LOW+0x3500
        .equ    HBASE,LOW+0x3600
        .equ    SSTACK,LOW+0x18000
        .equ    USTACK,LOW+0x30000
        .equ    HEAP,0x08040000
        .equ    RAMTOP,0x08200000
        .equ    BENCH,0xF00000
        .equ    CIAA,0xBFE001
        .equ    SERDAT,0xDFF030
        .else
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
        .endif
        .text
        .globl  shim_vec
shim_vec:
        .ifdef  WHOLE
        .long   0x00040000, 0x00F80000+(shim_rom-shim_vec)
        .else
        .long   SSTACK, shim_go
        .endif
        .rept   254
        .long   unexp
        .endr
unexp:  move.w  6(%sp),%d0              | an exception nobody expected: end the run, the status says which
        .ifdef  WHOLE
        ori.w   #0xEE00,%d0
        move.w  %d0,BENCH+4
        .else
        ori.l   #0xEE000000,%d0
        move.l  %d0,DEV+4
        .endif
        bra.s   unexp
        .ifdef  WHOLE
shim_rom:
        move.w  #0x2700,%sr
        move.b  #0x03,CIAA+0x200        | the overlay off
        move.b  #0x02,CIAA
        lea     shim_vec(%pc),%a0       | the image to the fast RAM, and on there
        move.l  #shim_vec,%a1
        move.l  #_edata,%d0
        sub.l   %a1,%d0
        lsr.l   #2,%d0
1:      move.l  (%a0)+,(%a1)+
        subq.l  #1,%d0
        bpl.s   1b
        move.l  #__bss_start,%a1
        move.l  #_end,%d0
2:      clr.l   (%a1)+
        cmp.l   %a1,%d0
        bhi.s   2b
        .word   0x4EF9                  | jmp shim_go, with the address in full
        .long   shim_go
        .endif
shim_go:
        .ifdef  WHOLE
        lea     SSTACK,%sp
        lea     shim_vec,%a0
        movec   %a0,%vbr
        move.l  #unexp,(%a0)+
        move.l  #unexp,(%a0)+
        lea     LOW,%a0                 | the stand-in's own memory is 0 as the other bench's is (a library
        move.w  #0x0FFF,%d0             | entry that is not in the list below runs through zeros to the next)
5:      clr.l   (%a0)+
        dbra    %d0,5b
        .endif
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
        .ifdef  WHOLE
        move.l  #trap0,shim_vec+0x80
        .else
        move.l  #trap0,0x80.w
        .endif
        lea     USTACK,%a0
        move.l  %a0,%usp
        move.w  #0,%sr
        lea     cmdl(%pc),%a0
        moveq   #1,%d0
        jsr     _start
        .ifdef  WHOLE
        tst.l   %d0
        beq.s   4f
        ori.w   #0x8000,%d0             | (never 0 for a status that is not 0)
4:      move.w  %d0,BENCH+4
        .else
        move.l  %d0,DEV+4
        .endif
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
x_eclk:
        .ifdef  WHOLE
        addi.l  #1000,eclk
        move.l  eclk,4(%a0)
        clr.l   (%a0)
        .else
        move.l  DEV+8,4(%a0)
        move.l  DEV+12,(%a0)
        .endif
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
        .ifdef  WHOLE
        subq.l  #1,%d0                  | only the first file opened: the result
        bne.s   2f
        move.l  %d2,%a0
        move.l  %d3,%d1
        beq.s   2f
1:      moveq   #0,%d0
        move.b  (%a0)+,%d0
        ori.w   #0x100,%d0
        move.w  %d0,SERDAT
        subq.l  #1,%d1
        bne.s   1b
        .else
        move.b  %d0,DEV+3
        move.l  %d2,%a0
        move.l  %d3,%d1
        beq.s   2f
1:      move.b  (%a0)+,DEV
        subq.l  #1,%d1
        bne.s   1b
        .endif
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
        .ifdef  WHOLE                   | (only there: the plain build's image must stay as it was, the
eclk:   .long   0                       | comparison with the chip's file counts the image's addresses)
        .endif
