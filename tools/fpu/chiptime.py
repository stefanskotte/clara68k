#!/usr/bin/env python3
"""The 68882 probe's timing loops (group Z) on this design, beside the chip's times.

usage: chiptime.py profile.txt symbols.txt [run1.txt run2.txt ...]
  profile.txt   the "prof" lines of tb_adapter (iprof=1) running tb/adapter/rom/fputime.s
  symbols.txt   `nm` of that ROM
  runN.txt      result files of the probe from the real chip (their Z lines); without them only our clocks are printed
tb/fpu/chiptime.sh makes the first two and calls this.

A profile line: set, address, times run, clocks, and of those: before the FPU was first busy, while it was busy, after.
Each loop is called twice; the second call is used (the first one fills the caches), and both are printed if they differ
by more than 100 clocks.  A loop is: MOVE.W #999,D1; the instruction; DBRA D1; RTS, as in the probe.
"""
import sys, re, collections

F7 = 7093790.0                      # the Amiga's clock (PAL), Hz
NS = {m: 1e9 / (m * F7) for m in (12, 14, 16)}
ECLK = 709379.0                     # E clock, Hz: the probe's unit
CHIP = 50e6                         # the 68030 and the 68882 on the owner's board, both from this clock
NAMES = ['the loop alone (DBRA)', 'FMOVE.X FP1,FP0', 'FADD.X FP1,FP0', 'FMUL.X FP1,FP0', 'FDIV.X FP1,FP0', 'FSQRT.X FP1,FP0',
         'FSIN.X FP1,FP0', 'FETOX.X FP1,FP0', 'FMOVE.P FP1,12(A2){#17}', 'FMOVE.D (A2),FP0']
XNAMES = ['FSUB.X FP1,FP0', 'FCMP.X FP1,FP0', 'FTST.X FP0', 'FADD.D (A2),FP0', 'FMUL.D (A2),FP0', 'FDIV.D (A2),FP0', 'FADD.S (A2),FP0',
          'FMOVE.S (A2),FP0', 'FMOVE.X 24(A2),FP0', 'FMOVE.L D0,FP0', 'FMOVE.D FP1,12(A2)', 'FMOVE.S FP1,12(A2)', 'FMOVE.X FP1,12(A2)',
          'FMOVE.L FP1,D0', 'FBcc.W, not taken', 'FBcc.W, taken', 'FMOVE.L FPSR,D0']

sym = {}
for line in open(sys.argv[2]):
    f = line.split()
    if len(f) == 3: sym[f[2]] = int(f[0], 16)
base = sym['prog']
starts = [(sym['tb%d' % i] - base, 'Z%02d' % i, NAMES[i]) for i in range(10)] + [(sym['x%d' % i] - base, 'x%d' % i, XNAMES[i]) for i in range(len(XNAMES))]
ends = [s for s, _, _ in starts[1:]] + [sym['xend'] - base]

sets = collections.defaultdict(list)
for line in open(sys.argv[1]):
    f = line.split()
    if f and f[0] == 'prof': sets[int(f[1])].append((int(f[2], 16) - 0x08010000, int(f[3]), int(f[4]), int(f[5]), int(f[6]), int(f[7])))
assert len(sets) == 2 * len(starts), 'expected two calls of %d loops, the profile has %d sets' % (len(starts), len(sets))

chip = {}
for p in sys.argv[3:]:
    for line in open(p):
        m = re.match(r'Z0(\d) time 1000 x .* least (\d+) most (\d+) ticks', line)
        if m: chip.setdefault(int(m.group(1)), []).append((int(m.group(2)), int(m.group(3))))

rows = []
for i, ((a, tag, name), e) in enumerate(zip(starts, ends)):
    tot = []
    for s in (2 * i, 2 * i + 1):
        assert all(a <= x[0] < e for x in sets[s]), 'set %d is not loop %s' % (s, tag)
        tot.append(sum(x[2] for x in sets[s]))
    if abs(tot[0] - tot[1]) > 100: print('note: %s took %d clocks the first time and %d the second' % (tag, tot[0], tot[1]))
    body = [x for x in sets[2 * i + 1] if x[1] == 1000]
    dbra = body[-1]; ins = body[0] if len(body) == 2 else None
    rows.append(dict(tag=tag, name=name, total=tot[1], dbra=dbra[2] / 1000.0, ins=ins[2] / 1000.0 if ins else 0.0,
                     pre=ins[3] / 1000.0 if ins else 0, busy=ins[4] / 1000.0 if ins else 0, post=ins[5] / 1000.0 if ins else 0))

def r(x, n=1): return ('%.' + str(n) + 'f') % x
loop0 = rows[0]['total']
if chip:
    ticks = {i: min(l for l, _ in v) for i, v in chip.items()}; most = {i: max(h for _, h in v) for i, v in chip.items()}
    print('E-clock ticks of the chip, least and most over %d runs of 5 measurements:' % len(next(iter(chip.values()))),
          ', '.join('Z%02d %d to %d' % (i, ticks[i], most[i]) for i in sorted(ticks)))
    print()
    print('| | The chip: ticks (least) | ns an instruction | clocks at 50 MHz | Ours: clocks | ns at 12x | at 14x | at 16x | The chip\'s time over ours | A 68882 and 68030 would need (MHz) |')
    print('|---|---|---|---|---|---|---|---|---|---|')
    for i, w in enumerate(rows[:10]):
        t = ticks[i] / ECLK / 1000; c = t * CHIP; o = w['total'] / 1000.0
        print('| %s %s | %d | %s | %s | %s | %s | %s | %s | %s | %s |' % (w['tag'], w['name'], ticks[i], r(t * 1e9, 0), r(c), r(o, 2), r(o * NS[12], 0), r(o * NS[14], 0), r(o * NS[16], 0),
              r(t * 1e9 / (o * NS[12]), 2), r(c / (o * NS[12]) * 1000, 0)))
    print()
    print('The same with the loop alone taken off (the instruction by itself):')
    print()
    print('| | The chip: ns | clocks at 50 MHz | Ours: clocks | ns at 12x | at 14x | at 16x | The chip\'s time over ours | A 68882 would need (MHz) |')
    print('|---|---|---|---|---|---|---|---|---|')
    for i, w in enumerate(rows[1:10], 1):
        t = (ticks[i] - ticks[0]) / ECLK / 1000; c = t * CHIP; o = (w['total'] - loop0) / 1000.0
        print('| %s %s | %s | %s | %s | %s | %s | %s | %s | %s |' % (w['tag'], w['name'], r(t * 1e9, 0), r(c), r(o, 2), r(o * NS[12], 0), r(o * NS[14], 0), r(o * NS[16], 0),
              r(t * 1e9 / (o * NS[12]), 2), r(c / (o * NS[12]) * 1000, 0)))
    print()
print('Where our clocks go, for one turn of the loop (second call; clocks):')
print()
print('| | Whole call, 1,000 turns | A turn | DBRA | The instruction | of it: before the FPU is busy | the FPU busy | after |')
print('|---|---|---|---|---|---|---|---|')
for w in rows:
    print('| %s %s | %d | %s | %s | %s | %s | %s | %s |' % (w['tag'], w['name'], w['total'], r(w['total'] / 1000.0, 2), r(w['dbra'], 2), r(w['ins'], 2) if w['ins'] else '',
          r(w['pre'], 0) if w['ins'] else '', r(w['busy'], 0) if w['ins'] else '', r(w['post'], 0) if w['ins'] else ''))
