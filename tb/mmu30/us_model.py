#!/usr/bin/env python3
"""tb/mmu30/us_model.py: what tb/mmu30/us.s expects of its tables, asked of the reference model (session S9e).

  us_model.py OUT1 [--broken RULE]        from the repository root; OUT1 is channel 1 of a run (build/p30/us/out.1)

The program writes, for each of its three mappings: a line "R" with TC and the two root pointers, lines "T" with
the long words of its translation tables as they are in memory (all of them once, then the two tables of pages),
and lines "X" with a function code, a logical address and the physical address at which the program has put the
code for that address space (or, for the common pages, the address it uses them at).  Here the tables go into the
model's memory, the registers into the model, and every "X" line is asked as a read with that function code: the
model's physical address must be the program's.  So "a fetch in supervisor state reads the supervisor's pages and
a fetch in user state the user's" is the model's answer for these very tables, not only the program's belief.
--broken RULE breaks one rule of the model (tools/mmu/mutants.py has the names; `sre` is the one that matters
here): the comparison must then fail.
"""
import os, sys

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
sys.dont_write_bytecode = True
sys.path.insert(0, os.path.join(ROOT, 'tools', 'mmu'))
import mmu_model  # noqa: E402


def main():
    a = sys.argv[1:]
    brk = (a[a.index('--broken') + 1],) if '--broken' in a else ()
    files = [x for i, x in enumerate(a) if not x.startswith('-') and (i == 0 or a[i - 1] != '--broken')]
    if len(files) != 1:
        print(__doc__); return 2
    mem = mmu_model.Mem()
    mmu = None
    maps = asked = bad = 0
    split = set()
    for ln in open(files[0]):
        f = ln.split()
        if not f:
            continue
        v = [int(x, 16) for x in f[1:]]
        if f[0] == 'R':
            mmu = mmu_model.MMU(mem, 'idx512', broken=brk)
            maps += 1
            reg = v
        elif f[0] == 'T':
            mem.wr32(v[0], v[1])
        elif f[0] == 'X':
            if asked == 0 or new:
                # the registers after the tables: a load of a register empties the model's translation cache
                mmu.pmove_to('crp', reg[1], reg[2]); mmu.pmove_to('srp', reg[3], reg[4])
                if mmu.pmove_to('tc', reg[0]):
                    print('FAIL  the model refuses the value of TC'); return 1
            new = False
            asked += 1
            fc, la, pa = v
            got = mmu.translate(fc, la, False)
            if got != pa:
                bad += 1
                print('FAIL  mapping %d: function code %d, logical %08X: the program expects %08X, the model says %s'
                      % (maps - 1, fc, la, pa, 'a bus error' if got is None else '%08X' % got))
            if la != pa:
                split.add((maps - 1, fc & 4, la, pa))
            continue
        new = True
    if maps != 3 or asked < 3 * 20:
        print('FAIL  %d mappings and %d questions in %s: the program did not write its three mappings' % (maps, asked, files[0]))
        return 1
    if bad:
        return 1
    print('PASS  us.s against the reference model: %d mappings, %d addresses asked, all as the program expects '
          '(%d of them are of a page that is not mapped onto itself)' % (maps, asked, len(split)))
    return 0


if __name__ == '__main__':
    sys.exit(main())
