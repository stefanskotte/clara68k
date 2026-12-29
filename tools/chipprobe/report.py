#!/usr/bin/env python3
"""The bench's run of the drawing loops (tb/boot with agnus=1 and build/chipprobe/rom.bin) as tables.

usage: report.py RUN.out [OTHER.out]     Session R1.  Written from scratch for this project.
  The first table is the one the program `chipprobe` prints on an Amiga: clocks of 7M for each loop and display,
  from the beam long words that the ROM printed on the serial port.  The second says where the clocks went
  (the bench's account of each interval, tb/boot/tb_boot.cpp): what a master that asks without a pause would
  have needed ("ideal"), the cycles' own four clocks, the clocks waited for DMA and for the slot grid, and the
  clocks without a cycle.  With a second file: the first table of both, and the first as a percentage of the second.
"""
import re, sys
MODES = ['no DMA', '4 planes', '5 planes', '6 planes']

def load(fn):
    ser, iv = [], {}
    for l in open(fn, errors='replace'):
        m = re.match(r'serial: (\S+)\s+(\d) ([0-9A-F]{8}) ([0-9A-F]{8})', l)
        if m:
            a, b = int(m.group(3), 16), int(m.group(4), 16)
            sl = lambda x: ((x >> 8) & 0x1FF) * 227 + (x & 0xFF)
            ser.append((m.group(1), m.group(2), 2 * (sl(b) - sl(a))))
        m = re.match(r'iv +(\d+): +(\d+) clocks of 7M, ideal +(\d+); +(\d+) cycles \((\d+) w, (\d+) r, (\d+) fetch\): 4 each +(\d+), DMA +(\d+), grid +(\d+), other waits (-?\d+); '
                     r'no cycle +(-?\d+): asked (\d+), hand-over (\d+), settle (\d+), core (\d+); the core waits: queue full (\d+), drain (\d+), own cycle (\d+), other (\d+); (\d+) system clocks, (\d+) instructions', l)
        if m: iv[int(m.group(1))] = [int(x) for x in m.groups()[1:]]
    return ser, iv

def table(ser):
    names = []
    for n, _, _ in ser:
        if n not in names: names.append(n)
    t = {(n, m): v for n, m, v in ser}
    return names, t

ser, iv = load(sys.argv[1])
names, t = table(ser)
ms = sorted({m for _, m, _ in ser})
print('loop      ' + ''.join('%9s' % MODES['0456'.index(m)] for m in ms))
for n in names: print('%-10s' % n + ''.join('%9d' % t[(n, m)] for m in ms))
if len(sys.argv) > 2:
    ser2, _ = load(sys.argv[2]); names2, t2 = table(ser2)
    print('\n' + sys.argv[2])
    for n in names2: print('%-10s' % n + ''.join('%9d' % t2[(n, m)] for m in ms))
    print('\nthe first as a percentage of the second')
    for n in names: print('%-10s' % n + ''.join('%8.1f%%' % (100.0 * t[(n, m)] / t2[(n, m)]) if t2.get((n, m)) else '        -' for m in ms))
print('\nwhere the clocks of 7M went (the bench\'s account; an interval is the loop and the second read of the beam)')
print('%-9s %-8s %6s %6s %5s %6s %5s %5s %5s | %6s %6s %6s %6s | %6s %6s %6s | %7s' % ('loop', 'display', 'clocks', 'ideal', 'cyc', '4 each', 'DMA', 'grid', 'other', 'no cyc', 'asked', 'hand', 'core', 'q full', 'drain', 'own', 'insns'))
for i, (n, m, v) in enumerate(ser):
    if i + 1 not in iv: continue
    T, I, cyc, cw, cr, cf, four, dma, grid, oth, idle, asked, hand, settle, core, wfull, wdrain, wown, woth, sysclk, insn = iv[i + 1]
    print('%-9s %-8s %6d %6d %5d %6d %5d %5d %5d | %6d %6d %6d %6d | %6d %6d %6d | %7d' % (n, MODES['0456'.index(m)], T, I, cyc, four, dma, grid, oth, idle, asked, hand + settle, core, wfull, wdrain, wown, insn))
