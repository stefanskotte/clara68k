/*
 * cstress: code loaded from a disk and called at once, with cache clears, while two other tasks run and a timer
 * interrupts (session T2, 29 December 2026; docs/ADAPTER_SPEC.md 13.7, tb/ide/stress.sh).  Written from scratch
 * for this project; it uses exec.library, dos.library and a CIA resource.  It is the bench for a DESIGN fault of
 * the instruction side: what the owner's steps did when the 22x file of revision 10 failed (Kickstart 3.1, both
 * caches on, programs loaded from the IDE board and started), reduced to what can be checked by a number.
 *
 *   cstress [FILE]       FILE: the pieces (default DH0:blobs.dat, made by gen.py with this program)
 *
 * What it does:
 *   0. it switches both caches on (exec's CacheControl: Kickstart 3.1 leaves the 68030's data cache off) and
 *      puts them back as they were at its end;
 *   1. two extra tasks of priority 5 each wait for a signal, run a long routine once, compare its result and
 *      wait again.  The timer's interrupt signals one of them at every eighth interrupt, in turn: so exec
 *      switches to that task at the end of the interrupt, wherever this task was (in a piece just loaded, in a
 *      cache clear, in the file system or the driver), and back when the routine is done;
 *   2. a CIA timer (CIA-B timer B, or timer A if B is taken) interrupts about 3,300 times a second; its code
 *      counts, runs one of eight pieces and sends the signal (start.s);
 *   3. PASSES times: every piece of the file is read from the disk into ONE buffer (every fourth into a second
 *      one), the caches are cleared (CacheClearU, or CacheClearE for the odd pieces) and the piece is called at
 *      once with two seeds; each result is compared with the generator's.  A line of the piece before that the
 *      instruction cache still held, a long word of a line taken wrong, or an interrupt that disturbs a line
 *      fill gives another result (or an exception, which the simulation's log shows);
 *   4. it prints the counts, the check sum over all results, and GOOD or FAIL.
 * Marks for the simulation's log, as dspeed's: one byte of the IDE board's ROM read at an odd address: $0001 the
 * loads begin, $0005 they are over.
 */
typedef unsigned long u32; typedef unsigned short u16; typedef unsigned char u8;
#include "gen.h"
extern u32 libcall(void *base, int lvo, u32 d0, u32 d1, u32 d2, u32 d3, u32 a0, u32 a1);
extern u32 libcall3(void *base, int lvo, u32 a1, u32 a2, u32 a3);
extern char *cmdline; extern u32 cmdlen;
extern void *execbase;
extern void irqh(void);
extern u32 tk0(u32), tk1(u32);
#define EXEC execbase
static void *dos, *expn; static u32 out; static volatile u8 *board;
static char line[160]; static u32 nl_;
#define X(l, d0, d1, a0, a1) libcall(EXEC, l, d0, d1, 0, 0, (u32)(a0), (u32)(a1))
#define D(l, d1, d2, d3) libcall(dos, l, 0, (u32)(d1), (u32)(d2), (u32)(d3), 0, 0)
static void flush(void) { if (nl_) D(-48, out, line, nl_); nl_ = 0; }
static void ch(char c) { if (nl_ == sizeof line) flush(); line[nl_++] = c; }
static void str(const char *s) { while (*s) ch(*s++); }
static void dec(u32 v) { char t[12]; int i = 0; do t[i++] = (char)('0' + v % 10); while (v /= 10); while (i) ch(t[--i]); }
static void hex(u32 v) { int i; for (i = 28; i >= 0; i -= 4) ch("0123456789ABCDEF"[(v >> i) & 15]); }
static u32 rol5(u32 v) { return (v << 5) | (v >> 27); }

/* the two extra tasks */
#define TSIG 0x1000ul
static volatile u32 stop, rounds[2], twrong[2], parked[2];
static u32 stk[2][1024]; static u8 tcb[2][92];
static void bgrun(int i)
{
    u32 s = 0, r;
    for (;;) {
        X(-318, TSIG, 0, 0, 0);                                               /* Wait(the signal) */
        if (stop) break;
        r = i ? tk1(s & 7) : tk0(s & 7);
        if (r != twant[i][s & 7]) twrong[i]++;
        rounds[i]++; s++;
    }
    parked[i] = 1;
    for (;;) X(-318, 0, 0, 0, 0);                                             /* Wait(0): for ever; this task is removed */
}
static void bg0(void) { bgrun(0); }
static void bg1(void) { bgrun(1); }
static void task(int i, const char *name, void (*code)(void))
{
    u8 *t = tcb[i]; u32 *l = (u32 *)(t + 74);
    t[8] = 1; t[9] = 5; *(u32 *)(t + 10) = (u32)name;                         /* NT_TASK, priority 5, the name */
    *(u32 *)(t + 58) = (u32)stk[i]; *(u32 *)(t + 62) = (u32)(stk[i] + 1024); *(u32 *)(t + 54) = (u32)(stk[i] + 1024);
    l[0] = (u32)(l + 1); l[1] = 0; l[2] = (u32)l;                             /* tc_MemEntry: an empty list */
    libcall3(EXEC, -282, (u32)t, (u32)code, 0);                               /* AddTask */
}

/* the interrupt: a CIA timer in continuous mode, counting E clocks */
static volatile u32 irq[4];                  /* the count, the mix, the two tasks to signal (0: none) */
static u8 isr[22]; static void *cia; static int tbit = -1;
#define CIAB(r) (*(volatile u8 *)(0xBFD000ul + ((r) << 8)))
static void timer_on(void)
{
    cia = (void *)X(-498, 0, 0, 0, "ciab.resource");                          /* OpenResource */
    if (!cia) return;
    isr[8] = 2; *(u32 *)(isr + 10) = (u32)"cstress"; *(u32 *)(isr + 14) = (u32)irq; *(u32 *)(isr + 18) = (u32)irqh;
    for (tbit = 1; tbit >= 0; tbit--) if (!libcall(cia, -6, (u32)tbit, 0, 0, 0, 0, (u32)isr)) break;   /* AddICRVector: 0 = it is ours */
    if (tbit < 0) return;
    if (tbit) { CIAB(15) = 0; CIAB(6) = 211; CIAB(7) = 0; CIAB(15) = 0x11; }       /* timer B: 211 E clocks, load, start */
    else { CIAB(14) &= 0xC0; CIAB(4) = 211; CIAB(5) = 0; CIAB(14) = (CIAB(14) & 0xC0) | 0x11; }
}
static void timer_off(void)
{
    if (tbit < 0) return;
    if (tbit) CIAB(15) = 0; else CIAB(14) &= 0xC0;
    libcall(cia, -12, (u32)tbit, 0, 0, 0, 0, (u32)isr);                       /* RemICRVector */
}

u32 cstress_main(void)
{
    static const char dflt[] = "DH0:blobs.dat"; static char name[64];
    u8 *buf, *buf2, *p; u32 f, k, pass, r, i, n = 0, wrong = 0, loads = 0, calls = 0, sum = 0, cc, cc0, rc = 0, bad;
    dos = (void *)X(-552, 0, 0, 0, "dos.library");
    if (!dos) return 20;
    out = D(-60, 0, 0, 0);
    while (cmdlen && *cmdline == ' ') { cmdline++; cmdlen--; }
    for (i = 0; i < cmdlen && i < 63 && cmdline[i] > ' '; i++) name[i] = cmdline[i];
    name[i] = 0;
    expn = (void *)X(-552, 0, 0, 0, "expansion.library");
    if (expn) { u32 cd = libcall(expn, -72, 5194, 7, 0, 0, 0, 0); if (cd) board = *(volatile u8 **)(cd + 32); }
    cc0 = X(-648, 0x101, 0x101, 0, 0);                                        /* CacheControl: both caches on; the bits before */
    cc = X(-648, 0, 0, 0, 0);                                                 /* CacheControl(0, 0): the bits as they are */
    str("cstress: instruction cache "); str(cc & 1 ? "on" : "OFF"); str(", data cache "); str(cc & 0x100 ? "on" : "OFF"); ch('\n');
    buf = (u8 *)X(-198, BS, 5, 0, 0); if (!buf) buf = (u8 *)X(-198, BS, 1, 0, 0);   /* fast memory if there is any */
    buf2 = (u8 *)X(-198, BS, 5, 0, 0); if (!buf2) buf2 = (u8 *)X(-198, BS, 1, 0, 0);
    f = D(-30, name[0] ? name : dflt, 1005, 0);
    if (!buf || !buf2 || !f) { str("cstress: no memory, or the file of pieces is not there: FAIL\n"); flush(); rc = 20; goto end; }
    str("cstress: the buffers are at $"); hex((u32)buf); str(" and $"); hex((u32)buf2); ch('\n'); flush();
    task(0, "cstress.1", bg0); task(1, "cstress.2", bg1);
    irq[2] = (u32)tcb[0]; irq[3] = (u32)tcb[1];
    timer_on();
    str(tbit < 0 ? "cstress: NO CIA TIMER TO BE HAD\n" : tbit ? "cstress: interrupts from CIA-B timer B\n" : "cstress: interrupts from CIA-B timer A\n"); flush();
    if (board) (void)board[1];
    for (pass = 0; pass < PASSES; pass++) {
        D(-66, f, 0, (u32)-1);                                                /* Seek to the beginning */
        for (k = 0; k < NB; k++) {
            p = (k & 3) == 3 ? buf2 : buf;
            if (D(-42, f, p, BS) != BS) { str("cstress: a read failed: FAIL\n"); flush(); rc = 20; goto stopall; }
            loads++;
            if (k & 1) libcall(EXEC, -642, BS, 0x808, 0, 0, (u32)p, 0);       /* CacheClearE(the piece, both caches) */
            else X(-636, 0, 0, 0, 0);                                         /* CacheClearU */
            r = ((u32 (*)(u32))p)(SEED0); calls++; if (r != want[k][0]) wrong++; sum = (rol5(sum) ^ r) + n++;
            r = ((u32 (*)(u32))p)(SEED1); calls++; if (r != want[k][1]) wrong++; sum = (rol5(sum) ^ r) + n++;
        }
    }
stopall:
    if (board) (void)board[5];
    irq[2] = irq[3] = 0; stop = 1;
    X(-324, TSIG, 0, 0, tcb[0]); X(-324, TSIG, 0, 0, tcb[1]);                 /* Signal: both see `stop` and park */
    for (i = 0; i < 250 && !(parked[0] && parked[1]); i++) D(-198, 1, 0, 0);  /* Delay(1) until both have seen it */
    timer_off();
    bad = wrong || twrong[0] || twrong[1] || sum != TOTAL || loads != NB * PASSES || !(parked[0] && parked[1]) || tbit < 0 || rc
          || (cc & 0x101) != 0x101;
    if (parked[0]) X(-288, 0, 0, 0, tcb[0]);                                  /* RemTask */
    if (parked[1]) X(-288, 0, 0, 0, tcb[1]);
    str("cstress: loads "); dec(loads); str(", calls "); dec(calls); str(", wrong "); dec(wrong); ch('\n');
    str("cstress: tasks "); dec(rounds[0]); str(" and "); dec(rounds[1]); str(" rounds, wrong "); dec(twrong[0] + twrong[1]);
    str(parked[0] && parked[1] ? "" : "; A TASK DID NOT STOP"); ch('\n');
    str("cstress: interrupts "); dec(irq[0]); str(", mix "); hex(irq[1]); ch('\n');
    str("cstress: sum "); hex(sum); str(sum == TOTAL ? " (as the generator's)" : " (NOT THE GENERATOR'S)"); ch('\n');
    str(bad ? "cstress: FAIL\n" : "cstress: GOOD\n"); flush();
    if (bad) rc = 20;
end:
    X(-648, cc0 & 0x101, 0x101, 0, 0);                                        /* the caches as they were */
    if (f) D(-36, f, 0, 0);
    if (buf) X(-210, BS, 0, 0, buf);
    if (buf2) X(-210, BS, 0, 0, buf2);
    if (expn) X(-414, 0, 0, 0, expn);
    X(-414, 0, 0, 0, dos);
    return rc;
}
