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
//     serstop=TEXT  stop 20,000,000 clocks after a line of the serial port that holds TEXT (tb/mu/run.sh)
//     idlestop=N    stop when fewer than 100,000 instructions began in N clocks (the system waits: for a requester,
//                   say); checked every N clocks after ExecBase is there
//     gary=G gjit=J gmiss=N slot=H   the Amiga answers in step with 7M, and chip bus read data is there only in the
//                   processor's slot (boot_model.h): DTACK G (to G+J) ns after the rising edge that begins S4
//     diag=1        the ROM is not a Kickstart (DiagROM): the serial port's text is the result
//     df0=FILE      a disk image (901,120 bytes) in drive 0, write protected (boot_model.h);  fdbit=N: system clocks a
//                   bit cell (default 170: 2 us);  fdpos=N: where the disk stands at the start, in bit cells
//     irqrand=N     in one colour clock in N a request is raised at random (boot_model.h; for rom/irqs.s)
//     node=HEX      at the end: the name of the exec node at this address
//     late=N        (session Q1) print the first N interrupts in full that were decided around an access that takes
//                   their request away (tb/adapter/irq_check.h, docs/ADAPTER_SPEC.md 6.1): the clocks, and the bus
//                   cycles from the access to 14 cycles behind the acknowledge (default 6);  latecyc=N: N bus
//                   cycles in all (default 18)
//     strict=1      ... and every such acknowledge is an error, as before session Q1
//     iack=0        interrupt acknowledges are answered with VPA, as in the adapter's bench (default 1: as an A500
//                   does, with DTACK and the vector number from the ROM's last words; boot_model.h)
// Only in a build with the IDE board (make IDE=1: B64_IDE in the design, TB_IDE here; docs/IDE_SPEC.md; session I1):
//     lide=FILE     lide.rom in the flash model at $100000 (tb/ide/flash_model.h); flashimg=FILE: a whole flash image
//     card=FILE     an SD card in the socket (tb/ide/sdcard_model.h) that holds this file: 512 bytes a sector
//     cardkind=K    0 a card that counts in blocks, 1 in bytes, 2 of the first version;  cardslow=N;  spid=N: the
//                   flash's and the card's data arrive N clocks late (default 1)
//     cardfirst=N cardeach=N cardbusy=N cardirr=K,N   a card that is slow as real ones are (sdcard_model.h), in bytes of
//                   32 clocks: before the first block of a read, before each later block, busy after each written
//                   block, and about one block in K with N bytes more
//     cardout=FILE  at the end: what the card holds then
//     cardrom=FILE  a Kickstart file for a program to load from the card, without the file ever being on a disk
//                   image: the card's image holds a stand-in file whose block N is the eight letters "MAPROMKS", N
//                   as a long word, and zeros (tools/maprom/mkrom.py standin); every such sector is given block N
//                   of FILE in the model's memory only, and cardout= writes the stand-in back
//     idelog=FILE   every access to the board, one line each (equal ones that follow each other as one line with a
//                   count): the clock, the address, the size, read or written, the data
//     idestop=N     stop N clocks after the first sector written to the card (default 0: run to max=)
//     fault2=N      (only in a build with FLT=1: B64_FAULTS) the board's fault bits, tb/ide/README.md; 33554432 (bit
//                   25) is the board as it was on 26 December 2026, the must-fail case of tb/ide/kick.sh
// Only in a build of the 68030 (make MMU=1; session X1, 28 December 2026; tb/mu):
//     mu=N          a log of bus errors and what their handlers do, in full for the first N of them: the frame as the
//                   core wrote it, every read and write of the frame by the handler, what RTE reads, the instructions
//                   and events behind RTE (an interrupt or a trace exception that the core takes between RTE of a bus
//                   fault frame and the instruction it returns to is said so), every change of TC, CRP, SRP, TT0 and
//                   TT1, every write to a long word that a table search has read (a descriptor), and the flushes.
//                   Later bus errors get one line each.  Nothing of the handler's code is printed, only its accesses
// MapROM (session M1, 27 December 2026; tb/maprom/kick.sh):
//     mapimg=FILE   the MapROM image in the SDRAM holds this file (262,144 bytes: twice) and `active` is set, from the
//                   start: the state that a program leaves which has loaded the file and set the bit with the keyed
//                   write (those are tb/adapter's tests).  mapon=0 with it: the image is filled, `active` stays clear
//     bootrep=1     a report (the map, the ROM's version words as the processor reads them, the cycles the socket's ROM
//                   answered in this boot, exec's structures) before every RESET instruction and every reset the bench
//                   pulls, not only at the end; implied by mapimg=, rstwr=, endboot=.  A "boot" is counted by the
//                   RESET line's releases (1: the cold start)
//     rstload=K,X   X clocks after MapROM's `load` bit has been set for the Kth time, the bench pulls RESET (a reset
//                   in the middle of a load, wherever the program has got to by then)
//     rstwr=B,X     (IDE build) in boot B, X clocks after the last sector written to the card, the bench pulls RESET
//     endboot=B     with endexec=X: stop X clocks after ExecBase is there in boot B;  with endwr=X (IDE build): stop X
//                   clocks after the last sector written to the card in boot B
// With the board the end's report has: the boards of expansion.library's list (the public ConfigDev: flags, the
// autoconfig bytes, the address, the driver), its mount list (the public BootNode and DeviceNode: the name, the
// handler's task, the device and unit of the start-up message), the accesses to the board, the card's sectors read
// and written, and how often the background colour was the purple of the driver ROM's failure screen.
#include "Vb64_top.h"
#include "Vb64_top___024root.h"
#include "verilated.h"
#include "boot_model.h"
#include "irq_check.h"
#ifdef TB_SD32
#include "../softice/sdram32_model.h"      // (SI1) the SoftIce module's memory with 32 data lines
#else
#include "sdram_model.h"
#endif
#ifdef TB_IDE
#include "../ide/flash_model.h"
#include "../ide/sdcard4_model.h"
#include "../led/led_check.h"
#include <cstring>
#endif
#include <deque>
#include <map>
#include <vector>
#include <unordered_map>
#include <unistd.h>
#include <sys/wait.h>
#include <string>

// (B1) the system clock is MUL times 7M: 12 (the default; the 12x clock is the pin), or with the bench's flag
// -DMUL=16, 20 or 22 a test speed (make FAST=16: the design with B64_FAST, the clock from the PLL of b64_clk.v, which
// this bench plays as tb/adapter/tb_adapter.cpp does).  Every setting that is a number of clocks is in clocks of
// the system clock; what is printed in seconds is that count at the speed's own rate.
#ifndef MUL
#define MUL 12
#endif
#define CLK_HZ (85.13e6 * MUL / 12)
#define IDE_HOLD (MUL > 14 ? (1023 * MUL + 11) / 12 : 1023)     // b64_top.v's IDE_HOLD: 12.02 us at every speed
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
    if (a >= 0xF80000) {
        // (M1) with MapROM active the processor reads the image in the SDRAM, and so do the reports
        if (R(maprom_on)) { uint16_t w = sd.word(0x800000u + (a & 0x7FFFF)); return (a & 1) ? w : w >> 8; }
        return m.rom[a & 0x7FFFF];
    }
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
static long sw_n = 0, sw_ei0 = 0, sw_ioff = 0, sw_doff = 0;     // (C1) the cache switch
// (T2) interrupts and the instruction side: a request that rises at the core (ipl_core goes up) is counted by what
// the instruction cache does in that clock: idle, in a line fill (states 4 to 6: by the clock of the fill, 1 the
// first), or otherwise busy; and each interrupt the core takes, by the cache's state in that clock
static long is_idle = 0, is_fill = 0, is_busy = 0, is_h[64], is_take[16], is_fills = 0; static int is_fk = 0, is_ipl = 0; static bool is_ev = false;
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
    // expansion.library's lists (libraries/expansionbase.h, configvars.h, configregs.h, romboot_base.h, dos/filehandler.h):
    // the boards at the base + 60, the mount list at + 74
    uint32_t xb = 0;
    for (uint32_t n = mem(e + 0x17A, 4); n && !(n & 1) && mapped(n) && mem(n, 4); n = mem(n, 4)) if (str(mem(n + 10, 4)) == "expansion.library") xb = n;
    if (!xb) { printf("  no expansion.library\n"); return; }
    printf("  the boards (ConfigDev):\n");
    { int k = 0; for (uint32_t n = mem(xb + 60, 4); n && !(n & 1) && mapped(n) && mem(n, 4) && k < 16; n = mem(n, 4), k++)
        printf("    $%08X flags $%02X  type $%02X product %u er_Flags $%02X manufacturer %u serial $%08X boot vector $%04X  at $%08X size $%X  driver $%08X\n", n, mem8(n + 14),
               mem8(n + 16), mem8(n + 17), mem8(n + 18), mem(n + 20, 2), mem(n + 22, 4), mem(n + 26, 2), mem(n + 32, 4), mem(n + 36, 4), mem(n + 44, 4)); }
    printf("  the mount list (BootNode):\n");
    { int k = 0; for (uint32_t n = mem(xb + 74, 4); n && !(n & 1) && mapped(n) && mem(n, 4) && k < 16; n = mem(n, 4), k++) {
        uint32_t dn = mem(n + 16, 4);
        auto bstr = [&](uint32_t b) { std::string r; b <<= 2; if (!b || !mapped(b)) return std::string("?"); int l = mem8(b); for (int i = 1; i <= l && i < 40; i++) r += (char)mem8(b + i); return r; };
        if (!dn || !mapped(dn)) { printf("    $%08X: no device node\n", n); continue; }
        uint32_t su = mem(dn + 28, 4) << 2;
        printf("    \"%s\" priority %d type %u: the handler's task $%08X", bstr(mem(dn + 40, 4)).c_str(), (int8_t)mem8(n + 9), mem8(n + 8), mem(dn + 8, 4));
        if (su > 0x400 && mapped(su)) printf(", on \"%s\" unit %u", bstr(mem(su + 4, 4)).c_str(), mem(su, 4));
        printf("\n"); } }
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
    static long mark_k = 0, mark_insn = 0, ta_k = -1, ta_h[3][40] = {{0}}; static bool ta_rq = false;
    static long n_len[8] = {0}, n_lost = 0;                    // cycles answered with DTACK by their length in clocks of 7M (4, 5, 6, more)
    static long n_romc = 0, n_romw = 0, n_iackc = 0;           // (M1) in this boot: read and write cycles at the socket's ROM, acknowledges
    // (R1) the chip bus (boot_model.h, agnus=1) and the account of an interval.  An interval runs from one long
    // word read of the beam registers ($DFF004) to the next one: tools/chipprobe's programs time themselves so.
    m.agnus = num("agnus", 0) != 0; m.cckph = (int)num("cckph", 0) & 1;
    struct Iv { long e0 = 0, cyc = 0, cw = 0, cr = 0, fetch = 0, dma = 0, phase = 0, extra = 0, s_req = 0, s_hand = 0, s_core = 0, s_settle = 0,
                w_full = 0, w_drain = 0, w_own = 0, w_other = 0, k0 = 0, insn0 = 0; };
    static Iv iv; static bool iv_on = false, prev004 = false; static int iv_n = 0;
    const int ivcyc = (int)num("ivcyc", 0);                    // print the bus cycles of the first N intervals' first 40
    m.on_cycle = [&](const AmigaModel::Cyc &q) {
        if (m.agnus) {
            long e_end = m.edge_of(m.fall_before(m.now_t()) + m.period7 / 2);     // where the next cycle's S0 can begin
            bool mark = !q.we && q.a == 0xDFF006 && prev004 && q.how == 'D';
            prev004 = !q.we && q.a == 0xDFF004 && q.how == 'D';
            if (iv_on) {
                iv.cyc++;
                if ((q.fc & 3) == 2) iv.fetch++; else if (q.we) iv.cw++; else iv.cr++;
                iv.dma += 2 * (m.cb_chip ? m.cb_dma : 0); iv.phase += m.cb_chip ? m.cb_phase : 0;
                iv.extra += q.n - 4 - (m.cb_chip ? 2 * m.cb_dma + m.cb_phase : 0);
                m.ideal_step(m.cb_chip, q.n);
                if (iv_n <= ivcyc && iv.cyc <= 60) printf("      iv %d: %s $%06X %s%s $%04X, %d clocks (dma %d, grid %d), gap %d\n", iv_n, q.we ? "write" : "read ", q.a, q.uds ? "U" : "-", q.lds ? "L" : "-", q.d, q.n, m.cb_chip ? 2 * m.cb_dma : 0, m.cb_chip ? m.cb_phase : 0, q.g);
            }
            if (mark && iv_on) {
                long T = e_end - iv.e0, I = m.ideal_e - iv.e0; double u = 1.0 / MUL;
                long idle = T - 4 * iv.cyc - iv.dma - iv.phase - iv.extra;
                printf("iv %3d: %6ld clocks of 7M, ideal %6ld; %5ld cycles (%ld w, %ld r, %ld fetch): 4 each %6ld, DMA %5ld, grid %5ld, other waits %ld; "
                       "no cycle %6ld: asked %.0f, hand-over %.0f, settle %.0f, core %.0f; the core waits: queue full %.0f, drain %.0f, own cycle %.0f, other %.0f; "
                       "%ld system clocks, %ld instructions\n", iv_n, T, I, iv.cyc, iv.cw, iv.cr, iv.fetch, 4 * iv.cyc, iv.dma, iv.phase, iv.extra, idle,
                       iv.s_req * u, iv.s_hand * u, iv.s_settle * u, iv.s_core * u, iv.w_full * u, iv.w_drain * u, iv.w_own * u, iv.w_other * u, mark_k - iv.k0, mark_insn - iv.insn0);
                iv_on = false;
            } else if (mark) { iv = Iv(); iv.e0 = e_end; iv.k0 = mark_k; iv.insn0 = mark_insn; m.ideal_mark(e_end); iv_on = true; iv_n++; }
        }
        if ((q.a & 0xFFFFFF) >= 0xF80000) { if (q.fc == 7) n_iackc++; else if (q.we) n_romw++; else n_romc++; }
        if (q.how != 'D') return;
        n_len[q.n <= 4 ? 0 : q.n == 5 ? 1 : q.n == 6 ? 2 : 3]++;
        if (!q.we && m.slot_missed(m.now_t() - TCO + INS)) n_lost++;
    };
    m.init((uint32_t)num("seed", 1));
    if (num("chipzero", 0)) std::fill(m.chip.begin(), m.chip.end(), 0);
    sd.init((uint32_t)num("seed", 1));
#ifdef TB_SD32
    sd.tAC = num("tac", -1);
#else
    sd.tAC = num("tac", 5.4);
#endif
    if (num("sdzero", 0)) std::fill(sd.mem.begin(), sd.mem.end(), 0);
    if (num("sdones", 0)) std::fill(sd.mem.begin(), sd.mem.end(), 0xFFFF);
    const double sdd = num("sdd", MUL == 12 ? 0 : 3);          // (the default of tb_adapter.cpp for the test speeds)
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
    m.fd_bit = (int)num("fdbit", 170 * MUL / 12); m.fd_pos = (long)num("fdpos", 0) % BootAmiga::TRK_BITS;
    const double P = m.period7 / MUL, P12 = m.period7 / 12.0; double T0 = 0;      // clock k is at T0 + k * P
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
    long k = 0;
    // ---- (M1) MapROM: the image filled by the bench, the reports per boot, a reset and an end in a chosen boot
    if (kv.count("mapimg")) {
        FILE *f = fopen(kv["mapimg"].c_str(), "rb"); if (!f) { perror(kv["mapimg"].c_str()); return 2; }
        std::vector<uint8_t> d(0x80000); size_t n = fread(d.data(), 1, d.size(), f); fclose(f);
        if (n != 0x80000 && n != 0x40000) { fprintf(stderr, "%s: not 262,144 or 524,288 bytes\n", kv["mapimg"].c_str()); return 2; }
        for (uint32_t i = 0; i < 0x80000; i += 2) sd.word(0x800000u + i) = (uint16_t)(d[i % n] << 8 | d[(i + 1) % n]);
        if (num("mapon", 1)) R(u_ctl__DOT__maprom_on) = 1;
        printf("[clock 0] the bench has filled the MapROM image with %zu bytes%s%s\n", n, n == 0x40000 ? " (twice)" : "", num("mapon", 1) ? " and set `active`" : "");
    }
    const bool bootrep = num("bootrep", 0) != 0 || kv.count("mapimg") || kv.count("rstwr") || kv.count("rstload") || kv.count("endboot");
    int rw_boot = 0; long rw_x = 0; bool rw_done = false;
    int rl_k = 0, rl_n = 0; long rl_x = 0, rl_at = -1; bool rl_was = false;
    if (kv.count("rstload")) { rl_k = atoi(kv["rstload"].c_str()); size_t c = kv["rstload"].find(','); rl_x = c == std::string::npos ? 1000000 : (long)strtod(kv["rstload"].c_str() + c + 1, 0); }
    if (kv.count("rstwr")) { rw_boot = atoi(kv["rstwr"].c_str()); size_t c = kv["rstwr"].find(','); rw_x = c == std::string::npos ? 30000000 : (long)strtod(kv["rstwr"].c_str() + c + 1, 0); }
    const int end_boot = (int)num("endboot", 0); const long end_exec = (long)num("endexec", 0), end_wr = (long)num("endwr", 0);
    long exec_k = -1, last_wr_k = -1;                          // in this boot: when ExecBase was first there; the last sector written
#ifdef TB_IDE
    SpiFlash flash; SdCard4 card; std::vector<uint8_t> card_mem;
    GreenCheck grn_chk(22);              // the green LED with the bitstream's own bit (15.3)
    LedCheck led_chk(1L << 19);          // the disk light with the bitstream's own frame (docs/ADAPTER_SPEC.md 15.2; tb/led)
    const int spid = (int)num("spid", 1);
    std::deque<int> fl_q(spid, 1);
    auto slurp = [&](const std::string &fn) {
        std::vector<uint8_t> d; FILE *f = fopen(fn.c_str(), "rb");
        if (!f) { perror(fn.c_str()); exit(2); }
        for (int c; (c = fgetc(f)) != EOF; ) d.push_back((uint8_t)c);
        fclose(f); return d;
    };
#ifdef TB_SD32
    // (SI1) the SoftIce module: the ROM at $180000 with the letters "CSI1" and the check word behind it, read by $03
    flash.rd_cmd = 0x03; flash.n_hdr = 4;
    if (kv.count("flashimg")) { auto d = slurp(kv["flashimg"]); flash.put(0, d.data(), d.size()); }
    if (kv.count("lide")) {
        auto d = slurp(kv["lide"]);
        for (int i = 0; i < 4; i++) d.push_back((uint8_t)"CSI1"[i]);
        uint32_t c = 0xFFFFFFFFu;
        for (uint8_t b : d) for (int j = 7; j >= 0; j--) c = (c << 1) ^ ((((c >> 31) ^ (b >> j)) & 1) ? 0x04C11DB7u : 0);
        for (int i = 3; i >= 0; i--) d.push_back((uint8_t)(c >> (8 * i)));
        flash.put(0x180000, d.data(), d.size());
    }
#else
    if (kv.count("flashimg")) { auto d = slurp(kv["flashimg"]); flash.put(0, d.data(), d.size()); }
    if (kv.count("lide")) { auto d = slurp(kv["lide"]); flash.put(0x100000, d.data(), d.size()); }
#endif
    if (kv.count("card")) card_mem = slurp(kv["card"]);
    std::vector<std::pair<size_t, uint32_t>> standin;     // (sector, block of the ROM file): see cardrom=
    if (kv.count("cardrom")) {
        auto d = slurp(kv["cardrom"]);
        for (size_t o = 0; o + 512 <= card_mem.size(); o += 512) {
            if (memcmp(&card_mem[o], "MAPROMKS", 8)) continue;
            uint32_t n = card_mem[o + 8] << 24 | card_mem[o + 9] << 16 | card_mem[o + 10] << 8 | card_mem[o + 11];
            if ((size_t)(n + 1) * 512 > d.size()) continue;
            standin.push_back({o, n}); memcpy(&card_mem[o], &d[(size_t)n * 512], 512);
        }
        printf("cardrom: %zu sectors of the card stand for %s (%zu bytes)\n", standin.size(), kv["cardrom"].c_str(), d.size());
        if (standin.size() * 512 != d.size()) { fprintf(stderr, "cardrom=: the card has no stand-in file of that size\n"); return 2; }
    }
    const uint64_t card_n = card_mem.size() / 512;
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
    // the card's sectors as they are read and written: runs of sectors that follow each other, with the clock
    struct Run { long k; uint64_t a, b; int w; }; std::vector<Run> runs; long card_rd = 0, card_wr = 0, first_wr_k = -1;
    card.io = [&](uint64_t lba, uint8_t *sct, int w) {
        if (lba >= card_n) return 1;
        if (w) { memcpy(&card_mem[lba * 512], sct, 512); card_wr++; last_wr_k = k; if (first_wr_k < 0) first_wr_k = k; } else { memcpy(sct, &card_mem[lba * 512], 512); card_rd++; }
        if (!runs.empty() && runs.back().w == w && runs.back().b + 1 == lba) runs.back().b = lba; else runs.push_back({k, lba, lba, w});
        return 0;
    };
    top->flash_miso = 1; top->sd_d_i = 15; top->sd_cmd_i = 1;
#ifdef B64_FAULTS
    top->eval(); top->rootp->b64_top__DOT__tb_fault2 = (uint32_t)num("fault2", 0); top->eval();   // after the first evaluation, which runs the initial values
#else
    if (kv.count("fault2") || kv.count("markfault")) { fprintf(stderr, "fault2= and markfault= need the build with FLT=1 (B64_FAULTS)\n"); return 2; }
#endif
    // every access to the board
    FILE *idelog = kv.count("idelog") ? fopen(kv["idelog"].c_str(), "w") : nullptr;
    const long idestop = (long)num("idestop", 0);
    struct Acc { long k0, k1; uint32_t a, d; int size; bool we; long n; } acc_cur = {0, 0, 0, 0, 0, false, 0};
    long ide_t0 = -1, ide_n = 0, ide_nreg = 0, ide_first_w = -1, ide_first = -1, ide_rom_even = 0, ide_rom_odd = 0, n_purple = 0; uint32_t ide_a = 0, ide_wd = 0; int ide_sz = 0; bool ide_we = false;
    int col_was = -1;
    // (D1) the time of every access to the board (docs/IDE_SPEC.md section 2), the held reads of the status register,
    // the driver's timer waits, and interrupt requests that stood during a held read
    long ide_tbad = 0, ide_held = 0, ide_held_clk = 0, ide_hold_max = 0, ide_long = 0, ide_polls = 0, ide_waits = 0, ide_gaps = 0, ide_bsy_run = 0, ide_bsy_k = -1;
    long ide_ipl_n = 0, ide_ipl_cur = 0, ide_ipl_max = 0, ide_ipl_pend = -1, ide_ipl_ack = 0, ide_ipl_after = 0, ide_marks = 0;
    auto acc_flush = [&]() {
        if (idelog && acc_cur.n) {
            fprintf(idelog, "%10ld %8.3f ms  $%04X %s %s $%0*X", acc_cur.k0, acc_cur.k0 / (CLK_HZ / 1e3), acc_cur.a, acc_cur.size == 0 ? "b" : acc_cur.size == 1 ? "w" : acc_cur.size == 2 ? "l" : "3",
                    acc_cur.we ? "W" : "R", acc_cur.size == 0 ? 2 : acc_cur.size == 1 ? 4 : 8, acc_cur.d);
            if (acc_cur.n > 1) fprintf(idelog, "  x%ld until %ld (%.3f ms)", acc_cur.n, acc_cur.k1, (acc_cur.k1 - acc_cur.k0) / (CLK_HZ / 1e3));
            fprintf(idelog, "\n");
        }
        acc_cur.n = 0;
    };
#endif
    m.power_up(read_pins(top));
#if MUL != 12
    // the bench is the PLL (tb/adapter/pll_sim.v), as in tb_adapter.cpp: the 12x clock and the 7M pin at their own
    // times; LOCK after ten edges of the reference; the new clock's edges on the reference's plus `pll`
    const double pll = num("pll", 3.0);
    #define PLL(x) top->rootp->b64_top__DOT__g_pll__DOT__u_clk__DOT__u_pll__DOT__##x
    #define CLKU(x) top->rootp->b64_top__DOT__g_pll__DOT__u_clk__DOT__##x
    long j12 = 0; double t_ref = -1; bool ref_was = false, pll_on = false; long n_ref = 0, ref_moved = 0;
    auto to12 = [&](double t) {
        for (; j12 * P12 / 2 < t; j12++) {
            double tj = j12 * P12 / 2;
            if (j12 & 1) top->clk_7m = m.pin_7m(tj + INS);
            top->clk_12x = !(j12 & 1); top->eval();
            bool r = CLKU(ref14);
            if (r && !ref_was) {
                n_ref++;
                if (pll_on) { double d = (tj - t_ref) / (m.period7 / 2); if (std::fabs(d - std::lround(d)) > 1e-6 && ref_moved++ < 5) printf("FAIL: the PLL's reference moved against 7M (at %.1f ns)\n", tj); }
                else t_ref = tj;
            }
            ref_was = r;
        }
    };
    {
        double t = 0;
        while (n_ref < 10) { t += P12; to12(t); m.tick(t + INS); if (t > 1e6) { fprintf(stderr, "FAIL: no reference for the PLL\n"); return 1; } }
        pll_on = true; PLL(tb_lock) = 1;
        while (!((CLKU(n) >> 4) & 1)) { t += P12; to12(t); m.tick(t + INS); }
        t += P12; to12(t);
        double t1 = t_ref + pll; t1 += std::ceil((t + P12 - t1) / P) * P;
        top->rootp->b64_top__DOT__g_pll__DOT__u_clk__DOT__u_gate__DOT__en = 1;     // (CE was taken in the low half before)
        T0 = t1;
    }
#else
    auto to12 = [&](double) { };
#endif

    // ---- what the processor does
    struct Insn { long k; uint32_t pc; };
    static Insn ring[64]; int ring_n = 0;
    struct ShE { uint8_t b[4] = {0, 0, 0, 0}; uint8_t known = 0; long k = 0; };
    std::unordered_map<uint32_t, ShE> sh; bool sh_ireq = false; uint32_t sh_ia = 0; long sh_stale = 0, sh_young = 0, sh_dbad = 0;
    const bool shadow = num("shadow", 0) != 0;
    long n_insn = 0, n_exc[256] = {0}, n_ex_other = 0, n_ex_bad = 0, stop_at = -1, halt_n = 0, n_iack = 0;
    bool vec_pend = false; int vec_no = 0; uint32_t vec_val = 0; long vec_k = 0;
    uint32_t last_pc = 0; int boots_seen = 0; long sdclk_bad = 0, n_resetinsn = 0; bool ro_was = false;
    long base_k = -1, fast_k = -1; uint32_t base_was = 0;
    const long idlestop = (long)num("idlestop", 0); long idle_n = 0; bool idle_seen = false;
    std::string serial_line; const std::string serstop = kv.count("serstop") ? kv["serstop"] : std::string();
#ifdef TB_MMU
    // (session X1) mu=N: the log of bus errors and their handlers
    const long mu_max = (long)num("mu", 0); long mu_n = 0, mu_after = 0, mu_chg = 0, mu_four = 0; const long mu_four_max = (long)num("mu4", 1); bool mu_rte = false; uint32_t mu_lo = 0;
    struct MuA { long k; uint32_t a, d; int sz, fc; bool we, be; }; static MuA mu_ring[64]; int mu_rn = 0;
    std::unordered_map<uint32_t, bool> mu_desc; uint32_t mu_tc = 0, mu_tt0 = 0, mu_tt1 = 0; uint64_t mu_crp = 0, mu_srp = 0;
    auto mu_full = [&]() { return mu_n >= 1 && mu_n <= mu_max; };
    auto mu_acc = [&](const MuA &q, const char *who) {
        printf("  mu %ld: %s %s $%08X (frame +$%02X) size code %d fc %d data $%08X%s\n", q.k, who, q.we ? "writes" : "reads ", q.a, (unsigned)(q.a - mu_lo) & 0xFF, q.sz, q.fc, q.d, q.be ? "  BUS ERROR" : "");
    };
#endif
    // (session Q1) interrupts around the access that takes the request away: the rule of irq_check.h
    IrqCheck chk; long late_seen = 0, late_print = -1, late_iack_k = 0; const long late_max = (long)num("late", 6); const int late_cyc = (int)num("latecyc", 18);
    m.iack_late_ok = [&](int l) { return chk.late_ok(l); };
    if (num("strict", 0) != 0) m.iack_late_ok = nullptr;
    m.on_iack = [&](int l) {
        if (chk.take_open && chk.T >= 0 && chk.k_take - chk.T <= IrqCheck::W && chk.T + 4000 > k && l == chk.take_lvl && l != m.level()) {
            if (late_seen++ < late_max) {
                printf("[clock %ld, %.4f s] an interrupt of level %d decided at clock %ld, %+ld clocks from the core's request (clock %ld) for an access that takes requests away; acknowledged now, "
                       "the lines ask for level %d; the instruction before it began at $%08X\n", k, k / CLK_HZ, l, chk.k_take, chk.k_take - chk.T, chk.T, m.level(), last_pc);
                late_print = m.log_n + late_cyc - 3; late_iack_k = k;
            }
        }
        chk.iack();
    };
    chk.on_bad = [&](long kt, int lvl) {
        static char b[200];
        snprintf(b, sizeof b, "the core decided to take an interrupt of level %d %ld clocks after it asked for an access that can take the request away, before that access's acknowledge (allowed: up to %d)", lvl, kt - chk.T, IrqCheck::W);
        m.bench_err(kt * P, b);
    };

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

    auto report = [&](const char *why) {
        printf("\n---- report (%s) at clock %ld (%.3f s), boot %d: MapROM %s%s; the ROM as the processor reads it has the version words %u.%u at $F8000C; "
               "in this boot the socket's ROM answered %ld read cycles and %ld write cycles, and %ld interrupt acknowledges went to the socket\n",
               why, k, k / CLK_HZ, m.boots, R(maprom_on) ? "active" : "off", R(maprom_load) ? ", load" : "", mem(0xF8000C, 2), mem(0xF8000E, 2), n_romc, n_romw, n_iackc);
        if (!diag) structures();
        printf("---- end of report\n");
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
        if (k == drop_at) { m.drop_armed = true; printf("[clock %ld, %.4f s] fault armed: CIA A loses write %d to register $%X\n", k, k / CLK_HZ, m.drop_n, m.drop_reg); }
        if (k == iack_at) { m.iack_force = iack_val; printf("[clock %ld, %.4f s] fault: the next interrupt acknowledge reads $%04X\n", k, k / CLK_HZ, iack_val); }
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
        double te = T0 + k * P;
        for (auto &r : rsts) if (r.at == k && bootrep) report("the bench pulls RESET");
        if (rl_k) {
            const bool ld = R(maprom_load);
            if (ld && !rl_was && ++rl_n == rl_k) rl_at = k + rl_x;
            rl_was = ld;
            if (k == rl_at) {
                report("the bench pulls RESET, in the middle of a load");
                m.pull_len = 2000; m.pull_with_halt = false; m.pull_at = te; printf("[clock %ld] the bench pulls RESET for 2000 clocks of 7M\n", k);
            }
        }
        if (rw_boot && !rw_done && m.boots == rw_boot && last_wr_k >= 0 && k - last_wr_k >= rw_x) {
            rw_done = true; report("the bench pulls RESET, after the boot's last write to the card");
            m.pull_len = 2000; m.pull_with_halt = false; m.pull_at = te; printf("[clock %ld] the bench pulls RESET for 2000 clocks of 7M\n", k);
        }
        if (end_boot && m.boots == end_boot && stop_at < 0) {
            if (end_exec && exec_k >= 0) { stop_at = exec_k + end_exec; printf("[clock %ld] ExecBase is there in boot %d: the run ends at clock %ld\n", k, end_boot, stop_at); }
            else if (end_wr && last_wr_k >= 0 && k - last_wr_k >= end_wr) stop_at = k;
        }
        for (auto &r : rsts) if (r.at == k) { m.pull_len = r.len; m.pull_with_halt = false; m.pull_at = te; printf("[clock %ld] the bench pulls RESET for %d clocks of 7M\n", k, r.len); }
        m.plain = m.cfgin_n();
        to12(te);
        m.tick(te + INS);
        m.beam(te + INS);
        m.disk_tick(te + INS);
        if (!m.fd_note.empty()) { printf("[clock %ld, %.4f s] %s", k, k / CLK_HZ, m.fd_note.c_str()); m.fd_note.clear(); }
        AdapterInputs in = m.inputs(te + INS);
        top->cpu_dtack_n = in.dtack_n; top->cpu_vpa_n = in.vpa_n; top->cpu_berr_n = in.berr_n;
        top->cpu_br_n = in.br_n; top->cpu_bgack_n = in.bgack_n; top->cpu_ipl_n = in.ipl_n;
        top->cpu_reset_n = in.reset_n; top->cpu_halt_n = in.halt_n; top->cpu_d = in.d;
        top->cfgin_n = m.cfgin_n();
        top->sdram_dq = sd_dq(te);
#ifdef TB_IDE
        top->sd_cmd_i = card.cmd_in(te); top->sd_d_i = card.dat_in(te);                            // (D2) the card's data at this edge, and at the falling one below
#endif
#if MUL == 12
        top->clk_12x = 1; top->eval();
#else
        PLL(tb_clk) = 1; top->eval();
#endif
        // (R1) the account of an interval: what the bus master and the core wait for in this clock
        mark_k = k;
        // ... and, over the whole run: the clocks from the end of an access of the bus master to the next request, by
        // whose the next one is (0 a fetch, 1 the data port's, 2 a queued write)
        if (R(u_bus__DOT__done)) ta_k = k;
        { bool rq = R(u_ports__DOT__ab_req); if (rq && !ta_rq && ta_k >= 0) { long d = k - ta_k; ta_h[R(u_ports__DOT__ab_for) % 3][d > 39 ? 39 : d]++; } ta_rq = rq; }
        if (iv_on) {
            int st = R(u_bus__DOT__st);
            if (st == 11) iv.s_settle++;
            else if (st == 0) {
                if (R(u_ports__DOT__ab_req)) iv.s_req++;
                else if (R(u_ports__DOT__q_ne) || R(u_ports__DOT__x_bus) || R(u_ports__DOT__ib_want)) iv.s_hand++;
                else iv.s_core++;
            }
            if (R(d_req) && !R(d_ack) && !R(d_berr)) {
                if (R(u_ports__DOT__x_bus)) { if (R(u_ports__DOT__ab_req) && R(u_ports__DOT__ab_for) == 1) iv.w_own++; else iv.w_drain++; }
                else if (R(u_ports__DOT__q_full) && R(d_chipq)) iv.w_full++;
                else iv.w_other++;
            }
        }
        // (C1) the cache switch (docs/ADAPTER_SPEC.md 13.5): the writes of CACR, and the clocks a cache is off
        if (R(cache_wr)) { sw_n++; if (!R(cache_en)) sw_ei0++; }
        if (!R(u_ports__DOT__ic_on)) sw_ioff++;
        { const int ist = R(u_ports__DOT__u_ic__DOT__ist), ipl = R(ipl_core); const bool fill = ist >= 4 && ist <= 6;
          if (!fill) is_fk = 0; else { if (is_fk == 0) is_fills++; if (is_fk < 63) is_fk++; }
          if (ipl > is_ipl) { if (fill) { is_fill++; is_h[is_fk]++; } else if (ist == 0) is_idle++; else is_busy++; }
          is_ipl = ipl;
          const bool ev = R(core__DOT__evt_take) && !R(core__DOT__tp);
          if (ev && !is_ev) is_take[ist & 15]++;
          is_ev = ev; }
        if (!R(u_ports__DOT__dc_on)) sw_doff++;
#ifdef TB_IDE
        // the flash and the card see the pins of this clock; what they answer arrives `spid` clocks later
        flash.pins(top->flash_cs_n, R(u_mclk__DOT__mclk), top->flash_mosi, te + TCO);
        card.pins4(top->sd_clk, top->sd_cmd_o, top->sd_cmd_t, top->sd_d_o, top->sd_d_t, te);             // (the card's delay is the model's: dly_min, dly_max)
        fl_q.push_back(flash.miso());
        top->flash_miso = fl_q.front(); fl_q.pop_front();
        led_chk.step(R(sdc_req), R(halted) || R(slipped), top->led_r, R(tick_r) && R(locked));
        grn_chk.step(top->led_g, R(tick_r) && R(locked));
        if (ide_t0 >= 0 && R(ipl) != 0) ide_ipl_cur++;
        if (R(ctl_start) && R(ide_hit)) {
            ide_t0 = k; ide_a = R(d_addr) & 0xFFFF; ide_sz = R(d_size); ide_we = R(d_we); ide_wd = R(d_wdata); ide_ipl_cur = 0;
            // a timer wait of the driver: 1,000 reads of the status one after the other said BSY (lide.device's count before it
            // asks timer.device for 1 ms), and then nothing touched the board for half a millisecond.  Such a pause after fewer
            // reads is something else (an interrupt, another task) and is counted apart
            if (ide_bsy_k >= 0 && k - ide_bsy_k > (long)(CLK_HZ / 2000)) { if (ide_bsy_run >= 1000) ide_waits++; else ide_gaps++; ide_bsy_run = 0; }
            ide_bsy_k = -1;
        }
        else if (R(ide_ld) && ide_t0 >= 0) {
            uint32_t d = ide_we ? ide_wd : (uint32_t)R(u_ide__DOT__ld_data); d &= ide_sz == 0 ? 0xFFu : ide_sz == 1 ? 0xFFFFu : 0xFFFFFFFFu;
            bool reg = ide_a >= 0x1000 && ide_a < 0x3000 && !(ide_sz == 0 && (ide_a & 1));
            {   // the clocks of this access.  A register's or a write's are fixed; a one-step read of the status may be held, 1,023 clocks at most
                const long dur = k - ide_t0; const bool regs = !R(u_ide__DOT__rom_all); const bool tf_or_w = (reg && regs) || ide_we, one = ide_sz < 2;
                const bool st = reg && !ide_we && one && (ide_a & 0xFE00) == 0x1E00 && regs;
                if (st) {
                    if (dur > 5) { ide_held++; ide_held_clk += dur - 5; if (dur - 5 > ide_hold_max) ide_hold_max = dur - 5;
                                   if (ide_ipl_cur > 0) { ide_ipl_n++; if (ide_ipl_cur > ide_ipl_max) ide_ipl_max = ide_ipl_cur; ide_ipl_pend = k; } }
                    if (dur < 5 || dur > 5 + IDE_HOLD) { if (ide_tbad++ < 10) printf("[clock %ld] IDE: a read of the status register was answered after %ld clocks\n", k, dur); }
                    if ((d >> (ide_sz ? 8 : 0) & 0xFF) == 0x80) { ide_polls++; ide_bsy_run++; ide_bsy_k = k; } else ide_bsy_run = 0;
                } else if ((ide_bsy_run = 0), tf_or_w && ide_sz != 3 && !(ide_sz && (ide_a & 1)) && dur != (one ? 5 : 8)) { if (ide_tbad++ < 10) printf("[clock %ld] IDE: $%04X size code %d %s was answered after %ld clocks\n", k, ide_a, ide_sz, ide_we ? "written" : "read", dur); }
                if (dur > ide_long) ide_long = dur;
#ifdef B64_FAULTS
                // (T2) markfault=V: at the program's first mark $0001 the design's fault register takes V (b64_ports.v says
                // what each bit takes away), so that a fault is there for the program and not for the start before it
                if (!reg && !ide_we && ide_sz == 0 && ide_a == 1 && regs && kv.count("markfault") && !R(tb_fault)) {
                    R(tb_fault) = (uint32_t)num("markfault", 0); printf("[clock %ld] the design's fault register is set to $%08X at the program's mark\n", k, (unsigned)R(tb_fault)); }
#endif
                if (!reg && !ide_we && ide_sz == 0 && (ide_a & 1) && regs) { ide_marks++; printf("[clock %ld, %.4f s] IDE: mark %ld: a byte of the ROM read at $%04X; so far the driver waited %ld times in the timer, %ld reads of the status said BSY, %ld were held (%ld clocks); the card: %ld sectors read, %ld written\n",
                                                                               k, k / CLK_HZ, ide_marks, ide_a, ide_waits, ide_polls, ide_held, ide_held_clk, card_rd, card_wr); }
            }
            ide_n++; if (ide_first < 0) ide_first = ide_t0;
            if (reg) ide_nreg++; else if (!ide_we) { if (ide_a & 1) ide_rom_odd++; else ide_rom_even++; }
            if (reg && ide_we && ide_first_w < 0) { ide_first_w = ide_t0; printf("[clock %ld, %.4f s] IDE: the first write to a register of the board: $%04X, data $%X (the instruction at $%08X)\n", k, k / CLK_HZ, ide_a, d, last_pc); }
            if (acc_cur.n && acc_cur.a == ide_a && acc_cur.d == d && acc_cur.size == ide_sz && acc_cur.we == ide_we) { acc_cur.n++; acc_cur.k1 = ide_t0; }
            else { acc_flush(); acc_cur = {ide_t0, ide_t0, ide_a, d, ide_sz, ide_we, 1}; }
            ide_t0 = -1;
        }
        if (R(core_rst)) { ide_t0 = -1; ide_bsy_k = -1; }
        if (m.color0 != col_was) { col_was = m.color0; if (m.color0 == 0xF0C) n_purple++; }
        if (idestop && first_wr_k >= 0 && stop_at < 0) stop_at = first_wr_k + idestop;
#endif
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
                                   k, k / CLK_HZ, sh_ia, got, it->second.b[0], it->second.b[1], it->second.b[2], it->second.b[3], it->second.known, age, last_pc);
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
                    if (sh_dbad <= 40) printf("[clock %ld, %.4f s] shadow: the data read of $%08X (size code %d) got $%08X, not what the core wrote (the instruction at $%08X)\n", k, k / CLK_HZ, a, (int)R(d_size), v, last_pc);
                    if (stopae && stop_at < 0) stop_at = k + 200000;
                }
            }
        }
        // ---- the core's data port: vector reads, the watch
        if (R(d_req) && R(d_ack)) {
            uint32_t da = R(d_addr); bool we = R(d_we); int fc = R(d_fc);
            if (fc == 7) n_iack++;
#ifdef TB_IDE
            if (fc == 7 && ide_ipl_pend >= 0) { ide_ipl_ack++; if (k - ide_ipl_pend > ide_ipl_after) ide_ipl_after = k - ide_ipl_pend; ide_ipl_pend = -1; }
#endif
            // (a vector read: the address ends in four times the core's vector number; VBR is not looked at)
            if (!we && fc != 7 && R(d_size) == 2 && (da & 0x3FFu) == 4 * (uint32_t)R(core__DOT__vec) && R(core__DOT__vec) >= 2) { vec_pend = true; vec_no = R(core__DOT__vec); vec_val = R(d_rdata); vec_k = k; }
            if (watch_on && (da & ~3u) == watch)
                printf("[clock %ld] data port: %s $%08X size code %d fc %d data $%08X (the instruction at $%08X)\n", k, we ? "write" : "read ", da, (int)R(d_size), fc, we ? R(d_wdata) : R(d_rdata), last_pc);
        }
#ifdef TB_MMU
        if (mu_max) {
            uint32_t tc = R(u_mmu__DOT__u_blk__DOT__tc), t0 = R(u_mmu__DOT__u_blk__DOT__tt0), t1 = R(u_mmu__DOT__u_blk__DOT__tt1);
            uint64_t crp = R(u_mmu__DOT__u_blk__DOT__crp), srp = R(u_mmu__DOT__u_blk__DOT__srp);
            if (tc != mu_tc || t0 != mu_tt0 || t1 != mu_tt1 || crp != mu_crp || srp != mu_srp) {
                printf("[clock %ld, %.4f s] mu: the MMU's registers changed: TC $%08X CRP $%016llX SRP $%016llX TT0 $%08X TT1 $%08X (the instruction at $%08X)\n", k, k / CLK_HZ, tc, (unsigned long long)crp, (unsigned long long)srp, t0, t1, last_pc);
                mu_tc = tc; mu_tt0 = t0; mu_tt1 = t1; mu_crp = crp; mu_srp = srp;
            }
            if (R(mmu_chg)) { mu_chg++; if (mu_full()) printf("  mu %ld: the translation changed (a register written, a flush or a load; the instruction at $%08X)\n", k, last_pc); }
            if (R(d_req) && R(d_ack) && R(d_walk)) mu_desc[R(d_addr) & ~3u] = true;
            if (R(c_i_berr) && mu_full()) printf("  mu %ld: BUS ERROR on a fetch (the instruction at $%08X)\n", k, last_pc);
            if (R(c_d_req) && (R(c_d_ack) || R(c_d_berr))) {
                MuA q = {k, (uint32_t)R(c_d_addr), R(c_d_we) ? (uint32_t)R(c_d_wdata) : (uint32_t)R(c_d_rdata), (int)R(c_d_size), (int)R(c_d_fc), (bool)R(c_d_we), (bool)R(c_d_berr)};
                mu_ring[mu_rn++ & 63] = q;
                if (q.be && !q.we && q.a == 4 && q.sz == 2) mu_four++;
                if (q.be && (q.we || q.a != 4 || q.sz != 2 || mu_four <= 20)) printf("[clock %ld, %.4f s] mu: BUS ERROR on the core's %s of $%08X, size code %d, fc %d (the instruction at $%08X)\n", k, k / CLK_HZ, q.we ? "write" : "read", q.a, q.sz, q.fc, last_pc);
                if (mu_full()) {
                    if (mu_rte) mu_acc(q, "RTE");
                    else if (mu_lo && q.a + 4 > mu_lo && q.a < mu_lo + 92) mu_acc(q, "the handler");
                    if (q.we && mu_desc.count(q.a & ~3u)) printf("  mu %ld: a descriptor is written: $%08X size code %d data $%08X (the instruction at $%08X)\n", k, q.a, q.sz, q.d, last_pc);
                }
            }
            if (R(core__DOT__evt_take) && (mu_after > 0 || R(core__DOT__rte_v)))
                printf("  mu %ld: the core takes %s between two instructions%s\n", k, R(core__DOT__tp) ? "a trace exception" : "an interrupt",
                       R(core__DOT__rte_v) ? ": RTE OF A BUS FAULT FRAME HAS NOT BEEN FOLLOWED BY AN INSTRUCTION YET, what the frame said is dropped" : "");
        }
#endif
        if (R(core__DOT__dbg_insn)) {
            uint32_t pc = R(core__DOT__dbg_pc);
            if (vec_pend) {
                vec_pend = false;
                if (pc == vec_val && k - vec_k < 400) {
                    n_exc[vec_no]++;
                    bool irq = vec_no >= 24 && vec_no <= 31;
                    if (!irq) n_ex_other++;
                    if ((!irq || ints) && (vec_no == 8 ? n_exc[8] <= 2 : n_ex_other - n_exc[8] <= exmax)) {
                        printf("[clock %ld, %.4f s] exception, vector %d ($%02X)%s: the handler is at $%08X; the instruction before it began at $%08X\n", k, k / CLK_HZ, vec_no, vec_no,
                               vec_no == 2 ? " bus error" : vec_no == 3 ? " address error" : vec_no == 4 ? " illegal instruction" : vec_no == 8 ? " privilege violation" :
                               vec_no == 10 ? " line A" : vec_no == 11 ? " line F" : vec_no >= 32 && vec_no < 48 ? " TRAP" : "", pc, last_pc);
                        insns(16); cycles(12);
                    }
#ifdef TB_MMU
                    if (mu_max && vec_no == 2) {
                        // (a long word read at address 4, ExecBase, is completed silently by the library all the time:
                        // only the first mu4=N of those are logged in full, default 1, and the others are not counted)
                        bool four = false; for (int i = 0; i < 64; i++) { MuA &q = mu_ring[i]; if (q.be && k - q.k < 600) four = !q.we && q.a == 4 && q.sz == 2; }
                        if (four && mu_four > mu_four_max) { mu_lo = 0; mu_rte = false; goto mu_done; }
                        mu_n++; mu_rte = false; mu_lo = 0xFFFFFFFFu;
                        for (int i = 0; i < 64; i++) { MuA &q = mu_ring[i]; if (q.we && k - q.k < 600 && q.a < mu_lo) mu_lo = q.a; }
                        printf("[clock %ld, %.4f s] mu: bus error %ld taken; its frame is at $%08X; the handler begins at $%08X; the instruction before began at $%08X\n", k, k / CLK_HZ, mu_n, mu_lo, pc, last_pc);
                        if (mu_full()) for (int i = 0; i < 64; i++) { MuA &q = mu_ring[(mu_rn + i) & 63]; if (q.we && k - q.k < 600 && q.a >= mu_lo && q.k) mu_acc(q, "the core"); }
                    }
                    mu_done:
                    if (mu_max && mu_after > 0 && vec_no != 2) printf("  mu %ld: exception, vector %d: its handler begins at $%08X\n", k, vec_no, pc);
#endif
                    if (!irq && vec_no != 8 && vec_no != 11 && stopex && ++n_ex_bad == stopex) stop_at = k + 2000000;
                    if (stopae && (vec_no == 2 || vec_no == 3) && stop_at < 0) stop_at = k + 3000000;
                }
            }
            if (pchit && pc == pchit && n_pchit++ < 20) printf("[clock %ld, %.4f s] pchit: an instruction begins at $%08X (the one before at $%08X)\n", k, k / CLK_HZ, pc, last_pc);
#ifdef TB_MMU
            if (mu_max && mu_n) {
                if (mu_rte) { mu_rte = false; mu_after = 6; }
                if (mu_after > 0) { mu_after--; if (mu_full()) printf("  mu %ld: behind RTE an instruction begins at $%08X\n", k, pc); }
                if (mem(pc, 2) == 0x4E73 && mu_lo) { mu_rte = true; if (mu_full()) printf("  mu %ld: RTE begins at $%08X\n", k, pc); }
            }
#endif
            n_insn++; mark_insn = n_insn; last_pc = pc; ring[ring_n++ & 63] = {k, pc};
            if (k >= tr_a && k <= tr_b) printf("%10ld  %08x\n", k, pc);
        }
        // pctrace=LO-HI (hex): while the instruction in progress began in this range, every cycle on the Amiga bus
        if (pct_hi && m.log_n != pct_seen) {
            bool in = last_pc >= pct_lo && last_pc <= pct_hi;
            if (in && !m.log.empty()) {
                auto &q = m.log.back();
                if (!pct_in) printf("[clock %ld, %.4f s] pctrace: in\n", k, k / CLK_HZ);
                if ((q.a >> 16) == 0xBF || pct_all)
                    printf("  %ld (+%ld) pc $%06X: %s $%06X %s%s $%04X %c, %d of 7M\n", k, k - pct_k, last_pc, q.we ? "W" : "R", q.a, q.uds ? "U" : "-", q.lds ? "L" : "-", q.d, q.how, q.n), pct_k = k;
            } else if (!in && pct_in) printf("[clock %ld, %.4f s] pctrace: out (the instruction at $%08X)\n", k, k / CLK_HZ, last_pc);
            pct_in = in; pct_seen = m.log_n;
        }
        if (R(reset_out) && !ro_was && bootrep) report("the RESET instruction");
        if (R(reset_out) && !ro_was) { n_resetinsn++; printf("[clock %ld, %.4f s] the RESET instruction (at $%08X)\n", k, k / CLK_HZ, last_pc); if (stopae && stop_at < 0) { insns(48); cycles(48); stop_at = k + 1000; } }
        ro_was = R(reset_out);
        if (R(halted) && !R(core_rst)) { if (++halt_n == 100) { printf("[clock %ld] the processor has HALTED; the last instruction began at $%08X\n", k, last_pc); insns(24); cycles(24); stop_at = k + 1000; } } else halt_n = 0;
        if (late_print >= 0 && m.log_n >= late_print) { printf("      the bus cycles around the acknowledge at clock %ld (the access, the acknowledge, what the handler did):\n", late_iack_k); cycles(late_cyc); late_print = -1; }
        {   // (session Q1) the rule of irq_check.h
#ifdef TB_MMU
            const bool c_req = R(c_d_req), tr_on = R(mmu_tr_on), walk = R(d_walk);
#else
            const bool c_req = R(d_req), tr_on = false, walk = false;
#endif
            chk.clock(k, c_req, tr_on, R(d_req) && !walk, R(d_we), R(d_addr), R(d_ack) || R(d_berr), R(core__DOT__evt_take) && !R(core__DOT__tp), R(core__DOT__ilv_p), R(core__DOT__dbg_insn));
        }
        m.pins(te + TCO, read_pins(top));
        if (m.boots != boots_seen) {
            boots_seen = m.boots; printf("[clock %ld, %.4f s] the RESET line went high (%d)\n", k, k / CLK_HZ, m.boots);
            exec_k = -1; last_wr_k = -1; n_romc = n_romw = n_iackc = 0;
        }
        if (!m.serial.empty()) {
            for (char c : m.serial) { if (c == '\n') { printf("serial: %s\n", serial_line.c_str()); if (!serstop.empty() && serial_line.find(serstop) != std::string::npos && stop_at < 0) stop_at = k + 20000000; serial_line.clear(); } else serial_line += c; }
            m.serial.clear();
            if (diag && serial_line.size() > 200) { printf("serial: %s\n", serial_line.c_str()); serial_line.clear(); }
        }
        if ((k & 0xFFFF) == 0 && !diag) {
            uint32_t e = execbase();
            if (e != base_was) { printf("[clock %ld, %.4f s] ExecBase is now $%08X\n", k, k / CLK_HZ, e); base_was = e; if (e && base_k < 0) base_k = k; if (e && exec_k < 0) exec_k = k; }
            if (fast_k < 0 && Z2MAP) { fast_k = k; printf("[clock %ld, %.4f s] the fast RAM board is configured: base $%X00000, map $%04X\n", k, k / CLK_HZ, (int)R(z2_base), (int)Z2MAP); }
        }
        if ((k & ((1L << prog) - 1)) == 0 && k)
            fprintf(stderr, "clock %ldM (%.2f s): instruction at $%08X, %ld instructions, ExecBase $%08X, exceptions %ld, checker errors %d/%d, INTENA $%04X INTREQ $%04X DMACON $%04X, slot lost %ld\n",
                    k >> 20, k / CLK_HZ, last_pc, n_insn, diag ? 0 : execbase(), n_ex_other, m.errors, sd.errors, m.ena(), m.req(), m.dmacon, n_lost);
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
        if (m.done && stop_at < 0) stop_at = k + 200;
        if (idlestop && k % idlestop == 0 && base_k >= 0) { if (idle_seen && n_insn - idle_n < 100000 && stop_at < 0) { printf("[clock %ld, %.4f s] idlestop: %ld instructions in the last %ld clocks\n", k, k / CLK_HZ, n_insn - idle_n, idlestop); stop_at = k; } idle_n = n_insn; idle_seen = true; }
        if (stop_at >= 0 && k >= stop_at) break;
        fflush(stdout);
    }
    if (!serial_line.empty()) printf("serial: %s\n", serial_line.c_str());
    printf("\nclocks %ld (%.3f s of the machine's time at %.2f MHz), instructions %ld, RESET instructions %ld, RESET line released %d times\n", k, k / CLK_HZ, CLK_HZ / 1e6, n_insn, n_resetinsn, m.boots);
    printf("the last instruction began at $%08X; INTENA $%04X, INTREQ $%04X, DMACON $%04X, COLOR00 $%03X, BPLCON0 $%04X, COP1LC $%04X%04X; vertical blanks %ld\n",
           last_pc, m.ena(), m.req(), m.dmacon, m.color0, m.bplcon0, m.cop1h, m.cop1l, m.n_vbl);
    if (m.done) printf("the ROM ended the run with code %d (0: pass)\n", m.done_code);
    if (shadow) printf("shadow: %zu long words written; fetches that differ: %ld stale, %ld within 40 clocks of a write; data reads that differ: %ld\n", sh.size(), sh_stale, sh_young, sh_dbad);
    printf("exceptions by vector:");
    for (int v = 0; v < 256; v++) if (n_exc[v]) printf(" %d:%ld", v, n_exc[v]);
    printf("; interrupt acknowledges %ld\n", n_iack);
    printf("interrupts: %ld taken, %ld accesses that can take a request away; decided at the end of the instruction whose such access then followed: %ld, in such an access's first clocks: %ld "
           "(clock 0: %ld, 1: %ld, 2: %ld), later inside one: %ld; acknowledges that found the lines changed by that access: %ld\n",
           chk.n_take, chk.n_acc, chk.n_pre, chk.n_win[0] + chk.n_win[1] + chk.n_win[2], chk.n_win[0], chk.n_win[1], chk.n_win[2], chk.n_bad, m.n_iack_late);
    printf("boards: fast RAM map $%04X base $%X, control board %s at $%02X0000; cfgout_n %d; the model's board behind: $%06X\n", (int)Z2MAP, (int)R(z2_base), R(io_on) ? "on" : "off", (int)R(io_base), (int)top->cfgout_n, m.xbase());
#ifdef TB_IDE
    // (with the IDE board red is the disk light as well, docs/ADAPTER_SPEC.md 15.2: the two faults themselves are printed)
    printf("red LED %d (halted or grid slipped; the pin, which also flashes for the disk, is %d); SDRAM clock wrong %ld times\n",
           (int)(R(halted) || R(slipped)), (int)top->led_r, sdclk_bad);
#else
    printf("red LED %d (halted or grid slipped); SDRAM clock wrong %ld times\n", (int)top->led_r, sdclk_bad);
#endif
    printf("cycles answered with DTACK: %ld of 4 clocks of 7M, %ld of 5, %ld of 6, %ld longer; chip bus reads %ld, of them taken after the slot's data had gone: %ld\n",
           n_len[0], n_len[1], n_len[2], n_len[3], m.n_slot_reads, n_lost);
    if (m.agnus) for (int f = 0; f < 3; f++) {
        printf("clocks from the end of an access on the Amiga bus to the next request, when that is %s:", f == 0 ? "a fetch" : f == 1 ? "the data port's" : "a queued write");
        for (int i = 0; i < 40; i++) if (ta_h[f][i]) printf(" %d%s: %ld", i, i == 39 ? " or more" : "", ta_h[f][i]);
        printf("\n");
    }
    printf("cache switch: CACR written %ld times, %ld of them with EI clear; clocks with the instruction cache off %ld, with the data cache off %ld; "
           "at the end the instruction cache is %s, the data cache is %s\n", sw_n, sw_ei0, sw_ioff, sw_doff,
           R(u_ports__DOT__ic_on) ? "on" : "off", R(u_ports__DOT__dc_on) ? "on" : "off");
    printf("interrupts and the instruction side: %ld line fills; a request rose at the core %ld times in a line fill, %ld times with the instruction cache busy otherwise, %ld times with it idle; in a fill, by its clock:", is_fills, is_fill, is_busy, is_idle);
    for (int i = 1; i < 64; i++) if (is_h[i]) printf(" %d%s: %ld", i, i == 63 ? " or more" : "", is_h[i]);
    printf("; interrupts taken, by the instruction cache's state:");
    for (int i = 0; i < 16; i++) if (is_take[i]) printf(" %d: %ld", i, is_take[i]);
    printf("\n");
    m.summary(stdout); sd.summary(stdout);
    if (bootrep) report("the end of the run");
    else if (!diag && !num("quiet", 0)) structures();
#ifdef TB_IDE
    acc_flush(); if (idelog) fclose(idelog);
    led_chk.summary(stdout);
    if (!led_chk.ok()) printf("FAIL: the disk light breaks its rules\n");
    grn_chk.summary(stdout);
    if (!grn_chk.ok()) printf("FAIL: the green light is not four flashes after the start and dark from then on\n");
    printf("IDE: flash %ld commands, %ld bytes read, %ld rule(s) broken; the loader says %d; the board is %s at $%02X0000; card %s%s\n", flash.n_cmd, flash.n_bytes, flash.errors,
           (int)R(fl_ok), R(ide_on) ? "configured" : "not configured", (int)R(ide_base), R(sdc_present) ? "there" : "not there", R(sdc_starting) ? " (starting)" : "");
    printf("IDE: accesses to the board %ld (the first at clock %ld): %ld to the registers' addresses, the ROM read %ld times at even and %ld times at odd addresses; the first register written at clock %ld\n",
           ide_n, ide_first, ide_nreg, ide_rom_even, ide_rom_odd, ide_first_w);
    printf("IDE: time: %ld accesses were not answered in their fixed number of clocks; the longest access %ld clocks; reads of the status that said BSY %ld, held %ld (%ld clocks in all, the longest hold %ld clocks); the driver's timer waits %ld; other pauses of more than 0.5 ms after a read that said BSY %ld\n",
           ide_tbad, ide_long, ide_polls, ide_held, ide_held_clk, ide_hold_max, ide_waits, ide_gaps);
    printf("IDE: interrupts: in %ld held reads a request stood on the IPL lines, for at most %ld clocks of a read; %ld of them were followed by an acknowledge before the next such read, the latest %ld clocks after the read's answer\n",
           ide_ipl_n, ide_ipl_max, ide_ipl_ack, ide_ipl_after);
    printf("IDE: the background colour became the failure screen's purple ($F0C) %ld times\n", n_purple);
    printf("IDE: card: %ld commands, %ld sectors read, %ld written (the first write at clock %ld), status read %ld times (%ld with an error), %ld rule(s) broken\n",
           card.n_cmd, card_rd, card_wr, first_wr_k, card.n_13, card.n_13bad, card.errors);
    { int i = 0; for (auto &r : runs) { if (i++ >= 400) { printf("IDE:   ... %zu runs in all\n", runs.size()); break; }
        printf("IDE:   clock %ld (%.3f s): sectors %llu to %llu %s\n", r.k, r.k / CLK_HZ, (unsigned long long)r.a, (unsigned long long)r.b, r.w ? "written" : "read"); } }
    for (auto &x : standin) { memset(&card_mem[x.first], 0, 512); memcpy(&card_mem[x.first], "MAPROMKS", 8); for (int i = 0; i < 4; i++) card_mem[x.first + 8 + i] = (uint8_t)(x.second >> (24 - 8 * i)); }
    if (kv.count("cardout")) { FILE *f = fopen(kv["cardout"].c_str(), "wb"); if (f) { fwrite(card_mem.data(), 1, card_mem.size(), f); fclose(f); } }
#endif
    if (kv.count("dump")) {
        auto wr = [&](const char *ext, uint32_t a, uint32_t n) { FILE *f = fopen((kv["dump"] + ext).c_str(), "wb"); if (!f) return; for (uint32_t i = 0; i < n; i++) fputc(mem8(a + i), f); fclose(f); };
        wr(".chip", 0, m.chip_size);
        if (Z2MAP) { int b = 0; while (!(Z2MAP >> b & 1)) b++; int n = 0; for (int i = 0; i < 16; i++) n += Z2MAP >> i & 1; wr(".z2", (uint32_t)b << 20, (uint32_t)n << 20); }
        wr(".hi", 0x08000000, 0x1000000);
    }
    delete top;
    return 0;
}
