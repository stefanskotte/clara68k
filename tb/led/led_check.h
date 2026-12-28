// led_check.h: the rules of the disk light (docs/ADAPTER_SPEC.md section 15.2), checked on what is seen from
// outside: the request line, the two faults together, the LED's pin, and the clocks in which the green LED's
// divider counts.  Used by the light's own bench (tb_led.cpp) and by the adapter's bench in a build with the
// IDE board (tb/adapter/tb_adapter.cpp), so the must-fail runs of the first show what the second can see.
//
// Time is counted in counts of the divider ("ticks"); H is half a frame.  step() is called once for every
// system clock, with the values of that clock.  The four rules:
//   1  while there is a fault the light is on;
//   2  otherwise a time in which it is on lasts exactly H ticks, and never more (a time that began under a
//      fault, or ends in one, is only held to "never more");
//   3  a flash begins only if there was activity in the 2 H ticks before it;
//   4  after every clock with activity the light is on at some clock H to 2 H ticks later.
// The divider must not count in two clocks one after the other, unless it counts in every clock (the rules are
// exact to the clock in both cases; in the design it counts once in a period of 7M).
#pragma once
#include <cstdio>
#include <deque>

struct LedCheck {
    long H;
    long T = 0;                  // ticks in the clocks before this one
    long k = 0;                  // clocks
    bool led_q = false, flt_q = false, in_run = false, clean = false, over = false;
    long run_T = 0, last_act = -1;
    std::deque<long> pend;       // the tick counts of the clocks with activity that have not had their light yet
    long n_flash = 0, n_whole = 0, n_act = 0, n_on = 0, n_flt = 0, n_bad = 0, n_served = 0;
    long bad_rule[5] = {0, 0, 0, 0, 0};
    bool verbose = true;
    explicit LedCheck(long h) : H(h) {}

    void err(int rule, const char *what) {
        if (verbose && n_bad < 5) fprintf(stderr, "disk light, rule %d broken at clock %ld (tick %ld): %s\n", rule, k, T, what);
        n_bad++; bad_rule[rule]++;
    }
    void step(bool act, bool flt, bool led, bool tick) {
        if (flt && !led) err(1, "a fault and the light is dark");
        if (flt) n_flt++;
        if (led) n_on++;
        bool on = led && !flt;
        if (on) {
            if (!in_run) {
                in_run = true; run_T = T; clean = !led_q; over = false;
                if (clean) {
                    n_flash++;
                    if (last_act < 0 || T - last_act > 2 * H) err(3, "a flash begins and there was no activity before it");
                }
            } else if (T - run_T > H && !over) { over = true; err(2, "the light is on for longer than half a frame"); }
        } else if (in_run) {
            in_run = false;
            if (clean && !flt) {
                if (T - run_T != H) err(2, "a flash is not half a frame long"); else n_whole++;
            }
        }
        // rule 4: the clocks with activity, oldest first
        while (!pend.empty() && T - pend.front() > 2 * H) { pend.pop_front(); err(4, "activity and no light after it"); }
        if (led) while (!pend.empty() && T - pend.front() >= H) { pend.pop_front(); n_served++; }
        if (act) {
            n_act++; last_act = T;
            if (pend.empty() || pend.back() != T) pend.push_back(T);
        }
        led_q = led; flt_q = flt; k++;
        if (tick) T++;
    }
    bool ok() const { return n_bad == 0; }
    void summary(FILE *f) const {
        fprintf(f, "disk light: %ld clocks with activity, %ld flashes (%ld whole ones, each %ld counts of the divider), on in %ld clocks of %ld, "
                   "a fault in %ld; rules broken %ld times (1: %ld, 2: %ld, 3: %ld, 4: %ld)\n",
                n_act, n_flash, n_whole, H, n_on, k, n_flt, n_bad, bad_rule[1], bad_rule[2], bad_rule[3], bad_rule[4]);
    }
};

// The green LED (docs/ADAPTER_SPEC.md section 15.3): lit exactly while bit B of the divider is set in the
// divider's first four periods of that bit, and dark in every clock after them.  step() once for every system
// clock, with the pin and whether the divider counts in that clock.
struct GreenCheck {
    int B;
    long T = 0, k = 0, n_bad = 0, n_on = 0, n_flash = 0, last_on = -1;
    bool q = false;
    explicit GreenCheck(int b) : B(b) {}
    void step(bool led, bool tick) {
        bool want = ((T >> B) & 1) && (T >> (B + 1)) < 4;
        if (led != want) {
            if (n_bad < 5) fprintf(stderr, "green light wrong at clock %ld (count %ld of the divider): %s\n", k, T,
                                   led ? ((T >> (B + 1)) >= 4 ? "lit after its four flashes" : "lit in a dark half") : "dark where a flash belongs");
            n_bad++;
        }
        if (led) { n_on++; last_on = k; if (!q) n_flash++; }
        q = led; k++;
        if (tick) T++;
    }
    bool ok() const { return n_bad == 0; }
    bool done() const { return (T >> (B + 1)) >= 4; }
    void summary(FILE *f) const {
        fprintf(f, "green light: %ld flashes, lit in %ld clocks of %ld, the last at clock %ld; %s; wrong in %ld clocks\n",
                n_flash, n_on, k, last_on, done() ? "its four periods are over" : "its four periods are not over", n_bad);
    }
};

