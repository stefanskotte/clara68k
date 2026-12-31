// tb_sd32: the SoftIce module's memory controller (rtl/softice/b64_sdram32.v) alone against the model of its
// memory (sdram32_model.h).  Written for this project (session SI1).  NO SOFTICE BOARD EXISTS.
//
// What it does:
//   1. waits for the power-up sequence;
//   2. measures, in clocks from the clock in which the request is first high: the long words of a read of four
//      with the row open, with the bank closed and with another row open in the bank, two clocks apart and in
//      successive clocks; and how many clocks apart the write commands of a full buffer are at the pins;
//      then writes into one open row across four refreshes;
//   3. random traffic: reads of 1 to 4 long words anywhere in a small set of rows of all four banks, writes with
//      every pattern of byte enables, pushed whenever the buffer has room, against a plain copy of the memory;
//      a read is asked for only when the port's own rule allows it (nothing: the controller orders them).
// It ends with status 0 if every long word read was right, the memory's contents equal the copy, the latencies
// are those of docs/SOFTICE.md 3.4 (the table TB_LAT below, per CAS latency and read edge) and the model saw
// no broken rule.
//   tb_sd32 [n=clocks] [seed=N] [sdd=ns] [tac=ns] [fault=N] [sdpin=N] [expect=fail]
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <deque>
#include <map>
#include <string>
#include <vector>
#include "Vb64_sdram32.h"
#include "verilated.h"
#include "sdram32_model.h"
#ifndef MUL
#define MUL 12
#endif
#ifndef TB_CL
#define TB_CL 2
#endif
#ifndef TB_EDGE
#define TB_EDGE 0
#endif

int main(int argc, char **argv) {
    Verilated::commandArgs(argc, argv);
    std::map<std::string, std::string> kv;
    for (int i = 1; i < argc; i++) { const char *e = strchr(argv[i], '='); if (e) kv[std::string(argv[i], e - argv[i])] = e + 1; }
    auto num = [&](const char *k, double d) { return kv.count(k) ? atof(kv[k].c_str()) : d; };
    const bool expect_fail = kv.count("expect") && kv["expect"] == "fail";
    const double P = MUL == 12 ? 11.75 : 140.97 / MUL;
    const double sdd = num("sdd", MUL == 12 ? 0 : 3);
    const long n_run = (long)num("n", 400000);
    uint32_t rs = (uint32_t)num("seed", 1) * 2654435761u + 12345;
    auto rnd = [&]() { rs ^= rs << 13; rs ^= rs >> 17; rs ^= rs << 5; return rs; };
    SdramModel sd; sd.init((uint32_t)num("seed", 1)); sd.tAC = num("tac", -1); sd.pin_fault = (int)num("sdpin", 0);
    std::vector<uint32_t> ref(1u << 23);
    for (uint32_t i = 0; i < (1u << 23); i++) ref[i] = (uint32_t)sd.mem[2 * i] << 16 | sd.mem[2 * i + 1];
    std::deque<std::pair<double, SdPins>> sd_edges;
    auto sd_dq = [&](double t) {
        while (!sd_edges.empty() && sd_edges.front().first <= t) { sd.edge(sd_edges.front().first, sd_edges.front().second); sd_edges.pop_front(); }
        return sd.dq(t);
    };
    Vb64_sdram32 *top = new Vb64_sdram32;
    top->clk = 0; top->rd_req = 0; top->wb_push = 0; top->fault = (uint32_t)num("fault", 0); top->eval();
    long k = 0, errors = 0;
    auto err = [&](const char *s, long a = 0, long b = 0, long c = 0) { if (++errors <= 12) { fprintf(stderr, "FAIL at clock %ld: ", k); fprintf(stderr, s, a, b, c); fprintf(stderr, "\n"); } };
    // the port's side, as registers: what it asks in the next clock
    struct In { bool rd_req = false, rd_seq = false, push = false; uint32_t addr = 0, n = 0; uint64_t din_lo = 0; uint32_t din_hi = 0; } x;
    long t_req = -1; std::vector<long> beats; int got = 0; uint32_t r_la = 0, r_n = 0; bool busy = false;
    long wr_cmds = 0, last_wr = -1; std::vector<long> wr_gap;
    auto tick = [&]() {
        double te = k * P;
        top->dq_i = sd_dq(te);
        top->clk = 1; top->eval();
        // the outputs of this clock
        if (top->rd_beat) {
            if (!busy) err("a long word without a read");
            else {
                uint32_t la = (r_la & ~3u) | top->rd_idx, want = ref[la];
                if (top->rd_idx != ((r_la + got) & 3)) err("long word %ld of the read has place %ld", got, top->rd_idx);
                if (top->rd_data != want) err("read of long word $%06lX: $%08lX, the copy has $%08lX", la, top->rd_data, want);
                beats.push_back(k - t_req); got++;
                if (top->rd_done != (got == (int)r_n + 1)) err("rd_done with long word %ld of %ld", got, r_n + 1);
            }
        }
        if (top->rd_done) { if (!top->rd_beat) err("rd_done without a long word"); busy = false; x.rd_req = false; }
        top->rd_req = x.rd_req; top->rd_addr = x.addr; top->rd_n = x.n; top->rd_seq = x.rd_seq;
        top->wb_push = x.push; top->wb_din = ((uint64_t)x.din_hi << 32) | (uint32_t)x.din_lo;
        top->eval();
        {
            SdPins q;
            q.a = top->sdram_a; q.ba = top->sdram_ba; q.cs_n = top->sdram_cs_n; q.ras_n = top->sdram_ras_n; q.cas_n = top->sdram_cas_n;
            q.we_n = top->sdram_we_n; q.cke = top->sdram_cke; q.dqm = top->sdram_dqm; q.dq = top->dq_o; q.dq_en = ~top->dq_t;
            if (top->dq_oe != (top->dq_t == 0) || (top->dq_t != 0 && top->dq_t != 0xFFFFFFFFu)) err("the 32 enables are not all the same as dq_oe");
            if (!q.cs_n && q.ras_n && !q.cas_n && !q.we_n) { wr_cmds++; if (last_wr >= 0) wr_gap.push_back(k - last_wr); last_wr = k; }
            sd_edges.push_back({te + P / 2 + sdd, q});
        }
        x.push = false;
        top->dq_i = sd_dq(te + P / 2);
        top->clk = 0; top->eval();
        k++;
    };
    auto push = [&](uint32_t la, uint32_t be, uint32_t d) {      // (the caller has seen wb_room)
        x.push = true; x.din_lo = d; x.din_hi = (la << 4) | be;
        for (int b = 0; b < 4; b++) if (be & (8 >> b)) ref[la] = (ref[la] & ~(0xFFu << (24 - 8 * b))) | (d & (0xFFu << (24 - 8 * b)));
    };
    auto read = [&](uint32_t la, uint32_t n, bool seq) {         // asks, and runs until the read is done
        x.rd_req = true; x.addr = la; x.n = n; x.rd_seq = seq; r_la = la; r_n = n; got = 0; beats.clear(); busy = true; t_req = k;
        long lim = k + 400;
        while ((busy || x.rd_req) && k < lim) tick();
        if (busy) err("a read does not end");
        return beats;
    };
    while (!top->ready && k < 40000 * MUL / 12 + 1000) tick();
    if (!top->ready) { fprintf(stderr, "FAIL: the controller is not ready\n"); return 1; }
    fprintf(stderr, "ready after %ld clocks (%.1f us)\n", k, k * P / 1000);
    for (int i = 0; i < 40; i++) tick();

    // 2. the latencies.  la = {row[11:0], bank[1:0], column[8:0]}
    auto la_of = [](uint32_t row, uint32_t bank, uint32_t col) { return row << 11 | bank << 9 | col; };
    auto show = [&](const char *what, const std::vector<long> &b) {
        fprintf(stdout, "%-58s", what); for (long v : b) fprintf(stdout, " %2ld", v); fprintf(stdout, "\n"); return b;
    };
    std::vector<std::vector<long>> lat;
    auto settle = [&]() { while (!top->wb_idle || top->dbg_ref) tick(); for (int i = 0; i < 12; i++) tick(); };
    for (int seq = 0; seq < 2; seq++) {
        const char *s = seq ? "successive" : "two apart";
        char buf[120];
        // (a refresh closes every row: each case is set up and measured between two refreshes)
        for (int c = 0; c < 3; c++) {
            for (;;) {
                settle();
                long k0 = k;
                if (c >= 1) { /* bank 1 closed: nothing to do after a refresh */ }
                if (c == 0) read(la_of(5, 1, 16), 0, false);         // opens row 5 of bank 1
                if (c == 2) read(la_of(6, 1, 16), 0, false);         // another row open in bank 1
                for (int i = 0; i < 12; i++) tick();
                if (c == 1) {                                         // wait for a refresh so that the bank is closed
                    while (!top->dbg_ref) tick();
                    settle(); k0 = k;
                }
                auto b = read(la_of(5, 1, 16 + 1), 3, seq);
                // the measurement counts only if no refresh came between
                if (k - k0 < 200) { snprintf(buf, sizeof buf, "read of 4, %s, %s:", c == 0 ? "row open" : c == 1 ? "bank closed" : "another row open", s); lat.push_back(show(buf, b)); break; }
            }
        }
    }
    {   // one long word, and the writes of a full buffer into an open row
        settle(); read(la_of(9, 2, 40), 0, false); for (int i = 0; i < 6; i++) tick();
        lat.push_back(show("read of 1, row open:", read(la_of(9, 2, 44), 0, false)));
        for (;;) {
            settle(); read(la_of(9, 2, 40), 0, false); for (int i = 0; i < 6; i++) tick();
            long k0 = k; wr_gap.clear(); last_wr = -1;
            for (int i = 0; i < 6; i++) { push(la_of(9, 2, 64 + i), 0xF, 0xA5000000u + i); tick(); }
            while (!top->wb_idle) tick();
            for (int i = 0; i < 4; i++) tick();
            if (k - k0 < 100 && wr_gap.size() == 5) { lat.push_back(show("six writes pushed in successive clocks, row open: apart", wr_gap)); break; }
        }
    }
    static const std::vector<std::vector<long>> TB_LAT =
#if TB_CL == 2 && TB_EDGE != 2
        {{5, 7, 9, 11}, {7, 9, 11, 13}, {9, 11, 13, 15}, {5, 6, 7, 8}, {7, 8, 9, 10}, {9, 10, 11, 12}, {5}, {2, 2, 2, 2, 2}};
#elif TB_EDGE != 2      // latency 3, tRP and tRCD of 3 clocks
        {{6, 8, 10, 12}, {9, 11, 13, 15}, {12, 14, 16, 18}, {6, 7, 8, 9}, {9, 10, 11, 12}, {12, 13, 14, 15}, {6}, {2, 2, 2, 2, 2}};
#else                   // latency 3 taken a clock later
        {{7, 9, 11, 13}, {10, 12, 14, 16}, {13, 15, 17, 19}, {7, 8, 9, 10}, {10, 11, 12, 13}, {13, 14, 15, 16}, {7}, {2, 2, 2, 2, 2}};
#endif
    if (!num("nolat", 0) && lat != TB_LAT) err("the latencies are not those of docs/SOFTICE.md 3.4");

    // writes into one open row for four refresh periods, pushed whenever the buffer has room: every refresh comes
    // due while a write is at the pins (the precharge before it must leave the write's data their time)
    {
        settle(); uint32_t i = 0;
        for (long e = k + 4 * (160 * MUL / 3); k < e; ) {
            if (top->wb_room && !x.push) { push(la_of(77, 3, 8 + (i & 63)), (i % 15) + 1, 0x5A000000u + i * 0x01010101u); i++; }
            tick();
        }
        settle();
        for (uint32_t c = 0; c < 64; c += 4) read(la_of(77, 3, 8 + c), 3, c & 4);
    }
    // a read straight behind writes to the same line: it must see them (the controller orders them)
    for (uint32_t i = 0; i < 24; i++) {
        uint32_t la = la_of(100 + (i & 3), i & 3, 200 + 4 * i);
        for (uint32_t j = 0; j <= (i & 3); j++) { while (!top->wb_room) tick(); push(la + j, 15 - (i % 11), 0xC3000000u + 0x00111111u * i + j); tick(); }
        read(la + (i & 3), 3, i & 4);
    }
    // 3. random traffic over 16 rows of each bank
    long n_rd = 0, n_wr = 0;
    const long end_k = k + n_run;
    while (k < end_k && errors < 50) {
        uint32_t r = rnd();
        uint32_t la = la_of(((r >> 3) & 15) * 257 % 4096, (r >> 7) & 3, ((r >> 9) & 7) * 64 + ((r >> 12) & 15));
        if ((r & 7) < 3) {
            if (top->wb_room && !x.push) { uint32_t be = (r >> 16) & 15; push(la, be ? be : 15, rnd()); n_wr++; }
            tick();
            if ((r >> 20) & 1) for (int i = (r >> 21) & 15; i > 0; i--) tick();
        } else if ((r & 7) < 7) {
            read(la, (r >> 16) & 3, (r >> 18) & 1); n_rd++;
            // (the port drops its request with rd_done and may ask again in the next clock)
            if ((r >> 20) & 1) for (int i = (r >> 21) & 7; i > 0; i--) tick();
        } else for (int i = (r >> 16) & 63; i > 0; i--) tick();
    }
    for (int i = 0; i < 200 || !top->wb_idle; i++) { tick(); if (i > 5000) { err("the write buffer does not empty"); break; } }
    sd_dq(k * P + 1e9);
    {
        long diff = 0;
        for (uint32_t i = 0; i < (1u << 23); i++) {
            uint32_t m = (uint32_t)sd.mem[2 * i] << 16 | sd.mem[2 * i + 1];
            if (m != ref[i] && ++diff <= 4) fprintf(stderr, "  long word $%06X: the memory has $%08X, the copy $%08X\n", i, m, ref[i]);
        }
        if (diff) err("the memory differs from the copy in %ld long words", diff);
    }
    sd.finish(k * P); sd.summary(stderr); errors += sd.errors;
    // the design's own promise, tighter than the data sheet's average: no gap between two refreshes above 7.81 us
    if (sd.max_ref_gap > 7812.5) err("the longest gap between two refreshes is %ld ns (the average allowed is 7,812)", (long)sd.max_ref_gap);
    fprintf(stderr, "tb_sd32 %dx, CAS latency %d, edge %d: %ld clocks, %ld reads, %ld writes, %ld write commands, %ld error(s)\n", MUL, TB_CL, TB_EDGE, k, n_rd, n_wr, wr_cmds, errors);
    bool fail = errors != 0;
    if (expect_fail) { printf(fail ? "must-fail run: failed as it must\n" : "FAIL: a must-fail run passed\n"); return fail ? 0 : 1; }
    printf(fail ? "FAIL\n" : "PASS\n");
    return fail ? 1 : 0;
}
