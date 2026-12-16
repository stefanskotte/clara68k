/* tools/fpu/probe/main.c: asks a real MC68882 what docs/FPU_SPEC.md could not settle (session A10, part 2).
 *
 * Only exec and dos are used, and no C library.  The compiler must not make FPU code of its own:
 * every FPU instruction is in harness.s or probes.s.  Results go to fpuprobe.txt beside the program,
 * or to RAM: if that cannot be written.
 */
#include "probe.h"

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
static u32 ex_a0a1(int kind, void *x)           /* 0 WaitPort(a0), 1 GetMsg(a0), 2 ReplyMsg(a1), 3 CloseLibrary(a1), 4 FindTask(a1) */
{
    register void *a6 __asm__("a6") = EXEC; register void *a0 __asm__("a0") = x; register void *a1 __asm__("a1") = x;
    register u32 d0 __asm__("d0") = 0;
#define GO(o) __asm__ volatile("jsr " #o "(%%a6)" : "+r"(d0), "+r"(a0), "+r"(a1) : "r"(a6) : "d1", "cc", "memory"); break
    switch (kind) {
    case 0: GO(-384);
    case 1: GO(-372);
    case 2: GO(-378);
    case 3: GO(-414);
    default: GO(-294);
    }
#undef GO
    return d0;
}
static u32 dos3(int kind, u32 x, u32 y, u32 z)  /* 0 Open, 1 Close, 2 Write, 3 Output, 4 DoPkt, 5 Delay */
{
    register void *a6 __asm__("a6") = dos; register u32 d1 __asm__("d1") = x; register u32 d2 __asm__("d2") = y;
    register u32 d3 __asm__("d3") = z; register u32 d0 __asm__("d0") = 0;
#define GO(o) __asm__ volatile("jsr " #o "(%%a6)" : "+r"(d0), "+r"(d1) : "r"(a6), "r"(d2), "r"(d3) : "a0", "a1", "cc", "memory"); break
    switch (kind) {
    case 0: GO(-30);
    case 1: GO(-36);
    case 2: GO(-48);
    case 3: GO(-60);
    case 4: GO(-240);
    default: GO(-198);
    }
#undef GO
    return d0;
}

/* ---- text -------------------------------------------------------------------------------------- */
static u32 file, con;
static char buf[2048];
static u32 nbuf, werr, unsynced;

static void flush(void)
{
    if (nbuf && file && dos3(2, file, (u32)buf, nbuf) != nbuf) werr = 1;
    nbuf = 0;
}
/* Asks the file system to put on the disk what it still holds (ACTION_FLUSH). */
static void sync(u32 port) { if (port) dos3(4, port, 27, 0); unsynced = 0; }
static u32 handler(void) { return ((u32 *)(file << 2))[2]; }       /* fh_Type */
/* After every case: to the file system at once, so a crash of the program loses nothing; to the disk
 * every SYNC cases, because that is slow on a floppy, so a dead machine loses no more than these. */
#define SYNC 16
static void done(void)
{
    flush();
    if (++unsynced >= SYNC) sync(handler());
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
static void words(const u32 *p, int n)
{
    int i;
    for (i = 0; i < n; i++) { if (i) ch(' '); hexn(p[i], 8); }
}
static void say(const char *s)                  /* to the screen */
{
    u32 n = 0;
    while (s[n]) n++;
    if (con) dos3(2, con, (u32)s, n);
}
static void saynum(u32 v)
{
    char t[12]; int i = 11;
    t[11] = 0;
    do t[--i] = '0' + v % 10; while (v /= 10);
    say(t + i);
}

/* ---- the machine part ---------------------------------------------------------------------------- */
extern void sv_call(void *, void (*)(void), void *);
extern void sv_user(void), sv_pend(void), sv_badfmt(void), sv_nop(void), sv_last(void), _start(void);
extern void (*const sv_frames[9])(void), (*const sv_busy[6])(void);
extern u32 cap_count, cap_count1, cap_limit, cap_stk[5], cap_frame[55], cap_esc;
extern u32 cap_lost, cap_lstk[3], cap_stuck;   /* given up: an unexpected exception and its stack; or one that stays */
extern const char __bss_start[];

static u32 n_ok, n_diff, n_near, n_info, n_trap, worst;
static u32 slots[16 * 64];
static const char *diffs[24];

static void copy(u32 *d, const u32 *s, int n) { while (n--) *d++ = *s++; }
static int same(const u32 *a, const u32 *b, int n) { while (n--) if (*a++ != *b++) return 0; return 1; }

/* Distance in units of the last place; $FFFFFFFF if further than that can say. */
static u32 units(const u32 *a, const u32 *b)
{
    u32 hi, lo;
    const u32 *t;
    if (same(a, b, 3)) return 0;
    if (a[0] != b[0]) {                         /* one binade apart: both sides of a power of two */
        if ((a[0] ^ b[0]) & 0x80000000) return 0xffffffff;
        if (a[0] < b[0]) { t = a; a = b; b = t; }
        if (a[0] - b[0] != 0x10000 || a[1] != 0x80000000 || b[1] != 0xffffffff) return 0xffffffff;
        if (a[2] > 0xffff || b[2] < 0xffff0000) return 0xffffffff;
        return a[2] - b[2];
    }
    if (a[1] < b[1] || (a[1] == b[1] && a[2] < b[2])) { t = a; a = b; b = t; }
    lo = a[2] - b[2];
    hi = a[1] - b[1] - (a[2] < b[2]);
    return hi ? 0xffffffff : lo;
}

static void differs(const char *name) { if (n_diff < 24) diffs[n_diff] = name; n_diff++; }

/* Where an address is: in the case's own instructions, else in the program, else as it stands. */
static void place(u32 pc, u32 stub)
{
    u32 base = (u32)_start;
    if (pc - stub < 32) { str("stub+$"); hexn(pc - stub, 2); }
    else if (pc - base < (u32)__bss_start - base) { str("program+$"); hexn(pc - base, 5); }
    else { ch('$'); hexn(pc, 8); }
}
/* The rest of the line of a case that ended in an exception nobody expected. */
static void trap(const char *name, u32 stub, int info)
{
    u32 f = cap_lstk[1] & 0xffff;
    str(" | TRAP vector "); dec((f & 0xfff) >> 2);
    str(", PC "); place((cap_lstk[0] << 16) | (cap_lstk[1] >> 16), stub);
    str(", frame $"); hexn(f >> 12, 1);
    if (f >> 12 == 2 || f >> 12 == 9) { str(", instruction at "); place(cap_lstk[2], stub); }
    if (cap_count) { str(", after FP vector "); dec((cap_stk[1] & 0xfff) >> 2); }
    n_trap++;
    if (info) { str(" | INFO\n"); n_info++; } else { str(" | DIFF\n"); differs(name); }
}

static void show(u32 m, const struct ctx *c, u32 vec, const u32 *exc)
{
    if (m & S_FP0)   { str(" FP0="); words(c->fp[0], 3); }
    if (m & S_FP1)   { str(" FP1="); words(c->fp[1], 3); }
    if (m & S_MEM)   { str(" MEM="); words(c->mem, 3); }
    if (m & S_D0)    { str(" D0="); hexn(c->d0, 8); }
    if (m & S_FPSR)  { str(" FPSR="); hexn(c->fpsr, 8); }
    if (m & S_IAR)   { str(" IAR="); hexn(c->fpiar, 1); }
    if (m & S_VEC)   { str(" VEC="); hexn(vec, 3); }
    if (m & S_EXCOP) { str(" EXCOP="); words(exc, 3); }
}

static void one(const struct probe *p)
{
    static struct pend pe;
    struct ctx *c = &pe.c;
    u32 vec = 0, bad, u = 0;
    const u32 *exc = cap_frame + 10;            /* +$28 in the state frame */
    int i;
    copy((u32 *)c, (const u32 *)&p->in, sizeof(struct ctx) / 4);
    pe.stub = p->stub;
    for (i = 0; i < 55; i++) cap_frame[i] = 0;
    for (i = 0; i < 5; i++) cap_stk[i] = 0;
    cap_limit = 0;
    sv_call(EXEC, p->super ? sv_pend : sv_user, &pe);
    if (cap_lost) { str(p->name); trap(p->name, (u32)p->stub, p->kind == K_INFO); return; }
    if (cap_count) vec = cap_stk[1] & 0xfff;
    /* The culprit is the stub's first instruction. */
    c->fpiar = c->fpiar == 0 ? 0 : c->fpiar == (u32)p->stub ? 1 : 2;

    bad = 0;
    if (p->show & S_FP0)   { u = units(c->fp[0], p->ex.fp[0]); if (u) bad |= S_FP0; }
    if ((p->show & S_FP1)  && !same(c->fp[1], p->ex.fp[1], 3)) bad |= S_FP1;
    if ((p->show & S_MEM)  && !same(c->mem, p->ex.mem, 3)) bad |= S_MEM;
    if ((p->show & S_D0)   && c->d0 != p->ex.d0) bad |= S_D0;
    if ((p->show & S_FPSR) && c->fpsr != p->ex.fpsr) bad |= S_FPSR;
    if ((p->show & S_IAR)  && c->fpiar != p->ex.fpiar) bad |= S_IAR;
    if ((p->show & S_VEC)  && vec != p->vec) bad |= S_VEC;
    if ((p->show & S_EXCOP) && !same(exc, p->excop, 3)) bad |= S_EXCOP;

    str(p->name); str(" |"); show(p->show, c, vec, exc);
    if (cap_stuck) { str(" (it came back 41 times, given up)"); bad |= S_VEC; }
    if (!bad) { str(" | OK\n"); n_ok++; return; }
    str(" | exp"); show(bad, &p->ex, p->vec, p->excop);
    if (p->kind == K_NEAR && bad == S_FP0 && u <= 2048) {
        str(" | NEAR "); dec(u); ch('\n');
        n_near++;
        if (u > worst) worst = u;
    } else if (p->kind == K_INFO) {
        str(" | INFO\n"); n_info++;
    } else {
        str(" | DIFF\n");
        differs(p->name);
    }
}

static void check(const char *name, u32 got, u32 want, int known)
{
    str(name); str(" | "); hexn(got, 8);
    if (got == want) { str(" | OK\n"); n_ok++; return; }
    str(" | exp "); hexn(want, 8);
    if (known) { str(" | DIFF\n"); differs(name); }
    else { str(" | INFO\n"); n_info++; }
}
static void dump(const char *name, const u32 *p, int n)
{
    int i;
    for (i = 0; i < n; i += 8) {
        str("  "); str(name); str(" +"); hexn(4 * i, 2); str(": ");
        words(p + i, n - i < 8 ? n - i : 8); ch('\n');
    }
}
static void fill(void) { int i; for (i = 0; i < 16 * 64; i++) slots[i] = 0xa5a5a5a5; }

/* ---- group A: state frames --------------------------------------------------------------------------- */
static void frames(void)
{
    static const char *const nm[9] = {
        "A00 F-30 FSAVE after a null FRESTORE", "A01 F-30 the same after FMOVE to FPCR",
        "A02 F-30 the same after FMOVEM to memory", "A03 F-30 the same after FNOP",
        "A04 F-30 the same after FADD", "A05 F-27 second FSAVE straight after A04",
        0, "A07 F-30 FSAVE after FRESTORE of A04", "A08 F-30 FSAVE after an illegal command word only" };
    static const u32 want[9] = { 0x00380000, 0x1f380000, 0x1f380000, 0x1f380000, 0x1f380000, 0x00380000,
                                 0, 0x1f380000, 0x00380000 };
    static const char *const bn[6] = { "FADD", "FDIV", "FSIN", "FETOX", "FMOVE.P", "FMOD" };
    static struct pend pe;
    int i, j;

    str("\n# A: state frames. Only the first word (version, size) is compared; a null frame's size is not documented.\n");
    fill();
    for (i = 0; i < 9; i++) {
        u32 *s = slots + 64 * i, w;
        done();
        if (i != 5) sv_call(EXEC, sv_frames[i], slots);       /* (4 does 5 as well) */
        if (cap_lost && (i == 6 || s[0] == 0xa5a5a5a5)) {
            str(i == 6 ? "A06 F-8 the registers after a null FRESTORE" : nm[i]);
            trap(i == 6 ? "A06 F-8 the registers after a null FRESTORE" : nm[i], (u32)sv_frames[i == 5 ? 4 : i], 0);
            continue;
        }
        if (i == 6) {
            for (w = 1, j = 0; j < 8; j++) if (s[3 * j] != 0x7fff0000 || s[3 * j + 1] != 0xffffffff || s[3 * j + 2] != 0xffffffff) w = 0;
            check("A06 F-8 FP0 to FP7 after a null FRESTORE are $7FFF and ones (1 = yes)", w, 1, 1);
            check("A06 F-8 FPCR after it", s[24], 0, 1);
            check("A06 F-8 FPSR after it", s[25], 0, 1);
            check("A06 F-8 FPIAR after it", s[26], 0, 1);
            dump("registers", s, 27);
            continue;
        }
        w = s[0] & 0xffff0000;
        if (!(w >> 24)) check(nm[i], w >> 24, want[i] >> 24, 1), str("  null frame, size byte "), hexn(w >> 16, 2), ch('\n');
        else check(nm[i], w, want[i], 1);
        dump("frame", s, (w >> 24) ? 1 + ((w >> 16) & 0xff) / 4 : 1);
    }

    str("\n# A: FSAVE straight behind a long instruction, then FRESTORE and FNOP. $1FD4 is a busy frame.\n");
    fill();
    for (i = 0; i < 6; i++) {
        u32 *s = slots + 64 * i, w;
        done();
        sv_call(EXEC, sv_busy[i], slots);
        w = s[0] >> 16;
        str("A1"); dec(i); str(" F-30 behind "); str(bn[i]);
        if (cap_lost) {
            trap(0, (u32)sv_busy[i], 1);
            if (s[0] == 0xa5a5a5a5) continue;                   /* (the frame was saved: show it) */
            dump("frame", s, (w >> 8) ? 1 + (w & 0xff) / 4 : 1);
            continue;
        }
        str(" | "); hexn(w, 4);
        str(w == 0x1fd4 ? " busy" : w == 0x1f38 ? " idle" : " other"); str(" | result "); words(s + 58, 3); str(" | INFO\n");
        n_info++;
        dump("frame", s, (w >> 8) ? 1 + (w & 0xff) / 4 : 1);
    }

    str("\n# A: a pending exception (infinity - infinity, OPERR enabled), what a handler sees, and how long it stays.\n");
    for (i = 0; i < 55; i++) cap_frame[i] = 0;
    copy((u32 *)&pe.c, (const u32 *)&probes[0].in, sizeof(struct ctx) / 4);
    pe.stub = probes[0].stub;
    cap_limit = 4;
    done();
    sv_call(EXEC, sv_pend, &pe);
    if (cap_lost) {
        str("A20 F-27 a pending exception (A21 to A23 fall away)");
        trap("A20 F-27 a pending exception", (u32)pe.stub, 0);
        return;
    }
    check("A20 F-27 exceptions taken: 4 handlers that only do RTE, 1 that clears it", cap_count, 5, 1);
    check("A21 F-28 taken by the instruction itself (0: the next one reports)", cap_count1, 0, 1);
    check("A22 F-28 format and vector offset", cap_stk[1] & 0xffff, 0x00d0, 1);
    check("A23 F-28 stacked PC is the next FP instruction (1 = yes)",
          ((cap_stk[0] << 16) | (cap_stk[1] >> 16)) == pe.fnop, 1, 1);
    dump("stack", cap_stk, 5);
    dump("frame", cap_frame, 1 + ((cap_frame[0] >> 16) & 0xff) / 4 > 55 ? 55 : 1 + ((cap_frame[0] >> 16) & 0xff) / 4);
}

static void badfmt(void)
{
    static const u16 fw[] = { 0x1f18, 0x1fd5, 0x1f39, 0x2038, 0x1e38, 0xff38, 0x0018, 0x00ff };
    static struct { u32 w, moved, pending; } b;
    unsigned i;
    str("\n# A: FRESTORE (A1)+ of foreign format words while an exception is pending.\n"
        "# esc = format and vector offset of the exception taken (0038: format error), moved = change of A1,\n"
        "# pending = exceptions taken afterwards. Expected of a format error: 0038, 0, 0; of a null frame: none, 4, 0.\n");
    for (i = 0; i < sizeof fw / sizeof *fw; i++) {
        u32 esc, null = fw[i] < 0x100;
        int ok;
        b.w = fw[i]; b.moved = b.pending = 0xffff;
        cap_limit = 0;
        done();
        sv_call(EXEC, sv_badfmt, &b);
        esc = cap_esc ? cap_esc & 0xffff : 0;
        ok = null ? (!esc && b.moved == 4 && !b.pending) : (esc == 0x38 && !b.moved && !b.pending);
        str("A3"); dec(i); str(" F-30 format word "); hexn(fw[i], 4);
        if (cap_lost) { trap("A3x F-30 foreign format words", (u32)sv_badfmt, 0); continue; }
        str(" | esc="); hexn(esc, 4);
        str(" moved="); dec(b.moved); str(" pending="); dec(b.pending);
        str(ok ? " | OK\n" : " | DIFF\n");
        if (ok) n_ok++; else differs("A3x F-30 foreign format words");
    }
}

/* ---- main ----------------------------------------------------------------------------------------------- */
int probe_main(void)
{
    u8 *me = (u8 *)ex_a0a1(4, 0);
    void *wb = 0;
    u32 i, attn, win = 0;
    const char *where = "PROGDIR:fpuprobe.txt";
    if (!*(u32 *)(me + 172)) {                  /* pr_CLI == 0: started from the Workbench */
        ex_a0a1(0, me + 92);
        wb = (void *)ex_a0a1(1, me + 92);
    }
    dos = call_openlib("dos.library", 37);
    if (!dos) { if (wb) ex_a0a1(2, wb); return 20; }
    con = wb ? (win = dos3(0, (u32)"CON:20/20/600/180/fpuprobe", 1006, 0)) : dos3(3, 0, 0, 0);

    attn = *(u16 *)((u8 *)EXEC + 296);          /* AttnFlags */
    if (!(attn & 2) || (attn & 8) || !(attn & 0x20)) {
        say("fpuprobe needs a 68020 or 68030 with a 68882. This system reports something else; nothing was run.\n");
        goto out;
    }
    file = dos3(0, (u32)where, 1006, 0);
    if (!file) file = dos3(0, (u32)(where = "RAM:fpuprobe.txt"), 1006, 0);
    if (!file) { say("Cannot write fpuprobe.txt, neither here nor in RAM:.\n"); goto out; }
    say("fpuprobe: asking the 68882, please wait (a floppy disk takes some minutes)...\n");

    str("fpuprobe 2, cleanroom-68020 session A10 part 2\nAttnFlags "); hexn(attn, 4);
    str(", exec version "); dec(*(u16 *)((u8 *)EXEC + 20)); str(", probes "); dec(nprobes);
    str("\n# name | result | exp: what the specification expects, only where it differs | verdict\n"
        "# OK equal; DIFF not what the specification says; NEAR n: n units of extended away, allowed;\n"
        "# INFO: the specification promises nothing here, the value is wanted.\n"
        "# TRAP: the case ended in an exception nobody expected; the next one ran. A complete file ends with END.\n");
    flush(); sync(handler());                   /* on the disk before anything risky */
    sv_call(EXEC, sv_nop, 0);                   /* keeps the FPU's state for sv_last */
    frames(); done();
    badfmt();
    str("\n# Table of probes\n");
    done();
    for (i = 0; i < nprobes; i++) { one(&probes[i]); done(); }
    sv_call(EXEC, sv_last, 0);
    str("\nSUMMARY ok "); dec(n_ok); str(" diff "); dec(n_diff); str(" near "); dec(n_near);
    str(" (worst "); dec(worst); str(") info "); dec(n_info); str(" traps "); dec(n_trap); str("\nEND\n");
    flush();
    i = handler();
    if (!dos3(1, file, 0, 0)) werr = 1;
    sync(i);                                    /* the disk may be taken out when the summary is there */

    say("As specified: "); saynum(n_ok); say("\nDifferent:    "); saynum(n_diff);
    say("\nNear enough:  "); saynum(n_near); say(" (worst "); saynum(worst); say(" units)\nInformation:  "); saynum(n_info);
    say("\nOf these, ended by an exception: "); saynum(n_trap);
    for (i = 0; i < n_diff && i < 24; i++) { say("\n  differs: "); say(diffs[i]); }
    say(werr ? "\nWRITE ERROR: the file is not complete. Is the disk full?\n" : "\nResults are in ");
    if (!werr) { say(where); say("\nPlease return that file. Differences are what we want to learn; they are not faults.\n"); }
out:
    if (win) { dos3(5, 500, 0, 0); dos3(1, win, 0, 0); }
    ex_a0a1(3, dos);
    if (wb) ex_a0a1(2, wb);                     /* (strictly under Forbid(); we do not unload ourselves) */
    return 0;
}
