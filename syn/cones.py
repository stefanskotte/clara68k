#!/usr/bin/env python3
"""The shortest mapping of every register's input cone, each mapped on its own.

  syn/cones.py PRE.json MODULE OUTDIR [-w 600] [-n 40] [-only text] [-bits]

In the mapped netlist of the whole design most cones are as deep as the deepest one, because the
mapper (abc9) lengthens everything that has room in order to save cells.  That hides which cones
have to be deep.  This tool cuts the netlist before mapping (PRE.json: synth_ecp5 up to its
map_luts step, written as JSON) into one small module per register, maps each alone, and ranks them
by what cannot be shorter than that without a change of the logic.  -only: registers whose name and pin
hold the text; -bits: every bit on its own.

Delay scale: the cells' own pin delays, and the wire delay given with -w in front of every LUT
input (picoseconds; 600 is nearer to the routed result than the 300 of synth_ecp5).
"""
import json, sys, re, subprocess, os

STOP = ('TRELLIS_FF', 'TRELLIS_DPR16X4', 'DP16KD', 'MULT18X18D', 'EHXPLLL', 'DCCA')
CLKS = ('CLK', 'CLKA', 'CLKB', 'CLK0', 'CLK1', 'CLK2', 'CLK3', 'WCK')

def main():
    a = sys.argv[1:]; w = 600; n = 40; only = None; bits = False; pos = []
    while a:
        x = a.pop(0)
        if x == '-w': w = int(a.pop(0))
        elif x == '-n': n = int(a.pop(0))
        elif x == '-only': only = a.pop(0)
        elif x == '-bits': bits = True
        else: pos.append(x)
    src, modname, out = pos
    os.makedirs(out, exist_ok=True)
    mods = json.load(open(src))['modules']; m = mods[modname]
    name = {}
    for nn, v in m['netnames'].items():
        for i, b in enumerate(v['bits']):
            if isinstance(b, int) and (b not in name or (v.get('hide_name', 0) == 0 and (len(nn) < len(name[b][0]) or name[b][2]))):
                name[b] = (nn, i, v.get('hide_name', 0))
    drv, cells = {}, m['cells']
    comb = lambda c: c['type'].startswith('$_') or c['type'] in ('CCU2C', 'LUT4', 'PFUMX', 'L6MUX21')
    for cn, c in cells.items():
        if not comb(c): continue
        for p, bs in c['connections'].items():
            if c['port_directions'][p] == 'output':
                for b in bs:
                    if isinstance(b, int): drv[b] = cn
    groups = {}
    for cn, c in cells.items():
        if comb(c): continue
        ins = [(p, b) for p, bs in c['connections'].items() if c['port_directions'].get(p) == 'input' and p not in CLKS
               for b in bs if isinstance(b, int)]
        if c['type'] == 'TRELLIS_FF':
            q = c['connections']['Q'][0]; g = (name[q][0] + ('[%d]' % name[q][1] if bits else '')) if q in name else cn
        else: g = re.sub(r'\.\d+\.\d+$', '', cn) + '(' + c['type'][:5] + ')'
        for p, b in ins: groups.setdefault(g + '.' + (p if c['type'] == 'TRELLIS_FF' else 'in'), set()).add(b)
    for pn, p in m['ports'].items():
        if p['direction'] == 'output': groups.setdefault('port ' + pn, set()).update(b for b in p['bits'] if isinstance(b, int))
    new, label = {}, {}
    for g, ends in sorted(groups.items()):
        if only and only not in g: continue
        use, cut, seen = {}, set(), set(); st = list(ends)
        while st:
            b = st.pop()
            if b in seen: continue
            seen.add(b)
            if b not in drv: cut.add(b); continue
            cn = drv[b]
            if cn in use: continue
            c = cells[cn]; use[cn] = c
            for p, bs in c['connections'].items():
                if c['port_directions'][p] == 'input': st += [x for x in bs if isinstance(x, int)]
        ends = sorted(b for b in ends if b in drv)
        if not ends: continue
        mn = 'cone%d' % len(new); label[mn] = (g, {b: '%s[%d]' % name[b][:2] if b in name else str(b) for b in seen}, len(cut))
        new[mn] = {'attributes': {}, 'ports': {'i': {'direction': 'input', 'bits': sorted(cut)}, 'o': {'direction': 'output', 'bits': ends}},
                   'cells': use, 'netnames': {}}
    json.dump({'creator': 'cones', 'modules': new}, open(out + '/cones.json', 'w'))
    subprocess.run(['yowasp-yosys', '-q', '-l', out + '/cones.log', '-p',
        'read_verilog -lib -specify +/lattice/cells_sim_ecp5.v +/lattice/cells_bb_ecp5.v; read_json %s/cones.json; '
        'abc9 -W %d; clean; techmap -map +/lattice/cells_map_trellis.v; opt_lut_ins -tech lattice; clean; select cone*; write_json -selected %s/mapped.json' % (out, w, out)], check=True)
    mp = json.load(open(out + '/mapped.json'))['modules']
    W = w / 1000.0
    lut = {'A': .141, 'B': .275, 'C': .379, 'D': .379}
    res = []
    for mn, (g, nm, cuts) in label.items():
        c = mp[mn]['cells']; d = {}
        for cn, x in c.items():
            for p, bs in x['connections'].items():
                if x['port_directions'][p] == 'output':
                    for b in bs:
                        if isinstance(b, int): d[b] = (x, p)
        memo = {}
        def at(b):
            if b not in d: return (0.0, 0)
            if b in memo: return memo[b]
            memo[b] = (0.0, 0)
            x, o = d[b]; t = x['type']; best = (-1, 0)
            for p, bs in x['connections'].items():
                if x['port_directions'][p] != 'input': continue
                for y in bs:
                    if not isinstance(y, int): continue
                    q, l = at(y)
                    if t == 'LUT4': q += W + lut[p]; l += 1
                    elif t == 'PFUMX': q += .098 if p != 'C0' else W + .151
                    elif t == 'L6MUX21': q += .140 if p != 'SD' else W + .148
                    elif t == 'CCU2C':
                        if p == 'CIN': q += .043 if o == 'COUT' else .273
                        else: q += W + (.216 if o == 'COUT' else .33); l += 1
                    best = max(best, (q, l))
            memo[b] = best if best[0] >= 0 else (0.0, 0)
            return memo[b]
        po = mp[mn]['ports']['o']['bits']
        t = max((at(b) if isinstance(b, int) else (0, 0)) for b in po)
        res.append((t[0], t[1], g, cuts, len(po), sum(x['type'] == 'LUT4' for x in c.values())))
    print('%d cones of %s, each mapped alone (wire %d ps)' % (len(res), modname, w))
    print('%6s %3s %6s %5s %5s  %s' % ('delay', 'lv', 'inputs', 'bits', 'LUT4', 'register and pin'))
    for r in sorted(res, reverse=True)[:n]: print('%6.2f %3d %6d %5d %5d  %s' % (r[0], r[1], r[3], r[4], r[5], r[2]))

sys.setrecursionlimit(100000)
main()
