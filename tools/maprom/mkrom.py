#!/usr/bin/env python3
"""Makes a file that has the outside of a Kickstart and nothing of one inside: for tests of `maprom` (session M1).

usage: mkrom.py out size [key=value ...]
  size      bytes (262144 and 524288 are a Kickstart's)
  start=HEX the address in the jump at offset 4 (default: $F800D2, or $FC00D2 for 262,144 bytes)
  ver=V.R   the version words at offset 12 (default 99.1)
  bad=sum | len | magic | no11 | swap | enc      one thing wrong: the checksum, the stored length, the jump in the
            first long word, the first byte, every word's two bytes exchanged, or the header of an encrypted ROM
            file in front
  standin=1 instead of all that: `size` bytes whose block N of 512 bytes is "MAPROMKS", N as a long word, and zeros.
            tb/boot's cardrom= gives such a file a real Kickstart's contents in the simulator's memory only
The layout is the documented one: a word $1114 (512 KB) or $1111 (256 KB), a JMP to the start, the version at 12,
the length 20 bytes before the end, the numbers of the autovectors in the last 16 bytes, and a long word 24 bytes
before the end that makes the sum of all long words (with the carry added back) $FFFFFFFF.  The inside is a
pattern.  Nothing of Commodore's is in it.
"""
import struct, sys

def make(size, start=None, ver=(99, 1), bad=None):
    d = bytearray(size)
    for i in range(0, size - 3, 4): struct.pack_into('>I', d, i, (i * 2654435761 + 0x4D31) & 0xFFFFFFFF)
    if start is None: start = 0xFC00D2 if size == 0x40000 else 0xF800D2
    struct.pack_into('>HHI', d, 0, 0x1111 if size == 0x40000 else 0x1114, 0x4EF9, start)
    struct.pack_into('>HHHH', d, 8, 0, 0xFFFF, ver[0], ver[1])
    if size >= 64:
        struct.pack_into('>I', d, size - 0x14, size if bad != 'len' else size // 2)
        for i in range(8): struct.pack_into('>H', d, size - 16 + 2 * i, 0x18 + i)
        struct.pack_into('>I', d, size - 0x18, 0)
        s = 0
        for i in range(0, size - 3, 4):
            s += struct.unpack_from('>I', d, i)[0]
            if s > 0xFFFFFFFF: s -= 0xFFFFFFFF
        struct.pack_into('>I', d, size - 0x18, (0xFFFFFFFF - s) & 0xFFFFFFFF)
        if bad == 'sum': d[0x100] ^= 1
    if bad == 'magic': d[2] = 0x60
    if bad == 'no11': d[0] = 0x4E
    if bad == 'swap':
        for i in range(0, size - 1, 2): d[i], d[i + 1] = d[i + 1], d[i]
    if bad == 'enc': d = bytearray(b'AMIROMTYPE1') + d
    return bytes(d)

if __name__ == '__main__':
    kv = dict(a.split('=', 1) for a in sys.argv[3:])
    if kv.get('standin'):
        n = int(sys.argv[2], 0) // 512
        open(sys.argv[1], 'wb').write(b''.join(b'MAPROMKS' + struct.pack('>I', i) + bytes(500) for i in range(n))); sys.exit(0)
    v = tuple(int(x) for x in kv.get('ver', '99.1').split('.'))
    open(sys.argv[1], 'wb').write(make(int(sys.argv[2], 0), int(kv['start'], 16) if 'start' in kv else None, v, kv.get('bad')))
