#!/usr/bin/env python3
"""Test vectors for packed decimal from the reference model, which converts exactly (T-8).  Session A10, part 4.

usage: gen_pack.py count seed > file     the format of gen_vec.py.  A store with its k-factor in a register (format 7) has the factor
in the command's low bits, and tb_fpu.cpp hands it over.  FPSR's bits that are always 0 (31, 30, 2 to 0) say how many digits a store
has, if the scaling needs a power of ten that is not exact: then one unit in the last digit is allowed, and counted; 0 means exact.
"""
import os, random, sys
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..', 'tools', 'fpu'))
import fpu_model as M
N, R = int(sys.argv[1]), random.Random(int(sys.argv[2]))
R2 = random.Random(int(sys.argv[2]) + 4711)             # (its own stream, so that the other cases stay as they were)
F64 = (1 << 64) - 1
def ext(m, e):                                          # m x 2^e as an extended pattern, cut
    n = m.bit_length() - 64; m = m >> n if n > 0 else m << -n; e += n + 63 + 16383
    return 0 if not m else min(e, 0x7ffe) << 64 | m if e >= 0 else m >> -e
def power(t):                                           # the extended number just at or below 10^t
    if t >= 0: return ext(10 ** t, 0)
    k = 10 ** -t; n = k.bit_length() + 80; return ext((1 << n) // k, -n)
def number():
    k = R.random(); s = R.getrandbits(1) << 79
    if k < .05: return s | R.choice((0, 0, 0x7fff << 64, 0x7fff << 64 | 1 << 63, 0x7fff << 64 | R.getrandbits(64), 0x1234 << 64))
    if k < .1: return s | R.randrange(0x7fff) << 64 | R.getrandbits(64)                                         # not normalised too
    if k < .25: return s | ext(R.randrange(1, 10 ** R.randint(1, 19)), 0)                                       # integers
    if k < .4: n = R.randint(1, 40); return s | ext(R.randrange(1, 10 ** R.randint(1, 6)) * 2 ** R.randint(0, 9), -n)      # short binary fractions
    if k < .6: return s | max(0, power(R.choice((R.randint(-30, 40), R.randint(-4950, 4932)))) + R.choice((0, 0, 1, -1, 2, R.randint(-99, 99))))      # at the powers of ten
    if k < .85: return s | 0x3fff + R.randint(-90, 90) << 64 | 1 << 63 | R.getrandbits(63)
    return s | R.randrange(0x7fff) << 64 | 1 << 63 | R.getrandbits(63)
for _ in range(N):
    fpcr = R.choice((0, 0, 0x40, 0x80)) | R.choice((0, 0, 0x10, 0x20, 0x30))
    if R.random() < .2: fpcr |= R.choice((0x4000, 0x2000, 0x0200, 0x0100, 0x7f00))
    psr = R.choice((0, R.getrandbits(32) & 0x0ffffff8)); a = R.getrandbits(1) << 79 | 0x3fff + R.randint(-60, 60) << 64 | 1 << 63 | R.getrandbits(63); b = number()
    if R.random() < .55:
        k = R.choice((17, 17, 16, 1, 18, 0, R.randint(1, 17), R.randint(-20, 20), R.randint(-64, 63)))
        if R.random() < .01: b, k = R.getrandbits(1) << 79 | 0x4fc6b0a08d798abce436, 1                          # (10^1216, which the unit's own 10^1216 divides without a rest)
        v, exc = M.store('P', b, fpcr, k); w = int.from_bytes(v, 'big'); w = [w >> 64, w >> 32 & 0xffffffff, w & 0xffffffff]; dg = 0
        kind, _, m, e = M.unpack(b)
        if kind == M.NUM:
            t = (w[0] >> 12 & 15) * 1000 + (w[0] >> 24 & 15) * 100 + (w[0] >> 20 & 15) * 10 + (w[0] >> 16 & 15); t = -t if w[0] >> 30 & 1 else t
            n = min(17, max(1, k if k > 0 else t + 1 - k)); dg = n if abs(n - 1 - t) > 26 else 0
        xp = M.fpsr_after(psr, M.R(None, None, exc, None)) | dg & 7 | dg >> 3 << 30
        print('%04x %04x %08x %020x %020x 3 %08x %08x %08x %020x %08x' % (0x6080 | R.choice((3, 7)) << 10 | k & 127, fpcr, psr, a, b, *w, a, xp))
        continue
    k = R.random(); digs = R.choice((17, 17, 16, 5, 1)); d = int(''.join(R.choice('0123456789') for _ in range(digs)).ljust(17, '0'), 16)
    if R.random() < .06: d = R.choice((0, 0, int('9' * 17, 16), R.getrandbits(68), 0xf << 64 | F64, 1 << 64, 1, 0xa))
    wide = R.random() < .4; x = R.choice((0, 16, R.randint(-11, 43))) if not wide else R.choice((R.randint(-999, 999), R.randint(-60, 60), 999, -999))
    ex = int(str(abs(x)), 16)
    if wide and R.random() < .05: ex = R.getrandbits(12)
    raw = R.getrandbits(1) << 95 | int(x < 0) << 94 | R.choice((0, 0, 0, R.getrandbits(2))) << 92 | ex << 80 | R.choice((0, 0, R.getrandbits(12))) << 68 | d
    if R.random() < .04: raw = raw & ~(0x7fff << 80) | 0x7fff << 80 | R.choice((0, d, 1 << 63, 1 << 62)) & F64
    op = 0 if wide or R.random() < .5 else R.choice((0x22, 0x28, 0x23, 0x20, 0x18, 0x1a, 0x38, 0x3a, 0x01, 0x04, 0x1e))
    r = M.op(op, a, raw.to_bytes(12, 'big'), fpcr, 'P')
    if not wide and R2.random() < .08:                   # a function of a packed number: the conversion, then the function's program from its first word
        op = R2.choice((0x0e, 0x1d, 0x10, 0x11, 0x14, 0x0a, 0x08, 0x02)); r = M.transc(op, raw.to_bytes(12, 'big'), fpcr, 'P')[0]
        big = op in (0x0e, 0x1d) and 0x4042 <= M.to_extended(raw.to_bytes(12, 'big'), 0, 'P')[0] >> 64 & 0x7fff < 0x7fff          # (F-23, as in gen_trans.py)
        print('%04x %04x %08x %020x %020x 3 %08x %08x %08x %020x %08x' % (0x4c00 | op, fpcr, psr, a, b, raw >> 64, raw >> 32 & 0xffffffff, raw & 0xffffffff, a if r.val is None else r.val, M.fpsr_after(psr, r) | big << 31))
        continue
    print('%04x %04x %08x %020x %020x 3 %08x %08x %08x %020x %08x' % (0x4c00 | op, fpcr, psr, a, b, raw >> 64, raw >> 32 & 0xffffffff, raw & 0xffffffff, a if r.val is None else r.val, M.fpsr_after(psr, r)))
