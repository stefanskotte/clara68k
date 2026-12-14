| S3 smoke test for the skeleton: uses only the starter instruction set.
| run() returns a checksum in D0; the same binary runs on the Musashi
| oracle (tools/bench/musashi_bench) and on the core (tb/tb_core).
        .text
        .globl  run
run:
        moveq   #0,%d0
        moveq   #5,%d1
        moveq   #-3,%d2
        add.l   %d1,%d0
        sub.w   %d2,%d0
        lea     data,%a0
        move.l  (%a0),%d3
        add.l   %d3,%d0
        move.w  4(%a0),%d4
        ext.l   %d4
        add.l   %d4,%d0
        move.l  (%a0)+,%d5
        move.w  (%a0)+,%d6
        or.l    %d5,%d0
        and.w   %d6,%d1
        add.l   %d1,%d0
        lea     buf,%a1
        move.l  %d0,(%a1)
        move.l  %d0,-(%sp)
        addq.l  #1,(%a1)
        move.l  (%sp)+,%d7
        add.l   (%a1),%d0
        move.l  %d7,8(%a1)
        add.l   %d0,8(%a1)
        move.l  8(%a1),%d2
        moveq   #10,%d1
loop:   add.l   %d1,%d0
        lsl.l   #1,%d0
        subq.l  #1,%d1
        bne.s   loop
        bsr     sub1
        jsr     sub2
        cmp.l   %d2,%d0
        bcs.s   1f
        addq.l  #7,%d0
1:      tst.w   %d0
        bmi.s   2f
        subq.l  #3,%d0
2:      moveq   #2,%d3
        move.l  0(%a0,%d3.l*4),%d4
        add.l   %d4,%d0
        move.b  3(%a0,%d3.w),%d4
        extb.l  %d4
        add.l   %d4,%d0
        lsr.l   #3,%d4
        asr.w   #2,%d4
        rol.l   #5,%d0
        add.l   %d4,%d0
        move.l  %a0,%d4
        sub.l   %a1,%d4
        add.l   %d4,%d0
        clr.w   %d4
        suba.l  %a2,%a2
        adda.w  #-2,%a2
        move.l  %a2,%d6
        add.l   %d6,%d0
        pea     12(%a0)
        move.l  (%sp)+,%d6
        add.l   %d6,%d0
        move.l  data+2,%d6
        add.l   %d6,%d0
        move.w  %d0,buf+6
        add.w   buf+6,%d0
        rts
sub1:   addq.l  #2,%d0
        nop
        rts
sub2:   lea     (4,%a0),%a3
        add.l   (%a3),%d0
        jmp     (sub3,%pc)
sub3:   subq.w  #1,%d0
        rts
        .align  2
data:   .long   0x12345678
        .word   0x8001, 0x00F0
        .long   0xCAFEBABE, 0x0BADF00D, 0x11223344, 0x55667788
buf:    .long   0, 0, 0, 0
