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
//     expect=dbg    the run is expected to fail in the check of the debug channel's lines and nowhere else
//     tco=ns        the adapter's output delay at the socket           (default 8)
//     ipl=ns        the IPL lines follow the requests after this time  (default 100)
//     iplskew=ns    ... plus 0..iplskew at random, each line for itself (default 0)
//     iplfix=1      the skew is fixed: line 0 first, line 1 iplskew/2 later, line 2 iplskew later
//     iack500=1     interrupt acknowledges are answered as an A500 answers them: DTACK and the vector number
//                   $18 + level from the ROM's last words, no VPA (amiga_model.h)
//     brrand=N      a second bus master asks for the bus at random, about every 2N clocks of 7M (default 0: only when the ROM says)
//     brearly=1     that master is faulty: it takes the bus without waiting for BG
//     fault=N       (only in the build with B64_FAULTS) break a rule of the adapter:
//                   the bits are listed in tb/adapter/README.md
//     sdd=ns        the SDRAM's clock arrives this much later than the bench assumes: the delay
//                   of the clock on its way out plus that of the data on its way in  (default 0; above 12x: 4)
//     tac=ns        the SDRAM's access time from its clock                         (default 5.4)
//     cold=1        both caches are emptied when the timed pass of bench c starts
//     dbg=0         do not look at the debug channel at the end of the run (default 1)
//     dbgtext=1     print what the debug channel sent
//     cmds=1        send commands to the debug channel while the test ROM runs
//     id=hhhh       the build's number the debug channel must show       (default 13C4; 83E5 at 14x; 34E6, 55E7 and 56CB
//                   at 16x, 20x and 22x)
//     fault4=N      (the build with B64_FAULTS) one rule of the test speeds broken: 1 tRCD a clock short, 2 tRC, 4 the
//                   clock more behind a write (tRAS), 8 the late read a clock early, 16 the flash's clock at twice the
//                   speed, 32 the card's clock at twice the speed, 64 the card's start-up at full speed
//     b=hh          ... and its item `b`                                 (default 10; 11 with the FPU; 12 and 13 as a 68030)
//     sel=N trig=x  the small ROM (rom/dbg.s): make situation N; the trace must stop for reason x
//     link=1        the small ROM rom/link.s: every bus cycle in the ROM space is compared with a list (link_check.h)
//     cycfile=NAME  (R1) a line for every ended bus cycle of the Amiga side: time, address, data, strobes, length, gap
//     nogap=1       the small ROM rom/nogap.s (session R1): every data cycle in its part of Chip RAM and in the register
//                   space is compared with a list, and the cycles the rule covers begin without a pause (gap_check.h)
//     plain=1       the build without boards: the ROM's text must be right up to autoconfig
//     reload=N      after N clocks a bitstream is loaded: all pins let go for 1 ms, then a new start
//     pll=ns        (only in a build with MUL above 12) the new clock's edge against the edge of the 12x clock
//                   that makes the PLL's reference: the reference's way to the PLL, the PLL's own error, the
//                   difference of the two clock trees                              (default 3)
//     prof=1        where the clocks of the timed pass go, by kind of instruction (prof.h; make -C tb prof)
//     iprof=1       the clocks of every instruction between $08010000 and $080101FF (tb/fpu/chiptime.sh): for each
//                   address how often it ran, its clocks, and of those (in a build with the FPU) the clocks before the
//                   FPU was first busy, while it was busy, and after.  Printed and cleared at each write to $09000028
//     trace=1       print every instruction's address;  v=1  model messages
//     dport=1       (68030 build) print every access of the data port, on both sides of the MMU block
//     blk=N blkn=M  (68030 build) print the MMU block's state in every clock from clock N on, for M clocks (200)
//   Only in a build with the IDE board (B64_IDE, the bench with TB_IDE; docs/IDE_SPEC.md):
//     lide=FILE     the configuration flash has this file at $100000 (lide.rom); without it the flash is empty ($FF)
//     flashimg=FILE the configuration flash's contents from address 0 (what tools/ide/mkflash.py makes)
//     card=N        an SD card of N sectors is in the socket (sdcard_model.h); without it the socket is empty
//     cardkind=K    0 a card that counts in blocks, 1 one of the second version that counts in bytes, 2 the first version
//     cardcheck=1   at the end the card must hold what tb/ide/fw/idetest.c leaves on it
//     ledslip=N     (the disk light, docs/ADAPTER_SPEC.md 15.2; tb/led) from clock N on the grid's "slipped" is set by
//                   the bench: red must be steady from there on, and the run ends with the bench's complaint about it
//     cardslow=N    the card lets 1 to N bytes pass before an answer, a block or the end of busy (default 2; 1: always one,
//                   so that two runs can be compared to the clock)
//     cardfirst=N cardeach=N cardbusy=N cardirr=K,N   a card that is slow as real ones are (sdcard_model.h), in bytes of
//                   32 clocks: before the first block of a read, before each later block, busy after each written
//                   block, and about one block in K with N bytes more
//     heldchk=1     the run must show what tb/ide/fw/idetest.c's part 6 makes: 24 or more bus cycles (its queued Chip RAM
//                   writes) ended and 4 or more refreshes ran while reads of the status were held
//     heldbg=1      the run must show the bus granted to another master during a held read of the status (with brrand=)
//     cardlate=N    the card takes a write of sector N and its status then says that it failed; the sector is not
//                   stored (default 8128, which idetest.c uses; 0: no such sector)
//     spid=N        the flash's data arrives N system clocks late (default 1; 0 to 2 must work).  (D2) The card's
//                   data has its own timing in nanoseconds since revision 9: carddly=MIN,MAX (default 6,9)
//     fault2=N      (only with B64_FAULTS) the IDE board's fault bits, tb/ide/README.md
//     fault3=N      (only with B64_FAULTS) the cache switch's fault bits, tb/adapter/README.md
//     from=ns to=ns print every change of the adapter's pins in this span
//     strict=1      every interrupt acknowledge for a level the lines no longer ask for is an error, as before session
//                   Q1 (irq_check.h's allowance is off): the must-fail run that shows what that rule objected to
//     irqoff=1      the small ROM rom/irqoff.s (session Q1): for every trial of it, when the request reached the pins
//                   and the core, when the core asked for the write that disables it, when it decided to take the
//                   interrupt and when it acknowledged; a table at the end.  irqoff=2: a line for every trial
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
// Above 12x (MUL, the build's parameter) the adapter makes its clock with a PLL (b64_clk.v), and the
// bench is the PLL (pll_sim.v).  The 12x clock and the 7M pin are then driven at their own times.  The
// bench waits for the reference, gives LOCK, and puts the new clock's edges on the reference's plus
// `pll`, MUL / 2 of them for each.  From then on an edge of the reference at any other place is an error.
// Clock k is then at T0 + k * P, and every other rule above is the same.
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
#include "prof.h"
#ifdef TB_SD32
#include "../softice/sdram32_model.h"      // (SI1) the SoftIce module's memory with 32 data lines
#else
#include "sdram_model.h"
#endif
#include "dbg_check.h"
#include "link_check.h"
#include "gap_check.h"
#include "irq_check.h"
#ifdef TB_IDE
#include "../ide/flash_model.h"
#include "../ide/sdcard4_model.h"
#include "../led/led_check.h"
#ifndef TB_GRN_BIT
#define TB_GRN_BIT 22            // the green LED's own bit of that divider (b64_top's GRN_BIT)
#endif
#ifndef TB_LED_BIT
#define TB_LED_BIT 19            // the bit of the green LED's divider that is the disk light's frame (b64_top's LED_BIT)
#endif
#endif
#include <memory>
#include <algorithm>
#include <deque>
#include <map>

#ifndef MUL
#define MUL 12
#endif
// the most clocks the IDE board holds a read of the status: 12.02 us at every speed (b64_top.v's IDE_HOLD)
#ifndef IDE_HOLD
#define IDE_HOLD (MUL > 14 ? (1023 * MUL + 11) / 12 : 1023)
#endif
#define DBG(x) (top->rootp->b64_top__DOT__g_dbg__DOT__u_dbg__DOT__##x)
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
    bool expect_fail = kv.count("expect") && kv["expect"] == "fail", trace = num("trace", 0) != 0, dport = num("dport", 0) != 0; (void)dport;
    long blk_from = (long)num("blk", 0), blk_n = (long)num("blkn", 200); (void)blk_from; (void)blk_n;
    const bool mkchk = num("mkchk", 1) != 0, mkchk3 = num("mkchk", 1) == 3; (void)mkchk3;   /* mkchk=2: the counts at the end; 3: and every such clock */
    long mk_n[6] = {0}, mk_kpkf = -1, mk_kclr = -1; (void)mkchk; (void)mk_kpkf; (void)mk_kclr;
    TCO = num("tco", 8.0);
    m.t_ipl = num("ipl", 100); m.ipl_skew = (int)num("iplskew", 0); m.ipl_fix = num("iplfix", 0) != 0;
    m.br_rand = (int)num("brrand", 0); m.br_early = num("brearly", 0) != 0;
    m.iack500 = num("iack500", 0) != 0;
    m.init((uint32_t)num("seed", 1));
    SdramModel sd; sd.init((uint32_t)num("seed", 1));
#ifdef TB_SD32
    sd.tAC = num("tac", -1);                                     // (the data sheet's own for the latency, unless one is given)
    sd.pin_fault = (int)num("sdpin", 0);                         // a fault of the board planted at the memory's pins (sdram32_model.h)
#else
    sd.tAC = num("tac", 5.4);
#endif
    const double sdd = num("sdd", MUL == 12 ? 0 : MUL == 14 ? 4 : 3);
    std::deque<std::pair<double, SdPins>> sd_edges;              // clock edges the SDRAM has not seen yet
    auto sd_dq = [&](double t) {                                 // the SDRAM's data pins at time t
        while (!sd_edges.empty() && sd_edges.front().first <= t) { sd.edge(sd_edges.front().first, sd_edges.front().second); sd_edges.pop_front(); }
        return sd.dq(t);
    };
    long mark[16] = {0}, q_clk = -1, q_clk2 = -1, bc_calls = 0, bc_start = -1, bc_end = -1, bc_insn = 0;
    bool bc_on = false, d_was = false, cold = num("cold", 0) != 0;
    Prof prof; bool prof_on = num("prof", 0) != 0;      // prof=1: where the clocks of the timed pass go (prof.h)
    long bc_ev[11] = {0};
    const bool iprof = num("iprof", 0) != 0;                     // the profile of iprof=1
    static long pf_n[256], pf_c[256], pf_pre[256], pf_busy[256]; int pf_cur = -1, pf_set = 0; bool pf_seen = false, pf_any = false;
    long h_i[16] = {0}, h_d[16] = {0}, h_w[16] = {0}, h_i0 = 0, h_d0 = 0; bool h_ir = false, h_dr = false; uint32_t h_ia = 0;
    // (P1, for estimates only; nothing of it is in the design) what other shapes of the data cache's fast path would
    // have answered of the timed pass's reads from the SDRAM: a table of recent lines with 16, 32, 64 or 128 places
    // (the design has 16), and a store of the last long words read or written, with 16 or 32 places.
    uint32_t e_rl[4][128]; uint32_t e_l0[2][32]; long e_rd = 0, e_rlh[4] = {0}, e_l0h[2] = {0};
    memset(e_rl, 0xFF, sizeof e_rl); memset(e_l0, 0xFF, sizeof e_l0);
    if (!m.load_rom(argv[1])) { perror(argv[1]); return 2; }
    const double P = m.period7 / MUL, P12 = m.period7 / 12.0;
    double T0 = 0;                                               // clock 0
    m.plain = num("plain", 0) != 0; m.sel = (int)num("sel", 0);
    DbgCheck dbg(m);
    std::unique_ptr<LinkCheck> lnk; if (num("link", 0) != 0) lnk.reset(new LinkCheck(m));
    if (kv.count("cycfile")) m.cyc_file = fopen(kv["cycfile"].c_str(), "w");
    std::unique_ptr<GapCheck> gap; if (num("nogap", 0) != 0) gap.reset(new GapCheck(m));
    if (gap) gap->late_max = MUL == 12 ? 3 : MUL <= 16 ? 4 : MUL == 20 ? 5 : 6;   // (B1) the specification's LATE (4.11), the bench's own table
    const bool dbg_on = num("dbg", 1) != 0, cmds = num("cmds", 0) != 0;
    long reload = (long)num("reload", 0), k_cfg = 0, k_clr = -1; bool trig_seen = false;     // k_cfg: the clock the (last) configuration ended at

    Vb64_top *top = new Vb64_top;
    top->clk_12x = 0; top->clk_7m = 0; top->cfgin_n = 0; top->uart_rx = 1; top->cpu_br_n = 1; top->cpu_bgack_n = 1;
    top->cpu_ipl_n = 7; top->cpu_dtack_n = 1; top->cpu_vpa_n = 1; top->cpu_berr_n = 1; top->cpu_reset_n = 0; top->cpu_halt_n = 0;
    top->eval();
#ifdef B64_FAULTS
    top->rootp->b64_top__DOT__tb_fault = (uint32_t)num("fault", 0);     // (after the first evaluation, which runs the initial values)
    top->rootp->b64_top__DOT__tb_fault3 = (uint32_t)num("fault3", 0);   // the cache switch's fault bits (tb/adapter/README.md)
    top->rootp->b64_top__DOT__tb_fault4 = (uint32_t)num("fault4", 0);   // (F1) the rules of the test speeds; (L1) the disk light's faults in [31:29] (b64_top.v)
#ifdef TB_SD32
    top->rootp->b64_top__DOT__tb_fault5 = (uint32_t)num("fault5", 0);   // (SI1) the 32-bit memory's own planted faults (b64_sdram32.v, fault[9:7])
#endif
    top->eval();
#else
    if (kv.count("fault") || kv.count("fault3") || kv.count("fault4")) { fprintf(stderr, "fault=, fault3= and fault4= need the build with B64_FAULTS\n"); return 2; }
#endif
#ifdef TB_IDE
    SpiFlash flash; SdCard4 card; std::vector<uint8_t> card_mem, lide_rom;
    // the disk light (tb/led/led_check.h): looked at in every clock of every run of this build
    LedCheck led_chk(1L << TB_LED_BIT);
    GreenCheck grn_chk(TB_GRN_BIT);       // the green LED: four flashes after the FPGA is loaded, then dark (15.3)
    long led_rq[3] = {0, 0, 0}, led_first = -1, led_last = -1; bool led_rq_q = false;
    const long led_slip = (long)num("ledslip", -1);
    const int spid = (int)num("spid", 1);
    std::deque<int> fl_q(spid, 1);
    auto slurp = [&](const std::string &fn) {
        std::vector<uint8_t> d; FILE *f = fopen(fn.c_str(), "rb");
        if (!f) { perror(fn.c_str()); exit(2); }
        for (int c; (c = fgetc(f)) != EOF; ) d.push_back((uint8_t)c);
        fclose(f); return d;
    };
#ifdef TB_SD32
    // (SI1) the SoftIce module: the ROM at $180000 of the flash with eight bytes behind it, the letters "CSI1" and
    // the check word (b64_flash.v with B64_SOFTICE; tools/softice/mkimage.py writes the same), read by command $03.
    // flbad=N plants a flash that must give NO ROM: 1 one bit of the ROM's middle changed, 2 the letters wrong (the
    // check word right for them), 3 the ROM alone, nothing behind it, 4 the ROM at the present module's place
    // ($100000) only, 5 the check word of another start value, 6 one bit of the ROM's last mark changed and the
    // check word right for that.
    flash.rd_cmd = 0x03; flash.n_hdr = 4;
    const int flbad = (int)num("flbad", 0);
    auto si_tail = [](std::vector<uint8_t> v, const char *tag, uint32_t c) {       // the ROM with its eight bytes
        for (int i = 0; i < 4; i++) v.push_back((uint8_t)tag[i]);
        for (uint8_t b : v) for (int j = 7; j >= 0; j--) c = (c << 1) ^ ((((c >> 31) ^ (b >> j)) & 1) ? 0x04C11DB7u : 0);
        for (int i = 3; i >= 0; i--) v.push_back((uint8_t)(c >> (8 * i)));
        return v;
    };
    bool si_img_ok = true;
    if (kv.count("flashimg")) {
        auto d = slurp(kv["flashimg"]); flash.put(0, d.data(), d.size());
        if (d.size() >= 0x188008) { lide_rom.assign(d.begin() + 0x180000, d.begin() + 0x188000);
            si_img_ok = si_tail(lide_rom, "CSI1", 0xFFFFFFFFu) == std::vector<uint8_t>(d.begin() + 0x180000, d.begin() + 0x188008); }
    }
    if (kv.count("lide")) {
        lide_rom = slurp(kv["lide"]);
        std::vector<uint8_t> r = lide_rom;
        if (flbad == 6 && r.size() == 32768) r[32766] ^= 0x04;
        std::vector<uint8_t> v = si_tail(r, flbad == 2 ? "CSI2" : "CSI1", flbad == 5 ? 0u : 0xFFFFFFFFu);
        if (flbad == 1) v[0x4321] ^= 0x10;
        if (flbad == 3) v.resize(v.size() - 8);
        flash.put(flbad == 4 ? 0x100000 : 0x180000, v.data(), v.size());
    }
    const bool has_rom = lide_rom.size() == 32768 && !memcmp(lide_rom.data(), "LIV2", 4) && !flbad && si_img_ok;
#else
    if (kv.count("flashimg")) { auto d = slurp(kv["flashimg"]); flash.put(0, d.data(), d.size()); if (d.size() >= 0x108000) lide_rom.assign(d.begin() + 0x100000, d.begin() + 0x108000); }
    if (kv.count("lide")) { lide_rom = slurp(kv["lide"]); flash.put(0x100000, lide_rom.data(), lide_rom.size()); }
    const bool has_rom = lide_rom.size() == 32768 && !memcmp(lide_rom.data(), "LIV2", 4);
#endif
    const uint64_t card_n = (uint64_t)num("card", 0);
    auto card_byte = [](uint32_t i) { return i < 4 ? (uint8_t)"RDSK"[i] : (uint8_t)((i * 2654435761u) >> 13); };
    card.present = card_n != 0; card.sectors = card_n; card.rs = (uint32_t)num("seed", 1) * 7919u + 1;
    { int kind = (int)num("cardkind", 0); card.ver = kind == 2 ? 1 : 2; card.ccs = kind == 0; }
    card.slow = (int)num("cardslow", 2);
    // (D2) the card in time: cardhs=0 it refuses the switch to high speed (-1: it has no CMD6), carddly=min,max ns of
    // its output, cardmax=MHz above which it gives nonsense, cardnocrc=1 no CMD59, cardfliprd=N and cardflipwr=N one
    // block in N with a wrong bit at the fast clock (cardflipall=1: at any clock)
    { int h = (int)num("cardhs", 1); card.hs_ok = h > 0; card.has_c6 = h >= 0 && card.ver == 2; card.crc_ok = !num("cardnocrc", 0);
      card.unit_ns = num("cardtime", 0) ? 376.0 : 0.0;       // the card's delays as times (units of a byte at 21.28 MHz)
      card.max_mhz = (double)num("cardmax", 0); card.flip_rd = (int)num("cardfliprd", 0); card.flip_wr = (int)num("cardflipwr", 0); card.flip_fast = !num("cardflipall", 0);
      card.fast_ns = (MUL > 14 ? 5.0 : 2.5) * P;               // (between the slow clock's period and the fast one's)
      if (kv.count("carddly")) sscanf(kv["carddly"].c_str(), "%lf,%lf", &card.dly_min, &card.dly_max); }
    // (S4) the card with all its lines (sdcard4_model.h): cardspi=1 a card left in SPI mode, cardpre= the state it is
    // found in, cardw4= 1 it refuses four lines, 2 a data line is stuck (cardbadline=), cardearly=1, cardflipline=
    card.sdmode_ok = !num("cardspi", 0); card.pre = (int)num("cardpre", 0); card.w4kind = (int)num("cardw4", 0); card.badline = (int)num("cardbadline", 2);
    card.early = num("cardearly", 0) != 0; card.tok110 = num("cardtok110", 0) != 0; card.flip_line = (int)num("cardflipline", -1);
    card.rd_first = (int)num("cardfirst", 0); card.rd_each = (int)num("cardeach", 0); card.wr_busy = (int)num("cardbusy", 0);
    if (kv.count("cardirr")) { card.irr = atoi(kv["cardirr"].c_str()); size_t c = kv["cardirr"].find(','); card.irr_n = c == std::string::npos ? 0 : atoi(kv["cardirr"].c_str() + c + 1); }
    card_mem.resize(card_n * 512); for (size_t i = 0; i < card_mem.size(); i++) card_mem[i] = card_byte((uint32_t)i);
    const uint64_t card_late = (uint64_t)num("cardlate", 8128);
    // the time of an access to the board, from the clock of its start to the clock of its answer (b64_ide.v takes
    // the port's inputs through registers: 5 clocks for one step, never fewer; tb/ide/tb_ide_time.cpp has every case)
    long ide_t0 = -1, ide_acc = 0, ide_fast = 0, ide_w1 = 0, ide_w1bad = 0; bool ide_w = false;
    // (D1) the held read of the status register (docs/IDE_SPEC.md section 2, revision 7): its clocks, the clocks of
    // every other access to a register, and what went on in the design during held reads
    long ide_tbad = 0, ide_held = 0, ide_held_clk = 0, ide_hold_max = 0, ide_bsy5 = 0, held_bus = 0, held_bg = 0, held_ref = 0, held_ref0 = 0;
    uint32_t ide_a = 0; int ide_sz = 0; bool ide_we = false, bg_was = true;
    card.io = [&](uint64_t lba, uint8_t *sct, int w) { if (lba >= card_n) return 1; if (w && card_late && lba == card_late) return 2; if (w) memcpy(&card_mem[lba * 512], sct, 512); else memcpy(sct, &card_mem[lba * 512], 512); return 0; };
    top->flash_miso = 1; top->sd_d_i = 15; top->sd_cmd_i = 1;
#ifdef B64_FAULTS
    top->rootp->b64_top__DOT__tb_fault2 = (uint32_t)num("fault2", 0); top->eval();
#endif
#endif
    // refph=N: the SDRAM's refresh timer starts at N and not at 0 (it runs free from power-up, so a longer hold
    // moves the refreshes against the program; with this a run can be given another run's refresh phase)
    if (num("refph", 0)) top->rootp->b64_top__DOT__u_sdram__DOT__ref_cnt = (uint32_t)num("refph", 0);
    m.power_up(read_pins(top));
    long k = 0, hold_clk = -1, sdclk_bad = 0, ld_clk = -1;     // ld_clk: the clock the flash loader was done at (IDE builds)
    bool blue = false;
    // (session Q1) interrupts around the access that takes the request away: the rule of irq_check.h, in every run
    IrqCheck chk;
    m.iack_late_ok = [&](int l) { return chk.late_ok(l); };
    m.on_iack = [&](int) { chk.iack(); };
    if (num("strict", 0) != 0) m.iack_late_ok = nullptr;        // strict=1: the rule as it was before session Q1 (a must-fail run)
    chk.on_bad = [&](long kt, int lvl) {
        static char b[200];
        snprintf(b, sizeof b, "the core decided to take an interrupt of level %d %ld clocks after it asked for an access that can take the request away, before that access's acknowledge (allowed: up to %d)", lvl, kt - chk.T, IrqCheck::W);
        m.bench_err(T0 + kt * P, b);
    };
    // ... and the directed test's notes (irqoff=1)
    const int irqoff = (int)num("irqoff", 0);
    struct Trial { int desc = -1, n_take = 0, n_iack = 0, insn[4] = {0}; long acc0 = 0, accT = 0, late0 = 0, k_arm = -1, k_pin = -1, k_core = -1, k_T = -1, k_ack = -1, k_end = -1, k_take[4] = {0}, k_iack[4] = {0}; bool late[4] = {false}; } tr;
    struct VStat { long nPre = 0, preMin = 0, n = 0, nA = 0, nB = 0, nC = 0, nOdd = 0, nBl[8] = {0}, dT[IrqCheck::W + 2] = {0}, nBend = 0, nBack = 0, late = 0, cBmin = 1e9, cBmax = -1e9, pBmin = 1e9, pBmax = -1e9, iBmin = 1e9, iBmax = -1e9,
                   pAmax = -1e9, pCmin = 1e9, cAmax = -1e9, cCmin = 1e9, tAmin = 1e9, tAmax = -1e9; std::map<int, long> pc; std::map<int, std::pair<long, long>> cov; long covn[12] = {0}, covAll = 0; } vs[16];
    if (irqoff) {
        m.on_irqoff = [&](int reg, uint16_t v, double) {
            if (reg == 0x66) { tr = Trial(); tr.desc = v; }
            else if (reg == 0x60) { tr.k_arm = k; tr.acc0 = chk.n_acc; tr.late0 = m.n_iack_late; }
            else if (reg == 0x64 && tr.k_arm >= 0 && !(tr.desc & 1)) {                  // a trial's end (bit 0 of the description: a warm-up)
                VStat &s = vs[tr.desc >> 12]; int noff = v >> 12, non = (v >> 8) & 15, pcx = v & 0xFF;
                long pr = tr.k_pin - tr.k_T, cr = tr.k_core - tr.k_T;
                s.n++;
                if (tr.n_take && tr.k_take[0] >= tr.k_T - 1) {                          // (not for a trial whose handler ran before the write: the write then comes behind the handler)
                    s.covn[tr.k_T % 12]++; s.covAll++;
                    auto &cv = s.cov[(int)(tr.k_T % 12)]; if (cv.first == 0 && cv.second == 0) cv = {pr, pr}; else { cv.first = std::min(cv.first, pr); cv.second = std::max(cv.second, pr); }
                }
                bool odd = non != 1 || noff > 1 || tr.n_take != noff + non || tr.n_iack != tr.n_take || tr.k_T < 0 || tr.k_pin < 0 || tr.k_end < 0;
                if (odd) s.nOdd++;
                else if (noff) {
                    long d = tr.k_take[0] - tr.k_T;
                    s.nB++; s.nBl[(tr.desc >> 8) & 7]++; if (d < 0) { s.nPre++; s.preMin = std::min(s.preMin, d); } else s.dT[d <= IrqCheck::W ? d : IrqCheck::W + 1]++; s.pc[pcx]++;
                    if (tr.k_take[0] > tr.k_end) s.nBend++;
                    if (tr.k_take[0] > tr.k_ack) s.nBack++;
                    if (tr.late[0]) s.late++;
                    s.cBmin = std::min(s.cBmin, cr); s.cBmax = std::max(s.cBmax, cr); s.pBmin = std::min(s.pBmin, pr); s.pBmax = std::max(s.pBmax, pr);
                    s.iBmin = std::min(s.iBmin, tr.k_iack[0] - tr.k_end); s.iBmax = std::max(s.iBmax, tr.k_iack[0] - tr.k_end);
                } else if (tr.k_take[0] < tr.k_T) {
                    s.nA++; s.pAmax = std::max(s.pAmax, pr); s.cAmax = std::max(s.cAmax, cr);
                    s.tAmin = std::min(s.tAmin, tr.k_take[0] - tr.k_T); s.tAmax = std::max(s.tAmax, tr.k_take[0] - tr.k_T);
                } else { s.nC++; s.pCmin = std::min(s.pCmin, pr); s.cCmin = std::min(s.cCmin, cr); if (tr.k_take[0] <= tr.k_ack) s.nOdd++; }
                if (irqoff > 1 || odd)
                    fprintf(stderr, "trial %04x: %s  pins %+ld core %+ld (clocks from the core's request for the write, at clock %ld, phase %ld), acknowledged %+ld, its cycle's end %+ld; "
                            "taken %d: %+ld (%d instructions behind) %+ld; acknowledges %d: %+ld%s %+ld; the program: %d behind the write (at word %d), %d with the request on\n",
                            tr.desc, odd ? "ODD" : noff ? "B" : tr.k_take[0] < tr.k_T ? "A" : "C", pr, cr, tr.k_T, tr.k_T % 12, tr.k_ack - tr.k_T, tr.k_end - tr.k_T,
                            tr.n_take, tr.k_take[0] - tr.k_T, tr.insn[0], tr.n_take > 1 ? tr.k_take[1] - tr.k_T : 0, tr.n_iack, tr.k_iack[0] - tr.k_T, tr.late[0] ? " (lines changed)" : "",
                            tr.n_iack > 1 ? tr.k_iack[1] - tr.k_T : 0, noff, pcx, non);
                tr.k_arm = -1;
            }
        };
        chk.on_take = [&](long kt, int, long) { if (tr.k_arm >= 0 && tr.n_take < 4) { tr.k_take[tr.n_take] = kt; tr.insn[tr.n_take++] = tr.k_T >= 0 ? (int)chk.take_insn : -1; } };
        m.on_end = [&](const AmigaModel::Cyc &q, double) {
            if (tr.k_arm < 0) return;
            if (q.fc == 7) { if (tr.n_iack < 4) { tr.late[tr.n_iack] = m.n_iack_late != tr.late0; tr.late0 = m.n_iack_late; tr.k_iack[tr.n_iack++] = k; } }
            else if (tr.k_T >= 0 && tr.k_end < 0 && (q.how == 'V' || q.we) && IrqCheck::such(q.a, q.we)) tr.k_end = k;
        };
    }
#if MUL != 12
    // the 12x clock, with the 7M pin, up to time t: half period j ends at j * P12 / 2 (even: a rising edge)
    const double pll = num("pll", 3.0);
    #define PLL(x) top->rootp->b64_top__DOT__g_pll__DOT__u_clk__DOT__u_pll__DOT__##x
    #define CLKU(x) top->rootp->b64_top__DOT__g_pll__DOT__u_clk__DOT__##x
    long j12 = 0; double t_ref = -1; bool ref_was = false, pll_on = false; long n_ref = 0;
    auto to12 = [&](double t) {
        for (; j12 * P12 / 2 < t; j12++) {
            double tj = j12 * P12 / 2;
            if (j12 & 1) top->clk_7m = m.pin_7m(tj + INS);
            top->clk_12x = !(j12 & 1); top->eval();
            bool r = CLKU(ref14);
            if (r && !ref_was) {
                n_ref++;
                if (pll_on) {
                    double d = (tj - t_ref) / (m.period7 / 2);
                    if (std::fabs(d - std::lround(d)) > 1e-6) m.bench_err(tj, "the PLL's reference moved against 7M");
                } else t_ref = tj;
            }
            ref_was = r;
        }
    };
    auto lock = [&](double from) {                               // a start: returns the time of the first clock
        double t = from; pll_on = false; n_ref = 0; ref_was = false;
        while (n_ref < 10) { t += P12; to12(t); m.tick(t + INS); if (t > from + 1e6) { fprintf(stderr, "FAIL: no reference for the PLL\n"); exit(1); } }
        pll_on = true; PLL(tb_lock) = 1;
        while (!((CLKU(n) >> 4) & 1)) { t += P12; to12(t); m.tick(t + INS); }
        t += P12; to12(t);
        double t1 = t_ref + pll; t1 += std::ceil((t + P12 - t1) / P) * P;
        top->rootp->b64_top__DOT__g_pll__DOT__u_clk__DOT__u_gate__DOT__en = 1;     // (CE was taken in the low half before)
        return t1;
    };
    T0 = lock(0);
#else
    auto to12 = [&](double) { };
#endif
    auto step = [&]() {
        double te = T0 + k * P;
        to12(te);
        m.tick(te + INS);
        AdapterInputs in = m.inputs(te + INS);
        top->cpu_dtack_n = in.dtack_n; top->cpu_vpa_n = in.vpa_n; top->cpu_berr_n = in.berr_n;
        top->cpu_br_n = in.br_n; top->cpu_bgack_n = in.bgack_n; top->cpu_ipl_n = in.ipl_n;
        top->cpu_reset_n = in.reset_n; top->cpu_halt_n = in.halt_n; top->cpu_d = in.d;
        top->sdram_dq = sd_dq(te);
#ifdef TB_IDE
        top->sd_cmd_i = card.cmd_in(te); top->sd_d_i = card.dat_in(te);                            // (D2) the card's data at this edge, and at the falling one below
#endif
        top->uart_rx = dbg.tx();
        const int bus_st0 = top->rootp->b64_top__DOT__u_bus__DOT__st, bus_lc0 = top->rootp->b64_top__DOT__u_bus__DOT__lc, bus_fc0 = top->rootp->b64_top__DOT__u_bus__DOT__fc_o;
#if MUL == 12
        top->clk_12x = 1; top->eval();
#else
        PLL(tb_clk) = 1; top->eval();
#endif
        // (R1) an access that begins from the idle bus: how many clocks were left of the time in which it may (0: at step 0)
        if (gap && bus_st0 == 0 && top->rootp->b64_top__DOT__u_bus__DOT__st == 1) gap->began(bus_lc0, bus_fc0 != top->rootp->b64_top__DOT__u_bus__DOT__fc_o);
#ifdef TB_IDE
        // the flash and the card see the pins of this clock; what they answer arrives `spid` clocks later
        flash.pins(top->flash_cs_n, top->rootp->b64_top__DOT__u_mclk__DOT__mclk, top->flash_mosi, te + TCO);
        card.pins4(top->sd_clk, top->sd_cmd_o, top->sd_cmd_t, top->sd_d_o, top->sd_d_t, te);             // (the card's delay is the model's: dly_min, dly_max)
        fl_q.push_back(flash.miso());
        top->flash_miso = fl_q.front(); fl_q.pop_front();
        {   // the disk light: the request line, the two faults, the pin, and the clocks in which the divider counts
            auto *r = top->rootp;
            if (led_slip >= 0 && k >= led_slip) { r->b64_top__DOT__u_grid__DOT__slipped = 1; top->eval(); }
            bool rq = r->b64_top__DOT__sdc_req;
            if (rq && !led_rq_q) { led_rq[r->b64_top__DOT__sdc_kind % 3]++; if (led_first < 0) led_first = k; }
            if (rq) led_last = k;
            led_rq_q = rq;
            led_chk.step(rq, r->b64_top__DOT__halted || r->b64_top__DOT__slipped, top->led_r, r->b64_top__DOT__tick_r && r->b64_top__DOT__locked);
            grn_chk.step(top->led_g, r->b64_top__DOT__tick_r && r->b64_top__DOT__locked);
        }
#endif
        dbg.rx(top->uart_tx);
        if (DBG(stop_now)) dbg.stopped(k);
        dbg.clock();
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
#ifdef TB_IDE
                if (n == 13) fprintf(stderr, "IDE: 300 sectors read by the driver in %ld clocks: %.0f KB/s at 85.13 MHz\n", k - mark[12], 150.0 * 85130000.0 / (k - mark[12]));
                if (n == 15) fprintf(stderr, "IDE: 258 sectors written by the driver in %ld clocks: %.0f KB/s at 85.13 MHz\n", k - mark[14], 129.0 * 85130000.0 / (k - mark[14]));
#endif
                if (n == 10 && iprof) {
                    if (pf_any) {
                        for (int i = 0; i < 256; i++) if (pf_n[i])
                            fprintf(stderr, "prof %d %08X %ld %ld %ld %ld %ld\n", pf_set, 0x08010000u + 2 * i, pf_n[i], pf_c[i], pf_pre[i], pf_busy[i], pf_c[i] - pf_pre[i] - pf_busy[i]);
                        pf_set++;
                    }
                    for (int i = 0; i < 256; i++) pf_n[i] = pf_c[i] = pf_pre[i] = pf_busy[i] = 0;
                    pf_any = false;
                }
            }
            d_was = d_now;
#ifdef TB_IDE
            // while a read is held (its sixth clock and later): bus cycles that end, the bus granted to another master
            if (ide_t0 >= 0 && k - ide_t0 > 5) { if (r->b64_top__DOT__ab_done) held_bus++; if (!top->cpu_bg_n && bg_was) held_bg++; }
            bg_was = top->cpu_bg_n;
            if (r->b64_top__DOT__ctl_start && r->b64_top__DOT__ide_hit) {
                ide_t0 = k; ide_w = r->b64_top__DOT__d_we && r->b64_top__DOT__d_size < 2;
                ide_a = r->b64_top__DOT__d_addr & 0xFFFF; ide_sz = r->b64_top__DOT__d_size; ide_we = r->b64_top__DOT__d_we; held_ref0 = sd.n_ref;
            }
            else if (r->b64_top__DOT__ide_ld && ide_t0 >= 0) {
                long d = k - ide_t0;
                {   // a register's clocks are fixed; only a one-step read of the status may take longer, and IDE_HOLD clocks longer at most (1,023 at 12x)
                    const bool reg = ide_a >= 0x1000 && ide_a < 0x3000 && !(ide_sz == 0 && (ide_a & 1)) && !(ide_sz && (ide_a & 1)) && ide_sz != 3;
                    const bool regs = !r->b64_top__DOT__u_ide__DOT__rom_all, one = ide_sz < 2;
                    const bool st = reg && regs && !ide_we && one && (ide_a & 0xFE00) == 0x1E00;
                    const uint32_t v = (r->b64_top__DOT__u_ide__DOT__ld_data >> (ide_sz ? 8 : 0)) & 0xFF;
                    if (st) {
                        if (d > 5) { ide_held++; ide_held_clk += d - 5; if (d - 5 > ide_hold_max) ide_hold_max = d - 5; held_ref += sd.n_ref - held_ref0; }
                        if (d > 5 + IDE_HOLD) { if (ide_tbad++ < 5) fprintf(stderr, "CHECK [IDE time]: a read of the status register was answered after %ld clocks (clock %ld)\n", d, k); }
                        // a read that says BSY was held to the end (but for a card that is starting, which is not held)
                        if (v == 0x80 && !r->b64_top__DOT__sdc_starting && d != 5 + IDE_HOLD) { if (ide_bsy5++ < 5) fprintf(stderr, "CHECK [IDE time]: a read of the status that says BSY was answered after %ld clocks, not %d (clock %ld)\n", d, 5 + IDE_HOLD, k); }
                    } else if (reg && (regs || ide_we) && d != (one ? 5 : 8)) { if (ide_tbad++ < 5) fprintf(stderr, "CHECK [IDE time]: $%04X size code %d %s was answered after %ld clocks (clock %ld)\n", ide_a, ide_sz, ide_we ? "written" : "read", d, k); }
                }
                if (!ide_acc || d < ide_fast) ide_fast = d;
                ide_acc++;
                if (ide_w) { ide_w1++; if (d != 5) ide_w1bad++; }     // a byte or a word written is always one step
                ide_t0 = -1;
            }
            if (r->b64_top__DOT__core_rst) ide_t0 = -1;
#endif
            for (int e = 0; e < 11; e++) if (r->b64_top__DOT__cache_ev & (1u << e)) m.cev[e]++;
            {   // how long the core's accesses take (clocks from the request to the acknowledge), in the timed pass
                bool ir = r->b64_top__DOT__i_req; uint32_t ia = r->b64_top__DOT__i_addr;
                if (ir && (!h_ir || ia != h_ia)) h_i0 = k;
                if (ir && r->b64_top__DOT__i_ack && k > h_i0) { if (bc_on) h_i[std::min(k - h_i0 + 1, 15L)]++; h_i0 = k + 1; }
                h_ir = ir; h_ia = ia;
                bool dr = r->b64_top__DOT__d_req;
                if (dr && !h_dr) h_d0 = k;
                if (dr && r->b64_top__DOT__d_ack && bc_on) (r->b64_top__DOT__d_we ? h_w : h_d)[std::min(k - h_d0 + 1, 15L)]++;
                if (dr && r->b64_top__DOT__d_ack && bc_on && (r->b64_top__DOT__d_addr >> 24) == 8) {
                    uint32_t a = r->b64_top__DOT__d_addr, sz = r->b64_top__DOT__d_size;
                    uint32_t nb = sz == 0 ? 1 : sz == 1 ? 2 : sz == 2 ? 4 : 3; bool one = (a & 3) + nb <= 4, wr = r->b64_top__DOT__d_we;
                    if (!wr) e_rd++;
                    for (int j = 0; j < 4; j++) {                   // the recent lines: a read's line gets its place
                        uint32_t ln = a >> 4, ix = ln & ((16u << j) - 1);
                        if (!wr) { if (one && e_rl[j][ix] == ln) e_rlh[j]++; e_rl[j][ix] = ln; }
                    }
                    for (int j = 0; j < 2; j++) {                   // the last long words: a read's
                        uint32_t lw = a >> 2, ix = lw & ((16u << j) - 1);
                        if (!wr) { if (one && e_l0[j][ix] == lw) e_l0h[j]++; if (one) e_l0[j][ix] = lw; }
                        else if (one) { if (e_l0[j][ix] != lw) e_l0[j][ix] = ~0u; }     // (a write keeps its own long word's place and empties another's)
                        else { if (e_l0[j][ix] == lw) e_l0[j][ix] = ~0u; uint32_t i2 = (lw + 1) & ((16u << j) - 1); if (e_l0[j][i2] == lw + 1) e_l0[j][i2] = ~0u; }
                    }
                }
                h_dr = dr;
            }
            if (bc_on) for (int e = 0; e < 11; e++) if (r->b64_top__DOT__cache_ev & (1u << e)) bc_ev[e]++;
            if (pf_cur >= 0) {                                   // (the clock in which an instruction is reported is its first)
#ifdef TB_FPU
                bool fb = r->b64_top__DOT__core__DOT__fp_busy;
#else
                bool fb = false;
#endif
                pf_c[pf_cur]++;
                if (fb) { pf_busy[pf_cur]++; pf_seen = true; } else if (!pf_seen) pf_pre[pf_cur]++;
            }
            if (prof_on && bc_on && !r->b64_top__DOT__core__DOT__dbg_insn) prof.clock(r, k);
            if (r->b64_top__DOT__core__DOT__dbg_insn) {
                uint32_t pc = r->b64_top__DOT__core__DOT__dbg_pc;
                if (prof_on && bc_on && pc != 0x08000200u) prof.clock(r, k, sd.word(0x1000000u + (pc & 0xFFFFFFu) + 2));
                pf_cur = iprof && pc >= 0x08010000u && pc < 0x08010200u ? (int)(pc - 0x08010000u) / 2 : -1;
                if (pf_cur >= 0) { pf_n[pf_cur]++; pf_any = true; pf_seen = false; }
                if (bc_on) { if (pc == 0x08000200u) { bc_on = false; bc_end = k; } else bc_insn++; }
                if (pc == 0x08010000u && ++bc_calls == 2) { bc_on = true; bc_start = k; bc_insn = 1; }
                if (pc == 0x08010000u && bc_calls == 2 && cold) {     // empty both caches at this moment
                    for (int i = 0; i < 1024; i++) {
                        r->b64_top__DOT__u_ports__DOT__u_ic__DOT__it_mem[i] = 0; r->b64_top__DOT__u_ports__DOT__u_ic__DOT__it_snp[i] = 0;
                        r->b64_top__DOT__u_ports__DOT__u_dc__DOT__dt_mem[i] = 0;
                    }
                    r->b64_top__DOT__u_ports__DOT__u_ic__DOT__im_v = 0; r->b64_top__DOT__u_ports__DOT__u_ic__DOT__in_v = 0;
                    for (auto &e : r->b64_top__DOT__u_ports__DOT__u_dc__DOT__rl_mem.m_storage) e = 0;
                }
            }
        }
        m.pins(te + TCO, read_pins(top));
        {   // (session Q1) the rule of irq_check.h; the directed test's notes
            auto *r = top->rootp;
#ifdef TB_MMU
            const bool c_req = r->b64_top__DOT__c_d_req, tr_on = r->b64_top__DOT__mmu_tr_on, walk = r->b64_top__DOT__d_walk;
#else
            const bool c_req = r->b64_top__DOT__d_req, tr_on = false, walk = false;
#endif
            chk.clock(k, c_req, tr_on, r->b64_top__DOT__d_req && !walk, r->b64_top__DOT__d_we, r->b64_top__DOT__d_addr, r->b64_top__DOT__d_ack || r->b64_top__DOT__d_berr,
                      r->b64_top__DOT__core__DOT__evt_take && !r->b64_top__DOT__core__DOT__tp, r->b64_top__DOT__core__DOT__ilv_p, r->b64_top__DOT__core__DOT__dbg_insn);
            if (tr.k_arm >= 0) {
                if (tr.k_pin < 0 && top->cpu_ipl_n != 7) tr.k_pin = k;
                if (tr.k_core < 0 && r->b64_top__DOT__ipl != 0) tr.k_core = k;
                if (chk.n_acc > tr.acc0) {                       // (the disabling write: the first write to INTENA or to a CIA's mask)
                    const uint32_t da = r->b64_top__DOT__d_addr;
                    if (tr.k_T < 0 && r->b64_top__DOT__d_we && (da == 0xDFF09Au || da == 0xBFED01u || da == 0xBFDD00u)) { tr.k_T = chk.T; tr.accT = chk.n_acc; }
                    tr.acc0 = chk.n_acc;
                }
                if (tr.k_T >= 0 && tr.k_ack < 0 && !chk.open && chk.n_acc == tr.accT) tr.k_ack = chk.k_ack;
            }
        }
        if (hold_clk < 0 && m.power_up_done()) hold_clk = k;
#ifdef TB_IDE
        if (ld_clk < 0 && top->rootp->b64_top__DOT__fl_done) ld_clk = k;
#endif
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
#ifdef TB_MMU
        if (mkchk) {
            // (S9f, O-280) A mark of a cache holds for the address space of the translation it came from, in every clock
            // of every run of the 68030 (mkchk=0 switches the check off).  The caches take a mark's space from the port:
            //  - the instruction cache in any clock of a request of the block's own with i_pkf (its recent lines, the
            //    line it fills, the line it looks up ahead): the port's supervisor bit must be the one the block
            //    looked the address up with (il_super);
            //  - the data cache in the clock before its second (spq) and the mark's leave in its second clock or with
            //    the acknowledge of a read from a recent line (pk_fl): the space it holds must be function code bits 2
            //    and 0 of the block's translation (wfc), which is still the access in hand in both clocks;
            //  - and no mark is written from a leave that was taken before the marks were last dropped.
            auto *r = top->rootp;
            #define BLK(x) r->b64_top__DOT__u_mmu__DOT__u_blk__DOT__##x
            #define DCA(x) r->b64_top__DOT__u_ports__DOT__u_dc__DOT__##x
            if (r->b64_top__DOT__i_req && r->b64_top__DOT__pi_fl && r->b64_top__DOT__i_super != BLK(il_super)) {
                if (!mk_n[0] && !mk_n[1]) m.bench_err(te, "a fetch mark may be made for another address space than its translation's (O-280)");
                mk_n[BLK(il_super) ? 0 : 1]++;
                if (mkchk3) fprintf(stderr, "%10ld  mark: the block's request for %08x, looked up as %s, stands with the port's bit %d\n", k,
                                    (unsigned)(r->b64_top__DOT__i_addr << 2), BLK(il_super) ? "supervisor" : "user", (int)r->b64_top__DOT__i_super);
            }
            const bool d_chk = DCA(st) == 2 && DCA(ours), d_ren = DCA(ren);
            if (r->b64_top__DOT__pd_fl && (d_chk || d_ren)) {
                unsigned wf = BLK(wfc);
                if (DCA(spq) != (((wf >> 1) & 2) | (wf & 1))) {
                    if (!mk_n[2]) m.bench_err(te, "a read's mark may be made for another address space than its translation's");
                    mk_n[2]++;
                }
                mk_n[4]++;
            }
            if (DCA(rl_we) && !DCA(flushing) && !d_ren && DCA(pkfq) && !r->b64_top__DOT__u_ports__DOT__pk_clr && mk_kclr >= mk_kpkf && mk_kpkf >= 0) {
                if (!mk_n[3]) m.bench_err(te, "a read's mark is written from a leave taken before the marks were dropped");
                mk_n[3]++;
            }
            if (DCA(st) == 2) mk_kpkf = k;
            if (r->b64_top__DOT__u_ports__DOT__pk_clr) mk_kclr = k;
            if (r->b64_top__DOT__i_req && r->b64_top__DOT__pi_fl) mk_n[5]++;
            if (mkchk3) {   // (mkchk=3) the instruction cache's marks of its recent lines whenever they change, and every drop
                #define ICA(x) r->b64_top__DOT__u_ports__DOT__u_ic__DOT__##x
                static unsigned o_pk = 0, o_sp = 0; static bool o_clr = false;
                unsigned pk = ICA(im_pk), sp = ICA(im_sp) & pk; bool clr = r->b64_top__DOT__u_ports__DOT__pk_clr;
                if (pk != o_pk || sp != o_sp)
                    fprintf(stderr, "%10ld  marks of the recent lines %x, for supervisor %x; lines %07x0 %07x0 %07x0 %07x0; the core's bit %d, pc %08x\n", k, pk, sp,
                            (unsigned)ICA(im_la)[0], (unsigned)ICA(im_la)[1], (unsigned)ICA(im_la)[2], (unsigned)ICA(im_la)[3],
                            (int)r->b64_top__DOT__i_super, (unsigned)r->b64_top__DOT__core__DOT__dbg_pc);
                if (clr && !o_clr) fprintf(stderr, "%10ld  the marks are dropped\n", k);
                o_pk = pk; o_sp = sp; o_clr = clr;
            }
        }
        if (dport) {   // the data port on both sides of the MMU block (dport=1)
            auto *r = top->rootp;
            if (r->b64_top__DOT__c_d_ack || r->b64_top__DOT__c_d_berr)
                fprintf(stderr, "%10ld  core  %s %08x s%d fc%d w=%08x r=%08x%s\n", k, r->b64_top__DOT__c_d_we ? "W" : "R", r->b64_top__DOT__c_d_addr,
                        r->b64_top__DOT__c_d_size, r->b64_top__DOT__c_d_fc, r->b64_top__DOT__c_d_wdata, r->b64_top__DOT__c_d_rdata, r->b64_top__DOT__c_d_berr ? " BERR" : "");
            if (r->b64_top__DOT__d_ack)
                fprintf(stderr, "%10ld  bus   %s %08x s%d w=%08x r=%08x walk=%d\n", k, r->b64_top__DOT__d_we ? "W" : "R", r->b64_top__DOT__d_addr,
                        r->b64_top__DOT__d_size, r->b64_top__DOT__d_wdata, r->b64_top__DOT__d_rdata, r->b64_top__DOT__d_walk);
        }
        if (blk_from && k >= blk_from && k < blk_from + blk_n) {   // the block's state, every clock (blk=CLOCK blkn=CLOCKS)
            auto *r = top->rootp;
            fprintf(stderr, "%10ld  blk i_st=%d m_st=%d ireq=%d iok=%d try=%d iflt=%d xreq=%d walk=%d gate=%d | core i %d %08x ack=%d berr=%d d %d we=%d %08x ack=%d | bus i %d %08x ack=%d d %d ack=%d\n", k,
                    r->b64_top__DOT__u_mmu__DOT__u_blk__DOT__i_st, r->b64_top__DOT__u_mmu__DOT__u_blk__DOT__m_st, r->b64_top__DOT__u_mmu__DOT__u_blk__DOT__x_ireq,
                    r->b64_top__DOT__u_mmu__DOT__u_blk__DOT__iok, r->b64_top__DOT__u_mmu__DOT__u_blk__DOT__i_try, r->b64_top__DOT__u_mmu__DOT__u_blk__DOT__x_iflt,
                    r->b64_top__DOT__u_mmu__DOT__u_blk__DOT__x_req, r->b64_top__DOT__d_walk, r->b64_top__DOT__u_mmu__DOT__u_blk__DOT__d_gate,
                    r->b64_top__DOT__c_i_req, r->b64_top__DOT__c_i_addr << 2, r->b64_top__DOT__c_i_ack, r->b64_top__DOT__c_i_berr,
                    r->b64_top__DOT__c_d_req, r->b64_top__DOT__c_d_we, r->b64_top__DOT__c_d_addr, r->b64_top__DOT__c_d_ack,
                    r->b64_top__DOT__i_req, r->b64_top__DOT__i_addr << 2, r->b64_top__DOT__i_ack, r->b64_top__DOT__d_req, r->b64_top__DOT__d_ack);
#ifdef TB_BLK_CORE
            auto *c = top->rootp;
            fprintf(stderr, "%10ld  cor freq=%d fen=%d fbad=%d rv=%x jv=%d jp=%d dh=%d hpre=%d irdv=%d bbad=%d bv=%x fdrop=%d farm=%d starve=%d qclr=%d redir=%d fraw=%d dprom=%d pdv=%d\n", k,
                    c->b64_top__DOT__core__DOT__freq, c->b64_top__DOT__core__DOT__fen, c->b64_top__DOT__core__DOT__fbad, c->b64_top__DOT__core__DOT__rv,
                    c->b64_top__DOT__core__DOT__jv, c->b64_top__DOT__core__DOT__jp, c->b64_top__DOT__core__DOT__dh, c->b64_top__DOT__core__DOT__hpre,
                    c->b64_top__DOT__core__DOT__ird_v, c->b64_top__DOT__core__DOT__bbad, c->b64_top__DOT__core__DOT__bv, c->b64_top__DOT__core__DOT__fdrop,
                    c->b64_top__DOT__core__DOT__farm, c->b64_top__DOT__core__DOT__istarve, c->b64_top__DOT__core__DOT__qclr, c->b64_top__DOT__core__DOT__redir,
                    c->b64_top__DOT__core__DOT__fraw, c->b64_top__DOT__core__DOT__dprom, c->b64_top__DOT__core__DOT__pdv);
#endif
        }
#endif
        if (getenv("TB_GRID") && k < atoi(getenv("TB_GRID")))
            fprintf(stderr, "k=%ld 7m=%d ph=%d miss=%d locked=%d slipped=%d lost=%d\n", k, top->clk_7m, top->rootp->b64_top__DOT__u_grid__DOT__ph,
                    top->rootp->b64_top__DOT__u_grid__DOT__miss, top->rootp->b64_top__DOT__u_grid__DOT__locked,
                    top->rootp->b64_top__DOT__u_grid__DOT__slipped, top->rootp->b64_top__DOT__u_grid__DOT__lost);
        to12(te + P / 2);
        top->sdram_dq = sd_dq(te + P / 2);
#ifdef TB_IDE
        top->sd_cmd_i = card.cmd_in(te + P / 2); top->sd_d_i = card.dat_in(te + P / 2);
#endif
#if MUL == 12
        top->clk_7m = m.pin_7m(te + P / 2 + INS);
        top->clk_12x = 0; top->eval();
#else
        PLL(tb_clk) = 0; top->eval();
#endif
        if (top->sdram_clk != 1) sdclk_bad++;
    };
    for (; k < max_clk && !m.finished; k++) {
        if (reload && k == reload) {
            m.unplug(T0 + k * P);
            delete top;
            for (long e = k + 85000; k < e; k++) m.tick(T0 + k * P + INS);             // 1 ms without an adapter
            top = new Vb64_top;
            top->clk_12x = 0; top->clk_7m = 0; top->cfgin_n = 0; top->uart_rx = 1; top->cpu_br_n = 1; top->cpu_bgack_n = 1;
            top->cpu_ipl_n = 7; top->cpu_dtack_n = 1; top->cpu_vpa_n = 1; top->cpu_berr_n = 1; top->cpu_reset_n = 0; top->cpu_halt_n = 0;
            top->eval();
#if MUL != 12
            j12 = 2 * (long)std::ceil((T0 + k * P) / P12); T0 = lock(j12 * P12 / 2) - k * P;
#endif
            sd_edges.clear(); sd.restart(T0 + k * P, 2);
            m.replug(T0 + k * P + TCO, read_pins(top)); m.n_e = k / (5 * MUL);
            k_cfg = k; hold_clk = -1; ld_clk = -1; h_ir = h_dr = d_was = false;
            dbg.rn = 0; dbg.last = true; dbg.line.clear(); dbg.in_dump = false;
        }
        if (cmds) {                                          // characters that mean something and some that do not
            static const char *const what[] = {"s", "d", "x", "r", "D", "?", "r", "c", "s", "\xFF", "dr", "ss", "D"};
            if (k > 3000000 && k % 250000 == 0 && (k - 3000000) / 250000 <= 13) {
                const char *w = what[(k - 3000000) / 250000 - 1]; dbg.out += w;
                if (*w == 'c') k_clr = k;
            }
        }
        step();
        if (m.errors > 200) break;
        if (kv.count("trig") && !trig_seen && dbg.n_dump) {  // the small ROM: what stopped the trace?
            trig_seen = true; auto *r = top->rootp;
            if (dbg.reason != kv["trig"][0]) dbg.err(std::string("the trace stopped for ") + dbg.reason);
            if (DBG(tr) != 2) dbg.err("the trace runs although it has stopped");
            if (kv["trig"] == "H" && (dbg.s["halt"] != "1" || !r->b64_top__DOT__halted)) dbg.err("the S line does not show the halt");
            if (kv["trig"] == "G" && dbg.s["own"] != "0") dbg.err("the S line does not show the bus away");
            if (kv["trig"] == "E" && (dbg.s["vec"] != "03" || DBG(cnt)[14] != 1)) dbg.err("the address error was not seen");
            if (kv["trig"] == "S" && (dbg.dump.empty() || dbg.dump.back().back() != '?' || dbg.dump.back().compare(19, 6, "F20044"))) dbg.err("the open cycle is not the last line");
            fprintf(stderr, "trace stopped for %c at clock %ld, %ld cycles compared\n", dbg.reason, dbg.k_stop, dbg.n_cmp);
            m.pull_at = T0 + k * P + 1000; m.pull_len = 100; m.pull_with_halt = true;      // Ctrl-Amiga-Amiga
        }
    }
    if (kv.count("trig") && !trig_seen) dbg.err("the trace did not stop");
    if (kv.count("trig") && DBG(tr) != 0) dbg.err("the trace does not run again after the reset");
    fputs(m.console.c_str(), stdout);
    int bad = 0;
    if (!m.finished) { fprintf(stderr, "FAIL: the test ROM did not finish in %ld clocks\n", k); bad = 1; }
    else if (m.exit_code != 0) { fprintf(stderr, "FAIL: the test ROM reports code %d\n", m.exit_code); bad = 1; }
    hold_clk -= k_cfg;
#ifdef TB_IDE
    // with the ROM in the flash the hold lasts until the loader is done (b64_reset.v); without it, as in every other build
    if (has_rom) { fprintf(stderr, "power-up hold of %ld clocks (the ROM was fetched from the flash)\n", hold_clk); if (hold_clk < 1048576) { fprintf(stderr, "FAIL: the hold ended before the ROM could be there\n"); bad = 1; } hold_clk = pwrup; }
    // (F1) the hold's counter waits at its half for the loader (b64_reset.v).  Without a ROM the loader's look at the
    // flash is over before that in a 12x build; with the flash's clock at half the speed (above 14x) it takes longer
    // than the quick builds' half hold, and the hold is longer by what the loader was late
    else if (ld_clk - k_cfg > pwrup / 2) { fprintf(stderr, "power-up hold of %ld clocks: %ld and the %ld clocks the flash loader took longer than half of it\n", hold_clk, pwrup, ld_clk - k_cfg - pwrup / 2); hold_clk -= ld_clk - k_cfg - pwrup / 2; }
#endif
    if (hold_clk < pwrup || hold_clk > pwrup + 4) { fprintf(stderr, "FAIL: power-up hold of %ld clocks (expected %ld)\n", hold_clk, pwrup); bad = 1; }
#ifdef TB_IDE
    {
        auto *r = top->rootp;
        long rom_bad = 0, card_bad = 0;
        if (has_rom && !reload) for (uint32_t i = 0; i < 32768; i += 2) {             // the ROM in the SDRAM: each byte in both halves of a word
            if (sd.word(0x900000 + 2 * i) != lide_rom[i] * 0x101u || sd.word(0x900000 + 2 * i + 2) != lide_rom[i + 1] * 0x101u) rom_bad++;
        }
        if (rom_bad) { fprintf(stderr, "FAIL: the ROM in the SDRAM differs from the flash's in %ld places\n", rom_bad); bad = 1; }
        if ((bool)r->b64_top__DOT__fl_ok != has_rom) { fprintf(stderr, "FAIL: the loader says %d, the flash has %s ROM\n", (int)r->b64_top__DOT__fl_ok, has_rom ? "the" : "no"); bad = 1; }
        if (num("cardcheck", 0) != 0) {                                               // what tb/ide/fw/idetest.c leaves on the card
            std::vector<uint8_t> want(card_mem.size());
            for (size_t i = 0; i < want.size(); i++) want[i] = card_byte((uint32_t)i);
            auto pat = [&](uint32_t lba, uint32_t n, uint32_t seed) { for (uint32_t i = 0; i < n * 512; i++) { seed = seed * 1103515245u + 12345u; want[lba * 512 + i] = (uint8_t)(seed >> 16); } };
            pat(1000, 7, 0x1001); pat(2000, 258, 0x2001); pat(61, 1, 0x3000);
            if (card_late == 8128) { pat(8126, 6, 0x4000); for (uint32_t i = 8128 * 512; i < 8129 * 512; i++) want[i] = card_byte(i); }   // (the failed sector is as it was)
            for (size_t i = 0; i < want.size(); i++) if (want[i] != card_mem[i]) card_bad++;
            if (card_bad) { fprintf(stderr, "FAIL: the card differs from what the program must have left in %ld bytes\n", card_bad); bad = 1; }
        }
        if (card.stream == 2 || (card.spi_m && card.stream == 1 && !top->rootp->b64_top__DOT__sdc_sess)) { card.errors++; fprintf(stderr, "CHECK [SD card]: a stream was left open at the end\n"); }      // (revision 12: a read stream stays open, for reading ahead)
        {   // the write error the debug channel shows (b64_sdspi.v) is a card's status read that showed one
            long got = (long)((r->b64_top__DOT__sdc_dbg >> 1) & 1), exp = card.n_13bad != 0;
            if (!num("fault2", 0) && !num("fault4", 0) && !card.flip_wr && got != exp) { fprintf(stderr, "FAIL: the debug channel says %ld for a write error, the card's status showed %ld\n", got, card.n_13bad); bad = 1; }
        }
        {   // (D2) the card's clock: what the search found, what was moved at the fast clock, the errors on the lines
            int d = (int)r->b64_top__DOT__sdc_dbg, fo = (d >> 11) & 1, pt = (d >> 3) & 31;
            fprintf(stderr, "IDE board: the card's clock: fast %s (point %d), the card %s to high speed, check sums %s, fall-back %s; %ld sectors read and %ld written at the fast clock; "
                    "%ld wrong bits on the lines, %ld check sums refused by the card; the shortest period %.2f ns\n", fo ? "in use" : "not in use", pt, (d >> 10) & 1 ? "switched" : "did not switch",
                    (d >> 8) & 1 ? "on" : "off", (d >> 9) & 1 ? "taken" : "not taken", card.n_rd_fast, card.n_wr_fast, card.n_flip, card.n_crcbad, card.per_min);
            if (kv.count("wantpt") && card.present && (fo ? pt : -1) != (int)num("wantpt", 0)) { fprintf(stderr, "FAIL: the fast clock's sampling point is %d, expected %d\n", fo ? pt : -1, (int)num("wantpt", 0)); bad = 1; }
            if (kv.count("wantfb") && ((d >> 9) & 1) != (int)num("wantfb", 0)) { fprintf(stderr, "FAIL: the fall-back to the slow clock: %d, expected %d\n", (d >> 9) & 1, (int)num("wantfb", 0)); bad = 1; }
            // (S4) wantmode=own4, own1 or spi: the mode the card runs in at the end
            if (kv.count("wantmode") && card.present) { const char *is = !((d >> 15) & 1) ? "spi" : (d >> 14) & 1 ? "own4" : "own1";
                fprintf(stderr, "IDE board: the card's mode: %s\n", is);
                if (kv["wantmode"] != is) { fprintf(stderr, "FAIL: the card runs in mode %s, expected %s\n", is, kv["wantmode"].c_str()); bad = 1; } }
            if (kv.count("wantfastrd") && (card.n_rd_fast != 0) != (num("wantfastrd", 0) != 0)) { fprintf(stderr, "FAIL: %ld sectors were read at the fast clock\n", card.n_rd_fast); bad = 1; }
            if (kv.count("wantfastwr") && (card.n_wr_fast != 0) != (num("wantfastwr", 0) != 0)) { fprintf(stderr, "FAIL: %ld sectors were written at the fast clock\n", card.n_wr_fast); bad = 1; }
            if (card.need13) { card.errors++; fprintf(stderr, "CHECK [SD card]: the status was never read after a write\n"); }
        }
        fprintf(stderr, "IDE board: the card's status was read %ld times after a write, %ld of them showed an error\n", card.n_13, card.n_13bad);
        if (ide_acc) {
            fprintf(stderr, "IDE board: reads of the status held %ld (%ld clocks in all, the longest hold %ld clocks); during held reads %ld bus cycles ended, %ld SDRAM refreshes ran, the bus stood granted to another master for %ld clocks\n",
                    ide_held, ide_held_clk, ide_hold_max, held_bus, held_ref, held_bg);
            if (ide_tbad) { fprintf(stderr, "FAIL: %ld accesses to the IDE board's registers were not answered in the clocks the specification gives them (5, 8, or up to %d for the status while busy)\n", ide_tbad, 5 + (int)IDE_HOLD); bad = 1; }
            if (ide_bsy5) { fprintf(stderr, "FAIL: %ld reads of the status that said BSY were not held for all of %d clocks\n", ide_bsy5, (int)IDE_HOLD); bad = 1; }
            if (num("heldchk", 0) && (held_bus < 24 || held_ref < 4)) { fprintf(stderr, "FAIL: during held reads of the status %ld bus cycles ended (24 queued Chip RAM writes expected) and %ld refreshes ran\n", held_bus, held_ref); bad = 1; }
            if (num("heldbg", 0) && held_bg < 1) { fprintf(stderr, "FAIL: the bus was never granted to the other master during a held read\n"); bad = 1; }
            fprintf(stderr, "IDE board: %ld accesses answered, the fastest %ld clocks after its start; %ld bytes and words written, %ld of them not in 5 clocks\n",
                    ide_acc, ide_fast, ide_w1, ide_w1bad);
            if (ide_fast < 5) { fprintf(stderr, "FAIL: an access to the IDE board is answered %ld clocks after its start; one step takes 5 (the board's inputs are behind registers)\n", ide_fast); bad = 1; }
            else if (ide_w1bad) { fprintf(stderr, "FAIL: %ld bytes or words written to the IDE board were not answered 5 clocks after their start\n", ide_w1bad); bad = 1; }
        }
        fprintf(stderr, "IDE board: the flash %ld commands, %ld bytes read, %ld rules broken; the SD card %s: %ld commands, %ld sectors read, %ld written, %ld rules broken; "
                "ROM %s, board %s at $%02X0000, card %s, last command $%02X\n",
                flash.n_cmd, flash.n_bytes, flash.errors, card.present ? "in" : "absent", card.n_cmd, card.n_rd, card.n_wr, card.errors,
                r->b64_top__DOT__fl_ok ? "there" : "absent", r->b64_top__DOT__ide_on ? "configured" : "not configured", (int)r->b64_top__DOT__ide_base,
                r->b64_top__DOT__sdc_present ? "found" : "not found", (int)(r->b64_top__DOT__ide_dbg & 0xFF));
        m.errors += flash.errors + card.errors;
    }
#endif
#ifdef TB_MMU
    if (mk_n[0] || mk_n[1] || mk_n[2] || mk_n[3] || num("mkchk", 1) == 2)
        fprintf(stderr, "marks: %ld clocks in which a fetch mark could be made for user from a supervisor translation, %ld for supervisor from a user "
                        "translation (of %ld clocks with a mark's leave); %ld of a read for another space (of %ld); %ld written after the marks were dropped\n",
                mk_n[0], mk_n[1], mk_n[5], mk_n[2], mk_n[4], mk_n[3]);
#endif
    if (sdclk_bad) { fprintf(stderr, "FAIL: the SDRAM clock is not the inverted system clock (%ld samples)\n", sdclk_bad); bad = 1; }
    // E never stops: one edge every 5 clocks of 7M on average
    if (std::labs(m.n_e - k / (5 * MUL)) > 2) { fprintf(stderr, "FAIL: E made %ld edges in %ld clocks\n", m.n_e, k); bad = 1; }
#ifdef TB_IDE
    // (in this build red is the disk light as well: the faults themselves are looked at, and the light by its rules)
    const bool red = top->rootp->b64_top__DOT__halted || top->rootp->b64_top__DOT__slipped;
    led_chk.summary(stderr);
    fprintf(stderr, "disk light: the disk asked the card %ld times for a sector to read, %ld times for one to write, %ld times for a stream's end; "
                    "first at clock %ld, last at clock %ld\n", led_rq[0], led_rq[1], led_rq[2], led_first, led_last);
    if (!led_chk.ok()) { fprintf(stderr, "FAIL: the disk light breaks its rules\n"); bad = 1; }
    grn_chk.summary(stderr);
    if (!grn_chk.ok()) { fprintf(stderr, "FAIL: the green light is not four flashes after the start and dark from then on\n"); bad = 1; }
    if (kv.count("wantgreen") && grn_chk.n_flash != atol(kv["wantgreen"].c_str())) { fprintf(stderr, "FAIL: the green light made %ld flashes, %s were wanted\n", grn_chk.n_flash, kv["wantgreen"].c_str()); bad = 1; }
#else
    const bool red = top->led_r;
#endif
    if (red && !(kv.count("trig") && kv["trig"] == "H" && !top->rootp->b64_top__DOT__halted)) { fprintf(stderr, "FAIL: the red LED is on (halted or grid slip)\n"); bad = 1; }
    sd_dq(T0 + k * P + 1e9); sd.finish(T0 + k * P);
    if (lnk) lnk->finish();
    if (gap) gap->finish();
    sd.summary(stderr);
    if (q_clk >= 0) fprintf(stderr, "eight Chip RAM writes from fast RAM: %ld clocks; with work in fast RAM behind them: %ld clocks\n", q_clk, q_clk2);
    if (bc_end > 0 && prof_on) prof.report(stderr, argv[1], bc_end - bc_start);
    if (bc_end > 0) fprintf(stderr, "bench c from fast RAM%s: instructions=%ld clocks=%ld cpi=%.3f\n", cold ? ", caches emptied at its start" : "", bc_insn, bc_end - bc_start, (double)(bc_end - bc_start) / bc_insn);
    if (bc_end > 0 && prof_on) fprintf(stderr, "  the load's result %02x%02x%02x%02x (the long word the ROM put at $100)\n", m.chip[0x100], m.chip[0x101], m.chip[0x102], m.chip[0x103]);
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
        if (prof_on) fprintf(stderr, "  estimates (no part of the design): of %ld reads from the SDRAM a table of 16, 32, 64, 128 recent lines would hold %ld, %ld, %ld, %ld; "
                                     "a store of the last 16 or 32 long words %ld or %ld\n", e_rd, e_rlh[0], e_rlh[1], e_rlh[2], e_rlh[3], e_l0h[0], e_l0h[1]);
    }
    fprintf(stderr, "caches, whole run: instruction %ld fast hits, %ld ordinary, %ld fills, %ld single reads, %ld lines dropped by writes, %ld fills thrown away; "
                    "data %ld fast read hits, %ld ordinary, %ld fills, %ld writes into lines\n",
            m.cev[0], m.cev[1], m.cev[2], m.cev[3], m.cev[4], m.cev[5], m.cev[6], m.cev[7], m.cev[8], m.cev[9]);
    m.errors += sd.errors;
    // (session Q1) the interrupts of the run against the rule of irq_check.h
    fprintf(stderr, "interrupts: %ld taken, %ld accesses that can take a request away; decided at the end of the instruction whose such access then followed: %ld, in such an access's first clocks: %ld (clock 0: %ld, 1: %ld, 2: %ld), later inside one: %ld; "
                    "acknowledges that found the lines changed by that access: %ld\n",
            chk.n_take, chk.n_acc, chk.n_pre, chk.n_win[0] + chk.n_win[1] + chk.n_win[2], chk.n_win[0], chk.n_win[1], chk.n_win[2], chk.n_bad, m.n_iack_late);
    if (irqoff) {
        static const char *const vn[] = {"0 exec's Disable (MOVE.W #,abs.L then ADDQ.B to memory)", "1 MOVE.W Dn,(An) then register instructions", "2 MOVE.W #,d16(An) then a read of INTREQR",
                                         "3 MOVEM.W to INTENA, INTREQ, ADKCON", "4 a divide before the write, a multiply behind it", "5 CIA-A's mask register (MOVE.B #,abs.L)",
                                         "6 CIA-B's mask register", "7 two Chip RAM writes (the queue) before MOVE.W Dn,(An)"};
        long tot = 0, totB = 0, odd = 0, bend = 0;
        for (int v = 0; v < 16; v++) {
            VStat &q = vs[v]; if (!q.n) continue;
            tot += q.n; totB += q.nB; odd += q.nOdd; bend += q.nBend;
            fprintf(stderr, "irqoff %s: %ld trials\n", v < 8 ? vn[v] : "?", q.n);
            fprintf(stderr, "  A taken before the write's instruction: %ld (request at the pins up to %+ld clocks from the core's request for the write, shown to the core up to %+ld; decided %+ld to %+ld)\n",
                    q.nA, q.nA ? q.pAmax : 0, q.nA ? q.cAmax : 0, q.nA ? q.tAmin : 0, q.nA ? q.tAmax : 0);
            fprintf(stderr, "  B taken behind the write, before the enabling write: %ld (levels 1-6: %ld %ld %ld %ld %ld %ld)\n", q.nB, q.nBl[1], q.nBl[2], q.nBl[3], q.nBl[4], q.nBl[5], q.nBl[6]);
            if (q.nB) {
                fprintf(stderr, "    request at the pins %+ld to %+ld, shown to the core %+ld to %+ld clocks from the core's request for the write\n", q.pBmin, q.pBmax, q.cBmin, q.cBmax);
                fprintf(stderr, "    decided before the core asked for the write (at its instruction's end): %ld (the earliest %+ld), in clock 0: %ld, 1: %ld, 2: %ld, later: %ld; decided after the write's acknowledge: %ld, after its bus cycle's end: %ld\n", q.nPre, q.preMin, q.dT[0], q.dT[1], q.dT[2], q.dT[3], q.nBack, q.nBend);
                fprintf(stderr, "    acknowledged %ld to %ld clocks after the write's bus cycle ended; the lines had changed at %ld of them\n", q.iBmin, q.iBmax, q.late);
                fprintf(stderr, "    the return address, in words from the write's instruction:");
                for (auto &e : q.pc) fprintf(stderr, " %d: %ld", e.first, e.second);
                fprintf(stderr, "\n");
            }
            fprintf(stderr, "  C taken after the enabling write: %ld (request at the pins from %+ld, shown to the core from %+ld)\n", q.nC, q.nC ? q.pCmin : 0, q.nC ? q.cCmin : 0);
            fprintf(stderr, "  odd: %ld.  The write's request at these places in 7M's twelve clocks, with the request's place at the pins from-to:", q.nOdd);
            for (auto &e : q.cov) fprintf(stderr, " %d:%+ld..%+ld", e.first, e.second.first, e.second.second);
            long cmin = q.covn[0]; for (long c : q.covn) cmin = std::min(cmin, c);
            fprintf(stderr, "\n       trials at each of the twelve clocks:");
            for (long c : q.covn) fprintf(stderr, " %ld", c);
            fprintf(stderr, "; the fewest are %.1f %% of %ld (an even share is 8.3 %%)\n", q.covAll ? 100.0 * cmin / q.covAll : 0.0, q.covAll);
        }
        fprintf(stderr, "irqoff: %ld trials, %ld interrupts taken behind the disabling write (%ld of them decided after that write's bus cycle had ended), %ld odd trials\n", tot, totB, bend, odd);
        if (odd || bend) { fprintf(stderr, "FAIL: the directed test has odd trials or a decision after the write's bus cycle\n"); bad = 1; }
        // every clock of 7M must be met, and by a share of the trials, not by a stray one (the first trial of a stretch can
        // fall a clock or two beside the others): at least a third of an even share
        if (!m.sel) for (int v = 0; v < 16; v++) if (vs[v].n) for (int c = 0; c < 12; c++) if (vs[v].covn[c] * 36 < vs[v].covAll) {
            fprintf(stderr, "FAIL: variant %d had its write at clock %d of 7M's twelve in only %ld of %ld trials (wanted: a third of an even share, %ld)\n", v, c, vs[v].covn[c], vs[v].covAll, (vs[v].covAll + 35) / 36); bad = 1; }
        if (!m.sel) for (int v = 0; v < 16; v++) if (vs[v].n && vs[v].cov.size() != 12) { fprintf(stderr, "FAIL: variant %d did not have its write at every one of 7M's twelve clocks (%zu)\n", v, vs[v].cov.size()); bad = 1; }
    }
    fprintf(stderr, "phase %d, waits %d+0..%d, DTACK %.0f ns, data %.0f ns: %ld clocks; ", m.phase, m.wait_base, m.wait_rand, m.t_dtack, m.t_data, k);
    m.summary(stderr);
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
    if (dbg_on) {
        // The debug channel.  The counts in the adapter against the model's, at one moment; then the text:
        // a status line and the whole trace are asked for, and every line must be what section 15.1 says
        // and what the model saw.
        uint32_t cn[16]; for (int i = 0; i < 16; i++) cn[i] = DBG(cnt)[i];
        const long kn[6] = {m.kn[0], m.kn[1], m.kn[2], m.kn[3], m.kn[4], m.kn[5]};
        static const char *const nm[6] = {"rd", "wr", "cia", "iack", "berr", "cut"};
        long slack = 1 + std::max((long)cn[5], kn[5]);
        if (k_clr < 0) for (int i = 0; i < 5; i++) if (std::labs((long)cn[i] - kn[i]) > slack)
            dbg.err(std::string("the count ") + nm[i] + " is " + std::to_string(cn[i]) + ", the model has " + std::to_string(kn[i]));
        if (k_clr < 0 && std::labs((long)cn[6] - m.kn_pf) > slack) dbg.err("the count pf is " + std::to_string(cn[6]) + ", the model has " + std::to_string(m.kn_pf));
        if (k_clr < 0 && !reload && std::labs((long)cn[10] - m.n_grant - m.n_noack - m.n_rcut) > 1) dbg.err("the count bg is " + std::to_string(cn[10]) + ", the model has " + std::to_string(m.n_grant + m.n_noack + m.n_rcut));
        if (k_clr < 0 && cn[11] != 0) dbg.err("the grid lost its lock");
        // refreshes: one for every 640 clocks or so (the model checks the real rate)
        long was = dbg.n_dump, kk = k;
        auto wait = [&](auto done, long n) { for (long e = k + n; k < e && !done(); k++) step(); return done(); };
        if (!wait([&] { return !dbg.in_dump && dbg.sent(); }, 600000)) dbg.err("the trace does not end");
        was = dbg.n_dump;
        const bool ran = DBG(tr) == 0;
        dbg.out += "D";
        if (!wait([&] { return dbg.n_dump > was; }, 2500000)) dbg.err("no answer to the command D");
        if (dbg.dump.size() != 512) dbg.err("D sent " + std::to_string(dbg.dump.size()) + " lines of the trace");
        if (ran && dbg.reason != 'C') dbg.err(std::string("the reason after D is ") + dbg.reason);
        was = dbg.n_status; dbg.out += "r";
        wait([&] { return dbg.sent(); }, 10000);
        wait([&] { return false; }, 100);
        auto before = m.log_n; dbg.out += "s";
        if (!wait([&] { return dbg.n_status > was && dbg.line.empty(); }, 400000)) dbg.err("no answer to the command s");
        wait([&] { return false; }, 25000);
        auto want = [&](const char *f, const std::string &v) { if (dbg.s[f] != v) dbg.err(std::string(f) + "=" + dbg.s[f] + " in the status line, expected " + v); };
        auto hx = [&](long v, int n) { char b[16]; snprintf(b, sizeof b, "%0*lX", n, v); return std::string(b); };
        want("id", kv.count("id") ? kv["id"] : MUL == 12 ? "13C4" : MUL == 14 ? "83E5" : MUL == 16 ? "34E6" : MUL == 20 ? "55E7" : "56E8");
#ifdef TB_IDE
#define B_REV "C"
#else
#define B_REV "1"
#endif
        // (the second digit: 1 with the FPU, and 2 more for the 68030 with its MMU)
#ifdef TB_MMU
#ifdef TB_FPU
#define B_CPU "3"
#else
#define B_CPU "2"
#endif
#else
#ifdef TB_FPU
#define B_CPU "1"
#else
#define B_CPU "0"
#endif
#endif
        want("b", kv.count("b") ? kv["b"] : std::string(B_REV) + B_CPU);
#ifdef TB_IDE
        {   // the IDE board's items at the end of the S line
            auto *q = top->rootp;
            int fl = (q->b64_top__DOT__fl_ok << 3) | (q->b64_top__DOT__ide_on << 2) | (q->b64_top__DOT__sdc_present << 1) | q->b64_top__DOT__sdc_starting;
            want("ide", hx(fl, 1) + ":" + hx(q->b64_top__DOT__ide_base, 2));
            want("cmd", hx(q->b64_top__DOT__ide_dbg & 0xFF, 2));
            want("sp", hx(((q->b64_top__DOT__sdc_dbg >> 8) & 14) | ((q->b64_top__DOT__sdc_dbg >> 15) & 1), 1));
            // the fast clock's sampling point; $40 over it: a write failed (the card's status said so), nothing else did
            if (card.present && !num("fault2", 0) && !num("fault4", 0) && !card.flip_wr && !card.flip_rd) want("sdc", hx((card.n_13bad ? 0x40 : 0) | ((q->b64_top__DOT__sdc_dbg >> 3) & 15) | (((q->b64_top__DOT__sdc_dbg >> 14) & 1) << 4), 2));
        }
#endif
        want("lock", "1"); want("slip", "0"); want("run", "1"); want("halt", "0"); want("rst", "1"); want("hlt", "1"); want("cfg", "0");
        want("sd", "1"); want("late", "0"); want("tr", "R");
        if (!kv.count("trig") || kv["trig"] != "H") want("flt", hx(m.last_berr, 6));
        want("col", hx(m.last_col, 4)); want("pra", hx(m.last_pra, 2));
        auto *r = top->rootp;
        want("z2", hx(r->b64_top__DOT__z2_on, 1) + ":" + hx(r->b64_top__DOT__z2_base, 1) + ":" + hx(r->b64_top__DOT__z2_mbs, 1));
        want("io", hx(r->b64_top__DOT__io_on, 1) + ":" + hx(r->b64_top__DOT__io_base, 2));
        if (before == m.log_n && !m.log.empty()) want("last", hx(m.log.back().a, 6));
        if (k_clr < 0) for (int i = 0; i < 6; i++) if (dbg.cnt(nm[i]) < (long)cn[i] || dbg.cnt(nm[i]) > (long)DBG(cnt)[i])
            dbg.err(std::string("the C line's ") + nm[i] + " is not the count");
        if (k_clr >= 0 && !(dbg.cnt("rd") < kn[0])) dbg.err("the counts were not cleared");
        if (num("dbgtext", 0)) fputs(dbg.text.c_str(), stderr);
        fprintf(stderr, "debug channel: %ld characters, %ld lines, %ld status, %ld traces with %ld cycles compared (", dbg.n_chars, dbg.n_lines, dbg.n_status, dbg.n_dump, dbg.n_cmp);
        for (auto &q : dbg.kinds) fprintf(stderr, " %c %ld", q.first, q.second);
        fprintf(stderr, " ), counts rd %u wr %u cia %u iack %u berr %u cut %u pf %u rst %u ri %u qf %u bg %u lost %u ref %u sdr %u aerr %u cfg %u; %ld clocks after the run; errors %d\n",
                cn[0], cn[1], cn[2], cn[3], cn[4], cn[5], cn[6], cn[7], cn[8], cn[9], cn[10], cn[11], cn[12], cn[13], cn[14], cn[15], k - kk, dbg.errors);
        if (dbg.errors) { bad = 1; fprintf(stderr, "FAIL: the debug channel\n"); }
        if (kv.count("expect") && kv["expect"] == "dbg") {       // a test of this check: only the debug channel's lines are wrong
            if (dbg.errors && !m.errors) { fprintf(stderr, "ok: the debug channel's check objects, as this run expects\n"); return 0; }
            fprintf(stderr, "FAIL: the debug channel's check did not object alone in a run where it must\n"); return 1;
        }
    }
    delete top;
    return (bad || m.errors) ? 1 : 0;
}
