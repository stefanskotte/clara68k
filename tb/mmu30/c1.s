| tb/mmu30/c1.s: PTEST's address register (C-1 of docs/MMU_SPEC.md section 15; the chip's case Q13.1), a directed
| program for the bench of the core with its MMU block (tb_p30).  It ends with status 0, or with the number of the
| check that failed.
|   1  PMOVE of a root pointer of type 0 takes the configuration exception (and loads the register)
|   2  PTESTR of level 7 with A1 then leaves A1 as it was          3  and MMUSR is 0
|   4  with a valid root pointer A1 is written: the address of the descriptor the search fetched
|   5  MMUSR then is $0201                                          6  the same for another index of the table
|   7  PTESTR of level 7 without an address register writes none
        .equ    DEV,0x7F000000
        .equ    TBL,0x20000
        .text
vec:    .long   0xF8000, start
        .rept   54
        .long   bad
        .endr
        .long   cfg                     | vector 56: the MMU configuration exception
        .rept   199
        .long   bad
        .endr
bad:    move.l  #0xEE,DEV+4
        bra.s   bad
cfg:    addq.l  #1,%d7                  | (format $2: the PC on the stack is the next instruction's)
        rte
fail:   move.l  %d0,DEV+4
        bra.s   fail
start:  moveq   #0,%d7
        lea     buf(%pc),%a3
        lea     crp0(%pc),%a0
        .word   0xF010,0x4C00           | pmove (a0),crp
        moveq   #1,%d0
        cmp.l   #1,%d7
        bne     fail
        move.l  #0xA1A1A1A1,%a1
        lea     0x123456,%a2
        .word   0xF012,0x9F35           | ptestr #5,(a2),#7,a1
        moveq   #2,%d0
        cmp.l   #0xA1A1A1A1,%a1
        bne     fail
        .word   0xF013,0x6200           | pmove mmusr,(a3)
        moveq   #3,%d0
        tst.w   (%a3)
        bne     fail
        | a table of 256 page descriptors (early termination), TC without E, a valid root pointer
        lea     TBL,%a1
        moveq   #0x19,%d0
1:      move.l  %d0,(%a1)+
        addi.l  #0x01000000,%d0
        bcc.s   1b
        lea     tc0(%pc),%a0
        .word   0xF010,0x4000           | pmove (a0),tc
        lea     crp1(%pc),%a0
        .word   0xF010,0x4C00           | pmove (a0),crp
        move.l  #0xA1A1A1A1,%a1
        .word   0xF012,0x9F35           | ptestr #5,(a2),#7,a1
        moveq   #4,%d0
        cmp.l   #TBL,%a1
        bne     fail
        .word   0xF013,0x6200
        moveq   #5,%d0
        move.w  (%a3),%d1
        cmp.w   #0x0201,%d1             | M (the descriptor has it) and one level
        bne     fail
        lea     0x05123456,%a2
        .word   0xF012,0x9F35
        moveq   #6,%d0
        cmp.l   #TBL+20,%a1
        bne     fail
        move.l  #0xA1A1A1A1,%a1
        .word   0xF012,0x9E15           | ptestr #5,(a2),#7
        moveq   #7,%d0
        cmp.l   #0xA1A1A1A1,%a1
        bne     fail
        cmp.l   #1,%d7
        bne     fail
        move.l  #0,DEV+4
2:      bra.s   2b
        .balign 4
crp0:   .long   0x80000000,TBL          | type 0
crp1:   .long   0x80000002,TBL          | a table of short descriptors
tc0:    .long   0x00C08C00              | E clear; pages of 4 KB, 8 and 12 index bits
buf:    .long   0
