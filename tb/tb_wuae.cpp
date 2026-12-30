// Runs WinUAE cputest data (data format version 24, 68020 sets) against cr68020.
//
//   tb_wuae SETDIR INSTR [-w N] [-f N] [-d N] [-n N] [-o K] [-v] [-u]
//
//   SETDIR  a test set, for example ~/Devel/m68k-ref/cputest-data/68020/2_BASIC
//           (holds tmem.dat, lmem.dat and one directory per instruction)
//   INSTR   the instruction directory, for example ADD.B
//   -w N    0 to N random wait states on both ports
//   -f N    print details of the first N failures (default 5)
//   -d N    decode only: print the first N tests of the stream and run nothing
//   -n N    stop after N executed rounds
//   -o K    run only round number K (the rounds before it are decoded, not run)
//   -v      print every instruction boundary of the rounds that are run
//   -u      also count a difference in a condition code the data marks as undefined as a failure
//
// This reader was written from scratch for this project.  The data format was
// learned from WinUAE's cputest sources, read as documentation (docs/LOG.md says
// which files); no WinUAE code is in this file.  tests/WINUAE.md describes the
// format in this project's words and how a round is run and compared.
//
// How a round is run: the core is reset, its registers are loaded through the
// hierarchy (as tb_ref does), and it executes from the round's start address.  The
// vector table (VBR) is in a bench region: every vector points to its own two-NOP
// stub, and the round ends when the core dispatches the second NOP of a stub.  The
// trace vector points to "NOP; RTE"; the bench notes the first trace frame and lets
// the core return, as the original 68k runner's trace handler does.
#include "Vcr68020.h"
#include "Vcr68020___024root.h"
#include "verilated.h"
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <cstdint>
#include <string>
#include <vector>
#include <map>

typedef uint8_t u8; typedef uint16_t u16; typedef uint32_t u32; typedef uint64_t u64;

// ---- item codes of the stream (tests/WINUAE.md) ------------------------------
enum { I_SSP = 16, I_MSP = 17, I_SR = 18, I_PC = 19, I_EDATA = 23, I_CYCLES = 25, I_ENDPC = 26,
       I_BRANCHTARGET = 27, I_SRCADDR = 28, I_DSTADDR = 29, I_MEMWRITE = 30, I_MEMWRITES = 31 };
enum { E_END = 0x80, E_FINISH = 0xFF, E_INIT = 0xC0, E_SKIP = 0xC1, E_OVERRIDE = 0xD0, E_BRANCHED = 0x40 };
static const u32 W_NOP = 0x2048, W_ILLEGAL = 0x4AFC;      // MOVEA.L A0,A0 and ILLEGAL follow every test instruction

// ---- header -------------------------------------------------------------------
static u32 tmem_addr, tmem_size, opcode_addr, low_start, low_end, ustack, sstack, exc_vectors;
static int cpu_lvl, irq_mode, min_imask, init_imask;
static char inst_name[17];

// ---- memory ---------------------------------------------------------------------
static const u32 EXTRA = 1024;                              // the generator allows this much past the test memory
static const u32 BENCH = 0x00F00000u, BENCH_SIZE = 0x1000;  // vector table, stubs
static const u32 STUBS = BENCH + 0x400, TRSTUB = BENCH + 0x900;
static std::vector<u8> lowm, tmem, benchm;
static bool oob;
static u8 *mp(u32 a) {
    if (a - tmem_addr < tmem_size + EXTRA) return &tmem[a - tmem_addr];
    if (a < 0x8000) return &lowm[a];
    if (a - BENCH < BENCH_SIZE) return &benchm[a - BENCH];
    return nullptr;
}
static u8 rd8(u32 a) { u8 *p = mp(a); if (!p) { oob = true; return 0; } return *p; }
static u32 rdn(u32 a, int n) { u32 v = 0; for (int i = 0; i < n; i++) v = (v << 8) | rd8(a + i); return v; }
static void wrn(u32 a, int n, u32 v) { for (int i = 0; i < n; i++) { u8 *p = mp(a + i); if (p) *p = v >> (8 * (n - 1 - i)); } }
// may the generator's tests read and write here: low memory or test memory
static bool valid_rw(u32 a) { return (a >= low_start && a < low_end && low_start != 0xFFFFFFFFu) || (a - tmem_addr < tmem_size); }

struct Undo { u32 a; u8 old; };
static std::vector<Undo> undo;                              // bytes the core wrote, with what was there
static void core_wr(u32 a, int n, u32 v) {
    for (int i = 0; i < n; i++) {
        u32 x = a + i; u8 *p = mp(x);
        if (!p || x - BENCH < BENCH_SIZE) { oob = true; continue; }
        undo.push_back({x, *p}); *p = v >> (8 * (n - 1 - i));
    }
}

static std::vector<u8> load(const std::string &path, bool must = true) {
    std::vector<u8> v; FILE *f = fopen(path.c_str(), "rb");
    if (!f) { if (must) { perror(path.c_str()); exit(2); } return v; }
    fseek(f, 0, SEEK_END); long n = ftell(f); fseek(f, 0, SEEK_SET);
    v.resize(n); if (n && fread(v.data(), 1, n, f) != (size_t)n) { perror(path.c_str()); exit(2); }
    fclose(f); return v;
}
static u32 g32(const u8 *p) { return ((u32)p[0] << 24) | (p[1] << 16) | (p[2] << 8) | p[3]; }

// ---- the core -------------------------------------------------------------------
#define R(x) top->rootp->cr68020__DOT__##x
static Vcr68020 *top;
static void set_reg(int i, u32 v) {
    R(rfa_h)[i] = R(rfb_h)[i] = v >> 16;
    R(rfa_m)[i] = R(rfb_m)[i] = (v >> 8) & 0xFF;
    R(rfa_l)[i] = R(rfb_l)[i] = v & 0xFF; R(rfc_l)[i] = v & 0x3F;
}
static u32 get_reg(int i) { return ((u32)R(rfa_h)[i] << 16) | ((u32)R(rfa_m)[i] << 8) | R(rfa_l)[i]; }
enum { RF_ISP = 16, RF_MSP = 17, RF_VBR = 18, RF_CAAR = 19, RF_USP = 28 };

// the floating-point items (tests/WINUAE.md): FP0 to FP7 as they are in memory without the empty word, then FPIAR, FPSR, FPCR
struct Fp { u8 b[10]; bool operator!=(const Fp &o) const { return memcmp(b, o.b, 10); } };
struct Regs { u32 r[16], ssp, msp, pc, sr, endpc, srcaddr, dstaddr, branchtarget; u8 btmode; Fp fp[8]; u32 fpc[3]; };
struct Out {
    int vec = -1;                    // vector whose stub ended the round; -1 timeout, -2 halted, -3 stopped
    u32 r[16], sr = 0, pc = 0, fw = 0, faddr = 0, fsp = 0, hsr = 0;
    int tracecnt = 0; u32 tsr = 0, tpc = 0, tfw = 0, taddr = 0;
    int clocks = 0;
    Fp fp[8]; u32 fpc[3] = {0, 0, 0};
};
static int waits = 0; static bool verbose = false;
static u32 rng_state = 1;
static u32 rnd() { rng_state ^= rng_state << 13; rng_state ^= rng_state >> 17; rng_state ^= rng_state << 5; return rng_state; }

#ifdef FPU
#define RF(x) top->rootp->cr68020__DOT__u_fpu__DOT__##x
// A register of the unit's own file: sign, exponent of 17 bits, mantissa of 72 (docs/FPU_ARCH.md 10)
static void set_fp(int i, const Fp &v) {
    u64 m = 0; for (int k = 2; k < 10; k++) m = m << 8 | v.b[k];
    u32 e = (v.b[0] & 0x7F) << 8 | v.b[1];
    RF(rf)[i][0] = (u32)(m << 8); RF(rf)[i][1] = (u32)(m >> 24); RF(rf)[i][2] = (u32)(m >> 56) | e << 8 | (u32)(v.b[0] >> 7) << 25; RF(rf)[i][3] = 0;
}
static Fp get_fp(int i) {
    u64 m = (u64)RF(rf)[i][0] >> 8 | (u64)RF(rf)[i][1] << 24 | (u64)(RF(rf)[i][2] & 0xFF) << 56; u32 e = RF(rf)[i][2] >> 8 & 0x7FFF;
    Fp v; v.b[0] = e >> 8 | (RF(rf)[i][2] >> 25 & 1) << 7; v.b[1] = e; for (int k = 0; k < 8; k++) v.b[2 + k] = m >> (56 - 8 * k);
    return v;
}
#endif
#ifdef FPU
static const int MAXCYC = 60000;
#else
static const int MAXCYC = 8000;
#endif
static Out run_core(const Regs &t, int ipl) {
    Out o;
    bool i_act = false; u32 i_cur = 0; int i_left = 0; bool d_act = false; int d_left = 0;
    int rst_reads = 0; bool loaded = false, done = false, fp_loaded = false; (void)fp_loaded; int stop_clocks = 0;
    top->rst = 1; top->ipl = 0; top->i_ack = 0; top->d_ack = 0; top->i_berr = 0; top->d_berr = 0; top->d_avec = 0;
    for (int c = 0; c < 3; c++) { top->clk = 0; top->eval(); top->clk = 1; top->eval(); }
    top->rst = 0;
    int cyc = 0;
    for (; cyc < MAXCYC && !done; cyc++) {
        bool iack = i_act && i_left == 0;
#ifdef FPU
        // (the unit loads its registers after a reset; the first instruction waits until that is over and the round's are there)
        if (loaded && !fp_loaded) {
            iack = false;
            if (!RF(busy)) {
                for (int i = 0; i < 8; i++) set_fp(i, t.fp[i]);
                RF(fpiar) = t.fpc[0]; RF(fpsr) = t.fpc[1] >> 3; RF(fpcr) = t.fpc[2] >> 4; RF(null_st) = 0; fp_loaded = true;
            }
        }
#endif
        top->i_ack = iack; top->i_rdata = iack ? rdn(i_cur, 4) : 0xDEADBEEF;
        bool dack = d_act && d_left == 0 && top->d_req;
        top->d_ack = dack;
        int sz = top->d_size == 0 ? 1 : top->d_size == 1 ? 2 : top->d_size == 3 ? 3 : 4;
        // interrupt acknowledge (CPU space): autovector, as on the Amiga
        bool iackc = dack && top->d_fc == 7 && !top->d_we && (top->d_addr >> 4) == 0x0FFFFFFFu;
        top->d_avec = iackc;
        if (dack && !top->d_we) {
            if (rst_reads < 2) { top->d_rdata = rst_reads == 0 ? t.ssp : t.pc; rst_reads++; }
            else if (top->d_fc == 7) top->d_rdata = 0xDEADBEEF;
            else top->d_rdata = rdn(top->d_addr, sz) | (sz == 4 ? 0 : sz == 3 ? 0xAB000000u : sz == 2 ? 0xABCD0000u : 0xABCDEF00u);
        } else top->d_rdata = 0xDEADBEEF;
        if (dack && top->d_we) core_wr(top->d_addr, sz, top->d_wdata);
        top->ipl = loaded ? ipl : 0;
        top->clk = 0; top->eval();
        if (iack) i_act = false;
        if (top->i_req) {
            u32 a = (u32)top->i_addr << 2;
            if (!i_act || a != i_cur) { i_act = true; i_cur = a; i_left = waits ? rnd() % (waits + 1) : 0; }
            else if (i_left > 0) i_left--;
            if (iack) { i_act = true; i_cur = a; i_left = waits ? rnd() % (waits + 1) : 0; }
        } else i_act = false;
        if (dack || !top->d_req) d_act = false;
        else if (!d_act) { d_act = true; d_left = waits ? rnd() % (waits + 1) : 0; }
        else if (d_left > 0) d_left--;
        top->clk = 1; top->eval();
        if (!loaded && R(fen)) {
            for (int i = 0; i < 15; i++) set_reg(i, t.r[i]);
            set_reg(RF_USP, t.r[15]); set_reg(RF_ISP, t.ssp); set_reg(RF_MSP, t.msp);
            set_reg(RF_VBR, BENCH); set_reg(RF_CAAR, 0);
            u32 sr = t.sr;
            R(sr_t1) = (sr >> 15) & 1; R(sr_t0) = (sr >> 14) & 1; R(sr_s) = (sr >> 13) & 1; R(sr_u) = !((sr >> 13) & 1); R(sr_m) = (sr >> 12) & 1;
            R(sr_i) = (sr >> 8) & 7;
            R(cc_x) = (sr >> 4) & 1; R(cc_n) = (sr >> 3) & 1; R(cc_z) = (sr >> 2) & 1; R(cc_v) = (sr >> 1) & 1; R(cc_c) = sr & 1;
            R(zn_pend) = 0;
            R(sfc) = 5; R(dfc) = 5; R(cacr) = 1;
            R(bfm) = 0;     // the bench stands in for the start of the reset handler's first instruction
            loaded = true;
        }
        if (top->halted) { o.vec = -2; done = true; }
        if (top->dbg_insn && loaded) {
            u32 pc = top->dbg_pc;
            if (verbose) printf("     %5d insn %08x %04x sr=%04x\n", cyc, pc, rdn(pc, 2), (unsigned)R(sr_now));
            if (pc - BENCH < BENCH_SIZE) {
                // a write that exception processing started may still be on the port
                bool pend = top->d_req && top->d_we;
                u32 pa = top->d_addr, pv = top->d_wdata; int ps = top->d_size == 0 ? 1 : top->d_size == 1 ? 2 : top->d_size == 3 ? 3 : 4;
                auto rdp = [&](u32 a, int n) {
                    u32 v = 0;
                    for (int i = 0; i < n; i++) {
                        u32 x = a + i; u8 b = rd8(x);
                        if (pend && x - pa < (u32)ps) b = pv >> (8 * (ps - 1 - (x - pa)));
                        v = (v << 8) | b;
                    }
                    return v;
                };
                u32 sp = get_reg(R(sr_m) ? RF_MSP : RF_ISP);
                if (pc == TRSTUB + 2) {
                    if (o.tracecnt++ == 0) { o.tsr = rdp(sp, 2); o.tpc = rdp(sp + 2, 4); o.tfw = rdp(sp + 6, 2); o.taddr = rdp(sp + 8, 4); }
                } else if (pc >= STUBS && pc < TRSTUB && (pc & 3) == 2) {
                    o.vec = (pc - STUBS) >> 2; done = true;
                    if (pend) core_wr(pa, ps, pv);
                    o.fsp = sp; o.sr = rdn(sp, 2); o.pc = rdn(sp + 2, 4); o.fw = rdn(sp + 6, 2); o.faddr = rdn(sp + 8, 4);
                    o.hsr = R(sr_now);
                }
            }
        }
        if (loaded && R(stopped) && R(idle)) { if (++stop_clocks == 60) { o.vec = -3; done = true; } } else stop_clocks = 0;
    }
    for (int i = 0; i < 15; i++) o.r[i] = get_reg(i);
    o.r[15] = get_reg(RF_USP);
    o.clocks = cyc;
#ifdef FPU
    for (int i = 0; i < 8; i++) o.fp[i] = get_fp(i);
    o.fpc[0] = RF(fpiar); o.fpc[1] = (u32)RF(fpsr) << 3; o.fpc[2] = (u32)RF(fpcr) << 4;
#endif
    return o;
}

// ---- the stream -----------------------------------------------------------------
static bool dump = false;
static void fail_fmt(const char *what, const u8 *p) { fprintf(stderr, "%s: stream error: %s (byte %02x)\n", inst_name, what, *p); exit(3); }

// a register item: the low byte, the low word or the whole long word is replaced
static const u8 *get_value(const u8 *p, u32 &v) {
    u8 k = *p++;
    switch (k & 0x60) {
        case 0x00: v = (v & 0xFFFFFF00u) | p[0]; return p + 1;
        case 0x20: v = (v & 0xFFFF0000u) | (p[0] << 8) | p[1]; return p + 2;
        case 0x40: v = g32(p); return p + 4;
    }
    fail_fmt("floating-point item", p - 1); return p;
}
// a floating-point register: all ten bytes ($FF), or so many of the first (high digit) and of the last bytes (low digit; the last one comes first)
static const u8 *get_fpreg(const u8 *p, Fp &v) {
    u8 k = p[1]; p += 2; int a = k == 0xFF ? 10 : k >> 4, b = k == 0xFF ? 0 : k & 15;
    for (int i = 0; i < a; i++) v.b[i] = *p++;
    for (int i = 9; i >= 10 - b; i--) v.b[i] = *p++;
    return p;
}
static bool is_fpreg(u8 k) { return (k & 0xF8) == 0x60; }
// an address item: a signed byte or word added to the value, or an absolute word or long
static const u8 *get_rel(const u8 *p, u32 &v) {
    u8 k = *p++;
    switch (k & 0x60) {
        case 0x60: v += (int8_t)p[0]; return p + 1;
        case 0x00: v += (int16_t)((p[0] << 8) | p[1]); return p + 2;
        case 0x20: v = (u32)(int32_t)(int16_t)((p[0] << 8) | p[1]); return p + 2;
        default:   v = g32(p); return p + 4;
    }
}
static const u8 *get_rel_or_same(const u8 *p, u32 &v) { if (*p == E_INIT) return p + 1; return get_rel(p, v); }

struct MemW { u32 addr, oldv, newv; int size; };
// a memory write item: the address, then the old and the new value
static const u8 *get_memwrite(const u8 *p, MemW &m) {
    u8 k = *p++;
    switch (k & 0x60) {
        case 0x20: m.addr = (u32)(int32_t)(int16_t)((p[0] << 8) | p[1]); p += 2; break;
        case 0x40: m.addr = g32(p); p += 4; break;
        case 0x00: m.addr = opcode_addr + (int16_t)((p[0] << 8) | p[1]); p += 2; break;
        default: fail_fmt("memory write address", p - 1);
    }
    if ((*p & 31) != I_MEMWRITE) fail_fmt("memory write value", p);
    m.size = 1 << ((*p >> 5) & 3);
    m.oldv = 0; m.newv = 0;
    p = get_value(p, m.oldv); p = get_value(p, m.newv);
    return p;
}
static std::vector<MemW> setup_writes;                      // undone at the end of the test

static const u8 *get_init_item(const u8 *p, Regs &r) {
    u8 k = *p; int mode = k & 31;
    if (k & 0x80) fail_fmt("end marker inside the set-up items", p);
    if (is_fpreg(k)) return get_fpreg(p, r.fp[k & 7]);
    if (mode >= 20 && mode <= 22) return get_value(p, r.fpc[mode - 20]);
    if (mode < 16) { p = get_value(p, r.r[mode]); if (dump) printf("  set %c%d=%08x\n", mode < 8 ? 'D' : 'A', mode & 7, r.r[mode]); return p; }
    switch (mode) {
        case I_SRCADDR: return get_value(p, r.srcaddr);
        case I_DSTADDR: return get_value(p, r.dstaddr);
        case I_ENDPC:   p = get_value(p, r.endpc); if (dump) printf("  end pc=%08x\n", r.endpc); return p;
        case I_PC:      p = get_value(p, r.pc); if (dump) printf("  start pc=%08x\n", r.pc); return p;
        case I_SR:      return get_value(p, r.sr);
        case I_CYCLES:  { u32 x = 0; return get_value(p, x); }
        case I_BRANCHTARGET: p = get_value(p, r.branchtarget); r.btmode = *p++;
                        if (dump) printf("  branch target=%08x mode %d\n", r.branchtarget, r.btmode); return p;
        case I_EDATA:   return p + 3;
        case I_MEMWRITE: {
            MemW m; p = get_memwrite(p, m);
            wrn(m.addr, m.size, m.newv); setup_writes.push_back(m);
            if (dump) printf("  set-up write [%08x].%d = %0*x (was %0*x)\n", m.addr, m.size, m.size * 2, m.newv, m.size * 2, m.oldv);
            return p;
        }
        case I_MEMWRITES: {
            if ((k & 0x60) == 0x60) {                       // opcode bytes: offset from the opcode memory, count, bytes
                p++; u32 off, len;
                if (*p == 0xFF) { off = p[1]; len = p[2] ? p[2] : 256; p += 3; }
                else { off = *p >> 5; len = *p & 31; if (!len) len = 32; p++; }
                for (u32 i = 0; i < len; i++) wrn(opcode_addr + off + i, 1, p[i]);
                if (dump) { printf("  opcode bytes at +%u:", off); for (u32 i = 0; i < len; i++) printf(" %02x", p[i]); printf("\n"); }
                return p + len;
            }
            MemW m; p = get_memwrite(p, m); wrn(m.addr, m.size, m.newv); return p;
        }
    }
    fail_fmt("unknown set-up item", p); return p;
}

// what the data expects of an exception
struct ExcExp { int extra = 0, g2w1 = 0; u32 tsr = 0, tpc = 0, pc = 0, fw = 0, addr = 0; int len = 0; bool valid = false; };
static ExcExp last_exc;

// ---- statistics -----------------------------------------------------------------
enum { F_REG, F_SR, F_PC, F_MEM, F_EXC, F_FRAME, F_FMTAB, F_TRACE, F_TIMEOUT, F_HALT, F_STOP, F_OOB, F_FP, F_FPSR, F_FPCR, F_FPIAR, F_N };
static const char *FN[F_N] = {"reg", "sr", "pc", "mem", "exc", "frame", "frame-a/b", "trace", "timeout", "halted", "stopped", "outside", "fp-reg", "fpsr", "fpcr", "fpiar"};
static long n_rounds = 0, n_run = 0, n_fail = 0, n_skip = 0, n_undef = 0, n_tests = 0, n_cat[F_N], n_expexc[64], n_trace = 0;
static unsigned long long n_clocks = 0;
static int show = 5; static bool strict_undef = false;

static const u8 *check_round(const u8 *p, const Regs &start, Regs &last, const Out &o, int extra_pc, int ipl, bool ran) {
    std::vector<MemW> mw;
    int exc = 0; bool branched = false;
    for (;;) {
        u8 k = *p; int mode = k & 31;
        if (k & 0x80) { exc = k & 63; branched = k & E_BRANCHED; p++; break; }
        if (is_fpreg(k)) p = get_fpreg(p, last.fp[k & 7]);
        else if (mode >= 20 && mode <= 22) p = get_value(p, last.fpc[mode - 20]);
        else if (mode < 16) p = get_value(p, last.r[mode]);
        else if (mode == I_SR) p = get_value(p, last.sr);
        else if (mode == I_PC) p = get_rel(p, last.pc);
        else if (mode == I_CYCLES) { u32 x = 0; p = get_value(p, x); }
        else if (mode == I_MEMWRITE) { MemW m; p = get_memwrite(p, m); mw.push_back(m); }
        else fail_fmt("unknown result item", p);
    }
    ExcExp e;
    if (exc) {
        const u8 *op = p; u8 len = *p++;
        if (len == 0xFF) { e = last_exc; if (!e.valid) fail_fmt("repeated exception without a first one", p - 1); }
        else if (len) {
            e.extra = *p++;
            if (e.extra & 0x40) { e.g2w1 = *p++; e.extra &= ~0x40; }
            if ((e.extra & 0x3F) == 9) {
                if (e.extra & 0x80) { e.tsr = (p[0] << 8) | p[1]; p += 2; e.tpc = opcode_addr; p = get_rel_or_same(p, e.tpc); }
            } else if (e.extra) fail_fmt("unknown extra exception", p - 1);
            if (exc != 1) {
                e.pc = opcode_addr; p = get_rel_or_same(p, e.pc);
                e.fw = (p[0] << 8) | p[1]; p += 2;
                switch (e.fw >> 12) {
                    case 0: e.len = 8; break;
                    case 2: e.addr = opcode_addr; p = get_rel_or_same(p, e.addr); e.len = 12; if (exc == 11) p++; break;
                    case 10: case 11: e.len = 8; break;
                    default: fail_fmt("unknown frame format", p - 2);
                }
            }
            if (p != op + 1 + len) fail_fmt("exception data length", op);
            e.valid = true; last_exc = e;
        }
    }
    if (dump) {
        printf("    expect:");
        for (int i = 0; i < 16; i++) if (last.r[i] != start.r[i]) printf(" %c%d=%08x", i < 8 ? 'D' : 'A', i & 7, last.r[i]);
        printf(" sr=%04x", last.sr & 0xFFFF);
        if (last.sr >> 16) printf(" (undefined %02x)", last.sr >> 16);
        printf(" pc=%08x", last.pc + extra_pc);
        for (int i = 0; i < 8; i++) if (last.fp[i] != start.fp[i]) { printf(" FP%d=", i); for (int k = 0; k < 10; k++) printf("%02x", last.fp[i].b[k]); }
        printf(" FPIAR=%08x FPSR=%08x FPCR=%08x", last.fpc[0], last.fpc[1], last.fpc[2]);
        for (auto &m : mw) printf(" [%08x].%d=%0*x(was %0*x)", m.addr, m.size, m.size * 2, m.newv, m.size * 2, m.oldv);
        if (exc) {
            printf(" exception %d", exc);
            if (exc != 1) { printf(" frame pc=%08x word=%04x", e.pc, e.fw); if ((e.fw >> 12) == 2) printf(" addr=%08x", e.addr); }
            if ((e.extra & 0x3F) == 9) { if (e.extra & 0x80) printf(" trace sr=%04x pc=%08x", e.tsr, e.tpc); else printf(" trace stacked on it"); }
            if (e.g2w1) printf(" (in place of exception %d)", e.g2w1);
        }
        printf("%s\n", branched ? " branched" : "");
    }
    if (!ran) return p;

    n_run++; n_clocks += o.clocks; n_expexc[exc]++;
    if ((e.extra & 0x3F) == 9 || exc == 9) n_trace++;
    std::string why; char buf[400]; unsigned cat = 0; bool undef_only = false;
    auto F = [&](int c) { cat |= 1u << c; };
    if (o.vec == -1) { F(F_TIMEOUT); why += " timeout"; }
    else if (o.vec == -2) { F(F_HALT); why += " halted"; }
    else if (o.vec == -3) { F(F_STOP); why += " stopped"; }
    else {
        // registers; A7 is the user stack pointer
        for (int i = 0; i < 16; i++) if (o.r[i] != last.r[i]) {
            F(F_REG); snprintf(buf, sizeof buf, " %c%d=%08x(exp %08x)", i < 8 ? 'D' : 'A', i & 7, o.r[i], last.r[i]); why += buf;
        }
#ifdef FPU
        for (int i = 0; i < 8; i++) if (o.fp[i] != last.fp[i]) {
            F(F_FP); auto hex = [&](const Fp &v) { std::string h; char c[3]; for (int k = 0; k < 10; k++) { snprintf(c, 3, "%02x", v.b[k]); h += c; } return h; };
            why += " FP" + std::to_string(i) + "=" + hex(o.fp[i]) + "(exp " + hex(last.fp[i]) + ")";
        }
        static const char *CN[3] = {"FPIAR", "FPSR", "FPCR"}; static const int CF[3] = {F_FPIAR, F_FPSR, F_FPCR};
        for (int i = 0; i < 3; i++) if (o.fpc[i] != last.fpc[i]) {
            F(CF[i]); snprintf(buf, sizeof buf, " %s=%08x(exp %08x)", CN[i], o.fpc[i], last.fpc[i]); why += buf;
        }
#endif
        // which exception ended the round.  A trace exception alone is followed by the ILLEGAL's.
        bool trace_only = exc == 9;
        int want_vec = (exc < 2 || trace_only) ? 4 : exc;
        if (o.vec != want_vec) { F(F_EXC); snprintf(buf, sizeof buf, " exception=%d(exp %d) frame %04x %08x %04x", o.vec, exc, o.sr, o.pc, o.fw); why += buf; }
        if (trace_only && o.tracecnt == 0) { F(F_TRACE); why += " no-trace-exception"; }
        // Odd vectors with trace.  The data's generator records the trace exception and goes on to
        // the ILLEGAL, whose odd vector then gives the address error (stacked PC $10).  A processor
        // cannot do that: the trace exception's own vector is odd, so the address error comes
        // there (stacked PC $24, 4 x vector 9) with the trace frame (format $2, vector offset
        // $024) under the address error's 92-byte frame.  That is what is accepted here, and the
        // trace frame's SR and PC are compared with the data's.
        bool odd_tr = exc_vectors && exc == 3 && (e.extra & 0x3F) == 9 && e.pc == 0x10 && o.vec == 3
                      && o.pc == 0x24 && o.tracecnt == 0 && rdn(o.fsp + 92 + 6, 2) == 0x2024;
        // the frame that describes the result: the first trace frame for a trace alone
        u32 fsr = trace_only ? o.tsr : o.sr, fpc = trace_only ? o.tpc : o.pc, ffw = trace_only ? o.tfw : o.fw, fad = trace_only ? o.taddr : o.faddr;
        if (!(trace_only && o.tracecnt == 0)) {
            u32 undef = last.sr >> 16, d = (fsr ^ last.sr) & 0xFFFF;
            if (d & ~undef) { F(F_SR); snprintf(buf, sizeof buf, " sr=%04x(exp %04x)", fsr, last.sr & 0xFFFF); why += buf; }
            else if (d) { undef_only = true; snprintf(buf, sizeof buf, " undefined-ccr=%02x(data %02x, mask %02x)", fsr & 0xFF, last.sr & 0xFF, undef); why += buf; }
            if (exc < 2) {
                if (o.vec == 4 && fpc != last.pc + extra_pc) { F(F_PC); snprintf(buf, sizeof buf, " pc=%08x(exp %08x)", fpc, last.pc + extra_pc); why += buf; }
            } else if (o.vec == want_vec) {
                if (fpc != (odd_tr ? 0x24u : e.pc)) { F(F_FRAME); snprintf(buf, sizeof buf, " frame-pc=%08x(exp %08x)", fpc, e.pc); why += buf; }
                if (ffw != e.fw) {
                    bool ab = ((ffw ^ e.fw) & 0x0FFF) == 0 && (ffw >> 12) >= 10 && (e.fw >> 12) >= 10;
                    F(ab ? F_FMTAB : F_FRAME); snprintf(buf, sizeof buf, " frame-word=%04x(exp %04x)", ffw, e.fw); why += buf;
                } else if ((e.fw >> 12) == 2 && fad != e.addr) { F(F_FRAME); snprintf(buf, sizeof buf, " frame-addr=%08x(exp %08x)", fad, e.addr); why += buf; }
            }
        }
        if (!(o.hsr & 0x2000)) { F(F_SR); why += " handler-not-supervisor"; }
        // with odd vectors the trace handler never runs: the trace frame is the one found above
        Out o2 = o;
        if (odd_tr) { o2.tracecnt = 1; o2.tsr = rdn(o.fsp + 92, 2); o2.tpc = rdn(o.fsp + 94, 4); }
        // trace exceptions besides the one that ended the round
        if (exc && !trace_only) {
            if ((e.extra & 0x3F) == 9) {
                if (o2.tracecnt == 0) { F(F_TRACE); why += " no-trace-exception"; }
                else if (e.extra & 0x80) {
                    u32 undef = last.sr >> 16;
                    if (((o2.tsr ^ e.tsr) & 0xFFFF & ~undef) || o2.tpc != e.tpc) { F(F_TRACE); snprintf(buf, sizeof buf, " trace=%04x %08x(exp %04x %08x)", o2.tsr, o2.tpc, e.tsr, e.tpc); why += buf; }
                } else {
                    // stacked on the exception: taken before the handler's first instruction
                    u32 h = rdn(BENCH + 4 * exc, 4);
                    if (!(o2.tsr & 0x2000) || ((o2.tsr ^ o.sr) & 0x1FFF) || o2.tpc != h) { F(F_TRACE); snprintf(buf, sizeof buf, " stacked-trace=%04x %08x(exp %04x %08x)", o2.tsr, o2.tpc, (o.sr & 0x3FFF) | 0x2000, h); why += buf; }
                }
            } else if (o2.tracecnt) { F(F_TRACE); snprintf(buf, sizeof buf, " unexpected-trace=%04x %08x", o2.tsr, o2.tpc); why += buf; }
        } else if (!exc && o2.tracecnt) { F(F_TRACE); snprintf(buf, sizeof buf, " unexpected-trace=%04x %08x", o2.tsr, o2.tpc); why += buf; }
        // memory: the data lists the writes latest first, each with the value before it
        int shown = 0;
        for (auto &m : mw) {
            u32 got = rdn(m.addr, m.size);
            if (got != m.newv) { F(F_MEM); if (shown++ < 4) { snprintf(buf, sizeof buf, " [%08x].%d=%0*x(exp %0*x)", m.addr, m.size, m.size * 2, got, m.size * 2, m.newv); why += buf; } }
            wrn(m.addr, m.size, m.oldv);
        }
        // nothing else may have changed, apart from the exception frames on the supervisor stacks
        for (auto &u : undo) if (!(u.a - (sstack - 1024) < 1024)) {
            u8 now = rd8(u.a);
            bool first = true; for (auto &v : undo) { if (&v == &u) break; if (v.a == u.a) { first = false; break; } }
            // (a byte the data lists a write for was compared above; the data's "value before" is the
            // generator's memory, which can hold end words of an earlier test where the bench's does not)
            for (auto &m : mw) if (u.a - m.addr < (u32)m.size) first = false;
            if (first && now != u.old) { F(F_MEM); if (shown++ < 4) { snprintf(buf, sizeof buf, " [%08x]=%02x(exp unchanged %02x)", u.a, now, u.old); why += buf; } }
        }
        if (oob) { F(F_OOB); why += " access-outside-test-memory"; }
    }
    if (undef_only && !cat) { n_undef++; if (strict_undef) F(F_SR); }
    if (cat) {
        n_fail++;
        for (int c = 0; c < F_N; c++) if (cat & (1u << c)) n_cat[c]++;
    }
    if ((cat || (undef_only && verbose)) && (n_fail <= show || verbose)) {
        printf("%s %s round %ld (test %ld):", cat ? "FAIL" : "NOTE", inst_name, n_rounds, n_tests);
        for (u32 a = start.pc; a < start.endpc && a < start.pc + 24; a += 2) printf(" %04x", rdn(a, 2));
        printf(" | pc=%08x sr=%04x ipl=%d", start.pc, start.sr & 0xFFFF, ipl);
        for (int i = 0; i < 16; i++) printf(" %c%d=%08x", i < 8 ? 'D' : 'A', i & 7, start.r[i]);
#ifdef FPU
        for (int i = 0; i < 8; i++) { printf(" FP%d=", i); for (int k = 0; k < 10; k++) printf("%02x", start.fp[i].b[k]); }
        printf(" FPSR=%08x FPCR=%08x", start.fpc[1], start.fpc[2]);
#endif
        printf("\n   ->%s\n", why.c_str());
    }
    return p;
}

// one chunk of data: tests until the end marker
static long only = -1, maxrun = -1; static int dump_n = 0;
static void run_chunk(const u8 *p) {
    Regs cur; memset(&cur, 0, sizeof cur);
    cur.fpc[0] = 0xFFFFFFFFu;                // (the data's FPIAR before the first load)
    cur.sr = min_imask << 8; cur.srcaddr = cur.dstaddr = cur.branchtarget = 0xFFFFFFFFu;
    u32 startpc = opcode_addr, endpc = opcode_addr;
    // the round's byte is the number of the Amiga interrupt request bit the original runner sets
    // (bits 0-2 are level 1, 3 level 2, 4-6 level 3, 7-10 level 4, 11-12 level 5, 13-14 level 6;
    // 15 requests nothing)
    static const int irq_level[16] = {1, 1, 1, 2, 3, 3, 3, 4, 4, 4, 4, 5, 5, 6, 6, 0};
    for (;;) {
        if (maxrun >= 0 && n_run >= maxrun) return;
        if (dump && n_tests >= dump_n) return;
        cur.endpc = endpc; cur.pc = startpc;
        if (dump) printf("test %ld\n", n_tests);
        while (*p != E_INIT && *p != E_FINISH) p = get_init_item(p, cur);
        if (*p == E_FINISH) break;
        p++; n_tests++;
        int stackcopy = 0;
        for (int i = 0; i < 32; i += 2) { if (!valid_rw(cur.r[15] + i)) break; stackcopy += 2; }
        startpc = cur.pc; endpc = cur.endpc;
        Regs last = cur;
        u32 endwords = (W_NOP << 16) | W_ILLEGAL;
        int endsize = valid_rw(endpc + 2) ? 2 : valid_rw(endpc) ? 1 : 0;
        int extraccr = 0;
        for (;;) {
            u32 sr_mask = ((extraccr & 1) ? 0x2000 : 0) | ((extraccr & 2) ? 0x4000 : 0) | ((extraccr & 4) ? 0x8000 : 0) | ((extraccr & 8) ? 0x1000 : 0);
            int maxccr = *p++ & 0x3F;
            for (int ccr = 0; ccr < maxccr; ccr++) {
                // the two words after the instruction change places every round: ILLEGAL first, then NOP and ILLEGAL
                endwords = (endwords >> 16) | (endwords << 16);
                int extra_pc = (endwords >> 16) == W_NOP ? 2 : 0;
                if (endsize == 2) wrn(endpc, 4, endwords); else if (endsize == 1) wrn(endpc, 2, endwords >> 16);
                if (cur.branchtarget != 0xFFFFFFFFu && !(cur.branchtarget & 1)) {
                    if (cur.btmode == 1) { u32 v = rdn(cur.branchtarget, 4); wrn(cur.branchtarget, 4, (v >> 16) | (v << 16)); }
                    else if (cur.btmode == 2) wrn(cur.branchtarget, 2, rdn(cur.branchtarget, 2) == W_NOP ? W_ILLEGAL : W_NOP);
                }
                cur.ssp = sstack - 0x80; cur.msp = sstack;
                // (the round's number gives FPCR's mode and precision, or for a conditional the condition codes of FPSR; the other one is 0)
                { bool cc = strstr(inst_name, "cc") != nullptr; cur.fpc[1] = cc ? (u32)(ccr & 15) << 24 : 0; cur.fpc[2] = cc ? 0 : (u32)(ccr & 15) << 4; }
                // (a set of two rounds, FILLG: none of the bits, then the four condition codes and FPCR's mode and precision all set; seen in its data)
                if (maxccr == 2) { cur.fpc[1] = (ccr & 1) ? 0x0F000000u : 0; cur.fpc[2] = (ccr & 1) ? 0xF0u : 0; }
                Regs t = cur; t.pc = startpc;
                // the user stack's first bytes are also put on the interrupt stack (for RTE and the like in supervisor state)
                for (int i = 0; i < stackcopy; i++) wrn(t.ssp + i, 1, rd8(t.r[15] + i));
                t.sr = (maxccr >= 32 ? (u32)(ccr & 0xFF) : (ccr & 1) ? 31u : 0u) | sr_mask | (init_imask << 8);
                int ipl = 0;
                if (irq_mode == 1) { int lv = irq_level[*p++ & 15]; if (lv > min_imask) ipl = lv; }
                while (*p == E_OVERRIDE) {
                    u8 k = p[1]; int r = k & 31; p += 2;
                    if (r == I_SR) {
                        if ((k & 0x60) == 0) { t.sr = (t.sr & 0xFF00) | *p++; } else { t.sr = (p[0] << 8) | p[1]; p += 2; }
                    } else if (r < 16) { cur.r[r] = g32(p); p += 4; }
                    else fail_fmt("unknown register override", p - 1);
                }
                cur.sr = t.sr;
                if (!sr_mask && !ccr) { last.sr = t.sr; last.fpc[1] = t.fpc[1]; last.fpc[2] = t.fpc[2]; }
                if (*p == E_SKIP) { p++; n_skip++; if (dump) printf("  round sr=%04x: skipped by the generator\n", t.sr); continue; }
                n_rounds++;
                bool ran = !dump && (only < 0 || n_rounds == only) && !(maxrun >= 0 && n_run >= maxrun);
                if (dump) printf("  round %ld sr=%04x ipl=%d pc=%08x end words %s\n", n_rounds, t.sr, ipl, t.pc, extra_pc ? "NOP,ILLEGAL" : "ILLEGAL,NOP");
                Out o;
                undo.clear(); oob = false;
                if (ran) { rng_state = (u32)n_rounds * 2654435761u | 1; o = run_core(t, ipl); }
                p = check_round(p, t, last, o, extra_pc, ipl, ran);
                // put back everything the core wrote
                for (size_t i = undo.size(); i-- > 0;) { u8 *q = mp(undo[i].a); if (q) *q = undo[i].old; }
            }
            if (*p == E_END) { p++; break; }
            extraccr = *p++;
        }
        if (endsize == 2) wrn(endpc, 4, (W_NOP << 16) | W_ILLEGAL); else if (endsize == 1) wrn(endpc, 2, W_NOP);
        for (size_t i = setup_writes.size(); i-- > 0;) wrn(setup_writes[i].addr, setup_writes[i].size, setup_writes[i].oldv);
        setup_writes.clear();
    }
}

int main(int argc, char **argv) {
    Verilated::commandArgs(argc, argv);
    if (argc < 3) { fprintf(stderr, "usage: tb_wuae SETDIR INSTR [-w N] [-f N] [-d N] [-n N] [-o K] [-v] [-u]\n"); return 2; }
    std::string set = argv[1], ins = argv[2];
    for (int i = 3; i < argc; i++) {
        if (!strcmp(argv[i], "-w") && i + 1 < argc) waits = atoi(argv[++i]);
        else if (!strcmp(argv[i], "-f") && i + 1 < argc) show = atoi(argv[++i]);
        else if (!strcmp(argv[i], "-d") && i + 1 < argc) { dump = true; dump_n = atoi(argv[++i]); }
        else if (!strcmp(argv[i], "-n") && i + 1 < argc) maxrun = atol(argv[++i]);
        else if (!strcmp(argv[i], "-o") && i + 1 < argc) only = atol(argv[++i]);
        else if (!strcmp(argv[i], "-v")) verbose = true;
        else if (!strcmp(argv[i], "-u")) strict_undef = true;
    }
    // every file is a row of chunks: $AF 'M' 'R' 'G', a length, the chunk; length 0 ends the file
    std::vector<std::vector<u8>> chunks;
    for (int fn = 0;; fn++) {
        char name[32]; snprintf(name, sizeof name, "/%04d.dat", fn);
        std::vector<u8> f = load(set + "/" + ins + name, fn == 0);
        if (f.empty()) break;
        size_t off = 0;
        if (f.size() >= 8 && f[0] == 0xAF && f[1] == 'M' && f[2] == 'R' && f[3] == 'G') {
            while (off + 8 <= f.size() && f[off] == 0xAF) {
                u32 len = g32(&f[off + 4]); if (!len) break;
                chunks.emplace_back(f.begin() + off + 8, f.begin() + off + 8 + len); off += 8 + len;
            }
        } else chunks.push_back(f);
    }
    if (chunks.empty() || chunks[0].size() < 96) { fprintf(stderr, "%s: no header\n", ins.c_str()); return 2; }
    const u8 *h = chunks[0].data();
    if (g32(h) != 24) { fprintf(stderr, "%s: data version %u, this reader knows 24\n", ins.c_str(), g32(h)); return 2; }
    u32 stamp = g32(h + 4), flags = g32(h + 24);
    tmem_addr = g32(h + 12); tmem_size = g32(h + 16); opcode_addr = g32(h + 20);
    cpu_lvl = (flags >> 16) & 15; min_imask = (flags >> 20) & 7; irq_mode = (flags >> 26) & 3;
    init_imask = g32(h + 28) & 7;
    low_start = g32(h + 44); low_end = g32(h + 48);
    ustack = g32(h + 68); sstack = g32(h + 72); exc_vectors = g32(h + 76);
    memcpy(inst_name, h + 92, 16); inst_name[16] = 0;
    if (cpu_lvl != 2 || !(flags & 0x80000000u)) { fprintf(stderr, "%s: not 68020 data with a 32-bit address space\n", ins.c_str()); return 2; }
    if (g32(h + 52) != 0xFFFFFFFFu || g32(h + 60) != 0xFFFFFFFFu || ((flags >> 23) & 7) || ((flags >> 28) & 3) || irq_mode > 1 || (g32(h + 28) >> 3 & 7)) {
        fprintf(stderr, "%s: the data uses a feature this reader does not have (high memory, safe memory, loop mode, timed interrupts)\n", ins.c_str()); return 2;
    }
    tmem = load(set + "/tmem.dat"); lowm = load(set + "/lmem.dat");
    if (tmem.size() != tmem_size || lowm.size() != 0x8000) { fprintf(stderr, "memory image sizes\n"); return 2; }
    tmem.resize(tmem_size + EXTRA); benchm.assign(BENCH_SIZE, 0);
    // vectors and stubs.  With "exception vectors" set, every vector from 4 up holds that (odd) address.
    for (u32 n = 0; n < 256; n++) {
        u32 v = n == 9 ? TRSTUB : STUBS + 4 * n;
        if (exc_vectors && n >= 4) v = exc_vectors;
        wrn(BENCH + 4 * n, 4, v);
        if (n < 0x140) wrn(STUBS + 4 * n, 4, 0x4E714E71u);
    }
    wrn(TRSTUB, 4, 0x4E714E73u);
    if (dump) printf("%s: test memory %08x+%x, opcode memory %08x, user stack %08x, supervisor stack %08x, vectors %08x, interrupt mode %d, %zu chunks\n",
                     inst_name, tmem_addr, tmem_size, opcode_addr, ustack, sstack, exc_vectors, irq_mode, chunks.size() - 1);
    top = new Vcr68020;
    for (size_t c = 1; c < chunks.size(); c++) {
        auto &ch = chunks[c];
        if (ch.size() < 18 || g32(ch.data()) != 24 || g32(ch.data() + 4) != stamp || ch[ch.size() - 2] != E_FINISH) { fprintf(stderr, "%s: bad chunk %zu\n", ins.c_str(), c); return 2; }
        // every chunk starts from the memory images
        run_chunk(ch.data() + 16);
        if (dump && n_tests >= dump_n) break;
        if (maxrun >= 0 && n_run >= maxrun) break;
    }
    if (dump) return 0;
    printf("SUM %s tests %ld rounds %ld run %ld pass %ld fail %ld undefined-ccr %ld generator-skipped %ld traced %ld clocks/round %.1f waits %d |",
           ins.c_str(), n_tests, n_rounds, n_run, n_run - n_fail, n_fail, n_undef, n_skip, n_trace, n_run ? (double)n_clocks / n_run : 0.0, waits);
    for (int c = 0; c < F_N; c++) if (n_cat[c]) printf(" %s=%ld", FN[c], n_cat[c]);
    printf(" | exc");
    for (int c = 0; c < 64; c++) if (n_expexc[c]) printf(" %d:%ld", c, n_expexc[c]);
    printf("\n");
    delete top;
    return n_fail ? 1 : 0;
}
