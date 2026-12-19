| A small ROM for the build with the FPU on the whole adapter: the timing loops of the 68882 probe
| (tools/fpu/probe/harness.s, group Z: tb0 to tb9), run from fast RAM in user state, as the probe runs
| them on the owner's A1200.  The loops stand here with the probe's own macro; tb/fpu/chiptime.sh compares their
| bytes with the probe's.  Behind them are loops of the same shape for instructions that the probe did not
| time (x0 on).  The bench counts the clocks (iprof=1): each loop is called twice, and before every call
| and at the end the ROM writes to $09000028, where the bench prints its profile.
| Registers as tm_run of the probe sets them: FPCR 0, FP1 = num, FP0 = tnum, A2 = tm_mem.
| Written for this project.
        .equ    CIAA,   0xBFE001
        .equ    BENCH,  0xF00000
        .equ    FAST,   0x08010000
        .equ    MARK,   0x09000028
        .text
rom:    .long   0x00040000
        .long   start
start:  move.w  #0x2700,%sr
        move.b  #0x03,CIAA+0x200
        move.b  #0x02,CIAA
        lea     0x40000,%sp
        lea     prog(%pc),%a0                   | everything from `prog' on goes to fast RAM
        lea     FAST,%a1
        move.w  #(progend-prog)/4,%d0
1:      move.l  (%a0)+,(%a1)+
        dbra    %d0,1b
        lea     FAST+0x8000,%a0                 | the user stack, in fast RAM too
        move.l  %a0,%usp
        jmp     FAST+main-prog

        .balign 0x200
prog:
        .macro  TIME insn
        move.w  #999,%d1
1:      \insn
        dbra    %d1,1b
        rts
        .endm
| ---- the probe's loops, as they stand there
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
| ---- instructions the probe did not time, in loops of the same shape
x0:     TIME    "fsub.x %fp1,%fp0"
x1:     TIME    "fcmp.x %fp1,%fp0"
x2:     TIME    "ftst.x %fp0"
x3:     TIME    "fadd.d (%a2),%fp0"
x4:     TIME    "fmul.d (%a2),%fp0"
x5:     TIME    "fdiv.d (%a2),%fp0"
x6:     TIME    "fadd.s (%a2),%fp0"
x7:     TIME    "fmove.s (%a2),%fp0"
x8:     TIME    "fmove.x 24(%a2),%fp0"
x9:     TIME    "fmove.l %d0,%fp0"
x10:    TIME    "fmove.d %fp1,12(%a2)"
x11:    TIME    "fmove.s %fp1,12(%a2)"
x12:    TIME    "fmove.x %fp1,12(%a2)"
x13:    TIME    "fmove.l %fp1,%d0"
x14:    TIME    ".short 0xf280,0x0002"  | FBF.W: never taken
x15:    TIME    ".short 0xf28f,0x0002"  | FBT.W to the next instruction: always taken
x16:    TIME    "fmove.l %fpsr,%d0"
xend:

        .balign 0x200                           | (prog stands at a multiple of $200 too: the loops must end before
                                                | main, or the bench's profile does not hold them; chiptime.sh checks)
main:   move.w  #0,%sr                          | user state, interrupts open: nothing asks for one here
        lea     tab(%pc),%a4
        moveq   #(tabend-tab)/2-1,%d6
1:      moveq   #1,%d5                          | each loop twice
2:      move.l  %d6,MARK
        lea     prog(%pc),%a3
        add.w   (%a4),%a3
        move.l  #123456789,%d0
        fmove.l #0,%fpcr
        fmove.x num(%pc),%fp1
        fmove.x tnum(%pc),%fp0
        lea     tm_mem(%pc),%a2
        jsr     (%a3)
        dbra    %d5,2b
        addq.l  #2,%a4
        dbra    %d6,1b
        nop
        move.l  %d6,MARK
        nop
        nop
        move.w  #0,BENCH+4
9:      bra.s   9b
        .balign 4
tab:    .word   tb0-prog,tb1-prog,tb2-prog,tb3-prog,tb4-prog,tb5-prog,tb6-prog,tb7-prog,tb8-prog,tb9-prog
        .word   x0-prog,x1-prog,x2-prog,x3-prog,x4-prog,x5-prog,x6-prog,x7-prog,x8-prog,x9-prog
        .word   x10-prog,x11-prog,x12-prog,x13-prog,x14-prog,x15-prog,x16-prog
tabend:
        .balign 4
| the probe's numbers (harness.s: num, tnum, tm_mem)
num:    .long   0x3fff0000,0xc0000001,0x23456789
tnum:   .long   0x40000000,0xc90fdaa2,0x2168c235
tm_mem: .long   0x3ff8c000,0x01234567,0,0,0,0     | a double (1.5 and a bit), and room for a packed number
        .long   0x3fff0000,0xc0000001,0x23456789  | (not the probe's: an extended number in memory, for x8)
        .long   0
progend:
