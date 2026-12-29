#!/usr/bin/env python3
"""pincheck.py NAME UNPACKED.config: the pins of a bitstream of session A7, from the bitstream itself.

The .bit file is unpacked with ecpunpack; every pad whose I/O type is set is found in it, put to its ball
with Project Trellis' pad table, and compared with the pin table of the board (syn/adapter/base64_revc.lpf,
which is docs/ADAPTER_SPEC.md's table) and with the directions of the design's ports.  Then the step's own
rule: which groups of carrier pins may be driven.  (The unpacker prints the first name that fits the bits:
OUTPUT_SSTL18_II has the same bits as OUTPUT_LVCMOS33.)"""
import json, re, sys
name, cfg = sys.argv[1:3]
LPF = sys.argv[3] if len(sys.argv) > 3 else 'syn/adapter/base64_revc.lpf'      # a19: the IDE build's own table
raw = cfg.endswith('unpacked.config')
# the files of syn/carol/build.sh (carol68k_*) are the IDE build of row A19 under the name that is handed over: its rules
A19 = ('a19_1', 'carol68k_')
DB = '/opt/homebrew/share/trellis/database/ECP5/LFE5U-25F/iodb.json'
balls = json.load(open(DB))['packages']['CABGA256']
pad2ball = {(v['row'], v['col'], v['pio']): b for b, v in balls.items()}
rows = sorted({v['row'] for v in balls.values() if v['col'] in (0, 72)})

table = {}                                       # the board's pin table: port -> ball
for l in open(LPF):
    m = re.match(r'LOCATE COMP "([^"]+)" SITE "([^"]+)"', l)
    if m: table[m.group(1)] = m.group(2)
table['clk_25m'] = 'P6'
if name.startswith('a7_0c'):                     # the configuration flash's pins (Lattice's pin list; syn/a7/a7_0c_flash.lpf)
    table.update({'flash_cs_n': 'N8', 'flash_mosi': 'T8', 'flash_miso': 'T7'})
if name.startswith(('a7_0d', 'a7_0e', 'a7_0f', 'a7_0g', 'a7_0h')): # the card's data lines have names of their own in this design
    for i in range(4): table['sd_d%d' % i] = table.pop('sd_d[%d]' % i)
port_of = {b: p for p, b in table.items()}

used = {}                                        # ball -> set of directions in the bitstream
tile = None
for l in open(cfg):
    m = re.match(r'\.tile \w+_R(\d+)C(\d+):(\S+)', l)
    if m: tile = (int(m.group(1)), int(m.group(2)), m.group(3)); continue
    m = re.match(r'enum: PIO([A-D])\.BASE_TYPE (\S+)', l)
    if not m or m.group(2) == 'NONE': continue
    (r, c, t), pio = tile, m.group(1)
    if c in (0, 72) and r not in (0, 1, 50):     # left and right: a pad group takes rows r to r + 2
        key = (max(x for x in rows if x <= r), c, pio)
    else:                                        # top and bottom: pad B is in the next column
        # Pad B's tile also has the second half of a differential output's bits, and a plain output on B
        # fits that name too; pad A itself is switched on in its own tile, which is the one that counts.
        if pio == 'A' and re.search(r'PI[CO][TB]1$', t): continue
        key = (0 if r <= 1 else 50, c - (pio == 'B'), pio)
    used.setdefault(pad2ball.get(key, 'pad %s' % (key,)), set()).add(m.group(2).split('_')[0])

net = json.load(open('/'.join(cfg.split('/')[:-1]) + '/net.json'))
top = next(m for m in net['modules'].values() if int(m['attributes'].get('top', '0'), 2))
want, level = {}, {}
drv = {}
for c in top['cells'].values():
    if c['type'] in ('OB', 'OBZ', 'BB', 'TRELLIS_IO'):
        pad = c['connections'].get('B', c['connections'].get('O'))
        src = c['connections'].get('I')
        if pad and src: drv[pad[0]] = src[0]
for p, v in top['ports'].items():
    for i, b in enumerate(v['bits']):
        q = p if len(v['bits']) == 1 else '%s[%d]' % (p, i + v.get('offset', 0))
        want[q] = {'input': 'INPUT', 'output': 'OUTPUT', 'inout': 'BIDIR'}[v['direction']]
        level[q] = drv.get(b, b)

bad = []
# a two-way pin must have an output enable that is not constant (a port that the RTL only ever sets to
# 1'bz has no such cell: the router makes it an output that is constantly low)
en = {}
for c in top['cells'].values():
    if c['type'] in ('OBZ', 'BB', 'TRELLIS_IO', '$_TBUF_'):
        n = c['connections']; pad, t = n.get('Y', n.get('B', n.get('O'))), n.get('E', n.get('T'))
        if pad and t: en[pad[0]] = t[0]
for p, v in top['ports'].items():
    if v['direction'] != 'inout': continue
    for i, b in enumerate(v['bits']):
        if name.startswith('a7_0f') and p == 'sd_clk': continue     # 0f: always driven, and read back from the pin
        if en.get(b, '0') in ('0', '1', 'x', 'z'): bad.append('%s[%d]: a two-way pin without an output enable' % (p, i))
for p, d in sorted(want.items()):
    b = table.get(p)
    if b is None: bad.append('%s is not in the pin table' % p); continue
    u = used.get(b, set())
    # the unpacker's names for a two-way pad are ambiguous (its bits also fit an output's and an input's
    # names); the router's own file has the exact name, and build.sh checks both files
    if d == 'BIDIR' and raw and u & {'BIDIR', 'OUTPUT'}: continue
    # a19: an output without a pull resistor on a bottom pad (flash_mosi, T8) has the bits the unpacker
    # prints as BIDIR_LVCMOS18; the router's own file, checked first, says OUTPUT_LVCMOS33
    if d == 'OUTPUT' and raw and name.startswith(A19) and u == {'BIDIR'}: continue
    if u != {d}: bad.append('%s (ball %s): %s in the bitstream, %s wanted' % (p, b, used.get(b), d))
for b, d in sorted(used.items()):
    if port_of.get(b) not in want: bad.append('ball %s (%s) is %s but the design does not have it' % (b, port_of.get(b), d))

own = ('sdram_', 'led_') + (('sd_', 'flash_') if name.startswith(('a7_0c', 'a7_0d', 'a7_0e', 'a7_0f', 'a7_0g', 'a7_0h', 'a7_0i') + A19) else ())
module = lambda p: p.startswith(own) or p in ('uart_tx', 'clk_25m')
driven = sorted(p for b, d in used.items() for p in [port_of.get(b, b)] if d != {'INPUT'} and not module(p))
inputs = sorted(p for b, d in used.items() for p in [port_of.get(b, b)] if d == {'INPUT'} and not module(p))
if name.startswith('a7_0') and (driven or inputs): bad.append('carrier pins in use')
if name.startswith(('a7_0d', 'a7_0e', 'a7_0g')):  # the card: clock, data in and chip select are outputs, the other three lines inputs
    for p, d in (('sd_clk', 'OUTPUT'), ('sd_cmd', 'OUTPUT'), ('sd_d3', 'OUTPUT'), ('sd_d0', 'INPUT'), ('sd_d1', 'INPUT'), ('sd_d2', 'INPUT')):
        if want.get(p) != d: bad.append('%s is not an %s' % (p, d.lower()))
if name.startswith('a7_0h'):                     # (D2) the card's own mode, read only: the clock is an output, the command line two-way, ALL FOUR DATA LINES INPUTS
    for p, d in (('sd_clk', 'OUTPUT'), ('sd_cmd', 'BIDIR'), ('sd_d0', 'INPUT'), ('sd_d1', 'INPUT'), ('sd_d2', 'INPUT'), ('sd_d3', 'INPUT')):
        if want.get(p) != d: bad.append('%s is not %s' % (p, d.lower()))
if name.startswith('a7_0i'):                     # (S4) the card's own mode with writes: the clock is an output, the command line and ALL FOUR DATA LINES two-way
    for q, d in (('sd_clk', 'OUTPUT'), ('sd_cmd', 'BIDIR'), ('sd_d[0]', 'BIDIR'), ('sd_d[1]', 'BIDIR'), ('sd_d[2]', 'BIDIR'), ('sd_d[3]', 'BIDIR')):
        if want.get(q) != d: bad.append('%s is not %s' % (q, d.lower()))
if name.startswith('a7_0f'):                     # as 0d, but the clock's pin is also read (a two-way pad that is always driven)
    for p, d in (('sd_clk', 'BIDIR'), ('sd_cmd', 'OUTPUT'), ('sd_d3', 'OUTPUT'), ('sd_d0', 'INPUT'), ('sd_d1', 'INPUT'), ('sd_d2', 'INPUT')):
        if want.get(p) != d: bad.append('%s is not %s' % (p, d.lower()))
if name.startswith('a7_0c') and (want.get('flash_miso') != 'INPUT' or want.get('flash_cs_n') != 'BIDIR' or want.get('flash_mosi') != 'BIDIR'):
    bad.append('the flash pins: chip select and data in must be two-way (let go between readings), data out an input')
if name.startswith(('a7_1', 'a7_2', 'fast_sdram')):
    sw = [p for p in want if p.startswith('cbt_oe')]
    if len(sw) != 5 or any(level[p] != '1' for p in sw): bad.append('bus switches not constantly off: %s' % {p: level[p] for p in sw})
    if any(p.startswith(('cpu_a[', 'cpu_d[', 'cpu_as', 'cpu_uds', 'cpu_lds', 'cpu_rw', 'cfgout')) for p in driven):
        bad.append('an address, data or strobe pin is driven')
if name.startswith('a7_2') and (set(driven) != set(sw) | {'cpu_bg_n'} or level['cpu_bg_n'] != '1' or inputs != ['clk_12x']):
    bad.append('step 2 uses other carrier pins than the switches, BG and the clock')
# (F1) the memory test of a test speed (rtl/fast/fast_sdram.v): as step 2, and 7M is read too (the PLL's reference follows it)
if name.startswith('fast_sdram') and (set(driven) != set(sw) | {'cpu_bg_n'} or level['cpu_bg_n'] != '1' or inputs != ['clk_12x', 'clk_7m']):
    bad.append('the memory test of a test speed uses other carrier pins than the switches, BG and the two clocks')
ide = name.startswith(A19)                          # the IDE build: the SD socket in SPI mode and the configuration flash
if name.startswith(('a7_3', 'a10_1', 'a16_1') + A19):  # everything the board's table has, but for the 25 MHz oscillator and the SD socket
    left = sorted(p for p in table if p not in want and (ide or not p.startswith('sd_')) and p != 'clk_25m')
    if left: bad.append('not in the design: %s' % ' '.join(left))
    sw = [p for p in want if p.startswith('cbt_oe')]
    if len(sw) != 5 or any(level[p] in ('0', '1') for p in sw): bad.append('a bus switch is constant: %s' % {p: level[p] for p in sw})
    if (level['cfgout_n'] == '1') != (name == 'a7_3_plain'): bad.append('cfgout_n: %s' % level['cfgout_n'])
    if not ide and (any(want[p] != 'INPUT' for p in want if p == 'sd_cmd' or p.startswith('sd_d[')) or level['sd_clk'] != '0'): bad.append('the SD socket is driven')
    if ide:                                              # (revision 12) the card's own mode: the clock out, the command line and the four data lines two-way
        io = {q: want.get(q) for q in ('sd_clk', 'sd_cmd', 'sd_d[0]', 'sd_d[1]', 'sd_d[2]', 'sd_d[3]', 'flash_cs_n', 'flash_mosi', 'flash_miso')}
        if io != {'sd_clk': 'OUTPUT', 'sd_cmd': 'BIDIR', 'sd_d[0]': 'BIDIR', 'sd_d[1]': 'BIDIR', 'sd_d[2]': 'BIDIR', 'sd_d[3]': 'BIDIR',
                  'flash_cs_n': 'OUTPUT', 'flash_mosi': 'OUTPUT', 'flash_miso': 'INPUT'}: bad.append('the SD socket or the flash: %s' % io)
        if 'sd_cs_n' in want: bad.append('the design has a chip select for the card (revision 11 and before)')
        if any(level[q] in ('0', '1') for q in ('sd_clk', 'flash_cs_n', 'flash_mosi')): bad.append('an SD or flash output is constant')
        if (table.get('sd_cmd'), table.get('sd_d[0]'), table.get('sd_d[1]'), table.get('sd_d[2]'), table.get('sd_d[3]')) != ('H12', 'K12', 'L12', 'F12', 'G12'): bad.append('the card\'s lines are not at H12, K12, L12, F12, G12')
        if (table.get('flash_cs_n'), table.get('flash_mosi'), table.get('flash_miso')) != ('N8', 'T8', 'T7'): bad.append('flash pins not at N8, T8, T7')
        if not any(c['type'] == 'USRMCLK' for c in top['cells'].values()): bad.append('no USRMCLK: the flash has no clock')
    if level['uart_tx'] in ('0', '1'): bad.append('the debug channel does not reach uart_tx')
print('%s: %d pins used (%d of the module, %d of the carrier), %d of the carrier\'s pins not used' % (
    name, len(used), sum(module(port_of.get(b, b)) for b in used), len(driven) + len(inputs),
    sum(not module(p) for p in table) - len(driven) - len(inputs)))
print('carrier pins driven: %s' % (' '.join(driven) or 'none'))
print('carrier pins read:   %s' % (' '.join(inputs) or 'none'))
for b in bad: print('BAD: ' + b)
print('pins ok' if not bad else 'PINS WRONG')
sys.exit(1 if bad else 0)
