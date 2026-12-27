| tb/adapter/rom/ident.s: an identity mapping, switched on (row A20, session S5 of docs/MMU_SPEC.md, 13.4).
| Included by the test ROMs behind their first instructions when they are assembled with --defsym IDENT=1
| (make -C tb MMU=1 IDENT=1 ...): the whole test then runs with the 68030's translation on, every address
| translated onto itself.  One table of 256 short page descriptors in Chip RAM at $7E000, each for 16 MB (early
| termination), U and M set already so that a search writes nothing; TC: pages of 4 KB, 8 and 12 index bits
| (with --defsym IDENT32K=1 pages of 32 KB: code and data that share a page then take turns in one entry of the
| translation cache, question O-110, and every access is a search of the tables).
| Uses A1 and D0.  The two PMOVEs are written as words (the ROMs are assembled for a 68020).
        .ifdef  LIBMAP
| (session P1, 27 December 2026) --defsym LIBMAP=1 with IDENT=1: a mapping shaped like the one a 68030 MMU
| library sets up, as its public documentation describes it (docs/STUDY_68030.md 2.7): every address onto
| itself, a tree of three levels of short descriptors (7, 7 and 6 index bits, pages of 4 KB), one root for
| the supervisor and one for the user (TC's SRE), the transparent registers not used, the used and modified
| bits clear at the start, Chip RAM and the bus marked "do not cache".  Memory that is in use has page
| descriptors (the first 256 KB of Chip RAM and the first 1 MB of the fast RAM at $08000000); the rest ends
| early at the first or second level.  The tables are in fast RAM at $080E0000.  Uses A1, D0 and D1.
        .equ    LT,0x080E0000
        lea     LT,%a1                  | both first tables: 128 entries of 32 MB each
        moveq   #1,%d1
6:      moveq   #0x01,%d0
7:      move.l  %d0,(%a1)+
        addi.l  #0x02000000,%d0
        bcc.s   7b
        dbra    %d1,6b
        moveq   #0x41,%d0               | second level for 0 to $01FFFFFF: 128 entries of 256 KB, not cached
        moveq   #127,%d1
7:      move.l  %d0,(%a1)+
        addi.l  #0x00040000,%d0
        dbra    %d1,7b
        move.l  #0x08000001,%d0         | second level for $08000000 to $09FFFFFF
        moveq   #127,%d1
7:      move.l  %d0,(%a1)+
        addi.l  #0x00040000,%d0
        dbra    %d1,7b
        moveq   #0x41,%d0               | pages of 0 to $3FFFF
        moveq   #63,%d1
7:      move.l  %d0,(%a1)+
        addi.l  #0x1000,%d0
        dbra    %d1,7b
        move.l  #0x08000001,%d0         | pages of $08000000 to $080FFFFF: four tables
        move.w  #255,%d1
7:      move.l  %d0,(%a1)+
        addi.l  #0x1000,%d0
        dbra    %d1,7b
        move.l  #LT+0x402,%d0
        move.l  %d0,LT
        move.l  %d0,LT+0x200
        move.l  #LT+0x602,%d0
        move.l  %d0,LT+16
        move.l  %d0,LT+0x200+16
        move.l  #LT+0x802,LT+0x400
        move.l  #LT+0x902,LT+0x600
        move.l  #LT+0xA02,LT+0x604
        move.l  #LT+0xB02,LT+0x608
        move.l  #LT+0xC02,LT+0x60C
        lea     9f(%pc),%a1
        .word   0xF011,0x4800           | pmove (%a1),%srp
        addq.l  #8,%a1
        .word   0xF011,0x4C00           | pmove (%a1),%crp
        addq.l  #8,%a1
        .word   0xF011,0x4000           | pmove (%a1),%tc
        bra.s   8f
        .balign 4
9:      .long   0x80000002,LT
        .long   0x80000002,LT+0x200
ident_tc:
        .long   0x82C07760              | E, SRE, pages of 4 KB, 7, 7 and 6 index bits
ident_off:
        .long   0
8:
        .else
        lea     0x7E000,%a1
        moveq   #0x19,%d0
7:      move.l  %d0,(%a1)+
        addi.l  #0x01000000,%d0
        bcc.s   7b
        lea     9f(%pc),%a1
        .word   0xF011,0x4C00           | pmove (%a1),%crp
        addq.l  #8,%a1
        .word   0xF011,0x4000           | pmove (%a1),%tc
        bra.s   8f
        .balign 4
9:      .long   0x80000002,0x0007E000
ident_tc:
        .ifdef  IDENT32K
        .long   0x80F08900              | pages of 32 KB (8 and 9 index bits)
        .else
        .long   0x80C08C00              | pages of 4 KB (8 and 12 index bits)
        .endif
ident_off:
        .long   0                       | (TROFF of rom.s: translation off before the Amiga is reset, see there)
8:
        .endif
