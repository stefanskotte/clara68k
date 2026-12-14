#!/usr/bin/env python3
"""Opcode map: how every 16-bit operation word is classified.

  opmap.py gen > build/opmap.in         records for all 65,536 words, in
                                        supervisor and in user mode
  opmap.py check build/opmap.out        compare Musashi's classes with
                                        the model's, print the differences
  opmap.py table > tests/ref/opmap.txt  the model's map as ranges

A word's class is what happens when it is executed with all extension
words zero: "ok" (it runs), "illegal" (vector 4), "priv" (vector 8),
"linea" (vector 10) or "linef" (vector 11).  Extension words of zero are
always a defined encoding, so the class depends on the first word only
(MOVEC with a zero extension word names SFC, a valid register).
"""
import sys

import fmt
from fmt import Rec
from runmodel import run_model

CLASS = {4: "illegal", 8: "priv", 10: "linea", 11: "linef"}


def record(op, user):
    r = Rec("op:%04X:%s" % (op, "u" if user else "s"))
    r.seed = 0x1234
    for i in range(8):
        r.regs[i] = 0x100 + i
    for i in range(7):
        r.regs[8 + i] = 0x00200000 + 0x10000 * i
    r.regs[15], r.regs[16], r.regs[17] = 0x00400000, 0x00500000, 0x00600000
    r.regs[18] = 0x0000 if user else 0x2000
    r.regs[19] = 0x00100000
    r.regs[20] = 0x00700000
    r.hbase = 0x00800000
    r.code = (r.regs[19], op.to_bytes(2, "big") + bytes(14))
    return r


def klass(exc):
    return CLASS.get(exc, "ok")


def gen():
    for user in (0, 1):
        for op in range(65536):
            record(op, user).write(sys.stdout)


def model_class(op, user):
    return klass(run_model(record(op, user)).exc)


def ranges(items):
    """items: list of (op, label) sorted by op -> [(lo, hi, label)]."""
    out = []
    for op, lab in items:
        if out and out[-1][2] == lab and out[-1][1] == op - 1:
            out[-1][1] = op
        else:
            out.append([op, op, lab])
    return out


def check(path):
    diffs = {"s": [], "u": []}
    n = 0
    for rec in fmt.read(open(path)):
        _, ops, mode = rec.name.split(":")
        op = int(ops, 16)
        mus = klass(rec.exc)
        mod = model_class(op, mode == "u")
        n += 1
        if mus != mod:
            diffs[mode].append((op, "musashi=%s model=%s" % (mus, mod)))
    print("%d words checked" % n)
    for mode in "su":
        print("%s mode: %d words differ" % ("supervisor" if mode == "s" else "user", len(diffs[mode])))
        for lo, hi, lab in ranges(diffs[mode]):
            print("  $%04X-$%04X  %s" % (lo, hi, lab))


def table():
    print("# Class of every operation word on this project's 68020, from the")
    print("# manual-derived model (tools/testgen/opmap.py table).")
    print("# Columns: first word range, class in supervisor mode, class in user mode.")
    items = [(op, "%-8s %s" % (model_class(op, 0), model_class(op, 1))) for op in range(65536)]
    for lo, hi, lab in ranges(items):
        print("$%04X-$%04X  %s" % (lo, hi, lab))


if __name__ == "__main__":
    cmd = sys.argv[1] if len(sys.argv) > 1 else ""
    if cmd == "gen":
        gen()
    elif cmd == "check":
        check(sys.argv[2])
    elif cmd == "table":
        table()
    else:
        sys.exit(__doc__)
