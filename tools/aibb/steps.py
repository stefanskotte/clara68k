#!/usr/bin/env python3
"""Prints the steps for `mouse` that run AIBB 6.5's tests one after the other (positions read off its screen).

usage: steps.py cpu math wait [test ...]    cpu: 0 = 68000 code, 1 = 68020+ code;  math: 0 = standard, 1 = coprocessor
The start takes 1,000 fiftieths; each test then gets `wait` fiftieths, so its result is on the screen just before
frame 1000 + (n + 1) * wait.  Without test names all twenty are run, in the order of the screen's rows.
"""
import sys
GRID = [["EmuTest", "EllipseTest", "LineTest", "InstTest"], ["WritePixel", "Matrix", "Savage", "Flops"],
        ["Sieve", "IMath", "FMath", "TranTest"], ["Dhrystone", "MemTest", "FMatrix", "FTrace"],
        ["Sort", "TGTest", "BeachBall", "CplxTest"]]
XS, YS = [392, 456, 532, 604], [144, 157, 169, 181, 193]
POS = {n: (XS[c], YS[r]) for r, row in enumerate(GRID) for c, n in enumerate(row)}
ALL = [n for row in GRID for n in row]
FP = ["FMath", "Savage", "FMatrix", "Flops", "TranTest", "BeachBall", "FTrace", "CplxTest"]
def click(x, y, after): return "m%d,%d w20 l w%d" % (x, y, after - 20)
if __name__ == "__main__":
    cpu, math, wait = int(sys.argv[1]), int(sys.argv[2]), int(sys.argv[3])
    tests = sys.argv[4:] or ALL
    if tests == ["fp"]: tests = FP
    s = ["w600", click(432, 124, 100), click(504, 119, 100)]      # the two notices at the start (no preferences, no requester library)
    s += [click(532, 87, 50)] * cpu + [click(596, 87, 50)] * math  # this machine's code types
    s += [click(532, 120, 50)] * cpu + [click(596, 120, 50)] * math  # the same for the A3000-25
    s.append("w%d" % (400 - 100 * (cpu + math)))
    s += [click(*POS[t], wait) for t in tests]
    print(" ".join(s))
