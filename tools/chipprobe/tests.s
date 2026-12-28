| tools/chipprobe/tests.s: small drawing loops into Chip RAM that time themselves with the beam counter
| (session R1, 28 December 2026).  Written from scratch for this project.  68000 code, position independent.
|
| The same file runs in two places: in the simulation (rom.s, on the whole design with the bench's chip bus,
| tb/boot's agnus=1) and on a real Amiga (start.s and main.c, the program `chipprobe`), so that the bench's
| numbers and a board's can be set side by side.
|
|   cp_run:  A0 = 64 KB of Chip RAM (an even address), A1 = the results: CP_MODES * CP_TESTS pairs of long words.
|            Interrupts must be off, and the caller has taken the display away from the system.
|            For each display (no bitplane DMA; 4, 5 and 6 bitplanes of 320 pixels, lines $2C to $12B) and each
|            test: waits for line $40, reads the beam registers as one long word ($DFF004), runs the test, reads
|            them again.  The two long words are the result.  From a long word: line = bits 16 to 8, colour clock
|            = bits 7 to 0; a line is 227 colour clocks (PAL), a colour clock two clocks of 7M (0.28 us).
|            The second read is a read of a chip register: it waits until every write before it is on the bus.
|   cp_names: CP_TESTS names of 8 letters;  cp_ops: CP_TESTS words, the operations a test makes.
|   cp_off:  the display is switched off again (bitplane and copper DMA).
|
| The buffer: six bitplanes of 40 bytes by 256 lines from its start, a copy of one test's code at 61440, and
| the copper list at 63488.
        .text
        .globl  cp_run, cp_names, cp_ops, cp_off
        .equ    CP_TESTS, 18
        .equ    CP_MODES, 4
        .equ    PLANE, 10240
        .equ    CODE, 61440
        .equ    COP, 63488

cp_run: movem.l %d2-%d7/%a2-%a6,-(%sp)
        lea     0xDFF000,%a6
        movea.l %a0,%a5                 | the buffer
        movea.l %a1,%a4                 | the results
        | a copy of the word fill in Chip RAM (test "chipcode")
        lea     t_wfill(%pc),%a0
        movea.l %a5,%a1
        adda.l  #CODE,%a1
        moveq   #(t_wfill_end-t_wfill)/2-1,%d0
1:      move.w  (%a0)+,(%a1)+
        dbra    %d0,1b
        lea     modes(%pc),%a3
        moveq   #CP_MODES-1,%d5
2:      move.w  (%a3)+,%d0
        bsr.w   setdisp
        lea     tests(%pc),%a2
        moveq   #CP_TESTS-1,%d4
3:      move.w  (%a2)+,%d0
        lea     tests(%pc),%a1
        adda.w  %d0,%a1
        movem.l %d4-%d5/%a2-%a6,-(%sp)
        movea.l %a5,%a0
        move.l  #0x5A5AA5A5,%d0
4:      move.w  6(%a6),%d1              | wait for the line before, then for line $40
        lsr.w   #8,%d1
        cmpi.b  #0x3F,%d1
        bne.s   4b
5:      move.w  6(%a6),%d1
        lsr.w   #8,%d1
        cmpi.b  #0x40,%d1
        bne.s   5b
        move.l  4(%a6),-(%sp)           | the beam: the test begins
        jsr     (%a1)
        lea     0xDFF000,%a6
        move.l  4(%a6),%d1              | the beam: every write of the test has been made
        move.l  (%sp)+,%d0
        movem.l (%sp)+,%d4-%d5/%a2-%a6
        move.l  %d0,(%a4)+
        move.l  %d1,(%a4)+
        dbra    %d4,3b
        dbra    %d5,2b
        bsr.s   cp_off
        movem.l (%sp)+,%d2-%d7/%a2-%a6
        rts

cp_off: move.w  #0x0180,0xDFF096        | bitplane and copper DMA off
        move.w  #0x0200,0xDFF100
        rts

| the display: D0 = bitplanes (0: none).  A5 = the buffer, A6 = the chips.
setdisp: move.w #0x01A0,0x96(%a6)       | bitplanes, copper and sprites off
        movea.l %a5,%a0
        adda.l  #COP,%a0
        move.l  %a0,0x80(%a6)
        move.l  %a5,%d1
        move.w  #0x00E0,%d2
        moveq   #5,%d3
1:      move.w  %d2,(%a0)+              | BPLxPTH, BPLxPTL
        swap    %d1
        move.w  %d1,(%a0)+
        addq.w  #2,%d2
        move.w  %d2,(%a0)+
        swap    %d1
        move.w  %d1,(%a0)+
        addq.w  #2,%d2
        addi.l  #PLANE,%d1
        dbra    %d3,1b
        move.l  #0xFFFFFFFE,(%a0)+      | the end of the list
        move.w  #0x2C81,0x8E(%a6)       | DIWSTRT, DIWSTOP, DDFSTRT, DDFSTOP: 320 by 256, the standard place
        move.w  #0x2CC1,0x90(%a6)
        move.w  #0x0038,0x92(%a6)
        move.w  #0x00D0,0x94(%a6)
        moveq   #0,%d1
        move.w  %d1,0x102(%a6)
        move.w  %d1,0x104(%a6)
        move.w  %d1,0x108(%a6)
        move.w  %d1,0x10A(%a6)
        move.w  %d1,0x180(%a6)          | colours: black, and a grey for every other one
        lea     0x182(%a6),%a0
        moveq   #30,%d3
        move.w  #0x0111,%d1
2:      move.w  %d1,(%a0)+
        addi.w  #0x0111,%d1
        andi.w  #0x0FFF,%d1
        dbra    %d3,2b
        move.w  %d0,%d1
        ror.w   #4,%d1
        ori.w   #0x0200,%d1
        move.w  %d1,0x100(%a6)          | BPLCON0
        move.w  %d0,0x88(%a6)           | COPJMP1
        tst.w   %d0
        beq.s   3f
        move.w  #0x8380,0x96(%a6)       | DMA: bitplanes and copper
        rts
3:      move.w  #0x8200,0x96(%a6)
        rts

modes:  .word   0, 4, 5, 6

tests:  .word   t_empty-tests, t_wfill-tests, t_lfill-tests, t_lclr-tests, t_movem-tests, t_lodd-tests
        .word   t_span-tests, t_spanl-tests, t_pix-tests, t_line-tests, t_copyw-tests, t_copyl-tests, t_rdl-tests
        .word   t_poll-tests, t_regw-tests, t_irqw-tests, t_cmix-tests, t_ccode-tests
cp_ops: .word   1, 2000, 1000, 1000, 1200, 1000
        .word   250, 250, 1000, 1000, 1000, 500, 1000
        .word   500, 500, 200, 500, 2000
cp_names:
        .ascii  "empty   wfill   lfill   lclr    movem   lodd    "
        .ascii  "span    spanl   pixel   line    copyw   copyl   readl   "
        .ascii  "poll    regw    irqw    cmix    chipcode"

| ---- the tests.  A0 = the buffer, D0 = a pattern, A6 = the chips.  Everything else is free.

t_empty: rts

| 2000 words
t_wfill: move.w #1999,%d1
1:      move.w  %d0,(%a0)+
        dbra    %d1,1b
        rts
t_wfill_end:

| 1000 long words
t_lfill: move.w #999,%d1
1:      move.l  %d0,(%a0)+
        dbra    %d1,1b
        rts

| 1000 long words cleared
t_lclr: move.w  #999,%d1
1:      clr.l   (%a0)+
        dbra    %d1,1b
        rts

| 100 times 12 long words with MOVEM
t_movem: moveq  #99,%d1
        movea.l %d0,%a1
        movea.l %d0,%a2
        movea.l %d0,%a3
        movea.l %d0,%a4
        move.l  %d0,%d2
        move.l  %d0,%d3
        move.l  %d0,%d4
        move.l  %d0,%d5
        move.l  %d0,%d6
        move.l  %d0,%d7
1:      movem.l %d0/%d2-%d7/%a1-%a4,(%a0)
        move.l  %d0,44(%a0)
        lea     48(%a0),%a0
        dbra    %d1,1b
        rts

| 1000 long words at addresses that are 2 more than a multiple of 4
t_lodd: addq.l  #2,%a0
        move.w  #999,%d1
1:      move.l  %d0,(%a0)+
        dbra    %d1,1b
        rts

| 50 lines of a span in 5 bitplanes: the first and the last word through a mask (read and write), 8 whole words
| between them; the edges move a little from line to line, as a polygon's do
t_span: moveq   #49,%d7
        move.l  #0x00300000,%d4         | the left edge, 16.16
        move.l  #0x00010000,%d5         | its step
1:      move.l  %d4,%d2
        swap    %d2
        andi.w  #15,%d2
        moveq   #-1,%d3
        lsr.w   %d2,%d3                 | the left mask
        move.w  %d3,%d2
        not.w   %d2                     | the right mask
        movea.l %a0,%a1
        moveq   #4,%d6
2:      or.w    %d3,(%a1)+
        moveq   #7,%d1
3:      move.w  %d0,(%a1)+
        dbra    %d1,3b
        or.w    %d2,(%a1)+
        lea     PLANE-20(%a1),%a1
        dbra    %d6,2b
        add.l   %d5,%d4
        lea     40(%a0),%a0
        dbra    %d7,1b
        rts

| the same span, the whole part written as long words (4)
t_spanl: moveq  #49,%d7
        move.l  #0x00300000,%d4
        move.l  #0x00010000,%d5
1:      move.l  %d4,%d2
        swap    %d2
        andi.w  #15,%d2
        moveq   #-1,%d3
        lsr.w   %d2,%d3
        move.w  %d3,%d2
        not.w   %d2
        movea.l %a0,%a1
        moveq   #4,%d6
2:      or.w    %d3,(%a1)+
        move.l  %d0,(%a1)+
        move.l  %d0,(%a1)+
        move.l  %d0,(%a1)+
        move.l  %d0,(%a1)+
        and.w   %d2,(%a1)+
        lea     PLANE-20(%a1),%a1
        dbra    %d6,2b
        add.l   %d5,%d4
        lea     40(%a0),%a0
        dbra    %d7,1b
        rts

| 1000 single pixels
t_pix:  move.w  #999,%d7
        moveq   #0,%d3
1:      move.w  %d3,%d2
        lsr.w   #3,%d2
        move.w  %d3,%d1
        not.w   %d1
        bset    %d1,(%a0,%d2.w)
        addi.w  #37,%d3
        dbra    %d7,1b
        rts

| a line of 1000 pixels, three across for one down
t_line: move.w  #999,%d7
        moveq   #7,%d1
        moveq   #0,%d2
1:      bset    %d1,(%a0)
        subq.w  #1,%d1
        bpl.s   2f
        moveq   #7,%d1
        addq.l  #1,%a0
2:      addi.w  #0x5555,%d2
        bcc.s   3f
        lea     40(%a0),%a0
3:      dbra    %d7,1b
        rts

| 1000 words copied inside Chip RAM
t_copyw: lea    PLANE(%a0),%a1
        move.w  #999,%d1
1:      move.w  (%a0)+,(%a1)+
        dbra    %d1,1b
        rts

| 500 long words copied inside Chip RAM
t_copyl: lea    PLANE(%a0),%a1
        move.w  #499,%d1
1:      move.l  (%a0)+,(%a1)+
        dbra    %d1,1b
        rts

| 1000 long words read
t_rdl:  move.w  #999,%d1
1:      add.l   (%a0)+,%d0
        dbra    %d1,1b
        rts

| 500 words, each followed by a look at the blitter's busy bit
t_poll: move.w  #499,%d1
1:      move.w  %d0,(%a0)+
2:      btst    #6,2(%a6)
        bne.s   2b
        dbra    %d1,1b
        rts

| 500 words, each followed by a write of a colour register
t_regw: move.w  #499,%d1
1:      move.w  %d0,(%a0)+
        move.w  %d1,0x180(%a6)
        dbra    %d1,1b
        clr.w   0x180(%a6)
        rts

| 200 words, each followed by a write of the interrupt request register (the blitter's bit cleared)
t_irqw: move.w  #199,%d1
1:      move.w  %d0,(%a0)+
        move.w  #0x0040,0x9C(%a6)
        dbra    %d1,1b
        rts

| 500 words with arithmetic between them
t_cmix: move.w  #499,%d1
        moveq   #3,%d2
        move.l  %d0,%d3
1:      add.l   %d3,%d0
        swap    %d0
        eor.w   %d1,%d0
        rol.l   %d2,%d0
        add.l   %d0,%d3
        mulu.w  #40,%d3
        add.w   %d1,%d3
        lsr.l   #1,%d3
        addq.w  #1,%d2
        andi.w  #7,%d2
        move.w  %d0,(%a0)+
        dbra    %d1,1b
        rts

| the word fill once more, run from Chip RAM
t_ccode: movea.l %a0,%a1
        adda.l  #CODE,%a1
        jmp     (%a1)
