| memtest.s: the memory test of bench step 0b and hardware step 2 (docs/PLAN.md,
| "A7, step by step").  It runs from a block RAM of 8 KB in the FPGA
| (rtl/a7/a7_memtest.v has the memory map and the registers) and tests the
| whole SDRAM through the core's data port, the data cache, the write buffer
| and, with code, the instruction cache.
|
| Written from scratch for this project (clean-room rule in CLAUDE.md).
|
| One pass, over the whole memory (n is a long word's number, A its address):
|   1  each long word holds its address         written upwards, then compared
|   2  the address inverted                      the same
|   3  all 16 data lines change between any two words: $FFFF0000, $0000FFFF,
|      $AAAA5555, $5555AAAA in turn, one per pass
|   4  pseudo-random: S + n x $9E3779B1, S new in every pass
|   5  test 4's contents read in random order (one long word in 8)
|   6  long words at all four alignments, words and bytes written one by one
|      into cells of 64 bytes, one cell in every 1,088 bytes, then compared
|   7  code: 32 routines of 62 ADD.L #random,D0 spread over the memory, each
|      run twice with the instruction cache on, once with it off (every fetch
|      then goes to the SDRAM) and once more after clearing it; left out if
|      this pass has found an error, because wrong code can do anything
| Every compare runs long after its write (more than the data cache's 16 KB
| later), so the data comes from the SDRAM and not from the cache.
|
| Serial output: a heading, a line for each of the first 16 errors, a line per
| pass.  An exception or the watchdog (level 7) is an error with a line of its
| own, and the next pass starts.
|
| Build: make -C tb memtest (fw/memtest.hex is checked in).

        .equ    IO,     0x00F00000
        .equ    TXD,    0x00
        .equ    LEDS,   0x04
        .equ    CLOCKS, 0x08
        .equ    MBYTES, 0x0C
        .equ    ALIVE,  0x10
        .equ    BUILD,  0x14
        .equ    RAM,    0x08000000
        .equ    K,      0x9E3779B1
        .equ    CELL,   1088
        .equ    TENTH,  8500000         | clocks in 0.1 s

        | variables, in the writable part of the block RAM (A6 points here)
        .equ    VARS,   0x1800
        .equ    v_pass, 0               | passes finished
        .equ    v_errs, 4               | errors, all passes
        .equ    v_pe,   8               | errors at the start of this pass
        .equ    v_lines,12              | error lines printed
        .equ    v_bad,  16              | every data bit that was ever wrong
        .equ    v_test, 20              | the test that runs
        .equ    v_t0,   24              | clock at the start of the pass
        .equ    v_seed, 28              | S of test 4
        .equ    v_led,  32
        .equ    v_size, 36              | bytes to test
        .equ    v_rnd,  40
        .equ    STACK,  0x2000

        .text
        .long   STACK, start
        .rept   254
        .long   exc
        .endr

| ---------------------------------------------------------------- serial output
putc:   move.l  %d1,-(%sp)              | the character in D0's low byte
1:      move.l  TXD(%a5),%d1
        btst    #0,%d1
        bne.s   1b
        move.l  %d0,TXD(%a5)
        move.l  (%sp)+,%d1
        rts
        | the text behind the call (zero at its end); returns behind the text
print:  move.l  %a0,-(%sp)
        move.l  %d0,-(%sp)
        movea.l 8(%sp),%a0
        moveq   #0,%d0
1:      move.b  (%a0)+,%d0
        beq.s   2f
        bsr.s   putc
        bra.s   1b
2:      move.l  %a0,%d0
        addq.l  #1,%d0
        andi.b  #0xFE,%d0
        move.l  %d0,8(%sp)
        move.l  (%sp)+,%d0
        movea.l (%sp)+,%a0
        rts
        .macro  SAY text
        bsr     print
        .asciz  "\text"
        .even
        .endm
        | D0 as eight hexadecimal digits
hex8:   movem.l %d0-%d2,-(%sp)
        move.l  %d0,%d2
        moveq   #7,%d1
1:      rol.l   #4,%d2
        moveq   #15,%d0
        and.l   %d2,%d0
        addi.b  #0x30,%d0
        cmpi.b  #0x3A,%d0
        bcs.s   2f
        addq.b  #7,%d0
2:      bsr     putc
        dbra    %d1,1b
        movem.l (%sp)+,%d0-%d2
        rts
        | D0 as a decimal number
dec:    movem.l %d0-%d3,-(%sp)
        moveq   #0,%d3
1:      divul.l #10,%d2:%d0
        move.l  %d2,-(%sp)
        addq.l  #1,%d3
        tst.l   %d0
        bne.s   1b
2:      move.l  (%sp)+,%d0
        addi.b  #0x30,%d0
        bsr     putc
        subq.l  #1,%d3
        bne.s   2b
        movem.l (%sp)+,%d0-%d3
        rts
eol:    bsr     print
        .byte   13,10,0
        .even
        rts

| --------------------------------------------------------------------- start
start:  move.w  #0x2700,%sr
        lea     IO,%a5
        lea     VARS,%a6
        moveq   #10,%d0
        movea.l %a6,%a0
1:      clr.l   (%a0)+
        dbra    %d0,1b
        move.l  #0x12345678,v_rnd(%a6)
        move.l  MBYTES(%a5),v_size(%a6)
        clr.l   LEDS(%a5)
        bsr     eol
        SAY     "cr68020 memory test, bitstream "
        bsr     name
        SAY     ", bytes "
        move.l  v_size(%a6),%d0
        bsr     hex8
        bsr     eol

| ---------------------------------------------------------------------- a pass
pass:   lea     STACK,%sp
        move.l  %d0,ALIVE(%a5)
        move.l  CLOCKS(%a5),v_t0(%a6)
        move.l  v_errs(%a6),v_pe(%a6)
        moveq   #9,%d7                  | instruction cache on and cleared
        movec   %d7,%cacr

        | 1: the address
        moveq   #1,%d6
        move.l  #RAM,%d0
        moveq   #4,%d3
        bsr     fill
        | 2: the address inverted
        moveq   #2,%d6
        move.l  #~RAM,%d0
        moveq   #-4,%d3
        bsr     fill
        | 3: all data lines change
        moveq   #3,%d6
        moveq   #3,%d0
        and.l   v_pass(%a6),%d0
        move.l  (toggle,%pc,%d0.l*4),%d0
        moveq   #0,%d3
        bsr     fill
        | 4: pseudo-random
        moveq   #4,%d6
        bsr     rnd
        move.l  %d0,v_seed(%a6)
        move.l  #K,%d3
        bsr     fill

        | 5: random order
        moveq   #5,%d6
        move.l  %d6,v_test(%a6)
        move.l  v_size(%a6),%d5
        move.l  %d5,%d4
        lsr.l   #2,%d4
        subq.l  #1,%d4                  | mask for a long word's number
        lsr.l   #5,%d5                  | how many
        move.l  v_rnd(%a6),%d2
        movea.l #RAM,%a2
        move.l  #K,%d3
5:      mulu.l  #1664525,%d2
        addi.l  #1013904223,%d2
        move.l  %d2,%d7
        swap    %d7                     | the generator's low bits are poor: use the high ones
        and.l   %d4,%d7
        lea     (%a2,%d7.l*4),%a1
        move.l  %d7,%d0
        mulu.l  %d3,%d0
        add.l   v_seed(%a6),%d0
        move.l  (%a1),%d1
        cmp.l   %d0,%d1
        beq.s   6f
        bsr     error
6:      move.w  %d5,%d7
        bne.s   7f
        move.l  %d0,ALIVE(%a5)          | every 65,536
7:      subq.l  #1,%d5
        bne.s   5b
        move.l  %d2,v_rnd(%a6)

        bsr     cells
        bsr     codes

| ------------------------------------------------------------- end of the pass
        addq.l  #1,v_pass(%a6)
        move.l  CLOCKS(%a5),%d5
        sub.l   v_t0(%a6),%d5
        bchg    #0,v_led+3(%a6)         | green changes
        move.l  v_led(%a6),LEDS(%a5)
        SAY     "pass "
        move.l  v_pass(%a6),%d0
        bsr     dec
        SAY     " ("
        bsr     name
        SAY     "): "
        move.l  v_errs(%a6),%d0
        sub.l   v_pe(%a6),%d0
        bne.s   1f
        SAY     "ok"
        bra.s   2f
1:      bsr     dec
        SAY     " ERRORS"
2:      SAY     ", all passes: errors "
        move.l  v_errs(%a6),%d0
        bsr     dec
        SAY     ", wrong bits "
        move.l  v_bad(%a6),%d0
        bsr     hex8
        SAY     ", time "
        move.l  %d5,%d0
.ifdef FAST
        | (F1) the clocks in a tenth of a second follow the speed: 16x, 20x, 22x of 7.0937 MHz
        move.l  %d2,-(%sp)
        move.l  BUILD(%a5),%d2
        andi.l  #15,%d2
        subq.l  #6,%d2
        move.l  (tenths,%pc,%d2.l*4),%d2
        divul.l %d2,%d1:%d0
        move.l  (%sp)+,%d2
.else
        divul.l #TENTH,%d1:%d0
.endif
        divul.l #10,%d1:%d0
        bsr     dec
        SAY     "."
        move.l  %d1,%d0
        bsr     dec
        SAY     " s"
        bsr     eol
        bra     pass

toggle: .long   0xFFFF0000,0x0000FFFF,0xAAAA5555,0x5555AAAA
.ifdef FAST
tenths: .long   11350000,14188000,15607000
.endif

| which bitstream this is
name:   move.l  %d0,-(%sp)
        move.l  BUILD(%a5),%d0
.ifdef FAST
        | (F1) the test speeds (rtl/fast/fast_sdram.v; fw/memtest_fast.hex is this file with FAST set): the number
        | is the speed, 6, 7 or 8 for 16x, 20x or 22x of 7M, and bit 5 the falling edge a clock later
        SAY     "fast_sdram_"
        move.l  %d1,-(%sp)
        moveq   #15,%d1
        and.l   %d0,%d1
        cmpi.b  #6,%d1
        bne.s   5f
        SAY     "16x_"
        bra.s   7f
5:      cmpi.b  #7,%d1
        bne.s   6f
        SAY     "20x_"
        bra.s   7f
6:      SAY     "22x_"
7:      move.l  (%sp)+,%d1
        btst    #5,%d0
        beq.s   2f
        SAY     "late"
        bra.s   4f
.else
        btst    #1,%d0
        bne.s   1f
        SAY     "a7_0_sdram_"
        bra.s   2f
1:      SAY     "a7_2_sdram_"
.endif
2:      btst    #4,%d0
        bne.s   3f
        SAY     "fall"
        bra.s   4f
3:      SAY     "rise"
4:      move.l  (%sp)+,%d0
        rts

rnd:    move.l  v_rnd(%a6),%d0
        mulu.l  #1664525,%d0
        addi.l  #1013904223,%d0
        move.l  %d0,v_rnd(%a6)
        rts

| ------------- tests 1 to 4: write the memory upwards with D0, D0+D3, ..., then compare
fill:   move.l  %d6,v_test(%a6)
        move.l  %d0,-(%sp)
        movea.l #RAM,%a0
        move.l  v_size(%a6),%d1
        lsr.l   #5,%d1
1:      .rept   8
        move.l  %d0,(%a0)+
        add.l   %d3,%d0
        .endr
        move.w  %a0,%d2
        bne.s   2f
        move.l  %d0,ALIVE(%a5)          | every 64 KB
2:      subq.l  #1,%d1
        bne.s   1b
        move.l  (%sp)+,%d0
        movea.l #RAM,%a0
        move.l  v_size(%a6),%d4
        lsr.l   #5,%d4
3:      .rept   8
        move.l  (%a0)+,%d1
        cmp.l   %d0,%d1
        beq.s   4f
        bsr     seqerr
4:      add.l   %d3,%d0
        .endr
        move.w  %a0,%d2
        bne.s   5f
        move.l  %d0,ALIVE(%a5)
5:      subq.l  #1,%d4
        bne     3b
        rts
seqerr: lea     -4(%a0),%a1
        | (falls into error)

| an error: A1 the address, D0 what should be there, D1 what was read.  Keeps all registers.
error:  move.l  %d0,ALIVE(%a5)
        movem.l %d0-%d4/%a0-%a1,-(%sp)
        move.l  %d0,%d2
        move.l  %d1,%d3
        addq.l  #1,v_errs(%a6)
        eor.l   %d0,%d1
        or.l    %d1,v_bad(%a6)
        bset    #1,v_led+3(%a6)         | red, for good
        move.l  v_led(%a6),LEDS(%a5)
        cmpi.l  #16,v_lines(%a6)
        bcc     9f
        addq.l  #1,v_lines(%a6)
        | read it again from the SDRAM: first another line that lies in the same place of the cache
        move.l  %a1,%d4
        bchg    #14,%d4
        movea.l %d4,%a0
        move.l  (%a0),%d4
        move.l  (%a1),%d4
        SAY     "ERROR test "
        move.l  v_test(%a6),%d0
        bsr     dec
        SAY     " address "
        move.l  %a1,%d0
        andi.l  #0x01FFFFFF,%d0
        bsr     hex8
        SAY     " expected "
        move.l  %d2,%d0
        bsr     hex8
        SAY     " read "
        move.l  %d3,%d0
        bsr     hex8
        SAY     " read again "
        move.l  %d4,%d0
        bsr     hex8
        bsr     eol
9:      movem.l (%sp)+,%d0-%d4/%a0-%a1
        rts

| ------------------------------------------------------- test 6: sizes and alignments
| A cell, 64 bytes, zero except (D0 = the cell's value V, b0 to b3 its bytes):
|   0 V    12 V at 13 (into the next line)    20 V at 22    28 V at 31 (into the next line)
|   36 V's low word at 39 (over two long words)    44 V's low word at 45
|   48 to 55 V and V, byte by byte in the order 3 1 0 2 7 5 4 6
cells:  moveq   #6,%d6
        move.l  %d6,v_test(%a6)
        bsr     rnd
        move.l  %d0,%d7
        bsr     cellno
1:      .rept   16
        clr.l   (%a0)+
        .endr
        lea     -64(%a0),%a0
        move.l  %d0,(%a0)
        move.l  %d0,13(%a0)
        move.l  %d0,22(%a0)
        move.l  %d0,31(%a0)
        move.w  %d0,39(%a0)
        move.w  %d0,45(%a0)
        move.b  %d0,51(%a0)
        move.b  %d0,55(%a0)
        rol.l   #8,%d0                  | b1 b2 b3 b0: the low byte is b0
        move.b  %d0,48(%a0)
        rol.l   #8,%d0
        move.b  %d0,49(%a0)
        move.b  %d0,53(%a0)
        ror.l   #8,%d0
        move.b  %d0,52(%a0)
        rol.l   #8,%d0
        rol.l   #8,%d0
        move.b  %d0,50(%a0)
        move.b  %d0,54(%a0)
        rol.l   #8,%d0                  | V again
        add.l   %d3,%d0
        adda.w  #CELL,%a0
        tst.b   %d4
        bne.s   2f
        move.l  %d0,ALIVE(%a5)
2:      subq.l  #1,%d4
        bne     1b

        | compare long word D1 of the cell (offset) with D5
        .macro  CK off
        move.l  \off(%a0),%d1
        cmp.l   %d5,%d1
        beq.s   8f
        lea     \off(%a0),%a1
        bsr     cerr
8:
        .endm
        .macro  CKZ off
        move.l  \off(%a0),%d1
        beq.s   8f
        moveq   #0,%d5
        lea     \off(%a0),%a1
        bsr     cerr
8:
        .endm
        move.l  %d7,%d0
        bsr     cellno
1:      move.l  %d0,%d5
        CK      0
        CK      48
        CK      52
        CKZ     4
        CKZ     8
        move.l  %d0,%d5                 | V at offset 1: 0 b0 b1 b2, b3 0 0 0
        lsr.l   #8,%d5
        CK      12
        move.l  %d0,%d5
        ror.l   #8,%d5
        andi.l  #0xFF000000,%d5
        CK      16
        move.l  %d0,%d5                 | at offset 2: 0 0 b0 b1, b2 b3 0 0
        clr.w   %d5
        swap    %d5
        CK      20
        move.l  %d0,%d5
        swap    %d5
        clr.w   %d5
        CK      24
        move.l  %d0,%d5                 | at offset 3: 0 0 0 b0, b1 b2 b3 0
        rol.l   #8,%d5
        andi.l  #0x000000FF,%d5
        CK      28
        move.l  %d0,%d5
        lsl.l   #8,%d5
        CK      32
        moveq   #0,%d5                  | a word at offset 3: 0 0 0 b2, b3 0 0 0
        move.w  %d0,%d5
        lsr.l   #8,%d5
        CK      36
        move.l  %d0,%d5
        ror.l   #8,%d5
        andi.l  #0xFF000000,%d5
        CK      40
        moveq   #0,%d5                  | a word at offset 1: 0 b2 b3 0
        move.w  %d0,%d5
        lsl.l   #8,%d5
        CK      44
        CKZ     56
        CKZ     60
        | the same places read as they were written
        move.l  %d0,%d5
        move.l  13(%a0),%d1
        cmp.l   %d5,%d1
        beq.s   3f
        lea     13(%a0),%a1
        bsr     cerr
3:      move.l  22(%a0),%d1
        cmp.l   %d5,%d1
        beq.s   4f
        lea     22(%a0),%a1
        bsr     cerr
4:      move.l  31(%a0),%d1
        cmp.l   %d5,%d1
        beq.s   5f
        lea     31(%a0),%a1
        bsr     cerr
5:      add.l   %d3,%d0
        adda.w  #CELL,%a0
        tst.b   %d4
        bne.s   6f
        move.l  %d0,ALIVE(%a5)
6:      subq.l  #1,%d4
        bne     1b
        rts
cerr:   exg     %d0,%d5
        bsr     error
        exg     %d0,%d5
        rts
        | A0 the first cell (it moves with the passes), D4 how many, D3 the step of V
cellno: move.l  %d0,-(%sp)
        moveq   #15,%d0
        and.l   v_pass(%a6),%d0
        lsl.l   #6,%d0
        movea.l #RAM,%a0
        adda.l  %d0,%a0
        move.l  v_size(%a6),%d4
        subi.l  #2048,%d4
        divul.l #CELL,%d0:%d4
        move.l  #K,%d3
        move.l  (%sp)+,%d0
        rts

| ------------------------------------------------------------------ test 7: code
codes:  move.l  v_errs(%a6),%d0
        cmp.l   v_pe(%a6),%d0
        beq.s   1f
        SAY     "test 7 (code) left out: this pass has errors"
        bsr     eol
        rts
1:      moveq   #7,%d6
        move.l  %d6,v_test(%a6)
        moveq   #0,%d5                  | the routine's number
2:      move.l  v_size(%a6),%d4         | it starts at number x size/32 + 38 x number (other line offsets)
        lsr.l   #5,%d4
        mulu.l  %d5,%d4
        move.l  %d5,%d0
        mulu.w  #38,%d0
        add.l   %d0,%d4
        addi.l  #RAM,%d4
        movea.l %d4,%a2
        movea.l %d4,%a0
        moveq   #0,%d2                  | the sum
        moveq   #61,%d1
3:      bsr     rnd
        add.l   %d0,%d2
        move.w  #0x0680,(%a0)+          | ADDI.L #...,D0
        move.l  %d0,(%a0)+
        dbra    %d1,3b
        move.w  #0x4E75,(%a0)+          | RTS
        moveq   #1,%d7                  | on (the writes have dropped these lines from the cache)
        bsr.s   run
        bsr.s   run
        moveq   #0,%d7                  | off
        bsr.s   run
        moveq   #9,%d7                  | on, cleared
        bsr.s   run
        move.l  %d0,ALIVE(%a5)
        addq.l  #1,%d5
        cmpi.l  #32,%d5
        bne.s   2b
        rts
run:    movec   %d7,%cacr
        moveq   #0,%d0
        jsr     (%a2)
        moveq   #1,%d7
        movec   %d7,%cacr
        move.l  %d0,%d1
        move.l  %d2,%d0
        movea.l %a2,%a1
        cmp.l   %d0,%d1
        beq.s   1f
        bsr     error
1:      rts

| ------------------------------------------------- exceptions, and the watchdog (vector 31)
exc:    move.w  #0x2700,%sr
        move.l  2(%sp),%d4              | where execution stood
        move.w  6(%sp),%d5              | format and vector offset
        lea     STACK,%sp
        lea     IO,%a5
        lea     VARS,%a6
        move.l  %d0,ALIVE(%a5)
        moveq   #9,%d7
        movec   %d7,%cacr
        addq.l  #1,v_errs(%a6)
        bset    #1,v_led+3(%a6)
        move.l  v_led(%a6),LEDS(%a5)
        cmpi.l  #16,v_lines(%a6)
        bcc     pass
        addq.l  #1,v_lines(%a6)
        SAY     "EXCEPTION in test "
        move.l  v_test(%a6),%d0
        bsr     dec
        SAY     ", vector "
        move.l  %d5,%d0
        andi.l  #0x0FFF,%d0
        lsr.l   #2,%d0
        bsr     dec
        SAY     " (31 = the watchdog), PC "
        move.l  %d4,%d0
        bsr     hex8
        bsr     eol
        bra     pass

        .org    0x1800                  | the program ends before the writable part
