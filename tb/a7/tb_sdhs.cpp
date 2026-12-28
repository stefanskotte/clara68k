// Bench of bench test 0f (docs/SDHS_TEST.md): the whole top level a7_0f_sdhs with a model of an SD card in SPI
// mode at the pins, a card that has the high speed function and whose output comes a settable time after the
// clock.  Written from scratch for this project (clean-room rule in CLAUDE.md): the card's commands as in
// tb_bench.cpp (this project's own model, checked against the SD Association's Physical Layer Simplified
// Specification 9.10), the switch command and its status block from that specification's 4.3.10, 4.3.11,
// 7.2.13 and 7.2.14.  The specification's simplified edition prints no bus timing, so WHEN the card's output
// changes is this bench's setting and not a statement about real cards: in the mode a card starts in it
// changes dsdly after the FALLING clock edge; in high speed mode it stops being valid ohold after the RISING
// edge and is valid again odly after it.
//
// TIME.  A system clock is 11,760 ps here, in 40 steps of 294 ps.  The design gets its three clocks' edges at
// steps 0 and 20 (clk), 7 and 27 (ckb, 63 degrees later), 13 and 33 (ckc, 117 degrees).  The pins: what the
// design drives reaches the card `tout` ps later; what the card drives reaches the design's flip-flops `tin`
// ps later; the card clock's own pin comes back after tout + tin.  While the card's output is not valid the
// bench gives a random level.
//
// THE CARD RECORDS EVERY COMMAND.  One that is not in the reading list of docs/SDHS_TEST.md section 5, a
// command 6 that is not the question or the order for high speed, or a byte that is neither $FF nor a
// command makes the run fail ("WRITE SEEN" and the like), and the list of what was seen is printed at the end.
// The card also checks the clock: 400 kHz or less until the start-up is over, 25 MHz or less in the mode it
// starts in if it is a card that switches (a card that does not is read at 42.5 MHz without the switch since
// revision 3 of the test, and the bench says so), 50 MHz or less always (clocks with chip select high count too).
//
// The serial text goes to standard output; lines that begin with "BENCH" are the bench's own.  The exit code
// is 0 when the card saw nothing wrong.
//
//   runs=N      stop after N lines that begin with RESULT (1)       max=N   or after N clocks (600,000,000)
//   kind=0 none, 1 version 1, 2 version 2 with standard capacity, 3 high capacity (3);  sectors=N (31116288)
//   hs=0        the card knows command 6 but has no high speed function
//   nocmd6=1    the card does not know command 6 (and says so in its register of sizes)
//   refuse=1    the card says it has the function and then does not switch
//   odly=PS     high speed mode: valid again this long after the rising edge (6000)
//   ohold=PS    high speed mode: valid until this long after the rising edge (2500)
//   dsdly=PS    the starting mode: valid this long after the falling edge (5000)
//   tout=PS, tin=PS   the pins' delays (3000, 1000)
//   flake=PS,N  for PS after the output has become valid in high speed mode, one bit in N is wrong
//   badcrc=S,K  sector S comes with a wrong check sum the Kth time it is sent in a read of several sectors
//   baddata=S,K sector S comes with one wrong bit and a check sum that fits it, the Kth time it is sent so
//   blank=1     the card is all zeros
//   letgo=1     chip select raised inside a command or in the middle of a read is expected: said, not counted
//   phlead=1    the two phase clocks come 63 and 117 degrees BEFORE the system clock (a wrong PLL setting)
//   busy=N      command 41 answers "not yet" N times (3)            lat=N   bytes of $FF before a block (2)
//   stuck=1     the card never leaves its start-up state
//   pull=N      the card is taken out after it has sent N blocks, and put back at the next RESULT line
//   swap=R      at the Rth RESULT line another card is put in (odly2=PS: its output delay)
//   acc=US      every read (commands 17 and 18): the first block does not begin before US microseconds after
//               the command (the specification, 4.6.2.1, lets a card take up to 100 ms: acc=100000)
//   acc1=US     the same, but only for the first read after each start-up (command 0)
//   trace=1     every command is printed with its time
//   no42=1      in the mode it starts in, the card's output is never valid when its clock is faster than 25 MHz
//   late=1      a command in the middle of a read is expected (a card slower than the specification allows): said, not counted
//   wedge=1     a card that, once it has been sent a command in the middle of a read, answers nothing until
//               it is told to stop (command 12) or started again
//
// A READ IN PROGRESS (session H2).  From a read command until its block (or, for command 18, the stop) the
// card is busy with the read.  What a card does then is not said in the specification's simplified edition,
// so this card does what the bench run of 28 December 2026 suggests of real ones: with chip select raised
// and lowered again the read simply goes on (the block still comes, when its time has come), and a command
// other than "stop" sent meanwhile gets NO answer.  Both are things a host must not do, and the bench counts
// each as a problem ("chip select raised in the middle of a read", "a command while the card still sends").
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <cstdint>
#include <deque>
#include <map>
#include <string>
#include <vector>
#include "verilated.h"
#include "Va7_0f_sdhs.h"
#include "Va7_0f_sdhs___024root.h"
typedef Va7_0f_sdhs Top;

static const long TCK = 11760, STEP = 294;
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
static uint32_t rnd_s = 12345;
static uint32_t rnd() { rnd_s ^= rnd_s << 13; rnd_s ^= rnd_s >> 17; rnd_s ^= rnd_s << 5; return rnd_s; }

struct Serial {                          // 8 clocks per bit
    int bit = -1, cnt = 0, sh = 0; std::string line; int results = 0;
    bool step(bool tx) {                 // true when a line is complete
        if (bit < 0) { if (!tx) { bit = 0; cnt = 12; sh = 0; } }
        else if (--cnt == 0) {
            if (bit < 8) { sh |= tx << bit; bit++; cnt = 8; }
            else {
                if (!tx) bad("serial stop bit");
                bit = -1;
                if (sh == '\n') { printf("%s\n", line.c_str()); bool r = !line.compare(0, 6, "RESULT"); if (r) results++; line.clear(); return r; }
                else if (sh != '\r') line += (char)sh;
            }
        }
        return false;
    }
};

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

// A level on a wire with the time from which it holds.  X: not valid (a random level); F: valid but flaky
struct Ev { long t; int v; };
enum { L0 = 0, L1 = 1, LX = 2, F0 = 4, F1 = 5 };
struct Line {
    std::deque<Ev> q; int cur = 1;
    void put(long t, int v) {
        while (!q.empty() && q.back().t >= t) q.pop_back();          // a later edge overtakes what was still to come
        q.push_back({t, v});
    }
    int at(long t) { while (!q.empty() && q.front().t <= t) { cur = q.front().v; q.pop_front(); } return cur; }
};

struct Card {
    // settings
    int kind = 3, busy = 3, lat = 2; uint32_t sectors = 31116288; bool letgo = false; int nlet = 0; bool stuck = false, hs_has = true, nocmd6 = false, refuse = false, blank = false;
    long acc = 0, acc1 = 0, ready_t = 0, tnow = 0; bool first_read = true, wedge = false, wedged = false, rd_open = false;
    long odly = 6000, ohold = 2500, dsdly = 5000, flake_ps = 0, flake_n = 0, badcrc = -1, badk = 1, pull = -1, baddata = -1, baddk = 1, baddseen = 0;
    int serial = 1;
    // state
    bool present = true, idle = true, crc_on = false, acmd = false, multi = false, seen0 = false, hs = false, hs_next = false;
    int left41 = 0; long high_clocks = 0, multi_sector = 0, blocks = 0, badseen = 0;
    uint8_t f[6]; int fn = 0; std::deque<int> out;
    std::map<int, long> seen; long acmds = 0, c6q = 0, c6s = 0; bool wrote = false;
    // the pins
    bool sck_q = false, cs_q = true; int rises = 0, sh = 0, cur = 0xFF; long last_rise = -1;
    long min_start = 1L << 40, min_ds = 1L << 40, min_hs = 1L << 40;
    Line dout;
    void power() {
        idle = true; crc_on = false; acmd = false; multi = false; seen0 = false; hs = false; hs_next = false; high_clocks = 0;
        out.clear(); fn = 0; cur = 0xFF; last_rise = -1; first_read = true; wedged = false; rd_open = false;
    }
    void wait_acc() {                                    // a read's first block: not before its time (-1 in `out`: wait)
        long us = acc; if (first_read && acc1 > us) us = acc1;
        first_read = false;
        if (us) { ready_t = tnow + us * 1000000L; out.push_back(-1); }
    }
    void sector(uint32_t s, uint8_t *p) {
        if (blank) { memset(p, 0, 512); return; }
        for (int i = 0; i < 512; i++) { uint32_t x = (s + 77u * serial) * 2654435761u + i * 40503u; p[i] = (x >> 11) ^ (x >> 3); }
    }
    void block(const uint8_t *p, int n, bool spoil = false) {
        for (int i = 0; i < lat; i++) out.push_back(0xFF);
        out.push_back(0xFE);
        for (int i = 0; i < n; i++) out.push_back(p[i]);
        uint16_t c = crc16(p, n) ^ (spoil ? 0x0100 : 0);
        out.push_back(c >> 8); out.push_back(c & 0xFF);
        blocks++; rd_open = true;
        if (pull >= 0 && blocks >= pull) { present = false; pull = -1; printf("BENCH: the card is taken out\n"); }
    }
    void queue_sector() {
        uint8_t p[512]; sector((uint32_t)multi_sector, p);
        if (multi_sector == baddata && ++baddseen == baddk) p[100] ^= 0x01;
        bool spoil = multi_sector == badcrc && ++badseen == badk;
        block(p, 512, spoil); multi_sector++;
    }
    void csd(uint8_t *p) {
        memset(p, 0, 16);
        int ccc = 0x1B5 | (nocmd6 ? 0 : 0x400);
        if (kind == 3) { uint32_t c = sectors / 1024 - 1; p[0] = 0x40; p[5] = 0x09; p[7] = (c >> 16) & 0x3F; p[8] = c >> 8; p[9] = c; }
        else { uint32_t c = sectors / 512 - 1; p[5] = 0x09; p[6] = (c >> 10) & 3; p[7] = c >> 2; p[8] = (c & 3) << 6; p[9] = 3; p[10] = 0x80; }
        p[3] = hs ? 0x5A : 0x32;
        p[4] = ccc >> 4; p[5] |= (ccc & 15) << 4;
        p[15] = 0x01;
    }
    void r1(int v) { out.clear(); out.push_back(0xFF); out.push_back(v); }
    void got(int b) {
        if (fn == 0) {
            if ((b & 0xC0) == 0x40) { f[0] = b; fn = 1; }
            else if (b != 0xFF) { wrote = true; bad("WRITE SEEN: the card got a byte that is neither $FF nor a command", b); }
            return;
        }
        f[fn++] = b;
        if (fn < 6) return;
        fn = 0;
        int ix = f[0] & 0x3F, base = idle ? 0x01 : 0x00;
        if (trace) printf("BENCH: trace: command %d at %ld us, %zu bytes still to send\n", ix, tnow / 1000000, out.size()); uint32_t a = (uint32_t)f[1] << 24 | f[2] << 16 | f[3] << 8 | f[4];
        bool was_acmd = acmd; acmd = false;
        if ((crc_on || ix == 0 || ix == 8) && crc7(f, 5) != f[5]) { bad("a command's check sum is wrong", ix); r1(base | 0x08); return; }
        static const int rd[] = {0, 6, 8, 9, 10, 12, 13, 16, 17, 18, 55, 58, 59};
        bool ok = false;
        if (was_acmd) { ok = ix == 13 || ix == 41 || ix == 51; acmds++; seen[100 + ix]++; }
        else { for (int v : rd) ok |= v == ix; seen[ix]++; }
        if (!ok) { wrote = true; bad(was_acmd ? "WRITE SEEN: an application command that is not 13, 41 or 51" : "WRITE SEEN: a command that is not in the reading list", ix); r1(base | 0x04); return; }
        if (ix != 12 && ix != 0 && (wedged || (!out.empty() && !was_acmd))) {         // busy with a read: no answer
            if (late) { if (!nlate++) printf("BENCH: a command (%d) in the middle of a read got no answer, as this run expects\n", ix); }
            else if (!wedged) bad("a command while the card still sends", ix);
            if (wedge) wedged = true;
            return;
        }
        if (was_acmd) {
            if (ix == 41) {
                if (!seen0) bad("command 41 before command 0");
                if (kind == 3 && !(a & 0x40000000)) { r1(0x01); return; }
                if (stuck || left41 > 0) { left41--; r1(0x01); return; }
                idle = false; r1(0x00); return;
            }
            if (ix == 51 && !idle) { uint8_t p[8] = {0x02, 0x35, 0x80, 0, 0, 0, 0, 0}; if (kind == 1) { p[0] = 0x00; p[1] = 0x01; } r1(0); block(p, 8); return; }
            r1(base | 0x04); return;
        }
        uint8_t p[512];
        switch (ix) {
        case 0:
            if (!seen0 && high_clocks < 74) bad("command 0 after fewer than 74 clocks with chip select high", high_clocks);
            multi = false; out.clear(); hs = false; hs_next = false;            // command 0 puts every function back (4.3.10.1)
            first_read = true; wedged = false; rd_open = false;
            seen0 = true; idle = true; crc_on = false; left41 = busy; r1(0x01); return;
        case 8:
            if (kind == 1) { r1(base | 0x04); return; }
            r1(base); out.push_back(0); out.push_back(0); out.push_back((a >> 8) & 0x0F); out.push_back(a & 0xFF); return;
        case 55: acmd = true; r1(base); return;
        case 58: r1(base); out.push_back((idle ? 0 : 0x80) | (kind == 3 && !idle ? 0x40 : 0)); out.push_back(0xFF); out.push_back(0x80); out.push_back(0); return;
        case 59: crc_on = a & 1; r1(base); return;
        case 13:
            if (idle) bad("the status is asked for in the start-up state (7.2.7)");
            r1(base); out.push_back(0); return;
        case 12:
            multi = false; wedged = false; rd_open = false; out.clear(); out.push_back(0x7F); out.push_back(0xFF); out.push_back(0x00);
            for (int i = 0; i < 3; i++) out.push_back(0x00);
            return;
        }
        if (idle) { bad("a command the card does not take during start-up", ix); r1(0x05); return; }
        switch (ix) {
        case 6: {                                        // 4.3.10: the status block of 64 bytes
            if (a != 0x00FFFFF1u && a != 0x80FFFFF1u) { wrote = true; bad("SWITCH SEEN: command 6 for something other than high speed", a); }
            if (nocmd6) { r1(0x04); return; }
            bool set = a >> 31, want = (a & 15) == 1, can = hs_has && want;
            if (set) c6s++; else c6q++;
            memset(p, 0, 64);
            p[0] = 0x00; p[1] = can ? 0xC8 : 0x64;                               // the current, with the function asked for
            for (int g = 0; g < 5; g++) { p[2 + 2 * g] = 0x80; p[3 + 2 * g] = 0x01; }
            p[12] = 0x80; p[13] = hs_has ? 0x03 : 0x01;                          // group 1: functions 0 and, if there, 1
            int sel = !want ? ((a & 15) == 15 ? hs : 0) : !hs_has ? 15 : (set && refuse) ? 15 : 1;
            p[16] = sel;
            if (sel == 15) { p[0] = 0; p[1] = 0; }
            r1(0); block(p, 64);
            if (set && sel == 1) hs_next = true;         // takes effect when the block has gone out
            return;
        }
        case 16: if (a != 512) bad("a block length that is not 512", a); r1(0); return;
        case 9:  r1(0); csd(p); block(p, 16); return;
        case 10: r1(0); memset(p, 0, 16); p[0] = 0x1B; memcpy(p + 1, serial == 1 ? "SMBENCH" : "SMOTHER", 7); p[8] = 0x10; p[9] = serial; p[13] = 0x01; p[14] = 0x9C; block(p, 16); return;
        case 17: case 18: {
            if (kind != 3 && (a & 511)) { bad("a byte address that is not a multiple of 512", a); r1(0x20); return; }
            uint32_t s = kind == 3 ? a : a >> 9;
            if (s >= sectors) { r1(0x40); return; }
            r1(0); wait_acc();
            if (ix == 17) { sector(s, p); block(p, 512); }
            else { multi = true; multi_sector = s; queue_sector(); }
            return;
        }
        }
        r1(0x04);
    }
    bool trace = false, late = false, no42 = false; int nlate = 0; long last_per = 0;
    int next() {
        if (!present || kind == 0) return 0xFF;
        if (out.empty() && hs_next) { hs = true; hs_next = false; }
        if (out.empty() && multi) { if (multi_sector < (long)sectors) queue_sector(); else multi = false; }
        if (out.empty()) { rd_open = false; return 0xFF; }
        if (out.front() == -1) { if (tnow < ready_t) return 0xFF; out.pop_front(); }
        int v = out.front(); out.pop_front(); return v;
    }
    void launch(long t, bool rising) {                   // the next bit goes to the pin
        if (rises % 8 == 0) cur = next();
        int lv = (cur >> 7) & 1; cur = (cur << 1) & 0xFF;
        if (rising) {
            dout.put(t + ohold, LX);
            if (flake_n) { dout.put(t + odly, F0 + lv); dout.put(t + odly + flake_ps, lv); }
            else dout.put(t + odly, lv);
        } else { dout.put(t, LX); if (!(no42 && last_per > 0 && last_per < 40000)) dout.put(t + dsdly, lv); }
    }
    // the card's pins at time t (the design's outputs, already delayed)
    void pins(long t, bool cs_n, bool sck, bool mosi) {
        bool sel = !cs_n && present && kind != 0;
        tnow = t;
        if (!cs_q && cs_n && present && kind != 0 && rd_open && (multi || !out.empty())) {
            if (letgo) { if (!nlet++) printf("BENCH: the card was let go in the middle of a read, as this run expects\n"); }
            else bad("chip select raised in the middle of a read", (long)out.size());
        }
        if (cs_q && !cs_n) { rises = 0; fn = 0; cur = 0xFF; if (sel) dout.put(t, L1); }
        if (!cs_q && cs_n) { dout.put(t, L1); if (fn) { if (letgo) { if (!nlet++) printf("BENCH: the card was let go inside a command (%d), as this run expects\n", fn); } else bad("the card was let go inside a command", fn); } }
        if (sck && !sck_q) {
            if (last_rise >= 0) {
                long per = t - last_rise; last_per = per;
                if (!seen0 || idle) { if (per < min_start) min_start = per; }
                else if (hs) { if (per < min_hs) min_hs = per; }
                else if (per < min_ds) min_ds = per;
            }
            last_rise = t;
            if (cs_n) high_clocks++;
            if (sel) {
                sh = ((sh << 1) | mosi) & 0xFF;
                if (++rises % 8 == 0) got(sh);
                if (hs) launch(t, true);                 // high speed mode: the next bit leaves at the rising edge
            }
        }
        if (!sck && sck_q && sel && !hs) launch(t, false);
        sck_q = sck; cs_q = cs_n;
    }
    int level(long t) {
        int v = dout.at(t);
        if (!present || kind == 0) return 1;
        if (v == LX) return rnd() & 1;
        if (v >= F0) return (flake_n && rnd() % flake_n == 0) ? !(v & 1) : (v & 1);
        return v;
    }
};

int main(int argc, char **argv) {
    Verilated::commandArgs(argc, argv);
    Top *top = new Top;
    auto *r = top->rootp;
    Serial ser;
    Card card;
    long max = arg(argc, argv, "max", 600000000), runs = arg(argc, argv, "runs", 1);
    long tout = arg(argc, argv, "tout", 3000), tin = arg(argc, argv, "tin", 1000);
    card.kind = (int)arg(argc, argv, "kind", 3); card.sectors = (uint32_t)arg(argc, argv, "sectors", 31116288);
    card.hs_has = arg(argc, argv, "hs", 1); card.nocmd6 = arg(argc, argv, "nocmd6", 0); card.refuse = arg(argc, argv, "refuse", 0);
    card.odly = arg(argc, argv, "odly", 6000); card.ohold = arg(argc, argv, "ohold", 2500); card.dsdly = arg(argc, argv, "dsdly", 5000);
    card.blank = arg(argc, argv, "blank", 0); card.busy = (int)arg(argc, argv, "busy", 3); card.lat = (int)arg(argc, argv, "lat", 2);
    card.stuck = arg(argc, argv, "stuck", 0); card.pull = arg(argc, argv, "pull", -1);
    long swap = arg(argc, argv, "swap", -1), odly2 = arg(argc, argv, "odly2", card.odly);
    if (const char *s = sarg(argc, argv, "flake")) { card.flake_ps = strtol(s, 0, 0); const char *c = strchr(s, ','); card.flake_n = c ? strtol(c + 1, 0, 0) : 1000; }
    if (const char *s = sarg(argc, argv, "badcrc")) { card.badcrc = strtol(s, 0, 0); const char *c = strchr(s, ','); card.badk = c ? strtol(c + 1, 0, 0) : 1; }
    if (const char *s = sarg(argc, argv, "baddata")) { card.baddata = strtol(s, 0, 0); const char *c = strchr(s, ','); card.baddk = c ? strtol(c + 1, 0, 0) : 1; }
    if (card.kind == 1) card.nocmd6 = true;
    card.letgo = arg(argc, argv, "letgo", 0);
    card.acc = arg(argc, argv, "acc", 0); card.acc1 = arg(argc, argv, "acc1", 0); card.wedge = arg(argc, argv, "wedge", 0); card.trace = arg(argc, argv, "trace", 0); card.late = arg(argc, argv, "late", 0); card.no42 = arg(argc, argv, "no42", 0);
    bool phlead = arg(argc, argv, "phlead", 0);

    // the design's three outputs on their way to the card, and the clock on its way back to the design
    struct Out { long t; bool cs_n, sck, mosi; };
    std::deque<Out> way;
    Line ckback; ckback.cur = 0;
    bool o_cs = true, o_sck = false, o_mosi = true;
    static const int edge_step[6] = {0, 7, 13, 20, 27, 33};
    static const int lead_v[6] = {-1, 21, 30, -1, 20, 31};          // phlead: c2 high from step 33 to 13, c3 from 27 to 7 (2: c2, 3: c3; tens: which, units: level)
    int leds = 0; bool swapped = false;
    top->clk_25m = 0; top->sd_d0 = 1; top->sd_d1 = 1; top->sd_d2 = 1; top->sd_clk = 0;
    top->eval();
    for (k = 0; k < max && ser.results < runs; k++) {
        for (int e = 0; e < 6; e++) {
            long t = k * TCK + edge_step[e] * STEP;
            while (!way.empty() && way.front().t <= t - tin) { Out &o = way.front(); card.pins(o.t, o.cs_n, o.sck, o.mosi); way.pop_front(); }
            top->sd_d0 = card.level(t - tin);
            r->a7_0f_sdhs__DOT__u_ck__DOT__pin = ckback.at(t);
            switch (e) {
            case 0: top->clk_25m = 1; break;
            case 3: top->clk_25m = 0; break;
            default:
                if (!phlead) { (e == 1 || e == 4 ? r->a7_0f_sdhs__DOT__u_clk__DOT__u_pll__DOT__c2 : r->a7_0f_sdhs__DOT__u_clk__DOT__u_pll__DOT__c3) = e < 3; }
                else { (lead_v[e] / 10 == 2 ? r->a7_0f_sdhs__DOT__u_clk__DOT__u_pll__DOT__c2 : r->a7_0f_sdhs__DOT__u_clk__DOT__u_pll__DOT__c3) = lead_v[e] % 10; }
            }
            top->eval();
            if (e == 0) {
                bool cs_n = top->sd_d3, sck = top->sd_clk__out, mosi = top->sd_cmd;
                if (!top->sd_clk__en) bad("the card clock's pin is not driven");
                if (cs_n != o_cs || sck != o_sck || mosi != o_mosi) {
                    way.push_back({t + tout, cs_n, sck, mosi});
                    if (sck != o_sck) ckback.put(t + tout + tin, sck);
                    o_cs = cs_n; o_sck = sck; o_mosi = mosi;
                }
                leds = top->led_g | top->led_r << 1 | top->led_b << 2;
                if (ser.step(top->uart_tx)) {
                    if (!card.present) { card.present = true; card.power(); printf("BENCH: the card is put back\n"); }
                    if (swap >= 0 && ser.results == swap && !swapped) {
                        swapped = true; card.serial = 2; card.odly = odly2; card.power(); printf("BENCH: another card is put in\n");
                    }
                }
            }
        }
    }
    // let the LEDs settle on the run's result
    for (long i = 0; i < 4000; i++) {
        for (int e = 0; e < 6; e++) { if (e == 0) top->clk_25m = 1; if (e == 3) top->clk_25m = 0; top->eval(); }
        leds = top->led_g | top->led_r << 1 | top->led_b << 2;
    }
    printf("BENCH: LEDs at the end %d; %ld clocks\n", leds, k);
    printf("BENCH: commands the card saw:");
    for (auto &e : card.seen) printf(" %s%d x%ld", e.first >= 100 ? "A" : "", e.first % 100, e.second);
    printf("; command 6 as a question %ld, as an order %ld; blocks sent %ld\n", card.c6q, card.c6s, card.blocks);
    printf("BENCH: the shortest clock period: start-up %ld ps, starting mode %ld ps, high speed mode %ld ps\n",
           card.min_start > (1L << 39) ? 0 : card.min_start, card.min_ds > (1L << 39) ? 0 : card.min_ds, card.min_hs > (1L << 39) ? 0 : card.min_hs);
    if (card.min_start < 2500000) bad("the clock was faster than 400 kHz during the start-up", card.min_start);
    // Since revision 3 of the test a card that has not switched (no command 6, no function, or a refusal) is
    // read at 42.5 MHz in the mode it starts in, on purpose; a card that has the function must never be
    if (card.min_ds < 40000) {
        if (card.nocmd6 || !card.hs_has || card.refuse) printf("BENCH: the card was clocked at more than 25 MHz without the switch (it does not switch), as revision 3 means to\n");
        else bad("the clock was faster than 25 MHz in the mode the card starts in", card.min_ds);
    }
    if (card.min_ds < 20000) bad("the clock was faster than 50 MHz in the mode the card starts in", card.min_ds);
    if (card.min_hs < 20000) bad("the clock was faster than 50 MHz", card.min_hs);
    if (ser.results < runs) bad("the run did not end");
    // where the card's data is right at 42.5 MHz, from the settings (for the run script's expectations)
    {
        static const int ph[6] = {0, 2058, 3822, 5880, 7938, 9702};
        long lo = -2 * TCK + tout + tin + card.odly + card.flake_ps, hi = tout + tin + card.ohold; int a = 99, b = -99;
        for (int n = -12; n < 12; n++) { int s = n >= 0 ? n / 6 : -((5 - n) / 6); long t = (long)s * TCK + ph[n - 6 * s]; if (t >= lo && t < hi) { if (a == 99) a = n; b = n; } }
        printf("BENCH: by the settings the card's data is right at 42.5 MHz from %ld to %ld ps, points %d to %d\n", lo, hi, a, b);
    }
    printf(card.wrote ? "BENCH: THE CARD SAW SOMETHING THAT IS NOT A READING COMMAND\n" : "BENCH: the card saw nothing but reading commands\n");
    printf(problems ? "BENCH: %d problem(s)\n" : "BENCH: the card saw nothing wrong\n", problems);
    top->final();
    return problems ? 1 : 0;
}
