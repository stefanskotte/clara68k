#!/usr/bin/env python3
"""The FPU by itself against what a real MC68882 gave (tests/fpu/chip/unit.vec, made by tools/fpu/probe/chipvec.py).

usage: tb/fpu/chip.py [unit.vec] [bench]      after tb/fpu/run.sh has built build/fpu/tb_fpu (tb/fpu/chip.sh does both)

Each vector runs alone on tb_fpu.  The bench only says right or wrong, so each line is handed over with its expected FPSR, and
the words of a store, wrong on purpose: then the bench prints what the unit gave, and the comparison is made here, by kind:
  X  bit for bit: register (or the words stored) and FPSR
  T  a transcendental function: FPSR as the chip's, the value within 2,048 units of extended of the exact one (FPU_SPEC.md F-22);
     how far the chip and the unit each are from the exact value, and from each other, is counted function by function
  N  packed decimal inwards: within one unit of the exact value, FPSR as the chip's
  I  information: only shown
The last lines count the failures by decision (F-n) and by what was wrong.  18 December 2026.
"""
import collections, os, re, subprocess, sys
V = sys.argv[1] if len(sys.argv) > 1 else 'tests/fpu/chip/unit.vec'
TB = sys.argv[2] if len(sys.argv) > 2 else 'build/fpu/tb_fpu'
TMP = 'build/fpu/chip_one.txt'
NAME = {2: 'FSINH', 6: 'FLOGNP1', 8: 'FETOXM1', 9: 'FTANH', 0xa: 'FATAN', 0xc: 'FASIN', 0xd: 'FATANH', 0xe: 'FSIN', 0xf: 'FTAN', 0x10: 'FETOX',
        0x11: 'FTWOTOX', 0x12: 'FTENTOX', 0x14: 'FLOGN', 0x15: 'FLOG10', 0x16: 'FLOG2', 0x19: 'FCOSH', 0x1c: 'FACOS', 0x1d: 'FCOS', 0x30: 'FSINCOS'}
ALIAS = {7: 6, 0xb: 0xa, 0x13: 0x12, 0x17: 0x16}

def value(v):
    e, m = v >> 64 & 0x7fff, v & (1 << 64) - 1
    return None if e == 0x7fff else (-1 if v >> 79 else 1) * (m << e)
def units(a, b, ref):
    x, y = value(a), value(b)
    if x is None or y is None: return 0 if a == b else float('inf')
    e, m = ref >> 64 & 0x7fff, ref & (1 << 64) - 1
    e -= 64 - m.bit_length() if m else 0
    return (x - y) / (1 << max(e, 0))

def run(f):
    """one vector on the unit: (FP0, FPSR, cosine or None, the words stored or None)"""
    cmd = int(f[0], 16); o = cmd >> 13 == 3; g = list(f[:11])
    g[10] = '%08x' % (int(f[10], 16) ^ 8)                               # the wrong FPSR
    nq = int(f[5])
    if o:
        for k in range(nq): g[6 + k] = '%08x' % (int(f[6 + k], 16) ^ 0xffffffff)
    cos = (cmd & 0x78) == 0x30 and cmd >> 13 == 0
    if cos: g[6] = '%08x' % (int(f[6], 16) ^ 0x8000)                    # (the cosine's sign: never near)
    open(TMP, 'w').write(' '.join(g) + '\n')
    t = subprocess.run([TB, TMP], capture_output=True, text=True).stdout
    m = re.search(r'got ([0-9a-f]{20}) fpsr ([0-9a-f]{8}), want', t)
    if not m:                                                           # the unit's FPSR is the wrong one: bit 3 differs from the chip's
        open(TMP, 'w').write(' '.join(f[:11]) + '\n'); t = subprocess.run([TB, TMP], capture_output=True, text=True).stdout
        m = re.search(r'got ([0-9a-f]{20}) fpsr ([0-9a-f]{8}), want', t)
        if not m: return None
    c = re.search(r'cosine ([0-9a-f]{20}),', t)
    words = None
    if o:
        p = re.search(r'got ([0-9a-f]{8}) ([0-9a-f]{8}) ([0-9a-f]{8})  ', t)
        if p: words = [int(x, 16) for x in p.groups()]
        else:
            words = [int(f[6 + k], 16) for k in range(nq)]
            fm = cmd >> 10 & 7; mk = 0xffff if fm == 4 else 0xff if fm == 6 else 0xffffffff
            for k, x in re.findall(r'word (\d): ([0-9a-f]{8})', t): words[int(k)] = int(x, 16)
            words = [x & mk for x in words]
    return int(m.group(1), 16), int(m.group(2), 16), (int(c.group(1), 16) if c else None), words

def main():
    bad = collections.Counter(); why = collections.defaultdict(list); total = collections.Counter()
    tr = collections.defaultdict(lambda: dict(n=0, chip=0, unit=0, apart=0, same=0, psr=0, over=0))
    info = []
    for l in open(V):
        if l[0] == '#' or not l.strip(): continue
        f = l.split(); ident, dec, kind, f = f[0], f[1], f[2], f[3:]
        cmd = int(f[0], 16); r = run(f); total[kind] += 1
        if r is None: bad[dec] += 1; why[dec, 'no answer from the bench'].append(ident); continue
        fp0, psr, cos, words = r
        want, wpsr = int(f[9], 16), int(f[10], 16); o = cmd >> 13 == 3
        wrong = []
        if kind == 'X':
            if o:
                nq = int(f[5]); fm = cmd >> 10 & 7; mk = 0xffff if fm == 4 else 0xff if fm == 6 else 0xffffffff
                if words != [int(f[6 + k], 16) & (mk if nq == 1 else 0xffffffff) for k in range(nq)]: wrong.append('the value stored')
            if fp0 != want: wrong.append('FP0')
            if (cmd & 0x78) == 0x30 and cmd >> 13 == 0 and cos is not None:
                c = int(f[6], 16) << 64 | int(f[7], 16) << 32 | int(f[8], 16)
                if cos != c: wrong.append('the cosine register')
            if psr != wpsr:
                d = psr ^ wpsr
                wrong.append('FPSR: ' + '+'.join(n for m, n in ((0x0f000000, 'condition codes'), (0x00ff0000, 'quotient'), (0x0000ff00, 'exception byte'), (0xf8, 'accrued byte')) if d & m))
        elif kind in 'TN':
            exact = int(f[11], 16); code = ALIAS.get(cmd & 0x7f, cmd & 0x7f); code = 0x30 if code & 0x78 == 0x30 else code
            name = NAME.get(code, 'packed in'); s = tr[name]; lim = 2048 if kind == 'T' else 1
            dc, du, da = abs(units(want, exact, exact)), abs(units(fp0, exact, exact)), abs(units(fp0, want, exact))
            if len(f) > 12 and cos is not None:
                ce = int(f[12], 16); cw = int(f[6], 16) << 64 | int(f[7], 16) << 32 | int(f[8], 16)
                dc, du, da = max(dc, abs(units(cw, ce, ce))), max(du, abs(units(cos, ce, ce))), max(da, abs(units(cos, cw, ce)))
            s['n'] += 1; s['chip'] = max(s['chip'], dc); s['unit'] = max(s['unit'], du); s['apart'] = max(s['apart'], da); s['same'] += da == 0
            if du > lim: wrong.append('more than %d units from the exact value' % lim); s['over'] += 1
            if psr != wpsr: wrong.append('FPSR'); s['psr'] += 1
        else:
            info.append('%s %s: chip %020X %08X, unit %020X %08X%s' % (ident, dec, want, wpsr, fp0, psr, ' stored %s' % ' '.join('%08X' % x for x in words) if words else ''))
        if wrong:
            bad[dec] += 1
            for w in wrong: why[dec, w].append(ident)
    print('The unit against the chip: %d vectors bit for bit, %d transcendental, %d packed decimal inwards, %d for information' % (total['X'], total['T'], total['N'], total['I']))
    print('\nTranscendental functions and packed decimal inwards, in units of the last place of extended precision:')
    print('  function   cases  chip from exact  unit from exact  unit from chip  same bits  FPSR differs  unit over the limit')
    for k in sorted(tr):
        s = tr[k]; print('  %-9s %6d %16.1f %16.1f %15.1f %10d %13d %20d' % (k, s['n'], s['chip'], s['unit'], s['apart'], s['same'], s['psr'], s['over']))
    print('\nFor information (not counted):'); print('\n'.join('  ' + x for x in info))
    key = lambda d: (0, int(d[2:])) if re.fullmatch(r'F-\d+', d) else (1, 0)
    print('\nVectors the unit fails, by decision and by what was wrong:')
    for (d, w), ids in sorted(why.items(), key=lambda kv: (key(kv[0][0]), kv[0][1])):
        print('  %-5s %-45s %3d  %s' % (d, w, len(ids), ' '.join(ids[:14]) + (' ...' if len(ids) > 14 else '')))
    n = sum(bad.values())
    print('\ncr_fpu against the chip: %d vectors compared, %d fail (%s)' % (total['X'] + total['T'] + total['N'], n, ', '.join('%s %d' % (d, bad[d]) for d in sorted(bad, key=key))))
    return 1 if n else 0

sys.exit(main())
