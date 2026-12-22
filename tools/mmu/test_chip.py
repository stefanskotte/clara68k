#!/usr/bin/env python3
"""tools/mmu/test_chip.py: the reference model against every recorded answer of the owner's MC68030.

Reads the four result files (never changes them): the first probe's, tests/mmu/chip/run1/mmuprobe.txt and
run2/mmuprobe.txt, and the second probe's, tests/mmu/chip/probe2/run1/mmuprobe2.txt and run2/mmuprobe2.txt. It
asks the model the same cases (tools/mmu/probe1.py, tools/mmu/probe2.py) and compares field by field. Every
case line of the files is accounted for:

  same       every field the line has is what the model gives;
  explained  a field differs in a way that docs/MMU_SPEC.md names (the table EXPLAINED below says which and why);
  not asked  the model does not answer the case (NOT_MODELLED of probe1.py and probe2.py says why);
  DIFFERS    anything else: a fault of the model or of the specification. The run fails.

Of some cases only the first frame is compared (probe2.FIRST_ONLY says which and why): they count as same or as
DIFFERS by that frame, and -v names them.

Usage: test_chip.py [-v] [--policy chip22|unbounded|idx512] [--broken RULE]   (exit status 1 if anything DIFFERS)
"""
import os
import re
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import probe1  # noqa: E402
import probe2  # noqa: E402
from mmu_model import M_I, M_M, M_W  # noqa: E402

HERE = os.path.dirname(os.path.abspath(__file__))
CHIP = os.path.join(HERE, '..', '..', 'tests', 'mmu', 'chip')
SSW_UNDEF = 0x0E08              # bits 11 to 9 and 3: not defined by the manual, set by the chip

# Differences between the chip and the model that are decisions of the specification. id -> (field, reason).
# EXPLAINED: the first probe's files; EXPLAINED2: the second probe's.
EXPLAINED = {
    'S046a': ('A1', 'D-13: no descriptor was fetched (the root\'s limit refused); the chip left $00000005 in the register, the model gives 0'),
    'S048a': ('A1', 'D-13: the same'),
    'S099a': ('A1', 'D-13: the same, with E clear'),
    'A41': ('bits count', 'D-1: which entry the chip replaces when its 22 are full is not defined; the model\'s "chip22" replaces the oldest. '
                    'The chip kept pages 17 to 31 of the first 32 (so it had replaced one of pages 32 to 39), the model keeps 18 to 31'),
}
EXPLAINED2 = {
    'S046a': EXPLAINED['S046a'], 'S048a': EXPLAINED['S048a'], 'S099a': EXPLAINED['S099a'],
    'R50': ('read2', 'the second probe\'s own harness, not the chip: before every operation it writes CACR as (CACR AND $2100) OR 8 '
                     '(tools/mmu/probe2/harness.s), and R50 writes in one operation and reads in the next, so of $3313 only '
                     'bits 13 and 8 are left. The first probe has no such step and read $00003313 (tests/mmu/chip/run1)'),
    'Q05.1': ('A1', 'D-13 as assumed until this run (Q5): no descriptor was fetched; the chip left the function code (1) in the register, the model gives 0'),
    'Q05.2': ('A1', 'D-13, Q5: the same, function code 5'),
    'Q05.3': ('A1', 'D-13, Q5: the same, function code 6'),
    'Q13.1': ('vals A1', 'Q13 as assumed until this run: a root pointer of type 0; the model ends the search as invalid (I, A1 = 0), '
                         'the chip\'s PTEST of level 7 answers MMUSR 0 and does not write the address register'),
}


# What differs by the size and shape of the translation cache alone, when the model is run with another policy
# than the chip's 22 entries (D-1, D-2 of the specification).
BY_POLICY = {
    'chip22': {},
    'unbounded': {c: ('bits bits64 count', 'D-1: a cache without a limit keeps every entry') for c in ('A40', 'A41', 'Q10.1', 'Q10.2')},
    'idx512': dict(
        [(c, ('bits bits64 count', 'D-1: 512 entries hold all of these pages')) for c in ('A40', 'A41', 'Q10.1', 'Q10.2')] +
        [('A1%d' % i, ('vals', 'D-1, D-2: one page under three function codes shares one of the 512 entries, so only the last '
                               'loaded is there before the flush; and a flush by function code empties the cache')) for i in range(7)]),
}


def lines(path):
    out = {}
    with open(path, 'rb') as f:
        for raw in f.read().split(b'\n'):
            if b'\0' in raw:
                continue                # run 2's holes
            s = re.sub(r' ~[0-9A-F]{4}$', '', raw.decode('latin-1'))    # (the second probe: every line's checksum)
            m = re.match(r'(Q[0-9]{2}\.[0-9]+[a-d]?|[A-Z][0-9][0-9A-Z][0-9]?[a-d]?) ', s)
            if not m or ' | ' not in s:
                continue
            parts = s.split(' |')
            if len(parts) < 4 and not s.startswith('Z'):
                continue
            out[m.group(1)] = parts
    return out


FRAME = re.compile(r'\[([0-9A-F]{4}) pc=(\S+?)(?: at=(\S+?))?(?: ssw=([0-9A-F]{4}) fa=(\S+) dob=([0-9A-F]{8}))?\]')


def parse(parts):
    mid = [p for p in parts[2:-1] if not p.startswith(' exp')] if len(parts) > 3 else [parts[2]]
    res = ' |'.join(mid)               # (a part "exp ..." is the probe's own expectation, not an answer)
    d = {'text': res}
    d['A1s'] = re.findall(r'A1=(\S+)', res)
    m = re.search(r'entries: ([0-9A-F]{8} [0-9A-F]{8}), (\d+)', res)
    if m:
        d['bits64'], d['count'] = m.group(1), int(m.group(2))
    m = re.search(r'MMUSR=([0-9A-F]{4})', res)
    if m:
        d['MMUSR'] = int(m.group(1), 16)
    m = re.search(r'A1=(\S+)', res)
    if m:
        d['A1'] = m.group(1)
    m = re.search(r'D0=([0-9A-F]{8})', res)
    if m:
        d['D0'] = int(m.group(1), 16)
    ex = re.findall(r'exc=(\d+)', res)
    if ex:
        d['nexc'] = int(ex[-1]) if res.count('exc=') == 1 else int(ex[0])
    d['exc'] = [{'fv': int(a, 16), 'pc': b, 'at': c or None, 'ssw': int(s, 16) if s else None, 'fa': fa or None,
                 'dob': int(dob, 16) if dob else None} for a, b, c, s, fa, dob in FRAME.findall(res)]
    d['chg'] = [(int(a, 16), int(b, 16), int(c, 16)) for a, b, c in re.findall(r'T\+\$([0-9A-F]{4}):([0-9A-F]{8})->([0-9A-F]{8})', res)]
    d['pchg'] = [(int(a, 16), int(b, 16)) for a, b in re.findall(r'P\+\$([0-9A-F]{5})=([0-9A-F]{8})', res)]
    m = re.search(r'read ([0-9A-F]{4}) and ([0-9A-F]{4})(?![0-9A-F])', res)
    if m:
        d['vals'] = [int(m.group(1), 16), int(m.group(2), 16)]
    else:
        d['vals'] = [int(x, 16) for x in re.findall(r'=([0-9A-F]{4})(?![0-9A-F])', res)]
    m = re.search(r'read ([0-9A-F]{8}) and ([0-9A-F]{8})', res)
    if m:
        d['read2'] = [m.group(1), m.group(2)]
    m = re.search(r'read ([0-9A-F]{8}(?:_[0-9A-F]{8})?)', res)
    if m:
        d['read'] = m.group(1)
    m = re.search(r'entry: ([0-9A-F]{8}), (\d+) entries', res)
    if m:
        d['bits'], d['count'] = int(m.group(1), 16), int(m.group(2))
    return d


def frame_diff(want, got):
    out = []
    for k in ('fv', 'pc', 'at', 'fa'):
        if want.get(k) is not None and want[k] != got.get(k):
            out.append('%s: chip %s, model %s' % (k, got.get(k) if k != 'fv' else '%04X' % got['fv'],
                                                   want[k] if k != 'fv' else '%04X' % want['fv']))
    if want.get('ssw') is not None and got.get('ssw') is None:
        out.append('ssw: the chip\'s frame has none, model %04X' % want['ssw'])
    if want.get('ssw') is not None and got.get('ssw') is not None and want['ssw'] != got['ssw'] & ~SSW_UNDEF & want.get('ssw_mask', 0xFFFF):
        out.append('ssw: chip %04X (defined bits %04X), model %04X' % (got['ssw'], got['ssw'] & ~SSW_UNDEF, want['ssw']))
    if want.get('dob') is not None and want['dob'] != got.get('dob'):
        out.append('dob: chip %08X, model %08X' % (got.get('dob') or 0, want['dob']))
    return out


def compare(cid, want, got):
    """Returns a list of (field, text) differences."""
    diffs = []
    for k, w in want.items():
        g = got.get(k)
        if k == 'MMUSR':
            mask = 0xFFFF
            if cid[-1] in 'bc' and (w | g) & M_I:
                mask &= ~(M_M | M_W)    # level 0 with I set: M and W are not defined (D-12)
            if (w ^ g) & mask:
                diffs.append((k, 'MMUSR: chip %04X, model %04X' % (g, w)))
        elif k == 'A1':
            if w != g:
                diffs.append((k, 'A1: chip %s, model %s' % (g, w)))
        elif k == 'vals':
            if None in w and len(w) == len(g):          # a place the model leaves to another field of the line
                w = [b if a is None else a for a, b in zip(w, g)]
            if cid[0] in 'ATQ':         # PTEST level 0: I must agree; the rest only when I is clear
                ok = len(w) == len(g) and all((a ^ b) & (0xFFFF if not (a | b) & M_I else 0xFFFF & ~(M_M | M_W)) == 0 for a, b in zip(w, g))
                if cid == 'A30':
                    ok = len(w) == len(g) and w == g
            else:
                ok = w == g
            if not ok:
                diffs.append((k, 'values: chip %s, model %s' % (' '.join('%04X' % x for x in g), ' '.join('----' if x is None else '%04X' % x for x in w))))
        elif k == 'exc':
            if len(w) > len(g):
                diffs.append((k, 'frames: chip %d, model %d' % (len(g), len(w))))
            for a, b in zip(w, g):
                for t in frame_diff(a, b):
                    diffs.append((k, t))
        elif k == 'first':
            if not got['exc']:
                diffs.append((k, 'the chip took no exception'))
            else:
                for t in frame_diff(w, got['exc'][0]):
                    diffs.append((k, 'first frame ' + t))
        elif k == 'vec':
            gv = None if not got['exc'] else (got['exc'][0]['fv'] & 0xFFF) // 4
            if got.get('nexc') == 0:
                gv = None
            if w != gv:
                diffs.append((k, 'vector: chip %s, model %s' % (gv, w)))
        elif k in ('chg', 'pchg'):
            if list(w) != list(g):
                diffs.append((k, '%s: chip %s, model %s' % ('tables' if k == 'chg' else 'pages',
                              ' '.join('%X:%08X->%08X' % x if k == 'chg' else '%X=%08X' % x for x in g) or 'unchanged',
                              ' '.join('%X:%08X->%08X' % x if k == 'chg' else '%X=%08X' % x for x in w) or 'unchanged')))
        elif w != g:
            def show(x):
                return '%08X' % x if isinstance(x, int) and k in ('D0', 'bits') else str(x)
            diffs.append((k, '%s: chip %s, model %s' % (k, show(g) if g is not None else 'nothing', show(w))))
    return diffs


# The four files: name, path under tests/mmu/chip, the cases, what is not asked, what is explained, may cases be missing.
SETS = (
    ('probe 1 run 1', os.path.join('run1', 'mmuprobe.txt'), probe1.cases, probe1.NOT_MODELLED, EXPLAINED, False),
    ('probe 1 run 2', os.path.join('run2', 'mmuprobe.txt'), probe1.cases, probe1.NOT_MODELLED, EXPLAINED, True),
    ('probe 2 run 1', os.path.join('probe2', 'run1', 'mmuprobe2.txt'), probe2.cases, probe2.NOT_MODELLED, EXPLAINED2, False),
    ('probe 2 run 2', os.path.join('probe2', 'run2', 'mmuprobe2.txt'), probe2.cases, probe2.NOT_MODELLED, EXPLAINED2, False),
)


def run(policy='chip22', broken=(), verbose=False, out=sys.stdout, probes=(1, 2)):
    total = {'same': 0, 'explained': 0, 'not asked': 0, 'DIFFERS': 0, 'timing': 0, 'first frame only': 0}
    bad = []
    models = {}
    for runname, path, cases, not_modelled, explained, holes in SETS:
        if int(runname[6]) not in probes:
            continue
        if cases not in models:
            models[cases] = dict(cases(policy, broken))
        model = models[cases]
        chip = lines(os.path.join(CHIP, path))
        cnt = dict.fromkeys(total, 0)
        expl = dict(explained)
        expl.update(BY_POLICY[policy])
        for cid, parts in chip.items():
            if cid[0] == 'Z':
                cnt['timing'] += 1
                continue
            if cid not in model:
                if cid in not_modelled:
                    cnt['not asked'] += 1
                    if verbose:
                        print('%s %-6s not asked: %s' % (runname, cid, not_modelled[cid]), file=out)
                else:
                    cnt['DIFFERS'] += 1
                    bad.append((runname, cid, 'the model has no such case'))
                continue
            diffs = compare(cid, model[cid], parse(parts))
            if not diffs:
                cnt['same'] += 1
                if cid in probe2.FIRST_ONLY:
                    cnt['first frame only'] += 1
                    if verbose:
                        print('%s %-6s same in %s; not compared further: %s' % ((runname, cid) + probe2.FIRST_ONLY[cid]), file=out)
            elif cid in expl and all(f in expl[cid][0].split() for f, _ in diffs):
                cnt['explained'] += 1
                if verbose:
                    print('%s %-6s explained: %s [%s]' % (runname, cid, '; '.join(t for _, t in diffs), expl[cid][1]), file=out)
            else:
                cnt['DIFFERS'] += 1
                bad.append((runname, cid, '; '.join(t for _, t in diffs)))
        missing = [c for c in model if c not in chip]
        print('%s: %d lines of cases: %d same (%d of them in the first frame only), %d explained, %d not asked of the model, '
              '%d timings (group Z), %d DIFFER; %d of the model\'s cases are not in this file%s' % (
                  runname, len(chip), cnt['same'], cnt['first frame only'], cnt['explained'], cnt['not asked'], cnt['timing'],
                  cnt['DIFFERS'], len(missing), ' (the holes of that file)' if missing and holes else ''), file=out)
        if missing and not holes:
            bad.append((runname, ' '.join(missing[:10]), 'cases of the model that the file does not have'))
        for k in total:
            total[k] += cnt[k]
    for r, cid, t in bad:
        print('DIFFERS %s %s: %s' % (r, cid, t), file=out)
    return len(bad), total


if __name__ == '__main__':
    a = sys.argv[1:]
    pol = a[a.index('--policy') + 1] if '--policy' in a else 'chip22'
    brk = (a[a.index('--broken') + 1],) if '--broken' in a else ()
    n, _ = run(pol, brk, '-v' in a)
    print('test_chip: %s' % ('PASS' if not n else 'FAIL (%d)' % n))
    sys.exit(1 if n else 0)
