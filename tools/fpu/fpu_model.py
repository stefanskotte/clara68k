"""Reference model of the MC68882's exact operations, with plain integers only (tests/FPU_TEST_PLAN.md, section 1).

Written from docs/FPU_SPEC.md (decisions F-1 to F-34) and docs/spec/fpu-*.md alone, by a different worker from the RTL's.
FM, FI and FX below are fpu-model.md, fpu-instr.md and fpu-exceptions.md.

A register is an 80-bit integer: sign bit 79, exponent 78-64, mantissa 63-0.  A memory operand is bytes, big-endian.
  op(code, dst, src, fpcr, fmt)      FMOVE, FADD, ... to FPn, FCMP, FTST          -> R
  movecr(offset, fpcr)               FMOVECR                                      -> R
  transc(code, src, fpcr, fmt)       the transcendentals; needs mpmath            -> [R] or [sine R, cosine R]
  store(fmt, val, fpcr, k)           FMOVE FPm to memory or Dn                    -> (bytes, exc)
  aexc, predicate, fpsr_after        the FPSR's rules
  exceptional_operand, store_exceptional_operand                                  -> what the idle frame of FSAVE shows

Every finite number is held as sign and m x 2^e with m an integer of any length, so nothing is lost before the one
rounding.  A result that has no end (quotient, root, logarithm) is cut far below the rounding position and gets one more
bit, 1: that bit is the sticky bit, and the rest of the code need not know about it.
"""
from math import isqrt
from typing import NamedTuple, Optional

# ------------------------------------------------------------------ names
BSUN, SNAN, OPERR, OVFL, UNFL, DZ, INEX2, INEX1 = 0x80, 0x40, 0x20, 0x10, 0x08, 0x04, 0x02, 0x01
HOLD = SNAN | OPERR | DZ                                # enabled and set: FPn is not written
RN, RZ, RM, RP = 0, 1, 2, 3
PRECISIONS = ('X', 'S', 'D', 'D')                       # FPCR bits 7-6; 11 rounds as double (F-9)
BIAS = 16383
RANGE = {                                               # bits of mantissa, lowest normalized and highest exponent
    'X': (64, -16383, 16383),                           # exponent field 0 weighs 2^-16383 (FM 3.2)
    'D': (53, -1022, 1023),
    'S': (24, -126, 127),
    'G': (24, -16383, 16383),                           # FSGLMUL and FSGLDIV: single mantissa, extended range
    'H': (53, -16383, 16383),                           # FMOVECR under double precision: no range is checked (F-24; 'G' under single)
}
MASK64 = (1 << 64) - 1
SIGN = 1 << 79
INFINITY = 0x7FFF << 64
DEFAULT_NAN = 0x7FFF << 64 | MASK64
QUIET = 1 << 62
LARGEST = {'X': 0x7FFE << 64 | MASK64, 'G': 0x7FFE << 64 | MASK64, 'H': 0x7FFE << 64 | MASK64,
           'D': 0x43FE << 64 | 0xFFFFFFFFFFFFF800, 'S': 0x407E << 64 | 0xFFFFFF0000000000}
ZERO, NUM, INF, NAN = 0, 1, 2, 3
FAR = 1 << 20                                           # an exponent beyond every range

FMOVE, FINT, FINTRZ, FSQRT, FABS, FNEG, FGETEXP, FGETMAN = 0x00, 0x01, 0x03, 0x04, 0x18, 0x1A, 0x1E, 0x1F
FDIV, FMOD, FADD, FMUL, FSGLDIV, FREM, FSCALE, FSGLMUL, FSUB = 0x20, 0x21, 0x22, 0x23, 0x24, 0x25, 0x26, 0x27, 0x28
FCMP, FTST = 0x38, 0x3A
MONADIC = frozenset((FMOVE, FINT, FINTRZ, FSQRT, FABS, FNEG, FGETEXP, FGETMAN, FTST))
DYADIC = frozenset((FDIV, FMOD, FADD, FMUL, FSGLDIV, FREM, FSCALE, FSGLMUL, FSUB, FCMP))


class R(NamedTuple):
    val: Optional[int]                                  # 80-bit result; None: no FPn is written
    cc: Optional[int]                                   # N Z I NAN; None: unchanged
    exc: int                                            # BSUN SNAN OPERR OVFL UNFL DZ INEX2 INEX1
    quot: Optional[int]                                 # None: unchanged


class Exact(NamedTuple):
    """A finite non-zero result before rounding: (-1)^sign x m x 2^e, and how it is to be rounded."""
    sign: int
    m: int
    e: int
    prec: str                                           # a key of RANGE
    force: int = 0                                      # FSCALE: +1 always overflows, -1 always underflows (F-18)


class Done(NamedTuple):
    """What an operation gives before post-processing: a finished pattern or an Exact, flags, quotient byte."""
    val: object
    exc: int = 0
    quot: Optional[int] = None


def rounding_mode(fpcr):
    return fpcr >> 4 & 3


def precision(fpcr):
    return PRECISIONS[fpcr >> 6 & 3]


def enables(fpcr):
    return fpcr >> 8 & 0xFF


# ------------------------------------------------------------------ registers
def unpack(v):
    """(kind, sign, m, e).  Unnormalized and denormalized numbers need no care: m may be of any length."""
    sign, field, mant = v >> 79, v >> 64 & 0x7FFF, v & MASK64
    if field == 0x7FFF:
        return (NAN if mant & (MASK64 >> 1) else INF), sign, mant, 0        # j is a don't care
    if mant == 0:
        return ZERO, sign, 0, 0                                             # an unnormalized zero keeps its sign
    return NUM, sign, mant, field - BIAS - 63


def pack(sign, m, e):
    """The pattern of an exact value that fits: normalized, or with exponent field 0 if it is too small for that."""
    top = e + m.bit_length() - 1
    if top < -BIAS:
        return sign << 79 | m << e + BIAS + 63
    return sign << 79 | top + BIAS << 64 | m << 64 - m.bit_length()


def codes(v):
    kind, sign, _, _ = unpack(v)
    return sign << 3 | (kind == ZERO) << 2 | (kind == INF) << 1 | (kind == NAN)


# ------------------------------------------------------------------ rounding and range control (FM 5 and 6)
def goes_up(mode, sign, odd, rem, den):
    """Is the magnitude q + rem/den, 0 <= rem < den, rounded to q + 1?  odd: the last bit of q."""
    if rem == 0 or mode == RZ:
        return False
    if mode == RN:
        return 2 * rem > den or 2 * rem == den and odd
    return mode == (RM if sign else RP)


def split(m, shift):
    """m / 2^shift as (q, rem, den).  A shift past all the bits is cut short: less than half of the last place is left."""
    if shift <= 0:
        return m << -shift, 0, 1
    if shift > m.bit_length() + 1:
        return 0, 1, 4
    q = m >> shift
    return q, m - (q << shift), 1 << shift


def deliver(x, mode):
    """Round an Exact once: (pattern, flags).  Order of the checks: underflow, denormalize, round, overflow (FM 6.1)."""
    p, low, high = RANGE[x.prec]
    sign, e = x.sign, x.e + x.force * FAR
    top = e + x.m.bit_length() - 1
    tiny = top < low
    last = max(top, low) - p + 1                                            # weight of the last bit that is kept
    q, rem, den = split(x.m, last - e)
    exc = UNFL if tiny else 0
    if rem:
        exc |= INEX2
    if goes_up(mode, sign, q & 1, rem, den):
        q += 1                                                              # (FSGLMUL, FSGLDIV far below the range: bit 40, F-17)
        if q >> p:                                                          # carry out of the integer bit
            q, last = q >> 1, last + 1
    if tiny and x.prec in 'SD':                                             # F-15: it stays unnormalised, with the precision's
        return sign << 79 | low + BIAS << 64 | q << 64 - p, exc             # lowest exponent ($3F81, $3C01), a zero too
    if q == 0:
        return sign << 79, exc
    if last + q.bit_length() - 1 > high:
        exc |= OVFL
        if mode == RN or mode == (RM if sign else RP):
            return sign << 79 | INFINITY, exc
        return sign << 79 | LARGEST[x.prec], exc
    return pack(sign, q, last), exc


def finish(done, fpcr):
    """Common post-processing (FI 1.4) and the rule for held back results (F-14)."""
    val, exc, quot = done
    if isinstance(val, Exact):
        val, more = deliver(val, rounding_mode(fpcr))
        exc |= more
    if exc & enables(fpcr) & HOLD:
        return R(None, codes(val), exc, None)                               # F-14: the register and the quotient byte stay,
    return R(val, codes(val), exc, quot)                                    # the condition codes are the unwritten result's


# ------------------------------------------------------------------ source operands to extended (FM 2, 3.4, 4.3, 8.3)
SIZES = {'B': 1, 'W': 2, 'L': 4, 'S': 4, 'D': 8, 'X': 12, 'P': 12}


def to_extended(src, mode, fmt='X'):
    """(80-bit pattern, INEX1 or 0).  Only a packed operand can be inexact."""
    if fmt == 'X' and isinstance(src, int):
        return src, 0
    if len(src) != SIZES[fmt]:
        raise ValueError(f'a {fmt} operand has {SIZES[fmt]} bytes')
    raw = int.from_bytes(src, 'big')
    if fmt == 'X':
        return raw >> 80 << 64 | raw & MASK64, 0
    if fmt == 'P':
        return _from_packed(raw, mode)
    if fmt in 'BWL':
        n = int.from_bytes(src, 'big', signed=True)
        return (pack(int(n < 0), abs(n), 0) if n else 0), 0
    exp_bits, frac_bits = (8, 23) if fmt == 'S' else (11, 52)
    sign, frac = raw >> exp_bits + frac_bits, raw & (1 << frac_bits) - 1
    field, ones = raw >> frac_bits & (1 << exp_bits) - 1, (1 << exp_bits) - 1
    if field == ones:
        return sign << 79 | INFINITY | frac << 63 - frac_bits, 0            # F-12: no integer bit, for a NaN too
    if field:
        frac |= 1 << frac_bits
    if frac == 0:
        return sign << 79, 0
    return pack(sign, frac, max(field, 1) - (ones >> 1) - frac_bits), 0


def _from_packed(raw, mode):
    sign, frac = raw >> 95, raw & MASK64
    if raw >> 80 & 0x7FFF == 0x7FFF:                                        # infinity or NAN: the mantissa as it is
        return sign << 79 | INFINITY | frac, 0
    digits = 0
    for i in range(16, -1, -1):                                             # d16 ... d0; above 9 they count as they are
        digits = digits * 10 + (raw >> 4 * i & 15)
    if digits == 0:
        return sign << 79, 0
    ten = (raw >> 88 & 15) * 100 + (raw >> 84 & 15) * 10 + (raw >> 80 & 15)
    ten = (-ten if raw >> 94 & 1 else ten) - 16
    top, bottom = (digits * 10 ** ten, 1) if ten >= 0 else (digits, 10 ** -ten)
    return _round_x(sign, top, bottom, mode)


def _quotient(a, b):
    """a / b as (m, e): at least 67 bits and the sticky bit."""
    shift = max(0, 68 + b.bit_length() - a.bit_length())
    q, r = divmod(a << shift, b)
    return (q << 1) | (r != 0), -shift - 1


def _round_x(sign, top, bottom, mode):
    val, exc = deliver(Exact(sign, *_quotient(top, bottom), 'X'), mode)
    return val, INEX1 if exc & INEX2 else 0


# ------------------------------------------------------------------ the operations (FI 2, 3, 5)
def compute(code, dst, src, fpcr):
    """One instruction that writes FPn, on two extended patterns, up to but without post-processing."""
    ks, ss, ms, es = unpack(src)
    if code in MONADIC:
        if ks == NAN:
            return Done(src | QUIET, 0 if src & QUIET else SNAN)
        return _monadic(code, ks, ss, ms, es, rounding_mode(fpcr), precision(fpcr), src)
    kd, sd, md, ed = unpack(dst)
    if ks == NAN or kd == NAN:                                              # FM 4.2: comes before everything else
        signalling = ks == NAN and not src & QUIET or kd == NAN and not dst & QUIET
        chosen = dst if kd == NAN else src
        return Done(chosen | QUIET, SNAN if signalling else 0)
    # (the infinity that a result takes its integer bit from: the source if it is one, else the destination)
    return _dyadic(code, kd, sd, md, ed, ks, ss, ms, es, rounding_mode(fpcr), precision(fpcr), src if ks == INF else dst)


def _special(kind, sign, of=0):
    """A zero or an infinity.  `of`: the infinite operand it comes from, whose integer bit it keeps (F-12)."""
    return sign << 79 | (INFINITY | of & 1 << 63 if kind == INF else 0)


INVALID = Done(DEFAULT_NAN, OPERR)


def _monadic(code, kind, sign, m, e, mode, prec, of=0):
    if code == FABS:
        sign = 0
    elif code == FNEG:
        sign ^= 1
    elif code == FSQRT:
        if sign and kind != ZERO:
            return INVALID
    elif code in (FGETEXP, FGETMAN) and kind == INF:
        return INVALID
    if kind != NUM:
        return Done(_special(kind, sign, of))
    if code in (FINT, FINTRZ, FGETMAN):
        prec = 'X'                                                          # F-15: FPCR's precision and its range are ignored

    if code in (FINT, FINTRZ):
        if code == FINTRZ:
            mode = RZ
        q, rem, den = split(m, -e)
        q += goes_up(mode, sign, q & 1, rem, den)
        exc = INEX2 if rem else 0
        return Done(Exact(sign, q, 0, prec) if q else _special(ZERO, sign), exc)
    if code == FGETEXP:
        n = e + m.bit_length() - 1
        return Done(Exact(int(n < 0), abs(n), 0, prec) if n else 0)
    if code == FGETMAN:
        return Done(Exact(sign, m, 1 - m.bit_length(), prec))
    if code == FSQRT:
        shift = 140 - m.bit_length()                                        # at least 70 bits of root
        shift += (e - shift) & 1
        m <<= shift
        r = isqrt(m)
        return Done(Exact(0, (r << 1) | (r * r != m), (e - shift) // 2 - 1, prec))
    return Done(Exact(sign, m, e, prec))                                    # FMOVE, FABS, FNEG


def _cut24(m, e):
    """FSGLMUL and FSGLDIV look at 24 significant bits of each operand (F-17)."""
    n = m.bit_length()
    return (m >> n - 24, e + n - 24) if n > 24 else (m, e)


def _dyadic(code, kd, sd, md, ed, ks, ss, ms, es, mode, prec, of=0):
    sign = sd ^ ss
    if code in (FADD, FSUB):
        if code == FSUB:
            ss ^= 1
        if kd == INF or ks == INF:
            if kd == ks and sd != ss:
                return INVALID
            return Done(_special(INF, ss if ks == INF else sd, of))
        zero_sign = 1 if mode == RM else 0
        if kd == ZERO and ks == ZERO:
            return Done(_special(ZERO, sd if sd == ss else zero_sign))
        if kd == ZERO:
            return Done(Exact(ss, ms, es, prec))
        if ks == ZERO:
            return Done(Exact(sd, md, ed, prec))
        e = min(ed, es)
        a, b = md << ed - e, ms << es - e
        total = (-a if sd else a) + (-b if ss else b)
        if total == 0:
            return Done(_special(ZERO, zero_sign))
        return Done(Exact(int(total < 0), abs(total), e, prec))

    if code in (FMUL, FSGLMUL):
        if kd == INF or ks == INF:
            return INVALID if ZERO in (kd, ks) else Done(_special(INF, sign, of))
        if kd == ZERO or ks == ZERO:
            return Done(_special(ZERO, sign))
        if code == FSGLMUL:
            (md, ed), (ms, es), prec = _cut24(md, ed), _cut24(ms, es), 'G'
        return Done(Exact(sign, md * ms, ed + es, prec))

    if code in (FDIV, FSGLDIV):
        if kd == ks and kd != NUM:
            return INVALID
        if ks == ZERO and kd == NUM:
            return Done(_special(INF, sign), DZ)
        if kd == INF or ks == ZERO:
            return Done(_special(INF, sign, of if kd == INF else 0))
        if kd == ZERO or ks == INF:
            return Done(_special(ZERO, sign))
        if code == FSGLDIV:
            prec = 'G'                                                      # F-17: the operands are not cut
        m, e = _quotient(md, ms)
        return Done(Exact(sign, m, e + ed - es, prec))

    if code in (FMOD, FREM):
        if kd == INF or ks == ZERO:
            return INVALID
        if kd == ZERO or ks == INF:                                         # quotient 0 (F-13)
            return Done(_special(ZERO, sd) if kd == ZERO else Exact(sd, md, ed, prec), 0, sign << 7)
        e = min(ed, es)
        q, r = divmod(md << ed - e, ms << es - e)
        ms <<= es - e
        result = sd
        if code == FREM and (2 * r > ms or 2 * r == ms and q & 1):
            q, r, result = q + 1, ms - r, sd ^ 1
        quot = (sd ^ ss) << 7 | q & 127
        return Done(Exact(result, r, e, prec) if r else _special(ZERO, sd), 0, quot)

    if code == FSCALE:
        if ks == INF:
            return INVALID
        if kd != NUM:
            return Done(_special(kd, sd, of))
        n = split(ms, -es)[0] if ks == NUM and es < 32 else 0 if ks == ZERO else FAR
        n = -n if ss else n
        force = 1 if n >= 1 << 14 else -1 if n <= -(1 << 14) else 0
        return Done(Exact(sd, md, ed + n, prec, force))
    raise ValueError(f'extension ${code:02X}')


def _compare(dst, src):
    """FCMP: the codes.  Exact, on the full extended values; I is never set (FI 3)."""
    def key(v):
        kind, sign, m, e = unpack(v)
        s = -1 if sign else 1
        if kind == ZERO:
            return 0, 0, 0
        if kind == INF:
            return s, s * FAR, 0
        n = m.bit_length()
        return s, s * (e + n), s * (m << 64 - n)
    a, b = key(dst), key(src)
    return 8 if a < b else 0 if a > b else 4 | dst >> 79 << 3


def op(code, dst, src, fpcr, fmt='X'):
    """One arithmetic instruction to FPn, or FCMP or FTST.  code is the 7-bit extension field."""
    if code not in MONADIC and code not in DYADIC:
        raise ValueError(f'extension ${code:02X}')
    src, inex1 = to_extended(src, rounding_mode(fpcr), fmt)
    if code == FCMP or code == FTST:
        nan = unpack(src)[0] == NAN or code == FCMP and unpack(dst)[0] == NAN
        if nan:                                                             # FTST: N from the NaN's sign; FCMP: NAN alone (F-12)
            r = finish(compute(FADD if code == FCMP else FMOVE, dst, src, fpcr), fpcr)
            return R(None, r.cc if code == FTST else 1, r.exc | inex1, None)
        return R(None, _compare(dst, src) if code == FCMP else codes(src), inex1, None)
    val, exc, quot = compute(code, dst, src, fpcr)
    return finish(Done(val, exc | inex1, quot), fpcr)


# ------------------------------------------------------------------ FMOVECR (FI 4)
_F = 512                                                                    # fraction bits of the series


def _arctan_inverse(n):
    total, term, i = 0, (1 << _F) // n, 1
    while term:
        total += term // i if i % 4 == 1 else -(term // i)
        term //= n * n
        i += 2
    return total


def _artanh_inverse(n):
    total, term, i = 0, (1 << _F) // n, 1
    while term:
        total += term // i
        term //= n * n
        i += 2
    return total


def _constants():
    one = 1 << _F
    pi = 4 * (4 * _arctan_inverse(5) - _arctan_inverse(239))
    ln2 = 2 * _artanh_inverse(3)
    ln10 = 3 * ln2 + 2 * _artanh_inverse(9)                                 # 10 = 8 x 1.25; 1.25 = (1 + 1/9) / (1 - 1/9)
    e, term, i = 0, one, 1
    while term:
        e += term
        term //= i
        i += 1
    table = {0x00: pi, 0x0B: ln2 * one // ln10, 0x0C: e, 0x0D: one * one // ln2, 0x0E: one * one // ln10, 0x30: ln2, 0x31: ln10}
    table = {k: (v >> 60 | 1, 60 - _F) for k, v in table.items()}           # wrong end bits off; sticky: none has an end
    # F-24: three constants are the chip's ROM's and not the exact value's (spec/fpu-chip.md 3.6).  log10 2 and e are a little
    # above a number of 64 bits where the exact value is more than half a unit above it; log10 e is a number of 64 bits, no more.
    table[0x0B] = 0x9A209A84FBCFF798 << 2 | 1, -2 - 65
    table[0x0C] = 0xADF85458A2BB4A9A << 2 | 1, 1 - 65
    table[0x0E] = 0xDE5BD8A937287195, -2 - 63
    table[0x32] = 1, 0
    for i in range(13):
        table[0x33 + i] = 10 ** (1 << i), 0
    return table


CONSTANTS = _constants()


# F-24: the offsets the manual does not name.  What the chip's ROM holds there, as it is: the pattern and FPSR's condition
# codes (C002 to C011, C017 to C048, asked in extended precision, to nearest).  Design, not asked of the chip: the same in
# every precision and rounding mode, without a rounding, and no bit of the exception byte.  ($0F is the manual's 0.0.)
PATTERNS = {0x01: (0x4001FE00068200000000, 0), 0x02: (0x4001FFC0050380000000, 0), 0x03: (0x20007FFFFFFF00000000, 1),
            0x04: (0x0000FFFFFFFFFFFFFFFF, 0), 0x05: (0x3C00FFFFFFFFFFFFF800, 0), 0x06: (0x3F80FFFFFF0000000000, 0),
            0x07: (0x0001F65D8D9C00000000, 1), 0x08: (0x7FFF001E000000000000, 1), 0x09: (0x43FF000E000000000000, 0),
            0x0A: (0x407F0006000000000000, 0), 0x0F: (0, 4), **{k: (0x4000 << 64, 4) for k in range(0x10, 0x30)}}
_CR_PREC = {'X': 'X', 'S': 'G', 'D': 'H'}                                   # the mantissa is rounded, no range is checked


def _movecr(offset, fpcr):
    if offset & 0x40:
        raise ValueError('FMOVECR with offset $40 to $7F takes line F (F-24)')
    if offset in PATTERNS:
        return Done(PATTERNS[offset][0])
    return Done(Exact(0, *CONSTANTS[offset], _CR_PREC[precision(fpcr)]))


def movecr(offset, fpcr):
    offset &= 127
    if offset in PATTERNS and not offset & 0x40:
        return R(*PATTERNS[offset], 0, None)
    return finish(_movecr(offset, fpcr), fpcr)


# ------------------------------------------------------------------ FMOVE FPm to memory or Dn (FM 7 and 8)
def _integer(n, size):
    return (n & (1 << 8 * size) - 1).to_bytes(size, 'big')


def store(fmt, val, fpcr, k=None):
    """(bytes, exc).  The bytes are written whatever the enables say.  k: the k-factor, -64 to 63, for P only."""
    mode = rounding_mode(fpcr)
    kind, sign, m, e = unpack(val)
    size = SIZES[fmt]
    exc = 0
    if fmt == 'P':
        if k is None or not -64 <= k <= 63:
            raise ValueError('P needs a k-factor from -64 to 63')
        exc = OPERR if k > 17 and kind == NUM else 0                        # for a number only (F-21)
    if kind == NAN:
        if not val & QUIET:
            exc |= SNAN
        mant = m | QUIET
        if fmt in 'BWL':
            return (mant >> 64 - 8 * size).to_bytes(size, 'big'), exc or OPERR
        if fmt == 'S':
            return (sign << 31 | 0xFF << 23 | mant >> 40 & (1 << 23) - 1).to_bytes(4, 'big'), exc
        if fmt == 'D':
            return (sign << 63 | 0x7FF << 52 | mant >> 11 & (1 << 52) - 1).to_bytes(8, 'big'), exc
        return ((sign << 15 | 0x7FFF) << 80 | mant).to_bytes(12, 'big'), exc

    if fmt in 'BWL':
        top = (1 << 8 * size - 1) - 1
        limit = -top - 1 if sign else top
        if kind == INF:
            return _integer(limit, size), OPERR
        if kind == ZERO:
            return bytes(size), 0
        q, rem, den = split(m, -e)
        inexact = INEX2 if rem else 0                                       # F-19: also beside OPERR, if it was no integer
        if e + m.bit_length() > 40:                                         # far too large
            return _integer(limit, size), OPERR | inexact
        q += goes_up(mode, sign, q & 1, rem, den)                           # the range test comes after rounding
        if q > top + sign:
            return _integer(limit, size), OPERR | inexact
        return _integer(-q if sign else q, size), inexact

    if fmt == 'P':
        if kind == NUM:
            return _to_packed(sign, m, e, k, mode, exc)
        return (sign << 95 | (0x7FFF << 80 if kind == INF else 0)).to_bytes(12, 'big'), exc

    if kind == NUM:
        val, exc = deliver(Exact(sign, m, e, fmt), mode)
        kind, sign, m, e = unpack(val)
    else:
        val = _special(kind, sign)
    if fmt == 'X':
        return (val >> 64 << 80 | val & MASK64).to_bytes(12, 'big'), exc
    exp_bits, frac_bits = (8, 23) if fmt == 'S' else (11, 52)
    bias = (1 << exp_bits - 1) - 1
    if kind == INF:
        body = (1 << exp_bits) - 1 << frac_bits
    elif kind == ZERO:
        body = 0
    else:
        top = e + m.bit_length() - 1
        field = max(top + bias, 1)                                          # field 0 and 1 have the same weight
        body = split(m, field - bias - frac_bits - e)[0]                    # exact: deliver() has rounded
        body += (field - 1 << frac_bits)                                    # the integer bit, if any, adds the missing 1
    return (sign << exp_bits + frac_bits | body).to_bytes(size, 'big'), exc


def _to_packed(sign, m, e, k, mode, exc):
    # decimal exponent: 10^t <= value < 10^(t+1), first from the binary one, then made right
    num, den = (m << e, 1) if e >= 0 else (m, 1 << -e)

    def reaches(t):
        return num >= den * 10 ** t if t >= 0 else num * 10 ** -t >= den
    t = (e + m.bit_length() - 1) * 30103 // 100000
    while not reaches(t):
        t -= 1
    while reaches(t + 1):
        t += 1
    digits = k if k > 0 else t + 1 - k
    if digits <= 0:                                                         # F-21: the place k names is above the first digit.
        up = goes_up(mode, sign, 0, num * 10 ** -k, den)                    # Rounded there the number is 0 or one unit: digits 0,
                                                                            # or 1 (design: not asked of the chip), exponent k
        text = sign << 95 | (k < 0) << 94 | int(str(-k % 1000), 16) << 80 | up << 64
        return text.to_bytes(12, 'big'), exc | INEX2
    digits = min(17, digits)                                                # F-21, U-FM-23
    unit = t + 1 - digits
    if unit >= 0:
        den *= 10 ** unit
    else:
        num *= 10 ** -unit
    q, rem = divmod(num, den)
    if goes_up(mode, sign, q & 1, rem, den):
        q += 1
        if q == 10 ** digits:
            t += 1
            q //= 10
    if rem:
        exc |= INEX2
    ex = abs(t)
    if ex > 999:
        exc |= OPERR
    q *= 10 ** (17 - digits)
    text = sign << 95 | (t < 0) << 94 | int(str(ex % 1000), 16) << 80 | ex // 1000 << 76 | int(str(q), 16)
    return text.to_bytes(12, 'big'), exc


# ------------------------------------------------------------------ FPSR and predicates (FM 1.4, 10)
def aexc(exc):
    """The accrued bits that an exception byte gives: IOP OVFL UNFL DZ INEX as bits 4 to 0."""
    iop = exc & (BSUN | SNAN | OPERR)
    inex = exc & (INEX1 | INEX2 | OVFL)
    return ((iop != 0) << 4 | (exc & OVFL != 0) << 3 | (exc & (UNFL | INEX2) == UNFL | INEX2) << 2
            | (exc & DZ != 0) << 1 | (inex != 0))


def fpsr_after(old, r):
    """FPSR after an arithmetic instruction.  For a store use R(None, None, exc, None)."""
    new = old & 0x0FFF00F8
    if r.cc is not None:
        new = new & ~0x0F000000 | r.cc << 24
    if r.quot is not None:
        new = new & ~0x00FF0000 | r.quot << 16
    return new | r.exc << 8 | aexc(r.exc) << 3


def predicate(p, cc):
    """(true?, is BSUN raised?)  Bit 5 is ignored, bit 4 adds BSUN, bits 3-0 choose the equation."""
    n, z, nan = bool(cc & 8), bool(cc & 4), bool(cc & 1)
    result = (
        False,                                          # F    SF
        z,                                              # EQ   SEQ
        not (nan or z or n),                            # OGT  GT
        z or not (nan or n),                            # OGE  GE
        n and not (nan or z),                           # OLT  LT
        z or n and not nan,                             # OLE  LE
        not (nan or z),                                 # OGL  GL
        z or not nan,                                   # OR   GLE   (F-11, as the chip: true with Z and NAN both set)
        nan,                                            # UN   NGLE
        nan or z,                                       # UEQ  NGL
        nan or not (n or z),                            # UGT  NLE
        nan or z or not n,                              # UGE  NLT
        nan or n and not z,                             # ULT  NGE
        nan or z or n,                                  # ULE  NGT
        nan or not z,                                   # NE   SNE   (F-11: the same)
        True,                                           # T    ST
    )[p & 15]
    return result, bool(p & 16) and nan


# ------------------------------------------------------------------ the exceptional operand (F-31, FX 4, FM 6.5)
def _as_operand(v):
    """An operand converted to extended: unnormalized numbers normalized, an infinity with mantissa 0, a NAN as it is."""
    kind, sign, m, e = unpack(v)
    return v if kind == NAN else pack(sign, m, e) if kind == NUM else _special(kind, sign)


def _wrapped(x, mode, bits, offset, limited):
    """An Exact rounded to so many bits with no range limit, its exponent rebiased and cut to 15 bits."""
    n = x.m.bit_length()
    q, rem, den = split(x.m, n - bits)
    q += goes_up(mode, x.sign, q & 1, rem, den)
    top = x.e + n - bits + q.bit_length() - 1
    field = top + BIAS + offset & 0x7FFF
    if limited and (x.force or top > 0xA000 or top <= -0x9FFF):             # (FSCALE by 2^14 or more: F-18, provisional)
        field = 0
    return x.sign << 79 | field << 64 | q << 64 - q.bit_length() if q.bit_length() <= 64 else x.sign << 79 | field << 64 | 1 << 63


def _shown(done, src, fpcr):
    """None if the field is left alone: nothing enabled, or only INEX2 or INEX1."""
    exc = done.exc
    if isinstance(done.val, Exact):
        exc |= deliver(done.val, rounding_mode(fpcr))[1]
    exc &= enables(fpcr)
    if exc & HOLD:
        return _as_operand(src)
    if exc & (OVFL | UNFL):
        return _wrapped(done.val, rounding_mode(fpcr), 64, -0x6000 if exc & OVFL else 0x6000, True)
    return None


def exceptional_operand(code, dst, src, fpcr, fmt='X'):
    """What the instruction leaves in the idle frame's exceptional operand field; None: the field keeps its value."""
    src, _ = to_extended(src, rounding_mode(fpcr), fmt)
    if code in (FCMP, FTST):
        return _as_operand(src) if op(code, dst, src, fpcr).exc & enables(fpcr) & SNAN else None
    if code in MONADIC or code in DYADIC:
        return _shown(compute(code, dst, src, fpcr), src, fpcr)
    return _shown(_transc(code, src, fpcr)[0], src, fpcr)


def movecr_exceptional_operand(offset, fpcr):
    return None if offset & 127 in PATTERNS else _shown(_movecr(offset & 127, fpcr), 0, fpcr)


def store_exceptional_operand(fmt, val, fpcr, k=None):
    """The same for FMOVE FPm to memory or Dn: the result has the format's bits and the normal bias (FX 4)."""
    exc = store(fmt, val, fpcr, k)[1] & enables(fpcr)
    if exc & HOLD:
        return _as_operand(val)
    if exc & (OVFL | UNFL):
        _, sign, m, e = unpack(val)
        return _wrapped(Exact(sign, m, e, fmt), rounding_mode(fpcr), RANGE[fmt][0], 0, False)
    return None


# ------------------------------------------------------------------ transcendentals (FI 2.2), with mpmath
FSINH, FLOGNP1, FETOXM1, FTANH, FATAN, FASIN, FATANH, FSIN, FTAN = 0x02, 0x06, 0x08, 0x09, 0x0A, 0x0C, 0x0D, 0x0E, 0x0F
FETOX, FTWOTOX, FTENTOX, FLOGN, FLOG10, FLOG2, FCOSH, FACOS, FCOS = 0x10, 0x11, 0x12, 0x14, 0x15, 0x16, 0x19, 0x1C, 0x1D
ONE = BIAS << 64 | 1 << 63
_HALFPI, _PI = 'pi/2', 'pi'
# Results for +0, -0, +infinity, -infinity.  None: the default NAN with OPERR.
_TABLE = {
    FSIN: (0, SIGN, None, None), FCOS: (ONE, ONE, None, None), FTAN: (0, SIGN, None, None),
    FASIN: (0, SIGN, None, None), FACOS: (_HALFPI, _HALFPI, None, None), FATAN: (0, SIGN, _HALFPI, _HALFPI),
    FSINH: (0, SIGN, INFINITY, INFINITY | SIGN), FCOSH: (ONE, ONE, INFINITY, INFINITY), FTANH: (0, SIGN, ONE, ONE | SIGN),
    FATANH: (0, SIGN, None, None), FETOX: (ONE, ONE, INFINITY, 0), FETOXM1: (0, SIGN, INFINITY, ONE | SIGN),
    FTWOTOX: (ONE, ONE, INFINITY, 0), FTENTOX: (ONE, ONE, INFINITY, 0),
    FLOGN: ('DZ', 'DZ', INFINITY, None), FLOG10: ('DZ', 'DZ', INFINITY, None), FLOG2: ('DZ', 'DZ', INFINITY, None),
    FLOGNP1: (0, SIGN, INFINITY, None),
}
# For a tiny x: the value the result is next to ('x' or 1), and on which side its magnitude lies for x > 0 and for x < 0.
_TINY = {
    FSIN: ('x', -1, -1), FTAN: ('x', 1, 1), FASIN: ('x', 1, 1), FATAN: ('x', -1, -1), FSINH: ('x', 1, 1), FTANH: ('x', -1, -1),
    FATANH: ('x', 1, 1), FETOXM1: ('x', 1, -1), FLOGNP1: ('x', -1, 1), FCOS: (1, -1, -1), FCOSH: (1, 1, 1),
    FETOX: (1, 1, -1), FTWOTOX: (1, 1, -1), FTENTOX: (1, 1, -1),
}


def _beside(sign, m, e, side, prec):
    """A value a hair above (side 1) or below (side -1) m x 2^e in magnitude."""
    return Exact(sign, (m << 200) + side, e - 200, prec)


def _mp(function, sign, m, e, prec):
    """function(x) by mpmath, with more and more bits until the rounding of the first 64 is beyond doubt."""
    from mpmath import mp
    size = abs(e + m.bit_length())
    work = 400 + 2 * size
    while True:
        with mp.workprec(work):
            s, man, exp, n = function(mp.ldexp(mp.mpf(-m if sign else m), e))._mpf_
            man = int(man)
        if man:
            man, exp = man << work - n, exp - (work - n)
            ones = (1 << work - 266) - 1                                    # all bits but the first 66 and, for mpmath's
            if man >> 200 & ones not in (0, ones):                          # own error, the last 200
                return Exact(int(s), (man << 1) | 1, exp - 1, prec)
        work *= 2
        if work > 1 << 18:
            raise ArithmeticError('the result seems to be exact')


def _functions():
    from mpmath import mp
    return {FSIN: mp.sin, FCOS: mp.cos, FTAN: mp.tan, FASIN: mp.asin, FACOS: mp.acos, FATAN: mp.atan, FSINH: mp.sinh,
            FCOSH: mp.cosh, FTANH: mp.tanh, FATANH: mp.atanh, FETOX: mp.exp, FETOXM1: mp.expm1, FLOGN: mp.ln, FLOGNP1: mp.log1p,
            FTWOTOX: lambda x: mp.exp(x * mp.ln(2)), FTENTOX: lambda x: mp.exp(x * mp.ln(10)),
            FLOG10: lambda x: mp.ln(x) / mp.ln(10), FLOG2: lambda x: mp.ln(x) / mp.ln(2)}


def _in_range(code, sign, m, e, prec, mode=RN):
    """The function of a finite non-zero x: a Done, never with INEX2 (the caller adds it)."""
    while m & 1 == 0:
        m, e = m >> 1, e + 1
    top = e + m.bit_length() - 1
    is_one, beyond_one = m == 1 and e == 0, top >= 0 and not (m == 1 and e == 0)
    if code in (FASIN, FACOS, FATANH) and beyond_one or code in (FLOGN, FLOG10, FLOG2) and sign:
        return INVALID
    if code == FLOGNP1 and sign and top >= 0:
        return INVALID if beyond_one else Done(INFINITY | SIGN, DZ)         # F-26
    if code == FATANH and is_one:
        return Done(_special(INF, sign), DZ)                                # F-25: the mathematical sign
    if code in (FACOS, FLOGN, FLOG10, FLOG2) and is_one and not sign:
        return Done(SIGN if code != FACOS and mode == RM else 0)            # F-18: the logarithms give -0 toward minus infinity
    if code in _TINY and top < -200:
        at, plus, minus = _TINY[code]
        side = minus if sign else plus
        return Done(_beside(sign, m, e, side, prec) if at == 'x' else _beside(0, 1, 0, side, prec))
    if top >= 16 and code in (FSINH, FCOSH, FETOX, FTWOTOX, FTENTOX, FETOXM1, FTANH) or top >= 9 and (code == FTANH or code == FETOXM1 and sign):
        if code == FTANH or code == FETOXM1 and sign:
            return Done(_beside(sign, 1, 0, -1, prec))
        down = sign and code in (FETOX, FTWOTOX, FTENTOX)
        return Done(Exact(sign if code == FSINH else 0, 1, 0, prec, -1 if down else 1))
    if e >= 0 and code == FTWOTOX:                                          # exact values: an integer power,
        return Done(Exact(0, 1, -(m << e) if sign else m << e, prec))
    if e >= 0 and code == FTENTOX and not sign:
        return Done(Exact(0, 10 ** (m << e), 0, prec))
    if code == FLOG2 and m == 1:                                            # and its inverse
        return Done(Exact(int(e < 0), abs(e), 0, prec))
    if code == FLOG10 and e >= 0:
        power = len(str(m << e)) - 1 if top < 64 + 64 else 0
        if power and 10 ** power == m << e:
            return Done(Exact(0, power, 0, prec))
    return Done(_mp(_functions()[code], sign, m, e, prec))


def _transc(code, src, fpcr):
    """[Done] or, for FSINCOS, [sine, cosine]."""
    if code & 0x78 == 0x30:
        sine, cosine = _transc(FSIN, src, fpcr)[0], _transc(FCOS, src, fpcr)[0]
        return [sine, cosine]
    if code not in _TABLE:
        raise ValueError(f'extension ${code:02X}')
    kind, sign, m, e = unpack(src)
    prec = precision(fpcr)
    if kind == NAN:
        return [Done(src | QUIET, 0 if src & QUIET else SNAN)]
    if kind == NUM:
        done = _in_range(code, sign, m, e, prec, rounding_mode(fpcr))
        if isinstance(done.val, Exact):                                     # F-22: INEX2 for all of these
            done = Done(done.val, done.exc | INEX2)
        return [done]
    entry = _TABLE[code][(2 if kind == INF else 0) + sign]
    if entry is None:
        return [INVALID]
    if entry == 'DZ':
        return [Done(INFINITY | SIGN, DZ)]
    if entry == _HALFPI:
        m, e = CONSTANTS[0x00]
        return [Done(Exact(sign if code == FATAN else 0, m, e - 1, prec), INEX2)]
    if kind == INF and entry & ~SIGN == INFINITY:                           # (F-12: an infinity from an infinite operand keeps its integer bit,
        entry |= src & 1 << 63                                              #  here as in the other operations; the chip was not asked)
    return [Done(entry)]


def transc(code, src, fpcr, fmt='X'):
    """Correctly rounded results.  For FSINCOS ($30 to $37) the list is [sine, cosine]: both carry the instruction's whole
    exception byte, and the condition codes are the sine's; the cosine's cc is None."""
    src, inex1 = to_extended(src, rounding_mode(fpcr), fmt)
    done = _transc(code, src, fpcr)
    out = [finish(Done(d.val, d.exc | inex1), fpcr) for d in done]
    if len(out) == 2:
        exc = out[0].exc | out[1].exc
        cosine = out[1].val
        if cosine is None:                                                  # F-14: the cosine register is written all the same,
            cosine = done[1].val                                            # with the NaN that the result would have been
            assert not isinstance(cosine, Exact)
        out = [out[0]._replace(exc=exc), out[1]._replace(exc=exc, cc=None, val=cosine)]
    return out
