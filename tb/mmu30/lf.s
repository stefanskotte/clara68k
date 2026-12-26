| tb/mmu30/lf.s: a data fault that is taken while the words behind the instruction are still on their way
| (session T1, 26 December 2026; docs/MMU_SPEC.md 9.2 and section 14, D-23).
|
| What a board showed first: the 68030 build's frame of a data fault has the rerun bits RB, or RC and RB, set
| when the queue does not hold the words behind the instruction at the moment the fault is taken.  That happens
| when the fault is decided at once (an entry of the translation cache that refuses, a limit of the root pointer)
| and the next words of the program need a line of the instruction cache to be read from the SDRAM first.  The
| benches of the core alone answer a fetch in the next clock, so no frame of theirs had these bits.
|
| This program makes that state on purpose and proves the way out of it.  A few words are written into a slot
| (which takes the slot's lines out of an instruction cache), at each of the eight word places of a line of 16
| bytes; the slot is entered by RTE, as the probes enter theirs.  Its first instruction faults; four ADDQ to four
| registers and a JMP follow it.  Six kinds of instruction, each with the translation cache emptied (the fault
| comes behind a table search) and with the refusing entry loaded by PLOAD (the fault comes at once):
|   0  MOVE.L (A0),D0          a read of an invalid page; the handler makes the page valid and returns
|   1  MOVE.L D0,(A0)          a write to an invalid page; the same
|   2  ADDQ.L #1,(A0)          a write-protected page: the read is made, the write faults; the handler takes the
|                              protection away.  The sum must be made once
|   3  MOVES.W D0,(A0)         with function code 1, an invalid page; the handler makes it valid
|   4  MOVE.L D0,(A0)          at 3 bytes before the end of a valid page, the next page invalid; the handler makes
|                              it valid and RTE writes the one byte that is left
|   5  MOVE.L (A0),D0          a read of an invalid page; the handler puts the value into the data input buffer
|                              and clears DF, the page stays invalid
|   6  MOVE.L (A0),D0          a read beyond the root pointer's limit (no table is read for it: the cases S046d,
|                              S048d, S056d, S057d and F49 of the first probe); completed as kind 5
| The handler checks every frame: the format ($B008; $A008 only for a write), FC and FB clear, DF set, never RC
| without RB, the cycle's bits and the fault address, the stacked PC of a read (the instruction), and each stage
| image whose rerun bit is clear against the word in memory.  After the slot: one exception; each of the four
| registers is 1 (every instruction behind the fault ran once and only once); the kind's own result.
| At the end it prints, for every kind and state of the translation cache, the eight frames (format letter, special
| status word, the stacked PC's distance from the slot) and the counts of frames with RB, with RC and of the short
| format; tb/mmu30/lf.sh says what the counts must be.
| Two builds, as tb/mmu30/us.s:
|   (default)  for tb_p30 (core and block): image at 0, the bench's devices at $7F000000; ends with status 0 or the
|              number of the check that failed: bits 15-12 the kind, bit 8 the state, bits 7-4 the place, bits 3-0
|              the check (1 the count of exceptions, 2 to 5 the four registers, 6 the kind's result, 8 to 14 the
|              handler's checks: 8 format, 9 fault bits or DF, 10 RC without RB, 11 the cycle's bits, 12 the fault
|              address, 13 the PC of a read, 14 stage C's image, 15 stage B's)
|   WHOLE=1    for tb_adapter (the whole design with its caches and the SDRAM): a ROM at $F80000 that copies itself
|              to the fast RAM at $08000000 and runs there; the text goes to the bench's console, the code to $F00004
        .ifdef  WHOLE
        .equ    RAMB,0x08000000
        .equ    BENCH,0xF00000
        .equ    CIAA,0xBFE001
        .equ    SERDAT,0xDFF030
        .else
        .equ    RAMB,0
        .equ    DEV,0x7F000000
        .endif
        .equ    VT,RAMB+0x8000
        .equ    STK,RAMB+0x10000
        .equ    TBL,RAMB+0x20000        | level A: 256 descriptors of 16 MB, each address its own
        .equ    TB,RAMB+0x24000         | level B: the 16 MB at RAMB in pages of 4 KB
        .equ    SLOT,RAMB+0x30000       | the slot's lines; the code goes to SLOT+16+place
        .equ    RES,RAMB+0x40000        | the frames' words, three for a case
        .equ    PV,RAMB+0x100000        | a page that is always valid
        .equ    PT,RAMB+0x101000        | the page under test
        .equ    PTD,TB+((PT-RAMB)>>12)*4
        .equ    PFLUSHA,0xF0002400
        .equ    NK,7
        .equ    LIMA,0x40000010         | an address beyond the limit of `crp2`, where no memory is

        .macro  PUTC c
        .ifdef  WHOLE
        move.w  #0x100+\c,SERDAT
        .else
        move.b  #\c,DEV
        .endif
        .endm

        .text
vec:
        .ifdef  WHOLE
        .long   0x00040000, 0x00F80008
start:  move.w  #0x2700,%sr
        move.b  #0x03,CIAA+0x200        | the overlay off
        move.b  #0x02,CIAA
        lea     vec(%pc),%a0            | the program to the fast RAM, and on there
        lea     RAMB,%a1
        move.w  #(image_end-vec)/4,%d0
1:      move.l  (%a0)+,(%a1)+
        dbra    %d0,1b
        .word   0x4EF9                  | jmp main, with the address in full
        .long   main
        .else
        .long   STK, start
start:  move.w  #0x2700,%sr
        .endif
main:   lea     STK,%sp
        lea     VT,%a0
        move.w  #255,%d0
1:      move.l  #h_unexp,(%a0)+
        dbra    %d0,1b
        move.l  #h_bus,VT+8
        lea     VT,%a0
        movec   %a0,%vbr
        | the tables
        lea     TBL,%a1
        moveq   #0x19,%d0
1:      move.l  %d0,(%a1)+
        addi.l  #0x01000000,%d0
        bcc.s   1b
        move.l  #TB+2,TBL+(RAMB>>24)*4
        lea     TB,%a1
        move.l  #RAMB+0x19,%d0
        move.w  #4095,%d1
1:      move.l  %d0,(%a1)+
        addi.l  #0x1000,%d0
        dbra    %d1,1b
        lea     crp1(%pc),%a0
        .word   0xF010,0x4C00           | pmove (a0),crp
        lea     tc1(%pc),%a0
        .word   0xF010,0x4000           | pmove (a0),tc: translation on
        moveq   #1,%d0
        movec   %d0,%dfc
        lea     RES,%a0
        move.l  %a0,v_res

        moveq   #0,%d5                  | D5: the kind
kloop:  clr.l   v_var
vloop:  moveq   #0,%d7                  | D7: the place in the line
oloop:  lea     crp1(%pc),%a0
        .word   0xF010,0x4C00           | pmove (a0),crp: the root pointer without a limit
        move.l  %d5,%d0
        mulu.w  #KSIZE,%d0
        lea     kinds(%pc),%a4
        adda.l  %d0,%a4                 | A4: the kind's row
        | the pages as every case finds them
        move.l  #PT+0x19,PTD
        .long   PFLUSHA
        move.l  #0xA1A2A3A4,PV+0xFFC
        move.l  #0xB1B2B3B4,PT
        move.l  #0x600DDA7A,PT+0x10
        move.l  K_DESC(%a4),PTD
        tst.l   K_CRP(%a4)
        beq.s   1f
        lea     crp2(%pc),%a0
        .word   0xF010,0x4C00           | pmove (a0),crp: the root pointer with a limit
1:      .long   PFLUSHA
        | the slot: sixteen long words of TRAP #15, then the case's words
        lea     SLOT,%a1
        moveq   #15,%d0
1:      move.l  #0x4E4F4E4F,(%a1)+
        dbra    %d0,1b
        lea     SLOT+16,%a1
        adda.l  %d7,%a1
        move.l  %a1,v_slot
        move.w  K_W0(%a4),(%a1)+
        cmpi.w  #2,K_NW(%a4)
        bne.s   1f
        move.w  K_W1(%a4),(%a1)+
1:      move.l  #0x52815282,(%a1)+      | addq.l #1,d1 ; addq.l #1,d2
        move.l  #0x52835284,(%a1)+      | addq.l #1,d3 ; addq.l #1,d4
        move.w  #0x4ED6,(%a1)+          | jmp (a6)
        move.l  K_HEXP(%a4),v_hexp
        move.l  K_HFA(%a4),v_hfa
        move.l  K_MODE(%a4),v_mode
        move.l  K_FIX(%a4),v_fix
        clr.l   v_nexc
        | the state of the translation cache: emptied, or the pages' entries loaded
        tst.l   v_var
        beq.s   3f
        tst.l   PV+0xFF0
        move.l  K_PLA(%a4),%a1
        move.l  K_PLOAD(%a4),%d0
        beq.s   1f
        subq.l  #1,%d0
        beq.s   2f
        .word   0xF011,0x2011           | ploadw #1,(a1)
        bra.s   3f
1:      .word   0xF011,0x2215           | ploadr #5,(a1)
        bra.s   3f
2:      .word   0xF011,0x2015           | ploadw #5,(a1)
3:      moveq   #0,%d1
        moveq   #0,%d2
        moveq   #0,%d3
        moveq   #0,%d4
        move.l  K_A0(%a4),%a0
        move.l  K_D0(%a4),%d0
        lea     ret(%pc),%a6
        clr.w   -(%sp)                  | a frame of format $0 that enters the slot
        move.l  v_slot,-(%sp)
        move.w  #0x2700,-(%sp)
        rte
ret:    move.l  %d5,%d6
        lsl.l   #4,%d6
        or.l    v_var,%d6
        lsl.l   #4,%d6
        or.l    %d7,%d6
        lsl.l   #4,%d6
        addq.l  #1,%d6
        cmpi.l  #1,v_nexc
        bne     fail
        addq.l  #1,%d6
        cmpi.l  #1,%d1
        bne     fail
        addq.l  #1,%d6
        cmpi.l  #1,%d2
        bne     fail
        addq.l  #1,%d6
        cmpi.l  #1,%d3
        bne     fail
        addq.l  #1,%d6
        cmpi.l  #1,%d4
        bne     fail
        addq.l  #1,%d6
        move.l  K_CHK(%a4),%a1
        jsr     (%a1)
        bne     fail
        addq.l  #6,v_res
        addq.l  #2,%d7
        cmpi.l  #16,%d7
        bne     oloop
        addq.l  #1,v_var
        cmpi.l  #2,v_var
        bne     vloop
        addq.l  #1,%d5
        cmpi.l  #NK,%d5
        bne     kloop

        | the text: a line for each kind and state, then the counts
        lea     crp1(%pc),%a0
        .word   0xF010,0x4C00
        lea     RES,%a3
        moveq   #0,%d5
        moveq   #0,%d6                  | D6: frames with RB;  D4: with RC;  D3: of the short format
        moveq   #0,%d4
        moveq   #0,%d3
p1:     move.l  %d5,%d0
        lsr.l   #1,%d0
        moveq   #1,%d2
        bsr     phex
        PUTC    32
        move.l  %d5,%d0
        andi.l  #1,%d0
        moveq   #1,%d2
        bsr     phex
        PUTC    58
        moveq   #7,%d7
p2:     PUTC    32
        move.w  (%a3)+,%d0
        cmpi.w  #0xA008,%d0
        bne.s   1f
        addq.l  #1,%d3
        PUTC    65
        bra.s   2f
1:      PUTC    66
2:      moveq   #0,%d0
        move.w  (%a3)+,%d0
        btst    #12,%d0
        beq.s   1f
        addq.l  #1,%d6
1:      btst    #13,%d0
        beq.s   1f
        addq.l  #1,%d4
1:      moveq   #4,%d2
        bsr     phex
        PUTC    43
        moveq   #0,%d0
        move.w  (%a3)+,%d0
        moveq   #2,%d2
        bsr     phex
        dbra    %d7,p2
        PUTC    10
        addq.l  #1,%d5
        cmpi.l  #NK*2,%d5
        bne     p1
        PUTC    82
        PUTC    66
        PUTC    61
        move.l  %d6,%d0
        moveq   #2,%d2
        bsr     phex
        PUTC    32
        PUTC    82
        PUTC    67
        PUTC    61
        move.l  %d4,%d0
        moveq   #2,%d2
        bsr     phex
        PUTC    32
        PUTC    65
        PUTC    61
        move.l  %d3,%d0
        moveq   #2,%d2
        bsr     phex
        PUTC    10
        .ifdef  WHOLE
        move.w  #0,BENCH+4
        .else
        move.l  #0,DEV+4
        .endif
1:      bra.s   1b

| D0 as D2 hexadecimal digits
phex:   move.l  %d2,%d1
        lsl.l   #2,%d1
        ror.l   %d1,%d0
        subq.l  #1,%d2
1:      rol.l   #4,%d0
        move.w  %d0,%d1
        andi.w  #15,%d1
        cmpi.w  #10,%d1
        bcs.s   2f
        addq.w  #7,%d1
2:      addi.w  #0x30,%d1
        .ifdef  WHOLE
        ori.w   #0x100,%d1
        move.w  %d1,SERDAT
        .else
        move.b  %d1,DEV
        .endif
        dbra    %d2,1b
        rts

fail:   lea     crp1(%pc),%a0
        .word   0xF010,0x4C00
        .ifdef  WHOLE
        tst.w   %d6
        bne.s   1f
        moveq   #-1,%d6
1:      move.w  %d6,BENCH+4
        .else
        tst.l   %d6
        bne.s   1f
        moveq   #-1,%d6
1:      move.l  %d6,DEV+4
        .endif
2:      bra.s   2b
h_unexp: move.l #0xEE00,%d6
        or.w    6(%sp),%d6
        bra.s   fail

| the kinds' checks: Z set when the result is right
c_rd:   cmpi.l  #0x600DDA7A,%d0
        rts
c_wr:   cmpi.l  #0xCAFE0001,PT+0x10
        rts
c_add:  cmpi.l  #0x600DDA7B,PT+0x10
        rts
c_mvs:  cmpi.l  #0xBEEFDA7A,PT+0x10
        rts
c_crs:  cmpi.l  #0xA1112233,PV+0xFFC
        bne.s   1f
        cmpi.l  #0x44B2B3B4,PT
1:      rts
c_cpl:  cmpi.l  #0xC0DE0011,%d0
        rts

| the bus error handler
h_bus:  movem.l %d0-%d2/%a0-%a3,-(%sp)
        lea     28(%sp),%a0             | the frame
        addq.l  #1,v_nexc
        move.l  %d5,%d6
        lsl.l   #4,%d6
        or.l    v_var,%d6
        lsl.l   #4,%d6
        or.l    %d7,%d6
        lsl.l   #4,%d6
        addq.l  #8,%d6                  | 8: the format
        move.l  v_res,%a3
        move.w  6(%a0),%d0
        move.w  0xA(%a0),%d1
        move.w  %d0,(%a3)
        move.w  %d1,2(%a3)
        move.l  2(%a0),%d2
        sub.l   v_slot,%d2
        move.w  %d2,4(%a3)
        cmpi.w  #0xB008,%d0
        beq.s   1f
        cmpi.w  #0xA008,%d0
        bne     fail
        btst    #6,%d1                  | a short frame is a write's
        bne     fail
1:      addq.l  #1,%d6                  | 9: no fault bit of the stream; DF
        move.w  %d1,%d2
        andi.w  #0xC100,%d2
        cmpi.w  #0x0100,%d2
        bne     fail
        addq.l  #1,%d6                  | 10: never RC without RB
        move.w  %d1,%d2
        andi.w  #0x3000,%d2
        cmpi.w  #0x2000,%d2
        beq     fail
        addq.l  #1,%d6                  | 11: the cycle
        move.w  %d1,%d2
        andi.l  #0x01F7,%d2
        cmp.l   v_hexp,%d2
        bne     fail
        addq.l  #1,%d6                  | 12: the fault address
        move.l  0x10(%a0),%d2
        cmp.l   v_hfa,%d2
        bne     fail
        addq.l  #1,%d6                  | 13: a read's frame is at the instruction
        btst    #6,%d1
        beq.s   1f
        move.l  2(%a0),%d2
        cmp.l   v_slot,%d2
        bne     fail
1:      move.l  2(%a0),%a1              | the stage B address: the long frame's own; the short frame's images
        addq.l  #2,%a1                  | are the words at its PC and behind it
        cmpi.w  #0xB008,%d0
        bne.s   1f
        move.l  0x24(%a0),%a1
1:      addq.l  #1,%d6                  | 14: stage C's image, if it is said to be good
        btst    #13,%d1
        bne.s   1f
        move.w  -2(%a1),%d2
        cmp.w   0xC(%a0),%d2
        bne     fail
1:      addq.l  #1,%d6                  | 15: stage B's
        btst    #12,%d1
        bne.s   1f
        move.w  (%a1),%d2
        cmp.w   0xE(%a0),%d2
        bne     fail
1:      tst.l   v_mode
        bne.s   2f
        move.l  v_fix,PTD               | the repair: the page's descriptor, and the old entry away
        .long   PFLUSHA
        bra.s   3f
2:      move.l  #0xC0DE0011,0x2C(%a0)   | the completion: the value into the data input buffer, DF cleared
        bclr    #0,0xA(%a0)
3:      movem.l (%sp)+,%d0-%d2/%a0-%a3
        rte

| a kind's row
        .equ    K_NW,0
        .equ    K_W0,2
        .equ    K_W1,4
        .equ    K_A0,8
        .equ    K_D0,12
        .equ    K_DESC,16
        .equ    K_FIX,20
        .equ    K_HEXP,24
        .equ    K_HFA,28
        .equ    K_MODE,32
        .equ    K_PLOAD,36
        .equ    K_CHK,40
        .equ    K_PLA,44
        .equ    K_CRP,48
        .equ    KSIZE,52
        .macro  KIND nw, w0, w1, a0, d0, desc, fix, hexp, hfa, mode, pload, chk, pla=PT, crp=0
        .word   \nw, \w0, \w1, 0
        .long   \a0, \d0, \desc, \fix, \hexp, \hfa, \mode, \pload, \chk, \pla, \crp
        .endm
        .balign 4
kinds:  KIND    1, 0x2010, 0,      PT+0x10, 0xEEEEEEEE, 0,       PT+0x19, 0x0145, PT+0x10, 0, 0, c_rd
        KIND    1, 0x2080, 0,      PT+0x10, 0xCAFE0001, 0,       PT+0x19, 0x0105, PT+0x10, 0, 1, c_wr
        KIND    1, 0x5290, 0,      PT+0x10, 0xEEEEEEEE, PT+0x1D, PT+0x19, 0x0105, PT+0x10, 0, 0, c_add
        KIND    2, 0x0E50, 0x0800, PT+0x10, 0x0000BEEF, 0,       PT+0x19, 0x0121, PT+0x10, 0, 2, c_mvs
        KIND    1, 0x2080, 0,      PT-3,    0x11223344, 0,       PT+0x19, 0x0115, PT,      0, 1, c_crs
        KIND    1, 0x2010, 0,      PT+0x10, 0xEEEEEEEE, 0,       PT+0x19, 0x0145, PT+0x10, 1, 0, c_cpl
        KIND    1, 0x2010, 0,      LIMA,    0xEEEEEEEE, PT+0x19, PT+0x19, 0x0145, LIMA,    1, 0, c_cpl, LIMA, 1
crp1:   .long   0x80000002,TBL          | a table of short descriptors
crp2:   .long   0x003F0002,TBL          | the same with an upper limit of 63 for the first index
tc1:    .long   0x80C08C00              | E set; pages of 4 KB, 8 and 12 index bits
v_res:  .long   0
v_var:  .long   0
v_slot: .long   0
v_hexp: .long   0
v_hfa:  .long   0
v_mode: .long   0
v_fix:  .long   0
v_nexc: .long   0
        .balign 4
image_end:
        .long   0
