#!/usr/bin/env python3
"""cmp.py cases.exp core.log: what the core with the FPU left for every case of fpucheck (bare.s on tb/tb_core.cpp -x),
against what cases.exp expects.  Seven long words a case: FP0, FPSR, the memory operand."""
import re, sys
exp = [l.split(None, 8) for l in open(sys.argv[1])]
got = [int(m.group(1), 16) for m in re.finditer(r'^[0-9a-f]{3,4}: ([0-9a-f]{8})$', open(sys.argv[2]).read(), re.M)]
if len(got) != 7 * len(exp): sys.exit('%s: %d long words in the log, %d expected' % (sys.argv[2], len(got), 7 * len(exp)))
bad = 0
for i, (ident, kind, n, fp, fpsr, w0, w1, w2, name) in enumerate(exp):
    g = got[7 * i:7 * i + 7]; n = int(n)
    gfp = (g[0] >> 16) << 64 | g[1] << 32 | g[2]
    ok = g[3] == int(fpsr, 16) and (g[4:4 + n] == [int(x, 16) for x in (w0, w1, w2)[:n]] if kind == '1' else gfp == int(fp, 16))
    if not ok: bad += 1; print('  WRONG %s %s: FP0 %020x FPSR %08x memory %08x %08x %08x' % (ident, name.strip(), gfp, *g[3:]))
print('%s: %d cases, %d wrong' % (sys.argv[2], len(exp), bad))
sys.exit(bad > 0)
