| ea: the assigns ENVARC:, ENV: and T: for a start-up script on a disk that has no command directory (session X1;
| tb/mu/run.sh): the first two become the directory SYS:envarc and T: becomes SYS:t, with dos.library's Lock() and AssignLock().  mmu.library
| reads ENVARC:MMU-Configuration, and without the assign AmigaDOS asks for a volume of that name and waits.
| It writes "<ea" and then "+" for each assign made, "-" for one that failed, and ">" to the serial port.
| This project's own.
        .text
        .globl  _start
_start: movem.l %d2-%d3/%a2/%a6,-(%sp)
        lea     0xDFF030,%a2
        move.w  #0x100+'<',(%a2)
        move.w  #0x100+'e',(%a2)
        move.w  #0x100+'a',(%a2)
        movea.l 4.w,%a6
        lea     dosn(%pc),%a1
        moveq   #36,%d0
        jsr     -552(%a6)               | OpenLibrary
        tst.l   %d0
        beq.s   9f
        movea.l %d0,%a6
        lea     n1(%pc),%a0
        lea     dir(%pc),%a1
        bsr.s   one
        lea     n2(%pc),%a0
        lea     dir(%pc),%a1
        bsr.s   one
        lea     n3(%pc),%a0
        lea     dir3(%pc),%a1
        bsr.s   one
        movea.l %a6,%a1
        movea.l 4.w,%a6
        jsr     -414(%a6)               | CloseLibrary
9:      move.w  #0x100+'>',(%a2)
        move.w  #0x100+10,(%a2)
        movem.l (%sp)+,%d2-%d3/%a2/%a6
        moveq   #0,%d0
        rts
one:    move.l  %a0,%d3
        move.l  %a1,%d1
        moveq   #-2,%d2                 | a shared lock
        jsr     -84(%a6)                | Lock
        move.l  %d0,%d2
        beq.s   1f
        move.l  %d3,%d1
        jsr     -612(%a6)               | AssignLock
        tst.l   %d0
        beq.s   1f
        move.w  #0x100+'+',(%a2)
        rts
1:      move.w  #0x100+'-',(%a2)
        rts
dosn:   .asciz  "dos.library"
dir:    .asciz  "SYS:envarc"
n1:     .asciz  "ENVARC"
n2:     .asciz  "ENV"
dir3:   .asciz  "SYS:t"
n3:     .asciz  "T"
        .even
