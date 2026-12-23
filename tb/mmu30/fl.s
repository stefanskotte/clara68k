| tb/mmu30/fl.s: the translation cache's places and the function code (docs/MMU_SPEC.md section 7; O-180), a
| directed program for the bench of the core with its MMU block (tb_p30).  The instructions themselves, as the
| core decodes them and hands them to the block: PLOAD, PTEST of level 0 and every form of PFLUSH, against
| entries of one page under several function codes and of pages that share a place.  Translation stays off
| (TC's E clear): the three instructions work all the same (6.3).
| It runs the rows of the table at `tab` and ends with status 0, or with the number of the row (from 1) whose
| PTEST gave another MMUSR than the row expects.  A row is four words: what, function code, page, MMUSR's
| upper byte ($02: an entry, with M as the descriptor has it; $04: no entry).
        .equ    DEV,0x7F000000
        .equ    TBL,0x20000
        .equ    BASE,0x00800000         | page 0 of the table's rows; its nine index bits are 0
        .equ    LOAD,1
        .equ    PT,2
        .equ    FLA,3
        .equ    FLE7,4                  | PFLUSH with an address, mask 7 (one function code)
        .equ    FLE4,5                  | mask 4: supervisor or user
        .equ    FLE1,6                  | mask 1: data or program
        .equ    FLE3,7                  | mask 3: the two low bits
        .equ    FLE0,8                  | mask 0: every function code
        .equ    FLF7,9                  | PFLUSH by function code without an address, mask 7
        .text
vec:    .long   0xF8000, start
        .rept   254
        .long   bad
        .endr
bad:    move.l  #0xEE,DEV+4
        bra.s   bad
fail:   move.l  %d6,DEV+4
1:      bra.s   1b
start:  lea     buf(%pc),%a3
        | a table of 256 page descriptors (early termination, U and M set), TC without E, a valid root pointer
        lea     TBL,%a1
        moveq   #0x19,%d0
1:      move.l  %d0,(%a1)+
        addi.l  #0x01000000,%d0
        bcc.s   1b
        lea     tc0(%pc),%a0
        .word   0xF010,0x4000           | pmove (a0),tc
        lea     crp1(%pc),%a0
        .word   0xF010,0x4C00           | pmove (a0),crp
        lea     tab(%pc),%a4
        moveq   #0,%d6
loop:   addq.l  #1,%d6
        move.w  (%a4)+,%d0              | what
        move.w  (%a4)+,%d1              | the function code (the instructions take it from D1)
        moveq   #0,%d2
        move.w  (%a4)+,%d2              | the page
        move.w  (%a4)+,%d3              | MMUSR's upper byte
        moveq   #12,%d4
        lsl.l   %d4,%d2
        addi.l  #BASE+0x123,%d2
        movea.l %d2,%a2
        subq.w  #1,%d0
        bmi     done
        beq.s   o_load
        subq.w  #1,%d0
        beq.s   o_pt
        subq.w  #1,%d0
        beq.s   o_fla
        subq.w  #1,%d0
        beq.s   o_fle7
        subq.w  #1,%d0
        beq.s   o_fle4
        subq.w  #1,%d0
        beq.s   o_fle1
        subq.w  #1,%d0
        beq.s   o_fle3
        subq.w  #1,%d0
        beq.s   o_fle0
        .word   0xF000,0x30E9           | pflush d1,#7
        bra.s   loop
o_load: .word   0xF012,0x2209           | ploadr d1,(a2)
        bra.s   loop
o_pt:   .word   0xF012,0x8209           | ptestr d1,(a2),#0
        .word   0xF013,0x6200           | pmove mmusr,(a3)
        lsl.w   #8,%d3
        cmp.w   (%a3),%d3
        bne     fail
        bra.s   loop
o_fla:  .word   0xF000,0x2400           | pflusha
        bra.s   loop
o_fle7: .word   0xF012,0x38E9           | pflush d1,#7,(a2)
        bra.s   loop
o_fle4: .word   0xF012,0x3889           | pflush d1,#4,(a2)
        bra     loop
o_fle1: .word   0xF012,0x3829           | pflush d1,#1,(a2)
        bra     loop
o_fle3: .word   0xF012,0x3869           | pflush d1,#3,(a2)
        bra     loop
o_fle0: .word   0xF012,0x3809           | pflush d1,#0,(a2)
        bra     loop
done:   move.l  #0,DEV+4
2:      bra.s   2b
        .balign 4
crp1:   .long   0x80000002,TBL          | a table of short descriptors
tc0:    .long   0x00C08C00              | E clear; pages of 4 KB, 8 and 12 index bits
buf:    .long   0
        .macro  row what,fc=0,page=0,sr=0
        .word   \what,\fc,\page,\sr
        .endm
        .macro  four                    | the page's entries under the four function codes of a program
        row     LOAD,5
        row     LOAD,1
        row     LOAD,6
        row     LOAD,2
        .endm
        .macro  see s5,s1,s6,s2
        row     PT,5,0,\s5
        row     PT,1,0,\s1
        row     PT,6,0,\s6
        row     PT,2,0,\s2
        .endm
tab:    | one page under the four function codes has four entries (rows 1 to 8)
        four
        see     2,2,2,2
        | function codes that differ only in bit 1 share a place: 3 takes the place of 1 (9 to 12)
        row     LOAD,3
        row     PT,1,0,4
        row     PT,3,0,2
        row     LOAD,1
        | PFLUSH with an address and mask 7: that function code alone (13 to 17)
        row     FLE7,5
        see     4,2,2,2
        | mask 4 with a user function code: 1 and 2 go, 5 and 6 stay (18 to 23)
        row     LOAD,5
        row     FLE4,1
        see     2,4,2,4
        | mask 1 with a program function code: 2 and 6 go (24 to 30)
        row     LOAD,1
        row     LOAD,2
        row     FLE1,6
        see     2,2,4,4
        | mask 3: 5 and 1 go (31 to 37)
        row     LOAD,6
        row     LOAD,2
        row     FLE3,5
        see     4,4,2,2
        | mask 0: every function code (38 to 44)
        row     LOAD,5
        row     LOAD,1
        row     FLE0,7
        see     4,4,4,4
        | the page 128 further on under function code 1 has the place of this page under function code 2 (45 to 50)
        row     LOAD,2
        row     LOAD,1,128
        row     PT,2,0,4
        row     PT,1,128,2
        row     LOAD,2
        row     PT,1,128,4
        | PFLUSH with an address leaves another page's entry that is in one of the page's four places (51 to 55)
        row     LOAD,2,128              | (in the place of this page under function code 1)
        row     LOAD,5,128              | (in the place of this page under function code 6)
        row     FLE0,5
        row     PT,2,128,2
        row     PT,5,128,2
        row     PT,2,0,4
        | a flush of another page leaves this one; by function code without an address everything goes (57 to 64)
        row     LOAD,5
        row     LOAD,1,1
        row     FLE7,5,1
        row     PT,5,0,2
        row     PT,1,1,2
        row     FLF7,2
        row     PT,5,0,4
        row     PT,1,1,4
        | PFLUSHA (65 to 71)
        four
        row     FLA
        see     4,4,4,4
        row     0
