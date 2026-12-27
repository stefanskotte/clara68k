// tb_kick.cpp -- a Kickstart ROM on the core, in a small model of an Amiga 500 (docs/MMU_SPEC.md section 16,
// session S3: "a Kickstart boot in simulation reports a 68030").  Written from scratch for this project.
//
//   tb_kick ROM [clocks=N] [chip=KB] [trace=1] [pbm=FILE]
//
// The ROM file is read by the path given and is never copied (CLAUDE.md: no Kickstart in this repository).  It is
// run as a black box: nothing of it is disassembled.  What is reported is what the system itself wrote into its
// own, publicly documented structures (exec/execbase.h): ExecBase, AttnFlags, the lists of libraries, devices,
// resources and tasks.
//
// The model is the core alone (not the adapter): both ports answer in the clock of the request.  Of the Amiga
// there is what a boot needs, from the Amiga Hardware Reference Manual:
//   Chip RAM at 0 (512 KB by default), the ROM at $F80000 and, while the overlay line is high, at 0;
//   the two 8520s: ports, both timers on the E clock (a tenth of 7.09 MHz: every 120 clocks here), the event
//   counters on the vertical and horizontal sync, the interrupt registers; nothing at the serial ports;
//   Paula's INTENA and INTREQ with the six levels and autovectors; the beam position (PAL, 313 lines of 227
//   colour clocks) with the vertical blank interrupt; DMACON, ADKCON; the serial port's "transmitter empty";
//   a blitter that is never busy and blits nothing; no copper, no bitplanes, no audio, no disk in the drive;
//   the custom chips again at $C00000 to $DFFFFF (no memory in the trapdoor); nothing else answers: reads give
//   ones, writes are lost, no bus error.
#include "Vcr68020.h"
#include "verilated.h"
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <cstdint>
#include <string>

static uint8_t rom[0x80000];
static uint8_t *chip; static uint32_t chip_size = 0x80000;
static uint64_t cyc = 0;

struct Cia {
    uint8_t pra = 0, prb = 0, ddra = 0, ddrb = 0, cra = 0, crb = 0, icr = 0, mask = 0, sdr = 0;
    uint16_t la = 0xFFFF, lb = 0xFFFF, ta = 0xFFFF, tb = 0xFFFF;
    uint32_t tod = 0;
    void reset() { *this = Cia(); }
    bool irq() const { return icr & mask & 0x1F; }
    void under_b() { tb = lb; icr |= 2; if (crb & 8) crb &= ~1; }
    void etick() {
        if ((cra & 0x21) == 0x01) {
            if (ta == 0) { ta = la; icr |= 1; if (cra & 8) cra &= ~1; if ((crb & 0x61) == 0x41) { if (tb == 0) under_b(); else tb--; } }
            else ta--;
        }
        if ((crb & 0x61) == 0x01) { if (tb == 0) under_b(); else tb--; }
    }
    uint8_t rd(int r, uint8_t ina, uint8_t inb) {
        switch (r) {
            case 0: return (pra & ddra) | (ina & ~ddra);
            case 1: return (prb & ddrb) | (inb & ~ddrb);
            case 2: return ddra; case 3: return ddrb;
            case 4: return ta; case 5: return ta >> 8; case 6: return tb; case 7: return tb >> 8;
            case 8: return tod; case 9: return tod >> 8; case 10: return tod >> 16;
            case 12: return sdr;
            case 13: { uint8_t v = (icr & 0x1F) | (irq() ? 0x80 : 0); icr = 0; return v; }
            case 14: return cra; case 15: return crb;
        }
        return 0;
    }
    void wr(int r, uint8_t v) {
        switch (r) {
            case 0: pra = v; break; case 1: prb = v; break; case 2: ddra = v; break; case 3: ddrb = v; break;
            case 4: la = (la & 0xFF00) | v; break;
            case 5: la = (la & 0x00FF) | v << 8; if (!(cra & 1)) ta = la; if (cra & 8) { ta = la; cra |= 1; } break;
            case 6: lb = (lb & 0xFF00) | v; break;
            case 7: lb = (lb & 0x00FF) | v << 8; if (!(crb & 1)) tb = lb; if (crb & 8) { tb = lb; crb |= 1; } break;
            case 8: tod = (tod & 0xFFFF00) | v; break; case 9: tod = (tod & 0xFF00FF) | v << 8; break;
            case 10: tod = (tod & 0x00FFFF) | v << 16; break;
            case 12: sdr = v; break;
            case 13: if (v & 0x80) mask |= v & 0x1F; else mask &= ~v; break;
            case 14: cra = v & ~0x10; if (v & 0x10) ta = la; break;
            case 15: crb = v & ~0x10; if (v & 0x10) tb = lb; break;
        }
    }
};
static Cia cia_a, cia_b;
static uint16_t intena = 0, intreq = 0, dmacon = 0, adkcon = 0;
static int beam_v = 0, beam_h = 0; static bool lof = false;
static std::string serial;
static bool ovl() { return !(cia_a.ddra & 1) || (cia_a.pra & 1); }

static uint16_t custom_rd(uint32_t r) {
    switch (r) {
        case 0x002: return dmacon;                       // (the blitter is never busy)
        case 0x004: return (lof ? 0x8000 : 0) | (beam_v >> 8);          // (PAL Agnus of the first chip set)
        case 0x006: return (beam_v & 0xFF) << 8 | (beam_h & 0xFF);
        case 0x010: return adkcon;
        case 0x016: return 0xFF00;                       // no button pressed
        case 0x018: return 0x3800;                       // the transmitter is empty, the receive line idle
        case 0x01A: return 0;                            // no disk data
        case 0x01C: return intena;
        case 0x01E: return intreq;
    }
    return r == 0x00A || r == 0x00C ? 0 : 0xFFFF;
}
static void setclr(uint16_t &x, uint16_t v) { if (v & 0x8000) x |= v & 0x7FFF; else x &= ~v; }
static void custom_wr(uint32_t r, uint16_t v) {
    switch (r) {
        case 0x030: { char c = v & 0x7F; if (c == '\n' || (c >= 32 && c < 127)) serial += c; intreq |= 1; break; }
        case 0x058: intreq |= 0x40; break;               // a blit: over at once
        case 0x096: setclr(dmacon, v); dmacon &= 0x07FF; break;
        case 0x09A: setclr(intena, v); break;
        case 0x09C: setclr(intreq, v); break;
        case 0x09E: setclr(adkcon, v); break;
    }
}
static uint8_t rd8(uint32_t a) {
    if (a >> 24) return 0xFF;
    if (a >= 0xF80000) return rom[a - 0xF80000];
    if (a < 0x80000 && ovl()) return rom[a];
    if (a < chip_size) return chip[a];
    if ((a & 0xFFF000) == 0xBFE000) return (a & 1) ? cia_a.rd((a >> 8) & 15, 0xE8 | 3, 0xFF) : 0xFF;
    if ((a & 0xFFF000) == 0xBFD000) return (a & 1) ? 0xFF : cia_b.rd((a >> 8) & 15, 0xFF, 0xFF);
    if (a >= 0xC00000 && a < 0xE00000) { uint16_t v = custom_rd(a & 0x1FE); return (a & 1) ? v : v >> 8; }
    return 0xFF;
}
static uint16_t cw_hi; // the upper byte of a custom register write that arrives byte by byte
static void wr8(uint32_t a, uint8_t v) {
    if (a >> 24) return;
    if (a < chip_size && !(a < 0x80000 && ovl())) { chip[a] = v; return; }
    if (a < chip_size) { chip[a] = v; return; }          // (a write under the overlay goes to the RAM)
    if ((a & 0xFFF000) == 0xBFE000) { if (a & 1) cia_a.wr((a >> 8) & 15, v); return; }
    if ((a & 0xFFF000) == 0xBFD000) { if (!(a & 1)) cia_b.wr((a >> 8) & 15, v); return; }
    if (a >= 0xC00000 && a < 0xE00000) { if (a & 1) custom_wr(a & 0x1FE, cw_hi << 8 | v); else cw_hi = v; return; }
}
static uint32_t rd(uint32_t a, int n) { uint32_t v = 0; for (int i = 0; i < n; i++) v = v << 8 | rd8(a + i); return v; }
static uint32_t ram(uint32_t a, int n) { uint32_t v = 0; for (int i = 0; i < n; i++) v = v << 8 | (a + i < chip_size ? chip[a + i] : 0xFF); return v; }
static std::string str(uint32_t a) {
    std::string s;
    for (int i = 0; i < 40; i++) { uint8_t c = a + i >= 0xF80000 && a + i <= 0xFFFFFF ? rom[a + i - 0xF80000] : a + i < chip_size ? chip[a + i] : 0; if (c < 32 || c > 126) break; s += c; }
    return s;
}
static uint32_t execbase() {
    uint32_t e = ram(4, 4);
    if (e & 1 || e < 0x400 || e + 0x250 > chip_size) return 0;
    return (ram(e + 0x26, 4) == ~e) ? e : 0;             // (ChkBase is the complement of the base's own address)
}
static void list(const char *what, uint32_t l) {
    printf("  %s:", what);
    uint32_t n = ram(l, 4); int k = 0;
    for (; n && !(n & 1) && n + 14 <= chip_size && ram(n, 4) && k < 48; n = ram(n, 4), k++) printf(" %s", str(ram(n + 10, 4)).c_str());
    printf("%s\n", k ? "" : " (none)");
}

int main(int argc, char **argv) {
    Verilated::commandArgs(argc, argv);
    if (argc < 2) { fprintf(stderr, "usage: tb_kick ROM [clocks=N] [chip=KB] [trace=1]\n"); return 2; }
    uint64_t limit = 400000000ull; bool trace = false;
    for (int i = 2; i < argc; i++) {
        if (!strncmp(argv[i], "clocks=", 7)) limit = strtoull(argv[i] + 7, 0, 0);
        if (!strncmp(argv[i], "chip=", 5)) chip_size = atoi(argv[i] + 5) * 1024;
        if (!strcmp(argv[i], "trace=1")) trace = true;
    }
    FILE *f = fopen(argv[1], "rb");
    if (!f) { perror(argv[1]); return 2; }
    if (fread(rom, 1, sizeof rom, f) != sizeof rom) { fprintf(stderr, "the ROM must have 512 KB\n"); return 2; }
    fclose(f);
    chip = (uint8_t *)calloc(chip_size + 16, 1);
    Vcr68020 *top = new Vcr68020;
    bool p_ireq = false, p_dpend = false, reset_prev = false; uint32_t p_iaddr = 0;
    uint64_t n_insn = 0, attn_cyc = 0, base_cyc = 0; uint32_t last_pc = 0; int resets = 0, e_cnt = 0, h_cnt = 0, halt = 0;
    uint64_t n_iack[8] = {0};
    int n_cw = 0;
    top->rst = 1; top->ipl = 0;
    for (; cyc < limit; cyc++) {
        if (cyc == 4) top->rst = 0;
        if (top->halted && !top->rst && ++halt == 100) { printf("the processor has halted (clock %llu, last instruction at $%08X)\n", (unsigned long long)cyc, last_pc); break; }
        // time: the E clock, the beam
        if (++e_cnt == 120) { e_cnt = 0; cia_a.etick(); cia_b.etick(); }
        if (++h_cnt == 24) {                             // a colour clock is 24 system clocks (3.55 MHz)
            h_cnt = 0;
            if (++beam_h == 227) {
                beam_h = 0; cia_b.tod = (cia_b.tod + 1) & 0xFFFFFF;
                if (++beam_v == 313) { beam_v = 0; lof = !lof; intreq |= 0x20; cia_a.tod = (cia_a.tod + 1) & 0xFFFFFF; }
            }
        }
        if (cia_a.irq()) intreq |= 0x0008;
        if (cia_b.irq()) intreq |= 0x2000;
        uint16_t q = (intena & 0x4000) ? (intena & intreq & 0x3FFF) : 0;
        int lvl = (q & 0x2000) ? 6 : (q & 0x1800) ? 5 : (q & 0x0780) ? 4 : (q & 0x0070) ? 3 : (q & 0x0008) ? 2 : (q & 0x0007) ? 1 : 0;
        top->ipl = lvl;
        // the two ports: answered in the clock after the request appears
        bool iack_now = p_ireq;
        top->i_ack = iack_now; top->i_rdata = iack_now ? rd(p_iaddr, 4) : 0xDEADBEEF; top->i_berr = 0;
        bool dack = p_dpend && top->d_req;
        int sz = top->d_size == 0 ? 1 : top->d_size == 1 ? 2 : top->d_size == 3 ? 3 : 4;
        bool cpu_space = dack && top->d_fc == 7;
        top->d_ack = dack; top->d_berr = 0; top->d_avec = cpu_space;
        if (cpu_space) n_iack[(top->d_addr >> 1) & 7]++;
        top->d_rdata = (dack && !top->d_we && !cpu_space) ? rd(top->d_addr, sz) : 0xDEADBEEF;
        if (dack && top->d_we && !cpu_space) for (int i = 0; i < sz; i++) wr8(top->d_addr + i, top->d_wdata >> (8 * (sz - 1 - i)));
        top->clk = 0; top->eval();
        if (top->reset_out && !reset_prev) { resets++; cia_a.reset(); cia_b.reset(); intena = 0; intreq = 0; dmacon = 0; }
        reset_prev = top->reset_out;
        p_ireq = top->i_req; p_iaddr = (uint32_t)top->i_addr << 2; p_dpend = top->d_req && !dack;
        top->clk = 1; top->eval();
        if (top->dbg_insn) { n_insn++; last_pc = top->dbg_pc; if (trace) printf("%10llu %08x\n", (unsigned long long)cyc, last_pc); }
        // (C1) every write of CACR, as the core's cache port shows it: the two enable and freeze levels after the write,
        // and the clear pulses that came with it
        if (top->cache_wr && n_cw++ < 64) {
#ifdef K030
            printf("CACR written at clock %llu (instruction %llu, at $%08X): EI %d FI %d CI %d CEI %d, ED %d FD %d CD %d CED %d\n",
                   (unsigned long long)cyc, (unsigned long long)n_insn, last_pc, top->cache_en, top->cache_frz, top->cache_clr,
                   top->cache_clre, top->cache_den, top->cache_dfrz, top->cache_dclr, top->cache_dclre);
#else
            printf("CACR written at clock %llu (instruction %llu, at $%08X): EI %d FI %d CI %d CEI %d\n",
                   (unsigned long long)cyc, (unsigned long long)n_insn, last_pc, top->cache_en, top->cache_frz, top->cache_clr, top->cache_clre);
#endif
        }
        if ((cyc & 0xFFFF) == 0) {
            uint32_t e = execbase();
            if (e && !base_cyc) base_cyc = cyc;
            if (e && !attn_cyc && ram(e + 0x128, 2)) attn_cyc = cyc;
            if ((cyc & 0x3FFFFFF) == 0) fprintf(stderr, "clock %llu M: instruction at $%08X, ExecBase $%08X\n", (unsigned long long)(cyc >> 20), last_pc, e);
        }
    }
    printf("clocks %llu (%.2f s of the machine's time at 85.13 MHz), instructions %llu, RESET instructions %d\n",
           (unsigned long long)cyc, cyc / 85.13e6, (unsigned long long)n_insn, resets);
#ifdef K030
    printf("CACR was written %d times; at the end EI %d FI %d, ED %d FD %d\n", n_cw, top->cache_en, top->cache_frz, top->cache_den, top->cache_dfrz);
#else
    printf("CACR was written %d times; at the end EI %d FI %d\n", n_cw, top->cache_en, top->cache_frz);
#endif
    printf("the last instruction began at $%08X; overlay %s; INTENA $%04X, INTREQ $%04X, DMACON $%04X\n", last_pc, ovl() ? "on" : "off", intena, intreq, dmacon);
    printf("interrupts acknowledged, levels 1 to 6: %llu %llu %llu %llu %llu %llu\n", (unsigned long long)n_iack[1], (unsigned long long)n_iack[2],
           (unsigned long long)n_iack[3], (unsigned long long)n_iack[4], (unsigned long long)n_iack[5], (unsigned long long)n_iack[6]);
    if (!serial.empty()) printf("the serial port's text: %s\n", serial.c_str());
    uint32_t e = execbase();
    if (!e) { printf("no ExecBase: the long word at 4 is $%08X\n", ram(4, 4)); return 1; }
    uint16_t at = ram(e + 0x128, 2);
    printf("ExecBase $%08X (there from clock %llu on): %s %u.%u, SoftVer %u\n", e, (unsigned long long)base_cyc,
           str(ram(e + 10, 4)).c_str(), ram(e + 0x14, 2), ram(e + 0x16, 2), ram(e + 0x22, 2));
    printf("AttnFlags $%04X (not zero from clock %llu on):%s%s%s%s%s%s%s%s\n", at, (unsigned long long)attn_cyc,
           at & 1 ? " 68010" : "", at & 2 ? " 68020" : "", at & 4 ? " 68030" : "", at & 8 ? " 68040" : "",
           at & 16 ? " 68881" : "", at & 32 ? " 68882" : "", at & 64 ? " FPU40" : "", at & 0xFF80 ? " (other bits)" : "");
    printf("VBlankFrequency %u, PowerSupplyFrequency %u, MaxLocMem $%08X\n", ram(e + 0x212, 1), ram(e + 0x213, 1), ram(e + 0x3E, 4));
    list("libraries", e + 0x17A); list("devices", e + 0x15E); list("resources", e + 0x150);
    uint32_t t = ram(e + 0x114, 4);
    printf("  the running task: %s\n", t && t + 14 <= chip_size ? str(ram(t + 10, 4)).c_str() : "(none)");
    list("tasks ready", e + 0x196); list("tasks waiting", e + 0x1A4);
    delete top;
    return 0;
}
