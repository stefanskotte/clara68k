| Load "copy": memory copy, clear and compare, the way Amiga system code does them
| (pipeline study, docs/PIPELINE_STUDY.md).  Written for this project.
| A long-word copy of 2,048 bytes by MOVE.L (A0)+,(A1)+ with DBRA, four moves a turn;
| a byte copy of 200 bytes; a clear of 1,024 bytes; a compare of 512 bytes; a copy that
| is not aligned (source at an odd word).  run() gives a checksum in D0.
        .section .text.entry
        .globl  run
run:    movem.l %d2-%d3/%a2,-(%sp)
        lea     src,%a0
        lea     dst,%a1
        move.w  #2048/16-1,%d0
1:      move.l  (%a0)+,(%a1)+
        move.l  (%a0)+,(%a1)+
        move.l  (%a0)+,(%a1)+
        move.l  (%a0)+,(%a1)+
        dbra    %d0,1b
        lea     src+3,%a0               | bytes
        lea     dst+2048,%a1
        move.w  #200-1,%d0
2:      move.b  (%a0)+,(%a1)+
        dbra    %d0,2b
        lea     dst+2304,%a1            | clear
        move.w  #1024/4-1,%d0
        moveq   #0,%d1
3:      move.l  %d1,(%a1)+
        dbra    %d0,3b
        lea     src,%a0                 | compare
        lea     dst,%a1
        move.w  #512/4-1,%d0
4:      cmpm.l  (%a0)+,(%a1)+
        dbne    %d0,4b
        sne     %d3
        lea     src+2,%a0               | not aligned: every long word lies over two
        lea     dst+3330,%a1
        move.w  #512/4-1,%d0
5:      move.l  (%a0)+,(%a1)+
        dbra    %d0,5b
        lea     dst,%a0                 | checksum of what was written
        move.w  #3840/4-1,%d0
        moveq   #0,%d2
6:      add.l   (%a0)+,%d2
        rol.l   #1,%d2
        dbra    %d0,6b
        move.l  %d2,%d0
        add.b   %d3,%d0
        addq.l  #1,src                  | (so that the second pass copies other data)
        movem.l (%sp)+,%d2-%d3/%a2
        rts
        .data
        .balign 4
src:    .rept   520
        .long   0x12345678, 0x9ABCDEF0, 0x0F1E2D3C, 0x4B5A6978
        .endr
dst:    .fill   3848, 1, 0x55
