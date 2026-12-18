#!/usr/bin/env python3
"""Turns what a real MC68882 answered (fpuprobe.txt of run 1 and run 2) into test vectors for the FPU's benches.

usage: chipvec.py run1/fpuprobe.txt run2/fpuprobe.txt outdir      (needs mpmath, as mkprobes.py does)

It reads the probe's own table (mkprobes.py: what each case loads and runs) and the chip's lines, and writes
  outdir/unit.vec   every case that is one instruction the unit bench can run (tb/fpu/tb_fpu.cpp), one to a line:
                      id  decision  kind  then the line of tb/fpu/gen_vec.py, with the chip's result and FPSR
                    kind X: bit for bit.  T: a transcendental result, the owner's accuracy (2,048 units of extended
                    from the exact value, FPSR equal); the exact value follows the line.  N: packed decimal inwards, one
                    unit from the exact value.  I: for information (the chip is outside its own documented error, or
                    the manual promises nothing and the core keeps its own answer).
  outdir/pred.txt   the 32 predicates for the 16 sets of condition codes: true mask, BSUN mask (P00 to P15)
  outdir/const.txt  FMOVECR: offset, FPCR, FP0, FPSR, or `linef` (group C)
A line of run 1 that is damaged or missing is taken from run 2.  18 December 2026.
"""
import os, re, sys
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import mkprobes as K

LIMIT = 2048                                     # FPU_SPEC.md F-22: one unit of double precision, in units of extended

def read(path):
    out = {}
    for l in open(path, 'rb').read().split(b'\n'):
        if b'\0' in l: continue                  # (a hole in the file: run 1 has one, 170 bytes in G142 and G143)
        l = l.decode('latin-1')
        if ' | ' not in l or l[:1] in ' #Z': continue
        f = l.split(' | ')
        out[f[0]] = (f[1], f[-1])
    return out

def fields(got):
    d = {}
    for k, v in re.findall(r'(FP0|FP1|MEM|EXCOP)=(\w+ \w+ \w+)', got): d[k] = [int(x, 16) for x in v.split()]
    for k, v in re.findall(r'(D0|FPSR|IAR|VEC)=(\w+)', got): d[k] = int(v, 16)
    return d
def ext(l): return (l[0] >> 16) << 64 | l[1] << 32 | l[2]
def value(v):
    """an extended pattern as an exact fraction of 2^-16446, or None for what is no number"""
    e, m = v >> 64 & 0x7fff, v & (1 << 64) - 1
    if e == 0x7fff: return None
    return (-1 if v >> 79 else 1) * (m << e)
def units(a, b, ref):
    """how far a is from b, in units of the last place of ref (extended)"""
    x, y = value(a), value(b)
    if x is None or y is None: return 0 if a == b else float('inf')
    e, m = ref >> 64 & 0x7fff, ref & (1 << 64) - 1
    e -= 64 - m.bit_length() if m else 0
    return (x - y) / (1 << max(e, 0))

def main():
    r1, r2 = read(sys.argv[1]), read(sys.argv[2]); out = sys.argv[3]; os.makedirs(out, exist_ok=True)
    chip = dict(r2); chip.update(r1)
    lines, n = [], dict(X=0, T=0, N=0, I=0)
    const = []
    for p in K.probes:
        if p['name'] not in chip: continue
        got, verdict = chip[p['name']]
        ident, dec = p['name'].split(' ')[:2]
        ws, i, e = p['ws'], p['i'], p['e']
        if len(ws) == 2 and ws[0] == 0xf200 and ws[1] >> 10 == 0x17:           # FMOVECR
            g = fields(got)
            const.append('%02X %04X %s' % (ws[1] & 127, i[0], 'linef' if 'TRAP vector 11' in got else '%020X %08X' % (ext(g['FP0']), g['FPSR'])))
        if 'TRAP' in got or len(ws) != 2 or ws[0] not in (0xf200, 0xf210): continue
        cmd = ws[1]; g = fields(got)
        if cmd >> 13 not in (0, 2, 3) or (cmd >> 13 == 0 and cmd >> 10 != 1) or cmd & 0x40 and cmd >> 13 == 0: continue
        if 'FPSR' not in g: continue
        fpcr, psr, a, b = i[0], i[1], ext(i[3:6]), ext(i[6:9])
        w, nw, res, kind, extra = [0, 0, 0], 0, a, 'X', ''
        if cmd >> 13 == 3:                                                      # a store: the words are the result
            f = cmd >> 10 & 7; nb = (4, 4, 12, 12, 2, 8, 1, 12)[f]
            if 'MEM' in g: v = int.from_bytes(b''.join(x.to_bytes(4, 'big') for x in g['MEM'])[:nb], 'big')
            else: v = g['D0'] & (1 << 8 * nb) - 1
            nw = (nb + 3) // 4; w = [v >> 32 * k & 0xffffffff for k in reversed(range(nw))] + [0] * (3 - nw)
            if cmd >> 12 & 1: cmd = cmd & ~0x7f | i[-1] & 0x7f                    # (a k-factor in D0: tb_fpu.cpp takes it from the low bits)
            if ident == 'H071': kind = 'I'
        else:
            res = ext(g['FP0']) if 'FP0' in g else a
            code = cmd & 0x7f; cr = cmd >> 10 == 0x17
            if cr: code = 0
            elif cmd >> 13 == 2:                                                  # an operand from memory
                f = cmd >> 10 & 7; nb = (4, 4, 12, 12, 2, 8, 1)[f]
                v = int.from_bytes(b''.join(x.to_bytes(4, 'big') for x in i[12:18])[:nb], 'big')
                nw = (nb + 3) // 4; w = [v >> 32 * k & 0xffffffff for k in reversed(range(nw))] + [0] * (3 - nw)
                if f == 3 and code == 0 and p['kind'] == K.NEAR and value(ext(e[3:6])) is not None: kind = 'N'; extra = ' %020X' % ext(e[3:6])
            code = {7: 6, 0xb: 0xa, 0x13: 0x12, 0x17: 0x16}.get(code, code)
            if not cr and (cmd >> 13 != 2 or cmd >> 10 & 7 != 3):
                if code in K.TRANSC or code == 0x30:
                    exact = ext(e[3:6]); kind = 'T'; extra = ' %020X' % exact
                    far = abs(units(res, exact, exact))
                    if code & 0x78 == 0x30 and 'FP1' in g and not nw:
                        w = list(map(lambda x: x, [g['FP1'][0] >> 16, g['FP1'][1], g['FP1'][2]])); c = ext(e[6:9])
                        extra += ' %020X' % c; far = max(far, abs(units(ext(g['FP1']), c, c)))
                    if far > LIMIT or dec == 'F-23': kind = 'I'
                    if not g['FPSR'] & 0x200: kind = 'X'                        # (no INEX2: a special operand, the tables' exact results, or a result held back)
        n[kind] += 1
        lines.append('%s %s %s %04x %04x %08x %020x %020x %d %08x %08x %08x %020x %08x%s' % (ident, dec, kind, cmd, fpcr, psr, a, b, nw, *w, res, g['FPSR'], extra.lower()))
    with open(os.path.join(out, 'unit.vec'), 'w') as f:
        f.write('# Written by tools/fpu/probe/chipvec.py from run1/fpuprobe.txt and run2/fpuprobe.txt: what a real MC68882 gave.\n'
                '# id decision kind  command FPCR FPSR-before FP0 FP1 words w0 w1 w2  FP0-after FPSR-after  [exact value[s], kinds T and N]\n')
        f.write('\n'.join(lines) + '\n')
    with open(os.path.join(out, 'pred.txt'), 'w') as f:
        f.write('# N Z I NAN | predicates 0 to 31 that are true | that set BSUN.  A real MC68882, P00 to P15.\n')
        for cc in range(16):
            name = [k for k in chip if k.startswith('P%02d ' % cc)][0]
            m = re.match(r'true=(\w+) bsun=(\w+)', chip[name][0]); f.write('%X %s %s\n' % (cc, m.group(1), m.group(2)))
    with open(os.path.join(out, 'const.txt'), 'w') as f:
        f.write('# FMOVECR on a real MC68882 (group C): offset FPCR FP0 FPSR, or linef (vector 11, frame $0, nothing changed)\n' + '\n'.join(const) + '\n')
    both = [k for k in r1 if k in r2 and r1[k] != r2[k]]
    print('%d cases of the chip, %d only in run 2; the runs differ in %d: %s' % (len(chip), len(set(r2) - set(r1)), len(both), ', '.join(k.split()[0] for k in both)))
    print('unit.vec: %d vectors (%s); const.txt: %d lines; pred.txt: 16 lines' % (len(lines), ', '.join('%s %d' % kv for kv in n.items()), len(const)))

main()
