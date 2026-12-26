// tb_boot.cpp -- a real Kickstart (or another ROM) on the COMPLETE design: rtl/adapter/b64_top.v with its pins,
// the SDRAM model and the Amiga side of the adapter's bench with the devices of an A500 (boot_model.h).
// Written from scratch for this project (clean-room rule in CLAUDE.md).  Row A7, branch a7-kick.
//
//   tb_boot ROM [key=value ...]
//
// The ROM is read by its path and never copied; it is run as a black box and nothing of it is disassembled.  What
// is reported is what the system wrote into its own, publicly documented structures (exec/execbase.h, exec/memory.h,
// exec/tasks.h, exec/nodes.h): ExecBase, the memory list, libraries, devices, resources, tasks, LastAlert; and what
// the processor did: every exception that is not an interrupt, with the instructions and the bus cycles before it.
//
// The timing model, the pins and the SDRAM are tb/adapter/tb_adapter.cpp's (12x only).  Settings of that bench
// with the same meaning: phase waits wbase dtack data buf7 skew seed tco ipl iplskew iplfix brrand sdd tac pwrup v
// from to.  Settings of this bench:
//     max=N         system clocks to run                                   (default 300,000,000: 3.5 s)
//     chip=KB       Chip RAM                                               (default 512)
//     mirror=0      nothing above the Chip RAM (default: it repeats up to $1FFFFF)
//     chipzero=1    Chip RAM holds zeros at power-up (default: random)
//     sdzero=1      the SDRAM holds zeros at power-up (default: random);  sdones=1: ones
//     unmapped=1    unmapped addresses read random data (default: ones)
//     xboard=1      a board of the model's own behind the adapter in the autoconfig chain
//     front=1       ... and one in front of it (cfgin_n is high until it is configured)
//     rst=N[,L]     the Amiga pulls RESET at clock N for L clocks of 7M (default 2000); several: rst2= rst3=
//     exmax=N       print at most N exceptions in full (default 12);  ints=1: interrupts are printed too
//     stopex=N      stop the run 2,000,000 clocks after the Nth exception that is neither an interrupt nor one a good
//                   boot takes (privilege violation, line F)
//     fork=N        at clock forkat= (default 385,000,000: just before the first read of a disk) the run splits into N
//                   runs, one after the other, each with the disk at another place of its turn; output in OUT_i.txt (out=OUT)
//     iackat=CLK    a fault: the first interrupt acknowledge after this clock reads the word iackval=HEX (default 0)
//                   and not the ROM's; with fork=, run i has it at CLK + i * iackstep (default 13,000,077)
//     pctrace=LO-HI while the instruction in progress began in this range (hex), print every cycle on the Amiga bus to
//                   the 8520s ($BFxxxx; pctall=1: every cycle), with the clock and the clocks since the one before
//     todrate=N     CIA A's time-of-day counter gets N thousandths of a tick per frame (1000: the 50 Hz of a PAL power
//                   supply); toddrop=N: each tick is lost with a chance of N in 1000; todstrict=1: the counter stops
//                   between a write of its high or middle byte and the write of its low byte
//     pchit=HEX     say when an instruction begins at this address (the first 20 times)
//     dropat=CLK ciadrop=REG.N[,REG.N...]  a fault: after clock CLK, CIA A does not take the Nth write to register REG
//                   (hex); with fork=, run i takes the ith pair
//     stopae=1      stop 3,000,000 clocks after a bus error or address error exception, and at a RESET instruction
//     shadow=1      keep what the core writes to the SDRAM and compare every fetch and data read of it (a fetch that
//                   differs more than 40 clocks after the last write to its long word is stale; with stopae=1 it stops)
//     trace=A-B     print every instruction's address from clock A to clock B
//     watch=ADDR    print every access of the core's data port to this long word
//     prog=N        a progress line every 2^N clocks (default 25)
//     dump=FILE     at the end: Chip RAM and the fast RAM regions as files FILE.chip, FILE.z2, FILE.hi (in build/)
//     quiet=1       no list of the structures at the end
//     gary=G gjit=J gmiss=N slot=H   the Amiga answers in step with 7M, and chip bus read data is there only in the
//                   processor's slot (boot_model.h): DTACK G (to G+J) ns after the rising edge that begins S4
//     diag=1        the ROM is not a Kickstart (DiagROM): the serial port's text is the result
//     df0=FILE      a disk image (901,120 bytes) in drive 0, write protected (boot_model.h);  fdbit=N: system clocks a
//                   bit cell (default 170: 2 us);  fdpos=N: where the disk stands at the start, in bit cells
//     irqrand=N     in one colour clock in N a request is raised at random (boot_model.h; for rom/irqs.s)
//     node=HEX      at the end: the name of the exec node at this address
//     iack=0        interrupt acknowledges are answered with VPA, as in the adapter's bench (default 1: as an A500
//                   does, with DTACK and the vector number from the ROM's last words; boot_model.h)
#include "Vb64_top.h"
#include "Vb64_top___024root.h"
#include "verilated.h"
#include "boot_model.h"
#include "sdram_model.h"
#include <deque>
#include <map>
#include <vector>
#include <unordered_map>
#include <unistd.h>
#include <sys/wait.h>
#include <string>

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
    if (!p.ctl_en) p.as_n = p.uds_n = p.lds_n = p.rw = true;
    if (!p.vma_en) p.vma_n = true;
    p.e = t->cpu_e; p.bg_n = t->cpu_bg_n; p.cfgout_n = t->cfgout_n;
    p.reset_low = t->cpu_reset_n__en && !t->cpu_reset_n__out;
    p.halt_low = t->cpu_halt_n__en && !t->cpu_halt_n__out;
    p.sw_d_hi = !t->cbt_oe_d8_15_n; p.sw_d_lo = !t->cbt_oe_d0_7_n; p.sw_ctl = !t->cbt_oe_ctl_hi_n;
    p.sw_a_hi = !t->cbt_oe_a8_17_n; p.sw_a_lo = !t->cbt_oe_a1_7_n;
    return p;
}

static BootAmiga m;
static SdramModel sd;
static Vb64_top *top;
#define R(x) (top->rootp->b64_top__DOT__##x)
#ifdef OLD_Z2
// (session A7-guru: the design of commit 2247d61, the tester's files, has the fast RAM board as on/base/megabytes)
static uint32_t z2_map_old() { uint32_t mp = 0; if (R(z2_on)) for (int i = 0; i < (int)R(z2_mbs); i++) mp |= 1u << ((R(z2_base) + i) & 15); return mp; }
#define Z2MAP z2_map_old()
#else
#define Z2MAP R(z2_map)
#endif

// the machine's memory as the core sees it, for the reports (not through the design: straight from the models)
static bool mapped(uint32_t a) {
    if ((a >> 24) == 0x08) return true;
    if (a >> 24) return false;
    if (a < 0x200000) return true;
    if (Z2MAP >> ((a >> 20) & 15) & 1) return true;
    return a >= 0xF80000;
}
static uint8_t mem8(uint32_t a) {
    if ((a >> 24) == 0x08) { uint16_t w = sd.word(0x1000000u + (a & 0xFFFFFFu)); return (a & 1) ? w : w >> 8; }
    if (a >> 24) return 0;
    if (a < 0x200000) return m.chip[a & m.chip_mask()];
    if (Z2MAP >> ((a >> 20) & 15) & 1) {
        uint32_t o = ((((a >> 20) - R(z2_base)) & 7) << 20) | (a & 0xFFFFF);
        uint16_t w = sd.word(o); return (a & 1) ? w : w >> 8;
    }
    if (a >= 0xF80000) return m.rom[a & 0x7FFFF];
    return 0;
}
static uint32_t mem(uint32_t a, int n) { uint32_t v = 0; for (int i = 0; i < n; i++) v = v << 8 | mem8(a + i); return v; }
static std::string str(uint32_t a) {
    std::string s;
    if (!a || !mapped(a)) return "?";
    for (int i = 0; i < 40; i++) { uint8_t c = mem8(a + i); if (c < 32 || c > 126) break; s += c; }
    return s;
}
static uint32_t execbase() {
    uint32_t e = mem(4, 4);
    if (m.overlay()) return 0;
    if (e & 1 || e < 0x400 || !mapped(e)) return 0;
    return (mem(e + 0x26, 4) == ~e) ? e : 0;                 // (ChkBase is the complement of the base's own address)
}
static void list(const char *what, uint32_t l, bool addr = false) {
    printf("  %s:", what);
    uint32_t n = mem(l, 4); int k = 0;
    for (; n && !(n & 1) && mapped(n) && mem(n, 4) && k < 64; n = mem(n, 4), k++) {
        if (addr) printf(" %s($%08X)", str(mem(n + 10, 4)).c_str(), n); else printf(" %s", str(mem(n + 10, 4)).c_str());
    }
    printf("%s\n", k ? "" : " (none)");
}
static uint32_t node_at = 0;
static void structures() {
    uint32_t e = execbase();
    printf("the long word at 4 is $%08X; at $100: $%08X $%08X; overlay %s\n", mem(4, 4), mem(0x100, 4), mem(0x104, 4), m.overlay() ? "on" : "off");
    if (!e) { printf("no ExecBase\n"); return; }
    uint16_t at = mem(e + 0x128, 2);
    printf("ExecBase $%08X: %s %u.%u, SoftVer %u\n", e, str(mem(e + 10, 4)).c_str(), mem(e + 0x14, 2), mem(e + 0x16, 2), mem(e + 0x22, 2));
    printf("AttnFlags $%04X:%s%s%s%s%s%s%s\n", at, at & 1 ? " 68010" : "", at & 2 ? " 68020" : "", at & 4 ? " 68030" : "", at & 8 ? " 68040" : "",
           at & 16 ? " 68881" : "", at & 32 ? " 68882" : "", at & 0xFFC0 ? " (other bits)" : "");
    printf("VBlankFrequency %u, PowerSupplyFrequency %u, MaxLocMem $%08X, MaxExtMem $%08X\n", mem(e + 0x212, 1), mem(e + 0x213, 1), mem(e + 0x3E, 4), mem(e + 0x4E, 4));
    printf("LastAlert: $%08X $%08X $%08X $%08X\n", mem(e + 0x202, 4), mem(e + 0x206, 4), mem(e + 0x20A, 4), mem(e + 0x20E, 4));
    printf("  memory:\n");
    { uint32_t n = mem(e + 0x142, 4); int k = 0;
      for (; n && !(n & 1) && mapped(n) && mem(n, 4) && k < 16; n = mem(n, 4), k++)
          printf("    $%08X \"%s\" pri %d attributes $%04X  $%08X-$%08X  free %u\n", n, str(mem(n + 10, 4)).c_str(), (int8_t)mem8(n + 9), mem(n + 14, 2),
                 mem(n + 20, 4), mem(n + 24, 4), mem(n + 28, 4)); }
    list("libraries", e + 0x17A); list("devices", e + 0x15E); list("resources", e + 0x150); list("ports", e + 0x188);
    uint32_t t = mem(e + 0x114, 4);
    printf("  the running task: %s($%08X)\n", t && mapped(t) ? str(mem(t + 10, 4)).c_str() : "(none)", t);
    if (node_at && mapped(node_at))
        printf("  the node at $%08X: type %u, name \"%s\"; as a task: state %u, SPReg $%08X, SPLower $%08X, SPUpper $%08X, TrapCode $%08X\n", node_at, mem8(node_at + 8),
               str(mem(node_at + 10, 4)).c_str(), mem8(node_at + 15), mem(node_at + 54, 4), mem(node_at + 58, 4), mem(node_at + 62, 4), mem(node_at + 50, 4));
    list("tasks ready", e + 0x196, true); list("tasks waiting", e + 0x1A4, true);
}

int main(int argc, char **argv) {
    Verilated::commandArgs(argc, argv);
    if (argc < 2) { fprintf(stderr, "usage: tb_boot ROM [key=value ...]\n"); return 2; }
    std::map<std::string, std::string> kv;
    for (int i = 2; i < argc; i++) { std::string s = argv[i]; size_t e = s.find('='); if (e != std::string::npos) kv[s.substr(0, e)] = s.substr(e + 1); }
    auto num = [&](const char *k, double d) { return kv.count(k) ? strtod(kv[k].c_str(), 0) : d; };
    m.phase = (int)num("phase", 0); m.wait_rand = (int)num("waits", 0); m.wait_base = (int)num("wbase", 0);
    m.t_dtack = num("dtack", 294); m.t_data = num("data", 400); m.buf7 = num("buf7", 6); m.skew7 = num("skew", 0);
    m.verbose = num("v", 0) != 0; m.dump_from = num("from", -1); m.dump_to = num("to", -1);
    TCO = num("tco", 8.0);
    m.t_ipl = num("ipl", 100); m.ipl_skew = (int)num("iplskew", 0); m.ipl_fix = num("iplfix", 0) != 0;
    m.br_rand = (int)num("brrand", 0);
    m.chip_size = (uint32_t)num("chip", 512) * 1024;
    m.mirror = num("mirror", 1) != 0; m.xboard = num("xboard", 0) != 0; m.front = num("front", 0) != 0; m.unmapped_rnd = num("unmapped", 0) != 0;
    m.gary = num("gary", -1); m.gjit = num("gjit", 0); m.gmiss = (int)num("gmiss", 0); m.slot = num("slot", 60);
    static long n_len[8] = {0}, n_lost = 0;                    // cycles answered with DTACK by their length in clocks of 7M (4, 5, 6, more)
    m.on_cycle = [&](const AmigaModel::Cyc &q) {
        if (q.how != 'D') return;
        n_len[q.n <= 4 ? 0 : q.n == 5 ? 1 : q.n == 6 ? 2 : 3]++;
        if (!q.we && m.slot_missed(m.now_t() - TCO + INS)) n_lost++;
    };
    m.init((uint32_t)num("seed", 1));
    if (num("chipzero", 0)) std::fill(m.chip.begin(), m.chip.end(), 0);
    sd.init((uint32_t)num("seed", 1)); sd.tAC = num("tac", 5.4);
    if (num("sdzero", 0)) std::fill(sd.mem.begin(), sd.mem.end(), 0);
    if (num("sdones", 0)) std::fill(sd.mem.begin(), sd.mem.end(), 0xFFFF);
    const double sdd = num("sdd", 0);
    const long max_clk = (long)num("max", 300e6);
    const int exmax = (int)num("exmax", 12), stopex = (int)num("stopex", 0), stopae = (int)num("stopae", 0), prog = (int)num("prog", 25);
    const bool ints = num("ints", 0) != 0, diag = num("diag", 0) != 0;
    long tr_a = -1, tr_b = -1;
    if (kv.count("trace")) { tr_a = strtol(kv["trace"].c_str(), 0, 0); size_t d = kv["trace"].find('-'); tr_b = d == std::string::npos ? tr_a + 100000 : strtol(kv["trace"].c_str() + d + 1, 0, 0); }
    const bool watch_on = kv.count("watch") != 0; const uint32_t watch = watch_on ? (uint32_t)strtoul(kv["watch"].c_str(), 0, 16) & ~3u : 0;
    struct Rst { long at; int len; }; std::vector<Rst> rsts;
    for (const char *k : {"rst", "rst2", "rst3", "rst4"}) if (kv.count(k)) {
        Rst r; r.at = strtol(kv[k].c_str(), 0, 0); size_t c = kv[k].find(','); r.len = c == std::string::npos ? 2000 : atoi(kv[k].c_str() + c + 1); rsts.push_back(r);
    }
    if (!m.load_rom(argv[1])) { perror(argv[1]); return 2; }
    if (kv.count("df0") && !m.load_adf(kv["df0"].c_str())) { fprintf(stderr, "%s: not a disk image of 901,120 bytes\n", kv["df0"].c_str()); return 2; }
    if (kv.count("node")) node_at = (uint32_t)strtoul(kv["node"].c_str(), 0, 16);
    m.tod_rate = (int)num("todrate", 1000); m.tod_drop = (int)num("toddrop", 0); m.tod_strict = num("todstrict", 0) != 0;
    m.iack_rom = num("iack", 1) != 0; m.irq_rand = (int)num("irqrand", 0);
    m.fd_bit = (int)num("fdbit", 170); m.fd_pos = (long)num("fdpos", 0) % BootAmiga::TRK_BITS;
    const double P = m.period7 / 12;
    std::deque<std::pair<double, SdPins>> sd_edges;
    auto sd_dq = [&](double t) {
        while (!sd_edges.empty() && sd_edges.front().first <= t) { sd.edge(sd_edges.front().first, sd_edges.front().second); sd_edges.pop_front(); }
        return sd.dq(t);
    };

    top = new Vb64_top;
    top->clk_12x = 0; top->clk_7m = 0; top->cfgin_n = m.cfgin_n(); top->uart_rx = 1; top->cpu_br_n = 1; top->cpu_bgack_n = 1;
    top->cpu_ipl_n = 7; top->cpu_dtack_n = 1; top->cpu_vpa_n = 1; top->cpu_berr_n = 1; top->cpu_reset_n = 0; top->cpu_halt_n = 0;
    top->eval();
    if (num("refph", 0)) R(u_sdram__DOT__ref_cnt) = (uint32_t)num("refph", 0);
    m.power_up(read_pins(top));

    // ---- what the processor does
    struct Insn { long k; uint32_t pc; };
    static Insn ring[64]; int ring_n = 0;
    struct ShE { uint8_t b[4] = {0, 0, 0, 0}; uint8_t known = 0; long k = 0; };
    std::unordered_map<uint32_t, ShE> sh; bool sh_ireq = false; uint32_t sh_ia = 0; long sh_stale = 0, sh_young = 0, sh_dbad = 0;
    const bool shadow = num("shadow", 0) != 0;
    long n_insn = 0, n_exc[256] = {0}, n_ex_other = 0, n_ex_bad = 0, stop_at = -1, halt_n = 0, n_iack = 0;
    bool vec_pend = false; int vec_no = 0; uint32_t vec_val = 0; long vec_k = 0;
    uint32_t last_pc = 0; int boots_seen = 0; long k = 0, sdclk_bad = 0, n_resetinsn = 0; bool ro_was = false;
    long base_k = -1, fast_k = -1; uint32_t base_was = 0;
    std::string serial_line;

    auto cycles = [&](int n) {
        int from = (int)m.log.size() > n ? (int)m.log.size() - n : 0;
        for (int i = from; i < (int)m.log.size(); i++) {
            auto &q = m.log[i];
            fprintf(stdout, "      bus %s $%06X %s%s data $%04X fc %d %c, %d clocks of 7M, gap %d\n", q.we ? "write" : "read ", q.a, q.uds ? "U" : "-", q.lds ? "L" : "-", q.d, q.fc, q.how, q.n, q.g);
        }
    };
    auto insns = [&](int n) {
        printf("      the last instructions (clock, address):");
        for (int i = n; i >= 1; i--) if (ring_n - i >= 0) { Insn &q = ring[(ring_n - i) & 63]; printf(" %ld:$%08X", q.k, q.pc); }
        printf("\n");
    };

    long iack_at = (long)num("iackat", -1); const long iack_step = (long)num("iackstep", 13000077); const int iack_val = kv.count("iackval") ? (int)strtol(kv["iackval"].c_str(), 0, 16) : 0;
    uint32_t pct_lo = 0, pct_hi = 0; bool pct_in = false, pct_all = num("pctall", 0) != 0; long pct_k = 0; auto pct_seen = m.log_n;
    if (kv.count("pctrace")) { pct_lo = strtoul(kv["pctrace"].c_str(), 0, 16); size_t d = kv["pctrace"].find('-'); pct_hi = d == std::string::npos ? pct_lo + 0x200 : strtoul(kv["pctrace"].c_str() + d + 1, 0, 16); }
    const uint32_t pchit = kv.count("pchit") ? strtoul(kv["pchit"].c_str(), 0, 16) : 0; long n_pchit = 0;
    long drop_at = (long)num("dropat", -1);
    std::vector<std::pair<int,int>> drops;       // ciadrop=REG.N,REG.N,...: with fork=, run i takes the ith pair
    if (kv.count("ciadrop")) { const char *q = kv["ciadrop"].c_str(); while (*q) { char *e; int r = (int)strtol(q, &e, 16); int n = 1; if (*e == '.') n = (int)strtol(e + 1, &e, 10); drops.push_back({r, n}); q = *e ? e + 1 : e; } }
    if (!drops.empty()) { m.drop_reg = drops[0].first; m.drop_n = drops[0].second; }
    const int fork_n = (int)num("fork", 0); const long fork_at = (long)num("forkat", 385e6);
    for (; k < max_clk; k++) {
        // fork=N forkat=CLK: at clock CLK the run splits into N runs, one after the other, each with the disk at a
        // different place of its turn (the image of this process is copied; output goes to OUT_i.txt, OUT = out=)
        if (k == drop_at) { m.drop_armed = true; printf("[clock %ld, %.4f s] fault armed: CIA A loses write %d to register $%X\n", k, k / 85.13e6, m.drop_n, m.drop_reg); }
        if (k == iack_at) { m.iack_force = iack_val; printf("[clock %ld, %.4f s] fault: the next interrupt acknowledge reads $%04X\n", k, k / 85.13e6, iack_val); }
        if (fork_n && k == fork_at) {
            fflush(stdout); fflush(stderr); int i = 0; bool child = false;
            for (; i < fork_n; i++) {
                pid_t pid = fork();
                if (pid == 0) { child = true; break; }
                int st; waitpid(pid, &st, 0);
            }
            if (!child) return 0;
            std::string o = kv.count("out") ? kv["out"] : std::string("fork");
            if (!freopen((o + "_" + std::to_string(i) + ".txt").c_str(), "w", stdout)) return 1;
            m.fd_pos = (m.fd_pos + (long)i * (BootAmiga::TRK_BITS / fork_n) + 1237L * i) % BootAmiga::TRK_BITS;
            printf("[clock %ld] fork %d of %d: the disk now stands at bit cell %ld\n", k, i, fork_n, m.fd_pos);
            if (kv.count("dump")) kv["dump"] += "_" + std::to_string(i);
            if (iack_at >= 0) iack_at += (long)i * iack_step;
            if (!drops.empty()) { auto d = drops[i % drops.size()]; m.drop_reg = d.first; m.drop_n = d.second; printf("[clock %ld] this run's lost write: number %d to CIA A's register $%X\n", k, d.second, d.first); }
            if (kv.count("todlist")) {      // todlist=A,B,...: run i has todrate= the ith number
                std::string l = kv["todlist"]; int j = 0; size_t q = 0;
                while (j < i && (q = l.find(',', q)) != std::string::npos) { q++; j++; }
                if (j == i && q != std::string::npos) { m.tod_rate = atoi(l.c_str() + q); printf("[clock %ld] this run's todrate is %d\n", k, m.tod_rate); }
            }
        }
        double te = k * P;
        for (auto &r : rsts) if (r.at == k) { m.pull_len = r.len; m.pull_with_halt = false; m.pull_at = te; printf("[clock %ld] the bench pulls RESET for %d clocks of 7M\n", k, r.len); }
        m.plain = m.cfgin_n();
        m.tick(te + INS);
        m.beam(te + INS);
        m.disk_tick(te + INS);
        if (!m.fd_note.empty()) { printf("[clock %ld, %.4f s] %s", k, k / 85.13e6, m.fd_note.c_str()); m.fd_note.clear(); }
        AdapterInputs in = m.inputs(te + INS);
        top->cpu_dtack_n = in.dtack_n; top->cpu_vpa_n = in.vpa_n; top->cpu_berr_n = in.berr_n;
        top->cpu_br_n = in.br_n; top->cpu_bgack_n = in.bgack_n; top->cpu_ipl_n = in.ipl_n;
        top->cpu_reset_n = in.reset_n; top->cpu_halt_n = in.halt_n; top->cpu_d = in.d;
        top->cfgin_n = m.cfgin_n();
        top->sdram_dq = sd_dq(te);
        top->clk_12x = 1; top->eval();
        if (top->sdram_clk != 0) sdclk_bad++;
        {
            SdPins q;
            q.a = top->sdram_a; q.ba = top->sdram_ba; q.cs_n = top->sdram_cs_n; q.ras_n = top->sdram_ras_n; q.cas_n = top->sdram_cas_n;
            q.we_n = top->sdram_we_n; q.cke = top->sdram_cke; q.dqm = top->sdram_dqm; q.dq = top->sdram_dq__out; q.dq_en = top->sdram_dq__en;
            sd_edges.push_back({te + P / 2 + sdd, q});
        }
        // ---- shadow=1: what the core wrote to the SDRAM, kept here byte by byte, against what both ports read back
        if (shadow) {
            auto in_sd = [&](uint32_t a) { return (a >> 24) == 8 || (a >= 0x200000 && a < 0xA00000 && Z2MAP); };
            if (R(i_ack) && sh_ireq && in_sd(sh_ia)) {
                auto it = sh.find(sh_ia);
                if (it != sh.end()) {
                    uint32_t got = R(i_rdata); bool bad = false;
                    for (int i = 0; i < 4; i++) if ((it->second.known >> i & 1) && it->second.b[i] != (uint8_t)(got >> (24 - 8 * i))) bad = true;
                    if (bad) {
                        long age = k - it->second.k;
                        if (age > 40) sh_stale++; else sh_young++;
                        if (sh_stale + sh_young <= 40 || (age > 40 && sh_stale <= 40))
                            printf("[clock %ld, %.4f s] shadow: the fetch of $%08X got $%08X, the core's writes made it $%02X%02X%02X%02X (known %X), last write %ld clocks ago (the instruction at $%08X)\n",
                                   k, k / 85.13e6, sh_ia, got, it->second.b[0], it->second.b[1], it->second.b[2], it->second.b[3], it->second.known, age, last_pc);
                        if (age > 40 && stopae && stop_at < 0) stop_at = k + 200000;
                    }
                }
            }
            sh_ireq = R(i_req); sh_ia = (uint32_t)R(i_addr) << 2;
            if (R(d_req) && R(d_ack) && R(d_fc) != 7 && in_sd(R(d_addr))) {
                uint32_t a = R(d_addr); int n = R(d_size) == 0 ? 1 : R(d_size) == 1 ? 2 : R(d_size) == 3 ? 3 : 4;
                uint32_t v = R(d_we) ? R(d_wdata) : R(d_rdata); bool bad = false;
                for (int i = 0; i < n; i++) {
                    uint8_t by = v >> (8 * (n - 1 - i)); auto &e = sh[(a + i) & ~3u]; int j = (a + i) & 3;
                    if (R(d_we)) { e.b[j] = by; e.known |= 1 << j; e.k = k; }
                    else if ((e.known >> j & 1) && e.b[j] != by) bad = true;
                }
                if (bad) {
                    sh_dbad++;
                    if (sh_dbad <= 40) printf("[clock %ld, %.4f s] shadow: the data read of $%08X (size code %d) got $%08X, not what the core wrote (the instruction at $%08X)\n", k, k / 85.13e6, a, (int)R(d_size), v, last_pc);
                    if (stopae && stop_at < 0) stop_at = k + 200000;
                }
            }
        }
        // ---- the core's data port: vector reads, the watch
        if (R(d_req) && R(d_ack)) {
            uint32_t da = R(d_addr); bool we = R(d_we); int fc = R(d_fc);
            if (fc == 7) n_iack++;
            // (a vector read: the address ends in four times the core's vector number; VBR is not looked at)
            if (!we && fc != 7 && R(d_size) == 2 && (da & 0x3FFu) == 4 * (uint32_t)R(core__DOT__vec) && R(core__DOT__vec) >= 2) { vec_pend = true; vec_no = R(core__DOT__vec); vec_val = R(d_rdata); vec_k = k; }
            if (watch_on && (da & ~3u) == watch)
                printf("[clock %ld] data port: %s $%08X size code %d fc %d data $%08X (the instruction at $%08X)\n", k, we ? "write" : "read ", da, (int)R(d_size), fc, we ? R(d_wdata) : R(d_rdata), last_pc);
        }
        if (R(core__DOT__dbg_insn)) {
            uint32_t pc = R(core__DOT__dbg_pc);
            if (vec_pend) {
                vec_pend = false;
                if (pc == vec_val && k - vec_k < 400) {
                    n_exc[vec_no]++;
                    bool irq = vec_no >= 24 && vec_no <= 31;
                    if (!irq) n_ex_other++;
                    if ((!irq || ints) && (vec_no == 8 ? n_exc[8] <= 2 : n_ex_other - n_exc[8] <= exmax)) {
                        printf("[clock %ld, %.4f s] exception, vector %d ($%02X)%s: the handler is at $%08X; the instruction before it began at $%08X\n", k, k / 85.13e6, vec_no, vec_no,
                               vec_no == 2 ? " bus error" : vec_no == 3 ? " address error" : vec_no == 4 ? " illegal instruction" : vec_no == 8 ? " privilege violation" :
                               vec_no == 10 ? " line A" : vec_no == 11 ? " line F" : vec_no >= 32 && vec_no < 48 ? " TRAP" : "", pc, last_pc);
                        insns(16); cycles(12);
                    }
                    if (!irq && vec_no != 8 && vec_no != 11 && stopex && ++n_ex_bad == stopex) stop_at = k + 2000000;
                    if (stopae && (vec_no == 2 || vec_no == 3) && stop_at < 0) stop_at = k + 3000000;
                }
            }
            if (pchit && pc == pchit && n_pchit++ < 20) printf("[clock %ld, %.4f s] pchit: an instruction begins at $%08X (the one before at $%08X)\n", k, k / 85.13e6, pc, last_pc);
            n_insn++; last_pc = pc; ring[ring_n++ & 63] = {k, pc};
            if (k >= tr_a && k <= tr_b) printf("%10ld  %08x\n", k, pc);
        }
        // pctrace=LO-HI (hex): while the instruction in progress began in this range, every cycle on the Amiga bus
        if (pct_hi && m.log_n != pct_seen) {
            bool in = last_pc >= pct_lo && last_pc <= pct_hi;
            if (in && !m.log.empty()) {
                auto &q = m.log.back();
                if (!pct_in) printf("[clock %ld, %.4f s] pctrace: in\n", k, k / 85.13e6);
                if ((q.a >> 16) == 0xBF || pct_all)
                    printf("  %ld (+%ld) pc $%06X: %s $%06X %s%s $%04X %c, %d of 7M\n", k, k - pct_k, last_pc, q.we ? "W" : "R", q.a, q.uds ? "U" : "-", q.lds ? "L" : "-", q.d, q.how, q.n), pct_k = k;
            } else if (!in && pct_in) printf("[clock %ld, %.4f s] pctrace: out (the instruction at $%08X)\n", k, k / 85.13e6, last_pc);
            pct_in = in; pct_seen = m.log_n;
        }
        if (R(reset_out) && !ro_was) { n_resetinsn++; printf("[clock %ld, %.4f s] the RESET instruction (at $%08X)\n", k, k / 85.13e6, last_pc); if (stopae && stop_at < 0) { insns(48); cycles(48); stop_at = k + 1000; } }
        ro_was = R(reset_out);
        if (R(halted) && !R(core_rst)) { if (++halt_n == 100) { printf("[clock %ld] the processor has HALTED; the last instruction began at $%08X\n", k, last_pc); insns(24); cycles(24); stop_at = k + 1000; } } else halt_n = 0;
        m.pins(te + TCO, read_pins(top));
        if (m.boots != boots_seen) { boots_seen = m.boots; printf("[clock %ld, %.4f s] the RESET line went high (%d)\n", k, k / 85.13e6, m.boots); }
        if (!m.serial.empty()) {
            for (char c : m.serial) { if (c == '\n') { printf("serial: %s\n", serial_line.c_str()); serial_line.clear(); } else serial_line += c; }
            m.serial.clear();
            if (diag && serial_line.size() > 200) { printf("serial: %s\n", serial_line.c_str()); serial_line.clear(); }
        }
        if ((k & 0xFFFF) == 0 && !diag) {
            uint32_t e = execbase();
            if (e != base_was) { printf("[clock %ld, %.4f s] ExecBase is now $%08X\n", k, k / 85.13e6, e); base_was = e; if (e && base_k < 0) base_k = k; }
            if (fast_k < 0 && Z2MAP) { fast_k = k; printf("[clock %ld, %.4f s] the fast RAM board is configured: base $%X00000, map $%04X\n", k, k / 85.13e6, (int)R(z2_base), (int)Z2MAP); }
        }
        if ((k & ((1L << prog) - 1)) == 0 && k)
            fprintf(stderr, "clock %ldM (%.2f s): instruction at $%08X, %ld instructions, ExecBase $%08X, exceptions %ld, checker errors %d/%d, INTENA $%04X INTREQ $%04X DMACON $%04X, slot lost %ld\n",
                    k >> 20, k / 85.13e6, last_pc, n_insn, diag ? 0 : execbase(), n_ex_other, m.errors, sd.errors, m.ena(), m.req(), m.dmacon, n_lost);
        top->sdram_dq = sd_dq(te + P / 2);
        top->clk_7m = m.pin_7m(te + P / 2 + INS);
        top->clk_12x = 0; top->eval();
        if (top->sdram_clk != 1) sdclk_bad++;
        if (m.done && stop_at < 0) stop_at = k + 200;
        if (stop_at >= 0 && k >= stop_at) break;
        fflush(stdout);
    }
    if (!serial_line.empty()) printf("serial: %s\n", serial_line.c_str());
    printf("\nclocks %ld (%.3f s of the machine's time at 85.13 MHz), instructions %ld, RESET instructions %ld, RESET line released %d times\n", k, k / 85.13e6, n_insn, n_resetinsn, m.boots);
    printf("the last instruction began at $%08X; INTENA $%04X, INTREQ $%04X, DMACON $%04X, COLOR00 $%03X, BPLCON0 $%04X, COP1LC $%04X%04X; vertical blanks %ld\n",
           last_pc, m.ena(), m.req(), m.dmacon, m.color0, m.bplcon0, m.cop1h, m.cop1l, m.n_vbl);
    if (m.done) printf("the ROM ended the run with code %d (0: pass)\n", m.done_code);
    if (shadow) printf("shadow: %zu long words written; fetches that differ: %ld stale, %ld within 40 clocks of a write; data reads that differ: %ld\n", sh.size(), sh_stale, sh_young, sh_dbad);
    printf("exceptions by vector:");
    for (int v = 0; v < 256; v++) if (n_exc[v]) printf(" %d:%ld", v, n_exc[v]);
    printf("; interrupt acknowledges %ld\n", n_iack);
    printf("boards: fast RAM map $%04X base $%X, control board %s at $%02X0000; cfgout_n %d; the model's board behind: $%06X\n", (int)Z2MAP, (int)R(z2_base), R(io_on) ? "on" : "off", (int)R(io_base), (int)top->cfgout_n, m.xbase());
    printf("red LED %d (halted or grid slipped); SDRAM clock wrong %ld times\n", (int)top->led_r, sdclk_bad);
    printf("cycles answered with DTACK: %ld of 4 clocks of 7M, %ld of 5, %ld of 6, %ld longer; chip bus reads %ld, of them taken after the slot's data had gone: %ld\n",
           n_len[0], n_len[1], n_len[2], n_len[3], m.n_slot_reads, n_lost);
    m.summary(stdout); sd.summary(stdout);
    if (!diag && !num("quiet", 0)) structures();
    if (kv.count("dump")) {
        auto wr = [&](const char *ext, uint32_t a, uint32_t n) { FILE *f = fopen((kv["dump"] + ext).c_str(), "wb"); if (!f) return; for (uint32_t i = 0; i < n; i++) fputc(mem8(a + i), f); fclose(f); };
        wr(".chip", 0, m.chip_size);
        if (Z2MAP) { int b = 0; while (!(Z2MAP >> b & 1)) b++; int n = 0; for (int i = 0; i < 16; i++) n += Z2MAP >> i & 1; wr(".z2", (uint32_t)b << 20, (uint32_t)n << 20); }
        wr(".hi", 0x08000000, 0x1000000);
    }
    delete top;
    return 0;
}
