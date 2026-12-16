| A small ROM for the debug channel (docs/ADAPTER_SPEC.md section 15.1): it
| brings the machine into the situation the bench asks for (register $F0003A),
| and the bench checks that the trace stops, why, and what it holds.  The bench
| then resets the machine; the second time through, the ROM ends the test.
| Written for this project.
|   1  a double bus fault: the stack is where every cycle gets BERR
|   2  a cycle that nothing answers
|   3  no bus cycles: STOP with interrupts off
|   4  another master keeps the bus
|   5  an address error
|   6  nothing special: a loop with reads, writes and CIA cycles
|   7  the build without boards (PLAIN): nothing at $E80000, $200000 and $08000000
        .equ    CUSTOM, 0xDFF000
        .equ    CIAA,   0xBFE001
        .equ    BENCH,  0xF00000
        .equ    MAGIC,  0x000100
        .text
rom:    .long   0x00040000
        .long   start
start:  move.w  #0x2700,%sr
        lea     CUSTOM,%a5
        move.b  #0x03,CIAA+0x200
        move.b  #0x02,CIAA
        lea     0x40000,%sp
        cmp.l   #0x44424731,MAGIC       | the second time
        beq     done
        move.l  #0x44424731,MAGIC
        move.w  #0x0123,0x180(%a5)
        move.w  BENCH+0x3A,%d0
        lea     tab(%pc),%a0
        move.l  (%a0,%d0.w*4),%a0
        jmp     (%a0)
tab:    .long   done, t1, t2, t3, t4, t5, t6, t7
t1:     move.l  #0xF10100,%sp
        move.w  0xF10000,%d0
        bra     bad
t2:     move.w  0xF20044,%d0
        bra     bad
t3:     stop    #0x2700
        bra     bad
t4:     move.w  #0x01FF,BENCH+0x20      | 255 cycles, then again
1:      tst.w   0x1000
        bra.s   t4
t5:     lea     h5(%pc),%a0
        move.l  %a0,0xC
        lea     t5+1(%pc),%a0
        jmp     (%a0)
h5:     move.w  #0x0456,0x180(%a5)
t6:     addq.w  #1,0x2000
        move.b  CIAA,%d0
        bra.s   t6
t7:     move.w  0xE80000,%d0            | nobody there: a cycle on the bus, and no data that counts
        move.l  0x200000,%d0
        lea     0x08000000,%a0          | above the 24-bit space: zero, and no cycle
        move.l  #0x12345678,(%a0)
        tst.l   (%a0)
        bne     bad
        move.w  0x200000,%d0            | the last cycle but the next
done:   move.w  #0,BENCH+4
1:      bra.s   1b
bad:    move.w  #1,BENCH+4
        bra.s   bad
