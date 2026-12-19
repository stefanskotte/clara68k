| tools/fpu/check/check.s: the part of fpucheck that cannot be C (19 December 2026).
|
| Start-up, the routine that runs one case, FNOP and FSAVE by themselves, and the timing loops.  Everything here
| runs in user state with the system as it is, except four instructions inside exec's Supervisor() for FSAVE.
| While any of it runs, the task's tc_TrapCode is ck_trap (main.c sets it): an exception, line F on a machine
| without an FPU for one, ends that one call and is reported; it does not end the program.
        .text
        .globl  _start, ck_call, ck_run, ck_fnop, ck_fsave, ck_trap, ck_vec, ck_frame
        .globl  tm_run, tm_body, tm_freq

_start: movem.l %d2-%d7/%a2-%a6,-(%sp)
        bsr.l   check_main
        movem.l (%sp)+,%d2-%d7/%a2-%a6
        rts

| A case (cases.s; struct kase in main.c)
        .equ    K_STUB,0
        .equ    K_FPCR,4
        .equ    K_FPSR,8
        .equ    K_FP,12                 | FP0, FP1: 12 bytes each
        .equ    K_MEM,36                | the memory operand as it is before
        .equ    K_MOFF,48               | where in it (A0) points: 2 for a word, 3 for a byte
        .equ    K_GFP,52                | afterwards: FP0
        .equ    K_GFPSR,64              | ... FPSR
        .equ    K_GMEM,68               | ... the memory operand

| u32 ck_call(void (*routine)(void), void *a2): 0, or -1 if an exception ended it (ck_vec has its vector number)
ck_call: movem.l %d2-%d7/%a2-%a6,-(%sp)
        move.l  48(%sp),%a3
        move.l  52(%sp),%a2
        clr.l   ck_vec
        move.l  %sp,ck_sp
        jsr     (%a3)
        moveq   #0,%d0
ck_out: movem.l (%sp)+,%d2-%d7/%a2-%a6
        rts
ck_trap: move.l (%sp)+,ck_vec           | exec hands over the vector number, above the processor's own frame
        move.l  #ck_back,2(%sp)
        rte
ck_back: move.l ck_sp,%sp
        moveq   #-1,%d0
        bra.s   ck_out

| One case, %a2 = the case.  As the probe ran it on the chip: registers, FPSR, then FPCR, then the instruction.
| FMOVEM and the moves of control registers convert nothing and raise nothing.
ck_run: fmovem.x K_FP(%a2),%fp0-%fp1
        fmove.l K_FPSR(%a2),%fpsr
        lea     K_GMEM(%a2),%a0
        move.l  K_MEM(%a2),(%a0)
        move.l  K_MEM+4(%a2),4(%a0)
        move.l  K_MEM+8(%a2),8(%a0)
        add.l   K_MOFF(%a2),%a0
        move.l  K_STUB(%a2),%a3
        fmove.l K_FPCR(%a2),%fpcr
        jsr     (%a3)
        fmove.l %fpsr,K_GFPSR(%a2)
        fmovem.x %fp0,K_GFP(%a2)
        fmove.l #0,%fpcr
        rts

ck_fnop: fnop
        rts

| FSAVE of an FPU that has just done something: ck_frame gets the frame's first long word ($1F38....: a 68882's
| idle frame of 56 bytes behind that word).
ck_fsave: fmove.l #0,%fpcr
        move.l  4.w,%a6
        lea     1f(%pc),%a5
        jsr     -30(%a6)                | exec Supervisor()
        rts
1:      fsave   ck_frame
        frestore ck_frame
        rte

| Timing: u32 tm_run(void *timerbase, void (*body)(void)): the E-clock ticks that 1,000 turns of the body's loop
| took, by timer.device's ReadEClock(), in user state with interrupts and multitasking as they are; -1 if an
| exception ended it.  The ten loops are the probe's (tools/fpu/probe/harness.s, tb0 to tb9), byte for byte, with the
| same numbers in the registers: the Makefile compares them.
tm_run: movem.l %d2-%d7/%a2-%a6,-(%sp)
        move.l  48(%sp),%a6
        move.l  52(%sp),%a3
        clr.l   ck_vec
        move.l  %sp,ck_sp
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
        movem.l (%sp)+,%d2-%d7/%a2-%a6
        rts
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
tbend:

        .data
        .balign 4
num:    .long   0x3fff0000,0xc0000001,0x23456789
tnum:   .long   0x40000000,0xc90fdaa2,0x2168c235
tm_mem: .long   0x3ff8c000,0x01234567,0,0,0,0     | a double (1.5 and a bit), and room for a packed number
tm_body: .long  tb0,tb1,tb2,tb3,tb4,tb5,tb6,tb7,tb8,tb9
        .bss
        .balign 4
ck_sp:  .skip   4
ck_vec: .skip   4
ck_frame: .skip 260
tm_freq: .skip  4
tm_e0:  .skip   8
tm_e1:  .skip   8
