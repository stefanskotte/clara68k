#!/usr/bin/env python3
"""Test vectors for the transcendental functions from the reference model, which rounds them correctly (it needs mpmath).  Session A10, part 4.

usage: gen_trans.py count seed [function code ...]     the format of gen_vec.py; FP2 gets FSINCOS's cosine, which stands in w0 to w2
tb_fpu.cpp allows one unit in the last place of the result's precision and counts how many are not the nearest; FPSR must be equal.
"""
import os, random, sys
H = os.path.dirname(os.path.abspath(__file__))
sys.path[:0] = [os.path.join(H, '..', '..', 'tools', 'fpu'), os.path.join(H, '..', '..', 'tools', 'ucode')]
import fpu_model as M, fpmacro as P
N, seed = int(sys.argv[1]), int(sys.argv[2])
codes = [int(a, 16) for a in sys.argv[3:]] or sorted(P.CODES.values())
EDGE = {0x10: (11356.5, -11356, -11399), 0x11: (16384, -16383, -16446), 0x12: (4932, -4932, -4951), 0x02: (11357.2, -11357.2), 0x19: (11357.2, -11357.2), 0x08: (11356.5,)}
for code in codes:
    R = random.Random(seed * 256 + code); args = P.arguments(R, code, 1 << 60)
    for i in range(N // len(codes)):
        k = R.random()
        if k < .02 and code in (0x14, 0x15, 0x16): b = 0x3fff << 64 | 1 << 63                # a logarithm of 1: its zero's sign (F-18)
        elif k < .04: b = R.getrandbits(1) << 79 | R.choice((0, 0, 0x7fff << 64, 0x7fff << 64 | 1 << 63, 0x3fff << 64 | 1 << 63, 0x7fff << 64 | R.getrandbits(64), 0x1234 << 64))
        elif k < .08: b = R.getrandbits(1) << 79 | R.randrange(0x7fff) << 64 | R.getrandbits(64) >> R.choice((0, 0, 1, 9, 60))      # anything: out of the domain too
        elif k < .12: b = R.getrandbits(1) << 79 | 0x3fff + R.randint(10, 18) << 64 | 1 << 63 | R.getrandbits(63)                    # near the ends of the range
        elif k < .16 and code in EDGE:                                  # at the edges of the range: the largest results, the denormalised ones, the zeros
            v = R.choice(EDGE[code]) + R.choice((R.uniform(-1, 1), R.uniform(-60, 60))); m = int(abs(v) * 2 ** 39) << 10 | R.getrandbits(10)
            b = int(v < 0) << 79 | m.bit_length() - 50 + 16383 << 64 | m << 64 - m.bit_length()
        elif k < .19: b = R.getrandbits(1) << 79 | 0x3fff - R.choice((8190, 8191, 8192, 8193, 5461, 16382)) << 64 | 1 << 63 | R.getrandbits(62)     # (squares whose exponent is just below the range)
        else:
            s, m, e = next(args); m, e = (m, e) if m >> 63 else (m << 64 - m.bit_length(), e - 64 + m.bit_length())
            x = e + 63 + 16383; b = s << 79 | (x << 64 | m if x >= 0 else m >> -x)
            if R.random() < .03: b ^= 1 << 79
        fpcr = R.choice((0, 0, 0x40, 0x80)) | R.choice((0, 0, 0x10, 0x20, 0x30))
        if R.random() < .3: fpcr |= R.choice((0x4000, 0x2000, 0x0800, 0x1000, 0x0400, 0x7f00))
        psr = R.choice((0, R.getrandbits(32) & 0x0ffffff8)); a = R.getrandbits(79) & ~(1 << 63) | 1 << 63
        c = code | (2 if code == 0x30 else 0); w = []; cmd = 1 << 10 | c; f = 'X'; v = b
        if R.random() < .3:
            f = R.choice('LSXWDB'); n = dict(L=4, S=4, X=12, W=2, D=8, B=1)[f]
            v = R.getrandbits(8 * n)
            if f == 'X': v = b >> 64 << 80 | b & (1 << 64) - 1
            elif f == 'S': v = R.getrandbits(1) << 31 | 127 + R.randint(-12, 7) << 23 | R.getrandbits(23)
            elif f == 'D': v = R.getrandbits(1) << 63 | 1023 + R.randint(-30, 12) << 52 | R.getrandbits(52)
            else: v &= R.choice((0xff, 0x1f, -1)) & (1 << 8 * n) - 1
            cmd = 0x4000 | 'LSXPWDB'.index(f) << 10 | c; w = [v] if n <= 4 else [v >> 32 * i & 0xffffffff for i in reversed(range(n // 4))]; v = v.to_bytes(n, 'big')
        r = M.transc(code, v, fpcr, f)
        n = len(w)
        if code == 0x30 and not w:
            q = r[1].val; w = [q >> 64, q >> 32 & 0xffffffff, q & 0xffffffff] if q is not None else [0xffffffff] * 3
        r = r[0]; big = code in (0x0e, 0x0f, 0x1d, 0x30) and 0x4042 <= M.to_extended(v, 0, f)[0] >> 64 & 0x7fff < 0x7fff        # (F-23: any value; bit 31 says so)
        print('%04x %04x %08x %020x %020x %d %s %020x %08x' % (cmd, fpcr, psr, a, b, n, ' '.join('%08x' % x for x in (w + [0] * 3)[:3]), a if r.val is None else r.val, M.fpsr_after(psr, r) | big << 31))
