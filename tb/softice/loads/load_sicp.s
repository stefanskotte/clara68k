| Load "sicp" (session SI1): a copy inside fast RAM.  Written for this project.
| 32 KB from $08018000 to $08020000 by MOVE.L (A0)+,(A1)+, eight a turn: line fills of the data cache
| between writes.  run() gives the sum of the last turn's long words in D0.
        .equ    SRC,    0x08018000
        .equ    DST,    0x08020000
        .equ    LEN,    0x8000
        .section .text.entry
        .globl  run
run:    lea     SRC,%a0
        lea     DST,%a1
        addq.l  #1,(%a0)                | the source differs from pass to pass
        move.w  #LEN/32-1,%d0
1:      move.l  (%a0)+,(%a1)+
        move.l  (%a0)+,(%a1)+
        move.l  (%a0)+,(%a1)+
        move.l  (%a0)+,(%a1)+
        move.l  (%a0)+,(%a1)+
        move.l  (%a0)+,(%a1)+
        move.l  (%a0)+,(%a1)+
        move.l  (%a0)+,(%a1)+
        dbra    %d0,1b
        move.l  -(%a1),%d0
        add.l   DST,%d0
        rts
