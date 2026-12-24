#!/usr/bin/env python3
"""tb/mmu30/cmp_model.py: the two probes' texts from the core with its MMU block against the reference model
(session S8; docs/MMU_SPEC.md 13.5, point 4: the probe runs to its end on the core and its answers are the model's).

  cmp_model.py OURS1 OURS2 [-v] [--broken RULE]      from the repository root, after tb/mmu30/run.sh has run

OURS1 and OURS2 are the result texts of the first and the second probe as the bench wrote them
(build/p30/probe/out.1, build/p30/probe2/out.1).  The comparison is tools/mmu/test_chip.py's own, field by field,
with the model's policy of this design's translation cache (idx512): the core's text stands where the chip's
file stands there.  Nothing of tests/mmu/chip is read or changed.

A case that differs from the model must be in EXPLAINED below, and differ in nothing but what its expression
allows; anything else fails.  --broken RULE breaks one rule of the model (tools/mmu/mutants.py has the names):
the comparison must then fail, which shows that it can.
"""
import os, re, shutil, sys

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
sys.dont_write_bytecode = True
sys.path.insert(0, os.path.join(ROOT, 'tools', 'mmu'))
import test_chip  # noqa: E402

# case (regular expression) -> (what alone may differ, as test_chip.py words it; why)
EXPLAINED = [
    (r'A62|F0[3-68]|F13|F15|F26|Q02\.[1-5]|Q06\.3', r'fv: chip B008, model A008',
     'D-17: a last write\'s fault is taken inside the next instruction, with the long frame; the model gives the chip\'s short one'),
    (r'F32', r'first frame fv: chip B008, model A008', 'D-17, in the case\'s first frame'),
    (r'F46', r'first frame pc: chip slot\+\$02, model slot\+\$00',
     'D-4: the bus fault frame of a traced last write has the next instruction\'s address'),
]


def main():
    a = sys.argv[1:]
    verbose = '-v' in a
    brk = (a[a.index('--broken') + 1],) if '--broken' in a else ()
    files = [x for i, x in enumerate(a) if not x.startswith('-') and (i == 0 or a[i - 1] != '--broken')]
    if len(files) != 2:
        print(__doc__); return 2
    d = os.path.join(ROOT, 'build', 'p30', 'asmodel')
    for src, sub in ((files[0], 'run1'), (files[1], os.path.join('probe2', 'run1'))):
        os.makedirs(os.path.join(d, sub), exist_ok=True)
        shutil.copyfile(src, os.path.join(d, sub, 'mmuprobe2.txt' if 'probe2' in sub else 'mmuprobe.txt'))
    test_chip.CHIP = d
    test_chip.SETS = tuple(s for s in test_chip.SETS if 'run1' in s[1])
    bad, expl, same = [], 0, 0

    class Out:                              # test_chip's own lines, with "chip" read as "core"
        def write(self, t):
            nonlocal expl
            for line in t.splitlines():
                m = re.match(r'DIFFERS (probe \d) run 1 (\S+): (.*)$', line)
                if not m:
                    if line.strip() and (verbose or line.startswith('probe')):
                        print(line.replace('chip', 'core').replace('DIFFER;', 'differ from the model;'))
                    continue
                for pat, what, why in EXPLAINED:
                    if re.fullmatch(pat, m.group(2)) and re.fullmatch(what, m.group(3)):
                        expl += 1
                        if verbose:
                            print('explained %s %s: %s [%s]' % (m.group(1), m.group(2), m.group(3).replace('chip', 'core'), why))
                        break
                else:
                    bad.append(line.replace('chip', 'core'))
    try:
        n, total = test_chip.run('idx512', brk, False, out=Out())
    except Exception as e:                  # a broken model that falls over has been noticed too
        print('FAIL: the model fell over (%s)' % type(e).__name__); return 1
    for b in bad:
        print(b)
    print('%s: the core against the model, both probes: %d cases the same, %d explained here (D-4, D-17), %d explained '
          'by the model\'s own list (R50), %d not asked of the model, %d timings, %d differ' % (
              'FAIL' if bad else 'PASS', total['same'], expl, total['explained'], total['not asked'], total['timing'], len(bad)))
    return 1 if bad else 0


if __name__ == '__main__':
    sys.exit(main())
