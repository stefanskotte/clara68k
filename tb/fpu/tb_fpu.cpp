// tb/fpu/tb_fpu.cpp: the FPU by itself against the reference model's vectors (session A10, part 2).
#include "Vcr_fpu.h"
#include "Vcr_fpu___024root.h"
#include "verilated.h"
#include <cstdio>
#include <cstdlib>
#include <map>
#include <vector>
#include <algorithm>
typedef unsigned long long u64;
static Vcr_fpu *t;
static void clk() { t->clk = 0; t->eval(); t->clk = 1; t->eval(); }
struct X { unsigned se; u64 m; };
static X rd(const char *s) { X x; char a[5]; for (int i = 0; i < 4; i++) a[i] = s[i]; a[4] = 0; x.se = strtoul(a, 0, 16); x.m = strtoull(s + 4, 0, 16); return x; }
static void put(int i, X x) {                            // {sign, 17-bit exponent, 72-bit mantissa}
    auto &r = t->rootp->cr_fpu__DOT__rf[i];
    r[0] = (unsigned)(x.m << 8); r[1] = (unsigned)(x.m >> 24);
    r[2] = (unsigned)(x.m >> 56) | (x.se & 0x7fff) << 8 | (x.se >> 15) << 25;
}
// Transcendental functions: one unit in the last place of the result's precision is allowed, and counted.
static bool trans(unsigned cmd) { unsigned o = cmd & 127; return !(cmd & 0xa000) && (cmd >> 10 & 63) != 23 && (o == 2 || (o >= 6 && o <= 0x17) || o == 0x19 || o == 0x1c || o == 0x1d || (o & 0x78) == 0x30); }
static long n_tr, n_off;
static bool close(X g, X e, unsigned cr) {
    n_tr++; if (g.m == e.m && g.se == e.se) return true;
    if ((g.se ^ e.se) & 0x8000) return false;
    if ((g.se & 0x7fff) == 0x7fff || (e.se & 0x7fff) == 0x7fff) return false;         // (an infinity or a NaN is right in every bit, the integer bit too: F-12)
    __int128 a = ((__int128)(g.se & 0x7fff) << 63) + (g.m & ~0ull >> 1), b = ((__int128)(e.se & 0x7fff) << 63) + (e.m & ~0ull >> 1), d = a > b ? a - b : b - a;
    unsigned p = cr >> 6 & 3; n_off++;
    static const bool say = getenv("FPU_OFF"); if (say) printf("off: fpcr %04x got %04x%016llx want %04x%016llx\n", cr, g.se, g.m, e.se, e.m);   // (FPU_OFF=1: every result that is not the nearest)
    if (!(g.m >> 63) || !(e.m >> 63)) return d <= 1 || (g.m >> 63) == (e.m >> 63);               // (denormal: the same exponent and one unit)
    if (p) {                                             // below single's or double's range a unit is larger: both as whole numbers of it
        int lo = p == 1 ? 40 : 11, mn = p == 1 ? 0x3f81 : 0x3c01, eg = g.se & 0x7fff, ee = e.se & 0x7fff;
        if ((eg < mn || ee < mn) && eg <= mn + 1 && ee <= mn + 1) {
            auto units = [&](X x, int ex) { int sh = lo + mn - ex; return sh >= 64 ? (__int128)0 : sh >= 0 ? (__int128)(x.m >> sh) : (__int128)x.m << -sh; };
            __int128 u = units(g, eg) - units(e, ee); return u >= -1 && u <= 1;
        }
    }
    return d <= ((__int128)1 << (p == 0 ? 0 : p == 1 ? 40 : 11));
}
// Packed decimal outwards: two results as whole numbers of 10^(17 - digits); one unit is allowed (FPU_SPEC.md F-20), and counted.
static long n_pk, n_poff;
static bool pclose(const unsigned *g, const unsigned *e, unsigned digits) {
    __int128 v[2]; int x[2]; const unsigned *q[2] = { g, e };
    for (int i = 0; i < 2; i++) {
        const unsigned *w = q[i]; u64 d = w[0] & 15; for (int k = 0; k < 16; k++) { unsigned n = w[1 + k / 8] >> (28 - k % 8 * 4) & 15; if (n > 9) return false; d = d * 10 + n; }
        x[i] = (w[0] >> 12 & 15) * 1000 + (w[0] >> 24 & 15) * 100 + (w[0] >> 20 & 15) * 10 + (w[0] >> 16 & 15); if (w[0] >> 30 & 1) x[i] = -x[i]; v[i] = d;
        if (!(w[0] & 15)) return false;
    }
    if ((g[0] ^ e[0]) >> 31 || abs(x[0] - x[1]) > 1) return false;
    int lo = std::min(x[0], x[1]); for (int i = 0; i < 2; i++) if (x[i] > lo) v[i] *= 10;
    __int128 u = 1; for (unsigned i = digits; i < 17; i++) u *= 10;
    __int128 d = v[0] - v[1]; return d <= u && -d <= u;
}
// A store in packed decimal that the core gives up, because reading its address met a bus error: it has to end within a few clocks, change no
// register, and be no trouble to the next command, 70 clocks later or more.
static long n_kill, n_kbad;
static void killed(unsigned cmd, unsigned op) {
    static unsigned g = 2463534242u; g ^= g << 13; g ^= g >> 17; g ^= g << 5;
    auto &rf = t->rootp->cr_fpu__DOT__rf; unsigned was[8][3]; for (int i = 0; i < 8; i++) for (int k = 0; k < 3; k++) was[i][k] = rf[i][k];
    t->cmd_n = cmd; clk(); t->cmd_v = 1; clk(); t->cmd_v = 0;
    if (cmd >> 12 & 1) { clk(); t->op_v = 1; t->op_d = op; t->op_last = 1; clk(); t->op_v = 0; t->op_last = 0; }
    for (int i = (g >> 4) % ((g & 3) ? 3000 : 60); i && t->busy; i--) clk();
    if (!t->busy) return;
    t->kill = 1; clk(); t->kill = 0; n_kill++;
    bool bad = false; for (int i = 0; i < 70; i++) { clk(); bad |= t->busy && i > 30; }       // (if it was just ending by itself, `busy` falls and rises once more)
    for (int i = 0; i < 8; i++) for (int k = 0; k < 3; k++) bad |= was[i][k] != rf[i][k];
    n_kbad += bad;
}
int main(int c, char **v) {
    FILE *f = fopen(v[1], "r"); int show = 20;
    FILE *prof = getenv("FPU_PROF") ? fopen(getenv("FPU_PROF"), "w") : 0;                 // (the clock of every macro word: tools/fpu/profile.py reads it)
    t = new Vcr_fpu; t->rst = 1; t->cmd_v = 0; t->op_v = 0; clk(); clk(); clk(); t->rst = 0; clk(); while (t->busy) clk();      // (a reset writes FP0 to FP7)
    char sa[32], sb[32], sr[32]; unsigned cmd, cr, psr, n, w[3], xp; long cnt = 0, bad = 0;
    std::map<int, std::map<int, long>> hist;
    while (fscanf(f, "%x %x %x %s %s %u %x %x %x %s %x", &cmd, &cr, &psr, sa, sb, &n, w, w + 1, w + 2, sr, &xp) == 11) {
        static unsigned kcmd;
        if (kcmd && (cnt & 1)) killed(kcmd, 0xabcdef80u | (kcmd & 127));
        if (cmd >> 13 == 3 && (cmd >> 10 & 3) == 3) kcmd = cmd;
        auto *r = t->rootp; X a = rd(sa), b = rd(sb), e = rd(sr);
        put(0, a); put(1, b); r->cr_fpu__DOT__fpcr = cr >> 4; r->cr_fpu__DOT__fpsr = psr >> 3;
        if (trans(cmd) && (cmd & 0x78) == 0x30 && !(cmd >> 14) && (cmd & 7) > 1) put(cmd & 7, a);        // (FSINCOS: the cosine's register holds something else before)
        t->cmd_n = cmd; clk(); t->cmd_v = 1; clk(); t->cmd_v = 0;
        bool o = cmd >> 13 == 3, qbad = false; unsigned nq = n; if (o) { n = 0; t->q_sel = 3 - nq; }       // (a store: the words are the result)
        unsigned dg = 0; bool po = o && (cmd >> 10 & 3) == 3, pi = cmd >> 10 == 19 && !(cmd & 127);
        if (po) { dg = (xp & 7) | (xp >> 30 & 3) << 3; xp &= 0x0ffffff8; if (cmd >> 12 & 1) n = 1; }
        for (unsigned i = 0; i < n; i++) { clk(); t->op_v = 1; t->op_d = po ? (cmd & 127) | 0xabcdef80u : w[i]; t->op_last = i == n - 1; clk(); t->op_v = 0; t->op_last = 0; }
        int k = 1; while (t->busy && k < 40000) {
            clk(); k++;
            if (prof && t->rootp->cr_fpu__DOT__mg) fprintf(prof, " %d:%d", k, (int)t->rootp->cr_fpu__DOT__mpc);     // (a macro word is looked at)
        }
        if (prof) fprintf(prof, " %d:end %04x %s\n", k, cmd, sb);
        hist[o ? 128 + (cmd >> 10 & 7) : n ? 64 + (cmd & 63) : cmd & 63][k]++;
        unsigned got[3] = {0, 0, 0}; if (o) n = 0;
        if (po) { for (unsigned i = 0; i < 3; i++) { got[i] = t->q; t->q_sel = i + 1; clk(); }
            n_pk++; if (got[0] != w[0] || got[1] != w[1] || got[2] != w[2]) { if (dg && pclose(got, w, dg)) n_poff++; else { qbad = true; if (show > 0) printf("got %08x %08x %08x  ", got[0], got[1], got[2]); } } }
        else if (o) for (unsigned i = 0; i < nq; i++) {
            unsigned f = cmd >> 10 & 7, mk = f == 4 ? 0xffff : f == 6 ? 0xff : ~0u;
            if ((t->q ^ w[i]) & mk) { qbad = true; if (show > 0) printf("word %u: %08x  ", i, t->q); }
            t->q_sel = i + 1 + 3 - nq; clk();
        }
        for (int i = 0; i < 4; i++) clk();
        auto &q = r->cr_fpu__DOT__rf[0];
        if (trans(cmd) && (cmd & 0x78) == 0x30 && !(cmd >> 14) && w[0] != ~0u && !(xp >> 31)) {           // (FSINCOS: the cosine is in FP2)
            auto &z = r->cr_fpu__DOT__rf[cmd & 7]; X g = { (z[2] >> 8 & 0x7fff) | (z[2] >> 25 & 1) << 15, (u64)z[2] << 56 | (u64)z[1] << 24 | z[0] >> 8 }, h = { w[0], (u64)w[1] << 32 | w[2] };
            if (!close(g, h, cr)) { qbad = true; if (show > 0) printf("cosine %04x%016llx, want %04x%016llx  ", g.se, g.m, h.se, h.m); }
        }
        u64 m = (u64)q[2] << 56 | (u64)q[1] << 24 | q[0] >> 8; unsigned se = (q[2] >> 8 & 0x7fff) | (q[2] >> 25 & 1) << 15;
        unsigned ps = r->cr_fpu__DOT__fpsr << 3;
        bool junk = (q[0] & 255) || (q[2] >> 23 & 3) ;
        cnt++;
        if (xp >> 31) {                                         // (an argument above 2^67: any value in the function's range, F-23)
            xp = (xp & 0x70ffffff) | (ps & 0x0f000000); qbad = (cmd & 127) != 15 && (se & 0x7fff) > 0x3fff; e.m = m; e.se = se;
        }
        bool off = trans(cmd) || (pi && e.m >> 63) ? !close(X{se, m}, e, cr) : m != e.m || se != e.se;
        if (off || ps != xp || junk || qbad || k >= 40000) {
            bad++;
            if (show-- > 0) printf("cmd %04x fpcr %04x a %s b %s w %08x %08x %08x: got %04x%016llx fpsr %08x, want %s %08x%s\n", cmd, cr, sa, sb, w[0], w[1], w[2], se, m, ps, sr, xp, junk ? " JUNK" : "");
        }
    }
    printf("cr_fpu: %ld cases, %ld wrong\n", cnt, bad + n_kbad);
    if (n_kill) printf("packed decimal stores given up: %ld, %ld of them not ended as they should\n", n_kill, n_kbad);
    if (n_pk) printf("packed decimal results: %ld, %ld of them not the nearest, by one unit\n", n_pk, n_poff);
    if (n_tr) printf("transcendental results: %ld, %ld of them not the nearest, by one unit\n", n_tr, n_off);
    if (c > 2) for (auto &h : hist) {
        if (h.first & 128) printf("  out, format %d  : busy for", h.first & 7);
        else printf("  op $%02X %s: busy for", h.first & 63, h.first & 64 ? "memory  " : "register");
        int few = 12; for (auto &p : h.second) if (few-- > 0) printf(" %d (%ld)", p.first, p.second); else { printf(" ... %d", h.second.rbegin()->first); break; }
        printf("\n");
    }
    return bad != 0 || n_kbad;
}
