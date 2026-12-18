| Load "os": code paths as an Amiga's system software has them (pipeline study,
| docs/PIPELINE_STUDY.md).  Written for this project from general knowledge of how 68000
| system code of that time looks; no Kickstart code was read or copied.  68000 instructions
| and addressing modes only, as Kickstart 1.3 and most programs of the time use.
|   - calls through a library base: JSR -n(A6) to a table of JMP abs.l
|   - MOVEM.L of registers to the stack and back around each routine
|   - doubly linked lists with head and tail nodes: walk, find by name, insert by priority, remove
|   - a first-fit memory allocator on a free list, and its free with merging
|   - a nesting counter in the library base (ADDQ.B / SUBQ.B on memory), bit tests on flags
|   - a text loop: characters through a table to a "bitmap", with shifts and masks
        .equ    LN_SUCC,0
        .equ    LN_PRED,4
        .equ    LN_PRI,9
        .equ    LN_NAME,10
        .equ    LH_HEAD,0
        .equ    LH_TAIL,4
        .equ    LH_TAILPRED,8
        .equ    NEST,   0x20            | in the library base
        .equ    FLAGS,  0x22
        .equ    FREEL,  0x24            | free list: first chunk
        .equ    LIST,   0x28            | the list header (12 bytes)
        .macro  CALL n
        jsr     -6*\n(%a6)
        .endm

        .section .text.entry
        .globl  run
run:    movem.l %d2-%d7/%a2-%a6,-(%sp)
        lea     base,%a6
        | set up: an empty list, one free chunk
        lea     LIST(%a6),%a0
        move.l  %a0,LH_TAILPRED(%a0)
        addq.l  #4,%a0
        clr.l   (%a0)
        move.l  %a0,-(%a0)
        lea     heap,%a0
        move.l  %a0,FREEL(%a6)
        clr.l   (%a0)
        move.l  #heapend-heap,4(%a0)
        moveq   #0,%d7                  | checksum
        | ---- allocate eight nodes, name them, insert by priority
        lea     names,%a4
        moveq   #8-1,%d6
1:      moveq   #24,%d0
        CALL    1                       | Alloc
        tst.l   %d0
        beq     9f
        move.l  %d0,%a1
        move.l  %a4,LN_NAME(%a1)
        move.b  %d6,%d1
        eor.b   #5,%d1
        move.b  %d1,LN_PRI(%a1)
        lea     LIST(%a6),%a0
        CALL    3                       | Enqueue
2:      tst.b   (%a4)+                  | next name
        bne.s   2b
        dbra    %d6,1b
        | ---- find each name, twelve times round; count the nodes
        moveq   #12-1,%d5
3:      lea     names,%a4
        moveq   #8-1,%d6
4:      lea     LIST(%a6),%a0
        move.l  %a4,%a1
        CALL    4                       | FindName
        tst.l   %d0
        beq     9f
        move.l  %d0,%a0
        moveq   #0,%d0
        move.b  LN_PRI(%a0),%d0
        add.l   %d0,%d7
5:      tst.b   (%a4)+
        bne.s   5b
        dbra    %d6,4b
        dbra    %d5,3b
        | ---- text: 96 characters into the bitmap
        lea     text,%a0
        lea     bitmap,%a1
        moveq   #96,%d0
        CALL    6                       | Text
        add.l   %d0,%d7
        | ---- remove the nodes from the head and free them
6:      lea     LIST(%a6),%a0
        CALL    5                       | RemHead
        tst.l   %d0
        beq.s   7f
        move.l  %d0,%a1
        add.l   LN_NAME(%a1),%d7
        moveq   #24,%d0
        CALL    2                       | Free
        bra.s   6b
7:      move.l  FREEL(%a6),%a0          | all merged again: one chunk of the whole heap
        add.l   4(%a0),%d7
        move.l  %d7,%d0
8:      movem.l (%sp)+,%d2-%d7/%a2-%a6
        rts
9:      moveq   #-1,%d0
        bra.s   8b

        | ---- the nesting counter, as a system's Forbid and Permit
forbid: addq.b  #1,NEST(%a6)
        rts
permit: subq.b  #1,NEST(%a6)
        bge.s   1f
        btst    #7,FLAGS(%a6)           | something to do after the last one?
        beq.s   1f
        bclr    #7,FLAGS(%a6)
1:      rts

        | ---- Alloc: D0 = size; first fit; gives the address or 0
alloc:  movem.l %d2-%d3/%a2-%a3,-(%sp)
        addq.l  #7,%d0
        and.w   #0xFFF8,%d0
        bsr.s   forbid
        lea     FREEL(%a6),%a2          | A2 = the link that points to the chunk
1:      move.l  (%a2),%d1
        beq.s   4f
        move.l  %d1,%a3
        move.l  4(%a3),%d2
        cmp.l   %d0,%d2
        bcc.s   2f
        move.l  %a3,%a2
        bra.s   1b
2:      sub.l   %d0,%d2
        bne.s   3f
        move.l  (%a3),(%a2)             | the whole chunk
        bra.s   5f
3:      lea     0(%a3,%d0.l),%a0        | the rest stays in the list
        move.l  (%a3),(%a0)
        move.l  %d2,4(%a0)
        move.l  %a0,(%a2)
        bra.s   5f
4:      sub.l   %a3,%a3
5:      bsr.s   permit
        move.l  %a3,%d0
        beq.s   7f
        move.l  %a3,%a0                 | cleared, as with MEMF_CLEAR
        moveq   #24/4-1,%d1
6:      clr.l   (%a0)+
        dbra    %d1,6b
7:      movem.l (%sp)+,%d2-%d3/%a2-%a3
        rts

        | ---- Free: A1 = address, D0 = size; the list is kept in address order, neighbours merge
free:   movem.l %d2/%a2-%a3,-(%sp)
        addq.l  #7,%d0
        and.w   #0xFFF8,%d0
        bsr     forbid
        lea     FREEL(%a6),%a2
1:      move.l  (%a2),%d1
        beq.s   2f
        cmp.l   %a1,%d1
        bhi.s   2f
        move.l  %d1,%a2
        bra.s   1b
2:      move.l  %d1,(%a1)               | A2: the chunk before (or the head), D1: the chunk after
        move.l  %d0,4(%a1)
        move.l  %a1,(%a2)
        move.l  %a1,%a3                 | merge with the one after
        add.l   %d0,%a3
        cmp.l   %a3,%d1
        bne.s   3f
        move.l  %d1,%a3
        move.l  (%a3),(%a1)
        move.l  4(%a3),%d2
        add.l   %d2,4(%a1)
3:      lea     FREEL(%a6),%a3          | merge with the one before
        cmp.l   %a3,%a2
        beq.s   4f
        move.l  %a2,%a3
        add.l   4(%a2),%a3
        cmp.l   %a3,%a1
        bne.s   4f
        move.l  (%a1),(%a2)
        move.l  4(%a1),%d2
        add.l   %d2,4(%a2)
4:      bsr     permit
        movem.l (%sp)+,%d2/%a2-%a3
        rts

        | ---- Enqueue: A0 = list, A1 = node; in front of the first node of lower priority
enqueue:
        move.b  LN_PRI(%a1),%d1
        move.l  (%a0),%d0
1:      move.l  %d0,%a0
        move.l  (%a0),%d0
        beq.s   2f
        cmp.b   LN_PRI(%a0),%d1
        ble.s   1b
2:      move.l  LN_PRED(%a0),%d0
        move.l  %a1,LN_PRED(%a0)
        move.l  %a0,(%a1)
        move.l  %d0,LN_PRED(%a1)
        move.l  %d0,%a0
        move.l  %a1,(%a0)
        rts

        | ---- FindName: A0 = list, A1 = name; gives the node or 0
findname:
        move.l  %a2,-(%sp)
        move.l  %a0,%a2
        move.l  %a1,%d1
1:      move.l  (%a2),%a2
        tst.l   (%a2)
        beq.s   4f
        move.l  LN_NAME(%a2),%d0
        beq.s   1b
        move.l  %d0,%a0
        move.l  %d1,%a1
2:      cmpm.b  (%a0)+,(%a1)+
        bne.s   1b
        tst.b   -1(%a0)
        bne.s   2b
        move.l  %a2,%d0
3:      move.l  (%sp)+,%a2
        rts
4:      moveq   #0,%d0
        bra.s   3b

        | ---- RemHead: A0 = list; gives the node or 0
remhead:
        move.l  (%a0),%a1
        move.l  (%a1),%d0
        beq.s   1f
        move.l  %d0,(%a0)
        exg     %d0,%a1
        move.l  %a0,LN_PRED(%a1)
1:      rts

        | ---- Text: A0 = characters, A1 = bitmap, D0 = count; eight rows of each character's
        |      pattern are or-ed into the bitmap at a bit position that moves on by 6
text_r: movem.l %d2-%d6/%a2-%a3,-(%sp)
        lea     font,%a2
        moveq   #0,%d5                  | bit position
        moveq   #0,%d6                  | sum of what was written
        subq.w  #1,%d0
1:      moveq   #0,%d1
        move.b  (%a0)+,%d1
        sub.b   #32,%d1
        and.w   #15,%d1
        lsl.w   #3,%d1
        lea     0(%a2,%d1.w),%a3
        move.w  %d5,%d2
        lsr.w   #3,%d2                  | byte in the row
        move.w  %d5,%d3
        and.w   #7,%d3                  | shift
        moveq   #8-1,%d4
2:      moveq   #0,%d1
        move.b  (%a3)+,%d1
        ror.w   #8,%d1
        lsr.w   %d3,%d1
        or.w    %d1,0(%a1,%d2.w)
        add.w   %d1,%d6
        add.w   #40,%d2                 | next row
        dbra    %d4,2b
        addq.w  #6,%d5
        cmp.w   #300,%d5
        bcs.s   3f
        moveq   #0,%d5
3:      dbra    %d0,1b
        move.l  %d6,%d0
        movem.l (%sp)+,%d2-%d6/%a2-%a3
        rts

        .data
        .balign 4
        | the jump table, below the base
        jmp     text_r
        jmp     remhead
        jmp     findname
        jmp     enqueue
        jmp     free
        jmp     alloc
base:   .fill   0x40, 1, 0
names:  .asciz  "timer.device"
        .asciz  "graphics.library"
        .asciz  "trackdisk.device"
        .asciz  "input.device"
        .asciz  "intuition.library"
        .asciz  "console.device"
        .asciz  "dos.library"
        .asciz  "layers.library"
text:   .ascii  "The quick brown fox jumps over the lazy dog, 0123456789 times; then it reads a disk "
        .ascii  "block and.."
        .balign 4
font:   .rept   16
        .byte   0x18, 0x3C, 0x66, 0x7E, 0x66, 0x66, 0x00, 0x5A
        .endr
bitmap: .fill   40*8+64, 1, 0
        .balign 8
heap:   .fill   512, 1, 0
heapend:
