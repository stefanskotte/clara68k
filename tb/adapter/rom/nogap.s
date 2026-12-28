| A small ROM for the rule "no pause between two accesses on the Amiga bus"
| (docs/ADAPTER_SPEC.md section 4.11, session R1).  It runs from fast RAM and
| writes and reads Chip RAM and chip registers in eight phases; before each it
| writes the phase's number to the bench's register $F0003C (0: the end).  The
| bench compares every data cycle in the test's part of Chip RAM and in the
| register space with its own list (tb/adapter/gap_check.h): the order, the
| strobes, the data of the writes, and for the cycles the rule covers that no
| clock of 7M passes between the cycle before and this one.  What the program
| reads back is checked here.  Written for this project.
        .equ    CUSTOM, 0xDFF000
        .equ    CIAA,   0xBFE001
        .equ    BENCH,  0xF00000
        .equ    PHASE,  BENCH+0x3C
        .equ    FAST,   0x08020000
        .equ    FDATA,  0x08040000
        .equ    CDATA,  0x00030000
        .equ    CCODE,  0x00038000

        .text
rom:    .long   0x00040000
        .long   start
start:  move.w  #0x2700,%sr
        lea     CUSTOM,%a5
        move.b  #0x03,CIAA+0x200
        move.b  #0x02,CIAA
        lea     0x40000,%sp
        .ifdef  IDENT
        .include "adapter/rom/ident.s"
        .endif
        lea     link(%pc),%a0
        lea     FAST,%a1
        move.w  #(linkend-link)/4,%d0
1:      move.l  (%a0)+,(%a1)+
        dbra    %d0,1b
        jmp     FAST

        .balign 16
        | ================================ from here on: in fast RAM
link:   lea     FDATA+0x8000,%sp        | the stack is in fast RAM: no cycle on the Amiga's bus
        moveq   #1,%d5
        movec   %d5,%cacr
        | let a fetch from the ROM that was already on its way come to its end
        moveq   #100,%d0
1:      dbra    %d0,1b
        tst.w   BENCH

        | ---- phase 1: 64 words, one behind the other, and read back at once
        move.w  #1,PHASE
        lea     CDATA,%a0
        move.w  #0x1000,%d0
        moveq   #63,%d4
1:      move.w  %d0,(%a0)+
        addq.w  #1,%d0
        dbra    %d4,1b
        lea     CDATA,%a0
        move.w  #0x1000,%d0
        moveq   #63,%d4
1:      cmp.w   (%a0)+,%d0
        bne     bad
        addq.w  #1,%d0
        dbra    %d4,1b

        | ---- phase 2: 32 long words
        move.w  #2,PHASE
        lea     CDATA+0x100,%a0
        move.l  #0x20003000,%d0
        moveq   #31,%d4
1:      move.l  %d0,(%a0)+
        add.l   #0x00010001,%d0
        dbra    %d4,1b
        lea     CDATA+0x100,%a0
        move.l  #0x20003000,%d0
        moveq   #31,%d4
1:      cmp.l   (%a0)+,%d0
        bne     bad
        add.l   #0x00010001,%d0
        dbra    %d4,1b

        | ---- phase 3: writes of registers and a read of one between writes of Chip RAM: the program's order
        move.w  #3,PHASE
        lea     CDATA+0x200,%a0
        move.w  #0x3000,%d0
        bsr     four
        move.w  #0x0123,0x180(%a5)      | a colour
        bsr     four
        move.w  #0x4000,0x09A(%a5)      | INTENA: an access with settling time behind it
        bsr     four
        move.w  0x01E(%a5),%d1          | INTREQR
        bsr     four
        lea     CDATA+0x220,%a0
        moveq   #0x30,%d0
        moveq   #3,%d4
1:      move.b  %d0,(%a0)+
        addq.b  #1,%d0
        dbra    %d4,1b
        cmp.l   #0x30313233,CDATA+0x220
        bne     bad
        cmp.l   #0x300E300F,CDATA+0x21C
        bne     bad

        | ---- phase 4: read and write of one instruction: words, bytes, long words
        move.w  #4,PHASE
        lea     CDATA,%a0
        move.w  #0x8000,%d0
        moveq   #15,%d4
1:      or.w    %d0,(%a0)+
        dbra    %d4,1b
        lea     CDATA+0x40,%a0
        moveq   #3,%d4
1:      bset    #0,(%a0)
        addq.l  #2,%a0
        dbra    %d4,1b
        lea     CDATA+0x100,%a0
        moveq   #3,%d4
1:      addq.l  #1,(%a0)+
        dbra    %d4,1b
        cmp.l   #0x9000900F,%d0
        cmp.w   #0x900F,CDATA+0x1E
        bne     bad
        cmp.w   #0x1123,CDATA+0x46
        bne     bad
        cmp.l   #0x20033004,CDATA+0x10C
        bne     bad

        | ---- phase 5: another master asks for the bus in the middle of 32 words
        move.w  #5,PHASE
        lea     CDATA+0x400,%a0
        move.w  #0x5000,%d0
        moveq   #31,%d4
        move.w  #0x0803,BENCH+0x20      | 3 cycles of its own, 9 clocks of 7M from now
1:      move.w  %d0,(%a0)+
        addq.w  #1,%d0
        dbra    %d4,1b
        lea     CDATA+0x400,%a0
        move.w  #0x5000,%d0
        moveq   #31,%d4
1:      cmp.w   (%a0)+,%d0
        bne     bad
        addq.w  #1,%d0
        dbra    %d4,1b

        | ---- phase 6: the code itself in Chip RAM
        lea     FAST+(ccode-link),%a0
        lea     CCODE,%a1
        moveq   #(ccend-ccode)/2-1,%d4
1:      move.w  (%a0)+,(%a1)+
        dbra    %d4,1b
        move.w  #6,PHASE
        lea     CDATA+0x300,%a0
        move.w  #0x6000,%d0
        moveq   #15,%d4
        jsr     CCODE
        lea     CDATA+0x300,%a0
        move.w  #0x6000,%d0
        moveq   #15,%d4
1:      cmp.w   (%a0)+,%d0
        bne     bad
        addq.w  #1,%d0
        dbra    %d4,1b

        | ---- phase 7: a read from an idle bus, asked for at every clock of 7M's period: 48 lengths of a
        | stretch of fast RAM code in front of it
        move.w  #7,PHASE
        bsr     sled
        | ---- phase 8: the same from the ROM's copy of the code: fetches from the Amiga bus come between the
        | reads, so the function code changes from cycle to cycle
        move.w  #8,PHASE
        jsr     (sled).l
        move.w  #0,PHASE
        .rept   8
        nop
        .endr
        move.w  #0,BENCH+4
1:      bra.s   1b

bad:    move.w  #0,PHASE
        move.w  #1,BENCH+4
1:      bra.s   1b

four:   moveq   #3,%d4
1:      move.w  %d0,(%a0)+
        addq.w  #1,%d0
        dbra    %d4,1b
        rts

sled:   lea     CDATA+0x500,%a0
        moveq   #47,%d4
1:      move.w  %d4,%d1
        add.w   %d1,%d1
        jmp     2f(%pc,%d1.w)
2:      .rept   48
        nop
        .endr
        move.w  (%a0)+,%d0
        dbra    %d4,1b
        rts

        .balign 2
ccode:  move.w  %d0,(%a0)+
        addq.w  #1,%d0
        dbra    %d4,ccode
        rts
ccend:
        .balign 4
linkend: .long  0
