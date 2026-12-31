| Load "sird" (session SI1): reads of fast RAM that miss the data cache.  Written for this project.
| 32 KB at $08018000, twice the data cache's size, by ADD.L (A0)+,D2, eight a turn: every line is read from
| the SDRAM (a line fill of the data cache).  run() gives the sum in D0.
        .equ    SRC,    0x08018000
        .equ    LEN,    0x8000
        .section .text.entry
        .globl  run
run:    move.l  %d2,-(%sp)
        lea     SRC,%a0
        moveq   #0,%d2
        move.w  #LEN/32-1,%d0
1:      add.l   (%a0)+,%d2
        add.l   (%a0)+,%d2
        add.l   (%a0)+,%d2
        add.l   (%a0)+,%d2
        add.l   (%a0)+,%d2
        add.l   (%a0)+,%d2
        add.l   (%a0)+,%d2
        add.l   (%a0)+,%d2
        dbra    %d0,1b
        move.l  %d2,%d0
        move.l  (%sp)+,%d2
        rts
