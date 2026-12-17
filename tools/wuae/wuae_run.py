#!/usr/bin/env python3
"""Run a WinUAE cputest set against the core, one tb_wuae process per instruction.

  wuae_run.py SET [-w N] [-j JOBS] [-d DATADIR] [-fpu] [-i NAME ...]

SET is BASIC, IRQ, EXTSRC, EXTDST, AE, ODDSTK, ODDEXC or ODDIRQ; with -fpu (the core with the FPU)
FBASIC, FINT, FCPX, FPACK or FILLG.  The data is
read from DATADIR (default ~/Devel/m68k-ref/cputest-data/68020); it is not in
this repository.  Every instruction's output goes to build/wuae/SET-wN/NAME.txt,
and a summary to build/wuae/SET-wN.txt.  Exit status 0 when nothing fails.
"""
import os, subprocess, sys
from concurrent.futures import ThreadPoolExecutor

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

def main():
    a = sys.argv[1:]
    if not a:
        sys.exit(__doc__)
    name, waits, jobs, only, tb = a[0], 0, os.cpu_count() or 4, [], "tb_wuae"
    data = os.path.expanduser("~/Devel/m68k-ref/cputest-data/68020")
    i = 1
    while i < len(a):
        if a[i] == "-w": waits = int(a[i + 1]); i += 2
        elif a[i] == "-j": jobs = int(a[i + 1]); i += 2
        elif a[i] == "-d": data = a[i + 1]; i += 2
        elif a[i] == "-fpu": tb = "tb_wuae_fpu"; i += 1
        elif a[i] == "-i": only = a[i + 1:]; break
        else: sys.exit(__doc__)
    setdir = os.path.join(data, "2_" + name)
    ins = sorted(d for d in os.listdir(setdir) if os.path.isdir(os.path.join(setdir, d)))
    if only:
        ins = [d for d in ins if d in only]
    # biggest first, so that the long ones do not end up alone at the end
    size = lambda d: sum(os.path.getsize(os.path.join(setdir, d, f)) for f in os.listdir(os.path.join(setdir, d)))
    ins.sort(key=size, reverse=True)
    out = os.path.join(ROOT, "build", "wuae", "%s-w%d" % (name, waits))
    os.makedirs(out, exist_ok=True)

    def run(d):
        r = subprocess.run([os.path.join(ROOT, "build/tb", tb), setdir, d, "-w", str(waits), "-f", "40"],
                           cwd=ROOT, capture_output=True, text=True)
        with open(os.path.join(out, d + ".txt"), "w") as f:
            f.write(r.stdout + r.stderr)
        s = [l for l in r.stdout.splitlines() if l.startswith("SUM ")]
        return d, (s[0] if s else "ERR %s %s" % (d, r.stderr.strip()[:200]))

    with ThreadPoolExecutor(jobs) as ex:
        res = dict(ex.map(run, ins))
    tot = {"rounds": 0, "run": 0, "pass": 0, "fail": 0, "undefined-ccr": 0, "generator-skipped": 0, "traced": 0}
    cats, bad, lines = {}, [], []
    for d in sorted(res):
        l = res[d]; lines.append(l)
        if not l.startswith("SUM"):
            bad.append(d); continue
        w = l.split("|")[0].split()
        for k in tot:
            tot[k] += int(w[w.index(k) + 1])
        if int(w[w.index("fail") + 1]):
            bad.append(d)
        for c in l.split("|")[1].split():
            k, v = c.split("="); cats[k] = cats.get(k, 0) + int(v)
    text = "\n".join(lines) + "\n"
    text += "TOTAL %s waits 0-%d: %d instructions, %s\n" % (name, waits, len(res), ", ".join("%s %d" % kv for kv in tot.items()))
    text += "failure kinds: %s\n" % (", ".join("%s %d" % kv for kv in sorted(cats.items())) or "none")
    text += "instructions with a failure (%d): %s\n" % (len(bad), " ".join(bad) or "none")
    with open(out + ".txt", "w") as f:
        f.write(text)
    print("\n".join(text.splitlines()[-3:]))
    for d in bad:
        print("  " + res[d])
    sys.exit(1 if bad else 0)

main()
