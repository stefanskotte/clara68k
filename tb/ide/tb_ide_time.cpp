// tb_ide_time: the time of an access to the IDE board (b64_ide.v), counted in clocks.
// Original work for the clean-room 68020 project.
//
// The board takes the data port's inputs through registers (the owner's answer to O-100, 22 December 2026;
// docs/IDE_SPEC.md section 2, "The time of an access"), so every access is answered one clock later than in
// the board's first form.  The other benches of this folder do not see that: tb_ide.cpp compares answers,
// not clocks.  This one counts.  `N` below is the number of clocks from the clock of `start` to the clock
// of `ld`:
//
//   one step (a byte or a word at the task file or the second channel; any write to the ROM)   5
//   two steps (a long word at the task file or the second channel)                             8
//   one read of the ROM (a byte, or a word or long word at an odd address)                     6 + L
//   two reads of the ROM (a long word at an even address)                                     10 + 2L
//
// where L is the number of clocks the ROM's long word takes to come from the SDRAM, counted from the clock
// in which `x_want` is first high to the clock of `x_beat` (1 here, with XL = 2).  The board's first form
// had 4, 7, 5 + L and 9 + 2L.
//
// What is run:
//   A  each kind of access, read and write, with its answer and its N
//   B  accesses back to back: the next `start` in the very clock of `ld`, and one clock after it, with
//      another address, size and data each time; the inputs are scrambled whenever no access runs
//   C  the core's reset during an access: one clock of `core_rst` at every clock of the access, the clock of
//      `start` included.  No answer may come when the reset fell before the answer; a write is done exactly
//      when the reset fell in the clock of its step or later; the next access is answered as usual.  And a
//      long reset with a `start` in its last clock (not taken) and in the clock after it (taken)
//   D  the RESET line together with the core's reset in the middle of a block of data
//
// Environment: IDE_FAULT (the number of one fault bit, tb/ide/README.md).  With bit 23 (the registers are
// passed by: the first form's timing) and with bit 24 (a `start` in a clock of the core's reset is taken)
// this bench must fail; `make -C tb/ide rtl-mutants` tries both.
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <vector>
#include "Vide_unit.h"
#include "sdcard_model.h"

static Vide_unit *top;
static SdCard *sd;
static std::vector<uint8_t> disk;
static uint8_t rom[32768];
static unsigned long long now;
static long fails, checks;
static const int XL = 2;                 // the ROM's long word: x_beat in the second clock after x_want is seen
static int xcnt = -1; static uint32_t xaddr;
static uint32_t rs = 20261222;
static uint32_t rnd() { rs = rs * 1664525u + 1013904223u; return rs >> 9; }

static void fail(const char *what, long got, long want)
{
    fails++;
    if (fails <= 30) fprintf(stderr, "TIME FAIL: %s: %lX (%ld), expected %lX (%ld), at clock %llu\n", what, got, got, want, want, now);
}
static void eq(const char *what, long got, long want) { checks++; if (got != want) fail(what, got, want); }

static void tick()
{
    top->sd_miso = sd->miso();
    top->x_beat = 0;
    if (xcnt > 0 && --xcnt == 0) {
        uint8_t b0 = rom[(xaddr * 2) & 0x7fff], b1 = rom[(xaddr * 2 + 1) & 0x7fff];
        top->x_beat = 1; top->x_data = ((uint32_t)b0 << 24) | (b0 << 16) | (b1 << 8) | b1; xcnt = -1;
    }
    top->clk = 0; top->eval(); top->clk = 1; top->eval();
    now++;
    sd->pins(top->sd_cs_n, top->sd_clk, top->sd_mosi, now * 11.75);
    if (top->x_want && xcnt < 0) { xcnt = XL; xaddr = top->x_addr; }
    if (!top->x_want) xcnt = -1;
}
// the port's outputs while no access runs: anything
static void scramble() { top->d_addr = rnd() & 0xffff; top->d_size = rnd() & 3; top->d_we = rnd() & 1; top->d_wdata = rnd() * 2654435761u; }
static void idle(int n) { while (n-- > 0) { scramble(); tick(); } }

static const uint32_t mask[5] = { 0, 0xff, 0xffff, 0, 0xffffffffu };
static void put(uint32_t offs, int size, int we, uint32_t data)
{
    top->d_addr = offs; top->d_size = size == 1 ? 0 : size == 2 ? 1 : 2; top->d_we = we; top->d_wdata = data & mask[size];
}
// One access, started in this clock.  Returns the answer; *n is the number of clocks from the clock of `start`
// to the clock of `ld` (0: no answer in 200 clocks).  On return the bench stands in the clock of `ld`.
static uint32_t go(uint32_t offs, int size, int we, uint32_t data, int *n)
{
    put(offs, size, we, data);
    top->start = 1; tick(); top->start = 0;
    int c = 1;
    while (!top->ld && c < 200) { tick(); c++; }
    *n = top->ld ? c : 0;
    return top->ld_data & mask[size];
}
// ... with the clock after `ld` (the port's acknowledge) and some idle clocks behind it
static uint32_t acc(uint32_t offs, int size, int we, uint32_t data, int *n)
{
    uint32_t v = go(offs, size, we, data, n);
    tick(); idle(1 + (int)(rnd() % 3));
    return v;
}
static uint32_t rd(const char *what, uint32_t offs, int size, int want_n)
{
    int n; uint32_t v = acc(offs, size, 0, 0, &n);
    eq(what, n, want_n);
    return v;
}
static void wr(const char *what, uint32_t offs, int size, uint32_t data, int want_n)
{
    int n; acc(offs, size, 1, data, &n);
    eq(what, n, want_n);
}
static void wait_ready()
{
    for (long i = 0; i < 4000000; i++) {
        int n; uint32_t s = acc(0x1E00, 1, 0, 0, &n);
        if (!(s & 0x80)) return;
        idle(40);
    }
    fprintf(stderr, "TIME FAIL: BSY does not end\n"); exit(1);
}
static uint32_t romb(uint32_t o) { return rom[(o >> 1) & 0x7fff]; }

int main(int argc, char **argv)
{
    Verilated::commandArgs(argc, argv);
    const char *fs = getenv("IDE_FAULT"); int f = fs ? atoi(fs) : 0;
    for (int i = 0; i < 32768; i++) rom[i] = (uint8_t)((i * 73 + (i >> 7) * 11 + 5) & 0xff);
    disk.resize(8192 * 512);
    for (size_t i = 0; i < disk.size(); i++) disk[i] = (uint8_t)(i * 31 + (i >> 9) * 7);
    top = new Vide_unit; top->fault = f ? 1u << (f - 1) : 0;
    sd = new SdCard; sd->present = true; sd->sectors = 8192; sd->ready_after = 1; sd->slow = 1;
    sd->io = [](uint64_t lba, uint8_t *s, int w) { if (lba >= 8192) return 1; if (w) memcpy(&disk[lba * 512], s, 512); else memcpy(s, &disk[lba * 512], 512); return 0; };
    top->amiga_rst = 1; top->core_rst = 1; top->start = 0; idle(20); top->amiga_rst = 0; top->core_rst = 0;
    for (long i = 0; top->starting; i++) { tick(); if (i > 20000000) { fprintf(stderr, "TIME FAIL: the card's start-up does not end\n"); return 1; } }
    idle(20000);                                              // (the geometry)
    if (!top->present) { fprintf(stderr, "TIME FAIL: the card was not found\n"); return 1; }

    const int L = XL - 1;
    const int N1 = 5, N2 = 8, NR1 = 6 + L, NR2 = 10 + 2 * L;
    int n;

    // ---- A: each kind of access
    // first, from RESET until the first write to a register: the ROM at the registers' addresses, with the ROM's
    // clocks; then the write that ends it, a byte to the second channel's device register, with a register's clocks
    eq("A before any write: the ROM at the status register's address, a byte", rd("A before any write, a byte: N", 0x1E00, 1, NR1), romb(0x1E00));
    eq("A before any write: the ROM at the data register's address, a word", rd("A before any write, a word: N", 0x1000, 2, NR1), romb(0x1000) * 0x100u + romb(0x1001));
    eq("A before any write: the ROM at the second channel's address, a long word", rd("A before any write, a long word: N", 0x2000, 4, NR2),
       (romb(0x2000) << 24) | (romb(0x2001) << 16) | (romb(0x2002) << 8) | romb(0x2003));
    wr("A a byte written to the ROM's own addresses ends nothing: N", 0x3000, 1, 0xE0, N1);
    eq("A after it: still the ROM at the status register's address", rd("A after it: N", 0x1E00, 1, NR1), romb(0x1E00));
    wr("A the first write to a register, a byte to the second channel's device register: N", 0x2C00, 1, 0xE0, N1);
    eq("A the status, a byte", rd("A the status, a byte: N", 0x1E00, 1, N1), 0x50);
    wr("A sector count, a byte written: N", 0x1400, 1, 0x5A, N1);
    eq("A sector count, a byte", rd("A sector count, a byte: N", 0x1400, 1, N1), 0x5A);
    eq("A sector count, a word", rd("A sector count, a word: N", 0x1400, 2, N1), 0x5AFF);
    eq("A sector count and LBA 0, a long word", rd("A two registers, a long word: N", 0x15FE, 4, N2), 0x5AFF01FF);
    wr("A LBA 0, a word written: N", 0x1600, 2, 0x3344, N1);
    eq("A LBA 0, a byte", rd("A LBA 0, a byte: N", 0x1600, 1, N1), 0x33);
    wr("A LBA 1 and 2, a long word written: N", 0x19FE, 4, 0x77018802, N2);
    eq("A LBA 1 and 2, a long word", rd("A LBA 1 and 2, a long word: N", 0x19FE, 4, N2), 0x77FF88FF);
    eq("A the second channel, a byte", rd("A the second channel, a byte: N", 0x2E00, 1, N1), 0xFF);
    eq("A the second channel, a long word", rd("A the second channel, a long word: N", 0x2000, 4, N2), 0xFFFFFFFF);
    wr("A the second channel, a word written: N", 0x2200, 2, 0x1234, N1);
    eq("A the ROM, a byte at an odd address", rd("A the ROM, a byte at an odd address: N", 0x0123, 1, NR1), romb(0x123));
    eq("A the ROM, a byte at an even address", rd("A the ROM, a byte at an even address: N", 0x4568, 1, NR1), romb(0x4568));
    eq("A the ROM under the task file, a byte at an odd address", rd("A the ROM under the task file: N", 0x1E01, 1, NR1), romb(0x1E01));
    eq("A the ROM, a word", rd("A the ROM, a word: N", 0x0202, 2, NR1), romb(0x202) * 0x100u + romb(0x203));
    eq("A the ROM, a long word", rd("A the ROM, a long word: N", 0x3000, 4, NR2),
       (romb(0x3000) << 24) | (romb(0x3001) << 16) | (romb(0x3002) << 8) | romb(0x3003));
    rd("A the ROM, a word at an odd address: N", 0x0301, 2, NR1);
    wr("A the ROM, a byte written: N", 0x0400, 1, 0xAA, N1);
    wr("A the ROM, a long word written: N", 0x0400, 4, 0xAABBCCDD, N2);
    eq("A the ROM after writes to it", rd("A the ROM after writes to it: N", 0x0400, 1, NR1), romb(0x400));
    // the data register: IDENTIFY DEVICE's block of 256 words, by a word, long words and a last word
    wr("A device, a byte written: N", 0x1C00, 1, 0x40, N1);
    wr("A the command, a byte written: N", 0x1E00, 1, 0xEC, N1);
    wait_ready();
    eq("A the status with a block waiting", rd("A the status with a block waiting: N", 0x1E00, 1, N1), 0x58);
    idle(3);
    eq("A the data register, a word (IDENTIFY's word 0)", rd("A the data register, a word: N", 0x1000, 2, N1), 0x4000);
    {
        uint32_t v = rd("A the data register, a long word: N", 0x1000, 4, N2);        // words 1 and 2: the cylinders, zero
        eq("A the data register, a long word (IDENTIFY's words 1 and 2)", v, 0x08000000);   // 8,192 sectors: 8 cylinders
        for (int i = 3; i < 255; i += 2) rd("A the data register, long words: N", 0x11FC, 4, N2);
        rd("A the data register, the last word: N", 0x1000, 2, N1);
        eq("A the status after the block's last word", rd("A the status after the block: N", 0x1E00, 1, N1), 0x50);
    }
    // a sector written and read back through the data register
    wr("A count", 0x1400, 1, 1, N1); wr("A LBA 0", 0x1600, 1, 9, N1); wr("A LBA 1", 0x1800, 1, 0, N1); wr("A LBA 2", 0x1A00, 1, 0, N1);
    wr("A WRITE SECTORS", 0x1E00, 1, 0x30, N1);
    wait_ready();
    for (int i = 0; i < 128; i++) wr("A the data register, a long word written: N", 0x1000, 4, 0xC0DE0000u + i * 0x10003u, N2);
    wait_ready();
    eq("A the status after a written sector", rd("A the status after a written sector: N", 0x1E00, 1, N1), 0x50);
    for (int i = 0; i < 128; i++) {
        uint32_t w = 0xC0DE0000u + i * 0x10003u, g = ((uint32_t)disk[9 * 512 + 4 * i] << 24) | (disk[9 * 512 + 4 * i + 1] << 16) | (disk[9 * 512 + 4 * i + 2] << 8) | disk[9 * 512 + 4 * i + 3];
        if (g != w) { eq("A the written sector on the card", g, w); break; }
    }
    wr("A READ SECTORS", 0x1E00, 1, 0x20, N1);
    wait_ready();
    idle(3);
    for (int i = 0; i < 128; i++) {
        uint32_t v = rd("A the data register, a long word read back: N", 0x1000, 4, N2);
        if (v != 0xC0DE0000u + i * 0x10003u) { eq("A the sector read back", v, 0xC0DE0000u + i * 0x10003u); break; }
    }
    wait_ready();

    // ---- B: back to back.  gap 0: the next start in the clock of `ld`; gap 1: in the clock after it
    for (int gap = 0; gap < 2; gap++) {
        // (what the four plain registers hold is followed here; a register is 512 bytes of addresses, so the
        // long words that span two of them start two bytes before the second)
        uint32_t c = rd("B sector count", 0x1400, 1, N1), l0 = rd("B LBA 0", 0x1600, 1, N1), l1, l2, x = 0x10 + gap;
        struct Step { uint32_t offs; int size, we; uint32_t data, want; int n; };
        std::vector<Step> st;
        for (int i = 0; i < 40; i++) {
            x = (x * 5 + 3) & 0xff; c = x;
            st.push_back({0x1400, 1, 1, c, 0, N1});
            st.push_back({0x15FE, 4, 0, 0, (c << 24) | 0xFF0000u | (l0 << 8) | 0xFF, N2});
            l1 = (x * 3 + 5) & 0xff; l2 = (x * 9 + 7) & 0xff;
            st.push_back({0x19FE, 4, 1, (l1 << 24) | (0x12u << 16) | (l2 << 8) | 0x34u, 0, N2});
            st.push_back({(uint32_t)(0x0100 + 2 * i + 1), 1, 0, 0, romb(0x0100 + 2 * i + 1), NR1});
            l0 = (x * 7 + 1) & 0xff;
            st.push_back({0x1600, 2, 1, (l0 << 8) | 0x55u, 0, N1});
            st.push_back({0x1A00, 1, 0, 0, l2, N1});
            st.push_back({0x1800, 2, 0, 0, (l1 << 8) | 0xFF, N1});
            st.push_back({0x2400, 4, 0, 0, 0xFFFFFFFF, N2});
            st.push_back({0x1E00, 1, 0, 0, 0x50, N1});
        }
        for (size_t i = 0; i < st.size(); i++) {
            uint32_t v = go(st[i].offs, st[i].size, st[i].we, st[i].data, &n);   // (returns in the clock of `ld`)
            eq(gap ? "B one clock between two accesses: N" : "B the next start in the clock of ld: N", n, st[i].n);
            if (!st[i].we) eq(gap ? "B one clock between two accesses: the answer" : "B the next start in the clock of ld: the answer", v, st[i].want);
            if (gap) { scramble(); tick(); }
        }
        tick(); idle(4);
    }

    // ---- C: one clock of the core's reset at clock k of an access (k = 0: the clock of `start`)
    {
        struct Kind { const char *name; uint32_t offs; int size, we, n, step; } kinds[] = {
            { "a byte written to sector count", 0x1400, 1, 1, N1, 2 },      // (step: the clock in which the register is written)
            { "a long word written to LBA 1 and 2", 0x19FE, 4, 1, N2, 2 },
            { "a byte read from the ROM", 0x0777, 1, 0, NR1, 0 },
            { "a long word read from the ROM", 0x0780, 4, 0, NR2, 0 },
            { "a long word read from the task file", 0x15FE, 4, 0, N2, 0 },
        };
        for (auto &kd : kinds) for (int k = 0; k <= kd.n + 1; k++) {
            wr("C set-up", 0x1400, 1, 0x11, N1); wr("C set-up", 0x1800, 1, 0x21, N1); wr("C set-up", 0x1A00, 1, 0x31, N1);
            put(kd.offs, kd.size, kd.we, 0x22996699);
            int seen = 0;
            for (int c = 0; c < 60; c++) {
                top->start = c == 0; top->core_rst = c == k;
                tick();                                     // (clock c ends; what follows is seen in clock c + 1)
                if (top->ld) { if (!seen) seen = c + 1; else fail("C a second answer to one access", c + 1, seen); }
                if (c > k && top->x_want) fail("C the ROM is still asked for after the reset", c, k);
                if (seen || c >= k) scramble();             // (the port lets go at the reset, or after the answer)
            }
            top->core_rst = 0;
            char w[160];
            // the answer is made in clock n - 1 and shown in clock n: a reset in clock n - 1 or earlier takes it away
            snprintf(w, sizeof w, "C %s, the reset in clock %d: the clock of the answer (0: none)", kd.name, k);
            eq(w, seen, k <= kd.n - 1 ? 0 : kd.n);
            if (kd.we) {
                snprintf(w, sizeof w, "C %s, the reset in clock %d: what the register holds afterwards", kd.name, k);
                if (kd.size == 1) eq(w, rd("C read back: N", 0x1400, 1, N1), k < kd.step ? 0x11 : 0x99);
                else {
                    eq(w, rd("C read back: N", 0x1800, 1, N1), k < kd.step ? 0x21 : 0x22);
                    // the second step is three clocks after the first
                    eq(w, rd("C read back: N", 0x1A00, 1, N1), k < kd.step + 3 ? 0x31 : 0x66);
                }
            }
            eq("C the status after the reset", rd("C the next access: N", 0x1E00, 1, N1), 0x50);
            eq("C the ROM after the reset", rd("C the next read of the ROM: N", 0x0555, 1, NR1), romb(0x555));
        }
        // a reset of several clocks: a start in its last clock is not taken, a start in the clock after it is
        for (int len = 1; len <= 6; len++) {
            wr("C set-up", 0x1400, 1, 0x11, N1);
            top->core_rst = 1; for (int c = 0; c < len - 1; c++) { scramble(); tick(); }
            put(0x1400, 1, 1, 0x44); top->start = 1; tick(); top->start = 0; top->core_rst = 0;
            int seen = 0; for (int c = 0; c < 40; c++) { tick(); if (top->ld) seen = 1; }
            eq("C a start in the last clock of the core's reset: answered", seen, 0);
            eq("C a start in the last clock of the core's reset: the register", rd("C read back: N", 0x1400, 1, N1), 0x11);
            top->core_rst = 1; for (int c = 0; c < len; c++) { scramble(); tick(); } top->core_rst = 0;
            go(0x1400, 1, 1, 0x45, &n); eq("C a start in the clock after the core's reset: N", n, N1);
            tick(); idle(2);
            eq("C a start in the clock after the core's reset: the register", rd("C read back: N", 0x1400, 1, N1), 0x45);
        }
    }

    // ---- D: RESET (the line and the core's reset) in the middle of a block of data
    wr("D device", 0x1C00, 1, 0x40, N1); wr("D count", 0x1400, 1, 2, N1); wr("D LBA 0", 0x1600, 1, 9, N1);
    wr("D LBA 1", 0x1800, 1, 0, N1); wr("D LBA 2", 0x1A00, 1, 0, N1); wr("D READ SECTORS", 0x1E00, 1, 0x20, N1);
    wait_ready(); idle(3);
    for (int i = 0; i < 50; i++) rd("D the data register: N", 0x1000, 4, N2);
    put(0x1000, 4, 0, 0); top->start = 1; tick(); top->start = 0;
    tick(); tick(); top->amiga_rst = 1; top->core_rst = 1;
    { int seen = 0; for (int c = 0; c < 30; c++) { tick(); scramble(); if (top->ld) seen = 1; } eq("D an answer during RESET", seen, 0); }
    top->amiga_rst = 0; top->core_rst = 0; idle(2);
    eq("D after RESET the ROM is at the status register's address again", rd("D the ROM after RESET: N", 0x1E00, 1, NR1), romb(0x1E00));
    wr("D the first write to a register after RESET: N", 0x2C00, 1, 0xE0, N1);
    wait_ready();
    eq("D the status after RESET", rd("D the status after RESET: N", 0x1E00, 1, N1), 0x50);
    eq("D the signature after RESET", rd("D the signature after RESET: N", 0x15FE, 4, N2), 0x01FF01FF);
    eq("D the data register after RESET", rd("D the data register after RESET: N", 0x1000, 2, N1), 0x0000);
    for (long i = 0; top->sess && i < 3000000; i++) tick();
    if (sd->errors) fail("D the card model's rules broken", sd->errors, 0);

    fprintf(stderr, "IDE time: %ld checks, %ld wrong; a step at a register is answered %d clocks after its start, a long word %d, "
            "a read of the ROM %d + L, a long word of the ROM %d + 2L (L = %d here); %llu clocks\n", checks, fails, N1, N2, 6, 10, L, now);
    top->final(); delete top;
    if (fails) { fprintf(stderr, "IDE time FAIL\n"); return 1; }
    fprintf(stderr, "IDE time: pass\n");
    return 0;
}
