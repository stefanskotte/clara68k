#!/usr/bin/env python3
"""tools/mmu/mmu_model.py: the reference model of the MC68030's MMU as this project builds it (row A20).

It is docs/MMU_SPEC.md sections 2 and 4 to 9 as a program: the six registers and what they keep, the
configuration exception, transparent translation, the table search with its writes of the used and modified
bits, the translation cache as software sees it, PTEST, PLOAD, PFLUSH, the access rule (with accesses that
cross a page), the decode of line F with coprocessor number 0, and the fields of a bus error frame that a
handler may use.

Written from the Motorola manuals (described in our own words in the specification) and from the answers of
the owner's chip (tests/mmu/chip/). No other implementation and no emulator's source was read. Where the manual
and the chip differ the model follows the chip (O-49).

Every rule that the chip settled, and every rule of the manual that a case can tell apart, has a name in RULES.
A model made with broken={name} does that one thing wrong; tools/mmu/mutants.py shows that the chip's cases or
the vectors notice each of them (the must-fail checks).

The translation cache has three policies:
  'unbounded'  every entry stays until it is flushed or reloaded (what software may at most rely on);
  'chip22'     22 entries, the oldest replaced (the chip's own rule of replacement is not defined);
  'idx512'     this design: 512 entries. An entry's place is the 9 address bits above the page offset with the
               two upper ones flipped by bits 2 and 0 of the function code (section 7; O-180), so one page has a
               place for each of supervisor and user, program and data.
"""

M32 = 0xFFFFFFFF
M_B, M_L, M_S, M_W, M_I, M_M, M_T = 0x8000, 0x4000, 0x2000, 0x0800, 0x0400, 0x0200, 0x0040
TC_E, TC_SRE, TC_FCL = 0x80000000, 0x02000000, 0x01000000
TC_KEEP, TT_KEEP, MMUSR_KEEP, CACR_KEEP = 0x83FFFFFF, 0xFFFF8777, 0xEE47, 0x3313

RULES = {
    # the registers
    'tc_keep':            'TC keeps $83FFFFFF',
    'tt_keep':            'TT0 and TT1 keep $FFFF8777',
    'mmusr_keep':         'MMUSR keeps $EE47',
    'rp_keeps_all':       'CRP and SRP keep all 64 bits (chip)',
    'cacr_keep':          'CACR reads back $3313 of all ones',
    'tc_check_needs_e':   'TC is checked only when E is set in the value written (chip)',
    'tc_ps_checked':      'page size codes 0 to 7 are refused',
    'tc_sum_32':          'PS + IS + the index fields must be 32',
    'tc_sum_stops':       'the sum of the index fields stops at the first zero field',
    'cfg_clears_e':       'a refused TC is loaded with E clear',
    'rp_dt0_exception':   'a root pointer of type 0 takes the configuration exception',
    'rp_dt0_loaded':      'and is loaded all the same',
    'dt0_ptest_zero':     'with a root pointer of type 0, PTEST of levels 1 to 7 gives MMUSR 0 and does not write its address register (chip)',
    'ptest_a_fc':         'PTEST\'s address register holds the function code when a table root\'s search fetched no descriptor (chip)',
    'fail_m_none':        'a failed search that fetched no descriptor leaves an entry with M (chip)',
    'fail_m_bit4':        'a failed search leaves an entry with M as bit 4 of the last descriptor it fetched (chip)',
    'pt0_m_with_b':       'PTEST of level 0 shows M also of an entry with B (chip)',
    'flush_on_pmove':     'PMOVE to TC, CRP, SRP, TT0, TT1 empties the translation cache',
    'fd_no_flush':        'not with FD',
    'mmusr_no_flush':     'PMOVE to MMUSR never flushes',
    # transparent translation
    'tt_e':               'a TT register matches only with its E set',
    'tt_addr_mask':       'address mask bits that are 1 are not compared',
    'tt_fc':              'the function code is compared',
    'tt_fc_mask':         'function code mask bits that are 1 are not compared',
    'tt_rw':              'with RWM clear the direction must be the one R/W names',
    'tt_rmw_needs_rwm':   'a read-modify-write access matches only with RWM set',
    'fc7_untranslated':   'function code 7 is never translated',
    'e_clear_identity':   'with TC.E clear an address is not translated',
    # the search
    'sre':                'SRE: supervisor function codes use SRP',
    'fcl':                'FCL: the first table is indexed by the function code',
    'root_limit':         'the root limit applies to the first index',
    'fcl_no_root_limit':  'not when FCL is set and the root is a table',
    'rootpage_limit_fcl': 'a root of type page checks its limit also with FCL (chip)',
    'rootpage_m':         'a root of type page gives an entry with M set (chip)',
    'limit_before_u':     'a long descriptor whose limit refuses is not marked used (chip)',
    'limit_lower':        'L/U set: the index must not be below the limit',
    'limit_upper':        'L/U clear: the index must not be above the limit',
    'et_limit':           'a long early termination descriptor limits the next index',
    'et_add':             'early termination adds the unused bits to the page address, with carry (chip)',
    'indirect_one':       'an indirect descriptor must lead to a page descriptor',
    'indirect_unwritten': 'an indirect descriptor is never written (chip)',
    'indirect_format':    'the type of the indirect descriptor is the format of its target',
    'u_written':          'the search sets U in every descriptor on the way',
    'm_written':          'a search for a write sets M in the page descriptor',
    'wp_no_m':            'not when WP was found anywhere on the way',
    'read_no_m':          'a search for a read never sets M',
    'wp_tables':          'WP of a table descriptor counts',
    's_long':             'S of a long descriptor refuses a user access',
    's_no_write':         'at and below an S refusal nothing is written (chip)',
    's_runs_to_end':      'the search runs to its end under an S refusal; S without I (chip)',
    'n_fetches':          'N is the number of descriptors fetched (chip)',
    'ptest_no_write':     'PTEST writes nothing into the tables',
    'ptest_level':        'PTEST stops after its level',
    'search_e_clear':     'the search works with E clear (chip)',
    # the translation cache
    'ptest_no_entry':     'PTEST makes no entry',
    'pload_entry':        'PLOAD makes an entry',
    'pload_mmusr':        'PLOAD leaves MMUSR alone',
    'pload_replaces':     'PLOAD replaces an entry that is there',
    'key_fc':             'the function code is part of an entry',
    'key_all_bits':       'the address bits the initial shift skips are part of an entry (chip)',
    'key_page':           'an entry is for one page (also inside an early termination block)',
    'b_stays':            'an entry of a failed search stays until flushed (chip)',
    'wp_stays':           'an entry with WP stays until flushed (chip)',
    'm_second_search':    'a write through an entry with M clear searches again and sets M',
    'pflush_mask_ones':   'PFLUSH compares the function code bits whose mask bit is 1',
    'pflush_ea_page':     'PFLUSH with an address removes only that page',
    'pflush_ea_sel':      'PFLUSH with an address removes only the function codes that the mask selects',
    # this design's 512 entries (policy idx512)
    'ix_fc':              'an entry\'s place takes in the function code: bits 2 and 0 flip the two upper index bits (O-180)',
    'pflush_ea_places':   'PFLUSH with an address looks at every place the page can have, one for each pair of those bits',
    # PTEST level 0
    'pt0_t':              'PTEST level 0 reports a transparent match in T',
    'pt0_i':              'PTEST level 0 reports no entry as I',
    'pt0_wm':             'PTEST level 0 reports W and M of the entry',
    # accesses
    'rmw_as_write':       'a read-modify-write access counts as a write',
    'wp_faults_write':    'a write through an entry with WP is a bus error',
    'cross_first_done':   'an access that crosses a page does its first part before the second faults (chip)',
    'cross_fault_addr':   'and the fault address is the first byte of the second page (chip)',
    # line F
    'f_user_priv':        'a general or save/restore form of coprocessor 0 in user state is a privilege violation',
    'f_cond_linef':       'the conditional forms take the line-F trap in both states (chip)',
    'f_strict':           'forms that are not a 68030\'s take the line-F trap in supervisor state (chip)',
    'f_sr_ea':            'a save or restore form with an addressing mode that is not valid for it takes the line-F trap also in user state (chip)',
    'f_ea_control':       'only control alterable addressing modes are valid (chip)',
    'f_fd_to_mem':        'FD with a move to memory or with MMUSR is not valid (chip)',
    # frames
    'frame_last_write_a': 'a fault of an instruction\'s last write has format $A and the next PC',
    'frame_rm':           'RM is set for the cycles of TAS and CAS',
    'frame_size':         'SIZE is what is left of the access',
}


class Mem:
    """Physical memory as long words. default(a) gives a long word never written; berr(a) says a bus error."""

    def __init__(self, default=None):
        self.d = {}
        self.default = default or (lambda a: 0)
        self.berr = lambda a: False
        self.log = []                   # (address, old, new) of every long word written by a search

    def rd32(self, a):
        a &= M32 & ~3
        return self.d[a] if a in self.d else self.default(a) & M32

    def wr32(self, a, v):
        self.d[a & M32 & ~3] = v & M32

    def rd8(self, a):
        return (self.rd32(a) >> (8 * (3 - (a & 3)))) & 0xFF

    def wr8(self, a, v):
        sh = 8 * (3 - (a & 3))
        self.wr32(a, (self.rd32(a) & ~(0xFF << sh)) | ((v & 0xFF) << sh))


class Res:
    """What a search gives."""

    def __init__(self):
        self.st = 0             # MMUSR bits and N
        self.last = 0           # physical address of the last descriptor fetched; if none was: section 8.3
        self.none = False       # the root pointer has type 0: PTEST answers nothing (section 8.3)
        self.ld0 = None         # the first long word of the last descriptor fetched
        self.fail = False       # the entry gets B
        self.wp = False
        self.m = False
        self.ci = False
        self.phys = 0           # physical address of the logical address asked for

    def __repr__(self):
        return 'Res(st=%04X last=%08X fail=%d wp=%d m=%d phys=%08X)' % (self.st, self.last, self.fail, self.wp, self.m, self.phys)


class Entry:
    def __init__(self, key, r, ps):
        self.key = key
        self.b, self.wp, self.m, self.ci = r.fail, r.wp, r.m, r.ci
        self.ppage = r.phys >> ps


class Atc:
    def __init__(self, policy, broken=frozenset()):
        assert policy in ('unbounded', 'chip22', 'idx512')
        self.policy = policy
        self.broken = broken
        self.e = {}             # unbounded, chip22: key -> Entry (insertion order); idx512: index -> Entry

    def _ix(self, key):
        """The place of an entry among the 512: the page's low 9 bits, the two upper ones flipped by function code
        bits 2 and 0 (rtl/mmu/cr_mmu.v: tlb_ix).  Function codes that differ only in bit 1 share a place."""
        fc, page = key
        if 'ix_fc' in self.broken:
            return page & 511
        return (page ^ ((fc >> 2 & 1) << 8) ^ ((fc & 1) << 7)) & 511

    def get(self, key):
        if self.policy == 'idx512':
            e = self.e.get(self._ix(key))
            return e if e is not None and e.key == key else None
        return self.e.get(key)

    def put(self, e):
        if self.policy == 'idx512':
            self.e[self._ix(e.key)] = e
            return
        self.e.pop(e.key, None)
        if self.policy == 'chip22' and len(self.e) >= 22:
            del self.e[next(iter(self.e))]
        self.e[e.key] = e

    def remove(self, key):
        if self.policy == 'idx512':
            if self.get(key) is not None:
                del self.e[self._ix(key)]
        else:
            self.e.pop(key, None)

    def clear(self):
        self.e.clear()

    def flush(self, sel, page=None, fc=0):
        """Remove the entries whose function code sel(fc) selects; of one page if page is given (fc: the function
        code the instruction named, which matters only to a model with a rule broken)."""
        if self.policy == 'idx512':
            # without an address this design removes more than asked: everything.  With an address it looks at the
            # page's four places and removes exactly the entries of that page whose function code is selected.
            if page is None:
                self.e.clear()
            else:
                places = {self._ix((f, page)) for f in range(8)}
                if 'pflush_ea_places' in self.broken:
                    places = {self._ix((fc, page))}
                for i in places:
                    e = self.e.get(i)
                    if e is not None and e.key[1] == page and sel(e.key[0]):
                        del self.e[i]
            return
        for k in [k for k in self.e if sel(k[0]) and (page is None or k[1] == page)]:
            del self.e[k]

    def count(self):
        return len(self.e)


class MMU:
    def __init__(self, mem, policy='unbounded', broken=()):
        self.mem = mem
        self.broken = frozenset(broken)
        for b in self.broken:
            assert b in RULES, b
        self.atc = Atc(policy, self.broken)
        self.tc = 0
        self.crp = [0, 0]
        self.srp = [0, 0]
        self.tt = [0, 0]
        self.mmusr = 0
        self.cacr = 0
        self.caar = 0
        self.nsearch = 0

    def ok(self, rule):
        assert rule in RULES, rule
        return rule not in self.broken

    # ---- reset ------------------------------------------------------------------------------------------
    def reset(self):
        """The core's rst: E of TC, TT0 and TT1 cleared, CACR cleared, the translation cache emptied."""
        self.tc &= ~TC_E
        self.tt = [t & ~0x8000 for t in self.tt]
        self.cacr = 0
        self.atc.clear()

    # ---- the registers ------------------------------------------------------------------------------------
    def tc_valid(self, v):
        ps, is_ = (v >> 20) & 15, (v >> 16) & 15
        if self.ok('tc_ps_checked') and ps < 8:
            return False
        s = ps + is_
        for i in range(4):
            w = (v >> (12 - 4 * i)) & 15
            if not w and self.ok('tc_sum_stops'):
                break
            s += w
        return s == 32 or not self.ok('tc_sum_32')

    def pmove_to(self, reg, v0, v1=0, fd=False):
        """reg: 'tc', 'crp', 'srp', 'tt0', 'tt1', 'mmusr'. Returns 'cfg' for the configuration exception."""
        exc = None
        if reg == 'tc':
            v = v0 & (TC_KEEP if self.ok('tc_keep') else M32)
            if (v & TC_E or not self.ok('tc_check_needs_e')) and not self.tc_valid(v):
                exc = 'cfg'
                if self.ok('cfg_clears_e'):
                    v &= ~TC_E
            self.tc = v
        elif reg in ('crp', 'srp'):
            val = [v0 & M32, v1 & M32] if self.ok('rp_keeps_all') else [v0 & 0xFFFF0003, v1 & 0xFFFFFFF0]
            if not v0 & 3 and self.ok('rp_dt0_exception'):
                exc = 'cfg'
            if exc is None or self.ok('rp_dt0_loaded'):
                setattr(self, reg, val)
        elif reg in ('tt0', 'tt1'):
            self.tt[int(reg[2])] = v0 & (TT_KEEP if self.ok('tt_keep') else M32)
        elif reg == 'mmusr':
            self.mmusr = v0 & (MMUSR_KEEP if self.ok('mmusr_keep') else 0xFFFF)
        else:
            raise ValueError(reg)
        flush = self.ok('flush_on_pmove')
        if reg == 'mmusr' and self.ok('mmusr_no_flush'):
            flush = False
        if fd and self.ok('fd_no_flush'):
            flush = False
        if flush:
            self.atc.clear()
        return exc

    def pmove_from(self, reg):
        if reg == 'tc':
            return self.tc
        if reg in ('crp', 'srp'):
            return tuple(getattr(self, reg))
        if reg in ('tt0', 'tt1'):
            return self.tt[int(reg[2])]
        return self.mmusr

    def movec_cacr(self, v):
        self.cacr = v & (CACR_KEEP if self.ok('cacr_keep') else M32)
        return self.cacr

    # ---- transparent translation ----------------------------------------------------------------------------
    def tt_match1(self, t, fc, la, write, rmw=False):
        if not t & 0x8000 and self.ok('tt_e'):
            return False
        am = (t >> 16) & 0xFF if self.ok('tt_addr_mask') else 0
        if ((la >> 24) ^ (t >> 24)) & 0xFF & ~am:
            return False
        fm = t & 7 if self.ok('tt_fc_mask') else 0
        if self.ok('tt_fc') and (fc ^ (t >> 4)) & 7 & ~fm:
            return False
        if t & 0x0100:                  # RWM
            return True
        if rmw and self.ok('tt_rmw_needs_rwm'):
            return False
        if not self.ok('tt_rw'):
            return True
        return bool(t & 0x0200) != bool(write)

    def tt_match(self, fc, la, write, rmw=False):
        return self.tt_match1(self.tt[0], fc, la, write, rmw) or self.tt_match1(self.tt[1], fc, la, write, rmw)

    # ---- the search -----------------------------------------------------------------------------------------
    def layout(self):
        tc = self.tc
        ti = []
        for i in range(4):
            w = (tc >> (12 - 4 * i)) & 15
            if not w:
                break
            ti.append(w)
        return (tc >> 20) & 15, (tc >> 16) & 15, ti

    def _refused(self, lu, lim, idx):
        if lu:
            return self.ok('limit_lower') and idx < lim
        return self.ok('limit_upper') and idx > lim

    def _fetch(self, a, long):
        if self.mem.berr(a) or (long and self.mem.berr(a + 4)):
            return None
        return self.mem.rd32(a), (self.mem.rd32(a + 4) if long else 0)

    def _mark(self, a, old, new):
        if new != old:
            if self.mem.berr(a):
                return False
            self.mem.wr32(a, new)
            self.mem.log.append((a, old, new))
        return True

    def search(self, fc, la, write, level=7, upd=True):
        """The table search of section 6.3. level: PTEST's (7: to the end). upd: may it write the tables."""
        self.nsearch += 1
        r = Res()
        tc = self.tc
        ps, is_, ti = self.layout()
        pmask = (1 << ps) - 1
        fcl = bool(tc & TC_FCL) and self.ok('fcl')
        root = self.srp if (tc & TC_SRE and fc & 4 and self.ok('sre')) else self.crp
        dt = root[0] & 3
        lu, lim = root[0] >> 31, (root[0] >> 16) & 0x7FFF
        pos = 32 - is_
        st = 0
        n = 0

        def index(k, p):                # the index of level k when p bits are still above it; and the bits below
            p -= ti[k]
            return (la >> p) & ((1 << ti[k]) - 1), p

        if dt == 0 or (not tc & TC_E and not self.ok('search_e_clear')):
            r.st, r.fail = M_I, True
            r.none = dt == 0
            r.m = self.ok('fail_m_none')
            return r
        if dt == 1:                     # the root is a page: no table
            idx = index(0, pos)[0] if ti else 0
            if (not (tc & TC_FCL) or self.ok('rootpage_limit_fcl')) and self.ok('root_limit') and self._refused(lu, lim, idx):
                r.st, r.fail = M_L | M_I, True
                r.m = self.ok('fail_m_none')
                return r
            r.phys = (la + (root[1] & ~pmask)) & M32
            if self.ok('rootpage_m'):
                r.m = True
                st |= M_M
            r.st = st
            return r

        ta = root[1] & ~15
        long = dt == 3
        if self.ok('ptest_a_fc'):
            r.last = fc & 7             # what the chip leaves when no descriptor is fetched (Q05.1 to Q05.3)
        levels = ([-1] if fcl else []) + list(range(len(ti)))
        wp = sv = False
        k = 0
        while True:
            lvl = levels[k]
            lastlvl = k == len(levels) - 1
            if lvl < 0:
                idx = fc & 7
            else:
                idx, pos = index(lvl, pos)
            if k == 0 and lvl >= 0 and self.ok('root_limit') and self._refused(lu, lim, idx):
                st |= M_L | M_I
                r.fail = True
                break
            if k == 0 and lvl < 0 and not self.ok('fcl_no_root_limit') and ti and self._refused(lu, lim, index(0, pos)[0]):
                st |= M_L | M_I
                r.fail = True
                break
            ea = (ta + idx * (8 if long else 4)) & M32
            d = self._fetch(ea, long)
            if d is None:
                st |= M_B | M_I
                r.fail = True
                break
            d0, d1 = d
            n += 1
            r.last = ea
            r.ld0 = d0
            t = d0 & 3
            if t == 0:
                st |= M_I
                r.fail = True
                break
            if t >= 2 and lastlvl:      # an indirect descriptor: one more fetch
                if n >= level and self.ok('ptest_level'):
                    break
                if upd and not sv and not self.ok('indirect_unwritten'):
                    self._mark(ea, d0, d0 | 8)
                ea = (d1 if long else d0) & ~3
                long = (t == 3) if self.ok('indirect_format') else long
                d = self._fetch(ea, long)
                if d is None:
                    st |= M_B | M_I
                    r.fail = True
                    break
                d0, d1 = d
                n += 1 if self.ok('n_fetches') else 0
                r.last = ea
                r.ld0 = d0
                t = d0 & 3
                if t != 1 and self.ok('indirect_one'):
                    st |= M_I
                    r.fail = True
                    break
            if d0 & 4 and (t == 1 or self.ok('wp_tables')):
                wp = True
            s_here = long and bool(d0 & 0x100) and not fc & 4 and self.ok('s_long')
            if s_here:
                sv = True
                if not self.ok('s_runs_to_end'):
                    st |= M_S | M_I
                    r.fail = True
                    break
            if t == 1:                  # a page descriptor ends the search
                if not lastlvl and long and self.ok('et_limit'):
                    nx = index(levels[k + 1], pos)[0]
                    if self._refused(d0 >> 31, (d0 >> 16) & 0x7FFF, nx):
                        st |= M_L | M_I
                        r.fail = True
                        break
                base = (d1 if long else d0) & ~pmask
                low = la & ((1 << pos) - 1)
                r.phys = (base + low) & M32 if self.ok('et_add') else (base | low)
                r.ci = bool(d0 & 0x40)
                if sv and self.ok('s_no_write'):
                    pass
                elif upd:
                    nd = d0
                    if self.ok('u_written'):
                        nd |= 8
                    if self.ok('m_written') and (write or not self.ok('read_no_m')) and not (wp and self.ok('wp_no_m')):
                        nd |= 0x10
                    if not self._mark(ea, d0, nd):
                        st |= M_B | M_I
                        r.fail = True
                        break
                    d0 = nd
                if d0 & 0x10:
                    st |= M_M
                    r.m = True
                break
            # a table descriptor
            refused = long and self._refused(d0 >> 31, (d0 >> 16) & 0x7FFF, index(levels[k + 1], pos)[0])
            if refused and self.ok('limit_before_u'):
                st |= M_L | M_I
                r.fail = True
                break
            if sv and self.ok('s_no_write'):
                pass
            elif upd and self.ok('u_written'):
                if not self._mark(ea, d0, d0 | 8):
                    st |= M_B | M_I
                    r.fail = True
                    break
            if refused:
                st |= M_L | M_I
                r.fail = True
                break
            if n >= level and self.ok('ptest_level'):
                break
            ta = (d1 if long else d0) & ~15
            long = t == 3
            k += 1
        if sv:
            st |= M_S
            r.fail = True
        if wp:
            st |= M_W
        r.wp = wp
        if r.fail:                      # M of the entry of a failed search (section 6.3; S043, S046b, Q06.3)
            if r.ld0 is None:
                r.m = self.ok('fail_m_none')
            else:
                r.m = bool(r.ld0 & 0x10) and self.ok('fail_m_bit4')
        r.st = st | min(n, 7)
        return r

    # ---- the translation cache ------------------------------------------------------------------------------
    def key(self, fc, la):
        ps, is_, _ = self.layout()
        if not self.ok('key_all_bits'):
            la &= (1 << (32 - is_)) - 1
        page = la >> ps if self.ok('key_page') else la >> min(ps + 4, 31)
        return (fc & 7 if self.ok('key_fc') else 0, page)

    def _enter(self, fc, la, r):
        ps = self.layout()[0]
        self.atc.put(Entry(self.key(fc, la), r, ps))

    def pload(self, rd, fc, la):
        if self.ok('pload_replaces'):
            self.atc.remove(self.key(fc, la))
        elif self.atc.get(self.key(fc, la)) is not None:
            return
        r = self.search(fc, la, not rd, 7, True)
        if self.ok('pload_entry'):
            self._enter(fc, la, r)
        if not self.ok('pload_mmusr'):
            self.mmusr = r.st & MMUSR_KEEP

    def pflusha(self):
        self.atc.clear()

    def _sel(self, fc, mask):
        if self.ok('pflush_mask_ones'):
            return lambda f: not (f ^ fc) & mask & 7
        return lambda f: not (f ^ fc) & ~mask & 7

    def pflush_fc(self, fc, mask):
        self.atc.flush(self._sel(fc, mask))

    def pflush_ea(self, fc, mask, la):
        if self.ok('pflush_ea_page'):
            sel = self._sel(fc, mask) if self.ok('pflush_ea_sel') else (lambda f: True)
            self.atc.flush(sel, self.key(fc, la)[1], self.key(fc, la)[0])
        else:
            self.atc.flush(self._sel(fc, mask))

    def ptest(self, rd, fc, la, level):
        """Sets MMUSR. Returns the value for PTEST's address register; None: the register is not written."""
        if level == 0:
            st = 0
            if self.tt_match(fc, la, not rd) and self.ok('pt0_t'):
                st |= M_T
            e = self.atc.get(self.key(fc, la))
            if e is None:
                st |= M_I if self.ok('pt0_i') else 0
            elif e.b:
                st |= M_B | M_I | (M_M if e.m and self.ok('pt0_m_with_b') else 0)
            elif self.ok('pt0_wm'):
                st |= (M_W if e.wp else 0) | (M_M if e.m else 0)
            self.mmusr = st
            return 0
        r = self.search(fc, la, not rd, level, not self.ok('ptest_no_write'))
        if not self.ok('ptest_no_entry'):
            self._enter(fc, la, r)
        if r.none and self.ok('dt0_ptest_zero'):
            self.mmusr = 0
            return None
        self.mmusr = r.st & MMUSR_KEEP
        return r.last

    # ---- accesses -------------------------------------------------------------------------------------------
    def translate(self, fc, la, write, rmw=False):
        """One page's part of an access. Returns the physical address, or None for a bus error."""
        fc &= 7
        la &= M32
        if fc == 7 and self.ok('fc7_untranslated'):
            return la
        if self.tt_match(fc, la, write, rmw):
            return la
        if not self.tc & TC_E and self.ok('e_clear_identity'):
            return la
        w = bool(write) or (rmw and self.ok('rmw_as_write'))
        ps = self.layout()[0]
        key = self.key(fc, la)
        for _ in range(3):
            e = self.atc.get(key)
            if e is None:
                self._enter(fc, la, self.search(fc, la, w, 7, True))
                continue
            if e.b:
                if self.ok('b_stays'):
                    return None
                self.atc.remove(key)
                continue
            if w and e.wp:
                if not self.ok('wp_faults_write'):
                    return (e.ppage << ps) | (la & ((1 << ps) - 1))
                if self.ok('wp_stays'):
                    return None
                self.atc.remove(key)
                continue
            if w and not e.m and self.ok('m_second_search'):
                self._enter(fc, la, self.search(fc, la, True, 7, True))
                continue
            return ((e.ppage << ps) | (la & ((1 << ps) - 1))) & M32
        return None

    def access(self, fc, la, size, write, value=0, rmw=False):
        """An access of 1, 2 or 4 bytes. Returns (value, None), or (partial value, fault) where fault is a dict:
        fa (the fault address), left (bytes not done), done (bytes done)."""
        ps = self.layout()[0]
        got = 0
        phys_page = None
        if not self.ok('cross_first_done'):     # (broken: both pages are checked before anything is done)
            for i in range(size):
                a = (la + i) & M32
                if (i == 0 or not a & ((1 << ps) - 1)) and self.translate(fc, a, write, rmw) is None:
                    return 0, {'fa': a if self.ok('cross_fault_addr') else la, 'left': size - i, 'done': 0}
        for i in range(size):
            a = (la + i) & M32
            if phys_page is None or not a & ((1 << ps) - 1):
                p = self.translate(fc, a, write, rmw)
                if p is not None and self.mem.berr(p):
                    p = None
                if p is None:
                    fa = a if self.ok('cross_fault_addr') else la
                    return got, {'fa': fa, 'left': size - i, 'done': i}
                phys_page = p - (a & ((1 << ps) - 1))
            p = phys_page + (a & ((1 << ps) - 1))
            if write:
                self.mem.wr8(p, value >> (8 * (size - 1 - i)))
            else:
                got = (got << 8) | self.mem.rd8(p)
        return got, None

    # ---- a bus error frame's defined fields (section 9) -----------------------------------------------------
    def frame(self, kind, fc, size_left, nwords=1, traced=False, chip=False):
        """kind: 'read', 'write' (not the instruction's last access), 'last_write', 'rmw_read', 'rmw_write'.
        Returns (format and vector word, PC offset from the instruction in bytes, special status word with the
        undefined bits clear). chip=True gives the chip's choice where this design differs (D-4, D-5)."""
        rm = kind.startswith('rmw') and self.ok('frame_rm')
        rw = kind in ('read', 'rmw_read')
        code = {1: 1, 2: 2, 3: 3, 4: 0}[size_left] if self.ok('frame_size') else 0
        ssw = 0x0100 | (0x80 if rm else 0) | (0x40 if rw else 0) | code << 4 | (fc & 7)
        if kind == 'last_write' and self.ok('frame_last_write_a'):
            if traced:
                return (0xB008, 0, ssw) if chip else (0xB008, 2 * nwords, ssw)
            return 0xA008, 2 * nwords, ssw
        return 0xB008, 0, ssw

    # ---- line F with coprocessor number 0, and what a 68030 does not have (sections 3 and 4.1) --------------
    def decode_f(self, w0, w1, supervisor):
        """Returns the vector number an instruction word takes (4, 8, 11), or None: it is executed."""
        if w0 >> 12 != 15:
            if w0 & 0xFFC0 == 0x06C0:   # CALLM, RTM
                return 4
            return None
        cp = (w0 >> 9) & 7
        typ = (w0 >> 6) & 7
        mode, reg = (w0 >> 3) & 7, w0 & 7
        if typ == 4:                    # the save form: control alterable modes and -(An)
            sr_ea = mode in (2, 4, 5, 6) or (mode == 7 and reg in (0, 1))
        else:                           # the restore form: control modes and (An)+
            sr_ea = mode in (2, 3, 5, 6) or (mode == 7 and reg in (0, 1, 2, 3))
        if not self.ok('f_sr_ea'):
            sr_ea = True
        if typ in (4, 5):               # save and restore, any coprocessor number: privileged if the mode is valid
            return 8 if (not supervisor and sr_ea and self.ok('f_user_priv')) else 11
        if cp != 0:                     # no coprocessor of that number (the FPU is not this model's)
            return 11
        if typ in (1, 2, 3):
            if not self.ok('f_cond_linef') and not supervisor:
                return 8
            return 11
        if typ in (6, 7):
            return 11
        if not supervisor:
            return 8 if self.ok('f_user_priv') else 11
        if typ != 0:
            return 11
        return None if self.valid_mmu(w0, w1) else 11

    def valid_mmu(self, w0, w1):
        """Is (w0, w1) one of the 68030's four MMU instructions in a valid form?"""
        strict = self.ok('f_strict')
        mode, reg = (w0 >> 3) & 7, w0 & 7
        ea_ok = mode in (2, 5, 6) or (mode == 7 and reg in (0, 1))
        if not self.ok('f_ea_control'):
            ea_ok = True

        def fcf(f):                     # the function code field
            return f & 0x10 or (f & 0x18) == 0x08 or f in (0, 1)

        top = w1 >> 13
        if top in (0, 2):               # PMOVE TT; PMOVE TC, SRP, CRP
            ppp, rw, fd = (w1 >> 10) & 7, (w1 >> 9) & 1, (w1 >> 8) & 1
            if w1 & 0xFF and strict:
                return False
            if ppp not in ((2, 3) if top == 0 else (0, 2, 3)) and strict:
                return False
            if rw and fd and self.ok('f_fd_to_mem'):
                return False
            return ea_ok
        if top == 3:                    # PMOVE MMUSR
            if (w1 & 0x1DFF and strict) or (w1 & 0x0100 and self.ok('f_fd_to_mem')):
                return False
            return ea_ok
        if top == 1:                    # PLOAD, PFLUSH
            mode3 = (w1 >> 10) & 7
            if mode3 == 0:              # PLOAD
                if w1 & 0x01E0 and strict:
                    return False
                return bool(fcf(w1 & 0x1F)) and ea_ok
            if w1 & 0x0300 and strict:
                return False
            if mode3 == 1:
                return not (w1 & 0xFF and strict)
            if mode3 == 4:
                return bool(fcf(w1 & 0x1F))
            if mode3 == 6:
                return bool(fcf(w1 & 0x1F)) and ea_ok
            return not strict
        if top == 4:                    # PTEST
            level, a, rrr = (w1 >> 10) & 7, (w1 >> 8) & 1, (w1 >> 5) & 7
            if strict and ((level == 0 and a) or (not a and rrr)):
                return False
            return bool(fcf(w1 & 0x1F)) and ea_ok
        return not strict
