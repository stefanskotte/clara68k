#!/usr/bin/env python3
"""Where the clocks go, on both processors, with translation off and on (session P1, docs/LOG.md of
27 December 2026).  Written for this project.

Runs the profiler loads (bench/loads) from fast RAM on the adapter benches that `make -C tb prof` and
`make -C tb MMU=1 prof` have built, and prints one table: the clocks of the timed pass, the clocks per
instruction, and where they go by kind.  The 68030 is run three times: translation off, the identity
mapping of tb/adapter/rom/ident.s (one table, early termination), and its library-shaped mapping
(--defsym LIBMAP=1: three levels, pages of 4 KB, a root each for supervisor and user).

    python3 tb/adapter/speed.py [-o FILE] [--fpu] [--loads a,b,...] [--cfg 020,030,030id,030lib] [--cacr LIST]
        --fpu     the benches with the FPU (tb_adapter_fpu), and the fp load with them
        --cacr    (session C1, the cache switch) each build is run once for every entry of LIST: `none` (CACR is
                  never written: both caches on), or what the ROM writes to CACR before the load, in hex, one
                  value or two with `>` between them (101>1: the 68030's data cache switched on, then off alone)
        -o FILE   the table also as tab-separated text
The ROMs are assembled into build/speed/.
"""
import os, re, subprocess, sys

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
INT = ["bench_c", "cc", "dhry", "os", "copy", "mem"]
CFG = {"020": ("build/adapter", []), "030": ("build/adapter030", []),
       "030id": ("build/adapter030", ["--defsym", "IDENT=1"]),
       "030lib": ("build/adapter030", ["--defsym", "IDENT=1", "--defsym", "LIBMAP=1"])}
GROUPS = [("decode", "decode"), ("ea", "effective address"), ("exec", "execute"), ("fetch", "waits for fetch"),
          ("read", "waits for read data"), ("port", "waits for the data port"), ("branch", "branches"),
          ("mdf", "multiplier, divider, FPU")]


def sh(*a, **k):
    return subprocess.run(a, cwd=ROOT, check=True, **k)


def rom(cfg, load, cacr="none"):
    d = os.path.join(ROOT, "build/speed", cfg + ("" if cacr == "none" else "_c" + cacr.replace(">", "_")), load)
    os.makedirs(d, exist_ok=True)
    sh("cp", "build/loads/%s.bin" % load, d + "/load.bin")
    sw = [] if cacr == "none" else sum((["--defsym", "CACR%d=0x%s" % (i + 1, v)] for i, v in enumerate(cacr.split(">"))), [])
    sh("m68k-elf-as", "-m68020", *CFG[cfg][1], *sw, "-I", d, "-I", "tb", "tb/adapter/rom/prof.s", "-o", d + "/prof.o")
    sh("m68k-elf-ld", "-T", "tb/adapter/rom/rom.ld", d + "/prof.o", "-o", d + "/prof.elf")
    sh("m68k-elf-objcopy", "-O", "binary", d + "/prof.elf", d + "/prof.bin")
    return d + "/prof.bin"


def run(cfg, load, fpu, cacr="none"):
    exe = os.path.join(ROOT, CFG[cfg][0], "tb_adapter_fpu" if fpu else "tb_adapter")
    p = subprocess.run([exe, rom(cfg, load, cacr), "prof=1"], cwd=ROOT, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
    t = p.stdout
    m = re.search(r"instructions (\d+), clocks (\d+)", t)
    if not m:
        sys.exit("%s %s: no profile\n%s" % (cfg, load, t[-2000:]))
    r = {"insn": int(m.group(1)), "clocks": int(m.group(2))}
    for k, name in GROUPS:
        g = re.search(r"PROFG\s+" + re.escape(name) + r".*?(\d+)\s+[\d.]+\s+[\d.]+%", t)
        r[k] = int(g.group(1)) if g else 0
    e = re.search(r"data reads ([\d.]+), writes ([\d.]+), changes of flow ([\d.]+)", t)
    r["rd"], r["wr"], r["cof"] = (float(x) for x in e.groups())
    d0 = re.search(r"result ([0-9a-fA-F]{8})", t)
    r["d0"] = d0.group(1) if d0 else ""
    r["raw"] = t
    return r


def main():
    a = sys.argv[1:]
    fpu = "--fpu" in a
    out = a[a.index("-o") + 1] if "-o" in a else None
    loads = a[a.index("--loads") + 1].split(",") if "--loads" in a else INT + (["fp"] if fpu else [])
    cfgs = a[a.index("--cfg") + 1].split(",") if "--cfg" in a else list(CFG)
    cacrs = a[a.index("--cacr") + 1].split(",") if "--cacr" in a else ["none"]
    sh("make", "-s", "-C", "bench/loads", stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    rows = []
    for l in loads:
        base = None
        for c in cfgs:
            if len(cacrs) > 1:
                base = None                 # with a list of CACR values: each build against its own first entry
            for v in cacrs:
                r = run(c, l, fpu, v)
                if base is None:
                    base = r
                rows.append((l, c + ("" if cacrs == ["none"] else " CACR " + v), r, base))
    hdr = ["load", "build", "insn", "clocks", "cpi", "over"] + [k for k, _ in GROUPS] + ["rd/i", "wr/i", "cof/i", "d0"]
    lines = ["\t".join(hdr)]
    for l, c, r, b in rows:
        n = r["insn"]
        lines.append("\t".join([l, c + ("+fpu" if fpu else ""), str(n), str(r["clocks"]), "%.3f" % (r["clocks"] / n),
                                "%+.1f%%" % (100.0 * (r["clocks"] - b["clocks"]) / b["clocks"])] +
                               ["%.3f" % (r[k] / n) for k, _ in GROUPS] + ["%.3f" % r["rd"], "%.3f" % r["wr"], "%.3f" % r["cof"], r["d0"]]))
    w = [max(len(x.split("\t")[i]) for x in lines) for i in range(len(hdr))]
    for x in lines:
        print("  ".join(v.ljust(w[i]) if i < 2 else v.rjust(w[i]) for i, v in enumerate(x.split("\t"))))
    if out:
        open(out, "w").write("\n".join(lines) + "\n")
        with open(out + ".raw", "w") as f:
            for l, c, r, b in rows:
                f.write("==== %s %s\n%s\n" % (l, c, r["raw"]))


main()
