| mapcore.s -- a small ROM for tb/boot that runs the hardware part of the `maprom` program (tools/maprom/core.s,
| the very file the Amiga program is made of) on the complete design, in seconds.  Session M1, 27 December 2026.
| Written from scratch for this project.
|   make -C tb/boot MMU=1 mapcore        (tb/maprom/core.sh runs it and its must-fail cases)
| This ROM sits in the socket.  Its code is position independent; it makes two "Kickstart" images out of itself
| (a word in the image says which one it is) and lets core.s load them.  A long word in Chip RAM says how far the
| test has come, because every step ends in a reset:
|   stage 0  the socket's ROM, cold.  With MapROM off: a wrong board address is refused; with the 68030's
|            translation on nothing is done; a "file" that does not read back (the beam counter) is refused and
|            MapROM is off afterwards.  Then image 1 (256 KB, so written twice; its reset vector points into the
|            upper copy at $FC0000) is loaded: core.s compares, sets `active` and resets.
|   stage 1  image 1 runs, at $FC0000: `active` alone is set, VBR and CACR are zero, both copies are there, a write
|            to the ROM's addresses is dropped, and two vertical blank interrupts are taken (their acknowledges are
|            cycles at the socket, answered by the socket ROM's last words, as on an A500).  Then it waits.
|            The bench pulls RESET (rst=).
|   stage 2  image 1 runs again: the processor took its reset vectors from the image.  Image 2 (512 KB) is loaded
|            over the running one: core.s switches MapROM off while it writes.
|   stage 3  image 2 runs, at $F80000.  core.s switches MapROM off and resets.
|   stage 4  the socket's ROM again, the control word zero: "PASS".
| Anything else, a wrong ROM for the stage included, prints "FAIL" with the place.  The run ends with a write of
| $B640 (pass) or $B64F to $DFF1FE, as slot.s does.  The text goes to the serial port.
        .equ    MARK,0x1000             | Chip RAM: 'MAP' and the stage
        .equ    IRQN,0x1004             | ... interrupts taken
        .equ    RAMC,0x280000           | fast RAM: the copy of this code that calls core.s
        .equ    BUF,0x300000            | fast RAM: the image as a file in memory
        .equ    CTL,0xE90000            | the control board
        .text
rom0:   .long   0x00040000              | the stack, in Chip RAM
entry:  .long   0xF80000+start-rom0     | (an image has its own address here)
flag:   .long   0                       | 0: the socket's ROM; 1, 2: the images
start:  move.b  #3,0xBFE201             | CIA-A: bits 0 and 1 are outputs
        move.b  #2,0xBFE001             | overlay off
        lea     0xDFF000,%a5
        move.w  #0x7FFF,0x9A(%a5)
        move.w  #0x7FFF,0x9C(%a5)
        lea     0x40000,%sp
        bsr.w   acfg
        lea     rom0(%pc),%a6           | where this ROM is read
        move.l  flag(%pc),%d7           | which ROM this is
        moveq   #0,%d6                  | the stage
        move.l  MARK,%d0
        move.l  %d0,%d1
        clr.b   %d1
        cmpi.l  #0x4D415000,%d1
        bne.s   1f
        move.b  %d0,%d6
1:      lea     s_stage(%pc),%a0
        bsr.w   puts
        move.l  %d6,%d0
        bsr.w   hex1
        lea     s_flag(%pc),%a0
        bsr.w   puts
        move.l  %d7,%d0
        bsr.w   hex1
        lea     s_at(%pc),%a0
        bsr.w   puts
        move.l  %a6,%d0
        bsr.w   hex8
        bsr.w   nl
        | the copy in fast RAM does the rest
        lea     rom0(%pc),%a0
        lea     RAMC,%a1
        move.w  #(rom_end-rom0)/4,%d0
2:      move.l  (%a0)+,(%a1)+
        dbra    %d0,2b
        jmp     RAMC+ram-rom0

        | ---------------------------------------------------- in fast RAM
ram:    cmpi.b  #0,%d6
        beq.w   st0
        cmpi.b  #1,%d6
        beq.w   st1
        cmpi.b  #2,%d6
        beq.w   st2
        cmpi.b  #3,%d6
        beq.w   st3
        cmpi.b  #4,%d6
        beq.w   st4
        moveq   #0x01,%d0
        bra.w   fail

        | ---- stage 0
st0:    tst.l   %d7
        beq.s   1f
        moveq   #0x02,%d0               | an image runs, and nothing was loaded yet
        bra.w   fail
1:      tst.w   CTL+0xF008              | MapROM is off after power-up
        beq.s   2f
        moveq   #0x03,%d0
        bra.w   fail
        | a wrong board address
2:      lea     blk(%pc),%a0
        move.l  #1,(%a0)
        move.l  #0xEA0000,4(%a0)
        move.l  #BUF,8(%a0)
        move.l  #0x40000,12(%a0)
        bsr.w   mr_run
        cmpi.l  #3,blk+16(%pc)
        beq.s   3f
        moveq   #0x04,%d0
        bra.w   fail
3:      lea     s_t1(%pc),%a0
        bsr.w   puts
        | the 68030's translation on: nothing is done
        bsr.w   mr_tc
        lea     0xDFF000,%a5
        tst.l   %d6
        beq.s   5f
        .include "ident.s"
        lea     blk(%pc),%a0
        move.l  #CTL,4(%a0)
        bsr.w   mr_run
        lea     ident_off(%pc),%a1
        .word   0xF011,0x4000           | pmove (%a1),%tc: translation off
        cmpi.l  #1,blk+16(%pc)
        beq.s   4f
        moveq   #0x05,%d0
        bra.w   fail
4:      tst.w   CTL+0xF008
        beq.s   41f
        moveq   #0x06,%d0
        bra.w   fail
41:     lea     s_t2(%pc),%a0
        bsr.w   puts
        bra.s   6f
5:      lea     s_t2n(%pc),%a0
        bsr.w   puts
        | a file that does not read back: two long words of the beam counter
6:      lea     blk(%pc),%a0
        move.l  #CTL,4(%a0)
        move.l  #0xDFF004,8(%a0)
        move.l  #8,12(%a0)
        bsr.w   mr_run
        cmpi.l  #2,blk+16(%pc)
        beq.s   7f
        moveq   #0x07,%d0
        bra.w   fail
7:      tst.w   CTL+0xF008
        beq.s   8f
        moveq   #0x08,%d0
        bra.w   fail
8:      lea     s_t3(%pc),%a0
        bsr.w   puts
        | image 1: 256 KB, entered at $FC0000
        move.l  #0x40000,%d1
        move.l  #0xFC0000+start-rom0,%d2
        moveq   #1,%d3
        bsr.w   mkimg
        move.l  #0x4D415001,MARK
        clr.l   IRQN                    | the vertical blank interrupt is on while core.s is called: it must mask it
        lea     irq3(%pc),%a0
        move.l  %a0,0x6C
        move.w  #0xC020,0x9A(%a5)
        move.w  #0x2000,%sr
90:     tst.l   IRQN                    | (one is taken first: the next is a frame away, inside the load)
        beq.s   90b
        clr.l   IRQN
        bsr.w   load
        moveq   #0x09,%d0               | it came back
        bra.w   fail

        | ---- stage 1: image 1, the upper copy
st1:    cmpi.l  #1,%d7
        beq.s   1f
        moveq   #0x11,%d0
        bra.w   fail
1:      cmpa.l  #0xFC0000,%a6
        beq.s   2f
        moveq   #0x12,%d0
        bra.w   fail
2:      cmpi.w  #2,CTL+0xF008           | active alone
        beq.s   21f
        moveq   #0x13,%d0
        bra.w   fail
21:     tst.l   IRQN                    | no interrupt was taken while the image was written and compared
        beq.s   3f
        moveq   #0x19,%d0
        bra.w   fail
3:      movec   %vbr,%d0
        tst.l   %d0
        beq.s   4f
        moveq   #0x14,%d0
        bra.w   fail
4:      movec   %cacr,%d0
        tst.l   %d0
        beq.s   5f
        moveq   #0x15,%d0
        bra.w   fail
5:      move.l  0xF80000+flag-rom0,%d0   | both copies, and the filling behind the code in both
        cmp.l   0xFC0000+flag-rom0,%d0
        bne.s   6f
        move.l  0xFBFFF0,%d0
        cmp.l   0xFFFFF0,%d0
        bne.s   6f
        cmpi.l  #0x0003FFF0*3+0x4B49434B,%d0
        beq.s   7f
6:      moveq   #0x16,%d0
        bra.w   fail
7:      move.l  #0xDEADBEEF,0xFBFFF0     | a write to the ROM's addresses is dropped
        cmpi.l  #0x0003FFF0*3+0x4B49434B,0xFBFFF0
        beq.s   8f
        moveq   #0x17,%d0
        bra.w   fail
        | two vertical blank interrupts, the handler in the image
8:      clr.l   IRQN
        lea     0xF80000+irq3-rom0,%a0
        move.l  %a0,0x6C
        move.w  #0xC020,0x9A(%a5)
        move.w  #0x2000,%sr
        move.l  #4000000,%d0
9:      cmpi.l  #2,IRQN
        bcc.s   10f
        subq.l  #1,%d0
        bne.s   9b
        moveq   #0x18,%d0
        bra.w   fail
10:     move.w  #0x2700,%sr
        move.w  #0x7FFF,0x9A(%a5)
        lea     s_i1(%pc),%a0
        bsr.w   puts
        move.l  #0x4D415002,MARK
11:     bra.s   11b                     | until the bench pulls RESET

        | ---- stage 2: image 1 again, after the reset from outside
st2:    cmpi.l  #1,%d7
        beq.s   1f
        moveq   #0x21,%d0               | the reset vectors were not the image's
        bra.w   fail
1:      cmpi.w  #2,CTL+0xF008
        beq.s   2f
        moveq   #0x22,%d0
        bra.w   fail
2:      lea     s_i2(%pc),%a0
        bsr.w   puts
        move.l  #0x80000,%d1
        move.l  #0xF80000+start-rom0,%d2
        moveq   #2,%d3
        bsr.w   mkimg
        move.l  #0x4D415003,MARK
        bsr.w   load
        moveq   #0x23,%d0
        bra.w   fail

        | ---- stage 3: image 2
st3:    tst.l   %d7
        bne.s   30f
        | (a run in which the bench pulls RESET while image 2 is being written: MapROM was off for that time, so
        | the socket's ROM starts, and the control word is zero)
        tst.w   CTL+0xF008
        beq.s   31f
        moveq   #0x36,%d0
        bra.w   fail
31:     clr.l   MARK
        lea     s_int(%pc),%a0
        bsr.w   puts
        move.w  #0xB641,0x1FE(%a5)
32:     bra.s   32b
30:     cmpi.l  #2,%d7
        beq.s   1f
        moveq   #0x31,%d0
        bra.w   fail
1:      cmpa.l  #0xF80000,%a6
        beq.s   2f
        moveq   #0x32,%d0
        bra.w   fail
2:      cmpi.w  #2,CTL+0xF008
        beq.s   3f
        moveq   #0x33,%d0
        bra.w   fail
3:      cmpi.l  #0x0007FFF0*3+0x4B49434B,0xFFFFF0
        beq.s   4f
        moveq   #0x34,%d0
        bra.w   fail
4:      lea     s_i3(%pc),%a0
        bsr.w   puts
        move.l  #0x4D415004,MARK
        lea     blk(%pc),%a0
        move.l  #2,(%a0)
        move.l  #CTL,4(%a0)
        bsr.w   mr_run
        moveq   #0x35,%d0
        bra.w   fail

        | ---- stage 4: the socket's ROM again
st4:    tst.l   %d7
        beq.s   1f
        moveq   #0x41,%d0
        bra.w   fail
1:      tst.w   CTL+0xF008
        beq.s   2f
        moveq   #0x42,%d0
        bra.w   fail
2:      clr.l   MARK
        lea     s_pass(%pc),%a0
        bsr.w   puts
        move.w  #0xB640,0x1FE(%a5)
3:      bra.s   3b

fail:   move.l  %d0,%d5
        lea     0xDFF000,%a5
        move.w  #0x2700,%sr
        lea     s_fail(%pc),%a0
        bsr.w   puts
        move.l  %d5,%d0
        bsr.w   hex8
        lea     s_res(%pc),%a0
        bsr.w   puts
        move.l  blk+16(%pc),%d0
        bsr.w   hex8
        move.l  blk+20(%pc),%d0
        bsr.w   hex8
        move.l  blk+24(%pc),%d0
        bsr.w   hex8
        move.l  blk+28(%pc),%d0
        bsr.w   hex8
        bsr.w   nl
        clr.l   MARK
        move.w  #0xB64F,0x1FE(%a5)
1:      bra.s   1b

| the image as a file at BUF: this code, then a filling that depends on the place; D1 length, D2 entry, D3 which
mkimg:  lea     rom0(%pc),%a0
        lea     BUF,%a1
        move.w  #(rom_end-rom0)/4,%d0
1:      move.l  (%a0)+,(%a1)+
        dbra    %d0,1b
        lea     BUF,%a0
        move.l  %d2,4(%a0)
        move.l  %d3,8(%a0)
        adda.l  %d1,%a0                 | the end
2:      move.l  %a1,%d0
        subi.l  #BUF,%d0
        mulu.l  #3,%d0
        addi.l  #0x4B49434B,%d0
        move.l  %d0,(%a1)+
        cmpa.l  %a0,%a1
        bcs.s   2b
        lea     blk(%pc),%a0
        move.l  %d1,12(%a0)
        rts
load:   lea     blk(%pc),%a0
        move.l  #1,(%a0)
        move.l  #CTL,4(%a0)
        move.l  #BUF,8(%a0)
        bra.w   mr_run

| the adapter's boards by hand: the fast RAM (product 13) to $200000, the control board (14) to $E90000, any other
| board of the chain is told to be quiet
acfg:   moveq   #3,%d2
1:      move.b  0xE80004,%d0
        move.b  0xE80006,%d1
        andi.b  #0xF0,%d0
        lsr.b   #4,%d1
        or.b    %d1,%d0
        not.b   %d0
        beq.s   4f                      | nobody there
        cmpi.b  #13,%d0
        bne.s   2f
        move.b  #0x20,0xE80048
        bra.s   3f
2:      cmpi.b  #14,%d0
        bne.s   21f
        move.b  #0xE9,0xE80048
        bra.s   3f
21:     move.b  #0,0xE8004C
3:      dbra    %d2,1b
4:      rts

irq3:   move.w  #0x0020,0xDFF09C
        move.w  #0x0020,0xDFF09C
        addq.l  #1,IRQN
        rte

puts:   move.b  (%a0)+,%d2
        beq.s   1f
        bsr.s   putc
        bra.s   puts
1:      rts
nl:     moveq   #10,%d2
putc:   andi.w  #0xFF,%d2
        ori.w   #0x100,%d2
        move.w  %d2,0xDFF030
        rts
hex1:   moveq   #0,%d1
        ror.l   #4,%d0
        bra.s   hexn
hex8:   moveq   #7,%d1
hexn:   rol.l   #4,%d0
        move.w  %d0,%d2
        andi.w  #15,%d2
        move.b  hexd(%pc,%d2.w),%d2
        bsr.s   putc
        dbra    %d1,hexn
        moveq   #32,%d2
        bra.s   putc
hexd:   .ascii  "0123456789ABCDEF"
s_stage: .asciz "stage "
s_flag: .asciz  "ROM "
s_at:   .asciz  "read at "
s_t1:   .asciz  "0: a wrong board address is refused\n"
s_t2:   .asciz  "0: with the translation on nothing is done\n"
s_t2n:  .asciz  "0: this processor has no MMU\n"
s_t3:   .asciz  "0: a file that does not read back is refused, MapROM is off\n"
s_i1:   .asciz  "1: image 1 runs at $FC0000: active alone, VBR and CACR zero, both copies, writes dropped, two interrupts\n"
s_i2:   .asciz  "2: after the reset from outside image 1 runs again\n"
s_i3:   .asciz  "3: image 2 (512 KB) runs\n"
s_int:  .asciz  "3: reset from outside while image 2 was written: the socket's ROM, MapROM off\nPASS-INTERRUPTED\n"
s_pass: .asciz  "4: MapROM off, the socket's ROM again\nPASS\n"
s_fail: .asciz  "FAIL "
s_res:  .asciz  "block: "
        .balign 4
blk:    .space  32
        .include "core.s"
        .balign 4
rom_end:
