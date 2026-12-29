| A small ROM for the pipeline study (docs/PIPELINE_STUDY.md): one load (bench/loads) copied to fast RAM
| and called twice, as the test ROM does with bench c; the bench times the second pass (tb_adapter.cpp,
| prof=1 gives the breakdown of its clocks).  The bench's register $F00004 gets 0.  Written for this project.
        .equ    CIAA,   0xBFE001
        .equ    BENCH,  0xF00000
        .equ    BCLOAD, 0x08010000
        .equ    BCSTUB, 0x080001F4      | the stub's NOP is then at $08000200, where the bench stops its count
        .equ    BCSTACK,0x08030000
        .text
rom:    .long   0x00040000
        .long   start
start:  move.w  #0x2700,%sr
        move.b  #0x03,CIAA+0x200
        move.b  #0x02,CIAA
        lea     0x40000,%sp
        .ifdef  IDENT
        .include "adapter/rom/ident.s"  | (S5) the 68030's translation on, every address onto itself
        .endif
        .ifdef  CACR1                   | (C1) the cache switch: CACR written before the load, once or twice
        move.l  #CACR1,%d0              | (tb/adapter/speed.py --cacr); without it CACR is never written and both
        movec   %d0,%cacr               | caches are on
        .endif
        .ifdef  CACR2
        move.l  #CACR2,%d0
        movec   %d0,%cacr
        .endif
        lea     bcbin(%pc),%a0
        lea     BCLOAD,%a1
        move.l  #bcend-bcbin,%d0
1:      move.b  (%a0)+,(%a1)+
        subq.l  #1,%d0
        bne.s   1b
        lea     bstub(%pc),%a0
        lea     BCSTUB,%a1
        moveq   #(bsend-bstub)/2-1,%d0
1:      move.w  (%a0)+,(%a1)+
        dbra    %d0,1b
        lea     BCSTACK,%sp
        jsr     BCSTUB
        move.l  %d0,0x100               | the result, for the bench to print
        move.w  #0,BENCH+4
1:      bra.s   1b
bstub:  jsr     BCLOAD
        jsr     BCLOAD
        nop
        rts
bsend:
bcbin:  .incbin "load.bin"
bcend:
        .even
