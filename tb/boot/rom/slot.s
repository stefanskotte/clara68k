| slot.s -- a small ROM for tb/boot: Chip RAM and custom chip registers read back, many times, and the result on
| the serial port.  Written from scratch for this project.  It is the fast test for the Amiga model's "slot"
| (tb/boot/boot_model.h, gary=): a read that the adapter takes after the processor's slot gets other data.
|   m68k-elf-as -m68020 slot.s -o slot.o; m68k-elf-ld -Ttext 0xF80000 --oformat binary slot.o -o slot.bin
| Result: "PASS nnnn" (rounds) or "FAIL eeee" (wrong reads, hexadecimal), then a write of $B640 (pass) or $B64F
| (fail) to the register at $DFF1FE, which no chip has: the bench ends the run there.
        .text
        .long   0x00040000              | the stack, in Chip RAM
        .long   start
start:  move.b  #3,0xBFE201             | CIA-A: bits 0 and 1 are outputs
        move.b  #2,0xBFE001             | overlay off
        moveq   #0,%d7                  | wrong reads
        moveq   #0,%d6                  | rounds
        lea     0xDFF000,%a5
round:  lea     0x1000,%a0              | 256 long words written, then read back
        move.l  %d6,%d0
        addi.l  #0x1234567,%d0
        move.w  #255,%d1
1:      move.l  %d0,(%a0)+
        rol.l   #3,%d0
        addi.l  #0x9E3779B1,%d0
        dbra    %d1,1b
        lea     0x1000,%a0
        move.l  %d6,%d0
        addi.l  #0x1234567,%d0
        move.w  #255,%d1
2:      cmp.l   (%a0)+,%d0
        beq.s   3f
        addq.l  #1,%d7
3:      rol.l   #3,%d0
        addi.l  #0x9E3779B1,%d0
        dbra    %d1,2b
        | bytes and words, read with other instructions
        lea     0x1000,%a0
        move.w  #63,%d1
4:      move.w  (%a0),%d2
        move.b  (%a0),%d3
        lsl.w   #8,%d3
        move.b  1(%a0),%d3
        cmp.w   %d2,%d3
        beq.s   5f
        addq.l  #1,%d7
5:      addq.l  #2,%a0
        dbra    %d1,4b
        | the interrupt enable register: sixteen values written and read back
        move.w  #0x7FFF,0x9A(%a5)
        moveq   #1,%d2
        moveq   #13,%d1
6:      move.w  %d2,%d3
        ori.w   #0x8000,%d3
        move.w  %d3,0x9A(%a5)           | set these bits
        move.w  0x1C(%a5),%d4
        cmp.w   %d2,%d4
        beq.s   7f
        addq.l  #1,%d7
7:      move.w  #0x7FFF,0x9A(%a5)
        add.w   %d2,%d2
        dbra    %d1,6b
        addq.l  #1,%d6
        cmp.w   ROUNDS,%d6
        bne     round
        | the result
        lea     pass(%pc),%a0
        move.l  %d6,%d0
        move.w  #0xB640,%d5
        tst.l   %d7
        beq.s   8f
        lea     fail(%pc),%a0
        move.l  %d7,%d0
        move.w  #0xB64F,%d5
8:      bsr.s   puts
        moveq   #3,%d1
9:      rol.w   #4,%d0
        move.w  %d0,%d2
        andi.w  #15,%d2
        move.b  hex(%pc,%d2.w),%d2
        bsr.s   putc
        dbra    %d1,9b
        moveq   #10,%d2
        bsr.s   putc
        move.w  %d5,0x1FE(%a5)
halt:   bra.s   halt
puts:   move.b  (%a0)+,%d2
        beq.s   1f
        bsr.s   putc
        bra.s   puts
1:      rts
putc:   andi.w  #0xFF,%d2
        ori.w   #0x100,%d2
        move.w  %d2,0x30(%a5)
        rts
ROUNDS: .word   8
pass:   .asciz  "PASS "
fail:   .asciz  "FAIL "
hex:    .ascii  "0123456789ABCDEF"
