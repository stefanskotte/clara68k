| A small ROM for the ROM link (docs/ADAPTER_SPEC.md section 8.1, requirement
| W-1): a device in the Kickstart socket counts the reads that reach it and
| takes data from their addresses.  This program reads a window of the ROM space
| ($FA0000 + 2 x value) in every way a program does, from fast RAM, from the
| instruction cache and from the ROM itself, while a CIA timer interrupts it.
| The bench compares every bus cycle in the ROM space with its own list
| (tb/adapter/link_check.h), and the answers, which count the reads, are checked
| here.  Written for this project.
        .equ    CUSTOM, 0xDFF000
        .equ    INTENA, 0x09A
        .equ    INTREQ, 0x09C
        .equ    CIAA,   0xBFE001
        .equ    BENCH,  0xF00000
        .equ    PHASE,  BENCH+0x3C
        .equ    BERRA,  0xF10000
        .equ    FAST,   0x08020000
        .equ    FDATA,  0x08040000
        .equ    CDATA,  0x00030000
        .equ    W,      0xFA0000
        .equ    E,      0xE04000

        | the answers count the reads: D7 is the program's own count
        .macro  ANSW reg
        cmp.w   \reg,%d7
        bne     bad
        addq.w  #1,%d7
        .endm
        .macro  ANSL reg
        move.l  %d7,%d6
        swap    %d6
        move.w  %d7,%d6
        addq.w  #1,%d6
        cmp.l   %d6,\reg
        bne     bad
        addq.w  #2,%d7
        .endm
        | every loop: the cache control register gets D5 (with the clear bit in the second half)
        .macro  ROUND label
        movec   %d5,%cacr
        dbra    %d4,\label
        .endm

        .text
rom:    .long   0x00040000
        .long   start
start:  move.w  #0x2700,%sr
        lea     CUSTOM,%a5
        move.b  #0x03,CIAA+0x200
        move.b  #0x02,CIAA
        lea     0x40000,%sp
        | everything from `link' on goes to fast RAM; its vectors point there
        lea     link(%pc),%a0
        lea     FAST,%a1
        move.w  #(linkend-link)/4,%d0
1:      move.l  (%a0)+,(%a1)+
        dbra    %d0,1b
        move.l  #FAST+(irq-link),0x68           | level 2
        move.l  #FAST+(buserr-link),0x08
        move.b  #0x7F,CIAA+0xD00
        tst.b   CIAA+0xD00
        move.b  #0x81,CIAA+0xD00                | timer A's interrupt
        move.b  #37,CIAA+0x400                  | about every 380 clocks of 7M
        move.b  #0,CIAA+0x500
        move.b  #0x11,CIAA+0xE00                | load, start, go round
        move.w  #0xC008,INTENA(%a5)
        moveq   #0,%d7
        move.w  #0x2000,%sr
        jsr     FAST                            | phases 1 to 7 and 10, in fast RAM
        | ---- phase 8: the loops in the ROM (this copy), with interrupts
        move.w  #8,PHASE
        moveq   #1,%d5
        bsr     p1
        bsr     p2
        bsr     p3
        bsr     p4
        bsr     p6
        move.w  #0x2700,%sr                     | (a prefetch dropped by an interrupt would come twice)
        | ---- phase 11: a subroutine in fast RAM, whose return the core has learnt there, is called from the
        | ROM and comes back somewhere else.  A core that guessed the return would fetch the words behind the
        | JSR a second time: in this phase no fetch from the ROM may go back.
        pea     p9(%pc)
        moveq   #4,%d6
        move.w  #11,PHASE
        jsr     FAST+(rsub-link)
        .rept   40                              | never run
        nop
        .endr
        .balign 16
        | ---- phase 9: straight code in the ROM: every word is fetched once
p9:     lea     W+0x5000,%a0
        lea     W+0x5100,%a1
        move.w  #0,PHASE
        nop
        move.w  #9,PHASE
        .rept   8
        move.w  (%a0)+,%d0
        add.w   %d0,%d1
        move.l  (%a1)+,%d2
        add.l   %d2,%d3
        nop
        .endr
        move.w  #0,PHASE
        .rept   16
        nop
        .endr
        move.w  #0,BENCH+4
1:      bra.s   1b

        .balign 16
        | ================================ from here on: in the ROM and in fast RAM
link:   | let a fetch from the ROM that was already on its way come to its end
        moveq   #100,%d0
1:      dbra    %d0,1b
        tst.w   BENCH
        | ---- phases 1 to 7: each loop twice, from the cache and with the cache cleared in every round
        .macro  PH n
        move.w  #\n,PHASE
        moveq   #1,%d5
        bsr     p\n
        moveq   #9,%d5
        bsr     p\n
        .endm
        PH      1
        PH      2
        PH      3
        PH      4
        PH      5
        PH      6
        PH      7
        | ---- phase 10: bus errors between and inside
        move.w  #10,PHASE
        lea     W+0x6000,%a0
        lea     W+0x6200,%a1
        move.l  %sp,%a3
        moveq   #15,%d4
1:      move.w  (%a0),%d0
        ANSW    %d0
        lea     2f(%pc),%a2
        tst.w   BERRA                           | a read that gets BERR: the handler goes on at 2
        bra     bad
2:      move.w  0x100(%a0),%d0
        ANSW    %d0
        suba.l  %a2,%a2                         | the handler returns with RTE, the write dropped
        move.l  (%a1)+,%d0
        ANSL    %d0
        move.w  0x300(%a0),BERRA+0x10           | one read of the window; its write gets BERR
        addq.w  #1,%d7
        nop
        nop
        addq.l  #2,%a0
        dbra    %d4,1b
        move.w  #0,PHASE
        | (for phase 11: the return of rsub is learnt here, in fast RAM)
        moveq   #0,%d6
        moveq   #11,%d4
1:      bsr     rsub
        dbra    %d4,1b
        rts
        | returns to the address D6 bytes up the stack
rsub:   adda.l  %d6,%sp
        .rept   12                              | (the RTS is fetched after the caller's push: a store ends a guess)
        nop
        .endr
        rts

bad:    move.w  #0,PHASE
        move.w  #1,BENCH+4
1:      bra.s   1b

        .balign 4
p1:     lea     W,%a0
        moveq   #0,%d1
        move.w  #255,%d4
1:      move.w  (%a0,%d1.l*2),%d0               | send D1, take the answer
        ANSW    %d0
        addq.l  #1,%d1
        ROUND   1b
        rts
p2:     lea     W+2*0x5A5A,%a0
        moveq   #63,%d4
1:      move.w  (%a0),%d0
        ANSW    %d0
        ROUND   1b
        rts
p3:     lea     W+0x1000,%a0
        moveq   #63,%d4
1:      move.l  (%a0)+,%d0
        ANSL    %d0
        ROUND   1b
        lea     W+0x1000,%a0
        moveq   #31,%d4
1:      move.l  (%a0),%d0
        ANSL    %d0
        ROUND   1b
        rts
p4:     lea     W+0x2000,%a0
        moveq   #31,%d4
1:      move.b  (%a0)+,%d0                      | D15-D8: the count's high byte
        move.w  %d7,%d6
        lsr.w   #8,%d6
        cmp.b   %d6,%d0
        bne     bad
        addq.w  #1,%d7
        move.b  (%a0)+,%d0                      | D7-D0: its low byte
        cmp.b   %d7,%d0
        bne     bad
        addq.w  #1,%d7
        ROUND   1b
        lea     W+0x2001,%a0
        moveq   #31,%d4
1:      move.b  (%a0),%d0
        cmp.b   %d7,%d0
        bne     bad
        addq.w  #1,%d7
        ROUND   1b
        rts
p5:     lea     W+0x3001,%a0                    | odd addresses: 2, 3 and 2 cycles
        lea     W+0x3101,%a1
        lea     W+0x3202,%a4
        moveq   #31,%d4
1:      move.w  (%a0)+,%d0
        addq.w  #2,%d7
        move.l  (%a1)+,%d0
        addq.w  #3,%d7
        move.l  (%a4)+,%d0
        ANSL    %d0
        ROUND   1b
        rts
p6:     lea     W+0x4200,%a0
        lea     W+0x4300,%a1
        lea     W+0x4400,%a4
        lea     FDATA,%a2
        moveq   #15,%d4
1:      movem.l W+0x4000,%d0-%d3
        ANSL    %d0
        ANSL    %d1
        ANSL    %d2
        ANSL    %d3
        movem.w W+0x4100,%d0-%d3
        ANSW    %d0
        ANSW    %d1
        ANSW    %d2
        ANSW    %d3
        cmpm.w  (%a0)+,(%a1)+
        addq.w  #2,%d7
        move.w  (%a4),(%a2)                     | to fast RAM
        ANSW    (%a2)
        move.w  (%a4)+,CDATA                    | to Chip RAM
        cmp.w   CDATA,%d7
        bne     bad
        addq.w  #1,%d7
        ROUND   1b
        rts
p7:     lea     E,%a0
        lea     E+0x100,%a1
        moveq   #31,%d4
1:      move.w  (%a0)+,%d0
        ANSW    %d0
        move.l  (%a1)+,%d0
        ANSL    %d0
        ROUND   1b
        rts

        | timer A of CIA-A, level 2
irq:    move.l  %d0,-(%sp)
        move.b  CIAA+0xD00,%d0
        move.w  #0x0008,CUSTOM+INTREQ
        addq.l  #1,0x200
        move.l  (%sp)+,%d0
        rte
        | a bus error: go on at A2 with the stack at A3, or (A2 = 0) clear DF and return: the write is not run again
buserr: cmpa.w  #0,%a2
        beq.s   1f
        move.l  %a3,%sp
        move.w  #0x2000,%sr
        jmp     (%a2)
1:      bclr    #0,0xA(%sp)                     | DF, bit 8 of the special status word
        rte
        .balign 4
linkend: .long  0
