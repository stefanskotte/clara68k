#!/usr/bin/env python3
"""Directed test of the operation-word decode: every one of the 65,536
operation words is run once in supervisor and once in user mode, and the
class the core gives it (runs, illegal, privileged, A-line, F-line) is
compared with tests/ref/opmap.txt.

    python3 tb/opmap_check.py gen  > build/ref/opmap.t68
    build/tb/tb_ref build/ref/opmap.t68 -c > build/ref/opmap.out
    python3 tb/opmap_check.py check build/ref/opmap.out

Each word is followed by zero extension words.  The class is taken from
the first exception vector: 4 illegal, 8 privileged, 10 A-line, 11
F-line, anything else (or none) means the instruction was accepted.

Instructions of later plan steps (S4d) are not in the microcode yet and
take the illegal-instruction trap; NOT_YET lists them, so that the check
is exact for everything else and shrinks as the steps are done.
"""
import os
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

# (mask, value, what): words the reference accepts and the core does not yet
NOT_YET = [
    (0xF9C0, 0x00C0, "CHK2/CMP2"),              # $00C0, $02C0, $04C0
    (0xF9C0, 0x08C0, "CAS/CAS2"),               # $0AC0, $0CC0, $0EC0
    (0xFF80, 0x4C00, "MULx.L/DIVx.L"),
    (0xF1F0, 0x8140, "PACK"),
    (0xF1F0, 0x8180, "UNPK"),
    (0xF8C0, 0xE8C0, "bit fields"),
]


def not_yet(w):
    for m, v, what in NOT_YET:
        if w & m == v:
            return what
    return None


def load_map():
    cls = {}
    for line in open(os.path.join(ROOT, "tests/ref/opmap.txt")):
        if line.startswith("#") or not line.strip():
            continue
        rng, s, u = line.split()
        a, b = [int(x.lstrip("$"), 16) for x in rng.split("-")]
        for w in range(a, b + 1):
            cls[w] = (s, u)
    assert len(cls) == 65536
    return cls


def gen():
    out = sys.stdout
    regs = [1, 2, 3, 4, 5, 6, 7, 8] + [0x00100000 + 0x1000 * i for i in range(7)]
    regs += [0x00200000, 0x00210000, 0x00220000]
    tail = [0x00400000, 0, 1, 1, 0, 0]
    for mode, sr in (("s", 0x2000), ("u", 0x0000)):
        r = " ".join("%08X" % v for v in regs + [sr] + tail)
        for w in range(65536):
            out.write("T op%04X.%s\nS 00000001\nR %s\nV 00800000\nC 00400000 %04X%s\nE -\n.\n"
                      % (w, mode, r, w, "0000" * 7))


VEC = {4: "illegal", 8: "priv", 10: "linea", 11: "linef"}


def check(path):
    cls = load_map()
    names = set(c for p in cls.values() for c in p)
    bad, later, n = [], {}, 0
    for line in open(path):
        f = line.split()
        if not f or not f[0].startswith("op"):
            continue
        w, mode = int(f[0][2:6], 16), f[0][7]
        got = "timeout" if "timeout" in f[3:] else VEC.get(int(f[1]), "ok")
        exp = cls[w][0 if mode == "s" else 1]
        exp = {"line_a": "linea", "line_f": "linef"}.get(exp, exp)
        n += 1
        if got != exp:
            what = not_yet(w)
            if what and exp == "ok" and got == "illegal":
                later[what] = later.get(what, 0) + 1
            else:
                bad.append("$%04X %s: core %s, reference %s" % (w, mode, got, exp))
    print("classes in the reference:", " ".join(sorted(names)))
    for what in sorted(later):
        print("not yet implemented (illegal for now): %-28s %d" % (what, later[what]))
    for b in bad[:40]:
        print("DIFF", b)
    print("operation words checked %d (of 131072), differences %d, not yet implemented %d"
          % (n, len(bad), sum(later.values())))
    return 1 if bad or n != 131072 else 0


if __name__ == "__main__":
    if sys.argv[1] == "gen":
        gen()
    else:
        sys.exit(check(sys.argv[2]))
