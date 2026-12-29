#!/usr/bin/env python3
# syn/fast/isonet.py: are two synthesised netlists (Yosys JSON) the same circuit but for the names?
# Written for this project (session F1).   python3 syn/fast/isonet.py OLD.json NEW.json
# Yosys numbers its cells and wires as it goes, so two runs of unchanged logic from changed source text differ in
# every generated name.  This compares what does not depend on names: for each module, every cell gets a label
# from its type, its parameters and the labels of the nets on its ports, every net one from the ports it is on,
# and that is repeated (colour refinement) for ROUNDS rounds.  Top-level ports keep their names as labels, and
# so do the modules.  The two netlists pass when every module has the same multiset of labels after every round.
# That is a necessary condition for "the same circuit"; with block RAM contents, ROMs and named pins as anchors
# it leaves no room in practice, and tb/fast/same12.sh proves the changed modules equal by other means.
import json, sys, hashlib, collections
ROUNDS = 40
def h(*a):
    return hashlib.blake2b(repr(a).encode(), digest_size=12).hexdigest()
def labels(mod):
    cells = mod["cells"]; ports = mod.get("ports", {})
    netp = collections.defaultdict(list)          # net bit -> [(cell index, port, position)]
    cl = {}
    for cn, c in cells.items():
        par = tuple(sorted((k, str(v)) for k, v in c.get("parameters", {}).items()))
        cl[cn] = h(c["type"], par)
        for pn, bits in c["connections"].items():
            for i, b in enumerate(bits):
                if isinstance(b, int): netp[b].append((cn, pn, i))
    nl = {}
    for pn, p in ports.items():
        for i, b in enumerate(p["bits"]):
            if isinstance(b, int): nl[b] = h("port", pn, i, p["direction"])
    for b in netp: nl.setdefault(b, "n")
    out = []
    for r in range(ROUNDS):
        ncl = {}
        for cn, c in cells.items():
            ncl[cn] = h(cl[cn], tuple((pn, tuple(nl[b] if isinstance(b, int) else "c" + str(b) for b in bits))
                                      for pn, bits in sorted(c["connections"].items())))
        nnl = {}
        for b, eps in netp.items():
            nnl[b] = h(nl[b], tuple(sorted((cl[cn], pn, i) for cn, pn, i in eps)))
        cl, nl = ncl, nnl
        out.append((h(tuple(sorted(collections.Counter(cl.values()).items()))), len(set(cl.values()))))
    return len(cells), out
a, b = (json.load(open(f))["modules"] for f in sys.argv[1:3])
real = lambda m: {k: v for k, v in m.items() if v.get("cells") and not v.get("attributes", {}).get("blackbox")}
a, b = real(a), real(b)
bad = 0
if sorted(a) != sorted(b):
    print("the two netlists have different modules:", sorted(set(a) ^ set(b))); bad = 1
for name in sorted(set(a) & set(b)):
    na, la = labels(a[name]); nb, lb = labels(b[name])
    same = na == nb and la == lb
    print(f"{'same  ' if same else 'DIFFER'} {name}: {na} and {nb} cells, {la[-1][1]} and {lb[-1][1]} kinds of cell after {ROUNDS} rounds")
    bad |= not same
print("isonet:", "the two netlists DIFFER" if bad else "the two netlists are the same circuit but for the names")
sys.exit(1 if bad else 0)
