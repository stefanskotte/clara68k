/*
 * lide_run: runs code of lide.rom (LIV2's lide.device, Release-40.12, GPL-2.0-only, not in this repository)
 * on the IDE board's reference model (ide_model.c), with Musashi as the processor.  Original work for the
 * clean-room 68020 project.  Musashi (MIT licence) is built from ~/Devel/m68k-ref/Musashi and used through
 * its public API.
 *
 * What runs is the ROM's own code, fetched from the model the way the Amiga fetches it:
 *   1. this program does expansion.library's part: it reads the boot image by nibbles at the boot vector;
 *   2. the image's configuration routine and its resident's init routine run (the ROM's loader): the loader
 *      reads the driver from the board, relocates it and hands its resident to InitResident;
 *   3. the driver's own routines for one drive are called as the driver's task calls them: the set-up of a
 *      drive (probe, IDENTIFY DEVICE, SET MULTIPLE MODE), reads and writes.
 * There is no Amiga here: exec is three stand-ins (AllocMem, FreeMem, DoIO for the timer; InitResident
 * only notes the resident).  The driver's task, its message port, the partition mounter and everything
 * of AmigaDOS do not run.  The four entry offsets below are places in Release-40.12's driver, found by
 * disassembly (docs/STUDY_IDE.md section 8); another release has other offsets.
 *
 * usage: lide_run lide.rom        prints what happened and PASS or FAIL; exit code 0 or 1
 */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <stdint.h>
#include "m68k.h"
#include "ide_model.h"

#define RAMSZ  0x200000u
#define BOARD  0x00E90000u
#define EXEC   0x00001000u
#define CFGDEV 0x00003000u
#define TASK   0x00003800u
#define TIMER  0x00003900u
#define DIAG   0x00010000u
#define HEAP   0x00020000u
#define BUF    0x00100000u
#define STACK  0x000FF000u
#define STOP   0x00F00000u

#define DRV_INIT_UNIT 0x0f70u      /* (unit, base of the command block): 1 if a disk is there */
#define DRV_READ      0x1362u      /* (buffer, LBA upper, LBA lower, sectors, unit): 0 if good */
#define DRV_WRITE     0x1654u
#define DRV_METHOD    0x0f16u      /* (unit, 1): long word moves in place of MOVEM */

#define SECT 8192u
static uint8_t ram[RAMSZ], rom[IDE_ROM_SIZE], disk[SECT * 512], copy[SECT * 512];
static ide_model M;
static int done, fails, checks;
static unsigned heap = HEAP, resident;
static unsigned long waits, wait_us, board_acc[2][5], b_odd, b_in;   /* b_odd: reads of the board at odd addresses; b_in: inside $1000-$2FFF */

static void die(const char *s, unsigned a)
{
    printf("FAIL: %s %08x at pc %08x\n", s, a, m68k_get_reg(NULL, M68K_REG_PPC));
    exit(1);
}
static void ck(int ok, const char *what, long a, long b)
{
    checks++;
    if (!ok) { fails++; printf("  FAIL: %s (%lx, %lx)\n", what, a, b); }
}
#define CK(c, w)    ck((c), w, 0, 0)
static void eq(long a, long b, const char *what) { ck(a == b, what, a, b); }
#define EQ(a, b, w) eq((long)(a), (long)(b), w)

static unsigned rd(unsigned a, int n)
{
    unsigned v = 0; int i;
    a &= 0xffffffffu;
    if (a - BOARD < IDE_BOARD_SIZE) { board_acc[0][n]++; if (a & 1) b_odd++; if (a - BOARD - 0x1000 < 0x2000) b_in++; return ide_read(&M, a - BOARD, n); }
    if (a == 0xbfe001) return 0;
    if (a - STOP < 16) return 0x4e714e71u >> (8 * (4 - n));
    if (a + n > RAMSZ) die("read outside the memory", a);
    for (i = 0; i < n; i++) v = (v << 8) | ram[a + i];
    return v;
}
static void wr(unsigned a, int n, unsigned v)
{
    int i;
    if (a - BOARD < IDE_BOARD_SIZE) { board_acc[1][n]++; ide_write(&M, a - BOARD, n, v); return; }
    if ((a & 0xfff000) == 0xdff000) return;
    if (a + n > RAMSZ) die("write outside the memory", a);
    for (i = 0; i < n; i++) ram[a + i] = (uint8_t)(v >> (8 * (n - 1 - i)));
}
unsigned int m68k_read_memory_8(unsigned int a)  { return rd(a, 1); }
unsigned int m68k_read_memory_16(unsigned int a) { return rd(a, 2); }
unsigned int m68k_read_memory_32(unsigned int a) { return rd(a, 4); }
void m68k_write_memory_8(unsigned int a, unsigned int v)  { wr(a, 1, v); }
void m68k_write_memory_16(unsigned int a, unsigned int v) { wr(a, 2, v); }
void m68k_write_memory_32(unsigned int a, unsigned int v) { wr(a, 4, v); }
unsigned int m68k_read_disassembler_8(unsigned int a)  { return rd(a, 1); }
unsigned int m68k_read_disassembler_16(unsigned int a) { return rd(a, 2); }
unsigned int m68k_read_disassembler_32(unsigned int a) { return rd(a, 4); }

/* exec's stand-ins: an RTS lies at every entry, and this runs before it */
static void hook(unsigned int pc)
{
    unsigned lvo, a1, d0;
    if (pc == STOP) { done = 1; m68k_end_timeslice(); return; }
    if (pc >= EXEC || pc < EXEC - 0x400) return;
    lvo = EXEC - pc;
    a1 = m68k_get_reg(NULL, M68K_REG_A1); d0 = m68k_get_reg(NULL, M68K_REG_D0);
    switch (lvo) {
    case 198:                                   /* AllocMem */
        d0 = (d0 + 7) & ~7u;
        if (heap + d0 > BUF) die("out of memory", d0);
        memset(ram + heap, 0, d0);
        m68k_set_reg(M68K_REG_D0, heap); heap += d0;
        break;
    case 210: break;                            /* FreeMem */
    case 456:                                   /* DoIO: the timer */
        if (rd(a1 + 28, 2) != 9) die("DoIO with command", rd(a1 + 28, 2));
        waits++; wait_us += rd(a1 + 32, 4) * 1000000ul + rd(a1 + 36, 4);
        m68k_set_reg(M68K_REG_D0, 0);
        break;
    case 102: resident = a1; m68k_set_reg(M68K_REG_D0, 0); break;   /* InitResident */
    default: die("a library call this program has no stand-in for, offset", lvo);
    }
}

static unsigned call(unsigned pc, int nargs, const unsigned *args)
{
    unsigned sp = STACK; int i; long budget = 4000000;
    for (i = nargs - 1; i >= 0; i--) { sp -= 4; wr(sp, 4, args[i]); }
    sp -= 4; wr(sp, 4, STOP);
    m68k_set_reg(M68K_REG_SP, sp); m68k_set_reg(M68K_REG_PC, pc); m68k_set_reg(M68K_REG_A6, EXEC);
    done = 0;
    while (!done && budget-- > 0) m68k_execute(1000);
    if (!done) die("the routine did not return, entered at", pc);
    return m68k_get_reg(NULL, M68K_REG_D0);
}

static unsigned new_unit(unsigned at, int drive, unsigned shadow)
{
    memset(ram + at, 0, 136);
    wr(at + 8, 4, EXEC); wr(at + 12, 4, TASK); wr(at + 72, 4, shadow);
    wr(at + 98, 2, 1); wr(at + 133, 1, drive ? 0x00 : 0x80);
    return at;
}

#define BIGN 64
static struct { uint64_t lba; uint8_t d[512]; } big[BIGN];
static int bign;
static int big_card(void *ctx, uint64_t lba, uint8_t *s, int write)
{
    int i;
    (void)ctx;
    for (i = 0; i < bign; i++) if (big[i].lba == lba) break;
    if (write) { if (i == bign) { if (bign == BIGN) return 1; big[bign++].lba = lba; } memcpy(big[i].d, s, 512); }
    else if (i < bign) memcpy(s, big[i].d, 512);
    else for (i = 0; i < 512; i++) s[i] = (uint8_t)((lba >> (8 * (i & 3))) ^ i);
    return 0;
}

/* a card that takes sector 3000 when it is written and fails afterwards: only its status says so, after the write */
static int late_card(void *ctx, uint64_t lba, uint8_t *s, int write)
{
    (void)ctx;
    if (write && lba == 3000) return 2;
    if (write) memcpy(disk + lba * 512, s, 512); else memcpy(s, disk + lba * 512, 512);
    return 0;
}

static unsigned code;                            /* where the loader put the driver */
static unsigned io(int write, unsigned unit, unsigned buf, uint64_t lba, unsigned n)
{
    unsigned a[5] = { buf, (unsigned)(lba >> 32), (unsigned)lba, n, unit };
    return call(code + (write ? DRV_WRITE : DRV_READ), 5, a) & 0xff;
}
static void pattern(unsigned buf, unsigned n, unsigned seed)
{
    unsigned i;
    for (i = 0; i < n; i++) { seed = seed * 1103515245u + 12345u; ram[buf + i] = (uint8_t)(seed >> 16); }
}
/* The driver does not read the status after the last block of a write.  The hardware goes on by itself; the
   model's time passes with status reads, so this program lets it pass before it looks at the card. */
static void settle(void)
{
    int i;
    for (i = 0; i < 100 && (ide_read(&M, 0x1E00, 1) & IDE_BSY); i++) ;
}
static void rw_round(unsigned u, const char *how)
{
    unsigned long t0 = wait_us;
    char w[160];
    EQ(io(0, u, BUF, 0, 1), 0, "a read of sector 0"); CK(memcmp(ram + BUF, copy, 512) == 0, "sector 0 as on the card");
    EQ(io(0, u, BUF, 100, 300), 0, "a read of 300 sectors"); CK(memcmp(ram + BUF, copy + 100 * 512, 300 * 512) == 0, "300 sectors as on the card");
    pattern(BUF, 7 * 512, heap + (unsigned)M.data_words);
    EQ(io(1, u, BUF, 1000, 7), 0, "a write of 7 sectors"); memcpy(copy + 1000 * 512, ram + BUF, 7 * 512);
    pattern(BUF + 0x8001, 258 * 512, 99 + (unsigned)M.data_words);
    EQ(io(1, u, BUF + 0x8001, 2000, 258), 0, "a write of 258 sectors from an odd address"); memcpy(copy + 2000 * 512, ram + BUF + 0x8001, 258 * 512);
    settle();
    CK(memcmp(disk, copy, sizeof disk) == 0, "the card after the writes");
    EQ(io(0, u, BUF + 0x40001, 998, 12), 0, "a read to an odd address"); CK(memcmp(ram + BUF + 0x40001, copy + 998 * 512, 12 * 512) == 0, "12 sectors as on the card");
    EQ(io(0, u, BUF, SECT - 1, 2) != 0, 1, "a read over the end of the card is an error");
    snprintf(w, sizeof w, "no long wait in this round (%s)", how);
    CK(wait_us - t0 < 100000, w);
    printf("  %-32s good; timer waits so far %lu (%lu us)\n", how, waits, wait_us);
}

int main(int argc, char **argv)
{
    FILE *f;
    unsigned i, a, u0, u1, size, init, args[2], r;
    unsigned long rr, re;
    if (argc < 2 || !(f = fopen(argv[1], "rb")) || fread(rom, 1, sizeof rom, f) != sizeof rom) { printf("FAIL: cannot read the ROM\n"); return 1; }
    fclose(f);
    for (i = 0; i < sizeof disk; i++) disk[i] = (uint8_t)((i * 2654435761u) >> 13);
    memcpy(disk, "RDSK", 4); memcpy(copy, disk, sizeof disk);
    ide_init(&M, rom, disk, SECT);
    for (a = EXEC - 0x400; a < EXEC; a += 2) wr(a, 2, 0x4e75);
    wr(4, 4, EXEC);
    wr(TASK + 40, 4, TIMER);
    /* The ConfigDev, as Commodore's public layout has it (libraries/configvars.h, libraries/configregs.h): the node
       (14 bytes), cd_Flags at 14 (2: nobody has claimed the board yet), then struct ExpansionRom at 16: er_Type 16,
       er_Product 17, er_Flags 18, er_Manufacturer 20 (a word), er_SerialNumber 22 (a long word), er_InitDiagVec 26
       (a word), four reserved bytes; cd_BoardAddr 32, cd_BoardSize 36, cd_SlotAddr 40, cd_SlotSize 42.  Until
       26 December 2026 this bench had the serial number at 24 and the boot vector at 28, two bytes too far: the
       word at 26, which the loader takes, was then 1 and not the boot vector (docs/LOG.md, session I1). */
    wr(CFGDEV + 14, 1, 2);
    wr(CFGDEV + 16, 1, 0xD1); wr(CFGDEV + 17, 1, 7); wr(CFGDEV + 18, 1, 0); wr(CFGDEV + 20, 2, 5194);
    wr(CFGDEV + 22, 4, IDE_SERIAL); wr(CFGDEV + 26, 2, IDE_DIAGVEC);
    wr(CFGDEV + 32, 4, BOARD); wr(CFGDEV + 36, 4, IDE_BOARD_SIZE); wr(CFGDEV + 40, 2, BOARD >> 16); wr(CFGDEV + 42, 2, 1);
    m68k_init(); m68k_set_cpu_type(M68K_CPU_TYPE_68020); m68k_set_instr_hook_callback(hook);
    wr(0, 4, STACK); m68k_pulse_reset();

    printf("lide.rom on the IDE board's model (a card of %u sectors)\n", SECT);
    /* 1. expansion.library's part: the boot image, by nibbles, from the boot vector */
#define NIB(k) ((rd(BOARD + IDE_DIAGVEC + 4 * (k), 1) & 0xf0) | (rd(BOARD + IDE_DIAGVEC + 4 * (k) + 2, 1) >> 4))
    EQ(NIB(0), 0x10, "the boot image is read by nibbles and called at configuration time");
    size = (NIB(2) << 8) | NIB(3);
    EQ(size, 1000, "the boot image's size");
    for (i = 0; i < size; i++) ram[DIAG + i] = (uint8_t)NIB(i);
    m68k_set_reg(M68K_REG_A0, BOARD); m68k_set_reg(M68K_REG_A2, DIAG); m68k_set_reg(M68K_REG_A3, CFGDEV);
    EQ(call(DIAG + rd(DIAG + 4, 2), 0, NULL), 1, "the configuration routine returns 1");
    EQ(rd(CFGDEV + 20, 2), 5194, "it leaves the board's numbers alone");
    /* 2. the image's resident: the loader */
    for (a = DIAG, init = 0; a < DIAG + size; a += 2) if (rd(a, 2) == 0x4afc && rd(a + 2, 4) == a) { init = rd(a + 22, 4); break; }
    CK(init != 0, "a resident is in the boot image");
    rr = M.rom_reads; re = M.rom_even; b_odd = b_in = 0;
    m68k_set_reg(M68K_REG_D0, 0); m68k_set_reg(M68K_REG_A0, 0);
    call(init, 0, NULL);
    CK(resident != 0, "the loader hands a resident to InitResident");
    EQ(M.reg_reads + M.reg_writes, 0, "the loader touches no register of the disk");
    EQ(M.odd_access, 0, "no misaligned access");
    CK(resident && strcmp((char *)ram + rd(resident + 14, 4), "lide.device") == 0, "the resident is lide.device");
    /* (the boot vector is 8, not 1 or $0100: the loader reads at even addresses, from $2000 on; the ROM is there
       because nothing has written to a register since RESET: specification 2) */
    CK(M.rom_reads - rr > 20000, "the loader read the driver from the ROM");
    EQ(b_odd, 0, "it read no byte at an odd address");
    EQ(M.rom_even - re, b_in, "every byte it read inside $1000-$2FFF came from the ROM");
    CK(b_in > 2000, "and it read there (the driver's first 4 KB lie at $2000-$2FFF)");
    EQ(M.rom_all, 1, "after the loader the ROM is still at every address: it wrote nothing");
    printf("  the loader read %lu bytes of the ROM at even addresses (%lu of them at the registers' addresses) and loaded \"%s\"\n", M.rom_reads - rr, M.rom_even - re,
           resident ? (char *)ram + rd(resident + 18, 4) : "?");
    if (fails) { printf("FAIL: %d of %d checks\n", fails, checks); return 1; }
    code = resident - 4;

    /* 3. the driver's set-up of the drives, in the order of its task: channel 1, drive 0 and drive 1 */
    u0 = new_unit(0x3100, 0, TASK + 52); u1 = new_unit(0x3200, 1, TASK + 52);
    args[0] = u0; args[1] = BOARD + 0x1000;
    EQ(call(code + DRV_INIT_UNIT, 2, args) & 0xff, 1, "drive 0 is found");
    EQ(M.rom_all, 0, "the driver's first write to a register has put the registers in the ROM's place");
    EQ(M.cmds[0xEC], 1, "one IDENTIFY DEVICE"); EQ(M.cmds[0xC6], 1, "one SET MULTIPLE MODE"); EQ(M.mult, 4, "blocks of 4 sectors");
    EQ(rd(u0 + 116, 4), SECT, "the size the driver took"); EQ(rd(u0 + 133, 1) & 0x57, 0x56, "the driver's flags: there, LBA, multiple, no 48 bits");
    EQ(rd(u0 + 100, 2), 16, "heads"); EQ(rd(u0 + 102, 2), 63, "sectors a track"); EQ(rd(u0 + 108, 4), SECT / 1008, "cylinders");
    printf("  drive 0: found, %u sectors, %u/%u/%u, blocks of %u; timer waits %lu (%lu us)\n", rd(u0 + 116, 4), rd(u0 + 108, 4), rd(u0 + 100, 2), rd(u0 + 102, 2), rd(u0 + 132, 1), waits, wait_us);
    args[0] = u1;
    EQ(call(code + DRV_INIT_UNIT, 2, args) & 0xff, 0, "drive 1 is not there");
    CK(wait_us < 100000, "and finding that out takes under 0.1 s of timer waits");
    printf("  drive 1: not there; timer waits %lu (%lu us)\n", waits, wait_us);
    { unsigned long w0 = waits;
      for (i = 0; i < 2; i++) { args[0] = new_unit(0x3300, (int)i, TASK + 53); args[1] = BOARD + 0x2000; EQ(call(code + DRV_INIT_UNIT, 2, args) & 0xff, 0, "nothing on the second channel"); }
      EQ(waits, w0, "and that costs no timer wait"); }
    printf("  second channel: nothing, no wait\n");

    /* 4. reads and writes */
    rw_round(u0, "MOVEM");
    args[0] = u0; args[1] = 1; call(code + DRV_METHOD, 2, args);
    rw_round(u0, "long word moves");
    M.busy_reads = 3;
    rw_round(u0, "long word moves, a slow card");
    M.busy_reads = 0;
    EQ(M.odd_access, 0, "no misaligned access to the board");

    /* 4b. a write that the card takes and fails afterwards (its status, read after the write: specification 7).
       The board shows it in the task file when the command ends.  What the driver's routine returns is printed:
       it is the driver's business and is not judged here. */
    { unsigned st, er, r2;
      M.card = late_card;
      pattern(BUF, 300 * 512, 777);
      r = io(1, u0, BUF, 2997, 4); settle(); st = rd(BOARD + 0x1E00, 1); er = rd(BOARD + 0x1200, 1);
      EQ(st, 0x71, "a failed write in the command's last block: the status afterwards"); EQ(er, 0x04, "and the error register");
      r2 = io(1, u0, BUF, 2990, 300); settle();
      EQ(rd(BOARD + 0x1E00, 1), 0x50, "a failed write in the first of two commands: the second command ends good");
      printf("  a card that fails a sector after taking it: the task file shows $%02X, error $%02X; the driver's write routine returns %u\n"
             "    (and %u when the sector is in the first of the two commands of a write of 300 sectors)\n", st, er, r, r2);
      r = io(0, u0, BUF + 0x40000, 2990, 300); EQ(r, 0, "the read after it");
      CK(memcmp(ram + BUF + 0x40000, ram + BUF, 10 * 512) == 0 && memcmp(ram + BUF + 0x40000 + 11 * 512, ram + BUF + 11 * 512, 289 * 512) == 0,
         "every other sector of the write is on the card");
      CK(memcmp(ram + BUF + 0x40000 + 10 * 512, copy + 3000 * 512, 512) == 0, "the failed sector is as it was"); }

    printf("  commands the driver sent:");
    for (i = 0; i < 256; i++) if (M.cmds[i]) printf(" $%02X x%u", i, M.cmds[i]);
    printf("\n  accesses to the board: reads %lu bytes, %lu words, %lu long words; writes %lu bytes, %lu words, %lu long words\n",
           board_acc[0][1], board_acc[0][2], board_acc[0][4], board_acc[1][1], board_acc[1][2], board_acc[1][4]);
    for (i = 0; i < 256; i++) if (M.cmds[i] && i != 0xEC && i != 0xC6 && i != 0xC4 && i != 0xC5) EQ(i, 0, "a command outside the list");
    EQ(M.aborted[0xC4], 3, "the three reads over the end were refused");

    /* 5. no card; a card above 128 GB */
    { unsigned long w0 = waits;
      ide_init(&M, rom, NULL, 0);
      for (i = 0; i < 2; i++) { args[0] = new_unit(0x3400, (int)i, TASK + 54); args[1] = BOARD + 0x1000; EQ(call(code + DRV_INIT_UNIT, 2, args) & 0xff, 0, "no card: no drive"); }
      EQ(waits, w0, "no card: no timer wait");
      printf("  no card: no drive, no wait\n"); }
    ide_init(&M, rom, disk, (uint64_t)1 << 29); M.card = big_card;
    u0 = new_unit(0x3500, 0, TASK + 55); args[0] = u0; args[1] = BOARD + 0x1000;
    EQ(call(code + DRV_INIT_UNIT, 2, args) & 0xff, 1, "a card of 256 GB is found");
    EQ(rd(u0 + 133, 1) & 0x57, 0x57, "the driver's flags: 48 bits"); EQ(rd(u0 + 112, 4), 0, "size, upper"); EQ(rd(u0 + 116, 4), 1u << 29, "size, lower");
    pattern(BUF, 9 * 512, 4242); memcpy(copy, ram + BUF, 9 * 512);
    r = io(1, u0, BUF, ((uint64_t)1 << 28) + 12345, 9); EQ(r, 0, "a write above 128 GB");
    settle();
    r = io(0, u0, BUF + 0x10000, ((uint64_t)1 << 28) + 12345, 9); EQ(r, 0, "a read above 128 GB");
    CK(memcmp(ram + BUF + 0x10000, copy, 9 * 512) == 0, "the data written above 128 GB");
    EQ(big[0].lba, ((uint64_t)1 << 28) + 12345, "and it went to that sector");
    CK(M.cmds[0x29] && M.cmds[0x39] && !M.cmds[0xC4] && !M.cmds[0xC5], "by READ and WRITE MULTIPLE EXT");
    printf("  a card of 256 GB: found, $29 x%u, $39 x%u\n", M.cmds[0x29], M.cmds[0x39]);

    if (fails) { printf("FAIL: %d of %d checks\n", fails, checks); return 1; }
    printf("PASS %d checks\n", checks);
    return 0;
}
