/* a7_0c_flash.c: the program of bench test 0c (docs/PLAN.md, "A7, step by step"; rtl/a7/a7_0c_flash.v).
   It reads the module's configuration flash and says what it finds, every two seconds, on the serial port.
   The flash is read when the design starts and again every 30 seconds; between the readings the flash's
   pins are not driven.  It only reads: the instructions it sends are $9F (identification), $03 (read) and
   $05, $35, $15 (the status registers), and the SPI master's guard lets no other through.

   Written from scratch for this project (clean-room rule in CLAUDE.md).  The flash's instructions and its
   identification bytes are from Winbond's W25Q256JV data sheet; the layout of the image is that of
   docs/IDE_SPEC.md section 9 and tools/ide/mkflash.py.

   CFG (the bench): bit 0: short waits; bits 31-16: the bytes of a speed trial, if not 0. */
#include "a7b.h"

#define ROM_AT 0x100000UL
#define ROM_LEN 0x8000UL
#define PAT_AT 0x110000UL
#define PAT_MAX 65504UL
#define SAFE_H 8                         /* the careful rate: the clock divided by 16 */
#define ROM_4012 0x36BA8AABUL            /* the CRC-32 of lide.rom, Release-40.12 (mkflash.py --check) */

static struct {
    u32 count, at;                       /* readings so far; the clock at the last one */
    u8 id[3][3], sr[3], head[16], rom[16], rom_end[4], pat[32];
    u32 rom_crc, pat_crc, ref[2], sweep;
    u8 pat_state;                        /* 0 not there, 1 header damaged, 2 contents wrong, 3 right */
    u8 ok[2][6];                         /* speed trials: bit 0 identification, bit 1 contents */
} r;

static const u32 crc_t[16] = {
    0x00000000UL, 0x1DB71064UL, 0x3B6E20C8UL, 0x26D930ACUL, 0x76DC4190UL, 0x6B6B51F4UL, 0x4DB26158UL, 0x5005713CUL,
    0xEDB88320UL, 0xF00F9344UL, 0xD6D6A3E8UL, 0xCB61B38CUL, 0x9B64C2B0UL, 0x86D3D2D4UL, 0xA00AE278UL, 0xBDBDF21CUL};
static u32 crc_byte(u32 c, u8 b) {
    c ^= b;
    c = crc_t[c & 15] ^ (c >> 4);
    return crc_t[c & 15] ^ (c >> 4);
}
static u32 be32(const u8 *p) { return ((u32)p[0] << 24) | ((u32)p[1] << 16) | ((u32)p[2] << 8) | p[3]; }

static void fl(u8 op) { spi_cs(1); spi(op); }
static void fl_read(u32 a) { fl(0x03); spi((u8)(a >> 16)); spi((u8)(a >> 8)); spi((u8)a); }
static void fl_end(void) { spi_cs(0); }
static void fl_id(u8 *p) { int i; fl(0x9F); for (i = 0; i < 3; i++) p[i] = spi(0xFF); fl_end(); }
static int id_ok(const u8 *p) { return p[0] == 0xEF && p[1] == 0x40 && p[2] == 0x19; }
static u32 fl_crc16(u32 n) { u32 c; fl_read(0); SPI_CRC = 0; spi_skip(n); c = SPI_CRC; fl_end(); return c; }

static void measure(void) {
    u32 i, c, n;
    int h, s;
    static const u8 srop[3] = {0x05, 0x35, 0x15};
    spi_set(0, 1, SAFE_H, 0);                    /* the pins are driven from here on */
    spi_skip(2);                                 /* 16 clocks with chip select high */
    for (i = 0; i < 3; i++) fl_id(r.id[i]);
    for (i = 0; i < 3; i++) { fl(srop[i]); r.sr[i] = spi(0xFF); fl_end(); }
#ifdef TRY_WRITE                                 /* the bench's must-fail run: the guard has to refuse all of this */
    fl(0x06); fl_end();
    fl(0x02); spi(0x10); spi(0x00); spi(0x00); spi(0xA5); fl_end();
    fl(0x20); spi(0x10); spi(0x00); spi(0x00); fl_end();
#endif
    fl_read(0);
    for (i = 0; i < 16; i++) r.head[i] = spi(0xFF);
    fl_end();

    fl_read(ROM_AT);                             /* the ROM's place: 32,768 bytes */
    c = 0xFFFFFFFFUL;
    for (i = 0; i < ROM_LEN; i++) {
        u8 b = spi(0xFF);
        c = crc_byte(c, b);
        if (i < 16) r.rom[i] = b;
        if (i >= ROM_LEN - 4) r.rom_end[i - (ROM_LEN - 4)] = b;
    }
    fl_end();
    r.rom_crc = ~c;

    fl_read(PAT_AT);                             /* the pattern: 32 bytes of header, then the contents */
    c = 0xFFFFFFFFUL;
    for (i = 0; i < 32; i++) { r.pat[i] = spi(0xFF); if (i < 20) c = crc_byte(c, r.pat[i]); }
    n = be32(r.pat + 8);
    r.pat_state = 0; r.pat_crc = 0;
    if (be32(r.pat) == 0x42363450UL && be32(r.pat + 4) == 0x41543031UL) {        /* "B64PAT01" */
        r.pat_state = 1;
        if (~c == be32(r.pat + 20) && n >= 1 && n <= PAT_MAX) {
            c = 0xFFFFFFFFUL;
            for (i = 0; i < n; i++) c = crc_byte(c, spi(0xFF));
            r.pat_crc = ~c;
            r.pat_state = r.pat_crc == be32(r.pat + 16) ? 3 : 2;
        }
    }
    fl_end();

    /* speed trials: the first bytes of the flash (the bitstream itself) at the careful rate, twice, and
       then at the clock divided by 4 and by 2 with every sample point; the hardware's CRC-16 compares */
    r.sweep = CFG >> 16 ? CFG >> 16 : 65536UL;
    r.ref[0] = fl_crc16(r.sweep);
    r.ref[1] = fl_crc16(r.sweep);
    for (h = 2; h >= 1; h--)
        for (s = 0; s < 6; s++) {
            u8 id[3];
            spi_set(0, 1, h, s);
            fl_id(id);
            r.ok[2 - h][s] = (id_ok(id) ? 1 : 0) | (fl_crc16(r.sweep) == r.ref[0] ? 2 : 0);
        }
    spi_set(0, 0, SAFE_H, 0);                    /* the pins are let go */
    r.count++;
    r.at = now();
}

static int answers(void) {
    const u8 *p = r.id[2];
    return !(p[0] == 0xFF && p[1] == 0xFF && p[2] == 0xFF) && !(p[0] == 0 && p[1] == 0 && p[2] == 0);
}
static int rom_head(void) { return be32(r.rom) == 0x4C495632UL; }               /* "LIV2" */
static int rom_tail(void) { return be32(r.rom_end) == 0x4C494445UL; }           /* "LIDE" */

static void rate(int h) {
    u32 khz = CLK_HZ / 1000 / (2 * h);
    put("clock / "); dec(2 * h); put(" ("); dec(khz / 1000); putch('.'); hexn((khz % 1000) / 100, 1);
    hexn((khz % 100) / 10, 1); put(" MHz)");
}

static void report(u32 n) {
    int i, h, s;
    put("\na7_0c_flash  report "); dec(n); put("  (readings of the flash so far: "); dec(r.count); put(", the last ");
    dec(us_since(r.at) / 1000000); put(" s ago)\n");
    put(" 1 identification   ");
    for (i = 0; i < 3; i++) { bytes(r.id[i], 3); put(i < 2 ? " / " : ""); }
    put(!answers() ? "   NO ANSWER\n" : id_ok(r.id[2]) ? "   W25Q256JV, as expected\n" : "   an answer, but not EF 40 19\n");
    put(" 2 status registers "); bytes(r.sr, 3);
    put(r.sr[2] & 1 ? "   ADDRESSES OF 4 BYTES: this test's read command does not fit\n" : "   addresses of 3 bytes\n");
    put(" 3 at $000000       "); bytes(r.head, 16); put("\n");
    put(" 4 at $100000       "); bytes(r.rom, 16); put("\n");
    put(" 5 at $107FFC       "); bytes(r.rom_end, 4); put("   CRC-32 of $100000-$107FFF: "); hex8(r.rom_crc); put("\n");
    put(" 6 lide.rom         ");
    if (rom_head() && rom_tail()) put(r.rom_crc == ROM_4012 ? "FOUND, Release-40.12\n" : "FOUND, not a release this test knows\n");
    else if (rom_head() || rom_tail()) put("DAMAGED: only one of LIV2 and LIDE is there\n");
    else put("not there\n");
    put(" 7 at $110000       "); bytes(r.pat, 16); put("\n");
    put(" 8 pattern          ");
    if (r.pat_state == 0) put("not there\n");
    else if (r.pat_state == 1) put("DAMAGED: the header is wrong\n");
    else {
        put("tag "); hex8(be32(r.pat + 12)); put(", "); dec(be32(r.pat + 8)); put(" bytes, CRC-32 written ");
        hex8(be32(r.pat + 16)); put(", read "); hex8(r.pat_crc); put(r.pat_state == 3 ? ": RIGHT\n" : ": WRONG\n");
    }
    put(" 9 careful rate     "); rate(SAFE_H); put(", "); dec(r.sweep); put(" bytes from $000000 twice: CRC-16 ");
    hexn(r.ref[0], 4); putch(' '); hexn(r.ref[1], 4); put(r.ref[0] == r.ref[1] ? "   the same\n" : "   DIFFERENT\n");
    for (h = 2; h >= 1; h--) {
        put(h == 2 ? "10 " : "11 "); rate(h); put(", sample point 0 to 5: ");
        for (s = 0; s < 6; s++) put(r.ok[2 - h][s] == 3 ? " ok" : r.ok[2 - h][s] == 1 ? " id" : " --");
        put("\n");
    }
    if (spi_blocked()) put("THE GUARD HAS REFUSED AN INSTRUCTION: a fault of this test, please report it\n");
    put("RESULT: ");
    if (!answers()) put("THE FLASH DOES NOT ANSWER\n");
    else {
        put("the flash is read.  lide.rom: ");
        put(rom_head() && rom_tail() ? (r.rom_crc == ROM_4012 ? "FOUND (Release-40.12)" : "FOUND (unknown release)") :
            rom_head() || rom_tail() ? "DAMAGED" : "not there");
        put(".  pattern: ");
        if (r.pat_state == 3) { put("RIGHT (tag "); hex8(be32(r.pat + 12)); put(")"); }
        else put(r.pat_state == 0 ? "not there" : "DAMAGED");
        put("\n");
    }
}

/* red: no answer.  green: steady with a right pattern, blinking with none.  red blinking: something is
   there but damaged.  blue: lide.rom found. */
static u32 leds(int half) {
    u32 l = 0;
    int damaged = r.pat_state == 1 || r.pat_state == 2 || (rom_head() != rom_tail());
    if (!answers()) return RED;
    if (rom_head() && rom_tail()) l |= BLUE;
    if (damaged) l |= half ? RED : 0;
    else if (r.pat_state == 3) l |= GREEN;
    else l |= half ? GREEN : 0;
    return l;
}

int main(void) {
    u32 n = 0;
    int k, fast = CFG & 1;
    put("\n\na7_0c_flash: bench test 0c, the configuration flash, read only\n");
    for (;;) {
        if (n % (fast ? 2 : 15) == 0) { LEDS = BLUE | GREEN | RED; measure(); LEDS = leds(1); }
        report(n++);
        for (k = 0; k < 4; k++) { LEDS = leds(k & 1); wait_ms(fast ? 1 : 500); }
    }
}
