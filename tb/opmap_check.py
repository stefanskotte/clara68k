#!/usr/bin/env python3
"""Directed test of the operation-word decode: every one of the 65,536
operation words is run once in supervisor and once in user mode, and the
class the core gives it (runs, illegal, privileged, A-line, F-line) is
compared with tests/ref/opmap.txt.

    python3 tb/opmap_check.py gen  > build/ref/opmap.t68
    build/tb/tb_ref build/ref/opmap.t68 -c > build/ref/opmap.out
    python3 tb/opmap_check.py check build/ref/opmap.out [--fpu] [--030]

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


def with_fpu(w):
    """(A10) The class of a word of line F, coprocessor 1, on the build with the floating-point unit: from docs/spec/fpu-encoding.md,
    for the words $F200-$F3FF followed by zeros.  An addressing mode that does not exist goes before the privilege."""
    typ, mode, reg = w >> 6 & 7, w >> 3 & 7, w & 7
    mem = mode in (2, 5, 6) or (mode == 7 and reg < 2)           # the memory modes every type has
    if typ == 0: return "ok", "ok"                               # FMOVE.X FP0,FP0: the mode means nothing
    if typ == 1: return ("linef",) * 2 if mode == 7 and reg > 4 else ("ok", "ok")      # FScc, FDBcc, FTRAPcc
    if typ in (2, 3): return "ok", "ok"                          # FBcc
    if typ == 4 and (mem or mode == 4): return "ok", "priv"      # FSAVE
    if typ == 5 and (mem or mode == 3 or (mode == 7 and reg < 4)): return "ok", "priv"      # FRESTORE
    return "linef", "linef"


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


def check(path, fpu=False, m030=False):
    cls = load_map()
    if fpu:
        cls.update((w, with_fpu(w)) for w in range(0xF200, 0xF400))
    if m030:
        # The core as a 68030 (docs/MMU_SPEC.md section 3): line F, coprocessor 0, type 000 is privileged whatever
        # its mode; in supervisor state the command word of zero that follows here is no MMU instruction: line F.
        cls.update((w, ("linef", "priv")) for w in range(0xF000, 0xF040))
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
        sys.exit(check(sys.argv[2], "--fpu" in sys.argv, "--030" in sys.argv))
