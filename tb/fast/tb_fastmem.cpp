// Bench of the memory test at a test speed (rtl/fast/fast_sdram.v; session F1) with the SDRAM model of the
// adapter's bench.  Written from scratch for this project, after tb/a7/tb_memtest.cpp.
//
// The bench is the board and the PLL: it makes the 12x clock and 7M (12x divided by 12), waits for the
// reference that b64_clk.v makes (it must come 2 x 7M and never move), says "locked" and from then on makes
// the new clock at MUL x 7M, an edge `pll` ns behind the reference's edge.
//   mt_fastNN[edge] [key=value ...]
//     passes=N   stop after N pass lines on the serial port              (default 2)
//     sdd=ns     loop delay: the SDRAM's clock out plus the data in      (default 3: specification 12.5)
//     pll=ns     the new clock's edge behind the reference's             (default 3)
//     baud=N     clocks per serial bit, as the build has it              (default 8)
//     stuck=N    data line N of the SDRAM reads as 0
//     flip=N     one bit of every Nth word read is inverted
//     nolock=1   the PLL never locks: no clock may reach the design
//     lockbit=N  the build's LOCK_BIT                                    (default 6)
//     max=N      give up after N clocks                                  (default 400,000,000)
// The serial text goes to stdout, a summary to stderr.  The status is 0 when the passes came and the SDRAM
// model saw no broken rule (its rules are in nanoseconds: tb/adapter/sdram_model.h).
#include "Vfast_sdram.h"
#include "Vfast_sdram___024root.h"
#include "verilated.h"
#include "../adapter/sdram_model.h"
#include <cmath>
#include <cstdlib>
#include <map>
#include <string>
#ifndef MUL
#define MUL 16
#endif
#define PLL(x) t->rootp->fast_sdram__DOT__u_clk__DOT__u_pll__DOT__##x
#define CLKU(x) t->rootp->fast_sdram__DOT__u_clk__DOT__##x

int main(int argc, char **argv) {
    std::map<std::string, std::string> kv;
    for (int i = 1; i < argc; i++) { std::string s = argv[i]; size_t e = s.find('='); if (e != std::string::npos) kv[s.substr(0, e)] = s.substr(e + 1); }
    auto num = [&](const char *k, double d) { return kv.count(k) ? atof(kv[k].c_str()) : d; };
    const int passes = (int)num("passes", 2), baud = (int)num("baud", 8), stuck = (int)num("stuck", -1);
    const long flip = (long)num("flip", 0), maxc = (long)num("max", 4e8);
    const double sdd = num("sdd", 3.0), pll = num("pll", 3), P7 = 140.97, P12 = P7 / 12, P = P7 / MUL;
    const bool nolock = num("nolock", 0) != 0;
    int carrier = 0;
    SdramModel sd; sd.init(1);
    Vfast_sdram *t = new Vfast_sdram;
    t->clk_12x = 0; t->clk_7m = 0; t->eval();
    // the 12x clock with 7M up to time `at`; the reference's edges are watched
    long j12 = 0, n_ref = 0, ref_bad = 0; double t_ref = -1; bool ref_was = false;
    auto to12 = [&](double at) {
        for (; j12 * P12 / 2 < at; j12++) {
            double tj = j12 * P12 / 2;
            if (j12 & 1) t->clk_7m = std::fmod(tj + 2.5, P7) < P7 / 2;
            t->clk_12x = !(j12 & 1); t->eval();
            bool r = CLKU(ref14);
            if (r && !ref_was) {
                if (n_ref >= 10) { double d = (tj - t_ref) / (P7 / 2); if (std::fabs(d - std::lround(d)) > 1e-6) ref_bad++; }
                else t_ref = tj;
                n_ref++;
            }
            ref_was = r;
        }
    };
    double at = 0;
    while (n_ref < 10 && at < 1e6) { at += P12; to12(at); }
    if (n_ref < 10) { fprintf(stderr, "FAIL: no reference for the PLL\n"); return 1; }
    if (!nolock) PLL(tb_lock) = 1;
    const int lockbit = (int)num("lockbit", 6);                                         // (the build's LOCK_BIT: 6 in the quick builds)
    for (long i = 0; i < (4L << lockbit) && !((CLKU(n) >> lockbit) & 1); i++) { at += P12; to12(at); }
    const double T0 = t_ref + pll + std::ceil((at + P12 - (t_ref + pll)) / P) * P;
    std::deque<std::pair<double, SdPins>> ed;
    long nrd = 0;
    auto dq = [&](double a) {
        while (!ed.empty() && ed.front().first <= a) { sd.edge(ed.front().first, ed.front().second); ed.pop_front(); }
        uint16_t v = sd.dq(a);
        if (stuck >= 0) v &= (uint16_t)~(1u << stuck);
        if (flip && ++nrd % flip == 0) v ^= 0x0100;
        return v;
    };
    int bit = -1, cnt = 0, sh = 0, got = 0, green = 0, blue = 0, red_at = -1; bool lg = false, lb = t->led_b;
    std::string line;
    long k = 0, sdclk = 0, txlow = 0;
    for (; k < maxc && got < passes; k++) {
        double te = T0 + k * P;
        to12(te);
        t->sdram_dq = dq(te);
        PLL(tb_clk) = 1; t->eval();
        SdPins q;
        q.a = t->sdram_a; q.ba = t->sdram_ba; q.cs_n = t->sdram_cs_n; q.ras_n = t->sdram_ras_n; q.cas_n = t->sdram_cas_n;
        q.we_n = t->sdram_we_n; q.cke = t->sdram_cke; q.dqm = t->sdram_dqm; q.dq = t->sdram_dq__out; q.dq_en = t->sdram_dq__en;
        if (!(t->cpu_bg_n && t->cbt_oe_d0_7_n && t->cbt_oe_d8_15_n && t->cbt_oe_ctl_hi_n && t->cbt_oe_a8_17_n && t->cbt_oe_a1_7_n)) carrier++;
        bool tx = t->uart_tx;
        if (!tx) txlow++;
        if (t->led_g != lg) { lg = t->led_g; green++; }
        if (t->led_b != lb) { lb = t->led_b; blue++; }
        if (t->led_r && red_at < 0) red_at = got;
        to12(te + P / 2);
        t->sdram_dq = dq(te + P / 2);
        PLL(tb_clk) = 0; t->eval();
        if (t->sdram_clk) { ed.push_back({te + P / 2 + sdd, q}); sdclk++; }   // the SDRAM's clock rises here, once the gate is open
        if (bit < 0) { if (!tx) { bit = 0; cnt = baud + baud / 2; sh = 0; } }
        else if (--cnt == 0) {
            if (bit < 8) { sh |= tx << bit; bit++; cnt = baud; }
            else {
                if (!tx) fprintf(stderr, "serial: no stop bit\n");
                bit = -1;
                if (sh == '\n') { puts(line.c_str()); fflush(stdout); if (line.compare(0, 5, "pass ") == 0) got++; line.clear(); }
                else if (sh != '\r') line += (char)sh;
            }
        }
    }
    sd.summary(stderr);
    fprintf(stderr, "%d passes in %ld clocks, green changed %d times, blue %d times, red %s\n", got, k, green, blue, red_at < 0 ? "never" : "on");
    if (red_at >= 0) fprintf(stderr, "red came on in pass %d\n", red_at + 1);
    if (carrier) fprintf(stderr, "a bus switch or BG was low\n");
    if (ref_bad) fprintf(stderr, "the PLL's reference moved against 7M (%ld edges)\n", ref_bad);
    if (nolock) {      // no lock: the gate stays shut, nothing may have moved
        fprintf(stderr, "no lock: %ld clocks of the SDRAM, the serial line low in %ld clocks, blue changed %d times\n", sdclk, txlow, blue);
        return (sdclk == 0 && txlow == 0 && blue == 0 && green == 0) ? 0 : 1;
    }
    return (got == passes && sd.errors == 0 && !carrier && !ref_bad) ? 0 : 1;
}
