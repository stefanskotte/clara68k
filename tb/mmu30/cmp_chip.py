#!/usr/bin/env python3
"""tb/mmu30/cmp_chip.py: a probe's text from the core with its MMU block against the chip's file (session S5).

  cmp_chip.py OURS CHIP [-g LETTERS] [-x EXPLAINED] [-v] [-m HEX] [-r HEX] [-d]

  -m HEX  (S6) bits of a frame's special status word that are not compared (D-6 of docs/MMU_SPEC.md section 14:
          $0E08, the bits the manual does not define); of a fetch fault's word (DF clear) the low byte neither
  -r HEX  (S6) the chip's machine had the probe's own image that much higher than the bench has it: a value
          after `A1=$` or `dob=` in the chip's text that lies in the image is moved down by it
  -d      (S6) the lines of a frame's dump are not compared (the frame's defined fields are in the case's line;
          the rest is each processor's own)

Both files are the probe's result text (tools/mmu/probe, tools/mmu/probe2).  A case is a line that starts with a
name (a letter and digits, then perhaps a step's letter and words) and ` | `; lines that follow it and start with
two spaces belong to it (a frame).  The second probe's check sum at the end of a line (` ~XXXX`) is left out.
For every case of the groups asked for (-g, default SAT) the two texts must be the same, character for character.
A case that differs and is named in EXPLAINED (lines: a regular expression of the name, a tab or two spaces, the
reason, and perhaps a tab or two spaces and a second regular expression) is counted as explained; with the second
expression only if the two texts are the same once everything it matches is taken out.  Any other difference, or a
case the chip's file has and ours has not, fails.
"""
import re, sys

SSWMASK, RELOC, NODUMP = 0, 0, False

def norm(line, chip):
    if SSWMASK:
        def f(m):
            v = int(m.group(1), 16) & ~SSWMASK
            if not v & 0x100: v &= 0xFF00
            return 'ssw=%04X' % v
        line = re.sub(r'ssw=([0-9A-F]{4})', f, line)
    if RELOC and chip:
        def g(m):
            v = int(m.group(2), 16)
            return m.group(1) + ('%08X' % (v - RELOC) if RELOC <= v < RELOC + 0x80000 else m.group(2))
        line = re.sub(r'(A1=\$|dob=)([0-9A-F]{8})', g, line)
    return line

def cases(path, chip=False):
    out, order, cur = {}, [], None
    for raw in open(path, 'rb').read().decode('latin-1').split('\n'):
        line = norm(re.sub(r' ~[0-9A-F]{4}$', '', raw.rstrip('\r')), chip)
        m = re.match(r'^([A-Z][0-9][0-9A-Za-z.]*(?: [^|]*?)?) \| ', line)
        if m:
            cur = m.group(1).strip()
            if cur in out: cur = cur + '#2'
            out[cur] = [line]; order.append(cur)
        elif line.startswith('  ') and cur:
            if not NODUMP: out[cur].append(line)
        else: cur = None
    return out, order

def main():
    a = sys.argv[1:]
    groups, expl, verbose = 'SAT', [], '-v' in a
    if '-v' in a: a.remove('-v')
    if '-g' in a: i = a.index('-g'); groups = a[i + 1]; del a[i:i + 2]
    global SSWMASK, RELOC, NODUMP
    if '-m' in a: i = a.index('-m'); SSWMASK = int(a[i + 1], 16); del a[i:i + 2]
    if '-r' in a: i = a.index('-r'); RELOC = int(a[i + 1], 16); del a[i:i + 2]
    if '-d' in a: NODUMP = True; a.remove('-d')
    if '-x' in a:
        i = a.index('-x')
        for l in open(a[i + 1]):
            l = l.rstrip('\n')
            if l and not l.startswith('#'):
                f = re.split(r'\t+|  +', l, maxsplit=2)
                expl.append((re.compile(f[0] + '$'), f[1], re.compile(f[2]) if len(f) > 2 else None))
        del a[i:i + 2]
    ours, _ = cases(a[0]); chip, order = cases(a[1], True)
    n = same = explained = 0; bad = []; per = {}
    for name in order:
        if name[0] not in groups: continue
        n += 1; g = per.setdefault(name[0], [0, 0, 0, 0]); g[0] += 1
        if name in ours and ours[name] == chip[name]: same += 1; g[1] += 1; continue
        why = None
        for p, w, mask in expl:
            if not p.match(name): continue
            # with a third field the explanation holds only if nothing but what that expression matches differs
            if mask is None or (name in ours and [mask.sub('#', x) for x in ours[name]] == [mask.sub('#', x) for x in chip[name]]):
                why = w; break
        if why is not None:
            explained += 1; g[2] += 1
            if verbose: print('explained %s: %s' % (name, why))
            continue
        g[3] += 1; bad.append(name)
    for name in bad[:40] if not verbose else bad:
        print('DIFFERS %s' % name)
        print('   chip: %s' % ' / '.join(chip[name])[:1200])
        print('   ours: %s' % (' / '.join(ours[name])[:1200] if name in ours else '(no such line)'))
    for g in sorted(per):
        print('group %s: %d cases, %d the same, %d explained, %d differ' % (g, *per[g]))
    print('%s: %d cases of groups %s, %d the same as the chip, %d explained, %d differ' % ('PASS' if not bad else 'FAIL', n, groups, same, explained, len(bad)))
    sys.exit(1 if bad else 0)

main()
