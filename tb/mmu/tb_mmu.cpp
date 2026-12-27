// tb/mmu/tb_mmu.cpp: the unit bench of the MMU block (docs/MMU_SPEC.md 13.2; row A20, session S4).
//
// The block alone (rtl/mmu/cr_mmu.v), driven from the vector files of tests/mmu/vec/ as
// tools/mmu/check_vectors.py reads them: a memory of zeros with the `mem` lines in it, a fresh block for every
// `new`, every step made on the block's ports and its answer compared with the reference model's, which the
// file has behind "->".
//
// The bench plays both sides:
//   - the core: the two memory ports with the timing of docs/INTERFACE.md and the control port (k_*);
//   - the adapter: a memory behind the physical ports, with a random number of wait clocks for every access
//     (-w N: 0 to N), and the rules a real adapter relies on checked on every access ("protocol": a request
//     is stable until it is answered, the data port's request is low for a clock after its answer, a search's
//     own access is an aligned long word with function code 5).
// A translation (`xl`) is asked as a one-byte access that the memory does not carry out; a read of program
// space goes over the instruction port every second time, and there the bench first shows other addresses as
// guessed fetches and changes its mind in the middle, as the core does: no answer for an address the core
// no longer shows may arrive.
//
// Steps that are not the block's are counted and not asked: `dec` (the decode of line F: the core, session
// S3), `cacr` (MOVEC: the core) and `frame` (the bus error frame: the core, sessions S6 and S7).
//
// Usage: tb_mmu [-w N] [-s SEED] [-i PERCENT] [-v] files...   exit status 1 if a block fails
//        tb_mmu [-w N] [-s SEED] [-r] -x CLOCKS               the traffic test (below); -r: its random part alone
//                 -p: the adapter answers as the caches do in the faster form; -u: user and supervisor have different
//                 mappings (S9f); -c N: checks of the marks switched off (1 the look into the block, 2 the model's)
#include "Vcr_mmu.h"
#include "verilated.h"
#include "Vcr_mmu___024root.h"      // (one look at the block's state, in the traffic test: see there)
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <map>
#include <string>
#include <vector>
#include <sstream>

typedef uint32_t u32;
typedef uint64_t u64;

static Vcr_mmu *top;
static std::map<u32, u32> mem;
static u32 berr_lo = 0, berr_hi = 0;
static int maxwait = 3;
static int ishare = 50;       // per cent of the translations of program space that go over the instruction port
static u64 rngs = 88172645463325252ULL;
static u32 rnd() { rngs ^= rngs << 13; rngs ^= rngs >> 7; rngs ^= rngs << 17; return (u32)(rngs >> 11); }
static long clocks = 0, protocol = 0, searches_acc = 0;
static std::string proto_first;

static u32 rd32(u32 a) { auto it = mem.find(a & ~3u); return it == mem.end() ? 0 : it->second; }
static void wr32(u32 a, u32 v) { mem[a & ~3u] = v; }
static u32 rd8(u32 a) { return (rd32(a) >> (8 * (3 - (a & 3)))) & 0xFF; }
static void wr8(u32 a, u32 v) { int sh = 8 * (3 - (a & 3)); wr32(a, (rd32(a) & ~(0xFFu << sh)) | ((v & 0xFF) << sh)); }
static bool is_berr(u32 a) { return a >= berr_lo && a < berr_hi; }
static void proto(const char *what) { protocol++; if (proto_first.empty()) proto_first = what; }

// ---- the adapter's side -------------------------------------------------------------------------------------------
struct Obs {            // what is on the block's outputs in a clock
    bool ci_ack, ci_berr, cd_ack, cd_berr, k_done, k_inv, ai_req, ad_req, ad_we, ad_walk, ad_rmw;
    u32 cd_part, cd_rdata, cd_pdata, k_a, k_aw, ai_addr, ad_addr, ad_size, ad_wdata, ad_fc;
};
static Obs o;
static bool xl_mode = false;            // the core's own access is not carried out (a translation is asked)
static bool d_seen = false, d_gap = false;
static int d_wait = 0;
static u32 d_key[6];
static u32 own_addr[2]; static int own_n = 0;     // the physical addresses of the core's own accesses of this step
static bool i_seen = false; static u32 i_cur = 0; static int i_wait = 0;
static u32 i_ack_addr = 0;              // the address the adapter's acknowledge of this clock answers
static bool i_acked = false;
// (S9) The faster form (docs/MMU_SPEC.md 12.5): with -p the adapter of this bench answers as the two caches do.  It
// keeps the marks the block allows (pd_fl, pi_fl: a line of 16 bytes and its address space, with the function code
// that made it), drops them all at x_chg, and answers some of the reads and fetches the block shows it before
// their translation (pd_req, pi_req) from a mark: a read two clocks after its first clock, a fetch one clock
// after, both with what is at the core's own address.  The traffic test then holds these answers to its model
// as any other.  The block's own rules are checked here as they stand in 12.5.
static bool pk_mode = false;
static std::map<u64, u32> pk_dm, pk_im;
static int dpk = 0; static u32 dpk_addr = 0, dpk_nb = 0;
static bool pk_cwq = false, pk_pend = false; static u32 pk_pa = 0, pk_pf = 0;
static long n_dpk = 0, n_ipk = 0, n_dmk = 0, n_imk = 0, n_pkclr = 0, n_lgo = 0;
static bool lgo_q = false;
// (S9d, O-260) the clock in which the cache's own answer to a read or to a fetch was decided: the answer is on the
// port in the next clock, and the traffic test's model of the entries must know that the block made no look-up for it
static long t_dpk = -1, t_ipk = -1;
// (S9f, O-280 and O-283) A mark's address space is the space of the translation it came from.  The marks of this
// bench are the caches' own: a fetch mark has the space the PORT shows (ai_super), as b64_icache.v takes it, and a
// read's mark the port's function code.  Checked for every mark, in every run with -p:
//   - by a look into the block: the port's space is the one the block looked the address up with (il_super, wfc);
//   - by the traffic test's model: that space's tables map the page onto itself (now, or by an entry the model
//     still allows).  The verdict waits one clock: a mark made in the clock before x_chg goes with it.
// With -u the traffic test's mapping depends on the supervisor bit (two trees, SRE), and a fetch mark is made in
// every clock in which a request of the block's own stands with pi_fl, as the instruction cache may (its recent
// lines take the mark from any clock of the request, answered or not).  -c N switches checks off, to show what
// each is worth: 1 the look into the block, 2 the model's verdict.
static bool x_sre = false;
static int mk_off = 0;
static long n_mk_su = 0, n_mk_us = 0, n_dmk_bad = 0;       // marks for another space: looked up as supervisor, as user; data
static bool (*mk_model)(u32 la, u32 fc) = nullptr;
static bool mk_bad = false; static std::string mk_what;
static void mk_note(u32 la, u32 fc, const char *what) {
    if (mk_model && !mk_model(la, fc) && !mk_bad) { mk_bad = true; mk_what = what; }
}

static void sample() {
    o.ci_ack = top->ci_ack; o.ci_berr = top->ci_berr; o.cd_ack = top->cd_ack; o.cd_berr = top->cd_berr;
    o.k_done = top->k_done; o.k_inv = top->k_inv; o.ai_req = top->ai_req; o.ad_req = top->ad_req;
    o.ad_we = top->ad_we; o.ad_walk = top->ad_walk; o.ad_rmw = top->ad_rmw;
    o.cd_part = top->cd_part; o.cd_rdata = top->cd_rdata; o.cd_pdata = top->cd_pdata; o.k_a = top->k_a; o.k_aw = top->k_aw;
    o.ai_addr = top->ai_addr; o.ad_addr = top->ad_addr; o.ad_size = top->ad_size; o.ad_wdata = top->ad_wdata;
    o.ad_fc = top->ad_fc;
}

// One clock: the outputs are sampled, the adapter decides its answers of the next clock, the edge is made.
static void cycle() {
    top->clk = 0; top->eval();
    sample();
    if ((o.cd_ack || o.cd_berr) && !top->cd_req) proto("an answer on the core's data port with no request");
    bool d_ans = top->ad_ack || top->ad_berr;           // the answer that is on the port in this clock
    bool nack = false, nberr = false; u32 nrdata = top->ad_rdata;
    bool niack = false, niberr = false;
    if (mk_bad) { if (!top->x_chg && !(mk_off & 2)) proto(mk_what.c_str()); mk_bad = false; }
    // the data port
    if (d_gap) { if (o.ad_req) proto("the data port's request is not low after its answer"); d_gap = false; }
    else if (d_ans) { d_seen = false; d_gap = true; }
    else if (o.ad_req) {
        u32 key[6] = {o.ad_addr, o.ad_size, (u32)o.ad_we, o.ad_fc, o.ad_we ? o.ad_wdata : 0, (u32)o.ad_walk};
        if (!d_seen) {
            d_seen = true; d_wait = maxwait ? rnd() % (maxwait + 1) : 0; memcpy(d_key, key, sizeof key);
            if (o.ad_walk && (o.ad_fc != 5 || o.ad_size != 2 || (o.ad_addr & 3) || o.ad_rmw))
                proto("a search's own access is not an aligned long word with function code 5");
            if (!o.ad_walk && own_n < 2) own_addr[own_n++] = o.ad_addr;
            if (o.ad_walk) searches_acc++;
        } else if (memcmp(d_key, key, sizeof key)) proto("the data port's request changed before its answer");
        if (d_wait) d_wait--;
        else {
            int nb = o.ad_size == 0 ? 1 : o.ad_size == 1 ? 2 : o.ad_size == 2 ? 4 : 3;
            bool own = !o.ad_walk;
            if (own && xl_mode) nack = true;
            else if (is_berr(o.ad_addr)) nberr = true;
            else {
                nack = true;
                if (o.ad_we) for (int i = 0; i < nb; i++) wr8(o.ad_addr + i, o.ad_wdata >> (8 * (nb - 1 - i)));
                else { u32 v = 0; for (int i = 0; i < nb; i++) v = (v << 8) | rd8(o.ad_addr + i);
                       nrdata = v | (nb < 4 ? (rnd() << (8 * nb)) : 0); }     // the upper bytes are not to be used
            }
        }
    }
    // the instruction port: an acknowledge in clock n answers the address of clock n-1, and only a request
    if (o.ai_req && !top->ai_ack) {
        if (!i_seen || i_cur != o.ai_addr) { i_seen = true; i_cur = o.ai_addr; i_wait = maxwait ? rnd() % (maxwait + 1) : 0; }
        if (i_wait) i_wait--;
        else {
            niack = true; niberr = is_berr(i_cur << 2) && !xl_mode; i_ack_addr = i_cur; i_seen = false;
            if (pk_mode && top->pi_fl && !niberr) {         // the fetch that is answered is of a page mapped onto itself
                u32 il = top->rootp->cr_mmu__DOT__il_addr;
                if ((i_cur >> 6) != (il >> 6)) proto("pi_fl with a fetch whose page is not mapped onto itself");
                if (!x_sre) { pk_im[((u64)(i_cur >> 2) << 1) | (top->ai_super ? 1 : 0)] = 1; n_imk++; }
            }
        }
    } else i_seen = false;
    if (pk_mode && o.ai_req && top->pi_fl) {                // (S9f) a mark may be made in this clock: for which space?
        bool isp = top->rootp->cr_mmu__DOT__il_super, psp = top->ai_super;
        if (psp != isp) {
            (isp ? n_mk_su : n_mk_us)++;
            if (!(mk_off & 1)) proto(isp ? "a fetch mark for user from a translation of supervisor program space"
                                         : "a fetch mark for supervisor from a translation of user program space");
        }
        mk_note(o.ai_addr << 2, psp ? 6 : 2, psp ? "a fetch mark for supervisor of a page that the supervisor's tables do not map onto itself"
                                                 : "a fetch mark for user of a page that the user's tables do not map onto itself");
        if (x_sre) { u64 k = ((u64)(o.ai_addr >> 2) << 1) | (psp ? 1 : 0); if (!pk_im.count(k)) { pk_im[k] = 1; n_imk++; } }
    }
    if (pk_mode) {
        // the rules of 12.5 as the block must keep them
        if (top->pd_req && (top->cd_we || top->cd_rmw || !top->cd_req)) proto("pd_req with something that is not a read of the core");
        if (top->pd_req && top->x_chg) proto("pd_req in the clock of x_chg");
        if (top->pi_req && top->x_chg) proto("pi_req in the clock of x_chg");
        if (top->pi_req && o.k_done) proto("pi_req while a command is being carried out (the clock of k_done)");
        if (top->pi_req && pk_cwq) proto("pi_req while a write of the core is inside the block");
        if (top->pi_req && o.ai_req) proto("pi_req beside a request of the block's own");
        if (top->pd_fl && o.ad_req && !o.ad_walk && (o.ad_addr >> 8) != (top->cd_addr >> 8)) proto("pd_fl with an access whose page is not mapped onto itself");
        pk_cwq = top->cd_req && top->cd_we;
        // a mark from a read of the block's own that is answered in this clock (the clock in which the data cache looks)
        if (top->pd_go && !lgo_q) n_lgo++;
        if (top->pd_go && o.ad_req && (o.ad_walk || o.ad_addr != top->cd_addr)) proto("pd_go with an access that is not the core's own as it is");
        lgo_q = top->pd_go;
        // (P1) and from a read of one of the block's last pages, which the data cache marks as well
        if (pk_pend && top->ad_ack && (top->pd_fl || top->pd_go)) {
            pk_dm[((u64)(pk_pa >> 4) << 2) | ((pk_pf >> 1) & 2) | (pk_pf & 1)] = pk_pf; n_dmk++;
            if (pk_pf != top->rootp->cr_mmu__DOT__wfc) {    // (S9f) the port's function code is the one the block looked up
                n_dmk_bad++;
                if (!(mk_off & 1)) proto("a read's mark under another function code than its translation's");
            }
            mk_note(pk_pa, pk_pf, "a read's mark of a page that its address space's tables do not map onto itself");
        }
        pk_pend = nack && o.ad_req && !o.ad_we && !o.ad_walk;
        if (pk_pend) { pk_pa = o.ad_addr; pk_pf = o.ad_fc; }
        // the answer to a read shown a clock ago
        if (dpk) {
            // (P1, 12.5.3) but for a read of one of the block's last pages: the core's own request stands from the
            // second clock on, with the core's address, and the cache answers it as it would have without it
            if (o.ad_req && !top->pd_go) proto("a request of the block's own beside a read that the cache answers");
            if (o.ad_req && o.ad_addr != dpk_addr) proto("the request beside a read that the cache answers is not at the core's address");
            nack = true; u32 v = 0; for (u32 i = 0; i < dpk_nb; i++) v = (v << 8) | rd8(dpk_addr + i);
            nrdata = v | (dpk_nb < 4 ? (rnd() << (8 * dpk_nb)) : 0); dpk = 0; t_dpk = clocks;
        } else if (top->pd_req && !top->x_chg) {
            u32 a = top->cd_addr, fc = top->cd_fc; dpk_nb = top->cd_size == 0 ? 1 : top->cd_size == 1 ? 2 : top->cd_size == 2 ? 4 : 3;
            auto it = pk_dm.find(((u64)(a >> 4) << 2) | ((fc >> 1) & 2) | (fc & 1));
            if (it != pk_dm.end() && (a & 15) + dpk_nb <= 16 && rnd() % 8) {
                if (it->second != fc) proto("a read that is not translated is shown to the cache under a function code whose mark is another's");
                dpk = 1; dpk_addr = a; n_dpk++; if (own_n < 2) own_addr[own_n++] = a;
            }
        }
        // the answer to a fetch shown in this clock
        if (top->pi_req && !top->x_chg && !niack) {
            u32 a = top->ci_addr;
            if (pk_im.count(((u64)(a >> 2) << 1) | (top->ci_super ? 1 : 0)) && rnd() % 8) { niack = true; niberr = false; i_ack_addr = a; i_seen = false; n_ipk++; t_ipk = clocks; }
        }
        if (top->x_chg) { pk_dm.clear(); pk_im.clear(); n_pkclr++; }
    }
    i_acked = false;
    top->clk = 1; top->eval();
    top->ad_ack = nack; top->ad_berr = nberr; top->ad_rdata = nrdata;
    top->ai_ack = niack; top->ai_berr = niberr; i_acked = niack;
    clocks++;
}
static void settle() { top->clk = 0; top->eval(); sample(); }
static void idle(int n) { for (int i = 0; i < n; i++) cycle(); }

static void fresh() {
    if (top) { top->final(); delete top; }
    top = new Vcr_mmu;
    mem.clear(); berr_lo = berr_hi = 0;
    d_seen = d_gap = false; i_seen = false; i_acked = false;
    top->rst = 1; cycle(); cycle(); top->rst = 0;
    idle(1 + rnd() % 3);
}

// ---- the core's side ------------------------------------------------------------------------------------------------
static const int LIMIT = 20000;
static bool timed_out = false;

static void command(int op, int reg, bool fd, bool wr, u32 fc, u32 mask, u32 level, u32 addr, u64 wdata) {
    top->k_req = 1; top->k_op = op; top->k_reg = reg; top->k_fd = fd; top->k_wr = wr; top->k_fc = fc; top->k_mask = mask;
    top->k_level = level; top->k_addr = addr; top->k_wdata = wdata;
    for (int i = 0; i < LIMIT; i++) { cycle(); settle(); if (o.k_done) break; if (i == LIMIT - 1) timed_out = true; }
    bool inv = o.k_inv; u32 a = o.k_a, aw = o.k_aw;
    cycle(); top->k_req = 0; cycle();
    o.k_inv = inv; o.k_a = a; o.k_aw = aw;
    idle(rnd() % 2);
}
static u64 getreg(int reg) { top->k_reg = reg; top->clk = 0; top->eval(); return top->k_rdata; }
static int regno(const std::string &r) {
    return r == "tc" ? 0 : r == "mmusr" ? 1 : r == "srp" ? 2 : r == "crp" ? 3 : r == "tt0" ? 4 : 5;
}

struct DRes { bool berr; u32 part, rdata, pdata; };
static DRes daccess(bool we, u32 addr, int size, u32 wdata, u32 fc, bool rmw) {
    own_n = 0;
    top->cd_req = 1; top->cd_we = we; top->cd_addr = addr; top->cd_size = size == 1 ? 0 : size == 2 ? 1 : size == 4 ? 2 : 3;
    top->cd_wdata = wdata; top->cd_fc = fc; top->cd_rmw = rmw;
    DRes r = {false, 0, 0, 0};
    cycle();                                            // the request's first clock: no answer is taken in it
    for (int i = 0; i < LIMIT; i++) {
        settle();
        if (o.cd_ack || o.cd_berr) { r.berr = o.cd_berr; r.part = o.cd_part; r.rdata = o.cd_rdata; r.pdata = o.cd_pdata; break; }
        cycle();
        if (i == LIMIT - 1) timed_out = true;
    }
    cycle(); top->cd_req = 0; top->cd_rmw = 0;
    idle(1 + rnd() % 2);
    return r;
}

// A fetch: returns 0 ok (phys is the address the adapter answered), 1 a bus error.  Before the real address the
// core shows up to three others as guesses and may show the real one for a while and leave it again.
static std::vector<u32> seen_pages;
static int ifetch(u32 la, bool super, u32 &phys, bool &stale) {
    stale = false;
    bool only_guesses = true; long s0 = searches_acc;
    int decoys = rnd() % 4;
    for (int d = 0; d <= decoys; d++) {
        bool real = d == decoys;
        if (real && only_guesses && searches_acc != s0) proto("a guessed fetch was searched for");
        u32 a = la;
        bool spec = false, came_true = false;
        if (!real) {
            if (rnd() & 1) {                           // a guess: a page seen before, or one near it (it may have no entry)
                a = seen_pages.empty() ? rnd() : seen_pages[rnd() % seen_pages.size()] + (rnd() & 0xFC);
                if (rnd() & 1) a += ((rnd() % 129) - 64) << 8;
                // (S5) one guess in four is the address the program then fetches: the guess that comes true, with
                // no clock between.  The block must not answer the program's fetch with the refusal of the guess
                if (rnd() % 4 == 0) { a = la; came_true = true; }
                spec = true;
            } else { spec = false; only_guesses = false; }   // the real address, shown for a while and left again
        }
        top->ci_req = 1; top->ci_addr = a >> 2; top->ci_super = super; top->ci_spec = spec;
        int hold = real ? LIMIT : 1 + rnd() % 6;
        cycle();                                        // the clock in which the address first appears: an answer is ignored
        for (int i = 0; i < hold; i++) {
            settle();
            if (o.ci_ack) {
                if (real || !spec) {                    // an answer for the real address, also in a visit that will be left
                    bool mmu_flt = o.ci_berr && !i_acked;
                    if (!mmu_flt && !i_acked) stale = true;
                    if (!mmu_flt && !o.ci_berr) { phys = (i_ack_addr << 2) | (la & 3); }
                    if (real) {
                        int r = o.ci_berr ? 1 : 0;
                        cycle(); top->ci_req = 0; top->ci_spec = 0; idle(1 + rnd() % 2);
                        return r;
                    }
                }
                break;                                  // the core would go on to its next address
            }
            cycle();
            if (real && i == hold - 1) timed_out = true;
        }
        if (!real && !came_true && (rnd() & 1)) { cycle(); top->ci_req = 0; cycle(); }
    }
    top->ci_req = 0;
    return 1;
}

// ---- the vectors ------------------------------------------------------------------------------------------------------
static std::string hex(u64 v) { char b[32]; snprintf(b, sizeof b, "%llX", (unsigned long long)v); return b; }
static std::string hex4(u32 v) { char b[32]; snprintf(b, sizeof b, "%04X", v); return b; }
static long n_iport = 0, n_stale = 0;

// Runs one step; returns the tokens the file has behind "->" ("" if the step has no answer, "-" if it is not the block's).
static std::string step(std::vector<std::string> &t) {
    auto h = [&](int i) { return (u32)strtoul(t[i].c_str(), 0, 16); };
    const std::string &op = t[0];
    if (op == "mem" || op == "poke") { wr32(h(1), h(2)); return ""; }
    if (op == "berr") { berr_lo = h(1); berr_hi = h(2); return ""; }
    if (op == "reg") {
        command(0, regno(t[1]), t[4] == "1", false, 0, 0, 0, 0, ((u64)h(2) << 32) | h(3));
        return o.k_inv ? "1" : "0";
    }
    if (op == "get") { u64 v = getreg(regno(t[1])); return hex(v >> 32) + " " + hex(v & 0xFFFFFFFFu); }
    if (op == "ptest") {
        command(5, 0, false, t[1] == "w", h(2), 0, atoi(t[4].c_str()), h(3), 0);
        u32 a1 = o.k_a; bool lev0 = atoi(t[4].c_str()) == 0;
        // k_aw: the address register is written.  Level 0 has no register (k_aw must be low, k_a 0); "-": not written.
        std::string as = lev0 ? (o.k_aw ? "written-at-level-0" : hex(a1)) : (o.k_aw ? hex(a1) : "-");
        return hex4((u32)(getreg(1) >> 32)) + " " + as;
    }
    if (op == "pload") { command(4, 0, false, t[1] == "w", h(2), 0, 0, h(3), 0); return ""; }
    if (op == "pflusha") { command(1, 0, false, false, 0, 0, 0, 0, 0); return ""; }
    if (op == "pflushf") { command(2, 0, false, false, h(1), h(2), 0, 0, 0); return ""; }
    if (op == "pflushe") { command(3, 0, false, false, h(1), h(2), 0, h(3), 0); return ""; }
    if (op == "reset") { top->rst = 1; cycle(); top->rst = 0; idle(rnd() % 3); return ""; }
    if (op == "xl") {
        u32 fc = h(2), la = h(3);
        seen_pages.push_back(la & ~0xFFu);
        xl_mode = true;
        std::string r;
        if (t[1] == "r" && (fc == 2 || fc == 6) && (int)(rnd() % 100) < ishare) {
            u32 phys = 0; bool stale;
            n_iport++;
            int e = ifetch(la, fc == 6, phys, stale);
            if (stale) { n_stale++; proto("an instruction fetch was answered with no answer of the adapter"); }
            r = e ? "berr" : "ok " + hex(phys);
        } else {
            DRes d = daccess(t[1] == "w", la, 1, 0xA5, fc, t[1] == "m");
            if (d.berr) r = "berr";
            else { if (own_n != 1) proto("a translated access was not one access of the adapter"); r = "ok " + hex(own_n ? own_addr[0] : 0); }
            if (d.berr && own_n) proto("an access that the MMU refused reached the adapter");
        }
        xl_mode = false;
        return r;
    }
    if (op == "acc") {
        bool we = t[1][t[1].size() - 1] == 'w', rmw = t[1][0] == 'm';
        u32 fc = h(2), la = h(3); int size = atoi(t[4].c_str()); u32 v = h(5);
        u32 mask = size == 4 ? 0xFFFFFFFFu : (1u << (8 * size)) - 1;
        DRes d = daccess(we, la, size, v | (size < 4 ? rnd() << (8 * size) : 0), fc, rmw);
        if (d.berr) {
            int left = size - d.part;
            u32 got = (we || !d.part) ? 0 : (((d.pdata << 8) >> (8 * left)) & ((1u << (8 * d.part)) - 1));
            return "berr " + hex(la + d.part) + " " + std::to_string(left) + " " + std::to_string(d.part) + " " + hex(got);
        }
        return "ok " + hex(we ? 0 : d.rdata & mask);
    }
    if (op == "chk") return rd32(h(1)) == h(2) ? "" : "!" + hex(rd32(h(1)));
    if (op == "dec" || op == "frame" || op == "cacr") return "-";
    return "?";
}

// ---- the traffic test (-x CLOCKS) -------------------------------------------------------------------------------------
// What the vectors cannot ask, because they make one step at a time: both ports and the control port busy at once,
// as the core is.  A fixed mapping (4 KB pages, two levels; some pages invalid, some write-protected; TT0 makes
// $40xxxxxx transparent), fetches that change their address at any time, data accesses of every size and place
// (also over a page's end and over the end of the transparent 16 MB), and commands between them: PFLUSHA (often
// enough for the generation counter to wrap), PFLUSH with an address (also of a page whose descriptor was just
// changed: then under every function code, and sometimes with a PLOAD behind it), PLOAD, PTEST, and PMOVE to TC that turns
// translation off and on.  Checked: every answer the core gets on the instruction port is the adapter's answer
// for the translation of the address the core shows; every data access reaches the right physical bytes or
// faults as it must, with the right count of bytes done; the memory at the end; PTEST's MMUSR; no rule of the
// ports is broken; nothing hangs.
static long xclocks = 0;
static bool x_ronly = false;           // -r: the random part alone, without the directed checks in front of it
static bool x_on;                       // TC's E as the core has set it
static std::map<u32, unsigned char> shadow;
static bool x_tt(u32 la) { return (la >> 24) == 0x40; }
static std::vector<bool> x_alt(4096, false);       // the page has been mapped to its second place
static bool x_old_on; static u32 x_old_p = ~0u;      // the mapping before the command that is on its way
// (S9) every third page is mapped onto itself in its first place: the faster form's marks are for such pages only
// (S9f, O-283) with -u the supervisor has a tree of its own (SRE): other pages are mapped onto themselves (every
// third, one further on), other pages are invalid and write-protected, and the other pages lie elsewhere.  A page
// is moved to its second place in both trees at once.
static u32 x_ppage(u32 p, bool alt, bool sup = false) {
    if (x_sre && sup) return alt ? 0x04000000u + (p << 12) : p % 3 == 1 ? p << 12 : 0x03000000u + ((p ^ 0x3C3) << 12);
    return alt ? 0x02000000u + (p << 12) : p % 3 == 0 ? p << 12 : 0x01000000u + ((p ^ 0x5A5) << 12);
}
static bool x_inv(u32 p, bool sup) { return p % 13 == ((x_sre && sup) ? 7u : 5u); }
static bool x_wp(u32 p, bool sup) { return p % 11 == ((x_sre && sup) ? 6u : 3u); }
static const u32 X_UT = 0x00201000, X_ST = 0x00207000;     // the page tables of the user's tree and of the supervisor's
static u32 x_desc(u32 p, bool alt, bool sup) { return x_inv(p, sup) ? 0 : x_ppage(p, alt, sup) | (x_wp(p, sup) ? 4 : 0) | 1; }
static bool x_xlate(u32 la, bool write, u32 &phys, bool old = false, bool sup = false) {       // false: a bus error
    phys = la;
    if (x_tt(la) || !(old ? x_old_on : x_on)) return true;
    u32 p = la >> 12;
    if (p >= 4096 || x_inv(p, sup) || (write && x_wp(p, sup))) return false;
    phys = x_ppage(p, x_alt[p] != (old && p == x_old_p), sup) + (la & 0xFFF);
    return true;
}
static u32 x_ws[24];                    // (S8) the pages most of the traffic stays on, so that entries are used again and
                                        // a page that was changed is met again before everything has been flushed
static u32 x_addr() {
    u32 r = rnd() % 100, p = r < 60 ? x_ws[rnd() % 24] : rnd() % 4200, off = (rnd() & 3) ? 0xFF0 + (rnd() & 15) : rnd() & 0xFFF;
    if (p >= 0x1FF && p < 0x210) p += 0x100;            // the tables' own pages are left alone (and the page in front: an access may cross into them)
    if (r < 12) return 0x40000000u | ((rnd() & 1) ? 0x00FFFFF0u + (rnd() & 15) : (rnd() & 0x00FFFFFFu));
    return (p << 12) | off;
}
// ---- (S8, O-188) the model of the translation cache's entries -------------------------------------------------------
// What the random part knows about the entries (docs/MMU_SPEC.md section 7; the reference model's `idx512`), without
// following the block clock by clock.  For every (page, function code) it keeps
//   may    which translations an entry for it can hold: bit 0 the page's first place (or an entry of a page that
//          is not mapped), bit 1 its second.  A bit is set from the first clock in which something that can make
//          the entry is on a port (a fetch, a data access, a PLOAD) with the page's mapping of that clock, and all
//          bits fall when a command that removes the entry is done: PFLUSHA, PFLUSH by function code (this design
//          removes everything, D-2), PMOVE to TC without FD, and PFLUSH with an address for the page under the
//          function codes its mask selects.  PLOAD leaves the one translation of its own search.
//   sure   an entry is there (an access of it was answered, or a PLOAD of it is done), and since when.
//          (S9d, O-260) An answer that the cache gave by itself from a mark (-p; docs/MMU_SPEC.md 12.5.2) proves
//          no entry: the block drops its look-up for it and makes none, and the mark outlives the entry when
//          another key has taken the entry's place since (section 7: the mark goes only with x_chg, and a
//          replacement is no x_chg).  Such an answer leaves `sure` and its time as they were: an entry that was
//          certain before stays certain (the answer removes nothing), and one that was not is not made so.
// and for every place of the cache (the model's `_ix`: 9 bits of the page, two of them flipped by function code
// bits 2 and 0) which key was last on a port and when another one was: an entry is taken as still there only if
// no other key of its place was on a port from X_LAG clocks before it was made (a search goes on for a while
// after the core has left its address).
// With it the random part asks three things it could not ask before:
//   - an access is answered by the page's mapping of now, or by one that `may` allows: after a removal that covers
//     the entry nothing but the mapping of now is right, and the program no longer has to flush everything it
//     changes (it now changes a page and flushes it under some function codes, or not at all);
//   - PTEST of level 0 of a key with no `may` bit says "no entry" (I alone): a removal that did not remove;
//   - PTEST of level 0 of a key that is `sure` says what the entry is: a removal that took too much.
struct XEnt { unsigned char may; bool sure; long t; };
struct XPlace { u32 key; long ta, tb; };
static const long X_LAG = 400;
static std::map<u32, XEnt> x_ent;
static std::vector<XPlace> x_place(512, XPlace{~0u, -1000000, -1000000});
static bool x_nomodel = false;          // -m: the model's two PTEST checks are not made (to show what they are worth)
static u32 x_key(u32 la, u32 fc) { return ((la >> 12) << 3) | fc; }
static u32 x_ix(u32 key) { return ((key >> 3) & 511) ^ (((key >> 2) & 1) << 8) ^ ((key & 1) << 7); }
static int x_cur(u32 pg) { return pg < 4096 && x_alt[pg] ? 1 : 0; }
static void x_mark(u32 la, u32 fc) {    // something that can make the entry is on a port in this clock
    u32 k = x_key(la, fc); XPlace &pl = x_place[x_ix(k)];
    if (pl.key != k) { pl.tb = pl.ta; pl.key = k; }
    pl.ta = clocks;
    x_ent[k].may |= 1 << x_cur(la >> 12);
}
static void x_there(u32 la, u32 fc) {   // the entry is there now
    XEnt &e = x_ent[x_key(la, fc)]; e.sure = true; e.t = clocks;
}
static bool x_sure(u32 la, u32 fc) {
    u32 k = x_key(la, fc); auto it = x_ent.find(k);
    if (it == x_ent.end() || !it->second.sure) return false;
    const XPlace &pl = x_place[x_ix(k)];
    return (pl.key == k ? pl.tb : pl.ta) < it->second.t - X_LAG;
}
static unsigned x_may(u32 la, u32 fc) { auto it = x_ent.find(x_key(la, fc)); return it == x_ent.end() ? 0 : it->second.may; }
// the translation with the page at a given place (x_xlate: at the place of now)
static bool x_xl2(u32 la, bool write, u32 &phys, int alt, bool sup = false) {
    phys = la;
    if (x_tt(la) || !x_on) return true;
    u32 p = la >> 12;
    if (p >= 4096 || x_inv(p, sup) || (write && x_wp(p, sup))) return false;
    phys = x_ppage(p, alt != 0, sup) + (la & 0xFFF);
    return true;
}
// (S9f) the model's verdict on a mark: the page is mapped onto itself for this function code, at its place of now
// or at the place of an entry that the model still allows.  (With translation off, or going on, it says nothing.)
static bool x_mk_ok(u32 la, u32 fc) {
    if (x_tt(la) || !x_on) return true;
    u32 p = la >> 12; bool sup = (fc >> 2) & 1;
    if (p >= 4096) return false;
    for (int alt = 0; alt < 2; alt++) {
        if (alt != x_cur(p) && !((x_may(la, fc) >> alt) & 1)) continue;
        u32 ph; if (x_xl2(la, false, ph, alt, sup) && ph == la) return true;
    }
    return false;
}
static int stress() {
    fresh();
    x_ent.clear(); std::fill(x_place.begin(), x_place.end(), XPlace{~0u, -1000000, -1000000});
    for (int i = 0; i < 24; i++) x_ws[i] = rnd() % 4096;
    if (pk_mode) for (int i = 0; i < 24; i += 2) x_ws[i] -= x_ws[i] % 3;     // (S9) half of them pages mapped onto themselves
    if (x_sre) for (int i = 2; i < 24; i += 4) x_ws[i] += x_ws[i] < 4093 ? 1 : -2;      // (S9f) ... half of those for the supervisor
    mk_model = x_mk_ok;
    for (u32 k = 0; k < 4; k++) {
        wr32(0x00200000 + 4 * k, (0x00201000 + k * 0x1000) | 2);
        for (u32 j = 0; j < 1024; j++) {
            u32 p = k * 1024 + j;
            wr32(0x00201000 + k * 0x1000 + 4 * j, p % 13 == 5 ? 0 : x_ppage(p, false) | (p % 11 == 3 ? 4 : 0) | 1);
        }
    }
    if (x_sre) for (u32 k = 0; k < 4; k++) {            // (S9f) the supervisor's tree
        wr32(0x00206000 + 4 * k, (X_ST + k * 0x1000) | 2);
        for (u32 j = 0; j < 1024; j++) wr32(X_ST + 4 * (k * 1024 + j), x_desc(k * 1024 + j, false, true));
    }
    command(0, 3, false, false, 0, 0, 0, 0, 0x7FFF000200200000ULL);
    command(0, 4, false, false, 0, 0, 0, 0, 0x4000810700000000ULL);
    command(0, 0, false, false, 0, 0, 0, 0, 0x80C0AA0000000000ULL);
    x_on = true;
    std::fill(x_alt.begin(), x_alt.end(), false);
    long bad0 = 0; std::string first0;
    if (!x_ronly) {   // PFLUSH with an address removes the entry of that page and leaves another page's entry in the same place
        // of the translation cache (section 7): the vectors have no such pair
        command(4, 0, false, false, 1, 0, 0, 0x00003000, 0);
        command(3, 0, false, false, 1, 7, 0, 0x00003000 + (512u << 12), 0);
        command(5, 0, false, false, 1, 0, 0, 0x00003000, 0);
        if ((u32)(getreg(1) >> 32) & 0x0400) { bad0++; first0 = "PFLUSH with an address removed another page's entry"; }
        // ... and the page's entry under a function code that the mask does not select (O-180: the entry of
        // function code 1 is in another place than the one of function code 5, and is looked at all the same)
        command(3, 0, false, false, 5, 7, 0, 0x00003004, 0);
        command(5, 0, false, false, 1, 0, 0, 0x00003000, 0);
        if ((u32)(getreg(1) >> 32) & 0x0400) { bad0++; first0 = "PFLUSH with an address removed the page's entry of a function code not selected"; }
        command(3, 0, false, false, 5, 3, 0, 0x00003004, 0);       // function codes 1 and 5 (the mask's ones are compared)
        command(5, 0, false, false, 1, 0, 0, 0x00003000, 0);
        if (!((u32)(getreg(1) >> 32) & 0x0400)) { bad0++; first0 = "PFLUSH with an address left the page's entry"; }
        // TC's sum of fields stops at the first index field that is zero, also at the second (4.2): the vectors
        // have the stop at the third and fourth only
        command(0, 0, false, false, 0, 0, 0, 0, 0x80C5F05000000000ULL);
        if (o.k_inv) { bad0++; first0 = "a TC with TIB zero and TIC not zero was refused"; }
        command(0, 0, false, false, 0, 0, 0, 0, 0x80C0AA0000000000ULL);
        {   // A fetch is answered from the entry of its own function code, which has its own place (O-180): the
            // entry of supervisor program (6) is made, the page's descriptor is changed with no flush, and a
            // supervisor fetch must still be answered by the entry.  (A look in the wrong place would only cost
            // a search, and the search's answer is the other one.)
            const u32 R = 0x13;
            command(4, 0, false, false, 6, 0, 0, R << 12, 0);
            wr32(0x00201000 + 4 * R, x_ppage(R, true) | 1);
            top->ci_req = 1; top->ci_addr = (R << 12) >> 2; top->ci_super = 1; top->ci_spec = 0;
            bool id = false;
            for (int t = 0; t < 400 && !id; t++) {
                settle();
                if (t >= 1 && o.ci_ack) {
                    id = true;
                    if (o.ci_berr || !i_acked || i_ack_addr != x_ppage(R, false) >> 2) { bad0++; first0 = "a supervisor fetch was not answered from the entry of its function code"; }
                }
                cycle();
            }
            if (!id) { bad0++; first0 = "a supervisor fetch got no answer"; }
            top->ci_req = 0; top->ci_super = 0; cycle(); settle();
            wr32(0x00201000 + 4 * R, x_ppage(R, false) | 1);
            command(1, 0, false, false, 0, 0, 0, 0, 0);
        }
        // (S9d) The supervisor bit is a part of a fetch's address.  The entry of user program (2) is made, the page's
        // descriptor is changed with no flush, the page is fetched in user state and the supervisor bit alone changes
        // in each of the fetch's first clocks.  An acknowledge in the clock after the change answers the user fetch of
        // the clock before and is not looked at; every later one is the supervisor fetch's, which has no entry: it
        // must be by a search, so by the descriptor as it is now, never by the user entry.
        // (This check leaves the random part of every seed the traffic it was before the check was added, so that
        // a seed kept for its traffic keeps it: the random numbers go on from where they were, and its 15 flushes
        // bring the block's generation number back to its value.)
        u64 rng_keep = rngs;
        for (int delay = 0; delay < 15 && !bad0; delay++) {
            const u32 R = 0x16;
            command(4, 0, false, false, 2, 0, 0, R << 12, 0);
            wr32(0x00201000 + 4 * R, x_ppage(R, true) | 1);
            top->ci_req = 1; top->ci_addr = (R << 12) >> 2; top->ci_super = 0; top->ci_spec = 0;
            bool id = false; int tflip = -1;
            for (int t = 0; t < 400 && !id; t++) {
                settle();
                if (tflip >= 0 && t >= tflip + 2 && o.ci_ack) {
                    id = true;
                    if (o.ci_berr || !i_acked || i_ack_addr != x_ppage(R, true) >> 2) {
                        bad0++; first0 = "a supervisor fetch was answered by the user entry of its page (the supervisor bit changed " + std::to_string(delay + 1) + " clocks after the fetch began)";
                    }
                }
                cycle();
                if (t == delay) { top->ci_super = 1; tflip = t; }
            }
            if (!id) { bad0++; first0 = "a fetch whose supervisor bit changed got no answer"; }
            top->ci_req = 0; top->ci_super = 0; cycle(); settle();
            wr32(0x00201000 + 4 * R, x_ppage(R, false) | 1);
            command(1, 0, false, false, 0, 0, 0, 0, 0);
        }
        rngs = rng_keep;
        // A fetch that starts while the data port or a search has the translation cache waits for it, and is
        // then answered from its own entry: the entry is made, the page's descriptor is changed with no flush
        // (so a search would give another answer than the entry), and a fetch is started in each clock of a
        // data access that needs a search.
        const u32 P = 0x10, Q = 0x11;
        command(4, 0, false, false, 2, 0, 0, P << 12, 0);
        wr32(0x00201000 + 4 * P, x_ppage(P, true) | 1);
        for (int delay = 0; delay < 40 && !bad0; delay++) {
            command(3, 0, false, false, 1, 7, 0, Q << 12, 0);
            top->cd_req = 1; top->cd_we = 0; top->cd_addr = Q << 12; top->cd_size = 2; top->cd_fc = 1; top->cd_rmw = 0;
            bool dd = false, id = false;
            bool iup = delay == 0;
            if (iup) { top->ci_req = 1; top->ci_addr = (P << 12) >> 2; top->ci_super = 0; top->ci_spec = 0; }     // (in the access's first clock)
            for (int t = 0; t < 400 && !(dd && id); t++) {
                bool dclr = false, iclr = false;
                settle();
                if (!dd && t >= 1 && (o.cd_ack || o.cd_berr)) { dd = true; dclr = true; }
                if (!id && iup && t >= delay && t >= 1 && o.ci_ack) {
                    id = true; iclr = true;
                    if (o.ci_berr || !i_acked || i_ack_addr != x_ppage(P, false) >> 2) {
                        bad0++; first0 = "a fetch beside a data access's search was not answered from its entry (started " + std::to_string(delay) + " clocks after)";
                    }
                }
                cycle();
                if (dclr) top->cd_req = 0;
                if (iclr) top->ci_req = 0;
                if (t + 1 == delay) { top->ci_req = 1; top->ci_addr = (P << 12) >> 2; top->ci_super = 0; top->ci_spec = 0; iup = true; }
            }
            if (!(dd && id)) { bad0++; first0 = "a fetch beside a data access got no answer"; }
            cycle(); settle();
        }
        wr32(0x00201000 + 4 * P, x_ppage(P, false) | 1);
        command(1, 0, false, false, 0, 0, 0, 0, 0);
        // No fetch goes on with the translation of before a command: the page has its entry and is being
        // fetched (the adapter may make it wait), its descriptor is changed and PFLUSHA is given.  An answer
        // later than the clock after the command's end is by the new descriptor.
        bool alt = false;
        for (int k = 0; k < 60 && !bad0; k++) {
            int delay = k % 4;
            command(4, 0, false, false, 2, 0, 0, P << 12, 0);
            top->ci_req = 1; top->ci_addr = (P << 12) >> 2; top->ci_super = 0; top->ci_spec = 0;
            bool id = false, kd = false, kup = false; int tdone = 0;
            for (int t = 0; t < 1200 && !(id && kd); t++) {      // (a PFLUSHA can take 512 clocks: section 7's clearing)
                bool iclr = false, kclr = false;
                settle();
                if (kup && !kd && o.k_done) { kd = true; kclr = true; tdone = t; }
                if (!id && t >= 1 && o.ci_ack) {
                    id = true; iclr = true;
                    bool isnew = !o.ci_berr && i_acked && i_ack_addr == x_ppage(P, alt) >> 2;      // (the descriptor as it is now)
                    bool isold = !o.ci_berr && i_acked && i_ack_addr == x_ppage(P, !alt) >> 2;
                    bool either = kup && (!kd || t <= tdone + 1);
                    if (either ? !(isnew || isold) : !isnew) {
                        if (getenv("XDBG")) printf("DBG k %d t %d kup %d kd %d tdone %d berr %d acked %d addr %X alt %d\n", k, t, (int)kup, (int)kd, tdone, (int)o.ci_berr, (int)i_acked, i_ack_addr << 2, (int)alt);
                        bad0++; first0 = "a fetch went on with the translation of before a PFLUSHA";
                    }
                }
                cycle();
                if (iclr) top->ci_req = 0;
                if (kclr) top->k_req = 0;
                if (t == delay && !kup) {
                    alt = !alt; wr32(0x00201000 + 4 * P, x_ppage(P, alt) | 1); kup = true;
                    top->k_req = 1; top->k_op = 1; top->k_reg = 0; top->k_fd = 0; top->k_wr = 0; top->k_fc = 0; top->k_mask = 0;
                    top->k_level = 0; top->k_addr = 0; top->k_wdata = 0;
                }
            }
            if (!(id && kd)) { bad0++; first0 = "a fetch beside a PFLUSHA: no end"; if (getenv("XDBG")) printf("DBG noend k %d id %d kd %d kup %d\n", k, (int)id, (int)kd, (int)kup); }
            top->ci_req = 0; top->k_req = 0; cycle(); settle(); cycle(); settle();
        }
        wr32(0x00201000 + 4 * P, x_ppage(P, false) | 1);
        command(1, 0, false, false, 0, 0, 0, 0, 0);
    }
    // (S9f) the directed checks above have one tree; from here on, with -u, the supervisor has its own
    const u64 TCV = x_sre ? 0x82C0AA0000000000ULL : 0x80C0AA0000000000ULL;
    if (x_sre) {
        command(0, 2, false, false, 0, 0, 0, 0, 0x7FFF000200206000ULL);
        command(0, 0, false, false, 0, 0, 0, 0, TCV);
    }
    long bad = bad0, nfetch = 0, nacc = 0, nflt = 0, ncmd = 0, nsplit = 0; std::string first = first0;
    auto fail = [&](const std::string &w) { bad++; if (first.empty()) first = w + " at clock " + std::to_string(clocks); };
    // the instruction port's driver
    u32 ia = x_addr() & ~3u; bool isup = false; int iage = 0; bool ireq = false; long iwait = 0;
    bool i_either = false;              // a PMOVE to TC is on its way: an answer may be by the old or the new mapping
    // the data port's driver
    int dstate = 0; u32 dla = 0, dval = 0; int dsize = 0; bool dwe = false, drmw = false; int dage = 0, dgap = 0; long dwaitc = 0;
    // the control port's driver
    int kstate = 0, kop = 0; u32 kla = 0; bool knew_on = false, kchain = false; long kwait = 0;
    int kcmd = 0; u32 kfc = 1, kmask = 7; bool kfd = false;     // the command on the port, as it was given
    u32 hot[8]; int nhot = 0;           // addresses of the last pages changed or loaded: commands come back to them
    u32 dfc = 1;
    long n_stale = 0, n_absent = 0, n_present = 0; int xchg_wait = 0;
    static const int fcs4[4] = {1, 5, 2, 6};
    static const int fcs3[3] = {0, 3, 4};
    for (long c = 0; c < xclocks || dstate || kstate; c++) {     // (what is on its way at the end is finished)
        settle();
        bool n_ireq = ireq; u32 n_ia = ia; bool n_isup = isup;
        // ---- fetches
        if (ireq) {
            iwait++;
            if (iwait > LIMIT) { fail("a fetch got no answer"); iwait = 0; }
            if (o.ci_ack && iage >= 1) {
                bool on_now = x_on; if (i_either && kstate == 1) x_on = knew_on;    // (the new mapping is the one after the command)
                u32 ph; bool ok = x_xlate(ia, false, ph, false, isup); x_on = on_now;
                bool okold = true; u32 phold = ia;      // (the mapping before, while a command that changes it is on its way)
                if (i_either) okold = x_xlate(ia, false, phold, true, isup);
                bool good = ok ? (!o.ci_berr && i_acked && i_ack_addr == ph >> 2) : (o.ci_berr && !i_acked);
                bool goodold = i_either && (okold ? (!o.ci_berr && i_acked && i_ack_addr == phold >> 2) : (o.ci_berr && !i_acked));
                // (the model: an entry made before the page was moved and not removed since)
                u32 ifc = isup ? 6 : 2, ipg = ia >> 12; bool ixl = x_on && !x_tt(ia);
                if (!good && !goodold && ok && ixl && ((x_may(ia, ifc) >> (1 - x_cur(ipg))) & 1)) {
                    u32 ph2; x_xl2(ia, false, ph2, 1 - x_cur(ipg), isup);
                    if (!o.ci_berr && i_acked && i_ack_addr == ph2 >> 2) { good = true; n_stale++; }
                }
                if (good && ixl && kstate == 0 && t_ipk != clocks - 1) x_there(ia, ifc);       // (not for the cache's own answer: O-260)
                if (!good && !goodold) { if (getenv("XDBG") && bad < 6) printf("DBG clk %ld ia %X ok %d ph %X acked %d ackaddr %X berr %d either %d kstate %d kop %d kla %X on %d alt %d iage %d\n", clocks, ia, ok, ph, (int)i_acked, i_ack_addr << 2, (int)o.ci_berr, (int)i_either, kstate, kop, kla, (int)x_on, (int)x_alt[(ia >> 12) & 4095], iage); fail("a fetch of " + hex(ia) + (x_sre ? isup ? " in supervisor state" : " in user state" : "") + " was answered wrongly"); }
                nfetch++; iwait = 0;
                u32 r = rnd() % 8;
                if (r == 0) n_ireq = false;
                else if (r < 5) n_ia = ia + 4; else n_ia = x_addr() & ~3u;
                // (S9f) with -u the state often changes where the program is, as behind MOVE to SR, RTE or a trap
                if (x_sre && rnd() % 4 == 0) n_isup = !isup;
            } else if (rnd() % 23 == 0) { n_ia = x_addr() & ~3u; if (rnd() & 1) n_isup = !isup; }
            else if (x_sre && rnd() % 11 == 0) {         // (S9f) ... and under a fetch that is on its way: the bit alone, or with the next long word
                n_isup = !isup; u32 r = rnd() % 4; if (r == 1) n_ia = ia + 4; else if (r == 2) n_ia = ia & ~15u;
            }
        } else if (rnd() % 3 == 0) { n_ireq = true; if (rnd() & 1) n_ia = x_addr() & ~3u; }
        bool k_set = false, k_clr = false;
        // ---- commands
        
        if (kstate == 0) {
            // (S9: with the caches' answers a third of the time is quiet, so that marks live long enough to be used)
            if (c < xclocks && rnd() % ((pk_mode && (c / 3000) % 3 == 0) ? 600 : 40) == 0 && (dstate == 0 || dwe)) {       // with no access, or behind a write still on its way
                // A descriptor is changed only when no search is on its way: a search reads a descriptor and writes
                // it back with U set, and a program's write to the table would wait at the data port for it.  The
                // bench writes the memory directly, so it looks at the block's state (the one place it does).
                bool quiet = top->rootp->cr_mmu__DOT__m_st == 0;
                kop = rnd() % (dstate == 0 && quiet ? 16 : 8); kla = x_addr(); kstate = 1; k_set = true; kwait = 0;
                // (everything is flushed less often than it was: two times in three another command is given)
                if (kop == 0 && rnd() % 3) kop = 3 + rnd() % 2;
                if (kop == 1 && rnd() % 3) kop = 2;
                if ((kop == 8 || kop == 12) && rnd() % 3) kop = 11 + 3 * (rnd() & 1);
                if (kop == 6 && x_on && rnd() % 4) kop = 4;         // (and translation is on for most of the time)
                if (kop >= 2 && kop <= 4 && nhot && (rnd() & 1)) kla = hot[rnd() % nhot] ^ (rnd() & 0xFFF);    // a page of before
                x_old_on = x_on; x_old_p = ~0u; knew_on = x_on;
                if (kop == 6 || kop == 7 || kop == 13) { knew_on = kop == 6 ? !x_on : x_on; i_either = true; }
                if (kop >= 8) {                         // the program maps a page to its other place, then flushes or loads it
                    u32 p = (rnd() & 1) ? x_ws[rnd() % 24] : rnd() % 4096; if ((rnd() & 1) && (ia >> 12) < 4096) p = ia >> 12;     // often the page that is being fetched
                    if (p >= 0x1FF && p < 0x210) p += 0x100;
                    kla = (p << 12) | (rnd() & 0xFFF);
                    hot[nhot < 8 ? nhot++ : rnd() % 8] = kla;
                    if (p % 13 != 5 && !(x_sre && x_inv(p, true))) {
                        x_alt[p] = !x_alt[p]; x_old_p = p; i_either = true;
                        wr32(0x00201000 + 4 * p, x_ppage(p, x_alt[p]) | (p % 11 == 3 ? 4 : 0) | 1);
                        if (x_sre) wr32(X_ST + 4 * p, x_desc(p, x_alt[p], true));
                    }
                }
            }
        } else if (kstate == 1) {
            if (++kwait > LIMIT) { fail("a command got no answer"); kwait = 0; }
            if (o.k_done) {
                ncmd++;
                if (kcmd != 5) xchg_wait = 4;           // (S9) every command but PTEST is followed by x_chg
                if (kop == 5) {
                    u32 sr = (u32)(getreg(1) >> 32) & ~0x0200u, p = kla >> 12; bool ks = (kfc >> 2) & 1;
                    u32 e = p >= 4096 ? 0x0401 : x_inv(p, ks) ? 0x0402 : (x_wp(p, ks) ? 0x0802 : 0x0002);
                    if (sr != e) fail("PTEST of " + hex(kla) + " gives " + hex4(sr));
                }
                if (kcmd == 5 && kop != 5) {            // PTEST of level 0 (8.3), against the model of the entries
                    u32 sr = (u32)(getreg(1) >> 32), p = kla >> 12;
                    if (((sr >> 6) & 1) != (x_tt(kla) ? 1u : 0u)) fail("PTEST of level 0: T");
                    sr &= ~0x0040u;
                    if (x_nomodel) ;
                    else if (!x_may(kla, kfc)) {
                        n_absent++;
                        if (sr != 0x0400) fail("PTEST of level 0 of " + hex(kla) + " under function code " + std::to_string(kfc) + " finds an entry that was removed or never made (" + hex4(sr) + ")");
                    } else if (x_sure(kla, kfc)) {
                        n_present++;
                        bool ks = (kfc >> 2) & 1;
                        u32 e = (p >= 4096 || x_inv(p, ks)) ? 0x8400 : (x_wp(p, ks) ? 0x0800 : 0x0000);
                        if ((sr & ~0x0200u) != e) fail("PTEST of level 0 of " + hex(kla) + " under function code " + std::to_string(kfc) + " does not find the entry that is there (" + hex4(sr) + ")");
                    }
                }
                // what the command has removed and made
                if (kcmd == 1 || kcmd == 2 || (kcmd == 0 && !kfd)) x_ent.clear();
                if (kcmd == 3) for (u32 f = 0; f < 8; f++) if (((f ^ kfc) & kmask) == 0) x_ent.erase(x_key(kla, f));
                if (kcmd == 4) { XEnt &e = x_ent[x_key(kla, kfc)]; e.may = 1 << x_cur(kla >> 12); x_there(kla, kfc); hot[nhot < 8 ? nhot++ : rnd() % 8] = kla; }
                if (kop == 6 || kop == 7) x_on = knew_on;
                kstate = 2; k_clr = true;
            }
        } else if (kop == 10 && !kchain && (dstate == 0 || dwe)) {
            kchain = true; kstate = 1; k_set = true; kwait = 0;     // the flush is done: now the PLOAD of the same page
        } else { kstate = 0; i_either = false; kchain = false; }
        // ---- data accesses
        bool d_set = false, d_clr = false;
        if (dstate == 0) {
            if (dgap) dgap--;
            else if (c < xclocks && kstate != 1 && rnd() % 3 == 0) {   // (while a command waits the core starts no access)
                dla = x_addr(); dsize = 1 + rnd() % 4; dwe = rnd() & 1;
                // (S9) with -p two accesses in three go to one line of three pages that are mapped onto themselves at first
                if (pk_mode && rnd() % 3) { u32 p = x_ws[2 * (rnd() % 3)]; if (p >= 0x1FF && p < 0x210) p += 0x101; dla = (p << 12) | 0xFE0 | (rnd() & 15); if (rnd() & 1) dwe = false; } drmw = !dwe && rnd() % 16 == 0; dval = rnd();
                d_set = true; dstate = 1; dage = 0; own_n = 0; dwaitc = 0;
            }
        } else {
            dage++;
            if (++dwaitc > LIMIT) { fail("a data access got no answer"); dwaitc = 0; }
            if (dage >= 1 && (o.cd_ack || o.cd_berr)) {
                // the reference: page by page, each part done before the next is translated (5.2).  Each of the
                // (at most two) pages is tried at its place of now and, where the model allows an older entry, at
                // its other place: the first combination that explains the answer is the one taken
                u32 mask = dsize == 4 ? 0xFFFFFFFFu : (1u << (8 * dsize)) - 1;
                u32 pg0 = dla >> 12, pg1 = (dla + dsize - 1) >> 12;
                bool st0 = x_on && !x_tt(dla) && pg0 < 4096 && ((x_may(dla, dfc) >> (1 - x_cur(pg0))) & 1);
                bool st1 = pg1 != pg0 && x_on && !x_tt(pg1 << 12) && pg1 < 4096 && ((x_may(pg1 << 12, dfc) >> (1 - x_cur(pg1))) & 1);
                std::string why0; bool flt0 = false; bool okc = false;
                for (int cb = 0; cb < 4 && !okc; cb++) {
                    if (((cb & 1) && !st0) || ((cb & 2) && !st1)) continue;
                    int done = 0; bool flt = false; u32 exp = 0, ph0 = 0, ph1 = 0, base = 0; bool have = false;
                    std::vector<std::pair<u32, unsigned char>> wr;
                    for (int i = 0; i < dsize; i++) {
                        u32 a = dla + i;
                        if (!have || !(a & 0xFFF)) {
                            u32 ph, pg = a >> 12; int alt = x_cur(pg) ^ ((pg == pg0 ? cb : cb >> 1) & 1);
                            if (!x_xl2(a, dwe || drmw, ph, alt, (dfc >> 2) & 1)) { flt = true; break; }
                            if (!have) ph0 = ph; else ph1 = ph;
                            base = ph - (a & 0xFFF); have = true;
                        }
                        u32 pa = base + (a & 0xFFF);
                        if (dwe) wr.push_back({pa, (unsigned char)((dval >> (8 * (dsize - 1 - i))) & 0xFF)});
                        else {
                            unsigned char b = shadow.count(pa) ? shadow[pa] : 0;
                            for (auto &w : wr) if (w.first == pa) b = w.second;
                            exp = (exp << 8) | b;
                        }
                        done = i + 1;
                    }
                    std::string why;
                    if (flt != o.cd_berr) why = "a data access of " + hex(dla) + (flt ? " was not refused" : " was refused");
                    else if (flt) {
                        if ((int)o.cd_part != done) why = "the bytes done of " + hex(dla);
                        else if (!dwe && done && (((o.cd_pdata << 8) >> (8 * (dsize - done))) & ((1u << (8 * done)) - 1)) != exp)
                            why = "the bytes already read of " + hex(dla);
                        else if (done && (!own_n || own_addr[0] != ph0)) why = "the physical address of " + hex(dla);
                    } else {
                        if (!dwe && (o.cd_rdata & mask) != exp) why = "the value read at " + hex(dla);
                        else if (!own_n || own_addr[0] != ph0) why = "the physical address of " + hex(dla);
                        else if (pg1 != pg0 && x_on && !x_tt(pg1 << 12) && (own_n != 2 || own_addr[1] != ph1)) why = "the physical address of the second part of " + hex(dla);
                    }
                    if (cb == 0) { why0 = why; flt0 = flt; }
                    if (why.empty()) { okc = true; for (auto &w : wr) shadow[w.first] = w.second; if (cb) n_stale++; if (flt) nflt++; }
                    else if (cb == 0 && !st0 && !st1) { for (auto &w : wr) shadow[w.first] = w.second; }
                }
                if (!okc) { fail(why0); if (flt0 && flt0 == o.cd_berr) nflt++; }
                else if (x_on && !x_tt(dla) && kstate == 0 && t_dpk != clocks - 1) x_there(dla, dfc);    // (not for the cache's own answer: O-260)
                if (own_n == 2) nsplit++;
                nacc++;
                d_clr = true; dstate = 0; dgap = rnd() % 3;
            }
        }
        // the model: what is on the ports in this clock can make an entry (with translation on, or going on)
        if (x_on || (kstate == 1 && knew_on)) {
            if (ireq && !x_tt(ia)) x_mark(ia, isup ? 6 : 2);
            if (dstate) {
                if (!x_tt(dla)) x_mark(dla, dfc);
                u32 e = dla + dsize - 1;
                if ((e >> 12) != (dla >> 12) && !x_tt(e)) x_mark(e, dfc);
            }
        }
        if (kstate == 1 && kcmd == 4) x_mark(kla, kfc);
        if (top->x_chg) xchg_wait = 0;
        else if (xchg_wait && --xchg_wait == 0) fail("a command that changes the translation was not followed by x_chg");
        cycle();
        // (S9d, O-260) The supervisor bit is a part of the fetch's address (`i_super`; docs/ARCH.md 22.7): an acknowledge
        // in the clock after it alone has changed answers the fetch of the clock before, under the other function
        // code, and is not this request's.  (Until S9d only a change of the address made a request new here: such an
        // acknowledge was held to the new function code's mapping and made the new function code's entry "certain".)
        if (n_ia != ia || n_isup != isup || !n_ireq) iage = 0; else iage++;
        if (n_ia != ia || n_isup != isup) iwait = 0;
        ireq = n_ireq; isup = n_isup;
        ia = n_ia;
        top->ci_req = ireq; top->ci_addr = ia >> 2; top->ci_super = isup; top->ci_spec = 0;
        if (d_set) { top->cd_req = 1; top->cd_we = dwe; top->cd_addr = dla; top->cd_size = dsize == 1 ? 0 : dsize == 2 ? 1 : dsize == 4 ? 2 : 3;
                     top->cd_wdata = dsize == 4 ? dval : (dval & ((1u << (8 * dsize)) - 1)) | (rnd() << (8 * dsize)); if (!pk_mode || rnd() % 4 == 0) dfc = (pk_mode && rnd() % 6 == 0) ? fcs3[rnd() % 3] : fcs4[rnd() & 3];  /* (S9: with -p the function code stays for a while, and 0, 3 and 4 come too) */ top->cd_fc = dfc; top->cd_rmw = drmw; }
        if (d_clr) { top->cd_req = 0; top->cd_rmw = 0; }
        if (k_set) {
            // PFLUSHA x2, PFLUSH ea, PLOAD, PTEST 0, PTEST 7, PMOVE TC x2; after a change of the tables: PFLUSHA, PFLUSH ea,
            // and PFLUSH ea with a PLOAD behind it.  A page has an entry for each function code (O-180), so the
            // program that has changed a page's descriptor flushes the page with mask 0, under every function code,
            // as it must on the chip too; a PLOAD alone would leave the entries of the other function codes.
            // (S8) and after a change with less: PFLUSH ea under some function codes only (a random mask), PFLUSH by
            // function code, PMOVE to TC with or without FD, a PLOAD alone, or nothing but a PTEST of level 0.  What
            // each removes is the model's (above), and the accesses after it are held to that.
            static const int ops[16] = {1, 1, 3, 4, 5, 5, 0, 0, 1, 3, 3, 3, 2, 0, 4, 5};
            kcmd = kchain ? 4 : ops[kop]; kfd = (kop == 7 || kop == 13) && (rnd() & 3);
            kfc = fcs4[rnd() & 3];
            // (a PTEST of level 0 mostly asks under a function code the model knows something about)
            if (kcmd == 5 && kop != 5 && (rnd() & 3)) for (int i = 0; i < 4; i++) { u32 f = fcs4[(kfc + i) & 3]; if (x_sure(kla, f)) { kfc = f; break; } }
            kmask = (kop == 9 || kop == 10) ? 0 : (rnd() & 7);
            top->k_req = 1; top->k_op = kcmd; top->k_reg = 0; top->k_fd = kfd; top->k_wr = rnd() & 1;
            top->k_fc = kfc; top->k_mask = kmask; top->k_level = kop == 5 ? 7 : 0; top->k_addr = kla;
            top->k_wdata = knew_on ? TCV : TCV & 0x7FFFFFFFFFFFFFFFULL;
        }
        if (k_clr) top->k_req = 0;
    }
    // the memory at the end
    long memdiff = 0;
    for (auto &kv : shadow) if (rd8(kv.first) != kv.second) memdiff++;
    if (memdiff) fail(std::to_string(memdiff) + " bytes of the memory differ at the end");
    if (protocol) fail("protocol: " + proto_first);
    printf("traffic: %ld clocks, %ld fetches answered, %ld data accesses (%ld refused, %ld in two parts), %ld commands, "
           "%ld accesses of searches; the entries' model: %ld answers by an older entry, PTEST of level 0 asked %ld times "
           "of an entry that is not there and %ld times of one that is: %s\n", xclocks, nfetch, nacc, nflt, nsplit, ncmd, searches_acc,
           n_stale, n_absent, n_present,
           bad ? ("FAIL (" + std::to_string(bad) + "; first: " + first + ")").c_str() : "PASS");
    if (pk_mode) printf("  the faster form: %ld reads and %ld fetches answered from a mark before their translation; %ld and %ld marks made, "
                        "all dropped %ld times; %ld accesses let through as of one of the last pages\n", n_dpk, n_ipk, n_dmk, n_imk, n_pkclr, n_lgo);
    if (pk_mode && (x_sre || n_mk_su || n_mk_us || n_dmk_bad))
        printf("  marks for another space than their translation's: %ld fetch marks for user from supervisor, %ld for supervisor "
               "from user, %ld of reads%s\n", n_mk_su, n_mk_us, n_dmk_bad, x_sre ? "; the mapping depends on the supervisor bit (-u)" : "");
    return bad ? 1 : 0;
}

int main(int argc, char **argv) {
    Verilated::commandArgs(argc, argv);
    std::vector<std::string> files; bool verbose = false;
    for (int i = 1; i < argc; i++) {
        if (!strcmp(argv[i], "-w")) maxwait = atoi(argv[++i]);
        else if (!strcmp(argv[i], "-s")) rngs ^= (u64)atoll(argv[++i]) * 0x9E3779B97F4A7C15ULL;
        else if (!strcmp(argv[i], "-v")) verbose = true;
        else if (!strcmp(argv[i], "-i")) ishare = atoi(argv[++i]);
        else if (!strcmp(argv[i], "-x")) xclocks = atol(argv[++i]);
        else if (!strcmp(argv[i], "-r")) x_ronly = true;
        else if (!strcmp(argv[i], "-m")) x_nomodel = true;
        else if (!strcmp(argv[i], "-p")) pk_mode = true;
        else if (!strcmp(argv[i], "-u")) x_sre = true;
        else if (!strcmp(argv[i], "-c")) mk_off = atoi(argv[++i]);
        else files.push_back(argv[i]);
    }
    if (xclocks) { int r = stress(); if (top) { top->final(); delete top; } return r; }
    long tblocks = 0, tfailed = 0, tsteps = 0, tskip = 0;
    for (auto &f : files) {
        FILE *fp = fopen(f.c_str(), "r");
        if (!fp) { printf("cannot open %s\n", f.c_str()); return 2; }
        long blocks = 0, failed = 0, steps = 0, skipped = 0, lineno = 0; bool bad = false; int shown = 0;
        char buf[512];
        const char *base = strrchr(f.c_str(), '/'); base = base ? base + 1 : f.c_str();
        while (fgets(buf, sizeof buf, fp)) {
            lineno++;
            std::string line(buf);
            while (!line.empty() && (line.back() == '\n' || line.back() == ' ')) line.pop_back();
            if (line.empty() || line[0] == '#') continue;
            if (line == "new") { failed += bad; bad = false; blocks++; fresh(); seen_pages.clear(); continue; }
            if (bad) continue;
            std::string left = line, right;
            size_t p = line.find(" -> ");
            if (p != std::string::npos) { left = line.substr(0, p); right = line.substr(p + 4); }
            std::vector<std::string> t; std::istringstream ss(left); std::string w;
            while (ss >> w) t.push_back(w);
            long pr = protocol;
            timed_out = false;
            u32 sr0 = (u32)(getreg(1) >> 32);
            std::string got = step(t);
            if (t[0] != "ptest" && t[0] != "reg" && t[0] != "new" && (u32)(getreg(1) >> 32) != sr0) proto("MMUSR was changed by a step that is not PTEST or PMOVE");
            if (got == "-") { skipped++; continue; }
            steps++;
            bool fail = false; std::string why;
            if (t[0] == "chk") { if (!got.empty()) { fail = true; why = "the memory has " + got.substr(1); } }
            else if (got != right) { fail = true; why = "the block answers " + got; }
            if (timed_out) { fail = true; why = "no answer in 20000 clocks"; }
            if (protocol != pr) { fail = true; why += " (protocol: " + proto_first + ")"; proto_first.clear(); }
            if (fail) {
                bad = true;
                if (shown < 5 || verbose) { printf("  %s:%ld: %s: %s\n", base, lineno, line.c_str(), why.c_str()); shown++; }
            }
        }
        failed += bad;
        fclose(fp);
        printf("%-13s %4ld blocks, %6ld steps: %s   (%ld steps not the block's)\n", base, blocks, steps,
               failed ? (std::to_string(failed) + " blocks FAIL").c_str() : "all as the model", skipped);
        tblocks += blocks; tfailed += failed; tsteps += steps; tskip += skipped;
    }
    printf("tb_mmu: %ld blocks, %ld steps, %ld not the block's; waits 0 to %d; %ld clocks, %ld accesses of searches, "
           "%ld fetches over the instruction port: %s\n", tblocks, tsteps, tskip, maxwait, clocks, searches_acc, n_iport,
           tfailed ? "FAIL" : "PASS");
    if (top) { top->final(); delete top; }
    return tfailed ? 1 : 0;
}
