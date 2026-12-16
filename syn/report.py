#!/usr/bin/env python3
"""Print utilisation, Fmax and the worst path from a nextpnr JSON report."""
import json, sys
r = json.load(open(sys.argv[1]))
u = r['utilization']
f = min(r['fmax'].values(), key=lambda v: v['achieved'] / v['constraint'])['achieved']     # the clock nearest its limit
print('seed %s: LUT4(TRELLIS_COMB) %d  FF %d  DP16KD %d  MULT18X18D %d  RAMW %d  Fmax %.2f MHz (%.2f ns)' % (
    sys.argv[2], u['TRELLIS_COMB']['used'], u['TRELLIS_FF']['used'], u['DP16KD']['used'],
    u['MULT18X18D']['used'], u.get('TRELLIS_RAMW', {'used': 0})['used'], f, 1000 / f))
if len(sys.argv) > 3:
    for cp in r['critical_paths']:
        if cp['from'] != cp['to'] or (len(r['fmax']) > 1 and 'clk_12x' in cp['from']):
            continue
        p = cp['path']
        print('  worst path: %d hops' % len(p))
        for h in p:
            n = h.get('net', '')
            print('    %-8s %5.2f  %s -> %s  %s' % (h['type'], h['delay'], h['from']['cell'][-50:],
                                                  h['to']['cell'][-50:], n[-40:]))
        break
