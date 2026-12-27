| tools/maprom/core.s: the part of `maprom` that touches the hardware (session M1, 27 December 2026).
|
| Written from scratch for this project (clean-room rule in CLAUDE.md), from docs/ADAPTER_SPEC.md sections 9.1 and
| 11 (the control board's registers, what load and active do, what a reset keeps) and the Motorola manuals (MOVEC,
| PMOVE, RESET, what a reset leaves in the registers).  No other program of this kind was looked at.
|
| This file is assembled twice: into the Amiga program (start.s includes it; mr_sv is called through exec's
| Supervisor()) and into the small ROM that runs the same routine in simulation (tb/boot/rom/mapcore.s).  It calls
| nothing: no library, no ROM.  It must be assembled for the 68030 (PMOVE) and runs on the 68020 build too.
|
| mr_run(A0 = the block) -- in supervisor state.  The block (struct mr_blk in main.c):
|      0  op      1: load the image from buf, compare it, switch MapROM on, reset
|                 2: switch MapROM off, reset
|      4  base    the control board's base address (expansion.library gave it)
|      8  buf     the Kickstart file in memory
|     12  len     its length: $40000 (written twice) or $80000
|     16  res     why it came back: 1 the MMU translates, 2 the image differs from the file, 3 no control board
|     20  at      (res 2) the address that differed, 24 what the file has there, 28 what was read
| (The MUT_ symbols leave one rule out each: the simulation's must-fail cases, tb/maprom/core.sh.  The Amiga program
| is assembled without any.)
| It comes back only when nothing was changed for good: MapROM is then as it was found (res 1, 3) or off (res 2,
| and it was off before).  In every other case it ends in a reset and never returns.
|
| The rules it keeps (the specification's section 11 says why each is needed):
|  - Interrupts are masked from the first instruction on (level 7), so nothing runs from the ROM while its contents
|    change, and no interrupt handler finds another ROM than the one it was started from.
|  - The registers are written only as section 9.1 says: a word, at $F008, with $5A in the upper byte.
|  - The image is written with `load` alone.  If MapROM was active, it is switched off for that time: the socket's
|    ROM is what a reset finds if one comes from outside while the image is half written.
|  - The image is read back with `active` alone and compared with the file, long word by long word, before the reset.
|  - With the 68030's translation on (TC's E bit) nothing is done: the addresses this routine writes to could be
|    anywhere.  Whether there is an MMU is found with a vector table of this routine's own (the VBR points at it for
|    four instructions), so nothing in low memory is written.
|  - Before the reset the registers a reset would clear are cleared: VBR, CACR (both caches off and emptied), TT0 and
|    TT1; SR becomes $2700.  Then the stack pointer and the program counter are taken from the first two long words
|    of the ROM, as the processor takes them after a reset, read at $F80000: with MapROM active that is the image.
|  - RESET and the jump stand in one aligned long word: the processor has fetched both before RESET puts the ROM's
|    overlay over low memory.
        .equ    MR_OP,0
        .equ    MR_BASE,4
        .equ    MR_BUF,8
        .equ    MR_LEN,12
        .equ    MR_RES,16
        .equ    MR_AT,20
        .equ    MR_WANT,24
        .equ    MR_GOT,28
        .equ    ROM,0xF80000

        .balign 4
mr_run: movem.l %d1-%d7/%a0-%a6,-(%sp)
        move.w  %sr,-(%sp)
        .ifndef MUT_NOIRQ
        ori.w   #0x0700,%sr
        .endif
        movea.l %a0,%a4
        clr.l   MR_RES(%a4)
        | ---- is there an MMU, and does it translate?
        bsr.w   mr_tc                   | D0: TC (0 without an MMU), D6: 1 with an MMU
        .ifndef MUT_NOTC
        tst.l   %d0
        bpl.s   1f
        moveq   #1,%d0
        bra.w   mr_out
        .endif
        | ---- the control board
1:      movea.l MR_BASE(%a4),%a3
        adda.l  #0xF000,%a3             | its registers
        cmpi.w  #0x544D,(%a3)
        beq.s   2f
        moveq   #3,%d0
        bra.w   mr_out
2:      move.w  8(%a3),%d7              | the control word as found: bit 1 is `active`
        cmpi.l  #2,MR_OP(%a4)
        beq.w   mr_off
        | ---- load: the image is written with `load` alone
        .ifdef  MUT_NOOFF
        move.w  #0x5A01,%d0
        or.w    %d7,%d0
        move.w  %d0,8(%a3)
        .else
        .ifdef  MUT_NOKEY
        move.w  #0x0001,8(%a3)
        .else
        move.w  #0x5A01,8(%a3)
        .endif
        .endif
        moveq   #1,%d4                  | passes: a file of 256 KB is written twice
        cmpi.l  #0x40000,MR_LEN(%a4)
        bne.s   3f
        moveq   #2,%d4
3:      move.l  %d4,%d5
        lea     ROM,%a1
4:      movea.l MR_BUF(%a4),%a0
        move.l  MR_LEN(%a4),%d1
        lsr.l   #2,%d1
5:      move.l  (%a0)+,(%a1)+
        subq.l  #1,%d1
        bne.s   5b
        subq.l  #1,%d4
        bne.s   4b
        | ---- compare: the image is read with `active` alone
        move.w  #0x5A02,8(%a3)
        .ifdef  MUT_NOCMP
        bra.s   mr_go
        .endif
        lea     ROM,%a1
6:      movea.l MR_BUF(%a4),%a0
        move.l  MR_LEN(%a4),%d1
        lsr.l   #2,%d1
7:      cmpm.l  (%a0)+,(%a1)+
        bne.s   mr_bad
        subq.l  #1,%d1
        bne.s   7b
        subq.l  #1,%d5
        bne.s   6b
        bra.s   mr_go                   | the image is the file: reset, with MapROM active
mr_bad: move.l  -(%a1),MR_GOT(%a4)
        move.l  -(%a0),MR_WANT(%a4)
        move.l  %a1,MR_AT(%a4)
        move.w  #0x5A00,8(%a3)          | off: the socket's ROM again
        btst    #1,%d7
        bne.s   mr_go                   | it was active: the system ran from the image that is now gone
        moveq   #2,%d0
        bra.s   mr_out
mr_off: move.w  #0x5A00,8(%a3)
        | ---- the reset: the registers as a reset leaves them, then the ROM's own two vectors
mr_go:  moveq   #0,%d0
        movec   %d0,%vbr
        move.l  #0x0808,%d0             | both caches off and emptied (a 68020 has bit 3 only)
        movec   %d0,%cacr
        tst.l   %d6
        beq.s   8f
        clr.l   -(%sp)
        pmove   (%sp),%tt0
        pmove   (%sp),%tt1
        addq.l  #4,%sp
8:      move.w  #0x2700,%sr
        movea.l ROM,%sp
        movea.l ROM+4,%a0
        .balignw 4,0x4E71               | (a NOP if needed: RESET and the jump in one long word)
mr_rst: reset
        jmp     (%a0)

mr_out: move.l  %d0,MR_RES(%a4)
        move.w  (%sp)+,%sr
        movem.l (%sp)+,%d1-%d7/%a0-%a6
        rts

| D0 = the translation control register, D6 = 1; both 0 if the processor has no MMU (the PMOVE is a line F word then).
| A2 and A5 are used.
mr_tc:  movec   %vbr,%a5
        lea     mr_vt(%pc),%a2
        lea     9f(%pc),%a1
        moveq   #15,%d1
1:      move.l  %a1,(%a2)+              | every vector of the table leads to 9
        dbra    %d1,1b
        lea     mr_vt(%pc),%a2
        moveq   #0,%d0
        moveq   #0,%d6
        movea.l %sp,%a1
        subq.l  #4,%sp
        movec   %a2,%vbr
        pmove   %tc,(%sp)
        move.l  (%sp),%d0
        moveq   #1,%d6
9:      movec   %a5,%vbr
        movea.l %a1,%sp                 | (drops the long word, or the exception's frame)
        rts
        .balign 4
mr_vt:  .space  64                      | vectors 0 to 15
