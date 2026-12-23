#!/usr/bin/env python3
"""tools/mmu/gen_vectors.py: test vectors for the unit bench of the MMU block (docs/MMU_SPEC.md 13.2).

Three files in tests/mmu/vec/, each made by running the reference model (tools/mmu/mmu_model.py) with this
design's translation cache (512 entries by index) and writing down every call and its answer:

  chip.vec      the cases of both probes (tools/mmu/probe2.py, which has the first probe's too), the ones the
                owner's chip answered;
  directed.vec  cases for the rules that the probe did not ask about (function code 7, read-modify-write,
                reset, a bus error in a search, the 512 entries' index, the decode of line F, the frames);
  random.vec    random trees and random operations (a fixed seed).

The format (one line a step; numbers in hex without a prefix; '->' and what the model answered):

  new                           a fresh block (every register 0, the cache empty) and a fresh memory of zeros
  mem A V                       before the case starts: physical long word A holds V
  berr LO HI                    physical addresses LO to HI-1 answer with a bus error
  poke A V                      the program writes long word A itself (not through the block)
  reg R V0 V1 FD -> X           PMOVE to R (tc crp srp tt0 tt1 mmusr), FD 0 or 1; X 1: the configuration exception
  get R -> V0 V1                PMOVE from R
  cacr V -> V                   MOVEC to CACR, and what it reads back
  ptest D FC LA LEVEL -> MMUSR A1   D is r or w; A1 is '-' when the address register is not written
  pload D FC LA
  pflusha
  pflushf FC MASK
  pflushe FC MASK LA
  xl D FC LA -> ok PHYS | berr      one page's translation; D is r, w or m (a read-modify-write access)
  acc D FC LA SIZE V -> ok V | berr FA LEFT DONE V    an access of SIZE bytes (V written; V read, or the part read)
  reset
  dec W0 W1 S -> VEC            the decode: S 1 supervisor; VEC the vector number, or 0: the instruction is executed
  frame KIND FC LEFT NWORDS TRACED -> FV PCOFF SSW     the defined fields of a bus error frame
  chk A V                       at the end of the case: long word A holds V

Usage: gen_vectors.py            write the three files
       gen_vectors.py --check    make them again in memory and compare with the files (exit 1 if they differ)
"""
import os
import random
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import probe1  # noqa: E402
import probe2  # noqa: E402
from mmu_model import MMU, Mem, M32  # noqa: E402

HERE = os.path.dirname(os.path.abspath(__file__))
VEC = os.path.join(HERE, '..', '..', 'tests', 'mmu', 'vec')
POLICY = 'idx512'


class Block:
    """The lines of one case; the memory's first values are known only at its end."""
    out = None                  # the list all blocks of a file go to

    def __init__(self):
        self.first = {}
        self.ops = []


class RecMem(Mem):
    def __init__(self, default=None):
        super().__init__(default)
        self.blk = Block()
        self.inside = 0
        self.armed = False
        self.written = set()

    def rd32(self, a):
        a &= M32 & ~3
        if a not in self.d:
            v = self.default(a) & M32
            if v:
                self.blk.first[a] = v
            self.d[a] = v
        return self.d[a]

    def wr32(self, a, v):
        a &= M32 & ~3
        if not self.armed:
            self.blk.first[a] = v & M32
        else:
            if a not in self.d:
                self.rd32(a)
            if not self.inside:
                self.blk.ops.append('poke %X %X' % (a, v & M32))
            self.written.add(a)
        self.d[a] = v & M32

    def set_berr(self, lo, hi):
        self.berr = lambda a: lo <= a < hi
        self.blk.ops.append('berr %X %X' % (lo, hi))

    def finish(self):
        b = self.blk
        lines = ['new'] + ['mem %X %X' % (a, b.first[a]) for a in sorted(b.first)] + b.ops
        lines += ['chk %X %X' % (a, self.d[a]) for a in sorted(self.written)]
        Block.out.extend(lines)


class RecMMU(MMU):
    live = []

    def __init__(self, mem, policy='idx512', broken=()):
        if not isinstance(mem, RecMem):
            raise TypeError
        flush_blocks()                  # a new block: the one before it is complete
        super().__init__(mem, POLICY, broken)
        mem.armed = True
        RecMMU.live.append(self)

    def _log(self, s):
        self.mem.blk.ops.append(s)

    def _in(self, f, *a, **k):
        self.mem.inside += 1
        try:
            return f(*a, **k)
        finally:
            self.mem.inside -= 1

    def pmove_to(self, reg, v0, v1=0, fd=False):
        x = self._in(super().pmove_to, reg, v0, v1, fd)
        self._log('reg %s %X %X %d -> %d' % (reg, v0 & M32, v1 & M32, 1 if fd else 0, 1 if x else 0))
        g = super().pmove_from(reg)
        g = g if isinstance(g, tuple) else (g, 0)
        self._log('get %s -> %X %X' % (reg, g[0], g[1]))
        return x

    def movec_cacr(self, v):
        r = super().movec_cacr(v)
        self._log('cacr %X -> %X' % (v, r))
        return r

    def ptest(self, rd, fc, la, level):
        a1 = self._in(super().ptest, rd, fc, la, level)
        self._log('ptest %s %X %X %d -> %04X %s' % ('r' if rd else 'w', fc, la, level, self.mmusr, '-' if a1 is None else '%X' % a1))
        return a1

    def pload(self, rd, fc, la):
        self._in(super().pload, rd, fc, la)
        self._log('pload %s %X %X' % ('r' if rd else 'w', fc, la))

    def pflusha(self):
        super().pflusha()
        self._log('pflusha')

    def pflush_fc(self, fc, mask):
        super().pflush_fc(fc, mask)
        self._log('pflushf %X %X' % (fc, mask))

    def pflush_ea(self, fc, mask, la):
        super().pflush_ea(fc, mask, la)
        self._log('pflushe %X %X %X' % (fc, mask, la))

    def reset(self):
        super().reset()
        self._log('reset')

    def xl(self, d, fc, la):
        p = self._in(super().translate, fc, la, d == 'w', d == 'm')
        self._log('xl %s %X %X -> %s' % (d, fc, la, 'berr' if p is None else 'ok %X' % p))
        return p

    def access(self, fc, la, size, write, value=0, rmw=False):
        v, f = self._in(super().access, fc, la, size, write, value, rmw)
        d = ('m' if rmw else '') + ('w' if write else 'r')
        if f:
            self._log('acc %s %X %X %d %X -> berr %X %d %d %X' % (d, fc, la, size, value, f['fa'], f['left'], f['done'], v))
        else:
            self._log('acc %s %X %X %d %X -> ok %X' % (d, fc, la, size, value, v))
        return v, f

    def decode_f(self, w0, w1, supervisor):
        v = super().decode_f(w0, w1, supervisor)
        self._log('dec %04X %04X %d -> %d' % (w0, w1, 1 if supervisor else 0, v or 0))
        return v

    def frame(self, kind, fc, size_left, nwords=1, traced=False, chip=False):
        r = super().frame(kind, fc, size_left, nwords, traced, chip)
        if not chip:
            self._log('frame %s %X %d %d %d -> %04X %X %04X' % (kind, fc, size_left, nwords, 1 if traced else 0, r[0], r[1], r[2]))
        return r


def flush_blocks():
    for m in RecMMU.live:
        m.mem.finish()
    RecMMU.live = []


def new(default=None, build=None):
    """A fresh memory and block. build(mem) fills the memory before the case starts."""
    mem = RecMem(default)
    r = build(mem) if build else None
    return RecMMU(mem), mem, r


# ---- chip.vec ------------------------------------------------------------------------------------------------
def gen_chip():
    Block.out = ['# tests/mmu/vec/chip.vec: the cases of the two MMU probes, as this design answers them (512 entries by index).',
                 '# Made by tools/mmu/gen_vectors.py from tools/mmu/probe2.py (and probe1.py). Do not edit. The format: gen_vectors.py\'s head.']
    old = probe1.Env.MemClass, probe1.Env.MMUClass
    probe1.Env.MemClass, probe1.Env.MMUClass = RecMem, RecMMU
    try:
        for cid, _ in probe2.cases(POLICY):
            RecMMU.live[-1].mem.blk.ops.append('# ^ ' + cid)    # (the lines above this one are the case's)
    finally:
        probe1.Env.MemClass, probe1.Env.MMUClass = old
    flush_blocks()
    return Block.out


# ---- directed.vec ----------------------------------------------------------------------------------------------
T, P = 0x00200000, 0x00400000  # tables and pages of the directed cases


def tree3(mem, pages, wp=(), long=False, s=()):
    """4 KB pages, 7/7/6 bits. pages: {logical page number: physical page address or None (invalid)}. Short
    descriptors unless long. Returns the root pointer."""
    alloc = [T + 0x40]

    def table(n, sz):
        a = alloc[0]
        alloc[0] += (n * sz + 15) & ~15
        return a
    sz = 8 if long else 4
    dt = 3 if long else 2
    a_t = table(128, sz)
    b_ts, c_ts = {}, {}
    for lp, pa in sorted(pages.items()):
        ia, ib, ic = (lp >> 13) & 127, (lp >> 6) & 127, lp & 63
        if ia not in b_ts:
            b_ts[ia] = table(128, sz)
            if long:
                mem.wr32(a_t + ia * 8, 0x7FFF0000 | 0xFC00 | dt)
                mem.wr32(a_t + ia * 8 + 4, b_ts[ia])
            else:
                mem.wr32(a_t + ia * 4, b_ts[ia] | dt)
        if (ia, ib) not in c_ts:
            c_ts[(ia, ib)] = table(64, sz)
            if long:
                mem.wr32(b_ts[ia] + ib * 8, 0x7FFF0000 | 0xFC00 | dt)
                mem.wr32(b_ts[ia] + ib * 8 + 4, c_ts[(ia, ib)])
            else:
                mem.wr32(b_ts[ia] + ib * 4, c_ts[(ia, ib)] | dt)
        e = c_ts[(ia, ib)] + ic * sz
        low = (1 if pa is not None else 0) | (4 if lp in wp else 0) | (0x100 if lp in s and long else 0)
        if long:
            mem.wr32(e, 0xFC00 | low)
            mem.wr32(e + 4, pa or 0)
        else:
            mem.wr32(e, (pa or 0) | low)
    return (0x7FFF0000 | dt, a_t)


def mem_pd(mem, lp):
    """The address of the page descriptor of logical page lp in a three-level tree of short descriptors (tree3)."""
    ia, ib, ic = (lp >> 13) & 127, (lp >> 6) & 127, lp & 63
    b_t = mem.rd32(T + 0x40 + ia * 4) & ~15
    c_t = mem.rd32(b_t + ib * 4) & ~15
    return c_t + ic * 4


def data(a):
    return (a * 0x9E3779B1 ^ 0x5bd1e995) & M32 if a >= P else 0


TC3 = 0x80C07760


def gen_directed():
    Block.out = ['# tests/mmu/vec/directed.vec: the rules that the first probe did not ask the chip about.',
                 '# Made by tools/mmu/gen_vectors.py. Do not edit. The format: gen_vectors.py\'s head.']

    def case(title, pages, **kw):
        flush_blocks()
        Block.out.append('# ' + title)
        m, mem, rp = new(data, lambda mem: tree3(mem, pages, **kw))
        m.pmove_to('crp', *rp)
        m.pmove_to('srp', *rp)
        m.pmove_to('tc', TC3)
        return m, mem

    L = 0x00800000              # a logical page far from its physical one
    lp = L >> 12
    m, mem = case('function code 7 is never translated; the others are', {lp: P})
    for fc in range(8):
        m.xl('r', fc, L + 0x10)
        m.xl('w', fc, L + 0x10)
    m.access(7, L + 0x20, 4, False)
    m.access(5, L + 0x20, 4, False)

    m, mem = case('with E clear nothing is translated; the search and the entries work all the same', {lp: P})
    m.pmove_to('tc', TC3 & 0x7FFFFFFF)
    m.xl('r', 5, L)
    m.pload(True, 5, L)
    m.ptest(True, 5, L, 0)
    m.ptest(True, 5, L, 7)
    m.pmove_to('tc', TC3, fd=True)
    m.ptest(True, 5, L, 0)
    m.xl('r', 5, L + 4)

    m, mem = case('a read-modify-write access counts as a write: M is set at its read; WP refuses it', {lp: P, lp + 1: P + 0x1000}, wp=(lp + 1,))
    m.xl('m', 5, L)
    m.ptest(False, 5, L, 0)
    m.xl('m', 5, L + 0x1000)
    m.xl('r', 5, L + 0x1000)
    m.access(5, L + 0x40, 1, False, rmw=True)
    m.access(5, L + 0x40, 1, True, 0x80, rmw=True)

    m, mem = case('a page read, then accessed as a read-modify-write: the second search', {lp: P})
    m.xl('r', 5, L)
    m.ptest(True, 5, L, 0)
    m.xl('m', 5, L)
    m.ptest(True, 5, L, 0)

    m, mem = case('transparent translation and a read-modify-write access: only with RWM', {lp: P})
    m.pmove_to('tt0', 0x00FF8207)       # every address, reads only
    m.xl('r', 5, L)
    m.xl('w', 5, L)
    m.xl('m', 5, L)
    m.pmove_to('tt0', 0x00FF8007)       # writes only
    m.xl('r', 5, L)
    m.xl('w', 5, L)
    m.xl('m', 5, L)
    m.pmove_to('tt0', 0x00FF8107)       # both
    m.xl('m', 5, L)
    m.pmove_to('tt0', 0x00FF0107)       # E clear
    m.xl('m', 5, L)
    m.pmove_to('tt1', 0x00008150)       # addresses $00xxxxxx, function code 5 only
    m.xl('r', 5, 0x00123456)
    m.xl('r', 1, 0x00123456)
    m.xl('r', 5, 0x01123456)
    m.pmove_to('tt1', 0x00008153)       # function codes 4 to 7
    m.xl('r', 6, 0x00123456)
    m.xl('r', 2, 0x00123456)
    m.pmove_to('tt1', 0x00018150)       # address mask bit 0: $00 and $01
    m.xl('r', 5, 0x01123456)
    m.xl('r', 5, 0x02123456)

    m, mem = case('reset: the E bits clear, the cache empty, the rest kept', {lp: P})
    m.pmove_to('tt1', 0x80008107)
    m.pload(True, 5, L)
    m.ptest(True, 5, L, 0)
    m.movec_cacr(0xFFFFFFFF)
    m.reset()
    m.pmove_from('tc')
    m._log('get tc -> %X 0' % m.tc)
    m._log('get tt1 -> %X 0' % m.tt[1])
    m._log('get crp -> %X %X' % tuple(m.crp))
    m.ptest(True, 5, L, 0)
    m.xl('r', 5, L)

    m, mem = case('a bus error on a descriptor fetch: B and I, an entry with B', {lp: P})
    mem.set_berr(T + 0x40 + 0x200 + 0x200, T + 0x40 + 0x200 + 0x200 + 0x100)   # the page table
    m.ptest(True, 5, L, 7)
    m.ptest(True, 5, L, 2)
    m.xl('r', 5, L)
    m.ptest(True, 5, L, 0)

    m, mem = case('the 512 entries: two pages with the same 9 index bits share one entry', {lp: P, lp + 512: P + 0x2000, lp + 1: P + 0x1000})
    m.pload(True, 5, L)
    m.ptest(True, 5, L, 0)
    m.pload(True, 5, L + 0x200000)
    m.ptest(True, 5, L + 0x200000, 0)
    m.ptest(True, 5, L, 0)
    m.xl('r', 5, L)
    m.xl('r', 5, L + 0x200000)
    m.xl('r', 5, L)

    # ---- the function code in the index (section 7; O-180) ----
    # An entry's place is the page's low 9 bits with bit 8 flipped by function code bit 2 and bit 7 by bit 0.
    # So: function codes 1, 2, 5, 6 of one page have four places; function codes that differ only in bit 1
    # (1 and 3, 5 and 7, 0 and 2, 4 and 6) share one; and page X under one function code shares its place with
    # page X + 128, X + 256 or X + 384 under another.
    m, mem = case('the 512 entries: one page under the four usual function codes has four entries',
                  {lp: P})
    for fc in (5, 1, 6, 2):
        m.pload(True, fc, L)
    for fc in (5, 1, 6, 2):
        m.ptest(True, fc, L, 0)
    for fc in (5, 1, 6, 2, 5, 1, 6, 2):
        m.xl('r', fc, L + 4 * fc)
    m.xl('w', 5, L)                     # the second search of a write replaces its own entry and no other
    for fc in (5, 1, 6, 2):
        m.ptest(True, fc, L, 0)

    m, mem = case('the 512 entries: function codes that differ only in bit 1 share a place (1 and 3, 5 and 7, 0 and 2, 4 and 6)',
                  {lp: P})
    for a, b in ((1, 3), (5, 7), (0, 2), (4, 6)):
        m.pload(True, a, L)
        m.pload(True, b, L)
        m.ptest(True, a, L, 0)
        m.ptest(True, b, L, 0)
        m.pload(True, a, L)
        m.ptest(True, b, L, 0)
    for fc in range(8):
        m.ptest(True, fc, L, 0)

    q = [lp, lp + 128, lp + 256, lp + 384]
    m, mem = case('the 512 entries: page X under one function code and pages X + 128, + 256, + 384 under another share a place',
                  {q[0]: P, q[1]: P + 0x1000, q[2]: P + 0x2000, q[3]: P + 0x3000})
    m.pload(True, 2, L)                                 # place X
    m.pload(True, 1, L + 128 * 0x1000)                  # user data of X + 128: place X
    m.ptest(True, 2, L, 0)
    m.ptest(True, 1, L + 128 * 0x1000, 0)
    m.pload(True, 6, L + 256 * 0x1000)                  # supervisor program of X + 256: place X
    m.ptest(True, 1, L + 128 * 0x1000, 0)
    m.ptest(True, 6, L + 256 * 0x1000, 0)
    m.pload(True, 5, L + 384 * 0x1000)                  # supervisor data of X + 384: place X
    m.ptest(True, 6, L + 256 * 0x1000, 0)
    m.ptest(True, 5, L + 384 * 0x1000, 0)
    m.xl('r', 2, L)
    m.xl('r', 5, L + 384 * 0x1000 + 8)
    m.xl('r', 2, L + 4)
    for k, fc in ((0, 5), (1, 5), (2, 5), (3, 2), (0, 1), (1, 6)):      # each of these has a place of its own
        m.pload(True, fc, L + k * 128 * 0x1000)
    for k, fc in ((0, 5), (1, 5), (2, 5), (3, 2), (0, 1), (1, 6), (0, 2), (3, 5)):
        m.ptest(True, fc, L + k * 128 * 0x1000, 0)

    m, mem = case('PTEST of level 0 looks at the place of its own function code; levels 1 to 7 make no entry in any place',
                  {lp: P, lp + 128: P + 0x1000})
    m.pload(True, 5, L)
    for fc in range(8):
        m.ptest(True, fc, L, 0)
        m.ptest(False, fc, L, 0)
    for fc in (1, 2, 6):
        m.ptest(True, fc, L, 7)
        m.ptest(True, fc, L, 0)
    m.ptest(True, 1, L + 128 * 0x1000, 7)               # a search for the page that would share the place: no entry made
    m.ptest(True, 5, L, 0)

    m, mem = case('PLOAD removes and makes the entry at the place of its own function code and leaves the page\'s others',
                  {lp: P, lp + 128: P + 0x1000})
    for fc in (5, 1, 6, 2):
        m.pload(True, fc, L)
    mem.wr32(mem_pd(mem, lp), 0)                        # the page is now invalid in the tables
    m.pload(True, 1, L)                                 # only user data learns it
    for fc in (5, 1, 6, 2):
        m.ptest(True, fc, L, 0)
    m.pload(False, 6, L + 128 * 0x1000)                 # PLOADW of the page that shares the place of (1, X): it replaces it
    m.ptest(True, 1, L, 0)
    m.ptest(True, 6, L + 128 * 0x1000, 0)
    for fc in (5, 6, 2):
        m.xl('r', fc, L)
    m.xl('r', 1, L)

    def four(m):
        for fc in (5, 1, 6, 2):
            m.pload(True, fc, L)
            m.pload(True, fc, L + 0x1000)

    def show(m):
        for fc in (5, 1, 6, 2):
            m.ptest(True, fc, L, 0)
            m.ptest(True, fc, L + 0x1000, 0)

    m, mem = case('PFLUSH with an address: the page\'s entries in the selected function codes go, wherever they are; no other page\'s',
                  {lp: P, lp + 1: P + 0x1000, lp + 2: P + 0x2000})
    for fc, mask in ((5, 7), (1, 7), (6, 7), (2, 7),    # one function code each
                     (5, 4), (1, 4),                    # supervisor, user: two places each
                     (6, 1), (5, 1),                    # program (bit 0 clear), data
                     (2, 3), (0, 0), (7, 0),            # low two bits; mask 0: all four places
                     (3, 7), (7, 7), (0, 7), (4, 7)):   # function codes that have no entry
        four(m)
        m.pflush_ea(fc, mask, L + 0x123)
        show(m)
    four(m)
    m.pflush_ea(5, 0, L + 0x2000)                       # a page with no entry
    show(m)

    m, mem = case('PFLUSH with an address beside other pages\' entries in the page\'s four places: they stay',
                  {q[0]: P, q[1]: P + 0x1000, q[2]: P + 0x2000, q[3]: P + 0x3000})
    for sel in ((5, 0), (2, 7), (1, 4), (6, 1)):
        m.pload(True, 2, L)                             # place X
        m.pload(True, 2, L + 128 * 0x1000)              # place X + 128: where (1, X) would be
        m.pload(True, 2, L + 256 * 0x1000)              # place X + 256: where (6, X) would be
        m.pload(True, 2, L + 384 * 0x1000)              # place X + 384: where (5, X) would be
        m.pflush_ea(sel[0], sel[1], L)
        for k in range(4):
            m.ptest(True, 2, L + k * 128 * 0x1000, 0)
    m.pload(True, 5, L)                                 # (5, X) at place X + 384, in the place of (2, X + 384)
    m.pflush_ea(2, 0, L + 384 * 0x1000)                 # X + 384 under every function code: (5, X) is another page and stays
    m.ptest(True, 5, L, 0)
    m.pflush_ea(1, 4, L)                                # user codes of X: (5, X) stays
    m.ptest(True, 5, L, 0)
    m.pflush_ea(1, 0, L)
    m.ptest(True, 5, L, 0)

    m, mem = case('PFLUSH by function code without an address, and PFLUSHA: everything goes, in every place',
                  {lp: P, lp + 1: P + 0x1000})
    for fl in (lambda: m.pflush_fc(2, 7), lambda: m.pflush_fc(5, 4), lambda: m.pflush_fc(0, 0), lambda: m.pflusha()):
        four(m)
        fl()
        show(m)

    m, mem = case('an access after a flush with an address searches again, in each function code that was flushed and in no other',
                  {lp: P})
    for fc in (5, 1, 6, 2):
        m.xl('r', fc, L)
    mem.wr32(mem_pd(mem, lp), 0)                        # the page is now invalid in the tables
    m.pflush_ea(1, 4, L)                                # user: function codes 1 and 2
    for fc in (5, 6, 1, 2):
        m.xl('r', fc, L)
    m.pflush_ea(6, 7, L)
    for fc in (5, 6):
        m.xl('r', fc, L)

    m, mem = case('accesses that cross a page: both parts; the second page invalid; the second write-protected',
                  {lp: P, lp + 1: P + 0x3000, lp + 2: None, lp + 3: P + 0x5000, lp + 4: P + 0x6000}, wp=(lp + 4,))
    m.access(5, L + 0xFFE, 4, False)
    m.access(5, L + 0xFFF, 2, True, 0xA1B2)
    m.access(5, L + 0xFFD, 4, True, 0x11223344)
    m.access(5, L + 0x1FFE, 4, False)
    m.access(5, L + 0x1FFD, 4, True, 0x55667788)
    m.access(5, L + 0x1FFF, 2, False)
    m.access(5, L + 0x3FFE, 4, True, 0x99AABBCC)
    m.access(5, L + 0x3FFE, 4, False)
    m.access(5, L + 0x3FFF, 4, False, rmw=True)

    m, mem = case('a root of type 0 that was loaded with E clear: the search is invalid', {lp: P})
    m.pmove_to('tc', TC3 & 0x7FFFFFFF)
    m.pmove_to('crp', 0x7FFF0000, T + 0x40)
    m.ptest(True, 5, L, 7)
    m.pload(True, 5, L)
    m.ptest(True, 5, L, 0)

    m, mem = case('low bits in a page address and in a long table address are not used', {lp: P}, long=True)
    a_t = T + 0x40
    ia, ib, ic = (lp >> 13) & 127, (lp >> 6) & 127, lp & 63
    b_t = mem.rd32(a_t + ia * 8 + 4)
    mem.wr32(a_t + ia * 8 + 4, b_t | 0xF)
    c_t = mem.rd32(b_t + ib * 8 + 4)
    mem.wr32(c_t + ic * 8 + 4, P | 0xABC)
    m.ptest(True, 5, L + 0x123, 7)
    m.xl('r', 5, L + 0x123)

    m, mem = case('S of a long page descriptor: a user access is refused, a supervisor one is not; the entries are apart', {lp: P}, long=True, s=(lp,))
    m.xl('r', 1, L)
    m.ptest(True, 1, L, 0)
    m.ptest(True, 1, L, 7)
    m.xl('r', 5, L)
    m.xl('w', 6, L)

    flush_blocks()
    Block.out.append('# CACR')
    m, mem, _ = new()
    for v in (0xFFFFFFFF, 0x0808, 0x3313, 0x0001, 0):
        m.movec_cacr(v)
    flush_blocks()
    Block.out.append('# the decode of line F and of CALLM, RTM: every first word of coprocessor number 0 with a set of command words,')
    Block.out.append('# and a sample of the other coprocessor numbers')
    m, mem, _ = new()
    cmds = [0x0000, 0x0800, 0x0900, 0x0A00, 0x0B00, 0x0C00, 0x0D00, 0x0E00, 0x0F00, 0x0801, 0x1000, 0x0400,
            0x2000, 0x2010, 0x2200, 0x2211, 0x2008, 0x2001, 0x2002, 0x2207, 0x20F5, 0x2100, 0x2400, 0x2410, 0x2500, 0x2800, 0x2C01,
            0x3000, 0x3010, 0x30F5, 0x3008, 0x3002, 0x3400, 0x3800, 0x3815, 0x3C15, 0x3900,
            0x4000, 0x4100, 0x4200, 0x4300, 0x4400, 0x4800, 0x4900, 0x4A00, 0x4C00, 0x4D00, 0x4E00, 0x5000, 0x5200, 0x4001,
            0x6000, 0x6100, 0x6200, 0x6300, 0x6400, 0x6600, 0x6001, 0x7200, 0x7600,
            0x8000, 0x8010, 0x8200, 0x8215, 0x8115, 0x8315, 0x8515, 0x8735, 0x9C15, 0x9D15, 0x9E35, 0x9F15, 0x9C35, 0x8408, 0x8402,
            0xA000, 0xC000, 0xE000]
    for w0 in list(range(0xF000, 0xF040)) + [0xF048, 0xF050, 0xF07C, 0xF080, 0xF0C0, 0xF110, 0xF108, 0xF118, 0xF120, 0xF128,
                                              0xF13A, 0xF150, 0xF158, 0xF160, 0xF17A, 0xF180, 0xF1C0]:
        for w1 in (cmds if w0 < 0xF040 and (w0 & 7) in (0, 1, 2) else cmds[:1] + [0x4200, 0x2400, 0x8215]):
            for sup in (1, 0):
                m.decode_f(w0, w1, bool(sup))
    for w0 in (0xF200, 0xF310, 0xF350, 0xF328, 0xF508, 0xF518, 0xF568, 0xF4D8, 0xF620, 0xF710, 0xF758, 0xFF10, 0xFF50, 0xFE80,
               0x06D0, 0x06C0, 0x06C8, 0x06F9, 0x4E71):
        for sup in (1, 0):
            m.decode_f(w0, 0x9000, bool(sup))
    # An indirect descriptor's address: only its two low bits are not part of it. (The random trees put every
    # target at a multiple of 16, so they do not ask this.)
    for long in (False, True):
        m, mem = case('indirect descriptors (%s) whose targets are 4, 8 and 12 bytes above a multiple of 16'
                      % ('long' if long else 'short'), {lp + i: P + i * 0x1000 for i in range(4)}, long=long)
        for i, (off, junk) in enumerate(((4, 0), (8, 1), (12, 2), (4, 3))):
            if long:
                a_t = T + 0x40
                b_t = mem.rd32(a_t + ((lp >> 13) & 127) * 8 + 4) & ~15
                c_t = mem.rd32(b_t + ((lp >> 6) & 127) * 8 + 4) & ~15
                pd = c_t + ((lp + i) & 63) * 8
                tgt = T + 0x6000 + i * 0x40 + off
                mem.wr32(tgt, 0xFC00 | 1)
                mem.wr32(tgt + 4, P + 0x10000 + i * 0x1000)
                mem.wr32(pd, 0xFC00 | 3)
                mem.wr32(pd + 4, tgt | junk)
            else:
                pd = mem_pd(mem, lp + i)
                tgt = T + 0x6000 + i * 0x40 + off
                mem.wr32(tgt, (P + 0x10000 + i * 0x1000) | 1)
                mem.wr32(pd, tgt | 2)
        for i in range(4):
            m.ptest(True, 5, L + i * 0x1000, 7)
            m.xl('r', 5, L + i * 0x1000 + 0x24)
            m.access(1, L + i * 0x1000 + 0x40, 4, True, 0x11110000 + i)
            m.ptest(True, 1, L + i * 0x1000, 0)
    flush_blocks()
    Block.out.append('# the defined fields of a bus error frame')
    m, mem, _ = new()
    for kind in ('read', 'write', 'last_write', 'rmw_read', 'rmw_write'):
        for fc in (1, 2, 5, 6):
            for left in (1, 2, 3, 4):
                for nwords in (1, 2, 5):
                    for traced in (False, True):
                        m.frame(kind, fc, left, nwords, traced)
    flush_blocks()
    return Block.out


# ---- random.vec -----------------------------------------------------------------------------------------------
def rand_tc(rng):
    ps = rng.choice([8, 9, 10, 12, 12, 12, 13, 15])
    is_ = rng.choice([0, 0, 0, 4, 8, rng.randrange(0, 12)])
    rest = 32 - ps - is_
    while True:
        n = rng.choice([1, 2, 3, 3, 4])
        if n == 1:
            f = [rest]
        else:
            cuts = sorted(rng.sample(range(1, rest), n - 1)) if rest > n else None
            if cuts is None:
                continue
            f = [b - a for a, b in zip([0] + cuts, cuts + [rest])]
        if all(1 <= x <= 15 for x in f):
            break
    f += [0] * (4 - len(f))
    tc = 0x80000000 | ps << 20 | is_ << 16 | f[0] << 12 | f[1] << 8 | f[2] << 4 | f[3]
    if rng.random() < 0.2:
        tc |= 0x01000000
    if rng.random() < 0.3:
        tc |= 0x02000000
    return tc


class Tree:
    """Grows a tree along the addresses that are asked for, with every kind of descriptor."""

    def __init__(self, rng, mem, tc):
        self.rng, self.mem, self.tc = rng, mem, tc
        self.ps, self.is_ = (tc >> 20) & 15, (tc >> 16) & 15
        self.ti = [w for w in ((tc >> 12) & 15, (tc >> 8) & 15, (tc >> 4) & 15, tc & 15)]
        self.ti = self.ti[:self.ti.index(0)] if 0 in self.ti else self.ti
        self.fcl = bool(tc & 0x01000000)
        self.free = 0x00100040
        self.pfree = 0x40000000
        self.descs = []         # addresses of descriptors, for the pokes

    def alloc(self, n):
        a = self.free
        self.free += (n + 15) & ~15
        return a

    def page(self):
        a = self.pfree
        self.pfree += 1 << self.ps
        if self.rng.random() < 0.15:
            a |= self.rng.randrange(1 << self.ps) & ~0xFF       # low bits that must not count
        return a

    def limit(self, idx):
        r = self.rng.random()
        if r < 0.6:
            return 0x7FFF0000
        if r < 0.75:
            return idx << 16                                    # upper limit, just met
        if r < 0.85:
            return 0x80000000 | idx << 16                       # lower limit, just met
        if r < 0.93:
            return ((idx - 1) & 0x7FFF) << 16 if idx else 0x80010000   # refuses
        return 0x80000000 | ((idx + 1) & 0x7FFF) << 16          # refuses

    def flags(self, long, page):
        rng = self.rng
        f = 0
        if rng.random() < 0.15:
            f |= 4
        if rng.random() < 0.3:
            f |= 8
        if page and rng.random() < 0.2:
            f |= 0x10
        if page and rng.random() < 0.2:
            f |= 0x40
        if long and rng.random() < 0.12:
            f |= 0x100
        if long:
            f |= rng.choice([0, 0xFC00])
        return f

    def root(self, la, fc):
        rng = self.rng
        r = rng.random()
        idx0 = self.index(la, 0)
        if r < 0.06:
            return [self.limit(idx0) | 1, (rng.randrange(0, 64) << self.ps) | (rng.randrange(16) if rng.random() < 0.3 else 0)]
        long = rng.random() < 0.5
        n = 8 if self.fcl else 1 << self.ti[0]
        t = self.alloc(n * (8 if long else 4))
        return [(self.limit(idx0) if rng.random() < 0.5 else 0x7FFF0000) | (3 if long else 2), t | (rng.randrange(16) if rng.random() < 0.2 else 0)]

    def index(self, la, k):
        pos = 32 - self.is_ - sum(self.ti[:k + 1])
        return (la >> pos) & ((1 << self.ti[k]) - 1)

    def walk(self, rp, la, fc):
        """Make sure descriptors exist along the path of (la, fc) from the root pointer rp."""
        rng, mem = self.rng, self.mem
        if rp[0] & 3 != 2 and rp[0] & 3 != 3:
            return
        ta, long = rp[1] & ~15, rp[0] & 3 == 3
        levels = ([-1] if self.fcl else []) + list(range(len(self.ti)))
        for k, lvl in enumerate(levels):
            last = k == len(levels) - 1
            idx = fc & 7 if lvl < 0 else self.index(la, lvl)
            ea = ta + idx * (8 if long else 4)
            d0 = mem.rd32(ea)
            if ea not in self.descs:
                self.descs.append(ea)
                r = rng.random()
                nidx = 0 if last else self.index(la, levels[k + 1])
                if last:
                    if r < 0.70:
                        self.put(ea, long, 1, self.page(), self.flags(long, True), 0)
                    elif r < 0.85:
                        tl = rng.random() < 0.5
                        x = self.alloc(16)
                        self.descs.append(x)
                        r2 = rng.random()
                        if r2 < 0.75:
                            self.put(x, tl, 1, self.page(), self.flags(tl, True), 0)
                        elif r2 < 0.9:
                            self.put(x, tl, 0, 0, 0, 0)
                        else:
                            self.put(x, tl, 2, self.alloc(16), 0, 0)
                        self.put(ea, long, 3 if tl else 2, x | rng.choice([0, 0, 1, 2, 3]), 0, 0, indirect=True)
                    else:
                        self.put(ea, long, 0, rng.randrange(1 << 20) << 8, 0, 0)
                else:
                    if r < 0.08:
                        self.put(ea, long, 0, 0, 0, 0)
                    elif r < 0.18:
                        self.put(ea, long, 1, self.page() + (rng.choice([0, 1, 3]) << (self.ps + 2)), self.flags(long, True), self.limit(nidx))
                    else:
                        nl = rng.random() < 0.5
                        n = 1 << self.ti[levels[k + 1]]
                        t = self.alloc(n * (8 if nl else 4))
                        self.put(ea, long, 3 if nl else 2, t, self.flags(long, False), self.limit(nidx))
                d0 = mem.rd32(ea)
            t = d0 & 3
            if t < 2 or last:
                return
            ta = (mem.rd32(ea + 4) if long else d0) & ~15
            long = t == 3

    def put(self, ea, long, dt, addr, flags, lim, indirect=False):
        mem = self.mem
        if long:
            mem.wr32(ea, (lim | (flags & 0xFFFC) | dt) & M32)
            mem.wr32(ea + 4, addr if (dt != 2 and dt != 3) or indirect else addr | self.rng.choice([0, 0, 0, 5, 0xF]))
        elif indirect:
            mem.wr32(ea, (addr & ~3) | dt)
        elif dt in (2, 3):
            mem.wr32(ea, addr | (flags & 0xC) | dt)
        else:
            mem.wr32(ea, (addr & ~0xFF) | (flags & 0x5C) | dt)


def gen_random(ncases=160, nops=44, seed=20261222):
    rng = random.Random(seed)
    Block.out = ['# tests/mmu/vec/random.vec: %d random trees with %d random operations each (seed %d).' % (ncases, nops, seed),
                 '# Made by tools/mmu/gen_vectors.py. Do not edit. The format: gen_vectors.py\'s head.']
    for c in range(ncases):
        flush_blocks()
        Block.out.append('# random %d' % c)
        st = {}

        def grow(mem):
            tc = rand_tc(rng)
            tr = Tree(rng, mem, tc)
            ps = tr.ps
            top = 1 << (32 - tr.is_)
            las = []
            for _ in range(rng.randrange(4, 9)):
                la = rng.randrange(0, top) | (rng.choice([0, 0, 1 << 31, 3 << 30]) if tr.is_ else 0)
                las.append(la & M32)
            for la in list(las)[:4]:
                las.append((la + (1 << ps)) & M32)                          # the next page
                las.append((la ^ (1 << (ps + 9))) & M32 if ps + 9 < 32 else la)   # the same 9 bits among the 512
                # the page whose entry under another function code has this page's place (the two upper index bits)
                las.append((la ^ (rng.choice([1, 2, 3]) << (ps + 7))) & M32 if ps + 9 < 32 else la)
                las.append((la ^ (1 << ps)) & M32)
            crp = tr.root(las[0], 5)
            srp = tr.root(las[0], 5) if tc & 0x02000000 else list(crp)
            for la in las:
                for fc in [1, 2, 5, 6] if (tr.fcl or tc & 0x02000000) else [5]:
                    tr.walk(srp if (tc & 0x02000000 and fc & 4) else crp, la, fc)
            st.update(tc=tc, tr=tr, ps=ps, las=las, crp=crp, srp=srp)

        m, mem, _ = new(lambda a: (a * 0x9E3779B1 ^ 0x1234567) & M32 if a >= 0x40000000 else 0, grow)
        tc, tr, ps, las, crp, srp = st['tc'], st['tr'], st['ps'], st['las'], st['crp'], st['srp']
        if rng.random() < 0.1 and tr.descs:
            a = rng.choice(tr.descs) & ~0xFF
            mem.set_berr(a, a + 0x100)
        if rng.random() < 0.15:
            m.pmove_to('tt0', (las[1] >> 24) << 24 | rng.choice([0x8107, 0x8207, 0x8007, 0x8150, 0x8143, 0x0107, 0x018107]))
        m.pmove_to('crp', *crp)
        m.pmove_to('srp', *srp)
        m.pmove_to('tc', tc if rng.random() < 0.92 else tc & 0x7FFFFFFF)

        def addr():
            la = rng.choice(las) & ~((1 << ps) - 1)
            r = rng.random()
            if r < 0.25:
                return (la + (1 << ps) - rng.choice([1, 2, 3])) & M32   # just under the end of the page
            return (la + rng.randrange(1 << ps)) & M32

        def fc_():
            return rng.choice([5, 5, 5, 1, 1, 2, 6, 6, 0, 3, 4, 7])

        for _ in range(nops):
            r = rng.random()
            if r < 0.30:
                m.xl(rng.choice('rrrwwm'), fc_(), addr())
            elif r < 0.50:
                w = rng.random() < 0.45
                m.access(fc_(), addr(), rng.choice([1, 2, 4, 4]), w, rng.getrandbits(32) if w else 0, rmw=rng.random() < 0.1)
            elif r < 0.64:
                m.ptest(rng.random() < 0.6, fc_(), addr(), rng.choice([0, 0, 0, 1, 2, 3, 4, 5, 6, 7, 7, 7]))
            elif r < 0.74:
                m.pload(rng.random() < 0.5, fc_(), addr())
            elif r < 0.79:
                # often with entries of the page made first and looked for afterwards, under function codes that
                # the flush selects and that it does not (their places differ: section 7)
                la = addr()
                near = [fc_() for _ in range(rng.choice([0, 2, 3]))]
                for g in near:
                    m.pload(rng.random() < 0.5, g, la)
                m.pflush_ea(fc_(), rng.choice([7, 7, 4, 0, 3, 1, 5]), la)
                for g in near + ([fc_()] if near else []):
                    m.ptest(True, g, la, 0)
            elif r < 0.82:
                m.pflush_fc(fc_(), rng.choice([7, 4, 0, 3]))
            elif r < 0.84:
                m.pflusha()
            elif r < 0.89 and tr.descs:
                a = rng.choice(tr.descs)
                v = mem.rd32(a)
                mem.wr32(a, v ^ rng.choice([1, 3, 4, 4, 0x10, 8, 0x100]))
            elif r < 0.93:
                reg = rng.choice(['tc', 'tc', 'crp', 'srp', 'tt0', 'tt1', 'mmusr'])
                fd = rng.random() < 0.5
                if reg == 'tc':
                    v = rng.choice([tc, tc, tc & 0x7FFFFFFF, tc ^ 0x00100000, tc ^ 0x00000001, rand_tc(rng), tc | 0x7C000000])
                    m.pmove_to('tc', v, 0, fd)
                    if m.tc & 0x00F00000 != tc & 0x00F00000 or not m.tc & 0x80000000:
                        m.pmove_to('tc', tc)                            # (the tree is built for this layout)
                elif reg in ('crp', 'srp'):
                    v = crp if reg == 'crp' else srp
                    m.pmove_to(reg, v[0] ^ rng.choice([0, 0, 0xFFFC, 3]), v[1], fd)
                    if getattr(m, reg) != v:
                        m.pmove_to(reg, v[0], v[1])
                elif reg == 'mmusr':
                    m.pmove_to('mmusr', rng.getrandbits(16))
                else:
                    m.pmove_to(reg, (rng.choice(las) >> 24) << 24 | rng.choice([0x8107, 0x8207, 0x8007, 0x8150, 0x0107, 0x7F8107, 0, 0xFFFF]), 0, fd)
            elif r < 0.94:
                m.reset()
                m.pmove_to('tc', tc)
            else:
                m.xl(rng.choice('rw'), 5, addr())
    flush_blocks()
    return Block.out


FILES = (('chip.vec', gen_chip), ('directed.vec', gen_directed), ('random.vec', gen_random))

if __name__ == '__main__':
    check = '--check' in sys.argv
    bad = 0
    os.makedirs(VEC, exist_ok=True)
    for name, fn in FILES:
        text = '\n'.join(fn()) + '\n'
        path = os.path.join(VEC, name)
        nlines = text.count('\n')
        ncases = text.count('\nnew\n')
        if check:
            same = os.path.exists(path) and open(path).read() == text
            print('%-13s %6d lines, %4d blocks: %s' % (name, nlines, ncases, 'as the file' if same else 'NOT as the file'))
            bad += not same
        else:
            with open(path, 'w') as f:
                f.write(text)
            print('%-13s %6d lines, %4d blocks written' % (name, nlines, ncases))
    sys.exit(1 if bad else 0)
