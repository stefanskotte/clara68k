#!/usr/bin/env python3
"""idcheck.py NAME yosys.log: what a hand-over file of syn/carol/build.sh is, read from the synthesis' own log.

The name of a file says its processor, whether it has the FPU and the SDRAM's read edge
(carol68k_030_fpu_rise).  The log of the synthesis that made the netlist says what was really built: Yosys
writes the parameters of every module it derives, among them the two numbers the debug channel prints
(b64_dbg's ID and BUILD: `id=` and `b=` on the serial line), the bus timing pair that reached the grid
(b64_grid's PHASE_OFS and DTACK_LAT) and the read edge that reached the SDRAM controller, and it names every
module that is in the design.  This program compares the two and fails on any difference, so that a file
whose name says one thing and whose netlist is another cannot be packed or handed over.  The expected pair
is syn/busdef.sh's (WANT_OFS, WANT_LAT): it is read from there, not repeated here.
Prints one line that begins with `id ok` and exits 0, or says what differs and exits 1."""
import re, sys
name, log = sys.argv[1:3]
m = re.fullmatch(r'carol68k_(030|020)_(fpu|nofpu)_(rise|fall)', name)
if not m: sys.exit('idcheck: %s is not a name of a hand-over file' % name)
cpu, fpu, edge = m.groups()
want = dict(re.findall(r'WANT_(OFS|LAT)=(\d+)', open('syn/busdef.sh').read()))
ofs, lat = int(want['OFS']), int(want['LAT'])

def num(s):                                   # a parameter as Yosys writes it: 12, 4'0001, 16'0001001111000100
    return int(s.split("'")[1], 2) if "'" in s else int(s)
mods, cur = {}, None                          # module -> list of its derivations' parameters
for l in open(log, errors='replace'):
    d = re.search(r"derive mode using pre-parsed AST for module `\\(\w+)'", l)
    if d: cur = {}; mods.setdefault(d.group(1), []).append(cur); continue
    p = re.match(r'Parameter \\(\w+) = (\S+)$', l)
    if p and cur is not None:
        try: cur[p.group(1)] = num(p.group(2))
        except ValueError: pass
        continue
    cur = None
bad = []
def one(mod):
    if len(mods.get(mod, [])) != 1: bad.append('%s is in the design %d times, not once' % (mod, len(mods.get(mod, [])))); return {}
    return mods[mod][0]
dbg, grid, sd = one('b64_dbg'), one('b64_grid'), one('b64_sdram')
e = 1 if edge == 'rise' else 0
ID = ofs << 12 | lat << 8 | 3 << 6 | e << 5 | 0 << 4 | 4          # b64_top.v: pair, IPL_SETTLE 3, edge, not PLAIN, 12x
B = 10 << 4 | (2 if cpu == '030' else 0) | (1 if fpu == 'fpu' else 0)   # revision 10 (the one design: D2's disk, R1's Chip RAM, X1's repair), processor, FPU
for what, got, exp, f in (('id', dbg.get('ID'), ID, '%04X'), ('b', dbg.get('BUILD'), B, '%02X'),
                          ('PHASE_OFS', grid.get('PHASE_OFS'), ofs, '%d'), ('DTACK_LAT', grid.get('DTACK_LAT'), lat, '%d'),
                          ('MUL', grid.get('MUL'), 12, '%d'), ('the SDRAM read edge', sd.get('RD_EDGE'), e, '%d')):
    if got != exp: bad.append('%s is %s, not %s' % (what, 'not in the log' if got is None else f % got, f % exp))
text = open(log, errors='replace').read()
def has(mod): return re.search(r'Generating RTLIL representation for module `(\$paramod\S*)?\\%s\'' % mod, text) is not None
for mod, must in (('cr030_mmu', cpu == '030'), ('cr_mmu', cpu == '030'), ('cr_fpu', fpu == 'fpu'), ('b64_ide', True)):
    if has(mod) != must: bad.append('%s is %s the design' % (mod, 'not in' if must else 'in'))
if bad: sys.exit('idcheck: %s IS NOT WHAT ITS NAME SAYS: %s' % (name, '; '.join(bad)))
print('id ok: %s id=%04X b=%02X (PHASE_OFS %d, DTACK_LAT %d, 12x, SDRAM read edge %s; %s; %s; the IDE board)' % (
    name, ID, B, ofs, lat, 'rising' if e else 'falling', 'the 68030 with its MMU' if cpu == '030' else 'the 68020',
    'the FPU' if fpu == 'fpu' else 'no FPU'))
