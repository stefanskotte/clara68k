#!/usr/bin/env python3
"""Rank every register of a placed design by how late its data arrives, over several seeds.

  syn/arrivals.py DIR [-n 40] [-bits] [-m core]

DIR holds the netlist yosys wrote (skel.json) and the place-and-route reports of the seeds
(report_N.json), made with nextpnr's --detailed-timing-report.  The ordinary report gives one path
per seed; this shows the groups that stand close behind it, on routed numbers, so that the cones
to cut can be chosen before they become the worst path of some other seed.  -bits lists single
register bits, not whole registers; -m names the instance whose registers get their source names
(its module is cr68020); a register the mapper has merged or renamed keeps its generated name, and
syn/depth.py -p with a part of that name shows what feeds it.  Only paths from and to the rising edge of the clock are counted.
"""
import json, sys, re, glob

def main():
    a = sys.argv[1:]; n = 40; bits = False; inst = 'core'; pos = []
    while a:
        x = a.pop(0)
        if x == '-n': n = int(a.pop(0))
        elif x == '-bits': bits = True
        elif x == '-m': inst = a.pop(0)
        else: pos.append(x)
    d = pos[0]
    m = json.load(open(d + '/skel.json'))['modules']['cr68020']
    name = {}
    for nn, v in m['netnames'].items():
        for i, b in enumerate(v['bits']):
            if isinstance(b, int) and (b not in name or (v.get('hide_name', 0) == 0 and len(nn) < len(name[b]))):
                name[b] = '%s[%d]' % (nn, i) if len(v['bits']) > 1 else nn
    reg = {inst + '.' + c: inst + '.' + name[v['connections']['Q'][0]] for c, v in m['cells'].items() if v['type'] == 'TRELLIS_FF'}
    fs = sorted(glob.glob(d + '/report_*.json'), key=lambda f: int(re.findall(r'(\d+)\.json', f)[0]))
    worst, late = [], {}
    for f in fs:
        r = json.load(open(f)); seed = {}
        worst.append(1000 / min(r['fmax'].values(), key=lambda x: x['achieved'] / x['constraint'])['achieved'])
        for net in r['detailed_net_timings']:
            if 'posedge' not in net['event']: continue
            for e in net['endpoints']:
                if 'posedge' not in e['event']: continue
                k = reg.get(e['cell']) or re.sub(r'(_TRELLIS_FF_|_LUT4_|_PFUMX_|_DI\b|_L6MUX21_|\$).*$', '', e['cell'])
                if not bits: k = re.sub(r'\[\d+\]$', '', k)
                seed[k] = max(seed.get(k, 0), max(e['delay']))
        for k, v in seed.items(): late.setdefault(k, []).append(v)
    u = r['utilization']
    print('%d cells, %d flip-flops, %d block RAMs, %d DSPs' % tuple(u[k]['used'] for k in ('TRELLIS_COMB', 'TRELLIS_FF', 'DP16KD', 'MULT18X18D')))
    print('worst path per seed: ' + ' '.join('%.2f' % x for x in worst))
    print('mean %.2f, worst %.2f ns' % (sum(worst) / len(worst), max(worst)))
    print('%-50s %6s %6s' % ('register', 'mean', 'worst'))
    for k, v in sorted(late.items(), key=lambda kv: -sum(kv[1]) / len(kv[1]))[:n]:
        print('%-50s %6.2f %6.2f' % (k[-50:], sum(v) / len(v), max(v)))

main()
