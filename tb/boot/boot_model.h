// boot_model.h -- the Amiga side for a real Kickstart on the complete design (tb/boot/tb_boot.cpp).
// Written from scratch for this project (clean-room rule in CLAUDE.md).
//
// It is the adapter bench's model (tb/adapter/amiga_model.h: 7M, the bus switches, the 68000 bus with its
// checker, DTACK and data timing, E and VPA cycles, the CIAs' timers, the interrupt lines, the second
// master, RESET and HALT) with the devices a boot needs in place of the test ROM's: what tb/kick/tb_kick.cpp
// has of an Amiga 500, from the Amiga Hardware Reference Manual.  The base class is used unchanged: the
// build (tb/boot/Makefile) makes a copy of amiga_model.h in which the device functions are virtual and the
// private part is protected, and this class overrides them.  MODEL=path takes another amiga_model.h (the
// stricter one of branch a7-cia).
//
//   Chip RAM at 0 (512 KB), and again up to $1FFFFF as in an A500 with the first chip set (mirror=0: nothing
//   above it); random or zero contents at power-up (chipzero=1);
//   the ROM at $F80000 and, while the overlay is on, at 0;
//   the two 8520s at $A00000-$BFFFFF with VPA: the base class's registers and timers, and here the event
//   counters (CIA-A counts vertical syncs, CIA-B horizontal syncs) and CIA-A's port inputs;
//   the custom chips at $DFF000 and again from $C00000 (no memory in the trapdoor): INTENA and INTREQ with the
//   vertical blank interrupt, the beam position (PAL: 313 lines of 227 colour clocks), DMACON, ADKCON, the
//   serial port's "transmitter empty", a blitter that is never busy and blits nothing; no copper, no
//   bitplanes, no audio, no disk in the drive;
//   a board of the model's own behind the adapter in the autoconfig chain (xboard=1; the base class's) and
//   one in front of it (front=1: the adapter's cfgin_n stays high until that board is configured);
//   everything else: DTACK and ones (unmapped=1: random data), no bus error.
#pragma once
#include "amiga_model_boot.h"

class BootAmiga : public AmigaModel {
public:
    bool mirror = true, xboard = false, front = false, unmapped_rnd = false;
    // results
    uint16_t dmacon = 0, adkcon = 0, color0 = 0, cop1h = 0, cop1l = 0, bplcon0 = 0;
    long n_vbl = 0, n_custom_w = 0, n_cia_tod = 0;
    int beam_v = 0, beam_h = 0; bool lof = false;
    std::string serial;
    uint32_t tod[2] = {0, 0};
    bool f_cfg = false, f_shut = false; uint8_t f_base = 0;      // the board in front of the adapter
    bool cfgin_n() const { return front && !f_cfg && !f_shut; }
    bool overlay() const { return ovl(); }
    uint32_t chip_mask() const { return chip_size - 1; }
    uint16_t ena() const { return intena; }
    uint16_t req() const { return intreq_now(); }
    int level() const { return ipl_goal; }
    uint32_t xbase() const { return x_cfg ? (uint32_t)x_base << 16 : 0; }

    // called once per system clock: the beam.  A colour clock is 24 system clocks.
    void beam(double t) {
        if (++h_cnt < 24) return;
        h_cnt = 0;
        if (++beam_h < 227) return;
        beam_h = 0; tod[1] = (tod[1] + 1) & 0xFFFFFF;
        if (++beam_v == 313) {
            beam_v = 0; lof = !lof; tod[0] = (tod[0] + 1) & 0xFFFFFF; n_vbl++;
            if (!in_reset()) { intreq |= 0x0020; irq_update(t); }
        }
    }
    bool in_reset() const { return s_reset; }

    void reset_chips() override {
        AmigaModel::reset_chips();
        dmacon = 0; adkcon = 0; f_cfg = f_shut = false;
    }
    int kind_of(uint32_t a) const override {
        if (a < 0x200000) {
            if (ovl() && a < 0x80000) return K_ROM;
            return (a < chip_size || mirror) ? K_RAM : K_UNMAPPED;
        }
        if (a >= 0xA00000 && a < 0xC00000) return K_CIA;
        if (a >= 0xC00000 && a < 0xE00000) return K_CUSTOM;
        if (a >= 0xE80000 && a < 0xE90000) {
            if (cfgin_n()) return K_NOANS + 1;                       // the front board's registers
            if (xboard && x_waits()) return K_XCFG;
            return K_UNMAPPED;
        }
        if (xboard && x_cfg && (a >> 16) == x_base) return K_XBOARD;
        if (a >= 0xF80000) return K_ROM;
        return K_UNMAPPED;
    }
    uint16_t custom_rd(uint32_t r) {
        switch (r) {
        case 0x002: return dmacon;                                   // (the blitter is never busy)
        case 0x004: return (lof ? 0x8000 : 0) | (beam_v >> 8);       // (PAL Agnus of the first chip set)
        case 0x006: return (beam_v & 0xFF) << 8 | (beam_h & 0xFF);
        case 0x00A: case 0x00C: return 0;
        case 0x010: return adkcon;
        case 0x016: return 0xFF00;                                   // no button pressed
        case 0x018: return 0x3800;                                   // the transmitter is empty, the receive line idle
        case 0x01A: return 0;                                        // no disk data
        case 0x01C: return intena;
        case 0x01E: return intreq_now();
        }
        return 0xFFFF;
    }
    uint16_t read16(uint32_t a) override {
        a &= 0xFFFFFE;
        switch (cyc_kind) {
        case K_RAM: { uint32_t o = a & chip_mask(); return (chip[o] << 8) | chip[o + 1]; }
        case K_ROM: { uint32_t o = a & rom_mask; n_rom++; return (rom[o] << 8) | rom[o + 1]; }
        case K_CUSTOM: return custom_rd(a & 0x1FE);
        case K_XCFG: case K_XBOARD: case K_IACK: return AmigaModel::read16(a);
        case K_NOANS + 1: {                                          // the front board: 64 KB, manufacturer 2011, product $43
            static const uint8_t reg[16] = {0xC1, 0x43, 0x00, 0x00, 0x07, 0xDB};
            int o = (a >> 1) & 0x7F, r = o >> 1;
            uint8_t v = r < 16 ? reg[r] : 0; if (r != 0) v = ~v;
            return (uint16_t)((((o & 1) ? v & 15 : v >> 4) << 12) | 0x0FFF); }
        default: return unmapped_rnd ? (uint16_t)rnd() : 0xFFFF;
        }
    }
    void write16(uint32_t a, uint16_t v, bool uds, bool lds) override {
        a &= 0xFFFFFE;
        switch (cyc_kind) {
        case K_RAM: { uint32_t o = a & chip_mask(); if (uds) chip[o] = v >> 8; if (lds) chip[o + 1] = v; break; }
        case K_CUSTOM: {
            // (a byte write puts the byte on both halves of the bus, as a 68000 does)
            uint16_t w = (uds && lds) ? v : uds ? (uint16_t)((v & 0xFF00) | (v >> 8)) : (uint16_t)((v & 0xFF) | (v << 8));
            n_custom_w++;
            switch (a & 0x1FE) {
            case 0x030: { char c = w & 0x7F; if (c == '\n' || (c >= 32 && c < 127)) serial += c; intreq |= 1; break; }
            case 0x058: intreq |= 0x40; break;                       // a blit: over at once
            case 0x080: cop1h = w; break; case 0x082: cop1l = w; break;
            case 0x096: setclr(dmacon, w); dmacon &= 0x07FF; break;
            case 0x09A: setclr(intena, w); break;
            case 0x09C: setclr(intreq, w); break;
            case 0x09E: setclr(adkcon, w); break;
            case 0x100: bplcon0 = w; break;
            case 0x180: color0 = w; break;
            }
            break; }
        case K_XCFG: case K_XBOARD: AmigaModel::write16(a, v, uds, lds); break;
        case K_NOANS + 1:
            if (!uds) break;
            if ((a & 0xFE) == 0x48) { f_base = v >> 8; f_cfg = true; }
            else if ((a & 0xFC) == 0x4C) f_shut = true;
            break;
        default: break;
        }
    }
    uint8_t cia_rd(int n, int reg) override {
        if (reg >= 8 && reg <= 10) { n_cia_tod++; return (uint8_t)(tod[n] >> (8 * (reg - 8))); }
        if (n == 0 && reg == 0) {                                    // CIA-A port A: no disk, the head at track 0, buttons up
            uint8_t ddr = cia[0][2];
            return (cia[0][0] & ddr) | (0xEB & ~ddr);
        }
        return AmigaModel::cia_rd(n, reg);
    }
    void cia_wr(int n, int reg, uint8_t v) override {
        if (reg >= 8 && reg <= 10) { int s = 8 * (reg - 8); tod[n] = (tod[n] & ~(0xFFu << s)) | ((uint32_t)v << s); return; }
        AmigaModel::cia_wr(n, reg, v);
    }
private:
    int h_cnt = 0;
};
