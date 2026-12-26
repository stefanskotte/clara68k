| Directed test of an address error in the clock of a wrong guess's flush (question O-205, docs/ARCH.md 26.8).
| A JMP (A0) is taken a few times to the same even target, so that the jump memory remembers it; then A0 is
| made odd.  The guess is wrong and the target is odd: the queue's flush and the address error fall in one
| clock.  The processor must write the frame of vector 3 on the supervisor stack and read the vector.  Before
| the repair the 68020 build made neither the frame's writes nor the vector's read.
| Run for both word positions of the JMP in its long word, and with JSR (whose return address is not pushed).
| The expected log is written by hand (aej.exp); it holds no addresses and no format nibble, so that it is the
| same for the 68020 and the 68030:
|   4D0000nn         case nn begins
|   F0000003         the handler of vector 3 was entered
|   ssss vvvv        SR in the handler; the frame's vector offset (the format word without its top nibble)
|   0000 000w        w = 1: the frame's first long word was written (the stack held 5A5A5A5A there)
|   dddd dddd        the stack pointer in the handler minus the stack pointer before the fault, plus the
|                    frame's length by its format: 0 if the frame is the stack's

        .equ    LOGA,   0x08020000

        .macro  MARK n
        move.l  #0x4D000000+\n,(%a6)+
        .endm
        | fill what a frame will be written over, and remember the stack pointer
        .macro  PREP
        move.l  %sp,%a3
        lea     -0x80(%sp),%a1
        moveq   #31,%d0
1:      move.l  #0x5A5A5A5A,(%a1)+
        dbra    %d0,1b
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
        move.l  #h_ae,3*4(%a0)
        movec   %a0,%vbr

        | ---- case 1: JMP (A0) at the first word of a long word
        MARK    1
        PREP
        lea     c1x(%pc),%a5
        moveq   #3,%d5
        lea     c1e(%pc),%a0
        .balign 4
c1j:    jmp     (%a0)
c1e:    subq.l  #1,%d5
        bne.s   c1j
        lea     c1e+1(%pc),%a0
        bra.s   c1j
c1x:
        | ---- case 2: JMP (A0) at the second word of a long word
        MARK    2
        PREP
        lea     c2x(%pc),%a5
        moveq   #3,%d5
        lea     c2e(%pc),%a0
        .balign 4
        nop
c2j:    jmp     (%a0)
c2e:    subq.l  #1,%d5
        bne.s   c2j
        lea     c2e+1(%pc),%a0
        bra.s   c2j
c2x:
        | ---- case 3: more rounds, so that the entry is surely remembered, and a longer way back
        MARK    3
        PREP
        lea     c3x(%pc),%a5
        moveq   #9,%d5
        lea     c3e(%pc),%a0
        .balign 4
c3j:    jmp     (%a0)
        nop
        nop
c3e:    subq.l  #1,%d5
        bne.s   c3j
        lea     c3e+1(%pc),%a0
        bra.s   c3j
c3x:
        | ---- case 4: JSR (A0): no return address is pushed for the odd target
        MARK    4
        PREP
        lea     c4x(%pc),%a5
        moveq   #3,%d5
        lea     c4e(%pc),%a0
        .balign 4
c4j:    jsr     (%a0)
c4e:    addq.l  #4,%sp
        subq.l  #1,%d5
        bne.s   c4j
        lea     c4e+1(%pc),%a0
        bra.s   c4j
c4x:
        | ---- case 5: no jump memory in play: the first JMP goes to the odd address (the plain case)
        MARK    5
        PREP
        lea     c5x(%pc),%a5
        lea     c5x+1(%pc),%a0
        jmp     (%a0)
c5x:
        MARK    0x99
        move.l  savesp,%sp
        move.l  %a6,%d0
        sub.l   #LOGA,%d0
        movem.l (%sp)+,%d2-%d7/%a2-%a6
        rts

h_ae:   move.w  %sr,%d7
        move.l  #0xF0000003,(%a6)+
        move.w  %d7,(%a6)+
        move.w  6(%sp),%d0
        move.w  %d0,%d1
        andi.w  #0x0FFF,%d0
        move.w  %d0,(%a6)+
        | written?  (the frame's first long word, SR and the high word of the PC; the 68020 build does not write
        | every internal word of its long frame, so a word further up proves nothing)
        moveq   #0,%d2
        cmpi.l  #0x5A5A5A5A,(%sp)
        beq.s   1f
        moveq   #1,%d2
1:      move.l  %d2,(%a6)+
        | the frame's length by its format: A: 32 bytes, B: 92 bytes, 2: 12 bytes, 0: 8 bytes
        lsr.w   #8,%d1
        lsr.w   #4,%d1
        moveq   #8,%d3
        cmpi.w  #0x2,%d1
        bne.s   2f
        moveq   #12,%d3
2:      cmpi.w  #0xA,%d1
        bne.s   3f
        moveq   #32,%d3
3:      cmpi.w  #0xB,%d1
        bne.s   4f
        moveq   #92,%d3
4:      move.l  %sp,%d0
        sub.l   %a3,%d0
        add.l   %d3,%d0
        move.l  %d0,(%a6)+
        move.l  %a3,%sp
        jmp     (%a5)

unexp:  move.l  #0xBAD00000,(%a6)+
        move.w  6(%sp),(%a6)+
        clr.w   (%a6)+
        move.l  savesp,%sp
        move.l  %a6,%d0
        sub.l   #LOGA,%d0
        movem.l (%sp)+,%d2-%d7/%a2-%a6
        rts

        .data
savesp: .long   0
vtab:   .space  1024
