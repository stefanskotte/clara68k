| tb/mmu30/ir.s: an interrupt that is pending when RTE of a bus fault frame ends (session X1, 28 December 2026;
| docs/MMU_SPEC.md 10.3) as a directed program for the bench of the core with its MMU block (tb_p30), translating,
| with pages of 4 KB of which some are invalid.
| What a board showed: MuForce's bus error handler completes a read (the value into the data input buffer, DF
| cleared) and asks for a software interrupt before it returns.  The core took the interrupt between RTE and the
| instruction RTE returns to and dropped what the frame said, so the read faulted again, without end.  The chip
| takes an interrupt between two instructions only: RTE of a long frame continues an instruction, which ends first.
| The handler here runs with interrupts masked, asks the bench for a level 2 interrupt (it is on the lines at
| once and stays until it is acknowledged), does what the part says and returns.  Every part asks: the number of
| bus errors, the number of interrupts, the last interrupt's stacked PC (behind the instruction, which is over),
| and the result.  (An instruction with several faults: the interrupt that waits is taken in front of the next bus
| error's handler, as after any exception, and that handler asks for another.)
|
| Part 1  MOVE.L from an invalid page; the handler gives the value in the data input buffer and clears DF (row a).
| Part 2  CMPM.L with both operands on invalid pages, each completed so (row c): two bus errors.
| Part 3  MOVEM.L of four registers to an invalid page; the handler makes each write itself at another address of
|         the same memory and clears DF (row d): four bus errors, each write once.
| Part 4  A jump into an invalid page; the handler puts the words into the stage images and clears the fault and
|         rerun bits (row e): the code there (MOVEQ, RTS in one long word) runs from the frame.  The interrupt
|         behind MOVEQ empties the queue, so RTS faults once more and is completed once more.
| Part 5  MOVE.L to an invalid page as the instruction's last access, completed with DF cleared (row b): the
|         interrupt may be taken behind RTE at once or an instruction later; one bus error, the write not made.
| Part 6  MOVE.L from an invalid page, the handler makes the page valid and leaves DF set (repair): the read is
|         made again and the interrupt comes behind the instruction.
| It ends with status 0, or with the number of the check that failed (+$100: in the bus error handler).
        .equ    DEV,0x7F000000
        .equ    TBL,0x20000
        .equ    TB,0x30000
        .equ    DP,0x101000             | invalid
        .equ    DP2,0x103000            | invalid
        .equ    CP,0x107000             | invalid; code
        .equ    AL2,0x10B000            | the same memory as DP2, valid
        .equ    ALC,0x10D000            | the same memory as CP, valid
        .equ    PFLUSHA,0xF0002400
        .macro  CHKL v, x
        addq.l  #1,%d6
        cmp.l   #\v,\x
        bne     fail
        .endm
        .text
vec:    .long   0xF8000, start, h_bus
        .rept   23
        .long   bad
        .endr
        .long   h_irq                   | level 2
        .rept   229
        .long   bad
        .endr
bad:    move.l  #0xEE,DEV+4
        bra.s   bad
fail:   move.l  %d6,DEV+4
1:      bra.s   1b
start:  lea     TBL,%a1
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
        clr.l   TB+(CP>>12)*4
        move.l  #DP2+0x19,TB+(AL2>>12)*4
        move.l  #CP+0x19,TB+(ALC>>12)*4
        move.l  #0x11111111,DP          | what memory holds; the handler gives other values
        move.l  #0x70554E75,CP+0x100    | moveq #$55,d0; rts
        lea     crp1(%pc),%a0
        .word   0xF010,0x4C00           | pmove (a0),crp
        lea     tc1(%pc),%a0
        .word   0xF010,0x4000           | pmove (a0),tc: translation on
        move.w  #0x2000,%sr             | interrupts open

        | ---- part 1 ----
        moveq   #0x10,%d6
        move.w  #1,hmode
        bsr     clear
        moveq   #0,%d0
t1:     move.l  DP,%d0
t1e:    nop
        nop
        CHKL    0xC0DE0001,%d0
        CHKL    1,nexc
        CHKL    1,nint
        CHKL    t1e,ilast

        | ---- part 2 ----
        moveq   #0x20,%d6
        move.w  #2,hmode
        bsr     clear
        lea     DP,%a0
        lea     DP2+0x10,%a1
        move.w  #0,%ccr
t2:     cmpm.l  (%a0)+,(%a1)+
t2e:    move.w  %ccr,%d0
        andi.l  #0xFF,%d0
        CHKL    0x09,%d0                | $33334444 - $33334445
        CHKL    DP+4,%a0
        CHKL    DP2+0x14,%a1
        CHKL    2,nexc
        CHKL    2,nint                  | one in front of the second bus error's handler, one behind the instruction
        CHKL    t2e,ilast

        | ---- part 3 ----
        moveq   #0x30,%d6
        move.w  #3,hmode
        bsr     clear
        move.l  #0xD1D1D1D1,%d1
        move.l  #0xD2D2D2D2,%d2
        move.l  #0xD3D3D3D3,%d3
        move.l  #0xD4D4D4D4,%d4
        lea     DP2+0x40,%a2
t3:     movem.l %d1-%d4,-(%a2)
t3e:    nop
        nop
        CHKL    DP2+0x30,%a2
        CHKL    0xD1D1D1D1,AL2+0x30
        CHKL    0xD2D2D2D2,AL2+0x34
        CHKL    0xD3D3D3D3,AL2+0x38
        CHKL    0xD4D4D4D4,AL2+0x3C
        CHKL    4,nexc
        CHKL    4,nint
        CHKL    t3e+2,ilast             | (the last write's frame has the next instruction's PC: that NOP runs first)

        | ---- part 4 ----
        moveq   #0x40,%d6
        move.w  #4,hmode
        bsr     clear
        moveq   #0,%d0
        jsr     CP+0x100
t4e:    nop
        CHKL    0x55,%d0
        CHKL    2,nexc                  | the interrupt behind MOVEQ empties the queue: RTS is fetched and faults again
        CHKL    2,nint
        CHKL    t4e,ilast               | the second one behind RTS

        | ---- part 5 ----
        moveq   #0x50,%d6
        move.w  #5,hmode
        bsr     clear
        move.l  #0x5A5A5A5A,AL2+0x80
        move.l  #0x12345678,%d1
t5:     move.l  %d1,DP2+0x80
        nop
        nop
        nop
        CHKL    0x5A5A5A5A,AL2+0x80     | the handler dropped the write
        CHKL    1,nexc
        CHKL    1,nint

        | ---- part 6 ----
        moveq   #0x60,%d6
        move.w  #6,hmode
        bsr     clear
        moveq   #0,%d0
t6:     move.l  DP,%d0
t6e:    nop
        nop
        CHKL    0x11111111,%d0
        CHKL    1,nexc
        CHKL    1,nint
        CHKL    t6e,ilast

        move.l  #0,DEV+4
9:      bra.s   9b

clear:  clr.l   nexc
        clr.l   nint
        rts

| ---- the interrupt: count, and keep the stacked PC
h_irq:  addq.l  #1,nint
        move.l  2(%sp),ilast
        rte

| ---- the bus error: interrupts masked, the request, then what the part says
h_bus:  ori.w   #0x0700,%sr
        addq.l  #1,nexc
        cmpi.l  #8,nexc
        bhi     hfail
        move.l  #0x02000000,DEV+0x10    | a level 2 interrupt, now
        movem.l %d0-%d2/%a0-%a1,-(%sp)
        lea     20(%sp),%a0             | the frame
        move.w  hmode,%d0
        cmpi.w  #4,%d0
        beq     h4
        cmpi.w  #3,%d0
        beq     h3
        cmpi.w  #5,%d0
        beq     h5
        cmpi.w  #6,%d0
        beq     h6
        | parts 1 and 2: a read; the value into the data input buffer by the fault address, DF cleared
        move.w  0xA(%a0),%d0
        andi.w  #0x0140,%d0
        cmpi.w  #0x0140,%d0             | DF, a read
        bne     hfail
        move.l  0x10(%a0),%d1
        move.l  #0xC0DE0001,%d2
        cmpi.l  #DP,%d1
        bne.s   1f
        cmpi.w  #2,hmode
        bne.s   3f
        move.l  #0x33334445,%d2
        bra.s   3f
1:      move.l  #0x33334444,%d2
        cmpi.l  #DP2+0x10,%d1
        bne     hfail
3:      move.l  %d2,0x2C(%a0)
        bclr    #0,0xA(%a0)
        bra.s   hout
| part 3: a write; made at the other address of the same memory, DF cleared
h3:     move.w  0xA(%a0),%d0
        andi.w  #0x0140,%d0
        cmpi.w  #0x0100,%d0             | DF, a write
        bne     hfail
        movea.l 0x10(%a0),%a1
        adda.l  #AL2-DP2,%a1
        move.l  0x18(%a0),(%a1)
        bclr    #0,0xA(%a0)
        bra.s   hout
| part 5: a write, dropped
h5:     cmpi.l  #DP2+0x80,0x10(%a0)
        bne     hfail
        bclr    #0,0xA(%a0)
        bra.s   hout
| part 6: the page made valid, DF left set
h6:     move.l  #DP+0x19,TB+(DP>>12)*4
        .long   PFLUSHA
        bra.s   hout
| part 4: a fetch fault; the words into the images of the stages whose fault bits are set
h4:     move.w  0xA(%a0),%d0
        movea.l 0x24(%a0),%a1           | the address of stage B
        adda.l  #ALC-CP,%a1
        btst    #15,%d0
        beq.s   1f
        move.w  -2(%a1),0xC(%a0)
        andi.w  #0x5FFF,0xA(%a0)        | FC and RC
1:      btst    #14,%d0
        beq.s   hout
        move.w  (%a1),0xE(%a0)
        andi.w  #0xAFFF,0xA(%a0)        | FB and RB
hout:   movem.l (%sp)+,%d0-%d2/%a0-%a1
        rte
hfail:  addi.l  #0x100,%d6
        bra     fail

crp1:   .long   0x80000002,TBL          | a table of short descriptors
tc1:    .long   0x80C08C00              | E set; pages of 4 KB, 8 and 12 index bits
        .bss
        .balign 4
hmode:  .space  4
nexc:   .space  4
nint:   .space  4
ilast:  .space  4
