#!/usr/bin/env python3
# tools/fast/clkplan.py: where the bus edges and the look at DTACK stand at 16x, 20x and 22x of 7M, against the
# proven 12x pair (PHASE_OFS 1, DTACK_LAT 3), for every setting of rtl/adapter/b64_clk.v and b64_grid.v.
# Written for this project (session F1); docs/ADAPTER_SPEC.md 3.2 has its tables.
#
# The model, in nanoseconds.  The 12x clock's edge s (as b64_clk.v's flip-flops see it) is at s * T12, and edge 0 is
# step 0 of the 12x grid (OFS12 1: the grid of the 12x build).  The PLL's clock has an edge at REF_STEP * T12 + D and
# then every Tn; D is the reference's way to the PLL, the PLL's error and the new clock's tree.  `m7` rises at 12x
# step REF_STEP + M7_DLY and reaches b64_grid.v's first flip-flop r later; that flip-flop takes it at a falling
# edge of the new clock, two more follow, and the grid shows PHASE_OFS in the period in which the edge is seen.
#   python3 tools/fast/clkplan.py            the tables
#   python3 tools/fast/clkplan.py MUL        every setting of that speed
import math, sys

T7 = 141.0                      # 12 x 11.75 ns (PAL: 140.97)
T12 = T7 / 12
D_NOM, R_NOM = 3.75, 2.0        # the estimates (specification 3.2)

def plan(mul, ref_step, m7_dly, phase_ofs, d=D_NOM, r=R_NOM):
    """(step 0 against the 12x grid's step 0 in ns, the window of x = r - d in which the sample of m7 is the same)"""
    tn = T7 / mul
    base = ref_step * T12 + d                       # a rising edge of the new clock
    tm = (ref_step + m7_dly) * T12 + r              # m7 at the sampling flip-flop
    n0 = math.ceil((tm - base) / tn - 0.5 - 1e-9)   # the first falling edge at or after it: base + (n0 + 0.5) * tn
    step0 = base + (n0 + 3 - phase_ofs) * tn
    off = (step0 + T7 / 2) % T7 - T7 / 2
    # the window: with x = r - d, tm - base = m7_dly * T12 + x; the same n0 while (n0 - 0.5) * tn < that <= (n0 + 0.5) * tn
    lo = (n0 - 0.5) * tn - m7_dly * T12
    hi = (n0 + 0.5) * tn - m7_dly * T12
    return off, lo, hi

def best_ofs(mul, ref_step, m7_dly):
    """the PHASE_OFS that puts step 0 nearest to the 12x grid's, with the offset"""
    return min(((abs(plan(mul, ref_step, m7_dly, p)[0]), p) for p in range(mul)))[1]

DEF = {16: (1, 4, 4), 20: (2, 5, 5), 22: (4, 10, 6)}     # M7_DLY (b64_clk.v), a second choice of it, DTACK_LAT

def table(mul, every=False):
    tn = T7 / mul
    j = DEF[mul][0]
    print(f"{mul}x: period {tn:.4f} ns, {mul // 2} clocks in a reference period; m7 {j} steps of 12x behind the reference")
    rows = []
    for rs in range(6):
        for dly in ([j, j + 6] if not every else range(12)):
            p = best_ofs(mul, rs, dly)
            off, lo, hi = plan(mul, rs, dly, p)
            rows.append((off, rs, dly, p, lo, hi))
    for off, rs, dly, p, lo, hi in sorted(rows):
        lat = DEF[mul][2]
        look = off + T7 / 2 - lat * tn - (T7 / 2 - 3 * T12)
        print(f"  REF_STEP {rs} M7_DLY {dly:2d} PHASE_OFS {p:2d}: step 0 {off:+6.2f} ns (D {D_NOM}); before D {off - D_NOM:+6.2f};"
              f" look at DTACK (LAT {lat}) {look:+6.2f}; m7 window x {lo:+5.2f} to {hi:+5.2f} (estimate {R_NOM - D_NOM:+.2f})")

if __name__ == "__main__":
    for mul in ([int(sys.argv[1])] if len(sys.argv) > 1 else [16, 20, 22]):
        table(mul, len(sys.argv) > 1)
