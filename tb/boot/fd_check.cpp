// fd_check.cpp -- a check of the floppy model of boot_model.h by itself (session A7-guru): every track of a
// disk image is read through the model's own disk DMA (word sync, $4489, 6,814 words, as trackdisk.device of
// Kickstart 3.1 was seen to ask for) from three places of the turn, and the words in Chip RAM are decoded by
// a decoder written separately from the encoder: the sync words, each sector's header and its checksum, the
// data's checksum and the data, which must be the image's.  Written from scratch for this project, from the
// documented track format of AmigaDOS (11 sectors of 1,088 MFM bytes; odd bits, then even bits).
//   fd_check IMAGE.adf      exit status 0: 160 tracks, 11 sectors each, from every start
#include "boot_model.h"
#include <cstdio>
static uint32_t L(const std::vector<uint8_t> &c, size_t a) { return (uint32_t)c[a] << 24 | c[a + 1] << 16 | c[a + 2] << 8 | c[a + 3]; }
static uint32_t dec(const std::vector<uint8_t> &c, size_t a, size_t gap) { return (L(c, a) & 0x55555555u) << 1 | (L(c, a + gap) & 0x55555555u); }
int main(int argc, char **argv) {
    if (argc < 2) { fprintf(stderr, "usage: fd_check IMAGE.adf\n"); return 2; }
    BootAmiga m;
    m.chip_size = 512 * 1024; m.init(1);
    if (!m.load_adf(argv[1])) { fprintf(stderr, "%s: not a disk image of 901,120 bytes\n", argv[1]); return 2; }
    long bad = 0, reads = 0; const uint32_t BUF = 0x2582; const int WORDS = 6814;
    for (int tn = 0; tn < 160; tn++) for (int st = 0; st < 3; st++) {
        m.fd_motor = true; m.fd_cyl = tn / 2; m.fd_prb = (uint8_t)(0xFF & ~8 & ~((tn & 1) ? 4 : 0));
        m.fd_bit = 1; m.fd_div = 0; m.fd_pos = (long)(st * 33331L + tn * 977L) % BootAmiga::TRK_BITS;
        m.fd_sh = 0; m.fd_n = 0; m.fd_weq = false;
        m.adkcon = 0x1500; m.dmacon = 0x0210; m.dsksync = 0x4489; m.dskpt = BUF;
        for (uint32_t a = BUF; a < BUF + 2 * WORDS; a++) m.chip[a] = 0x77;
        m.dsklen_wr(0, 0); m.dsklen_wr(0, 0x8000 | WORDS); m.dsklen_wr(0, 0x8000 | WORDS);
        long n = 0;
        while (m.fd_dma && n < 4 * BootAmiga::TRK_BITS) { m.disk_tick(0); n++; }
        reads++;
        if (m.fd_dma) { printf("track %d start %d: the transfer did not end\n", tn, st); bad++; continue; }
        // decode: a sector is a sync word (or two) followed by something else
        bool seen[11] = {false}; int found = 0;
        for (size_t a = BUF; a + 2 * 540 <= BUF + 2 * (size_t)WORDS; a += 2) {
            bool sync = m.chip[a] == 0x44 && m.chip[a + 1] == 0x89, next = m.chip[a + 2] == 0x44 && m.chip[a + 3] == 0x89;
            if (!(a == BUF && !sync) && !(sync && !next)) continue;
            size_t h = (a == BUF && !sync) ? a : a + 2;
            uint32_t info = dec(m.chip, h, 4), ck = 0;
            for (int i = 0; i < 10; i++) ck ^= L(m.chip, h + 4 * i) & 0x55555555u;
            uint32_t hck = dec(m.chip, h + 40, 4), dck = dec(m.chip, h + 48, 4), ck2 = 0;
            for (int i = 0; i < 256; i++) ck2 ^= L(m.chip, h + 56 + 4 * i) & 0x55555555u;
            int sec = (info >> 8) & 0xFF;
            if ((info >> 24) != 0xFF || ((info >> 16) & 0xFF) != (uint32_t)tn || sec > 10 || (int)(info & 0xFF) != 11 - sec || ck != hck || ck2 != dck) {
                printf("track %d start %d: sector at word %zu: info %08X, header checksum %08X (stored %08X), data %08X (stored %08X)\n",
                       tn, st, (a - BUF) / 2, info, ck, hck, ck2, dck); bad++; continue;
            }
            bool same = true;
            for (int i = 0; i < 128 && same; i++) same = dec(m.chip, h + 56 + 4 * i, 512) == L(m.adf, ((size_t)tn * 11 + sec) * 512 + 4 * i);
            if (!same) { printf("track %d start %d: sector %d differs from the image\n", tn, st, sec); bad++; }
            if (!seen[sec]) { seen[sec] = true; found++; }
        }
        if (found != 11) { printf("track %d start %d: %d sectors of 11 found\n", tn, st, found); bad++; }
        if (bad > 12) break;
    }
    printf("fd_check: %ld reads of a track, %ld faults\n", reads, bad);
    return bad ? 1 : 0;
}
