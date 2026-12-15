// Bench of the memory test (rtl/a7/a7_0_sdram.v) with the SDRAM model of the
// adapter's bench.  Written from scratch for this project.
//
//   mt_xxx [key=value ...]
//     passes=N   stop after N pass lines on the serial port              (default 3)
//     sdd=ns     loop delay: the SDRAM's clock out plus the data in      (default 4)
//     baud=N     clocks per serial bit, as the build has it              (default 8)
//     stuck=N    data line N of the SDRAM reads as 0
//     alias=N    bit N of the column/row address pins is always 0 for the SDRAM
//     flip=N     one bit of every Nth word read is inverted
//     mask=1     the SDRAM does not see the byte mask
//     max=N      give up after N clocks                                  (default 400,000,000)
// The serial text goes to stdout, a summary to stderr.  The status is 0 when
// the passes came and the SDRAM model saw no broken rule; whether the text is
// the right one is for run.sh.
#ifdef STEP2
#include "Va7_2_sdram.h"
typedef Va7_2_sdram Top;
#define CLK clk_12x
#else
#include "Va7_0_sdram.h"
typedef Va7_0_sdram Top;
#define CLK clk_25m
#endif
#include "verilated.h"
#include "../adapter/sdram_model.h"
#include <cstdlib>
#include <map>
#include <string>

int main(int argc, char **argv) {
    std::map<std::string, std::string> kv;
    for (int i = 1; i < argc; i++) { std::string s = argv[i]; size_t e = s.find('='); if (e != std::string::npos) kv[s.substr(0, e)] = s.substr(e + 1); }
    auto num = [&](const char *k, double d) { return kv.count(k) ? atof(kv[k].c_str()) : d; };
    const int passes = (int)num("passes", 3), baud = (int)num("baud", 8), stuck = (int)num("stuck", -1), alias = (int)num("alias", -1);
    const long flip = (long)num("flip", 0), maxc = (long)num("max", 4e8);
    const double sdd = num("sdd", 4), P = 1000.0 / 85.0;
    int carrier = 0;
    const bool nomask = num("mask", 0) != 0;
    SdramModel sd; sd.init(1);
    Top *t = new Top;
    t->CLK = 0; t->eval();
    std::deque<std::pair<double, SdPins>> ed;
    long nrd = 0;
    auto dq = [&](double at) {
        while (!ed.empty() && ed.front().first <= at) { sd.edge(ed.front().first, ed.front().second); ed.pop_front(); }
        uint16_t v = sd.dq(at);
        if (stuck >= 0) v &= (uint16_t)~(1u << stuck);
        if (flip && ++nrd % flip == 0) v ^= 0x0100;
        return v;
    };
    int bit = -1, cnt = 0, sh = 0, got = 0, green = 0, blue = 0, red_at = -1; bool lg = false, lb = t->led_b;
    std::string line;
    long k = 0;
    for (; k < maxc && got < passes; k++) {
        double te = k * P;
        t->sdram_dq = dq(te);
        t->CLK = 1; t->eval();
        SdPins q;
        q.a = t->sdram_a; if (alias >= 0) q.a &= (uint16_t)~(1u << alias);
        q.ba = t->sdram_ba; q.cs_n = t->sdram_cs_n; q.ras_n = t->sdram_ras_n; q.cas_n = t->sdram_cas_n;
        q.we_n = t->sdram_we_n; q.cke = t->sdram_cke; q.dqm = nomask ? 0 : t->sdram_dqm; q.dq = t->sdram_dq__out; q.dq_en = t->sdram_dq__en;
#ifdef STEP2
        if (!(t->cpu_bg_n && t->cbt_oe_d0_7_n && t->cbt_oe_d8_15_n && t->cbt_oe_ctl_hi_n && t->cbt_oe_a8_17_n && t->cbt_oe_a1_7_n)) carrier++;
#endif
        bool tx = t->uart_tx;
        if (t->led_g != lg) { lg = t->led_g; green++; }
        if (t->led_b != lb) { lb = t->led_b; blue++; }
        if (t->led_r && red_at < 0) red_at = got;
        t->sdram_dq = dq(te + P / 2);
        t->CLK = 0; t->eval();
        if (t->sdram_clk) ed.push_back({te + P / 2 + sdd, q});   // the SDRAM's clock rises here, once the gate is open
        // the serial port, sampled in the middle of each bit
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
    return (got == passes && sd.errors == 0 && !carrier) ? 0 : 1;
}
