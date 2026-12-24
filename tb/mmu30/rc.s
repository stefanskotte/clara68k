| tb/mmu30/rc.s: the record of session S7 (docs/MMU_SPEC.md sections 10.3 to 10.6) as a directed program for the
| bench of the core with its MMU block (tb_p30), translating, with pages of 4 KB of which some are invalid.
| The restart sweep (tb/restart) asks the same of every instruction form without translation; this program asks it
| of a few forms with the MMU block in the path, reads the record's own fields in the frame (the count of accesses there includes the one that faulted), and is what the
| must-fail builds of the record are run with (tb/mmu30/mutants_s7.sh).
|
| Part 1  CMPM.L, its second read faults.  The frame: one access done, one value, the first read's value, the codes
|         of the instruction's start.  The handler changes memory where the first read was made and makes the page
|         valid: the instruction must use the value it read (a read that is in the record is not made again).
| Part 2  CMPM.L with both operands on invalid pages; the handler puts each value into the data input buffer,
|         clears DF and leaves the pages invalid (row c): two exceptions, the result is that of the two values.
| Part 3  MOVEM.L of four registers to an invalid page; the handler makes each write itself at another address of
|         the same memory, clears DF and leaves the page invalid (row d): four exceptions, each write once.
| Part 4  ROXL.W in memory, its read faults; the handler sets X in the record's codes: the instruction runs with
|         the codes of the record.
| Part 5  MOVEM.L (A0),A0-A3 where A0 comes from a valid page and the others from an invalid one; the frame says
|         that it is a list, and which registers are left; the handler makes the page valid: the list goes on at
|         the frame's address, not at the base register, which the list has loaded.
| Part 6  The same, the handler gives each value in the data input buffer and leaves the page invalid.
| Part 7  A traced MOVE.L whose write faults: one bus error with the next instruction's PC, trace pending and the
|         traced instruction's address in the record, then one trace exception with that PC and that address.
| Part 8  The same, and the handler clears T1 in the stacked SR: no trace exception.
| Part 9  A JMP (A0) that has gone to an even address three times goes to an odd one: the address error's flow
|         starts in the clock in which the wrong guess empties the queue.  Its frame must be written and its
|         vector read (once the flag that stops the jump's bus cycles stayed up through that flow).
| Part 10 MOVEM.L (A0),D1-D4 whose second long word lies across the end of a valid page into an invalid one: the
|         list goes on at that register's own address, not at the frame's fault address (the second page's start).
| Part 11 (S8, O-200) A MOVE.L to an invalid page with two NOPs behind it: the bus error is taken at the first NOP
|         (NOP waits for a write that is still on its way), not behind the second.
| Part 12 (S8, O-204) A JMP (A0) that the jump memory knows, with a store in front of it (which ends the guess, so
|         that the fetch on its way at the jump is answered and dropped), goes to an address where the port answers
|         with a bus error, twelve times with eight different lengths of code in front: the dropped answer is a bus
|         error too, and the request must stay up for the answer that counts.  One fetch fault each, at the target.
| It ends with status 0, or with the number of the check that failed (+$100: a check in the handler).
        .equ    DEV,0x7F000000
        .equ    TBL,0x20000
        .equ    TB,0x30000
        .equ    DP,0x101000             | invalid until a handler makes it valid
        .equ    DP2,0x103000            | invalid
        .equ    DP3,0x105000            | invalid; the page before it is valid
        .equ    AL2,0x10B000            | the same memory as DP2, valid
        .equ    VP,0x10F000             | valid
        .equ    NOMEM,0x500000          | mapped to itself, and the bench has no memory there: a bus error of the port
        .equ    PFLUSHA,0xF0002400
        .macro  INVAL p
        clr.l   TB+(\p>>12)*4
        .long   PFLUSHA
        .endm
        .macro  VALID p
        move.l  #\p+0x19,TB+(\p>>12)*4
        .long   PFLUSHA
        .endm
        .macro  CHKL v, x
        addq.l  #1,%d6
        cmp.l   #\v,\x
        bne     fail
        .endm
        .text
vec:    .long   0xF8000, start, h_bus, h_ae
        .rept   5
        .long   bad
        .endr
        .long   h_trc
        .rept   246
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
        move.l  #DP2+0x19,TB+(AL2>>12)*4
        | memory, before translation is on
        move.l  #0x11111111,DP
        move.w  #0x0001,DP+0x20
        move.l  #0x00000F00,DP3-4
        move.l  #0xA1A1A1A1,DP3
        move.l  #0xA2A2A2A2,DP3+4
        move.l  #0xA3A3A3A3,DP3+8
        lea     crp1(%pc),%a0
        .word   0xF010,0x4C00           | pmove (a0),crp
        lea     tc1(%pc),%a0
        .word   0xF010,0x4000           | pmove (a0),tc: translation on

        | ---- part 1 ----
        moveq   #0x10,%d6
        move.w  #1,hmode
        clr.l   nexc
        move.l  #t1,texp
        move.l  #0x11111111,VP
        lea     VP,%a0
        lea     DP,%a1
        move.w  #0x15,%ccr
t1:     cmpm.l  (%a0)+,(%a1)+
        move.w  %ccr,%d0
        andi.l  #0xFF,%d0
        CHKL    0x14,%d0                | equal, by the value that was read; X as it was
        CHKL    VP+4,%a0
        CHKL    DP+4,%a1
        CHKL    1,nexc

        | ---- part 2 ----
        moveq   #0x20,%d6
        move.w  #2,hmode
        clr.l   nexc
        move.l  #t2,texp
        INVAL   DP
        lea     DP,%a0
        lea     DP2+0x10,%a1
        move.w  #0,%ccr
t2:     cmpm.l  (%a0)+,(%a1)+
        move.w  %ccr,%d0
        andi.l  #0xFF,%d0
        CHKL    0x09,%d0                | $33334444 - $33334445
        CHKL    DP+4,%a0
        CHKL    DP2+0x14,%a1
        CHKL    2,nexc

        | ---- part 3 ----
        moveq   #0x30,%d6
        move.w  #3,hmode
        clr.l   nexc
        move.l  #t3,texp
        move.l  #0xD1D1D1D1,%d1
        move.l  #0xD2D2D2D2,%d2
        move.l  #0xD3D3D3D3,%d3
        move.l  #0xD4D4D4D4,%d4
        lea     DP2+0x40,%a2
t3:     movem.l %d1-%d4,-(%a2)
        nop
        nop
        CHKL    DP2+0x30,%a2
        CHKL    0xD1D1D1D1,AL2+0x30
        CHKL    0xD2D2D2D2,AL2+0x34
        CHKL    0xD3D3D3D3,AL2+0x38
        CHKL    0xD4D4D4D4,AL2+0x3C
        CHKL    4,nexc

        | ---- part 4 ----
        moveq   #0x40,%d6
        move.w  #4,hmode
        clr.l   nexc
        move.l  #t4,texp
        INVAL   DP
        move.w  #0,%ccr
t4:     roxl.w  (DP+0x20).l
        nop
        moveq   #0,%d0
        move.w  DP+0x20,%d0
        CHKL    3,%d0                   | X came from the record
        CHKL    1,nexc

        | ---- part 5 ----
        moveq   #0x50,%d6
        move.w  #5,hmode
        clr.l   nexc
        move.l  #t5,texp
        lea     DP3-4,%a0
        suba.l  %a1,%a1
        suba.l  %a2,%a2
        suba.l  %a3,%a3
t5:     movem.l (%a0),%a0-%a3
        CHKL    0x00000F00,%a0
        CHKL    0xA1A1A1A1,%a1
        CHKL    0xA2A2A2A2,%a2
        CHKL    0xA3A3A3A3,%a3
        CHKL    1,nexc

        | ---- part 6 ----
        moveq   #0x60,%d6
        move.w  #6,hmode
        clr.l   nexc
        move.l  #t6,texp
        INVAL   DP3
        lea     DP3-4,%a0
        suba.l  %a1,%a1
        suba.l  %a2,%a2
        suba.l  %a3,%a3
t6:     movem.l (%a0),%a0-%a3
        CHKL    0x00000F00,%a0
        CHKL    0xB1B1B1B1,%a1
        CHKL    0xB2B2B2B2,%a2
        CHKL    0xB3B3B3B3,%a3
        CHKL    3,nexc

        | ---- parts 7 and 8 ----
        .macro  PART7 mode, lab, nxt, ntrace
        move.w  #\mode,hmode
        clr.l   nexc
        clr.l   ntr
        clr.l   trpc
        clr.l   tria
        move.l  #\nxt,texp
        move.l  #\lab,texp2
        INVAL   DP
        move.l  #0x77778888,%d0
        move.w  #0xA700,%sr
\lab:   move.l  %d0,(DP+0x30).l
\nxt:   nop
        nop
        move.w  #0x2700,%sr
        CHKL    1,nexc
        CHKL    \ntrace,ntr
        CHKL    0x77778888,DP+0x30
        .endm
        moveq   #0x70,%d6
        PART7   7, t7, tn7, 1
        CHKL    tn7,trpc
        CHKL    t7,tria
        moveq   #0x78,%d6
        PART7   8, t8, tn8, 0
        | ---- part 9: a jump that the jump memory knows goes to an odd address ----
        move.l  #0x90,%d6
        move.l  %sp,%a3
        lea     -0x80(%sp),%a1
        moveq   #31,%d0
1:      move.l  #0x5A5A5A5A,(%a1)+     | what the frame is written over
        dbra    %d0,1b
        moveq   #3,%d5
        lea     t9e(%pc),%a0
t9j:    jmp     (%a0)
t9e:    subq.l  #1,%d5
        bne.s   t9j
        lea     t9e+1(%pc),%a0
        bra.s   t9j
t9x:    CHKL    1,nae
        | ---- part 10: a list whose second register lies across the page's end ----
        move.l  #0xA0,%d6
        move.w  #10,hmode
        clr.l   nexc
        move.l  #t10,texp
        VALID   DP3
        move.l  #0xC1C1C1C1,DP3-6
        move.l  #0xC2C2D2D2,DP3-2
        move.l  #0xC3C3C3C3,DP3+2
        move.l  #0xC4C4C4C4,DP3+6
        INVAL   DP3
        lea     DP3-6,%a0
        moveq   #0,%d1
        moveq   #0,%d2
        moveq   #0,%d3
        moveq   #0,%d4
t10:    movem.l (%a0),%d1-%d4
        CHKL    0xC1C1C1C1,%d1
        CHKL    0xC2C2D2D2,%d2
        CHKL    0xC3C3C3C3,%d3
        CHKL    0xC4C4C4C4,%d4
        CHKL    1,nexc

        | ---- part 11 ----
        move.l  #0xB0,%d6
        move.w  #11,hmode
        clr.l   nexc
        move.l  #t11n,texp
        INVAL   DP
        lea     DP+0x40,%a0
        move.l  #0x5A5A0011,%d1
        move.l  %d1,(%a0)
t11n:   nop
        nop
        CHKL    1,nexc
        CHKL    0x5A5A0011,DP+0x40

        | ---- part 12 ----
        move.l  #0xC0,%d6
        move.w  #12,hmode
        clr.l   nexc
        lea     VP+0x80,%a2
        moveq   #11,%d3                 | twelve rounds: the handler allows twelve faults in a part
p12l:   lea     t12ok(%pc),%a0
        moveq   #3,%d2                  | three jumps that arrive; the fourth goes outside memory
p12j:   tst.w   %d2
        bne.s   1f
        lea     NOMEM,%a0
        move.l  %sp,%a3
        move.l  #NOMEM,texp
1:      move.w  %d3,%d0
        andi.w  #7,%d0
        jmp     2f(%pc,%d0.w*2)
2:      .rept   8
        addq.l  #1,%d1
        .endr
        move.l  %d3,(%a2)               | a store in front of the jump: the guess ends, the fetch on its way is dropped
        jmp     (%a0)
t12ok:  subq.w  #1,%d2
        bra.s   p12j
t12x:   dbra    %d3,p12l
        CHKL    12,nexc
        move.l  #0,DEV+4
2:      bra.s   2b

| ---- the address error of part 9: the frame must be there (SR, the vector offset) and the stack must be its ----
h_ae:   addq.l  #1,nae
        addq.l  #1,%d6
        move.w  (%sp),%d0
        andi.w  #0xFF00,%d0
        cmpi.w  #0x2700,%d0
        bne     fail
        addq.l  #1,%d6
        move.w  6(%sp),%d0
        andi.w  #0x0FFF,%d0
        cmpi.w  #0x00C,%d0
        bne     fail
        move.l  %a3,%sp
        jmp     t9x

| ---- the trace handler: the first one counts and switches trace off ----
h_trc:  addq.l  #1,ntr
        move.l  2(%sp),trpc
        move.l  8(%sp),tria
        andi.w  #0x3FFF,(%sp)
        rte

| ---- the bus error handler ----
h_bus:  addq.l  #1,nexc
        cmpi.l  #12,nexc
        bhi     hfail
        movem.l %d0-%d2/%a0-%a3,-(%sp)
        lea     28(%sp),%a0             | the frame
        move.w  0x34(%a0),%d1           | the record's counts and bits (a long frame)
        move.w  %d1,%d2
        lsr.w   #7,%d2                  | D2: the count of accesses (bits 8 to 3), the count of values (bits 2 to 0)
        move.w  hmode,%d0
        cmpi.w  #3,%d0
        beq     h3
        move.w  6(%a0),%d0
        andi.w  #0xF000,%d0
        cmpi.w  #0xB000,%d0             | every other fault here has the long frame
        bne     hfail
        move.w  0x36(%a0),%d0
        andi.w  #0xFE00,%d0
        cmpi.w  #0x2000,%d0             | the version
        bne     hfail
        move.l  2(%a0),%a1
        cmpa.l  texp,%a1                | the PC
        bne     hfail
        move.w  hmode,%d0
        cmpi.w  #1,%d0
        beq.s   h1
        cmpi.w  #2,%d0
        beq     h2
        cmpi.w  #4,%d0
        beq     h4
        cmpi.w  #5,%d0
        beq     h5
        cmpi.w  #6,%d0
        beq     h6
        cmpi.w  #10,%d0
        beq     h10
        cmpi.w  #11,%d0
        beq     h11
        cmpi.w  #12,%d0
        beq     h12
        bra     h7
| part 10: a list, the fault in the second half of a long word over the page's end
h10:    btst    #6,%d1
        beq     hfail
        cmpi.l  #DP3,0x10(%a0)
        bne     hfail
        VALID   DP3
        bra     hout
| part 1: one access and one value in the record, the codes of the start
h1:     move.w  0xA(%a0),%d0
        andi.w  #0x01C0,%d0
        cmpi.w  #0x0140,%d0             | DF, a read, not a read-modify-write cycle
        bne     hfail
        cmpi.l  #DP,0x10(%a0)
        bne     hfail
        cmpi.w  #0x11,%d2               | two accesses begun (the count has the faulted one), one value
        bne     hfail
        andi.w  #0x7F,%d1
        cmpi.w  #0x15,%d1               | no list, no trace pending, the codes
        bne     hfail
        cmpi.l  #0x11111111,0x1C(%a0)   | the first value
        bne     hfail
        move.l  #0x22222222,VP          | memory changes where the first read was made
        VALID   DP
        bra     hout
| part 2: both reads completed
h2:     move.l  nexc,%d0
        move.w  %d0,%d1
        lsl.w   #3,%d1
        subq.l  #1,%d0
        or.w    %d0,%d1
        cmp.w   %d1,%d2                 | the accesses begun, and as many values as faults before this one
        bne     hfail
        tst.w   %d0
        beq.s   1f
        cmpi.l  #DP2+0x10,0x10(%a0)
        bne     hfail
        cmpi.l  #0x33334445,0x1C(%a0)   | the first value, as the handler gave it
        bne     hfail
        move.l  #0x33334444,0x2C(%a0)
        bra.s   2f
1:      cmpi.l  #DP,0x10(%a0)
        bne     hfail
        move.l  #0x33334445,0x2C(%a0)
2:      bclr    #0,0xA(%a0)
        bra     hout
| part 3: each write made here; the last one's frame is the next instruction's and may be short
h3:     move.w  0xA(%a0),%d0
        andi.w  #0x01C0,%d0
        cmpi.w  #0x0100,%d0             | DF, a write
        bne     hfail
        move.l  0x10(%a0),%a1
        move.l  %a1,%d0
        subi.l  #DP2+0x30,%d0
        cmpi.l  #0x0C,%d0
        bhi     hfail
        move.l  2(%a0),%a2
        cmpa.l  texp,%a2
        bne.s   1f
        move.l  nexc,%d0                | inside the instruction: the writes begun are counted
        lsl.w   #3,%d0
        cmp.w   %d0,%d2
        bne     hfail
1:      adda.l  #AL2-DP2,%a1
        move.l  0x18(%a0),(%a1)
        bclr    #0,0xA(%a0)
        bra     hout
| part 4: X into the record's codes
h4:     andi.w  #0xFFDF,%d1
        cmpi.w  #0x0400,%d1             | the first access, no value, the codes clear
        bne     hfail
        ori.w   #0x10,0x34(%a0)
        VALID   DP
        bra     hout
| part 5: a list; the registers that are left
h5:     cmpi.l  #DP3,0x10(%a0)
        bne     hfail
        btst    #6,%d1
        beq     hfail
        cmpi.w  #0x0E00,0x8(%a0)
        bne     hfail
        VALID   DP3
        bra     hout
| part 6: the list's values from here
h6:     btst    #6,%d1
        beq     hfail
        move.l  nexc,%d0
        mulu.l  #0x01010101,%d0
        addi.l  #0xB0B0B0B0,%d0
        move.l  %d0,0x2C(%a0)
        bclr    #0,0xA(%a0)
        bra     hout
| parts 7 and 8: the traced instruction's last write
h7:     btst    #5,%d1                  | trace pending
        beq     hfail
        move.l  0x28(%a0),%a1
        cmpa.l  texp2,%a1               | the traced instruction's address
        bne     hfail
        cmpi.w  #8,hmode
        bne.s   1f
        andi.w  #0x3FFF,(%a0)
1:      VALID   DP
hout:   movem.l (%sp)+,%d0-%d2/%a0-%a3
        rte
| part 11: a write's fault in front of a NOP (the PC was checked above: it is the NOP's)
h11:    move.w  0xA(%a0),%d0
        andi.w  #0x01C0,%d0
        cmpi.w  #0x0100,%d0             | DF, a write
        bne     hfail
        cmpi.l  #DP+0x40,0x10(%a0)
        bne     hfail
        VALID   DP
        bra     hout
| part 12: the fetch fault at the jump's target (the PC was checked above); on behind the jump
h12:    move.w  0xA(%a0),%d0
        andi.w  #0xF100,%d0
        cmpi.w  #0xF000,%d0             | both words missing, no data cycle
        bne     hfail
        move.l  %a3,%sp
        jmp     t12x
hfail:  ori.l   #0x100,%d6
        bra     fail

        .balign 4
crp1:   .long   0x80000002,TBL          | a table of short descriptors
tc1:    .long   0x80C08C00              | E set; pages of 4 KB, 8 and 12 index bits
nexc:   .long   0
ntr:    .long   0
nae:    .long   0
trpc:   .long   0
tria:   .long   0
texp:   .long   0
texp2:  .long   0
hmode:  .word   0
        .word   0
