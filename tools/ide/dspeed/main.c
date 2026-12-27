/*
 * dspeed: how fast a file is written to and read from a disk, through the file system (session D1, 27 December
 * 2026; docs/IDE_SPEC.md section 12).  Written from scratch for this project; it uses dos.library and
 * exec.library only, and looks for the IDE board (5194/7) only to leave marks for the simulation's log.
 *
 *   dspeed [KB]          writes the file dspeed.dat of KB kilobytes (default 4096, a multiple of 128) into the
 *                        current directory, reads it back and compares it; says the time of each and the
 *                        number of long words that were wrong.  The file stays.
 *   dspeed CHECK [KB]    reads the file an earlier run left and compares it (after a reset: what was written
 *                        must still be there)
 *   dspeed DELETE        deletes the file
 *
 * The time is AmigaDOS's (DateStamp: ticks of 20 ms), so a run should last a second or more on a real machine.
 * A mark: one byte of the board's ROM read at an odd address, which nothing else does once the driver runs;
 * the bench's log of the board shows it (tb/boot/tb_boot.cpp) with its clock.
 */
typedef unsigned long u32; typedef unsigned char u8;
extern u32 libcall(void *base, int lvo, u32 d0, u32 d1, u32 d2, u32 d3, u32 a0, u32 a1);
extern char *cmdline; extern u32 cmdlen;
extern void *execbase;
#define EXEC execbase
#define CHUNK 131072ul
static void *dos, *expn; static u32 out; static volatile u8 *board;
static char line[160]; static u32 nl_;
#define X(l, d0, d1, a0, a1) libcall(EXEC, l, d0, d1, 0, 0, (u32)(a0), (u32)(a1))
#define D(l, d1, d2, d3) libcall(dos, l, 0, (u32)(d1), (u32)(d2), (u32)(d3), 0, 0)
static void flush(void) { if (nl_) D(-48, out, line, nl_); nl_ = 0; }
static void ch(char c) { if (nl_ == sizeof line) flush(); line[nl_++] = c; }
static void str(const char *s) { while (*s) ch(*s++); }
static void dec(u32 v) { char t[12]; int i = 0; do t[i++] = (char)('0' + v % 10); while (v /= 10); while (i) ch(t[--i]); }
static u32 ticks(void) { u32 ds[3]; D(-192, ds, 0, 0); return ds[0] * 4320000ul + ds[1] * 3000ul + ds[2]; }
static u32 pat(u32 i) { i = i * 0x9E3779B1ul + 0x01234567ul; return i ^ (i >> 15); }
static void mark(void) { if (board) (void)board[1]; }
static void rate(const char *what, u32 kb, u32 t)
{
    str(what); dec(kb); str(" KB in "); dec(t * 20); str(" ms");
    if (t) { str(": "); dec(kb * 50 / t); str(" KB/s"); }
    ch('\n'); flush();
}
static int word(const char *w)                /* is the next word of the command line this one?  Then skip it */
{
    u32 i = 0;
    while (cmdlen && *cmdline == ' ') { cmdline++; cmdlen--; }
    while (w[i]) { if (i >= cmdlen || (cmdline[i] & 0xDF) != w[i]) return 0; i++; }
    if (i < cmdlen && cmdline[i] > ' ') return 0;
    cmdline += i; cmdlen -= i;
    return 1;
}
static u32 number(u32 dflt)
{
    u32 v = 0, any = 0;
    while (cmdlen && *cmdline == ' ') { cmdline++; cmdlen--; }
    while (cmdlen && *cmdline >= '0' && *cmdline <= '9') { v = v * 10 + (u32)(*cmdline - '0'); cmdline++; cmdlen--; any = 1; }
    return any ? v : dflt;
}
u32 dspeed_main(void)
{
    static const char name[] = "dspeed.dat";
    u32 *buf, kb, n, i, k, f, t, bad = 0, rc = 0, cd; int check, del;
    dos = (void *)X(-552, 0, 0, 0, "dos.library");
    if (!dos) return 20;
    out = D(-60, 0, 0, 0);
    expn = (void *)X(-552, 0, 0, 0, "expansion.library");
    if (expn) { cd = libcall(expn, -72, 5194, 7, 0, 0, 0, 0); if (cd) board = *(volatile u8 **)(cd + 32); }
    del = word("DELETE"); check = word("CHECK"); kb = number(4096);
    if (del) { str(D(-72, name, 0, 0) ? "dspeed.dat deleted\n" : "dspeed.dat could not be deleted\n"); flush(); goto end; }
    if (kb < 128 || (kb & 127)) { str("dspeed [CHECK] [KB]: KB is a multiple of 128\n"); flush(); rc = 10; goto end; }
    n = kb / 128;
    buf = (u32 *)X(-198, CHUNK, 0, 0, 0);
    if (!buf) { str("dspeed: no memory\n"); flush(); rc = 20; goto end; }
    str(board ? "dspeed: the IDE board 5194/7 is there\n" : "dspeed: no IDE board 5194/7 (the test runs all the same)\n"); flush();
    if (!check) {
        mark();
        f = D(-30, name, 1006, 0);
        if (!f) { str("dspeed: the file could not be made\n"); flush(); rc = 20; goto mem; }
        t = ticks();
        for (k = 0; k < n; k++) {
            for (i = 0; i < CHUNK / 4; i++) buf[i] = pat(k * (CHUNK / 4) + i);
            if (D(-48, f, buf, CHUNK) != CHUNK) { str("dspeed: a write failed\n"); flush(); rc = 20; D(-36, f, 0, 0); goto mem; }
        }
        D(-36, f, 0, 0);
        t = ticks() - t;
        mark();
        rate("written ", kb, t);
    }
    mark();
    f = D(-30, name, 1005, 0);
    if (!f) { str("dspeed: there is no file dspeed.dat\n"); flush(); rc = 20; goto mem; }
    t = ticks();
    for (k = 0; k < n; k++) {
        for (i = 0; i < CHUNK / 4; i++) buf[i] = 0;
        if (D(-42, f, buf, CHUNK) != CHUNK) { str("dspeed: a read failed, or the file is shorter\n"); flush(); rc = 20; D(-36, f, 0, 0); goto mem; }
        for (i = 0; i < CHUNK / 4; i++) if (buf[i] != pat(k * (CHUNK / 4) + i)) bad++;
    }
    D(-36, f, 0, 0);
    t = ticks() - t;
    mark();
    rate(check ? "checked " : "read back ", kb, t);
    dec(bad); str(" long words wrong"); str(bad ? ": FAIL\n" : ": good\n"); flush();
    if (bad) rc = 20;
mem:
    X(-210, CHUNK, 0, 0, buf);
end:
    if (expn) X(-414, 0, 0, 0, expn);
    X(-414, 0, 0, 0, dos);
    return rc;
}
