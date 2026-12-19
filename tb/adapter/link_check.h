// A device in the Kickstart socket that counts reads (docs/ADAPTER_SPEC.md 8.1,
// "the ROM link"): every read of the ROM space that reaches the socket counts,
// and its address carries data.  Written for this project.
//
// The small ROM rom/link.s reads a window of the ROM space in eleven phases and
// writes the phase's number to the bench's register $F0003C before each (0: the
// end).  From then on every bus cycle in the ROM space ($F80000-$FFFFFF and
// $E00000-$E7FFFF) is compared with the list this file holds for the phase.
// The list is written from what the program asks for, not taken from it.
//   data reads    the same cycles in the same order, and nothing else in the
//                 ROM space between the cycles of one access
//   fetches       phases 1 to 7 and 10: the code is in fast RAM, so none
//                 phases 8 and 9: never in the windows; the two words of a
//                 fetch follow each other, the lower address first
//                 phase 9 (straight code, no interrupts): every word once, in order
//                 phase 11 (a call from the ROM into fast RAM that returns somewhere
//                 else, no interrupts): no fetch at a lower address than the one before
// The model answers a read of a window with the number of such reads before it,
// as a device would that counts them; the program checks that too.
#pragma once
#include "amiga_model.h"

struct LinkCheck {
    AmigaModel &m;
    struct Ex { uint32_t a; bool uds, lds, more; };       // more: the next cycle belongs to the same access
    std::vector<Ex> ex; size_t at = 0;
    int phase = 0;
    long n_data = 0, n_fetch = 0, iack0 = 0, n_int = 0, n_phases = 0; long irq_gap = 0; bool seen_iack = false;
    uint32_t f_next = 0, f_half = 0;
    static constexpr uint32_t W = 0xFA0000, E = 0xE04000;
    LinkCheck(AmigaModel &mm) : m(mm) {
        m.on_cycle = [this](const AmigaModel::Cyc &q) { cycle(q); };
        m.on_phase = [this](int p) { start(p); };
    }
    static bool rom_space(uint32_t a) { return a >= 0xF80000 || (a >= 0xE00000 && a < 0xE80000); }
    static bool window(uint32_t a) { return (a >= W && a < W + 0x20000) || (a >= 0xE00000 && a < 0xE80000); }
    // one access of n bytes at any address: the cycles a 68000 bus needs, from the lowest address up
    void rd(uint32_t a, int n) {
        while (n) {
            bool two = !(a & 1) && n >= 2; int s = two ? 2 : 1;
            ex.push_back({a & ~1u, !(a & 1), two || (a & 1), n > s});
            a += s; n -= s;
        }
    }
    void body(int p) {
        switch (p) {
        case 1: for (int v = 0; v < 256; v++) rd(W + 2 * v, 2); break;              // send 256 values
        case 2: for (int v = 0; v < 64; v++) rd(W + 2 * 0x5A5A, 2); break;          // the same value 64 times
        case 3: for (int v = 0; v < 64; v++) rd(W + 0x1000 + 4 * v, 4);             // long words
                for (int v = 0; v < 32; v++) rd(W + 0x1000, 4); break;
        case 4: for (int v = 0; v < 64; v++) rd(W + 0x2000 + v, 1);                 // bytes
                for (int v = 0; v < 32; v++) rd(W + 0x2001, 1); break;
        case 5: for (int v = 0; v < 32; v++) { rd(W + 0x3001 + 2 * v, 2); rd(W + 0x3101 + 4 * v, 4); rd(W + 0x3202 + 4 * v, 4); } break;
        case 6: for (int v = 0; v < 16; v++) {                                      // instructions with more than one read
                    for (int r = 0; r < 4; r++) rd(W + 0x4000 + 4 * r, 4);          //   MOVEM.L (A0),D0-D3
                    for (int r = 0; r < 4; r++) rd(W + 0x4100 + 2 * r, 2);          //   MOVEM.W
                    rd(W + 0x4200 + 2 * v, 2); rd(W + 0x4300 + 2 * v, 2);           //   CMPM.W (A0)+,(A1)+
                    rd(W + 0x4400 + 2 * v, 2); rd(W + 0x4400 + 2 * v, 2);           //   MOVE.W to fast RAM and to Chip RAM
                } break;
        case 7: for (int v = 0; v < 32; v++) { rd(E + 2 * v, 2); rd(E + 0x100 + 4 * v, 4); } break;   // the other ROM area
        default: break;
        }
    }
    void start(int p) {
        if (at != ex.size()) m.bench_err(0, ("ROM link, phase " + std::to_string(phase) + ": " + std::to_string(at) + " of " + std::to_string(ex.size()) + " reads came").c_str());
        ex.clear(); at = 0; f_half = f_next = 0; phase = p; n_phases++;
        if (p >= 1 && p <= 7) { body(p); body(p); }                                 // from the cache, then with the cache cleared in every round
        if (p == 8) { body(1); body(2); body(3); body(4); body(6); }                // the same loops run from the ROM itself
        if (p == 9) for (int v = 0; v < 8; v++) { rd(W + 0x5000 + 2 * v, 2); rd(W + 0x5100 + 4 * v, 4); }
        if (p == 10) for (int v = 0; v < 16; v++) { rd(W + 0x6000 + 2 * v, 2); rd(W + 0x6100 + 2 * v, 2); rd(W + 0x6200 + 4 * v, 4); rd(W + 0x6300 + 2 * v, 2); }
    }
    void cycle(const AmigaModel::Cyc &q) {
        if (!phase) return;
        if (q.fc == 7) { n_int++; return; }
        if (!rom_space(q.a)) return;
        char b[200];
        if (q.we) { snprintf(b, sizeof b, "ROM link, phase %d: a write to $%06X", phase, q.a); m.bench_err(0, b); return; }
        if ((q.fc & 3) == 2) {
            n_fetch++;
            if (phase != 8 && phase != 9 && phase != 11) { snprintf(b, sizeof b, "ROM link, phase %d: a fetch from $%06X while the program runs in fast RAM", phase, q.a); m.bench_err(0, b); }
            if (window(q.a)) { snprintf(b, sizeof b, "ROM link, phase %d: a fetch from $%06X, in the window", phase, q.a); m.bench_err(0, b); }
            if (at && at < ex.size() && ex[at - 1].more) { snprintf(b, sizeof b, "ROM link, phase %d: a fetch from $%06X between the cycles of one data read", phase, q.a); m.bench_err(0, b); }
            if (!q.uds || !q.lds || (f_half ? q.a != f_half : (q.a & 2))) { snprintf(b, sizeof b, "ROM link, phase %d: a fetch from $%06X is not the next half of one", phase, q.a); m.bench_err(0, b); }
            f_half = f_half ? 0 : q.a + 2;
            if (phase == 9 && f_next && q.a != f_next) { snprintf(b, sizeof b, "ROM link, phase 9: a fetch from $%06X, expected $%06X", q.a, f_next); m.bench_err(0, b); }
            if (phase == 11 && f_next && q.a < f_next) { snprintf(b, sizeof b, "ROM link, phase 11: a fetch from $%06X goes back, behind $%06X", q.a, f_next); m.bench_err(0, b); }
            f_next = q.a + 2;
            return;
        }
        n_data++;
        if (f_half) { snprintf(b, sizeof b, "ROM link, phase %d: a data read of $%06X between the halves of a fetch", phase, q.a); m.bench_err(0, b); }
        if (at >= ex.size()) { snprintf(b, sizeof b, "ROM link, phase %d: read %zu of $%06X is one too many", phase, at + 1, q.a); m.bench_err(0, b); return; }
        const Ex &x = ex[at];
        if (x.a != q.a || x.uds != q.uds || x.lds != q.lds) {
            snprintf(b, sizeof b, "ROM link, phase %d: read %zu is $%06X%s%s, expected $%06X%s%s", phase, at + 1, q.a, q.uds ? " UDS" : "", q.lds ? " LDS" : "", x.a, x.uds ? " UDS" : "", x.lds ? " LDS" : "");
            m.bench_err(0, b);
            // (go on from where the cycle fits, so that one fault is one message)
            if (at && ex[at - 1].a == q.a) return;
        }
        at++;
    }
    bool finish() {                                          // true: good
        if (phase) m.bench_err(0, "ROM link: the program did not end its last phase");
        if (n_phases != 14) m.bench_err(0, ("ROM link: " + std::to_string(n_phases) + " phase marks, 14 expected").c_str());
        if (n_int < 300) m.bench_err(0, ("ROM link: only " + std::to_string(n_int) + " interrupts came while the window was read").c_str());
        fprintf(stderr, "ROM link: %ld data cycles in the ROM space as expected in number and order, %ld fetch cycles from the ROM, %ld interrupts meanwhile\n", n_data, n_fetch, n_int);
        return m.errors == 0;
    }
};
