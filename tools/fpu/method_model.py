#!/usr/bin/env python3
"""Numerical model of the arithmetic methods proposed in docs/FPU_ARCH.md (session A10, part 1).

It is not a design and not a 68882 model.  It answers three questions with integers:
  1. Do the digit-by-digit divide and square root on one 72 x 18 multiplier row give the exact quotient and
     root plus a correct "remainder is not zero" bit?
  2. How large is the error of the table-and-polynomial method on a 72-bit fixed-point data path, in units in
     the last place of extended precision, against mpmath at 300 bits?
  3. Are powers of ten with 72-bit mantissas good enough for the packed decimal conversions?
Where a function computes with mpf instead of integers (the choice of k, of a table entry, the operand read at 100
or 160 bits, atan's numerator and denominator) the hardware does the same in two or three data words.

Needs Python 3 and mpmath (general-purpose, https://mpmath.org):
  python3 -m venv /tmp/v && /tmp/v/bin/pip install mpmath && /tmp/v/bin/python tools/fpu/method_model.py [N]
"""
import random
import sys
from math import isqrt
import mpmath as m
from mpmath import mp, mpf

mp.prec = 300
W = 72                       # width of the data path
ONE = 1 << W                 # 1.0 of a fraction


def fx(v, f=W):              # constant rounded to f fraction bits
    return int(m.nint(mpf(v) * mpf(2) ** f))


def mul(a, b, f=W):          # product kept to the data path's last bit, always rounded down
    return (a * b) >> f


# ---------------------------------------------------------------- divide and square root
RTAB = [((1 << 29) // (2 * (1024 + i) + 2)) for i in range(1024)]      # 1/D rounded down: D = (1024+i)/1024, 18 bits


def recip18(d):              # d: 64 bits, 1.63.  Returns R <= 2^18 * (1/d), 18 bits below the point, and its relative error
    r0 = RTAB[(d >> 53) & 1023]                                        # 18 fraction bits, error below 2^-9.9
    e = (1 << 81) - d * r0                                             # one row; exact
    assert 0 <= e < 1 << 72
    r1 = r0 + ((r0 * (e >> 63)) >> 18)                                 # 18 x 18
    assert r1 * d <= 1 << 81
    return r1


def divide(n, d):
    """n, d: 64-bit mantissas 1.63.  Quotient with 70 fraction bits, remainder flag."""
    r = recip18(d)
    rem, q, digits = n, 0, 0                                           # rem/2^63 is what is left, scaled
    for k in range(5):
        # digit: top 18 bits of the remainder times R, 15 new bits a step (one bit overlap)
        g = ((rem >> 47) * r) >> 19                                    # weight 2^-15 of the running position
        rem2 = (rem << 15) - g * d
        assert rem2 >= 0 and g < 1 << 18, (k, g)
        q = (q << 15) + g
        rem = rem2
        digits = max(digits, rem // d)
    assert digits < 4
    while rem >= d:                                                    # final correction
        rem -= d
        q += 1
    return q, rem != 0, digits


STAB = None


def rsqrt_tab():
    t = []
    for i in range(1024):                                              # x in [1,4): 2 bits integer part, 8 or 9 fraction
        if i < 512:
            hi = mpf(513 + i) / 512                                    # x in [1,2)
        else:
            hi = mpf(2 * (512 + (i - 512)) + 2) / 512                  # x in [2,4)
        t.append(int(m.floor(1 / m.sqrt(hi) * 2 ** 18)))
    return t


def sqroot(x):
    """x: integer, value x / 2^63 in [1,4).  Root with 75 fraction bits (floor), remainder flag."""
    global STAB
    STAB = STAB or rsqrt_tab()
    i = (x >> 54) & 511 if x < 1 << 64 else 512 + ((x >> 55) & 511)
    s = STAB[i]                                                        # 1/sqrt(x), low by up to 2^-10
    xs = (x * s) >> 18
    e = (1 << 63) - ((xs * s) >> 18)                                   # 1 - x s^2 >= 0
    s = s + ((s * (max(e, 0) >> 46)) >> 18)                            # 1/sqrt(x), 18 bits
    s = min(s, (1 << 18) - 1)
    s -= 1                                                             # keep it low
    q, worst = 0, 0
    rem = x << 87                                                      # scaled 2^150: root scaled 2^75
    for k in range(1, 6):
        sh = 75 - 15 * k
        top = rem >> (sh + 75 - 2)                                     # remainder / (2^75 * 2^sh), two more bits
        g = (top * s) >> (20 if k == 1 else 21)                        # times 1/sqrt x for the first, 1/(2 sqrt x) after
        rem -= (g << sh) * (2 * q + (g << sh))
        assert rem >= 0, (k, hex(x))
        q += g << sh
    n = 0
    while rem >= 2 * q + 1:                                            # final correction, counted
        assert n < 8
        rem -= 2 * q + 1
        q += 1
        n += 1
    return q, rem != 0, n


# ---------------------------------------------------------------- transcendental functions
LN2_64 = fx(m.log(2) / 64, 100)
T2 = [fx(mpf(2) ** (mpf(j) / 64), W - 1) for j in range(64)]           # 1.71
EXPC = [fx(1 / m.factorial(n)) for n in range(2, 8)]

def poly(c, z, width=W):     # Horner, c[0] + z (c[1] + ...)
    p = c[-1]
    for a in reversed(c[:-1]):
        p = a + mul(p, z)
    return p


def f_exp(x):
    """e^x for a finite mpf x in range: mantissa in 1.71 and exponent."""
    X = int(m.floor(x * mpf(2) ** 100))                                # the operand itself is exact; 100 bits is two words
    k = int(m.nint(x * 64 / m.log(2)))
    r = (X - k * LN2_64) >> (100 - W)
    z = r
    p = poly([0] + [ONE] + EXPC, z)                                    # e^r - 1
    t = T2[k & 63]
    return mpf(t + mul(t, p)) / mpf(2) ** (W - 1) * mpf(2) ** (k >> 6)


SINC = [fx((-1) ** n / m.factorial(2 * n + 1)) for n in range(0, 10)]
COSC = [fx((-1) ** n / m.factorial(2 * n)) for n in range(0, 11)]
PIO2 = fx(m.pi / 2, 160)


def f_sincos(x, cos):
    k = int(m.nint(x / (m.pi / 2)))
    X = int(m.floor(x * mpf(2) ** 160))
    r = X - k * PIO2                                                   # three words of pi/2
    sg = -1 if r < 0 else 1
    r = abs(r)
    z = ((r >> (160 - W - 4)) ** 2) >> (W + 8)
    q = (k + (1 if cos else 0)) & 3
    if q & 1:
        v = mpf(poly(COSC, z)) / ONE
        sg = 1
    else:
        if r == 0:
            return mpf(0)
        e = r.bit_length()                                             # normalise before the last product
        rn = r << (W - e) if e < W else r >> (e - W)
        v = mpf(mul(rn, poly(SINC, z))) / ONE * mpf(2) ** (e - 160)
    return sg * v * (-1 if q & 2 else 1)


# log: m in [0.75, 1.5) after choosing the exponent, so that arguments near 1 meet the entry c = 1
LC = {}
for j in range(96, 193):                                               # m = j/128
    c = 1 if j in (127, 128, 129) else mpf(128) / j
    ci = int(m.nint(mpf(c) * 2 ** 16))
    LC[j] = (ci, fx(-m.log(mpf(ci) / 2 ** 16), 80))
LOGC = [fx((-1) ** n / mpf(n + 1)) for n in range(0, 10)]
LN2 = fx(m.log(2), 80)


def f_log(x):
    e = int(m.floor(m.log(x, 2)))
    mi = int(x * mpf(2) ** (63 - e))                                   # 1.63
    while mi >> 64:
        mi >>= 1
        e += 1
    if mi >= 3 << 62:
        e += 1
        sh = 64
    else:
        sh = 63
    j = int((mi + (1 << (sh - 8))) >> (sh - 7))
    ci, lc = LC[j]
    r = mi * ci - (1 << (sh + 16))                                     # exact, sh+16 fraction bits, small
    p = poly(LOGC, (r << 12) >> (sh + 16 - 60))                        # argument with 72 fraction bits
    if e == 0 and ci == 1 << 16:
        if r == 0:
            return mpf(0)
        s = -1 if r < 0 else 1
        r = abs(r)
        n = r.bit_length()
        rn = r << (W - n) if n < W else r >> (n - W)
        return s * mpf(mul(rn, p)) / ONE * mpf(2) ** (n - sh - 16)
    return mpf(e * LN2 + lc) / mpf(2) ** 80 + mpf((r * p) >> (W + sh + 16 - 79)) / mpf(2) ** 79


ATC = [fx(m.atan(mpf(j) / 64), 76) for j in range(65)]
ATNC = [fx((-1) ** n / mpf(2 * n + 1)) for n in range(0, 5)]
PIO2_76 = fx(m.pi / 2, 76)


def f_atan(x):
    s = -1 if x < 0 else 1
    x = abs(x)
    inv = x > 1
    y = 1 / x if inv else x                                            # only its first bits are needed, for the entry
    j = int(m.nint(y * 64))
    c = mpf(j) / 64
    num, den = (1 - c * x, x + c) if inv else (x - c, 1 + x * c)       # exact in two words; one divide
    if num == 0:
        t, e = 0, 0
    else:
        q = abs(num) / den
        e = int(m.floor(m.log(q, 2))) + 1
        t = int(m.floor(q * mpf(2) ** (W - e)))                        # normalised, 72 bits
    tz = t >> -e if e < 0 else t
    p = poly(ATNC, mul(tz, tz))
    a = mpf(mul(t, p)) / ONE * mpf(2) ** e * (-1 if num < 0 else 1)
    v = a if j == 0 else mpf(ATC[j]) / mpf(2) ** 76 + mpf(int(m.floor(a * mpf(2) ** 76))) / mpf(2) ** 76
    if inv:
        v = mpf(PIO2_76) / mpf(2) ** 76 - v
    return s * v


# ---------------------------------------------------------------- packed decimal: powers of ten with 72-bit mantissas
def norm(v):                 # (mantissa of 72 bits, exponent) of a positive integer pair, rounded to nearest
    mant, e = v
    n = mant.bit_length() - W
    if n > 0:
        mant = (mant + (1 << (n - 1))) >> n
        e += n
        if mant >> W:
            mant >>= 1
            e += 1
    elif n < 0:
        mant <<= -n
        e += n
    return mant, e


TEN = [norm((10 ** (1 << i), 0)) for i in range(13)]                   # 10^1, 10^2, 10^4 ... 10^4096


def pow10(n):                # n >= 0, one product per one bit of n, rounded down
    p = (1 << (W - 1), 1 - W)
    for i in range(13):
        if n >> i & 1:
            a = p[0] * TEN[i][0]
            sh = a.bit_length() - W
            p = (a >> sh, p[1] + TEN[i][1] + sh)
    return p


def dec_in(d, e):            # d * 10^e with d an integer of at most 17 digits; returns an exact mpf of the 72-bit result
    pm, pe = pow10(abs(e))
    if e >= 0:
        a, x = d * pm, pe
        sh = max(a.bit_length() - W, 0)
        return mpf(a >> sh) * mpf(2) ** (x + sh)
    sh = 2 * W - d.bit_length()
    return mpf((d << sh) // pm) * mpf(2) ** (-sh - pe)


def dec_out(x, k):           # k significant digits of a positive extended number: error in units of the last digit
    s = k - 1 - int(m.floor(m.log10(x)))
    pm, pe = pow10(abs(s))
    mi, me = int(x * mpf(2) ** (63 - int(m.floor(m.log(x, 2))))), int(m.floor(m.log(x, 2))) - 63
    if s >= 0:
        v = mpf((mi * pm) >> 56) * mpf(2) ** (me + pe + 56)            # 80 of the product's bits are kept
    else:
        v = mpf((mi << W + 16) // pm) * mpf(2) ** (me - pe - W - 16)
    return float(abs(m.nint(v) - x * mpf(10) ** s))


# ---------------------------------------------------------------- the measurements
def ext(rng, lo, hi):        # a random extended number with an exponent in [lo, hi]
    return mpf((1 << 63) | rng.getrandbits(63)) / mpf(2) ** 63 * mpf(2) ** rng.randint(lo, hi)


def ulps(v, ref):
    return float(abs(v - ref) / mpf(2) ** (int(m.floor(m.log(abs(ref), 2))) - 63))


def measure(name, f, ref, args):
    worst, at, tot = 0, None, 0
    for a in args:
        u = ulps(f(a), ref(a))
        tot += u
        if u > worst:
            worst, at = u, a
    print('%-22s %7d arguments, error before the last rounding: worst %.3f, mean %.3f ulp of extended (worst at %s)'
          % (name, len(args), worst, tot / len(args), m.nstr(at, 12)))


def main():
    n = int(sys.argv[1]) if len(sys.argv) > 1 else 20000
    rng = random.Random(68882)
    edge = [1 << 63, (1 << 64) - 1, (1 << 63) + 1, 3 << 62, (1 << 64) - 2]
    worst = ws = 0
    pairs = [(a, b) for a in edge for b in edge] + [((1 << 63) | rng.getrandbits(63), (1 << 63) | rng.getrandbits(63))
                                                    for _ in range(10 * n)]
    for a, b in pairs:
        q, st, g = divide(a, b)
        assert q == (a << 75) // b and st == ((a << 75) % b != 0)
        worst = max(worst, g)
    print('divide                 %7d pairs: quotient to 75 bits and remainder flag exact; largest correction %d'
          % (len(pairs), worst))
    xs = edge + [2 * e for e in edge] + [((1 << 63) | rng.getrandbits(63)) << rng.randint(0, 1) for _ in range(10 * n)]
    xs += [r * r << 1 for r in (rng.getrandbits(31) | 1 << 31 for _ in range(1000)) if (1 << 63) <= r * r << 1 < 1 << 65]
    for x in xs:
        q, st, g = sqroot(x)
        assert q == isqrt(x << 87) and st == (q * q != x << 87), hex(x)
        ws = max(ws, g)
    print('square root            %7d values: root to 75 bits and remainder flag exact; largest correction %d' % (len(xs), ws))

    sgn = lambda v: v if rng.random() < .5 else -v
    measure('e^x', f_exp, m.exp, [sgn(ext(rng, -60, 12)) for _ in range(n)])
    tr = [sgn(ext(rng, -40, 1)) for _ in range(n)] + [sgn(ext(rng, 2, 30)) for _ in range(n)]
    near = [mpf(int(m.nint(k * m.pi / 2 * mpf(2) ** (63 - e)))) / mpf(2) ** (63 - e)
            for k in range(1, 2000) for e in [int(m.floor(m.log(k * m.pi / 2, 2)))]]
    measure('sin x', lambda x: f_sincos(x, 0), m.sin, tr)
    measure('cos x', lambda x: f_sincos(x, 1), m.cos, tr)
    measure('sin x, x near k pi/2', lambda x: f_sincos(x, 0), m.sin, near)
    measure('ln x', f_log, m.log, [ext(rng, -16000, 16000) for _ in range(n)] + [ext(rng, -2, 1) for _ in range(n)])
    measure('ln x, x near 1', f_log, m.log, [mpf((1 << 63) + (rng.getrandbits(rng.randint(2, 56)) | 1)) / mpf(2) ** 63 for _ in range(n)] +
            [mpf((1 << 64) - (rng.getrandbits(rng.randint(2, 56)) | 1)) / mpf(2) ** 64 for _ in range(n)])
    measure('atan x', f_atan, m.atan, [sgn(ext(rng, -40, 40)) for _ in range(n)] + [sgn(ext(rng, -4, 4)) for _ in range(n)])
    for name, emin, emax in (('packed to binary, result in the range of double', -320, 291), ('the same, any exponent', -999, 999)):
        w = 0
        for _ in range(n):
            d, e = rng.randint(10 ** 16, 10 ** 17 - 1), rng.randint(emin, emax)
            w = max(w, ulps(dec_in(d, e), mpf(d) * mpf(10) ** e))
        print('%-48s before rounding: worst %.4f ulp of extended, %.7f of double' % (name, w, w / 2048))
    for name, lo, hi in (('extended to 17 digits, range of double', -1022, 1023), ('the same, whole range of extended', -16382, 16383)):
        print('%-48s worst error %.5f units of the last digit (0.5 is perfect)'
              % (name, max(dec_out(ext(rng, lo, hi), 17) for _ in range(n))))


if __name__ == '__main__':
    main()
