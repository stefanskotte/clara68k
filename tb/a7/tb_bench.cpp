// Bench of the bench tests 0c, 0d and 0e (docs/PLAN.md, "A7, step by step"): the whole top level
// a7_0c_flash (-DFLASH), a7_0d_sd (-DSD) or a7_0e_sdwrite (-DSDW) with a model of the configuration flash
// or of an SD card in SPI mode at the pins.  Written from scratch for this project (clean-room rule in
// CLAUDE.md): the flash model from Winbond's W25Q256JV data sheet (the instructions the test uses), the
// card model from general knowledge of the SD card's SPI mode, CHECKED ON 21 DECEMBER 2026 AGAINST the SD
// Association's Physical Layer Simplified Specification 9.10 (the section numbers in the comments are its;
// docs/LOG.md lists what differed).  Its SPI chapter has no timing diagrams: how many bytes of $FF lie
// between a command, its answer and a block is still general knowledge.
//
// The models answer the reading commands and RECORD EVERYTHING ELSE: an instruction or a command that could
// change what is stored makes the run fail ("WRITE SEEN").  They also check the clock's rate, the card's
// start-up rules and the check sums of the commands.  In the write test (-DSDW) the card takes commands 24
// and 25 for the four sectors from block= on and nowhere else, keeps what is written, and says at the end
// whether the card is as it was; its write-side rules are listed at struct Card.
//
// The serial text goes to standard output; lines that begin with "BENCH" are the bench's own.  The exit
// code is 0 when the models saw nothing wrong; tb/a7/run.sh also looks at the text.
//
//   runs=N        stop after N lines that begin with RESULT (2)
//   max=N         or after N clocks (400,000,000)
//   dly=N         the device's output changes N clocks after the falling clock edge (0)
// flash:  img=FILE  the flash's contents ($FF behind its end)     dead=1   the flash does not answer
//         ads=1     the flash is in its mode with addresses of 4 bytes
//         flip=A    the byte at address A reads with one bit wrong
// card:   kind=0 none, 1 version 1, 2 version 2 with standard capacity, 3 high capacity (3)
//         sectors=N (31116288)   bl=9|10 (the block length in a standard card's size register)
//         busy=N    command 41 answers "not yet" N times (3)        lat=N    bytes of $FF before a block (2)
//         cmd0=N    command 0 is answered from the Nth try on (1)
//         stuck=1   the card never leaves its start-up state
//         badcrc=S  sector S comes with a wrong check sum, once per run, in a read of several sectors
//         notoken=S sector S never comes in a read of several sectors
//         bigger=1  the card also reads the sector behind its last
//         oor=1     the sector behind the last is refused with an error token, not in the command's answer
//                   (either way the status then says "out of range" until it is read once: 4.10.1)
//         p1=S,N    sector 0's partition: first sector and length (2048,1048576); ptype=T its type (0x76)
// write test (-DSDW):
//         block=S   the four sectors the test may write (writes elsewhere are a problem)
//         wbusy=N   bytes of busy behind a block (4)
//         lose=N    the Nth block is taken and not stored       wrongsec=N  the Nth block goes one sector higher
//         werr=N    the Nth block is answered "write error"     wcrc=N      the Nth block is answered "check sum wrong"
//         ro=N      from the Nth block on every block is answered "write error" (a card that has gone read-only)
//         stuck=N   (busyfor) the Nth block's busy never ends   wp=1  the size register's write-protect bit is set
//         st2=N     after the Nth block the status's second byte is $04 once (an error of the card's own)
//         roend=N   ... until the Nth block, which is taken again
//         gone=A,B  the card is out of its socket from the Ath result line to the Bth; other=1: another card comes back
//         changed=1 the bench EXPECTS the card to be changed at the end (a run with a card fault that the
//                   test cannot undo); without it a changed card is a problem
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <cstdint>
#include <deque>
#include <map>
#include <string>
#include <vector>
#include "verilated.h"
#ifdef FLASH
#include "Va7_0c_flash.h"
#include "Va7_0c_flash___024root.h"
typedef Va7_0c_flash Top;
#elif defined(SDW)
#include "Va7_0e_sdwrite.h"
#include "Va7_0e_sdwrite___024root.h"
typedef Va7_0e_sdwrite Top;
#else
#include "Va7_0d_sd.h"
#include "Va7_0d_sd___024root.h"
typedef Va7_0d_sd Top;
#endif

static long k = 0;
static int problems = 0;
static void bad(const char *what, long v = 0) { if (problems++ < 12) printf("BENCH: %s (%ld) at clock %ld\n", what, v, k); }
static long arg(int argc, char **argv, const char *name, long def) {
    size_t n = strlen(name);
    for (int i = 1; i < argc; i++) if (!strncmp(argv[i], name, n) && argv[i][n] == '=') return strtol(argv[i] + n + 1, 0, 0);
    return def;
}
static const char *sarg(int argc, char **argv, const char *name) {
    size_t n = strlen(name);
    for (int i = 1; i < argc; i++) if (!strncmp(argv[i], name, n) && argv[i][n] == '=') return argv[i] + n + 1;
    return 0;
}

struct Serial {                          // 8 clocks per bit
    int bit = -1, cnt = 0, sh = 0; std::string line; std::vector<std::string> lines; int results = 0;
    bool step(bool tx) {                 // true when a line is complete
        if (bit < 0) { if (!tx) { bit = 0; cnt = 12; sh = 0; } }
        else if (--cnt == 0) {
            if (bit < 8) { sh |= tx << bit; bit++; cnt = 8; }
            else {
                if (!tx) bad("serial stop bit");
                bit = -1;
                if (sh == '\n') { printf("%s\n", line.c_str()); if (!line.compare(0, 6, "RESULT")) results++; lines.push_back(line); line.clear(); return true; }
                else if (sh != '\r') line += (char)sh;
            }
        }
        return false;
    }
};

// What both models share: the edges of the clock, bytes in and out, the output's delay.
struct Spi {
    int dly = 0; bool sck_q = false, cs_q = true; int rises = 0, sh = 0, cur = 0xFF; long last_rise = -1, min_period = 1 << 30;
    std::deque<int> pipe; int miso = 1, level = 1;
    virtual void select() {}
    virtual void deselect() {}
    virtual void got(int byte) = 0;      // a byte has come in
    virtual int next() = 0;              // the byte to send next
    virtual ~Spi() {}
    int step(bool cs_n, bool sck, bool mosi) {
        if (cs_q && !cs_n) { rises = 0; select(); }
        if (!cs_q && cs_n) deselect();
        if (!cs_n && sck && !sck_q) {
            if (last_rise >= 0 && k - last_rise < min_period) min_period = k - last_rise;
            last_rise = k;
            sh = ((sh << 1) | mosi) & 0xFF;
            if (++rises % 8 == 0) got(sh);
        }
        if (!cs_n && !sck && sck_q) {
            if (rises % 8 == 0) cur = next();
            level = (cur >> 7) & 1; cur = (cur << 1) & 0xFF;
        }
        if (cs_n) { level = 1; last_rise = -1; }
        pipe.push_back(level);                           // the pin shows the level of dly clocks ago
        while ((int)pipe.size() > dly + 1) pipe.pop_front();
        miso = pipe.front();
        sck_q = sck; cs_q = cs_n;
        return miso;
    }
};

#ifdef FLASH
struct Flash : Spi {
    std::vector<uint8_t> img; bool dead = false, ads = false, wrote = false; long flip = -1;
    int op = -1, n = 0; uint32_t a = 0; long reads = 0, bytes_out = 0;
    void select() override { op = -1; n = 0; }
    void got(int b) override {
        if (op < 0) {
            op = b; n = 0;
            if (b != 0x9F && b != 0x03 && b != 0x05 && b != 0x35 && b != 0x15) { wrote = true; bad("WRITE SEEN: the flash got an instruction that is not a read", b); }
            if (b == 0x03) reads++;
        } else if (op == 0x03 && n < 3) { a = (a << 8 | b) & 0xFFFFFF; n++; }
        else n++;
    }
    int next() override {
        if (dead || op < 0) return 0xFF;
        if (op == 0x9F) { static const int id[3] = {0xEF, 0x40, 0x19}; return n < 3 ? id[n] : 0xFF; }
        if (op == 0x05) return 0x00;
        if (op == 0x35) return 0x02;
        if (op == 0x15) return ads ? 0x61 : 0x60;
        if (op == 0x03 && n >= 3) {
            if (ads) return 0x00;                        // (the fourth address byte is still awaited: nothing sensible comes)
            uint32_t at = a; a = (a + 1) & 0xFFFFFF; bytes_out++;
            int v = at < img.size() ? img[at] : 0xFF;
            return (long)at == flip ? v ^ 0x04 : v;
        }
        return 0xFF;
    }
};
#else
static uint16_t crc16(const uint8_t *p, int n) {
    uint16_t c = 0;
    for (int i = 0; i < n; i++) { c ^= p[i] << 8; for (int j = 0; j < 8; j++) c = c & 0x8000 ? (c << 1) ^ 0x1021 : c << 1; }
    return c;
}
static int crc7(const uint8_t *p, int n) {               // x^7 + x^3 + 1, bit by bit
    int c = 0;
    for (int i = 0; i < n; i++) for (int j = 7; j >= 0; j--) { int in = ((p[i] >> j) & 1) ^ ((c >> 6) & 1); c = (c << 1) & 0x7F; if (in) c ^= 0x09; }
    return (c << 1) | 1;
}
// The card's write side (-DSDW), and the rules it checks there:
//   - a start token is $FE behind command 24 and $FC behind command 25; the stream ends with the stop token $FD,
//     or with command 12 after a block the card refused, and not the other way round (7.2.4, 7.3.3.1, 7.3.3.2);
//   - a block is 512 bytes and two check sum bytes, checked when check sums are on (7.2.2); the answer is
//     xxx0sss1 with sss 010 taken, 101 check sum wrong, 110 write error (7.3.3.1);
//   - while the card is busy nothing but $FF is sent, no command, and the card is not let go; command 0 in a
//     write or in the busy time is the worst of these (7.2.4, 7.2.8); the card may be let go while it is
//     busy, but not inside a block or a stream;
//   - the status is read (command 13) after a write, before the next write command (7.2.4);
//   - a token comes only after the card has answered the write command;
//   - a write goes to the four sectors from block= on and nowhere else.
struct Card : Spi {
    int kind = 3, bl = 9, busy = 3, lat = 2, cmd0_need = 1; uint32_t sectors = 31116288; bool stuck = false, bigger = false;
    long badcrc = -1, notoken = -1;
    bool oor = false, wp = false; uint32_t p1s = 2048, p1n = 1048576; int ptype = 0x76;
    long roend = -1; bool other = false;
    void power() {                                       // the card was out of its socket
        idle = true; inited = false; crc_on = false; acmd = false; multi = false; seen0 = false; high_clocks = 0; cmd0s = 0;
        out.clear(); fn = 0; busy_left = 0; wmode = 0; wdata = -1; need13 = false; oor_st = false;
    }
    long wr_lo = -1, wbusy = 4, lose = -1, wrongsec = -1, werr = -1, wcrc = -1, ro = -1, busyfor = -1, st2 = -1;
    std::map<uint32_t, std::vector<uint8_t>> store;      // the sectors that were written
    int wmode = 0, wdata = -1; uint8_t wbuf[514]; uint32_t wsector = 0; bool wfail = false, need13 = false, st2_now = false, oor_st = false;
    long nblock = 0, busy_left = 0, wlow = -1, whigh = -1, outside = 0;
    bool idle = true, inited = false, crc_on = false, acmd = false, wrote = false, multi = false, seen0 = false, badcrc_done = false;
    int left41 = 0, cmd0s = 0; long high_clocks = 0, multi_sector = 0, blocks = 0, cmds = 0;
    uint8_t f[6]; int fn = 0; std::deque<int> out; int busy_bytes = 0;
    void fresh(uint32_t s, uint8_t *p) {                 // the card as it was before the test
        for (int i = 0; i < 512; i++) { uint32_t x = s * 2654435761u + i * 40503u; p[i] = (x >> 11) ^ (x >> 3); }
        if (s == 0) {
            memset(p + 446, 0, 64);
            p[446 + 4] = ptype;                                                  // one partition
            for (int i = 0; i < 4; i++) { p[446 + 8 + i] = p1s >> (8 * i); p[446 + 12 + i] = p1n >> (8 * i); }
            p[510] = 0x55; p[511] = 0xAA;
        }
    }
    void sector(uint32_t s, uint8_t *p) {
        auto it = store.find(s);
        if (it != store.end()) memcpy(p, it->second.data(), 512); else fresh(s, p);
    }
    long changed(uint32_t *first) {                      // how many sectors are not as they were
        long n = 0; uint8_t p[512];
        for (auto &e : store) { fresh(e.first, p); if (memcmp(p, e.second.data(), 512)) { if (!n++) *first = e.first; } }
        return n;
    }
    void deselect() override {
        if (wmode == 2 || wdata >= 0) bad("the card was let go inside a write (7.2.4)");    // (in its busy time it may be let go)
    }
    void block_in() {                                    // 514 bytes have come
        nblock++; wdata = -1;
        bool crc_ok = !crc_on || crc16(wbuf, 512) == (wbuf[512] << 8 | wbuf[513]);
        int resp = 0xE5;
        if (!crc_ok) { resp = 0xEB; bad("a block's check sum is wrong", nblock); }
        else if (nblock == wcrc) resp = 0xEB;
        else if (nblock == werr || (ro >= 0 && nblock >= ro && (roend < 0 || nblock < roend)) || wfail) resp = 0xED;
        else {
            uint32_t to = wsector + (nblock == wrongsec ? 1 : 0);
            if (wr_lo < 0 || (long)wsector < wr_lo || (long)wsector >= wr_lo + 4) { wrote = true; outside++; bad("WRITE OUTSIDE THE BLOCK: sector", wsector); }
            if (wlow < 0 || (long)wsector < wlow) wlow = wsector;
            if ((long)wsector > whigh) whigh = wsector;
            if (to >= sectors) resp = 0xED;
            else if (nblock != lose) store[to] = std::vector<uint8_t>(wbuf, wbuf + 512);
        }
        if (resp != 0xE5) wfail = true;
        out.clear(); out.push_back(resp);
        busy_left = nblock == busyfor ? (1L << 40) : resp == 0xE5 ? wbusy : 0;
        if (nblock == st2) st2_now = true;
        need13 = true;
        if (wmode == 1) wmode = 0; else wsector++;
    }
    void block(const uint8_t *p, int n, bool spoil = false) {
        for (int i = 0; i < lat; i++) out.push_back(0xFF);
        out.push_back(0xFE);
        for (int i = 0; i < n; i++) out.push_back(p[i]);
        uint16_t c = crc16(p, n) ^ (spoil ? 0x0100 : 0);
        out.push_back(c >> 8); out.push_back(c & 0xFF);
        blocks++;
    }
    void queue_sector() {
        if (multi_sector == notoken) { multi = false; return; }
        uint8_t p[512]; sector((uint32_t)multi_sector, p);
        bool spoil = multi_sector == badcrc && !badcrc_done;
        if (spoil) badcrc_done = true;
        block(p, 512, spoil); multi_sector++;
    }
    void csd(uint8_t *p) {
        memset(p, 0, 16);
        if (kind == 3) { uint32_t c = sectors / 1024 - 1; p[0] = 0x40; p[5] = 0x59; p[7] = (c >> 16) & 0x3F; p[8] = c >> 8; p[9] = c; }
        else { uint32_t c = (sectors >> (bl - 9)) / 512 - 1; p[5] = 0x50 | bl; p[6] = (c >> 10) & 3; p[7] = c >> 2; p[8] = (c & 3) << 6; p[9] = 3; p[10] = 0x80; }
        if (wp) p[14] = 0x10;                            // temporary write protection (5.3.2)
        p[15] = 0x01;
    }
    void r1(int v) { out.clear(); out.push_back(0xFF); out.push_back(v); }
    void got(int b) override {
        if (kind == 0) return;
        if (wdata >= 0) { wbuf[wdata++] = b; if (wdata == 514) block_in(); return; }
        if (busy_left > 0 && out.empty() && fn == 0 && b != 0xFF) bad("something was sent to the card while it was busy (7.2.8)", b);
        if (fn == 0) {
            if ((b & 0xC0) == 0x40) { f[0] = b; fn = 1; }
            else if (b == 0xFF) ;
            else if ((wmode == 1 && b == 0xFE) || (wmode == 2 && b == 0xFC)) {
                if (!out.empty()) bad("a start token before the card has answered the command");
                wdata = 0;
            } else if (wmode == 2 && b == 0xFD) {
                if (wfail) bad("the stop token after a block the card refused: command 12 is wanted (7.3.3.1)");
                wmode = 0; out.clear(); out.push_back(0xFF); busy_left = wbusy;
            } else { wrote = true; bad("WRITE SEEN: the card got a byte that is neither $FF, a command nor a token it waits for", b); }
            return;
        }
        f[fn++] = b;
        if (fn < 6) return;
        fn = 0; cmds++;
        int ix = f[0] & 0x3F, base = idle ? 0x01 : 0x00; uint32_t a = f[1] << 24 | f[2] << 16 | f[3] << 8 | f[4];
        bool was_acmd = acmd; acmd = false;
        if ((crc_on || ix == 0 || ix == 8) && crc7(f, 5) != f[5]) { bad("a command's check sum is wrong", ix); r1(base | 0x08); return; }
        if (ix == 0 && f[5] != 0x95) bad("command 0's check sum is not 95");
        if (ix != 12 && !out.empty() && !was_acmd && ix != 0) bad("a command while the card still sends", ix);
        if (busy_left > 0) { bad(ix == 0 ? "COMMAND 0 WHILE THE CARD IS BUSY WITH A WRITE (7.2.4)" : "a command while the card is busy (7.2.8)", ix); busy_left = 0; }
        if (wmode == 2 && ix != 12) bad(ix == 0 ? "COMMAND 0 INSIDE A WRITE STREAM (7.2.4)" : "a command inside a write stream that is not command 12", ix);
        if (wmode && ix != 12) wmode = 0;
        if (was_acmd) {
            if (ix == 41) {
                if (!seen0) bad("command 41 before command 0");
                if (kind == 3 && !(a & 0x40000000)) { r1(0x01); return; }       // no high capacity asked for: never ready
                if (stuck || left41 > 0) { left41--; r1(0x01); return; }
                idle = false; inited = true; r1(0x00); return;
            }
            bad("an application command that the test does not use", ix); r1(base | 0x04); return;
        }
        uint8_t p[512];
        switch (ix) {
        case 0:
            if (!seen0 && high_clocks < 74) bad("command 0 after fewer than 74 clocks with chip select high", high_clocks);
            multi = false; out.clear(); busy_bytes = 0;
            if (++cmd0s < cmd0_need) { out.clear(); return; }                    // not answered yet
            seen0 = true; idle = true; inited = false; crc_on = false; left41 = busy; r1(0x01); return;
        case 8:
            if (kind == 1) { r1(base | 0x04); return; }
            r1(base); out.push_back(0); out.push_back(0); out.push_back((a >> 8) & 0x0F); out.push_back(a & 0xFF); return;
        case 55: acmd = true; r1(base); return;
        case 58: r1(base); out.push_back((idle ? 0 : 0x80) | (kind == 3 && !idle ? 0x40 : 0)); out.push_back(0xFF); out.push_back(0x80); out.push_back(0); return;
        case 59: crc_on = a & 1; r1(base); return;
        case 13:
            if (idle) bad("the status is asked for in the start-up state (7.2.7)");
            r1(base); out.push_back((st2_now ? 0x04 : 0) | (oor_st ? 0x80 : 0)); st2_now = false; oor_st = false; need13 = false; return;   // cleared by the reading (4.10.1)
        case 12:
            if (wmode == 2) { if (!wfail) bad("command 12 inside a write stream that the card did not refuse (7.3.3.2)"); wmode = 0; wfail = false; }
            multi = false; out.clear(); out.push_back(0x7F); out.push_back(0xFF); out.push_back(0x00);     // the stuff byte, then the answer
            for (int i = 0; i < 3; i++) out.push_back(0x00);                     // busy for a moment
            return;
        }
        if (idle) { bad("a command the card does not take during start-up", ix); r1(0x05); return; }
        switch (ix) {
        case 16: if (a != 512) bad("a block length that is not 512", a); r1(0); return;
        case 9:  r1(0); csd(p); block(p, 16); return;
        case 10: r1(0); memset(p, 0, 16); p[0] = 0x1B; memcpy(p + 1, other ? "SMOTHER" : "SMBENCH", 7); p[8] = 0x10; p[13] = 0x01; p[14] = 0x9C; block(p, 16); return;
        case 17: case 18: {
            if (kind != 3 && (a & 511)) { bad("a byte address that is not a multiple of 512", a); r1(0x20); return; }
            uint32_t s = kind == 3 ? a : a >> 9;
            if (s >= sectors + (bigger ? 1 : 0)) {
                oor_st = true;                       // "out of range" stays in the status until it is read (4.10.1)
                if (oor) { r1(0); for (int i = 0; i < lat; i++) out.push_back(0xFF); out.push_back(0x08); }     // an error token: out of range (7.3.3.3)
                else r1(0x40);
                return;
            }
            r1(0);
            multi_sector = s;
            if (ix == 17) { sector(s, p); block(p, 512); } else { multi = true; queue_sector(); }
            return; }
        }
        if ((ix == 24 || ix == 25) && wr_lo >= 0) {                              // the write test (7.2.4)
            if (kind != 3 && (a & 511)) { bad("a byte address that is not a multiple of 512", a); r1(0x20); return; }
            if (need13) bad("a write command although the status was not read after the write before (7.2.4)");
            uint32_t s = kind == 3 ? a : a >> 9;
            if (s >= sectors) { oor_st = true; r1(0x40); return; }
            r1(0); wmode = ix == 24 ? 1 : 2; wsector = s; wfail = false;
            return;
        }
        wrote = true; bad("WRITE SEEN: the card got a command that the test must never send", ix);
        r1(base | 0x04);
    }
    int next() override {
        if (kind == 0) return 0xFF;
        if (out.empty() && busy_left > 0 && wdata < 0) { busy_left--; return 0x00; }
        if (out.empty() && multi) queue_sector();
        if (out.empty()) return 0xFF;
        int v = out.front(); out.pop_front(); return v;
    }
};
#endif

int main(int argc, char **argv) {
    Verilated::commandArgs(argc, argv);
    Top t; Serial s;
    long runs = arg(argc, argv, "runs", 2), max = arg(argc, argv, "max", 400000000L);
#ifdef FLASH
    Flash d;
    d.dead = arg(argc, argv, "dead", 0); d.ads = arg(argc, argv, "ads", 0); d.flip = arg(argc, argv, "flip", -1);
    if (const char *f = sarg(argc, argv, "img")) {
        FILE *fp = fopen(f, "rb"); if (!fp) { printf("BENCH: no file %s\n", f); return 2; }
        int c; while ((c = fgetc(fp)) != EOF) d.img.push_back((uint8_t)c);
        fclose(fp);
    }
    long driven = 0, driven_at_result = 0;
    t.flash_miso = 1; t.flash_cs_n = 1; t.flash_mosi = 1;
#else
    Card d;
    d.kind = arg(argc, argv, "kind", 3); d.sectors = (uint32_t)arg(argc, argv, "sectors", 31116288); d.bl = arg(argc, argv, "bl", 9);
    d.busy = arg(argc, argv, "busy", 3); d.lat = arg(argc, argv, "lat", 2); d.cmd0_need = arg(argc, argv, "cmd0", 1);
    d.stuck = arg(argc, argv, "stuck", 0); d.badcrc = arg(argc, argv, "badcrc", -1); d.notoken = arg(argc, argv, "notoken", -1);
    d.bigger = arg(argc, argv, "bigger", 0); d.oor = arg(argc, argv, "oor", 0); d.wp = arg(argc, argv, "wp", 0);
    d.ptype = arg(argc, argv, "ptype", 0x76);
    if (const char *p1 = sarg(argc, argv, "p1")) { d.p1s = strtoul(p1, 0, 0); if (const char *c = strchr(p1, ',')) d.p1n = strtoul(c + 1, 0, 0); }
#ifdef SDW
    d.wr_lo = arg(argc, argv, "block", -1); d.wbusy = arg(argc, argv, "wbusy", 4); d.lose = arg(argc, argv, "lose", -1);
    d.wrongsec = arg(argc, argv, "wrongsec", -1); d.werr = arg(argc, argv, "werr", -1); d.wcrc = arg(argc, argv, "wcrc", -1);
    d.roend = arg(argc, argv, "roend", -1);
    d.ro = arg(argc, argv, "ro", -1); d.busyfor = arg(argc, argv, "busyfor", -1); d.st2 = arg(argc, argv, "st2", -1);
#endif
    t.sd_d0 = 1; t.sd_d1 = 1; t.sd_d2 = 1;
    long slow_min = 1 << 30, fast_min = 1 << 30; bool sck_q = false; long rise_q = -1;
#endif
    d.dly = arg(argc, argv, "dly", 0);
    int leds = 0, led_or = 0;
#ifndef FLASH
    long g1 = -1, g2 = -1; int kind0 = d.kind; bool was_gone = false, swap = arg(argc, argv, "other", 0);
    if (const char *g = sarg(argc, argv, "gone")) { g1 = strtol(g, 0, 0); if (const char *c = strchr(g, ',')) g2 = strtol(c + 1, 0, 0); }
#endif
    long tail = 20000;                                   // clocks after the last result, for the LEDs
    for (k = 0; k < max && (s.results < runs || tail-- > 0); k++) {
        t.clk_25m = 1; t.eval();
#ifdef FLASH
        bool en = t.flash_cs_n__en, ts = t.rootp->a7_0c_flash__DOT__u_mclk__DOT__ts;
        if (en != (bool)t.flash_mosi__en || en == ts) bad("the flash's pins are not switched together");
        bool cs_n = en ? t.flash_cs_n__out : 1, sck = ts ? 0 : t.rootp->a7_0c_flash__DOT__u_mclk__DOT__mclk;
        driven += en;
        t.flash_miso = d.step(cs_n, sck, en ? t.flash_mosi__out : 1);
        t.flash_cs_n = cs_n; t.flash_mosi = en ? t.flash_mosi__out : 1;
#else
        { bool gone = g1 >= 0 && s.results >= g1 && s.results < g2;
          if (gone && !was_gone) d.kind = 0;
          if (!gone && was_gone) { d.kind = kind0; d.power(); d.other = swap; }
          was_gone = gone; }
        // the clock's rate: 400 kHz at most until the card has left its start-up state, 25 MHz at most afterwards
        if (t.sd_clk && !sck_q) {
            if (rise_q >= 0 && d.kind) { long p = k - rise_q; if (d.inited) { if (p < fast_min) fast_min = p; } else if (p < slow_min) slow_min = p; }
            rise_q = k;
            if (t.sd_d3) d.high_clocks++;
        }
        sck_q = t.sd_clk;
        t.sd_d0 = d.step(t.sd_d3, t.sd_clk, t.sd_cmd);
#endif
#ifdef TRACE                                     // (built by hand with --public-flat-rw: every instruction and data access)
        { auto *r = t.rootp; static long n = 0;
          if (n < TRACE && r->a7_0d_sd__DOT__u_b__DOT__dbg_insn) { n++; printf("BENCH: pc %08X\n", r->a7_0d_sd__DOT__u_b__DOT__dbg_pc); }
          if (n < TRACE && r->a7_0d_sd__DOT__u_b__DOT__d_done) printf("BENCH:   %s %08X size %d: %08X%s\n", r->a7_0d_sd__DOT__u_b__DOT__d_we ? "write" : "read ",
              r->a7_0d_sd__DOT__u_b__DOT__d_addr, r->a7_0d_sd__DOT__u_b__DOT__d_size, r->a7_0d_sd__DOT__u_b__DOT__d_we ? r->a7_0d_sd__DOT__u_b__DOT__d_wdata : r->a7_0d_sd__DOT__u_b__DOT__d_rdata,
              r->a7_0d_sd__DOT__u_b__DOT__d_err ? " BUS ERROR" : ""); }
#endif
        leds = t.led_g | t.led_r << 1 | t.led_b << 2; led_or |= leds;
        if (s.step(t.uart_tx) && !s.lines.back().compare(0, 6, "RESULT")) {
#ifdef FLASH
            if (en) driven_at_result++;
#endif
        }
        t.clk_25m = 0; t.eval();
    }
    if (s.results < runs) bad("the run did not come to its end", s.results);
#ifdef FLASH
    if (driven_at_result) bad("the flash's pins are driven while the result is printed", driven_at_result);
    if (d.min_period < 2) bad("the flash's clock is faster than the system clock divided by 2", d.min_period);
    printf("BENCH: flash: %ld reads, %ld bytes read, pins driven in %ld of %ld clocks, shortest clock period %ld, LEDs at the end %d%s\n",
           d.reads, d.bytes_out, driven, k, d.min_period, leds, d.wrote ? ", WRITE SEEN" : "");
#else
    if (d.kind && d.seen0 && slow_min < 213) bad("the clock is faster than 400 kHz during the card's start-up", slow_min);
    if (fast_min < 4) bad("the clock is faster than 25 MHz", fast_min);
    printf("BENCH: card: %ld commands, %ld blocks sent, shortest clock period %ld in start-up and %ld after it, LEDs at the end %d%s\n",
           d.cmds, d.blocks, slow_min, fast_min, leds, d.wrote ? ", WRITE SEEN" : "");
#ifdef SDW
    { uint32_t first = 0; long n = d.changed(&first), want = arg(argc, argv, "changed", 0);
      if (d.need13 && d.busy_left <= 0) bad("the status was not read after the last write (7.2.4)");
      if (d.wmode || d.wdata >= 0) bad("the run ends inside a write");
      printf("BENCH: writes: %ld blocks to sectors %ld to %ld, %ld outside the block; the card at the end: ", d.nblock, d.wlow, d.whigh, d.outside);
      if (n) printf("CHANGED in %ld sector(s), the first %u\n", n, first); else printf("as it was\n");
      if (n && !want) bad("THE CARD IS CHANGED at the end: sectors", n);
      if (!n && want) bad("the card was expected to be changed at the end and is not"); }
#endif
#endif
    printf("BENCH: %s\n", problems ? "PROBLEMS" : "the model saw nothing wrong");
    (void)led_or;
    return problems != 0;
}
