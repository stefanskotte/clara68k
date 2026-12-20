#!/usr/bin/env python3
"""tb/restart/report.py: the bench's lines in two forms.
  report.py out.txt cases.txt results.txt     writes the compact result file (what expect.txt is compared with)
                                              and prints the tables of README.md"""
import sys, collections

def main(out, cases, res):
    cls = {}
    for l in open(cases):
        f = l.split()
        cls[f[1]] = (f[2], f[3], f[4].replace('_', ' '))
    lines = collections.OrderedDict()
    tab = collections.Counter(); flags = collections.Counter(); rc = [0, 0]; frames = collections.Counter()
    bycls = collections.defaultdict(collections.Counter)
    holes = collections.defaultdict(list)
    clean = {}
    for l in open(out):
        f = l.split()
        if f[0] == 'C':
            clean[(f[1], f[3])] = l.split(':', 1)[1].strip()
            lines[(f[1], f[3], 'cycles')] = [l.split(':', 1)[1].strip() or '-']
            continue
        if f[0] != 'P': continue
        name, tr, tag, what, verd, sig = f[1], f[2], f[3], f[4], f[5], f[6]
        v = verd.split(':')[0]
        kind = what[0]
        lines.setdefault((name, tr, tag), []).append('%s=%s%s' % (what, verd, '' if sig == '-' else '/' + sig))
        tab[(tag, tr, kind, v)] += 1
        for x in sig.split('!')[1:]: flags[x] += 1
        a, b = f[8].split('=')[1].split('/'); rc[0] += int(a); rc[1] += int(b)
        if sig[0] in 'AB?': frames[(sig[0], sig[1], 'fetch' if kind == 'f' else 'data')] += 1
        if tr == 't0' and kind != 'f': bycls[(cls[name][1], tag, kind)][v] += 1
        if v not in ('ok', 'nofault', 'na') and not (tag == 'cmp' and kind == 'f') and kind != 'x':
            holes[(name, tr)].append('%s %s=%s' % (tag, what, verd))
    with open(res, 'w') as o:
        for (name, tr, tag), v in lines.items():
            o.write('%s %s %s: %s\n' % (name, tr, tag, ' '.join(v)))
    V = ['ok', 'nofault', 'WRONG', 'NEVER', 'HALT', 'WILD', 'HANG', 'na']
    K = [('rep', 'd', 'repair; a data cycle of the form'), ('rep', 'x', 'repair; a cycle of the trace exception'), ('rep', 'f', 'repair; a fetch'),
         ('cmp', 'b', "complete; one access's bytes stay faulting"), ('cmp', 'p', 'complete; a page of 256 bytes stays faulting'),
         ('cmp', 'f', 'complete; a long word of the instruction stream stays faulting')]
    print('| handler and point | trace | points | ' + ' | '.join(V) + ' |'); print('|---|---|' + '---|' * (len(V) + 1))
    for tag, kind, text in K:
        for tr in ('t0', 't1'):
            c = [tab[(tag, tr, kind, v)] for v in V]
            if sum(c): print('| %s | %s | %d | %s |' % (text, 'on' if tr == 't1' else 'off', sum(c), ' | '.join(str(x) for x in c)))
    print(); print('frame flags:', dict(flags)); print('data fault frames with RC and RB set: %d of %d' % tuple(rc))
    print('first frame of a run, format/PC/kind:', {'%s%s %s' % k: v for k, v in sorted(frames.items())})
    print(); print('| class | forms | repair, data | complete, bytes | complete, page |'); print('|---|---|---|---|---|')
    cn = collections.Counter(c[1] for c in cls.values())
    for c in sorted(cn):
        def cell(tag, kind):
            x = bycls[(c, tag, kind)]; t = sum(x.values()) - x['na']
            bad = ', '.join('%d %s' % (x[v], v) for v in V[2:7] if x[v])
            return '%d of %d right%s' % (x['ok'] + x['nofault'], t, '; ' + bad if bad else '') if t else '-'
        print('| %s | %d | %s | %s | %s |' % (c, cn[c], cell('rep', 'd'), cell('cmp', 'b'), cell('cmp', 'p')))
    print(); print('forms with a point that does not end right (trace off; fetch points of the completing handler left out):')
    for (name, tr), v in holes.items():
        if tr == 't0': print('  %-18s %-36s %s' % (name, cls[name][2], '; '.join(v)))
    n = sum(1 for (name, tr) in holes if tr == 't0')
    print('%d of %d forms' % (n, len(cls)))

if __name__ == '__main__':
    main(*sys.argv[1:4])
