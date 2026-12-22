| The timing trial of docs/TRIAL_68030.md: tb/adapter/rom/prof.s with the stand-in MMU (rtl/adapter/b64_mmu.v,
| build with B64_MMU) switched on before the load is called.  Thrown away with the trial.  Written for this project.
| Pages of 8 KB, two levels (8 and 11 bits).  Level A: every 16 MB maps to itself by an early-termination page
| descriptor, except $08xxxxxx, which has a table of 2,048 pages (each to itself), and $09xxxxxx, which maps to
| $08xxxxxx (so one check is not an identity).
        .equ    CIAA,   0xBFE001
        .equ    BENCH,  0xF00000
        .equ    BCLOAD, 0x08010000
        .equ    BCSTUB, 0x080001F4
        .equ    BCSTACK,0x08030000
        .equ    TABA,   0x08040000
        .equ    TABB,   0x08042000
        .equ    HOOK,   0xFC000000
        .text
rom:    .long   0x00040000
        .long   start
start:  move.w  #0x2700,%sr
        move.b  #0x03,CIAA+0x200
        move.b  #0x02,CIAA
        lea     0x40000,%sp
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
        | the tables
        lea     TABA,%a0
        moveq   #1,%d0
        move.w  #255,%d1
1:      move.l  %d0,(%a0)+
        add.l   #0x01000000,%d0
        dbra    %d1,1b
        move.l  #TABB+2,TABA+8*4
        move.l  #0x08000001,TABA+9*4
        lea     TABB,%a0
        move.l  #0x08000001,%d0
        move.w  #2047,%d1
1:      move.l  %d0,(%a0)+
        add.l   #0x2000,%d0
        dbra    %d1,1b
        | the registers, by the trial's hook
        moveq   #4,%d0
        movec   %d0,%dfc
        movec   %d0,%sfc
        lea     HOOK,%a0
        move.l  #0x7FFF0002,%d0
        moves.l %d0,16(%a0)
        move.l  #TABA,%d0
        moves.l %d0,20(%a0)
        move.l  #0x80D08B00,%d0
        .ifdef  MMUOFF
        move.l  #0x00D08B00,%d0
        .endif
        moves.l %d0,(%a0)
        | one check that is not an identity
        moveq   #0,%d7
        .ifndef MMUOFF
        move.l  #0x12345678,0x08050000
        cmp.l   #0x12345678,0x09050000
        beq.s   1f
        moveq   #1,%d7
1:      move.l  #0x9ABCDEF0,0x09050004
        cmp.l   #0x9ABCDEF0,0x08050004
        beq.s   1f
        addq.l  #2,%d7
1:      moves.l (%a0),%d0
        cmp.l   #0x80D08B00,%d0
        beq.s   1f
        addq.l  #4,%d7
1:
        .endif
        move.l  %d7,0x104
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
