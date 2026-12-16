#!/usr/bin/env python3
"""The worst path of every seed, register by register.  usage: syn/worst.py DIR [seed ...]   (reports of syn/adapter/run.sh)

Only paths inside the fastest clock are shown.  Each step: what the delay is, its ns, the net; names as nextpnr has them.
"""
import json, sys, glob, re
d = sys.argv[1]; want = set(sys.argv[2:])
for f in sorted(glob.glob(d + '/report_*.json'), key=lambda f: int(re.findall(r'(\d+)\.json', f)[0])):
    s = re.findall(r'(\d+)\.json', f)[0]
    if want and s not in want: continue
    r = json.load(open(f)); best = None
    for cp in r['critical_paths']:
        if cp['from'] != cp['to']: continue
        t = sum(h['delay'] for h in cp['path'])
        if best is None or t > best[0]: best = (t, cp['path'])
    t, p = best
    wire = sum(h['delay'] for h in p if h['type'] == 'routing')
    print('seed %s: %.2f ns, %d levels, %.2f wire: %s -> %s' % (s, t, sum(h['type'] == 'logic' for h in p), wire, p[0]['from']['cell'][-60:], p[-1]['to']['cell'][-60:]))
    if want:
        for h in p: print('    %-8s %5.2f %s %s  %s' % (h['type'], h['delay'], tuple(h['from']['loc']), tuple(h['to']['loc']), h.get('net', '')[-70:] or h['to']['cell'][-70:]))
    else: print('     ' + ' | '.join('%s %.1f' % (re.sub(r'_(TRELLIS|LUT4|PFUMX|L6MUX).*', '', h.get('net', ''))[-28:], h['delay']) for h in p if h['type'] == 'routing'))
