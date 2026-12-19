#!/usr/bin/env python3
"""Test vectors for rtl/cr_fpu.v from the reference model (tools/fpu/fpu_model.py).  Session A10, part 2.

usage: gen_vec.py count seed > file.  One line a case:
  command  FPCR  FPSR before  FP0 (destination)  FP1 (source)  words  w0 w1 w2  FP0 after  FPSR after
"""
import os, random, sys
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..', 'tools', 'fpu'))
import fpu_model as M
N, R = int(sys.argv[1]), random.Random(int(sys.argv[2]))
OPS = [0x22] * 5 + [0x28] * 4 + [0x23] * 4 + [0] * 3 + [0x18, 0x1a, 0x38, 0x38, 0x3a]
OPS += [0x20] * 4 + [0x24] * 3 + [0x27] * 3 + [0x04] * 3 + [0x01] * 2 + [0x03] * 2 + [0x1e, 0x1f] + [0x26] * 2 + [0x21] * 2 + [0x25] * 3 + ['out'] * 6 + ['cr'] * 2 + ['red'] * 2
# the redundant codes and what each of them does here (F-4: a guess)
REDUNDANT = {0x05: 0x04, 0x1B: 0x1A, **dict.fromkeys(range(0x29, 0x30), 0x28), 0x39: 0x38, 0x3C: 0x38, 0x3D: 0x38, 0x3B: 0x3A, 0x3E: 0x3A, 0x3F: 0x3A}
if len(sys.argv) > 3: OPS = [x if x in ('out', 'cr', 'red') else int(x, 16) for x in sys.argv[3].split(',')]      # only these operations
F64 = (1 << 64) - 1

def mant():
    k = R.random()
    if k < .35: return R.getrandbits(64) | 1 << 63
    if k < .5: return 1 << 63 | R.getrandbits(R.choice((3, 8, 11, 12, 24, 39, 40, 41))) << R.choice((0, 0, 8, 10, 11, 38, 39, 40))  & F64
    if k < .62: return (F64 << R.choice((0, 1, 10, 11, 12, 39, 40, 41)) & F64) ^ R.choice((0, 0, 1, 1 << 10, 1 << 39))  | 1 << 63
    if k < .7: return 1 << 63
    if k < .85: return (1 << 63) | (R.getrandbits(24) << 39 & F64) | R.choice((0, 0, 1 << 10, 3 << 10, 1 << 38))
    return R.getrandbits(63) >> R.randrange(63)                     # integer bit 0: denormal, unnormal or zero
def ext(near=None):
    s = R.getrandbits(1); k = R.random()
    if k < .08: return s << 79 | 0x7fff << 64 | R.choice((0, 1 << 63, 1 << 62, 3 << 62, 1, R.getrandbits(64), R.getrandbits(64)))
    if k < .13: return s << 79 | R.choice((0, 0, 0x1234)) << 64
    if near is not None and k < .7: e = (near >> 64 & 0x7fff) + R.choice((0, 0, 0, 1, -1, 2, -2, 23, -24, 53, 63, -63, 64, 65, -66, 67, 70, 80, R.randrange(-70, 70)))
    elif k < .8: e = R.choice((0x3f81, 0x3c01, 0x407e, 0x43fe, 0, 0x7ffe)) + R.randrange(-70, 5)
    else: e = R.choice((0x3fff, 0x3fff + R.randrange(-40, 40), R.randrange(0x7fff)))
    v = s << 79 | min(max(e, 0), 0x7ffe) << 64 | mant()
    if near is not None and R.random() < .12: v = near ^ R.choice((0, 1 << 79, 1 << 79, 1 << 79 | 1, 1, 1 << 40))
    return v
def mulpair(a, div=False):
    """a source whose product with a lands near a limit of some range"""
    t = R.choice((0x3f81, 0x3c01, 0x407e, 0x43fe, 0, 0x7ffe)) + R.randrange(-66, 4)
    e = t - (a >> 64 & 0x7fff) + 0x3fff if not div else (a >> 64 & 0x7fff) - t + 0x3fff
    return ext() if not 0 <= e < 0x7fff else R.getrandbits(1) << 79 | e << 64 | mant()

def close(a):
    """a divisor: near a, or so that a is a multiple of it, or a half more than one"""
    k = R.random()
    if k < .3 or a >> 64 & 0x7fff == 0x7fff or not a >> 63 & 1: return ext(a)
    e = a >> 64 & 0x7fff
    if k < .5: return R.getrandbits(1) << 79 | min(max(e - R.choice((0, 1, -1, -2, 2, 7, 8, 63, 64, 65, 200, R.randrange(400))), 0), 0x7ffe) << 64 | mant()
    b = R.getrandbits(R.choice((2, 8, 20, 30))) | 1; n = b.bit_length()                       # few bits: ties are common
    return R.getrandbits(1) << 79 | min(max(e - R.choice((0, 1, -1, 2, 5, 9, 30)), 0), 0x7ffe) << 64 | b << 64 - n
def integral():
    """values whose integer part, or half, matters"""
    k = R.random(); s = R.getrandbits(1) << 79
    if k < .1: return ext()
    e = R.choice((-70, -3, -2, -1, 0, 1, 2, 6, 7, 8, 13, 14, 15, 16, 22, 23, 24, 30, 31, 32, 33, 52, 53, 61, 62, 63, 64, 65, R.randrange(-5, 70)))
    n = max(e + 1, 0); k = R.random()
    if k < .3: m = 1 << 63 | R.getrandbits(63)
    elif k < .6: m = ((1 << 64) - 1) ^ (R.getrandbits(max(0, 64 - n)) if R.random() < .5 else 0) ^ R.choice((0, 1 << max(0, 63 - n)))
    else: m = 1 << 63 | (R.getrandbits(64) >> max(0, 64 - n) << max(0, 64 - n) & F64) | R.choice((0, 1, 1 << max(0, 63 - n), 3 << max(0, 62 - n) & F64))
    return s | 0x3fff + e << 64 | m

out = []
for _ in range(N):
    op = R.choice(OPS); code = None
    if op == 'red': code = R.choice(list(REDUNDANT)); op = REDUNDANT[code]
    fpcr = R.choice((0, 0, 0x40, 0x80, 0xc0)) | R.choice((0, 0, 0x10, 0x20, 0x30))
    if R.random() < .15: fpcr |= R.choice((0x4000, 0x2000, 0x0800, 0x1000, 0x7f00))
    psr = R.choice((0, R.getrandbits(32) & 0x0ffffff8))
    a = ext(); b = mulpair(a) if op in (0x23, 0x27) and R.random() < .5 else ext(a)
    if op in (0x20, 0x24, 0x21, 0x25):
        k = R.random(); b = mulpair(a, True) if k < .35 and op in (0x20, 0x24) else close(a) if k < .9 else b
        if op in (0x21, 0x25) and R.random() < .95 and abs((a >> 64 & 0x7fff) - (b >> 64 & 0x7fff)) > 500 and b >> 64 & 0x7fff: b = b & ~(0x7fff << 64) | max(1, (a >> 64 & 0x7fff) - R.randrange(300)) << 64
    if op in (0x01, 0x03): b = integral()
    if op == 0x04 and R.random() < .9: b &= (1 << 79) - 1
    if op == 0x04 and R.random() < .2: b = R.randrange(0x7ffe) << 64 | (lambda q: q << 64 - q.bit_length())(R.getrandbits(R.choice((4, 11, 32))) ** 2 + R.choice((0, 0, 1)) or 1)
    if op == 0x26 and R.random() < .8: b = integral() if R.random() < .6 else R.getrandbits(1) << 79 | 0x3fff + R.randrange(8, 16) << 64 | 1 << 63 | R.getrandbits(63)
    if R.random() < .03: b &= ~F64              # a zero whose exponent field says something else
    if op == 'cr':                              # FMOVECR: a constant, or an offset that the manual does not name
        k = R.choice(list(M.CONSTANTS) * 4 + list(range(64))); r = M.movecr(k, fpcr)           # (from $40 on: line F, the core's business)
        out.append('%04x %04x %08x %020x %020x 0 %s %020x %08x' % (0x5c00 | k, fpcr, psr, a, b, ' '.join(['%08x' % 0] * 3), a if r.val is None else r.val, M.fpsr_after(psr, r)))
        continue
    if op == 'out':                             # FMOVE FP1,<ea>: the words are what must come out; FP0 stays
        f = R.choice('LSWDBLSDX'); b = integral() if f in 'LWB' and R.random() < .8 else b
        if f == 'S' and R.random() < .5: b = b & ~(0x7fff << 64) | R.choice((0x3f81, 0x407e, 0x3f70, 0x3f69)) + R.randrange(-3, 3) << 64
        if f == 'D' and R.random() < .5: b = b & ~(0x7fff << 64) | R.choice((0x3c01, 0x43fe, 0x3bf0, 0x3bcd)) + R.randrange(-3, 3) << 64
        v, exc = M.store(f, b, fpcr); n = len(v); v = int.from_bytes(v, 'big')
        w = [v] if n <= 4 else [v >> 32, v & 0xffffffff] if n == 8 else [v >> 64, v >> 32 & 0xffffffff, v & 0xffffffff]
        out.append('%04x %04x %08x %020x %020x %d %s %020x %08x' % (0x6000 | 'LSXPWDB'.index(f) << 10 | 1 << 7, fpcr, psr, a, b, len(w),
                   ' '.join('%08x' % x for x in (w + [0] * 3)[:3]), a, M.fpsr_after(psr, M.R(None, None, exc, None))))
        continue
    if R.random() < .01:                        # the largest exponent, and a mantissa that rounds up past it
        b = R.getrandbits(1) << 79 | R.choice((0x407e, 0x43fe, 0x7ffe)) << 64 | F64 ^ R.choice((0, 0, 1, 1 << 9, 1 << 37))
        a = (b >> 79 ^ (op == 0x28)) << 79 | ((b >> 64 & 0x7fff) - R.choice((64, 63, 65, 54, 25))) << 64 | 1 << 63
    if R.random() < .5:
        cmd = 1 << 10 | op; r = M.op(op, a, b, fpcr, 'X'); w = []
    else:
        f = R.choice('LSXWDB'); n = dict(L=4, S=4, X=12, W=2, D=8, B=1)[f]
        v = R.getrandbits(8 * n)
        if f == 'X':
            v = b >> 64 << 80 | R.choice((0, R.getrandbits(16) << 64)) | b & F64
        elif f == 'S' and R.random() < .4: v = R.getrandbits(1) << 31 | R.choice((0, 0, 1, 255, 254)) << 23 | R.choice((0, 1, 1 << 22, R.getrandbits(23)))
        elif f == 'D' and R.random() < .4: v = R.getrandbits(1) << 63 | R.choice((0, 0, 1, 2047, 2046)) << 52 | R.choice((0, 1, 1 << 51, R.getrandbits(52)))
        elif f in 'BWL' and R.random() < .3: v = R.choice((0, 1, (1 << 8 * n) - 1, 1 << 8 * n - 1))
        m = v.to_bytes(n, 'big')
        cmd = 0x4000 | 'LSXPWDB'.index(f) << 10 | op; r = M.op(op, a, m, fpcr, f)
        w = [v] if n <= 4 else [v >> 32 * i & 0xffffffff for i in reversed(range(n // 4))]
    if code is not None: cmd = cmd & ~127 | code
    out.append('%04x %04x %08x %020x %020x %d %s %020x %08x' % (cmd, fpcr, psr, a, b, len(w), ' '.join('%08x' % x for x in (w + [0] * 3)[:3]),
               a if r.val is None else r.val, M.fpsr_after(psr, r)))
print('\n'.join(out))
