#!/usr/bin/env python3
"""tools/mmu/probe2.py: the cases of the second MMU probe (tools/mmu/probe2/main.c), asked of the reference model.

The second probe is the first one again (tools/mmu/probe1.py: the same tables at the same offsets, the same
names) with one case added to group R (R4B) and with group Q. This file builds group Q's tables as the probe
does and asks tools/mmu/mmu_model.py; cases() gives every case of the second probe that the model answers,
with the fields its result line has. tools/mmu/test_chip.py compares them with the chip's lines in
tests/mmu/chip/probe2/.

Three kinds of answer, as in probe1.py: every field of the line; the first frame only (what follows is the
continuation after a fault, which is the core's: docs/MMU_SPEC.md section 10); not asked (NOT_MODELLED).
"""
import probe1
from probe1 import Env, PG, WA, sig, place, frame_of, BT, PP, WIN, COVER, NOLIM, TC3, LA3, FM3
from mmu_model import M_I

FIRST_ONLY = {}                 # id -> what of the line is not compared, and why (filled below)


class Env2(Env):
    """The probe's world with the builders of group Q."""

    def mk_lim2(self, var):
        self.build(TC3, LA3, 5, 'lll', PG(2))
        e = self.P.ent[1]
        if var == 0:
            self.s(e, 2 << 16 | 0xFC03)
        elif var == 1:
            self.s(e, 0x80000000 | 4 << 16 | 0xFC03)
        else:
            self.s(e, 2 << 16 | 0xFC01)
            self.s(e, PG(0), 1)

    def mk_sx(self, var):
        if var < 2:
            self.build(TC3, LA3, 5, 'lll', PG(2))
            e = self.P.ent[1 - var]
            self.s(e, NOLIM | 0xFD01)
            self.s(e, (PG(0) - (5 << 18)) if var else PG(0), 1)
        else:
            self.build(TC3 | 0x02000000, LA3, 1, 'lll', PG(2))
            self.s(self.P.ent[2], self.g(self.P.ent[2]) | 0x100)
            c = list(self.P.crp)
            self.build(TC3 | 0x02000000, LA3, 5, 'lll', PG(4))
            self.s(self.P.ent[2], self.g(self.P.ent[2]) | 0x100)
            self.P.srp = list(self.P.crp)
            self.P.crp = c

    def mk_rp2(self, var):
        self.build(TC3, LA3, 5, 'sss', PG(2))
        if var == 0:
            self.P.crp = [NOLIM | 1, (PG(8) - (LA3 & ~0xFFF) + 0x124) & 0xFFFFFFFF]
        else:
            self.P.crp[1] |= 15
        self.P.srp = list(self.P.crp)

    def mk_pd2(self, var):
        lg = var & 1
        self.build(TC3, LA3, 5, FM3[lg], PG(2))
        e = self.P.ent
        if var < 2:
            if lg:
                self.s(e[2], self.g(e[2], 1) | 0x804, 1)
            else:
                self.s(e[2], self.g(e[2]) | 0x800)
        elif lg:
            self.s(e[1], NOLIM | 0xFC01)
            self.s(e[1], PG(0) | 0x804, 1)
        else:
            self.s(e[1], PG(0) | 0x800 | 1)

    def mk_fclind(self, var=0):
        x = self.talloc(16)
        self.build(TC3 | 0x01000000, LA3, 5, 'ssss', PG(2))
        self.s(x, PG(2) | 1)
        self.s(self.P.ent[3], (BT + x) | 2)

    def mk_many64(self):
        self.build(TC3, WA(0), 5, 'sss', PG(8))
        c = self.P.tab[2]
        for i in range(64):
            self.s(c, PG(8 + i % 48) | 1, i)


def a1s(a):
    """PTEST's address register as the probe prints it; None: the register was not written (it held $A1A1A1A1)."""
    return place(0xA1A1A1A1 if a is None else a)


def cases(policy='chip22', broken=()):
    """Yields (id, fields) for every case of the second probe that the model answers."""
    def E():
        return Env2(policy, broken)

    # ---- the first probe's cases, and R4B -----------------------------------------------------------------
    for cid, f in probe1.cases(policy, broken):
        yield cid, f
        if cid == 'R4A':
            e = E()
            m = e.start(e.mk_plain, 0, eon=False)
            x = m.pmove_to('tc', 0x80C0700D)
            f = {'read': '%08X' % m.pmove_from('tc'), 'nexc': 1 if x else 0}
            if x:
                f['exc'] = [{'fv': 0x20E0, 'pc': 'slot+$04', 'at': 'slot+$00'}]
            yield 'R4B', f

    def lev0(m, fc, la, rd=True):
        m.ptest(rd, fc, la, 0)
        return m.mmusr

    def search_steps(q, mk, args, fc, eon=True):
        for s in range(4):
            if s == 3 and not eon:
                continue
            e = E()
            m = e.start(getattr(e, mk), *args, eon=eon)
            la = e.P.la
            if s == 0:
                a1 = m.ptest(True, fc, la, 7)
                f = {'MMUSR': m.mmusr, 'A1': a1s(a1)}
            elif s < 3:
                m.pload(s == 1, fc, la)
                m.ptest(s == 1, fc, la, 0)
                f = {'MMUSR': m.mmusr}
            else:
                d0, flt = e.rd(2, fc, la)
                f = {'D0': d0, 'nexc': 1 if flt else 0}
                if flt:
                    f['exc'] = [frame_of(e, 'read', fc, flt, 1 if fc == 5 else 2)]
            f.update(e.changes())
            yield '%s%s' % (q, 'abcd'[s]), f

    # ---- Q04: a limit one level further down ----------------------------------------------------------------
    for v in range(3):
        yield from search_steps('Q04.%d' % (v + 1), 'mk_lim2', (v,), 5)

    # ---- Q05: PTEST's address register when no descriptor was fetched ---------------------------------------
    for i in range(6):
        e = E()
        m = e.start(e.mk_rootpage if i >= 3 else e.mk_lim, 1)
        a1 = m.ptest(True, (1, 5, 6)[i % 3], e.P.la, 7)
        f = {'MMUSR': m.mmusr, 'A1': '%08X' % ((0x12345678, 0xA1A1A1A1)[i & 1] if a1 is None else a1), 'nexc': 0}
        f.update(e.changes())
        yield 'Q05.%d' % (i + 1), f

    # ---- Q07: the first word's other forms -----------------------------------------------------------------
    m = Env.MMUClass(Env.MemClass(), policy, broken)
    n = 1
    for w0 in (0xF180, 0xF190, 0xF1C0, 0xF1D0, 0xF0C0):
        for user in (0, 1):
            yield 'Q07.%d' % n, {'vec': m.decode_f(w0, 0, not user)}
            n += 1

    # ---- Q08: the S bit with early termination, and under SRE -----------------------------------------------
    for n, (v, fc) in enumerate(((0, 1), (1, 1), (0, 5), (2, 5), (2, 1))):
        yield from search_steps('Q08.%d' % (n + 1), 'mk_sx', (v,), fc)

    # ---- Q13: a root pointer of type 0, with translation off ------------------------------------------------
    e = E()
    m = e.start(e.mk_plain, 0, eon=False)
    x = m.pmove_to('crp', 0x7FFF0000, e.P.crp[1])
    a1 = m.ptest(True, 5, e.P.la, 7)
    v = [m.mmusr]
    m.pload(True, 5, e.P.la)
    v.append(lev0(m, 5, e.P.la))
    f = {'vals': v, 'A1': a1s(a1), 'nexc': 1 if x else 0}
    if x:
        f['exc'] = [{'fv': 0x20E0, 'pc': 'slot+$04', 'at': 'slot+$00'}]
    f.update(e.changes())
    yield 'Q13.1', f

    # ---- Q14, Q15: address fields with low bits set ---------------------------------------------------------
    for v in range(2):
        yield from search_steps('Q14.%d' % (v + 1), 'mk_rp2', (v,), 5)
    for v in range(4):
        yield from search_steps('Q15.%d' % (v + 1), 'mk_pd2', (v,), 5)

    # ---- Q16: strict decoding ------------------------------------------------------------------------------
    m = Env.MMUClass(Env.MemClass(), policy, broken)
    n = 1
    for w0, w1 in ((0xF010, 0x8235), (0xF010, 0x8E35), (0xF000, 0x2410), (0xF000, 0x24E0), (0xF010, 0x2311),
                   (0xF010, 0x2202), (0xF000, 0x30E2), (0xF010, 0x4001)):
        for user in (0, 1):
            yield 'Q16.%d' % n, {'vec': m.decode_f(w0, w1, not user)}
            n += 1

    # ---- Q17: PTEST of an address that a transparent register covers, with a tree behind it -----------------
    for i in range(2):
        e = E()
        m = e.start(e.mk_plain, 0)
        m.pmove_to('tt1', 0x80008207 if i else 0x80008107)
        la = e.P.la
        ar = m.ptest(True, 5, la, 7)
        v = [m.mmusr]
        aw = m.ptest(False, 5, la, 7)
        v += [m.mmusr, lev0(m, 5, la, True), lev0(m, 5, la, False)]
        f = {'vals': v, 'A1s': [a1s(ar), a1s(aw)]}
        f.update(e.changes())
        yield 'Q17.%d' % (i + 1), f

    # ---- Q20: PLOAD of a transparent address ---------------------------------------------------------------
    for i in range(2):
        e = E()
        m = e.start(e.mk_plain, 0)
        la = WIN + 0x1000 if i else e.P.la
        m.pmove_to('tt1', 0x80008107)
        m.pload(True, 5, la)
        m.pmove_to('tt1', 0, 0, True)
        f = {'vals': [lev0(m, 5, la)]}
        f.update(e.changes())
        yield 'Q20.%d' % (i + 1), f

    # ---- Q21: the function code of PLOAD and PTEST from D1, SFC and DFC -------------------------------------
    for i, fc in enumerate((6, 1, 5)):
        e = E()
        m = e.start(e.mk_many)
        m.pload(True, fc, WA(1))
        yield 'Q21.%d' % (i + 1), {'vals': [lev0(m, 1, WA(1)), lev0(m, 5, WA(1)), lev0(m, 6, WA(1)), lev0(m, fc, WA(1))]}

    # ---- Q22: PTESTW against PTESTR at level 7 --------------------------------------------------------------
    for i in range(3):
        e = E()
        m = e.start(e.mk_wp, 4) if i == 0 else e.start(e.mk_s, 0)
        fc = 1 if i == 1 else 5
        aw = m.ptest(False, fc, e.P.la, 7)
        v = [m.mmusr]
        ar = m.ptest(True, fc, e.P.la, 7)
        v.append(m.mmusr)
        f = {'vals': v, 'A1s': [a1s(aw), a1s(ar)]}
        f.update(e.changes())
        yield 'Q22.%d' % (i + 1), f

    # ---- Q28: N with a function code table and an indirection -----------------------------------------------
    yield from search_steps('Q28.1', 'mk_fclind', (0,), 5)

    # ---- Q27: PLOAD of an address whose entry has B ---------------------------------------------------------
    e = E()
    m = e.start(e.mk_inv, 2)
    m.pload(True, 5, e.P.la)
    v = [lev0(m, 5, e.P.la)]
    e.mem.wr32(BT + e.P.ent[2], PG(2) | 1)              # the program's own write: the descriptor is made valid
    m.pload(True, 5, e.P.la)
    v.append(lev0(m, 5, e.P.la))
    f = {'vals': v, 'nexc': 0}
    f.update(e.changes())
    yield 'Q27.1', f

    # ---- Q10: which entries are replaced --------------------------------------------------------------------
    for i in range(2):
        e = E()
        m = e.start(e.mk_many64)
        if not i:
            for j in range(64):
                m.pload(True, 5, WA(j))
        else:
            for j in range(22):
                m.pload(True, 5, WA(j))
            for j in range(8):
                e.rd(2, 5, WA(j) + 0x40)
            for j in range(22, 64):
                m.pload(True, 5, WA(j))
        bits = 0
        for j in range(64):
            if not lev0(m, 5, WA(j)) & M_I:
                bits |= 1 << j
        yield 'Q10.%d' % (i + 1), {'bits64': '%08X %08X' % (bits & 0xFFFFFFFF, bits >> 32), 'count': bin(bits).count('1')}

    # ---- the cases on the tree of group F -------------------------------------------------------------------
    def F():
        e = E()
        e.start(e.mk_f)
        return e

    def one(e, kind, fc, flt, d0=None, nwords=1, dob=None):
        f = {'nexc': 1 if flt else 0}
        if d0 is not None:
            f['D0'] = d0
        if flt:
            f['exc'] = [frame_of(e, kind, fc, flt, nwords, dob)]
        f.update(e.changes())
        return f

    # Q01: the stages of the pipe in a fault's frame. What the model answers of them is the data fault's own
    # frame; the stage bits (FC, FB, RC, RB), the images and everything after RTE are the core's.
    for n in (1, 2):                    # MOVE.L (A1),D0 in the last word of the valid page 8, its operand in page 4
        e = F()
        _, flt = e.rd(2, 5, WA(4) + 0x124)
        fr = frame_of(e, 'read', 5, flt)
        fr.update(pc='$%08X' % (WA(8) + 0xFFE), ssw_mask=0x01FF)
        yield 'Q01.%d' % n, {'first': fr}
        FIRST_ONLY['Q01.%d' % n] = ('the data fault\'s frame, without FC, FB, RC and RB', 'the stage bits and the continuation are the core\'s (section 10)')
    for n in (7, 8):
        e = F()
        _, flt = e.rd(2, 5, WA(4) + 0x124)
        yield 'Q01.%d' % n, {'first': frame_of(e, 'read', 5, flt)}
        FIRST_ONLY['Q01.%d' % n] = ('the first frame', 'whether RTE uses a stage image is the core\'s (section 10.3)')

    # Q02: an access across a page boundary; the writes are the block's own in full
    for n, (size, off, repair) in enumerate(((2, 0xFFE, 0), (1, 0xFFF, 0), (2, 0xFFD, 0), (2, 0xFFE, 1), (1, 0xFFF, 1))):
        e = F()
        nb = (1, 2, 4)[size]
        val = 0x11223344 & ((1 << 8 * nb) - 1)
        flt = e.wr(size, 5, WA(3) + off, 0x11223344)
        f = {'nexc': 1 if flt else 0}
        if flt:
            f['exc'] = [frame_of(e, 'last_write', 5, flt, 1, 0x11223344)]
            if repair:                  # the handler makes page 4 valid and empties the cache; RTE runs the rest
                e.mem.wr32(e.f_pte + 16, PG(3) | 1)
                e.mmu.pflusha()
                left = flt['left']
                if e.mmu.access(5, flt['fa'], left, True, val & ((1 << 8 * left) - 1))[1]:
                    f['nexc'] = 2
        f.update(e.changes())
        yield 'Q02.%d' % (n + 1), f
    for n, (size, off) in enumerate(((2, 0xFFE), (2, 0xFFD), (2, 0xFFF), (1, 0xFFF))):
        e = F()
        _, flt = e.rd(size, 5, WA(3) + off)
        f = {'first': frame_of(e, 'read', 5, flt)}
        f.update(e.changes())
        yield 'Q02.%d' % (n + 6), f
        FIRST_ONLY['Q02.%d' % (n + 6)] = ('the first frame and the tables', 'which bytes RTE takes from the data input buffer is the core\'s (section 9.5)')

    # Q03: the locked instructions. The first frame; the two on a write-protected page in full.
    for n, (size, nw) in enumerate(((1, 1), (1, 1), (4, 2), (4, 2), (4, 2), (4, 3), (4, 3))):
        e = F()
        _, flt = e.mmu.access(5, WA(4) + 0x124, size, False, rmw=True)
        yield 'Q03.%d' % (n + 1), {'first': frame_of(e, 'rmw_read', 5, flt)}
        FIRST_ONLY['Q03.%d' % (n + 1)] = ('the first frame', 'an instruction taken as done after DF is cleared is the core\'s (section 10.3)')
    for n, d0 in ((8, sig(PG(4) + 0x124)), (9, 0x55555555)):
        e = F()
        _, flt = e.mmu.access(5, WA(5) + 0x124, 4, False, rmw=True)
        yield 'Q03.%d' % n, one(e, 'rmw_read', 5, flt, d0)

    # ---- Q26: an entry made with E clear, used after E is set -----------------------------------------------
    e = E()
    m = e.start(e.mk_plain, 0, eon=False)
    m.pload(True, 5, e.P.la)
    e.mem.wr32(BT + e.P.ent[2], PG(2))                  # the page descriptor made invalid in memory
    m.pmove_to('tc', e.P.tc, 0, True)
    d0, flt = e.rd(2, 5, e.P.la)
    f = {'D0': d0, 'nexc': 1 if flt else 0}
    f.update(e.changes())
    yield 'Q26.1', f

    # ---- Q06: a write through a root pointer of type page ---------------------------------------------------
    for i, v in enumerate((0, 3, 1)):
        e = E()
        m = e.start(e.mk_rootpage, v)
        flt = e.wr(2, 5, LA3, 0x600DDA7A)
        if not flt:
            e.keep[PG(8) + 0x124] = 0x600DDA7A          # (the write the probe expects and does not print)
        a1 = m.ptest(False, 5, LA3, 7)
        vv = [m.mmusr]
        m.pload(False, 5, LA3)
        vv.append(lev0(m, 5, LA3, False))
        f = {'vals': vv, 'A1': '%08X' % (0xA1A1A1A1 if a1 is None else a1), 'nexc': 1 if flt else 0}
        if flt:
            f['exc'] = [frame_of(e, 'last_write', 5, flt, 1, 0x600DDA7A)]
            f['vals'] = [None] + vv                     # (the line's values start with the frame's status word: compared in the frame)
        f.update(e.changes())
        yield 'Q06.%d' % (i + 1), f

    # ---- Q12: the configuration exception and the translation cache ------------------------------------------
    for i in range(4):
        e = E()
        m = e.start(e.mk_many)
        m.pload(True, 5, WA(1))
        if i < 2:
            x = m.pmove_to('tc', 0x80C07750, 0, bool(i))
        else:
            x = m.pmove_to('crp', 0x7FFF0000, e.P.crp[1], i == 3)
            m.pmove_to('crp', e.P.crp[0], e.P.crp[1], True)
        f = {'vals': [lev0(m, 5, WA(1))], 'nexc': 1 if x else 0}
        if x:
            f['exc'] = [{'fv': 0x20E0, 'pc': 'slot+$04', 'at': 'slot+$00'}]
        yield 'Q12.%d' % (i + 1), f

    # ---- Q18, Q19, Q23 to Q25: the first frame; the rest is the continuation --------------------------------
    for cid in ('Q18.1', 'Q18.2', 'Q19.1', 'Q25.1'):
        e = F()
        _, flt = e.rd(2, 5, WA(4) + 0x124)
        yield cid, {'first': frame_of(e, 'read', 5, flt)}
        FIRST_ONLY[cid] = ('the first frame', 'the continuation is the core\'s (section 10)')
    for cid in ('Q19.2', 'Q23.1', 'Q24.1'):
        e = F()
        flt = e.wr(2, 5, WA(4) + 0x124, 0x11111111)
        yield cid, {'first': frame_of(e, 'write', 5, flt, 2, 0x11111111)}
        FIRST_ONLY[cid] = ('the first frame', 'the continuation is the core\'s (section 10)')


# The cases of the second probe that the model does not answer, and why.
NOT_MODELLED = dict(probe1.NOT_MODELLED)
NOT_MODELLED.update({
    'Q01.3': 'a fetch fault (an instruction\'s second word): instruction fetches are the core\'s (sections 9.3, 10)',
    'Q01.4': 'the same, completed through the frame', 'Q01.5': 'a fetch fault on the next instruction\'s first word: the core\'s',
    'Q01.6': 'the same, completed through the frame',
})

# The first probe's cases of which only the first frame is compared (tools/mmu/README.md).
for _c in ('F29', 'F30', 'F31', 'F32', 'F33', 'F34', 'F35', 'F36', 'F37', 'F38', 'F39', 'F40', 'F45', 'F46', 'F47'):
    FIRST_ONLY[_c] = ('the first frame', 'the continuation is the core\'s (section 10)')

_ = (PP, COVER)
