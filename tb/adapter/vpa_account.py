#!/usr/bin/env python3
"""Accounts for the difference between two runs of the test ROM, cycle by cycle.

  vpa_account.py OLD.err NEW.err

Each file is the bench's stderr of a run with cyc=1 (one "CYC" line per bus cycle: the time AS fell,
the address, direction, how it ended, function code, length in clocks of 7M, data).  Both runs are cut
at the console's line ends, and for each stretch the script prints its length in clocks of 7M in both
runs (only the stretches that differ, or all of them with a third argument), the cycles answered with
VPA in it, and whether the test ROM asks for the model's second bus master or a reset there: the
master's and the reset's moments are the model's own, so the cycles around them fall differently once
a run is a clock of 7M off.

Written for the change of 24 December 2026 (the strobes of a cycle answered with VPA stand past E's
fall, b64_bus.v): a stretch may change its length only if it has a cycle answered with VPA (a CIA
access, an interrupt acknowledge), or the second master, or a reset.  Status 1 if another one does.

One more thing moves and is not a fault: the SDRAM's refresh timer runs free with a period of 640
system clocks, so once a run is off by a number of clocks its accesses meet the refreshes differently
and a stretch that works in the SDRAM can change by a few clocks.  To rule that in or out, run NEW
again with the bench's refph=N, N = the clocks NEW is ahead of OLD at that stretch, modulo 640: the
stretch must then have OLD's length.
"""
import sys
from collections import Counter

P7 = 140.97

def load(fn):
    out = []
    for l in open(fn, errors='replace'):
        if l.startswith('CYC '):
            f = l.split()
            out.append((float(f[1]), f[2], f[3], f[4], f[5], int(f[6])))
    return out

def key(c):
    return c[1:5]

verbose = len(sys.argv) > 3
old, new = load(sys.argv[1]), load(sys.argv[2])

def segments(cyc):
    """The run cut at the console's line ends (a write of 10 to the serial data register $DFF030)."""
    segs, cur, text = [], [], ''
    for c in cyc:
        cur.append(c)
        if c[1] == 'DFF030' and c[2] == 'W':
            ch = int(c[6], 16) & 0xFF if len(c) > 6 else 0
            if ch == 10: segs.append((text, cur)); cur, text = [], ''
            else: text += chr(ch)
    segs.append(('(after the last line)', cur))
    return segs

def load6(fn):
    out = []
    for l in open(fn, errors='replace'):
        if l.startswith('CYC '):
            f = l.split()
            out.append((float(f[1]), f[2], f[3], f[4], f[5], int(f[6]), f[7]))
    return out

old, new = load6(sys.argv[1]), load6(sys.argv[2])
so, sn = segments(old), segments(new)
print('cycles: old %d, new %d; console lines: old %d, new %d' % (len(old), len(new), len(so) - 1, len(sn) - 1))
print('%-58s %9s %9s %7s  %s' % ('up to the console line', 'old', 'new', 'new-old', 'cycles answered with VPA: number, clocks old -> new; other'))
t0o = t0n = None
tot_o = tot_n = 0; unexplained = 0
for (to, co), (tn, cn) in zip(so, sn):
    if not co or not cn: continue
    if t0o is None: t0o, t0n = co[0][0], cn[0][0]
    lo = round((co[-1][0] - t0o) / P7); ln = round((cn[-1][0] - t0n) / P7)
    t0o, t0n = co[-1][0], cn[-1][0]
    vo = [c for c in co if c[3] == 'V']; vn = [c for c in cn if c[3] == 'V']
    rnd = any(c[1] == 'F00024' and c[2] == 'W' for c in co) or any(c[1] == 'F00020' and c[2] == 'W' for c in co)
    rst = any(c[3] == 'X' for c in co) or any(c[1] in ('F00002', 'F00028') and c[2] == 'W' for c in co)
    same = [key(c) for c in co] == [key(c) for c in cn]
    note = []
    if vo or vn: note.append('%d, %d -> %d' % (len(vn), sum(c[5] for c in vo), sum(c[5] for c in vn)))
    if rnd: note.append('the second master is asked for here')
    if rst: note.append('a reset or HALT from the model here')
    if not same: note.append('not the same cycles (%d, %d)' % (len(co), len(cn)))
    if ln != lo and not (vo or vn or rnd or rst): unexplained += 1; note.append('UNEXPLAINED')
    tot_o += lo; tot_n += ln
    if ln != lo or verbose: print('%-58s %9d %9d %+7d  %s' % (to[:58], lo, ln, ln - lo, '; '.join(note)))
print('%-58s %9d %9d %+7d  clocks of 7M' % ('whole run, first AS to last', tot_o, tot_n, tot_n - tot_o))
nv = [c for c in old if c[3] == 'V']; nv2 = [c for c in new if c[3] == 'V']
print('cycles answered with VPA: old %d (%d clocks of 7M), new %d (%d clocks)' % (len(nv), sum(c[5] for c in nv), len(nv2), sum(c[5] for c in nv2)))
for name, lst in (('old', nv), ('new', nv2)):
    h = Counter(c[5] for c in lst)
    print('  their lengths, %s run:' % name, ' '.join('%d:%d' % kv for kv in sorted(h.items())))
print('stretches whose length changed with no VPA cycle, no second master and no reset in them: %d' % unexplained)
sys.exit(1 if unexplained else 0)
