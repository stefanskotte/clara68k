// Random test of the caches (tb/adapter/cache_rt.v): the two ports of
// b64_ports.v are driven as the core drives them (docs/INTERFACE.md), at
// random, and every answer is compared with a plain model of the memory.
// Written from scratch for this project.
//
//   tb_cache_rt [key=value ...]
//     n=N          system clocks to run after the power-up        (default 20,000,000)
//     seed=N       random numbers                                 (default 1)
//     fault=N      break a rule of the adapter (tb/adapter/README.md lists the bits)
//     faultc=N     break a rule of the cache switch (the same list)
//     sw=0         the levels and the strict bit change, but CACR is never "written" and no RESET instruction
//                  comes: the case of a Kickstart that does not know CACR.  Both caches must stay on throughout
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
//  - the control board at $E90000 (the real b64_ctl.v): reads of every size
//    and alignment equal a model of its ROM and registers; a write changes the
//    model only as the specification says (a word, the key, the two addresses);
//  - the MapROM bits: data accesses follow the model's bits from the write's
//    request on.  The new map is there two clocks after the write's first
//    clock, and `map_chg` is high in that clock.  A fetch whose address first
//    appears in that clock or later is answered from the new map only; an
//    earlier one may be answered from either (the core has such fetches in
//    its prefetch queue anyway);
//  - a pulse of the RESET line clears the load bit and not the active bit;
//    after a reset of the core the first two data accesses read addresses
//    0 to 7 from the image if the active bit is set;
//  - cache_clr: after it the instruction cache gives no hit before it has read
//    from the SDRAM; cache_clre: the same for hits in the line with that index
//    (the cache's events, b64_ports.v `ev`, tell hits and reads);
//  - the cache switch (session C1; docs/ADAPTER_SPEC.md 13.5).  The bench keeps a model of it: both caches on
//    after a reset of the core and after a RESET instruction (`sw_rst`), CACR ruling from its first write
//    (`cache_wr`) or, in strict mode, always; the 68020's two bits for both caches.  The levels change only
//    with a write, as the core's do, and a reset clears them.  Checked, once a change is two clocks old:
//    a cache that is off gives no hit, and an access that began after the change starts no fill; a frozen one
//    starts no fill; a cache that is on and not frozen reads no single long word past itself, for a fetch or
//    a read that began after the change.  The switch comes at any clock: in a line fill, behind a write that
//    is still in its stages, in a run of fetches.  Every answer is still compared with the model of the
//    memory, so a cache that comes back on with old contents is found;
//  - every request is answered within 6,000 clocks;
//  - at the end the SDRAM model's contents equal `ref`, and the SDRAM model
//    has seen no rule broken.
// Control events at random: cache_clr, cache_clre, the mode (enable, freeze,
// and the strict bit by a register write), the MapROM bits (register writes,
// some of them without the key or of the wrong size), pulses of the RESET
// line and resets of the core (both with the data port idle).
#include "Vcache_rt.h"
#include "Vcache_rt___024root.h"
#include "verilated.h"
#ifdef TB_SD32
#include "../softice/sdram32_model.h"      // (SI1) the SoftIce module's memory with 32 data lines
#else
#include "sdram_model.h"
#endif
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
enum Kind { K_SD, K_BUS, K_NONE, K_CTL };
// where an address belongs: `on` and `load` are the MapROM bits, `data` says that it is the data
// port's (the control board answers the data port only), `vec` that the reset vectors come
// from the image
static Kind where(uint32_t a, bool we, uint32_t &sd, bool on, bool load, bool data, bool vec) {
    if ((a >> 24) == 0x08) { sd = 0x1000000u | (a & 0xFFFFFF); return K_SD; }
    if ((a >> 24) != 0) return K_NONE;
    if (data && (a >> 16) == 0xE9) return K_CTL;
    uint32_t mb = a >> 20;
    if (mb >= 2 && mb <= 9) { sd = a - 0x200000; return K_SD; }
    if (vec && !we && a < 8) { sd = 0x800000u | a; return K_SD; }
    if (a >= 0xF80000) {
        if (we ? load : on) { sd = 0x800000u | (a & 0x7FFFF); return K_SD; }
        if (we && on) return K_NONE;
    }
    return K_BUS;
}
static uint8_t ctl_rom[2048];
static bool m_load = false, m_on = false, m_strict = false;          // the control board's bits, as the model has them
static uint8_t ctl_byte(uint32_t o) {
    o &= 0xFFFF;
    if (o < 0xF000) return ctl_rom[o & 2047];
    switch (o) {
    case 0xF000: return 0x54; case 0xF001: return 0x4D; case 0xF002: return 0x01;
    case 0xF009: return (uint8_t)(m_on << 1 | m_load); case 0xF00B: return m_strict;
    default: return 0;
    }
}
static uint32_t ref32(uint32_t sd) { sd &= ~3u; return (uint32_t)ref[sd] << 24 | (uint32_t)ref[sd + 1] << 16 | (uint32_t)ref[sd + 2] << 8 | ref[sd + 3]; }

static const uint32_t hot[] = { 0x00200000, 0x00204000, 0x00600040, 0x08000000, 0x08004000, 0x08FFC000, 0x00F80000,
                                0x00F84000, 0x009FFFE0, 0x08FFFFE0, 0x00FFFFE0, 0x00208000 };
static uint32_t ctl_addr() {
    uint32_t r = rn(8);
    return 0xE90000 + (r < 3 ? 0xEFFE + rn(0x14) : r < 5 ? rn(0x60) : r == 5 ? 0xFFF8 + rn(8) : r == 6 ? 0x7F8 + rn(16) : rn(0x10000));
}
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
#ifndef MUL
#define MUL 12
#endif
    const double P = MUL == 12 ? 11.75 : 140.97 / MUL;
    const double sdd = num("sdd", 0);    // the SDRAM's clock and data delayed against the system clock (as tb_adapter's sdd)
    std::deque<std::pair<double, SdPins>> sd_edges;
    auto sd_dq = [&](double t) {
        while (!sd_edges.empty() && sd_edges.front().first <= t) { sd.edge(sd_edges.front().first, sd_edges.front().second); sd_edges.pop_front(); }
        return sd.dq(t);
    };

    {
        FILE *f = fopen("fw/bootrom.hex", "r");
        if (!f) { fprintf(stderr, "fw/bootrom.hex not found (run from the repository root)\n"); return 2; }
        for (int i = 0; i < 512; i++) { unsigned v = 0; if (fscanf(f, "%x", &v) != 1) break; for (int b = 0; b < 4; b++) ctl_rom[4 * i + b] = v >> (24 - 8 * b); }
        fclose(f);
    }
    Vcache_rt *top = new Vcache_rt;
    top->clk = 0; top->rst = 1; top->i_req = 0; top->d_req = 0; top->amiga_rst = 0; top->fault = (uint32_t)num("fault", 0);
    top->fault4 = (uint32_t)num("fault4", 0);                  // (F1) the waits of the test speeds
#ifdef TB_SD32
    top->fault5 = (uint32_t)num("fault5", 0);                  // (SI1) the 32-bit memory's own planted faults
    sd.pin_fault = (int)num("sdpin", 0);
#endif
    top->fault_c = (uint32_t)num("faultc", 0); top->cache_wr = 0; top->sw_rst = 0;
    const bool sw_on = num("sw", 1) != 0;
    top->eval();

    int errors = 0;
    long k = 0;
    auto err = [&](const char *fmt, auto... a) {
        if (++errors <= 12) { fprintf(stderr, "CHECK [clock %ld]: ", k); fprintf(stderr, fmt, a...); fprintf(stderr, "\n"); }
    };
#pragma GCC diagnostic ignored "-Wformat-security"

    // the next clock's inputs
    struct In { bool rst = true, i_req = false, d_req = false, d_we = false, clr = false, clre = false, arst = false;
                bool en = false, frz = false, wr = false, swr = false;
                uint32_t i_addr = 0x08000000, d_addr = 0, d_size = 0, d_wdata = 0, caar = 0; } x;
    const long PWR = 17400;
    // instruction port
    long i_first = 0; Kind i_kind = K_NONE; uint32_t i_sd = 0; std::vector<uint32_t> acc;
    bool i_alt = false; uint32_t i_sd2 = 0;   // the fetch may also be answered from this SDRAM address (the other map)
    // the map as fetches see it: `f_new` for a fetch whose first clock is f_at or later
    bool f_old = false, f_new = false; long f_at = 0;
    bool s_old = false, s_new = false; long s_at = 0;       // the strict bit, the same way
    int rv = 2, vec_seq = 0;             // data accesses since the reset that still read the vectors; the bench reads them
    long arst_left = 0;
    struct Forced { uint32_t addr, size, wdata; };
    std::deque<Forced> forced;           // register writes the bench wants next
    int i_off = 0;                       // clocks without a request still to come
    // data port
    long d_first = 0; Kind d_kind = K_NONE; uint32_t d_exp = 0, d_mask = 0; int d_gap = 3;
    uint32_t last_w = 0x08000000;
    // control
    long clr_at = -1, clre_at = -1, mode_at = 0, rst_left = 0;
    bool m_cw = false; long swr_left = 0;                   // the switch's model: CACR has been written; a RESET instruction runs
    long n_wr = 0, n_swr = 0, n_ioff = 0, n_doff = 0, n_ifrz = 0, n_dfrz = 0, c_off = 0, c_frz = 0, c_never = 0;
    uint32_t clre_idx = 0;
    bool want_rst = false, want_arst = false, draining = false;
    // statistics
    long n_if = 0, n_ibus = 0, n_i2 = 0, n_i5 = 0, n_islow = 0, n_iold = 0, n_dr = 0, n_dw = 0, n_dr3 = 0, n_dr5 = 0, n_dw2 = 0,
         n_dbus = 0, n_clr = 0, n_clre = 0, n_mode = 0, n_map = 0, n_rst = 0, n_ign = 0, n_arst = 0, n_ctlr = 0, n_ctlw = 0, n_vec = 0, n_either = 0, n_nokey = 0, evc[11] = {0}, d_lat_sum = 0, i_lat_sum = 0;

    const long end_k = PWR + n_run;
    int calm = 0;                        // (at the end) clocks with nothing left to do
    for (; k < end_k + 6000 && calm < 60; k++) {
        double te = k * P;
        top->dq_i = sd_dq(te);
        top->clk = 1; top->eval();
        // this clock's inputs
        top->rst = x.rst; top->i_req = x.i_req; top->i_addr = x.i_addr >> 2;
        top->d_req = x.d_req; top->d_we = x.d_we; top->d_addr = x.d_addr; top->d_size = x.d_size; top->d_wdata = x.d_wdata;
        top->cache_clr = x.clr; top->cache_clre = x.clre; top->cache_caar = x.caar; top->amiga_rst = x.arst;
        top->cache_en = x.en; top->cache_frz = x.frz; top->cache_wr = x.wr; top->sw_rst = x.swr;
        top->eval();
        {
            SdPins q;
            q.a = top->sdram_a; q.ba = top->sdram_ba; q.cs_n = top->sdram_cs_n; q.ras_n = top->sdram_ras_n; q.cas_n = top->sdram_cas_n;
            q.we_n = top->sdram_we_n; q.cke = top->sdram_cke; q.dqm = top->sdram_dqm; q.dq = top->dq_o; q.dq_en = top->dq_oe ? (sizeof(q.dq) == 4 ? 0xFFFFFFFFu : 0xFFFF) : 0;
            sd_edges.push_back({te + P / 2 + sdd, q});
        }
        const In c = x;                  // the inputs of this clock
        if (k >= tr_from && k < tr_to) {
            auto *r = top->rootp;
            fprintf(stderr, "%8ld I %d %08X a%d %08X ist%-2d | D %d %c%u %08X %08X a%d %08X st%-2d | ev %03X wb%d s%d%d%d rd%d b%d i%u%s%s%s%s\n", k,
                    c.i_req, c.i_addr, top->i_ack, top->i_rdata, r->cache_rt__DOT__u_ports__DOT__u_ic__DOT__ist,
                    c.d_req, c.d_we ? 'W' : 'R', c.d_size, c.d_addr, c.d_wdata, top->d_ack, top->d_rdata, r->cache_rt__DOT__u_ports__DOT__u_dc__DOT__st,
                    top->ev, r->cache_rt__DOT__wb_push, r->cache_rt__DOT__u_ports__DOT__s1_v, r->cache_rt__DOT__u_ports__DOT__s2_v,
                    r->cache_rt__DOT__u_ports__DOT__s3_v, r->cache_rt__DOT__sd_rd_req, r->cache_rt__DOT__sd_rd_beat, r->cache_rt__DOT__sd_rd_idx,
                    c.rst ? " rst" : "", c.clr ? " clr" : "", c.clre ? " clre" : "", c.arst ? " arst" : "");
        }
        x.clr = x.clre = false; x.wr = false;
        const bool strict_now = k >= s_at ? s_new : s_old;
        // the switch's model, for this clock's inputs
        if (c.rst || c.swr) { if (m_cw) mode_at = k; m_cw = false; }
        else if (c.wr) m_cw = true;
        const bool sw_rule = m_cw || strict_now, sw_off = sw_rule && !c.en, sw_frz = sw_rule && c.en && c.frz;
        const bool sw_set = k > mode_at + 2;             // the switch has stood for two clocks
        if (sw_off) c_off++; else if (sw_frz) c_frz++;
        if (!m_cw) c_never++;
        for (int e = 0; e < 11; e++) if (top->ev & (1u << e)) evc[e]++;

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
                bool ok = false, old = false;
                for (size_t j = 0; j < acc.size(); j++) if (acc[j] == got) { ok = true; old = j + 1 < acc.size() && acc.back() != got; }
                if (!ok) err("fetch at $%08X gives $%08X, the model has $%08X (asked for %ld clocks ago%s)", c.i_addr, got, acc.back(), lat - 1,
                             i_kind == K_SD ? "" : "; not in the SDRAM");
                if (i_kind == K_SD) {
                    if (old) n_iold++;
                    if (lat == 2) n_i2++; else if (lat == 5) n_i5++; else n_islow++;
                } else n_ibus++;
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
                    if (d_kind == K_SD) { if (lat == 3) n_dr3++; else if (lat == 5) n_dr5++; } else if (d_kind == K_CTL) n_ctlr++; else n_dbus++;
                    if ((got ^ d_exp) & d_mask)
                        err("read of size %u at $%08X gives $%08X, the model has $%08X", c.d_size, c.d_addr, got & d_mask, d_exp & d_mask);
                } else { n_dw++; if (lat == 2) n_dw2++; }
                if (verbose && n_dr + n_dw < 60) fprintf(stderr, "%8ld D %c%u %08X %08X  %ld clocks\n", k, c.d_we ? 'W' : 'R', c.d_size, c.d_addr, c.d_we ? c.d_wdata : top->d_rdata, lat);
            }
        }
        if (c.d_req && k - d_first > 6000) { err("data access at $%08X not answered in 6,000 clocks", c.d_addr); break; }
        // the cache switch.  (A fill of the instruction cache can start for a fetch that the core has left: 100 clocks.)
        if (!c.rst) {
            const bool i_mine = i_first > mode_at + 2, d_mine = d_first > mode_at + 2 && c.d_req;
            if ((top->ev & 4) && (sw_off || sw_frz) && k > mode_at + 100)
                err("a line fill of the instruction cache starts with the cache %s", sw_off ? "off" : "frozen");
            if ((top->ev & 3) && sw_off && sw_set) err("a hit of the instruction cache with the cache switched off (fetch at $%08X)", c.i_addr);
            if ((top->ev & 0xC0) && sw_off && sw_set && d_mine) err("a hit of the data cache with the cache switched off (read at $%08X)", c.d_addr);
            if ((top->ev & 0x100) && (sw_off || sw_frz) && sw_set && d_mine)
                err("a line fill of the data cache starts with the cache %s (read at $%08X)", sw_off ? "off" : "frozen", c.d_addr);
            if ((top->ev & 0x400) && !sw_off && !sw_frz && sw_set && d_mine)
                err("a read at $%08X goes past the data cache, which is on and not frozen", c.d_addr);
            if ((top->ev & 8) && !sw_off && !sw_frz && k > mode_at + 100)
                err("a fetch goes past the instruction cache, which is on and not frozen");
            (void)i_mine;
            if (sw_off) { if (top->ev & 8) n_ioff++; if (top->ev & 0x400) n_doff++; }
            if (sw_frz) { if (top->ev & 8) n_ifrz++; if (top->ev & 0x400) n_dfrz++; }
        }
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
                // a write of CACR: the levels change with it and only with it (sw=0: they change without one,
                // which a core cannot do; the caches must not move).  One in four writes the value it has.
                if (pr(12000 * rare)) {
                    if (!pr(4)) { x.en = pr(2); x.frz = pr(3); }
                    if (sw_on) { x.wr = true; n_wr++; }
                    mode_at = k + 1; n_mode++;
                    if (pr(4)) forced.push_back({0xE9F00A, 1, 0x5A00u | (sw_on ? rn(2) : 0u)});
                }
                // a RESET instruction: the core executes it for some clocks; the levels stay
                if (sw_on && pr(90000 * rare) && swr_left == 0) { swr_left = 1 + rn(200); n_swr++; }
                if (pr(5000 * rare)) {                                     // the MapROM bits; one in eight does nothing
                    uint32_t r = rn(48), v = rn(4);
                    if (r >= 6) forced.push_back({0xE9F008, 1, 0x5A00u | v | (rn(64) << 2)});
                    else { static const Forced bad[6] = { {0xE9F008, 1, 0xA500}, {0xE9F008, 2, 0x5A005A00}, {0xE9F008, 0, 0x5A}, {0xE9F009, 1, 0x5A00},
                                                           {0xE9F00C, 1, 0x5A00}, {0xE9E008, 1, 0x5A00} };
                           Forced b = bad[r]; b.wdata ^= v | v << 16; forced.push_back(b); n_nokey++; }
                }
                if (pr(150000 * rare)) want_rst = true;
                if (pr(40000 * rare)) want_arst = true;
            }
            x.swr = swr_left > 0; if (swr_left > 0) { swr_left--; mode_at = k + 1; }
            bool hold = want_rst || draining || c.rst;
            if (draining) forced.clear();
            // the RESET line: the data port is idle while it is low
            if (want_arst && !c.d_req && !c.rst && arst_left == 0) { want_arst = false; arst_left = 1 + rn(pr(4) ? 200 : 12); m_load = false; n_arst++; }
            x.arst = arst_left > 0;
            if (arst_left > 0) { arst_left--; if (d_gap < 3) d_gap = 3; }
            const bool d_quiet = x.arst;

            // a reset: the data port is idle; the instruction port just stops
            if (c.rst) {
                x.i_req = false; x.d_req = false; x.en = false; x.frz = false; mode_at = k + 1;      // (a reset clears CACR)
                if (--rst_left <= 0) { x.rst = false; i_off = 1 + rn(4); d_gap = 3 + rn(4); vec_seq = pr(3) ? 0 : 2; }
                goto half;
            }
            if (want_rst && !c.d_req) {
                want_rst = false; x.rst = true; rst_left = 1 + rn(pr(3) ? 1200 : 30); x.i_req = false; x.d_req = false; n_rst++;
                clr_at = -1; clre_at = -1; rv = 2; forced.clear();
                if (pr(2)) { arst_left = rst_left; x.arst = true; m_load = false; }      // a reset from outside: the RESET line too
                goto half;
            }
            if (d_done && rv > 0) rv--;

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
                } else if (hold && draining) x.i_req = false;
                else if (pr(40 * rare)) { x.i_addr = (pr(3) ? last_w : rand_addr(c.i_addr)) & ~3u; start_i = true; }   // the flow changes
                else if (pr(300)) { x.i_req = false; i_off = 1 + rn(6); }
            } else if (!hold) {
                if (i_off > 0) i_off--;
                if (i_off == 0) { x.i_req = true; if (pr(2)) x.i_addr = rand_addr(c.i_addr) & ~3u; start_i = true; }
            }
            if (start_i) {
                x.i_req = true; i_first = k + 1;
                bool on = k + 1 >= f_at ? f_new : f_old;
                i_kind = where(x.i_addr, false, i_sd, on, false, false, false);
                acc.clear(); i_alt = false;
                acc.push_back(i_kind == K_SD ? ref32(i_sd) : i_kind == K_BUS ? (0xA5000000u | (x.i_addr & 0xFFFFFC)) : 0);
                if (k + 1 < f_at && f_old != f_new) {                      // the last clock of the old map: either
                    uint32_t s3 = 0;
                    Kind k2 = where(x.i_addr, false, s3, f_new, false, false, false);
                    if (k2 != i_kind) {
                        acc.push_back(k2 == K_SD ? ref32(s3) : k2 == K_BUS ? (0xA5000000u | (x.i_addr & 0xFFFFFC)) : 0);
                        n_either++; if (k2 == K_SD) { i_alt = true; i_sd2 = s3; }
                    }
                }
            }

            // data port
            if (d_idle_next) {
                x.d_req = false;
                if (d_done) d_gap = pr(4) ? 1 + rn(pr(10) ? 60 : 5) : 1;
                else if (!hold && !d_quiet && --d_gap <= 0) {
                    uint32_t r = rn(100);
                    x.d_req = true; d_first = k + 1;
                    x.d_addr = r < 30 ? x.i_addr + rn(64) - 12 : r < 50 ? last_w + rn(12) - 4 : rand_addr(last_w);
                    x.d_size = rn(100) < 55 ? 2 : rn(100) < 50 ? 1 : rn(100) < 80 ? 0 : 3;
                    x.d_we = rn(100) < 40;
                    x.d_wdata = rnd() ^ (rnd() << 16);
                    if (pr(60 * rare)) x.d_addr = ctl_addr();              // the control board, any size, reads and writes
                    if (vec_seq > 0) { x.d_addr = (2 - vec_seq) * 4; x.d_size = 2; x.d_we = false; vec_seq--; n_vec++; }
                    else if (!forced.empty()) {
                        x.d_addr = forced.front().addr; x.d_size = forced.front().size; x.d_wdata = forced.front().wdata; x.d_we = true;
                        forced.pop_front();
                    }
                    int nb = x.d_size == 0 ? 1 : x.d_size == 1 ? 2 : x.d_size == 2 ? 4 : 3;
                    d_mask = nb == 4 ? 0xFFFFFFFFu : (1u << (8 * nb)) - 1;
                    uint32_t s2 = 0;
                    d_kind = where(x.d_addr, x.d_we, s2, m_on, m_load, true, rv > 0 && m_on);
                    if (d_kind == K_CTL) {
                        if (!x.d_we) { d_exp = 0; for (int b = 0; b < nb; b++) d_exp = d_exp << 8 | ctl_byte((x.d_addr & 0xFFFF) + b); }
                        else if (x.d_size == 1 && (x.d_addr & 0xFFFD) == 0xF008 && ((x.d_wdata >> 8) & 0xFF) == 0x5A) {
                            n_ctlw++;
                            if (x.d_addr & 2) {                            // the mode register: in effect two clocks after the request
                                s_old = strict_now; s_new = x.d_wdata & 1; s_at = k + 3; m_strict = s_new; mode_at = k + 3;
                            } else {
                                bool on2 = x.d_wdata >> 1 & 1;
                                m_load = x.d_wdata & 1;
                                // fetches: the new map is there two clocks after the write's first (k+1).  A fetch
                                // whose first clock is earlier than that may see either map: the answer a fetch gets
                                // in the new map's first clock was decided in the clock before
                                f_old = k + 1 >= f_at ? f_new : f_old; f_new = on2; f_at = k + 3;
                                if (on2 != m_on) {
                                    n_map++;
                                    if (x.i_req) {
                                        uint32_t s3 = 0;
                                        Kind k2 = where(x.i_addr, false, s3, on2, false, false, false);
                                        uint32_t v2 = k2 == K_SD ? ref32(s3) : k2 == K_BUS ? (0xA5000000u | (x.i_addr & 0xFFFFFC)) : 0;
                                        if (k2 != i_kind) { acc.push_back(v2); n_either++; if (k2 == K_SD) { i_alt = true; i_sd2 = s3; } }
                                    }
                                }
                                m_on = on2;
                            }
                        }
                    } else if (d_kind == K_SD) {
                        if (x.d_we) {
                            bool touch = false, touch2 = false;
                            for (int b = 0; b < nb; b++) {
                                uint32_t a = (s2 + b) & SDM;
                                ref[a] = (uint8_t)(x.d_wdata >> (8 * (nb - 1 - b)));
                                if (x.i_req && i_kind == K_SD && (a & ~3u) == (i_sd & ~3u)) touch = true;
                                if (x.i_req && i_alt && (a & ~3u) == (i_sd2 & ~3u)) touch2 = true;
                            }
                            if (touch) acc.push_back(ref32(i_sd));
                            if (touch2) acc.push_back(ref32(i_sd2));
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
    fprintf(stderr, "  the switch: %ld writes of CACR, %ld RESET instructions; off for %ld clocks, frozen for %ld, CACR not yet written for %ld; "
            "single long words read past the caches while off: %ld fetches, %ld data; while frozen: %ld and %ld\n",
            n_wr, n_swr, c_off, c_frz, c_never, n_ioff, n_doff, n_ifrz, n_dfrz);
    fprintf(stderr, "  control board: %ld reads, %ld register writes that count (%ld change the active bit, %ld with a fetch in flight that the "
            "change moves), %ld writes that must do nothing, %ld vector reads after a reset\n", n_ctlr, n_ctlw, n_map, n_either, n_nokey, n_vec);
    fprintf(stderr, "  events: %ld cache_clr, %ld cache_clre, %ld mode changes, %ld map changes, %ld resets, %ld RESET pulses; errors %d\n",
            n_clr, n_clre, n_mode, n_map, n_rst, n_arst, errors);
    delete top;
    if (expect_fail) {
        if (errors) { fprintf(stderr, "ok: the run fails, as it must\n"); return 0; }
        fprintf(stderr, "FAIL: nothing went wrong in a run that must fail\n"); return 1;
    }
    return errors ? 1 : 0;
}
