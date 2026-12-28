// sdcard_model.h: a model of an SD card in SPI mode, for the benches of the IDE board (tb/ide, tb/adapter).
// Original work for the clean-room 68020 project.  Written from general knowledge of the SD card's SPI
// mode, as docs/IDE_SPEC.md section 7 describes it, and then checked against the SD Association's Physical
// Layer Simplified Specification 9.10 (docs/LOG.md, 21 December 2026): its tokens, answers and rules agree;
// a card that needs up to a second after its first ACMD41 was added (ready_ns).  The board is the next test
// of this model and of the RTL (bench test 0d).
//
// The card's status (CMD13, the specification's 7.2.4, 7.3.2.3 and 4.10.1), added with the owner's answer to O-79
// (21 December 2026).  The answer is two bytes: the first as every answer's, the second the error bits (bit 2 a
// general error, 3 the card's controller, 4 its ECC, 5 write protection, 7 out of range).  The bits stay until
// the status is read.  The function that writes a sector says what the card does with the block:
//   0  taken and stored;
//   1  refused in the card's answer to the block (a write error; the stream is then to be ended with CMD12);
//   2  taken (the answer says so), and the programming fails: only the status says it, after the stream;
//   3  taken, and after the stream's stop token the card stays busy for as long as it is selected.
//
// The bench calls pins() once a system clock (after the rising edge, when the board's outputs change) with the
// levels of chip select, clock and data in, and the time; miso(t) is the card's data out at a time (1 when the
// card does not drive: the pull-up), which the bench asks for at both edges of the system clock.
//
// Session D2 (28 December 2026; docs/IDE_SPEC.md section 7, revision 9):
//   - the card's output has a delay: a bit leaves `dly_min` to `dly_max` ns after its edge, and between the
//     two the line is anything.  The edge is the falling one, or, once the card has switched to high speed,
//     the rising one before it (half a bit earlier).  So a sampling point is right or wrong as on a board;
//   - CMD59 (check sums on): then every command's CRC-7 and every written block's CRC-16 are checked (a block
//     with a wrong one is refused: the answer $0B), `crc_ok` false: a card without the command;
//   - CMD6 (the switch to high speed; `has_c6` false: a card without it, `hs_ok` false: one that refuses) and
//     CMD10 (the CID register);
//   - `max_mhz`: a card that gives nonsense when it is clocked faster than that;
//   - errors on the lines: about one block in `flip_rd` that is read, and one in `flip_wr` that is written,
//     has one wrong bit (with `flip_fast`: only while the clock is faster than 30 MHz... `fast_ns`);
//   - the status after a write may wait behind a CMD12 and a new CMD25 (the host's second try after an error
//     at the fast clock); the stop token after a refused block is not looked at.
//
// What the card is: `ver` 1 or 2 (does it know CMD8), `ccs` (does it count in blocks: SDHC, SDXC),
// `sectors`, and a function that reads or writes one sector (non-zero: the card reports an error).
//
// Rules it checks (each a line "CHECK [SD card]: ..." and one more in `errors`):
//   - at least 74 clocks with the card not selected and data in high before the first command;
//   - the clock no faster than 400 kHz until the start-up is over, and no faster than 50 MHz after it (more
//     than 25 MHz without the switch to high speed is counted in `n_over`, not as a broken rule: the design
//     does that on purpose where the search finds a sampling point, O-490);
//   - CMD0 and CMD8 with their checksums; the end bit of every command;
//   - ACMD41 only after CMD55; no read or write before the start-up is over;
//   - a card that counts in bytes is given an address that is a multiple of 512, and CMD16 with 512;
//   - nothing but $FF is sent to the card while it is busy;
//   - a read stream ends with CMD12 and a write stream with the stop token (CMD12 after a refused block; a
//     stop token there is not looked at):
//     no other command inside a stream, and the card is not let go inside one;
//   - a block's start token inside a write stream is $FC, and nothing else comes there;
//   - the first command after a write stream has ended is CMD13 (the host reads what became of the write),
//     but for CMD12 and a new write stream, after which it is still owed;
//     CMD13 not before the start-up is over.
#ifndef SDCARD_MODEL_H
#define SDCARD_MODEL_H
#include <cstdint>
#include <cstdio>
#include <deque>
#include <functional>

struct SdCard {
    // ---- what the bench sets
    bool present = true;
    int ver = 2;
    bool ccs = true;
    uint64_t sectors = 0;
    std::function<int(uint64_t, uint8_t *, int)> io;     // (sector, 512 bytes, write)
    int ready_after = 3;        // ACMD41 answers "not yet" this often
    double ready_ns = 0;        // and for this long after the first ACMD41 (the specification, 4.2.3: up to one second)
    int slow = 2;               // the most bytes the card lets pass before an answer, a block or the end of busy
    uint32_t rs = 12345;
    bool dead_after_init = false;   // answers nothing more once the start-up is over (a card that fails)
    // A card that is slow as real ones are (session D1, 27 December 2026; a byte is 32 system clocks, 0.376
    // microseconds, at the card's 21.28 MHz).  All zero: the card of the benches until then.
    int rd_first = 0;           // bytes more before the first block of a read stream (the card's access time)
    int rd_each = 0;            // bytes more before every later block of a stream
    int wr_busy = 0;            // bytes more of busy after every written block
    int irr = 0, irr_n = 0;     // irregular: about one block in `irr`, read or written, takes `irr_n` bytes more
    bool rd_new = false;
    long n_irr = 0;
    // (session D2)
    double dly_min = 6, dly_max = 9;        // ns from the edge to the bit at the board's pin; between them: anything
    bool crc_ok = true, has_c6 = true, hs_ok = true;
    double max_mhz = 0;         // 0: no limit
    int flip_rd = 0, flip_wr = 0;
    double fast_ns = 30;        // a clock period shorter than this is "fast" for flip_fast
    bool flip_fast = true;
    bool crc = false, hs = false, hs_next = false;
    long n_over = 0, n_flip = 0, n_crcbad = 0, n_c6 = 0, n_c59 = 0, n_fastbits = 0, n_rd_fast = 0, n_wr_fast = 0;
    double per = 1e9, per_min = 1e9;
    int ob_old = 1, ob_new = 1; double t_lo = -1e18, t_hi = -1e18; bool garble = false;
    bool flip_now(int n) { if (n <= 0 || (flip_fast && per >= fast_ns)) return false; if (rnd() % (unsigned)n) return false; n_flip++; return true; }
    double unit_ns = 0;         // 0: the four counts above are bytes, whatever the clock.  Else they are times, in units of
                                // this many ns (376: a byte at 21.28 MHz), as a real card's are: at a faster clock more bytes pass
    int extra(int base) {
        int e = base; if (irr > 0 && rnd() % (unsigned)irr == 0) { e += irr_n; n_irr++; }
        if (unit_ns > 0 && per > 0 && per < 1e5) e = (int)(e * unit_ns / (8 * per) + 0.5);
        return e;
    }

    // ---- state
    long errors = 0, n_cmd = 0, n_rd = 0, n_wr = 0, n_13 = 0, n_13bad = 0;   // n_13: status reads; n_13bad: those that showed an error
    uint8_t st2 = 0;            // the status's error bits, kept until CMD13
    bool need13 = false;        // a write stream has ended and the status was not read yet
    bool stick = false, stuck = false;      // the card will stay busy after the stop token; it does
    bool idle = false, inited = false, app = false, c16 = false;
    int stream = 0;             // 0 none, 1 read, 2 write
    bool wfail = false;
    uint64_t pos = 0;
    int pc = 1, pclk = 0;       // the last levels
    long hi_clocks = 0;         // clocks seen with the card not selected and data in high
    double t_rise = -1e18;
    double t41_first = -1, t41_last = -1;      // when the first and the last ACMD41 came
    int nbit = 0; uint8_t sh = 0, out = 0xff;
    std::deque<int> fifo;       // bytes to send; -1: a busy byte (the card must be left alone)
    uint8_t cmd[6]; int ncmd = 0;
    uint8_t blk[514]; int nblk = -1;       // a block from the host: -1 none
    int busy = 0;
    bool stopping = false;

    uint32_t rnd() { rs = rs * 1664525u + 1013904223u; return rs >> 10; }
    int gap() { return 1 + (int)(rnd() % (unsigned)(slow < 1 ? 1 : slow)); }
    void bad(const char *s) { errors++; if (errors <= 10) fprintf(stderr, "CHECK [SD card]: %s (command %d)\n", s, cmd[0] & 63); }
    static uint8_t crc7(const uint8_t *d, int n) {
        uint8_t c = 0;
        for (int i = 0; i < n; i++) for (int b = 7; b >= 0; b--) { int x = ((c >> 6) ^ (d[i] >> b)) & 1; c = (uint8_t)((c << 1) & 0x7f); if (x) c ^= 0x09; }
        return c;
    }
    static uint16_t crc16(const uint8_t *d, int n) {
        uint16_t c = 0;
        for (int i = 0; i < n; i++) { c ^= (uint16_t)(d[i] << 8); for (int b = 0; b < 8; b++) c = (uint16_t)((c & 0x8000) ? (c << 1) ^ 0x1021 : c << 1); }
        return c;
    }
    void csd(uint8_t *r) {
        for (int i = 0; i < 16; i++) r[i] = 0;
        if (ccs) {
            uint32_t c = (uint32_t)(sectors / 1024 - 1);
            r[0] = 0x40; r[5] = 0x59; r[7] = (uint8_t)(c >> 16) & 0x3f; r[8] = (uint8_t)(c >> 8); r[9] = (uint8_t)c;
        } else {
            int bl = 9, mult = 0; uint64_t n = sectors;       // sectors = (c + 1) << (mult + 2 + bl - 9), c + 1 <= 4096
            while (n > 4096 * 4 && mult < 7) { n >>= 1; mult++; }
            while (n > 4096 * 4) { n >>= 1; bl++; }
            uint32_t c = (uint32_t)(n / 4 - 1);
            r[5] = (uint8_t)(0x50 | bl); r[6] = (uint8_t)(c >> 10) & 3; r[7] = (uint8_t)(c >> 2); r[8] = (uint8_t)(c << 6);
            r[9] = (uint8_t)(mult >> 1); r[10] = (uint8_t)(mult << 7);
        }
        r[15] = (uint8_t)((crc7(r, 15) << 1) | 1);
    }
    void answer(std::initializer_list<int> b) { for (int i = gap(); i > 0; i--) fifo.push_back(0xff); for (int x : b) fifo.push_back(x); }
    void data_block(const uint8_t *d, int n, int more = 0) {
        for (int i = gap() + more; i > 0; i--) fifo.push_back(0xff);
        fifo.push_back(0xfe);
        for (int i = 0; i < n; i++) fifo.push_back(d[i]);
        uint16_t c = crc16(d, n); fifo.push_back(c >> 8); fifo.push_back(c & 0xff);
        if (n == 512 && flip_now(flip_rd)) { int k = (int)(rnd() % 514), at = (int)fifo.size() - 514 + k; fifo[at] ^= 1 << (rnd() & 7); }
    }
    void next_read_block() {
        uint8_t s[512];
        if (pos >= sectors || io(pos, s, 0)) { for (int i = gap(); i > 0; i--) fifo.push_back(0xff); fifo.push_back(0x09); stream = 3; return; }
        n_rd++; pos++; if (per < fast_ns) n_rd_fast++;
        data_block(s, 512, extra(rd_new ? rd_first : rd_each)); rd_new = false;
    }
    uint64_t addr() {
        uint32_t a = ((uint32_t)cmd[1] << 24) | (cmd[2] << 16) | (cmd[3] << 8) | cmd[4];
        if (ccs) return a;
        if (a & 511) bad("a card that counts in bytes got an address that is not a multiple of 512");
        return a >> 9;
    }
    void command() {
        int c = cmd[0] & 63; bool a = app; app = false; n_cmd++;
        if (need13 && c != 12 && c != 25) { if (c != 13) bad("the status was not read after a write: CMD13 must be the next command"); need13 = false; }
        if (!(cmd[5] & 1)) bad("a command without its end bit");
        if ((c == 0 || c == 8) && (uint8_t)((crc7(cmd, 5) << 1) | 1) != cmd[5]) { bad("a wrong checksum on CMD0 or CMD8"); answer({0x09}); return; }
        if (crc && (uint8_t)((crc7(cmd, 5) << 1) | 1) != cmd[5]) { bad("a wrong checksum on a command, with check sums on"); n_crcbad++; answer({0x08}); return; }
        if (c == 12) {
            if (stream == 0) { answer({0x04}); return; }
            if (stream == 2 && !wfail) bad("CMD12 inside a write stream that the card did not refuse");
            fifo.clear(); fifo.push_back(0x7f);                 // the byte that is not looked at
            answer({0x00}); busy = gap(); if (stream == 2) need13 = true; stream = 0; wfail = false;
            return;
        }
        if (stream) { bad("a command inside a stream that was not stopped"); stream = 0; fifo.clear(); }
        if (c == 0) { if (hi_clocks < 74) bad("CMD0 before 74 clocks with the card not selected"); idle = true; inited = false; c16 = false; answer({0x01}); return; }
        if (!idle && !inited) { return; }                       // not in SPI mode yet: no answer
        switch (a ? 100 + c : c) {
        case 8:
            if (ver < 2) answer({0x05});
            else answer({0x01, 0x00, 0x00, cmd[3] & 0x0f, cmd[4]});
            break;
        case 55: app = true; answer({inited ? 0x00 : 0x01}); break;
        case 141:
            if (ver >= 2 && ccs && !(cmd[1] & 0x40)) { answer({0x01}); break; }      // a big card waits for the host to say it knows them
            if (t41_first < 0) t41_first = t_rise;
            t41_last = t_rise;
            if (ready_after-- > 0 || t_rise - t41_first < ready_ns) { answer({0x01}); break; }
            inited = true; idle = false; answer({0x00});
            break;
        case 41: bad("ACMD41 without CMD55 before it"); answer({0x05}); break;
        case 58: answer({inited ? 0x00 : 0x01, inited ? (ccs ? 0xC0 : 0x80) : 0x00, 0xff, 0x80, 0x00}); break;
        case 13:
            if (!inited) bad("CMD13 before the start-up is over");
            n_13++; if (st2) n_13bad++;
            answer({0x00, st2}); st2 = 0;                       // (the bits are cleared by being read)
            break;
        case 59: n_c59++; if (!crc_ok) { answer({0x04}); break; } crc = cmd[4] & 1; answer({inited ? 0x00 : 0x01}); break;
        case 6: {
            uint8_t r[64] = {0};
            if (!inited) bad("CMD6 before the start-up is over");
            if (!has_c6) { answer({0x04}); break; }
            n_c6++;
            r[0] = 0x00; r[1] = 0x64; r[3] = r[5] = r[7] = r[9] = r[11] = 0x01; r[12] = 0x80; r[13] = hs_ok ? 0x03 : 0x01;
            bool want = (cmd[4] & 0x0f) == 1;
            r[16] = (want && !hs_ok) ? 0x0f : (want ? 0x01 : 0x00);
            if ((cmd[1] & 0x80) && want && hs_ok) hs_next = true;
            answer({0x00}); data_block(r, 64);
        } break;
        case 10: { uint8_t r[16]; if (!inited) bad("CMD10 before the start-up is over");
            for (int i = 0; i < 15; i++) r[i] = (uint8_t)(0x35 + 29 * i); r[15] = (uint8_t)((crc7(r, 15) << 1) | 1); answer({0x00}); data_block(r, 16); } break;
        case 16: if (cmd[1] || cmd[2] || cmd[3] != 2 || cmd[4]) bad("CMD16 with a length other than 512"); c16 = true; answer({0x00}); break;
        case 9: { uint8_t r[16]; if (!inited) bad("CMD9 before the start-up is over"); csd(r); answer({0x00}); data_block(r, 16); } break;
        case 18:
            if (!inited) bad("a read before the start-up is over");
            if (dead_after_init) break;
            pos = addr(); answer({0x00}); stream = 1; rd_new = true;
            break;
        case 25:
            if (!inited) bad("a write before the start-up is over");
            if (dead_after_init) break;
            pos = addr(); answer({0x00}); stream = 2; wfail = false; nblk = -1;
            break;
        default: answer({0x04}); break;                         // not a command of this model
        }
    }
    // a whole byte has come; what goes out during the next one
    uint8_t byte(uint8_t in) {
        if (ncmd == 0 && busy > 0 && fifo.empty()) {
            if (in != 0xff) bad("something was sent to the card while it was busy");
            if (!stuck) busy--;
            return 0x00;
        }
        if (ncmd > 0 || ((in & 0xC0) == 0x40 && nblk < 0 && !(stream == 2 && fifo.empty() && in != 0x4C))) {
            cmd[ncmd++] = in;
            if (ncmd == 6) { ncmd = 0; command(); }
        } else if (stream == 2) {
            if (nblk >= 0) {
                blk[nblk++] = in;
                if (nblk == 514) {
                    nblk = -1;
                    if (flip_now(flip_wr)) blk[rnd() % 514] ^= 1 << (rnd() & 7);
                    if (wfail) fifo.push_back(0xED);
                    else if (crc && crc16(blk, 512) != (uint16_t)((blk[512] << 8) | blk[513])) { wfail = true; n_crcbad++; fifo.push_back(0xEB); }
                    else {
                        int r = pos >= sectors ? 1 : io(pos, blk, 1);
                        if (r == 1) { wfail = true; st2 |= pos >= sectors ? 0x80 : 0x04; fifo.push_back(0xED); }
                        else {
                            static const uint8_t why[4] = { 0x04, 0x08, 0x10, 0x20 };
                            if (r == 2) st2 |= why[rnd() & 3];
                            if (r == 3) stick = true;
                            n_wr++; pos++; if (per < fast_ns) n_wr_fast++; fifo.push_back(0xE5);
                        }
                    }
                    busy = 1 + gap() + extra(wr_busy);
                }
            } else if (in == 0xFC) nblk = 0;
            else if (in == 0xFD && wfail) { /* not looked at: the card waits for CMD12 */ }
            else if (in == 0xFD) { fifo.push_back(0xff); busy = 1 + gap(); stream = 0; stuck = stick; stick = false; need13 = !stuck; }
            else if (in != 0xff) bad("a byte inside a write stream that is neither a token nor $FF");
        } else if (in != 0xff && !(stream == 1)) {
            /* stray bytes outside a command: not looked at */
        }
        if (stream == 1 && fifo.empty() && ncmd == 0) next_read_block();
        if (fifo.empty()) return 0xff;
        uint8_t o = (uint8_t)fifo.front(); fifo.pop_front();
        return o;
    }
    // the next bit leaves: the line is the old bit, then anything, then the new one
    void launch(double t) {
        if (have_nxt) { out = nxt; have_nxt = false; } else out = (uint8_t)((out << 1) | 1);
        ob_old = t >= t_hi ? ob_new : (int)(rnd() & 1);         // (a bit that had no time to settle)
        ob_new = garble ? (int)(rnd() & 1) : (out >> 7) & 1;
        t_lo = t + dly_min; t_hi = t + dly_max;
    }
    void pins(int cs_n, int clk, int mosi, double t_ns) {
        if (!present) { pc = cs_n; pclk = clk; return; }
        if (cs_n && !pc && stream && stream != 3) { bad("the card was let go inside a stream"); stream = 0; fifo.clear(); }
        if (cs_n && !pc) { if (stream == 3) stream = 0; }
        if (cs_n) { nbit = 0; ncmd = 0; out = 0xff; ob_old = ob_new = 1; if (hs_next) { hs = true; hs_next = false; } }
        if (cs_n && stuck) { stuck = false; busy = 0; }         // (a card that hangs: let go, it is itself again)
        if (clk && !pclk) {                                     // rising edge: the card takes a bit
            per = t_ns - t_rise; t_rise = t_ns;
            if (per < (inited ? 19.9 : 2499.0)) bad(inited ? "the clock is faster than 50 MHz" : "the clock is faster than 400 kHz before the start-up is over");
            if (inited && per < 39.9 && !hs) n_over++;
            if (inited && per < per_min) per_min = per;
            if (per < fast_ns) n_fastbits++;
            garble = max_mhz > 0 && per < 1000.0 / max_mhz - 0.1;
            if (cs_n) { if (mosi) hi_clocks++; }
            else {
                sh = (uint8_t)((sh << 1) | (mosi & 1));
                if (++nbit == 8) { nbit = 0; nxt = byte(sh); have_nxt = true; }
                if (hs) launch(t_ns);                           // high speed: the output changes on the rising edge
            }
        }
        if (!clk && pclk && !cs_n && !hs) launch(t_ns);         // falling edge: the card changes its output
        pc = cs_n; pclk = clk;
    }
    uint8_t nxt = 0xff; bool have_nxt = false;
    int miso(double t) { return (!present || pc) ? 1 : t < t_lo ? ob_old : t < t_hi ? (int)(rnd() & 1) : ob_new; }
};
#endif
