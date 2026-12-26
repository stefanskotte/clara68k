| Load "mem": a memory speed test's work on blocks larger than the caches (session P1, docs/LOG.md of
| 27 December 2026).  Written for this project.  What a system information program's "memory speed" line
| does is not known in detail (no such program's source was read): this is the plain form of it.
| Three parts, each over 32 KB of fast RAM, twice the size of the data cache (16 KB), so that most lines
| are read from the SDRAM and every write leaves through the write buffer:
|   copy   32 KB by MOVE.L (A0)+,(A1)+, eight moves a turn, DBRA
|   fill   32 KB by MOVE.L D1,(A1)+, eight moves a turn, DBRA
|   read   32 KB by ADD.L (A0)+,D2, eight a turn, DBRA
| The blocks are at fixed addresses behind the load and its stack ($08018000 and $08020000, inside the 256 KB the oracle's harness has); run() gives a
| checksum in D0.
        .equ    SRC,    0x08018000
        .equ    DST,    0x08020000
        .equ    LEN,    0x8000
        .section .text.entry
        .globl  run
run:    movem.l %d2-%d3,-(%sp)
        move.l  seed,%d1
        lea     SRC,%a0                 | make the source differ from pass to pass: 64 long words of it
        moveq   #63,%d0
0:      add.l   #0x9E3779B1,%d1
        move.l  %d1,(%a0)
        lea     LEN/64(%a0),%a0
        dbra    %d0,0b
        move.l  %d1,seed
        lea     SRC,%a0                 | copy
        lea     DST,%a1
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
        lea     DST,%a0                 | read what was copied
        move.w  #LEN/32-1,%d0
        moveq   #0,%d2
2:      add.l   (%a0)+,%d2
        add.l   (%a0)+,%d2
        add.l   (%a0)+,%d2
        add.l   (%a0)+,%d2
        add.l   (%a0)+,%d2
        add.l   (%a0)+,%d2
        add.l   (%a0)+,%d2
        add.l   (%a0)+,%d2
        dbra    %d0,2b
        lea     SRC,%a1                 | fill the source
        move.w  #LEN/32-1,%d0
3:      move.l  %d1,(%a1)+
        move.l  %d1,(%a1)+
        move.l  %d1,(%a1)+
        move.l  %d1,(%a1)+
        move.l  %d1,(%a1)+
        move.l  %d1,(%a1)+
        move.l  %d1,(%a1)+
        move.l  %d1,(%a1)+
        dbra    %d0,3b
        move.l  SRC+LEN-4,%d0
        add.l   %d2,%d0
        movem.l (%sp)+,%d2-%d3
        rts
        .data
        .balign 4
seed:   .long   0x12345678
