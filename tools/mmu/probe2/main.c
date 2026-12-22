/* tools/mmu/probe2/main.c: the second probe of a real MC68030's MMU (row A20; the owner's O-48).
 *
 * Made from tools/mmu/probe/main.c, the probe that ran on 20 December 2026.  The whole first set is kept, with the
 * expectations corrected to what that chip answered (docs/spec/mmu-chip.md), and group Q asks what the first probe
 * left open (section 10 there) and what the MMU specification wants to know.  The text is kept whole in memory,
 * every line carries a checksum, and the file is written a second time at the end.
 *
 * The first probe's head, which still holds: it asks a real MC68030 what its MMU, caches and bus error frames do.
 *
 * The questions are those of docs/STUDY_68030.md (2.4.1's open points, 4.6.1, 7.2).  Only exec, dos and, for the
 * times, timer.device are used, and no C library.  Every MMU instruction is put together here as words and executed
 * by harness.s, one operation at a time, inside Supervisor() with interrupts masked.  Results go to mmuprobe.txt in
 * the current drawer (mmuprobe2.txt, and the same text again as mmuprobe2.bak), or to RAM: if that cannot be written.
 *
 * What keeps the machine safe (README.md has it in full): translation is only ever on with TT0 making every address
 * below $80000000 transparent, so everything the machine uses is untranslated; only addresses from $80000000 up go
 * through tables, and those are tables this program builds in memory it has allocated, pointing at pages of the same
 * allocation.  If memory lies above $80000000, translation is never switched on (the searches are then asked with
 * E clear); if translation is already on when the program starts, nothing is written to the MMU at all.
 *
 * The expected values are a model of the table search written from the study's 2.4.1 (the manual's 9.5) and
 * corrected in four places to what the owner's chip answered on 20 December 2026.  Where nothing is promised a
 * line is INFO.
 */
#include "probe.h"

/* ---- AmigaOS ---------------------------------------------------------------------------------- */
#define EXEC (*(void **)4)
static void *dos;

/* Library calls go through libcall() in harness.s, which keeps A6: gcc may use A6 as a frame pointer whatever the
 * options say, so a call written inline here, with the library's base in A6, can lose a function its frame. */
extern u32 libcall(void *base, int lvo, u32 d0, u32 d1, u32 d2, u32 d3, u32 a0, u32 a1);
static void *call_openlib(const char *n, u32 v) { return (void *)libcall(EXEC, -552, v, 0, 0, 0, 0, (u32)n); }
static u32 ex_a0a1(int kind, void *x)           /* 0 WaitPort(a0), 1 GetMsg(a0), 2 ReplyMsg(a1), 3 CloseLibrary(a1), 4 FindTask(a1), 5 CloseDevice(a1) */
{
    static const short lvo[6] = { -384, -372, -378, -414, -294, -450 };
    return libcall(EXEC, lvo[kind], 0, 0, 0, 0, (u32)x, (u32)x);
}
static u32 call_opendev(const char *n, void *req)      /* OpenDevice(name, unit 0, request, no flags): 0 if it opened */
{
    return libcall(EXEC, -444, 0, 0, 0, 0, (u32)n, (u32)req);
}
static void *call_alloc(u32 size)                       /* AllocMem(size, MEMF_PUBLIC | MEMF_CLEAR) */
{
    return (void *)libcall(EXEC, -198, size, 0x10001, 0, 0, 0, 0);
}
static void call_free(void *p, u32 size) { libcall(EXEC, -210, size, 0, 0, 0, 0, (u32)p); }
static u32 call_eclock(void *tb, u32 *val)              /* timer.device ReadEClock(): ticks a second */
{
    return libcall(tb, -60, 0, 0, 0, 0, (u32)val, 0);
}
static u32 dos3(int kind, u32 x, u32 y, u32 z)  /* 0 Open, 1 Close, 2 Write, 3 Output, 4 DoPkt, 5 Delay */
{
    static const short lvo[6] = { -30, -36, -48, -60, -240, -198 };
    return libcall(dos, lvo[kind], 0, x, y, z, 0, 0);
}

/* ---- text -------------------------------------------------------------------------------------- */
static u32 file, con;
static char buf[16384];
static u32 nbuf, werr, unsynced;
/* The whole text of the run is kept here too, and written a second time at the end (question 11). */
#define ALLSIZE 0x50000u
static char *all;
static u32 nall, allover, lsum, llen, nlines, tsum;

/* The disk must be at rest while a list of operations runs with interrupts masked: a floppy write that ends
 * unattended could damage its track.  So text is kept here and written only together with ACTION_FLUSH, which
 * returns when the file system and the drive have finished.  The screen says how far the program is. */
static u32 handler(void) { return ((u32 *)(file << 2))[2]; }                   /* fh_Type */
static void flush(void)
{
    if (nbuf && file) {
        if (dos3(2, file, (u32)buf, nbuf) != nbuf) werr = 1;
        if (handler()) dos3(4, handler(), 27, 0);                               /* ACTION_FLUSH */
        dos3(5, 25, 0, 0);                              /* half a second for the drive before interrupts are masked again */
    }
    nbuf = 0; unsynced = 0;
}
static void sync(u32 port) { (void)port; }      /* flush() has done it */
/* Before every step: to the disk every SYNC steps, because that is slow on a floppy. */
#define SYNC 24
static void done(void)
{
    if (++unsynced >= SYNC || nbuf > sizeof buf - 2048) flush();
}
static void rawch(char c)
{
    if (nbuf == sizeof buf) flush();
    buf[nbuf++] = c;
    if (all && nall < ALLSIZE) all[nall++] = c; else allover = 1;
    tsum += (u8)c;
}
/* Every line that is not empty ends with " ~XXXX": the sum of its bytes before that, modulo 65536. */
static void ch(char c)
{
    if (c == '\n') {
        if (llen) {
            int n;
            rawch(' '); rawch('~');
            for (n = 4; n--; ) rawch("0123456789ABCDEF"[(lsum >> (4 * n)) & 15]);
        }
        rawch('\n'); nlines++; lsum = 0; llen = 0;
        return;
    }
    rawch(c); lsum += (u8)c; llen++;
}
static void str(const char *s) { while (*s) ch(*s++); }
static void hexn(u32 v, int n) { while (n--) ch("0123456789ABCDEF"[(v >> (4 * n)) & 15]); }
static void dec(u32 v)
{
    char t[12]; int i = 0;
    do t[i++] = '0' + v % 10; while (v /= 10);
    while (i) ch(t[--i]);
}
static void hexn(u32 v, int n);
static void dec(u32 v);
/* The last line: how many lines came before it and the sum of all their bytes, line ends included. */
static void endline(void)
{
    u32 n = nlines, t = tsum;
    str("END lines="); dec(n); str(" sum="); hexn(t, 8);
    if (allover) str(" (the copy in memory is cut short)");
    ch('\n');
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
extern void sv_run(void *, struct op *, u32);
extern void _start(void);
extern u16 slot[], cap_frame[46], sv_psr;
extern u32 cap_fsize, sv_tc, sv_tt0, sv_tt1, sv_crp[2], sv_srp[2], sv_mmu, sv_handsoff, sv_lost, sv_cacr, sv_vbr;
extern u32 sv_lostfv, sv_lostpc;
extern const char *sv_arg;           /* the command line, as the shell gave it */
extern const char __bss_start[];

#define WIN    0x80000000u      /* logical addresses from here up are the only ones ever translated */
#define COVER  0x007f8107u      /* TT0: every address with bit 31 clear, every function code, both directions */
#define TSIZE  0x8000u          /* the tables' area */
#define PSIZE  0x38000u         /* the pages' area: 56 pages of 4 KB */
#define SIGK   0x5a5a5a58u      /* a page's long word holds its own address xor this: type "invalid" as a descriptor */

static u8 *raw;                 /* the allocation */
static u32 Bt, Pp;              /* physical address of the tables' area, of the pages' area (both 32 KB aligned) */
static u32 *img, *pri;          /* the tables as the model leaves them; as they were loaded */
static int cover_ok, eon;       /* may translation be switched on; is it for this case */
static u32 n_ok, n_diff, n_info, n_skip, n_cases;
static char diffs[24][8];

static void differs(const char *name)
{
    int i;
    if (n_diff < 24) { for (i = 0; i < 7 && name[i]; i++) diffs[n_diff][i] = name[i]; diffs[n_diff][i] = 0; }
    n_diff++;
}
static void say(const char *s);
static char shown[8];
static void progress(const char *id)            /* the names of the cases that have ended, on the screen */
{
    int i;
    for (i = 0; i < 7 && id[i] && id[i] == shown[i]; i++) ;
    if (!id[i] && !shown[i]) return;
    for (i = 0; i < 7 && id[i]; i++) shown[i] = id[i];
    shown[i] = 0;
    say(shown); say(" ");
}
static void verdict(const char *id, int ok, int info)
{
    progress(id);
    if (ok) { str(" | OK\n"); n_ok++; }
    else if (info) { str(" | INFO\n"); n_info++; }
    else { str(" | DIFF\n"); differs(id); }
    n_cases++;
}

/* Where an address is. */
static void place(u32 a)
{
    if (a - (u32)slot < 64) { str("slot+$"); hexn(a - (u32)slot, 2); }
    else if (a - Bt < TSIZE) { str("T+$"); hexn(a - Bt, 4); }
    else if (a - Pp < PSIZE) { str("P+$"); hexn(a - Pp, 5); }
    else { ch('$'); hexn(a, 8); }
}
/* A value read through the window: which long word of the pages' area it is, if any. */
static void value(u32 v)
{
    hexn(v, 8);
    if ((v ^ SIGK) - Pp < PSIZE) { str(" (P+$"); hexn((v ^ SIGK) - Pp, 5); ch(')'); }
}

/* ---- the operations ------------------------------------------------------------------------------- */
#define NOPS 212
static struct op ops[NOPS];
static u32 nops, nmem, e_tt0, e_chk, e_tc, lost_seen;
static u32 mem[64][2];
static struct { u32 a, v; } keep[12];           /* long words of the pages' area that a case has set itself */
static u32 nkeep;

static u32 *slot8(void) { u32 *p = mem[nmem < 63 ? nmem++ : 63]; p[0] = p[1] = 0; return p; }
static void begin(void) { nops = 0; nmem = 0; e_chk = 0; cap_fsize = 0; }
static struct op *o_new(int nw, u32 w0, u32 w1, u32 w2, u32 w3)
{
    struct op *o = &ops[nops < NOPS - 1 ? nops++ : NOPS - 1];
    u32 *p = (u32 *)o; int i;
    for (i = 0; i < (int)(sizeof *o / 4); i++) p[i] = 0;
    o->nw = nw; o->w[0] = w0; o->w[1] = w1; o->w[2] = w2; o->w[3] = w3;
    o->fc = 0x505;
    o->d0 = 0xd0d0d0d0; o->d1 = 0xd1d1d1d1; o->a0 = (u32)mem[63]; o->a1 = (u32)mem[63];
    return o;
}
#define R_TC  0x4000
#define R_SRP 0x4800
#define R_CRP 0x4c00
#define R_TT0 0x0800
#define R_TT1 0x0c00
#define R_PSR 0x6000
#define FD    0x0100
static struct op *pm_to(u32 reg, const void *p) { struct op *o = o_new(2, 0xf010, reg, 0, 0); o->a0 = (u32)p; return o; }
static struct op *pm_from(u32 reg, void *p) { struct op *o = o_new(2, 0xf010, reg | 0x200, 0, 0); o->a0 = (u32)p; return o; }
static u32 fcw(u32 fc) { return 0x10 | (fc & 7); }
static struct op *ptest(int rd, u32 fc, u32 la, int lev, int areg)
{
    struct op *o = o_new(2, 0xf010, 0x8000 | lev << 10 | rd << 9 | (areg ? 0x120 : 0) | fcw(fc), 0, 0);
    o->a0 = la; o->a1 = 0xa1a1a1a1;
    return o;
}
static struct op *pload(int rd, u32 fc, u32 la) { struct op *o = o_new(2, 0xf010, 0x2000 | rd << 9 | fcw(fc), 0, 0); o->a0 = la; return o; }
static struct op *pflusha(void) { return o_new(2, 0xf000, 0x2400, 0, 0); }
static struct op *pflushf(u32 fc, u32 mask) { return o_new(2, 0xf000, 0x3000 | mask << 5 | fcw(fc), 0, 0); }
static struct op *pflushe(u32 fc, u32 mask, u32 la) { struct op *o = o_new(2, 0xf010, 0x3800 | mask << 5 | fcw(fc), 0, 0); o->a0 = la; return o; }
/* size: 0 byte, 1 word, 2 long.  Function code 5 is an ordinary move in supervisor state; any other goes by MOVES. */
static struct op *rd(int size, u32 fc, u32 la)
{
    static const u16 mv[3] = { 0x1010, 0x3010, 0x2010 }, ms[3] = { 0x0e10, 0x0e50, 0x0e90 };
    struct op *o = fc == 5 ? o_new(1, mv[size], 0, 0, 0) : o_new(2, ms[size], 0x0000, 0, 0);
    o->a0 = la; o->fc = fc << 8 | fc; o->d0 = 0xeeeeeeee;
    return o;
}
static struct op *wr(int size, u32 fc, u32 la, u32 v)
{
    static const u16 mv[3] = { 0x1080, 0x3080, 0x2080 }, ms[3] = { 0x0e10, 0x0e50, 0x0e90 };
    struct op *o = fc == 5 ? o_new(1, mv[size], 0, 0, 0) : o_new(2, ms[size], 0x0800, 0, 0);
    o->a0 = la; o->fc = fc << 8 | fc; o->d0 = v;
    return o;
}
/* The MMU status register into memory; its value is then *(u16 *)p. */
static u16 *psr(void) { u32 *p = slot8(); pm_from(R_PSR, p); return (u16 *)p; }

static struct path {
    u32 tc, crp[2], srp[2], la;
    int n, fmt[6];              /* tables on the way, and the format of each (2 short, 3 long) */
    u32 ent[6];                 /* offset in the tables' area of the descriptor used in each */
    u32 tab[6];                 /* offset of each table */
} P;

/* TT0 as the cover, read back; the root pointers; then TC, with E only if the cover is really there. */
static void env_on(void)
{
    struct op *o;
    e_tt0 = COVER;
    pm_to(R_TT0, &e_tt0); pm_from(R_TT0, &e_chk);
    pm_to(R_CRP, P.crp); pm_to(R_SRP, P.srp);
    e_tc = eon ? P.tc : P.tc & 0x7fffffff;
    o = pm_to(R_TC, &e_tc);
    if (eon) { o->flags |= F_GUARD; o->gptr = &e_chk; o->gval = COVER; }
}

static u32 sig(u32 a) { return a ^ SIGK; }
static u32 want(u32 a)
{
    u32 i;
    for (i = 0; i < nkeep; i++) if (keep[i].a == a) return keep[i].v;
    return sig(a);
}
static void pages_fill(void)
{
    u32 a;
    for (a = Pp; a < Pp + PSIZE; a += 4) *(u32 *)a = want(a);
}
/* A word of code or data of the case's own in a page. */
static void expl(u32 a, u32 v)                 /* what a long word of the pages' area should hold after the run */
{
    u32 i;
    for (i = 0; i < nkeep; i++) if (keep[i].a == a) { keep[i].v = v; return; }
    if (nkeep < 12) { keep[nkeep].a = a; keep[nkeep].v = v; nkeep++; }
}
static void setl(u32 a, u32 v) { expl(a, v); *(u32 *)a = v; }
static void load(void)
{
    u32 i;
    for (i = 0; i < TSIZE / 4; i++) { pri[i] = img[i]; ((u32 *)Bt)[i] = img[i]; }
}
static int ran(const struct op *o) { return o->done == 1; }
static void run(void)
{
    sv_run(EXEC, ops, nops);
    if (sv_lost != lost_seen) {
        str("  !! an exception outside any operation: format and vector "); hexn(sv_lostfv, 4);
        str(", PC program+$"); hexn(sv_lostpc - (u32)_start, 5); str("; the list was given up\n");
        lost_seen = sv_lost;
    }
}
/* What the run changed in the tables and in the pages; returns 1 if the tables are not as the model left them. */
static int changes(void)
{
    u32 i, a, n = 0, bad = 0;
    for (i = 0; i < TSIZE / 4; i++) {
        u32 now = ((u32 *)Bt)[i];
        if (now != img[i]) bad = 1;
        if (now != pri[i] && n++ < 8) { str(" T+$"); hexn(4 * i, 4); ch(':'); hexn(pri[i], 8); str("->"); hexn(now, 8); }
    }
    if (!n) str(" tables unchanged");
    for (n = 0, a = Pp; a < Pp + PSIZE; a += 4)
        if (*(u32 *)a != want(a)) {
            if (n++ < 6) { str(" P+$"); hexn(a - Pp, 5); ch('='); hexn(*(u32 *)a, 8); }
            *(u32 *)a = want(a);
        }
    return bad;
}
static void pr_ev(const struct op *o)
{
    int i;
    str(" exc="); dec(o->nexc);
    for (i = 0; i < o->nexc && i < 4; i++) {
        const struct ev *e = &o->e[i];
        u32 f = e->fv >> 12;
        str(" ["); hexn(e->fv, 4); str(" pc="); place(e->pc);
        if (f == 2 || f == 9) { str(" at="); place(e->fa); }
        if (f >= 10) {
            str(" ssw="); hexn(e->ssw, 4); str(" fa=");
            if (e->fa >= WIN) { str("W+$"); hexn(e->fa - WIN, 7); } else place(e->fa);
            str(" dob="); hexn(e->dob, 8);
        }
        ch(']');
    }
}
static void pr_frame(void)
{
    u32 i;
    str("  frame:");
    for (i = 0; i < cap_fsize / 2; i++) { if (i && !(i & 15)) str("\n        "); ch(' '); hexn(cap_frame[i], 4); }
    ch('\n');
}
static void notrun(const char *id)
{
    str(" | NOT RUN (TT0 did not read back as written, or the list was given up)\n");
    n_skip++; (void)id;
}

/* ---- the tables ------------------------------------------------------------------------------------ */
static u32 tfree;
static u32 talloc(u32 bytes)
{
    u32 o = tfree;
    tfree += (bytes + 15) & ~15u;
    if (tfree > TSIZE) { tfree = o; return TSIZE - 0x1000; }
    return o;
}
static void treset(void)
{
    u32 i;
    for (i = 0; i < TSIZE / 4; i++) img[i] = 0;
    tfree = 0x40;               /* the first words stay invalid descriptors */
}
#define D(off)  (img + ((off) >> 2))
#define TP(off) (Bt + (off))
#define PG(n)   (Pp + (n) * 0x1000u)
#define NOLIM   0x7fff0000u     /* upper limit $7FFF: no restriction */

/* The index of level i (-1: the function code level) for an address, and the bits still unused below it. */
static u32 tindex(u32 tc, u32 la, u32 fc, int lvl, int *left)
{
    int is = (tc >> 16) & 15, pos = 32 - is, i, w = 0;
    if (lvl < 0) { *left = pos; return fc & 7; }
    for (i = 0; i <= lvl; i++) { w = (tc >> (12 - 4 * i)) & 15; pos -= w; }
    *left = pos;
    return (la >> pos) & ((1u << w) - 1);
}
/* One path through a tree for one address: a table for each level with one descriptor filled in, the last a page
 * descriptor for `page`.  fm has a letter for each table, 's' short or 'l' long. */
static void build(u32 tc, u32 la, u32 fc, const char *fm, u32 page)
{
    int fcl = (tc >> 24) & 1, nl = 0, i, n, left;
    u32 prev = 0;
    for (i = 0; i < 4 && ((tc >> (12 - 4 * i)) & 15); i++) nl++;
    n = nl + fcl;
    P.tc = tc; P.la = la; P.n = n;
    for (i = 0; i < n; i++) {
        int lvl = i - fcl, f = fm[i] == 'l' ? 3 : 2, sz = f == 3 ? 8 : 4;
        u32 cnt = lvl < 0 ? 8 : 1u << ((tc >> (12 - 4 * lvl)) & 15);
        u32 t = talloc(cnt * sz), idx = tindex(tc, la, fc, lvl, &left), e = t + idx * sz;
        P.fmt[i] = f; P.tab[i] = t; P.ent[i] = e;
        if (!i) { P.crp[0] = NOLIM | f; P.crp[1] = TP(t); }
        else if (P.fmt[i - 1] == 3) { D(prev)[0] = NOLIM | 0xfc00 | f; D(prev)[1] = TP(t); }
        else D(prev)[0] = TP(t) | f;
        prev = e;
    }
    if (P.fmt[n - 1] == 3) { D(prev)[0] = 0xfc01; D(prev)[1] = page; }
    else D(prev)[0] = page | 1;
    P.srp[0] = P.crp[0]; P.srp[1] = P.crp[1];
}

/* ---- the model of the search (the study's 2.4.1) ----------------------------------------------------- */
#define M_B 0x8000
#define M_L 0x4000
#define M_S 0x2000
#define M_W 0x0800
#define M_I 0x0400
#define M_M 0x0200
#define M_T 0x0040
struct sres { u32 st, phys, last; int fail, wp, m; };
static int outside;
static u32 *mref(u32 phys)
{
    if (phys - Bt < TSIZE && !(phys & 3)) return img + ((phys - Bt) >> 2);
    outside = 1;
    return 0;
}
/* upd: write the used and modified bits into img (an access or PLOAD; not PTEST).  maxlev: PTEST's level, 0 = to the end. */
static void model(u32 fc, u32 la, int wr, int maxlev, int upd, struct sres *r)
{
    u32 tc = P.tc;
    const u32 *root = ((tc & 0x02000000) && (fc & 4)) ? P.srp : P.crp;
    int is = (tc >> 16) & 15, ps = (tc >> 20) & 15, fcl = (tc >> 24) & 1;
    int ti[5], nl = 0, i, pos = 32 - is, lim_on, lu, wp = 0, sv = 0, lvl = 0, fmt = root[0] & 3;
    u32 lim, st = 0, ta, d0, d1, idx, *e;
    r->fail = 0; r->phys = 0; r->last = 0; r->m = 0; outside = 0;
    for (i = 0; i < 4; i++) { int w = (tc >> (12 - 4 * i)) & 15; if (!w) break; ti[nl++] = w; }
    ti[nl] = 0;
    lu = root[0] >> 31; lim = (root[0] >> 16) & 0x7fff; lim_on = !fcl;
    if (fmt == 1) {             /* the root is a page: a constant offset, no table (the limit by 9.7.1's text) */
        idx = (la << is) >> (32 - ti[0]);
        if (lu ? idx < lim : idx > lim) { st |= M_L | M_I; r->fail = 1; }
        else { st |= M_M; r->m = 1; }           /* the chip: the entry of a root of type page has M set (S055, S058) */
        r->phys = la + root[1];
        goto fin;
    }
    ta = root[1] & ~15u;
    for (i = fcl ? -1 : 0; ; i++) {
        int sz = fmt == 2 ? 4 : 8, last = i == nl - 1, type;
        if (i < 0) idx = fc & 7;
        else { pos -= ti[i]; idx = (la >> pos) & ((1u << ti[i]) - 1); }
        if (i >= 0 && lim_on && (lu ? idx < lim : idx > lim)) { st |= M_L | M_I; r->fail = 1; break; }
        e = mref(ta + idx * sz);
        if (!e) { st |= M_I; r->fail = 1; break; }
        d0 = e[0]; d1 = sz == 8 ? e[1] : 0; lvl++; r->last = ta + idx * sz;
        type = d0 & 3;
        if (!type) { st |= M_I; r->fail = 1; break; }
        if (type >= 2 && last) {                /* indirect: one more fetch, which must give a page descriptor */
            u32 pa = (sz == 4 ? d0 : d1) & ~3u;
            if (maxlev && lvl >= maxlev) break;
            e = mref(pa);
            if (!e) { st |= M_I; r->fail = 1; break; }
            sz = type == 2 ? 4 : 8;
            d0 = e[0]; d1 = sz == 8 ? e[1] : 0; lvl++; r->last = pa;
            type = d0 & 3;
            if (type != 1) { st |= M_I; r->fail = 1; break; }
        }
        if (d0 & 4) wp = 1;
        if (sz == 8 && (d0 & 0x100)) sv = 1;
        if (type == 1) {
            int viol = sv && !(fc & 4);
            if (!last && sz == 8) {             /* a long early termination descriptor limits the next index */
                u32 nx = (la >> (pos - ti[i + 1])) & ((1u << ti[i + 1]) - 1), l2 = (d0 >> 16) & 0x7fff;
                if ((d0 >> 31) ? nx < l2 : nx > l2) { st |= M_L | M_I; r->fail = 1; break; }
            }
            r->phys = ((sz == 8 ? d1 : d0) & ~((1u << ps) - 1)) + (la & ((pos >= 32 ? 0 : 1u << pos) - 1));
            if (viol) { st |= M_S; r->fail = 1; }
            else if (upd) { d0 |= 8; if (wr && !wp) d0 |= 0x10; e[0] = d0; }
            if (d0 & 0x10) { st |= M_M; r->m = 1; }
            break;
        }
        if (sz == 8) {                          /* the chip: a long descriptor's limit is looked at before its used bit */
            u32 nx = (la >> (pos - ti[i + 1])) & ((1u << ti[i + 1]) - 1), l2 = (d0 >> 16) & 0x7fff;     /* is written (S050, S052) */
            if ((d0 >> 31) ? nx < l2 : nx > l2) { st |= M_L | M_I; r->fail = 1; break; }
        }
        if (sv && !(fc & 4)) st |= M_S;         /* (a table descriptor; the search goes on to its end) */
        else if (upd) e[0] = d0 | 8;
        if (maxlev && lvl >= maxlev) break;
        ta = (sz == 8 ? d1 : d0) & ~15u; fmt = type;
        lim_on = sz == 8; lu = d0 >> 31; lim = (d0 >> 16) & 0x7fff;
    }
fin:
    if (st & M_S) r->fail = 1;
    if (wp) st |= M_W;
    r->wp = wp;
    r->st = st | lvl;
}

/* ---- group S: the table search ------------------------------------------------------------------------ */
static int var;                 /* which variant a tree builder makes */
typedef void (*mkfn)(void);
#define TC3   0x80c07760u       /* 4 KB pages, three levels of 7, 7 and 6 bits */
#define LA3   (WIN | 5u << 18 | 3u << 12 | 0x124)
static const char *const fm3[4] = { "sss", "lll", "sls", "lsl" };

/* One case in four steps, each from the same tables: PTESTR to the end; PLOADR and PTESTR level 0; PLOADW and
 * PTESTW level 0; a read.  The model says what each should give and which descriptors it should change. */
static void search_case(const char *id, const char *what, mkfn mk, u32 fc, int info)
{
    static const char *const sn[4] = { "a PTESTR 7", "b PLOADR, PTESTR 0", "c PLOADW, PTESTW 0", "d read" };
    int s;
    for (s = 0; s < 4; s++) {
        struct sres r;
        struct op *o = 0;
        u16 *m = 0;
        u32 got, exp, mask;
        int ok, bad;
        if (s == 3 && !eon) continue;
        done();
        treset(); mk(); load();
        begin(); env_on();
        if (s == 0) { o = ptest(1, fc, P.la, 7, 1); m = psr(); }
        else if (s < 3) { pload(s == 1, fc, P.la); o = ptest(s == 1, fc, P.la, 0, 0); m = psr(); }
        else o = rd(2, fc, P.la);
        run();
        str(id); str(sn[s]); str(" | "); str(what); str(", fc "); dec(fc);
        if (!ran(o) || (m && !ran(o + 1))) { notrun(id); continue; }
        model(fc, P.la, s == 2, 0, s != 0, &r);
        str(" |");
        if (s == 0) {
            got = *m; exp = r.st; mask = (r.st & M_I) ? 0xc407 : 0xee47;
            str(" MMUSR="); hexn(got, 4); str(" A1="); place(o->oa1);
            ok = (got & mask & ~7u) == (exp & mask & ~7u) && (o->oa1 == r.last || !r.last);
            bad = changes();
            if (ok && !bad && (got & 7) != (exp & 7)) { str(" | exp N="); dec(exp & 7); info = 1; ok = 0; }
            else if (!ok || bad) { str(" | exp MMUSR="); hexn(exp, 4); str(" A1="); place(r.last); if (bad) str(", tables as the model has them"); }
            ok = ok && !bad;
        } else if (s < 3) {
            got = *m;
            if (r.fail) { exp = M_B | M_I; mask = M_B | M_I | M_T; }
            else { exp = (r.wp ? M_W : 0) | (r.m ? M_M : 0); mask = 0xee47; }
            str(" MMUSR="); hexn(got, 4);
            bad = changes();
            ok = (got & mask) == exp && !bad;
            if (!ok) { str(" | exp MMUSR="); hexn(exp, 4); if (bad) str(", tables as the model has them"); }
        } else {
            str(" D0="); value(o->od0); pr_ev(o);
            bad = changes();
            if (r.fail) ok = o->nexc == 1 && (o->e[0].fv & 0xfff) == 8 && o->e[0].fa == P.la;
            else ok = !o->nexc && o->od0 == sig(r.phys);
            ok = ok && !bad;
            if (!ok) { if (r.fail) str(" | exp a bus error"); else { str(" | exp D0="); value(sig(r.phys)); } if (bad) str(", tables as the model has them"); }
        }
        if (outside) str(" (the model left the tables' area)");
        verdict(id, ok, info);
    }
}

static void mk_plain(void) { build(TC3, LA3, 5, fm3[var], PG(2)); }
static void mk_inv(void)                        /* invalid at level var % 3, formats var / 3 */
{
    build(TC3, LA3, 5, fm3[var / 3], PG(2));
    D(P.ent[var % 3])[0] &= ~3u;
}
static void mk_wp(void)                         /* WP at the levels of bits 0 to 2 of var; bit 3: long descriptors */
{
    int i;
    build(TC3, LA3, 5, fm3[(var >> 3) & 1], PG(2));
    for (i = 0; i < 3; i++) if (var & 1 << i) D(P.ent[i])[0] |= 4;
}
static void mk_um(void)                         /* U and M already set here and there */
{
    build(TC3, LA3, 5, fm3[(var >> 2) & 1], PG(2));
    if (var & 1) { D(P.ent[0])[0] |= 8; D(P.ent[1])[0] |= 8; D(P.ent[2])[0] |= 8; }
    if (var & 2) D(P.ent[2])[0] |= 0x10;
}
/* Early termination: a page descriptor in table var & 1 (A or B); bit 1: long descriptors; bit 2: the page address
 * has ones where the unused index bits will be added (open point 7). */
static void mk_et(void)
{
    int lv = var & 1, lg = (var >> 1) & 1;
    u32 pa = PG(0) + ((var & 4) ? 0x3000 : 0);
    build(TC3, lv ? LA3 : (WIN | 0u << 18 | 3u << 12 | 0x124), 5, fm3[lg], PG(2));
    if (lg) { D(P.ent[lv])[0] = NOLIM | 0xfc01; D(P.ent[lv])[1] = pa; }
    else D(P.ent[lv])[0] = pa | 1;
}
/* Indirection in the lowest table.  var: 0 short to short, 1 short to long, 2 long to short, 3 long to long,
 * 4 to an invalid descriptor, 5 to another indirect one, 6 as 0 with the page write-protected. */
static void mk_ind(void)
{
    int from_l = var == 2 || var == 3, to_l = var == 1 || var == 3;
    u32 x = talloc(16), t;
    build(TC3, LA3, 5, from_l ? "ssl" : "sss", PG(2));
    if (to_l) { D(x)[0] = 0xfc01; D(x)[1] = PG(2); } else D(x)[0] = PG(2) | 1;
    if (var == 4) D(x)[0] = PG(2);
    if (var == 5) { t = talloc(16); D(t)[0] = PG(2) | 1; D(x)[0] = TP(t) | 2; }
    if (var == 6) D(x)[0] |= 4;
    t = to_l ? 3 : 2;
    if (from_l) { D(P.ent[2])[0] = 0xfc00 | t; D(P.ent[2])[1] = TP(x); }
    else D(P.ent[2])[0] = TP(x) | t;
}
/* Limits.  The indices of LA3 are 64, 5 and 3.  var: 0..3 the root (upper 64, upper 63, lower 64, lower 65);
 * 4..7 a long descriptor in table A limits the index into B (upper 5, upper 4, lower 5, lower 6);
 * 8, 9 a long early termination descriptor in A limits the index that would have gone into B (upper 5, upper 4). */
static void mk_lim(void)
{
    static const u32 lv[10] = { 64, 63, 0x8000 | 64, 0x8000 | 65, 5, 4, 0x8000 | 5, 0x8000 | 6, 5, 4 };
    u32 l = lv[var] << 16;
    build(TC3, LA3, 5, "lll", PG(2));
    if (var < 4) { P.crp[0] = l | 3; P.srp[0] = P.crp[0]; }
    else if (var < 8) D(P.ent[0])[0] = l | 0xfc03;
    else { D(P.ent[0])[0] = l | 0xfc01; D(P.ent[0])[1] = PG(0) - (5u << 18); }
}
/* A root of type "page".  var: 0 plain; 1 with an upper limit the address exceeds; 2 the same with FCL set
 * (open point 2); 3 with a lower limit that is met. */
static void mk_rootpage(void)
{
    build(var == 2 ? TC3 | 0x01000000 : TC3, LA3, 5, var == 2 ? "ssss" : "sss", PG(2));
    P.crp[0] = (var == 0 ? NOLIM : var == 3 ? 0x80000000u | 64u << 16 : 63u << 16) | 1;
    P.crp[1] = PG(8) - (LA3 & ~0xfffu);
    P.srp[0] = P.crp[0]; P.srp[1] = P.crp[1];
}
/* The S bit of long descriptors.  var: 0 in the page descriptor, 1 in table A's descriptor, 2 in table B's. */
static void mk_s(void)
{
    build(TC3, LA3, 5, "lll", PG(2));
    D(P.ent[var == 0 ? 2 : var - 1])[0] |= 0x100;
}
static void mk_s1(void)                         /* the same trees, built for function code 1 */
{
    mk_s();
}
static u32 fcl_fc;
static void mk_fcl(void)                        /* the function code level; var 1: the root's limit would refuse */
{
    build(TC3 | 0x01000000, LA3, fcl_fc, var & 2 ? "llll" : "ssss", PG(2 + fcl_fc));
    if (var & 1) { P.crp[0] = (1u << 16) | (P.crp[0] & 3); P.srp[0] = P.crp[0]; }
}
static void mk_sre(void)                        /* SRE: supervisor accesses by SRP (page 4), the others by CRP (page 2) */
{
    u32 c0, c1;
    build(TC3 | 0x02000000, LA3, 1, "sss", PG(2));
    c0 = P.crp[0]; c1 = P.crp[1];
    build(TC3 | 0x02000000, LA3, 5, "sss", PG(4));
    P.srp[0] = P.crp[0]; P.srp[1] = P.crp[1]; P.crp[0] = c0; P.crp[1] = c1;
}
/* Other shapes.  var: 0 four levels of 8, 8, 4, 4 bits with 256-byte pages; 1 the same, long; 2 one level of 8 bits,
 * 32 KB pages, initial shift 9; 3 two levels of 8 bits, 4 KB pages, initial shift 4; 4 the smallest table the
 * arithmetic allows: 32 KB pages, initial shift 15, one level of 2 bits; 5 as 0, early termination in each table
 * in turn is var 5 to 7. */
static void mk_shape(void)
{
    if (var == 0 || var == 1 || var >= 5) {
        build(0x80808844u, var >= 5 ? WIN | 0x000005a4 : WIN | 0x012345a4, 5, var == 1 ? "llll" : "ssss", PG(3) + 0x400);
        if (var >= 5) D(P.ent[var - 5])[0] = (PG(8) + 0x100) | 1;
    }
    else if (var == 2) build(0x80f98000u, WIN | 0x21u << 15 | 0x1234, 5, "s", PG(16));
    else if (var == 3) build(0x80c48800u, WIN | 0x23u << 20 | 0x45u << 12 | 0x678, 5, "ss", PG(5));
    else build(0x80ff2000u, WIN | 1u << 15 | 0x1234, 5, "s", PG(24));
}

static void group_s(void)
{
    static char id[8];
    static const char *const fn[4] = { "short descriptors", "long descriptors", "short, long, short", "long, short, long" };
    static const char *const lvn[3] = { "table A", "table B", "the page table" };
    static char w[160];
    u32 n = 0;
#define ID() (id[0] = 'S', id[1] = '0' + n / 100, id[2] = '0' + n / 10 % 10, id[3] = '0' + n % 10, id[4] = 0, n++, id)
#define W2(a, b) (cat2(w, a, b), w)
    extern void cat2(char *, const char *, const char *);
    str("\n# S: the table search. Each case in four steps from the same tables: a PTESTR #fc,(A0),#7,A1 with MMUSR and\n"
        "# the address in A1; b PLOADR then PTESTR level 0; c PLOADW then PTESTW level 0; d a long word read (D0, with the\n"
        "# place in the pages' area that the value names). After each: the descriptors that changed (T+offset:old->new).\n"
        "# Tree unless said otherwise: 4 KB pages, tables of 7, 7 and 6 bits, the address W+$014_3124.\n");
    for (var = 0; var < 4; var++) search_case(ID(), W2("chk a valid page, ", fn[var]), mk_plain, 5, 0);
    for (var = 0; var < 6; var++) search_case(ID(), W2(var < 3 ? "chk invalid descriptor, short, in " : "chk invalid descriptor, long, in ", lvn[var % 3]), mk_inv, 5, 0);
    for (var = 1; var < 16; var++) {
        static const char *const wn[8] = { "", "A", "B", "A and B", "the page", "A and the page", "B and the page", "all three" };
        if (var == 8) continue;
        search_case(ID(), W2(var < 8 ? "chk, c: open 3: WP, short, in " : "chk, c: open 3: WP, long, in ", wn[var & 7]), mk_wp, 5, 0);
    }
    for (var = 1; var < 8; var++) {
        static const char *const un[4] = { "", "U set everywhere", "M set in the page descriptor", "U everywhere and M set" };
        if (!(var & 3)) continue;
        search_case(ID(), W2(var < 4 ? "chk short, " : "chk long, ", un[var & 3]), mk_um, 5, 0);
    }
    for (var = 0; var < 8; var++) {
        static const char *const en[8] = { "short in A", "short in B", "long in A", "long in B",
            "open 7: short in A, ones under the index", "open 7: short in B, ones under the index",
            "open 7: long in A, ones under the index", "open 7: long in B, ones under the index" };
        search_case(ID(), W2("early termination, ", en[var]), mk_et, 5, var >= 4);
    }
    for (var = 0; var < 7; var++) {
        static const char *const in[7] = { "open 1: short to a short page descriptor", "open 1: short to a long one", "open 1: long to a short one",
            "open 1: long to a long one", "chk to an invalid descriptor", "chk to another indirect descriptor", "to a write-protected page descriptor" };
        search_case(ID(), W2("indirect, ", in[var]), mk_ind, 5, var < 4);
    }
    for (var = 0; var < 10; var++) {
        static const char *const ln[10] = { "root, upper 64 (index 64)", "root, upper 63 (index 64)", "root, lower 64 (index 64)", "root, lower 65 (index 64)",
            "table A's descriptor, upper 5 (index 5)", "table A's descriptor, upper 4 (index 5)", "table A's descriptor, lower 5 (index 5)",
            "table A's descriptor, lower 6 (index 5)", "long early termination in A, upper 5 (next index 5)", "long early termination in A, upper 4 (next index 5)" };
        search_case(ID(), W2("chk limit: ", ln[var]), mk_lim, 5, 0);
    }
    for (var = 0; var < 4; var++) {
        static const char *const rn[4] = { "chk no limit", "limit upper 63 (index 64)", "open 2: FCL set, limit upper 63 (index 64)", "chk limit lower 64 (index 64)" };
        search_case(ID(), W2("root of type page, ", rn[var]), mk_rootpage, 5, var == 1 || var == 2);
    }
    for (var = 0; var < 3; var++) {
        static const char *const sn2[3] = { "the page descriptor", "table A's descriptor", "table B's descriptor" };
        search_case(ID(), W2("chk S bit in ", sn2[var]), mk_s, 5, 0);
        search_case(ID(), W2("open 4: S bit in ", sn2[var]), mk_s1, 1, 1);
    }
    for (var = 0; var < 4; var++)
        for (fcl_fc = 1; fcl_fc < 7; fcl_fc += (fcl_fc == 2 ? 3 : 1)) {
            static const char *const fnn[4] = { "chk FCL, short", "chk FCL, short, the root's limit is 1", "chk FCL, long", "chk FCL, long, the root's limit is 1" };
            if (var && fcl_fc != 5) continue;
            search_case(ID(), fnn[var], mk_fcl, fcl_fc, 0);
        }
    var = 0;
    search_case(ID(), "chk SRE: supervisor by SRP", mk_sre, 5, 0);
    search_case(ID(), "chk SRE: user data by CRP", mk_sre, 1, 0);
    search_case(ID(), "chk SRE: supervisor program by SRP", mk_sre, 6, 0);
    for (var = 0; var < 8; var++) {
        static const char *const hn[8] = { "256-byte pages, four levels of 8, 8, 4, 4 bits, short, W+$012_345A4", "the same, long", "32 KB pages, initial shift 9, one level of 8 bits",
            "4 KB pages, initial shift 4, two levels of 8 bits", "32 KB pages, initial shift 15, one level of 2 bits (the smallest tree)",
            "256-byte pages, early termination in the first table", "256-byte pages, early termination in the second table", "256-byte pages, early termination in the third table" };
        search_case(ID(), W2("chk shape: ", hn[var]), mk_shape, 5, 0);
    }
    /* the levels of PTEST, on the plain trees */
    for (var = 0; var < 2; var++) {
        int lev;
        struct op *o[8]; u16 *m[8];
        done();
        treset(); mk_plain(); load();
        begin(); env_on();
        for (lev = 1; lev < 8; lev++) { o[lev] = ptest(1, 5, P.la, lev, 1); m[lev] = psr(); }
        run();
        for (lev = 1; lev < 8; lev++) {
            struct sres r;
            int ok;
            char *i2 = ID();
            str(i2); str("  PTESTR level "); dec(lev); str(" | open 9, "); str(fn[var]);
            if (!ran(o[lev]) || !ran(o[lev] + 1)) { notrun(i2); continue; }
            model(5, P.la, 0, lev, 0, &r);
            str(" | MMUSR="); hexn(*m[lev], 4); str(" A1="); place(o[lev]->oa1);
            ok = *m[lev] == r.st && o[lev]->oa1 == r.last;
            if (!ok) { str(" | exp MMUSR="); hexn(r.st, 4); str(" A1="); place(r.last); }
            verdict(i2, ok, 1);
        }
        str(" "); changes(); ch('\n');
    }
    /* the same searches with E clear: do the instructions work with translation off? */
    if (cover_ok) {
        int old = eon;
        eon = 0;
        str("# The next cases are asked with TC's E bit clear.\n");
        var = 0; search_case(ID(), "E clear: a valid page, short descriptors", mk_plain, 5, 1);
        var = 1; search_case(ID(), "E clear: a valid page, long descriptors", mk_plain, 5, 1);
        var = 1; search_case(ID(), "E clear: limit, root, upper 63 (index 64)", mk_lim, 5, 1);
        eon = old;
    }
#undef ID
#undef W2
}
void cat2(char *d, const char *a, const char *b)
{
    int n = 0;
    while (*a && n < 150) d[n++] = *a++;
    while (*b && n < 158) d[n++] = *b++;
    d[n] = 0;
}

/* ---- group R: the registers --------------------------------------------------------------------------- */
static void line(const char *id, const char *what) { done(); str(id); str(" | "); str(what); str(" |"); }
static void rw32(const char *id, const char *what, u32 reg, u32 v, u32 exp, int info)
{
    u32 *in = mem[60], *out = mem[61];
    struct op *o;
    begin();
    in[0] = v; out[0] = 0x55555555;
    o = pm_to(reg, in); pm_from(reg, out);
    run();
    line(id, what);
    str(" wrote "); hexn(v, 8); str(" read "); hexn(out[0], 8); pr_ev(o);
    if (out[0] != exp || o->nexc) { str(" | exp "); hexn(exp, 8); str(" exc=0"); }
    verdict(id, out[0] == exp && !o->nexc, info);
}
static void rw64(const char *id, const char *what, u32 reg, u32 v0, u32 v1, u32 e0, u32 e1, u32 evec, int info)
{
    u32 *in = mem[60], *out = mem[61];
    struct op *o;
    int ok;
    begin();
    in[0] = v0; in[1] = v1; out[0] = out[1] = 0x55555555;
    o = pm_to(reg, in); pm_from(reg, out);
    run();
    line(id, what);
    str(" wrote "); hexn(v0, 8); ch('_'); hexn(v1, 8); str(" read "); hexn(out[0], 8); ch('_'); hexn(out[1], 8); pr_ev(o);
    ok = out[0] == e0 && out[1] == e1 && (evec ? o->nexc == 1 && o->e[0].fv == evec : !o->nexc);
    if (!ok) { str(" | exp "); hexn(e0, 8); ch('_'); hexn(e1, 8); if (evec) { str(" and frame "); hexn(evec, 4); } }
    verdict(id, ok, info);
}
/* TC written with E set, under the cover and with valid roots: does it take the configuration exception? */
static void tccfg(const char *id, const char *what, u32 v, int exc, int info)
{
    u32 *in = mem[60], *out = mem[61];
    struct op *o;
    int ok;
    if (!cover_ok && (v & 0x80000000)) { line(id, what); str(" | SKIPPED: translation is never switched on here\n"); n_skip++; return; }
    treset(); var = 0; mk_plain(); load();
    begin(); eon = 0; env_on(); eon = cover_ok;
    in[0] = v; out[0] = 0x55555555;
    o = pm_to(R_TC, in); o->flags |= F_GUARD | F_FRAME; o->gptr = &e_chk; o->gval = COVER;
    pm_from(R_TC, out);
    run();
    line(id, what);
    if (!ran(o)) { notrun(id); return; }
    str(" wrote "); hexn(v, 8); str(" read "); hexn(out[0], 8); pr_ev(o);
    ok = exc ? o->nexc == 1 && o->e[0].fv == 0x20e0 && out[0] == (v & 0x03ffffff) && o->e[0].pc == (u32)slot + 4 && o->e[0].fa == (u32)slot
             : !o->nexc && out[0] == (v & 0x83ffffff);
    if (!ok) str(exc ? " | exp frame 20E0, PC slot+$04, at slot+$00, TC with E clear" : " | exp no exception, TC as written");
    verdict(id, ok, info);
    if (o->nexc) pr_frame();
}
static void group_r(void)
{
    struct op *o, *o2, *o3;
    u32 *a = mem[60], *b = mem[61];
    str("\n# R: the registers. \"wrote, read\": PMOVE to the register, then PMOVE from it.\n");
    rw32("R01", "chk TC, E clear: every other bit set", R_TC, 0x7fffffff, 0x03ffffff, 0);
    rw32("R02", "chk TC, E clear: only the unused bits 30 to 26", R_TC, 0x7c000000, 0, 0);
    rw32("R03", "chk TC, E clear: SRE and FCL", R_TC, 0x03000000, 0x03000000, 0);
    rw32("R04", "chk TC, E clear: a valid layout", R_TC, 0x00c07760, 0x00c07760, 0);
    rw32("R05", "open 6: TC, E clear, page size code 7 (reserved)", R_TC, 0x00707770, 0x00707770, 1);
    rw32("R06", "open 6: TC, E clear, a sum that is not 32", R_TC, 0x00c07750, 0x00c07750, 1);
    rw32("R07", "chk TC all zero", R_TC, 0, 0, 0);
    rw32("R10", "chk TT0, E clear: every other bit set", R_TT0, 0xffff7fff, 0xffff0777, 0);
    rw32("R11", "chk TT0, E clear: only the unused bits", R_TT0, 0x00007888, 0, 0);
    rw32("R12", "chk TT1, E clear: every other bit set", R_TT1, 0xffff7fff, 0xffff0777, 0);
    rw32("R13", "chk TT1, E clear: a pattern", R_TT1, 0x12340543, 0x12340543, 0);
    rw64("R20", "chk CRP: every bit set (the chip keeps all 64)", R_CRP, 0xffffffff, 0xffffffff, 0xffffffff, 0xffffffff, 0, 0);
    rw64("R21", "chk CRP: type 2, the bits the manual calls not alterable written as ones (the chip keeps them)", R_CRP, 0x8000fffe, 0x12345670, 0x8000fffe, 0x12345670, 0, 0);
    rw64("R22", "chk CRP: type 1", R_CRP, 0x7fff0001, 0x00000000, 0x7fff0001, 0, 0, 0);
    rw64("R23", "chk CRP: type 0 takes the configuration exception, the register is loaded", R_CRP, 0x12340000, 0x00001230, 0x12340000, 0x00001230, 0x20e0, 0);
    rw64("R24", "chk SRP: every bit set (the chip keeps all 64)", R_SRP, 0xffffffff, 0xffffffff, 0xffffffff, 0xffffffff, 0, 0);
    rw64("R25", "chk SRP: type 0 takes the configuration exception, the register is loaded", R_SRP, 0x00000000, 0x00000000, 0, 0, 0x20e0, 0);
    begin(); a[0] = 0xffff0000; b[0] = 0x55555555;
    o = pm_to(R_PSR, a); pm_from(R_PSR, b); a[1] = 0; o2 = pm_to(R_PSR, a + 1); pm_from(R_PSR, b + 1);
    run();
    line("R30", "chk MMUSR: written as $FFFF, then as 0");
    str(" read "); hexn(b[0] >> 16, 4); str(" and "); hexn(b[1] >> 16, 4); pr_ev(o); pr_ev(o2);
    if (b[0] >> 16 != 0xee47 || b[1] >> 16) str(" | exp EE47 and 0000");
    verdict("R30", b[0] >> 16 == 0xee47 && !(b[1] >> 16), 0);

    str("# TC written with E set, under the cover and with valid root pointers. A configuration exception has the frame\n"
        "# $20E0 (format $2, vector 56), the next instruction's address as PC and the PMOVE's own in the frame.\n");
    tccfg("R40", "chk TC valid: 4 KB, 7 7 6", 0x80c07760, 0, 0);
    tccfg("R41", "chk TC: the sum is 31", 0x80c07750, 1, 0);
    tccfg("R42", "chk TC: the sum is 33", 0x80c07770, 1, 0);
    tccfg("R43", "chk TC: page size code 7 (reserved), the sum would be 32", 0x80707774, 1, 0);
    tccfg("R44", "chk TC: page size code 0 (reserved)", 0x80008888, 1, 0);
    tccfg("R45", "open 5: TC: TIA 0 (the sum cannot be 32 then)", 0x80ff0000, 1, 1);
    tccfg("R46", "open 5: TC: TIA 1 and TIB 0 (the sum cannot be 32 then)", 0x80ff1000, 1, 1);
    tccfg("R47", "open 5: TC: TIA 2 and TIB 0, 32 KB pages, initial shift 15", 0x80ff2000, 0, 1);
    tccfg("R48", "chk TC: a zero field between two others (7 0 6: the sum stops at the zero)", 0x80c07060, 1, 0);
    tccfg("R49", "chk TC: SRE and FCL with a valid layout", 0x83c07760, 0, 0);
    tccfg("R4B", "chk TC: 7 0 0 13 with 4 KB pages (all four fields and the page size add up to 32; up to the first zero field they give 19)", 0x80c0700d, 1, 0);
    tccfg("R4A", "open 6: TC, E clear, page size code 7", 0x00707774, 0, 1);

    /* the caches' registers */
    begin();
    o = o_new(2, 0x4e7b, 0x0002, 0, 0); o->d0 = 0xffffffff;      /* MOVEC D0,CACR */
    o2 = o_new(2, 0x4e7a, 0x0002, 0, 0);                         /* MOVEC CACR,D0 */
    o3 = o_new(2, 0x4e7b, 0x0002, 0, 0); o3->d0 = 0x0808;
    o3 = o_new(2, 0x4e7a, 0x0002, 0, 0);
    run();
    line("R50", "chk CACR: written as all ones, read; written as $0808, read");
    str(" read "); hexn(o2->od0, 8); str(" and "); hexn(o3->od0, 8); pr_ev(o); pr_ev(o2);
    if (o2->od0 != 0x3313 || o3->od0) str(" | exp 00003313 and 00000000");
    verdict("R50", o2->od0 == 0x3313 && !o3->od0, 0);
    begin();
    o = o_new(2, 0x4e7a, 0x0802, 0, 0);                          /* MOVEC CAAR,D0 */
    o2 = o_new(2, 0x4e7b, 0x0802, 0, 0); o2->d0 = 0xffffffff;
    o2 = o_new(2, 0x4e7a, 0x0802, 0, 0);
    o3 = o_new(2, 0x4e7b, 0x0802, 0, 0); o3->d0 = o->od0;
    run();
    begin();                                                     /* (put back what the first run read) */
    o3 = o_new(2, 0x4e7b, 0x0802, 0, 0); o3->d0 = o->od0;
    run();
    line("R51", "CAAR: as found; written as all ones, read");
    str(" found "); hexn(o->od0, 8); str(" read "); hexn(o2->od0, 8); pr_ev(o2);
    verdict("R51", 0, 1);
}

/* ---- group X: what is not a 68030's, and privilege ---------------------------------------------------------- */
static void xcase(const char *id, const char *what, int user, int nw, u32 w0, u32 w1, u32 w2, u32 evec, int info)
{
    struct op *o;
    u32 *z = mem[56];
    int i, ok;
    for (i = 0; i < 8; i++) z[i] = 0;
    z[1] = (u32)(z + 4);                                         /* should CALLM be executed after all: a module descriptor whose */
    z[4] = 0x00004e4f; z[5] = 0x4e4f4e4f;                        /* entry is a word of zero and then TRAP #15 */
    begin();
    o = o_new(nw, w0, w1, w2, 0);
    o->a0 = (u32)z; o->a1 = (u32)(z + 2); o->d0 = 0;
    if (user) o->flags |= F_USER;
    run();
    line(id, what);
    str(user ? " user:" : " supervisor:"); pr_ev(o);
    ok = evec ? o->nexc >= 1 && (o->e[0].fv & 0xfff) == evec : !o->nexc;
    if (!ok) { if (evec) { str(" | exp vector "); dec(evec / 4); } else str(" | exp none"); }
    verdict(id, ok, info);
}
/* The vector a line-F word takes in user state, by the first word's form (the chip, 20 December 2026): the general
 * form of coprocessor 0 and the save and restore forms of any coprocessor (with an addressing mode they allow) are
 * privileged, vector 8; everything else is line F, vector 11. */
static u32 uvec(u32 w0)
{
    u32 form = (w0 >> 6) & 7, cp = (w0 >> 9) & 7, mode = (w0 >> 3) & 7, reg = w0 & 7;
    if (form == 4) return (mode == 2 || mode == 4 || mode == 5 || mode == 6 || (mode == 7 && reg < 2)) ? 0x20 : 0x2c;
    if (form == 5) return (mode == 2 || mode == 3 || mode == 5 || mode == 6 || (mode == 7 && reg < 4)) ? 0x20 : 0x2c;
    return (!cp && !form) ? 0x20 : 0x2c;
}
static void group_x(void)
{
    static const struct { const char *what; u16 nw, w0, w1, w2, info; } x[] = {
        { "PBcc (PBBS.W, $F080)", 2, 0xf080, 0x0000, 0, 0 },
        { "PDBcc ($F048)", 3, 0xf048, 0x0000, 0x0000, 0 },
        { "PScc ($F050)", 2, 0xf050, 0x0000, 0, 0 },
        { "PTRAPcc ($F07C)", 2, 0xf07c, 0x0000, 0, 0 },
        { "PSAVE (A0) ($F110)", 1, 0xf110, 0, 0, 0 },
        { "PRESTORE (A0) ($F150)", 1, 0xf150, 0, 0, 0 },
        { "PVALID VAL,(A0) ($F010 $2800)", 2, 0xf010, 0x2800, 0, 0 },
        { "PVALID A1,(A0) ($F010 $2C01)", 2, 0xf010, 0x2c01, 0, 0 },
        { "PFLUSHR (A0) ($F010 $A000)", 2, 0xf010, 0xa000, 0, 0 },
        { "PFLUSHS #0,#0 ($F000 $3400)", 2, 0xf000, 0x3400, 0, 0 },
        { "PMOVE (A0),DRP ($F010 $4400)", 2, 0xf010, 0x4400, 0, 0 },
        { "PMOVE CAL,(A0) ($F010 $5200)", 2, 0xf010, 0x5200, 0, 0 },
        { "PMOVE VAL,(A0) ($F010 $5600)", 2, 0xf010, 0x5600, 0, 0 },
        { "PMOVE SCC,(A0) ($F010 $5A00)", 2, 0xf010, 0x5a00, 0, 0 },
        { "PMOVE AC,(A0) ($F010 $5E00)", 2, 0xf010, 0x5e00, 0, 0 },
        { "PMOVE PCSR,(A0) ($F010 $6600)", 2, 0xf010, 0x6600, 0, 0 },
        { "PMOVE BAD0,(A0) ($F010 $7200)", 2, 0xf010, 0x7200, 0, 0 },
        { "PMOVE BAC0,(A0) ($F010 $7600)", 2, 0xf010, 0x7600, 0, 0 },
        { "a command word of zero ($F010 $0000)", 2, 0xf010, 0x0000, 0, 0 },
        { "a command word $E000 ($F010 $E000)", 2, 0xf010, 0xe000, 0, 0 },
        { "PTESTR level 0 with an address register ($F010 $8315)", 2, 0xf010, 0x8315, 0, 0 },
        { "PFLUSH with mode 000 and a mask ($F000 $20F5 is PLOADW with bits 7 to 5 set)", 2, 0xf010, 0x20f5, 0, 1 },
        { "PFLUSH mode 010 ($F000 $2800)", 2, 0xf000, 0x2800, 0, 1 },
        { "PFLUSH mode 111 ($F010 $3C15)", 2, 0xf010, 0x3c15, 0, 1 },
        { "PMOVE TC,D0 ($F000 $4200)", 2, 0xf000, 0x4200, 0, 1 },
        { "PMOVE TC,A0 ($F008 $4200)", 2, 0xf008, 0x4200, 0, 1 },
        { "PMOVE TC,(A0)+ ($F018 $4200)", 2, 0xf018, 0x4200, 0, 1 },
        { "PMOVE TC,-(A1) ($F021 $4200)", 2, 0xf021, 0x4200, 0, 1 },
        { "PMOVE (d16,PC),TT1 with FD ($F03A $0D00)", 3, 0xf03a, 0x0d00, 0x0000, 1 },
        { "PMOVE #0,TT1 with FD ($F03C $0D00)", 4, 0xf03c, 0x0d00, 0x0000, 1 },
        { "PMOVE MMUSR,(A0) with the FD bit ($F010 $6300)", 2, 0xf010, 0x6300, 0, 1 },
        { "PMOVE TT1,(A0) with the FD bit ($F010 $0F00)", 2, 0xf010, 0x0f00, 0, 1 },
        { "the 68040's PFLUSH (A0) ($F508)", 1, 0xf508, 0, 0, 1 },
        { "the 68040's PFLUSHA ($F518)", 1, 0xf518, 0, 0, 1 },
        { "the 68040's PTESTR (A0) ($F568)", 1, 0xf568, 0, 0, 1 },
        { "the 68040's CINVA ($F4D8)", 1, 0xf4d8, 0, 0, 1 },
        { "the 68040's MOVE16 (A0)+,(A1)+ ($F620 $9000)", 2, 0xf620, 0x9000, 0, 1 },
        { "CALLM #0,(A0) ($06D0 $0000)", 2, 0x06d0, 0x0000, 0, 1 },
        { "RTM D0 ($06C0)", 1, 0x06c0, 0, 0, 1 },
    };
    static const struct { const char *what; u16 w1; } p[] = {
        { "PMOVE TC,(A0)", 0x4200 }, { "PMOVE (A0),TT1 with FD (a value of zero)", 0x0d00 }, { "PMOVE MMUSR,(A0)", 0x6200 },
        { "PFLUSHA", 0x2400 }, { "PLOADR #1,(A0)", 0x2211 }, { "PTESTR #1,(A0),#0", 0x8211 },
    };
    static char id[5];
    u32 i, n = 0;
    str("\n# X: what a 68030 does not have, and privilege. Each word is run in supervisor state and in user state; A0 points at\n"
        "# 16 bytes of zero. A line-F word that the 68030 does not have takes vector 11 in\n"
        "# supervisor state. In user state (the chip, 20 December 2026) the first word's form decides: the general form of\n"
        "# coprocessor 0 and the save and restore forms of any coprocessor take vector 8 (privilege), the conditional forms\n"
        "# (PBcc, PDBcc, PScc, PTRAPcc) and everything else vector 11. CALLM and RTM take vector 4.\n");
#define ID() (id[0] = 'X', id[1] = '0' + n / 10, id[2] = '0' + n % 10, id[3] = 0, n++, id)
    for (i = 0; i < sizeof x / sizeof *x; i++) {
        int f = x[i].w0 >> 12 == 15;
        xcase(ID(), x[i].what, 0, x[i].nw, x[i].w0, x[i].w1, x[i].w2, f ? 0x2c : 0x10, 0);
        xcase(ID(), x[i].what, 1, x[i].nw, x[i].w0, x[i].w1, x[i].w2, f ? uvec(x[i].w0) : 0x10, 0);
    }
    for (i = 0; i < sizeof p / sizeof *p; i++)
        xcase(ID(), p[i].what, 1, 2, i == 3 ? 0xf000 : 0xf010, p[i].w1, 0, 0x20, 0);
#undef ID
}

/* ---- group A: the translation cache, as far as software sees it ------------------------------------------------ */
#define WA(i) (WIN | 5u << 18 | (u32)(i) << 12)         /* page i of the standard page table (table C) */
/* The standard tree with pages 0 to 39 of table C mapped to pages 8 to 47 of the pages' area. */
static void mk_many(void)
{
    u32 i, c;
    build(TC3, WA(0), 5, "sss", PG(8));
    c = P.tab[2];
    for (i = 0; i < 40; i++) D(c)[i] = PG(8 + i) | 1;
}
static void pr_m(const char *n, u16 *m) { ch(' '); str(n); ch('='); hexn(*m, 4); }
static void group_a(void)
{
    struct op *o, *o2;
    u16 *m[40];
    u32 i, bits, bits2, *z = mem[60];
    (void)o2;
    int ok;
    str("\n# A: the translation cache. PTEST level 0 says whether an entry is there (I clear) and what it holds.\n");

    treset(); mk_many(); load(); begin(); env_on();
    ptest(1, 5, WA(1), 7, 0); m[0] = psr();             /* a search by PTEST makes no entry */
    ptest(1, 5, WA(1), 0, 0); m[1] = psr();
    pload(1, 5, WA(1)); ptest(1, 5, WA(1), 0, 0); m[2] = psr();
    ptest(1, 5, WA(2), 0, 0); m[3] = psr();             /* the next page has none */
    pflusha(); ptest(1, 5, WA(1), 0, 0); m[4] = psr();
    run();
    line("A01", "chk PTEST 7 makes no entry; PLOADR makes one; the next page has none; PFLUSHA removes it");
    pr_m("after PTEST 7", m[1]); pr_m("after PLOADR", m[2]); pr_m("next page", m[3]); pr_m("after PFLUSHA", m[4]); changes();
    ok = (*m[1] & M_I) && !(*m[2] & (M_I | M_B)) && (*m[3] & M_I) && (*m[4] & M_I);
    if (!ok) str(" | exp I set, I clear, I set, I set");
    verdict("A01", ok, 0);

    for (i = 0; i < 7; i++) {
        static const char *const fn[7] = { "PFLUSH #5,#7", "PFLUSH #4,#4 (function codes 4 to 7)", "PFLUSH #1,#7,(the address)", "PFLUSH #5,#7,(another page)",
            "PFLUSH D1,#7 with D1 = 6", "PFLUSH SFC,#7 with SFC = 1", "PFLUSH DFC,#7,(the address) with DFC = 5" };
        static const u8 exp[7] = { 5, 1, 6, 7, 3, 6, 5 };      /* which of the entries for function codes 1, 5, 6 stay: bits 0, 1, 2 */
        static char id[4] = "A1x";
        treset(); mk_many(); load(); begin(); env_on();
        pload(1, 1, WA(1)); pload(1, 5, WA(1)); pload(1, 6, WA(1));
        if (i == 0) pflushf(5, 7);
        if (i == 1) pflushf(4, 4);
        if (i == 2) pflushe(1, 7, WA(1));
        if (i == 3) pflushe(5, 7, WA(2));
        if (i == 4) { o = o_new(2, 0xf000, 0x3000 | 7 << 5 | 0x09, 0, 0); o->d1 = 6; }
        if (i == 5) { o = o_new(2, 0xf000, 0x3000 | 7 << 5 | 0x00, 0, 0); o->fc = 0x105; }
        if (i == 6) { o = o_new(2, 0xf010, 0x3800 | 7 << 5 | 0x01, 0, 0); o->fc = 0x105; o->a0 = WA(1); }
        ptest(1, 1, WA(1), 0, 0); m[0] = psr(); ptest(1, 5, WA(1), 0, 0); m[1] = psr(); ptest(1, 6, WA(1), 0, 0); m[2] = psr();
        run();
        id[2] = '0' + i;
        line(id, "chk entries for function codes 1, 5 and 6 of one page, then "); str(fn[i]); str(":");
        pr_m("fc1", m[0]); pr_m("fc5", m[1]); pr_m("fc6", m[2]);
        bits = !(*m[0] & M_I) | !(*m[1] & M_I) << 1 | !(*m[2] & M_I) << 2;
        if (bits != exp[i]) { str(" | exp entries left (bit 0 fc1, 1 fc5, 2 fc6): "); dec(exp[i]); }
        verdict(id, bits == exp[i], 0);
    }

    for (i = 0; i < 12; i++) {
        static const char *const rn[6] = { "TC", "CRP", "SRP", "TT0", "TT1", "MMUSR" };
        static const u16 rc[6] = { R_TC, R_CRP, R_SRP, R_TT0, R_TT1, R_PSR };
        static char id[4] = "A2x";
        u32 r = i / 2, fd = i & 1;
        if (r == 5 && fd) continue;
        treset(); mk_many(); load(); begin(); env_on();
        pload(1, 5, WA(1));
        z[0] = r == 0 ? e_tc : r == 1 ? P.crp[0] : r == 2 ? P.srp[0] : r == 3 ? COVER : 0; z[1] = r == 1 ? P.crp[1] : P.srp[1];
        pm_to(rc[r] | (fd ? FD : 0), z);
        ptest(1, 5, WA(1), 0, 0); m[0] = psr();
        run();
        id[2] = "0123456789AB"[i];
        line(id, "chk an entry, then PMOVE"); str(fd ? "FD to " : " to "); str(rn[r]); str(" (the value it has):");
        pr_m("MMUSR", m[0]);
        ok = (r == 5 || fd) ? !(*m[0] & M_I) : !!(*m[0] & M_I);
        if (!ok) str(r == 5 || fd ? " | exp the entry stays" : " | exp the entry is gone");
        verdict(id, ok, 0);
    }

    treset(); mk_many(); load(); begin(); env_on();
    z[0] = 0xee470000; pm_to(R_PSR, z);
    pload(1, 5, WA(1)); m[0] = psr();
    ptest(1, 5, WA(1), 0, 0); m[1] = psr();
    pload(0, 5, WA(1)); ptest(1, 5, WA(1), 0, 0); m[2] = psr();
    run();
    line("A30", "chk PLOAD leaves MMUSR alone (it was $EE47); PLOADR's entry has M clear; PLOADW replaces it, M set");
    pr_m("after PLOADR", m[0]); pr_m("level 0", m[1]); pr_m("after PLOADW, level 0", m[2]); changes();
    ok = *m[0] == 0xee47 && !(*m[1] & (M_I | M_M)) && (*m[2] & (M_I | M_M)) == M_M;
    if (!ok) str(" | exp EE47, M and I clear, M set");
    verdict("A30", ok, 0);

    /* how many entries: 40 pages loaded in turn, then each asked for */
    for (i = 0; i < 2; i++) {
        u32 j, n = i ? 40 : 23;
        treset(); mk_many(); load(); begin(); env_on();
        for (j = 0; j < n; j++) pload(1, 5, WA(j));
        for (j = 0; j < n && j < 32; j++) { ptest(1, 5, WA(j), 0, 0); m[j] = psr(); }
        run();
        line(i ? "A41" : "A40", i ? "40 pages loaded by PLOADR in turn: entries found for the first 32 (the chip has 22 entries)"
                                  : "23 pages loaded by PLOADR in turn: entries found (the chip has 22 entries)");
        for (bits = 0, bits2 = 0, j = 0; j < n && j < 32; j++) if (ran(ops + nops - 1) && !(*m[j] & M_I)) { bits |= 1u << j; bits2++; }
        str(" bit n set = page n still has an entry: "); hexn(bits, 8); str(", "); dec(bits2); str(" entries");
        verdict(i ? "A41" : "A40", 0, 1);
    }

    /* an early termination block: one entry for each page of it */
    var = 1; treset(); mk_et(); load(); begin(); env_on();
    pload(1, 5, LA3); ptest(1, 5, LA3, 0, 0); m[0] = psr(); ptest(1, 5, LA3 + 0x1000, 0, 0); m[1] = psr();
    run();
    line("A50", "chk an early termination block: PLOADR of one page makes no entry for the next");
    pr_m("the page", m[0]); pr_m("the next", m[1]);
    ok = !(*m[0] & M_I) && (*m[1] & M_I);
    if (!ok) str(" | exp I clear, I set");
    verdict("A50", ok, 0);

    /* the bits the initial shift skips: are they part of an entry's key? */
    var = 3; treset(); mk_shape(); load(); begin(); env_on();
    pload(1, 5, P.la); ptest(1, 5, P.la, 0, 0); m[0] = psr(); ptest(1, 5, P.la ^ 0x40000000, 0, 0); m[1] = psr();
    run();
    line("A51", "chk initial shift 4: an entry for an address; asked for with bit 30 changed (a bit the search skips)");
    pr_m("the address", m[0]); pr_m("bit 30 changed", m[1]);
    ok = !(*m[0] & M_I) && (*m[1] & M_I);
    if (!ok) str(" | exp I clear, I set (the skipped bits are compared)");
    verdict("A51", ok, 0);

    if (!eon) { str("# A60 to A64 need translation on: skipped.\n"); n_skip += 5; return; }
    /* an entry of a failed search stays until it is flushed */
    for (i = 0; i < 2; i++) {
        u32 pte;
        treset(); mk_many(); pte = P.tab[2] + 4 * 1; D(pte)[0] = PG(9); load(); begin(); env_on();
        z[0] = PG(9) | 1; z[1] = (u32)((u32 *)Bt + (pte >> 2));
        pload(1, 5, WA(1));
        o = o_new(1, 0x2280, 0, 0, 0); o->d0 = z[0]; o->a1 = z[1];        /* MOVE.L D0,(A1): the descriptor is made valid */
        if (i) pflushe(5, 7, WA(1));
        o = rd(2, 5, WA(1) + 0x10);
        run();
        D(P.ent[0])[0] |= 8; D(P.ent[1])[0] |= 8; D(pte)[0] = PG(9) | 1 | (i ? 8 : 0);
        line(i ? "A61" : "A60", i ? "chk the same, with PFLUSH #5,#7,(the address) after the repair" : "chk an invalid page loaded by PLOADR; the descriptor is then made valid without a flush; a read");
        str(" D0="); value(o->od0); pr_ev(o);
        ok = !changes() && (i ? !o->nexc && o->od0 == sig(PG(9) + 0x10) : o->nexc == 1);
        if (!ok) str(i ? " | exp the read works" : " | exp a bus error: the entry with B set stays");
        verdict(i ? "A61" : "A60", ok, 0);
    }
    /* an entry with WP stays; and the modified bit of a page first read, then written */
    for (i = 0; i < 3; i++) {
        static const char *const id[3] = { "A62", "A63", "A64" };
        u32 pte;
        treset(); mk_many(); pte = P.tab[2] + 4 * 1; if (i < 2) D(pte)[0] |= 4; load(); begin(); env_on();
        z[0] = PG(9) | 1; z[1] = (u32)((u32 *)Bt + (pte >> 2));
        o2 = rd(2, 5, WA(1) + 0x20);
        if (i < 2) { o = o_new(1, 0x2280, 0, 0, 0); o->d0 = z[0] | 8; o->a1 = z[1]; }
        if (i == 1) pflusha();
        o = wr(2, 5, WA(1) + 0x20, 0x600dda7a);
        o->flags |= F_GUARD; o->gptr = &o2->od0; o->gval = sig(PG(9) + 0x20);
        run();
        if (i) expl(PG(9) + 0x20, 0x600dda7a);
        D(P.ent[0])[0] |= 8; D(P.ent[1])[0] |= 8; D(pte)[0] = PG(9) | 1 | 8 | (i == 0 ? 0 : 0x10);
        line(id[i], i == 0 ? "chk a write-protected page read (an entry with WP); WP is then taken out of the descriptor without a flush; a write"
                  : i == 1 ? "chk the same, with PFLUSHA after the change" : "chk a page read, then written: the second search sets M");
        if (!ran(o)) { notrun(id[i]); nkeep = 0; continue; }
        str(" read D0="); value(o2->od0); str("; the write:"); pr_ev(o);
        ok = !changes() && (i == 0 ? o->nexc == 1 : !o->nexc);
        if (!ok) str(i == 0 ? " | exp a bus error: the entry with WP stays" : " | exp the write works");
        verdict(id[i], ok, 0);
        nkeep = 0; pages_fill();
    }
}

/* ---- group T: transparent translation, as PTEST level 0 sees it ------------------------------------------------- */
static void group_t(void)
{
    static const struct { const char *what; u32 tt1; u32 la; u8 fc, expr, expw; } t[] = {
        { "base $80, mask 0, both directions, all function codes; W+$1000", 0x80008107, WIN + 0x1000, 5, 1, 1 },
        { "the same register; $81001000 (not in the block)", 0x80008107, 0x81001000, 5, 0, 0 },
        { "base $80, mask $0F; $8F001000", 0x800f8107, 0x8f001000, 5, 1, 1 },
        { "base $80, mask $0F; $90001000", 0x800f8107, 0x90001000, 5, 0, 0 },
        { "E clear", 0x80000107, WIN + 0x1000, 5, 0, 0 },
        { "R/W set, RWM clear (reads only)", 0x80008207, WIN + 0x1000, 5, 1, 0 },
        { "R/W clear, RWM clear (writes only)", 0x80008007, WIN + 0x1000, 5, 0, 1 },
        { "R/W set, RWM set", 0x80008307, WIN + 0x1000, 5, 1, 1 },
        { "function code base 5, mask 0; asked with 5", 0x80008150, WIN + 0x1000, 5, 1, 1 },
        { "function code base 5, mask 0; asked with 1", 0x80008150, WIN + 0x1000, 1, 0, 0 },
        { "function code base 5, mask 0; asked with 6", 0x80008150, WIN + 0x1000, 6, 0, 0 },
        { "function code base 4, mask 3 (all supervisor); asked with 6", 0x80008143, WIN + 0x1000, 6, 1, 1 },
        { "function code base 4, mask 3 (all supervisor); asked with 1", 0x80008143, WIN + 0x1000, 1, 0, 0 },
        { "function code base 1, mask 4 (data, user and supervisor); asked with 5", 0x80008114, WIN + 0x1000, 5, 1, 1 },
        { "function code base 1, mask 4; asked with 2", 0x80008114, WIN + 0x1000, 2, 0, 0 },
        { "TT1 off; an address below $80000000, which TT0 covers", 0, 0x00001000, 5, 1, 1 },
        { "CI set, both directions", 0x80008507, WIN + 0x1000, 5, 1, 1 },
    };
    static char id[4] = "T00";
    u32 i, *z = mem[60];
    str("\n# T: the transparent registers, by the T bit of PTEST level 0 (no access is made). TT0 is the cover ($007F8107);\n"
        "# TT1 is the register asked about. r = MMUSR after PTESTR, w = after PTESTW. No tables behind the address.\n");
    for (i = 0; i < sizeof t / sizeof *t; i++) {
        u16 *mr, *mw;
        int ok;
        treset(); var = 0; mk_plain(); load(); begin(); env_on();
        z[0] = t[i].tt1; pm_to(R_TT1, z);
        ptest(1, t[i].fc, t[i].la, 0, 0); mr = psr(); ptest(0, t[i].fc, t[i].la, 0, 0); mw = psr();
        run();
        id[1] = '0' + i / 10; id[2] = '0' + i % 10;
        line(id, t[i].what);
        if (!ran(ops + nops - 1)) { notrun(id); continue; }
        pr_m("r", mr); pr_m("w", mw);
        ok = !!(*mr & M_T) == t[i].expr && !!(*mw & M_T) == t[i].expw;
        if (!ok) { str(" | exp T "); dec(t[i].expr); str(" and "); dec(t[i].expw); }
        verdict(id, ok, i == 16);
    }
    if (!eon) { str("# T20 and T21 need translation on: skipped.\n"); n_skip += 2; return; }
    /* a register that matches only the other direction: the access goes through the tables */
    for (i = 0; i < 2; i++) {
        struct op *o;
        treset(); mk_many(); load(); begin(); env_on();
        z[0] = i ? 0x80008107 : 0x80008007; z[1] = 0;
        pm_to(R_TT1, z);
        if (i) pm_to(R_TT1, z + 1);                     /* switched on and off again before the read */
        o = rd(2, 5, WA(3) + 0x30);
        run();
        line(i ? "T21" : "T20", i ? "chk TT1 for the block switched on and off again; a read goes through the tables" : "chk TT1 matches the block for writes only; a read goes through the tables");
        str(" D0="); value(o->od0); pr_ev(o);
        if (o->nexc || o->od0 != sig(PG(11) + 0x30)) { str(" | exp D0="); value(sig(PG(11) + 0x30)); }
        verdict(i ? "T21" : "T20", !o->nexc && o->od0 == sig(PG(11) + 0x30), 0);
    }
}

/* ---- group F: faults, frames, and going on after them -------------------------------------------------------- */
/* The standard tree.  Page table entries: 3 valid (page 2), 4 invalid (page 3 behind it), 5 write-protected (page 4),
 * 6 valid code (page 5), 7 invalid code (page 6), 8 valid (page 7), 9 invalid (page 8), 10 valid supervisor-only needs
 * long descriptors and is a tree of its own. */
static u32 f_pte;               /* physical address of the page table */
static void mk_f(void)
{
    u32 c;
    build(TC3, WA(3), 5, "sss", PG(2));
    c = P.tab[2];
    D(c)[4] = PG(3); D(c)[5] = PG(4) | 5; D(c)[6] = PG(5) | 1; D(c)[7] = PG(6); D(c)[8] = PG(7) | 1; D(c)[9] = PG(8);
    f_pte = Bt + c;
    nkeep = 0;
    setl(PG(5), 0x70554e75);                    /* MOVEQ #$55,D0; RTS */
    setl(PG(6), 0x70664e75);                    /* MOVEQ #$66,D0; RTS */
    setl(PG(7) + 0xffc, 0x70774e75);            /* the same at the very end of a valid page before an invalid one */
    setl(PG(7) + 0xff8, 0x4e714e71);
    setl(PG(8), 0x4e754e71);                    /* RTS as the first word of the invalid page */
}
static void f_begin(void) { treset(); mk_f(); load(); begin(); env_on(); }
/* What each exception of the next operation should be: format and vector offset, the stacked PC and, for a bus error,
 * the special status word under a mask.  Its bits 11 to 9 and 3 are not defined and are never compared; of a fetch
 * fault only FC, FB, RC and RB are.  From the chip's first answers (docs/spec/mmu-chip.md 7.1). */
static struct { u32 fv, pc, ssw, mask; } xe[4];
static int nxe;
static void xp(u32 fv, u32 pc, u32 ssw, u32 mask)
{
    if (nxe < 4) { xe[nxe].fv = fv; xe[nxe].pc = pc; xe[nxe].ssw = ssw; xe[nxe].mask = mask; nxe++; }
}
#define SL(n)      ((u32)slot + (n))
#define XLONG(s)   xp(0xb008, SL(0), s, 0xf1f7)         /* a long frame at the instruction */
#define XSHORT(n, s) xp(0xa008, SL(n), s, 0xf1f7)       /* a short frame at the next instruction */
#define XTRACE()   xp(0x2024, SL(2), 0, 0)
#define XFETCH(fv, pc) xp(fv, pc, 0xb000, 0xf000)
static void f_end(void) { nkeep = 0; pages_fill(); }
/* The result line of one operation; exp_n < 0: nothing is expected. */
static void f_show(const char *id, const char *what, struct op *o, int exp_n, u32 exp_d0, int chk_d0, int info)
{
    int ok;
    line(id, what);
    if (!ran(o)) { notrun(id); return; }
    str(" D0="); value(o->od0); str(" D1="); hexn(o->od1, 8); str(" A0="); if (o->oa0 >= WIN) { str("W+$"); hexn(o->oa0 - WIN, 7); } else place(o->oa0);
    str(" A1="); if (o->oa1 >= WIN) { str("W+$"); hexn(o->oa1 - WIN, 7); } else place(o->oa1);
    str(" CCR="); hexn(o->osr & 0x1f, 2); pr_ev(o); changes();
    ok = exp_n < 0 || (o->nexc == exp_n && (!chk_d0 || o->od0 == exp_d0));
    if (!ok) { str(" | exp exc="); dec(exp_n); if (chk_d0) { str(" D0="); hexn(exp_d0, 8); } }
    {
        int i;
        for (i = 0; i < nxe && i < o->nexc && i < 4; i++) {
            const struct ev *e = &o->e[i];
            if (e->fv != xe[i].fv || e->pc != xe[i].pc || (e->fv >> 12 >= 10 && (e->ssw & xe[i].mask) != xe[i].ssw)) {
                str(" | exp exception "); dec(i + 1); str(": "); hexn(xe[i].fv, 4); str(" pc="); place(xe[i].pc);
                if (xe[i].fv >> 12 >= 10) { str(" ssw="); hexn(xe[i].ssw, 4); str(" under "); hexn(xe[i].mask, 4); }
                ok = 0;
                break;
            }
        }
        nxe = 0;
    }
    verdict(id, exp_n >= 0 && ok, info || exp_n < 0);
    if ((o->flags & F_FRAME) && o->nexc) pr_frame();
}
static void group_f(void)
{
    struct op *o, *o2;
    u32 i;
    static char id[4] = "F00";
    u32 n = 0;
#define ID() (id[1] = '0' + n / 10, id[2] = '0' + n % 10, n++, id)
    str("\n# F: bus errors from the MMU, their frames, and what RTE does. exc = exceptions taken, then for each: format and\n"
        "# vector offset, stacked PC, special status word, fault address, data output buffer. W+$0140000 is the page table's\n"
        "# first page; page 3 is valid, 4 invalid, 5 write-protected, 6 valid code, 7 invalid code, 8 valid, 9 invalid.\n"
        "# The first frame is printed whole where it says frame.\n");
    if (!eon) { str("# These need translation on: skipped.\n"); n_skip += 60; return; }

    /* the frames */
    for (i = 0; i < 3; i++) {
        static const char *const sz[3] = { "chk a byte read from an invalid page (frame)", "chk a word read from an invalid page (frame)", "chk a long word read from an invalid page (frame)" };
        static const u16 sw[3] = { 0x0155, 0x0165, 0x0145 };
        f_begin(); o = rd(i, 5, WA(4) + 0x124); o->flags |= F_FRAME; run();
        XLONG(sw[i]);
        f_show(ID(), sz[i], o, 1, 0, 0, 0); f_end();
    }
    for (i = 0; i < 3; i++) {
        static const char *const sz[3] = { "chk a byte written to an invalid page (frame)", "chk a word written to an invalid page (frame)", "chk a long word written to an invalid page (frame)" };
        static const u16 sw[3] = { 0x0115, 0x0125, 0x0105 };
        f_begin(); o = wr(i, 5, WA(4) + 0x124, 0x11223344); o->flags |= F_FRAME; run();
        XSHORT(2, sw[i]);
        f_show(ID(), sz[i], o, 1, 0, 0, 0); f_end();
    }
    f_begin(); o = wr(2, 5, WA(5) + 0x124, 0x11223344); o->flags |= F_FRAME; run();
    XSHORT(2, 0x0105);
    f_show(ID(), "chk a long word written to a write-protected page (frame)", o, 1, 0, 0, 0); f_end();
    f_begin(); o = rd(2, 5, WA(5) + 0x124); run();
    f_show(ID(), "chk a long word read from a write-protected page", o, 0, sig(PG(4) + 0x124), 1, 0); f_end();
    f_begin(); o = wr(2, 5, WA(4) + 0x124, 0x11223344); o->nw = 3; o->w[1] = 0x4e71; o->w[2] = 0x4e71; run();
    XSHORT(2, 0x0105);
    f_show(ID(), "a long word written to an invalid page, two NOPs behind it: which PC is stacked", o, 1, 0, 0, 1); f_end();
    f_begin(); o = o_new(1, 0x4ad0, 0, 0, 0); o->a0 = WA(4) + 0x124; o->flags |= F_FRAME; run();
    XLONG(0x01d5);
    f_show(ID(), "chk TAS on an invalid page (frame; RM in the status word)", o, 1, 0, 0, 0); f_end();
    f_begin(); o = o_new(1, 0x4ad0, 0, 0, 0); o->a0 = WA(5) + 0x124; o->flags |= F_FRAME; run();
    XLONG(0x01d5);
    f_show(ID(), "chk TAS on a write-protected page (frame): a read-modify-write cycle counts as a write", o, 1, 0, 0, 0); f_end();
    f_begin(); o = o_new(2, 0x0ed0, 0x0040, 0, 0); o->a0 = WA(4) + 0x124; o->flags |= F_FRAME; run();
    XLONG(0x01c5);
    f_show(ID(), "chk CAS.L D0,D1,(A0) on an invalid page (frame)", o, 1, 0, 0, 0); f_end();
    f_begin(); o = rd(2, 1, WA(4) + 0x124); o->flags |= F_FRAME; run();
    XLONG(0x0141);
    f_show(ID(), "chk MOVES with function code 1 from an invalid page (frame; the function code in the status word)", o, 1, 0, 0, 0); f_end();
    f_begin(); o = wr(1, 2, WA(4) + 0x124, 0xabcd); o->flags |= F_FRAME; run();
    XSHORT(4, 0x0122);
    f_show(ID(), "chk MOVES.W with function code 2 to an invalid page (frame)", o, 1, 0, 0, 0); f_end();
    f_begin(); o = rd(2, 5, WA(3) + 0xffe); o->flags |= F_FRAME; run();
    XLONG(0x0165);
    f_show(ID(), "a long word read across the end of a valid page into an invalid one (frame)", o, 1, 0, 0, 1); f_end();
    f_begin(); o = wr(2, 5, WA(3) + 0xffe, 0x11223344); o->flags |= F_FRAME; run();
    XSHORT(2, 0x0125);
    f_show(ID(), "a long word written across the end of a valid page into an invalid one (frame): is the first half written?", o, 1, 0, 0, 1); f_end();
    f_begin(); o = rd(2, 5, WA(3) + 0xffd); o->flags |= F_FRAME; run();
    XLONG(0x0155);
    f_show(ID(), "a long word read at an odd address, three bytes in the valid page (frame)", o, 1, 0, 0, 1); f_end();

    /* instruction fetches */
    f_begin(); o = o_new(1, 0x4e90, 0, 0, 0); o->a0 = WA(6); run();
    f_show(ID(), "chk JSR to code in a valid page (MOVEQ #$55,D0; RTS)", o, 0, 0x55, 1, 0); f_end();
    f_begin(); o = o_new(1, 0x4e90, 0, 0, 0); o->a0 = WA(7); o->flags |= F_FRAME; run();
    XFETCH(0xb008, SL(0));
    f_show(ID(), "chk JSR to code in an invalid page (frame)", o, 1, 0, 0, 0); f_end();
    f_begin(); o = o_new(1, 0x4e90, 0, 0, 0); o->a0 = WA(8) + 0xffc; run();
    f_show(ID(), "chk JSR to MOVEQ; RTS in the last two words of a valid page, an invalid page behind: the prefetch is not used", o, 0, 0x77, 1, 0); f_end();
    f_begin(); o = o_new(1, 0x4e90, 0, 0, 0); o->a0 = WA(8) + 0xffe; o->flags |= F_FRAME; run();
    f_show(ID(), "chk JSR to an RTS in the last word of a valid page, an invalid page behind (frame, if any)", o, 0, 0, 0, 1); f_end();
    f_begin(); o = o_new(1, 0x4e90, 0, 0, 0); o->a0 = WA(8) + 0xffa; o->flags |= F_FRAME; run();
    f_show(ID(), "JSR to NOP; MOVEQ; RTS that ends with the valid page", o, 0, 0x77, 1, 1); f_end();
    f_begin(); setl(PG(7) + 0xffc, 0x4e717077); o = o_new(1, 0x4e90, 0, 0, 0); o->a0 = WA(8) + 0xffe; o->flags |= F_FRAME; run();
    XFETCH(0xa008, WA(8) + 0xffe);
    f_show(ID(), "chk JSR to a MOVEQ in the last word of a valid page whose RTS is in the invalid page behind (frame)", o, 1, 0, 0, 0); f_end();

    /* RTE */
    f_begin(); o = rd(2, 5, WA(4) + 0x124); o->flags |= P_RTE; run();
    XLONG(0x0145);
    f_show(ID(), "chk a read from an invalid page, the handler only does RTE: the cycle is run again and faults, until the 9th is given up", o, 9, 0, 0, 0); f_end();
    f_begin(); o = rd(2, 5, WA(4) + 0x124); o->flags |= P_REPAIR; o->poke = (u32 *)(f_pte + 16); o->pokev = PG(3) | 1; run();
    D(P.tab[2])[4] = PG(3) | 9;
    XLONG(0x0145);
    f_show(ID(), "chk a read, the handler makes the descriptor valid, PFLUSHA, RTE", o, 1, sig(PG(3) + 0x124), 1, 0); f_end();
    f_begin(); o = rd(2, 5, WA(4) + 0x124); o->flags |= P_REPAIR | F_NOFLUSH; o->poke = (u32 *)(f_pte + 16); o->pokev = PG(3) | 1; run();
    D(P.tab[2])[4] = PG(3) | 1;
    XLONG(0x0145);
    f_show(ID(), "chk the same without the flush: the entry with B set stays and the read faults again", o, 9, 0, 0, 0); f_end();
    f_begin(); o2 = rd(2, 5, WA(3) + 0x124);
    o = wr(2, 5, WA(4) + 0x124, 0x600dda7a); o->flags |= P_REPAIR | F_GUARD; o->poke = (u32 *)(f_pte + 16); o->pokev = PG(3) | 1;
    o->gptr = &o2->od0; o->gval = sig(PG(2) + 0x124); run();
    D(P.tab[2])[3] |= 8; D(P.tab[2])[4] = PG(3) | 0x19; expl(PG(3) + 0x124, 0x600dda7a);
    XSHORT(2, 0x0105);
    f_show(ID(), "chk a write, the handler makes the descriptor valid, PFLUSHA, RTE: the write is done once", o, 1, 0, 0, 0); f_end();
    f_begin(); o2 = rd(2, 5, WA(3) + 0x124);
    o = o_new(1, 0x4ad0, 0, 0, 0); o->a0 = WA(4) + 0x124; o->flags |= P_REPAIR | F_GUARD; o->poke = (u32 *)(f_pte + 16); o->pokev = PG(3) | 1;
    o->gptr = &o2->od0; o->gval = sig(PG(2) + 0x124); run();
    D(P.tab[2])[3] |= 8; D(P.tab[2])[4] = PG(3) | 0x19; expl(PG(3) + 0x124, sig(PG(3) + 0x124) | 0x80000000);
    XLONG(0x01d5);
    f_show(ID(), "chk TAS, repaired, RTE: the whole instruction is run again", o, 1, 0, 0, 0); f_end();
    f_begin(); o = o_new(1, 0x4e90, 0, 0, 0); o->a0 = WA(7); o->flags |= P_REPAIR; o->poke = (u32 *)(f_pte + 28); o->pokev = PG(6) | 1; run();
    D(P.tab[2])[7] = PG(6) | 9;
    XFETCH(0xb008, SL(0));
    f_show(ID(), "chk JSR to code in an invalid page, repaired, RTE", o, 1, 0x66, 1, 0); f_end();

    /* the cycle completed by the handler, the page left invalid */
    for (i = 0; i < 3; i++) {
        static const char *const sz[3] = { "chk a byte read completed by the handler (the value $C0DE0011 in the data input buffer, DF cleared)",
            "chk a word read completed by the handler", "chk a long word read completed by the handler" };
        static const u32 ex[3] = { 0xeeeeee11, 0xeeee0011, 0xc0de0011 };
        static const u16 sw[3] = { 0x0155, 0x0165, 0x0145 };
        f_begin(); o = rd(i, 5, WA(4) + 0x124); o->flags |= P_COMPLETE; o->dib = 0xc0de0011; run();
        XLONG(sw[i]);
        f_show(ID(), sz[i], o, 1, ex[i], 1, 0); f_end();
    }
    f_begin(); o = wr(2, 5, WA(4) + 0x124, 0x11223344); o->flags |= P_COMPLETE; run();
    XSHORT(2, 0x0105);
    f_show(ID(), "chk a long word write completed by the handler (DF cleared, nothing written)", o, 1, 0, 0, 0); f_end();
    f_begin(); o = o_new(2, 0x4cd0, 0x0203, 0, 0); o->a0 = WA(4) + 0x124; o->flags |= P_COMPLETE | F_FRAME; o->dib = 0xc0de0000; run();
    XLONG(0x0145); XLONG(0x0145); XLONG(0x0145);
    f_show(ID(), "4.6.1 c: MOVEM.L (A0),D0-D1/A1 from an invalid page, each read completed ($C0DE0000 and up)", o, 3, 0xc0de0000, 1, 1); f_end();
    f_begin(); o = o_new(1, 0xb388, 0, 0, 0); o->a0 = WA(4) + 0x124; o->a1 = WA(9) + 0x40; o->flags |= P_COMPLETE; o->dib = 0xc0de0000; run();
    XLONG(0x0145); XLONG(0x0145);
    f_show(ID(), "4.6.1 c: CMPM.L (A0)+,(A1)+ with both operands in invalid pages, each read completed", o, 2, 0, 0, 1); f_end();
    f_begin(); o = o_new(1, 0xd388, 0, 0, 0); o->a0 = WA(4) + 0x128; o->a1 = WA(9) + 0x44; o->flags |= P_COMPLETE; o->dib = 0x00000001; run();
    XLONG(0x0145); XLONG(0x0145); XSHORT(2, 0x0105);
    f_show(ID(), "4.6.1 c, d: ADDX.L -(A0),-(A1) with both operands in invalid pages, reads and the write completed", o, 3, 0, 0, 1); f_end();
    f_begin(); o = o_new(1, 0x2290, 0, 0, 0); o->a0 = WA(4) + 0x124; o->a1 = WA(9) + 0x40; o->flags |= P_COMPLETE; o->dib = 0xc0de0000; run();
    XLONG(0x0145); XSHORT(2, 0x0105);
    f_show(ID(), "4.6.1 c, d: MOVE.L (A0),(A1), source and destination in invalid pages, both completed", o, 2, 0, 0, 1); f_end();
    f_begin(); o = o_new(2, 0x48d0, 0x0003, 0, 0); o->a0 = WA(4) + 0x124; o->d0 = 0x11111111; o->d1 = 0x22222222; o->flags |= P_COMPLETE | F_FRAME; run();
    XLONG(0x0105); XLONG(0x0105);
    f_show(ID(), "4.6.1 d: MOVEM.L D0-D1,(A0) to an invalid page, each write completed", o, 2, 0, 0, 1); f_end();
    f_begin(); o = o_new(2, 0x48e0, 0xc000, 0, 0); o->a0 = WA(4) + 0x12c; o->d0 = 0x11111111; o->d1 = 0x22222222; o->flags |= P_COMPLETE; run();
    XLONG(0x0105); XLONG(0x0105);
    f_show(ID(), "4.6.1 d: MOVEM.L D0-D1,-(A0) to an invalid page, each write completed", o, 2, 0, 0, 1); f_end();
    f_begin(); o = o_new(1, 0x5290, 0, 0, 0); o->a0 = WA(4) + 0x124; o->flags |= P_COMPLETE; o->dib = 0x7fffffff; run();
    XLONG(0x0145); XSHORT(2, 0x0105);
    f_show(ID(), "4.6.1: ADDQ.L #1,(A0) on an invalid page: the read completed with $7FFFFFFF, then the write completed (CCR; the data output buffer)", o, 2, 0, 0, 1); f_end();
    f_begin(); o = o_new(1, 0x4ad0, 0, 0, 0); o->a0 = WA(4) + 0x124; o->flags |= P_COMPLETE; o->dib = 0; run();
    XLONG(0x01d5);
    f_show(ID(), "4.6.1 g: TAS on an invalid page, DF cleared by the handler, which does nothing else (CCR)", o, 1, 0, 0, 1); f_end();
    for (i = 0; i < 2; i++) {
        f_begin(); o = o_new(1, 0x4e90, 0, 0, 0); o->a0 = WA(7); o->flags |= P_COMPLETE | F_FRAME | (i ? F_CLRF : 0); o->pokev = PG(6) - WA(7); run();
        f_show(ID(), i ? "4.6.1 e: the same, the handler clears FB and FC as well" : "4.6.1 e: JSR to code in an invalid page; the handler puts the words into the frame's stage images and clears RB and RC (frame)",
               o, -1, 0x66, 0, 1); f_end();
    }
    f_begin(); setl(PG(7) + 0xffc, 0x4e717077); o = o_new(1, 0x4e90, 0, 0, 0); o->a0 = WA(8) + 0xffe; o->flags |= P_COMPLETE | F_FRAME; o->pokev = PG(7) - WA(8); run();
    f_show(ID(), "4.6.1 e: JSR to a MOVEQ in the last word of a valid page, its RTS in the invalid page behind, the fetch completed (frame)", o, -1, 0, 0, 1); f_end();

    /* trace */
    f_begin(); o = rd(2, 5, WA(3) + 0x124); o->flags |= F_TRACE; run();
    XTRACE();
    f_show(ID(), "chk a traced read from a valid page: one trace exception", o, 1, sig(PG(2) + 0x124), 1, 0); f_end();
    f_begin(); o = rd(2, 5, WA(4) + 0x124); o->flags |= F_TRACE | P_COMPLETE; o->dib = 0xc0de0011; run();
    XLONG(0x0145); XTRACE();
    f_show(ID(), "4.6.1 h: a traced read from an invalid page, completed: bus error, then trace", o, 2, 0xc0de0011, 1, 1); f_end();
    f_begin(); o = wr(2, 5, WA(4) + 0x124, 0x11223344); o->flags |= F_TRACE | P_COMPLETE; run();
    XLONG(0x0105); XTRACE();
    f_show(ID(), "4.6.1 h: a traced write to an invalid page, completed: bus error and trace, in which order", o, 2, 0, 0, 1); f_end();
    f_begin(); o = rd(2, 5, WA(4) + 0x124); o->flags |= F_TRACE | P_REPAIR; o->poke = (u32 *)(f_pte + 16); o->pokev = PG(3) | 1; run();
    D(P.tab[2])[4] = PG(3) | 9;
    XLONG(0x0145); XTRACE();
    f_show(ID(), "4.6.1 h: a traced read from an invalid page, repaired", o, 2, sig(PG(3) + 0x124), 1, 1); f_end();

    /* the supervisor bit and a user access */
    var = 0; treset(); mk_s(); load(); begin(); env_on();
    o = rd(2, 1, LA3); o->flags |= F_FRAME; run();
    XLONG(0x0141);
    f_show(ID(), "chk MOVES with function code 1 from a supervisor-only page (frame)", o, 1, 0, 0, 0);
    var = 1; treset(); mk_lim(); load(); begin(); env_on();
    o = rd(2, 5, LA3); o->flags |= F_FRAME; run();
    XLONG(0x0145);
    f_show(ID(), "chk a read beyond a limit (frame)", o, 1, 0, 0, 0);

    /* the chip's data cache, for information: this design's caches are physical and never stale */
    for (i = 0; i < 2; i++) {
        struct op *c;
        f_begin();
        c = o_new(2, 0x4e7b, 0x0002, 0, 0); c->d0 = 0x0900;             /* data cache on, emptied */
        o2 = rd(2, 5, WA(3) + 0x124); rd(2, 5, WA(3) + 0x124);
        c = o_new(1, 0x2280, 0, 0, 0); c->a1 = f_pte + 12; c->d0 = i ? (PG(9) | 1) : PG(2);     /* the descriptor: invalid, or another page */
        pflusha();
        o = rd(2, 5, WA(3) + 0x124);
        c = o_new(2, 0x4e7b, 0x0002, 0, 0); c->d0 = 0x0808;
        run();
        D(P.tab[2])[3] = i ? (PG(9) | 9) : PG(2);
        f_show(ID(), i ? "the chip's data cache on: a page read twice, then mapped to another page and PFLUSHA, read again (the old value = a cache hit)"
                       : "the chip's data cache on: a page read twice, then made invalid and PFLUSHA, read again (a value = a hit that the MMU did not check)", o, -1, 0, 0, 1);
        str("  the first read gave "); value(o2->od0); ch('\n');
        f_end();
    }
#undef ID
}

/* ---- group Q: what the first probe left open (docs/spec/mmu-chip.md section 10), and what the specification asks ---- */
static u32 q10[64];
/* Limits one level down.  var 0: table B's long descriptor limits the index into the page table (3) to at most 2;
 * 1: to at least 4; 2: a long early termination descriptor in B with an upper limit of 2. */
static void mk_lim2(void)
{
    build(TC3, LA3, 5, "lll", PG(2));
    if (var == 0) D(P.ent[1])[0] = (2u << 16) | 0xfc03;
    else if (var == 1) D(P.ent[1])[0] = 0x80000000u | (4u << 16) | 0xfc03;
    else { D(P.ent[1])[0] = (2u << 16) | 0xfc01; D(P.ent[1])[1] = PG(0); }
}
/* The S bit elsewhere.  var 0: a long early termination descriptor in B with S; 1: the same in A; 2: SRE, with S in
 * the page descriptor of the user's tree (page 2) and of the supervisor's (page 4). */
static void mk_sx(void)
{
    if (var < 2) {
        build(TC3, LA3, 5, "lll", PG(2));
        D(P.ent[1 - var])[0] = NOLIM | 0xfd01;
        D(P.ent[1 - var])[1] = var ? PG(0) - (5u << 18) : PG(0);
    } else {
        u32 c0, c1;
        build(TC3 | 0x02000000, LA3, 1, "lll", PG(2)); D(P.ent[2])[0] |= 0x100;
        c0 = P.crp[0]; c1 = P.crp[1];
        build(TC3 | 0x02000000, LA3, 5, "lll", PG(4)); D(P.ent[2])[0] |= 0x100;
        P.srp[0] = P.crp[0]; P.srp[1] = P.crp[1]; P.crp[0] = c0; P.crp[1] = c1;
    }
}
/* Address fields with ones where the manual has none.  var 0: a root of type page whose offset has $124 in its low
 * bits (the target is in page 8 whether the chip adds them, or drops the low 4, 8 or 12); 1: a root of type table with
 * ones in the low four bits of the table address (the descriptors beside the one used are zero, so a chip that did
 * not ignore them would find an invalid descriptor). */
static void mk_rp2(void)
{
    build(TC3, LA3, 5, "sss", PG(2));
    if (var == 0) { P.crp[0] = NOLIM | 1; P.crp[1] = PG(8) - (LA3 & ~0xfffu) + 0x124; }
    else P.crp[1] |= 15;
    P.srp[0] = P.crp[0]; P.srp[1] = P.crp[1];
}
/* Page descriptors with ones below the page size (4 KB pages).  var 0: short, address | $800; 1: long, second long
 * word | $804; 2, 3: the same in an early termination descriptor in table B. */
static void mk_pd2(void)
{
    int lg = var & 1;
    build(TC3, LA3, 5, fm3[lg], PG(2));
    if (var < 2) { if (lg) D(P.ent[2])[1] |= 0x804; else D(P.ent[2])[0] |= 0x800; }
    else if (lg) { D(P.ent[1])[0] = NOLIM | 0xfc01; D(P.ent[1])[1] = PG(0) | 0x804; }
    else D(P.ent[1])[0] = PG(0) | 0x800 | 1;
}
static void mk_fclind(void)                     /* a function code table, three levels, and an indirect descriptor in the last */
{
    u32 x = talloc(16);
    build(TC3 | 0x01000000, LA3, 5, "ssss", PG(2));
    D(x)[0] = PG(2) | 1; D(P.ent[3])[0] = TP(x) | 2;
}
static void mk_many64(void)                     /* 64 pages of table C, onto pages 8 to 55 and round again */
{
    u32 i, c;
    build(TC3, WA(0), 5, "sss", PG(8));
    c = P.tab[2];
    for (i = 0; i < 64; i++) D(c)[i] = PG(8 + i % 48) | 1;
}
/* Three descriptors of one path that lie in three long words in a row (the tables overlap), so that one MOVEM can
 * write all three: for the times with the used bits clear. */
static u32 adj_off;
static void mk_adj(void)
{
    u32 t = talloc(0x400);
    P.tc = TC3; P.la = WIN | 5u << 18 | 2u << 12 | 0x124; P.n = 3;
    P.crp[0] = NOLIM | 2; P.crp[1] = TP(t);
    D(t + 0x100)[0] = TP(t + 0xf0) | 2; D(t + 0x104)[0] = TP(t + 0x100) | 2; D(t + 0x108)[0] = PG(2) | 1;
    P.srp[0] = P.crp[0]; P.srp[1] = P.crp[1];
    adj_off = t + 0x100;
}
/* A word that may not be an instruction, run with valid root pointers and E clear, so that a chip that executes it
 * after all searches this program's own tables.  a0kind 0: A0 at 16 bytes of zero; 1: the tree's address; 2: A0 at a
 * long word that is a harmless value for TC. */
static void qx(const char *id, const char *what, int user, int nw, u32 w0, u32 w1, u32 w2, int a0kind, u32 evec, int info)
{
    struct op *o;
    u32 *z = mem[56];
    int i, ok, old = eon;
    for (i = 0; i < 8; i++) z[i] = 0;
    z[4] = TC3 & 0x7fffffff;
    done();
    treset(); var = 0; mk_plain(); load();
    begin(); eon = 0; env_on(); eon = old;
    o = o_new(nw, w0, w1, w2, 0);
    o->a0 = a0kind == 1 ? P.la : a0kind == 2 ? (u32)(z + 4) : (u32)z; o->a1 = (u32)(z + 2); o->d0 = 0; o->d1 = 5;
    if (user) o->flags |= F_USER;
    run();
    str(id); str(" | "); str(what); str(" |");
    if (!ran(o)) { notrun(id); return; }
    str(user ? " user:" : " supervisor:"); pr_ev(o); changes();
    ok = evec ? o->nexc >= 1 && (o->e[0].fv & 0xfff) == evec : !o->nexc;
    if (!ok) { if (evec) { str(" | exp vector "); dec(evec / 4); } else str(" | exp none"); }
    verdict(id, ok, info);
}
static char qid[8];
static const char *QN(int q, int n)
{
    qid[0] = 'Q'; qid[1] = '0' + q / 10; qid[2] = '0' + q % 10; qid[3] = '.';
    if (n >= 10) { qid[4] = '0' + n / 10; qid[5] = '0' + n % 10; qid[6] = 0; } else { qid[4] = '0' + n; qid[5] = 0; }
    return qid;
}

static void group_q(void)
{
    struct op *o, *o2;
    u16 *m[8];
    u32 i, j, *z = mem[60];
    const char *id;
    nxe = 0;
    str("\n# Q: what the first probe left open (docs/spec/mmu-chip.md section 10, questions 1 to 10; question 11 is this\n"
        "# file's checksums and its second copy), and from Q12 on what the specification asks. Lines are INFO unless an\n"
        "# expectation is named: nothing is promised.\n");

    /* Q4: a limit one level further down */
    str("# Q04: a limit in table B's long descriptor (the first probe had it in table A's): does A's descriptor keep the used\n"
        "# bit it has just got? Expected by the model: yes, and B's descriptor is left unchanged.\n");
    for (var = 0; var < 3; var++) {
        static const char *const ln[3] = { "limit: table B's long descriptor, upper 2 (index 3)", "limit: table B's long descriptor, lower 4 (index 3)",
            "limit: long early termination in B, upper 2 (next index 3)" };
        search_case(QN(4, var + 1), ln[var], mk_lim2, 5, 1);
    }

    /* Q5: A1 of PTEST level 7 when no descriptor was fetched */
    str("# Q05: PTESTR level 7 with A1 when the root's limit refuses, so that no descriptor is fetched: what A1 holds. The\n"
        "# first probe saw 5 with function code 5 at a root of type table and 0 at a root of type page.\n");
    for (i = 0; i < 6; i++) {
        static const u8 fcs[3] = { 1, 5, 6 };
        static const char *const wn[6] = { "root of type table, limit refuses, fc 1, A1 was $12345678", "root of type table, limit refuses, fc 5, A1 was $A1A1A1A1",
            "root of type table, limit refuses, fc 6, A1 was $12345678", "root of type page, limit refuses, fc 1, A1 was $A1A1A1A1",
            "root of type page, limit refuses, fc 5, A1 was $12345678", "root of type page, limit refuses, fc 6, A1 was $A1A1A1A1" };
        done();
        treset(); var = 1; if (i >= 3) mk_rootpage(); else mk_lim(); load(); begin(); env_on();
        o = ptest(1, fcs[i % 3], P.la, 7, 1); o->d0 = 0x11110000 + i; o->d1 = 0x22220000 + i; o->a1 = (i & 1) ? 0xa1a1a1a1 : 0x12345678;
        m[0] = psr();
        run();
        id = QN(5, i + 1);
        str(id); str(" | "); str(wn[i]); str(" |");
        if (!ran(o) || !ran(o + 1)) { notrun(id); continue; }
        str(" MMUSR="); hexn(*m[0], 4); str(" A1="); hexn(o->oa1, 8); str(" D0="); hexn(o->od0, 8); str(" D1="); hexn(o->od1, 8); pr_ev(o); changes();
        verdict(id, 0, 1);
    }

    /* Q7: the first word's other forms */
    str("# Q07: line-F words with coprocessor number 0 and bits 8 to 6 = 110 and 111, and PBcc with a long displacement.\n"
        "# Expected in supervisor state: vector 11. In user state nothing is known; assumed vector 11.\n");
    {
        static const struct { const char *what; u16 nw, w0, w1, w2; } x[5] = {
            { "$F180 (bits 8 to 6 = 110)", 1, 0xf180, 0, 0 }, { "$F190 (110, with (A0))", 1, 0xf190, 0, 0 },
            { "$F1C0 (bits 8 to 6 = 111)", 1, 0xf1c0, 0, 0 }, { "$F1D0 (111, with (A0))", 1, 0xf1d0, 0, 0 },
            { "PBcc with a long displacement ($F0C0 $0000 $0004: taken or not, the next instruction)", 3, 0xf0c0, 0x0000, 0x0004 } };
        for (i = 0; i < 5; i++) {
            qx(QN(7, 2 * i + 1), x[i].what, 0, x[i].nw, x[i].w0, x[i].w1, x[i].w2, 0, 0x2c, 1);
            qx(QN(7, 2 * i + 2), x[i].what, 1, x[i].nw, x[i].w0, x[i].w1, x[i].w2, 0, 0x2c, 1);
        }
    }

    /* Q8: the S bit with early termination, and under SRE */
    str("# Q08: the S bit in a long early termination descriptor, asked as a user (function code 1): the descriptors above\n"
        "# it should get U, it should not. And an S bit under SRE: a supervisor access by SRP passes it, a user access by CRP\n"
        "# does not.\n");
    var = 0; search_case(QN(8, 1), "S bit in a long early termination descriptor in B", mk_sx, 1, 1);
    var = 1; search_case(QN(8, 2), "S bit in a long early termination descriptor in A", mk_sx, 1, 1);
    var = 0; search_case(QN(8, 3), "chk S bit in a long early termination descriptor in B, asked as supervisor", mk_sx, 5, 0);
    var = 2; search_case(QN(8, 4), "SRE, S bit in the page descriptor of the supervisor's tree (page 4)", mk_sx, 5, 1);
    var = 2; search_case(QN(8, 5), "SRE, S bit in the page descriptor of the user's tree (page 2)", mk_sx, 1, 1);

    /* Q13: a root pointer of type 0, with translation off */
    str("# Q13: CRP loaded with type 0 (the configuration exception comes, the register is loaded), TC's E clear the whole\n"
        "# time: what PTEST and PLOAD make of such a root. Its address field points at a valid tree.\n");
    {
        int old = eon;
        done();
        treset(); var = 0; mk_plain(); load(); begin(); eon = 0; env_on(); eon = old;
        z[0] = 0x7fff0000; z[1] = P.crp[1];
        o2 = pm_to(R_CRP, z);
        o = ptest(1, 5, P.la, 7, 1); m[0] = psr();
        pload(1, 5, P.la); ptest(1, 5, P.la, 0, 0); m[1] = psr();
        run();
        id = QN(13, 1);
        str(id); str(" | a root pointer of type 0, E clear: PTESTR level 7 with A1; PLOADR, then PTESTR level 0 |");
        if (!ran(ops + nops - 1)) notrun(id);
        else {
            str(" the PMOVE:"); pr_ev(o2); str(" level 7 MMUSR="); hexn(*m[0], 4); str(" A1="); place(o->oa1); pr_ev(o);
            str(" level 0 MMUSR="); hexn(*m[1], 4); changes();
            verdict(id, 0, 1);
        }
    }

    /* Q14, Q15: address fields with low bits set */
    str("# Q14: a root pointer's address field with low bits set. Q15: a page descriptor's address with ones below the page\n"
        "# size. Step d's value names the long word of the pages' area that arrived. The model drops the bits below the\n"
        "# page size in a page descriptor and the low four bits of a table address, and adds a root of type page's offset\n"
        "# whole.\n");
    var = 0; search_case(QN(14, 1), "root of type page, offset with $124 in its low bits (expected by the model: P+$08248)", mk_rp2, 5, 1);
    var = 1; search_case(QN(14, 2), "root of type table, ones in the low four bits of the table address", mk_rp2, 5, 1);
    for (var = 0; var < 4; var++) {
        static const char *const pn[4] = { "short page descriptor, address | $800", "long page descriptor, second long word | $804",
            "short early termination descriptor in B, address | $800", "long early termination descriptor in B, second long word | $804" };
        search_case(QN(15, var + 1), pn[var], mk_pd2, 5, 1);
    }

    /* Q16: strict decoding */
    str("# Q16: words of the four instructions with bits set that the manual has as zero, each in supervisor and in user\n"
        "# state, with valid root pointers and E clear. Expected: vector 11, and vector 8 in user state.\n");
    {
        static const struct { const char *what; u16 w0, w1, a0; } x[8] = {
            { "PTESTR level 0, A clear, register field 1 ($F010 $8235)", 0xf010, 0x8235, 1 },
            { "PTESTR level 3, A clear, register field 1 ($F010 $8E35)", 0xf010, 0x8e35, 1 },
            { "PFLUSHA with a function code ($F000 $2410)", 0xf000, 0x2410, 0 },
            { "PFLUSHA with a mask ($F000 $24E0)", 0xf000, 0x24e0, 0 },
            { "PLOADR with bit 8 set ($F010 $2311)", 0xf010, 0x2311, 1 },
            { "PLOADR with the function code field 00010 ($F010 $2202)", 0xf010, 0x2202, 1 },
            { "PFLUSH by function code with the field 00010 ($F000 $30E2)", 0xf000, 0x30e2, 0 },
            { "PMOVE (A0),TC with bit 0 of the command word set ($F010 $4001)", 0xf010, 0x4001, 2 } };
        for (i = 0; i < 8; i++) {
            qx(QN(16, 2 * i + 1), x[i].what, 0, 2, x[i].w0, x[i].w1, 0, x[i].a0, 0x2c, 0);
            qx(QN(16, 2 * i + 2), x[i].what, 1, 2, x[i].w0, x[i].w1, 0, x[i].a0, 0x20, 0);
        }
    }

    /* Q17: PTEST of an address that a transparent register covers, with a tree behind it */
    str("# Q17: PTEST of an address that TT1 covers while a valid tree is there: level 7 with A1, then level 0 as a read and\n"
        "# as a write. Does level 7 search whatever the transparent registers say?\n");
    for (i = 0; i < 2; i++) {
        done();
        treset(); var = 0; mk_plain(); load(); begin(); env_on();
        z[0] = i ? 0x80008207 : 0x80008107; pm_to(R_TT1, z);
        o = ptest(1, 5, P.la, 7, 1); m[0] = psr();
        o2 = ptest(0, 5, P.la, 7, 1); m[1] = psr();
        ptest(1, 5, P.la, 0, 0); m[2] = psr(); ptest(0, 5, P.la, 0, 0); m[3] = psr();
        run();
        id = QN(17, i + 1);
        str(id); str(i ? " | TT1 covers the address for reads only |" : " | TT1 covers the address, both directions |");
        if (!ran(ops + nops - 1)) { notrun(id); continue; }
        str(" PTESTR 7: MMUSR="); hexn(*m[0], 4); str(" A1="); place(o->oa1); str(" PTESTW 7: MMUSR="); hexn(*m[1], 4); str(" A1="); place(o2->oa1);
        pr_m("PTESTR 0", m[2]); pr_m("PTESTW 0", m[3]); changes();
        verdict(id, 0, 1);
    }

    /* Q20: PLOAD of a transparent address */
    str("# Q20: PLOADR of an address that TT1 makes transparent; TT1 is then switched off with FD (no flush) and PTEST level\n"
        "# 0 says whether PLOAD made an entry (I clear), and the tables whether it searched.\n");
    for (i = 0; i < 2; i++) {
        u32 la;
        done();
        treset(); var = 0; mk_plain(); load(); begin(); env_on();
        la = i ? WIN + 0x1000 : P.la;
        z[0] = 0x80008107; z[1] = 0;
        pm_to(R_TT1, z); pload(1, 5, la); pm_to(R_TT1 | FD, z + 1);
        ptest(1, 5, la, 0, 0); m[0] = psr();
        run();
        id = QN(20, i + 1);
        str(id); str(i ? " | an address with no page behind it |" : " | an address with a valid page behind it |");
        if (!ran(ops + nops - 1)) { notrun(id); continue; }
        pr_m("level 0 afterwards", m[0]); changes();
        verdict(id, 0, 1);
    }

    /* Q21: the function code of PLOAD and PTEST from a register */
    for (i = 0; i < 3; i++) {
        static const char *const fn[3] = { "D1 (= 6)", "SFC (= 1)", "DFC (= 5)" };
        static const u8 spec[3] = { 0x09, 0x00, 0x01 }, exp[3] = { 4, 1, 2 };
        u32 bits;
        int ok;
        done();
        treset(); mk_many(); load(); begin(); env_on();
        o = o_new(2, 0xf010, 0x2200 | spec[i], 0, 0); o->a0 = WA(1); o->d1 = 6; o->fc = 0x105;
        ptest(1, 1, WA(1), 0, 0); m[0] = psr(); ptest(1, 5, WA(1), 0, 0); m[1] = psr(); ptest(1, 6, WA(1), 0, 0); m[2] = psr();
        o = o_new(2, 0xf010, 0x8200 | spec[i], 0, 0); o->a0 = WA(1); o->d1 = 6; o->fc = 0x105; m[3] = psr();
        run();
        id = QN(21, i + 1);
        str(id); str(" | chk PLOADR and PTESTR level 0 with the function code from "); str(fn[i]); str(" |");
        if (!ran(ops + nops - 1)) { notrun(id); continue; }
        pr_m("fc1", m[0]); pr_m("fc5", m[1]); pr_m("fc6", m[2]); pr_m("PTEST by the register", m[3]);
        bits = !(*m[0] & M_I) | !(*m[1] & M_I) << 1 | !(*m[2] & M_I) << 2;
        ok = bits == exp[i] && !(*m[3] & M_I);
        if (!ok) { str(" | exp the entry for (bit 0 fc1, 1 fc5, 2 fc6): "); dec(exp[i]); str(", and found by the PTEST"); }
        verdict(id, ok, 0);
    }

    /* Q22: PTESTW level 7 */
    str("# Q22: PTESTW against PTESTR at level 7 (the manual: they differ at level 0 only).\n");
    for (i = 0; i < 3; i++) {
        static const char *const wn[3] = { "a write-protected page, fc 5", "a supervisor-only page, fc 1", "a supervisor-only page, fc 5" };
        u32 fc = i == 1 ? 1 : 5;
        done();
        treset(); if (i == 0) { var = 4; mk_wp(); } else { var = 0; mk_s(); } load(); begin(); env_on();
        o = ptest(0, fc, P.la, 7, 1); m[0] = psr(); o2 = ptest(1, fc, P.la, 7, 1); m[1] = psr();
        run();
        id = QN(22, i + 1);
        str(id); str(" | "); str(wn[i]); str(" |");
        if (!ran(ops + nops - 1)) { notrun(id); continue; }
        str(" PTESTW 7: MMUSR="); hexn(*m[0], 4); str(" A1="); place(o->oa1); str(" PTESTR 7: MMUSR="); hexn(*m[1], 4); str(" A1="); place(o2->oa1); changes();
        if (*m[0] != *m[1]) str(" | exp the same MMUSR for both");
        verdict(id, *m[0] == *m[1] && o->oa1 == o2->oa1, 1);
    }

    /* Q28: N with a function code table and indirection */
    str("# Q28: the number of levels (N) that PTEST level 7 reports with a function code table, three tables and an\n"
        "# indirect descriptor in the last: five descriptors are fetched.\n");
    var = 0; search_case(QN(28, 1), "function code table, three levels, indirection", mk_fclind, 5, 1);

    /* Q27: PLOAD of an address whose entry has B */
    done();
    treset(); var = 2; mk_inv(); load(); begin(); env_on();
    pload(1, 5, P.la); ptest(1, 5, P.la, 0, 0); m[0] = psr();
    o = wr(2, 5, Bt + P.ent[2], PG(2) | 1);
    pload(1, 5, P.la); ptest(1, 5, P.la, 0, 0); m[1] = psr();
    run();
    id = QN(27, 1);
    str(id); str(" | PLOADR of an address with an invalid page descriptor (an entry with B); the descriptor is then made valid in memory and PLOADR is given again: is the entry made anew |");
    if (!ran(ops + nops - 1)) notrun(id);
    else {
        int ok = (*m[1] & (M_B | M_I)) == 0;
        pr_m("level 0 after the first", m[0]); pr_m("after the second", m[1]); pr_ev(o); changes();
        if (!ok) str(" | assumed: B and I clear after the second");
        verdict(id, ok, 1);
    }

    /* Q10: which entries are replaced */
    str("# Q10: the translation cache's replacement, for information: 64 pages loaded by PLOADR in turn, then PTEST level 0\n"
        "# of each. Bit n of the first mask: page n still has an entry; of the second: page 32 + n.\n");
    for (i = 0; i < 2; i++) {
        u32 lo = 0, hi = 0, cnt = 0;
        if (i && !eon) continue;
        done();
        treset(); mk_many64(); load(); begin(); env_on();
        if (!i) for (j = 0; j < 64; j++) pload(1, 5, WA(j));
        else {
            for (j = 0; j < 22; j++) pload(1, 5, WA(j));
            for (j = 0; j < 8; j++) rd(2, 5, WA(j) + 0x40);
            for (j = 22; j < 64; j++) pload(1, 5, WA(j));
        }
        for (j = 0; j < 64; j++) { ptest(1, 5, WA(j), 0, 0); q10[j] = 0x04000000; pm_from(R_PSR, &q10[j]); }
        run();
        id = QN(10, i + 1);
        str(id); str(i ? " | 22 pages loaded, pages 0 to 7 read again, then pages 22 to 63 loaded |" : " | 64 pages loaded in turn |");
        if (!ran(ops + nops - 1)) { notrun(id); continue; }
        for (j = 0; j < 64; j++) if (!((q10[j] >> 16) & M_I)) { if (j < 32) lo |= 1u << j; else hi |= 1u << (j - 32); cnt++; }
        str(" entries: "); hexn(lo, 8); ch(' '); hexn(hi, 8); str(", "); dec(cnt);
        verdict(id, 0, 1);
    }

    if (!eon) { str("# The rest of group Q needs translation on: skipped.\n"); n_skip += 50; return; }

    /* Q1: the stages of the pipe in a fault's frame */
    str("# Q01: a data fault while a prefetch is pending, fetch faults with stage B, and the stage images of a data fault.\n"
        "# Page 8 is valid and ends with the code named; page 9 behind it is invalid and begins with RTS (or as said).\n");
    f_begin(); setl(PG(7) + 0xffc, 0x4e712011);
    o = o_new(1, 0x4e90, 0, 0, 0); o->a0 = WA(8) + 0xffe; o->a1 = WA(4) + 0x124; o->flags |= F_FRAME; run();
    f_show(QN(1, 1), "MOVE.L (A1),D0 in the last word of the valid page, its operand in an invalid page: which fault comes, and RC, RB, FC, FB (frame)", o, -1, 0, 0, 1); f_end();
    f_begin(); setl(PG(7) + 0xffc, 0x4e712011);
    o = o_new(1, 0x4e90, 0, 0, 0); o->a0 = WA(8) + 0xffe; o->a1 = WA(4) + 0x124; o->flags |= P_COMPLETE | F_FRAME; o->frn = 1;
    o->dib = 0xc0de0011; o->pokev = PG(7) - WA(8); run();
    f_show(QN(1, 2), "the same, every fault completed by the handler (the read gets $C0DE0011 and up; the frame is the second exception's)", o, -1, 0, 0, 1); f_end();
    f_begin(); setl(PG(7) + 0xffc, 0x4e71303c); setl(PG(8), 0x12344e75);
    o = o_new(1, 0x4e90, 0, 0, 0); o->a0 = WA(8) + 0xffe; o->flags |= F_FRAME; run();
    f_show(QN(1, 3), "MOVE.W #$1234,D0 with its first word the last of the valid page and its second in the invalid page (frame)", o, -1, 0, 0, 1); f_end();
    f_begin(); setl(PG(7) + 0xffc, 0x4e71303c); setl(PG(8), 0x12344e75);
    o = o_new(1, 0x4e90, 0, 0, 0); o->a0 = WA(8) + 0xffe; o->flags |= P_COMPLETE | F_FRAME; o->frn = 1; o->pokev = PG(7) - WA(8); run();
    f_show(QN(1, 4), "the same, each fetch completed through the frame (D0 should end in 1234; the frame is the second exception's, if any)", o, -1, 0, 0, 1); f_end();
    f_begin(); setl(PG(7) + 0xffc, 0x303c1234);
    o = o_new(1, 0x4e90, 0, 0, 0); o->a0 = WA(8) + 0xffc; o->flags |= F_FRAME; run();
    f_show(QN(1, 5), "MOVE.W #$1234,D0 as the last two words of the valid page, the next instruction in the invalid page (frame)", o, -1, 0, 0, 1); f_end();
    f_begin(); setl(PG(7) + 0xffc, 0x303c1234);
    o = o_new(1, 0x4e90, 0, 0, 0); o->a0 = WA(8) + 0xffc; o->flags |= P_COMPLETE; o->pokev = PG(7) - WA(8); run();
    f_show(QN(1, 6), "the same, the fetch completed through the frame", o, -1, 0, 0, 1); f_end();
    f_begin(); o = rd(2, 5, WA(4) + 0x124); o->flags |= P_COMPLETE | F_IMGC | F_FRAME; o->img = 0x725a; o->dib = 0xc0de0011; run();
    f_show(QN(1, 7), "a long word read completed; the handler also puts MOVEQ #$5A,D1 into stage C's image and leaves RC as it is: D1 = $5A if the image is executed (frame as it came)", o, -1, 0, 0, 1); f_end();
    f_begin(); o = rd(2, 5, WA(4) + 0x124); o->nw = 2; o->w[1] = 0x4e71; o->flags |= P_COMPLETE | F_IMGB | F_FRAME; o->img = 0x725a; o->dib = 0xc0de0011; run();
    f_show(QN(1, 8), "the same with a NOP behind the read and MOVEQ #$5A,D1 into stage B's image", o, -1, 0, 0, 1); f_end();

    /* Q2: an access across a page boundary, completed or repaired */
    str("# Q02: an access that crosses from valid page 3 into invalid page 4. P+$02FFC is the last long word of page 3's\n"
        "# memory, P+$03000 the first of the memory behind page 4's descriptor.\n");
    for (i = 0; i < 5; i++) {
        static const char *const wn[5] = { "a long word written at +$FFE, completed by the handler: is the second part left alone (frame)",
            "a word written at +$FFF, completed", "a long word written at +$FFD, completed",
            "a long word written at +$FFE; the handler makes page 4 valid, PFLUSHA, RTE: what is written",
            "a word written at +$FFF, repaired the same way" };
        static const u16 off[5] = { 0xffe, 0xfff, 0xffd, 0xffe, 0xfff };
        f_begin(); o = wr(i == 1 || i == 4 ? 1 : 2, 5, WA(3) + off[i], 0x11223344);
        if (i < 3) o->flags |= P_COMPLETE | (i ? 0 : F_FRAME);
        else { o->flags |= P_REPAIR; o->poke = (u32 *)(f_pte + 16); o->pokev = PG(3) | 1; }
        run();
        f_show(QN(2, i + 1), wn[i], o, -1, 0, 0, 1); f_end();
    }
    for (i = 0; i < 4; i++) {
        static const char *const wn[4] = { "a long word read at +$FFE, completed with $C0DE0011 in the data input buffer: which bytes of D0 come from it (frame)",
            "a long word read at +$FFD, completed the same way", "a long word read at +$FFF, completed the same way", "a word read at +$FFF, completed the same way" };
        static const u16 off[4] = { 0xffe, 0xffd, 0xfff, 0xfff };
        f_begin(); o = rd(i == 3 ? 1 : 2, 5, WA(3) + off[i]); o->flags |= P_COMPLETE | (i ? 0 : F_FRAME); o->dib = 0xc0de0011; run();
        f_show(QN(2, i + 6), wn[i], o, -1, 0, 0, 1); f_end();
    }

    /* Q3: the locked instructions completed by the handler */
    str("# Q03: TAS, CAS and CAS2 on invalid pages with DF cleared by the handler, which does nothing else; the CCR on entry\n"
        "# is named. The first probe: TAS is taken as done, CCR 00 stayed 00.\n");
    for (i = 0; i < 2; i++) {
        f_begin(); o = o_new(1, 0x4ad0, 0, 0, 0); o->a0 = WA(4) + 0x124; o->flags |= P_COMPLETE; o->dib = 0; o->ccr = i ? 0 : 0x1f; run();
        XLONG(0x01d5);
        f_show(QN(3, i + 1), i ? "TAS (A0), CCR $00 on entry" : "TAS (A0), CCR $1F on entry", o, -1, 0, 0, 1); f_end();
    }
    for (i = 0; i < 3; i++) {
        static const char *const wn[3] = { "CAS.L D0,D1,(A0), D0 equal to the value supplied, CCR $1F on entry", "the same, CCR $00 on entry", "CAS.L D0,D1,(A0), D0 not equal, CCR $1F on entry" };
        f_begin(); o = o_new(2, 0x0ed0, 0x0040, 0, 0); o->a0 = WA(4) + 0x124; o->flags |= P_COMPLETE; o->dib = 0x12345678;
        o->d0 = i == 2 ? 0x55555555 : 0x12345678; o->ccr = i == 1 ? 0 : 0x1f; run();
        f_show(QN(3, i + 3), wn[i], o, -1, 0, 0, 1); f_end();
    }
    for (i = 0; i < 2; i++) {
        f_begin(); o = o_new(3, 0x0efc, 0x8040, 0x9040, 0); o->a0 = WA(4) + 0x124; o->a1 = WA(9) + 0x40; o->d0 = 0x12345678;
        if (i) { o->flags |= P_COMPLETE; o->dib = 0x12345678; o->ccr = 0x1f; } else o->flags |= F_FRAME;
        run();
        f_show(QN(3, i + 6), i ? "CAS2.L D0:D0,D1:D1,(A0):(A1) on two invalid pages, DF cleared at each fault, CCR $1F on entry" : "CAS2.L D0:D0,D1:D1,(A0):(A1) on two invalid pages (frame)", o, -1, 0, 0, 1); f_end();
    }
    for (i = 0; i < 2; i++) {
        f_begin(); o = o_new(2, 0x0ed0, 0x0040, 0, 0); o->a0 = WA(5) + 0x124; o->d0 = i ? 0x55555555 : sig(PG(4) + 0x124); o->flags |= F_FRAME; run();
        f_show(QN(3, i + 8), i ? "CAS.L on a write-protected page, the compare not equal (nothing would be written): is there a fault, and at which cycle" : "CAS.L on a write-protected page, the compare equal (frame)", o, -1, 0, 0, 1); f_end();
    }

    /* Q26: an entry made with E clear, used after E is set */
    {
        int old = eon;
        done();
        treset(); var = 0; mk_plain(); load(); begin(); eon = 0; env_on(); eon = old;
        pload(1, 5, P.la);
        o2 = wr(2, 5, Bt + P.ent[2], PG(2));    /* the page descriptor made invalid in memory: only an entry can answer now */
        z[0] = P.tc;
        o = pm_to(R_TC | FD, z); o->flags |= F_GUARD; o->gptr = &e_chk; o->gval = COVER;
        o = rd(2, 5, P.la);
        run();
        id = QN(26, 1);
        str(id); str(" | PLOADR with E clear; the page descriptor is then made invalid in memory, E is set by PMOVEFD (no flush) and the page is read: the entry made with E clear answers, or a search finds the invalid descriptor |");
        if (!ran(o)) notrun(id);
        else {
            int ok = !o->nexc && o->od0 == sig(PG(2) + 0x124);
            str(" D0="); value(o->od0); pr_ev(o); pr_ev(o2); changes();
            if (!ok) str(" | assumed: the entry answers, D0 from P+$02124");
            verdict(id, ok, 1);
        }
    }

    /* Q6: a write through a root pointer of type page */
    str("# Q06: a long word written through a root pointer of type page (the entry has M set, so no search can follow), then\n"
        "# PTESTW level 7 with A1, PLOADW and PTESTW level 0.\n");
    for (i = 0; i < 3; i++) {
        static const u8 vv[3] = { 0, 3, 1 };
        static const char *const wn[3] = { "no limit: expected the write at P+$08124 and nothing else", "a lower limit that is met: the same", "an upper limit that refuses: expected a bus error, nothing written" };
        int ok, bad;
        done();
        treset(); var = vv[i]; mk_rootpage(); load(); begin(); env_on();
        o = wr(2, 5, LA3, 0x600dda7a); o2 = ptest(0, 5, LA3, 7, 1); m[0] = psr(); pload(0, 5, LA3); ptest(0, 5, LA3, 0, 0); m[1] = psr();
        run();
        id = QN(6, i + 1);
        str(id); str(" | "); str(wn[i]); str(" |");
        if (!ran(ops + nops - 1)) { notrun(id); continue; }
        if (i < 2) expl(PG(8) + 0x124, 0x600dda7a);
        pr_ev(o); str(" PTESTW 7: MMUSR="); hexn(*m[0], 4); str(" A1="); hexn(o2->oa1, 8); pr_m("PTESTW 0", m[1]);
        bad = changes();
        ok = !bad && (i < 2 ? !o->nexc : o->nexc == 1 && o->e[0].fv == 0xa008 && o->e[0].pc == SL(2));
        verdict(id, ok, 1);
        nkeep = 0; pages_fill();
    }

    /* Q12: the configuration exception and the translation cache */
    str("# Q12: an entry is made (PLOADR), then a PMOVE that takes the configuration exception; PTEST level 0 says whether\n"
        "# the entry is still there (I clear). A valid CRP is put back with FD before the PTEST.\n");
    for (i = 0; i < 4; i++) {
        static const char *const wn[4] = { "PMOVE to TC, E set, a sum of 31", "PMOVEFD to TC, E set, a sum of 31", "PMOVE to CRP, type 0", "PMOVEFD to CRP, type 0" };
        done();
        treset(); mk_many(); load(); begin(); env_on();
        pload(1, 5, WA(1));
        if (i < 2) { z[0] = 0x80c07750; o = pm_to(R_TC | (i ? FD : 0), z); o->flags |= F_GUARD; o->gptr = &e_chk; o->gval = COVER; }
        else { z[0] = 0x7fff0000; z[1] = P.crp[1]; o = pm_to(R_CRP | (i == 3 ? FD : 0), z); pm_to(R_CRP | FD, P.crp); }
        ptest(1, 5, WA(1), 0, 0); m[0] = psr();
        run();
        id = QN(12, i + 1);
        str(id); str(" | "); str(wn[i]); str(" |");
        if (!ran(ops + nops - 1)) { notrun(id); continue; }
        pr_ev(o); pr_m("level 0 afterwards", m[0]);
        verdict(id, 0, 1);
    }

    /* Q18: the CCR that a write fault's frame holds */
    str("# Q18: the status register in the frame of a write fault that follows the instruction's arithmetic: the CCR before\n"
        "# the instruction or after it. The frame printed is that of the write's bus error; its first word is the SR.\n");
    f_begin(); o = o_new(1, 0x5290, 0, 0, 0); o->a0 = WA(4) + 0x124; o->flags |= P_COMPLETE | F_FRAME; o->frn = 1; o->dib = 0x7fffffff; run();
    XLONG(0x0145);
    f_show(QN(18, 1), "ADDQ.L #1,(A0), the read completed with $7FFFFFFF (N and V after it), CCR $00 on entry; then the write completed", o, -1, 0, 0, 1); f_end();
    f_begin(); o = o_new(1, 0xd388, 0, 0, 0); o->a0 = WA(4) + 0x128; o->a1 = WA(9) + 0x44; o->flags |= P_COMPLETE | F_FRAME; o->frn = 2; o->dib = 1; o->ccr = 0x10; run();
    XLONG(0x0145);
    f_show(QN(18, 2), "ADDX.L -(A0),-(A1), the reads completed with 1 and 2, X set on entry (CCR $10): the sum in the data output buffer would be 4", o, -1, 0, 0, 1); f_end();

    /* Q19: MOVEM with its base register in the list */
    f_begin(); o = o_new(2, 0x4cd0, 0x0101, 0, 0); o->a0 = WA(4) + 0x124; o->flags |= P_COMPLETE; o->dib = 0xc0de0000; run();
    XLONG(0x0145);
    f_show(QN(19, 1), "MOVEM.L (A0),D0/A0 from an invalid page, each read completed ($C0DE0000 and $C0DE0001): the second fault's address, D0 and A0", o, -1, 0, 0, 1); f_end();

    f_begin(); o = o_new(2, 0x48d0, 0x0101, 0, 0); o->a0 = WA(4) + 0x124; o->d0 = 0x11111111; o->flags |= P_COMPLETE; run();
    XLONG(0x0105);
    f_show(QN(19, 2), "MOVEM.L D0/A0,(A0) to an invalid page, each write completed: the frames and the data output buffer of the second", o, -1, 0, 0, 1); f_end();

    /* Q23 to Q25: MOVEM again */
    f_begin(); o = o_new(2, 0x48d0, 0x0203, 0, 0); o->a0 = WA(4) + 0x124; o->d0 = 0x11111111; o->d1 = 0x22222222; o->a1 = 0x33333333; o->flags |= P_COMPLETE; run();
    XLONG(0x0105); XLONG(0x0105);
    f_show(QN(23, 1), "MOVEM.L D0-D1/A1,(A0) to an invalid page, each write completed: is the last write a long frame at the instruction too", o, -1, 0, 0, 1); f_end();
    f_begin(); o = o_new(2, 0x48d0, 0x0003, 0, 0); o->a0 = WA(4) + 0x124; o->d0 = 0x11111111; o->d1 = 0x22222222; o->flags |= P_COMPLETE | F_TRACE; run();
    f_show(QN(24, 1), "a traced MOVEM.L D0-D1,(A0) to an invalid page, each write completed: two bus errors, then the trace", o, -1, 0, 0, 1); f_end();
    f_begin(); o = o_new(2, 0x4cd0, 0x0003, 0, 0); o->a0 = WA(4) + 0x124; o->flags |= P_COMPLETE | F_TRACE; o->dib = 0xc0de0000; run();
    f_show(QN(25, 1), "a traced MOVEM.L (A0),D0-D1 from an invalid page, each read completed", o, -1, 0, 0, 1); f_end();
}

/* ---- group Z: times, for information --------------------------------------------------------------------- */
static void group_z(void)
{
    static u32 req[16], t0[2], t1[2];
    static const char *const zn[9] = { "the loop alone", "PTESTR #5,(A0),#7 (three short levels)", "PFLUSHA", "PFLUSHA; PLOADR #5,(A0) (three short levels)",
        "PFLUSHA; PLOADR, three long levels", "PFLUSHA; PLOADR, four short levels, 256-byte pages", "MOVE.L (A0),D0 through the window (an entry is there)",
        "PFLUSHA; MOVE.L (A0),D0 through the window", "PMOVE (A1),TC (the same value, with the flush)" };
    void *tb;
    u32 i, r, freq = 0;
    str("\n# Z: time, for information (Z00 to Z08 as in the first probe; Z10 on are question 9). E-clock ticks (timer.device, ReadEClock) around one call that runs 1,000 turns of the\n"
        "# instructions named, in supervisor state with interrupts masked and both caches off; the least and the most of 5.\n"
        "# Take the loop alone off the others. These lines differ from run to run.\n");
    if (call_opendev("timer.device", req)) { str("Z no timer.device: nothing measured\n"); return; }
    tb = (void *)req[5];                        /* io_Device */
    for (i = 0; i < 9; i++) {
        u32 lo = 0xffffffff, hi = 0, bad = 0;
        if (!eon && i >= 6) continue;
        done();
        for (r = 0; r < 5; r++) {
            struct op *o;
            u32 k = 2, t;
            treset(); var = i == 4 ? 1 : 0;
            if (i == 5) mk_shape(); else mk_plain();
            load(); begin(); env_on();
            o = o_new(2, 0x343c, 999, 0, 0);    /* MOVE.W #999,D2 */
            if (i == 2 || i == 3 || i == 4 || i == 5 || i == 7) { o->w[k++] = 0xf000; o->w[k++] = 0x2400; }
            if (i == 1) { o->w[k++] = 0xf010; o->w[k++] = 0x9e15; }
            if (i == 3 || i == 4 || i == 5) { o->w[k++] = 0xf010; o->w[k++] = 0x2215; }
            if (i == 6 || i == 7) o->w[k++] = 0x2010;
            if (i == 8) { o->w[k++] = 0xf011; o->w[k++] = 0x4000; o->a1 = (u32)&e_tc; }
            o->w[k] = 0x51ca; o->w[k + 1] = 0xfffe - 2 * (k - 2); k += 2;
            o->nw = k; o->a0 = P.la;
            freq = call_eclock(tb, t0);
            run();
            call_eclock(tb, t1);
            t = t1[1] - t0[1];
            if (!ran(o) || o->nexc) { bad = 1 + o->nexc; break; }
            if (t < lo) lo = t;
            if (t > hi) hi = t;
        }
        str("Z0"); dec(i); str(" time 1000 x "); str(zn[i]);
        if (bad) { str(" | not run or ended by an exception\n"); continue; }
        str(" | least "); dec(lo); str(" most "); dec(hi); str(" ticks\n");
    }
    /* question 9: the same loops with the chip's caches on, so that the length of this board's bus cycle shows */
    str("# Z10 to Z21: the loop with both caches off, with the instruction cache on, and with both on. The cache register is\n"
        "# written inside the operation and both caches are off and empty again before it ends.\n");
    for (i = 0; i < 12; i++) {
        static const char *const cn[3] = { "both caches off", "the instruction cache on", "both caches on" };
        static const char *const bn[4] = { "the loop alone", "PTESTR #5,(A0),#7 (three short levels)", "MOVE.L (A0),D0 through the window (an entry is there)",
            "PFLUSHA; MOVE.L (A0),D0 through the window" };
        u32 lo = 0xffffffff, hi = 0, bad = 0, c = i / 4, b = i % 4;
        if (!eon && b >= 2) continue;
        done();
        for (r = 0; r < 5; r++) {
            struct op *o;
            u32 k = 2, t;
            treset(); var = 0; mk_plain(); load(); begin(); env_on();
            o = o_new(2, 0x4e7b, 0x0002, 0, 0);         /* MOVEC D0,CACR */
            o->d0 = c == 0 ? 0x0808 : c == 1 ? 0x0809 : 0x0909;
            o->w[k++] = 0x343c; o->w[k++] = 999;        /* MOVE.W #999,D2 */
            if (b == 1) { o->w[k++] = 0xf010; o->w[k++] = 0x9e15; }
            if (b == 3) { o->w[k++] = 0xf000; o->w[k++] = 0x2400; }
            if (b >= 2) o->w[k++] = 0x2010;
            o->w[k] = 0x51ca; o->w[k + 1] = 0xfffe - 2 * (k - 4); k += 2;
            o->w[k++] = 0x4e7b; o->w[k++] = 0x1002;     /* MOVEC D1,CACR: both off and emptied */
            o->d1 = 0x0808; o->nw = k; o->a0 = P.la;
            freq = call_eclock(tb, t0);
            run();
            call_eclock(tb, t1);
            t = t1[1] - t0[1];
            if (!ran(o) || o->nexc) { bad = 1 + o->nexc; break; }
            if (t < lo) lo = t;
            if (t > hi) hi = t;
        }
        str("Z"); dec(10 + i); str(" time 1000 x "); str(bn[b]); str(", "); str(cn[c]);
        if (bad) { str(" | not run or ended by an exception\n"); continue; }
        str(" | least "); dec(lo); str(" most "); dec(hi); str(" ticks\n");
    }
    str("# Z30 to Z33: a search that must write three used bits against one that finds them set. Each turn first writes the\n"
        "# three descriptors (MOVEM.L D3-D5,(A1)), with U set or clear, then PFLUSHA, then the instruction named.\n");
    for (i = 0; i < 4; i++) {
        static const char *const un[4] = { "PLOADR #5,(A0), used bits set", "PLOADR #5,(A0), used bits clear",
            "MOVE.L (A0),D0 through the window, used bits set", "MOVE.L (A0),D0 through the window, used bits clear" };
        u32 lo = 0xffffffff, hi = 0, bad = 0;
        if (!eon && i >= 2) continue;
        done();
        for (r = 0; r < 5; r++) {
            struct op *o;
            u32 k = 3, t, u = (i & 1) ? 0 : 8;
            treset(); mk_adj(); load(); begin(); env_on();
            o = o_new(3, 0x4cea, 0x0038, 56, 0);        /* MOVEM.L (56,A2),D3-D5: the three descriptors, from this record */
            o->w[k++] = 0x48d1; o->w[k++] = 0x0038;     /* MOVEM.L D3-D5,(A1) */
            o->w[k++] = 0xf000; o->w[k++] = 0x2400;
            if (i < 2) { o->w[k++] = 0xf010; o->w[k++] = 0x2215; } else o->w[k++] = 0x2010;
            o->w[k] = 0x51c9; o->w[k + 1] = 0xfffe - 2 * (k - 3); k += 2;      /* DBRA D1 */
            o->nw = k; o->a0 = P.la; o->a1 = Bt + adj_off; o->d1 = 999;
            o->poke = (u32 *)(D(adj_off)[0] | u); o->pokev = D(adj_off)[1] | u; o->dib = D(adj_off)[2] | u;
            freq = call_eclock(tb, t0);
            run();
            call_eclock(tb, t1);
            t = t1[1] - t0[1];
            if (!ran(o) || o->nexc) { bad = 1 + o->nexc; break; }
            if (t < lo) lo = t;
            if (t > hi) hi = t;
        }
        str("Z"); dec(30 + i); str(" time 1000 x MOVEM.L D3-D5,(A1); PFLUSHA; "); str(un[i]);
        if (bad) { str(" | not run or ended by an exception\n"); continue; }
        str(" | least "); dec(lo); str(" most "); dec(hi); str(" ticks\n");
    }
    str("Z E-clock "); dec(freq); str(" Hz\n");
    ex_a0a1(5, req);
}

/* ---- main ----------------------------------------------------------------------------------------------- */
#define RAWSIZE (TSIZE + PSIZE + 0x8000 + 2 * TSIZE)
int probe_main(void)
{
    u8 *me = (u8 *)ex_a0a1(4, 0);
    void *wb = 0;
    u32 i, attn, win = 0, top = 0, *node, werr2 = 0;
    const char *where = "mmuprobe2.txt", *where2 = "mmuprobe2.bak";
    int arg_off = 0;
    if (!*(u32 *)(me + 172)) {                  /* pr_CLI == 0: started from the Workbench */
        ex_a0a1(0, me + 92);
        wb = (void *)ex_a0a1(1, me + 92);
    }
    else if (sv_arg && (sv_arg[0] | 0x20) == 'o' && (sv_arg[1] | 0x20) == 'f' && (sv_arg[2] | 0x20) == 'f') { arg_off = 1; where = "mmuprobe2-off.txt"; where2 = "mmuprobe2-off.bak"; }
    dos = call_openlib("dos.library", 36);
    if (!dos) { if (wb) ex_a0a1(2, wb); return 20; }
    con = wb ? (win = dos3(0, (u32)"CON:20/20/600/180/mmuprobe2", 1006, 0)) : dos3(3, 0, 0, 0);

    attn = *(u16 *)((u8 *)EXEC + 296);          /* AttnFlags */
    if (!(attn & 4) || (attn & 8)) {
        say("mmuprobe2 needs a 68030. This system reports another processor; nothing was run.\n");
        goto out;
    }
    raw = call_alloc(RAWSIZE);
    if (!raw) { say("mmuprobe2 needs 400 KB of memory in one piece; nothing was run.\n"); goto out; }
    all = call_alloc(ALLSIZE);
    if (!all) { say("mmuprobe2 needs 330 KB more memory for its text; nothing was run.\n"); goto out2; }
    file = dos3(0, (u32)where, 1006, 0);
    if (!file) { where2 = "RAM:mmuprobe2.bak"; file = dos3(0, (u32)(where = "RAM:mmuprobe2.txt"), 1006, 0); }
    if (!file) { say("Cannot write mmuprobe2.txt, neither in the current drawer nor in RAM:.\n"); goto out2; }
    say("mmuprobe2: asking the 68030, please wait (6 to 20 minutes from a floppy disk)...\n");
    Bt = ((u32)raw + 0x7fff) & ~0x7fffu; Pp = Bt + TSIZE;
    img = (u32 *)(Pp + PSIZE); pri = img + TSIZE / 4;

    str("mmuprobe 2, cleanroom-68020, 22 December 2026\nAttnFlags "); hexn(attn, 4);
    str(", exec version "); dec(*(u16 *)((u8 *)EXEC + 20));
    str("\n# name | what is asked (chk: the manual settles it; open n: an open point of the study's 2.4.1; 4.6.1 x: a row of that\n"
        "# table) | result | exp: what the manual says as we read it, only where the result differs | verdict\n"
        "# OK as expected; DIFF not as expected; INFO: nothing is promised, the value is wanted.\n"
        "# The expectations are the manual as we read it, corrected to what the chip of 20 December 2026 answered.\n"
        "# The open points: 1 U in an indirect descriptor; 2 a root of type page under FCL; 3 M under WP; 4 U under an S\n"
        "# violation; 5, 6 what TC accepts; 7 the addition of early termination; 8 does PTEST write U or M (step a of\n"
        "# every case of group S: the tables must be unchanged); 9 what N holds.\n"
        "# NOT RUN, SKIPPED: said why. Every line ends with ~ and the sum of its bytes before that (modulo 65536, in hex).\n"
        "# A complete file ends with END, the number of lines before it and the sum of all their bytes.\n"
        "# T+$x: a place in the program's tables; P+$x: in its pages; W+$x: the logical address $80000000 + x; slot+$x: the\n"
        "# instruction under test.\n");
    flush(); sync(handler());                   /* on the disk before anything risky */

    /* the memory the machine uses: all of it must be below the window */
    str("\n# The machine\n");
    for (node = *(u32 **)((u8 *)EXEC + 322); node[0]; node = (u32 *)node[0]) {
        str("memory "); hexn(node[5], 8); str(" to "); hexn(node[6], 8); str(", attributes "); hexn(*(u16 *)((u8 *)node + 14), 4); ch('\n');
        if (node[6] > top) top = node[6];
    }
    if ((u32)_start > top) top = (u32)_start;
    if ((u32)&i > top) top = (u32)&i;
    if ((u32)EXEC > top) top = (u32)EXEC;
    if ((u32)raw + RAWSIZE > top) top = (u32)raw + RAWSIZE;
    str("program at "); hexn((u32)_start, 8); str(", tables at "); hexn(Bt, 8); str(", pages at "); hexn(Pp, 8); str(", stack near "); hexn((u32)&i, 8); str(" of "); hexn(*(u32 *)(*(u32 *)((u32)EXEC + 276) + 58), 8); ch('-'); hexn(*(u32 *)(*(u32 *)((u32)EXEC + 276) + 62), 8); ch('\n');
    done();
    begin(); run();                             /* an empty list: the harness reads the registers */
    if ((u32)sv_vbr > top) top = sv_vbr;
    str("VBR "); hexn(sv_vbr, 8); str(", CACR "); hexn(sv_cacr, 8); ch('\n');
    if (!sv_mmu) str("R00 | the MMU registers as found | PMOVE from an MMU register trapped: there is no MMU here. Every case is run all the same.\n");
    else {
        str("R00 | the MMU registers as found | TC="); hexn(sv_tc, 8); str(" TT0="); hexn(sv_tt0, 8); str(" TT1="); hexn(sv_tt1, 8);
        str(" CRP="); hexn(sv_crp[0], 8); ch('_'); hexn(sv_crp[1], 8); str(" SRP="); hexn(sv_srp[0], 8); ch('_'); hexn(sv_srp[1], 8);
        str(" MMUSR="); hexn(sv_psr, 4); str(" | INFO\n");
    }
    if (sv_handsoff) {
        str("\nTranslation is switched on (TC's E bit is set): another program uses the MMU. Nothing was written to the MMU and\n"
            "no case was run. Please start the machine from this disk alone, without SetPatch or MMU tools, and run again.\n");
        endline();
        say("Translation is already on: another program uses the MMU. Nothing was run.\nPlease start from the probe's own disk.\n");
        goto close;
    }
    cover_ok = top <= WIN && !arg_off;
    eon = cover_ok;
    if (arg_off) str("Started as \"mmuprobe off\": translation is never switched on. The searches are asked with E clear,\n"
                     "the cases that need an access through the tables are skipped.\n");
    else if (!cover_ok) str("Memory in use reaches $80000000 or above: translation is never switched on. The searches are asked with E clear,\n"
                       "the cases that need an access through the tables are skipped.\n");
    pages_fill();
    flush(); sync(handler());

    /* the canary: translation on under the cover, with a valid tree, and off again */
    if (eon) {
        struct op *o, *o2;
        int tr;
        treset(); var = 0; mk_plain(); load(); begin(); env_on(); o = pm_from(R_TC, mem[61]); o2 = rd(2, 5, P.la); run();
        line("R08", "chk translation on, with TT0 covering everything below $80000000, a read through the window, and off again");
        /* the read must come from one of the program's own pages: a processor that takes PMOVE but does not translate
         * (a 68EC030) reads whatever is at $80000000 up, and the cases that run code through the window would be lost */
        tr = ran(o2) && !o2->nexc && (o2->od0 ^ SIGK) - Pp < PSIZE;
        if (!ran(o)) notrun("R08");
        else { str(" TC read "); hexn(mem[61][0], 8); str(" D0="); value(o2->od0); pr_ev(o); pr_ev(o2); changes(); verdict("R08", mem[61][0] == TC3 && !o->nexc && tr, 0); }
        if (!tr) {
            cover_ok = 0; eon = 0;
            str("The read through the window did not come from the program's pages: this processor does not translate, or the\n"
                "list was not run. Translation is not switched on again. The searches are asked with E clear, the cases that\n"
                "need an access through the tables are skipped.\n");
        }
        flush(); sync(handler());
    }
    group_r(); flush(); sync(handler());
    group_x(); flush(); sync(handler());
    group_s(); flush(); sync(handler());
    group_a(); flush(); sync(handler());
    group_t(); flush(); sync(handler());
    group_f(); flush(); sync(handler());
    group_q(); flush(); sync(handler());
    str("\nSUMMARY ok "); dec(n_ok); str(" diff "); dec(n_diff); str(" info "); dec(n_info); str(" not run or skipped "); dec(n_skip);
    str(" lost lists "); dec(sv_lost); ch('\n');
    flush(); sync(handler());                   /* every answer is on the disk before the timing starts */
    group_z();
    begin(); run();
    endline();
close:
    flush();
    i = handler();
    if (!dos3(1, file, 0, 0)) werr = 1;
    sync(i);
    /* the same text a second time, from memory, under another name */
    file = dos3(0, (u32)where2, 1006, 0);
    if (!file) werr2 = 1;
    else {
        u32 p = 0;
        while (p < nall) {
            u32 n = nall - p > 8192 ? 8192 : nall - p;
            if (dos3(2, file, (u32)(all + p), n) != n) { werr2 = 1; break; }
            p += n;
        }
        if (handler()) dos3(4, handler(), 27, 0);
        if (!dos3(1, file, 0, 0)) werr2 = 1;
        dos3(5, 50, 0, 0);
    }

    say("As the manual says: "); saynum(n_ok); say("\nDifferent:          "); saynum(n_diff);
    say("\nInformation:        "); saynum(n_info); say("\nNot run:            "); saynum(n_skip);
    for (i = 0; i < n_diff && i < 24; i++) { say(i ? " " : "\n  differ: "); say(diffs[i]); }
    say(werr ? "\nWRITE ERROR: the file is not complete. Is the disk full?\n" : "\nResults are in ");
    if (!werr) { say(where); say(werr2 ? "\nThe second copy could not be written.\n" : " and, a second time, in "); if (!werr2) say(where2);
                 say("\nPlease return both files. Differences are what we want to learn; they are not faults.\n"); }
out2:
    if (all) call_free(all, ALLSIZE);
    call_free(raw, RAWSIZE);
out:
    if (win) { dos3(5, 500, 0, 0); dos3(1, win, 0, 0); }
    ex_a0a1(3, dos);
    if (wb) ex_a0a1(2, wb);
    return 0;
}
