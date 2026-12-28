| sp: a stand-in for one thing SetPatch leaves behind (session X1; tb/mu/run.sh).  mmu.library refuses to work
| before SetPatch has run (it says so in a requester), and no file of Commodore's goes on this project's test disk.
| What a program can see of SetPatch from outside is its public semaphore, named "SetPatch" between two angle
| quotes and two spaces: this program adds a semaphore of that name to exec's list with AddSemaphore(), with an
| empty list and the version 40.16 behind it, and does nothing else.  None of SetPatch's repairs is made.
| It writes "<sp+>" to the serial port, or "<sp->" if there was no memory.  This project's own.
        .text
        .globl  _start
_start: movem.l %a2/%a6,-(%sp)
        lea     0xDFF030,%a0
        move.w  #0x100+'<',(%a0)
        move.w  #0x100+'s',(%a0)
        move.w  #0x100+'p',(%a0)
        movea.l 4.w,%a6
        moveq   #96,%d0
        move.l  #0x10001,%d1            | MEMF_PUBLIC, MEMF_CLEAR
        jsr     -198(%a6)               | AllocMem
        lea     0xDFF030,%a0
        tst.l   %d0
        beq.s   8f
        movea.l %d0,%a1
        lea     64(%a1),%a0             | the name, behind the structure
        move.l  %a0,10(%a1)             | ln_Name
        lea     name(%pc),%a0
        lea     64(%a1),%a2
1:      move.b  (%a0)+,(%a2)+
        bne.s   1b
        lea     46(%a1),%a0             | behind the SignalSemaphore: an empty list,
        move.l  %a0,8(%a0)
        addq.l  #4,%a0
        move.l  %a0,-4(%a0)
        move.w  #40,58(%a1)             | ... the version and the revision
        move.w  #16,60(%a1)
        jsr     -600(%a6)               | AddSemaphore
        lea     0xDFF030,%a0
        move.w  #0x100+'+',(%a0)
        bra.s   9f
8:      move.w  #0x100+'-',(%a0)
9:      move.w  #0x100+'>',(%a0)
        move.w  #0x100+10,(%a0)
        movem.l (%sp)+,%a2/%a6
        moveq   #0,%d0
        rts
name:   .byte   0xAB,' ','S','e','t','P','a','t','c','h',' ',0xBB,0
        .even
