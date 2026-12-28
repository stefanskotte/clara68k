| tools/chipprobe/rom.s: the drawing loops of tests.s as a small ROM for tb/boot (session R1, 28 December 2026).
| Written from scratch for this project.  It copies itself to the 32-bit fast RAM at $08000000 (which needs no
| autoconfig), runs cp_run there with the buffer at $020000 of Chip RAM and prints the results on the serial
| port: one line per measurement, "name planes start end" (the two beam long words).  The end is a write of
| $B640 to $DFF1FE, as tb/boot/rom/slot.s does.  --defsym CHIPCODE=1: everything runs from Chip RAM ($010000).
        .text
        .long   0x08100000              | the stack, in fast RAM
        .long   start
start:  move.w  #0x2700,%sr
        move.b  #3,0xBFE201             | CIA-A: bits 0 and 1 are outputs
        move.b  #2,0xBFE001             | overlay off
        lea     0xDFF000,%a6
        move.w  #0x7FFF,0x9A(%a6)
        move.w  #0x7FFF,0x96(%a6)
        lea     body(%pc),%a0
        .ifdef  CHIPCODE
        lea     0x010000,%a1
        .else
        lea     0x08000000,%a1
        .endif
        movea.l %a1,%a2
        move.w  #(body_end-body)/4,%d0
1:      move.l  (%a0)+,(%a1)+
        dbra    %d0,1b
        jmp     (%a2)
        .balign 4
body:   lea     0x020000,%a0
        lea     0x08080000,%a1
        bsr.w   cp_run
        | the results
        lea     0xDFF000,%a6
        lea     0x08080000,%a4
        lea     modes_p(%pc),%a3
        moveq   #CP_MODES-1,%d5
2:      lea     cp_names(%pc),%a2
        moveq   #CP_TESTS-1,%d4
3:      moveq   #7,%d1
4:      move.b  (%a2)+,%d2
        bsr.s   putc
        dbra    %d1,4b
        moveq   #32,%d2
        bsr.s   putc
        move.b  (%a3),%d2
        bsr.s   putc
        moveq   #32,%d2
        bsr.s   putc
        move.l  (%a4)+,%d0
        bsr.s   hex8
        moveq   #32,%d2
        bsr.s   putc
        move.l  (%a4)+,%d0
        bsr.s   hex8
        moveq   #10,%d2
        bsr.s   putc
        dbra    %d4,3b
        addq.l  #1,%a3
        dbra    %d5,2b
        move.w  #0xB640,0x1FE(%a6)
halt:   bra.s   halt
hex8:   moveq   #7,%d1
1:      rol.l   #4,%d0
        move.w  %d0,%d2
        andi.w  #15,%d2
        move.b  hex(%pc,%d2.w),%d2
        bsr.s   putc
        dbra    %d1,1b
        rts
putc:   andi.w  #0xFF,%d2
        ori.w   #0x100,%d2
        move.w  %d2,0x30(%a6)
        rts
hex:    .ascii  "0123456789ABCDEF"
modes_p: .ascii "0456"
        .balign 2
        .include "tests.s"
        .balign 4
body_end:
