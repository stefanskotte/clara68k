#!/usr/bin/env python3
"""board_compare.py: a result file of one of the two MMU probes, from a board, against the real chip's file.

  python3 board_compare.py RESULT.txt [-v]         RESULT.txt: mmuprobe.txt or mmuprobe2.txt as the probe wrote it
  python3 board_compare.py --selftest RESULT.txt   the tool's own check (below)

The two probes (tools/mmu/probe, tools/mmu/probe2) ran on a real MC68030 (the owner's A1200, 20 and 22 December
2026); what the chip answered is kept unchanged (tests/mmu/chip).  The simulation compares the core's answers
with those files by tb/mmu30/cmp_chip.py and a list of the differences that are known and explained
(tb/mmu30/explained_s8.txt, explained2_s8.txt; docs/MMU_SPEC.md sections 14 and 15).  This program makes the
same comparison for a file that comes from a board, with the same program and the same lists.

One thing is different on a board: the memory is somewhere else.  The simulation gives the probe the addresses
of the chip's machine, so the two texts can be compared as they are; a board gives it its own.  Both files say
where everything was (the line `program at ..., tables at ..., pages at ...`).  Before the comparison this
program moves, in the board's text, every address that lies in the probe's tables and pages to where the chip's
machine had it, and every address after `A1=$` or `dob=` that lies in the probe's own image likewise.  Nothing
else is changed.  An address that is moved wrongly, or not moved, shows as a case that differs: it cannot hide
a difference.

It finds its files beside itself (a hand-over folder: cmp_chip.py, chip/, explained_s8.txt, explained2_s8.txt)
or in the repository.  Python 3, no packages.  THIS PROGRAM HAS NOT MET A FILE FROM A BOARD YET (26 December
2026): its --selftest takes a result of the simulation, moves its addresses as a board would have them and
shows that the comparison comes out the same.  A `FAIL` from it on a board's file is a reason to send the file,
not a verdict.
"""
import os, re, subprocess, sys, tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
def find(*names):
    for n in names:
        p = os.path.join(HERE, n)
        if os.path.exists(p): return p
    sys.exit('board_compare: none of %s is beside this program' % ', '.join(names))

CMP = find('cmp_chip.py', '../../tb/mmu30/cmp_chip.py')
PROBE = {   # the first line's number -> the chip's file, the explained list, the groups that are compared
    '1': (('chip/mmuprobe.txt', '../../tests/mmu/chip/run1/mmuprobe.txt'), ('explained_s8.txt', '../../tb/mmu30/explained_s8.txt'), 'XSATF'),
    '2': (('chip/mmuprobe2.txt', '../../tests/mmu/chip/probe2/run1/mmuprobe2.txt'), ('explained2_s8.txt', '../../tb/mmu30/explained2_s8.txt'), 'QRF'),
}
TABLES = 0x100000       # the probe's tables and pages: one piece of memory of at most this size, from `tables at`
BEFORE, AFTER = 0x1000, 0x40000   # the probe's own image around `program at`
WHERE = re.compile(r'program at ([0-9A-F]{8}), tables at ([0-9A-F]{8}), pages at ([0-9A-F]{8})')

def read(path): return open(path, 'rb').read().decode('latin-1')
def where(text, path):
    m = WHERE.search(text)
    if not m: sys.exit('board_compare: %s has no line `program at ..., tables at ..., pages at ...`: it is not a probe\'s result, or it stopped before that line' % path)
    return [int(x, 16) for x in m.groups()]

def move(text, frm, to, label=False):
    """The text with its addresses moved from one machine's places (program, tables, pages) to another's.
    label: the line that says where is written for the new places too (the selftest's pretended board)."""
    (p0, t0, g0), (p1, t1, g1) = frm, to
    if g0 - t0 != g1 - t1: sys.exit('board_compare: the pages lie %X behind the tables here and %X on the chip\'s machine: not the same probe' % (g0 - t0, g1 - t1))
    def tab(m):
        v = int(m.group(0), 16)
        return '%08X' % (v - t0 + t1) if t0 <= v < t0 + TABLES else m.group(0)
    def img(m):
        v = int(m.group(2), 16)
        return m.group(1) + ('%08X' % (v - p0 + p1) if p0 - BEFORE <= v < p0 + AFTER and not t0 <= v < t0 + TABLES else m.group(2))
    out = []
    for line in text.split('\n'):
        if WHERE.search(line):                                   # the line that says where: left as it is
            out.append(WHERE.sub('program at %08X, tables at %08X, pages at %08X' % to, line) if label else line); continue
        line = re.sub(r'(?<![0-9A-Fa-f])[0-9A-F]{8}(?![0-9A-Fa-f])', tab, line)
        out.append(re.sub(r'(A1=\$|dob=)([0-9A-F]{8})', img, line))
    return '\n'.join(out)

def compare(text, path, verbose, quiet=False):
    m = re.match(r'mmuprobe ([12]),', text)
    if not m: sys.exit('board_compare: %s does not begin with `mmuprobe 1,` or `mmuprobe 2,`' % path)
    chipf, expl, groups = PROBE[m.group(1)]
    chipf, expl = find(*chipf), find(*expl)
    ours, chip = where(text, path), where(read(chipf), chipf)
    moved = move(text, ours, chip)
    with tempfile.NamedTemporaryFile('wb', suffix='.txt', delete=False) as f: f.write(moved.encode('latin-1'))
    try:
        # -m 0E08: the bits of a frame's special status word the manual does not define; -d: a frame's dump is
        # not compared (its defined fields are in the case's line).  No -r: the addresses are moved here.
        r = subprocess.run([sys.executable, CMP, f.name, chipf, '-g', groups, '-m', '0E08', '-d', '-x', expl] + (['-v'] if verbose else []),
                           capture_output=True, text=True)
    finally: os.unlink(f.name)
    if not quiet:
        print('mmuprobe %s; this machine: program at %08X, tables at %08X; the chip\'s machine: %08X, %08X' % (m.group(1), ours[0], ours[1], chip[0], chip[1]))
        if not re.search(r'^END', text, re.M): print('NOTE: the file does not end with END: the probe did not finish, or the file is cut')
        sys.stdout.write(r.stdout); sys.stderr.write(r.stderr)
    return r.returncode, r.stdout.strip().split('\n')[-1]

def main():
    a = sys.argv[1:]
    if len(a) == 2 and a[0] == '--selftest':
        text = read(a[1]); here = where(text, a[1])
        code, last = compare(text, a[1], False, True)
        print('as it is:           %s' % last)
        ok = True
        # the same result with its addresses where two boards might have them (fast RAM at $08000000 and at
        # $00200000), and one with the tables moved and the image not: the answer must be the same line
        for p, t in ((0x08012340, 0x08060000), (0x00234568, 0x00280000), (here[0], 0x08060000)):
            there = (p, t, t + here[2] - here[1])
            c2, l2 = compare(move(text, here, there, True), a[1], False, True)
            print('moved to %08X, %08X: %s' % (p, t, l2)); ok &= (c2, l2) == (code, last)
        # must-fail: a board's text whose addresses are NOT moved back must differ
        t = 0x08060000; bad = move(text, here, (here[0], t, t + here[2] - here[1]))       # (the line that says where is left)
        c3, l3 = compare(bad, a[1], False, True)
        print('must fail (tables elsewhere than the file says): %s' % l3); ok &= c3 != 0
        print('selftest: %s' % ('pass' if ok else 'FAIL')); sys.exit(0 if ok else 1)
    v = '-v' in a
    if v: a.remove('-v')
    if len(a) != 1: sys.exit(__doc__)
    sys.exit(compare(read(a[0]), a[0], v)[0])

main()
