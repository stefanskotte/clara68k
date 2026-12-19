#!/usr/bin/env python3
"""The FPU's transcendental functions, as programs made of the FPU's own instructions (session A10, part 4).

Written from docs/FPU_SPEC.md (F-22 to F-26) and docs/FPU_ARCH.md section 5.  fpucode.py writes the programs into the macro memory
(rtl/gen/fpu_macro.hex) and the constants and tables into the register file.

A macro word runs one instruction on temporaries: numbers with 72 bits of mantissa and 17 of exponent, cut and not rounded.  The word with
LAST gives the function's result, with the caller's precision, rounding and exceptions.  The argument stands in TX, normalised.
A branch looks at what the last instruction left, at the argument, or at the function's own code, so that functions can share their parts.

  36 bits: 35-30 operation | 29-21 address of the source B, its bit 9 in bit 9 | 20-16 A (32 + it) | 15-11 destination (32 + it) |
           8-5 a routine of the microcode other than the operation's own | flags
  a branch: 29-21 where to | 20-17 condition | 16 taken if it is *not* so

usage: fpmacro.py test [N] [function code ...]     the error against mpmath (simulated with the data path's word lengths)
"""
import os, sys
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', 'fpu'))
BIAS = 16383
F_LAST, F_TO, F_IDX, F_BR, F_INX = (1 << i for i in range(5))
F_K = 1 << 10                                            # the tables and FSCALE of e^x: the integer latch's last 7 bits, and the rest of it
OP = dict(MOVE=0x00, INT=0x01, INTZ=0x03, SQRT=0x04, ABS=0x18, NEG=0x1A, GEXP=0x1E, GMAN=0x1F, DIV=0x20, ADD=0x22, MUL=0x23, SCALE=0x26, SUB=0x28, CMP=0x38)
# conditions: LT, EQ of the last CMP (EQ first: a tie of negative numbers has both); the sign of the argument; the last source: zero,
# infinity or NaN, NaN; bits of the integer that the last INT gave; bits of the function's code
COND = dict(AL=0, LT=1, EQ=2, SX=3, ZB=4, XB=5, NB=6, Q0=7, Q1=8, C0=9, C1=10, C3=11, C4=12, C5=13, SE=14, ST=14 | 32, EL=14 | 64, K0=14 | 128)          # (SE: the sign of a packed operand's exponent; ST: FMOVE to an EA;
# EL, written 'E<n': the number written last is below 2^n in size; K0: the k of e^x is 0)

# ---------------------------------------------------------------- numbers, with integers only
P = 400
def _atanh_inv(n):                                       # artanh(1/n) x 2^P
    s, t, k = 0, (1 << P + 20) // n, 1
    while t: s += t // k; t //= n * n; k += 2
    return s >> 20
def _atan_inv(n):
    s, t, k, g = 0, (1 << P + 20) // n, 1, 1
    while t: s += g * (t // k); t //= n * n; k += 2; g = -g
    return s >> 20
def _ln(a, b):                                           # ln(a/b) x 2^P, for a/b between 1/2 and 2
    x = ((a - b) << P + 20) // (a + b); z = x * x >> P + 20; s, t, k = 0, x, 1
    while t not in (0, -1): s += t // k; t = t * z >> P + 20; k += 2
    return s >> 19
def _atan(a, b):                                         # arctan(a/b), a <= b; halved once or twice so that the series is short
    if a == b: return PI // 4
    x = (a << P + 20) // b; z = x * x >> P + 20; s, t, k, g = 0, x, 1, 1
    while t: s += g * (t // k); t = t * z >> P + 20; k += 2; g = -g
    return s >> 20
def _exp(x):
    s, t, k = 0, 1 << P + 20, 1
    x <<= 20
    while t not in (0, -1): s += t; t = (t * x >> P + 20) // k; k += 1
    return s >> 20
PI = 4 * (4 * _atan_inv(5) - _atan_inv(239))
LN2 = 2 * _atanh_inv(3)
LN10 = 3 * LN2 + 2 * _atanh_inv(9)
ONE = 1 << P
def q(a, b): return (a << P) // b

def cut(v, bits=72, at=None):
    """(sign, mantissa of 72 bits, exponent of its last bit): v x 2^-P to the nearest of `bits` bits; `at`: the last bit's weight instead"""
    s, v = v < 0, abs(v)
    if v == 0: return (0, 0, -BIAS - 71)
    n = v.bit_length() - bits if at is None else P + at
    m = (v + (1 << n - 1) >> n) if n > 0 else v << -n
    e = n - P
    k = 72 - m.bit_length(); assert k >= 0
    return (int(s), m << k, e - k)
def rest(v, *parts):
    for p in parts: v -= (-1) ** p[0] * (p[1] << p[2] + P if p[2] + P >= 0 else p[1] >> -(p[2] + P))
    return v
def word(n):
    s, m, e = n
    return 0 if m == 0 else s << 89 | ((e + 71 + BIAS) & 0x1ffff) << 72 | m

# ---------------------------------------------------------------- the register file above FP7
RF, SYM = {}, {}
def const(name, at, value):
    assert at not in RF and name not in SYM, (name, at)
    SYM[name] = at; RF[at] = value
# 32 to 63 can be the source A too
for i, n in enumerate(('TX', 'TA', 'TB', 'TC', 'TE', 'TF', 'TJ', 'TK', 'TL', 'TM', 'TP', 'TR', 'TS', 'TT', 'TU', 'TV', 'TZ', 'T1', 'T2', 'TH', 'TN', 'TD', 'TY', 'TW')): SYM[n] = 32 + i
for i, (n, v) in enumerate((('ZERO', 0), ('ONE', ONE), ('MONE', -ONE), ('TWO', 2 * ONE), ('PIO2', PI // 2))): const(n, 63 - i, cut(v))
for i in range(128):                                     # 2^(j/128) for j from -64 to 63, at j's last 7 bits: 63/64 of it, less 1, itself
    v = _exp(LN2 * (i - 128 if i >= 64 else i) // 128)
    RF[640 | i] = cut(v * 63 // 64); RF[768 | i] = cut(v - ONE); RF[896 | i] = cut(v)
SYM.update(EXPQ=640, EXPD=768, EXPT=896)
for j in range(96, 193): RF[256 | j] = cut(_ln(j, 128) // 2)            # ln(j/128) / 2
for j in range(65): RF[256 | j] = cut(_atan(j, 64))
SYM['LNT'] = SYM['ATT'] = 256
for j in range(96, 193): RF[512 | j & 127] = cut(128 * ONE // j)       # 128/j at j's last 7 bits, for the logarithms: (m - c)/c without a division
SYM['RT'] = 512
_free = iter([*range(449, 464), *range(321, 352), *range(81, 96), *range(8, 16), *range(24, 32), *range(56, 58), *range(474, 480), 23, *range(64, 81)])
_up = iter([*range(577, 608), *range(112, 128)])        # the polynomials' coefficients: between the two parts of RT in the upper half (only a macro word's B can name it), and 16 below
def c(name, v, **k): const(name, next(_free), cut(v, **k))
# ---------------------------------------------------------------- polynomials in fixed point (the speed round, 18 December 2026)
# A polynomial P(u) with coefficients that are all positive is worked out on the multiplier row without a floating-point step in between:
# S = (S u) + c, 11 clocks a step (rtl/cr_fpu.v, the routines HMUL, HRN and HRNL of fpucode.py).  u is the mantissa of a temporary whose
# exponent is known, a number from 1/2 to 1.  The coefficients stand in the register file as whole numbers of 2^eL, the first one (of the
# highest power) of 2^(eL + 1), which is also the weight of the sum's last bit.  The function is met at Chebyshev nodes, so the degree is
# nearly the smallest one there is for the error.
from fractions import Fraction as Fr
def _cosn(a, b):
    """cos(pi a / b), to 2^-24: a node need not be exact"""
    x = PI * a // b; x2 = x * x >> P; s, t, k = 0, ONE, 0
    while t: s += t; k += 2; t = -(t * x2 >> P) // (k * (k - 1))
    return Fr(s >> P - 24, 1 << 24)
def _series(x, term, n=40):
    """sum of term(k) x^k, cut at 2^-300"""
    s, p = Fr(0), Fr(1)
    for k in range(n): s += p * term(k); p *= x
    return Fr(int(s * (1 << 300)), 1 << 300)
def _fact(n):
    f = 1
    for i in range(2, n + 1): f *= i
    return f
def fit(f, lo, hi, n):
    """coefficients of u^0 to u^n of the polynomial that meets f at n + 1 Chebyshev nodes of lo to hi"""
    xs = [(lo + hi) / 2 + (hi - lo) / 2 * _cosn(2 * i + 1, 2 * n + 2) for i in range(n + 1)]
    d = [f(x) for x in xs]
    for j in range(1, n + 1):
        for i in range(n, j - 1, -1): d[i] = (d[i] - d[i - 1]) / (xs[i] - xs[i - j])
    c = [Fr(0)] * (n + 1)
    for i in range(n, -1, -1):
        c = [(c[k - 1] if k else 0) - xs[i] * c[k] for k in range(n + 1)]; c[0] += d[i]
    return c
def hsum(m, y):
    """what the data path makes of the coefficients m (the lowest power first) and the mantissa y"""
    s = m[-1]
    for v in reversed(m[:-1]): s = (s * y >> 72) + (v >> 1)
    return s
POLY = {}
def poly(name, f, lo, hi, n):
    """the constants name0 (of u^0) to name<n>; POLY[name] = (the exact coefficients, eL, lo, hi)"""
    cf = fit(f, Fr(lo), Fr(hi), n); assert min(cf) > 0, (name, 'a coefficient is not positive')
    top = (1 << 72) - 1
    for eL in range(-100, -60):
        m = [int(a / Fr(2) ** eL) for a in cf[:-1]] + [int(cf[-1] / Fr(2) ** (eL + 1))]
        if max(m) + 64 <= top and hsum([m[0] + 64] + m[1:], top) <= top: break
    else: assert 0, name
    # every step cuts off half a unit on average: the constant term makes up for it (measured on mantissas spread over the range)
    lost, g = Fr(0), 12345
    for i in range(64):
        g = g * 6364136223846793005 + 1442695040888963407 & (1 << 64) - 1
        y = int((Fr(lo) + (Fr(hi) - Fr(lo)) * Fr(2 * i + 1, 128)) * (1 << 72)) & ~0xffff | g >> 48
        u = Fr(y, 1 << 72); lost += sum(a * u ** k for k, a in enumerate(cf)) / Fr(2) ** eL - 2 * hsum(m, y)
    m[0] += int(lost / 64 + Fr(1, 2)); assert 0 <= int(lost / 64) < 64 and m[-1] > 0, name
    for k, v in enumerate(m): const('%s%d' % (name, k), next(_up), (0, v, eL))
    POLY[name] = (cf, eL, Fr(lo), Fr(hi))
ZMAX = Fr(63, 100)                                       # r^2 for |r| up to pi/4 and a little more; u = 1 - z/2
poly('WS', lambda u: _series(2 - 2 * u, lambda k: Fr((-1) ** k, _fact(2 * k + 3))), 1 - ZMAX / 2, 1, 7)      # (1 - sin(r)/r) / z
poly('WC', lambda u: _series(2 - 2 * u, lambda k: Fr((-1) ** k, _fact(2 * k + 2))), 1 - ZMAX / 2, 1, 7)      # (1 - cos r) / z
RMAX = Fr(272, 100000)                                   # |r| up to ln(2)/256 and a little more; u = 64 (r + 3/256)
def _er(u): return u / 64 - Fr(3, 256)
poly('EQ', lambda u: _series(_er(u), lambda k: Fr(1, _fact(k))) * Fr(64, 63) - 1, 64 * (Fr(3, 256) - RMAX), 64 * (Fr(3, 256) + RMAX), 6)   # 64/63 e^r - 1
# arctan(s) = s - s z A, z = s^2 up to 2^-14: A = 1/3 - z/5 + ... in u = 4096 (7/32768 - z), which makes every coefficient positive.
# artanh(s) = s + s z B, B = 1/3 + z/5 + ...: for FLOGNP1 and FATANH near 0, z is up to 2^-13.9 and u = 4096 (z + 2^-13).
poly('AT', lambda u: _series(Fr(7, 32768) - u / 4096, lambda k: Fr((-1) ** k, 2 * k + 3)), Fr(62, 100), Fr(876, 1000), 4)
# ln(1 + v)/2 = v L, |v| up to 1/192: L = 1/2 - v/4 + v^2/6 - ... in u = 32 (3/128 - v)
poly('LV', lambda u: _series(Fr(3, 128) - u / 32, lambda k: Fr((-1) ** k, 2 * k + 2)), 32 * (Fr(3, 128) - Fr(1, 190)), 32 * (Fr(3, 128) + Fr(1, 190)), 7)
poly('LU', lambda u: _series(u / 4096 - Fr(1, 8192), lambda k: Fr(1, 2 * k + 3)), Fr(1, 2), Fr(77, 100), 4)
poly('EH', lambda u: _series(_er(u), lambda k: Fr(1, _fact(k + 2))), 64 * (Fr(3, 256) - RMAX), 64 * (Fr(3, 256) + RMAX), 5)                # (e^r - 1 - r) / r^2
for n, v in (('HALF', q(1, 2)), ('MHALF', q(-1, 2)), ('C1_5', q(3, 2)), ('C32', 32 * ONE), ('R32', q(1, 32)), ('C64', 64 * ONE), ('R64', q(1, 64)), ('C128', 128 * ONE), ('R128', q(1, 128)),
             ('BIG', 30000 * ONE), ('MBIG', -30000 * ONE), ('TINY', ONE >> 100), ('MTINY', -(ONE >> 100)),
             ('PI', PI), ('LN2', LN2), ('LN10', LN10), ('LN2H', LN2 // 2),
             ('C3_256', q(3, 256)), ('CAT', q(7, 32768)), ('CLV', q(3, 128)), ('C181', q(181, 256)), ('CLU', q(1, 8192)), ('C63_64', q(63, 64)), ('L2E128', 128 * ONE * ONE // LN2), ('L210C', 128 * LN10 * ONE // LN2), ('LGE2', 2 * ONE * ONE // LN10), ('L2E2', 2 * ONE * ONE // LN2), ('TOPI', 2 * ONE * ONE // PI), ('E67', ONE << 67), ('E30', ONE << 30), ('R30', ONE >> 30)): c(n, v)
# packed decimal: 10^n for n from 0 to 31, 10^(32 n), 10^(512 n); beyond 10^27 the last bit says that they are not exact
def odd_cut(v):
    n = v.bit_length() - 72
    return (0, v << -n if n < 0 else v >> n | (v & (1 << n) - 1 != 0), n)
for n in range(32): RF[480 | n] = odd_cut(10 ** n)
for n in range(16): RF[96 | n] = odd_cut(10 ** (32 * n))
for n in range(10): RF[464 | n] = odd_cut(10 ** (512 * n))
SYM.update(P0=480, P1=96, P2=464, TEN=481, TEN16=496, TEN17=497)
for n, v in (('SIX', 6 * ONE), ('C16', 16 * ONE), ('R16', q(1, 16)), ('C17', 17 * ONE), ('C999', 999 * ONE), ('C64K', ONE << 16), ('R64K', ONE >> 16), ('R4K', ONE >> 12),
             ('CEX', (1 << 28) - 4096 << P), ('E64', ONE << 64), ('R_64', ONE >> 64)): c(n, v)
const('C17A', 58, cut(17 * ONE))
const('TENTH', next(_free), odd_cut(q(1, 10))[:2] + (-75,))           # (a little more than 1/10, so that a multiple of 10 gives the whole number)
def parts(name, v, *at):
    """v in parts: each but the last one ends at a given weight, the last one has 72 bits"""
    got = []
    for i, a in enumerate(at): p = cut(rest(v, *got), at=a); got.append(p); const('%s%d' % (name, i + 1), next(_free), p)
    const('%s%d' % (name, len(at) + 1), next(_free), cut(rest(v, *got)))
parts('LB', LN2 // 128, -56)                             # ln(2)/128: N has up to 23 bits (|x| < 2^15), the first part 49
parts('LC', LN2 * ONE // LN10 // 128, -58)               # log10(2)/128: 22 bits (|x| < 2^13) and 50
parts('LG', LN2 * ONE // LN10, -48)                      # (packed decimal)
parts('PD', PI // 2, -61)                                # for k below 2^10: 62 and 72 bits
parts('PB', PI // 2, -37, -76)                           # for k below 2^32: 38, 39 and 72 bits
parts('PC', PI // 2, -32, -66, -100)                     # for a multiple of 2^30, with 37 bits: 33 or 34 bits each

# ---------------------------------------------------------------- the programs
prog, labels = [], {}
def L(n): assert n not in labels, n; labels[n] = len(prog)
def op(o, d, b, a='ZERO', flags=0, r=0): prog.append((OP[o], b, a, d, flags | r << 5))
# A word can ask for another routine of the microcode than its operation's own (bits 8 to 5; the operation still says what the signs do):
R_HMUL, R_HRN, R_HRNL = 1, 2, 3
def horner(d, u, name):
    """d = P(u) for the polynomial `name`, in fixed point: u's mantissa is the variable"""
    n = len(POLY[name][0]) - 1
    op('MOVE', d, '%s%d' % (name, n), u, r=R_HMUL)
    for k in range(n - 1, 0, -1): op('MOVE', d, '%s%d' % (name, k), u, r=R_HRN)
    op('MOVE', d, name + '0', u, r=R_HRNL)
def last(o, b, a='ZERO', inx=1): op(o, 'TX', b, a, F_LAST | (F_INX if inx else 0))
def exact(o, b, a='ZERO'): last(o, b, a, 0)
def to(o, b, a='ZERO', inx=1): op(o, 'TX', b, a, F_TO | (F_INX if inx else 0))
def br(cond, where):
    n = cond.startswith('!'); c = cond.lstrip('!'); t = 0
    if c.startswith('E<'): t = int(c[2:]); assert -64 <= t < 64; c = 'EL'
    prog.append((None, where, COND[c], n, F_BR | (t & 127) << 16))
def go(where): br('AL', where)
CODES = dict(SINH=0x02, LOGNP1=0x06, ETOXM1=0x08, TANH=0x09, ATAN=0x0A, ASIN=0x0C, ATANH=0x0D, SIN=0x0E, TAN=0x0F, ETOX=0x10, TWOTOX=0x11, TENTOX=0x12,
             LOGN=0x14, LOG10=0x15, LOG2=0x16, COSH=0x19, ACOS=0x1C, COS=0x1D, SINCOS=0x30)
entry = {v: k for k, v in CODES.items()}; entry.update({0x30 + i: 'SINCOS' for i in range(8)})
entry.update({0x07: 'LOGNP1', 0x0B: 'ATAN', 0x13: 'TENTOX', 0x17: 'LOG2'})           # (the redundant codes, F-4: the programs must not mind their last bit)
br('ST', 'POUT'); go('PIN')                              # (packed decimal starts at 0)
# A program starts at twice its function's code.  Where the size of the argument decides first, that test is the first word.
FIRST = dict(SIN=('!E<-1', 'SIN_g', 'SIN_s'), COS=('!E<-1', 'COS_g', 'COS_s'), TAN=('!E<-1', 'TAN_g', 'TAN_s'), SINCOS=('!E<-1', 'SC_g', 'SC_s'),
             ETOX=('!E<-9', 'ETOX_m', 'exp_s'), TWOTOX=('!E<-60', 'TWO_m', 'two_t'), TENTOX=('!E<-60', 'TEN_m', 'ten_t'), COSH=('!E<-33', 'COSH_m', 'cosh_t'),
             ETOXM1=('E<14', 'EM1_m', 'em1_far'), SINH=('E<14', 'SINH_m', 'sinh_far'), TANH=('E<13', 'TANH_m', 'tanh_far'))
for i in range(1, 64):
    f = entry.get(i, 'x')
    if f in FIRST: br(FIRST[f][0], FIRST[f][1]); go(FIRST[f][2])
    else: go(f); go(f)

def odd(s, d, name):
    """d = arctan(s) (AT) or artanh(s) (LU): s -/+ s z P(u), z = s^2"""
    op('MUL', 'TZ', s, s)
    if name == 'AT': op('SUB', 'TW', 'CAT', 'TZ')        # (z - 7/32768: its size is what counts)
    else: op('ADD', 'TW', 'C' + name, 'TZ')
    horner('TP', 'TW', name); op('MUL', 'TP', 'TZ', 'TP'); op('MUL', 'TP', s, 'TP'); op('SUB' if name == 'AT' else 'ADD', d, 'TP', s)

# ------------------------------------------------ e^x, 2^x, 10^x, e^x - 1 and the hyperbolic ones: x = N ln2/128 + r, N = 128 k + j, j from -64 to 63
# N is the nearest whole number to x 128/ln2 (FINT leaves it in the integer latch); the tables are chosen by its last 7 bits and FSCALE
# takes k from the rest (F_K).  e^x = 2^k (T' + T' q): T' = 63/64 2^(j/128) and q = 64/63 e^r - 1, a polynomial in the mantissa of
# r + 3/256 with coefficients that are all positive.  e^x - 1 needs e^r - 1 as exactly as r: r + r^2 H(r).
def exp_red(kind):
    """N in TK and the integer latch, r in TR"""
    if kind == '2':
        op('MUL', 'TB', 'C128', 'TX'); op('INT', 'TK', 'TB'); op('MUL', 'T1', 'R128', 'TK'); op('SUB', 'TR', 'T1', 'TX'); op('MUL', 'TR', 'LN2', 'TR')
        return
    m, n = ('L2E128', 'LB') if kind == 'e' else ('L210C', 'LC')
    op('MUL', 'TB', m, 'TX'); op('INT', 'TK', 'TB'); op('MUL', 'T1', n + '1', 'TK'); op('SUB', 'TR', 'T1', 'TX'); op('MUL', 'T1', n + '2', 'TK'); op('SUB', 'TR', 'T1', 'TR')
    if kind == '10': op('MUL', 'TR', 'LN10', 'TR')
def scale(d, a): op('SCALE', d, 'ONE', a, F_K)                          # a x 2^k
def exp_q(r='TR'): op('ADD', 'TW', 'C3_256', r); horner('TP', 'TW', 'EQ')
def exp_t(): exp_q(); op('MUL', 'T1', 'EXPQ', 'TP', F_IDX | F_K); op('ADD', 'T2', 'EXPQ', 'T1', F_IDX | F_K)    # T2 = e^x / 2^k
def em1(name, d=None):
    """e^x - 1 from r and N: the last instruction, or into d and on at <name>_e.  With k = 0 it is (T - 1) + T p, and T - 1 is a table."""
    op('MUL', 'TZ', 'TR', 'TR'); op('ADD', 'TW', 'C3_256', 'TR'); horner('TP', 'TW', 'EH'); op('MUL', 'TP', 'TZ', 'TP'); op('ADD', 'TP', 'TP', 'TR')
    op('MUL', 'T1', 'EXPT', 'TP', F_IDX | F_K); br('!K0', name + '_k')
    op('ADD', d or 'TX', 'EXPD', 'T1', F_IDX | F_K | (0 if d else F_LAST | F_INX))
    def rest():
        L(name + '_k'); scale('TU', 'T1'); op('MOVE', 'TT', 'EXPT', flags=F_IDX | F_K); scale('TV', 'TT'); op('SUB', 'TV', 'ONE', 'TV')
        if d: op('ADD', d, 'TU', 'TV'); go(name + '_e')
        else: last('ADD', 'TU', 'TV')
    return rest
L('ETOX_m'); br('!E<15', 'exp_far'); exp_red('e')
L('exp_tl'); exp_t(); op('SCALE', 'TX', 'ONE', 'T2', F_K | F_LAST | F_INX)
L('exp_s'); br('E<-63', 'exp_tiny')                      # below 2^-9: N is 0
exp_q('TX'); op('MUL', 'T1', 'C63_64', 'TP'); last('ADD', 'C63_64', 'T1')
L('exp_tiny'); br('ZB', 'one'); last('ADD', 'ONE', 'TX')    # (r would vanish in r + 3/256, and its sign with it)
L('TWO_m'); br('!E<15', 'exp_far'); exp_red('2'); br('!E<-63', 'exp_tl')
# (r is 0 for every multiple of 1/128, and 2^x is exact for a whole x: then the table's number itself, T + T r)
op('MUL', 'T1', 'EXPT', 'TR', F_IDX | F_K); op('ADD', 'T2', 'EXPT', 'T1', F_IDX | F_K); op('SCALE', 'TX', 'ONE', 'T2', F_K | F_LAST | F_INX)
L('two_t'); br('ZB', 'one'); op('MUL', 'TR', 'LN2', 'TX'); last('ADD', 'ONE', 'TR')
L('TEN_m'); br('!E<13', 'exp_far'); exp_red('10'); go('exp_tl')
L('ten_t'); br('ZB', 'one'); op('MUL', 'TR', 'LN10', 'TX'); last('ADD', 'ONE', 'TR')
L('exp_far'); br('XB', 'exp_x'); br('SX', 'exp_fn'); L('over'); last('SCALE', 'BIG', 'ONE'); L('exp_fn'); last('SCALE', 'MBIG', 'ONE')
L('exp_x'); br('NB', 'nan'); br('!SX', 'x'); L('zero'); exact('MOVE', 'ZERO')
L('one'); exact('MOVE', 'ONE')
L('mone'); exact('MOVE', 'MONE')
L('nan'); br('!C5', 'x'); br('!NB', 'x'); to('MOVE', 'TX', inx=0)
L('x'); exact('MOVE', 'TX')                              # the argument itself: NaN, infinity, zero

L('COSH_m'); br('!E<14', 'cosh_far'); exp_red('e'); exp_t()
scale('TE', 'T2'); op('DIV', 'T1', 'TE', 'ONE'); op('ADD', 'TE', 'T1', 'TE'); last('MUL', 'HALF', 'TE')
L('cosh_t'); br('ZB', 'one'); op('MUL', 'TZ', 'TX', 'TX'); last('ADD', 'ONE', 'TZ')         # (below 2^-33: 1 and a little)
L('cosh_far'); br('XB', 'cosh_x'); go('over')
L('cosh_x'); br('NB', 'nan'); exact('ABS', 'TX')
L('EM1_m'); br('ZB', 'x'); exp_red('e'); em1('em1')()
L('em1_far'); br('XB', 'em1_x'); br('SX', 'near_m1'); go('over')
L('em1_x'); br('NB', 'nan'); br('SX', 'mone'); go('x')
L('SINH_m'); br('ZB', 'x'); op('ABS', 'TX', 'TX'); exp_red('e'); rest = em1('sinh', 'TM')
L('sinh_e'); op('ADD', 'T1', 'ONE', 'TM'); op('DIV', 'T1', 'T1', 'TM'); op('ADD', 'T1', 'T1', 'TM')
br('SX', 'sinh_n'); last('MUL', 'HALF', 'T1'); L('sinh_n'); last('MUL', 'MHALF', 'T1')
rest()
L('sinh_far'); br('XB', 'x'); br('!SX', 'over'); last('SCALE', 'BIG', 'MONE')
L('TANH_m'); br('ZB', 'x'); op('ABS', 'TX', 'TX'); op('ADD', 'TX', 'TX', 'TX'); exp_red('e'); rest = em1('tanh', 'TM')
L('tanh_e'); op('ADD', 'T1', 'TWO', 'TM')
br('!SX', 'tanh_p'); op('NEG', 'TM', 'TM'); L('tanh_p'); last('DIV', 'T1', 'TM')
rest()
L('tanh_far'); br('XB', 'tanh_x'); br('SX', 'near_m1'); last('ADD', 'MTINY', 'ONE'); L('near_m1'); last('ADD', 'TINY', 'MONE')
L('tanh_x'); br('NB', 'nan'); br('SX', 'mone'); go('one')

# ------------------------------------------------ logarithms: x = 2^e m, m from 3/4 to 3/2; ln(m)/2 = ln(c)/2 + ln(1 + v)/2, c = j/128, v = (m - c) 128/j from a table: no division
L('LOGN'); L('LOG10'); L('LOG2')
br('XB', 'log_x'); br('ZB', 'log_0'); br('SX', 'bad')
L('log')
op('GEXP', 'TE', 'TX'); op('GMAN', 'TM', 'TX'); op('CMP', 'TA', 'C1_5', 'TM'); br('LT', 'log_1')
op('MUL', 'TM', 'HALF', 'TM'); op('ADD', 'TE', 'ONE', 'TE')
L('log_1')
op('MUL', 'TJ', 'C128', 'TM'); op('INT', 'TJ', 'TJ'); op('MUL', 'TC', 'R128', 'TJ')
op('SUB', 'T1', 'TC', 'TM'); op('MUL', 'TV', 'RT', 'T1', F_IDX | F_K); op('SUB', 'TW', 'CLV', 'TV')           # v = (m - c) 128/j; v - 3/128: its size is what counts
horner('TP', 'TW', 'LV'); op('MUL', 'TV', 'TP', 'TV')
op('ADD', 'TL', 'LNT', 'TV', F_IDX)
br('!C4', 'log_h'); br('C1', 'log2_e')
L('log_h')
op('MUL', 'T1', 'LN2H', 'TE'); op('ADD', 'TH', 'TL', 'T1')
br('C3', 'atanh_e'); br('!C4', 'log_2h'); br('C0', 'log10_e')
L('log_2h'); last('ADD', 'TH', 'TH')
L('log10_e'); last('MUL', 'LGE2', 'TH')
L('log2_e'); op('MUL', 'TL', 'L2E2', 'TL'); last('ADD', 'TL', 'TE')
L('atanh_e'); br('SX', 'atanh_n'); last('MOVE', 'TH'); L('atanh_n'); last('NEG', 'TH')
L('log_x'); br('NB', 'nan'); br('!SX', 'x')
L('bad'); br('!C5', 'bad1'); to('DIV', 'ZERO', 'ZERO', 0); L('bad1'); exact('DIV', 'ZERO', 'ZERO')
L('log_0'); exact('DIV', 'ZERO', 'MONE')
L('LOGNP1'); br('XB', 'log_x'); br('ZB', 'x')
op('ABS', 'TA', 'TX'); op('CMP', 'TA', 'R64', 'TA'); br('LT', 'lnp1_s')
op('CMP', 'TA', 'MONE', 'TX'); br('EQ', 'log_0'); br('LT', 'bad')
op('ADD', 'TX', 'ONE', 'TX'); go('log')
L('lnp1_s'); op('ADD', 'T2', 'TWO', 'TX'); op('DIV', 'TX', 'T2', 'TX')
L('odd_s'); odd('TX', 'TH', 'LU'); br('C3', 'odd_1'); last('ADD', 'TH', 'TH'); L('odd_1'); last('MOVE', 'TH')
L('ATANH'); br('XB', 'nan_bad'); br('ZB', 'x')
op('ABS', 'TA', 'TX'); op('CMP', 'TB', 'ONE', 'TA'); br('EQ', 'atanh_1'); br('!LT', 'bad')
op('CMP', 'TB', 'R128', 'TA'); br('LT', 'odd_s')
op('ADD', 'T1', 'TA', 'ONE'); op('SUB', 'T2', 'TA', 'ONE'); op('DIV', 'TX', 'T2', 'T1'); go('log')
L('atanh_1'); exact('DIV', 'ZERO', 'TX')                 # (F-25: the sign of the argument)
L('nan_bad'); br('NB', 'nan'); go('bad')

# ------------------------------------------------ arc functions: arctan(y) = arctan(c) + arctan((y - c)/(1 + yc)), c = j/64
L('ATAN'); br('XB', 'atan_x'); br('ZB', 'x'); op('ABS', 'TA', 'TX')
L('atan')
op('CMP', 'TB', 'ONE', 'TA'); br('LT', 'atan_s')
op('DIV', 'TA', 'TA', 'ONE')
for w_ in ('', '_s'):
    L('atan_s' if w_ else 'atan_r')                      # (atan_r: TA is 1 over the number already)
    op('MUL', 'TJ', 'C64', 'TA'); op('INT', 'TJ', 'TJ'); op('MUL', 'TC', 'R64', 'TJ')
    op('SUB', 'T1', 'TC', 'TA'); op('MUL', 'T2', 'TC', 'TA'); op('ADD', 'T2', 'ONE', 'T2'); op('DIV', 'TS', 'T2', 'T1')
    odd('TS', 'TV', 'AT')
    op('ADD', 'TL', 'ATT', 'TV', F_IDX)
    if not w_: op('SUB', 'TL', 'TL', 'PIO2'); go('atan_e')
L('atan_e')
br('C4', 'acos_e'); br('SX', 'atan_n'); last('MOVE', 'TL'); L('atan_n'); last('NEG', 'TL')
L('acos_e'); last('ADD', 'TL', 'TL')
L('atan_x'); br('NB', 'nan')
L('pio2'); br('SX', 'pio2_n'); last('MOVE', 'PIO2'); L('pio2_n'); last('NEG', 'PIO2')
L('ASIN'); br('XB', 'nan_bad'); br('ZB', 'x')
op('ABS', 'TA', 'TX'); op('CMP', 'TB', 'ONE', 'TA'); br('EQ', 'pio2'); br('!LT', 'bad')
op('SUB', 'T1', 'TA', 'ONE'); op('ADD', 'T2', 'TA', 'ONE'); op('MUL', 'T1', 'T2', 'T1'); op('SQRT', 'T1', 'T1')
op('CMP', 'TB', 'C181', 'TA'); br('LT', 'asin_d'); op('DIV', 'TA', 'TA', 'T1'); go('atan_r')         # from 181/256 on: the quotient the other way round, at most 1.0003
L('asin_d'); op('DIV', 'TA', 'T1', 'TA'); go('atan_s')
L('ACOS'); br('XB', 'nan_bad')
op('ABS', 'TA', 'TX'); op('CMP', 'TB', 'ONE', 'TA'); br('EQ', 'acos_1'); br('!LT', 'bad')
op('SUB', 'T1', 'TX', 'ONE'); op('ADD', 'T2', 'TX', 'ONE'); br('SX', 'acos_n'); op('DIV', 'T1', 'T2', 'T1'); op('SQRT', 'TA', 'T1'); go('atan_s')
L('acos_n'); op('DIV', 'T1', 'T1', 'T2'); op('SQRT', 'TA', 'T1'); go('atan_r')                       # (a negative argument: the root of (1 + x)/(1 - x), which is 1 over the other)
L('acos_1'); br('!SX', 'zero'); last('MOVE', 'PI')

# ------------------------------------------------ sine, cosine, tangent: x = k pi/2 + r
# Below 1/2 there is nothing to take off; below 2^10 pi/2 in two parts will do (62 bits, so that the first product is exact, and 72):
# what is left is wrong by 2^-122 at most, which is nothing unless it is tiny itself: then, and from 2^10 on, the long way.
def sine_p(r, d='TP'):
    """d = r z WS(u): sin r = r - d"""
    op('MUL', 'TZ', r, r); op('SUB', 'TW', 'TZ', 'TWO'); horner(d, 'TW', 'WS'); op('MUL', d, 'TZ', d); op('MUL', d, r, d)
def cosine_p(r=None):
    """TP = z WC(u): cos r = 1 - TP (z and u are there already if r is not given)"""
    if r: op('MUL', 'TZ', r, r); op('SUB', 'TW', 'TZ', 'TWO')
    horner('TP', 'TW', 'WC'); op('MUL', 'TP', 'TZ', 'TP')
def red2():
    op('MUL', 'TK', 'TOPI', 'TX'); op('INT', 'TK', 'TK'); op('MUL', 'T1', 'PD1', 'TK'); op('SUB', 'TR', 'T1', 'TX'); op('MUL', 'T1', 'PD2', 'TK'); op('SUB', 'TR', 'T1', 'TR')
    br('E<-40', 'trig_r3')
L('SIN_s'); br('ZB', 'x'); sine_p('TX'); last('SUB', 'TP', 'TX')
L('SIN_g'); br('!E<10', 'trig_b'); red2(); br('Q0', 'CS_c')
sine_p('TR'); br('Q1', 'SIN_n'); last('SUB', 'TP', 'TR'); L('SIN_n'); last('SUB', 'TR', 'TP')
L('CS_c'); cosine_p('TR'); br('Q1', 'CS_n'); last('SUB', 'TP', 'ONE'); L('CS_n'); last('SUB', 'ONE', 'TP')
L('COS_s'); br('ZB', 'one'); cosine_p('TX'); last('SUB', 'TP', 'ONE')
L('COS_g'); br('!E<10', 'trig_b'); red2(); br('!Q0', 'CS_c')
sine_p('TR'); br('Q1', 'COS_p'); last('SUB', 'TR', 'TP'); L('COS_p'); last('SUB', 'TP', 'TR')
L('TAN_s'); br('ZB', 'x'); sine_p('TX'); op('SUB', 'TS', 'TP', 'TX'); go('TAN_e')
L('TAN_g'); br('!E<10', 'trig_b'); red2(); sine_p('TR'); br('Q0', 'TAN_o'); op('SUB', 'TS', 'TP', 'TR')
L('TAN_e'); cosine_p(); op('SUB', 'TV', 'TP', 'ONE'); last('DIV', 'TV', 'TS')
L('TAN_o'); op('SUB', 'TS', 'TR', 'TP'); cosine_p(); op('SUB', 'TV', 'TP', 'ONE'); last('DIV', 'TS', 'TV')
L('SC_s'); br('ZB', 'sc_0'); sine_p('TX', 'T1'); cosine_p(); to('SUB', 'TP', 'ONE'); last('SUB', 'T1', 'TX')
L('SC_g'); br('!E<10', 'trig_b'); red2(); sine_p('TR', 'T1'); cosine_p(); br('Q0', 'SC_o'); br('Q1', 'SC_2')
to('SUB', 'TP', 'ONE'); last('SUB', 'T1', 'TR')
L('SC_2'); to('SUB', 'ONE', 'TP'); last('SUB', 'TR', 'T1')
L('SC_o'); br('Q1', 'SC_3'); to('SUB', 'TR', 'T1'); last('SUB', 'TP', 'ONE')
L('SC_3'); to('SUB', 'T1', 'TR'); last('SUB', 'ONE', 'TP')
L('trig_b'); br('!E<31', 'trig_l')
L('trig_r')
op('MUL', 'TK', 'TOPI', 'TX'); op('INT', 'TK', 'TK')
L('trig_r3')
op('MUL', 'T1', 'PB1', 'TK'); op('SUB', 'TR', 'T1', 'TX')
for n in '23': op('MUL', 'T1', 'PB' + n, 'TK'); op('SUB', 'TR', 'T1', 'TR')
L('trig')                                                # z = r^2; the polynomials' u is 1 - z/2, the mantissa of 2 - z
op('MUL', 'TZ', 'TR', 'TR'); op('SUB', 'TW', 'TZ', 'TWO')
br('C5', 'sine'); br('C4', 'for_cos'); br('C0', 'sine'); br('Q0', 'cosine'); go('sine')
L('for_cos'); br('!Q0', 'cosine')
L('sine')                                                # sin r = r - r z WS(u)
horner('TP', 'TW', 'WS'); op('MUL', 'TP', 'TZ', 'TP'); op('MUL', 'TP', 'TR', 'TP')
br('C5', 'sin_t'); br('C4', 'cos_s'); br('C0', 'sin_t')
br('Q1', 'sin_n'); L('sin_p'); last('SUB', 'TP', 'TR')
L('cos_s'); br('Q1', 'sin_p'); L('sin_n'); last('SUB', 'TR', 'TP')
L('sin_t'); op('SUB', 'TS', 'TP', 'TR')                  # (FTAN and FSINCOS need both)
L('cosine')                                              # cos r = 1 - z WC(u)
horner('TP', 'TW', 'WC'); op('MUL', 'TP', 'TZ', 'TP')
br('C5', 'cos_t'); br('C4', 'cos_c'); br('C0', 'cos_t')
L('cos_c'); br('Q1', 'cos_n'); last('SUB', 'TP', 'ONE'); L('cos_n'); last('SUB', 'ONE', 'TP')
L('cos_t'); op('SUB', 'TV', 'TP', 'ONE'); br('C5', 'sc_e')
L('tan_e'); br('Q0', 'tan_o'); last('DIV', 'TV', 'TS')
L('tan_o'); op('NEG', 'TS', 'TS'); last('DIV', 'TS', 'TV')
L('sc_e'); br('Q0', 'sc_o'); br('Q1', 'sc_2')
to('MOVE', 'TV'); last('MOVE', 'TS')
L('sc_2'); to('NEG', 'TV'); last('NEG', 'TS')
L('sc_o'); br('Q1', 'sc_3')
to('NEG', 'TS'); last('MOVE', 'TV')
L('sc_3'); to('MOVE', 'TS'); last('NEG', 'TV')
L('sc_0'); to('MOVE', 'ONE', inx=0); go('x')
# above 2^31: first a multiple of 2^30 quarter turns, TR less TL is what is left; above 2^67 nothing is promised (F-23): the mantissa
L('trig_l'); br('XB', 'nan_bad'); op('ABS', 'TA', 'TX'); op('CMP', 'TB', 'E67', 'TA'); br('LT', 'trig_m')
op('GMAN', 'TX', 'TX'); go('trig_r')
L('trig_m')
op('MUL', 'TK', 'TOPI', 'TX'); op('MUL', 'TK', 'R30', 'TK'); op('INT', 'TK', 'TK'); op('MUL', 'TK', 'E30', 'TK')
op('MUL', 'T1', 'PC1', 'TK'); op('SUB', 'TR', 'T1', 'TX'); op('MUL', 'T1', 'PC2', 'TK'); op('SUB', 'TX', 'T1', 'TR')
op('MUL', 'TL', 'PC3', 'TK'); op('MUL', 'TM', 'PC4', 'TK')
# (TL is up to 0.19 for an argument near 2^67: the whole number of quarter turns is taken of what is left less TL, or the rest would
# be pi/4 and up to that much more, which is beyond what the polynomials are made for.  TX itself stays: TL has bits far below its last.)
op('SUB', 'TA', 'TL', 'TX'); op('MUL', 'TK', 'TOPI', 'TA'); op('INT', 'TK', 'TK')
op('MUL', 'T1', 'PB1', 'TK'); op('SUB', 'TR', 'T1', 'TX'); op('SUB', 'TR', 'TL', 'TR')
op('MUL', 'T1', 'PB2', 'TK'); op('SUB', 'TR', 'T1', 'TR'); op('SUB', 'TR', 'TM', 'TR')
op('MUL', 'T1', 'PB3', 'TK'); op('SUB', 'TR', 'T1', 'TR'); go('trig')

# ------------------------------------------------ packed decimal
def rounded(o, d, b, a='ZERO'): op(o, d, b, a, F_LAST | F_TO)          # with FPCR's rounding mode, to 64 bits or to an integer
def redo(b): prog.append((None, b, 15, 0, F_BR | 32))                  # the instruction itself, with b as its source
def digits(name, div, mul, minus):
    """TB, in one of the bases 10 and 16, read in the other: TB -+ 6 (w1 floor(TB/b) + w2 floor(TB/b^2) + ...); back at once if LT holds"""
    L(name); op('MOVE', 'TC', 'TB'); op('MOVE', 'TF', 'SIX')
    L(name + '_l'); op('MUL', 'TC', div, 'TC'); op('INTZ', 'TC', 'TC'); op('MUL', 'T1', 'TC', 'TF'); br('ZB', name + '_e')
    op('SUB' if minus else 'ADD', 'TB', 'T1', 'TB'); op('MUL', 'TF', mul, 'TF'); go(name + '_l')
    L(name + '_e')
L('PIN'); br('XB', 'pin_x')
op('MUL', 'T1', 'R64K', 'TA'); op('INTZ', 'T1', 'T1'); op('MUL', 'TS', 'TEN16', 'T1')                     # the first digit
op('MUL', 'T1', 'C64K', 'T1'); op('SUB', 'TB', 'T1', 'TA'); op('CMP', 'T1', 'ZERO', 'MONE')               # the exponent
digits('pin_d', 'R16', 'TEN', True); br('!LT', 'pin_w')
br('!SE', 'pin_p'); op('NEG', 'TB', 'TB'); L('pin_p'); op('SUB', 'TK', 'C16', 'TB')
op('ABS', 'TB', 'TX'); op('CMP', 'T1', 'ZERO', 'ONE'); go('pin_d')                                        # the other digits
L('pin_w'); op('ADD', 'TS', 'TS', 'TB'); br('!SX', 'pow'); op('NEG', 'TS', 'TS')
L('pow')                                                 # TT = 10^|TK|; LT: TK is negative
op('ABS', 'TL', 'TK'); op('MUL', 'T1', 'R32', 'TL'); op('INTZ', 'T1', 'T1')
op('MUL', 'T2', 'C32', 'T1'); op('SUB', 'T2', 'T2', 'TL'); op('INT', 'T2', 'T2'); op('MOVE', 'TT', 'P0', flags=F_IDX)
op('MUL', 'TH', 'R16', 'T1'); op('INTZ', 'TH', 'TH'); op('MUL', 'TT', 'P2', 'TT', F_IDX)
op('MUL', 'T2', 'C16', 'TH'); op('SUB', 'T2', 'T2', 'T1'); op('INT', 'T2', 'T2'); op('MUL', 'TT', 'P1', 'TT', F_IDX)
op('CMP', 'T1', 'ZERO', 'TK'); br('ST', 'out_s')
br('LT', 'pin_n'); rounded('MUL', 'TY', 'TT', 'TS'); redo('TY')
L('pin_n'); rounded('DIV', 'TY', 'TT', 'TS'); redo('TY')
L('pin_x'); redo('TX')

L('POUT'); op('ABS', 'TV', 'TX'); br('ZB', 'out_0'); op('MOVE', 'TY', 'ZERO')
op('GEXP', 'TE', 'TX'); op('GMAN', 'T1', 'TV'); op('SUB', 'T1', 'ONE', 'T1'); op('ADD', 'T1', 'T1', 'TE')  # at most log2 x, and 0.09 less at most
op('MUL', 'T1', 'LG1', 'T1'); op('SUB', 'T1', 'HALF', 'T1'); op('INT', 'TE', 'T1')                        # so this is the decimal exponent or one less
L('out_n')                                               # how many digits: k, or so many that the last one weighs 10^k
op('CMP', 'T1', 'TA', 'ZERO'); br('LT', 'out_k')
op('ADD', 'T1', 'ONE', 'TE'); op('SUB', 'TN', 'TA', 'T1'); op('CMP', 'T1', 'ONE', 'TN'); br('!LT', 'out_17')
# F-21: the place k names is above the first digit.  One digit at 10^k then, 0 or 1, as the rounding gives it; TY says so further down
op('MOVE', 'TN', 'ONE'); op('MOVE', 'TE', 'TA'); op('MOVE', 'TY', 'ONE'); go('out_i')
L('out_k'); op('MOVE', 'TN', 'TA')
L('out_17'); op('CMP', 'T1', 'C17', 'TN'); br('LT', 'out_i'); op('MOVE', 'TN', 'C17')
L('out_i'); op('INT', 'TN', 'TN'); op('MOVE', 'TD', 'P0', flags=F_IDX)
op('SUB', 'TK', 'ONE', 'TN'); op('SUB', 'TK', 'TE', 'TK'); go('pow')
L('out_s'); br('LT', 'out_d'); op('MUL', 'TS', 'TT', 'TV'); go('out_c')
L('out_d'); op('DIV', 'TS', 'TT', 'TV')
L('out_c'); op('CMP', 'T1', 'TD', 'TS'); br('LT', 'out_r'); op('ADD', 'TE', 'ONE', 'TE'); go('out_n')
L('out_r'); br('!SX', 'out_p'); op('NEG', 'TS', 'TS'); L('out_p')
rounded('INT', 'TV', 'TS'); op('CMP', 'T1', 'TY', 'ZERO'); br('!LT', 'out_h'); op('ABS', 'TV', 'TV'); br('ZB', 'out_e')  # (F-21: no digit)
L('out_h'); op('ABS', 'TV', 'TV')
op('SUB', 'T1', 'TN', 'C17A'); op('INT', 'T1', 'T1'); op('MUL', 'TV', 'P0', 'TV', F_IDX)                  # 17 digits
op('CMP', 'T1', 'TEN16', 'TV'); br('LT', 'out_u')                        # (a hair below a power of ten that is not exact: taken for it)
op('CMP', 'T1', 'TEN17', 'TV'); br('LT', 'out_e'); op('ADD', 'TE', 'ONE', 'TE')
L('out_u'); op('MOVE', 'TV', 'TEN16')
L('out_e'); op('ABS', 'TB', 'TE'); op('CMP', 'T1', 'ZERO', 'MONE')
digits('out_x', 'TENTH', 'C16', False); br('!LT', 'out_w')
op('MUL', 'T1', 'R4K', 'TB'); op('INTZ', 'T1', 'T1'); op('MUL', 'T1', 'CEX', 'T1'); op('MUL', 'TB', 'C64K', 'TB'); op('SUB', 'TS', 'T1', 'TB')
op('CMP', 'T1', 'ZERO', 'TE'); br('EQ', 'out_q'); br('!LT', 'out_q'); op('ADD', 'TS', 'E30', 'TS'); L('out_q')
op('MOVE', 'TB', 'TV'); op('CMP', 'T1', 'ZERO', 'ONE'); go('out_x')
L('out_w'); op('MUL', 'T1', 'R_64', 'TB'); op('INTZ', 'T1', 'T1'); op('ADD', 'TS', 'T1', 'TS'); op('MUL', 'T1', 'E64', 'T1'); op('SUB', 'TB', 'T1', 'TB')
L('out_z'); br('!SX', 'out_f'); op('NEG', 'TB', 'TB'); L('out_f'); op('INT', 'TS', 'TS')
op('ABS', 'T1', 'TE'); op('CMP', 'T1', 'C999', 'T1'); br('LT', 'out_a'); br('EQ', 'out_a')
last('INT', 'TB')                                        # (the flag: OPERR)
L('out_a'); exact('INT', 'TB')
L('out_0'); op('MOVE', 'TB', 'ZERO'); op('MOVE', 'TS', 'ZERO'); op('MOVE', 'TE', 'ZERO'); go('out_z')
DEPTH = 1024
assert len(prog) <= DEPTH, len(prog)

def encode(w):
    o, b, a, d, fl = w
    if o is None:
        t = SYM[b] if fl & 32 else labels[b]             # (bit 15: the target's bit 9; bit 11: ST; bit 12: EL, its n in bits 13 and 10 to 5; bit 13 alone: K0)
        return (t & 511) << 21 | (a & 15) << 17 | int(d) << 16 | (t >> 9) << 15 | (a >> 5) << 11 | (fl >> 22 & 1) << 13 | (fl >> 16 & 63) << 5 | fl & 31
    assert not fl & F_BR and fl < 2048 and not fl & 512 and 32 <= SYM[a] < 64 and 32 <= SYM[d] < 64
    return o << 30 | (SYM[b] & 511) << 21 | SYM[a] - 32 << 16 | SYM[d] - 32 << 11 | SYM[b] >> 9 << 9 | fl
def words(): return [encode(w) for w in prog] + [0] * (DEPTH - len(prog))

# ---------------------------------------------------------------- the simulation: what the data path makes of each word
INF = (0, 1, None)
def norm(s, v, e, sticky=0, bits=72):
    """v x 2^e cut to `bits` bits"""
    if v == 0: return (s, 0, 0)
    n = v.bit_length() - bits
    v = v >> n << 72 - bits if n >= 0 else v << -n + 72 - bits
    return (s, v, e + n - 72 + bits)
def val(n):
    from mpmath import mpf
    return (-1) ** n[0] * mpf(n[1]) * mpf(2) ** n[2]
def arith(o, a, b):
    """exact result (sign, integer, exponent), or the cut one for what has no end"""
    if o in (0x00, 0x18, 0x1A): return (b[0] if o == 0 else 0 if o == 0x18 else 1 - b[0], b[1], b[2])
    if o == 0x1E:
        x = b[2] + 71; return (int(x < 0), abs(x), 0)
    if o == 0x1F: return (b[0], b[1], -71)
    if o == 0x01:
        if b[2] >= -8: return b                          # (2^63 or more)
        n = -b[2]; m = b[1]
        if n > 80: return (b[0], 0, 0)
        i = m >> n; f = m & (1 << n) - 1; h = 1 << n - 1
        return (b[0], i + (f > h or (f == h and i & 1)), 0)
    if o in (0x22, 0x28):
        if o == 0x28: b = (1 - b[0], b[1], b[2])
        if not a[1]: return b if b[1] else (a[0] & b[0], 0, 0)
        if not b[1]: return a
        # (bit 0 of either operand counts as "something is there" at most: it is left out here)
        if (a[1].bit_length() + a[2], a[1]) < (b[1].bit_length() + b[2], b[1]): a, b = b, a
        a = (a[0], a[1] & ~1, a[2]); e = min(a[2], max(b[2], a[2] - 90))
        x = (-1) ** a[0] * (a[1] << a[2] - e); y = b[1] << b[2] - e if b[2] >= e else b[1] >> e - b[2]
        v = x + (-1) ** b[0] * y
        return (int(v < 0), abs(v), e)
    if o == 0x23: return (a[0] ^ b[0], a[1] * b[1], a[2] + b[2])
    if o == 0x20: return (a[0] ^ b[0], (a[1] << 140) // (b[1] & ~1) if a[1] else 0, a[2] - b[2] - 140)
    if o == 0x04:
        from math import isqrt
        k = b[2] & 1; return (0, isqrt(b[1] << 140 + k), (b[2] - k) // 2 - 70)
    if o == 0x26:
        n = b[1] >> -b[2] if b[2] < 0 else b[1] << b[2]
        return (a[0], a[1], a[2] + (-n if b[0] else n))
    assert 0, o
KEEP = {0x22: 71, 0x28: 71, 0x23: 71, 0x20: 71, 0x04: 68}
def run(code, x, count=None):
    """x = (sign, 72-bit mantissa, exponent): the results before the last rounding, [(which, sign, integer, exponent)]"""
    import itertools
    r = {k: v for k, v in RF.items()}; r[SYM['TX']] = x
    run.r = r                                            # (for whoever wants to look at the temporaries afterwards)
    sx, src, cc, i_m, out, pc, clocks, hs, wr = x[0], x, (0, 0), 0, [], 2 * code, 30, 0, x
    run.path = []                                        # (the words looked at: tools/fpu/paths.py compares them with the unit's)
    for _ in range(400):
        run.path.append(pc); o, b, a, d, fl = prog[pc]; pc += 1
        if fl & F_BR:
            clocks += 3
            v = {'AL': 1, 'LT': cc[0], 'EQ': cc[1], 'SX': sx, 'ZB': src[1] == 0, 'XB': 0, 'NB': 0, 'Q0': i_m & 1, 'Q1': i_m >> 1 & 1, 'C0': code & 1, 'C1': code >> 1 & 1,
                 'C3': code >> 3 & 1, 'C4': code >> 4 & 1, 'C5': code >> 5 & 1,
                 'EL': wr[1] == 0 or wr[1].bit_length() + wr[2] - 1 < (fl >> 16 & 127 ^ 64) - 64, 'K0': i_m + 64 >> 7 == 0}[[k for k, v in COND.items() if v == a][0]]
            if bool(v) != bool(d): pc = labels[b]
            continue
        at = SYM[b]
        if fl & F_IDX: at |= i_m & (127 if fl & F_K else 255)
        src, A = r.get(at, (0, 0, 0)), r.get(SYM[a], (0, 0, 0))
        if fl >> 5 & 15:                                 # a polynomial's step in fixed point: the sum so far times u's mantissa, and the coefficient
            rt = fl >> 5 & 15; clocks += {R_HMUL: 9, R_HRN: 9, R_HRNL: 16}[rt]
            if rt == R_HMUL: hs = src[1]; continue
            assert A[1] >> 71 == 1
            hs = (hs * A[1] >> 72) + (src[1] >> 1); assert hs >> 72 == 0
            if rt == R_HRNL: r[SYM[d]] = wr = norm(0, hs, src[2] + 1)
            continue
        clocks += {0x20: 90, 0x04: 85, 0x23: 18, 0x01: 20, 0x38: 8, 0x26: 17}.get(o, 15)
        if o == 0x38:
            u, v = [(-1) ** n[0] * (n[1] << max(0, n[2] + 20000)) >> max(0, -n[2] - 20000) for n in (A, src)]
            cc = (u < v, u == v); continue
        if o == 0x20 and src[1] == 0: out.append(('dz' if A[1] else 'oe',) + A); return out, clocks
        v = arith(o, A, src) if not (o == 0x26 and fl & F_K) else (A[0], A[1], A[2] + (i_m + 64 >> 7))
        if o == 0x01: i_m = -v[1] if v[0] else v[1]
        if fl & (F_LAST | F_TO):
            out.append(('last' if fl & F_LAST else 'to',) + tuple(v) + (bool(fl & F_INX),))
            if fl & F_LAST: return out, clocks
            continue
        v = norm(*v, bits=KEEP.get(o, 72)) if v[1] else (v[0], 0, 0)
        assert v[1] == 0 or -60000 < v[2] + 71 + BIAS < 65000, (hex(code), o, d, v[2])
        r[SYM[d]] = wr = v
    assert 0, 'no end'

def edges(R, code, n):
    """arguments at the programs' own borders (the speed round): powers of two, the tables' entries and the middles between them, multiples
    and half multiples of the steps of the reductions, multiples of pi/2 with a small rest; each of them itself, a few units of the last
    place to either side, or 2^-k of itself to either side"""
    import mpmath
    from mpmath import mpf
    mpmath.mp.prec = 400
    name = entry[code]; hi = HI.get(name, 16383); logs = ('LOGN', 'LOG10', 'LOG2')
    step = dict(ETOX=mpmath.ln(2) / 128, ETOXM1=mpmath.ln(2) / 128, SINH=mpmath.ln(2) / 128, COSH=mpmath.ln(2) / 128, TANH=mpmath.ln(2) / 256,
                TWOTOX=mpf(1) / 128, TENTOX=mpmath.log10(2) / 128).get(name)
    cnt = 0
    while cnt < n:
        k = R.random(); s = 0 if name in logs else R.getrandbits(1)
        if k < .3: b = mpf(2) ** R.randint(-66, min(hi, 66))
        elif step is not None: b = step * (R.randint(1, 1 << R.randint(1, 21)) + R.choice((0, mpf(1) / 2)))
        elif name in logs or name == 'LOGNP1':
            b = R.choice((mpf(R.randint(128, 255)) / 128, mpf(2 * R.randint(128, 255) + 1) / 256, mpf(3) / 2)) * mpf(2) ** (R.randint(-40, 40) if k < .8 else R.randint(-2, 2))
            if name == 'LOGNP1': b = abs(b - 1); s = R.getrandbits(1)
        elif name == 'ATAN': b = R.choice((mpf(R.randint(1, 64)) / 64, mpf(2 * R.randint(0, 64) + 1) / 128)); b = 1 / b if R.getrandbits(1) else b
        elif name in ('ASIN', 'ACOS', 'ATANH'): b = R.choice((mpf(R.randint(1, 127)) / 128, mpf(2 * R.randint(0, 127) + 1) / 256, 1 - mpf(2) ** -R.randint(1, 63), mpf(1)))
        else: b = mpmath.pi / R.choice((2, 2, 4)) * R.randint(1, 1 << R.randint(1, R.choice((10, 10, 31, 62, 66)))) + R.choice((0, 1, -1)) * mpf(2) ** -R.randint(20, 64)
        c = R.random()
        if c > .55: b *= 1 + R.choice((1, -1)) * mpf(R.getrandbits(8) | 1) / 2 ** R.randint(9, 70)
        x = _mk(b * (-1) ** s)
        if x is None: continue
        s, m, e = x
        if .2 < c <= .55:
            m += R.choice((1, 2, 3, -1, -2, -3))
            if m >> 64: m >>= 1; e += 1
            elif not m >> 63: m = m << 1 | 1; e -= 1
        if (e + 63 > hi) or (name in logs and s) or (name == 'LOGNP1' and s and e + 63 >= 0) or e + 63 < -16382: continue
        cnt += 1
        yield (s, m, e)
def _mk(v):
    import mpmath
    if v == 0: return None
    e = int(mpmath.floor(mpmath.log(abs(v), 2))) - 63; m = int(mpmath.nint(abs(v) / mpmath.mpf(2) ** e))
    if m >> 64: m >>= 1; e += 1
    return (int(v < 0), m, e)
HI = dict(SINH=13, COSH=13, TANH=8, ETOXM1=13, ETOX=13, TWOTOX=13, TENTOX=12, ASIN=-1, ACOS=-1, ATANH=-1, SIN=66, COS=66, TAN=66, SINCOS=66)
def arguments(R, code, n):
    if os.environ.get('EDGES'):                         # (EDGES=1: the arguments of edges() instead)
        yield from edges(R, code, n); return
    """as T-6 asks: all exponents, near the poles and zeros, at the tables' borders, near 1 and near the multiples of pi/2"""
    import mpmath
    def mk(v):
        if v == 0: return None
        e = int(mpmath.floor(mpmath.log(abs(v), 2))) - 63; m = int(mpmath.nint(abs(v) / mpmath.mpf(2) ** e))
        if m >> 64: m >>= 1; e += 1
        return (int(v < 0), m, e)
    name = entry[code]
    hi = dict(SINH=13, COSH=13, TANH=8, ETOXM1=13, ETOX=13, TWOTOX=13, TENTOX=12, ASIN=-1, ACOS=-1, ATANH=-1, SIN=66, COS=66, TAN=66, SINCOS=66).get(name, 16383)
    for _ in range(n):
        k = R.random(); s = R.getrandbits(1) if name not in ('LOGN', 'LOG10', 'LOG2') else 0
        m = R.getrandbits(63) | 1 << 63
        if k < .2: x = (s, m, R.randint(-16445, hi) - 63)
        elif k < .6: x = (s, m, R.randint(-9, min(hi, 12)) - 63)
        elif k < .75:
            j = R.randrange(1, 200 if hi > 0 else 64); x = mk(mpmath.mpf((-1) ** s * (2 * j + 1)) / (2 * R.choice((32, 64, 128))) * (1 + mpmath.mpf(R.randint(-99, 99)) / 2 ** 62))
        elif k < .88:                                    # near 1
            d = R.getrandbits(R.randint(1, 62)) | 1; x = (s, (1 << 63) + d, -63) if R.getrandbits(1) and hi > 0 else (s, (1 << 64) - d, -64)
        elif name in ('SIN', 'COS', 'TAN', 'SINCOS'): x = mk(mpmath.pi / 2 * R.randint(1, 1 << R.randint(1, 66)))
        else: x = mk(R.randint(1, 99) * mpmath.ln(2) / R.choice((1, 32, 64)) * (-1) ** s)
        if x is None or (x[2] + 63 > hi) or (name in ('LOGN', 'LOG10', 'LOG2') and x[0]) or (name == 'LOGNP1' and x[0] and x[2] + 63 >= 0): continue
        yield x
def test(n, codes):
    import random, mpmath
    from mpmath import mpf
    mpmath.mp.prec = 400
    F = dict(SINH=mpmath.sinh, LOGNP1=lambda x: mpmath.log1p(x), ETOXM1=mpmath.expm1, TANH=mpmath.tanh, ATAN=mpmath.atan, ASIN=mpmath.asin, ATANH=mpmath.atanh, SIN=mpmath.sin, TAN=mpmath.tan,
             ETOX=mpmath.exp, TWOTOX=lambda x: mpf(2) ** x, TENTOX=lambda x: mpf(10) ** x, LOGN=mpmath.ln, LOG10=mpmath.log10, LOG2=lambda x: mpmath.log(x, 2), COSH=mpmath.cosh, ACOS=mpmath.acos, COS=mpmath.cos)
    for code in codes:
        R = random.Random(code); worst = tot = cnt = 0; at = None; ck = []
        for x in arguments(R, code, n):
            X = (x[0], x[1] << 8, x[2] - 8); v = val(X)
            res, cl = run(code, X); ck.append(cl)
            fs = [F['COS'], F['SIN']] if code >= 0x30 else [F[entry[code]]]
            for rr, fn in zip(res, fs):
                mpmath.mp.prec = 400 if abs(v) > mpf(2) ** -200 else 400 + 2 * 17000
                ref = fn(v); got = (-1) ** rr[1] * mpf(rr[2]) * mpf(2) ** rr[3]
                if ref == 0: assert got == 0; continue
                u = float(abs(got - ref) / mpf(2) ** (int(mpmath.floor(mpmath.log(abs(ref), 2))) - 63)); mpmath.mp.prec = 400
                tot += u; cnt += 1
                if u > worst: worst, at = u, v
        print('$%02X %-7s %7d arguments: error before the last rounding: worst %.3f, mean %.4f units of extended (worst at %s); clocks %d to %d, mean %d'
              % (code, entry[code], cnt, worst, tot / max(cnt, 1), mpmath.nstr(at, 12), min(ck), max(ck), sum(ck) / len(ck)), flush=True)
        test.bad |= worst > 0.6                          # (FATANH's 0.5 is the largest; below 1 a result is at most one unit from the rounded one)
test.bad = False
if __name__ == '__main__':
    print('%d words, %d numbers in the register file' % (len(prog), len(RF)))
    if sys.argv[1:2] == ['test']:
        test(int(sys.argv[2]) if len(sys.argv) > 2 else 2000, [int(a, 16) for a in sys.argv[3:]] or sorted(CODES.values()))
        if test.bad: sys.exit('an error above 0.6 units')
