#!/usr/bin/env python3
"""Tests of tools/fpu/fpu_model.py, the integer reference model of the FPU (tests/FPU_TEST_PLAN.md, T-1 to T-4, T-9).

Three sources of expected values, none of them the model:
  - tables typed in by hand from docs/spec/fpu-instr.md and docs/spec/fpu-model.md;
  - the worked examples of docs/spec/fpu-model.md, as literals;
  - an independent exact method with fractions.Fraction (the ref_ functions below).
At the end the model's source is broken on purpose, one line at a time, and the same tests must notice.

Usage:  python3 tools/fpu/test_fpu_model.py [scale]        scale 1 is the default amount of random cases
The transcendental groups need mpmath (see the heading of tools/fpu/method_model.py); without it they are skipped, and said so.
Exit status 1 on any failure.
"""
import os
import random
import sys
import time
import types
from fractions import Fraction as F
from math import isqrt

HERE = os.path.dirname(os.path.abspath(__file__))
MODEL = os.path.join(HERE, 'fpu_model.py')
try:
    import mpmath                                   # only to know whether transc() can run; never used here
except ImportError:
    mpmath = None

RN, RZ, RM, RP = 0, 1, 2, 3
MODES = (RN, RZ, RM, RP)
PX, PS, PD = 0, 1, 2
SNAN, OPERR, OVFL, UNFL, DZ, INEX2, INEX1 = 0x40, 0x20, 0x10, 0x08, 0x04, 0x02, 0x01
FMOVE, FINT, FINTRZ, FSQRT, FABS, FNEG, FGETEXP, FGETMAN = 0x00, 0x01, 0x03, 0x04, 0x18, 0x1A, 0x1E, 0x1F
FDIV, FMOD, FADD, FMUL, FSGLDIV, FREM, FSCALE, FSGLMUL, FSUB, FCMP, FTST = (
    0x20, 0x21, 0x22, 0x23, 0x24, 0x25, 0x26, 0x27, 0x28, 0x38, 0x3A)
MONADIC = (FMOVE, FINT, FINTRZ, FSQRT, FABS, FNEG, FGETEXP, FGETMAN)
DYADIC = (FDIV, FMOD, FADD, FMUL, FSGLDIV, FREM, FSCALE, FSGLMUL, FSUB)
TRANSC = (0x02, 0x06, 0x08, 0x09, 0x0A, 0x0C, 0x0D, 0x0E, 0x0F, 0x10, 0x11, 0x12, 0x14, 0x15, 0x16, 0x19, 0x1C, 0x1D)


def cr(prec=PX, mode=RN, enable=0):
    return enable << 8 | prec << 6 | mode << 4


ALLCR = [cr(p, m) for p in (PX, PS, PD) for m in MODES]


# ------------------------------------------------------------------ bookkeeping
class FirstFailure(Exception):
    pass


class Tally:
    def __init__(self, stop=False):
        self.stop, self.group, self.counts, self.notes = stop, '', {}, []

    def start(self, group):
        self.group = group
        self.counts.setdefault(group, [0, 0])

    def eq(self, what, got, want):
        c = self.counts[self.group]
        c[0] += 1
        if got != want:
            c[1] += 1
            if self.stop:
                raise FirstFailure(self.group)
            if c[1] <= 5:
                print(f'  FAIL {self.group}: {what() if callable(what) else what}\n    got  {show(got)}\n    want {show(want)}')


def show(x):
    if isinstance(x, (bytes, bytearray)):
        return '$' + x.hex().upper()
    if isinstance(x, tuple):
        return '(' + ', '.join(show(i) for i in x) + ')'
    if isinstance(x, int) and not isinstance(x, bool):
        return f'${x >> 64:04X}/{x & (1 << 64) - 1:016X}' if x >> 32 else f'${x:X}'
    return repr(x)


# ------------------------------------------------------------------ the independent exact method
def pow2(e):
    return F(1 << e) if e >= 0 else F(1, 1 << -e)


def log2floor(a):
    e = a.numerator.bit_length() - a.denominator.bit_length()
    return e if a >= pow2(e) else e - 1


def enc(v, neg=None):
    """The register pattern of an exact value; fails if it does not fit."""
    if neg is None:
        neg = v < 0
    a, s = abs(v), int(neg) << 79
    if a == 0:
        return s
    e = log2floor(a)
    if e < -16383:
        field, mant = 0, a * pow2(16446)
    else:
        field, mant = e + 16383, a * pow2(63 - e)
    assert mant.denominator == 1 and field < 0x7FFF, 'not an extended number'
    return s | field << 64 | mant.numerator


INF, NANV = 0x7FFF << 64, 0x7FFF << 64 | (1 << 64) - 1
SIGN = 1 << 79
LARGEST = {PX: 0x7FFE << 64 | (1 << 64) - 1, PS: 0x407E << 64 | 0xFFFFFF0000000000, PD: 0x43FE << 64 | 0xFFFFFFFFFFFFF800}
FORM = {PX: (64, -16383, 16383), PS: (24, -126, 127), PD: (53, -1022, 1023), 'SGL': (24, -16383, 16383)}


def dec(v):
    """Value of a finite register pattern: the mantissa weighs 2^(field - 16383 - 63) for every field, 0 included."""
    return (-1 if v & SIGN else 1) * (v & (1 << 64) - 1) * pow2((v >> 64 & 0x7FFF) - 16446)


def ref_up(mode, neg, n, r, q):
    return bool(r) and (2 * r > q or 2 * r == q and n % 2 == 1 if mode == RN else mode == (RM if neg else RP))


def ref_round(v, prec, mode):
    """(pattern, flags) of the exact non-zero value v delivered to FPn."""
    p, emin, emax = FORM[prec]
    a, neg, exc = abs(v), v < 0, 0
    e = log2floor(a)
    if e < emin:
        exc |= UNFL
    q = pow2(max(e, emin) - p + 1)
    n = a // q
    r = a - n * q
    up = ref_up(mode, neg, n, r, q)
    if r:
        exc |= INEX2
    res = (n + up) * q
    if prec == 'SGL' and up and a < pow2(-16446):
        res = pow2(-16446)
    if res >= pow2(emax + 1):
        exc |= OVFL
        big = LARGEST[PX if prec == 'SGL' else prec]
        val = INF if mode == RN or mode == (RM if neg else RP) else big
        return val | int(neg) << 79, exc
    return enc(res, neg), exc


def ref_int(v, mode):
    n = abs(v) // 1
    r = abs(v) - n
    n += ref_up(mode, v < 0, n, r, 1)
    return (-n if v < 0 else n), bool(r)


def ref_sqrt(v, prec, mode):
    """Correctly rounded root of v > 0 by comparing squares."""
    p, emin, emax = FORM[prec]
    e = log2floor(v) // 2
    q = pow2(max(e, emin) - p + 1)
    t = v / (q * q)
    n = isqrt(t.numerator // t.denominator)
    exact = n * n == t
    up = not exact and (mode == RP or mode == RN and (2 * n + 1) ** 2 < 4 * t)
    exc = (UNFL if e < emin else 0) | (0 if exact else INEX2)
    res = (n + up) * q
    if res >= pow2(emax + 1):
        return (INF if mode in (RN, RP) else LARGEST[prec]), exc | OVFL
    return enc(res, False), exc


def cc_of(val):
    n, e, m = val >> 79, val >> 64 & 0x7FFF, val & (1 << 64) - 1
    if e == 0x7FFF:
        return n << 3 | (1 if m << 1 & (1 << 64) - 1 else 2)
    return n << 3 | (0 if m else 4)


def cut24(v):
    q = pow2(log2floor(abs(v)) - 23)
    return (abs(v) // q) * q * (1 if v > 0 else -1)


def ref_op(code, dst, src, fpcr):
    """(val, cc, exc, quot) for finite operands; a zero source of the divisions is left to the tables."""
    mode, prec = fpcr >> 4 & 3, fpcr >> 6 & 3
    d, s, sd, ss = dec(dst), dec(src), dst >> 79, src >> 79
    quot, exc, neg0 = None, 0, None
    if code == FMOVE:
        v, neg0 = s, ss
    elif code == FABS:
        v, neg0 = abs(s), 0
    elif code == FNEG:
        v, neg0 = -s, 1 - ss
    elif code in (FINT, FINTRZ):
        v, lost = ref_int(s, mode if code == FINT else RZ)
        v, exc, neg0 = F(v), INEX2 if lost else 0, ss
    elif code == FGETEXP:
        v, neg0 = (F(log2floor(abs(s))), 0) if s else (s, ss)
    elif code == FGETMAN:
        v, neg0 = (s / pow2(log2floor(abs(s))) if s else s), ss
    elif code == FSQRT:
        if s == 0:
            return src, cc_of(src & SIGN), 0, None
        if s < 0:
            return NANV, 1, OPERR, None
        val, exc = ref_sqrt(s, prec, mode)
        return val, cc_of(val), exc, None
    elif code in (FADD, FSUB):
        b, sb = (s, ss) if code == FADD else (-s, 1 - ss)
        v = d + b
        neg0 = sd if d == 0 and b == 0 and sd == sb else int(mode == RM)
    elif code in (FMUL, FSGLMUL):
        if code == FSGLMUL and d and s:
            d, s, prec = cut24(d), cut24(s), 'SGL'
        v, neg0 = d * s, sd ^ ss
    elif code in (FDIV, FSGLDIV):
        if code == FSGLDIV and d:
            d, s, prec = cut24(d), cut24(s), 'SGL'
        v, neg0 = d / s, sd ^ ss
    elif code in (FMOD, FREM):
        n, _ = ref_int(abs(d) / abs(s), RZ if code == FMOD else RN)
        v, neg0 = d - (s * n if sd == ss else -s * n), sd
        quot = (sd ^ ss) << 7 | int(n % 128)
    elif code == FSCALE:
        n, _ = ref_int(s, RZ)
        n = int(n)
        neg0 = sd
        if d and abs(n) >= 1 << 14:
            v = d * pow2(40000) if n > 0 else d * pow2(-40000)
        else:
            v = d * pow2(n) if d else d
    elif code == FCMP:
        return None, ((8 if d < s else 0) if d != s else 4 | sd << 3), 0, None
    elif code == FTST:
        return None, (4 if s == 0 else 0) | ss << 3, 0, None
    if v == 0:
        val = neg0 << 79
    else:
        val, x = ref_round(v, prec, mode)
        exc |= x
    return val, cc_of(val), exc, quot


# ------------------------------------------------------------------ operands
def num(text):
    """'+0', '-0', '+inf', '-inf', 'NAN', or an exact decimal or fraction."""
    fixed = {'+0': 0, '-0': SIGN, '+inf': INF, '-inf': INF | SIGN, 'NAN': NANV}
    return fixed[text] if text in fixed else enc(F(text))


def near(text):
    return ref_round(F(text), PX, RN)[0]


def hx(text):
    return bytes.fromhex(text.replace(' ', ''))


def reg(text):
    """'$3FFF/8000000000000000' or the 12-byte memory image -> register pattern."""
    t = text.replace(' ', '').replace('/', '').replace('$', '')
    return int(t, 16) if len(t) == 20 else int(t[:4] + t[8:], 16)


def mem(v):
    return (v >> 64).to_bytes(2, 'big') + b'\0\0' + (v & (1 << 64) - 1).to_bytes(8, 'big')


# ------------------------------------------------------------------ T-4: special operands, typed in from fpu-instr.md
# Columns: source +in range, -in range, +0, -0, +inf, -inf.  In range is 3 for FPn and 2 for the source.
# 'z' is the zero of note (1): +0 in RN, RZ, RP and -0 in RM.  '!' NAN with OPERR.  '+D' '-D' infinity with DZ.
COLS = ('2', '-2', '+0', '-0', '+inf', '-inf')
ROWS = ('3', '-3', '+0', '-0', '+inf', '-inf')
MULT = '''6 -6 +0 -0 +inf -inf
          -6 6 -0 +0 -inf +inf
          +0 -0 +0 -0 ! !
          -0 +0 -0 +0 ! !
          +inf -inf ! ! +inf -inf
          -inf +inf ! ! -inf +inf'''
DIVT = '''1.5 -1.5 +D -D +0 -0
          -1.5 1.5 -D +D -0 +0
          +0 -0 ! ! +0 -0
          -0 +0 ! ! -0 +0
          +inf -inf +inf -inf ! !
          -inf +inf -inf +inf ! !'''
TABLES = {
    FADD: '''5 1 3 3 +inf -inf
             -1 -5 -3 -3 +inf -inf
             2 -2 +0 z +inf -inf
             2 -2 z -0 +inf -inf
             +inf +inf +inf +inf +inf !
             -inf -inf -inf -inf ! -inf''',
    FSUB: '''1 5 3 3 -inf +inf
             -5 -1 -3 -3 -inf +inf
             -2 2 z +0 -inf +inf
             -2 2 -0 z -inf +inf
             +inf +inf +inf +inf ! +inf
             -inf -inf -inf -inf -inf !''',
    FMUL: MULT, FSGLMUL: MULT, FDIV: DIVT, FSGLDIV: DIVT,
    FMOD: '''1 1 ! ! 3 3
             -1 -1 ! ! -3 -3
             +0 +0 ! ! +0 +0
             -0 -0 ! ! -0 -0
             ! ! ! ! ! !
             ! ! ! ! ! !''',
    FREM: '''-1 -1 ! ! 3 3
             1 1 ! ! -3 -3
             +0 +0 ! ! +0 +0
             -0 -0 ! ! -0 -0
             ! ! ! ! ! !
             ! ! ! ! ! !''',
    FSCALE: '''12 0.75 3 3 ! !
               -12 -0.75 -3 -3 ! !
               +0 +0 +0 +0 ! !
               -0 -0 -0 -0 ! !
               +inf +inf +inf +inf ! !
               -inf -inf -inf -inf ! !''',
}
# Quotient bytes of the same cells; '.' = left alone.
QUOTS = {
    FMOD: '''01 81 . . 00 80
             81 01 . . 80 00
             00 80 . . 00 80
             80 00 . . 80 00
             . . . . . .
             . . . . . .''',
    FREM: '''02 82 . . 00 80
             82 02 . . 80 00
             00 80 . . 00 80
             80 00 . . 80 00
             . . . . . .
             . . . . . .''',
}
# FCMP: the condition codes that are set (bits N Z I NAN; '-' none).  3 against 2, then the like cells by themselves.
CMPT = '''- - - - N -
          N N N N N -
          N - Z Z N -
          N - NZ NZ N -
          - - - - Z -
          N N N N N NZ'''
CMPX = [('2', '3', 'N'), ('3', '2', '-'), ('3', '3', 'Z'), ('-3', '-2', 'N'), ('-2', '-3', '-'), ('-3', '-3', 'NZ')]
# Monadic: results for +2.25, -2.25, +0, -0, +inf, -inf.  FSQRT, FGETEXP, FGETMAN use the same operands.
MONO_IN = ('2.25', '-2.25', '+0', '-0', '+inf', '-inf')
MONO = {
    FABS: '2.25 2.25 +0 +0 +inf +inf', FNEG: '-2.25 2.25 -0 +0 -inf +inf', FSQRT: '1.5 ! +0 -0 +inf !',
    FINTRZ: '2 -2 +0 -0 +inf -inf', FGETEXP: '1 1 +0 -0 ! !', FGETMAN: '1.125 -1.125 +0 -0 ! !',
    FMOVE: '2.25 -2.25 +0 -0 +inf -inf'}
FINTT = {RN: '2 -2 +0 -0 +inf -inf', RZ: '2 -2 +0 -0 +inf -inf', RM: '2 -3 +0 -0 +inf -inf', RP: '3 -2 +0 -0 +inf -inf'}
TSTT = '- N Z NZ I NI'
# Transcendentals: +0, -0, +inf, -inf.  'p' +pi/2, 'n' -pi/2, 'P' pi (all inexact).  Then single further points.
TRTAB = {
    0x0E: '+0 -0 ! !', 0x1D: '1 1 ! !', 0x0F: '+0 -0 ! !', 0x0C: '+0 -0 ! !', 0x1C: 'p p ! !', 0x0A: '+0 -0 p n',
    0x02: '+0 -0 +inf -inf', 0x19: '1 1 +inf +inf', 0x09: '+0 -0 1 -1', 0x0D: '+0 -0 ! !',
    0x10: '1 1 +inf +0', 0x08: '+0 -0 +inf -1', 0x11: '1 1 +inf +0', 0x12: '1 1 +inf +0',
    0x14: '-D -D +inf !', 0x15: '-D -D +inf !', 0x16: '-D -D +inf !', 0x06: '+0 -0 +inf !'}
TRPOINT = [(0x0C, '1', 'p'), (0x0C, '-1', 'n'), (0x0C, '1.5', '!'), (0x0C, '-1.5', '!'),
           (0x1C, '1', '+0'), (0x1C, '-1', 'P'), (0x1C, '1.5', '!'), (0x1C, '-1.5', '!'),
           (0x0D, '1', '+D'), (0x0D, '-1', '-D'), (0x0D, '1.5', '!'), (0x0D, '-1.5', '!'),
           (0x14, '1', '+0'), (0x15, '1', '+0'), (0x16, '1', '+0'), (0x14, '-2', '!'), (0x15, '-2', '!'), (0x16, '-2', '!'),
           (0x06, '-1', '-D'), (0x06, '-1.5', '!')]
# pi and pi/2 by precision: mantissa in RN, RZ/RM and RP of the positive value (pi in fpu-model.md 3.3 and fpu-instr.md 4).
PIMANT = {PX: (0xC90FDAA22168C235, 0xC90FDAA22168C234, 0xC90FDAA22168C235),
          PD: (0xC90FDAA22168C000, 0xC90FDAA22168C000, 0xC90FDAA22168C800),
          PS: (0xC90FDB0000000000, 0xC90FDA0000000000, 0xC90FDB0000000000)}


def cell(text, mode, prec=PX):
    """A table cell -> (pattern, flags)."""
    if text == '!':
        return NANV, OPERR
    if text in ('+D', '-D'):
        return num(text[0] + 'inf'), DZ
    if text == 'z':
        return (SIGN if mode == RM else 0), 0
    if text in ('p', 'n', 'P'):
        near_, low, high = PIMANT[prec]
        m = {RN: near_, RZ: low, RM: high if text == 'n' else low, RP: low if text == 'n' else high}[mode]
        return (SIGN if text == 'n' else 0) | (0x4000 if text == 'P' else 0x3FFF) << 64 | m, INEX2
    return num(text), 0


CCBITS = {'-': 0, 'N': 8, 'Z': 4, 'NZ': 12, 'I': 2, 'NI': 10}


def check_special(t, name, run, val, exc, quot, fpcr):
    """With the traps off, with every other trap on, and with the matching trap on (nothing is written then)."""
    t.eq(name, tuple(run(fpcr)), (val, cc_of(val), exc, quot))
    t.eq(name, tuple(run(fpcr | (~exc & 0xFF) << 8)), (val, cc_of(val), exc, quot))
    for bit in (SNAN, OPERR, DZ):
        if exc & bit:
            t.eq(name, tuple(run(fpcr | bit << 8)), (None, None, exc, None))
    for bit in (INEX2, INEX1):
        if exc & bit and not exc & (SNAN | OPERR | DZ):
            t.eq(name, tuple(run(fpcr | bit << 8)), (val, cc_of(val), exc, quot))


def g_special(M, t, scale):
    t.start('T-4 special operands, dyadic')
    for code, text in TABLES.items():
        cells = [line.split() for line in text.splitlines()]
        quots = [line.split() for line in QUOTS[code].splitlines()] if code in QUOTS else None
        for r, dst in enumerate(ROWS):
            for c, src in enumerate(COLS):
                q = None if quots is None or quots[r][c] == '.' else int(quots[r][c], 16)
                for fpcr in ALLCR:
                    val, exc = cell(cells[r][c], fpcr >> 4 & 3)
                    check_special(t, f'${code:02X} {dst} op {src} FPCR ${fpcr:X}',
                                  lambda f: M.op(code, num(dst), num(src), f), val, exc, q, fpcr)
    t.start('T-4 special operands, FCMP and FTST')
    for r, line in enumerate(CMPT.splitlines()):
        for c, want in enumerate(line.split()):
            for fpcr in ALLCR:
                t.eq(f'FCMP {ROWS[r]},{COLS[c]}', tuple(M.op(FCMP, num(ROWS[r]), num(COLS[c]), fpcr | 0xFF00)),
                     (None, CCBITS[want], 0, None))
    for dst, src, want in CMPX:
        t.eq(f'FCMP {dst},{src}', tuple(M.op(FCMP, num(dst), num(src), 0)), (None, CCBITS[want], 0, None))
    for src, want in zip(MONO_IN, TSTT.split()):
        t.eq(f'FTST {src}', tuple(M.op(FTST, NANV, num(src), 0xFF50)), (None, CCBITS[want], 0, None))
    t.start('T-4 special operands, monadic')
    for fpcr in ALLCR:
        mode = fpcr >> 4 & 3
        for code, line in list(MONO.items()) + [(FINT, FINTT[mode])]:
            for i, text in enumerate(line.split()):
                val, exc = cell(text, mode)
                if code in (FINT, FINTRZ) and i < 2:
                    exc = INEX2
                check_special(t, f'${code:02X} {MONO_IN[i]} FPCR ${fpcr:X}',
                              lambda f: M.op(code, 12345, num(MONO_IN[i]), f), val, exc, None, fpcr)


# fpu-model.md 4.2.  q, s: quiet, signalling; n: not a NAN.  Result: S source, D destination (always quieted); flag.
NANTAB = [('q', 'n', 'S', 0), ('s', 'n', 'S', 1), ('n', 'q', 'D', 0), ('n', 's', 'D', 1), ('q', 'q', 'D', 0),
          ('s', 'q', 'D', 1), ('q', 's', 'D', 1), ('s', 's', 'D', 1)]


def g_nans(M, t, scale):
    t.start('NAN selection, 4.2')
    sq = [0x7FFF << 64 | 0xC00000000000AAAB, 0xFFFF << 64 | 0x7123456789ABCDEF]
    ss = [0x7FFF << 64 | 0x800000000000BBBD, 0xFFFF << 64 | 0x2123456789ABCDEF, 0xFFFF << 64 | 1]
    dq = [0x7FFF << 64 | 0xD00000000000CCCD, 0xFFFF << 64 | 0x41111111DDDDDDDD]
    ds = [0x7FFF << 64 | 0x900000000000EEEF, 0xFFFF << 64 | 0x31111111FFFFFFFF]
    others = [num(x) for x in ('3', '-3', '+0', '-0', '+inf', '-inf')]
    quiet = 1 << 62
    for src_kind, dst_kind, who, flag in NANTAB:
        for s in {'q': sq, 's': ss, 'n': others}[src_kind]:
            for d in {'q': dq, 's': ds, 'n': others}[dst_kind]:
                val = (s if who == 'S' else d) | quiet
                exc = SNAN if flag else 0
                for fpcr in (0, 0x50, 0xA0, 0x30):
                    for code in DYADIC:
                        check_special(t, f'${code:02X} dst {show(d)} src {show(s)}', lambda f: M.op(code, d, s, f),
                                      val, exc, None, fpcr)
                    t.eq('FCMP', tuple(M.op(FCMP, d, s, fpcr)), (None, cc_of(val), exc, None))
                    t.eq('FCMP SNAN on', tuple(M.op(FCMP, d, s, fpcr | 0x4000)), (None, None if flag else cc_of(val), exc, None))
                if src_kind != 'n':                                     # one operand: FPn is not looked at
                    for code in MONADIC:
                        check_special(t, f'${code:02X} src {show(s)} FPn {show(d)}', lambda f: M.op(code, d, s, f),
                                      s | quiet, SNAN if src_kind == 's' else 0, None, 0)
                    t.eq('FTST', tuple(M.op(FTST, d, s, 0)), (None, cc_of(s), SNAN if src_kind == 's' else 0, None))
    # A NAN together with an inexact packed source: INEX1 and nothing else.
    t.eq('NAN + 7E-1.P', tuple(M.op(FDIV, dq[0], hx('40010007 00000000 00000000'), 0, 'P')), (dq[0], 1, INEX1, None))


# ------------------------------------------------------------------ the worked examples of fpu-model.md
def g_examples_in(M, t, scale):
    t.start('examples 2 to 4: formats and input')
    for fmt, data, want in [
            ('B', '64', '$4005 0000 C8000000 00000000'), ('B', 'FF', '$BFFF 0000 80000000 00000000'),
            ('L', '80000000', '$C01E 0000 80000000 00000000'), ('W', '8000', '$C00E 0000 80000000 00000000'),
            ('B', '00', '$0000 0000 00000000 00000000'), ('W', 'FFFF', '$BFFF 0000 80000000 00000000')]:
        t.eq(f'{fmt} ${data}', M.op(FMOVE, 0, hx(data), 0, fmt).val, reg(want))
    # 3.3, limits: pattern = exact value, in and out.
    for fmt, pattern, value in [
            ('S', '7F7FFFFF', (2 - pow2(-23)) * pow2(127)), ('S', '00800000', pow2(-126)),
            ('S', '007FFFFF', (1 - pow2(-23)) * pow2(-126)), ('S', '00000001', pow2(-149)),
            ('D', '7FEFFFFFFFFFFFFF', (2 - pow2(-52)) * pow2(1023)), ('D', '0010000000000000', pow2(-1022)),
            ('D', '0000000000000001', pow2(-1074)),
            ('X', '7FFE0000FFFFFFFFFFFFFFFF', (2 - pow2(-63)) * pow2(16383)), ('X', '000000008000000000000000', pow2(-16383)),
            ('X', '000000007FFFFFFFFFFFFFFF', (1 - pow2(-63)) * pow2(-16383)), ('X', '000000000000000000000001', pow2(-16446))]:
        r = M.op(FMOVE, 0, hx(pattern), 0, fmt)
        t.eq(f'{fmt} ${pattern} in', dec(r.val), value)
        tiny = value < pow2({'S': -126, 'D': -1022, 'X': -16383}[fmt])
        t.eq(f'{fmt} ${pattern} in, flags', r.exc, UNFL if tiny and fmt == 'X' else 0)
        t.eq(f'{fmt} ${pattern} out', M.store(fmt, enc(value), 0), (hx(pattern), UNFL if tiny else 0))
    for value, s, d, x in [
            ('1', '3F800000', '3FF0000000000000', '3FFF0000 80000000 00000000'),
            ('-2', 'C0000000', 'C000000000000000', 'C0000000 80000000 00000000'),
            ('-0.75', 'BF400000', 'BFE8000000000000', 'BFFE0000 C0000000 00000000'),
            ('100', '42C80000', '4059000000000000', '40050000 C8000000 00000000')]:
        for fmt, p in (('S', s), ('D', d), ('X', x)):
            t.eq(f'{value} as {fmt}', M.store(fmt, num(value), 0), (hx(p), 0))
            t.eq(f'{value} from {fmt}', M.op(FMOVE, 0, hx(p), 0, fmt).val, num(value))
    for x, s, d in [('3FFB0000 CCCCCCCC CCCCCCCD', '3DCCCCCD', '3FB999999999999A'),
                    ('40000000 C90FDAA2 2168C235', '40490FDB', '400921FB54442D18')]:
        t.eq(x, M.store('S', reg(x), 0), (hx(s), INEX2))
        t.eq(x, M.store('D', reg(x), 0), (hx(d), INEX2))
    for x, want, exc in [('40050000 19000000 00000000', '$4002/C800000000000000', 0),
                         ('00010000 20000000 00000000', '$0000/4000000000000000', UNFL),
                         ('40051234 80000000 00000000', '$4005/8000000000000000', 0)]:
        t.eq(x, tuple(M.op(FMOVE, 0, hx(x), 0, 'X'))[::2], (reg(want), exc))
    t.eq('unnormalized zero', tuple(M.op(FMOVE, 0, hx('C0051234 00000000 00000000'), 0)), (SIGN, 12, 0, None))
    t.eq('infinity with j', tuple(M.op(FMOVE, 0, hx('FFFF1234 80000000 00000000'), 0)), (INF | SIGN, 10, 0, None))
    # 4.3
    sn = reg('$7FFF/8123456789ABCDEF')
    for fmt, want in (('X', '7FFF0000 C1234567 89ABCDEF'), ('S', '7FC12345'), ('D', '7FF82468 ACF13579'), ('W', 'C123'),
                      ('B', 'C1'), ('L', 'C1234567')):
        t.eq(f'signalling NAN to {fmt}', M.store(fmt, sn, 0), (hx(want), SNAN))
    t.eq('signalling NAN to P', M.store('P', sn, 0, 3), (hx('7FFF0000 C1234567 89ABCDEF'), SNAN))
    t.eq('signalling S', tuple(M.op(FMOVE, 0, hx('7F812345'), 0, 'S')), (reg('$7FFF/C123450000000000'), 1, SNAN, None))
    t.eq('signalling D', tuple(M.op(FMOVE, 0, hx('FFF0000000000001'), 0, 'D')), (reg('$FFFF/C000000000000800'), 9, SNAN, None))
    for fmt, want in (('B', 'FF'), ('W', 'FFFF'), ('L', 'FFFFFFFF')):
        t.eq('quiet NAN to ' + fmt, M.store(fmt, NANV, 0), (hx(want), OPERR))
    for fmt, want in (('S', '7FFFFFFF'), ('D', '7FFFFFFF FFFFFFFF'), ('X', '7FFF0000 FFFFFFFF FFFFFFFF')):
        t.eq('quiet NAN to ' + fmt, M.store(fmt, NANV, 0), (hx(want), 0))


def g_examples_round(M, t, scale):
    t.start('examples 5 and 6: rounding and range')
    tenth = {PS: ('CCCCCD0000000000', 'CCCCCC0000000000'), PD: ('CCCCCCCCCCCCD000', 'CCCCCCCCCCCCC800'),
             PX: ('CCCCCCCCCCCCCCCD', 'CCCCCCCCCCCCCCCC')}
    table = {PS: '0 1 1 0 0 1', PD: '0 1 1 0 0 1', PX: '0 1 1 0 0 1'}       # RN RZ +RM +RP -RM -RP; 0 = the upper value
    for prec, line in table.items():
        for (mode, neg), i in zip([(RN, 0), (RZ, 0), (RM, 0), (RP, 0), (RM, 1), (RP, 1)], line.split()):
            want = (0xBFFB if neg else 0x3FFB) << 64 | int(tenth[prec][int(i)], 16)
            r = M.op(FDIV, num('-1' if neg else '1'), num('10'), cr(prec, mode))
            t.eq(f'1/10 prec {prec} mode {mode} neg {neg}', tuple(r), (want, 8 * neg, INEX2, None))
    v = enc(1 + pow2(-24)), enc(pow2(-70))
    once = M.op(FADD, *v, cr(PS)).val
    t.eq('5.4 rounded once', M.store('S', once, 0), (hx('3F800001'), 0))
    twice = M.op(FADD, *v, cr(PX)).val
    t.eq('5.4 through extended', twice, reg('$3FFF/8000008000000000'))
    t.eq('5.4 rounded twice', M.store('S', twice, 0), (hx('3F800000'), INEX2))
    # 6.2: (value, RND, where, delivered, UNFL, INEX2)
    a = pow2(-126) * (1 - pow2(-30))
    for value, mode, want, exc in [(pow2(-130), RN, '00080000', UNFL), (a, RN, '00800000', UNFL | INEX2),
                                   (a, RZ, '007FFFFF', UNFL | INEX2), (3 * pow2(-151), RN, '00000001', UNFL | INEX2),
                                   (pow2(-200), RN, '00000000', UNFL | INEX2), (pow2(-200), RZ, '00000000', UNFL | INEX2),
                                   (pow2(-200), RM, '00000000', UNFL | INEX2), (pow2(-200), RP, '00000001', UNFL | INEX2),
                                   (-pow2(-200), RN, '80000000', UNFL | INEX2), (-pow2(-200), RZ, '80000000', UNFL | INEX2),
                                   (-pow2(-200), RM, '80000001', UNFL | INEX2), (-pow2(-200), RP, '80000000', UNFL | INEX2)]:
        t.eq(f'6.2 store {log2floor(abs(value))} mode {mode}', M.store('S', enc(value), cr(PX, mode)), (hx(want), exc))
        t.eq('6.2 AEXC', M.aexc(exc), 5 if exc & INEX2 else 0)
    t.eq('6.2 2^-130 PREC=S', tuple(M.op(FMOVE, 0, enc(pow2(-130)), cr(PS))), (reg('$3F7D/8000000000000000'), 0, UNFL, None))
    t.eq('6.2 2^-16384', tuple(M.op(FMUL, enc(pow2(-16383)), num('0.5'), 0)), (reg('$0000/4000000000000000'), 0, UNFL, None))
    t.eq('6.2 1.5 x 2^-16383', tuple(M.op(FMUL, enc(pow2(-16383)), num('1.5'), 0)), (reg('$0000/C000000000000000'), 0, 0, None))
    for prec, want in ((PS, '$3F6A/8000000000000000'), (PD, '$3BCD/8000000000000000'), (PX, '$0000/0000000000000001')):
        r = M.op(FMUL, enc(pow2(-16000)), enc(pow2(-16000)), cr(prec, RP))
        t.eq('smallest denormalized', tuple(r), (reg(want), 0, UNFL | INEX2, None))
        r = M.op(FMUL, enc(pow2(-16000)), enc(-pow2(-16000)), cr(prec, RP))
        t.eq('lost, negative, RP', tuple(r), (SIGN, 12, UNFL | INEX2, None))
    # 6.3
    big = {PS: '$407E/FFFFFF0000000000', PD: '$43FE/FFFFFFFFFFFFF800', PX: '$7FFE/FFFFFFFFFFFFFFFF'}
    for code, precs in ((FMUL, (PS, PD, PX)), (FSGLMUL, (PX,))):
        for prec in precs:
            for mode, pos, neg in ((RN, 'i', 'i'), (RZ, 'l', 'l'), (RM, 'l', 'i'), (RP, 'i', 'l')):
                for sign, which in ((0, pos), (SIGN, neg)):
                    want = sign | (INF if which == 'i' else reg(big[prec]))
                    r = M.op(code, enc(pow2(10000)) | sign, enc(pow2(10000)), cr(prec, mode))
                    t.eq(f'overflow ${code:X} prec {prec} mode {mode}', tuple(r)[::2], (want, OVFL))
    t.eq('2^200 PREC=S', (M.op(FMOVE, 0, enc(pow2(200)), cr(PS)).exc, M.aexc(OVFL)), (OVFL, 0b01001))
    for mode, want, exc in ((RN, '7F800000', OVFL | INEX2), (RZ, '7F7FFFFF', INEX2)):
        t.eq('2^128 - 2^103', M.store('S', enc(pow2(128) - pow2(103)), cr(PX, mode)), (hx(want), exc))
    for mode, want in ((RN, '7FF0000000000000'), (RZ, '7FEFFFFFFFFFFFFF')):
        t.eq('2^2000 to D', M.store('D', enc(pow2(2000)), cr(PS, mode)), (hx(want), OVFL))
    t.eq('7.3', tuple(M.op(FMOVE, 0, hx('7FFFFFFF'), cr(PS), 'L')), (reg('$401E/8000000000000000'), 0, INEX2, None))


INTEX = {'2.5': '2 2 2 3', '3.5': '4 3 3 4', '-2.5': '-2 -2 -3 -2', '0.1': '0 0 0 1', '-0.1': '0 0 -1 0',
         '127.5': '127! 127 127 127!', '127.49': '127 127 127 127!', '-128.5': '-128 -128 -128! -128',
         '-128.51': '-128! -128 -128! -128'}
PACKIN = [('00000001 00000000 00000000', '3FFF 0000 80000000 00000000', 0),
          ('00000001 50000000 00000000', '3FFF 0000 C0000000 00000000', 0),
          ('40010007 00000000 00000000', '3FFE 0000 B3333333 33333333', 1),
          ('80240006 02300000 00000000', 'C051 0000 9F6D6F7E ED4B18CC', 0),
          ('00270001 00000000 00000000', '4058 0000 CECB8F27 F4200F3A', 0),
          ('00280001 00000000 00000000', '405C 0000 813F3978 F8940984', 1),
          ('09990009 99999999 99999999', '4CF8 0000 F38DB1F9 DD3DAB56', 1),
          ('49990001 00000000 00000000', '3308 0000 A82D35EA D2C59981', 1),
          ('0000000A 00000000 00000000', '4002 0000 A0000000 00000000', 0),
          ('0FFF0001 00000000 00000000', '559A 0000 80EA4726 CF1AFD39', 1),
          ('7FFF0000 00000000 00000000', '7FFF 0000 00000000 00000000', 0),
          ('FFFF0009 00000000 00000000', 'FFFF 0000 00000000 00000000', 0),       # d16 is ignored
          ('80000000 00000000 00000000', '8000 0000 00000000 00000000', 0),
          ('09990000 00000000 00000000', '0000 0000 00000000 00000000', 0),       # zero with exponent digits
          ('3000FFF1 00000000 00000000', '3FFF 0000 80000000 00000000', 0),       # YY, EXP3, unused bits ignored
          ('7FFF0000 80000000 00000000', '7FFF 0000 00000000 00000000', 0)]       # U-FM-19: an infinity from then on
X12345 = '$400C/C0E6B70E2C12AD82'
KTABLE = [(-64, '00040001 23456787 65000000'), (-13, '00040001 23456787 65000000'), (-12, '00040001 23456787 65000000'),
          (-5, '00040001 23456787 70000000'), (-3, '00040001 23456790 00000000'), (-1, '00040001 23457000 00000000'),
          (0, '00040001 23460000 00000000'), (1, '00040001 00000000 00000000'), (3, '00040001 23000000 00000000'),
          (5, '00040001 23460000 00000000'), (17, '00040001 23456787 65000000')]
PACKOUT = [('1', 17, '00000001 00000000 00000000', 0), ('0.1', 17, '40010001 00000000 00000000', INEX2),
           ('-6.023E+24', 5, '80240006 02300000 00000000', 0), ('9.996', 3, '00010001 00000000 00000000', INEX2),
           ('999.5', 0, '00030001 00000000 00000000', INEX2), ('0.00123456', -4, '40030001 20000000 00000000', INEX2),
           ('0.00123456', 0, '40030001 00000000 00000000', INEX2), ('0.5', 0, '40010005 00000000 00000000', 0),
           ('1E+1000', 1, '00001001 00000000 00000000', OPERR | INEX2),
           ('9.99E+999', 2, '00001001 00000000 00000000', OPERR | INEX2),
           ('1.5E-1234', 2, '42341001 50000000 00000000', OPERR | INEX2)]


def g_examples_out(M, t, scale):
    t.start('examples 7: integer stores')
    for value, line in INTEX.items():
        for mode, text in zip(MODES, line.split()):
            bad = text.endswith('!')
            want = (int(text.rstrip('!')) & 0xFF).to_bytes(1, 'big')
            exc = OPERR if bad else INEX2
            t.eq(f'{value} to B mode {mode}', M.store('B', near(value), cr(PS, mode)), (want, exc))
    for fmt, hi, lo in (('B', '7F', '80'), ('W', '7FFF', '8000'), ('L', '7FFFFFFF', '80000000')):
        for v, want in (('+inf', hi), ('-inf', lo), ('1E30', hi), ('-1E30', lo)):
            t.eq(f'{v} to {fmt}', M.store(fmt, num(v) if 'inf' in v else near(v), 0), (hx(want), OPERR))
        for v in ('+0', '-0'):
            t.eq(f'{v} to {fmt}', M.store(fmt, num(v), 0), (bytes(len(hi) // 2), 0))
    for v, s, d, x in (('+0', '00000000', '0' * 16, '0' * 24), ('-0', '80000000', '8' + '0' * 15, '8' + '0' * 23),
                       ('+inf', '7F800000', '7FF' + '0' * 13, '7FFF' + '0' * 20), ('-inf', 'FF800000', 'FFF' + '0' * 13, 'FFFF' + '0' * 20)):
        for fmt, want in (('S', s), ('D', d), ('X', x)):
            t.eq(f'{v} to {fmt}', M.store(fmt, num(v) | (1 << 63 if 'inf' in v else 0), 0), (hx(want), 0))
    t.start('examples 8: packed decimal and k-factor')
    for p, x, inex in PACKIN:
        r = M.op(FMOVE, 0, hx(p), 0, 'P')
        t.eq('P $' + p, (r.val, r.exc), (reg(x), INEX1 * inex))
    t.eq('P quiet NAN', tuple(M.op(FMOVE, 0, hx('FFFF0000 40000000 00000001'), 0, 'P')), (reg('$FFFF/4000000000000001'), 9, 0, None))
    t.eq('P signalling', tuple(M.op(FMOVE, 0, hx('7FFF0000 80000000 00000001'), 0, 'P')), (reg('$7FFF/C000000000000001'), 1, SNAN, None))
    for k, want in KTABLE + [(k, KTABLE[-1][1]) for k in range(18, 64)]:
        t.eq(f'k = {k}', M.store('P', reg(X12345), 0, k), (hx(want), INEX2 | (OPERR if k > 17 else 0)))
    for mode, pos, neg in ((RN, 3, 3), (RZ, 3, 3), (RM, 3, 4), (RP, 4, 3)):
        t.eq('k = 3', M.store('P', reg(X12345), cr(0, mode), 3), (hx(f'00040001 2{pos}000000 00000000'), INEX2))
        t.eq('k = 3, negative', M.store('P', reg(X12345) | SIGN, cr(0, mode), 3), (hx(f'80040001 2{neg}000000 00000000'), INEX2))
    for v, k, want, exc in PACKOUT:
        t.eq(f'{v} k = {k}', M.store('P', near(v), 0, k), (hx(want), exc))
    t.eq('largest X', M.store('P', LARGEST[PX], 0, 17), (hx('09324001 18973149 53572318'), OPERR | INEX2))
    t.eq('smallest X', M.store('P', 1, 0, 17), (hx('49514001 82259976 59412373'), OPERR | INEX2))
    for v, want in (('+0', '0' * 24), ('-0', '8' + '0' * 23), ('+inf', '7FFF' + '0' * 20), ('-inf', 'FFFF' + '0' * 20),
                    ('NAN', '7FFF0000' + 'F' * 16)):
        t.eq(f'{v} to P', M.store('P', num(v), 0, 17), (hx(want), 0))
        t.eq(f'{v} to P, k = 18', M.store('P', num(v), 0, 18), (hx(want), OPERR))


# fpu-instr.md section 4: offset, pattern to nearest, rounding (up, down, exact), the value where it is a power of ten
ROM = '''00 4000 C90FDAA22168C235 up      0B 3FFD 9A209A84FBCFF799 up     0C 4000 ADF85458A2BB4A9B up
         0D 3FFF B8AA3B295C17F0BC up      0E 3FFD DE5BD8A937287195 down   0F 0000 0000000000000000 exact
         30 3FFE B17217F7D1CF79AC up      31 4000 935D8DDDAAA8AC17 up     32 3FFF 8000000000000000 exact
         33 4002 A000000000000000 exact   34 4005 C800000000000000 exact  35 400C 9C40000000000000 exact
         36 4019 BEBC200000000000 exact   37 4034 8E1BC9BF04000000 exact  38 4069 9DC5ADA82B70B59E up
         39 40D3 C2781F49FFCFA6D5 down    3A 41A8 93BA47C980E98CE0 up     3B 4351 AA7EEBFB9DF9DE8E up
         3C 46A3 E319A0AEA60E91C7 up      3D 4D48 C976758681750C17 down   3E 5A92 9E8B3B5DC53D5DE5 up
         3F 7525 C46052028A20979B up'''.split()


def g_movecr(M, t, scale):
    t.start('FMOVECR')
    known = set()
    for i in range(0, len(ROM), 4):
        off, val, how = int(ROM[i], 16), int(ROM[i + 1] + ROM[i + 2], 16), ROM[i + 3]
        known.add(off)
        v = dec(val)
        if how != 'exact':                              # any value on the right side of the printed one will do
            v += pow2(log2floor(v) - 63) / (-4 if how == 'up' else 4)
        for fpcr in ALLCR:
            want = ref_round(v, fpcr >> 6, fpcr >> 4 & 3) if v else (0, 0)
            t.eq(f'offset ${off:02X} FPCR ${fpcr:X}', tuple(M.movecr(off, fpcr)), (want[0], cc_of(want[0]), want[1], None))
        t.eq(f'offset ${off:02X} as printed', M.movecr(off, 0).val, val)
    for off in set(range(128)) - known:
        t.eq(f'offset ${off:02X}', tuple(M.movecr(off, 0x70)), (0, 4, 0, None))


# ------------------------------------------------------------------ predicates, FPSR
# fpu-model.md 10.2, equations by hand; the same 16 again with BSUN.
PRED = ['0', 'Z', 'not (NAN or Z or N)', 'Z or not (NAN or N)', 'N and not (NAN or Z)', 'Z or (N and not NAN)', 'not (NAN or Z)',
        'not NAN', 'NAN', 'NAN or Z', 'NAN or not (N or Z)', 'NAN or Z or not N', 'NAN or (N and not Z)', 'NAN or Z or N', 'not Z', '1']
# the outcome table of 10.2: + - +0 -0 NAN
OUTCOME = '00000 00110 10000 10110 01000 01110 11000 11110 00001 00111 10001 10111 01001 01111 11001 11111'.split()


def g_predicates(M, t, scale):
    t.start('predicates: 32 x 16')
    for p in range(32):
        for cc in range(16):
            env = {'N': bool(cc & 8), 'Z': bool(cc & 4), 'NAN': bool(cc & 1)}
            t.eq(f'predicate ${p:02X} cc {cc:04b}', M.predicate(p, cc), (bool(eval(PRED[p & 15], {}, env)), p >= 16 and bool(cc & 1)))
    t.start('predicates: outcome table, bit 5')
    for p in range(64):
        for cc, want in list(zip((0, 8, 4, 12, 1), OUTCOME[p & 15])) + [(9, OUTCOME[p & 15][4]), (2, OUTCOME[p & 15][0]), (10, OUTCOME[p & 15][1])]:
            t.eq(f'predicate ${p:02X}', M.predicate(p, cc), (want == '1', bool(p & 16 and cc & 1)))


def g_fpsr(M, t, scale):
    t.start('FPSR: accrual and update')
    for exc in range(256):
        b, s, o, v, u, d, i2, i1 = ((exc >> i) & 1 for i in range(7, -1, -1))
        t.eq(f'EXC ${exc:02X}', M.aexc(exc), (b | s | o) << 4 | v << 3 | (u & i2) << 2 | d << 1 | (i1 | i2 | v))
    for old, r, want in [
            (0, (0, 4, 0, None), 0x04000000),
            (0xFFFFFFFF, (0, 0, 0, None), 0x00FF00F8),                          # quotient and AEXC stay; unused bits read 0
            (0x0F55FF00, (None, None, 0x20, None), 0x0F552080),                 # held back: codes and quotient stay
            (0x08810020, (0, 1, 0x1A, 0x7F), 0x017F1A68)]:                      # OVFL, UNFL, INEX2
        t.eq(f'old ${old:08X}', M.fpsr_after(old, M.R(*r)), want)
    for name, v, cc in [('+number', '5', 0), ('-number', '-5', 8), ('+0', '+0', 4), ('-0', '-0', 12), ('+inf', '+inf', 2),
                        ('-inf', '-inf', 10), ('NAN', 'NAN', 1)]:
        t.eq('10.1 ' + name, M.op(FMOVE, 0, num(v), 0).cc, cc)
    t.eq('10.1 denormalized', M.op(FMOVE, 0, 1, 0).cc, 0)
    t.eq('10.1 -NAN', M.op(FMOVE, 0, NANV | SIGN, 0).cc, 9)
    t.eq('PREC 11 is double', tuple(M.op(FDIV, num('1'), num('3'), 0xC0)), tuple(M.op(FDIV, num('1'), num('3'), 0x80)))
    t.eq('FPCR reserved bits', tuple(M.op(FDIV, num('1'), num('3'), 0xFFFF000F)), tuple(M.op(FDIV, num('1'), num('3'), 0)))


def g_exceptional(M, t, scale):
    t.start('exceptional operand')
    p = lambda e: enc(pow2(e))
    third = enc(3 * pow2(-16000))
    sn = reg('$7FFF/8123456789ABCDEF')
    for name, want, args in [
            ('OVFL, E = $7D00', '$5CFF/8000000000000000', (FMUL, p(16000), p(16000), 0x1000)),
            ('OVFL, E = $4000', '$1FFF/8000000000000000', (FMUL, p(16383), p(1), 0x1000)),
            ('OVFL, negative', '$9FFF/8000000000000000', (FMUL, p(16383), p(1) | SIGN, 0x1000)),
            ('OVFL, E = $A000', '$7FFF/8000000000000000', (FSCALE, p(16383), num('24577'), 0x1000)),
            ('OVFL, E > $A000', '$0000/8000000000000000', (FSCALE, p(16383), num('24578'), 0x1000)),
            ('OVFL, PREC = S, 2^200', '$60C7/8000000000000000', (FMOVE, 0, p(200), 0x1040)),
            ('OVFL rounded to extended, RN', '$5CFD/AAAAAAAAAAAAAAAB', (FDIV, p(16000), third, 0x1040)),
            ('OVFL rounded to extended, RZ', '$5CFD/AAAAAAAAAAAAAAAA', (FDIV, p(16000), third, 0x1050)),
            ('UNFL, E = -$4000', '$5FFF/8000000000000000', (FMUL, p(-16383), p(-1), 0x0800)),
            ('UNFL, E = -$9FFE', '$0001/8000000000000000', (FSCALE, p(-16383), num('-24575'), 0x0800)),
            ('UNFL, E = -$9FFF', '$0000/8000000000000000', (FSCALE, p(-16383), num('-24576'), 0x0800)),
            ('UNFL, denormalized source', '$5FC1/8000000000000000', (FMOVE, 0, 1, 0x0800)),
            ('DZ', '$8000/0000000000000000', (FDIV, num('3'), num('-0'), 0x0400)),
            ('OPERR', '$FFFF/0000000000000000', (FADD, INF, INF | SIGN, 0x2000)),
            ('OPERR, FSQRT', '$C000/8000000000000000', (FSQRT, 0, num('-2'), 0x2000)),
            ('SNAN, source', '$7FFF/8123456789ABCDEF', (FADD, num('3'), sn, 0x4000)),
            ('SNAN in FPn: still the source', '$4000/8000000000000000', (FADD, sn, num('2'), 0x4000)),
            ('SNAN, S source', '$7FFF/8123450000000000', (FADD, num('3'), hx('7F812345'), 0x4000, 'S')),
            ('INEX2 only', None, (FDIV, num('1'), num('3'), 0xFF00)),
            ('trap disabled', None, (FDIV, num('3'), num('0'), 0)),
            ('OVFL disabled, INEX2 enabled', None, (FMUL, p(16000), p(16000), 0x0200))]:
        t.eq(name, M.exceptional_operand(*(args + ('X',) if len(args) == 4 else args)), None if want is None else reg(want))
    for name, want, args in [
            ('store OVFL', '$40C7/8000000000000000', ('S', p(200), 0x1000)),
            ('store UNFL', '$3F7D/8000010000000000', ('S', enc(pow2(-130) * (1 + pow2(-23) + pow2(-40))), 0x0800)),
            ('store X, denormalized', '$7FC1/8000000000000000', ('X', 1, 0x0800)),
            ('store SNAN', '$7FFF/8123456789ABCDEF', ('B', sn, 0x4000)),
            ('store OPERR', '$4007/8000000000000000', ('B', num('256'), 0x2000)),
            ('store inexact', None, ('B', num('0.5'), 0xFF00))]:
        t.eq(name, M.store_exceptional_operand(*args), None if want is None else reg(want))


# ------------------------------------------------------------------ directed rounding (T-1)
def g_directed(M, t, scale):
    t.start('T-1 directed rounding')
    hit = {}
    for prec, p in ((PX, 64), (PS, 24), (PD, 53)):
        one = 1 << p - 1
        for base in (one, one + 1, one + 2, (1 << p) - 1, (1 << p) - 2):
            for name, tail in (('exact', F(0)), ('sticky only', pow2(-60)), ('below tie', F(1, 2) - pow2(-60)), ('tie', F(1, 2)),
                               ('above tie', F(1, 2) + pow2(-60)), ('all ones', 1 - pow2(-60))):
                for e in (0, -126 - p + 1, -150, -1022 - p + 1, -16383 - p + 1, -16383 - p - 1, 127 - p + 1, 1023 - p + 1, 16383 - p + 1):
                    for neg in (0, 1):
                        for mode in MODES:
                            s = -1 if neg else 1
                            # a + b, or (a + 1) - c, is base + tail exactly; b must itself be an extended number
                            a, b = s * base * pow2(e), s * tail * pow2(e)
                            if e < -16446 or tail and e - 60 < -16446:  # not extended numbers
                                continue
                            want = ref_round(a + b, prec, mode)
                            want = (want[0], cc_of(want[0]), want[1], None)
                            t.eq(lambda: f'{name} e {e}', tuple(M.op(FADD, enc(a), enc(b, neg), cr(prec, mode))), want)
                            t.eq(lambda: f'{name} e {e}', tuple(M.op(FSUB, enc(b, neg), enc(-a), cr(prec, mode))), want)
                            if base + 1 < 1 << p and tail:
                                c = s * (1 - tail) * pow2(e)
                                t.eq(lambda: f'{name} e {e}', tuple(M.op(FSUB, enc(s * (base + 1) * pow2(e)), enc(c), cr(prec, mode))), want)
                            hit[prec, name] = hit.get((prec, name), 0) + 1
    t.eq('every kind of tail reached', len(hit), 18)
    # cancellation to one bit and to zero
    for x in (num('1'), enc(pow2(-16383)), enc(1 + pow2(-63)), LARGEST[PX]):
        for d in (-1, 0, 1):
            y = x + d
            if y >> 64 == 0x7FFF or y & 1 << 63 == 0:
                continue
            for fpcr in ALLCR:
                t.eq('cancel', tuple(M.op(FSUB, x, y, fpcr)), ref_op(FSUB, x, y, fpcr))
    # products and quotients on the tie: (2^p + 2 x + 1) / 2 x 1
    for prec, p in ((PS, 24), (PD, 53)):
        for odd in (1, 3, (1 << p) - 1):
            x = enc(F((1 << p) + odd))
            for mode in MODES:
                for code, y in ((FMUL, num('1')), (FDIV, num('-1')), (FMOVE, x), (FINT, x), (FNEG, x)):
                    a, b = (x, y) if code in (FMUL, FDIV) else (0, x)
                    t.eq('tie', tuple(M.op(code, a, b, cr(prec, mode))), ref_op(code, a, b, cr(prec, mode)))


# ------------------------------------------------------------------ random (T-2, T-3)
EDGE = {
        'mid': (0, 70), 'S low': (-140, 20), 'S high': (127, 3), 'D low': (-1050, 35), 'D high': (1023, 3), 'X low': (-16415, 40),
        'X high': (16382, 3), 'any': (0, 16000)}


def mantissa(rnd):
    k = rnd.randrange(8)
    if k == 0:
        m = rnd.getrandbits(24) << 40
    elif k == 1:
        m = rnd.getrandbits(53) << 11
    elif k == 2:
        m = 1 << rnd.randrange(64)
    elif k == 3:
        m = (1 << 64) - (1 << rnd.randrange(64))
    elif k == 4:
        m = 1 << 63 | 1 << rnd.randrange(64) | 1 << rnd.randrange(64)
    elif k == 5:
        return (rnd.getrandbits(64) >> rnd.randrange(64)) or 1          # unnormalized
    else:
        m = rnd.getrandbits(64)
    return m | 1 << 63


def number(rnd, e, m=None):
    return rnd.getrandbits(1) << 79 | min(max(e + 16383, 0), 0x7FFE) << 64 | (m or mantissa(rnd))


def pair(rnd, code):
    c, w = EDGE[rnd.choice(list(EDGE))]
    target = c + rnd.randint(-w, w)
    if code in (FADD, FSUB, FCMP):
        d = number(rnd, target)
        k = rnd.randrange(6)
        if k == 0:
            m = (d + rnd.randint(-3, 3)) & (1 << 64) - 1 | 1 << 63
            s = number(rnd, target, m)
        else:
            s = number(rnd, target + rnd.randint(-70, 70) if k < 5 else rnd.randint(-16383, 16383))
    elif code in (FMUL, FSGLMUL):
        e = rnd.randint(max(-16383, target - 16383), min(16383, target + 16383))
        d, s = number(rnd, e), number(rnd, target - e)
    elif code in (FDIV, FSGLDIV):
        e = rnd.randint(max(-16383, target - 16383), min(16383, target + 16383))
        d, s = number(rnd, e), number(rnd, e - target)
    elif code in (FMOD, FREM):
        s = number(rnd, target)
        d = number(rnd, target + rnd.choice((0, 0, 1, 1, 2, 5, 8, 30, 64, 100, 300, -1, -3)))
        if rnd.randrange(4) == 0:                                       # an exact multiple of half the source
            n = rnd.randrange(1, 64)
            v = dec(s & ~0xFFFF_FFFF) * n / 2
            if v and abs(v) < pow2(16383) and abs(v) > pow2(-16380):
                d, s = enc(v), s & ~0xFFFF_FFFF
    elif code == FSCALE:
        d = number(rnd, rnd.randint(-16383, 16383))
        e = (dec(d) and log2floor(abs(dec(d)))) or 0
        n = rnd.choice((target - e, rnd.randint(-20000, 20000), 16384, -16384, 16383, -16383))
        v = F(n) + (F(rnd.randrange(8), 8) if n >= 0 else -F(rnd.randrange(8), 8))
        s = enc(v)
    else:
        d, s = number(rnd, 0), number(rnd, target)
    return d, s


def g_random(M, t, scale):
    rnd = random.Random(68882)
    t.start('T-2, T-3 random, against Fraction')
    seen = {}
    for code in DYADIC + MONADIC + (FCMP, FTST):
        for fpcr in ALLCR:
            for _ in range(max(2, int(250 * scale))):
                d, s = pair(rnd, code)
                if code in (FDIV, FSGLDIV, FMOD, FREM) and dec(s) == 0:
                    continue
                want = ref_op(code, d, s, fpcr)
                t.eq(lambda: f'${code:02X} {show(d)} , {show(s)} FPCR ${fpcr:X}', tuple(M.op(code, d, s, fpcr)), want)
                for b in (OVFL, UNFL, INEX2):
                    if want[2] & b:
                        seen[code, b] = seen.get((code, b), 0) + 1
    if scale >= 1:
        for code in (FADD, FSUB, FMUL, FDIV, FSGLMUL, FSGLDIV, FSCALE, FMOVE, FABS, FNEG):
            for b in (OVFL, UNFL, INEX2):
                t.eq(f'${code:02X} reached flag ${b:02X} ten times', seen.get((code, b), 0) >= 10, True)
        t.notes.append('flags reached (OVFL/UNFL/INEX2): ' + ', '.join(
            f'${c:02X} {seen.get((c, OVFL), 0)}/{seen.get((c, UNFL), 0)}/{seen.get((c, INEX2), 0)}' for c in DYADIC + MONADIC))


def g_formats(M, t, scale):
    rnd = random.Random(882)
    n = max(20, int(6000 * scale))
    t.start('random, memory operands in')
    for _ in range(n):
        fmt = rnd.choice('BWLSDX')
        fpcr = rnd.choice(ALLCR)
        size = {'B': 1, 'W': 2, 'L': 4, 'S': 4, 'D': 8, 'X': 12}[fmt]
        raw = rnd.getrandbits(8 * size)
        if fmt in 'SD' and rnd.randrange(3) == 0:
            raw &= ~(0xFF << 23 if fmt == 'S' else 0x7FF << 52)             # zero or denormalized
        data = raw.to_bytes(size, 'big')
        if fmt in 'BWL':
            v, neg = F(int.from_bytes(data, 'big', signed=True)), None
        elif fmt == 'X':
            x = (raw >> 80) << 64 | raw & (1 << 64) - 1
            if x >> 64 & 0x7FFF == 0x7FFF:
                continue
            v, neg = dec(x), x >> 79
        else:
            eb, fb = (8, 23) if fmt == 'S' else (11, 52)
            neg, e, f = raw >> eb + fb, raw >> fb & (1 << eb) - 1, raw & (1 << fb) - 1
            if e == (1 << eb) - 1:
                continue
            bias = (1 << eb - 1) - 1
            v = (f * pow2(1 - bias - fb) if e == 0 else (f + (1 << fb)) * pow2(e - bias - fb)) * (-1 if neg else 1)
        val, exc = ref_round(v, fpcr >> 6, fpcr >> 4 & 3) if v else ((neg or 0) << 79, 0)
        t.eq(lambda: f'{fmt} ${data.hex()}', tuple(M.op(FMOVE, 0, data, fpcr, fmt)), (val, cc_of(val), exc, None))
        s = rnd.choice(('3', '-0.1', '7'))
        if v:
            d = near(s)
            t.eq(lambda: f'FMUL.{fmt} ${data.hex()}', tuple(M.op(FMUL, d, data, fpcr, fmt)), ref_op(FMUL, d, enc(v), fpcr))
    t.start('random, stores B W L S D X')
    for _ in range(n):
        fmt, fpcr = rnd.choice('BWLSDX'), rnd.choice(ALLCR)
        mode = fpcr >> 4 & 3
        if fmt in 'BWL':
            bits = {'B': 8, 'W': 16, 'L': 32}[fmt]
            x = number(rnd, rnd.choice((rnd.randint(-70, 70), bits - 1, bits - 2, bits - 1)))
            v, lost = ref_int(dec(x), mode)
            lim = min(max(v, -(1 << bits - 1)), (1 << bits - 1) - 1)
            want = int(lim).to_bytes(bits // 8, 'big', signed=True), OPERR if lim != v else INEX2 if lost else 0
        else:
            c, w = EDGE[rnd.choice({'S': ['mid', 'S low', 'S high'], 'D': ['mid', 'D low', 'D high'], 'X': ['any', 'X low']}[fmt])]
            x = number(rnd, c + rnd.randint(-w, w))
            r, exc = ref_round(dec(x), {'S': PS, 'D': PD, 'X': PX}[fmt], mode)
            neg, a = r >> 79, abs(dec(r)) if r >> 64 & 0x7FFF != 0x7FFF else None
            if fmt == 'X':
                out = mem(r)
            else:
                eb, fb = (8, 23) if fmt == 'S' else (11, 52)
                bias = (1 << eb - 1) - 1
                if a is None:
                    body = (1 << eb) - 1 << fb
                elif a < pow2(1 - bias):
                    body = int(a * pow2(bias - 1 + fb))
                else:
                    e = log2floor(a)
                    body = (e + bias << fb) + int(a * pow2(fb - e)) - (1 << fb)
                out = (neg << eb + fb | body).to_bytes((eb + fb + 1) // 8, 'big')
            want = out, exc
        t.eq(lambda: f'{show(x)} to {fmt} FPCR ${fpcr:X}', M.store(fmt, x, fpcr), want)
    t.start('random, packed decimal in and out')
    for _ in range(n // 2):
        fpcr = rnd.choice(ALLCR)
        mode = fpcr >> 4 & 3
        top = rnd.choice((10, 10, 10, 16))
        digits = [rnd.randrange(top) for _ in range(17)]
        if rnd.randrange(2):
            digits[rnd.randrange(1, 17):] = []
            digits += [0] * (17 - len(digits))
        ex = [rnd.randrange(top) if rnd.randrange(3) else 0 for _ in range(3)]
        neg, se, yy = rnd.getrandbits(1), rnd.getrandbits(1), rnd.randrange(3)
        raw = neg << 95 | se << 94 | yy << 92 | ex[0] << 88 | ex[1] << 84 | ex[2] << 80 | rnd.getrandbits(12) << 68
        v = F(0)
        for i, x in enumerate(digits):
            raw |= x << 64 - 4 * i
            v += F(x, 10 ** i)
        ten = 100 * ex[0] + 10 * ex[1] + ex[2]
        v = (v / 10 ** ten if se else v * 10 ** ten) * (-1 if neg else 1)
        if v == 0:
            continue
        x, exc = ref_round(v, PX, mode)
        val, exc2 = ref_round(dec(x), fpcr >> 6, mode)
        want = val, cc_of(val), (INEX1 if exc & INEX2 else 0) | exc2, None
        t.eq(lambda: f'P ${raw:024X} FPCR ${fpcr:X}', tuple(M.op(FMOVE, 0, raw.to_bytes(12, 'big'), fpcr, 'P')), want)
    for _ in range(n // 4):
        mode, k = rnd.choice(MODES), rnd.randint(-64, 63)
        x = number(rnd, rnd.choice((rnd.randint(-70, 70), rnd.randint(-70, 70), rnd.randint(-16383, 16383), rnd.randint(-3340, -3300), rnd.randint(3300, 3340))))
        t.eq(lambda: f'{show(x)} to P k {k} mode {mode}', M.store('P', x, cr(PS, mode), k), ref_packed(dec(x), k, mode))


def ref_packed(v, k, mode):
    a, neg = abs(v), v < 0
    ten = lambda i: F(10 ** i) if i >= 0 else F(1, 10 ** -i)
    d = log2floor(a) * 30103 // 100000
    while a < ten(d):
        d -= 1
    while a >= ten(d + 1):
        d += 1
    n = min(17, max(1, k if k > 0 else d + 1 - k))
    q = ten(d - n + 1)
    c = a // q
    r = a - c * q
    c += ref_up(mode, neg, c, r, q)
    digits = str(int(c))
    if len(digits) > n:
        d += 1
    digits = digits.ljust(17, '0')[:17]
    ex = f'{abs(d):04d}'
    text = f'{neg << 3 | (d < 0) << 2:X}{ex[1:]}{ex[0]}00{digits}'
    return hx(text), (INEX2 if r else 0) | (OPERR if k > 17 or abs(d) > 999 else 0)


# ------------------------------------------------------------------ transcendentals
BITS = 700


def cut(v):
    """Keep about BITS significant bits."""
    if v == 0:
        return v
    q = pow2(log2floor(abs(v)) - BITS)
    return (v // q) * q


def s_exp(x):
    k = max(0, log2floor(abs(x)) + 20) if x else 0
    x, total, term, i = x / (1 << k), F(1), F(1), 1
    while term and abs(term) > pow2(-BITS):
        term = cut(term * x / i)
        total += term
        i += 1
    total = cut(total)
    for _ in range(k):
        total = cut(total * total)
    return total


def s_atanh(x):
    total, p, i = F(0), x, 1
    while p and abs(p) > abs(x) * pow2(-BITS):
        total += cut(p / i)
        p = cut(p * x * x)
        i += 2
    return cut(total)


LN2 = 2 * s_atanh(F(1, 3))


def s_ln(x):
    e = log2floor(x)
    y = x / pow2(e)
    if y > F(3, 2):
        y, e = y / 2, e + 1
    return 2 * s_atanh((y - 1) / (y + 1)) + e * LN2


def s_sqrt(x):
    k = 2 * ((2 * BITS - log2floor(x)) // 2) if x else 0
    return F(isqrt(int(x * pow2(k)))) / pow2(k // 2)


def s_sincos(x):
    s = c = F(0)
    term, i = F(1), 0
    while abs(term) > pow2(-BITS) or i < 2 * abs(x):
        if i % 2:
            s += term if i % 4 == 1 else -term
        else:
            c += term if i % 4 == 0 else -term
        i += 1
        term = cut(term * x / i)
    return s, c


def s_atan(x):
    k = 0
    while abs(x) > F(1, 16):
        x = cut(x / (1 + s_sqrt(1 + x * x)))
        k += 1
    total, p, i = F(0), x, 1
    while p and abs(p) > abs(x) * pow2(-BITS):
        total += cut(p / i) if i % 4 == 1 else -cut(p / i)
        p = cut(p * x * x)
        i += 2
    return cut(total) * 2 ** k


PI = 4 * (4 * s_atan(F(1, 5)) - s_atan(F(1, 239)))
SERIES = {
    0x02: (lambda x: (s_exp(x) - s_exp(-x)) / 2, 50), 0x19: (lambda x: (s_exp(x) + s_exp(-x)) / 2, 50),
    0x09: (lambda x: 1 - 2 / (s_exp(2 * x) + 1), 20), 0x10: (s_exp, 12000), 0x08: (lambda x: s_exp(x) - 1, 40),
    0x11: (lambda x: s_exp(x * LN2), 16500), 0x12: (lambda x: s_exp(x * s_ln(F(10))), 4990),
    0x14: (s_ln, None), 0x15: (lambda x: s_ln(x) / s_ln(F(10)), None), 0x16: (lambda x: s_ln(x) / LN2, None),
    0x06: (lambda x: s_ln(1 + x), None), 0x0E: (lambda x: s_sincos(x)[0], 30), 0x1D: (lambda x: s_sincos(x)[1], 30),
    0x0F: (lambda x: s_sincos(x)[0] / s_sincos(x)[1], 30), 0x0A: (s_atan, 1000),
    0x0C: (lambda x: s_atan(x / s_sqrt(1 - x * x)), 1), 0x1C: (lambda x: PI / 2 - s_atan(x / s_sqrt(1 - x * x)), 1),
    0x0D: (s_atanh, F(9, 10))}
# The first two terms for a tiny x: enough to know on which side of x, or of 1, the value lies.
TINY = {0x0E: lambda x: x - x ** 3 / 6, 0x0F: lambda x: x + x ** 3 / 3, 0x0C: lambda x: x + x ** 3 / 6, 0x0A: lambda x: x - x ** 3 / 3,
        0x02: lambda x: x + x ** 3 / 6, 0x09: lambda x: x - x ** 3 / 3, 0x0D: lambda x: x + x ** 3 / 3, 0x08: lambda x: x + x * x / 2,
        0x06: lambda x: x - x * x / 2, 0x1D: lambda x: 1 - x * x / 2, 0x19: lambda x: 1 + x * x / 2, 0x10: lambda x: 1 + x,
        0x11: lambda x: 1 + x * F(7, 10), 0x12: lambda x: 1 + x * F(23, 10)}


def g_transc(M, t, scale):
    t.start('T-4 special operands, transcendentals')
    for fpcr in ALLCR:
        mode, prec = fpcr >> 4 & 3, fpcr >> 6
        points = [(code, src, text) for code, line in TRTAB.items() for src, text in zip(('+0', '-0', '+inf', '-inf'), line.split())]
        for code, src, text in points + TRPOINT:
            val, exc = cell(text, mode, prec)
            check_special(t, f'${code:02X} {src} FPCR ${fpcr:X}', lambda f: M.transc(code, num(src), f)[0], val, exc, None, fpcr)
        for src, sine, cosine in (('+0', '+0', '1'), ('-0', '-0', '1'), ('+inf', '!', '!'), ('-inf', '!', '!')):
            (s, e), (c, _) = cell(sine, mode), cell(cosine, mode)
            r = M.transc(0x35, num(src), fpcr)
            t.eq(f'FSINCOS {src}', [(i.val, i.exc) for i in r], [(s, e), (c, e)])
            t.eq(f'FSINCOS {src} codes', r[0].cc, cc_of(s))
    sn, qn = reg('$FFFF/8123456789ABCDEF'), reg('$FFFF/C123456789ABCDEF')
    for code in TRANSC:
        t.eq('quiet NAN', tuple(M.transc(code, qn, 0x50)[0]), (qn, 9, 0, None))
        check_special(t, 'signalling NAN', lambda f: M.transc(code, sn, f)[0], qn, SNAN, None, 0)
    t.eq('FSINCOS, NAN', [i.val for i in M.transc(0x30, sn, 0)], [qn, qn])
    t.eq('FSINCOS, held back', [tuple(i) for i in M.transc(0x30, sn, 0x4000)], [(None, None, SNAN, None)] * 2)
    t.start('transcendentals against series')
    rnd = random.Random(881)
    for code, (f, limit) in SERIES.items():
        for _ in range(max(2, int(25 * scale))):
            m = rnd.getrandbits(64) | 1 << 63
            if limit is None:
                e = rnd.choice((rnd.randint(-100, 100), rnd.randint(-16383, 16383), -1, 0))
                x = m * pow2(e - 63)
                if code == 0x06 and rnd.randrange(2):
                    x = -m * pow2(-64 - rnd.randrange(10))
            else:
                x = m * pow2(-64 - rnd.choice((0, 0, 0, 0, 1, 5, 20))) * limit * rnd.choice((1, -1))
                x = dec(ref_round(x, PX, RN)[0])
            v = f(x)
            for fpcr in rnd.sample(ALLCR, 4):
                val, exc = ref_round(v, fpcr >> 6, fpcr >> 4 & 3)
                got = M.transc(code, enc(x), fpcr)
                t.eq(lambda: f'${code:02X} {show(enc(x))} FPCR ${fpcr:X}', tuple(got[0]), (val, cc_of(val), exc | INEX2, None))
    for _ in range(max(1, int(10 * scale))):
        x = dec(number(rnd, rnd.randint(-40, 4)))
        for fpcr in ALLCR:
            (s, e1), (c, e2) = (ref_round(v, fpcr >> 6, fpcr >> 4 & 3) for v in s_sincos(x))
            t.eq('FSINCOS', [(r.val, r.exc) for r in M.transc(0x33, enc(x), fpcr)], [(s, e1 | e2), (c, e1 | e2)])
    for code, f in TINY.items():
        for x in (pow2(-16446), pow2(-16383), pow2(-16300) * F(5, 4), pow2(-1070), pow2(-201), pow2(-199), pow2(-70)):
            for x in (x, -x):
                for fpcr in ALLCR:
                    val, exc = ref_round(f(x), fpcr >> 6, fpcr >> 4 & 3)
                    t.eq(lambda: f'${code:02X} tiny {log2floor(abs(x))} FPCR ${fpcr:X}', tuple(M.transc(code, enc(x), fpcr)[0]), (val, cc_of(val), exc, None))
    # results that are exactly representable: the exact value, INEX2 all the same (F-22)
    for code, x, want in ((0x11, '3', '8'), (0x11, '-2', '0.25'), (0x12, '2', '100'), (0x15, '1000', '3'), (0x16, '0.125', '-3'), (0x16, '1024', '10')):
        for mode in MODES:
            t.eq(f'${code:02X} {x}', tuple(M.transc(code, num(x), cr(PX, mode))[0])[::2], (num(want), INEX2))
    # far out: 2^16383 and its negative
    top = enc(pow2(16383))
    for code, src, mode, val, exc in ((0x10, top, RN, INF, OVFL), (0x10, top, RZ, LARGEST[PX], OVFL), (0x10, top | SIGN, RN, 0, UNFL), (0x10, top | SIGN, RP, 1, UNFL),
                                      (0x02, top | SIGN, RN, INF | SIGN, OVFL), (0x19, top | SIGN, RN, INF, OVFL), (0x11, top, RN, INF, OVFL), (0x12, top | SIGN, RN, 0, UNFL),
                                      (0x09, top, RN, num('1'), 0), (0x09, top, RZ, 0x3FFE << 64 | (1 << 64) - 1, 0), (0x08, top | SIGN, RP, 0xBFFE << 64 | (1 << 64) - 1, 0)):
        t.eq(f'${code:02X} far out mode {mode}', tuple(M.transc(code, src, cr(PX, mode))[0])[::2], (val, exc | INEX2))
    for code in (0x0E, 0x1D):
        t.eq('1E4900 in range', abs(dec(M.transc(code, near('1E4900'), 0)[0].val)) <= 1, True)


# ------------------------------------------------------------------ broken variants
# (what is broken, text in fpu_model.py, replacement)
MUTANTS = [
    ('sticky bit of the quotient dropped', '(q << 1) | (r != 0)', '(q << 1)'),
    ('sticky bit of the root dropped', '(r << 1) | (r * r != m)', '(r << 1)'),
    ('tininess found after rounding', '    if q == 0:\n        return sign << 79, exc\n',
     '    if q == 0:\n        return sign << 79, exc\n    if q >> p - 1:\n        exc &= ~UNFL\n'),
    ('ties away from zero', '2 * rem == den and odd', '2 * rem == den'),
    ('ties never up', '2 * rem == den and odd', 'False'),
    ('x87 weight of exponent 0', 'NUM, sign, mant, field - BIAS - 63', 'NUM, sign, mant, max(field, 1) - BIAS - 63'),
    ('RM and RP swapped', 'RN, RZ, RM, RP = 0, 1, 2, 3', 'RN, RZ, RP, RM = 0, 1, 2, 3'),
    ('zero difference positive in RM', 'zero_sign = 1 if mode == RM else 0', 'zero_sign = 0'),
    ('extended UNFL already at exponent 0', "'X': (64, -16383, 16383)", "'X': (64, -16382, 16383)"),
    ('DZ for infinity / 0', 'if ks == ZERO and kd == NUM:', 'if ks == ZERO and kd != ZERO:'),
    ('source NAN wins over FPn', 'chosen = dst if kd == NAN else src', 'chosen = src if ks == NAN else dst'),
    ('FREM rounds a tie away', '2 * r == ms and q & 1', '2 * r == ms'),
    ('quotient sign from FPn alone', '(sd ^ ss) << 7 | q & 127', 'sd << 7 | q & 127'),
    ('FSGLMUL, FSGLDIV operands not cut', 'm >> n - 24, e + n - 24', 'm, e'),
    ('overflow always inexact', 'exc |= OVFL', 'exc |= OVFL | INEX2'),
    ('precision 11 as extended', "('X', 'S', 'D', 'D')", "('X', 'S', 'D', 'X')"),
    ('INEX2 with OPERR on integer stores', 'if q > top + sign:\n            return _integer(limit, size), OPERR',
     'if q > top + sign:\n            return _integer(limit, size), OPERR | INEX2'),
    ('AEXC.INEX without OVFL', 'exc & (INEX1 | INEX2 | OVFL)', 'exc & (INEX1 | INEX2)'),
    ('FSCALE by 2^14 not forced', 'force = 1 if n >= 1 << 14 else -1 if n <= -(1 << 14) else 0', 'force = 0'),
    ('condition codes written although held back', 'return R(None, None, exc, None)', 'return R(None, 1, exc, None)'),
    ('UGE as the manual misprints it', 'nan or z or not n,', 'nan or z or n,'),
    ('packed input always to nearest', 'return _round_x(sign, top, bottom, mode)', 'return _round_x(sign, top, bottom, RN)'),
    ('k-factor held at 16 digits', 'min(17, max(1, digits))', 'min(16, max(1, digits))'),
    ('thousands digit of the exponent lost', 'ex // 1000 << 76', '0'),
]
GROUPS = [g_special, g_nans, g_examples_in, g_examples_round, g_examples_out, g_movecr, g_predicates, g_fpsr, g_exceptional, g_directed,
          g_random, g_formats]


def load(source, name):
    mod = types.ModuleType(name)
    mod.__file__ = MODEL
    sys.modules[name] = mod
    exec(compile(source, name, 'exec'), mod.__dict__)
    return mod


def run(M, t, scale, groups):
    for g in groups:
        try:
            g(M, t, scale)
        except FirstFailure:
            raise
        except Exception as err:                        # a missing function or a crash is a failure of its group
            if t.stop:
                raise FirstFailure(f'{t.group} ({type(err).__name__})')
            t.counts[t.group][1] += 1
            print(f'  FAIL {t.group}: {type(err).__name__}: {err}')


def main():
    scale = float(sys.argv[1]) if len(sys.argv) > 1 else 1.0
    start = time.time()
    with open(MODEL) as f:
        source = f.read()
    M, t = load(source, 'fpu_model'), Tally()
    groups = GROUPS + ([g_transc] if mpmath else [])
    run(M, t, scale, groups)
    for group, (n, bad) in t.counts.items():
        print(f'{group:45} {n:8} checks {bad:6} failed')
    for note in t.notes:
        print(note)
    if not mpmath:
        print('SKIPPED: the transcendentals, no mpmath')
    failed = sum(bad for _, bad in t.counts.values())

    if not failed:
        a, b = num('3'), enc(1 + pow2(-50))
        n, clock = 40000, time.perf_counter()
        for _ in range(n):
            M.op(FADD, a, b, 0)
        rate = n / (time.perf_counter() - clock)
        print(f'speed: {rate:,.0f} FADD a second')
        failed += rate < 20000
        for what, old, new in [('(control: nothing changed)', 'RN, RZ', 'RN, RZ')] + MUTANTS:
            control = old == new
            if source.count(old) != 1:
                print(f'  FAIL variant "{what}": its text is in the model {source.count(old)} times')
                failed += not control
                if not control:
                    continue
            caught = None
            try:
                run(load(source.replace(old, new), 'broken'), Tally(stop=True), 0.1, GROUPS)
            except FirstFailure as err:
                caught = str(err)
            if control:
                failed += caught is not None
            elif caught is None:
                failed += 1
            print(f'variant: {what:45} {"caught by " + caught if caught else "passes" if control else "NOT CAUGHT"}')
    print(f'{sum(n for n, _ in t.counts.values())} checks, {failed} failures, {time.time() - start:.0f} s')
    return 1 if failed else 0


if __name__ == '__main__':
    sys.exit(main())
