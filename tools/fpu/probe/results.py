#!/usr/bin/env python3
"""Reads what the probe wrote on the owner's machine: fpuprobe.txt of run 1, and of run 2 if it is there.

usage: results.py run1/fpuprobe.txt [run2/fpuprobe.txt] [--vectors out.txt]

It says whether each file is complete, where the two runs disagree (the raw state frames and the times may),
and for every decision of docs/FPU_SPEC.md (F-n) how its cases came out, with each line that is not OK.
--vectors writes the transcendental results of the chip (groups G and T) one to a line:
  name  code  argument  FPCR  FP0  FP1 or -  FPSR  verdict
so that the core's results can be set beside them bit by bit.  18 December 2026.
"""
import re, sys

RAW = re.compile(r'^(  |#|Z|fpuprobe |AttnFlags|SUMMARY|END|$)')        # not a case: dumps, comments, times, the frame of the file
CODE = dict(FSINH=2, FLOGNP1=6, FETOXM1=8, FTANH=9, FATAN=0xa, FASIN=0xc, FATANH=0xd, FSIN=0xe, FTAN=0xf, FETOX=0x10, FTWOTOX=0x11,
            FTENTOX=0x12, FLOGN=0x14, FLOG10=0x15, FLOG2=0x16, FCOSH=0x19, FACOS=0x1c, FCOS=0x1d, FSINCOS=0x31)

def read(path):
    lines = open(path, encoding='latin-1').read().splitlines()
    cases = {}
    for n, l in enumerate(lines):
        if '\0' in l:           # a hole in the file (a disk block that was not written): the line is not a result
            print('%s: line %d has %d zero bytes, a hole in the file; not read: %s' % (path, n + 1, l.count('\0'), l.split('\0')[0][:40]))
            continue
        if RAW.match(l) or ' | ' not in l: continue
        f = [p.strip() for p in l.split(' | ')]
        name = f[0].split(' ', 2)
        cases[f[0]] = dict(id=name[0], dec=name[1] if len(name) > 1 else '', got=f[1], verdict=f[-1].split()[0], line=l)
    return lines, cases

def main():
    a = [x for x in sys.argv[1:] if not x.startswith('--')]
    vec = a.pop() if '--vectors' in sys.argv else None
    runs = [read(p) for p in a]
    for p, (lines, cases) in zip(a, runs):
        s = [l for l in lines if l.startswith('SUMMARY')]
        print('%s: %d lines, %d cases, %s; %s' % (p, len(lines), len(cases), 'complete' if lines and lines[-1] == 'END' else
              'NOT COMPLETE, last line: ' + (lines[-1][:60] if lines else '(empty)'), s[0] if s else 'no SUMMARY'))
        for l in lines:
            if l.startswith('Z'): print('   ', l)
    lines, cases = runs[0]
    if len(runs) > 1:
        other = runs[1][1]
        d = [n for n in cases if n in other and (cases[n]['got'], cases[n]['verdict']) != (other[n]['got'], other[n]['verdict'])]
        d += [n for n in set(cases) ^ set(other)]
        print('\nThe two runs disagree in %d cases%s' % (len(d), ':' if d else '.'))
        for n in d: print('   ', n, '|', cases.get(n, {}).get('got', '(missing)'), '| run 2:', other.get(n, {}).get('got', '(missing)'))
    by = {}
    for c in cases.values(): by.setdefault(c['dec'], []).append(c)
    key = lambda d: (0, int(d[2:])) if re.fullmatch(r'F-\d+', d) else (1, 0)
    print('\nBy decision (OK / NEAR / DIFF / INFO / TRAP):')
    for d in sorted(by, key=key):
        n = {v: sum(c['verdict'] == v and 'TRAP vector' not in c['line'] for c in by[d]) for v in ('OK', 'NEAR', 'DIFF', 'INFO')}
        t = sum('TRAP vector' in c['line'] for c in by[d])
        print('%-5s %4d %4d %4d %4d %4d' % (d, n['OK'], n['NEAR'], n['DIFF'], n['INFO'], t))
    print('\nEvery case that is not OK:')
    for c in cases.values():
        if c['verdict'] != 'OK': print(c['line'])
    if vec:
        n = 0
        with open(vec, 'w') as f:
            for c in cases.values():
                m = re.match(r'[GT]\d+ F-\d+ (F[A-Z0-9]+) ([0-9A-F]{4})\.([0-9A-F]{16})(?: FPCR=([0-9A-F]{4}))?(?: \(exact\))?$', c['line'].split(' | ')[0])
                r = re.match(r'FP0=(\w+) (\w+) (\w+)(?: FP1=(\w+) (\w+) (\w+))? FPSR=(\w+)', c['got'])
                if not m or not r or m.group(1) not in CODE: continue
                g = r.groups()
                f.write('%s %02X %s%s %s %s%s%s %s %s %s\n' % (c['id'], CODE[m.group(1)], m.group(2), m.group(3), m.group(4) or '0000', g[0][:4], g[1], g[2],
                        g[3][:4] + g[4] + g[5] if g[3] else '-', g[6], c['line'].split(' | ')[-1].replace(' ', '')))
                n += 1
        print('\n%d transcendental results written to %s' % (n, vec))

main()
