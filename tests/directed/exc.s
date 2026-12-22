| Directed test of exceptions, interrupts, trace, STOP and RESET (S4b).
| The same binary runs on the Musashi oracle (tools/oracle/musashi_prog)
| and on the core (tb/tb_core -x); both print the log this program
| writes at $08020000, and the two logs must be equal.
|
| Every handler logs a tag, its own SR, and the stacked SR, PC and
| format word (plus the fourth long word of a format $2 frame).
| Interrupt levels are raised only while the mask blocks them, or by
| the "raise when stopped" device, so the boundary at which each
| interrupt is taken does not depend on timing.
|
| Cases where Musashi departs from the manual are not here: see exc2.s.

        .equ    IRQ,    0x08000300
        .equ    IMODE,  0x08000301
        .equ    IVEC,   0x08000302
        .equ    ONSTOP, 0x08000303
        .equ    LOGA,   0x08020000
        .equ    MSTACK, 0x08028000
        .equ    USTACK, 0x0802C000

        .macro  MARK n
        move.l  #0x4D000000+\n,(%a6)+
        .endm
        .macro  FRAME tag
        move.w  %sr,%d7
        move.l  #0xF0000000+\tag,(%a6)+
        move.w  %d7,(%a6)+
        move.w  (%sp),(%a6)+
        move.l  2(%sp),(%a6)+
        move.w  6(%sp),(%a6)+
        clr.w   (%a6)+
        .endm
        | push a format $0 frame and return through it: SR and PC are loaded together
        .macro  GOSR sr, target
        clr.w   -(%sp)
        pea     \target
        move.w  #\sr,-(%sp)
        rte
        .endm

        .text
        .globl  run
run:    movem.l %d2-%d7/%a2-%a6,-(%sp)
        move.l  %sp,savesp
        lea     LOGA,%a6
        move.w  #0x2700,%sr
        lea     vtab,%a0
        move.w  #255,%d0
        lea     unexp,%a1
1:      move.l  %a1,(%a0)+
        dbra    %d0,1b
        lea     vtab,%a0
        move.l  #h_ill,4*4(%a0)
        move.l  #h_div,5*4(%a0)
        move.l  #h_chk,6*4(%a0)
        move.l  #h_trapv,7*4(%a0)
        move.l  #h_priv,8*4(%a0)
        move.l  #h_trace,9*4(%a0)
        move.l  #h_linea,10*4(%a0)
        move.l  #h_linef,11*4(%a0)
        move.l  #h_spur,24*4(%a0)
        move.l  #h_av1,25*4(%a0)
        move.l  #h_av2,26*4(%a0)
        move.l  #h_av3,27*4(%a0)
        move.l  #h_av4,28*4(%a0)
        move.l  #h_av5,29*4(%a0)
        move.l  #h_av6,30*4(%a0)
        move.l  #h_nmi,31*4(%a0)
        move.l  #h_trap0,32*4(%a0)
        move.l  #h_trap3,35*4(%a0)
        move.l  #h_v40,0x40*4(%a0)
        movec   %a0,%vbr
        lea     MSTACK,%a0
        movec   %a0,%msp
        lea     USTACK,%a0
        move.l  %a0,%usp
        clr.b   IMODE

| ---- 1: TRAP from supervisor state
        MARK    1
        trap    #3
        MARK    2

| ---- 2: autovectored interrupts, levels 1 to 6, taken when MOVE to SR lowers the mask
        moveq   #1,%d5
t2l:    move.b  %d5,IRQ
        nop
        nop
        move.w  #0x2000,%sr
t2r:    nop
        move.w  #0x2700,%sr
        move.l  %d5,(%a6)+
        addq.l  #1,%d5
        cmp.l   #7,%d5
        bne     t2l

| ---- 3: a level equal to the mask is not taken; one above it is
        MARK    3
        move.b  #3,IRQ
        nop
        move.w  #0x2300,%sr
        nop
        nop
        nop
        nop
        MARK    4
        move.w  #0x2200,%sr
        nop
        move.w  #0x2700,%sr

| ---- 4: a vector number from the device; the mask lowered by ANDI to SR
        MARK    5
        move.b  #1,IMODE
        move.b  #0x40,IVEC
        move.b  #2,IRQ
        nop
        and.w   #0xF8FF,%sr
        nop
        move.w  #0x2700,%sr

| ---- 5: bus error on the acknowledge (spurious interrupt); the mask lowered by RTE
        MARK    6
        move.b  #2,IMODE
        move.b  #5,IRQ
        nop
        GOSR    0x2000, t5c
t5c:    nop
        move.w  #0x2700,%sr
        clr.b   IMODE

| ---- 6: STOP that lowers the mask with an interrupt already pending
        MARK    7
        move.b  #4,IRQ
        nop
        stop    #0x2000
        MARK    8
        move.w  #0x2700,%sr

| ---- 7: STOP, then an interrupt arrives; level 7 is taken whatever the mask,
|         once per change to level 7
        MARK    9
        move.b  #5,ONSTOP
        stop    #0x2200
        MARK    10
        move.w  #0x2700,%sr
        move.b  #7,ONSTOP
        stop    #0x2700
        MARK    11              | level 7 is still requested: no second interrupt
        nop
        nop
        nop
        nop
        clr.b   IRQ
        nop
        nop
        move.b  #7,ONSTOP
        stop    #0x2700
        MARK    12
        clr.b   IRQ
        nop
        nop

| ---- 8: interrupt with M = 1: frame on the master stack, throwaway frame on the interrupt stack
        MARK    13
        move.b  #2,IRQ
        nop
        move.w  #0x3000,%sr
        nop
        move.w  %sr,%d0
        move.l  %d0,(%a6)+
        move.w  #0x2700,%sr
        movec   %msp,%d0
        move.l  %d0,(%a6)+

| ---- 9: trace of every instruction (T1); a trap under trace is in exc2.s
        MARK    14
        GOSR    0xA700, t9a
t9a:    moveq   #1,%d0
        add.l   %d0,%d0
        bra.s   t9b
        nop
t9b:    trapv                   | V clear: no trap
        lea     t9c,%a0
        jmp     (%a0)
t9c:    move.w  #0x2700,%sr
        MARK    15

| ---- 10: trace on change of flow (T0)
        MARK    16
        GOSR    0x6700, t10a
t10a:   moveq   #2,%d0
        bra.s   t10b
        nop
t10b:   tst.l   %d0
        beq.s   t10x            | not taken
        bne.s   t10c            | taken
        nop
t10c:   bsr.w   t10s
        jsr     t10s
        lea     t10d,%a0
        jmp     (%a0)
t10d:   add.l   %d0,%d0
        move.w  #0x2700,%sr
t10x:   MARK    17

| ---- 11: an interrupt pending when RTE sets T1: the interrupt comes before the first traced instruction
        MARK    18
        move.b  #3,IRQ
        nop
        GOSR    0xA000, t11a
t11a:   moveq   #1,%d0
        move.w  #0x2700,%sr

| ---- 12: user state: privilege violations, illegal, line A, line F, BKPT, CHK, zero divide, TRAPV, TRAPcc
        MARK    19
        GOSR    0x0000, t12a
t12a:   move.w  #0x2700,%sr     | privileged
        stop    #0x2700         | privileged
        movec   %vbr,%d0        | privileged
        moves.b %d0,(%a0)       | privileged
        .word   0x4AFC          | ILLEGAL
        .word   0xA123
        .ifdef  CPU030
        .word   0xFFA3          | (the core as a 68030: coprocessor number 0 is its MMU and privileged, see tb/mmu_rx; Musashi takes line F for this word)
        .else
        .word   0xF023          | (not a cpSAVE or cpRESTORE word: those are privileged, see docs/SPEC.md D-2)
        .endif
        bkpt    #3
        moveq   #5,%d0
        moveq   #-1,%d1
        chk.w   %d0,%d1         | below 0
        moveq   #9,%d1
        chk.w   %d0,%d1         | above the bound
        moveq   #3,%d1
        chk.w   %d0,%d1         | inside
        moveq   #0,%d2
        moveq   #7,%d3
        divu.w  %d2,%d3
        move.l  #0x7FFFFFFF,%d0
        addq.l  #1,%d0
        trapv                   | V set
        tst.l   %d0
        trapv                   | V clear
        moveq   #0,%d0
        trapeq
        trapne
        trapeq.w #0x1234
        trapne.l #0x12345678
        trapeq.l #0x12345678
        trap    #0              | the handler returns in supervisor state
        MARK    20
        move.w  #0x2700,%sr

| (RTE with a bad frame format is in exc2.s: Musashi stacks another PC than the manual gives)

| ---- 14: RESET, and the control registers
        reset
        MARK    23
        moveq   #5,%d0
        movec   %d0,%sfc
        moveq   #6,%d0
        movec   %d0,%dfc
        movec   %sfc,%d1
        move.l  %d1,(%a6)+
        movec   %dfc,%d1
        move.l  %d1,(%a6)+
        move.l  #0x89ABCDEF,%d0
        movec   %d0,%caar
        movec   %caar,%d1
        move.l  %d1,(%a6)+
        movec   %vbr,%d1
        move.l  %d1,(%a6)+
        movec   %usp,%d1
        move.l  %d1,(%a6)+
        movec   %isp,%d1
        sub.l   %sp,%d1
        move.l  %d1,(%a6)+
        MARK    24

finish: move.w  #0x2700,%sr
        clr.b   IRQ
        sub.l   %a0,%a0
        movec   %a0,%vbr
        move.l  savesp,%sp
        move.l  %a6,%d0
        sub.l   #LOGA,%d0
        movem.l (%sp)+,%d2-%d7/%a2-%a6
        rts

t10s:   rts

| ---- handlers
unexp:  FRAME   0xBAD
        bra     finish
h_trap3: FRAME  0x23
        rte
        .macro  AV n
h_av\n: FRAME   0x100+\n
        clr.b   IRQ
        movec   %msp,%a0
        move.l  %a0,(%a6)+
        move.l  (%a0),(%a6)+
        move.l  4(%a0),(%a6)+
        rte
        .endm
        AV      1
        AV      2
        AV      3
        AV      4
        AV      5
        AV      6
h_nmi:  FRAME   0x107           | the request is left asserted
        rte
h_spur: FRAME   0x18
        clr.b   IRQ
        rte
h_v40:  FRAME   0x40
        clr.b   IRQ
        rte
h_trace: FRAME  9
        move.l  8(%sp),(%a6)+
        rte
h_priv: FRAME   8
        addq.l  #4,2(%sp)
        rte
h_ill:  FRAME   4
        addq.l  #2,2(%sp)
        rte
h_linea: FRAME  10
        addq.l  #2,2(%sp)
        rte
h_linef: FRAME  11
        addq.l  #2,2(%sp)
        rte
h_chk:  and.w   #0xFFF8,(%sp)   | Z, V and C are undefined after CHK
        FRAME   6
        move.l  8(%sp),(%a6)+
        rte
h_div:  and.w   #0xFFF1,(%sp)   | N, Z and V are undefined after a divide by zero
        FRAME   5
        move.l  8(%sp),(%a6)+
        rte
h_trapv: FRAME  7
        move.l  8(%sp),(%a6)+
        rte
h_trap0: FRAME  0x20
        move.l  %usp,%a0
        move.l  %a0,(%a6)+
        or.w    #0x2000,(%sp)
        rte

        .data
savesp: .long   0
vtab:   .space  1024
