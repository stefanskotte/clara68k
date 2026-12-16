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
def mulpair(a):
    """a source whose product with a lands near a limit of some range"""
    t = R.choice((0x3f81, 0x3c01, 0x407e, 0x43fe, 0, 0x7ffe)) + R.randrange(-66, 4)
    e = t - (a >> 64 & 0x7fff) + 0x3fff
    return ext() if not 0 <= e < 0x7fff else R.getrandbits(1) << 79 | e << 64 | mant()

out = []
for _ in range(N):
    op = R.choice(OPS)
    fpcr = R.choice((0, 0, 0x40, 0x80, 0xc0)) | R.choice((0, 0, 0x10, 0x20, 0x30))
    if R.random() < .15: fpcr |= R.choice((0x4000, 0x2000, 0x0800, 0x1000, 0x7f00))
    psr = R.choice((0, R.getrandbits(32) & 0x0ffffff8))
    a = ext(); b = mulpair(a) if op == 0x23 and R.random() < .5 else ext(a)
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
    out.append('%04x %04x %08x %020x %020x %d %s %020x %08x' % (cmd, fpcr, psr, a, b, len(w), ' '.join('%08x' % x for x in (w + [0] * 3)[:3]),
               a if r.val is None else r.val, M.fpsr_after(psr, r)))
print('\n'.join(out))
