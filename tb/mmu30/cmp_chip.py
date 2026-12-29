#!/usr/bin/env python3
"""tb/mmu30/cmp_chip.py: a probe's text from the core with its MMU block against the chip's file (session S5).

  cmp_chip.py OURS CHIP [-g LETTERS] [-x EXPLAINED] [-v] [-m HEX] [-r HEX] [-d] [-p] [-P LIST] [-b]

  -m HEX  (S6) bits of a frame's special status word that are not compared (D-6 of docs/MMU_SPEC.md section 14:
          $0E08, the bits the manual does not define); of a fetch fault's word (DF clear) the low byte neither
  -r HEX  (S6) the chip's machine had the probe's own image that much higher than the bench has it: a value
          after `A1=$` or `dob=` in the chip's text that lies in the image is moved down by it
  -d      (S6) the lines of a frame's dump are not compared (the frame's defined fields are in the case's line;
          the rest is each processor's own)
  -p      (T1; D-24 of docs/MMU_SPEC.md section 14) for a text from a board or from the bench of the whole design: a
          case that differs is compared once more with the rerun bits taken out of OURS where they say that the
          words behind the instruction were still on their way when a data fault was taken: in a special status
          word with DF set and FC and FB clear, RB alone or RC and RB together.  Nothing else of the word is
          touched: RC without RB, a fault bit, another cycle, another frame still differ.  The cases that are the
          same (or explained) only this way are counted and named.  The bench of core and block answers a fetch in
          the next clock and is compared without -p.
  -P LIST (with -p) the names of those cases must be exactly the lines of the file LIST (a name a line; # comments)
  -b      (C1) for two texts of the whole design whose caches were not in the same state (a board's file from before
          the cache switch, in which the probes' write of CACR left the caches on, against a run in which it
          switches them off): those rerun bits (the rule of -p) are taken out of BOTH texts before anything is
          compared, because which frames have them depends on how fast the words behind an instruction come.
          Where they are is judged apart (-p -P against the chip's file, tools/mmu/board_compare.py --rerun-list).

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

def no_rerun(lines):
    """(T1, -p) The lines of a case without the rerun bits of words that were still on their way: (lines, changed)."""
    hit = [False]
    def f(m):
        v = int(m.group(1), 16)
        if v & 0x0100 and not v & 0xC000 and v & 0x1000: hit[0] = True; v &= ~0x3000
        return 'ssw=%04X' % v
    out = []
    for x in lines:
        hit0 = hit[0]; hit[0] = False
        y = re.sub(r'ssw=([0-9A-F]{4})', f, x)
        if hit[0]:
            # The second probe checks a frame itself and ends the line with what it expected and DIFF.  If what it
            # expected of that exception is exactly the frame without these bits, the line ends as its OK does.
            m = re.search(r' \| exp exception ([0-9]): ([AB]008 pc=\S+ ssw=[0-9A-F]{4}) under F1F7 \| DIFF$', y)
            fr = re.findall(r'\[([AB]008 pc=\S+ ssw=[0-9A-F]{4})', y[:m.start()] if m else '')
            if m and int(m.group(1)) <= len(fr) and fr[int(m.group(1)) - 1] == m.group(2): y = y[:m.start()] + ' | OK'
        hit[0] |= hit0
        out.append(y)
    return out, hit[0]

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
    pend, plist = '-p' in a, None
    both = '-b' in a
    if both: a.remove('-b')
    if pend: a.remove('-p')
    if '-P' in a:
        i = a.index('-P'); plist = [l.strip() for l in open(a[i + 1]) if l.strip() and not l.startswith('#')]; del a[i:i + 2]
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
    if both:
        for d in (ours, chip):
            for k in d: d[k] = no_rerun(d[k])[0]
    n = same = explained = 0; bad = []; per = {}; rerun = []
    def explain(name, mine):
        for p, w, mask in expl:
            if not p.match(name): continue
            # with a third field the explanation holds only if nothing but what that expression matches differs
            if mask is None or (mine is not None and [mask.sub('#', x) for x in mine] == [mask.sub('#', x) for x in chip[name]]):
                return w
        return None
    for name in order:
        if name[0] not in groups: continue
        n += 1; g = per.setdefault(name[0], [0, 0, 0, 0]); g[0] += 1
        if name in ours and ours[name] == chip[name]: same += 1; g[1] += 1; continue
        why = explain(name, ours.get(name))
        if why is None and pend and name in ours:
            mine, hit = no_rerun(ours[name])
            if hit:
                if mine == chip[name]: rerun.append(name); same += 1; g[1] += 1; continue
                why = explain(name, mine)
                if why is not None: rerun.append(name); why += '; and the rerun bits of words still on their way (D-24)'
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
    if pend:
        print('rerun bits of words still on their way in a data fault\'s frame (D-24), counted above as the same or explained: %d%s'
              % (len(rerun), (': ' + ', '.join(rerun)) if rerun else ''))
        if plist is not None and sorted(rerun) != sorted(plist):
            print('FAIL: these are not the cases of the list: not there %s; not in the list %s'
                  % (sorted(set(plist) - set(rerun)) or 'none', sorted(set(rerun) - set(plist)) or 'none'))
            bad.append('the list')
    print('%s: %d cases of groups %s, %d the same as the chip, %d explained, %d differ' % ('PASS' if not bad else 'FAIL', n, groups, same, explained, len(bad)))
    sys.exit(1 if bad else 0)

main()
