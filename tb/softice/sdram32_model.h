// Model of the SDRAM on the SoftIce module (IS42S32160F-6: 4 banks x 8,192 rows x 512 columns x 32 bits,
// 64 MB), for the Verilator benches of a build with B64_SD32 (session SI1; docs/SOFTICE.md section 3).
// NO SOFTICE BOARD EXISTS: this is a model from the data sheet, checked against no chip.
//
// Written from scratch for this project (clean-room rule in CLAUDE.md), from the IS42S32160F data sheet (ISSI,
// revision C): the command table, the descriptions of the commands, the initialisation, the mode register, the
// read and write descriptions and the AC table and the table of latencies of the -6 part; and from this
// project's own model of the 16-bit memory (tb/adapter/sdram_model.h), whose interface to the benches it keeps.
// No text or figure of the data sheet is here; docs/SOFTICE.md 3.1 has the numbers in this project's own table.
//
// The model stores data and reports every command that breaks a rule:
//   - power-up: no command before 100 us of clock, and the four data masks high for that long; then precharge
//     all, at least two refreshes, and the mode register, before the first activate;
//   - the mode register must ask for what the model has: sequential bursts of 1, 2, 4 or 8, CAS latency 2 or
//     3, single-location writes;
//   - activate: the bank is idle, tRP after its precharge, tRC after its last activate and after a refresh,
//     tRRD after an activate in another bank;
//   - read, write: the bank is active, tRCD after the activate, no auto precharge (not modelled); a write
//     only when no read data is on its way, with all 32 data pins driven;
//   - precharge: tRAS after the activate, tDPL after the last write data;
//   - a row is open for 100 us at most;
//   - refresh: all banks idle, tRP after the precharge, tRC after the last refresh; 8,192 refreshes in 64 ms;
//   - mode register set: all banks idle; the next command 2 clocks and 12 ns later;
//   - the clock's period is 6 ns at least with CAS latency 3 and 10 ns with 2;
//   - the FPGA never drives a data pin while the memory does.
// Read data is valid from the access time after a clock edge (5.4 ns with latency 3, 6 ns with latency 2: this
// part is slower there than the 16-bit one) to the hold time after the next one, and random in between and
// when the memory does not drive.  A data mask takes its byte off the pins two clocks later.
//
// `mem` holds 16-bit words by the memory's byte address divided by two, as the 16-bit model does, so that the
// benches' own looks into the memory (word()) are the same: the long word with address la (row, bank, column)
// is mem[2 * la] on data lines 31-16 and mem[2 * la + 1] on 15-0.
//
// `pin_fault` plants a fault of the board between the FPGA's pins and the memory, for the must-fail runs
// (tb/softice/README.md): 1 mask 2 never reaches the memory (low), 2 masks 1 and 2 exchanged, 3 data lines 8
// and 9 joined, 4 mask 0 stuck high, 5 data lines 15 and 31 joined, 6 data line 20 open (the memory sees low,
// the FPGA reads what it likes), 7 address line 8 stuck low at the memory.
#pragma once
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <deque>
#include <vector>

struct SdPins {
    uint16_t a = 0; uint8_t ba = 0;
    bool cs_n = true, ras_n = true, cas_n = true, we_n = true, cke = true;
    uint8_t dqm = 0;             // bit 3: data lines 31-24 ... bit 0: 7-0
    uint32_t dq = 0, dq_en = 0;  // what the FPGA drives, per bit
};

class SdramModel {
public:
    // the -6 part
    double tAC = -1, tAC3 = 5.4, tAC2 = 6.0, tOH = 2.5;   // tAC: if not negative, the access time whatever the latency (the bench's tac=)
    int    pin_fault = 0;
    double tCK3 = 6.0, tCK2 = 10.0;      // the shortest clock period with CAS latency 3 and 2
    double tRC = 60, tRAS = 42, tRASmax = 100000, tRP = 18, tRCD = 18, tRRD = 12, tDPL = 12, tMRD = 12;
    double tPWR = 100000, tREF = 64e6;
    int    errors = 0, max_errors = 20;
    long   n_act = 0, n_rd = 0, n_wr = 0, n_pre = 0, n_ref = 0, n_bst = 0, n_words = 0;
    double max_ref_gap = 0;
    std::vector<uint16_t> mem;

    void init(uint32_t seed) {
        rng = seed * 2654435761u + 12345u; if (!rng) rng = 1;
        mem.resize(1u << 25);
        uint32_t x = rng;
        for (auto &w : mem) { x ^= x << 13; x ^= x >> 17; x ^= x << 5; w = (uint16_t)x; }   // unknown contents at power-up
    }
    // The FPGA was configured again: its contents are lost and the whole power-up sequence must come once
    // more.  A bank may have been left open (no refresh, no precharge meanwhile: nothing can prevent that).
    void restart(double t, uint32_t seed) {
        init(seed); t0 = t; stage = 0; n_init_ref = 0; mode_set = false; rd_on = false; refs.clear(); t_ref = -1e18; dqm_said = false;
        out_prev = out_cur = pipe = pipe3 = Out();
        for (auto &b : bank) if (b.active) { b.t_act = t; b.stale = true; }
    }
    // a word of the memory by the SDRAM's byte address (docs/ADAPTER_SPEC.md 12.2): for the bench
    uint16_t &word(uint32_t byte_addr) { return mem[(byte_addr >> 1) & 0x1FFFFFF]; }

    // one rising edge of the SDRAM's clock
    void edge(double t, const SdPins &pin) {
        SdPins p = pin;
        if (pin_fault == 1) p.dqm &= ~4;
        if (pin_fault == 2) p.dqm = (uint8_t)((p.dqm & 9) | ((p.dqm & 2) << 1) | ((p.dqm & 4) >> 1));
        if (pin_fault == 4) p.dqm |= 1;
        if (pin_fault == 6) { p.dq &= ~(1u << 20); }
        if (pin_fault == 7) p.a &= ~0x100;
        p.dq = join(p.dq);
        if (t0 < 0) t0 = t;
        n_edge++;
        // the data pins: nobody else may drive while the SDRAM does (it lets go within the clock after its last word)
        if (p.dq_en && (out_cur.en || pipe.en)) err(t, "the FPGA drives the data pins while the SDRAM does");
        if (mode_set && !ck_said && t - t_edge < (cl == 3 ? tCK3 : tCK2) - EPS) {
            ck_said = true; err(t, "a clock period of %.2f ns with CAS latency %d (the shortest is %.0f)", t - t_edge, cl, cl == 3 ? tCK3 : tCK2);
        }
        out_prev = out_cur; out_cur = pipe; t_edge = t; pipe = Out();
        int cmd = p.cs_n ? 7 : ((p.ras_n ? 4 : 0) | (p.cas_n ? 2 : 0) | (p.we_n ? 1 : 0));
        if (!p.cke) err(t, "CKE is low (not modelled)");
        if (n_edge > 2 && t - t0 < tPWR && (pin.dqm & 15) != 15 && !dqm_said) { dqm_said = true; err(t, "a data mask is low %.0f ns after power-up (all four must be high for the first 100 us)", t - t0); }
        if (cmd != 7) {
            if (t - t0 < tPWR) err(t, "a command %.0f ns after power-up (100 us of clock must pass first)", t - t0);
            if (t - t_mrs < tMRD - EPS) err(t, "a command %.1f ns after the mode register set (tMRD is %.0f)", t - t_mrs, tMRD);
            if (n_edge - e_mrs < 2) err(t, "a command %ld clock after the mode register set (2 are needed)", n_edge - e_mrs);
            if (stage == 0 && !(cmd == 2 && (p.a & 0x400))) err(t, "the first command after power-up must be precharge all");
        }
        int b = p.ba & 3;
        switch (cmd) {
        case 7: break;                                                         // no operation
        case 6: n_bst++; rd_on = false; break;                                 // burst stop
        case 5: case 4: {                                                      // read, write
            bool rd = cmd == 5;
            if (!ready(t, rd ? "read" : "write")) break;
            if (!bank[b].active) { err(t, "%s in bank %d, which has no open row", rd ? "read" : "write", b); break; }
            if (t - bank[b].t_act < tRCD - EPS) err(t, "%s %.1f ns after the activate (tRCD is %.0f)", rd ? "read" : "write", t - bank[b].t_act, tRCD);
            if (p.a & 0x400) err(t, "auto precharge is not modelled");
            uint32_t col = p.a & 0x1FF;
            if (rd) {
                n_rd++; rd_on = true; rd_bank = b; rd_col = col; rd_i = 0;
            } else {
                n_wr++; rd_on = false;
                if (out_cur.en) err(t, "a write while read data is still on the data pins");
                if (p.dq_en != 0xFFFFFFFFu) err(t, "a write with the data pins not driven");
                uint32_t i = ((uint32_t)bank[b].row << 11) | ((uint32_t)b << 9) | col;
                uint32_t m = mask(p.dqm), v = ((uint32_t)mem[2 * i] << 16) | mem[2 * i + 1];
                v = (v & ~m) | (p.dq & m);
                mem[2 * i] = (uint16_t)(v >> 16); mem[2 * i + 1] = (uint16_t)v;
                bank[b].t_wr = t;
            }
            break; }
        case 3:                                                                // activate
            n_act++;
            if (!ready(t, "activate")) break;
            if (bank[b].active) { err(t, "activate in bank %d, which already has an open row", b); break; }
            if (t - bank[b].t_pre < tRP - EPS) err(t, "activate %.1f ns after the precharge (tRP is %.0f)", t - bank[b].t_pre, tRP);
            if (t - bank[b].t_act < tRC - EPS) err(t, "activate %.1f ns after the last activate of the bank (tRC is %.0f)", t - bank[b].t_act, tRC);
            if (t - t_ref < tRC - EPS) err(t, "activate %.1f ns after a refresh (tRC is %.0f)", t - t_ref, tRC);
            for (int k = 0; k < 4; k++)
                if (k != b && t - bank[k].t_act < tRRD - EPS) err(t, "activate %.1f ns after an activate in another bank (tRRD is %.0f)", t - bank[k].t_act, tRRD);
            bank[b].active = true; bank[b].stale = false; bank[b].row = p.a & 0x1FFF; bank[b].t_act = t; bank[b].t_wr = -1e18;
            break;
        case 2:                                                                // precharge: one bank, or all
            n_pre++;
            for (int k = 0; k < 4; k++) {
                if (!(p.a & 0x400) && k != b) continue;
                if (bank[k].active) {
                    if (t - bank[k].t_act < tRAS - EPS) err(t, "precharge %.1f ns after the activate (tRAS is %.0f)", t - bank[k].t_act, tRAS);
                    if (t - bank[k].t_wr < tDPL - EPS) err(t, "precharge %.1f ns after write data (tDPL is %.0f)", t - bank[k].t_wr, tDPL);
                    if (t - bank[k].t_act > tRASmax && !bank[k].stale) err(t, "a row was open for %.0f ns (the maximum is 100,000)", t - bank[k].t_act);
                }
                if (rd_on && rd_bank == k) rd_on = false;
                bank[k].active = false; bank[k].t_pre = t;
            }
            if (stage == 0 && (p.a & 0x400)) stage = 1;
            break;
        case 1: {                                                              // refresh
            n_ref++;
            if (stage == 0) break;
            for (int k = 0; k < 4; k++) {
                if (bank[k].active) { err(t, "refresh while bank %d has an open row", k); break; }
                if (t - bank[k].t_pre < tRP - EPS) { err(t, "refresh %.1f ns after a precharge (tRP is %.0f)", t - bank[k].t_pre, tRP); break; }
                if (t - bank[k].t_act < tRC - EPS) { err(t, "refresh %.1f ns after an activate (tRC is %.0f)", t - bank[k].t_act, tRC); break; }
            }
            if (t - t_ref < tRC - EPS) err(t, "refresh %.1f ns after the last refresh (tRC is %.0f)", t - t_ref, tRC);
            if (n_init_ref < 2) n_init_ref++;
            if (!refs.empty() && t - refs.back() > max_ref_gap) max_ref_gap = t - refs.back();
            t_ref = t; refs.push_back(t);
            if (refs.size() > 8192) refs.pop_front();
            if (refs.size() == 8192 && t - refs.front() > tREF && !ref_said) {
                ref_said = true; err(t, "the last 8,192 refreshes took %.2f ms (the limit is 64)", (t - refs.front()) / 1e6);
            }
            break; }
        case 0:                                                                // mode register set
            if (stage == 0) break;
            for (int k = 0; k < 4; k++) if (bank[k].active) { err(t, "mode register set while bank %d has an open row", k); break; }
            mode = p.a & 0x1FFF; mode_set = true; e_mrs = n_edge; t_mrs = t;
            cl = (mode >> 4) & 7; bl = 1 << (mode & 7);
            if ((mode & 7) > 3) err(t, "mode register $%03X: full-page bursts are not modelled", mode);
            if (mode & 8) err(t, "mode register $%03X: interleaved bursts are not modelled", mode);
            if (cl != 2 && cl != 3) err(t, "mode register $%03X: CAS latency %d does not exist", mode, cl);
            if (!(mode & 0x200)) err(t, "mode register $%03X: burst writes are not modelled", mode);
            if (mode & 0x1D80) err(t, "mode register $%03X: reserved bits are set", mode);
            break;
        }
        // read data: the word fetched at this edge is valid at the pins `cl` edges later.  With CAS
        // latency 2 it is driven after the next edge; with 3, one edge more.  A data mask at this
        // edge takes the word's byte off the pins (two clocks later, which is the same moment for
        // latency 2; the model has that latency only for the mask).
        if (rd_on) {
            uint32_t c = (rd_col & ~(uint32_t)(bl - 1)) | ((rd_col + rd_i) & (uint32_t)(bl - 1));
            uint32_t i = ((uint32_t)bank[rd_bank].row << 11) | ((uint32_t)rd_bank << 9) | c;
            Out o; o.v = ((uint32_t)mem[2 * i] << 16) | mem[2 * i + 1];
            o.en = mask(p.dqm);
            n_words++;
            if (cl == 3) { pipe = pipe3; pipe3 = o; } else pipe = o;
            if (++rd_i >= bl) rd_on = false;
        } else if (cl == 3) { pipe = pipe3; pipe3 = Out(); }
        if ((n_edge & 255) == 0)
            for (int k = 0; k < 4; k++)
                if (bank[k].active && !bank[k].stale && t - bank[k].t_act > tRASmax && !open_said) { open_said = true; err(t, "a row has been open for more than 100,000 ns"); }
    }

    // what the data pins show at time t (t is not before the last edge given to edge())
    uint32_t dq(double t) {
        uint32_t v = 0, known = 0;
        const double ac = tAC >= 0 ? tAC : cl == 3 ? tAC3 : tAC2;
        if (t < t_edge + tOH) { v = out_prev.v; known = out_prev.en; }          // still the word before the edge
        else if (t >= t_edge + ac) { v = out_cur.v; known = out_cur.en; }       // the word after it
        if (pin_fault == 6) known &= ~(1u << 20);
        return join((v & known) | (rnd() & ~known));
    }

    // at the end of a run
    void finish(double t) {
        if (refs.size() == 8192 && t - refs.front() > tREF + 1e6 && !ref_said) err(t, "the last 8,192 refreshes took more than 64 ms");
        if (mode_set && t - t0 > tPWR + tREF && refs.size() < 8192) err(t, "only %zu refreshes in %.1f ms", refs.size(), (t - t0) / 1e6);
    }
    void summary(FILE *f) const {
        fprintf(f, "SDRAM (32 data lines): mode $%03X, %ld activates, %ld reads (%ld long words), %ld writes, %ld precharges, %ld burst stops, "
                   "%ld refreshes (longest gap %.2f us), rule errors %d\n",
                mode, n_act, n_rd, n_words, n_wr, n_pre, n_bst, n_ref, max_ref_gap / 1000.0, errors);
    }

private:
    static constexpr double EPS = 0.01;
    struct Out { uint32_t v = 0, en = 0; };
    static uint32_t mask(uint8_t dqm) { return ((dqm & 8) ? 0 : 0xFF000000u) | ((dqm & 4) ? 0 : 0x00FF0000u) | ((dqm & 2) ? 0 : 0x0000FF00u) | ((dqm & 1) ? 0 : 0x000000FFu); }
    // two data lines joined on the board: both show the AND of the two
    uint32_t join(uint32_t v) const {
        int a = pin_fault == 3 ? 8 : pin_fault == 5 ? 15 : -1, b = pin_fault == 3 ? 9 : 31;
        if (a < 0) return v;
        uint32_t x = (v >> a) & (v >> b) & 1;
        return (v & ~((1u << a) | (1u << b))) | (x << a) | (x << b);
    }
    struct Bank { bool active = false, stale = false;     // stale: open since before a restart, its data lost
                  int row = 0; double t_act = -1e18, t_pre = -1e18, t_wr = -1e18; };
    Bank bank[4];
    Out out_prev, out_cur, pipe, pipe3;
    double t0 = -1, t_edge = -1e18, t_ref = -1e18, t_mrs = -1e18;
    long n_edge = 0, e_mrs = -100;
    int stage = 0, n_init_ref = 0, mode = 0, cl = 2, bl = 1;
    bool mode_set = false, rd_on = false, ref_said = false, open_said = false, ready_said = false, ck_said = false, dqm_said = false;
    int rd_bank = 0; uint32_t rd_col = 0; int rd_i = 0;
    std::deque<double> refs;
    uint32_t rng = 1;
    uint32_t rnd() { rng ^= rng << 13; rng ^= rng >> 17; rng ^= rng << 5; return rng; }
    bool ready(double t, const char *what) {
        if (stage == 1 && n_init_ref >= 2 && mode_set) return true;
        if (!ready_said) { ready_said = true; err(t, "%s before the power-up sequence is complete (precharge all, two refreshes, mode register)", what); }
        return false;
    }
    template <typename... A> void err(double t, const char *fmt, A... a) {
        errors++;
        if (errors <= max_errors) { fprintf(stderr, "CHECK [%.1f ns, SDRAM]: ", t); fprintf(stderr, fmt, a...); fprintf(stderr, "\n"); }
    }
    void err(double t, const char *msg) { err(t, "%s", msg); }
};
