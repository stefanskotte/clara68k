| A small ROM for the build with the FPU (CR68020_FPU) on the whole adapter: accesses to CPU space with
| MOVES (docs/FPU_SPEC.md F-2: a bus error, and Chip RAM at the same address untouched), and floating-point
| instructions with their operands in the ROM, in Chip RAM and in fast RAM, run from the ROM and from fast
| RAM, with exceptions.  The bench's register $F00004 gets 0 if all is well, else the number of the check.
| Written for this project.
        .equ    CIAA,   0xBFE001
        .equ    BENCH,  0xF00000
        .equ    FAST,   0x08020000
        .equ    FDATA,  0x08040000
        .equ    CDATA,  0x00030000
        .macro  OK n
        beq.s   9f
        move.w  #\n,%d7
        bra     bad
9:
        .endm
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
        lea     test(%pc),%a0                   | a copy of everything from `test' on in fast RAM
        lea     FAST,%a1
        move.w  #(testend-test)/4,%d0
1:      move.l  (%a0)+,(%a1)+
        dbra    %d0,1b
        moveq   #0,%d7
        bsr     test
        jsr     FAST
        moveq   #1,%d0                          | and with the instruction cache on
        movec   %d0,%cacr
        jsr     FAST
done:   move.w  #0,BENCH+4
1:      bra.s   1b

        .balign 4
test:   lea     buserr(%pc),%a0
        move.l  %a0,0x08
        lea     divzero(%pc),%a0
        move.l  %a0,50*4
        | ---- CPU space
        moveq   #7,%d0
        movec   %d0,%sfc
        movec   %d0,%dfc
        lea     places(%pc),%a4
        move.l  %sp,%a3
1:      move.l  (%a4)+,%a0
        cmp.l   #-1,%a0
        beq   5f
        move.l  #0x12345678,(%a0)
        lea     2f(%pc),%a2
        moveq   #0,%d5
        moves.l (%a0),%d1
2:      cmp.l   #0xBE,%d5                       | a read gets a bus error, with this address and function code 7
        OK      1
        cmp.l   %a0,%d6
        OK      2
        and.w   #0x0107,%d4
        cmp.w   #0x0107,%d4
        OK      3
        lea     3f(%pc),%a2
        moveq   #0,%d5
        moves.w %d0,(%a0)                       | so does a write (it is reported late)
        nop
        nop
        nop
3:      cmp.l   #0xBE,%d5
        OK      4
        lea     4f(%pc),%a2
        moveq   #0,%d5
        moves.b %d0,3(%a0)
        nop
        nop
        nop
4:      cmp.l   #0xBE,%d5
        OK      5
        cmp.l   #0x12345678,(%a0)               | and Chip RAM is as it was
        OK      6
        bra   1b
        | (the other function codes still reach memory)
5:      moveq   #5,%d0
        movec   %d0,%sfc
        movec   %d0,%dfc
        moves.l (%a4),%d1
        lea     0x22000,%a0
        moves.l %d7,(%a0)
        tst.l   (%a0)
        OK      7

        | ---- arithmetic
        lea     FDATA,%a0
        bsr.s   sums
        lea     CDATA,%a0
        bsr.s   sums
        lea     CDATA+2,%a0
        bsr.s   sums
        rts

sums:   fmove.l #0,%fpcr
        fmove.x one(%pc),%fp0
        fdiv.b  #3,%fp0
        fmove.x %fp0,(%a0)
        cmp.l   #0x3FFD0000,(%a0)
        OK      10
        cmp.l   #0xAAAAAAAA,4(%a0)
        OK      11
        cmp.l   #0xAAAAAAAB,8(%a0)
        OK      12
        fsqrt.w #2,%fp1
        fmovem.x %fp0-%fp1,16(%a0)
        cmp.l   #0xB504F333,32(%a0)
        OK      13
        cmp.l   #0xF9DE6484,36(%a0)
        OK      14
        | the sum of n * n for n = 1 to 100, through memory in double precision: 338,350
        fmove.b #0,%fp2
        fmove.d %fp2,(%a0)
        moveq   #100,%d1
1:      fmove.l %d1,%fp3
        fmul.x  %fp3,%fp3
        fadd.d  (%a0),%fp3
        fmove.d %fp3,(%a0)
        subq.l  #1,%d1
        bne.s   1b
        fcmp.l  #338350,%fp3
        fbne    2f
        fmove.l (%a0),%fp4                      | (the double's first long word as an integer: something else)
        fmove.l %fp3,%d2
        cmp.l   #338350,%d2
        OK      15
        bra.s   3f
2:      tst.l   %sp
        OK      16
3:      fmovem.x %fp0-%fp7,-(%sp)               | saved, spoilt, put back
        fmove.b #7,%fp0
        fmove.b #7,%fp3
        fmovem.x (%sp)+,%fp0-%fp7
        fcmp.d  (%a0),%fp3
        fseq    %d3
        cmp.b   #0xFF,%d3
        OK      17
        | ---- a divide by zero with its trap on: taken at the next instruction, the handler saves and restores
        moveq   #0,%d5
        fmove.l #0x0400,%fpcr
        fmove.b #1,%fp5
        fdiv.b  #0,%fp5
        fnop
        cmp.l   #0xD0,%d5
        OK      18
        fmove.l #0,%fpcr
        rts

buserr: move.l  16(%sp),%d6                     | the fault's address
        move.w  10(%sp),%d4                     | the status word
        move.w  #0xBE,%d5
        move.l  %a3,%sp
        jmp     (%a2)
divzero: addi.l #0xD0,%d5
        fsave   -(%sp)
        bset    #3,56(%sp)
        frestore (%sp)+
        rte
bad:    move.w  %d7,BENCH+4
1:      bra.s   1b
        .balign 4
one:    .long   0x3FFF0000,0x80000000,0
places: .long   0x22000,0x2201C,0x20000,0x2E004,0x10000,-1
        .long   0
        .balign 4
testend:
