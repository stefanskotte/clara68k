// Model of the Amiga side of the Base64 adapter, for the Verilator bench.
//
// Written from scratch for this project (clean-room rule in CLAUDE.md), from
// docs/ADAPTER_SPEC.md and docs/ADAPTER_ARCH.md section 8, which are written
// from the MC68000 User's Manual (bus cycles and the timing table of the
// 8 MHz part), the Amiga Hardware Reference Manual (memory map, CIA and
// custom chip registers) and the board's documentation (bus switches).  Two
// first values are jbilander's, from his test bench (docs/THIRD_PARTY.md):
// DTACK 294 ns and read data 400 ns after AS.
//
// The end of a cycle answered with VPA (24 December 2026, after the first fault on hardware: CIA timer
// tests failed on a tester's board).  Until then the model took a CIA write at E's falling edge
// whatever the adapter did with its lines in that very moment.  Now it is strict, as a board that loses
// such a write would be: when E falls in a cycle answered with VPA, AS, the data strobes, R/W, VMA, the
// address and (in a write) the data must all still stand, and stay as they are for E_HOLD ns.  A write
// whose lines do not stand so is LOST: the CIA does not take it.  Where the numbers come from:
//   - address and R/W 30 ns, write data 30 ns: the MC68000 User's Manual's table for the 8 MHz part
//     ("E low to control, address bus invalid", "E low to data-out invalid");
//   - VMA 60 ns: jbilander's Base64 gateware, which holds VMA half a clock of 7M past E's fall and says
//     why (CIA writes lost on some remade A500 boards; docs/THIRD_PARTY.md);
//   - AS and the data strobes 30 ns (E_HOLD): AN ASSUMPTION.  The manual does not ask for it: its table
//     lets a 68000 take AS and the strobes away from 70 ns before E's fall to 70 ns after it, and
//     Commodore's documentation names only the address and VMA for the CIAs' selects.  The same gateware
//     holds AS, the strobes, R/W and the data together with VMA; the model takes the manual's 30 ns for
//     "control" to cover the strobes too.  The upper limit stays the manual's: 70 ns after E's fall;
//   - a CIA that is read drives its data until CIA_TDR (10 ns) after E falls, whatever the strobes do:
//     an assumption too (the 8520's timing diagram in the A500/A2000 Technical Reference has the time,
//     its number is not legible there); 10 ns is what 6800-family parts of that time give.
//
// Time is in nanoseconds.  The bench calls
//   pins(t, p)     when the adapter's pins have changed (t = the clock edge + the output delay)
//   inputs(t)      to learn what the adapter's input pins show at time t
// and the model checks every 68000 cycle against the rules listed in
// tb/adapter/README.md, serves Chip RAM, the ROM (with the overlay), two CIAs,
// a few custom chip registers and the bench's own registers.
//
// Session A2 parts: 7M, bus switches, the checker, decoder with DTACK and wait
// clocks, Chip RAM, ROM with overlay, the console, E and VPA/VMA cycles with
// plain CIA registers, reset in both directions.  Session A3 adds the CIAs'
// timers and interrupt registers, the interrupt lines with the acknowledge
// cycle, the second bus master.  The CIA and interrupt register behaviour is
// from the Amiga Hardware Reference Manual (the 8520 appendix and the chapter
// on the interrupt registers), in this project's own words.
#pragma once
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <cmath>
#include <functional>
#include <string>
#include <vector>

struct AdapterPins {             // what the adapter drives at its own pins
    uint32_t a = 0;              // A23..A1 as a byte address (bit 0 = 0)
    bool     a_en = false;
    uint16_t d = 0;
    uint16_t d_en = 0;           // per bit
    bool as_n = true, uds_n = true, lds_n = true, rw = true, ctl_en = false;
    uint8_t fc = 0;  bool fc_en = false;
    bool vma_n = true, vma_en = false;
    bool e = false, bg_n = true;
    bool cfgout_n = true;        // the autoconfig chain's output
    bool reset_low = false, halt_low = false;                                 // open drain: driven low
    bool sw_d_hi = false, sw_d_lo = false, sw_ctl = false, sw_a_hi = false, sw_a_lo = false;   // switch on
};

struct AdapterInputs {           // what the adapter's input pins show
    bool     dtack_n, vpa_n, berr_n, br_n, bgack_n, reset_n, halt_n;
    uint8_t  ipl_n;
    uint16_t d;
};

class AmigaModel {
public:
    // ---- settings
    double period7 = 140.97;     // PAL 7M
    int    phase = 0;            // 7M rises at system clock `phase` of every 12
    double skew7 = 0.0;          // ... plus this
    double buf7 = 6.0;           // the Schmitt buffer between 7M and the FPGA's pin
    double t_dtack = 294.0;      // DTACK low after AS low
    double t_data = 400.0;       // read data valid after AS low
    double t_vpa = 60.0;         // VPA low after AS low
    int    wait_base = 0;        // extra clocks of 7M before DTACK and the data, every cycle
    int    wait_rand = 0;        // ... plus 0..wait_rand at random
    double t_ipl = 100.0;        // the IPL lines follow a change of the requests after this time ...
    bool   ipl_fix = false;      // the skew is not random: line 0 first, line 1 half of ipl_skew later, line 2 last
    int    ipl_skew = 0;         // ... plus 0..ipl_skew ns at random, each line for itself
    int    br_rand = 0;          // the second master asks for the bus at random, about every 2 x br_rand clocks of 7M
    bool   br_early = false;     // a faulty second master: it takes the bus on BR, without waiting for BG
    uint32_t chip_size = 0x80000;
    bool   verbose = false;
    int    max_errors = 20;
    double e_hold = 30.0;        // E_HOLD: what must stand after E falls in a cycle answered with VPA (see the head of this file;
                                 // 0: the model as it was before, which takes the write whatever moves)
    bool   cyc_dump = false;     // print every bus cycle when it ends (tb/adapter/vpa_account.py reads the lines)
    double dump_from = -1, dump_to = -1;   // print the adapter's pin changes in this span of time

    // ---- results
    int errors = 0;
    long n_read = 0, n_write = 0, n_byte = 0, n_word = 0, n_cia = 0, n_wait = 0, n_late = 0, n_unmapped = 0,
         n_berr = 0, n_abort = 0, n_e = 0, n_iack = 0, n_avec = 0, n_spur = 0,
         n_grant = 0, n_noack = 0, n_mcyc = 0, n_rmw = 0;
    long   n_lost = 0;           // CIA writes the model did not take, because a line did not stand after E fell
    long   n_vpa7 = 0;           // clocks of 7M that the cycles answered with VPA took, AS low to AS high, rounded up (for the accounts)
    long   n_qpush = 0, n_qwait = 0; int n_qmax = 0;                 // the adapter's write queue, counted by the bench
    long   cev[10] = {0};        // the caches' events (b64_ports.v `ev`), counted by the bench
    long   n_away = 0;           // marks of the test ROM seen while another master had the bus (counted by the bench)
    long   n_xcfg = 0;           // cycles to the autoconfig registers of the model's own board
    // the record of the bus cycles, for the check of the debug channel (dbg_check.h)
    struct Cyc { uint32_t a; uint16_t d; bool we, uds, lds; int fc; char how; int n, g; };
    std::vector<Cyc> log; long log_base = 0, log_n = 0;       // the last ones, and how many there were before
    long   kn[6] = {0};                                       // ended cycles: reads, writes, VPA, acknowledge, BERR, cut
    long   n_rcut = 0;
    long   kn_pf = 0;                                         // ... instruction fetches among the reads
    uint32_t last_berr = 0; uint16_t last_col = 0; uint8_t last_pra = 0;
    bool   plain = false;                                     // the adapter is the PLAIN build
    int    sel = 0;                                           // what the small ROM is to do (register $3A)
    // the ROM link's check (link_check.h): told of every cycle's end, and of the program's phases (register $3C)
    std::function<void(const Cyc&)> on_cycle; std::function<void(int)> on_phase;
    uint16_t link_n = 0;                                      // reads of the windows so far
    bool   bus_away() const { return bgack_low; }
    void   bench_err(double t, const char *msg) { err(t, "%s", msg); }
    std::string console;
    bool finished = false; int exit_code = -1;
    int  boots = 0;              // times the RESET line went high
    long ri_len = 0;             // length of the last RESET pulse the adapter drove, in clocks of 7M

    std::vector<uint8_t> rom, chip;

    AmigaModel() { }
    void init(uint32_t seed) {
        rng = seed ? seed : 1;
        chip.resize(chip_size);
        for (auto &b : chip) b = rnd();                   // RAM holds anything after power-up
        P = period7 / 12.0;
        reset_chips();
    }
    bool load_rom(const char *path) {
        FILE *f = fopen(path, "rb"); if (!f) return false;
        rom.assign(0x80000, 0xFF);
        size_t n = fread(rom.data(), 1, rom.size(), f); fclose(f);
        rom_mask = n <= 0x40000 ? 0x3FFFF : 0x7FFFF;       // a 256 KB ROM appears twice
        return n > 8;
    }

    // ---------------------------------------------------------------- 7M
    double rise_before(double t) const {                   // the last rising edge of 7M at or before t
        double t0 = phase * P + skew7;
        return t0 + std::floor((t - t0) / period7) * period7;
    }
    double fall_before(double t) const { return rise_before(t - period7 / 2) + period7 / 2; }
    bool   clk7(double t) const { return t - rise_before(t) < period7 / 2; }

    // ------------------------------------------------------------ inputs
    bool pin_7m(double t) const { return clk7(t - buf7); }   // the 7M pin behind the Schmitt buffer
    AdapterInputs inputs(double t) {
        run_to(t);
        AdapterInputs in;
        in.dtack_n = !(dtack_low && t >= t_dtack_at);
        in.vpa_n   = !(vpa_low && t >= t_vpa_at);
        in.berr_n  = !(berr_low && t >= t_dtack_at);
        in.br_n = !br_low; in.bgack_n = !bgack_low;
        for (int i = 0; i < 3; i++) if (ipl_line[i] != ipl_next[i] && t >= ipl_at[i]) ipl_line[i] = ipl_next[i];
        in.ipl_n = 7 & ~(ipl_line[0] | ipl_line[1] << 1 | ipl_line[2] << 2);
        in.reset_n = !(cur.reset_low || pull_reset);
        in.halt_n  = !(cur.halt_low || pull_halt || halt_ext || (berr_halt && berr_low && t >= t_dtack_at));
        // the data pins: the adapter's own level where it drives, the Amiga's through a switch that
        // is on, otherwise nothing defined
        uint16_t am = amiga_data(t), v = 0;
        for (int b = 0; b < 16; b++) {
            bool sw = b >= 8 ? cur.sw_d_hi : cur.sw_d_lo;
            bool bit;
            if (cur.d_en >> b & 1) bit = cur.d >> b & 1;
            else if (sw && am_drive(t)) bit = am >> b & 1;
            else bit = rnd() & 1;
            v |= (uint16_t)bit << b;
        }
        in.d = v;
        return in;
    }

    // -------------------------------------------------------------- pins
    void pins(double t, const AdapterPins &p) {
        run_to(t);
        AdapterPins o = cur; cur = p;
        now = t;
        if (dump_from >= 0 && t >= dump_from && t <= dump_to && memcmp(&o, &p, sizeof p))
            fprintf(stderr, "%10.1f  +%5.1f after 7M %s  A=%06X%s D=%04X/%04X AS=%d UDS=%d LDS=%d RW=%d FC=%d VMA=%d E=%d  sw d=%d%d a=%d%d%d  RST=%d HLT=%d | DTACK=%d VPA=%d\n",
                    t, clk7(t) ? t - rise_before(t) : t - fall_before(t), clk7(t) ? "rise" : "fall", p.a, p.a_en ? "" : "(z)", p.d, p.d_en,
                    p.as_n, p.uds_n, p.lds_n, p.rw, p.fc, p.vma_n, p.e, p.sw_d_hi, p.sw_d_lo, p.sw_ctl, p.sw_a_hi, p.sw_a_lo,
                    !p.reset_low, !p.halt_low, !(dtack_low && t >= t_dtack_at), !(vpa_low && t >= t_vpa_at));
        // ---- the socket's view, through the switches
        bool as_l  = p.ctl_en && p.sw_ctl && !p.as_n;
        bool uds_l = p.ctl_en && p.sw_ctl && !p.uds_n;
        bool lds_l = p.ctl_en && p.sw_ctl && !p.lds_n;
        bool rw    = !(p.ctl_en && p.sw_ctl) || p.rw;
        bool a_vis = p.a_en && p.sw_ctl && p.sw_a_hi && p.sw_a_lo;
        bool vma_l = p.vma_en && !p.vma_n;
        // ---- arbitration: nothing is driven and every switch is off while the bus is granted
        if (!p.bg_n || bgack_low) {
            if (p.a_en || p.ctl_en || p.fc_en || p.vma_en || p.d_en || p.sw_ctl || p.sw_a_hi || p.sw_a_lo || p.sw_d_hi || p.sw_d_lo)
                err(t, "the adapter drives the bus or has a switch on while the bus is granted (BG %s, BGACK %s)",
                    p.bg_n ? "high" : "low", bgack_low ? "low" : "high");
        }
        if (!p.bg_n && o.bg_n) {
            if (!br_low) err(t, "BG went low without BR");
            if (s_as) err(t, "BG went low during a cycle");
            if (rmw_win && rmw_open) err(t, "the bus was granted between the read and the write of a read-modify-write");
            t_bg_fall = t;
        }
        // a strobe driven low behind a switch that is off is a cycle the Amiga cannot see
        if (p.ctl_en && !p.sw_ctl && (!p.as_n || !p.uds_n || !p.lds_n)) err(t, "a strobe is low with its bus switch off");
        if (in_reset_hold && p.reset_low) {
            if (p.ctl_en || p.a_en || p.d_en || p.sw_ctl || p.sw_a_hi || p.sw_a_lo || p.sw_d_hi || p.sw_d_lo)
                err(t, "the bus is driven or a switch is on during the power-up hold");
        }
        // ---- changes of address, function code, data, R/W
        if (a_vis != s_a_vis || (a_vis && p.a != s_a)) {
            if (s_as) err(t, "the address changed while AS was low");
            else if (t - t_as_rise < 30.0 - EPS && seen_cycle) err(t, "address changed %.1f ns after AS went high (minimum 30)", t - t_as_rise);
            if (e_xfer_t > 0 && t - e_xfer_t < 30.0 - EPS) err(t, "address changed %.1f ns after E fell (minimum 30)", t - e_xfer_t);
            t_addr = t;
        }
        if (p.fc_en != o.fc_en || p.fc != o.fc) {
            if (s_as) err(t, "the function code changed while AS was low");
            t_fc = t;
        }
        bool d_drv = p.d_en != 0;
        if (p.d_en != o.d_en || (d_drv && p.d != o.d)) {
            if (s_uds || s_lds) { if (s_write) err(t, "write data changed while a data strobe was low"); }
            else if (s_write_hold && t - t_ds_rise < 40.0 - EPS) err(t, "write data changed %.1f ns after the strobes went high (minimum 40)", t - t_ds_rise);
            if (e_xfer_t > 0 && t - e_xfer_t < 30.0 - EPS) err(t, "write data changed %.1f ns after E fell (minimum 30)", t - e_xfer_t);
            t_dout = t;
            if (!d_drv) s_write_hold = false;
        }
        if (d_drv && (p.sw_d_hi || p.sw_d_lo) && am_drive(t)) err(t, "the adapter and the Amiga both drive the data bus");
        if (rw != s_rw) {
            if (!rw) {                                     // R/W falls
                if (a_vis && t - t_addr < 20.0 - EPS) err(t, "R/W low %.1f ns after the address (minimum 20)", t - t_addr);
                if (s_as && t - t_as_fall > 20.0 + EPS) err(t, "R/W fell %.1f ns after AS (maximum 20)", t - t_as_fall);
            } else {
                if (s_as || s_uds || s_lds) err(t, "R/W went high while a strobe was low");
                else if (t - t_ds_rise < 40.0 - EPS && seen_cycle) err(t, "R/W high %.1f ns after the strobes (minimum 40)", t - t_ds_rise);
            }
            t_rw = t;
        }
        // ---- E
        if (p.e != o.e) {
            n_e++;
            double dt = t - fall_before(t);
            if (dt < -EPS || dt > 55.0) err(t, "E changed %.1f ns after 7M's falling edge (0 to 55)", dt);
            if (t_e > 0) {
                double w = (t - t_e) / period7;
                double want = p.e ? 6.0 : 4.0;             // low for 6 clocks, high for 4
                if (std::fabs(w - want) > 0.01) err(t, "E was %s for %.2f clocks of 7M (must be %.0f)", p.e ? "low" : "high", w, want);
            }
            t_e = t;
            if (p.e) {                                     // E rises
                if (vma_l && t - t_vma_fall < 200.0 - EPS) err(t, "VMA low only %.1f ns before E rose (minimum 200)", t - t_vma_fall);
                e_high_with_vma = vma_l && s_as;
                if (e_high_with_vma) cia_read_setup(t);
            } else {                                       // E falls: the transfer of a VPA cycle
                cia_tick();                                  // the timers count E
                if (vma_l && s_as && cyc_vpa && e_high_with_vma) {
                    e_xfer_t = t;
                    // the transfer is made when everything has stood for E_HOLD (run_to); a reset cuts it
                    if (e_hold > 0 && !(p.reset_low || pull_reset || t_reset_fall > t_as_fall)) { xfer_pend = true; xfer_lost = false; xfer_until = t + e_hold; xfer_p = o; xfer_p.e = p.e; }
                    else if (cyc_kind == K_CIA) cia_transfer(t, p);
                    // a CIA that is read stops driving soon after E has fallen, whatever the strobes do
                    if (cyc_kind == K_CIA && !s_write && rd_active) { rd_active = false; t_drive_to = t + CIA_TDR; }
                }
                e_high_with_vma = false;
                irq_update(t);
            }
        }
        // ---- after E has fallen in a cycle answered with VPA: nothing of the cycle may move for E_HOLD
        if (xfer_pend) {
            const char *what = nullptr;
            if (as_l != s_as) what = "AS";
            else if (uds_l != s_uds || lds_l != s_lds) what = "a data strobe";
            else if (rw != s_rw) what = "R/W";
            else if (vma_l != s_vma) what = "VMA";
            else if (a_vis != s_a_vis || (a_vis && p.a != s_a)) what = "the address";
            else if (s_write && (p.d_en != xfer_p.d_en || p.d != xfer_p.d || p.sw_d_hi != xfer_p.sw_d_hi || p.sw_d_lo != xfer_p.sw_d_lo)) what = "the write data";
            if (what && !xfer_lost) {
                xfer_lost = true;
                bool w = s_write && cyc_kind == K_CIA;
                if (w) n_lost++;
                err(t, "%s changed %.1f ns after E fell in a cycle answered with VPA (everything must stand for %.0f ns)%s",
                    what, t - e_xfer_t, e_hold, w ? ": the CIA does not take the write" : "");
            }
        }
        // ---- VMA
        if (vma_l != s_vma) {
            if (vma_l) {
                double dt = t - fall_before(t);
                if (dt < -EPS || dt > 70.0) err(t, "VMA fell %.1f ns after 7M's falling edge (0 to 70)", dt);
                if (!s_as || !(vpa_low && t >= t_vpa_at)) err(t, "VMA asserted outside a cycle answered with VPA");
                if (p.e) err(t, "VMA asserted while E was high");
                t_vma_fall = t;
            } else {
                if (e_xfer_t > 0 && t - e_xfer_t < 60.0 - EPS) err(t, "VMA high %.1f ns after E fell (the adapter must hold it half a clock)", t - e_xfer_t);
                if (cyc_vpa && s_as) err(t, "VMA went high before the end of the cycle");
            }
            s_vma = vma_l;
        }
        // ---- strobes
        bool ds = uds_l || lds_l, s_ds = s_uds || s_lds;
        bool as_fell = as_l && !s_as;
        if (as_l && !s_as) as_fall(t, p, a_vis, rw);
        if (ds && !s_ds) ds_fall(t, p, uds_l, lds_l);
        else if (ds && (uds_l != s_uds || lds_l != s_lds)) err(t, "a data strobe changed during a cycle");
        if (!ds && s_ds) ds_rise(t, o);
        if (!as_l && s_as) as_rise(t);
        if (ds && !as_l) err(t, "a data strobe is low without AS");
        s_as = as_l; s_uds = uds_l; s_lds = lds_l; s_rw = rw; s_a_vis = a_vis; s_a = p.a;
        // ---- reset and halt lines
        bool rl = p.reset_low || pull_reset;
        if (rl && !s_reset) {
            t_reset_fall = t; reset_by_adapter = p.reset_low && !pull_reset;
            if (reset_by_adapter && !in_reset_hold && as_l) err(t, "the adapter drives RESET while a cycle runs");
            reset_chips();
        }
        if (!rl && s_reset) {
            boots++;
            if (reset_by_adapter && !in_reset_hold) ri_len = std::lround((t - t_reset_fall) / period7);
            if (in_reset_hold) {
                if (p.halt_low) err(t, "RESET and HALT must be let go together after the power-up hold");
                in_reset_hold = false; t_hold_over = t;
                if (verbose) fprintf(stderr, "[%.0f] power-up hold over\n", t);
            }
        }
        // (a reset from outside comes at any moment: the adapter sees it a few system clocks later,
        // so a cycle may still start within one clock of 7M; its own reset pulse gets no such grace)
        if (rl && as_fell && !in_reset_hold && (reset_by_adapter || t - t_reset_fall > period7))
            err(t, "a cycle started while RESET was low (%.0f ns after it fell)", t - t_reset_fall);
        // HALT alone: the cycle in progress ends, and one that was about to start may still start
        if (halt_ext && as_fell && t - t_halt_fall > 2 * period7) err(t, "a cycle started while HALT was low");
        if (p.halt_low && !o.halt_low && !in_reset_hold) halted_seen = true;
        s_reset = rl;
    }

    // called once per system clock by the bench
    void tick(double t) {
        run_to(t);
        master(t);
        if (pull_at > 0 && t >= pull_at) {
            AdapterPins p = cur; pull_reset = true; pull_halt = pull_with_halt; pull_until = t + pull_len * period7; pull_at = 0;
            pins(t, p);
        }
        if (halt_at > 0 && t >= halt_at) { halt_ext = true; t_halt_fall = t; halt_at = 0; }
        if (halt_ext && t >= halt_until) halt_ext = false;
        if (pull_reset && t >= pull_until) {
            AdapterPins p = cur; pull_reset = false; pull_halt = false;
            pins(t, p);
        }
    }
    // HALT pulled low alone (bench register $28), and HALT together with BERR (register $2C)
    bool   halt_ext = false, berr_halt = false; double halt_at = 0, halt_until = 0, t_halt_fall = -1e9; long n_haltgrant = 0;
    bool   power_up_done() const { return !in_reset_hold; }
    bool   halted_seen = false;
    double t_hold_over = -1;
    // the reset the model pulls
    bool pull_reset = false, pull_halt = false, pull_with_halt = false; double pull_at = 0, pull_until = 0; int pull_len = 0;

    // a bitstream is loaded while the Amiga runs: the adapter lets go of everything (the machine keeps its
    // RAM), and then starts as at power-up
    void unplug(double t) {
        AdapterPins z; z.sw_ctl = z.sw_a_hi = z.sw_a_lo = z.sw_d_hi = z.sw_d_lo = false;
        cur = z; run_to(t);
        s_as = s_uds = s_lds = false; s_rw = true; s_a_vis = false; s_vma = false; seen_cycle = false; s_write_hold = false;
        rd_active = false; dtack_low = vpa_low = berr_low = false; t_release = -1; cyc_vpa = cyc_berr = false;
        e_high_with_vma = false; e_xfer_t = -1; xfer_pend = false; held = held_prev = false; t_e = -1; t_addr = t_fc = t_dout = t_rw = t_as_fall = t_as_rise = t_ds_fall = t_ds_rise = -1e9;
        log.clear(); log_base = log_n; for (long &q : kn) q = 0; kn_pf = 0; console.clear();
    }
    // the moment the new bitstream starts: the Amiga must be in reset from then on
    void replug(double t, const AdapterPins &p) {
        if (!p.reset_low || !p.halt_low) err(t, "RESET and HALT are not driven low when the configuration ends");
        if (p.a_en || p.ctl_en || p.fc_en || p.vma_en || p.d_en || p.sw_ctl || p.sw_a_hi || p.sw_a_lo || p.sw_d_hi || p.sw_d_lo)
            err(t, "the bus is driven or a switch is on when the configuration ends");
        if (!p.bg_n) err(t, "BG is low when the configuration ends");
        if (!p.cfgout_n) err(t, "the autoconfig chain is let through when the configuration ends");
        cur = p; s_reset = true; in_reset_hold = true; t_reset_fall = t; reset_by_adapter = true;
        reset_chips();
    }

    // power-up: RESET and HALT are low from the first moment
    void power_up(const AdapterPins &p) {
        cur = p; s_reset = true; in_reset_hold = true; t_reset_fall = 0; reset_by_adapter = true;
        if (!p.reset_low || !p.halt_low) err(0, "RESET and HALT are not driven low at power-up");
    }

    void summary(FILE *f) const {
        fprintf(f, "cycles: %ld read, %ld write (%ld byte, %ld word), %ld CIA, %ld bus error, %ld ended by reset; "
                   "%ld wait clocks, %ld recognised a clock late; %ld to unmapped addresses; E edges %ld; resets seen %d; "
                   "interrupt acknowledges %ld (%ld autovector, %ld spurious); bus granted %ld times (%ld cycles of the other master), "
                   "%ld requests withdrawn; read-modify-write pairs watched %ld; queued writes %ld (most waiting %d, %ld clocks waited for room); checker errors %d\n",
                n_read, n_write, n_byte, n_word, n_cia, n_berr, n_abort, n_wait, n_late, n_unmapped, n_e, boots,
                n_iack, n_avec, n_spur, n_grant, n_mcyc, n_noack, n_rmw, n_qpush, n_qmax, n_qwait, errors);
    }

private:
    static constexpr double EPS = 0.01;
    double P = 140.97 / 12, now = 0;
    uint32_t rng = 1, rom_mask = 0x7FFFF;
    uint32_t rnd() { rng ^= rng << 13; rng ^= rng >> 17; rng ^= rng << 5; return rng; }
    AdapterPins cur;
    // socket state
    bool s_as = false, s_uds = false, s_lds = false, s_rw = true, s_a_vis = false, s_vma = false, s_reset = false;
    uint32_t s_a = 0;
    bool s_write = false, s_write_hold = false, seen_cycle = false;
    double t_addr = -1e9, t_fc = -1e9, t_dout = -1e9, t_rw = -1e9, t_as_fall = -1e9, t_as_rise = -1e9,
           t_ds_fall = -1e9, t_ds_rise = -1e9, t_e = -1, t_vma_fall = -1e9, e_xfer_t = -1, t_reset_fall = 0;
    bool in_reset_hold = true, reset_by_adapter = false, e_high_with_vma = false;
    static constexpr double CIA_TDR = 10.0;              // a CIA's read data after E falls (see the head of this file)
    bool xfer_pend = false, xfer_lost = false; double xfer_until = 0; AdapterPins xfer_p;   // the transfer at E's fall, not made yet
    bool held = false, held_prev = false;                // this cycle's (the one before's) strobes stood past E's fall: it ends a clock of 7M later
    // the cycle in progress
    enum { K_NONE, K_RAM, K_ROM, K_CIA, K_CUSTOM, K_BENCH, K_BERR, K_UNMAPPED, K_IACK, K_XCFG, K_XBOARD, K_NOANS };
    // An expansion board of the model's own, behind the adapter in the autoconfig chain (64 KB, Zorro II,
    // manufacturer 2011, product $42).  It is at $E80000 while the adapter's chain output is low and it
    // is neither configured nor shut up.  Configured, it has a constant word at its base and a word
    // that can be written at base + 2.
    long n_rom = 0;                                         // read cycles that the ROM answered
    bool x_cfg = false, x_shut = false; uint8_t x_base = 0; uint16_t x_reg = 0;
    bool x_waits() const { return !cur.cfgout_n && !x_cfg && !x_shut; }
    int cyc_kind = K_NONE; uint32_t cyc_a = 0; bool cyc_uds = false, cyc_lds = false, cyc_done = false, cyc_aborted = false;
    int cyc_fc = 0; uint16_t cyc_do = 0;
    bool cyc_vpa = false, cyc_berr = false;              // how this cycle is answered
    bool dtack_low = false, vpa_low = false, berr_low = false;
    double t_dtack_at = 0, t_vpa_at = 0, t_valid = 0, t_drive_from = 0, t_drive_to = -1, t_release = -1;
    bool rd_active = false; uint16_t rd_value = 0; int cyc_waits = 0;
    // devices
    uint8_t cia[2][16];
    uint16_t cia_t[2][2], cia_latch[2][2];               // timers A and B and their latches
    uint8_t  cia_icr[2], cia_mask[2], cia_icr_read[2];   // interrupt data and mask; the data bits a read in progress has shown
    uint16_t intena = 0, intreq = 0;
    // interrupts: the level the requests ask for, and the three lines that follow it
    int  ipl_goal = 0, force_ipl = 0;
    bool ipl_line[3] = {false, false, false}, ipl_next[3] = {false, false, false}; double ipl_at[3] = {0, 0, 0};
    // the second bus master
    enum { M_IDLE, M_REQ, M_OWN, M_DROP };
    static constexpr uint32_t M_COUNT = 0x34000, M_DATA = 0x34010, RMW_ADDR = 0x34200;
    int    mst = M_IDLE, m_cycles = 0, m_i = 0, br_rom = 0;
    bool   br_low = false, bgack_low = false, m_noack = false, m_script = false, m_late = false, m_slow = false;
    double m_at = 0, m_t0 = 0, t_br_fall = 0, t_bg_fall = 0, t_bgack_fall = 0;
    double sc_at = 0; int sc_cycles = 1; bool sc_noack = false;      // the test ROM's own request
    bool   rmw_win = false, rmw_open = false;
    static constexpr uint32_t SNAP_ADDR = 0x3441E;
    uint16_t snap = 0;
    int  iack_mode = 0, iack_vector = 0x40, last_iack = 0;   // how the next acknowledge is answered: 0 VPA, 1 DTACK and a vector, 2 BERR
    bool ovl() const { return !(cia[0][2] & 1) || (cia[0][0] & 1); }      // CIA-A port A bit 0, pulled up while it is an input

    void reset_chips() {
        memset(cia, 0, sizeof cia); intena = 0; intreq = 0;
        for (int n = 0; n < 2; n++) { cia_t[n][0] = cia_t[n][1] = cia_latch[n][0] = cia_latch[n][1] = 0xFFFF; cia_icr[n] = cia_mask[n] = cia_icr_read[n] = 0; }
        force_ipl = 0; iack_mode = 0;
        x_cfg = x_shut = false;                           // every board is unconfigured after a reset
        irq_update(now);
        // a device on the bus lets go of it when it is reset
        halt_ext = false; halt_at = 0; berr_halt = false;
        if (mst != M_IDLE && mst != M_DROP && (!cur.bg_n || bgack_low)) n_rcut++;      // a grant that a reset ends
        mst = M_IDLE; br_low = bgack_low = false; m_at = 0; sc_at = 0; br_rom = 0; rmw_win = rmw_open = false;
    }

    // ---------------------------------------------------- the second master
    // A device as the 68000's manual describes one: it pulls BR, waits for BG and for AS and DTACK
    // to be high, pulls BGACK, lets go of BR, runs its cycles (4 clocks of 7M each; they are not
    // modelled pin by pin: nothing of the adapter may answer or drive), and lets go of BGACK.
    // One request in eight (of the random ones) is withdrawn without BGACK.
    void master(double t) {
        if (s_reset) return;
        int every = br_rom ? br_rom : br_rand;
        switch (mst) {
        case M_IDLE:
            if (sc_at > 0) {                                 // the test ROM's request goes first
                if (t < sc_at) break;
                sc_at = 0; m_at = 0; m_cycles = sc_cycles; m_noack = sc_noack; m_script = true;
            } else {
                if (!every) { m_at = 0; break; }
                if (m_at == 0) {
                    m_at = t + (1 + rnd() % (uint32_t)(2 * every)) * period7 + (double)(rnd() % 141);
                    m_cycles = 1 + rnd() % 3; m_noack = rnd() % 8 == 0; m_script = false;
                }
                if (t < m_at) break;
                m_at = 0;
            }
            {
                br_low = true; t_br_fall = t; m_late = m_slow = false; mst = M_REQ;
                if (br_early) { bgack_low = true; t_bgack_fall = t; m_t0 = t; m_i = 0; mst = M_OWN; }
            }
            break;
        case M_REQ:
            if (cur.bg_n) {
                if (!m_late && t - t_br_fall > 100 * period7) { m_late = true; err(t, "BG did not come within 100 clocks of 7M after BR"); }
            } else if (m_noack) {
                if (t - t_bg_fall > 1.5 * period7) { br_low = false; n_noack++; m_t0 = t; mst = M_DROP; }
            } else if (!s_as && !dtack_low && t - t_bg_fall > 20.0) {
                bgack_low = true; t_bgack_fall = t; m_t0 = t; m_i = 0; mst = M_OWN;
            }
            break;
        case M_OWN:
            if (br_low && t - m_t0 > period7) br_low = false;
            if (!cur.bg_n && !m_slow && t - t_bgack_fall > 4 * period7 && !br_early) { m_slow = true; err(t, "BG still low 4 clocks of 7M after BGACK"); }
            if (t - m_t0 >= (m_i + 1) * 4 * period7) {
                if (m_script) { chip[M_DATA + 2 * m_i] = 0xA5; chip[M_DATA + 2 * m_i + 1] = m_i; }
                else { uint16_t c = ((chip[M_COUNT] << 8) | chip[M_COUNT + 1]) + 1; chip[M_COUNT] = c >> 8; chip[M_COUNT + 1] = c; }
                n_mcyc++;
                if (++m_i >= m_cycles) { bgack_low = false; br_low = false; n_grant++; if (halt_ext) n_haltgrant++; m_t0 = t; mst = M_DROP; }
            }
            break;
        case M_DROP:
            if (!cur.bg_n && !m_slow && t - m_t0 > 4 * period7) { m_slow = true; err(t, "BG still low 4 clocks of 7M after BR went high"); }
            if (t - m_t0 > 2 * period7 && cur.bg_n) mst = M_IDLE;
            break;
        }
    }

    // ---------------------------------------------------------- interrupts
    bool cia_irq(int n) const { return (cia_icr[n] & cia_mask[n] & 0x1F) != 0; }
    // INTREQR: the request bits, with the two external lines the CIAs pull (PORTS and EXTER)
    uint16_t intreq_now() const { return intreq | (cia_irq(0) ? 0x0008 : 0) | (cia_irq(1) ? 0x2000 : 0); }
    int level_now() const {
        int l = 0;
        if (intena & 0x4000) {
            uint16_t a = intena & intreq_now() & 0x3FFF;
            l = (a & 0x2000) ? 6 : (a & 0x1800) ? 5 : (a & 0x0780) ? 4 : (a & 0x0070) ? 3 : (a & 0x0008) ? 2 : (a & 0x0007) ? 1 : 0;
        }
        return l > force_ipl ? l : force_ipl;
    }
    void irq_update(double t) {
        int l = level_now();
        if (l == ipl_goal) return;
        ipl_goal = l;
        for (int i = 0; i < 3; i++) {
            ipl_next[i] = l >> i & 1;
            ipl_at[i] = t + t_ipl + (ipl_fix ? i * ipl_skew / 2.0 : ipl_skew ? (double)(rnd() % (uint32_t)(ipl_skew + 1)) : 0.0);
        }
    }
    // one E clock for the timers: a running timer that is at zero underflows, sets its interrupt
    // bit and takes the latch again; in one-shot mode it stops
    void cia_tick() {
        for (int n = 0; n < 2; n++) for (int k = 0; k < 2; k++) {
            uint8_t &cr = cia[n][0xE + k];
            if (!(cr & 1) || (cr & (k ? 0x60 : 0x20))) continue;          // stopped, or not counting E
            if (cia_t[n][k] == 0) { cia_icr[n] |= 1 << k; cia_t[n][k] = cia_latch[n][k]; if (cr & 8) cr &= ~1; }
            else cia_t[n][k]--;
        }
    }
    void cia_wr(int n, int reg, uint8_t v) {
        switch (reg) {
        case 4: case 6: { int k = (reg - 4) / 2; cia_latch[n][k] = (cia_latch[n][k] & 0xFF00) | v; break; }
        case 5: case 7: {
            int k = (reg - 5) / 2; uint8_t &cr = cia[n][0xE + k];
            cia_latch[n][k] = (cia_latch[n][k] & 0x00FF) | (v << 8);
            if (!(cr & 1)) cia_t[n][k] = cia_latch[n][k];                 // a stopped timer takes the latch
            if (cr & 8) { cia_t[n][k] = cia_latch[n][k]; cr |= 1; }       // one-shot: load and start
            break; }
        case 0xD: if (v & 0x80) cia_mask[n] |= v & 0x1F; else cia_mask[n] &= ~v; break;
        case 0xE: case 0xF:
            cia[n][reg] = v & ~0x10;
            if (v & 0x10) cia_t[n][reg - 0xE] = cia_latch[n][reg - 0xE];  // force load
            break;
        default: cia[n][reg] = v; break;
        }
    }

    template <typename... A> void err(double t, const char *fmt, A... a) {
        errors++;
        if (errors <= max_errors) {
            fprintf(stderr, "CHECK [%.1f ns, cycle at $%06X]: ", t, cyc_a);
            fprintf(stderr, fmt, a...); fprintf(stderr, "\n");
        }
    }
    void err(double t, const char *msg) { err(t, "%s", msg); }

    void run_to(double t) {
        if (t_release >= 0 && t >= t_release) { dtack_low = vpa_low = berr_low = false; t_release = -1; }
        if (xfer_pend && t >= xfer_until - EPS) {            // everything stood (or the write is lost): the transfer
            xfer_pend = false;
            if (cyc_kind == K_CIA && !(xfer_lost && s_write)) cia_transfer(e_xfer_t, xfer_p);
            irq_update(e_xfer_t);
        }
    }
    bool am_drive(double t) const { return rd_active ? t >= t_drive_from : t < t_drive_to; }
    uint16_t amiga_data(double t) { return (rd_active ? t >= t_valid : t < t_drive_to) ? rd_value : (uint16_t)rnd(); }

    int kind_of(uint32_t a) const {
        if (a < 0x200000) return (ovl() && a < 0x80000) ? K_ROM : (a < chip_size ? K_RAM : K_UNMAPPED);
        if (a >= 0xA00000 && a < 0xC00000) return K_CIA;
        if (a >= 0xDFF000 && a < 0xE00000) return K_CUSTOM;
        if (a >= 0xE80000 && a < 0xE90000 && x_waits()) return K_XCFG;
        if (x_cfg && (a >> 16) == x_base) return K_XBOARD;
        if (a >= 0xF00000 && a < 0xF10000) return K_BENCH;
        if (a >= 0xF10000 && a < 0xF20000) return K_BERR;
        if (a >= 0xF20000 && a < 0xF30000) return K_NOANS;   // nothing answers, ever
        if (a >= 0xF80000) return K_ROM;
        return K_UNMAPPED;
    }

    void as_fall(double t, const AdapterPins &p, bool a_vis, bool rw) {
        seen_cycle = true; cyc_a = p.a; cyc_done = false; cyc_aborted = false; e_xfer_t = -1;
        double dt = t - rise_before(t);
        if (dt < 3.0 - EPS || dt > 60.0) err(t, "AS fell %.1f ns after 7M's rising edge (3 to 60)", dt);
        if (!a_vis) err(t, "AS fell with the address not driven or a switch off");
        else if (t - t_addr < 30.0 - EPS) err(t, "address valid only %.1f ns before AS (minimum 30)", t - t_addr);
        if (!p.fc_en) err(t, "AS fell with the function code not driven");
        else if (t - t_fc < 90.0 - EPS) err(t, "function code valid only %.1f ns before AS (minimum 90)", t - t_fc);
        if (t - t_as_rise < 150.0 - EPS) err(t, "AS was high for only %.1f ns (minimum 150)", t - t_as_rise);
        cyc_fc = p.fc; cyc_uds = cyc_lds = false; cyc_do = 0;
        t_as_fall = t; s_write = !rw;
        cyc_kind = (p.fc_en && p.fc == 7) ? K_IACK : kind_of(p.a);
        if (cyc_kind == K_XCFG) n_xcfg++;
        if (cyc_kind != K_IACK && (p.a >> 16) == 0xE8 && cur.cfgout_n && !s_reset && !plain)
            err(t, "a cycle to the autoconfig space on the bus while a board of the adapter's own is waiting there");
        cyc_waits = wait_base + (wait_rand ? (int)(rnd() % (uint32_t)(wait_rand + 1)) : 0);
        dtack_low = vpa_low = berr_low = false; t_release = -1; cyc_vpa = cyc_berr = false;
        double w = cyc_waits * period7;
        if (cyc_kind == K_IACK) {
            // the 68000's interrupt acknowledge: the level on A3-A1, every other address line high, a read
            int lvl = (p.a >> 1) & 7;
            n_iack++; last_iack = lvl;
            if ((p.a & 0xFFFFF0) != 0xFFFFF0) err(t, "interrupt acknowledge: A23-A4 are not all high");
            if (!rw) err(t, "interrupt acknowledge: R/W is low");
            if (lvl != ipl_goal) err(t, "interrupt acknowledge for level %d while the lines ask for level %d", lvl, ipl_goal);
            if (iack_mode == 0) { cyc_vpa = true; n_avec++; }
            else if (iack_mode == 2) { cyc_berr = true; n_spur++; }
        } else if (cyc_kind == K_CIA) { cyc_vpa = true; n_cia++; }
        else if (cyc_kind == K_BERR) { cyc_berr = true; n_berr++; }
        if (cyc_vpa) { vpa_low = true; t_vpa_at = t + t_vpa; }
        else if (cyc_berr) { berr_low = true; t_dtack_at = t + t_dtack + w; }
        else if (cyc_kind == K_NOANS) ;
        else { dtack_low = true; t_dtack_at = t + t_dtack + w; }
        if (cyc_kind == K_UNMAPPED) { n_unmapped++; if (verbose) fprintf(stderr, "[%.0f] unmapped address $%06X\n", t, p.a); }
        t_valid = t + t_data + w;
        rd_active = false;
        if (s_write) n_write++; else n_read++;
    }

    void ds_fall(double t, const AdapterPins &p, bool uds, bool lds) {
        cyc_uds = uds; cyc_lds = lds; t_ds_fall = t;
        if (uds && lds) n_word++; else n_byte++;
        if (!s_write) {
            if (std::fabs(t - t_as_fall) > EPS) err(t, "read: the data strobes must fall with AS");
            if (cyc_kind == K_IACK && !(uds && lds)) err(t, "interrupt acknowledge: a 68000 asserts both data strobes");
            if (!cyc_vpa) { rd_value = read16(cyc_a); rd_active = true; t_drive_from = t + 40.0; }
        } else {
            double dt = t - rise_before(t);
            if (dt < 3.0 - EPS || dt > 60.0) err(t, "write: the data strobes fell %.1f ns after 7M's rising edge (3 to 60)", dt);
            if (t - t_rw < 80.0 - EPS) err(t, "write: R/W low only %.1f ns before the data strobes (minimum 80)", t - t_rw);
            if (p.d_en != 0xFFFF || !p.sw_d_hi || !p.sw_d_lo) err(t, "write: the data bus is not driven (or a data switch is off) when the strobes fall");
            else if (t - t_dout < 40.0 - EPS) err(t, "write: data valid only %.1f ns before the strobes (minimum 40)", t - t_dout);
        }
        (void)p;
    }

    // the acknowledge a 68000 would have needed for this cycle to end where it did
    void check_end(double t) {
        bool rst_now = cur.reset_low || pull_reset;
        double dt = t - fall_before(t);
        if (dt < -EPS || dt > 62.0) err(t, "the strobes went high %.1f ns after 7M's falling edge (0 to 62)", dt);
        if (rst_now || (t_reset_fall > t_as_fall)) { cyc_aborted = true; n_abort++; return; }
        double f = fall_before(t);                         // the start of S7
        if (cyc_vpa) {
            if (e_xfer_t < 0) err(t, "a cycle answered with VPA ended without a transfer at E's falling edge");
            else if (std::fabs(t - e_xfer_t) > 70.0) err(t, "the strobes went high %.1f ns from E's falling edge (within 70)", t - e_xfer_t);
            return;
        }
        double need = f - period7 - 10.0;                  // DTACK 10 ns before the edge that ends S4 (or a wait clock)
        if (t_dtack_at > need + EPS) err(t, "the cycle ended although DTACK came %.1f ns too late for a 68000", t_dtack_at - need);
        else {
            // clocks of 7M from S2 to S7 beyond the 2.5 of a cycle without waits
            long waits = std::lround((f - rise_before(t_as_fall)) / period7 - 2.5);
            n_wait += waits;
            if (t_dtack_at <= need - period7 - 30.0) n_late++;   // a 68000 with 30 ns to spare would have ended a clock earlier
            double low = t - t_as_fall;
            if (low < 270.0 - EPS) err(t, "AS was low for only %.1f ns (minimum 270)", low);
        }
    }

    void ds_rise(double t, const AdapterPins &o) {
        check_end(t);
        // the test ROM's read-modify-write test: only TAS and CAS touch this address while it runs
        if (rmw_win && !cyc_aborted && (cyc_a & 0xFFFFFE) == RMW_ADDR) {
            if (!s_write) { rmw_open = true; n_rmw++; } else rmw_open = false;
        }
        if (s_write) cyc_do = o.d;
        double w = t - t_ds_fall;
        if (!cyc_aborted && !cyc_vpa) {
            if (!s_write && w < 270.0 - EPS) err(t, "read: data strobe low for only %.1f ns (minimum 270)", w);
            if (s_write && w < 140.0 - EPS) err(t, "write: data strobe low for only %.1f ns (minimum 140)", w);
        }
        if (s_write) {
            if (!cyc_aborted && !cyc_vpa && !cyc_berr) {
                if (o.d_en != 0xFFFF) err(t, "write: the data bus was not driven to the end of the strobes");
                write16(cyc_a, o.d, cyc_uds, cyc_lds);
            }
            s_write_hold = true;
        } else if (rd_active) {
            if (!cyc_aborted && t_valid > fall_before(t) - 10.0 + EPS && !cyc_berr)
                err(t, "read: the cycle ended %.1f ns before the data was valid", t_valid - (fall_before(t) - 10.0));
            rd_active = false; t_drive_to = t + 15.0;      // the Amiga holds the data a little
        }
        t_ds_rise = t;
    }

    void record(double t) {
        Cyc q; q.a = cyc_a; q.we = s_write; q.uds = cyc_uds; q.lds = cyc_lds; q.fc = cyc_fc;
        q.d = s_write ? cyc_do : rd_value;
        q.how = cyc_aborted ? 'X' : cyc_vpa ? 'V' : cyc_berr ? 'B' : 'D';
        // S0, S1 and S7's half are outside AS.  A cycle answered with VPA whose strobes stand past E's fall has
        // R/W, the data and VMA standing after them: it ends at the next rising edge of 7M but one, a clock later.
        // (Also when a reset cut the cycle short after VPA was taken: the bus master runs the same end.)
        held = cyc_vpa && e_xfer_t > 0 && t - e_xfer_t > 20.0;
        q.n = (int)std::lround((t - t_as_fall) / period7 + 1.5 + (held ? 1.0 : 0.0));
        if (q.n > 255) q.n = 255;
        q.g = t_as_rise > 0 ? (int)std::lround((t_as_fall - t_as_rise) / period7 - 1.5 - (held_prev ? 1.0 : 0.0)) : -1;
        held_prev = held;
        if (cyc_vpa && !cyc_aborted) n_vpa7 += (long)std::ceil((t - t_as_fall) / period7 - 0.01);
        if (cyc_dump) fprintf(stderr, "CYC %.1f %06X %c %c %d %d %04X\n", t_as_fall, q.a, q.we ? 'W' : 'R', q.how, q.fc, q.n, q.d);
        if (log.size() >= 2048) { log.erase(log.begin(), log.begin() + 1024); log_base += 1024; }
        log.push_back(q); log_n++;
        if (on_cycle) on_cycle(q);
        kn[q.how == 'X' ? 5 : q.fc == 7 ? 3 : q.how == 'B' ? 4 : q.how == 'V' ? 2 : q.we ? 1 : 0]++;
        if (q.how == 'D' && !q.we && (q.fc & 3) == 2) kn_pf++;
        if (q.how == 'B' && q.fc != 7) last_berr = q.a;
        if (q.how == 'D' && q.we && q.a == 0xDFF180) last_col = q.d;
        if (q.how == 'V' && q.we && q.a == 0xBFE000 && q.lds) last_pra = (uint8_t)q.d;
    }
    void as_rise(double t) {
        record(t);
        t_as_rise = t; t_release = t + 30.0; cyc_done = true;
        if (cyc_vpa && vpa_low) t_release = t + 60.0;
        irq_update(t);
    }

    // ------------------------------------------------------- VPA cycles
    void cia_transfer(double t, const AdapterPins &cur) {      // (cur: the pins as they stood when E fell)
        bool sel_a = !(cyc_a & 0x1000), sel_b = !(cyc_a & 0x2000);   // CIA-A answers when A12 is low, CIA-B when A13 is low
        int reg = (cyc_a >> 8) & 15;
        if (s_write) {
            if (cur.d_en != 0xFFFF || !cur.sw_d_hi || !cur.sw_d_lo) { err(t, "CIA write: the data bus is not driven when E falls"); return; }
            if (t - t_dout < 100.0) err(t, "CIA write: data valid only %.1f ns before E fell", t - t_dout);
            if (sel_a && cyc_lds) cia_wr(0, reg, cur.d & 0xFF);
            if (sel_b && cyc_uds) cia_wr(1, reg, cur.d >> 8);
        } else if (reg == 0xD) {
            // reading the interrupt data clears what was read
            if (sel_a) cia_icr[0] &= ~cia_icr_read[0];
            if (sel_b) cia_icr[1] &= ~cia_icr_read[1];
        }
    }
    // at E's rising edge: a CIA that is read drives its data while E is high
    void cia_read_setup(double t) {
        if (cyc_kind != K_CIA || s_write || !s_as) return;
        bool sel_a = !(cyc_a & 0x1000), sel_b = !(cyc_a & 0x2000);
        int reg = (cyc_a >> 8) & 15;
        uint16_t v = (uint16_t)rnd();
        if (sel_a) v = (v & 0xFF00) | cia_rd(0, reg);
        if (sel_b) v = (v & 0x00FF) | (cia_rd(1, reg) << 8);
        rd_value = v; rd_active = true; t_drive_from = t + 60.0; t_valid = t + 150.0;
    }
    uint8_t cia_rd(int n, int reg) {
        uint8_t v = cia[n][reg];
        switch (reg) {
        case 4: case 6: return cia_t[n][(reg - 4) / 2] & 0xFF;
        case 5: case 7: return cia_t[n][(reg - 5) / 2] >> 8;
        case 0xD: cia_icr_read[n] = cia_icr[n]; return cia_icr[n] | (cia_irq(n) ? 0x80 : 0);
        default: break;
        }
        if (reg == 0 || reg == 1) {                        // a port: outputs read back, inputs are pulled high
            uint8_t ddr = cia[n][reg + 2];
            v = (v & ddr) | (~ddr & 0xFF);
        }
        return v;
    }

    // ------------------------------------------------------------ devices
    uint16_t read16(uint32_t a) {
        a &= 0xFFFFFE;
        switch (cyc_kind) {
        case K_RAM: return (chip[a] << 8) | chip[a + 1];
        case K_ROM: { uint32_t o = a & rom_mask; n_rom++; if (on_cycle && a >= 0xFA0000 && a < 0xFC0000) return link_n++; return (rom[o] << 8) | rom[o + 1]; }
        case K_CUSTOM:
            switch (a & 0x1FE) {
            case 0x01C: return intena;
            case 0x01E: return intreq_now();
            case 0x006: return (uint16_t)((long)(now / 280.0) & 0xFFFF);   // a beam counter that moves
            default: return 0xFFFF;
            }
        case K_BENCH:
            switch (a & 0xFFFE) {
            case 0x0: return boots;
            case 0x8: return (uint16_t)ri_len;
            case 0xA: return errors > 0xFFFF ? 0xFFFF : errors;
            case 0xC: return halted_seen;
            case 0x10: return (uint16_t)((last_iack << 8) | (n_iack & 0xFF));
            case 0x18: return (uint16_t)(n_e & 0xFFFF);
            case 0x20: return (uint16_t)(n_grant & 0xFFFF);
            case 0x26: return (uint16_t)(n_noack & 0xFFFF);
            case 0x28: return (uint16_t)(n_haltgrant & 0xFFFF);
            case 0x30: return snap;
            case 0x34: return (uint16_t)(n_away & 0xFFFF);
            case 0x3A: return (uint16_t)sel;
            case 0x38: return (uint16_t)(n_rom & 0xFFFF);
            case 0x40: case 0x42: case 0x44: case 0x46: case 0x48: case 0x4A: case 0x4C: case 0x4E: case 0x50: case 0x52:
                return (uint16_t)(cev[((a & 0xFFFE) - 0x40) / 2] & 0xFFFF);      // the caches' events (counted by the bench)
            default: return 0;
            }
        case K_XCFG: {                                   // a register is two nibbles on D15-D12, inverted but for the first
            static const uint8_t reg[16] = {0xC1, 0x42, 0x00, 0x00, 0x07, 0xDB};
            int o = (a >> 1) & 0x7F, r = o >> 1;             // o: which word; r: which register
            uint8_t v = r < 16 ? reg[r] : 0; if (r != 0) v = ~v;
            return (uint16_t)((((o & 1) ? v & 15 : v >> 4) << 12) | 0x0FFF); }
        case K_XBOARD: return (a & 0xFFFE) == 0 ? 0xB64A : (a & 0xFFFE) == 2 ? x_reg : 0;
        case K_IACK: return (uint16_t)((rnd() << 8) | (iack_vector & 0xFF));
        default: return (on_cycle && a >= 0xE00000 && a < 0xE80000) ? link_n++ : (uint16_t)rnd();
        }
    }
    void setclr(uint16_t &r, uint16_t v) { if (v & 0x8000) r |= v & 0x7FFF; else r &= ~v; }
    void write16(uint32_t a, uint16_t v, bool uds, bool lds) {
        a &= 0xFFFFFE;
        switch (cyc_kind) {
        case K_RAM: if (uds) chip[a] = v >> 8; if (lds) chip[a + 1] = v; break;
        case K_CUSTOM:
            if (!(uds && lds)) { err(now, "byte write to a custom chip register"); break; }
            switch (a & 0x1FE) {
            case 0x09A: setclr(intena, v); break;
            case 0x09C: setclr(intreq, v); break;
            case 0x030: console.push_back((char)(v & 0xFF)); break;       // the serial data register is the console
            default: break;
            }
            break;
        case K_BENCH:
            switch (a & 0xFFFE) {
            case 0x2:                                        // pull RESET (bit 15: and HALT) for v[7:0] clocks of 7M, 40 clocks from now
                pull_len = (v & 0xFF) ? (v & 0xFF) : 1; pull_with_halt = v >> 15; pull_at = now + 40 * period7; break;
            case 0x4: finished = true; exit_code = v; break;
            case 0x10: iack_mode = v & 3; break;
            case 0x12: iack_vector = v & 0xFF; break;
            case 0x14: force_ipl = v & 7; break;
            case 0x20:                                       // the second master: v[7:0] cycles, after v[14:8] clocks; bit 15: withdraw the request
                sc_cycles = (v & 0xFF) ? (v & 0xFF) : 1; sc_noack = v >> 15;
                sc_at = now + (1 + ((v >> 8) & 0x7F)) * period7; break;
            case 0x22: rmw_win = v & 1; rmw_open = false; break;
            case 0x3C: if (on_phase) on_phase(v); break;
            case 0x30: snap = (uint16_t)((chip[SNAP_ADDR] << 8) | chip[SNAP_ADDR + 1]); break;   // what Chip RAM holds at this moment
            case 0x24: br_rom = v & 0xFF; break;
            case 0x28: halt_at = now + 8 * period7; halt_until = halt_at + ((v & 0xFF) ? (v & 0xFF) : 1) * period7; break;   // HALT alone
            case 0x2C: berr_halt = v & 1; break;             // the next bus errors come with HALT low as well
            default: break;
            }
            break;
        case K_XCFG:
            if (!uds) break;
            if ((a & 0xFE) == 0x48) { x_base = v >> 8; x_cfg = true; }
            else if ((a & 0xFC) == 0x4C) x_shut = true;
            break;
        case K_XBOARD: if ((a & 0xFFFE) == 2) { if (uds) x_reg = (x_reg & 0x00FF) | (v & 0xFF00); if (lds) x_reg = (x_reg & 0xFF00) | (v & 0x00FF); } break;
        default: break;                                      // ROM and nothing: no effect
        }
    }
};
