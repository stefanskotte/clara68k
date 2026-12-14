#!/usr/bin/env python3
"""Independent check of the generator's encodings: disassemble every
record's instruction with GNU objdump (m68k:68020) and compare the
mnemonic with the record's name.

Usage: disasm_check.py records.t68 [workdir]

GNU binutils is used only as a disassembler.  Its mnemonics carry a size
letter (addl, bras) and a few differ from Motorola's; ALIAS maps those.
"""
import collections
import os
import re
import subprocess
import sys

import fmt

SLOT = 32
# objdump mnemonic (after removing size letters) -> name used by gen.py
ALIAS = {"dbra": "dbf", "tpf": "trapf", "tpt": "trapt", "jbsr": "bsr", "jra": "bra"}


def want_of(name):
    n = name.split("#")[0].split("+")[-1].split(":")[0]
    if n.startswith(("move_to_", "move_from_")):
        return "move"
    if n.startswith("movec_"):
        return "movec"
    if n.startswith("exg_"):
        return "exg"
    if n in ("line_a", "line_f"):
        return n
    return re.sub(r"\.[bwl]$", "", n.split("_")[0])


def matches(want, dis):
    if want in ("line_a", "line_f"):
        return True                     # objdump has no name for these
    for cand in (dis, ALIAS.get(dis, dis)):
        if cand.startswith(want) and len(cand) - len(want) <= 2 and \
                all(c in "bwls" for c in cand[len(want):]):
            return True
        base = cand.rstrip("bwls")
        if ALIAS.get(base) == want or (cand.startswith("tp") and "trap" + cand[2:] == want):
            return True
    return False


def main():
    path = sys.argv[1]
    work = sys.argv[2] if len(sys.argv) > 2 else "."
    recs = list(fmt.read(open(path)))
    blob = bytearray()
    for r in recs:
        blob += (r.code[1] + b"\x4e\x71" * (SLOT // 2))[:SLOT]
    binp = os.path.join(work, "disasm_check.bin")
    open(binp, "wb").write(blob)
    out = subprocess.run(["m68k-elf-objdump", "-D", "-b", "binary", "-m", "m68k:68020", binp],
                         capture_output=True, text=True).stdout
    first = {}
    for line in out.splitlines():
        m = re.match(r"\s*([0-9a-f]+):\s+((?:[0-9a-f]{4} )+)\s*(\S+)", line)
        if m:
            first[int(m.group(1), 16)] = m.group(3).lower()
    bad = collections.Counter()
    example = {}
    for i, r in enumerate(recs):
        dis = first.get(i * SLOT, "?")
        want = want_of(r.name)
        if not matches(want, dis):
            bad[(want, dis)] += 1
            example.setdefault((want, dis), r.code[1].hex())
    print("%d records, %d mnemonic mismatches" % (len(recs), sum(bad.values())))
    for (want, dis), n in sorted(bad.items()):
        print("  name %-12s objdump %-10s x%d  e.g. %s" % (want, dis, n, example[(want, dis)]))
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
