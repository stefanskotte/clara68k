// Reference-record runner for cr68020 (tests/FORMAT.md).
//
//   tb_ref records.t68 [-w N] [-k] [-v] [-o NAME] [-f LIMIT]
//
// For every record: build the memory, reset the core, load the record's
// registers through the hierarchy, let the core execute until the next
// instruction is dispatched, and compare registers, status register and
// memory with the record.
//   -w N    random wait states, 0 to N clocks, on both ports
//   -k      skip records that carry a K line (the manual's answer, not Musashi's)
//   -v      print every clock of the records that are run (use with -o)
//   -o NAME run only records whose name contains NAME
//   -f N    print details of the first N failures (default 12)
// Exit status 0 when every record passes.
#include "Vcr68020.h"
#include "Vcr68020___024root.h"
#include "verilated.h"
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <cstdint>
#include <map>
#include <string>
#include <unordered_map>
#include <vector>

struct Rec {
    std::string name;
    uint32_t seed = 0, regs[25] = {0}, vbase = 0, pc = 0;
    bool has_v = false;
    std::vector<std::pair<uint32_t, std::vector<uint8_t>>> mem, writes;   // C and M lines; W lines
    std::map<int, uint32_t> fin;
    int irq = 0, exc = -1, undef = 0;
    std::vector<uint32_t> undef_mem;
    bool stopped = false, reset = false, known = false;
};
static const char *RN[25] = {"d0","d1","d2","d3","d4","d5","d6","d7","a0","a1","a2","a3","a4","a5","a6",
                             "usp","isp","msp","sr","pc","vbr","sfc","dfc","cacr","caar"};

static std::vector<uint8_t> hexbytes(const char *s) {
    std::vector<uint8_t> v;
    while (s[0] && s[1] && s[0] != '\n') { unsigned b; sscanf(s, "%2x", &b); v.push_back(b); s += 2; }
    return v;
}

static bool read_rec(FILE *f, Rec &r) {
    char line[8192];
    r = Rec();
    bool any = false;
    while (fgets(line, sizeof line, f)) {
        char k = line[0]; char *p = line + 2;
        if (k == '.') return true;
        any = true;
        if (k == 'T') { r.name = p; while (!r.name.empty() && r.name.back() == '\n') r.name.pop_back(); }
        else if (k == 'S') r.seed = strtoul(p, 0, 16);
        else if (k == 'R') { for (int i = 0; i < 25; i++) r.regs[i] = strtoul(p, &p, 16); }
        else if (k == 'V') { r.vbase = strtoul(p, 0, 16); r.has_v = true; }
        else if (k == 'C' || k == 'M' || k == 'W') {
            uint32_t a = strtoul(p, &p, 16);
            while (*p == ' ') p++;
            auto b = hexbytes(p);
            if (k == 'C') r.pc = a;
            (k == 'W' ? r.writes : r.mem).push_back({a, b});
        }
        else if (k == 'Q') r.irq = atoi(p);
        else if (k == 'F') {
            char *tok = strtok(p, " \n");
            while (tok) {
                char *eq = strchr(tok, '=');
                if (eq) { *eq = 0; for (int i = 0; i < 25; i++) if (!strcmp(tok, RN[i])) r.fin[i] = strtoul(eq + 1, 0, 16); }
                tok = strtok(0, " \n");
            }
        }
        else if (k == 'E') r.exc = (p[0] == '-') ? -1 : atoi(p);
        else if (k == 'X') { r.stopped = strstr(p, "stopped"); r.reset = strstr(p, "reset=1"); }
        else if (k == 'U') { r.undef = strtoul(p, &p, 16); while (*p == ' ') r.undef_mem.push_back(strtoul(p, &p, 16)); }
        else if (k == 'K') r.known = true;
    }
    return any && false;
}

// ---- memory ----------------------------------------------------------
static uint32_t g_seed;
static std::unordered_map<uint32_t, uint8_t> g_init, g_mem;   // record contents; bytes the core wrote
static uint8_t mem_default(uint32_t seed, uint32_t addr) {
    uint32_t x = addr + seed * 0x9E3779B9u;
    x ^= x >> 16; x *= 0x7FEB352Du;
    x ^= x >> 15; x *= 0x846CA68Bu;
    x ^= x >> 16;
    return (uint8_t)x;
}
static uint8_t init8(uint32_t a) { auto it = g_init.find(a); return it != g_init.end() ? it->second : mem_default(g_seed, a); }
static uint8_t rd8(uint32_t a) { auto it = g_mem.find(a); return it != g_mem.end() ? it->second : init8(a); }
static uint32_t rd(uint32_t a, int n) { uint32_t v = 0; for (int i = 0; i < n; i++) v = (v << 8) | rd8(a + i); return v; }
static void wr(uint32_t a, int n, uint32_t v) { for (int i = 0; i < n; i++) g_mem[a + i] = v >> (8 * (n - 1 - i)); }

static uint32_t rng_state = 1;
static uint32_t rnd() { rng_state ^= rng_state << 13; rng_state ^= rng_state >> 17; rng_state ^= rng_state << 5; return rng_state; }

// ---- access to the core's state ----------------------------------------
#define R(x) top->rootp->cr68020__DOT__##x
static void set_reg(Vcr68020 *top, int i, uint32_t v) {
    R(rfa_h)[i] = R(rfb_h)[i] = v >> 16;
    R(rfa_m)[i] = R(rfb_m)[i] = (v >> 8) & 0xFF;
    R(rfa_l)[i] = R(rfb_l)[i] = v & 0xFF; R(rfc_l)[i] = v & 0x3F;
}
static uint32_t get_reg(Vcr68020 *top, int i) {
    return ((uint32_t)R(rfa_h)[i] << 16) | ((uint32_t)R(rfa_m)[i] << 8) | R(rfa_l)[i];
}
// record register index -> register file index
static int rfidx(int i) { return i < 15 ? i : i == 15 ? 28 : i == 16 ? 16 : i == 17 ? 17 : i == 20 ? 18 : 19; }

static void load_state(Vcr68020 *top, const Rec &r) {
    for (int i = 0; i < 18; i++) set_reg(top, rfidx(i), r.regs[i]);
    set_reg(top, 18, r.regs[20]); set_reg(top, 19, r.regs[24]);
    uint32_t sr = r.regs[18];
    R(sr_t1) = (sr >> 15) & 1; R(sr_t0) = (sr >> 14) & 1; R(sr_s) = (sr >> 13) & 1; R(sr_m) = (sr >> 12) & 1;
    R(sr_i) = (sr >> 8) & 7;
    R(cc_x) = (sr >> 4) & 1; R(cc_n) = (sr >> 3) & 1; R(cc_z) = (sr >> 2) & 1; R(cc_v) = (sr >> 1) & 1; R(cc_c) = sr & 1;
    R(zn_pend) = 0;
    R(sfc) = r.regs[21]; R(dfc) = r.regs[22]; R(cacr) = r.regs[23] & 3;
}

static uint32_t get_state(Vcr68020 *top, int i, uint32_t next_pc) {
    if (i < 18) return get_reg(top, rfidx(i));
    switch (i) {
        case 18: return R(sr_now);
        case 19: return next_pc;
        case 20: return get_reg(top, 18);
        case 21: return R(sfc);
        case 22: return R(dfc);
        case 23: return R(cacr);
        default: return get_reg(top, 19);
    }
}

int main(int argc, char **argv) {
    Verilated::commandArgs(argc, argv);
    if (argc < 2) { fprintf(stderr, "usage: tb_ref records.t68 [-w N] [-k] [-v] [-o NAME] [-f N] [-c]\n"); return 2; }
    int waits = 0, show = 12; bool skip_k = false, verbose = false, classify = false; const char *only = 0;
    for (int i = 2; i < argc; i++) {
        if (!strcmp(argv[i], "-w") && i + 1 < argc) waits = atoi(argv[++i]);
        else if (!strcmp(argv[i], "-k")) skip_k = true;
        else if (!strcmp(argv[i], "-v")) verbose = true;
        else if (!strcmp(argv[i], "-o") && i + 1 < argc) only = argv[++i];
        else if (!strcmp(argv[i], "-f") && i + 1 < argc) show = atoi(argv[++i]);
        else if (!strcmp(argv[i], "-c")) classify = true;     // print what each record did, compare nothing
    }
    FILE *f = fopen(argv[1], "r");
    if (!f) { perror(argv[1]); return 2; }
    Vcr68020 *top = new Vcr68020;
    Rec r;
    long n_run = 0, n_fail = 0, n_k = 0, n_kfail = 0;
    unsigned long long clocks = 0;
    std::map<std::string, std::pair<int, int>> groups;      // mnemonic -> (run, failed)
    while (read_rec(f, r)) {
        if (only && r.name.find(only) == std::string::npos) continue;
        if (skip_k && r.known) continue;
        g_seed = r.seed; g_init.clear(); g_mem.clear();
        if (r.has_v) for (int n = 0; n < 256; n++) {
            uint32_t a = r.regs[20] + 4 * n, v = r.vbase + 8 * n;
            for (int b = 0; b < 4; b++) g_init[a + b] = v >> (8 * (3 - b));
        }
        for (auto &m : r.mem) for (size_t b = 0; b < m.second.size(); b++) g_init[m.first + b] = m.second[b];
        rng_state = r.seed | 1;

        // reset; the two reads of the reset sequence get the stack pointer and the record's PC
        bool i_act = false; uint32_t i_cur = 0; int i_left = 0;
        bool d_act = false; int d_left = 0;
        int rst_reads = 0, insns = 0; bool loaded = false, done = false, timeout = false;
        uint32_t next_pc = 0, first_pc = 0; bool reset_seen = false;
        // an interrupt that is accepted is processed in place of the instruction
        bool irq_acc = r.irq == 7 || r.irq > (int)((r.regs[18] >> 8) & 7);
        int last_vec = -1, first_vec = -1, stop_clocks = 0; bool stopped = false, bad_iack = false;
        // Address spaces and the read-modify-write output (docs/INTERFACE.md, SPEC D-21), which
        // the records do not hold: from the record's name, the first operand's mode is PC-relative
        // or not, and MOVE may have a memory indirect destination (its pointer is a data read).
        std::string nm = r.name.substr(0, r.name.find('#'));
        size_t np = nm.find('+'); if (np != std::string::npos) nm = nm.substr(np + 1);
        size_t colon = nm.find(':');
        std::string modes = colon == std::string::npos ? "" : nm.substr(colon + 1);
        size_t comma = modes.find(',');
        std::string m2 = comma == std::string::npos ? "" : modes.substr(comma + 1);
        bool src_pc = modes.compare(0, 2, "pc") == 0, is_moves = nm.compare(0, 5, "moves") == 0;
        bool is_tas = nm.compare(0, 3, "tas") == 0;
        // CAS, CAS2: every access is noted as (write, read-modify-write output) and checked at the end
        bool is_cas2 = nm.compare(0, 4, "cas2") == 0, is_cas = nm.compare(0, 3, "cas") == 0;
        std::vector<int> acc;
        // bit fields: the accesses are noted as (write, address, bytes) and checked at the end
        bool is_bf = nm.compare(0, 2, "bf") == 0;
        std::vector<std::pair<bool, std::pair<uint32_t, int>>> bfacc;
        bool dst_ind = m2 == "ixpre" || m2 == "ixpost" || m2 == "ixind";
        int n_prog = 0, n_data = 0; std::string fcwhy;
        top->rst = 1; top->ipl = 0; top->i_ack = 0; top->d_ack = 0; top->i_berr = 0; top->d_berr = 0; top->d_avec = 0;
        for (int c = 0; c < 3; c++) { top->clk = 0; top->eval(); top->clk = 1; top->eval(); }
        top->rst = 0;
        int cyc = 0;
        for (; cyc < 4000 && !done; cyc++) {
            // answers for this clock, from what was requested before it
            bool iack = i_act && i_left == 0;
            top->i_ack = iack; top->i_rdata = iack ? rd(i_cur, 4) : 0xDEADBEEF;
            bool dack = d_act && d_left == 0 && top->d_req;
            top->d_ack = dack;
            // interrupt acknowledge (CPU space): answer with the autovector request
            bool iackc = dack && top->d_fc == 7 && irq_acc && !top->d_we && (top->d_addr >> 4) == 0x0FFFFFFFu;
            top->d_avec = iackc;
            if (iackc && (top->d_size != 0 || top->d_addr != 0xFFFFFFF1u + 2 * r.irq)) bad_iack = true;
            // the vector read of an exception: the long word at VBR + 4 * vector
            if (dack && loaded && !top->d_we && top->d_fc == 5 && top->d_size == 2 &&
                top->d_addr == get_reg(top, 18) + 4 * (uint32_t)R(vec) && R(sr_s) && !R(first))
                { last_vec = R(vec); if (first_vec < 0) first_vec = last_vec; }
            if (verbose && dack) printf("   dack a=%08x we=%d fc=%d size=%d vbr=%08x vec=%d s=%d first=%d\n", top->d_addr, top->d_we, top->d_fc, top->d_size, get_reg(top, 18), (int)R(vec), (int)R(sr_s), (int)R(first));
            int sz = top->d_size == 0 ? 1 : top->d_size == 1 ? 2 : top->d_size == 3 ? 3 : 4;
            if (dack && loaded && !is_moves && top->d_fc != 7) {
                bool prog = (top->d_fc & 3) == 2;
                if (prog && top->d_we) fcwhy = " write-in-program-space";
                if (prog && !src_pc) fcwhy = " program-space-read";
                if (((top->d_fc >> 2) & 1) != (int)R(sr_s)) fcwhy = " supervisor-bit";
                if (!top->d_we) { if (prog) n_prog++; else n_data++; }
                if (is_bf) bfacc.push_back({(bool)top->d_we, {top->d_addr, sz}});
                if (is_cas) acc.push_back((top->d_we ? 1 : 0) | (top->d_rmw ? 2 : 0));
                else if (top->d_rmw && !is_tas) fcwhy = " rmw-output";
                if (is_tas && (bool)top->d_rmw != (top->d_size == 0)) fcwhy = " rmw-output";
            }
            if (dack && !top->d_we) {
                if (rst_reads < 2) { top->d_rdata = rst_reads == 0 ? r.regs[16] : r.pc; rst_reads++; }
                else top->d_rdata = rd(top->d_addr, sz) | (sz == 4 ? 0 : sz == 3 ? 0xAB000000u : sz == 2 ? 0xABCD0000u : 0xABCDEF00u);
            } else top->d_rdata = 0xDEADBEEF;
            if (dack && top->d_we) wr(top->d_addr, sz, top->d_wdata);
            top->ipl = loaded ? r.irq : 0;
            top->clk = 0; top->eval();
            // requests seen in this clock
            if (iack) i_act = false;
            if (top->i_req) {
                uint32_t a = (uint32_t)top->i_addr << 2;
                if (!i_act || a != i_cur) { i_act = true; i_cur = a; i_left = waits ? rnd() % (waits + 1) : 0; }
                else if (i_left > 0) i_left--;
                if (iack) { i_act = true; i_cur = a; i_left = waits ? rnd() % (waits + 1) : 0; }
            } else i_act = false;
            if (dack || !top->d_req) d_act = false;
            else if (!d_act) { d_act = true; d_left = waits ? rnd() % (waits + 1) : 0; }
            else if (d_left > 0) d_left--;
            if (verbose)
                printf("%4d ua=%03x ph=%d av=%d ex=%d first=%d uw=%018llx ird=%04x%c spc=%08x q=%x mar=%08x din=%08x%c dreq=%d we=%d opa=%08x opb=%08x sr=%04x\n",
                       cyc, (unsigned)R(ua_r), (int)R(ph), (int)R(av), (int)R(ex), (int)R(first),
                       (unsigned long long)(R(uw)[0] | ((unsigned long long)R(uw)[1] << 32)),
                       (unsigned)R(ird), R(ird_v) ? ' ' : '?', (unsigned)R(spc) << 1, (unsigned)R(rv), (unsigned)R(mar),
                       (unsigned)R(din), R(din_v) ? ' ' : '?', (int)top->d_req, (int)top->d_we,
                       (unsigned)R(opa), (unsigned)R(opb), (unsigned)R(sr_now));
            top->clk = 1; top->eval();
            if (top->reset_out) reset_seen = true;
            if (!loaded && R(fen)) { load_state(top, r); loaded = true; }
            if (top->dbg_insn) {
                insns++;
                if (insns == 1) first_pc = top->dbg_pc;
                if (insns == (irq_acc ? 1 : 2)) {
                    next_pc = top->dbg_pc; done = true;
                    // a write that the instruction started is still on the port
                    if (top->d_req && top->d_we) {
                        int s2 = top->d_size == 0 ? 1 : top->d_size == 1 ? 2 : top->d_size == 3 ? 3 : 4;
                        wr(top->d_addr, s2, top->d_wdata);
                        if (is_cas) acc.push_back(1 | (top->d_rmw ? 2 : 0));
                        if (is_bf) bfacc.push_back({true, {top->d_addr, s2}});
                    } else if (top->d_rmw) fcwhy = " rmw-output-left-high";
                }
            }
            // STOP: the record ends in the stopped state when nothing follows for a while
            if (loaded && R(stopped) && R(idle)) {
                if (++stop_clocks == 40) { stopped = true; done = true; next_pc = (uint32_t)R(spc) << 1; }
            } else stop_clocks = 0;
        }
        clocks += cyc;
        if (!done) timeout = true;
        if (classify) {
            printf("%s %d %d%s%s%s\n", r.name.c_str(), first_vec, last_vec, stopped ? " stopped" : "",
                   reset_seen ? " reset" : "", timeout ? " timeout" : "");
            n_run++;
            continue;
        }

        // compare
        std::string why;
        char buf[256];
        if (timeout) why += " timeout";
        else {
            if (!irq_acc && first_pc != r.pc) { snprintf(buf, sizeof buf, " start-pc=%08x", first_pc); why += buf; }
            if (last_vec != r.exc) { snprintf(buf, sizeof buf, " exception=%d(exp %d)", last_vec, r.exc); why += buf; }
            if (stopped != r.stopped) why += stopped ? " stopped" : " not-stopped";
            if (bad_iack) why += " bad-interrupt-acknowledge";
            // an instruction with a PC-relative operand that takes no exception: its reads are
            // program space (operand and pointer), apart from the pointer of MOVE's destination
            if (src_pc && r.exc == -1 && !irq_acc && n_data != (dst_ind ? 1 : 0)) fcwhy = " data-space-read";
            if (src_pc && r.exc == -1 && !irq_acc && nm.compare(0, 3, "lea") && nm.compare(0, 3, "pea") && nm.compare(0, 3, "jmp")
                && nm.compare(0, 3, "jsr") && n_prog == 0) fcwhy = " no-program-space-read";
            if (is_cas) {
                // pointer reads without the output; then the operand read (two for CAS2) with it,
                // followed by no write or as many writes with it; nothing with it after that
                size_t i = 0, nr = 0, nw = 0;
                while (i < acc.size() && acc[i] == 0) i++;
                while (i < acc.size() && acc[i] == 2) i++, nr++;
                while (i < acc.size() && acc[i] == 3) i++, nw++;
                while (i < acc.size() && !(acc[i] & 2)) i++;
                bool before = first_vec == 4 || first_vec == 8 || irq_acc;      // the instruction did not execute
                if (i != acc.size() || (nw != 0 && nw != nr) || nr != (before ? 0u : is_cas2 ? 2u : 1u))
                    fcwhy = " rmw-output";
            }
            if (is_bf && r.exc == -1 && !irq_acc) {
                // A bit-field instruction touches the bytes that hold a part of the field and no
                // others: one access of 1 to 4 bytes, and one more of a single byte for a fifth.
                // A memory indirect mode reads its pointer before that.
                uint32_t ext = (init8(r.pc + 2) << 8) | init8(r.pc + 3);
                uint32_t off = (ext & 0x800) ? r.regs[(ext >> 6) & 7] : (ext >> 6) & 31;
                uint32_t wid = (ext & 0x20) ? (r.regs[ext & 7] & 31) : (ext & 31);
                if (!wid) wid = 32;
                int nb = ((off & 7) + wid + 7) >> 3, first = nb > 4 ? 4 : nb;
                bool reg = modes == "dn", ind = modes.find("ixpre") != std::string::npos ||
                     modes.find("ixpost") != std::string::npos || modes.find("ixind") != std::string::npos;
                bool modifies = !nm.compare(0, 5, "bfchg") || !nm.compare(0, 5, "bfclr") || !nm.compare(0, 5, "bfset") || !nm.compare(0, 5, "bfins");
                std::vector<std::pair<uint32_t, int>> rds, wrs;
                for (auto &a : bfacc) (a.first ? wrs : rds).push_back(a.second);
                size_t ptr = ind ? 1 : 0, nr = reg ? 0 : (nb > 4 ? 2 : 1);
                bool ok = rds.size() == ptr + nr && wrs.size() == (modifies ? nr : 0);
                if (ok && nr) {
                    uint32_t a0 = rds[ptr].first;
                    ok = rds[ptr].second == first && (nr == 1 || (rds[ptr + 1].first == a0 + 4 && rds[ptr + 1].second == 1));
                    for (auto &w : wrs) ok = ok && ((w.first == a0 && w.second == first) || (nr == 2 && w.first == a0 + 4 && w.second == 1));
                    if (wrs.size() == 2 && wrs[0].first == wrs[1].first) ok = false;
                }
                if (!ok) fcwhy = " bit-field-accesses";
            }
            why += fcwhy;
            for (int i = 0; i < 25; i++) {
                uint32_t exp = r.regs[i]; auto it = r.fin.find(i); if (it != r.fin.end()) exp = it->second;
                uint32_t got = get_state(top, i, next_pc);
                uint32_t mask = 0xFFFFFFFFu;
                if (i == 18) mask = 0xFFFF & ~r.undef;
                if (i == 23) mask = 3;
                if ((exp ^ got) & mask) { snprintf(buf, sizeof buf, " %s=%0*x(exp %0*x)", RN[i], i == 18 ? 4 : 8, got, i == 18 ? 4 : 8, exp); why += buf; }
            }
            std::unordered_map<uint32_t, uint8_t> expw;
            for (auto &w : r.writes) for (size_t b = 0; b < w.second.size(); b++) expw[w.first + b] = w.second[b];
            int shown = 0;
            for (auto &e : expw) {
                uint8_t got = rd8(e.first), exp = e.second;
                bool um = false; for (uint32_t a : r.undef_mem) if (a == e.first) um = true;
                if ((got ^ exp) & (um ? ~r.undef : 0xFF)) {
                    if (shown++ < 4) { snprintf(buf, sizeof buf, " [%08x]=%02x(exp %02x)", e.first, got, exp); why += buf; }
                }
            }
            for (auto &m : g_mem) if (!expw.count(m.first) && m.second != init8(m.first)) {
                if (shown++ < 4) { snprintf(buf, sizeof buf, " [%08x]=%02x(exp unchanged %02x)", m.first, m.second, init8(m.first)); why += buf; }
            }
            if (r.reset != reset_seen) why += " reset-output";
        }
        std::string g = r.name.substr(0, r.name.find_first_of(":#"));
        size_t plus = g.find('+'); if (plus != std::string::npos) g = g.substr(plus + 1);
        n_run++; groups[g].first++;
        if (r.known) n_k++;
        if (!why.empty()) {
            n_fail++; groups[g].second++;
            if (r.known) n_kfail++;
            if (n_fail <= show) printf("FAIL %s:%s\n", r.name.c_str(), why.c_str());
        }
    }
    int gf = 0;
    for (auto &g : groups) if (g.second.second) {
        if (!gf++) printf("failing groups:");
        printf(" %s(%d/%d)", g.first.c_str(), g.second.second, g.second.first);
    }
    if (gf) printf("\n");
    printf("records run %ld, passed %ld, failed %ld (K records: %ld run, %ld failed); %d of %zu instruction groups fail; %.1f clocks per record; waits 0-%d\n",
           n_run, n_run - n_fail, n_fail, n_k, n_kfail, gf, groups.size(), n_run ? (double)clocks / n_run : 0.0, waits);
    delete top;
    return n_fail ? 1 : 0;
}
