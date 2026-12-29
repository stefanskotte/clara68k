// No pause between two accesses on the Amiga bus (docs/ADAPTER_SPEC.md 4.11,
// session R1).  Written for this project.
//
// The small ROM rom/nogap.s writes and reads Chip RAM and chip registers from
// fast RAM in eight phases and writes the phase's number to the bench's register
// $F0003C before each (0: the end).  From then on every data cycle in the
// test's part of Chip RAM ($030000-$030FFF) and in the register space
// ($DFF000-$DFF1FF) is compared with the list this file holds for the phase.
// The list is written from what the program asks for, not taken from it.
//   order      the same cycles in the same order (the program's), with the same
//              strobes, and the writes with the same data
//   no pause   a cycle of class 1 or 2 begins in the clock of 7M in which the
//              cycle before it ends (S0 follows S7), unless another master had
//              the bus in between
//                1  a write that was waiting in the queue behind another one
//                2  the write of an instruction that reads and writes one place,
//                   behind its read (the request comes after the read's answer:
//                   this one needs the late start from idle)
// Fetches from Chip RAM (phase 6) are not in the list.  Phase 7 reads from an idle bus after 48 lengths of
// code in fast RAM, so that the request comes at every clock of 7M's period: the bus model's own checks of
// the cycle's shape see a start that comes too late.  Phase 8 is the same from the ROM's copy of the code:
// fetches from the Amiga bus come between the reads, so the function code changes from cycle to cycle and
// its time before AS is checked.
#pragma once
#include "amiga_model.h"

struct GapCheck {
    AmigaModel &m;
    struct Ex { uint32_t a; bool we, uds, lds; uint16_t d, mask; int cls; };
    std::vector<Ex> ex; size_t at = 0;
    int phase = 0; long n_phases = 0, n_cyc = 0, n_tight[3] = {0, 0, 0}, n_zero[3] = {0, 0, 0}, grants = 0, n_let = 0;
    static constexpr uint32_t C = 0x030000;
    GapCheck(AmigaModel &mm) : m(mm) {
        m.on_cycle = [this](const AmigaModel::Cyc &q) { cycle(q); };
        m.on_phase = [this](int p) { start(p); };
    }
    // one access of n bytes: the cycles a 68000 bus needs, from the lowest address up; c0 is the class of its first
    // cycle, a further cycle of a write is of class 1
    void acc(bool we, uint32_t a, int n, uint32_t v, int c0) {
        int i = 0, k = 0;
        while (i < n) {
            bool two = !(a & 1) && n - i >= 2; int s = two ? 2 : 1;
            Ex x; x.a = a & ~1u; x.we = we; x.uds = !(a & 1); x.lds = two || (a & 1); x.d = 0; x.mask = 0;
            for (int j = 0; j < s; j++) {
                uint8_t b = (uint8_t)(v >> (8 * (n - 1 - i - j)));
                if ((a + j) & 1) { x.d |= b; x.mask |= 0x00FF; } else { x.d |= (uint16_t)(b << 8); x.mask |= 0xFF00; }
            }
            x.cls = !we ? 0 : k ? 1 : c0;
            ex.push_back(x); a += s; i += s; k++;
        }
    }
    void wr(uint32_t a, int n, uint32_t v, int c0) { acc(true, a, n, v, c0); }
    void rd(uint32_t a, int n) { acc(false, a, n, 0, 0); }
    void four(uint32_t a, uint32_t v) { for (int i = 0; i < 4; i++) wr(a + 2 * i, 2, v + i, i ? 1 : 0); }
    void start(int p) {
        if (at != ex.size()) m.bench_err(0, ("no pause, phase " + std::to_string(phase) + ": " + std::to_string(at) + " of " + std::to_string(ex.size()) + " cycles came").c_str());
        ex.clear(); at = 0; phase = p; n_phases++; grants = m.n_grant + m.n_noack;
        switch (p) {
        case 1: for (int i = 0; i < 64; i++) wr(C + 2 * i, 2, 0x1000 + i, i ? 1 : 0);
                for (int i = 0; i < 64; i++) rd(C + 2 * i, 2); break;
        case 2: for (int i = 0; i < 32; i++) wr(C + 0x100 + 4 * i, 4, 0x20003000u + i * 0x10001u, i ? 1 : 0);
                for (int i = 0; i < 32; i++) rd(C + 0x100 + 4 * i, 4); break;
        case 3: four(C + 0x200, 0x3000); wr(0xDFF180, 2, 0x0123, 0);
                four(C + 0x208, 0x3004); wr(0xDFF09A, 2, 0x4000, 0);
                four(C + 0x210, 0x3008); rd(0xDFF01E, 2);
                four(C + 0x218, 0x300C);
                for (int i = 0; i < 4; i++) wr(C + 0x220 + i, 1, 0x30 + i, i ? 1 : 0);
                rd(C + 0x220, 4); rd(C + 0x21C, 4); break;
        case 4: for (int i = 0; i < 16; i++) { rd(C + 2 * i, 2); wr(C + 2 * i, 2, 0x9000 + i, 2); }
                for (int i = 0; i < 4; i++) { rd(C + 0x40 + 2 * i, 1); wr(C + 0x40 + 2 * i, 1, 0x11, 2); }
                for (int i = 0; i < 4; i++) { rd(C + 0x100 + 4 * i, 4); wr(C + 0x100 + 4 * i, 4, 0x20003001u + i * 0x10001u, 2); }
                rd(C + 0x1E, 2); rd(C + 0x46, 2); rd(C + 0x10C, 4); break;
        case 5: for (int i = 0; i < 32; i++) wr(C + 0x400 + 2 * i, 2, 0x5000 + i, i ? 1 : 0);
                for (int i = 0; i < 32; i++) rd(C + 0x400 + 2 * i, 2); break;
        case 6: for (int i = 0; i < 16; i++) wr(C + 0x300 + 2 * i, 2, 0x6000 + i, 0);
                for (int i = 0; i < 16; i++) rd(C + 0x300 + 2 * i, 2); break;
        case 7: case 8: for (int i = 0; i < 48; i++) rd(C + 0x500 + 2 * i, 2); break;
        default: break;
        }
    }
    void cycle(const AmigaModel::Cyc &q) {
        long g0 = grants; grants = m.n_grant + m.n_noack;     // (also a request that was granted and then withdrawn)
        if (!phase || q.fc == 7 || (q.fc & 3) != 1) return;
        if (!((q.a >= C && q.a < C + 0x1000) || (q.a >= 0xDFF000 && q.a < 0xDFF200))) return;
        char b[240]; n_cyc++;
        if (at >= ex.size()) { snprintf(b, sizeof b, "no pause, phase %d: cycle %zu ($%06X) is one too many", phase, at + 1, q.a); m.bench_err(0, b); return; }
        const Ex &x = ex[at];
        if (x.a != q.a || x.we != q.we || x.uds != q.uds || x.lds != q.lds || q.how != 'D') {
            snprintf(b, sizeof b, "no pause, phase %d: cycle %zu is a %s of $%06X%s%s (%c), expected a %s of $%06X%s%s", phase, at + 1, q.we ? "write" : "read", q.a, q.uds ? " UDS" : "", q.lds ? " LDS" : "", q.how,
                     x.we ? "write" : "read", x.a, x.uds ? " UDS" : "", x.lds ? " LDS" : "");
            m.bench_err(0, b);
            if (at && ex[at - 1].a == q.a && ex[at - 1].we == q.we) return;   // (one fault, one message)
        } else {
            if (x.we && ((q.d ^ x.d) & x.mask)) { snprintf(b, sizeof b, "no pause, phase %d: cycle %zu writes $%04X to $%06X, expected $%04X (of the bits $%04X)", phase, at + 1, q.d, q.a, x.d, x.mask); m.bench_err(0, b); }
            if (x.cls) {
                n_tight[x.cls]++;
                if (q.g == 0) n_zero[x.cls]++;
                else if (grants != g0) n_let++;
                else { snprintf(b, sizeof b, "no pause, phase %d: cycle %zu ($%06X, class %d) begins %d clocks of 7M after the cycle before it ended", phase, at + 1, q.a, x.cls, q.g); m.bench_err(0, b); }
            }
        }
        at++;
    }
    // told by the bench of every access that begins from the idle bus: lc is what was left of the clocks in which a
    // start is allowed (LATE at the first clock after step 0, 1 at the last, 0 at step 0 itself)
    long n_lc[16] = {0}, n_lcfc[16] = {0};
    // (B1) late_max is the specification's LATE for the bench's speed (docs/ADAPTER_SPEC.md 4.11: 3 at 12x, 4 at 14x
    // and 16x, 5 at 20x, 6 at 22x), set by the bench from its own table and not read out of the design: no access may
    // begin with more clocks left than that.  This finds a start that is allowed for longer than LATE at every speed,
    // also where no access with a new function code happens to begin in the clocks that shorten its time before AS
    // (16x: the planted fault of 15 clocks was not found by that time alone).
    int late_max = 3; long n_over = 0; int over_most = 0;
    void began(int lc, bool newfc) { n_lc[lc & 15]++; if (newfc) n_lcfc[lc & 15]++; if (lc > late_max) { n_over++; if (lc > over_most) over_most = lc; } }
    bool finish() {                                          // true: good
        if (phase) m.bench_err(0, "no pause: the program did not end its last phase");
        if (n_phases != 9) m.bench_err(0, ("no pause: " + std::to_string(n_phases) + " phase marks, 9 expected").c_str());
        if (n_tight[1] != 176 || n_tight[2] != 24 || n_zero[1] + n_zero[2] + n_let != 200 || n_zero[1] < 40 || n_zero[2] < 4) m.bench_err(0, "no pause: too few cycles followed the one before them without a pause");
        fprintf(stderr, "no pause: %ld data cycles in order; without a pause %ld of %ld queued writes and %ld of %ld writes behind their read (%ld behind another master's cycles)\n",
                n_cyc, n_zero[1], n_tight[1], n_zero[2], n_tight[2], n_let);
        // the late start costs the function code some of its time before AS: this design keeps 100 ns (the 68000 asks for 90)
        if (m.fc_min < 100.0) { char b[120]; snprintf(b, sizeof b, "no pause: a new function code only %.1f ns before AS (this design keeps 100)", m.fc_min); m.bench_err(0, b); }
        // the late start is in use at every speed (phases 7 and 8 ask at every clock of 7M's period); at the speeds at
        // which the write behind a read is asked for before S7 ends (22x), this is what notices a late start that is missing
        if (n_over) m.bench_err(0, ("no pause: " + std::to_string(n_over) + " accesses began from an idle bus with more clocks left to begin in than LATE allows (up to " +
                                    std::to_string(over_most) + " left; the specification gives " + std::to_string(late_max) + " at this speed)").c_str());
        { long late = 0; for (int i = 1; i < 16; i++) late += n_lc[i];
          if (late < 8) m.bench_err(0, ("no pause: only " + std::to_string(late) + " accesses began late from an idle bus (the late start of 4.11)").c_str()); }
        fprintf(stderr, "no pause: accesses that began from the idle bus, by the clocks left (0: at step 0):");
        for (int i = 0; i < 16; i++) if (n_lc[i]) fprintf(stderr, " %d: %ld (%ld with a new function code)", i, n_lc[i], n_lcfc[i]);
        fprintf(stderr, "; the shortest time from a new function code to AS: %.1f ns\n", m.fc_min);
        return m.errors == 0;
    }
};
