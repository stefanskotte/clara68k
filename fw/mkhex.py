#!/usr/bin/env python3
# mkhex.py: a binary file as 512 long words of hex, one per line (the boot ROM's block RAM).
# Written from scratch for this project.
import sys
d = open(sys.argv[1], 'rb').read()
if len(d) > 2048:
    sys.exit('boot ROM image is larger than 2 KB')
d += bytes(2048 - len(d))
with open(sys.argv[2], 'w') as f:
    for i in range(0, 2048, 4):
        f.write('%08X\n' % int.from_bytes(d[i:i + 4], 'big'))
