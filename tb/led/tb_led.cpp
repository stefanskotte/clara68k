// tb_led.cpp: the disk light alone (b64_led, at the end of rtl/adapter/b64_top.v; docs/ADAPTER_SPEC.md 15.2).
// Session L1.  The bench makes the divider, the request line and the fault; led_check.h holds the four rules,
// and each test below adds what it expects besides (how many flashes, how many clocks of light).
//   tb_led [fault=N] [seed=N] [-q]      status 0: every test passed
// fault=N sets the module's fault input in every test (run.sh: each of them must then fail).
#include "Vb64_led.h"
#include "verilated.h"
#include "led_check.h"
#include <cstdlib>
#include <cstring>
#include <functional>
#include <string>

static int g_fault = 0;
static bool g_quiet = false;
static uint64_t g_rng = 1;
static uint32_t rnd() { g_rng ^= g_rng << 13; g_rng ^= g_rng >> 7; g_rng ^= g_rng << 17; return (uint32_t)(g_rng >> 16); }

// One run of the module: a divider of which bit `bit` is the frame's clock, counting once in `every` clocks
// (every == 0: at random, never in two clocks running), and not at all while `stall` says so.
struct Rig {
    Vb64_led *top;
    LedCheck chk;
    int bit, every;
    uint32_t div = 0;
    long k = 0, on = 0, flashes = 0, longest = 0, run = 0;
    bool tick_q = false, led_q = false;
    Rig(int bit_, int every_, uint32_t div0 = 0) : top(new Vb64_led), chk(1L << bit_), bit(bit_), every(every_), div(div0) {
        chk.verbose = !g_quiet;
        top->clk = 0; top->ph = (div >> bit) & 1; top->act = 0; top->steady = 0; top->fault = g_fault; top->eval();
    }
    ~Rig() { delete top; }
    void clock(bool act, bool flt, bool stall = false) {
        bool tick;
        if (stall) tick = false;
        else if (every == 0) tick = !tick_q && (rnd() & 3) == 0;
        else tick = (k % every) == 0;
        top->ph = (div >> bit) & 1; top->act = act; top->steady = flt; top->eval();
        bool led = top->led;
        chk.step(act, flt, led, tick);
        if (led) { on++; run++; if (run > longest) longest = run; if (!led_q) flashes++; } else run = 0;
        led_q = led; tick_q = tick;
        top->clk = 1; top->eval(); top->clk = 0;
        if (tick) div++;
        k++;
    }
    void idle(long n) { while (n-- > 0) clock(false, false); }
    long frame() const { return (2L << bit) * (every ? every : 1); }        // clocks, when the divider is regular
    long half() const { return frame() / 2; }
};

static int n_test = 0, n_fail = 0;
static void test(const char *name, const std::function<bool(std::string &)> &f) {
    std::string why;
    bool ok = f(why);
    n_test++;
    if (!ok) n_fail++;
    if (!g_quiet || !ok) fprintf(stderr, "%s  %s%s%s\n", ok ? "pass" : "FAIL", name, why.empty() ? "" : ": ", why.c_str());
}
#define WANT(c, msg) do { if (!(c)) { why = msg; return false; } } while (0)
static bool rules(Rig &r, std::string &why) {
    if (r.chk.ok()) return true;
    char b[160]; snprintf(b, sizeof b, "rules broken (1: %ld, 2: %ld, 3: %ld, 4: %ld)", r.chk.bad_rule[1], r.chk.bad_rule[2], r.chk.bad_rule[3], r.chk.bad_rule[4]);
    why = b; return false;
}

int main(int argc, char **argv) {
    Verilated::commandArgs(argc, argv);
    for (int i = 1; i < argc; i++) {
        if (!strncmp(argv[i], "fault=", 6)) g_fault = atoi(argv[i] + 6);
        else if (!strncmp(argv[i], "seed=", 5)) g_rng = strtoull(argv[i] + 5, 0, 0) * 0x9E3779B97F4A7C15ull + 1;
        else if (!strcmp(argv[i], "-q")) g_quiet = true;
    }

    // ---- 1. nothing happens: dark, from the first clock on (the state after the FPGA is loaded; no card)
    test("idle is dark, from configuration on (also: no card)", [](std::string &why) {
        for (int every : {1, 12, 0}) {
            Rig r(4, every);
            r.idle(40 * r.frame() + 7);
            WANT(r.on == 0, "the light was on");
            if (!rules(r, why)) return false;
        }
        return true;
    });

    // ---- 2. one short access, at every place of the frame: one flash of exactly half a frame (two if the
    //         access lies across the start of a frame), and it begins within a frame of the access
    test("one access of one clock, at every clock of a frame: one flash of half a frame", [](std::string &why) {
        for (int every : {1, 3, 12}) {
            long fr = (2L << 4) * every;
            for (long at = 0; at < fr; at++) {
                Rig r(4, every);
                r.idle(3 * fr + at);
                r.clock(true, false);
                long k0 = r.k, first = -1;
                for (long i = 0; i < 5 * fr; i++) { r.clock(false, false); if (first < 0 && r.led_q) first = r.k - k0; }
                WANT(r.flashes == 1, "not exactly one flash");
                WANT(r.on == r.half(), "the flash is not half a frame long");
                WANT(first >= 1 && first <= fr, "the flash did not begin within a frame of the access");
                if (!rules(r, why)) return false;
            }
        }
        return true;
    });
    test("one access of the length of a sector, a read or a write (the line does not say which), at every clock of a frame", [](std::string &why) {
        // (a frame of 32 counts at 12 clocks each is 384 clocks; the access is 50 clocks, so it ends inside
        // the frame or lies across its start)
        const int every = 12; long fr = (2L << 4) * every;
        long one = 0, two = 0;
        for (long at = 0; at < fr; at++) {
            Rig r(4, every);
            r.idle(3 * fr + at);
            for (int i = 0; i < 50; i++) r.clock(true, false);
            r.idle(6 * fr);
            WANT(r.flashes == 1 || r.flashes == 2, "neither one flash nor two");
            WANT(r.on == r.flashes * r.half(), "a flash is not half a frame long");
            WANT(r.longest == r.half(), "the light was on for longer than half a frame at a time");
            (r.flashes == 1 ? one : two)++;
            if (!rules(r, why)) return false;
        }
        WANT(one > 0 && two > 0, "the sweep did not meet both cases");
        return true;
    });

    // ---- 3. a long transfer blinks: half a frame on, half a frame dark, never steady
    test("a long transfer blinks: on for half of the time, never longer than half a frame at a time", [](std::string &why) {
        for (int every : {1, 12, 0}) {
            Rig r(4, every);
            r.idle(100);
            long on0 = r.on, k0 = r.k, f0 = r.flashes;
            // (with gaps of a few clocks, as between two sectors)
            for (long i = 0; i < 200 * (2L << 4) * (every ? every : 4); i++) r.clock((i % 97) < 90, false);
            long on = r.on - on0, n = r.k - k0, fl = r.flashes - f0;
            WANT(fl >= 120, "too few flashes");
            WANT(on * 100 > n * 45 && on * 100 < n * 55, "not on for about half of the time");
            if (every) WANT(r.longest == r.half(), "on for another time than half a frame");
            r.idle(10 * r.frame() * (every ? 1 : 8));
            WANT(!r.led_q, "not dark after the transfer");
            if (!rules(r, why)) return false;
        }
        return true;
    });

    // ---- 4. a halt or a slip: steady, with and without activity, and from the very clock
    test("a fault is steady red: alone, during a transfer, beginning in a flash and in the dark half", [](std::string &why) {
        for (int every : {1, 12, 0}) {
            Rig r(4, every);
            long fr = (2L << 4) * (every ? every : 4);
            r.idle(3 * fr);
            for (long i = 0; i < 6 * fr; i++) { r.clock(false, true); WANT(r.led_q, "dark under a fault without activity"); }
            r.idle(5 * fr);
            for (long i = 0; i < 4 * fr; i++) r.clock(true, false);
            for (long i = 0; i < 9 * fr + 5; i++) { r.clock((i & 7) != 0, true); WANT(r.led_q, "dark under a fault during a transfer"); }
            for (long i = 0; i < 4 * fr; i++) r.clock(true, false);       // the transfer goes on: it blinks again
            r.idle(6 * fr);
            WANT(!r.led_q, "not dark at the end");
            if (!rules(r, why)) return false;
        }
        // a fault of every length that begins at every clock of a blinking frame
        const int every = 3; long fr = (2L << 4) * every;
        for (long at = 0; at < fr; at += 1) for (long len : {1L, 5L, fr / 2, fr + 1}) {
            Rig r(4, every);
            for (long i = 0; i < 4 * fr + at; i++) r.clock(true, false);
            for (long i = 0; i < len; i++) { r.clock(true, true); WANT(r.led_q, "dark under a fault"); }
            for (long i = 0; i < 3 * fr; i++) r.clock(true, false);
            r.idle(5 * fr);
            if (!rules(r, why)) return false;
        }
        return true;
    });
    test("a fault that stays (a halt, a slip) is steady for as long as one looks, and a flash never shows in it", [](std::string &why) {
        Rig r(4, 12);
        r.idle(1000);
        for (long i = 0; i < 300 * r.frame(); i++) { r.clock((rnd() & 255) < 200, true); WANT(r.led_q, "dark under a fault"); }
        return rules(r, why);
    });

    // ---- 5. random: activity in bursts of every length, faults now and then, the divider regular and not
    test("random activity and faults, the divider counting every clock, every 12th and at random", [](std::string &why) {
        for (int every : {1, 12, 0, 2, 5}) for (int bit : {2, 4, 6}) {
            Rig r(bit, every, rnd());
            long n = 400000; bool act = false, flt = false;
            for (long i = 0; i < n; i++) {
                uint32_t x = rnd();
                if (act) { if ((x & 31) == 0) act = false; } else if ((x & 1023) < 3) act = true;
                uint32_t y = rnd();
                if (flt) { if ((y & 127) == 0) flt = false; } else if ((y & 16383) == 0) flt = true;
                r.clock(act || (rnd() & 2047) == 0, flt);
            }
            WANT(r.chk.n_flash > 50 && r.chk.n_whole > 20 && r.chk.n_flt > 0 && r.chk.n_served > 100, "the run did not meet enough cases");
            if (!rules(r, why)) return false;
        }
        return true;
    });

    // ---- 6. the divider stands (7M is gone or the grid is not locked yet), then counts again
    test("the divider stands and counts again: nothing is lost, no flash is cut short", [](std::string &why) {
        for (long at = 0; at < 384; at += 5) {
            Rig r(4, 12);
            r.idle(3 * 384 + at);
            for (int i = 0; i < 20; i++) r.clock(true, false);
            for (long i = 0; i < 3000; i++) r.clock(i < 10, false, true);         // the divider stands
            r.idle(6 * 384);
            WANT(r.flashes >= 1 && r.flashes <= 3 && !r.led_q, "no flash, or not dark at the end");
            if (!rules(r, why)) return false;
        }
        return true;
    });

    // ---- 7. the real numbers: bit 19, one count in 12 clocks (a frame is 12,582,912 clocks, 147.8 ms)
    test("the design's own frame (bit 19, a count every 12 clocks): idle, a sector, a transfer of a second, a halt", [](std::string &why) {
        Rig r(19, 12, 0x12345);
        const long H = 6291456;                      // 2^19 * 12 clocks: 73.9 ms at 85.13 MHz
        WANT(r.half() == H, "the bench's own arithmetic");
        r.idle(2 * r.frame());
        WANT(r.on == 0, "not dark at idle");
        for (int i = 0; i < 17000; i++) r.clock(true, false);               // one sector: about 0.2 ms
        r.idle(3 * r.frame());
        WANT(r.flashes == 1 || r.flashes == 2, "one sector did not give one flash (or two)");
        WANT(r.on == r.flashes * H && r.longest == H, "the flash is not 6,291,456 clocks long");
        long f0 = r.flashes;
        for (long i = 0; i < 85130000; i++) r.clock((i % 20000) < 17500, false);      // a second of sectors
        r.idle(3 * r.frame());
        long fl = r.flashes - f0;
        WANT(fl >= 6 && fl <= 8, "a second of transfer is not 6 to 8 flashes");
        WANT(r.longest == H && !r.led_q, "on for longer than 73.9 ms at a time, or not dark afterwards");
        for (long i = 0; i < 2 * r.frame(); i++) { r.clock((i % 20000) < 17500, true); if (!r.led_q) { why = "dark under a halt"; return false; } }
        return rules(r, why);
    });

    fprintf(stderr, "%d of %d tests pass%s\n", n_test - n_fail, n_test, g_fault ? " (with a deliberate fault)" : "");
    return n_fail ? 1 : 0;
}
