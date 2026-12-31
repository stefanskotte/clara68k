#!/usr/bin/env python3
"""syn/softice/pincheck.py NAME CONFIG PINS.lpf [ROUTER.log]: the pins of a file for the SoftIce module (session SI1).

Written for this project, after syn/a7/pincheck.py (the present module's check).  NO SOFTICE BOARD EXISTS.

CONFIG is the router's own text file (sN.config) or the bitstream unpacked again by ecpunpack
(unpacked.config); net.json of the same directory is the design.  Every pad whose I/O type is set is put to
its ball with Project Trellis' pad table of the LFE5UM-45F in the CABGA381 package and compared with the
module's pin file and with what the design does at that port.  Then the rules of this design at this board
(docs/SOFTICE.md section 2): the pins that must rest, the level of mcu_miso, the lights, the flash, the
memory's pins and the debug channel.

The pads' directions cannot tell two outputs apart.  So with ROUTER.log (the router's log of that placement)
every port is also followed by name: the log says which pad cell each port's buffer was put to, the pad table
says which ball that is, and it must be the pin file's ball for that port, for all 170."""
import json, re, sys
name, cfg, LPF = sys.argv[1:4]
LOG = sys.argv[4] if len(sys.argv) > 4 else None
raw = cfg.endswith('unpacked.config')
DB = '/opt/homebrew/share/trellis/database/ECP5/LFE5UM-45F/iodb.json'
balls = json.load(open(DB))['packages']['CABGA381']
pad2ball = {(v['row'], v['col'], v['pio']): b for b, v in balls.items()}
CMAX = max(v['col'] for v in balls.values()); RMAX = max(v['row'] for v in balls.values())
rows = sorted({v['row'] for v in balls.values() if v['col'] in (0, CMAX)})

table, lpf_set = {}, {}
for l in open(LPF):
    m = re.match(r'LOCATE COMP "([^"]+)" SITE "([^"]+)"', l)
    if m: table[m.group(1)] = m.group(2)
    m = re.match(r'IOBUF PORT "([^"]+)" (.*);', l)
    if m: lpf_set[m.group(1)] = dict(x.split('=') for x in m.group(2).split() if '=' in x)
port_of = {b: p for p, b in table.items()}

used = {}                                        # ball -> set of directions in the file
tile = None
for l in open(cfg):
    m = re.match(r'\.tile \w+_R(\d+)C(\d+):(\S+)', l)
    if m: tile = (int(m.group(1)), int(m.group(2)), m.group(3)); continue
    m = re.match(r'enum: PIO([A-D])\.BASE_TYPE (\S+)', l)
    if not m or m.group(2) == 'NONE': continue
    (r, c, t), pio = tile, m.group(1)
    if c in (0, CMAX) and r not in (0, 1, RMAX):  # left and right: a pad group takes rows r to r + 2
        key = (max(x for x in rows if x <= r), c, pio)
    else:                                        # top and bottom: pad B is in the next column
        if pio == 'A' and re.search(r'PI[CO][TB]1$', t): continue
        key = (0 if r <= 1 else RMAX, c - (pio == 'B'), pio)
    used.setdefault(pad2ball.get(key, 'pad %s' % (key,)), set()).add(m.group(2).split('_')[0])

net = json.load(open('/'.join(cfg.split('/')[:-1]) + '/net.json'))
top = next(m for m in net['modules'].values() if int(m['attributes'].get('top', '0'), 2))
kind, drv, en = {}, {}, {}                       # by the pad's net: what the buffer does, what drives it, its enable
for c in top['cells'].values():
    n = c['connections']
    if c['type'] == 'TRELLIS_IO':                # the synthesis' form of an IB, OB or BB written in the source
        pad = n['B'][0]; kind[pad] = c['parameters'].get('DIR', 'BIDIR')
        if 'I' in n: drv[pad] = n['I'][0]
        if 'T' in n: en[pad] = n['T'][0]
    if c['type'] == '$_TBUF_':                   # a two-way pin written as a driver with an enable
        pad = n['Y'][0]; kind[pad] = 'BIDIR'; drv[pad] = n['A'][0]; en[pad] = n['E'][0]
want, level, bad = {}, {}, []
for p, v in top['ports'].items():
    for i, b in enumerate(v['bits']):
        q = p if len(v['bits']) == 1 else '%s[%d]' % (p, i + v.get('offset', 0))
        k = None if isinstance(b, str) else kind.get(b)
        want[q] = k or {'input': 'INPUT', 'output': 'OUTPUT', 'inout': 'BIDIR'}[v['direction']]
        level[q] = b if isinstance(b, str) else drv.get(b, b)
        if isinstance(b, str) and v['direction'] == 'inout': want[q] = 'BIDIR'       # a constant: the router keeps the two-way pad (the rules below say where one may be)
        elif v['direction'] == 'inout' and not k: bad.append('%s: a two-way port without a buffer cell of its own' % q)
        if k == 'BIDIR' and en.get(b, '0') in ('0', '1', 'x', 'z'): bad.append('%s: a two-way pin without an output enable' % q)

for p, d in sorted(want.items()):
    b = table.get(p)
    if b is None: bad.append('%s is not in the pin file' % p); continue
    u = used.get(b, set())
    # The unpacker prints the first name that fits the bits, so its names are not exact (an input with a pull
    # resistor comes out as two-way or as an output, LVDS as another differential type): of the unpacked file
    # only WHICH pads are in use is compared.  The directions are checked in the router's own file, which
    # build.sh checks first; ecppack makes the bitstream from that file.
    if raw and u: continue
    if u != {d}: bad.append('%s (ball %s): %s in the file, %s wanted' % (p, b, sorted(u) or 'nothing', d))
# the second pad of a differential pair (the pad that follows: A to B, C to D) belongs to its port
pair = {}
for q, st in lpf_set.items():
    if st.get('IO_TYPE') in ('LVDS', 'LVCMOS33D') and q in table:
        v = balls[table[q]]
        pair[pad2ball.get((v['row'], v['col'], chr(ord(v['pio']) + 1)))] = q
for b, d in sorted(used.items()):
    if port_of.get(b) not in want and not (raw and b in pair): bad.append('ball %s (%s) is %s but the design does not have it' % (b, port_of.get(b), sorted(d)))
left = sorted(p for p in table if p not in want)
if left: bad.append('in the pin file and not in the design: %s' % ' '.join(left))

# by name: the router's own word for where each port's buffer went
if LOG:
    bit2port = {}
    for p, v in top['ports'].items():
        for i, b in enumerate(v['bits']):
            if not isinstance(b, str): bit2port[b] = p if len(v['bits']) == 1 else '%s[%d]' % (p, i + v.get('offset', 0))
    cell2port = {cn: bit2port.get(c['connections']['B'][0]) for cn, c in top['cells'].items() if c['type'] == 'TRELLIS_IO'}
    at = {(v['col'], v['row'], v['pio']): b for b, v in balls.items()}
    seen = set()
    for l in open(LOG):
        m = re.match(r"Info: pin '(.+)' constrained to Bel 'X(\d+)/Y(\d+)/PIO([A-D])'", l)
        if not m: continue
        c = m.group(1)
        p = c[:-6] if c.endswith('$tr_io') else cell2port.get(c)
        b = at.get((int(m.group(2)), int(m.group(3)), m.group(4)))
        if p not in table: bad.append('the router placed %s, which is no port of the pin file' % c); continue
        seen.add(p)
        if b != table[p]: bad.append('%s: the router put it to ball %s, the pin file says %s' % (p, b, table[p]))
    miss = sorted(set(want) - seen)
    if miss: bad.append('ports the router\'s log does not place: %s' % ' '.join(miss))
    print('%s: %d ports followed by name to their balls' % (name, len(seen)))

# the rules of this design on this board
def const(p, v):
    if level.get(p) != v: bad.append('%s is not constantly %s (%s)' % (p, 'high' if v == '1' else 'low', level.get(p)))
def is_in(p):
    if want.get(p) != 'INPUT': bad.append('%s is not an input (%s)' % (p, want.get(p)))
def moves(p, d):
    if want.get(p) != d or (d != 'INPUT' and level.get(p) in ('0', '1', 'x', 'z')): bad.append('%s: %s wanted, not constant (%s, %s)' % (p, d, want.get(p), level.get(p)))
const('mcu_miso', '1')                           # low would call the microcontroller
for p in ('mcu_cs_n', 'mcu_mosi', 'mcu_sck', 'wl_cmd', 'wl_d[0]', 'wl_d[1]', 'wl_d[2]', 'wl_d[3]', 'aux_rx_p', 'exp[2]', 'exp[3]', 'clk_25m'): is_in(p)
for p in ['hd_clk', 'hd_de', 'hd_hs', 'hd_vs', 'wl_clk', 'aux_tx_p'] + ['hd_d[%d]' % i for i in range(12)]: const(p, '0')
for p in ('led_r', 'led_g', 'led_b', 'fl_cs_n', 'fl_d[0]', 'exp[0]', 'sd_clk', 'sdram_clk', 'sdram_ras_n', 'sdram_cas_n', 'sdram_we_n'): moves(p, 'OUTPUT')
for p in ('fl_d[1]', 'exp[1]', 'clk_12x', 'clk_7m'): moves(p, 'INPUT')
for p in ['sd_cmd'] + ['sd_d[%d]' % i for i in range(4)]: moves(p, 'BIDIR')
const('sdram_cke', '1'); const('sdram_cs_n', '0')
m16 = name.endswith('_m16')                      # the first form: the present controller on the lower half of the data lines
for i in range(32):
    p = 'sdram_dq[%d]' % i
    if m16 and i >= 16: const(p, '0')
    else: moves(p, 'BIDIR')
for i in range(4):
    p = 'sdram_dqm[%d]' % i
    if m16 and i >= 2: const(p, '1')
    else: moves(p, 'OUTPUT')
if not any(c['type'] == 'USRMCLK' for c in top['cells'].values()): bad.append('no USRMCLK: the flash has no clock')
if lpf_set.get('exp[1]', {}).get('PULLMODE') != 'UP': bad.append('exp[1] (the debug channel\'s input) is not pulled up in the build\'s pin file')
if any('MASTER_SPI_PORT' in l for l in open(LPF)): bad.append('MASTER_SPI_PORT is in the pin file')
print('%s: %d pads in use, %d ports of the design, %d balls in the pin file' % (name, len(used), len(want), len(table)))
for b in bad: print('BAD: ' + b)
print('pins ok' if not bad else 'PINS WRONG')
sys.exit(1 if bad else 0)
