| tb/mmu30/sx.s: a bus error inside the stacking of an exception taken from user state (session T2; docs/MMU_SPEC.md
| section 12.8).  The core then puts SR back as it was before the exception, for the bus error's frame, and the
| fetch port's copy of the supervisor bit must follow in the same clock: the check in rtl/cr68020.v stops the
| simulation if it does not.  The supervisor stack is outside the bench's memory, so the bus error's own frame
| faults as well and the processor halts: THE EXPECTED END IS THE HALT (tb_p30 says so), with D7 = 3 steps done.
| Without the check's stop nothing else is tested here; tb/eqv/run.sh and tb/eqv/mutants.py run it.
        .equ    DEV,0x7F000000
        .text
vec:    .long   0x000F8000, start
        .rept   254
        .long   bad
        .endr
bad:    move.l  #0xEE,DEV+4
        bra.s   bad
start:  moveq   #1,%d7
        move.l  #0x10000000,%sp         | the interrupt stack: outside memory
        lea     0x80000,%a0
        move.l  %a0,%usp
        moveq   #2,%d7
        move.w  #0x0000,%sr             | user state
        nop
        moveq   #3,%d7
        trap    #0                      | its frame cannot be written
        move.l  #0xEF,DEV+4             | never reached
        bra.s   bad
