// Random test of the caches (tb/adapter/cache_rt.v): the two ports of
// b64_ports.v are driven as the core drives them (docs/INTERFACE.md), at
// random, and every answer is compared with a plain model of the memory.
// Written from scratch for this project.
//
//   tb_cache_rt [key=value ...]
//     n=N          system clocks to run after the power-up        (default 20,000,000)
//     seed=N       random numbers                                 (default 1)
//     fault=N      break a rule of the adapter (tb/adapter/README.md lists the bits)
//     expect=fail  the run must end with errors
//     mix=1        like a program: long straight runs of fetches, few places, few control events
//     quiet=1      no control events (clears, modes, map changes, resets)
//     watch=A      print the writes near this SDRAM byte address
//     v=1          print the first accesses;  from=K to=K  print every clock in this span
//
// The model.  `ref` holds the SDRAM's bytes by the SDRAM's own byte address.
// A write at the data port changes it in the clock in which the request first
// appears.  Rules checked:
//  - data port: a read's data (the bytes of its size) equals the model at the
//    request; no acknowledge in a request's first clock or without a request;
//  - instruction port: an acknowledge counts when the address was the same in
//    the clock before (the core ignores the others).  Its data must be a value
//    the long word had between the clock in which the address first appeared
//    and the acknowledge: a fetch asked for after a write's request sees the
//    write, a fetch asked for earlier may see the old word;
//  - addresses on the Amiga bus read the stand-in's number, addresses nowhere
//    read zero;
//  - cache_clr: after it the instruction cache gives no hit before it has read
//    from the SDRAM; cache_clre: the same for hits in the line with that index
//    (the cache's events, b64_ports.v `ev`, tell hits and reads);
//  - strict mode with the cache off: no hit; strict mode with the cache off or
//    frozen: no line fill starts;
//  - every request is answered within 6,000 clocks;
//  - at the end the SDRAM model's contents equal `ref`, and the SDRAM model
//    has seen no rule broken.
// Control events at random: cache_clr, cache_clre, the mode (strict, enable,
// freeze), the map (the image of $F80000 in and out of the SDRAM, with both
// ports idle), resets (with the data port idle).
#include "Vcache_rt.h"
#include "Vcache_rt___024root.h"
#include "verilated.h"
#include "sdram_model.h"
#include <deque>
#include <map>
#include <string>
#include <vector>

static uint64_t rs = 88172645463325252ull;
static uint32_t rnd() { rs ^= rs << 13; rs ^= rs >> 7; rs ^= rs << 17; return (uint32_t)(rs >> 16); }
static uint32_t rn(uint32_t n) { return rnd() % n; }
static bool pr(uint32_t one_in) { return rn(one_in) == 0; }

static std::vector<uint8_t> ref;
static const uint32_t SDM = (1u << 25) - 1;
enum Kind { K_SD, K_BUS, K_NONE };
static bool mapon = true;
static Kind where(uint32_t a, bool we, uint32_t &sd) {
    (void)we;
    if ((a >> 24) == 0x08) { sd = 0x1000000u | (a & 0xFFFFFF); return K_SD; }
    if ((a >> 24) != 0) return K_NONE;
    uint32_t mb = a >> 20;
    if (mb >= 2 && mb <= 9) { sd = a - 0x200000; return K_SD; }
    if (a >= 0xF80000 && mapon) { sd = 0x800000u | (a & 0x7FFFF); return K_SD; }
    return K_BUS;
}
static uint32_t ref32(uint32_t sd) { sd &= ~3u; return (uint32_t)ref[sd] << 24 | (uint32_t)ref[sd + 1] << 16 | (uint32_t)ref[sd + 2] << 8 | ref[sd + 3]; }

static const uint32_t hot[] = { 0x00200000, 0x00204000, 0x00600040, 0x08000000, 0x08004000, 0x08FFC000, 0x00F80000,
                                0x00F84000, 0x009FFFE0, 0x08FFFFE0, 0x00FFFFE0, 0x00208000 };
static int mix = 0;
static uint32_t rand_addr(uint32_t near) {
    uint32_t r = rn(100);
    if (mix == 1) {                                                           // like a program: few places, few conflicts
        if (r < 50) return near + rn(96) - 24;
        if (r < 98) return hot[rn(4) * 3] + rn(0x200);
        return rn(0x200000);
    }
    if (r < 40) return near + rn(96) - 24;
    if (r < 85) return hot[rn(sizeof hot / sizeof hot[0])] + (pr(8) ? rn(0x4000) : rn(0x60));
    if (r < 90) return hot[8 + rn(3)] + 0x10 + rn(0x10);                     // the last bytes of a region
    if (r < 96) return rn(0x200000);                                         // Chip RAM
    if (r < 98) return 0x00BFE001 + rn(0x100);                               // elsewhere on the Amiga bus
    return 0x09000000 + rn(0x1000);                                          // nowhere
}

int main(int argc, char **argv) {
    Verilated::commandArgs(argc, argv);
    std::map<std::string, std::string> kv;
    for (int i = 1; i < argc; i++) { std::string s = argv[i]; size_t e = s.find('='); if (e != std::string::npos) kv[s.substr(0, e)] = s.substr(e + 1); }
    auto num = [&](const char *k, double d) { return kv.count(k) ? atof(kv[k].c_str()) : d; };
    long n_run = (long)num("n", 20e6);
    uint32_t seed = (uint32_t)num("seed", 1);
    bool quiet = num("quiet", 0) != 0, verbose = num("v", 0) != 0;
    long tr_from = (long)num("from", -1), tr_to = (long)num("to", -1);
    long watch = (long)num("watch", -1);
    mix = (int)num("mix", 0);
    const uint32_t rare = mix == 1 ? 10 : 1;
    bool expect_fail = kv.count("expect") && kv["expect"] == "fail";
    rs ^= (uint64_t)seed * 0x9E3779B97F4A7C15ull; for (int i = 0; i < 8; i++) rnd();

    SdramModel sd; sd.init(seed);
    ref.resize(1u << 25);
    for (uint32_t i = 0; i < (1u << 24); i++) { ref[2 * i] = sd.mem[i] >> 8; ref[2 * i + 1] = sd.mem[i] & 0xFF; }
    const double P = 11.75;
    std::deque<std::pair<double, SdPins>> sd_edges;
    auto sd_dq = [&](double t) {
        while (!sd_edges.empty() && sd_edges.front().first <= t) { sd.edge(sd_edges.front().first, sd_edges.front().second); sd_edges.pop_front(); }
        return sd.dq(t);
    };

    Vcache_rt *top = new Vcache_rt;
    top->clk = 0; top->rst = 1; top->i_req = 0; top->d_req = 0; top->mapon = 1; top->fault = (uint32_t)num("fault", 0);
    top->eval();

    int errors = 0;
    long k = 0;
    auto err = [&](const char *fmt, auto... a) {
        if (++errors <= 12) { fprintf(stderr, "CHECK [clock %ld]: ", k); fprintf(stderr, fmt, a...); fprintf(stderr, "\n"); }
    };
#pragma GCC diagnostic ignored "-Wformat-security"

    // the next clock's inputs
    struct In { bool rst = true, i_req = false, d_req = false, d_we = false, clr = false, clre = false, map_chg = false;
                bool strict = false, en = false, frz = false;
                uint32_t i_addr = 0x08000000, d_addr = 0, d_size = 0, d_wdata = 0, caar = 0; } x;
    const long PWR = 17400;
    // instruction port
    long i_first = 0; Kind i_kind = K_NONE; uint32_t i_sd = 0; std::vector<uint32_t> acc;
    int i_off = 0;                       // clocks without a request still to come
    // data port
    long d_first = 0; Kind d_kind = K_NONE; uint32_t d_exp = 0, d_mask = 0; int d_gap = 3;
    uint32_t last_w = 0x08000000;
    // control
    long clr_at = -1, clre_at = -1, mode_at = 0, rst_left = 0;
    uint32_t clre_idx = 0;
    bool want_map = false, want_rst = false, draining = false;
    // statistics
    long n_if = 0, n_ibus = 0, n_i2 = 0, n_i5 = 0, n_islow = 0, n_iold = 0, n_dr = 0, n_dw = 0, n_dr3 = 0, n_dr5 = 0, n_dw2 = 0,
         n_dbus = 0, n_clr = 0, n_clre = 0, n_mode = 0, n_map = 0, n_rst = 0, n_ign = 0, evc[10] = {0}, d_lat_sum = 0, i_lat_sum = 0;

    const long end_k = PWR + n_run;
    int calm = 0;                        // (at the end) clocks with nothing left to do
    for (; k < end_k + 6000 && calm < 60; k++) {
        double te = k * P;
        top->dq_i = sd_dq(te);
        top->clk = 1; top->eval();
        // this clock's inputs
        top->rst = x.rst; top->i_req = x.i_req; top->i_addr = x.i_addr >> 2;
        top->d_req = x.d_req; top->d_we = x.d_we; top->d_addr = x.d_addr; top->d_size = x.d_size; top->d_wdata = x.d_wdata;
        top->cache_clr = x.clr; top->cache_clre = x.clre; top->cache_caar = x.caar; top->map_chg = x.map_chg;
        top->strict = x.strict; top->cache_en = x.en; top->cache_frz = x.frz; top->mapon = mapon;
        top->eval();
        {
            SdPins q;
            q.a = top->sdram_a; q.ba = top->sdram_ba; q.cs_n = top->sdram_cs_n; q.ras_n = top->sdram_ras_n; q.cas_n = top->sdram_cas_n;
            q.we_n = top->sdram_we_n; q.cke = top->sdram_cke; q.dqm = top->sdram_dqm; q.dq = top->dq_o; q.dq_en = top->dq_oe ? 0xFFFF : 0;
            sd_edges.push_back({te + P / 2, q});
        }
        const In c = x;                  // the inputs of this clock
        if (k >= tr_from && k < tr_to) {
            auto *r = top->rootp;
            fprintf(stderr, "%8ld I %d %08X a%d %08X ist%-2d | D %d %c%u %08X %08X a%d %08X st%-2d | ev %03X wb%d s%d%d%d rd%d b%d i%u%s%s%s%s\n", k,
                    c.i_req, c.i_addr, top->i_ack, top->i_rdata, r->cache_rt__DOT__u_ports__DOT__u_ic__DOT__ist,
                    c.d_req, c.d_we ? 'W' : 'R', c.d_size, c.d_addr, c.d_wdata, top->d_ack, top->d_rdata, r->cache_rt__DOT__u_ports__DOT__u_dc__DOT__st,
                    top->ev, r->cache_rt__DOT__wb_push, r->cache_rt__DOT__u_ports__DOT__s1_v, r->cache_rt__DOT__u_ports__DOT__s2_v,
                    r->cache_rt__DOT__u_ports__DOT__s3_v, r->cache_rt__DOT__sd_rd_req, r->cache_rt__DOT__sd_rd_beat, r->cache_rt__DOT__sd_rd_idx,
                    c.rst ? " rst" : "", c.clr ? " clr" : "", c.clre ? " clre" : "", c.map_chg ? " map" : "");
        }
        x.clr = x.clre = x.map_chg = false;
        for (int e = 0; e < 10; e++) if (top->ev & (1u << e)) evc[e]++;

        if (k == PWR - 1 && !top->ready) err("the SDRAM controller is not ready after its power-up time");
        if (k < PWR) { x.rst = k + 1 < PWR - 1; goto half; }

        // ------------------------------------------------ checks of this clock's answers
        if (top->i_berr) err("i_berr");
        if (top->d_berr) err("d_berr");
        if (top->i_ack) {
            if (c.i_req && k > i_first) {
                long lat = k - i_first + 1;
                uint32_t got = top->i_rdata;
                n_if++; i_lat_sum += lat;
                if (i_kind == K_SD) {
                    bool ok = false, old = false;
                    for (size_t j = 0; j < acc.size(); j++) if (acc[j] == got) { ok = true; old = j + 1 < acc.size() && acc.back() != got; }
                    if (!ok) err("fetch at $%08X gives $%08X, the model has $%08X (asked for %ld clocks ago)", c.i_addr, got, acc.back(), lat - 1);
                    if (old) n_iold++;
                    if (lat == 2) n_i2++; else if (lat == 5) n_i5++; else n_islow++;
                } else {
                    n_ibus++;
                    uint32_t want = i_kind == K_BUS ? (0xA5000000u | (c.i_addr & 0xFFFFFC)) : 0;
                    if (got != want) err("fetch at $%08X (not in the SDRAM) gives $%08X, expected $%08X", c.i_addr, got, want);
                }
                if (verbose && n_if < 60) fprintf(stderr, "%8ld I %08X %08X  %ld clocks\n", k, c.i_addr, got, lat);
            } else n_ign++;
        }
        if (c.i_req && k - i_first > 6000) { err("fetch at $%08X not answered in 6,000 clocks", c.i_addr); break; }
        if (top->d_ack) {
            if (!c.d_req) err("d_ack without a request");
            else if (k == d_first) err("d_ack in the first clock of a request");
            else {
                long lat = k - d_first + 1;
                if (!c.d_we) {
                    uint32_t got = top->d_rdata;
                    n_dr++; d_lat_sum += lat;
                    if (d_kind == K_SD) { if (lat == 3) n_dr3++; else if (lat == 5) n_dr5++; } else n_dbus++;
                    if ((got ^ d_exp) & d_mask)
                        err("read of size %u at $%08X gives $%08X, the model has $%08X", c.d_size, c.d_addr, got & d_mask, d_exp & d_mask);
                } else { n_dw++; if (lat == 2) n_dw2++; }
                if (verbose && n_dr + n_dw < 60) fprintf(stderr, "%8ld D %c%u %08X %08X  %ld clocks\n", k, c.d_we ? 'W' : 'R', c.d_size, c.d_addr, c.d_we ? c.d_wdata : top->d_rdata, lat);
            }
        }
        if (c.d_req && k - d_first > 6000) { err("data access at $%08X not answered in 6,000 clocks", c.d_addr); break; }
        if ((top->ev & 4) && c.strict && (!c.en || c.frz) && k > mode_at + 100)
            err("a line fill starts with the cache off or frozen in strict mode");
        if ((top->ev & 3) && c.strict && !c.en) err("a hit with the cache switched off in strict mode (fetch at $%08X)", c.i_addr);
        // after a clear, the first thing the cache does for the cleared line(s) cannot be a hit
        if (clr_at >= 0 && k > clr_at) {
            if (top->ev & 3) { err("fetch at $%08X is a hit after cache_clr", c.i_addr); clr_at = -1; }
            else if (top->ev & 12) clr_at = -1;
        }
        if (clre_at >= 0 && k > clre_at) {
            if ((top->ev & 3) && ((c.i_addr >> 4) & 1023) == clre_idx) { err("fetch at $%08X is a hit after cache_clre of its line", c.i_addr); clre_at = -1; }
            else if (top->ev & 12) clre_at = -1;
        }

        // ------------------------------------------------ the next clock
        draining = k >= end_k;
        calm = (draining && !c.d_req && !c.rst && top->wb_idle) ? calm + 1 : 0;
        {
            bool d_done = c.d_req && top->d_ack && k > d_first;
            bool d_idle_next = !c.d_req || d_done;
            bool i_done = c.i_req && top->i_ack && k > i_first;

            // control events
            if (!quiet && !draining && !c.rst) {
                if (pr(20000 * rare)) { x.clr = true; clr_at = k + 1; n_clr++; }
                if (pr(2500 * rare)) {
                    x.clre = true; x.caar = pr(4) ? rand_addr(c.i_addr) : c.i_addr + rn(3) * 16 + rn(16);
                    clre_at = k + 1; clre_idx = (x.caar >> 4) & 1023;
                    n_clre++;
                }
                if (pr(30000 * rare)) { x.strict = pr(2); x.en = pr(2); x.frz = pr(3); mode_at = k + 1; n_mode++; }
                if (pr(60000 * rare)) want_map = true;
                if (pr(150000 * rare)) want_rst = true;
            }
            bool hold = want_map || want_rst || draining || c.rst;

            // a reset: the data port is idle; the instruction port just stops
            if (c.rst) {
                x.i_req = false; x.d_req = false;
                if (--rst_left <= 0) { x.rst = false; i_off = 1 + rn(4); d_gap = 1 + rn(4); }
                else if (pr(8)) { mapon = !mapon; x.map_chg = true; }      // (the map takes effect with the next clock's inputs)
                goto half;
            }
            if (want_rst && !c.d_req) {
                want_rst = false; x.rst = true; rst_left = 1 + rn(pr(3) ? 1200 : 30); x.i_req = false; x.d_req = false; n_rst++;
                clr_at = -1; clre_at = -1;
                goto half;
            }
            // a change of the map: both ports idle in the clock before
            if (want_map && !c.d_req && !c.i_req) {
                want_map = false; mapon = !mapon; x.map_chg = true; n_map++; hold = draining;
                i_off = rn(2); d_gap = 1 + rn(2);
            }

            // instruction port
            bool start_i = false;
            if (c.i_req) {
                if (i_done) {
                    uint32_t r = rn(100);
                    if (hold) x.i_req = false;
                    else if (r < 82 || (mix == 1 && r < 91)) { x.i_addr = c.i_addr + 4; start_i = true; }
                    else if (r < 92) { x.i_addr = (r < 86 ? last_w : rand_addr(c.i_addr)) & ~3u; start_i = true; }
                    else if (r < 96) { x.i_req = false; i_off = 1 + rn(pr(4) ? 40 : 4); }
                    else start_i = true;                                   // the same address once more
                } else if (hold && (want_map || draining)) x.i_req = false;
                else if (pr(40 * rare)) { x.i_addr = (pr(3) ? last_w : rand_addr(c.i_addr)) & ~3u; start_i = true; }   // the flow changes
                else if (pr(300)) { x.i_req = false; i_off = 1 + rn(6); }
            } else if (!hold) {
                if (i_off > 0) i_off--;
                if (i_off == 0) { x.i_req = true; if (pr(2)) x.i_addr = rand_addr(c.i_addr) & ~3u; start_i = true; }
            }
            if (start_i) {
                x.i_req = true; i_first = k + 1;
                i_kind = where(x.i_addr, false, i_sd);
                acc.clear(); if (i_kind == K_SD) acc.push_back(ref32(i_sd));
            }

            // data port
            if (d_idle_next) {
                x.d_req = false;
                if (d_done) d_gap = pr(4) ? 1 + rn(pr(10) ? 60 : 5) : 1;
                else if (!hold && --d_gap <= 0) {
                    uint32_t r = rn(100);
                    x.d_req = true; d_first = k + 1;
                    x.d_addr = r < 30 ? x.i_addr + rn(64) - 12 : r < 50 ? last_w + rn(12) - 4 : rand_addr(last_w);
                    x.d_size = rn(100) < 55 ? 2 : rn(100) < 50 ? 1 : rn(100) < 80 ? 0 : 3;
                    x.d_we = rn(100) < 40;
                    x.d_wdata = rnd() ^ (rnd() << 16);
                    int nb = x.d_size == 0 ? 1 : x.d_size == 1 ? 2 : x.d_size == 2 ? 4 : 3;
                    d_mask = nb == 4 ? 0xFFFFFFFFu : (1u << (8 * nb)) - 1;
                    uint32_t s2 = 0;
                    d_kind = where(x.d_addr, x.d_we, s2);
                    if (d_kind == K_SD) {
                        if (x.d_we) {
                            bool touch = false;
                            for (int b = 0; b < nb; b++) {
                                uint32_t a = (s2 + b) & SDM;
                                ref[a] = (uint8_t)(x.d_wdata >> (8 * (nb - 1 - b)));
                                if (x.i_req && i_kind == K_SD && (a & ~3u) == (i_sd & ~3u)) touch = true;
                            }
                            if (touch) acc.push_back(ref32(i_sd));
                            last_w = x.d_addr;
                            if (watch >= 0 && ((s2 ^ (uint32_t)watch) & ~15u & SDM) < 32) fprintf(stderr, "%8ld write size %u at $%08X (SDRAM $%07X) $%08X\n", k + 1, x.d_size, x.d_addr, s2, x.d_wdata);
                        } else {
                            d_exp = 0;
                            for (int b = 0; b < nb; b++) d_exp = d_exp << 8 | ref[(s2 + b) & SDM];
                        }
                    } else if (d_kind == K_BUS) { d_exp = 0xA5000000u | (x.d_addr & 0xFFFFFF); d_mask = 0xFFFFFFFFu; }
                    else { d_exp = 0; d_mask = 0xFFFFFFFFu; }
                }
            }
        }
    half:
        top->dq_i = sd_dq(te + P / 2);
        top->clk = 0; top->eval();
        if (errors > 50) break;
    }
    // the SDRAM's contents
    if (!top->wb_idle) err("the write buffer is not empty at the end");
    sd_dq(k * P + 1e9);
    {
        long diff = 0; uint32_t first = 0;
        for (uint32_t i = 0; i < (1u << 24); i++)
            if (sd.mem[i] != (uint16_t)(ref[2 * i] << 8 | ref[2 * i + 1])) {
                if (!diff) first = 2 * i;
                if (++diff <= 4) fprintf(stderr, "  SDRAM address $%07X: the SDRAM has $%04X, the model $%04X\n", 2 * i, sd.mem[i], ref[2 * i] << 8 | ref[2 * i + 1]);
            }
        if (diff) err("the SDRAM differs from the model in %ld words (the first at SDRAM address $%07X)", diff, first);
    }
    sd.finish(k * P);
    sd.summary(stderr);
    errors += sd.errors;
    fprintf(stderr, "random test, seed %u, %ld clocks: %ld fetches (%ld from the SDRAM in 2 clocks, %ld in 5, %ld longer; %ld elsewhere; "
            "%ld saw the word from before a write; mean %.2f clocks), %ld acknowledges the core ignores\n",
            seed, n_run, n_if, n_i2, n_i5, n_islow, n_ibus, n_iold, n_if ? (double)i_lat_sum / n_if : 0, n_ign);
    fprintf(stderr, "  %ld data reads (%ld from the SDRAM in 3 clocks, %ld in 5; %ld elsewhere; mean %.2f), %ld writes (%ld in 2 clocks)\n",
            n_dr, n_dr3, n_dr5, n_dbus, n_dr ? (double)d_lat_sum / n_dr : 0, n_dw, n_dw2);
    fprintf(stderr, "  instruction cache: %ld fast hits, %ld ordinary, %ld fills, %ld single reads, %ld lines dropped by writes, %ld fills thrown away\n",
            evc[0], evc[1], evc[2], evc[3], evc[4], evc[5]);
    fprintf(stderr, "  data cache: %ld fast hits, %ld ordinary, %ld fills, %ld updates by writes\n", evc[6], evc[7], evc[8], evc[9]);
    fprintf(stderr, "  events: %ld cache_clr, %ld cache_clre, %ld mode changes, %ld map changes, %ld resets; errors %d\n",
            n_clr, n_clre, n_mode, n_map, n_rst, errors);
    delete top;
    if (expect_fail) {
        if (errors) { fprintf(stderr, "ok: the run fails, as it must\n"); return 0; }
        fprintf(stderr, "FAIL: nothing went wrong in a run that must fail\n"); return 1;
    }
    return errors ? 1 : 0;
}
