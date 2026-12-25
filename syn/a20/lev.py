#!/usr/bin/env python3
"""How many lookup tables lie between registers in a netlist, before place and route.

  syn/a20/lev.py DIR[/net.json] END [FROM ...]

END: a part of a register's name (u_dc.st, u_ic.i_ack); every register (and memory) whose name holds it is an end
point, with each of its pins (the data input, CE, LSR, a memory's address and data pins).  Printed for each: the
deepest way in, and the deepest way in from every register whose name holds one of the FROM texts.  It is a
count in the mapped netlist (syn/a20/fam.py's cone), for comparing two forms of a piece of logic in a minute,
before sixteen placements are spent on it.
"""
import sys, os, re, collections
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import fam
d = sys.argv[1]; d = os.path.dirname(d) if d.endswith('.json') else d
end = sys.argv[2]; frm = sys.argv[3:]
fam.KEEP = 100000
net = fam.Net(d)
rows = collections.OrderedDict()
for cn, t, con, dirs in net.cells:
    if end not in cn or t in fam.LUTS or t in fam.PASS: continue
    for p, bits in con.items():
        if dirs.get(p) != 'input' or p in ('CLK', 'CLKA', 'CLKB', 'WCK'): continue
        for b in bits:
            if not isinstance(b, int): continue
            lv, src = net.cone(b)
            k = fam.regname(cn) + ('' if p == 'DI' else ' (%s)' % re.sub(r'\d+$', '', p))
            r = rows.setdefault(k, [0, {}])
            r[0] = max(r[0], lv)
            for s, l in src.items():
                for f in frm:
                    if f in s: r[1][f] = max(r[1].get(f, 0), l)
for k, (lv, fr) in rows.items():
    print('%-40s %2d levels%s' % (k[-40:], lv, ''.join(';  from %s %d' % (f, fr[f]) if f in fr else ';  from %s -' % f for f in frm)))
