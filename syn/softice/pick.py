#!/usr/bin/env python3
"""syn/softice/pick.py DIR MUL seeds...: the placements of a SoftIce build (session SI1).

For every seed: the worst path of the system clock in ns and its ratio to the period, the worst path of the 12x
clock's own logic (at 12x that is the system clock), the cells, flip-flops, block RAMs and multipliers.  12x must
meet 11.75 ns in every placement that is to be used; 16x, 20x and 22x are reported and not refused (the owner's
rule for the test speeds), but their 12x logic must meet 11.75 ns.  The last line names the placement with the
shortest worst path among those that may be used; the script fails if there is none.
The seed's rule of the present module (syn/fast/iside.py) is not applied: its points were measured on another
FPGA.  The LFE5UM-45F has 43,848 cells, 108 block RAMs and 72 multipliers."""
import json, sys
d, mul = sys.argv[1], int(sys.argv[2])
P, P12 = 140.97 / mul, 11.75
best = None
for s in sys.argv[3:]:
    try: r = json.load(open('%s/report_%s.json' % (d, s)))
    except (OSError, ValueError): print('seed %s: NO REPORT (the placement did not end)' % s); continue
    u = r['utilization']
    sysc = [1000 / v['achieved'] for k, v in r['fmax'].items() if mul == 12 or ('clk_12x' not in k and 'ref14' not in k)]
    c12 = [1000 / v['achieved'] for k, v in r['fmax'].items() if 'clk_12x' in k]
    w, w12 = max(sysc), max(c12) if c12 else 0.0
    ok = w12 <= P12 and (mul != 12 or w <= P12)
    print('seed %s: system clock %.2f ns of %.2f, ratio %.3f (%.1f MHz); 12x logic %.2f ns of %.2f%s; cells %d of 43848, flip-flops %d, block RAMs %d of 108, multipliers %d of 72' % (
        s, w, P, w / P, 1000 / w, w12, P12, '' if ok else ' MISSES', u['TRELLIS_COMB']['used'], u['TRELLIS_FF']['used'], u['DP16KD']['used'], u['MULT18X18D']['used']))
    if ok and (best is None or w < best[0]): best = (w, s)
if best is None: sys.exit('no placement that may be used')
print('used: seed %s, system clock %.2f ns of %.2f, ratio %.3f' % (best[1], best[0], P, best[0] / P))
