| tb/mmu30/gw.s: two orders of events around the MMU block that need a table search at the right moment, as a
| directed program for the bench of the core with its block (tb_p30), translating under an identity mapping.
| Since the function code is in the translation cache's index (O-180) a page's code and data have entries of
| their own and searches are rare, so the adapter's test ROM and the IDE board's programs no longer reach
| these two by themselves.
|
| Part 1 (docs/MMU_SPEC.md 12.3, "the order of a write and a later fetch"): a word of code is written to a
|   page that has an entry for fetches and none for data, and is run at once.  The write waits for a search
|   of the tables; the fetch must not pass it.  The word is MOVEQ #n,D0 with another n each time.
| Part 2 (11.3, a guess that comes true around the block's refusal): a branch that the predictor has learned
|   jumps to a page whose entry for fetches has just been flushed.  The guessed fetch is refused; the guess
|   comes true a few clocks sooner or later, by what stands in front of the branch (eight forms) and by the
|   memory's waits (run with -w 3 too).  Every jump must arrive.
| It ends with status 0, or 1 or 2 for the part that failed; a core that stops fetching does not end.
        .equ    DEV,0x7F000000
        .equ    TBL,0x20000
        .equ    QX,0x100000             | part 1's page
        .equ    TG,0x180000             | part 2's page
        .equ    N1,400
        .equ    N2,4000
        .text
vec:    .long   0xF8000, start
        .rept   254
        .long   bad
        .endr
bad:    move.l  #0xEE,DEV+4
        bra.s   bad
fail:   move.l  %d6,DEV+4
1:      bra.s   1b
start:  | a table of 256 page descriptors (early termination, U and M set): every address is its own
        lea     TBL,%a1
        moveq   #0x19,%d0
1:      move.l  %d0,(%a1)+
        addi.l  #0x01000000,%d0
        bcc.s   1b
        lea     crp1(%pc),%a0
        .word   0xF010,0x4C00           | pmove (a0),crp
        lea     tc1(%pc),%a0
        .word   0xF010,0x4000           | pmove (a0),tc: translation on
        | ---- part 1 ----
        moveq   #1,%d6
        lea     QX,%a2
        move.w  #0x4ED5,2(%a2)          | jmp (a5) behind the word that changes
        lea     p1r(%pc),%a5
        move.l  #N1,%d7
p1:     moveq   #6,%d1
        .word   0xF012,0x2209           | ploadr d1,(a2): the page has its entry for fetches
        moveq   #5,%d1
        .word   0xF012,0x38E9           | pflush d1,#7,(a2): and none for data
        moveq   #0x7F,%d2
        and.l   %d7,%d2
        move.w  %d2,%d0
        ori.w   #0x7000,%d0             | moveq #n,d0
        move.w  %d0,(%a2)               | the write: a search of the tables first
        jmp     (%a2)                   | the fetch of what it wrote
p1r:    cmp.l   %d2,%d0
        bne.s   fail
        subq.l  #1,%d7
        bne.s   p1
        | ---- part 2 ----
        moveq   #2,%d6
        lea     TG,%a2
        move.l  #0x52854ED5,(%a2)       | addq.l #1,d5; jmp (a5)
        lea     dat(%pc),%a0
        lea     p2r(%pc),%a5
        lea     vtab(%pc),%a4
        moveq   #0,%d5
        moveq   #7,%d3
        move.l  #N2,%d7
p2:     moveq   #6,%d1
        .word   0xF012,0x38E9           | pflush d1,#7,(a2): the target page has no entry for fetches
        moveq   #7,%d0
        and.l   %d7,%d0
        movea.l (%a4,%d0.w*4),%a1
        move.l  #100000,%d2
        jmp     (%a1)
v0:     moveq   #1,%d0
        bne.l   TG
v1:     tst.l   (%a0)
        bne.l   TG
v2:     tst.l   (%a0)
        tst.l   (%a0)
        bne.l   TG
v3:     move.l  %d0,4(%a0)
        tst.l   (%a0)
        bne.l   TG
v4:     divu.w  %d3,%d2
        bne.l   TG
v5:     mulu.w  %d3,%d2
        tst.l   (%a0)
        bne.l   TG
v6:     tst.l   (%a0)
        tst.l   (%a0)
        tst.l   (%a0)
        bne.l   TG
v7:     addq.l  #1,4(%a0)
        moveq   #1,%d0
        bne.l   TG
p2r:    subq.l  #1,%d7
        bne.s   p2
        cmpi.l  #N2,%d5
        bne     fail
        move.l  #0,DEV+4
2:      bra.s   2b
        .balign 4
crp1:   .long   0x80000002,TBL          | a table of short descriptors
tc1:    .long   0x80C08C00              | E set; pages of 4 KB, 8 and 12 index bits
dat:    .long   0x12345678,0
vtab:   .long   v0,v1,v2,v3,v4,v5,v6,v7
