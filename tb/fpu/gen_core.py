#!/usr/bin/env python3
"""Test programs for the core with the FPU (FPU=1), expected log from the reference model.  Session A10, parts 2 and 3.

usage: gen_core.py count seed out        writes out.s and out.exp (one line a logged long word: value and a note; a value
                                         @label+n is resolved by tb/fpu/resolve.py when the program is linked)

A chain of random FP instructions in which every result stays in the registers and is used again: register to register,
all formats and addressing modes, control registers, FMOVE to memory, FMOVEM, the conditionals, FSAVE and FRESTORE, line-F traps
of what is not built yet or never will be, integer multiplies and divides in between.  Exceptions are enabled now and then: the handler
logs the stack frame, FPSR, FPIAR and the state frame, marks the exception as dealt with and returns.  The instruction words are
encoded here, not by the assembler.
"""
import os, random, sys
sys.path[:0] = [os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..', 'tools', d) for d in ('fpu', 'ucode')]
import fpu_model as M, fpmacro
N, R, OUT = int(sys.argv[1]), random.Random(int(sys.argv[2])), sys.argv[3]
KIND = sys.argv[4] if len(sys.argv) > 4 else 'plain'         # plain, faults; with random interrupts whose handler uses the FPU: irq, user (user state), trace (T1 always on, its handler uses the FPU too)
IRQ = KIND in ('irq', 'user', 'trace'); SR = dict(irq=0x2000, user=0, trace=0xA000).get(KIND, 0x2700)
FAULTS = KIND == 'faults' or IRQ and int(sys.argv[2]) % 2 == 0      # operands in the bench's bus error region
F64 = (1 << 64) - 1
OPS = [0x22] * 4 + [0x28] * 3 + [0x23] * 3 + [0] * 3 + [0x18, 0x1A, 0x38, 0x3A, 0x20, 0x20, 0x24, 0x27, 0x04, 0x01, 0x03, 0x1E, 0x1F, 0x21, 0x25, 0x26]
TRANS = sorted(fpmacro.CODES.values()); OPS += TRANS[::2] if int(sys.argv[2]) % 2 else TRANS[1::2]      # (half of the transcendental functions in a program)
REDUNDANT = {0x05: 0x04, 0x1B: 0x1A, **dict.fromkeys(range(0x29, 0x30), 0x28), 0x39: 0x38, 0x3C: 0x38, 0x3D: 0x38, 0x3B: 0x3A, 0x3E: 0x3A, 0x3F: 0x3A,
             0x07: 0x06, 0x0B: 0x0A, 0x13: 0x12, 0x17: 0x16}
SIZE = dict(L=4, S=4, X=12, W=2, D=8, B=1, P=12)
code, data, exp, lab = [], [], [], [0]
fp = [0] * 8
cr = dict(cr=0, sr=0, iar=0)            # (iar: value less the address of the label in iarl, or a plain number)
iarl = None
pend, null, lcmd, xop = False, False, 0, 0                  # exception pending, reset state, last command word, exceptional operand
lw = 0                                  # the last command word or predicate that was written to the FPU, whatever became of it (F-31)
emit = code.append
def label():
    lab[0] += 1; return 'l%d' % lab[0]
def words(*w): emit('        .short  ' + ','.join(x if isinstance(x, str) else '0x%04x' % (x & 0xffff) for x in w))
def want(v, note): exp.append(('%08x %s' % (v & 0xffffffff, note)) if isinstance(v, int) else '%s %s' % (v, note))
def enabled(): return cr['cr'] >> 8 & 0xff
def happened():
    e = cr['sr'] >> 8 & 0xff
    return (e | (M.INEX2 if e & M.OVFL else 0)) & enabled()
def due(): return pend and happened()
def vector(e):
    for bit, v in ((M.BSUN, 48), (M.SNAN, 54), (M.OPERR, 52), (M.OVFL, 53), (M.UNFL, 51), (M.DZ, 50), (M.INEX2 | M.INEX1, 49)):
        if e & bit: return v
def iar(): return cr['iar'] if iarl is None else '@%s+%d' % (iarl, cr['iar'])
def want_frame(note):
    want((0x38 if null else 0x1f38) << 16 | 0xffff, 'state frame' + note)
    if null: return
    want(lw << 16 | lcmd, 'command words' + note)                   # (+$04: the last one written, the reporting one's; +$06: the culprit's)
    for i, x in enumerate((xop >> 64 << 16, xop >> 32, xop)): want(x, 'exceptional operand %d%s' % (i, note))
    want(0x770fffff if pend else 0x7f0fffff, 'flags' + note)
def peek(note):
    """FSAVE to the stack and FRESTORE of the same frame: the state stays as it is; the frame's first long words go to the log"""
    emit('        .short  0xf327\n        move.l  (%sp),(%a6)+'); want((0x38 if null else 0x1f38) << 16 | 0xffff, 'state frame' + note)
    if not null: emit('        move.l  4(%sp),(%a6)+'); want(lw << 16 | lcmd, 'command words' + note)
    emit('        .short  0xf35f')
def trapped(v, l, nine=None):
    """what the handler of vectors 48 to 54 logs; afterwards nothing is pending, and a BSUN handler has cleared NAN"""
    global pend
    n = ' in the handler of vector %d' % v
    want((9 << 12 if nine else 0) | v * 4, 'format word' + n)
    want('@e%s+0' % l if nine else '@%s+0' % l, 'PC' + n)
    if nine: want('@%s+0' % l, 'instruction address' + n); want(nine[0], 'operation word' + n); want(nine[1], 'operand address' + n)
    want(cr['sr'], 'FPSR' + n); want(iar(), 'FPIAR' + n); want_frame(n)
    pend = False
    if v == 48: cr['sr'] &= ~0x01000000
def pre(l):
    """an arithmetic instruction or a conditional begins: a pending exception is reported, or forgotten if it has no vector any more"""
    global pend, null
    if due(): trapped(vector(happened()), l)
    pend = null = False
def report(l):
    """a move of a control register or FMOVEM begins: a pending exception is reported (F-28); it forgets nothing"""
    if due(): trapped(vector(happened()), l)
def post(l, cmd, exc, cc, quot, x, store=None):
    """an arithmetic instruction has ended"""
    global iarl, pend, lcmd, xop
    cr['sr'] = M.fpsr_after(cr['sr'], M.R(None, cc, exc, quot)); lcmd = cmd
    if enabled() & 0x7f: iarl, cr['iar'] = l, 0
    if happened():
        pend = True
        if x is not None: xop = x
        if store: trapped(vector(happened()), l, store)
def ext():
    k = R.random(); s = R.getrandbits(1) << 79
    if k < .07: return s | 0x7fff << 64 | R.choice((0, 1 << 63, 3 << 62, 1, R.getrandbits(64)))
    if k < .14: return s | R.choice((0, R.getrandbits(62)))
    if k < .2: return s | R.randrange(0x7fff) << 64 | R.getrandbits(64)
    return s | 0x3fff + R.randrange(-30, 30) << 64 | 1 << 63 | R.getrandbits(63) & F64 << R.choice((0, 11, 40, 55))
def operand(f):
    if f == 'P': return packed()
    n = SIZE[f]; v = R.getrandbits(8 * n)
    if f == 'X': e = ext(); v = e >> 64 << 80 | R.getrandbits(16) << 64 | e & F64
    elif f == 'S' and R.random() < .8: v = R.getrandbits(1) << 31 | R.randrange(100, 156) << 23 | R.getrandbits(23)
    elif f == 'D' and R.random() < .8: v = R.getrandbits(1) << 63 | R.randrange(990, 1060) << 52 | R.getrandbits(52)
    return v.to_bytes(n, 'big')
def packed():
    """a packed operand whose power of ten is exact: the conversion is then the nearest number (beyond 10^27: tb/fpu/pack.sh, F-20)"""
    x = R.randrange(-11, 44); d = int(''.join(R.choice('0123456789') for _ in range(R.choice((17, 17, 5, 1)))).ljust(17, '0'), 16) if R.random() < .9 else R.getrandbits(68)
    v = R.getrandbits(1) << 95 | (x < 0) << 94 | int(str(abs(x)), 16) << 80 | R.choice((0, R.getrandbits(12))) << 68 | d
    if R.random() < .1: v = R.getrandbits(1) << 95 | 0x7fff << 80 | R.choice((0, R.getrandbits(64)))
    return v.to_bytes(12, 'big')
def bytes_(b): return '.byte ' + ','.join('%d' % x for x in b)

def where(n, b, out=False, dn=True):
    """choose an addressing mode for n bytes b (or room for them): returns EA field, extension words, what follows the
    instruction, and the address register check to log; the set-up is emitted here"""
    modes = ['ind', 'inc', 'dec', 'd16', 'idx', 'absl', 'mi', 'full', 'sinc', 'sdec'] + ([] if out else ['pc', 'pcx', 'imm', 'pcf']) + (['dn'] * 3 if dn and n <= 4 else [])
    if IRQ: modes = [m for m in modes if m not in ('sinc', 'sdec')]                            # (A7 in the operands: an interrupt's frame would go there)
    if FAULTS and enabled(): modes = [m for m in modes if m not in ('sinc', 'sdec')]        # (a handler's stack must not have bus errors)
    elif enabled(): modes = [m for m in modes if m not in ('sinc', 'sdec')]         # (the frame of a trap would go onto the operand)
    if FAULTS and out and 'sinc' in modes: modes.remove('sinc')     # (the frame of a fault on the last write goes onto the operand: A7 is past it by then)
    if FAULTS and os.environ.get('FP_NOSDEC') and 'sdec' in modes: modes.remove('sdec')    # (the 68030 build, MMU_SPEC.md D-21 and D-22: its frame lies over an operand under the supervisor stack pointer)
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
    data.append('        .balign 4\n        .skip   %d,0\n%s: %s\n        .space 4' % (sect + (200 if m in ('sinc', 'sdec') else 4),       # (A7: room for the frames of a bus error and of a handler)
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

def instr(op, cmd, e, tail, after=False, done=None, ar=True, fault=4):
    """done: what `post` gets, or a function that logs what the instruction itself causes; ar: it reports pending exceptions
    (True: an arithmetic instruction or a conditional; 'r': a move of control registers or FMOVEM; False: FSAVE, FRESTORE)"""
    if after: emit('        lea     logtrap,%a5')
    if FAULTS and fault: emit('        move.b  #%d,0x08000304' % (0xC1 + R.randrange(fault)))      # a bus error on the first to fourth access
    wrote(op, cmd)
    l = label(); emit(l + ':'); words(op, cmd) if cmd is not None else words(op)
    if ar == 'r': report(l)
    elif ar: pre(l)
    while e:                                                        # None: the next one is a long word
        if e[0] is None: emit('        .long   ' + e[1]); e = e[2:]
        else: words(e[0]); e = e[1:]
    emit('e%s:' % l)
    if callable(done): done(l)
    elif done: post(l, cmd, *done)
    if after:                           # an integer instruction that steps an address register, right behind
        emit('        move.l  (%a5)+,%d0\n        sub.l   #logtrap,%a5\n        move.l  %a5,(%a6)+'); want(4, 'An of the next instruction')
    if tail: emit(tail)
    return l

def wrote(op, cmd):
    """the instruction's command word or predicate goes to the FPU: it is the last one written, and the reset state is over (F-30, F-31)"""
    global lw, null
    t = op >> 6 & 7
    if t == 0 and cmd is not None: lw, null = cmd & 0xffff, False
    elif t == 1: lw, null = cmd & 31, False
    elif t in (2, 3): lw, null = op & 31, False
def chk(c):
    if c: want(c[0], c[1])
def status(note):
    """FPSR and FPIAR, through one control register move each"""
    k = R.random()
    instr(0xf200, 0xa800, [], '', ar='r', fault=0); emit('        move.l  %d0,(%a6)+'); want(cr['sr'], 'FPSR ' + note)
    if k < .3:
        instr(0xf200, 0xa400, [], '', ar='r', fault=0)
        emit('        move.l  %d0,(%a6)+'); want(iar(), 'FPIAR ' + note)
def certain(op, b, f):
    """Is the FPU's result the nearest one for this argument?  Its last step rounds a number that is off by a little: not next to a point where
    the rounding changes.  (In a chain of instructions every bit counts; tb/fpu/trans.sh measures the error itself.)"""
    x, _ = M.to_extended(b, M.rounding_mode(cr['cr']), f); k, s, m, e_ = M.unpack(x)
    if k != M.NUM: return True
    if op in (0x0e, 0x0f, 0x1d, 0x30) and x >> 64 & 0x7fff >= 0x4042: return False
    true = M._transc(op, x, cr['cr'])
    if any(not isinstance(v.val, M.Exact) for v in true): return True
    if op == 0x0d: return False             # (FATANH: the unit's number before the last rounding and fpmacro.run()'s differ by up to most of a
                                            #  unit there, more than the margin below: 19 December 2026, program 19_400_plain, the same on main)
    n = m.bit_length(); got, _ = fpmacro.run(op, (s, m << 72 - n, e_ - 72 + n))
    for v, g in zip(true, sorted(got, key=lambda g: g[0])):                  # (the sine, 'last', comes first in both)
        def half(m, e):                                                        # in halves of the last of 64 bits, with 8 bits more
            n = m.bit_length() - 73; return (m >> n if n >= 0 else m << -n), e + n
        a, c = half(v.val.m, v.val.e), half(g[2], g[3])
        if a[0] >> 8 != c[0] >> 8 or a[1] != c[1] or not 8 < c[0] & 255 < 248: return False
    return True
def arith(op, b, f, src, e, x, t, after, d):
    """an instruction with its result in FPd"""
    if op in TRANS:
        if certain(op, b, f):
            code = R.choice([c for c, o in REDUNDANT.items() if o == op] or [op]) if R.random() < .15 else op; c = R.randrange(8) if op == 0x30 else 0
            r = M.transc(op, b, cr['cr'], f)
            l = instr(0xf200 | e, src << 10 | d << 7 | code | c, x, t, after, (r[0].exc, r[0].cc, None, M.exceptional_operand(op, 0, b, cr['cr'], f)))
            if op == 0x30 and r[1].val is not None: fp[c] = r[1].val
            if r[0].val is not None: fp[d] = r[0].val
            return l
        op = 0x22
    cmd = src << 10 | d << 7 | (R.choice([c for c, o in REDUNDANT.items() if o == op] or [op]) if R.random() < .15 else op); r = M.op(op, fp[d], b, cr['cr'], f)
    l = instr(0xf200 | e, cmd, x, t, after, (r.exc, r.cc, r.quot, M.exceptional_operand(op, fp[d], b, cr['cr'], f)))
    if r.val is not None: fp[d] = r.val
    return l
def movecr(d):
    k = R.choice(list(M.CONSTANTS) * 2 + list(range(64))); r = M.movecr(k, cr['cr'])         # (from $40 on it is line F: among the traps below)
    instr(0xf200 | (R.choice((0x18, 0x23, 0x2a, 0x31, 0x39, 0x3c)) if R.random() < .2 else 0), 0x5c00 | d << 7 | k, [], '', done=(r.exc, r.cc, None, M.movecr_exceptional_operand(k, cr['cr'])))
    if r.val is not None: fp[d] = r.val
def stored(f, n, e, where_, k=None):
    b, exc = M.store(f, fp[n], cr['cr'], k)
    return b, (exc, None, None, M.store_exceptional_operand(f, fp[n], cr['cr'], k), (0x000ff200 | e, 0 if e < 8 else '@%s+0' % where_))
def traced_store(n):
    """FMOVE.L FPn,(A6)+: the long word goes to the log; no bus error is armed"""
    b, args = stored('L', n, 0x1e, None)
    def done(l):
        at = 0x08020000 + 4 * len(exp)
        want(int.from_bytes(b, 'big'), 'FP%d as a long word, traced' % n)
        post(l, 0x6000 | n << 7, *args[:4], (0x000ff21e, at))
    instr(0xf21e, 0x6000 | n << 7, [], '', done=done, fault=0)
def show(n, note):
    """a register through FMOVE.X: first to (A6)+, the log"""
    b, args = stored('X', n, 0x1e, None)
    def done(l):
        at = 0x08020000 + 4 * len(exp)                              # (the operand's address, if it traps: behind it in the log)
        for i in range(3): want(int.from_bytes(b[4 * i:4 * i + 4], 'big'), 'FP%d word %d %s' % (n, i, note))
        post(l, 0x6800 | n << 7, *args[:4], (0x000ff21e, at))
    instr(0xf21e, 0x6800 | n << 7, [], '', done=done)

def conditional(kind=None):
    """FBcc, FNOP, FScc, FDBcc, FTRAPcc with any of the 64 predicates"""
    global lcmd
    p = R.getrandbits(6) if R.random() < .8 else 0; kind = kind or R.choice(('bw', 'bl', 's', 's', 'db', 'tw', 'tl', 'tn')); L = label(); truth = [False]
    def cond(l):
        global lcmd
        true, bsun = M.predicate(p & 31, cr['sr'] >> 24 & 15); lcmd = p & 31                  # (the pending exception was dealt with before)
        if bsun:
            cr['sr'] |= 0x8080
            if enabled() & 0x80:
                globals().update(iarl=l); cr['iar'] = 0
                trapped(48, l)                                                          # the handler clears NAN; then it runs again
                true, bsun = M.predicate(p & 31, cr['sr'] >> 24 & 15); lcmd = p & 31
        truth[0] = true
    path = lambda: emit('        moveq   #0,%%d0\n        bra.s   %sz\n%st:     moveq   #1,%%d0\n%sz:     move.l  %%d0,(%%a6)+' % (L, L, L))
    if kind == 'bw': instr(0xf280 | p, None, ['%st-.' % L], '', done=cond); path(); want(truth[0], 'FBcc.W $%02X' % p)
    elif kind == 'bl': instr(0xf2c0 | p, None, [None, '%st-.' % L], '', done=cond); path(); want(truth[0], 'FBcc.L $%02X' % p)
    elif kind == 's':
        e, x, t, c, w = where(1, b'', out=True)
        if e < 8: emit('        move.l  #0x5a5a5a5a,%' + w)
        instr(0xf240 | e, p, x, t, done=cond); chk(c); v = 255 if truth[0] else 0
        if e < 8: emit('        move.l  %%%s,(%%a6)+' % w); want(0x5a5a5a00 | v, 'FScc Dn $%02X' % p)
        else: emit('        move.l  %s,(%%a6)+' % w); want(v << 24, 'FScc $%02X EA $%02X' % (p, e))
    elif kind == 'db':
        n, hi = R.choice((0, 1, 2, 0x8000, 0xffff)), R.getrandbits(16); x = R.randrange(1, 4)
        emit('        move.l  #0x%08x,%%d%d' % (hi << 16 | n, x)); instr(0xf248 | x, p, ['%st-.' % L], '', done=cond); path()
        left = n if truth[0] else (n - 1) & 0xffff
        want(not truth[0] and left != 0xffff, 'FDBcc $%02X' % p); emit('        move.l  %%d%d,(%%a6)+' % x); want(hi << 16 | left, 'FDBcc counter')
    else:
        o = dict(w=2, l=3, n=4)[kind[1]]
        emit('        clr.l   traps'); l = instr(0xf278 | o, p, [R.getrandbits(16) for _ in range(4 - o if o == 4 else o - 1)], '', done=cond)
        if truth[0]: want(0x201c, 'FTRAPcc format word'); want('@e%s+0' % l, 'FTRAPcc PC'); want('@%s+0' % l, 'FTRAPcc instruction address')
        emit('        move.l  traps,(%a6)+'); want(truth[0], 'FTRAPcc $%02X' % p)
    if R.random() < .4: status('after a conditional')

def tight():
    """a conditional branch straight behind the instruction that makes its condition codes"""
    n, d = R.randrange(8), R.randrange(8)
    arith(R.choice((0, 0x22, 0x28, 0x23, 0x1a, 0x18, 0x20, 0x04, 0x38, 0x3a)), fp[n], 'X', n, 0, [], '', False, d); conditional(R.choice(('bw', 'bl')))

def immediate(w, v):
    """a control register from an immediate long word"""
    global null, iarl
    instr(0xf23c, 0x8000 | dict(cr=0x1000, sr=0x0800)[w], [v >> 16, v & 0xffff], '', ar='r'); null = False
    cr[w] = v & dict(cr=0xfff0, sr=0x0ffffff8)[w]
def due_now():
    """an exception that waits for the next instruction"""
    immediate('cr', 0x7f00); b = (0x7fff << 64 | 0x2345 << 32 | 1).to_bytes(10, 'big'); b = b[:2] + bytes(2) + b[2:]
    arith(R.choice((0, 0x22, 0x28)), b, 'X', 0x12, 0x3c, [b[i] << 8 | b[i + 1] for i in range(0, 12, 2)], '', False, R.randrange(8))
def conditions():
    """conditionals with condition codes that no operation gives"""
    immediate('sr', R.getrandbits(32) & 0x0ffffff8)
    for _ in range(R.choice((2, 4, 6))): conditional()

def odd():
    """FBcc and FDBcc to an odd address: an address error inside the instruction, as Bcc and DBcc take it (D-28), frame $B.  (The address field at +$10 holds
    the last data address, as after a Bcc: not looked at.)"""
    global pend, null, lcmd, lw
    immediate('cr', 0); immediate('sr', R.getrandbits(4) << 24); p = R.getrandbits(5); lw = p; kind = R.choice(('bw', 'bl', 'db', 'db')); l, x = label(), R.randrange(1, 4)
    n = R.choice((0, 1, 5)); true, bsun = M.predicate(p, cr['sr'] >> 24 & 15); taken = true if kind != 'db' else not true
    if bsun: cr['sr'] |= 0x8080
    pend, null, lcmd = False, False, p
    emit('        lea     %sn,%%a5\n        move.l  #%d,%%d%d\n        clr.l   odds' % (l, n, x)); emit(l + ':')
    if kind == 'bw': words(0xf280 | p, '%st-.' % l)
    elif kind == 'bl': words(0xf2c0 | p); emit('        .long   %st-.' % l)
    else: words(0xf248 | x, p, '%st-.' % l)
    emit('%sn:    move.l  odds,(%%a6)+' % l)
    if taken:
        want(0xb00c, 'odd target: format word'); want('@%st+0' % l if kind == 'db' else '@%s+0' % l, 'odd target: PC')
    want(taken, 'odd target $%02X' % p); emit('        bra.s   %se\n        .short  0x4afc\n        .byte   0x4a\n%st:     .byte   0xfc\n%se:' % (l, l, l))
    emit('        move.l  %%d%d,(%%a6)+' % x); want((n - 1) & 0xffff if kind == 'db' and taken else n, 'counter'); status('after an odd target')

def long_where(n, b, kinds):
    """a mode for a long operand that is not the general kind: EA field, extension words, address of the operand, expected An"""
    m = R.choice(kinds); a = R.randrange(4); L = label(); x = R.randrange(1, 4)
    data.append('        .balign 4\n        .skip   %d,0\n%s: %s\n        .space 4' % (R.choice((0, 2)) + 4, L, ('.space %d' % n if b is None else bytes_(b)) if n else '.space 4'))
    r = '%%a%d' % a
    if m == 'absl': return 0x39, [None, L], L, None
    if m == 'idx':
        emit('        moveq   #%d,%%d%d\n        lea     %s-28,%s' % (8, x, L, r)); return 0x30 | a, [x << 12 | 0x0800 | 20], L, None
    if m == 'mi':
        data.append('        .balign 4\np%s: .long  %s-%d' % (L, L, x * 4 + 8))
        emit('        lea     p%s-100,%s\n        moveq   #%d,%%d%d' % (L, r, x, x)); return 0x30 | a, [x << 12 | 0x0d26, 100, 8], L, None
    if m == 'pc': return 0x3b, [0x0170, None, '%s-.+2' % L], L, None         # (full format, base displacement of a long word, no index)
    emit('        lea     %s%+d,%s' % (L, dict(dec=n, d16=-100).get(m, 0), r))
    return dict(ind=0x10, inc=0x18, dec=0x20, d16=0x28)[m] | a, [100] if m == 'd16' else [], L, (a, dict(inc=n, d16=-100).get(m, 0))
def an(c, note):
    if c: emit('        sub.l   #%s,%%a%d\n        move.l  %%a%d,(%%a6)+' % (c[2], c[0], c[0])); want(c[1], 'An after ' + note)

def raw(v): return (v >> 64 << 80 | v & F64).to_bytes(12, 'big')
def movem():
    global null
    out = R.random() < .5; L = R.choice((R.getrandbits(8), R.getrandbits(8), 1 << R.randrange(8), 255, 0, 0)); down = False
    n = bin(L).count('1'); dyn = R.random() < .4; D = R.randrange(1, 8)
    while D in (6, 7): D = R.randrange(1, 8)
    if out:
        e, x, A, c = long_where(12 * n, None, ('ind', 'dec', 'dec', 'd16', 'absl', 'idx', 'mi'))
        down = (e >> 3 == 4) ^ (R.random() < .1)                       # (10 %: the other list for this mode, F-5)
    else:
        vals = [ext() if R.random() < .7 else R.getrandbits(80) for _ in range(n)]; note = 'FMOVEM in'
        e, x, A, c = long_where(12 * n, b''.join(raw(v) for v in vals), ('ind', 'inc', 'inc', 'd16', 'absl', 'idx', 'mi', 'pc'))
    # the registers as they go: the first one to the lowest address, but for -(An) to the highest
    order = [i for i in range(8) if L >> i & 1][::-1] if down else [7 - i for i in range(8) if L >> i & 1][::-1]
    if down: order = [i for i in range(7, -1, -1) if L >> i & 1]
    else: order = [i for i in range(8) if L >> (7 - i) & 1]
    if dyn: emit('        move.l  #0x%08x,%%d%d' % (R.getrandbits(24) << 8 | L, D))
    if x and x[0] is not None and dyn and x[0] >> 12 == D and e != 0x3b: return                        # (the list's register is the index)
    cmd = (0xe000 if out else 0xc000) | (0 if down else 0x1000) | (0x800 | D << 4 if dyn else L)
    if FAULTS: emit('        clr.l   rdf')
    instr(0xf200 | e, cmd, x, '', ar='r', fault=16)
    if FAULTS and (out or not n) and e != 0x30 | e & 7:                   # no read there before the write, and none for an empty list (the index modes may read a pointer)
        emit('        move.l  rdf,(%a6)+'); want(0, 'FMOVEM out or empty: bus errors on a read')
    if n: null = False
    an(c and (c[0], c[1], A), 'FMOVEM')
    if out:
        mem = order[::-1] if e >> 3 == 4 else order
        for i, q in enumerate(mem):
            for j in range(3): emit('        move.l  %s+%d,(%%a6)+' % (A, 12 * i + 4 * j)); want(int.from_bytes(raw(fp[q])[4 * j:4 * j + 4], 'big'), 'FMOVEM out FP%d word %d' % (q, j))
    else:
        for q, v in zip(order, vals): fp[q] = v
        if R.random() < .3: all_raw('after FMOVEM')
def all_raw(note):
    instr(0xf216, 0xf0ff, [], '', ar='r', fault=0); emit('        lea     96(%a6),%a6')
    for i in range(8):
        for j in range(3): want(int.from_bytes(raw(fp[i])[4 * j:4 * j + 4], 'big'), 'FP%d word %d %s' % (i, j, note))

def control_list():
    """FMOVEM of control registers, FMOVE of FPIAR and An, the empty list"""
    global iarl, null
    l3 = R.choice((3, 5, 6, 7, 7, 0)); names = [q for q, b in (('cr', 4), ('sr', 2), ('iar', 1)) if l3 & b] or ['iar']; n = 4 * len(names)
    if l3 == 0 and R.random() < .5:                                      # FPIAR and An
        a = R.randrange(4); v = R.getrandbits(32); bit = R.choice((0, 0x400))
        emit('        move.l  #0x%08x,%%a%d' % (v, a)); instr(0xf208 | a, 0x8000 | bit, [], '', ar='r'); iarl, cr['iar'] = None, v
        a = R.randrange(4); instr(0xf208 | a, 0xa000 | bit, [], '', ar='r'); emit('        move.l  %%a%d,(%%a6)+' % a); want(v, 'FPIAR through An'); null = False
        return
    new = dict(cr=R.choice((0, 0, 0, 0x2000, 0x1000, 0x7f00)) | R.getrandbits(8) & 0xf0, sr=R.getrandbits(32) & 0x0ffffff8, iar=R.getrandbits(32))
    b = b''.join(new[q].to_bytes(4, 'big') for q in names)
    if R.random() < .3: instr(0xf23c, 0x8000 | l3 << 10, [b[i] << 8 | b[i + 1] for i in range(0, n, 2)], '', ar='r')
    else:
        e, x, A, c = long_where(n, b, ('ind', 'inc', 'dec', 'd16', 'absl', 'idx', 'mi', 'pc'))
        instr(0xf200 | e, 0x8000 | l3 << 10, x, '', ar='r'); an(c and (c[0], c[1], A), 'FMOVEM of control registers')
    for q in names:
        cr[q] = new[q]
        if q == 'iar': iarl = None
    null = False
    l3 = R.choice((3, 5, 6, 7)); names = [q for q, b in (('cr', 4), ('sr', 2), ('iar', 1)) if l3 & b]; n = 4 * len(names)
    e, x, A, c = long_where(n, None, ('ind', 'inc', 'dec', 'd16', 'absl', 'idx', 'mi'))
    instr(0xf200 | e, 0xa000 | l3 << 10, x, '', ar='r'); an(c and (c[0], c[1], A), 'FMOVEM of control registers out')
    for i, q in enumerate(names): emit('        move.l  %s+%d,(%%a6)+' % (A, 4 * i)); want(iar() if q == 'iar' else cr[q], 'FMOVEM out ' + q)

def frames():
    """FSAVE, then FRESTORE of a frame: that one, one that is made up, one that is no state frame"""
    global pend, lcmd, xop, null, lw
    e, x, A, c = long_where(60, None, ('ind', 'dec', 'dec', 'd16', 'absl', 'idx', 'mi')); n = 4 if null else 60; at = A
    if e >> 3 == 4 and null: at = A + '+56'
    instr(0xf300 | e, None, x, '', ar=False, fault=16); an(c and (c[0], c[1] + (56 if null and e >> 3 == 4 else 0), A), 'FSAVE')
    for o in (0,) if null else (0, 4, 40, 44, 48, 56): emit('        move.l  %s+%d,(%%a6)+' % (at, o))
    want_frame(' after FSAVE')
    if not null:
        for o in (8, 36, 52): emit('        move.l  %s+%d,(%%a6)+' % (at, o)); want(0, 'FSAVE, the rest')
    was, pend = pend, False
    if null: return
    k = R.random()
    if k < .35:                                                           # nothing in between: as it was
        emit('        lea     %s,%%a%d' % (at, 2)); instr(0xf35a, None, [], '', ar=False, fault=6); an((2, 60, at), 'FRESTORE'); pend = was
    elif k < .85:                                                         # made up
        p = R.random() < .5; lc, xo, lv = R.getrandbits(16), ext(), R.getrandbits(16)
        f = (0x1f38 << 16 | R.getrandbits(16)).to_bytes(4, 'big') + lv.to_bytes(2, 'big') + lc.to_bytes(2, 'big') + R.getrandbits(32 * 8).to_bytes(32, 'big') + raw(xo) + R.getrandbits(32).to_bytes(4, 'big') \
            + (R.getrandbits(32) & ~(1 << 27) | (not p) << 27).to_bytes(4, 'big')
        e, x, A, c = long_where(60, f, ('ind', 'inc', 'inc', 'd16', 'absl', 'idx', 'mi', 'pc'))
        instr(0xf340 | e, None, x, '', ar=False, fault=6); an(c and (c[0], c[1], A), 'FRESTORE'); pend, lcmd, xop, lw = p, lc, xo, lv
        if R.random() < .6: peek(' after FRESTORE')
    else:
        v = R.choice((0x1f18, 0x1fd4, 0x1fb4, 0x1f39, 0x1e38, 0x0138, 0x3f38, 0xff38)); a = R.randrange(4); l = label()
        data.append('        .balign 4\n%s: .long 0x%08x' % (l, v << 16))
        emit('        lea     %s,%%a%d\n        lea     %sn,%%a5\n%si:' % (l, a, l, l)); words(0xf358 | a); emit('%sn:' % l)
        want(14 * 4, 'format error'); want('@%si+0' % l, 'format error, PC'); emit('        sub.l   #%s,%%a%d\n        move.l  %%a%d,(%%a6)+' % (l, a, a)); want(0, 'An after a format error')
def to_null():
    global pend, null, iarl
    e, x, A, c = long_where(4, bytes([0, R.getrandbits(8), R.getrandbits(8), 1]), ('ind', 'inc', 'inc', 'd16', 'absl', 'idx', 'mi', 'pc'))
    instr(0xf340 | e, None, x, '', ar=False); an(c and (c[0], c[1], A), 'FRESTORE, null')
    fp[:] = [0x7fff << 64 | F64] * 8; cr.update(cr=0, sr=0, iar=0); iarl = None; pend, null = False, True
def null_frame():
    """FRESTORE of a null frame: the state after a reset"""
    to_null()
    k = R.random()
    if k < .5: frames()
    else: all_raw('after a null frame'); null = False; status('after a null frame')
    for q in range(8):
        if R.random() < .7:
            b = operand('X'); e, x, t, c, _ = where(12, b); arith(0, b, 'X', 0x12, e, x, t, False, q); chk(c)

def store(f, s):
    """FMOVE to memory or a data register"""
    z = SIZE[f]; k = None; spec = 'LSXPWDB'.index(f) << 10
    e, x, t, c, where_ = where(z, b'', out=True)
    if f == 'P':                                                   # (a k-factor for which the power of ten is exact, if there is one)
        kind, _, m, e2 = M.unpack(fp[s]); t10 = int((e2 + m.bit_length() - 1) * 0.30103 // 1) if kind == M.NUM else 0
        ks = [q for q in range(-64, 64) if kind != M.NUM or all(abs(min(17, max(1, q if q > 0 else u + 1 - q)) - 1 - u) < 27 for u in (t10 - 1, t10, t10 + 1))]
        if not ks: f = 'X'; spec = 2 << 10
        else:
            k = R.choice([q for q in ks if q in (17, 16, 5, 0, -3)] or ks) if R.random() < .6 else R.choice(ks); spec |= k & 127
            if R.random() < .4:
                D = R.choice((4, 5)); emit('        move.l  #0x%08x,%%d%d' % (R.getrandbits(25) << 7 | k & 127, D)); spec = 7 << 10 | D << 4
    b, done = stored(f, s, e, where_, k)
    if FAULTS: emit('        clr.l   rdf')
    if e < 8: emit('        move.l  #0x5a5a5a5a,%' + where_)
    instr(0xf200 | e, 0x6000 | spec | s << 7, x, t, done=done); chk(c)
    if FAULTS and not (len(x) == 3 and x[0] & 0xfff == 0x0d26):          # no read there before the write
        emit('        move.l  rdf,(%a6)+'); want(0, 'bus errors on a read')
    if e < 8: emit('        move.l  %%%s,(%%a6)+' % where_); want(0x5a5a5a5a >> 8 * z << 8 * z | int.from_bytes(b, 'big'), 'FMOVE.%s FP%d to Dn' % (f, s))
    for i in range((z + 3) // 4 if e > 7 else 0):                     # (the bytes after it stay 0)
        emit('        move.l  %s+%d,(%%a6)+' % (where_, 4 * i)); want(int.from_bytes((b + bytes(3))[4 * i:4 * i + 4], 'big'), 'FMOVE.%s FP%d to EA $%02X word %d' % (f, s, e, i))
    status('after FMOVE out')
def immediate_x(e, m):
    b = e.to_bytes(2, 'big') + bytes(2) + m.to_bytes(8, 'big'); d = R.randrange(8)
    arith(0, b, 'X', 0x12, 0x3c, [b[i] << 8 | b[i + 1] for i in range(0, 12, 2)], '', False, d); return d
def rare():
    """what chance alone seldom gives: an exception that is forgotten, several at once, an overflow that is exact, a store out of range"""
    k = R.randrange(6)
    if k == 4:                                                          # the exception meets a conditional (since F-28 a move to FPCR reports it too)
        due_now(); conditional()
    elif k == 5:
        # a conditional straight behind the instruction that makes its condition codes: nothing between them (the core's last word
        # goes a clock before the FPU is free, and the conditional's first word waits for FPSR)
        if R.random() < .7: immediate('cr', R.choice((0, 0, 0x40, 0x80, 0x30)))
        for _ in range(3): tight()
    elif k == 0:
        due_now(); immediate('cr', 0); instr(0xf280, None, [0], '', done=lambda l: globals().update(lcmd=0)); immediate('cr', 0x7f00); conditional()
    elif k == 1:
        due_now(); immediate('sr', R.getrandbits(7) << 8 | R.getrandbits(4) << 24); arith(0, fp[1], 'X', 1, 0, [], '', False, 2)
    elif k == 2:
        immediate('cr', R.choice((0x0200, 0x1200))); d = immediate_x(R.choice((0x7ffe, 0xfffe)), 1 << 63 | R.choice((0, 1 << 62))); arith(0x22, fp[d], 'X', d, 0, [], '', False, d)
    else:
        immediate('cr', R.choice((0x1800, 0x1000, 0x0800, 0x7f00)) | R.choice((0, 0x10, 0x20, 0x30)))
        d = immediate_x(R.choice((0, 0x8000)) | R.choice((R.randrange(0x3c01 - 60, 0x3c20), R.randrange(0x3f81 - 30, 0x3f90), R.randrange(0x407d, 0x4100), R.randrange(0x43fd, 0x4500))), 1 << 63 | R.getrandbits(63))
        store(R.choice('SD'), d)
    status('after a rare case')

def remainder():
    """FMOD or FREM that takes up to 32,800 clocks: with interrupts it is abandoned and runs again, and An must be as if it had run once"""
    hi = R.choice((0x7ffe, R.randrange(0x5000, 0x7fff), R.randrange(0x4200, 0x4800))); d = immediate_x(hi | R.choice((0, 0x8000)), 1 << 63 | R.getrandbits(63))
    op = R.choice((0x21, 0x25)); lo = max(0, hi - R.choice((300, 2000, 5000, 32766))); b = lo.to_bytes(2, 'big') + bytes(2) + (1 << 63 | R.getrandbits(63)).to_bytes(8, 'big')
    if R.random() < .25:
        s = (d + 1) % 8; arith(0, b, 'X', 0x12, 0x3c, [b[i] << 8 | b[i + 1] for i in range(0, 12, 2)], '', False, s); arith(op, fp[s], 'X', s, 0, [], '', False, d)
    else:
        f = R.choice('XXXP'); b = operand('P') if f == 'P' else b; e, x, t, c, _ = where(12, b); arith(op, b, f, 0x10 | 'LSXPWDB'.index(f), e, x, t, R.random() < .3, d); chk(c)
    show(d, 'after a long remainder'); status('after a long remainder')

for i in range(8):
    b = operand('X')
    e, x, t, c, _ = where(12, b)
    arith(0, b, 'X', 0x12, e, x, t, False, i); chk(c)
for n in range(N):
    k = R.random() if n % 4 else 2; d, s = R.randrange(8), R.randrange(8); op = R.choice(OPS)
    if k < .42:                                           # register to register, often a run of them
        for _ in range(R.choice((1, 1, 2, 4))):
            ea = R.choice((0x18, 0x23, 0x2a, 0x31, 0x39, 0x3c)) if R.random() < .1 else 0     # the field means nothing here
            arith(op, fp[s], 'X', s, ea, [], '', False, d)
            s, d, op = d, R.randrange(8), R.choice(OPS)
            if R.random() < .1: movecr(s)
        note = 'after op $%02X' % op
        if R.random() < .5: show(s, note)
        status(note)
    elif k < .78:                                                                  # from memory, a data register, an immediate
        f = R.choice('LSXWDBXDP'); b = operand(f)
        e, x, t, c, _ = where(SIZE[f], b)
        arith(op, b, f, 0x10 | 'LSXPWDB'.index(f), e, x, t, R.random() < .3, d); chk(c)
        note = 'after op $%02X.%s EA $%02X' % (op, f, e)
        show(d, note); status(note)
    elif k < .85:                                                                  # FMOVE to memory or a data register
        store(R.choice('XXLSWDBSDPP'), s)
    elif k < .93:                                                                  # a control register in
        w = R.choice(('cr', 'cr', 'cr', 'sr', 'iar')); v = R.getrandbits(32)
        if w == 'cr': v = R.choice((0, 0, 0x40, 0x80)) | R.choice((0, 0x10, 0x20, 0x30)) | (R.choice((0x4000, 0x2000, 0x1000, 0x0800, 0x0400, 0x0200, 0x1800, 0x7f00, 0x8000, 0xff00)) if R.random() < .5 else 0) | R.getrandbits(16) << 16
        e, x, t, c, _ = where(4, v.to_bytes(4, 'big'))
        bit = dict(cr=0x1000, sr=0x0800, iar=0x0400)[w]
        instr(0xf200 | e, 0x8000 | bit, x, t, ar='r'); chk(c); null = False
        cr[w] = v & dict(cr=0xfff0, sr=0x0ffffff8, iar=0xffffffff)[w]
        if w == 'iar': iarl = None
        e, x, t, c, p = where(4, b'', out=True)                                     # and out again
        instr(0xf200 | e, 0xa000 | bit, x, t, ar='r'); chk(c)
        emit('        move.l  %s,(%%a6)+' % ('%' + p if e < 8 else p)); want(iar() if w == 'iar' else cr[w], w + ' out to EA $%02X' % e)
    elif k < .97 and KIND != 'user':                                               # not built (yet), or never: line F
        if R.random() < .4: due_now()
        elif R.random() < .3: to_null()                                             # (does the word that takes line F end the reset state?  F-30)
        a = R.randrange(4); l = label()
        ind, inc, dec = 0x10 | a, 0x18 | a, 0x20 | a
        op, cmd = R.choice(((0x140 | dec, None), (0x100 | inc, None), (inc, 0xf0ff), (dec, 0xd0ff), (ind, 0x2032), (0, 0x0042), (d, 0x6800), (d, 0x7480))) if R.random() < .4 else R.choice((
            *((ea, c) for c in (0x4c40 | d << 7, 0x404e, 0x4050, 0x2000) for ea in (ind, inc, dec)),        # (formats, operations, class 1)
            (0, 0x0042), (0, 0x0442), (0, 0x5c40 | d << 7), (0x1a, 0x5c7f | d << 7), (d, 0x5c40 | R.getrandbits(6)), *((d, c) for c in (0x6800, 0x7480, 0x4822, 0x4c00, 0x6c11, 0x7c10, 0x5400, 0x9800, 0xb800, 0xbc00, 0xd0ff, 0xf0ff)),   # Dn
            *((8 | a, c) for c in (0x4400, 0x4022, 0x6400, 0x9000, 0x8800, 0xb000, 0xa800, 0x9c00, 0xac00, 0xd080, 0xf080)),          # An
            (dec, 0xd0ff), (inc, 0xf0ff), (0x3a, 0x6400), (0x3b, 0xb000), (0x3a, 0xf0ff), (0x3c, 0xd0ff), (0x3c, 0x6400), (0x3c, 0xa400), (0x3d, 0x4400),
            (0x7d, 5), (0x7f, 0), *((0x100 | ea, None) for ea in (d, 8 | a, inc, 0x3a, 0x3b, 0x3c)),                                                # FScc, FSAVE
            *((0x140 | ea, None) for ea in (d, 8 | a, dec, 0x3c)), (0x180 | R.getrandbits(6), None), (0x1c0 | R.getrandbits(6), None)))    # FRESTORE, types 6 and 7
        emit('        lea     %sn,%%a5\n        lea     logtrap,%%a%d\n%s:' % (l, a, l)); words(0xf200 | op, *([] if cmd is None else [cmd])); emit('%sn:' % l)
        wrote(op, cmd)
        if op < 0x40 and due(): trapped(vector(happened()), l)             # (every instruction of the general type reports: F-28)
        # (F-6: a command that exists, FMOVE from or to an EA, with a mode that does not: FPIAR is its address when line F is taken)
        if op < 0x40 and enabled() & 0x7f and (cmd >> 13 == 3 or cmd >> 13 == 2 and not cmd & 0x40): globals().update(iarl=l); cr['iar'] = 0
        emit('        sub.l   #logtrap,%%a%d\n        move.l  %%a%d,(%%a6)+\n        sub.l   #%s,%%d7\n        move.l  %%d7,(%%a6)+\n        move.l  %%d6,(%%a6)+' % (a, a, l))
        want(0, 'An after the trap of $%04X $%04X' % (0xf200 | op, cmd or 0)); want(0, 'stacked PC'); want(0x2c, 'format word')
        peek(' after line F')
        status('after a trap')
    elif k < .98 and not pend and not enabled() and KIND not in ('user', 'trace'):                                                                  # traced: an instruction that runs, and one that traps
        for cmd, cnt in ((s << 10 | d << 7, 2), (0x2000, 1)):
            l = label(); emit('        lea     %sn,%%a5\n        move.w  #0x%X,%%sr' % (l, SR | 0x8000)); arith(0, fp[s], 'X', s, 0, [], '', False, d) if cnt == 2 else instr(0xf200, cmd, [], '', ar=False)
            emit('%sn:    move.w  #0x%X,%%sr\n        move.l  traces,(%%a6)+\n        clr.l   traces' % (l, SR)); want(cnt + FAULTS, 'trace exceptions')      # (the arming of the bus error is traced too)
            if cnt == 2:
                pass
        show(d, 'after a traced FMOVE')
        # A traced FMOVE to memory with every exception enabled: if it takes its own, the FP handler runs first and untraced, and the
        # trace exception comes once, after the handler's RTE (F-34).  Two trace exceptions either way: this one and the move to SR's.
        immediate('cr', 0x7f00 | cr['cr'] & 0xf0)
        emit('        move.w  #0x%X,%%sr' % (SR | 0x8000)); traced_store(s)
        emit('        move.w  #0x%X,%%sr\n        move.l  traces,(%%a6)+\n        clr.l   traces' % SR); want(2, 'trace exceptions around a store')
        immediate('cr', 0)
    elif k == 2:
        k = R.random()
        if IRQ and n % 20 == 0: remainder()
        elif k < .04: odd()
        elif k < .12: rare()
        elif k < .3: tight() if R.random() < .4 else conditional()
        elif k < .4: conditions()
        elif k < .65: movem()
        elif k < .78: control_list()
        elif KIND == 'user': control_list()                                         # (FSAVE and FRESTORE are privileged)
        elif k < .97: frames()
        else: null_frame()
    else:                                                                            # the core's own multiplier, divider, shifter
        a, b = R.getrandbits(32), R.getrandbits(R.choice((8, 16, 31))) | 1
        emit('        move.l  #%d,%%d4\n        move.l  #%d,%%d5\n        divul.l %%d5,%%d3:%%d4\n        move.l  %%d4,(%%a6)+\n        move.l  %%d3,(%%a6)+\n        mulu.l  %%d5,%%d4\n        lsl.l   #3,%%d4\n        move.l  %%d4,(%%a6)+' % (a, b))
        want(a // b, 'quotient'); want(a % b, 'remainder'); want((a // b * b & 0xffffffff) << 3, 'product')
for i in range(3):                                                                  # every predicate, with three of the 16 condition codes (which: by the seed)
    immediate('cr', 0); immediate('sr', (3 * int(sys.argv[2]) + i) % 16 << 24)
    for p in range(32):
        instr(0xf240, p, [], '', done=lambda l: globals().update(lcmd=p)); true, bsun = M.predicate(p, cr['sr'] >> 24 & 15)
        if bsun: cr['sr'] |= 0x8080
        emit('        move.b  %d0,(%a6)+'); emit('        clr.b   (%a6)+\n        clr.w   (%a6)+'); want(0xff000000 if true else 0, 'FScc $%02X, cc $%X' % (p, cr['sr'] >> 24 & 15))
    status('after the predicates')
for i in range(8): show(i, 'at the end')
status('at the end')

start = end = handlers = ''
if IRQ:
    start = """        move.l  #tirq,25*4(%%a0)
        move.l  #tsup,32*4(%%a0)
        clr.l   nirq
        clr.l   ntrc
%s        lea     0x0802C000,%%a0
        move.l  %%a0,%%usp
        move.w  #0x%X,%%sr
        move.b  #1,0x08000310                   | the bench raises level 1 at random from here on""" % ('        move.l  #ttrc,9*4(%a0)\n' if KIND == 'trace' else '', SR)
    end = """        clr.b   0x08000310
%s        move.w  #0x2700,%%sr
        clr.b   0x08000300
        moveq   #0,%%d0
        tst.l   nirq
        sne     %%d0
        tst.l   ntrc
        sne     %%d1
        lsl.w   #8,%%d1
        or.w    %%d1,%%d0
        and.l   #0x%X,%%d0
        move.l  %%d0,(%%a6)+""" % ('        trap    #0\n' if KIND == 'user' else '', 0xffff if KIND == 'trace' else 0xff)
    want(0xffff if KIND == 'trace' else 0xff, 'interrupts (and traces) were taken')
    uses = """        fsave   -(%sp)
        tst.b   (%sp)
        beq.s   1f
        fmovem.x %fp0-%fp7,-(%sp)
        fmovem.l %fpcr/%fpsr/%fpiar,-(%sp)
        fmove.l #0,%fpcr
        fmove.b #9,%fp2
        fdiv.b  #3,%fp2
        fmovem.l (%sp)+,%fpcr/%fpsr/%fpiar
        fmovem.x (%sp)+,%fp0-%fp7
1:      frestore (%sp)+
"""
    handlers = 'tsup:   bset    #5,(%sp)\n        rte\ntirq:   clr.b   0x08000300\n' + uses + '        addq.l  #1,nirq\n        rte\nttrc:\n' + uses + '        addq.l  #1,ntrc\n        rte\n'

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
        move.l  #todd,3*4(%%a0)
        move.l  #ftrap,7*4(%%a0)
        move.l  #fform,14*4(%%a0)
        move.l  #fpx,48*4(%%a0)
        move.l  #fpx,49*4(%%a0)
        move.l  #fpx,50*4(%%a0)
        move.l  #fpx,51*4(%%a0)
        move.l  #fpx,52*4(%%a0)
        move.l  #fpx,53*4(%%a0)
        move.l  #fpx,54*4(%%a0)
        clr.l   traces
        clr.l   traps
%s
%s
        clr.b   0x08000304
%s
        move.l  %%a6,%%d0
        sub.l   #0x08020000,%%d0
        movem.l (%%sp)+,%%d2-%%d7/%%a2-%%a6
        rts
trapf:  move.l  2(%%sp),%%d7
        moveq   #0,%%d6
        move.w  6(%%sp),%%d6
        move.l  %%a5,2(%%sp)
        rte
ftrap:  addq.l  #1,traps
        clr.w   (%%a6)+
        move.w  6(%%sp),(%%a6)+
        move.l  2(%%sp),(%%a6)+
        move.l  8(%%sp),(%%a6)+
        rte
fform:  clr.w   (%%a6)+
        move.w  6(%%sp),(%%a6)+
        move.l  2(%%sp),(%%a6)+
        move.l  %%a5,2(%%sp)
        rte
| vectors 48 to 54: log the frame, FPSR, FPIAR and the state frame; nothing is pending afterwards
fpx:    move.l  %%d0,-(%%sp)
        clr.w   (%%a6)+
        move.w  10(%%sp),(%%a6)+
        move.l  6(%%sp),(%%a6)+
        btst    #7,10(%%sp)
        beq.s   1f
        move.l  12(%%sp),(%%a6)+
        move.l  16(%%sp),(%%a6)+
        move.l  20(%%sp),(%%a6)+
1:      .short  0xf327                          | fsave -(sp): first, because every other FP instruction would report again (F-28)
        .short  0xf21e,0xa800                   | FPSR
        .short  0xf21e,0xa400                   | FPIAR
        move.l  (%%sp),(%%a6)+
        move.l  4(%%sp),(%%a6)+
        move.l  40(%%sp),(%%a6)+
        move.l  44(%%sp),(%%a6)+
        move.l  48(%%sp),(%%a6)+
        move.l  56(%%sp),(%%a6)+
        bset    #3,56(%%sp)
        .short  0xf35f                          | frestore (sp)+
        cmp.b   #0xc0,11(%%sp)
        bne.s   2f
        .short  0xf200,0xa800                   | BSUN: no NAN any more
        bclr    #24,%%d0
        .short  0xf200,0x8800
2:      move.l  (%%sp)+,%%d0
        rte
trace:  addq.l  #1,traces
        rte
tbus:   addq.l  #1,0x08009000
        btst    #6,11(%%sp)
        beq.s   1f
        addq.l  #1,rdf
1:      rte
todd:   moveq   #0,%%d0
        move.w  6(%%sp),%%d0
        move.l  %%d0,(%%a6)+
        move.l  2(%%sp),(%%a6)+
        addq.l  #1,odds
        lea     92(%%sp),%%sp
        clr.w   -(%%sp)
        move.l  %%a5,-(%%sp)
        move.w  #0x%X,-(%%sp)
        rte
%s        .balign 4
logtrap: .long  0
savesp: .long   0
traces: .long   0
traps:  .long   0
odds:   .long   0
rdf:    .long   0
nirq:   .long   0
ntrc:   .long   0
        %s
        .balign 4
%s
""" % (' '.join(sys.argv[1:3]), start, '\n'.join(code), end, SR, handlers, '.section .data' if not FAULTS else '.section .fault,"aw"', '\n'.join(data))
open(OUT + '.s', 'w').write(src)
open(OUT + '.exp', 'w').write('\n'.join(exp) + '\n')
