| tools/ide/cstress/selftest.s: the vectors and the start of the self-test's image (selftest.c)
        .text
vec:    .long   0x000F8000, start
        .rept   254
        .long   bad
        .endr
bad:    move.l  #0xEE,0x7F000004
        bra.s   bad
start:  jsr     selftest
        move.l  %d0,0x7F000004
1:      bra.s   1b
