#!/usr/bin/env python3
"""tb/softice/forms.py: the forms of the SoftIce module's memory, measured in clocks (session SI1,
docs/SOFTICE.md section 3).  Written for this project.  NO SOFTICE BOARD EXISTS: these are simulations.

Runs the profiler loads (bench/loads and tb/softice/loads) from fast RAM on the benches given, each a pair
NAME=PATH, and prints the clocks of the timed (second) pass of each, with the change against the first bench.

    python3 tb/softice/forms.py [-o FILE] [--loads a,b,...] NAME=build/.../tb_adapter ...
"""
import os, re, subprocess, sys

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
LOADS = ["bench_c", "dhry", "cc", "os", "copy", "mem", "sird", "siwr", "sicp", "sicode"]


def sh(*a):
    subprocess.run(a, cwd=ROOT, check=True)


def rom(load):
    d = os.path.join(ROOT, "build/speed_si", load)
    os.makedirs(d, exist_ok=True)
    src = "build/loads_si/%s.bin" % load if load.startswith("si") else "build/loads/%s.bin" % load
    sh("cp", src, d + "/load.bin")
    sh("m68k-elf-as", "-m68020", "-I", d, "-I", "tb", "tb/adapter/rom/prof.s", "-o", d + "/prof.o")
    sh("m68k-elf-ld", "-T", "tb/adapter/rom/rom.ld", d + "/prof.o", "-o", d + "/prof.elf")
    sh("m68k-elf-objcopy", "-O", "binary", d + "/prof.elf", d + "/prof.bin")
    return d + "/prof.bin"


def main():
    a = sys.argv[1:]
    out = None
    if "-o" in a:
        out = a[a.index("-o") + 1]; del a[a.index("-o"):a.index("-o") + 2]
    loads = LOADS
    if "--loads" in a:
        loads = a[a.index("--loads") + 1].split(","); del a[a.index("--loads"):a.index("--loads") + 2]
    benches = [x.split("=", 1) for x in a]
    lines = ["\t".join(["load", "insn"] + [n for n, _ in benches] + ["result"])]
    bad = 0
    for l in loads:
        r = rom(l)
        row, base, d0s, insn = [], None, set(), ""
        for n, exe in benches:
            p = subprocess.run([os.path.join(ROOT, exe), r, "prof=1"], cwd=ROOT, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
            m = re.search(r"instructions (\d+), clocks (\d+)", p.stdout)
            e = re.search(r"rule errors (\d+)", p.stdout)
            if p.returncode or not m or not e or e.group(1) != "0":
                sys.stderr.write("%s on %s: status %d\n%s\n" % (l, n, p.returncode, p.stdout[-1500:])); bad += 1; row.append("FAILED"); continue
            c = int(m.group(2)); insn = m.group(1)
            d0 = re.search(r"result ([0-9a-fA-F]{8})", p.stdout); d0s.add(d0.group(1) if d0 else "?")
            if base is None:
                base = c; row.append("%d" % c)
            else:
                row.append("%d (%+.1f%%)" % (c, 100.0 * (c - base) / base))
        if len(d0s) != 1:
            sys.stderr.write("%s: the results differ between the benches: %s\n" % (l, sorted(d0s))); bad += 1
        lines.append("\t".join([l, insn] + row + ["/".join(sorted(d0s))]))
    w = [max(len(x.split("\t")[i]) for x in lines) for i in range(len(lines[0].split("\t")))]
    for x in lines:
        print("  ".join(v.ljust(w[i]) if i == 0 else v.rjust(w[i]) for i, v in enumerate(x.split("\t"))))
    if out:
        open(out, "w").write("\n".join(lines) + "\n")
    sys.exit(1 if bad else 0)


main()
