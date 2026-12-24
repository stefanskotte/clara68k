#!/usr/bin/env python3
"""How many values an instruction's flow reads before its last access, counted from the micro-code source.

docs/MMU_SPEC.md section 10.4: the 68030's bus fault frame carries a record of the instruction's data
accesses, with room for the values of six reads.  An instruction that is no register list must therefore
never begin an access with more than six reads behind it.  The core stops a simulation that does (the
check at the end of the record's block in rtl/cr68020.v); this script shows it for every flow, taken or
not, from tools/ucode/ucode.py as it is when the script runs.

What it does
  * imports ucode.py and calls build() for each set of ROMs (nothing is written: only ucode.py's own
    main program writes rtl/gen);
  * decodes the entry ROM and the flow ROM's images as build() returns them (the bits the core reads), and
    walks every flow from every one of the 1024 entry rows as a graph of micro-words;
  * for each row works out T, the most reads on any path, and B, the most reads that are done when a
    later access of the same path begins (the number the record must hold);
  * fails (exit status 1) when B is more than the limit in a set that has the record (the 68030's), when a
    cycle of the graph holds a read and is neither behind a register list's mark nor declared below with
    a bound, when a list's mark can be reached behind more accesses than its two-bit base holds, when an
    instruction's flow goes to an exception's first word without a word that begins an exception, or
    when the walk reaches a word the source does not define.

The model of the sequencer (what the core does with a micro-word) is stated in MODEL below, with the
places in rtl/cr68020.v it was taken from.  It always takes the larger set where the choice depends on
the opcode, the addressing mode or a condition, so the numbers are upper bounds.

Usage
  python3 tools/ucode/reads.py                    the four sets; fails for the 68030's sets only
  python3 tools/ucode/reads.py --set 030 --set 030_fpu
  python3 tools/ucode/reads.py --out build/ureads writes the full table of each set there
  python3 tools/ucode/reads.py --inject mprl0:4   (a test) four more reads in front of the word `mprl0`
  python3 tools/ucode/reads.py --inject mprl0:loop  (a test) a read that repeats, with no bound
  sh tools/ucode/reads_check.sh                   the check, and the tests that it can fail

Exit status: 0 nothing exceeds the record; 1 something does (each named); 2 the options could not be used.
"""
import argparse
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
sys.dont_write_bytecode = True      # (no __pycache__ beside the source: this script only reads)
import ucode                        # noqa: E402  (the source as it is now)

MODEL = """\
The model, and where it comes from (rtl/cr68020.v unless another file is named):
  1. A word's successor is its `next` ORed with a term its `disp` code selects (function dispt): EAS 16
     ways, EA4 4, EWB 8, EWI 16, OPX 8, IR50 64; XB returns to the address the routine was called for.
     A condition other than NEVER chooses between the address and its neighbour (bit 0).  `last` ends the
     instruction.  All ways are walked, whatever the opcode, the extension word or the condition.  One
     thing is kept apart: the first word's own EAS or EA4 term is the code of the operand's addressing
     mode, the same code that says whether a built-in step or the routine runs at all (codes 2 to 10 are
     the memory modes, 6 and 10 the indexed ones), so a start with a memory operand goes on only where
     that code leads; and a first word's condition that asks for that code alone (EAREG, EAIMM, EACPLX,
     EAMEM) is answered with it.
  2. A row's first word is the entry ROM's word, or a built-in step in its place that keeps the ROM
     word's next, disp and cond (w1a, w1k).  A built-in step reads once at most, and only in a row whose
     operand kind is RD or RMW (aw, aw2; CMPM's built-in read is in the EOR rows, kind RMW).  Both are
     walked: the ROM's word with every mode code, the built-in one for the memory modes, with one read
     when the kind is RD or RMW.
  3. The address routine: rows with the `ear` bit enter the table at UA_EAR (+16 for RD and RMW, +32 for
     WR) with any of 16 mode codes; a full-format extension word enters the tree at UA_FTR (RD, RMW) or
     UA_FTN with any of 8 codes (eaddr).  Its XB word returns to the row's continuation, to a word of
     the block at UA_FPX in the row of the FPU's general instructions, to the block at UA_MMX in the
     MMU's row (xbase).  The core also sends FPU rows to UA_FPD, UA_FPW and UA_FPA and the MMU row to
     UA_MMX + 6: they are walked as further starts.
  4. Line F rows with the FPU, and the MMU's row in the 68030, run in the second bank (fp_bank; `upper`
     in ucode.py's build).
  5. The count ends where the core stops counting or stops checking:
       a word with VECK or VECTRAP begins an exception (exf: an exception's flow has no record);
       a word with BF and a read begins the loading of a bus fault frame by RTE (bfm), and a word with
         BF, no access and an odd k has taken that frame's status word (rte_v): no counts from there;
       a word with BF, no access and k = 40 is a register list's mark (bf_lst, lmode): from there each
         register's reads are taken out of the counts again (mmn), and the check does not apply.
     The word itself is still counted.
  6. One read word is one value (vwq: one acceptance of a read by the data port).
"""

BUS, SP, DISP, COND = (ucode.CODES[n] for n in ('bus', 'sp', 'disp', 'cond'))
WAYS = {DISP['NONE']: 1, DISP['EAS']: 16, DISP['EA4']: 4, DISP['EWB']: 8, DISP['EWI']: 16, DISP['OPX']: 8,
        DISP['IR50']: 64}
NEG = float('-inf')
EXC_ENTRIES = (ucode.RESET_ENTRY, ucode.EXC_ENTRY, ucode.INT_ENTRY, ucode.TRACE_ENTRY, ucode.BERR_ENTRY)
LIST_K = 40                     # the k of a list's mark (bf_lst in the core)
LIST_BASE_MAX = 3               # the mark keeps the access count in two bits (lb)

# Cycles of the graph that hold a read and are no register list.  Each is named by the edge that closes it
# (from a word back to an earlier one), with the most times that edge can be taken in one instruction and
# what makes it so.  The script checks that the edge is still there and, where a condition is named, that
# the word still is a read under that condition.
#   proved: the bound follows from the design (the reason says from what);
#   assumed: nothing in the micro-code or the core bounds it; the number is what the processor itself
#            produces, and the script says so in every run.
BOUNDED = [
    # (bank, from, to, times, condition or None, 'proved' or 'assumed', reason)
    (1, 'fp_rn', 'fp_rn', 2, 'RSTBUSY', 'proved',
     'an FPU operand from memory is at most twelve bytes (extended or packed), three long words; the word '
     'repeats while the FPU says the operand has more (RSTBUSY), so it runs three times at most'),
    (0, 'rte_t3', 'rte0', 1, None, 'assumed',
     'RTE of a throwaway frame (format 1) loads its SR and reads the next frame: two reads for each '
     'throwaway frame, and only the stack\'s contents say how many follow each other.  The processor '
     'itself makes one, under an interrupt taken in the master state'),
]


class Bad(Exception):
    pass


def field(w, name):
    lo, wd = ucode.FPOS[name]
    return (w >> lo) & ((1 << wd) - 1)


class Word:
    __slots__ = ('bus', 'sp', 'last', 'next', 'disp', 'cond', 'k')

    def __init__(self, w=None):
        if w is not None:
            for n in self.__slots__:
                setattr(self, n, field(w, n))

    @property
    def read(self):
        return self.bus in (BUS['READ'], BUS['RMWRD'])

    @property
    def access(self):
        return self.bus != BUS['NONE']


class Set:
    """One set of ROMs, decoded."""

    def __init__(self, fpu, m030):
        self.fpu, self.m030 = fpu, m030
        self.name = ('030' if m030 else '020') + ('_fpu' if fpu else '')
        F, erom, P = ucode.build(fpu, m030)
        img = F.image()
        self.banks = 2 if len(img) > 1024 else 1
        assert len(img) == 1024 * self.banks and len(erom) == 1024 and len(P) == 1024
        self.words = [[Word(w) for w in img[b * 1024:(b + 1) * 1024]] for b in range(self.banks)]
        self.erom = [Word(w) for w in erom]
        self.ear = [field(w, 'ear') for w in erom]
        self.kind = [p[0] for p in P]
        # the names of the addresses, and which addresses the source defines
        self.names = [dict() for _ in range(self.banks)]
        for n, a in sorted(F.addr.items(), key=lambda x: ('~' in x[0], x[0])):
            self.names[0].setdefault(a, n)
        if self.banks == 2:
            G = F.upper
            for n, a in sorted(G.addr.items(), key=lambda x: ('~' in x[0], x[0])):
                self.names[1].setdefault(a, n)
            for a in G.raw:                         # copies of the first bank's words, at the same addresses
                self.names[1].setdefault(a, self.names[0].get(a, '?') + "'")
        self.label = [{n: a for a, n in d.items()} for d in self.names]
        self.takes = {}         # (an option) other bounds than BOUNDED's

    def bank_of(self, r):
        # (`upper` in ucode.py's build; fp_bank, fp_line and pm_line in the core)
        if self.banks == 2 and ((self.fpu and r >> 3 == 0xF200 >> 9) or (self.m030 and r == 0xF000 >> 6)):
            return 1
        return 0

    def nm(self, b, a):
        return self.names[b].get(a, '@%d' % a) + ('' if b == 0 or self.names[b].get(a, '').endswith("'") else '^')

    # ---- a test: more reads in front of a word
    def inject(self, spec):
        lab, _, n = spec.rpartition(':')
        b = 0
        if lab.startswith('u:'):
            b, lab = 1, lab[2:]
        if lab not in self.label[b]:
            return False
        at = self.label[b][lab]
        free = [a for a in range(1023, 143, -1) if a not in self.names[b]]
        loop = (n == 'loop')
        cnt = 1 if loop else int(n)
        assert len(free) > cnt + 1
        old = self.words[b][at]
        moved = free.pop()
        self.words[b][moved] = old
        self.names[b][moved] = lab + '(moved)'
        chain = [at] + [free.pop() for _ in range(cnt - 1)]
        for i, a in enumerate(chain):
            w = Word()
            for f in Word.__slots__:
                setattr(w, f, 0)
            w.bus = BUS['READ']
            w.next = chain[i + 1] if i + 1 < cnt else moved
            self.words[b][a] = w
            self.names[b][a] = '%s(injected read %d)' % (lab, i + 1)
        if loop:
            # the read repeats while a condition holds: a pair at an even address, (go on, again)
            pair = next(a for a in free if a % 2 == 0 and a + 1 in free)
            w = self.words[b][at]
            w.next, w.cond = pair, COND['Z']
            j = Word()
            for f in Word.__slots__:
                setattr(j, f, 0)
            j.next = moved
            self.words[b][pair] = j
            self.names[b][pair] = lab + '(injected: go on)'
            j2 = Word()
            for f in Word.__slots__:
                setattr(j2, f, 0)
            j2.next = at
            self.words[b][pair + 1] = j2
            self.names[b][pair + 1] = lab + '(injected: again)'
        return True


class Walk:
    """The flows of one bank with one set of return addresses: values per micro-word."""

    def __init__(self, S, bank, ret):
        self.S, self.b, self.ret = S, bank, tuple(sorted(ret))
        self.val = {}           # node -> (B, T, M, viaB, viaT, listflag)
        self.loops = []         # cycles with reads that were cut (sets without the record)
        self.back = {}          # (from address, to address) -> times the edge may be taken
        for bb, frm, to, times, cond, how, why in BOUNDED:
            if bb == bank and frm in S.label[bank] and to in S.label[bank]:
                fa, ta = S.label[bank][frm], S.label[bank][to]
                w = S.words[bank][fa]
                if ta not in self.raw_succ(fa, True) or (cond and not (w.read and w.cond == COND[cond])):
                    raise Bad('%s: the edge `%s` to `%s` is declared as a bounded repeat%s and the source no '
                              'longer has it in that shape' % (S.name, frm, to, ' (a read under %s)' % cond if cond else ''))
                self.back[(fa, ta)] = S.takes.get((bb, frm, to), times)

    def cut(self, w):
        """Why the count ends behind this word, or None."""
        if w.last:
            return 'last'
        if w.sp in (SP['VECK'], SP['VECTRAP']):
            return 'exception'
        if self.S.m030 and w.sp == SP['BF']:
            if w.bus == BUS['READ']:
                return 'rte'
            if w.bus == BUS['NONE'] and (w.k & 1):
                return 'rte'
            if w.bus == BUS['NONE'] and w.k == LIST_K:
                return 'list'
        return None

    def raw_succ(self, a, quiet=False):
        w = self.S.words[self.b][a]
        if w.disp == DISP['XB']:
            base = list(self.ret)
            if not base and not quiet:
                raise Bad('%s: `%s` returns from the address routine in a flow that has no return address'
                          % (self.S.name, self.S.nm(self.b, a)))
        else:
            base = [w.next | i for i in range(WAYS[w.disp])]
        if w.cond != COND['NEVER']:
            base = base + [t ^ 1 for t in base]
        return sorted(set(base))

    def succ(self, node):
        a, i = node
        w = self.S.words[self.b][a]
        if self.cut(w):
            return []
        out = []
        for t in self.raw_succ(a):
            if (a, t) in self.back:
                if i < self.back[(a, t)]:
                    out.append((t, i + 1))
            else:
                out.append((t, i))
        return out

    def check_defined(self, node, frm):
        a = node[0]
        if a not in self.S.names[self.b]:
            raise Bad('%s: the walk reaches address %d of bank %d from `%s`, which the source does not define'
                      % (self.S.name, a, self.b, frm))
        if a in EXC_ENTRIES:
            raise Bad('%s: `%s` goes to the first word of an exception\'s flow (address %d) without a word that '
                      'begins an exception (VECK, VECTRAP): its reads would be counted as the instruction\'s'
                      % (self.S.name, frm, a))

    def solve(self, start):
        """Tarjan's components from `start`, values in reverse topological order."""
        if start in self.val:
            return
        S = self.S
        index, low, onst, stack, cnt = {}, {}, set(), [], [0]
        self.check_defined(start, 'an entry')
        work = [(start, iter(self.succ(start)))]
        index[start] = low[start] = cnt[0]
        cnt[0] += 1
        stack.append(start)
        onst.add(start)
        while work:
            n, it = work[-1]
            adv = False
            for s in it:
                if s in self.val:
                    continue
                if s not in index:
                    self.check_defined(s, S.nm(self.b, n[0]))
                    index[s] = low[s] = cnt[0]
                    cnt[0] += 1
                    stack.append(s)
                    onst.add(s)
                    work.append((s, iter(self.succ(s))))
                    adv = True
                    break
                if s in onst:
                    low[n] = min(low[n], index[s])
            if adv:
                continue
            work.pop()
            if work:
                p = work[-1][0]
                low[p] = min(low[p], low[n])
            if low[n] == index[n]:
                comp = []
                while True:
                    x = stack.pop()
                    onst.discard(x)
                    comp.append(x)
                    if x == n:
                        break
                self.component(comp)

    def component(self, comp):
        S, b = self.S, self.b
        cs = set(comp)
        words = {n: S.words[b][n[0]] for n in comp}
        cyc = len(comp) > 1 or comp[0] in self.succ(comp[0])
        reads = [n for n in comp if words[n].read]
        outs = [s for n in comp for s in self.succ(n) if s not in cs]
        if cyc and reads:
            names = ', '.join(sorted(S.nm(b, n[0]) for n in comp))
            if S.m030:
                raise Bad('%s: a cycle of the micro-code holds a read and is neither behind a register '
                          "list's mark (BF, k = %d) nor declared with a bound: %s" % (S.name, LIST_K, names))
            # a set without the record: say so and go on behind the cycle
            self.loops.append(names)
            for n in comp:
                self.val[n] = (NEG, 0, NEG, None, None, 'loop')
            return
        acc = any(words[n].access for n in comp)
        if cyc:
            # no read inside: every word of the cycle has the values of what lies behind it
            B = max([self.val[s][0] for s in outs] + ([0] if acc else [NEG]))
            T = max([self.val[s][1] for s in outs] + [0])
            M = max([self.val[s][2] for s in outs] + [NEG])
            if acc and M > NEG:
                M = float('inf')            # accesses without a bound in front of a list's mark
            vb = max(outs, key=lambda s: self.val[s][0], default=None)
            vt = max(outs, key=lambda s: self.val[s][1], default=None)
            fl = 'list' if any(self.val[s][5] == 'list' for s in outs) else \
                 'loop' if any(self.val[s][5] == 'loop' for s in outs) else ''
            for n in comp:
                self.val[n] = (B, T, M, vb if B > 0 else None, vt, fl)
            return
        n = comp[0]
        w = words[n]
        r, a = int(w.read), int(w.access)
        B, vb = (0, None) if a else (NEG, None)
        T, vt = r, None
        M = NEG
        fl = ''
        why = self.cut(w)
        if why == 'list':
            M, fl = 0, 'list'
        for s in outs:
            sb, st, sm, _, _, sf = self.val[s]
            if sb > NEG and r + sb > B or (sb > NEG and r + sb == B and vb is None and sb > 0):
                B, vb = r + sb, s
            if r + st > T:
                T, vt = r + st, s
            if sm > NEG:
                M = max(M, a + sm)
            if sf == 'list' or (sf == 'loop' and fl != 'list'):
                fl = sf
        if vt is None and outs:
            vt = outs[0] if T == r and r == 0 else vt
        self.val[n] = (B, T, M, vb, vt, fl)

    def best(self, starts):
        """(B, T, M, viaB, viaT, flag) over a set of starting addresses."""
        res = (NEG, 0, NEG, None, None, '')
        for a in starts:
            n = (a, 0)
            self.solve(n)
            v = self.val[n]
            fl = 'list' if 'list' in (res[5], v[5]) else 'loop' if 'loop' in (res[5], v[5]) else ''
            res = (max(res[0], v[0]), max(res[1], v[1]), max(res[2], v[2]),
                   n if v[0] > res[0] or res[3] is None and v[0] > NEG else res[3],
                   n if v[1] > res[1] or res[4] is None else res[4], fl)
        return res

    def path(self, node, which):
        """The words with an access on the path that gives B (which = 3) or T (which = 4)."""
        out, seen = [], set()
        while node is not None and node not in seen:
            seen.add(node)
            w = self.S.words[self.b][node[0]]
            if w.access:
                out.append(('R:' if w.read else 'W:') + self.S.nm(self.b, node[0]))
            c = self.cut(w)
            if c in ('exception', 'rte', 'list'):
                out.append('[%s]' % c)
            node = self.val[node][which]
        return out


# the conditions that only ask for the addressing mode code (cnd_s in the core)
MC_COND = {COND['EAREG']: lambda m: m <= 1, COND['EAIMM']: lambda m: m == 11,
           COND['EACPLX']: lambda m: m in (6, 10), COND['EAMEM']: lambda m: 2 <= m <= 10}


def ea4(mc):
    return 0 if mc == 0 else 1 if mc == 1 else 3 if mc in (6, 10) else 2        # (dispt in the core)


def rows(S):
    """One line of results per entry row."""
    walks, res = {}, []
    for r in range(1024):
        e, kind, b = S.erom[r], S.kind[r], S.bank_of(r)

        def cont(mcs):
            # where the first word goes on, for these addressing mode codes (a first word has no EWB, EWI
            # or XB: ucode.py asserts it)
            base = set()
            for m in mcs:
                if e.disp == DISP['EAS']:
                    ts = {e.next | m}
                elif e.disp == DISP['EA4']:
                    ts = {e.next | ea4(m)}
                else:
                    ts = {e.next | i for i in range(WAYS[e.disp])}
                if e.cond in MC_COND:                           # a pair is (false, true): bit 0 is the condition
                    ts = {t ^ int(MC_COND[e.cond](m)) for t in ts}
                elif e.cond != COND['NEVER']:
                    ts |= {t ^ 1 for t in ts}
                base |= ts
            return sorted(base)
        special, extra = None, []
        if b == 1 and S.fpu and r >> 3 == 0xF200 >> 9:
            if r == 0xF200 >> 6:
                special = list(range(ucode.FPX_ENTRY, ucode.FPX_ENTRY + 8))
            extra = [ucode.FPD_ENTRY, ucode.FPW_ENTRY, ucode.FPA_ENTRY] + list(range(ucode.FPX_ENTRY, ucode.FPX_ENTRY + 8))
        if b == 1 and S.m030 and r == 0xF000 >> 6:
            special = list(range(ucode.MMX_ENTRY, ucode.MMX_ENTRY + 8))
            extra = [ucode.MMX_ENTRY + 6]
        ALL, MEM, IDX = range(16), range(2, 11), (6, 10)
        rd = int(kind in ('RD', 'RMW'))
        variants = []                                           # (what, reads, access, starts, returns)
        own_cut = Walk(S, b, []).cut(e)
        variants.append(("the row's word", int(e.read), int(e.access), [] if own_cut else cont(ALL) + extra,
                         special or cont(ALL)))
        if kind != 'NONE' and not S.ear[r]:
            for m in MEM:
                variants.append(('a built-in step', rd, rd, cont([m]), special or cont([m])))
        if kind != 'NONE':
            ft = ucode.FTR_BASE if rd else ucode.FTN_BASE
            for m in IDX:
                variants.append(('the full-format tree', 0, 0, list(range(ft, ft + 8)), special or cont([m])))
        if S.ear[r]:
            tab = ucode.EAR_BASE + (16 if rd else 32 if kind == 'WR' else 0)
            for m in ALL:
                variants.append(('the address routine', int(e.read), int(e.access), [tab + m], special or cont([m])))
        bestB = bestT = None
        M, flag = NEG, 'list' if own_cut == 'list' else ''
        for what, p, a, starts, ret in variants:
            W = walks.get((b, tuple(ret)))
            if W is None:
                W = walks[(b, tuple(ret))] = Walk(S, b, ret)
            vB, vT, vM, nb, nt, fl = W.best(starts)
            Bv = p + vB if vB > NEG else (p - 1 if p else 0 if a else NEG)
            Tv = p + vT
            pre = ['R:(%s)' % what] if p else ['W:(%s)' % what] if a else []
            if bestB is None or Bv > bestB[0]:
                bestB = (Bv, pre + (W.path(nb, 3) if vB > NEG and nb is not None else []), what)
            if bestT is None or Tv > bestT[0]:
                bestT = (Tv, pre + (W.path(nt, 4) if nt is not None else []), what)
            if vM > NEG:
                M = max(M, a + vM)
            if fl == 'list' or (fl == 'loop' and flag != 'list'):
                flag = fl
        first = S.nm(b, e.next)
        res.append(dict(r=r, bank=b, kind=kind, ear=S.ear[r], first=first, B=bestB[0], T=bestT[0],
                        pathB=bestB[1], pathT=bestT[1], M=M, flag=flag))
    loops = sorted(set(l for W in walks.values() for l in W.loops))
    return res, loops


def num(v):
    return '-' if v == NEG else 'inf' if v == float('inf') else str(int(v))


def report(S, res, loops, limit, outdir, verbose):
    hasrec = S.m030
    lines = ['# set %s: reads of every entry row, from tools/ucode/ucode.py' % S.name,
             '# row, opcodes, bank, operand kind, routine, first flow word, B (reads done when a later access begins),',
             '# T (reads in all), list (the flow passes a register list\'s mark; its B and T are those in front of the mark',
             '# and beside it), the path that gives B']
    for d in res:
        lines.append('%03x $%04X-$%04X %d %-4s %s %-14s B=%s T=%s %-4s %s' % (
            d['r'], d['r'] << 6, (d['r'] << 6) | 63, d['bank'], d['kind'], 'ear' if d['ear'] else '-  ', d['first'],
            num(d['B']), num(d['T']), d['flag'] or '-', ' '.join(d['pathB'])))
    if outdir:
        os.makedirs(outdir, exist_ok=True)
        with open(os.path.join(outdir, 'reads_%s.txt' % S.name), 'w') as f:
            f.write('\n'.join(lines) + '\n')
    print('== set %s%s' % (S.name, '' if hasrec else '  (no record in this set: reported, not checked)'))
    hist = {}
    for d in res:
        hist[d['B']] = hist.get(d['B'], 0) + 1
    print('   rows by B: ' + ', '.join('%s: %d' % (num(k), hist[k]) for k in sorted(hist)))
    # the rows with the largest numbers, one line per distinct flow
    groups = {}
    for d in res:
        groups.setdefault((d['B'], d['T'], d['first'], tuple(d['pathB'])), []).append(d['r'])
    top = sorted(groups.items(), key=lambda g: (-g[0][0], -g[0][1], g[1][0]))
    shown = 0
    for (B, T, first, path), rr in top:
        if B < (0 if verbose else 2) or (shown >= 14 and not verbose):
            break
        shown += 1
        rtxt = ' '.join('$%04X' % (x << 6) for x in rr[:6]) + (' ... (%d rows)' % len(rr) if len(rr) > 6 else '')
        print('   B=%s T=%s  %-12s rows %s\n        %s' % (num(B), num(T), first, rtxt, ' '.join(path)))
    worst = max(res, key=lambda d: (d['B'], d['T']))
    worstT = max(res, key=lambda d: (d['T'], d['B']))
    print('   most reads done when a later access begins (B): %s, row $%04X-$%04X, flow %s'
          % (num(worst['B']), worst['r'] << 6, (worst['r'] << 6) | 63, worst['first']))
    print('   most reads in all (T): %s, row $%04X-$%04X, flow %s: %s'
          % (num(worstT['T']), worstT['r'] << 6, (worstT['r'] << 6) | 63, worstT['first'], ' '.join(worstT['pathT'])))
    lists = [d for d in res if d['flag'] == 'list']
    if lists:
        print('   register lists (behind a mark, not checked): rows %s; most accesses in front of a mark: %s (its base holds %d)'
              % (' '.join('$%04X' % (d['r'] << 6) for d in lists), num(max(d['M'] for d in lists)), LIST_BASE_MAX))
    for bb, frm, to, times, cond, how, why in BOUNDED:
        if bb < S.banks and frm in S.label[bb] and to in S.label[bb]:
            print('   a repeat with a read, %s to run again %d time%s at most (`%s` back to `%s`): %s'
                  % (how.upper() if how == 'assumed' else how, S.takes.get((bb, frm, to), times),
                     '' if S.takes.get((bb, frm, to), times) == 1 else 's', frm, to, why))
    for l in loops:
        print('   a cycle with a read, cut (no record in this set): ' + l)
    bad = []
    if hasrec:
        for d in res:
            if d['B'] > limit:
                bad.append('row $%04X-$%04X (flow %s) has %s reads done when a later access begins; the record holds %d: %s'
                           % (d['r'] << 6, (d['r'] << 6) | 63, d['first'], num(d['B']), limit, ' '.join(d['pathB'])))
            if d['M'] > LIST_BASE_MAX:
                bad.append("row $%04X-$%04X (flow %s) reaches a register list's mark behind %s accesses; its base holds %d"
                           % (d['r'] << 6, (d['r'] << 6) | 63, d['first'], num(d['M']), LIST_BASE_MAX))
    return bad


def main():
    ap = argparse.ArgumentParser(description=__doc__.split('\n')[0])
    ap.add_argument('--set', action='append', choices=['030', '030_fpu', '020', '020_fpu'],
                    help='a set of ROMs (default: all four)')
    ap.add_argument('--limit', type=int, default=6, help='the values the record holds (default 6)')
    ap.add_argument('--out', help='a directory for the full tables')
    ap.add_argument('--inject', help='a test: LABEL:N puts N reads in front of a flow word, LABEL:loop a read that '
                                     'repeats (u:LABEL for the second bank); the source is not changed')
    ap.add_argument('--rte-frames', type=int, metavar='N',
                    help='throwaway frames that one RTE goes through (default 1, an assumption: see BOUNDED)')
    ap.add_argument('--verbose', action='store_true', help='every distinct flow, not the largest only')
    ap.add_argument('--model', action='store_true', help='print the model of the sequencer and stop')
    a = ap.parse_args()
    if a.model:
        print(MODEL)
        return 0
    bad = []
    for name in a.set or ['030', '030_fpu', '020', '020_fpu']:
        S = Set('fpu' in name, name.startswith('030'))
        try:
            if a.rte_frames is not None:
                S.takes[(0, 'rte_t3', 'rte0')] = a.rte_frames
            if a.inject and not S.inject(a.inject):
                print('reads.py: set %s has no word `%s`: nothing to inject into' % (S.name, a.inject.rpartition(':')[0]))
                return 2
            res, loops = rows(S)
            bad += ['%s: %s' % (S.name, b) for b in report(S, res, loops, a.limit, a.out, a.verbose)]
        except Bad as e:
            print('== set %s' % S.name)
            bad.append(str(e))
    if bad:
        print('\nFAIL: %d' % len(bad))
        for b in bad:
            print('  ' + b)
        return 1
    print('\nPASS: no flow of a set with the record has more than %d reads done when a later access begins' % a.limit)
    return 0


if __name__ == '__main__':
    sys.exit(main())
