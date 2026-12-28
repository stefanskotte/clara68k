#!/usr/bin/env python3
"""pick.py DIR MUL seeds...: the placements of a file of a test speed (session F1).

For every seed: the worst path of the system clock in ns and its ratio to the period (the owner's rule for the
test speeds, 27 December 2026: the ratio is reported, not a reason to refuse), the worst path of the 12x clock's
own logic, which must meet 11.75 ns, and the cells.  The last line names the seed with the lowest ratio among
those whose 12x logic meets its clock; the script fails if no seed does."""
import json, sys
d, mul = sys.argv[1], int(sys.argv[2])
P, P12 = 140.97 / mul, 11.75
best = None
for s in sys.argv[3:]:
    try: r = json.load(open('%s/report_%s.json' % (d, s)))
    except (OSError, ValueError): print('seed %s: NO REPORT (the placement did not end)' % s); continue
    u = r['utilization']
    sysc = [1000 / v['achieved'] for k, v in r['fmax'].items() if 'clk_12x' not in k and 'ref14' not in k]
    c12 = [1000 / v['achieved'] for k, v in r['fmax'].items() if 'clk_12x' in k]
    w, w12 = max(sysc), max(c12) if c12 else 0.0
    ok12 = w12 <= P12
    print('seed %s: system clock %.2f ns of %.2f, ratio %.3f; 12x logic %.2f ns of %.2f%s; cells %d of 24288, flip-flops %d, block RAMs %d, DSPs %d' % (
        s, w, P, w / P, w12, P12, '' if ok12 else ' MISSES', u['TRELLIS_COMB']['used'], u['TRELLIS_FF']['used'], u['DP16KD']['used'], u['MULT18X18D']['used']))
    if ok12 and (best is None or w < best[0]): best = (w, s)
if best is None: sys.exit('no placement whose 12x logic meets 11.75 ns')
print('used: seed %s, system clock %.2f ns of %.2f, ratio %.3f' % (best[1], best[0], P, best[0] / P))
