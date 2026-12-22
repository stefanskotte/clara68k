#!/usr/bin/env python3
"""tb/mmu30/ztimes.py: the times of group Z of the second probe, ours beside the chip's (C-6 of docs/MMU_SPEC.md
section 15).  For information: nothing is checked.

    ztimes.py OURS CHIP

Each line of group Z is 1,000 turns of a loop; the least of five runs is taken and the loop alone (Z00, or the
line of the same cache setting from Z10 on, or the MOVEM of Z30 on is left in) is taken off.  Ours are clocks of
the bench of core and block (memory answers in the next clock, no adapter), also as time at 85.13 MHz; the
chip's are E-clock ticks of the owner's machine (a 68030 at 50 MHz), also as its own clocks."""
import re, sys

def read(path):
    z, hz = {}, None
    for l in open(path, errors="replace"):
        m = re.match(r"(Z\d\d) time 1000 x (.*?) \| least (\d+) most (\d+) ticks", l)
        if m: z[m.group(1)] = (m.group(2), int(m.group(3)))
        m = re.match(r"Z E-clock (\d+) Hz", l)
        if m: hz = int(m.group(1))
    return z, hz

ours, ohz = read(sys.argv[1]); chip, chz = read(sys.argv[2])
def base(k): return "Z00" if k < "Z10" or k >= "Z30" else "Z%02d" % (10 + 4 * ((int(k[1:]) - 10) // 4))
print("group Z, one turn with the loop taken off: ours in clocks and ns (at %.2f MHz), the chip in ns and its clocks (50 MHz)" % (ohz / 1e6))
for k in sorted(chip):
    if k not in ours or k == base(k): continue
    o = (ours[k][1] - ours[base(k)][1]) / 1000.0
    c = (chip[k][1] - chip[base(k)][1]) / 1000.0 / chz * 1e9
    print("  %s %6.1f clocks %6.0f ns | chip %6.0f ns %5.1f clocks | %s" % (k, o, o / ohz * 1e9, c, c / 20.0, chip[k][0]))
