#!/usr/bin/env python3
"""tools/mmu/probe1.py: the cases of the first MMU probe (tools/mmu/probe/main.c), asked of the reference model.

The probe built its tables in the Amiga's memory and asked the chip; this file builds the same tables (the
same offsets, in the same order) and asks tools/mmu/mmu_model.py. cases() gives, for every case the model can
answer, the fields that the chip's result line has. tools/mmu/test_chip.py compares the two.

The numbers of the run on the owner's A1200 (tests/mmu/chip/): the tables' area was at $78040000, the pages'
area at $78048000, the instruction under test at $78030634.
"""
from mmu_model import MMU, Mem, M32, M_B, M_I

BT, PP, SLOT = 0x78040000, 0x78048000, 0x78030634
WIN, COVER, TSIZE, PSIZE, SIGK = 0x80000000, 0x007F8107, 0x8000, 0x38000, 0x5A5A5A58
NOLIM = 0x7FFF0000
TC3 = 0x80C07760
LA3 = WIN | 5 << 18 | 3 << 12 | 0x124
FM3 = ['sss', 'lll', 'sls', 'lsl']


def PG(n):
    return PP + n * 0x1000


def WA(i):
    return WIN | 5 << 18 | i << 12


def sig(a):
    return (a ^ SIGK) & M32


class Path:
    pass


class Env:
    """The probe's world for one case: the tables as built, the memory, the model."""
    MemClass, MMUClass = Mem, MMU       # (tools/mmu/gen_vectors.py puts its recorders here)

    def __init__(self, policy='chip22', broken=()):
        self.policy, self.broken = policy, broken
        self.img = {}
        self.tfree = 0x40
        self.keep = {}
        self.P = Path()
        self.P.crp = [0, 0]
        self.P.srp = [0, 0]
        self.mmu = None

    # the tables
    def talloc(self, nbytes):
        o = self.tfree
        self.tfree += (nbytes + 15) & ~15
        assert self.tfree <= TSIZE
        return o

    def g(self, off, i=0):
        return self.img.get(off + 4 * i, 0)

    def s(self, off, v, i=0):
        self.img[off + 4 * i] = v & M32

    @staticmethod
    def tindex(tc, la, fc, lvl):
        pos = 32 - ((tc >> 16) & 15)
        if lvl < 0:
            return fc & 7
        w = 0
        for i in range(lvl + 1):
            w = (tc >> (12 - 4 * i)) & 15
            pos -= w
        return (la >> pos) & ((1 << w) - 1)

    def build(self, tc, la, fc, fm, page):
        P = self.P
        fcl = (tc >> 24) & 1
        nl = 0
        for i in range(4):
            if not (tc >> (12 - 4 * i)) & 15:
                break
            nl += 1
        n = nl + fcl
        P.tc, P.la, P.n = tc, la, n
        P.fmt, P.tab, P.ent = [0] * n, [0] * n, [0] * n
        prev = 0
        for i in range(n):
            lvl = i - fcl
            f = 3 if fm[i] == 'l' else 2
            sz = 8 if f == 3 else 4
            cnt = 8 if lvl < 0 else 1 << ((tc >> (12 - 4 * lvl)) & 15)
            t = self.talloc(cnt * sz)
            e = t + self.tindex(tc, la, fc, lvl) * sz
            P.fmt[i], P.tab[i], P.ent[i] = f, t, e
            if i == 0:
                P.crp = [NOLIM | f, BT + t]
            elif P.fmt[i - 1] == 3:
                self.s(prev, NOLIM | 0xFC00 | f)
                self.s(prev, BT + t, 1)
            else:
                self.s(prev, (BT + t) | f)
            prev = e
        if P.fmt[n - 1] == 3:
            self.s(prev, 0xFC01)
            self.s(prev, page, 1)
        else:
            self.s(prev, page | 1)
        P.srp = list(P.crp)

    # the builders of group S
    def mk_plain(self, var):
        self.build(TC3, LA3, 5, FM3[var], PG(2))

    def mk_inv(self, var):
        self.build(TC3, LA3, 5, FM3[var // 3], PG(2))
        e = self.P.ent[var % 3]
        self.s(e, self.g(e) & ~3)

    def mk_wp(self, var):
        self.build(TC3, LA3, 5, FM3[(var >> 3) & 1], PG(2))
        for i in range(3):
            if var & 1 << i:
                self.s(self.P.ent[i], self.g(self.P.ent[i]) | 4)

    def mk_um(self, var):
        self.build(TC3, LA3, 5, FM3[(var >> 2) & 1], PG(2))
        e = self.P.ent
        if var & 1:
            for i in range(3):
                self.s(e[i], self.g(e[i]) | 8)
        if var & 2:
            self.s(e[2], self.g(e[2]) | 0x10)

    def mk_et(self, var):
        lv, lg = var & 1, (var >> 1) & 1
        pa = PG(0) + (0x3000 if var & 4 else 0)
        self.build(TC3, LA3 if lv else (WIN | 0 << 18 | 3 << 12 | 0x124), 5, FM3[lg], PG(2))
        e = self.P.ent[lv]
        if lg:
            self.s(e, NOLIM | 0xFC01)
            self.s(e, pa, 1)
        else:
            self.s(e, pa | 1)

    def mk_ind(self, var):
        from_l, to_l = var in (2, 3), var in (1, 3)
        x = self.talloc(16)
        self.build(TC3, LA3, 5, 'ssl' if from_l else 'sss', PG(2))
        if to_l:
            self.s(x, 0xFC01)
            self.s(x, PG(2), 1)
        else:
            self.s(x, PG(2) | 1)
        if var == 4:
            self.s(x, PG(2))
        if var == 5:
            t = self.talloc(16)
            self.s(t, PG(2) | 1)
            self.s(x, (BT + t) | 2)
        if var == 6:
            self.s(x, self.g(x) | 4)
        t = 3 if to_l else 2
        e = self.P.ent[2]
        if from_l:
            self.s(e, 0xFC00 | t)
            self.s(e, BT + x, 1)
        else:
            self.s(e, (BT + x) | t)

    def mk_lim(self, var):
        lv = [64, 63, 0x8000 | 64, 0x8000 | 65, 5, 4, 0x8000 | 5, 0x8000 | 6, 5, 4]
        lim = lv[var] << 16
        self.build(TC3, LA3, 5, 'lll', PG(2))
        e = self.P.ent[0]
        if var < 4:
            self.P.crp[0] = lim | 3
            self.P.srp[0] = self.P.crp[0]
        elif var < 8:
            self.s(e, lim | 0xFC03)
        else:
            self.s(e, lim | 0xFC01)
            self.s(e, PG(0) - (5 << 18), 1)

    def mk_rootpage(self, var):
        self.build(TC3 | 0x01000000 if var == 2 else TC3, LA3, 5, 'ssss' if var == 2 else 'sss', PG(2))
        self.P.crp[0] = (NOLIM if var == 0 else 0x80000000 | 64 << 16 if var == 3 else 63 << 16) | 1
        self.P.crp[1] = (PG(8) - (LA3 & ~0xFFF)) & M32
        self.P.srp = list(self.P.crp)

    def mk_s(self, var):
        self.build(TC3, LA3, 5, 'lll', PG(2))
        e = self.P.ent[2 if var == 0 else var - 1]
        self.s(e, self.g(e) | 0x100)

    def mk_fcl(self, var, fc):
        self.build(TC3 | 0x01000000, LA3, fc, 'llll' if var & 2 else 'ssss', PG(2 + fc))
        if var & 1:
            self.P.crp[0] = (1 << 16) | (self.P.crp[0] & 3)
            self.P.srp[0] = self.P.crp[0]

    def mk_sre(self, var=0):
        self.build(TC3 | 0x02000000, LA3, 1, 'sss', PG(2))
        c = list(self.P.crp)
        self.build(TC3 | 0x02000000, LA3, 5, 'sss', PG(4))
        self.P.srp = list(self.P.crp)
        self.P.crp = c

    def mk_shape(self, var):
        if var in (0, 1) or var >= 5:
            self.build(0x80808844, WIN | 0x000005A4 if var >= 5 else WIN | 0x012345A4, 5, 'llll' if var == 1 else 'ssss', PG(3) + 0x400)
            if var >= 5:
                self.s(self.P.ent[var - 5], (PG(8) + 0x100) | 1)
        elif var == 2:
            self.build(0x80F98000, WIN | 0x21 << 15 | 0x1234, 5, 's', PG(16))
        elif var == 3:
            self.build(0x80C48800, WIN | 0x23 << 20 | 0x45 << 12 | 0x678, 5, 'ss', PG(5))
        else:
            self.build(0x80FF2000, WIN | 1 << 15 | 0x1234, 5, 's', PG(24))

    def mk_many(self):
        self.build(TC3, WA(0), 5, 'sss', PG(8))
        c = self.P.tab[2]
        for i in range(40):
            self.s(c, PG(8 + i) | 1, i)

    def mk_f(self):
        self.build(TC3, WA(3), 5, 'sss', PG(2))
        c = self.P.tab[2]
        for i, v in ((4, PG(3)), (5, PG(4) | 5), (6, PG(5) | 1), (7, PG(6)), (8, PG(7) | 1), (9, PG(8))):
            self.s(c, v, i)
        self.f_pte = BT + c
        self.keep = {PG(5): 0x70554E75, PG(6): 0x70664E75, PG(7) + 0xFFC: 0x70774E75, PG(7) + 0xFF8: 0x4E714E71,
                     PG(8): 0x4E754E71}

    # the memory and the model
    def load(self):
        def default(a):
            if a - PP < PSIZE and a >= PP:
                return self.keep.get(a, sig(a))
            return 0
        self.mem = self.MemClass(default)
        for off, v in self.img.items():
            self.mem.wr32(BT + off, v)
        self.pri = dict(self.img)
        self.mmu = self.MMUClass(self.mem, self.policy, self.broken)

    def env_on(self, eon=True):
        m, P = self.mmu, self.P
        m.pmove_to('tt0', COVER)
        m.pmove_to('crp', *P.crp)
        m.pmove_to('srp', *P.srp)
        self.e_tc = P.tc if eon else P.tc & 0x7FFFFFFF
        m.pmove_to('tc', self.e_tc)

    def start(self, mk, *a, eon=True):
        mk(*a)
        self.load()
        self.env_on(eon)
        return self.mmu

    def changes(self):
        """What the chip's line shows: the first 8 changed long words of the tables; the first 6 of the pages."""
        t = []
        for off in range(0, TSIZE, 4):
            now, was = self.mem.rd32(BT + off), self.pri.get(off, 0)
            if now != was:
                t.append((off, was, now))
        p = []
        for a in sorted(self.mem.d):
            if PP <= a < PP + PSIZE and self.mem.d[a] != self.keep.get(a, sig(a)):
                p.append((a - PP, self.mem.d[a]))
        return {'chg': t[:8], 'pchg': p[:6]}

    # operations as the probe's harness runs them
    def rd(self, size, fc, la, d0=0xEEEEEEEE):
        n = (1, 2, 4)[size]
        v, f = self.mmu.access(fc, la, n, False)
        if f:
            return d0, f
        mask = (1 << (8 * n)) - 1
        return (d0 & ~mask) | v, None

    def wr(self, size, fc, la, v):
        n = (1, 2, 4)[size]
        return self.mmu.access(fc, la, n, True, v & ((1 << (8 * n)) - 1))[1]


def place(a):
    if 0 <= a - SLOT < 64:
        return 'slot+$%02X' % (a - SLOT)
    if 0 <= a - BT < TSIZE:
        return 'T+$%04X' % (a - BT)
    if 0 <= a - PP < PSIZE:
        return 'P+$%05X' % (a - PP)
    return '$%08X' % a


def fa_str(a):
    return 'W+$%07X' % (a - WIN) if a >= WIN else place(a)


def frame_of(env, kind, fc, f, nwords=1, dob=None, traced=False):
    fv, pc, ssw = env.mmu.frame(kind, fc, f['left'], nwords, traced, chip=True)
    return {'fv': fv, 'pc': 'slot+$%02X' % pc, 'ssw': ssw, 'fa': fa_str(f['fa']), 'dob': dob}


def cases(policy='chip22', broken=()):
    """Yields (id, fields) for every case of the first probe that the model answers."""
    def E():
        return Env(policy, broken)

    # ---- group R ---------------------------------------------------------------------------------------------
    for cid, reg, v in (('R01', 'tc', 0x7FFFFFFF), ('R02', 'tc', 0x7C000000), ('R03', 'tc', 0x03000000),
                        ('R04', 'tc', 0x00C07760), ('R05', 'tc', 0x00707770), ('R06', 'tc', 0x00C07750),
                        ('R07', 'tc', 0), ('R10', 'tt0', 0xFFFF7FFF), ('R11', 'tt0', 0x00007888),
                        ('R12', 'tt1', 0xFFFF7FFF), ('R13', 'tt1', 0x12340543)):
        m = Env.MMUClass(Env.MemClass(), policy, broken)
        x = m.pmove_to(reg, v)
        yield cid, {'read': '%08X' % m.pmove_from(reg), 'nexc': 1 if x else 0}
    for cid, reg, v0, v1 in (('R20', 'crp', 0xFFFFFFFF, 0xFFFFFFFF), ('R21', 'crp', 0x8000FFFE, 0x12345670),
                             ('R22', 'crp', 0x7FFF0001, 0), ('R23', 'crp', 0x12340000, 0x00001230),
                             ('R24', 'srp', 0xFFFFFFFF, 0xFFFFFFFF), ('R25', 'srp', 0, 0)):
        m = Env.MMUClass(Env.MemClass(), policy, broken)
        m.pmove_to(reg, 0x7FFF0002, 0x55555550)        # (something else is there before)
        x = m.pmove_to(reg, v0, v1)
        f = {'read': '%08X_%08X' % m.pmove_from(reg), 'nexc': 1 if x else 0}
        if x:
            f['exc'] = [{'fv': 0x20E0, 'pc': 'slot+$04', 'at': 'slot+$00'}]
        yield cid, f
    m = Env.MMUClass(Env.MemClass(), policy, broken)
    m.pmove_to('mmusr', 0xFFFF)
    a = m.pmove_from('mmusr')
    m.pmove_to('mmusr', 0)
    yield 'R30', {'vals': [a, m.pmove_from('mmusr')]}
    for cid, v in (('R40', 0x80C07760), ('R41', 0x80C07750), ('R42', 0x80C07770), ('R43', 0x80707774),
                   ('R44', 0x80008888), ('R45', 0x80FF0000), ('R46', 0x80FF1000), ('R47', 0x80FF2000),
                   ('R48', 0x80C07060), ('R49', 0x83C07760), ('R4A', 0x00707774)):
        e = E()
        m = e.start(e.mk_plain, 0, eon=False)
        x = m.pmove_to('tc', v)
        f = {'read': '%08X' % m.pmove_from('tc'), 'nexc': 1 if x else 0}
        if x:
            f['exc'] = [{'fv': 0x20E0, 'pc': 'slot+$04', 'at': 'slot+$00'}]
        yield cid, f
    m = Env.MMUClass(Env.MemClass(), policy, broken)
    yield 'R50', {'read2': ['%08X' % m.movec_cacr(0xFFFFFFFF), '%08X' % m.movec_cacr(0x0808)]}

    # ---- group X ---------------------------------------------------------------------------------------------
    x = [(0xF080, 0), (0xF048, 0), (0xF050, 0), (0xF07C, 0), (0xF110, 0), (0xF150, 0), (0xF010, 0x2800),
         (0xF010, 0x2C01), (0xF010, 0xA000), (0xF000, 0x3400), (0xF010, 0x4400), (0xF010, 0x5200), (0xF010, 0x5600),
         (0xF010, 0x5A00), (0xF010, 0x5E00), (0xF010, 0x6600), (0xF010, 0x7200), (0xF010, 0x7600), (0xF010, 0x0000),
         (0xF010, 0xE000), (0xF010, 0x8315), (0xF010, 0x20F5), (0xF000, 0x2800), (0xF010, 0x3C15), (0xF000, 0x4200),
         (0xF008, 0x4200), (0xF018, 0x4200), (0xF021, 0x4200), (0xF03A, 0x0D00), (0xF03C, 0x0D00), (0xF010, 0x6300),
         (0xF010, 0x0F00), (0xF508, 0), (0xF518, 0), (0xF568, 0), (0xF4D8, 0), (0xF620, 0x9000), (0x06D0, 0), (0x06C0, 0)]
    m = Env.MMUClass(Env.MemClass(), policy, broken)
    n = 0
    for w0, w1 in x:
        for user in (0, 1):
            yield 'X%02d' % n, {'vec': m.decode_f(w0, w1, not user)}
            n += 1
    for i, w1 in enumerate((0x4200, 0x0D00, 0x6200, 0x2400, 0x2211, 0x8211)):
        yield 'X%02d' % n, {'vec': m.decode_f(0xF000 if i == 3 else 0xF010, w1, False)}
        n += 1

    # ---- group S ---------------------------------------------------------------------------------------------
    lst = []
    lst += [('mk_plain', (v,), 5) for v in range(4)]
    lst += [('mk_inv', (v,), 5) for v in range(6)]
    lst += [('mk_wp', (v,), 5) for v in range(1, 16) if v != 8]
    lst += [('mk_um', (v,), 5) for v in range(1, 8) if v & 3]
    lst += [('mk_et', (v,), 5) for v in range(8)]
    lst += [('mk_ind', (v,), 5) for v in range(7)]
    lst += [('mk_lim', (v,), 5) for v in range(10)]
    lst += [('mk_rootpage', (v,), 5) for v in range(4)]
    for v in range(3):
        lst += [('mk_s', (v,), 5), ('mk_s', (v,), 1)]
    for v in range(4):
        for fc in (1, 2, 5, 6):
            if v and fc != 5:
                continue
            lst.append(('mk_fcl', (v, fc), fc))
    lst += [('mk_sre', (), 5), ('mk_sre', (), 1), ('mk_sre', (), 6)]
    lst += [('mk_shape', (v,), 5) for v in range(8)]
    n = 0

    def search_steps(n, mk, args, fc, eon=True):
        for s in range(4):
            if s == 3 and not eon:
                continue
            e = E()
            m = e.start(getattr(e, mk), *args, eon=eon)
            la = e.P.la
            f = {}
            if s == 0:
                a1 = m.ptest(True, fc, la, 7)
                f = {'MMUSR': m.mmusr, 'A1': place(a1)}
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
            yield 'S%03d%s' % (n, 'abcd'[s]), f

    for mk, args, fc in lst:
        yield from search_steps(n, mk, args, fc)
        n += 1
    for var in range(2):
        e = E()
        m = e.start(e.mk_plain, var)
        for lev in range(1, 8):
            a1 = m.ptest(True, 5, e.P.la, lev)
            yield 'S%03d' % n, {'MMUSR': m.mmusr, 'A1': place(a1)}
            n += 1
    for mk, args in (('mk_plain', (0,)), ('mk_plain', (1,)), ('mk_lim', (1,))):
        yield from search_steps(n, mk, args, 5, eon=False)
        n += 1

    # ---- group A ---------------------------------------------------------------------------------------------
    def lev0(m, fc, la, rd=True):
        m.ptest(rd, fc, la, 0)
        return m.mmusr

    e = E()
    m = e.start(e.mk_many)
    m.ptest(True, 5, WA(1), 7)
    v = [lev0(m, 5, WA(1))]
    m.pload(True, 5, WA(1))
    v.append(lev0(m, 5, WA(1)))
    v.append(lev0(m, 5, WA(2)))
    m.pflusha()
    v.append(lev0(m, 5, WA(1)))
    f = {'vals': v}
    f.update(e.changes())
    yield 'A01', f
    for i in range(7):
        e = E()
        m = e.start(e.mk_many)
        for fc in (1, 5, 6):
            m.pload(True, fc, WA(1))
        if i == 0:
            m.pflush_fc(5, 7)
        if i == 1:
            m.pflush_fc(4, 4)
        if i == 2:
            m.pflush_ea(1, 7, WA(1))
        if i == 3:
            m.pflush_ea(5, 7, WA(2))
        if i == 4:
            m.pflush_fc(6, 7)           # D1 = 6
        if i == 5:
            m.pflush_fc(1, 7)           # SFC = 1
        if i == 6:
            m.pflush_ea(5, 7, WA(1))    # DFC = 5
        yield 'A1%d' % i, {'vals': [lev0(m, fc, WA(1)) for fc in (1, 5, 6)]}
    for i in range(12):
        r, fd = i // 2, i & 1
        if r == 5 and fd:
            continue
        e = E()
        m = e.start(e.mk_many)
        m.pload(True, 5, WA(1))
        reg = ('tc', 'crp', 'srp', 'tt0', 'tt1', 'mmusr')[r]
        z0 = (e.e_tc, e.P.crp[0], e.P.srp[0], COVER, 0, 0)[r]
        z1 = e.P.crp[1] if r == 1 else e.P.srp[1]
        m.pmove_to(reg, z0 >> 16 if reg == 'mmusr' else z0, z1, bool(fd))
        yield 'A2%s' % '0123456789AB'[i], {'vals': [lev0(m, 5, WA(1))]}
    e = E()
    m = e.start(e.mk_many)
    m.pmove_to('mmusr', 0xEE47)
    m.pload(True, 5, WA(1))
    v = [m.mmusr, lev0(m, 5, WA(1))]
    m.pload(False, 5, WA(1))
    v.append(lev0(m, 5, WA(1)))
    f = {'vals': v}
    f.update(e.changes())
    yield 'A30', f
    for i, n2 in enumerate((23, 40)):
        e = E()
        m = e.start(e.mk_many)
        for j in range(n2):
            m.pload(True, 5, WA(j))
        bits = 0
        for j in range(min(n2, 32)):
            if not lev0(m, 5, WA(j)) & M_I:
                bits |= 1 << j
        yield 'A4%d' % i, {'bits': bits, 'count': bin(bits).count('1')}
    e = E()
    m = e.start(e.mk_et, 1)
    m.pload(True, 5, LA3)
    yield 'A50', {'vals': [lev0(m, 5, LA3), lev0(m, 5, LA3 + 0x1000)]}
    e = E()
    m = e.start(e.mk_shape, 3)
    m.pload(True, 5, e.P.la)
    yield 'A51', {'vals': [lev0(m, 5, e.P.la), lev0(m, 5, e.P.la ^ 0x40000000)]}
    for i in range(2):
        e = E()
        e.mk_many()
        pte = e.P.tab[2] + 4
        e.s(pte, PG(9))
        e.load()
        e.env_on()
        m = e.mmu
        m.pload(True, 5, WA(1))
        e.mem.wr32(BT + pte, PG(9) | 1)                 # the program's own write: the descriptor is made valid
        if i:
            m.pflush_ea(5, 7, WA(1))
        d0, flt = e.rd(2, 5, WA(1) + 0x10)
        f = {'D0': d0, 'nexc': 1 if flt else 0}
        if flt:
            f['exc'] = [frame_of(e, 'read', 5, flt)]
        f.update(e.changes())
        yield 'A6%d' % i, f
    for i in range(3):
        e = E()
        e.mk_many()
        pte = e.P.tab[2] + 4
        if i < 2:
            e.s(pte, e.g(pte) | 4)
        e.load()
        e.env_on()
        m = e.mmu
        d0, _ = e.rd(2, 5, WA(1) + 0x20)
        if i < 2:
            e.mem.wr32(BT + pte, PG(9) | 1 | 8)
        if i == 1:
            m.pflusha()
        flt = e.wr(2, 5, WA(1) + 0x20, 0x600DDA7A)
        if not flt:
            e.keep[PG(9) + 0x20] = 0x600DDA7A
        f = {'D0': d0, 'nexc': 1 if flt else 0}
        if flt:
            f['exc'] = [frame_of(e, 'last_write', 5, flt, 1, 0x600DDA7A)]
        f.update(e.changes())
        yield 'A6%d' % (i + 2), f

    # ---- group T ---------------------------------------------------------------------------------------------
    t = [(0x80008107, WIN + 0x1000, 5), (0x80008107, 0x81001000, 5), (0x800F8107, 0x8F001000, 5),
         (0x800F8107, 0x90001000, 5), (0x80000107, WIN + 0x1000, 5), (0x80008207, WIN + 0x1000, 5),
         (0x80008007, WIN + 0x1000, 5), (0x80008307, WIN + 0x1000, 5), (0x80008150, WIN + 0x1000, 5),
         (0x80008150, WIN + 0x1000, 1), (0x80008150, WIN + 0x1000, 6), (0x80008143, WIN + 0x1000, 6),
         (0x80008143, WIN + 0x1000, 1), (0x80008114, WIN + 0x1000, 5), (0x80008114, WIN + 0x1000, 2),
         (0, 0x00001000, 5), (0x80008507, WIN + 0x1000, 5)]
    for i, (tt1, la, fc) in enumerate(t):
        e = E()
        m = e.start(e.mk_plain, 0)
        m.pmove_to('tt1', tt1)
        yield 'T%02d' % i, {'vals': [lev0(m, fc, la, True), lev0(m, fc, la, False)]}
    for i in range(2):
        e = E()
        m = e.start(e.mk_many)
        m.pmove_to('tt1', 0x80008107 if i else 0x80008007)
        if i:
            m.pmove_to('tt1', 0)
        d0, flt = e.rd(2, 5, WA(3) + 0x30)
        yield 'T2%d' % i, {'D0': d0, 'nexc': 1 if flt else 0}

    # ---- group F: the cases that are accesses, and the first frame of the others ------------------------------
    def F():
        e = E()
        e.start(e.mk_f)
        return e

    def one(e, kind, fc, flt, d0, nwords=1, dob=None, traced=False):
        f = {'D0': d0, 'nexc': 1 if flt else 0}
        if flt:
            f['exc'] = [frame_of(e, kind, fc, flt, nwords, dob, traced)]
        f.update(e.changes())
        return f

    for i in range(3):
        e = F()
        d0, flt = e.rd(i, 5, WA(4) + 0x124)
        yield 'F%02d' % i, one(e, 'read', 5, flt, d0)
    for i in range(3):
        e = F()
        flt = e.wr(i, 5, WA(4) + 0x124, 0x11223344)
        yield 'F%02d' % (3 + i), one(e, 'last_write', 5, flt, 0x11223344, 1, 0x11223344)
    e = F()
    flt = e.wr(2, 5, WA(5) + 0x124, 0x11223344)
    yield 'F06', one(e, 'last_write', 5, flt, 0x11223344, 1, 0x11223344)
    e = F()
    d0, flt = e.rd(2, 5, WA(5) + 0x124)
    yield 'F07', one(e, 'read', 5, flt, d0)
    e = F()
    flt = e.wr(2, 5, WA(4) + 0x124, 0x11223344)
    yield 'F08', one(e, 'last_write', 5, flt, 0x11223344, 1, 0x11223344)
    for cid, la, size in (('F09', WA(4) + 0x124, 1), ('F10', WA(5) + 0x124, 1), ('F11', WA(4) + 0x124, 4)):
        e = F()
        _, flt = e.mmu.access(5, la, size, False, rmw=True)
        yield cid, one(e, 'rmw_read', 5, flt, 0xD0D0D0D0)
    e = F()
    d0, flt = e.rd(2, 1, WA(4) + 0x124)
    yield 'F12', one(e, 'read', 1, flt, d0, 2)
    e = F()
    flt = e.wr(1, 2, WA(4) + 0x124, 0xABCD)
    yield 'F13', one(e, 'last_write', 2, flt, 0x0000ABCD, 2, 0x0000ABCD)
    e = F()
    d0, flt = e.rd(2, 5, WA(3) + 0xFFE)
    yield 'F14', one(e, 'read', 5, flt, d0)
    e = F()
    flt = e.wr(2, 5, WA(3) + 0xFFE, 0x11223344)
    yield 'F15', one(e, 'last_write', 5, flt, 0x11223344, 1, 0x11223344)
    e = F()
    d0, flt = e.rd(2, 5, WA(3) + 0xFFD)
    yield 'F16', one(e, 'read', 5, flt, d0)
    # the handler only does RTE (F23), or repairs without a flush (F25): the read faults every time, 9 are counted
    for cid, poke in (('F23', False), ('F25', True)):
        e = F()
        n = 0
        d0 = 0
        for _ in range(9):
            d0, flt = e.rd(2, 5, WA(4) + 0x124)
            if not flt:
                break
            n += 1
            first = flt
            if poke:
                e.mem.wr32(e.f_pte + 16, PG(3) | 1)
        f = {'D0': d0, 'nexc': n, 'exc': [frame_of(e, 'read', 5, first)] * min(n, 4)}
        f.update(e.changes())
        yield cid, f
    # repaired with a flush: the cycle is run again and works
    e = F()
    d0, flt = e.rd(2, 5, WA(4) + 0x124)
    frames = [frame_of(e, 'read', 5, flt)]
    e.mem.wr32(e.f_pte + 16, PG(3) | 1)
    e.mmu.pflusha()
    d0, flt = e.rd(2, 5, WA(4) + 0x124)
    f = {'D0': d0, 'nexc': 1 + (1 if flt else 0), 'exc': frames}
    f.update(e.changes())
    yield 'F24', f
    e = F()
    e.rd(2, 5, WA(3) + 0x124)
    flt = e.wr(2, 5, WA(4) + 0x124, 0x600DDA7A)
    frames = [frame_of(e, 'last_write', 5, flt, 1, 0x600DDA7A)]
    e.mem.wr32(e.f_pte + 16, PG(3) | 1)
    e.mmu.pflusha()
    flt = e.wr(2, 5, WA(4) + 0x124, 0x600DDA7A)
    e.keep[PG(3) + 0x124] = 0x600DDA7A
    f = {'D0': 0x600DDA7A, 'nexc': 1 + (1 if flt else 0), 'exc': frames}
    f.update(e.changes())
    yield 'F26', f
    # TAS repaired: the whole instruction again (read, then write, both as a read-modify-write)
    e = F()
    e.rd(2, 5, WA(3) + 0x124)
    _, flt = e.mmu.access(5, WA(4) + 0x124, 1, False, rmw=True)
    frames = [frame_of(e, 'rmw_read', 5, flt)]
    e.mem.wr32(e.f_pte + 16, PG(3) | 1)
    e.mmu.pflusha()
    v, flt = e.mmu.access(5, WA(4) + 0x124, 1, False, rmw=True)
    flt2 = e.mmu.access(5, WA(4) + 0x124, 1, True, v | 0x80, rmw=True)[1]
    e.keep[PG(3) + 0x124] = sig(PG(3) + 0x124) | 0x80000000
    f = {'D0': 0xD0D0D0D0, 'nexc': 1 + (1 if flt or flt2 else 0), 'exc': frames}
    f.update(e.changes())
    yield 'F27', f
    # the first frame of the cases whose handler completes the cycle (what follows is the core's, section 10)
    for cid, kind, size, la in (('F29', 'read', 0, WA(4) + 0x124), ('F30', 'read', 1, WA(4) + 0x124),
                                ('F31', 'read', 2, WA(4) + 0x124), ('F33', 'read', 2, WA(4) + 0x124),
                                ('F34', 'read', 2, WA(4) + 0x124), ('F35', 'read', 2, WA(4) + 0x124),
                                ('F36', 'read', 2, WA(4) + 0x124), ('F39', 'read', 2, WA(4) + 0x124),
                                ('F45', 'read', 2, WA(4) + 0x124), ('F47', 'read', 2, WA(4) + 0x124)):
        e = F()
        _, flt = e.rd(size, 5, la)
        yield cid, {'first': frame_of(e, 'read', 5, flt)}
    e = F()
    flt = e.wr(2, 5, WA(4) + 0x124, 0x11223344)
    yield 'F32', {'first': frame_of(e, 'last_write', 5, flt, 1, 0x11223344)}
    e = F()
    flt = e.wr(2, 5, WA(4) + 0x124, 0x11111111)
    yield 'F37', {'first': frame_of(e, 'write', 5, flt, 2, 0x11111111)}
    e = F()
    flt = e.wr(2, 5, WA(4) + 0x128, 0x22222222)
    yield 'F38', {'first': frame_of(e, 'write', 5, flt, 2, 0x22222222)}
    e = F()
    _, flt = e.mmu.access(5, WA(4) + 0x124, 1, False, rmw=True)
    yield 'F40', {'first': frame_of(e, 'rmw_read', 5, flt)}
    e = F()
    flt = e.wr(2, 5, WA(4) + 0x124, 0x11223344)
    yield 'F46', {'first': frame_of(e, 'last_write', 5, flt, 1, 0x11223344, traced=True)}
    # a user access to a supervisor-only page; a read beyond a limit
    e = E()
    e.start(e.mk_s, 0)
    d0, flt = e.rd(2, 1, LA3)
    yield 'F48', one(e, 'read', 1, flt, d0, 2)
    e = E()
    e.start(e.mk_lim, 1)
    d0, flt = e.rd(2, 5, LA3)
    yield 'F49', one(e, 'read', 5, flt, d0)


# The cases of the probe that the model does not answer, and why (tools/mmu/README.md has the same list).
NOT_MODELLED = {
    'R00': 'the registers as found on that machine: information',
    'R08': 'translation switched on and off under the cover: the probe\'s own safety check',
    'R51': 'CAAR as found: information (it keeps 32 bits)',
    'F17': 'instruction fetches are the core\'s (section 9.3, 10)', 'F18': 'the same', 'F19': 'the same',
    'F20': 'the same', 'F21': 'the same', 'F22': 'the same', 'F28': 'the same',
    'F41': 'the continuation after a fetch fault is the core\'s (section 10)', 'F42': 'the same', 'F43': 'the same',
    'F44': 'trace without a fault: the core\'s',
    'F50': 'the chip\'s own data cache: this design\'s caches are never stale (D-11)', 'F51': 'the same',
}
