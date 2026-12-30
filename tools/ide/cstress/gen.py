#!/usr/bin/env python3
"""tools/ide/cstress/gen.py OUTDIR [SEED]: the code that cstress loads and runs, and what it must return (session T2).

Writes into OUTDIR:
  blobs.s    NB pieces of 68020 code, each BS bytes, position independent: u32 f(u32 seed) in the C calling
             convention.  Assembled and linked at 0 they are the file blobs.dat that the program reads from the disk
             piece by piece into ONE buffer and calls at once.  Every piece has the same shape and other
             constants, so a line of the piece before that is still in the instruction cache gives another result.
  tasks.s    two long routines of the same kind (tk0, tk1), linked into the program: what the two extra tasks run
  gen.h      NB, BS, the two seeds, want[NB][2], twant[2][8] and TOTAL, the check sum of all results in the order
             the program makes them
Each piece is a chain of operations on D0 (and D1 inside its subroutines), with instruction lengths of 2, 4, 6 and
10 bytes mixed so that instructions lie across the ends of cache lines in many ways: add, subtract and exclusive
or with a long constant, rotates, NOT, SWAP, ADDQ, a short branch over an ILLEGAL word, a DBF loop, and calls of
four subroutines at the piece's end.  The model below computes the result; tools/ide/cstress/Makefile's `selftest`
runs every piece on the core alone and compares (so the model is checked before any long simulation).
"""
import random, sys
out = sys.argv[1]; rnd = random.Random(int(sys.argv[2]) if len(sys.argv) > 2 else 20261229)
NB, BS, TS = 40, 4096, 12288
SEEDS = (0x13572468, 0xC0FFEE11)
M = 0xFFFFFFFF
def rol(v, n): return ((v << n) | (v >> (32 - n))) & M
def piece(name, size, glob):
    """the text of one piece and its model: a list of steps"""
    cs = [rnd.randrange(0x10000, M) for _ in range(4)]
    t = ['%s%s:' % ('        .globl  %s\n' % name if glob else '', name), '        move.l  4(%sp),%d0', '        move.l  %d2,-(%sp)',
         '        move.l  %d0,%d1', '        eor.l   #0xA5A5A5A5,%d1']
    steps = [('init',)]; n = 4 + 2 + 2 + 6; tail = 2 + 2 + 4 * 10 + 8; lab = 0
    while n < size - tail - 12:
        k = rnd.randrange(10)
        if k < 3:
            c = rnd.randrange(0x10000, M); op = ('add', 'eor', 'sub')[k]
            t.append('        %s.l   #0x%08X,%%d0' % (op, c)); steps.append((op, c)); n += 6
        elif k == 3: r = rnd.randrange(1, 9); t.append('        rol.l   #%d,%%d0' % r); steps.append(('rol', r)); n += 2
        elif k == 4: t.append('        not.l   %d0'); steps.append(('not',)); n += 2
        elif k == 5: t.append('        swap    %d0'); steps.append(('rol', 16)); n += 2
        elif k == 6: r = rnd.randrange(1, 9); t.append('        addq.l  #%d,%%d0' % r); steps.append(('add', r)); n += 2
        elif k == 7:
            lab += 1; t += ['        bra.s   %s_s%d' % (name, lab), '        .word   0x4AFC', '%s_s%d:' % (name, lab)]; n += 4
        elif k == 8:
            j = rnd.randrange(4); t.append('        bsr.w   %s_f%d' % (name, j)); steps.append(('call', cs[j])); n += 4
        else:
            lab += 1; r = rnd.randrange(1, 5)
            t += ['        moveq   #%d,%%d2' % r, '%s_l%d: rol.l   #1,%%d0' % (name, lab), '        addq.l  #3,%d0', '        dbf     %%d2,%s_l%d' % (name, lab)]
            steps.append(('loop', r)); n += 10
    t += ['        move.l  (%sp)+,%d2', '        rts']
    for j in range(4): t += ['%s_f%d: add.l   #0x%08X,%%d1' % (name, j, cs[j]), '        eor.l   %d1,%d0', '        rts']
    t.append('        .balign 4, 0x4A\n        .space  %d-(.-%s), 0x4A' % (size, name))        # the rest: bytes that are no instruction of the piece
    return '\n'.join(t), steps
def run(steps, seed):
    d0 = seed; d1 = 0
    for s in steps:
        k = s[0]
        if k == 'init': d1 = d0 ^ 0xA5A5A5A5
        elif k == 'add': d0 = (d0 + s[1]) & M
        elif k == 'sub': d0 = (d0 - s[1]) & M
        elif k == 'eor': d0 ^= s[1]
        elif k == 'rol': d0 = rol(d0, s[1])
        elif k == 'not': d0 ^= M
        elif k == 'call': d1 = (d1 + s[1]) & M; d0 ^= d1
        elif k == 'loop':
            for _ in range(s[1] + 1): d0 = (rol(d0, 1) + 3) & M
    return d0
bl = [piece('b%d' % k, BS, False) for k in range(NB)]
tk = [piece('tk%d' % k, TS, True) for k in range(2)]
open(out + '/blobs.s', 'w').write('| made by tools/ide/cstress/gen.py\n        .text\n        .balign 4\n        .globl  blobs\nblobs:\n' + '\n'.join(t for t, _ in bl) + '\n')
open(out + '/tasks.s', 'w').write('| made by tools/ide/cstress/gen.py\n        .text\n        .balign 4\n' + '\n'.join(t for t, _ in tk) + '\n')
want = [[run(st, sd) for sd in SEEDS] for _, st in bl]
twant = [[run(st, sd) for sd in range(8)] for _, st in tk]
PASSES = 2; total = 0; i = 0
for _ in range(PASSES):
    for w in want:
        for r in w: total = ((rol(total, 5) ^ r) + i) & M; i += 1
h = ['/* made by tools/ide/cstress/gen.py */', '#define NB %d' % NB, '#define BS %d' % BS, '#define PASSES %d' % PASSES,
     '#define SEED0 0x%08Xul' % SEEDS[0], '#define SEED1 0x%08Xul' % SEEDS[1], '#define TOTAL 0x%08Xul' % total,
     'static const unsigned long want[NB][2] = {' + ', '.join('{0x%08Xul, 0x%08Xul}' % tuple(w) for w in want) + '};',
     'static const unsigned long twant[2][8] = {' + ', '.join('{' + ', '.join('0x%08Xul' % x for x in w) + '}' for w in twant) + '};']
open(out + '/gen.h', 'w').write('\n'.join(h) + '\n')
print('cstress: %d pieces of %d bytes, two task routines of %d bytes; check sum %08X' % (NB, BS, TS, total))
