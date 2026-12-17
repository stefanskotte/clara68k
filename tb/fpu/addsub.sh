#!/bin/bash
# cr_addsub of rtl/cr_fpu.v: the carry cells placed by hand are the same as the behavioural text the simulations use.
# A proof (SAT) over 8 pairs of bits, with Yosys's own model of the cells.
cd "$(dirname "$0")/../.."; export PATH="$PWD/.venv/bin:$PATH"; D=build/fpu/addsub; mkdir -p $D
python3 - $D <<'P'
import re, glob, sys
d = sys.argv[1]
t = ''.join(open(f).read() for f in sorted(glob.glob('.venv/lib/python3*/site-packages/yowasp_yosys/share/ecp5/*sim*')))
open(d + '/cells.v', 'w').write('\n'.join(re.search(r'module %s\b.*?endmodule' % n, t, re.S).group(0) for n in ('LUT4', 'LUT2', 'CCU2C')) + '\n')
s = open('rtl/cr_fpu.v').read(); m = s[s.index('module cr_addsub'):]; m = m[:m.index('endmodule') + 9]
open(d + '/cells_a.v', 'w').write(m)
open(d + '/cells_b.v', 'w').write(m.replace('cr_addsub', 'cr_beh').replace('`ifdef YOSYS', '`ifdef NOT_HERE'))
open(d + '/top.v', 'w').write('module top(input [15:0] a, b, en, sub, output ok); wire [15:0] x, y; cr_addsub #(8) u(a, b, en, sub, x); cr_beh #(8) v(a, b, en, sub, y); assign ok = (x == y); endmodule\n')
P
yowasp-yosys -p "read_verilog $D/cells.v $D/cells_a.v $D/cells_b.v $D/top.v; hierarchy -top top; proc; flatten; opt; sat -prove ok 1 -verify top" > $D/log 2>&1 \
  && grep -q "no model found: SUCCESS" $D/log && echo "cr_addsub: proved" || { echo "cr_addsub: NOT PROVED"; exit 1; }
