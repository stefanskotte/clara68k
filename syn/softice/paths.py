#!/usr/bin/env python3
"""syn/softice/paths.py [selftest] REPORT MUL [m16]: syn/fast/paths.py for a placement for the SoftIce module (SI1).

Written for this project.  NO SOFTICE BOARD EXISTS.  The same checks as at the present module's test speeds,
with this board's numbers (docs/SOFTICE.md sections 3.4 and 5):
  - the memory has 32 data lines: 53 outputs (12 of the 13 address lines, 2 bank, 4 masks, 3 command lines, 32
    data; the top address line is a constant low while 32 MB of the 64 are used, so it has no register), 32 data
    enables and 32 data inputs must be registered in the pins' own cells, at EVERY speed, 12x too (the first
    form, m16, has the present controller: 36, 16 and 16 above 12x; at 12x that controller has its data
    enables and inputs outside the pins' cells, as on the present module, so m16 at 12x is listed, not checked);
  - the estimate of the PLL's and the clock tree's delay D for this FPGA (speed grade 8) is 1.8 to 3.8 ns, so
    the crossing from the 12x clock must be over D_MIN = 1.8 ns earlier than on the present module;
  - at 12x there is no PLL and no crossing: every path is the 12x clock's own and must meet 11.75 ns."""
import importlib.util, os, sys
spec = importlib.util.spec_from_file_location("fastpaths", os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "fast", "paths.py"))
P = importlib.util.module_from_spec(spec); spec.loader.exec_module(P)
a = sys.argv[1:]
st = bool(a) and a[0] == "selftest"
if st: a = a[1:]
path, mul = a[0], int(a[1]); m16 = len(a) > 2 and a[2] == "m16"
P.D_MIN = 1.8
P.PINS = (53, 32, 32) if not m16 else (36, 16, 16)
if m16 and mul == 12:
    P.run(P.load(path), mul, True); print("paths: listed only (the first form at 12x)"); sys.exit(0)
at12 = mul == 12
if not st:
    b = P.run(P.load(path), mul, at12)
    print("paths: %s" % ("ok" if b == 0 else "FAIL (%d)" % b))
    sys.exit(1 if b else 0)
quiet = lambda *x: None
n = 0
if P.run(P.load(path), mul, at12, quiet) != 0: print("selftest FAIL: the report itself is refused"); n += 1
def case(name, change):
    global n
    r = P.load(path); change(r)
    if P.run(r, mul, at12, quiet) == 0: print("selftest FAIL: %s is not noticed" % name); n += 1
    else: print("selftest pass: %s is noticed" % name)
def slow12(r):
    for p in r["critical_paths"]:
        if P.kind(p["from"]) == "12x" and P.kind(p["to"]) == "12x": p["path"][0]["delay"] += 10.0
def unpack(port):
    def f(r):
        for nn in r["detailed_net_timings"]:
            for e in nn["endpoints"]:
                if P.IOL.match(e["cell"]) and e["port"] == port: e["cell"] = e["cell"][:-4]; e["port"] = "I"; return
    return f
def unpack_in(r):
    for nn in r["detailed_net_timings"]:
        if P.IOL.match(nn["driver"]) and nn.get("port") == "INFF": nn["driver"] = nn["driver"][:-4]; nn["port"] = "O"; return
def slow_m7(r):
    for nn in r["detailed_net_timings"]:
        if P.M7.search(nn.get("net", "")) or P.M7D.search(nn.get("driver", "")):
            for e in nn["endpoints"]:
                if P.kind(e.get("event")) == "sys": e["delay"] = [P.dly(e) + 4.0] * 2
case("a 12x path of 10 ns more", slow12)
case("a memory output register outside its pin's cell", unpack("TXDATA0"))
if P.PINS[1]: case("a data enable register outside its pin's cell", unpack("TSDATA0"))
if P.PINS[2]: case("a data input register outside its pin's cell", unpack_in)
if not at12: case("m7 arriving 4 ns later", slow_m7)
sys.exit(1 if n else 0)
