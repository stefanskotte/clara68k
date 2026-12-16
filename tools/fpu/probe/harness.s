| tools/fpu/probe/harness.s: the part of the FPU probe that cannot be C (session A10, part 2).
|
| Start-up, and everything that touches the FPU.  Each case runs inside one call of exec's Supervisor(), with
| interrupts masked and the VBR pointing at a vector table of our own, in which every exception leads back here.
| So no case can end the program: an exception nobody expected is noted, the case is given up and the next one
| runs.  Cases for user state are entered from there by an RTE and come back by TRAP #15.  The system's own
| vectors are never written to; the old VBR is back before Supervisor() returns.
|
| Written from docs/FPU_SPEC.md and docs/spec/fpu-exceptions.md.
        .text
        .globl  _start, sv_call, sv_user, sv_pend, sv_badfmt, sv_nop, sv_last, sv_frames, sv_busy
        .globl  cap_count, cap_count1, cap_limit, cap_stk, cap_frame, cap_esc, cap_lost, cap_lstk, cap_stuck

| struct ctx (probe.h)
        .equ    C_FPCR,0
        .equ    C_FPSR,4
        .equ    C_FPIAR,8
        .equ    C_FP,12                 | FP0, FP1, FP2: 12 bytes each
        .equ    C_MEM,48                | 24 bytes: the memory operand
        .equ    C_D0,72

_start: movem.l %d2-%d7/%a2-%a6,-(%sp)
        bsr.l   probe_main
        movem.l (%sp)+,%d2-%d7/%a2-%a6
        rts

| void sv_call(void *execbase, void (*routine)(void), void *arg): runs routine(%a2 = arg) in supervisor
| state, interrupts masked, with our own vectors.  Afterwards cap_lost is not zero if it had to be given up.
sv_call: movem.l %d2-%d7/%a2-%a6,-(%sp)
        move.l  48(%sp),%a6
        move.l  52(%sp),%a3
        move.l  56(%sp),%a2
        lea     sv_in(%pc),%a5
        jsr     -30(%a6)                | exec Supervisor()
        movem.l (%sp)+,%d2-%d7/%a2-%a6
        rts

sv_in:  ori.w   #0x0700,%sr
        movem.l %d2-%d7/%a2-%a6,-(%sp)
        move.l  %usp,%a0
        move.l  %a0,sv_usp
        movec   %vbr,%a4
        move.l  %a4,sv_vbr
        movem.l 0x60(%a4),%d0-%d7       | the interrupts stay the system's (level 7 cannot be masked)
        movem.l %d0-%d7,vectab+0x60
        clr.l   cap_count
        clr.l   cap_count1
        clr.l   cap_esc
        clr.l   cap_lost
        clr.l   cap_stuck
        clr.l   sv_resume
        clr.l   sv_skip
        move.l  %sp,sv_sp
        lea     vectab,%a0
        movec   %a0,%vbr
        tst.l   us_seen                 | the first time: keep the FPU as the program found it
        bne.s   1f
        addq.l  #1,us_seen
        fsave   us_frame
        tst.b   us_frame
        beq.s   1f                      | (a null frame: there are no registers to keep)
        fmovem.x %fp0-%fp7,us_fp
        fmovem.l %fpcr/%fpsr/%fpiar,us_ctl
        addq.l  #1,us_kept
1:      frestore nullf
        jsr     (%a3)
| The only way out, for every case.  Should the clean-up itself trap, h_esc goes on at sv_skip.
sv_out: move.l  sv_sp,%sp
        move.l  #1f,sv_skip
        frestore nullf                  | nothing pending, registers as after a reset
        tst.l   us_back
        beq.s   1f
        tst.l   us_kept
        beq.s   1f
        fmovem.x us_fp,%fp0-%fp7
        fmovem.l us_ctl,%fpcr/%fpsr/%fpiar
        frestore us_frame
1:      move.l  sv_usp,%a0
        move.l  %a0,%usp
        move.l  sv_vbr,%a0
        movec   %a0,%vbr
        movem.l (%sp)+,%d2-%d7/%a2-%a6
        rte

sv_last: addq.l #1,us_back              | the last call: sv_out gives the FPU back as it was
sv_nop: rts

| Every vector but the interrupts, TRAP #15 and 48 to 54.  If the routine has set sv_resume, the exception is part
| of the case: note which one and go on there.  Otherwise the case is lost: keep the stack frame and leave.
h_esc:  move.l  sv_skip,%d0
        bne.s   3f
        move.l  sv_resume,%d0
        beq.s   1f
        clr.l   sv_resume
        move.w  6(%sp),cap_esc+2        | format and vector offset
        move.w  #1,cap_esc
        move.l  %d0,%a0
        move.l  sv_sp,%sp
        subq.l  #4,%sp
        jmp     (%a0)
1:      move.l  %sp,%a0
        lea     cap_lstk,%a1            | 12 bytes: for formats $2 and $9 the last 4 are the instruction's address
        move.l  (%a0)+,(%a1)+
        move.l  (%a0)+,(%a1)+
        move.l  (%a0)+,(%a1)+
        addq.l  #1,cap_lost
        bra     sv_out
3:      move.l  sv_sp,%sp
        move.l  %d0,%a0
        jmp     (%a0)

| Vectors 48 to 54.  From user state nobody expects them.  Otherwise: the first cap_limit times it does nothing but RTE: on a 68882 the exception must come
| back every time (decision F-27).  Then it does what the manual asks: FSAVE, bit 27 of the BIU flags,
| FRESTORE, RTE.  The first stack frame and the first state frame are kept.
h_fp:   btst    #5,(%sp)
        beq.s   h_esc
        tst.l   sv_skip
        bne.s   h_esc
        movem.l %d0-%d1/%a0-%a1,-(%sp)
        move.l  cap_count,%d0
        bne.s   2f
        lea     16(%sp),%a0             | 20 bytes: all of a frame $9; of a frame $0 the first 8 mean something
        lea     cap_stk,%a1
        moveq   #4,%d1
1:      move.l  (%a0)+,(%a1)+
        dbra    %d1,1b
2:      addq.l  #1,%d0
        move.l  %d0,cap_count
        cmp.l   cap_limit,%d0
        bls.s   9f
        fsave   -(%sp)
        move.l  cap_limit,%d1
        addq.l  #1,%d1
        cmp.l   %d1,%d0
        bne.s   4f                      | (only the first one)
        moveq   #0,%d1
        move.b  1(%sp),%d1
        lsr.l   #2,%d1                  | long words after the first
        cmp.l   #53,%d1
        bls.s   5f
        moveq   #53,%d1
5:      move.l  %sp,%a0
        lea     cap_frame,%a1
3:      move.l  (%a0)+,(%a1)+
        dbra    %d1,3b
4:      cmp.l   #40,%d0                 | it does not go away: give up
        bls.s   7f
        addq.l  #1,cap_stuck
        bra     sv_out
7:      tst.b   (%sp)
        beq.s   6f                      | (a null frame has no flags)
        moveq   #0,%d1
        move.b  1(%sp),%d1
        bset    #3,(%sp,%d1.l)
6:      frestore (%sp)+
9:      movem.l (%sp)+,%d0-%d1/%a0-%a1
        rte

| The case itself: %a2 = struct pend.  Loads the registers, runs the stub, stores what it left.  The stub is one FPU
| instruction (or a few) and RTS; %a0 points to the memory operand, %d0 is loaded.  Registers are moved by
| FMOVEM and by moves of the control registers: they convert nothing and raise nothing, so what is stored is
| what the instruction left.
        .equ    P_STUB,0
        .equ    P_CTX,4                 | a struct ctx: in, and what the instruction left
        .equ    P_FNOP,80               | address of the FNOP, to compare with the stacked PC
run:    lea     P_CTX(%a2),%a5
        fmovem.x C_FP(%a5),%fp0-%fp2
        fmove.l C_FPIAR(%a5),%fpiar
        fmove.l C_FPSR(%a5),%fpsr
        lea     C_MEM(%a5),%a0
        move.l  C_D0(%a5),%d0
        move.l  P_STUB(%a2),%a3
        fmove.l C_FPCR(%a5),%fpcr
        jsr     (%a3)
        fmove.l %fpsr,C_FPSR(%a5)
        fmove.l %fpiar,C_FPIAR(%a5)
        fmovem.x %fp0-%fp2,C_FP(%a5)
        move.l  %d0,C_D0(%a5)
        rts

| sv_user: the case in user state, no trap enabled that can be taken.  Interrupts stay masked.
sv_user: clr.w  -(%sp)                  | a stack frame of format $0
        move.l  #1f,-(%sp)
        move.w  #0x0700,-(%sp)
        rte
1:      bsr     run
        trap    #15                     | vector 47: to sv_out

| sv_pend: the case in supervisor state, with traps enabled; then FNOP, which must report.
sv_pend: bsr    run
        move.l  cap_count,cap_count1    | taken so far: 0, or for FMOVE to memory its own
        move.l  #sv_fnop,P_FNOP(%a2)
sv_fnop: fnop
        rts

| sv_frames: the routines for the state frames, each a case of its own.  %a2 = an array of 16 slots of 64 long words,
| filled with $A5; each FSAVE goes to its slot.
        .macro  SLOT n
        lea     (\n*256)(%a2),%a0
        .endm
fr0:    SLOT    0                       | 0: after the null FRESTORE of sv_in
        fsave   (%a0)
        rts
fr1:    fmove.l #0,%fpcr                | 1: ... and a move to a control register
        SLOT    1
        fsave   (%a0)
        rts
fr2:    SLOT    15                      | 2: ... and an FMOVEM of a data register to memory
        fmovem.x %fp0-%fp0,(%a0)
        SLOT    2
        fsave   (%a0)
        rts
fr3:    fnop                            | 3: ... and FNOP
        SLOT    3
        fsave   (%a0)
        rts
fr4:    fmove.w #3,%fp1                 | 4: ... and an addition that has finished
        fadd.x  %fp1,%fp1
        fnop
        SLOT    4
        fsave   (%a0)
        SLOT    5                       | 5: again, a second FSAVE with nothing in between
        fsave   (%a0)
        rts
fr6:    fmovem.x ones,%fp0-%fp7         | 6: the registers after a null FRESTORE (from loaded ones)
        fmove.l #0x00000010,%fpcr
        fmove.l #0x0f000000,%fpsr
        fmove.l #0x12345678,%fpiar
        frestore nullf
        SLOT    6
        fmovem.x %fp0-%fp7,(%a0)
        fmovem.l %fpcr/%fpsr/%fpiar,96(%a0)
        rts
fr7:    SLOT    4                       | 7: an idle frame restored
        frestore (%a0)
        SLOT    7
        fsave   (%a0)
        rts
fr8:    move.l  #1f,sv_resume           | 8: after an illegal command word (it traps to h_esc and comes back)
        .word   0xf200,0x2000
1:      clr.l   sv_resume
        SLOT    8
        fsave   (%a0)
        rts

| sv_busy: the same array.  FSAVE straight behind a long instruction, then FRESTORE and the result.
        .macro  BUSY n, insn
        fmove.x num,%fp1
        fmove.x num2,%fp0
        fnop
        \insn
        SLOT    \n
        fsave   (%a0)
        fmove.l %fpcr,%d0               | (anything that is allowed on an idle unit)
        frestore (%a0)
        fnop
        fmovem.x %fp0-%fp0,232(%a0)
        rts
        .endm
bu0:    BUSY    0, "fadd.x %fp1,%fp0"
bu1:    BUSY    1, "fdiv.x %fp1,%fp0"
bu2:    BUSY    2, "fsin.x %fp1,%fp0"
bu3:    BUSY    3, "fetox.x %fp1,%fp0"
bu4:    BUSY    4, "fmove.p pnum,%fp0"
bu5:    BUSY    5, "fmod.x %fp1,%fp0"

| sv_badfmt: %a2 = struct bad { format word, in: which register state; out }.  An exception is made pending, then
| FRESTORE (%a1)+ of a frame with the given format word; after the format error FNOP shows if it is pending still.
sv_badfmt:
        fmove.l #0x2000,%fpcr           | OPERR enabled
        fmove.x inf,%fp0
        fsub.x  %fp0,%fp0               | infinity - infinity
        lea     cap_frame+216,%a1       | build the frame: the format word, then ones
        lea     -60(%a1),%a1
        move.l  %a1,%a0
        moveq   #14,%d0
1:      move.l  #-1,(%a0)+
        dbra    %d0,1b
        move.w  2(%a2),(%a1)
        move.l  %a1,%d3
        move.l  #2f,sv_resume
        frestore (%a1)+
        clr.l   sv_resume
2:      sub.l   %d3,%a1
        move.l  %a1,4(%a2)              | how far the address register moved
        fnop
        move.l  cap_count,8(%a2)        | not zero: the exception was still pending
        rts

        .data
        .balign 4
nullf:  .long   0
num:    .long   0x3fff0000,0xc0000001,0x23456789
num2:   .long   0x40c50000,0x9234567f,0x13579bdf
inf:    .long   0x7fff0000,0,0
pnum:   .long   0x02471234,0x56789012,0x34567891
ones:   .rept   8
        .long   0x3fff0000,0x80000000,0
        .endr
        .balign 4
cap_limit: .long 4
sv_frames: .long fr0,fr1,fr2,fr3,fr4,0,fr6,fr7,fr8      | (5 belongs to 4)
sv_busy: .long  bu0,bu1,bu2,bu3,bu4,bu5
        .balign 16
vectab: .rept   24                      | 0 to 23
        .long   h_esc
        .endr
        .skip   32                      | 24 to 31: the system's, copied by sv_in
        .rept   15                      | 32 to 46
        .long   h_esc
        .endr
        .long   sv_out                  | 47: TRAP #15
        .rept   7                       | 48 to 54
        .long   h_fp
        .endr
        .rept   201                     | 55 to 255
        .long   h_esc
        .endr
        .bss
        .balign 4
sv_vbr: .skip   4
sv_usp: .skip   4
sv_skip: .skip  4
us_seen: .skip  4
us_kept: .skip  4
us_back: .skip  4
us_fp:  .skip   96
us_ctl: .skip   12
us_frame: .skip 260
cap_lost: .skip 4
cap_stuck: .skip 4
cap_lstk: .skip 12
sv_sp:  .skip   4
sv_resume: .skip 4
cap_count: .skip 4
cap_count1: .skip 4
cap_esc: .skip  4
cap_stk: .skip  20
cap_frame: .skip 220
