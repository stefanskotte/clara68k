// Verilator test bench for cr68020: a memory model with 2-clock hits on
// both ports, a start-up stub, and clock counting per instruction.
//   tb_core image.bin [passes] [-t]    (image loaded at $08010000, entry there)
//   tb_core image.bin -x [waits]       directed test program: run() once, with the
//                                      test devices, then print the program's log
// The test devices are those of tools/oracle/musashi_prog.c (described there):
// $08000300 interrupt level, $08000301 acknowledge mode, $08000302 vector
// number, $08000303 level to raise once the processor has stopped.
// Bus error devices (S4e): accesses to the region $08038000-$0803FFFF end with a bus error
// while $08000304 (data accesses) or $08000305 (instruction fetches) is not zero; 255 means
// always, $81 the next write only, $C1 to $CF the first to the fifteenth access from now, any other number counts down with each fault.  When the core halts and $08000306
// is not zero, the bench checks that both ports stay quiet, counts the halt in $08000307,
// clears $08000304-6 and resets the core, which runs the program again from the start.
// run() is called `passes` times (default 1); the last pass is timed.
// Transparent interrupts (session A7-guru, tests/irqt/README.md), for a program that is not a directed test:
//   TB_IRQT=N        requests of random levels 1 to 7 at random clocks (N to 2N clocks after the last acknowledge);
//                    the vectors of all seven levels lead to a handler that counts in $08000320 and returns.  The
//                    program starts with the mask at 0 and must end with the result it has without them.
//   TB_IRQT_USER=1   ... and runs in user state (the frames go to a supervisor stack of their own at $0800F000)
//   TB_SEED=N        another sequence of clocks and levels;  TB_WAITS=N: random waits on both ports
#include "Vcr68020.h"
#include "verilated.h"
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <cstdint>
#include <map>

static const uint32_t BASE = 0x08000000u, SIZE = 0x40000u;
static const uint32_t LOAD = 0x08010000u, STACK = 0x08030000u, STOP = 0x08000100u, MAGIC = 0x08000200u;
static const uint32_t DEV = 0x08000300u, LOGA = 0x08020000u;
static uint8_t mem[SIZE];
static uint8_t low[0x10000];
static uint32_t low_end = 8;            // TB_LOW set: RAM at 0 to $FFFF, for the short absolute mode (tb/fpu/decode.py)
static bool bad_access = false;
static const uint32_t FR_LO = 0x08038000u, FR_HI = 0x08040000u;
static bool fault_hit(int dev, uint32_t a, int n, bool write = false) {
    if (a + n <= FR_LO || a >= FR_HI) return false;
    uint8_t &c = mem[0x300 + dev];
    if (!c) return false;
    if (c == 0x81) { if (!write) return false; c = 0; return true; }     // the next write only
    if (c > 0xC0 && c < 0xD0) { if (--c == 0xC0) { c = 0; return true; } return false; }   // the n-th access from now
    if (c != 255) c--;
    return true;
}

// A window whose contents depend on a register and on the mode (A14b, for the branch predictor's tests):
// $08034000-$080340FF shows the 256 bytes above it instead of its own while bit 0 of DEV + $14 is set, or while bit
// 1 is set and the access is a supervisor's (both: its own again).  The RESET instruction clears the register.
// `win_alt` is set for the access at hand; a fetch gets the register of the clock in which it was asked for.
static const uint32_t BANK = 0x08000314u, WIN = 0x08034000u;
static bool win_alt = false;
static bool alt_of(uint8_t b, bool sup) { return (b ^ ((b >> 1) & (sup ? 1 : 0))) & 1; }
static int irqt = 0; static const uint32_t IH = 0x08000190u;
static uint8_t rd8(uint32_t a) {
    if (irqt && a >= 0x64 && a < 0x80) return (uint8_t)(IH >> (8 * (3 - (a & 3))));
    if (a - WIN < 0x100 && win_alt) a += 0x100;
    if (a < low_end) return low[a];
    if (a - BASE < SIZE) return mem[a - BASE];
    bad_access = true; fprintf(stderr, "read outside memory: %08x\n", a); return 0;
}
static void wr8(uint32_t a, uint8_t v) {
    if (a - WIN < 0x100 && win_alt) a += 0x100;
    if (a - BASE < SIZE) mem[a - BASE] = v;
    else if (a >= 8 && a < low_end) low[a] = v;
    else { bad_access = true; fprintf(stderr, "write outside memory: %08x\n", a); }
}
static uint32_t rd(uint32_t a, int n) { uint32_t v = 0; for (int i = 0; i < n; i++) v = (v << 8) | rd8(a + i); return v; }
static void wr(uint32_t a, int n, uint32_t v) { for (int i = 0; i < n; i++) wr8(a + i, v >> (8 * (n - 1 - i))); }

int main(int argc, char **argv) {
    Verilated::commandArgs(argc, argv);
    if (argc < 2) { fprintf(stderr, "usage: tb_core image.bin [passes] [-t]\n"); return 2; }
    bool prog = argc > 2 && !strcmp(argv[2], "-x");
    int waits = prog && argc > 3 ? atoi(argv[3]) : getenv("TB_WAITS") ? atoi(getenv("TB_WAITS")) : 0;
    irqt = getenv("TB_IRQT") ? atoi(getenv("TB_IRQT")) : 0; int irqt_cd = 100, irqt_lv = 0; long n_irqt = 0; uint32_t irqt_rng = getenv("TB_SEED") ? strtoul(getenv("TB_SEED"), 0, 0) | 1 : 4711;
    int passes = prog ? 0 : argc > 2 ? atoi(argv[2]) : 1;
    bool trace = (argc > 3 && !strcmp(argv[3], "-t")) || getenv("TB_TRACE");
    uint32_t rng = 12345; int idle_clocks = 0, resets = 0, reset_len = 0, d_wait = 0, i_wait = 0;
    bool reset_prev = false, bad_iack = false;
    FILE *f = fopen(argv[1], "rb");
    if (!f) { perror(argv[1]); return 2; }
    size_t n = fread(mem + (LOAD - BASE), 1, SIZE - (LOAD - BASE), f);
    fclose(f);
    (void)n;
    // start-up stub at STOP: report D0, then call run() again or halt in a loop
    //   move.l d0,MAGIC ; lea STACK,sp ; jsr LOAD ; bra STOP
    static const uint8_t stub[] = {0x23,0xC0,0x08,0x00,0x02,0x00, 0x4F,0xF9,0x08,0x03,0x00,0x00,
                                   0x4E,0xB9,0x08,0x01,0x00,0x00, 0x60,0xEC};
    memcpy(mem + (STOP - BASE), stub, sizeof stub);
    // reset: SSP = STACK, PC = the lea in the stub
    low[0] = STACK >> 24; low[1] = STACK >> 16; low[2] = STACK >> 8; low[3] = STACK;
    uint32_t pc0 = STOP + 6;
    if (irqt) {
        static const uint8_t sup[] = {0x46,0xFC,0x20,0x00, 0x4E,0xF9,0x08,0x00,0x01,0x06};
        static const uint8_t usr[] = {0x4F,0xF9,0x08,0x00,0xF0,0x00, 0x46,0xFC,0x00,0x00, 0x4E,0xF9,0x08,0x00,0x01,0x06};
        static const uint8_t hnd[] = {0x52,0xB9,0x08,0x00,0x03,0x20, 0x4E,0x73};
        if (getenv("TB_IRQT_USER")) memcpy(mem + 0x170, usr, sizeof usr); else memcpy(mem + 0x170, sup, sizeof sup);
        memcpy(mem + 0x190, hnd, sizeof hnd); pc0 = BASE + 0x170;
    }
    low[4] = pc0 >> 24; low[5] = pc0 >> 16; low[6] = pc0 >> 8; low[7] = pc0;

    Vcr68020 *top = new Vcr68020;
    bool p_ireq = false; uint32_t p_iaddr = 0; bool p_dpend = false;
    bool i_after_w = false;      // the fetch in progress was asked for after the write that is still pending
    uint8_t i_bank = 0;          // the window's register as the fetch in progress finds it
    uint64_t cyc = 0, t_start = 0, n_insn = 0, last_insn_cyc = 0;
    uint32_t last_pc = 0, result = 0;
    int halt_clocks = 0; uint64_t rst_end = 0;
    int reports = 0; bool timing = false;
    std::map<uint16_t, std::pair<uint64_t, uint64_t>> hist;   // opcode -> (count, clocks)
    top->rst = 1; top->ipl = 0;
    uint32_t irq_rng = 777; int irq_cd = 50;
    if (getenv("TB_LOW")) low_end = sizeof low;
    const uint64_t limit = getenv("TB_CLOCKS") ? strtoull(getenv("TB_CLOCKS"), 0, 0) : 0;
    for (; cyc < (limit ? limit : mem[0x310] ? 60000000u : 20000000u) && !bad_access; cyc++) {
        if (cyc == 4) top->rst = 0;
        if (top->halted && !top->rst) {
            if (top->i_req || top->d_req) { printf("FAIL: bus activity while halted\n"); return 1; }
            if (++halt_clocks == 100) {
                if (!prog || !mem[0x306]) { printf("FAIL: halted (cycle %llu)\n", (unsigned long long)cyc); return 1; }
                mem[0x307]++; mem[0x304] = mem[0x305] = mem[0x306] = 0;
                top->rst = 1; rst_end = cyc + 4; halt_clocks = 0;
            }
        }
        if (rst_end && cyc == rst_end) { top->rst = 0; rst_end = 0; }
        bool iack_now = p_ireq && i_wait == 0;
        if (p_ireq && i_wait) i_wait--;
        bool ifault = iack_now && prog && fault_hit(5, p_iaddr, 4);
        // (the mode is the one on the port when the fetch is answered: the core may change it under a request)
        bool i_alt = alt_of(i_bank, top->i_super);
        win_alt = i_alt;
        top->i_ack = iack_now; top->i_rdata = (iack_now && !ifault) ? rd(p_iaddr, 4) : 0xDEADBEEF; top->i_berr = ifault;
        win_alt = alt_of(mem[BANK - BASE], top->d_fc & 4);
        bool dack = p_dpend && top->d_req && d_wait == 0;
        if (p_dpend && top->d_req && d_wait) d_wait--;
        int sz = top->d_size == 0 ? 1 : top->d_size == 1 ? 2 : top->d_size == 3 ? 3 : 4;
        bool cpu_space = dack && top->d_fc == 7;
        bool dfault = dack && !cpu_space && prog && fault_hit(4, top->d_addr, sz, top->d_we);
        top->d_ack = dack && !dfault; top->d_berr = dfault; top->d_avec = 0;
        top->d_rdata = (dack && !top->d_we && !cpu_space && !dfault) ? rd(top->d_addr, sz) : 0xDEADBEEF;
        // What a fetch sees of a write, as the adapter gives it (docs/ADAPTER_SPEC.md, "what a fetch sees after a
        // write"): a fetch whose address appeared after the clock in which the write was asked for gets the new
        // contents, however long the write takes.  A fetch asked for in that clock or before gets the old ones here.
        if (iack_now && !ifault && i_after_w && top->d_req && top->d_we && top->d_fc != 7
            && (top->d_addr + sz <= FR_LO || top->d_addr >= FR_HI)
            && top->d_addr + sz > p_iaddr && top->d_addr < p_iaddr + 4) {
            uint8_t sv[4];
            for (int i = 0; i < sz; i++) sv[i] = rd8(top->d_addr + i);
            wr(top->d_addr, sz, top->d_wdata);
            win_alt = i_alt; top->i_rdata = rd(p_iaddr, 4); win_alt = alt_of(mem[BANK - BASE], top->d_fc & 4);
            for (int i = 0; i < sz; i++) wr8(top->d_addr + i, sv[i]);
        }
        if (dack) i_after_w = false;
        if (cpu_space) {
            // interrupt acknowledge: a byte read at $FFFFFFF1 + 2 * level
            uint8_t lvl = mem[DEV - BASE], mode = mem[DEV + 1 - BASE];
            if (top->d_we || top->d_size != 0 || top->d_addr != 0xFFFFFFF1u + 2u * (lvl & 7)) bad_iack = true;
            if (mode == 0) top->d_avec = 1;
            else if (mode == 1) top->d_rdata = 0xFFFFFF00u | mem[DEV + 2 - BASE];
            else { top->d_ack = 0; top->d_berr = 1; }
            if (irqt) { mem[DEV - BASE] = 0; irqt_lv = 0; n_irqt++; }
        }
        // DEV + 16 set: level 1 at random, 1,300 to 2,000 clocks after the handler has taken the last one away
        if (prog && mem[0x310] && !mem[0x300] && --irq_cd <= 0) {
            irq_rng ^= irq_rng << 13; irq_rng ^= irq_rng >> 17; irq_rng ^= irq_rng << 5;
            irq_cd = 1300 + irq_rng % 700; mem[0x300] = 1;
        }
        if (irqt && cyc > 30 && !irqt_lv && --irqt_cd <= 0) {
            irqt_rng ^= irqt_rng << 13; irqt_rng ^= irqt_rng >> 17; irqt_rng ^= irqt_rng << 5;
            irqt_lv = 1 + irqt_rng % 7; mem[DEV - BASE] = irqt_lv; mem[DEV + 1 - BASE] = 0; irqt_cd = irqt + (irqt_rng >> 8) % irqt;
        }
        top->ipl = (prog || irqt) ? (mem[DEV - BASE] & 7) : 0;
        if (dack && top->d_we && !cpu_space && !dfault) {
            wr(top->d_addr, sz, top->d_wdata);
            if (top->d_addr == MAGIC) {
                result = top->d_wdata; reports++;
                if (reports == passes) timing = true, t_start = 0;
                if (reports == passes + 1) break;
            }
        }
        top->clk = 0; top->eval();
        bool ireq_new = top->i_req && !(p_ireq && !iack_now);
        bool dreq_new = top->d_req && (!p_dpend || dack);
        // (a redirect changes the address of a request that stays up: that is a new fetch too)
        if (top->i_req && (ireq_new || ((uint32_t)top->i_addr << 2) != p_iaddr)) {
            i_after_w = p_dpend && !dack && top->d_we;
            // (the window's register: a write to it that was asked for before this fetch counts already)
            uint8_t b = mem[BANK - BASE];
            if (i_after_w && top->d_addr <= BANK && top->d_addr + sz > BANK) b = top->d_wdata >> (8 * (top->d_addr + sz - 1 - BANK));
            i_bank = b;
        }
        if (waits) {
            rng ^= rng << 13; rng ^= rng >> 17; rng ^= rng << 5;
            if (ireq_new) i_wait = rng % (waits + 1);
            if (dreq_new) d_wait = (rng >> 8) % (waits + 1);
        }
        // the processor has stopped when both ports stay quiet: raise the level asked for
        if (top->i_req || top->d_req) idle_clocks = 0;
        else if ((++idle_clocks == 200 && mem[DEV + 3 - BASE] || idle_clocks == 50000) && prog) {     // (an FREM can take 32,900 clocks)
            if (!mem[DEV + 3 - BASE]) { printf("FAIL: stopped and nothing will wake it\n"); return 1; }
            mem[DEV - BASE] = mem[DEV + 3 - BASE]; mem[DEV + 3 - BASE] = 0;
        }
        // the cache control port, for the test program: pulse counts, levels, CAAR at DEV + 8
        if (prog) {
            if (top->cache_clr) mem[DEV + 8 - BASE]++;
            if (top->cache_clre) mem[DEV + 9 - BASE]++;
            mem[DEV + 10 - BASE] = (top->cache_frz << 1) | top->cache_en;
            for (int i = 0; i < 4; i++) mem[DEV + 12 + i - BASE] = top->cache_caar >> (24 - 8 * i);
        }
        if (top->reset_out && !reset_prev) { resets++; mem[BANK - BASE] = 0; }
        if (top->reset_out) reset_len++;
        reset_prev = top->reset_out;
        p_ireq = top->i_req;
        p_iaddr = (uint32_t)top->i_addr << 2;
        p_dpend = top->d_req && !dack;
        top->clk = 1; top->eval();
        if (top->dbg_insn) {
            if (timing) {
                if (t_start == 0 && top->dbg_pc == LOAD) t_start = cyc;
                else if (t_start) {
                    uint16_t op = rd(last_pc, 2);
                    auto &h = hist[op]; h.first++; h.second += cyc - last_insn_cyc;
                    n_insn++;
                }
            }
            if (trace) printf("%8llu %08x %04x\n", (unsigned long long)cyc, top->dbg_pc, rd(top->dbg_pc, 2));
            last_pc = top->dbg_pc; last_insn_cyc = cyc;
        }
    }
    if (reports != passes + 1) { printf("FAIL: did not finish (reports=%d, cycles=%llu)\n", reports, (unsigned long long)cyc); return 1; }
    if (prog) {
        printf("d0=%08x\nresets=%d\n", result, resets);
        for (uint32_t a = 0; a + 4 <= result && a < 0x8000; a += 4) printf("%03x: %08x\n", a, rd(LOGA + a, 4));
        printf("# reset output high for %d clocks in all; clocks %llu; waits 0-%d%s\n", reset_len,
               (unsigned long long)cyc, waits, bad_iack ? "; BAD INTERRUPT ACKNOWLEDGE CYCLE" : "");
        delete top;
        return bad_iack ? 1 : 0;
    }
    // the timed span runs from the first instruction of run() to the instruction at STOP
    uint64_t clocks = last_insn_cyc - t_start;
    if (irqt) printf("interrupts taken %ld, counted by the handler %u%s\n", n_irqt, rd(0x08000320u, 4), bad_iack ? "; BAD INTERRUPT ACKNOWLEDGE CYCLE" : "");
    printf("result d0=%08x instructions=%llu clocks=%llu cpi=%.3f\n", result,
           (unsigned long long)n_insn, (unsigned long long)clocks, n_insn ? (double)clocks / n_insn : 0.0);
    if (getenv("TB_HIST"))
        for (auto &h : hist) printf("  %04x x%llu  %.2f\n", h.first, (unsigned long long)h.second.first,
                                    (double)h.second.second / h.second.first);
    delete top;
    return 0;
}
