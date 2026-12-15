#!/usr/bin/env python3
"""pick.py DIR seeds...: the worst path of every clock for every seed, and the best seed on the last line."""
import json, sys
d, best = sys.argv[1], None
for s in sys.argv[2:]:
    r = json.load(open('%s/report_%s.json' % (d, s)))
    u = r['utilization']
    w = max(v['constraint'] / v['achieved'] for v in r['fmax'].values())        # share of the period that is used
    print('seed %s: %s; cells %d, flip-flops %d, block RAMs %d, DSPs %d' % (s, ', '.join(
        '%s %.2f ns of %.2f' % (k.split('$')[-1], 1000 / v['achieved'], 1000 / v['constraint']) for k, v in r['fmax'].items()),
        u['TRELLIS_COMB']['used'], u['TRELLIS_FF']['used'], u['DP16KD']['used'], u['MULT18X18D']['used']))
    if w > 1: print('  MISSES ITS CLOCK')
    if best is None or w < best[0]: best = (w, s)
if best[0] > 1: sys.exit('no seed meets its clock')
print('used: seed %s' % best[1])
