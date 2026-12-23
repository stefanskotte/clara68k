| Directed test of bus error, address error, the bus fault frames, RTE of
| them, and the double bus fault (S4e).  It runs on the core (tb/tb_core -x)
| and its log is compared with tests/directed/berr.exp, which was written
| from docs/SPEC.md (docs/spec/exceptions.md 3.2, 3.3, 5.5, 6.3, 7.6) and
| the choices docs/ARCH.md section 15 records.
|
| Test devices (tb/tb_core.cpp): data accesses to the region R end with a
| bus error while FAULTD is not zero, instruction fetches there while
| FAULTI is not zero (255: always; $81: the next write only; other numbers
| count down per fault).
| When the core halts and ONHALT is set, the bench counts the halt in
| HALTS, clears the three devices and resets the core; the program then
| starts again and continues at the phase stored in PHASE.
|
| The bus fault handler logs: tag, its own SR, the stacked SR, the stacked
| PC less 'hbase', the format word (and 'fmask'), the special status word,
| and for a data fault the fault address, for a write also the data output
| buffer.  What it does then depends on 'hmode':
|   0  return (the cycle is run again, or the instruction restarted)
|   1  clear DF, set the stacked PC to 'hcont', return
|   2  do the write itself (the data plus one, as a word), clear DF, return
|   3  spoil the version number of the long frame, return (format error)
|   4  put $CAFE0001 in the data input buffer, clear DF, return
|   5  log the tag only, return (where the frame and its PC depend on timing)
|   6  make the region fault always, return (RTE cannot load the frame: halt)

        .equ    IRQ,    0x08000300
        .equ    IMODE,  0x08000301
        .equ    FAULTD, 0x08000304
        .equ    FAULTI, 0x08000305
        .equ    ONHALT, 0x08000306
        .equ    HALTS,  0x08000307
        .equ    LOGA,   0x08020000
        .equ    USTACK, 0x0802C000
        .equ    PHASE,  0x0802F000
        .equ    LOGP,   0x0802F004
        .equ    R,      0x08038000

        .macro  MARK n
        move.l  #0x4D000000+\n,(%a6)+
        .endm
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
        move.w  #0x2700,%sr
        movec   %vbr,%d0        | (S-final) reset clears VBR: checked on the runs after a halt
        move.l  %d0,vbr0
        lea     vtab,%a0
        move.w  #255,%d0
        lea     unexp,%a1
1:      move.l  %a1,(%a0)+
        dbra    %d0,1b
        lea     vtab,%a0
        move.l  #h_bus,2*4(%a0)
        move.l  #h_adr,3*4(%a0)
        move.l  #h_fmt,14*4(%a0)
        move.l  #h_trap0,32*4(%a0)
        move.l  #h_trace,9*4(%a0)
        move.l  #h_irq,25*4(%a0)
        clr.b   IMODE
        movec   %a0,%vbr
        lea     USTACK,%a0
        move.l  %a0,%usp
        move.w  #0xFFFF,fmask
        clr.w   hmode
        tst.l   PHASE
        beq     first
        movea.l LOGP,%a6
        moveq   #0,%d0
        move.b  HALTS,%d0
        tst.l   vbr0
        beq.s   1f
        or.l    #0xBAD00000,%d0 | VBR survived the reset
1:      move.l  %d0,(%a6)+
        cmpi.l  #1,PHASE
        beq     phase2
        cmpi.l  #2,PHASE
        beq     phase3
        bra     finish
first:  lea     LOGA,%a6

| ---- 1: read of a long word with (An)+: long frame, the instruction runs again
        MARK    1
        move.l  #0x11223344,R+0x100
        lea     R+0x100,%a0
        moveq   #0,%d0
        move.l  #t1,hbase
        move.b  #1,FAULTD
t1:     move.l  (%a0)+,%d0
        move.l  %a0,(%a6)+
        move.l  %d0,(%a6)+

| ---- 2: read of a byte in user state
        MARK    2
        move.b  #0x5A,R+0x110
        lea     R+0x100,%a0
        moveq   #0,%d0
        move.l  #t2,hbase
        move.b  #1,FAULTD
        GOSR    0x0000, t2
t2:     move.b  0x10(%a0),%d0
        trap    #0
        move.l  %d0,(%a6)+

| ---- 3: write of a word: the write is run again by RTE
        MARK    3
        move.w  #0xEFFF,fmask
        lea     R+0x200,%a0
        lea     scratch,%a1
        clr.w   (%a0)
        move.l  #0xBEEF,%d1
        move.l  #t3n,hbase
        move.b  #1,FAULTD
        move.w  %d1,(%a0)
t3n:    tst.w   (%a1)
        moveq   #0,%d0
        move.w  (%a0),%d0
        move.l  %d0,(%a6)+

| ---- 4: write of a word, completed by the handler: RTE must not run it again
        MARK    4
        move.w  #2,hmode
        clr.w   (%a0)
        move.l  #t4n,hbase
        move.b  #1,FAULTD
        move.w  %d1,(%a0)
t4n:    tst.w   (%a1)
        moveq   #0,%d0
        move.w  (%a0),%d0
        move.l  %d0,(%a6)+
        clr.w   hmode
        move.w  #0xFFFF,fmask

| ---- 5: TAS (read-modify-write), fault on its read
        MARK    5
        lea     R+0x300,%a0
        move.b  #0x01,(%a0)
        move.l  #t5,hbase
        move.b  #1,FAULTD
t5:     tas     (%a0)
        move.w  %sr,%d0
        move.w  %d0,(%a6)+
        clr.b   (%a6)+
        move.b  (%a0),(%a6)+

| ---- 6: MOVEM from memory, fault on the second long word
        MARK    6
        lea     R-4,%a0
        move.l  #1,(%a0)
        move.l  #2,4(%a0)
        move.l  #3,8(%a0)
        moveq   #0,%d1
        moveq   #0,%d2
        moveq   #0,%d3
        move.l  #t6,hbase
        move.b  #1,FAULTD
t6:     movem.l (%a0)+,%d1-%d3
        move.l  %a0,(%a6)+
        move.l  %d1,(%a6)+
        move.l  %d2,(%a6)+
        move.l  %d3,(%a6)+

| ---- 7: MOVEM to memory with -(An), fault on the first long word
        MARK    7
        move.w  #0xEFFF,fmask
        lea     R+4,%a0
        move.l  #0xA1,%d1
        move.l  #0xA2,%d2
        move.l  #0xA3,%d3
        clr.l   R
        clr.l   R-4
        clr.l   R-8
        move.l  #t7,hbase
        move.b  #1,FAULTD
t7:     movem.l %d1-%d3,-(%a0)
        move.l  %a0,(%a6)+
        move.l  R-8,(%a6)+
        move.l  R-4,(%a6)+
        move.l  R,(%a6)+

| ---- 8: TRAP in user state, fault on the first write of its frame
        MARK    8
        move.l  %sp,savesp2
        lea     R+0x1000,%sp
        move.l  #t8,hbase
        GOSR    0x0000, t8u
t8u:    move.b  #1,FAULTD
t8:     trap    #0
        movea.l savesp2,%sp
        move.w  #0xFFFF,fmask

| ---- 9: instruction fetch, the opcode itself: short frame
        MARK    9
        move.l  #0x70554E75,R+0x400             | moveq #$55,d0 ; rts
        moveq   #0,%d0
        move.l  #R+0x400,hbase
        move.b  #1,FAULTI
        jsr     R+0x400
        move.l  %d0,(%a6)+

| ---- 10: instruction fetch, an extension word: long frame
        MARK    10
        move.w  #0x303C,R-2                     | move.w #$1234,d0 ; rts
        move.l  #0x12344E75,R
        moveq   #0,%d0
        move.l  #R-2,hbase
        move.b  #1,FAULTI
        jsr     R-2
        move.l  %d0,(%a6)+

| ---- 23 (S-polish): the opcode is there but the extension word that its indexed mode needs
| for the dispatch is in the pair that faults: short frame at the boundary, PC = the opcode
        MARK    23
        move.w  #0x3230,R-2                     | move.w (0,a0,d0.w),d1 ; rts
        move.l  #0x00004E75,R
        lea     t23d,%a0
        moveq   #0,%d0
        moveq   #0,%d1
        move.l  #R-2,hbase
        move.b  #1,FAULTI
        jsr     R-2
        move.l  %d1,(%a6)+

| ---- 11: a prefetch that faults but is never used: no exception
        MARK    11
        move.l  #0x4E714E75,R-4                 | nop ; rts
        move.b  #255,FAULTI
        jsr     R-4
        clr.b   FAULTI
        MARK    0x111

| ---- 12: address error: JMP and RTS to an odd address; an untaken branch to one.
| (S-polish: as on the 68020 the frame is the long one and is made inside the instruction;
| the stacked PC is the JMP's address plus 2, and the RTS's own address.)
        MARK    12
        move.w  #1,hmode
        move.l  #t12a+1,hbase
        move.l  #t12a,hcont
        lea     t12a,%a0
        jmp     1(%a0)
t12a:   moveq   #1,%d0
        .word   0x6701                          | beq.s to an odd address, not taken
        MARK    0x121
        move.l  #t12b+1,hbase
        move.l  #t12b,hcont
        pea     t12b+1
        rts
t12b:   clr.w   hmode

| ---- 13: the version number of a long frame is wrong: format error, frame intact
        MARK    13
        lea     R+0x100,%a0
        moveq   #0,%d0
        move.w  #3,hmode
        move.l  #t13,hbase
        move.b  #1,FAULTD
t13:    move.l  (%a0),%d0
        move.l  %d0,(%a6)+

| ---- 14: a region that always faults; the handler gives the access up
        MARK    14
        move.w  #1,hmode
        move.l  #t14,hbase
        move.l  #t14n,hcont
        move.b  #255,FAULTD
t14:    tst.l   (%a0)
        MARK    0xBAD
t14n:   clr.b   FAULTD
        clr.w   hmode

| ---- 17: a read the handler does itself: the data input buffer is taken, nothing is read
        MARK    17
        move.w  #4,hmode
        lea     R+0x100,%a0
        moveq   #0,%d0
        move.l  #t17,hbase
        move.b  #255,FAULTD
t17:    move.l  (%a0)+,%d0
        clr.b   FAULTD
        clr.w   hmode
        move.l  %a0,(%a6)+
        move.l  %d0,(%a6)+

| ---- 18: interrupt, fault on the first write of its frame: the frame is of the next
| instruction with the SR as it was; the interrupt is still pending and is taken when
| the bus fault handler is entered
        MARK    18
        move.w  #0xEFFF,fmask
        move.l  %sp,savesp2
        lea     R+0x1000,%sp
        move.w  #0x2700,%sr
        move.b  #1,IRQ
        move.l  #t18n,hbase
        move.b  #1,FAULTD
        move.w  #0x2000,%sr
t18n:   move.w  #0x2700,%sr
        movea.l savesp2,%sp
        move.w  #0xFFFF,fmask

| ---- 19: a traced instruction with a read fault: the fault first, the trace after the rerun
        MARK    19
        lea     R+0x100,%a0
        moveq   #0,%d0
        move.l  #t19,hbase
        move.b  #1,FAULTD
        GOSR    0xA700, t19
t19:    move.l  (%a0)+,%d0
        move.l  %a0,(%a6)+
        move.l  %d0,(%a6)+

| ---- 20: a write fault with only register instructions behind it (where it is taken
| depends on timing; the result must not)
        MARK    20
        move.w  #5,hmode
        lea     R+0x200,%a0
        clr.w   (%a0)
        moveq   #0,%d2
        move.b  #1,FAULTD
        move.w  %d1,(%a0)
        addq.l  #1,%d2
        addq.l  #1,%d2
        addq.l  #1,%d2
        nop
        clr.w   hmode
        moveq   #0,%d0
        move.w  (%a0),%d0
        move.l  %d0,(%a6)+
        move.l  %d2,(%a6)+

| ---- 21: CAS, fault on its write
        MARK    21
        move.w  #0xEFFF,fmask
        lea     R+0x300,%a0
        move.l  #5,(%a0)
        moveq   #5,%d0
        moveq   #9,%d1
        move.l  #t21n,hbase
        move.b  #0x81,FAULTD
        cas.l   %d0,%d1,(%a0)
t21n:   tst.w   (%a1)
        move.l  (%a0),(%a6)+
        move.w  #0xFFFF,fmask

| ---- 15: double bus fault: the supervisor stack always faults
        MARK    15
        move.l  #1,PHASE
        move.l  %a6,LOGP
        move.b  #1,ONHALT
        lea     R+0x1000,%sp
        move.b  #255,FAULTD
        trap    #0
        MARK    0xBAD

| ---- 16: double bus fault: the bus error vector is odd
phase2: MARK    16
        move.l  #2,PHASE
        move.l  %a6,LOGP
        move.b  #1,ONHALT
        move.l  #h_bus+1,vtab+2*4
        move.b  #1,FAULTD
        tst.l   R
        MARK    0xBAD

| ---- 22: a bus error while RTE loads a bus fault frame: halt.  The short frame of a
| write fault taken at a boundary lies across the start of the region, which then begins
| to fault.  (Until S-polish an address error made the short frame; it now has the long
| one, as on the 68020.  The divide is long and uses no bus, so the write's fault arrives
| during it and is taken at the boundary behind it, whatever the wait states.)
phase3: MARK    22
        move.l  #3,PHASE
        move.l  %a6,LOGP
        move.b  #1,ONHALT
        move.w  #6,hmode
        lea     R+0x14,%sp
        move.l  #t22,hbase
        move.l  #0xBEEF,%d1
        moveq   #7,%d2
        move.b  #0x81,FAULTD
        move.w  %d1,R+0x200
        divu.w  #1,%d2
t22:    MARK    0xBAD

finish: MARK    0x999
        move.l  %a6,%d0
        sub.l   #LOGA,%d0
        movea.l savesp,%sp
        movem.l (%sp)+,%d2-%d7/%a2-%a6
        rts

| ---- handlers
h_adr:  move.l  #0xF0000003,(%a6)+
        bra.s   hb1
h_bus:  move.l  #0xF0000002,(%a6)+
hb1:    cmpi.w  #5,hmode
        beq     h_rte
        move.w  %sr,(%a6)+
        move.w  (%sp),(%a6)+
        move.l  2(%sp),%d7
        sub.l   hbase,%d7
        move.l  %d7,(%a6)+
        move.w  6(%sp),%d7
        and.w   fmask,%d7
        move.w  %d7,(%a6)+
        move.w  0xA(%sp),%d7
        move.w  %d7,(%a6)+
        btst    #8,%d7
        beq.s   hb2
        move.l  0x10(%sp),(%a6)+
        btst    #6,%d7
        bne.s   hb2
        move.l  0x18(%sp),(%a6)+
hb2:    move.w  hmode,%d7
        beq.s   hb9
        cmpi.w  #2,%d7
        beq.s   hb_w
        cmpi.w  #3,%d7
        beq.s   hb_v
        cmpi.w  #4,%d7
        beq.s   hb_i
        cmpi.w  #6,%d7
        beq.s   hb_h
        .ifdef  CPU030
        btst    #0,0xA(%sp)
        bne     hb_30
hb_pc:
        .endif
        bclr    #0,0xA(%sp)
        move.l  hcont,2(%sp)
        bra.s   hb9
hb_w:   movea.l 0x10(%sp),%a5
        move.l  0x18(%sp),%d7
        addq.l  #1,%d7
        move.w  %d7,(%a5)
        bclr    #0,0xA(%sp)
        bra.s   hb9
hb_h:   move.l  %a6,LOGP
        move.b  #255,FAULTD
        bra.s   hb9
hb_i:   move.l  #0xCAFE0001,0x2C(%sp)
        bclr    #0,0xA(%sp)
        bra.s   hb9
hb_v:   eori.w  #0xF000,0x36(%sp)
        clr.w   hmode
hb9:
h_rte:  rte

        .ifdef  CPU030
| (S6) A 68030 goes on in the instruction's own words, which its long frame holds, whatever the
| frame's PC says (docs/MMU_SPEC.md section 10.3).  To give a data access inside an instruction
| up, the handler replaces the long frame by a format $0 frame, as a handler for the chip must.
hb_30:  btst    #4,6(%sp)
        beq     hb_pc
        move.w  (%sp),%d7
        lea     84(%sp),%sp
        move.w  %d7,(%sp)
        move.l  hcont,2(%sp)
        clr.w   6(%sp)
        rte
        .endif

h_trace:
        move.l  #0xF0000009,(%a6)+
        move.l  2(%sp),%d7
        sub.l   hbase,%d7
        move.l  %d7,(%a6)+
        move.l  8(%sp),%d7
        sub.l   hbase,%d7
        move.l  %d7,(%a6)+
        andi.w  #0x3FFF,(%sp)
        rte

h_irq:  move.l  #0xF0000019,(%a6)+
        move.w  (%sp),(%a6)+
        move.w  6(%sp),(%a6)+
        clr.b   IRQ
        rte

h_fmt:  move.l  #0xF000000E,(%a6)+
        move.w  (%sp),(%a6)+
        move.w  6(%sp),(%a6)+
        move.l  2(%sp),%d7
        sub.l   #h_rte,%d7
        move.l  %d7,(%a6)+
        eori.w  #0xF000,8+0x36(%sp)
        addq.l  #8,%sp
        rte

h_trap0:
        move.l  #0xF0000020,(%a6)+
        move.w  (%sp),(%a6)+
        move.w  6(%sp),(%a6)+
        move.l  2(%sp),%d7
        sub.l   hbase,%d7
        move.l  %d7,(%a6)+
        ori.w   #0x2000,(%sp)
        rte

unexp:  move.l  #0xEEEEEEEE,(%a6)+
        move.w  6(%sp),(%a6)+
        clr.w   (%a6)+
        bra     finish

        .data
savesp: .long   0
vbr0:   .long   0
savesp2: .long  0
t23d:   .word   0x2323, 0
hbase:  .long   0
hcont:  .long   0
hmode:  .word   0
fmask:  .word   0
scratch: .long  0
        .bss
        .balign 4
vtab:   .space  1024
