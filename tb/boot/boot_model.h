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
//   bitplanes, no audio; a disk in the drive only with df0=FILE (below);
//   a board of the model's own behind the adapter in the autoconfig chain (xboard=1; the base class's) and
//   one in front of it (front=1: the adapter's cfgin_n stays high until that board is configured);
//   everything else: DTACK and ones (unmapped=1: random data), no bus error.
//
// The Amiga's answer in step with its own clock (gary=G, a hypothesis that the board's results of 24 December
// 2026 point at; docs/LOG.md).  The adapter bench's model answers a fixed time after AS and keeps read data on
// the bus as long as the strobes are low, so a cycle that the adapter makes a clock longer than a 68000 would
// costs time and nothing else.  With gary=G:
//   DTACK falls G ns (plus 0 to gjit ns at random per cycle) after the rising edge of 7M that begins S4: the
//   first rising edge at least 75 ns after AS fell, and `waits`/`wbase` whole pairs of clocks later (a slot of
//   the chip bus is two clocks of 7M).  A 68000 takes it at the falling edge 70.5 ns after that rising edge
//   if it is there 10 ns before.
//   gmiss=N: one cycle in N, at random, has its DTACK 12 ns later still (an answer that is sometimes late).
//   slot=H (default 60): read data from Chip RAM and the custom chips is on the bus only in the processor's
//   slot: from 40 ns after that DTACK until H ns after the falling edge at which a 68000 that took the DTACK
//   in time would have taken the data (the end of its S6).  After that the bus carries something else (random
//   data here).  slot=0: the data stays, as in the adapter bench's model.
//   The ROM's data stays as long as the strobes are low in both models.
#pragma once
#include "amiga_model_boot.h"

class BootAmiga : public AmigaModel {
public:
    bool mirror = true, xboard = false, front = false, unmapped_rnd = false;
    int gmiss = 0;                                               // one cycle in gmiss has its DTACK 12 ns later
    double gary = -1, gjit = 0, slot = 60;                       // the answer in step with 7M (above); gary < 0: off
    long n_slot_lost = 0, n_slot_reads = 0;                      // chip bus reads whose data was taken after the slot; all of them
    double t_gone = 1e300, t_s6 = 0; bool slot_cyc = false, slot_bad = false;
    // (session A7-guru) iack_rom: an interrupt acknowledge is answered as an A500 answers it.  Gary has no
    // function code lines (Commodore's Gary specification: its inputs are A17 to A23, the strobes and the
    // clocks), so the cycle at $FFFFFx is a read of the ROM to it: DTACK, no VPA, and the ROM's word on the bus.
    // A Kickstart's last eight words are $0018 to $001F, so the vector number read is that of the autovector.
    // iack_rom = false: the adapter bench's answer (VPA).
    bool iack_rom = true;
    long n_iack_rom = 0;
    int iack_force = -1; long n_iack_forced = 0;   // >= 0: the next acknowledge reads this word, once
    // ---- the chip bus (agnus=1; session R1, 28 December 2026).  From the Amiga Hardware Reference Manual (the
    // DMA time slot allocation of a line, the bitplane fetch order, "the 68000 uses the even slots"): the chip bus
    // works in slots of one colour clock, two clocks of 7M.  A cycle of the processor to Chip RAM or a custom chip
    // register is answered in a slot that the chips do not use themselves, and a slot begins at every second
    // rising edge of 7M, so a 68000 whose S4 does not begin with a slot waits one clock of 7M, and two more for
    // every slot that DMA takes.  Cycles of 4 clocks that follow each other without a gap keep in step by
    // themselves.  Modelled: the slot grid (cckph=0/1: which rising edges begin a slot), the four refresh slots of
    // a line, and the bitplane fetches of the display that the program sets up with BPLCON0, DDFSTRT, DDFSTOP,
    // DIWSTRT, DIWSTOP and DMACON (low resolution: of every 8 slots planes 4, 6, 2, none, 3, 5, 1 take the 2nd to
    // 8th; high resolution: 4, 2, 3, 1 of every 4).  Not modelled: the copper, sprites, audio and disk slots (odd
    // slots, or few), and a blitter that takes slots.  The beam registers read the slot of the cycle itself.
    // With agnus=1 the answer is the one of gary= (56 ns if none is given).
    bool agnus = false; int cckph = 0;
    uint16_t ddfstrt = 0x38, ddfstop = 0xD0, diwstrt = 0x2C81, diwstop = 0x2CC1;
    bool cb_chip = false; int cb_phase = 0, cb_dma = 0; long cb_slot = 0, cb_e4 = 0;   // this cycle: on the chip bus; clocks lost to the grid; slots DMA took; its slot; its S4 edge as a 68000 would have it
    long edge_of(double r) const { double t0 = phase * P + skew7; return std::lround((r - t0) / period7); }
    double t_of_edge(long e) const { return phase * P + skew7 + e * period7; }
    bool slot_taken(long s) const {
        int h = (int)(s % 227), v = (int)((s / 227) % 313);
        if (h == 1 || h == 3 || h == 5 || h == 7) return true;           // memory refresh
        if ((dmacon & 0x0300) != 0x0300) return false;
        int n = (bplcon0 >> 12) & 7; if (!n) return false;
        int v0 = diwstrt >> 8, v1 = (diwstop >> 8) | ((diwstop & 0x8000) ? 0 : 0x100);
        if (v < v0 || v >= v1) return false;
        int h0 = ddfstrt & 0xFC, h1 = (ddfstop & 0xFC) + 8;
        if (h < h0 || h >= h1) return false;
        if (bplcon0 & 0x8000) { static const int pl[4] = {4, 2, 3, 1}; return pl[(h - h0) & 3] <= n; }
        static const int pl[8] = {9, 4, 6, 2, 9, 3, 5, 1}; return pl[(h - h0) & 7] <= n;
    }
    // what a master that asks without a pause would have needed for the cycles since `ideal_mark()`: each cycle 4
    // clocks, on the chip bus in step with the slots and behind the DMA of the place it would have had
    long ideal_e = 0;
    void ideal_mark(long e) { ideal_e = e; }
    void ideal_step(bool chip, int n) {
        if (!chip) { ideal_e += n; return; }
        long e = ideal_e + 2; if ((e + cckph) & 1) e++;
        while (slot_taken((e + cckph) >> 1)) e += 2;
        ideal_e = e + 2;
    }
    void as_fall(double t, const AdapterPins &p, bool a_vis, bool rw) override {
        if (iack_rom) iack_mode = 1;
        AmigaModel::as_fall(t, p, a_vis, rw);
        slot_cyc = false; t_gone = 1e300; cb_chip = false; cb_phase = cb_dma = 0;
        if (agnus && gary < 0) gary = 56;
        if (gary < 0 || cyc_vpa || cyc_kind == K_NOANS) return;
        double r = rise_before(t + 75.0) ; if (r < t + 75.0 - 1e-6) r += period7;      // the rising edge that begins S4
        cb_e4 = edge_of(r);
        if (agnus && (cyc_kind == K_RAM || cyc_kind == K_CUSTOM)) {
            long e = cb_e4;
            cb_chip = true;
            if ((e + cckph) & 1) { e++; cb_phase = 1; }
            while (slot_taken((e + cckph) >> 1)) { e += 2; cb_dma++; }
            cb_slot = (e + cckph) >> 1; r = t_of_edge(e);
        } else
        r += 2 * cyc_waits * period7;
        double j = gjit > 0 ? (rnd() % 1000) * gjit / 1000.0 : 0;
        if (gmiss && rnd() % (uint32_t)gmiss == 0) j += 12.0;
        t_dtack_at = r + gary + j;
        t_s6 = r + 1.5 * period7;                                // where a 68000 takes the data
        t_valid = t_dtack_at + 40.0;
        if (rw && slot > 0 && (cyc_kind == K_RAM || cyc_kind == K_CUSTOM)) { slot_cyc = true; t_gone = t_s6 + slot; n_slot_reads++; slot_bad = false; }
    }
    uint16_t amiga_data(double t) override {
        if (slot_cyc && rd_active && t > t_gone) { if (!slot_bad) { slot_bad = true; } return (uint16_t)rnd(); }
        return AmigaModel::amiga_data(t);
    }
    // (the bench asks after each cycle whether its data was taken behind the slot)
    bool slot_missed(double t_taken) const { return slot_cyc && t_taken > t_gone; }
    double now_t() const { return now; }

    // ---- the floppy drive DF0 and Paula's disk controller (session A7-guru, 26 December 2026; from the Amiga
    // Hardware Reference Manual: the disk controller's registers, the drive's lines on the two 8520s, and the
    // track format of the system's own disks).  df0=FILE in tb_boot puts a disk image in the drive, write
    // protected.  The drive: selected with CIA-B port B bit 3 low; the motor line (bit 7) is taken when the
    // select line falls; a step at the falling edge of bit 0 in the direction of bit 1 (low: towards the
    // centre); the side is bit 2 (low: the upper head, side 1).  CIA-A port A shows, for the selected drive,
    // ready (bit 5, low with the motor on), track 0 (bit 4), write protect (bit 3, always low here) and disk
    // change (bit 2: low from power-up until the first step).  The index hole pulls CIA-B's FLAG once a turn.
    // The disk turns once in TRK_BITS cells of fd_bit system clocks (170: 2 us); the track is the 11 sectors
    // of the image in MFM and a gap.  Paula: DSKPT, DSKLEN (written twice with bit 15 to start), DSKSYNC,
    // ADKCON's word sync, DSKBYTR, the interrupts DSKSYN (every match) and DSKBLK (the last word).  The words
    // are put into Chip RAM directly, without a bus slot.  Writing to the disk is not modelled (DSKLEN with bit
    // 14: the words are counted down and nothing else happens).
    static const long TRK_BITS = 12668 * 8;
    std::vector<uint8_t> adf, trk; int trk_no = -1;
    bool fd_motor = false, fd_chng = true, fd_dma = false, fd_store = false, fd_weq = false;
    int fd_cyl = 0, fd_div = 0, fd_bit = 170, fd_n = 0, fd_left = 0;
    uint8_t fd_prb = 0xFF;
    long fd_pos = 0, n_fd_words = 0, n_fd_blk = 0, n_fd_step = 0, n_fd_start = 0, n_fd_index = 0;
    uint16_t dsksync = 0, dsklen = 0, dskbytr = 0, fd_sh = 0;
    uint32_t dskpt = 0;
    std::string fd_note;                                         // what the bench prints (a line per read started)
    bool load_adf(const char *path) {
        FILE *f = fopen(path, "rb"); if (!f) return false;
        adf.resize(901120); size_t n = fread(adf.data(), 1, adf.size(), f); fclose(f);
        return n == adf.size();
    }
    bool fd_sel() const { return !(fd_prb & 8); }
    void fd_build(int tn) {
        trk_no = tn;
        std::vector<uint8_t> db(TRK_BITS / 2, 0);                // the data bits, one per cell pair
        std::vector<long> syncs;
        long o = 0;
        auto put_long = [&](uint32_t v) { for (int i = 31; i >= 0; i -= 2) db[o++] = v >> (i - 1) & 1; };   // 16 data bits: the long's bits at $55555555
        auto enc = [&](const uint8_t *d, int nl, uint32_t &ck) {            // nl long words: the odd bits of all, then the even bits
            for (int h = 0; h < 2; h++) for (int i = 0; i < nl; i++) {
                uint32_t v = (uint32_t)d[4 * i] << 24 | d[4 * i + 1] << 16 | d[4 * i + 2] << 8 | d[4 * i + 3];
                uint32_t m = (h ? v : v >> 1) & 0x55555555u; ck ^= m; put_long(m);
            }
        };
        for (int s = 0; s < 11; s++) {
            o += 16;                                             // two bytes of zeros
            syncs.push_back(o); o += 16;                         // two sync words (written below)
            uint8_t info[4] = {0xFF, (uint8_t)tn, (uint8_t)s, (uint8_t)(11 - s)}, lab[16] = {0}, cs[4];
            uint32_t hck = 0, dck = 0, dummy = 0;
            enc(info, 1, hck); enc(lab, 4, hck);
            cs[0] = hck >> 24; cs[1] = hck >> 16; cs[2] = hck >> 8; cs[3] = hck; enc(cs, 1, dummy);
            const uint8_t *d = &adf[((size_t)tn * 11 + s) * 512];
            { long keep = o; o += 32; enc(d, 128, dck); long end = o; o = keep;       // the data's checksum (two MFM long words) stands before the data
              cs[0] = dck >> 24; cs[1] = dck >> 16; cs[2] = dck >> 8; cs[3] = dck; enc(cs, 1, dummy); o = end; }
        }
        trk.assign(TRK_BITS / 8, 0);
        long nd = TRK_BITS / 2;
        auto setb = [&](long b, int v) { if (v) trk[b >> 3] |= 0x80 >> (b & 7); else trk[b >> 3] &= ~(0x80 >> (b & 7)); };
        for (long i = 0; i < nd; i++) {                          // a clock bit between two zeros
            setb(2 * i + 1, db[i]);
            setb(2 * i, !db[i] && !db[(i + nd - 1) % nd]);
        }
        for (long sp : syncs) for (int w = 0; w < 2; w++) for (int b = 0; b < 16; b++) setb(2 * sp + 16 * w + b, 0x4489 >> (15 - b) & 1);
        for (long sp : syncs) { long a = 2 * sp + 32; setb(a, !db[sp + 16] && 0); }     // (the last bit of $4489 is a one: no clock bit behind it)
    }
    void fd_ports(double t) {                                    // CIA-B port B has changed
        uint8_t ddr = cia[1][3], v = (cia[1][1] & ddr) | (uint8_t)~ddr, was = fd_prb;
        fd_prb = v;
        if (adf.empty()) return;
        if ((was & 8) && !(v & 8)) fd_motor = !(v & 0x80);       // the select line falls: the motor line is taken
        if (!(v & 8) && (was & 1) && !(v & 1)) {                 // a step
            if (v & 2) { if (fd_cyl > 0) fd_cyl--; } else if (fd_cyl < 81) fd_cyl++;
            fd_chng = false; n_fd_step++;
        }
    }
    void disk_tick(double t) {
        if (!fd_motor) return;
        if (++fd_div < fd_bit) return;
        fd_div = 0;
        int tn = fd_cyl * 2 + ((fd_prb & 4) ? 0 : 1);
        if (tn != trk_no) fd_build(tn < 160 ? tn : 159);
        int bit = trk[fd_pos >> 3] >> (7 - (fd_pos & 7)) & 1;
        if (++fd_pos == TRK_BITS) { fd_pos = 0; n_fd_index++; cia_icr[1] |= 0x10; irq_update(t); }
        if (!fd_sel()) return;
        fd_sh = (uint16_t)(fd_sh << 1 | bit); fd_n++;
        bool eq = fd_sh == dsksync, word = false;
        if (eq && !fd_weq) { intreq |= 0x1000; irq_update(t); }
        // With word sync a match puts the word boundary behind it.  The match that starts the transfer is not
        // stored; a later one (the second sync word of a sector, the sync words of the sectors behind) is.
        if (eq && (adkcon & 0x0400)) { word = fd_store; if (fd_dma) fd_store = true; fd_n = 0; }
        else if (fd_n >= 16) { fd_n = 0; word = true; }
        if (word) {
            if (fd_dma && fd_store && (dmacon & 0x0210) == 0x0210) {
                if (!(dsklen & 0x4000)) { uint32_t a = dskpt & chip_mask() & ~1u; chip[a] = fd_sh >> 8; chip[a + 1] = (uint8_t)fd_sh; n_fd_words++; }
                dskpt += 2;
                if (--fd_left <= 0) { fd_dma = false; n_fd_blk++; intreq |= 0x0002; irq_update(t); }
            }
        }
        fd_weq = eq;
        if ((fd_n & 7) == 0) dskbytr = 0x8000 | (fd_sh & 0xFF);
    }
    void dsklen_wr(double t, uint16_t w) {
        bool start = (w & 0x8000) && (dsklen & 0x8000) && !fd_dma;
        dsklen = w;
        if (!(w & 0x8000)) { fd_dma = false; return; }
        if (start) {
            fd_dma = true; fd_left = w & 0x3FFF; fd_store = !(adkcon & 0x0400) || (w & 0x4000); n_fd_start++;
            char b[160]; snprintf(b, sizeof b, "disk DMA %s: track %d (cylinder %d), %d words to $%06X, sync $%04X%s, motor %d, drive %sselected\n", (w & 0x4000) ? "WRITE" : "read",
                                  fd_cyl * 2 + ((fd_prb & 4) ? 0 : 1), fd_cyl, fd_left, dskpt, dsksync, (adkcon & 0x0400) ? " (word sync)" : "", fd_motor, fd_sel() ? "" : "not ");
            fd_note += b;
            if (fd_left == 0) { fd_dma = false; n_fd_blk++; intreq |= 0x0002; irq_update(t); }
        }
    }
    // results
    uint16_t dmacon = 0, adkcon = 0, color0 = 0, cop1h = 0, cop1l = 0, bplcon0 = 0;
    long n_vbl = 0, n_custom_w = 0, n_cia_tod = 0;
    bool done = false; int done_code = 0;
    int beam_v = 0, beam_h = 0; bool lof = false;
    std::string serial;
    uint32_t tod[2] = {0, 0};
    bool drop_armed = false; int drop_reg = 0, drop_n = 0; long n_dropped = 0;
    int tod_rate = 1000, tod_drop = 0, tod_acc = 0; bool tod_stop = false, tod_strict = false; long n_tod_ticks = 0;
    bool f_cfg = false, f_shut = false; uint8_t f_base = 0;      // the board in front of the adapter
    bool cfgin_n() const { return front && !f_cfg && !f_shut; }
    bool overlay() const { return ovl(); }
    uint32_t chip_mask() const { return chip_size - 1; }
    uint16_t ena() const { return intena; }
    uint16_t req() const { return intreq_now(); }
    int level() const { return ipl_goal; }
    uint32_t xbase() const { return x_cfg ? (uint32_t)x_base << 16 : 0; }

    // called once per system clock: the beam.  A colour clock is 24 system clocks.
    // irq_rand=N (session A7-guru, for rom/irqs.s): in one colour clock in N, at random, one of nine requests is
    // raised: SOFT and DSKBLK (level 1), PORTS (2), VERTB and BLIT (3), AUD0 (4), RBF and DSKSYN (5), EXTER (6).
    int irq_rand = 0; long n_irq_rand = 0;
    void beam(double t) {
        if (++h_cnt < 24) return;
        h_cnt = 0;
        if (irq_rand && rnd() % (uint32_t)irq_rand == 0 && !in_reset()) {
            static const uint16_t bit[9] = {0x0004, 0x0002, 0x0008, 0x0020, 0x0040, 0x0080, 0x0800, 0x1000, 0x2000};
            intreq |= bit[rnd() % 9]; n_irq_rand++; irq_update(t);
        }
        if (++beam_h < 227) return;
        beam_h = 0; tod[1] = (tod[1] + 1) & 0xFFFFFF;
        if (++beam_v == 313) {
            beam_v = 0; lof = !lof; n_vbl++;
            // CIA A's time-of-day counter counts the power supply's ticks: tod_rate thousandths of a tick per frame
            // (1000: 50 Hz; tb_boot's todrate=), each tick lost with a chance of tod_drop in 1000 (toddrop=)
            for (tod_acc += tod_rate; tod_acc >= 1000; tod_acc -= 1000)
                if (!tod_drop || (int)(rnd() % 1000) >= tod_drop) { if (!tod_stop) tod[0] = (tod[0] + 1) & 0xFFFFFF; n_tod_ticks++; }
            if (!in_reset()) { intreq |= 0x0020; irq_update(t); }
        }
    }
    bool in_reset() const { return s_reset; }

    void reset_chips() override {
        AmigaModel::reset_chips();
        dmacon = 0; adkcon = 0; f_cfg = f_shut = false;
        dsklen = 0; fd_dma = false; fd_motor = false; fd_prb = 0xFF;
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
        case 0x004: if (agnus) return (uint16_t)(((cb_slot / 227) % 313) >> 8);
                    return (lof ? 0x8000 : 0) | (beam_v >> 8);       // (PAL Agnus of the first chip set)
        case 0x006: if (agnus) return (uint16_t)((((cb_slot / 227) % 313) & 0xFF) << 8 | (cb_slot % 227));
                    return (beam_v & 0xFF) << 8 | (beam_h & 0xFF);
        case 0x00A: case 0x00C: return 0;
        case 0x010: return adkcon;
        case 0x016: return 0xFF00;                                   // no button pressed
        case 0x018: return 0x3800;                                   // the transmitter is empty, the receive line idle
        case 0x01A: { uint16_t v = dskbytr | (fd_dma && (dmacon & 0x0210) == 0x0210 ? 0x4000 : 0) | ((dsklen & 0x4000) ? 0x2000 : 0) | (fd_weq ? 0x1000 : 0);
                      dskbytr &= 0x00FF; return adf.empty() ? 0 : v; }   // (no disk: no data)
        case 0x008: return fd_sh;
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
        case K_IACK: if (iack_rom) { uint32_t o = a & rom_mask; n_iack_rom++;
                         if (iack_force >= 0) { int v = iack_force; iack_force = -1; n_iack_forced++; return (uint16_t)v; }   // (a fault, tb_boot's iackval=)
                         return (rom[o] << 8) | rom[o + 1]; } return AmigaModel::read16(a);
        case K_XCFG: case K_XBOARD: return AmigaModel::read16(a);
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
            case 0x020: dskpt = (dskpt & 0x0000FFFF) | (uint32_t)(w & 0x001F) << 16; break;
            case 0x022: dskpt = (dskpt & 0xFFFF0000) | (w & 0xFFFE); break;
            case 0x024: dsklen_wr(now, w); break;
            case 0x07E: dsksync = w; break;
            case 0x080: cop1h = w; break; case 0x082: cop1l = w; break;
            case 0x096: setclr(dmacon, w); dmacon &= 0x07FF; break;
            case 0x09A: setclr(intena, w); break;
            case 0x09C: setclr(intreq, w); break;
            case 0x09E: setclr(adkcon, w); break;
            case 0x100: bplcon0 = w; break;
            case 0x08E: diwstrt = w; break; case 0x090: diwstop = w; break;
            case 0x092: ddfstrt = w; break; case 0x094: ddfstop = w; break;
            case 0x180: color0 = w; break;
            case 0x1FE: if ((w & 0xFFF0) == 0xB640) { done = true; done_code = w & 15; } break;   // (tb/boot/rom/slot.s: the end)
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
            uint8_t ddr = cia[0][2], in = 0xEB;
            if (!adf.empty()) {
                in = 0xFF;
                if (fd_sel()) { if (fd_motor) in &= ~0x20; if (fd_cyl == 0) in &= ~0x10; in &= ~0x08; if (fd_chng) in &= ~0x04; }
            }
            return (cia[0][0] & ddr) | (in & ~ddr);
        }
        return AmigaModel::cia_rd(n, reg);
    }
    void cia_wr(int n, int reg, uint8_t v) override {
        // (a fault, tb_boot's ciadrop=REG,N: CIA A does not take the Nth write to this register once the fault is armed)
        if (n == 0 && drop_armed && reg == drop_reg && --drop_n == 0) { drop_armed = false; n_dropped++; return; }
        if (reg >= 8 && reg <= 10) {
            int s = 8 * (reg - 8); tod[n] = (tod[n] & ~(0xFFu << s)) | ((uint32_t)v << s);
            // (todstrict=1: as an 8520 does it, a write of the high or middle byte stops CIA A's counter until the low byte is written)
            if (n == 0 && tod_strict) tod_stop = reg != 8;
            return;
        }
        AmigaModel::cia_wr(n, reg, v);
        if (n == 1 && (reg == 1 || reg == 3)) fd_ports(now);
    }
private:
    int h_cnt = 0;
};
