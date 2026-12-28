| wt: a pause for a start-up script on a disk that has no command directory (session X1; tb/mu/run.sh).
| It writes "<wt" to the serial port (the bench shows the port's text), waits WT_TICKS fiftieths of a second in
| dos.library's Delay() and writes ">" and a line feed.  This project's own.
        .text
        .globl  _start
_start: lea     0xDFF030,%a0
        move.w  #0x100+'<',(%a0)
        move.w  #0x100+'w',(%a0)
        move.w  #0x100+'t',(%a0)
        movea.l 4.w,%a6
        lea     dosn(%pc),%a1
        moveq   #0,%d0
        jsr     -552(%a6)               | OpenLibrary
        tst.l   %d0
        beq.s   1f
        movea.l %d0,%a6
        move.l  #WT_TICKS,%d1
        jsr     -198(%a6)               | Delay
        movea.l %a6,%a1
        movea.l 4.w,%a6
        jsr     -414(%a6)               | CloseLibrary
1:      lea     0xDFF030,%a0
        move.w  #0x100+'>',(%a0)
        move.w  #0x100+10,(%a0)
        moveq   #0,%d0
        rts
dosn:   .asciz  "dos.library"
        .even
