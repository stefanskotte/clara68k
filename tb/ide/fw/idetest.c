/*
 * idetest: the acceptance program of the IDE board (row A12, docs/IDE_SPEC.md section 12), for the simulation
 * of the whole design (tb/adapter, a build with B64_IDE).  Original work for the clean-room 68020 project.
 * It runs on the core, from fast RAM, and does what tb/ide/lide_run.c does on the model with Musashi:
 *
 *   1. autoconfig, as the system does it: the adapter's three boards in their order; the third must show
 *      RIPPLE's numbers, and gets $EA0000;
 *   2. the board's addresses: the ROM's first and last bytes, the byte in both halves; before the first write to a
 *      register the ROM is at the registers' addresses too (specification 2, since 26 December 2026);
 *   3. expansion.library's part: the boot image read by nibbles at the boot vector, its configuration routine,
 *      its resident's init routine (lide.rom's loader), which reads the driver from the board, relocates it
 *      and hands its resident to InitResident;
 *   4. the driver's own routines for one drive, called as its task calls them: the set-up of drive 0 (probe,
 *      IDENTIFY DEVICE, SET MULTIPLE MODE), of drive 1 and of the second channel, then reads and writes of
 *      1 to 300 sectors with both of the driver's ways of moving data;
 *   4b. a sector that the card takes and then fails (the bench's card does that with sector LATE, and says so
 *      in its status after the write): by hand, the status must be $71 and the error $04 when BSY ends, and
 *      the next command clears them; then the driver's own write over that sector: what the task file
 *      shows afterwards is checked, what the driver's routine returns is printed and not judged;
 *   5. the RESET instruction inside a read of several blocks: every board is offered again, the ROM is at every
 *      address again until a register is written, the disk shows its signature, and a read and a write by hand
 *      work.
 *
 *   6. the held read of the status register (specification 2, revision 7) and what must go on during it: four
 *      times, a READ SECTORS by hand; eight Chip RAM writes, which the adapter queues; the status read at once,
 *      which is held because the disk is busy; registers that are never held; then the sector and the eight
 *      words in Chip RAM.  The bench counts the clocks of each access, and the bus cycles and refreshes that
 *      ran while a read was held (tb_adapter's heldchk=1).
 *
 * There is no Amiga system here: exec is four stand-ins (AllocMem, FreeMem, DoIO for the timer, which waits
 * about as long as it is asked to, and InitResident, which only notes the resident).  The driver's task, its
 * message port, the partition mounter and AmigaDOS do not run.  The four entry offsets are places in
 * Release-40.12's driver, found by disassembly (docs/STUDY_IDE.md section 8).
 *
 * CASE (the compiler's -D): 0 a card is there; 1 no card in the socket (the board and its ROM are there, no
 * drive); 2 the flash has no ROM: the chain must have two boards and no third.
 * The result: 0, or the number of the first check that failed (the console says the same).
 */
typedef unsigned char u8;
typedef unsigned short u16;
typedef unsigned long u32;

#ifndef CASE
#define CASE 0
#endif
#define SECT      8192ul                 /* the bench's card (tb_adapter.cpp, card=8192) */
#define LATE      8128ul                 /* the sector the bench's card fails after taking it (cardlate=) */
#define ACFG      0xE80000ul
#define BOARD     0xEA0000ul
#define EXEC      0x08100400ul
#define DIAG      0x08110000ul
#define HEAP      0x08200000ul
#define HEAPEND   0x08300000ul
#define BUF       0x08400000ul
#define DRV_INIT_UNIT 0x0f70ul           /* (unit, base of the command block): 1 if a disk is there */
#define DRV_READ      0x1362ul           /* (buffer, LBA upper, LBA lower, sectors, unit): 0 if good */
#define DRV_WRITE     0x1654ul
#define DRV_METHOD    0x0f16ul           /* (unit, 1): long word moves in place of MOVEM */

#define RB(a) (*(volatile u8 *)(a))
#define RW(a) (*(volatile u16 *)(a))
#define RL(a) (*(volatile u32 *)(a))
#define REG(n) (BOARD + 0x1000ul + 0x200ul * (n))

extern void t_alloc(void), t_free(void), t_doio(void), t_initres(void), t_bad(void), do_reset(void);
extern u32 call68(u32 pc, long n, const u32 *args, const u32 *regs);

static u32 heap = HEAP, resident = 0, waits = 0, wait_us = 0, code = 0;
static u8 cfgdev[68], task[64], timer[48], units[4][136];
static u8 er[16];                                    /* the IDE board's sixteen autoconfig bytes, as autoconfig() read them */

static void putch(char c) { RW(0xDFF030ul) = 0x100 | (u8)c; }
static void puts_(const char *s) { while (*s) putch(*s++); }
static void puthex(u32 v, int n) { while (n-- > 0) putch("0123456789ABCDEF"[(v >> (4 * n)) & 15]); }
static void putdec(u32 v) { char b[12]; int i = 0; do { b[i++] = (char)('0' + v % 10); v /= 10; } while (v); while (i) putch(b[--i]); }
static void fail(int n, u32 a, u32 b)
{
    puts_("FAIL "); putdec((u32)n); puts_(" ("); puthex(a, 8); puts_(", "); puthex(b, 8); puts_(")\n");
    RW(0xF00004ul) = (u16)n;
    for (;;) ;
}
#define CK(c, n)      do { if (!(c)) fail((n), 0, 0); } while (0)
#define EQ(a, b, n)   do { u32 x_ = (u32)(a), y_ = (u32)(b); if (x_ != y_) fail((n), x_, y_); } while (0)

/* ---- exec's stand-ins */
u32 c_alloc(u32 size)
{
    u32 a = heap, i;
    size = (size + 7) & ~7ul;
    if (heap + size > HEAPEND) fail(9001, size, heap);
    for (i = 0; i < size; i += 4) RL(a + i) = 0;
    heap += size;
    return a;
}
u32 c_doio(u32 req)
{
    volatile u32 n;
    u32 us;
    if (RW(req + 28) != 9) fail(9002, RW(req + 28), 0);          /* the timer's "wait this long" and nothing else */
    us = RL(req + 32) * 1000000ul + RL(req + 36);
    waits++; wait_us += us;
    for (n = us * 4 + 1; n; n--) ;                               /* (well over 21 clocks a round: no shorter than asked) */
    return 0;
}
u32 c_initres(u32 res) { resident = res; return 0; }
void c_bad(u32 ret) { fail(9003, EXEC - (ret - 6), 0); }

static u32 call(u32 pc, long n, const u32 *args, u32 d0, u32 a0, u32 a2, u32 a3)
{
    u32 regs[5];
    regs[0] = d0; regs[1] = a0; regs[2] = a2; regs[3] = a3; regs[4] = EXEC;
    return call68(pc, n, args, regs);
}

/* ---- autoconfig */
static u8 acr(u32 reg)
{
    u8 v = (u8)((RB(ACFG + reg) & 0xF0) | (RB(ACFG + reg + 2) >> 4));
    return reg ? (u8)~v : v;
}
static void autoconfig(int n0)
{
    EQ(acr(0x00), 0xE0, n0 + 0); EQ(acr(0x04), 13, n0 + 1);      /* the fast RAM board */
    RB(ACFG + 0x48) = 0x20;
    EQ(acr(0x00), 0xD1, n0 + 2); EQ(acr(0x04), 14, n0 + 3);      /* the control board */
    RB(ACFG + 0x48) = 0xE9;
#if CASE == 2
    EQ(acr(0x00), 0xC1, n0 + 4);                                 /* no third board: the next one in the chain (the model's) */
#else
    EQ(acr(0x00), 0xD1, n0 + 4);                                 /* the IDE board: RIPPLE's numbers */
    EQ(acr(0x04), 7, n0 + 5); EQ(acr(0x08), 0, n0 + 6);
    EQ(((u32)acr(0x10) << 8) | acr(0x14), 5194, n0 + 7);
    EQ(((u32)acr(0x18) << 24) | ((u32)acr(0x1C) << 16) | ((u32)acr(0x20) << 8) | acr(0x24), 1, n0 + 8);
    EQ(((u32)acr(0x28) << 8) | acr(0x2C), 8, n0 + 9);
    { int i; for (i = 0; i < 16; i++) er[i] = acr(4ul * (u32)i); }   /* struct ExpansionRom, as expansion.library keeps it */
    EQ(RW(ACFG), 0xDFFF, n0 + 10);
    RB(ACFG + 0x48) = (u8)(BOARD >> 16);
    EQ(acr(0x00), 0xC1, n0 + 11);                                /* and the chain goes on to the next board */
#endif
}

/* ---- the card's contents as the bench made them, and what this program writes */
static u8 card_byte(u32 i) { return i < 4 ? (u8)"RDSK"[i] : (u8)((i * 2654435761ul) >> 13); }
static int same_as_card(u32 buf, u32 lba, u32 n)
{
    u32 i, o = lba * 512;
    for (i = 0; i < n * 512; i++) if (RB(buf + i) != card_byte(o + i)) return 0;
    return 1;
}
static void pattern(u32 buf, u32 n, u32 seed)
{
    u32 i;
    for (i = 0; i < n; i++) { seed = seed * 1103515245ul + 12345ul; RB(buf + i) = (u8)(seed >> 16); }
}
static int is_pattern(u32 buf, u32 n, u32 seed)
{
    u32 i;
    for (i = 0; i < n; i++) { seed = seed * 1103515245ul + 12345ul; if (RB(buf + i) != (u8)(seed >> 16)) return 0; }
    return 1;
}

static u32 new_unit(int k, int drive, u32 shadow)
{
    u32 at = (u32)units[k], i;
    for (i = 0; i < 136; i++) RB(at + i) = 0;
    RL(at + 8) = EXEC; RL(at + 12) = (u32)task; RL(at + 72) = shadow;
    RW(at + 98) = 1; RB(at + 133) = drive ? 0x00 : 0x80;
    return at;
}
static u32 io(int write, u32 unit, u32 buf, u32 lba, u32 n)
{
    u32 a[5];
    a[0] = buf; a[1] = 0; a[2] = lba; a[3] = n; a[4] = unit;
    return call(code + (write ? DRV_WRITE : DRV_READ), 5, a, 0, 0, 0, 0) & 0xff;
}
static int wait_ready(void)                      /* BSY gone, within about a second; with no card: the empty bus, $FF */
{
    u32 n;
    for (n = 0; n < 4000000ul; n++) { u8 s = RB(REG(7)); if (!(s & 0x80) || (CASE == 1 && s == 0xFF)) return 1; }
    return 0;
}
static void rw_round(u32 u, int round, int n0)
{
    u32 w0 = wait_us;
    EQ(io(0, u, BUF, 0, 1), 0, n0 + 0); CK(same_as_card(BUF, 0, 1), n0 + 1);
    RL(0x09000030ul) = 0;                                        /* (marks for the bench: it reports the clocks between them) */
    EQ(io(0, u, BUF, 100, 300), 0, n0 + 2);
    RL(0x09000034ul) = 0;
    CK(same_as_card(BUF, 100, 300), n0 + 3);
    pattern(BUF, 7 * 512, 0x1000 + (u32)round);
    EQ(io(1, u, BUF, 1000, 7), 0, n0 + 4);
    pattern(BUF + 0x8001, 258 * 512, 0x2000 + (u32)round);
    RL(0x09000038ul) = 0;
    EQ(io(1, u, BUF + 0x8001, 2000, 258), 0, n0 + 5);            /* from an odd address */
    RL(0x0900003Cul) = 0;
    EQ(io(0, u, BUF + 0x40001, 998, 12), 0, n0 + 6);             /* to an odd address: two old sectors, the seven, three old */
    CK(same_as_card(BUF + 0x40001, 998, 2), n0 + 7);
    CK(is_pattern(BUF + 0x40001 + 2 * 512, 7 * 512, 0x1000 + (u32)round), n0 + 8);
    CK(same_as_card(BUF + 0x40001 + 9 * 512, 1007, 3), n0 + 9);
    EQ(io(0, u, BUF + 0x80000, 2000, 258), 0, n0 + 10);
    CK(is_pattern(BUF + 0x80000, 258 * 512, 0x2000 + (u32)round), n0 + 11);
    CK(io(0, u, BUF, SECT - 1, 2) != 0, n0 + 12);                /* a read over the end of the card is an error */
    CK(wait_us - w0 < 2000000, n0 + 13);                         /* the driver's waits for the card in the round: no time-out among them */
    puts_("  round "); putdec((u32)round); puts_(" good; timer waits so far "); putdec(waits); puts_(" ("); putdec(wait_us); puts_(" us asked for)\n");
}

__attribute__((section(".text.entry"))) int run(void)
{
    u32 i, a, size, init, u0, u1, args[2], r, diagvec;
    u8 s;

    heap = HEAP; resident = 0; waits = 0; wait_us = 0; code = 0;     /* (nothing clears this program's memory before it runs) */
    for (i = 0; i < sizeof cfgdev; i++) cfgdev[i] = 0;
    for (i = 0; i < sizeof task; i++) task[i] = 0;
    for (i = 0; i < sizeof timer; i++) timer[i] = 0;
#ifdef CACHE_ON
    /* a measurement's variant (session I1, docs/LOG.md of 26 December 2026): the caches on, as Kickstart has them.
     * The program as the run list builds it leaves CACR at 0, so every instruction is fetched from the SDRAM. */
    __asm__ volatile("movel #0x0101,%%d0\n\tmovec %%d0,%%cacr" : : : "d0");
    puts_("(the caches are on)\n");
#endif
    puts_("IDE board, case "); putdec(CASE); puts_("\n");
    autoconfig(100);
#if CASE == 2
    puts_("no ROM in the flash: two boards, no IDE board\nPASS\n");
    return 0;
#else
    /* 2. the board's addresses */
    EQ(RB(BOARD + 1), 'L', 200); EQ(RB(BOARD + 3), 'I', 201); EQ(RB(BOARD + 5), 'V', 202); EQ(RB(BOARD + 7), '2', 203);
    EQ(RB(BOARD + 0xFFF9), 'L', 204); EQ(RB(BOARD + 0xFFFB), 'I', 205); EQ(RB(BOARD + 0xFFFD), 'D', 206); EQ(RB(BOARD + 0xFFFF), 'E', 207);
    /* Nothing has been written to a register since RESET, so the ROM is at every address, the registers' too
       (specification 2): lide.rom's loader will read the driver at even addresses from $2000 on. */
    for (a = 0; a < 0x10000; a += 0x1C4) {
        u32 b0, b1;
        b0 = RB(BOARD + a + 1); b1 = RB(BOARD + a + 3);
        EQ(RB(BOARD + a), b0, 210); EQ(RW(BOARD + a), b0 * 0x101, 211);
        EQ(RL(BOARD + a), (b0 * 0x1010000ul) | (b1 * 0x101), 212);
        if (a >= 0x1000 && a < 0x3000) continue;                 /* (a write there would be the first write to a register) */
        RW(BOARD + a) = 0x1234; EQ(RB(BOARD + a), b0, 213);      /* the ROM cannot be written */
    }
    /* (In lide.rom the bytes that lie at the task file's addresses are all $FF, as an empty bus is; the driver's
       load file begins at $2000 with 0, 0, 3, $F3.  So ROMAT, the fourth of them at an even address, tells the ROM
       from the second channel's $FF, and the status register tells it from a disk in case 0.) */
#define ROMAT (BOARD + 0x2006)
    EQ(RB(ROMAT + 1), 0xF3, 214); EQ(RB(ROMAT), 0xF3, 215); EQ(RB(REG(7)), 0xFF, 216);
    RB(REG(6) + 1) = 0xE0; RW(BOARD + 0x0FFE) = 0xE0E0;          /* a byte at an odd address and a write to the ROM end nothing */
    EQ(RB(ROMAT), 0xF3, 217);
    puts_("  the board's addresses good; the ROM at every address before the first write to a register\n");

    /* 3. expansion.library's part: the boot image, by nibbles, from the boot vector; exec's stand-ins */
    for (a = EXEC - 0x402; a < EXEC; a += 6) { RW(a) = 0x4EB9; RL(a + 2) = (u32)t_bad; }
    for (a = EXEC; a < EXEC + 0x400; a += 4) RL(a) = 0;
    RW(EXEC - 198) = 0x4EF9; RL(EXEC - 196) = (u32)t_alloc;
    RW(EXEC - 210) = 0x4EF9; RL(EXEC - 208) = (u32)t_free;
    RW(EXEC - 456) = 0x4EF9; RL(EXEC - 454) = (u32)t_doio;
    RW(EXEC - 102) = 0x4EF9; RL(EXEC - 100) = (u32)t_initres;
    RL(4) = EXEC;
    RL((u32)task + 40) = (u32)timer;
    /* The ConfigDev as Commodore's public layout has it (libraries/configvars.h, libraries/configregs.h): the
       node, cd_Flags at 14 (2: nobody has claimed the board), struct ExpansionRom at 16 with the sixteen bytes read
       from the board itself (er_Type 16, er_Product 17, er_Flags 18, er_Manufacturer 20, er_SerialNumber 22,
       er_InitDiagVec 26), cd_BoardAddr 32, cd_BoardSize 36, cd_SlotAddr 40, cd_SlotSize 42.  Until 26 December
       2026 this program wrote the serial number at 24 and the boot vector at 28, two bytes too far, so that the
       word at 26, which lide.rom's loader takes, was 1 (docs/LOG.md, session I1). */
    RB((u32)cfgdev + 14) = 2;
    for (i = 0; i < 16; i++) RB((u32)cfgdev + 16 + i) = er[i];
    EQ(RL((u32)cfgdev + 22), 1, 307); EQ(RW((u32)cfgdev + 26), 8, 308);
    RL((u32)cfgdev + 32) = BOARD; RL((u32)cfgdev + 36) = 0x10000; RW((u32)cfgdev + 40) = (u16)(BOARD >> 16); RW((u32)cfgdev + 42) = 1;
    diagvec = RW((u32)cfgdev + 26);
#define NIB(k) ((u8)((RB(BOARD + diagvec + 4 * (k)) & 0xF0) | (RB(BOARD + diagvec + 4 * (k) + 2) >> 4)))
    EQ(NIB(0), 0x10, 300);                                       /* read by nibbles, called at configuration time */
    size = ((u32)NIB(2) << 8) | NIB(3);
    EQ(size, 1000, 301);
    for (i = 0; i < size; i++) RB(DIAG + i) = NIB(i);
    EQ(call(DIAG + RW(DIAG + 4), 0, 0, 0, BOARD, DIAG, (u32)cfgdev), 1, 302);
    EQ(RW((u32)cfgdev + 20), 5194, 303);
    for (a = DIAG, init = 0; a < DIAG + size; a += 2) if (RW(a) == 0x4AFC && RL(a + 2) == a) { init = RL(a + 22); break; }
    CK(init != 0, 304);
    call(init, 0, 0, 0, 0, 0, 0);
    CK(resident != 0, 305);
    { const char *want = "lide.device"; u32 nm = RL(resident + 14); for (i = 0; i < 12; i++) EQ(RB(nm + i), (u8)want[i], 306); }
    code = resident - 4;
    puts_("  the loader ran; it loaded \""); { u32 id = RL(resident + 18); for (i = 0; i < 60 && RB(id + i) >= 32; i++) putch((char)RB(id + i)); }
    puts_("\", "); putdec(heap - HEAP); puts_(" bytes of memory asked for\n");
    EQ(RB(ROMAT), 0xF3, 309);                                    /* the loader wrote nothing: still the ROM there */

    /* 4. the driver's set-up of the drives, in the order of its task: channel 1, drive 0 and drive 1; channel 2 */
    u0 = new_unit(0, 0, (u32)task + 52); u1 = new_unit(1, 1, (u32)task + 52);
    args[0] = u0; args[1] = BOARD + 0x1000;
#if CASE == 0
    EQ(call(code + DRV_INIT_UNIT, 2, args, 0, 0, 0, 0) & 0xff, 1, 400);
    EQ(RL(u0 + 116), SECT, 401); EQ(RB(u0 + 133) & 0x57, 0x56, 402);      /* there, LBA, multiple, no 48 bits */
    EQ(RW(u0 + 100), 16, 403); EQ(RW(u0 + 102), 63, 404); EQ(RL(u0 + 108), SECT / 1008, 405); EQ(RB(u0 + 132), 4, 406);
    puts_("  drive 0: found, "); putdec(RL(u0 + 116)); puts_(" sectors, blocks of "); putdec(RB(u0 + 132));
    puts_("; timer waits "); putdec(waits); puts_(" ("); putdec(wait_us); puts_(" us)\n");
    args[0] = u1;
    EQ(call(code + DRV_INIT_UNIT, 2, args, 0, 0, 0, 0) & 0xff, 0, 407);
    CK(wait_us < 100000, 408);                                   /* and finding that out takes under 0.1 s of timer waits */
    puts_("  drive 1: not there; timer waits "); putdec(waits); puts_(" ("); putdec(wait_us); puts_(" us)\n");
#else
    for (i = 0; i < 2; i++) { args[0] = new_unit((int)i, (int)i, (u32)task + 52); EQ(call(code + DRV_INIT_UNIT, 2, args, 0, 0, 0, 0) & 0xff, 0, 400); }
    EQ(waits, 0, 401);
    puts_("  no card: no drive, no timer wait\n");
#endif
    { u32 w0 = waits;
      for (i = 0; i < 2; i++) { args[0] = new_unit(2, (int)i, (u32)task + 53); args[1] = BOARD + 0x2000; EQ(call(code + DRV_INIT_UNIT, 2, args, 0, 0, 0, 0) & 0xff, 0, 409); }
      EQ(waits, w0, 410); }
    puts_("  second channel: nothing, no wait\n");
    /* the driver's first write to a register has put the registers in the ROM's place */
    EQ(RB(BOARD + 0x2000), 0xFF, 411); EQ(RL(BOARD + 0x2E00), 0xFFFFFFFFul, 412);   /* the second channel is empty */
    EQ(RB(ROMAT), 0xFF, 417);
    RB(REG(6)) = 0xE0;
    CK(wait_ready(), 413);
    s = RB(REG(7));
    puts_("  the registers are there after the driver's first write; status $"); puthex(s, 2); puts_("\n");
#if CASE == 0
    EQ(s, 0x50, 414); EQ(RL(REG(7)), 0x50FF50FFul, 415);
#else
    EQ(s, 0xFF, 414);
#endif
    EQ(RB(ROMAT + 1), 0xF3, 416);                                /* a byte at an odd address is still the ROM's */
#if CASE == 0
    rw_round(u0, 0, 500);
    args[0] = u0; args[1] = 1; call(code + DRV_METHOD, 2, args, 0, 0, 0, 0);
    rw_round(u0, 1, 520);

    /* 4b. a sector that the card takes and then fails */
    CK(wait_ready(), 560);
    RB(REG(6)) = 0xE0; RB(REG(2)) = 1; RB(REG(3)) = (u8)LATE; RB(REG(4)) = (u8)(LATE >> 8); RB(REG(5)) = 0; RB(REG(7)) = 0x30;
    CK(wait_ready(), 561); EQ(RB(REG(7)), 0x58, 562);
    for (i = 0; i < 128; i++) RL(REG(0)) = 0x5A5A0000ul + i;
    CK(wait_ready(), 563); EQ(RB(REG(7)), 0x71, 564); EQ(RB(REG(1)), 0x04, 565);   /* DF and ERR; ABRT */
    RB(REG(2)) = 1; RB(REG(3)) = (u8)LATE; RB(REG(7)) = 0x20;                      /* the next command clears them */
    CK(wait_ready(), 566); EQ(RB(REG(7)), 0x58, 567);
    for (i = 0; i < 128; i++) RL(BUF + 4 * i) = RL(REG(0));
    CK(same_as_card(BUF, LATE, 1), 568);                                           /* (the bench's card did not store it) */
    CK(wait_ready(), 569); EQ(RB(REG(7)), 0x50, 570);
    RB(REG(2)) = 1; RB(REG(3)) = (u8)(LATE + 8); RB(REG(7)) = 0x30;                /* a good write: its own old contents */
    CK(wait_ready(), 571); EQ(RB(REG(7)), 0x58, 572);
    for (i = 0; i < 512; i += 2) RW(REG(0)) = (u16)((card_byte((LATE + 8) * 512 + i) << 8) | card_byte((LATE + 8) * 512 + i + 1));
    CK(wait_ready(), 573); EQ(RB(REG(7)), 0x50, 574);
    pattern(BUF, 6 * 512, 0x4000);
    r = io(1, u0, BUF, LATE - 2, 6);                                               /* the driver's write: two before it, it, three behind */
    CK(wait_ready(), 575); EQ(RB(REG(7)), 0x71, 576); EQ(RB(REG(1)), 0x04, 577);
    EQ(io(0, u0, BUF + 0x10000, LATE - 2, 6), 0, 578);
    for (i = 0; i < 6 * 512; i++) if (i < 1024 || i >= 1536) EQ(RB(BUF + 0x10000 + i), RB(BUF + i), 579);
    CK(same_as_card(BUF + 0x10000 + 1024, LATE, 1), 580);
    puts_("  a sector the card takes and then fails: status $71, error $04 at the command's end; the driver's write routine returns ");
    putdec(r); puts_("\n");

    /* 5. the RESET instruction inside a read of several blocks (the card's stream is open) */
    CK(wait_ready(), 600);
    RB(REG(6)) = 0xE0; RB(REG(2)) = 8; RB(REG(3)) = 50; RB(REG(4)) = 0; RB(REG(5)) = 0; RB(REG(7)) = 0x20;
    CK(wait_ready(), 601); EQ(RB(REG(7)), 0x58, 602);
    for (i = 0; i < 256; i++) RW(BUF + 2 * i) = RW(REG(0));
    CK(same_as_card(BUF, 50, 1), 603);
    CK(wait_ready(), 604); EQ(RB(REG(7)), 0x58, 605);            /* the second block waits */
    do_reset();
    autoconfig(620);
    EQ(RB(REG(7)), 0xFF, 638); EQ(RB(ROMAT), 0xF3, 639);         /* RESET: the ROM is at every address again */
    RB(BOARD + 0x2C00) = 0xE0;                                   /* a write to the second channel's device register: the registers, unchanged */
    CK(wait_ready(), 640);
    EQ(RB(REG(7)), 0x50, 641); EQ(RB(REG(2)), 1, 642); EQ(RB(REG(3)), 1, 643); EQ(RB(REG(1)), 1, 644);    /* the signature */
    RB(REG(6)) = 0xE0; RB(REG(2)) = 1; RB(REG(3)) = 60; RB(REG(4)) = 0; RB(REG(5)) = 0; RB(REG(7)) = 0x20;
    CK(wait_ready(), 645); EQ(RB(REG(7)), 0x58, 646);
    for (i = 0; i < 128; i++) RL(BUF + 4 * i) = RL(REG(0));
    CK(same_as_card(BUF, 60, 1), 647);
    CK(wait_ready(), 648); EQ(RB(REG(7)), 0x50, 649);
    pattern(BUF, 512, 0x3000);
    RB(REG(2)) = 1; RB(REG(3)) = 61; RB(REG(7)) = 0x30;
    CK(wait_ready(), 650); EQ(RB(REG(7)), 0x58, 651);
    for (i = 0; i < 128; i++) RL(REG(0)) = RL(BUF + 4 * i);
    CK(wait_ready(), 652); EQ(RB(REG(7)), 0x50, 653);
    RB(REG(2)) = 2; RB(REG(3)) = 61; RB(REG(7)) = 0x20;
    CK(wait_ready(), 654);
    for (i = 0; i < 256; i++) RW(BUF + 0x1000 + 2 * i) = RW(REG(0));
    CK(is_pattern(BUF + 0x1000, 512, 0x3000), 655);
    CK(wait_ready(), 656);
    for (i = 0; i < 256; i++) RW(BUF + 0x1000 + 2 * i) = RW(REG(0));
    CK(same_as_card(BUF + 0x1000, 62, 1), 657);
    puts_("  RESET inside a read: the boards come again, the disk starts clean, a read and a write by hand good\n");

    /* 6. the held read of the status, and what goes on during it */
    { u32 j, held80 = 0;
      for (j = 0; j < 4; j++) {
        u8 s1, s2;
        CK(wait_ready(), 700);
        RB(REG(6)) = 0xE0; RB(REG(2)) = 1; RB(REG(3)) = (u8)(70 + 16 * j); RB(REG(4)) = 0; RB(REG(5)) = 0; RB(REG(7)) = 0x20;   /* (16 apart: not the sector behind the last, which revision 12 has read ahead and gives without being busy) */
        for (i = 0; i < 8; i++) RW(0x00020000ul + 0x100 * j + 2 * i) = (u16)(0x6000 + 16 * j + i);   /* queued: the core runs on */
        s1 = RB(REG(7));                                         /* held while the disk is busy; the queue empties meanwhile */
        EQ(RB(REG(1)), 0, 701);                                  /* the error register, the count and the device: never held */
        EQ(RB(REG(2)), 1, 702); EQ(RB(REG(6)), 0xE0, 703);
        { u32 v = RL(REG(6) + 0x1FE);                            /* a long word, device and status: never held */
          EQ(v & 0xFFFF00FFul, 0xE0FF00FFul, 704); CK((v & 0xFF00) == 0x8000 || (v & 0xFF00) == 0x5800, 714); }
        s2 = RB(REG(7));
        if (s1 == 0x80) held80++;
        CK(s1 == 0x80 || s1 == 0x58, 705); CK(s2 == 0x80 || s2 == 0x58, 706);
        CK(wait_ready(), 707); EQ(RB(REG(7)), 0x58, 708);
        for (i = 0; i < 128; i++) RL(BUF + 4 * i) = RL(REG(0));
        CK(same_as_card(BUF, 70 + 16 * j, 1), 709);
        CK(wait_ready(), 710); EQ(RB(REG(7)), 0x50, 711);
        for (i = 0; i < 8; i++) EQ(RW(0x00020000ul + 0x100 * j + 2 * i), 0x6000 + 16 * j + i, 712);
      }
      CK(held80 >= 1, 713);                                      /* the first read after a command found the disk busy */
      puts_("  the status read at once after a command, with eight Chip RAM writes in the queue: the sector good, the writes there\n");
    }
#endif
    puts_("PASS\n");
    return 0;
#endif
}
