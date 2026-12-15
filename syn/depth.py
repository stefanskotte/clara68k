#!/usr/bin/env python3
"""Estimate the register-to-register path lengths of a synthesized ECP5 netlist (the JSON that
yosys writes) before place and route, and list the longest per end point.

  syn/depth.py build/syn/pnr_top.json [module] [-n 40] [-p name] [-abc]

The estimate is a count of logic levels turned into nanoseconds with one fixed cost per cell
type (routing included, taken from typical placed results of this design).  It is not a timing
analysis: it shows which groups of paths stand close behind the worst one, which the place and
route report (one path per seed) does not.  -p prints the path to end points whose name holds
the text.
"""
import json, sys, re, collections

COST = {'LUT4': 1.15, 'PFUMX': 0.25, 'L6MUX21': 0.55, 'TRELLIS_DPR16X4': 1.25, 'CCU2C': 0.07}
ROUTED = ('LUT4', 'TRELLIS_DPR16X4')   # cells whose inputs are routed nets (a wide mux follows its LUTs inside the slice)
CARRY_IN = 1.25            # entering a carry chain from a data input
START = {'TRELLIS_FF': 0.5, 'DP16KD': 5.8, 'MULT18X18D': 3.5, 'TRELLIS_DPR16X4': 0.0, 'PORT': 0.0}

# -abc: the delays the mapper (abc9) works with instead: the cells' own pin delays from the yosys
# Lattice library, 0.3 ns of wire in front of every LUT input (also the select of a wide mux),
# nothing for a register file read, every flip-flop, block RAM and multiplier output at time 0.
# This is the scale on which the mapper decides which paths it may make longer to save LUTs.
ABC = False
ABCCOST = {('LUT4', 'A'): .441, ('LUT4', 'B'): .575, ('LUT4', 'C'): .679, ('LUT4', 'D'): .679,
           ('PFUMX', 'ALUT'): .098, ('PFUMX', 'BLUT'): .098, ('PFUMX', 'C0'): .451,
           ('L6MUX21', 'D0'): .140, ('L6MUX21', 'D1'): .141, ('L6MUX21', 'SD'): .448,
           ('CCU2C', 'CIN', 'COUT'): .043, ('CCU2C', 'CIN', 'S'): .273,
           ('CCU2C', 'D', 'COUT'): .516, ('CCU2C', 'D', 'S'): .630}

def main():
    args = sys.argv[1:]
    n = 40; pat = None; pos = []
    while args:
        a = args.pop(0)
        if a == '-n': n = int(args.pop(0))
        elif a == '-abc': global ABC; ABC = True
        elif a == '-p': pat = args.pop(0)
        else: pos.append(a)
    j = json.load(open(pos[0]))
    mods = j['modules']
    name = pos[1] if len(pos) > 1 else max(mods, key=lambda m: len(mods[m]['cells']))
    m = mods[name]
    bitname = {}
    for nn, v in m['netnames'].items():
        for i, b in enumerate(v['bits']):
            if isinstance(b, int) and (b not in bitname or (v.get('hide_name', 0) == 0 and len(nn) < len(bitname[b]))):
                bitname[b] = '%s[%d]' % (nn, i) if len(v['bits']) > 1 else nn
    arr = {}; prev = {}                  # net bit -> arrival, (cell, from bit)
    comb = []                            # (cell name, type, input bits by port, output bits by port)
    ends = []                            # (end name, bit)
    for pn, p in m['ports'].items():
        for i, b in enumerate(p['bits']):
            if not isinstance(b, int): continue
            if p['direction'] == 'input': arr[b] = START['PORT']; prev[b] = ('port ' + pn, None)
            else: ends.append(('port %s[%d]' % (pn, i), b))
    drivers = {}
    for cn, c in m['cells'].items():
        t = c['type']; con = c['connections']; pd = c.get('port_directions', {})
        ins = {p: [b for b in bs if isinstance(b, int)] for p, bs in con.items() if pd.get(p) == 'input'}
        outs = {p: [b for b in bs if isinstance(b, int)] for p, bs in con.items() if pd.get(p) == 'output'}
        if t in ('LUT4', 'PFUMX', 'L6MUX21', 'CCU2C'):
            comb.append((cn, t, ins, outs))
            for p, bs in outs.items():
                for b in bs: drivers[b] = len(comb) - 1
        elif t == 'TRELLIS_DPR16X4':
            rd = {p: bs for p, bs in ins.items() if p.startswith('RAD')}
            comb.append((cn, t, rd, outs))
            for p, bs in outs.items():
                for b in bs: drivers[b] = len(comb) - 1
            for p, bs in ins.items():
                if not p.startswith('RAD') and p != 'WCK':
                    for b in bs: ends.append(('%s.%s' % (cn, p), b))
        else:
            st = 0.0 if ABC else START.get(t, 0.5)
            for p, bs in outs.items():
                for b in bs: arr[b] = st; prev[b] = ('%s %s.%s' % (t, cn, p), None)
            for p, bs in ins.items():
                if p in ('CLK', 'CLKA', 'CLKB', 'CLK0', 'CLK1', 'CLK2', 'CLK3'): continue
                for b in bs: ends.append(('%s.%s' % (cn, p), b))
    sys.setrecursionlimit(100000)
    busy = set()
    def at(b):
        if b in arr: return arr[b]
        if b not in drivers: arr[b] = 0.0; prev[b] = ('?', None); return 0.0
        if b in busy: return 0.0
        busy.add(b)
        cn, t, ins, outs = comb[drivers[b]]
        best = -1.0; bb = None
        for p, bs in ins.items():
            for x in bs:
                a = at(x)
                if ABC:
                    k = (t, p[:3] if t == 'TRELLIS_DPR16X4' else p)
                    if t == 'CCU2C': k = (t, 'CIN' if p == 'CIN' else 'D', 'COUT' if b in outs.get('COUT', []) else 'S')
                    a += ABCCOST.get(k, 0.0)
                elif t == 'CCU2C':
                    is_out_cout = b in outs.get('COUT', [])
                    a += COST['CCU2C'] if p == 'CIN' else CARRY_IN
                else:
                    a += COST[t]
                if a > best: best = a; bb = x
        busy.discard(b)
        arr[b] = max(best, 0.0); prev[b] = ('%s %s' % (t, cn), bb)
        return arr[b]
    res = []
    for en, b in ends: res.append((at(b), en, b))
    def group(en):
        s = re.sub(r'\[\d+\]', '', en)
        s = re.sub(r'_TRELLIS_FF_Q(_\d+)?', '', s)
        s = re.sub(r'\.\d+\.\d+', '', s)
        return s
    g = collections.OrderedDict()
    for a, en, b in sorted(res, reverse=True):
        k = group(en)
        if k not in g: g[k] = [a, en, b, 0]
        g[k][3] += 1
    print('module %s: %d end points; longest estimated paths by end point group' % (name, len(res)))
    for i, (k, (a, en, b, cnt)) in enumerate(g.items()):
        if i >= n: break
        # where the path starts
        x = b; hops = 0; carry = False
        while prev.get(x, (None, None))[1] is not None:
            t = prev[x][0].split()[0]
            if t in ROUTED: hops += 1
            if t == 'CCU2C' and not carry: hops += 1; carry = True
            x = prev[x][1]
        print('%6.2f  %2d lv  %-46s x%-3d from %s' % (a, hops, k[-46:], cnt, (bitname.get(x, '') + ' ' + prev.get(x, ('?',))[0])[:70]))
    if pat:
        for a, en, b in sorted(res, reverse=True):
            if pat in en:
                print('path to %s (%.2f):' % (en, a))
                x = b
                while x is not None:
                    c, nx = prev.get(x, ('?', None))
                    print('   %6.2f  %-40s %s' % (arr.get(x, 0), bitname.get(x, str(x))[-40:], c[-60:]))
                    x = nx
                break

main()
