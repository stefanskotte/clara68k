| A small ROM for the interrupt that is taken just after interrupts were switched off (session Q1, 27 December
| 2026; docs/ADAPTER_SPEC.md section 6.1).  Written for this project.
|
| One trial: the bench is told to raise an interrupt request a given number of system clocks from now
| ($F00060, $F00062: a bit of INTREQ, or a CIA's timer flag).  The program, in fast RAM with warm caches, then
| comes to a write that disables the request (INTENA's master bit, or the CIA's mask), runs a few instructions,
| and enables it again.  The handler looks at the address it will return to:
|   - at or before the write's instruction, or behind the enabling write: the ordinary case.  It takes the
|     request away (INTREQ, or a read of the CIA's interrupt register) and counts it in `non`;
|   - behind the disabling write and not behind the enabling one: the interrupt of this test.  It counts it in
|     `noff`, notes how many words behind the write the program stands, and returns without touching the
|     request, as a handler does that finds its interrupt disabled.  If INTENA's master bit still reads as set
|     there, the write is behind the program but not yet in the chip: `bad`.
| A trial is right when the request was served exactly once with the interrupts on, at most once behind the
| disabling write, never with `bad`, and never further behind the write than the variant's limit (the table).
| The request's time is swept in steps of one system clock from before the write to after its acknowledge, at
| each of the twelve places of the write against 7M (behind a bus read: a rotate through X by 8
| to 19 places, one clock a place; then a sled of 0 to
| 3 register instructions) and for levels 1 to 6 (all six in variant 0, one each in the others).  The bench (tb_adapter irqoff=1) notes for every trial when the request reached the pins
| and the core, when the core decided, and when it acknowledged; its table is the measurement.
|
| The result goes to $F00004: 0, or the number of the first check that failed ($101: not served exactly once;
| $102: taken twice behind the write; $103: the master bit read as set behind the write; $104: taken further
| behind the write than the limit).
        .equ    CUSTOM, 0xDFF000
        .equ    INTENA, 0x09A
        .equ    INTREQ, 0x09C
        .equ    CIAA,   0xBFE001
        .equ    ICRA,   0xBFED01
        .equ    ICRB,   0xBFDD00
        .equ    BENCH,  0xF00000
        .equ    FAST,   0x08020000
        .equ    FDATA,  0x08040000
        .equ    CDATA,  0x00030000
        | the variables, from A2
        .equ    NOFF,   0
        .equ    NON,    1
        .equ    PCIX,   2
        .equ    BAD,    3
        .equ    KIND,   4               | 0: INTENA and INTREQ; 1: CIA-A; 2: CIA-B
        .equ    CLR,    6               | the word that takes the request away
        .equ    ENOFF,  8               | the enabling write's place, in bytes from the disabling one
        .equ    FAIL,   0x10
        .equ    VPTR,   0x20
        .equ    LVL,    0x24
        .equ    PAD,    0x26
        .equ    DIX,    0x28
        .equ    CNTV,   0x2C            | how many places the rotate in front of the sled goes
        .equ    PADN,   0x30            | how many stretches are tried
        .equ    SLE,    0x34            | the sled's entry of this trial
        .equ    NEST,   0x126           | the byte exec's Disable() counts in

        .text
rom:    .long   0x00040000
        .long   start
start:  move.w  #0x2700,%sr
        lea     CUSTOM,%a5
        move.b  #0x03,CIAA+0x200
        move.b  #0x02,CIAA
        lea     0x40000,%sp
        .ifdef  IDENT
        .include "adapter/rom/ident.s"
        .endif
        lea     link(%pc),%a0
        lea     FAST,%a1
        move.w  #(linkend-link)/4,%d0
1:      move.l  (%a0)+,(%a1)+
        dbra    %d0,1b
        jmp     FAST

        .balign 16
        | ================================ from here on: in fast RAM
link:   lea     FDATA,%a2
        lea     FDATA+0x8000,%sp        | the stack is in fast RAM: an exception's frame is no cycle on the Amiga's bus
        lea     BENCH,%a4
        lea     CUSTOM+INTENA,%a3
        lea     irq(%pc),%a0
        lea     0x64.w,%a1
        moveq   #5,%d0
1:      move.l  %a0,(%a1)+              | levels 1 to 6
        dbra    %d0,1b
        move.w  #0x7FFF,INTENA(%a5)
        move.w  #0x7FFF,INTREQ(%a5)
        move.b  #0x7F,ICRA
        move.b  #0x7F,ICRB
        tst.b   ICRA
        tst.b   ICRB
        move.b  #0x81,ICRA              | the timers' A flags may interrupt (the timers do not run: the bench sets the flag)
        move.b  #0x81,ICRB
        st      NEST(%a2)
        clr.w   FAIL(%a2)
        move.w  #48,PADN(%a2)           | 12 rotates times 4 sled entries, or (the bench's sel=1) the first entry only: a quarter
        tst.w   0x3A(%a4)
        beq.s   1f
        move.w  #12,PADN(%a2)
1:
        move.w  #0x4000,%d5
        moveq   #0,%d6
        moveq   #0,%d7
        move.w  #0xFFFF,INTENA(%a5)     | everything on
        move.w  #0x2000,%sr
        lea     vtab(%pc),%a0
nextv:  move.l  %a0,VPTR(%a2)
        tst.l   (%a0)
        bmi     done
        move.w  12(%a0),LVL(%a2)
lvll:   clr.w   PAD(%a2)
padl:   move.w  #-2,DIX(%a2)            | two trials without a request first: the caches and the predictor are warm
dl:     movea.l VPTR(%a2),%a0
        move.w  16(%a0),%d4
        move.w  LVL(%a2),%d3
        lsl.w   #8,%d3
        or.w    %d3,%d4
        moveq   #0,%d3
        move.w  PAD(%a2),%d3
        divu.w  #12,%d3                 | the remainder: how many places the rotate goes, less 8
        swap    %d3
        addq.w  #8,%d3
        move.w  %d3,CNTV(%a2)
        move.w  PAD(%a2),%d2            | the stretch's number in bits 7-1 of the description
        add.w   %d2,%d2
        or.w    %d2,%d4
        moveq   #0,%d1
        move.w  DIX(%a2),%d0
        bpl.s   1f
        addq.w  #1,%d4                  | bit 0 of the description: a warm-up
        moveq   #0,%d0
        bra.s   3f
1:      add.w   18(%a0),%d0
        lsl.w   #2,%d0                  | the bench counts in quarters of a clock
        move.w  20(%a0),%d1             | a CIA's flag ...
        bne.s   3f
        move.w  LVL(%a2),%d3            | ... or the bit of INTREQ for the level
        add.w   %d3,%d3
        move.w  wtab(%pc,%d3.w),%d1
3:      move.w  %d4,0x66(%a4)
        move.b  21(%a0),KIND(%a2)
        move.w  %d1,%d3
        andi.w  #0x7FFF,%d3
        move.w  %d3,CLR(%a2)
        move.l  8(%a0),ENOFF(%a2)
        lea     link(%pc),%a1
        movea.l %a1,%a6
        adda.l  4(%a0),%a6              | the disabling write's instruction
        adda.l  (%a0),%a1               | where the variant begins
        movea.l %a1,%a0
        moveq   #0,%d2
        move.w  PAD(%a2),%d2
        divu.w  #12,%d2                 | the quotient: how many of the sled's instructions run (0 to 3)
        neg.w   %d2
        add.w   #11,%d2
        add.w   %d2,%d2
        lea     sled(%pc),%a1
        adda.w  %d2,%a1
        move.l  %a1,SLE(%a2)            | where the sled is entered
        bsr     run1
        | the result, for the bench and for this program
        moveq   #0,%d4
        move.b  NOFF(%a2),%d4
        lsl.w   #4,%d4
        or.b    NON(%a2),%d4
        lsl.w   #8,%d4
        move.b  PCIX(%a2),%d4
        move.w  %d4,0x64(%a4)
        movea.l VPTR(%a2),%a0
        tst.w   DIX(%a2)
        bmi.s   5f
        move.w  #0x101,%d3
        cmpi.b  #1,NON(%a2)
        bne.s   4f
        move.w  #0x102,%d3
        cmpi.b  #1,NOFF(%a2)
        bhi.s   4f
        move.w  #0x103,%d3
        tst.b   BAD(%a2)
        bne.s   4f
        tst.b   NOFF(%a2)
        beq.s   5f
        move.w  #0x104,%d3
        moveq   #0,%d4
        move.b  PCIX(%a2),%d4
        cmp.w   22(%a0),%d4
        bls.s   5f
4:      tst.w   FAIL(%a2)
        bne.s   5f
        move.w  %d3,FAIL(%a2)
5:      addq.w  #1,DIX(%a2)
        move.w  DIX(%a2),%d0
        cmp.w   24(%a0),%d0
        blt     dl
        addq.w  #1,PAD(%a2)
        move.w  PADN(%a2),%d0
        cmp.w   PAD(%a2),%d0
        bgt     padl
        addq.w  #1,LVL(%a2)
        move.w  LVL(%a2),%d0
        cmp.w   14(%a0),%d0
        ble     lvll
        lea     28(%a0),%a0
        bra     nextv
done:   move.w  #0x7FFF,INTENA(%a5)
        move.w  FAIL(%a2),BENCH+4
1:      bra.s   1b

        | the bit of INTREQ that asks for each level: SOFT, PORTS, VERTB, AUD0, RBF, EXTER
wtab:   .word   0, 0x8004, 0x8008, 0x8020, 0x8080, 0x8800, 0xA000

        | ---- one trial.  D0 the request's time, D1 what it is (0: none), D2 the sled's entry, A0 the variant,
        | A6 the disabling write's instruction
        .balign 4
run1:   clr.l   (%a2)
        st      PCIX(%a2)
        move.w  %d1,0x62(%a4)
        move.w  %d0,0x60(%a4)           | the time counts from the end of this cycle
        tst.w   (%a4)                   | a bus read: the core waits for it, so nothing is pending behind it ...
        .rept   24
        addq.l  #1,%d3
        .endr
        moveq   #1,%d3
        move.w  CNTV(%a2),%d3           | ... and the write below comes at any of 7M's twelve clocks: a rotate
        movea.l SLE(%a2),%a1            | through X by 8 to 19 places, which takes one clock for each place
        roxl.l  %d3,%d3                 | (the core's microcode loop, docs/ARCH.md 3.6), then 0 to 3
        jmp     (%a1)                   | instructions of the sled.  The rotate is execution time alone, long
                                        | enough to outlast the read and the fetch beside it, and no cache
                                        | and no translation is in it: twelve counts are twelve clocks in a
                                        | row whatever the rest costs, four times over.  (Session Q1's
                                        | earlier stretches got their odd clocks from where the sled is
                                        | entered and from a multiply and a divide; what those add changed
                                        | with the speed of the translation, twice.)
sled:   .rept   11
        addq.l  #1,%d3
        .endr
        lea     back(%pc),%a1
        jmp     (%a0)
back:   tst.w   %d1
        beq.s   2f
        move.w  #20000,%d3              | until the request has been served with the interrupts on
1:      tst.b   NON(%a2)
        dbne    %d3,1b
        .rept   8
        nop
        .endr
2:      rts

        | ---- the variants: what stands around the disabling write
        | 0: exec's Disable() and Enable() as a program on an Amiga has them
        .balign 4
v0:
v0wr:   move.w  #0x4000,CUSTOM+INTENA
        addq.b  #1,NEST(%a2)
        .rept   6
        addq.l  #1,%d4
        .endr
        subq.b  #1,NEST(%a2)
        bge.s   1f
v0en:   move.w  #0xC000,CUSTOM+INTENA
1:      jmp     (%a1)
        | 1: the shortest write, and only register instructions behind it
        .balign 4
v1:
v1wr:   move.w  %d5,(%a3)
        .rept   8
        addq.l  #1,%d4
        .endr
v1en:   move.w  #0xC000,(%a3)
        jmp     (%a1)
        | 2: a read from the chips behind the write (the core waits for it)
        .balign 4
v2:
v2wr:   move.w  #0x4000,INTENA(%a5)
        move.w  0x01E(%a5),%d4
        .rept   4
        addq.l  #1,%d4
        .endr
v2en:   move.w  #0xC000,INTENA(%a5)
        jmp     (%a1)
        | 3: one instruction that writes INTENA, INTREQ (nothing cleared) and ADKCON (nothing cleared)
        .balign 4
v3:
v3wr:   movem.w %d5-%d7,(%a3)
        .rept   4
        addq.l  #1,%d4
        .endr
v3en:   move.w  #0xC000,(%a3)
        jmp     (%a1)
        | 4: a long instruction in front of the write and one behind it
        .balign 4
v4:     divu.w  %d5,%d4
v4wr:   move.w  #0x4000,INTENA(%a5)
        mulu.w  %d5,%d4
        .rept   4
        addq.l  #1,%d4
        .endr
v4en:   move.w  #0xC000,INTENA(%a5)
        jmp     (%a1)
        | 5 and 6: the request is a CIA's, and the write clears its bit in the CIA's mask
        .balign 4
v5:
v5wr:   move.b  #0x01,ICRA
        .rept   6
        addq.l  #1,%d4
        .endr
v5en:   move.b  #0x81,ICRA
        jmp     (%a1)
        .balign 4
v6:
v6wr:   move.b  #0x01,ICRB
        .rept   6
        addq.l  #1,%d4
        .endr
v6en:   move.b  #0x81,ICRB
        jmp     (%a1)
        | 7: Chip RAM writes, which wait in the adapter's queue, in front of the write
        .balign 4
v7:     move.w  %d6,CDATA
        move.w  %d6,CDATA+2
v7wr:   move.w  %d5,(%a3)
        .rept   8
        addq.l  #1,%d4
        .endr
v7en:   move.w  #0xC000,(%a3)
        jmp     (%a1)

        | ---- the handler of all six levels
        .balign 4
irq:    movem.l %d0-%d1,-(%sp)
        move.l  10(%sp),%d0             | where the program goes on
        sub.l   %a6,%d0
        ble.s   ion                     | the write's instruction has not run
        cmp.l   ENOFF(%a2),%d0
        bgt.s   ion                     | the enabling write has run
        addq.b  #1,NOFF(%a2)
        lsr.l   #1,%d0
        move.b  %d0,PCIX(%a2)
        tst.b   KIND(%a2)
        bne.s   iend
        move.w  0x01C(%a5),%d1          | INTENAR
        btst    #14,%d1
        beq.s   iend
        st      BAD(%a2)                | the write is behind the program and not in the chip
        move.w  CLR(%a2),INTREQ(%a5)
        bra.s   iend
ion:    addq.b  #1,NON(%a2)
        move.b  KIND(%a2),%d1
        bne.s   1f
        move.w  CLR(%a2),INTREQ(%a5)
        bra.s   iend
1:      subq.b  #1,%d1
        bne.s   2f
        tst.b   ICRA
        bra.s   iend
2:      tst.b   ICRB
iend:   movem.l (%sp)+,%d0-%d1
        rte

        | ---- the variants: where each begins, its disabling write, the enabling write's distance, the levels
        | (first, last), its number, the first request time in clocks, the kind, the limit, the number of
        | request times.  The limit is the furthest place, in words from the write's instruction, at which the
        | interrupt may still be taken (docs/ADAPTER_SPEC.md 6.1): behind the write's instruction; and behind
        | the instruction after it only where that one is a short register instruction (variants 1, 3, 5,
        | 6 and 7), not where it reads or writes memory (0, 2) or takes several clocks (4).
        .macro  VAR n, lo, hi, kind, lim, base, cnt
        .long   v\n-link, v\n\()wr-link, v\n\()en-v\n\()wr
        .word   \lo, \hi, \n<<12, \base, \kind, \lim, \cnt, 0
        .endm
        .balign 4
vtab:   VAR     0, 1, 6, 0, 4, 60, 200
        VAR     1, 3, 3, 0, 2, 60, 200
        VAR     2, 1, 1, 0, 3, 60, 200
        VAR     3, 5, 5, 0, 3, 60, 200
        VAR     4, 2, 2, 0, 3, 190, 200
        VAR     5, 2, 2, 1, 5, 60, 330
        VAR     6, 6, 6, 2, 5, 60, 330
        VAR     7, 4, 4, 0, 2, 60, 330
        .long   -1
        .balign 4
linkend:
        .long   0
