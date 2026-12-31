| Load "siwr" (session SI1): writes to fast RAM.  Written for this project.
| 32 KB at $08020000 by MOVE.L D1,(A1)+, eight a turn: every write leaves through the write buffer.
| run() gives the last value in D0.
        .equ    DST,    0x08020000
        .equ    LEN,    0x8000
        .section .text.entry
        .globl  run
run:    lea     DST,%a1
        move.l  seed,%d1
        move.w  #LEN/32-1,%d0
1:      move.l  %d1,(%a1)+
        move.l  %d1,(%a1)+
        move.l  %d1,(%a1)+
        move.l  %d1,(%a1)+
        move.l  %d1,(%a1)+
        move.l  %d1,(%a1)+
        move.l  %d1,(%a1)+
        move.l  %d1,(%a1)+
        addq.l  #7,%d1
        dbra    %d0,1b
        move.l  %d1,seed
        move.l  %d1,%d0
        rts
        .data
seed:   .long   0x12345678
