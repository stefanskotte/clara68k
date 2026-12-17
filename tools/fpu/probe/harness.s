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
        .globl  sv_line, sv_trace, sv_pred, h_fp, tr_i, cap_tr, cap_trn, tm_run, tm_trap, tm_body, tm_vec, tm_freq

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
        clr.l   tr_armed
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
        move.w  22(%sp),%d1             | BSUN: the conditional runs again after the RTE, and would trap for ever.
        and.w   #0x0fff,%d1             | So take NAN out of the condition codes (one of the manual's ways out).
        cmp.w   #0x00c0,%d1
        bne.s   8f
        fmove.l %fpsr,%d1
        bclr    #24,%d1
        fmove.l %d1,%fpsr
8:      fsave   -(%sp)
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
fr9:    fmove.l %fpcr,%d0               | 9: after a control register was read, nothing else
        SLOT    9
        fsave   (%a0)
        rts
fr10:   fseq    %d0                     | 10: after a conditional
        SLOT    10
        fsave   (%a0)
        rts
fr11:   fmove.w #3,%fp1                 | 11: after a store to Dn
        fmove.l %fp1,%d0
        SLOT    11
        fsave   (%a0)
        rts
fr12:   fmovecr #0,%fp0                 | 12: after FMOVECR
        SLOT    12
        fsave   (%a0)
        rts
fr13:   fmove.l #0x2000,%fpcr           | 13: an exception pending, saved outside any handler, and brought back
        fmove.x inf,%fp0
        fsub.x  %fp0,%fp0               | infinity - infinity, OPERR enabled
        SLOT    13
        fsave   (%a0)
        fnop                            | F-27: FSAVE has cleared it, so nothing is taken here
        move.l  cap_count,240(%a0)
        frestore (%a0)
        fnop                            | ... and FRESTORE of that frame brings it back: taken here, once
        move.l  cap_count,244(%a0)
        rts

| sv_line: line F against the FPU's own state.  %a2 = the same array; results in slot 14: 4 long words for each routine.
        .equ    OUT,14*256
        .macro  LINEF n, w0, w1         | FPIAR after a line-F trap, an exception enabled but none pending (F-6)
        fmove.l #0x12345678,%fpiar
        fmove.l #0x2000,%fpcr
        move.l  #1f,sv_resume
        .word   \w0,\w1
1:      clr.l   sv_resume
        fmove.l %fpiar,%d0
        move.l  %d0,(OUT+16*\n)(%a2)
        move.l  cap_esc,(OUT+16*\n+4)(%a2)
        rts
        .endm
        .macro  LINEP n, w0, w1         | an exception pending and then a word that takes line F: which comes first?
        fmove.l #0x2000,%fpcr
        fmove.x inf,%fp0
        fsub.x  %fp0,%fp0
        move.l  #1f,sv_resume
        .word   \w0,\w1
1:      clr.l   sv_resume
        move.l  cap_count,(OUT+16*\n)(%a2)     | FP exceptions taken up to the line-F trap
        move.l  cap_esc,(OUT+16*\n+4)(%a2)
        fnop
        move.l  cap_count,(OUT+16*\n+8)(%a2)   | ... and after the next FP instruction
        rts
        .endm
fl0:    LINEF   0, 0xf200, 0x2000       | a command word that does not exist (class 001)
fl1:    LINEF   1, 0xf208, 0x4822       | FADD.X with An as its operand
fl2:    LINEP   2, 0xf200, 0x2000
fl3:    LINEP   3, 0xf208, 0x4822

| sv_trace: a traced FMOVE.B to memory that takes its own exception (F-34).  h_trace notes where each trace exception
| found the processor and how many FP exceptions had been taken by then, and switches tracing off in the stacked SR.
tr0:    fmove.l #0x2000,%fpcr
        fmove.w #300,%fp1
        lea     OUT(%a2),%a0
        clr.l   cap_trn
        addq.l  #1,tr_armed
        ori.w   #0x8000,%sr
tr_i:   fmove.b %fp1,(%a0)              | 300 does not fit: OPERR after the store, frame $9
        nop
        andi.w  #0x3fff,%sr
        clr.l   tr_armed
        rts
h_trace: tst.l  tr_armed                | a trace exception nobody asked for is like any other: the case is given up
        beq     h_esc
        movem.l %d0/%a0,-(%sp)
        move.l  cap_trn,%d0
        cmp.l   #4,%d0
        bcc.s   1f
        lea     cap_tr,%a0
        lsl.l   #4,%d0
        add.l   %d0,%a0
        move.l  10(%sp),(%a0)+          | stacked PC
        move.l  cap_count,(%a0)+
        move.l  14(%sp),(%a0)+          | format and vector offset; then, in a frame $2, the instruction's address
        move.l  16(%sp),(%a0)+
        addq.l  #1,cap_trn
1:      movem.l (%sp)+,%d0/%a0
        andi.w  #0x3fff,(%sp)
        rte

| sv_pred: %a2 = { condition codes 0 to 15, out: predicates that are true, out: predicates that set BSUN }.  All 32
| predicates as FScc D0, each from the same FPSR.  FPCR is 0, so BSUN is noted and not taken.
sv_pred: moveq  #0,%d2
        moveq   #0,%d3
        moveq   #31,%d4
1:      move.l  (%a2),%d0
        moveq   #24,%d1
        lsl.l   %d1,%d0
        fmove.l %d0,%fpsr
        moveq   #0,%d0
        jsr     pr_tab(%pc,%d4.l*8)
        tst.b   %d0
        beq.s   2f
        bset    %d4,%d2
2:      fmove.l %fpsr,%d1
        btst    #15,%d1
        beq.s   3f
        bset    %d4,%d3
3:      dbra    %d4,1b
        move.l  %d2,4(%a2)
        move.l  %d3,8(%a2)
        rts
        .set    pn,0
pr_tab: .rept   32
        .word   0xf240,pn,0x4e75,0x4e71 | FScc D0; RTS
        .set    pn,pn+1
        .endr

| Timing, for information.  u32 tm_run(void *timerbase, void (*body)(void)): the E-clock ticks that 1,000 turns of the
| body's loop took, by timer.device's ReadEClock(), in user state with interrupts and multitasking as they are.
| While it runs the task's tc_TrapCode is tm_trap (main.c sets it): an exception ends the measurement and nothing else.
tm_run: movem.l %d2-%d7/%a2-%a6,-(%sp)
        move.l  48(%sp),%a6
        move.l  52(%sp),%a3
        clr.l   tm_vec
        move.l  %sp,tm_sp
        fmove.l #0,%fpcr
        fmove.x num,%fp1
        fmove.x tnum,%fp0
        lea     tm_mem,%a2
        lea     tm_e0,%a0
        jsr     -60(%a6)                | ReadEClock()
        move.l  %d0,tm_freq
        jsr     (%a3)
        lea     tm_e1,%a0
        jsr     -60(%a6)
        move.l  tm_e1+4,%d0
        sub.l   tm_e0+4,%d0
tm_out: movem.l (%sp)+,%d2-%d7/%a2-%a6
        rts
tm_trap: move.l (%sp)+,tm_vec           | exec hands over the vector number, above the processor's own frame
        move.l  #tm_back,2(%sp)
        rte
tm_back: move.l tm_sp,%sp
        moveq   #-1,%d0
        bra.s   tm_out
        .macro  TIME insn
        move.w  #999,%d1
1:      \insn
        dbra    %d1,1b
        rts
        .endm
tb0:    move.w  #999,%d1                | the loop alone
1:      dbra    %d1,1b
        rts
tb1:    TIME    "fmove.x %fp1,%fp0"
tb2:    TIME    "fadd.x %fp1,%fp0"
tb3:    TIME    "fmul.x %fp1,%fp0"
tb4:    TIME    "fdiv.x %fp1,%fp0"
tb5:    TIME    "fsqrt.x %fp1,%fp0"
tb6:    TIME    "fsin.x %fp1,%fp0"
tb7:    TIME    "fetox.x %fp1,%fp0"
tb8:    TIME    "fmove.p %fp1,12(%a2){#17}"
tb9:    TIME    "fmove.d (%a2),%fp0"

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
        move.l  cap_count,244(%a0)      | FP exceptions taken (the last of these routines enables one)
        rts
        .endm
bu0:    BUSY    0, "fadd.x %fp1,%fp0"
bu1:    BUSY    1, "fdiv.x %fp1,%fp0"
bu2:    BUSY    2, "fsin.x %fp1,%fp0"
bu3:    BUSY    3, "fetox.x %fp1,%fp0"
bu4:    BUSY    4, "fmove.p pnum,%fp0"
bu5:    BUSY    5, "fmod.x %fp1,%fp0"
bu6:    BUSY    6, "fsqrt.x %fp1,%fp0"
bu7:    BUSY    7, "fatan.x %fp1,%fp0"
bu8:    fmove.l #0x2000,%fpcr           | the arc sine of 1.5: an operand error that is enabled
        BUSY    8, "fasin.x %fp1,%fp0"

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
sv_frames: .long fr0,fr1,fr2,fr3,fr4,0,fr6,fr7,fr8,fr9,fr10,fr11,fr12,fr13      | (5 belongs to 4)
sv_busy: .long  bu0,bu1,bu2,bu3,bu4,bu5,bu6,bu7,bu8
sv_line: .long  fl0,fl1,fl2,fl3
sv_trace: .long tr0
tm_body: .long  tb0,tb1,tb2,tb3,tb4,tb5,tb6,tb7,tb8,tb9
tnum:   .long   0x40000000,0xc90fdaa2,0x2168c235
tm_mem: .long   0x3ff8c000,0x01234567,0,0,0,0     | a double (1.5 and a bit), and room for a packed number
        .balign 16
vectab: .rept   9                       | 0 to 8
        .long   h_esc
        .endr
        .long   h_trace                 | 9: only sv_trace sets the trace bit
        .rept   14                      | 10 to 23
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
cap_trn: .skip  4
tr_armed: .skip 4
cap_tr: .skip   64
tm_sp:  .skip   4
tm_vec: .skip   4
tm_freq: .skip  4
tm_e0:  .skip   8
tm_e1:  .skip   8
