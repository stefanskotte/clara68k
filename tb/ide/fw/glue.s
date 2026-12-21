| glue.s: the parts of tb/ide/fw/idetest.c that cannot be C.  Written for this project.
        .text
        .globl  t_alloc, t_free, t_doio, t_initres, t_bad, call68, do_reset

| exec's stand-ins, as the jump table of the pretended library base reaches them
t_alloc:    move.l  %d0,-(%sp)
            jsr     c_alloc
            addq.l  #4,%sp
            rts
t_free:     rts
t_doio:     move.l  %a1,-(%sp)
            jsr     c_doio
            addq.l  #4,%sp
            rts
t_initres:  move.l  %a1,-(%sp)
            jsr     c_initres
            addq.l  #4,%sp
            rts
| any other entry: a JSR here, so the return address says which one
t_bad:      jsr     c_bad

| u32 call68(u32 pc, long n, const u32 *args, const u32 *regs)
|   calls pc with the n long words of args on the stack (the first one lowest), D0, A0, A2 and A3 from regs[0..3]
|   and A6 from regs[4]; returns D0
call68:     movem.l %d2-%d7/%a2-%a6,-(%sp)
            move.l  48(%sp),%a5             | pc
            move.l  52(%sp),%d2             | n
            move.l  56(%sp),%a1             | args
            move.l  60(%sp),%a4             | regs
            move.l  %sp,sp_save             | (in memory: the routine may use every register)
            move.l  %d2,%d3
            lsl.l   #2,%d3
            add.l   %d3,%a1
1:          tst.l   %d2
            beq.s   2f
            move.l  -(%a1),-(%sp)
            subq.l  #1,%d2
            bra.s   1b
2:          move.l  (%a4),%d0
            move.l  4(%a4),%a0
            move.l  8(%a4),%a2
            move.l  12(%a4),%a3
            move.l  16(%a4),%a6
            jsr     (%a5)
            move.l  sp_save,%sp
            movem.l (%sp)+,%d2-%d7/%a2-%a6
            rts

| the RESET instruction, and the overlay off again
do_reset:   reset
            move.b  #0x03,0xBFE201
            move.b  #0x02,0xBFE001
            rts
        .data
sp_save:    .long   0
