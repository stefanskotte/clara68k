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
|   $F00010 w  how the next interrupt acknowledge is answered: 0 VPA, 1 DTACK and a vector, 2 BERR
|   $F00010 r  the level of the last acknowledge cycle (high byte) and how many there were (low byte)
|   $F00012 w  the vector number for answer 1
|   $F00014 w  ask for this interrupt level directly (the model has no other source of level 7)
|   $F00018 r  edges of E so far (low 16 bits)
|   $F00020 w  the second bus master takes the bus: bits 7-0 cycles, bits 14-8 clocks of 7M from
|              now, bit 15 it withdraws its request without BGACK.  Its cycle n writes $A500+n
|              to $34010+2n
|   $F00020 r  times the second master has had the bus
|   $F00022 w  1: watch the read-modify-write pairs at $34200 (the bus must not be granted inside one)
|   $F00024 w  the second master asks at random, about every 2n clocks of 7M (0: stop); each of
|              its cycles then adds 1 to the word at $34000
|   $F00026 r  requests the second master has withdrawn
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
        .equ    INTREQ, 0x09C
        .equ    INTREQR,0x01E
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
        .ascii  "cr68020 adapter test ROM A3"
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

        | ---- 3. the Chip RAM write queue
        lea     0x34300,%a1
        lea     BENCH+0x30,%a2
        move.l  #0xD0D00001,%d0
        move.l  #0xD1D10203,%d1
        move.l  #0xD2D20405,%d2
        move.l  #0xD3D30607,%d3
        move.l  #0xD4D40809,%d4
        move.l  #0xD5D50A0B,%d5
        move.l  #0xD6D60C0D,%d6
        move.l  #0xD7D70E0F,%d7
        move.l  #0xA0A01011,%a0
        move.l  #0xA3A31213,%a3
        move.l  #0xA4A41415,%a4
        move.l  #0xA6A61617,%a6
        | 15 long words from one instruction: the queue (8 entries) fills and the core waits for room;
        | the read behind it waits until all of them are in Chip RAM
        movem.l %d0-%d7/%a0-%a6,(%a1)
        cmp.l   56(%a1),%a6
        OK      0x0E01
        cmp.l   #0xA3A31213,44(%a1)
        OK      0x0E02
        movea.l %a1,%a3
        cmp.l   (%a3)+,%d0
        OK      0x0E10
        cmp.l   (%a3)+,%d1
        OK      0x0E11
        cmp.l   (%a3)+,%d2
        OK      0x0E12
        cmp.l   (%a3)+,%d3
        OK      0x0E13
        cmp.l   (%a3)+,%d4
        OK      0x0E14
        cmp.l   (%a3)+,%d5
        OK      0x0E15
        cmp.l   (%a3)+,%d6
        OK      0x0E16
        cmp.l   (%a3)+,%d7
        OK      0x0E17
        cmp.l   (%a3)+,%a0
        OK      0x0E18
        cmp.l   (%a3)+,%a1
        OK      0x0E19
        cmp.l   (%a3)+,%a2
        OK      0x0E1A
        addq.l  #4,%a3
        cmp.l   (%a3)+,%a4
        OK      0x0E1C
        cmp.l   (%a3)+,%a5
        OK      0x0E1D
        cmp.l   (%a3)+,%a6
        OK      0x0E1E
        | a register write behind queued writes: the model notes what Chip RAM holds at $3441E when
        | the register is written.  It must be the last word of the block, each time
        .rept   6
        addq.l  #7,%d7
        movem.l %d0-%d7,0x100(%a1)
        move.w  %d0,(%a2)
        cmp.w   (%a2),%d7
        OK      0x0E20
        .endr
        | bytes and odd addresses through the queue (one, two and three cycles), read at once
        move.b  #0x5A,0x201(%a1)
        move.w  #0x1234,0x203(%a1)
        move.l  #0xCAFEF00D,0x205(%a1)
        cmp.b   #0x5A,0x201(%a1)
        OK      0x0E30
        cmp.w   #0x1234,0x203(%a1)
        OK      0x0E31
        cmp.l   #0xCAFEF00D,0x205(%a1)
        OK      0x0E32
        | a read-modify-write behind queued writes: its read waits for them, its write is not queued
        clr.l   0x220(%a1)
        tas     0x220(%a1)
        OK      0x0E33
        cmp.l   #0x80000000,0x220(%a1)
        OK      0x0E34
        lea     CUSTOM,%a5
        lea     s_que(%pc),%a0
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

        | ---- 6. interrupts.  D7 counts handler entries, D6 is the level (or vector) of the last one,
        |      D5 the levels in the order they came, D4 a CIA's interrupt data as the handler read it
        lea     hspur(%pc),%a0
        move.l  %a0,0x60                | vector 24: spurious interrupt
        lea     h1(%pc),%a0
        lea     0x64,%a1                | vectors 25 to 31: the autovectors
        moveq   #6,%d0
1:      move.l  %a0,(%a1)+
        addq.l  #4,%a0
        dbra    %d0,1b
        lea     hvec(%pc),%a0
        move.l  %a0,0x104               | vector $41
        move.w  #0x7FFF,INTENA(%a5)
        move.w  #0x7FFF,INTREQ(%a5)
        move.w  #0xC000+0x28A9,INTENA(%a5)      | master enable and one source of each level
        moveq   #0,%d5
        | each level from the request register: taken, acknowledged at that level, cleared by the handler
        lea     lvlbit(%pc),%a2
        moveq   #1,%d3
irq1:   moveq   #0,%d7
        move.w  #0x2000,%sr
        move.w  (%a2)+,%d0
        or.w    #0x8000,%d0
        move.w  %d0,INTREQ(%a5)
        bsr     irqwait
        move.w  #0x2700,%sr
        cmp.l   #1,%d7
        OK      0x0C01
        cmp.b   %d6,%d3
        OK      0x0C02
        move.w  BENCH+0x10,%d0          | the model saw the acknowledge cycle for this level
        lsr.w   #8,%d0
        cmp.b   %d0,%d3
        OK      0x0C03
        move.w  INTREQR(%a5),%d0
        and.w   #0x3FFF,%d0
        OK      0x0C04
        addq.l  #1,%d3
        cmp.b   #7,%d3
        bne.s   irq1
        cmp.l   #0x123456,%d5
        OK      0x0C05
        | the mask: level 2 waits behind mask 3, level 4 goes first, then level 2
        moveq   #0,%d5
        moveq   #0,%d7
        move.w  #0x2300,%sr
        move.w  #0x8008,INTREQ(%a5)
        moveq   #20,%d0
1:      dbra    %d0,1b
        tst.l   %d7
        OK      0x0C10
        move.w  #0x8080,INTREQ(%a5)
        bsr     irqwait
        cmp.l   #1,%d7
        OK      0x0C11
        cmp.l   #4,%d5
        OK      0x0C12
        moveq   #0,%d7
        move.w  #0x2000,%sr
        bsr     irqwait
        move.w  #0x2700,%sr
        cmp.l   #0x42,%d5
        OK      0x0C13
        | level 7 is taken whatever the mask
        moveq   #0,%d7
        move.w  #7,BENCH+0x14
        bsr     irqwait
        cmp.l   #1,%d7
        OK      0x0C18
        cmp.b   #7,%d6
        OK      0x0C19
        | an acknowledge answered with DTACK: the vector number comes from the data bus
        move.w  #0x41,BENCH+0x12
        move.w  #1,BENCH+0x10
        moveq   #0,%d7
        move.w  #0x2000,%sr
        move.w  #0x8800,INTREQ(%a5)     | level 5
        bsr     irqwait
        move.w  #0x2700,%sr
        move.w  #0,BENCH+0x10
        cmp.l   #1,%d7
        OK      0x0C20
        cmp.b   #0x41,%d6
        OK      0x0C21
        | an acknowledge answered with BERR: the spurious interrupt
        move.w  #2,BENCH+0x10
        moveq   #0,%d7
        move.w  #0x2000,%sr
        move.w  #0x8020,INTREQ(%a5)     | level 3
        bsr     irqwait
        move.w  #0x2700,%sr
        move.w  #0,BENCH+0x10
        cmp.l   #1,%d7
        OK      0x0C28
        cmp.b   #0x18,%d6
        OK      0x0C29
        | CIA-A, timer A, one shot of 31 clocks of E: level 2 through the PORTS line
        move.b  #0x7F,CIAA+0xD00        | no interrupt source enabled
        move.b  CIAA+0xD00,%d0          | and none left over
        move.b  #0x81,CIAA+0xD00        | timer A's enabled
        move.b  #30,CIAA+0x400          | the latch's low byte
        move.b  #0x08,CIAA+0xE00        | one-shot mode, counting E
        moveq   #0,%d7
        moveq   #0,%d4
        move.w  BENCH+0x18,%d3
        move.w  #0x2000,%sr
        move.b  #0,CIAA+0x500           | the high byte: loads the timer and starts it
        bsr     irqwait
        move.w  #0x2700,%sr
        move.w  BENCH+0x18,%d0
        sub.w   %d3,%d0                 | edges of E from before the start to after the handler
        cmp.l   #1,%d7
        OK      0x0C30
        cmp.b   #2,%d6
        OK      0x0C31
        cmp.b   #0x81,%d4               | the handler read: timer A, and the chip's request bit
        OK      0x0C32
        cmp.w   #62,%d0                 | not before 31 clocks of E
        bcc.s   1f
        move.w  #0x0C33,%d0
        bra     fail
1:      cmp.w   #400,%d0                | (every bus access of the handler is an edge or two of E)
        bls.s   1f
        move.w  #0x0C34,%d0
        bra     fail
1:      btst    #0,CIAA+0xE00           | a one-shot timer stops itself
        OK      0x0C35
        cmp.b   #30,CIAA+0x400          | and holds the latch's value again
        OK      0x0C36
        tst.b   CIAA+0xD00              | reading cleared the interrupt data
        OK      0x0C37
        | CIA-B, timer B, continuous: level 6 through the EXTER line, twice
        move.b  #0x7F,CIAB+0xD00
        move.b  CIAB+0xD00,%d0
        move.b  #0x82,CIAB+0xD00
        move.b  #200,CIAB+0x600         | (long enough for the handler to end before the next one)
        move.b  #0,CIAB+0x700           | the timer is stopped: it takes the latch
        moveq   #0,%d7
        moveq   #0,%d4
        move.w  #0x2000,%sr
        move.b  #0x01,CIAB+0xF00        | start, continuous
        move.l  #40000,%d0
1:      cmp.l   #2,%d7
        bcc.s   2f
        subq.l  #1,%d0
        bne.s   1b
2:      move.b  #0x00,CIAB+0xF00        | stop
        move.w  #0x2700,%sr
        move.b  #0x7F,CIAB+0xD00
        move.b  CIAB+0xD00,%d0
        cmp.l   #2,%d7
        OK      0x0C38
        cmp.b   #6,%d6
        OK      0x0C39
        cmp.b   #0x82,%d4
        OK      0x0C3A
        | the handler clears the request and lowers the mask in its next instruction, both already
        | fetched: the level the core then sees must be the level after the clearing, as it is for
        | a 68000 (no second entry)
        lea     hsetw(%pc),%a0
        move.l  %a0,0x6C                | level 3: cleared by a write to the request register
        lea     hsetr(%pc),%a0
        move.l  %a0,0x68                | level 2: cleared by reading the CIA's interrupt data
        move.w  #0x2000,%d3
        moveq   #0x70,%d1
        lea     INTREQ(%a5),%a1
        moveq   #0,%d7
        move.w  %d3,%sr
        move.w  #0x8020,INTREQ(%a5)
        bsr     irqwait
        moveq   #20,%d0
1:      dbra    %d0,1b
        move.w  #0x2700,%sr
        cmp.l   #1,%d7
        OK      0x0C40
        lea     CIAA+0xD00,%a1
        move.b  #0x81,(%a1)
        move.b  #2,CIAA+0x400
        moveq   #0,%d7
        move.w  %d3,%sr
        move.b  #0,CIAA+0x500
        bsr     irqwait
        moveq   #20,%d0
1:      dbra    %d0,1b
        move.w  #0x2700,%sr
        cmp.l   #1,%d7
        OK      0x0C41
        move.b  #0x7F,CIAA+0xD00
        move.w  #0x7FFF,INTENA(%a5)
        lea     s_irq(%pc),%a0
        bsr     puts

        | ---- 8. bus arbitration: another master takes the bus with BR, BG and BGACK
        lea     0x34000,%a3
        moveq   #23,%d0
1:      clr.w   (%a3)+                  | its counter and its data
        dbra    %d0,1b
        lea     0x34000,%a3
        clr.l   0x100(%a3)
        move.w  BENCH+0x20,%d3
        move.w  #0x0308,BENCH+0x20      | 8 cycles, 4 clocks from now
        moveq   #0,%d1
1:      addq.l  #1,0x100(%a3)           | a loop in Chip RAM: it stops while the bus is away
        addq.l  #1,%d1
        move.w  BENCH+0x20,%d0
        cmp.w   %d0,%d3
        bne.s   2f
        cmp.l   #2000,%d1
        bne.s   1b
2:      cmp.w   %d0,%d3                 | the master has had the bus
        bne.s   1f
        move.w  #0x0D01,%d0
        bra     fail
1:      cmp.l   0x100(%a3),%d1          | the loop lost nothing
        OK      0x0D02
        lea     0x10(%a3),%a0           | what the master wrote is in Chip RAM
        move.w  #0xA500,%d0
3:      cmp.w   (%a0)+,%d0
        OK      0x0D03
        addq.w  #1,%d0
        cmp.w   #0xA508,%d0
        bne.s   3b
        tst.w   (%a0)                   | and no more than that
        OK      0x0D04
        | a request that goes away again without BGACK
        move.w  BENCH+0x26,%d3
        move.w  #0x8201,BENCH+0x20
        move.l  #2000,%d1
1:      move.w  BENCH+0x26,%d0
        cmp.w   %d0,%d3
        bne.s   2f
        subq.l  #1,%d1
        bne.s   1b
        move.w  #0x0D05,%d0
        bra     fail
2:      cmp.l   #0x11111111,0x0         | the bus works as before
        OK      0x0D06
        | requests at random moments while TAS and CAS run: never a grant between a read and its write
        lea     0x200(%a3),%a0
        moveq   #0,%d2
        move.w  %d2,(%a0)
        move.w  BENCH+0x20,%d3
        move.w  #1,BENCH+0x22
        move.w  #6,BENCH+0x24
        moveq   #79,%d1
3:      tas     (%a0)
        OK      0x0D10                  | it was zero
        move.b  %d2,(%a0)
        dbra    %d1,3b
        moveq   #39,%d1
        moveq   #0,%d0
        move.w  #0x1234,%d4
3:      cas.w   %d0,%d4,(%a0)           | 0 becomes $1234
        OK      0x0D11
        cas.w   %d4,%d0,(%a0)           | and 0 again
        OK      0x0D12
        dbra    %d1,3b
        move.w  #0,BENCH+0x24
        move.w  #0,BENCH+0x22
        move.w  BENCH+0x20,%d0
        sub.w   %d3,%d0
        cmp.w   #20,%d0                 | the master had the bus many times meanwhile
        bcc.s   1f
        move.w  #0x0D13,%d0
        bra     fail
1:      tst.w   (%a3)                   | and its writes are in Chip RAM
        bne.s   1f
        move.w  #0x0D14,%d0
        bra     fail
1:      lea     s_arb(%pc),%a0
        bsr     puts

        | ---- HALT and BERR from outside
        | HALT alone: the bus stops for as long as the line is low; arbitration goes on meanwhile
        move.w  BENCH+0x18,%d3          | E edges so far
        move.w  BENCH+0x28,%d2          | tenures of the other master that ended while HALT was low
        move.w  #0x6404,BENCH+0x20      | the other master: 4 cycles, 101 clocks from now
        move.w  #200,BENCH+0x28         | HALT low for 200 clocks of 7M, 8 clocks from now
        nop
        nop
        move.w  BENCH+0x18,%d0          | (one of these accesses waits for HALT)
        sub.w   %d3,%d0
        cmp.w   #38,%d0                 | 200 clocks of 7M are 40 edges of E
        bcc.s   1f
        move.w  #0x0F01,%d0
        bra     fail
1:      move.w  BENCH+0x28,%d0
        cmp.w   %d2,%d0                 | the other master had the bus meanwhile
        bne.s   1f
        move.w  #0x0F03,%d0
        bra     fail
1:
        cmp.l   #0x11111111,0x0
        OK      0x0F04
        | BERR together with HALT (a 68000 would run the cycle again): taken as a bus error
        lea     buserr(%pc),%a0
        move.l  %a0,0x08
        move.l  %sp,%a3
        move.w  #1,BENCH+0x2C
        lea     1f(%pc),%a2
        moveq   #0,%d5
        tst.w   BERRA
        moveq   #1,%d5
1:      cmp.l   #0xBE,%d5
        OK      0x0F10
        move.w  #0,BENCH+0x2C
        | BERR in the second cycle of an access that takes two: a long word and an odd word across
        | the edge of the area that answers with BERR
        lea     1f(%pc),%a2
        moveq   #0,%d5
        tst.l   BERRA-2
        moveq   #1,%d5
1:      cmp.l   #0xBE,%d5
        OK      0x0F11
        lea     1f(%pc),%a2
        moveq   #0,%d5
        tst.w   BERRA-1
        moveq   #1,%d5
1:      cmp.l   #0xBE,%d5
        OK      0x0F12
        lea     2f(%pc),%a2
        moveq   #0,%d5
        move.l  %d5,BERRA-2
        nop
        nop
        nop
        nop
2:      cmp.l   #0xBE,%d5
        OK      0x0F13
        cmp.l   #0x11111111,0x0
        OK      0x0F14
        lea     s_halt(%pc),%a0
        bsr     puts

        | ---- the RESET instruction: the Amiga is reset, the core is not
        move.l  #0x600DCAFE,%d4
        lea     0x34500,%a1
        movem.l %d0-%d7,(%a1)           | eight writes in the queue: the reset pulse waits for them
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
        cmp.l   16(%a1),%d4             | the queued writes were finished before the pulse
        OK      0x0905
        cmp.l   28(%a1),%d7
        OK      0x0906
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

        | ---- interrupt handlers
h1:     moveq   #1,%d6
        bra.s   hcom
        moveq   #2,%d6
        bra.s   hcom
        moveq   #3,%d6
        bra.s   hcom
        moveq   #4,%d6
        bra.s   hcom
        moveq   #5,%d6
        bra.s   hcom
        moveq   #6,%d6
        bra.s   hcom
        moveq   #7,%d6
        nop
hcom:   addq.l  #1,%d7
        lsl.l   #4,%d5
        or.b    %d6,%d5
        cmp.b   #2,%d6
        bne.s   1f
        move.b  CIAA+0xD00,%d4          | reading a CIA's interrupt data takes its request away
1:      cmp.b   #6,%d6
        bne.s   2f
        move.b  CIAB+0xD00,%d4
2:      cmp.b   #7,%d6
        bne.s   3f
        move.w  #0,BENCH+0x14
3:      move.w  lvlclr-2(%pc,%d6.w*2),INTREQ(%a5)       | clear this level's request bits
        rte
lvlclr: .word   0x0007, 0x0008, 0x0070, 0x0780, 0x1800, 0x2000, 0x0000
lvlbit: .word   0x0001, 0x0008, 0x0020, 0x0080, 0x0800, 0x2000
hsetw:  addq.l  #1,%d7
        move.w  %d1,(%a1)
        move.w  %d3,%sr
        nop
        rte
hsetr:  addq.l  #1,%d7
        move.b  (%a1),%d4
        move.w  %d3,%sr
        nop
        rte
hvec:   moveq   #0x41,%d6
        addq.l  #1,%d7
        move.w  #0x0800,INTREQ(%a5)
        rte
hspur:  moveq   #0x18,%d6
        addq.l  #1,%d7
        move.w  #0x0070,INTREQ(%a5)
        rte
        | wait until a handler has run (D7 not zero), with a limit
irqwait: move.l #40000,%d0
1:      tst.l   %d7
        bne.s   2f
        subq.l  #1,%d0
        bne.s   1b
2:      rts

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
s_que:  .asciz  "Chip RAM write queue: full, order against reads and register writes, odd addresses, TAS: ok\n"
s_none: .asciz  "above the 24-bit space: zero, no cycle: ok\n"
s_trap: .asciz  "exception through Chip RAM: ok\n"
s_berr: .asciz  "bus error, read and write: ok\n"
s_irq:  .asciz  "interrupts: six levels, mask, level 7, vector, spurious, CIA timers, settled level: ok\n"
s_arb:  .asciz  "bus arbitration: grant, withdrawn request, no grant inside TAS and CAS: ok\n"
s_halt: .asciz  "HALT and BERR from outside: the bus stops, arbitration goes on, BERR with HALT, BERR in a second cycle: ok\n"
s_reset: .asciz "RESET instruction: ok, clocks of 7M low: "
s_st1:  .asciz  "asking for a reset from outside\n"
s_warm1: .asciz "warm start 1 (RESET): ok\n"
s_warm2: .asciz "warm start 2 (RESET and HALT): ok\n"
s_done: .asciz  "done\n"
        .even
