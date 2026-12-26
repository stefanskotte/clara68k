#!/usr/bin/env python3
"""The path families of a placed build: every end point that comes late, over all seeds.

  syn/a20/fam.py DIR [DIR ...] [-m 0.5] [-n 40] [-limit 11.75] [-s] [-e text]

DIR holds the netlist that yosys wrote (net.json) and the reports of place and route made with
--detailed-timing-report (report_N.json; syn/a20/place.sh with DETAIL=1).  The ordinary report names one
path per seed.  The detailed one has, for every net that ends at a register, a memory or a pin, the time at
which the signal arrives there; it does not say where the path began.  So this tool
  - takes every end point whose arrival is within the margin (-m, ns) of the limit, in every seed;
  - groups them by the register they belong to (bits and the mapper's numbers taken off) and its pin;
  - finds, in the netlist, the deepest cone behind the end point's net: how many lookup tables, and the
    registers and memories it starts from at that depth ("from");
  - says how much of the arrival is logic (0.53 ns for the first register, 0.24 for each lookup table) and
    how much is wire (the rest);
  - and where a seed's reported worst path ends in the family, prints that path's own start and its nets.
Several DIRs (builds of one source, with and without the FPU) are counted together: "seeds" is then over all.
  -s        one line for each seed: its worst arrival and how many end points are inside the margin
  -e text   only families whose name holds the text, with every seed's arrival
The numbers of levels are the netlist's (the deepest way in); the placed worst way in can be a shorter one
with longer wires, so "wire" is the least it can be.
"""
import json, sys, re, glob, os, collections

LUTS = ('LUT4', 'TRELLIS_DPR16X4')
PASS = ('PFUMX', 'L6MUX21', 'CCU2C', '$_TBUF_', 'MULT18X18D', 'ALU54B')
T_FF, T_LUT = 0.525, 0.236
KEEP = 60                           # start registers kept for each net (the deepest ones)
SETUP = {'LSR': 0.424}             # what place and route adds at an end pin (ns); the other pins of a register: 0

def flatten(mods, top):
    """cells of the whole design as (name, type, {port: [bits]}, {port: direction}); bits are global"""
    out = []; names = {}; nid = [0]
    def walk(mname, prefix, pm):
        m = mods[mname]; loc = {}
        def g(b):
            if not isinstance(b, int): return b
            if b in pm: return pm[b]
            if b not in loc: nid[0] += 1; loc[b] = nid[0]
            return loc[b]
        for nn, v in m['netnames'].items():
            for i, b in enumerate(v['bits']):
                if isinstance(b, int):
                    names.setdefault(prefix + (nn + '[%d]' % i if len(v['bits']) > 1 else nn), g(b))
        for cn, c in m['cells'].items():
            t = c['type']
            sub = mods.get(t)
            if sub is not None and sub['cells'] and not ({'blackbox', 'whitebox'} & set(sub.get('attributes', {}))):
                spm = {}
                for p, bits in c['connections'].items():
                    for sb, b in zip(sub['ports'][p]['bits'], bits):
                        if isinstance(sb, int): spm[sb] = g(b)
                walk(t, prefix + cn + '.', spm)
            else:
                out.append((prefix + cn, t.split('\\')[-1], {p: [g(b) for b in bits] for p, bits in c['connections'].items()},
                            c.get('port_directions', {})))
    walk(top, '', {})
    return out, names

def regname(cell):
    k = re.sub(r'(_TRELLIS_FF_Q|_DP16KD_|_TRELLIS_DPR16X4_|_MULT18X18D_|\$tr_io|_LUT4_|_PFUMX_|_L6MUX21_|_CCU2C_).*$', '', cell)
    k = re.sub(r'\[\d+\]$', '', k)
    return re.sub(r'\.\d+\.\d+$', '', k)

class Net:
    def __init__(self, d):
        nl = json.load(open(d + '/net.json'))
        self.cells, self.names = flatten(nl['modules'], 'b64_top')
        self.drv = {}
        for i, (cn, t, con, dirs) in enumerate(self.cells):
            for p, bits in con.items():
                if dirs.get(p) == 'output':
                    for b in bits:
                        if isinstance(b, int): self.drv[b] = (i, p)
        self.memo = {}
        self.byname = {c[0]: i for i, c in enumerate(self.cells)}
    def bit(self, cell, port, net, driver):
        """the netlist's bit at an end point: by the cell's pin, else the driving cell's output, else the net's name"""
        i = self.byname.get(cell)
        if i is not None:
            con = self.cells[i][2]
            for p in (port, 'DI' if port == 'M' else port):
                if p in con and isinstance(con[p][0], int): return con[p][0]
        i = self.byname.get(driver)
        if i is not None:
            cn, t, con, dirs = self.cells[i]
            outs = [b for p, bits in con.items() if dirs.get(p) == 'output' for b in bits if isinstance(b, int)]
            if len(outs) == 1: return outs[0]
        return self.names.get(net)
    def cone(self, bit):
        """(levels, {start register: levels}) of the deepest way into the bit"""
        st = [bit]; memo = self.memo; open_ = set()
        while st:
            b = st[-1]
            if b in memo: st.pop(); continue
            d = self.drv.get(b)
            if d is None: memo[b] = (0, {'(pin)': 0}); st.pop(); continue
            cn, t, con, dirs = self.cells[d[0]]
            if t not in LUTS and t not in PASS: memo[b] = (0, {regname(cn): 0}); st.pop(); continue
            ins = []
            for p, bits in con.items():
                if dirs.get(p) != 'input': continue
                if t == 'TRELLIS_DPR16X4' and not p.startswith('RAD'): continue
                ins += [x for x in bits if isinstance(x, int)]
            need = [x for x in ins if x not in memo and x not in open_]
            if need and b not in open_:
                open_.add(b); st += need; continue      # (a loop through a pass-through cell ends where it closes)
            ins = [x for x in ins if x in memo]
            add = 1 if t in LUTS else 0
            lv = 0; src = {}
            for x in ins:
                l, s = memo[x]
                lv = max(lv, l)
                for k, v in s.items(): src[k] = max(src.get(k, 0), v + add)
            lv += add
            if len(src) > KEEP: src = dict(sorted(src.items(), key=lambda kv: -kv[1])[:KEEP])
            memo[b] = (lv, src); st.pop()
        return memo[bit]

def main():
    a = sys.argv[1:]; marg = 0.5; n = 40; lim = 11.75; seeds = False; only = None; dirs = []
    while a:
        x = a.pop(0)
        if x == '-m': marg = float(a.pop(0))
        elif x == '-n': n = int(a.pop(0))
        elif x == '-limit': lim = float(a.pop(0))
        elif x == '-s': seeds = True
        elif x == '-e': only = a.pop(0)
        elif x == '-pack': return
        else: dirs.append(x)
    fam = collections.OrderedDict(); nseed = 0; per = []
    for d in dirs:
        net = Net(d)
        for f in sorted(glob.glob(d + '/report_*.json'), key=lambda f: int(re.findall(r'(\d+)\.json', f)[0])):
            r = json.load(open(f))
            if 'detailed_net_timings' not in r: continue
            nseed += 1; sd = os.path.basename(d) + ':' + re.findall(r'(\d+)\.json', f)[0]
            wp = None
            for cp in r['critical_paths']:
                if cp['from'] == cp['to'] and 'posedge' in cp['from']:
                    p = cp['path']; wp = (regname(p[-1]['to']['cell']), p)
            seen = {}; wa = 0
            for x in r['detailed_net_timings']:
                if 'posedge' not in x['event']: continue
                for e in x['endpoints']:
                    if 'posedge' not in e['event']: continue
                    t = max(e['delay']) + SETUP.get(e['port'], 0); wa = max(wa, t)
                    if t < lim - marg: continue
                    k = regname(e['cell']) + ('' if e['port'] in ('DI', 'M') else ' (%s)' % re.sub(r'\d+$', '', e['port']))
                    if k not in seen or t > seen[k][0]: seen[k] = (t, (e['cell'], e['port'], x['net'], x['driver']), net, regname(e['cell']))
            per.append((sd, wa, len(seen)))
            pw = 1000 / max(v['achieved'] for k, v in r['fmax'].items() if 'clk' in k)
            if abs(pw - wa) > 0.02: print('  (%s: the report says %.2f ns, the end points %.2f: a pin with a setup time this tool does not know)' % (sd, pw, wa))
            for k, (t, nn, nt, rn) in seen.items():
                fam.setdefault(k, []).append((t, sd, nn, nt, wp if wp and wp[0] == rn and abs(sum(h['delay'] for h in wp[1]) - t) < 0.02 else None))
    print('%d placements; limit %.2f ns; end points within %.2f ns of it' % (nseed, lim, marg))
    if seeds:
        for sd, wa, c in per: print('  %-28s worst %.2f ns, %d families inside the margin' % (sd, wa, c))
    rows = sorted(fam.items(), key=lambda kv: (-len(kv[1]), -max(x[0] for x in kv[1])))
    if only: rows = [r for r in rows if only in r[0]]
    print('%-44s %5s %6s %6s %3s %5s %5s  %s' % ('to', 'seeds', 'worst', 'mean', 'lev', 'logic', 'wire', 'from (the deepest ways in)'))
    for k, v in rows[:n]:
        t, sd, nn, nt, wp = max(v, key=lambda x: x[0])
        b = nt.bit(*nn)
        lv, src = nt.cone(b) if b is not None else (0, {})
        top = sorted(src.items(), key=lambda kv: -kv[1])
        fr = ', '.join('%s%s' % (s, '' if l == lv else ' (%d)' % l) for s, l in top[:7] if l >= lv - 1)
        logic = T_FF + T_LUT * lv
        print('%-44s %2d/%-2d %6.2f %6.2f %3d %5.2f %5.2f  %s' % (k[-44:], len(v), nseed, t, sum(x[0] for x in v) / len(v), lv, logic, t - logic, fr))
        for t, sd, nn, nt, wp in sorted(v, key=lambda x: -x[0]):
            if wp:
                p = wp[1]; wire = sum(h['delay'] for h in p if h['type'] == 'routing')
                print('      %s: the worst path, %.2f ns, %d levels, %.2f wire, from %s: %s' % (sd, t, sum(h['type'] == 'logic' for h in p), wire,
                      regname(p[0]['from']['cell']), ' | '.join('%s %.1f' % (regname(h.get('net', ''))[-24:], h['delay']) for h in p if h['type'] == 'routing')))
        if only: print('      ' + ' '.join('%s %.2f' % (sd.split('_')[-1], t) for t, sd, nn, nt, wp in v))

if __name__ == '__main__': main()
