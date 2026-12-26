// tb/mmu30/tb_p30.cpp: programs on the core as a 68030 with its MMU block (rtl/mmu/cr68030.v), without the adapter
// (row A20, session S5 of docs/MMU_SPEC.md).
//   tb_p30 image.bin [-w N] [-s SEED] [-o PREFIX] [-c CLOCKS] [-q] [-l N [-la X]]
// The image is loaded at address 0 and starts with the reset vectors.  Memory: RAM from 0 to $400000 and from
// $78000000 to $78200000 (where the owner's A1200 has its fast RAM, tests/mmu/chip), both ports
// answering in the clock after the request (the protocol of tb/tb_core.cpp), with 0 to N random wait clocks.
// Devices: $7F000000 a character out, to the file PREFIX.<channel> where the channel is the byte last written to
// $7F000003; $7F000004 a long word written ends the run, with that status; $7F000008 and $7F00000C read the count
// of clocks (low, and the high half as it was when the low half was read).  Any other address ends in a bus error
// and is counted.  The exit status is 0 when the program ended with status 0.
// (S9e) $7F000010, a long word written: an interrupt request.  Bits 26 to 24 are the level and bits 23 to 0 a count
// of clocks; the level is shown on `ipl` that many clocks after the write's acknowledge and stays until its
// interrupt acknowledge cycle, which is answered with the autovector.  A level of 0 takes a request back.  Every
// other CPU space cycle ends in a bus error, as before.
// (T1) -l N: the instruction port behaves as behind an instruction cache with lines of 16 bytes (the whole design's:
// rtl/adapter/b64_icache.v): a fetch from a line that is not held waits N clocks more (the line's fill) and the line
// is then held; a data write into a line drops it.  -la X: the lines' boundaries lie X bytes lower (a line is
// (address + X) / 16), so that a program's place in a line can be chosen without linking it again.  With it the
// bench shows what a board showed first (docs/LOG.md, session T1): a data fault that is decided at once is taken
// before the words behind the instruction have arrived, and its frame has the rerun bits of those words.
#include "Vcr68030.h"
#include "verilated.h"
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <cstdint>
#include <string>
#include <unordered_set>

static const uint32_t SIZE = 0x400000u, DEV = 0x7F000000u, BASE2 = 0x78000000u, SIZE2 = 0x200000u;
static uint8_t mem[SIZE], mem2[SIZE2];
static unsigned long outside = 0;
static bool ok_addr(uint32_t a, int n) { return (a < SIZE && a + n <= SIZE) || (a >= BASE2 && a - BASE2 + n <= SIZE2); }
static uint8_t &m8(uint32_t a) { return a >= BASE2 ? mem2[(a - BASE2) & (SIZE2 - 1)] : mem[a & (SIZE - 1)]; }
static uint32_t rd(uint32_t a, int n) { uint32_t v = 0; for (int i = 0; i < n; i++) v = (v << 8) | m8(a + i); return v; }
static void wr(uint32_t a, int n, uint32_t v) { for (int i = 0; i < n; i++) m8(a + i) = v >> (8 * (n - 1 - i)); }

int main(int argc, char **argv) {
    Verilated::commandArgs(argc, argv);
    if (argc < 2) { fprintf(stderr, "usage: tb_p30 image.bin [-w N] [-s SEED] [-o PREFIX] [-c CLOCKS] [-q]\n"); return 2; }
    int waits = 0; uint32_t rng = 12345; std::string prefix = "build/p30/out"; uint64_t limit = 4000000000ull; bool quiet = false;
    int lfill = 0; uint32_t lofs = 0; std::unordered_set<uint32_t> held; uint64_t n_fill = 0;
    for (int i = 2; i < argc; i++) {
        if (!strcmp(argv[i], "-w") && i + 1 < argc) waits = atoi(argv[++i]);
        else if (!strcmp(argv[i], "-s") && i + 1 < argc) rng = atoi(argv[++i]) * 2654435761u + 1;
        else if (!strcmp(argv[i], "-o") && i + 1 < argc) prefix = argv[++i];
        else if (!strcmp(argv[i], "-c") && i + 1 < argc) limit = strtoull(argv[++i], 0, 0);
        else if (!strcmp(argv[i], "-q")) quiet = true;
        else if (!strcmp(argv[i], "-l") && i + 1 < argc) lfill = atoi(argv[++i]);
        else if (!strcmp(argv[i], "-la") && i + 1 < argc) lofs = strtoul(argv[++i], 0, 0);
    }
    FILE *f = fopen(argv[1], "rb");
    if (!f) { perror(argv[1]); return 2; }
    size_t n = fread(mem, 1, SIZE, f); fclose(f); (void)n;
    FILE *out[4] = {0, 0, 0, 0}; int chan = 0;
    Vcr68030 *top = new Vcr68030;
    bool p_ireq = false, p_dpend = false, i_after_w = false, ended = false;
    uint32_t p_iaddr = 0, status = 0, clk_hi = 0; int i_wait = 0, d_wait = 0;
    int irq_lvl = 0, irq_now = 0; long irq_cd = 0;
    uint64_t cyc = 0, n_walk = 0, n_insn = 0, n_data = 0, n_fetch = 0, tr_clocks = 0;
    top->rst = 1; top->ipl = 0;
    for (; cyc < limit && !ended; cyc++) {
        if (cyc == 4) top->rst = 0;
        if (top->halted && !top->rst) { fprintf(stderr, "tb_p30: the processor halted at clock %llu\n", (unsigned long long)cyc); break; }
        bool iack_now = p_ireq && i_wait == 0;
        if (p_ireq && i_wait) i_wait--;
        bool ifault = iack_now && !ok_addr(p_iaddr, 4);
        if (ifault) outside++;
        top->i_ack = iack_now; top->i_rdata = (iack_now && !ifault) ? rd(p_iaddr, 4) : 0xDEADBEEF; top->i_berr = ifault;
        if (iack_now) n_fetch++;
        bool dack = p_dpend && top->d_req && d_wait == 0;
        if (p_dpend && top->d_req && d_wait) d_wait--;
        int sz = top->d_size == 0 ? 1 : top->d_size == 1 ? 2 : top->d_size == 3 ? 3 : 4;
        uint32_t a = top->d_addr;
        bool cpu_space = top->d_fc == 7, dev = !cpu_space && ((a & 0xFFFFFFF0u) == DEV || a == DEV + 16);
        bool iack = dack && cpu_space && irq_now && !top->d_we && top->d_size == 0 && a == 0xFFFFFFF1u + 2u * irq_now;
        bool dfault = dack && !iack && (cpu_space || (!dev && !ok_addr(a, sz)));
        if (dfault && !cpu_space) outside++;
        top->d_ack = dack && !dfault; top->d_berr = dfault; top->d_avec = iack;
        if (irq_cd > 0 && --irq_cd == 0) irq_now = irq_lvl;
        if (iack) irq_now = 0;
        top->ipl = irq_now;
        uint32_t v = 0xDEADBEEF;
        if (dack && !top->d_we && !dfault && !iack) {
            if (dev) { if (a == DEV + 8) { v = (uint32_t)cyc; clk_hi = cyc >> 32; } else if (a == DEV + 12) v = clk_hi; else v = 0; }
            else v = rd(a, sz);
        }
        top->d_rdata = v;
        // (what a fetch sees of a write that is still waiting: as tb/tb_core.cpp, docs/ADAPTER_SPEC.md)
        if (iack_now && !ifault && i_after_w && top->d_req && top->d_we && !dev && !cpu_space && ok_addr(a, sz)
            && a + sz > p_iaddr && a < p_iaddr + 4) {
            uint32_t sv = rd(a, sz);
            wr(a, sz, top->d_wdata); top->i_rdata = rd(p_iaddr, 4); wr(a, sz, sv);
        }
        if (dack) { i_after_w = false; n_data++; if (top->d_walk) n_walk++; }
        if (dack && top->d_we && !dfault) {
            if (dev) {
                if (a == DEV + 3) chan = top->d_wdata & 3;
                else if (a == DEV) {
                    if (!out[chan]) { out[chan] = fopen((prefix + "." + std::to_string(chan)).c_str(), "wb"); if (!out[chan]) { perror("output"); return 2; } }
                    fputc(top->d_wdata & 0xFF, out[chan]);
                    if (chan == 0 && !quiet) { fputc(top->d_wdata & 0xFF, stderr); }
                } else if (a == DEV + 4) { status = top->d_wdata; ended = true; }
                else if (a == DEV + 16) { irq_lvl = (top->d_wdata >> 24) & 7; irq_cd = (top->d_wdata & 0xFFFFFF) + 1; if (!irq_lvl) { irq_now = 0; irq_cd = 0; } }
            } else { wr(a, sz, top->d_wdata); if (lfill) { held.erase((a + lofs) >> 4); held.erase((a + lofs + sz - 1) >> 4); } }
        }
        top->clk = 0; top->eval();
        bool ireq_new = top->i_req && !(p_ireq && !iack_now);
        bool dreq_new = top->d_req && (!p_dpend || dack);
        if (top->i_req && (ireq_new || ((uint32_t)top->i_addr << 2) != p_iaddr)) i_after_w = p_dpend && !dack && top->d_we;
        if (waits) {
            rng ^= rng << 13; rng ^= rng >> 17; rng ^= rng << 5;
            if (ireq_new) i_wait = rng % (waits + 1);
            if (dreq_new) d_wait = (rng >> 8) % (waits + 1);
        }
        if (lfill && ireq_new) {
            if (!waits) i_wait = 0;
            uint32_t ln = (((uint32_t)top->i_addr << 2) + lofs) >> 4;
            if (!held.count(ln)) { held.insert(ln); i_wait += lfill; n_fill++; }
        }
        p_ireq = top->i_req; p_iaddr = (uint32_t)top->i_addr << 2; p_dpend = top->d_req && !dack;
        if (top->tr_on) tr_clocks++;
        top->clk = 1; top->eval();
        if (top->dbg_insn) n_insn++;
    }
    for (int i = 0; i < 4; i++) if (out[i]) fclose(out[i]);
    fprintf(stderr, "tb_p30: %s, status %08x; %llu clocks (%llu with translation on), %llu instructions, %llu fetches, %llu data accesses (%llu of searches), %lu outside memory; waits 0-%d; %llu line fills of %d clocks\n",
            ended ? "ended" : "DID NOT END", status, (unsigned long long)cyc, (unsigned long long)tr_clocks, (unsigned long long)n_insn,
            (unsigned long long)n_fetch, (unsigned long long)n_data, (unsigned long long)n_walk, outside, waits, (unsigned long long)n_fill, lfill);
    delete top;
    return ended && status == 0 ? 0 : 1;
}
