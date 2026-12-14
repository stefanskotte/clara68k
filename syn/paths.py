#!/usr/bin/env python3
"""Summarise the worst path of each seed from the nextpnr reports in build/syn (or the directory given)."""
import json, sys, glob, os
d = sys.argv[1] if len(sys.argv) > 1 else 'build/syn'
for f in sorted(glob.glob(os.path.join(d, 'report_*.json'))):
    r = json.load(open(f))
    for cp in r['critical_paths']:
        if cp['from'] != cp['to']:
            continue
        p = cp['path']
        nl = sum(1 for h in p if h['type'] == 'logic')
        tot = sum(h['delay'] for h in p)
        print('%s: %.2f ns, %d levels, from %s to %s' % (os.path.basename(f), tot, nl, p[0]['from']['cell'][-40:],
                                                       p[-1]['to']['cell'][-50:]))
        print('   nets: ' + ' | '.join(h.get('net', '')[-26:] for h in p if h['type'] == 'routing'))
        break
