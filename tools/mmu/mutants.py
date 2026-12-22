#!/usr/bin/env python3
"""tools/mmu/mutants.py: the must-fail checks of the reference model's rules (docs/MMU_SPEC.md 13.2).

For every rule in mmu_model.RULES a model is made that breaks that one rule. It must then
  - disagree with at least one recorded case of the owner's chip (tools/mmu/test_chip.py), or
  - fail at least one block of the vectors (tools/mmu/check_vectors.py).
A rule whose breaking nothing notices is a rule nothing tests: the run fails and names it.

The table says for each rule how many of the chip's cases (of run 1 and run 2 together) and how many blocks of
each vector file notice. "chip 0" is not a fault: it means the chip was not asked, and only the vectors hold
the rule (the second probe asks some of them).

Usage: mutants.py [-q]     (exit status 1 if a broken rule is noticed by nothing)
"""
import io
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import check_vectors  # noqa: E402
import test_chip  # noqa: E402
from mmu_model import RULES  # noqa: E402


def main():
    quiet = '-q' in sys.argv
    unnoticed, chip_only, vec_only = [], 0, 0
    print('%-20s %5s %5s %5s %5s  %s' % ('rule broken', 'chip', 'chip.', 'dir.', 'rand.', 'the rule'))
    for rule in RULES:
        sink = io.StringIO()
        try:
            nchip, _ = test_chip.run('chip22', (rule,), False, sink)
        except Exception:               # a broken model that falls over on the chip's cases has been noticed
            nchip = -1
        nv = []
        for name in check_vectors.NAMES:
            nv.append(check_vectors.run((rule,), False, None, [name]))
        if not quiet:
            print('%-20s %5s %5d %5d %5d  %s' % (rule, nchip if nchip >= 0 else 'falls', nv[0], nv[1], nv[2], RULES[rule]))
        if not nchip and not sum(nv):
            unnoticed.append(rule)
        chip_only += bool(nchip) and not sum(nv)
        vec_only += (not nchip) and bool(sum(nv))
    print('%d rules; %d noticed by the chip\'s cases, %d only by the vectors; %d by nothing' % (
        len(RULES), len(RULES) - vec_only - len(unnoticed), vec_only, len(unnoticed)))
    for r in unnoticed:
        print('NOT NOTICED: %s (%s)' % (r, RULES[r]))
    print('mutants: %s' % ('PASS' if not unnoticed else 'FAIL'))
    return 1 if unnoticed else 0


if __name__ == '__main__':
    sys.exit(main())
