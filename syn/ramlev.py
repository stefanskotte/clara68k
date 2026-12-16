#!/usr/bin/env python3
"""How many levels of logic the mapper left behind the block RAMs' outputs, by the register they end in.
  syn/ramlev.py build/.../skel.json [module]
A RAM's output is there 5.6 ns after the clock edge, and the mapper does not know it: more than one level
behind one is a path to look at."""
import json, sys, collections, re
d = json.load(open(sys.argv[1]))['modules'][sys.argv[2] if len(sys.argv) > 2 else 'cr68020']['cells']
use = collections.defaultdict(list)
out = lambda c: [b for q, b in c['connections'].items() if c['port_directions'][q] == 'output'][0][0]
for n, c in d.items():
    for p, b in c['connections'].items():
        if c['port_directions'].get(p) == 'input':
            for x in b: use[x].append((n, c['type']))
memo = {}
def walk(x):                                   # {end register: most levels}
    if x in memo: return memo[x]
    r = {}
    for n, t in use[x]:
        if t in ('LUT4', 'PFUMX', 'L6MUX21'):
            for e, l in walk(out(d[n])).items(): r[e] = max(r.get(e, 0), l + 1)
        else: r[re.sub(r'(_TRELLIS_FF.*|\.\d+\.\d+$)', '', n)] = max(r.get(n, 0), 0)
    memo[x] = r
    return r
tot = collections.defaultdict(collections.Counter)
for n, c in d.items():
    if c['type'] == 'DP16KD':
        for p, b in c['connections'].items():
            if p.startswith('DO') and isinstance(b[0], int):
                for e, l in walk(b[0]).items(): tot[(re.sub(r'\.\d+\.\d+$', '', n), e)][l] += 1
for k, v in sorted(tot.items(), key=lambda t: -max(t[1])):
    if max(v) > 1: print('%-14s -> %-30s levels: outputs %s' % (k[0], k[1], dict(sorted(v.items()))))
