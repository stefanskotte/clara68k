| Directed test of the branch predictor (A14b, docs/ARCH.md section 22).
| The same binary runs on the Musashi oracle (tools/oracle/musashi_prog)
| and on the core (tb/tb_core -x); both print the log this program
| writes at $08020000, and the two logs must be equal.
|
| The predictor may only change when words are fetched, never what is
| executed.  So the program does what makes it guess, rightly and wrongly:
|   1  loops that end (a wrong "taken" at the exit) and are entered again
|   2  a branch that alternates
|   3  indirect jumps with changing targets (a wrong target)
|   4  subroutines called from several places, recursion deeper than the
|      return stack, RTD and RTR
|   5  code that changes under the table: a branch becomes no branch, the
|      inner word of a longer instruction, the opcode of an indexed mode,
|      a branch to another place; at both word positions of a long word
|   6  trace (T1 and T0), a trap, an illegal instruction and an interrupt
|      inside guessed paths
|   7  a bus error at a guessed target the program does not go to
|   8  loops of one and two instructions, at both alignments
|   9  a store into the target of a guessed jump, in front of the jump
|  10  a change of the memory map, a RESET and a change of mode in front of a
|      guessed jump

        .equ    IRQ,    0x08000300
        .equ    IMODE,  0x08000301
        .equ    FAULTI, 0x08000305
        .equ    BANK,   0x08000314      | the map of the window at WIN (tb/tb_core.cpp)
        .equ    WIN,    0x08034000
        .equ    LOGA,   0x08020000
        .equ    MSTACK, 0x08028000
        .equ    USTACK, 0x0802C000
        .equ    R,      0x08038000      | accesses from here up can be made to fault

        .macro  MARK n
        move.l  #0x4D000000+\n,(%a6)+
        .endm
        .macro  FRAME tag
        move.w  %sr,%d7
        move.l  #0xF0000000+\tag,(%a6)+
        move.w  %d7,(%a6)+
        move.w  (%sp),(%a6)+
        move.l  2(%sp),(%a6)+
        move.w  6(%sp),(%a6)+
        clr.w   (%a6)+
        .endm
        .macro  GOSR sr, target
        clr.w   -(%sp)
        pea     \target
        move.w  #\sr,-(%sp)
        rte
        .endm
        | copy a template to the code buffer
        .macro  PUT tpl, off
        lea     \tpl,%a0
        lea     smc+\off,%a1
        moveq   #(\tpl\()_end-\tpl)/2-1,%d5
1:      move.w  (%a0)+,(%a1)+
        dbra    %d5,1b
        .endm
        | run the code in the buffer three times with a count of n, and log what it left
        .macro  CALL off, n
        moveq   #2,%d6
2:      moveq   #\n,%d0
        jsr     smc+\off
        dbra    %d6,2b
        move.l  %d1,(%a6)+
        move.l  %d3,(%a6)+
        .endm
        .macro  SMC off
        PUT     tA, \off
        CALL    \off, 6
        PUT     tB, \off
        CALL    \off, 6
        PUT     tA, \off
        CALL    \off, 5
        PUT     tC, \off
        CALL    \off, 6
        PUT     tA, \off
        CALL    \off, 4
        PUT     tD, \off
        CALL    \off, 6
        PUT     tA, \off
        CALL    \off, 3
        PUT     tE, \off
        CALL    \off, 6
        PUT     tA, \off
        CALL    \off, 7
        .endm

        .macro  FLT off
        PUT     tF, \off
        CALL    \off, 6
        move.b  #255,FAULTI
        PUT     tB, \off
        CALL    \off, 6
        clr.b   FAULTI
        PUT     tF, \off
        CALL    \off, 5
        move.b  #255,FAULTI
        PUT     tC, \off
        CALL    \off, 6
        clr.b   FAULTI
        PUT     tF, \off
        CALL    \off, 4
        move.b  #255,FAULTI
        PUT     tD, \off
        CALL    \off, 6
        clr.b   FAULTI
        .endm

        .text
        .globl  run
run:    movem.l %d2-%d7/%a2-%a6,-(%sp)
        move.l  %sp,savesp
        lea     LOGA,%a6
        move.w  #0x2700,%sr
        lea     vtab,%a0
        move.w  #255,%d0
        lea     unexp,%a1
1:      move.l  %a1,(%a0)+
        dbra    %d0,1b
        lea     vtab,%a0
        move.l  #h_ill,4*4(%a0)
        move.l  #h_trace,9*4(%a0)
        move.l  #h_av3,27*4(%a0)
        move.l  #h_trap3,35*4(%a0)
        move.l  #h_trap4,36*4(%a0)
        movec   %a0,%vbr
        lea     MSTACK,%a0
        movec   %a0,%msp
        lea     USTACK,%a0
        move.l  %a0,%usp
        clr.b   IMODE
        clr.b   FAULTI
        clr.b   BANK

| ---- 1: loops that end and are entered again
        MARK    1
        moveq   #0,%d1
        moveq   #9,%d2
c1o:    moveq   #5,%d0
c1i:    addq.l  #1,%d1
        subq.l  #1,%d0
        bne.s   c1i
        add.l   %d2,%d1
        dbra    %d2,c1o
        move.l  %d1,(%a6)+
        moveq   #7,%d2
c1p:    moveq   #3,%d0
c1q:    add.l   %d0,%d1
        subq.l  #1,%d0
        bne.l   c1q             | the long form
        dbra    %d2,c1p
        move.l  %d1,(%a6)+

| ---- 2: a branch that alternates, and one with a period of three
        MARK    2
        moveq   #0,%d1
        moveq   #40,%d0
        moveq   #3,%d2
c2l:    btst    #0,%d0
        beq.s   c2a
        addq.l  #3,%d1
c2a:    addq.l  #1,%d1
        subq.l  #1,%d2
        bne.w   c2b
        moveq   #3,%d2
        add.l   %d0,%d1
c2b:    subq.l  #1,%d0
        bne.w   c2l
        move.l  %d1,(%a6)+

| ---- 3: indirect jumps with changing targets
        MARK    3
        moveq   #0,%d1
        moveq   #30,%d0
c3l:    move.l  %d0,%d2
        and.l   #3,%d2
        jmp     c3j(%pc,%d2.l*4)
c3j:    bra.w   c3a
        bra.w   c3b
        bra.w   c3c
        bra.w   c3d
c3a:    addq.l  #1,%d1
        bra.s   c3n
c3b:    addq.l  #2,%d1
        bra.s   c3n
c3c:    addq.l  #3,%d1
        bra.w   c3n
c3d:    addq.l  #4,%d1
c3n:    lea     c3t,%a0
        move.l  (%a0,%d2.l*4),%a1
        jmp     (%a1)
c3e:    add.l   %d1,%d1
        bra.s   c3m
c3f:    addq.l  #5,%d1
        bra.s   c3m
c3g:    subq.l  #1,%d1
c3m:    subq.l  #1,%d0
        bne.s   c3l
        move.l  %d1,(%a6)+

| ---- 4: subroutines from several places, recursion, RTD, RTR
        MARK    4
        moveq   #0,%d1
        moveq   #11,%d0
c4l:    bsr.s   c4s
        add.l   %d1,%d1
        jsr     c4s
        addq.l  #1,%d1
        bsr.w   c4s
        lea     c4s,%a0
        jsr     (%a0)
        bsr.l   c4s
        dbra    %d0,c4l
        move.l  %d1,(%a6)+
        moveq   #2,%d2
c4m:    moveq   #7,%d0
        bsr.w   c4r
        dbra    %d2,c4m
        move.l  %d1,(%a6)+
        moveq   #5,%d0
c4n:    move.l  %d0,-(%sp)
        bsr.w   c4d
        pea     c4o(%pc)
        move.w  %d0,-(%sp)
        bra.w   c4t
c4o:    move.w  %sr,%d2
        add.l   %d2,%d1
        dbra    %d0,c4n
        move.l  %d1,(%a6)+
        move.l  %sp,%d2
        sub.l   savesp,%d2
        move.l  %d2,(%a6)+
        bra.w   c5

c4s:    addq.l  #5,%d1
        rts
c4r:    addq.l  #1,%d1
        subq.l  #1,%d0
        beq.s   1f
        bsr.s   c4r
1:      add.l   %d0,%d1
        addq.l  #1,%d0
        rts
c4d:    add.l   4(%sp),%d1
        rtd     #4
c4t:    addq.l  #7,%d1
        rtr

| ---- 5: code that changes under the table
c5:     MARK    5
        moveq   #0,%d1
        moveq   #0,%d3
        lea     c5dat,%a2
        SMC     0
        MARK    6
        SMC     2
        MARK    7
        SMC     66

| ---- 6: trace, trap, illegal instruction and interrupt in guessed paths
        MARK    8
        moveq   #0,%d1
        moveq   #2,%d2
c6a:    moveq   #3,%d0          | the loop that is traced below, first as it is
c6b:    addq.l  #1,%d1
        subq.l  #1,%d0
        bne.s   c6b
        dbra    %d2,c6a
        move.l  %d1,(%a6)+
        MARK    9
        GOSR    0xA700, c6c     | T1: every instruction
c6c:    moveq   #3,%d0
        bra.w   c6b1
c6b1:   addq.l  #1,%d1
        subq.l  #1,%d0
        bne.s   c6b1
        move.w  #0x2700,%sr
        MARK    10
        moveq   #2,%d2
c6d:    moveq   #3,%d0          | the same shape for T0, trained first
c6e:    addq.l  #1,%d1
        subq.l  #1,%d0
        bne.s   c6e
        cmp.w   #1,%d2
        bne.s   c6f
        move.w  #0x6700,%sr     | T0 from the second round on: every change of flow
c6f:    dbra    %d2,c6d
        move.w  #0x2700,%sr
        move.l  %d1,(%a6)+
        MARK    11
        moveq   #5,%d0
c6g:    addq.l  #1,%d1
        trap    #3              | at the target of a guessed branch
        subq.l  #1,%d0
        beq.s   c6h
        .word   0x4AFC          | behind a branch that is guessed and not taken
        bra.s   c6g
c6h:    .word   0x4AFC
        move.l  %d1,(%a6)+
        MARK    12
        moveq   #5,%d0
c6i:    move.b  #3,IRQ
        nop
        move.w  #0x2000,%sr     | the interrupt comes in front of the guessed branch
        bra.s   c6j
        nop
c6j:    move.w  #0x2700,%sr
        addq.l  #1,%d1
        subq.l  #1,%d0
        bne.s   c6i
        moveq   #5,%d0
c6k:    move.w  #0x2700,%sr
        move.b  #3,IRQ
        addq.l  #2,%d1
        subq.l  #1,%d0
        beq.s   c6x
        move.w  #0x2000,%sr     | ... and in front of the loop's own branch
        bra.s   c6k
c6x:    clr.b   IRQ
        move.l  %d1,(%a6)+
        move.l  %d0,(%a6)+

| ---- 7: a bus error at a guessed target the program does not go to
        MARK    13
        lea     R,%a1
        move.w  #0x5281,(%a1)+  | addq.l #1,%d1
        move.w  #0x4E75,(%a1)+  | rts
        move.w  #0x4E71,(%a1)+
        move.w  #0x4E71,(%a1)+
        lea     R,%a2
        lea     c7b,%a3
        moveq   #11,%d0
c7l:    cmp.w   #5,%d0
        bne.s   1f
        move.b  #255,FAULTI     | every fetch up there faults from now on
        move.l  %a3,%a2         | ... and the program goes elsewhere
1:      jsr     (%a2)
        dbra    %d0,c7l
        clr.b   FAULTI
        move.l  %d1,(%a6)+
        | ... and the same when the instruction that was a jump there is none any more: it ends without a jump, it is
        | part of a longer instruction, it is an indexed mode.  The guessed target faults each time, and the program
        | never asks for it.
        lea     R,%a4
        lea     c5dat,%a2
        FLT     128
        FLT     162

| ---- 8: loops of one and two instructions
        MARK    14
        moveq   #3,%d2
c8o:    moveq   #9,%d0
        .balignw 4,0x4e71
c8a:    subq.l  #1,%d0          | the whole loop in one long word
        bne.s   c8a
        add.l   %d2,%d1
        moveq   #9,%d0
        .balignw 4,0x4e71
        nop
c8b:    addq.l  #1,%d1          | across two long words
        subq.l  #1,%d0
        bne.s   c8b
        moveq   #9,%d0
        .balignw 4,0x4e71
c8c:    dbra    %d0,c8c         | DBcc onto itself
        add.l   %d0,%d1
        moveq   #9,%d0
        .balignw 4,0x4e71
        nop
c8d:    dbra    %d0,c8d
        add.l   %d0,%d1
        moveq   #6,%d0
        .balignw 4,0x4e71
c8e:    addq.l  #1,%d1
        dbra    %d0,c8e
        nop
        moveq   #6,%d0
c8f:    addq.l  #1,%d1
        dbeq    %d0,c8f         | condition true: no branch, no count
        moveq   #6,%d0
        moveq   #7,%d4
        bra.w   c8g
        .balignw 4,0x4e71
c8g:    divu.w  %d4,%d3         | two long words that jump to each other: the second guess arrives while the
        bra.s   c8i             | first jump waits in the head register behind a slow instruction
        nop
        nop
c8i:    addq.l  #5,%d3
        dbra    %d0,c8g
        moveq   #6,%d0
        bra.w   c8j
        .balignw 4,0x4e71
c8j:    movea.l (%a2),%a3
        bra.s   c8k
        nop
        nop
c8k:    subq.l  #1,%d0
        bne.s   c8j
        add.l   %a3,%d3
        dbra    %d2,c8o
        move.l  %d1,(%a6)+
        move.l  %d0,(%a6)+
        move.l  %d3,(%a6)+
        MARK    15

| ---- 9: a store into the target of a guessed jump, just in front of the jump (the words at the target may be in
| the queue by then: the store has to make the guess wrong)
        lea     smc+192,%a0             | a multiple of 16
        move.l  #0x4E714E71,-4(%a0)
        move.l  #0x70004E75,(%a0)       | moveq #0,%d0 ; rts
        moveq   #0,%d2
        moveq   #15,%d3
c9a:    move.w  %d3,%d1
        or.w    #0x7000,%d1
        move.w  %d1,(%a0)               | a word
        jsr     (%a0)
        add.l   %d0,%d2
        addq.b  #1,1(%a0)               | a byte
        jsr     (%a0)
        add.l   %d0,%d2
        move.l  #0x4E717040,%d4
        or.b    %d3,%d4
        move.l  %d4,-2(%a0)             | a long word that begins below the target, in the block below
        jsr     (%a0)
        add.l   %d0,%d2
        dbra    %d3,c9a
        move.l  %d2,(%a6)+
        lea     smc+220,%a0             | 12 above a multiple of 16: the target's second long word is in the next block
        move.l  #0x4E714E71,(%a0)
        move.l  #0x70004E75,4(%a0)
        moveq   #15,%d3
c9b:    move.b  %d3,5(%a0)
        jsr     (%a0)
        add.l   %d0,%d2
        dbra    %d3,c9b
        move.l  %d2,(%a6)+
        MARK    16

| ---- 10: what the target's addresses hold changes in front of a guessed jump, without a store there: a register
| changes the memory map, the RESET instruction does, the mode does
        lea     WIN,%a0
        move.l  #0x70014E75,(%a0)       | moveq #1,%d0 ; rts
        move.l  #0x70024E75,0x100(%a0)  | moveq #2,%d0 ; rts: seen in the window when the map says so
        moveq   #0,%d2
        moveq   #15,%d3
c10a:   moveq   #1,%d4
        and.b   %d3,%d4
        move.b  %d4,BANK                | the map changes ...
        jsr     (%a0)                   | ... and the jump is one that has been there before
        add.l   %d0,%d2
        dbra    %d3,c10a
        move.l  %d2,(%a6)+              | 24
        moveq   #5,%d3
c10b:   move.b  #1,BANK
        jsr     (%a0)
        add.l   %d0,%d2
        reset                           | the map is the first one again
        jsr     (%a0)
        add.l   %d0,%d2
        dbra    %d3,c10b
        move.l  %d2,(%a6)+              | 24 + 18
        | the mode: MOVE to SR in the window, where the supervisor sees other contents than the user.  The word
        | behind it must be the user's.  (The core fetches again behind a MOVE to SR, by a redirect of its own,
        | and that redirect is guessed like any other.)
        move.l  #0x46FC0700,(%a0)       | move.w #0x0700,%sr
        move.l  #0x70014ED3,4(%a0)      | moveq #1,%d0 ; jmp (%a3)
        move.l  #0x46FC0700,0x100(%a0)
        move.l  #0x70024ED3,0x104(%a0)  | moveq #2,%d0 ; jmp (%a3)
        move.b  #2,BANK
        lea     c10d,%a3
        moveq   #5,%d3
c10c:   jmp     (%a0)
c10d:   add.l   %d0,%d2                 | in user mode
        trap    #4                      | supervisor again
        dbra    %d3,c10c
        move.w  #0x2700,%sr
        clr.b   BANK
        move.l  %d2,(%a6)+              | 24 + 18 + 6
        MARK    17

finish: move.w  #0x2700,%sr
        clr.b   IRQ
        clr.b   FAULTI
        sub.l   %a0,%a0
        movec   %a0,%vbr
        move.l  savesp,%sp
        move.l  %a6,%d0
        sub.l   #LOGA,%d0
        movem.l (%sp)+,%d2-%d7/%a2-%a6
        rts

c7b:    addq.l  #2,%d1
        rts

| ---- the templates of case 5: the word at +4 is the branch the table learns
tA:     addq.l  #1,%d1
        subq.l  #1,%d0
        bne.s   tA
        rts
tA_end:
tB:     addq.l  #1,%d1          | no branch there any more
        subq.l  #1,%d0
        nop
        rts
tB_end:
tC:     addq.l  #1,%d1          | the word is inside a longer instruction
        move.l  #0x11223344,c5w
        addq.l  #2,%d3
        rts
tC_end:
tD:     addq.l  #1,%d1          | the word is the opcode of an indexed mode
        subq.l  #1,%d0
        add.l   4(%a2,%d0.l*4),%d3
        rts
tD_end:
tE:     addq.l  #1,%d1          | a branch to another place
        subq.l  #1,%d0
        bne.s   1f
        rts
        nop
1:      addq.l  #7,%d3
        rts
tE_end:
tF:     addq.l  #1,%d1          | a jump to the code at R, which returns
        subq.l  #1,%d0
        jmp     (%a4)
tF_end:

| ---- handlers
unexp:  FRAME   0xBAD
        bra     finish
h_trap3: FRAME  0x23
        rte
h_trap4: or.w   #0x2000,(%sp)   | returns in supervisor mode
        rte
h_ill:  FRAME   4
        addq.l  #2,2(%sp)
        rte
h_trace: FRAME  9
        move.l  8(%sp),(%a6)+
        rte
h_av3:  FRAME   0x103
        clr.b   IRQ
        rte

        .data
savesp: .long   0
c5w:    .long   0
c5dat:  .long   1, 2, 3, 5, 8, 13, 21, 34, 55, 89, 144
c3t:    .long   c3e, c3f, c3g, c3e
vtab:   .space  1024
        .balign 16
smc:    .space  256
