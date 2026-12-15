| Directed test of the exception cases where the Musashi oracle departs
| from the manual (docs/spec/exceptions.md 3.9 and 3.10), so the expected
| log is written by hand in exc2.exp instead of taken from Musashi:
|   A  a TRAP under T1: trap processing, then trace processing at once,
|      so the trace handler runs first and returns into the trap handler
|      (Musashi: no trace for the trap)
|   B  format error: the stacked PC is the address of the RTE
|      (Musashi: the address after it)
|   C  trace and an interrupt at the same boundary: trace is processed
|      first, then the interrupt, so the interrupt handler runs first and
|      returns into the trace handler (Musashi: the other order)
|   D  NOP is not traced in change-of-flow mode (T0); ORI to CCR is (WinUAE's
|      cputest settled both; Musashi traces the NOP and not the ORI)
|   E  STOP under T1 loads SR and takes the trace at once, without stopping
|   G  the cache control port: CACR's enable and freeze levels, the clear and
|      clear-entry pulses and CAAR, as the adapter sees them
|   F  level 7 stays requested while its handler lowers the mask to 6: a
|      second level 7 interrupt is taken, by level comparison (UM 6.1.9;
|      Musashi takes none)
|
| Addresses are logged as differences from the expected address (held in
| a register), so the expected log has no addresses in it:
|   A4 expected stacked PC of the trace frame, A3 its instruction address
|   A2 expected stacked PC of the TRAP #3 and format error frames
|   A1 expected stacked PC of the interrupt frame

        .equ    IRQ,    0x08000300
        .equ    IMODE,  0x08000301
        .equ    CPORT,  0x08000308
        .equ    LOGA,   0x08020000

        .macro  MARK n
        move.l  #0x4D000000+\n,(%a6)+
        .endm
        .macro  FRAME tag, exp
        move.w  %sr,%d7
        move.l  #0xF0000000+\tag,(%a6)+
        move.w  %d7,(%a6)+
        move.w  (%sp),(%a6)+
        move.l  2(%sp),%d7
        sub.l   \exp,%d7
        move.l  %d7,(%a6)+
        move.w  6(%sp),(%a6)+
        clr.w   (%a6)+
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
        lea     LOGA,%a6
        move.w  #0x2700,%sr
        lea     vtab,%a0
        move.w  #255,%d0
        lea     unexp,%a1
1:      move.l  %a1,(%a0)+
        dbra    %d0,1b
        lea     vtab,%a0
        move.l  #h_trace,9*4(%a0)
        move.l  #h_fmt,14*4(%a0)
        move.l  #h_av3,27*4(%a0)
        move.l  #h_trap3,35*4(%a0)
        move.l  #h_av7,31*4(%a0)
        movec   %a0,%vbr
        clr.b   IMODE

| ---- A
        MARK    1
        lea     h_trap3,%a4
        lea     ta_i,%a3
        lea     ta_n,%a2
        GOSR    0xA700, ta_i
ta_i:   trap    #3
ta_n:   MARK    2

| ---- B
        MARK    3
        lea     tb_i,%a2
        lea     tb_n,%a5
        move.w  #0x3000,-(%sp)
        pea     tb_n
        move.w  #0x2700,-(%sp)
tb_i:   rte
tb_n:   MARK    4

| ---- C
        MARK    5
        move.b  #3,IRQ
        nop
        lea     tc_n,%a4
        lea     tc_i,%a3
        lea     h_trace,%a1
        GOSR    0xA700, tc_i
tc_i:   move.w  #0xA000,%sr
tc_n:   move.w  #0x2700,%sr
        MARK    6

| ---- D
        MARK    7
        lea     td_n,%a4
        lea     td_j,%a3
        GOSR    0x6700, td_i
td_i:   nop
td_j:   ori     #0,%ccr
td_n:   MARK    8

| ---- E
        MARK    9
        lea     te_n,%a4
        lea     te_i,%a3
        GOSR    0xA700, te_i
te_i:   stop    #0xA714
te_n:   move.w  #0x2700,%sr
        MARK    10

| ---- F
        MARK    11
        moveq   #0,%d6
        move.b  #7,IRQ
        nop
        nop
        MARK    12

| ---- G: the cache control port (docs/INTERFACE.md).  The bench counts the clear and
| clear-entry pulses and shows them, the two levels and CAAR at CPORT.
        move.l  #0x12345678,%d0
        movec   %d0,%caar
        moveq   #0x0D,%d0               | clear, clear entry, enable
        movec   %d0,%cacr
        move.l  CPORT,(%a6)+            | 01 01 01 00: one of each, enabled
        move.l  CPORT+4,(%a6)+          | CAAR
        movec   %cacr,%d1
        move.l  %d1,(%a6)+              | 1: the two request bits read as 0
        moveq   #0x02,%d0               | freeze alone: no pulse
        movec   %d0,%cacr
        move.l  CPORT,(%a6)+            | 01 01 02 00
        moveq   #0x04,%d0               | clear entry alone
        movec   %d0,%cacr
        move.l  CPORT,(%a6)+            | 01 02 00 00
        move.l  %d0,%d1
        movec   %d1,%caar               | CAAR alone: no pulse
        move.l  CPORT,(%a6)+            | 01 02 00 00
        move.l  CPORT+4,(%a6)+          | 4
        MARK    13

finish: move.w  #0x2700,%sr
        clr.b   IRQ
        sub.l   %a0,%a0
        movec   %a0,%vbr
        move.l  savesp,%sp
        move.l  %a6,%d0
        sub.l   #LOGA,%d0
        movem.l (%sp)+,%d2-%d7/%a2-%a6
        rts

unexp:  move.l  #0xBAD00000,(%a6)+
        move.w  6(%sp),(%a6)+
        clr.w   (%a6)+
        bra     finish
| each handler clears the T bits of the SR it returns to: one trace per case
h_trace: FRAME  9, %a4
        move.l  8(%sp),%d7
        sub.l   %a3,%d7
        move.l  %d7,(%a6)+
        and.w   #0x3FFF,(%sp)
        rte
h_trap3: FRAME  0x23, %a2
        and.w   #0x3FFF,(%sp)
        rte
h_av3:  FRAME   0x103, %a1
        clr.b   IRQ
        rte
h_av7:  move.w  %sr,%d7
        move.l  #0xF0000107,(%a6)+
        move.w  %d7,(%a6)+
        move.w  (%sp),(%a6)+
        tst.l   %d6
        bne.s   1f
        moveq   #1,%d6
        move.w  #0x2600,%sr     | the request is still 7: taken again here
        nop
        rte
1:      clr.b   IRQ
        rte
h_fmt:  FRAME   14, %a2
        lea     16(%sp),%sp     | drop this frame and the bad one
        jmp     (%a5)

        .data
savesp: .long   0
vtab:   .space  1024
