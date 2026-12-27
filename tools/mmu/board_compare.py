#!/usr/bin/env python3
"""board_compare.py: a result file of one of the two MMU probes, from a board, against the real chip's file.

  python3 board_compare.py RESULT.txt [-v]         RESULT.txt: mmuprobe.txt or mmuprobe2.txt as the probe wrote it
  python3 board_compare.py --selftest RESULT.txt   the tool's own check (below)
  --image-base HEX   where the probe's image begins in RESULT.txt, if it is not the binary that ran on the chip
                     (the simulation's bench links the probe with its own start-up code, at 0: --image-base 0)
  --rerun-list FILE  the cases with rerun bits (below) must be exactly the names in FILE
  --strict           no allowance for rerun bits: for a text of the bench of core and block

The two probes (tools/mmu/probe, tools/mmu/probe2) ran on a real MC68030 (the owner's A1200, 20 and 22 December
2026); what the chip answered is kept unchanged (tests/mmu/chip).  The simulation compares the core's answers
with those files by tb/mmu30/cmp_chip.py and a list of the differences that are known and explained
(tb/mmu30/explained_s8.txt, explained2_s8.txt; docs/MMU_SPEC.md sections 14 and 15).  This program makes the
same comparison for a file that comes from a board, with the same program, the same lists and the same options.

One thing is different on a board: the memory is somewhere else.  The simulation's bench gives the probe's
tables and pages the addresses of the chip's machine, and has the probe's own image at 0 (cmp_chip.py's -r moves
the chip's image addresses down to there).  A board has its own places.  Every result says where they were (the
line `program at ..., tables at ..., pages at ...`).  Before the comparison this program rewrites the board's
text as the bench would have written it:
  - every address that lies in the probe's tables and pages is moved to where the chip's machine had them;
  - every address after `A1=$` or `dob=` that lies in the probe's own image is written as its distance from the
    image's start.  The image's start is known from `program at`: that line names an address a fixed number of
    bytes into the image ($610 in the first probe's binary, 8 in the second's: the chip's file and the bench's
    -r value give it), and a board runs the very binary that ran on the chip.
  - (T1, 26 December 2026: found with the first files from a board) the probe fills its pages with a pattern: a
    long word holds its own address xor $5A5A5A58.  What a case reads from a page therefore depends on where
    the pages are.  A value that is such a pattern of an address in the probe's tables and pages is written as
    the pattern of that address on the chip's machine; and in a long word of a page that the text shows by its
    place (`P+$x=value`), each byte that still is the pattern's byte is written as the chip's machine's (a case
    that writes part of a long word leaves the rest of the pattern there).
Nothing else is changed.  An address or value that is moved wrongly, or not moved, shows as a case that differs:
it cannot hide a difference.

The rerun bits (T1; docs/MMU_SPEC.md section 14, D-24).  In the frame of a data fault this core sets RB, or RC
and RB, when the words behind the instruction had not arrived when the fault was taken; the chip's frames of
these cases have them clear.  Whether they have arrived depends on the machine: where the probe's slot lies in a
line of the instruction cache, and how long the memory takes.  A case that differs from the chip's only in these
two bits is counted as the same (or explained) and is named in a line of its own; RC without RB, a fault bit,
another cycle or another frame still fail (tb/mmu30/cmp_chip.py -p).

It finds its files beside itself (a hand-over folder: cmp_chip.py, chip/, explained_s8.txt, explained2_s8.txt)
or in the repository.  Python 3, no packages.  It has met the files of one board (the owner's Base64 Rev C in an
A500, Kickstart 3.1, 26 December 2026: tests/mmu/board/): both probes' files pass, with the rerun bits in eight
cases of the first and three of the second.  Its --selftest takes a result (the chip's own, a board's, or the
simulation's with --image-base 0), rewrites it as two boards would have written it and shows that the comparison
comes out the same, and that it fails when the addresses are not moved back, when a value read from a page is
wrong and when a special status word is wrong.  A `FAIL` from it on another board's file is a reason to send the
file, not a verdict.
"""
import os, re, subprocess, sys, tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
def find(*names):
    for n in names:
        p = os.path.join(HERE, n)
        if os.path.exists(p): return p
    sys.exit('board_compare: none of %s is beside this program' % ', '.join(names))

CMP = find('cmp_chip.py', '../../tb/mmu30/cmp_chip.py')
PROBE = {   # the first line's number -> the chip's file, the explained list, the groups that are compared, and
            # where the bench's comparison has the chip's image begin (tb/mmu30/run.sh's -r)
    '1': (('chip/mmuprobe.txt', '../../tests/mmu/chip/run1/mmuprobe.txt'), ('explained_s8.txt', '../../tb/mmu30/explained_s8.txt'), 'XSATF', 0x78017028),
    '2': (('chip/mmuprobe2.txt', '../../tests/mmu/chip/probe2/run1/mmuprobe2.txt'), ('explained2_s8.txt', '../../tb/mmu30/explained2_s8.txt'), 'QRF', 0x78017630),
}
TABLES = 0x100000       # the probe's tables and pages: one piece of memory of at most this size, from `tables at`
IMAGE = 0x80000         # the probe's own image, from its start (cmp_chip.py's own size for it)
WHERE = re.compile(r'program at ([0-9A-F]{8}), tables at ([0-9A-F]{8}), pages at ([0-9A-F]{8})')
ADDR = re.compile(r'(?<![0-9A-Fa-f])[0-9A-F]{8}(?![0-9A-Fa-f])')
FIELD = re.compile(r'(A1=\$|dob=)([0-9A-F]{8})')
SIGK = 0x5A5A5A58       # tools/mmu/probe/main.c: a page's long word holds its own address xor this
PLACE = re.compile(r'(P\+\$([0-9A-F]+)=)([0-9A-F]{8})(?![0-9A-Fa-f])')

def read(path): return open(path, 'rb').read().decode('latin-1')
def where(text, path):
    m = WHERE.search(text)
    if not m: sys.exit('board_compare: %s has no line `program at ..., tables at ..., pages at ...`: it is not a probe\'s result, or it stopped before that line' % path)
    return [int(x, 16) for x in m.groups()]

def move(text, base, tab, to_base, to_tab, label=None, pages=None):
    """The text with the addresses of the probe's tables and pages moved from `tab` to `to_tab`, and the image's
    addresses after A1=$ and dob= moved from `base` to `to_base`; and the pages' pattern with them (pages: where
    the text's line says the pages are).  label: the line that says where is written again with these three
    numbers (the selftest's pretended board); otherwise it is left as it is."""
    def t(m):
        v = int(m.group(0), 16)
        if tab <= v < tab + TABLES: return '%08X' % (v - tab + to_tab)
        if tab <= v ^ SIGK < tab + TABLES: return '%08X' % (((v ^ SIGK) - tab + to_tab) ^ SIGK)     # a page's pattern
        return m.group(0)
    def pl(m):          # a long word of a page, shown by its place: the bytes that are still the pattern's
        a = pages + int(m.group(2), 16); v = int(m.group(3), 16)
        here, there = (a & ~3) ^ SIGK, ((a & ~3) - tab + to_tab) ^ SIGK
        for sh in (24, 16, 8, 0):
            if (v >> sh) & 0xFF == (here >> sh) & 0xFF: v = v & ~(0xFF << sh) | there & (0xFF << sh)
        return m.group(1) + '%08X' % v
    def g(m):
        v = int(m.group(2), 16)
        return m.group(1) + ('%08X' % (v - base + to_base) if base <= v < base + IMAGE and not tab <= v < tab + TABLES else m.group(2))
    out = []
    for line in text.split('\n'):
        if WHERE.search(line):
            out.append(WHERE.sub('program at %08X, tables at %08X, pages at %08X' % label, line) if label else line); continue
        line = FIELD.sub(g, line)                          # (the image's addresses first: every rule looks at the board's own places)
        if pages is not None:
            # (a place's value is done here and kept from the rule for whole values by a mark that no rule matches)
            line = PLACE.sub(lambda m: pl(m)[:-4] + '\x00' + pl(m)[-4:], line)
        out.append(ADDR.sub(t, line).replace('\x00', ''))
    return '\n'.join(out)

def probe(text, path):
    m = re.match(r'mmuprobe ([12]),', text)
    if not m: sys.exit('board_compare: %s does not begin with `mmuprobe 1,` or `mmuprobe 2,`' % path)
    chipf, expl, groups, reloc = PROBE[m.group(1)]
    chipf = find(*chipf)
    return m.group(1), chipf, find(*expl), groups, reloc, where(read(chipf), chipf)

RERUN_LIST, STRICT = None, False
def compare(text, path, verbose, quiet=False, image=None):
    n, chipf, expl, groups, reloc, chip = probe(text, path)
    ours = where(text, path)
    if ours[2] - ours[1] != chip[2] - chip[1]: sys.exit('board_compare: the pages lie %X behind the tables here and %X on the chip\'s machine: not the same probe' % (ours[2] - ours[1], chip[2] - chip[1]))
    base = ours[0] - (chip[0] - reloc) if image is None else image
    moved = move(text, base, ours[1], 0, chip[1], pages=ours[2])     # as the bench would have written it
    with tempfile.NamedTemporaryFile('wb', suffix='.txt', delete=False) as f: f.write(moved.encode('latin-1'))
    try:
        # -m 0E08: the bits of a frame's special status word the manual does not define; -d: a frame's dump is
        # not compared (its defined fields are in the case's line); -r: the chip's image addresses to the bench's
        r = subprocess.run([sys.executable, CMP, f.name, chipf, '-g', groups, '-m', '0E08', '-r', '%X' % reloc, '-d', '-x', expl] + (['-v'] if verbose else [])
                           + ([] if STRICT else ['-p']) + (['-P', RERUN_LIST] if RERUN_LIST and not STRICT else []),
                           capture_output=True, text=True)
    finally: os.unlink(f.name)
    if not quiet:
        print('mmuprobe %s; this machine: image from %08X, tables at %08X; the chip\'s machine: %08X, %08X' % (n, base & 0xFFFFFFFF, ours[1], reloc, chip[1]))
        if not re.search(r'^END', text, re.M): print('NOTE: the file does not end with END: the probe did not finish, or the file is cut')
        sys.stdout.write(r.stdout); sys.stderr.write(r.stderr)
    return r.returncode, (r.stdout.strip().split('\n') or [''])[-1]

def selftest(text, path, image):
    n, chipf, expl, groups, reloc, chip = probe(text, path)
    here = where(text, path); off = chip[0] - reloc
    base = here[0] - off if image is None else image
    code, last = compare(text, path, False, True, image)
    print('as it is:                         %s' % last)
    ok = True
    # the same result as two boards might have written it (fast RAM at $08000000 and at $00200000), and one with
    # the tables moved and the image not: the answer must be the same line
    for b, t in ((0x08011D30, 0x08060000), (0x00233F58, 0x00280000), (base, 0x08060000)):
        there = move(text, base, here[1], b, t, (b + off, t, t + here[2] - here[1]), pages=here[2])
        c2, l2 = compare(there, path, False, True, b if b == base and image is not None else None)
        print('image at %08X, tables %08X: %s' % (b, t, l2)); ok &= (c2, l2) == (code, last)
    # must-fail: a board's text whose line says other places than its addresses have
    t = 0x08060000
    c3, l3 = compare(move(text, base, here[1], base, t, pages=here[2]), path, False, True, image)
    print('must fail (tables elsewhere than the file says): %s' % l3); ok &= c3 != 0
    b = 0x08011D30
    c4, l4 = compare(move(text, base, here[1], b, here[1], (base + off, here[1], here[2])), path, False, True, image)
    print('must fail (image elsewhere than the file says):  %s' % l4); ok &= c4 != 0
    # (T1) must-fail: one value read from a page wrong by one bit; one special status word wrong, in each of four
    # ways; and the one change that is allowed: RB set in a data fault's frame that has it clear
    case = re.compile(r'^[%s][0-9]' % groups)
    def change(rx, f):
        """The text with the first match of rx in a case's line of the compared groups rewritten by f, or None."""
        lines = text.split('\n')
        for i, l in enumerate(lines):
            if not case.match(l): continue
            for m in rx.finditer(l):
                new = f(m)
                if new is not None:
                    lines[i] = l[:m.start()] + new + l[m.end():]
                    return '\n'.join(lines), l.split(' ')[0]
        return None, None
    def pat(m):
        v = int(m.group(0), 16)
        return '%08X' % (v ^ 0x100) if here[2] <= v ^ SIGK < here[1] + TABLES else None
    def ssw(x, need=0x0100, free=0xF000):
        def f(m):
            v = int(m.group(1), 16)
            return 'ssw=%04X' % (v ^ x) if v & need == need and not v & free else None
        return f
    SSW = re.compile(r'ssw=([0-9A-F]{4})')
    for what, rx, f, must in (('a value read from a page, one bit wrong', ADDR, pat, 'fail'),
                              ('a special status word with another function code', SSW, ssw(0x0002), 'fail'),
                              ('a special status word with a write for a read', SSW, ssw(0x0040), 'fail'),
                              ('a special status word with RC and without RB', SSW, ssw(0x2000), 'fail'),
                              ('a special status word with FC, RC and RB', SSW, ssw(0xB000), 'fail'),
                              ('RB set in a data fault\'s frame: the one change that is allowed', SSW, ssw(0x1000), 'same')):
        there, name = change(rx, f)
        if there is None: print('%s: no place for it in this file' % what); ok = False; continue
        c5, l5 = compare(there, path, False, True, image)
        if must == 'fail': print('must fail (%s, in %s): %s' % (what, name, l5)); ok &= c5 != 0
        else: print('must be as before (%s, in %s): %s' % (what, name, l5)); ok &= (c5 == 0) == (code == 0) and l5 == last
    global STRICT
    if not STRICT:
        there, name = change(SSW, ssw(0x1000))
        STRICT = True
        c6, l6 = compare(there, path, False, True, image)
        STRICT = False
        print('must fail (the same with --strict, as the bench of core and block is compared): %s' % l6); ok &= c6 != 0
    print('selftest: %s' % ('pass' if ok else 'FAIL')); sys.exit(0 if ok else 1)

def main():
    a = sys.argv[1:]; image = None
    global RERUN_LIST, STRICT
    if '--image-base' in a: i = a.index('--image-base'); image = int(a[i + 1], 16); del a[i:i + 2]
    if '--rerun-list' in a: i = a.index('--rerun-list'); RERUN_LIST = a[i + 1]; del a[i:i + 2]
    if '--strict' in a: STRICT = True; a.remove('--strict')
    if len(a) == 2 and a[0] == '--selftest': selftest(read(a[1]), a[1], image)
    v = '-v' in a
    if v: a.remove('-v')
    if len(a) != 1: sys.exit(__doc__)
    sys.exit(compare(read(a[0]), a[0], v, image=image)[0])

main()
