// tb/restart/tb_restart.cpp: the restart sweep (row A15; step 2 of docs/STUDY_68030.md 8.2).
//
// Today's core with the FPU, a plain memory on both ports (2-clock hits), and bus errors injected by this bench.
// For every instruction form of tb/restart/gen.py: one run without a fault, which records the form's bus cycles
// and its end state; then one run for every injection point, under each handler, compared with the first.
// README.md in this directory says what the points, the handlers and the verdicts are.
//
//   tb_restart image.bin cases.txt [-h n] [-o case] [-v] [-w waits]
//     -h n   the handler's mode for the must-fail runs: 2 (a repair handler that drops writes), 3 (a completing
//            handler that gives a wrong value)
// Run from the repository root (the core reads its ROM images from rtl/gen).
#include "Vcr68020.h"
#include "verilated.h"
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <cstdint>
#include <string>
#include <vector>
#include <set>

static const uint32_t BASE = 0x08000000u, SIZE = 0x80000u, LOAD = 0x08010000u, TAB = 0x08020000u;
static const uint32_t DEV = 0x08000300u, R1 = 0x08060000u, R2 = 0x08062000u, SA = 0x08064000u, DUMP = 0x08068000u, HSTOP = 0x0806C000u;
static const uint32_t HSLO = 0x0806A000u;
static uint8_t img[SIZE], mem[SIZE], low[8];
static bool bad;
static uint8_t rd8(uint32_t a) { if (a < 8) return low[a]; if (a - BASE < SIZE) return mem[a - BASE]; if (getenv("RT_DBG")) fprintf(stderr, "bad read %08x\n", a); bad = true; return 0; }
static void wr8(uint32_t a, uint8_t v) { if (a - BASE < SIZE) mem[a - BASE] = v; else { if (getenv("RT_DBG")) fprintf(stderr, "bad write %08x\n", a); bad = true; } }
static uint32_t rd(uint32_t a, int n) { uint32_t v = 0; for (int i = 0; i < n; i++) v = (v << 8) | rd8(a + i); return v; }
static void wr(uint32_t a, int n, uint32_t v) { for (int i = 0; i < n; i++) wr8(a + i, v >> (8 * (n - 1 - i))); }

struct Acc { bool we; uint32_t a; int n, fc; bool rmw; uint32_t wd; };
struct Frm { uint16_t sr, fmt, ssw, ver; uint32_t pc, fa, dob; bool fetch; Acc inj;
             uint16_t imc, imb, mc, mb, rec[12], mrec[12]; uint32_t sba; };     // (68030: the stream's part of the frame, and memory's words)
enum { V_OK, V_NOFAULT, V_WRONG, V_NEVER, V_HALT, V_HANG, V_BAD, V_NA };
static const char *vname[] = {"ok", "nofault", "WRONG", "NEVER", "HALT", "HANG", "WILD", "na"};

struct Run {
    int cs = 0, hmode = 0, ik = 0, k = 0, waits = 0; bool trace = false, irq = false; int nirq = 0, nearly = 0, nask = 0; uint32_t lo = 0, hi = 0; int bound = 1000;
    // results
    int verdict = V_OK, ninj = 0; std::vector<Acc> acc; std::vector<uint32_t> fet; std::vector<Frm> frm;
    std::vector<uint8_t> dump, r1, r2, st; uint64_t clocks = 0;
};
static uint32_t EPI, T, ESR, HB_LO, HB_HI;
static const uint32_t IRQH = 0x0806E000;     // (-q) where the bench puts the interrupt handler's RTE

static void run(Run &r) {
    memcpy(mem, img, SIZE); bad = false;
    for (uint32_t a = R1; a < SA + 0x1000; a++) mem[a - BASE] = (uint8_t)(a * 7 + (a >> 8) * 13 + 0x35);
    memset(mem + (DUMP - BASE), 0, 0x400);
    uint32_t n = rd(TAB, 4); (void)n; EPI = rd(TAB + 4, 4); HB_LO = rd(TAB + 8, 4); HB_HI = rd(TAB + 12, 4);
    T = rd(TAB + 16 * (r.cs + 1) + 8, 4); ESR = rd(TAB + 16 * (r.cs + 1) + 12, 4) | (r.trace ? 0x8000 : 0);
    wr(DEV, 2, r.cs); wr(DEV + 2, 1, r.hmode); wr(DEV + 4, 2, ESR); wr(DEV + 8, 1, 1);
    low[0] = HSTOP >> 24; low[1] = HSTOP >> 16; low[2] = HSTOP >> 8; low[3] = HSTOP;
    low[4] = LOAD >> 24; low[5] = LOAD >> 16; low[6] = LOAD >> 8; low[7] = LOAD;
    Vcr68020 *top = new Vcr68020;
    bool p_ireq = false, p_dpend = false, armed = false, past = false, win = false, winclosing = false, fired = false, done = false;
    uint32_t p_iaddr = 0, rng = 4711 + r.cs; int i_wait = 0, d_wait = 0, idx = 0, tdisp = 0;
    Acc last{}; bool lastfetch = false, rte_open = false, vec_next = false;
    if (r.irq) wr(IRQH, 2, 0x4E73);
    top->rst = 1; top->ipl = 0;
    uint64_t cyc = 0;
    for (; cyc < 400000 && !bad && !done; cyc++) {
        if (cyc == 4) top->rst = 0;
        if (top->halted && !top->rst) { r.verdict = V_HALT; break; }
        bool iack = p_ireq && i_wait == 0;
        if (p_ireq && i_wait) i_wait--;
        bool ifault = false;
        if (iack) {
            if (r.ik == 2 && !fired && p_iaddr == r.lo) ifault = fired = true;
            if (r.ik == 4 && !past && mem[DEV + 8 - BASE] && p_iaddr == r.lo) ifault = true;
            if (ifault) { r.ninj++; last = Acc{false, p_iaddr, 4, 0, false, 0}; lastfetch = true; }
        }
        top->i_ack = iack; top->i_berr = ifault; top->i_rdata = (iack && !ifault) ? rd(p_iaddr, 4) : 0xDEADBEEF;
        bool dack = p_dpend && top->d_req && d_wait == 0;
        if (p_dpend && top->d_req && d_wait) d_wait--;
        int sz = top->d_size == 0 ? 1 : top->d_size == 1 ? 2 : top->d_size == 3 ? 3 : 4;
        bool dfault = false;
        uint32_t da = top->d_addr;
        if (dack) {
            Acc a{(bool)top->d_we, da, sz, top->d_fc, (bool)top->d_rmw, top->d_wdata};
            if (win || winclosing) { r.acc.push_back(a); winclosing = false; }
            if (armed) {
                idx++;
                if (r.ik == 1 && !fired && idx == r.k) dfault = fired = true;
                if (r.ik == 3 && !past && mem[DEV + 8 - BASE] && da + sz > r.lo && da < r.hi) dfault = true;
            }
            if (dfault) { r.ninj++; last = a; lastfetch = false; }
        }
        // (X1, -q) the interrupt acknowledge of the level 7 request: the autovector, and the request is taken back
        const bool iackc = dack && top->d_fc == 7 && r.irq;
        if (iackc) { dfault = false; top->ipl = 0; r.nirq++; if (rte_open && !r.trace) r.nearly++; vec_next = true; }
        top->d_ack = dack && !dfault; top->d_berr = dfault; top->d_avec = iackc;
        top->d_rdata = (dack && !top->d_we && !dfault && !iackc) ? rd(da, sz) : 0xDEADBEEF;
        // (the interrupt's vector: the first long word read behind the acknowledge.  Its handler is one RTE of the bench's)
        if (vec_next && dack && !top->d_we && !iackc) { vec_next = false; top->d_rdata = IRQH; }
        if (dack && top->d_we && !dfault && !iackc) {
            if (da == DEV + 12) {
                uint32_t sp = top->d_wdata; Frm f{};
                f.sr = rd(sp, 2); f.pc = rd(sp + 2, 4); f.fmt = rd(sp + 6, 2); f.ssw = rd(sp + 10, 2); f.fa = rd(sp + 16, 4);
                f.dob = rd(sp + 24, 4); f.ver = (f.fmt >> 12) == 0xB ? rd(sp + 0x36, 2) : 0; f.inj = last; f.fetch = lastfetch;
#ifdef CPU030
                // (S6) the stage images, the address of stage B, the record; and what memory holds there
                bool lg = (f.fmt >> 12) == 0xB;
                f.imc = rd(sp + 0x0C, 2); f.imb = rd(sp + 0x0E, 2); f.sba = lg ? rd(sp + 0x24, 4) : f.pc + 2;
                f.mc = rd(f.sba - 2, 2); f.mb = rd(f.sba, 2);
                for (int j = 0; j < 12; j++) { f.rec[j] = lg ? rd(sp + 0x3C + 2 * j, 2) : 0; f.mrec[j] = rd((f.pc & ~3u) + 2 * j, 2); }
#endif
                r.frm.push_back(f);
            } else if (da == DEV + 16) done = true;
            else wr(da, sz, top->d_wdata);
        }
        if (r.ninj > r.bound) { r.verdict = V_NEVER; break; }
        top->clk = 0; top->eval();
        bool ireq_new = top->i_req && !(p_ireq && !iack);
        bool dreq_new = top->d_req && (!p_dpend || dack);
        if (r.waits) {
            rng ^= rng << 13; rng ^= rng >> 17; rng ^= rng << 5;
            if (ireq_new) i_wait = rng % (r.waits + 1);
            if (dreq_new) d_wait = (rng >> 8) % (r.waits + 1);
        }
        p_ireq = top->i_req; p_iaddr = (uint32_t)top->i_addr << 2;
        if (p_ireq && !past && (p_iaddr & ~0xFFu) == (T & ~0xFFu)) {
            bool seen = false; for (uint32_t x : r.fet) seen |= x == p_iaddr;
            if (!seen) r.fet.push_back(p_iaddr);
        }
        p_dpend = top->d_req && !dack;
        top->clk = 1; top->eval();
        if (top->dbg_insn && getenv("RT_TRACE")) fprintf(stderr, "%6llu %08x %04x\n", (unsigned long long)cyc, top->dbg_pc, rd(top->dbg_pc, 2));
        // (X1, -q) while an RTE of the bus error handler runs, a level 7 interrupt is asked for: it is pending when RTE
        // ends.  rte_open: no instruction has begun behind that RTE yet.  An acknowledge then is an interrupt taken
        // between RTE of a bus fault frame and the instruction it returns to; counted in the runs without trace only
        // (with trace on, a trace exception may be taken there first, and the interrupt before its handler begins)
        if (top->dbg_insn) {
            rte_open = false;
            if (r.irq && rd(top->dbg_pc, 2) == 0x4E73 && top->dbg_pc >= HB_LO && top->dbg_pc < HB_HI) { if (top->ipl == 0) r.nask++; top->ipl = 7; rte_open = true; }
        }
        if (top->dbg_insn) {
            if (top->dbg_pc == T && !tdisp) { armed = true; win = true; tdisp = 1; }
            else if (win && top->dbg_pc != T) { win = false; winclosing = top->d_req; }
            if (top->dbg_pc == EPI) past = true;
        }
    }
    r.clocks = cyc;
    if (bad) r.verdict = V_BAD;
    else if (!done && r.verdict == V_OK) r.verdict = V_HANG;
    r.dump.assign(mem + (DUMP - BASE), mem + (DUMP - BASE) + 0x100);
    r.r1.assign(mem + (R1 - BASE), mem + (R1 - BASE) + 0x1000);
    r.r2.assign(mem + (R2 - BASE), mem + (R2 - BASE) + 0x1000);
    r.st.assign(mem + (SA - BASE), mem + (SA - BASE) + 0x1000);
    top->final(); delete top;
}

static uint32_t g32(const std::vector<uint8_t> &v, int o) { return (v[o] << 24) | (v[o + 1] << 16) | (v[o + 2] << 8) | v[o + 3]; }
// which parts of the end state differ: r registers, c flags, f the FPU, s SR and the stack pointers, t trace,
// e the instruction's own exception, m the data areas, k the stack's contents
static std::string diff(const Run &a, const Run &b, bool sup) {
    std::string s;
    auto rng = [&](int lo, int hi) { return memcmp(&a.dump[lo], &b.dump[lo], hi - lo) != 0; };
    if (rng(0, 0x40)) s += 'r';
    if (rng(0x40, 0x42)) s += 'c';
    if (rng(0x44, 0xB0)) s += 'f';
    if (rng(0xB0, 0xBC)) s += 's';
    if (rng(0xC0, 0xC8)) s += 't';
    if (rng(0xD0, 0xE0)) s += 'e';
    if (a.r1 != b.r1 || a.r2 != b.r2) s += 'm';
    uint32_t spa = g32(a.dump, sup ? 0xB8 : 0xB4), spb = g32(b.dump, sup ? 0xB8 : 0xB4);
    if (spa == spb && spa - SA < 0x1000) { if (memcmp(&a.st[spa - SA], &b.st[spa - SA], 0x1000 - (spa - SA))) s += 'k'; }
    else if (spa != spb && s.find('s') == std::string::npos) s += 's';
    return s;
}
// the frames of a run against docs/ARCH.md section 15: format and stacked PC of the first, and what does not hold
static std::string frames(const Run &r, int &rcrb, int &dataf) {
    std::string s, bad;
    for (size_t i = 0; i < r.frm.size(); i++) {
        const Frm &f = r.frm[i];
        char fm = (f.fmt >> 12) == 0xA ? 'A' : (f.fmt >> 12) == 0xB ? 'B' : '?';
        char pc = f.pc == T ? 'T' : (f.pc & ~0xFFu) == (T & ~0xFFu) ? 'S' : 'O';
        if (i == 0) { s += fm; s += pc; }
        auto no = [&](const char *w) { if (bad.find(w) == std::string::npos) { bad += '!'; bad += w; } };
        if ((f.fmt & 0xFFF) != 8 || fm == '?') no("fmt");
#ifdef CPU030
        // (S6; docs/MMU_SPEC.md section 9) the 68030's frames: version 2 with the count of the instruction's words;
        // a fetch fault has the long frame, FC with RC, FB with RB; a data fault has RC and RB as the queue was;
        // an image whose rerun bit is clear is memory's word (stage C: the word before stage B's address; a short
        // frame: the words at the PC); the record is the instruction's words from its PC on
        // (a fetch fault's status word: stages C and B; B alone; or C, with B not yet asked for)
        if (fm == 'B' && (f.ver & 0xFE00) != 0x2000) no("ver");
        bool rc = f.ssw & 0x2000, rb = f.ssw & 0x1000;
        if (f.fetch) { if (f.ssw != 0xF000 && f.ssw != 0x5000 && f.ssw != 0xB000) no("ssw"); if (fm != 'B') no("fshort");
                       if (f.fa != (rc ? f.sba - 2 : f.sba)) no("faddr"); }       // (the address of the first word that is missing)
        if (!rc && f.imc != f.mc) no("imc");
        if (!rb && f.imb != f.mb) no("imb");
        if (rc && !rb) no("rcrb");
        if (fm == 'B') {
            int nw = f.ver & 15, off = (f.ver >> 6) & 1;
            if (nw && off != (int)((f.pc >> 1) & 1)) no("off");
            for (int j = 0; j < nw && off + j < 12; j++) if (f.rec[off + j] != f.mrec[off + j]) no("rec");
            if (!rc && f.sba != f.pc + 2 * nw + 2) no("sba");
        }
        if (!f.fetch) {
            dataf++; if ((f.ssw & 0x3000) == 0x3000) rcrb++;
            uint16_t e = 0x0100 | (f.inj.rmw ? 0x80 : 0) | (f.inj.we ? 0 : 0x40) | (f.inj.n == 4 ? 0 : f.inj.n << 4) | f.inj.fc;
            if ((f.ssw & 0xCFFF) != e) no("ssw");
#else
        if (fm == 'B' && f.ver != 0x1008) no("ver");
        if (f.fetch) { if (f.ssw != 0xB000) no("ssw"); }
        else {
            dataf++; if ((f.ssw & 0x3000) == 0x3000) rcrb++;
            uint16_t e = 0x3100 | (f.inj.rmw ? 0x80 : 0) | (f.inj.we ? 0 : 0x40) | (f.inj.n == 4 ? 0 : f.inj.n << 4) | f.inj.fc;
            if (f.ssw != e) no("ssw");
#endif
            if (f.fa != f.inj.a) no("addr");
            uint32_t m = f.inj.n == 4 ? 0xFFFFFFFFu : (1u << (8 * f.inj.n)) - 1;
            if (f.inj.we && ((f.dob ^ f.inj.wd) & m)) no("dob");
            if (!f.inj.we && fm != 'B') no("short");          // a read fault must come with a long frame (rule 23)
        }
        if (i == 0 && pc != 'O' && (f.sr & 0xFF00) != (ESR & 0xFF00)) no("sr");
    }
    char n[16]; snprintf(n, sizeof n, "%zu", r.frm.size());
    return s + n + bad;
}

int main(int argc, char **argv) {
    Verilated::commandArgs(argc, argv);
    if (argc < 3) { fprintf(stderr, "usage: tb_restart image.bin cases.txt [-h n] [-o case] [-v] [-w waits] [-q]\n"); return 2; }
    FILE *f = fopen(argv[1], "rb"); if (!f) { perror(argv[1]); return 2; }
    size_t got = fread(img + (LOAD - BASE), 1, SIZE - (LOAD - BASE), f); fclose(f); (void)got;
    std::vector<std::string> names, modes, classes;
    f = fopen(argv[2], "r"); if (!f) { perror(argv[2]); return 2; }
    char nm[64], md[8], cl[32], ins[128]; int ix;
    while (fscanf(f, "%d %63s %7s %31s %127s", &ix, nm, md, cl, ins) == 5) { names.push_back(nm); modes.push_back(md); classes.push_back(cl); }
    fclose(f);
    int broken = 0, only = -1, waits = 0; bool verbose = false, irq = false; long nirq = 0, nearly = 0, nlost = 0;
    for (int i = 3; i < argc; i++) {
        if (!strcmp(argv[i], "-h")) broken = atoi(argv[++i]);
        else if (!strcmp(argv[i], "-o")) only = atoi(argv[++i]);
        else if (!strcmp(argv[i], "-w")) waits = atoi(argv[++i]);
        else if (!strcmp(argv[i], "-v")) verbose = true;
        else if (!strcmp(argv[i], "-q")) irq = true;
    }
    long runs = 0; uint64_t clocks = 0;
    for (int cs = 0; cs < (int)names.size(); cs++) {
        if (only >= 0 && cs != only) continue;
        bool sup = modes[cs] == "s";
        size_t n0 = 0;                          // the data cycles of the form itself; under trace the trace exception's follow
        for (int tr = 0; tr < 2; tr++) {
            Run c; c.cs = cs; c.trace = tr; c.waits = waits; run(c); runs++; clocks += c.clocks;
            printf("C %s %s t%d %s %s data=%zu fetch=%zu:", names[cs].c_str(), modes[cs].c_str(), tr, classes[cs].c_str(),
                   vname[c.verdict], c.acc.size(), c.fet.size());
            for (auto &a : c.acc) printf(" %c%d%s@%05x", a.we ? 'W' : 'R', a.n, a.rmw ? "L" : "", a.a & 0xFFFFF);
            printf("\n");
            if (c.verdict != V_OK) continue;
            if (!tr) n0 = c.acc.size();
            int bound = 6 * (int)(c.acc.size() + c.fet.size()) + 12;
            auto one = [&](const char *tag, int hmode, int ik, int k, uint32_t lo, uint32_t hi, const std::string &what) {
                Run r; r.cs = cs; r.trace = tr; r.waits = waits; r.irq = irq; r.hmode = hmode; r.ik = ik; r.k = k; r.lo = lo; r.hi = hi; r.bound = bound;
                // a completing handler needs a supervisor stack that is not in the protected range (both target programs say so)
                bool na = false;
                if (ik == 3) { uint32_t slo = sup ? SA : HSLO, shi = sup ? SA + 0x1000 : HSTOP; na = hi > slo && lo < shi; }
                std::string d, fs; int rcrb = 0, dataf = 0;
                if (na) r.verdict = V_NA;
                else {
                    run(r); runs++; clocks += r.clocks; nirq += r.nirq; nearly += r.nearly; if (r.verdict == V_OK) nlost += r.nask - r.nirq;
                    if (r.verdict == V_OK) {
                        d = diff(c, r, sup);
                        if (!d.empty()) r.verdict = V_WRONG;
                        else if (r.frm.empty()) r.verdict = V_NOFAULT;
                    }
                    fs = frames(r, rcrb, dataf);
                }
                printf("P %s t%d %s %s %s%s%s %s inj=%d rcrb=%d/%d\n", names[cs].c_str(), tr, tag, what.c_str(), vname[r.verdict],
                       d.empty() ? "" : ":", d.c_str(), fs.empty() ? "-" : fs.c_str(), r.ninj, rcrb, dataf);
                if (verbose && !d.empty() && !r.dump.empty()) {
                    for (int o = 0; o < 0xE0; o += 4) if (g32(c.dump, o) != g32(r.dump, o))
                        printf("    dump+%02x: %08x, without the fault %08x\n", o, g32(r.dump, o), g32(c.dump, o));
                    for (int o = 0; o < 0x1000; o++) {
                        if (c.r1[o] != r.r1[o]) printf("    R1+%03x: %02x, without %02x\n", o, r.r1[o], c.r1[o]);
                        if (c.r2[o] != r.r2[o]) printf("    R2+%03x: %02x, without %02x\n", o, r.r2[o], c.r2[o]);
                        if (c.st[o] != r.st[o] && d.find('k') != std::string::npos) printf("    S+%03x: %02x, without %02x\n", o, r.st[o], c.st[o]);
                    }
                }
                if (verbose) for (size_t q = 0; q < r.frm.size() && q < 4; q++) { auto &fr = r.frm[q];
                    printf("    frame sr=%04x pc=%08x fmt=%04x ssw=%04x addr=%08x dob=%08x | inj %c%d@%08x fc%d wd=%08x\n", fr.sr, fr.pc, fr.fmt,
                           fr.ssw, fr.fa, fr.dob, fr.fetch ? 'F' : fr.inj.we ? 'W' : 'R', fr.inj.n, fr.inj.a, fr.inj.fc, fr.inj.wd);}
            };
            char w[64];
            int h1 = broken == 2 ? 2 : 0, h2 = broken == 3 ? 3 : 1;
            // handler 1, repair and return: a fault at the k-th data cycle, and at the first fetch of each long word
            for (int k = 1; k <= (int)c.acc.size(); k++) {
                const Acc &a = c.acc[k - 1];
                snprintf(w, sizeof w, "%c%d:%c%d%s@%05x", k > (int)n0 ? 'x' : 'd', k, a.we ? 'W' : 'R', a.n, a.rmw ? "L" : "", a.a & 0xFFFFF);
                one("rep", h1, 1, k, 0, 0, w);
            }
            for (uint32_t x : c.fet) { snprintf(w, sizeof w, "f@%05x", x & 0xFFFFF); one("rep", h1, 2, 0, x, 0, w); }
            // handler 2, complete and leave the fault: the bytes of one access stay faulting; a page of 256 bytes stays
            // faulting; one long word of the instruction stream stays faulting
            std::set<std::pair<uint32_t, int>> seen; std::set<uint32_t> pages;
            for (size_t q = 0; q < c.acc.size() && q < n0; q++) {
                const Acc &a = c.acc[q];
                if (a.a >= LOAD && a.a < TAB) continue;         // (the vector table: no handler works without it)
                if (seen.insert({a.a, a.n}).second) { snprintf(w, sizeof w, "b@%05x+%d", a.a & 0xFFFFF, a.n); one("cmp", h2, 3, 0, a.a, a.a + a.n, w); }
                for (uint32_t p = a.a & ~0xFFu; p < a.a + a.n; p += 0x100) pages.insert(p);
            }
            for (uint32_t p : pages) { snprintf(w, sizeof w, "p@%05x", p & 0xFFFFF); one("cmp", h2, 3, 0, p, p + 0x100, w); }
            for (uint32_t x : c.fet) { snprintf(w, sizeof w, "f@%05x", x & 0xFFFFF); one("cmp", h2, 4, 0, x, 0, w); }
        }
    }
    printf("# %ld runs, %llu clocks, waits 0-%d, handler variant %d\n", runs, (unsigned long long)clocks, waits, broken);
    if (irq) printf("# -q: %ld interrupts of level 7 asked for at the bus error handler's RTE and taken, %ld of them (trace off) before an instruction had begun behind that RTE, %ld asked for and not taken in a run that ended\n", nirq, nearly, nlost);
    return 0;
}
