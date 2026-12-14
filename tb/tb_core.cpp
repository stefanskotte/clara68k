// Verilator test bench for cr68020: a memory model with 2-clock hits on
// both ports, a start-up stub, and clock counting per instruction.
//   tb_core image.bin [passes] [-t]    (image loaded at $08010000, entry there)
// run() is called `passes` times (default 1); the last pass is timed.
#include "Vcr68020.h"
#include "verilated.h"
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <cstdint>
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

int main(int argc, char **argv) {
    Verilated::commandArgs(argc, argv);
    if (argc < 2) { fprintf(stderr, "usage: tb_core image.bin [passes] [-t]\n"); return 2; }
    int passes = argc > 2 ? atoi(argv[2]) : 1;
    bool trace = argc > 3 && !strcmp(argv[3], "-t");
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
    low[4] = pc0 >> 24; low[5] = pc0 >> 16; low[6] = pc0 >> 8; low[7] = pc0;

    Vcr68020 *top = new Vcr68020;
    bool p_ireq = false; uint32_t p_iaddr = 0; bool p_dpend = false;
    uint64_t cyc = 0, t_start = 0, n_insn = 0, last_insn_cyc = 0;
    uint32_t last_pc = 0, result = 0;
    int reports = 0; bool timing = false;
    std::map<uint16_t, std::pair<uint64_t, uint64_t>> hist;   // opcode -> (count, clocks)
    top->rst = 1; top->ipl = 0;
    for (; cyc < 20000000 && !bad_access; cyc++) {
        if (cyc == 4) top->rst = 0;
        top->i_ack = p_ireq; top->i_rdata = p_ireq ? rd(p_iaddr, 4) : 0xDEADBEEF; top->i_berr = 0;
        bool dack = p_dpend && top->d_req;
        top->d_ack = dack; top->d_berr = 0; top->d_avec = 0;
        int sz = top->d_size == 0 ? 1 : top->d_size == 1 ? 2 : 4;
        top->d_rdata = (dack && !top->d_we) ? rd(top->d_addr, sz) : 0xDEADBEEF;
        if (dack && top->d_we) {
            wr(top->d_addr, sz, top->d_wdata);
            if (top->d_addr == MAGIC) {
                result = top->d_wdata; reports++;
                if (reports == passes) timing = true, t_start = 0;
                if (reports == passes + 1) break;
            }
        }
        top->clk = 0; top->eval();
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
    // the timed span runs from the first instruction of run() to the instruction at STOP
    uint64_t clocks = last_insn_cyc - t_start;
    printf("result d0=%08x instructions=%llu clocks=%llu cpi=%.3f\n", result,
           (unsigned long long)n_insn, (unsigned long long)clocks, n_insn ? (double)clocks / n_insn : 0.0);
    if (getenv("TB_HIST"))
        for (auto &h : hist) printf("  %04x x%llu  %.2f\n", h.first, (unsigned long long)h.second.first,
                                    (double)h.second.second / h.second.first);
    delete top;
    return 0;
}
