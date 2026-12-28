/*
 * chipprobe: small drawing loops into Chip RAM that time themselves with the beam counter (session R1,
 * 28 December 2026).  Written from scratch for this project; the loops are tests.s, which the simulation runs
 * too (tools/chipprobe/README.md).  It uses exec.library, dos.library and graphics.library only.
 *
 * What it does: takes the display away from the system for about three seconds (LoadView(0), interrupts off),
 * runs every loop with four displays of its own (no bitplane DMA; 4, 5 and 6 bitplanes of 320 by 256), gives
 * the display back and prints one line per loop: the clocks of 7M (0.141 us on a PAL machine) that the loop
 * took with each display.  The same text goes into the file chipprobe.txt of the current directory (RAM: if
 * that cannot be written).  It changes no setting of the machine and writes nowhere else.
 */
typedef unsigned long u32; typedef unsigned short u16; typedef unsigned char u8;
extern u32 libcall(void *base, int lvo, u32 d0, u32 d1, u32 d2, u32 d3, u32 a0, u32 a1);
extern void cp_call(void *chip, u32 *results);
extern const char cp_names[]; extern const u16 cp_ops[];
extern void *execbase;
#define TESTS 18
#define MODES 4
#define X(l, d0, d1, a0, a1) libcall(execbase, l, (u32)(d0), (u32)(d1), 0, 0, (u32)(a0), (u32)(a1))
#define D(l, d1, d2, d3) libcall(dos, l, 0, (u32)(d1), (u32)(d2), (u32)(d3), 0, 0)
#define G(l, a1) libcall(gfx, l, 0, 0, 0, 0, 0, (u32)(a1))
static void *dos, *gfx;
static char text[4096]; static u32 tn;
static u32 res[MODES * TESTS * 2];
static void ch(char c) { if (tn < sizeof text) text[tn++] = c; }
static void str(const char *s) { while (*s) ch(*s++); }
static void dec(u32 v, int w) { char t[12]; int i = 0; do t[i++] = (char)('0' + v % 10); while (v /= 10); while (w-- > i) ch(' '); while (i) ch(t[--i]); }
static void hex(u32 v, int n) { while (n--) ch("0123456789ABCDEF"[(v >> (4 * n)) & 15]); }
static u32 slots(u32 x) { return ((x >> 8) & 0x1FF) * 227 + (x & 0xFF); }

u32 chipprobe_main(void)
{
    volatile u16 *cu = (volatile u16 *)0xDFF000;
    u8 *chip; u32 view, out, f; u16 dma, pal; int t, m, i;
    const char *where = "chipprobe.txt";
    dos = (void *)X(-552, 0, 0, 0, "dos.library");
    if (!dos) return 20;
    out = D(-60, 0, 0, 0);
    gfx = (void *)X(-552, 0, 0, 0, "graphics.library");
    chip = (u8 *)X(-198, 65536, 0x10002, 0, 0);                 /* AllocMem: Chip RAM, cleared */
    if (!gfx || !chip) { D(-48, out, "chipprobe: no graphics.library or no 64 KB of Chip RAM\n", 55); return 20; }
    pal = *(u16 *)((u8 *)gfx + 206) & 4;
    view = *(u32 *)((u8 *)gfx + 34);                             /* the view that is shown now */
    G(-456, 0); G(-228, 0);                                      /* OwnBlitter, WaitBlit */
    G(-222, 0); G(-270, 0); G(-270, 0);                          /* LoadView(0), WaitTOF twice */
    X(-132, 0, 0, 0, 0); X(-120, 0, 0, 0, 0);                    /* Forbid, Disable */
    dma = cu[0x002 / 2];
    cp_call(chip, res);
    cu[0x096 / 2] = 0x01A0;
    cu[0x096 / 2] = 0x8000 | (dma & 0x03FF);
    cu[0x080 / 2] = (u16)(*(u32 *)((u8 *)gfx + 38) >> 16);       /* the system's copper list again */
    cu[0x082 / 2] = (u16)*(u32 *)((u8 *)gfx + 38);
    cu[0x088 / 2] = 0;
    X(-126, 0, 0, 0, 0); X(-138, 0, 0, 0, 0);                    /* Enable, Permit */
    G(-222, view); G(-270, 0); G(-270, 0);
    G(-462, 0);                                                  /* DisownBlitter */

    str("chipprobe 1: drawing loops into Chip RAM\n");
    str("in clocks of 7M (0.141 us each)\n");
    str("program at $"); hex((u32)chipprobe_main, 8); str(", Chip RAM at $"); hex((u32)chip, 8); ch('\n');
    str("AttnFlags $"); hex(*(u16 *)((u8 *)execbase + 296), 4); str(pal ? ", PAL\n" : ", NOT PAL: the figures are not right\n");
    str("loop      count  no DMA 4 planes 5 planes 6 planes\n");
    for (t = 0; t < TESTS; t++) {
        for (i = 0; i < 8; i++) ch(cp_names[8 * t + i]);
        dec(cp_ops[t], 7);
        for (m = 0; m < MODES; m++) {
            u32 a = res[2 * (m * TESTS + t)], b = res[2 * (m * TESTS + t) + 1];
            dec(2 * (slots(b) - slots(a)), m ? 9 : 8);
        }
        ch('\n');
    }
    D(-48, out, text, tn);
    f = D(-30, where, 1006, 0);
    if (!f) f = D(-30, where = "RAM:chipprobe.txt", 1006, 0);
    if (f) {
        D(-48, f, text, tn); D(-36, f, 0, 0);
        tn = 0; str("(this text is in the file "); str(where); str(")\n"); D(-48, out, text, tn);
    }
    X(-210, 65536, 0, 0, chip);                                  /* FreeMem */
    X(-414, 0, 0, 0, gfx); X(-414, 0, 0, 0, dos);
    return 0;
}
