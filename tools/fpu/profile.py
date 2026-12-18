#!/usr/bin/env python3
"""Where a macro program's clocks go (session A10, the speed round).

usage: FPU_PROF=build/fpu/prof.txt tb/fpu/trans.sh ...; profile.py build/fpu/prof.txt [function code ...]
For every function the commonest path through its program: each macro word with the clocks until the next one, and the sums by kind.
tb_fpu.cpp writes a line for each case: "clock:address" of every macro word that is looked at, then "clocks:end command source".
"""
import os, sys, collections
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', 'ucode'))
import fpmacro as P
NAME = {v: k for k, v in P.OP.items()}; LAB = collections.defaultdict(list)
for k, v in P.labels.items(): LAB[v].append(k)
SYMN = {}
for k, v in P.SYM.items(): SYMN.setdefault(v, k)
def text(a):
    w = P.prog[a]
    if w[0] is None: return 'branch'
    return '%s %s <- %s, %s%s' % (P.describe(w) if hasattr(P, 'describe') else NAME.get(w[0], '?'), w[3], w[2], w[1], ' (last)' if w[4] & P.F_LAST else '')
paths = collections.defaultdict(collections.Counter)
for line in open(sys.argv[1]):
    f = line.split()
    if len(f) < 3: continue
    cmd = int(f[-2], 16); steps = tuple(tuple(x.split(':')) for x in f[:-2])
    paths[cmd & 0x7f if not cmd & 0x2000 else 0x100 | cmd >> 10 & 7][tuple(a for _, a in steps)] += 1
    paths[('t', cmd & 0x7f if not cmd & 0x2000 else 0x100 | cmd >> 10 & 7, tuple(a for _, a in steps))] = steps
want = [int(a, 16) for a in sys.argv[2:]]
for code in sorted(k for k in paths if not isinstance(k, tuple)):
    if want and code not in want: continue
    path, n = paths[code].most_common()[int(os.environ.get('PROF_N', 0))]; steps = paths[('t', code, path)]      # (PROF_N=3: the fourth commonest path instead)
    if len(steps) < 3: continue
    tot = int(steps[-1][0]); kinds = collections.Counter(); cnt = collections.Counter()
    print('$%02X %s: %d clocks on this path (%d of %d cases), %d macro words' % (code, P.entry.get(code, 'packed' if code else 'packed in'), tot, n, sum(paths[code].values()), len(steps) - 1))
    print('   %d clocks before the first macro word' % int(steps[0][0]))
    print('   the commonest paths, clocks (cases): ' + ', '.join('%s (%d)' % (paths[('t', code, q)][-1][0], m) for q, m in paths[code].most_common(6)))
    for (t, a), (t2, _) in zip(steps, steps[1:]):
        a = int(a); d = int(t2) - int(t); k = 'branch' if P.prog[a][0] is None else NAME.get(P.prog[a][0], '?'); kinds[k] += d; cnt[k] += 1
        if '-v' in os.environ.get('PROF', ''): print('   %4d %4d %-12s %s' % (d, a, ','.join(LAB.get(a, [])), text(a)))
    print('   ' + ', '.join('%s %d x: %d' % (k, cnt[k], v) for k, v in kinds.most_common()))
