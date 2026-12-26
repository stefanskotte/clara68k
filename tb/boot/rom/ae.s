| ae.s -- a small ROM for tb/boot (session A7-guru): what the core puts on the stack for an address error, in
| the cases an operating system can meet.  Written from scratch for this project.
| Each case prints: its letter, the stack pointer's distance from where it was, and the first six words of the
| frame (SR, PC high, PC low, format word, ...).  The format word of an address error must be $A00C or $B00C.
|   A  JMP to an odd address               B  RTS to an odd address
|   C  TRAP #5 whose vector is odd         D  an interrupt (level 1, SOFT) whose vector is odd
|   E  RTE with an odd PC in its frame     F  JMP to an odd address with an interrupt pending (masked until then)
| then "END" and $B640 to $DFF1FE.  The stack is in fast RAM (the 16 MB at $08000000).
        .equ    SSP0, 0x08008000
        .text
        .long   SSP0
        .long   start
start:  move.w  #0x2700,%sr
        move.b  #3,0xBFE201
        move.b  #2,0xBFE001
        lea     0xDFF000,%a5
        move.w  #0x7FFF,0x9A(%a5)
        move.w  #0x7FFF,0x9C(%a5)
        lea     other(%pc),%a0          | every vector: "other"
        lea     8.w,%a1
        moveq   #61,%d0
1:      move.l  %a0,(%a1)+
        dbra    %d0,1b
        lea     aeh(%pc),%a0
        move.l  %a0,0x0C.w
        lea     0x08010000,%a4          | filler for the stack: a pattern, so that words not written show
        lea     SSP0-0x200,%a0
        move.w  #0xFF,%d0
2:      move.w  #0x5A5A,(%a0)+
        dbra    %d0,2b
        | A
        moveq   #'A',%d6
        lea     1f(%pc),%a6
        jmp     0x08020001
1:      | B
        moveq   #'B',%d6
        lea     1f(%pc),%a6
        pea     0x08020001
        rts
1:      nop
        | C
        moveq   #'C',%d6
        lea     1f(%pc),%a6
        move.l  #0x08020001,0x94.w
        trap    #5
1:      | D
        moveq   #'D',%d6
        lea     1f(%pc),%a6
        move.l  #0x08020001,0x64.w
        move.w  #0xC004,0x9A(%a5)
        move.w  #0x8004,0x9C(%a5)
        move.w  #0x2000,%sr
        nop
        nop
        nop
        nop
1:      move.w  #0x2700,%sr
        move.w  #0x7FFF,0x9A(%a5)
        move.w  #0x7FFF,0x9C(%a5)
        | E
        moveq   #'E',%d6
        lea     1f(%pc),%a6
        clr.w   -(%sp)
        pea     0x08020001
        move.w  #0x2700,-(%sp)
        rte
1:      | F
        moveq   #'F',%d6
        lea     1f(%pc),%a6
        lea     irq1(%pc),%a0
        move.l  %a0,0x64.w
        move.w  #0xC004,0x9A(%a5)
        move.w  #0x8004,0x9C(%a5)
        lea     0x08020001,%a0
        moveq   #20,%d0
3:      dbra    %d0,3b
        move.w  #0x2000,%sr             | the interrupt is let in ...
        jmp     (%a0)                   | ... at the jump
1:      move.w  #0x2700,%sr
        move.w  #0x7FFF,0x9A(%a5)
        lea     s_end(%pc),%a0
        bsr     puts
        move.w  #0xB640,0x1FE(%a5)
9:      bra.s   9b
irq1:   move.w  #0x0004,0xDFF09C
        moveq   #'i',%d2
        bsr     putc
        move.w  6(%sp),%d0
        bsr     hex4
        move.w  2(%sp),%d0
        bsr     hex4
        move.w  4(%sp),%d0
        bsr     hex4
        rte
| the address error's handler: print, put the stack back, go on at A6
aeh:    move.w  #0x2700,%sr
        lea     0xDFF000,%a5
        move.l  %sp,%a3
        move.b  %d6,%d2
        bsr     putc
        move.l  #SSP0,%d0
        sub.l   %a3,%d0
        bsr     hex4
        moveq   #5,%d3
1:      move.w  (%a3)+,%d0
        bsr     hex4
        dbra    %d3,1b
        moveq   #10,%d2
        bsr     putc
        lea     SSP0,%sp
        jmp     (%a6)
other:  move.w  #0x2700,%sr
        lea     0xDFF000,%a5
        moveq   #'?',%d2
        bsr     putc
        move.w  6(%sp),%d0
        bsr     hex4
        moveq   #10,%d2
        bsr     putc
        move.w  #0xB64F,0x1FE(%a5)
9:      bra.s   9b
hex4:   moveq   #32,%d2
        bsr     putc
        moveq   #3,%d1
1:      rol.w   #4,%d0
        move.w  %d0,%d2
        andi.w  #15,%d2
        move.b  hex(%pc,%d2.w),%d2
        bsr     putc
        dbra    %d1,1b
        rts
puts:   move.b  (%a0)+,%d2
        beq.s   1f
        bsr     putc
        bra.s   puts
1:      rts
putc:   andi.w  #0xFF,%d2
        ori.w   #0x100,%d2
        move.w  %d2,0x30(%a5)
        rts
s_end:  .asciz  "END\n"
hex:    .ascii  "0123456789ABCDEF"
        .org    0x7FFF0
        .word   0x18, 0x19, 0x1A, 0x1B, 0x1C, 0x1D, 0x1E, 0x1F
