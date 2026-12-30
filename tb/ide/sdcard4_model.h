// sdcard4_model.h: a model of an SD card with all its lines: the card's own mode (one data line or four), and SPI
// mode as sdcard_model.h has it, which this model becomes when it is told to (CMD0 with data line 3 low), for the
// benches of the IDE board (tb/ide, tb/adapter, tb/boot).
// Original work for the clean-room 68020 project (session S4, 29 December 2026).  Written from general knowledge of
// the SD card and checked against the SD Association's Physical Layer Simplified Specification 9.10 (its sections
// 3.6, 4.2 to 4.4, 4.6, 4.7, 4.9, 4.10 and 7.2.1): the states, the commands and their answers, the check sums, the
// card status's bits.  That edition has no timing diagrams for the bits between a command, its answer and a block:
// the numbers of clocks here (two at least before an answer or a block, eight after one) are general knowledge.
// How long a real card pauses in its own mode is not known (bench test 0h has not run): the pauses are options.
//
// The bench calls pins4() once a system clock (after the rising edge, when the board's outputs change) with the
// card's clock and, for the command line and the four data lines, what the board drives and whether it has let
// the line go; cmd_in(t) and dat_in(t) are the levels at the board's pins at a time (a line nobody drives is high:
// the pull-ups), which the bench asks for at both edges of the system clock.
//
// What it adds to sdcard_model.h's options (all of which still apply: the kind of card, the start-up's delay, the
// output's delay and the high-speed switch, `max_mhz`, the wrong bits, the pauses):
//   sdmode_ok false   a card that an earlier file left in SPI mode: it leaves that only by a power cycle
//   pre               the state the card is found in when the board starts: 0 just powered; 1 started by an earlier
//                     file and at rest (four lines, high speed); 2 inside a read stream; 3 inside a write stream,
//                     inside a block; 4 busy with programming
//   w4kind            0 takes four lines; 1 refuses the command (no answer); 2 takes it, and data line `badline`
//                     is stuck high
//   early             the first block of a read begins under the answer to the read command
//   tok110            a block the card itself refuses is answered with the bits 110 (else: with nothing; the card
//                     status has the error either way)
//   flip_line         the wrong bits of flip_rd and flip_wr are on this data line only (-1: any line in use; with one
//                     line in use, a line above 0 gives none)
//   The pauses rd_first, rd_each, wr_busy and irr are times here, each unit `unit_ns` (376 ns if that is 0), and
//   they pass whether the board clocks the card or not.
//
// Rules it checks in the card's own mode (each a line "CHECK [SD card]: ..." and one more in `errors`), besides
// the clock's limits as in SPI mode:
//   - every command with its check sum, its transmission bit and its end bit; none while the card answers;
//   - the board drives no line the card is driving;
//   - eight clocks at least between the end of an answer and the next command;
//   - no command that the card's state does not allow (but before the first CMD0: the board cannot know the state),
//     and none but the status and the reset while the card is busy;
//   - a block to the card: its start bit on every line in use, not while the card is busy, its end bit;
//   - after a write stream the status is read (CMD13) before anything else but a new try;
//   - CMD0 is not sent to a card that is programming.
#ifndef SDCARD4_MODEL_H
#define SDCARD4_MODEL_H
#include "sdcard_model.h"
#include <vector>
#include <cstdlib>

struct SdCard4 : SdCard {
    // ---- what the bench sets
    bool sdmode_ok = true;
    int pre = 0;
    int w4kind = 0, badline = 2;
    bool early = false, tok110 = false;
    int flip_line = -1;
    // ---- state
    enum { S_IDLE, S_READY, S_IDENT, S_STBY, S_TRAN, S_DATA, S_RCV, S_PRG };
    bool spi_m = false, started = false, seen0 = false;
    int st = S_IDLE;
    uint16_t rca = 0;
    uint32_t cst = 0, cst_late = 0;     // the card status's error bits; those that show when the programming is over
    bool wide = false, appc = false, multi = false;
    int hc = -1, hd[4] = { -1, -1, -1, -1 };    // what the board drives (-1: nothing)
    int cbits = 0; uint64_t csh = 0;
    std::deque<int> rq;                 // the answer's bits (-1: the line is let go)
    std::deque<int> dq;                 // the data lines, a clock each: -1 let go; else the lines' values, << 4 the lines driven, 0x100 a block's start
    int dq_kind = 0;                    // what dq holds: 1 a block of a read stream, 2 a single block, 3 the answer to a block (busy follows), 4 the same without busy
    double d_ready = 0, busy_until = 0;
    bool busy4 = false;
    int din = -1, blk_i = -1; std::vector<uint8_t> rxn;
    long nclk = 0, resp_end = -100, n_pending = 0, n_wide_rd = 0, n_wide_wr = 0, n_one_rd = 0, n_one_wr = 0, n_spi_enter = 0, n_ill = 0, n_cmd4 = 0, n_acmd6 = 0, n_ssr = 0, n_past = 0, n_c18 = 0, n_c25 = 0;
    struct Ln {
        int o = 1, n = 1; double lo = -1e18, hi = -1e18; bool drv = false;
        void set(int v, bool d, double t, double a, double b, uint32_t r) { o = t >= hi ? n : (int)(r & 1); n = v; drv = d; lo = t + a; hi = t + b; }
        int val(double t, uint32_t r) const { return t < lo ? o : t < hi ? (int)(r & 1) : n; }
    } lc, ld[4];

    double p4[4] = { 1e9, 1e9, 1e9, 1e9 };      // the last four periods: the clock stops between a block's parts
    bool fastc() { double m = p4[0]; for (int i = 1; i < 4; i++) if (p4[i] < m) m = p4[i]; return m < fast_ns; }
    bool flip4(int n) { if (n <= 0 || (flip_fast && !fastc()) || (!wide && flip_line > 0)) return false; if (rnd() % (unsigned)n) return false; n_flip++; return true; }
    bool powered = false;
    static int envi4(const char *n, int d) { const char *s = getenv(n); return s ? atoi(s) : d; }
    // (the options a bench does not set itself: SD4_SPI=1 a card left in SPI mode, SD4_PRE, SD4_W4, SD4_BADLINE,
    //  SD4_EARLY, SD4_TOK110, SD4_FLIPLINE)
    void power() {
        powered = true;
        if (envi4("SD4_SPI", 0)) sdmode_ok = false;
        pre = envi4("SD4_PRE", pre); w4kind = envi4("SD4_W4", w4kind); badline = envi4("SD4_BADLINE", badline);
        early = envi4("SD4_EARLY", early) != 0; tok110 = envi4("SD4_TOK110", tok110) != 0; flip_line = envi4("SD4_FLIPLINE", flip_line);
        if (!present) return;                       // (no card: nothing to be found in a state)
        if (!sdmode_ok) { spi_m = true; idle = false; inited = true; hi_clocks = 100; return; }
        if (pre >= 1) { st = S_TRAN; wide = w4kind == 0; hs = hs_ok && has_c6; rca = 0xB368; inited = true; crc = true; }
        if (pre == 2) { st = S_DATA; multi = true; stream = 1; pos = sectors / 3; rd_new = false; }
        if (pre == 3) { st = S_RCV; multi = true; stream = 2; pos = sectors / 3; din = 700; rxn.assign(5000, 0); }
        if (pre == 4) { st = S_PRG; busy4 = true; busy_until = 3e6; }
    }
    double pause_ns(int base) {
        int e = base; if (irr > 0 && rnd() % (unsigned)irr == 0) { e += irr_n; n_irr++; }
        return e * (unit_ns > 0 ? unit_ns : 376.0);
    }
    int gapc() { return 2 + (int)(rnd() % (unsigned)(8 * (slow < 1 ? 1 : slow))); }
    static int crc16b(int c, int b) { int x = ((c >> 15) ^ b) & 1; c = (c << 1) & 0xffff; return x ? c ^ 0x1021 : c; }
    void respond(const std::vector<int> &bytes, bool crc_field = true) {      // 48 bits: the first five bytes, their check sum
        uint8_t b[6]; for (int i = 0; i < 5; i++) b[i] = (uint8_t)bytes[i];
        b[5] = crc_field ? (uint8_t)((crc7(b, 5) << 1) | 1) : 0xff;
        for (int i = gapc(); i > 0; i--) rq.push_back(-1);
        for (int i = 0; i < 6; i++) for (int k = 7; k >= 0; k--) rq.push_back((b[i] >> k) & 1);
        rq.push_back(-1);
    }
    uint32_t status() { return cst | ((uint32_t)st << 9) | (busy4 ? 0 : 0x100) | (appc ? 0x20 : 0); }
    void r1(int c) { uint32_t s = status(); if (cst & ~0x00C00000u) { n_13bad += c == 13 || c == 12 || c == 25; need13 = false; } cst = 0; respond({c, (int)(s >> 24), (int)((s >> 16) & 255), (int)((s >> 8) & 255), (int)(s & 255)}); }
    void r2(const uint8_t *r) {
        for (int i = gapc(); i > 0; i--) rq.push_back(-1);
        rq.push_back(0); rq.push_back(0); for (int i = 0; i < 6; i++) rq.push_back(1);
        for (int i = 0; i < 16; i++) for (int k = 7; k >= 0; k--) rq.push_back((r[i] >> k) & 1);
        rq.push_back(-1);
    }
    void illegal() { cst |= 1u << 22; n_ill++; if (seen0) bad("a command that the card's state does not allow"); }
    // a block for the data lines
    void block_out(const uint8_t *d, int n, int kind, bool flip) {
        int m = wide ? 15 : 1, first = (int)dq.size();
        dq.push_back(0x100 | (m << 4));
        int c[4] = { 0, 0, 0, 0 };
        if (wide) {
            for (int i = 0; i < n; i++) for (int h = 1; h >= 0; h--) { int v = (d[i] >> (4 * h)) & 15; dq.push_back((m << 4) | v); for (int k = 0; k < 4; k++) c[k] = crc16b(c[k], (v >> k) & 1); }
            for (int b = 15; b >= 0; b--) dq.push_back((m << 4) | ((c[3] >> b) & 1) << 3 | ((c[2] >> b) & 1) << 2 | ((c[1] >> b) & 1) << 1 | ((c[0] >> b) & 1));
        } else {
            for (int i = 0; i < n; i++) for (int k = 7; k >= 0; k--) { int v = (d[i] >> k) & 1; dq.push_back((m << 4) | v); c[0] = crc16b(c[0], v); }
            for (int b = 15; b >= 0; b--) dq.push_back((m << 4) | ((c[0] >> b) & 1));
        }
        if (flip) { int at = first + 1 + (int)(rnd() % (unsigned)(dq.size() - first - 1)); int k = wide ? (flip_line >= 0 ? flip_line : (int)(rnd() & 3)) : 0; dq[at] ^= 1 << k; }
        dq.push_back((m << 4) | 15);
        dq.push_back(-1);
        dq_kind = kind;
    }
    void next_block4(double t) {
        uint8_t s[512];
        if (pos >= sectors) n_past++;
        if (pos >= sectors || io(pos, s, 0)) { cst |= pos >= sectors ? 1u << 31 : 1u << 21; return; }     // nothing comes; the status says why
        n_rd++; pos++; if (fastc()) n_rd_fast++; if (wide) n_wide_rd++; else n_one_rd++;
        d_ready = t + pause_ns(rd_new ? rd_first : rd_each); rd_new = false;
        for (int i = gapc(); i > 0; i--) dq.push_back(-1);
        block_out(s, 512, 1, false);                  // (a wrong bit is decided on when the block is on its way: launch4)
    }
    uint64_t addr4(uint32_t a) {
        if (ccs) return a;
        if (a & 511) bad("a card that counts in bytes got an address that is not a multiple of 512");
        return a >> 9;
    }
    void command4(double t) {
        uint8_t b[6]; for (int i = 0; i < 6; i++) b[i] = (uint8_t)(csh >> (40 - 8 * i));
        int c = b[0] & 63; uint32_t arg = ((uint32_t)b[1] << 24) | (b[2] << 16) | (b[3] << 8) | b[4];
        bool a = appc; appc = false; n_cmd++; n_cmd4++; cmd[0] = b[0];
        if (!(b[0] & 0x40)) { bad("a command without its transmission bit"); return; }
        if (!(b[5] & 1)) bad("a command without its end bit");
        if ((uint8_t)((crc7(b, 5) << 1) | 1) != b[5]) { if (seen0) bad("a wrong checksum on a command"); n_crcbad++; cst |= 1u << 23; return; }
        if (need13 && c != 12 && c != 25 && c != 0 && c != 55 && !(a && c == 6)) { if (c != 13) bad("the status was not read after a write: CMD13 must be the next command"); need13 = false; }
        if (c == 0) {
            if (busy4 && seen0) bad("CMD0 to a card that is programming");
            if (hi_clocks < 74 && !started) bad("CMD0 before 74 clocks");
            seen0 = true; st = S_IDLE; wide = false; hs = false; hs_next = false; rca = 0; stream = 0; multi = false; dq.clear(); dq_kind = 0; din = -1;
            busy4 = false; stuck = stick = false; n_pending = 0; inited = false; wfail = false; cst = 0; need13 = false; crc = true;
            if (hd[3] == 0) { spi_m = true; n_spi_enter++; idle = true; c16 = false; crc = false; answer({0x01}); }
            return;
        }
        if (busy4 && stuck) { stuck = false; busy4 = false; n_pending = 0; if (st == S_PRG) st = S_TRAN; }
        if (busy4 && c != 13) { n_ill++; cst |= 1u << 22; if (seen0) bad("a command to a card that is busy"); return; }
        bool sel = (arg >> 16) == rca;
        switch (a ? 100 + c : c) {
        case 8: if (st != S_IDLE) { illegal(); break; } if (ver >= 2) respond({8, 0, 0, b[3] & 0x0f, b[4]}); break;
        case 55: if (st != S_IDLE && !sel) break; appc = true; r1(55); break;
        case 141: {
            if (st != S_IDLE) { illegal(); break; }
            bool rdy = !(ver >= 2 && ccs && !(b[1] & 0x40));
            if (t41_first < 0) t41_first = t;
            t41_last = t;
            if (ready_after-- > 0 || t - t41_first < ready_ns) rdy = false;
            if (rdy) st = S_READY;
            respond({0x3f, (rdy ? 0x80 : 0) | (rdy && ccs ? 0x40 : 0), 0xff, 0x80, 0x00}, false);
        } break;
        case 2: { if (st != S_READY) { illegal(); break; } uint8_t r[16]; for (int i = 0; i < 15; i++) r[i] = (uint8_t)(0x35 + 29 * i); r[15] = (uint8_t)((crc7(r, 15) << 1) | 1); st = S_IDENT; r2(r); } break;
        case 3: if (st != S_IDENT && st != S_STBY) { illegal(); break; }
                { uint32_t s = status(); int s16 = (int)(((s >> 8) & 0xC000) | ((s >> 6) & 0x2000) | (s & 0x1FFF)); rca = 0xB368;
                  respond({3, rca >> 8, rca & 255, s16 >> 8, s16 & 255}); st = S_STBY; inited = true; started = true; } break;
        case 9: case 10: { if (st != S_STBY || !sel) { if (st != S_STBY) illegal(); break; } uint8_t r[16];
                if (c == 9) csd(r); else { for (int i = 0; i < 15; i++) r[i] = (uint8_t)(0x35 + 29 * i); r[15] = (uint8_t)((crc7(r, 15) << 1) | 1); } r2(r); } break;
        case 7: if (st == S_STBY && sel) { r1(7); st = S_TRAN; } else if (st == S_TRAN && !sel) st = S_STBY; else illegal(); break;
        case 13: if (!sel) break; if (!inited) bad("CMD13 before the start-up is over"); n_13++; r1(13); break;
        case 16: if (st != S_TRAN) { illegal(); break; } if (arg != 512) bad("CMD16 with a length other than 512"); c16 = true; r1(16); break;
        case 106: if (st != S_TRAN || w4kind == 1) { if (st != S_TRAN) illegal(); else { cst |= 1u << 22; n_ill++; } break; }
                  n_acmd6++; wide = (arg & 3) == 2; r1(6); break;
        case 113: { if (st != S_TRAN) { illegal(); break; } uint8_t r[64] = {0}; n_ssr++;
                  r[0] = wide ? 0x80 : 0x00; r[4] = 0x03; r[8] = 0x04; r[9] = 0x00; r[10] = 0x90; r[11] = 0x08; r[13] = 0x05; r[14] = 0x60; r[15] = 0x32;
                  r1(13); d_ready = 0; for (int i = (early ? 2 : 60 + gapc()); i > 0; i--) dq.push_back(-1); block_out(r, 64, 2, false); st = S_DATA; multi = false; } break;
        case 6: { if (st != S_TRAN) { illegal(); break; } if (!has_c6) { cst |= 1u << 22; n_ill++; break; }
                  uint8_t r[64] = {0}; n_c6++;
                  r[0] = 0x00; r[1] = 0x64; r[3] = r[5] = r[7] = r[9] = r[11] = 0x01; r[12] = 0x80; r[13] = hs_ok ? 0x03 : 0x01;
                  bool want = (b[4] & 0x0f) == 1;
                  r[16] = (want && !hs_ok) ? 0x0f : (want ? 0x01 : 0x00);
                  if ((b[1] & 0x80) && want && hs_ok) hs_next = true;
                  r1(6); d_ready = 0; for (int i = 60 + gapc(); i > 0; i--) dq.push_back(-1); block_out(r, 64, 2, false); st = S_DATA; multi = false; } break;
        case 12:
            if (st == S_DATA) { dq.clear(); dq_kind = 0; r1(12); st = S_TRAN; stream = 0; multi = false; }
            else if (st == S_RCV) {
                bool shown = (cst & ~0x00C00000u) != 0;         // (the card shows an error in this answer: the board knows)
                r1(12); din = -1; st = S_PRG; stream = 0; multi = false; wfail = false;
                busy4 = true; busy_until = (busy_until > t ? busy_until : t) + 376.0 * gap(); stuck = stick; stick = false; dq.clear(); dq_kind = 0;
                need13 = !stuck && !shown;
            } else illegal();
            break;
        case 17: case 18:
            if (st != S_TRAN) { illegal(); break; }
            if (dead_after_init) break;
            pos = addr4(arg);
            if (pos >= sectors) { cst |= 1u << 31; r1(c); break; }
            r1(c); st = S_DATA; multi = c == 18; stream = 1; rd_new = true; n_c18++;
            if (early) { dq.push_back(-1); dq.push_back(-1); } else for (int i = 60; i > 0; i--) dq.push_back(-1);
            next_block4(t);
            break;
        case 24: case 25:
            if (st != S_TRAN) { illegal(); break; }
            if (dead_after_init) break;
            pos = addr4(arg);
            if (pos >= sectors) { cst |= 1u << 31; r1(c); break; }
            r1(c); st = S_RCV; multi = c == 25; stream = 2; wfail = false; din = -1; n_c25++;
            break;
        default: illegal(); break;
        }
    }
    // a block from the board is complete
    void block_in(double t) {
        int n = wide ? 1024 : 4096, m = wide ? 15 : 1;
        if ((rxn[n + 16] & m) != m) bad("a block to the card without its end bit");
        if (flip4(flip_wr)) { int at = (int)(rnd() % (unsigned)(n + 16)); int k = wide ? (flip_line >= 0 ? flip_line : (int)(rnd() & 3)) : 0; rxn[at] ^= 1 << k; }
        bool ok = true;
        for (int k = 0; k < (wide ? 4 : 1); k++) { int c = 0; for (int i = 0; i < n + 16; i++) c = crc16b(c, (rxn[i] >> k) & 1); if (c) ok = false; }
        if (wide && w4kind == 2) ok = false;
        uint8_t s[512];
        for (int i = 0; i < 512; i++) {
            if (wide) s[i] = (uint8_t)(((rxn[2 * i] & 15) << 4) | (rxn[2 * i + 1] & 15));
            else { int v = 0; for (int k = 0; k < 8; k++) v = (v << 1) | (rxn[8 * i + k] & 1); s[i] = (uint8_t)v; }
        }
        if (wfail) return;                                      // (after a block that failed the card takes no more)
        int tok;
        if (!ok) { n_crcbad++; wfail = true; tok = 5; }
        else {
            int r = pos >= sectors ? 1 : io(pos, s, 1);
            if (r == 1) { wfail = true; cst |= pos >= sectors ? 1u << 31 : 1u << 26; if (!tok110) return; tok = 6; }
            else {
                static const uint32_t why[3] = { 1u << 19, 1u << 20, 1u << 21 };
                if (r == 2) { if (rnd() & 1) cst |= why[rnd() % 3]; else cst_late |= why[rnd() % 3]; }
                if (r == 3) stick = true;
                n_wr++; pos++; if (fastc()) n_wr_fast++; if (wide) n_wide_wr++; else n_one_wr++; n_pending++; tok = 2;
            }
        }
        dq.push_back(-1); dq.push_back(-1);
        dq.push_back(0x10); for (int k = 2; k >= 0; k--) dq.push_back(0x10 | ((tok >> k) & 1)); dq.push_back(0x11);
        dq_kind = tok == 2 ? 3 : 4;
        busy_until = t + pause_ns(wr_busy) + 376.0 * gap();
        if (!multi && tok == 2) { st = S_PRG; need13 = true; }
    }
    void launch4(double t) {
        int v = -1;
        if (!rq.empty()) { v = rq.front(); rq.pop_front(); if (rq.empty()) resp_end = nclk; }
        lc.set(v < 0 ? 1 : (garble ? (int)(rnd() & 1) : v), v >= 0, t, dly_min, dly_max, rnd());
        int e = -1;
        if (!dq.empty()) {
            int f = dq.front();
            if (!(f >= 0 && (f & 0x100) && t < d_ready)) {
                e = f; dq.pop_front();
                // a wrong bit in a block of a read stream: decided eight clocks into the block, by the clock it has then
                if (f >= 0 && (f & 0x100)) blk_i = 0; else if (blk_i >= 0 && ++blk_i == 8) {
                    blk_i = -1;
                    if (dq_kind == 1 && dq.size() > 40 && flip4(flip_rd)) { size_t at = (size_t)(rnd() % (unsigned)(dq.size() - 3)); int k = wide ? (flip_line >= 0 ? flip_line : (int)(rnd() & 3)) : 0; dq[at] ^= 1 << k; }
                }
                if (dq.empty()) {
                    int k = dq_kind; dq_kind = 0;
                    if (k == 1 && st == S_DATA) { if (multi) next_block4(t); else { st = S_TRAN; stream = 0; } }
                    if (k == 2) { st = S_TRAN; if (hs_next) { hs = true; hs_next = false; } }
                    if (k == 3) busy4 = true;
                }
            }
        } else if (busy4) {
            if (t >= busy_until && !stuck) { busy4 = false; n_pending = 0; cst |= cst_late; cst_late = 0; if (st == S_PRG) st = S_TRAN; e = 0x11; }
            else e = 0x10;
        }
        for (int i = 0; i < 4; i++) {
            bool d = e >= 0 && ((e >> (4 + i)) & 1);
            int x = d ? (e >> i) & 1 : 1;
            if (d && garble) x = (int)(rnd() & 1);
            if (d && wide && w4kind == 2 && i == badline) x = 1;
            ld[i].set(x, d, t, dly_min, dly_max, rnd());
        }
    }
    void pins4(int clk, int cmd_o, int cmd_t, int dat_o, int dat_t, double t_ns) {
        hc = cmd_t ? -1 : (cmd_o & 1);
        for (int i = 0; i < 4; i++) hd[i] = ((dat_t >> i) & 1) ? -1 : (dat_o >> i) & 1;
        if (!powered) power();
        if (!present) { pclk = clk; return; }
        if (spi_m) { pins(hd[3] < 0 ? 1 : hd[3], clk, hc < 0 ? 1 : hc, t_ns); return; }
        if (clk && !pclk) {
            nclk++;
            per = t_ns - t_rise; t_rise = t_ns; p4[nclk & 3] = per;
            if (per < (inited ? 19.9 : 2499.0)) bad(inited ? "the clock is faster than 50 MHz" : "the clock is faster than 400 kHz before the start-up is over");
            if (inited && per < 39.9 && !hs) n_over++;
            if (inited && per < per_min) per_min = per;
            if (per < fast_ns) n_fastbits++;
            garble = max_mhz > 0 && per < 1000.0 / max_mhz - 0.1;
            // the command line
            if (hc >= 0 && lc.drv) bad("the board drives the command line while the card answers");
            int cb = hc < 0 ? 1 : hc;
            if (!rq.empty() || lc.drv) { if (cbits) { bad("a command is cut short by the card's answer"); cbits = 0; } }
            else if (cbits == 0) {
                if (cb == 0) { if (nclk - resp_end < 8) bad("fewer than eight clocks between an answer and the next command"); csh = 0; cbits = 1; }
                else hi_clocks++;
            } else { csh = (csh << 1) | (uint64_t)cb; if (++cbits == 48) { cbits = 0; command4(t_ns); if (spi_m) { pclk = clk; pc = hd[3] < 0 ? 1 : hd[3]; return; } } }
            // the data lines
            int nibv = 0, drvn = 0;
            for (int i = 0; i < 4; i++) { if (hd[i] >= 0) { drvn |= 1 << i; if (ld[i].drv) bad("the board drives a data line that the card is driving"); } nibv |= (hd[i] < 0 ? 1 : hd[i]) << i; }
            if (st == S_RCV) {
                int m = wide ? 15 : 1;
                if (din < 0) {
                    if ((drvn & 1) && !(nibv & 1)) {
                        if (busy4 || !dq.empty()) bad("a block is sent to a card that is busy");
                        if (!rq.empty()) bad("a block is sent before the card's answer to the write command is over");
                        if (wide && ((nibv & 15) != 0 || drvn != 15)) bad("a block's start bit is not on all four lines");
                        din = 0; rxn.assign((size_t)(wide ? 1024 : 4096) + 17, 0);
                    }
                } else {
                    if ((drvn & m) != m && seen0) bad("a data line is let go inside a block to the card");
                    if ((size_t)din < rxn.size()) rxn[(size_t)din] = (uint8_t)nibv;
                    if (++din >= (wide ? 1024 : 4096) + 17) { din = -1; block_in(t_ns); }
                }
            } else if ((drvn & 7) && st != S_PRG) bad("the board drives a data line and the card is not being written");
            if (hs) launch4(t_ns);
        }
        if (!clk && pclk && !hs) launch4(t_ns);
        pclk = clk;
    }
    int cmd_in(double t) { if (!present) return 1; if (hc >= 0) return hc; if (spi_m) return 1; return lc.val(t, rnd()); }
    int dat_in(double t) {
        int v = 0;
        for (int i = 0; i < 4; i++) {
            int x = !present ? 1 : hd[i] >= 0 ? hd[i] : spi_m ? (i == 0 ? miso(t) : 1) : ld[i].val(t, rnd());
            v |= x << i;
        }
        return v;
    }
};
#endif
