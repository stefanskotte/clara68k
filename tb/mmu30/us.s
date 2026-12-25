| tb/mmu30/us.s: one logical page with different code for user and for supervisor program space, and every way
| of going from one state to the other on it (row A20, session S9e; question O-272 of docs/LOG.md).  Written for
| this project.
|
| Why.  The supervisor bit is part of a fetch's address (docs/ARCH.md 22.7), and with TC's SRE set it chooses the
| root pointer, so one logical page can be two physical pages.  An answer of the instruction port in the clock
| after the bit alone has changed belongs to the fetch of the clock before (docs/MMU_SPEC.md 12.2), and the core
| is right only because every change of the bit is followed by a redirect that throws away what was fetched in
| between.  This program asks for every such change with the next instruction on the same page.
|
| The layout.  The two logical pages X and X + $1000 have one pair of physical pages for the supervisor's tables
| (SRP) and another for the user's (CRP).  A case is a short piece of code, a "stream", that is cut into parts
| for supervisor state and parts for user state.  It is copied to X + off: the supervisor's parts into the
| supervisor's physical pages and the user's parts into the user's, each at the stream's own addresses.  Every
| other word of the four physical pages is TRAP #15.  So at an address where one state has code the other has
| TRAP #15: a word fetched under the wrong state, as an instruction's first word, ends the run at once, and as a
| second word it gives a wrong value in D0.  Each part shifts a digit into D0 (lsl.l #4 ; addq.l #n), so parts
| that are left out, run twice or run in another order give another D0 than the case expects.
|
| What is varied, in this order from the outside in:
|   the mapping, three:   0  supervisor X onto itself, user X onto B
|                         1  supervisor X onto B, user X onto itself
|                         2  supervisor X onto B, user X onto C
|   the kind of stream (the list `kinds`): the instructions that can change the supervisor bit (MC68020UM 2.1.3,
|       MC68030UM 4.1.3: MOVE to SR, ANDI to SR, EORI to SR, ORI to SR, RTE; STOP loads SR too, PRM 6-85) and
|       exception processing, which sets it (the same sections): TRAP, TRAPV, TRAPcc, CHK, a division by zero, an
|       illegal word, line A, line F and privileged words in user state, an address error, a bus error of the
|       MMU, trace (T1 and T0), an interrupt (also with M set: the throwaway frame), each from user state
|   the place: off runs in steps of 2 from where the stream lies wholly in X to where it lies wholly in X + $1000,
|       so every word boundary of the stream meets the page's end once, and every instruction is at both
|       alignments of a long word
|   the translation cache, four: emptied (PFLUSHA); as the same case just left it (both entries there; in the
|       whole design both caches hold both states' lines); the user's program entries of X removed; the
|       supervisor's removed
| Where the result comes from: the fetch after each of these instructions is made in the new state's address
| space (the two manual sections above); which physical page that is, the reference model says for these very
| tables (the program writes its tables and what it expects to channel 1, and tb/mmu30/us_model.py asks
| tools/mmu/mmu_model.py).
|
| Two builds from this source:
|   (default)   for tb_p30, core and block: image at 0, RAM at 0, the bench's devices at $7F000000
|   WHOLE=1     for tb_adapter, the whole design with its caches: a ROM at $F80000 that copies itself to the fast
|               RAM at $08000000 and runs there; the Amiga's software interrupt as the interrupt.  The caches are
|               as the adapter has them by default (always on).  With STRICT=1 the adapter's strict mode is
|               switched on and the instruction cache is off (every fetch reads the SDRAM); with STRICT=2 it
|               is on and emptied before every case.  KEEPON=1 (with WHOLE): a case that fails is counted and
|               the run goes on; at the end the console gets a line for each mapping with the count of failed
|               cases of each kind, and the failure code is the count of all (for looking at a fault's extent)
| The run ends with status 0, or with a failure code:
|   tb_p30:  bits 31-28 why (1 D0 is not what the case expects, 2 a TRAP #15 was executed, 3 an exception nobody
|            asked for, 4 D1 is not what the case expects), 27-26 the mapping, 25-24 the translation cache's
|            state (0 emptied, 1 as left, 2 user's removed, 3 supervisor's removed), 23-16 the kind (from 0, in
|            the order of `kinds`), 15-0 off; and a line on the console with D0, D1 and the frame's words
|   WHOLE:   the word at $F00004: bits 15-14 why - 1, 13-12 the mapping, 11-10 the translation cache's state,
|            9-5 the kind, 4-0 (off / 2) & 31
        .ifdef  WHOLE
        .equ    RAMB,0x08000000
        .equ    BENCH,0xF00000
        .equ    CIAA,0xBFE001
        .equ    INTENA,0xDFF09A
        .equ    INTREQ,0xDFF09C
        .equ    SERDAT,0xDFF030         | (the bench's console)
        .equ    ACFG,0xE80000
        .equ    CTL,0xE90000
        .else
        .equ    RAMB,0
        .equ    DEV,0x7F000000
        .endif
        .equ    VT,RAMB+0x8000          | the vector table (VBR)
        .equ    VARS,RAMB+0x9000
        .equ    MSTK,RAMB+0xE000
        .equ    USTK,RAMB+0xF000
        .equ    STK,RAMB+0x10000
        .equ    UA,RAMB+0x20000         | the user's tables (CRP): 256 entries of 16 MB,
        .equ    UB,UA+0x400             | 64 of 256 KB for the 16 MB at RAMB,
        .equ    UC,UA+0x500             | 64 pages of 4 KB at X
        .equ    SA,RAMB+0x21000         | the supervisor's tables (SRP)
        .equ    SB,SA+0x400
        .equ    SC,SA+0x500
        .equ    X,RAMB+0x100000         | the two logical pages, and the physical pages of the same address
        .equ    PB,RAMB+0x110000        | two more pairs of physical pages
        .equ    PC2,RAMB+0x120000
        .equ    V,RAMB+0x130000         | a page whose descriptor in the user's tables is made invalid
        .equ    AX,RAMB+0x13C000        | where the supervisor's tables always have the physical pages at X: the
        .equ    AIX,(AX-X)>>12          | driver writes them through here (X itself may be mapped elsewhere)
        .equ    VIX,(V-X)>>12
        .equ    PD,0x19                 | a page descriptor, U and M set already
        .equ    POISON,0x4E4F           | TRAP #15
        | the driver's variables
        .equ    v_map,VARS
        .equ    v_kp,VARS+4
        .equ    v_kd,VARS+8
        .equ    v_off,VARS+12
        .equ    v_tl,VARS+16
        .equ    v_cnt,VARS+20
        .equ    v_ps,VARS+24
        .equ    v_pu,VARS+28
        .equ    v_kn,VARS+32
        .equ    v_psp,VARS+36           | the physical addresses of the two states' pages (v_ps and v_pu are
        .equ    v_pup,VARS+40           | where the driver writes them)
        .equ    v_fails,VARS+44         | (KEEPON) the count of cases that failed,
        .equ    scratch,VARS+64
        .equ    v_fk,VARS+0x100         | and the same for each mapping and kind: 3 times 32 long words

        | ---- the pieces a stream is made of
        .macro  SIG n
        lsl.l   #4,%d0
        addq.l  #\n,%d0
        .endm
        | to user state by RTE with a frame of format 0: SR, and the address
        .macro  TOU sr, lbl
        clr.w   -(%sp)
        pea     \lbl(%pc)
        move.w  #\sr,-(%sp)
        rte
        .endm
        | a handler's first words: the frame on top of the stack was made in user state
        .macro  CHKU
        btst    #5,(%sp)
        beq.s   9f
        trap    #15
9:
        .endm
        | the end of a stream, as the handler of the TRAP #2 in front of it
        .macro  TAIL n
        CHKU
        SIG     \n
        jmp     (%a6)
        .endm
        | ask for an interrupt (A2 and D2 are set by the driver), and take the request away in the handler
        .macro  FIRE
        .ifdef  WHOLE
        move.w  %d2,(%a2)
        .else
        move.l  %d2,(%a2)
        .endif
        .endm
        .macro  IRQCLR
        .ifdef  WHOLE
        move.w  #0x0004,INTREQ
        .endif
        .endm
        | what D0 is after the parts with these numbers, in this order
        .macro  EXPSEQ list:vararg
        .set    EXPV,0
        .irp    n,\list
        .set    EXPV,((EXPV<<4)+\n)&0xFFFFFFFF
        .endr
        .endm
        | a stream's description: the stream, its length, flags (1: the page V is made invalid for the user
        | before the case), D0 and D1 at its end; then its parts (start, 0 supervisor or 1 user) and the vectors
        | it wants (number, the handler's place in the stream), each list ended by -1
        .macro  DHEAD k, flags, d1
        .balign 4
d_\k:   .long   \k
        .word   \k\()_e-\k, \flags
        .long   EXPV, \d1
        .endm
        | a stream that goes to user state by RTE, runs a few words there and takes one exception; the handler
        | is the word behind the instruction and ends the stream
        .macro  EXH k
\k:     SIG     1
        TOU     0x0000, \k\()_u
\k\()_u: SIG    2
        .endm
        .macro  EXT k, vec, flags=0, d1=0
\k\()_t: TAIL   3
\k\()_e:
        .set    EXPV,0x123
        DHEAD   \k, \flags, \d1
        .word   0,0, \k\()_u-\k,1, \k\()_t-\k,0, -1
        .word   \vec,\k\()_t-\k, -1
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
        .word   0x4EF9                  | jmp main, with the address in full (the assembler would make it a branch)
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
        move.l  #h_poison,VT+47*4
        lea     VT,%a0
        movec   %a0,%vbr
        .ifdef  WHOLE
        move.w  #0x7FFF,INTENA
        move.w  #0x7FFF,INTREQ
        move.w  #0xC004,INTENA          | the software interrupt, level 1
        .ifdef  STRICT
        move.b  #0x00,ACFG+0x4A         | the fast RAM board to $200000 and the control board to $E90000
        move.b  #0x20,ACFG+0x48
        move.b  #0x90,ACFG+0x4A
        move.b  #0xE9,ACFG+0x48
        move.w  #0x5A01,CTL+0xF00A      | its mode register: the instruction cache does what CACR says
        moveq   #8,%d0                  | STRICT=1: cleared and off for the whole run
        movec   %d0,%cacr
        .endif
        .endif
        move.l  #0xC0DE0001,V
        | the two trees: every 16 MB onto itself, the 16 MB at RAMB by 256 KB, the 256 KB at X by pages
        lea     UA,%a0
        bsr     mktab
        lea     SA,%a0
        bsr     mktab
        move.l  #X+PD,SC+AIX*4
        move.l  #X+0x1000+PD,SC+AIX*4+4
        lea     rootu,%a0
        pmove   (%a0),%crp
        lea     roots,%a0
        pmove   (%a0),%srp
        clr.l   v_cnt
        clr.l   v_map
        .ifdef  MAP0
        move.l  #MAP0,v_map             | (MAP0=n: only the mappings from n on)
        .endif
        .ifdef  KEEPON
        clr.l   v_fails
        lea     v_fk,%a0
        moveq   #95,%d0
1:      clr.l   (%a0)+
        dbra    %d0,1b
        .endif

maploop:
        bsr     setmap
        .ifndef WHOLE
        bsr     dump
        .endif
        move.l  #kinds,v_kp
        clr.l   v_kn
kindloop:
        movea.l v_kp,%a0
        move.l  (%a0)+,%d0
        beq     nextmap
        move.l  %a0,v_kp
        move.l  %d0,v_kd
        bsr     poison_all
        movea.l v_kd,%a2
        move.l  #0x1000-6,%d5
        moveq   #0,%d0
        move.w  4(%a2),%d0
        sub.l   %d0,%d5
        move.l  %d5,v_off
offloop:
        clr.l   v_tl
        movea.l v_kd,%a2
        bsr     install
tlloop: | ---- one case
        movea.l v_kd,%a2
        btst    #0,7(%a2)               | the page V invalid for the user again, and no entry of it left
        beq.s   1f
        clr.l   UC+VIX*4
        lea     V,%a0
        pflush  #0,#0,(%a0)
1:      move.l  v_tl,%d0
        beq.s   t_all
        subq.l  #1,%d0
        beq.s   t_go
        subq.l  #1,%d0
        beq.s   t_usr
        lea     X,%a0                   | the supervisor's program entries of the two pages
        pflush  #6,#7,(%a0)
        lea     X+0x1000,%a0
        pflush  #6,#7,(%a0)
        bra.s   t_go
t_usr:  lea     X,%a0                   | the user's
        pflush  #2,#7,(%a0)
        lea     X+0x1000,%a0
        pflush  #2,#7,(%a0)
        bra.s   t_go
t_all:  pflusha
t_go:   lea     MSTK,%a0
        movec   %a0,%msp
        lea     USTK,%a0
        move.l  %a0,%usp
        moveq   #0,%d0
        moveq   #0,%d1
        moveq   #0,%d3
        lea     UC+VIX*4,%a1
        movea.l #V+PD,%a3
        lea     V,%a4
        lea     scratch,%a5
        clr.l   (%a5)
        lea     case_done,%a6
        .ifdef  WHOLE
        move.l  #0x8004,%d2
        lea     INTREQ,%a2
        .else
        move.l  v_cnt,%d2               | the interrupt comes 0 to 45 clocks after it is asked for
        andi.l  #15,%d2
        mulu.w  #3,%d2
        ori.l   #0x01000000,%d2
        lea     DEV+16,%a2
        .endif
        lea     STK,%sp
        movea.l #X,%a0
        adda.l  v_off,%a0
        .ifdef  STRICT
        .if     STRICT == 2             | STRICT=2: on, and emptied before every case
        moveq   #9,%d7
        movec   %d7,%cacr
        .endif
        .endif
        jmp     (%a0)
case_done:
        move.w  #0x2700,%sr
        lea     STK,%sp
        .ifdef  WHOLE
        move.w  #0x0004,INTREQ
        .else
        clr.l   DEV+16
        .endif
        movea.l v_kd,%a2
        moveq   #1,%d7
        cmp.l   8(%a2),%d0
        bne     fail
        moveq   #4,%d7
        cmp.l   12(%a2),%d1
        bne     fail
case_next:
        addq.l  #1,v_cnt
        addq.l  #1,v_tl
        cmpi.l  #4,v_tl
        bne     tlloop
        bsr     unvec
        addq.l  #2,v_off
        cmpi.l  #0x1000,v_off
        bls     offloop
        addq.l  #1,v_kn
        bra     kindloop
nextmap:
        addq.l  #1,v_map
        cmpi.l  #3,v_map
        bne     maploop
        .ifdef  WHOLE
        .ifdef  KEEPON
        lea     v_fk,%a3                | a line for each mapping: the failed cases of each kind
        moveq   #2,%d6
1:      moveq   #31,%d5
2:      move.l  (%a3)+,%d0
        bsr     chex
        dbra    %d5,2b
        move.w  #0x10A,SERDAT
        dbra    %d6,1b
        move.l  v_fails,%d7
        cmpi.l  #0xFFFF,%d7
        bls.s   3f
        move.l  #0xFFFF,%d7
3:      move.w  %d7,BENCH+4
4:      bra.s   4b
        .endif
        move.w  #0,BENCH+4
        .else
        move.b  #0,DEV+3
        move.l  v_cnt,%d0
        bsr     phex
        move.b  #10,DEV
        move.l  #0,DEV+4
        .endif
1:      bra.s   1b

| ---- failures
h_poison:
        moveq   #2,%d7
        bra.s   fail
h_unexp:
        moveq   #3,%d7
fail:   move.w  #0x2700,%sr
        .ifdef  KEEPON
        lea     STK,%sp                 | count the case and go on with the next
        move.w  #0x0004,INTREQ
        addq.l  #1,v_fails
        move.l  v_map,%d0
        lsl.l   #5,%d0
        add.l   v_kn,%d0
        lea     v_fk,%a0
        addq.l  #1,(%a0,%d0.l*4)
        bra     case_next
| D0 as four digits and a blank on the console
chex:   moveq   #3,%d2
        swap    %d0
1:      rol.l   #4,%d0
        move.w  %d0,%d1
        andi.w  #15,%d1
        cmpi.w  #10,%d1
        bcs.s   2f
        addq.w  #7,%d1
2:      addi.w  #0x130,%d1
        move.w  %d1,SERDAT
        dbra    %d2,1b
        move.w  #0x120,SERDAT
        rts
        .endif
        .ifdef  WHOLE
        subq.l  #1,%d7
        moveq   #14,%d2
        lsl.l   %d2,%d7
        move.l  v_map,%d2
        moveq   #12,%d3
        lsl.l   %d3,%d2
        or.l    %d2,%d7
        move.l  v_tl,%d2
        moveq   #10,%d3
        lsl.l   %d3,%d2
        or.l    %d2,%d7
        move.l  v_kn,%d2
        lsl.l   #5,%d2
        or.l    %d2,%d7
        move.l  v_off,%d2
        lsr.l   #1,%d2
        andi.l  #31,%d2
        or.l    %d2,%d7
        bne.s   1f
        moveq   #-1,%d7                 | (never 0: that is "passed")
1:      move.w  %d7,BENCH+4
2:      bra.s   2b
        .else
        move.l  %d1,%d6
        move.l  %d0,%d5
        move.b  #0,DEV+3
        move.b  #'F',DEV
        move.b  #' ',DEV
        move.l  %d5,%d0                 | D0, D1, then four long words of the stack
        bsr     phex
        move.l  %d6,%d0
        bsr     phex
        moveq   #3,%d4
3:      move.l  (%sp)+,%d0
        bsr     phex
        dbra    %d4,3b
        move.b  #10,DEV
        moveq   #28,%d2
        lsl.l   %d2,%d7
        move.l  v_map,%d2
        moveq   #26,%d3
        lsl.l   %d3,%d2
        or.l    %d2,%d7
        move.l  v_tl,%d2
        moveq   #24,%d3
        lsl.l   %d3,%d2
        or.l    %d2,%d7
        move.l  v_kn,%d2
        swap    %d2
        or.l    %d2,%d7
        or.l    v_off,%d7
        move.l  %d7,DEV+4
2:      bra.s   2b
        .endif

| ---- the tables of one tree at A0
mktab:  movea.l %a0,%a1
        moveq   #PD,%d0
1:      move.l  %d0,(%a1)+
        addi.l  #0x01000000,%d0
        bcc.s   1b
        move.l  %a1,%d0                 | (A1 is the tree's table of 256 KB steps)
        ori.b   #0x0A,%d0
        move.l  %d0,(RAMB>>24)*4(%a0)
        move.l  #RAMB+PD,%d0
        moveq   #63,%d1
2:      move.l  %d0,(%a1)+
        addi.l  #0x40000,%d0
        dbra    %d1,2b
        move.l  %a1,%d0                 | (and now its table of pages)
        ori.b   #0x0A,%d0
        move.l  %d0,0x400+((X-RAMB)>>18)*4(%a0)
        move.l  #X+PD,%d0
        moveq   #63,%d1
3:      move.l  %d0,(%a1)+
        addi.l  #0x1000,%d0
        dbra    %d1,3b
        rts

| ---- the mapping v_map: the physical pages of X for each state, and translation on
setmap: move.l  v_map,%d0
        lsl.l   #3,%d0
        lea     maptab,%a0
        adda.l  %d0,%a0
        move.l  (%a0)+,%d1
        move.l  (%a0),%d2
        move.l  %d1,v_psp
        move.l  %d2,v_pup
        move.l  %d1,v_ps
        move.l  %d2,v_pu
        cmpi.l  #X,%d1
        bne.s   1f
        move.l  #AX,v_ps
1:      cmpi.l  #X,%d2
        bne.s   2f
        move.l  #AX,v_pu
2:
        ori.b   #PD,%d1
        ori.b   #PD,%d2
        move.l  %d1,SC
        move.l  %d2,UC
        addi.l  #0x1000,%d1
        addi.l  #0x1000,%d2
        move.l  %d1,SC+4
        move.l  %d2,UC+4
        lea     tcv,%a0
        pmove   (%a0),%tc
        pflusha
        rts

| ---- all four physical pairs of pages full of TRAP #15
poison_all:
        lea     AX,%a0
        bsr.s   1f
        lea     PB,%a0
        bsr.s   1f
        lea     PC2,%a0
1:      move.w  #0x7FF,%d0
        move.l  #POISON*0x10001,%d1
2:      move.l  %d1,(%a0)+
        dbra    %d0,2b
        rts

| ---- the stream of the description at A2 to X + v_off: TRAP #15 around it in both states' pages, each part
| into its state's pages, and the vectors
install:
        movem.l %d0-%d4/%a0-%a1/%a3-%a5,-(%sp)
        move.l  v_off,%d3
        moveq   #0,%d4
        move.w  4(%a2),%d4              | the stream's length
        movea.l v_ps,%a0
        bsr     window
        movea.l v_pu,%a0
        bsr     window
        lea     16(%a2),%a1
1:      move.w  (%a1)+,%d0              | a part's start
        bmi.s   4f
        move.w  (%a1)+,%d1              | its state
        move.w  (%a1),%d2               | its end: the next part's start, or the stream's end
        bpl.s   2f
        move.w  %d4,%d2
2:      movea.l v_ps,%a4
        tst.w   %d1
        beq.s   3f
        movea.l v_pu,%a4
3:      adda.l  %d3,%a4
        adda.w  %d0,%a4
        movea.l (%a2),%a3
        adda.w  %d0,%a3
        sub.w   %d0,%d2
        lsr.w   #1,%d2
        subq.w  #1,%d2
5:      move.w  (%a3)+,(%a4)+
        dbra    %d2,5b
        bra.s   1b
4:      move.w  (%a1)+,%d0              | a vector
        bmi.s   6f
        moveq   #0,%d1
        move.w  (%a1)+,%d1
        add.l   %d3,%d1
        addi.l  #X,%d1
        lea     VT,%a0
        move.l  %d1,(%a0,%d0.w*4)
        bra.s   4b
6:      movem.l (%sp)+,%d0-%d4/%a0-%a1/%a3-%a5
        rts
| (TRAP #15 from 32 bytes below the stream to 32 bytes behind it, in the pages at A0)
window: adda.l  %d3,%a0
        lea     -32(%a0),%a0
        move.w  %d4,%d0
        lsr.w   #1,%d0
        addi.w  #31,%d0
7:      move.w  #POISON,(%a0)+
        dbra    %d0,7b
        rts
| ---- the stream's vectors back to "nobody asked for it"
unvec:  movea.l v_kd,%a2
        lea     16(%a2),%a1
1:      tst.w   (%a1)+
        bpl.s   1b
2:      move.w  (%a1)+,%d0
        bmi.s   3f
        addq.l  #2,%a1
        lea     VT,%a0
        move.l  #h_unexp,(%a0,%d0.w*4)
        bra.s   2b
3:      rts

        .ifndef WHOLE
| ---- D0 as eight digits and a blank
phex:   movem.l %d1-%d2,-(%sp)
        moveq   #7,%d2
1:      rol.l   #4,%d0
        move.b  %d0,%d1
        andi.b  #15,%d1
        cmpi.b  #10,%d1
        bcs.s   2f
        addq.b  #7,%d1
2:      addi.b  #'0',%d1
        move.b  %d1,DEV
        dbra    %d2,1b
        move.b  #' ',DEV
        movem.l (%sp)+,%d1-%d2
        rts
| ---- for the reference model (tb/mmu30/us_model.py), on channel 1: "R" the registers; "T" a long word of the
| tables (all of them for the first mapping, then the two tables of pages); "X" a function code, a logical
| address and the physical address this program puts that state's code at (or expects, for the other lines)
dump:   move.b  #1,DEV+3
        move.b  #'R',DEV
        move.b  #' ',DEV
        move.l  tcv,%d0
        bsr     phex
        move.l  rootu,%d0
        bsr     phex
        move.l  rootu+4,%d0
        bsr     phex
        move.l  roots,%d0
        bsr     phex
        move.l  roots+4,%d0
        bsr     phex
        move.b  #10,DEV
        lea     UA,%a0
        bsr     dtree
        lea     SA,%a0
        bsr     dtree
        lea     xtab,%a3
1:      move.l  (%a3)+,%d3              | the function code; 0 ends the list
        beq.s   4f
        move.l  (%a3)+,%d4              | the logical address
        move.l  (%a3)+,%d5              | the physical: an address, or 1 the supervisor's pages, 2 the user's
        cmpi.l  #2,%d5
        bhi.s   3f
        bne.s   2f
        move.l  v_pup,%d5
        bra.s   5f
2:      move.l  v_psp,%d5
5:      add.l   %d4,%d5
        subi.l  #X,%d5
3:      move.b  #'X',DEV
        move.b  #' ',DEV
        move.l  %d3,%d0
        bsr     phex
        move.l  %d4,%d0
        bsr     phex
        move.l  %d5,%d0
        bsr     phex
        move.b  #10,DEV
        bra.s   1b
4:      move.b  #0,DEV+3
        rts
dtree:  move.w  #0x180-1,%d3            | 256 + 64 + 64 long words
        tst.l   v_map
        beq.s   1f
        lea     0x500(%a0),%a0
        moveq   #63,%d3
1:      move.b  #'T',DEV
        move.b  #' ',DEV
        move.l  %a0,%d0
        bsr     phex
        move.l  (%a0)+,%d0
        bsr     phex
        move.b  #10,DEV
        dbra    %d3,1b
        rts
        .balign 4
xtab:   .long   6,X,1, 6,X+0x1000,1, 6,X+0x1FFE,1, 2,X,2, 2,X+0x1000,2, 2,X+0x1FFE,2
        .long   5,X,1, 1,X+0x1000,2                             | (data spaces go with their state's root too)
        .long   6,PB,PB, 2,PB,PB, 6,PC2+0x1000,PC2+0x1000, 2,PC2+0x1000,PC2+0x1000
        .long   6,AX,X, 5,AX+0x1FFC,X+0x1FFC
        .long   6,main,main, 2,main,main, 5,VT,VT, 5,STK-4,STK-4, 1,USTK-4,USTK-4, 5,V,V, 1,DEV,DEV, 5,DEV,DEV
        .long   0
        .endif

        .balign 4
maptab: .long   X,PB, PB,X, PB,PC2
rootu:  .long   0x80000002,UA
roots:  .long   0x80000002,SA
tcv:    .long   0x82C08660              | E and SRE; pages of 4 KB; 8, 6 and 6 index bits

| ================================================================================================================
| The streams.  Each starts in supervisor state at its first word (SR $2700, the interrupt stack) with D0 = D1 =
| D3 = 0, A6 = the driver's "the case is over", A5 = a long word of zero, A4 = the page V, A1 and A3 = the place
| and the value of V's descriptor in the user's tables, A2 and D2 = what FIRE needs.  It ends in supervisor state
| with JMP (A6).  Position independent: a stream is copied to wherever the case wants it.
| ================================================================================================================

| ---- MOVE to SR: an immediate, a register, memory.  The words behind it are the user's.
k_msri: SIG     1
        move.w  #0x0000,%sr
k_msri_u: SIG   2
        SIG     3
        trap    #2
k_msri_t: TAIL  4
k_msri_e:
        EXPSEQ  1,2,3,4
        DHEAD   k_msri, 0, 0
        .word   0,0, k_msri_u-k_msri,1, k_msri_t-k_msri,0, -1
        .word   34,k_msri_t-k_msri, -1

k_msrd: SIG     1
        move.w  %d3,%sr
k_msrd_u: SIG   2
        SIG     3
        trap    #2
k_msrd_t: TAIL  4
k_msrd_e:
        EXPSEQ  1,2,3,4
        DHEAD   k_msrd, 0, 0
        .word   0,0, k_msrd_u-k_msrd,1, k_msrd_t-k_msrd,0, -1
        .word   34,k_msrd_t-k_msrd, -1

k_msrm: SIG     1
        move.w  (%a5),%sr
k_msrm_u: SIG   2
        SIG     3
        trap    #2
k_msrm_t: TAIL  4
k_msrm_e:
        EXPSEQ  1,2,3,4
        DHEAD   k_msrm, 0, 0
        .word   0,0, k_msrm_u-k_msrm,1, k_msrm_t-k_msrm,0, -1
        .word   34,k_msrm_t-k_msrm, -1

| ---- ANDI to SR and EORI to SR
k_andi: SIG     1
        andi.w  #0xDFFF,%sr
k_andi_u: SIG   2
        SIG     3
        trap    #2
k_andi_t: TAIL  4
k_andi_e:
        EXPSEQ  1,2,3,4
        DHEAD   k_andi, 0, 0
        .word   0,0, k_andi_u-k_andi,1, k_andi_t-k_andi,0, -1
        .word   34,k_andi_t-k_andi, -1

k_eori: SIG     1
        eori.w  #0x2000,%sr
k_eori_u: SIG   2
        SIG     3
        trap    #2
k_eori_t: TAIL  4
k_eori_e:
        EXPSEQ  1,2,3,4
        DHEAD   k_eori, 0, 0
        .word   0,0, k_eori_u-k_eori,1, k_eori_t-k_eori,0, -1
        .word   34,k_eori_t-k_eori, -1

| ---- the four instructions when they leave the supervisor bit set (ORI to SR cannot clear it): the words
| behind them are the supervisor's
k_stay: SIG     1
        ori.w   #0x1000,%sr
        SIG     2
        move.w  #0x2700,%sr
        SIG     3
        andi.w  #0xF8FF,%sr
        SIG     4
        eori.w  #0x0700,%sr
        SIG     5
        jmp     (%a6)
k_stay_e:
        EXPSEQ  1,2,3,4,5
        DHEAD   k_stay, 0, 0
        .word   0,0, -1
        .word   -1

| ---- RTE to the word behind itself: a frame of format 0, of format 2, and a throwaway frame (format 1) on the
| interrupt stack with the real frame on the master stack
k_rte0: SIG     1
        TOU     0x0000, k_rte0_u
k_rte0_u: SIG   2
        SIG     3
        trap    #2
k_rte0_t: TAIL  4
k_rte0_e:
        EXPSEQ  1,2,3,4
        DHEAD   k_rte0, 0, 0
        .word   0,0, k_rte0_u-k_rte0,1, k_rte0_t-k_rte0,0, -1
        .word   34,k_rte0_t-k_rte0, -1

k_rte2: SIG     1
        clr.l   -(%sp)
        move.w  #0x2000,-(%sp)
        pea     k_rte2_u(%pc)
        clr.w   -(%sp)
        rte
k_rte2_u: SIG   2
        SIG     3
        trap    #2
k_rte2_t: TAIL  4
k_rte2_e:
        EXPSEQ  1,2,3,4
        DHEAD   k_rte2, 0, 0
        .word   0,0, k_rte2_u-k_rte2,1, k_rte2_t-k_rte2,0, -1
        .word   34,k_rte2_t-k_rte2, -1

k_rte1: SIG     1
        move.w  #0x3700,%sr             | the master stack
        clr.w   -(%sp)
        pea     k_rte1_u(%pc)
        clr.w   -(%sp)
        move.w  #0x2700,%sr             | the interrupt stack
        move.w  #0x1000,-(%sp)
        pea     k_rte1_u(%pc)
        move.w  #0x3700,-(%sp)
        rte
k_rte1_u: SIG   2
        SIG     3
        trap    #2
k_rte1_t: TAIL  4
k_rte1_e:
        EXPSEQ  1,2,3,4
        DHEAD   k_rte1, 0, 0
        .word   0,0, k_rte1_u-k_rte1,1, k_rte1_t-k_rte1,0, -1
        .word   34,k_rte1_t-k_rte1, -1

| ---- STOP with a user's SR: the interrupt that ends it is taken from user state, and its RTE comes back to the
| word behind STOP, which is the user's
k_stop: SIG     1
        FIRE
        stop    #0x0000
k_stop_u: SIG   3
        SIG     4
        trap    #2
k_stop_t: TAIL  5
k_stop_i: CHKU
        IRQCLR
        SIG     2
        rte
k_stop_e:
        EXPSEQ  1,2,3,4,5
        DHEAD   k_stop, 0, 0
        .word   0,0, k_stop_u-k_stop,1, k_stop_t-k_stop,0, -1
        .word   34,k_stop_t-k_stop, 25,k_stop_i-k_stop, -1

| ---- an interrupt in user state, wherever it falls (the bench's count of clocks changes from case to case):
| the handler is the supervisor's code of the same page and comes back by RTE
k_irq:  SIG     1
        TOU     0x0000, k_irq_u
k_irq_u: FIRE
        SIG     2
        SIG     3
1:      tst.l   %d1
        beq.s   1b
        SIG     4
        trap    #2
k_irq_t: TAIL   5
k_irq_i: CHKU
        IRQCLR
        addq.l  #1,%d1
        rte
k_irq_e:
        EXPSEQ  1,2,3,4,5
        DHEAD   k_irq, 0, 1
        .word   0,0, k_irq_u-k_irq,1, k_irq_t-k_irq,0, -1
        .word   34,k_irq_t-k_irq, 25,k_irq_i-k_irq, -1

| the same with M set in the user's SR: the frame is on the master stack and a throwaway frame on the interrupt
| stack, so the handler's RTE loads SR twice
k_irqm: SIG     1
        TOU     0x1000, k_irqm_u
k_irqm_u: FIRE
        SIG     2
        SIG     3
1:      tst.l   %d1
        beq.s   1b
        SIG     4
        trap    #2
k_irqm_t: TAIL  5
k_irqm_i: IRQCLR
        addq.l  #1,%d1
        rte
k_irqm_e:
        EXPSEQ  1,2,3,4,5
        DHEAD   k_irqm, 0, 1
        .word   0,0, k_irqm_u-k_irqm,1, k_irqm_t-k_irqm,0, -1
        .word   34,k_irqm_t-k_irqm, 25,k_irqm_i-k_irqm, -1

| ---- trace: T1 (after one instruction of the user's), and T0 (at a change of flow).  The handler clears the
| bit in the frame and returns.
k_trc1: SIG     1
        TOU     0x8000, k_trc1_u
k_trc1_u: addq.l #1,%d1
        SIG     3
        trap    #2
k_trc1_t: TAIL  4
k_trc1_h: CHKU
        bclr    #7,(%sp)
        SIG     2
        rte
k_trc1_e:
        EXPSEQ  1,2,3,4
        DHEAD   k_trc1, 0, 1
        .word   0,0, k_trc1_u-k_trc1,1, k_trc1_t-k_trc1,0, -1
        .word   34,k_trc1_t-k_trc1, 9,k_trc1_h-k_trc1, -1

k_trc0: SIG     1
        TOU     0x4000, k_trc0_u
k_trc0_u: SIG   2
        bra.s   1f
        trap    #15
1:      SIG     4
        trap    #2
k_trc0_t: TAIL  5
k_trc0_h: CHKU
        bclr    #6,(%sp)
        SIG     3
        rte
k_trc0_e:
        EXPSEQ  1,2,3,4,5
        DHEAD   k_trc0, 0, 0
        .word   0,0, k_trc0_u-k_trc0,1, k_trc0_t-k_trc0,0, -1
        .word   34,k_trc0_t-k_trc0, 9,k_trc0_h-k_trc0, -1

| ---- a TRAP from user state whose handler returns behind it, into the user's code
k_tret: SIG     1
        TOU     0x0000, k_tret_u
k_tret_u: SIG   2
        trap    #3
        SIG     4
        trap    #2
k_tret_t: TAIL  5
k_tret_h: CHKU
        SIG     3
        rte
k_tret_e:
        EXPSEQ  1,2,3,4,5
        DHEAD   k_tret, 0, 0
        .word   0,0, k_tret_u-k_tret,1, k_tret_t-k_tret,0, -1
        .word   34,k_tret_t-k_tret, 35,k_tret_h-k_tret, -1

| ---- a bus error of the MMU in user state (a read of a page that is invalid for the user); the handler, on the
| supervisor's side of the page, makes the descriptor valid, empties the translation cache and returns: the
| long frame, and the read is made again
k_bret: SIG     1
        TOU     0x0000, k_bret_u
k_bret_u: SIG   2
        move.l  (%a4),%d1
        SIG     4
        trap    #2
k_bret_t: TAIL  5
k_bret_h: CHKU
        move.l  %a3,(%a1)
        pflusha
        SIG     3
        rte
k_bret_e:
        EXPSEQ  1,2,3,4,5
        DHEAD   k_bret, 1, 0xC0DE0001
        .word   0,0, k_bret_u-k_bret,1, k_bret_t-k_bret,0, -1
        .word   34,k_bret_t-k_bret, 2,k_bret_h-k_bret, -1

| ---- there and back three times, each handler the word behind its TRAP
k_pp:   SIG     1
        move.w  #0x0000,%sr
k_pp_u1: SIG    2
        trap    #2
k_pp_s2: CHKU
        SIG     3
        andi.w  #0xDFFF,%sr
k_pp_u2: SIG    4
        trap    #3
k_pp_s3: CHKU
        SIG     5
        TOU     0x0000, k_pp_u3
k_pp_u3: SIG    6
        trap    #4
k_pp_s4: TAIL   7
k_pp_e:
        EXPSEQ  1,2,3,4,5,6,7
        DHEAD   k_pp, 0, 0
        .word   0,0, k_pp_u1-k_pp,1, k_pp_s2-k_pp,0, k_pp_u2-k_pp,1, k_pp_s3-k_pp,0, k_pp_u3-k_pp,1, k_pp_s4-k_pp,0, -1
        .word   34,k_pp_s2-k_pp, 35,k_pp_s3-k_pp, 36,k_pp_s4-k_pp, -1

| ---- one exception each from user state, the handler the word behind the instruction
        EXH     x_trap
        trap    #2
        EXT     x_trap, 34

        EXH     x_trpv
        ori.b   #2,%ccr
        trapv
        EXT     x_trpv, 7

        EXH     x_trpc
        trapt
        EXT     x_trpc, 7

        EXH     x_chk
        moveq   #-1,%d1
        chk.w   %d3,%d1
        EXT     x_chk, 6, 0, -1

        EXH     x_div
        divu.w  %d3,%d1
        EXT     x_div, 5

        EXH     x_ill
        illegal
        EXT     x_ill, 4

        EXH     x_la
        .word   0xA000
        EXT     x_la, 10

        EXH     x_lf                    | PFLUSHA in user state: privileged (docs/MMU_SPEC.md section 3)
        .word   0xF000,0x2400
        EXT     x_lf, 8

        EXH     x_priv
        move.w  #0x2700,%sr
        EXT     x_priv, 8

        EXH     x_rteu                  | RTE and STOP in user state: privileged, and they change nothing
        rte
        EXT     x_rteu, 8

        EXH     x_stpu
        stop    #0x2700
        EXT     x_stpu, 8

        EXH     x_aerr                  | a jump to an odd address
        .word   0x4EFA,0x0003
        EXT     x_aerr, 3

        EXH     x_berr                  | a read of the page that is invalid for the user
        tst.l   (%a4)
        EXT     x_berr, 2, 1

        .balign 4
kinds:  .long   d_k_msri, d_k_msrd, d_k_msrm, d_k_andi, d_k_eori, d_k_stay, d_k_rte0, d_k_rte2, d_k_rte1
        .long   d_k_stop, d_k_irq, d_k_irqm, d_k_trc1, d_k_trc0, d_k_tret, d_k_bret, d_k_pp
        .long   d_x_trap, d_x_trpv, d_x_trpc, d_x_chk, d_x_div, d_x_ill, d_x_la, d_x_lf, d_x_priv, d_x_rteu
        .long   d_x_stpu, d_x_aerr, d_x_berr
        .long   0
        .balign 4
image_end:
        .long   0
