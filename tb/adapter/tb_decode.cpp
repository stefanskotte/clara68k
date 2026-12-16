// Unit test of rtl/adapter/b64_decode.v against the memory map of
// docs/ADAPTER_SPEC.md (sections 8, 10 and 11), written out here a second
// time as a plain function.  Written from scratch for this project.
#include "Vb64_decode.h"
#include "verilated.h"
#include <cstdio>
#include <cstdint>

struct Cfg { bool z2_on; int z2_base, z2_mbs; bool acfg_on, io_on; int io_base; bool load, on, vec; };
enum { BUS, SDRAM, OWN, ACFG, IACK, NONE };
static const char *nm[] = {"bus", "sdram", "own", "acfg", "iack", "none"};

// what the specification says: class, and for SDRAM the byte address in the device
static int spec(uint32_t a, bool we, int fc, const Cfg &c, uint32_t &sd, bool &q) {
    q = false; sd = 0;
    if (fc == 7 && !we && (a >> 4) == 0xFFFFFFF) return IACK;
    if (a >= 0x08000000u && a <= 0x08FFFFFFu) { sd = 0x1000000 + (a & 0xFFFFFF); return SDRAM; }
    if (a > 0x00FFFFFFu) return NONE;
    if (c.acfg_on && (a >> 16) == 0xE8) return ACFG;
    if (c.io_on && (int)(a >> 16) == c.io_base) return OWN;
    uint32_t zb = (uint32_t)c.z2_base << 20;
    if (c.z2_on && a >= 0x200000 && a <= 0x9FFFFF && a >= zb && a < zb + ((uint32_t)c.z2_mbs << 20)) { sd = a - zb; return SDRAM; }
    if (c.vec && !we && a < 8) { sd = 0x800000 + a; return SDRAM; }   // the reset vectors, from the image
    if (a >= 0xF80000) {
        if (we ? c.load : c.on) { sd = 0x800000 + (a & 0x7FFFF); return SDRAM; }
        if (we && c.on) return NONE;                          // a write to the image when it is not being loaded
    }
    q = we && a < 0x200000;
    return BUS;
}

int main(int argc, char **argv) {
    Verilated::commandArgs(argc, argv);
    Vb64_decode *d = new Vb64_decode;
    uint32_t rng = 7; auto rnd = [&]() { rng ^= rng << 13; rng ^= rng >> 17; rng ^= rng << 5; return rng; };
    static const uint32_t edges[] = {0, 0x1FFFFF, 0x200000, 0x5FFFFF, 0x600000, 0x9FFFFF, 0xA00000, 0xBFE001, 0xDFF000,
        0xE7FFFF, 0xE80000, 0xE8FFFF, 0xE90000, 0xEFFFFF, 0xF00000, 0xF7FFFF, 0xF80000, 0xFFFFFF, 0x1000000, 0x7FFFFFF,
        0x8000000, 0x8FFFFFF, 0x9000000, 0xFFFFFFF1, 0xFFFFFFFF, 0xFFFFFFE0, 0x80000000};
    long n = 0, bad = 0, count[6] = {0};
    for (long i = 0; i < 4000000 && bad < 10; i++) {
        Cfg c;
        uint32_t r = rnd();
        c.z2_on = r & 1; c.z2_mbs = 1 << ((r >> 1) & 3); c.z2_base = 2 + ((r >> 3) & 7);
        if (c.z2_base + c.z2_mbs > 10) c.z2_base = 10 - c.z2_mbs;
        c.acfg_on = r >> 6 & 1; c.io_on = r >> 7 & 1; c.io_base = 0xE9 + ((r >> 8) % 7); c.load = r >> 11 & 1; c.on = r >> 12 & 1; c.vec = (r >> 29 & 3) == 3;
        bool we = r >> 13 & 1; int fc = (r >> 14) & 7;
        uint32_t a = rnd();
        switch ((r >> 17) & 7) {                             // most addresses near something
        case 0: break;
        case 1: case 2: case 3: a &= 0x00FFFFFF; break;
        case 4: a = (a & 0x00FFFFFF) | 0x08000000; break;
        case 5: a = edges[(r >> 20) % (sizeof edges / sizeof *edges)] + (int)((r >> 26) & 7) - 3; break;
        case 6: a = 0xFFFFFFF0 | (a & 15); break;
        case 7: a = (a & 0x000FFFFF) | ((uint32_t)(c.z2_base + (a >> 28) % 9) << 20); break;
        }
        d->addr = a; d->we = we; d->fc = fc;
        d->z2_map = c.z2_on ? ((1 << c.z2_mbs) - 1) << c.z2_base : 0; d->z2_base = c.z2_base; d->acfg_on = c.acfg_on; d->io_on = c.io_on;
        d->io_base = c.io_base; d->maprom_load = c.load; d->maprom_on = c.on; d->vec = c.vec;
        d->eval();
        uint32_t sd; bool q;
        int want = spec(a, we, fc, c, sd, q);
        int sel[6] = {d->sel_bus, d->sel_sdram, d->sel_own, d->sel_acfg, d->sel_iack, d->sel_none};
        int ones = 0, got = -1;
        for (int k = 0; k < 6; k++) if (sel[k]) { ones++; got = k; }
        bool ok = ones == 1 && got == want && (bool)d->chipq == q && (!we || d->sdw == d->sel_sdram) && (want != SDRAM || d->sd_addr == (sd >> 2));
        if (!ok) {
            bad++;
            printf("decode: $%08X we=%d fc=%d (z2 %d base %X mbs %d, acfg %d, io %d %02X, load %d on %d vec %d): got %s%s, expected %s; sd %06X / %06X, q %d / %d\n",
                   a, we, fc, c.z2_on, c.z2_base, c.z2_mbs, c.acfg_on, c.io_on, c.io_base, c.load, c.on, c.vec,
                   got < 0 ? "?" : nm[got], ones == 1 ? "" : " (not one-hot)", nm[want], d->sd_addr, sd >> 2, d->chipq, q);
        }
        count[want]++; n++;
    }
    printf("decoder: %ld addresses and settings (bus %ld, SDRAM %ld, own %ld, autoconfig %ld, acknowledge %ld, nothing %ld): %s\n",
           n, count[0], count[1], count[2], count[3], count[4], count[5], bad ? "FAIL" : "all as the memory map says");
    delete d;
    return bad ? 1 : 0;
}
