| irqs.s -- a small ROM for tb/boot (session A7-guru, 26 December 2026): what an operating system does around
| interrupts, densely, with every step checked.  Written from scratch for this project.
|   m68k-elf-as -m68020 irqs.s -o irqs.o; m68k-elf-ld -Ttext 0xF80000 --oformat binary irqs.o -o irqs.bin
|   tb_boot irqs.bin diag=1 irqrand=N ...      (irqrand: the model raises a request at random, boot_model.h)
|
| Two tasks in user state, one running from fast RAM (the 16 MB at $08000000) and one from the ROM, each with its
| own stack and buffers in fast RAM and Chip RAM.  A round of a task: 64 long words written to fast RAM and
| summed again; calls six deep; 16 words copied to Chip RAM and compared; INTENA's master bit off and on around a
| look at the interrupt count (as exec's Disable and Enable); a CIA read and write; every fourth round TRAP #0
| (the other task runs), every eighth TRAP #1 (STOP until an interrupt).  The six autovector handlers are in the
| ROM; each checks the frame's format word against its own vector, the mask in SR against its level, and that
| a request of its level is pending, clears the request, counts, writes to Chip RAM; levels 2 and 6 read a CIA's
| interrupt data.  The handler of level 3 switches tasks when it interrupted user code (frames taken off and
| put on the supervisor stack by hand, registers on the user stack, as an exec does it).
| Every other vector points into a table of BSR.S instructions, two bytes apart, to one common entry that works
| the vector number out of the return address, as Kickstart's exec does: reaching it is a failure here.
|
| Result on the serial port: "PASS irq=nnnnnnnn sw=nnnnnnnn dis=nnnnnnnn noreq=nnnnnnnn" or "FAIL cccc xxxxxxxx",
| then $B640 or $B64F to $DFF1FE.  Codes: 000A sum, 000B calls, 000C Chip RAM copy; 002n the format word in
| level n's frame (the word follows); 003n the mask in level n's handler; 0040 the supervisor stack at the end;
| 01vv an exception through the table, vector vv (the frame's address follows).  dis: interrupts taken between
| the write that clears INTENA's master bit and the next instruction's read (the adapter hides the level during
| such a write).  noreq: a handler entered with no request of its level pending.  Neither fails the run.
        .equ    FAST,   0x08000000
        .equ    SSP0,   FAST+0x8000
        .equ    CNT,    FAST+0x100              | +0 all interrupts, +4n level n
        .equ    RND,    FAST+0x140              | rounds of task 0 and 1
        .equ    CUR,    FAST+0x150
        .equ    CTX,    FAST+0x158
        .equ    NSW,    FAST+0x160
        .equ    NDIS,   FAST+0x180
        .equ    NNOREQ, FAST+0x184
        .equ    CODE0,  FAST+0x10000
        .equ    ROUNDS, 1200
        .text
        .long   SSP0
        .long   start
start:  move.w  #0x2700,%sr
        move.b  #3,0xBFE201             | CIA-A: bits 0 and 1 are outputs
        move.b  #2,0xBFE001             | overlay off
        lea     0xDFF000,%a5
        move.w  #0x7FFF,0x9A(%a5)
        move.w  #0x7FFF,0x9C(%a5)
        | the vectors: 2 to 63 into the table
        lea     tbl(%pc),%a0
        lea     8.w,%a1
        moveq   #61,%d0
1:      move.l  %a0,(%a1)+
        addq.l  #2,%a0
        dbra    %d0,1b
        lea     h1(%pc),%a0
        move.l  %a0,0x64.w
        lea     h2(%pc),%a0
        move.l  %a0,0x68.w
        lea     h3(%pc),%a0
        move.l  %a0,0x6C.w
        lea     h4(%pc),%a0
        move.l  %a0,0x70.w
        lea     h5(%pc),%a0
        move.l  %a0,0x74.w
        lea     h6(%pc),%a0
        move.l  %a0,0x78.w
        lea     sw(%pc),%a0
        move.l  %a0,0x80.w              | TRAP #0: the other task
        lea     idle(%pc),%a0
        move.l  %a0,0x84.w              | TRAP #1: wait for an interrupt
        lea     finish(%pc),%a0
        move.l  %a0,0x88.w              | TRAP #2: the end
        lea     wfail(%pc),%a0
        move.l  %a0,0x8C.w              | TRAP #3: a check of the work failed, code in D7
        | the cells
        lea     FAST+0x100,%a0
        moveq   #63,%d0
2:      clr.l   (%a0)+
        dbra    %d0,2b
        | the work, copied to fast RAM for task 0
        lea     work(%pc),%a0
        lea     CODE0,%a1
        move.w  #(work_end-work)/4,%d0
3:      move.l  (%a0)+,(%a1)+
        dbra    %d0,3b
        | task 1's context on its stack: SR, PC, D0-D7, A0-A6
        lea     FAST+0x30000-66,%a0
        move.l  %a0,CTX+4
        clr.w   (%a0)+
        lea     work(%pc),%a1
        move.l  %a1,(%a0)+
        moveq   #14,%d0
4:      clr.l   (%a0)+
        dbra    %d0,4b
        lea     FAST+0x30000-66+6,%a0
        move.l  #RND+4,40(%a0)          | A2
        move.l  #0x3000,44(%a0)         | A3
        move.l  #FAST+0x50000,48(%a0)   | A4
        | task 0
        lea     FAST+0x20000,%a0
        move.l  %a0,%usp
        lea     RND,%a2
        lea     0x2000,%a3
        lea     FAST+0x40000,%a4
        moveq   #0,%d6
        move.w  #0xF8EE,0x9A(%a5)       | the nine requests the model raises, and the master bit
        clr.w   -(%sp)
        pea     CODE0
        clr.w   -(%sp)
        rte

| ---- the work of a task (position independent).  A2 its count of rounds, A3 its Chip RAM, A4 its fast RAM, D6 the round
        .balign 4
work:   move.l  %d6,%d0
        addi.l  #0x1234567,%d0
        moveq   #0,%d3
        move.l  %a4,%a0
        moveq   #63,%d1
1:      move.l  %d0,(%a0)+
        add.l   %d0,%d3
        rol.l   #3,%d0
        addi.l  #0x9E3779B1,%d0
        dbra    %d1,1b
        move.l  %a4,%a0
        moveq   #0,%d4
        moveq   #63,%d1
2:      add.l   (%a0)+,%d4
        dbra    %d1,2b
        cmp.l   %d3,%d4
        beq.s   3f
        moveq   #0xA,%d7
        trap    #3
3:      move.l  %d6,%d0
        moveq   #5,%d1
        bsr     rec
        sub.l   %d6,%d0
        cmpi.l  #15,%d0
        beq.s   4f
        moveq   #0xB,%d7
        trap    #3
4:      move.l  %a4,%a0
        move.l  %a3,%a1
        moveq   #15,%d1
5:      move.w  (%a0)+,(%a1)+
        dbra    %d1,5b
        move.l  %a4,%a0
        move.l  %a3,%a1
        moveq   #15,%d1
6:      cmpm.w  (%a0)+,(%a1)+
        beq.s   7f
        moveq   #0xC,%d7
        trap    #3
7:      dbra    %d1,6b
        move.w  #0x4000,0xDFF09A        | as Disable
        move.l  CNT,%d0
        move.l  %d0,(%a4)
        move.l  (%a4),%d1
        cmp.l   CNT,%d1
        beq.s   8f
        addq.l  #1,NDIS
8:      move.w  #0xC000,0xDFF09A        | as Enable
        move.b  0xBFE001,%d0
        move.b  #0xFF,0xBFD100
        addq.l  #1,%d6
        addq.l  #1,(%a2)
        move.l  %d6,%d0
        andi.w  #3,%d0
        bne.s   9f
        trap    #0
9:      move.l  %d6,%d0
        andi.w  #7,%d0
        cmpi.w  #5,%d0
        bne.s   10f
        trap    #1
10:     move.l  RND,%d0
        add.l   RND+4,%d0
        cmpi.l  #ROUNDS,%d0
        blo     work
        trap    #2
        bra     work
rec:    tst.l   %d1
        beq.s   1f
        move.l  %d1,-(%sp)
        subq.l  #1,%d1
        bsr.s   rec
        add.l   (%sp)+,%d0
1:      rts
        .balign 4
work_end:

| ---- the handlers (in the ROM)
        .macro  HAND lvl, mask
h\lvl:  movem.l %d0-%d1/%a0,-(%sp)
        move.w  18(%sp),%d0
        cmpi.w  #(24+\lvl)*4,%d0
        beq.s   1f
        moveq   #0x20+\lvl,%d7
        jmp     hardfail
1:      move.w  %sr,%d0
        andi.w  #0x0700,%d0
        cmpi.w  #\lvl<<8,%d0
        beq.s   2f
        moveq   #0x30+\lvl,%d7
        jmp     hardfail
2:      move.w  0xDFF01E,%d0
        andi.w  #\mask,%d0
        bne.s   3f
        addq.l  #1,NNOREQ
3:      move.w  %d0,0xDFF09C
        addq.l  #1,CNT
        addq.l  #1,CNT+4*\lvl
        move.l  CNT,%d1
        move.w  %d1,0x1F00+2*\lvl
        .if     \lvl==2
        tst.b   0xBFED01
        .endif
        .if     \lvl==6
        tst.b   0xBFDD00
        .endif
        movem.l (%sp)+,%d0-%d1/%a0
        .if     \lvl==3
        btst    #5,(%sp)                | did it interrupt user code?  Then the other task runs
        beq     sw
        .endif
        rte
        .endm
        HAND    1, 0x0006
        HAND    2, 0x0008
        HAND    3, 0x0060
        HAND    4, 0x0080
        HAND    5, 0x1800
        HAND    6, 0x2000

| the other task.  On the supervisor stack: the frame (SR, PC, format word)
sw:     move.w  #0x2700,%sr
        move.l  %a5,-(%sp)
        move.l  %usp,%a5
        movem.l %d0-%d7/%a0-%a6,-(%a5)
        move.l  (%sp)+,52(%a5)          | the task's A5
        move.l  2(%sp),-(%a5)           | PC
        move.w  (%sp),-(%a5)            | SR
        addq.l  #8,%sp
        move.l  CUR,%d0
        lea     CTX,%a0
        move.l  %a5,(%a0,%d0.l*4)
        eori.l  #1,%d0
        move.l  %d0,CUR
        move.l  (%a0,%d0.l*4),%a5
        addq.l  #1,NSW
        clr.w   -(%sp)                  | a format word
        move.l  2(%a5),-(%sp)
        move.w  (%a5),-(%sp)
        addq.l  #6,%a5
        movem.l (%a5),%d0-%d7/%a0-%a4
        lea     60(%a5),%a6
        move.l  %a6,%usp
        move.l  56(%a5),%a6
        move.l  52(%a5),%a5
        rte
idle:   stop    #0x2000
        rte
wfail:  move.w  #0x2700,%sr
        move.l  2(%sp),%d0
        jmp     hardfail
finish: move.w  #0x2700,%sr
        lea     0xDFF000,%a5
        move.l  %sp,%d0
        cmpi.l  #SSP0-8,%d0
        beq.s   1f
        moveq   #0x40,%d7
        jmp     hardfail
1:      lea     s_pass(%pc),%a0
        bsr     puts
        move.l  CNT,%d0
        bsr     hex8
        lea     s_sw(%pc),%a0
        bsr     puts
        move.l  NSW,%d0
        bsr     hex8
        lea     s_dis(%pc),%a0
        bsr     puts
        move.l  NDIS,%d0
        bsr     hex8
        lea     s_noreq(%pc),%a0
        bsr     puts
        move.l  NNOREQ,%d0
        bsr     hex8
        moveq   #10,%d2
        bsr     putc
        move.w  #0xB640,0x1FE(%a5)
1:      bra.s   1b

| ---- every other vector: the table, and the entry that works out the vector number
tbl:    .rept   62
        bsr.s   common
        .endr
        nop
common: move.w  #0x2700,%sr
        move.l  (%sp)+,%d7
        subi.l  #tbl+2,%d7
        lsr.l   #1,%d7
        addq.l  #2,%d7
        ori.w   #0x100,%d7
        move.l  2(%sp),%d0
hardfail:
        move.w  #0x2700,%sr
        lea     0xDFF000,%a5
        move.l  %d0,%d5
        lea     s_fail(%pc),%a0
        bsr.s   puts
        move.l  %d7,%d0
        swap    %d0
        moveq   #3,%d1
        bsr.s   hexn
        moveq   #32,%d2
        bsr.s   putc
        move.l  %d5,%d0
        bsr.s   hex8
        moveq   #10,%d2
        bsr.s   putc
        move.w  #0xB64F,0x1FE(%a5)
1:      bra.s   1b
hex8:   moveq   #7,%d1
hexn:   rol.l   #4,%d0
        move.w  %d0,%d2
        andi.w  #15,%d2
        move.b  hex(%pc,%d2.w),%d2
        bsr.s   putc
        dbra    %d1,hexn
        rts
puts:   move.b  (%a0)+,%d2
        beq.s   1f
        bsr.s   putc
        bra.s   puts
1:      rts
putc:   andi.w  #0xFF,%d2
        ori.w   #0x100,%d2
        move.w  %d2,0x30(%a5)
        rts
s_pass: .asciz  "PASS irq="
s_sw:   .asciz  " sw="
s_dis:  .asciz  " dis="
s_noreq: .asciz " noreq="
s_fail: .asciz  "FAIL "
hex:    .ascii  "0123456789ABCDEF"
| the last eight words of the ROM, as a Kickstart has them: an A500 reads the vector number of an interrupt
| acknowledge here ($FFFFF0 + 2 x level)
        .org    0x7FFF0
        .word   0x18, 0x19, 0x1A, 0x1B, 0x1C, 0x1D, 0x1E, 0x1F
