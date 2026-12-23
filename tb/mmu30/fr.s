| tb/mmu30/fr.s: the bus fault frames of session S6 (docs/MMU_SPEC.md sections 9 and 10) as a directed program
| for the bench of the core with its MMU block (tb_p30), translating, with pages of 4 KB of which some are invalid.
| The two probes of the owner's chip ask the same things of chip and core (groups F and Q); this program asks them
| in a few thousand clocks, reads the frame's own fields, and is what the must-fail builds are run with.
|
| Part 1  A read inside an instruction faults; the handler reads the frame (format, version word, count of words,
|         the record, the two stage images, stage B's address, status word, fault address), then puts other words
|         where the instruction and the two words behind it stand, and a new word behind those, makes the page
|         valid and returns.  The instruction and the two words behind it must run as the frame has them, the
|         word behind those as memory has it now.  At an address that is a multiple of 4, and at one that is not.
| Part 2  TAS, CAS and CAS2 on an invalid page; the handler clears DF and nothing else (C-4): the instruction is over,
|         the condition codes and the registers are as before, one exception.
| Part 3  A long and a word read over the end of a page into an invalid one; the frame names the bytes done and
|         has them in the data input buffer; the handler puts the whole value there and clears DF (C-2).
| Part 4  Code on an invalid page, with a read from an invalid page in it; the handler completes every cycle in
|         software as the manual gives it (the words into the stage images from another address of the same
|         memory, the value into the data input buffer) and leaves the pages invalid.  A fetch that faults at the
|         target of RTE is one more exception, not a halt.
| It ends with status 0, or with the number of the check that failed; a core that halts does not end.
        .equ    DEV,0x7F000000
        .equ    TBL,0x20000
        .equ    TB,0x30000
        .equ    DP,0x101000             | part 1's page: invalid until the handler makes it valid
        .equ    DP2,0x103000            | invalid
        .equ    DP3,0x105000            | invalid; the page before it is valid
        .equ    CP,0x107000             | invalid: part 4's code
        .equ    ALIAS,0x109000          | the same memory as CP, valid
        .equ    PFLUSHA,0xF0002400
        .text
vec:    .long   0xF8000, start, h_bus
        .rept   253
        .long   bad
        .endr
bad:    move.l  #0xEE,DEV+4
        bra.s   bad
fail:   move.l  %d6,DEV+4
1:      bra.s   1b
start:  | level A: 256 descriptors, each address its own (early termination); the first 16 MB through level B
        lea     TBL,%a1
        moveq   #0x19,%d0
1:      move.l  %d0,(%a1)+
        addi.l  #0x01000000,%d0
        bcc.s   1b
        move.l  #TB+2,TBL
        lea     TB,%a1
        moveq   #0x19,%d0
1:      move.l  %d0,(%a1)+
        addi.l  #0x1000,%d0
        cmpi.l  #0x01000000,%d0
        bcs.s   1b
        clr.l   TB+(DP>>12)*4
        clr.l   TB+(DP2>>12)*4
        clr.l   TB+(DP3>>12)*4
        clr.l   TB+(CP>>12)*4
        move.l  #CP+0x19,TB+(ALIAS>>12)*4
        | memory, before translation is on
        move.l  #0x600DDA7A,DP+0x10
        move.l  #0xA1B2C3D4,DP3-4
        move.l  #0x0BAD0BAD,DP3
        lea     r4(%pc),%a0
        lea     CP+0x10,%a1
        lea     CP+0x42,%a2
        moveq   #(r4e-r4)/2-1,%d0
1:      move.w  (%a0),(%a1)+
        move.w  (%a0)+,(%a2)+
        dbra    %d0,1b
        lea     crp1(%pc),%a0
        .word   0xF010,0x4C00           | pmove (a0),crp
        lea     tc1(%pc),%a0
        .word   0xF010,0x4000           | pmove (a0),tc: translation on

        | ---- part 1 ----
        .macro  PART1 lab, pad
        move.w  #1,hmode
        clr.l   nexc
        move.l  #\lab,texp
        clr.l   TB+(DP>>12)*4
        .long   PFLUSHA
        moveq   #0,%d1
        moveq   #0,%d2
        moveq   #0,%d3
        moveq   #0,%d4
        moveq   #0,%d7
        bra.w   \lab
        .balign 4
        .if     \pad
        nop
        .endif
\lab:   move.l  (DP+0x10).l,%d1         | 3 words: the read faults
        moveq   #0x11,%d2               | the two words behind it: from the frame
        moveq   #0x22,%d3
        moveq   #0x33,%d4               | replaced in memory by moveq #$55,d4: from memory
        nop
        nop
        addq.l  #1,%d6
        cmpi.l  #0x600DDA7A,%d1
        bne     fail
        addq.l  #1,%d6
        cmpi.l  #0x11,%d2
        bne     fail
        addq.l  #1,%d6
        cmpi.l  #0x22,%d3
        bne     fail
        addq.l  #1,%d6
        cmpi.l  #0x55,%d4
        bne     fail
        addq.l  #1,%d6
        tst.l   %d7
        bne     fail
        addq.l  #1,%d6
        cmpi.l  #1,nexc
        bne     fail
        .endm
        moveq   #0x10,%d6
        PART1   t1a, 0
        moveq   #0x20,%d6
        PART1   t1b, 1

        | ---- part 2 ----
        .macro  PART2 lab, pad
        move.w  #2,hmode
        clr.l   nexc
        move.l  #\lab,texp
        lea     DP2+8,%a0
        moveq   #5,%d1
        moveq   #9,%d2
        move.w  #0x1F,%ccr
        bra.w   \lab-4
        .balign 4
        .if     \pad
        nop
        .endif
        move.w  #0x15,%ccr
\lab:   tas     (DP2+4).l
        move.w  %ccr,%d0
        move.w  #0x1A,%ccr
        cas.l   %d1,%d2,(%a0)
        move.w  %ccr,%d3
        lea     DP2+12,%a1
        move.w  #0x1F,%ccr
        cas2.l  %d4:%d4,%d1:%d1,(%a0):(%a1)     | its second extension word alone would be SUB.W D4,D0
        move.w  %ccr,%d5
        addq.l  #1,%d6
        cmpi.b  #0x15,%d0
        bne     fail
        addq.l  #1,%d6
        cmpi.b  #0x1A,%d3
        bne     fail
        addq.l  #1,%d6
        cmpi.l  #5,%d1
        bne     fail
        addq.l  #1,%d6
        cmpi.b  #0x1F,%d5
        bne     fail
        addq.l  #1,%d6
        cmpi.l  #3,nexc
        bne     fail
        .endm
        moveq   #0x30,%d6
        PART2   t2a, 0
        moveq   #0x38,%d6
        PART2   t2b, 1

        | ---- part 3 ----
        moveq   #0x40,%d6
        move.w  #3,hmode
        clr.l   nexc
        move.w  #2,hdone
        move.l  #0xC3D40000,hdib
        move.l  #0xFFFF0000,hmask
        move.l  #0xCAFE1234,hval
        moveq   #0,%d1
        move.l  (DP3-2).l,%d1
        addq.l  #1,%d6
        cmpi.l  #0xCAFE1234,%d1
        bne     fail
        addq.l  #1,%d6
        cmpi.l  #1,nexc
        bne     fail
        moveq   #0x48,%d6
        clr.l   nexc
        move.w  #1,hdone
        move.l  #0x0000D400,hdib
        move.l  #0x0000FF00,hmask
        move.l  #0x00005678,hval
        moveq   #0,%d1
        move.w  (DP3-1).l,%d1
        addq.l  #1,%d6
        cmpi.l  #0x5678,%d1
        bne     fail
        addq.l  #1,%d6
        cmpi.l  #1,nexc
        bne     fail
        moveq   #0x4C,%d6
        clr.l   nexc
        move.w  #3,hdone
        move.l  #0xB2C3D400,hdib
        move.l  #0xFFFFFF00,hmask
        move.l  #0x13572468,hval
        moveq   #0,%d1
        nop
        move.l  (DP3-3).l,%d1
        addq.l  #1,%d6
        cmpi.l  #0x13572468,%d1
        bne     fail
        addq.l  #1,%d6
        cmpi.l  #1,nexc
        bne     fail

        | ---- part 4 ----
        .macro  PART4 entry
        move.w  #4,hmode
        clr.l   nexc
        moveq   #0,%d1
        moveq   #0,%d2
        moveq   #0,%d4
        lea     9f(%pc),%a5
        jmp     \entry
9:      addq.l  #1,%d6
        cmpi.l  #3,%d1
        bne     fail
        addq.l  #1,%d6
        cmpi.l  #0x12345678,%d2
        bne     fail
        addq.l  #1,%d6
        cmpi.l  #0x0BADF00D,%d4
        bne     fail
        addq.l  #1,%d6
        tst.l   nexc
        beq     fail
        addq.l  #1,%d6
        cmpi.l  #24,nexc
        bhi     fail
        .endm
        moveq   #0x50,%d6
        PART4   CP+0x10
        moveq   #0x58,%d6
        PART4   CP+0x42
        move.l  #0,DEV+4
2:      bra.s   2b

| part 4's code, copied to the invalid page at two places
r4:     addq.l  #1,%d1
        move.l  (DP2+0x20).l,%d4
        move.l  #0x12345678,%d2
        addq.l  #2,%d1
        jmp     (%a5)
r4e:

| ---- the bus error handler ----
h_bus:  addq.l  #1,nexc
        cmpi.l  #40,nexc
        bhi     hfail
        movem.l %d0-%d2/%a0-%a3,-(%sp)
        lea     28(%sp),%a0             | the frame
        move.w  6(%a0),%d0
        andi.w  #0xF000,%d0
        cmpi.w  #0xB000,%d0             | every fault here has the long frame
        bne     hfail
        move.w  0x36(%a0),%d0
        andi.w  #0xFF80,%d0
        cmpi.w  #0x2000,%d0             | the version
        bne     hfail
        move.w  hmode,%d0
        cmpi.w  #1,%d0
        beq.s   h1
        cmpi.w  #2,%d0
        beq     h2
        cmpi.w  #3,%d0
        beq     h3
        bra     h4
| part 1: the frame's fields; other words into memory; the page made valid
h1:     move.l  2(%a0),%a1
        cmpa.l  texp,%a1                | the PC is the instruction's
        bne     hfail
        move.w  0xA(%a0),%d0
        andi.w  #0xF1F0,%d0             | DF, a read of a long word; FC, FB, RC and RB clear: the queue held both words
        cmpi.w  #0x0140,%d0
        bne     hfail
        cmpi.l  #DP+0x10,0x10(%a0)
        bne     hfail
        move.w  0x36(%a0),%d0
        move.w  %d0,%d1
        andi.w  #15,%d1                 | the instruction's words taken: 3
        cmpi.w  #3,%d1
        bne     hfail
        move.l  %a1,%d2
        lsr.l   #1,%d2
        andi.w  #1,%d2
        lsr.w   #6,%d0
        andi.w  #1,%d0                  | where the record begins: at the first or the second word of a long word
        cmp.w   %d2,%d0
        bne     hfail
        lea     0x3C(%a0,%d2.w*2),%a3
        cmpm.w  (%a1)+,(%a3)+           | the record: the instruction's three words
        bne     hfail
        cmpm.l  (%a1)+,(%a3)+
        bne     hfail
        move.l  0x24(%a0),%a2           | stage B's address: the second word behind the instruction
        addq.l  #2,%a1
        cmpa.l  %a1,%a2
        bne     hfail
        move.w  0xC(%a0),%d0
        cmp.w   -2(%a2),%d0             | the stage images are those two words
        bne     hfail
        move.w  0xE(%a0),%d0
        cmp.w   (%a2),%d0
        bne     hfail
        move.l  texp,%a1                | other words where the frame's words stand ...
1:      move.w  #0x7EFF,(%a1)+          | (moveq #-1,d7)
        cmpa.l  %a2,%a1
        bls.s   1b
        move.w  #0x7855,(%a1)           | ... and a new one behind them (moveq #$55,d4)
        move.l  #DP+0x19,TB+(DP>>12)*4
        .long   PFLUSHA
        bra     hout
| part 2: a read-modify-write cycle: DF cleared, nothing else
h2:     move.w  0xA(%a0),%d0
        andi.w  #0x01C0,%d0             | DF, RM, a read
        cmpi.w  #0x01C0,%d0
        bne     hfail
        bclr    #0,0xA(%a0)
        bra     hout
| part 3: a read over a page's end: the bytes done, the whole value into the data input buffer
h3:     cmpi.l  #DP3,0x10(%a0)          | the first byte that was not read
        bne     hfail
        move.w  0x36(%a0),%d0
        lsr.w   #4,%d0
        andi.w  #3,%d0
        cmp.w   hdone,%d0               | the bytes that were
        bne     hfail
        move.l  0x2C(%a0),%d0
        and.l   hmask,%d0
        cmp.l   hdib,%d0                | they are in the buffer, in their place
        bne     hfail
        move.l  hval,0x2C(%a0)
        bclr    #0,0xA(%a0)
        bra     hout
| part 4: complete the cycle in software
h4:     move.w  0xA(%a0),%d0
        btst    #8,%d0
        beq.s   1f
        btst    #6,%d0
        beq     hfail
        move.l  #0x0BADF00D,0x2C(%a0)
        bclr    #8,%d0
1:      move.l  0x24(%a0),%a1
        btst    #8,0xA(%a0)             | a fetch fault's address is that of the first word that is missing
        bne.s   5f
        move.l  %a1,%d1
        btst    #15,%d0
        beq.s   4f
        subq.l  #2,%d1
4:      cmp.l   0x10(%a0),%d1
        bne     hfail
5:      adda.l  #ALIAS-CP,%a1
        btst    #14,%d0
        beq.s   2f
        move.w  (%a1),0xE(%a0)
        bclr    #12,%d0
        bclr    #14,%d0
2:      btst    #15,%d0
        beq.s   3f
        move.w  -2(%a1),0xC(%a0)
        bclr    #13,%d0
        bclr    #15,%d0
3:      move.w  %d0,0xA(%a0)
hout:   movem.l (%sp)+,%d0-%d2/%a0-%a3
        rte
hfail:  ori.l   #0x100,%d6
        bra     fail

        .balign 4
crp1:   .long   0x80000002,TBL          | a table of short descriptors
tc1:    .long   0x80C08C00              | E set; pages of 4 KB, 8 and 12 index bits
nexc:   .long   0
texp:   .long   0
hdib:   .long   0
hmask:  .long   0
hval:   .long   0
hmode:  .word   0
hdone:  .word   0
