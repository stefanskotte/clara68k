| The adapter's test ROM, session A2: start-up and bus tests
| (docs/ADAPTER_ARCH.md section 8.2, items 1 and 2), and reset in both
| directions.  Written for this project; it is not a Kickstart and holds
| nothing of one.  It sits at $F80000 as a ROM does, starts with the reset
| vectors, and prints through the serial data register of the model's custom
| chips.  The bench compares the text with rom.exp.
|
| The model's own registers ($F00000, tb/adapter/README.md):
|   $F00002 w  pull RESET low from outside for n clocks of 7M (bit 15: HALT too)
|   $F00004 w  the test is over, with this result (0 = pass)
|   $F00008 r  length of the last RESET pulse the adapter drove, in clocks of 7M
|   $F0000C r  1 once the adapter has driven HALT low after power-up
|   $F10000    answers with BERR
|
| Three passes, told apart by a word the ROM leaves in Chip RAM:
|   cold start      all tests, then asks the model for a reset from outside
|   warm start 1    checks that Chip RAM survived, asks for a reset with HALT
|   warm start 2    reports and ends the test

        .equ    CUSTOM, 0xDFF000
        .equ    SERDAT, 0x030
        .equ    INTENAR,0x01C
        .equ    INTENA, 0x09A
        .equ    CIAA,   0xBFE001
        .equ    CIAB,   0xBFD000
        .equ    BENCH,  0xF00000
        .equ    BERRA,  0xF10000
        .equ    MAGIC,  0x000100
        .equ    BUF,    0x020000
        .equ    STACK,  0x040000

        | print one character; needs A5 = CUSTOM, no stack
        .macro  PUTC c
        move.w  #0x100+\c,SERDAT(%a5)
        .endm
        | after a compare: go on if equal, else fail with this number
        .macro  OK id
        beq.s   1f
        move.w  #\id,%d0
        bra     fail
1:
        .endm

        .text
rom:    .long   STACK                   | initial stack pointer (used only once the overlay is off)
        .long   start
        .ascii  "cr68020 adapter test ROM A2"
        .even

start:  move.w  #0x2700,%sr
        lea     CUSTOM,%a5
        | ---- 1. start-up: the overlay shows the ROM at address 0
        suba.l  %a0,%a0
        move.l  (%a0),%d6               | what is at 0 ...
        move.l  4(%a0),%d7
        cmp.l   rom(%pc),%d6            | ... is what the ROM starts with
        OK      0x0101
        cmp.l   #start,%d7
        OK      0x0102
        | overlay off, the way a Kickstart does it: CIA-A port A bit 0 low, as an output
        move.b  #0x03,CIAA+0x200        | data direction: bits 0 and 1 are outputs
        move.b  #0x02,CIAA              | overlay off (bit 1 is the power LED, off)
        | now address 0 is Chip RAM
        move.l  #0x11111111,(%a0)
        move.l  #0x2222FFFF,4(%a0)
        cmp.l   #0x11111111,(%a0)
        OK      0x0103
        cmp.l   #0x2222FFFF,4(%a0)
        OK      0x0104
        lea     STACK,%sp
        | ---- which pass is this
        move.l  MAGIC,%d0
        cmp.l   #0x53543031,%d0         | 'ST01'
        beq     warm1
        cmp.l   #0x53543032,%d0         | 'ST02'
        beq     warm2

        | ================================================== cold start
        lea     s_cold(%pc),%a0
        bsr     puts
        lea     s_ovl(%pc),%a0
        bsr     puts

        | ---- Chip RAM: its own address in every long word, then the inverse
        lea     ramtab(%pc),%a2
ram1:   move.l  (%a2)+,%d0
        beq.s   ram9
        move.l  %d0,%a0
        move.l  %a0,%a1
        move.w  #255,%d1
1:      move.l  %a0,(%a0)+
        dbra    %d1,1b
        move.l  %a1,%a0
        move.w  #255,%d1
2:      cmp.l   (%a0),%a0
        OK      0x0201
        move.l  %a0,%d2
        not.l   %d2
        move.l  %d2,(%a0)+
        dbra    %d1,2b
        move.l  %a1,%a0
        move.w  #255,%d1
3:      move.l  %a0,%d2
        not.l   %d2
        cmp.l   (%a0)+,%d2
        OK      0x0202
        dbra    %d1,3b
        bra.s   ram1
ram9:   lea     s_ram(%pc),%a0
        bsr     puts

        | ---- 2. bus: bytes, words and long words at even and odd addresses
        lea     BUF,%a4
        moveq   #31,%d1
        moveq   #0,%d0
        move.l  %a4,%a0
1:      move.b  %d0,(%a0)+              | 00 01 02 ... 1F, byte by byte
        addq.b  #1,%d0
        dbra    %d1,1b
        cmp.l   #0x00010203,(%a4)       | long word, even
        OK      0x0301
        cmp.w   #0x0405,4(%a4)          | word, even
        OK      0x0302
        cmp.w   #0x0506,5(%a4)          | word, odd: two byte cycles
        OK      0x0303
        cmp.l   #0x05060708,5(%a4)      | long word, odd: byte, word, byte
        OK      0x0304
        cmp.l   #0x06070809,6(%a4)      | long word at 4n+2: two words
        OK      0x0305
        cmp.b   #0x07,7(%a4)            | byte, odd
        OK      0x0306
        cmp.b   #0x08,8(%a4)            | byte, even
        OK      0x0307
        move.w  #0xA1B2,1(%a4)          | word write, odd
        cmp.l   #0x00A1B203,(%a4)
        OK      0x0308
        move.l  #0xC1C2C3C4,5(%a4)      | long word write, odd
        cmp.l   #0x04C1C2C3,4(%a4)
        OK      0x0309
        cmp.l   #0xC4090A0B,8(%a4)
        OK      0x030A
        move.l  #0xD1D2D3D4,10(%a4)     | long word write at 4n+2
        cmp.l   #0xC409D1D2,8(%a4)
        OK      0x030B
        cmp.l   #0xD3D40E0F,12(%a4)
        OK      0x030C
        move.b  #0xE1,15(%a4)           | byte write, odd
        move.b  #0xE2,16(%a4)           | byte write, even
        cmp.l   #0x0EE1E211,14(%a4)
        OK      0x030D
        move.w  #0xF1F2,18(%a4)         | word write, even
        cmp.l   #0xE211F1F2,16(%a4)
        OK      0x030E
        | three bytes: bit fields that lie in three bytes
        bfextu  5(%a4){4:16},%d0        | odd address: byte, word.  C1 C2 C3 -> 1C2C
        cmp.l   #0x00001C2C,%d0
        OK      0x0310
        bfextu  8(%a4){4:16},%d0        | even address: word, byte.  C4 09 D1 -> 409D
        cmp.l   #0x0000409D,%d0
        OK      0x0311
        moveq   #-1,%d0
        bfins   %d0,5(%a4){4:16}        | C1 C2 C3 -> CF FF F3
        cmp.l   #0xCFFFF3C4,5(%a4)
        OK      0x0312
        moveq   #0,%d0
        bfins   %d0,8(%a4){4:16}        | C4 09 D1 -> C0 00 01
        cmp.l   #0xC00001D2,8(%a4)
        OK      0x0313
        | read-modify-write: two ordinary cycles on this bus
        clr.b   20(%a4)
        tas     20(%a4)
        OK      0x0314                  | it was zero
        cmp.b   #0x80,20(%a4)
        OK      0x0315
        move.l  #0x13572468,24(%a4)
        move.l  #0x13572468,%d0
        move.l  #0x0BADF00D,%d1
        cas.l   %d0,%d1,24(%a4)
        OK      0x0316
        cmp.l   #0x0BADF00D,24(%a4)
        OK      0x0317
        | the stack: words and long words pushed and pulled
        movem.l %d0-%d7/%a0-%a6,-(%sp)
        move.w  #0x55AA,-(%sp)
        cmp.w   #0x55AA,(%sp)+
        OK      0x0318
        movem.l (%sp)+,%d0-%d7/%a0-%a6
        cmp.l   #BUF,%a4
        OK      0x0319
        cmp.l   #CUSTOM,%a5
        OK      0x031A
        lea     s_bus(%pc),%a0
        bsr     puts

        | ---- CIA registers: E-clock cycles.  CIA-A is on the low byte (odd addresses), CIA-B on the high byte
        move.b  #0xFF,CIAA+0x300        | port B: all outputs
        move.b  #0x5A,CIAA+0x100
        move.b  #0xFF,CIAB+0x300
        move.b  #0xA5,CIAB+0x100
        cmp.b   #0x5A,CIAA+0x100
        OK      0x0401
        cmp.b   #0xA5,CIAB+0x100
        OK      0x0402
        move.b  CIAA,%d0                | port A: the two outputs read back, the inputs are high
        cmp.b   #0xFE,%d0
        OK      0x0403
        move.b  #0x0F,CIAB+0x300        | half of port B back to inputs: they read high
        cmp.b   #0xF5,CIAB+0x100
        OK      0x0404
        lea     s_cia(%pc),%a0
        bsr     puts

        | ---- a custom chip register written, and read at once in the next cycle
        move.w  #0x8008,INTENA(%a5)
        move.w  INTENAR(%a5),%d0
        cmp.w   #0x0008,%d0
        OK      0x0501
        move.w  #0x8021,INTENA(%a5)
        move.w  #0x0008,INTENA(%a5)
        cmp.w   #0x0021,INTENAR(%a5)
        OK      0x0502
        move.w  #0x7FFF,INTENA(%a5)
        tst.w   INTENAR(%a5)
        OK      0x0503
        lea     s_cust(%pc),%a0
        bsr     puts

        | ---- addresses above the 24-bit space: no cycle, zero, and nothing in Chip RAM changes
        suba.l  %a0,%a0
        move.l  #0x11111111,(%a0)
        move.l  #0x22222222,0x01000000
        move.l  #0x33333333,0x09000000
        move.w  #0x4444,0xFF000002
        cmp.l   #0x11111111,(%a0)
        OK      0x0601
        tst.l   0x01000000
        OK      0x0602
        tst.l   0x7FFFFFFE
        OK      0x0603
        tst.b   0x09000001
        OK      0x0604
        lea     s_none(%pc),%a0
        bsr     puts

        | ---- an exception: the vector and the frame are in Chip RAM
        lea     trap0(%pc),%a0
        move.l  %a0,0x80
        moveq   #0,%d5
        trap    #0
        cmp.l   #0x7A7A0001,%d5
        OK      0x0701
        lea     s_trap(%pc),%a0
        bsr     puts

        | ---- a bus error from the bus (BERR)
        lea     buserr(%pc),%a0
        move.l  %a0,0x08
        move.l  %sp,%a3
        lea     1f(%pc),%a2
        moveq   #0,%d5
        tst.w   BERRA                   | read
        moveq   #1,%d5                  | (not reached)
1:      cmp.l   #0xBE,%d5
        OK      0x0801
        lea     2f(%pc),%a2
        moveq   #0,%d5
        move.w  %d5,BERRA+0x10          | write: the fault is reported late, a NOP gives it the time
        nop
        nop
        nop
        nop
2:      cmp.l   #0xBE,%d5
        OK      0x0802
        cmp.l   #0x11111111,0x0         | the cycles around it were not disturbed
        OK      0x0803
        lea     s_berr(%pc),%a0
        bsr     puts

        | ---- the RESET instruction: the Amiga is reset, the core is not
        move.l  #0x600DCAFE,%d4
        reset
        suba.l  %a0,%a0
        move.l  (%a0),%d0               | the CIAs were reset: the overlay is back
        cmp.l   rom(%pc),%d0
        OK      0x0901
        move.b  #0x03,CIAA+0x200
        move.b  #0x02,CIAA
        cmp.l   #0x11111111,(%a0)       | Chip RAM kept its contents
        OK      0x0902
        cmp.l   #0x600DCAFE,%d4
        OK      0x0903
        tst.w   BENCH+0xC               | HALT was not driven
        OK      0x0904
        lea     s_reset(%pc),%a0
        bsr     puts
        move.w  BENCH+8,%d0             | how long the line was low
        bsr     puthex
        moveq   #10,%d0
        bsr     putc

        | ---- a reset from outside, while the bus is busy
        move.l  #0x53543031,MAGIC
        lea     s_st1(%pc),%a0
        bsr     puts
        move.w  #20,BENCH+2             | RESET alone, 20 clocks
        lea     BUF,%a0
1:      tst.l   (%a0)
        tst.w   2(%a0)
        bra.s   1b

        | ================================================== warm start 1
warm1:  lea     s_warm1(%pc),%a0
        bsr     puts
        cmp.l   #0xC00001D2,BUF+8       | Chip RAM survived the reset
        OK      0x0A01
        move.l  #0x53543032,MAGIC
        move.w  #0x8000+30,BENCH+2      | RESET and HALT, 30 clocks
        lea     BUF+0x100,%a0
        moveq   #0,%d0
1:      move.l  %d0,(%a0)
        move.b  %d0,5(%a0)
        addq.l  #1,%d0
        bra.s   1b

        | ================================================== warm start 2
warm2:  lea     s_warm2(%pc),%a0
        bsr     puts
        cmp.l   #0xC00001D2,BUF+8
        OK      0x0B01
        clr.l   MAGIC
        lea     s_done(%pc),%a0
        bsr     puts
        move.w  #0,BENCH+4
9:      bra.s   9b

        | ---- handlers
trap0:  move.l  #0x7A7A0000,%d5
        addq.l  #1,%d5
        rte
buserr: move.l  #0xBE,%d5
        move.l  %a3,%sp                 | forget the frame
        jmp     (%a2)

        | ---- failure: "FAIL nnnn", result 1.  Uses no stack
fail:   lea     CUSTOM,%a5
        PUTC    'F'
        PUTC    'A'
        PUTC    'I'
        PUTC    'L'
        PUTC    ' '
        moveq   #3,%d2
1:      rol.w   #4,%d0
        move.w  %d0,%d1
        and.w   #15,%d1
        move.b  hexdig(%pc,%d1.w),%d1
        or.w    #0x100,%d1
        move.w  %d1,SERDAT(%a5)
        dbra    %d2,1b
        PUTC    10
        move.w  #1,BENCH+4
9:      bra.s   9b

        | ---- printing (with the stack)
puts:   move.b  (%a0)+,%d0
        beq.s   1f
        bsr.s   putc
        bra.s   puts
1:      rts
putc:   and.w   #0xFF,%d0
        or.w    #0x100,%d0
        move.w  %d0,SERDAT(%a5)
        rts
puthex: move.l  %d2,-(%sp)
        move.w  %d0,%d2
        moveq   #3,%d1
1:      rol.w   #4,%d2
        move.w  %d2,%d0
        and.w   #15,%d0
        move.b  hexdig(%pc,%d0.w),%d0
        bsr.s   putc
        dbra    %d1,1b
        move.l  (%sp)+,%d2
        rts

hexdig: .ascii  "0123456789ABCDEF"
ramtab: .long   0x000400, 0x010000, 0x03FC00, 0x07FC00, 0
s_cold: .asciz  "cold start\n"
s_ovl:  .asciz  "overlay: ROM at 0, then Chip RAM: ok\n"
s_ram:  .asciz  "Chip RAM: ok\n"
s_bus:  .asciz  "bytes, words, long words, three bytes, even and odd: ok\n"
s_cia:  .asciz  "CIA registers: ok\n"
s_cust: .asciz  "custom chip register write, then read: ok\n"
s_none: .asciz  "above the 24-bit space: zero, no cycle: ok\n"
s_trap: .asciz  "exception through Chip RAM: ok\n"
s_berr: .asciz  "bus error, read and write: ok\n"
s_reset: .asciz "RESET instruction: ok, clocks of 7M low: "
s_st1:  .asciz  "asking for a reset from outside\n"
s_warm1: .asciz "warm start 1 (RESET): ok\n"
s_warm2: .asciz "warm start 2 (RESET and HALT): ok\n"
s_done: .asciz  "done\n"
        .even
