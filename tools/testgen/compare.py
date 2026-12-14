#!/usr/bin/env python3
"""Compare Musashi's results with the manual-derived model.

Usage: compare.py results.t68 [--out ref.t68] [--show N] [--only PREFIX]

Reads records that already hold results from tools/oracle/musashi_run,
runs the model on each, and reports every difference, grouped by
instruction.  With --out it writes the reference file: records the
runner flagged as unusable are dropped, the "U" line (condition-code
bits the manual leaves undefined) is added from the model, and where a
difference has been judged against the manual (see known.py) the
record is corrected or dropped as that judgement says.
"""
import argparse
import collections
import sys

import fmt
import known
from fmt import REGS
from runmodel import run_model, state, load

DROP_FLAGS = {"smc", "oddpc", "multi"}


def diff(rec, cpu):
    """List of human-readable differences between record and model."""
    out = []
    exp = rec.final_regs()
    got = state(cpu)
    for i, name in enumerate(REGS):
        e, g = exp[i], got[i]
        if name == "sr":
            e &= ~cpu.undef
            g &= ~cpu.undef
        if e != g:
            out.append("%s musashi=%X model=%X" % (name, e, g))
    mus = {}
    for a, b in rec.writes:
        for i, v in enumerate(b):
            mus[(a + i) & 0xFFFFFFFF] = v
    mod = cpu.mem.written
    init = None
    for a in sorted(set(mus) | set(mod)):
        if a in mus and a in mod:
            e, g = mus[a], mod[a]
        else:
            if init is None:
                init = load(rec).mem
            e = mus.get(a, init.r8(a))
            g = mod.get(a, init.r8(a))
        if a in cpu.undef_mem:
            e &= ~cpu.undef
            g &= ~cpu.undef
        if e != g:
            out.append("mem[%08X] musashi=%02X model=%02X" % (a, e, g))
    # The runner names the exception from the handler address, so it can
    # only do so while the vector table is where the record put it.
    in_table = rec.hbase is not None and ((cpu.pc - rec.hbase) & 0xFFFFFFFF) < 2048 \
        and cpu.vbr == rec.regs[20]
    if rec.exc != cpu.exc and (in_table or cpu.exc is None):
        out.append("exception musashi=%s model=%s" % (rec.exc, cpu.exc))
    if ("stopped" in rec.flags) != cpu.stopped:
        out.append("stopped musashi=%s model=%s" % ("stopped" in rec.flags, cpu.stopped))
    resets = sum(int(f[6:]) for f in rec.flags if f.startswith("reset="))
    if resets != cpu.resets:
        out.append("reset musashi=%d model=%d" % (resets, cpu.resets))
    return out


def klass(name):
    return name.split("#")[0]


def apply_model(rec, cpu):
    """Replace the record's results with the model's."""
    got = state(cpu)
    rec.final = {n: got[i] for i, n in enumerate(REGS) if got[i] != rec.regs[i]}
    runs, prev = [], None
    for a in sorted(cpu.mem.written):
        if prev is not None and a == prev + 1:
            runs[-1][1].append(cpu.mem.written[a])
        else:
            runs.append([a, [cpu.mem.written[a]]])
        prev = a
    rec.writes = [(a, bytes(b)) for a, b in runs]
    rec.exc = cpu.exc
    rec.flags = (["stopped"] if cpu.stopped else []) + \
                (["reset=%d" % cpu.resets] if cpu.resets else [])


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("file")
    ap.add_argument("--out")
    ap.add_argument("--show", type=int, default=1)
    ap.add_argument("--only", default="")
    args = ap.parse_args()
    total = dropped = 0
    bad = collections.OrderedDict()
    count = collections.Counter()
    judged = collections.Counter()
    out = open(args.out, "w") if args.out else None
    for rec in fmt.read(open(args.file)):
        if not klass(rec.name).split("+")[-1].startswith(args.only):
            continue
        if DROP_FLAGS & set(rec.flags):
            dropped += 1
            continue
        total += 1
        k = klass(rec.name)
        count[k] += 1
        cpu = run_model(rec)
        d = diff(rec, cpu)
        verdict = None
        if d:
            verdict = known.judge(rec, cpu, d)
            if verdict:
                judged[verdict[1]] += 1
            else:
                bad.setdefault(k, []).append((rec, d))
        if out:
            if verdict and verdict[0] == "drop":
                continue
            if d and not verdict:
                continue            # unexplained: never goes in a reference
            if verdict and verdict[0] == "model":
                apply_model(rec, cpu)
                rec.known = [verdict[1]]
            rec.exc = cpu.exc
            rec.undef = cpu.undef
            rec.undef_mem = list(cpu.undef_mem)
            rec.write(out)
    nbad = sum(len(v) for v in bad.values())
    print("%d records compared, %d dropped by runner flags, %d unexplained differences in %d classes"
          % (total, dropped, nbad, len(bad)))
    for tag, n in sorted(judged.items()):
        print("  judged: %-40s %d" % (tag, n))
    for k, items in bad.items():
        print("%-40s %d of %d differ" % (k, len(items), count[k]))
        for rec, d in items[:args.show]:
            print("    %s code=%s sr=%04X" % (rec.name, rec.code[1].hex(), rec.regs[18]))
            for line in d[:8]:
                print("      " + line)
    return 1 if nbad else 0


if __name__ == "__main__":
    sys.exit(main())
