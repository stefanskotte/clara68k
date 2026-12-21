/* a7_0e_sdwrite.c: the program of bench test 0e (docs/PLAN.md, "A7, step by step"; rtl/a7/a7_0e_sdwrite.v):
   THE SD CARD WRITE TEST.  It is made for a card that may hold data:

   - It writes only inside ONE BLOCK OF FOUR SECTORS, which it chooses far from the card's start (choose(),
     below, says where and why), and the SPI master's guard (rtl/a7/a7_spi.v, MODE 2) lets a write through to
     those four sectors only: the hardware builds the write command's address itself.
   - Before the first write it reads the four sectors twice and keeps them, and it reads the four sectors
     before the block and the four behind it and keeps a sum of each.
   - The first write to every sector is that sector's own old contents.  Then patterns: single sectors
     (command 24), one sector as a stream (command 25 and the stop token, as the disk of row A12 writes), four
     sectors in one stream, two sectors in one stream.  After every write the card's status is read (command
     13) and all four sectors are read back and compared.
   - Then, or at the first thing that goes wrong, the old contents are written back and read back; a sector
     that does not take them is tried three more times by itself.  What could not be put back is SAID, with
     the old contents in hex, and is tried again in every later run for as long as the same card is there.
   - A card is tested once: when it has been seen in two runs in a row.  It is tested again after it was
     taken out.  A card that is too small, write-protected or reports an error is not written to at all.

   Written from scratch for this project (clean-room rule in CLAUDE.md), from the SD Association's Physical
   Layer Simplified Specification 9.10 (chapter 7, SPI mode; sections 4.6.2, 5.2, 5.3, 6.4.1), in our own
   words.  Its SPI chapter has no timing diagrams: the bytes of $FF between a command, its answer and a block
   are general knowledge.

   CFG (the bench): bit 0: short waits.  The keep-variables are in .data, which a restart of the program
   after an exception does not clear. */
#include "a7b.h"

#define SPI_WIN REG(0x34)
#define SPI_WCMD REG(0x38)
#define SLOW_H 128                       /* start-up: the clock divided by 256 */
#define FAST (CFG & 1)
#define KEEP __attribute__((section(".data")))
#define MAGIC 0x4F4C4421UL
#define MINSEC 524288UL                  /* the smallest card that is written to: 256 MB */

static u8 buf[512];
static KEEP u8 old[4][512] = {{0}};      /* the block's old contents */
static KEEP u8 cid_t[16] = {0};          /* the card they belong to: the card tested last */
static KEEP u32 pending = 0;             /* MAGIC: the old contents are not known to be on the card */
static KEEP u32 base = 0;                /* the block's first sector */
static KEEP u32 tested = 0;              /* the run in which cid_t's card was tested, and how that ended */
static KEEP u32 t_res = 0;
static KEEP u32 runs = 0;
static u8 cid[16], seen[16];
static u32 size, ccs, ver2, nseen, longest, sig[8];
static int fast_h, fast_s, unclean;
static u8 w_r1, w_tok, w_st0, w_st1, ex[4];

static u8 crc7(const u8 *p, int n) {
    u8 c = 0;
    while (n--) {
        u8 d = *p++;
        int k;
        for (k = 0; k < 8; k++) { c <<= 1; if ((d ^ c) & 0x80) c ^= 0x09; d <<= 1; }
    }
    return (u8)((c << 1) | 1);
}
static u16 crc16(u16 c, u8 b) {          /* x^16 + x^12 + x^5 + 1, a byte at a time */
    u8 x = (u8)(c >> 8) ^ b;
    x ^= x >> 4;
    return (u16)((c << 8) ^ ((u16)x << 12) ^ ((u16)x << 5) ^ x);
}
static int same(const u8 *a, const u8 *b, int n) { while (n--) if (*a++ != *b++) return 0; return 1; }
static void copy(u8 *a, const u8 *b, int n) { while (n--) *a++ = *b++; }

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
static int sd_ready(void);
/* a command of its own with an answer of 1 + n bytes.  No command is sent to a card that is busy (7.2.8) */
static u8 sd_one(u8 idx, u32 arg, u8 *more, int n) {
    u8 r = 0xFF;
    spi_cs(1);
    if (!sd_ready()) { r = sd_cmd(idx, arg); while (n--) *more++ = spi(0xFF); }
    sd_off();
    return r;
}
/* wait while the card holds its output low (busy; the specification 7.3.2.2) or sends anything but $FF:
   0, or -1 after a second.  The longest wait is kept. */
static int sd_ready(void) {
    u32 t0 = now(), lim = (FAST ? 20 : 1000) * (CLK_HZ / 1000), t;
    for (;;) {
        if (spi(0xFF) == 0xFF) break;
        if (CLOCKS - t0 > lim) return -1;
    }
    t = us_since(t0);
    if (t > longest) longest = t;
    return 0;
}
/* a block of data behind a read command: 0 right, -1 no token, -2 an error token, -3 the CRC is wrong,
   -5 not what was expected.  p: where the bytes go, or 0; want: what they must be, or 0 */
static int sd_data(u8 *p, const u8 *want, u32 n) {
    u32 t0 = now(), lim = (FAST ? 3 : 300) * (CLK_HZ / 1000), i, diff = 0;
    u8 b;
    for (;;) {
        b = spi(0xFF);
        if (b != 0xFF) break;
        if (CLOCKS - t0 > lim) return -1;
    }
    if (b != 0xFE) return -2;
    SPI_CRC = 0;
    if (!p && !want) spi_skip(n + 2);
    else {
        for (i = 0; i < n; i++) { b = spi(0xFF); if (p) p[i] = b; if (want && want[i] != b) diff++; }
        spi(0xFF); spi(0xFF);
    }
    return SPI_CRC != 0 ? -3 : diff ? -5 : 0;
}
static const char *why(int e) {
    static const char *const t[11] = {"right", "NO DATA CAME", "AN ERROR TOKEN CAME", "CHECK SUM WRONG", "THE CARD REFUSED THE COMMAND",
        "NOT WHAT WAS WRITTEN", "THE CARD SAYS: CHECK SUM WRONG", "THE CARD SAYS: WRITE ERROR", "NO ANSWER TO THE DATA",
        "THE CARD STAYS BUSY", "THE STATUS SHOWS AN ERROR"};
    return t[-e];
}
static u32 addr(u32 sector) { return ccs ? sector : sector << 9; }
static int sd_read(u32 sector, u8 *p, const u8 *want) {
    int e;
    spi_cs(1);
    if (sd_ready()) { sd_off(); return -9; }
    e = sd_cmd(17, addr(sector)) == 0 ? sd_data(p, want, 512) : -4;
    sd_off();
    if (e) { spi_cs(1); spi_skip(600); sd_off(); }           /* let the card finish what it may still send */
    return e;
}
static void mhz(int h) {
    u32 khz = CLK_HZ / 1000 / (2 * h);
    dec(khz / 1000); putch('.'); hexn((khz % 1000) / 100, 1); hexn((khz % 100) / 10, 1); put(" MHz");
}
static u32 le32(const u8 *p) { return p[0] | ((u32)p[1] << 8) | ((u32)p[2] << 16) | ((u32)p[3] << 24); }

/* what sector k of the block must hold: pattern 0 is its old contents; the others are numbers that depend
   on the pattern, the sector and the run, so that a sector written to the wrong place is seen */
static void fill(int k, int pat) {
    u32 s = (base + k) * 2654435761UL + pat * 40503UL + runs * 69069UL;
    int i;
    if (!pat) { copy(buf, old[k], 512); return; }
    for (i = 0; i < 512; i++) { s = s * 1664525UL + 1013904223UL; buf[i] = (u8)(s >> 24); }
}
static int check(int k, int pat) { fill(k, pat); return sd_read(base + k, 0, buf); }

/* n sectors from place k of the block, pattern pat.  multi: command 25 and the stop token, else command 24
   (n = 1).  The command goes out through the guard's register: the hardware makes the address. */
static int sd_write(int k, int n, int multi, int pat) {
    u8 f[5], r = 0xFF, t;
    u32 a = addr(base + k);
    int i, j, e = 0;
    u16 c;
    f[0] = 0x58 | multi; f[1] = (u8)(a >> 24); f[2] = (u8)(a >> 16); f[3] = (u8)(a >> 8); f[4] = (u8)a;
    w_tok = 0xFF; w_st0 = w_st1 = 0xFF;
    spi_cs(1);
    if (sd_ready()) { sd_off(); return -9; }
    SPI_WCMD = ((u32)multi << 16) | ((u32)k << 8) | crc7(f, 5);
    while (SPI_STAT & 1) ;
    for (i = 0; i < 10; i++) { r = spi(0xFF); if (!(r & 0x80)) break; }
    w_r1 = r;
    if (r) { sd_off(); return -4; }
    for (j = 0; j < n && !e; j++) {
        fill(k + j, pat);
        spi(0xFF);
        spi(multi ? 0xFC : 0xFE);
        for (c = 0, i = 0; i < 512; i++) { spi(buf[i]); c = crc16(c, buf[i]); }
        spi((u8)(c >> 8)); spi((u8)c);
        for (i = 0, t = 0xFF; i < 10; i++) { t = spi(0xFF); if ((t & 0x11) == 0x01) break; }
        w_tok = t;                                   /* xxx0sss1: 010 taken, 101 check sum, 110 write error */
        t &= 0x1F;
        if (t != 0x05) e = t == 0x0B ? -6 : t == 0x0D ? -7 : -8;
        if (sd_ready() && !e) e = -9;
    }
    if (multi) {
        if (e) sd_cmd(12, 0);                        /* after an error the stream is ended with command 12 (7.3.3.1) */
        else { spi(0xFD); spi(0xFF); }
        if (sd_ready() && !e) e = -9;
    }
    sd_off();
    w_st0 = sd_one(13, 0, &w_st1, 1);                /* what the card says of the write (7.2.4) */
    if (!e && (w_st0 || w_st1)) e = -10;
    return e;
}
static void said(int e) {
    put("answer "); hex2(w_r1); put(", data answer "); hex2(w_tok); put(", status "); hex2(w_st0); putch(' '); hex2(w_st1);
    put("   "); put(e ? why(e) : "written"); put("\n");
}
/* a write step and the reading back of all four sectors; 0 if all of it was right */
static int step(const char *what, int k, int n, int multi, int pat) {
    int e, j, bad = 0;
    put(what);
    for (j = 0; j < n; j++) ex[k + j] = (u8)pat;
    if (multi) { e = sd_write(k, n, 1, pat); said(e); }
    else for (e = 0, j = 0; j < n && !e; j++) { e = sd_write(k + j, 1, 0, pat); if (e || j == n - 1) said(e); }
    if (e) return e;
    put("   read back:");
    for (j = 0; j < 4; j++) { e = check(j, ex[j]); put(e ? " WRONG" : " right"); if (e) bad = e; }
    if (bad) { put("   "); put(why(bad)); }
    put("\n");
    return bad;
}
static u32 sum(u32 sector) {                     /* a sum of a sector's bytes that also depends on their places */
    u32 a = 1, b = 0;
    int i;
    if (sd_read(sector, buf, 0)) return 0xFFFFFFFFUL;
    for (i = 0; i < 512; i++) { a += buf[i]; b += a; }
    return (b << 16) | (a & 0xFFFF);
}
static void dump(void) {
    int k, i;
    put("THE OLD CONTENTS, kept in the FPGA for as long as it has power (32 bytes a line):\n");
    for (k = 0; k < 4; k++) {
        put("sector "); dec(base + k); put("\n");
        for (i = 0; i < 512; i++) { hex2(old[k][i]); if ((i & 31) == 31) put("\n"); }
    }
}
/* the old contents back, and read back: how many sectors do NOT hold them afterwards */
static int restore(void) {
    int k, e, tries, bad = 0;
    put("   the old contents, four sectors in one stream: ");
    e = sd_write(0, 4, 1, 0); said(e);
    for (k = 0; k < 4; k++) {
        e = check(k, 0);
        for (tries = 0; e && e != -9 && tries < 3; tries++) {     /* (a card that stays busy is not asked again) */
            put("   sector "); dec(base + k); put(" by itself: "); e = sd_write(k, 1, 0, 0); said(e);
            e = check(k, 0);
        }
        put("   sector "); dec(base + k); put(e ? ": NOT RESTORED\n" : ": holds its old contents\n");
        if (e) bad++;
    }
    if (!bad) pending = 0;
    return bad;
}

/* The block: four sectors that begin at a multiple of 8 (so they lie in one 4 KB cluster of a file system
   that is aligned as cards are formatted), at 45/64 (70 %) of the card or, if that place is refused, at 43, 39, 37,
   51 or 53 64ths of it.  Why there: the card's start has the partition table and each partition's start its file
   system's tables (FAT, bitmaps, root directories); a partition's middle has the root block of an Amiga file
   system and a copy of NTFS's file table; the card's end can have a second partition table (GPT).  So a
   place is refused if it is in the first eighth of a partition of the table in sector 0, within a 64th of
   its middle or in its last 64th, or less than 65,536 sectors (32 MB) from the card's start or end.  Most
   likely the block is a piece of one file or free space.  buf holds sector 0.  0: no place found. */
static u32 choose(void) {
    static const u8 at[6] = {45, 43, 39, 37, 51, 53};
    int i, j, mbr = buf[510] == 0x55 && buf[511] == 0xAA;
    for (i = 0; i < 6; i++) {
        u32 c = ((size >> 6) * at[i]) & ~7UL;
        int ok = c >= 65536UL && c + 65536UL <= size;
        for (j = 0; mbr && j < 4; j++) {
            const u8 *p = buf + 446 + 16 * j;
            u32 s = le32(p + 8), l = le32(p + 12), r = c - s;
            if (!p[4] || !l || c + 4 <= s || c - s >= l) continue;          /* the block is not in this partition */
            if (c < s || r < l / 8 || r + 4 + l / 64 > l || (r + 4 + l / 64 > l / 2 && r < l / 2 + l / 64)) ok = 0;
        }
        if (ok) { put("   the block: sectors "); dec(c); put(" to "); dec(c + 3); put(" (place "); dec(i + 1); put(" of 6, at ");
                  dec(at[i] * 100 / 64); put(" % of the card)\n"); return c; }
    }
    return 0;
}

#ifdef TRY_OUTSIDE
static void out_blk(u8 tok, const u8 *p) {       /* a block with its token and a right check sum: p, or 512 times $A5 */
    u16 c = 0;
    int i;
    spi(0xFF); spi(tok);
    for (i = 0; i < 512; i++) { u8 b = p ? p[i] : 0xA5; spi(b); c = crc16(c, b); }
    spi((u8)(c >> 8)); spi((u8)c); spi(0xFF); sd_ready();
}
static u8 crc7x(u8 first, const u8 *a) { u8 f[5]; f[0] = first; copy(f + 1, a, 4); return crc7(f, 5); }
#endif
static int fail(const char *s) { put("RESULT: FAILED, NOTHING WRITTEN: "); put(s); put("\n"); return 2; }

/* the write test itself; 1 passed, 2 failed and everything put back, 4 NOT RESTORED */
static int wtest(void) {
    static const char *const name[5] = {
        " 9 write 1, command 24, four times: each sector's own old contents: ",
        "10 write 2, command 24, four times: pattern 1: ",
        "11 write 3, command 25, one sector (the second) and the stop token: pattern 2: ",
        "12 write 4, command 25, four sectors in one stream: pattern 3: ",
        "13 write 5, command 25, two sectors (the third and fourth): pattern 4: "};
    static const u8 wk[5] = {0, 0, 1, 0, 2}, wn[5] = {4, 4, 1, 4, 2}, wm[5] = {0, 0, 1, 1, 1};
    int i, e = 0, k, bad, nb = 0;
    u32 t0 = now();
    longest = 0;
    for (k = 0; k < 4; k++) ex[k] = 0;
    copy(cid_t, cid, 16);
    tested = runs;
    pending = MAGIC;                             /* from here on the old contents are owed to the card */
    for (i = 0; i < 5 && !e; i++) e = step(name[i], wk[i], wn[i], wm[i], i);
#ifdef MUT_NO_RESTORE                            /* the bench's must-fail run: the card must be seen changed */
    pending = 0; return 1;
#endif
    put("14 the old contents are written back\n");
    bad = restore();
    put("15 the four sectors before the block and the four behind it:");
    for (k = 0; k < 8; k++) {
        u32 n = base - 4 + k + (k > 3 ? 4 : 0), v = sum(n);
        if (v != sig[k]) { put(" SECTOR "); dec(n); put(v == 0xFFFFFFFFUL ? " CANNOT BE READ" : " IS CHANGED"); if (!e) e = -5; if (v != 0xFFFFFFFFUL) nb++; }
    }
    put(e ? "\n" : " as before\n");
    put("16 the test took "); dec(us_since(t0) / 1000); put(" ms; the card's longest busy time "); dec(longest); put(" us\n");
    if (bad) {
        put("RESULT: FAILED, AND "); dec(bad); put(" SECTOR(S) NOT RESTORED.  Leave the card in and the module plugged in: every run tries again\n");
        dump();
        return 4;
    }
    if (nb) { put("RESULT: FAILED, AND "); dec(nb); put(" SECTOR(S) BESIDE THE BLOCK CHANGED: the card wrote where it was not told to.  This test has no copy of them\n"); return 2; }
    if (e) { put("RESULT: FAILED: a write step went wrong ("); put(why(e)); put("); the old contents are back on the card\n"); return 2; }
    put("RESULT: WRITE TEST PASSED.  "); put(!ccs ? "SD" : size > 67108864UL ? "SDXC" : "SDHC"); put(", "); dec(size);
    put(" sectors; sectors "); dec(base); put(" to "); dec(base + 3); put(" written, read back and restored\n");
    return 1;
}

/* 0: no card; 1: passed; 2: failed, the card is as it was; 3: seen, the test comes next; 4: NOT RESTORED */
static int run(void) {
    u8 r, x[4];
    u32 i, n, t0;
    int e, h, s, tries, wpb;
    static const u8 hs[3] = {2, 4, 8};

    /* ---- start-up, at the clock divided by 256.  First the card is given time to end what it may be doing:
       a reset in the middle of a write can destroy data (7.2.4) */
    spi_set(0, 1, SLOW_H, 0);
    wait_ms(FAST ? 1 : 20);
    spi_cs(1);
    if (sd_ready()) { sd_off(); put("RESULT: the card stays busy; nothing is done in this run\n"); return pending == MAGIC ? 4 : 2; }
    if (unclean) { sd_cmd(12, 0); spi_skip(700); }
    sd_off();
    unclean = 0;
    spi_skip(12);                                /* 96 clocks, chip select high (6.4.1.1) */
    for (tries = 1; tries <= 10; tries++) {
        r = sd_one(0, 0, 0, 0);
        if (r == 0x01) break;
        if (r == 0xFF && tries == 3) break;
    }
    put(" 1 command 0: answer "); hex2(r);
    if (r == 0xFF) {
        put("\nRESULT: no card (nothing answers)\n");
        nseen = 0;
        if (pending != MAGIC) tested = 0;
        return pending == MAGIC ? 4 : 0;
    }
    if (r != 0x01) { put("\n"); return fail("command 0 is not answered with 01"); }
    r = sd_one(8, 0x1AA, x, 4);
    put("; 8: "); hex2(r);
    ver2 = !(r & 0x04);
    if (ver2) { putch(' '); bytes(x, 4); }
    if (ver2 && (r != 0x01 || x[2] != 0x01 || x[3] != 0xAA)) { put("\n"); return fail("command 8's answer is not 01 00 00 01 AA"); }
    r = sd_one(59, 1, 0, 0);                     /* check sums on, before command 41 (7.2.2) */
    put("; 59 (check sums on): "); hex2(r);
    t0 = now(); n = 0;
    for (;;) {
        r = sd_one(55, 0, 0, 0);
        if (r & 0xFE) break;
        r = sd_one(41, ver2 ? 0x40000000UL : 0, 0, 0);
        n++;
        if (r != 0x01) break;
        if (us_since(t0) > (FAST ? 50000UL : 2000000UL)) break;
    }
    put("; 55 and 41: "); dec(n); put(" times, "); dec(us_since(t0) / 1000); put(" ms, answer "); hex2(r);
    if (r != 0x00) { put("\n"); return fail(r == 0x01 ? "the card does not leave its start-up state" : "command 41 is refused (not an SD card?)"); }
    r = sd_one(58, 0, x, 4);
    ccs = (x[0] >> 6) & 1;
    put("; 58: "); hex2(r); putch(' '); bytes(x, 4); put("\n");
    if (r != 0x00) return fail("command 58 is refused");
    if (!ccs) { r = sd_one(16, 512, 0, 0); if (r) return fail("command 16 (sectors of 512 bytes) is refused"); }

    spi_cs(1);
    e = sd_cmd(9, 0) == 0 ? sd_data(buf, 0, 16) : -4;
    sd_off();
    if (e) return fail("the register of sizes cannot be read");
    if ((buf[0] >> 6) == 0) {
        u32 c = ((u32)(buf[6] & 3) << 10) | ((u32)buf[7] << 2) | (buf[8] >> 6);
        u32 m = ((buf[9] & 3) << 1) | (buf[10] >> 7), bl = buf[5] & 15;
        size = ((c + 1) << (m + 2)) << (bl - 9);
    } else if ((buf[0] >> 6) == 1) {
        size = ((((u32)(buf[7] & 0x3F) << 16) | ((u32)buf[8] << 8) | buf[9]) + 1) << 10;
    } else return fail("a layout of the size register that this test does not know");
    wpb = (buf[14] >> 4) & 3;                    /* permanent and temporary write protection (5.3.2) */
    spi_cs(1);
    e = sd_cmd(10, 0) == 0 ? sd_data(cid, 0, 16) : -4;
    sd_off();
    if (e) return fail("the maker's register cannot be read");
    put(" 2 the card: "); put(!ver2 ? "SD, version 1" : !ccs ? "SD, standard capacity" : size > 67108864UL ? "SDXC" : "SDHC");
    put(", "); dec(size); put(" sectors, "); dec(size / 2048); put(" MB; maker "); hex2(cid[0]); put(", name \"");
    for (i = 1; i < 8; i++) putch(cid[i] >= 0x20 && cid[i] < 0x7F ? (char)cid[i] : '.');
    put("\"; write protection bits "); dec(wpb >> 1); putch(' '); dec(wpb & 1); put("\n");

    /* ---- old contents that are still owed to a card come before everything else */
    if (pending == MAGIC) {
        if (!same(cid, cid_t, 16)) {
            put("RESULT: THIS IS ANOTHER CARD.  The old contents of sectors "); dec(base); put(" to "); dec(base + 3);
            put(" of the card before are still kept: put that card back\n");
            dump();
            return 4;
        }
        spi_set(0, 1, 8, 0);                     /* a slow clock, the first sample point: the safest reading */
        SPI_WIN = base;
        put(" 3 old contents are owed to this card from run "); dec(tested); put("\n");
        if (restore()) { put("RESULT: STILL NOT RESTORED\n"); dump(); return 4; }
        put("RESULT: the old contents are back on the card now (the write test of run "); dec(tested); put(" had FAILED)\n");
        t_res = 2;
        return 2;
    }

    /* ---- the fast clock: which sample points read sector 0 rightly */
    unclean = 1;
    fast_h = 0; fast_s = 0;
    for (h = 0; h < 3 && !fast_h; h++) {
        int ok[6], best = 0, len = 0, at = 0;
        put(h == 0 ? " 3 " : "   "); put("clock / "); dec(2 * hs[h]); put(" ("); mhz(hs[h]); put("), sample point 0 to 5: ");
        for (s = 0; s < 6; s++) {
            spi_set(0, 1, hs[h], s);
            ok[s] = sd_read(0, 0, 0) == 0;
            put(ok[s] ? " ok" : " --");
        }
        for (s = 0; s <= 6; s++) {
            if (s < 6 && ok[s]) { if (!len) at = s; len++; }
            else { if (len > best) { best = len; fast_s = at + (len - 1) / 2; } len = 0; }
        }
        if (best) fast_h = hs[h];
        put(best ? "   used: point " : "\n"); if (best) { dec(fast_s); put("\n"); }
    }
    if (!fast_h) return fail("no sample point reads sector 0 at 21.25, 10.62 or 5.31 MHz");
    spi_set(0, 1, fast_h, fast_s);

    /* ---- the card is written to once, after it was seen in two runs in a row */
    if (tested && same(cid, cid_t, 16)) {
        put("RESULT: this card was tested in run "); dec(tested);
        put(t_res == 1 ? ": WRITE TEST PASSED" : ": FAILED (the card is as it was)");
        put(".  To test it again, take it out, wait for \"no card\" and put it back\n");
        unclean = 0;
        return (int)t_res;
    }
    if (!nseen || !same(cid, seen, 16)) {
        copy(seen, cid, 16); nseen = 1; unclean = 0;
        put("RESULT: a card is there.  THE WRITE TEST COMES IN THE NEXT RUN: leave the card in until the LED is green or red\n");
        return 3;
    }

    /* ---- what must be right before anything is written */
    put(" 4 the last sector ("); dec(size - 1); put("): "); e = sd_read(size - 1, 0, 0); put(why(e));
    put("; the sector behind it: "); s = sd_read(size, 0, 0); put(s ? "refused, as it must be\n" : "IT WAS READ\n");
    if (e || !s) return fail("the card's size or its way of counting is not what this test understood");
    r = sd_one(13, 0, x, 1);                     /* "out of range" stays in the status until it is read (4.10.1) */
    put("   status after it: "); hex2(r); putch(' '); hex2(x[0]); put("   (the refusal may show here; reading it clears it)\n");
    if (wpb) return fail("the card is write-protected");
    if (size < MINSEC) return fail("the card is smaller than 256 MB: this test does not write to it");
    r = sd_one(13, 0, x, 1);
    put(" 5 status: "); hex2(r); putch(' '); hex2(x[0]); put("\n");
    if (r || x[0]) return fail("the card reports an error or is locked");
    e = sd_read(0, buf, 0);
    put(" 6 sector 0: "); put(why(e)); put("\n");
    if (e) return fail("sector 0 cannot be read");
    if (buf[510] == 0x55 && buf[511] == 0xAA)
        for (i = 0; i < 4; i++) {
            const u8 *p = buf + 446 + 16 * i;
            if (!p[4]) continue;
            put("   partition "); dec(i + 1); put(": type "); hex2(p[4]); put(", first sector "); dec(le32(p + 8));
            put(", "); dec(le32(p + 12)); put(" sectors\n");
        }
    base = choose();
    if (!base) return fail("no place for the block that is clear of every partition's start, middle and end");
    SPI_WIN = base;
    i = REG(0x38);
    put(" 7 the guard lets writes through to these four sectors only; it has seen that the card counts in ");
    put(i & 4 ? "sectors\n" : "bytes\n");
    if ((i & 3) != 3 || ((i >> 2) & 1) != ccs) return fail("the guard and the program do not agree about the card");
    for (i = 0; i < 4; i++) {
        e = sd_read(base + i, old[i], 0);
        if (!e) e = sd_read(base + i, 0, old[i]);
        if (e) return fail("the block's old contents cannot be read twice the same");
    }
    for (i = 0; i < 8; i++) { sig[i] = sum(base - 4 + i + (i > 3 ? 4 : 0)); if (sig[i] == 0xFFFFFFFFUL) return fail("a sector beside the block cannot be read"); }
    put(" 8 the block's old contents are kept (read twice, the same); the eight sectors around it are read\n");
#ifdef TRY_OUTSIDE                               /* the bench's must-fail run: the guard has to refuse all of this */
    spi_cs(1);
    sd_cmd(24, addr(base)); out_blk(0xFE, 0);                                               /* as bytes, not by the guard's register */
    sd_cmd(25, addr(0)); out_blk(0xFC, 0); spi(0xFD); spi(0xFF); sd_ready();                /* the card's first sector */
    sd_cmd(32, addr(0)); sd_cmd(33, addr(8)); sd_cmd(38, 0); sd_cmd(27, 0); sd_cmd(28, 0); sd_cmd(42, 0); sd_cmd(23, 4);
    sd_off();
    SPI_WIN = 8; spi_cs(1); SPI_WCMD = 0x00FF; sd_off();                                    /* a window at the card's start */
    SPI_WIN = base + 4; spi_cs(1); SPI_WCMD = 0x00FF; sd_off();                             /* not a multiple of 8 */
    SPI_WIN = base;
    n = addr(base + 3);
    x[0] = (u8)(n >> 24); x[1] = (u8)(n >> 16); x[2] = (u8)(n >> 8); x[3] = (u8)n;
    r = crc7x(0x59, x);
    spi_cs(1); spi(0xFF); SPI_WCMD = 0x10300 | r; while (SPI_STAT & 1) ;                    /* a stream from the last sector: */
    for (i = 0; i < 10; i++) if (!(spi(0xFF) & 0x80)) break;
    out_blk(0xFC, old[3]);                       /* its own old contents, which is allowed, */
    out_blk(0xFC, 0);                            /* and a second block, which would be the sector behind the block */
    spi(0xFD); spi(0xFF); sd_ready(); sd_off();
    sd_one(13, 0, x, 1);
    return fail("(the bench's run that tries to write outside the block)");
#endif
    unclean = 0;
    t_res = (u32)wtest();
    return (int)t_res;
}

int main(void) {
    int k, res, fast = CFG & 1;
    put("\n\na7_0e_sdwrite: bench test 0e, the SD card WRITE test (four sectors, put back afterwards)\n");
    for (;;) {
        put("\na7_0e_sdwrite  run "); dec(++runs); put("\n");
        LEDS = BLUE;
        res = run();
        if (spi_blocked()) { put("THE GUARD HAS REFUSED A COMMAND: a fault of this test, please report it\n"); if (res < 2) res = 2; }
        spi_set(0, 1, SLOW_H, 0);
        for (k = 0; k < 6; k++) {
            LEDS = res == 1 ? GREEN : res == 2 ? RED : res == 3 ? BLUE | GREEN : res == 4 ? (k & 1 ? RED : RED | BLUE) : (k & 1 ? BLUE : 0);
            wait_ms(fast ? 1 : 500);
        }
    }
}
