#!/usr/bin/env python3
"""Writes probes.s: the table of the 68882 probe, each with the result our specification expects.

Session A10, part 2.  The expected values come from ../fpu_model.py (made from docs/FPU_SPEC.md alone), so
a difference on the real chip is a difference from the specification.  Needs mpmath for the transcendentals
(see ../method_model.py for how to install it outside the repository).  probes.s is checked in; run this only
after a change here or in the model:  python mkprobes.py
"""
import os, random, sys
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, '..'))
import fpu_model as M

FP0, FP1, MEM, FPSR, D0, IAR, VEC, EXCOP, LINEF = 1, 2, 4, 8, 16, 32, 64, 128, 256
EXACT, NEAR, INFO = 0, 1, 2
FMT = dict(L=0, S=1, X=2, P=3, W=4, D=5, B=6)
NAME = {0: 'FMOVE', 1: 'FINT', 2: 'FSINH', 3: 'FINTRZ', 4: 'FSQRT', 6: 'FLOGNP1', 8: 'FETOXM1', 9: 'FTANH', 0xa: 'FATAN',
        0xc: 'FASIN', 0xd: 'FATANH', 0xe: 'FSIN', 0xf: 'FTAN', 0x10: 'FETOX', 0x11: 'FTWOTOX', 0x12: 'FTENTOX',
        0x14: 'FLOGN', 0x15: 'FLOG10', 0x16: 'FLOG2', 0x18: 'FABS', 0x19: 'FCOSH', 0x1a: 'FNEG', 0x1c: 'FACOS',
        0x1d: 'FCOS', 0x1e: 'FGETEXP', 0x1f: 'FGETMAN', 0x20: 'FDIV', 0x21: 'FMOD', 0x22: 'FADD', 0x23: 'FMUL',
        0x24: 'FSGLDIV', 0x25: 'FREM', 0x26: 'FSCALE', 0x27: 'FSGLMUL', 0x28: 'FSUB', 0x31: 'FSINCOS', 0x38: 'FCMP', 0x3a: 'FTST'}
CODE = {v: k for k, v in NAME.items()}
TRANSC = {2, 6, 8, 9, 0xa, 0xc, 0xd, 0xe, 0xf, 0x10, 0x11, 0x12, 0x14, 0x15, 0x16, 0x19, 0x1c, 0x1d, 0x31}

def x(se, hi, lo=0): return se << 64 | hi << 32 | lo
def num(n, d=1, e=0):
    """n/d * 2^e as an extended number, cut to 64 bits."""
    s, n = (0x8000, -n) if n < 0 else (0, n)
    k = 130 + d.bit_length()
    m = (n << k) // d
    sh = m.bit_length() - 64
    return (s | (0x3fff + 63 + sh - k + e)) << 64 | (m >> sh if sh >= 0 else m << -sh)
ONE, ZERO, INF = num(1), 0, x(0x7fff, 0)
NEG = 1 << 79
QNAN = x(0x7fff, 0xc1234567, 0x89abcdef)
SNAN = x(0x7fff, 0x81234567, 0x89abcdef)
RN, RZ, RM, RP = 0, 0x10, 0x20, 0x30
PX, PS, PD = 0, 0x40, 0x80

def longs(v): return [v >> 64 << 16 & 0xffffffff, v >> 32 & 0xffffffff, v & 0xffffffff]
def mem6(b): b = bytes(b) + bytes(24 - len(b)); return [int.from_bytes(b[i:i + 4], 'big') for i in range(0, 24, 4)]

probes, stubs = [], {}
def stub(ws):
    """The same instruction words share one stub."""
    ws = tuple(ws)
    return stubs.setdefault(ws, 'i%03d' % len(stubs))

count = {}
def add(group, dec, text, ws, show, kind=EXACT, sup=0, fpcr=0, fpsr=0, fp0=ZERO, fp1=ZERO, mem=b'', d0=0,
        efp0=None, efp1=None, emem=None, ed0=None, efpsr=None, eiar=None, vec=0, excop=0, at=0):
    assert sup or not fpcr & 0xff00, text
    count[group] = count.get(group, 0) + 1
    if eiar is None: eiar = 1 if fpcr & 0x7f00 else 0
    probes.append(dict(
        name='%s%03d %s %s' % (group, count[group], dec, text), ws=ws, stub=stub(ws), show=show, kind=kind, sup=sup,
        i=[fpcr, fpsr, 0] + longs(fp0) + longs(fp1) + [0] * 3 + mem6(mem) + [d0],
        e=[fpcr, fpsr if efpsr is None else efpsr, eiar] + longs(fp0 if efp0 is None else efp0)
          + longs(fp1 if efp1 is None else efp1) + [0] * 3 + mem6(mem if emem is None else emem) + [d0 if ed0 is None else ed0],
        vec=vec, excop=longs(excop), at=at))

def vector(exc, fpcr):
    on = exc & fpcr >> 8
    for bit, v in ((0x80, 0xc0), (0x40, 0xd8), (0x20, 0xd0), (0x10, 0xd4), (8, 0xcc), (4, 0xc8), (3, 0xc4)):
        if on & bit: return v
    return 0

def tx(v):
    if isinstance(v, bytes): return v.hex().upper()
    return '%04X.%016X' % (v >> 64, v & (1 << 64) - 1)

def model(code, dst, src, fpcr, fmt):
    if code in TRANSC:
        s = src if isinstance(src, int) else M.op(0, 0, src, 0, fmt).val
        return M.transc(code, s, fpcr)
    return [M.op(code, dst, src, fpcr, fmt)]

def op(group, dec, code, src, dst=ZERO, fpcr=0, fmt='X', kind=None, fpsr=0, show=FP0 | FPSR, sup=0, real=None, note=''):
    """An arithmetic instruction, FP1 (or memory) to FP0.  `real`: the extension code to run, if not `code`."""
    if isinstance(code, str): code = CODE[code]
    r = model(code, dst, src, fpcr, fmt)
    run = code if real is None else real
    if isinstance(src, bytes):
        ws, m, fp1 = [0xf210, 0x4000 | FMT[fmt] << 10 | run], src, ZERO
    else:
        ws, m, fp1 = [0xf200, 0x0400 | run], b'', src
    if code == 0x31: show |= FP1
    if kind is None: kind = NEAR if code in TRANSC else EXACT
    psr = M.fpsr_after(fpsr, r[0])
    vec, exc = 0, 0
    if sup:
        vec = vector(r[0].exc, fpcr)
        show |= VEC | IAR
        if vec and vec != 0xc4 and code not in TRANSC:
            exc = M.exceptional_operand(code, dst, src, fpcr, fmt)
            if exc is not None: show |= EXCOP
            else: exc = 0
    text = '%s%s %s' % (NAME[code] if real is None else 'code $%02X as' % real, '.' + fmt if m else '', tx(src))
    if code in (0x20, 0x21, 0x22, 0x23, 0x24, 0x25, 0x26, 0x27, 0x28, 0x38) or real is not None: text += ' to ' + tx(dst)
    if real is not None: text = text.replace(' as', ' as ' + NAME[code])
    if fpcr: text += ' FPCR=%04X' % fpcr
    add(group, dec, text + note, ws, show, kind, sup, fpcr, fpsr, fp0=dst, fp1=fp1, mem=m,
        efp0=r[0].val, efp1=r[1].val if code == 0x31 else None, efpsr=psr, vec=vec, excop=exc)

def store(group, dec, fmt, v, fpcr=0, k=None, kind=EXACT, sup=0, dyn=False, dn=False, note=''):
    b, exc = M.store(fmt, v, fpcr, k)
    r = M.R(None, None, exc, None)
    ext = 0x6000 | FMT[fmt] << 10 | 1 << 7
    if k is not None: ext |= 0x1000 if dyn else k & 0x7f
    text = 'FMOVE.%s to %s of %s' % (fmt, 'D0' if dn else 'memory', tx(v))
    if k is not None: text += ' k=%d%s' % (k, ' (in D0)' if dyn else '')
    if fpcr: text += ' FPCR=%04X' % fpcr
    vec = vector(exc, fpcr) if sup else 0
    if vec: vec |= 0x9000                                            # its own exception: frame $9
    kw = dict(fp1=v, fpcr=fpcr, efpsr=M.fpsr_after(0, r), vec=vec)
    show = FPSR | (VEC | IAR if sup else 0)
    if dn:
        old = 0xa5a5a5a5; n = len(b)
        new = int.from_bytes(old.to_bytes(4, 'big')[:4 - n] + b, 'big')
        add(group, dec, text + note, [0xf200, ext], show | D0, kind, sup, d0=old, ed0=new, **kw)
    else:
        add(group, dec, text + note, [0xf210, ext], show | MEM, kind, sup, mem=b'\xa5' * 12,
            emem=b + b'\xa5' * (12 - len(b)), d0=(k & 0x7f | 0xa5a5a500) if dyn else 0, **kw)

# ---- F0: the case group A uses (it must be the first) -----------------------------------------------------------
op('F', 'F-14', 'FSUB', INF, INF, 0x2000, sup=1, fpsr=0x0f000000, note=' (cc preset)')

# ---- B: what the redundant extension codes do (F-4) ------------------------------------------------------------
ALIAS = {5: 4, 7: 6, 0xb: 0xa, 0x13: 0x12, 0x17: 0x16, 0x1b: 0x1a, **{c: 0x28 for c in range(0x29, 0x30)},
         0x39: 0x38, 0x3b: 0x3a, 0x3c: 0x38, 0x3d: 0x38, 0x3e: 0x3a, 0x3f: 0x3a}
for c in sorted(ALIAS):
    for s, d in ((num(5, 8), num(21, 4)), (num(-9, 4), num(7, 16))):
        op('B', 'F-4', ALIAS[c], s, d, real=c, kind=INFO, sup=1)

# ---- C: FMOVECR, every offset (F-24) ----------------------------------------------------------------------------
LISTED = [0, *range(0xb, 0x10), *range(0x30, 0x40)]
def movecr(o, fpcr, kind):
    r = M.movecr(o, fpcr)
    add('C', 'F-24', 'FMOVECR #$%02X%s' % (o, ' FPCR=%04X' % fpcr if fpcr else ''), [0xf200, 0x5c00 | o], FP0 | FPSR, kind,
        fpcr=fpcr, efp0=r.val, efpsr=M.fpsr_after(0, r))
for o in range(128): movecr(o, 0, EXACT if o in LISTED else INFO)
for o in LISTED:
    for pc in (RZ, RP, PD | RN, PS | RP): movecr(o, pc, EXACT)

# ---- D: the provisional decisions on exact operations --------------------------------------------------------------
add('D', 'F-9', 'FMOVE of ones to FPSR and back', [0xf200, 0x8800, 0xf200, 0xa800], D0, d0=0xffffffff, ed0=0x0ffffff8)
add('D', 'F-9', 'FMOVE of ones to FPCR and back', [0xf200, 0x9000, 0xf200, 0xb000, 0xf23c, 0x9000, 0, 0], D0, sup=1,
    d0=0xffffffff, ed0=0xfff0)
big, third = num(1, 3, 20), num(1, 3)
for pc in (0xc0, 0xd0, PD): op('D', 'F-9', 'FDIV', num(3), ONE, pc)
add('D', 'F-11', 'FSEQ D0, exception byte preset', [0xf240, 0x0001], D0 | FPSR, fpsr=0x0400ff00, d0=0xa5a5a5a5, ed0=0xa5a5a5ff)
add('D', 'F-11', 'FSGT D0 with a NaN: BSUN', [0xf240, 0x0012], D0 | FPSR, fpsr=0x01000000, d0=0xa5a5a5a5, ed0=0xa5a5a500, efpsr=0x01008080)
add('D', 'F-5', 'FMOVE of control register list 000 to D0', [0xf200, 0xa000], D0 | VEC, INFO, 1, d0=0xa5a5a5a5, ed0=0)
add('D', 'F-5', 'FMOVEM list $02, mode 00, to (A0)', [0xf210, 0xe002], MEM | VEC, INFO, 1, fp0=num(3), fp1=num(5),
    mem=b'\xa5' * 12, emem=b''.join(w.to_bytes(4, 'big') for w in longs(num(5))))
add('D', 'F-5', 'FMOVEM with an empty list to (A0)', [0xf210, 0xf000], MEM | VEC, EXACT, 1, mem=b'\xa5' * 12)
# NaNs (F-12)
op('D', 'F-12', 'FDIV', ZERO, ZERO); op('D', 'F-12', 'FDIV', NEG, ZERO); op('D', 'F-12', 'FSUB', INF, INF)
op('D', 'F-12', 'FMUL', INF, NEG); op('D', 'F-12', 'FSQRT', num(-2))
for pc in (0, PS, PD):
    op('D', 'F-12', 'FMOVE', QNAN | NEG, 0, pc); op('D', 'F-12', 'FADD', SNAN | NEG, ONE, pc)
op('D', 'F-12', 'FADD', QNAN, x(0xffff, 0xc7777777, 0x11111111)); op('D', 'F-12', 'FADD', SNAN, x(0xffff, 0xc7777777, 0x11111111))
op('D', 'F-12', 'FADD', x(0xffff, 0xc7777777, 0x11111111), SNAN); op('D', 'F-12', 'FNEG', QNAN); op('D', 'F-12', 'FABS', QNAN | NEG)
op('D', 'F-12', 'FMOVE', x(0x7fff, 0x41234567, 1)); op('D', 'F-12', 'FMOVE', x(0x7fff, 0x01234567, 1))
op('D', 'F-12', 'FMOVE', bytes.fromhex('ffd23456'), fmt='S'); op('D', 'F-12', 'FMOVE', bytes.fromhex('7f923456'), fmt='S')
op('D', 'F-12', 'FMOVE', bytes.fromhex('fffa3456789abcde'), fmt='D')
for v in (x(0x7fff, 0x80000000), x(0xffff, 0x80000000)):
    op('D', 'F-12', 'FMOVE', v); op('D', 'F-12', 'FADD', v, ONE); op('D', 'F-12', 'FNEG', v)
op('D', 'F-12', 'FMOVE', bytes.fromhex('ff800000'), fmt='S'); op('D', 'F-12', 'FDIV', ZERO, ONE)
for v in (x(0x4123, 0), x(0xc123, 0)): op('D', 'F-12', 'FMOVE', v); op('D', 'F-12', 'FADD', v, v)
# the quotient byte (F-13)
for c in ('FMOD', 'FREM'):
    for s, d in ((ZERO, ONE), (ONE, INF), (QNAN, ONE), (ONE, SNAN), (num(-3), ZERO), (INF, num(-5)), (num(3), num(-200)),
                 (num(3), num(1000)), (num(2), num(-4)), (num(7), num(1, 1, 200)), (num(2), num(5)), (num(2), num(7))):
        op('D', 'F-13', c, s, d, fpsr=0x005a0000)
# every result follows precision and range (F-15)
tiny, huge = num(5, 3, -200), num(-5, 3, 200)
for pc in (PS | RN, PS | RP, PD | RN):
    for c in ('FMOVE', 'FABS', 'FNEG', 'FINT', 'FINTRZ', 'FSQRT', 'FGETMAN'):
        op('D', 'F-15', c, huge if c != 'FSQRT' else num(5, 3, 400), 0, pc)
        if c in ('FMOVE', 'FABS', 'FNEG', 'FSQRT', 'FGETMAN'): op('D', 'F-15', c, tiny if c != 'FSQRT' else num(5, 3, -400), 0, pc)
    op('D', 'F-15', 'FMOD', huge, num(7, 3, 190), pc); op('D', 'F-15', 'FREM', num(1, 3, -140), num(5, 7, -139), pc)
    op('D', 'F-15', 'FSCALE', num(3), third, pc); op('D', 'F-15', 'FSCALE', num(-300), third, pc)
op('D', 'F-15', 'FMOVE', num(1, 1, -127), 0, PS); op('D', 'F-15', 'FMOVE', num(0xffffff8, 0x10000000, -125), 0, PS)
op('D', 'F-15', 'FMOVE', num(0xffffffff, 0x100000000, -126), 0, PS)
# the bottom of the extended range (F-16)
den, den1 = x(0, 0x12345678, 0x9abcdef0), x(0, 0x80000001)
for v in (den, den1, x(0, 0, 1), x(0x8001, 0x40000000)):
    for c in ('FMOVE', 'FGETEXP', 'FGETMAN', 'FSQRT', 'FNEG'): op('D', 'F-16', c, v)
    op('D', 'F-16', 'FMUL', num(1, 2), v); op('D', 'F-16', 'FADD', v, v)
    op('D', 'F-16', 'FMUL', num(3, 4), v); op('D', 'F-16', 'FMUL', num(3, 4), v, RP)
for v in (x(0, 0x40000000), den1, x(1, 0x80000000), x(0x3f80, 0x80000000)): store('D', 'F-16', 'X', v)
store('D', 'F-16', 'S', num(1, 1, -130)); store('D', 'F-16', 'D', num(1, 1, -1030)); store('D', 'F-16', 'S', num(1, 3, -130))
op('D', 'F-16', 'FMUL', x(1, 0x80000000), x(0x3ffe, 0xffffffff, 0xffffffff))
# FSGLMUL, FSGLDIV (F-17)
a, b = x(0x3fff, 0x80000180, 0x1), x(0x4000, 0xffffffff, 0xffffffff)
for c in ('FSGLMUL', 'FSGLDIV'):
    for pc in (0, RP, RM, PD, PS):
        op('D', 'F-17', c, a, b, pc); op('D', 'F-17', c, b, a, pc)
    op('D', 'F-17', c, num(3, 1, -5000), num(5, 1, 1000)); op('D', 'F-17', c, x(0x3fff, 0x80000000, 1), num(3))
op('D', 'F-17', 'FSGLMUL', num(5, 3, 90), num(5, 3, 90), PS)
for pc in (0, RP): op('D', 'F-17', 'FSGLMUL', num(5, 3, -9000), num(5, 3, -7390), pc); op('D', 'F-17', 'FSGLDIV', num(5, 3, 9000), num(1, 3, -7385), pc)
# FSCALE, zero remainders, log 1 (F-18)
for n in (16383, 16384, 16385, 20000, 1 << 40, -16383, -16384, -20000, -(1 << 40)):
    op('D', 'F-18', 'FSCALE', num(n), num(3, 2, -9000 if n > 0 else 9000))
op('D', 'F-18', 'FSCALE', num(27, 10), ONE); op('D', 'F-18', 'FSCALE', num(-27, 10), ONE); op('D', 'F-18', 'FSCALE', INF, ONE)
for pc in (0, RM): op('D', 'F-18', 'FMOD', num(2), num(-4), pc); op('D', 'F-18', 'FREM', num(2), num(4), pc)
for c in ('FACOS', 'FLOGN', 'FLOG2', 'FLOG10'):
    for pc in (0, RM): op('D', 'F-18', c, ONE, 0, pc, kind=EXACT)
# integer stores (F-19, F-7)
for f, lim in (('B', 8), ('W', 16), ('L', 32)):
    top = 1 << lim - 1
    for v in (num(2 * top + 1, 2), num(2 * top - 1, 2), num(-2 * top - 1, 2), num(top), num(-top), num(5 * top, 3), num(5, 3),
              INF, INF | NEG, QNAN, QNAN | NEG, SNAN):
        store('D', 'F-19', f, v)
    store('D', 'F-7', f, num(-3), dn=True)
for pc in (RZ, RM, RP): store('D', 'F-19', 'W', num(65535, 2), pc)
store('D', 'F-12', 'S', QNAN | NEG); store('D', 'F-12', 'D', SNAN); store('D', 'F-12', 'X', SNAN)

# ---- H: packed decimal (F-19, F-20, F-21) -------------------------------------------------------------------------------
X1 = x(0x400c, 0xc0e6b70e, 0x2c12ad82)
for k in (-64, -13, -12, -5, -3, -1, 0, 1, 3, 5, 16, 17, 18, 19, 40, 63): store('H', 'F-21', 'P', X1, k=k)
for k in (-64, 3, 17, 18): store('H', 'F-21', 'P', X1, k=k, dyn=True)
for v in (ZERO, NEG, INF, INF | NEG, QNAN, SNAN):
    for k in (-5, 0, 17, 18): store('H', 'F-21', 'P', v, k=k)
for v, k in ((num(1), 17), (num(1), 18), (num(1, 10), 17), (num(9996, 1000), 3), (num(1999, 2), 0), (num(123456, 10**8), -4),
             (num(123456, 10**8), 0), (num(123456, 10**8), -1), (num(1, 2), 0), (num(1, 2), -1), (num(1, 200), -1), (num(3, 1000), -1)):
    store('H', 'F-21', 'P', v, k=k)
for v, k in ((num(10**1000), 1), (num(10**1000), 17), (num(999 * 10**997), 2), (num(15, 10**1235), 2), (num(1, 10**999), 5)):
    store('H', 'F-21', 'P', v, k=k)
for pc in (RN, RZ, RM, RP):
    for v in (X1, X1 | NEG): store('H', 'F-20', 'P', v, pc, k=3)
for v in (x(0x7ffe, 0xffffffff, 0xffffffff), x(0, 0, 1), num(1, 3), num(2, 3, 5000), num(5, 7, -9000), num(355, 113),
          num(123456789012345678), num(1, 1, 64), num(1, 1, -70), num(7, 11, 300), num(13, 17, -300), num(-19, 23, 1000)):
    store('H', 'F-20', 'P', v, k=17, kind=INFO)
for p in ('000000010000000000000000', '400100070000000000000000', '802400060230000000000000', '002700010000000000000000',
          '002800010000000000000000', '09990009 9999999999999999', '499900010000000000000000', '0000000A0000000000000000',
          '0FFF00010000000000000000', '000000001234567890ABCDEF', '7FFF00000000000000000000', 'FFFF00000000000000000000',
          '7FFF00008000000000000000', '7FFF00004000000000000001', '7FFF00001234567812345678', 'FFFF0007C000000000000000',
          '012300000000000000000000', 'C12300000000000000000000', '3000F0010000000000000000', '0002FFF12300000000000000',
          '000000031415926535897932', '400500021718281828459045', '012300070000000000000007', '432100013579246801357924',
          '000000000000000000000001', '401600090071992547409931'):
    b = bytes.fromhex(p.replace(' ', ''))
    op('H', 'F-20', 'FMOVE', b, fmt='P', kind=NEAR)
for pc in (RZ, RM, RP, PS, PD):
    for p in ('400100010000000000000000', 'C00100010000000000000000', '002800012345678901234567'):
        op('H', 'F-20', 'FMOVE', bytes.fromhex(p), fpcr=pc, fmt='P', kind=NEAR)

# ---- E: results held back by an enabled exception, and how exceptions are reported (F-10, F-13, F-14, F-28, F-31) ------------
for c, s, d, pc in (('FADD', SNAN, ONE, 0x4000), ('FDIV', ZERO, num(-3), 0x0400), ('FDIV', ZERO, ZERO, 0x2000), ('FSQRT', num(-2), ONE, 0x2000),
                    ('FMOD', ZERO, num(7), 0x2000), ('FREM', num(3), INF, 0x2000), ('FCMP', SNAN, ONE, 0x4000), ('FTST', SNAN, ONE, 0x4000),
                    ('FMUL', num(3, 2, 16000), num(5, 4, 10000), 0x1000), ('FMUL', num(3, 2, -16000), num(5, 4, -10000), 0x0800),
                    ('FMUL', num(3, 2, 100), num(5, 4, 100), 0x1040), ('FADD', num(1, 3, -70), ONE, 0x0200), ('FADD', num(1, 3, -70), ONE, 0x0100),
                    ('FADD', num(1, 3, -70), ONE, 0x0000), ('FADD', ONE, ONE, 0x0100), ('FADD', ONE, ONE, 0xff00), ('FADD', ONE, ONE, 0x8000),
                    ('FADD', SNAN, ONE, 0x2000), ('FMUL', num(3, 2, 16000), num(5, 4, 10000), 0x1200), ('FMUL', num(3, 2, 16000), num(5, 4, 10000), 0x0200),
                    ('FSIN', INF, num(9), 0x2000), ('FSINCOS', INF, num(9), 0x2000), ('FLOGN', ZERO, num(9), 0x0400), ('FLOGN', num(-1), num(9), 0x2000),
                    ('FSINCOS', SNAN, num(9), 0x4000), ('FATANH', ONE, num(9), 0x0400), ('FETOX', num(1), num(9), 0x0200)):
    op('E', 'F-14', c, s, d, pc, fpsr=0x0f5a0000, sup=1)
op('E', 'F-28', 'FMOVE', bytes.fromhex('400100010000000000000000'), fmt='P', fpcr=0x0100, sup=1)
op('E', 'F-28', 'FADD', bytes.fromhex('7f812345'), ONE, fmt='S', fpcr=0x4000, sup=1)
for f, v, pc in (('B', num(300), 0x2000), ('W', SNAN, 0x4000), ('L', num(5, 3), 0x0200), ('B', num(300), 0x0000)):
    store('E', 'F-28', f, v, pc, sup=1); store('E', 'F-28', f, v, pc, sup=1, dn=True)
for f, v, pc in (('S', num(3, 2, 200), 0x1000), ('S', num(1, 3, -140), 0x0800), ('D', SNAN, 0x4000), ('X', den, 0x0800)):
    store('E', 'F-28', f, v, pc, sup=1)
store('E', 'F-19', 'P', X1, 0x2000, k=18, sup=1)

# ---- G: the transcendentals (F-22, F-23, F-25, F-26) ------------------------------------------------------------------------------
for pc in (RN, RZ, RM, RP):
    for v in (ONE, ONE | NEG): op('G', 'F-25', 'FATANH', v, 0, pc, kind=EXACT)
op('G', 'F-26', 'FLOGNP1', num(-1), kind=EXACT); op('G', 'F-26', 'FLOGNP1', num(-3, 2), kind=EXACT)
op('G', 'F-26', 'FLOGN', ZERO, kind=EXACT); op('G', 'F-26', 'FLOGN', num(-1), kind=EXACT)
for pc in (RN, RZ, RM, RP, PS, PD):
    op('G', 'F-22', 'FATAN', INF, 0, pc); op('G', 'F-22', 'FACOS', num(-1), 0, pc); op('G', 'F-22', 'FASIN', num(-1), 0, pc)
    op('G', 'F-22', 'FSIN', num(2, 3), 0, pc); op('G', 'F-22', 'FETOX', num(2, 3), 0, pc); op('G', 'F-22', 'FLOGN', num(2, 3), 0, pc)
ANY = [num(1, 10**9), num(1, 10), num(-1, 3), num(7853981, 10**7), num(1), num(-5, 2), num(22, 7), num(1234567, 10000), num(-98765, 10)]
ARG = {'FSIN': ANY, 'FCOS': ANY, 'FTAN': ANY, 'FSINCOS': ANY[1:7], 'FATAN': ANY + [num(10**15)], 'FTANH': ANY[:8], 'FSINH': ANY[:8], 'FCOSH': ANY[:8],
       'FETOX': ANY + [num(11356), num(-11399)], 'FETOXM1': ANY[:8], 'FTWOTOX': ANY[:8] + [num(10)], 'FTENTOX': ANY[:8] + [num(3), num(-2)],
       'FASIN': ANY[:5], 'FACOS': ANY[:4] + [num(999999, 10**6)], 'FATANH': ANY[:4] + [num(999999, 10**6)],
       'FLOGNP1': ANY[:5] + ANY[6:8] + [num(10**15)]}
for c, v in (('FTWOTOX', 3), ('FTWOTOX', -4), ('FLOG2', 1024), ('FLOG10', 1000), ('FTENTOX', 2)): op('G', 'F-22', c, num(v), note=' (exact)')
LOGS = [num(1, 10**9), num(1, 10), num(2, 3), num(999999, 10**6), num(1000001, 10**6), num(2), num(10), num(22, 7), num(10**15), num(5, 3, 9000), num(1, 1, -16383)]
for c in ('FLOGN', 'FLOG2', 'FLOG10'): ARG[c] = LOGS
for c in sorted(ARG, key=lambda n: CODE[n]):
    for v in ARG[c]: op('G', 'F-22', c, v)
for c in ('FSIN', 'FTANH', 'FATAN', 'FETOXM1', 'FLOGNP1'): op('G', 'F-22', c, num(1, 3, -16000)); op('G', 'F-22', c, den)
for c in ('FSIN', 'FCOS', 'FTAN'):
    for v in (num(10**19), num(10**21), num(5, 3, 200), num(5, 3, 16000)): op('G', 'F-23', c, v, kind=INFO)

# ==== Session of 18 December 2026: everything still open, for one run on the owner's machine.  New cases stand after the old
# ==== ones, so the old numbers stay.
# ---- B: extension codes with bit 6 set do not exist on a 68882: line F, nothing changed (F-3) ---------------------------------
for c in (0x40, 0x41, 0x44, 0x45, 0x58, 0x5a, 0x60, 0x62, 0x64, 0x66, 0x68, 0x6c, 0x7f):
    add('B', 'F-3', 'extension code $%02X %s to %s: line F' % (c, tx(num(5, 8)), tx(num(21, 4))), [0xf200, 0x0400 | c],
        LINEF | FP0 | FPSR, fp0=num(21, 4), fp1=num(5, 8))

# ---- D: N after FCMP and FTST with a negative NaN (tests/WINUAE.md, difference 3), and the tables once more -----------------------
for s, d in ((QNAN | NEG, ONE), (ONE, QNAN | NEG), (QNAN | NEG, QNAN), (QNAN, QNAN | NEG), (SNAN | NEG, ONE), (ONE, SNAN | NEG), (SNAN | NEG, num(-3))):
    op('D', 'F-12', 'FCMP', s, d, fpsr=0x0f000000)
for v in (QNAN | NEG, SNAN | NEG, QNAN, SNAN): op('D', 'F-12', 'FTST', v, fpsr=0x0f000000)
for s, d in ((INF, INF), (INF | NEG, INF | NEG), (INF, INF | NEG), (INF | NEG, INF), (ZERO, NEG), (NEG, ZERO), (den, den), (ONE, INF),
             (x(0x4000, 0x40000000), ONE), (num(-3), num(-3)), (num(3), num(-3))):
    op('D', 'chk', 'FCMP', s, d, fpsr=0x0f000000)
for v in (INF | NEG, NEG, den | NEG, x(0xc123, 0), x(0x4000, 0x40000000)): op('D', 'chk', 'FTST', v, fpsr=0x0f000000)
for c in ('FGETEXP', 'FGETMAN'):
    for v in (ZERO, NEG, INF, INF | NEG, num(-3, 1, -9000)): op('D', 'chk', c, v)
# FINT and FINTRZ of a number that is no integer and wider than the precision (F-15)
wide = num((1 << 40) + 1, 2)
for pc in (PS, PD, PS | RP, PS | RZ):
    for c in ('FINT', 'FINTRZ'): op('D', 'F-15', c, wide, 0, pc); op('D', 'F-15', c, wide | NEG, 0, pc)
# FSGLMUL and FSGLDIV far below the range, in every rounding mode (tests/WINUAE.md, difference 12; U-FM-15)
for pc in (RN, RZ, RM, RP):
    op('D', 'F-17', 'FSGLMUL', num(5, 3, -9000), num(5, 3, -9000), pc); op('D', 'F-17', 'FSGLMUL', num(-5, 3, -9000), num(5, 3, -9000), pc)
    op('D', 'F-17', 'FSGLDIV', num(5, 3, 9000), num(1, 3, -9000), pc); op('D', 'F-17', 'FSGLDIV', num(-5, 3, 9000), num(1, 3, -9000), pc)
    op('D', 'F-17', 'FSGLMUL', num(5, 3, -8200), num(5, 3, -8200), pc)
# the odd FMOVEM forms (F-5)
add('D', 'F-5', 'FMOVE of D0 to control register list 000, then FPIAR to D0', [0xf200, 0x8000, 0x7000, 0xf200, 0xa400], D0 | VEC, INFO, 1,
    d0=0x12345678, ed0=0x12345678)
add('D', 'F-5', 'FMOVEM list $C0, mode 10, to -(A0) from 24 bytes on', [0x41e8, 0x0018, 0xf220, 0xf0c0], MEM | VEC, INFO, 1, fp0=num(3), fp1=num(5),
    mem=b'\xa5' * 24, emem=b''.join(w.to_bytes(4, 'big') for w in longs(num(3)) + longs(num(5))))
add('D', 'F-5', 'FMOVEM list $80 with bits 10 to 8 set, to (A0)', [0xf210, 0xf780], MEM | VEC, INFO, 1, fp0=num(3), fp1=num(5),
    mem=b'\xa5' * 12, emem=b''.join(w.to_bytes(4, 'big') for w in longs(num(3))))
add('D', 'F-5', 'FMOVEM list in D0 ($40), spare bits of the word set, to (A0)', [0xf210, 0xff01], MEM | VEC, INFO, 1, fp0=num(3), fp1=num(5),
    d0=0xa5a5a540, mem=b'\xa5' * 12, emem=b''.join(w.to_bytes(4, 'big') for w in longs(num(5))))
# FPIAR and a conditional (F-10)
add('D', 'F-10', 'FSEQ D0 with every exception enabled: FPIAR stays', [0xf240, 0x0001], D0 | IAR | VEC, EXACT, 1, fpcr=0xff00, fpsr=0x04000000,
    d0=0xa5a5a5a5, ed0=0xa5a5a5ff, eiar=0)
# NaNs from double and single once more: a signalling one from D, a quiet one from S into an addition (F-12)
op('D', 'F-12', 'FMOVE', bytes.fromhex('7ff4000000000001'), fmt='D'); op('D', 'F-12', 'FADD', bytes.fromhex('ffd23456'), ONE, fmt='S')
op('D', 'F-12', 'FADD', bytes.fromhex('fff8000000000001'), QNAN, fmt='D')
# both results of FSINCOS to one register
for v in (num(1, 3), num(-5, 2)): op('G', 'F-22', 'FSIN', v, real=0x30, kind=INFO)

# ---- E: more about exceptions ----------------------------------------------------------------------------------------------------------
# FSCALE's exceptional operand (F-18)
for s, d, pc in ((num(16384), num(3, 2), 0x1000), (num(20000), num(3, 2), 0x1000), (num(1 << 40), num(3, 2), 0x1000), (num(-16384), num(3, 2), 0x0800),
                 (num(-40000), num(3, 2), 0x0800), (num(100), num(3, 2, 16300), 0x1000), (num(-100), num(3, 2, -16300), 0x0800),
                 (num(16384), num(3, 2, -16300), 0x1000), (num(-16384), num(3, 2, 16300), 0x0800)):
    op('E', 'F-18', 'FSCALE', s, d, pc, fpsr=0x0f5a0000, sup=1)
# which vector when two are enabled; SNAN beside OPERR
for c, s, d, pc in (('FADD', SNAN, ONE, 0x6000), ('FMUL', num(3, 2, -16000), num(5, 4, -10000), 0x0a00), ('FMUL', num(3, 2, 16000), num(5, 4, 10000), 0x0300),
                    ('FDIV', ZERO, num(-3), 0x0600), ('FSQRT', num(-2), ONE, 0xa000), ('FSGLDIV', num(3), ONE, 0x0200), ('FINT', num(5, 2), ONE, 0x0200),
                    ('FDIV', num(3), num(1, 1, -16382), 0x0800), ('FSQRT', num(2), ONE, 0x0200), ('FMOD', num(3), num(10), 0x0200),
                    ('FTAN', INF, num(9), 0x2000), ('FACOS', num(2), num(9), 0x2000), ('FLOGNP1', num(-1), num(9), 0x0400), ('FETOX', num(20000), num(9), 0x1000),
                    ('FETOX', num(-20000), num(9), 0x0800), ('FSIN', SNAN, num(9), 0x4000)):
    op('E', 'F-14', c, s, d, pc, fpsr=0x0f5a0000, sup=1)
store('E', 'F-21', 'P', SNAN, 0x6000, k=18, sup=1); store('E', 'F-21', 'P', SNAN, 0x2000, k=18, sup=1); store('E', 'F-28', 'P', X1, 0x0200, k=3, sup=1)
store('E', 'F-28', 'L', num(1, 1, 40), 0x2000, sup=1); store('E', 'F-28', 'D', num(3, 2, 2000), 0x1000, sup=1); store('E', 'F-28', 'S', num(1, 3), 0x0200, sup=1)
# FMOVECR's own exceptions (F-31)
for o, pc in ((0x00, 0x0200), (0x3f, 0x1000 | PS), (0x3f, 0x0200 | PD), (0x32, 0x0200)):
    r, exc = M.movecr(o, pc), M.movecr_exceptional_operand(o, pc)
    add('E', 'F-31', 'FMOVECR #$%02X FPCR=%04X' % (o, pc), [0xf200, 0x5c00 | o], FP0 | FPSR | VEC | IAR | (EXCOP if exc is not None else 0), EXACT, 1,
        fpcr=pc, efp0=r.val, efpsr=M.fpsr_after(0, r), vec=vector(r.exc, pc), excop=exc or 0)
# BSUN taken: the conditional itself is on the stack; our handler clears NAN, so it runs again and is true
add('E', 'F-10', 'FSGT D0 with a NaN, BSUN enabled (the handler clears NAN)', [0xf240, 0x0012], D0 | FPSR | IAR | VEC, EXACT, 1, fpcr=0x8000,
    fpsr=0x01000000, d0=0xa5a5a5a5, ed0=0xa5a5a5ff, efpsr=0x00008080, eiar=1, vec=0xc0, at=1)
add('E', 'F-10', 'FSNE D0 with a NaN, BSUN enabled (the handler clears NAN)', [0xf240, 0x001e], D0 | FPSR | IAR | VEC, EXACT, 1, fpcr=0x8000,
    fpsr=0x05000000, d0=0xa5a5a5a5, ed0=0xa5a5a500, efpsr=0x04008080, eiar=1, vec=0xc0, at=1)
# is it the state at the report that counts? (F-28, U-FX-1; section 3, point 3)
SUBI = [0xf200, 0x0428]                                 # FSUB FP1,FP0 with two infinities
held = M.op(CODE['FSUB'], INF, INF, 0x2000); free = M.op(CODE['FSUB'], INF, INF, 0)
add('E', 'F-28', 'OPERR pending, then FPCR cleared: dropped', SUBI + [0xf23c, 0x9000, 0, 0], FP0 | FPSR | IAR | VEC, EXACT, 1, fpcr=0x2000, fp0=INF, fp1=INF,
    efpsr=M.fpsr_after(0, held), eiar=1)
add('E', 'F-28', 'OPERR set while disabled, then enabled: not reported', SUBI + [0xf23c, 0x9000, 0, 0x2000], FP0 | FPSR | IAR | VEC, EXACT, 1, fp0=INF, fp1=INF,
    efp0=free.val, efpsr=M.fpsr_after(0, free), eiar=0)
add('E', 'F-28', 'OPERR pending, then FPSR cleared: dropped', SUBI + [0xf23c, 0x8800, 0, 0], FP0 | FPSR | IAR | VEC, EXACT, 1, fpcr=0x2000, fp0=INF, fp1=INF,
    efpsr=0, eiar=1)
add('E', 'F-28', 'OPERR pending, then FPSR to DZ only and FPCR to OPERR and DZ: vector of DZ', SUBI + [0xf23c, 0x8800, 0, 0x0400, 0xf23c, 0x9000, 0, 0x2400],
    FP0 | FPSR | IAR | VEC, EXACT, 1, fpcr=0x2000, fp0=INF, fp1=INF, efpsr=0x0400, eiar=1, vec=0xc8)
add('E', 'F-28', 'OPERR pending, then FMOVEM to (A0) and FPCR to D0: reported by the next', SUBI + [0xf210, 0xf040, 0xf200, 0xb000], MEM | D0 | FPSR | IAR | VEC,
    EXACT, 1, fpcr=0x2000, fp0=INF, fp1=INF, mem=b'\xa5' * 12, emem=b''.join(w.to_bytes(4, 'big') for w in longs(INF)), d0=0xa5a5a5a5, ed0=0x2000,
    efpsr=M.fpsr_after(0, held), eiar=1, vec=0xd0)

# ---- T: the transcendental functions over their ranges, to compare the core with the chip bit by bit (F-22) ---------------------------
# Arguments with 64 random bits; the exponent is drawn from the function's range.  Always the same ones: the seed is fixed.
rnd = random.Random(68882)
def arg(lo, hi, signed=True):
    e = lo + rnd.getrandbits(32) % (hi - lo + 1)
    return x((0x8000 if signed and rnd.getrandbits(1) else 0) | 0x3fff + e, 0x80000000 | rnd.getrandbits(31), rnd.getrandbits(32))
TRIG = [(-24, -2)] * 3 + [(-1, 1)] * 5 + [(2, 10)] * 4 + [(11, 30)] * 2 + [(31, 62)] * 2
UNIT = [(-24, -4)] * 4 + [(-3, -2)] * 5 + [(-1, -1)] * 7
EXP = lambda top: [(-30, -6)] * 3 + [(-5, 0)] * 6 + [(1, 5)] * 4 + [(6, top)] * 3
LOG = [(-16382, -4000), (-4000, -64), (-64, -8), (-8, -2), (-2, -2), (-1, -1), (-1, -1), (-1, -1), (0, 0), (0, 0), (0, 0), (1, 1), (2, 8), (8, 64),
       (64, 4000), (4000, 16383)]
RANGE = {'FSIN': TRIG, 'FCOS': TRIG, 'FTAN': TRIG, 'FSINCOS': TRIG, 'FATAN': [(-30, -3)] * 3 + [(-2, 2)] * 8 + [(3, 12)] * 3 + [(13, 80)] * 2,
         'FASIN': UNIT, 'FACOS': UNIT, 'FATANH': UNIT, 'FETOX': EXP(12), 'FETOXM1': EXP(12), 'FTWOTOX': EXP(13), 'FTENTOX': EXP(11),
         'FSINH': EXP(12), 'FCOSH': EXP(12), 'FTANH': [(-30, -6)] * 3 + [(-5, 0)] * 8 + [(1, 3)] * 4 + [(4, 6)],
         'FLOGN': LOG, 'FLOG2': LOG, 'FLOG10': LOG, 'FLOGNP1': [(-60, -20), (-20, -6)] + [(-5, -2)] * 4 + [(-1, -1)] * 4 + [(0, 3)] * 3 + [(4, 40), (40, 4000), (4000, 16383)]}
for c in sorted(RANGE, key=lambda n: CODE[n]):
    for n, (lo, hi) in enumerate(RANGE[c]):
        v = arg(lo, hi, c not in ('FLOGN', 'FLOG2', 'FLOG10'))
        if c == 'FLOGNP1' and n >= 10: v &= ~NEG                         # above -1 only
        op('T', 'F-22', c, v)

# ---- P: every predicate with every set of condition codes (F-11; tests/WINUAE.md, difference 5).  A table for main.c -------------------
PRED = []
for cc in range(16):
    t = b = 0
    for p in range(32):
        r = M.predicate(p, cc)
        t |= r[0] << p; b |= r[1] << p
    PRED.append((t, b))

# ---- output ----------------------------------------------------------------------------------------------------------------------
def out(f):
    w = f.write
    w('| Written by mkprobes.py.  Do not edit.  %d probes, %d different instructions.\n' % (len(probes), len(stubs)))
    w('| in:  FPCR FPSR FPIAR  FP0  FP1  FP2  memory (6)  D0\n| exp: the same after the instruction, from docs/FPU_SPEC.md, then vector and exceptional operand\n')
    w('        .text\n')
    for ws, l in stubs.items(): w('%s:   .word   %s\n        rts\n' % (l, ','.join('0x%04x' % v for v in ws)))
    w('        .data\n        .balign 4\n        .globl  probes, nprobes\nnprobes: .long %d\nprobes:\n' % len(probes))
    h = lambda l: ','.join('0x%x' % v if v > 9 else str(v) for v in l)
    for n, p in enumerate(probes):
        w('| %s   [%s]\n' % (p['name'], ' '.join('%04X' % v for v in p['ws'])))
        w('        .long   t%d,%s\n        .word   %d,%d,%d,%d\n' % (n, p['stub'], p['show'], p['kind'], p['sup'], p['at']))
        w('        .long   %s\n        .long   %s\n        .long   %s\n' % (h(p['i']), h(p['e']), h([p['vec']] + p['excop'])))
    for n, p in enumerate(probes): w('t%d:     .asciz  "%s"\n' % (n, p['name']))
    w('        .balign 4\n        .globl  predexp\n| predicates 0 to 31 that are true, and that set BSUN, for condition codes 0 to 15\npredexp:\n')
    for t, b in PRED: w('        .long   0x%08x,0x%08x\n' % (t, b))
    w('        .balign 4\n')

if __name__ == '__main__':
    with open(os.path.join(HERE, 'probes.s'), 'w') as f: out(f)
    print(len(probes), 'probes', {k: v for k, v in count.items()}, len(stubs), 'stubs')
