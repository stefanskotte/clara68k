#!/usr/bin/env python3
"""tools/mmu/check_vectors.py: replay the vector files of tests/mmu/vec/ against the reference model.

It reads the files as the unit bench of the MMU block will (docs/MMU_SPEC.md 13.2): a memory of zeros with
the `mem` lines in it, a fresh block, every step called and its answer compared. So it shows that the files
are complete in themselves; and, with a model that has one rule broken (--broken RULE, tools/mmu/mutants.py),
that the vectors notice.

Usage: check_vectors.py [--broken RULE] [-v] [files]     (exit status 1 if a block fails)
"""
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from mmu_model import MMU, Mem, M32  # noqa: E402

HERE = os.path.dirname(os.path.abspath(__file__))
VEC = os.path.join(HERE, '..', '..', 'tests', 'mmu', 'vec')
NAMES = ('chip.vec', 'directed.vec', 'random.vec')


def step(m, mem, t, exp):
    """Runs one step; returns what the model answers, as the tokens the file has behind '->'."""
    h = lambda i: int(t[i], 16)
    op = t[0]
    if op == 'mem' or op == 'poke':
        mem.wr32(h(1), h(2))
    elif op == 'berr':
        lo, hi = h(1), h(2)
        mem.berr = lambda a: lo <= a < hi
    elif op == 'reg':
        return ['%d' % (1 if m.pmove_to(t[1], h(2), h(3), t[4] == '1') else 0)]
    elif op == 'get':
        g = m.pmove_from(t[1])
        g = g if isinstance(g, tuple) else (g, 0)
        return ['%X' % g[0], '%X' % g[1]]
    elif op == 'cacr':
        return ['%X' % m.movec_cacr(h(1))]
    elif op == 'ptest':
        a1 = m.ptest(t[1] == 'r', h(2), h(3), int(t[4]))
        return ['%04X' % m.mmusr, '-' if a1 is None else '%X' % a1]
    elif op == 'pload':
        m.pload(t[1] == 'r', h(2), h(3))
    elif op == 'pflusha':
        m.pflusha()
    elif op == 'pflushf':
        m.pflush_fc(h(1), h(2))
    elif op == 'pflushe':
        m.pflush_ea(h(1), h(2), h(3))
    elif op == 'reset':
        m.reset()
    elif op == 'xl':
        p = m.translate(h(2), h(3), t[1] == 'w', t[1] == 'm')
        return ['berr'] if p is None else ['ok', '%X' % p]
    elif op == 'acc':
        v, f = m.access(h(2), h(3), int(t[4]), t[1][-1] == 'w', h(5), t[1][0] == 'm')
        if f:
            return ['berr', '%X' % f['fa'], '%d' % f['left'], '%d' % f['done'], '%X' % v]
        return ['ok', '%X' % v]
    elif op == 'dec':
        return ['%d' % (m.decode_f(h(1), h(2), t[3] == '1') or 0)]
    elif op == 'frame':
        r = m.frame(t[1], h(2), int(t[3]), int(t[4]), t[5] == '1')
        return ['%04X' % r[0], '%X' % r[1], '%04X' % r[2]]
    elif op == 'chk':
        return None if mem.rd32(h(1)) == h(2) else ['%X' % mem.rd32(h(1))]
    else:
        raise ValueError('unknown step: ' + ' '.join(t))
    return None


def replay(path, broken=(), verbose=False):
    """Returns (blocks, blocks that failed, steps, the first failures as text)."""
    blocks = failed = steps = 0
    first = []
    m = mem = None
    bad = False
    for n, line in enumerate(open(path), 1):
        line = line.strip()
        if not line or line.startswith('#'):
            continue
        if line == 'new':
            mem = Mem()
            m = MMU(mem, 'idx512', broken)
            blocks += 1
            failed += bad
            bad = False
            continue
        if bad:
            continue                    # the rest of a block that has failed says nothing
        left, _, right = line.partition(' -> ')
        t = left.split()
        exp = right.split() if right else None
        steps += 1
        try:
            got = step(m, mem, t, exp)
        except Exception as x:          # a broken model may fall over: that is a failure of the block
            got = ['exception', type(x).__name__]
        if t[0] == 'chk':
            if got is not None:
                bad = True
                if len(first) < 5:
                    first.append('%s:%d: %s: the model has %s' % (os.path.basename(path), n, line, got[0]))
        elif exp is not None and got != exp:
            bad = True
            if len(first) < 5:
                first.append('%s:%d: %s: the model answers %s' % (os.path.basename(path), n, line, ' '.join(got or [])))
    failed += bad
    return blocks, failed, steps, first


def run(broken=(), verbose=False, out=sys.stdout, names=None):
    total = 0
    for name in names or NAMES:
        path = name if os.path.exists(name) else os.path.join(VEC, name)
        b, f, s, first = replay(path, broken, verbose)
        total += f
        if out:
            print('%-13s %4d blocks, %6d steps: %s' % (os.path.basename(path), b, s, 'all as the model' if not f else '%d blocks FAIL' % f), file=out)
            if verbose or not broken:
                for x in first:
                    print('  ' + x, file=out)
    return total


if __name__ == '__main__':
    a = sys.argv[1:]
    brk = ()
    if '--broken' in a:
        i = a.index('--broken')
        brk = (a[i + 1],)
        del a[i:i + 2]
    v = '-v' in a
    a = [x for x in a if x != '-v']
    n = run(brk, v, names=a or None)
    print('check_vectors: %s' % ('PASS' if not n else 'FAIL (%d blocks)' % n))
    sys.exit(1 if n else 0)
