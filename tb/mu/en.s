| en: the end of a start-up script, said on the serial port (session X1; tb/mu/run.sh): the line "<end>", which
| the bench's serstop= waits for.  This project's own.
        .text
        .globl  _start
_start: lea     0xDFF030,%a0
        move.w  #0x100+'<',(%a0)
        move.w  #0x100+'e',(%a0)
        move.w  #0x100+'n',(%a0)
        move.w  #0x100+'d',(%a0)
        move.w  #0x100+'>',(%a0)
        move.w  #0x100+10,(%a0)
        moveq   #0,%d0
        rts
