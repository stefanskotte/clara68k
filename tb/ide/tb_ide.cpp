// tb_ide: the RTL of the IDE board's disk (b64_ide.v, b64_sdspi.v) beside its reference model (ide_model.c).
// Original work for the clean-room 68020 project.
//
// The programs that test the model (test_model.c, lide_run.c) are built a second time with their four calls
// (ide_init, ide_reset, ide_read, ide_write) renamed to the ones here.  Each call goes to the model and to the
// RTL; what the RTL answers is compared with the model's answer and handed to the program, so the program's
// own checks judge the RTL too.  Behind the RTL is a model of an SD card in SPI mode (sdcard_model.h) on the
// same card contents as the reference model's, with its own rules.
//
// Time.  The model has none: its `busy_reads` is held at 0 here, and after every access the RTL is given the
// time it wants, by reading its status until BSY is gone; BSY must then be the only bit ($80).  The time from
// one access to the next is therefore not tested here (the whole design's simulation, tb/adapter, does that).
//
// Environment: IDE_CARD (0 a card that counts in blocks, 1 a card of the second version that counts in bytes,
// 2 a card of the first version), IDE_FAULT (the number of one fault bit, tb/ide/README.md), IDE_SEED.
//
// Session D2: the RTL's ring lets the card's side work behind the host, so before every access the bench waits
// until the card's side is at rest (`rest`): the model has no time, and writes a block when its last word has
// come.  The card's kind in time (sdcard_model.h): IDE_HS (0: it refuses the switch to high speed, -1: it has
// no CMD6), IDE_DLY ("min,max" ns of its output), IDE_MAXMHZ, IDE_NOCRC (it has no CMD59), IDE_FLIPRD and
// IDE_FLIPWR (one block in so many with a wrong bit, at the fast clock; with IDE_FLIPALL at any clock).
// What the run must show: IDE_WANT_PT (the fast clock's sampling point after every start-up; -1: no fast
// clock), IDE_WANT_FB (1: the fall-back must have happened in the run, 0: it must not), IDE_WANT_FASTWR (1:
// sectors must have been written at the fast clock, 0: none).
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <unistd.h>
#include "Vide_unit.h"
#include "sdpins.h"
extern "C" {
#include "ide_model.h"
void rt_init(ide_model *m, const uint8_t *rom, uint8_t *disk, uint64_t sectors);
void rt_reset(ide_model *m);
uint32_t rt_read(ide_model *m, uint32_t offs, int size);
void rt_write(ide_model *m, uint32_t offs, int size, uint32_t data);
}

static Vide_unit *top;
static SdCardT *sd;
static ide_model *cur;
static const uint8_t *g_rom;
static unsigned long long now, t_start;
#ifndef IDE_TCK
#define IDE_TCK 11.75
#endif
static const double TCK = IDE_TCK;      // the system clock's period, ns
static long mism, nacc, sd_err, sd_rd, sd_wr, sd_cmd, sd_13, sd_13bad, powerups, waits, wait_max;
static long sd_rdf, sd_wrf, sd_flip, sd_crcbad, sd_over, n_fb, n_fastok, pt_last = -2, dbg_last;
static int xcnt = -1; static uint32_t xaddr;
static uint32_t rs = 4711;
static uint32_t rnd() { rs = rs * 1664525u + 1013904223u; return rs >> 9; }
static int envi(const char *n, int d) { const char *s = getenv(n); return s ? atoi(s) : d; }

static void bad(const char *what, unsigned long a, unsigned long b, unsigned long c)
{
    mism++;
    if (mism <= 20) fprintf(stderr, "RTL MISMATCH: %s (%lx: the RTL %lx, the model %lx) at clock %llu\n", what, a, b, c, now);
    // an RTL that answers something else for long (fault bit 26: the ROM where the registers should be) leads the
    // test programs astray, and they are not written for that: the run ends here, failed, rather than by a crash
    if (mism >= 500) { fprintf(stderr, "RTL: %ld mismatches, the run is ended\nRTL FAIL\n", mism); _exit(1); }
}
static void tick()
{
    top->x_beat = 0;
    if (xcnt > 0 && --xcnt == 0) {
        uint8_t b0 = g_rom[(xaddr * 2) & 0x7fff], b1 = g_rom[(xaddr * 2 + 1) & 0x7fff];
        top->x_beat = 1; top->x_data = ((uint32_t)b0 << 24) | (b0 << 16) | (b1 << 8) | b1; xcnt = -1;
    }
    SD_LEVELS(top, sd, now * TCK + TCK / 2); top->clk = 0; top->eval();
    now++;
    SD_LEVELS(top, sd, now * TCK); top->clk = 1; top->eval();
    SD_PINS(top, sd, now * TCK);
    if (top->x_want && xcnt < 0) { xcnt = 2 + (int)(rnd() % 6); xaddr = top->x_addr; }
}
static void idle(int n) { while (n-- > 0) tick(); }
static uint32_t acc(uint32_t offs, int size, int we, uint32_t data)
{
    static const uint32_t mask[5] = { 0, 0xff, 0xffff, 0, 0xffffffffu };
    idle(1 + (int)(rnd() % 3));
    top->d_addr = offs; top->d_size = size == 1 ? 0 : size == 2 ? 1 : 2; top->d_we = we; top->d_wdata = data & mask[size];
    top->start = 1; tick(); top->start = 0;
    for (int n = 0; !top->ld; n++) { tick(); if (n > 100000) { fprintf(stderr, "RTL: an access is not answered\n"); _exit(1); } }
    uint32_t v = top->ld_data & mask[size];
    tick();
    return v;
}
// the RTL's own time: until BSY is gone
static void settle()
{
    long n = 0;
    for (long k = 0; !top->rest; k++) { tick(); if (k > 30000000) { fprintf(stderr, "RTL: the card's side does not come to rest\n"); _exit(1); } }
    if (cur->rom_all) return;       // (from RESET until the first write to a register the status is not there to be read: the ROM is)
    for (;;) {
        uint32_t s = acc(0x1E00, 1, 0, 0);
        if (!(s & 0x80)) break;
        if (s == 0xff) { if (cur->present) bad("the status reads $FF with a card", 0x1E00, s, 0); break; }
        if (s != 0x80) bad("BSY with other bits", 0x1E00, s, 0x80);
        idle(40); n += 40;
        if (n > 6000000) { fprintf(stderr, "RTL: BSY does not end\n"); _exit(1); }
    }
    if (n) { waits++; if (n > wait_max) wait_max = n; }
}
static void card_gone()
{
    if (!sd) return;
    for (long n = 0; top && top->sess && n < 3000000; n++) tick();       // (a stream is closed behind the last command)
    if (top && top->present) { dbg_last = top->sdc_dbg; if (top->sdc_dbg & 0x200) n_fb++; }
    sd_rdf += sd->n_rd_fast; sd_wrf += sd->n_wr_fast; sd_flip += sd->n_flip; sd_crcbad += sd->n_crcbad; sd_over += sd->n_over;
    if (sd->need13) { sd_err++; fprintf(stderr, "CHECK [SD card]: the status was never read after a write\n"); }
    sd_err += sd->errors; sd_rd += sd->n_rd; sd_wr += sd->n_wr; sd_cmd += sd->n_cmd; sd_13 += sd->n_13; sd_13bad += sd->n_13bad;
#ifdef SD4
    if (sd->stream == 2)                    // (revision 12: a read stream stays open, for reading ahead)
#else
    if (sd->stream && sd->stream != 3)
#endif
    { sd_err++; fprintf(stderr, "CHECK [SD card]: a stream was left open\n"); }
    delete sd; sd = 0;
}
static void report()
{
    card_gone();
    fprintf(stderr, "RTL: %ld accesses compared, %ld mismatches; %ld power-ups; the SD card: %ld commands, %ld sectors read, %ld written, "
            "its status read %ld times, %ld of them with an error; %ld rules broken; %ld waits for BSY, the longest %ld clocks; %llu clocks\n",
            nacc, mism, powerups, sd_cmd, sd_rd, sd_wr, sd_13, sd_13bad, sd_err, waits, wait_max, now);
    fprintf(stderr, "RTL: the card's clock: %ld of the power-ups found a point for the fast clock (the last: debug $%03lx, point %ld), %ld fell back; "
            "%ld sectors read and %ld written at the fast clock; %ld wrong bits on the lines, %ld check sums refused by the card; "
            "%ld bits faster than 25 MHz without the switch\n", n_fastok, dbg_last, pt_last, n_fb, sd_rdf, sd_wrf, sd_flip, sd_crcbad, sd_over);
    int wfb = envi("IDE_WANT_FB", -1), wfw = envi("IDE_WANT_FASTWR", -1);
    if (wfb >= 0 && (n_fb != 0) != (wfb != 0)) { mism++; fprintf(stderr, "RTL MISMATCH: the fall-back to the slow clock: %s\n", n_fb ? "it happened" : "it did not happen"); }
    if (wfw >= 0 && (sd_wrf != 0) != (wfw != 0)) { mism++; fprintf(stderr, "RTL MISMATCH: sectors written at the fast clock: %ld\n", sd_wrf); }
    if (envi("IDE_WANT_PT", -2) >= 0 && sd_rdf == 0 && wfb != 1) { mism++; fprintf(stderr, "RTL MISMATCH: no sector was read at the fast clock\n"); }
    if (mism || sd_err) { fprintf(stderr, "RTL FAIL\n"); _exit(1); }
}

// The time the start-up gives a card (the SD specification, 4.2.3 and 6.4.1.1: a card may take up to one second
// from the first ACMD41, and the host's limit has to be MORE than a second).  Once, before the first power-up of
// the tests: a card that is ready 1.2 s after its first ACMD41 must be found; a card that never is must be given
// up, and not before more than a second of ACMD41s.  (A millisecond is 1,000 clocks here: ide_unit's MS.)
static void start_limit(const uint8_t *rom)
{
    const double ms = 1000 * 11.75;
    for (int never = 0; never < 2; never++) {
        g_rom = rom; top = new Vide_unit; xcnt = -1; top->fault = 0; top->fault2 = 0;
        sd = new SdCardT; sd->present = true; sd->sectors = 1u << 21; sd->ready_after = 0; sd->ready_ns = never ? 1e30 : 1200 * ms;
        sd->io = [](uint64_t, uint8_t *, int) { return 0; };
        top->amiga_rst = 1; top->core_rst = 1; idle(20); top->amiga_rst = 0; top->core_rst = 0;
        t_start = now;
        while (top->starting) { tick(); if (now - t_start > 20000000) { fprintf(stderr, "RTL: the card's start-up does not end\n"); _exit(1); } }
        double span = (sd->t41_last - sd->t41_first) / ms;
        if ((int)top->present != !never) bad(never ? "a card that never gets ready was taken" : "a card that is ready after 1.2 s was given up", 0, top->present, !never);
        if (never && !(span > 1000 && span < 2000)) bad("ACMD41 was tried for (ms), which must be more than 1000 and less than 2000", 0, (unsigned long)span, 1000);
        if (sd->errors) bad("the card's rules were broken in the start-up", 0, sd->errors, 0);
        fprintf(stderr, "RTL: the start-up's limit: a card %s: %s after %.0f ms of ACMD41\n", never ? "that never gets ready" : "ready after 1200 ms",
                top->present ? "taken" : "given up", span);
        top->final(); delete top; top = nullptr; delete sd; sd = nullptr;
    }
}

void rt_init(ide_model *m, const uint8_t *rom, uint8_t *disk, uint64_t sectors)
{
    static bool first = true;
    if (first) { first = false; rs = (uint32_t)envi("IDE_SEED", 4711); atexit(report); start_limit(rom); }
    ide_init(m, rom, disk, sectors);
    cur = m; g_rom = rom; powerups++;
    card_gone(); if (top) { top->final(); delete top; }
    top = new Vide_unit; xcnt = -1;
    int f = envi("IDE_FAULT", 0); top->fault = (f && f < 32) ? 1u << (f - 1) : 0; top->fault2 = f >= 32 ? 1u << (f - 32) : 0;
    sd = new SdCardT; sd->rs = rnd() | 1;
    int kind = envi("IDE_CARD", 0); if (sectors > (1u << 22)) kind = 0;
    sd->present = m->present != 0; sd->ver = kind == 2 ? 1 : 2; sd->ccs = kind == 0; sd->sectors = sectors;
    sd->ready_after = (int)(rnd() % 5); sd->slow = 1 + (int)(rnd() % 6);
    { int h = envi("IDE_HS", 1); sd->hs_ok = h > 0; sd->has_c6 = h >= 0 && kind != 2; sd->crc_ok = !envi("IDE_NOCRC", 0);
      sd->max_mhz = envi("IDE_MAXMHZ", 0); sd->flip_rd = envi("IDE_FLIPRD", 0); sd->flip_wr = envi("IDE_FLIPWR", 0); sd->flip_fast = !envi("IDE_FLIPALL", 0);
      const char *d = getenv("IDE_DLY"); if (d) sscanf(d, "%lf,%lf", &sd->dly_min, &sd->dly_max); }
    sd->io = [](uint64_t lba, uint8_t *s, int w) { return cur->card(cur->card_ctx, lba, s, w); };
    top->amiga_rst = 1; top->core_rst = 1; idle(20); top->amiga_rst = 0; top->core_rst = 0;
    // while the card starts: first the ROM at a register's address (nothing was written yet); then, after a write
    // to the second channel, which shows the registers: BSY alone, the signature, a command is not taken, the ROM
    // is there
    t_start = now;
    if (top->starting) {
        uint32_t r0 = acc(0x1E00, 1, 0, 0);
        if (r0 != rom[0xF00] && !f) bad("the ROM at the status register's address after power-up", 0x1E00, r0, rom[0xF00]);
        acc(0x2C00, 1, 1, 0xE0);
        uint32_t s = acc(0x1E00, 1, 0, 0), c = acc(0x1400, 1, 0, 0), r = acc(0x0123, 1, 0, 0);
        if (s != 0x80) bad("the status while the card starts", 0x1E00, s, 0x80);
        if (c != 0x01) bad("the signature while the card starts", 0x1400, c, 1);
        if (r != rom[0x91]) bad("the ROM while the card starts", 0x123, r, rom[0x91]);
        acc(0x1E00, 1, 1, 0xEC);
    } else bad("the card's side was not starting after power-up", 0, 0, 0);
    while (top->starting) { tick(); if (now - t_start > 20000000) { fprintf(stderr, "RTL: the card's start-up does not end\n"); _exit(1); } }
    idle(20000);                                              // (the geometry: up to 16,383 clocks)
    if ((int)top->present != (m->present != 0)) bad("card found", 0, top->present, m->present);
    if (top->present) {
        int fo = (top->sdc_dbg >> 11) & 1, pt = (top->sdc_dbg >> 3) & 31, wp = envi("IDE_WANT_PT", -2);
        n_fastok += fo; pt_last = fo ? pt : -1;
        if (wp != -2 && (fo ? pt : -1) != wp) bad("the fast clock's sampling point", 0, fo ? pt : -1, wp);
        if (((top->sdc_dbg >> 10) & 1) != (sd->hs ? 1 : 0)) bad("the card has switched to high speed", 0, (top->sdc_dbg >> 10) & 1, sd->hs);
        if (((top->sdc_dbg >> 8) & 1) != (sd->crc ? 1 : 0)) bad("the card checks check sums", 0, (top->sdc_dbg >> 8) & 1, sd->crc);
    }
    uint32_t s = acc(0x1E00, 1, 0, 0), want = m->present ? 0x50 : 0xff;
    if (s != want) bad("the status after the card's start-up (the command written meanwhile was not to be taken)", 0x1E00, s, want);
    // the RESET line once: the board is then as the model is after ide_init (the ROM at every address, the signature);
    // the card is not started again by it
    top->amiga_rst = 1; idle(4); top->amiga_rst = 0; idle(4);
}
void rt_reset(ide_model *m)
{
    ide_reset(m);
    idle((int)(rnd() % 4));
    top->amiga_rst = 1; idle(2 + (int)(rnd() % 60)); top->amiga_rst = 0;
    settle();                       // (does nothing now: after RESET the ROM is at the status register's address; the
                                    //  first write to a register is followed by its own settle())
}
uint32_t rt_read(ide_model *m, uint32_t offs, int size)
{
    m->busy_reads = 0;
    uint32_t want = ide_read(m, offs, size), got = acc(offs, size, 0, 0);
    nacc++;
    if (got != want) bad(size == 1 ? "a byte read" : size == 2 ? "a word read" : "a long word read", offs, got, want);
    settle();
    return got;
}
void rt_write(ide_model *m, uint32_t offs, int size, uint32_t data)
{
    m->busy_reads = 0;
    ide_write(m, offs, size, data);
    acc(offs, size, 1, data);
    nacc++;
    settle();
}
