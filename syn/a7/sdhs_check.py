#!/usr/bin/env python3
"""sdhs_check.py DIR seeds...: the placements of bench test 0f (syn/a7/sdhs.sh), from the router's own reports.

For every seed: the worst path of the system clock (it must be 11.75 ns or less); whether the registers of
the card's clock, data input and chip select are in their pads (the router's log says so); and the delay of
the wire from the card's data pin, and from the card clock's pin, to each of the six flip-flops that take its
level (rtl/a7/a7_sdhs_spi.v, a7_sdhs_samp), and of the wires that hand their values on.  A sampling point's
real moment is its nominal one less that wire, so these twelve numbers are what makes a sampling point the
same from one build to the next.  A seed may be packed only if
  - its worst path leaves 0.5 ns or more of 11.75,
  - each of the twelve wires is 0.8 to 2.0 ns,
  - the six of one pin differ by 0.45 ns or less (a quarter of the smallest step between two points, 1.76 ns),
  - no hand-over wire is longer than 3.0 ns (they have 5.88 ns or more).
Of those the seed whose twelve wires differ least is used; the last line names it."""
import json, re, sys
d, best, rows = sys.argv[1], None, []
LIMIT, SPARE = 11.75, 0.5
miss = False
for s in sys.argv[2:]:
    r = json.load(open('%s/report_%s.json' % (d, s)))
    log = open('%s/nextpnr_%s.log' % (d, s)).read()
    u = r['utilization']
    clk = [v for k, v in r['fmax'].items() if k.endswith('.clk')]
    worst = 1000 / clk[0]['achieved']
    pads = all(re.search(r'IOLOGIC component \S*%s\S* connected to PIO' % n, log) for n in ('sck', 'mosi', 'cs_n'))
    first, hand = {}, []
    for n in r['detailed_net_timings']:
        for e in n['endpoints']:
            m = re.search(r'u_s([dc])\.(a[0-5]|m[45]|b|v)_TRELLIS_FF', e['cell'])
            if not m: continue
            src = re.search(r'u_s[dc]\.(a[0-5]|m[45]|b)_TRELLIS_FF', n['driver'])
            if m.group(2)[0] == 'a' and not src: first.setdefault(m.group(1), {})[m.group(2)] = max(e['delay'])
            elif src: hand.append(max(e['delay']))
    ok_n = all(len(first.get(b, {})) == 6 for b in 'dc') and len(hand) == 24
    allw = [v for b in 'dc' for v in first.get(b, {}).values()]
    spread = {b: max(first[b].values()) - min(first[b].values()) for b in first}
    both = max(allw) - min(allw) if allw else 9
    fit = ok_n and pads and worst <= LIMIT - SPARE and min(allw) >= 0.8 and max(allw) <= 2.0 and max(spread.values()) <= 0.45 and max(hand) <= 3.0
    print('seed %s: clk %.2f ns of %.2f; cells %d, flip-flops %d, block RAMs %d, DSPs %d; pad registers %s' % (
        s, worst, LIMIT, u['TRELLIS_COMB']['used'], u['TRELLIS_FF']['used'], u['DP16KD']['used'], u['MULT18X18D']['used'], 'yes' if pads else 'NO'))
    for b, name in (('d', 'data pin '), ('c', 'clock pin')):
        print('   %s to phases 0-5: %s ns (differ by %.2f)' % (name, ' '.join('%.2f' % first[b][k] for k in sorted(first.get(b, {}))), spread.get(b, 9)))
    print('   hand-over wires: %d, the longest %.2f ns; all twelve differ by %.2f ns; %s' % (len(hand), max(hand) if hand else 0, both, 'may be packed' if fit else 'NOT for packing'))
    if worst > LIMIT: miss = True; print('   MISSES ITS CLOCK')
    if fit and (best is None or both < best[0]): best = (both, s)
if miss: sys.exit('a seed misses its clock')
if best is None: sys.exit('no seed may be packed')
print('used: seed %s' % best[1])
