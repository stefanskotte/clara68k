#!/usr/bin/env python3
"""sdhs_bels.py NET.json PLACES OUT.json: fix flip-flops in place for the router.

PLACES has a cell name's ending and a place on each line (# begins a comment).  Every line must match
exactly one cell of the top module; that cell gets the attribute BEL, which nextpnr obeys.  The netlist is
otherwise written as it was read."""
import json, sys
net, places, out = sys.argv[1:4]
j = json.load(open(net))
want = [l.split() for l in open(places) if l.strip() and not l.startswith('#')]
top = [m for m in j['modules'].values() if int(str(m.get('attributes', {}).get('top', '0')), 2)][0]
for end, bel in want:
    hit = [n for n in top['cells'] if n.endswith(end)]
    if len(hit) != 1: sys.exit('sdhs_bels: %s matches %d cells' % (end, len(hit)))
    if top['cells'][hit[0]]['type'] != 'TRELLIS_FF': sys.exit('sdhs_bels: %s is not a flip-flop' % hit[0])
    top['cells'][hit[0]].setdefault('attributes', {})['BEL'] = bel
json.dump(j, open(out, 'w'))
print('sdhs_bels: %d flip-flops fixed in place' % len(want))
