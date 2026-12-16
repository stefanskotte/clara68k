#!/usr/bin/env python3
"""Makes an AmigaOS load file from an m68k ELF file linked at address 0 with its relocations kept (ld -q).

usage: mkhunk.py in.elf out      Session A10, part 2.  One code hunk with everything in it, the zeroed data included.
The load file format is Commodore's documented one: HUNK_HEADER, HUNK_CODE, HUNK_RELOC32, HUNK_END.
"""
import struct, sys
R_32, R_16, R_8, R_PC32, R_PC16, R_PC8 = 1, 2, 3, 4, 5, 6

def main(src, dst):
    e = open(src, 'rb').read()
    assert e[:6] == b'\x7fELF\x01\x02', 'not a big-endian 32-bit ELF file'
    shoff, = struct.unpack('>I', e[32:36]); n, = struct.unpack('>H', e[48:50])
    sec = [struct.unpack('>10I', e[shoff + 40 * i:shoff + 40 * i + 40]) for i in range(n)]
    img, rel = bytearray(), []
    for _, typ, flags, addr, off, size, *_ in sec:
        if flags & 2 and size:                                          # SHF_ALLOC
            if len(img) < addr + size: img += bytes(addr + size - len(img))
            if typ == 1: img[addr:addr + size] = e[off:off + size]
    for _, typ, _, _, off, size, _, info, _, ent in sec:
        if typ != 4 or not sec[info][2] & 2: continue                  # RELA of a loaded section
        for p in range(off, off + size, ent):
            where, what, _ = struct.unpack('>IIi', e[p:p + 12])
            t = what & 255
            if t == R_32: rel.append(where)
            else: assert t in (0, R_PC32, R_PC16, R_PC8), 'relocation type %d at $%X cannot go into a load file' % (t, where)
    img += bytes(-len(img) % 4)
    words = len(img) // 4
    assert all(w % 2 == 0 and w + 4 <= len(img) for w in rel)
    o = struct.pack('>7I', 0x3f3, 0, 1, 0, 0, words, 0x3e9) + struct.pack('>I', words) + img
    if rel: o += struct.pack('>3I', 0x3ec, len(rel), 0) + b''.join(struct.pack('>I', r) for r in sorted(rel)) + struct.pack('>I', 0)
    o += struct.pack('>I', 0x3f2)
    open(dst, 'wb').write(o)
    print('%s: %d bytes, %d relocations' % (dst, len(o), len(rel)))

main(*sys.argv[1:3])
