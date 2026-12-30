// tb_sd4: the SD card in its own mode behind the IDE board (b64_ide.v with reading ahead, b64_sdc.v; revision 12).
// Original work for the clean-room 68020 project (session S4, 29 December 2026).
//
// The bench plays the host (the task file at the data port, as tb_ide_time.cpp does) and a card with all its lines
// (sdcard4_model.h), which keeps the card's rules.  The card's contents are a pattern of the sector's number until a
// sector is written.  What is run (docs/IDE_SPEC.md sections 6, 7 and 7A):
//
//   K  kinds of card, each from power-up: block and byte addressed, of the first version, 8 GB and 64 GB, with and
//      without the switch to high speed, with other delays of their outputs, slow ones; a card that refuses four
//      lines, a card with each one of its data lines stuck; a card found in each state an Amiga's reset can leave
//      it in (at rest in its own mode, inside a read stream, inside a written block, programming); a card that an
//      earlier file left in SPI mode; a card whose first block begins under its answer.  For each: the mode that
//      must come out, the data of reads and writes, the card's end, the card's rules
//   F  wrong bits on the lines: on each single line and on any, in blocks that are read and in blocks that are
//      written, at the fast clock only and at any clock.  The host never gets a wrong byte without an error, and
//      the card never keeps one with a good status; the steps back (the fast clock given up, then one line) must
//      have been taken where they end the wrong bits
//   A  reading ahead: commands that follow each other use one stream; a write into what was read ahead, and
//      reads and writes mixed over a small region, never give old data; the card's end is not read past; an
//      error met while reading ahead is not shown until that sector is asked for; a reset and other commands
//      between two reads; an address that is like the next one in its low 16 bits only
//   W  a block counts as written only when the card has taken it and is no longer busy (looked at in every clock
//      of every part: `the card is busy at the moment a written block is acknowledged`); a card whose error shows
//      only in its status, one that refuses a block, one that stays busy for ever
//   R  the Amiga's reset in the middle of a transfer, and the whole board loaded again in the middle of one (the
//      card keeps its power and its state): what was acknowledged is on the card, every other sector is whole
//      (old or new), the card is found again and works
//   N  no card; a card pulled out at rest, in a read and in a write: the command ends, with an error
//   S  how long transfers take (clocks, and KB/s at this bench's clock), with a host that takes a long word every
//      `gap` clocks, for cards that pause as given: a table for the same card in SPI mode, with one line and with
//      four, with and without reading ahead (SD4_SPEED=1 runs it; the parts above are then left out)
//
// Environment: IDE_FAULT (one fault bit, tb/ide/README.md: the bench must then fail), SD4_ONLY (the letters of
// the parts to run), SD4_SPEED.
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <vector>
#include <array>
#include <set>
#include <unordered_map>
#include "Vide_unit.h"
#include "sdcard4_model.h"

#ifndef IDE_TCK
#define IDE_TCK 11.75
#endif
#ifndef IDE_NS
#define IDE_NS 4
#endif
static const double TCK = IDE_TCK;
static Vide_unit *top;
static SdCard4 *sd;
static uint8_t rom[32768];
static unsigned long long now, stop_at = ~0ull;
static long fails, checks;
static int xcnt = -1; static uint32_t xaddr;
static uint32_t rs = 20261229, F1, F2;
static uint32_t rnd() { rs = rs * 1664525u + 1013904223u; return rs >> 9; }
static long n_wack, n_open_rd, n_open_wr, n_ack_busy, n_rack;
static bool p_req;
// the unit of a card's pauses: 32 of this bench's clocks (376 ns at 12x), so that they are the same part of the
// board's limits at any clock (ide_unit has 1,000 clocks in the board's millisecond); in the table of part S: 376 ns
static double unit = 32 * TCK;

// ---- the card's contents
static std::unordered_map<uint64_t, std::array<uint8_t, 512>> store;
static std::set<uint64_t> bad_rd, bad_wr, late_wr, hang_wr;
static void pat(uint64_t lba, uint8_t *s) { for (int i = 0; i < 512; i++) s[i] = (uint8_t)(lba * 131 + i * 31 + (lba >> 8) * 7 + (lba >> 16) * 13 + (lba >> 24) * 29 + (i >> 5) * 3 + 0x5a); }
static void card_get(uint64_t lba, uint8_t *s) { auto it = store.find(lba); if (it == store.end()) pat(lba, s); else memcpy(s, it->second.data(), 512); }
static int card_io(uint64_t lba, uint8_t *s, int w)
{
    if (!w) { if (bad_rd.count(lba)) return 1; card_get(lba, s); return 0; }
    if (bad_wr.count(lba)) return 1;
    std::array<uint8_t, 512> a; memcpy(a.data(), s, 512); store[lba] = a;
    return late_wr.count(lba) ? 2 : hang_wr.count(lba) ? 3 : 0;
}

static void fail(const char *what, long got, long want)
{
    fails++;
    if (fails <= 40) fprintf(stderr, "SD4 FAIL: %s: %lX (%ld), expected %lX (%ld), at clock %llu\n", what, got, got, want, want, now);
}
static void eq(const char *what, long got, long want) { checks++; if (got != want) fail(what, got, want); }
static char wbuf[400];
#define EQ(got, want, ...) do { snprintf(wbuf, sizeof wbuf, __VA_ARGS__); eq(wbuf, got, want); } while (0)

static void tick()
{
    top->x_beat = 0;
    if (xcnt > 0 && --xcnt == 0) {
        uint8_t b0 = rom[(xaddr * 2) & 0x7fff], b1 = rom[(xaddr * 2 + 1) & 0x7fff];
        top->x_beat = 1; top->x_data = ((uint32_t)b0 << 24) | (b0 << 16) | (b1 << 8) | b1; xcnt = -1;
    }
    top->cmd_i = sd->cmd_in(now * TCK + TCK / 2); top->dat_i = sd->dat_in(now * TCK + TCK / 2); top->clk = 0; top->eval();
    now++;
    top->cmd_i = sd->cmd_in(now * TCK); top->dat_i = sd->dat_in(now * TCK); top->clk = 1; top->eval();
    sd->pins4(top->sd_clk, top->cmd_o, top->cmd_t, top->dat_o, top->dat_t, now * TCK);
    if (top->x_want && xcnt < 0) { xcnt = 2; xaddr = top->x_addr; }
    if (!top->x_want) xcnt = -1;
    // what the card's side tells the disk
    if (top->sd_req && !p_req) { if (top->sd_kind == 0 && top->sess == 0) n_open_rd++; if (top->sd_kind == 1 && top->sess == 0) n_open_wr++; }
    p_req = top->sd_req;
    if (top->sd_ack && !top->sd_err) {
        if (top->sd_kind == 0) n_rack++;
        if (top->sd_kind == 1) {
            n_wack++;
            if (sd->present && !sd->spi_m && (sd->busy4 || sd->n_pending || !sd->dq.empty())) { n_ack_busy++; if (n_ack_busy <= 3) fail("the card is busy at the moment a written block is acknowledged", 1, 0); }
        }
    }
}
static void idle(int n) { while (n-- > 0) tick(); }
static const uint32_t mask[5] = { 0, 0xff, 0xffff, 0, 0xffffffffu };
static uint32_t go(uint32_t offs, int size, int we, uint32_t data)
{
    top->d_addr = offs; top->d_size = size == 1 ? 0 : size == 2 ? 1 : 2; top->d_we = we; top->d_wdata = data & mask[size];
    top->start = 1; tick(); top->start = 0;
    int c = 1;
    while (!top->ld && c < 3000) { tick(); c++; }
    if (!top->ld) { fprintf(stderr, "SD4 FAIL: an access is not answered (clock %llu)\n", now); exit(1); }
    uint32_t v = top->ld_data & mask[size];
    tick();
    return v;
}
static uint32_t acc(uint32_t offs, int size, int we, uint32_t data) { uint32_t v = go(offs, size, we, data); idle(1 + (int)(rnd() % 3)); return v; }
static const char *part = "";
// until BSY is gone; false: it did not go in `lim` clocks
static bool wait_ready(long lim = 40000000)
{
    unsigned long long t0 = now;
    for (;;) {
        uint32_t s = acc(0x1E00, 1, 0, 0);
        if (!(s & 0x80) || s == 0xff) return true;
        if ((long)(now - t0) > lim) return false;
        idle(40);
    }
}
static void must_ready() { if (!wait_ready()) { fprintf(stderr, "SD4 FAIL: BSY does not end (%s; clock %llu, debug $%02X, card $%04X, stream %d)\n", part, now, top->ide_dbg, top->sdc_dbg, top->sess); exit(1); } }
static void regs(uint32_t lba, int cnt)
{
    acc(0x1C00, 1, 1, 0x40 | ((lba >> 24) & 15)); acc(0x1400, 1, 1, cnt & 255); acc(0x1600, 1, 1, lba & 255);
    acc(0x1800, 1, 1, (lba >> 8) & 255); acc(0x1A00, 1, 1, (lba >> 16) & 255);
}
static int cur_mult = 1;
static void set_mult(int m) { if (m == cur_mult) return; regs(0, m); acc(0x1E00, 1, 1, 0xC6); must_ready(); cur_mult = m; }
// A transfer.  The host polls the status and moves a block by long words, `gap` clocks between two of them.
// Returns the status at the end ($100: stopped by `stop_at`, $200: BSY did not end); *clocks: from the command
// to the last status.
static uint32_t xfer(bool w, uint32_t lba, int cnt, int mult, int gap, uint8_t *buf, long *clocks = nullptr)
{
    set_mult(mult);
    regs(lba, cnt);
    unsigned long long t0 = now;
    go(0x1E00, 1, 1, w ? (mult > 1 ? 0xC5 : 0x30) : (mult > 1 ? 0xC4 : 0x20));
    int left = cnt == 0 ? 256 : cnt; size_t pos = 0; uint32_t v;
    for (;;) {
        unsigned long long tb0 = now;
        do { v = go(0x1E00, 1, 0, 0); if (now >= stop_at) return 0x100; if (now - tb0 > 40000000) return 0x200; } while ((v & 0x80) && v != 0xff);
        if (!(v & 0x08) || v == 0xff) break;
        if (left <= 0) { fail("DRQ after the last block", v, 0x50); break; }
        int nb = left < mult ? left : mult;
        for (int i = 0; i < nb * 128; i++, pos += 4) {
            if (w) go(0x1000, 4, 1, ((uint32_t)buf[pos] << 24) | (buf[pos + 1] << 16) | (buf[pos + 2] << 8) | buf[pos + 3]);
            else { uint32_t d = go(0x1000, 4, 0, 0); buf[pos] = d >> 24; buf[pos + 1] = d >> 16; buf[pos + 2] = d >> 8; buf[pos + 3] = d; }
            for (int g = 0; g < gap; g++) tick();
            if (now >= stop_at) return 0x100;
        }
        left -= nb;
    }
    if (clocks) *clocks = (long)(now - t0);
    return v;
}
static std::vector<uint8_t> B(256 * 512), R(256 * 512);
static bool same_card(uint32_t lba, int cnt, const uint8_t *buf)
{
    uint8_t s[512];
    for (int i = 0; i < cnt; i++) { card_get((uint64_t)lba + i, s); if (memcmp(s, buf + 512 * i, 512)) return false; }
    return true;
}
static uint32_t rdx(uint32_t lba, int cnt, int mult = 1, int gap = 0) { return xfer(false, lba, cnt, mult, gap, B.data()); }
static void rd_ok(const char *what, uint32_t lba, int cnt, int mult = 1, int gap = 0)
{
    uint32_t st = rdx(lba, cnt, mult, gap);
    EQ(st, 0x50, "%s: %s: a read of %d at %u: the status", part, what, cnt, lba);
    EQ(same_card(lba, cnt, B.data()), 1, "%s: %s: a read of %d at %u: its data", part, what, cnt, lba);
}
static void fill(int cnt) { for (int i = 0; i < cnt * 512; i++) R[i] = (uint8_t)(rnd() >> 4); }
static void wr_ok(const char *what, uint32_t lba, int cnt, int mult = 1, int gap = 0)
{
    fill(cnt);
    uint32_t st = xfer(true, lba, cnt, mult, gap, R.data());
    EQ(st, 0x50, "%s: %s: a write of %d at %u: the status", part, what, cnt, lba);
    EQ(same_card(lba, cnt, R.data()), 1, "%s: %s: a write of %d at %u: what the card has", part, what, cnt, lba);
}
// the card's side at rest (a read stream may stay open)
static void rest() { for (long i = 0; !top->rest && i < 40000000; i++) tick(); idle(50); }

struct Opt {
    bool ccs = true; int ver = 2, hs = 1, w4 = 0, badline = 2, pre = 0; bool spi = false, early = false, tok110 = false;
    double maxmhz = 0, d0 = 6, d1 = 9; int flip_rd = 0, flip_wr = 0, flip_line = -1; bool flip_fast = true;
    uint64_t sectors = 15523840; int rd_first = 0, rd_each = 0, wr_busy = 0, irr = 0, irr_n = 0; bool present = true; int slow = 2;
};
static void new_card(const Opt &o)
{
    delete sd; sd = new SdCard4; sd->rs = rnd() | 1;
    sd->present = o.present; sd->ver = o.ver; sd->ccs = o.ccs; sd->sectors = o.sectors; sd->ready_after = 1 + (int)(rnd() % 3); sd->slow = o.slow;
    sd->hs_ok = o.hs > 0; sd->has_c6 = o.hs >= 0 && o.ver >= 2; sd->max_mhz = o.maxmhz; sd->dly_min = o.d0; sd->dly_max = o.d1;
    sd->flip_rd = o.flip_rd; sd->flip_wr = o.flip_wr; sd->flip_line = o.flip_line; sd->flip_fast = o.flip_fast; sd->fast_ns = IDE_NS * 0.625 * TCK;
    sd->w4kind = o.w4; sd->badline = o.badline; sd->pre = o.pre; sd->sdmode_ok = !o.spi; sd->early = o.early; sd->tok110 = o.tok110;
    sd->rd_first = o.rd_first; sd->rd_each = o.rd_each; sd->wr_busy = o.wr_busy; sd->irr = o.irr; sd->irr_n = o.irr_n; sd->unit_ns = unit;
    sd->io = card_io;
}
// the board from its bitstream (the card stays as it is)
static bool new_top()
{
    if (top) { top->final(); delete top; }
    top = new Vide_unit; top->fault = F1; top->fault2 = F2; xcnt = -1; cur_mult = 1; p_req = false; stop_at = ~0ull;
    top->amiga_rst = 1; top->core_rst = 1; top->start = 0; idle(20); top->amiga_rst = 0; top->core_rst = 0;
    for (long i = 0; top->starting; i++) { tick(); if (i > 60000000) { fprintf(stderr, "SD4 FAIL: the card's start-up does not end (%s)\n", part); exit(1); } }
    idle(20000);                                              // (the geometry)
    acc(0x2C00, 1, 1, 0xE0);
    if (top->present) must_ready();
    return top->present;
}
static bool boot(const Opt &o) { new_card(o); return new_top(); }
static int dbg_own() { return (top->sdc_dbg >> 15) & 1; }
static int dbg_w4() { return (top->sdc_dbg >> 14) & 1; }
static int dbg_dn() { return (top->sdc_dbg >> 13) & 1; }
static int dbg_fast() { return (top->sdc_dbg >> 11) & 1; }
static int dbg_fb() { return (top->sdc_dbg >> 9) & 1; }
static int dbg_pt() { return (top->sdc_dbg >> 3) & 31; }
static void rules(const char *what)
{
    if (sd->errors) { snprintf(wbuf, sizeof wbuf, "%s: %s: the card model's rules broken", part, what); fail(wbuf, sd->errors, 0); sd->errors = 0; }
    if (sd->need13) { snprintf(wbuf, sizeof wbuf, "%s: %s: the status was not read after a write", part, what); fail(wbuf, 1, 0); }
    if (sd->stream == 2) { snprintf(wbuf, sizeof wbuf, "%s: %s: a write stream was left open", part, what); fail(wbuf, 1, 0); }
}
static bool want(const char *only, char c) { return !only || strchr(only, c); }

int main(int argc, char **argv)
{
    Verilated::commandArgs(argc, argv);
    const char *fs = getenv("IDE_FAULT"); int f = fs ? atoi(fs) : 0;
    const char *only = getenv("SD4_ONLY"); bool speed = getenv("SD4_SPEED") != nullptr;
    F1 = (f && f < 32) ? 1u << (f - 1) : 0; F2 = f >= 32 ? 1u << (f - 32) : 0;
    for (int i = 0; i < 32768; i++) rom[i] = (uint8_t)((i * 73 + (i >> 7) * 11 + 5) & 0xff);
    const uint32_t N8 = 15523840, N64 = 124735488;

    // ---- K: kinds of card
    if (!speed && want(only, 'K')) {
        part = "K";
        struct Kind { const char *name; Opt o; int own, w4, fast, pt; };
        std::vector<Kind> ks;
        auto add = [&](const char *n, int own, int w4, int fast, int pt, void (*set)(Opt &)) { Kind k; k.name = n; set(k.o); k.own = own; k.w4 = w4; k.fast = fast; k.pt = pt; ks.push_back(k); };
        const int P0 = IDE_NS == 4 ? 1 : 2, P1 = IDE_NS == 4 ? 3 : 5;
        add("an SDHC card of 8 GB with high speed", 1, 1, 1, P0, [](Opt &) {});
        add("an SDXC card of 64 GB with high speed", 1, 1, 1, P0, [](Opt &o) { o.sectors = 124735488; });
        add("an SDHC card that refuses the switch to high speed", 1, 1, 1, P1, [](Opt &o) { o.hs = 0; });
        add("an SDHC card without CMD6", 1, 1, 1, P1, [](Opt &o) { o.hs = -1; });
        add("a card of 2 GB that counts in bytes", 1, 1, 1, P0, [](Opt &o) { o.ccs = false; o.sectors = 3862528; });
        add("a card of the first version", 1, 1, 1, P1, [](Opt &o) { o.ccs = false; o.ver = 1; o.sectors = 1984000; });
        add("a card that gives nonsense above 25 MHz", 1, 1, 0, -1, [](Opt &o) { o.hs = 0; o.maxmhz = 25; });
        add("a card whose row of right points is one too short", 1, 1, 0, -1, [](Opt &o) { o.d0 = 0.5; o.d1 = (IDE_NS / 4.0 + 0.25) * IDE_TCK; });
        add("a card with a short delay of its outputs (2 to 4 ns)", 1, 1, 1, -2, [](Opt &o) { o.d0 = 2; o.d1 = 4; });
        add("a card with a long delay of its outputs (11 to 14 ns)", 1, 1, 1, -2, [](Opt &o) { o.d0 = 11; o.d1 = 14; });
        add("a slow card (1 ms before a stream, 120 us between sectors, 2 ms busy, irregular)", 1, 1, 1, P0, [](Opt &o) { o.rd_first = 2700; o.rd_each = 320; o.wr_busy = 5400; o.irr = 7; o.irr_n = 2000; o.slow = 6; });
        add("a card that refuses four lines", 1, 0, 1, -2, [](Opt &o) { o.w4 = 1; });
        add("a card whose data line 0 is stuck with four lines", 1, 0, 1, -2, [](Opt &o) { o.w4 = 2; o.badline = 0; });
        add("a card whose data line 1 is stuck", 1, 0, 1, -2, [](Opt &o) { o.w4 = 2; o.badline = 1; });
        add("a card whose data line 2 is stuck", 1, 0, 1, -2, [](Opt &o) { o.w4 = 2; o.badline = 2; });
        add("a card whose data line 3 is stuck", 1, 0, 1, -2, [](Opt &o) { o.w4 = 2; o.badline = 3; });
        add("a card found at rest in its own mode (four lines, high speed)", 1, 1, 1, P0, [](Opt &o) { o.pre = 1; });
        add("a card found inside a read stream", 1, 1, 1, P0, [](Opt &o) { o.pre = 2; });
        add("a card found inside a written block", 1, 1, 1, P0, [](Opt &o) { o.pre = 3; });
        add("a card found programming", 1, 1, 1, P0, [](Opt &o) { o.pre = 4; });
        add("a card that counts in bytes, found inside a read stream", 1, 1, 1, P0, [](Opt &o) { o.pre = 2; o.ccs = false; o.sectors = 3862528; });
        add("a card that an earlier file left in SPI mode", 0, 0, 1, -2, [](Opt &o) { o.spi = true; });
        add("a card whose first block begins under its answer", 1, 1, 1, P0, [](Opt &o) { o.early = true; });
        add("a card that answers a refused block with 110", 1, 1, 1, P0, [](Opt &o) { o.tok110 = true; });
        for (const Kind &k : ks) {
            if (k.o.maxmhz > 0 && 1000.0 / (IDE_NS / 2 * TCK) <= k.o.maxmhz) continue;
            store.clear(); bad_rd.clear(); bad_wr.clear(); late_wr.clear(); hang_wr.clear();
            bool here = boot(k.o);
            EQ(here, 1, "K %s: found", k.name);
            if (!here) continue;
            int fo = dbg_fast(), pt = dbg_pt(), d0 = top->sdc_dbg;
            EQ(dbg_own(), k.own, "K %s: the card's own mode", k.name);
            EQ(dbg_w4(), k.w4, "K %s: four lines", k.name);
            EQ(fo, k.fast, "K %s: the fast clock in use after the search", k.name);
            if (k.fast && k.pt >= 0) EQ(pt, k.pt, "K %s: the sampling point", k.name);
            EQ((top->sdc_dbg >> 10) & 1, sd->hs ? 1 : 0, "K %s: the card has switched to high speed", k.name);
            part = k.name;
            uint32_t n = (uint32_t)k.o.sectors;
            rd_ok("first", 0, 1); rd_ok("two commands that follow each other", 4000, 16, 1, 3); rd_ok("... the second", 4016, 8, 4, 0);
            wr_ok("blocks of 4", 9000, 20, 4, 2); rd_ok("back", 9000, 20, 2, 0);
            wr_ok("one", 77, 1); wr_ok("at the card's end", n - 5, 5, 1, 0); rd_ok("at the card's end", n - 7, 7, 1, 0);
            rd_ok("the last sector", n - 1, 1); rd_ok("far", n / 2 + 12345, 9, 4, 1);
            { uint32_t st = rdx(n - 2, 4); EQ(st & 0x89, 0x01, "%s: a read across the card's end: the status has ERR", part); }
            rd_ok("after it", 100, 3);
            rest(); rules("at the end");
            if (k.w4 && k.own) { EQ(sd->n_one_rd > 0 || sd->n_one_wr > 0, 0, "%s: sectors moved on one line", part); EQ(sd->n_wide_rd > 0 && sd->n_wide_wr > 0, 1, "%s: sectors moved on four lines", part); }
            if (!k.w4 && k.own) EQ(sd->n_wide_rd > 0 || sd->n_wide_wr > 0, 0, "%s: sectors moved on four lines by a card that cannot", part);
            if (k.own) EQ(sd->spi_m, 0, "%s: the card is in SPI mode", part); else EQ(sd->spi_m, 1, "%s: the card is in SPI mode", part);
            if (k.fast) EQ(sd->n_rd_fast > 0, 1, "%s: sectors read at the fast clock", part);
            fprintf(stderr, "SD4: K: %s: debug $%04X after the start-up, $%04X at the end (own mode %d, four lines %d, fast clock %d, point %d); %ld sectors on four lines, %ld on one; %ld commands\n",
                    k.name, d0, top->sdc_dbg, dbg_own(), dbg_w4(), fo, fo ? pt : -1, sd->n_wide_rd + sd->n_wide_wr, sd->n_one_rd + sd->n_one_wr, sd->n_cmd);
            part = "K";
        }
    }

    // ---- F: wrong bits on the lines
    if (!speed && want(only, 'F')) {
        for (int wr = 0; wr < 2; wr++) for (int any = 0; any < 2; any++) for (int line = -1; line < 4; line++) for (int spi = 0; spi < 2; spi++) {
            if (spi && (line != -1 || any)) continue;
            static char nm[200];
            snprintf(nm, sizeof nm, "F wrong bits in blocks that are %s, %s, on %s%s", wr ? "written" : "read", any ? "at any clock" : "at the fast clock only",
                     line < 0 ? "any line" : line == 0 ? "line 0" : line == 1 ? "line 1" : line == 2 ? "line 2" : "line 3", spi ? " (a card in SPI mode)" : "");
            part = nm;
            store.clear(); bad_rd.clear(); bad_wr.clear(); late_wr.clear(); hang_wr.clear();
            Opt o; o.spi = spi; boot(o);                       // (a clean start-up; then the lines go bad)
            if (wr) sd->flip_wr = 3; else sd->flip_rd = 3;
            sd->flip_line = line; sd->flip_fast = !any;
            long ok = 0, err = 0, silent = 0;
            for (int k = 0; k < 14; k++) {
                int cnt = 6 + (int)(rnd() % 20), mult = k % 3 == 0 ? 4 : 1; uint32_t lba = 1000 + 300 * k;
                uint32_t st;
                if (wr) {
                    fill(cnt); st = xfer(true, lba, cnt, mult, (int)(rnd() % 4), R.data());
                    if (st == 0x50) { ok++; if (!same_card(lba, cnt, R.data())) silent++; } else if (st & 1) err++; else fail("a status that is neither good nor an error", st, 0x50);
                    int save = sd->flip_rd; sd->flip_rd = 0;                              // (what the card has is read back clean)
                    if (st == 0x50) { uint32_t s2 = rdx(lba, cnt); if (s2 != 0x50 || memcmp(B.data(), R.data(), cnt * 512)) silent++; }
                    sd->flip_rd = save;
                } else {
                    st = rdx(lba, cnt, mult, (int)(rnd() % 4));
                    if (st == 0x50) { ok++; if (!same_card(lba, cnt, B.data())) silent++; } else if (st & 1) err++; else fail("a status that is neither good nor an error", st, 0x50);
                }
                if (st & 0x100 || st & 0x200) { fail("the transfer did not end", st, 0x50); break; }
            }
            rest();
            EQ(silent, 0, "%s: transfers with a good status and wrong data", part);
            // where a step back ends the wrong bits, every transfer must have been good
            bool ends = !any || (line > 0 && !spi);
            if (ends) EQ(err, 0, "%s: transfers that ended with an error though a step back ends the wrong bits", part);
            else EQ(err > 0, 1, "%s: transfers that ended with an error (the wrong bits never end)", part);
            EQ(sd->n_flip > 0, 1, "%s: wrong bits there were", part);
            if (!any) { EQ(dbg_fb(), 1, "%s: the fast clock was given up", part); EQ(dbg_fast(), 0, "%s: the fast clock is still in use", part); if (!spi) EQ(dbg_w4(), 1, "%s: four lines are still in use", part); }
            if (any && !spi) { EQ(dbg_w4(), 0, "%s: four lines are still in use", part); EQ(dbg_dn(), 1, "%s: four lines were given up after the start-up", part); }
            sd->flip_rd = sd->flip_wr = 0;
            rd_ok("afterwards", 50, 4); if (!wr) { wr_ok("afterwards", 60, 4); }
            rest(); rules("at the end");
            fprintf(stderr, "SD4: %s: %ld transfers good, %ld with an error, %ld wrong without one; %ld wrong bits, %ld check sums refused by the card; debug $%04X\n", nm, ok, err, silent, sd->n_flip, sd->n_crcbad, top->sdc_dbg);
        }
    }

    // ---- A: reading ahead
    if (!speed && want(only, 'A')) {
        part = "A";
        store.clear(); bad_rd.clear(); bad_wr.clear(); late_wr.clear(); hang_wr.clear();
        Opt o; o.rd_first = 400; o.rd_each = 20; boot(o);
        long a_open = n_open_rd, a_rack = n_rack;
        // A1: commands that follow each other: one stream
        { long o0 = n_open_rd, c0 = sd->n_c18; uint32_t a = 20000;
          static const int sz[] = { 1, 2, 8, 64, 1, 1, 3, 16, 255, 1 };
          for (int i = 0; i < 10; i++) { rd_ok("A1 the next command", a, sz[i], 1, i % 2 ? 0 : 5); a += sz[i]; if (i == 4) idle(30000); }
          EQ(n_open_rd - o0, 1, "A1 ten reads that follow each other: streams opened");
          EQ(sd->n_c18 - c0, 1, "A1 ten reads that follow each other: read commands the card got");
          // ... and in blocks of four sectors (the block size is set before: setting it is a command, and ends a stream)
          set_mult(4); o0 = n_open_rd; c0 = sd->n_c18; a = 25000;
          for (int i = 0; i < 10; i++) { rd_ok("A1 the next command, blocks of 4", a, sz[i], 4, i % 2 ? 3 : 0); a += sz[i]; }
          EQ(n_open_rd - o0, 1, "A1 ten reads in blocks of 4 that follow each other: streams opened");
          EQ(sd->n_c18 - c0, 1, "A1 ten reads in blocks of 4 that follow each other: read commands the card got"); }
        // A2: a read that does not follow: a new stream; the same address again: a new stream
        { long c0 = sd->n_c18; rd_ok("A2 elsewhere", 500, 4); rd_ok("A2 the same again", 500, 4); rd_ok("A2 behind it", 504, 4); rd_ok("A2 one before", 507, 2);
          EQ(sd->n_c18 - c0, 3, "A2 four reads, one of which follows: read commands the card got"); }
        // A3: a write into what was read ahead
        for (int k = 0; k < 6; k++) {
            uint32_t a = 30000 + 100 * k;
            rd_ok("A3 a read", a, 8); if (k & 1) rest(); else idle((int)(rnd() % 3000));
            wr_ok("A3 a write into what was read ahead", a + 8 + k, 2);
            rd_ok("A3 the read that follows the first", a + 8, 8);
            wr_ok("A3 a write of what was just read", a + 8, 8, 2); rd_ok("A3 ... read again", a + 8, 8); rd_ok("A3 ... and on", a + 16, 4);
        }
        // A4: reads and writes mixed over a small region, against the card's contents
        for (int k = 0; k < 250; k++) {
            uint32_t a = 40000 + rnd() % 48; int cnt = 1 + (int)(rnd() % 9), mult = (rnd() & 3) == 0 ? 4 : 1;
            if (rnd() % 3 == 0) wr_ok("A4 mixed", a, cnt, mult, (int)(rnd() % 3)); else rd_ok("A4 mixed", a, cnt, mult, (int)(rnd() % 3));
            if (rnd() % 5 == 0) idle((int)(rnd() % 20000));
        }
        // A5: the card's end is not read past
        { uint32_t n = N8; rd_ok("A5 before the end", n - 12, 4); rest(); rd_ok("A5 up to the end", n - 8, 8); rest(); idle(100000);
          rd_ok("A5 the last again", n - 1, 1); rest(); wr_ok("A5 the last", n - 1, 1); rd_ok("A5 the last three", n - 3, 3); rest();
          // (a sector asked of the card past its end never comes: the card's side would wait for it and note a time-out)
          EQ(top->sdc_dbg & 7, 0, "A5 the debug line's error notes after reading up to the card's end"); EQ(acc(0x1E00, 1, 0, 0), 0x50, "A5 the status at rest"); }
        // A6: an error met while reading ahead shows only when that sector is asked for
        { bad_rd.insert(50007);
          rd_ok("A6 the sectors before a bad one", 50000, 4); rest(); idle(50000);
          EQ(acc(0x1E00, 1, 0, 0), 0x50, "A6 the status after the card's side met the bad sector reading ahead");
          rd_ok("A6 the next three, up to it", 50004, 3);
          uint32_t st = rdx(50007, 2); EQ(st, 0x51, "A6 the bad sector asked for: the status"); EQ(acc(0x1200, 1, 0, 0), 0x40, "A6 ... the error register");
          rd_ok("A6 behind it", 50008, 4); rd_ok("A6 before it again", 50003, 4);
          st = rdx(50005, 6); EQ(st, 0x51, "A6 a read across it: the status"); EQ(same_card(50005, 2, B.data()), 1, "A6 ... the two sectors before it");
          bad_rd.clear(); rd_ok("A6 across it when it is good again", 50005, 6); }
        // A7: the Amiga's reset, and other commands, between two reads that follow each other
        { rd_ok("A7 a read", 60000, 8); top->amiga_rst = 1; idle(30); top->amiga_rst = 0; idle(10); acc(0x2C00, 1, 1, 0xE0); must_ready(); cur_mult = 1;
          rd_ok("A7 the next after the reset", 60008, 8);
          regs(0, 0); acc(0x1E00, 1, 1, 0xEC); must_ready();
          { uint32_t s = acc(0x1E00, 1, 0, 0); EQ(s, 0x58, "A7 IDENTIFY: the status"); for (int i = 0; i < 128; i++) go(0x1000, 4, 0, 0); must_ready(); }
          rd_ok("A7 the next after IDENTIFY", 60016, 8);
          top->core_rst = 1; idle(3); top->core_rst = 0; idle(5);
          rd_ok("A7 the next after the core's reset", 60024, 8); }
        // A8: an address that is like the next one in its low 16 bits only
        { rd_ok("A8 a read", 70000, 8); rest(); rd_ok("A8 65,536 sectors behind the next", 70008 + 65536, 8); rd_ok("A8 the next of the first", 70008, 4);
          rd_ok("A8 a read", 0x0080FFF8, 8); rest(); rd_ok("A8 at the low 24 bits of the next", 0x00000000, 4); }
        rest(); rules("at the end");
        fprintf(stderr, "SD4: A: reading ahead: %ld streams opened for %ld sectors the disk took; the card gave %ld sectors in %ld read commands\n", n_open_rd - a_open, n_rack - a_rack, sd->n_rd, sd->n_c18);
    }

    // ---- W: written means taken and no longer busy
    if (!speed && want(only, 'W')) {
        part = "W";
        store.clear(); bad_rd.clear(); bad_wr.clear(); late_wr.clear(); hang_wr.clear();
        Opt o; o.wr_busy = 3000; o.irr = 3; o.irr_n = 4000; boot(o);   // (this bench has 1,000 clocks in the board's millisecond: a read's limit is 2.3 ms here)
        for (int k = 0; k < 10; k++) wr_ok("W1 a card that is busy long and irregularly", 2000 + 50 * k, 1 + (int)(rnd() % 24), k % 2 ? 4 : 1, (int)(rnd() % 5));
        rd_ok("W1 back", 2000, 24);
        // W2: an error that shows only in the card's status
        late_wr.insert(3005);
        { fill(8); uint32_t st = xfer(true, 3000, 8, 1, 0, R.data()); EQ(st & 0x81, 0x01, "W2 a write whose error shows in the card's status only: ERR"); }
        late_wr.clear(); wr_ok("W2 the next write", 3000, 8); rules("W2");
        // W3: a block the card refuses
        bad_wr.insert(3105);
        { uint8_t was[512]; card_get(3106, was);
          fill(8); uint32_t st = xfer(true, 3100, 8, 1, 0, R.data()); EQ(st & 0x81, 0x01, "W3 a write into a sector the card refuses: ERR");
          rest(); EQ(same_card(3100, 5, R.data()), 1, "W3 ... the five sectors before it are on the card"); EQ(same_card(3106, 1, was), 1, "W3 ... nothing behind it was written"); }
        bad_wr.clear(); wr_ok("W3 the next write", 3100, 8); rd_ok("W3 a read", 3100, 8); rules("W3");
        // W4: a card that stays busy for ever after a block: the command ends with an error (a second of waiting)
        hang_wr.insert(3203);
        { fill(6); uint32_t st = xfer(true, 3200, 6, 1, 0, R.data()); EQ(st & 0x81, 0x01, "W4 a write to a card that stays busy: ERR"); }
        hang_wr.clear(); rest();
        wr_ok("W4 the next write", 3300, 4); rd_ok("W4 a read", 3300, 4);
        rest(); rules("at the end");
        EQ(n_ack_busy, 0, "W written blocks acknowledged while the card was busy");
        fprintf(stderr, "SD4: W: %ld written blocks acknowledged, %ld of them while the card was busy\n", n_wack, n_ack_busy);
    }

    // ---- R: a reset, and the board loaded again, in the middle of a transfer
    if (!speed && want(only, 'R')) {
        long tried = 0, cut = 0;
        for (int k = 0; k < 44; k++) {
            int how = k % 4;            // 0 the Amiga's reset in a write, 1 in a read, 2 the board loaded again in a write, 3 in a read
            static const char *hn[4] = { "R the Amiga's reset in a write", "R the Amiga's reset in a read", "R the board loaded again in a write", "R the board loaded again in a read" };
            part = hn[how];
            store.clear(); bad_rd.clear(); bad_wr.clear(); late_wr.clear(); hang_wr.clear();
            Opt o; o.wr_busy = k % 3 ? 800 : 0; o.rd_each = k % 5 ? 0 : 100; if (k % 7 == 3) o.ccs = false, o.sectors = 3862528; if (k % 11 == 5) o.w4 = 1;
            boot(o);
            uint32_t lba = 8000; int cnt = 48, mult = k % 2 ? 4 : 1;
            wr_ok("before", lba, cnt, 4); rest();
            std::vector<uint8_t> old(R.begin(), R.begin() + cnt * 512);
            long w0 = n_wack;
            bool wr = !(how & 1);
            // the whole transfer takes about 48 * (1100 .. 5000) clocks; the cut is anywhere in it, also in the command's first clocks
            unsigned long long span = k < 8 ? 400 + 37 * k : 2000 + rnd() % (wr ? 150000 : 60000);
            stop_at = now + span;
            if (wr) fill(cnt);
            uint32_t st = xfer(wr, lba, cnt, mult, (int)(rnd() % 3), wr ? R.data() : B.data());
            stop_at = ~0ull; tried++;
            long acked = n_wack - w0;
            if (st == 0x100) {
                cut++;
                if (how < 2) { top->amiga_rst = 1; idle(2 + (int)(rnd() % 300)); top->amiga_rst = 0; idle(10); acc(0x2C00, 1, 1, 0xE0); cur_mult = 1; must_ready(); }
                else { sd->seen0 = false; bool here = new_top(); EQ(here, 1, "%s (cut %d): the card is found again", part, k); if (!here) continue; EQ(dbg_own(), 1, "%s (cut %d): the card's own mode", part, k); }
            }
            rest();
            if (wr) {
                uint8_t s[512]; long nnew = 0, nold = 0, torn = 0;
                for (int i = 0; i < cnt; i++) { card_get(lba + i, s); bool a = !memcmp(s, &R[i * 512], 512), b = !memcmp(s, &old[i * 512], 512);
                    if (a) nnew++; else if (b) nold++; else torn++;
                    if (i < acked && !a) { EQ(0, 1, "%s (cut %d): sector %d was acknowledged and is not on the card", part, k, i); break; } }
                EQ(torn, 0, "%s (cut %d): sectors that are neither old nor new", part, k);
                if (st != 0x100) EQ(nnew, cnt, "%s (cut %d): the whole transfer is on the card", part, k);
            }
            rd_ok("afterwards", lba, cnt, 2); wr_ok("afterwards", lba + 100, 9, 1); rd_ok("afterwards", lba + 100, 9, 1);
            rest(); rules("at the end");
        }
        // the board loaded again while the card's start-up runs
        part = "R the board loaded again in the start-up";
        for (int k = 0; k < 12; k++) {
            store.clear(); Opt o; new_card(o);
            if (top) { top->final(); delete top; }
            top = new Vide_unit; top->fault = F1; top->fault2 = F2; xcnt = -1; p_req = false;
            top->amiga_rst = 1; top->core_rst = 1; top->start = 0; idle(20); top->amiga_rst = 0; top->core_rst = 0;
            idle(3000 + (int)(rnd() % (k < 6 ? 400000 : 1500000)));
            sd->seen0 = false; sd->errors = 0;
            bool here = new_top(); EQ(here, 1, "%s (cut %d): the card is found", part, k);
            if (!here) continue;
            EQ(dbg_own(), 1, "%s (cut %d): the card's own mode", part, k); EQ(dbg_w4(), 1, "%s (cut %d): four lines", part, k);
            wr_ok("afterwards", 500, 6); rd_ok("afterwards", 500, 6); rest(); rules("at the end");
        }
        fprintf(stderr, "SD4: R: %ld transfers, %ld of them cut by a reset or by loading the board again; 12 start-ups cut\n", tried, cut);
        EQ(cut >= 36, 1, "R transfers that were cut (of 44)");
    }

    // ---- N: no card; a card pulled out
    if (!speed && want(only, 'N')) {
        part = "N";
        store.clear();
        { Opt o; o.present = false; bool here = boot(o); EQ(here, 0, "N no card: found"); EQ(acc(0x1E00, 1, 0, 0), 0xff, "N no card: the status"); }
        for (int k = 0; k < 9; k++) {
            Opt o; boot(o); wr_ok("N before", 100, 16, 4); rest();
            int how = k % 3;            // 0 at rest (a read stream open), 1 in a read, 2 in a write
            uint32_t st = 0x50;
            if (how == 0) { rd_ok("N a read", 100, 8); idle((int)(rnd() % 5000)); sd->present = false; idle(2000); st = rdx(108, 8); }
            else { stop_at = now + 3000 + rnd() % 40000; fill(40); st = xfer(how == 2, 300, 40, 1, 1, how == 2 ? R.data() : B.data());
                   if (st == 0x100) { stop_at = ~0ull; sd->present = false;
                       // the host goes on as it was: it polls, and gives or takes what DRQ asks for
                       unsigned long long t0 = now; uint32_t v;
                       for (;;) { v = go(0x1E00, 1, 0, 0); if (v == 0xff || (!(v & 0x80) && !(v & 0x08))) break;
                                  if (!(v & 0x80) && (v & 0x08)) go(0x1000, 4, how == 2, 0x12345678);
                                  if (now - t0 > 30000000) { fail("N a card pulled out in a transfer: the command does not end", v, 0x51); break; } }
                       st = v; } }
            EQ(st == 0x50, 0, "N a card pulled out (%s): the command after it ends with a good status", how == 0 ? "at rest" : how == 1 ? "in a read" : "in a write");
            EQ((st & 1) || st == 0xff, 1, "N a card pulled out (%s): an error or no drive", how == 0 ? "at rest" : how == 1 ? "in a read" : "in a write");
            { regs(5, 1); go(0x1E00, 1, 1, 0x20); bool r = wait_ready(30000000); EQ(r, 1, "N the next command ends"); uint32_t s2 = acc(0x1E00, 1, 0, 0); EQ(s2 == 0x58 || s2 == 0x50, 0, "N the next command gives data"); }
        }
        fprintf(stderr, "SD4: N: no card, and a card pulled out nine times\n");
    }

    // ---- S: how long transfers take
    if (speed) {
        part = "S"; unit = 376;
        struct Pz { const char *name; int first, each, busy; };
        static const Pz pz[] = { { "no pauses", 0, 0, 0 }, { "40 us between sectors, 0.3 ms before a stream, 0.3 ms busy", 800, 106, 800 },
                                 { "120 us between sectors, 1 ms before a stream, 1 ms busy", 2660, 319, 2660 }, { "250 us between sectors, 2 ms before a stream, 2 ms busy", 5320, 665, 5320 } };
        static const int gaps[] = { 0, 12, 30 };
        printf("# clocks of %.4f ns; a transfer of 128 sectors in two commands of 64 that follow each other; KB/s = 65536 / time\n", TCK);
        printf("# %s\n", getenv("SD4_LABEL") ? getenv("SD4_LABEL") : "the card's own mode, four lines, reading ahead");
        // SD4_PZ=first,each,busy (in units of 376 ns): one more row with these pauses
        std::vector<Pz> rows(pz, pz + 4);
        static char pzn[80];
        if (const char *e = getenv("SD4_PZ")) { Pz x = { pzn, 0, 0, 0 }; if (sscanf(e, "%d,%d,%d", &x.first, &x.each, &x.busy) == 3) { snprintf(pzn, sizeof pzn, "%.0f us between sectors, %.2f ms before a stream, %.2f ms busy", x.each * 0.376, x.first * 376e-6, x.busy * 376e-6); rows.assign(1, x); } }
        // In SPI mode the card model counts its pauses in bytes that the board clocks (sdcard_model.h), and a byte
        // of waiting takes the board more clocks than a byte of data.  So that a row is the same time in both
        // modes, the time of such a byte is measured first (kr: before a block, kw: while busy) and the row's
        // pauses are turned into bytes with it.
        double kr = 0, kw = 0;
        {
            long a[2], b[2];
            for (int k = 0; k < 2; k++) {
                store.clear(); Opt o; o.rd_each = k * 200; o.wr_busy = k * 200; boot(o);
                fill(64); xfer(true, 1000, 64, 4, 0, R.data(), &b[k]); rest(); xfer(false, 1000, 64, 4, 0, B.data(), &a[k]); rest();
            }
            if (!(top->sdc_dbg >> 15)) { kr = (a[1] - a[0]) * TCK / (63 * 200.0); kw = (b[1] - b[0]) * TCK / (64 * 200.0);
                printf("# SPI mode: a byte of waiting takes the board %.0f ns before a block and %.0f ns while the card is busy; the rows' pauses are counted in such bytes\n", kr, kw); }
        }
        for (const Pz &p : rows) for (int g : gaps) {
            store.clear(); Opt o; o.rd_first = p.first; o.rd_each = p.each; o.wr_busy = p.busy;
            if (kr > 0) { o.rd_first = (int)(p.first * 376.0 / kr + 0.5); o.rd_each = (int)(p.each * 376.0 / kr + 0.5); o.wr_busy = (int)(p.busy * 376.0 / kw + 0.5); }
            boot(o);
            long c1 = 0, c2 = 0, c3 = 0, c4 = 0;
            fill(128);
            uint32_t s3 = xfer(true, 1000, 64, 4, g, R.data(), &c3), s4 = xfer(true, 1064, 64, 4, g, R.data() + 64 * 512, &c4);
            rest();
            uint32_t s1 = xfer(false, 1000, 64, 4, g, B.data(), &c1), s2 = xfer(false, 1064, 64, 4, g, B.data() + 64 * 512, &c2);
            // a figure counts only when all four commands ended well, at the speed the row is for (no time limit of
            // the bench's short millisecond ran out, the fast clock was not given up)
            if (getenv("SD4_DBG")) fprintf(stderr, "S %s gap %d: status %X %X %X %X, clocks %ld %ld %ld %ld, debug $%04X\n", p.name, g, s3, s4, s1, s2, c3, c4, c1, c2, top->sdc_dbg);
            EQ(s1 | s2 | s3 | s4, 0x50, "S %s, gap %d: the four commands end without an error", p.name, g);
            EQ(top->sdc_dbg & 0x0207, 0, "S %s, gap %d: no error noted and the fast clock not given up", p.name, g);
            eq("S the data", memcmp(B.data(), R.data(), 128 * 512), 0);
            double tr = (c1 + c2) * TCK * 1e-9, tw = (c3 + c4) * TCK * 1e-9;
            printf("%-62s gap %2d: read %6.0f KB/s, written %6.0f KB/s  (debug $%04X)\n", p.name, g, 64.0 / tr, 64.0 / tw, top->sdc_dbg);
            rest(); rules("S");
        }
    }

    if (top) { top->final(); delete top; }
    fprintf(stderr, "SD4: %ld checks, %ld failed\n", checks, fails);
    fprintf(stderr, fails ? "SD4 FAIL\n" : "SD4 PASS\n");
    return fails ? 1 : 0;
}
