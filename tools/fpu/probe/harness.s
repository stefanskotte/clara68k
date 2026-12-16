| tools/fpu/probe/harness.s: the part of the FPU probe that cannot be C (session A10, part 2).
|
| Start-up, the runner for probes in user state, and the routines that run in supervisor state under
| exec's Supervisor().  Those take over the vectors of the FPU exceptions for the few microseconds they
| need, with interrupts masked, and put everything back.
|
| Written from docs/FPU_SPEC.md and docs/spec/fpu-exceptions.md.
        .text
        .globl  _start, fp_run, sv_call, sv_pend, sv_frames, sv_badfmt, sv_busy
        .globl  cap_count, cap_count1, cap_limit, cap_stk, cap_frame, cap_esc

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

| void fp_run(struct ctx *c, void (*stub)(void)): user state, no trap enabled that can be taken.
| The stub is one FPU instruction (or a few) and RTS; %a0 points to the memory operand, %d0 is loaded.
| Registers are moved by FMOVEM and by moves of the control registers: they convert nothing and
| raise nothing, so what is stored is what the instruction left.
fp_run: movem.l %d2-%d7/%a2-%a6,-(%sp)
        move.l  48(%sp),%a2
        move.l  52(%sp),%a3
        fmovem.x C_FP(%a2),%fp0-%fp2
        fmove.l C_FPIAR(%a2),%fpiar
        fmove.l C_FPSR(%a2),%fpsr
        lea     C_MEM(%a2),%a0
        move.l  C_D0(%a2),%d0
        fmove.l C_FPCR(%a2),%fpcr
        jsr     (%a3)
        fmove.l %fpsr,C_FPSR(%a2)
        fmove.l %fpiar,C_FPIAR(%a2)
        fmove.l #0,%fpcr
        fmovem.x %fp0-%fp2,C_FP(%a2)
        move.l  %d0,C_D0(%a2)
        movem.l (%sp)+,%d2-%d7/%a2-%a6
        rts

| void sv_call(void *execbase, void (*routine)(void), void *arg): runs routine(%a2 = arg) in supervisor
| state, interrupts masked, with the vectors 11, 13, 14 and 48 to 54 pointing here.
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
        movec   %vbr,%a4
        lea     sv_vecs,%a0
        move.l  0x2c(%a4),(%a0)+
        move.l  0x34(%a4),(%a0)+
        move.l  0x38(%a4),(%a0)+
        lea     0xc0(%a4),%a1
        moveq   #6,%d0
1:      move.l  (%a1),(%a0)+
        move.l  #h_fp,(%a1)+
        dbra    %d0,1b
        move.l  #h_esc,0x2c(%a4)
        move.l  #h_esc,0x34(%a4)
        move.l  #h_esc,0x38(%a4)
        clr.l   cap_count
        clr.l   cap_count1
        clr.l   cap_esc
        clr.l   sv_resume
        move.l  %sp,sv_sp
        frestore nullf
        jsr     (%a3)
sv_out: move.l  sv_sp,%sp               | (also from an exception nobody expected)
        frestore nullf                  | nothing pending, registers as after a reset
        movec   %vbr,%a4
        lea     sv_vecs,%a0
        move.l  (%a0)+,0x2c(%a4)
        move.l  (%a0)+,0x34(%a4)
        move.l  (%a0)+,0x38(%a4)
        lea     0xc0(%a4),%a1
        moveq   #6,%d0
1:      move.l  (%a0)+,(%a1)+
        dbra    %d0,1b
        movem.l (%sp)+,%d2-%d7/%a2-%a6
        rte

| Vectors 11, 13 and 14: note which one and leave, to sv_resume if the routine has set it.
h_esc:  move.w  6(%sp),cap_esc+2        | format and vector offset
        move.w  #1,cap_esc
        move.l  sv_resume,%d0
        beq     sv_out
        clr.l   sv_resume
        move.l  %d0,%a0
        move.l  sv_sp,%sp
        subq.l  #4,%sp
        jmp     (%a0)

| Vectors 48 to 54.  The first cap_limit times it does nothing but RTE: on a 68882 the exception must come
| back every time (decision F-27).  Then it does what the manual asks: FSAVE, bit 27 of the BIU flags,
| FRESTORE, RTE.  The first stack frame and the first state frame are kept.
h_fp:   movem.l %d0-%d1/%a0-%a1,-(%sp)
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
        bhi     sv_out
        tst.b   (%sp)
        beq.s   6f                      | (a null frame has no flags)
        moveq   #0,%d1
        move.b  1(%sp),%d1
        bset    #3,(%sp,%d1.l)
6:      frestore (%sp)+
9:      movem.l (%sp)+,%d0-%d1/%a0-%a1
        rte

| sv_pend: %a2 = struct pend.  An instruction with traps enabled; what it leaves; then FNOP, which must report.
        .equ    P_STUB,0
        .equ    P_CTX,4                 | a struct ctx: in, and what the instruction left
        .equ    P_FNOP,80               | address of the FNOP, to compare with the stacked PC
        .equ    P_STUBPC,84
sv_pend:
        lea     P_CTX(%a2),%a5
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
        move.l  cap_count,cap_count1    | taken so far: 0, or for FMOVE to memory its own
sv_fnop: fnop
        move.l  #sv_fnop,P_FNOP(%a2)
        rts

| sv_frames: %a2 = an array of 16 slots of 64 long words, filled with $A5; each FSAVE goes to its slot.
        .macro  SLOT n
        lea     (\n*256)(%a2),%a0
        .endm
sv_frames:
        frestore nullf                  | 0: after a null FRESTORE
        SLOT    0
        fsave   (%a0)
        frestore nullf                  | 1: ... and a move to a control register
        fmove.l #0,%fpcr
        SLOT    1
        fsave   (%a0)
        frestore nullf                  | 2: ... and an FMOVEM of a data register to memory
        SLOT    15
        fmovem.x %fp0-%fp0,(%a0)
        SLOT    2
        fsave   (%a0)
        frestore nullf                  | 3: ... and FNOP
        fnop
        SLOT    3
        fsave   (%a0)
        frestore nullf                  | 4: ... and an addition that has finished
        fmove.w #3,%fp1
        fadd.x  %fp1,%fp1
        fnop
        SLOT    4
        fsave   (%a0)
        SLOT    5                       | 5: again, a second FSAVE with nothing in between
        fsave   (%a0)
        frestore nullf                  | 6: the registers after a null FRESTORE (from loaded ones)
        fmovem.x ones,%fp0-%fp7
        fmove.l #0x00000010,%fpcr
        fmove.l #0x0f000000,%fpsr
        fmove.l #0x12345678,%fpiar
        frestore nullf
        SLOT    6
        fmovem.x %fp0-%fp7,(%a0)
        fmovem.l %fpcr/%fpsr/%fpiar,96(%a0)
        frestore nullf                  | 7: an idle frame restored: are the registers left alone?
        SLOT    4
        frestore (%a0)
        SLOT    7
        fsave   (%a0)
        frestore nullf                  | 8: after an illegal command word (it traps to h_esc and comes back)
        move.l  #1f,sv_resume
        .word   0xf200,0x2000
1:      SLOT    8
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
        .endm
sv_busy:
        BUSY    0, "fadd.x %fp1,%fp0"
        BUSY    1, "fdiv.x %fp1,%fp0"
        BUSY    2, "fsin.x %fp1,%fp0"
        BUSY    3, "fetox.x %fp1,%fp0"
        BUSY    4, "fmove.p pnum,%fp0"
        BUSY    5, "fmod.x %fp1,%fp0"
        rts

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
        .bss
        .balign 4
sv_vecs: .skip  40
sv_sp:  .skip   4
sv_resume: .skip 4
cap_count: .skip 4
cap_count1: .skip 4
cap_esc: .skip  4
cap_stk: .skip  20
cap_frame: .skip 220
