#!/usr/bin/env python3
"""A program for the core with the FPU whose expected log is what a real MC68882 did (tests/fpu/chip/, the probe run of
18 December 2026): the points a single FPU command cannot show.  tb/fpu/chip.sh builds and runs it.

usage: chip_core.py tests/fpu/chip out      writes out.s and out.exp (value, case of the probe, what it is)

What is asked, with the probe's cases: the 32 predicates for the 16 sets of condition codes (P00 to P15); FMOVECR with an offset of
$40 or more takes line F (C065 to C128); a pending exception is reported by the next FP instruction of any kind, a move of a
control register and FMOVEM too (F001, A21, A23, E080, E082, E084); the frame the handler saves (E029); a traced FMOVE to memory
that traps: the FP handler first, the trace after its RTE (A60); FSAVE after an illegal command word and a second FSAVE give an
idle frame (A05, A08); FPIAR after line F (A50, A51); the odd FMOVEM (D335).  Where the chip's answer depends on how far its
last instruction had come (frame $0 or $9: E051 and E057 differ between the two runs), the expected value is the one of
docs/FPU_SPEC.md F-28: frame $0 at the instruction that reports.
"""
import sys
src, out = sys.argv[1], sys.argv[2]
pred = [l.split() for l in open(src + '/pred.txt') if l[0] != '#']
code, exp = [], []
emit = code.append
def want(v, note): exp.append('%08x %s' % (v & 0xffffffff, note))
def begin(): emit('        bsr     clear')
def log(slot, n=1, at=0):
    for k in range(n): emit('        move.l  %s+%d,(%%a6)+' % (slot, 4 * (at + k)))

# ---- the predicates ------------------------------------------------------------------------------------------------------
for cc, true, bsun in pred:
    emit('        moveq   #0,%d1\n        moveq   #0,%d2')
    for p in range(32):
        emit('        fmove.l #0x%08x,%%fpsr\n        .short  0xf240,0x%04x\n        tst.b   %%d0\n        beq.s   1f\n        bset    #%d,%%d1\n1:      fmove.l %%fpsr,%%d3\n'
             '        btst    #15,%%d3\n        beq.s   1f\n        bset    #%d,%%d2\n1:' % (int(cc, 16) << 24, p, p, p))
    emit('        move.l  %d1,(%a6)+\n        move.l  %d2,(%a6)+')
    want(int(true, 16), 'P%02d predicates that are true' % int(cc, 16)); want(int(bsun, 16), 'P%02d predicates that set BSUN' % int(cc, 16))

# ---- FMOVECR with bit 6 of the offset: line F ---------------------------------------------------------------------------------
for o in (0x40, 0x7f):
    begin(); emit('        fmove.l #0,%%fpcr\n        lea     1f(%%pc),%%a4\n        lea     2f(%%pc),%%a5\n1:      .short  0xf200,0x%04x\n2:' % (0x5c00 | o)); log('lf', 2)
    want(0xf11e002c, 'C%03d FMOVECR #$%02X: line F' % (o + 1, o)); want(0, 'C%03d the stacked PC is the instruction' % (o + 1))

# ---- who reports a pending exception ----------------------------------------------------------------------------------------
PEND = '        bsr     clear\n        moveq   #0,%d6\n        fmove.l #0,%fpcr\n        fmove.s #0x7f800000,%fp0\n        fmove.s #0x7f800000,%fp1\n        fmove.l #0x0f000000,%fpsr\n        fmove.l #0x2000,%fpcr\n        lea     buf,%a0\n        lea     1f(%pc),%a4\n        fsub.x  %fp1,%fp0\n        nop\n        nop\n'
emit(PEND + '1:      fmove.l %fpsr,%d0'); log('fp', 2); emit('        move.l  %d0,(%a6)+')
want(0x00d0, 'F001 A21 A23 OPERR pending: reported by FMOVE from FPSR, frame $0'); want(0, 'F001 the stacked PC is that instruction'); want(0x01002080, 'F001 FPSR: the condition codes of the result held back')
emit(PEND + '1:      fmove.l #0,%fpcr\n        nop'); log('fp', 2); emit('        fnop')
want(0x00d0, 'E080 OPERR pending, then FPCR cleared: reported by that move'); want(0, 'E080 at that instruction')
emit(PEND + '1:      fmove.l #0,%fpsr\n        nop'); log('fp', 2); emit('        fnop')
want(0x00d0, 'E082 OPERR pending, then FPSR cleared: reported by that move'); want(0, 'E082 at that instruction')
emit(PEND + '1:      fmovem.x %fp1,(%a0)\n        nop'); log('fp', 2); emit('        fmove.l %fpcr,%d0\n        move.l  (%a0),(%a6)+\n        move.l  %d0,(%a6)+\n        fnop')
want(0x00d0, 'E084 OPERR pending, then FMOVEM: reported by FMOVEM'); want(0, 'E084 at that instruction'); want(0x7fff0000, 'E084 FMOVEM done'); want(0x2000, 'E084 FPCR')

# ---- the frame the handler saves (E029: FADD.S with a signalling NaN, SNAN enabled) ------------------------------------------------
begin(); emit('        fmove.l #0x4000,%fpcr\n        fmove.l #0,%fpsr\n        fmove.w #1,%fp0\n        moveq   #1,%d6\n        fadd.s  #0x7f812345,%fp0\n        nop\n        lea     1f(%pc),%a4\n1:      fmove.l %fpsr,%d0\n        moveq   #0,%d6'); log('fp', 2); log('fr', 5); emit('        move.l  %d0,(%a6)+\n        fnop')
want(0x00d8, 'E029 SNAN from single: vector 54, frame $0'); want(0, 'E029 at the next instruction')
want(0xa8004422, 'E029 frame +$04: the word of the instruction that reports, then the culprit\'s'); want(0x7fff0000, 'E029 exceptional operand'); want(0x01234500, 'E029 exceptional operand: no integer bit'); want(0, 'E029 exceptional operand')
want(0, 'E029 BIU flags, bit 27: clear while pending'); want(0x01004080, 'E029 FPSR: NAN set')

# ---- a traced FMOVE.B to memory that takes its own exception --------------------------------------------------------------------
begin(); emit('        fmove.l #0x2000,%fpcr\n        fmove.l #0,%fpsr\n        fmove.w #300,%fp1\n        lea     buf,%a0\n        lea     1f(%pc),%a4\n        ori.w   #0x8000,%sr\n1:      fmove.b %fp1,(%a0)\n        nop\n        andi.w  #0x3fff,%sr'); log('fp', 3); log('tr', 3); emit('        fnop')
want(0x90d0, 'A60 the FP exception: frame $9, vector 52'); want(0, 'A60 its instruction address'); want(1, 'A60 it is taken first'); want(0x7ace2024, 'A60 the trace: frame $2, vector 9'); want(4, 'A60 PC behind the FMOVE'); want(2, 'A60 it is taken second, after the handler\'s RTE')

# ---- FSAVE: idle after an illegal command word, and idle twice in a row ----------------------------------------------------------------
begin(); emit('        fmove.l #0,%fpcr\n        frestore nullf\n        lea     2f(%pc),%a5\n        lea     1f(%pc),%a4\n1:      .short  0xf200,0x2000\n2:      fsave   buf'); log('lf', 2); emit('        moveq   #0,%d0\n        move.w  buf,%d0\n        move.l  %d0,(%a6)+')
want(0xf11e002c, 'A08 an illegal command word: line F'); want(0, 'A08 at the instruction'); want(0x1f38, 'A08 FSAVE after it: an idle frame')
emit('        frestore nullf\n        fmove.w #3,%fp1\n        fadd.x  %fp1,%fp1\n        fnop\n        fsave   buf\n        fsave   buf\n        moveq   #0,%d0\n        move.w  buf,%d0\n        move.l  %d0,(%a6)+')
want(0x1f38, 'A05 a second FSAVE straight after the first: idle again')

# ---- FPIAR after line F ---------------------------------------------------------------------------------------------------------
for n, w, v, t in ((50, 0x2000, 0x12345678, 'a command word that does not exist: FPIAR stays'), (51, 0x4822, 0, 'FADD.X with An as operand: FPIAR is that instruction (less its address: 0)')):
    begin(); emit('        fmove.l #0x2000,%%fpcr\n        fmove.l #0x12345678,%%fpiar\n        lea     2f(%%pc),%%a5\n        lea     1f(%%pc),%%a4\n1:      .short  0x%04x,0x%04x\n2:      fmove.l %%fpiar,%%d0\n%s' % (0xf200 if n == 50 else 0xf208, w, '        sub.l   %a4,%d0' if n == 51 else '        nop'))
    log('lf', 2); emit('        move.l  %d0,(%a6)+')
    want(0xf11e002c, 'A%d line F' % n); want(0, 'A%d at the instruction' % n); want(v, 'A%d %s' % (n, t))

# ---- FMOVEM list $C0 with mode 10 to -(A0) ----------------------------------------------------------------------------------------
emit('        fmove.l #0,%fpcr\n        fmove.w #3,%fp0\n        fmove.w #5,%fp1\n        lea     buf+24,%a0\n        .short  0xf220,0xf0c0\n        move.l  buf,(%a6)+\n        move.l  buf+4,(%a6)+')
want(0x40010000, 'D335 the lowest address holds FP1 (5)'); want(0xa0000000, 'D335 FP1')

open(out + '.exp', 'w').write('\n'.join(exp) + '\n')
open(out + '.s', 'w').write("""| generated by tb/fpu/chip_core.py
        .text
        .globl  run
run:    movem.l %d2-%d7/%a2-%a6,-(%sp)
        lea     0x08020000,%a6
        lea     0x08008000,%a0
        movec   %a0,%vbr
        move.l  #tline,11*4(%a0)
        move.l  #ttrace,9*4(%a0)
        moveq   #6,%d0
        lea     48*4(%a0),%a1
1:      move.l  #tfp,(%a1)+
        dbra    %d0,1b
        moveq   #0,%d6
""" + '\n'.join(code) + """
        fmove.l #0,%fpcr
        move.l  %a6,%d0
        sub.l   #0x08020000,%d0
        movem.l (%sp)+,%d2-%d7/%a2-%a6
        rts
| line F: note it and where, go on at (a5)
tline:  move.l  #0xf11e0000,%d7
        move.w  6(%sp),%d7
        move.l  %d7,lf
        move.l  2(%sp),%d7
        sub.l   %a4,%d7
        move.l  %d7,lf+4
        move.l  %a5,2(%sp)
        rte
| vectors 48 to 54: format and vector, where (for a frame $9 the instruction's address), the state frame if d6 is set
tfp:    tst.l   fp                              | (only the first one of a check is kept)
        bne.s   3f
        move.w  6(%sp),fp+2
        move.l  2(%sp),%d7
        btst    #7,6(%sp)
        beq.s   1f
        move.l  8(%sp),%d7
1:      sub.l   %a4,%d7
        move.l  %d7,fp+4
        addq.l  #1,seq
        move.l  seq,fp+8
3:      fsave   -(%sp)
        tst.l   %d6
        beq.s   2f
        move.l  4(%sp),fr
        move.l  0x28(%sp),fr+4
        move.l  0x2c(%sp),fr+8
        move.l  0x30(%sp),fr+12
        move.l  0x38(%sp),%d7
        and.l   #0x08000000,%d7
        move.l  %d7,fr+16
2:      bset    #3,0x38(%sp)
        frestore (%sp)+
        rte
| trace: note the frame and where, and switch tracing off
ttrace: move.l  #0x7ace0000,%d7
        move.w  6(%sp),%d7
        move.l  %d7,tr
        move.l  2(%sp),%d7
        sub.l   %a4,%d7
        move.l  %d7,tr+4
        addq.l  #1,seq
        move.l  seq,tr+8
        bclr    #7,(%sp)
        rte
clear:  lea     lf,%a1
        moveq   #13,%d7
1:      clr.l   (%a1)+
        dbra    %d7,1b
        rts
        .data
        .balign 4
nullf:  .long   0
lf:     .long   0,0
fp:     .long   0,0,0
fr:     .long   0,0,0,0,0
tr:     .long   0,0,0
seq:    .long   0
buf:    .space  256
""")
