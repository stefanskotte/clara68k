// sdmode_model.h: a model of an SD card in its own mode (the command line, four data lines), for bench test 0h
// (rtl/a7/a7_0h_sd4.v, tb/a7/tb_sd4.cpp; session D2, 29 December 2026).  Written for this project from general
// knowledge of the card's bus; it has only what the test uses, and it counts everything else as an error:
//   - commands of 48 bits on the command line, taken at the clock's rising edges, their CRC-7 checked; answers of
//     48 bits (and 136 for CMD2) four clocks after the command's end
//   - CMD0, CMD8, CMD55 + ACMD41 (ready after `ready_after` questions), CMD2, CMD3, CMD7, CMD16, ACMD6 (one line or
//     four), CMD6 (the switch to high speed: a status block of 512 bits), CMD17, CMD18, CMD12, CMD13
//   - a block on the data lines: a start bit, the data (on four lines a nibble a clock, the high one first), a
//     CRC-16 for each line, an end bit
//   - timing: the card's outputs change `dly_ds` ns after the clock's FALLING edge, and in high speed mode `dly_hs`
//     ns after its RISING edge, and for `unc_ns` before a change a line reads as either level; the bench asks for
//     a line's level at a time
//   - the card's own pauses as TIMES: `first_ns` before a stream's first block (counted from the end of the
//     answer), `each_ns` before each later block
//   - the clock's limits: 400 kHz until the card has its address, 25 MHz after, 50 MHz in high speed mode.  A clock
//     above 25 MHz at a card that did not switch is counted in `over` (the test does that on purpose, as the Amiga
//     design does), anything else in `errors`
//   - faults: `max_mhz` (above it the card's outputs are nonsense), `flip` (one wrong bit on line `flip_line` in
//     every flip-th block of a stream), `stall` (no block after that many blocks of streams)
//   - ANY OTHER COMMAND IS AN ERROR, and a write command is counted in `n_write` as well
#ifndef SDMODE_MODEL_H
#define SDMODE_MODEL_H
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <deque>
#include <vector>

struct SdModeCard {
    // ---- what kind of card ----
    bool     present = true, hs_ok = true, has_c6 = true, ccs = true;
    int      ready_after = 2;
    uint16_t rca = 0xB368;
    double   dly_ds = 8.0, dly_hs = 9.0;
    double   first_ns = 0, each_ns = 0;
    double   max_mhz = 0;
    int      flip = 0, flip_line = 0;
    long     stall = 0;
    uint32_t rs = 20261229u;
    // ---- what it saw ----
    long     errors = 0, n_write = 0, over = 0, n_cmd[64] = {0};
    bool     hs = false, w4 = false;
    struct Blk { int kind; bool first, w4, flipped; double per, t_arm, t_start, t_end; uint64_t lba; };
    std::vector<Blk> log;

    // ---- a line the card drives: its level at a time ----
    // (for `unc` ns before a change the level is not to be relied on: a line that changes reads as either level)
    struct Out {
        int cur = 1, nxt = 1; double tc = 0, unc = 0;
        int  get(double t) const
        {
            if (cur != nxt && t < tc && t >= tc - unc) { static uint32_t r = 99u; r = r * 1664525u + 1013904223u; return (r >> 13) & 1; }
            return t >= tc ? nxt : cur;
        }
        void set(int v, double t, double at) { cur = t >= tc ? nxt : cur; nxt = v; tc = at; }
    };
    double   unc_ns = 5.0;
    Out oc, od[4];
    int cmd(double t) const { return oc.get(t); }
    int dat(double t) const { return od[0].get(t) | od[1].get(t) << 1 | od[2].get(t) << 2 | od[3].get(t) << 3; }

    // the bench: the clock's level, the command line as the host drives it (-1: it does not), the time
    void pins(int clk, int host_cmd, double t)
    {
        if (clk == last_clk) return;
        last_clk = clk;
        if (clk) {
            if (t_rise > 0) { per = t - t_rise; limits(); }
            t_rise = t;
            if (hs) launch(t);
            if (host_cmd >= 0 && cdrv) { err("the host and the card drive the command line at the same time"); }
            int b = host_cmd >= 0 ? host_cmd : 1;
            if (rxn < 0) { if (host_cmd == 0) { rxn = 1; rxsh = 0; } }
            else {
                if (host_cmd < 0) { err("the host let go of the command line inside a command"); rxn = -1; }
                else { rxsh = rxsh << 1 | (uint64_t)b; if (++rxn == 48) { rxn = -1; command(rxsh, t); } }
            }
        } else if (!hs) launch(t);
    }

private:
    enum { IDLE, READY, IDENT, STBY, TRAN, DATA };
    int      state = IDLE, last_clk = 0, rxn = -1, rwait = 0, polls = 0, kind = 0;
    uint64_t rxsh = 0, lba = 0;
    double   t_rise = 0, per = 1e9;
    bool     cdrv = false, app = false, multi = false, first = false, pending_hs = false, said_over = false;
    long     dwait = -1, n18 = 0;
    std::deque<int> rq;
    std::deque<uint8_t> dq;
    Blk      cur;
    uint32_t rnd() { rs = rs * 1664525u + 1013904223u; return rs >> 8; }
    void err(const char *what) { errors++; if (errors < 20) printf("CARD: WRONG: %s\n", what); }
    void limits()
    {
        if (state < STBY) { if (per < 2499.0) err("the clock is faster than 400 kHz before the card has its address"); }
        else if (hs) { if (per < 19.9) err("the clock is faster than 50 MHz"); }
        else if (per < 39.9) {
            if (per < 19.9) err("the clock is faster than 50 MHz");
            else { over++; if (!said_over) { said_over = true; printf("CARD: the clock is above 25 MHz and the card did not switch to high speed\n"); } }
        }
    }
    static int crc7(uint64_t v, int nbits)
    {
        int c = 0;
        for (int i = nbits - 1; i >= 0; i--) { int b = (int)(v >> i) & 1; int f = ((c >> 6) ^ b) & 1; c = (c << 1) & 0x7F; if (f) c ^= 0x09; }
        return c;
    }
    void answer(int idx, uint32_t payload, bool crc_valid = true)
    {
        uint64_t v = (uint64_t)idx << 32 | payload;              // 0, 0, the index, 32 bits
        int c = crc_valid ? crc7(v, 40) : 0x7F;
        rq.clear();
        for (int i = 39; i >= 0; i--) rq.push_back((int)(v >> i) & 1);
        for (int i = 6; i >= 0; i--) rq.push_back((c >> i) & 1);
        rq.push_back(1);
        rwait = 4;
    }
    uint32_t status(bool a) const { return (uint32_t)state << 9 | (a ? 0x20u : 0u) | 0x100u; }
    long cycles(double ns) const { long n = (long)std::ceil(ns / per); return n < 2 ? 2 : n; }
    void block_after_answer(int k, uint64_t l, bool many, double t)
    {
        kind = k; lba = l; multi = many; first = true;
        dwait = 4 + 48 + cycles(k == 6 ? 0 : first_ns);
        cur.t_arm = t;
    }
    void command(uint64_t sh, double t)
    {
        int idx = (int)(sh >> 40) & 63, crc = (int)(sh >> 1) & 127;
        uint32_t arg = (uint32_t)(sh >> 8);
        if (!((sh >> 46) & 1) || !(sh & 1)) { err("a command's frame"); return; }
        if (crc7(sh >> 8, 40) != crc) { err("a command's check sum"); return; }
        if (!present) return;
        n_cmd[idx]++;
        bool a = app; app = false;
        if (state == DATA && idx != 12) { err("a command other than CMD12 while a stream is open"); return; }
        if (!dq.empty() && idx != 12) { err("a command while a block is on the data lines"); }
        if (a && idx == 41) {
            if (state != IDLE) { err("ACMD41 after the start-up"); return; }
            polls++;
            bool rdy = polls >= ready_after;
            answer(63, 0x00FF8000u | (rdy ? 0x80000000u | (ccs ? 0x40000000u : 0u) : 0u), false);
            if (rdy) state = READY;
            return;
        }
        if (a && idx == 6) {
            if (state != TRAN) { err("ACMD6 outside the transfer state"); return; }
            if (arg != 0 && arg != 2) { err("ACMD6 with a width that is not one line or four"); return; }
            w4 = arg == 2; answer(6, status(true)); return;
        }
        if (a) { err("an application command that is not in the test"); return; }
        switch (idx) {
        case 0: state = IDLE; hs = false; w4 = false; polls = 0; rq.clear(); dq.clear(); dwait = -1; break;
        case 8: if (state != IDLE) { err("CMD8 after the start-up"); break; } answer(8, arg & 0xFFF); break;
        case 55:
            if (state >= STBY && (arg >> 16) != rca) { err("CMD55 with another card's address"); break; }
            app = true; answer(55, status(true)); break;
        case 2:
            if (state != READY) { err("CMD2 in the wrong state"); break; }
            rq.clear(); rq.push_back(0); rq.push_back(0); for (int i = 0; i < 6; i++) rq.push_back(1);
            for (int i = 0; i < 127; i++) rq.push_back((int)rnd() & 1);
            rq.push_back(1); rwait = 4; state = IDENT; break;
        case 3: if (state != IDENT) { err("CMD3 in the wrong state"); break; } answer(3, (uint32_t)rca << 16 | 0x0500); state = STBY; break;
        case 7:
            if (state != STBY || (arg >> 16) != rca) { err("CMD7 in the wrong state or with another address"); break; }
            answer(7, status(false)); state = TRAN; break;
        case 16: if (state != TRAN || arg != 512) { err("CMD16"); break; } answer(16, status(false)); break;
        case 13: answer(13, status(false)); break;
        case 6:
            if (state != TRAN) { err("CMD6 outside the transfer state"); break; }
            if (!has_c6) break;                                  // a card without the command does not answer
            answer(6, status(false));
            pending_hs = (arg >> 31) && (arg & 15) == 1 && hs_ok;
            block_after_answer(6, 0, false, t); break;
        case 17: case 18:
            if (state != TRAN) { err("a read command outside the transfer state"); break; }
            if (!ccs && (arg & 511)) { err("a read at an address that is not a sector's"); break; }
            answer(idx, status(false));
            block_after_answer(idx, ccs ? arg : arg / 512, idx == 18, t);
            if (idx == 18) state = DATA;
            break;
        case 12:
            if (state != DATA) { err("CMD12 with no stream open"); break; }
            dq.clear(); dwait = -1; multi = false; state = TRAN; answer(12, status(false)); break;
        case 24: case 25: case 32: case 33: case 38: case 27: case 28: case 29: case 42:
            n_write++; err("A COMMAND THAT WRITES TO THE CARD"); break;
        default: err("a command that is not in the test"); break;
        }
    }
    static uint16_t crc16(const std::vector<int> &bits)
    {
        uint16_t c = 0;
        for (int b : bits) { int f = ((c >> 15) ^ b) & 1; c = (uint16_t)(c << 1); if (f) c ^= 0x1021; }
        return c;
    }
    void build()
    {
        int nbytes = kind == 6 ? 64 : 512;
        std::vector<uint8_t> by(nbytes, 0);
        if (kind == 6) by[16] = pending_hs ? 0x01 : 0x0F;
        else { uint32_t r = (uint32_t)lba * 2654435761u + 77u; for (auto &b : by) { r = r * 1664525u + 1013904223u; b = (uint8_t)(r >> 16); } }
        dq.clear();
        if (w4) {
            std::vector<int> ln[4];
            for (int i = 0; i < nbytes * 2; i++) { int nib = i & 1 ? by[i / 2] & 15 : by[i / 2] >> 4; for (int l = 0; l < 4; l++) ln[l].push_back((nib >> l) & 1); }
            uint16_t c[4]; for (int l = 0; l < 4; l++) c[l] = crc16(ln[l]);
            dq.push_back(0x0);
            for (int i = 0; i < nbytes * 2; i++) dq.push_back((uint8_t)(ln[0][i] | ln[1][i] << 1 | ln[2][i] << 2 | ln[3][i] << 3));
            for (int j = 15; j >= 0; j--) dq.push_back((uint8_t)(((c[0] >> j) & 1) | ((c[1] >> j) & 1) << 1 | ((c[2] >> j) & 1) << 2 | ((c[3] >> j) & 1) << 3));
        } else {
            std::vector<int> ln;
            for (int i = 0; i < nbytes * 8; i++) ln.push_back((by[i / 8] >> (7 - (i & 7))) & 1);
            uint16_t c = crc16(ln);
            dq.push_back(0xE);
            for (int b : ln) dq.push_back((uint8_t)(0xE | b));
            for (int j = 15; j >= 0; j--) dq.push_back((uint8_t)(0xE | ((c >> j) & 1)));
        }
        dq.push_back(0xF);
        cur.flipped = false;
        if (kind == 18) {
            n18++;
            if (flip && n18 % flip == 0) { size_t k = 1 + rnd() % (size_t)(nbytes * (w4 ? 2 : 8)); dq[k] ^= (uint8_t)(1 << (w4 ? flip_line : 0)); cur.flipped = true; }
        }
        cur.kind = kind; cur.first = first; cur.w4 = w4; cur.per = per; cur.lba = lba;
    }
    void launch(double t)
    {
        double at = t + (hs ? dly_hs : dly_ds);
        int c = 1, v = 0xF;
        if (rwait > 0) { rwait--; cdrv = false; }
        else if (!rq.empty()) { c = rq.front(); rq.pop_front(); cdrv = true; }
        else cdrv = false;
        bool moving = false;
        if (dq.empty() && dwait > 0 && --dwait == 0) {
            if (kind == 18 && stall && n18 >= stall) dwait = -1;
            else { build(); cur.t_start = at; }
        }
        if (!dq.empty()) {
            v = dq.front(); dq.pop_front(); moving = true;
            if (dq.empty()) {
                cur.t_end = at + per; log.push_back(cur);
                if (kind == 6 && pending_hs) { hs = true; pending_hs = false; }
                if (multi) { lba++; first = false; dwait = cycles(each_ns); cur.t_arm = at + per; } else dwait = -1;
            }
        }
        if (max_mhz > 0 && 1000.0 / per > max_mhz) { if (cdrv) c ^= (int)rnd() & 1; if (moving) v ^= (int)rnd() & 15; }
        oc.unc = unc_ns; oc.set(c, t, at);
        for (int l = 0; l < 4; l++) { od[l].unc = unc_ns; od[l].set((v >> l) & 1, t, at); }
    }
};
#endif
