/* a7_0d_sd.c: the program of bench test 0d (docs/PLAN.md, "A7, step by step"; rtl/a7/a7_0d_sd.v).
   An SD card in the module's socket is started in SPI mode as docs/IDE_SPEC.md section 7 describes, its
   kind and size are read, sectors are read and timed, and every step is said on the serial port.  The
   whole test runs again every few seconds, so a card can be changed while it runs.

   IT ONLY READS.  The commands it sends are 0, 8, 9, 10, 12, 13, 16, 17, 18, 55, 58, 59 and, after 55, 41.
   None of them changes what is stored on a card, and the SPI master's guard (rtl/a7/a7_spi.v) lets no
   other command through, whatever this program does.

   Written from scratch for this project (clean-room rule in CLAUDE.md), from general knowledge of the SD
   card's SPI mode (the SD Association's simplified specification could not be fetched in this session;
   what a real card answers is what this test is for).

   CFG (the bench): bit 0: short waits; bits 15-8: single reads, if not 0; bits 31-16: sectors of the long
   read, if not 0. */
#include "a7b.h"

#define SLOW_H 128                       /* start-up: the clock divided by 256 */

#define FAST (CFG & 1)
static u8 buf[512];
static u32 size, ccs, ver2;
static int fast_h, fast_s;
static int unclean;                      /* the run before ended in the middle: the card may still be sending */

static u8 crc7(const u8 *p, int n) {
    u8 c = 0;
    while (n--) {
        u8 d = *p++;
        int k;
        for (k = 0; k < 8; k++) { c <<= 1; if ((d ^ c) & 0x80) c ^= 0x09; d <<= 1; }
    }
    return (u8)((c << 1) | 1);
}

/* a command, chip select low already; the answer's first byte ($FF: none came) */
static u8 sd_cmd(u8 idx, u32 arg) {
    u8 f[5], r = 0xFF;
    int i;
    f[0] = 0x40 | idx; f[1] = (u8)(arg >> 24); f[2] = (u8)(arg >> 16); f[3] = (u8)(arg >> 8); f[4] = (u8)arg;
    spi(0xFF);
    for (i = 0; i < 5; i++) spi(f[i]);
    spi(crc7(f, 5));
    if (idx == 12) spi(0xFF);                    /* the byte behind "stop" is not an answer */
    for (i = 0; i < 10; i++) { r = spi(0xFF); if (!(r & 0x80)) break; }
    return r;
}
static void sd_off(void) { spi_cs(0); spi(0xFF); }
/* a whole command with an answer of 1 + n bytes */
static u8 sd_one(u8 idx, u32 arg, u8 *more, int n) {
    u8 r;
    spi_cs(1);
    r = sd_cmd(idx, arg);
    while (n--) *more++ = spi(0xFF);
    sd_off();
    return r;
}
/* wait for a byte that is not $FF: the byte, or -1 after ms milliseconds; *us: how long it took */
static int sd_token(u32 ms, u32 *us) {
    u32 t0 = now(), lim = ms * (CLK_HZ / 1000);
    for (;;) {
        u8 b = spi(0xFF);
        if (b != 0xFF) { if (us) *us = us_since(t0); return b; }
        if (CLOCKS - t0 > lim) return -1;
    }
}
/* a block of data behind a read command: 0 right, -1 no token, -2 an error token, -3 the CRC is wrong.
   p = 0: the bytes are not kept (the hardware clocks them by itself) */
static int sd_data(u8 *p, u32 n, u32 *us) {
    int t = sd_token(FAST ? 3 : 300, us);
    u32 i;
    if (t < 0) return -1;
    if (t != 0xFE) return -2;
    SPI_CRC = 0;
    if (p) { for (i = 0; i < n; i++) p[i] = spi(0xFF); spi(0xFF); spi(0xFF); }
    else spi_skip(n + 2);
    return SPI_CRC == 0 ? 0 : -3;
}
static const char *why(int e) {
    return e == 0 ? "right" : e == -1 ? "NO DATA CAME" : e == -2 ? "AN ERROR TOKEN CAME" : e == -3 ? "CRC WRONG" : "THE CARD REFUSED";
}
static u32 addr(u32 sector) { return ccs ? sector : sector << 9; }
/* one sector by command 17: 0, or sd_data's error, or -4 if the command was refused (*r1) */
static int sd_read(u32 sector, u8 *p, u32 *us, u8 *r1) {
    int e;
    u8 r;
    spi_cs(1);
    r = sd_cmd(17, addr(sector));
    if (r1) *r1 = r;
    e = r == 0 ? sd_data(p, 512, us) : -4;
    sd_off();
    return e;
}
static void fail(const char *s) { put("RESULT: FAILED: "); put(s); put("\n"); }
static void mhz(int h) {
    u32 khz = CLK_HZ / 1000 / (2 * h);
    dec(khz / 1000); putch('.'); hexn((khz % 1000) / 100, 1); hexn((khz % 100) / 10, 1); put(" MHz");
}
static u32 le32(const u8 *p) { return p[0] | ((u32)p[1] << 8) | ((u32)p[2] << 16) | ((u32)p[3] << 24); }

/* 0: no card; 1: all right; 2: failed */
static int run(void) {
    u8 r, x[4], st[2];
    u32 i, n, t0, us, worst, sum, errs, t, nsec, nsingle, kbs;
    int e, h, s, tries;
    static const u8 hs[3] = {2, 4, 8};

    /* ---- start-up, at the clock divided by 256 */
    spi_set(0, 1, SLOW_H, 0);
    wait_ms(CFG & 1 ? 1 : 20);
    if (unclean) {                               /* stop a read that may still be going on, and let it run out */
        spi_cs(1); sd_cmd(12, 0); spi_skip(700); sd_off();
        put("   (the run before did not end cleanly: the card was told to stop first)\n");
    }
    unclean = 0;
    spi_skip(12);                                /* 96 clocks, chip select high */
    for (tries = 1; tries <= 10; tries++) {
        r = sd_one(0, 0, 0, 0);
        if (r == 0x01) break;
        if (r == 0xFF && tries == 3) break;
    }
    put(" 1 command 0: answer "); hex2(r); put(" at try "); dec(tries > 10 ? 10 : tries); put("\n");
    if (r == 0xFF) { put("RESULT: no card (nothing answers)\n"); return 0; }
    if (r != 0x01) { fail("command 0 is not answered with 01"); return 2; }

    r = sd_one(8, 0x1AA, x, 4);
    put(" 2 command 8: answer "); hex2(r);
    ver2 = !(r & 0x04);
    if (ver2) { putch(' '); bytes(x, 4); }
    put(ver2 ? "   a card of version 2 or later\n" : "   not known to the card: a card of version 1\n");
    if (ver2 && (r != 0x01 || x[2] != 0x01 || x[3] != 0xAA)) { fail("command 8's answer is not 01 00 00 01 AA"); return 2; }

    t0 = now(); n = 0;
    for (;;) {
        r = sd_one(55, 0, 0, 0);
        if (r & 0xFE) break;
        r = sd_one(41, ver2 ? 0x40000000UL : 0, 0, 0);
        n++;
        if (r != 0x01) break;
        if (us_since(t0) > (FAST ? 50000UL : 2000000UL)) break;
    }
    us = us_since(t0);
    put(" 3 command 55 and 41: "); dec(n); put(" times, "); dec(us / 1000); put(" ms, last answer "); hex2(r);
    put(us > 1000000UL ? "   (LONGER THAN 1 s)\n" : "\n");
    if (r != 0x00) { fail(r == 0x01 ? "the card does not leave its start-up state" : "command 41 is refused (not an SD card?)"); return 2; }

    r = sd_one(58, 0, x, 4);
    ccs = (x[0] >> 6) & 1;
    put(" 4 command 58: answer "); hex2(r); putch(' '); bytes(x, 4);
    put(ccs ? "   the card counts in sectors\n" : "   the card counts in bytes\n");
    if (r != 0x00) { fail("command 58 is refused"); return 2; }
    r = sd_one(59, 1, 0, 0);
    put(" 5 command 59 (check sums on): answer "); hex2(r); put("\n");
    if (!ccs) { r = sd_one(16, 512, 0, 0); put("   command 16 (sectors of 512 bytes): answer "); hex2(r); put("\n"); }

    spi_cs(1);
    r = sd_cmd(9, 0);
    e = r == 0 ? sd_data(buf, 16, 0) : -4;
    sd_off();
    put(" 6 command 9, the card's register of sizes: "); bytes(buf, 16); put("   "); put(why(e)); put("\n");
    if (e) { fail("the register of sizes cannot be read"); return 2; }
    if ((buf[0] >> 6) == 0) {
        u32 c = ((u32)(buf[6] & 3) << 10) | ((u32)buf[7] << 2) | (buf[8] >> 6);
        u32 m = ((buf[9] & 3) << 1) | (buf[10] >> 7), bl = buf[5] & 15;
        size = ((c + 1) << (m + 2)) << (bl - 9);
    } else if ((buf[0] >> 6) == 1) {
        size = ((((u32)(buf[7] & 0x3F) << 16) | ((u32)buf[8] << 8) | buf[9]) + 1) << 10;
    } else { fail("a layout of the size register that this test does not know (a card above 2 TB?)"); return 2; }
    spi_cs(1);
    r = sd_cmd(10, 0);
    e = r == 0 ? sd_data(buf, 16, 0) : -4;
    sd_off();
    put(" 7 command 10, the maker's register: maker "); hex2(buf[0]); put(", name \"");
    for (i = 1; i < 8; i++) putch(buf[i] >= 0x20 && buf[i] < 0x7F ? (char)buf[i] : '.');
    put("\", revision "); hex2(buf[8]); put(", made "); dec(2000 + (((buf[13] & 15) << 4) | (buf[14] >> 4))); putch('-');
    dec(buf[14] & 15); put("   "); put(why(e)); put("\n");
    put(" 8 the card: ");
    put(!ver2 ? "SD, version 1 (2 GB or less)" : !ccs ? "SD, standard capacity (2 GB or less)" :
        size > 67108864UL ? "SDXC (above 32 GB)" : "SDHC (4 to 32 GB)");
    put(", "); dec(size); put(" sectors, "); dec(size / 2048); put(" MB\n");

    /* ---- the fast clock: which sample points read sector 0 rightly */
    unclean = 1;
    fast_h = 0; fast_s = 0;
    for (h = 0; h < 3; h++) {
        int ok[6], best = 0, len = 0, at = 0;
        put(h == 0 ? " 9 " : "   "); put("clock / "); dec(2 * hs[h]); put(" ("); mhz(hs[h]); put("), sample point 0 to 5: ");
        for (s = 0; s < 6; s++) {
            spi_set(0, 1, hs[h], s);
            e = sd_read(0, 0, 0, 0);
            ok[s] = e == 0;
            put(ok[s] ? " ok" : " --");
            if (!ok[s]) { spi_cs(1); spi_skip(600); sd_off(); }          /* let the card finish what it sends */
        }
        for (s = 0; s <= 6; s++) {
            if (s < 6 && ok[s]) { if (!len) at = s; len++; }
            else { if (len > best) { best = len; fast_s = at + (len - 1) / 2; } len = 0; }
        }
        spi_set(0, 1, SLOW_H, 0);
        r = sd_one(13, 0, st, 1);
        put("   then status "); hex2(r); putch(' '); hex2(st[0]); put("\n");
        if (best) { fast_h = hs[h]; break; }
    }
    if (!fast_h) { fail("no sample point reads sector 0 at 21.25, 10.62 or 5.31 MHz"); return 2; }
    put("   used from here on: clock / "); dec(2 * fast_h); put(", sample point "); dec(fast_s); put("\n");
    spi_set(0, 1, fast_h, fast_s);

#ifdef TRY_WRITE                                 /* the bench's must-fail run: the guard has to refuse all of this */
    spi_cs(1);
    sd_cmd(24, addr(0));
    spi(0xFF); spi(0xFE);
    for (i = 0; i < 514; i++) spi(0x5A);
    sd_cmd(32, addr(0)); sd_cmd(33, addr(8)); sd_cmd(38, 0);
    sd_off();
#endif
    /* ---- sector 0 and a few others */
    e = sd_read(0, buf, &us, &r);
    put("10 sector 0: "); bytes(buf, 16); put(" ... "); bytes(buf + 510, 2); put("   "); put(why(e)); put(", data after ");
    dec(us); put(" us\n");
    if (e) { fail("sector 0 cannot be read"); return 2; }
    if (buf[510] == 0x55 && buf[511] == 0xAA)
        for (i = 0; i < 4; i++) {
            const u8 *p = buf + 446 + 16 * i;
            if (!p[4]) continue;
            put("   partition "); dec(i + 1); put(": type "); hex2(p[4]); put(", first sector "); dec(le32(p + 8));
            put(", "); dec(le32(p + 12)); put(" sectors\n");
        }
    for (i = 0; i < 3; i++) {
        u32 sec = i == 0 ? 1 : i == 1 ? size / 2 : size - 1;
        e = sd_read(sec, buf, &us, &r);
        put(i == 0 ? "11 " : "   "); put("sector "); dec(sec); put(": "); bytes(buf, 8); put(" ...   "); put(why(e));
        put(", data after "); dec(us); put(" us\n");
        if (e) { fail("a sector inside the card cannot be read"); return 2; }
    }
    e = sd_read(size, 0, 0, &r);
    put("12 the sector behind the last ("); dec(size); put("): answer "); hex2(r);
    put(e ? "   refused, as it must be\n" : "   IT WAS READ: the size above is too small\n");
    if (e == -1 || e == -3) { spi_cs(1); spi_skip(600); sd_off(); }
    if (!e) { fail("the size is not the card's"); return 2; }
    /* "out of range" stays in the card's status until the status is read (the specification, 4.10.1): it is
       read here, so that the status at the end speaks of what comes after this */
    r = sd_one(13, 0, st, 1);
    put("   status after it: "); hex2(r); putch(' '); hex2(st[0]); put("   (the refusal may show here; reading it clears it)\n");

    /* ---- times: single reads spread over the card, then one long read */
    nsingle = (CFG >> 8) & 0xFF ? (CFG >> 8) & 0xFF : 64;
    worst = 0; sum = 0; errs = 0;
    for (i = 0; i < nsingle; i++) {
        t0 = now();
        e = sd_read((size / nsingle) * i + i, 0, 0, 0);
        t = us_since(t0);
        if (e) { errs++; spi_cs(1); spi_skip(600); sd_off(); }
        sum += t; if (t > worst) worst = t;
    }
    put("13 "); dec(nsingle); put(" single sectors spread over the card: "); dec(sum / nsingle); put(" us each, the slowest ");
    dec(worst); put(" us, "); dec(errs); put(" wrong\n");
    if (errs) { fail("single reads went wrong"); return 2; }

    nsec = CFG >> 16 ? CFG >> 16 : 2048;
    if (nsec > size) nsec = size;
    worst = 0; errs = 0;
    t0 = now();
    spi_cs(1);
    r = sd_cmd(18, addr(0));
    for (i = 0; r == 0 && i < nsec; i++) {
        e = sd_data(0, 512, &us);
        if (e == -1 || e == -2) { errs += 0x10000UL; break; }
        if (e) errs++;
        if (us > worst) worst = us;
    }
    t = us_since(t0);
    x[0] = sd_cmd(12, 0);
    for (n = 0; n < 100000UL && spi(0xFF) != 0xFF; n++) ;        /* the card sends 00 while it is busy */
    sd_off();
    kbs = t ? nsec * 500000UL / t : 0;
    put("14 "); dec(nsec); put(" sectors in one read at "); mhz(fast_h); put(": answer "); hex2(r); put(", "); dec(t / 1000);
    put(" ms, "); dec(kbs); put(" KB/s, the longest wait for a sector "); dec(worst);
    put(" us, check sums wrong: "); dec(errs & 0xFFFF); put(errs >> 16 ? ", STOPPED EARLY" : ""); put("; stop: answer ");
    hex2(x[0]); put("\n");
    if (r || errs) { fail("the long read went wrong"); return 2; }
    spi_set(0, 1, SLOW_H, 0);
    r = sd_one(13, 0, st, 1);
    put("15 status at the end: "); hex2(r); putch(' '); hex2(st[0]); put("\n");
    if (r || st[0]) { fail("the card reports an error at the end"); return 2; }
    unclean = 0;
    put("RESULT: CARD READ.  "); put(!ccs ? "SD" : size > 67108864UL ? "SDXC" : "SDHC"); put(", "); dec(size);
    put(" sectors ("); dec(size / 2048); put(" MB), "); dec(kbs); put(" KB/s at "); mhz(fast_h);
    put(", sample point "); dec(fast_s); put("\n");
    return 1;
}

int main(void) {
    u32 n = 0;
    int k, res, fast = CFG & 1;
    put("\n\na7_0d_sd: bench test 0d, an SD card in SPI mode, read only\n");
    for (;;) {
        put("\na7_0d_sd  run "); dec(++n); put("\n");
        LEDS = BLUE;
        res = run();
        if (spi_blocked()) { put("THE GUARD HAS REFUSED A COMMAND: a fault of this test, please report it\n"); res = 2; }
        spi_set(0, 1, SLOW_H, 0);
        for (k = 0; k < 6; k++) { LEDS = res == 1 ? GREEN : res == 2 ? RED : (k & 1 ? BLUE : 0); wait_ms(fast ? 1 : 500); }
    }
}
