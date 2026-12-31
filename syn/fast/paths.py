#!/usr/bin/env python3
"""paths.py REPORT MUL [memtest]: what is not the system clock's own logic in a placement of a test speed (F1).

The owner's rule for the test speeds (27 December 2026) lets the system clock's paths from register to register
be longer than the period.  It does not cover the rest, which this script takes from nextpnr's report
(--detailed-timing-report) and checks against the limit each has (docs/ADAPTER_SPEC.md 3.2 and 12.5):

  12x logic   the paths of the 12x clock (the grid in front of the PLL, the reference): 11.75 ns.  MUST.
  SDRAM pins  every register that drives or takes an SDRAM pin is in that pin's own cell: the 36 outputs
              (address, bank, masks, three command lines, sixteen data), the sixteen data enables and the sixteen
              data inputs.  Then no wire of the fabric stands between a register and its pin, the pins move
              together with the SDRAM's clock (made in such a cell as well), and the read window does not depend
              on the placement.  MUST: 36, 16 and 16 pin cells, and no timed net at an SDRAM pad itself.
  crossing    (not in the memory test) from the 12x clock into the system clock.  `m7` decides which edge of
              the system clock is step 0: its way r (the register's delay and the wire to the flip-flop that
              takes it) must leave the sample on the same side for the whole estimate of the PLL's and the
              tree's delay D, 2.75 to 4.75 ns: r below the window's late end plus 2.75 ns.  MUST.  The other
              crossings are levels through two flip-flops and are listed.
  other pins  the worst way from a pin to its first flip-flop and from a flip-flop to a pin (the Amiga side's
              registers are in the pins' cells too; what is listed is what is not): for comparison with 12x.

Exit status 1 if a MUST line fails.  `paths.py selftest REPORT MUL [memtest]`: each check is shown to fail on a
report that is changed for it."""
import json, re, sys

LATE = {16: 1.47, 20: 1.18, 22: 1.07}      # the late end of m7's window against the sampling edge, ns (3.2)
M7 = re.compile(r'(^|\.)m7(\b|$)')           # m7 by its net's name, or by the flip-flop that drives it (b64_clk.v)
M7D = re.compile(r'(^|\.)u_clk\.m7_TRELLIS_FF')
D_MIN = 2.75
CLK2Q = 0.52                               # a flip-flop's own delay as nextpnr has it, ns
PINS = (36, 16, 16)                        # the SDRAM's outputs, data enables and data inputs (syn/softice/paths.py sets its own)

def kind(ev):
    if not ev or '<async>' in ev: return 'async'
    return '12x' if 'clk_12x' in ev else 'sys'

def dly(e):
    d = e.get('delay', 0.0)
    return max(d) if isinstance(d, list) else d

def total(p): return sum(s.get('delay', 0.0) for s in p['path'])
def ends(p):
    a, b = p['path'][0]['from'], p['path'][-1]['to']
    return '%s.%s -> %s.%s' % (a.get('cell', '?'), a.get('port', '?'), b.get('cell', '?'), b.get('port', '?'))

PAD = re.compile(r'^(sdram_\w+(\[\d+\])?\$tr_io|(.*\.)?g_dq\[\d+\]\.u_bb)$')      # an SDRAM pad cell itself
IOL = re.compile(r'^(sdram_\w+(\[\d+\])?\$tr_io|(.*\.)?g_dq\[\d+\]\.u_bb)\$IOL$')  # ... and its pin cell's registers

def run(r, mul, memtest, out=print):
    T = 140.97 / mul
    bad = 0
    out('period %.2f ns (PAL), %dx' % (T, mul))
    seen = {}
    for p in r.get('critical_paths', []):
        k = (kind(p['from']), kind(p['to'])); d = total(p)
        if k not in seen or d > seen[k][0]: seen[k] = (d, p)
    if ('sys', 'sys') in seen:
        d, p = seen[('sys', 'sys')]
        out('system clock, register to register: %.2f ns, ratio %.3f (reported, not refused: the owner\'s rule)  %s' % (d, d / T, ends(p)))
    if ('12x', '12x') in seen:
        d, p = seen[('12x', '12x')]; ok = d <= 11.75; bad += not ok
        out('MUST 12x logic: %.2f ns of 11.75  %s  %s' % (d, 'ok' if ok else 'FAIL', ends(p)))
    else: out('MUST 12x logic: no path in the report  FAIL'); bad += 1
    # the SDRAM's pins
    tx, ts, inff, at_pad = set(), set(), set(), []
    cross, pins_in, pins_out = [], [], []
    for n in r.get('detailed_net_timings', []):
        drv, ev = n.get('driver', ''), n.get('event')
        if PAD.match(drv): at_pad.append('%s drives %s' % (drv, n.get('net')))
        if IOL.match(drv) and n.get('port') == 'INFF': inff.add(drv)
        for e in n.get('endpoints', []):
            c, port, d = e.get('cell', ''), e.get('port', ''), dly(e)
            if PAD.match(c): at_pad.append('%s.%s is driven by %s' % (c, port, drv))
            if IOL.match(c) and port == 'TXDATA0': tx.add(c)
            if IOL.match(c) and port == 'TSDATA0': ts.add(c)
            if kind(ev) == '12x' and kind(e.get('event')) == 'sys': cross.append((d, n.get('net', ''), c, port, e.get('event', ''), drv))
            if drv.endswith('$tr_io') and not PAD.match(drv) and kind(e.get('event')) != 'async': pins_in.append((d, drv, c, port))
            if c.endswith('$tr_io') and not PAD.match(c): pins_out.append((d, drv, c, port))
    ok = (len(tx), len(ts), len(inff)) == PINS and not at_pad; bad += not ok
    out('MUST SDRAM pins: %d outputs, %d data enables and %d data inputs registered in the pins\' own cells (%d, %d, %d), %d nets at a pad itself  %s' % (
        len(tx), len(ts), len(inff), PINS[0], PINS[1], PINS[2], len(at_pad), 'ok' if ok else 'FAIL'))
    for x in at_pad[:6]: out('     ' + x)
    # the crossing
    if not memtest:
        m7 = [x for x in cross if M7.search(x[1]) or M7D.search(x[5])]     # the net carries the name of the grid's port
        if not m7: out('MUST crossing m7: not found in the report  FAIL'); bad += 1
        lim = LATE[mul] + D_MIN
        for d, net, c, port, ev, _ in sorted(m7, reverse=True):
            rr = d + CLK2Q; ok = rr < lim; bad += not ok
            out('MUST crossing m7: wire %.2f ns, r %.2f ns, below %.2f  %s  to %s.%s (%s)' % (d, rr, lim, 'ok' if ok else 'FAIL', c, port, ev))
        for d, net, c, port, ev, _ in sorted((x for x in cross if x not in m7), reverse=True)[:10]:
            out('crossing, a level through two flip-flops: %s, wire %.2f ns to %s.%s' % (net, d, c, port))
    elif cross: out('crossings in the memory test: %d (none expected)  FAIL' % len(cross)); bad += 1
    for k in sorted(seen):
        if k in (('sys', 'sys'), ('12x', '12x')): continue
        d, p = seen[k]
        out('worst path %s -> %s: %.2f ns  %s' % (k[0], k[1], d, ends(p)))
    for name, lst in (('pin to its first flip-flop outside the pin\'s cell', pins_in), ('fabric to a pin (no register in the pin\'s cell)', pins_out)):
        for d, a, c, port in sorted(lst, reverse=True)[:6]: out('%s: %.2f ns  %s -> %s.%s' % (name, d, a, c, port))
    return bad

def load(path): return json.load(open(path))

if __name__ == '__main__':
    a = sys.argv[1:]
    st = a and a[0] == 'selftest'
    if st: a = a[1:]
    path, mul = a[0], int(a[1]); memtest = len(a) > 2 and a[2] == 'memtest'
    if not st:
        b = run(load(path), mul, memtest)
        print('paths: %s' % ('ok' if b == 0 else 'FAIL (%d)' % b))
        sys.exit(1 if b else 0)
    quiet = lambda *x: None
    n = 0
    if run(load(path), mul, memtest, quiet) != 0: print('selftest FAIL: the report itself is refused'); n += 1
    def case(name, change):
        global n
        r = load(path); change(r)
        if run(r, mul, memtest, quiet) == 0: print('selftest FAIL: %s is not noticed' % name); n += 1
        else: print('selftest pass: %s is noticed' % name)
    def slow12(r):
        for p in r['critical_paths']:
            if kind(p['from']) == '12x' and kind(p['to']) == '12x': p['path'][0]['delay'] += 8.0
    def unpack(port):
        def f(r):
            for nn in r['detailed_net_timings']:
                for e in nn['endpoints']:
                    if IOL.match(e['cell']) and e['port'] == port: e['cell'] = e['cell'][:-4]; e['port'] = 'I'; return
        return f
    def unpack_in(r):
        for nn in r['detailed_net_timings']:
            if IOL.match(nn['driver']) and nn.get('port') == 'INFF': nn['driver'] = nn['driver'][:-4]; nn['port'] = 'O'; return
    def slow_m7(r):
        for nn in r['detailed_net_timings']:
            if M7.search(nn.get('net', '')) or M7D.search(nn.get('driver', '')):
                for e in nn['endpoints']:
                    if kind(e.get('event')) == 'sys': e['delay'] = [dly(e) + 4.0] * 2
    case('a 12x path of 8 ns more', slow12)
    case('an SDRAM output register outside its pin\'s cell', unpack('TXDATA0'))
    case('a data enable register outside its pin\'s cell', unpack('TSDATA0'))
    case('a data input register outside its pin\'s cell', unpack_in)
    if not memtest: case('m7 arriving 4 ns later', slow_m7)
    sys.exit(1 if n else 0)
