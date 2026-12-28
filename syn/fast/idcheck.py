#!/usr/bin/env python3
"""idcheck.py NAME yosys.log: what a file of a test speed is (session F1), read from the synthesis' own log.

NAME: carol68k_030_fpu_16x_rise and the like (processor, FPU, speed, the SDRAM's read edge: rise, fall, or
late for the falling edge a clock later), or fast_sdram_16x_rise (the memory test of the speed).
Yosys writes the parameters of every module it derives.  This program takes from the log the two numbers the
debug channel prints (id= and b=), the grid's and the clock's settings, and every constant that is a time,
and compares each with what the speed needs.  What the speed needs is worked out here from nanoseconds,
independently of b64_top.v: the period is 140.97 ns / MUL (PAL); the SDRAM's shortest waits and the
shortest clock periods are checked with NTSC's 139.68 ns / MUL, which is 0.9 % shorter, and
  - the SDRAM's waits in clocks must give tRP and tRCD 18 ns, tRC 60 ns, tRAS 42 ns from the activate to the
    earliest precharge behind a write (T_RCD + 3 + T_WRX clocks), tDPL 12 ns; CAS latency 3 needs a period of
    6 ns; the start-up wait 200 us; 8,192 refreshes in 64 ms;
  - the serial rate 115,200 baud within 1 %;
  - the SD card's clock at most 400 kHz while it starts and 25 MHz afterwards; the flash's no faster than in the 12x file (47 ns a bit);
  - the IDE board's longest hold of a read of the status (session B1): 12.02 us, the time of 1,023 clocks at 12x,
    and no clock more than that needs;
  - the PLL: phase detector at 14.19 MHz (10 at least), oscillator 400 to 800 MHz;
  - the power-up hold and the debug channel's second.
The grid's settings (REF_STEP, M7_DLY, PHASE_OFS, DTACK_LAT) are those of docs/ADAPTER_SPEC.md 3.2, or one of
its listed neighbours when the name ends in _e or _l.
Prints one line that begins with `id ok` and exits 0, or says what differs and exits 1.
   idcheck.py selftest LOG NAME    every constant of LOG changed by one in turn must be refused"""
import math, re, sys

GRID = {  # speed: (REF_STEP, M7_DLY, PHASE_OFS, DTACK_LAT), then the neighbours earlier (_e) and later (_l)
    16: {'': (5, 7, 3, 4), 'e': (4, 7, 2, 4), 'l': (3, 7, 0, 4)},
    20: {'': (5, 8, 5, 5), 'e': (3, 8, 2, 5), 'l': (4, 8, 3, 5)},
    22: {'': (3, 10, 5, 6), 'e': (5, 10, 9, 6), 'l': (2, 10, 3, 6)},
}
P7 = 140.97
P7N = 139.68        # NTSC: the shorter period, for every limit that is a least time

def num(s):
    s = s.replace('s32', '32').replace("s", "") if s.startswith('s') else s
    return int(s.split("'")[1], 2) if "'" in s else int(s)

def read(log):
    """the parameters of every derived module that stays in the design: Yosys derives a module again when its
    parent's parameters are known, and removes the earlier form; only the forms that are not removed count"""
    der, cur, base, gone = [], None, None, set()
    for l in open(log, errors='replace'):
        d = re.search(r"derive mode using pre-parsed AST for module `\\(\w+)'", l)
        if d: cur = {}; base = d.group(1); continue
        p = re.match(r'Parameter \\(\w+) = (\S+)$', l)
        if p and cur is not None:
            try: cur[p.group(1)] = num(p.group(2))
            except (ValueError, IndexError): pass
            continue
        gname = re.match(r"Generating RTLIL representation for module `(.*)'\.$", l)
        if gname and cur is not None: der.append((base, gname.group(1), cur))
        r = re.match(r"Removing unused module `(.*)'\.$", l)
        if r: gone.add(r.group(1))
        cur = None
    mods = {}
    for base, name, d in der:
        if name not in gone: mods.setdefault(base, []).append(d)
    return mods, open(log, errors='replace').read()

def check(name, mods, text):
    m = re.fullmatch(r'carol68k_(030|020)_(fpu)_(16|20|22)x_(rise|fall|late)(?:_(e|l))?', name)
    mt = re.fullmatch(r'fast_sdram_(16|20|22)x_(rise|fall|late)', name)
    if not m and not mt: return ['%s is not a name of a file of a test speed' % name], ''
    if m: cpu, fpu, mul, edge, nb = m.groups()
    else: (mul, edge), cpu, fpu, nb = mt.groups(), None, None, None
    mul = int(mul); T = P7 / mul; Tn = P7N / mul; e = {'fall': 0, 'rise': 1, 'late': 2}[edge]
    bad = []
    def one(mod):
        if len(mods.get(mod, [])) != 1: bad.append('%s is in the design %d times, not once' % (mod, len(mods.get(mod, [])))); return {}
        return mods[mod][0]
    def want(what, got, exp, f='%d'):
        if got != exp: bad.append('%s is %s, not %s' % (what, 'not in the log' if got is None else f % got, f % exp))
    def atleast(what, got, lo, unit):
        if got is None or got < lo - 1e-9: bad.append('%s is %s, less than %.4g %s' % (what, 'not in the log' if got is None else '%.4g' % got, lo, unit))
    def atmost(what, got, hi, unit):
        if got is None or got > hi + 1e-9: bad.append('%s is %s, more than %.4g %s' % (what, 'not in the log' if got is None else '%.4g' % got, hi, unit))
    sd, clk = one('b64_sdram'), one('b64_clk')
    g = lambda d, k: d.get(k)
    # the SDRAM controller, in nanoseconds
    want('the SDRAM read edge', g(sd, 'RD_EDGE'), e)
    want('CAS latency', g(sd, 'CL'), 3)
    atleast('the clock period for CAS latency 3', Tn, 6.0, 'ns')
    for k, lim in (('T_RP', 18.0), ('T_RCD', 18.0), ('T_RC', 60.0)):
        v = g(sd, k)
        atleast('%s (%s clocks)' % (k, v), None if v is None else v * Tn, lim, 'ns')
        if v is not None and (v - 1) * Tn >= lim: bad.append('%s is %d clocks: %d would do' % (k, v, v - 1))
    if None not in (g(sd, 'T_RCD'), g(sd, 'T_WRX')):
        ras = (sd['T_RCD'] + 3 + sd['T_WRX']) * Tn
        atleast('tRAS behind a write (%d clocks)' % (sd['T_RCD'] + 3 + sd['T_WRX']), ras, 42.0, 'ns')
        atleast('tDPL (%d clocks)' % (2 + sd['T_WRX']), (2 + sd['T_WRX']) * Tn, 12.0, 'ns')
        if sd['T_WRX'] > 1: bad.append('T_WRX is %d: more than one clock behind a write' % sd['T_WRX'])
    else: bad.append('T_RCD or T_WRX is not in the log')
    atleast('the SDRAM start-up wait', None if g(sd, 'INIT_CLKS') is None else sd['INIT_CLKS'] * T / 1000, 200.0, 'us')
    atmost('the SDRAM start-up wait', None if g(sd, 'INIT_CLKS') is None else sd['INIT_CLKS'] * T / 1000, 202.0, 'us')
    ref = g(sd, 'REF_CLKS')
    atmost('8,192 refreshes', None if ref is None else ref * T * 8192 / 1e6, 62.0, 'ms')
    atleast('8,192 refreshes', None if ref is None else ref * T * 8192 / 1e6, 60.0, 'ms')
    # the PLL
    want('the PLL of', g(clk, 'MUL'), mul, '%dx')
    odiv = 4 if mul >= 20 else 6
    vco = odiv * mul * 1000 / P7
    if not 400 <= vco <= 800: bad.append('the PLL oscillator at %.1f MHz' % vco)
    for k, v in (('CLKFB_DIV', mul // 2), ('CLKOP_DIV', odiv), ('CLKOP_CPHASE', odiv - 1), ('CLKI_DIV', 1)):
        mm = re.search(r'%s\s*=\s*(\d+)|\\%s\s+(\d+)' % (k, k), text)
        pm = [int(x) for x in re.findall(r"parameter \\%s (\d+)" % k, text)]
        if pm and v not in pm: bad.append('the PLL parameter %s is %s, not %d' % (k, pm, v))
    serial = None
    if m:
        dbg, grid = one('b64_dbg'), one('b64_grid') if len(mods.get('b64_grid', [])) == 1 else None
        grids = mods.get('b64_grid', [])
        if len(grids) != 2: bad.append('b64_grid is in the design %d times, not twice (the 12x grid in front of the PLL and the bus grid)' % len(grids))
        bus = next((x for x in grids if x.get('MUL') == mul), {})
        g12 = next((x for x in grids if x.get('MUL', 12) == 12), {})
        rs, md, ofs, lat = GRID[mul][nb or '']
        want('REF_STEP', g(clk, 'REF_STEP'), rs); want('M7_DLY', g(clk, 'M7_DLY'), md)
        want('PHASE_OFS', g(bus, 'PHASE_OFS'), ofs); want('DTACK_LAT', g(bus, 'DTACK_LAT'), lat)
        want('the PHASE_OFS of the 12x grid in front of the PLL', g(g12, 'PHASE_OFS'), 1)
        spd = {16: 6, 20: 7, 22: 8}[mul] + (3 if e == 2 else 0)
        ID = ofs << 12 | lat << 8 | 3 << 6 | (e == 1) << 5 | 0 << 4 | spd
        B = 10 << 4 | (2 if cpu == '030' else 0) | 1
        want('id', g(dbg, 'ID'), ID, '%04X'); want('b', g(dbg, 'BUILD'), B, '%02X')
        baud, sec = g(dbg, 'BAUD'), g(dbg, 'SEC')
        serial = baud
        atleast('the debug channel\'s second', None if sec is None else sec * T / 1e9, 0.99, 's')
        atmost('the debug channel\'s second', None if sec is None else sec * T / 1e9, 1.01, 's')
        sp, fl = one('b64_sdspi'), one('b64_flash')
        ns, wf, ms, q = g(sp, 'NS'), g(sp, 'WFAST'), g(sp, 'MS'), g(fl, 'Q')
        # (B1, with D2's card side, revision 9: b64_sdspi.v) a bit is NS system clocks at the slow clock, NS / 2 at
        # the fast one, and NS ticks of 64 clocks while the card starts (the 64 is the module's own: pre[5:0]).
        # The limits: 400 kHz while it starts; 25 MHz for the slow clock (a card that is not in high-speed mode);
        # for the fast clock the period of the 12x file, 2 clocks of 85.13 MHz (23.49 ns, 42.56 MHz), which is what
        # ran on the board (bench test 0g for writes) and is inside a high-speed card's 50 MHz
        want('the SD card module\'s NS', ns, 8)
        want('the SD card module\'s WFAST', wf, 1)
        atleast('the SD card\'s clock period while it starts', None if ns is None else 64 * ns * Tn, 2500.0, 'ns')
        atleast('the SD card\'s slow clock period', None if ns is None else ns * Tn, 40.0, 'ns')
        atleast('the SD card\'s fast clock period', None if ns is None else (ns // 2) * Tn, 2 * P7 / 12, 'ns')
        # the chip itself would take 20 ns; the way to it and back (the clock through the configuration pin, the
        # data's return, taken a fixed number of clocks later) is proven on the board with the 12x file's 47 ns
        atleast('the flash\'s clock period', None if q is None else 4 * q * Tn, 47.0, 'ns')
        atleast('the SD card module\'s millisecond', None if ms is None else ms * T / 1e6, 0.99, 'ms')
        atmost('the SD card module\'s millisecond', None if ms is None else ms * T / 1e6, 1.01, 'ms')
        # (B1) the held read of the status: the same time at every speed as the 12x file's 1,023 clocks
        hold = g(one('b64_ide'), 'HOLD'); h12 = 1023 * P7 / 12 / 1000
        atleast('the IDE board\'s longest hold of the status (%s clocks)' % hold, None if hold is None else hold * T / 1000, h12, 'us')
        atmost('the IDE board\'s longest hold of the status (%s clocks)' % hold, None if hold is None else (hold - 1) * T / 1000, h12, 'us')
        def has(mod): return re.search(r'Generating RTLIL representation for module `(\$paramod\S*)?\\%s\'' % mod, text) is not None
        for mod, must in (('cr030_mmu', cpu == '030'), ('cr_mmu', cpu == '030'), ('cr_fpu', True), ('b64_ide', True)):
            if has(mod) != must: bad.append('%s is %s the design' % (mod, 'not in' if must else 'in'))
        what = 'id=%04X b=%02X (%dx: REF_STEP %d, M7_DLY %d, PHASE_OFS %d, DTACK_LAT %d; SDRAM read edge %s; %s; the FPU; the IDE board)' % (
            ID, B, mul, rs, md, ofs, lat, edge, 'the 68030 with its MMU' if cpu == '030' else 'the 68020')
    else:
        mtm = one('a7_memtest'); serial = g(mtm, 'BAUD')
        want('the memory test\'s number', g(mtm, 'ID'), {16: 6, 20: 7, 22: 8}[mul])
        what = 'the memory test at %dx, SDRAM read edge %s' % (mul, edge)
    bit = None if serial is None else serial * T
    atleast('the serial bit (%s clocks)' % serial, bit, 1e9 / 115200 * 0.99, 'ns')
    atmost('the serial bit (%s clocks)' % serial, bit, 1e9 / 115200 * 1.01, 'ns')
    return bad, what

if __name__ == '__main__':
    if sys.argv[1] == 'selftest':
        log, name = sys.argv[2:4]
        mods, text = read(log)
        bad, _ = check(name, mods, text)
        if bad: sys.exit('idcheck selftest: the log itself is refused: %s' % '; '.join(bad))
        n = k = 0
        for mod, keys in (('b64_sdram', ('RD_EDGE', 'CL', 'T_RP', 'T_RCD', 'T_RC', 'T_WRX', 'INIT_CLKS', 'REF_CLKS')), ('b64_clk', ('MUL', 'REF_STEP', 'M7_DLY')), ('b64_grid', ('PHASE_OFS', 'DTACK_LAT')),
                          ('b64_dbg', ('ID', 'BUILD', 'BAUD', 'SEC')), ('b64_sdspi', ('NS', 'MS')), ('b64_flash', ('Q',)), ('b64_ide', ('HOLD',))):
            for key in keys:
                for d in mods.get(mod, []):
                    if key not in d: continue
                    if name.startswith('fast_sdram') and key in ('REF_STEP', 'M7_DLY', 'PHASE_OFS'): continue     # no bus in the memory test
                    if mod == 'b64_grid' and key == 'DTACK_LAT' and d.get('MUL', 12) == 12: continue      # the 12x grid in front of the PLL looks at no DTACK
                    old = d[key]
                    # one less (a wait a clock short); the big counts by 2 % (their limits are 1 %)
                    d[key] = old - 1 if old < 2000 else int(old * 0.98)
                    if key == 'REF_CLKS': d[key] = int(old * 1.04)       # too few refreshes
                    if key == 'BAUD': d[key] = int(old * 0.98)
                    b2, _ = check(name, mods, text); n += 1
                    if b2: k += 1
                    else: print('MISSED: %s.%s %d -> %d is accepted' % (mod, key, old, d[key]))
                    d[key] = old
        print('idcheck selftest: %d of %d changed constants refused' % (k, n))
        sys.exit(0 if k == n else 1)
    name, log = sys.argv[1:3]
    mods, text = read(log)
    bad, what = check(name, mods, text)
    if bad: sys.exit('idcheck: %s IS NOT WHAT ITS NAME SAYS: %s' % (name, '; '.join(bad)))
    print('id ok: %s %s' % (name, what))
