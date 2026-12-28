#!/usr/bin/env python3
"""blocks.py net.json [net2.json ...]: where a mapped, flattened netlist's cells are, by block (session B1).

After `synth_ecp5 -abc9` on the flattened design a lookup table has no hierarchy in its own name, but the nets
keep theirs (`u_ide.hcnt[3]`, `core.u_mmu.ptg[7]`).  Each logic cell (LUT4, the carry cell CCU2C, the wide
multiplexers PFUMX and L6MUX21, the small RAMs) is given to the block of the net it drives; a cell whose output
has only a name the mapper made is given to the block of the nearest named net downstream (followed through at
most eight cells), or counted as "unnamed".  Flip-flops are counted by their output's name.  The sums are
Yosys' cells, which nextpnr packs into about as many TRELLIS_COMB cells (a CCU2C is two, a small RAM more), so
the totals differ a little from the placer's count: the table is for comparing blocks and builds, not for the
limit.  Several files: one column each."""
import json, sys
from collections import Counter, defaultdict

LOGIC = {'LUT4': 1, 'CCU2C': 2, 'PFUMX': 0, 'L6MUX21': 0, 'TRELLIS_DPR16X4': 4}
def block(name):
    # the first two levels of the hierarchy, as far as they are instances
    p = name.split('.')
    if len(p) == 1: return 'top'
    if p[0] in ('core',) and len(p) > 2: return p[0] + '.' + p[1]
    return p[0]

def count(path):
    d = json.load(open(path))
    m = d['modules'][next(k for k, v in d['modules'].items() if v.get('attributes', {}).get('top'))]
    names = {}
    for n, v in m['netnames'].items():
        if v.get('hide_name'): continue
        for b in v['bits']:
            if isinstance(b, int) and (b not in names or len(n) < len(names[b])): names[b] = n
    drv, sinks = {}, defaultdict(list)
    for cn, c in m['cells'].items():
        for port, bits in c['connections'].items():
            out = c.get('port_directions', {}).get(port) == 'output'
            for b in bits:
                if not isinstance(b, int): continue
                if out: drv[b] = cn
                else: sinks[b].append(cn)
    def outbits(c): return [b for p, bits in c['connections'].items() if c.get('port_directions', {}).get(p) == 'output' for b in bits if isinstance(b, int)]
    def owner(cn, depth=0, seen=None):
        c = m['cells'][cn]
        for b in outbits(c):
            if b in names: return block(names[b])
        if depth >= 8: return None
        seen = seen or set(); seen.add(cn)
        for b in outbits(c):
            for s in sinks.get(b, []):
                if s in seen: continue
                o = owner(s, depth + 1, seen)
                if o: return o
        return None
    lut, ff = Counter(), Counter()
    for cn, c in m['cells'].items():
        t = c['type']
        if t in LOGIC:
            lut[owner(cn) or 'unnamed'] += LOGIC[t]
        elif t == 'TRELLIS_FF':
            ff[owner(cn) or 'unnamed'] += 1
    return lut, ff

if __name__ == '__main__':
    res = [count(p) for p in sys.argv[1:]]
    keys = sorted(set(k for l, f in res for k in list(l) + list(f)), key=lambda k: -res[0][0].get(k, 0))
    print('%-22s' % 'block' + ''.join('%10s %7s' % ('logic', 'ffs') for _ in res))
    for k in keys: print('%-22s' % k + ''.join('%10d %7d' % (l.get(k, 0), f.get(k, 0)) for l, f in res))
    print('%-22s' % 'sum' + ''.join('%10d %7d' % (sum(l.values()), sum(f.values())) for l, f in res))
