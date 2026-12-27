#!/usr/bin/env python3
"""fixroot.py IMAGE [FIRST [BLOCKS]]: the root block of a volume that amitools' xdftool formatted, put as
the Amiga formats it (session D1, 27 December 2026).

xdftool leaves the file system's name ("DOS\\0", "DOS\\1", ...) in the long word at 496 of the root block.  On a
volume the Amiga formatted that long word is 0: it is where a directory block has the next block of its hash
chain.  Kickstart 3.1 does not look there in normal use.  When it has to validate the volume (the bitmap's flag
in the root block is clear: the machine was reset or switched off within about a second of a write), it takes
the long word for a block number and stops with the requester "Error validating <name>: Block 1146049281 out
of range", and the volume can then only be read.  Seen in tb/ide/speed.sh; nothing of the board's.

IMAGE is a floppy image, or a hard disk image whose volume begins FIRST blocks of 512 bytes into the file and
is BLOCKS long (default: from FIRST to the file's end).  The root block is the middle one, as the file system
places it for two reserved blocks.  The long word is set to 0 and the block's check sum made again.  A root
block that already has 0 there is left alone.  Status 1 and no change if the block is not a root block."""
import struct, sys

def main(a):
    if len(a) < 2: print(__doc__); return 2
    first = int(a[2]) if len(a) > 2 else 0
    with open(a[1], 'r+b') as f:
        f.seek(0, 2); n = int(a[3]) if len(a) > 3 else f.tell() // 512 - first
        at = (first + (n - 1 + 2) // 2) * 512
        f.seek(at); L = list(struct.unpack('>128L', f.read(512)))
        if L[0] != 2 or L[127] != 1 or sum(L) & 0xFFFFFFFF:
            print("%s: block %d is not a root block; nothing changed" % (a[1], at // 512)); return 1
        if L[124] == 0: print("%s: the root block (%d) already has 0 at 496" % (a[1], at // 512)); return 0
        was = L[124]; L[124] = 0; L[5] = 0; L[5] = -sum(L) & 0xFFFFFFFF
        f.seek(at); f.write(struct.pack('>128L', *L))
    print("%s: the root block (%d) had $%08X at 496; now 0" % (a[1], at // 512, was)); return 0

if __name__ == '__main__': sys.exit(main(sys.argv))
