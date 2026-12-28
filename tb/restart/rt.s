| tb/restart/rt.s: the run-time of the restart sweep (row A15, step 2 of docs/STUDY_68030.md 8.2).
| Start-up, the two bus error handlers, the trace handler, a handler for every other vector, and the epilogue that
| writes the end state where the bench compares it.  Written from docs/ARCH.md section 15, docs/INTERFACE.md and
| the MC68020 User's Manual (the bus fault frames and the special status word).  tb/restart/README.md says more.
        .equ    DEV,    0x08000300
        .equ    CASE,   DEV+0           | word: which case (the bench sets it)
        .equ    HMODE,  DEV+2           | byte: 0 repair, 1 complete, 2 and 3 the broken handlers of the must-fail runs
        .equ    ESR,    DEV+4           | word: the status register T starts with
        .equ    FEN,    DEV+8           | byte: 0 while the handler does the access itself
        .equ    FRAME,  DEV+12          | long, written: the address of a bus fault frame (the bench checks it)
        .equ    DONE,   DEV+16          | long, written: the run is over
        .equ    DUMP,   0x08068000
        .equ    HSTOP,  0x0806C000
        .globl  _start, epilogue, casetab, regdef, fpdef, h_bus, hb_end

        .text
_start: lea     vtab,%a0
        lea     vstub,%a1
        move.w  #255,%d0
1:      move.l  %a1,(%a0)+
        addq.l  #4,%a1
        dbra    %d0,1b
        lea     vtab,%a0
        move.l  #h_bus,2*4(%a0)
        move.l  #h_trace,9*4(%a0)
        move.l  #h_end,47*4(%a0)
        movec   %a0,%vbr
        moveq   #0,%d0
        move.w  CASE,%d0
        addq.l  #1,%d0                  | (the table's first entry is its header)
        lsl.l   #4,%d0
        lea     casetab,%a0
        move.l  4(%a0,%d0.l),%a1
        jmp     (%a1)

| ---- the end of every case: registers, flags, the FPU; then (in supervisor state) SR and the stack pointers
epilogue:
        movem.l %d0-%d7/%a0-%a7,DUMP
        move.w  %ccr,DUMP+0x40
        fmovem.x %fp0-%fp7,DUMP+0x44
        fmovem.l %fpcr/%fpsr/%fpiar,DUMP+0xA4
        trap    #15
h_end:  move.w  (%sp),DUMP+0xB0
        move.l  %usp,%a0
        move.l  %a0,DUMP+0xB4
        lea     8(%sp),%a0
        move.l  %a0,DUMP+0xB8
        move.l  #1,DONE
9:      bra.s   9b

| ---- trace: count, keep the stacked PC, and switch trace off
h_trace: addq.l #1,DUMP+0xC0
        move.l  2(%sp),DUMP+0xC4
        bclr    #7,(%sp)
        rte

| ---- every other vector: an exception of the instruction under test.  Keep vector, SR, PC and format word
| (and the address of a frame $2), then end the case in supervisor state.
vstub:  .rept   256
        bsr.w   h_any
        .endr
h_any:  move.l  (%sp)+,DUMP+0xD0        | which stub: vector = (this - vstub) / 4 - 1
        move.l  (%sp),DUMP+0xD4
        move.l  4(%sp),DUMP+0xD8
        move.l  #0,DUMP+0xDC
        move.l  %d0,DUMP+0xE4           | (the frame is taken off the stack: 8, 12, 20, 32 or 92 bytes)
        move.b  6(%sp),%d0
        lsr.b   #4,%d0
        cmpi.b  #2,%d0
        bne.s   1f
        move.l  8(%sp),DUMP+0xDC
        addq.l  #4,%sp
1:      cmpi.b  #9,%d0
        bne.s   2f
        lea     12(%sp),%sp
2:      cmpi.b  #0xA,%d0
        bne.s   3f
        lea     24(%sp),%sp
3:      cmpi.b  #0xB,%d0
        bne.s   4f
        lea     84(%sp),%sp
4:      addq.l  #8,%sp
        move.l  DUMP+0xE4,%d0
        clr.l   DUMP+0xE4
        jmp     epilogue

| ---- bus error
h_bus:  move.l  %sp,FRAME
        tst.b   HMODE
        beq     hb_rte
        cmpi.b  #2,HMODE
        beq     hb_drop
        clr.b   FEN
        movem.l %d0-%d2/%a0-%a1,-(%sp)          | the frame is at 20(%sp)
        move.w  20+0xA(%sp),%d0
        btst    #8,%d0
        beq     hb_fetch
        | a data fault: do the access and clear DF
        movea.l 20+0x10(%sp),%a0
        move.w  %d0,%d2
        lsr.w   #4,%d2
        andi.w  #3,%d2                          | 1 byte, 2 word, 3 three bytes, 0 long
        btst    #6,%d0
        beq.s   hb_wr
        moveq   #0,%d1
        cmpi.w  #1,%d2
        bne.s   1f
        move.b  (%a0),%d1
        bra.s   4f
1:      cmpi.w  #2,%d2
        bne.s   2f
        move.b  (%a0),%d1
        lsl.l   #8,%d1
        move.b  1(%a0),%d1
        bra.s   4f
2:      cmpi.w  #3,%d2
        bne.s   3f
        move.b  (%a0),%d1
        lsl.l   #8,%d1
        move.b  1(%a0),%d1
        lsl.l   #8,%d1
        move.b  2(%a0),%d1
        bra.s   4f
3:      move.b  (%a0),%d1
        lsl.l   #8,%d1
        move.b  1(%a0),%d1
        lsl.l   #8,%d1
        move.b  2(%a0),%d1
        lsl.l   #8,%d1
        move.b  3(%a0),%d1
4:      cmpi.b  #3,HMODE
        bne.s   5f
        eori.l  #1,%d1                          | (the broken handler: a wrong value)
5:      cmpi.b  #0xB0,20+6(%sp)
        bne.s   hb_df                           | a short frame has no data input buffer
        move.l  %d1,20+0x2C(%sp)
        bra.s   hb_df
hb_wr:  move.l  20+0x18(%sp),%d1
        cmpi.w  #1,%d2
        bne.s   1f
        move.b  %d1,(%a0)
        bra.s   hb_df
1:      cmpi.w  #2,%d2
        bne.s   2f
        move.b  %d1,1(%a0)
        lsr.l   #8,%d1
        move.b  %d1,(%a0)
        bra.s   hb_df
2:      cmpi.w  #3,%d2
        bne.s   3f
        move.b  %d1,2(%a0)
        lsr.l   #8,%d1
        move.b  %d1,1(%a0)
        lsr.l   #8,%d1
        move.b  %d1,(%a0)
        bra.s   hb_df
3:      move.b  %d1,3(%a0)
        lsr.l   #8,%d1
        move.b  %d1,2(%a0)
        lsr.l   #8,%d1
        move.b  %d1,1(%a0)
        lsr.l   #8,%d1
        move.b  %d1,(%a0)
hb_df:  bclr    #0,20+0xA(%sp)                  | DF
        bra.s   hb_out
| a fetch fault: the words into the stage images, the rerun bits cleared.  The address of stage B: PC + 4 in a
| short frame, the long at +$24 in a long one (PC + 4 if that is not an address in the test's code); stage C is
| the word before it.
hb_fetch:
        movea.l 20+2(%sp),%a0
        addq.l  #4,%a0
        cmpi.b  #0xB0,20+6(%sp)
        bne.s   1f
        move.l  20+0x24(%sp),%d1
        move.l  %d1,%d2
        andi.l  #0xFFFF0001,%d2
        cmpi.l  #0x08030000,%d2
        bne.s   1f
        movea.l %d1,%a0
1:      btst    #15,%d0
        beq.s   2f
        move.w  -2(%a0),20+0xC(%sp)
        andi.w  #0x5FFF,20+0xA(%sp)             | FC and RC
2:      btst    #14,%d0
        beq.s   3f
        move.w  (%a0),20+0xE(%sp)
        andi.w  #0xAFFF,20+0xA(%sp)             | FB and RB
3:
hb_out: movem.l (%sp)+,%d0-%d2/%a0-%a1
        move.b  #1,FEN
hb_rte: rte
| (must-fail run) a handler that says "done" for a write it did not do
hb_drop: btst   #0,0xA(%sp)
        beq.s   hb_rte
        btst    #6,0xB(%sp)
        bne.s   hb_rte
        bclr    #0,0xA(%sp)
        rte
hb_end:         | (session X1: the bench's run -q asks for a level 7 interrupt while an RTE between h_bus and here runs;
                | that interrupt's handler is an RTE of the bench's own, so that nothing here moves)

        .data
        .balign 4
regdef: .long   0x12345678,0x9ABCDEF0,0x0F1E2D3C,0x4B5A6978,0x00000005,0x80000001,0x7FFFFFFF,0x00000004
        .long   R1+0x80,R2+0x80,R1+0x280,R2+0x280,R1+0x4FE,R2+0x480,R1+0x680
fpdef:  .long   0x3FFF0000,0xC0000000,0x00000000        | 1.5
        .long   0xC0000000,0x90000000,0x00000000        | -2.25
        .long   0x40000000,0xC90FDAA2,0x2168C235        | pi
        .long   0x40200000,0x9502F900,0x00000000        | 1e10
        .long   0x3FF50000,0x83126E97,0x8D4FDF3B        | 0.001
        .long   0x40050000,0xC8000000,0x00000000        | 100
        .long   0xBFFE0000,0x80000000,0x00000000        | -0.5
        .long   0x3FFF0000,0x80000000,0x00000000        | 1
        .bss
        .balign 4
vtab:   .space  1024
