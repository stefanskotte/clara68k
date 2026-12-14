#!/usr/bin/env python3
"""Generator of randomised single-instruction test records for a 68020.

Usage: gen.py [--seed N] [--count N] [--only PREFIX] [--modes LABELS] [--irq FRACTION] > tests.in

Each record is one instruction with a random processor state.  The
instruction encodings come from the Motorola manuals (the tables here
are this project's own).  The records hold no expected results: those
are added by the Musashi runner (tools/oracle) and checked by
compare.py.  The format is described in tests/FORMAT.md.

The generator uses the manual-derived model (m68k_model.py) only as a
filter: it throws away candidates that would jump to an odd address,
that would overwrite their own instruction, or that use something the
manual calls undefined or reserved.
"""
import argparse
import random
import sys

import m68k_model as mm
from m68k_model import (M_DN, M_AN, M_IND, M_POST, M_PRE, M_D16, M_IDX, M_ABSW,
                        M_ABSL, M_PCD, M_PCX, M_IMM, ALL, DATA, CTRL, ALT, DALT,
                        MALT, CALT, DATA_NOIMM, MASK, M32, sx)
from fmt import Rec
from runmodel import run_model

BWL = "bwl"
EDGE = [0, 1, 2, 3, 0x7F, 0x80, 0x81, 0xFF, 0x100, 0x7FFF, 0x8000, 0x8001,
        0xFFFF, 0x10000, 0x7FFFFFFF, 0x80000000, 0x80000001, 0xFFFFFFFF,
        0xFFFFFFFE, 0xFFFF0000, 0xFFFF8000, 0xFFFFFF80, 0x55555555, 0xAAAAAAAA]
CC = ["t", "f", "hi", "ls", "cc", "cs", "ne", "eq", "vc", "vs", "pl", "mi",
      "ge", "lt", "gt", "le"]
MODE_LABEL = ["dn", "an", "ind", "post", "pre", "d16", None, "absw", "absl",
              "pcd16", None, "imm"]
SR, PC, VBR, SFC, DFC, CACR, CAAR = 18, 19, 20, 21, 22, 23, 24
USP, ISP, MSP = 15, 16, 17


class Retry(Exception):
    pass


class EA:
    def __init__(self, mode, reg, ext, label, loc):
        self.mode, self.reg, self.ext, self.label, self.loc = mode, reg, ext, label, loc
        self.bits = (mode << 3) | reg


class T:
    """One test being built: a random state plus helpers to encode operands."""

    def __init__(self, rng):
        self.rng = rng
        r = self.rec = Rec()
        g = rng.getrandbits
        r.seed = g(32)
        for i in range(8):
            r.regs[i] = self.rv(2)
        for i in range(8, 18):
            r.regs[i] = g(32) & (~1 if rng.random() < 0.8 else ~0)
        for i in (USP, ISP, MSP):
            if rng.random() < 0.94:
                r.regs[i] &= ~3
        t = rng.choice([0, 0, 0, 0, 0, 0, 0, 0, 0x8000, 0x4000])
        r.regs[SR] = t | (g(1) << 13) | (g(1) << 12) | (g(3) << 8) | g(5)
        r.regs[PC] = rng.randrange(0x1000, 0xFFFF0000) & ~1
        r.regs[VBR] = g(32) & (~3 if rng.random() < 0.9 else ~1)
        r.regs[SFC], r.regs[DFC] = g(3), g(3)
        r.regs[CACR] = g(2)
        r.regs[CAAR] = g(32)
        r.hbase = rng.randrange(0x1000, 0xFFFF0000) & ~1

    # ------------------------------------------------------------ values
    def rv(self, size=2):
        rng = self.rng
        x = rng.random()
        if x < 0.3:
            v = rng.choice(EDGE)
        elif x < 0.4:
            v = rng.getrandbits(5)
        elif x < 0.47:
            v = -rng.getrandbits(5)
        else:
            v = rng.getrandbits(32)
        return v & MASK[size]

    def bcd(self):
        return (self.rng.randrange(10) << 4) | self.rng.randrange(10)

    @property
    def pc(self):
        return self.rec.regs[PC]

    @property
    def sr(self):
        return self.rec.regs[SR]

    def sp_index(self):
        if not self.sr & 0x2000:
            return USP
        return MSP if self.sr & 0x1000 else ISP

    def a(self, n):
        return self.rec.regs[8 + n if n < 7 else self.sp_index()]

    def set_a(self, n, v):
        self.rec.regs[8 + n if n < 7 else self.sp_index()] = v & M32

    def d(self, n):
        return self.rec.regs[n]

    def set_d(self, n, size, v):
        self.rec.regs[n] = (self.rec.regs[n] & ~MASK[size] & M32) | (v & MASK[size])

    def plant(self, addr, size, v):
        n = 1 << size
        self.rec.mem.append((addr & M32, (v & MASK[size]).to_bytes(n, "big")))

    def plant_bytes(self, addr, b):
        self.rec.mem.append((addr & M32, bytes(b)))

    def set_loc(self, loc, size, v):
        if loc is None:
            return
        if loc[0] == "d":
            self.set_d(loc[1], size, v)
        elif loc[0] == "a":
            self.set_a(loc[1], v)
        elif loc[0] == "m":
            self.plant(loc[1], size, v)

    # ----------------------------------------------------------- operands
    def index_ext(self, base, pcrel):
        """Brief or full extension word(s).  Returns (words, label)."""
        rng = self.rng
        w = (rng.getrandbits(4) << 12) | (rng.getrandbits(1) << 11) | (rng.getrandbits(2) << 9)
        if rng.random() < 0.4:
            return [w | rng.getrandbits(8)], "ix8"
        w |= 0x100 | (rng.getrandbits(1) << 7)
        bdsz = rng.choice([1, 2, 3])
        w |= bdsz << 4
        kind = rng.choice(["none", "none", "pre", "post", "ind"])
        words = []
        if bdsz == 2:
            words.append(rng.getrandbits(16))
        elif bdsz == 3:
            words += [rng.getrandbits(16), rng.getrandbits(16)]
        if kind == "none":
            w |= rng.getrandbits(1) << 6
            return [w] + words, "ixf"
        odsz = rng.choice([1, 2, 3])
        if kind == "ind":
            w |= 0x40 | odsz
        elif kind == "pre":
            w |= odsz
        else:
            w |= 4 | odsz
        if odsz == 2:
            words.append(rng.getrandbits(16))
        elif odsz == 3:
            words += [rng.getrandbits(16), rng.getrandbits(16)]
        return [w] + words, "ix" + kind

    def ea(self, allowed, size, pre=0, value=None, plant=True, known=False,
           even=False, noreg=()):
        """Pick an addressing mode from `allowed` and encode it.

        pre: number of words between the operation word and this
        operand's extension words (for PC-relative addresses).
        value: operand value to arrange where the generator knows the
        operand's location.  plant: if no value is given, usually arrange
        a biased one anyway.  known: only modes whose operand location
        the generator knows.  even: make the address even (jump targets).
        """
        rng = self.rng
        modes = sorted(allowed)
        if known:
            modes = [m for m in modes if m not in (M_IDX, M_PCX)]
        weights = [3 if m in (M_IDX, M_PCX) else 1 for m in modes]
        m = rng.choices(modes, weights)[0]
        if value is None and plant and rng.random() < 0.7:
            value = self.rv(size)
        n = 1 << size
        extaddr = (self.pc + 2 + 2 * pre) & M32
        reg = rng.randrange(8)
        while reg in noreg:
            reg = rng.randrange(8)
        ext, loc, label = [], None, MODE_LABEL[m]
        if m == M_DN:
            loc = ("d", reg)
        elif m == M_AN:
            loc = ("a", reg)
        elif m in (M_IND, M_POST, M_PRE):
            if reg == 7 and n == 1:
                n = 2
            if even:
                self.set_a(reg, self.a(reg) & ~1)
            addr = self.a(reg) - (n if m == M_PRE else 0)
            loc = ("m", addr & M32)
        elif m == M_D16:
            disp = rng.choice([rng.getrandbits(16), rng.getrandbits(4), -rng.getrandbits(4) & 0xFFFF])
            if even and (self.a(reg) + disp) & 1:
                disp ^= 1
            ext = [disp]
            loc = ("m", (self.a(reg) + sx(disp, 16)) & M32)
        elif m == M_IDX:
            ext, label = self.index_ext(self.a(reg), False)
        elif m == M_ABSW:
            w = rng.getrandbits(16) & (~1 if even else ~0)
            ext, reg = [w], 0
            loc = ("m", sx(w, 16) & M32)
        elif m == M_ABSL:
            addr = rng.getrandbits(32) & (~1 if even else ~0)
            ext, reg = [addr >> 16, addr & 0xFFFF], 1
            loc = ("m", addr)
        elif m == M_PCD:
            disp = rng.getrandbits(16) & (~1 if even else ~0)
            ext, reg = [disp], 2
            loc = ("m", (extaddr + sx(disp, 16)) & M32)
        elif m == M_PCX:
            reg = 3
            ext, label = self.index_ext(extaddr, True)
            label = "pc" + label
        elif m == M_IMM:
            reg = 4
            v = self.rv(size) if value is None else value & MASK[size]
            ext = [v >> 16, v & 0xFFFF] if size == 2 else [v]
            loc = ("i",)
        if value is not None and loc is not None and loc[0] != "i":
            self.set_loc(loc, size, value)
        return EA(m if m < 7 else 7, reg, ext, label, loc)


def imm_words(v, size):
    v &= MASK[size]
    return [v >> 16, v & 0xFFFF] if size == 2 else [v]


# ------------------------------------------------------------ instructions
# Every generator takes a T and returns (name, [words]).

GENS = []


def gen(weight=1):
    def deco(fn):
        GENS.append((weight, fn))
        return fn
    return deco


@gen(6)
def g_immop(t):
    kind, name = t.rng.choice([(0, "ori"), (1, "andi"), (2, "subi"), (3, "addi"),
                               (5, "eori"), (6, "cmpi")])
    sz = t.rng.randrange(3)
    iw = imm_words(t.rv(sz), sz)
    e = t.ea(DATA_NOIMM if kind == 6 else DALT, sz, pre=len(iw))
    return "%s.%s:%s" % (name, BWL[sz], e.label), [(kind << 9) | (sz << 6) | e.bits] + iw + e.ext


@gen(2)
def g_immsr(t):
    kind, name = t.rng.choice([(0, "ori"), (1, "andi"), (5, "eori")])
    sz = t.rng.randrange(2)
    imm = t.rng.getrandbits(16) if sz else t.rng.getrandbits(8)
    return "%s_to_%s" % (name, "sr" if sz else "ccr"), [(kind << 9) | (sz << 6) | 0x3C, imm]


@gen(6)
def g_bit(t):
    kind = t.rng.randrange(4)
    name = ["btst", "bchg", "bclr", "bset"][kind]
    if t.rng.random() < 0.5:
        dn = t.rng.randrange(8)
        if t.rng.random() < 0.7:
            t.set_d(dn, 2, t.rng.getrandbits(6))
        e = t.ea(DATA if kind == 0 else DALT, 0)
        return "%s_dyn:%s" % (name, e.label), [0x0100 | (dn << 9) | (kind << 6) | e.bits] + e.ext
    n = t.rng.getrandbits(8) if t.rng.random() < 0.2 else t.rng.getrandbits(5)
    e = t.ea(DATA_NOIMM if kind == 0 else DALT, 0, pre=1)
    return "%s_imm:%s" % (name, e.label), [0x0800 | (kind << 6) | e.bits, n] + e.ext


@gen(1)
def g_movep(t):
    opm = t.rng.randrange(4)
    name = ["movep.w_m2r", "movep.l_m2r", "movep.w_r2m", "movep.l_r2m"][opm]
    return name, [0x0108 | (t.rng.randrange(8) << 9) | (opm << 6) | t.rng.randrange(8),
                  t.rng.getrandbits(16)]


@gen(4)
def g_chk2(t):
    rng = t.rng
    sz = rng.randrange(3)
    rn = rng.randrange(16)
    chk = rng.getrandbits(1)
    e = t.ea(CTRL, sz, pre=1, plant=False)
    if e.loc and rng.random() < 0.8:
        n = 1 << sz
        r = t.rec.regs[rn] if rn < 8 else t.a(rn - 8)
        r &= MASK[sz]
        case = rng.randrange(6)
        lo, hi = t.rv(sz), t.rv(sz)
        if case == 0:
            lo = r
        elif case == 1:
            hi = r
        elif case == 2:
            lo, hi = (r - rng.randrange(1, 9)) & MASK[sz], (r + rng.randrange(1, 9)) & MASK[sz]
        elif case == 3:
            lo, hi = (r + 1) & MASK[sz], (r + rng.randrange(2, 9)) & MASK[sz]
        t.plant(e.loc[1], sz, lo)
        t.plant(e.loc[1] + n, sz, hi)
    name = "%s.%s_%s:%s" % ("chk2" if chk else "cmp2", BWL[sz], "an" if rn >= 8 else "dn", e.label)
    return name, [(sz << 9) | 0x00C0 | e.bits, (rn << 12) | (chk << 11)] + e.ext


@gen(3)
def g_cas(t):
    rng = t.rng
    sz = rng.randrange(3)
    dc, du = rng.randrange(8), rng.randrange(8)
    v = t.d(dc) if rng.random() < 0.5 else None
    e = t.ea(MALT, sz, pre=1, value=v)
    return "cas.%s:%s" % (BWL[sz], e.label), [0x08C0 | ((sz + 1) << 9) | e.bits, (du << 6) | dc] + e.ext


@gen(2)
def g_cas2(t):
    rng = t.rng
    sz = rng.choice([1, 2])
    dc1, dc2 = rng.sample(range(8), 2)
    du1, du2 = rng.randrange(8), rng.randrange(8)
    rn1, rn2 = rng.sample(range(16), 2)
    if EXTRA:
        # the corners the plain mix never makes: the same compare register twice,
        # and a compare register that is also the second address
        x = rng.random()
        if x < 0.25:
            dc2 = dc1
        elif x < 0.40 and rn1 != dc1:
            rn2 = dc1
    val = lambda rn: t.rec.regs[rn] if rn < 8 else t.a(rn - 8)
    if abs(sx(val(rn1) - val(rn2), 32)) < 8:
        raise Retry
    x = rng.random()
    if x < 0.7:
        t.plant(val(rn1), sz, t.d(dc1))
    if x < 0.4:
        t.plant(val(rn2), sz, t.d(dc2))
    return "cas2.%s" % BWL[sz], [0x08FC | ((sz + 1) << 9),
                                 (rn1 << 12) | (du1 << 6) | dc1, (rn2 << 12) | (du2 << 6) | dc2]


@gen(2)
def g_moves(t):
    rng = t.rng
    sz = rng.randrange(3)
    rn = rng.randrange(16)
    dr = rng.getrandbits(1)
    e = t.ea(MALT, sz, pre=1)
    if e.mode in (3, 4) and rn == 8 + e.reg:
        raise Retry                     # value moved is not defined by the manual
    return ("moves.%s_%s_%s:%s" % (BWL[sz], "an" if rn >= 8 else "dn", "r2m" if dr else "m2r", e.label),
            [0x0E00 | (sz << 6) | e.bits, (rn << 12) | (dr << 11)] + e.ext)


@gen(14)
def g_move(t):
    sz = t.rng.randrange(3)
    line = (1, 3, 2)[sz]
    s = t.ea(ALL if sz else DATA, sz)
    d = t.ea(DALT, sz, pre=len(s.ext), plant=False)
    return ("move.%s:%s,%s" % (BWL[sz], s.label, d.label),
            [(line << 12) | (d.reg << 9) | (d.mode << 6) | s.bits] + s.ext + d.ext)


@gen(3)
def g_movea(t):
    sz = t.rng.choice([1, 2])
    s = t.ea(ALL, sz)
    return ("movea.%s:%s" % (BWL[sz], s.label),
            [((3, 2)[sz - 1] << 12) | (t.rng.randrange(8) << 9) | 0x40 | s.bits] + s.ext)


@gen(5)
def g_unary(t):
    k, name = t.rng.choice([(0, "negx"), (1, "clr"), (2, "neg"), (3, "not")])
    sz = t.rng.randrange(3)
    e = t.ea(DALT, sz)
    return "%s.%s:%s" % (name, BWL[sz], e.label), [0x4000 | (k << 9) | (sz << 6) | e.bits] + e.ext


@gen(3)
def g_srccr(t):
    k = t.rng.randrange(4)
    if k < 2:
        e = t.ea(DALT, 1, plant=False)
        return ("move_from_%s:%s" % (("sr", "ccr")[k], e.label), [(0x40C0, 0x42C0)[k] | e.bits] + e.ext)
    e = t.ea(DATA, 1, value=t.rng.getrandbits(16) & (0x3FFF if t.rng.random() < 0.8 else 0xFFFF))
    return ("move_to_%s:%s" % (("ccr", "sr")[k - 2], e.label), [(0x44C0, 0x46C0)[k - 2] | e.bits] + e.ext)


@gen(4)
def g_chk(t):
    rng = t.rng
    sz = rng.choice([1, 2])
    dn = rng.randrange(8)
    r = sx(t.d(dn), 8 << sz)
    v = None
    if rng.random() < 0.6:
        v = r + rng.choice([-2, -1, 0, 1, 2, 100])
    e = t.ea(DATA, sz, value=v)
    return ("chk.%s:%s" % (BWL[sz], e.label),
            [0x4000 | (dn << 9) | (0x180 if sz == 1 else 0x100) | e.bits] + e.ext)


@gen(3)
def g_lea(t):
    e = t.ea(CTRL, 2, plant=False)
    return "lea:" + e.label, [0x41C0 | (t.rng.randrange(8) << 9) | e.bits] + e.ext


@gen(2)
def g_pea(t):
    e = t.ea(CTRL, 2, plant=False)
    return "pea:" + e.label, [0x4840 | e.bits] + e.ext


@gen(3)
def g_regops(t):
    dn = t.rng.randrange(8)
    name, op = t.rng.choice([("ext.w", 0x4880), ("ext.l", 0x48C0), ("extb.l", 0x49C0),
                             ("swap", 0x4840)])
    return name, [op | dn]


@gen(1)
def g_bkpt(t):
    return "bkpt", [0x4848 | t.rng.randrange(8)]


@gen(2)
def g_nbcd(t):
    e = t.ea(DALT, 0, value=t.bcd(), known=True)
    return "nbcd:" + e.label, [0x4800 | e.bits] + e.ext


@gen(3)
def g_link(t):
    rng = t.rng
    an = rng.randrange(8)
    k = rng.randrange(3)
    if k == 0:
        return "link.w", [0x4E50 | an, rng.choice([rng.getrandbits(16), 0xFFF0, 0, 8])]
    if k == 1:
        v = rng.choice([rng.getrandbits(32), 0xFFFFFFF0, 0, 0x10000])
        return "link.l", [0x4808 | an, v >> 16, v & 0xFFFF]
    return "unlk", [0x4E58 | an]


@gen(8)
def g_movem(t):
    rng = t.rng
    sz = rng.choice([1, 2])
    mask = rng.getrandbits(16) if rng.random() < 0.7 else 1 << rng.randrange(16)
    if rng.random() < 0.5:
        e = t.ea(CALT | {M_PRE}, sz, pre=1, plant=False)
        return ("movem.%s_r2m:%s" % (BWL[sz], e.label), [0x4880 | ((sz - 1) << 6) | e.bits, mask] + e.ext)
    e = t.ea(CTRL | {M_POST}, sz, pre=1, plant=False)
    return ("movem.%s_m2r:%s" % (BWL[sz], e.label), [0x4C80 | ((sz - 1) << 6) | e.bits, mask] + e.ext)


@gen(4)
def g_tst(t):
    sz = t.rng.randrange(3)
    e = t.ea(ALL if sz else DATA, sz)
    return "tst.%s:%s" % (BWL[sz], e.label), [0x4A00 | (sz << 6) | e.bits] + e.ext


@gen(2)
def g_tas(t):
    e = t.ea(DALT, 0)
    return "tas:" + e.label, [0x4AC0 | e.bits] + e.ext


@gen(6)
def g_mull(t):
    rng = t.rng
    dl, dh = rng.sample(range(8), 2)
    signed, quad = rng.getrandbits(1), rng.getrandbits(1)
    e = t.ea(DATA, 2, pre=1)
    name = "mul%s.l%s:%s" % ("s" if signed else "u", "_64" if quad else "", e.label)
    return name, [0x4C00 | e.bits, (dl << 12) | (signed << 11) | (quad << 10) | dh] + e.ext


def div_operands(t, signed, dbits, qbits):
    """Pick (dividend, divisor): a mix of exact, small-quotient, overflowing
    and zero-divisor cases."""
    rng = t.rng
    sbits = 16 if qbits == 16 else 32
    x = rng.random()
    divisor = t.rv(1 if sbits == 16 else 2)
    if x < 0.06:
        divisor = 0
    elif divisor == 0:
        divisor = 1
    if signed and 0.06 <= x < 0.09:
        # the most negative dividend divided by -1: the one signed
        # overflow that a magnitude check can miss
        return (-(1 << 31)) & ((1 << dbits) - 1), (1 << sbits) - 1
    if x < 0.5:
        dividend = rng.getrandbits(dbits) if rng.random() < 0.5 else t.rv(2)
        return dividend & ((1 << dbits) - 1), divisor
    d = sx(divisor, sbits) if signed else divisor
    q = rng.choice([rng.getrandbits(qbits), rng.getrandbits(4), (1 << (qbits - 1)) - 1,
                    1 << (qbits - 1), (1 << qbits) - 1, (1 << (qbits - 1)) + 1])
    if signed:
        q = sx(q, qbits)
        if rng.random() < 0.15:
            q += rng.choice([-1, 1]) << qbits          # just overflowing
    r = rng.randrange(abs(d)) if d else 0
    dividend = q * d + (r if (q * d) >= 0 else -r)
    return dividend & ((1 << dbits) - 1), divisor


@gen(8)
def g_divl(t):
    rng = t.rng
    signed, quad = rng.getrandbits(1), rng.getrandbits(1)
    dq = rng.randrange(8)
    dr = rng.randrange(8)
    if not quad and rng.random() < 0.4:
        dr = dq                         # quotient only
    if quad and dr == dq:
        raise Retry
    dividend, divisor = div_operands(t, signed, 64 if quad else 32, 32)
    e = t.ea(DATA, 2, pre=1, value=divisor)
    t.set_d(dq, 2, dividend)
    if quad:
        t.set_d(dr, 2, dividend >> 32)
    form = "_64" if quad else ("_rem" if dr != dq else "")
    name = "div%s.l%s:%s" % ("s" if signed else "u", form, e.label)
    return name, [0x4C40 | e.bits, (dq << 12) | (signed << 11) | (quad << 10) | dr] + e.ext


@gen(6)
def g_divw(t):
    signed = t.rng.getrandbits(1)
    dn = t.rng.randrange(8)
    dividend, divisor = div_operands(t, signed, 32, 16)
    e = t.ea(DATA, 1, value=divisor)
    t.set_d(dn, 2, dividend)
    return ("div%s.w:%s" % ("s" if signed else "u", e.label),
            [(0x81C0 if signed else 0x80C0) | (dn << 9) | e.bits] + e.ext)


@gen(4)
def g_mulw(t):
    signed = t.rng.getrandbits(1)
    e = t.ea(DATA, 1)
    return ("mul%s.w:%s" % ("s" if signed else "u", e.label),
            [(0xC1C0 if signed else 0xC0C0) | (t.rng.randrange(8) << 9) | e.bits] + e.ext)


@gen(7)
def g_trap(t):
    rng = t.rng
    k = rng.randrange(7)
    if k == 0:
        return "trap", [0x4E40 | rng.randrange(16)]
    if k == 1:
        return "trapv", [0x4E76]
    cc = rng.randrange(16)
    form = rng.choice([2, 3, 4])
    words = [0x50F8 | (cc << 8) | form] + [rng.getrandbits(16) for _ in range({2: 1, 3: 2, 4: 0}[form])]
    return "trap%s%s" % (CC[cc], {2: ".w", 3: ".l", 4: ""}[form]), words


@gen(4)
def g_system(t):
    rng = t.rng
    k = rng.randrange(6)
    if k == 0:
        return "move_to_usp", [0x4E60 | rng.randrange(8)]
    if k == 1:
        return "move_from_usp", [0x4E68 | rng.randrange(8)]
    if k == 2:
        return "reset", [0x4E70]
    if k == 3:
        return "nop", [0x4E71]
    sr = rng.getrandbits(16)
    if sr & 0xC000 == 0xC000:
        sr &= 0x7FFF
    return "stop", [0x4E72, sr]


def plant_return(t, sp):
    target = t.rng.getrandbits(32) & ~1
    t.plant(sp, 2, target)


@gen(4)
def g_return(t):
    rng = t.rng
    sp = t.a(7)
    k = rng.randrange(3)
    if k == 0:
        plant_return(t, sp)
        return "rts", [0x4E75]
    if k == 1:
        plant_return(t, sp)
        return "rtd", [0x4E74, rng.choice([rng.getrandbits(16), 0, 8, 0xFFF8])]
    t.plant(sp, 1, rng.getrandbits(16))
    plant_return(t, sp + 2)
    return "rtr", [0x4E77]


@gen(5)
def g_rte(t):
    """RTE with a frame built on the active stack: formats 0, 1 and 2, and
    the formats a 68020 rejects with a format error."""
    rng = t.rng
    r = t.rec.regs
    sr_now = r[SR]
    sps = {USP: r[USP], ISP: r[ISP], MSP: r[MSP]}
    label = ""
    for depth in range(4):
        idx = USP if not sr_now & 0x2000 else (MSP if sr_now & 0x1000 else ISP)
        sp = sps[idx]
        x = rng.random()
        fmt = 0 if x < 0.45 else 2 if x < 0.65 else 1 if x < 0.85 else rng.choice(
            [3, 4, 5, 6, 7, 8, 12, 13, 14, 15])
        if depth == 3 and fmt == 1:
            fmt = 0
        sr = rng.getrandbits(16)
        if rng.random() < 0.7:
            sr &= 0x3FFF
        elif sr & 0xC000 == 0xC000:
            sr &= 0xBFFF
        t.plant(sp, 1, sr)
        t.plant(sp + 2, 2, rng.getrandbits(32) & ~1)
        t.plant(sp + 6, 1, (fmt << 12) | rng.getrandbits(12))
        label += "%x" % fmt
        if fmt != 1:
            break
        sps[idx] = (sp + 8) & M32
        sr_now = sr & 0xF71F
    return "rte:fmt" + label, [0x4E73]


@gen(3)
def g_movec(t):
    rng = t.rng
    code = rng.choice([0x000, 0x001, 0x002, 0x800, 0x801, 0x802, 0x803, 0x804])
    bad = rng.random() < 0.1
    if bad:
        code = rng.choice([0x003, 0x004, 0x005, 0x006, 0x007, 0x008, 0x805, 0x806, 0x807,
                           0x808, 0x400, 0xFFF, rng.getrandbits(12) | 0x010])
    to = rng.getrandbits(1)
    rn = rng.randrange(16)
    name = "movec_%s:%s" % ("to" if to else "from", "bad" if bad else "%03x" % code)
    return name, [0x4E7A | to, (rn << 12) | code]


@gen(5)
def g_jump(t):
    jsr = t.rng.getrandbits(1)
    e = t.ea(CTRL, 2, plant=False, even=True)
    return ("jsr:" if jsr else "jmp:") + e.label, [(0x4E80 if jsr else 0x4EC0) | e.bits] + e.ext


@gen(5)
def g_quick(t):
    sub = t.rng.getrandbits(1)
    sz = t.rng.randrange(3)
    e = t.ea(ALT if sz else DALT, sz)
    return ("%s.%s:%s" % ("subq" if sub else "addq", BWL[sz], e.label),
            [0x5000 | (t.rng.randrange(8) << 9) | (sub << 8) | (sz << 6) | e.bits] + e.ext)


@gen(3)
def g_scc(t):
    cc = t.rng.randrange(16)
    e = t.ea(DALT, 0, plant=False)
    return "s%s:%s" % (CC[cc], e.label), [0x50C0 | (cc << 8) | e.bits] + e.ext


@gen(3)
def g_dbcc(t):
    rng = t.rng
    cc = rng.randrange(16)
    dn = rng.randrange(8)
    if rng.random() < 0.4:
        t.set_d(dn, 1, rng.choice([0, 1, 0xFFFF, 2]))
    return "db%s" % CC[cc], [0x50C8 | (cc << 8) | dn, rng.getrandbits(16) & ~1]


@gen(8)
def g_branch(t):
    rng = t.rng
    cc = rng.randrange(16)
    name = {0: "bra", 1: "bsr"}.get(cc, "b" + CC[cc])
    k = rng.randrange(3)
    if k == 0:
        d = rng.getrandbits(8) & ~1
        if d == 0:
            d = 2
        return name + ".b", [0x6000 | (cc << 8) | d]
    if k == 1:
        return name + ".w", [0x6000 | (cc << 8), rng.getrandbits(16) & ~1]
    d = rng.getrandbits(32) & ~1
    return name + ".l", [0x60FF | (cc << 8), d >> 16, d & 0xFFFF]


@gen(1)
def g_moveq(t):
    return "moveq", [0x7000 | (t.rng.randrange(8) << 9) | t.rng.getrandbits(8)]


@gen(8)
def g_logic(t):
    rng = t.rng
    line, name = rng.choice([(8, "or"), (12, "and")])
    sz = rng.randrange(3)
    dn = rng.randrange(8)
    if rng.getrandbits(1):
        e = t.ea(MALT, sz)
        return ("%s.%s_r2m:%s" % (name, BWL[sz], e.label),
                [(line << 12) | (dn << 9) | 0x100 | (sz << 6) | e.bits] + e.ext)
    e = t.ea(DATA, sz)
    return ("%s.%s:%s" % (name, BWL[sz], e.label),
            [(line << 12) | (dn << 9) | (sz << 6) | e.bits] + e.ext)


@gen(4)
def g_bcd(t):
    rng = t.rng
    op, name = rng.choice([(0x8100, "sbcd"), (0xC100, "abcd")])
    rx, ry = rng.randrange(8), rng.randrange(8)
    if rng.getrandbits(1):
        t.set_d(ry, 0, t.bcd())
        t.set_d(rx, 0, t.bcd())
        return name + ":dn", [op | (rx << 9) | ry]
    step = lambda r: 2 if r == 7 else 1
    sa = t.a(ry) - step(ry)
    t.plant(sa, 0, t.bcd())
    da = (sa if rx == ry else t.a(rx)) - step(rx)
    t.plant(da, 0, t.bcd())
    return name + ":pre", [op | (rx << 9) | 8 | ry]


@gen(3)
def g_pack(t):
    rng = t.rng
    unpk = rng.getrandbits(1)
    rm = rng.getrandbits(1)
    adj = rng.choice([rng.getrandbits(16), 0, 0x3030])
    return ("%s:%s" % ("unpk" if unpk else "pack", "pre" if rm else "dn"),
            [(0x8180 if unpk else 0x8140) | (rng.randrange(8) << 9) | (rm << 3) | rng.randrange(8), adj])


@gen(12)
def g_addsub(t):
    rng = t.rng
    line, name = rng.choice([(9, "sub"), (13, "add")])
    sz = rng.randrange(3)
    dn = rng.randrange(8)
    k = rng.randrange(4)
    if k == 0:
        e = t.ea(MALT, sz)
        return ("%s.%s_r2m:%s" % (name, BWL[sz], e.label),
                [(line << 12) | (dn << 9) | 0x100 | (sz << 6) | e.bits] + e.ext)
    if k == 1:
        sz = rng.choice([1, 2])
        e = t.ea(ALL, sz)
        return ("%sa.%s:%s" % (name, BWL[sz], e.label),
                [(line << 12) | (dn << 9) | (0x1C0 if sz == 2 else 0x0C0) | e.bits] + e.ext)
    if k == 2:
        rm = rng.getrandbits(1)
        return ("%sx.%s:%s" % (name, BWL[sz], "pre" if rm else "dn"),
                [(line << 12) | (dn << 9) | 0x100 | (sz << 6) | (rm << 3) | rng.randrange(8)])
    e = t.ea(ALL if sz else DATA, sz)
    return ("%s.%s:%s" % (name, BWL[sz], e.label),
            [(line << 12) | (dn << 9) | (sz << 6) | e.bits] + e.ext)


@gen(8)
def g_cmp(t):
    rng = t.rng
    sz = rng.randrange(3)
    dn = rng.randrange(8)
    k = rng.randrange(4)
    if k == 0:
        v = t.d(dn) if rng.random() < 0.3 else None
        e = t.ea(ALL if sz else DATA, sz, value=v)
        return "cmp.%s:%s" % (BWL[sz], e.label), [0xB000 | (dn << 9) | (sz << 6) | e.bits] + e.ext
    if k == 1:
        sz = rng.choice([1, 2])
        e = t.ea(ALL, sz)
        return ("cmpa.%s:%s" % (BWL[sz], e.label),
                [0xB000 | (dn << 9) | (0x1C0 if sz == 2 else 0x0C0) | e.bits] + e.ext)
    if k == 2:
        e = t.ea(DALT, sz)
        return "eor.%s:%s" % (BWL[sz], e.label), [0xB100 | (dn << 9) | (sz << 6) | e.bits] + e.ext
    return "cmpm.%s" % BWL[sz], [0xB108 | (dn << 9) | (sz << 6) | rng.randrange(8)]


@gen(1)
def g_exg(t):
    rng = t.rng
    op, name = rng.choice([(0xC140, "exg_dd"), (0xC148, "exg_aa"), (0xC188, "exg_da")])
    return name, [op | (rng.randrange(8) << 9) | rng.randrange(8)]


SHIFT = ["as", "ls", "rox", "ro"]


@gen(12)
def g_shift(t):
    rng = t.rng
    kind = rng.randrange(4)
    left = rng.getrandbits(1)
    name = SHIFT[kind] + ("l" if left else "r")
    k = rng.randrange(5)
    if k == 0:
        e = t.ea(MALT, 1)
        return name + "_mem:" + e.label, [0xE0C0 | (kind << 9) | (left << 8) | e.bits] + e.ext
    sz = rng.randrange(3)
    cnt = rng.randrange(8)
    ir = k >= 3
    if ir and rng.random() < 0.85:
        t.set_d(cnt, 2, rng.choice([rng.randrange(72), rng.randrange(72) | (rng.getrandbits(26) << 6)]))
    return ("%s.%s_%s" % (name, BWL[sz], "reg" if ir else "imm"),
            [0xE000 | (cnt << 9) | (left << 8) | (sz << 6) | (ir << 5) | (kind << 3) | rng.randrange(8)])


EXTRA = False       # --extra


BF = ["bftst", "bfextu", "bfchg", "bfexts", "bfclr", "bfffo", "bfset", "bfins"]


@gen(14)
def g_bitfield(t):
    rng = t.rng
    kind = rng.randrange(8)
    ro = kind in (0, 1, 3, 5)
    do, dw = rng.random() < 0.4, rng.random() < 0.4
    off, wid = rng.randrange(32), rng.randrange(32)
    if EXTRA and rng.random() < 0.5:
        wid = rng.choice([0, 1, 25, 26, 27, 28, 29, 30, 31])       # wide fields: up to five bytes in memory
    if do:
        off &= 7
        if rng.random() < 0.8:
            t.set_d(off, 2, rng.choice([rng.randrange(-80, 80), rng.randrange(32)]))
    if dw:
        wid &= 7
        if rng.random() < 0.5:
            t.set_d(wid, 2, rng.randrange(40))
    e = t.ea((CTRL if ro else CALT) | {M_DN}, 2, pre=1, plant=False)
    # the register field exists only for BFEXTU, BFEXTS, BFFFO and BFINS;
    # the other four have zeros there
    dn = rng.randrange(8) if kind in (1, 3, 5, 7) else 0
    ext = (dn << 12) | (do << 11) | (off << 6) | (dw << 5) | wid
    return ("%s%s%s:%s" % (BF[kind], "_do" if do else "", "_dw" if dw else "", e.label),
            [0xE8C0 | (kind << 8) | e.bits, ext] + e.ext)


@gen(2)
def g_trapline(t):
    rng = t.rng
    k = rng.randrange(3)
    if k == 0:
        return "line_a", [0xA000 | rng.getrandbits(12)]
    if k == 1:
        return "line_f", [0xF000 | rng.getrandbits(12)]
    return "illegal", [0x4AFC]


# ----------------------------------------------------------------- driver
def build(rng, fn, irq_fraction):
    """Build one record with generator fn; None if it must be thrown away."""
    t = T(rng)
    try:
        name, words = fn(t)
    except Retry:
        return None
    rec = t.rec
    rec.name = name
    rec.code = (rec.regs[PC], b"".join(w.to_bytes(2, "big") for w in words))
    if rng.random() < irq_fraction:
        rec.irq = rng.randrange(1, 8)
        rec.name = "irq%d+%s" % (rec.irq, name)
    cpu = run_model(rec)
    if cpu.notes or cpu.pc & 1:
        return None
    if rec.irq and cpu.exc != 24 + rec.irq and ((cpu.sr >> 8) & 7) < rec.irq:
        # the instruction lowered the interrupt mask below the pending
        # level: when the interrupt is then taken is a matter of timing
        return None
    lo, n = rec.code[0], len(rec.code[1]) + 16
    for a in cpu.mem.written:
        if (a - lo) & M32 < n:
            return None
    return rec


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--seed", type=int, default=1)
    ap.add_argument("--count", type=int, default=1000)
    ap.add_argument("--only", default="", help="keep only names starting with this (or with one of these, comma-separated)")
    ap.add_argument("--extra", action="store_true", help="add the corner cases of session S4d (CAS2 with "
                    "shared registers, wide bit fields); without it the output is what it always was")
    ap.add_argument("--irq", type=float, default=0.03)
    ap.add_argument("--modes", default="", help="keep only records with one of these addressing-mode "
                    "labels (comma-separated, for example ixf,ixpre,ixpost,ixind,pcixf,pcixpre,pcixpost,pcixind)")
    args = ap.parse_args()
    modes = set(args.modes.split(",")) if args.modes else None
    global EXTRA
    EXTRA = args.extra
    only = tuple(args.only.split(","))
    rng = random.Random(args.seed)
    fns = [f for _, f in GENS]
    weights = [w for w, _ in GENS]
    n = 0
    while n < args.count:
        fn = rng.choices(fns, weights)[0]
        rec = build(rng, fn, args.irq)
        if rec is None or not rec.name.split("+")[-1].startswith(only):
            continue
        if modes and not modes & set(rec.name.split("+")[-1].partition(":")[2].split(",")):
            continue
        rec.name += "#%d.%d" % (args.seed, n)
        rec.write(sys.stdout)
        n += 1


if __name__ == "__main__":
    main()
