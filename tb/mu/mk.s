| mk: a mark on the serial port between two programs of a start-up script (session X1; tb/mu/run.sh): the line
| "<mk>".  This project's own.
        .text
        .globl  _start
_start: lea     0xDFF030,%a0
        move.w  #0x100+'<',(%a0)
        move.w  #0x100+'m',(%a0)
        move.w  #0x100+'k',(%a0)
        move.w  #0x100+'>',(%a0)
        move.w  #0x100+10,(%a0)
        moveq   #0,%d0
        rts
