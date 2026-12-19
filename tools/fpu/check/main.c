/* tools/fpu/check/main.c: fpucheck, a short check that the FPU is there and right (19 December 2026).
 *
 * For the owner's Amiga with the new core: what exec found (AttnFlags), FNOP, the frame FSAVE writes, about a hundred
 * instructions whose results a real MC68882 gave (tests/fpu/chip/, chosen by mkcheck.py), and the probe's ten timing
 * loops.  Everything is printed and also written to fpucheck.txt.
 *
 * Only exec, dos and timer.device are used, and no C library.  Nothing here needs Kickstart 2: it runs under 1.3 too
 * (without the times, which need timer.device 36).  The compiler must not make FPU code of its own: every FPU
 * instruction is in check.s or cases.s.
 */
typedef unsigned long u32;
typedef unsigned short u16;
typedef unsigned char u8;

struct kase {
    void (*stub)(void);
    u32 fpcr, fpsr, fp0[3], fp1[3], mem[3], moff;       /* before */
    u32 gfp[3], gfpsr, gmem[3];                         /* afterwards (check.s knows the offsets up to here) */
    u32 kind, n, xfp[3], xfpsr, xmem[3], chip[3];       /* expected; chip: what the 68882 gave (kind 2: differs from xfp) */
    const char *name;
};
extern struct kase cases[];
extern u32 ncases;
extern u32 ck_call(void (*)(void), void *), ck_vec, ck_frame[];
extern void ck_run(void), ck_fnop(void), ck_fsave(void), ck_trap(void);
extern u32 tm_run(void *, void (*)(void)), tm_freq;
extern void (*const tm_body[10])(void);

/* ---- AmigaOS ---------------------------------------------------------------------------------- */
#define EXEC (*(void **)4)
static void *dos;

static void *call_openlib(const char *n, u32 v)
{
    register void *a6 __asm__("a6") = EXEC; register const char *a1 __asm__("a1") = n;
    register u32 d0 __asm__("d0") = v;
    __asm__ volatile("jsr -552(%%a6)" : "+r"(d0), "+r"(a1) : "r"(a6) : "d1", "a0", "cc", "memory");
    return (void *)d0;
}
static u32 ex_a0a1(int kind, void *x)           /* 0 WaitPort(a0), 1 GetMsg(a0), 2 ReplyMsg(a1), 3 CloseLibrary(a1), 4 FindTask(a1), 5 CloseDevice(a1) */
{
    register void *a6 __asm__("a6") = EXEC; register void *a0 __asm__("a0") = x; register void *a1 __asm__("a1") = x;
    register u32 d0 __asm__("d0") = 0;
#define GO(o) __asm__ volatile("jsr " #o "(%%a6)" : "+r"(d0), "+r"(a0), "+r"(a1) : "r"(a6) : "d1", "cc", "memory"); break
    switch (kind) {
    case 0: GO(-384);
    case 1: GO(-372);
    case 2: GO(-378);
    case 3: GO(-414);
    case 5: GO(-450);
    default: GO(-294);
    }
#undef GO
    return d0;
}
static u32 call_opendev(const char *n, void *req)      /* OpenDevice(name, unit 0, request, no flags): 0 if it opened */
{
    register void *a6 __asm__("a6") = EXEC; register const char *a0 __asm__("a0") = n; register void *a1 __asm__("a1") = req;
    register u32 d0 __asm__("d0") = 0; register u32 d1 __asm__("d1") = 0;
    __asm__ volatile("jsr -444(%%a6)" : "+r"(d0), "+r"(d1), "+r"(a0), "+r"(a1) : "r"(a6) : "cc", "memory");
    return d0;
}
static u32 dos3(int kind, u32 x, u32 y, u32 z)  /* 0 Open, 1 Close, 2 Write, 3 Output, 5 Delay */
{
    register void *a6 __asm__("a6") = dos; register u32 d1 __asm__("d1") = x; register u32 d2 __asm__("d2") = y;
    register u32 d3 __asm__("d3") = z; register u32 d0 __asm__("d0") = 0;
#define GO(o) __asm__ volatile("jsr " #o "(%%a6)" : "+r"(d0), "+r"(d1) : "r"(a6), "r"(d2), "r"(d3) : "a0", "a1", "cc", "memory"); break
    switch (kind) {
    case 0: GO(-30);
    case 1: GO(-36);
    case 2: GO(-48);
    case 3: GO(-60);
    default: GO(-198);
    }
#undef GO
    return d0;
}

/* ---- text: every line goes to the file; the lines that matter go to the screen too ---------------- */
static u32 file, con, werr, quiet;
static char buf[512];
static u32 nbuf;

static void flush(void)
{
    if (nbuf && file && dos3(2, file, (u32)buf, nbuf) != nbuf) werr = 1;
    if (nbuf && con && !quiet) dos3(2, con, (u32)buf, nbuf);
    nbuf = 0;
}
static void ch(char c)
{
    if (nbuf == sizeof buf) flush();
    buf[nbuf++] = c;
}
static void str(const char *s) { while (*s) ch(*s++); }
static void hexn(u32 v, int n) { while (n--) ch("0123456789ABCDEF"[(v >> (4 * n)) & 15]); }
static void dec(u32 v)
{
    char t[12]; int i = 0;
    do t[i++] = '0' + v % 10; while (v /= 10);
    while (i) ch(t[--i]);
}
static void ext(const u32 *p) { hexn(p[0] >> 16, 4); ch('.'); hexn(p[1], 8); hexn(p[2], 8); }
static void words(const u32 *p, u32 n) { u32 i; for (i = 0; i < n; i++) { if (i) ch(' '); hexn(p[i], 8); } }
static int same(const u32 *a, const u32 *b, u32 n) { while (n--) if (*a++ != *b++) return 0; return 1; }
static void screen(int on) { flush(); quiet = !on; }
static void say(const char *s)                  /* to the screen only */
{
    u32 n = 0;
    while (s[n]) n++;
    if (con) dos3(2, con, (u32)s, n);
}

/* ---- the cases ------------------------------------------------------------------------------------ */
static u32 n_ok, n_bad, n_trap;

static void one(struct kase *k)
{
    int ok;
    str(k->name);
    if (ck_call(ck_run, k)) {
        str(" | ENDED BY VECTOR "); dec(ck_vec); str(" | WRONG\n");
        if (n_bad < 6) { say("  ended by an exception: "); say(k->name); say("\n"); }
        n_trap++; n_bad++;
        return;
    }
    if (k->kind == 1) { str(" | stored "); words(k->gmem, k->n); ok = same(k->gmem, k->xmem, k->n); }
    else { str(" | FP0 "); ext(k->gfp); ok = same(k->gfp, k->xfp, 3); }
    str(" FPSR "); hexn(k->gfpsr, 8);
    if (k->gfpsr != k->xfpsr) ok = 0;
    if (k->kind == 2) {                          /* how far from the chip's own answer, in units of the last place */
        u32 hi = k->gfp[1] - k->chip[1] - (k->gfp[2] < k->chip[2]), lo = k->gfp[2] - k->chip[2];
        if (hi & 0x80000000) { hi = ~hi + !(lo = -lo); }
        str(" | the 68882 gave "); ext(k->chip);
        if (k->gfp[0] != k->chip[0] || hi) str(", far apart"); else { str(", "); dec(lo); str(" units apart"); }
    }
    if (ok) { str(" | OK\n"); n_ok++; return; }
    str(" | WRONG, expected ");
    if (k->kind == 1) words(k->xmem, k->n); else ext(k->xfp);
    str(" FPSR "); hexn(k->xfpsr, 8); ch('\n');
    if (n_bad < 6) { say("  wrong: "); say(k->name); say("\n"); }      /* the first wrong ones on the screen as well */
    n_bad++;
}

/* ---- the times, for information ------------------------------------------------------------------- */
static void timing(void)
{
    static const char *const tn[10] = { "the loop alone", "FMOVE.X FP1,FP0", "FADD.X FP1,FP0", "FMUL.X FP1,FP0", "FDIV.X FP1,FP0",
        "FSQRT.X FP1,FP0", "FSIN.X FP1,FP0", "FETOX.X FP1,FP0", "FMOVE.P FP1,(A2){#17}", "FMOVE.D (A2),FP0" };
    static u32 req[16];                         /* a timerequest, only to open the device */
    u32 i, r, t, lo, hi;
    void *tb;
    if (*(u16 *)((u8 *)EXEC + 20) < 36) { str("Times: not measured (they need Kickstart 2.0 or later)\n"); return; }
    if (call_opendev("timer.device", req)) { str("Times: no timer.device, nothing measured\n"); return; }
    tb = (void *)req[5];                        /* io_Device */
    str("Times of 1,000 turns in E-clock ticks (least-most of 5),\n"
        "and system clocks a turn at 12x (a tick is 120 of them):\n");
    for (i = 0; i < 10; i++) {
        lo = 0xffffffff; hi = 0;
        for (r = 0; r < 5; r++) {
            t = tm_run(tb, tm_body[i]);
            if (ck_vec) break;
            if (t < lo) lo = t;
            if (t > hi) hi = t;
        }
        str("  Z0"); dec(i); ch(' '); str(tn[i]);
        if (ck_vec) { str(" | ended by vector "); dec(ck_vec); ch('\n'); continue; }
        str(" | "); dec(lo); ch('-'); dec(hi); str(" | "); dec(lo * 12 / 100); ch('.'); dec(lo * 12 % 100 / 10);
        str(" clocks\n");
    }
    str("  E-clock "); dec(tm_freq); str(" Hz\n");
    ex_a0a1(5, req);
}

/* ---- main ----------------------------------------------------------------------------------------------- */
int check_main(void)
{
    u8 *me = (u8 *)ex_a0a1(4, 0);
    void *wb = 0;
    u32 i, attn, win = 0, old, fpu;
    const char *where = "fpucheck.txt";
    if (!*(u32 *)(me + 172)) {                  /* pr_CLI == 0: started from the Workbench */
        ex_a0a1(0, me + 92);
        wb = (void *)ex_a0a1(1, me + 92);
    }
    dos = call_openlib("dos.library", 0);
    if (!dos) { if (wb) ex_a0a1(2, wb); return 20; }
    con = wb ? (win = dos3(0, (u32)"CON:0/10/640/190/fpucheck", 1006, 0)) : dos3(3, 0, 0, 0);
    file = dos3(0, (u32)where, 1006, 0);
    if (!file) file = dos3(0, (u32)(where = "RAM:fpucheck.txt"), 1006, 0);
    if (!file) where = 0;
    old = *(u32 *)(me + 50);                    /* tc_TrapCode: an exception ends one call, not the program */
    *(u32 *)(me + 50) = (u32)ck_trap;

    attn = *(u16 *)((u8 *)EXEC + 296);          /* AttnFlags */
    str("fpucheck 1, cleanroom-68020, 19 December 2026\n");
    str("AttnFlags "); hexn(attn, 4); str(": exec "); dec(*(u16 *)((u8 *)EXEC + 20)); str(" found a ");
    str(attn & 8 ? "68040" : attn & 4 ? "68030" : attn & 2 ? "68020" : attn & 1 ? "68010" : "68000");
    str(attn & 0x20 ? " and a 68882\n" : attn & 0x10 ? " and a 68881 (Kickstart 1.3 knows no 68882)\n" : " and NO FPU\n");

    fpu = !ck_call(ck_fnop, 0);
    if (fpu) str("FNOP: runs. There is an FPU\n");
    else { str("FNOP: ended by vector "); dec(ck_vec); str(ck_vec == 11 ? " (line F). THERE IS NO FPU; nothing more is run\n" : ". Nothing more is run\n"); }
    if (fpu) {
        if (ck_call(ck_fsave, 0)) { str("FSAVE: ended by vector "); dec(ck_vec); ch('\n'); n_bad++; }
        else {
            str("FSAVE: frame "); hexn(ck_frame[0] >> 16, 4);
            if (ck_frame[0] >> 16 == 0x1f38) str(", a 68882's idle frame | OK\n");
            else { str(" | WRONG, expected 1F38\n"); n_bad++; }
        }
        flush();
        screen(0);
        for (i = 0; i < ncases; i++) one(&cases[i]);
        screen(1);
        str("Cases: "); dec(n_ok); str(" of "); dec(ncases); str(" as the real 68882");
        if (n_bad) { str(", "); dec(n_bad); str(" WRONG"); }
        if (n_trap) { str(" ("); dec(n_trap); str(" ended by an exception)"); }
        ch('\n');
        flush();
        timing();
        str(n_bad ? "RESULT: FAULTS FOUND\n" : "RESULT: the FPU is there and every answer is right\n");
    } else str(attn & 0x30 ? "RESULT: exec saw an FPU but FNOP does not run\n" : "RESULT: no FPU (right for a file without the FPU)\n");
    str("END\n");
    flush();
    *(u32 *)(me + 50) = old;
    if (file && !dos3(1, file, 0, 0)) werr = 1;
    file = 0;
    if (werr) str("WRITE ERROR: the file is not complete\n");
    else if (where) { str("All lines are in "); str(where); ch('\n'); }
    flush();
    if (win) { dos3(5, 1500, 0, 0); dos3(1, win, 0, 0); }
    ex_a0a1(3, dos);
    if (wb) ex_a0a1(2, wb);                     /* (strictly under Forbid(); we do not unload ourselves) */
    return 0;
}
