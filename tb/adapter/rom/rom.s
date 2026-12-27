| The adapter's test ROM: start-up and bus tests, interrupts, arbitration, the
| Chip RAM queue, autoconfig, fast RAM, the caches, the control board with its
| boot ROM, MapROM (docs/ADAPTER_ARCH.md section 8.2, items 1 to 10), and reset
| in both directions.  Written for this project; it is not a Kickstart and holds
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
|   $F00034 r  marks at $09000020 that the bench saw while another master had the bus
|   $F00038 r  read cycles the model's ROM has answered (low 16 bits)
|   $E80000    (when the adapter's boards are done) the model's own expansion board: type $C1,
|              product $42; configured, it reads $B64A at its base and has a word at base+2
| Marks for the bench (tb_adapter.cpp): writes to $09000010-$09000020, where nothing is.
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
        .equ    ACFG,   0xE80000
        .equ    CTL,    0xE90000        | where the test puts the control board
        .equ    DIAGCPY,0x030000        | item 9: the copy of the boot ROM,
        .equ    FAKEXEC,0x031000        | the stand-in for ExecBase,
        .equ    AMLREC, 0x031800        | and what AddMemList was called with
        .equ    FAST32, 0x08000000
        .equ    BCLOAD, 0x08010000
        .equ    BCSTUB, 0x080001F4      | the stub's NOP is then at $08000200, where the bench stops its count
        .equ    BCSTACK,0x08030000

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
        | the same, with D6 added to the number (which region of fast RAM)
        .macro  OKR id
        beq.s   7f
        move.w  #\id,%d0
        add.w   %d6,%d0
        bra     fail
7:
        .endm
        | read an autoconfig register (two nibbles) and compare
        .macro  ACR reg, val, id
        moveq   #\reg,%d0
        bsr     acreg
        cmp.b   #\val,%d0
        OK      \id
        .endm
        | the RESET instruction, and the overlay off again
        | (S5, the ROM assembled with IDENT) The table of the identity mapping is in Chip RAM, and a reset of
        | the Amiga puts the ROM over Chip RAM (the overlay): a search of the tables would then read the ROM.
        | The RESET instruction leaves the 68030's TC as it is, so translation is switched off before it, as
        | an operating system does before it resets the machine, and on again when the overlay is off.
        | PMOVE (xxx).L,TC written as words (the ROM is assembled for a 68020).
        .macro  TROFF
        .ifdef  IDENT
        .word   0xF039,0x4000
        .long   ident_off
        .endif
        .endm
        .macro  TRON
        .ifdef  IDENT
        .word   0xF039,0x4000
        .long   ident_tc
        .endif
        .endm
        .macro  RSTAMIGA
        TROFF
        reset
        move.b  #0x03,CIAA+0x200
        move.b  #0x02,CIAA
        TRON
        .endm

        .text
rom:    .long   STACK                   | initial stack pointer (used only once the overlay is off)
        .long   start
        .ascii  "cr68020 adapter test ROM A6"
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
        .ifdef  IDENT
        .include "adapter/rom/ident.s"  | (S5) the 68030's translation on, every address onto itself
        .endif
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
        .ifdef  IDENT
        | (S5) the same with the translation cache emptied inside the handler: the clearing write then waits
        | for a search of the tables inside the MMU block while the core goes on to lower its mask
        lea     hsetwf(%pc),%a0
        move.l  %a0,0x6C
        moveq   #0,%d7
        move.w  %d3,%sr
        move.w  #0x8020,INTREQ(%a5)
        bsr     irqwait
        moveq   #20,%d0
1:      dbra    %d0,1b
        move.w  #0x2700,%sr
        cmp.l   #1,%d7
        OK      0x0C41
        .endif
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

        | ---- 4. autoconfig.  The adapter's fast RAM board waits at $E80000 (no bus cycle: the model
        |      objects to one while the chain's output is high)
        ACR     0x00, 0xE0, 0x1101      | type: Zorro II, memory, 8 MB
        ACR     0x04, 0xF2, 0x1102      | product 13, inverted
        ACR     0x08, 0x7F, 0x1103      | flags $80, inverted
        ACR     0x10, 0xEB, 0x1104      | manufacturer $144A, inverted
        ACR     0x14, 0xB5, 0x1105
        ACR     0x0C, 0xFF, 0x1106      | the rest: zero, inverted
        ACR     0x18, 0xFF, 0x1107
        ACR     0x40, 0xFF, 0x1108
        cmp.w   #0xEFFF,ACFG            | a word
        OK      0x1109
        move.b  %d0,ACFG+0x4C           | shut up: it comes back with 4 MB, 2 MB, 1 MB
        ACR     0x00, 0xE7, 0x110A
        move.b  %d0,ACFG+0x4C
        ACR     0x00, 0xE6, 0x110B
        move.w  %d0,ACFG+0x4C           | (as a word)
        ACR     0x00, 0xE5, 0x110C
        ACR     0x04, 0xF2, 0x110D
        move.b  %d0,ACFG+0x4C           | and then it gives up: the control board shows
        ACR     0x00, 0xD1, 0x1120      | type: Zorro II, boot vector valid, 64 KB
        ACR     0x04, 0xF1, 0x1121      | product 14, inverted
        ACR     0x08, 0xFF, 0x1122      | flags 0, inverted
        ACR     0x10, 0xEB, 0x1123      | manufacturer $144A, inverted
        ACR     0x14, 0xB5, 0x1124
        ACR     0x28, 0xDF, 0x1125      | boot vector $2000, inverted
        ACR     0x2C, 0xFF, 0x1126
        ACR     0x0C, 0xFF, 0x1127
        move.b  %d0,ACFG+0x4C           | shut up, it stays away: the next board of the chain is at $E80000
        ACR     0x00, 0xC1, 0x110E      | (the model's: these are cycles on the bus)
        ACR     0x04, 0xBD, 0x110F
        move.b  #0xE9,ACFG+0x48
        cmp.w   #0xB64A,0xE90000
        OK      0x1110
        move.w  #0x1234,0xE90002
        cmp.w   #0x1234,0xE90002
        OK      0x1111
        RSTAMIGA                           | every board forgets
        ACR     0x00, 0xE0, 0x1112
        move.b  %d0,ACFG+0x4C           | this time: 4 MB at $400000
        ACR     0x00, 0xE7, 0x1113
        move.b  #0x00,ACFG+0x4A
        move.b  #0x40,ACFG+0x48
        ACR     0x00, 0xD1, 0x1114      | configured: the next board shows (the control board)
        move.l  #0xFA574D42,0x400000
        move.l  #0x12344321,0x7FFFFC
        cmp.l   #0xFA574D42,0x400000
        OK      0x1115
        cmp.l   #0x12344321,0x7FFFFC
        OK      0x1116
        RSTAMIGA
        ACR     0x00, 0xE0, 0x1117
        move.b  #0x00,ACFG+0x4A         | 8 MB at $200000, as an A500 gets it
        move.b  #0x20,ACFG+0x48
        ACR     0x00, 0xD1, 0x1118
        move.b  #0x90,ACFG+0x4A         | the control board at $E90000 (the low nibble alone does nothing)
        ACR     0x00, 0xD1, 0x1128
        move.b  #0xE9,ACFG+0x48
        cmp.w   #0x544D,CTL+0xF000
        OK      0x1129
        ACR     0x00, 0xC1, 0x112A
        move.b  #0xEA,ACFG+0x48         | the model's board too
        cmp.w   #0xB64A,0xEA0000
        OK      0x1119
        cmp.l   #0xFA574D42,0x200000    | the board's first long word, as it was left (refresh went on)
        OK      0x111A
        cmp.l   #0x12344321,0x5FFFFC
        OK      0x111B
        cmp.l   #0x11111111,0x0         | Chip RAM is where it was
        OK      0x111C
        lea     s_acfg(%pc),%a0
        bsr     puts

        | ---- 9. the control board: its registers, and its boot ROM used as expansion.library uses it
        cmp.l   #0x544D0100,CTL+0xF000  | the identification word and the version
        OK      0x1301
        cmp.b   #0x4D,CTL+0xF001
        OK      0x1302
        tst.l   CTL+0xF004
        OK      0x1303
        cmp.l   #0x00544D01,CTL+0xEFFF  | across the end of the ROM's space, at an odd address
        OK      0x1304
        tst.l   CTL+0xF008              | nothing is set after power-up
        OK      0x1305
        tst.l   CTL+0xFFFC
        OK      0x1306
        move.w  #0x0001,CTL+0xF00A      | the mode register: not without the key
        tst.w   CTL+0xF00A
        OK      0x1307
        move.w  #0x5A01,CTL+0xF00A
        cmp.w   #1,CTL+0xF00A
        OK      0x1308
        cmp.b   #1,CTL+0xF00B
        OK      0x1309
        move.b  #0x00,CTL+0xF00B        | bytes and long words write nothing
        move.b  #0x5A,CTL+0xF00A
        move.l  #0x5A005A00,CTL+0xF008
        move.w  #0x5A00,CTL+0xF00C      | and other addresses are not the register
        move.w  #0x5A00,CTL+0x700A
        cmp.l   #0x00000001,CTL+0xF008
        OK      0x130A
        move.w  #0x5A00,CTL+0xF00A
        tst.w   CTL+0xF00A
        OK      0x130B
        | what expansion.library does with a board whose type says "boot vector valid": the image
        | is at the board's base plus the vector; its first byte says how to read it and when to
        | call it; the boot point must not be zero; da_Size bytes are copied to memory, by words
        lea     CTL,%a0
        add.l   #0x2000,%a0
        move.b  (%a0),%d0
        and.b   #0xF0,%d0
        cmp.b   #0x90,%d0               | word wide, called at configuration time
        OK      0x1310
        tst.w   6(%a0)
        sne     %d0
        cmp.b   #0xFF,%d0
        OK      0x1311
        move.w  2(%a0),%d1              | da_Size
        cmp.w   #14,%d1
        scc     %d0
        cmp.b   #0xFF,%d0
        OK      0x1312
        cmp.w   #0x800,%d1
        sls     %d0
        cmp.b   #0xFF,%d0
        OK      0x1313
        lea     DIAGCPY,%a1
        addq.w  #1,%d1
        lsr.w   #1,%d1
        subq.w  #1,%d1
        move.w  %d1,%d2
1:      move.w  (%a0)+,(%a1)+
        dbra    %d1,1b
        lea     CTL,%a0                 | the ROM repeats every 2 KB: the same bytes at the base
        lea     DIAGCPY,%a1
1:      cmpm.w  (%a0)+,(%a1)+
        dbne    %d2,1b
        OK      0x1314
        | a stand-in for exec: AddMemList's entry (-618) jumps to a routine here that records
        | its arguments and then spoils the registers a library call may spoil
        lea     FAKEXEC,%a6
        move.w  #0x4EF9,-618(%a6)
        move.l  #amlrec,-616(%a6)
        lea     AMLREC,%a0
        moveq   #7,%d0
1:      clr.l   (%a0)+
        dbra    %d0,1b
        move.l  #0xD2D2D2D2,%d2
        move.l  #0xD3D3D3D3,%d3
        move.l  #0xD4D4D4D4,%d4
        move.l  #0xD5D5D5D5,%d5
        move.l  #0xD6D6D6D6,%d6
        move.l  #0xD7D7D7D7,%d7
        lea     CTL,%a0                 | A0 the board, A2 the copy, A3 its ConfigDev, A5 ExpansionBase
        lea     DIAGCPY,%a2
        lea     0xA3A3A3A2,%a3
        lea     0xA4A4A4A4,%a4
        lea     0xA5A5A5A4,%a5
        move.l  %sp,AMLREC+28
        move.w  4(%a2),%d0              | da_DiagPoint
        jsr     (%a2,%d0.w)
        cmp.l   AMLREC+28,%sp
        beq.s   1f
        move.l  AMLREC+28,%sp
        move.w  #0x1315,%d0
        bra     fail
1:      cmp.l   #0xA5A5A5A4,%a5
        sne     %d1
        lea     CUSTOM,%a5
        tst.b   %d1
        OK      0x1316
        tst.l   %d0                     | not zero: the copy is kept
        sne     %d0
        cmp.b   #0xFF,%d0
        OK      0x1317
        lea     AMLREC,%a0
        cmp.l   #1,24(%a0)              | AddMemList was called once
        OK      0x1318
        cmp.l   #0x01000000,(%a0)       | D0: 16 MB
        OK      0x1319
        cmp.l   #5,4(%a0)               | D1: fast and public
        OK      0x131A
        cmp.l   #10,8(%a0)              | D2: priority 10
        OK      0x131B
        cmp.l   #FAST32,12(%a0)         | A0: the base
        OK      0x131C
        lea     DIAGCPY,%a1
        add.w   8(%a1),%a1              | A1: the name, in the copy
        cmp.l   16(%a0),%a1
        OK      0x131D
        cmp.l   #0x62617365,(%a1)       | "base"
        OK      0x131E
        cmp.l   #FAKEXEC,20(%a0)        | A6: exec
        OK      0x131F
        cmp.l   #0xD2D2D2D2,%d2         | the registers a routine must keep
        OK      0x1320
        cmp.l   #0xD3D3D3D3,%d3
        OK      0x1321
        cmp.l   #0xD4D4D4D4,%d4
        OK      0x1322
        cmp.l   #0xD5D5D5D5,%d5
        OK      0x1323
        cmp.l   #0xD6D6D6D6,%d6
        OK      0x1324
        cmp.l   #0xD7D7D7D7,%d7
        OK      0x1325
        cmp.l   #DIAGCPY,%a2
        OK      0x1326
        cmp.l   #0xA3A3A3A2,%a3
        OK      0x1327
        cmp.l   #0xA4A4A4A4,%a4
        OK      0x1328
        cmp.l   #FAKEXEC,%a6
        OK      0x1329
        lea     s_ctl(%pc),%a0
        bsr     puts

        | ---- 5. fast RAM: the board in the Zorro II space and the 16 MB at $08000000
        lea     0x200000,%a4
        move.l  #0x800000,%d4
        moveq   #0,%d6
        bsr     ftest
        lea     FAST32,%a4
        move.l  #0x1000000,%d4
        move.w  #0x100,%d6
        bsr     ftest
        cmp.l   #0xFFDFFFFF,0x200000    | two regions, two memories
        OK      0x1201
        cmp.l   #0xF7FFFFFF,FAST32
        OK      0x1202
        lea     s_fast(%pc),%a0
        bsr     puts

        | ---- fast RAM goes on while another master has the bus (the bench counts the marks it sees
        |      in that time)
        lea     acode(%pc),%a0
        lea     FAST32+0x60000,%a1
        moveq   #(acend-acode)/2-1,%d0
1:      move.w  (%a0)+,(%a1)+
        dbra    %d0,1b
        lea     FAST32+0x61000,%a2
        .ifdef  IDENT
        moveq   #0,%d1                  | (S5) one turn first: the loop's three pages are then in the translation
        jsr     FAST32+0x60000          | cache, and no search of the tables (in Chip RAM) has to wait for the bus
        .endif
        clr.l   (%a2)
        move.w  BENCH+0x34,%d5
        move.w  BENCH+0x20,%d3
        move.w  #399,%d1
        move.w  #0x3C10,BENCH+0x20      | 16 cycles, 60 clocks from now: the loop is running by then
        jsr     FAST32+0x60000
        cmp.l   #400,(%a2)
        OK      0x1601
        move.w  BENCH+0x20,%d0          | the master has had the bus
        cmp.w   %d0,%d3
        bne.s   2f
        move.w  #0x1602,%d0
        bra     fail
2:      move.w  BENCH+0x34,%d0          | and the loop ran meanwhile
        sub.w   %d5,%d0
        cmp.w   #5,%d0
        bcc.s   2f
        move.w  #0x1603,%d0
        bra     fail
2:
        | ---- Chip RAM writes from fast RAM do not hold the core up (the bench measures)
        lea     qcode(%pc),%a0
        lea     FAST32+0x62000,%a1
        moveq   #(qcend-qcode)/2-1,%d0
1:      move.w  (%a0)+,(%a1)+
        dbra    %d0,1b
        lea     0x34600,%a1
        .ifdef  IDENT
        tst.b   (%a1)                   | (S5) the page's translation is in the cache before the bench measures
        .endif
        lea     FAST32+0x63000,%a2
        move.l  #0x0A0B0C0D,%d0
        move.l  #0x71727374,%d7
        jsr     FAST32+0x62000
        cmp.l   28(%a1),%d7
        OK      0x1701
        cmp.l   (%a1),%d0
        OK      0x1702
        lea     s_away(%pc),%a0
        bsr     puts

        | ---- the caches (docs/ADAPTER_SPEC.md section 13): the code at `ccode`, run in the 32-bit
        |      region and in the Zorro II board
        | (C1) first the cache switch's first case: nothing has written CACR yet
        lea     swcode(%pc),%a0
        lea     FAST32+0xA0000,%a1
        move.w  #(swend-swcode)/2-1,%d0
2:      move.w  (%a0)+,(%a1)+
        dbra    %d0,2b
        jsr     FAST32+0xA0000
        tst.w   %d0
        beq.s   1f
        bra     fail
1:      lea     FAST32+0x70000,%a1
        bsr     ccopy
        jsr     FAST32+0x70000
        tst.w   %d0
        beq.s   1f
        bra     fail
1:      lea     0x270000,%a1
        bsr     ccopy
        jsr     0x270000
        tst.w   %d0
        beq.s   1f
        add.w   #0x100,%d0
        bra     fail
1:      jsr     FAST32+0xA0004          | (C1) the cache switch, every state; it leaves both caches on
        tst.w   %d0
        beq.s   1f
        bra     fail
1:      lea     s_cache(%pc),%a0
        bsr     puts

        | ---- bench c (bench/bench_c.c) in fast RAM, stack in fast RAM: twice, the bench times the
        |      second pass
        lea     bcbin(%pc),%a0
        lea     BCLOAD,%a1
        move.w  #bcend-bcbin-1,%d0
1:      move.b  (%a0)+,(%a1)+
        dbra    %d0,1b
        lea     bstub(%pc),%a0
        lea     BCSTUB,%a1
        moveq   #(bsend-bstub)/2-1,%d0
1:      move.w  (%a0)+,(%a1)+
        dbra    %d0,1b
        move.l  %sp,0x34700
        lea     BCSTACK,%sp
        jsr     BCSTUB
        move.l  0x34700,%sp
        lea     CUSTOM,%a5
        cmp.l   #0x61FEF797,%d0
        OK      0x1801
        lea     s_bc(%pc),%a0
        bsr     puts

        | ---- 7. MapROM.  Load: writes to the ROM's addresses go to the image in the SDRAM.  This
        |      ROM is copied there, and three places of the copy are changed: a mark, a routine's
        |      result, and the reset vector
        move.w  #0x5A01,CTL+0xF008
        cmp.w   #1,CTL+0xF008
        OK      0x1401
        lea     rom,%a0
        move.l  #(romend-rom+3)/4,%d0
1:      move.l  (%a0),(%a0)+
        subq.l  #1,%d0
        bne.s   1b
        move.l  #0x4D415052,mapmark     | 'MAPR'
        move.w  #0x7002,maprtn
        move.l  #start2,rom+4
        move.l  #0x12345678,0xFFFFFC    | the image's last long word
        cmp.l   #0x524F4D21,mapmark     | reads still come from the ROM
        OK      0x1402
        bsr     maprtn
        cmp.b   #1,%d0
        OK      0x1403
        cmp.l   #start,rom+4
        OK      0x1404
        move.w  #0x5A03,CTL+0xF008      | active: from here on this program runs from the image
        cmp.l   #0x4D415052,mapmark
        OK      0x1405
        bsr     maprtn
        cmp.b   #2,%d0
        OK      0x1406
        cmp.l   #0x12345678,0xFFFFFC
        OK      0x1407
        cmp.l   #start2,rom+4
        OK      0x1408
        move.l  #0x4D415032,mapmark     | load is still on: the image can be written ('MAP2')
        cmp.l   #0x4D415032,mapmark
        OK      0x1409
        move.w  #0x5A02,CTL+0xF008      | active alone: writes are dropped
        move.l  #0xDEADBEEF,mapmark
        move.b  #0xEE,mapmark+1
        cmp.l   #0x4D415032,mapmark
        OK      0x140A
        move.w  #0x0000,CTL+0xF008      | not without the key
        move.w  #0xA500,CTL+0xF008
        cmp.w   #2,CTL+0xF008
        OK      0x140B
        move.w  BENCH+0x38,%d5          | no cycle reaches the ROM while the image is active
        lea     rom,%a0
        moveq   #63,%d0
1:      tst.l   (%a0)+
        dbra    %d0,1b
        bsr     maprtn
        cmp.w   BENCH+0x38,%d5
        OK      0x140C
        move.w  #0x5A00,CTL+0xF008      | off, right after the routine was run from the image:
        bsr     maprtn                  | the ROM's routine answers
        cmp.b   #1,%d0
        OK      0x140D
        cmp.l   #0x524F4D21,mapmark
        OK      0x140E
        cmp.w   BENCH+0x38,%d5          | and the ROM is read again
        sne     %d0
        cmp.b   #0xFF,%d0
        OK      0x140F
        move.w  #0x5A02,CTL+0xF008      | and on again
        bsr     maprtn
        cmp.b   #2,%d0
        OK      0x1410
        move.w  #0x5A03,CTL+0xF008      | active and load stay on for the resets below
        lea     s_map(%pc),%a0
        bsr     puts

        | ---- the RESET instruction: the Amiga is reset, the core is not
        TROFF
        move.l  #0x600DCAFE,%d4
        lea     0x34500,%a1
        movem.l %d0-%d7,(%a1)           | eight writes in the queue: the reset pulse waits for them
        movem.l %d0-%d7/%a0-%a3,-(%sp)  | (C1) the caches off before the RESET instruction
        jsr     FAST32+0xA0008
        tst.w   %d0
        beq.s   1f
        bra     fail
1:      movem.l (%sp)+,%d0-%d7/%a0-%a3
        movem.l %d0-%d7,(%a1)
        reset
        suba.l  %a0,%a0
        move.l  (%a0),%d0               | the CIAs were reset: the overlay is back
        cmp.l   rom(%pc),%d0
        OK      0x0901
        move.b  #0x03,CIAA+0x200
        move.b  #0x02,CIAA
        TRON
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
        cmp.l   #0x4D415032,mapmark     | MapROM: the image is still what is read,
        OK      0x1411
        bsr     acfgall                 | (the boards were reset: the control board is configured again)
        cmp.w   #2,CTL+0xF008           | active survived, load did not
        OK      0x1412
        move.w  #0x5A03,CTL+0xF008      | load again, for the reset from outside
        jsr     FAST32+0xA000C          | (C1) the RESET instruction has given the caches back; strict mode
        tst.w   %d0
        beq.s   1f
        bra     fail
1:      moveq   #0,%d4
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
        moveq   #0,%d0                  | (C1) both caches off: the reset must give them back
        movec   %d0,%cacr
        move.w  #20,BENCH+2             | RESET alone, 20 clocks
        lea     BUF,%a0
1:      tst.l   (%a0)
        tst.w   2(%a0)
        bra.s   1b

        | ================================================== warm start 1
warm1:  cmp.l   #0x494D4147,%d4         | MapROM: the reset vector was the image's (start2)
        OK      0x1413
        bsr     acfgall
        cmp.w   #2,CTL+0xF008           | active survived the reset from outside, load did not
        OK      0x1414
        move.w  #0x5A03,CTL+0xF008
        jsr     FAST32+0xA0000          | (C1) CACR reads 0 and both caches are on
        tst.w   %d0
        beq.s   1f
        bra     fail
1:      moveq   #0,%d4
        lea     s_warm1(%pc),%a0
        bsr     puts
        cmp.l   #0xC00001D2,BUF+8       | Chip RAM survived the reset
        OK      0x0A01
        move.l  #0x53543032,MAGIC
        moveq   #0,%d0                  | (C1) off again, for this reset
        movec   %d0,%cacr
        move.w  #0x8000+30,BENCH+2      | RESET and HALT, 30 clocks
        lea     BUF+0x100,%a0
        moveq   #0,%d0
1:      move.l  %d0,(%a0)
        move.b  %d0,5(%a0)
        addq.l  #1,%d0
        bra.s   1b

        | ================================================== warm start 2
warm2:  cmp.l   #0x494D4147,%d4
        OK      0x1415
        bsr     acfgall
        cmp.w   #2,CTL+0xF008
        OK      0x1416
        bsr     maprtn
        cmp.b   #2,%d0
        OK      0x1417
        move.w  #0x5A00,CTL+0xF008      | MapROM off: the ROM again
        bsr     maprtn
        cmp.b   #1,%d0
        OK      0x1418
        cmp.l   #0x524F4D21,mapmark
        OK      0x1419
        jsr     FAST32+0xA0000          | (C1) as after the first reset
        tst.w   %d0
        beq.s   1f
        bra     fail
1:
        lea     s_warm2(%pc),%a0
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
        .ifdef  IDENT
hsetwf: addq.l  #1,%d7
        .word   0xF000,0x2400           | pflusha
        move.w  %d1,(%a1)
        move.w  %d3,%sr
        nop
        rte
        .endif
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

        | ---- MapROM (item 7): the reset vector of the image, a routine and a mark that differ
        |      between the ROM and the image
start2: move.l  #0x494D4147,%d4         | 'IMAG'
        bra     start
maprtn: moveq   #1,%d0
        rts
        .balign 4
mapmark: .long  0x524F4D21              | 'ROM!'
        | all three boards configured: fast RAM at $200000, the control board, the model's
acfgall: move.b #0x00,ACFG+0x4A
        move.b  #0x20,ACFG+0x48
        move.b  #0xE9,ACFG+0x48
        move.b  #0xEA,ACFG+0x48
        rts

        | ---- the stand-in for AddMemList (item 9)
amlrec: movem.l %d0-%d2/%a0-%a1,AMLREC
        move.l  %a6,AMLREC+20
        addq.l  #1,AMLREC+24
        moveq   #-1,%d0
        moveq   #-1,%d1
        move.l  %d0,%a0
        move.l  %d0,%a1
        rts

        | ---- an autoconfig register: D0 = its offset; gives the byte as the two nibbles show it
acreg:  lea     ACFG,%a0
        move.b  (%a0,%d0.w),%d1
        and.w   #0xF0,%d1
        move.b  2(%a0,%d0.w),%d0
        lsr.b   #4,%d0
        and.w   #0x0F,%d0
        or.b    %d1,%d0
        rts

        | ---- fast RAM tests.  A4 = the region, D4 = its size, D6 = added to the failure numbers
ftest:  moveq   #0,%d3                  | long words across rows and banks: their address, then its inverse
ft1:    lea     fofs(%pc),%a2
2:      move.l  (%a2)+,%d0
        bmi.s   3f
        lea     (%a4,%d0.l),%a0
        move.l  %a0,%d1
        eor.l   %d3,%d1
        move.l  %d1,(%a0)
        bra.s   2b
3:      lea     -4(%a4,%d4.l),%a0       | and the region's last
        move.l  %a0,%d1
        eor.l   %d3,%d1
        move.l  %d1,(%a0)
        lea     fofs(%pc),%a2
2:      move.l  (%a2)+,%d0
        bmi.s   3f
        lea     (%a4,%d0.l),%a0
        move.l  %a0,%d1
        eor.l   %d3,%d1
        cmp.l   (%a0),%d1
        OKR     0x1401
        bra.s   2b
3:      lea     -4(%a4,%d4.l),%a0
        move.l  %a0,%d1
        eor.l   %d3,%d1
        cmp.l   (%a0),%d1
        OKR     0x1402
        not.l   %d3
        bne.s   ft1
        | a block of 256 long words
        move.l  %a4,%a0
        add.l   #0x20000,%a0
        move.l  #0x01020304,%d0
        move.w  #255,%d1
2:      move.l  %d0,(%a0)+
        add.l   #0x11111111,%d0
        dbra    %d1,2b
        move.l  %a4,%a0
        add.l   #0x20000,%a0
        move.l  #0x01020304,%d0
        move.w  #255,%d1
2:      cmp.l   (%a0)+,%d0
        OKR     0x1403
        add.l   #0x11111111,%d0
        dbra    %d1,2b
        | bytes, words and long words at every alignment, across long words and 16-byte lines
        move.l  %a4,%a3
        add.l   #0x30000,%a3
        moveq   #63,%d1
        moveq   #0,%d0
        move.l  %a3,%a0
2:      move.b  %d0,(%a0)+              | 00 01 02 ... 3F, byte by byte
        addq.b  #1,%d0
        dbra    %d1,2b
        cmp.l   #0x00010203,(%a3)
        OKR     0x1410
        cmp.w   #0x0405,4(%a3)
        OKR     0x1411
        cmp.w   #0x0506,5(%a3)
        OKR     0x1412
        cmp.w   #0x0304,3(%a3)          | a word over two long words
        OKR     0x1413
        cmp.l   #0x05060708,5(%a3)      | a long word over two long words
        OKR     0x1414
        cmp.l   #0x06070809,6(%a3)
        OKR     0x1415
        cmp.l   #0x0B0C0D0E,11(%a3)
        OKR     0x1416
        cmp.l   #0x0D0E0F10,13(%a3)     | over two lines
        OKR     0x1417
        cmp.l   #0x0E0F1011,14(%a3)
        OKR     0x1418
        cmp.l   #0x0F101112,15(%a3)
        OKR     0x1419
        cmp.w   #0x0F10,15(%a3)
        OKR     0x141A
        cmp.b   #0x07,7(%a3)
        OKR     0x141B
        cmp.b   #0x10,16(%a3)
        OKR     0x141C
        move.w  #0xA1B2,1(%a3)          | writes: each is read back at once
        cmp.l   #0x00A1B203,(%a3)
        OKR     0x1420
        move.l  #0xC1C2C3C4,5(%a3)
        cmp.l   #0x04C1C2C3,4(%a3)
        OKR     0x1421
        cmp.l   #0xC4090A0B,8(%a3)
        OKR     0x1422
        move.l  #0xD1D2D3D4,14(%a3)     | over two lines
        cmp.l   #0x0C0DD1D2,12(%a3)
        OKR     0x1423
        cmp.l   #0xD3D41213,16(%a3)
        OKR     0x1424
        move.w  #0xE1E2,31(%a3)
        cmp.l   #0x1C1D1EE1,28(%a3)
        OKR     0x1425
        cmp.l   #0xE2212223,32(%a3)
        OKR     0x1426
        move.b  #0xF1,35(%a3)
        move.b  #0xF2,36(%a3)
        cmp.l   #0x22F1F225,34(%a3)
        OKR     0x1427
        move.l  #0xB1B2B3B4,47(%a3)
        cmp.l   #0x2C2D2EB1,44(%a3)
        OKR     0x1428
        cmp.l   #0xB2B3B433,48(%a3)
        OKR     0x1429
        bfextu  5(%a3){4:16},%d0        | three bytes: C1 C2 C3 -> 1C2C
        cmp.l   #0x00001C2C,%d0
        OKR     0x142A
        moveq   #-1,%d0
        bfins   %d0,13(%a3){4:16}       | three bytes over two lines: 0D D1 D2 -> 0F FF F2
        cmp.l   #0x0C0FFFF2,12(%a3)
        OKR     0x142B
        | read-modify-write
        clr.b   20(%a3)
        tas     20(%a3)
        OKR     0x1430
        cmp.b   #0x80,20(%a3)
        OKR     0x1431
        tas     20(%a3)
        smi     %d0
        cmp.b   #0xFF,%d0
        OKR     0x1432
        move.l  #0x13572468,24(%a3)
        move.l  #0x13572468,%d0
        move.l  #0x0BADF00D,%d1
        cas.l   %d0,%d1,24(%a3)
        OKR     0x1433
        cmp.l   #0x0BADF00D,24(%a3)
        OKR     0x1434
        move.w  #0x1234,37(%a3)         | an odd address
        move.w  #0x1234,%d0
        move.w  #0xABCD,%d1
        cas.w   %d0,%d1,37(%a3)
        OKR     0x1435
        cmp.w   #0xABCD,37(%a3)
        OKR     0x1436
        cas.w   %d0,%d1,37(%a3)         | no match: D0 gets the value
        cmp.w   #0xABCD,%d0
        OKR     0x1437
        | the stack in fast RAM
        move.l  %sp,%a2
        lea     0x200(%a3),%sp
        movem.l %d0-%d7/%a0-%a6,-(%sp)
        move.w  #0x55AA,-(%sp)
        cmp.w   #0x55AA,(%sp)+
        OKR     0x1438
        movem.l (%sp)+,%d0-%d7/%a0-%a6
        move.l  %a2,%sp
        cmp.l   #CUSTOM,%a5
        OKR     0x1439
        | code in fast RAM, at 4n and at 4n+2; A3 = where it writes
        move.l  %a4,%a1
        add.l   #0x40000,%a1
        bsr     fcopy
        move.l  %a4,%a3
        add.l   #0x50000,%a3
        jsr     (%a1)
        cmp.l   #0x23456793,%d0
        OKR     0x1440
        tst.l   %d2
        OKR     0x1441
        add.l   #0x1002,%a1
        bsr     fcopy
        addq.l  #6,%a3
        jsr     (%a1)
        cmp.l   #0x23456793,%d0
        OKR     0x1442
        tst.l   %d2
        OKR     0x1443
        rts
fcopy:  lea     fcode(%pc),%a0
        move.l  %a1,%a2
        moveq   #(fcend-fcode)/2-1,%d0
2:      move.w  (%a0)+,(%a2)+
        dbra    %d0,2b
        rts
        | (copied to fast RAM) data next to the code, a loop, eight writes and a read right behind them
fcode:  move.l  #0x12345678,%d0
        lea     fcdata(%pc),%a0
        add.l   (%a0),%d0
        move.l  %d0,4(%a0)
        moveq   #9,%d1
2:      addq.l  #1,%d0
        dbra    %d1,2b
        cmp.l   #0x23456789,4(%a0)
        sne     %d2
        movem.l %d0-%d7,(%a3)
        cmp.l   28(%a3),%d7
        sne     %d3
        or.b    %d3,%d2
        cmp.l   (%a3),%d0
        sne     %d3
        or.b    %d3,%d2
        not.l   %d7
        move.l  %d7,28(%a3)             | a write and a read of the same long word, at once
        cmp.l   28(%a3),%d7
        sne     %d3
        or.b    %d3,%d2
        ext.w   %d2
        ext.l   %d2
        rts
fcdata: .long   0x11111111, 0
fcend:
        | (copied to fast RAM) a loop that touches nothing on the Amiga bus; a mark each time round
acode:  addq.l  #1,(%a2)
        move.l  %d1,0x09000020
        dbra    %d1,acode
        rts
acend:
        | (copied to fast RAM) eight writes to Chip RAM between marks, then eight more with work in
        | fast RAM behind them.  The loops before let the queue drain (the return address is in it)
qcode:  move.w  #249,%d1
2:      dbra    %d1,2b
        move.l  %d0,0x09000010
        movem.l %d0-%d7,(%a1)
        move.l  %d0,0x09000014
        move.w  #249,%d1
2:      dbra    %d1,2b
        move.l  %d0,0x09000018
        movem.l %d0-%d7,(%a1)
        moveq   #19,%d1
2:      addq.l  #1,(%a2)
        dbra    %d1,2b
        move.l  %d0,0x0900001C
        rts
qcend:
ccopy:  lea     ccode(%pc),%a0
        move.w  #(ccend-ccode)/2-1,%d0
2:      move.w  (%a0)+,(%a1)+
        dbra    %d0,2b
        rts
        | (copied to fast RAM, at an address that is a multiple of 16) the cache cases.  Returns
        | D0 = 0, or the number of the check that failed.  The bench's registers used here:
        |   $F00040 r  instruction cache: 2-clock hits        $F00042 r  ordinary hits
        |   $F00044 r  line fills started                     $F00046 r  long words read past the cache
        |   the strict mode bit is the control board's mode register (CTL+$F00A)
        .macro  CK cc, id
        b\cc\().s 8f
        move.w  #\id,%d0
        rts
8:
        .endm
        .balign 16
ccode:  lea     ccode(%pc),%a2
        | 1. self-modifying code without a cache clear: a routine is called, changed by a word and
        |    by a byte write, and called again.  One routine shares its line with this loop, one
        |    is alone in a line, one lies across two lines and is changed by one long word write
        lea     cpa(%pc),%a0
        bsr     csmc
        CK      eq, 0x1901
        lea     cpb(%pc),%a0
        bsr     csmc
        CK      eq, 0x1902
        lea     cpc(%pc),%a0
        moveq   #15,%d3
1:      move.w  %d3,%d1
        or.w    #0x7000,%d1
        swap    %d1
        move.w  #0x4E75,%d1             | moveq #n,%d0 ; rts
        move.l  %d1,(%a0)
        jsr     (%a0)
        cmp.b   %d3,%d0
        CK      eq, 0x1903
        dbra    %d3,1b
        | 2. four routines 16 KB apart share one line of the cache
        moveq   #3,%d3
1:      bsr     caddr
        move.w  %d3,%d1
        or.w    #0x7000,%d1
        swap    %d1
        move.w  #0x4E75,%d1
        move.l  %d1,(%a0)
        dbra    %d3,1b
        moveq   #11,%d2
1:      moveq   #3,%d3
        and.w   %d2,%d3
        bsr     caddr
        jsr     (%a0)
        cmp.b   %d3,%d0
        CK      eq, 0x1904
        dbra    %d2,1b
        | 3. a write and reads of its bytes at once: in lines that are in the data cache, and in
        |    lines that are not
        lea     0x1000(%a2),%a3
        moveq   #19,%d3
1:      move.l  (%a3,%d3.w),%d0
        move.l  #0xC0DE0000,%d1
        add.w   %d3,%d1
        move.l  %d1,(%a3,%d3.w)
        cmp.l   (%a3,%d3.w),%d1
        CK      eq, 0x1905
        not.w   %d1
        move.w  %d1,1(%a3,%d3.w)
        cmp.w   1(%a3,%d3.w),%d1
        CK      eq, 0x1906
        move.b  %d3,3(%a3,%d3.w)
        cmp.b   3(%a3,%d3.w),%d3
        CK      eq, 0x1907
        lea     0x2000(%a2),%a0
        move.w  %d3,%d0
        lsl.w   #6,%d0
        move.l  %d1,2(%a0,%d0.w)
        cmp.l   2(%a0,%d0.w),%d1
        CK      eq, 0x1908
        dbra    %d3,1b
        | 4. the cache clears of CACR, seen in the count of line fills while `cwork` runs
        bsr     cmeas
        bsr     cmeas
        tst.w   %d4                     | everything is in the cache: no fill
        CK      eq, 0x1911
        tst.w   %d6
        CK      ne, 0x1912
        moveq   #9,%d0
        movec   %d0,%cacr               | clear the cache (and on: CACR rules from this write, C1)
        bsr     cmeas
        cmp.w   #6,%d4                  | the six lines of cwork at least
        CK      cc, 0x1913
        bsr     cmeas
        tst.w   %d4
        CK      eq, 0x1914
        lea     cwork+40(%pc),%a0
        move.l  %a0,%d0
        movec   %d0,%caar
        moveq   #5,%d0
        movec   %d0,%cacr               | clear one entry: the third line of cwork
        bsr     cmeas
        cmp.w   #1,%d4
        CK      eq, 0x1915
        bsr     cmeas
        tst.w   %d4
        CK      eq, 0x1916
        | 5. the instruction cache does what CACR says (until session C1: in strict mode only)
        moveq   #8,%d0
        movec   %d0,%cacr               | cleared, and off
        bsr     cmeas
        bsr     cmeas
        tst.w   %d4                     | no fill, no hit: every long word comes from the SDRAM
        CK      eq, 0x1921
        tst.w   %d6
        CK      eq, 0x1922
        cmp.w   #20,%d5
        CK      cc, 0x1923
        moveq   #1,%d0
        movec   %d0,%cacr               | on
        bsr     cmeas
        cmp.w   #6,%d4
        CK      cc, 0x1924
        bsr     cmeas
        tst.w   %d4
        CK      eq, 0x1925
        tst.w   %d5
        CK      eq, 0x1926
        tst.w   %d6
        CK      ne, 0x1927
        moveq   #0xB,%d0
        movec   %d0,%cacr               | cleared, on and frozen: misses fill nothing
        bsr     cmeas
        bsr     cmeas
        tst.w   %d4
        CK      eq, 0x1928
        tst.w   %d6
        CK      eq, 0x1929
        cmp.w   #20,%d5
        CK      cc, 0x192A
        moveq   #1,%d0
        movec   %d0,%cacr               | not frozen: the lines are filled
        bsr     cmeas
        cmp.w   #6,%d4
        CK      cc, 0x192B
        moveq   #3,%d0
        movec   %d0,%cacr               | frozen with the lines in the cache: hits
        bsr     cmeas
        tst.w   %d4
        CK      eq, 0x192C
        tst.w   %d5
        CK      eq, 0x192D
        tst.w   %d6
        CK      ne, 0x192E
        moveq   #0,%d0
        movec   %d0,%cacr               | off: no hits, but the lines stay
        bsr     cmeas
        tst.w   %d6
        CK      eq, 0x192F
        tst.w   %d4
        CK      eq, 0x1930
        moveq   #1,%d0
        movec   %d0,%cacr
        bsr     cmeas
        tst.w   %d4
        CK      eq, 0x1931
        tst.w   %d5
        CK      eq, 0x1932
        moveq   #0,%d0
        rts
        | A0 = the routine; Z if it returned what was written into it, 32 times
csmc:   moveq   #15,%d3
1:      move.w  %d3,%d1
        or.w    #0x7000,%d1             | moveq #n,%d0
        move.w  %d1,(%a0)
        jsr     (%a0)
        cmp.b   %d3,%d0
        bne.s   2f
        addq.b  #1,1(%a0)               | moveq #n+1,%d0
        jsr     (%a0)
        subq.b  #1,%d0
        cmp.b   %d3,%d0
        bne.s   2f
        dbra    %d3,1b
        moveq   #0,%d0
2:      rts
cpa:    moveq   #0x55,%d0
        rts
        | A0 = ccode + $4100 + D3 * 16 KB
caddr:  move.l  %d3,%d0
        moveq   #14,%d1
        lsl.l   %d1,%d0
        lea     0x4100(%a2),%a0
        add.l   %d0,%a0
        rts
        .balign 16
        .fill   24,2,0x4E71
cpb:    moveq   #0x55,%d0
        rts
        .balign 16
        .fill   7,2,0x4E71
cpc:    moveq   #0x55,%d0               | the last word of a line
        rts                             | the first word of the next
        | 80 bytes of code in five lines, and the RTS at the start of a sixth (what the core
        | fetches ahead of it is in that line too)
        .balign 16
cwork:  .fill   40,2,0x4E71
        rts
        | D4 = line fills, D5 = long words read past the cache, D6 = hits, while cwork ran
        .balign 16
cmeas:  move.w  BENCH+0x44,%d4
        move.w  BENCH+0x46,%d5
        move.w  BENCH+0x40,%d6
        add.w   BENCH+0x42,%d6
        bsr     cwork
        move.w  BENCH+0x44,%d0
        sub.w   %d4,%d0
        move.w  %d0,%d4
        move.w  BENCH+0x46,%d0
        sub.w   %d5,%d0
        move.w  %d0,%d5
        move.w  BENCH+0x40,%d0
        add.w   BENCH+0x42,%d0
        sub.w   %d6,%d0
        move.w  %d0,%d6
        .balignw 16,0x4E71
        rts
        .balignw 16,0x4E71
ccend:
        | ---- (C1) the cache switch (docs/ADAPTER_SPEC.md 13.5): the code at `swcode`, copied to fast RAM in the
        |      32-bit region.  Four entries: sw1 before anything has written CACR (the case of a Kickstart that does
        |      not know CACR); sw2 every state of the switch; sw3 and sw4 around the RESET instruction, and strict
        |      mode.  Each returns D0 = 0, or the number of the check that failed.  The bench's registers:
        |   $F00040, $F00042 r  instruction cache: hits        $F00044 r  line fills started
        |   $F00046 r  long words read past the instruction cache
        |   $F0004C, $F0004E r  data cache: hits               $F00050 r  line fills started
        |   $F00054 r  long words read past the data cache
        .balign 16
swcode: bra.w   sw1
        bra.w   sw2
        bra.w   sw3
        bra.w   sw4
        | what the switch must give, as the measurement of `smeas` shows it
        .macro  I_ON id                 | instruction cache on, its lines there: hits, no fill, nothing past it
        tst.w   %d4
        CK      eq, \id
        tst.w   %d5
        CK      eq, \id+1
        tst.w   %d6
        CK      ne, \id+2
        .endm
        .macro  I_OFF id                | off, or frozen and empty: no hit, no fill, every long word from the SDRAM
        tst.w   %d4
        CK      eq, \id
        cmp.w   #20,%d5
        CK      cc, \id+1
        tst.w   %d6
        CK      eq, \id+2
        .endm
        .macro  D_ON id                 | data cache on, the lines there: 24 hits, no fill, nothing past it
        tst.w   %d1
        CK      eq, \id
        tst.w   %d2
        CK      eq, \id+1
        cmp.w   #24,%d3
        CK      eq, \id+2
        .endm
        .macro  D_OFF id                | off: no hit, no fill, 24 long words from the SDRAM
        tst.w   %d1
        CK      eq, \id
        cmp.w   #24,%d2
        CK      eq, \id+1
        tst.w   %d3
        CK      eq, \id+2
        .endm
        .macro  SETC v
        move.l  #\v,%d0
        movec   %d0,%cacr
        .endm
        | sw1: nothing has written CACR since the reset.  It reads 0, and both caches are on.
sw1:    lea     swcode(%pc),%a2
        movec   %cacr,%d0
        tst.l   %d0
        CK      eq, 0x1A01
        bsr     smeas
        bsr     smeas
        I_ON    0x1A02
        D_ON    0x1A05
        moveq   #0,%d0
        rts
        | sw2: CACR has been written (the cache cases before this did).
sw2:    lea     swcode(%pc),%a2
        SETC    0x0001                  | on
        lea     0x3000(%a2),%a3         | two areas 16 KB apart (the same lines of the data cache), each with
        move.l  #0x33000000,%d0         | its own contents
        bsr     sfill
        lea     0x7000(%a2),%a3
        move.l  #0x77000000,%d0
        bsr     sfill
        bsr     smeas
        bsr     smeas
        I_ON    0x1A11
        D_ON    0x1A14
        lea     swp(%pc),%a0            | a routine and a long word, both in the caches now
        move.l  #0x70114E75,(%a0)       | moveq #$11,%d0 ; rts
        jsr     (%a0)
        cmp.b   #0x11,%d0
        CK      eq, 0x1A17
        lea     0x3000(%a2),%a3
        move.l  #0xA1A2A3A4,(%a3)
        cmp.l   #0xA1A2A3A4,(%a3)
        CK      eq, 0x1A18
        SETC    0x0000                  | off: the one bit takes both caches (no write has set ED)
        bsr     smeas
        bsr     smeas
        I_OFF   0x1A21
        D_OFF   0x1A24
        lea     0x7000(%a2),%a3         | the other area, read while the cache is off: it replaces nothing
        bsr     sdat
        D_OFF   0x1B01
        | code and data that change while the caches are off: read at once, and again with the caches on
        lea     0x3000(%a2),%a3
        lea     swp(%pc),%a0
        move.w  #0x7022,(%a0)           | moveq #$22,%d0
        jsr     (%a0)
        cmp.b   #0x22,%d0
        CK      eq, 0x1A27
        addq.b  #1,1(%a0)               | moveq #$23,%d0
        move.l  #0xB1B2B3B4,(%a3)
        cmp.l   #0xB1B2B3B4,(%a3)
        CK      eq, 0x1A28
        move.b  #0xC3,2(%a3)
        move.l  #0xD1D2D3D4,14(%a3)     | over two long words, and from one line into the next
        cmp.l   #0xD1D2D3D4,14(%a3)     | (the read over two long words, past the cache)
        CK      eq, 0x1A29
        SETC    0x0001                  | on again: what was written meanwhile, not what the caches had
        lea     swp(%pc),%a0
        jsr     (%a0)
        cmp.b   #0x23,%d0
        CK      eq, 0x1A2A
        cmp.l   #0xB1B2C3B4,(%a3)
        CK      eq, 0x1A2B
        cmp.l   #0xD1D2D3D4,14(%a3)
        CK      eq, 0x1A2C
        cmp.w   #0xD3D4,16(%a3)
        CK      eq, 0x1A2D
        move.l  #0x33000000,%d0         | the first area's lines hold their own contents
        bsr     schk
        CK      eq, 0x1B04
        bsr     smeas                   | and the lines stayed: on at once, with no fill
        I_ON    0x1A31
        D_ON    0x1A34
        lea     0x7000(%a2),%a3         | the other area's contents (its lines are filled now)
        move.l  #0x77000000,%d0
        bsr     schk
        CK      eq, 0x1B05
        lea     0x3000(%a2),%a3         | and the first area's lines again
        move.l  #0x33000000,%d0
        bsr     schk
        CK      eq, 0x1B06
        | frozen (FI takes both caches): the data lines that are there answer, others are read past the cache and
        | replace nothing; the instruction cache is emptied first (CI), so it answers nothing
        SETC    0x000B
        bsr     smeas
        bsr     smeas
        I_OFF   0x1A41
        D_ON    0x1A44
        lea     0x7000(%a2),%a3         | 16 KB further: the same lines of the data cache, other tags
        bsr     sdat
        D_OFF   0x1A47
        lea     0x3000(%a2),%a3
        bsr     sdat                    | the lines of before are still there
        D_ON    0x1A4A
        SETC    0x0001                  | not frozen: the instruction lines are filled again
        bsr     smeas
        cmp.w   #6,%d4
        CK      cc, 0x1A4D
        bsr     smeas
        I_ON    0x1A51
        D_ON    0x1A54
        bsr     sthrow                  | the switch thrown while fills, writes and fetches are on their way
        tst.w   %d0
        CK      eq, 0x1B10
        | the 68030 (CACR keeps IBE there): from the first write that sets ED each cache has its own bits
        SETC    0x0011
        movec   %cacr,%d0
        btst    #4,%d0
        bne.w   1f
        SETC    0x0001                  | a 68020: done, both caches on
        moveq   #0,%d0
        rts
1:      SETC    0x0101                  | both on
        bsr     smeas
        bsr     smeas
        I_ON    0x1A61
        D_ON    0x1A64
        SETC    0x0001                  | the data cache alone off
        bsr     smeas
        bsr     smeas
        I_ON    0x1A67
        D_OFF   0x1A6A
        lea     0x3000(%a2),%a3         | written while it is off ...
        move.l  #0xE1E2E3E4,(%a3)
        SETC    0x0100                  | the instruction cache alone off
        bsr     smeas
        bsr     smeas
        I_OFF   0x1A71
        D_ON    0x1A74
        cmp.l   #0xE1E2E3E4,0x3000(%a2) | ... and read with it on
        CK      eq, 0x1A77
        SETC    0x0000                  | both off
        bsr     smeas
        bsr     smeas
        I_OFF   0x1A81
        D_OFF   0x1A84
        SETC    0x0301                  | the data cache frozen, by its own bit
        bsr     smeas
        I_ON    0x1A91
        D_ON    0x1A94
        lea     0xB000(%a2),%a3         | 32 KB further: lines the cache does not hold
        bsr     sdat
        D_OFF   0x1A97
        SETC    0x0003                  | ED clear, FI set: the data cache is off, not frozen (FI is not its bit now)
        bsr     smeas
        D_OFF   0x1A9A
        SETC    0x0101                  | both on
        bsr     smeas
        I_ON    0x1AA1
        D_ON    0x1AA4
        moveq   #0,%d0
        rts
        | sw3: before the RESET instruction.  CACR is written 0: both caches off.
sw3:    lea     swcode(%pc),%a2
        SETC    0x0000
        bsr     smeas
        bsr     smeas
        I_OFF   0x1AB1
        D_OFF   0x1AB4
        moveq   #0,%d0
        rts
        | sw4: after the RESET instruction (and with the control board configured again).  CACR still reads 0,
        | and both caches are on until it is written again.  Then strict mode: CACR rules without a write.
sw4:    lea     swcode(%pc),%a2
        movec   %cacr,%d0
        tst.l   %d0
        CK      eq, 0x1AC1
        bsr     smeas
        bsr     smeas
        I_ON    0x1AC2
        D_ON    0x1AC5
        move.w  #0x5A01,CTL+0xF00A      | strict: CACR is 0, so both are off, with no write of CACR
        bsr     smeas
        bsr     smeas
        I_OFF   0x1AD1
        D_OFF   0x1AD4
        move.w  #0x5A00,CTL+0xF00A      | not strict: on again (CACR has not been written since the RESET instruction)
        bsr     smeas
        bsr     smeas
        I_ON    0x1AD7
        D_ON    0x1ADA
        move.w  #0x5A01,CTL+0xF00A
        SETC    0x0011
        movec   %cacr,%d0
        btst    #4,%d0
        bne.w   1f
        SETC    0x0001                  | a 68020, strict: the one bit, both caches
        bsr     smeas
        bsr     smeas
        I_ON    0x1AE1
        D_ON    0x1AE4
        bra.w   2f
1:      SETC    0x0001                  | a 68030, strict: each cache its own bit from the start; ED is clear
        bsr     smeas
        bsr     smeas
        I_ON    0x1AE7
        D_OFF   0x1AEA
        move.w  #0x5A00,CTL+0xF00A      | not strict: no write has set ED since the RESET instruction, so EI takes both
        bsr     smeas
        bsr     smeas
        I_ON    0x1AF1
        D_ON    0x1AF4
        SETC    0x0101
2:      move.w  #0x5A00,CTL+0xF00A
        bsr     smeas
        I_ON    0x1AF7
        D_ON    0x1AFA
        moveq   #0,%d0
        rts
        | D4 = line fills, D5 = long words read past the cache, D6 = hits of the instruction cache while `swork`
        | ran; D1, D2, D3 = the same of the data cache while 24 long words at $3000(A2) were read
        .balign 16
smeas:  move.w  BENCH+0x44,%d4
        move.w  BENCH+0x46,%d5
        move.w  BENCH+0x40,%d6
        add.w   BENCH+0x42,%d6
        bsr     swork
        move.w  BENCH+0x44,%d0
        sub.w   %d4,%d0
        move.w  %d0,%d4
        move.w  BENCH+0x46,%d0
        sub.w   %d5,%d0
        move.w  %d0,%d5
        move.w  BENCH+0x40,%d0
        add.w   BENCH+0x42,%d0
        sub.w   %d6,%d0
        move.w  %d0,%d6
        lea     0x3000(%a2),%a3
        | the same for 24 long words at (A3): six lines of the data cache
sdat:   move.w  BENCH+0x50,%d1
        move.w  BENCH+0x54,%d2
        move.w  BENCH+0x4C,%d3
        add.w   BENCH+0x4E,%d3
        moveq   #23,%d0
1:      tst.l   (%a3)+
        dbra    %d0,1b
        move.w  BENCH+0x50,%d0
        sub.w   %d1,%d0
        move.w  %d0,%d1
        move.w  BENCH+0x54,%d0
        sub.w   %d2,%d0
        move.w  %d0,%d2
        move.w  BENCH+0x4C,%d0
        add.w   BENCH+0x4E,%d0
        sub.w   %d3,%d0
        move.w  %d0,%d3
        rts
        | 96 rounds.  Each starts a read in one of the two areas in turn (their lines replace each other, so a line
        | fill starts when the cache is on), writes CACR 0 to 7 instructions later with the next of four values (on
        | and off, the 68030's two caches apart), and reads, writes and runs code right behind the write.  What is
        | read must be what the areas hold.
sthrow: move.l  %d7,%a1
        moveq   #95,%d7
1:      lea     0x3000(%a2),%a3
        move.l  #0x33000000,%d4
        btst    #2,%d7
        beq.s   2f
        lea     0x7000(%a2),%a3
        move.l  #0x77000000,%d4
2:      moveq   #3,%d0
        and.w   %d7,%d0
        move.l  (stab,%pc,%d0.w*4),%d2
        move.w  %d7,%d0
        lsr.w   #3,%d0
        and.w   #7,%d0
        move.l  32(%a3),%d3
        jmp     (3f,%pc,%d0.w*2)
3:      .fill   8,2,0x4E71
        movec   %d2,%cacr
        add.l   36(%a3),%d3
        move.l  %d7,(%a3)
        add.l   48(%a3),%d3
        add.l   (%a3),%d3
        bsr     swork
        move.l  %d4,%d0
        add.l   %d4,%d0
        add.l   %d4,%d0
        add.l   #29,%d0
        add.l   %d7,%d0
        cmp.l   %d0,%d3
        bne.s   4f
        dbra    %d7,1b
        move.l  %a1,%d7
        moveq   #0,%d0
        rts
4:      move.l  %a1,%d7
        moveq   #1,%d0
        rts
        .balign 4
stab:   .long   0, 1, 0x100, 0x101
        | long words 8 to 23 at (A3) are D0+8 to D0+23: written by sfill, compared by schk (Z set when they are)
sfill:  moveq   #23,%d1
1:      move.l  %d0,(%a3)+
        addq.l  #1,%d0
        dbra    %d1,1b
        rts
schk:   lea     32(%a3),%a3
        addq.l  #8,%d0
        moveq   #15,%d1
1:      cmp.l   (%a3)+,%d0
        bne.s   2f
        addq.l  #1,%d0
        dbra    %d1,1b
        moveq   #0,%d1
2:      rts
        .balign 16
swork:  .fill   40,2,0x4E71
        rts
        .balign 16
swp:    moveq   #0x55,%d0
        rts
        .balignw 16,0x4E71
swend:
        | (copied to $080001F4) bench c twice; the bench stops its count at the NOP
bstub:  jsr     BCLOAD
        jsr     BCLOAD
        nop
        rts
bsend:
fofs:   .long   0, 4, 0x3FC, 0x400, 0x7FC, 0x800, 0xC00, 0xFFC, 0x1000, 0x1004, 0x2000, 0x2400
        .long   0x10000, 0x100000, 0x3FFFFC, 0x400000, -1
bcbin:  .incbin "bench_c.bin"
bcend:
        .even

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
s_acfg: .asciz  "autoconfig: registers, shut up to 4, 2, 1 MB and giving up, the control board, the chain, RESET, 4 MB, 8 MB: ok\n"
s_ctl:  .asciz  "control board: registers, the key, the boot ROM copied and called as expansion.library does it, AddMemList: ok\n"
s_fast: .asciz  "fast RAM in both regions: rows and banks, every alignment, TAS and CAS, stack, code: ok\n"
s_away: .asciz  "fast RAM while another master has the bus, Chip RAM writes from fast RAM: ok\n"
s_cache: .asciz "caches: self-modifying code, one line shared by four, read after write, CACR clear and clear entry, the cache switch: ok\n"
s_bc:   .asciz  "bench c in fast RAM: ok\n"
s_reset: .asciz "RESET instruction: ok, clocks of 7M low: "
s_st1:  .asciz  "asking for a reset from outside\n"
s_warm1: .asciz "warm start 1 (RESET, MapROM active: the image's reset vector): ok\n"
s_warm2: .asciz "warm start 2 (RESET and HALT): ok\n"
s_done: .asciz  "done\n"
s_map:  .asciz  "MapROM: load, active, writes dropped, the key, no ROM cycles, off and on: ok\n"
        .balign 4
romend:
        .even
