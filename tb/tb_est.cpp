// Adapter latency estimate (session A1): the core in Verilator with a model
// of the adapter's caches and SDRAM that only decides HOW LONG each access
// takes.  Data always comes from a flat memory, so the program's result is
// the check that the model answers the right address.
//
//   tb_est image.bin [key=value ...]
//
// Latency K of an access: the request is first visible in clock c and the
// acknowledge comes in clock c + K - 1.  K = 2 is the core's fastest.
//
// Keys (defaults in brackets):
//   il, dl     cache size in lines                         [1024, 1024]
//   iw, dw     long words per line (a power of two)        [4, 4]
//   imru, dmru entries of the "recent lines" register set  [4, 4]   (0 = none)
//   iseq       1: a sequential fetch that hits takes 2 clocks        [1]
//   ihit, dhit latency of any other hit                    [5, 6]
//   fast       latency of an instruction hit found in the recent set [2]
//   dfast      latency of a data hit found in the recent set [3]
//   miss       latency of an instruction miss until the wanted long word,
//              which the fill delivers first and directly  [13]
//   dmiss      the same for a data read (through the cache RAM) [15]
//   beat       clocks for each further long word of a line fill [2]
//   tail       clocks the SDRAM stays busy after a fill    [0]
//   wr         latency of a write that the write buffer takes [2]
//   wbuf       write buffer entries (one long word each)   [8]
//   wtime      SDRAM clocks for one buffered write         [6]
//   orow       1: the SDRAM row stays open after an access. An access to the
//              open row saves `rsave` clocks (no activate), one to another
//              row of the bank costs `rcost` more (precharge first) [1, 2, 2]
//   wopen      SDRAM clocks for a write into the open row  [3]
//   walloc     1: an aligned long word write that misses allocates its long
//              word (needs a valid bit per long word); 0: a write that misses
//              changes only the SDRAM                      [0]
//   xline      extra clocks for a read that crosses into the next cache line [2]
//   xlong      extra clocks for a read that crosses a long word inside a line [3]
//   cold       1: both caches are emptied when the timed pass starts [0]
//   ideal      1: every access takes 2 clocks (the core's own figure) [0]
#include "Vcr68020.h"
#include "verilated.h"
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <cstdint>
#include <vector>
#include <string>
#include <map>

static const uint32_t BASE = 0x08000000u, SIZE = 0x40000u;
static const uint32_t LOAD = 0x08010000u, STACK = 0x08030000u, STOP = 0x08000100u, MAGIC = 0x08000200u;
static uint8_t mem[SIZE];
static uint8_t low[8];
static bool bad_access = false;
static uint8_t rd8(uint32_t a) {
    if (a < 8) return low[a];
    if (a - BASE < SIZE) return mem[a - BASE];
    bad_access = true; fprintf(stderr, "read outside memory: %08x\n", a); return 0;
}
static void wr8(uint32_t a, uint8_t v) {
    if (a - BASE < SIZE) mem[a - BASE] = v;
    else { bad_access = true; fprintf(stderr, "write outside memory: %08x\n", a); }
}
static uint32_t rd(uint32_t a, int n) { uint32_t v = 0; for (int i = 0; i < n; i++) v = (v << 8) | rd8(a + i); return v; }
static void wr(uint32_t a, int n, uint32_t v) { for (int i = 0; i < n; i++) wr8(a + i, v >> (8 * (n - 1 - i))); }

static std::map<std::string, int> P = {
    {"il", 1024}, {"dl", 1024}, {"iw", 4}, {"dw", 4}, {"imru", 4}, {"dmru", 4}, {"iseq", 1},
    {"ihit", 5}, {"dhit", 6}, {"fast", 2}, {"dfast", 3}, {"miss", 13}, {"dmiss", 15}, {"beat", 2}, {"tail", 0},
    {"wr", 2}, {"wbuf", 8}, {"wtime", 6}, {"cold", 0}, {"ideal", 0}, {"walloc", 0},
    {"orow", 1}, {"rsave", 2}, {"rcost", 2}, {"wopen", 3}, {"xline", 2}, {"xlong", 3}};

// A direct-mapped cache of lines with one valid bit per long word, and a
// small set of recently used lines whose hit is known a clock earlier.
struct Cache {
    int lines, words, nmru;
    std::vector<uint32_t> tag; std::vector<uint32_t> valid;
    std::vector<uint64_t> ready;              // clock from which each long word of a line can be read
    std::vector<uint32_t> mru; int mru_next = 0;
    uint64_t hits = 0, fast_hits = 0, misses = 0;
    void init(int l, int w, int m) { lines = l; words = w; nmru = m; tag.assign(l, 0); valid.assign(l, 0); ready.assign((size_t)l * w, 0); mru.assign(m ? m : 1, 0xFFFFFFFFu); }
    void clear() { std::fill(valid.begin(), valid.end(), 0); std::fill(mru.begin(), mru.end(), 0xFFFFFFFFu); }
    uint32_t line_of(uint32_t a) const { return a / (4 * words); }
    bool in_mru(uint32_t ln) const { for (int i = 0; i < nmru; i++) if (mru[i] == ln) return true; return false; }
    void touch(uint32_t ln) { if (!nmru || in_mru(ln)) return; mru[mru_next] = ln; mru_next = (mru_next + 1) % nmru; }
    void drop(uint32_t ln) { for (int i = 0; i < nmru; i++) if (mru[i] == ln) mru[i] = 0xFFFFFFFFu; }
    bool present(uint32_t a) const {
        uint32_t ln = line_of(a), ix = ln % lines;
        return tag[ix] == ln && (valid[ix] >> ((a / 4) % words) & 1);
    }
    // a whole line from the SDRAM: the wanted long word comes first (clock t0), the others every `beat` clocks, wrapping
    void fill(uint32_t a, uint64_t t0, int beat) {
        uint32_t ln = line_of(a), ix = ln % lines, w0 = (a / 4) % words;
        if (tag[ix] != ln) drop(tag[ix]);
        tag[ix] = ln; valid[ix] = (1u << words) - 1;
        for (int i = 0; i < words; i++) ready[(size_t)ix * words + (w0 + i) % words] = t0 + (uint64_t)beat * i;
    }
    uint64_t ready_at(uint32_t a) const { return ready[(size_t)(line_of(a) % lines) * words + (a / 4) % words]; }
    void write_long(uint32_t a) {     // an aligned long word write allocates its long word
        uint32_t ln = line_of(a), ix = ln % lines;
        if (tag[ix] != ln) { drop(tag[ix]); tag[ix] = ln; valid[ix] = 0; }
        valid[ix] |= 1u << ((a / 4) % words); ready[(size_t)ix * words + (a / 4) % words] = 0;
    }
};

int main(int argc, char **argv) {
    Verilated::commandArgs(argc, argv);
    if (argc < 2) { fprintf(stderr, "usage: tb_est image.bin [key=value ...]\n"); return 2; }
    for (int i = 2; i < argc; i++) {
        char *eq = strchr(argv[i], '=');
        if (!eq) continue;
        std::string k(argv[i], eq - argv[i]);
        if (!P.count(k)) { fprintf(stderr, "unknown key %s\n", k.c_str()); return 2; }
        P[k] = atoi(eq + 1);
    }
    const int passes = 1;      // run() twice, the second pass timed, as tb_core does
    FILE *f = fopen(argv[1], "rb");
    if (!f) { perror(argv[1]); return 2; }
    size_t n = fread(mem + (LOAD - BASE), 1, SIZE - (LOAD - BASE), f);
    fclose(f); (void)n;
    static const uint8_t stub[] = {0x23,0xC0,0x08,0x00,0x02,0x00, 0x4F,0xF9,0x08,0x03,0x00,0x00,
                                   0x4E,0xB9,0x08,0x01,0x00,0x00, 0x60,0xEC};
    memcpy(mem + (STOP - BASE), stub, sizeof stub);
    low[0] = STACK >> 24; low[1] = STACK >> 16; low[2] = STACK >> 8; low[3] = STACK;
    uint32_t pc0 = STOP + 6;
    low[4] = pc0 >> 24; low[5] = pc0 >> 16; low[6] = pc0 >> 8; low[7] = pc0;

    Cache ic, dc;
    ic.init(P["il"], P["iw"], P["imru"]); dc.init(P["dl"], P["dw"], P["dmru"]);
    const bool ideal = P["ideal"];
    uint64_t sd_free = 0;                     // first clock in which the SDRAM can start something new
    std::vector<uint64_t> wq;                 // completion times of buffered writes
    uint32_t open_row[4] = {0xFFFFFFFFu, 0xFFFFFFFFu, 0xFFFFFFFFu, 0xFFFFFFFFu};
    // the open-row policy: returns the change in clocks for an access to address a
    auto row_delta = [&](uint32_t a) -> int {
        if (!P["orow"]) return 0;
        uint32_t bank = (a >> 10) & 3, row = a >> 12;
        if (open_row[bank] == row) return -P["rsave"];
        int d = open_row[bank] == 0xFFFFFFFFu ? 0 : P["rcost"];
        open_row[bank] = row; return d;
    };
    uint64_t n_iseq = 0, n_ifetch = 0, n_dread = 0, n_dwrite = 0, n_wfull = 0, n_split = 0;

    Vcr68020 *top = new Vcr68020;
    bool p_ireq = false, i_pend = false; uint32_t p_iaddr = 0, i_pend_addr = 0, i_next_seq = 0xFFFFFFFFu;
    bool p_dpend = false;
    int i_wait = 0, d_wait = 0;
    uint64_t cyc = 0, t_start = 0, n_insn = 0, last_insn_cyc = 0;
    uint32_t result = 0; int reports = 0; bool timing = false;

    // latency of a read of the long word at a (aligned), through cache c
    auto read_lat = [&](Cache &c, uint32_t a, int hit_lat, bool seq, int miss_lat) -> int {
        if (ideal) return 2;
        uint32_t ln = c.line_of(a);
        if (c.present(a)) {
            c.hits++;
            bool fast = seq || c.in_mru(ln);
            if (fast) c.fast_hits++;
            c.touch(ln);
            int lat = fast ? (&c == &dc ? P["dfast"] : P["fast"]) : hit_lat;
            // a long word of a line that is still being filled: wait until it has arrived
            uint64_t r = c.ready_at(a);
            if (r + 1 > cyc + lat - 1) lat = (int)(r + 2 - cyc);
            return lat;
        }
        c.misses++;
        // wait for the write buffer (order) and for the SDRAM
        uint64_t start = cyc;
        if (!wq.empty() && wq.back() > start) start = wq.back();
        if (sd_free > start) start = sd_free;
        int m = miss_lat + row_delta(a);
        int lat = (int)(start - cyc) + m;
        sd_free = start + m - 2 + (uint64_t)P["beat"] * (c.words - 1) + P["tail"];
        c.fill(a, cyc + lat - 1, P["beat"]); c.touch(ln);
        return lat;
    };

    top->rst = 1; top->ipl = 0;
    for (; cyc < 40000000 && !bad_access; cyc++) {
        if (cyc == 4) top->rst = 0;
        if (top->halted && !top->rst) { printf("FAIL: halted\n"); return 1; }
        bool iack_now = p_ireq && i_pend && i_wait == 0;
        if (p_ireq && i_pend && i_wait) i_wait--;
        top->i_ack = iack_now; top->i_rdata = iack_now ? rd(p_iaddr, 4) : 0xDEADBEEF; top->i_berr = 0;
        bool dack = p_dpend && top->d_req && d_wait == 0;
        if (p_dpend && top->d_req && d_wait) d_wait--;
        int sz = top->d_size == 0 ? 1 : top->d_size == 1 ? 2 : top->d_size == 3 ? 3 : 4;
        top->d_ack = dack; top->d_berr = 0; top->d_avec = 0;
        top->d_rdata = (dack && !top->d_we) ? rd(top->d_addr, sz) : 0xDEADBEEF;
        if (dack && top->d_we) {
            wr(top->d_addr, sz, top->d_wdata);
            if (top->d_addr == MAGIC) {
                result = top->d_wdata; reports++;
                if (reports == passes) {
                    timing = true; t_start = 0;
                    if (P["cold"]) { ic.clear(); dc.clear(); }
                    ic.hits = ic.fast_hits = ic.misses = dc.hits = dc.fast_hits = dc.misses = 0;
                    n_iseq = n_ifetch = n_dread = n_dwrite = n_wfull = n_split = 0;
                }
                if (reports == passes + 1) break;
            }
        }
        if (iack_now) { i_pend = false; i_next_seq = p_iaddr + 4; }
        top->clk = 0; top->eval();
        // drop finished writes from the buffer
        while (!wq.empty() && wq.front() <= cyc) wq.erase(wq.begin());
        // instruction port: a new request, or a new address while one is pending
        uint32_t ia = (uint32_t)top->i_addr << 2;
        // (the clock after an acknowledge still shows the old address: not a fetch)
        if (top->i_req && iack_now && ia == p_iaddr) { i_pend = true; i_pend_addr = ia; i_wait = 0; }
        else if (top->i_req && (!i_pend || ia != i_pend_addr)) {
            bool seq = P["iseq"] && ia == i_next_seq;
            n_ifetch++; if (seq) n_iseq++;
            i_wait = read_lat(ic, ia, P["ihit"], seq, P["miss"]) - 2;
            i_pend = true; i_pend_addr = ia;
        }
        // data port
        bool dreq_new = top->d_req && (!p_dpend || dack);
        if (dreq_new) {
            uint32_t a = top->d_addr; int s = top->d_size == 0 ? 1 : top->d_size == 1 ? 2 : top->d_size == 3 ? 3 : 4;
            bool split = (a & 3) + s > 4;
            int lat;
            if (top->d_fc == 7 || a < 8) lat = 2;                 // not SDRAM: the reset vectors
            else if (!top->d_we) {
                n_dread++;
                lat = read_lat(dc, a & ~3u, P["dhit"], false, P["dmiss"]);
                if (split) {
                    n_split++; int l2 = read_lat(dc, (a & ~3u) + 4, P["dhit"], false, P["dmiss"]);
                    bool other_line = dc.line_of(a) != dc.line_of(a + 4);
                    lat = (l2 > lat ? l2 : lat) + (ideal ? 0 : other_line ? P["xline"] : P["xlong"]);
                }
            } else if (ideal) { n_dwrite++; lat = 2; }
            else {
                n_dwrite++;
                // cache: an aligned long word allocates; anything else changes only what is there
                if (P["walloc"] && s == 4 && !(a & 3)) { dc.write_long(a); dc.touch(dc.line_of(a)); }
                // the write buffer: one entry and one SDRAM write for each long word touched
                lat = P["wr"];
                for (int part = 0; part < (split ? 2 : 1); part++) {
                    uint32_t pa = (a & ~3u) + 4 * part;
                    uint64_t t = cyc + part;
                    if ((int)wq.size() >= P["wbuf"]) { n_wfull++; t = wq[wq.size() - P["wbuf"]]; if ((int)(t - cyc) + P["wr"] > lat) lat = (int)(t - cyc) + P["wr"]; }
                    uint64_t start = wq.empty() ? t : (wq.back() > t ? wq.back() : t);
                    if (sd_free > start) start = sd_free;
                    int wt = P["wtime"];
                    if (P["orow"]) { int d = row_delta(pa); wt = d < 0 ? P["wopen"] : P["wtime"] + d; }
                    wq.push_back(start + wt); sd_free = start + wt;
                }
                if (split) { n_split++; lat += 1; }             // the second entry is pushed a clock later
            }
            d_wait = lat - 2;
        }
        p_ireq = top->i_req; p_iaddr = ia;
        p_dpend = top->d_req && !dack;
        if (dreq_new) p_dpend = true;
        top->clk = 1; top->eval();
        if (top->dbg_insn) {
            if (timing) {
                if (t_start == 0 && top->dbg_pc == LOAD) t_start = cyc;
                else if (t_start) n_insn++;
            }
            last_insn_cyc = cyc;
        }
    }
    if (reports != passes + 1) { printf("FAIL: did not finish (reports=%d, cycles=%llu)\n", reports, (unsigned long long)cyc); return 1; }
    uint64_t clocks = last_insn_cyc - t_start;
    printf("d0=%08x insns=%llu clocks=%llu cpi=%.3f | I: fetch %llu seq %llu hit %llu fast %llu miss %llu | D: rd %llu wr %llu hit %llu fast %llu miss %llu split %llu wfull %llu\n",
           result, (unsigned long long)n_insn, (unsigned long long)clocks, n_insn ? (double)clocks / n_insn : 0.0,
           (unsigned long long)n_ifetch, (unsigned long long)n_iseq, (unsigned long long)ic.hits, (unsigned long long)ic.fast_hits, (unsigned long long)ic.misses,
           (unsigned long long)n_dread, (unsigned long long)n_dwrite, (unsigned long long)dc.hits, (unsigned long long)dc.fast_hits, (unsigned long long)dc.misses,
           (unsigned long long)n_split, (unsigned long long)n_wfull);
    delete top;
    return 0;
}
