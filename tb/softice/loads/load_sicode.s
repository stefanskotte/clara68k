| Load "sicode" (session SI1): code in a straight line that misses the instruction cache.  Written for this project.
| About 31 KB of two-word steps, nearly twice the instruction cache's size: every line is read from the SDRAM
| (a line fill of the instruction cache) and run once.  run() gives the result in D0.
        .section .text.entry
        .globl  run
run:    moveq   #1,%d0
        move.l  #0x9E3779B1,%d1
        .rept   3850
        add.l   %d1,%d0
        rol.l   #3,%d0
        eor.l   %d0,%d1
        addq.l  #5,%d1
        .endr
        rts
