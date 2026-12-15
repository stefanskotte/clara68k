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
//     tco=ns        the adapter's output delay at the socket           (default 8)
//     ipl=ns        the IPL lines follow the requests after this time  (default 100)
//     iplskew=ns    ... plus 0..iplskew at random, each line for itself (default 0)
//     iplfix=1      the skew is fixed: line 0 first, line 1 iplskew/2 later, line 2 iplskew later
//     brrand=N      a second bus master asks for the bus at random, about every 2N clocks of 7M (default 0: only when the ROM says)
//     brearly=1     that master is faulty: it takes the bus without waiting for BG
//     fault=N       (only in the build with B64_FAULTS) break a rule of the adapter:
//                   the bits are listed in tb/adapter/README.md
//     trace=1       print every instruction's address;  v=1  model messages
//     from=ns to=ns print every change of the adapter's pins in this span
//
// Timing model: the system clock's edge k is at k * P at the FPGA's clock pin.
// The FPGA's registers see their inputs INS = 2.5 ns later (the clock's way
// into the device); outputs change at the socket TCO = 8 ns after the edge
// (clock to pin, and the bus switch).  The 7M pin is sampled half a period
// after the edge.  The console text goes to stdout, everything else to stderr.
#include "Vb64_top.h"
#include "Vb64_top___024root.h"
#include "verilated.h"
#include "amiga_model.h"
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
    p.e = t->cpu_e; p.bg_n = t->cpu_bg_n;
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
        top->clk_12x = 1; top->eval();
        if (top->sdram_clk != 0) sdclk_bad++;                 // the SDRAM clock is the system clock inverted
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
    fprintf(stderr, "phase %d, waits %d+0..%d, DTACK %.0f ns, data %.0f ns: %ld clocks; ", m.phase, m.wait_base, m.wait_rand, m.t_dtack, m.t_data, k);
    m.summary(stderr);
    delete top;
    if (kv.count("expect") && kv["expect"] == "romfail") {       // a rule only the program can see
        if (m.finished && m.exit_code != 0) { fprintf(stderr, "ok: the test ROM reports a failure, as this run expects\n"); return 0; }
        fprintf(stderr, "FAIL: the test ROM did not report a failure in a run that must fail\n"); return 1;
    }
    if (expect_fail) {
        if (m.errors) { fprintf(stderr, "ok: the checker reported errors, as this run expects\n"); return 0; }
        fprintf(stderr, "FAIL: the checker stayed silent in a run that must fail\n"); return 1;
    }
    return (bad || m.errors) ? 1 : 0;
}
