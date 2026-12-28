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
//   E  the held read of the status register (docs/IDE_SPEC.md section 2, revision 7): while BSY is set a one-step
//      read of the status is answered 5 + h clocks after its start, h at most 1,023, with the status of its last
//      step.  With cards that are slow before a block, busy after a written block, and irregular: a read that says
//      BSY must have lasted exactly 1,028 clocks, one that says anything else between 5 and 1,028; the answer comes
//      no later than polling without the hold would have found it; the data is right.  What is never held: the
//      other registers, the data register, a long word, the second channel, the ROM, writes, drive 1.  A card's
//      error, a block that never comes (the card's side gives up), a card pulled out in the middle of a command,
//      the RESET line and the core's reset during a held read; no card at all; a card that is starting
//
// Environment: IDE_FAULT (the number of one fault bit, tb/ide/README.md).  With bit 23 (the registers are
// passed by: the first form's timing) and with bit 24 (a `start` in a clock of the core's reset is taken)
// this bench must fail; `make -C tb/ide rtl-mutants` tries both.  And with each of the hold's four: 28 (no read is
// held: the board until revision 6), 29 (a hold ends only with BSY), 30 (a held read answers with the status of its
// first step), 31 (every read of the task file is held while BSY is set).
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
static int go_max = 3000;                // an access that is not answered after this many clocks is given up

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
// to the clock of `ld` (0: no answer in go_max clocks).  On return the bench stands in the clock of `ld`.
static uint32_t go(uint32_t offs, int size, int we, uint32_t data, int *n)
{
    put(offs, size, we, data);
    top->start = 1; tick(); top->start = 0;
    int c = 1;
    while (!top->ld && c < go_max) { tick(); c++; }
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
    sd->io = [](uint64_t lba, uint8_t *s, int w) { if (lba >= 8192 || (lba == 7000 && !w)) return 1; if (w) memcpy(&disk[lba * 512], s, 512); else memcpy(s, &disk[lba * 512], 512); return 0; };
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


    // ---- E: the held read of the status register
    {
#ifndef IDE_HOLD
#define IDE_HOLD 1023             // (B1) -DIDE_HOLD=1876 with the build of a test speed (B64_FAST, -GHOLD=1876)
#endif
        const int HOLD = IDE_HOLD, NH = N1 + HOLD;
        const uint32_t NOHOLD = 1u << 27;                      // fault bit 28: the board without the hold, as the reference
        long held = 0, polls = 0;
        // reads of the status, the next start in the clock of each answer, until BSY is gone.  *clk: the clocks from
        // the first start to the last answer
        auto poll = [&](const char *what, long *clk) -> uint32_t {
            unsigned long long t0 = now; uint32_t v; char w[200];
            for (;;) {
                v = go(0x1E00, 1, 0, 0, &n); polls++;
                if (v == 0x80) { snprintf(w, sizeof w, "E %s: a read that says BSY was held for all of the clocks of the bound (1,023 at 12x): N", what); eq(w, n, NH); held++; }
                else { snprintf(w, sizeof w, "E %s: a read that says BSY is gone: N between 5 and 5 more than the bound (1,028 at 12x)", what); checks++; if (n < N1 || n > NH) fail(w, n, N1); break; }
                if (now - t0 > 3000000) { fail("E BSY does not end", 0, 0); break; }
            }
            if (clk) *clk = (long)(now - t0);
            return v;
        };
        auto poll_plain = [&](long *clk) -> uint32_t {         // the same without the hold (fault bit 28 is set by the caller)
            unsigned long long t0 = now; uint32_t v;
            do v = go(0x1E00, 1, 0, 0, &n); while (v == 0x80 && now - t0 < 3000000);
            *clk = (long)(now - t0);
            return v;
        };
        auto after = [&]() { tick(); idle(2); };
        auto setup = [&](uint32_t lba, int cnt) {
            wait_ready();
            for (long i = 0; top->sess && i < 3000000; i++) tick();   // (a read's stream is closed in the background: wait for that too)
            wr("E device", 0x1C00, 1, 0xE0, N1); wr("E count", 0x1400, 1, cnt, N1); wr("E LBA 0", 0x1600, 1, lba & 0xff, N1);
            wr("E LBA 1", 0x1800, 1, (lba >> 8) & 0xff, N1); wr("E LBA 2", 0x1A00, 1, (lba >> 16) & 0xff, N1);
        };
        auto take = [&](const char *what, uint32_t lba, int nsec) {    // a block of nsec sectors from the data register, against the card
            for (int i = 0; i < nsec * 128; i++) {
                uint32_t v = rd("E the data register, a long word: N", 0x1000, 4, N2);
                size_t o = (size_t)lba * 512 + 4 * (size_t)i;
                uint32_t g = ((uint32_t)disk[o] << 24) | (disk[o + 1] << 16) | (disk[o + 2] << 8) | disk[o + 3];
                if (v != g) { eq(what, v, g); break; }
            }
            checks++;
        };
        auto cardslow = [&](int first, int each, int busy, int irr, int irr_n) { sd->rd_first = first; sd->rd_each = each; sd->wr_busy = busy; sd->irr = irr; sd->irr_n = irr_n; };

        // E1: a sector read from a card that takes its time before the block, held and (the reference) polled
        // without the hold: the answer must not come later than the polling finds it
        static const int firsts[] = { 0, 300, 2000, 5000 };
        for (int f1 : firsts) {
            long ch = 0, cp = 0, h0 = held; char w[160];
            cardslow(f1, 0, 0, 0, 0);
            setup(100 + f1 / 100, 1);
            go(0x1E00, 1, 1, 0x20, &n);
            eq("E1 held: the status when BSY ends", poll("E1", &ch), 0x58);
            after(); idle(3); take("E1 the sector read after held reads", 100 + f1 / 100, 1);
            snprintf(w, sizeof w, "E1 a card that lets %d bytes pass before the block: reads that were held to the end (at least one)", f1);
            checks++; if (held - h0 < 1 + f1 * 32 / (HOLD + 77)) fail(w, held - h0, 1 + f1 * 32 / (HOLD + 77));      // (a full hold and the access around it: 1,100 clocks at 12x)
            top->fault |= NOHOLD;
            setup(100 + f1 / 100, 1);
            go(0x1E00, 1, 1, 0x20, &n);
            eq("E1 polled: the status when BSY ends", poll_plain(&cp), 0x58);
            after(); idle(3); take("E1 the sector read after plain polling", 100 + f1 / 100, 1);
            if (!(f == 28)) top->fault &= ~NOHOLD;
            // (the card's bytes are 32 clocks; the two passes may stand differently against them)
            snprintf(w, sizeof w, "E1 %d bytes before the block: the held answer no later than plain polling's (clocks from the command)", f1);
            checks++; if (ch > cp + 40 || cp > ch + 40) fail(w, ch, cp);
        }

        // E2: what is never held, tried while the disk is busy for a long time
        cardslow(3000, 0, 0, 0, 0);
        setup(120, 1);
        go(0x1E00, 1, 1, 0x20, &n); after();
        eq("E2 the error register while busy", rd("E2 the error register while busy: N", 0x1200, 1, N1), 0x00);
        eq("E2 sector count while busy", rd("E2 sector count while busy: N", 0x1400, 1, N1), 0x01);
        eq("E2 LBA 0 while busy", rd("E2 LBA 0 while busy: N", 0x1600, 2, N1), 0x78FF);
        eq("E2 LBA 1 while busy", rd("E2 LBA 1 while busy: N", 0x1800, 1, N1), 0x00);
        eq("E2 LBA 2 while busy", rd("E2 LBA 2 while busy: N", 0x1A00, 1, N1), 0x00);
        eq("E2 the device register while busy", rd("E2 the device register while busy: N", 0x1C00, 1, N1), 0xE0);
        eq("E2 the data register while busy", rd("E2 the data register while busy: N", 0x1000, 2, N1), 0x0000);
        eq("E2 a long word, device and status, while busy", rd("E2 a long word that ends in the status, while busy: N", 0x1DFE, 4, N2), 0xE0FF80FF);
        eq("E2 a long word at the status while busy", rd("E2 a long word at the status, while busy: N", 0x1E00, 4, N2), 0x80FF80FF);
        eq("E2 the second channel's status while busy", rd("E2 the second channel while busy: N", 0x2E00, 1, N1), 0xFF);
        eq("E2 the ROM under the status register while busy", rd("E2 the ROM's byte at the odd address while busy: N", 0x1E01, 1, NR1), romb(0x1E01));
        wr("E2 features written while busy: N", 0x1200, 1, 0x00, N1);
        wr("E2 a command written while busy (ignored): N", 0x1E00, 1, 0xEC, N1);
        eq("E2 the status as a word while busy: held", rd("E2 the status as a word while busy: N", 0x1E00, 2, NH), 0x80FF);
        eq("E2 the status at another of its 512 addresses: held", rd("E2 the status at $1FFE while busy: N", 0x1FFE, 1, NH), 0x80);
        wr("E2 drive 1 selected while busy: N", 0x1C00, 1, 0xF0, N1);
        eq("E2 drive 1's status while drive 0 is busy", rd("E2 drive 1's status while drive 0 is busy: N", 0x1E00, 1, N1), 0x01);
        wr("E2 drive 0 again: N", 0x1C00, 1, 0xE0, N1);
        eq("E2 the status when BSY ends", poll("E2", nullptr), 0x58);
        after(); idle(3); take("E2 the sector, after all that", 120, 1);

        // E3: a sector written to a card that is busy long after the block
        cardslow(0, 0, 400, 0, 0);
        setup(200, 1);
        go(0x1E00, 1, 1, 0x30, &n);
        eq("E3 the status before the block is given", poll("E3 before the block", nullptr), 0x58);
        after();
        for (int i = 0; i < 128; i++) wr("E3 the data register, a long word written: N", 0x1000, 4, 0xE3000000u + i * 0x10101u, N2);
        { long h0 = held; eq("E3 the status after the written block", poll("E3 after the block", nullptr), 0x50); after();
          checks++; if (held - h0 < 8) fail("E3 a card that is busy for 400 bytes after the block: reads held to the end", held - h0, 8); }
        for (int i = 0; i < 128; i++) {
            size_t o = 200 * 512 + 4 * (size_t)i; uint32_t g = ((uint32_t)disk[o] << 24) | (disk[o + 1] << 16) | (disk[o + 2] << 8) | disk[o + 3];
            if (g != 0xE3000000u + i * 0x10101u) { eq("E3 the written sector on the card", g, 0xE3000000u + i * 0x10101u); break; }
        }

        // E4: blocks of four sectors on a card that is slow and irregular, read and written
        cardslow(200, 30, 150, 3, 700);
        wait_ready(); wr("E4 device", 0x1C00, 1, 0xE0, N1); wr("E4 count", 0x1400, 1, 4, N1);
        go(0x1E00, 1, 1, 0xC6, &n); eq("E4 SET MULTIPLE MODE", poll("E4 SET MULTIPLE MODE", nullptr), 0x50); after();
        for (int rep = 0; rep < 3; rep++) {
            setup(300 + 32 * rep, 16);
            go(0x1E00, 1, 1, 0xC4, &n);
            for (int b = 0; b < 4; b++) {
                eq("E4 the status before a block of four", poll("E4 a block read", nullptr), 0x58);
                after(); idle(3); take("E4 a block of four sectors", 300 + 32 * rep + 4 * b, 4);
            }
            eq("E4 the status after the last block", poll("E4 after the last block", nullptr), 0x50); after();
            setup(400 + 32 * rep, 8);
            go(0x1E00, 1, 1, 0xC5, &n);
            for (int b = 0; b < 2; b++) {
                eq("E4 the status before a block is given", poll("E4 a block written", nullptr), 0x58); after();
                for (int i = 0; i < 512; i++) wr("E4 the data register, a long word written: N", 0x1000, 4, 0xE4000000u + (uint32_t)(rep * 4096 + b * 512 + i) * 0x1003u, N2);
            }
            eq("E4 the status after the last written block", poll("E4 after the last written block", nullptr), 0x50); after();
            for (int i = 0; i < 1024; i++) {
                size_t o = (size_t)(400 + 32 * rep) * 512 + 4 * (size_t)i; uint32_t g = ((uint32_t)disk[o] << 24) | (disk[o + 1] << 16) | (disk[o + 2] << 8) | disk[o + 3];
                uint32_t wv = 0xE4000000u + (uint32_t)(rep * 4096 + i) * 0x1003u;
                if (g != wv) { eq("E4 the written blocks on the card", g, wv); break; }
            }
        }
        checks++; if (sd->n_irr < 5) fail("E4 the irregular card: blocks that took longer", sd->n_irr, 5);

        // E5: the card reports an error for the sector: BSY ends with ERR, and the held read says so at once
        cardslow(500, 0, 0, 0, 0);
        setup(7000, 1);
        go(0x1E00, 1, 1, 0x20, &n);
        eq("E5 a read error: the status when BSY ends", poll("E5", nullptr), 0x51); after();
        eq("E5 a read error: the error register", rd("E5 the error register: N", 0x1200, 1, N1), 0x40);

        // E6: the block never comes: the card's side gives up (200 ms; 200,000 clocks here), and every read until then is bounded
        cardslow(8000, 0, 0, 0, 0);
        setup(130, 1);
        go(0x1E00, 1, 1, 0x20, &n);
        { long h0 = held, c6 = 0; eq("E6 a block that does not come: the status when the card's side gives up", poll("E6", &c6), 0x51); after();
          checks++; if (held - h0 < 190000 / (HOLD + 5) * 4 / 5 || c6 < 190000 || c6 > 230000) fail("E6 the time until the card's side gave up, in clocks", c6, 200000); }
        cardslow(0, 0, 0, 0, 0);
        setup(131, 1); go(0x1E00, 1, 1, 0x20, &n);
        eq("E6 the next command after it", poll("E6 the next command", nullptr), 0x58); after(); idle(3); take("E6 the next sector", 131, 1);
        if (sd->errors) fail("E the card model's rules broken", sd->errors, 0);

        // E7: the core's reset during a held read: no answer; the RESET line during one: BSY ends and the hold with it
        cardslow(3000, 0, 0, 0, 0);
        setup(140, 1); go(0x1E00, 1, 1, 0x20, &n); after();
        put(0x1E00, 1, 0, 0); top->start = 1; tick(); top->start = 0;
        { int seen = 0; for (int c = 0; c < 300; c++) { tick(); if (top->ld) seen = 1; } eq("E7 a held read is not answered early", seen, 0);
          top->core_rst = 1; tick(); top->core_rst = 0;
          for (int c = 0; c < 1500; c++) { scramble(); tick(); if (top->ld) seen = 1; } eq("E7 the core's reset during a held read: an answer", seen, 0); }
        eq("E7 the next access after it: the device register", rd("E7 the next access: N", 0x1C00, 1, N1), 0xE0);
        eq("E7 the status after it: still busy, held", rd("E7 the status after it: N", 0x1E00, 1, NH), 0x80);
        put(0x1E00, 1, 0, 0); top->start = 1; tick(); top->start = 0;
        { int seen = 0, at = 0; for (int c = 0; c < 200; c++) { tick(); if (top->ld) seen = 1; } eq("E7 a held read before RESET", seen, 0);
          top->amiga_rst = 1;
          for (int c = 1; c <= 40 && !seen; c++) { tick(); if (top->ld) { seen = 1; at = c; } }
          top->amiga_rst = 0;
          checks++; if (!seen || at > 6 + L + 2) fail("E7 the RESET line during a held read: clocks until its answer (0: none)", at, 6 + L);
          // (RESET brings the ROM back to every address, so the read that was held ends as a read of the ROM)
          eq("E7 the RESET line during a held read: the answer is the ROM's byte", top->ld_data & 0xff, romb(0x1E00)); }
        tick(); idle(3);
        wr("E7 the first write to a register after RESET: N", 0x2C00, 1, 0xE0, N1);
        wait_ready();
        eq("E7 the status after RESET", rd("E7 the status after RESET: N", 0x1E00, 1, N1), 0x50);
        for (long i = 0; top->sess && i < 3000000; i++) tick();
        if (sd->errors) fail("E the card model's rules broken", sd->errors, 0);

        // E8: the card is pulled out in the middle of a command: the read's block never comes; bounded as E6
        cardslow(1000, 0, 0, 0, 0);
        setup(150, 1); go(0x1E00, 1, 1, 0x20, &n); after();
        sd->present = false;
        { long c8 = 0; eq("E8 the card pulled out during a read: the status when the card's side gives up", poll("E8", &c8), 0x51); after();
          checks++; if (c8 > 230000) fail("E8 the time until the card's side gave up, in clocks", c8, 200000); }
        setup(151, 1); go(0x1E00, 1, 1, 0x20, &n);
        eq("E8 the next command, the card still gone", poll("E8 the next command", nullptr), 0x51); after();
        fprintf(stderr, "IDE time: E: %ld reads of the status in the polls, %ld of them held for all of %d clocks; the irregular card made %ld blocks slow\n", polls, held, HOLD, sd->n_irr);

        // E9: no card at all: the empty bus, never held.  And a card that is still starting: BSY, not held
        for (int card = 0; card < 2; card++) {
            top->final(); delete top; delete sd;
            top = new Vide_unit; top->fault = f ? 1u << (f - 1) : 0; xcnt = -1;
            sd = new SdCard; sd->present = card != 0; sd->sectors = 8192; sd->ready_after = 400; sd->slow = 1;
            sd->io = [](uint64_t, uint8_t *, int) { return 1; };
            top->amiga_rst = 1; top->core_rst = 1; top->start = 0; idle(20); top->amiga_rst = 0; top->core_rst = 0;
            if (card) {
                idle(4000);
                checks++; if (!top->starting) fail("E9 the card is still starting", 0, 1);
                wr("E9 the first write to a register, the card starting: N", 0x1C00, 1, 0xE0, N1);
                for (int i = 0; i < 20; i++) eq("E9 the status of a card that is starting: BSY, not held", rd("E9 the status of a card that is starting: N", 0x1E00, 1, N1), 0x80);
            } else {
                for (long i = 0; top->starting; i++) { tick(); if (i > 20000000) { fprintf(stderr, "TIME FAIL: the start-up without a card does not end\n"); return 1; } }
                idle(200);
                checks++; if (top->present) fail("E9 no card: present", 1, 0);
                wr("E9 the first write to a register, no card: N", 0x1C00, 1, 0xE0, N1);
                for (int i = 0; i < 20; i++) eq("E9 the status with no card: the empty bus, not held", rd("E9 the status with no card: N", 0x1E00, 1, N1), 0xFF);
                eq("E9 the status with no card, a word", rd("E9 the status with no card, a word: N", 0x1E00, 2, N1), 0xFFFF);
            }
        }
    }

    fprintf(stderr, "IDE time: %ld checks, %ld wrong; a step at a register is answered %d clocks after its start, a long word %d, "
            "a read of the ROM %d + L, a long word of the ROM %d + 2L (L = %d here); %llu clocks\n", checks, fails, N1, N2, 6, 10, L, now);
    top->final(); delete top;
    if (fails) { fprintf(stderr, "IDE time FAIL\n"); return 1; }
    fprintf(stderr, "IDE time: pass\n");
    return 0;
}
