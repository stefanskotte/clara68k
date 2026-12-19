#!/usr/bin/env python3
"""loops.py harness.o check.o: fpucheck's ten timing loops must be the probe's, byte for byte (tb0 up to the next label)."""
import subprocess, sys
def part(obj, first, last):
    subprocess.check_call(['m68k-elf-objcopy', '-O', 'binary', '-j', '.text', obj, obj + '.bin'])
    s = {f[2]: int(f[0], 16) for f in (l.split() for l in subprocess.check_output(['m68k-elf-nm', obj], text=True).splitlines()) if len(f) == 3}
    return open(obj + '.bin', 'rb').read()[s[first]:s[last]]
p, c = part(sys.argv[1], 'tb0', 'bu0'), part(sys.argv[2], 'tb0', 'tbend')
if p != c: sys.exit('the timing loops are not the probe\'s (%d and %d bytes)' % (len(c), len(p)))
print('the ten timing loops are the probe\'s, byte for byte (%d bytes)' % len(p))
