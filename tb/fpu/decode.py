#!/usr/bin/env python3
"""T-14, the decode test: every command word with every class of addressing mode, and the 512 first words with coprocessor number 1.

usage: decode.py table                 check the table below against the counts of docs/spec/fpu-encoding.md A.9
       decode.py cmd EA class out      out.s runs the 8,192 command words of a class with one EA field, out.exp: a bit each, 1 = line-F trap
       decode.py first 0 0 out         ... the 512 first words, a long word each: the vector taken, or 0
       (EA in hexadecimal, class 0 to 7; tb/fpu/decode.sh runs them all)

The table is made from docs/spec/fpu-encoding.md (A.1 to A.9), not from the decoder.  The program writes each command word into
an instruction in its own code, with $0800 behind it: as extension words that is an index of 0 or a displacement, and where the instruction does not take
them they are harmless instructions (BTST #0,D0 a pair).
"""
import sys
CLASSES = (0x00, 0x08, 0x10, 0x18, 0x20, 0x28, 0x30, 0x38, 0x39, 0x3a, 0x3b, 0x3c, 0x3d)       # the EA fields run: one of each kind
MISSING_OPS, MISSING_P = {0x02, *range(0x06, 0x18), 0x19, 0x1c, 0x1d, *range(0x30, 0x38)}, True                       # what is not built yet and has to trap (empty, False: all is there)
def kind(ea):
    m, r = ea >> 3, ea & 7
    return ('dn', 'an', 'ind', 'inc', 'dec', 'd16', 'idx')[m] if m < 7 else ('absw', 'absl', 'pc', 'pcx', 'imm', 'no', 'no', 'no')[r]
MEM_ALT = {'ind', 'inc', 'dec', 'd16', 'idx', 'absw', 'absl'}
MEM = MEM_ALT | {'pc', 'pcx', 'imm'}
CONTROL = {'ind', 'd16', 'idx', 'absw', 'absl', 'pc', 'pcx'}
def legal(cmd, ea, all_built=True):
    """None: it runs; else who finds that it does not"""
    c, f, k, op = cmd >> 13, cmd >> 10 & 7, kind(ea), cmd & 127
    if c == 1 or c in (0, 2) and op & 64 and not (c == 2 and f == 7): return 'fpu'
    if not all_built and (c == 0 and op in MISSING_OPS or c == 2 and f != 7 and (op in MISSING_OPS or f == 3 and MISSING_P) or c == 3 and f in (3, 7) and MISSING_P): return 'fpu'
    if c == 0 or c == 2 and f == 7: return None
    if c == 2: ok = MEM | ({'dn'} if f in (0, 1, 4, 6) else set())
    elif c == 3: ok = MEM_ALT | ({'dn'} if f in (0, 1, 4, 6) else set())
    elif c in (4, 5):
        n = bin(f).count('1')                                   # (no register: FPIAR)
        ok = (MEM if c == 4 else MEM_ALT) | ({'dn'} if n <= 1 else set()) | ({'an'} if f in (0, 1) else set())
    elif c == 6: ok = CONTROL | {'inc'}
    else: ok = CONTROL - {'pc', 'pcx'} | {'dec'}
    return None if k in ok else 'mpu'

def table():
    want = {0: (262144, 0, 262144), 1: (0, 0, 524288), 2: (243200, 51712, 229376), 3: (376832, 147456, 0), 4: (417792, 106496, 0), 5: (393216, 131072, 0),
            6: (294912, 229376, 0), 7: (278528, 245760, 0)}
    for c in range(8):
        n = {None: 0, 'mpu': 0, 'fpu': 0}
        for cmd in range(c << 13, c + 1 << 13):
            for ea in range(64): n[legal(cmd, ea)] += 1
        assert (n[None], n['mpu'], n['fpu']) == want[c], (c, n)
    print('decode table: as the counts of A.9')

HEAD = """        .text
        .globl  run
run:    movem.l %d2-%d7/%a2-%a6,-(%sp)
        lea     0x08020000,%a6
        lea     0x08008000,%a0
        move.l  #tany,%d0
        moveq   #63,%d1
1:      move.l  %d0,(%a0)+
        addq.l  #8,%d0
        dbf     %d1,1b
        lea     0x08008000,%a0
        movec   %a0,%vbr
"""
TAIL = """        move.l  %a6,%d0
        sub.l   #0x08020000,%d0
        movem.l (%sp)+,%d2-%d7/%a2-%a6
        rts
""" + """tany:
""" + ''.join('        move.w  #%d,-(%%sp)\n        bra.w   tcom\n' % v for v in range(64)) + """
tcom:   move.w  (%sp)+,vect+2                   | which vector, and back to where the test goes on
        move.l  2(%sp),pcval
        move.l  after,2(%sp)
        move.w  (%sp),-(%sp)
        move.w  #0x2700,(%sp)
        addq.l  #2,%sp
        move.w  6(%sp),%d0
        and.w   #0xf000,%d0
        beq.s   1f
        fmove.l #0,%fpcr
1:      rte
        .data
        .balign 4
vect:   .long   0
pcval:  .long   0
after:  .long   0
keep:   .long   0,0
zero:   .space  4
"""
def cmd_program(ea, c, out):
    s = HEAD + """        move.l  #back,after
        move.l  #0x%04x,%%d7
next:   move.w  %%d7,site+2
        clr.l   vect
        lea     0x08030800,%%a0
        moveq   #0,%%d0
        jmp     site
        .balign 4
site:   .short  0xf2%02x,0%s
back:   nop
        fmove.l #0,%%fpcr
        move.l  vect,%%d0
        add.l   %%d6,%%d6
        cmp.l   #11,%%d0
        bne.s   1f
        cmp.l   #site,pcval
        bne.s   2f
        cmp.l   #0x08030800,%%a0
        bne.s   2f
        addq.l  #1,%%d6
        bra.s   2f
1:      tst.l   %%d0
        bne.s   bad
2:      addq.l  #1,%%d7
        move.l  %%d7,%%d0
        and.w   #31,%%d0
        bne.s   next
        move.l  %%d6,(%%a6)+
        move.l  %%d7,%%d0
        and.w   #0x1fff,%%d0
        bne     next
        bra.s   done
bad:    move.l  #0xbad00000,(%%a6)+
        move.l  %%d7,(%%a6)+
        move.l  %%d0,(%%a6)+
done:
""" % (c << 13, ea, ',0x0800' * 8) + TAIL
    open(out + '.s', 'w').write(s)
    with open(out + '.exp', 'w') as f:
        for i in range(0, 8192, 32):
            f.write('%08x\n' % int(''.join('1' if legal(c << 13 | i + j, ea, False) else '0' for j in range(32)), 2))

def first_program(out):
    s, e = [HEAD], []
    for w in range(512):
        t, ea = w >> 6, w & 63; k = kind(ea); v = 0; cmd = [0]
        if t == 0: cmd = [0]                                     # FMOVE FP0,FP0: the EA field means nothing
        elif t == 1:
            if k == 'an': cmd = [0x0f, 4]                        # FDBcc, true: goes on
            elif k in ('pc', 'pcx', 'imm'): cmd = [0] + [0] * {'pc': 1, 'pcx': 2, 'imm': 0}[k]       # FTRAPcc, false
            elif k == 'no': v = 11
        elif t == 2: cmd = [2]                                    # FBcc.W, FBcc.L: to the next instruction, taken or not
        elif t == 3: cmd = [0, 4]
        elif t == 4: cmd = []; v = 0 if k in CONTROL - {'pc', 'pcx'} | {'dec'} else 11
        elif t == 5: cmd = []; v = 0 if k in CONTROL | {'inc'} else 11
        else: cmd = []; v = 11
        x = {'d16': ['0'], 'idx': ['0'], 'absw': ['0x1000'], 'absl': ['0x0803', '0x0800'], 'pc': ['zero-.'], 'pcx': ['0x0170', 'zero-.+2>>16', '(zero-.+4)&0xffff']}.get(k, []) if t in (1, 4, 5) and not (t == 1 and k in ('an', 'pc', 'pcx', 'imm')) else []
        if v: x = []
        if t == 5 and k == 'pcx': x = ['0x0170', '0', 'zero-site%d-2' % w]
        if t == 5 and k == 'pc': x = ['zero-site%d-2' % w]
        s.append(('        move.l  #back%d,after\n        clr.l   vect\n        movem.l %%a6/%%sp,keep\n        lea     0x08030800,%%a0\n' + ''.join('        move.l  %%%%a0,%%%%a%d\n' % i for i in range(1, 8))
                 + '        moveq   #0,%%d0\n%s        clr.l   0x08030800\n        clr.l   0x1000.w\n'
                 'site%d:  .short  %s\nback%d:  movem.l keep,%%a6/%%sp\n        move.l  vect,(%%a6)+') % (w, '        fmove.x %fp0,%fp0\n' if t == 4 else '', w, ','.join(['0x%04x' % (0xf200 | w)] + ['0x%04x' % c for c in cmd] + x), w))
        e.append('%08x' % v)
    s.append(TAIL.replace('zero:   .space  4\n', ''))
    s.append('        .text\n        .balign 4\nzero:   .long 0')
    open(out + '.s', 'w').write('\n'.join(s) + '\n'); open(out + '.exp', 'w').write('\n'.join(e) + '\n')

if sys.argv[1] == 'table': table()
elif sys.argv[1] == 'cmd': cmd_program(int(sys.argv[2], 16), int(sys.argv[3]), sys.argv[4])
else: first_program(sys.argv[4])
