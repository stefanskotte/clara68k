// tb_green.cpp: the green LED alone (b64_green, at the end of rtl/adapter/b64_top.v; docs/ADAPTER_SPEC.md 15.3).
// Session D2.  The bench makes the divider; led_check.h's GreenCheck holds the rule (lit exactly while the
// divider's bit is set in its first four periods, dark in every clock after), and each test adds what it
// expects besides.
//   tb_green [fault=N] [-q]      status 0: every test passed
// fault=N sets the module's fault input in every test (run.sh: each of the three must then fail).
#include "Vb64_green.h"
#include "verilated.h"
#include "led_check.h"
#include <cstdlib>
#include <cstring>

static int g_fault = 0;
static uint64_t g_rng = 7;
static uint32_t rnd() { g_rng ^= g_rng << 13; g_rng ^= g_rng >> 7; g_rng ^= g_rng << 17; return (uint32_t)(g_rng >> 16); }

// One run: bit `bit` of a divider that counts once in `every` clocks (0: at random), not at all in the clocks
// from stall0 to stall1.  Returns the checker.
static GreenCheck run(int bit, int every, long clocks, long stall0 = -1, long stall1 = -1)
{
    Vb64_green *top = new Vb64_green;
    GreenCheck chk(bit);
    uint32_t div = 0; bool tick_q = false;
    top->clk = 0; top->fault = g_fault;
    for (long k = 0; k < clocks; k++) {
        bool tick = (k >= stall0 && k < stall1) ? false : every == 0 ? (!tick_q && (rnd() & 3) == 0) : (k % every) == 0;
        top->ph = (div >> bit) & 1; top->eval();
        chk.step(top->led, tick);
        top->clk = 1; top->eval(); top->clk = 0;
        if (tick) div++;
        tick_q = tick;
    }
    delete top;
    return chk;
}
static int n_test = 0, n_fail = 0;
static void test(const char *name, const GreenCheck &c, bool more)
{
    bool ok = c.ok() && more;
    n_test++; if (!ok) n_fail++;
    fprintf(stderr, "%s  %s: ", ok ? "pass" : "FAIL", name); c.summary(stderr);
}
int main(int argc, char **argv)
{
    for (int i = 1; i < argc; i++) if (!strncmp(argv[i], "fault=", 6)) g_fault = atoi(argv[i] + 6);
    { GreenCheck c = run(5, 12, 12L * 64 * 30);
      test("a divider that counts every 12 clocks, 30 periods: four flashes of half a period, then dark", c, c.n_flash == 4 && c.n_on == 4L * 32 * 12 && c.done()); }
    { GreenCheck c = run(4, 1, 32L * 50);
      test("a divider that counts in every clock, 50 periods", c, c.n_flash == 4 && c.n_on == 4L * 16 && c.done()); }
    { GreenCheck c = run(6, 0, 400000);
      test("a divider that counts at random", c, c.n_flash == 4 && c.done()); }
    { GreenCheck c = run(5, 12, 12L * 64 * 2 + 100);
      test("two periods and a bit: two flashes so far, not over", c, c.n_flash == 2 && !c.done()); }
    { GreenCheck c = run(5, 12, 12L * 64 * 40, 12L * 64 * 2 + 12 * 40, 12L * 64 * 12);
      test("the divider stands still in the third flash (no 7M) for ten periods: the flash lasts, then the rest", c, c.n_flash == 4 && c.done() && c.n_on > 4L * 32 * 12); }
    { GreenCheck c = run(5, 12, 12L * 64 * 40, 12L * 64 * 5, 12L * 64 * 30);
      test("the divider stands still after the four flashes and goes on: dark", c, c.n_flash == 4 && c.done()); }
    { GreenCheck c = run(3, 3, 3L * 16 * 600);
      test("600 periods: the count of periods does not come round", c, c.n_flash == 4 && c.done()); }
    fprintf(stderr, "%s: the green light, %d tests, %d failed%s\n", n_fail ? "FAIL" : "PASS", n_test, n_fail, g_fault ? " (with a deliberate fault)" : "");
    return n_fail ? 1 : 0;
}
