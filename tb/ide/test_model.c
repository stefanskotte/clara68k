/*
 * test_model: the tests of the IDE board's reference model (ide_model.c), by a small ATA host written from
 * docs/IDE_SPEC.md.  Original work for the clean-room 68020 project.  The same host and the same cases are
 * meant to drive the RTL of row A12 later, with the model beside it.
 *
 * usage: test_model [seed]      prints one line a group and "PASS n checks" or "FAIL"; exit code 0 or 1
 */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "ide_model.h"

#define SECT 4096u                      /* the test card: 2 MB */
static uint8_t rom[IDE_ROM_SIZE], disk[SECT * 512], copy[SECT * 512];
static ide_model M;
static int checks, fails;
static const char *group = "";

static void check(int ok, const char *what, long a, long b)
{
    checks++;
    if (!ok) { fails++; if (fails <= 20) printf("  FAIL %s: %s (%lx, %lx)\n", group, what, a, b); }
}
#define CK(c, what)        check((c), what, 0, 0)
static void eq(long a, long b, const char *what) { check(a == b, what, a, b); }
#define EQ(a, b, what)     eq((long)(a), (long)(b), what)

static uint32_t rnd_s = 1;
static uint32_t rnd(void) { rnd_s = rnd_s * 1664525u + 1013904223u; return rnd_s >> 8; }

#define REG(n) (0x1000u + 0x200u * (n))
static uint8_t rb(int r) { return (uint8_t)ide_read(&M, REG(r), 1); }
static void wb(int r, uint8_t v) { ide_write(&M, REG(r), 1, v); }

/* The RESET line, as a host that wants the registers afterwards uses it: after RESET every read gives the ROM
   until the first write to a register (specification 2), so a byte is written to the second channel's device
   register, which holds nothing: the registers are there again and none of them has changed. */
static void reset_line(void) { ide_reset(&M); ide_write(&M, 0x2C00, 1, 0xE0); }

static int wait_idle(void)              /* BSY gone, within a bound */
{
    int i;
    for (i = 0; i < 1000; i++) if (!(rb(7) & IDE_BSY)) return 1;
    printf("  FAIL %s: BSY does not end\nFAIL: stopped after %d checks\n", group, checks);
    exit(1);
}

static void setup28(uint32_t lba, int n, uint8_t cmd)
{
    wb(6, (uint8_t)(0xE0 | ((lba >> 24) & 15))); wb(2, (uint8_t)n);
    wb(3, (uint8_t)lba); wb(4, (uint8_t)(lba >> 8)); wb(5, (uint8_t)(lba >> 16)); wb(1, 0); wb(7, cmd);
}
static void setup48(uint64_t lba, int n, uint8_t cmd)
{
    wb(6, 0xE0);
    wb(2, (uint8_t)(n >> 8)); wb(3, (uint8_t)(lba >> 24)); wb(4, (uint8_t)(lba >> 32)); wb(5, (uint8_t)(lba >> 40));
    wb(2, (uint8_t)n); wb(3, (uint8_t)lba); wb(4, (uint8_t)(lba >> 8)); wb(5, (uint8_t)(lba >> 16)); wb(1, 0); wb(7, cmd);
}

/* moves one DRQ block; how: 0 words, 1 long words, 2 a mix chosen at random */
static void block_in(uint8_t *d, int sectors, int how)
{
    int i = 0, n = sectors * 512;
    while (i < n) {
        int lng = how == 1 || (how == 2 && (rnd() & 1) && n - i >= 4);
        uint32_t v = ide_read(&M, 0x1000 + (rnd() % 127) * 4, lng ? 4 : 2);   /* anywhere in the register's 512 bytes */
        if (lng) { d[i] = (uint8_t)(v >> 24); d[i + 1] = (uint8_t)(v >> 16); d[i + 2] = (uint8_t)(v >> 8); d[i + 3] = (uint8_t)v; i += 4; }
        else { d[i] = (uint8_t)(v >> 8); d[i + 1] = (uint8_t)v; i += 2; }
    }
}
static void block_out(const uint8_t *d, int sectors, int how)
{
    int i = 0, n = sectors * 512;
    while (i < n) {
        int lng = how == 1 || (how == 2 && (rnd() & 1) && n - i >= 4);
        if (lng) { ide_write(&M, 0x1000 + (rnd() % 127) * 4, 4, ((uint32_t)d[i] << 24) | (d[i + 1] << 16) | (d[i + 2] << 8) | d[i + 3]); i += 4; }
        else { ide_write(&M, 0x1000 + (rnd() % 255) * 2, 2, (uint32_t)(d[i] << 8) | d[i + 1]); i += 2; }
    }
}

/* a whole read or write command by the host's rules; returns the final status */
static uint8_t xfer(int write, int ext, int multi, uint64_t lba, int n, uint8_t *d, int how)
{
    static const uint8_t op[2][2][2] = { { { 0x20, 0xC4 }, { 0x24, 0x29 } }, { { 0x30, 0xC5 }, { 0x34, 0x39 } } };
    int left = n ? n : (ext ? 65536 : 256), blk = multi ? M.mult : 1;
    uint8_t s;
    if (blk == 0) blk = 1;
    if (ext) setup48(lba, n, op[write][1][multi]); else setup28((uint32_t)lba, n, op[write][0][multi]);
    while (left > 0) {
        int k = left < blk ? left : blk;
        CK(wait_idle(), "BSY ends");
        s = rb(7);
        if (s & IDE_ERR) return s;
        EQ(s, IDE_DRDY | IDE_DSC | IDE_DRQ, "status with DRQ");
        if (!(s & IDE_DRQ)) return s;
        if (write) block_out(d, k, how); else block_in(d, k, how);
        d += k * 512; left -= k;
        if (left) CK(!(ide_read(&M, REG(7), 1) & IDE_DRQ) || M.busy_reads == 0, "no DRQ left over between blocks");
    }
    CK(wait_idle(), "BSY ends at the end");
    return rb(7);
}

static void fill(void)
{
    unsigned i;
    for (i = 0; i < sizeof disk; i++) disk[i] = (uint8_t)(rnd() >> 3);
    memcpy(copy, disk, sizeof disk);
}

static int fail_card(void *ctx, uint64_t lba, uint8_t *s, int write)
{
    (void)ctx;
    if (lba == 77) return 1;
    if (write) memcpy(disk + lba * 512, s, 512); else memcpy(s, disk + lba * 512, 512);
    return 0;
}

/* a card that takes a written sector and fails afterwards: sector 90 by its status, sector 95 by staying busy.
   Neither is stored. */
static int late_card(void *ctx, uint64_t lba, uint8_t *s, int write)
{
    if (write && lba == 90) return 2;
    if (write && lba == 95) return 3;
    return fail_card(ctx, lba, s, write);
}

/* a card too large to hold in memory: a sector's contents follow from its number, the written ones are kept */
#define BIGN 64
static struct { uint64_t lba; uint8_t d[512]; } big[BIGN];
static int bign;
static void big_pattern(uint64_t lba, uint8_t *s) { int i; for (i = 0; i < 512; i++) s[i] = (uint8_t)((lba >> (8 * (i & 7))) + i * 7); }
static int big_card(void *ctx, uint64_t lba, uint8_t *s, int write)
{
    int i;
    (void)ctx;
    for (i = 0; i < bign; i++) if (big[i].lba == lba) break;
    if (write) { if (i == bign) { if (bign == BIGN) return 1; big[bign++].lba = lba; } memcpy(big[i].d, s, 512); }
    else if (i < bign) memcpy(s, big[i].d, 512); else big_pattern(lba, s);
    return 0;
}

int main(int argc, char **argv)
{
    static uint8_t a[65536 / 64 * 512], b[65536 / 64 * 512];
    uint16_t id[256];
    unsigned i, o;
    uint8_t s;
    if (argc > 1) rnd_s = (uint32_t)strtoul(argv[1], 0, 0);
    for (i = 0; i < IDE_ROM_SIZE; i++) rom[i] = (uint8_t)(i * 13 + (i >> 8) + 1);
    fill();

    group = "the ROM and the addresses";
    ide_init(&M, rom, disk, SECT);
    for (o = 0; o < IDE_BOARD_SIZE; o += 1 + rnd() % 61) {
        int in_ide = (o & ~1u) >= 0x1000 && (o & ~1u) < 0x3000;
        if (o & 1) EQ(ide_read(&M, o, 1), rom[o >> 1], "a byte at an odd address is the ROM's, everywhere");
        else if (!in_ide) {
            EQ(ide_read(&M, o, 1), rom[o >> 1], "a byte at an even address outside the registers");
            EQ(ide_read(&M, o, 2), rom[o >> 1] * 0x101u, "a word of the ROM has the byte in both halves");
            ide_write(&M, o, 2, 0x1234);
            EQ(ide_read(&M, o, 1), rom[o >> 1], "the ROM cannot be written");
        } else {
            /* after RESET, before anything was written: the ROM is at the registers' addresses too */
            EQ(ide_read(&M, o, 1), rom[o >> 1], "after RESET a byte at an even address of the registers is the ROM's");
            EQ(ide_read(&M, o, 2), rom[o >> 1] * 0x101u, "after RESET a word at the registers' addresses is the ROM's");
            EQ(ide_read(&M, o, 4), rom[o >> 1] * 0x1010000u | rom[(o >> 1) + 1] * 0x101u, "after RESET a long word at the registers' addresses is the ROM's");
        }
    }
    EQ(M.reg_reads, 0, "no register was touched by reading the ROM");
    EQ(M.odd_access, 0, "no misaligned access was made");

    group = "the ROM until the first write to a register";
    /* what does not end it: reads; a write to the ROM's own addresses; a byte written at an odd address */
    ide_write(&M, 0x0FFE, 2, 0xE0E0); ide_write(&M, 0x3000, 2, 0xE0E0); ide_write(&M, 0xFFFC, 4, 0xE0E0E0E0u);
    ide_write(&M, REG(6) + 1, 1, 0xE0); ide_write(&M, 0x2C01, 1, 0xE0);
    EQ(ide_read(&M, REG(7), 1), rom[REG(7) >> 1], "still the ROM at the status register's address");
    EQ(ide_read(&M, 0x2000, 2), rom[0x1000] * 0x101u, "still the ROM at the second channel's addresses");
    CK(rom[REG(7) >> 1] != 0x50 && rom[REG(6) >> 1] != 0xE0 && rom[0x1000] != 0xff, "(the test ROM's bytes there are not what a register would show)");
    /* what ends it: the driver's first access, a byte written to the device register; the write itself is taken */
    wb(6, 0xE0);
    EQ(rb(7), 0x50, "after the first write to a register the status register is there");
    EQ(rb(6), 0xE0, "and the write was taken: the device register reads back");
    EQ(ide_read(&M, 0x2000, 1), 0xff, "the second channel is empty");
    EQ(ide_read(&M, 0x2E00, 4), 0xffffffffu, "the second channel is empty, long word");
    for (o = 0x1001; o < 0x3000; o += 0x1c6) EQ(ide_read(&M, o, 1), rom[o >> 1], "a byte at an odd address is still the ROM's");
    EQ(ide_read(&M, 0x0FFE, 2), rom[0x7FF] * 0x101u, "the ROM below the registers is still there");
    EQ(ide_read(&M, 0x3000, 4), rom[0x1800] * 0x1010000u | rom[0x1801] * 0x101u, "the ROM above them too");
    /* the RESET line brings the ROM back; a write to the second channel ends it as well, and changes no register */
    ide_reset(&M);
    EQ(ide_read(&M, REG(7), 1), rom[REG(7) >> 1], "RESET: the ROM again at the status register's address");
    EQ(ide_read(&M, 0x2C00, 2), rom[0x1600] * 0x101u, "RESET: the ROM again at the second channel's addresses");
    EQ(ide_read(&M, REG(0), 4), rom[0x800] * 0x1010000u | rom[0x801] * 0x101u, "RESET: the ROM again at the data register's address");
    ide_write(&M, 0x2C00, 1, 0xF0);
    EQ(rb(7), 0x50, "a write to the second channel's device register shows the registers");
    EQ(rb(6), 0, "and writes none of them");
    ide_reset(&M);
    ide_write(&M, REG(2), 2, 0x2A00);
    EQ(rb(2), 0x2A, "a word written to a register ends it too, and is taken");
    reset_line();

    group = "after reset";
    EQ(rb(7), 0x50, "status"); EQ(rb(1), 0x01, "error"); EQ(rb(2), 0x01, "count"); EQ(rb(3), 0x01, "LBA low");
    EQ(rb(4), 0, "LBA mid"); EQ(rb(5), 0, "LBA high"); EQ(rb(6), 0, "device");
    EQ(ide_read(&M, REG(0), 1), 0, "a byte of the data register without DRQ is zero");
    EQ(ide_read(&M, REG(7), 4), 0x50ff50ffu, "a long word read of the status register");
    EQ(ide_read(&M, REG(7) + 0x1fe, 1) | 1, 0x51, "a register repeats through its 512 bytes (the last word)");
    { int n = 0; for (i = 0; i < 8; i++) if (i != 6 && (rb((int)i) & 0xC0) != 0xC0) n++; CK(n > 0, "not a floating bus"); }

    group = "IDENTIFY DEVICE";
    wb(6, 0xE0); wb(7, 0xEC);
    CK(wait_idle(), "BSY ends"); EQ(rb(7), 0x58, "DRQ");
    for (i = 0; i < 256; i++) { uint32_t w = ide_read(&M, REG(0), 2); id[i] = (uint16_t)((w >> 8) | (w << 8)); }
    EQ(rb(7), 0x50, "DRQ gone after 256 words");
    EQ(id[47], 0x8004, "word 47"); EQ(id[49] & 0x0200, 0x0200, "LBA"); EQ(id[60] | (id[61] << 16), SECT, "words 60, 61");
    CK(id[1] && id[3] == 16 && id[6] == 63, "words 1, 3, 6 are not zero"); EQ(id[83] & 0x0400, 0x0400, "word 83 bit 10");
    EQ(id[100], SECT, "word 100"); EQ(id[27], ('B' << 8) | 'a', "the name's first two letters");
    EQ(id[59], 0, "word 59 before SET MULTIPLE MODE");

    group = "SET MULTIPLE MODE";
    xfer(0, 0, 1, 0, 1, a, 0); EQ(rb(7), 0x51, "READ MULTIPLE before it is aborted"); EQ(rb(1), IDE_E_ABRT, "ABRT");
    wb(2, 3); wb(7, 0xC6); CK(wait_idle(), "BSY ends"); EQ(rb(7), 0x51, "3 is refused");
    wb(2, 8); wb(7, 0xC6); CK(wait_idle(), "BSY ends"); EQ(rb(7), 0x51, "8 is refused (the buffer holds 4)");
    wb(2, 4); wb(7, 0xC6); CK(wait_idle(), "BSY ends"); EQ(rb(7), 0x50, "4 is taken"); EQ(M.mult, 4, "block of 4");
    wb(7, 0xEC); wait_idle(); for (i = 0; i < 256; i++) { uint32_t w = ide_read(&M, REG(0), 2); id[i] = (uint16_t)((w >> 8) | (w << 8)); }
    EQ(id[59], 0x0104, "word 59 after it");

    group = "reads and writes";
    for (i = 0; i < 400; i++) {
        int wr = rnd() & 1, ext = rnd() & 1, multi = rnd() & 1, how = (int)(rnd() % 3);
        int n = (rnd() % 8) ? 1 + (int)(rnd() % 9) : (int)(rnd() % 300);
        uint32_t lba;
        if (!ext && n > 255) n = 0;
        if (rnd() % 16 == 0) n = 0;
        { unsigned real = n ? (unsigned)n : (ext ? 65536u : 256u); if (real > SECT) { n = 5; real = 5; } lba = rnd() % (SECT - real + 1);
          if (wr) { unsigned k; for (k = 0; k < real * 512; k++) a[k] = (uint8_t)rnd(); }
          M.busy_reads = (int)(rnd() % 4);
          s = xfer(wr, ext, multi, lba, n, a, how);
          EQ(s, 0x50, "final status");
          if (wr) memcpy(copy + lba * 512, a, real * 512);
          else CK(memcmp(a, copy + lba * 512, real * 512) == 0, "the data read");
        }
    }
    CK(memcmp(disk, copy, sizeof disk) == 0, "the card after all writes");
    M.busy_reads = 0;
    EQ(M.odd_access, 0, "no misaligned access was made");

    group = "limits and errors";
    s = xfer(0, 0, 0, SECT - 1, 2, a, 0); EQ(s, 0x51, "a read over the end"); EQ(rb(1), IDE_E_IDNF, "IDNF");
    s = xfer(0, 0, 0, SECT - 2, 2, a, 0); EQ(s, 0x50, "a read up to the end");
    s = xfer(1, 1, 1, SECT, 1, a, 0); EQ(s, 0x51, "a write behind the end");
    wb(6, 0xA0); wb(2, 1); wb(3, 1); wb(4, 0); wb(5, 0); wb(7, 0x20); wait_idle(); EQ(rb(7), 0x51, "cylinder, head and sector addressing is refused");
    wb(6, 0xE0);
    { static const uint8_t okc[] = { 0x10, 0x70, 0x91, 0xE0, 0xE1, 0xE2, 0xE3, 0xE5, 0xE6, 0xE7, 0xEA, 0x40, 0x41, 0x42 };
      static const uint8_t bad[] = { 0x00, 0x08, 0xA0, 0xA1, 0xC8, 0xCA, 0x25, 0x35, 0xB0, 0xF5, 0xEC ^ 0xFF };
      for (i = 0; i < sizeof okc; i++) { wb(2, 1); wb(3, 0); wb(4, 0); wb(5, 0); wb(7, okc[i]); wait_idle(); EQ(rb(7), 0x50, "a command that does nothing"); }
      for (i = 0; i < sizeof bad; i++) { wb(7, bad[i]); wait_idle(); EQ(rb(7), 0x51, "an unknown command"); EQ(rb(1), IDE_E_ABRT, "ABRT"); EQ(M.aborted[bad[i]], 1, "counted"); }
    }
    wb(1, 3); wb(2, 0x0C); wb(7, 0xEF); wait_idle(); EQ(rb(7), 0x50, "SET FEATURES, PIO mode 4");
    wb(1, 3); wb(2, 0x22); wb(7, 0xEF); wait_idle(); EQ(rb(7), 0x51, "SET FEATURES, a DMA mode");
    wb(7, 0x90); wait_idle(); EQ(rb(1), 0x01, "EXECUTE DEVICE DIAGNOSTIC"); EQ(rb(2), 1, "the signature");
    setup28(5, 1, 0x20); wait_idle(); wb(7, 0xEC); EQ(rb(7), 0x58, "a command written at DRQ is ignored"); block_in(a, 1, 0);
    CK(memcmp(a, copy + 5 * 512, 512) == 0, "and the read goes on");
    M.card = fail_card;
    wb(2, 4); wb(7, 0xC6); wait_idle();
    s = xfer(0, 0, 1, 72, 8, a, 0); EQ(s, 0x51, "a card error in a read"); EQ(rb(1), IDE_E_UNC, "UNC");
    s = xfer(0, 0, 1, 72, 4, a, 0); EQ(s, 0x50, "the sectors before it read");
    s = xfer(1, 0, 1, 76, 4, a, 0); EQ(s & (IDE_ERR | IDE_DF), IDE_ERR | IDE_DF, "a card error in a write");
    setup28(1, 1, 0x20); wait_idle(); EQ(rb(7), 0x58, "the next command clears the error"); block_in(a, 1, 0);

    group = "a write the card takes and then fails";      /* (specification 4 and 7: the card's status after a write) */
    M.card = late_card;
    memcpy(copy, disk, sizeof disk);                      /* (the group before left sector 76 written) */
    for (i = 0; i < 12 * 512; i++) a[i] = (uint8_t)rnd();
    s = xfer(1, 0, 1, 88, 4, a, 0); EQ(s, 0x71, "one sector of a block of four: DF and ERR when the command ends"); EQ(rb(1), IDE_E_ABRT, "ABRT");
    memcpy(copy + 88 * 512, a, 2 * 512); memcpy(copy + 91 * 512, a + 3 * 512, 512);
    CK(memcmp(disk, copy, sizeof disk) == 0, "the sectors around it are on the card");
    setup28(1, 1, 0x20); wait_idle(); EQ(rb(7), 0x58, "the next command clears it"); block_in(b, 1, 0);
    CK(wait_idle(), "BSY ends"); EQ(rb(7), 0x50, "and ends good");
    s = xfer(1, 0, 1, 100, 4, a, 2); EQ(s, 0x50, "a good write after it is good"); memcpy(copy + 100 * 512, a, 4 * 512);
    s = xfer(1, 0, 1, 83, 12, a, 2); EQ(s, 0x71, "in the second of three blocks: the command goes on, the error comes at its end"); EQ(rb(1), IDE_E_ABRT, "ABRT");
    memcpy(copy + 83 * 512, a, 7 * 512); memcpy(copy + 91 * 512, a + 8 * 512, 4 * 512);
    CK(memcmp(disk, copy, sizeof disk) == 0, "all its other sectors are on the card");
    s = xfer(1, 0, 0, 90, 1, a, 0); EQ(s, 0x71, "WRITE SECTORS of that sector alone");
    s = xfer(1, 1, 0, 89, 3, a, 1); EQ(s, 0x71, "the middle one of three blocks of one sector");
    memcpy(copy + 89 * 512, a, 512); memcpy(copy + 91 * 512, a + 2 * 512, 512);
    s = xfer(1, 1, 1, 94, 3, a, 0); EQ(s, 0x71, "a card that stays busy after the write"); EQ(rb(1), IDE_E_ABRT, "ABRT");
    memcpy(copy + 94 * 512, a, 512); memcpy(copy + 96 * 512, a + 2 * 512, 512);
    s = xfer(1, 0, 1, 96, 5, a, 0); EQ(s, 0x50, "and the write after that is good"); memcpy(copy + 96 * 512, a, 5 * 512);
    setup28(90, 8, 0xC5); wait_idle(); block_out(a, 4, 0); CK(wait_idle(), "BSY ends");
    EQ(rb(7), 0x58, "the second block is asked for: no error is shown yet");
    reset_line(); EQ(rb(7), 0x50, "RESET drops the command and its error");
    memcpy(copy + 91 * 512, a + 512, 3 * 512);
    s = xfer(1, 0, 0, 60, 2, a, 0); EQ(s, 0x50, "a write after the RESET is good"); memcpy(copy + 60 * 512, a, 2 * 512);
    CK(memcmp(disk, copy, sizeof disk) == 0, "the card after these writes");

    group = "drive 1, the RESET line, no card";
    ide_init(&M, rom, disk, SECT);
    wb(6, 0xF0);
    EQ(rb(7), 0x01, "drive 1: status"); EQ(rb(1), 0x04, "drive 1: error"); EQ(rb(2), 0, "drive 1: count"); EQ(rb(6), 0xF0, "device reads back");
    wb(7, 0xEC); EQ(rb(7), 0x01, "drive 1: a command changes nothing"); EQ(rb(5), 0, "drive 1: no ATAPI signature");
    EQ(ide_read(&M, REG(0), 2), 0, "drive 1: no data");
    wb(6, 0xE0); EQ(rb(7), 0x50, "drive 0 again");
    setup28(9, 1, 0x30); EQ(rb(7), 0x58, "a write waits for data"); reset_line();
    EQ(rb(7), 0x50, "RESET ends a command"); EQ(rb(3), 1, "the signature"); EQ(M.mult, 0, "the block size is forgotten");
    CK(memcmp(disk + 9 * 512, copy + 9 * 512, 512) == 0, "nothing was written");
    /* RESET inside a command of several blocks: the card's stream is open then, and must be closed */
    setup28(20, 3, 0x20); wait_idle(); block_in(a, 1, 0); reset_line();
    EQ(rb(7), 0x50, "RESET inside a read of several blocks");
    s = xfer(0, 0, 0, 30, 2, a, 0); EQ(s, 0x50, "a read after it"); CK(memcmp(a, copy + 30 * 512, 1024) == 0, "its data");
    for (i = 0; i < 1024; i++) b[i] = (uint8_t)rnd();
    setup28(40, 3, 0x30); wait_idle(); block_out(b, 1, 0); wait_idle(); reset_line();
    EQ(rb(7), 0x50, "RESET inside a write of several blocks");
    CK(memcmp(disk + 40 * 512, b, 512) == 0, "the block before it is on the card");
    CK(memcmp(disk + 41 * 512, copy + 41 * 512, 512) == 0, "the next one is not");
    s = xfer(1, 0, 0, 41, 1, b + 512, 0); EQ(s, 0x50, "a write after it"); CK(memcmp(disk + 40 * 512, b, 1024) == 0, "its data");
    memcpy(copy + 40 * 512, b, 1024);
#ifndef IDE_RTL                        /* (the RTL's card starts in its own time: tb_ide.cpp checks this at every power-up) */
    M.init_left = 3; wb(7, 0xEC);
    EQ(rb(7), 0x80, "BSY while the card starts"); EQ(rb(2), 1, "the signature meanwhile"); rb(7); rb(7); EQ(rb(7), 0x50, "then ready, the command was ignored");
#endif
    ide_init(&M, rom, NULL, 0);
    for (i = 0; i < 8; i++) { wb(6, (uint8_t)(i & 1 ? 0xF0 : 0xE0)); EQ(rb((int)i), 0xff, "no card: every register reads $FF"); }
    wb(7, 0xEC); EQ(rb(7), 0xff, "no card: a command changes nothing"); EQ(ide_read(&M, REG(0), 4), 0xffffffffu, "no card: data");
    EQ(ide_read(&M, 0x2001, 1), rom[0x1000], "no card: the ROM is there");

    group = "a card of 256 GB";
    ide_init(&M, rom, disk, (uint64_t)1 << 29); M.card = big_card;
    ide_identify(&M, id);
    EQ(id[60] | ((uint32_t)id[61] << 16), 0x0fffffff, "words 60, 61 at their limit"); EQ(id[101], 0x2000, "word 101"); EQ(id[1], 16383, "word 1");
    wb(6, 0xE0); wb(2, 4); wb(7, 0xC6); wait_idle();
    for (i = 0; i < 8; i++) {
        uint64_t lba = ((uint64_t)1 << 28) + (uint64_t)(rnd() % 100 + 100 * i) * 100000 + i;    /* (no two rounds near each other) */
        unsigned k; for (k = 0; k < 6 * 512; k++) a[k] = (uint8_t)rnd();
        s = xfer(1, 1, 1, lba, 6, a, 2); EQ(s, 0x50, "a write above 128 GB");
        s = xfer(0, 1, 1, lba - 1, 8, b, 2); EQ(s, 0x50, "a read above 128 GB");
        CK(memcmp(b + 512, a, 6 * 512) == 0, "the data written");
        big_pattern(lba - 1, a); CK(memcmp(b, a, 512) == 0, "the sector before it");
    }
    s = xfer(0, 0, 0, 0x0ffffff0, 1, a, 0); EQ(s, 0x50, "a 28-bit read near its limit");
#ifndef IDE_RTL                        /* (a switch of the model alone) */
    M.lba48 = 0; s = xfer(0, 1, 0, 0, 1, a, 0); EQ(s, 0x51, "without the 48-bit commands they are refused");
#endif

    if (fails) { printf("FAIL: %d of %d checks\n", fails, checks); return 1; }
    printf("PASS %d checks\n", checks);
    return 0;
}
