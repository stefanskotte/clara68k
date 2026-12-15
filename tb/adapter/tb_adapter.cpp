// Verilator bench of the Base64 adapter (rtl/adapter/b64_top.v) with the model
// of the Amiga side (amiga_model.h).  Written from scratch for this project.
//
//   tb_adapter rom.bin [key=value ...]
//     phase=0..11   where in the 12 system clocks 7M rises           (default 0)
//     waits=N       0..N extra clocks of 7M before DTACK, at random  (default 0)
//     wbase=N       N extra clocks of 7M before DTACK, every cycle   (default 0)
//     dtack=ns      DTACK low after AS low                           (default 294)
//     data=ns       read data valid after AS low                     (default 400)
//     buf7=ns       delay of the 7M pin against 7M at the socket     (default 6)
//     skew=ns       7M against the system clock                      (default 0)
//     seed=N        random numbers of the model                      (default 1)
//     pwrup=N       the power-up hold the build was made with, in clocks (default 1024)
//     max=N         give up after N system clocks                    (default 40,000,000)
//     expect=fail   the run is expected to end with checker errors (a test of the checker)
//     expect=romfail  the run is expected to end with the test ROM's "FAIL nnnn"
//     expect=any    the run is expected to fail in one way or another
//     tco=ns        the adapter's output delay at the socket           (default 8)
//     ipl=ns        the IPL lines follow the requests after this time  (default 100)
//     iplskew=ns    ... plus 0..iplskew at random, each line for itself (default 0)
//     iplfix=1      the skew is fixed: line 0 first, line 1 iplskew/2 later, line 2 iplskew later
//     brrand=N      a second bus master asks for the bus at random, about every 2N clocks of 7M (default 0: only when the ROM says)
//     brearly=1     that master is faulty: it takes the bus without waiting for BG
//     fault=N       (only in the build with B64_FAULTS) break a rule of the adapter:
//                   the bits are listed in tb/adapter/README.md
//     sdd=ns        the SDRAM's clock arrives this much later than the bench assumes: the delay
//                   of the clock on its way out plus that of the data on its way in  (default 0)
//     tac=ns        the SDRAM's access time from its clock                         (default 5.4)
//     cold=1        both caches are emptied when the timed pass of bench c starts
//     trace=1       print every instruction's address;  v=1  model messages
//     from=ns to=ns print every change of the adapter's pins in this span
//
// Timing model: the system clock's edge k is at k * P at the FPGA's clock pin.
// The FPGA's registers see their inputs INS = 2.5 ns later (the clock's way
// into the device); outputs change at the socket TCO = 8 ns after the edge
// (clock to pin, and the bus switch).  The 7M pin is sampled half a period
// after the edge.  The console text goes to stdout, everything else to stderr.
//
// The SDRAM (sdram_model.h) sees a rising edge of its clock half a period after
// each edge here, plus `sdd`, with the command the adapter's pins hold in that
// clock.  Its data pins are looked at where the adapter's registers take them:
// at each rising edge here and half a period later.
//
// Marks.  The test ROM writes to addresses where nothing is ($09000000 on: no
// bus cycle, no wait for the Chip RAM queue), and the bench notes the clock:
//   $09000010, $09000014   before and after eight Chip RAM writes from fast RAM: the bench
//                          reports the clocks between them, and more than 150 is an error
//   $09000018, $0900001C   the same eight writes and then work in fast RAM: only reported
//   $09000020              another master must have the bus now; counted for $F00034
//   $09000024              bit 0 of the data: the adapter's strict mode bit (b64_top.v, until the
//                          control board of session A6 has it)
// bench c: the clocks and instructions from the second time an instruction
// runs at $08010000 to the next instruction at $08000200 (the span tb_core.cpp
// measures), reported with the run's summary.
#include "Vb64_top.h"
#include "Vb64_top___024root.h"
#include "verilated.h"
#include "amiga_model.h"
#include "sdram_model.h"
#include <algorithm>
#include <deque>
#include <map>

static const double INS = 2.5;
static double TCO = 8.0;

static AdapterPins read_pins(Vb64_top *t) {
    AdapterPins p;
    p.a = (uint32_t)t->cpu_a__out << 1; p.a_en = t->cpu_a__en != 0;
    p.d = t->cpu_d__out; p.d_en = t->cpu_d__en;
    p.as_n = t->cpu_as_n__out; p.uds_n = t->cpu_uds_n__out; p.lds_n = t->cpu_lds_n__out; p.rw = t->cpu_rw__out;
    p.ctl_en = t->cpu_as_n__en && t->cpu_uds_n__en && t->cpu_lds_n__en && t->cpu_rw__en;
    p.fc = t->cpu_fc__out; p.fc_en = t->cpu_fc__en == 7;
    p.vma_n = t->cpu_vma_n__out; p.vma_en = t->cpu_vma_n__en;
    if (!p.ctl_en) p.as_n = p.uds_n = p.lds_n = p.rw = true;      // not driven: the motherboard's pull-ups
    if (!p.vma_en) p.vma_n = true;
    p.e = t->cpu_e; p.bg_n = t->cpu_bg_n; p.cfgout_n = t->cfgout_n;
    p.reset_low = t->cpu_reset_n__en && !t->cpu_reset_n__out;
    p.halt_low = t->cpu_halt_n__en && !t->cpu_halt_n__out;
    p.sw_d_hi = !t->cbt_oe_d8_15_n; p.sw_d_lo = !t->cbt_oe_d0_7_n; p.sw_ctl = !t->cbt_oe_ctl_hi_n;
    p.sw_a_hi = !t->cbt_oe_a8_17_n; p.sw_a_lo = !t->cbt_oe_a1_7_n;
    return p;
}

int main(int argc, char **argv) {
    Verilated::commandArgs(argc, argv);
    if (argc < 2) { fprintf(stderr, "usage: tb_adapter rom.bin [key=value ...]\n"); return 2; }
    std::map<std::string, std::string> kv;
    for (int i = 2; i < argc; i++) { std::string s = argv[i]; size_t e = s.find('='); if (e != std::string::npos) kv[s.substr(0, e)] = s.substr(e + 1); }
    auto num = [&](const char *k, double d) { return kv.count(k) ? atof(kv[k].c_str()) : d; };
    AmigaModel m;
    m.phase = (int)num("phase", 0); m.wait_rand = (int)num("waits", 0); m.wait_base = (int)num("wbase", 0);
    m.t_dtack = num("dtack", 294); m.t_data = num("data", 400); m.buf7 = num("buf7", 6); m.skew7 = num("skew", 0);
    m.verbose = num("v", 0) != 0; m.dump_from = num("from", -1); m.dump_to = num("to", -1);
    long pwrup = (long)num("pwrup", 1024), max_clk = (long)num("max", 40e6);
    bool expect_fail = kv.count("expect") && kv["expect"] == "fail", trace = num("trace", 0) != 0;
    TCO = num("tco", 8.0);
    m.t_ipl = num("ipl", 100); m.ipl_skew = (int)num("iplskew", 0); m.ipl_fix = num("iplfix", 0) != 0;
    m.br_rand = (int)num("brrand", 0); m.br_early = num("brearly", 0) != 0;
    m.init((uint32_t)num("seed", 1));
    SdramModel sd; sd.init((uint32_t)num("seed", 1)); sd.tAC = num("tac", 5.4);
    const double sdd = num("sdd", 0);
    std::deque<std::pair<double, SdPins>> sd_edges;              // clock edges the SDRAM has not seen yet
    auto sd_dq = [&](double t) {                                 // the SDRAM's data pins at time t
        while (!sd_edges.empty() && sd_edges.front().first <= t) { sd.edge(sd_edges.front().first, sd_edges.front().second); sd_edges.pop_front(); }
        return sd.dq(t);
    };
    long mark[16] = {0}, q_clk = -1, q_clk2 = -1, bc_calls = 0, bc_start = -1, bc_end = -1, bc_insn = 0;
    bool bc_on = false, d_was = false, cold = num("cold", 0) != 0;
    long bc_ev[10] = {0};
    long h_i[16] = {0}, h_d[16] = {0}, h_w[16] = {0}, h_i0 = 0, h_d0 = 0; bool h_ir = false, h_dr = false; uint32_t h_ia = 0;
    if (!m.load_rom(argv[1])) { perror(argv[1]); return 2; }
    const double P = m.period7 / 12.0;

    Vb64_top *top = new Vb64_top;
    top->clk_12x = 0; top->clk_7m = 0; top->cfgin_n = 0; top->uart_rx = 1; top->cpu_br_n = 1; top->cpu_bgack_n = 1;
    top->cpu_ipl_n = 7; top->cpu_dtack_n = 1; top->cpu_vpa_n = 1; top->cpu_berr_n = 1; top->cpu_reset_n = 0; top->cpu_halt_n = 0;
    top->eval();
#ifdef B64_FAULTS
    top->rootp->b64_top__DOT__tb_fault = (int)num("fault", 0);     // (after the first evaluation, which runs the initial values)
    top->eval();
#else
    if (kv.count("fault")) { fprintf(stderr, "fault= needs the build with B64_FAULTS\n"); return 2; }
#endif
    m.power_up(read_pins(top));
    long k = 0, hold_clk = -1, sdclk_bad = 0;
    bool blue = false;
    for (; k < max_clk && !m.finished; k++) {
        double te = k * P;
        m.tick(te + INS);
        AdapterInputs in = m.inputs(te + INS);
        top->cpu_dtack_n = in.dtack_n; top->cpu_vpa_n = in.vpa_n; top->cpu_berr_n = in.berr_n;
        top->cpu_br_n = in.br_n; top->cpu_bgack_n = in.bgack_n; top->cpu_ipl_n = in.ipl_n;
        top->cpu_reset_n = in.reset_n; top->cpu_halt_n = in.halt_n; top->cpu_d = in.d;
        top->sdram_dq = sd_dq(te);
        top->clk_12x = 1; top->eval();
        if (top->sdram_clk != 0) sdclk_bad++;                 // the SDRAM clock is the system clock inverted
        {   // the command the SDRAM takes at its clock's rising edge in this clock
            SdPins q;
            q.a = top->sdram_a; q.ba = top->sdram_ba; q.cs_n = top->sdram_cs_n; q.ras_n = top->sdram_ras_n; q.cas_n = top->sdram_cas_n;
            q.we_n = top->sdram_we_n; q.cke = top->sdram_cke; q.dqm = top->sdram_dqm; q.dq = top->sdram_dq__out; q.dq_en = top->sdram_dq__en;
            sd_edges.push_back({te + P / 2 + sdd, q});
        }
        {   // the test ROM's marks, and bench c
            auto *r = top->rootp;
            bool d_now = r->b64_top__DOT__d_req && r->b64_top__DOT__d_we && r->b64_top__DOT__d_ack;
            uint32_t da = r->b64_top__DOT__d_addr;
            if (d_now && !d_was && (da & 0xFFFFFFC3u) == 0x09000000u) {
                int n = (da >> 2) & 15; mark[n] = k;
                if (n == 5) { q_clk = k - mark[4]; if (q_clk > 150 && !m.br_rand) m.bench_err(te, "eight Chip RAM writes from fast RAM held the core (more than 150 clocks)"); }
                if (n == 7) q_clk2 = k - mark[6];
                if (n == 8 && m.bus_away()) m.n_away++;
                if (n == 9) r->b64_top__DOT__mode_strict = r->b64_top__DOT__d_wdata & 1;
            }
            d_was = d_now;
            for (int e = 0; e < 10; e++) if (r->b64_top__DOT__cache_ev & (1u << e)) m.cev[e]++;
            {   // how long the core's accesses take (clocks from the request to the acknowledge), in the timed pass
                bool ir = r->b64_top__DOT__i_req; uint32_t ia = r->b64_top__DOT__i_addr;
                if (ir && (!h_ir || ia != h_ia)) h_i0 = k;
                if (ir && r->b64_top__DOT__i_ack && k > h_i0) { if (bc_on) h_i[std::min(k - h_i0 + 1, 15L)]++; h_i0 = k + 1; }
                h_ir = ir; h_ia = ia;
                bool dr = r->b64_top__DOT__d_req;
                if (dr && !h_dr) h_d0 = k;
                if (dr && r->b64_top__DOT__d_ack && bc_on) (r->b64_top__DOT__d_we ? h_w : h_d)[std::min(k - h_d0 + 1, 15L)]++;
                h_dr = dr;
            }
            if (bc_on) for (int e = 0; e < 10; e++) if (r->b64_top__DOT__cache_ev & (1u << e)) bc_ev[e]++;
            if (r->b64_top__DOT__core__DOT__dbg_insn) {
                uint32_t pc = r->b64_top__DOT__core__DOT__dbg_pc;
                if (bc_on) { if (pc == 0x08000200u) { bc_on = false; bc_end = k; } else bc_insn++; }
                if (pc == 0x08010000u && ++bc_calls == 2) { bc_on = true; bc_start = k; bc_insn = 1; }
                if (pc == 0x08010000u && bc_calls == 2 && cold) {     // empty both caches at this moment
                    for (int i = 0; i < 1024; i++) {
                        r->b64_top__DOT__u_ports__DOT__u_ic__DOT__it_mem[i] = 0; r->b64_top__DOT__u_ports__DOT__u_ic__DOT__it_snp[i] = 0;
                        r->b64_top__DOT__u_ports__DOT__u_dc__DOT__dt_mem[i] = 0;
                    }
                    r->b64_top__DOT__u_ports__DOT__u_ic__DOT__im_v = 0; r->b64_top__DOT__u_ports__DOT__u_ic__DOT__in_v = 0;
                    r->b64_top__DOT__u_ports__DOT__u_dc__DOT__dm_v = 0;
                }
            }
        }
        m.pins(te + TCO, read_pins(top));
        if (hold_clk < 0 && m.power_up_done()) hold_clk = k;
        {   // the write queue, for the summary
            auto *r = top->rootp;
            int depth = (r->b64_top__DOT__u_ports__DOT__q_wp - r->b64_top__DOT__u_ports__DOT__q_rp) & 15;
            if (depth > m.n_qmax) m.n_qmax = depth;
            if (r->b64_top__DOT__u_ports__DOT__q_take) m.n_qpush++;
            if (r->b64_top__DOT__u_ports__DOT__q_full && r->b64_top__DOT__d_req && r->b64_top__DOT__d_chipq && !r->b64_top__DOT__core_rst) m.n_qwait++;
        }
        if (top->led_b && !blue && m.verbose) fprintf(stderr, "[clock %ld] the core leaves reset\n", k);
        blue = top->led_b;
        if (trace && top->rootp->b64_top__DOT__core__DOT__dbg_insn)
            fprintf(stderr, "%10ld  %08x\n", k, top->rootp->b64_top__DOT__core__DOT__dbg_pc);
        if (getenv("TB_GRID") && k < atoi(getenv("TB_GRID")))
            fprintf(stderr, "k=%ld 7m=%d ph=%d miss=%d locked=%d slipped=%d lost=%d\n", k, top->clk_7m, top->rootp->b64_top__DOT__u_grid__DOT__ph,
                    top->rootp->b64_top__DOT__u_grid__DOT__miss, top->rootp->b64_top__DOT__u_grid__DOT__locked,
                    top->rootp->b64_top__DOT__u_grid__DOT__slipped, top->rootp->b64_top__DOT__u_grid__DOT__lost);
        top->clk_7m = m.pin_7m(te + P / 2 + INS);
        top->sdram_dq = sd_dq(te + P / 2);
        top->clk_12x = 0; top->eval();
        if (top->sdram_clk != 1) sdclk_bad++;
        if (m.errors > 200) break;
    }
    fputs(m.console.c_str(), stdout);
    int bad = 0;
    if (!m.finished) { fprintf(stderr, "FAIL: the test ROM did not finish in %ld clocks\n", k); bad = 1; }
    else if (m.exit_code != 0) { fprintf(stderr, "FAIL: the test ROM reports code %d\n", m.exit_code); bad = 1; }
    if (hold_clk < pwrup || hold_clk > pwrup + 4) { fprintf(stderr, "FAIL: power-up hold of %ld clocks (expected %ld)\n", hold_clk, pwrup); bad = 1; }
    if (sdclk_bad) { fprintf(stderr, "FAIL: the SDRAM clock is not the inverted system clock (%ld samples)\n", sdclk_bad); bad = 1; }
    // E never stops: one edge every 5 clocks of 7M on average
    if (std::labs(m.n_e - k / 60) > 2) { fprintf(stderr, "FAIL: E made %ld edges in %ld clocks\n", m.n_e, k); bad = 1; }
    if (top->led_r) { fprintf(stderr, "FAIL: the red LED is on (halted or grid slip)\n"); bad = 1; }
    sd_dq(k * P + 1e9); sd.finish(k * P);
    sd.summary(stderr);
    if (q_clk >= 0) fprintf(stderr, "eight Chip RAM writes from fast RAM: %ld clocks; with work in fast RAM behind them: %ld clocks\n", q_clk, q_clk2);
    if (bc_end > 0) fprintf(stderr, "bench c from fast RAM%s: instructions=%ld clocks=%ld cpi=%.3f\n", cold ? ", caches emptied at its start" : "", bc_insn, bc_end - bc_start, (double)(bc_end - bc_start) / bc_insn);
    if (bc_end > 0) fprintf(stderr, "  in that pass: instruction cache %ld fast hits, %ld ordinary, %ld fills, %ld single reads, %ld lines dropped by writes, %ld fills thrown away; "
                            "data cache %ld fast read hits, %ld ordinary, %ld fills, %ld writes into lines\n",
                            bc_ev[0], bc_ev[1], bc_ev[2], bc_ev[3], bc_ev[4], bc_ev[5], bc_ev[6], bc_ev[7], bc_ev[8], bc_ev[9]);
    if (bc_end > 0) {
        const char *nm[3] = {"fetches", "data reads", "data writes"}; long *h[3] = {h_i, h_d, h_w};
        for (int j = 0; j < 3; j++) {
            fprintf(stderr, "  %s by clocks:", nm[j]);
            for (int c = 2; c < 16; c++) if (h[j][c]) fprintf(stderr, " %d%s: %ld", c, c == 15 ? "+" : "", h[j][c]);
            fprintf(stderr, "\n");
        }
    }
    fprintf(stderr, "caches, whole run: instruction %ld fast hits, %ld ordinary, %ld fills, %ld single reads, %ld lines dropped by writes, %ld fills thrown away; "
                    "data %ld fast read hits, %ld ordinary, %ld fills, %ld writes into lines\n",
            m.cev[0], m.cev[1], m.cev[2], m.cev[3], m.cev[4], m.cev[5], m.cev[6], m.cev[7], m.cev[8], m.cev[9]);
    m.errors += sd.errors;
    fprintf(stderr, "phase %d, waits %d+0..%d, DTACK %.0f ns, data %.0f ns: %ld clocks; ", m.phase, m.wait_base, m.wait_rand, m.t_dtack, m.t_data, k);
    m.summary(stderr);
    delete top;
    if (kv.count("expect") && kv["expect"] == "romfail") {       // a rule only the program can see
        if (m.finished && m.exit_code != 0) { fprintf(stderr, "ok: the test ROM reports a failure, as this run expects\n"); return 0; }
        fprintf(stderr, "FAIL: the test ROM did not report a failure in a run that must fail\n"); return 1;
    }
    if (kv.count("expect") && kv["expect"] == "any") {           // wrong data from the SDRAM: where it shows is not fixed
        if (bad || m.errors) { fprintf(stderr, "ok: the run fails, as it must\n"); return 0; }
        fprintf(stderr, "FAIL: nothing went wrong in a run that must fail\n"); return 1;
    }
    if (expect_fail) {
        if (m.errors) { fprintf(stderr, "ok: the checker reported errors, as this run expects\n"); return 0; }
        fprintf(stderr, "FAIL: the checker stayed silent in a run that must fail\n"); return 1;
    }
    return (bad || m.errors) ? 1 : 0;
}
