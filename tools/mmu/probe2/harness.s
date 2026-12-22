| tools/mmu/probe2/harness.s: the part of the second MMU probe that cannot be C (row A20; O-48).
| Made from tools/mmu/probe/harness.s.  New here: the CCR an operation starts with, which exception's frame is kept,
| a stage image replaced in a data fault's frame, and the instruction cache emptied before every operation.
|
| sv_run() executes a list of operations (struct op, probe.h) inside one call of exec's Supervisor(), with
| interrupts masked, both caches off and the VBR pointing at a vector table of our own.  An operation is one
| instruction (or a few) that main.c has put together as words; it is copied into `slot`, followed by TRAP #15,
| and entered by an RTE with the registers the operation names.  Every exception leads back here: it is noted in
| the operation's record and then treated as the operation's policy says (give the instruction up; RTE as it is;
| repair a descriptor and RTE; complete the cycle in the frame and RTE).  So no operation can end the program.
|
| The MMU's registers are read once, at the first call, and written back at the end of every call, whatever the
| list did; then the translation cache is emptied.  If translation is found switched on at the first call, nothing
| is ever written back (main.c then runs nothing that writes an MMU register).  The system's vectors are never
| written to; VBR, USP, SFC, DFC and CACR are as before when Supervisor() returns.
|
| Written from the MC68030 User's Manual (third edition, 8.2 and 8.4: the frames; 9.7 and 9.8: the registers and
| instructions) and the Programmer's Reference Manual (the instruction words), in this project's own words.
        .text
        .globl  _start, sv_run, libcall, slot, cap_frame, cap_fsize, sv_tc, sv_tt0, sv_tt1, sv_crp, sv_srp, sv_psr
        .globl  sv_arg, sv_mmu, sv_handsoff, sv_lost, sv_cacr, sv_vbr, sv_lostfv, sv_lostpc

| struct op (probe.h)
        .equ    O_NW,0
        .equ    O_FLAGS,2
        .equ    O_W,4
        .equ    O_D0,28
        .equ    O_D1,32
        .equ    O_A0,36
        .equ    O_A1,40
        .equ    O_FC,44
        .equ    O_GPTR,48
        .equ    O_GVAL,52
        .equ    O_POKE,56
        .equ    O_POKEV,60
        .equ    O_DIB,64
        .equ    O_FRN,68                | which exception's frame to keep (0: the first)
        .equ    O_CCR,70                | the CCR on entry
        .equ    O_IMG,174               | a stage image for flags $1000 and $2000
        .equ    O_OD0,72
        .equ    O_OD1,76
        .equ    O_OA0,80
        .equ    O_OA1,84
        .equ    O_OSR,88
        .equ    O_NEXC,90
        .equ    O_EV,92
        .equ    O_DONE,172
        .equ    O_SIZE,176
        .equ    MAXBE,8                 | bus errors handled for one operation before it is given up

_start: move.l  %a0,sv_arg              | the command line
        movem.l %d2-%d7/%a2-%a6,-(%sp)
        bsr.l   probe_main
        movem.l (%sp)+,%d2-%d7/%a2-%a6
        rts

| u32 libcall(void *base, int lvo, u32 d0, u32 d1, u32 d2, u32 d3, u32 a0, u32 a1): a library function, A6 kept
libcall: movem.l %d2-%d7/%a2-%a6,-(%sp)
        move.l  48(%sp),%a6
        move.l  52(%sp),%a2
        movem.l 56(%sp),%d0-%d3/%a0-%a1
        moveq   #0,%d4                  | (DoPkt's further arguments)
        moveq   #0,%d5
        moveq   #0,%d6
        moveq   #0,%d7
        jsr     (%a6,%a2.l)
        movem.l (%sp)+,%d2-%d7/%a2-%a6
        rts

| void sv_run(void *execbase, struct op *ops, u32 n)
sv_run: movem.l %d2-%d7/%a2-%a6,-(%sp)
        move.l  48(%sp),%a6
        move.l  52(%sp),sv_op
        move.l  56(%sp),sv_left
        lea     sv_in(%pc),%a5
        jsr     -30(%a6)                | exec Supervisor()
        movem.l (%sp)+,%d2-%d7/%a2-%a6
        rts

| One instruction that may trap: if it does, go on behind it.
        .macro  try insn:vararg
        move.l  #9f,sv_skip
        \insn
9:
        .endm

sv_in:  ori.w   #0x0700,%sr
        move.l  %usp,%a0
        move.l  %a0,sv_usp
        movec   %vbr,%a4
        move.l  %a4,sv_vbr
        lea     0x60(%a4),%a0           | the interrupts stay the system's (level 7 cannot be masked)
        lea     vectab+0x60,%a1
        moveq   #7,%d0
1:      move.l  (%a0)+,(%a1)+
        dbra    %d0,1b
        move.l  %sp,sv_sp
        clr.l   sv_inop
        clr.l   sv_skip
        lea     vectab,%a0
        movec   %a0,%vbr
        movec   %cacr,%d0
        move.l  %d0,sv_cacr
        move.l  #0x0808,%d0             | both caches off and emptied: they are looked up with logical addresses
        movec   %d0,%cacr
        movec   %sfc,%d0
        move.l  %d0,sv_sfc
        movec   %dfc,%d0
        move.l  %d0,sv_dfc
        tst.l   sv_seen                 | the first time: keep the MMU's registers as the program found them
        bne.s   5f
        addq.l  #1,sv_seen
        move.l  #4f,sv_skip
        pmove   %tc,sv_tc
        pmove   %tt0,sv_tt0
        pmove   %tt1,sv_tt1
        pmove   %crp,sv_crp
        pmove   %srp,sv_srp
        pmove   %psr,sv_psr
        addq.l  #1,sv_mmu               | all six were read without a trap
        tst.l   sv_tc
        bpl.s   4f
        addq.l  #1,sv_handsoff          | translation is on: somebody else's set-up, not to be touched
4:      clr.l   sv_skip
5:
sv_loop: tst.l  sv_left
        beq     sv_end
        subq.l  #1,sv_left
        move.l  sv_op,%a2
        move.w  O_FLAGS(%a2),%d2
        btst    #8,%d2                  | guarded: only if a long word in memory has the value named
        beq.s   1f
        move.l  O_GPTR(%a2),%a0
        move.l  (%a0),%d0
        cmp.l   O_GVAL(%a2),%d0
        beq.s   1f
        move.w  #2,O_DONE(%a2)          | not run, and neither is the rest of the list
        bra     sv_end
1:      movec   %cacr,%d0               | the instruction cache off and emptied before the slot is written again
        and.w   #0x2100,%d0             | (an operation may have switched it on; the data cache stays as it is)
        or.w    #0x0008,%d0
        movec   %d0,%cacr
        lea     slot,%a1
        lea     O_W(%a2),%a0
        move.w  O_NW(%a2),%d0
        subq.w  #1,%d0
2:      move.w  (%a0)+,(%a1)+
        dbra    %d0,2b
        move.w  #0x4e4f,(%a1)+          | TRAP #15, the way back
        move.w  #0x4e4f,(%a1)+
        move.w  #0x4e4f,(%a1)+
        clr.w   O_NEXC(%a2)
        clr.l   sv_bes
        move.l  O_FC(%a2),%d0
        movec   %d0,%dfc
        lsr.l   #8,%d0
        movec   %d0,%sfc
        move.l  %sp,sv_opsp
        clr.w   -(%sp)                  | a stack frame of format $0 that enters the slot
        pea     slot
        move.w  #0x2700,%d0
        btst    #0,%d2
        beq.s   3f
        and.w   #0xdfff,%d0             | in user state (interrupts stay masked)
3:      btst    #1,%d2
        beq.s   4f
        or.w    #0x8000,%d0             | traced
4:      or.w    O_CCR(%a2),%d0          | the CCR the operation starts with (0 unless the case says)
        move.w  %d0,-(%sp)
        move.l  O_D0(%a2),%d0
        move.l  O_D1(%a2),%d1
        move.l  O_A0(%a2),%a0
        move.l  O_A1(%a2),%a1
        moveq   #0,%d2
        addq.l  #1,sv_inop
        rte

| TRAP #15: the operation is over.
h_done: tst.l   sv_inop
        beq     h_lost
        move.l  sv_op,%a2
        move.w  (%sp),O_OSR(%a2)
op_out: move.w  #1,O_DONE(%a2)
        move.l  %d0,O_OD0(%a2)
        move.l  %d1,O_OD1(%a2)
        move.l  %a0,O_OA0(%a2)
        move.l  %a1,O_OA1(%a2)
        clr.l   sv_inop
        move.l  sv_opsp,%sp
        lea     O_SIZE(%a2),%a2
        move.l  %a2,sv_op
        bra     sv_loop

| Every other vector but the interrupts.  Only A2 to A4 and D3 to D5 are used before the registers are noted.
h_any:  tst.l   sv_skip
        bne     h_skip
        tst.l   sv_inop
        beq     h_lost
        move.l  sv_op,%a2
        moveq   #0,%d3
        move.w  O_NEXC(%a2),%d3
        addq.w  #1,O_NEXC(%a2)
        move.w  6(%sp),%d4
        lsr.w   #8,%d4
        lsr.w   #4,%d4                  | the frame's format
        cmp.w   #4,%d3
        bcc.s   2f
        mulu.w  #20,%d3
        lea     O_EV(%a2,%d3.l),%a3
        move.w  (%sp),(%a3)+            | SR
        move.w  6(%sp),(%a3)+           | format and vector offset
        move.l  2(%sp),(%a3)+           | PC
        clr.l   (%a3)
        clr.l   4(%a3)
        clr.l   8(%a3)
        cmp.w   #2,%d4
        beq.s   1f
        cmp.w   #9,%d4
        bne.s   3f
1:      move.l  8(%sp),4(%a3)           | formats $2 and $9: the instruction's address
        bra.s   2f
3:      cmp.w   #10,%d4
        bcs.s   2f
        move.w  10(%sp),(%a3)           | formats $A and $B: special status word, stage C,
        move.w  12(%sp),2(%a3)
        move.l  16(%sp),4(%a3)          | fault address,
        move.l  24(%sp),8(%a3)          | data output buffer
2:      btst    #1,O_FLAGS(%a2)         | flag $0200: keep the first frame whole
        beq.s   5f
        move.w  O_FRN(%a2),%d5
        addq.w  #1,%d5
        cmp.w   O_NEXC(%a2),%d5
        bne.s   5f
        moveq   #0,%d5
        lea     fsize(%pc),%a4
        move.b  (%a4,%d4.w),%d5
        move.l  %d5,cap_fsize
        move.l  %sp,%a3
        lea     cap_frame,%a4
        lsr.w   #1,%d5
        subq.w  #1,%d5
4:      move.w  (%a3)+,(%a4)+
        dbra    %d5,4b
5:      move.w  6(%sp),%d5
        and.w   #0x0fff,%d5
        cmp.w   #0x024,%d5              | trace: noted; once is enough
        bne.s   6f
        and.w   #0x3fff,(%sp)
        rte
6:      cmp.w   #0x008,%d5              | bus error: by the operation's policy
        bne.s   h_abort
        addq.l  #1,sv_bes
        cmp.l   #MAXBE,sv_bes
        bhi.s   h_abort
        move.w  O_FLAGS(%a2),%d5
        lsr.w   #4,%d5
        and.w   #3,%d5
        beq.s   h_abort
        subq.w  #1,%d5
        beq.s   7f                      | 1: RTE as it is: the chip runs the cycle again
        subq.w  #1,%d5
        bne.s   h_compl
        move.l  O_POKE(%a2),%a3         | 2: repair one long word of the tables,
        move.l  O_POKEV(%a2),(%a3)
        btst    #3,O_FLAGS(%a2)         | (flag $0800: and leave the translation cache alone)
        bne.s   7f
        pflusha
7:      rte
h_abort: bra    op_out

fsize:  .byte   8, 8, 12, 8, 8, 8, 8, 8, 8, 20, 32, 92, 8, 8, 8, 8
        .balign 2

| 3: complete the cycle in software, the manual's 8.2.2, and leave whatever made it fault as it is.
h_compl: move.w 10(%sp),%d4
        btst    #8,%d4                  | DF: a data cycle
        beq.s   1f
        bclr    #8,%d4
        btst    #6,%d4                  | a write counts as done.  A read gets its value in the long frame's
        beq.s   1f                      | data input buffer: the operation's value, plus one for each fault before
        move.w  6(%sp),%d5
        and.w   #0xf000,%d5
        cmp.w   #0xb000,%d5
        bne.s   1f
        move.l  O_DIB(%a2),%d5
        add.l   sv_bes,%d5
        subq.l  #1,%d5
        move.l  %d5,44(%sp)
        btst    #4,O_FLAGS(%a2)         | flag $1000: another word into stage C's image; RC is left as it is
        beq.s   8f
        move.w  O_IMG(%a2),12(%sp)
8:      btst    #5,O_FLAGS(%a2)         | flag $2000: the same for stage B
        beq.s   1f
        move.w  O_IMG(%a2),14(%sp)
1:      move.l  2(%sp),%a3              | where stage B's word comes from: PC + 4 in a short frame,
        addq.l  #4,%a3
        move.w  6(%sp),%d5
        and.w   #0xf000,%d5
        cmp.w   #0xb000,%d5
        bne.s   2f
        move.l  36(%sp),%a3             | the stage B address in a long one
2:      add.l   O_POKEV(%a2),%a3        | (from the page's physical copy: logical address plus this)
        btst    #14,%d4                 | FB: stage B was needed and is not valid
        beq.s   3f
        move.w  (%a3),14(%sp)
        bclr    #12,%d4
        btst    #2,O_FLAGS(%a2)         | flag $0400: clear the fault bit too
        beq.s   3f
        bclr    #14,%d4
3:      btst    #15,%d4                 | FC: the same for stage C, one word before
        beq.s   4f
        move.w  -2(%a3),12(%sp)
        bclr    #13,%d4
        btst    #2,O_FLAGS(%a2)
        beq.s   4f
        bclr    #15,%d4
4:      move.w  %d4,10(%sp)
        rte

| An exception in one of our own instructions that is allowed to trap.
h_skip: move.l  sv_skip,%a3
        clr.l   sv_skip
        cmp.b   #0xa0,6(%sp)            | a frame without internal state (formats $0 to $9): leave through it
        bcc.s   1f
        move.l  %a3,2(%sp)
        rte
1:      move.l  sv_sp,%sp               | a bus fault frame: drop it
        jmp     (%a3)
| An exception where none can be: note it and give the whole list up.
h_lost: addq.l  #1,sv_lost
        move.w  6(%sp),sv_lostfv+2
        move.l  2(%sp),sv_lostpc

| The only way out.  The registers go back as they were found, each by itself so that one trap does not stop
| the others; with translation off first.
sv_end: move.l  sv_sp,%sp
        clr.l   sv_inop
        tst.l   sv_handsoff
        bne   1f
        tst.l   sv_mmu
        beq.s   1f
        try     pmove sv_tc,%tc
        try     pmove sv_tt0,%tt0
        try     pmove sv_tt1,%tt1
        try     pmove sv_crp,%crp
        try     pmove sv_srp,%srp
        try     pmove sv_psr,%psr
        try     pflusha
1:      clr.l   sv_skip
        move.l  sv_sfc,%d0
        movec   %d0,%sfc
        move.l  sv_dfc,%d0
        movec   %d0,%dfc
        move.l  sv_cacr,%d0
        or.w    #0x0808,%d0             | as it was, and emptied
        movec   %d0,%cacr
        move.l  sv_usp,%a0
        move.l  %a0,%usp
        move.l  sv_vbr,%a0
        movec   %a0,%vbr
        rte

        .data
        .balign 4
vectab: .rept   24                      | 0 to 23
        .long   h_any
        .endr
        .skip   32                      | 24 to 31: the system's, copied by sv_in
        .rept   15                      | 32 to 46
        .long   h_any
        .endr
        .long   h_done                  | 47: TRAP #15
        .rept   208                     | 48 to 255
        .long   h_any
        .endr
        .bss
        .balign 4
sv_vbr: .skip   4
sv_arg: .skip   4
sv_usp: .skip   4
sv_sp:  .skip   4
sv_opsp: .skip  4
sv_skip: .skip  4
sv_inop: .skip  4
sv_seen: .skip  4
sv_mmu: .skip   4
sv_handsoff: .skip 4
sv_lost: .skip  4
sv_lostfv: .skip 4
sv_lostpc: .skip 4
sv_op:  .skip   4
sv_left: .skip  4
sv_bes: .skip   4
sv_cacr: .skip  4
sv_sfc: .skip   4
sv_dfc: .skip   4
sv_tc:  .skip   4
sv_tt0: .skip   4
sv_tt1: .skip   4
sv_crp: .skip   8
sv_srp: .skip   8
sv_psr: .skip   4
cap_fsize: .skip 4
cap_frame: .skip 92
        .balign 4
slot:   .skip   64
