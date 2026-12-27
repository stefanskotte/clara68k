/* a7_0f_sdhs.c: the program of bench test 0f (docs/SDHS_TEST.md; rtl/a7/a7_0f_sdhs.v): can the SD card in
   the module's socket be read at half the system clock (42.5 MHz), at which sampling points, with how much
   room.  The card is started in SPI mode, its first 16 MB are read at a quarter of the system clock as the
   reference, the card is asked for its high speed function and switched (command 6), and the same sectors
   are read at 42.5 MHz at every sampling point.  Every step is said on the serial port; the whole test
   runs again and again, so a card can be changed while it runs.

   IT ONLY READS.  The commands it sends are 0, 6, 8, 9, 10, 12, 13, 16, 17, 18, 55, 58, 59 and, after 55,
   41 and 51.  None of them changes what is stored on a card, and the SPI master's guard
   (rtl/a7/a7_sdhs_spi.v) lets no other command through, whatever this program does.

   Written from scratch for this project (clean-room rule in CLAUDE.md).  The switch command, its status
   block and the registers' fields are from the SD Association's Physical Layer Simplified Specification
   9.10 (4.3.10, 4.3.11, 5.3, 5.6, 7.2.13, 7.2.14), in this project's own words.

   CFG (the bench): bit 0: short waits; bits 7-4: sectors in a block of the second check sum, as a power of
   two (0: 256); bits 15-8: sectors of the first look at each point (0: 32); bits 31-16: sectors of the test
   area (0: 32,768).

   For the bench's must-fail runs: -DTRY=1 to 4 (a program that tries what the guard must refuse) and
   -DMUT_NOLONG (the points are judged by the first look alone). */
#include "a7b.h"

#define SPI_H32 REG(0x34)
#define SPI_TRANS REG(0x38)
#define SPI_WHY REG(0x3C)
#define HASH 0x80000000UL
#define SLOW_H 128                       /* start-up: the clock divided by 256 */
#define SAFE_H 8                         /* between the trials: the clock divided by 16, point 0 */
#define FAST (CFG & 1)
#define NPT 24                           /* sampling points of two bits at 42.5 MHz */
#define MAXCH 128

static u8 buf[64];
static u32 size, ccs, ver2;
static u32 href[MAXCH];                  /* the reference's second check sums */
static u32 tot_err[NPT], tot_blk[NPT];   /* since this card was put in */
static u32 tot_runs, card_id;
static int unclean, gone;

static u8 crc7(const u8 *p, int n) {
    u8 c = 0;
    while (n--) {
        u8 d = *p++;
        int k;
        for (k = 0; k < 8; k++) { c <<= 1; if ((d ^ c) & 0x80) c ^= 0x09; d <<= 1; }
    }
    return (u8)((c << 1) | 1);
}
/* the clock and the sampling point.  h: system clocks in half a period of the card's clock; n: the point,
   six to a system clock, counted from the edge that raises the card's clock; below 0: before that edge */
static void spi_cfg(int h, int n, int src) {
    u32 slip = 0;
    if (n < 0) { slip = 1; n += 12 * h; }
    while (SPI_STAT & 1) ;
    spi_ctl = ((u32)(n % 6) << 20) | ((u32)(n / 6) << 16) | ((u32)(h - 1) << 8) | (slip << 5) | ((u32)src << 4) | (spi_ctl & 1);
    SPI_CTRL = spi_ctl;
}
/* a point's time in hundredths of a nanosecond */
static long t_of(int n) {
    static const short ph[6] = {0, 206, 382, 588, 794, 971};
    int s = n >= 0 ? n / 6 : -((5 - n) / 6);
    return (long)s * 117647L / 100 + ph[n - 6 * s];
}
static void ns(long t) {
    if (t < 0) { putch('-'); t = -t; }
    t = (t + 5) / 10;
    dec((u32)t / 10); putch('.'); putch((char)('0' + t % 10));
}
static void sdec(int v) { if (v < 0) { putch('-'); v = -v; } dec((u32)v); }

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
static u8 sd_one(u8 idx, u32 arg, u8 *more, int n) {
    u8 r;
    spi_cs(1);
    r = sd_cmd(idx, arg);
    while (n--) *more++ = spi(0xFF);
    sd_off();
    return r;
}
/* a block of data behind a command: 0 right, -1 no token, -2 another token, -3 the CRC is wrong.
   p = 0: the bytes are not kept; hash: they go into the second check sum */
static int sd_data(u8 *p, u32 n, u32 hash) {
    u32 t0 = now(), lim = (FAST ? 3 : 300) * (CLK_HZ / 1000), i;
    u8 b;
    for (;;) {
        b = spi(0xFF);
        if (b != 0xFF) break;
        if (CLOCKS - t0 > lim) return -1;
    }
    if (b != 0xFE) return -2;
    SPI_CRC = 0;
    if (p) { for (i = 0; i < n; i++) p[i] = spi(0xFF); spi(0xFF); spi(0xFF); }
    else { spi_skip(n | hash); spi_skip(2); }
    return SPI_CRC == 0 ? 0 : -3;
}
static const char *why(int e) {
    return e == 0 ? "right" : e == -1 ? "NO DATA CAME" : e == -2 ? "AN ERROR TOKEN CAME" : e == -3 ? "CRC WRONG" : "REFUSED";
}
static u32 addr(u32 sector) { return ccs ? sector : sector << 9; }
/* a register of the card (16 or 64 bytes) by command idx */
static int sd_reg(u8 idx, u32 arg, u8 *p, int n, u8 *r1) {
    int e;
    spi_cs(1);
    *r1 = sd_cmd(idx, arg);
    e = *r1 == 0 ? sd_data(p, n, 0) : -4;
    sd_off();
    return e;
}
/* back to the safe clock; let the card finish whatever it sends; its status.  -1: it does not answer */
static int settle(int flush) {
    u8 r, s;
    u32 n;
    spi_cfg(SAFE_H, 0, 0);
    spi_cs(1);
    if (flush) spi_skip(flush);
    for (n = 0; n < 20000 && spi(0xFF) != 0xFF; n++) ;
    r = sd_cmd(13, 0); s = spi(0xFF);
    sd_off();
    if (r & 0x80) { gone = 1; return -1; }
    return (r << 8) | s;
}
/* one sector by command 17 at the present clock and point: 0 right */
static int one(u32 sector) {
    int e;
    u8 r;
    spi_cs(1);
    r = sd_cmd(17, addr(sector));
    e = r == 0 ? sd_data(0, 512, 0) : -4;
    sd_off();
    return e;
}
/* nsec sectors from sector 0 in reads of ch sectors (command 18) at clock h, point n.
   mode 0: the first look (CRC-16 only); 1: the reference (the second check sums are kept);
   2: compared with the reference.  e[0]: sectors with a wrong CRC, e[1]: sectors that did not come,
   e[2]: blocks whose second check sum is not the reference's.  The return value: all of them */
static u32 n_trans, t_clk;
static u32 area(int h, int n, u32 nsec, u32 ch, int mode, u32 *e) {
    u32 s, i, c = 0, t0;
    e[0] = e[1] = e[2] = 0; n_trans = 0; t_clk = 0;
    for (s = 0; s < nsec && !gone; s += ch, c++) {
        u32 cnt = nsec - s < ch ? nsec - s : ch, lost = 0;
        int k = 0;
        u8 r;
        spi_cfg(h, n, 0);
        t0 = now();
        spi_cs(1);
        r = sd_cmd(18, addr(s));
        SPI_H32 = 0;
        if (r != 0) lost = cnt;
        for (i = 0; !lost && i < cnt; i++) {
            k = sd_data(0, 512, mode ? HASH : 0);
            if (k == -3) e[0]++;
            else if (k) lost = cnt - i;
        }
        t_clk += now() - t0;
        if (mode == 1 && c < MAXCH) href[c] = SPI_H32;
        if (mode == 2 && !lost && c < MAXCH && href[c] != SPI_H32) e[2]++;
        n_trans += SPI_TRANS;
        e[1] += lost;
        sd_cmd(12, 0);
        spi_skip(4);
        spi_cs(0);
        settle(lost ? 600 : 0);
    }
    return e[0] + e[1] + e[2];
}
/* the longest row of right points in ok[0..n-1]: its first and last place; 0 if there is none */
static int row(const u8 *ok, int n, int *a, int *b) {
    int i, len = 0, at = 0, best = 0;
    for (i = 0; i <= n; i++) {
        if (i < n && ok[i]) { if (!len) at = i; len++; }
        else { if (len > best) { best = len; *a = at; *b = i - 1; } len = 0; }
    }
    return best;
}
#define ORDER "the sampling phases are not in order (a fault of this test or of the FPGA's PLL: please report it)"
static void fail(const char *s) { put("RESULT: FAILED: "); put(s); put("\n"); }
static void mhz(int h) { put(h == 1 ? "42.50 MHz" : "21.25 MHz"); }
/* sector 0 at every point of clock h: the marks, the row of right points, its middle */
static int scan(int h, int *lo, int *hi) {
    static u8 ok[48];
    int np = 24 * h, i, a = 0, b = 0;
    put("      ");
    for (i = 0; i < np && !gone; i++) {
        spi_cfg(h, i - np / 2, 0);
        ok[i] = one(0) == 0;
        putch(ok[i] ? 'o' : '-');
        if (!ok[i]) settle(600);
    }
    put("\n");
    spi_cfg(SAFE_H, 0, 0);
    if (gone || !row(ok, np, &a, &b)) return 0;
    *lo = a - np / 2; *hi = b - np / 2;
    put("      right from "); ns(t_of(*lo)); put(" to "); ns(t_of(*hi)); put(" ns (points "); sdec(*lo); put(" to "); sdec(*hi); put(")");
    for (i = 0; i < np; i++) if (ok[i] && (i < a || i > b)) return 2;      /* a right point outside the row: the points are not in order of time */
    return 1;
}

#ifdef TRY
/* the bench's must-fail runs: the guard has to refuse each of these */
static void try_it(void) {
    u32 i;
    spi_cfg(SAFE_H, 0, 0);
    spi_cs(1);
#if TRY == 1                                     /* a write, and erase commands */
    sd_cmd(24, addr(0));
    spi(0xFF); spi(0xFE);
    for (i = 0; i < 514; i++) spi(0x5A);
    sd_cmd(32, addr(0)); sd_cmd(33, addr(8)); sd_cmd(38, 0);
#elif TRY == 2                                   /* command 6 for another group: a command set of the card's maker */
    sd_cmd(6, 0x80FFFFE1UL);
    for (i = 0; i < 80; i++) spi(0xFF);
#elif TRY == 3                                   /* a command hidden in the argument of another, chip select raised between */
    spi(0xFF); spi(0x51); spi_cs(0); spi_cs(1);
    spi(0x60); spi(0x00); spi(0x00); spi(0x00); spi(0x11);     /* command 32 (erase from sector 17), as the card would count; */
    spi(0xFF);                                                 /* its check sum happens to be $FF */
    for (i = 0; i < 10; i++) spi(0xFF);
#else                                            /* a data token alone */
    spi(0xFE);
    (void)i;
#endif
    sd_off();
}
#endif

/* 0: no card; 1: good; 2: failed or bad; 3: narrow or no high speed */
static int run(void) {
    u8 r, x[4];
    u32 i, n, t0, us, e[3], nsec, ch, nq, id, kbs, hs_field;
    int k, lo, hi, tries, p, refp, ck_a = -1, np_ok = 0, best = -100, a, b;
    long room = -1, rb = 0, ra = 0;
    static u8 mark[NPT], okv[NPT];

    gone = 0;
    spi_cfg(SLOW_H, 0, 0);
    wait_ms(FAST ? 1 : 20);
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
    put(" 1 start-up: command 0: "); hex2(r);
    if (r == 0xFF) { put("\nRESULT: no card (nothing answers)\n"); return 0; }
    if (r != 0x01) { put("\n"); fail("command 0 is not answered with 01"); return 2; }
    r = sd_one(8, 0x1AA, x, 4);
    put("; 8: "); hex2(r);
    ver2 = !(r & 0x04);
    if (ver2) { putch(' '); bytes(x, 4); }
    if (ver2 && (r != 0x01 || x[2] != 0x01 || x[3] != 0xAA)) { put("\n"); fail("command 8's answer is not 01 00 00 01 AA"); return 2; }
    r = sd_one(59, 1, 0, 0);                     /* check sums on, before anything else */
    put("; 59: "); hex2(r);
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
    put("; 55 and 41: "); dec(n); put(" times, "); dec(us / 1000); put(" ms, "); hex2(r);
    if (r != 0x00) { put("\n"); fail(r == 0x01 ? "the card does not leave its start-up state" : "command 41 is refused (not an SD card?)"); return 2; }
    r = sd_one(58, 0, x, 4);
    ccs = (x[0] >> 6) & 1;
    put("; 58: "); hex2(r); putch(' '); bytes(x, 4); put("\n");
    if (r != 0x00) { fail("command 58 is refused"); return 2; }
    if (!ccs) sd_one(16, 512, 0, 0);
    spi_cfg(SAFE_H, 0, 0);

    /* ---- the card's registers */
    k = sd_reg(9, 0, buf, 16, &r);
    if (k) { fail("the register of sizes cannot be read"); return 2; }
    if ((buf[0] >> 6) == 0) {
        u32 c = ((u32)(buf[6] & 3) << 10) | ((u32)buf[7] << 2) | (buf[8] >> 6);
        u32 m = ((buf[9] & 3) << 1) | (buf[10] >> 7), bl = buf[5] & 15;
        size = ((c + 1) << (m + 2)) << (bl - 9);
    } else if ((buf[0] >> 6) == 1) {
        size = ((((u32)(buf[7] & 0x3F) << 16) | ((u32)buf[8] << 8) | buf[9]) + 1) << 10;
    } else { fail("a layout of the size register that this test does not know"); return 2; }
    if (!size) { fail("the card's register of sizes says 0 sectors"); return 2; }
    p = (buf[4] >> 6) & 1;                       /* class 10, the switch command */
    hs_field = buf[3];
    put(" 2 the card: ");
    put(!ver2 ? "SD, version 1" : !ccs ? "SD, standard capacity" : size > 67108864UL ? "SDXC" : "SDHC");
    put(", "); dec(size); put(" sectors ("); dec(size / 2048); put(" MB)");
    k = sd_reg(10, 0, buf, 16, &r);
    if (k) { put("\n"); fail("the maker's register cannot be read"); return 2; }
    put("; maker "); hex2(buf[0]); put(", name \"");
    for (i = 1; i < 8; i++) putch(buf[i] >= 0x20 && buf[i] < 0x7F ? (char)buf[i] : '.');
    put("\", made "); dec(2000 + (((buf[13] & 15) << 4) | (buf[14] >> 4))); putch('-'); dec(buf[14] & 15); put("\n");
    for (id = 0, i = 0; i < 16; i++) id = (id << 5) + (id >> 27) + buf[i];
    if (id != card_id) {
        if (tot_runs) put("   ANOTHER CARD than in the run before: the sums start again\n");
        card_id = id; tot_runs = 0;
        for (i = 0; i < NPT; i++) tot_err[i] = tot_blk[i] = 0;
    }
    spi_cs(1); r = sd_cmd(55, 0); sd_off();
    k = sd_reg(51, 0, buf, 8, &r);
    put(" 3 the card says: the switch command (class 10): "); put(p ? "yes" : "NO");
    put("; speed field "); hex2(hs_field);
    if (!k) { put("; version field "); dec(buf[0] & 15); put("; four data lines: "); put(buf[1] & 4 ? "yes" : "NO"); }
    else { put("; its configuration register: "); put(why(k)); }
    put("\n");
#ifdef TRY
    try_it();
    if (spi_blocked()) return 2;
#endif

    /* ---- the clock, as the FPGA sees it at its own pin: seven bits of a byte, chip select high */
    put(" 4 the card clock at the FPGA's own pin, "); mhz(2); put(", points 0 to 23: ");
    for (i = 0, n = 0, k = 0; i < 24; i++) {
        spi_cfg(2, (int)i, 1);
        r = spi(0xFF) >> 1;
        buf[i] = r == 0x7F ? 1 : r == 0 ? 0 : 2;
        putch(buf[i] == 1 ? 'o' : buf[i] == 0 ? '-' : '?');
    }
    for (i = 0, r = 0; i < 24; i++) {            /* the clock is high for two system clocks, 12 points: one rise, one fall */
        if (buf[i] == 2) continue;
        if (buf[i] != r) { n++; if (buf[i] == 1 && ck_a < 0) ck_a = (int)i; }
        if (buf[i] == 1) k++;
        r = buf[i];
    }
    spi_cfg(SAFE_H, 0, 0);
    if (n != 2 || ck_a < 1 || k < 10 || k > 13) {
        put("\n"); fail(ORDER); return 2;
    }
    put("\n      it rises between "); ns(t_of(ck_a - 1)); put(" and "); ns(t_of(ck_a)); put(" ns\n");

    /* ---- the reference: a quarter of the system clock, the mode the card starts in */
    unclean = 1;
    nsec = CFG >> 16 ? CFG >> 16 : 32768;
    if (nsec > size) nsec = size;
    ch = (CFG >> 4) & 15 ? 1UL << ((CFG >> 4) & 15) : 256;
    if ((nsec + ch - 1) / ch > MAXCH) nsec = ch * MAXCH;
    nq = (CFG >> 8) & 0xFF ? (CFG >> 8) & 0xFF : 32;
    put(" 5 "); mhz(2); put(", the mode the card starts in, points -24 to 23 (o: sector 0 read rightly):\n");
    k = scan(2, &lo, &hi);
    if (!k) { if (!gone) { fail("no sampling point reads sector 0 at 21.25 MHz"); return 2; } goto away; }
    if (k == 2) { put("\n"); fail(ORDER); return 2; }
    refp = (lo + hi) / 2;
    put("; used: point "); sdec(refp); put("\n");
    area(2, refp, nsec, ch, 1, e);
    if (gone) goto away;
    kbs = t_clk / 1000 ? nsec * (CLK_HZ / 2000) / (t_clk / 1000) : 0;
    put(" 6 the reference: "); dec(nsec); put(" sectors from sector 0 at "); mhz(2); put(": wrong "); dec(e[0]);
    put(", not come "); dec(e[1]); put("; "); dec(kbs); put(" KB/s; a bit differs from the bit before it in ");
    dec(n_trans / (nsec * 41)); put(" of 100 places\n");
    if (e[0] | e[1]) { fail("the reference cannot be read without errors at 21.25 MHz"); return 2; }
    if (n_trans / (nsec * 41) < 5)
        put("      NOTE: this part of the card is nearly empty, which makes the test weak; a card with files on it is better\n");

    /* ---- the switch */
    k = sd_reg(6, 0x00FFFFF1UL, buf, 64, &r);
    put(" 7 command 6, the question: answer "); hex2(r);
    if (k) {
        put(": "); put(why(k)); put("\n");
        if (gone) goto away;
        settle(600);
        if (gone) goto away;
        if (k != -4) { fail("the card knows command 6 but its status block did not come rightly"); return 2; }
        put("RESULT: NO HIGH SPEED: the card does not know the switch command (a card from before version 1.10); 42.5 MHz is not tried\n");
        unclean = 0;
        return 3;
    }
    put(", status "); bytes(buf, 18); put("\n      high speed function: "); put(buf[13] & 2 ? "YES" : "NO");
    put("; it would switch now: "); put((buf[16] & 15) == 1 ? "yes" : "NO"); put("\n");
    if (!(buf[13] & 2) || (buf[16] & 15) != 1) {
        put("RESULT: NO HIGH SPEED: the card says it has no high speed function; 42.5 MHz is not tried\n");
        unclean = 0;
        return 3;
    }
    k = sd_reg(6, 0x80FFFFF1UL, buf, 64, &r);
    spi_skip(2);                                 /* the switch takes effect within 8 clocks */
    put(" 8 command 6, the order: answer "); hex2(r);
    if (k) { put(": "); put(why(k)); put("\n"); if (gone) goto away; settle(600); fail("the order to switch was not answered with a status"); return 2; }
    put(", status "); bytes(buf, 18); put("\n      ");
    if ((buf[16] & 15) != 1) {
        put("function "); hexn(buf[16] & 15, 1); put("\nRESULT: NO HIGH SPEED: the card REFUSES the switch (it had said yes to the question); 42.5 MHz is not tried\n");
        unclean = 0;
        return 3;
    }
    k = sd_reg(9, 0, buf, 16, &r);
    put("the card CONFIRMS high speed (function 1); speed field now "); if (k) put(why(k)); else hex2(buf[3]);
    put(k || buf[3] == 0x5A ? "\n" : " (5A was expected)\n");

    /* ---- high speed mode at the old clock: where the card's output lies now */
    put(" 9 "); mhz(2); put(", high speed mode, points -24 to 23:\n");
    if ((k = scan(2, &lo, &hi)) == 2) { put("\n"); fail(ORDER); return 2; }
    if (k) {
        long mid = (t_of(ck_a - 1) + t_of(ck_a)) / 2;
        put("\n      so the card's output is right from about "); ns(t_of(lo) + 4706 - mid); put(" ns after its clock rises until about ");
        ns(t_of(hi) - mid); put(" ns after the next rise (give or take 2 ns)\n");
    } else if (gone) goto away;
    else put("      NO POINT reads sector 0 in high speed mode at 21.25 MHz\n");

    /* ---- the answer: half the system clock */
    put("10 "); mhz(1); put(", high speed mode, points -12 to 11, first "); dec(nq); put(" sectors at each:\n      ");
    for (i = 0; i < NPT && !gone; i++) {
        okv[i] = area(1, (int)i - 12, nq, nq, 0, e) == 0;
        mark[i] = okv[i] ? 'o' : '.';
        putch(mark[i]);
    }
    put("\n");
    if (gone) goto away;
    put("11 "); mhz(1); put(", the test area ("); dec(nsec); put(" sectors) at each point that read those rightly:\n");
    for (i = 0; i < NPT && !gone; i++) {
        if (!okv[i]) continue;
#ifndef MUT_NOLONG
        area(1, (int)i - 12, nsec, ch, 2, e);
#endif
        if (gone) break;
        tot_blk[i] += nsec; tot_err[i] += e[0] + e[1] + e[2];
        put("      point "); sdec((int)i - 12); put(", "); ns(t_of((int)i - 12)); put(" ns: ");
        if (e[0] | e[1] | e[2]) {
            mark[i] = 'x';
            put("sectors with a wrong check sum "); dec(e[0]); put(", not come "); dec(e[1]); put(", blocks unlike the reference "); dec(e[2]);
        } else { put("no error, "); dec(t_clk / 1000 ? nsec * (CLK_HZ / 2000) / (t_clk / 1000) : 0); put(" KB/s"); }
        put("\n");
    }
    if (gone) goto away;
    k = settle(0);
    if (gone) goto away;
    tot_runs++;
    put("12 this run (o no error, x errors, . wrong at once): ");
    for (i = 0; i < NPT; i++) putch((char)mark[i]);
    put("\n   all "); dec(tot_runs); put(" run(s) with this card:               ");
    for (i = 0; i < NPT; i++) {
        okv[i] = tot_blk[i] && !tot_err[i] && mark[i] == 'o';
        putch(okv[i] ? 'o' : tot_err[i] ? 'x' : '.');
        np_ok += okv[i];
    }
    put("\n   status at the end: "); hex2((u32)k >> 8); putch(' '); hex2((u32)k & 0xFF); put("\n");
    unclean = 0;

    /* ---- the verdict, from all runs with this card: the system clock's own edges (every third point) */
    for (i = 0; i < NPT; i += 3) {
        long x0, x1, m;
        if (!okv[i]) continue;
        for (a = (int)i; a > 0 && okv[a - 1]; a--) ;
        for (b = (int)i; b < NPT - 1 && okv[b + 1]; b++) ;
        x0 = t_of((int)i - 12) - t_of(a - 12); x1 = t_of(b - 12) - t_of((int)i - 12);
        m = x0 < x1 ? x0 : x1;
        if (m > room) { room = m; best = (int)i - 12; rb = x0; ra = x1; }
    }
    if (!np_ok) { put("RESULT: BAD: no sampling point reads the test area without error at 42.5 MHz\n"); return 2; }
    put(room >= 350 ? "RESULT: GOOD: " : "RESULT: NARROW: ");
    dec((u32)np_ok); put(" point(s) without error in "); dec(tot_runs * nsec); put(" sectors ("); dec(tot_runs * nsec / 2048); put(" MB) each");
    if (best < -12) { put("; but none of them is an edge of the system clock\n"); return 3; }
    put("; best clock edge: point "); sdec(best); put(" ("); ns(t_of(best)); put(" ns), room "); ns(rb); put(" ns before, "); ns(ra);
    put(" ns after\n");
    return room >= 350 ? 1 : 3;
away:
    fail("the card stopped answering in the middle of the run (taken out?); this run does not count");
    return 2;
}

int main(void) {
    u32 n = 0;
    int k, res, fast = CFG & 1;
    (void)spi_set;
    put("\n\na7_0f_sdhs: bench test 0f, an SD card read at 42.5 MHz; it reads only\n");
    for (;;) {
        put("\na7_0f_sdhs  run "); dec(++n); put("\n");
        LEDS = BLUE;
        res = run();
        while (spi_blocked()) {
            put("RESULT: THE GUARD HAS REFUSED A COMMAND (rule "); dec(SPI_WHY);
            put("): a fault of this test, please report it.  Nothing more is sent to the card; load the file again\n");
            LEDS = RED;
            wait_ms(fast ? 1 : 3000);
        }
        spi_cfg(SAFE_H, 0, 0);
        for (k = 0; k < 6; k++) {
            LEDS = res == 1 ? GREEN : res == 2 ? RED : res == 3 ? GREEN | RED : (k & 1 ? BLUE : 0);
            wait_ms(fast ? 1 : 500);
        }
    }
}
