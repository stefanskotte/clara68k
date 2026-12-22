#!/usr/bin/env python3
"""ends.py DIR: for each seed's report in DIR, the worst path of the system clock: its delay, where it starts and
ends, its logic levels and how much of it is routing, and the named nets on the way (docs/TRIAL_68030.md)."""
import json, sys, re
for s in range(1, 9):
    try: r = json.load(open('%s/report_%d.json' % (sys.argv[1], s)))
    except OSError: continue
    for cp in r['critical_paths']:
        if cp['from'] != cp['to']: continue
        p = cp['path']
        if len(r['fmax']) > 1 and 'clk_12x' in cp['from']: continue
        tot = sum(h['delay'] for h in p); rt = sum(h['delay'] for h in p if h['type'] == 'routing')
        lv = sum(1 for h in p if h['type'] == 'logic')
        nets = []
        for h in p:
            n = re.sub(r'(_LUT4|_PFUMX|_L6MUX21|_CCU2C|_TRELLIS_FF|_DP16KD|_TRELLIS_DPR16X4).*', '', h.get('net', ''))
            if n and (not nets or nets[-1] != n): nets.append(n)
        st = re.sub(r'_TRELLIS_FF_Q.*', '', p[0]['from']['cell']); en = re.sub(r'_TRELLIS_FF_Q.*', '', p[-1]['to']['cell'])
        print('seed %d: %.2f ns, %d levels, routing %.2f: %s -> %s\n        via %s' % (s, tot, lv, rt, st[-60:], en[-60:], ' > '.join(n[-28:] for n in nets)))
        break
