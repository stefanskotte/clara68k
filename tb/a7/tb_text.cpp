// Bench of the two small bring-up designs: a7_hello (-DHELLO) and a7_pins
// (-DPINS).  Written from scratch for this project.  It decodes the serial
// text, records the LEDs, and for a7_pins plays the Amiga side: 7M, the
// open-drain RESET and HALT lines, and one line at a time pulled low.  Every
// output that must hold one level is checked in every clock.
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <string>
#include <vector>
#include "verilated.h"
#ifdef HELLO
#include "Va7_hello.h"
#else
#include "Va7_pins.h"
#endif

static int errors = 0;
static void bad(const char *what, long k) { if (errors++ < 10) printf("ERROR at clock %ld: %s\n", k, what); }

struct Serial {                          // 8 clocks per bit
    int bit = -1, cnt = 0, sh = 0; std::string line; std::vector<std::string> lines;
    void step(bool tx) {
        if (bit < 0) { if (!tx) { bit = 0; cnt = 12; sh = 0; } }
        else if (--cnt == 0) {
            if (bit < 8) { sh |= tx << bit; bit++; cnt = 8; }
            else { if (!tx) errors++; bit = -1; if (sh == '\n') { lines.push_back(line); line.clear(); } else if (sh != '\r') line += (char)sh; }
        }
    }
};

#ifdef HELLO
int main() {
    Va7_hello t; Serial s;
    const int want[6] = {1, 2, 4, 7, 0, 0};
    for (long k = 0; k < 20000L * 13; k++) {
        t.clk_25m = 1; t.eval();
        s.step(t.uart_tx);
        int led = t.led_r | t.led_g << 1 | t.led_b << 2;
        if (k % 20000 > 4 && led != want[k / 20000 % 6]) bad("LEDs", k);
        t.clk_25m = 0; t.eval();
    }
    const char *nm[6] = {"led_r ", "led_g ", "led_b ", "all 3 ", "none  ", "none  "};
    if (s.lines.size() != 13) bad("number of lines", (long)s.lines.size());
    for (size_t i = 0; i < s.lines.size(); i++) {
        char w[80]; snprintf(w, sizeof w, "a7_0_hello  line %04zX  high now: %s ", i, nm[i % 6]);
        if (s.lines[i] != w) { bad("text", (long)i); printf("  [%s]\n  [%s]\n", s.lines[i].c_str(), w); }
    }
    printf("%s\nhello: %s\n", s.lines[3].c_str(), errors ? "FAIL" : "pass");
    return errors != 0;
}
#else
int main() {
    Va7_pins t; Serial s;
    long k = 0, e_rise = -1, e_period = 0, e_high = 0, rel = -1;
    bool e_q = false, stop7 = false, locked_once = false; int low = 0;       // low: the line held low from outside (0: none)
    int slip = 0;
    auto clock = [&]() {
        int ph = (int)((k + slip) % 12);
        auto inputs = [&]() {
            bool rl = (t.cpu_reset_n__en && !t.cpu_reset_n__out) || low == 1, hl = (t.cpu_halt_n__en && !t.cpu_halt_n__out) || low == 2;
            t.cpu_reset_n = !rl; t.cpu_halt_n = !hl;
            t.cpu_berr_n = low != 3; t.cpu_br_n = low != 4; t.cpu_bgack_n = low != 5; t.cpu_dtack_n = low != 6; t.cpu_vpa_n = low != 7;
            t.cpu_ipl_n = low == 8 ? 5 : 7; t.cfgin_n = low == 9; t.cpu_vma_n = 1; t.cpu_fc = 7;
        };
        inputs(); t.clk_12x = 1; t.eval();
        // what must never change, and what must never be driven high
        if (!t.cpu_bg_n) bad("BG low", k);
        if (!t.cbt_oe_d0_7_n || !t.cbt_oe_d8_15_n || !t.cbt_oe_ctl_hi_n || !t.cbt_oe_a8_17_n || !t.cbt_oe_a1_7_n) bad("a bus switch is on", k);
        if (!t.sdram_cs_n || !t.sdram_cke) bad("the SDRAM is selected", k);
        if ((t.cpu_reset_n__en && t.cpu_reset_n__out) || (t.cpu_halt_n__en && t.cpu_halt_n__out)) bad("RESET or HALT driven high", k);
        if (rel < 0 && !t.cpu_reset_n__en && !t.cpu_halt_n__en) rel = k;
        if (rel >= 0 && (t.cpu_reset_n__en || t.cpu_halt_n__en)) bad("RESET or HALT driven after the hold", k);
        if (t.cpu_e && !e_q) { if (e_rise >= 0) e_period = k - e_rise; e_rise = k; }
        if (!t.cpu_e && e_q) e_high = k - e_rise;
        e_q = t.cpu_e;
        s.step(t.uart_tx);
        if (!stop7) t.clk_7m = ph < 6;
        t.clk_12x = 0; t.eval();
        k++;
    };
    auto run = [&](long n) { for (long i = 0; i < n; i++) clock(); };
    run(6000);
    if (rel < 4096 || rel > 4100) bad("length of the power-up hold", rel);
    if (e_period != 120 || e_high != 48) { bad("E", e_period); printf("  period %ld, high %ld\n", e_period, e_high); }
    // blue: 64 clocks of 7M are one place; 12 places make one group
    for (int c = 0; c <= 9; c++) {
        low = c; run(12 * 64 * 12 * 3 + 2000);
        // find the end of a group: count flashes in two whole groups
        int rises = 0, on = 0; bool q = t.led_b;
        for (long i = 0; i < 12 * 64 * 12 * 2; i++) { clock(); if (t.led_b && !q) rises++; q = t.led_b; on += t.led_b; }
        int want = (c == 0) ? 0 : (c <= 2) ? 0 : 2 * c;
        if (rises != want) { bad("blue's flashes", c); printf("  line %d: %d flashes in two groups\n", c, rises); }
        if (c == 0 && on != 12 * 64 * 12 * 2) bad("blue not steady on an idle bus", on);
        if ((c == 1 || c == 2) && on) bad("blue on during a reset", c);
        if (t.led_r) bad("red without a slip", c);
        size_t n = s.lines.size(); run(24000 * 2);
        if (s.lines.size() < n + 1) bad("no serial line", c);
        else if (c == 0 || c == 8) printf("%s\n", s.lines.back().c_str());
        char x[8]; snprintf(x, sizeof x, "X=%d", c);
        if (s.lines.back().find(x) == std::string::npos) { bad("code in the serial line", c); printf("  %s\n", s.lines.back().c_str()); }
    }
    low = 0; run(50000);
    slip = 4; run(50000);
    if (!t.led_r) bad("red stays off after a slip", k);
    if (s.lines.back().find("slip=1") == std::string::npos) bad("slip in the serial line", k);
    stop7 = true; run(50000);
    if (s.lines.back().find("lock=0") == std::string::npos) bad("lock in the serial line", k);
    printf("%s\n", s.lines.back().c_str());
    { bool g = t.led_g; run(50000); if (t.led_g != g) bad("green changes without 7M", k); }
    printf("pins: RESET and HALT let go after %ld clocks, E %ld clocks of 12x, high %ld: %s\n", rel, e_period, e_high, errors ? "FAIL" : "pass");
    return errors != 0;
}
#endif
