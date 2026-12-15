| bootrom.s: the boot ROM of the adapter's control board (board 2).
|
| Written from scratch for this project (clean-room rule in CLAUDE.md), from
| Commodore's documentation of the expansion architecture: the autoconfig
| chapter of the Amiga Hardware Reference Manual, the include files
| libraries/configregs.h, libraries/configvars.h and exec/memory.h, the
| expansion library chapter of the ROM Kernel Manual (Libraries) and the
| autodoc of exec.library's AddMemList.  docs/LOG.md (session A6) says where
| they were read; docs/ADAPTER_SPEC.md section 9.2 describes this program.
|
| What the system does with it.  Board 2's type byte says that its boot vector
| is valid, and the vector gives the offset of this image from the board's
| base.  When expansion.library configures the board it reads the first byte
| here (how the image is to be read, and when), copies `da_Size` bytes of it
| into memory it allocates, and calls the copy at `da_DiagPoint` with
|     A0 = the board's base      A2 = the copy      A3 = the board's ConfigDev
|     A5 = ExpansionBase         A6 = ExecBase
| A result of zero in D0 would make it free the copy.
|
| What this program does: it gives the 16 MB of fast RAM at $08000000 to
| exec with AddMemList, at priority 10, so that it is used before the Zorro II
| fast RAM (priority 0) and before Chip RAM (-10).  The name is not copied by
| exec: it is the one in the copy, which stays.
|
| The image is position independent and holds no resident tag: nothing is
| started from it later.  The boot point is never called (no boot node is
| made); it is there because the system ignores an image whose boot point
| offset is zero.
|
| Build: make -C tb bootrom  (fw/bootrom.hex is checked in: 512 long words,
| the contents of the block RAM in rtl/adapter/b64_ctl.v).

        .equ    DAC_WORDWIDE,   0x80    | the image is read a word at a time
        .equ    DAC_CONFIGTIME, 0x10    | ... and called when the board is configured
        .equ    MEMF_PUBLIC,    1
        .equ    MEMF_FAST,      4
        .equ    LVO_AddMemList, -618
        .equ    FAST32,         0x08000000
        .equ    FAST32_SIZE,    0x01000000

        .text
diag:   .byte   DAC_WORDWIDE + DAC_CONFIGTIME   | da_Config
        .byte   0                               | da_Flags
        .word   diagend - diag                  | da_Size: all of it is copied
        .word   diagpt - diag                   | da_DiagPoint
        .word   bootpt - diag                   | da_BootPoint
        .word   name - diag                     | da_Name
        .word   0, 0                            | reserved

diagpt: movem.l %d2/%a0-%a1,-(%sp)
        move.l  #FAST32_SIZE,%d0
        moveq   #MEMF_FAST + MEMF_PUBLIC,%d1
        moveq   #10,%d2
        lea     FAST32,%a0
        lea     name(%pc),%a1
        jsr     LVO_AddMemList(%a6)
        movem.l (%sp)+,%d2/%a0-%a1
        moveq   #1,%d0                          | keep the copy
        rts

bootpt: moveq   #0,%d0
        rts

name:   .asciz  "base64 fast memory"
        .even
diagend:
