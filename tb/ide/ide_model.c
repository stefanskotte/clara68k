/*
 * ide_model: see ide_model.h and docs/IDE_SPEC.md.  Original work for the clean-room 68020 project.
 *
 * IDE_MUTANT (a number, at compile time) puts one deliberate fault into the model; the tests must find
 * each of them (make -C tb/ide mutants).
 */
#include <string.h>
#include "ide_model.h"

#ifndef IDE_MUTANT
#define IDE_MUTANT 0
#endif
#define MUT(n) (IDE_MUTANT == (n))

static int mem_card(void *ctx, uint64_t lba, uint8_t *sector, int write)
{
    uint8_t *d = (uint8_t *)ctx + lba * 512;
    if (write) memcpy(d, sector, 512); else memcpy(sector, d, 512);
    return 0;
}

static void signature(ide_model *m)
{
    m->error = 0x01; m->cnt = 0x01; m->lba[0] = 0x01; m->lba[1] = 0; m->lba[2] = 0; m->dev = 0;
    m->cnt_p = 0; m->lba_p[0] = m->lba_p[1] = m->lba_p[2] = 0; m->feat = 0;
}

void ide_reset(ide_model *m)
{
    signature(m);
    m->status = IDE_DRDY | IDE_DSC;
    m->phase = 0; m->pend = 0; m->busy = 0; m->bpos = m->blen = 0; m->left = 0; m->mult = 0; m->cmd = 0; m->late = 0;
    if (!MUT(27)) m->rom_all = 1;                            /* the ROM answers every read again (specification 2) */
}

void ide_init(ide_model *m, const uint8_t *rom, uint8_t *disk, uint64_t sectors)
{
    memset(m, 0, sizeof *m);
    m->rom = rom; m->present = disk != NULL; m->sectors = sectors;
    m->card = mem_card; m->card_ctx = disk;
    m->max_mult = 4; m->lba48 = 1;
    m->rom_all = 1;
    ide_reset(m);
}

static void put_str(uint16_t *w, int n, const char *s)
{
    for (int i = 0; i < n; i++) {
        char a = *s ? *s++ : ' ', b = *s ? *s++ : ' ';
        w[i] = (uint16_t)(((uint8_t)a << 8) | (uint8_t)b);
    }
}

void ide_identify(const ide_model *m, uint16_t w[256])
{
    uint64_t cyl = m->sectors / 1008;
    uint32_t l28 = m->sectors > 0x0fffffffu ? 0x0fffffffu : (uint32_t)m->sectors, chs;
    memset(w, 0, 512);
    if (cyl > 16383) cyl = 16383;
    if (cyl == 0) cyl = 1;
    chs = (uint32_t)cyl * 1008;
    w[0] = 0x0040;
    w[1] = (uint16_t)cyl; w[3] = 16; w[6] = 63;
    put_str(w + 10, 10, "B64SD001");
    put_str(w + 23, 4, "1.0");
    put_str(w + 27, 20, "Base64 SD card");
    w[47] = (uint16_t)(0x8000 | m->max_mult);
    w[49] = 0x0200;
    w[53] = 0x0001;
    w[54] = (uint16_t)cyl; w[55] = 16; w[56] = 63;
    w[57] = (uint16_t)chs; w[58] = (uint16_t)(chs >> 16);
    w[59] = m->mult ? (uint16_t)(0x0100 | m->mult) : 0;
    w[60] = (uint16_t)l28; w[61] = (uint16_t)(l28 >> 16);
    if (MUT(8)) { uint16_t t = w[60]; w[60] = w[61]; w[61] = t; }
    w[80] = m->lba48 ? 0x0040 : 0x0010;
    w[83] = (uint16_t)(0x4000 | (m->lba48 ? 0x0400 : 0));
    w[84] = 0x4000;
    w[86] = m->lba48 ? 0x0400 : 0;
    w[87] = 0x4000;
    if (m->lba48) {
        w[100] = (uint16_t)m->sectors; w[101] = (uint16_t)(m->sectors >> 16);
        w[102] = (uint16_t)(m->sectors >> 32); w[103] = (uint16_t)(m->sectors >> 48);
    }
}

/* the end of a BSY time: what the hardware does when the card has answered */
static void finish(ide_model *m);

static void after_busy(ide_model *m, int pend)
{
    m->pend = pend; m->phase = 0;
    m->status = IDE_BSY;
    if (MUT(12)) m->status |= IDE_DRQ;
    m->busy = m->busy_reads;
    if (m->busy == 0) finish(m);
}

static void done(ide_model *m, uint8_t status, uint8_t error)
{
    m->pend_status = status; m->pend_error = error;
    after_busy(m, 4);
}

static void ok(ide_model *m)   { done(m, IDE_DRDY | IDE_DSC, 0); }
static void fail(ide_model *m, uint8_t e) { m->aborted[m->cmd]++; done(m, IDE_DRDY | IDE_DSC | IDE_ERR, e); }

static int block_len(const ide_model *m) { return m->left < (uint32_t)m->blk ? (int)m->left : m->blk; }

static void finish(ide_model *m)
{
    int p = m->pend, n, i, k;
    uint8_t s[512];
    m->pend = 0;
    switch (p) {
    case 1:                                    /* fetch a block from the card, then DRQ */
        n = block_len(m);
        for (i = 0; i < n; i++) {
            if (m->card(m->card_ctx, m->cur + i, s, 0)) {
                m->status = IDE_DRDY | IDE_DSC | IDE_ERR; m->error = IDE_E_UNC; m->left = 0; return;
            }
            for (k = 0; k < 256; k++)
                m->buf[i * 256 + k] = MUT(1) ? (uint16_t)(s[2 * k] | (s[2 * k + 1] << 8))
                                             : (uint16_t)((s[2 * k] << 8) | s[2 * k + 1]);
        }
        m->bpos = 0; m->blen = n * 256; m->phase = 1;
        m->status = IDE_DRDY | IDE_DSC | IDE_DRQ;
        break;
    case 2:                                    /* ready for a block from the host */
        m->bpos = 0; m->blen = block_len(m) * 256; m->phase = 2;
        m->status = IDE_DRDY | IDE_DSC | IDE_DRQ;
        break;
    case 3:                                    /* the block goes to the card */
        n = m->blen / 256;
        for (i = 0; i < n; i++) {
            for (k = 0; k < 256; k++) { s[2 * k] = (uint8_t)(m->buf[i * 256 + k] >> 8); s[2 * k + 1] = (uint8_t)m->buf[i * 256 + k]; }
            int r = m->card(m->card_ctx, m->cur + i, s, 1);
            if (r == 1) {
                m->status = IDE_DRDY | IDE_DF | IDE_DSC | IDE_ERR; m->error = IDE_E_ABRT; m->left = 0; return;
            }
            if (r) m->late = 1;                /* taken, and failed afterwards: the card says so at the end */
        }
        m->left -= n; m->cur += n;
        if (m->left) after_busy(m, 2);
        else if ((m->late && !MUT(21)) || MUT(22)) { m->status = IDE_DRDY | IDE_DF | IDE_DSC | IDE_ERR; m->error = IDE_E_ABRT; }
        else m->status = IDE_DRDY | IDE_DSC;
        break;
    case 5:
        m->phase = 1; m->status = IDE_DRDY | IDE_DSC | IDE_DRQ;
        break;
    case 4:
        m->status = m->pend_status;
        if (m->pend_status & IDE_ERR) m->error = m->pend_error;
        break;
    }
}

/* a read or write command: the range, the block size, the first block */
static void rw(ide_model *m, int write, int ext, int verify, int blk)
{
    uint64_t lba; uint32_t n;
    if (!(m->dev & 0x40) || blk == 0 || (ext && !m->lba48)) { fail(m, IDE_E_ABRT); return; }
    if (ext) {
        lba = ((uint64_t)m->lba_p[2] << 40) | ((uint64_t)m->lba_p[1] << 32) | ((uint64_t)m->lba_p[0] << 24)
            | ((uint32_t)m->lba[2] << 16) | (m->lba[1] << 8) | m->lba[0];
        if (MUT(9)) lba &= 0xffffff;
        n = ((uint32_t)m->cnt_p << 8) | m->cnt; if (n == 0) n = 65536;
    } else {
        lba = ((uint32_t)(m->dev & 0x0f) << 24) | ((uint32_t)m->lba[2] << 16) | (m->lba[1] << 8) | m->lba[0];
        n = m->cnt; if (n == 0) n = MUT(5) ? 1 : 256;
    }
    if (lba + n > m->sectors + (MUT(10) ? 1 : 0)) { fail(m, IDE_E_IDNF); return; }
    if (verify) { ok(m); return; }
    m->cur = lba; m->left = n; m->blk = blk; m->late = 0;
    after_busy(m, write ? 2 : 1);
}

static void command(ide_model *m, uint8_t c)
{
    m->cmd = c; m->cmds[c]++;
    m->error = 0;
    switch (c) {
    case 0xEC:                                  /* IDENTIFY DEVICE */
        {
            uint16_t w[256]; int k;
            ide_identify(m, w);
            for (k = 0; k < 256; k++) m->buf[k] = (uint16_t)((w[k] << 8) | (w[k] >> 8));
            m->left = 0; m->blk = 1; m->bpos = 0; m->blen = 256;
            after_busy(m, 5);                   /* the block is in the buffer already: DRQ when BSY ends */
        }
        break;
    case 0xC6:                                  /* SET MULTIPLE MODE */
        if (m->cnt == 0 || ((m->cnt & (m->cnt - 1)) == 0 && m->cnt <= m->max_mult)) { m->mult = m->cnt; ok(m); }
        else fail(m, IDE_E_ABRT);
        break;
    case 0x20: case 0x21: rw(m, 0, 0, 0, 1); break;
    case 0x30: case 0x31: rw(m, 1, 0, 0, 1); break;
    case 0xC4: rw(m, 0, 0, 0, MUT(7) ? (m->mult ? 1 : 0) : m->mult); break;
    case 0xC5: rw(m, 1, 0, 0, m->mult); break;
    case 0x24: rw(m, 0, 1, 0, 1); break;
    case 0x34: rw(m, 1, 1, 0, 1); break;
    case 0x29: rw(m, 0, 1, 0, m->mult); break;
    case 0x39: rw(m, 1, 1, 0, m->mult); break;
    case 0x40: case 0x41: rw(m, 0, 0, 1, 1); break;
    case 0x42: rw(m, 0, 1, 1, 1); break;
    case 0xEF:                                  /* SET FEATURES: only "set transfer mode" to a PIO mode */
        if (m->feat == 0x03 && (m->cnt <= 0x01 || (m->cnt >= 0x08 && m->cnt <= 0x0C))) ok(m);
        else fail(m, IDE_E_ABRT);
        break;
    case 0xE5: m->cnt = 0xFF; ok(m); break;     /* CHECK POWER MODE: active */
    case 0x90: signature(m); ok(m); break;   /* EXECUTE DEVICE DIAGNOSTIC */
    case 0x10: case 0x70: case 0x91:            /* RECALIBRATE, SEEK, INITIALIZE DEVICE PARAMETERS */
    case 0xE0: case 0xE1: case 0xE2: case 0xE3: case 0xE6:   /* the power commands */
    case 0xE7: case 0xEA:                       /* FLUSH CACHE, FLUSH CACHE EXT */
        if (c == 0xEA && !m->lba48) fail(m, IDE_E_ABRT); else ok(m);
        break;
    default: fail(m, IDE_E_ABRT); break;
    }
}

static uint8_t status_read(ide_model *m)
{
    uint8_t s;
    if (m->init_left > 0) { m->init_left--; return IDE_BSY; }
    s = m->status;
    if (s & IDE_BSY) {
        if (m->busy > 0) m->busy--;
        if (m->busy == 0) finish(m);
    }
    return s;
}

static uint16_t data_read(ide_model *m)
{
    uint16_t w;
    if (m->phase != 1) return 0;
    w = m->buf[m->bpos++]; m->data_words++;
    if (m->bpos == m->blen) {
        int n = m->blen / 256;
        m->phase = 0;
        if (m->left) { m->left -= n; m->cur += n; }
        if (MUT(3)) { m->phase = 1; m->bpos = 0; return w; }
        if (m->left) after_busy(m, 1);
        else m->status = IDE_DRDY | IDE_DSC;
    }
    return w;
}

static void data_write(ide_model *m, uint16_t w)
{
    if (m->phase != 2) return;
    m->buf[m->bpos++] = w; m->data_words++;
    if (m->bpos == m->blen || (MUT(11) && m->bpos == 256)) after_busy(m, 3);
}

/* one aligned word of the board; `lanes` 2: upper byte only, 1: lower byte only, 3: both */
static uint16_t word_read(ide_model *m, uint32_t o, int lanes)
{
    int reg; uint8_t b;
    o &= IDE_BOARD_SIZE - 2;
    if (lanes == 1 && !MUT(4)) { m->rom_reads++; return m->rom[o >> 1]; }
    if (o < 0x1000 || o >= 0x3000) { m->rom_reads++; return (uint16_t)(m->rom[o >> 1] * 0x0101); }
    /* from RESET until the first write to a register the ROM is here too: lide.rom's loader reads the driver at
       even addresses from $2000 on (the boot vector is not 1 or $0100) */
    if (m->rom_all && !MUT(25)) { m->rom_reads++; m->rom_even++; return (uint16_t)(m->rom[o >> 1] * 0x0101); }
    if (o >= 0x2000) return 0xffff;                          /* the second channel: nothing there */
    m->reg_reads++;
    if (!m->present && m->init_left == 0) return 0xffff;     /* no card: nothing there */
    reg = (o >> 9) & 7;
    if (reg == 6) return (uint16_t)((m->dev << 8) | 0xff);
    if ((m->dev & 0x10) && !MUT(6)) {                        /* drive 1 is selected: there is none */
        b = reg == 7 ? IDE_ERR : reg == 1 ? IDE_E_ABRT : 0;
        return reg == 0 ? 0 : (uint16_t)((b << 8) | 0xff);
    }
    switch (reg) {
    case 0: return data_read(m);
    case 1: b = m->error; break;
    case 2: b = m->cnt; break;
    case 3: b = m->lba[0]; break;
    case 4: b = m->lba[1]; break;
    case 5: b = m->lba[2]; break;
    default: b = status_read(m); break;
    }
    return (uint16_t)((b << 8) | 0xff);
}

static void word_write(ide_model *m, uint32_t o, int lanes, uint16_t w)
{
    int reg; uint8_t b = (uint8_t)(w >> 8);
    o &= IDE_BOARD_SIZE - 2;
    if (lanes == 1 || o < 0x1000 || o >= 0x3000) return;     /* the ROM, an odd byte */
    if (!MUT(26)) m->rom_all = 0;                            /* the first write to a register of either channel: the registers from now on */
    if (o >= 0x2000) return;                                 /* the second channel: nothing there */
    m->reg_writes++;
    reg = (o >> 9) & 7;
    switch (reg) {
    case 0: if (m->present && !(m->dev & 0x10)) data_write(m, w); break;
    case 1: m->feat = b; break;
    case 2: m->cnt_p = m->cnt; m->cnt = b; break;
    case 3: m->lba_p[0] = m->lba[0]; m->lba[0] = b; break;
    case 4: m->lba_p[1] = m->lba[1]; m->lba[1] = b; break;
    case 5: m->lba_p[2] = m->lba[2]; m->lba[2] = b; break;
    case 6: m->dev = b; break;
    case 7:
        if (m->present && m->init_left == 0 && !(m->dev & 0x10) && !(m->status & (IDE_BSY | IDE_DRQ))) command(m, b);
        break;
    }
}

uint32_t ide_read(ide_model *m, uint32_t offs, int size)
{
    uint16_t w;
    if (size == 1) {
        w = word_read(m, offs, (offs & 1) ? 1 : 2);
        return (offs & 1) ? (w & 0xff) : (w >> 8);
    }
    if (offs & 1) {                                           /* not done by the driver: the covering words */
        uint32_t v = 0; int i;
        m->odd_access++;
        for (i = 0; i < size; i++) v = (v << 8) | ide_read(m, offs + i, 1);
        return v;
    }
    w = word_read(m, offs, 3);
    if (size == 2) return w;
    if (MUT(2)) return ((uint32_t)w << 16) | w;
    return ((uint32_t)w << 16) | word_read(m, offs + 2, 3);
}

void ide_write(ide_model *m, uint32_t offs, int size, uint32_t data)
{
    if (size == 1) { word_write(m, offs, (offs & 1) ? 1 : 2, (uint16_t)((data << 8) | 0xff)); return; }
    if (offs & 1) {
        int i;
        m->odd_access++;
        for (i = 0; i < size; i++) ide_write(m, offs + i, 1, (data >> (8 * (size - 1 - i))) & 0xff);
        return;
    }
    if (size == 2) { word_write(m, offs, 3, (uint16_t)data); return; }
    word_write(m, offs, 3, (uint16_t)(data >> 16));
    word_write(m, offs + 2, 3, (uint16_t)data);
}
