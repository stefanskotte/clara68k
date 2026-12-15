#!/usr/bin/env python3
# mkhex.py in.bin out.hex [bytes]: a binary file as long words of hex, one per line, filled up with
# zeros to the given size (2,048 bytes, the boot ROM's block RAM, if none is given).
# Written from scratch for this project.
import sys
n = int(sys.argv[3], 0) if len(sys.argv) > 3 else 2048
d = open(sys.argv[1], 'rb').read()
if len(d) > n:
    sys.exit('%s is larger than %d bytes' % (sys.argv[1], n))
d += bytes(n - len(d))
with open(sys.argv[2], 'w') as f:
    for i in range(0, n, 4):
        f.write('%08X\n' % int.from_bytes(d[i:i + 4], 'big'))
