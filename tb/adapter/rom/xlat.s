| tb/adapter/rom/xlat.s: the 68030's faster form of translation, on the whole design (row A20, session S9 of
| docs/MMU_SPEC.md section 16; the cases of sections 12.5 and 14).  Written for this project.
|
| The faster form lets the two caches answer a read or a fetch by themselves, before the MMU block has translated
| it, when the line is a recent line that carries a mark: "the block has brought an access to this line, its page
| is mapped onto itself, and this address space may read it".  This program runs with translation tables of its
| own in which some pages are NOT mapped onto themselves, and asks for every case in which an answer from a mark
| would be the wrong one.  Its must-fail copies are tb/mmu30/mutants_s9.sh.
|
|   1xx  the physical index: a logical page M on the physical page L, the logical page L on the physical page P.
|        After a read through M the cache has L's line among its recent ones; a read of the logical L must not be
|        answered from it.  The same for fetches.
|   2xx  the recent lines when the translation changes: a page X mapped onto itself is read and executed (its lines
|        get their marks), then X is mapped onto Y and the entry is removed in each of the ways there are (PFLUSHA,
|        PFLUSH with an address, a load of TC, of a root pointer, of a transparent translation register).
|   3xx  an access over two lines, the second in the next page, which is mapped elsewhere; and over two lines of
|        one page.  Code that runs over the end of its page into a page that is mapped elsewhere (the instruction
|        cache looks the next line up ahead of the program).
|   4xx  writes beside marked lines: read back at once, through a second logical address, and into code.
|   5xx  the address space: the supervisor's tables map X onto itself and the user's map it onto Y (SRE); a mark
|        made by one must not answer the other.  MOVES with the user's function code from supervisor state.
|   58x  function codes that share the two bits a mark keeps: with a table by function code (TC's FCL) X is itself
|        for every function code but 3, for which it is Y; MOVES with function code 3 must read Y.  Then X
|        transparent for function code 1 only and Y in the tables.
|   6xx  translation off again: X is X.
|   7xx  (S9b) the data port's answers that the MMU block makes or holds back (its own bus error, a search's
|        answers, the first part of an access over a page's end): each fault once, and the bytes already read.
|        715, 716: a fetch's bus error is not the data port's (a jump to where the bus answers with a bus error;
|        a fetch ahead of the program that ends in one while a read waits for the bus).
|        Its must-fail copies are tb/mmu30/mutants_s9b.sh.
|   8xx  (P1) the block's last pages (docs/MMU_SPEC.md 12.5.3): a page that the block has found mapped onto itself
|        is let through from then on as it is.  A write to such a page that only reads have passed sets the page's
|        M (801 to 805) and is refused where the page may not be written (806 to 811); a change of the translation
|        takes the pages away, for data (812 to 820) and for fetches (821 to 826); the page beside one of them is
|        not one of them (827 to 834); an access over the end of one into a page mapped elsewhere (835 to 837); a
|        page of the supervisor's is not the user's (838 to 846).  Its must-fail copies are tb/mmu30/mutants_p1.sh.
| The failure code (register $F00004) is the number of the check that failed, counted in D7 from the group's base.
        .equ    BENCH,  0xF00000
        .equ    CIAA,   0xBFE001
        .equ    TA,     0x08500000      | level A, the supervisor's and the common one (256 entries of 16 MB)
        .equ    TAU,    0x08501000      | level A of the user's tables (group 5)
        .equ    TAF,    0x08503000      | the table by function code (group 58x)
        .equ    TB,     0x08504000      | level B for $08xxxxxx (4096 pages of 4 KB)
        .equ    TBU,    0x08508000      | the user's level B
        .equ    PL,     0x08400000
        .equ    PP,     0x08401000
        .equ    PM,     0x08402000
        .equ    PX,     0x08410000
        .equ    PY,     0x08411000
        .equ    PZ,     0x08412000
        .equ    EL,     TB+0x1000       | the descriptors of the pages above
        .equ    EM,     TB+0x1008
        .equ    EX,     TB+0x1040
        .equ    EY,     TB+0x1044
        .equ    EZ,     TB+0x1048
        .equ    EXU,    TBU+0x1040
        .equ    PQ,     0x08420000      | code runs from the end of Q into R
        .equ    PR,     0x08421000
        .equ    PS,     0x08422000
        .equ    ER,     TB+0x1084
        .equ    PD,     0x19            | a page descriptor: U and M set already

        | a long word read four times (the first is the block's, the others may be answered from a mark)
        .macro  RD4 addr, val
        .rept   4
        addq.w  #1,%d7
        move.l  \addr,%d0
        cmp.l   #\val,%d0
        bne     bad
        .endr
        .endm
        | (group 8) one read, and one call, each a check
        .macro  RD1 addr, val
        addq.w  #1,%d7
        move.l  \addr,%d0
        cmp.l   #\val,%d0
        bne     bad
        .endm
        .macro  CALL1 addr, n
        addq.w  #1,%d7
        jsr     \addr
        cmp.l   #\n,%d0
        bne     bad
        .endm
        .macro  PLANT addr, n           | moveq #n,d0 ; rts
        move.l  #0x70004E75+(\n<<16),\addr
        .endm
        | a write that must end in a bus error (the handler of group 7 counts it in D5)
        .macro  WRBAD addr, count
        addq.w  #1,%d7
        lea     1f(%pc),%a6
        move.l  %d7,\addr
        nop
        bra     bad
1:      cmp.w   #\count,%d5
        bne     bad
        .endm
        | the page's routine called three times: it returns the page's number
        .macro  CALL page, n
        .rept   3
        addq.w  #1,%d7
        jsr     \page+0x100
        cmp.l   #\n,%d0
        bne     bad
        .endr
        .endm
        .macro  BOTH page, n
        RD4     \page+4,0x11111111*\n
        CALL    \page,\n
        RD4     \page+0x24,0x11111111*\n
        .endm
        | the ways an entry is removed
        .macro  FLUSH kind
        .if     \kind == 0
        pflusha
        .endif
        .if     \kind == 1
        lea     PX,%a0
        pflush  #0,#0,(%a0)
        .endif
        .if     \kind == 2
        lea     tc_on(%pc),%a0
        pmove   (%a0),%tc
        .endif
        .if     \kind == 3
        lea     root(%pc),%a0
        pmove   (%a0),%crp
        .endif
        .if     \kind == 4
        lea     tc_off(%pc),%a0
        pmove   (%a0),%tc
        nop
        lea     tc_on(%pc),%a0
        pmove   (%a0),%tc
        .endif
        .endm
        .macro  ROUND kind
        move.l  #PX+PD,EX
        FLUSH   \kind
        BOTH    PX,4
        move.l  #PY+PD,EX
        FLUSH   \kind
        BOTH    PX,5
        BOTH    PY,5
        .endm

        .text
rom:    .long   0x00040000
        .long   start
start:  move.w  #0x2700,%sr
        move.b  #0x03,CIAA+0x200        | the overlay off: Chip RAM at 0
        move.b  #0x02,CIAA
        lea     0x40000,%sp
        lea     8.w,%a0                 | every exception is a failure, but trap 0
        lea     exc(%pc),%a1
        moveq   #61,%d0
1:      move.l  %a1,(%a0)+
        dbra    %d0,1b
        lea     trap0(%pc),%a1
        move.l  %a1,0x80.w
        moveq   #0,%d7

        | the pages, written with translation off: page n has n in every long word and a routine that returns n
        lea     pages(%pc),%a2
2:      move.l  (%a2)+,%d1
        beq.s   3f
        move.l  (%a2)+,%a0
        bsr     fill
        bra.s   2b
3:
        | the tables: every 16 MB onto itself, $08xxxxxx by pages
        lea     TA,%a0
        moveq   #PD,%d0
4:      move.l  %d0,(%a0)+
        addi.l  #0x01000000,%d0
        bcc.s   4b
        move.l  #TB+0x0A,TA+8*4
        lea     TB,%a0
        move.l  #0x08000000+PD,%d0
        move.w  #4095,%d1
5:      move.l  %d0,(%a0)+
        addi.l  #0x1000,%d0
        dbra    %d1,5b
        move.l  #PP+PD,EL               | the logical L is the physical P
        move.l  #PL+PD,EM               | the logical M is the physical L
        lea     root(%pc),%a0
        pmove   (%a0),%crp
        pmove   (%a0),%srp
        lea     tc_on(%pc),%a0
        pmove   (%a0),%tc

        | ---- 1: the physical index
        move.w  #0x100,%d7
        BOTH    PM,1                    | L's lines are now among the recent ones, by the block's own accesses
        BOTH    PL,2
        BOTH    PP,2
        BOTH    PL,2
        BOTH    PM,1
        BOTH    PP,2
        BOTH    PM,1
        BOTH    PL,2

        | ---- 2: the translation changes
        move.w  #0x200,%d7
        ROUND   0
        ROUND   1
        ROUND   2
        ROUND   3
        ROUND   4
        | a transparent translation register over the tables' X on Y, and away again
        lea     tt_on(%pc),%a0
        pmove   (%a0),%tt0
        BOTH    PX,4
        lea     tt_off(%pc),%a0
        pmove   (%a0),%tt0
        BOTH    PX,5
        lea     tt_on(%pc),%a0
        pmove   (%a0),%tt1
        BOTH    PX,4
        lea     tt_off(%pc),%a0
        pmove   (%a0),%tt1
        BOTH    PX,5
        move.l  #PX+PD,EX
        pflusha

        | ---- 3: an access over two lines
        move.w  #0x300,%d7
        move.l  #0xA1A2A3A4,PX+0xFFC
        move.l  #0xB1B2B3B4,PY
        move.l  #0xC1C2C3C4,PZ
        move.l  #0xD1D2D3D4,PX+0x0C
        move.l  #0xE1E2E3E4,PX+0x10
        RD4     PX+0xFFC,0xA1A2A3A4
        RD4     PY,0xB1B2B3B4
        RD4     PX+0xFFE,0xA3A4B1B2     | both lines have their marks, and both pages are mapped onto themselves
        RD4     PX+0x0C,0xD1D2D3D4
        RD4     PX+0x0E,0xD3D4E1E2      | two lines of one page
        RD4     PX+0x10,0xE1E2E3E4
        RD4     PX+0x0E,0xD3D4E1E2
        move.l  #PZ+PD,EY               | the next page is now Z
        pflusha
        RD4     PX+0xFFC,0xA1A2A3A4
        RD4     PX+0xFFE,0xA3A4C1C2
        RD4     PX+0xFFD,0xA2A3A4C1
        addq.w  #1,%d7
        move.w  PX+0xFFF,%d0
        cmp.w   #0xA4C1,%d0
        bne     bad
        RD4     PX+0xFFE,0xA3A4C1C2
        move.l  #PY+PD,EY
        pflusha
        RD4     PX+0xFFE,0xA3A4B1B2

        | code over the end of a page: eight NOPs at the end of Q, and at the start of R and of S a routine each
        move.w  #0x380,%d7
        lea     PQ+0xFF0,%a0
        moveq   #7,%d0
1:      move.w  #0x4E71,(%a0)+
        dbra    %d0,1b
        move.l  #0x70214E75,PR          | moveq #$21,d0 ; rts
        move.l  #0x70224E75,PS          | moveq #$22,d0 ; rts
        .rept   4
        addq.w  #1,%d7
        jsr     PQ+0xFF0
        cmp.l   #0x21,%d0
        bne     bad
        .endr
        move.l  #PS+PD,ER               | the page behind Q is now S
        pflusha
        .rept   4
        addq.w  #1,%d7
        jsr     PQ+0xFF0
        cmp.l   #0x22,%d0
        bne     bad
        addq.w  #1,%d7
        jsr     PQ+0xFF8
        cmp.l   #0x22,%d0
        bne     bad
        .endr
        addq.w  #1,%d7
        jsr     PS                      | S itself, and the physical R is still what it was
        cmp.l   #0x22,%d0
        bne     bad
        move.l  #PR+PD,ER
        pflusha
        .rept   2
        addq.w  #1,%d7
        jsr     PQ+0xFF0
        cmp.l   #0x21,%d0
        bne     bad
        .endr

        | ---- 4: writes beside marked lines
        move.w  #0x400,%d7
        RD4     PX+0x40,0x44444444
        move.l  #0x12345678,PX+0x40     | read back at once
        RD4     PX+0x40,0x12345678
        move.w  #0xABCD,PX+0x42
        RD4     PX+0x40,0x1234ABCD
        RD4     PP+0x40,0x22222222
        move.l  #0x0BADCAFE,PL+0x40     | the logical L is the physical P: the marked line of P shows it
        RD4     PP+0x40,0x0BADCAFE
        RD4     PL+0x40,0x0BADCAFE
        move.l  #0x600D600D,PP+0x40
        RD4     PL+0x40,0x600D600D
        CALL    PX,4
        move.w  #0x7009,PX+0x100        | into code that has just run: moveq #9,d0
        CALL    PX,9
        CALL    PP,2
        move.w  #0x7007,PL+0x100        | and through the other logical address
        CALL    PP,7
        CALL    PL,7
        move.w  #0x7004,PX+0x100
        move.w  #0x7002,PP+0x100
        CALL    PX,4
        CALL    PL,2
        | a write and a jump to its word at once, from fast RAM: "move.w d1,(a0) ; jmp (a0)" in four places of a line
        move.w  #0x480,%d7
        lea     PQ+0x200,%a1
        moveq   #7,%d0
1:      move.l  #0x30814ED0,(%a1)+      | move.w d1,(a0) ; jmp (a0)
        move.w  #0x4E71,(%a1)+          | nop
        dbra    %d0,1b
        lea     PX+0x100,%a0
        lea     PQ+0x200,%a2
        moveq   #7,%d6
2:      move.w  #0x7004,%d1             | once to bring the lines in (and their marks), then with a new word
        move.w  %d6,PQ+0x7F0            | (P1) a write to a third page before each: with the stack's it takes the
        jsr     (%a2)                   | place of X among the block's last pages (12.5.3), so the write to X is
        addq.w  #1,%d7                  | looked up in full and is inside the block when the jump's fetch comes
        cmp.l   #4,%d0
        bne     bad
        move.w  #0x7030,%d1
        add.w   %d6,%d1
        move.w  %d6,PQ+0x7F0
        jsr     (%a2)
        addq.w  #1,%d7
        moveq   #0x30,%d2
        add.w   %d6,%d2
        cmp.l   %d2,%d0
        bne     bad
        addq.l  #6,%a2
        dbra    %d6,2b
        move.w  #0x7004,PX+0x100

        | ---- 5: the address space
        move.w  #0x500,%d7
        lea     TA,%a0                  | the user's tables: a copy with X on Y
        lea     TAU,%a1
        move.w  #255,%d1
6:      move.l  (%a0)+,(%a1)+
        dbra    %d1,6b
        move.l  #TBU+0x0A,TAU+8*4
        lea     TB,%a0
        lea     TBU,%a1
        move.w  #4095,%d1
7:      move.l  (%a0)+,(%a1)+
        dbra    %d1,7b
        move.l  #PY+PD,EXU
        lea     rootu(%pc),%a0
        pmove   (%a0),%crp
        lea     tc_sre(%pc),%a0
        pmove   (%a0),%tc
        lea     0x3F000,%a0
        move.l  %a0,%usp
        moveq   #2,%d6
8:      BOTH    PX,4                    | the supervisor's X
        BOTH    PP,2
        lea     9f(%pc),%a6             | to user state
        clr.w   -(%sp)
        pea     10f(%pc)
        clr.w   -(%sp)
        rte
10:     BOTH    PX,5                    | the user's X is Y
        BOTH    PP,2
        BOTH    PY,5
        trap    #0
9:      move.w  #0x2700,%sr
        BOTH    PY,5
        moveq   #1,%d0                  | MOVES with the user's function code: the user's tables
        movec   %d0,%sfc
        lea     PX+4,%a0
        .rept   3
        addq.w  #1,%d7
        moves.l (%a0),%d0
        cmp.l   #0x55555555,%d0
        bne     bad
        addq.w  #1,%d7
        move.l  (%a0),%d0
        cmp.l   #0x44444444,%d0
        bne     bad
        .endr
        moveq   #5,%d0
        movec   %d0,%sfc
        .rept   3
        addq.w  #1,%d7
        moves.l (%a0),%d0
        cmp.l   #0x44444444,%d0
        bne     bad
        .endr
        dbra    %d6,8b
        lea     root(%pc),%a0
        pmove   (%a0),%crp
        lea     tc_on(%pc),%a0
        pmove   (%a0),%tc

        | ---- 58x: function codes 1 and 3 (and 5 and 7, 0 and 2, 4 and 6) share the two bits that a mark keeps
        move.w  #0x580,%d7
        lea     TAF,%a0                 | every function code has the common tables, but 3 has the user's of group 5
        moveq   #7,%d0
1:      move.l  #TA+0x0A,(%a0)+
        dbra    %d0,1b
        move.l  #TAU+0x0A,TAF+3*4
        lea     tc_off(%pc),%a0         | (off between the two loads: the root pointer and TC belong together)
        pmove   (%a0),%tc
        lea     rootf(%pc),%a0
        pmove   (%a0),%crp
        lea     tc_fcl(%pc),%a0
        pmove   (%a0),%tc
        lea     PX+4,%a0
        moveq   #3,%d6
1:      moveq   #1,%d0
        movec   %d0,%sfc
        .rept   3
        addq.w  #1,%d7
        moves.l (%a0),%d0
        cmp.l   #0x44444444,%d0
        bne     bad
        .endr
        moveq   #3,%d0
        movec   %d0,%sfc
        .rept   2
        addq.w  #1,%d7
        moves.l (%a0),%d0
        cmp.l   #0x55555555,%d0
        bne     bad
        .endr
        addq.w  #1,%d7
        move.l  (%a0),%d0               | the supervisor's own read
        cmp.l   #0x44444444,%d0
        bne     bad
        dbra    %d6,1b
        lea     tc_off(%pc),%a0
        pmove   (%a0),%tc
        lea     root(%pc),%a0
        pmove   (%a0),%crp
        lea     tc_on(%pc),%a0
        pmove   (%a0),%tc
        move.w  #0x5C0,%d7
        move.l  #PY+PD,EX               | X is Y in the tables
        pflusha
        lea     tt_fc1(%pc),%a0         | and itself for function code 1
        pmove   (%a0),%tt0
        lea     PX+4,%a0
        moveq   #3,%d6
1:      moveq   #1,%d0
        movec   %d0,%sfc
        .rept   3
        addq.w  #1,%d7
        moves.l (%a0),%d0
        cmp.l   #0x44444444,%d0
        bne     bad
        .endr
        moveq   #3,%d0
        movec   %d0,%sfc
        .rept   2
        addq.w  #1,%d7
        moves.l (%a0),%d0
        cmp.l   #0x55555555,%d0
        bne     bad
        .endr
        addq.w  #1,%d7
        move.l  (%a0),%d0               | the supervisor's own read: the tables
        cmp.l   #0x55555555,%d0
        bne     bad
        dbra    %d6,1b
        lea     tt_off(%pc),%a0
        pmove   (%a0),%tt0
        move.l  #PX+PD,EX
        pflusha

        | ---- 7 (S9b): the answers of the data port that the block makes or holds back.  The core gets its
        | acknowledge and its bus error from two registers of the adapter (b64_ports.v, O-242), which take the
        | block's gate in: the block's own bus error, at the end of a search (701, 707, 711, 714) and from an entry
        | (702, 708); a search's own answers, which are not the core's (714: a table that answers with a bus error);
        | the first part of an access over a page's end, which is not acknowledged (711, 712: the bytes already read
        | are in the frame's data input buffer).  Every fault is taken once (D5 counts them).
        move.w  #0x700,%d7
        lea     berr7(%pc),%a0
        move.l  %a0,8.w
        moveq   #0,%d5
        move.w  #0x5A5B,PY+0xFFE        | (the last word of Y, for 711)
        move.l  #0,EZ                   | Z is invalid
        pflusha
        addq.w  #1,%d7                  | 701: a read of Z: a bus error at the search's end
        lea     1f(%pc),%a6
        move.l  PZ+4,%d0
        bra     bad
1:      cmp.w   #1,%d5
        bne     bad
        addq.w  #1,%d7                  | 702: again without a flush: the failed search's entry refuses it
        lea     1f(%pc),%a6
        move.l  PZ+4,%d0
        bra     bad
1:      cmp.w   #2,%d5
        bne     bad
        move.l  #PZ+PD,EZ               | 703 to 706: Z is valid again
        pflusha
        RD4     PZ+4,0x66666666
        move.l  #PZ+PD+4,EZ             | Z may not be written
        pflusha
        addq.w  #1,%d7                  | 707: a write: a bus error at the search's end
        lea     1f(%pc),%a6
        move.l  %d7,PZ+8
        nop
        bra     bad
1:      cmp.w   #3,%d5
        bne     bad
        addq.w  #1,%d7                  | 708: again: the entry refuses it
        lea     1f(%pc),%a6
        move.l  %d7,PZ+8
        nop
        bra     bad
1:      cmp.w   #4,%d5
        bne     bad
        move.l  #PZ+PD,EZ
        pflusha
        addq.w  #1,%d7                  | 709: nothing was written
        cmp.l   #0x66666666,PZ+8
        bne     bad
        addq.w  #1,%d7                  | 710: and no bus error since
        cmp.w   #4,%d5
        bne     bad
        move.l  #0,EZ                   | Z is invalid, Y in front of it is not
        pflusha
        addq.w  #1,%d7                  | 711: a long word over the end of Y: its first two bytes are read and
        lea     1f(%pc),%a6             | not acknowledged, the second part gets the bus error
        moveq   #-1,%d4
        move.l  PY+0xFFE,%d0
        bra     bad
1:      cmp.w   #5,%d5
        bne     bad
        addq.w  #1,%d7                  | 712: the frame's data input buffer has the two bytes in their place
        swap    %d4
        cmp.w   #0x5A5B,%d4
        bne     bad
        move.l  #PZ+PD,EZ
        pflusha
        addq.w  #1,%d7                  | 713: the same read with both pages valid
        move.l  PY+0xFFE,%d0
        cmp.l   #0x5A5BC1C2,%d0             | (group 3 left $C1C2C3C4 at the start of Z)
        bne     bad
        move.l  #0x00F10002,TA+0x0A*4   | $0Axxxxxx through a table at $F10000, where the bus answers with BERR
        pflusha
        addq.w  #1,%d7                  | 714: one bus error, the block's at the search's end
        lea     1f(%pc),%a6
        move.l  0x0A000010,%d0
        bra     bad
1:      cmp.w   #6,%d5
        bne     bad
        addq.w  #1,%d7                  | 715: a fetch from where the bus answers with a bus error: it is the fetch's own,
        lea     1f(%pc),%a6             | and the data port's registers for the core must not show it
        jmp     0xF10000
1:      cmp.w   #7,%d5
        bne     bad
        | 716: a fetch ahead of the program that ends in a bus error while a read of the data port waits for the bus.
        | R is on the page where the bus answers with a bus error; the last words of Q read a CIA register (a long
        | bus cycle) and leave.  The words of R are fetched ahead and never used: no bus error is taken, and the
        | fetch's bus error must not be taken for the waiting read's.
        move.l  #0x00F10000+PD,ER
        pflusha
        move.l  #0x103900BF,PQ+0xFF8    | move.b $BFE001,d0
        move.l  #0xE0014ED6,PQ+0xFFC    | jmp (a6)
        move.l  #0x4C412002,%d0         | divu.l d1,d2: in front of the read, none to six of them, so that the read
        lea     PQ+0xFE0,%a0            | asks at different moments of the fetch's bus cycle
        moveq   #5,%d2
2:      move.l  %d0,(%a0)+
        dbra    %d2,2b
        addq.w  #1,%d7
        moveq   #1,%d1
        lea     PQ+0xFE0,%a1
        moveq   #6,%d3
2:      lea     1f(%pc),%a6
        jmp     (%a1)
1:      addq.l  #4,%a1
        dbra    %d3,2b
        cmp.w   #7,%d5
        bne     bad
        move.l  #PR+PD,ER
        move.l  #0x0A000000+PD,TA+0x0A*4
        pflusha
        lea     exc(%pc),%a0
        move.l  %a0,8.w

        | ---- 8 (P1): the block's last pages.  A page gets among them when an access to it finds its entry in the
        | translation cache (not at the end of a search), so each case reads, writes or calls three different lines
        | of the page first: a search, an entry found (the page is now one of the last), and one let through.
        move.w  #0x800,%d7
        lea     berr7(%pc),%a0
        move.l  %a0,8.w
        move.l  #0x81818181,PX+0x440
        move.l  #0x82828282,PX+0x480
        move.l  #0x83838383,PX+0x4C0
        move.l  #0x85858585,PX+0x4C4
        move.l  #0x91919191,PZ+0x440
        move.l  #0x92929292,PZ+0x480
        move.l  #0x93939393,PZ+0x4C0
        move.l  #0x95959595,PZ+0x4C4
        move.l  #0xA1A1A1A1,PY+0x440
        PLANT   PX+0x200,0x31
        PLANT   PX+0x240,0x32
        PLANT   PX+0x280,0x33
        PLANT   PX+0x2C0,0x34
        PLANT   PY+0x200,0x41
        PLANT   PY+0x240,0x42
        PLANT   PY+0x280,0x43
        PLANT   PY+0x2C0,0x44
        PLANT   PZ+0x200,0x51
        | 801 to 805: a write behind reads sets M
        move.l  #PX+0x09,EX             | X with U and without M
        pflusha
        RD1     PX+0x440,0x81818181
        RD1     PX+0x480,0x82828282
        RD1     PX+0x4C0,0x83838383
        move.l  #0x8A8A8A8A,PX+0x4C4
        addq.w  #1,%d7                  | 804
        btst    #4,EX+3
        beq     bad
        RD1     PX+0x4C4,0x8A8A8A8A
        | 806 to 811: a page that may not be written
        move.l  #PZ+PD+4,EZ
        pflusha
        RD1     PZ+0x440,0x91919191
        RD1     PZ+0x480,0x92929292
        RD1     PZ+0x4C0,0x93939393
        WRBAD   PZ+0x4C4,8              | 809
        WRBAD   PZ+0x4C4,9
        move.l  #PZ+PD,EZ
        pflusha
        RD1     PZ+0x4C4,0x95959595     | 811: nothing was written
        | 812 to 820: the pages go when the translation changes (data).  Z is written three times, then it may not
        | be written and its entry alone is removed; and X after a load of a root pointer
        move.l  #0x96969696,PZ+0x440
        move.l  #0x97979797,PZ+0x480
        move.l  #0x98989898,PZ+0x4C0
        RD1     PZ+0x440,0x96969696
        RD1     PZ+0x480,0x97979797
        RD1     PZ+0x4C0,0x98989898
        move.l  #PZ+PD+4,EZ
        lea     PZ,%a0
        pflush  #0,#0,(%a0)
        WRBAD   PZ+0x4C0,10             | 815
        move.l  #PZ+PD,EZ
        pflusha
        RD1     PZ+0x4C0,0x98989898
        RD1     PX+0x440,0x81818181
        RD1     PX+0x480,0x82828282
        RD1     PX+0x4C0,0x83838383
        move.l  #PY+PD,EX               | X is now Y
        lea     root(%pc),%a0
        pmove   (%a0),%crp
        RD1     PX+0x440,0xA1A1A1A1     | 820
        move.l  #PX+PD,EX
        pflusha
        | 821 to 826: the same for fetches
        CALL1   PX+0x200,0x31
        CALL1   PX+0x240,0x32
        CALL1   PX+0x280,0x33
        move.l  #PY+PD,EX
        lea     PX,%a0
        pflush  #0,#0,(%a0)
        CALL1   PX+0x2C0,0x44           | 824: a line that was never fetched, so nothing but the page could answer
        CALL1   PX+0x280,0x43
        move.l  #PX+PD,EX
        pflusha
        CALL1   PX+0x2C0,0x34
        | 827 to 834: the page beside one of the last pages is mapped elsewhere
        move.l  #PZ+PD,EY               | Y is now Z
        pflusha
        RD1     PX+0x440,0x81818181
        RD1     PX+0x480,0x82828282
        RD1     PX+0x4C0,0x83838383
        RD1     PY+0x440,0x96969696     | 830
        CALL1   PX+0x200,0x31
        CALL1   PX+0x240,0x32
        CALL1   PX+0x280,0x33
        CALL1   PY+0x200,0x51           | 834
        | 835 to 837: a long word over the end of X, which is one of the last pages, into Y, which is Z
        RD1     PX+0x480,0x82828282
        RD1     PX+0x4C0,0x83838383
        RD1     PX+0xFFE,0xA3A4C1C2     | 837
        move.l  #PY+PD,EY
        pflusha
        | 838 to 846: the supervisor's X is not the user's (the user's tables of group 5: X is Y)
        lea     rootu(%pc),%a0
        pmove   (%a0),%crp
        lea     tc_sre(%pc),%a0
        pmove   (%a0),%tc
        lea     0x3F000,%a0
        move.l  %a0,%usp
        CALL1   PX+0x200,0x31
        CALL1   PX+0x240,0x32
        CALL1   PX+0x280,0x33
        RD1     PX+0x440,0x81818181
        RD1     PX+0x480,0x82828282
        RD1     PX+0x4C0,0x83838383
        lea     9f(%pc),%a6             | to user state
        clr.w   -(%sp)
        pea     10f(%pc)
        clr.w   -(%sp)
        rte
10:     CALL1   PX+0x2C0,0x44           | 844
        RD1     PX+0x440,0xA1A1A1A1
        trap    #0
9:      move.w  #0x2700,%sr
        CALL1   PX+0x2C0,0x34           | 846
        lea     root(%pc),%a0
        pmove   (%a0),%crp
        lea     tc_on(%pc),%a0
        pmove   (%a0),%tc
        lea     exc(%pc),%a0
        move.l  %a0,8.w

        | ---- 6: translation off
        move.w  #0x600,%d7
        BOTH    PX,4
        move.l  #PY+PD,EX
        pflusha
        BOTH    PX,5
        lea     tc_off(%pc),%a0
        pmove   (%a0),%tc
        BOTH    PX,4
        BOTH    PL,1
        BOTH    PM,3
        BOTH    PP,2
        move.w  #0,BENCH+4
1:      bra.s   1b

trap0:  addq.l  #8,%sp
        jmp     (%a6)
| group 7's bus error: counted, the frame's data input buffer kept, the frame dropped, on at A6
berr7:  addq.w  #1,%d5
        move.l  0x2C(%sp),%d4
        lea     0x40000,%sp
        jmp     (%a6)
exc:    ori.w   #0x8000,%d7             | an exception nobody asked for
bad:    move.w  %d7,BENCH+4
        bra.s   bad

| page A0 filled with the number D1: 32 long words, and at $100 a routine that returns it
fill:   move.l  %d1,%d0
        mulu.l  #0x11111111,%d0
        moveq   #31,%d2
        move.l  %a0,%a1
1:      move.l  %d0,(%a1)+
        dbra    %d2,1b
        move.w  #0x7000,%d0
        or.b    %d1,%d0
        move.w  %d0,0x100(%a0)          | moveq #n,d0
        move.w  #0x4E75,0x102(%a0)      | rts
        rts

        .balign 4
pages:  .long   1,PL, 2,PP, 3,PM, 4,PX, 5,PY, 6,PZ, 0
root:   .long   0x80000002,TA
rootu:  .long   0x80000002,TAU
rootf:  .long   0x80000002,TAF
tc_on:  .long   0x80C08C00              | pages of 4 KB, 8 and 12 index bits
tc_sre: .long   0x82C08C00              | the same with the supervisor's root pointer
tc_fcl: .long   0x81C08C00              | the same with a table by function code in front
tc_off: .long   0x00C08C00
tt_on:  .long   0x08008107              | $08xxxxxx, reads and writes, every function code
tt_fc1: .long   0x08008110              | $08xxxxxx, reads and writes, function code 1 only
tt_off: .long   0
