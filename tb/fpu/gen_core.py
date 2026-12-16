#!/usr/bin/env python3
"""Test programs for the core with the FPU (FPU=1), expected log from the reference model.  Session A10, part 2.

usage: gen_core.py count seed out        writes out.s and out.exp (one line a logged long word: value and a note)

A chain of random FP instructions in which every result stays in the registers and is used again: register to register,
all formats and addressing modes, control registers, FMOVE.X to memory, line-F traps of what is not built yet,
integer multiplies and divides in between.  The instruction words are encoded here, not by the assembler.
"""
import os, random, sys
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..', 'tools', 'fpu'))
import fpu_model as M
N, R, OUT = int(sys.argv[1]), random.Random(int(sys.argv[2])), sys.argv[3]
FAULTS = len(sys.argv) > 4 and sys.argv[4] == 'faults'      # operands in the bench's bus error region
F64 = (1 << 64) - 1
OPS = [0x22] * 4 + [0x28] * 3 + [0x23] * 3 + [0] * 3 + [0x18, 0x1A, 0x38, 0x3A, 0x20, 0x20, 0x24, 0x27, 0x04, 0x01, 0x03, 0x1E, 0x1F, 0x21, 0x25, 0x26]
SIZE = dict(L=4, S=4, X=12, W=2, D=8, B=1)
code, data, exp, lab = [], [], [], [0]
fp = [0] * 8
cr = dict(cr=0, sr=0, iar=0)            # (iar: value less the address of the label in iarl, or a plain number)
iarl = None
emit = code.append
def label():
    lab[0] += 1; return 'l%d' % lab[0]
def words(*w): emit('        .short  ' + ','.join(x if isinstance(x, str) else '0x%04x' % (x & 0xffff) for x in w))
def want(v, note): exp.append('%08x %s' % (v & 0xffffffff, note))
def ext():
    k = R.random(); s = R.getrandbits(1) << 79
    if k < .07: return s | 0x7fff << 64 | R.choice((0, 1 << 63, 3 << 62, 1, R.getrandbits(64)))
    if k < .14: return s | R.choice((0, R.getrandbits(62)))
    if k < .2: return s | R.randrange(0x7fff) << 64 | R.getrandbits(64)
    return s | 0x3fff + R.randrange(-30, 30) << 64 | 1 << 63 | R.getrandbits(63) & F64 << R.choice((0, 11, 40, 55))
def operand(f):
    n = SIZE[f]; v = R.getrandbits(8 * n)
    if f == 'X': e = ext(); v = e >> 64 << 80 | R.getrandbits(16) << 64 | e & F64
    elif f == 'S' and R.random() < .8: v = R.getrandbits(1) << 31 | R.randrange(100, 156) << 23 | R.getrandbits(23)
    elif f == 'D' and R.random() < .8: v = R.getrandbits(1) << 63 | R.randrange(990, 1060) << 52 | R.getrandbits(52)
    return v.to_bytes(n, 'big')
def bytes_(b): return '.byte ' + ','.join('%d' % x for x in b)

def where(n, b, out=False, dn=True):
    """choose an addressing mode for n bytes b (or room for them): returns EA field, extension words, what follows the
    instruction, and the address register check to log; the set-up is emitted here"""
    modes = ['ind', 'inc', 'dec', 'd16', 'idx', 'absl', 'mi', 'full', 'sinc', 'sdec'] + ([] if out else ['pc', 'pcx', 'imm', 'pcf']) + (['dn'] * 3 if dn and n <= 4 else [])
    if FAULTS and out: modes.remove('sinc')     # (the frame of a fault on the last write goes onto the operand: A7 is past it by then)
    m = R.choice(modes); a = R.randrange(4); L = label(); x = R.randrange(1, 4); step = n
    if m == 'dn':
        if not out:
            v = int.from_bytes(b, 'big') | (R.getrandbits(32) << 8 * n & 0xffffffff)
            emit('        move.l  #0x%08x,%%d%d' % (v, x))
        return x, [], '', None, 'd%d' % x
    if m == 'imm':
        w = b if n > 1 else bytes([R.getrandbits(8)]) + b
        return 0x3c, [w[i] << 8 | w[i + 1] for i in range(0, len(w), 2)], '', None, None
    if m in ('pc', 'pcx', 'pcf'):
        tail = '        bra.s   %se\n%s: %s\n        .even\n%se:' % (L, L, bytes_(b), L)
        if m == 'pc': return 0x3a, ['%s-.' % L], tail, None, None
        emit('        moveq   #%d,%%d%d' % (x * 2, x))
        if m == 'pcx': return 0x3b, ['0x%04x+((%s-.-%d)&255)' % (x << 12, L, x * 2)], tail, None, None
        return 0x3b, ['0x%04x' % (x << 12 | 0x120), '%s-.+2-%d' % (L, x * 2)], tail, None, None        # base displacement of a word
    sect = R.choice((0, 2))                                                  # long word aligned or not
    data.append('        .balign 4\n        .skip   %d,0\n%s: %s\n        .space 4' % (sect + (104 if FAULTS and m in ('sinc', 'sdec') else 4),       # (A7: room for the bus error frame)
                L, ('.space %d' % n) if out else bytes_(b)))
    r = '%%a%d' % a; chk = None
    if m in ('sinc', 'sdec'):
        step = 2 if n == 1 else n
        emit('        move.l  %sp,savesp\n        lea     ' + L + ('+%d' % step if m == 'sdec' else '') + ',%sp')
        return (0x1f if m == 'sinc' else 0x27), [], '        move.l  %sp,%d0\n        move.l  savesp,%sp\n        sub.l   #' + L + ',%d0\n        move.l  %d0,(%a6)+', (step if m == 'sinc' else 0, 'A7 after ' + m), L
    if m == 'absl': return 0x39, [None, L], '', None, L
    disp = {'ind': 0, 'inc': 0, 'dec': -n, 'd16': R.randrange(-300, 300) & ~1, 'idx': R.randrange(-40, 40) & ~1, 'mi': 0, 'full': 0}[m]
    if m == 'mi':
        data.append('        .balign 4\np%s: .long  %s-%d' % (L, L, x * 4 + 8))
        emit('        lea     p%s-100,%s\n        moveq   #%d,%%d%d' % (L, r, x, x))
        return 0x30 | a, [x << 12 | 0x0d26, 100, 8], '', None, L           # ([bd.W,An],Xn.L*4,od.W)
    if m == 'full':
        emit('        lea     %s-0x12344,%s\n        moveq   #%d,%%d%d' % (L, r, x, x))
        return 0x30 | a, [x << 12 | 0x0930, 1, 0x2344 - x], '', None, L                 # (bd.L,An,Xn.L)
    emit('        lea     %s%+d,%s' % (L, -disp, r))
    after = '        sub.l   #%s,%s\n        move.l  %s,(%%a6)+' % (L, r, r)
    if m == 'ind': return 0x10 | a, [], after, (0, 'An'), L
    if m == 'inc': return 0x18 | a, [], after, (n, 'An after (An)+'), L
    if m == 'dec': return 0x20 | a, [], after, (0, 'An after -(An)'), L
    if m == 'd16': return 0x28 | a, [disp], after, (-disp, 'An'), L
    emit('        moveq   #%d,%%d%d' % (disp, x)); emit('        lea     %s-%d,%s' % (L, 20 + disp, r))
    return 0x30 | a, [x << 12 | 0x0800 | 20], '', None, L                               # (d8,An,Xn.L)

def instr(op, cmd, e, tail, after=False):
    if after: emit('        lea     logtrap,%a5')
    if FAULTS: emit('        move.b  #%d,0x08000304' % (0xC1 + R.randrange(4)))      # a bus error on the first to fourth access
    l = label(); emit(l + ':'); words(op, cmd)
    if e and e[0] is None: emit('        .long   ' + e[1])
    elif e: words(*e)
    if after:                           # an integer instruction that steps an address register, right behind
        emit('        move.l  (%a5)+,%d0\n        sub.l   #logtrap,%a5\n        move.l  %a5,(%a6)+'); want(4, 'An of the next instruction')
    if tail: emit(tail)
    return l

def chk(c):
    if c: want(c[0], c[1])
def status(note):
    """FPSR and FPIAR, through one control register move each"""
    k = R.random()
    words(0xf200, 0xa800); emit('        move.l  %d0,(%a6)+'); want(cr['sr'], 'FPSR ' + note)
    if k < .3:
        words(0xf200, 0xa400)
        if iarl: emit('        sub.l   #%s,%%d0' % iarl)
        emit('        move.l  %d0,(%a6)+'); want(cr['iar'], 'FPIAR ' + note)
def show(n, note):
    """a register through FMOVE.X: first to (A6)+, the log"""
    global iarl
    b, exc = M.store('X', fp[n], cr['cr'])
    l = instr(0xf21e, 0x6800 | n << 7, [], '')
    cr['sr'] = M.fpsr_after(cr['sr'], M.R(None, None, exc, None))
    if cr['cr'] & 0x7f00: iarl, cr['iar'] = l, 0
    for i in range(3): want(int.from_bytes(b[4 * i:4 * i + 4], 'big'), 'FP%d word %d %s' % (n, i, note))

for i in range(8):
    fp[i] = M.op(0, 0, b := operand('X'), 0, 'X').val
    cr['sr'] = M.fpsr_after(cr['sr'], M.op(0, 0, b, 0, 'X'))
    e, x, t, c, _ = where(12, b)
    instr(0xf200 | e, 0x4800 | i << 7, x, t); chk(c)
for n in range(N):
    k = R.random(); d, s = R.randrange(8), R.randrange(8); op = R.choice(OPS)
    if k < .42:                                           # register to register, often a run of them
        for _ in range(R.choice((1, 1, 2, 4))):
            ea = R.choice((0x18, 0x23, 0x2a, 0x31, 0x39, 0x3c)) if R.random() < .1 else 0     # the field means nothing here
            l = instr(0xf200 | ea, s << 10 | d << 7 | op, [], ''); r = M.op(op, fp[d], fp[s], cr['cr'], 'X')
            if r.val is not None: fp[d] = r.val
            cr['sr'] = M.fpsr_after(cr['sr'], r)
            if cr['cr'] & 0x7f00: iarl, cr['iar'] = l, 0
            s, d, op = d, R.randrange(8), R.choice(OPS)
        note = 'after op $%02X' % op
        if R.random() < .5: show(s, note)
        status(note)
    elif k < .78:                                                                  # from memory, a data register, an immediate
        f = R.choice('LSXWDBXD'); b = operand(f)
        e, x, t, c, _ = where(SIZE[f], b)
        l = instr(0xf200 | e, 0x4000 | 'LSXPWDB'.index(f) << 10 | d << 7 | op, x, t, R.random() < .3); chk(c)
        r = M.op(op, fp[d], b, cr['cr'], f)
        if r.val is not None: fp[d] = r.val
        cr['sr'] = M.fpsr_after(cr['sr'], r)
        if cr['cr'] & 0x7f00: iarl, cr['iar'] = l, 0
        note = 'after op $%02X.%s EA $%02X' % (op, f, e)
        show(d, note); status(note)
    elif k < .85:                                                                  # FMOVE to memory or a data register
        f = R.choice('XXLSWDBSD'); z = SIZE[f]
        e, x, t, c, where_ = where(z, b'', out=True)
        b, exc = M.store(f, fp[s], cr['cr'])
        if FAULTS: emit('        clr.l   rdf')
        if e < 8: emit('        move.l  #0x5a5a5a5a,%' + where_)
        l = instr(0xf200 | e, 0x6000 | 'LSXPWDB'.index(f) << 10 | s << 7, x, t); chk(c)
        if FAULTS and not (len(x) == 3 and x[0] & 0xfff == 0x0d26):          # no read there before the write
            emit('        move.l  rdf,(%a6)+'); want(0, 'bus errors on a read')
        cr['sr'] = M.fpsr_after(cr['sr'], M.R(None, None, exc, None))
        if cr['cr'] & 0x7f00: iarl, cr['iar'] = l, 0
        if e < 8: emit('        move.l  %%%s,(%%a6)+' % where_); want(0x5a5a5a5a >> 8 * z << 8 * z | int.from_bytes(b, 'big'), 'FMOVE.%s FP%d to Dn' % (f, s))
        for i in range((z + 3) // 4 if e > 7 else 0):                     # (the bytes after it stay 0)
            emit('        move.l  %s+%d,(%%a6)+' % (where_, 4 * i)); want(int.from_bytes((b + bytes(3))[4 * i:4 * i + 4], 'big'), 'FMOVE.%s FP%d to EA $%02X word %d' % (f, s, e, i))
        status('after FMOVE out')
    elif k < .93:                                                                  # a control register in
        w = R.choice(('cr', 'cr', 'cr', 'sr', 'iar')); v = R.getrandbits(32)
        if w == 'cr': v = R.choice((0, 0, 0x40, 0x80)) | R.choice((0, 0x10, 0x20, 0x30)) | (R.choice((0x4000, 0x2000, 0x1000, 0x7f00)) if R.random() < .25 else 0) | R.getrandbits(16) << 16
        e, x, t, c, _ = where(4, v.to_bytes(4, 'big'))
        bit = dict(cr=0x1000, sr=0x0800, iar=0x0400)[w]
        instr(0xf200 | e, 0x8000 | bit, x, t); chk(c)
        cr[w] = v & dict(cr=0xfff0, sr=0x0ffffff8, iar=0xffffffff)[w]
        if w == 'iar': iarl = None
        e, x, t, c, p = where(4, b'', out=True)                                     # and out again
        instr(0xf200 | e, 0xa000 | bit, x, t); chk(c)
        emit('        move.l  %s,(%%a6)+' % ('%' + p if e < 8 else p)); want(cr[w], w + ' out to EA $%02X' % e)
    elif k < .97:                                                                  # not built (yet), or never: line F
        cmd = R.choice((0x4c00 | d << 7, 0x5c00 | 0x32, 0x400e, 0x4010, 0x6c00, 0x7c00, 0x6800, 0x7480, 0x4822, 0x5400, 0x9800, 0xb800, 0xbc00, 0x8000, 0xd0ff, 0xf0ff, 0xd01c, 0xc000, 0x2000, 0x0002, 0x043f))
        a = R.randrange(4); l = label()
        ea = R.choice((0x18 | a, 0x20 | a, 0x18 | a, 0x20 | a, 0x08 | a, 0x3d)) if cmd & 0xe000 else 0                     # (An)+ and -(An): An must not change
        if cmd in (0x6800, 0x7480, 0x4822, 0x5400): ea = R.randrange(8)                  # a long format and a data register
        emit('        lea     %sn,%%a5\n        lea     logtrap,%%a%d\n%s:' % (l, a, l)); words(0xf200 | ea, cmd); emit('%sn:' % l)
        emit('        sub.l   #logtrap,%%a%d\n        move.l  %%a%d,(%%a6)+\n        sub.l   #%s,%%d7\n        move.l  %%d7,(%%a6)+\n        move.l  %%d6,(%%a6)+' % (a, a, l))
        want(0, 'An after the trap of $%04X' % cmd); want(0, 'stacked PC'); want(0x2c, 'format word')
        status('after a trap')
    elif k < .98:                                                                  # traced: an instruction that runs, and one that traps
        for cmd, cnt in ((s << 10 | d << 7, 2), (0x5c00, 1)):
            l = label(); emit('        lea     %sn,%%a5\n        move.w  #0xA700,%%sr' % l); t = instr(0xf200, cmd, [], '')
            emit('%sn:    move.w  #0x2700,%%sr\n        move.l  traces,(%%a6)+\n        clr.l   traces' % l); want(cnt + FAULTS, 'trace exceptions')      # (the arming of the bus error is traced too)
            if cnt == 2:
                r = M.op(0, fp[d], fp[s], cr['cr'], 'X'); cr['sr'] = M.fpsr_after(cr['sr'], r)
                if r.val is not None: fp[d] = r.val
                if cr['cr'] & 0x7f00: iarl, cr['iar'] = t, 0
        show(d, 'after a traced FMOVE')
    else:                                                                            # the core's own multiplier, divider, shifter
        a, b = R.getrandbits(32), R.getrandbits(R.choice((8, 16, 31))) | 1
        emit('        move.l  #%d,%%d4\n        move.l  #%d,%%d5\n        divul.l %%d5,%%d3:%%d4\n        move.l  %%d4,(%%a6)+\n        move.l  %%d3,(%%a6)+\n        mulu.l  %%d5,%%d4\n        lsl.l   #3,%%d4\n        move.l  %%d4,(%%a6)+' % (a, b))
        want(a // b, 'quotient'); want(a % b, 'remainder'); want((a // b * b & 0xffffffff) << 3, 'product')
for i in range(8): show(i, 'at the end')
status('at the end')

src = """| generated by tb/fpu/gen_core.py %s
        .text
        .globl  run
run:    movem.l %%d2-%%d7/%%a2-%%a6,-(%%sp)
        lea     0x08020000,%%a6
        lea     0x08008000,%%a0
        movec   %%a0,%%vbr
        move.l  #trapf,11*4(%%a0)
        move.l  #tbus,2*4(%%a0)
        move.l  #trace,9*4(%%a0)
        clr.l   traces
%s
        clr.b   0x08000304
        move.l  %%a6,%%d0
        sub.l   #0x08020000,%%d0
        movem.l (%%sp)+,%%d2-%%d7/%%a2-%%a6
        rts
trapf:  move.l  2(%%sp),%%d7
        moveq   #0,%%d6
        move.w  6(%%sp),%%d6
        move.l  %%a5,2(%%sp)
        rte
trace:  addq.l  #1,traces
        rte
tbus:   addq.l  #1,0x08009000
        btst    #6,11(%%sp)
        beq.s   1f
        addq.l  #1,rdf
1:      rte
        .balign 4
logtrap: .long  0
savesp: .long   0
traces: .long   0
rdf:    .long   0
        %s
        .balign 4
%s
""" % (' '.join(sys.argv[1:3]), '\n'.join(code), '.section .data' if not FAULTS else '.section .fault,"aw"', '\n'.join(data))
open(OUT + '.s', 'w').write(src)
open(OUT + '.exp', 'w').write('\n'.join(exp) + '\n')
