| A small ROM for the IDE board (row A12, docs/IDE_SPEC.md): the program tb/ide/fw/idetest.c copied to fast
| RAM and called once.  Its result goes to the bench's register $F00004 (0: all good).  Written for this project.
        .equ    CIAA,   0xBFE001
        .equ    BENCH,  0xF00000
        .equ    LOAD,   0x08010000
        .equ    STACK,  0x080F0000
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
        lea     bin(%pc),%a0
        lea     LOAD,%a1
        move.l  #(binend-bin+3)/4,%d0
1:      move.l  (%a0)+,(%a1)+
        subq.l  #1,%d0
        bne.s   1b
        lea     STACK,%sp
        jsr     LOAD
        move.w  %d0,BENCH+4
1:      bra.s   1b
        .balign 4
bin:    .incbin "load.bin"
binend:
        .balign 4
