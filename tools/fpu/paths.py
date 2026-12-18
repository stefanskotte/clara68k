#!/usr/bin/env python3
"""Does the unit go through a macro program by the same words as the model of the programs does?  (Session A10, the speed round.)

usage: FPU_PROF=build/fpu/prof.txt tb/fpu/trans.sh ...; paths.py build/fpu/prof.txt
A result can be right on a path that was not meant, only later: a test of a number that is not there yet sends every argument the long
way round, and no result says so.  For every case with a normalised extended argument (from a register or from memory) the words that
tb_fpu.cpp saw are compared with those of fpmacro.run().  The model cuts a temporary's last bit a little differently, so a test at a
border may fall the other way: FACOS of a tiny argument makes the square root of a number next to 1, which is 1 in the model and
a little less in the unit, and the arc tangent's two halves meet there.  Those are counted; any other difference is a fault.
"""
import os, sys
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', 'ucode'))
import fpmacro as P
n = bad = known = 0
for line in open(sys.argv[1]):
    f = line.split()
    if len(f) < 3 or len(f[-1]) != 20: continue
    cmd, se, m = int(f[-2], 16), int(f[-1][:4], 16), int(f[-1][4:], 16)
    if not (cmd >> 13 == 0 or cmd & 0xfc00 == 0x4800) or cmd & 0x7f not in P.entry or not m >> 63 or se & 0x7fff in (0, 0x7fff): continue
    got = [int(x.split(':')[1]) for x in f[:-2] if not x.endswith(':end')][1:]         # (the first one is the table's word)
    try: P.run(cmd & 0x7f, (se >> 15, m << 8, (se & 0x7fff) - 16383 - 71))
    except AssertionError: continue                      # (what the model of the programs does not follow: above 2^63 and the like)
    n += 1
    if got != P.run.path[1:]:
        if cmd & 0x7f == 0x1c and (se & 0x7fff) < 16383 - 30: known += 1; continue
        bad += 1
        if bad <= 10: print('%04x %s: the unit %s, the model %s' % (cmd, f[-1], got, P.run.path[1:]))
print('paths: %d cases, %d different (and %d of FACOS near 0, where the model is the other one)' % (n, bad, known))
sys.exit(bad > 0)
