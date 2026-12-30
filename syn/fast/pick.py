#!/usr/bin/env python3
"""pick.py DIR MUL seeds...: the placements of a file of a test speed (session F1).

For every seed: the worst path of the system clock in ns and its ratio to the period (the owner's rule for the
test speeds, 27 December 2026: the ratio is reported, not a reason to refuse), the worst path of the 12x clock's
own logic, which must meet 11.75 ns, and the cells.  The last line names the seed with the lowest ratio among
those whose 12x logic meets its clock; the script fails if no seed does.

(session T2) Where files have run on the board at this speed (syn/fast/iside.py, RAN), the choice is among the
placements whose i_ack and x_ireq are both at or below those of one such file, and of them the lowest ratio; each
line shows the two figures.  If no placement is inside that rule, the lowest ratio is taken and the last line says so."""
import json, os, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import iside
d, mul = sys.argv[1], int(sys.argv[2])
P, P12 = 140.97 / mul, 11.75
best = None; bestr = None
for s in sys.argv[3:]:
    try: r = json.load(open('%s/report_%s.json' % (d, s)))
    except (OSError, ValueError): print('seed %s: NO REPORT (the placement did not end)' % s); continue
    u = r['utilization']
    sysc = [1000 / v['achieved'] for k, v in r['fmax'].items() if 'clk_12x' not in k and 'ref14' not in k]
    c12 = [1000 / v['achieved'] for k, v in r['fmax'].items() if 'clk_12x' in k]
    w, w12 = max(sysc), max(c12) if c12 else 0.0
    ok12 = w12 <= P12
    try: a, _ = iside.one('%s/report_%s.json' % (d, s)); rule = iside.inside(mul, a[0], a[1])
    except ValueError: a, rule = (0.0, 0.0), None        # a design without the 68030's instruction side
    print('seed %s: system clock %.2f ns of %.2f, ratio %.3f; 12x logic %.2f ns of %.2f%s; cells %d of 24288, flip-flops %d, block RAMs %d, DSPs %d; i_ack %.2f, x_ireq %.2f%s' % (
        s, w, P, w / P, w12, P12, '' if ok12 else ' MISSES', u['TRELLIS_COMB']['used'], u['TRELLIS_FF']['used'], u['DP16KD']['used'], u['MULT18X18D']['used'],
        a[0], a[1], '' if rule is None else ' (inside the rule)' if rule else ' (above every file that ran)'))
    if ok12 and (best is None or w < best[0]): best = (w, s)
    if ok12 and rule and (bestr is None or w < bestr[0]): bestr = (w, s)
if best is None: sys.exit('no placement whose 12x logic meets 11.75 ns')
if mul not in iside.RAN: why = 'the lowest ratio (no file has run on a board at this speed)'
elif bestr is None: why = 'the lowest ratio: NO PLACEMENT IS INSIDE THE RULE OF i_ack AND x_ireq'
else: best = bestr; why = 'the lowest ratio of the placements inside the rule of i_ack and x_ireq'
print('chosen by: %s' % why)
print('used: seed %s, system clock %.2f ns of %.2f, ratio %.3f' % (best[1], best[0], P, best[0] / P))
